extends Node2D

const Fire := preload("res://view/sector/sector_fire_effects.gd")
const Marker := preload("res://view/sector/sector_fleet_marker.gd")
const SectorMap := preload("res://view/sector/sector_map.gd")
const CombatHex := preload("res://scripts/sector/sector_combat_hex.gd")
const OperationRules := preload("res://scripts/sector/sector_operation_victory.gd")
const Hex := BattleCommands.HexRules
const RANGE_EDGE_NEIGHBORS := [Vector2i(0, 1), Vector2i(-1, 1), Vector2i(-1, 0),
	Vector2i(0, -1), Vector2i(1, -1), Vector2i(1, 0)]
const RANGE_STYLES := {
	"detect": ["탐지", Color("#d9e5f2")],
	"intercept": ["레일건", Color("#ffce87")],
	"artillery": ["미사일", Color("#fa949d")],
	"fighter": ["전투기", Color("#c6aaff")],
	"line_fire": ["레이저", Color("#86e4ce")],
}
const FIGHTER_TIME := 1.5
const FLASH_TIME := 0.56
const VOLLEY_WINDOW := 0.5
const MAP_LINK_TIME := 0.65
const HEX_DOT_STEP := 5.0
const HEX_DOT_SIZE := 1.25
const HEX_OFFSET_SETTLE_TIME := 0.16
const HEX_MARKER_WIDTH_RATIO := 0.60
var _hex_grid_key: Array = []
var _hex_grid_dots := PackedVector2Array()
var _fleet_map_offsets := {}

var battle: Node
var fire_3d: Fire
var fleet_marker := Marker.new()
var events: Array[Dictionary] = []

func add_salvo(event: Dictionary) -> void:
	var value: Dictionary = event.value
	var from = battle.by_id(event.sq)
	var to = battle.by_id(event.other)
	var satellite_origin: Variant = value.get("origin")
	var satellite: bool = int(event.sq) == -1 and value.has("site") \
		and satellite_origin is Vector2 and satellite_origin.is_finite()
	if satellite:
		if not _satellite_target_visible(event.other):
			return
	elif from == null or to == null or from.contact == "lost" or to.contact == "lost":
		return
	var side: int = int(value.side) if satellite else from.side
	var salvo := {
		"source": event.sq, "target": event.other,
		"from": satellite_origin if satellite else from.pos, "to": to.pos,
		"source_offset": Vector2.ZERO if satellite else _fleet_map_offset(from),
		"target_offset": _fleet_map_offset(to),
		"cat": value.cat, "hit": bool(value.hit), "age": 0.0, "map_age": 0.0,
		"seed": hash([event.tick, event.sq, event.other, value.cat]),
		"n": maxi(1, roundi(float(value.get("n", 1)))),
		"tint": Color("#a8e9ff") if side == 0 else Color("#ffc274"),
	}
	if satellite:
		salvo["satellite"] = value.satellite
		salvo["site"] = value.site
		salvo.seed = hash([event.tick, value.site, value.satellite, event.other])
	events.append(salvo)


func _satellite_target_visible(id: int) -> bool:
	if id < 0:
		return false
	var target = battle.by_id(id)
	return target != null and target.contact in ["", "confirmed"]

func _process(delta: float) -> void:
	var state: String = battle.G.get("state", "")
	if state == "play" or state == "end":
		var speed := float(battle.G.speed) * float(battle.G.slow) if state == "play" else 1.0
		var elapsed := minf(delta, 0.05) * speed
		for event in events:
			var flight := _flight_time(event.cat) + (0.0 if event.cat == "fighter" else VOLLEY_WINDOW)
			if event.hit and event.age < flight and event.age + elapsed >= flight:
				event["flash_age"] = 0.0
			elif event.has("flash_age"):
				event.flash_age += delta
			event.age += elapsed
			event.map_age += delta
		events = events.filter(func(e):
			var flight := _flight_time(e.cat) + (0.0 if e.cat == "fighter" else VOLLEY_WINDOW)
			return e.age < flight + FLASH_TIME or e.map_age < MAP_LINK_TIME or e.get("flash_age", FLASH_TIME) < FLASH_TIME)
	_update_fleet_map_offsets(delta)
	_update_spatial_fire()
	queue_redraw()

