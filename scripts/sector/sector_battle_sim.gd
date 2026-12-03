extends BattleSim

const CampaignLogistics := preload("res://scripts/sector/sector_campaign_logistics.gd")
const CampaignCheckpoint := preload("res://scripts/sector/sector_campaign_checkpoint.gd")
const CampaignAi := preload("res://scripts/sector/sector_campaign_logistics_ai.gd")
const FleetProvisions := preload("res://scripts/sector/sector_campaign_provisions.gd")
const CAMPAIGN_LOGISTICS_RULES_VERSION := 1
const OperationVictory := preload("res://scripts/sector/sector_operation_victory.gd")
const OperationAi := preload("res://scripts/sector/sector_operation_ai.gd")
const SectorSalvo := preload("res://scripts/sector/sector_salvo.gd")
const SectorMap := preload("res://view/sector/sector_map.gd")
const RANGE_SCALE := 0.36
const ARRIVAL_RADIUS := 0.08
const AI_STANDOFF := 18.0
const DETECTION_RANGE := 48.0
const SCOUT_RANGE := 72.0
const BERTH_RADIUS := 12.0
const BERTH_CAPACITY := 2
const HOLD_SEARCH_DIRECTIONS := 16
const HOLD_LOCAL_RINGS := 6
const FORMATION_MOBILITY_BP := {"FRM-06": 5000, "FRM-05": 0, "FRM-01": 0, "FRM-02": 0, "FRM-03": -5000}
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


class CampaignSalvo extends SectorSalvo:
	func _shortage(fleet: FleetState, category: String) -> String:
		var reason := super._shortage(fleet, category)
		var stock: FleetProvisions = sim.get("provisions")
		if stock == null or reason not in ["", "ammo"]:
			return reason
		var pick := _pick_target(fleet, category)
		if pick.tgt != null and not stock.shot_available(fleet, _participating_ships(fleet, pick.q)):
			stock.flag_block(fleet, true)
			return "provisions" if reason.is_empty() else reason
		return reason

	func _plan_shot(fleet: FleetState, category: String, target: FleetState, qualified: Array) -> Dictionary:
		# The base volley reaches this hook only after both eligibility checks
		# and its ordinary ammunition commit have succeeded.
		var stock: FleetProvisions = sim.get("provisions")
		if stock != null:
			stock.pay_shot(fleet, _participating_ships(fleet, qualified))
		return super._plan_shot(fleet, category, target, qualified)

	func next_logistics_block(fleet: FleetState) -> Dictionary:
		if fleet.dead or not fleet.out.is_empty() or fleet.mstate == "retreat":
			return {}
		for category: String in C.categories:
			if sim.st.tick < int(fleet.next_fire[category]):
				continue
			var picked := _pick_target(fleet, category)
			if picked.tgt == null:
				continue
			var shot: Dictionary = C.weapons[category].shot
			var ammo := false
			if is_charge_cat(category):
				if fleet.wch[category] < 1:
					continue
			else:
				if fleet.energy_m < int(shot.energy) * BattleRules.MILLI \
						or fleet.heat_m + int(shot.heat) * BattleRules.MILLI > _heat_cap_m(fleet):
					continue
				if int(shot.ammo) <= 0 and int(fleet.ammo[category]) < int(shot.special):
					continue
				ammo = int(shot.ammo) > 0 and int(fleet.ammo[category]) < int(shot.ammo)
			var stock: FleetProvisions = sim.get("provisions")
			var needs_provisions := not stock.shot_available(fleet, _participating_ships(fleet, picked.q))
			if ammo or needs_provisions:
				return {"kind": "shot", "provisions": needs_provisions, "ammo": [category] if ammo else []}
		return {}

	func _participating_ships(fleet: FleetState, qualified: Array) -> int:
		var types := {}
		for platform: Dictionary in qualified:
			types[platform.type] = true
		var total := 0
		for type: String in types:
			total += present_of(fleet, type)
		return total

	func _pick_target(fleet: FleetState, category: String) -> Dictionary:
		if sim.st.tick < fleet.wait:
			return {"tgt": null, "q": []}
		return super._pick_target(fleet, category)

	func _resolve(shot: Dictionary) -> void:
		var source: FleetState = shot.src
		var target: FleetState = shot.tgt
		var mission: CampaignLogistics = sim.get("campaign_logistics")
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
		var logistics: CampaignLogistics = sim.get("campaign_logistics")
		if logistics != null and not orders and logistics.facility_reveals(side, target):
			return true
		var mission: OperationVictory = sim.get("operation")
		if mission != null:
			if sim.st.tick < target.wait:
				return false
			if not orders and mission.facility_reveals(side, target):
				return true
		for observer: FleetState in sim.st.fleets:
			if observer.side != side or observer.dead or observer.out != "":
				continue
			if mission != null and sim.st.tick < observer.wait:
				continue
			if observer.pos.distance_squared_to(target.pos) > SCOUT_RANGE * SCOUT_RANGE:
				continue
			for effect in _fx_of(observer):
				if _val(observer, effect.e, "reveal_radius", "") and (not orders or bool(effect.e.get("reveal_orders", false))):
					return true
		return false

