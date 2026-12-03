extends CommanderAi

const CampaignLogistics := preload("res://scripts/sector/sector_campaign_logistics.gd")

const SERVICE_PERIOD_MS := 10000
const STATIONARY_MS := 10000

var operation: CampaignLogistics
var _resupply: Dictionary[int, Dictionary] = {}
var _ready_ms: Dictionary[int, int] = {}


func _init(config: Dictionary, mission: CampaignLogistics) -> void:
	super(config)
	operation = mission



func _think_fleet(sim: BattleSim, fleet: FleetState, side: int, foes: Array[Dictionary],
		view: Dictionary, level: Dictionary, allies: Array[Vector2]) -> void:
	if sim.st.tick >= fleet.wait and not fleet.dead and not sim.morale.fleeing(fleet) and _guide_resupply(sim, fleet):
		return
	super._think_fleet(sim, fleet, side, foes, view, level, allies)


func _drive_to(sim: BattleSim, fleet: FleetState, point: Vector2) -> void:
	if fleet.pos.distance_to(point) > 4.0:
		if not fleet.has_move or not fleet.move_to.is_equal_approx(point):
			_do(sim, fleet, "ai_move", -1, point)
	elif fleet.has_move:
		_do(sim, fleet, "ai_move", -1, fleet.pos)


func _guide_resupply(sim: BattleSim, fleet: FleetState) -> bool:
	var clock := sim.st.clock_ms
	var attempt: Dictionary = _resupply.get(fleet.id, {})
	if attempt.is_empty():
		if clock < int(_ready_ms.get(fleet.id, 0)):
			return false
		var reason := operation.ai_supply_reason(fleet)
		if reason.is_empty():
			return false
		var destination := operation.ai_supply_options(fleet, reason)
		if destination.is_empty():
			return false
		var original_destination := fleet.move_to if fleet.has_move else Vector2.INF
		attempt = {"reason": reason, "site": destination.site, "point": destination.point,
			"alternative": false, "due_ms": -1, "phase": "moving", "original_destination": original_destination}
		_resupply[fleet.id] = attempt
		sim.emit("sector_ai_resupply_started", fleet.id, -1, fleet.pos,
			{"site": attempt.site, "reason": reason})
	if operation.ai_within_supply_range(fleet, attempt.site):
		if fleet.has_move:
			_do(sim, fleet, "ai_move", -1, fleet.pos)
		attempt.phase = "waiting"
	else:
		_drive_to(sim, fleet, attempt.point)
	return true


func cancel_resupply(id: int) -> void:
	_resupply.erase(id)


func is_resupplying(id: int) -> bool:
	return _resupply.has(id)


func mark_service_attempts(clock: int) -> void:
	var sim := operation.sim
	var stock: RefCounted = sim.get("provisions")
	for id: int in _resupply.keys():
		var fleet := sim.st.by_id(id)
		if fleet == null or not stock.sim_active(fleet) or (fleet.side == 0 and fleet.control == "direct"):
			_resupply.erase(id)
			continue
		var attempt: Dictionary = _resupply[id]
		var since: int = stock.ledger(fleet).stationary_since_ms
		if since < 0 or fleet.has_move or fleet.moving or not operation.ai_within_supply_range(fleet, attempt.site):
			attempt.due_ms = -1
			continue
		attempt.phase = "waiting"
		var earliest := maxi(clock, since + STATIONARY_MS)
		attempt.due_ms = ((earliest + SERVICE_PERIOD_MS - 1) / SERVICE_PERIOD_MS) * SERVICE_PERIOD_MS


func revalidate_resupply(clock: int) -> void:
	var sim := operation.sim
	for id: int in _resupply.keys():
		var fleet := sim.st.by_id(id)
		var attempt: Dictionary = _resupply[id]
		# The due tick is already committed to the ordinary service transaction.
		if attempt.due_ms == clock or operation.ai_supply_destination_valid(fleet, attempt):
			continue
		var alternative := {} if attempt.alternative else operation.ai_supply_options(fleet, attempt.reason, attempt.site)
		if alternative.is_empty():
			_end_resupply(fleet, false, clock)
			continue
		attempt.site = alternative.site
		attempt.point = alternative.point
		attempt.alternative = true
		attempt.phase = "moving"
		attempt.due_ms = -1
		_guide_resupply(sim, fleet)


func note_service(id: int, offer: Dictionary) -> void:
	var attempt: Dictionary = _resupply.get(id, {})
	if not attempt.is_empty() and attempt.due_ms == operation.sim.st.clock_ms:
		attempt.success = operation.satisfies_supply_reason(attempt.reason, offer)
		attempt.paid_by = offer.site


func finish_service_attempts(clock: int) -> void:
	for id: int in _resupply.keys():
		var attempt: Dictionary = _resupply[id]
		if attempt.due_ms == clock:
			_end_resupply(operation.sim.st.by_id(id), bool(attempt.get("success", false)), clock)


func _end_resupply(fleet: FleetState, success: bool, clock: int) -> void:
	var attempt: Dictionary = _resupply[fleet.id]
	_resupply.erase(fleet.id)
	_ready_ms[fleet.id] = clock + 20000
	var sim := operation.sim
	var next: Vector2 = attempt.original_destination
	if not fleet.dead and fleet.out.is_empty() and not sim.morale.fleeing(fleet) and next.is_finite() \
			and (sim.terrain == null or sim.terrain.next_waypoint(fleet.pos, next).is_finite()):
		_drive_to(sim, fleet, next)
	sim.emit("sector_ai_resupply_finished", fleet.id, -1, fleet.pos,
		{"site": attempt.site, "paid_by": attempt.get("paid_by", ""), "success": success,
			"next_attempt_s": float(_ready_ms[fleet.id]) / BattleRules.MILLI})


func logistics_state_key() -> String:
	return str([_resupply, _ready_ms])
