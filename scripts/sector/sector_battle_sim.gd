extends BattleSim

const SectorSalvo := preload("res://scripts/sector/sector_salvo.gd")
const CombatHex := preload("res://scripts/sector/sector_combat_hex.gd")
const SectorMap := preload("res://view/sector/sector_map.gd")
const RANGE_SCALE := 0.36
const ARRIVAL_RADIUS := 0.08
const HEX_AI_STANDOFF := CombatHex.CELL_DISTANCE * 0.75
const FORMATION_MOBILITY_BP := {"FRM-06": 5000, "FRM-05": 0, "FRM-01": 0, "FRM-02": 0, "FRM-03": -5000}

class SectorSkills extends SkillCore:
	func extends_detection(fleet: FleetState) -> bool:
		return flag(fleet, "reveal_radius") or mul(fleet, "sensor_mul_bp") > BattleRules.BP

	func reveals(side: int, target: FleetState, orders := false) -> bool:
		if not sim.get("sector_hex_ranges"):
			return super.reveals(side, target, orders)
		for observer: FleetState in sim.st.fleets:
			if observer.side != side or observer.dead or observer.out != "":
				continue
			if CombatHex.distance(observer.pos, target.pos) > CombatHex.SCOUT_CELLS:
				continue
			for effect in _fx_of(observer):
				if _val(observer, effect.e, "reveal_radius", "") and (not orders or bool(effect.e.get("reveal_orders", false))):
					return true
		return false

class SectorDetection extends Detection:
	func _view_cells(fleet: FleetState) -> int:
		var skills := sim.skills as SectorSkills
		return CombatHex.SCOUT_CELLS if scout(fleet) or (skills != null and skills.extends_detection(fleet)) else CombatHex.DETECTION_CELLS

	func view_range(fleet: FleetState) -> float:
		if sim.get("sector_hex_ranges"):
			return _view_cells(fleet) * CombatHex.CELL_DISTANCE
		return super.view_range(fleet)

	func score(sensor: int, observer: FleetState, target: FleetState) -> int:
		if sim.get("sector_hex_ranges"):
			return super.score(sensor, observer, target) if in_view(observer, target) else -1
		if observer.pos.distance_to(target.pos) > view_range(observer):
			return -1
		return super.score(sensor, observer, target)

	func in_view(observer: FleetState, target: FleetState) -> bool:
		if sim.get("sector_hex_ranges"):
			return CombatHex.distance(observer.pos, target.pos) <= _view_cells(observer)
		return observer.pos.distance_to(target.pos) <= view_range(observer) and super.in_view(observer, target)

var sector_fighter_target := -1
var sector_hex_ranges := false
var _waiting_for_berth: Dictionary[int, bool] = {}
var _deferred_berths: Dictionary[int, Vector2] = {}
var _sector_formation_args := {}
var _ordered_headings: Dictionary[int, float] = {}
var _sector_hold_defaults: Dictionary
var _sector_ai_defaults: Dictionary

func _init(seed_id: int = 0, hz: int = BattleRules.TICK_HZ, profile: Dictionary = {}) -> void:
	super(seed_id, hz, _with_sector_ranges(profile))
	if detect != null:
		detect = SectorDetection.new(self, detect.D, detect.terr)
	if skills != null:
		skills = SectorSkills.new(self, skills.K)
	_sector_hold_defaults = rs.rt("range_band_hold", {}).duplicate()
	if cai != null:
		_sector_ai_defaults = cai.A

func set_sector_hex_ranges(enabled: bool) -> void:
	if sector_hex_ranges == enabled:
		return
	sector_hex_ranges = enabled
	_update_hex_engagement_distances(enabled)
	if salvo != null:
		(salvo as SectorSalvo).set_hex_weapon_balance(enabled)
		for fleet: FleetState in st.fleets:
			if not fleet.dead:
				salvo.refresh_range(fleet)

func _position_cell(point: Vector2) -> Vector2i:
	var edge := Vector2.ONE * float(R.edge)
	return CombatHex.cell(point.clamp(edge, rs.world - edge))

