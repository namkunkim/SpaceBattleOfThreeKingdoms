extends Node2D

const Fire := preload("res://view/sector/sector_fire_effects.gd")
const Marker := preload("res://view/sector/sector_fleet_marker.gd")
const SectorMap := preload("res://view/sector/sector_map.gd")
const CombatHex := preload("res://scripts/sector/sector_combat_hex.gd")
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
const HUD_FLEET_LABEL_SIZE := Vector2(100.0, 24.0)
const HUD_FLEET_LABEL_GAP := 6.0
const ENEMY_CLUSTER_DISTANCE := 78.0
const MOVE_INK := Color("#82f0ef")
const FACING_INK := Color("#ffe2a2")
var _hud_fleet_labels: Dictionary[int, Rect2] = {}
var _range_labels: Array[Dictionary] = []
var _hex_grid_key: Array = []
var _hex_grid_dots := PackedVector2Array()
var _fleet_map_offsets := {}

var battle: Node
var fire_3d: Fire
var fleet_marker := Marker.new()
var events: Array[Dictionary] = []

func add_salvo(event: Dictionary) -> void:
	var from = battle.by_id(event.sq)
	var to = battle.by_id(event.other)
	if from == null or to == null or from.contact == "lost" or to.contact == "lost":
		return
	events.append({
		"source": event.sq, "target": event.other, "from": from.pos, "to": to.pos,
		"source_offset": _fleet_map_offset(from), "target_offset": _fleet_map_offset(to),
		"cat": event.value.cat, "hit": bool(event.value.hit), "age": 0.0, "map_age": 0.0,
		"seed": hash([event.tick, event.sq, event.other, event.value.cat]),
		"n": maxi(1, roundi(float(event.value.get("n", 1)))),
		"tint": Color("#a8e9ff") if from.side == 0 else Color("#ffc274"),
	})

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

func _shots_for(event: Dictionary) -> Array[Dictionary]:
	if not event.has("volley"):
		event["volley"] = _build_volley(event)
	var flight := _flight_time(event.cat)
	var shots: Array[Dictionary] = []
	for sample in event.volley:
		var phase: float = event.age - sample.delay
		var impact := phase >= flight
		if phase < 0.0 or (impact and (not event.hit or phase >= flight + FLASH_TIME)):
			continue
		var origin := _world_endpoint(event.source, sample.source, event.from, true)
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
	_hud_fleet_labels.clear()
	_range_labels.clear()
	if battle.G.get("state") not in ["play", "pause", "end"]:
		return
	if battle.rig.overview and battle.rig.detail_blend <= 0.001:
		_draw_navigation_blockers()
	if battle.sector_hex_lines_visible() and battle.rig.detail_blend <= 0.001:
		_draw_sector_hex_grid()
	if battle.rig.overview and battle.rig.detail_blend <= 0.001 and not battle.hud_hidden and not battle.placing:
		var selection: Array = battle.my_sel()
		if _hex_map_active() and selection.size() > 1:
			_draw_group_hex_ranges(selection)
		else:
			for fleet: BattleViewModel.FleetView in selection:
				_draw_selected_ranges(fleet)
	for fleet in battle.fleets:
		if not fleet.dead and fleet.contact in ["", "confirmed"] and not battle.camera.is_position_behind(battle.w3(fleet.pos)):
			_draw_fleet(fleet)
	if not battle.hud_hidden:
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
	if _hex_map_active() and not battle.hud_hidden:
		_draw_compact_map_labels(_draw_hud_fleet_labels())
		_draw_move_pulse()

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
	var index := 0
	for reach: float in groups:
		var entry: Dictionary = groups[reach]
		var ink: Color = entry.ink
		var angle := -0.45 + float(index) * 1.15
		var label_world: Vector2
		if hex_mode:
			var cells := {}
			_add_combat_hex_cells(cells, CombatHex.cell(position), int(reach))
			label_world = _draw_combat_hex_boundary(cells, position, angle, ink)
		else:
			var center: Vector2 = battle.w2s(position)
			draw_arc(center, reach / battle.cam_z, 0.0, TAU, 80, Color(ink, 0.65), 1.4, true)
			label_world = position + Vector2.from_angle(angle) * reach
		var name := "공격" if hex_mode and battle.rig.roster_count() == 0 and not entry.names.has("탐지") else "·".join(entry.names)
		var caption := "%s %d칸" % [name, int(reach)] if hex_mode else "%s %.1f" % [name, reach]
		_draw_range_label(label_world, caption, ink)
		index += 1

