extends SceneTree

const Defense := preload("res://scripts/red_cliffs_defense_battle.gd")
const SectorMap := preload("res://view/sector/sector_map.gd")
const CombatHex := preload("res://scripts/sector/sector_combat_hex.gd")
const Lifetime := preload("res://scripts/legacy_battle_lifetime.gd")
const SITES := ["SYS 02", "SYS 03", "SYS 05"]

var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var mode := args[0] if not args.is_empty() else "rules"
	var seeds := _find_seeds()
	_check(seeds.size() == SITES.size(), "all three inhabited planets appear across stable battle seeds")
	if mode == "rules" and seeds.has("SYS 05"):
		_test_occupation(seeds["SYS 05"])
	elif seeds.has(mode):
		_test_navigation(seeds[mode], mode)
	else:
		_check(false, "requested test site or mode is available")
	quit(0 if failures == 0 else 1)


func _check(passed: bool, message: String) -> void:
	print("RED_CLIFFS_PLANET_%s %s" % ["PASS" if passed else "FAIL", message])
	if not passed:
		failures += 1


func _new_sim(id: int) -> BattleSim:
	var scene := Defense.new()
	var profile := Organization.load_auto(scene.profile_def, "상급")
	ScenarioProfile.enlarge_field(profile, Vector2(1700.0, 1150.0))
	ScenarioProfile.tune_for_play(profile, 7.5, 15.0)
	var sim: BattleSim = scene._new_battle_sim(id, profile)
	scene.free()
	return sim


func _find_seeds() -> Dictionary:
	var seeds := {}
	for seed_id in range(1, 32):
		var sim := _new_sim(seed_id)
		var planet: Dictionary = sim.operation_snapshot().planet
		if not planet.is_empty() and not seeds.has(planet.site):
			seeds[planet.site] = seed_id
		Lifetime.release(sim)
		if seeds.size() == SITES.size():
			break
	print("RED_CLIFFS_PLANET_SEEDS ", seeds)
	return seeds


func _test_occupation(seed_id: int) -> void:
	var sim := _new_sim(seed_id)
	var duplicate := _new_sim(seed_id)
	var planet: Dictionary = sim.operation_snapshot().planet
	_check(planet == duplicate.operation_snapshot().planet and sim.fingerprint() == duplicate.fingerprint(),
		"same seed selects and fingerprints the same eligible planet")
	Lifetime.release(duplicate)
	_check(planet.required_s == 30.0 and planet.mobilize_s == 180.0 and planet.radius == 3,
		"product data provides the capture and mobilisation values")
	_quiet_weapons(sim)
	sim.st.ai_timer = 1_000_000
	sim.operation.planet_mobilize_ms = 0
	var map := SectorMap.new()
	var stay_clear := -4200.0 if String(planet.site) == "SYS 05" else 4200.0
	var outside := SectorMap.to_battle(Vector2(stay_clear, map.horizontal_axis(stay_clear)), sim.rs.world)
	for fleet: FleetState in sim.st.fleets:
		fleet.wait = 0
		if fleet.side == 0:
			var staging_x := stay_clear + 110.0 * fleet.id
			fleet.pos = SectorMap.to_battle(Vector2(staging_x, map.horizontal_axis(staging_x)), sim.rs.world)
			fleet.control = "direct"
			fleet.target_id = -1
			fleet.has_move = false
	map.free()
	sim.operation.refresh_assault_line()
	var first_wing: FleetState = sim.st.by_id(sim.operation.planet_fleet_id)
	_check(first_wing != null and not sim.operation.is_assault_fleet(first_wing),
		"the detached wing does not take a fortress assault slot")
	if first_wing == null:
		Lifetime.release(sim)
		return
	var defender: FleetState = sim.st.alive(0)[0]
	var point: Vector2 = planet.point
	var start_fingerprint := sim.fingerprint()
	var orbit_hold: Vector2 = sim.operation.planet_goal
	_check(CombatHex.distance(orbit_hold, point) == planet.radius
		and orbit_hold.distance_to(point) > SectorMap.DEFENSE_RADIUS,
		"wing can hold the orbit without sitting inside allied satellite range")
	first_wing.pos = orbit_hold
	_advance(sim, 14.9)
	var damaged: Dictionary = sim.operation_snapshot().planet
	_check(damaged.owner == 0 and damaged.life > 0 and damaged.progress_s == 0.0,
		"orbit control starts only after the defending satellite network reaches zero LIFE")
	_advance(sim, 11.0)
	var progress: float = sim.operation_snapshot().planet.progress_s
	_check(progress >= 10.5 and progress < 11.1 and not sim.st.over \
		and sim.operation_snapshot().planet.owner == 1 and sim.operation_snapshot().planet.life == 0
		and sim.fingerprint() != start_fingerprint, "exclusive orbital control advances and fingerprints occupation")
	defender.pos = point
	_advance(sim, 3.0)
	_check(sim.operation_snapshot().planet.contested and sim.operation_snapshot().planet.progress_s <= progress + 0.1,
		"a reachable active ally contests and pauses orbit progress")
	first_wing.pos = outside
	_advance(sim, 2.0)
	_check(sim.operation_snapshot().planet.progress_s == 0.0 and not sim.operation_snapshot().planet.active,
		"the clock resets when the last eligible Wei fleet leaves")
	defender.pos = outside
	first_wing.pos = orbit_hold
	first_wing.retreat_order = true
	_advance(sim, 2.0)
	var replacement: FleetState = sim.st.by_id(sim.operation.planet_fleet_id)
	_check(sim.operation_snapshot().planet.progress_s == 0.0 and replacement != null
		and replacement != first_wing and not sim.operation.is_assault_fleet(replacement),
		"a retreating wing is ineligible while an unassigned reserve replaces it")
	if replacement != null:
		replacement.pos = orbit_hold
		_advance(sim, 30.2)
		print("RED_CLIFFS_PLANET_RULE_RESULT ", sim.st.end_reason, " ", sim.operation_snapshot().planet,
			" wing=", replacement.id, " position=", replacement.pos, " morale=", replacement.morale_bp)
		_check(sim.st.over and not sim.st.win and sim.st.end_reason == "red_cliffs_planet_captured"
			and sim.st.result.operation.planet.site == planet.site and sim.st.result.operation.planet.progress_s == 30.0,
			"orbit occupation wins through the ordinary battle settlement with the selected site")
	Lifetime.release(sim)


