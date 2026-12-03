extends RefCounted

const Geometry := preload("res://scripts/sector/sector_campaign_geometry.gd")
const CAPACITY := {
	"SHP-01": 160, "SHP-02": 110, "SHP-03": 100, "SHP-04": 100,
	"SHP-05": 400, "SHP-06": 90, "SHP-07": 75, "SHP-08": 50,
}
const SHOT_COST := 2
const STATIONARY_MS := 10000

var _battle_ref: WeakRef
var _sim: BattleSim:
	get:
		return _battle_ref.get_ref() as BattleSim
var _ledgers: Dictionary[int, Dictionary] = {}


func _init(simulation: BattleSim) -> void:
	_battle_ref = weakref(simulation)
	for fleet in _sim.st.fleets:
		register_fleet(fleet)


func register_fleet(fleet: FleetState) -> void:
	var limit := capacity(fleet)
	_ledgers[fleet.id] = {"current": limit, "max": limit, "stationary_since_ms": 0 if sim_active(fleet) else -1,
		"slowed": false, "blocked": false, "travel_remainder": 0.0}


func capacity(fleet: FleetState) -> int:
	if fleet.dead or not fleet.out.is_empty():
		return 0
	var count := 0
	for kind: String in fleet.stages:
		count += _sim.salvo.present_of(fleet, kind) * int(CAPACITY.get(kind, 0))
	return count


func ledger(fleet: FleetState) -> Dictionary:
	if not _ledgers.has(fleet.id):
		register_fleet(fleet)
	var row: Dictionary = _ledgers[fleet.id]
	var limit := capacity(fleet)
	row.max = limit
	row.current = mini(int(row.current), limit)
	if limit == 0:
		row.stationary_since_ms = -1
		row.slowed = false
		row.blocked = false
	return row


func movement_speed(fleet: FleetState, speed: float) -> float:
	var row := ledger(fleet)
	row.slowed = int(row.current) < _sim.salvo.present_ships(fleet)
	return speed * 0.5 if row.slowed else speed


func movement_committed(fleet: FleetState, from: Vector2, moving: bool) -> void:
	var row := ledger(fleet)
	if not sim_active(fleet):
		row.stationary_since_ms = -1
		row.slowed = false
		return
	if moving or not from.is_equal_approx(fleet.pos):
		row.stationary_since_ms = -1
		var distance := float(row.travel_remainder) + from.distance_to(fleet.pos)
		var units := floori((distance + 0.000001) / Geometry.DISTANCE_PER_PROVISION)
		row.travel_remainder = maxf(0.0, distance - units * Geometry.DISTANCE_PER_PROVISION)
		row.current = maxi(0, int(row.current) - units * _sim.salvo.present_ships(fleet))
	else:
		if int(row.stationary_since_ms) < 0:
			row.stationary_since_ms = roundi(float(_sim.st.tick) * BattleRules.MILLI / _sim.st.hz)
		row.slowed = false


func sim_active(fleet: FleetState) -> bool:
	return not fleet.dead and fleet.out.is_empty() and fleet.mstate != "retreat" \
		and not fleet.retreat_order and _sim.st.tick >= fleet.wait


func is_stationary_for_service(fleet: FleetState, now_ms: int) -> bool:
	var since := int(ledger(fleet).stationary_since_ms)
	return sim_active(fleet) and not fleet.has_move and not fleet.moving \
		and since >= 0 and now_ms - since >= STATIONARY_MS


func shot_available(fleet: FleetState, ships: int) -> bool:
	return int(ledger(fleet).current) >= ships * SHOT_COST


func pay_shot(fleet: FleetState, ships: int) -> void:
	var row := ledger(fleet)
	row.current -= ships * SHOT_COST
	row.blocked = false


func flag_block(fleet: FleetState, blocked: bool) -> void:
	ledger(fleet).blocked = blocked


func refill(fleet: FleetState, amount: int) -> void:
	var row := ledger(fleet)
	row.current = mini(int(row.max), int(row.current) + amount)
	if int(row.current) > 0:
		row.blocked = false


func snapshot() -> Dictionary:
	var result := {}
	for fleet in _sim.st.fleets:
		var display := ledger(fleet).duplicate()
		display.value = display.current
		result[fleet.id] = display
	return result