func _draw_group_hex_ranges(selection: Array) -> void:
	var detection := {}
	var weapons := {}
	var detection_steps: Array[int] = []
	var weapon_steps: Array[int] = []
	var center := Vector2.ZERO
	var count := 0
	for fleet: BattleViewModel.FleetView in selection:
		var state: FleetState = battle.sim.st.by_id(fleet.id)
		if state == null or state.dead:
			continue
		var cell := CombatHex.cell(state.pos)
		center += state.pos
		count += 1
		if battle.sim.detect != null:
			var reach := roundi(battle.sim.detect.view_range(state) / CombatHex.CELL_DISTANCE)
			if reach > 0:
				_add_combat_hex_cells(detection, cell, reach)
				detection_steps.append(reach)
		var weapon_range := 0.0
		for category: String in CombatHex.WEAPON_CELLS:
			weapon_range = maxf(weapon_range, float(fleet.ranges.get(category, 0.0)))
		var reach := roundi(weapon_range / CombatHex.CELL_DISTANCE)
		if reach > 0:
			_add_combat_hex_cells(weapons, cell, reach)
			weapon_steps.append(reach)
	if count == 0:
		return
	center /= count
	if not detection.is_empty():
		var ink: Color = RANGE_STYLES.detect[1]
		var label := _draw_combat_hex_boundary(detection, center, -0.75, ink)
		_draw_range_label(label, _group_range_caption("그룹 탐지", detection_steps), ink)
	if not weapons.is_empty():
		var ink: Color = RANGE_STYLES.intercept[1]
		var label := _draw_combat_hex_boundary(weapons, center, 0.78, ink)
		_draw_range_label(label, _group_range_caption("그룹 공격", weapon_steps), ink)

func _group_range_caption(title: String, steps: Array[int]) -> String:
	return "%s %d칸" % [title, steps[0]] if steps.min() == steps.max() else "%s %d–%d칸" % [title, steps.min(), steps.max()]

func _draw_range_label(world_point: Vector2, caption: String, ink: Color) -> void:
	_range_labels.append({"point": battle.w2s(world_point), "text": caption, "ink": ink})

func _add_combat_hex_cells(cells: Dictionary, origin: Vector2i, reach: int) -> void:
	for q in range(-reach, reach + 1):
		for r in range(maxi(-reach, -q - reach), mini(reach, -q + reach) + 1):
			cells[origin + Vector2i(q, r)] = true

func _combat_hex_outline(cells: Dictionary) -> PackedVector2Array:
	var scale := hex_scale()
	var lines := PackedVector2Array()
	var corners := PackedVector2Array()
	for i in 6:
		corners.append(Vector2.from_angle(PI / 6.0 + i * TAU / 6.0) * Hex.RADIUS * scale)
	for coord: Vector2i in cells:
		var cell := Hex.center(coord) * scale
		for side in 6:
			if not cells.has(coord + RANGE_EDGE_NEIGHBORS[side]):
				lines.append(cell + corners[side])
				lines.append(cell + corners[(side + 1) % 6])
	return lines