func _test_navigation(seed_id: int, site: String) -> void:
	var sim := _new_sim(seed_id)
	var planet: Dictionary = sim.operation_snapshot().planet
	var point: Vector2 = planet.point
	_quiet_weapons(sim)
	# Set unrelated fleets aside and station a garrison to contest fortress occupation.
	var map := SectorMap.new()
	var clear_arm := 4200.0 if site == "SYS 02" else -4200.0
	for ally: FleetState in sim.st.alive(0):
		ally.control = "direct"
		var staging_x := clear_arm + 110.0 * ally.id
		ally.pos = SectorMap.to_battle(Vector2(staging_x, map.horizontal_axis(staging_x)), sim.rs.world)
		_check(sim.terrain.can_traverse(ally.pos, ally.pos), "route fixture defender starts off the attack path")
	map.free()
	var garrison: FleetState = sim.st.alive(0)[2]
	garrison.pos = sim.operation_snapshot().fortress
	var reached := false
	var announced := 0
	var assault_before: Array = []
	var recorded_departure := ""
	var next_route_sample := 200_000
	while not sim.st.over and sim.st.clock_ms < 590_000:
		if sim.st.clock_ms < 180_000:
			assault_before = sim.operation._assault_ids.duplicate()
		sim.step()
		for event in sim.drain_events():
			if event.kind == "sector_planet_raid":
				announced += 1
				recorded_departure = str(sim.st.clock_s())
				var retained := true
				for id in assault_before:
					var former: FleetState = sim.st.by_id(id)
					if not former.dead and not sim.morale.fleeing(former) and not sim.operation._assault_ids.has(id):
						retained = false
				_check(retained, "the launched wing retains existing fortress assault orders")
		var wing: FleetState = sim.st.by_id(sim.operation.planet_fleet_id)
		if wing != null and sim.st.clock_ms >= next_route_sample:
			next_route_sample += 40_000
			print("RED_CLIFFS_PLANET_POS ", sim.st.clock_s(), " id=", wing.id, " at=", wing.pos,
				" order=", wing.move_to, " goal=", sim.operation.planet_goal, " state=", wing.mstate)
		if wing != null and CombatHex.distance(wing.pos, point) <= int(planet.radius) \
				and sim.terrain.can_traverse(wing.pos, point):
			reached = true
		if sim.operation_snapshot().wu_choice == "pending":
			sim.issue(BattleSim.command(0, [], "sector_wu_choice", -1, Vector2.ZERO, {"mode": "ai"}))
	print("RED_CLIFFS_PLANET_ROUTE ", site, " seed=", seed_id, " reached=", reached,
		" launched=", recorded_departure, " settled=", sim.st.clock_s(), " ", sim.st.end_reason)
	_check(announced == 1 and reached and sim.st.end_reason == "red_cliffs_planet_captured",
		"normal AI launches, navigates and captures " + site)
	Lifetime.release(sim)


func _quiet_weapons(sim: BattleSim) -> void:
	for fleet: FleetState in sim.st.fleets:
		for category in fleet.next_fire:
			fleet.next_fire[category] = 1_000_000


func _advance(sim: BattleSim, seconds: float) -> void:
	for tick in BattleRules.ticks(seconds, sim.st.hz):
		if sim.st.over:
			return
		sim.step()
