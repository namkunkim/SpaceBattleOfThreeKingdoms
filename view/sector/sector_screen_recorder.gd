extends Node
## Encodes the game viewport off the main thread as a wall-clock MP4.

signal status_changed

enum State { IDLE, RECORDING, SAVING }

const FPS := 30
const MAX_FRAME_SIZE := Vector2i(1280, 720)
const RECORDING_DIRECTORY := "user://recordings"

var state := State.IDLE
var message := ""
var last_clip := ""
var metadata_provider := Callable()
var _metadata: Dictionary = {}

var _worker := Thread.new()
var _frames_ready := Semaphore.new()
var _lock := Mutex.new()
var _pending: Image
var _pending_index := 0
var _end_frame := -1
var _started_us := 0
var _last_capture := -1


func toggle() -> void:
	match state:
		State.IDLE:
			_start()
		State.RECORDING:
			stop()


func stop() -> void:
	if state == State.RECORDING:
		_stop()


func open_directory() -> void:
	var directory := ProjectSettings.globalize_path(RECORDING_DIRECTORY)
	if DirAccess.make_dir_recursive_absolute(directory) != OK or OS.shell_open(directory) != OK:
		_set_status(state, "녹화 폴더를 열 수 없습니다")


func _start() -> void:
	if DisplayServer.get_name() == "headless":
		_set_status(State.IDLE, "화면이 있는 게임에서 녹화할 수 있습니다")
		return
	var executable := _find_ffmpeg()
	if executable.is_empty():
		_set_status(State.IDLE, "FFmpeg를 찾을 수 없습니다")
		return
	var directory := ProjectSettings.globalize_path(RECORDING_DIRECTORY)
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		_set_status(State.IDLE, "녹화 저장 폴더를 만들 수 없습니다")
		return

	var timestamp := Time.get_datetime_string_from_system().replace(":", "-").replace("T", "_")
	var stem := "sector-%s-%d-%d" % [timestamp, OS.get_process_id(), Time.get_ticks_msec()]
	var final_path := directory.path_join(stem + ".mp4")
	var scratch_path := directory.path_join(stem + ".part.mp4")
	var arguments := PackedStringArray([
		"-hide_banner", "-loglevel", "error", "-nostdin", "-f", "image2pipe",
		"-framerate", str(FPS), "-c:v", "mjpeg", "-i", "pipe:0", "-an",
		"-c:v", "libx264", "-preset", "veryfast", "-crf", "22",
		"-pix_fmt", "yuv420p", "-movflags", "+faststart", "-n", scratch_path,
	])
	var encoder := OS.execute_with_pipe(executable, arguments)
	if encoder.is_empty():
		_set_status(State.IDLE, "녹화 인코더를 시작할 수 없습니다")
		return

	_pending = null
	_end_frame = -1
	_last_capture = -1
	_frames_ready = Semaphore.new()
	if _worker.start(_encode.bind(encoder, scratch_path, final_path)) != OK:
		var pipe: FileAccess = encoder.stdio
		pipe.close()
		OS.kill(encoder.pid)
		_set_status(State.IDLE, "녹화를 시작할 수 없습니다")
		return

	_metadata = {}
	if metadata_provider.is_valid():
		var metadata: Dictionary = metadata_provider.call()
		if not metadata.is_empty():
			_metadata = {"start": metadata}
	_started_us = Time.get_ticks_usec()
	RenderingServer.frame_post_draw.connect(_capture_frame)
	_set_status(State.RECORDING, "")


func _stop(notify := true) -> void:
	if metadata_provider.is_valid() and not _metadata.is_empty():
		_metadata["end"] = metadata_provider.call()
	RenderingServer.frame_post_draw.disconnect(_capture_frame)
	_lock.lock()
	_end_frame = maxi(1, ceili(_elapsed_frames()))
	_lock.unlock()
	_frames_ready.post()
	if notify:
		_set_status(State.SAVING, "MP4 저장 중…")


func _elapsed_frames() -> float:
	return float(Time.get_ticks_usec() - _started_us) * FPS / 1000000.0


func _capture_frame() -> void:
	var frame_index := floori(_elapsed_frames())
	if frame_index <= _last_capture:
		return

	_lock.lock()
	var has_pending := _pending != null
	_lock.unlock()
	if has_pending:
		return

	var image := get_viewport().get_texture().get_image()
	if image == null or image.is_empty():
		return
	_lock.lock()
	_pending = image
	_pending_index = frame_index
	_lock.unlock()
	_last_capture = frame_index
	_frames_ready.post()