func _renderer():
	return battle.presentation.renderer if battle.presentation != null else null

func _flight_time(category: String) -> float:
	match category:
		"fighter": return FIGHTER_TIME
		"artillery": return 0.70
		_: return 0.20

func _weapon(category: String) -> int:
	match category:
		"artillery": return Fire.Weapon.MISSILE
		"line_fire": return Fire.Weapon.LASER
		_: return Fire.Weapon.RAILGUN

func _weapon_ink(weapon: int) -> Color:
	match weapon:
		Fire.Weapon.MISSILE: return Color("#ffd097")
		Fire.Weapon.RAILGUN: return Color("#ffba68")
		_: return Color("#a9e2ff")

func _contact_slots(id: int, category: String) -> Array:
	var fleet = battle.by_id(id)
	var renderer = _renderer()
	if renderer == null or fleet == null or fleet.contact not in ["", "confirmed"]:
		return []
	return renderer.shot_slots(id, category)

func _build_volley(event: Dictionary) -> Array:
	var sources := _contact_slots(event.source, event.cat)
	var targets := _contact_slots(event.target, "")
	var rng := RandomNumberGenerator.new()
	rng.seed = event.seed
	for i in range(sources.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var slot = sources[i]
		sources[i] = sources[j]
		sources[j] = slot
	var volleys := []
	# Cap visible emitters by the authoritative count, retaining a single trace for contacts without models.
	var count := clampi(mini(sources.size(), event.n), 1, 96)
	for i in count:
		volleys.append({
			"source": sources[i] if i < sources.size() else null,
			"target": targets[rng.randi_range(0, targets.size() - 1)] if not targets.is_empty() else null,
			"delay": floori(float(i) / 4.0) * VOLLEY_WINDOW / maxf(1.0, ceili(count / 4.0) - 1.0),
			"emitter": rng.randi(),
		})
	return volleys

func _world_endpoint(id: int, slot, fallback: Vector2, bow: bool) -> Vector3:
	var fleet = battle.by_id(id)
	if fleet == null or fleet.contact == "lost":
		return battle.w3(fallback, 0.25)
	if slot != null and slot.alive and fleet.contact in ["", "confirmed"]:
		return _renderer().bow_world(null, slot) if bow else slot.pos
	return battle.w3(fleet.pos, 0.25)

func _salvo_origin(event: Dictionary, slot, bow: bool) -> Vector3:
	if event.has("satellite"):
		var height := -SectorMap.FACILITY_CLEARANCE if int(event.satellite) < 0 else SectorMap.SYSTEM_ELEVATION
		var elevation := height * SectorMap.model_scale(battle.field())
		return battle.w3(event.from, elevation)
	return _world_endpoint(event.source, slot, event.from, bow)


func _shots_for(event: Dictionary) -> Array[Dictionary]:
	if event.has("satellite") and not _satellite_target_visible(event.target):
		return []
	if not event.has("volley"):
		event["volley"] = _build_volley(event)
	var flight := _flight_time(event.cat)
	var shots: Array[Dictionary] = []
	for sample in event.volley:
		var phase: float = event.age - sample.delay
		var impact := phase >= flight
		if phase < 0.0 or (impact and (not event.hit or phase >= flight + FLASH_TIME)):
			continue
		var origin := _salvo_origin(event, sample.source, true)
		var destination := _world_endpoint(event.target, sample.target, event.to, false)
		shots.append({
			"origin": origin, "aim": destination, "weapon": _weapon(event.cat),
			"progress": clampf((phase - flight) / FLASH_TIME if impact else phase / flight, 0.0, 1.0),
			"impact": impact, "emitter": sample.emitter,
		})
	return shots

func _update_spatial_fire() -> void:
	if battle.rig.detail_blend <= 0.10 or events.is_empty():
		if fire_3d.visible:
			fire_3d.clear()
			fire_3d.hide()
		return
	var shots: Array[Dictionary] = []
	for event in events:
		if event.cat != "fighter":
			shots.append_array(_shots_for(event))
	fire_3d.visible = not shots.is_empty()
	fire_3d.scale = Vector3.ONE * SectorMap.model_scale(battle.field())
	fire_3d.render(shots, battle.camera, 2.35)

func _draw() -> void:
	if battle.G.get("state") not in ["play", "pause", "end"]:
		return
	_draw_navigation_blockers()
	if battle.sector_hex_lines_visible() and battle.rig.detail_blend <= 0.001:
		_draw_sector_hex_grid()
	if battle.rig.overview and battle.rig.detail_blend <= 0.001 and not battle.hud_hidden and not battle.placing:
		_draw_operation_areas()
		for fleet: BattleViewModel.FleetView in battle.my_sel():
			_draw_selected_ranges(fleet)
	for fleet in battle.fleets:
		if not fleet.dead and fleet.contact in ["", "confirmed"] and not battle.camera.is_position_behind(battle.w3(fleet.pos)):
			_draw_fleet(fleet)
	if not battle.hud_hidden:
		if battle.has_method("sector_facility_context_at") and not battle.selected_facility.is_empty():
			var position: Vector2 = battle.view3d.facility_screen_point(battle.selected_facility)
			if position.is_finite():
				draw_arc(position, 18.0, 0.0, TAU, 32, Color(UiTheme.GOLD_HI, 0.95), 2.0, true)
		_draw_direction_preview()
		if battle.drag.get("mode") == "box":
			var box := Rect2(battle.drag.s, Vector2.ZERO).expand(battle.drag.c)
			draw_rect(box, Color(UiTheme.GOLD_HI, 0.08))
			draw_rect(box, Color(UiTheme.GOLD_HI, 0.85), false, 1.0)
	for event in events:
		if event.cat == "fighter":
			_draw_fighter_event(event)
		elif battle.rig.detail_blend < 0.65:
			_draw_map_volley(event)

func _draw_operation_areas() -> void:
	if battle.sim == null:
		return
	var operation: Dictionary = battle.sim.operation_snapshot()
	if operation.is_empty():
		return
	var fortress_label := "요새 공방 3칸" if int(operation.fortress_hp) > 0 else "요새 점령 3칸"
	var fortress_ink := Color("#e89272") if operation.occupation_active else Color("#e5b376")
	if operation.fortress_screened:
		fortress_label = "요새 엄호 중 · 3칸"
		fortress_ink = Color("#a9d4ae")
	_draw_operation_area(operation.fortress, OperationRules.SIEGE_CELLS, -PI * 0.5,
		fortress_ink, fortress_label)
	_draw_operation_area(operation.relay, OperationRules.RELAY_CELLS, PI * 0.5,
		Color("#8fc6e5"), "중파 수리 3칸")
	var outpost: Dictionary = operation.get("outpost", {})
	if not outpost.is_empty():
		var ink := Color("#90e6c2") if outpost.recon else Color("#80a9a9")
		_draw_operation_area(outpost.point, outpost.radius, -PI * 0.5, ink,
			"중계소 탐지·탄약 %d/1 · 2칸" % outpost.supply)
	var planet: Dictionary = operation.get("planet", {})
	if not planet.is_empty():
		var ink := Color("#f59ca7") if planet.active else Color("#ffd997")
		if planet.contested:
			ink = Color("#a9d4ae")
		var state := "경합" if planet.contested else ("점령" if planet.active else "방어")
		_draw_operation_area(planet.point, planet.radius, PI * 0.5, ink,
			"%s 거주 행성 · %s" % [planet.site, state])


func _draw_operation_area(point: Vector2, cells: int, angle: float, ink: Color, text: String) -> void:
	var anchor := _draw_combat_hex_boundary(point, cells, angle, ink, 0.40)
	var font: Font = fleet_marker.label_font
	var label: Vector2 = battle.w2s(anchor)
	label.x -= font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x * 0.5
	label.y += -8.0 if angle < 0.0 else 17.0
	draw_string_outline(font, label, text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, 3, Color("#0b1020"))
	draw_string(font, label, text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, ink)


func _draw_selected_ranges(fleet: BattleViewModel.FleetView) -> void:
	var state: FleetState = battle.sim.st.by_id(fleet.id)
	if state == null or state.dead:
		return
	var hex_mode := _hex_map_active()
	var groups := {}
	for category: String in RANGE_STYLES:
		var reach := float(fleet.ranges.get(category, 0.0))
		if category == "detect" and battle.sim.detect != null:
			reach = battle.sim.detect.view_range(state)
		if reach <= 0.0:
			continue
		var key := roundf(reach / CombatHex.CELL_DISTANCE) if hex_mode else snappedf(reach, 0.1)
		var style: Array = RANGE_STYLES[category]
		if not groups.has(key):
			groups[key] = {"names": PackedStringArray(), "ink": style[1]}
		groups[key].names.append(style[0])
	var position := state.pos if hex_mode else fleet.pos
	var font: Font = fleet_marker.label_font
	var index := 0
	for reach: float in groups:
		var entry: Dictionary = groups[reach]
		var ink: Color = entry.ink
		var angle := -0.45 + float(index) * 1.15
		var label_world: Vector2
		if hex_mode:
			label_world = _draw_combat_hex_boundary(position, int(reach), angle, ink)
		else:
			var center: Vector2 = battle.w2s(position)
			draw_arc(center, reach / battle.cam_z, 0.0, TAU, 80, Color(ink, 0.65), 1.4, true)
			label_world = position + Vector2.from_angle(angle) * reach
		var caption := "%s %d칸" % ["·".join(entry.names), int(reach)] if hex_mode else "%s %.1f" % ["·".join(entry.names), reach]
		var label: Vector2 = battle.w2s(label_world)
		label.x -= font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x * 0.5
		draw_string_outline(font, label, caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, 4, Color("#0b1020"))
		draw_string(font, label, caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, ink)
		index += 1

func _draw_combat_hex_boundary(position: Vector2, reach: int, angle: float, ink: Color, opacity := 0.68) -> Vector2:
	var scale := hex_scale()
	var origin := CombatHex.cell(position)
	var lines := PackedVector2Array()
	var label := Hex.center(origin) * scale
	var direction := Vector2.from_angle(angle)
	var best := -INF
	for q in range(-reach, reach + 1):
		for r in range(-reach, reach + 1):
			var offset := Vector2i(q, r)
			if Hex.cell_distance(Vector2i.ZERO, offset) != reach:
				continue
			var cell := Hex.center(origin + offset) * scale
			for side in 6:
				if Hex.cell_distance(Vector2i.ZERO, offset + RANGE_EDGE_NEIGHBORS[side]) <= reach:
					continue
				var a := cell + Vector2.from_angle(PI / 6.0 + side * TAU / 6.0) * Hex.RADIUS * scale
				var b := cell + Vector2.from_angle(PI / 6.0 + (side + 1) * TAU / 6.0) * Hex.RADIUS * scale
				lines.append(battle.w2s(a))
				lines.append(battle.w2s(b))
				var midpoint := (a + b) * 0.5
				var alignment := (midpoint - position).normalized().dot(direction)
				if alignment > best:
					best = alignment
					label = midpoint
	if not lines.is_empty():
		draw_multiline(lines, Color(ink, opacity), 1.4, true)
	return label

func _draw_navigation_blockers() -> void:
	var terrain: BattleTerrain = battle.sim.terrain
	if terrain == null:
		return
	var area := get_viewport_rect()
	var cursor := get_global_mouse_position()
	var hover_point := Vector2.INF
	if not battle.hud_hidden and area.has_point(cursor) and not battle.sector_controls._over_hud(cursor):
		hover_point = battle.s2w(cursor)
	var flat := float(battle.rig.detail_blend) <= 0.001
	if not flat and not hover_point.is_finite():
		return
	var over_blocker := false
	for polygon in terrain.navigation_blockers():
		var hovered := hover_point.is_finite() and Geometry2D.is_point_in_polygon(hover_point, polygon)
		over_blocker = over_blocker or hovered
		if flat:
			var vertices := PackedVector2Array()
			for point in polygon:
				vertices.append(battle.w2s(point))
			var fill := Color(SectorMap.BLOCKED_FILL, 0.34) if hovered else SectorMap.BLOCKED_FILL
			var edge := Color(SectorMap.BLOCKED_EDGE, 0.92) if hovered else SectorMap.BLOCKED_EDGE
			draw_colored_polygon(vertices, fill)
			vertices.append(vertices[0])
			draw_polyline(vertices, edge, 1.4, true)
	if over_blocker:
		var font: Font = fleet_marker.label_font
		var label := "통행 금지"
		var size := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 15) + Vector2(16, 8)
		var top_left := (cursor + Vector2(14, 14)).clamp(area.position, area.end - size)
		draw_rect(Rect2(top_left, size), Color("#291c22"))
		draw_string(font, top_left + Vector2(8, font.get_ascent(15) + 4), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color("#ffd6c4"))

