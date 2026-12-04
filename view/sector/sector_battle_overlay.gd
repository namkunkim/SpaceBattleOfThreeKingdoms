extends Node2D

const Fire := preload("res://view/sector/sector_fire_effects.gd")
const Marker := preload("res://view/sector/sector_fleet_marker.gd")
const SectorMap := preload("res://view/sector/sector_map.gd")
const CombatHex := preload("res://scripts/sector/sector_combat_hex.gd")
const OperationRules := preload("res://scripts/sector/sector_operation_victory.gd")
const Hex := BattleCommands.HexRules
const RANGE_EDGE_NEIGHBORS := [Vector2i(0, 1), Vector2i(-1, 1), Vector2i(-1, 0),
	Vector2i(0, -1), Vector2i(1, -1), Vector2i(1, 0)]
const WEAPON_STYLES := {
	"intercept": ["레일건", Color("#ffce87")],
	"line_fire": ["레이저", Color("#86e4ce")],
	"artillery": ["미사일", Color("#fa949d")],
	"torpedo": ["뇌격", Color("#a5c5ff")],
	"fighter": ["전투기", Color("#c6aaff")],
}
const DETECTION_INK := Color("#d9e5f2")
const ATTACK_INK := Color("#ffce87")
const RANGE_SEGMENTS := 96
const MAP_MARKER_WIDTH := 14.4
const RANGE_LABEL_COLOR := Color("#101824")
const RANGE_LABEL_FONT_SIZE := 14
const RANGE_LABEL_HEIGHT := 22.0
const FIGHTER_TIME := 1.5
const FLASH_TIME := 0.56
const VOLLEY_WINDOW := 0.5
const MAP_LINK_TIME := 0.65
const HUD_FLEET_LABEL_SIZE := Vector2(100.0, 24.0)
const HUD_FLEET_LABEL_GAP := 6.0
const ENEMY_CLUSTER_DISTANCE := 78.0
const MOVE_INK := Color("#82f0ef")
const FACING_INK := Color("#ffe2a2")
var _offscreen_fleet_labels := {}
var _route_label_obstacles: Array[Rect2] = []
var _route_waypoint_cache := {}
var _route_cache_tick := -1
var _route_cache_terrain: BattleTerrain = null
var _hud_fleet_labels: Dictionary[int, Rect2] = {}
var _range_labels: Array[Dictionary] = []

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
	_hud_fleet_labels.clear()
	_offscreen_fleet_labels.clear()
	_range_labels.clear()
	if battle.G.get("state") not in ["play", "pause", "end"]:
		return
	_draw_navigation_blockers()
	if battle.rig.overview and battle.rig.detail_blend <= 0.001 and not battle.hud_hidden and not battle.placing:
		_draw_operation_areas()
		var selection: Array = battle.my_sel()
		if selection.size() > 1:
			_draw_group_ranges(selection)
		else:
			for fleet: BattleViewModel.FleetView in selection:
				_draw_selected_ranges(fleet)
	for fleet in battle.fleets:
		if not fleet.dead and fleet.contact in ["", "confirmed"] and (battle.sector_controls.choice_positions.has(fleet.id) or not battle.camera.is_position_behind(battle.w3(fleet.pos))):
			_draw_fleet(fleet)
	if not battle.hud_hidden:
		var site: String = battle.sector_highlighted_site()
		if not site.is_empty():
			var position: Vector2 = battle.view3d.facility_screen_point(site)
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
	if _tactical_map_active() and not battle.hud_hidden:
		_draw_compact_map_labels(_draw_hud_fleet_labels())
		_draw_move_pulse()
	elif not battle.rig.overview and not battle.hud_hidden:
		_draw_hud_fleet_labels(true)