func _draw_combat_hex_boundary(cells: Dictionary, position: Vector2, angle: float, ink: Color) -> Vector2:
	var lines := _combat_hex_outline(cells)
	var label := position
	var direction := Vector2.from_angle(angle)
	var best := -INF
	for i in range(0, lines.size(), 2):
		var midpoint := (lines[i] + lines[i + 1]) * 0.5
		var alignment := (midpoint - position).normalized().dot(direction)
		if alignment > best:
			best = alignment
			label = midpoint
		lines[i] = battle.w2s(lines[i])
		lines[i + 1] = battle.w2s(lines[i + 1])
	if not lines.is_empty():
		draw_multiline(lines, Color(ink, 0.68), 1.4, true)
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
	var over_blocker := false
	for polygon in terrain.navigation_blockers():
		var vertices := PackedVector2Array()
		for point in polygon:
			vertices.append(battle.w2s(point))
		var hovered := hover_point.is_finite() and Geometry2D.is_point_in_polygon(hover_point, polygon)
		over_blocker = over_blocker or hovered
		draw_colored_polygon(vertices, Color(0.86, 0.30, 0.24, 0.34 if hovered else 0.23))
		vertices.append(vertices[0])
		draw_polyline(vertices, Color(1.0, 0.57, 0.42, 0.92 if hovered else 0.58), 1.4, true)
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
		var zoom_fraction: float = battle.cam_z / battle.rig.overview_zoom()
		var alpha := lerpf(0.24, 0.12, smoothstep(0.65, 1.0, zoom_fraction))
		draw_multiline(_hex_grid_dots, Color(0.55, 0.71, 0.85, alpha), 1.0, true)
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
	var weapon := _weapon(event.cat)
	var ink := _weapon_ink(weapon)
	var opacity := 1.0 - smoothstep(0.25, 0.65, float(battle.rig.detail_blend))
	var source: Vector2 = battle.camera.unproject_position(_world_endpoint(event.source, null, event.from, false))
	var target: Vector2 = battle.camera.unproject_position(_world_endpoint(event.target, null, event.to, false))
	var source_offset := _fleet_effect_offset(event.source)
	var target_offset := _fleet_effect_offset(event.target)
	source += source_offset
	target += target_offset
	var link := 1.0 - smoothstep(0.25, MAP_LINK_TIME, float(event.map_age))
	if link > 0.0:
		var trace := Color(ink, opacity * link * 0.54)
		_draw_launch_mark(source, source.direction_to(target), event.tint, opacity * link)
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
		_draw_impact_mark(target, ink, hit_opacity)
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

func _draw_launch_mark(point: Vector2, axis: Vector2, ink: Color, opacity: float) -> void:
	var tips := PackedVector2Array([point - axis * 4.0 + axis.orthogonal() * 5.0,
		point + axis * 6.0, point - axis * 4.0 - axis.orthogonal() * 5.0])
	draw_polyline(tips, Color("#071429", opacity), 4.5, true)
	draw_polyline(tips, Color(ink, opacity), 2.0, true)

func _draw_impact_mark(point: Vector2, ink: Color, opacity: float) -> void:
	var size := 8.0 + (1.0 - opacity) * 5.0
	var edge := PackedVector2Array([point + Vector2.UP * size, point + Vector2.RIGHT * size,
		point + Vector2.DOWN * size, point + Vector2.LEFT * size, point + Vector2.UP * size])
	draw_polyline(edge, Color("#071429", opacity), 4.5, true)
	draw_polyline(edge, Color(ink.lightened(0.4), opacity), 2.0, true)

func _draw_fighter_event(event: Dictionary) -> void:
	if event.age < FIGHTER_TIME:
		_draw_fighter_pass(event, clampf(event.age / FIGHTER_TIME, 0.0, 1.0))
		if _hex_map_active() and event.map_age < MAP_LINK_TIME:
			var source: Vector2 = battle.w2s(_fighter_map_position(event, "from", "source_offset"))
			var target: Vector2 = battle.w2s(_fighter_map_position(event, "to", "target_offset"))
			_draw_launch_mark(source, source.direction_to(target), event.tint, 1.0 - event.map_age / MAP_LINK_TIME)
	elif event.hit:
		var progress := 1.0 - smoothstep(0.17, FLASH_TIME, float(event.age) - FIGHTER_TIME)
		var target: Vector2 = battle.w2s(_fighter_map_position(event, "to", "target_offset"))
		if _hex_map_active():
			_draw_impact_mark(target, event.tint, progress)
		_draw_flash(target, event.tint, progress)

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

func hud_fleet_at(point: Vector2) -> Variant:
	if not battle.rig.overview or battle.rig.detail_blend > 0.001 or battle.hud_hidden:
		return null
	for id in _hud_fleet_labels:
		if _hud_fleet_labels[id].has_point(point):
			var fleet = battle.by_id(id)
			if fleet != null and not fleet.dead and fleet.contact in ["", "confirmed"]:
				return fleet
	return null

