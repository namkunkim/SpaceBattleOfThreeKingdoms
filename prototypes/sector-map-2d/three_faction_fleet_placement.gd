extends "res://shu_fleet_controls.gd"

const TRANSIT_TERRAIN := preload("res://sector_transit_terrain.gd")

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
var mapped_terrain: Node3D


func _ready() -> void:
	label_font.font_names = PackedStringArray(["Malgun Gothic", "Noto Sans CJK KR", "sans-serif"])
	super._ready()
	if not units.is_empty():
		_set_selection([])
		_show_overview()


func build_clouds() -> void:
	mapped_terrain = TRANSIT_TERRAIN.new()
	mapped_terrain.name = "MappedTerrain"
	add_child(mapped_terrain)
	mapped_terrain.build_gas(map, MAP_SCRIPT.MAP)


func build_asteroids() -> void:
	super.build_asteroids()
	mapped_terrain.build_rock_details(map)


func _update_camera() -> void:
	super._update_camera()
	mapped_terrain.visible = map_opacity < 1.0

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
	_update_group_controls()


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
	panel.visible = not selected_units.is_empty()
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


func _draw_fleet_labels() -> void:
	for i in units.size():
		var rect := _fleet_label_rect(i)
		if not rect.has_area():
			continue
		var unit := units[i]
		selection.draw_rect(rect, Color("#101a29d9"))
		selection.draw_string(label_font, rect.position + Vector2(4.0, 13.0),
			unit.affiliation, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, unit.ink)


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
