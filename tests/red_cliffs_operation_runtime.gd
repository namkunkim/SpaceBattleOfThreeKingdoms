extends SceneTree

const SectorSim := preload("res://scripts/sector/sector_battle_sim.gd")
const SectorMap := preload("res://view/sector/sector_map.gd")
const Lifetime := preload("res://scripts/legacy_battle_lifetime.gd")
const PROFILE := "res://data/profiles/red_cliffs_rt.json"

var _failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, description: String) -> void:
	if condition:
		print("RED_CLIFFS_OPERATION_PASS ", description)
	else:
		_failures += 1
		push_error("RED_CLIFFS_OPERATION_FAIL " + description)


func _fixture(deadline := 600) -> BattleSim:
	var profile := ScenarioProfile.load_profile(PROFILE)
	ScenarioProfile.enlarge_field(profile, Vector2(1700.0, 1150.0))
	profile["sector_operation"] = {"entry": "north", "deadline_s": deadline}
	var sim := SectorSim.new(104, BattleRules.TICK_HZ, profile)
	sim.st.ai_timer = 1000000
	var map := SectorMap.new()
	for i in sim.st.fleets.size():
		var fleet: FleetState = sim.st.fleets[i]
		var lane_x := -5000.0 + i * 115.0
		fleet.pos = SectorMap.to_battle(Vector2(lane_x, map.horizontal_axis(lane_x)), sim.rs.world)
		fleet.wait = 0
		for category in fleet.next_fire:
			fleet.next_fire[category] = 1000000
	map.free()
	sim.drain_events()
	return sim


func _advance(sim: BattleSim, seconds: float) -> void:
	for tick in BattleRules.ticks(seconds, sim.st.hz):
		if not sim.st.over:
			sim.step()


func _allies(sim: BattleSim, wu: bool) -> Array[FleetState]:
	return sim.st.alive(0).filter(func(fleet): return (fleet.faction == "sun_quan") == wu)


func _place(fleet: FleetState, point: Vector2) -> void:
	fleet.pos = point
	fleet.has_move = false
	fleet.target_id = -1


func _choice(sim: BattleSim, mode: String) -> void:
	sim.issue(BattleSim.command(0, [], "sector_wu_choice", -1, Vector2.ZERO, {"mode": mode}))


func _test_wu(mode: String) -> void:
	var sim := _fixture()
	var wu := _allies(sim, true)
	var players := _allies(sim, false)
	_check(wu.size() == 3 and wu.all(func(f): return f.control == "delegate")
		and players.size() == 3 and players.all(func(f): return f.control == "direct"),
		"existing three Wu and three player squadrons start in their correct authority modes")
	var command := BattleSim.command(0, [players[0].id, wu[0].id], "move", -1, players[0].pos + Vector2.RIGHT * 60.0)
	sim.issue(command)
	_check(not players[0].has_move and wu[0].control == "delegate", "a mixed denied order cannot change either fleet")
	_choice(sim, "direct")
	_check(sim.operation_snapshot().wu_choice == "unavailable", "Wu choice cannot be made before actual contact")
	var fortress: Vector2 = sim.operation_snapshot().fortress
	_place(players[2], fortress)
	_place(wu[1], fortress + Vector2.RIGHT * 36.0)
	sim.step()
	_check(sim.operation_snapshot().wu_choice == "pending" and not sim.operation_can_control(wu[0].id),
		"meeting the fortress garrison opens the choice without allowing orders yet")
	sim.queue(command)
	sim.step()
	_check(wu[0].control == "delegate", "queued commands also respect the pending authority gate")
	_choice(sim, mode)
	var selected: bool = sim.operation_snapshot().wu_choice == mode
	var all_match := wu.all(func(f):
		var expected := "direct" if mode == "direct" else "delegate"
		return f.control == expected and sim.operation_can_control(f.id) == (mode == "direct"))
	_check(selected and all_match, "one choice applies to all three original Wu fleets: " + mode)
	_choice(sim, "ai" if mode == "direct" else "direct")
	_check(sim.operation_snapshot().wu_choice == mode, "a second choice cannot change the operation decision")
	Lifetime.release(sim)