func hex_scale() -> float:
	return CombatHex.GRID_SCALE

func hex_center(point: Vector2) -> Vector2:
	var scale := hex_scale()
	return Hex.center(CombatHex.cell(point)) * scale

func _hex_map_active() -> bool:
	return battle.sector_hex_active() and battle.rig.detail_blend <= 0.001

func _resting_map_offset(fleet: BattleViewModel.FleetView) -> Vector2:
	# The view model supplies the same tick-interpolated position as free movement.
	if not fleet.ppos.is_equal_approx(fleet.tpos):
		return Vector2.ZERO
	return hex_center(fleet.pos) - fleet.pos

func _update_fleet_map_offsets(delta: float) -> void:
	if not _hex_map_active():
		_fleet_map_offsets.clear()
		return
	var offsets := {}
	var step := Hex.RADIUS * hex_scale() * delta / HEX_OFFSET_SETTLE_TIME
	for fleet: BattleViewModel.FleetView in battle.fleets:
		if not fleet.dead and fleet.contact in ["", "confirmed"]:
			var target := _resting_map_offset(fleet)
			var previous: Vector2 = _fleet_map_offsets.get(fleet, target)
			if fleet.has_move and fleet.ppos.is_equal_approx(fleet.tpos):
				# Preserve the anchor when a waypoint requires an in-place turn.
				offsets[fleet] = previous
			else:
				offsets[fleet] = previous.move_toward(target, step)
	_fleet_map_offsets = offsets

