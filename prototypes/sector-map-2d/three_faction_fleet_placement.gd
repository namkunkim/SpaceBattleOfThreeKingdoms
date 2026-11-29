extends "res://shu_fleet_controls.gd"

const TRANSIT_TERRAIN := preload("res://sector_transit_terrain.gd")
const Combat := preload("res://tactical_fleet_combat.gd")
const AttackOrders := preload("res://sector_fleet_attack.gd")
const FireEffects := preload("res://siege_3d/fleet_fire_effects.gd")
const ScreenRecorder := preload("res://sector_screen_recorder.gd")

const WEI_COLOR := Color("#FFD37A")
const SHU_COLOR := Color("#2C8967")
const WU_COLOR := Color("#1DCAE5")

const WEI_NAMES := ["하후돈", "하후연", "조인", "장료", "서황",
	"장합", "순욱", "곽가", "가후", "정욱"]
const SHU_NAMES := ["관우", "장비", "조운", "제갈량", "방통",
	"황충", "마초", "위연", "강유", "왕평"]
const WU_NAMES := ["주유", "노숙", "여몽", "육손", "감녕",
	"태사자", "황개", "정보", "주태", "능통"]

const GROUP_SPACING := 28.0
const FLEET_SHIP_COUNT := 20
const SPEED_OPTIONS := [1, 2, 4, 8, 16]
const ATTACK_LINK_DURATION := 0.52
const THREE_D_VIEW_SPAN := 58.0
const ORBIT_BLEND_START := 70.0
const ORBIT_BLEND_END := 82.0
const STOP_REPEAT := 3
const ATTACK_TARGET_LABEL := 0
const FIRE_ONCE := 1
const FIRE_REPEAT := 2

class FleetGroup:
	var number: int
	var members: Array[int] = []
	var formation := FleetMarker.Formation.WEDGE
	var heading: float
	var rally_center: Variant = null


var fleet_groups: Dictionary[int, FleetGroup] = {}
var next_group_number := 1
var gathering := false
var group_button: Button
var ungroup_button: Button
var gather_button: Button
var group_formation_menu: OptionButton
var label_font := SystemFont.new()
var mapped_terrain: TRANSIT_TERRAIN
var attacks: AttackOrders
var attack_effects: FireEffects
var attack_popup: PopupMenu
var attack_weapon := -1
var attack_target := -1
var attack_sources: Array[int] = []
var muzzle_origins: Dictionary[int, Vector3] = {}
var attack_links: Dictionary[Vector3i, float] = {}
var orbit_angles := Vector2.ZERO
var orbit_pivot := Vector2.ZERO
var orbit_dragging := false


func _ready() -> void:
	label_font.font_names = PackedStringArray(["Malgun Gothic", "Noto Sans CJK KR", "sans-serif"])
	super._ready()
	if not units.is_empty():
		var ship_counts := PackedInt32Array()
		for unit in units:
			ship_counts.append(unit.ships.size())
		attacks = AttackOrders.new(ship_counts)
		attack_effects = FireEffects.new()
		attack_effects.hide()
		add_child(attack_effects)
		_set_selection([])
		_show_overview()


func build_background_stars() -> void:
	mapped_terrain = TRANSIT_TERRAIN.new()
	mapped_terrain.name = "MappedTerrain"
	add_child(mapped_terrain)
	mapped_terrain.build_background_stars()


func build_clouds() -> void:
	mapped_terrain.build_gas(map, MAP_SCRIPT.MAP)


func build_asteroids() -> void:
	mapped_terrain.build_rocks(map)