func _draw_hud_fleet_labels() -> Array[Rect2]:
	var deck = battle.presentation.hud
	var right_panels: Array = [deck.sys_bar.get_parent(), deck.objectives, deck.cmd_panel,
		deck.strip, deck.supply_menu, deck.multi_btn]
	right_panels.append_array(deck.grp_btns)
	var right_rects := _visible_hud_rects(right_panels)
	var occupied := right_rects.duplicate()
	var other_rects := _visible_hud_rects([deck.top_bar, deck.cp_bar, deck.info, deck.radar, deck.undo_bar,
		battle.sector_controls, battle.sector_controls.context_panel])
	occupied.append_array(other_rects)
	var occluded: Array[BattleViewModel.FleetView] = []
	var viewport := get_viewport_rect()
	for fleet: BattleViewModel.FleetView in battle.fleets:
		if fleet.dead or fleet.contact not in ["", "confirmed"]:
			continue
		var area := fleet_area(fleet)
		if not viewport.has_point(area.get_center()):
			continue
		var selected: bool = battle.selected.has(fleet) or battle.inspect == fleet
		if right_rects.any(func(rect): return rect.has_point(area.get_center())) or (selected
				and other_rects.any(func(rect): return rect.has_point(area.get_center()))):
			occluded.append(fleet)
		else:
			occupied.append(area)
	for fleet in occluded:
		var center := fleet_area(fleet).get_center()
		var start := Rect2(center - HUD_FLEET_LABEL_SIZE * 0.5, HUD_FLEET_LABEL_SIZE)
		var label := _find_free_hud_fleet_label(start, occupied, viewport)
		if not label.has_area():
			continue
		occupied.append(label)
		_hud_fleet_labels[fleet.id] = label
		var ink := fleet_marker.tint(fleet).lightened(0.2)
		var selected: bool = battle.selected.has(fleet) or battle.inspect == fleet
		draw_dashed_line(label.get_center(), center, Color(ink, 0.65), 1.1, 4.0, true, true)
		draw_rect(label, Color("#101a24"))
		draw_rect(label, Color(ink, 1.0 if selected else 0.65), false, 1.0)
		var direction := (center - label.get_center()).normalized()
		var arrow := label.position + Vector2(12.0, label.size.y * 0.5)
		var cross := direction.orthogonal() * 3.5
		draw_colored_polygon(PackedVector2Array([arrow + direction * 5.0, arrow - direction * 3.0 + cross,
			arrow - direction * 3.0 - cross]), ink)
		draw_string(fleet_marker.label_font, label.position + Vector2(22.0, 16.0), fleet.fname,
			HORIZONTAL_ALIGNMENT_LEFT, label.size.x - 26.0, 13, ink)
	return occupied

func _draw_compact_map_labels(occupied: Array[Rect2]) -> void:
	var allies: Array[BattleViewModel.FleetView] = []
	var enemies: Array[BattleViewModel.FleetView] = []
	var viewport := get_viewport_rect()
	for fleet: BattleViewModel.FleetView in battle.fleets:
		if fleet.dead or fleet.contact not in ["", "confirmed"] or _hud_fleet_labels.has(fleet.id):
			continue
		var area := fleet_area(fleet)
		if not viewport.has_point(area.get_center()):
			continue
		if battle.selected.has(fleet) or battle.inspect == fleet:
			_draw_map_fleet_name(fleet, occupied)
		elif fleet.side == 1 and battle.rig.roster_count() <= 2 and not battle.sector_controls.choice_positions.has(fleet.id):
			enemies.append(fleet)
		else:
			allies.append(fleet)
	for label in _range_labels:
		_draw_free_map_label(label.text, label.point, label.ink, occupied, 76.0)
	for cluster: Array in _enemy_label_clusters(enemies):
		if cluster.size() == 1:
			_draw_map_fleet_name(cluster[0], occupied)
			continue
		var area := fleet_area(cluster[0])
		for fleet in cluster:
			area = area.merge(fleet_area(fleet))
		var anchor := Vector2(area.get_center().x, area.end.y + 9.0)
		var caption := "적 %d개 함대" % cluster.size()
		var label := _free_map_label_rect(caption, anchor, occupied, 76.0)
		var pointer := get_global_mouse_position()
		if area.grow(20.0).has_point(pointer) or (label.has_area() and label.grow(3.0).has_point(pointer)):
			for fleet in cluster:
				_draw_map_fleet_name(fleet, occupied)
		elif label.has_area():
			_paint_map_label(caption, label, fleet_marker.tint(cluster[0]), occupied)
	for fleet in allies:
		_draw_map_fleet_name(fleet, occupied)