func _hex_occupancy(positions: Dictionary, excluded := -1, reserve := false) -> Dictionary[Vector2i, int]:
	var occupancy: Dictionary[Vector2i, int] = {}
	for fleet: FleetState in st.fleets:
		if fleet.dead or fleet.id == excluded:
			continue
		var cell := _position_cell(positions.get(fleet.id, fleet.pos))
		var arriving := reserve and fleet.has_move and fleet.route.is_empty() and cell == _position_cell(fleet.move_to)
		if positions.has(fleet.id) or arriving or _waiting_for_berth.has(fleet.id) or (not fleet.has_move and not fleet.moving):
			occupancy[cell] = occupancy.get(cell, 0) + 1
	return occupancy

func _respects_hex_capacity(positions: Dictionary, reserve := false) -> bool:
	for count in _hex_occupancy(positions, -1, reserve).values():
		if count > CombatHex.FLEET_CAPACITY:
			return false
	return true

func _allows_placement(fleets: Array[FleetState], displacement: Vector2) -> bool:
	var positions := {}
	for fleet in fleets:
		positions[fleet.id] = fleet.pos + displacement
	return _respects_hex_capacity(positions)

func _movement_position(fleet: FleetState, from: Vector2, to: Vector2) -> Vector2:
	var edge := Vector2.ONE * float(R.edge)
	var candidate := to.clamp(edge, rs.world - edge)
	var destination := CombatHex.cell(candidate)
	var origin := _position_cell(from)
	if fleet.has_move and fleet.route.is_empty() and destination == _position_cell(fleet.move_to) and destination != origin:
		var occupancy := _hex_occupancy({}, fleet.id, true)
		if occupancy.get(destination, 0) >= CombatHex.FLEET_CAPACITY:
			if occupancy.get(origin, 0) < CombatHex.FLEET_CAPACITY:
				_waiting_for_berth[fleet.id] = true
			else:
				_move_to_open_berth(fleet, from, true, occupancy)
			return from
	_waiting_for_berth.erase(fleet.id)
	return candidate

func _movement_speed_limit(fleet: FleetState) -> float:
	if salvo == null:
		return super._movement_speed_limit(fleet)
	var limit := (salvo as SectorSalvo).formation_speed_limit(fleet)
	return minf(limit, fleet.speed_cap) if fleet.speed_cap > 0.0 and fleet.charge <= 0 else limit

func _arrived_at_waypoint(fleet: FleetState, radius: float) -> bool:
	if not super._arrived_at_waypoint(fleet, radius):
		return false
	if _deferred_berths.has(fleet.id):
		return false
	var destination := _position_cell(fleet.move_to)
	return _position_cell(fleet.pos) == destination and (not fleet.route.is_empty()
		or _hex_occupancy({}, fleet.id, true).get(destination, 0) < CombatHex.FLEET_CAPACITY)

func _fleet_phase(timers: bool) -> void:
	var group_speeds := {}
	for fleet: FleetState in st.fleets:
		if fleet.dead or not fleet.has_move:
			_waiting_for_berth.erase(fleet.id)
			_deferred_berths.erase(fleet.id)
			continue
		if fleet.move_grp != 0:
			group_speeds[fleet.move_grp] = minf(group_speeds.get(fleet.move_grp, INF), fleet.speed)
		if morale and morale.forced(fleet):
			_deferred_berths.erase(fleet.id)
			continue
		var current := _position_cell(fleet.pos)
		if _deferred_berths.has(fleet.id):
			var destination: Vector2 = _deferred_berths[fleet.id]
			if _hex_occupancy({}, fleet.id, true).get(_position_cell(destination), 0) < CombatHex.FLEET_CAPACITY:
				fleet.move_to = destination
				_deferred_berths.erase(fleet.id)
			elif _holds_at_waypoint(fleet):
				_waiting_for_berth[fleet.id] = true
		if fleet.route.is_empty() and current == _position_cell(fleet.move_to):
			_move_to_open_berth(fleet, fleet.pos, true, _hex_occupancy({}, fleet.id, true))
	if not group_speeds.is_empty():
		for fleet: FleetState in st.fleets:
			if fleet.has_move and group_speeds.has(fleet.move_grp):
				fleet.speed_cap = group_speeds[fleet.move_grp]
	super._fleet_phase(timers)