func _update_camera() -> void:
	super._update_camera()
	mapped_terrain.visible = map_opacity < 1.0
	_update_terrain_focus()
	if span >= ORBIT_BLEND_END:
		orbit_angles = Vector2.ZERO
		orbit_dragging = false
		return
	if orbit_angles.is_zero_approx():
		return

	var weight := (1.0 - smoothstep(ORBIT_BLEND_START, ORBIT_BLEND_END, span)) \
		* smoothstep(0.0, CAMERA_BLEND_DURATION, tilt_elapsed)
	var yaw := orbit_angles.x * weight
	var pitch := asin(camera.basis.z.y) + orbit_angles.y * weight
	var radial := Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
	var right := Vector3(cos(yaw), 0.0, -sin(yaw))
	var pivot := Vector3(focus.x, 0.0, focus.y)
	camera.transform = Transform3D(Basis(right, radial.cross(right), radial),
		pivot + radial * camera.position.distance_to(pivot))


func _update_terrain_focus() -> void:
	var pivot := Vector3(focus.x, 0.0, focus.y)
	var clearance := 0.0
	if _can_orbit():
		var focus_distance_squared := pow(span * 0.23, 2.0)
		for unit in units:
			if unit.anchor.position.distance_squared_to(pivot) <= focus_distance_squared:
				clearance = clampf(span * 0.29, 7.5, 18.0)
				break
	mapped_terrain.set_fleet_focus(pivot, clearance)


func _can_orbit() -> bool:
	return not units.is_empty() and map_opacity <= 0.001


func _game_point(pixel: Vector2) -> Variant:
	var point: Variant = super._game_point(pixel)
	if orbit_angles.is_zero_approx() or span >= ORBIT_BLEND_END:
		return point
	var pivot := Vector3(focus.x, 0.0, focus.y)
	if point is Vector3 and absf(camera.basis.z.y) >= 0.16 and pivot.distance_to(point) <= span * 6.0:
		return point
	# Near the horizon, a pick ray may not meet the formation plane in front of the camera.
	var view := get_viewport().get_visible_rect()
	var offset := (pixel - view.get_center()) * span / maxf(view.size.y, 1.0)
	var right := camera.basis.x
	var ground_depth := Vector3(-right.z, 0.0, right.x)
	return pivot + right * offset.x + ground_depth * offset.y


func _handle_orbit_input(event: InputEvent) -> bool:
	if event is InputEventMouseButton:
		if event.button_index != MOUSE_BUTTON_LEFT:
			return orbit_dragging
		if not event.pressed:
			var was_dragging := orbit_dragging
			orbit_dragging = false
			return was_dragging
		if not (event.ctrl_pressed and _can_orbit()) or left_down or right_down or panning:
			return false
		_cancel_zoom()
		orbit_pivot = focus
		if not selected_units.is_empty():
			var pivot := _active_unit().anchor.position
			orbit_pivot = Vector2(pivot.x, pivot.z)
		orbit_dragging = true
		return true
	if event is InputEventMouseMotion and orbit_dragging:
		if not (event.button_mask & MOUSE_BUTTON_MASK_LEFT):
			orbit_dragging = false
			return false
		if event.ctrl_pressed:
			focus = orbit_pivot
			orbit_angles.x = wrapf(orbit_angles.x - event.relative.x * 0.006, -PI, PI)
			orbit_angles.y = wrapf(orbit_angles.y - event.relative.y * 0.0045, -PI, PI)
			_update_camera()
		return true
	return false

func _build_formation() -> void:
	super._build_formation()
	# Include the fast craft in the 20-ship roster used on the map.
	roles[FLEET_SHIP_COUNT - 1] = HULLS.find("fast")


func _initialize_fleets() -> void:
	fleet.hide()
	var wei_hulls: Array[Dictionary] = []
	var wu_hulls: Array[Dictionary] = []
	if not _build_hulls("wei", null, wei_hulls) or not _build_hulls("wu", null, wu_hulls):
		get_tree().quit(1)
		return
	_place_faction("WEI", WEI_NAMES, WEI_COLOR, 0.0, 5, 470.0, 0.0,
		FleetMarker.Formation.WEDGE, wei_hulls)
	_place_faction("SHU", SHU_NAMES, SHU_COLOR, 1740.0, 2, 490.0, PI,
		FleetMarker.Formation.CIRCLE, ship_instances)
	_place_faction("WU", WU_NAMES, WU_COLOR, -1740.0, 2, 490.0, 0.0,
		FleetMarker.Formation.CRANE_WING, wu_hulls)


