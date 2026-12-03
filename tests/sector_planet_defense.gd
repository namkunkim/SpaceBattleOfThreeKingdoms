extends SceneTree

const SectorMap := preload("res://view/sector/sector_map.gd")
const SectorSim := preload("res://scripts/sector/sector_battle_sim.gd")
const BattleLifetime := preload("res://scripts/legacy_battle_lifetime.gd")
const REAL_FIELD := Vector2(1700.0, 1150.0)

var _failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures += 1
		push_error("PLANET_DEFENSE_FAIL " + message)
	else:
		print("PLANET_DEFENSE_PASS ", message)


func _fixture() -> BattleSim:
	var profile := ScenarioProfile.load_profile("res://data/profiles/red_cliffs_rt.json")
	ScenarioProfile.enlarge_field(profile, REAL_FIELD)
	var sim := SectorSim.new(41, BattleRules.TICK_HZ, profile)
	sim.st.ai_timer = 1000000
	for index in sim.st.fleets.size():
		var fleet: FleetState = sim.st.fleets[index]
		fleet.pos = Vector2(120.0 + (index % 8) * 160.0, 70.0 + floorf(index / 8.0) * 100.0)
		fleet.has_move = false
		fleet.target_id = -1
		fleet.wait = 0
		fleet.control = "direct"
		for category in fleet.next_fire:
			fleet.next_fire[category] = 1000000
	sim.drain_events()
	return sim


func _shots(sim: BattleSim) -> Array[Dictionary]:
	return sim.drain_events().filter(func(event):
		return event.kind == "salvo" and event.value.has("origin"))


func _run() -> void:
	var sites := SectorMap.defended_planets()
	_check(sites.size() == 3 and sites.all(func(site): return site.satellites.size() == 6),
		"three protected planets with six launchers each")
	for site in sites:
		var expected := _test_site(site, false)
		var replayed := _test_site(site, false)
		var hex := _test_site(site, true)
		_check(expected == replayed, "%s repeats the same shots and state fingerprint" % site.system)
		_check(expected.shots == hex.shots, "%s defense cadence is independent of view mode" % site.system)
	_test_waiting_fleet(sites[0])
	_test_flagship_loss(sites[0])
	quit(0 if _failures == 0 else 1)


func _test_site(site: Dictionary, hex: bool) -> Dictionary:
	var sim: BattleSim = _fixture()
	sim.set_sector_hex_ranges(hex)
	var roster_size := sim.st.fleets.size()
	var center := SectorMap.to_battle(site.p, sim.rs.world)
	var target: FleetState = sim.st.alive(1 - int(site.side))[0]
	var friendly: FleetState = sim.st.alive(int(site.side))[0]
	var hull := target.hull
	var friendly_hull := friendly.hull
	target.pos = center + Vector2.RIGHT * (SectorMap.DEFENSE_RADIUS + 2.0)
	friendly.pos = center
	sim.step()
	_check(_shots(sim).is_empty() and target.hull == hull and friendly.hull == friendly_hull,
		"%s ignores allies and enemies outside the circle" % site.system)
	friendly.pos = Vector2(1400.0, 150.0)
	target.pos = center
	var records: Array[Dictionary] = []
	var interval := BattleRules.ticks(SectorSim.PLANET_DEFENSE_INTERVAL_S, sim.st.hz)
	for index in range(1 + interval * 6):
		sim.step()
		records.append_array(_shots(sim))
	var matches := records.size() == 7
	for index in records.size():
		var event := records[index]
		var launcher := index % 6
		var origin := SectorMap.to_battle(site.satellites[launcher], sim.rs.world)
		matches = matches and event.tick == 2 + interval * index and event.sq == -1 \
			and event.other == target.id and event.value.site == site.system \
			and event.value.side == site.side and event.value.satellite == launcher \
			and event.value.origin.is_equal_approx(origin)
	_check(matches, "%s fires once per cooldown and rotates through all six model positions" % site.system)
	_check(target.hull < hull and friendly.hull == friendly_hull and sim.st.fleets.size() == roster_size,
		"%s applies regular hull damage without adding a fleet" % site.system)
	var result := {"shots": records, "fingerprint": sim.fingerprint()}
	BattleLifetime.release(sim)
	return result


func _test_waiting_fleet(site: Dictionary) -> void:
	var sim: BattleSim = _fixture()
	var target: FleetState = sim.st.alive(1 - int(site.side))[0]
	target.pos = SectorMap.to_battle(site.p, sim.rs.world)
	target.wait = 3
	var hull := target.hull
	sim.step()
	sim.step()
	_check(_shots(sim).is_empty() and target.hull == hull, "reinforcements are protected until their entry tick")
	sim.step()
	_check(_shots(sim).size() == 1 and target.hull < hull, "reinforcements can be hit after their entry tick")
	BattleLifetime.release(sim)



func _test_flagship_loss(site: Dictionary) -> void:
	var sim: BattleSim = _fixture()
	var target := sim.st.flag(1 - int(site.side))
	target.pos = SectorMap.to_battle(site.p, sim.rs.world)
	target.hull = 80
	var count := target.ships
	var events: Array[Dictionary] = []
	for tick in range(sim.victory.period):
		sim.step()
		events.append_array(sim.drain_events())
	_check(target.dead and target.out == "sunk" and sim.st.killed >= count
		and events.any(func(event): return event.kind == "destroyed" and event.sq == target.id),
		"satellite kills use normal loss accounting and destruction events")
	_check(sim.st.over and sim.st.win and sim.st.end_reason == "cao_flagship_lost"
		and events.any(func(event): return event.kind == "battle_end"),
		"a flagship killed by a defense satellite triggers the normal result")
	BattleLifetime.release(sim)
