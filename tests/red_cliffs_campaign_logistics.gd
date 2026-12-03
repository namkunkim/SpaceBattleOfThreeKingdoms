extends SceneTree

const SectorSim := preload("res://scripts/sector/sector_battle_sim.gd")
const Geometry := preload("res://scripts/sector/sector_campaign_geometry.gd")
const Lifetime := preload("res://scripts/legacy_battle_lifetime.gd")

var _failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_contract()
	_test_provisions()
	_test_siege_recovery()
	_test_service_checkpoint()
	_test_stationary_and_single_stock()
	_test_campaign_ai_due()
	_test_shot_commit()
	quit(0 if _failures == 0 else 1)


func _check(value: bool, label: String) -> void:
	print("CAMPAIGN_LOGISTICS_", "PASS " if value else "FAIL ", label)
	if not value:
		_failures += 1


func _fixture(enabled := true) -> BattleSim:
	var profile := ScenarioProfile.load_profile("res://data/profiles/red_cliffs_rt.json")
	ScenarioProfile.enlarge_field(profile, Vector2(1700.0, 1150.0))
	if enabled:
		profile.sector_operation = {"logistics_only": true}
	var sim := SectorSim.new(208, BattleRules.TICK_HZ, profile)
	sim.st.ai_timer = 1000000
	return sim


func _test_contract() -> void:
	var sim := _fixture()
	var standard := _fixture(false)
	var snapshot: Dictionary = sim.operation_snapshot()
	_check(sim.campaign_logistics != null and sim.operation == null and snapshot.logistics_only,
		"campaign uses dedicated logistics and no defense operation")
	_check(sim.victory.get_script() == standard.victory.get_script() and sim.victory.V == standard.victory.V
		and sim.st.fleets.size() == standard.st.fleets.size(), "legacy campaign objectives and roster stay in force")
	_check(sim.st.fleets.map(func(fleet): return fleet.pos) == standard.st.fleets.map(func(fleet): return fleet.pos),
		"campaign spawn positions and berth allocation match the existing map")
	_check(snapshot.sites.keys().size() == 6 and snapshot.sites.values().all(func(site):
		return site.owner == 0 and site.life == site.life_max), "six sites start allied and fully active")
	_check(snapshot.sites.Fortress.support_range == 96.0 and snapshot.sites.RelayCity.support_range == 72.0
		and snapshot.sites.RelayOutpost.support_range == 48.0,
		"connected support bounds are explicit continuous distances")
	_check(not sim.hex_combat and not standard.hex_combat and standard.operation_snapshot().is_empty(),
		"distance economics do not change continuous movement or non-opted-in simulations")
	Lifetime.release(sim)
	Lifetime.release(standard)


func _test_provisions() -> void:
	var sim := _fixture()
	var fleet: FleetState = sim.st.alive(0)[0]
	var row: Dictionary = sim.provisions.ledger(fleet)
	var count := sim.salvo.present_ships(fleet)
	var start := fleet.pos
	var stock: int = row.current
	fleet.pos = start + Vector2(13.0, 0.0)
	sim.provisions.movement_committed(fleet, start, true)
	_check(row.current == stock and is_equal_approx(row.travel_remainder, 13.0), "sub-threshold continuous travel accumulates without snapping")
	var middle := fleet.pos
	fleet.pos += Vector2(0.0, 11.0)
	sim.provisions.movement_committed(fleet, middle, true)
	_check(row.current == stock - count and is_zero_approx(row.travel_remainder),
		"actual curved travel of 24 units consumes one per surviving ship")
	row.current = 0
	_check(sim.provisions.movement_speed(fleet, 80.0) == 40.0, "empty stock halves the ordinary movement speed")
	_check(Geometry.within(Vector2(71.999, 0.0), Vector2.ZERO, 72.0, null)
		and not Geometry.within(Vector2(72.001, 0.0), Vector2.ZERO, 72.0, null), "distance boundary is continuous on both sides")
	Lifetime.release(sim)