class SectorDetection extends Detection:
	func view_range(fleet: FleetState) -> float:
		var skills := sim.skills as SectorSkills
		return SCOUT_RANGE if scout(fleet) or (skills != null and skills.extends_detection(fleet)) else DETECTION_RANGE

	func score(sensor: int, observer: FleetState, target: FleetState) -> int:
		return super.score(sensor, observer, target) if in_view(observer, target) else -1

	func in_view(observer: FleetState, target: FleetState) -> bool:
		if sim.get("operation") != null and (sim.st.tick < observer.wait or sim.st.tick < target.wait):
			return false
		var reach := view_range(observer)
		return observer.out.is_empty() and observer.pos.distance_squared_to(target.pos) <= reach * reach

var sector_fighter_target := -1
var _waiting_for_berth: Dictionary[int, int] = {}
var _berth_reservations: Dictionary[int, Vector2] = {}
var _berth_holds: Dictionary[int, Vector2] = {}
var _berth_relocations: Dictionary[int, bool] = {}
var _sector_formation_args := {}
var _ordered_headings: Dictionary[int, float] = {}
var _planet_batteries: Array[Dictionary] = []
var operation: OperationVictory
var campaign_logistics: CampaignLogistics
var provisions: FleetProvisions
var _campaign_profile := {}
var _campaign_advancing := false

func _init(seed_id: int = 0, hz: int = BattleRules.TICK_HZ, profile: Dictionary = {}) -> void:
	super(seed_id, hz, _sector_profile(profile))
	if detect != null:
		detect = SectorDetection.new(self, detect.D, detect.terr)
	if skills != null:
		skills = SectorSkills.new(self, skills.K)
	var settled := {}
	for fleet: FleetState in st.fleets:
		var point := fleet.pos
		if not _berth_point_allowed(point) or not _berths_accept(settled, {fleet.id: point}):
			point = _nearest_open_berth(fleet.pos, settled)
		if point.is_finite():
			fleet.pos = point
			fleet.home = point
			fleet.spawn = point
			settled[fleet.id] = point
	var rules: Dictionary = profile.get("sector_operation", {})
	if rules.get("logistics_only", false) and salvo is CampaignSalvo:
		_campaign_profile = profile.duplicate(true)
		provisions = FleetProvisions.new(self)
		campaign_logistics = CampaignLogistics.new(self)
		if cai != null:
			cai = CampaignAi.new(cai.A, campaign_logistics)
	elif not rules.is_empty() and victory != null:
		operation = OperationVictory.new(self, victory.V, rules)
		victory = operation
		if cai != null:
			cai = OperationAi.new(cai.A, operation)
	if salvo is SectorSalvo:
		for site in SectorMap.defended_planets():
			var launchers: PackedVector2Array = site.satellites.duplicate()
			for index in launchers.size():
				launchers[index] = SectorMap.to_battle(launchers[index], rs.world)
			_planet_batteries.append({"site": site.system, "side": 0 if operation != null or campaign_logistics != null else site.side,
				"center": SectorMap.to_battle(site.p, rs.world), "launchers": launchers,
				"ready_tick": 0, "next_launcher": 0})


func _tick() -> void:
	_campaign_advancing = true
	super._tick()
	if campaign_logistics != null and not st.over:
		campaign_logistics.check()
	_campaign_advancing = false