func _place_faction(faction: String, names: Array, ink: Color, center_x: float,
		columns: int, column_spacing: float, heading: float, formation: FleetMarker.Formation,
		source_ships: Array[Dictionary]) -> void:
	var marker := FleetMarker.new(self, FleetMarker.FleetSize.SMALL, roles, source_ships)
	marker.orient_symbol = true
	marker.tint_hulls = false
	var row_count := ceili(float(names.size()) / columns)
	for i in names.size():
		var row := floori(float(i) / columns)
		var column := i % columns
		var row_width := mini(columns, names.size() - row * columns)
		var x := center_x + (column - (row_width - 1) * 0.5) * column_spacing
		var z := (row - (row_count - 1) * 0.5) * 500.0
		var anchor := Node3D.new()
		anchor.name = "%s_%02d" % [faction, i + 1]
		anchor.position = Vector3(x, 0.0, z)
		anchor.rotation.y = heading
		add_child(anchor)
		_add_unit(anchor, _copy_hulls(anchor, FLEET_SHIP_COUNT, source_ships), marker, formation)
		var unit: FleetUnit = units.back()
		unit.affiliation = "%s 함대" % names[i]
		unit.faction = faction
		unit.ink = ink


func _build_navigation() -> HBoxContainer:
	var toolbar := super._build_navigation()
	toolbar.offset_left = -402.0
	var speed_label := Label.new()
	speed_label.text = "속도"
	speed_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	speed_label.add_theme_font_override("font", label_font)
	toolbar.add_child(speed_label)
	var speed_menu := OptionButton.new()
	speed_menu.name = "SimulationSpeed"
	speed_menu.custom_minimum_size.x = 68.0
	speed_menu.focus_mode = Control.FOCUS_NONE
	speed_menu.tooltip_text = "함대 이동 및 전투 속도"
	speed_menu.add_theme_font_override("font", label_font)
	speed_menu.get_popup().add_theme_font_override("font", label_font)
	for speed in SPEED_OPTIONS:
		speed_menu.add_item("%d×" % speed, speed)
	speed_menu.select(0)
	speed_menu.item_selected.connect(func(index: int) -> void:
		simulation_speed = speed_menu.get_item_id(index))
	toolbar.add_child(speed_menu)
	_build_recording_menu(toolbar)
	return toolbar


func _build_recording_menu(toolbar: HBoxContainer) -> void:
	var recorder := ScreenRecorder.new()
	recorder.name = "ScreenRecorder"
	add_child(recorder)
	var button := MenuButton.new()
	button.name = "RecordingMenu"
	button.text = "녹화"
	button.custom_minimum_size.x = 91.0
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_font_override("font", label_font)
	toolbar.add_child(button)
	var menu := button.get_popup()
	menu.add_theme_font_override("font", label_font)
	menu.add_item("녹화 시작", 0)
	menu.add_item("저장 폴더 열기", 1)
	menu.id_pressed.connect(func(id: int) -> void:
		if id == 0:
			recorder.toggle()
		else:
			recorder.open_directory())

	var status := Label.new()
	status.add_theme_font_override("font", label_font)
	status.add_theme_color_override("font_shadow_color", Color("#0a111c"))
	status.add_theme_constant_override("shadow_offset_x", 1)
	status.add_theme_constant_override("shadow_offset_y", 1)
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	toolbar.get_parent().add_child(status)
	status.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	status.offset_left = -450.0
	status.offset_right = -18.0
	status.offset_top = 56.0
	recorder.status_changed.connect(func() -> void:
		var active := recorder.state == ScreenRecorder.State.RECORDING
		var saving := recorder.state == ScreenRecorder.State.SAVING
		button.text = "● 녹화 중" if active else "녹화"
		button.tooltip_text = recorder.last_clip if not recorder.last_clip.is_empty() else "게임 화면 녹화"
		menu.set_item_text(0, "녹화 중지" if active else "녹화 시작")
		menu.set_item_disabled(0, saving)
		status.text = recorder.message)