func _fleet_map_offset(fleet: BattleViewModel.FleetView) -> Vector2:
	if not _hex_map_active():
		return Vector2.ZERO
	if _fleet_map_offsets.has(fleet):
		return _fleet_map_offsets[fleet]
	return _resting_map_offset(fleet)

func _fleet_map_position(fleet: BattleViewModel.FleetView) -> Vector2:
	return fleet.pos + _fleet_map_offset(fleet)

func _map_marker_scale(roster: int) -> float:
	if not _hex_map_active():
		return battle.rig.marker_scale()
	var hex_width: float = Hex.WIDTH * hex_scale() / battle.cam_z
	return hex_width * HEX_MARKER_WIDTH_RATIO / (2.0 * fleet_marker.marker_radius(1.0, roster))

func _draw_sector_hex_grid() -> void:
	var area := get_viewport_rect()
	var scale := hex_scale()
	var bounds := Rect2(Vector2.ZERO, battle.field())
	var grid_key := [area, battle.cam_pos, battle.cam_z, scale, bounds]
	if grid_key != _hex_grid_key:
		_hex_grid_key = grid_key
		_rebuild_hex_dots(area, bounds, scale)
	if not _hex_grid_dots.is_empty():
		draw_multiline(_hex_grid_dots, Color(0.55, 0.71, 0.85, 0.24), 1.0, true)
	if battle.hud_hidden:
		return
	var cursor := get_global_mouse_position()
	if area.has_point(cursor) and not battle.sector_controls._over_hud(cursor):
		var point: Vector2 = battle.s2w(cursor)
		var center := hex_center(point)
		if bounds.has_point(center):
			_draw_hex_outline_dots(center, scale, Color(0.66, 0.82, 0.98, 0.60))
	if not battle.marker.is_empty() and not battle.marker.foe:
		var center := hex_center(battle.marker.pos)
		if center.distance_to(battle.marker.pos) < 0.05:
			_draw_hex_outline_dots(center, scale, Color(1.0, 0.89, 0.63, 0.72))