func _update_planet_batteries(timers: bool) -> void:
	if not timers or _planet_batteries.is_empty():
		return
	# A defended planet shares one firing cadence across all of its satellites.
	var interval := BattleRules.ticks(PLANET_DEFENSE_INTERVAL_S, st.hz)
	for battery in _planet_batteries:
		if st.tick < battery.ready_tick:
			continue
		var side: int = battery.side
		if campaign_logistics != null:
			if not campaign_logistics.planet_fire_enabled(battery.site):
				continue
			side = campaign_logistics.site_owner(battery.site)
		elif operation != null:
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
	if campaign_logistics != null:
		base += "|logistics|" + campaign_logistics.state_key() + "|" + str(provisions.snapshot())
		if cai is CampaignAi:
			base += "|" + cai.logistics_state_key()
	if operation != null:
		base += "|operation|" + operation.state_key()
	if _planet_batteries.is_empty():
		return base.sha256_text() if operation != null else base
	var battery_state := PackedStringArray()
	for battery in _planet_batteries:
		battery_state.append("%s:%d:%d" % [battery.site, battery.ready_tick, battery.next_launcher])
	return (base + "|defense|" + ",".join(battery_state)).sha256_text()


func operation_checkpoint() -> Dictionary:
	return {} if _campaign_advancing else CampaignCheckpoint.capture(self, _campaign_profile, CAMPAIGN_LOGISTICS_RULES_VERSION)


func write_operation_checkpoint(path: String) -> Error:
	return CampaignCheckpoint.write(path, operation_checkpoint())


static func restore_operation_checkpoint(packet: Dictionary) -> Dictionary:
	return CampaignCheckpoint.restore(packet, load("res://scripts/sector/sector_battle_sim.gd"), CAMPAIGN_LOGISTICS_RULES_VERSION)


static func read_operation_checkpoint(path: String) -> Dictionary:
	var packet: Variant = CampaignCheckpoint.read(path)
	if not packet is Dictionary:
		return {"ok": false, "sim": null, "error": "unreadable_checkpoint"}
	return restore_operation_checkpoint(packet)


func operation_snapshot() -> Dictionary:
	if campaign_logistics != null:
		var snapshot := campaign_logistics.snapshot()
		snapshot.fleet_provisions = provisions.snapshot()
		snapshot.rules_version = CAMPAIGN_LOGISTICS_RULES_VERSION
		snapshot.seed = st.seed_id
		return snapshot
	return operation.snapshot() if operation != null else {}


func operation_site_attack_reason(site_id: String, fleet_ids: Array) -> String:
	if campaign_logistics == null or st.over:
		return "inactive"
	return str(campaign_logistics.player_site_attack_plan(fleet_ids, site_id).reason)


func set_facility_control(control: String, enabled: bool, site_id := "") -> bool:
	if campaign_logistics != null:
		if not campaign_logistics.can_set_facility_control(control, site_id):
			return false
		issue(command(0, [], "sector_facility_control", -1, Vector2.ZERO,
			{"control": control, "enabled": enabled, "site": site_id}))
		return true
	if operation == null or not operation.can_set_facility_control(control):
		return false
	if operation.facility_controls[control] != enabled:
		issue(command(0, [], "sector_facility_control", -1, Vector2.ZERO, {"control": control, "enabled": enabled}))
	return true


func operation_can_control(fleet_id: int) -> bool:
	var fleet := st.by_id(fleet_id)
	return operation.player_can_control(fleet) if operation != null else fleet != null and fleet.side == 0


func _apply_human(order: Dictionary) -> void:
	if campaign_logistics != null:
		_apply_campaign_human(order)
		return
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


func _apply_campaign_human(order: Dictionary) -> void:
	var kind := str(order.kind)
	if kind in ["sector_facility_control", "sector_site_attack"]:
		if int(order.side) != 0 or st.over:
			return
		var args: Variant = order.get("args", {})
		if not args is Dictionary:
			_reject(null, "bad_target", 0)
			return
		if kind == "sector_facility_control":
			if not args.get("control") is String or not args.get("enabled") is bool \
					or not args.get("site", "") is String or not order.get("ids", []).is_empty() \
					or not campaign_logistics.set_facility_control(args.control, args.enabled, args.get("site", "")):
				_reject(null, "unknown_command", 0)
		else:
			_apply_campaign_site_attack(order.get("ids", []), args.get("site"))
		return
	var event_count := _events.size()
	super._apply_human(order)
	if int(order.side) != 0 or kind not in ["move", "attack", "stop", "retreat", "restore", "rally", "place", "charge", "delegate"]:
		return
	for index in range(event_count, _events.size()):
		if _events[index].kind == "rejected":
			return
	for fleet in _cmd_fleets(order):
		campaign_logistics.clear_order(fleet.id)
		if cai is CampaignAi:
			cai.cancel_resupply(fleet.id)