func _draw_operation_areas() -> void:
	if battle.sim == null:
		return
	var operation: Dictionary = battle.sim.operation_snapshot()
	if operation.is_empty() or bool(operation.get("logistics_only", false)):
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
	var anchor := _draw_operation_boundary(point, cells, angle, ink, 0.40)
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
	var detect: Detection = battle.sim.detect
	if detect != null:
		var reach := detect.view_range(state)
		_draw_range_circle(fleet.pos, reach, DETECTION_INK)
		_draw_circle_range_label(fleet.pos, reach, -0.75, "탐지 %d" % reach, DETECTION_INK)
	var attack := _attack_reach(fleet)
	if attack <= 0.0:
		return
	_draw_range_circle(fleet.pos, attack, ATTACK_INK)
	_draw_circle_range_label(fleet.pos, attack, 0.78, "최대 공격 %d" % attack, ATTACK_INK)
	if battle.rig.roster_count() == 0:
		return
	var center: Vector2 = battle.w2s(fleet.pos)
	var weapon_index := 0
	for category: String in WEAPON_STYLES:
		var platforms: Array = battle.sim.salvo.platforms(state, category)
		if platforms.is_empty():
			continue
		var arc := 0.0
		for platform: Dictionary in platforms:
			arc = maxf(arc, float(platform.arc))
		var half_arc := deg_to_rad(clampf(arc, 0.0, 360.0)) * 0.5
		var reach := attack * (0.88 - 0.13 * weapon_index)
		var style: Array = WEAPON_STYLES[category]
		var ink: Color = style[1]
		var left := fleet.heading - half_arc
		var right := fleet.heading + half_arc
		_draw_world_arc(fleet.pos, reach, left, right, ink, 1.55)
		if half_arc < PI:
			for angle in [left, right]:
				var tip: Vector2 = battle.w2s(fleet.pos + Vector2.from_angle(angle) * reach)
				draw_line(center.lerp(tip, 0.85), tip, ink, 1.3, true)
		var label := "%s %d°" % [style[0], roundi(arc)]
		_draw_range_label(fleet.pos + Vector2.from_angle(fleet.heading) * reach, label, ink, false)
		weapon_index += 1

func _attack_reach(fleet: BattleViewModel.FleetView) -> float:
	var reach := 0.0
	for category: String in WEAPON_STYLES:
		reach = maxf(reach, float(fleet.ranges.get(category, 0.0)))
	return reach

func _draw_range_circle(center: Vector2, radius: float, ink: Color) -> void:
	_draw_world_arc(center, radius, 0.0, TAU, Color(ink, 0.68), 1.4)

func _draw_world_arc(center: Vector2, radius: float, first: float, last: float, ink: Color, width: float) -> void:
	var points := PackedVector2Array()
	var segments := maxi(2, ceili((last - first) * RANGE_SEGMENTS / TAU))
	for i in range(segments + 1):
		var angle := lerpf(first, last, float(i) / segments)
		points.append(battle.w2s(center + Vector2.from_angle(angle) * radius))
	draw_polyline(points, ink, width, true)

func _draw_group_ranges(selection: Array) -> void:
	var detection: Array[Vector3] = []
	var weapons: Array[Vector3] = []
	for fleet: BattleViewModel.FleetView in selection:
		var state: FleetState = battle.sim.st.by_id(fleet.id)
		if state == null or state.dead:
			continue
		if battle.sim.detect != null:
			detection.append(Vector3(fleet.pos.x, fleet.pos.y, battle.sim.detect.view_range(state)))
		var attack := _attack_reach(fleet)
		if attack > 0.0:
			weapons.append(Vector3(fleet.pos.x, fleet.pos.y, attack))
	_draw_range_union(detection, "그룹 탐지", DETECTION_INK, Vector2(1, -1).normalized())
	_draw_range_union(weapons, "그룹 최대 공격", ATTACK_INK, Vector2(1, 1).normalized())

func _draw_range_union(circles: Array[Vector3], title: String, ink: Color, label_axis: Vector2) -> void:
	if circles.is_empty():
		return
	var lines := PackedVector2Array()
	var label := Vector2.ZERO
	var furthest := -INF
	var minimum := INF
	var maximum := 0.0
	for i in circles.size():
		var circle: Vector3 = circles[i]
		var center := Vector2(circle.x, circle.y)
		minimum = minf(minimum, circle.z)
		maximum = maxf(maximum, circle.z)
		var tip := center + label_axis * circle.z
		if tip.dot(label_axis) > furthest:
			furthest = tip.dot(label_axis)
			label = tip
		if circles.find(circle) != i:
			continue
		for segment in RANGE_SEGMENTS:
			var angle := TAU * segment / RANGE_SEGMENTS
			var last := angle + TAU / RANGE_SEGMENTS
			var sample := center + Vector2.from_angle((angle + last) * 0.5) * circle.z
			var covered := false
			for other: Vector3 in circles:
				if other == circle:
					continue
				if sample.distance_squared_to(Vector2(other.x, other.y)) < other.z * other.z:
					covered = true
					break
			if not covered:
				lines.append(battle.w2s(center + Vector2.from_angle(angle) * circle.z))
				lines.append(battle.w2s(center + Vector2.from_angle(last) * circle.z))
	if not lines.is_empty():
		draw_multiline(lines, Color(ink, 0.68), 1.4, true)
	var caption := "%s %d" % [title, maximum] if minimum == maximum else "%s %d–%d" % [title, minimum, maximum]
	_draw_range_label(label, caption, ink)