func _test_siege_recovery() -> void:
	var sim := _fixture()
	var logistics = sim.campaign_logistics
	var capture = logistics.capture
	var first := 1000
	for id: String in ["Fortress", "RelayCity", "RelayOutpost", "SYS 02", "SYS 03", "SYS 05"]:
		var site: Dictionary = sim.operation_snapshot().sites[id]
		capture.queue_hit(id, 1, site.life_max, first, sim.st.new_event_id(), 10)
		logistics.check()
		_check(sim.operation_snapshot().sites[id].owner == 0, "a scheduled impact is not applied early: " + id)
	sim.st.tick = first
	sim.st.clock_ms = 100000
	logistics.check()
	_check(sim.operation_snapshot().sites.values().all(func(site): return site.owner == 1 and site.life == 0 and site.supply > 0),
		"actual hits transfer all six sites and preserve stock at zero LIFE")
	sim.st.tick += 300
	sim.st.clock_ms = 130000
	logistics.check()
	var client: FleetState = sim.st.alive(0)[0]
	client.pos = logistics.relay
	_check(sim.operation_site_attack_reason("RelayCity", [client.id]).is_empty(),
		"directed continuous position creates a real recapture order")
	sim.issue(BattleSim.command(0, [client.id], "sector_site_attack", -1, client.pos, {"site": "RelayCity"}))
	_check(capture.target_for(client.id) == "RelayCity", "valid product command retains the selected enemy site")
	sim.st.tick += 50
	sim.st.clock_ms += 5000
	logistics.check()
	_check(logistics.site_owner("RelayCity") == 0, "a normal paid siege pulse retakes the recovered city")
	Lifetime.release(sim)


func _test_service_checkpoint() -> void:
	var sim := _fixture()
	var logistics = sim.campaign_logistics
	logistics.fortress_supply = 0
	logistics.outpost_supply = 0
	var client: FleetState = sim.st.alive(0)[0]
	client.pos = logistics.relay
	client.has_move = false
	client.moving = false
	var stock: Dictionary = sim.provisions.ledger(client)
	stock.current = int(stock.max) / 2
	stock.stationary_since_ms = 9900
	stock.travel_remainder = 12.5
	sim.st.clock_ms = 19900
	sim.st.tick = 199
	sim._waiting_for_berth[client.id] = 177
	logistics._last_check_ms = 19900
	logistics._relay_pulse_ms = 20000
	var original: Dictionary = sim.operation_checkpoint()
	var restored := SectorSim.restore_operation_checkpoint(bytes_to_var(var_to_bytes(original)))
	_check(restored.ok, "continuous campaign checkpoint restores the complete state")
	if restored.ok:
		var copy: BattleSim = restored.sim
		_check(copy._waiting_for_berth[client.id] == 177 and copy.provisions.snapshot()[client.id].travel_remainder == 12.5,
			"berth queue and carried travel fraction survive the checkpoint")
		sim.drain_events()
		sim.step()
		copy.step()
		var events := sim.drain_events()
		var recovered := copy.drain_events()
		var service := recovered.filter(func(event): return event.kind == "sector_site_service")
		_check(service.size() == 1 and service[0].sq == client.id and events == recovered
			and sim.fingerprint() == copy.fingerprint(), "completed service replays identically after restore")
		Lifetime.release(copy)
	Lifetime.release(sim)


func _test_shot_commit() -> void:
	for budget: Vector2i in [Vector2i(4, 0), Vector2i(3, 1), Vector2i(4, 1)]:
		var sim := _fixture()
		var shooter: FleetState = sim.st.alive(0)[0]
		var target: FleetState = sim.st.alive(1)[0]
		target.wait = 0
		target.pos = shooter.pos + Vector2.RIGHT * 18.0
		shooter.heading = 0.0
		shooter.target_id = target.id
		shooter.stages = {"SHP-04": [2, 0, 0, 0, 0]}
		shooter.comp0 = {"SHP-04": 2}
		for category in shooter.next_fire:
			shooter.next_fire[category] = 100000
		shooter.next_fire.line_fire = 0
		shooter.ammo.line_fire = budget.y
		sim.salvo.refresh_range(shooter)
		sim.detect._eval(0)
		sim.drain_events()
		var row: Dictionary = sim.provisions.ledger(shooter)
		row.current = budget.x
		sim.salvo.step()
		var paid := budget == Vector2i(4, 1)
		var shots := sim.drain_events().filter(func(event):
			return event.kind == "salvo" and event.sq == shooter.id and event.value.cat == "line_fire")
		_check(shots.size() == (1 if paid else 0) and row.current == (0 if paid else budget.x)
			and shooter.ammo.line_fire == (0 if paid else budget.y), "continuous volley commits both budgets once: " + str(budget))
		Lifetime.release(sim)