func _apply_campaign_site_attack(ids: Variant, site_id: Variant) -> void:
	if not ids is Array or not site_id is String:
		_reject(null, "bad_target", 0)
		return
	var plan := campaign_logistics.player_site_attack_plan(ids, site_id)
	if not str(plan.reason).is_empty():
		_reject(null, plan.reason, 0)
		return
	var goals: Dictionary = plan.goals
	for id in goals:
		var fleet := st.by_id(id)
		var kind := "stop" if fleet.pos.is_equal_approx(goals[id]) else "move"
		var event_count := _events.size()
		super._apply_human(command(0, [id], kind, -1, goals[id]))
		var rejected := false
		for index in range(event_count, _events.size()):
			if _events[index].kind == "rejected":
				rejected = true
				break
		if not rejected:
			campaign_logistics.set_player_order(fleet, site_id)
			if cai is CampaignAi:
				cai.cancel_resupply(fleet.id)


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
		var event_count := _events.size()
		super._apply_human(command(0, [id], kind, -1, goals[id]))
		var rejected := false
		for index in range(event_count, _events.size()):
			if _events[index].kind == "rejected":
				rejected = true
				break
		if not rejected:
			operation.capture.set_player_order(id, fleet.side, args.site, operation_can_control)


func _berths() -> Dictionary:
	var positions := {}
	for fleet: FleetState in st.fleets:
		if fleet.dead or not fleet.out.is_empty() or _retreating(fleet):
			continue
		if _berth_reservations.has(fleet.id):
			positions[fleet.id] = _berth_reservations[fleet.id]
		elif _berth_holds.has(fleet.id):
			positions[fleet.id] = _berth_holds[fleet.id]
		elif not fleet.has_move and not fleet.moving:
			positions[fleet.id] = fleet.pos
	return positions

func _within_berth(a: Vector2, b: Vector2) -> bool:
	return a.distance_squared_to(b) <= BERTH_RADIUS * BERTH_RADIUS

func _berths_accept(positions: Dictionary, candidates: Dictionary) -> bool:
	var combined: Dictionary = positions.duplicate()
	combined.merge(candidates, true)
	var candidate_points := candidates.values()
	var occupied_points := combined.values()
	# Check the neighbours as well as the proposed points. A candidate can
	# overload an existing berth even when its own neighbourhood fits.
	for point: Vector2 in occupied_points:
		if not candidate_points.any(func(candidate): return _within_berth(point, candidate)):
			continue
		var count := 0
		for other: Vector2 in occupied_points:
			if _within_berth(point, other):
				count += 1
				if count > BERTH_CAPACITY:
					return false
	return true

func _respects_berth_capacity(positions: Dictionary) -> bool:
	var existing := _berths()
	return _berths_accept(existing, existing if positions.is_empty() else positions)

func _allows_placement(fleets: Array[FleetState], displacement: Vector2) -> bool:
	var positions := {}
	for fleet in fleets:
		var point := BattleRules.quant_v(fleet.pos + displacement)
		if not _berth_point_allowed(point):
			return false
		positions[fleet.id] = point
	return _respects_berth_capacity(positions)

func _movement_position(_fleet: FleetState, _from: Vector2, to: Vector2) -> Vector2:
	var edge := Vector2.ONE * float(R.edge)
	return to.clamp(edge, rs.world - edge)

func _movement_speed_limit(fleet: FleetState) -> float:
	if salvo == null:
		return super._movement_speed_limit(fleet)
	var limit := (salvo as SectorSalvo).formation_speed_limit(fleet)
	if fleet.speed_cap > 0.0 and fleet.charge <= 0:
		limit = minf(limit, fleet.speed_cap)
	if provisions != null and (fleet.has_move or fleet.target_id >= 0):
		var ordinary := fleet.speed * (float(R.charge_speed_mul) if fleet.charge > 0 else 1.0)
		if fleet.speed_cap > 0.0 and fleet.charge <= 0:
			ordinary = minf(ordinary, fleet.speed_cap)
		if terrain != null:
			ordinary *= float(BattleRules.BP) / float(terrain.move_cost_bp(fleet.pos))
		if cmd != null:
			ordinary *= 1.0 + cmd.penalty(fleet, "move_pct")
		if skills != null:
			ordinary *= skills.mulf(fleet, "speed_mul_bp")
		limit = provisions.movement_speed(fleet, minf(ordinary, limit))
	return limit