func _test_wu_support_ai() -> void:
	var sim := _fixture()
	var fire_host: FleetState = sim.chain.host()
	var enemy: FleetState = sim.st.alive(1)[0]
	var fortress: Vector2 = sim.operation_snapshot().fortress
	_place(fire_host, fortress + Vector2.DOWN * 48.0)
	_place(enemy, fortress + Vector2.UP * 20.0)
	var foes: Array[Dictionary] = [
		{"id": enemy.id, "pos": enemy.pos, "state": "confirmed", "dense": true, "band": 3},
	]
	var allies: Array[Vector2] = [fire_host.pos, fortress]
	var cfg: Dictionary = sim.cai.A
	var original_ai := CommanderAi.new(cfg)
	original_ai._think_fleet(sim, fire_host, 0, foes, {}, cfg.delegate_level, allies)
	_check(fire_host.has_move and fire_host.move_to.y > fire_host.pos.y,
		"ordinary delegated fire host still backs off before its wind window")
	_place(fire_host, fire_host.pos)
	sim.cai._think_fleet(sim, fire_host, 0, foes, {}, cfg.delegate_level, allies)
	_check(fire_host.has_move and fire_host.move_to.y < fire_host.pos.y,
		"defense fire host reinforces Wu's front before the wind window")
	_check(sim.chain.host() == fire_host and sim.chain.charges > 0,
		"the defense preserves the fire host and its manual chain charges")
	Lifetime.release(sim)


func _test_siege() -> void:
	var sim := _fixture()
	var fortress: Vector2 = sim.operation_snapshot().fortress
	var enemy := sim.st.alive(1)[0]
	var defender := _allies(sim, false)[2]
	_place(enemy, fortress - Vector2.DOWN * 30.0)
	_advance(sim, 5.1)
	_check(sim.operation_snapshot().fortress_hp == 950, "one nearby invader damages the fortress once per five seconds")
	var shots := sim.drain_events().filter(func(e):
		return e.kind == "salvo" and e.value.get("site") == "Fortress")
	_check(shots.size() == 1 and shots[0].other == enemy.id and shots[0].value.dmg == 250,
		"the fortress responds through the ordinary combat flow with a 250 base damage salvo")
	_capture_fortress(sim)
	_advance(sim, 5.0)
	_check(not sim.st.over and sim.operation_snapshot().occupation_s >= 4.9, "zero fortress hull starts occupation without ending the mission")
	var progress: float = sim.operation_snapshot().occupation_s
	_place(defender, fortress)
	var wu := _allies(sim, true)
	_place(wu[0], fortress + Vector2.RIGHT * 12.0)
	_place(wu[1], fortress + Vector2.LEFT * 12.0)
	wu[1].wait = sim.st.tick + 1000
	_place(wu[2], fortress + Vector2.DOWN * 12.0)
	wu[2].retreat_order = true
	_advance(sim, 6.0)
	_check(sim.operation_snapshot().occupation_contested and sim.operation_snapshot().occupation_s == progress,
		"a deployed defender pauses the occupation clock")
	_check(sim.operation_snapshot().allied_in_zone == 2,
		"fortress participation includes active allies and excludes delayed or withdrawing fleets")
	_place(wu[0], Vector2(730.0, 590.0))
	_place(enemy, Vector2(1080.0, 575.0))
	_advance(sim, 0.2)
	_check(sim.operation_snapshot().occupation_s == 0.0, "when all invaders leave the fortress, occupation resets")
	_place(defender, Vector2(660.0, 575.0))
	_place(enemy, fortress - Vector2.DOWN * 30.0)
	_advance(sim, 20.1)
	_check(sim.st.over and not sim.st.win and sim.st.end_reason == "red_cliffs_fortress_captured",
		"holding the undefended fortress for twenty seconds is a Cao victory")
	Lifetime.release(sim)


func _capture_fortress(sim: BattleSim) -> void:
	var fortress: Dictionary = sim.operation.capture.site_snapshot("Fortress")
	sim.operation.capture.apply_damage("Fortress", 1, fortress.life, sim.st.tick)


func _test_fortress_screening() -> void:
	var sim := _fixture()
	var fortress: Vector2 = sim.operation_snapshot().fortress
	var enemy := sim.st.alive(1)[0]
	var defender := _allies(sim, false)[2]
	_place(enemy, fortress + Vector2.UP * 30.0)
	_place(defender, fortress + Vector2.DOWN * 24.0)
	_advance(sim, 5.1)
	var covered_hits := sim.drain_events().filter(func(e): return e.kind == "sector_fortress_hit")
	_check(sim.operation_snapshot().fortress_screened and sim.operation_snapshot().fortress_hp == 987
		and covered_hits.size() == 1 and covered_hits[0].value.blocked_damage == 37 and covered_hits[0].value.damage == 13,
		"a defender blocks 75 percent of a siege pulse, rounding damage up from 12.5")
	defender.retreat_order = true
	_advance(sim, 5.0)
	_check(not sim.operation_snapshot().fortress_screened and sim.operation_snapshot().fortress_hp == 937,
		"a withdrawing fleet no longer screens against the full siege pulse")
	_check(sim.operation_snapshot().allied_in_zone == 0,
		"the HUD participation count and actual fortress screening share the withdrawal filter")
	Lifetime.release(sim)