func _test_stationary_and_single_stock() -> void:
	var sim := _fixture()
	var logistics = sim.campaign_logistics
	logistics.fortress_supply = 0
	logistics.outpost_supply = 0
	var clients: Array[FleetState] = sim.st.alive(0)
	var a := clients[0]
	var b := clients[1]
	for fleet in [a, b]:
		fleet.pos = logistics.relay
		fleet.has_move = false
		fleet.moving = false
		var row: Dictionary = sim.provisions.ledger(fleet)
		row.current = int(row.max) / 2
		row.stationary_since_ms = 9900
		for category in fleet.ammo:
			fleet.ammo[category] = sim.supply.ammo_cap(fleet, category)
	var type: String = a.stages.keys()[0]
	a.stages[type][0] -= 1
	a.stages[type][2] += 1
	a.hull = a.max_hull * 40 / 100 - 1
	var category := ""
	for candidate: String in a.ammo:
		if int(a.ammo[candidate]) > 0 and int(sim.salvo.C.weapons[candidate].shot.ammo) > 0:
			category = candidate
			break
	if category.is_empty():
		_check(false, "service test fleet has ordinary ammunition")
		Lifetime.release(sim)
		return
	a.ammo[category] = 0
	sim.st.tick = 100
	sim.st.clock_ms = 10000
	logistics.check()
	var early := sim.drain_events().filter(func(event): return event.kind == "sector_site_service")
	_check(early.is_empty() and logistics.supply_units == 1,
		"the 10-second pulse cannot bill a fleet that stopped at 9.9 seconds")
	sim.st.tick = 200
	sim.st.clock_ms = 20000
	logistics.check()
	var after := sim.drain_events().filter(func(event): return event.kind == "sector_site_service")
	_check(after.size() == 1 and after[0].sq == a.id and after[0].value.supply == 0
		and after[0].value.provisions > 0 and after[0].value.ammo > 0 and after[0].value.hull_restored == 1
		and b.healed_mod == 0 and logistics.supply_units == 0,
		"the next pulse applies LIFE, provisions, and ammunition in one ranked transaction for one stock")
	Lifetime.release(sim)


func _test_campaign_ai_due() -> void:
	var sim := _fixture()
	var logistics = sim.campaign_logistics
	var fleet: FleetState = sim.st.alive(1)[0]
	fleet.wait = 0
	fleet.pos = logistics.relay
	fleet.has_move = false
	fleet.moving = false
	logistics.capture._sites.RelayCity.owner = 1
	var row: Dictionary = sim.provisions.ledger(fleet)
	row.current = 0
	row.stationary_since_ms = 90000
	sim.st.tick = 999
	sim.st.clock_ms = 99900
	logistics._last_check_ms = 99800
	logistics._attack_pulse_ms = 105000
	logistics._relay_pulse_ms = 100000
	_check(sim.cai._guide_resupply(sim, fleet), "ordinary campaign AI selects a connected owned depot")
	logistics.check()
	var image: Dictionary = sim.operation_checkpoint()
	var restored := SectorSim.restore_operation_checkpoint(image)
	_check(restored.ok and restored.sim.cai._resupply[fleet.id].due_ms == 100000,
		"99.9-second campaign checkpoint retains the 100-second scheduled AI payment")
	if restored.ok:
		Lifetime.release(restored.sim)
	logistics.capture._sites.Fortress.owner = 1
	logistics.capture.queue_hit("RelayCity", 0, 250, 999, sim.st.new_event_id(), 1)
	logistics.check()
	_check(sim.cai._resupply[fleet.id].site == "Fortress" and sim.cai._resupply[fleet.id].alternative,
		"campaign AI reroutes in the battle tick before payment when control changes")
	Lifetime.release(sim)