func _arrived_at_waypoint(fleet: FleetState, radius: float) -> bool:
	if not super._arrived_at_waypoint(fleet, radius) or _berth_holds.has(fleet.id):
		return false
	if fleet.route.is_empty() and not _retreating(fleet):
		if _berth_reservations.get(fleet.id) != fleet.move_to:
			return false
		if terrain != null and not terrain.can_traverse(fleet.pos, fleet.move_to):
			return false
		fleet.pos = fleet.move_to
	return true

func _fleet_phase(timers: bool) -> void:
	var wing: FleetState = st.by_id(operation.planet_fleet_id) if operation != null else null
	var wing_start := wing.pos if wing != null else Vector2.ZERO
	var group_speeds := {}
	for fleet: FleetState in st.fleets:
		if fleet.dead or not fleet.has_move or not fleet.out.is_empty() or _retreating(fleet):
			_release_berth(fleet.id)
			continue
		if fleet.move_grp != 0:
			group_speeds[fleet.move_grp] = minf(group_speeds.get(fleet.move_grp, INF), fleet.speed)
	for fleet: FleetState in st.fleets:
		if fleet.has_move and group_speeds.has(fleet.move_grp):
			fleet.speed_cap = group_speeds[fleet.move_grp]
	_reserve_arrivals()
	var destinations := {}
	for id: int in _berth_holds:
		var fleet := st.by_id(id)
		destinations[id] = fleet.move_to
		fleet.move_to = _berth_holds[id]
	var prior_positions: Dictionary[int, Vector2] = {}
	if provisions != null:
		for fleet: FleetState in st.fleets:
			prior_positions[fleet.id] = fleet.pos
	super._fleet_phase(timers)
	if provisions != null:
		for fleet: FleetState in st.fleets:
			provisions.movement_committed(fleet, prior_positions[fleet.id], fleet.moving)
	for id: int in destinations:
		var fleet := st.by_id(id)
		if _berth_holds.has(id):
			fleet.move_to = destinations[id]
		if not fleet.has_move:
			_release_berth(id)
	if wing != null and wing.pos != wing_start and terrain != null:
		_keep_wing_quantization_clear(wing, wing_start)
	_update_planet_batteries(timers)

func _release_berth(id: int) -> void:
	_waiting_for_berth.erase(id)
	_berth_reservations.erase(id)
	_berth_holds.erase(id)
	_berth_relocations.erase(id)

func _reserve_arrivals() -> void:
	var groups := {}
	for fleet: FleetState in st.fleets:
		if fleet.dead or not fleet.has_move or not fleet.out.is_empty() or _retreating(fleet):
			continue
		var key := Vector2i(fleet.move_grp, 0 if fleet.move_grp != 0 else fleet.id)
		if not groups.has(key):
			groups[key] = []
		groups[key].append(fleet)
	var requests: Array[Dictionary] = []
	for members: Array in groups.values():
		var points := {}
		var ready := false
		for fleet: FleetState in members:
			if _berth_reservations.has(fleet.id):
				continue
			var final_point: Vector2 = fleet.move_to if fleet.route.is_empty() else fleet.route.back()
			points[fleet.id] = final_point
			ready = ready or _waiting_for_berth.has(fleet.id) \
				or (fleet.route.is_empty() and _within_berth(fleet.pos, final_point))
		if not ready or points.is_empty():
			continue
		var ids := points.keys()
		ids.sort()
		var waiting_since := st.tick
		for id: int in ids:
			waiting_since = mini(waiting_since, _waiting_for_berth.get(id, st.tick))
		requests.append({"positions": points, "ids": ids, "since": waiting_since})
	requests.sort_custom(func(a: Dictionary, b: Dictionary):
		return a.since < b.since or (a.since == b.since and a.ids[0] < b.ids[0]))
	for request: Dictionary in requests:
		if _respects_berth_capacity(request.positions):
			for id: int in request.ids:
				_release_berth(id)
				_berth_reservations[id] = request.positions[id]
		else:
			for id: int in request.ids:
				if not _waiting_for_berth.has(id):
					_waiting_for_berth[id] = st.tick
				var fleet := st.by_id(id)
				if not _berth_holds.has(id) and fleet.route.is_empty() and _within_berth(fleet.pos, fleet.move_to):
					_seek_holding_position(fleet)