func _enemy_salvo(sim: BattleSim, enemy: FleetState, defender: FleetState) -> Array:
	var previous := defender.hull
	sim.salvo._resolve({"src": enemy, "tgt": defender, "cat": "line_fire",
		"hit": true, "dmg": 100.0, "acc": BattleRules.BP, "band": "engagement",
		"wband": "engagement", "sector": "front", "n": 1, "eid": sim.st.new_event_id()})
	var shots := sim.drain_events().filter(func(e): return e.kind == "salvo")
	return [previous - defender.hull, shots[0].value.dmg]


func _test_fortress_escort_protection() -> void:
	var sim := _fixture()
	var fortress: Vector2 = sim.operation_snapshot().fortress
	var enemy := sim.st.alive(1)[0]
	var defender := _allies(sim, false)[2]
	_place(defender, fortress + Vector2.DOWN * 12.0)
	_check(_enemy_salvo(sim, enemy, defender) == [70, 70],
		"intact fortress cuts covered enemy salvo damage by 30 percent in hull and event")
	_place(defender, Vector2(1090.0, 590.0))
	_check(_enemy_salvo(sim, enemy, defender) == [100, 100],
		"fleets beyond the fortress zone take full enemy salvo damage")
	_place(defender, fortress + Vector2.DOWN * 12.0)
	sim.operation.fortress_hp = 0
	_check(_enemy_salvo(sim, enemy, defender) == [100, 100],
		"disabling the fortress removes allied salvo protection immediately")
	Lifetime.release(sim)


func _test_assault_rotation() -> void:
	var sim := _fixture()
	var fortress: Vector2 = sim.operation_snapshot().fortress
	var enemies := sim.st.alive(1)
	var waiting: FleetState = enemies.back()
	waiting.wait = BattleRules.ticks(360.0, sim.st.hz)
	for enemy in enemies:
		_place(enemy, fortress + Vector2.UP * 22.0)
	sim.operation.refresh_assault_line()
	var frontline := enemies.filter(func(enemy): return sim.operation.is_assault_fleet(enemy))
	var reserve := enemies.filter(func(enemy): return not sim.operation.is_assault_fleet(enemy) and enemy != waiting)
	_check(frontline.size() == 4 and not sim.operation.is_assault_fleet(waiting),
		"only four released Wei fleets get siege slots even when all fleets crowd the fortress")
	var staging_valid := true
	for fleet in reserve:
		var point: Vector2 = sim.operation.reserve_goal(fleet)
		staging_valid = staging_valid and point.y < fortress.y - 115.0 \
			and sim.terrain.can_traverse(point, point) \
			and sim.terrain.next_waypoint(point, fortress).is_finite()
	_check(staging_valid, "all reserve points occupy navigable positions north of the fortress")
	_advance(sim, 5.1)
	var hits := sim.drain_events().filter(func(event): return event.kind == "sector_fortress_hit")
	_check(hits.size() == 1 and hits[0].value.attackers == 4 and hits[0].value.damage == 200,
		"reserve hulls in the siege ring cannot compound the four assault fleets' siege damage")
	for fleet in frontline + reserve:
		_place(fleet, Vector2(1080.0, 575.0))
	var next_fleet: FleetState = reserve[0]
	_place(next_fleet, fortress)
	_capture_fortress(sim)
	_advance(sim, 0.2)
	_check(not sim.operation_snapshot().occupation_active,
		"a reserve does not claim the fortress while all four assault slots are occupied")
	var withdrawn: FleetState = frontline[0]
	withdrawn.retreat_order = true
	sim.step()
	_check(not sim.operation.is_assault_fleet(withdrawn) and sim.operation.is_assault_fleet(next_fleet)
		and sim.operation_snapshot().occupation_active,
		"retreating assault fleet hands its slot to the closest ready reserve")
	Lifetime.release(sim)