func _enemy_label_clusters(fleets: Array[BattleViewModel.FleetView]) -> Array[Array]:
	var remaining := fleets.duplicate()
	var clusters: Array[Array] = []
	while not remaining.is_empty():
		var cluster: Array = [remaining.pop_front()]
		var cursor := 0
		while cursor < cluster.size():
			var center := fleet_area(cluster[cursor]).get_center()
			for i in range(remaining.size() - 1, -1, -1):
				if center.distance_squared_to(fleet_area(remaining[i]).get_center()) <= ENEMY_CLUSTER_DISTANCE * ENEMY_CLUSTER_DISTANCE:
					cluster.append(remaining.pop_at(i))
			cursor += 1
		clusters.append(cluster)
	return clusters

func _draw_map_fleet_name(fleet: BattleViewModel.FleetView, occupied: Array[Rect2]) -> void:
	var area := fleet_area(fleet)
	var reach := 130.0 if battle.selected.has(fleet) or battle.inspect == fleet else 76.0
	_draw_free_map_label(fleet.fname + " 함대", Vector2(area.get_center().x, area.end.y + 6.0), fleet_marker.tint(fleet), occupied, reach)

func _draw_free_map_label(caption: String, anchor: Vector2, ink: Color, occupied: Array[Rect2], reach := 76.0) -> void:
	var label := _free_map_label_rect(caption, anchor, occupied, reach)
	if label.has_area():
		_paint_map_label(caption, label, ink, occupied)

func _free_map_label_rect(caption: String, anchor: Vector2, occupied: Array[Rect2], reach: float) -> Rect2:
	var width := fleet_marker.label_font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x + 8.0
	var start := Rect2(anchor - Vector2(width * 0.5, 0), Vector2(width, 18.0))
	var label := _find_free_hud_fleet_label(start, occupied, get_viewport_rect())
	if not label.has_area() or label.position.distance_squared_to(start.position) > reach * reach:
		return Rect2()
	return label

func _paint_map_label(caption: String, label: Rect2, ink: Color, occupied: Array[Rect2]) -> void:
	occupied.append(label)
	fleet_marker.draw_label(self, caption, Vector2(label.get_center().x, label.end.y - 4.0), ink.lightened(0.08))

func _visible_hud_rects(panels: Array) -> Array[Rect2]:
	var rects: Array[Rect2] = []
	for panel: Control in panels:
		if is_instance_valid(panel) and panel.is_visible_in_tree():
			rects.append(panel.get_global_rect())
	return rects

