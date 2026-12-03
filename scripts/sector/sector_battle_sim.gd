extends BattleSim

const OperationVictory := preload("res://scripts/sector/sector_operation_victory.gd")
const OperationAi := preload("res://scripts/sector/sector_operation_ai.gd")
const SectorSalvo := preload("res://scripts/sector/sector_salvo.gd")
const CombatHex := preload("res://scripts/sector/sector_combat_hex.gd")
const SectorMap := preload("res://view/sector/sector_map.gd")
const RANGE_SCALE := 0.36
const ARRIVAL_RADIUS := 0.08
const HEX_AI_STANDOFF := CombatHex.CELL_DISTANCE * 0.75
const PLANET_DEFENSE_INTERVAL_S := 3.0
const PLANET_DEFENSE_DAMAGE := 100.0

# The stock engine keeps delayed Wei fleets in its roster from time zero.
# Operation-specific weapons and sensors must keep their arrival lock.
class OperationSalvo extends SectorSalvo:
	func _pick_target(fleet: FleetState, category: String) -> Dictionary:
		if sim.st.tick < fleet.wait:
			return {"tgt": null, "q": []}
		return super._pick_target(fleet, category)

	func _resolve(shot: Dictionary) -> void:
		var source: FleetState = shot.src
		var target: FleetState = shot.tgt
		var mission: OperationVictory = sim.get("operation")
		if mission != null and source.id >= 0 and source.side != target.side and mission.fortress_protects(target):
			shot = shot.duplicate()
			shot.dmg = float(shot.dmg) * 0.70
		super._resolve(shot)


class SectorSkills extends SkillCore:
	func ai_eval(fleet: FleetState, view := {}) -> void:
		if sim.get("operation") != null and sim.st.tick < fleet.wait:
			return
		super.ai_eval(fleet, view)

	func extends_detection(fleet: FleetState) -> bool:
		return flag(fleet, "reveal_radius") or mul(fleet, "sensor_mul_bp") > BattleRules.BP

	func reveals(side: int, target: FleetState, orders := false) -> bool:
		var mission: OperationVictory = sim.get("operation")
		if mission != null:
			if sim.st.tick < target.wait:
				return false
			if not orders and mission.facility_reveals(side, target):
				return true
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
		if sim.get("operation") != null and (sim.st.tick < observer.wait or sim.st.tick < target.wait):
			return -1
		if sim.get("sector_hex_ranges"):
			return super.score(sensor, observer, target) if in_view(observer, target) else -1
		if observer.pos.distance_to(target.pos) > view_range(observer):
			return -1
		return super.score(sensor, observer, target)

	func in_view(observer: FleetState, target: FleetState) -> bool:
		if sim.get("operation") != null and (sim.st.tick < observer.wait or sim.st.tick < target.wait):
			return false
		if sim.get("sector_hex_ranges"):
			return CombatHex.distance(observer.pos, target.pos) <= _view_cells(observer)
		return observer.pos.distance_to(target.pos) <= view_range(observer) and super.in_view(observer, target)

var sector_fighter_target := -1
var sector_hex_ranges := false
var _sector_formation_args := {}
var _ordered_headings: Dictionary[int, float] = {}
var _sector_hold_defaults: Dictionary
var _sector_ai_defaults: Dictionary
var _planet_batteries: Array[Dictionary] = []
var operation: OperationVictory

func _init(seed_id: int = 0, hz: int = BattleRules.TICK_HZ, profile: Dictionary = {}) -> void:
	super(seed_id, hz, _with_sector_ranges(profile))
	if detect != null:
		detect = SectorDetection.new(self, detect.D, detect.terr)
	if skills != null:
		skills = SectorSkills.new(self, skills.K)
	_sector_hold_defaults = rs.rt("range_band_hold", {}).duplicate()
	if cai != null:
		_sector_ai_defaults = cai.A
	var rules: Dictionary = profile.get("sector_operation", {})
	if not rules.is_empty() and victory != null:
		operation = OperationVictory.new(self, victory.V, rules)
		victory = operation
		if cai != null:
			cai = OperationAi.new(cai.A, operation)
	if salvo is SectorSalvo:
		for site in SectorMap.defended_planets():
			var launchers: PackedVector2Array = site.satellites.duplicate()
			for index in launchers.size():
				launchers[index] = SectorMap.to_battle(launchers[index], rs.world)
			_planet_batteries.append({"site": site.system, "side": 0 if operation != null else site.side,
				"center": SectorMap.to_battle(site.p, rs.world), "launchers": launchers,
				"ready_tick": 0, "next_launcher": 0})