func _draw_circle_range_label(center: Vector2, radius: float, angle: float, caption: String, ink: Color) -> void:
	var anchors := PackedVector2Array()
	for offset in [0.0, -0.35, 0.35, -0.75, 0.75, -1.2, 1.2, -1.8, 1.8, PI]:
		anchors.append(battle.w2s(center + Vector2.from_angle(angle + offset) * radius))
	_range_labels.append({"anchors": anchors, "text": caption, "ink": ink, "primary": true})

func _draw_range_label(world_point: Vector2, caption: String, ink: Color, primary := true) -> void:
	_range_labels.append({"anchors": PackedVector2Array([battle.w2s(world_point)]),
		"text": caption, "ink": ink, "primary": primary})

func _draw_operation_boundary(position: Vector2, reach: int, angle: float, ink: Color, opacity := 0.68) -> Vector2:
	var scale := CombatHex.GRID_SCALE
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

func _tactical_map_active() -> bool:
	return battle.rig.overview and battle.rig.detail_blend <= 0.001

func _map_marker_scale(roster: int) -> float:
	if not _tactical_map_active():
		return battle.rig.marker_scale()
	return MAP_MARKER_WIDTH / (battle.cam_z * 2.0 * fleet_marker.marker_radius(1.0, roster))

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
			var a: Vector2 = battle.camera.unproject_position(shot.origin)
			var b: Vector2 = battle.camera.unproject_position(shot.aim)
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
		if _tactical_map_active() and event.map_age < MAP_LINK_TIME:
			var source: Vector2 = battle.w2s(Vector2(event.from))
			var target: Vector2 = battle.w2s(Vector2(event.to))
			_draw_launch_mark(source, source.direction_to(target), event.tint, 1.0 - event.map_age / MAP_LINK_TIME)
	elif event.hit:
		var progress := 1.0 - smoothstep(0.17, FLASH_TIME, float(event.age) - FIGHTER_TIME)
		var target: Vector2 = battle.w2s(Vector2(event.to))
		if _tactical_map_active():
			_draw_impact_mark(target, event.tint, progress)
		_draw_flash(target, event.tint, progress)

func _draw_fighter_pass(event: Dictionary, phase: float) -> void:
	var source := Vector2(event.from)
	var destination := Vector2(event.to)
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
	var center: Vector2 = battle.w2s(fleet.pos)
	if battle.sector_controls != null:
		center = battle.sector_controls.choice_positions.get(fleet.id, center)
	var opacity := 1.0 - smoothstep(0.10, 0.42, float(battle.rig.detail_blend))
	var roster: int = battle.rig.roster_count()
	var scale := _map_marker_scale(roster)
	if battle.sector_controls != null and battle.sector_controls.choice_positions.has(fleet.id):
		scale = minf(scale, 46.0 / fleet_marker.marker_radius(1.0, roster))
	var radius := fleet_marker.marker_radius(scale, roster)
	if opacity > 0.02:
		return Rect2(center - Vector2.ONE * (radius + 5), Vector2.ONE * (radius * 2 + 10))
	var renderer = battle.presentation.renderer if battle.presentation != null else null
	return renderer.fleet_screen_area(fleet.id, battle.camera, center) if renderer != null else Rect2(center - Vector2.ONE * 10, Vector2.ONE * 20)

func hud_fleet_at(point: Vector2) -> Variant:
	if battle.hud_hidden:
		return null
	for id in _hud_fleet_labels:
		if _hud_fleet_labels[id].has_point(point):
			var fleet = battle.by_id(id)
			if fleet != null and not fleet.dead and fleet.contact in ["", "confirmed"]:
				return fleet
	return null