func _find_free_hud_fleet_label(start: Rect2, occupied: Array[Rect2], viewport: Rect2) -> Rect2:
	var safe := viewport.grow(-HUD_FLEET_LABEL_GAP)
	var limit := safe.end - start.size
	if limit.x < safe.position.x or limit.y < safe.position.y:
		return Rect2()
	var origin := start.position.clamp(safe.position, limit)
	var preferred := Rect2(origin, start.size)
	if not occupied.any(func(rect): return preferred.grow(HUD_FLEET_LABEL_GAP).intersects(rect)):
		return preferred
	# The closest legal panel lies at the original row/column or touches an obstacle's clearance.
	var columns: Array[float] = [origin.x, safe.position.x, limit.x]
	var rows: Array[float] = [origin.y, safe.position.y, limit.y]
	for rect in occupied:
		var clearance := rect.grow(HUD_FLEET_LABEL_GAP)
		columns.append(clampf(clearance.position.x - start.size.x, safe.position.x, limit.x))
		columns.append(clampf(clearance.end.x, safe.position.x, limit.x))
		rows.append(clampf(clearance.position.y - start.size.y, safe.position.y, limit.y))
		rows.append(clampf(clearance.end.y, safe.position.y, limit.y))
	columns.sort_custom(func(a, b): return absf(a - origin.x) < absf(b - origin.x))
	rows.sort_custom(func(a, b): return absf(a - origin.y) < absf(b - origin.y))
	var best := Rect2()
	var best_distance := INF
	for y in rows:
		if Vector2(origin.x, y).distance_squared_to(origin) >= best_distance:
			break
		for x in columns:
			var candidate := Rect2(Vector2(x, y), start.size)
			var distance := candidate.position.distance_squared_to(origin)
			if distance >= best_distance:
				break
			if not occupied.any(func(rect): return candidate.grow(HUD_FLEET_LABEL_GAP).intersects(rect)):
				best = candidate
				best_distance = distance
	return best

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
		var highlight := _hex_map_active() and fleet.side == 0
		var route_ink := MOVE_INK if highlight else ink
		_draw_move_segment(center, destination, route_ink, highlight)
		var world_destination := fleet.move_to
		if battle.sector_hex_active() and fleet.side == 0:
			for waypoint: Vector2 in battle.sim.st.by_id(fleet.id).route:
				var next: Vector2 = battle.w2s(waypoint)
				_draw_move_segment(destination, next, route_ink, highlight)
				destination = next
				world_destination = waypoint
		if highlight:
			draw_circle(destination, 5.5, Color("#081722"), false, 4.5, true)
		draw_circle(destination, 5.5 if highlight else 4.0, route_ink, false, 1.8 if highlight else 1.2, true)
		if highlight and fleet.face_set:
			var axis := destination.direction_to(battle.w2s(world_destination + Vector2.from_angle(fleet.face_to)))
			var tip := destination + axis * 29.0
			draw_line(destination + axis * 8.0, tip - axis * 3.0, FACING_INK, 2.1, true)
			draw_colored_polygon(PackedVector2Array([tip, tip - axis * 9.0 + axis.orthogonal() * 4.5,
				tip - axis * 9.0 - axis.orthogonal() * 4.5]), FACING_INK)
	if opacity > 0.02:
		var roster: int = battle.rig.roster_count()
		var scale := _map_marker_scale(roster)
		if battle.sector_controls != null and battle.sector_controls.choice_positions.has(fleet.id):
			center = battle.sector_controls.choice_positions[fleet.id]
			scale = minf(battle.rig.marker_scale(), 0.45)
			roster = 0
		fleet_marker.draw(self, fleet, center, scale, opacity, roster, renderer, selected, not _hex_map_active() or battle.hud_hidden)
	if blend > 0.42:
		var area: Rect2 = renderer.fleet_screen_area(fleet.id, battle.camera, center)
		if selected:
			draw_rect(area, Color(ink, 0.80), false, 1.0)
		fleet_marker.draw_label(self, fleet.fname + " 함대", Vector2(area.get_center().x, area.end.y + 12), ink)

func _draw_move_segment(start: Vector2, finish: Vector2, ink: Color, highlight: bool) -> void:
	if start.distance_squared_to(finish) < 1.0:
		return
	if highlight:
		draw_dashed_line(start, finish, Color("#081722"), 4.0, 8.0, true, true)
		draw_dashed_line(start, finish, Color(ink, 0.94), 1.8, 8.0, true, true)
	else:
		draw_dashed_line(start, finish, Color(ink, 0.76), 1.2, 7.0, true, true)

func _draw_move_pulse() -> void:
	if not battle.marker.get("sector_move", false):
		return
	var strength := clampf((float(battle.marker.t) - 0.72) / 0.48, 0.0, 1.0)
	if strength <= 0.0:
		return
	var point: Vector2 = battle.w2s(battle.marker.pos)
	draw_circle(point, lerpf(24.0, 8.0, strength), Color(MOVE_INK, strength), false, 2.4, true)
	draw_circle(point, 3.0, Color(MOVE_INK, strength), true, -1.0, true)