func _seek_holding_position(fleet: FleetState) -> void:
	var positions := _berths()
	positions.erase(fleet.id)
	var holding := _nearest_open_berth(fleet.pos, positions, fleet.pos)
	if holding.is_finite():
		_berth_holds[fleet.id] = holding

func _holds_at_waypoint(fleet: FleetState) -> bool:
	if not _berth_holds.has(fleet.id) or not super._arrived_at_waypoint(fleet, R.arrive_r):
		return false
	if terrain != null and not terrain.can_traverse(fleet.pos, fleet.move_to):
		return false
	fleet.pos = fleet.move_to
	return true

func _on_motion_end(fleet: FleetState) -> void:
	_release_berth(fleet.id)
	fleet.moving = false
	if _retreating(fleet) or _respects_berth_capacity({fleet.id: fleet.pos}):
		return
	_relocate_to_open_berth(fleet)

func _relocate_to_open_berth(fleet: FleetState) -> void:
	var positions := _berths()
	positions.erase(fleet.id)
	var holding := _nearest_open_berth(fleet.pos, positions, fleet.pos)
	if holding.is_finite():
		fleet.has_move = true
		fleet.move_to = holding
		_berth_reservations[fleet.id] = holding
		_berth_relocations[fleet.id] = true

func _spawn_reinf() -> void:
	if st.reinf:
		return
	var positions := _berths()
	var definitions: Array = []
	for source: Dictionary in _reinf_def:
		var point := _nearest_open_berth(Vector2(source.x, source.y), positions)
		if not point.is_finite():
			return
		positions[st.next_id + definitions.size()] = point
		var definition := source.duplicate()
		definition.x = point.x
		definition.y = point.y
		definitions.append(definition)
	_spawn_reinforcement_roster(definitions)

func _berth_point_allowed(point: Vector2) -> bool:
	var edge := Vector2.ONE * float(R.edge)
	return point.is_finite() and point.clamp(edge, rs.world - edge) == point \
		and (terrain == null or terrain.can_traverse(point, point))

func _nearest_open_berth(point: Vector2, positions: Dictionary, from := Vector2.INF) -> Vector2:
	var edge := Vector2.ONE * float(R.edge)
	var origin := point.clamp(edge, rs.world - edge)
	var spacing := BERTH_RADIUS * 0.5
	var limit := ceili(rs.world.length() / spacing)
	var checked := {}
	for ring in range(0, limit + 1):
		# Check the nearby open space first. Use the actual navigation and
		# occupancy boundaries before extending the coarse search.
		if ring == HOLD_LOCAL_RINGS + 1:
			var boundary_points := _berth_boundary_points(origin, positions)
			for candidate: Vector2 in boundary_points:
				var accepted := _check_berth_candidate(candidate, positions, from, checked)
				if accepted.is_finite():
					return accepted
		for direction in (1 if ring == 0 else HOLD_SEARCH_DIRECTIONS):
			var offset := Vector2.from_angle(direction * TAU / HOLD_SEARCH_DIRECTIONS) * ring * spacing
			var accepted := _check_berth_candidate(origin + offset, positions, from, checked)
			if accepted.is_finite():
				return accepted
	return Vector2.INF

func _check_berth_candidate(point: Vector2, positions: Dictionary, from: Vector2, checked: Dictionary) -> Vector2:
	var edge := Vector2.ONE * float(R.edge)
	var candidate := BattleRules.quant_v(point.clamp(edge, rs.world - edge))
	if checked.has(candidate):
		return Vector2.INF
	checked[candidate] = true
	if not _berth_point_allowed(candidate) or not _berths_accept(positions, {-1: candidate}):
		return Vector2.INF
	if from.is_finite() and terrain != null and not terrain.next_waypoint(from, candidate).is_finite():
		return Vector2.INF
	return candidate

