extends HBoxContainer

const ScreenRecorder := preload("res://view/sector/sector_screen_recorder.gd")

const CONTEXT_FONT := preload("res://assets/fonts/Pretendard-Medium.otf")

var battle: Node
var orbiting := false
var fighter_sources: Array = []
var order_mode := ""
var order_row: HBoxContainer
var order_prompt: Label
var choice_layer: Control
var choice_positions: Dictionary[int, Vector2] = {}
var context_panel: PanelContainer
var context_label: Label
var context_actions: VBoxContainer
var context_fighter: Button
var context_read_only: Label
var context_fleet: BattleViewModel.FleetView
var group_button: Button
var release_button: Button
var gather_button: Button
var confirm_button: Button
var cancel_button: Button
var attack_target := -1
var attack_sources: Array = []
var overview_button: Button
var detail_button: Button

func setup(host: Node) -> void:
	battle = host
	get_viewport().size_changed.connect(close_fleet_choices)
	set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	offset_left = -300
	offset_top = 104
	add_theme_constant_override("separation", 8)
	overview_button = _button("2D 성계", battle.show_sector_extent, true)
	detail_button = _button("3D 성계", battle.show_sector_detail, true)
	overview_button.pressed.connect(close_fleet_choices)
	detail_button.pressed.connect(close_fleet_choices)
	_button("이동", begin_order.bind("move"))
	_button("방향", begin_order.bind("face"))
	_button("공격 지정", begin_order.bind("attack"))
	group_button = _button("그룹 생성", battle.store_sector_group)
	release_button = _button("그룹 해제", battle.release_sector_group)
	gather_button = _button("그룹 집결", begin_order.bind("gather"))
	order_row = HBoxContainer.new()
	order_row.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	order_row.offset_left = -340
	order_row.offset_top = 210
	order_row.add_theme_constant_override("separation", 8)
	get_parent().add_child(order_row)
	order_row.hide()
	order_prompt = Label.new()
	order_row.add_child(order_prompt)
	order_prompt.hide()
	confirm_button = _button("공격 확정", confirm_attack)
	cancel_button = _button("공격 취소", cancel_fighter_targeting)
	remove_child(confirm_button)
	remove_child(cancel_button)
	order_row.add_child(confirm_button)
	order_row.add_child(cancel_button)
	confirm_button.hide()
	cancel_button.hide()
	_build_recording_controls()
	choice_layer = Control.new()
	choice_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	get_parent().add_child(choice_layer)
	context_panel = PanelContainer.new()
	context_panel.position = Vector2(24, 150)
	context_panel.custom_minimum_size.x = 235
	var context_style := StyleBoxFlat.new()
	context_style.bg_color = Color("#121b2a")
	context_style.border_color = Color("#8f774b")
	context_style.set_border_width_all(1)
	context_style.set_corner_radius_all(4)
	context_style.content_margin_left = 10.0
	context_style.content_margin_right = 10.0
	context_style.content_margin_top = 8.0
	context_style.content_margin_bottom = 8.0
	context_panel.add_theme_stylebox_override("panel", context_style)
	context_label = Label.new()
	context_label.add_theme_font_override("font", CONTEXT_FONT)
	context_label.add_theme_color_override("font_color", Color("#f5cd86"))
	var context_box := VBoxContainer.new()
	context_box.add_theme_constant_override("separation", 7)
	context_panel.add_child(context_box)
	context_box.add_child(context_label)
	context_read_only = Label.new()
	context_read_only.add_theme_font_override("font", CONTEXT_FONT)
	context_box.add_child(context_read_only)
	context_actions = VBoxContainer.new()
	context_box.add_child(context_actions)
	var movement := _context_section("기동")
	_context_button(movement, "이동", _run_context_action.bind("move"))
	_context_button(movement, "방향 전환", _run_context_action.bind("face"))
	_context_button(movement, "정지", _run_context_action.bind("stop"))
	_context_button(movement, "후퇴", _run_context_action.bind("retreat"))
	var combat := _context_section("교전")
	_context_button(combat, "공격 지정", _run_context_action.bind("attack"))
	context_fighter = _context_button(combat, "함재기 1회 공격", _run_context_action.bind("fighter"))
	var close := _context_button(context_box, "닫기", close_context)
	close.name = "CloseFleetContext"
	# The cards live in the main HUD canvas (5). The popup must receive clicks above them.
	var context_layer := CanvasLayer.new()
	context_layer.name = "FleetContextLayer"
	context_layer.layer = 6
	add_child(context_layer)
	context_layer.add_child(context_panel)
	context_panel.hide()
	hide()