func _fleet_phase(timers: bool) -> void:
	var wing: FleetState = st.by_id(operation.planet_fleet_id) if operation != null else null
	var wing_start := wing.pos if wing != null else Vector2.ZERO
	super._fleet_phase(timers)
	if wing != null and wing.pos != wing_start and terrain != null:
		_keep_wing_quantization_clear(wing, wing_start)
	if not timers or _planet_batteries.is_empty():
		return
	# A defended planet shares one firing cadence across all of its satellites.
	var interval := BattleRules.ticks(PLANET_DEFENSE_INTERVAL_S, st.hz)
	for battery in _planet_batteries:
		if st.tick < battery.ready_tick:
			continue
		var side: int = battery.side
		if operation != null:
			if not operation.site_active(battery.site):
				continue
			side = operation.site_owner(battery.site)
		var target := _planet_defense_target(battery.center, side)
		if target == null:
			continue
		_fire_planet_defense(battery, side, target)
		battery.ready_tick = st.tick + interval
		battery.next_launcher = (int(battery.next_launcher) + 1) % battery.launchers.size()


func _keep_wing_quantization_clear(wing: FleetState, start: Vector2) -> void:
	# Quantization can put an otherwise traversable step exactly on a blocker test edge.
	var rounded := BattleRules.quant_v(wing.pos)
	if terrain.can_traverse(rounded, rounded):
		return
	for direction in [Vector2.RIGHT, Vector2.DOWN, Vector2.LEFT, Vector2.UP]:
		var candidate := BattleRules.quant_v(rounded + Vector2(direction) * 0.01)
		if terrain.can_traverse(start, candidate):
			wing.pos = candidate
			return
	wing.pos = start


func _planet_defense_target(center: Vector2, side: int) -> FleetState:
	var target: FleetState
	var nearest := SectorMap.DEFENSE_RADIUS * SectorMap.DEFENSE_RADIUS
	for fleet in st.fleets:
		if fleet.side == side or fleet.dead or fleet.out != "" or fleet.max_hull <= 0 or st.tick < fleet.wait:
			continue
		var distance := center.distance_squared_to(fleet.pos)
		if distance <= nearest and (target == null or distance < nearest or fleet.id < target.id):
			target = fleet
			nearest = distance
	return target


func _fire_planet_defense(battery: Dictionary, side: int, target: FleetState) -> void:
	var index: int = battery.next_launcher
	_fire_sector_installation(battery.site, index, side, battery.launchers[index],
		target, PLANET_DEFENSE_DAMAGE)


func _fire_sector_installation(site: String, index: int, side: int, origin: Vector2,
		target: FleetState, damage: float) -> void:
	# A fixed installation has a position and a side but never joins the fleet roster.
	var source := FleetState.new()
	source.id = -1
	source.side = side
	source.pos = origin
	var band := salvo.band(source, origin.distance_to(target.pos))
	var event_index := _events.size()
	salvo._resolve({"src": source, "tgt": target, "cat": "line_fire", "hit": true,
		"dmg": damage, "acc": BattleRules.BP, "band": band,
		"wband": "resolution" if target.mstate == "retreat" else band,
		"sector": salvo.sector(origin, target), "n": 1, "eid": st.new_event_id()})
	var marker := {"origin": origin, "site": site, "satellite": index, "side": side}
	if index < 0:
		marker["elevation"] = -5.0
	_events[event_index].value.merge(marker)


func fingerprint() -> String:
	var base := super.fingerprint()
	if operation != null:
		base += "|operation|" + operation.state_key()
	if _planet_batteries.is_empty():
		return base.sha256_text() if operation != null else base
	var battery_state := PackedStringArray()
	for battery in _planet_batteries:
		battery_state.append("%s:%d:%d" % [battery.site, battery.ready_tick, battery.next_launcher])
	return (base + "|defense|" + ",".join(battery_state)).sha256_text()