func _process(_delta: float) -> void:
	if not _worker.is_started() or _worker.is_alive():
		return
	var result: Dictionary = _worker.wait_to_finish()
	if RenderingServer.frame_post_draw.is_connected(_capture_frame):
		RenderingServer.frame_post_draw.disconnect(_capture_frame)
	if result.path.is_empty():
		_set_status(State.IDLE, result.message)
	else:
		last_clip = result.path
		var metadata_error := _save_metadata(last_clip)
		_set_status(State.IDLE, "MP4 저장 완료" if metadata_error == OK else "MP4 저장 완료 · 작전 정보 저장 실패")


func _exit_tree() -> void:
	if RenderingServer.frame_post_draw.is_connected(_capture_frame):
		_stop(false)
	if _worker.is_started():
		var result: Dictionary = _worker.wait_to_finish()
		if not result.path.is_empty():
			_save_metadata(result.path)


func _save_metadata(clip_path: String) -> Error:
	if _metadata.is_empty():
		return OK
	var file := FileAccess.open(clip_path.get_basename() + ".json", FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	var saved := file.store_string(JSON.stringify(_metadata, "\t") + "\n")
	file.flush()
	return file.get_error() if saved else ERR_FILE_CANT_WRITE


func _set_status(next_state: State, text: String) -> void:
	state = next_state
	message = text
	status_changed.emit()


func _encode(encoder: Dictionary, scratch_path: String, final_path: String) -> Dictionary:
	var pipe: FileAccess = encoder.stdio
	var pid: int = encoder.pid
	var written := 0
	var previous := PackedByteArray()
	var frame_size := Vector2i.ZERO
	var failed := false
	while not failed:
		_frames_ready.wait()
		_lock.lock()
		var image := _pending
		var index := _pending_index
		var end := _end_frame
		_pending = null
		_lock.unlock()

		if image != null:
			if frame_size == Vector2i.ZERO:
				frame_size = _frame_size(image.get_size())
			var jpeg := _frame_jpeg(image, frame_size)
			if jpeg.is_empty():
				failed = true
				break
			# Fill missed capture slots with the last frame to preserve real-time playback.
			if previous.is_empty():
				previous = jpeg
			while written < index and not failed:
				failed = not pipe.store_buffer(previous)
				written += 1
			if not failed:
				failed = not pipe.store_buffer(jpeg)
				written += 1
			previous = jpeg

		if end >= 0:
			while written < end and not previous.is_empty() and not failed:
				failed = not pipe.store_buffer(previous)
				written += 1
			break

	pipe.close()
	var deadline := Time.get_ticks_msec() + 15000
	while OS.is_process_running(pid) and Time.get_ticks_msec() < deadline:
		OS.delay_msec(20)
	if OS.is_process_running(pid):
		OS.kill(pid)
		failed = true
	var encoder_ok := OS.get_process_exit_code(pid) == 0
	if not failed and encoder_ok and written > 0 and DirAccess.rename_absolute(scratch_path, final_path) == OK:
		return {"path": final_path, "message": ""}
	if FileAccess.file_exists(scratch_path):
		DirAccess.remove_absolute(scratch_path)
	var error_message := "녹화된 화면이 없습니다" if written == 0 and not failed else "MP4 저장에 실패했습니다"
	return {"path": "", "message": error_message}


static func _frame_size(source_size: Vector2i) -> Vector2i:
	var factor := minf(1.0, minf(float(MAX_FRAME_SIZE.x) / source_size.x,
		float(MAX_FRAME_SIZE.y) / source_size.y))
	var fitted := Vector2i(Vector2(source_size) * factor)
	return Vector2i(maxi(2, fitted.x & ~1), maxi(2, fitted.y & ~1))


static func _frame_jpeg(image: Image, size: Vector2i) -> PackedByteArray:
	image.convert(Image.FORMAT_RGB8)
	if image.get_size() != size:
		var factor := minf(float(size.x) / image.get_width(), float(size.y) / image.get_height())
		var fitted := Vector2i(Vector2(image.get_size()) * factor).max(Vector2i.ONE)
		image.resize(fitted.x, fitted.y, Image.INTERPOLATE_BILINEAR)
		if fitted != size:
			var letterboxed := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGB8)
			letterboxed.blit_rect(image, Rect2i(Vector2i.ZERO, fitted), (size - fitted) / 2)
			image = letterboxed
	return image.save_jpg_to_buffer(0.86)


static func _find_ffmpeg() -> String:
	var windows := OS.get_name() == "Windows"
	var executable := "ffmpeg.exe" if windows else "ffmpeg"
	var beside_game := OS.get_executable_path().get_base_dir().path_join(executable)
	if FileAccess.file_exists(beside_game):
		return beside_game
	for entry in OS.get_environment("PATH").split(";" if windows else ":", false):
		var directory := entry.strip_edges().trim_prefix("\"").trim_suffix("\"")
		if not directory.is_absolute_path():
			continue
		var candidate := directory.path_join(executable)
		if FileAccess.file_exists(candidate):
			return candidate
	return ""