func _test_settlement() -> void:
	var by_time := _fixture(2)
	_advance(by_time, 2.1)
	_check(by_time.st.over and by_time.st.win and by_time.st.end_reason == "red_cliffs_held_to_deadline",
		"the battle clock settles successfully for defenders if the fortress remains unoccupied")
	Lifetime.release(by_time)
	var fugitives := _fixture()
	for player in _allies(fugitives, false):
		fugitives.remove_fleet(player, "escaped")
	fugitives.step()
	_check(fugitives.st.over and not fugitives.st.win and fugitives.st.alive(0).size() == 3,
		"loss of the three player fleets ends the mission even with Wu intact")
	Lifetime.release(fugitives)
	var routing := _fixture()
	var reserve: FleetState = routing.st.alive(1).back()
	reserve.wait = BattleRules.ticks(360.0, routing.st.hz)
	for enemy in routing.st.alive(1):
		if enemy != reserve:
			routing.remove_fleet(enemy, "escaped")
	routing.step()
	_check(not routing.st.over, "undeployed Wei reserves prevent a premature rout victory")
	reserve.wait = 0
	routing.remove_fleet(reserve, "escaped")
	routing.step()
	_check(routing.st.over and routing.st.win and routing.st.end_reason == "red_cliffs_invasion_defeated",
		"all original Wei forces leaving after deployment is a defender victory")
	Lifetime.release(routing)


func _test_supply() -> void:
	var sim := _fixture()
	var fleet := _allies(sim, false)[0]
	sim.operation.set_facility_control("fortress_repair", false)
	_place(fleet, sim.operation_snapshot().relay)
	var type: String = fleet.stages.keys()[0]
	fleet.stages[type][0] -= 1
	fleet.stages[type][2] += 1
	fleet.hull = floori(fleet.max_hull * 0.35)
	var old_ships := fleet.ships
	_advance(sim, 10.1)
	_check(fleet.healed_mod == 1 and sim.operation_snapshot().supply == 0 and old_ships == fleet.ships \
		and fleet.hull <= floori(fleet.max_hull * 0.40),
		"relay spends one stock to repair a surviving ship up to the 40% hull limit")
	var repair_events := sim.drain_events().filter(func(e): return e.kind == "sector_relay_repair")
	_check(repair_events.size() == 1 and repair_events[0].sq == fleet.id and repair_events[0].value.supply == 0,
		"relay repair event identifies the repaired ally and current supply")
	_advance(sim, 80.0)
	_check(sim.operation_snapshot().supply == 3, "inhabited system supply production caps at three")
	Lifetime.release(sim)


func _test_arrivals_and_exits() -> void:
	var sim := _fixture()
	var reserve := sim.st.alive(1)[0]
	var defender := _allies(sim, false)[0]
	var fortress: Vector2 = sim.operation_snapshot().fortress
	_place(reserve, fortress + Vector2.RIGHT * 8.0)
	_place(defender, fortress)
	reserve.wait = 4
	_check(not sim.detect.in_view(defender, reserve) and not sim.detect.in_view(reserve, defender)
		and sim.salvo._pick_target(reserve, "line_fire").tgt == null,
		"undeployed reserves neither reveal contacts nor fire through the original combat engine")
	sim.st.tick = reserve.wait
	_check(sim.detect.in_view(defender, reserve), "the same reserves become detectable at their original arrival tick")
	var north := sim.morale.exit_point(1)
	var west := sim.morale.exit_point(0)
	_check(north.y < 60.0 and west.x < 60.0
		and sim.terrain.can_traverse(north, north) and sim.terrain.can_traverse(west, west),
		"north invasion and west defense retreats end in navigable lanes")
	Lifetime.release(sim)


func _test_deadline_boundary() -> void:
	var sim := _fixture(1)
	_capture_fortress(sim)
	var fortress: Vector2 = sim.operation_snapshot().fortress
	_place(sim.st.alive(1)[0], fortress + Vector2.UP * 10.0)
	_advance(sim, 1.1)
	_check(sim.st.over and sim.st.win and sim.operation_snapshot().occupation_s < 20.0,
		"a destroyed fortress without completed occupation still wins at the defense deadline")
	Lifetime.release(sim)




func _run() -> void:
	_test_wu("ai")
	_test_wu("direct")
	_test_wu_support_ai()
	_test_siege()
	_test_fortress_screening()
	_test_fortress_escort_protection()
	_test_assault_rotation()
	_test_settlement()
	_test_supply()
	_test_arrivals_and_exits()
	_test_deadline_boundary()
	quit(0 if _failures == 0 else 1)