func _build_tactics() -> void:
	super._build_tactics()
	var column := panel.get_child(0) as VBoxContainer
	var group_row := HBoxContainer.new()
	column.add_child(group_row)
	group_button = _make_button(group_row, "그룹 만들기", label_font)
	group_button.pressed.connect(_create_fleet_group)
	ungroup_button = _make_button(group_row, "그룹 해제", label_font)
	ungroup_button.pressed.connect(_disband_fleet_group)
	gather_button = _make_button(group_row, "집결", label_font)
	gather_button.toggle_mode = true
	gather_button.pressed.connect(_toggle_gather)

	var formation_row := HBoxContainer.new()
	column.add_child(formation_row)
	var formation_label := Label.new()
	formation_label.text = "그룹 진형"
	formation_label.add_theme_font_override("font", label_font)
	formation_row.add_child(formation_label)
	group_formation_menu = OptionButton.new()
	group_formation_menu.allow_reselect = true
	group_formation_menu.add_theme_font_override("font", label_font)
	group_formation_menu.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	formation_row.add_child(group_formation_menu)
	group_formation_menu.add_item("종대", FleetMarker.Formation.COLUMN)
	group_formation_menu.add_item("쐐기", FleetMarker.Formation.WEDGE)
	group_formation_menu.add_item("어린진", FleetMarker.Formation.FISH_SCALE)
	group_formation_menu.add_item("원형", FleetMarker.Formation.CIRCLE)
	group_formation_menu.add_item("학익진", FleetMarker.Formation.CRANE_WING)
	group_formation_menu.item_selected.connect(_change_group_formation)
	_build_attack_menu(formation_row)
	_update_group_controls()


func _build_attack_menu(row: HBoxContainer) -> void:
	var attack_button := MenuButton.new()
	attack_button.text = "공격"
	attack_button.custom_minimum_size = Vector2(88, 30)
	attack_button.add_theme_font_override("font", label_font)
	row.add_child(attack_button)
	var weapons := attack_button.get_popup()
	weapons.add_theme_font_override("font", label_font)
	weapons.add_item("미사일", Combat.Weapon.MISSILE)
	weapons.add_item("레일건", Combat.Weapon.RAILGUN)
	weapons.add_item("레이저", Combat.Weapon.LASER)
	weapons.add_separator()
	weapons.add_item("연사 중지", STOP_REPEAT)
	weapons.id_pressed.connect(_choose_attack_weapon)

	attack_popup = PopupMenu.new()
	attack_popup.name = "AttackMode"
	attack_popup.add_theme_font_override("font", label_font)
	attack_popup.hide_on_item_selection = false
	attack_popup.add_item("", ATTACK_TARGET_LABEL)
	attack_popup.set_item_disabled(0, true)
	attack_popup.add_separator()
	attack_popup.add_item("1회", FIRE_ONCE)
	attack_popup.add_item("연사", FIRE_REPEAT)
	attack_popup.id_pressed.connect(_confirm_attack)
	attack_popup.popup_hide.connect(_cancel_attack_targeting)
	add_child(attack_popup)


func _choose_attack_weapon(id: int) -> void:
	if id == STOP_REPEAT:
		for source in selected_units:
			attacks.stop(source)
		return
	if selected_units.is_empty():
		return
	attack_sources.assign(selected_units)
	attack_weapon = id
	_set_order(Order.NONE)
	_clear_gestures()
	panel.hide()
	Input.set_default_cursor_shape(Input.CURSOR_CROSS)