func _rebuild_hex_dots(area: Rect2, bounds: Rect2, scale: float) -> void:
	_hex_grid_dots.clear()
	var row_height := Hex.ROW_HEIGHT * scale
	var width := Hex.WIDTH * scale
	var display_bounds := bounds.grow(Hex.RADIUS * scale)
	var low: Vector2 = battle.s2w(area.position)
	var high: Vector2 = battle.s2w(area.end)
	var corners := PackedVector2Array()
	for i in 4:
		corners.append(Vector2.from_angle(PI / 6.0 + i * TAU / 6.0) * Hex.RADIUS * scale / battle.cam_z)
	for row in range(floori(low.y / row_height) - 1, ceili(high.y / row_height) + 2):
		var shift := float(row) * 0.5
		for column in range(floori(low.x / width - shift) - 1, ceili(high.x / width - shift) + 2):
			var center := Hex.center(Vector2i(column, row)) * scale
			if not display_bounds.has_point(center):
				continue
			var on_screen: Vector2 = area.get_center() + (center - battle.cam_pos) / battle.cam_z
			for i in 3:
				_add_hex_dots(_hex_grid_dots, on_screen + corners[i], on_screen + corners[i + 1])

func _add_hex_dots(dots: PackedVector2Array, start: Vector2, finish: Vector2) -> void:
	var length := start.distance_to(finish)
	var axis := start.direction_to(finish)
	var offset := (length - floorf(length / HEX_DOT_STEP) * HEX_DOT_STEP) * 0.5
	while offset + HEX_DOT_SIZE <= length:
		dots.append(start + axis * offset)
		dots.append(start + axis * (offset + HEX_DOT_SIZE))
		offset += HEX_DOT_STEP

