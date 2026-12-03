extends CommanderAi

const CombatHex := preload("res://scripts/sector/sector_combat_hex.gd")
const OperationRules := preload("res://scripts/sector/sector_operation_victory.gd")
const LOCAL_CONTACT_RANGE := 48.0

var operation: OperationRules


func _init(config: Dictionary, mission: OperationRules) -> void:
	super(config)
	operation = mission


func think(sim: BattleSim) -> void:
	operation.refresh_assault_line()
	super.think(sim)


func _use_automatic_chain_host() -> bool:
	# 기본 기류 창을 기다리면 10분 방어전의 교전에 늦는다.
	return false


func _think_fleet(sim: BattleSim, fleet: FleetState, side: int, foes: Array[Dictionary],
		view: Dictionary, level: Dictionary, allies: Array[Vector2]) -> void:
	if sim.st.tick < fleet.wait:
		return
	super._think_fleet(sim, fleet, side, foes, view, level, allies)
	if side != 1 or fleet.dead or sim.morale.fleeing(fleet):
		return
	if fleet.id == operation.planet_fleet_id:
		_drive_to(sim, fleet, operation.planet_goal)
		return
	var secondary := operation.secondary_raid_goal(fleet.id)
	if secondary.is_finite():
		_drive_to(sim, fleet, secondary)
		return
	var assault := operation.is_assault_fleet(fleet)
	var point := operation.siege_goal(fleet) if assault else operation.reserve_goal(fleet)
	if _can_keep_local_maneuver(fleet, foes, point, assault):
		return
	_drive_to(sim, fleet, point)


func _drive_to(sim: BattleSim, fleet: FleetState, point: Vector2) -> void:
	if fleet.pos.distance_to(point) > 4.0:
		if not fleet.has_move or not fleet.move_to.is_equal_approx(point):
			_do(sim, fleet, "ai_move", -1, point)
	elif fleet.has_move:
		_do(sim, fleet, "ai_move", -1, fleet.pos)


func _can_keep_local_maneuver(fleet: FleetState, foes: Array[Dictionary],
		point: Vector2, assault: bool) -> bool:
	if not fleet.has_move:
		return false
	if assault and CombatHex.distance(fleet.move_to, operation.fortress) > OperationRules.SIEGE_CELLS:
		return false
	if not assault and (fleet.move_to.y > operation.fortress.y - 4.0 * CombatHex.CELL_DISTANCE \
			or CombatHex.distance(fleet.move_to, point) > 2):
		return false
	for contact in foes:
		if contact.state == "confirmed" and fleet.pos.distance_squared_to(contact.pos) <= LOCAL_CONTACT_RANGE * LOCAL_CONTACT_RANGE:
			var terrain: BattleTerrain = operation.sim.terrain
			return terrain == null or terrain.next_waypoint(fleet.pos, fleet.move_to).is_finite()
	return false
