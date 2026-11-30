extends BattleSim

const SectorSalvo := preload("res://scripts/sector/sector_salvo.gd")
const CombatHex := preload("res://scripts/sector/sector_combat_hex.gd")
const SectorMap := preload("res://view/sector/sector_map.gd")
const RANGE_SCALE := 0.36
const ARRIVAL_RADIUS := 0.08
const HEX_AI_STANDOFF := CombatHex.CELL_DISTANCE * 0.75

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

func apply(order: Dictionary) -> void:
	var kind := str(order.kind)
	var args: Dictionary = order.get("args", {})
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