func _holds_at_waypoint(fleet: FleetState) -> bool:
	return _deferred_berths.has(fleet.id) and _position_cell(fleet.pos) == _position_cell(fleet.move_to) \
		and fleet.pos.distance_to(fleet.move_to) < R.arrive_r

func _on_motion_end(fleet: FleetState) -> void:
	_move_to_open_berth(fleet, fleet.pos, false, _hex_occupancy({}, fleet.id, true))

func _move_to_open_berth(fleet: FleetState, point: Vector2, retry_destination: bool, occupancy: Dictionary[Vector2i, int]) -> void:
	if occupancy.get(_position_cell(point), 0) < CombatHex.FLEET_CAPACITY:
		return
	var holding := _nearest_open_hex(point, occupancy, true)
	if not holding.is_finite():
		return
	_waiting_for_berth.erase(fleet.id)
	if retry_destination:
		if not _deferred_berths.has(fleet.id):
			_deferred_berths[fleet.id] = fleet.move_to
	fleet.has_move = true
	fleet.move_to = holding

func _spawn_reinf() -> void:
	var occupancy := _hex_occupancy({}, -1, true)
	var definitions: Array = []
	for source: Dictionary in _reinf_def:
		var point := Vector2(source.x, source.y)
		if occupancy.get(_position_cell(point), 0) >= CombatHex.FLEET_CAPACITY:
			point = _nearest_open_hex(point, occupancy)
			if not point.is_finite():
				return
		var cell := _position_cell(point)
		occupancy[cell] = occupancy.get(cell, 0) + 1
		var definition := source.duplicate()
		definition.x = point.x
		definition.y = point.y
		definitions.append(definition)
	_spawn_reinforcement_roster(definitions)

func _nearest_open_hex(point: Vector2, occupancy: Dictionary[Vector2i, int], reachable := false) -> Vector2:
	var edge := Vector2.ONE * float(R.edge)
	var bounds := Rect2(edge, rs.world - edge * 2.0)
	var origin := _position_cell(point)
	var limit := ceili(rs.world.length() / CombatHex.CELL_DISTANCE) * 2
	for radius in range(1, limit + 1):
		var cell := origin + CombatHex.Grid.NEIGHBORS[4] * radius
		var nearest := Vector2.INF
		var nearest_distance := INF
		for direction: Vector2i in CombatHex.Grid.NEIGHBORS:
			for i in radius:
				var candidate := CombatHex.Grid.center(cell) * CombatHex.GRID_SCALE
				var distance := candidate.distance_squared_to(point)
				if distance < nearest_distance and bounds.has_point(candidate) and occupancy.get(cell, 0) < CombatHex.FLEET_CAPACITY:
					if terrain == null or (terrain.next_waypoint(point, candidate).is_finite() if reachable else terrain.can_traverse(candidate, candidate)):
						nearest = candidate
						nearest_distance = distance
				cell += direction
		if nearest.is_finite():
			return nearest
	return Vector2.INF

func _update_hex_engagement_distances(enabled: bool) -> void:
	var hold: Dictionary = rs.rt("range_band_hold", {})
	if not hold.is_empty():
		hold.merge(_sector_hold_defaults, true)
		if enabled:
			for key in ["barrage_distance", "engagement_distance", "assault_distance"]:
				hold[key] = HEX_AI_STANDOFF
		_hold_d2 = -1.0
	if cai == null:
		return
	cai.A = _sector_ai_defaults
	if enabled:
		cai.A = _sector_ai_defaults.duplicate(true)
		cai.A.slack = minf(float(cai.A.slack), 2.0)
		for faction: Dictionary in cai.A.factions.values():
			faction.standoff = minf(float(faction.standoff), HEX_AI_STANDOFF)
		for posture: Dictionary in cai.A.postures.values():
			if posture.has("min_dist"):
				posture.min_dist = minf(float(posture.min_dist), HEX_AI_STANDOFF)