func _draw_hex_outline_dots(center: Vector2, scale: float, ink: Color) -> void:
	var dots := PackedVector2Array()
	var outline := PackedVector2Array()
	for i in 7:
		outline.append(battle.w2s(center + Vector2.from_angle(PI / 6.0 + i * TAU / 6.0) * Hex.RADIUS * scale))
	for i in 6:
		_add_hex_dots(dots, outline[i], outline[i + 1])
	if not dots.is_empty():
		draw_multiline(dots, ink, 1.0, true)

func _draw_direction_preview() -> void:
	if battle.presentation == null:
		return
	var preview: Dictionary = battle.presentation.touch.face_preview
	if preview.is_empty():
		return
	var from: Vector2 = battle.w2s(preview.p0)
	var to: Vector2 = battle.w2s(preview.p1)
	var axis := (to - from).normalized()
	var ink := Color("#d9e5a8")
	draw_line(from, to, ink, 1.7, true)
	draw_colored_polygon(PackedVector2Array([to, to - axis * 12.0 + axis.orthogonal() * 5.0, to - axis * 12.0 - axis.orthogonal() * 5.0]), ink)

func _draw_map_volley(event: Dictionary) -> void:
	if event.has("satellite") and not _satellite_target_visible(event.target):
		return
	var weapon := _weapon(event.cat)
	var ink := _weapon_ink(weapon)
	var opacity := 1.0 - smoothstep(0.25, 0.65, float(battle.rig.detail_blend))
	var source: Vector2 = battle.camera.unproject_position(_salvo_origin(event, null, false))
	var target: Vector2 = battle.camera.unproject_position(_world_endpoint(event.target, null, event.to, false))
	var source_offset := _fleet_effect_offset(event.source)
	var target_offset := _fleet_effect_offset(event.target)
	source += source_offset
	target += target_offset
	var link := 1.0 - smoothstep(0.25, MAP_LINK_TIME, float(event.map_age))
	if link > 0.0:
		var trace := Color(ink, opacity * link * 0.76)
		if weapon == Fire.Weapon.LASER:
			draw_line(source, target, trace, 1.8, true)
		elif weapon == Fire.Weapon.MISSILE:
			draw_dashed_line(source, target, trace, 1.8, 7.0, true, true)
		else:
			draw_dashed_line(source, target, trace, 1.5, 3.0, true, true)
	if battle.rig.marker_scale() > 0.49:
		for shot in _shots_for(event):
			var a: Vector2 = battle.camera.unproject_position(shot.origin) + source_offset
			var b: Vector2 = battle.camera.unproject_position(shot.aim) + target_offset
			if shot.impact:
				_draw_flash(b, ink, opacity * (1.0 - shot.progress))
			else:
				var start := a.lerp(b, 0.0 if weapon == Fire.Weapon.LASER else maxf(0.0, shot.progress - 0.16))
				var end := b if weapon == Fire.Weapon.LASER else a.lerp(b, shot.progress)
				draw_line(start, end, Color(ink, opacity * 0.8), 1.6, true)
	if event.has("flash_age"):
		var hit_opacity := opacity * (1.0 - smoothstep(0.13, FLASH_TIME, float(event.flash_age)))
		_draw_flash(target, ink, hit_opacity)
		var fleet = battle.by_id(event.target)
		if fleet != null and fleet.contact in ["", "confirmed"]:
			var frame := Rect2(target + Vector2(-14.0, -19.0), Vector2(28.0, 3.0))
			draw_rect(frame, Color("#080d19", hit_opacity))
			draw_rect(Rect2(frame.position, Vector2(frame.size.x * BattleSource.strength_frac(fleet), frame.size.y)), Color(ink, hit_opacity))