func _berth_boundary_points(origin: Vector2, positions: Dictionary) -> PackedVector2Array:
	var points: Array[Vector2] = []
	var occupied := positions.values()
	var edge := Vector2.ONE * float(R.edge)
	var opposite := rs.world - edge
	var boundaries: Array[PackedVector2Array] = terrain.navigation_blockers() if terrain else []
	boundaries.append(PackedVector2Array([edge, Vector2(opposite.x, edge.y),
		opposite, Vector2(edge.x, opposite.y)]))
	for boundary in boundaries:
		for index in boundary.size():
			var start := boundary[index]
			var end := boundary[(index + 1) % boundary.size()]
			var normal := (end - start).orthogonal().normalized()
			var samples: Array[Vector2] = [start, end, start.lerp(end, 0.5),
				Geometry2D.get_closest_point_to_segment(origin, start, end)]
			for center: Vector2 in occupied:
				_add_berth_edge_contacts(samples, start, end, center)
			for sample in samples:
				for clearance in [0.125, 0.5, 2.0]:
					points.append(sample + normal * clearance)
					points.append(sample - normal * clearance)
	for center: Vector2 in occupied:
		var toward_origin := (origin - center).angle()
		for i in HOLD_SEARCH_DIRECTIONS:
			var axis := Vector2.from_angle(toward_origin + i * TAU / HOLD_SEARCH_DIRECTIONS)
			points.append(center + axis * (BERTH_RADIUS + 0.125))
	points.sort_custom(func(a: Vector2, b: Vector2):
		var da := origin.distance_squared_to(a)
		var db := origin.distance_squared_to(b)
		if da != db:
			return da < db
		return a.x < b.x if a.x != b.x else a.y < b.y)
	return PackedVector2Array(points)

func _add_berth_edge_contacts(samples: Array[Vector2], start: Vector2, end: Vector2, center: Vector2) -> void:
	var axis := start.direction_to(end)
	var length := start.distance_to(end)
	if is_zero_approx(length):
		return
	var along := (center - start).dot(axis)
	var closest := start + axis * along
	var perpendicular_sq := center.distance_squared_to(closest)
	if perpendicular_sq > BERTH_RADIUS * BERTH_RADIUS:
		return
	var reach := sqrt(BERTH_RADIUS * BERTH_RADIUS - perpendicular_sq)
	for crossing in [along - reach - 0.125, along + reach + 0.125]:
		if crossing >= 0.0 and crossing <= length:
			samples.append(start + axis * crossing)

static func _sector_profile(profile: Dictionary) -> Dictionary:
	if profile.get("combat", {}).is_empty():
		return profile
	var result := profile.duplicate(true)
	var combat: Dictionary = result.combat
	for formation: String in FORMATION_MOBILITY_BP:
		combat.formations[formation].mobility_bp = FORMATION_MOBILITY_BP[formation]
	var operation_rules: Dictionary = result.get("sector_operation", {})
	if operation_rules.get("logistics_only", false):
		combat["sector_campaign_logistics"] = true
		if combat.has("supply"):
			combat.supply.bases = []
	elif not operation_rules.is_empty():
		combat["sector_operation_reserves"] = true
		if combat.has("victory"):
			combat.victory.time_limit_s = maxi(1, int(result.sector_operation.get("deadline_s", 600)))
		_set_operation_exit_points(result)
	var movement_field: Dictionary = combat.get("terrain", {}).get("movement_field", {})
	if not movement_field.is_empty():
		movement_field["navigation"] = SectorMap.navigation_field()
	for key in ["assault_r", "artillery_default_r", "line_fire_default_r"]:
		combat.bands[key] = float(combat.bands[key]) * RANGE_SCALE
	combat.detection.distance_units_per_point = float(combat.detection.distance_units_per_point) * RANGE_SCALE
	combat.movement.contact_r = float(combat.movement.contact_r) * RANGE_SCALE
	result.rules.ai_flag_engage_r = float(combat.detection.radar_r) * RANGE_SCALE
	combat.detection.view_r = DETECTION_RANGE
	combat.detection.radar_r = SCOUT_RANGE
	result.rules.arrive_r = ARRIVAL_RADIUS
	var realtime: Dictionary = result.get("scenario", {}).get("realtime_rules", {})
	var holds: Dictionary = realtime.get("range_band_hold", {})
	if not holds.is_empty():
		holds.merge({"barrage_distance": AI_STANDOFF, "engagement_distance": AI_STANDOFF, "assault_distance": AI_STANDOFF}, true)
	for skill: Dictionary in realtime.get("special_skills", {}).get("skills", []):
		var effects: Dictionary = skill.get("effects", {})
		if effects.has("reveal_radius"):
			effects.reveal_radius = float(effects.reveal_radius) * 0.28
			for condition: Dictionary in skill.get("ai_when", {}).get("all", []):
				if condition.has("estimated_within"):
					condition.estimated_within = minf(float(condition.estimated_within), effects.reveal_radius)
	var ai: Dictionary = result.get("ai", {})
	if not ai.is_empty():
		ai.slack = minf(float(ai.slack), 2.0)
		for faction: Dictionary in ai.factions.values():
			faction.standoff = minf(float(faction.standoff) * 0.32, AI_STANDOFF)
			faction.engage_trigger_r = float(faction.engage_trigger_r) * RANGE_SCALE
		for posture: Dictionary in ai.postures.values():
			if posture.has("min_dist"):
				posture.min_dist = minf(float(posture.min_dist) * 0.20, AI_STANDOFF)
	return result