func _context_section(title: String) -> GridContainer:
	var label := Label.new()
	label.text = title
	label.add_theme_font_override("font", CONTEXT_FONT)
	label.add_theme_color_override("font_color", Color("#b9c9d8"))
	context_actions.add_child(label)
	var buttons := GridContainer.new()
	buttons.columns = 2
	context_actions.add_child(buttons)
	return buttons

func _context_button(parent: Container, title: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = title
	button.add_theme_font_override("font", CONTEXT_FONT)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.pressed.connect(action)
	parent.add_child(button)
	return button

func _build_recording_controls() -> void:
	var recorder := ScreenRecorder.new()
	recorder.name = "ScreenRecorder"
	if battle.has_method("operation_recording_metadata"):
		recorder.metadata_provider = battle.operation_recording_metadata
	add_child(recorder)
	var button := _button("● 녹화 시작", recorder.toggle)
	button.name = "RecordingToggle"
	button.custom_minimum_size.x = 100.0
	button.tooltip_text = "게임 화면을 MP4로 저장"
	var folder := _button("저장 폴더", recorder.open_directory)
	folder.name = "RecordingFolder"
	folder.tooltip_text = "녹화 파일이 저장되는 폴더 열기"
	var result: Control = battle.presentation.hud.screens.get("result") if battle.presentation != null else null
	if result != null:
		result.stop_recording = recorder.stop
	recorder.status_changed.connect(func():
		match recorder.state:
			ScreenRecorder.State.RECORDING:
				button.text = "■ 녹화 중지"
			ScreenRecorder.State.SAVING:
				button.text = "저장 중…"
			ScreenRecorder.State.IDLE:
				button.text = "● 녹화 시작"
		button.disabled = recorder.state == ScreenRecorder.State.SAVING
		if result != null:
			match recorder.state:
				ScreenRecorder.State.RECORDING:
					result.set_recording_status("■ 녹화 중지", true)
				ScreenRecorder.State.SAVING:
					result.set_recording_status("MP4 저장 중…", false)
				ScreenRecorder.State.IDLE:
					var message := recorder.message if result.visible and result.recording_button.visible else ""
					result.set_recording_status(message, false)
		folder.tooltip_text = recorder.last_clip if not recorder.last_clip.is_empty() else "녹화 파일이 저장되는 폴더 열기"
		if not recorder.message.is_empty():
			battle.toast(recorder.message))

func _button(title: String, action: Callable, toggle := false) -> Button:
	var button := Button.new()
	button.text = title
	button.focus_mode = Control.FOCUS_NONE
	button.toggle_mode = toggle
	button.pressed.connect(action)
	add_child(button)
	return button

func begin_fighter_targeting(selection: Array) -> void:
	fighter_sources = selection.map(func(f): return f.id)
	begin_order("fighter")

func begin_order(mode: String) -> void:
	close_fleet_choices()
	attack_target = -1
	attack_sources.clear()
	confirm_button.hide()
	cancel_button.hide()
	if battle.my_sel().is_empty():
		battle.toast("먼저 아군 함대를 선택하세요")
		return
	if mode != "fighter":
		fighter_sources.clear()
	order_mode = mode
	Input.set_default_cursor_shape(Input.CURSOR_CROSS if mode in ["attack", "fighter"] else Input.CURSOR_ARROW)
	var action := {
		"move": "이동 지점 선택", "face": "함대가 바라볼 방향 선택", "attack": "공격할 적 함대 선택",
		"gather": "그룹 집결 지점 선택", "fighter": "함재기 1회 공격 · 표적 선택",
	}
	order_prompt.text = action[mode] + " · Esc 취소"
	order_prompt.show()
	order_row.show()

func cancel_fighter_targeting() -> void:
	if not order_mode.is_empty():
		Input.set_default_cursor_shape(Input.CURSOR_ARROW)
	order_mode = ""
	fighter_sources.clear()
	attack_sources.clear()
	attack_target = -1
	order_prompt.hide()
	order_row.hide()
	confirm_button.hide()
	cancel_button.hide()

func confirm_attack() -> void:
	var target = battle.by_id(attack_target)
	var current: Array = battle.my_sel().map(func(f): return f.id)
	var valid := current == attack_sources and target != null
	cancel_fighter_targeting()
	if valid:
		battle.order_attack(target)

func _choice_hud_rects() -> Array[Rect2]:
	var result: Array[Rect2] = []
	var deck = battle.presentation.hud
	var controls: Array = [deck.sys_bar.get_parent(), deck.objectives, deck.cmd_panel,
		deck.strip, deck.supply_menu, deck.multi_btn, deck.top_bar, deck.cp_bar,
		deck.info, deck.radar, deck.undo_bar, self, context_panel, order_row]
	controls.append_array(deck.grp_btns)
	for control in controls:
		if is_instance_valid(control) and control is Control and control.is_visible_in_tree():
			result.append(control.get_global_rect())
	result.append_array(battle.view3d.operation_site_hit_rects())
	return result

func _choice_layout(fleets: Array, center: Vector2, radius: float, viewport: Rect2, blocked: Array[Rect2]) -> Array[Rect2]:
	var rects: Array[Rect2] = []
	for i in fleets.size():
		var fleet = fleets[i]
		choice_positions[fleet.id] = center + Vector2.from_angle(TAU * i / fleets.size()) * radius
		var area: Rect2 = battle.sector_overlay.fleet_area(fleet)
		var button_size: Vector2 = area.size.max(Vector2(52, 45))
		var rect := Rect2(area.get_center() - button_size * 0.5, button_size)
		if not viewport.encloses(rect):
			return []
		for hud_rect: Rect2 in blocked:
			if rect.intersects(hud_rect):
				return []
		for other: Rect2 in rects:
			if rect.intersects(other):
				return []
		rects.append(rect)
	return rects

func show_fleet_choices(fleets: Array, point: Vector2, choose_fleet: Callable) -> void:
	close_fleet_choices()
	if fleets.is_empty():
		return
	if not battle.rig.overview or battle.rig.detail_blend > 0.001:
		battle.toast("화면 전환이 끝난 뒤 함대를 선택하세요")
		return
	var viewport := get_viewport_rect()
	for fleet in fleets:
		choice_positions[fleet.id] = point
	var max_extent := 26.0
	for fleet in fleets:
		var area: Rect2 = battle.sector_overlay.fleet_area(fleet)
		max_extent = maxf(max_extent, area.size.max(Vector2(52, 45)).length() * 0.5)
	var radius := 0.0 if fleets.size() == 1 else maxf(76.0, (max_extent + 4.0) / sin(PI / fleets.size()))
	var safe := viewport.grow(-radius - max_extent)
	if not safe.has_area():
		close_fleet_choices()
		battle.toast("함대 선택 공간이 부족합니다. 화면을 축소하세요")
		return
	var preferred := point.clamp(safe.position, safe.end)
	var centers: Array[Vector2] = [preferred, safe.get_center()]
	var step := 16.0
	var y := safe.position.y
	while y <= safe.end.y:
		var x := safe.position.x
		while x <= safe.end.x:
			centers.append(Vector2(x, y))
			x += step
		y += step
	centers.sort_custom(func(a: Vector2, b: Vector2): return a.distance_squared_to(point) < b.distance_squared_to(point))
	var blocked := _choice_hud_rects()
	var rects: Array[Rect2] = []
	var found := false
	for center: Vector2 in centers:
		var candidate := _choice_layout(fleets, center, radius, viewport, blocked)
		if candidate.size() == fleets.size():
			rects = candidate
			found = true
			break
	if not found:
		close_fleet_choices()
		battle.toast("함대 선택 공간이 부족합니다. 화면을 축소하세요")
		return
	for i in fleets.size():
		var fleet = fleets[i]
		var choice := Button.new()
		choice.name = "FleetChoice%d" % fleet.id
		choice.tooltip_text = fleet.fname
		choice.self_modulate = Color.TRANSPARENT
		choice.focus_mode = Control.FOCUS_NONE
		choice_layer.add_child(choice)
		choice.size = rects[i].size
		choice.position = rects[i].position
		choice.pressed.connect(func():
			var valid := _choice_fleet_valid(fleet.id)
			close_fleet_choices()
			if valid:
				choose_fleet.call(fleet))

func open_context(fleet: BattleViewModel.FleetView, point := Vector2.INF) -> void:
	context_fleet = fleet
	if not _context_target_available():
		close_context()
		return
	var can_command := _context_can_command()
	if fleet.contact == "estimated":
		context_label.text = "미확인 함대\n추정 접촉"
	else:
		context_label.text = "%s 함대\n%d척 · %s" % [fleet.fname, int(fleet.ships), "이동 중" if fleet.has_move else "대기"]
	context_actions.visible = can_command
	context_fighter.visible = can_command and not battle.placing and float(fleet.ranges.get("fighter", 0.0)) > 0.0
	context_read_only.visible = not can_command
	context_read_only.text = "동맹 AI 함대 · 조회 전용" if fleet.side == 0 else "조회 전용"
	context_panel.reset_size()
	if point.is_finite():
		var margin := Vector2(8.0, 8.0)
		var extent := get_viewport_rect().size - context_panel.get_combined_minimum_size() - margin
		context_panel.position = (point + Vector2(12.0, 12.0)).clamp(margin, extent.max(margin))
	context_panel.show()

func _context_target_available() -> bool:
	if context_fleet == null or context_fleet.dead or context_fleet.contact == "lost":
		return false
	if battle.by_id(context_fleet.id) != context_fleet:
		return false
	if context_fleet.side == 0:
		var fleet: FleetState = battle.sim.st.by_id(context_fleet.id)
		return fleet != null and not battle.sim._retreating(fleet)
	return true

func _context_can_command() -> bool:
	return (context_fleet.side == 0 and battle.can_command_sector_fleet(context_fleet.id)
		and battle.my_sel().has(context_fleet))

func _run_context_action(action: String) -> void:
	var available := _context_target_available() and _context_can_command()
	close_context()
	if not available:
		return
	if action in ["stop", "retreat", "fighter"]:
		battle.do_cmd(action)
	else:
		begin_order(action)

func close_context() -> void:
	context_fleet = null
	context_panel.hide()

func _choice_fleet_valid(id: int) -> bool:
	var fleet = battle.by_id(id)
	if fleet == null or fleet.dead or fleet.contact not in ["", "confirmed"]:
		return false
	var state: FleetState = battle.sim.st.by_id(id)
	return state != null and not battle.sim._retreating(state)

func _validate_fleet_choices() -> void:
	if choice_positions.is_empty():
		return
	if not battle.rig.overview or battle.rig.detail_blend > 0.001:
		close_fleet_choices()
		return
	var blocked := _choice_hud_rects()
	for id in choice_positions:
		if not _choice_fleet_valid(id):
			close_fleet_choices()
			return
		var choice := choice_layer.get_node_or_null("FleetChoice%d" % id) as Control
		if choice == null:
			close_fleet_choices()
			return
		for hud_rect: Rect2 in blocked:
			if choice.get_global_rect().intersects(hud_rect):
				close_fleet_choices()
				return

func close_fleet_choices() -> void:
	choice_positions.clear()
	for child in choice_layer.get_children():
		choice_layer.remove_child(child)
		child.queue_free()

func _process(delta: float) -> void:
	battle.rig.advance(delta)
	var state: String = battle.G.get("state", "")
	battle.view3d.update_map(state in ["play", "pause", "end"])
	battle.view3d.update_focus()
	visible = state == "play" and not battle.hud_hidden
	if not visible:
		orbiting = false
		cancel_fighter_targeting()
		close_fleet_choices()
		close_context()
		return
	_validate_fleet_choices()
	var selection: Array = battle.my_sel()
	if context_panel.visible:
		if not _context_target_available() or (context_actions.visible and not _context_can_command()):
			close_context()
		else:
			var show_fighter: bool = (context_actions.visible and not battle.placing
				and float(context_fleet.ranges.get("fighter", 0.0)) > 0.0)
			if context_fighter.visible != show_fighter:
				context_fighter.visible = show_fighter
				context_panel.reset_size()
	var shared_group: bool = battle.sector_group_number(selection) != 0
	group_button.disabled = selection.size() < 2 or shared_group
	release_button.disabled = not shared_group
	gather_button.disabled = not shared_group
	overview_button.set_pressed_no_signal(battle.rig.overview)
	detail_button.set_pressed_no_signal(not battle.rig.overview)
	if not fighter_sources.is_empty() and battle.my_sel().map(func(f): return f.id) != fighter_sources:
		cancel_fighter_targeting()

func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventMouseButton and event.pressed and _over_hud(event.position):
		get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
		close_fleet_choices()
	if not order_mode.is_empty() and _handle_order_input(event):
		get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton and event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		var zoom_in: bool = event.button_index == MOUSE_BUTTON_WHEEL_UP
		_zoom_map(event.position, pow(1.26, (-1.0 if zoom_in else 1.0) * maxf(0.2, event.factor)))
		get_viewport().set_input_as_handled()
		return

	if not battle.rig.overview and event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT and event.ctrl_pressed:
		if battle.selected.size() == 1:
			battle.cam_pos = battle.selected[0].pos
		orbiting = true
		get_viewport().set_input_as_handled()

func _unhandled_key_input(event: InputEvent) -> void:
	if not visible or not (event is InputEventKey and event.pressed and not event.echo):
		return
	if event.ctrl_pressed or event.meta_pressed:
		return
	if event.keycode in [KEY_1, KEY_HOME, KEY_2, KEY_3, KEY_4]:
		close_fleet_choices()
	match event.keycode:
		KEY_1, KEY_HOME:
			battle.show_sector_extent()
		KEY_2:
			battle.show_sector_intermediate()
		KEY_3:
			battle.show_sector_detail()
		KEY_4:
			battle.show_sector_detail(true)
		KEY_PLUS, KEY_EQUAL, KEY_KP_ADD:
			_zoom_map(get_viewport_rect().get_center(), 1.0 / 1.26)
		KEY_MINUS, KEY_KP_SUBTRACT:
			_zoom_map(get_viewport_rect().get_center(), 1.26)
		KEY_C:
			battle.rig.orbit = Vector2.ZERO
			battle.rig.update()
		_:
			return
	get_viewport().set_input_as_handled()

func _zoom_map(point: Vector2, factor: float) -> void:
	close_fleet_choices()
	battle._zoom(point, factor)
	var boundary: float = battle.rig.zoom_for_span(battle.rig.TILT_SPAN)
	if factor < 1.0 and battle.rig.overview and battle.cam_z <= boundary:
		battle.set_sector_overview(false, point)
	elif factor > 1.0 and not battle.rig.overview and battle.cam_z >= boundary * 1.22:
		battle.set_sector_overview(true, point)
	if factor > 1.0 and battle.rig.overview and battle.rig.detail_blend <= 0.001 and not battle.hud_hidden \
			and battle.cam_z < battle.rig.overview_zoom():
		var selection: Array = battle.my_sel()
		var info: Control = battle.presentation.hud.info
		if not selection.is_empty() and info.is_visible_in_tree() and info.get_global_rect().has_point(battle.w2s(selection.back().pos)):
			battle.focus_sector_fleet(selection.back())

func _over_hud(point: Vector2) -> bool:
	if get_global_rect().has_point(point) or (order_row.visible and order_row.get_global_rect().has_point(point)) or (context_panel.visible and context_panel.get_global_rect().has_point(point)):
		return true
	if battle.presentation == null or battle.presentation.hud == null:
		return false
	var deck = battle.presentation.hud
	for panel: Control in [deck.info, deck.cmd_panel, deck.strip, deck.radar, deck.undo_bar, deck.supply_menu]:
		if panel != null and panel.is_visible_in_tree() and panel.get_global_rect().has_point(point):
			return true
	return false

func _handle_order_input(event: InputEvent) -> bool:
	if (event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE) or (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT):
		cancel_fighter_targeting()
		return true
	if not (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT):
		return false
	var mode := order_mode
	if mode == "attack_confirm":
		return true
	if mode in ["fighter", "attack"]:
		var fleet = battle._hit_fleet(event.position)
		if fleet == null or fleet.side != 1 or fleet.contact == "lost":
			battle.toast("확인 또는 추정된 적 함대를 선택하세요")
			return true
		if mode == "fighter":
			var sources := fighter_sources.duplicate()
			cancel_fighter_targeting()
			battle.issue_fighter_once(sources, fleet.id)
		else:
			attack_target = fleet.id
			attack_sources = battle.my_sel().map(func(f): return f.id)
			order_mode = "attack_confirm"
			order_prompt.text = "%s 함대 공격" % fleet.fname
			confirm_button.show()
			cancel_button.show()
		return true
	var destination: Vector2 = battle.s2w(event.position)
	cancel_fighter_targeting()
	if mode == "face":
		var selection: Array = battle.my_sel()
		if not selection.is_empty():
			battle.order_face((destination - selection.back().pos).angle())
	else:
		battle.order_move(destination)
	return true

func _input(event: InputEvent) -> void:
	if (context_panel.visible and event is InputEventMouseButton and event.pressed
			and event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]
			and not context_panel.get_global_rect().has_point(event.position)):
		close_context()
	if not orbiting:
		return
	if event is InputEventMouseMotion:
		if event.ctrl_pressed:
			battle.rig.orbit -= event.relative * Vector2(0.006, 0.0045)
			battle.rig.orbit = battle.rig.orbit.posmod(TAU)
			battle.rig.update()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and not event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		orbiting = false
		get_viewport().set_input_as_handled()