func _fleet_effect_offset(id: int) -> Vector2:
	if not _hex_map_active():
		return Vector2.ZERO
	var fleet = battle.by_id(id)
	if fleet != null and fleet.contact != "lost":
		return battle.w2s(_fleet_map_position(fleet)) - battle.w2s(fleet.pos)
	return Vector2.ZERO

func _draw_flash(point: Vector2, ink: Color, opacity: float) -> void:
	draw_circle(point, 5.0, Color(ink, opacity * 0.42), true, -1.0, true)
	draw_circle(point, 2.1, Color(Color.WHITE, opacity), true, -1.0, true)

func _draw_fighter_event(event: Dictionary) -> void:
	if event.age < FIGHTER_TIME:
		_draw_fighter_pass(event, clampf(event.age / FIGHTER_TIME, 0.0, 1.0))
	elif event.hit:
		var progress := 1.0 - smoothstep(0.17, FLASH_TIME, float(event.age) - FIGHTER_TIME)
		_draw_flash(battle.w2s(_fighter_map_position(event, "to", "target_offset")), event.tint, progress)

func _fighter_map_position(event: Dictionary, position_key: String, offset_key: String) -> Vector2:
	var position: Vector2 = event[position_key]
	return position + event.get(offset_key, Vector2.ZERO) if _hex_map_active() else position