static func _with_sector_ranges(profile: Dictionary) -> Dictionary:
	if profile.get("combat", {}).is_empty():
		return profile
	var result := profile.duplicate(true)
	var combat: Dictionary = result.combat
	for formation: String in FORMATION_MOBILITY_BP:
		combat.formations[formation].mobility_bp = FORMATION_MOBILITY_BP[formation]
	var movement_field: Dictionary = combat.get("terrain", {}).get("movement_field", {})
	if not movement_field.is_empty():
		movement_field["navigation"] = SectorMap.navigation_field()
	for weapon: Dictionary in combat.weapons.values():
		for platform: Dictionary in weapon.platforms.values() + weapon.equipment.values():
			platform.range = float(platform.range) * RANGE_SCALE
	for key in ["assault_r", "artillery_default_r", "line_fire_default_r"]:
		combat.bands[key] = float(combat.bands[key]) * RANGE_SCALE
	for key in ["view_r", "radar_r", "distance_units_per_point"]:
		combat.detection[key] = float(combat.detection[key]) * RANGE_SCALE
	combat.movement.contact_r = float(combat.movement.contact_r) * RANGE_SCALE
	result.rules.ai_flag_engage_r = float(combat.detection.radar_r)
	result.rules.arrive_r = ARRIVAL_RADIUS
	var realtime: Dictionary = result.get("scenario", {}).get("realtime_rules", {})
	var holds: Dictionary = realtime.get("range_band_hold", {})
	if not holds.is_empty():
		holds.merge({"barrage_distance": 53, "engagement_distance": 44, "assault_distance": 28.8}, true)
	for skill: Dictionary in realtime.get("special_skills", {}).get("skills", []):
		var effects: Dictionary = skill.get("effects", {})
		if effects.has("reveal_radius"):
			effects.reveal_radius = float(effects.reveal_radius) * 0.28
			for condition: Dictionary in skill.get("ai_when", {}).get("all", []):
				if condition.has("estimated_within"):
					condition.estimated_within = minf(float(condition.estimated_within), effects.reveal_radius)
	var ai: Dictionary = result.get("ai", {})
	if not ai.is_empty():
		ai.slack = 6
		for faction: Dictionary in ai.factions.values():
			faction.standoff = float(faction.standoff) * 0.32
			faction.engage_trigger_r = float(faction.engage_trigger_r) * RANGE_SCALE
		for posture: Dictionary in ai.postures.values():
			if posture.has("min_dist"):
				posture.min_dist = float(posture.min_dist) * 0.20
	return result

func _spawn(definition: Dictionary, side: int) -> FleetState:
	if salvo != null and not salvo is SectorSalvo:
		salvo = SectorSalvo.new(self, salvo.C)
	var fleet := super._spawn(definition, side)
	if definition.has("sector_heading"):
		fleet.heading = float(definition.sector_heading)
	return fleet

func _mark_direct_after_success(order: Dictionary) -> bool:
	return super._mark_direct_after_success(order) or order.kind in ["stop", "face", "restore"]