func _unhandled_input(event: InputEvent) -> void:
	if _handle_orbit_input(event):
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and not event.echo and not units.is_empty():
		match event.keycode:
			KEY_3:
				spread_positions.clear()
				_cancel_zoom()
				var point := _active_unit().anchor.position
				focus = Vector2(point.x, point.z)
				span = THREE_D_VIEW_SPAN
				_update_camera()
				get_viewport().set_input_as_handled()
				return
			KEY_C:
				if _can_orbit():
					orbit_angles = Vector2.ZERO
					orbit_dragging = false
					_update_camera()
					get_viewport().set_input_as_handled()
					return
			KEY_ESCAPE:
				orbit_dragging = false
	if attack_weapon >= 0:
		if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
			_cancel_attack_targeting()
		elif event is InputEventMouseButton:
			match event.button_index:
				MOUSE_BUTTON_RIGHT:
					if event.pressed:
						_cancel_attack_targeting()
					get_viewport().set_input_as_handled()
					return
				MOUSE_BUTTON_LEFT:
					if not event.pressed and not panning:
						_choose_attack_target(event.position)
					get_viewport().set_input_as_handled()
					return
	super._unhandled_input(event)


func _choose_attack_target(point: Vector2) -> void:
	var nearest := -1
	var distance := INF
	for index in _units_at(point):
		if attack_sources.has(index) or attacks.combat.life[index] <= 0.0:
			continue
		var offset := point.distance_squared_to(_marker_center(index))
		if offset < distance:
			distance = offset
			nearest = index
	if nearest < 0:
		return
	attack_target = nearest
	attack_popup.set_item_text(0, units[nearest].affiliation)
	attack_popup.reset_size()
	attack_popup.position = Vector2i(get_viewport().get_final_transform() * point)
	attack_popup.popup()


func _confirm_attack(mode: int) -> void:
	if attack_target < 0 or (mode != FIRE_ONCE and mode != FIRE_REPEAT):
		return
	attacks.fire(attack_sources, attack_target, attack_weapon as Combat.Weapon, mode == FIRE_REPEAT)
	attack_popup.hide()
	_cancel_attack_targeting()


func _cancel_attack_targeting() -> void:
	if attack_weapon >= 0:
		Input.set_default_cursor_shape(Input.CURSOR_ARROW)
	attack_weapon = -1
	attack_target = -1
	attack_sources.clear()


func _set_selection(indices: Array[int]) -> void:
	var expanded: Array[int] = []
	for index in indices:
		var group: FleetGroup = fleet_groups.get(index)
		var members: Array[int] = [index]
		if group:
			members = group.members
		for member in members:
			if not expanded.has(member):
				expanded.append(member)
	super._set_selection(expanded)
	_update_group_controls()


func _selected_group() -> FleetGroup:
	if selected_units.is_empty():
		return null
	var group: FleetGroup = fleet_groups.get(selected_units[0])
	if group and group.members.size() == selected_units.size():
		return group
	return null


func _update_group_controls() -> void:
	var group := _selected_group()
	group_button.disabled = selected_units.size() < 2 or group != null
	ungroup_button.disabled = group == null
	gather_button.disabled = group == null
	group_formation_menu.disabled = group == null
	if group:
		title_label.text = "그룹 %d · 함대 %d개 · %d척" % [
			group.number, group.members.size(), _selected_ship_count()]
		group_formation_menu.select(group_formation_menu.get_item_index(group.formation))


func _create_fleet_group() -> void:
	if selected_units.size() < 2 or _selected_group():
		return
	var group := FleetGroup.new()
	group.members.assign(selected_units)
	group.number = next_group_number
	next_group_number += 1
	group.heading = _active_unit().anchor.rotation.y
	for member in group.members:
		fleet_groups[member] = group
	_apply_group_formation(group, true)
	_set_order(Order.NONE)
	_set_selection(group.members)


func _disband_fleet_group() -> void:
	var group := _selected_group()
	if not group:
		return
	for member in group.members:
		fleet_groups.erase(member)
	_set_order(Order.NONE)
	_set_selection(group.members)


func _set_order(value: Order) -> void:
	super._set_order(value)
	gathering = false
	gather_button.set_pressed_no_signal(false)