func offscreen_fleet_at(point: Vector2) -> Variant:
	for id in _offscreen_fleet_labels:
		if _offscreen_fleet_labels[id].has_point(point):
			return battle.by_id(id)
	return null

func _clip_route_segment(a: Vector2, b: Vector2, bounds: Rect2) -> Array[Vector2]:
	var d := b - a
	var low := 0.0
	var high := 1.0
	for edge in [[-d.x, a.x - bounds.position.x], [d.x, bounds.end.x - a.x], [-d.y, a.y - bounds.position.y], [d.y, bounds.end.y - a.y]]:
		var p: float = edge[0]
		var q: float = edge[1]
		if is_zero_approx(p):
			if q < 0.0:
				return []
		else:
			var t := q / p
			if p < 0.0:
				low = maxf(low, t)
			else:
				high = minf(high, t)
			if low > high:
				return []
	return [a + low * d, a + high * d]
func _display_route_waypoint(fleet: BattleViewModel.FleetView) -> Vector2:
	if battle.rig.overview or battle.sim.terrain == null:
		return fleet.move_to
	if _route_cache_terrain != battle.sim.terrain or _route_cache_tick != battle.sim.st.tick:
		_route_cache_terrain = battle.sim.terrain
		_route_cache_tick = battle.sim.st.tick
		_route_waypoint_cache.clear()
	var state: FleetState = battle.sim.st.by_id(fleet.id)
	if state == null or not state.has_move:
		return Vector2.INF
	var cached: Dictionary = _route_waypoint_cache.get(fleet.id, {})
	if cached.is_empty() or cached.pos != state.pos or cached.destination != state.move_to:
		cached = {"pos": state.pos, "destination": state.move_to,
			"waypoint": battle.sim.terrain.next_waypoint(state.pos, state.move_to)}
		_route_waypoint_cache[fleet.id] = cached
	return cached.waypoint
func _selected_route_obstacles() -> Array[Rect2]:
	var occupied: Array[Rect2] = []
	for fleet in battle.my_sel():
		if fleet.dead or not fleet.has_move:
			continue
		var waypoint := _display_route_waypoint(fleet)
		if not waypoint.is_finite():
			continue
		var points: Array[Vector2] = [battle.w2s(fleet.pos), battle.w2s(waypoint)]
		var state = battle.sim.st.by_id(fleet.id)
		if state != null and battle.rig.overview:
			for via_point: Vector2 in state.route:
				points.append(battle.w2s(via_point))
		if fleet.face_set and not points.is_empty():
			var endpoint: Vector2 = battle.w2s(fleet.move_to)
			occupied.append(Rect2(endpoint - Vector2.ONE * 34.0, Vector2.ONE * 68.0))
		for i in range(1, points.size()):
			var clipped := _clip_route_segment(points[i - 1], points[i], get_viewport_rect().grow(16.0))
			if clipped.is_empty():
				continue
			var a: Vector2 = clipped[0]
			var b: Vector2 = clipped[1]
			var steps := maxi(1, ceili(a.distance_to(b) / 48.0))
			for j in steps:
				var p := a.lerp(b, float(j) / steps)
				var q := a.lerp(b, float(j + 1) / steps)
				var segment := Rect2(p, Vector2.ZERO).expand(q).grow(8.0)
				if get_viewport_rect().intersects(segment):
					occupied.append(segment.intersection(get_viewport_rect()))
	return occupied