func operation_snapshot() -> Dictionary:
	return operation.snapshot() if operation != null else {}


func set_facility_control(control: String, enabled: bool) -> bool:
	if operation == null or not operation.can_set_facility_control(control):
		return false
	if operation.facility_controls[control] != enabled:
		issue(command(0, [], "sector_facility_control", -1, Vector2.ZERO, {"control": control, "enabled": enabled}))
	return true


func operation_can_control(fleet_id: int) -> bool:
	var fleet := st.by_id(fleet_id)
	return operation.player_can_control(fleet) if operation != null else fleet != null and fleet.side == 0


func _apply_human(order: Dictionary) -> void:
	if operation == null:
		super._apply_human(order)
		return
	var kind := str(order.kind)
	if int(order.side) != 0 or st.over:
		return
	if kind == "sector_wu_choice":
		var mode := str(order.get("args", {}).get("mode", ""))
		if not operation.choose_wu(mode):
			_reject(null, "unknown_command", 0)
		return
	if kind == "sector_facility_control":
		var args: Variant = order.get("args", {})
		if not args is Dictionary or not args.get("control") is String or not args.get("enabled") is bool \
				or not order.get("ids", []).is_empty() or not operation.set_facility_control(args.control, args.enabled):
			_reject(null, "unknown_command", 0)
		return
	if kind == "sector_site_attack":
		_apply_site_attack(order)
		return
	# Operation authority applies to immediate and queued orders before the
	# base command path has an opportunity to take over an AI squadron.
	for id in order.get("ids", []):
		var fleet := st.by_id(int(id))
		if fleet != null and not operation.player_can_control(fleet):
			_reject(null, "unknown_command", 0)
			return
	if kind == "delegate":
		_reject(null, "unknown_command", 0)
		return
	var event_count := _events.size()
	super._apply_human(order)
	if kind in ["move", "attack", "stop", "retreat", "restore", "rally", "place", "charge"]:
		for index in range(event_count, _events.size()):
			if _events[index].kind == "rejected":
				return
		for fleet in _cmd_fleets(order):
			operation.capture.clear_order(fleet.id)


func _apply_site_attack(order: Dictionary) -> void:
	var args: Variant = order.get("args", {})
	var ids: Variant = order.get("ids", [])
	if not args is Dictionary or not args.get("site") is String or not ids is Array:
		_reject(null, "bad_target", 0)
		return
	var goals := operation.player_site_attack_goals(ids, args.site)
	if goals.is_empty():
		_reject(null, "bad_target", 0)
		return
	for id in goals:
		var fleet := st.by_id(id)
		var kind := "stop" if fleet.pos.is_equal_approx(goals[id]) else "move"
		super._apply_human(command(0, [id], kind, -1, goals[id]))
		operation.capture.set_player_order(id, fleet.side, args.site, operation_can_control)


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
	if not result.get("sector_operation", {}).is_empty():
		combat["sector_operation_reserves"] = true
		if combat.has("victory"):
			combat.victory.time_limit_s = maxi(1, int(result.sector_operation.get("deadline_s", 600)))
		_set_operation_exit_points(result)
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

static func _set_operation_exit_points(profile: Dictionary) -> void:
	var arena := SectorMap.new()
	var bounds := Vector2(float(profile.rules.world_w), float(profile.rules.world_h))
	var north := SectorMap.to_battle(Vector2(arena.vertical_axis(-1940.0), -1940.0), bounds)
	var west := SectorMap.to_battle(Vector2(-3020.0, arena.horizontal_axis(-3020.0)), bounds)
	arena.free()
	var exits: Dictionary = profile.get("scenario", {}).get("escape_points", {})
	for side in ["cao_cao", "liu_sun_alliance"]:
		if exits.has(side):
			var point := north if side == "cao_cao" else west
			exits[side]["position"] = [point.x, point.y]


func _spawn(definition: Dictionary, side: int) -> FleetState:
	if salvo != null and not salvo is SectorSalvo:
		salvo = OperationSalvo.new(self, salvo.C) if salvo.C.get("sector_operation_reserves", false) \
			else SectorSalvo.new(self, salvo.C)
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