func _toggle_gather() -> void:
	var enable := not gathering and _selected_group() != null
	_set_order(Order.MOVE if enable else Order.NONE)
	gathering = enable
	gather_button.set_pressed_no_signal(enable)
	move_button.set_pressed_no_signal(false)


func _update_status() -> void:
	super._update_status()
	if gathering:
		status_label.text = "지도에서 그룹 집결 지점을 클릭하세요"


func _issue_order(pixel: Vector2) -> void:
	if not gathering:
		super._issue_order(pixel)
		return
	var group := _selected_group()
	var point: Variant = _game_point(pixel)
	if group and _valid_target(point):
		_send_group_to(group, point)
		_set_order(Order.NONE)


func _move_selected(target: Vector3, facing: Variant = null) -> void:
	var group := _selected_group()
	if group:
		if facing != null:
			group.heading = facing
		_send_group_to(group, target)
		return

	var origin := _active_unit().anchor.position
	for index in selected_units:
		if not _valid_target(target + units[index].anchor.position - origin):
			return
	for index in selected_units:
		var unit := units[index]
		_order_fleet_move(unit, target + unit.anchor.position - origin, facing)


func _order_fleet_move(unit: FleetUnit, destination: Vector3, facing: Variant = null) -> void:
	var motion: SingleFleetMotion = unit.motion
	motion.move_to(unit.anchor, destination, facing, true)


func _change_group_formation(item: int) -> void:
	var group := _selected_group()
	if not group:
		return
	var center := _group_center(group)
	group.formation = group_formation_menu.get_item_id(item)
	_apply_group_formation(group, gathering)
	if not gathering:
		_send_group_to(group, center)


func _apply_group_formation(group: FleetGroup, replan: bool) -> void:
	for member in group.members:
		var unit := units[member]
		if unit.formation == group.formation:
			continue
		unit.formation = group.formation
		var motion: SingleFleetMotion = unit.motion
		motion.set_formation_slots(_formation_slots(unit.ships.size(), group.formation))
		if replan:
			if motion.has_fleet_order():
				var facing: Variant = motion.arrival_yaw if motion.has_arrival_yaw else null
				_order_fleet_move(unit, motion.destination, facing)
			else:
				var facing := motion.arrival_yaw if motion.turning else motion.yaw
				motion.move_to(unit.anchor, motion.position, facing)


func _group_center(group: FleetGroup) -> Vector3:
	var center := Vector3.ZERO
	for member in group.members:
		var unit := units[member]
		if group.rally_center != null and unit.motion.moving and not unit.motion.turning:
			return group.rally_center
		center += unit.anchor.position
	return center / group.members.size()


func _send_group_to(group: FleetGroup, target: Vector3) -> void:
	var offsets := _group_offsets(group)
	var low := Vector2.ZERO
	var high := Vector2.ZERO
	for point in offsets:
		low = low.min(Vector2(point.x, point.z))
		high = high.max(Vector2(point.x, point.z))
	var bounds: Rect2 = MAP_SCRIPT.MAP.grow(-1.0)
	var center := Vector2(target.x, target.z).clamp(bounds.position - low, bounds.end - high)
	var rally := Vector3(center.x, 0.0, center.y)
	group.rally_center = rally
	for i in group.members.size():
		var unit := units[group.members[i]]
		_order_fleet_move(unit, rally + offsets[i], group.heading)


func _group_offsets(group: FleetGroup) -> Array[Vector3]:
	var offsets: Array[Vector3] = []
	var center := Vector3.ZERO
	var rotation := Basis(Vector3.UP, group.heading)
	var count := group.members.size()
	for i in count:
		var point := Vector2.ZERO
		if group.formation == FleetMarker.Formation.CIRCLE:
			var radius := GROUP_SPACING / (2.0 * sin(PI / count))
			point = Vector2.from_angle(TAU * i / count) * radius
		elif i > 0:
			point = _rank_position(i - 1, group.formation) * (GROUP_SPACING * 0.5)
		var offset := rotation * Vector3(point.x, 0.0, point.y)
		offsets.append(offset)
		center += offset
	center /= count
	for i in count:
		offsets[i] -= center
	return offsets


