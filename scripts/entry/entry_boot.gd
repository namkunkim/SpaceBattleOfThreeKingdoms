extends Control
# Routes only. Save validation, restoration and settlement remain WorldMap/host responsibilities.
const Entry := preload("res://scenes/entry/NewEntry.tscn")
const V2_SCENE := "res://scenes/entry/RedCliffsV2.tscn"
const LANTERN_SLOT_SCRIPT := "res://scripts/lantern_escort/public_slot.gd"
const LANTERN_RESTORE := "--lantern-restore-slot"
const RED_CLIFFS_3D_SCENE := "res://scenes/RedCliffsSectorBattle.tscn"
const OPEN_JUMP_SCENE := "res://scenes/campaign/OpenJumpBattle3D.tscn"
@export var force_menu := false
static var _v2_cli_routed := false
var screen: Control
var _route_error: VBoxContainer
var _route_retry: Button
var _route_target := ""
var _battle_scene: PackedScene
var _battle_loading := false
var _battle_enter_requested := false
var _battle_loading_layer: CanvasLayer
var _battle_loading_label: Label

func _ready() -> void:
	_boot.call_deferred()

func _boot() -> void:
	var link := get_node("/root/WorldLink")
	var returning: bool = link.take_entry_restore()
	var args := OS.get_cmdline_user_args()
	if args.has(LANTERN_RESTORE):
		var result := {"ok": false, "error": "lantern_operational_invalid_arguments"}
		if args.size() == 5 and args[0] == LANTERN_RESTORE and OS.has_feature("windows"):
			var lantern_slot: GDScript = load(LANTERN_SLOT_SCRIPT)
			if lantern_slot != null:
				result = lantern_slot.restore_operational_slot(args[1], args[2], args[3], args[4])
			else:
				result = {"ok": false, "error": "lantern_operational_restore_unavailable"}
		print("LANTERN_OPERATIONAL_RESTORE ", JSON.stringify(result))
		get_tree().quit(0 if result.ok else 1)
		return
	if not _v2_cli_routed and OS.has_feature("windows") and args == PackedStringArray(["--red-cliffs-v2"]):
		_v2_cli_routed = true
		_route(V2_SCENE)
		return
	# Preserve existing explicit development/native entry contracts.
	if args.has(BattleBrief.FIRST_OPERATION_DEV_ARG) or args.has("--o07-supply"):
		_route("res://scenes/FleetBattle3D.tscn")
		return

	screen = Entry.instantiate()
	screen.campaign_enabled = true
	screen.v2_enabled = OS.has_feature("windows")
	screen.v2_requested.connect(_open_v2)
	screen.sortie_requested.connect(_sortie)
	screen.open_jump_requested.connect(_open_jump)
	screen.red_cliffs_3d_requested.connect(_open_red_cliffs_3d)
	screen.red_cliffs_defense_requested.connect(_open_red_cliffs_defense)
	screen.continuation_requested.connect(_continue)
	add_child(screen)
	if returning: screen.restore_prepared_entry()
	_prefetch_battle.call_deferred()

func _route(path: String) -> void:
	var error := get_tree().change_scene_to_file(path)
	if error == OK:
		return
	_route_target = path
	if not is_instance_valid(_route_error):
		_route_error = VBoxContainer.new()
		_route_error.name = "RouteError"
		_route_error.add_theme_constant_override("separation", 20)
		add_child(_route_error)
		var label := Label.new()
		label.text = "기존 진행 화면을 열지 못했습니다. 다시 시도해 주세요."
		_route_error.add_child(label)
		_route_retry = Button.new()
		_route_retry.name = "RouteRetry"
		_route_retry.text = "재시도"
		_route_retry.pressed.connect(func(): _route(_route_target))
		_route_error.add_child(_route_retry)
	_route_retry.grab_focus()