static func _set_operation_exit_points(profile: Dictionary) -> void:
	var arena := SectorMap.new()
	var bounds := Vector2(float(profile.rules.world_w), float(profile.rules.world_h))
	var north_edge := SectorMap.MAP.position.y + 160.0
	var west_edge := SectorMap.MAP.position.x + 180.0
	var north := SectorMap.to_battle(Vector2(arena.vertical_axis(north_edge), north_edge), bounds)
	var west := SectorMap.to_battle(Vector2(west_edge, arena.horizontal_axis(west_edge)), bounds)
	arena.free()
	var exits: Dictionary = profile.get("scenario", {}).get("escape_points", {})
	for side in ["cao_cao", "liu_sun_alliance"]:
		if exits.has(side):
			var point := north if side == "cao_cao" else west
			exits[side]["position"] = [point.x, point.y]


func _spawn(definition: Dictionary, side: int) -> FleetState:
	if salvo != null and not salvo is SectorSalvo:
		if salvo.C.get("sector_campaign_logistics", false):
			salvo = CampaignSalvo.new(self, salvo.C)
		elif salvo.C.get("sector_operation_reserves", false):
			salvo = OperationSalvo.new(self, salvo.C)
		else:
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
	var fleets := _cmd_fleets(order)
	if morale != null:
		fleets = fleets.filter(func(fleet): return not morale.forced(fleet))
	if kind == "ai_move" and not fleets.is_empty() and fleets.all(func(fleet):
		return fleet.has_move and fleet.route.is_empty() and fleet.move_to == order.point):
		return
	var previous: Dictionary = args.get("orders", {})
	if kind == "restore":
		fleets = fleets.filter(func(fleet): return previous.has(fleet.id) or previous.has(str(fleet.id)))
	var settling := {}
	if kind in ["stop", "face", "restore"]:
		for fleet: FleetState in fleets:
			if kind != "restore" or not bool(previous.get(fleet.id, previous.get(str(fleet.id)))[0]):
				settling[fleet.id] = fleet.pos
		if not settling.is_empty() and not _respects_berth_capacity(settling):
			_reject(_lead(fleets), "hex_capacity", int(order.side))
			return
	if kind == "counter_launch" and int(order.side) == 0:
		_reject(_lead(fleets), "unknown_command", 0)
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
	for fleet: FleetState in fleets:
		if kind != "delegate":
			_release_berth(fleet.id)
		if settling.has(fleet.id) or kind == "place":
			fleet.moving = false
		elif kind == "attack":
			fleet.moving = false
			if not _respects_berth_capacity({fleet.id: fleet.pos}):
				_relocate_to_open_berth(fleet)
		if int(order.side) == 0:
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
	if cai is CampaignAi and cai.is_resupplying(fleet.id):
		return Vector2.INF
	if _berth_relocations.has(fleet.id):
		return Vector2.INF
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
			var path: Array = order.args.get("via", []).duplicate()
			path.append(order.point)
			fleet.route.clear()
			for i in path.size():
				var waypoint: Vector2 = path[i] + offsets[key]
				var point := BattleRules.quant_v(waypoint.clamp(minimum, maximum))
				if i == 0:
					fleet.move_to = point
				else:
					fleet.route.append(point)
			if not order.args.has("facing_deg"):
				fleet.face_set = false

func _bundle_layout(fleets: Array, formation: String) -> void:
	if _sector_formation_args.get("keep_group_route", false):
		return
	for fleet: FleetState in fleets:
		_release_berth(fleet.id)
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