func _units_at(point: Vector2) -> Array[int]:
	var hits := super._units_at(point)
	for i in units.size():
		if not hits.has(i) and _fleet_label_rect(i).has_point(point):
			hits.append(i)
	var distinct: Array[int] = []
	var seen_groups: Dictionary[FleetGroup, bool] = {}
	for index in hits:
		var group: FleetGroup = fleet_groups.get(index)
		if not group or not seen_groups.has(group):
			distinct.append(index)
		if group:
			seen_groups[group] = true
	return distinct


func _fleet_label_rect(index: int) -> Rect2:
	var view := get_viewport().get_visible_rect()
	var unit := units[index]
	if camera.is_position_behind(unit.anchor.position):
		return Rect2()
	var area := _fleet_area(index)
	var width := label_font.get_string_size(unit.affiliation, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x
	var baseline := area.end.y + 15.0
	if not view.intersects(area) or baseline < 67.0 or baseline >= view.end.y - 44.0:
		return Rect2()
	return Rect2(area.get_center().x - width * 0.5 - 4.0, baseline - 13.0, width + 8.0, 17.0)


func _process(delta: float) -> void:
	super._process(delta)
	if _can_orbit():
		_update_terrain_focus()
	if attacks == null:
		return
	if not paused:
		attacks.advance(delta * simulation_speed)
		_update_attack_links(delta)
	attack_effects.visible = units[0].anchor.visible and not attacks.active_shots.is_empty()
	var shots: Array[Dictionary] = []
	var poses: Array[Transform3D] = []
	var next_origins: Dictionary[int, Vector3] = {}
	for sample in attacks.active_shots:
		var source := units[int(sample.source)]
		var source_ship: int = sample.source_ship
		var motion: SingleFleetMotion = source.motion
		var muzzle: Vector3 = muzzle_origins.get(sample.emitter,
			motion.positions[source_ship] + Basis(Vector3.UP, motion.headings[source_ship]).x
			* LENGTHS[source.roles[source_ship]] * FORMATION_SCALE * 0.5)
		next_origins[sample.emitter] = muzzle
		if not attack_effects.visible:
			continue
		var target := units[int(sample.target)]
		var shot := sample.duplicate()
		shot.source = poses.size()
		poses.append(Transform3D(Basis.IDENTITY, muzzle))
		shot.target = poses.size()
		poses.append(Transform3D(Basis.IDENTITY, target.motion.positions[int(sample.target_ship)]))
		shots.append(shot)
	muzzle_origins = next_origins
	if attack_effects.visible:
		attack_effects.render(shots, poses, camera, 2.35)


func _update_attack_links(delta: float) -> void:
	for link in attack_links.keys():
		var age := attack_links[link] + delta
		if age >= ATTACK_LINK_DURATION:
			attack_links.erase(link)
		else:
			attack_links[link] = age
	for shot in attacks.launched_shots:
		var link := Vector3i(shot.source, shot.target, shot.weapon)
		attack_links[link] = 0.0


func _draw_attack_links() -> void:
	if marker_opacity <= 0.01:
		return
	for link in attack_links:
		if camera.is_position_behind(units[link.x].anchor.position) \
				or camera.is_position_behind(units[link.y].anchor.position):
			continue
		Combat.draw_overview_fire_link(selection, link.z as Combat.Weapon,
			_marker_center(link.x), _marker_center(link.y),
			attack_links[link] / ATTACK_LINK_DURATION, marker_opacity)


func _tactical_attack_point(fleet_index: int, ship_index: int) -> Vector2:
	var unit := units[fleet_index]
	var position: Vector3 = unit.motion.positions[ship_index]
	var offset := camera.unproject_position(position) - camera.unproject_position(unit.anchor.position)
	return _marker_center(fleet_index) + (offset * 0.48).limit_length(28.0 * _unit_marker_scale(fleet_index))


func _draw_attack_shots(impacts: bool) -> void:
	if attacks == null or marker_opacity <= 0.01:
		return
	for shot in attacks.active_shots:
		if shot.impact != impacts:
			continue
		var target := _tactical_attack_point(shot.target, shot.target_ship)
		if impacts and target.y < 64.0:
			continue
		var origin := _tactical_attack_point(shot.source, shot.source_ship)
		attacks.combat.draw_shot(selection, shot, origin, target, marker_opacity,
			maxf(0.85, _unit_marker_scale(shot.target)))


func _draw_fleet_impacts() -> void:
	_draw_attack_shots(true)
	if attacks == null or marker_opacity <= 0.01:
		return
	for index in units.size():
		var shot := attacks.combat.overview_hits[index]
		if shot.is_empty() or attacks.combat.overview_hit_age[index] >= Combat.OVERVIEW_FLASH_DURATION:
			continue
		var point := _tactical_attack_point(index, shot.target_ship)
		if point.y >= 64.0:
			attacks.combat.draw_overview_flash(selection, point, index, marker_opacity, _unit_marker_scale(index))


func _draw_attack_life(index: int) -> void:
	if attacks == null or marker_opacity <= 0.01 or attacks.combat.life_fraction(index) >= 1.0:
		return
	var unit := units[index]
	var scale_factor := _unit_marker_scale(index)
	var center := _marker_center(index)
	var hull := unit.marker.hull_area(center, -unit.anchor.rotation.y, scale_factor)
	var content := unit.marker.roster_area(hull, scale_factor, _unit_roster(index))
	var symbol := unit.marker.symbol_position(center, content, scale_factor)
	var offset := Vector2(-32.0, FleetMarker.SYMBOL_HALF_HEIGHT + 1.0) * scale_factor
	var gauge := Rect2(symbol + offset, Vector2(64.0, 7.0) * scale_factor)
	selection.draw_rect(gauge, Color("#451d2b", marker_opacity))
	var fill := gauge.grow(-scale_factor)
	fill.size.x *= attacks.combat.life_fraction(index)
	selection.draw_rect(fill, Color(Combat.FORMATION_COLOR, marker_opacity))
	selection.draw_rect(gauge, Color("#9c4655", marker_opacity), false, scale_factor)


func _draw_fleet_labels() -> void:
	_draw_attack_links()
	_draw_attack_shots(false)
	for i in units.size():
		_draw_attack_life(i)
		var rect := _fleet_label_rect(i)
		if not rect.has_area():
			continue
		var unit := units[i]
		selection.draw_rect(rect, Color("#101a29d9"))
		selection.draw_string(label_font, rect.position + Vector2(4.0, 13.0),
			unit.affiliation, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, unit.ink)


func _navigation_hint() -> String:
	if attack_weapon >= 0:
		return "Left: choose target   Right / Esc: cancel attack targeting"
	if _can_orbit():
		return "Ctrl + left drag: orbit   C: reset view   Wheel: zoom   Middle drag: pan   Right: orders"
	return super._navigation_hint() + "   3: 3D view"


func _draw_fleet_overlay() -> void:
	super._draw_fleet_overlay()
	if units.is_empty():
		return
	var y := get_viewport().get_visible_rect().end.y - 16.0
	selection.draw_rect(Rect2(16.0, y - 18.0, 292.0, 28.0), Color("#101a29"))
	selection.draw_string(label_font, Vector2(27.0, y), "오  %d개 함대" % WU_NAMES.size(),
		HORIZONTAL_ALIGNMENT_LEFT, -1, 14, WU_COLOR)
	selection.draw_string(label_font, Vector2(117.0, y), "위  %d개 함대" % WEI_NAMES.size(),
		HORIZONTAL_ALIGNMENT_LEFT, -1, 14, WEI_COLOR)
	selection.draw_string(label_font, Vector2(216.0, y), "촉  %d개 함대" % SHU_NAMES.size(),
		HORIZONTAL_ALIGNMENT_LEFT, -1, 14, SHU_COLOR)