func _continue(_origin: String) -> void:
	var error := get_tree().change_scene_to_file("res://scenes/WorldMap.tscn")
	if error != OK: screen.campaign_rejected("기존 진행 화면을 열지 못했습니다. 다시 시도해 주세요.")

func _sortie() -> void:
	if screen == null or screen.flow.state != screen.Flow.State.READY: return
	var candidate := BattleBrief.new()
	var link := get_node("/root/WorldLink")
	var error: Error = link.go_battle(candidate, {"entry": true, "difficulty": "표준", "mode": "direct"})
	if error != OK: screen.campaign_rejected("전장에 들어갈 수 없습니다. 준비 상태에서 다시 출격해 주세요.")


func _open_v2() -> void:
	var error := get_tree().change_scene_to_file(V2_SCENE)
	if error != OK:
		screen.campaign_rejected("적벽 v2 메뉴를 열지 못했습니다.")


func _open_jump() -> void:
	if screen == null or screen.flow.state != screen.Flow.State.SELECT:
		return
	if get_tree().change_scene_to_file(OPEN_JUMP_SCENE) != OK:
		screen.campaign_rejected("열린 도약로 전장에 들어가지 못했습니다. 다시 시도해 주세요.")


func _prefetch_battle() -> void:
	if _battle_scene != null or _battle_loading:
		return
	var error := ResourceLoader.load_threaded_request(RED_CLIFFS_3D_SCENE)
	if error == OK:
		_battle_loading = true
	elif _battle_enter_requested:
		_battle_load_failed()


func _process(_delta: float) -> void:
	if not _battle_loading:
		return
	var progress := []
	var state := ResourceLoader.load_threaded_get_status(RED_CLIFFS_3D_SCENE, progress)
	if _battle_enter_requested and is_instance_valid(_battle_loading_label) and not progress.is_empty():
		_battle_loading_label.text = "적벽대전 3D 전장을 준비하는 중… %d%%" % roundi(float(progress[0]) * 100.0)
	if state == ResourceLoader.THREAD_LOAD_LOADED:
		_battle_scene = ResourceLoader.load_threaded_get(RED_CLIFFS_3D_SCENE) as PackedScene
		_battle_loading = false
		if _battle_scene == null:
			_battle_load_failed()
		elif _battle_enter_requested:
			_enter_battle.call_deferred()
	elif state == ResourceLoader.THREAD_LOAD_FAILED or state == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
		_battle_loading = false
		if _battle_enter_requested:
			_battle_load_failed()


func _open_red_cliffs_3d() -> void:
	if _battle_enter_requested:
		return
	_battle_enter_requested = true
	if _battle_scene != null:
		_enter_battle()
		return
	_battle_loading_layer = CanvasLayer.new()
	_battle_loading_layer.layer = 100
	add_child(_battle_loading_layer)
	var background := ColorRect.new()
	background.color = Color(0.025, 0.04, 0.07, 0.96)
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_STOP
	_battle_loading_layer.add_child(background)
	_battle_loading_label = Label.new()
	_battle_loading_label.text = "적벽대전 3D 전장을 준비하는 중…"
	_battle_loading_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_battle_loading_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_battle_loading_label.add_theme_font_size_override("font_size", 26)
	_battle_loading_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.add_child(_battle_loading_label)
	_prefetch_battle()


func _enter_battle() -> void:
	if get_tree().change_scene_to_packed(_battle_scene) != OK:
		_battle_load_failed()


func _battle_load_failed() -> void:
	_battle_enter_requested = false
	if is_instance_valid(_battle_loading_layer):
		_battle_loading_layer.queue_free()
	screen.campaign_rejected("적벽대전 3D 전장에 들어가지 못했습니다. 다시 시도해 주세요.")


func _open_red_cliffs_defense() -> void:
	if get_tree().change_scene_to_file("res://scenes/RedCliffsDefenseBattle.tscn") != OK:
		screen.campaign_rejected("적벽 방어전에 들어가지 못했습니다. 다시 시도해 주세요.")