func _draw_hud_fleet_labels(selected_only := false) -> Array[Rect2]:
	var deck = battle.presentation.hud
	var right_panels: Array = [deck.sys_bar.get_parent(), deck.objectives, deck.cmd_panel,
		deck.strip, deck.supply_menu, deck.multi_btn]
	right_panels.append_array(deck.grp_btns)
	var right_rects := _visible_hud_rects(right_panels)
	var occupied := right_rects.duplicate()
	var other_rects := _visible_hud_rects([deck.top_bar, deck.cp_bar, deck.info, deck.radar, deck.undo_bar,
		battle.sector_controls, battle.sector_controls.context_panel, battle.sector_controls.order_row])
	occupied.append_array(other_rects)
	occupied.append_array(battle.view3d.operation_site_hit_rects())
	_route_label_obstacles = _selected_route_obstacles()
	var occluded: Array[BattleViewModel.FleetView] = []
	var viewport := get_viewport_rect()
	for fleet: BattleViewModel.FleetView in battle.fleets:
		if not fleet.dead and fleet.contact in ["", "confirmed"] and (battle.rig.overview or not battle.camera.is_position_behind(battle.w3(fleet.pos))):
			var marker := fleet_area(fleet)
			if viewport.has_point(marker.get_center()):
				occupied.append(marker)
	for fleet: BattleViewModel.FleetView in battle.fleets:
		if fleet.dead or fleet.contact not in ["", "confirmed"] or (not battle.rig.overview and battle.camera.is_position_behind(battle.w3(fleet.pos))):
			continue
		var area := fleet_area(fleet)
		var selected: bool = battle.selected.has(fleet) or battle.inspect == fleet
		if selected_only and not selected:
			continue
		if not viewport.has_point(area.get_center()):
			if selected and fleet.side == 0:
				var start := Rect2(area.get_center().clamp(viewport.position, viewport.end) - HUD_FLEET_LABEL_SIZE * 0.5, HUD_FLEET_LABEL_SIZE)
				var label := _find_free_hud_fleet_label(start, occupied, viewport)
				if label.has_area():
					occupied.append(label)
					_offscreen_fleet_labels[fleet.id] = label
					var ink := fleet_marker.tint(fleet).lightened(0.2)
					draw_rect(label, Color("#101a24"))
					draw_rect(label, ink, false, 1.0)
					var direction := (area.get_center() - label.get_center()).normalized()
					var arrow := label.position + Vector2(12.0, label.size.y * 0.5)
					var cross := direction.orthogonal() * 3.5
					draw_colored_polygon(PackedVector2Array([arrow + direction * 5.0, arrow - direction * 3.0 + cross, arrow - direction * 3.0 - cross]), ink)
					draw_string(fleet_marker.label_font, label.position + Vector2(22.0, 16.0), fleet.fname, HORIZONTAL_ALIGNMENT_LEFT, label.size.x - 26.0, 13, ink)
			continue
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
		_draw_range_map_label(label, occupied, viewport)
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

func _draw_range_map_label(entry: Dictionary, occupied: Array[Rect2], viewport: Rect2) -> void:
	var label_size := _range_label_size(entry.text)
	var safe := viewport.grow(-HUD_FLEET_LABEL_GAP)
	var anchors: PackedVector2Array = entry.anchors
	var start := Rect2(anchors[0] - label_size * 0.5, label_size)
	for anchor in anchors:
		var frame := Rect2(anchor - label_size * 0.5, label_size)
		if safe.encloses(frame) and not occupied.any(func(rect): return frame.grow(HUD_FLEET_LABEL_GAP).intersects(rect)) and not _route_label_obstacles.any(func(rect): return frame.grow(HUD_FLEET_LABEL_GAP).intersects(rect)):
			_draw_range_label_frame(entry.text, frame, entry.ink)
			occupied.append(frame)
			return
	var frame := _find_free_hud_fleet_label(start, occupied, viewport)
	if not frame.has_area() or (not entry.primary and frame.position.distance_squared_to(start.position) > 76.0 * 76.0):
		return
	_draw_range_label_frame(entry.text, frame, entry.ink)
	occupied.append(frame)

func _range_label_size(caption: String) -> Vector2:
	var font: Font = fleet_marker.label_font
	var width := font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, RANGE_LABEL_FONT_SIZE).x + 12.0
	return Vector2(width, RANGE_LABEL_HEIGHT)

func _draw_range_label_frame(caption: String, frame: Rect2, ink: Color) -> void:
	var font: Font = fleet_marker.label_font
	var baseline := frame.position + Vector2(6, (frame.size.y - font.get_height(RANGE_LABEL_FONT_SIZE)) * 0.5
		+ font.get_ascent(RANGE_LABEL_FONT_SIZE))
	draw_rect(frame, RANGE_LABEL_COLOR)
	draw_rect(frame, Color(ink, 0.45), false, 1.0)
	draw_string(font, baseline, caption, HORIZONTAL_ALIGNMENT_LEFT, -1, RANGE_LABEL_FONT_SIZE, ink.lightened(0.18))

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
	if not occupied.any(func(rect): return preferred.grow(HUD_FLEET_LABEL_GAP).intersects(rect)) and not _route_label_obstacles.any(func(rect): return preferred.grow(HUD_FLEET_LABEL_GAP).intersects(rect)):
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
	for rect in _route_label_obstacles:
		if not rect.intersects(preferred.grow(100.0)):
			continue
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
			if not occupied.any(func(rect): return candidate.grow(HUD_FLEET_LABEL_GAP).intersects(rect)) and not _route_label_obstacles.any(func(rect): return candidate.grow(HUD_FLEET_LABEL_GAP).intersects(rect)):
				best = candidate
				best_distance = distance
	return best