func _draw_fighter_pass(event: Dictionary, phase: float) -> void:
	var source := _fighter_map_position(event, "from", "source_offset")
	var destination := _fighter_map_position(event, "to", "target_offset")
	var flight_position := source.lerp(destination, phase)
	var axis := source.direction_to(destination) if source != destination else (Vector2(event.to) - Vector2(event.from)).normalized()
	var height := 2.5 * SectorMap.model_scale(battle.field()) * sin(PI * phase) if not battle.rig.overview else 0.0
	var point: Vector2 = battle.camera.unproject_position(battle.w3(flight_position, height))
	var aft: Vector2 = battle.camera.unproject_position(battle.w3(flight_position - axis * 6.0, height))
	var forward := (point - aft).normalized()
	var side := forward.orthogonal()
	var tint: Color = event.tint.lightened(0.40)
	var target: Vector2 = battle.w2s(destination)
	draw_arc(target, 16.0, 0.0, TAU, 32, Color(tint, 0.60), 1.5, true)
	for i in range(-1, 2):
		var nose := point + side * i * 14.0 - forward * absf(i) * 7.0
		var wing := side * 5.5
		var hull := PackedVector2Array([nose + forward * 6.0, nose - forward * 3.3 + wing, nose - forward * 3.3 - wing])
		draw_line(nose - forward * 23.0, nose - forward * 4.0, Color(tint, 0.52), 1.8, true)
		draw_colored_polygon(hull, tint)
		draw_polyline(PackedVector2Array([hull[0], hull[1], hull[2], hull[0]]), Color("#071429"), 1.3, true)

func fleet_area(fleet: BattleViewModel.FleetView) -> Rect2:
	var center: Vector2 = battle.w2s(_fleet_map_position(fleet))
	if battle.sector_controls != null:
		center = battle.sector_controls.choice_positions.get(fleet.id, center)
	var opacity := 1.0 - smoothstep(0.10, 0.42, float(battle.rig.detail_blend))
	var roster: int = battle.rig.roster_count()
	var scale := _map_marker_scale(roster)
	if battle.sector_controls != null and battle.sector_controls.choice_positions.has(fleet.id):
		scale = minf(battle.rig.marker_scale(), 0.45)
		roster = 0
	var radius := fleet_marker.marker_radius(scale, roster)
	if opacity > 0.02:
		return Rect2(center - Vector2.ONE * (radius + 5), Vector2.ONE * (radius * 2 + 10))
	var renderer = battle.presentation.renderer if battle.presentation != null else null
	return renderer.fleet_screen_area(fleet.id, battle.camera, center) if renderer != null else Rect2(center - Vector2.ONE * 10, Vector2.ONE * 20)

func _draw_fleet(fleet: BattleViewModel.FleetView) -> void:
	var center: Vector2 = battle.w2s(_fleet_map_position(fleet))
	if not get_viewport_rect().grow(180.0).has_point(center) or battle.presentation == null:
		return
	var selected: bool = battle.selected.has(fleet) or battle.inspect == fleet
	var renderer = battle.presentation.renderer
	var blend: float = battle.rig.detail_blend
	var opacity := 1.0 - smoothstep(0.10, 0.42, blend)
	var ink := fleet_marker.tint(fleet)
	if fleet.has_move and selected:
		var destination: Vector2 = battle.w2s(fleet.move_to)
		draw_dashed_line(center, destination, Color(ink, 0.76), 1.2, 7.0, true, true)
		if battle.sector_hex_active() and fleet.side == 0:
			for waypoint: Vector2 in battle.sim.st.by_id(fleet.id).route:
				var next: Vector2 = battle.w2s(waypoint)
				draw_dashed_line(destination, next, Color(ink, 0.76), 1.2, 7.0, true, true)
				destination = next
		draw_circle(destination, 4.0, ink, false, 1.2, true)
	if opacity > 0.02:
		var roster: int = battle.rig.roster_count()
		var scale := _map_marker_scale(roster)
		if battle.sector_controls != null and battle.sector_controls.choice_positions.has(fleet.id):
			center = battle.sector_controls.choice_positions[fleet.id]
			scale = minf(battle.rig.marker_scale(), 0.45)
			roster = 0
		fleet_marker.draw(self, fleet, center, scale, opacity, roster, renderer, selected)
	if blend > 0.42:
		var area: Rect2 = renderer.fleet_screen_area(fleet.id, battle.camera, center)
		if selected:
			draw_rect(area, Color(ink, 0.80), false, 1.0)
		fleet_marker.draw_label(self, fleet.fname + " 함대", Vector2(area.get_center().x, area.end.y + 12), ink)