func apply(order: Dictionary) -> void:
	var kind := str(order.kind)
	var args: Dictionary = order.get("args", {})
	var settling := {}
	if kind in ["stop", "face", "restore"]:
		var previous: Dictionary = args.get("orders", {})
		for fleet: FleetState in _cmd_fleets(order):
			if morale and morale.forced(fleet):
				continue
			var restored = previous.get(fleet.id, previous.get(str(fleet.id)))
			if kind != "restore" or (restored != null and not bool(restored[0])):
				settling[fleet.id] = fleet.pos
		if not settling.is_empty() and not _respects_hex_capacity(settling, true):
			_reject(null, "hex_capacity", int(order.side))
			return
	if kind == "counter_launch" and int(order.side) == 0:
		var fleets := _cmd_fleets(order)
		_reject(_lead(fleets) if not fleets.is_empty() else null, "unknown_command", 0)
		return
	if kind == "fighter" and int(order.side) == 0:
		sector_fighter_target = int(order.get("target_id", -1))
	if kind == "formation":
		_sector_formation_args = args
	var event_start := _events.size()
	super.apply(order)
	_sector_formation_args = {}
	sector_fighter_target = -1
	if kind not in ["move", "face", "attack", "stop", "delegate", "restore", "ai_move", "retreat", "charge", "rally", "place"]:
		return
	for i in range(event_start, _events.size()):
		if _events[i].kind == "rejected":
			return
	for fleet: FleetState in _cmd_fleets(order):
		if kind in ["move", "face", "attack", "stop", "restore", "ai_move", "retreat", "charge", "rally", "place"]:
			_deferred_berths.erase(fleet.id)
		if settling.has(fleet.id):
			fleet.moving = false
		elif kind == "attack":
			_move_to_open_berth(fleet, fleet.pos, false, _hex_occupancy({}, fleet.id, true))
	if order.side == 0:
		for fleet: FleetState in _cmd_fleets(order):
			if kind in ["move", "face"] and args.has("facing_deg") and fleet.face_set:
				_ordered_headings[fleet.id] = fleet.face_to
			else:
				_ordered_headings.erase(fleet.id)
	if kind == "move" and args.has("fleet_offsets"):
		_place_sector_moves(order, args.fleet_offsets)

func has_ordered_heading(id: int) -> bool:
	var fleet := st.by_id(id)
	return _ordered_headings.has(id) and fleet != null and fleet.control == "direct" and not _retreating(fleet)

func _orient(fleet: FleetState, angle: float, rate_deg := -1.0) -> void:
	if not fleet.has_move and has_ordered_heading(fleet.id):
		angle = _ordered_headings[fleet.id]
	super._orient(fleet, angle, rate_deg)

func _hold_blocker(fleet: FleetState, old: Vector2) -> Vector2:
	# A direct map move may close the distance even after contact.
	if fleet.side == 0 and fleet.control == "direct" and fleet.has_move and fleet.target_id < 0:
		return Vector2.INF
	return super._hold_blocker(fleet, old)

func _place_sector_moves(order: Dictionary, offsets: Dictionary) -> void:
	var minimum := Vector2.ONE * float(R.edge)
	var maximum := rs.world - minimum
	for fleet: FleetState in _cmd_fleets(order):
		if not fleet.has_move or (morale and morale.forced(fleet)):
			continue
		var key := str(fleet.id)
		if offsets.has(key):
			var target: Vector2 = order.point + offsets[key]
			var path: Array = order.args.get("sector_hex_path", [])
			if path.is_empty():
				fleet.move_to = BattleRules.quant_v(target.clamp(minimum, maximum))
			else:
				fleet.move_to = BattleRules.quant_v(path.front() + offsets[key])
				for i in range(1, path.size()):
					fleet.route.append(BattleRules.quant_v(path[i] + offsets[key]))

func _bundle_layout(fleets: Array, formation: String) -> void:
	if _sector_formation_args.get("keep_group_route", false):
		return
	for fleet: FleetState in fleets:
		_deferred_berths.erase(fleet.id)
	super._bundle_layout(fleets, formation)
	var offsets: Dictionary = _sector_formation_args.get("fleet_offsets", {})
	if offsets.is_empty():
		return
	var center := Vector2.ZERO
	var low := Vector2.ZERO
	var high := Vector2.ZERO
	for fleet: FleetState in fleets:
		var offset: Vector2 = offsets.get(str(fleet.id), Vector2.ZERO)
		low = low.min(offset)
		high = high.max(offset)
		center += fleet.pos
	center /= fleets.size()
	var edge := Vector2.ONE * float(R.edge)
	center = center.clamp(edge - low, rs.world - edge - high)
	for fleet: FleetState in fleets:
		fleet.move_to = BattleRules.quant_v(center + offsets.get(str(fleet.id), Vector2.ZERO))