func _draw_fleet(fleet: BattleViewModel.FleetView) -> void:
	var center: Vector2 = battle.w2s(fleet.pos)
	var choice_center: Vector2 = battle.sector_controls.choice_positions.get(fleet.id, center)
	if battle.presentation == null:
		return
	var marker_visible := get_viewport_rect().grow(180.0).has_point(choice_center)
	var selected: bool = battle.selected.has(fleet) or battle.inspect == fleet
	var renderer = battle.presentation.renderer
	var blend: float = battle.rig.detail_blend
	var opacity := 1.0 - smoothstep(0.10, 0.42, blend)
	var ink := fleet_marker.tint(fleet)
	if fleet.has_move and selected:
		var destination: Vector2 = battle.w2s(fleet.move_to)
		var waypoint := _display_route_waypoint(fleet)
		var path_end: Vector2 = battle.w2s(waypoint) if waypoint.is_finite() else center
		var highlight := fleet.side == 0
		var route_ink := MOVE_INK if highlight else ink
		_draw_move_segment(center, path_end, route_ink, highlight)
		var world_destination := fleet.move_to
		if _tactical_map_active() and fleet.side == 0:
			for via_point: Vector2 in battle.sim.st.by_id(fleet.id).route:
				var next_point: Vector2 = battle.w2s(via_point)
				_draw_move_segment(destination, next_point, route_ink, highlight)
				destination = next_point
				world_destination = via_point
		if highlight:
			draw_circle(destination, 5.5, Color("#081722"), false, 4.5, true)
		draw_circle(destination, 5.5 if highlight else 4.0, route_ink, false, 1.8 if highlight else 1.2, true)
		if highlight and fleet.face_set:
			var axis := destination.direction_to(battle.w2s(world_destination + Vector2.from_angle(fleet.face_to)))
			var tip := destination + axis * 29.0
			draw_line(destination + axis * 8.0, tip - axis * 3.0, FACING_INK, 2.1, true)
			draw_colored_polygon(PackedVector2Array([tip, tip - axis * 9.0 + axis.orthogonal() * 4.5,
				tip - axis * 9.0 - axis.orthogonal() * 4.5]), FACING_INK)
	if not marker_visible:
		return
	if opacity > 0.02:
		var roster: int = battle.rig.roster_count()
		var scale := _map_marker_scale(roster)
		if battle.sector_controls != null and battle.sector_controls.choice_positions.has(fleet.id):
			center = battle.sector_controls.choice_positions[fleet.id]
			scale = minf(scale, 46.0 / fleet_marker.marker_radius(1.0, roster))
		fleet_marker.draw(self, fleet, center, scale, opacity, roster, renderer, selected, not _tactical_map_active() or battle.hud_hidden)
	if blend > 0.42:
		var area: Rect2 = renderer.fleet_screen_area(fleet.id, battle.camera, center)
		var caption := fleet.fname + " 함대"
		if selected:
			draw_rect(area, Color(ink.lightened(0.30), 0.90), false, 1.2)
			var label_size := _range_label_size(caption)
			var label_top := Vector2(area.get_center().x - label_size.x * 0.5, area.end.y + 4.0)
			_draw_range_label_frame(caption, Rect2(label_top, label_size), ink.lightened(0.24))
		else:
			fleet_marker.draw_label(self, caption, Vector2(area.get_center().x, area.end.y + 12), ink)

func _draw_move_segment(start: Vector2, finish: Vector2, ink: Color, highlight: bool) -> void:
	var clipped := _clip_route_segment(start, finish, get_viewport_rect().grow(8.0))
	if clipped.is_empty():
		return
	start = clipped[0]
	finish = clipped[1]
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
