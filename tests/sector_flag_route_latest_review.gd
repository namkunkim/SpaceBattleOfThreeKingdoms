extends SceneTree
func _initialize() -> void:
	run.call_deferred()
func run() -> void:
	change_scene_to_file("res://scenes/RedCliffsSectorBattle.tscn")
	for i in 8: await process_frame
	var battle = current_scene
	battle.set_sector_overview(false)
	battle.rig.advance(0.33)
	var sim = battle.sim
	var flag = sim.victory.flag_fleet(0)
	var exit: Vector2 = sim.morale.exit_point(0)
	var start := Vector2.INF
	for y in range(300, int(sim.rs.world.y) - 300, 80):
		for x in range(1100, int(sim.rs.world.x) - 300, 80):
			var p := Vector2(x, y)
			if sim.terrain.can_traverse(p, p) and not sim.terrain.can_traverse(p, exit) and sim.terrain.next_waypoint(p, exit).is_finite():
				start = p
				break
		if start.is_finite(): break
	if flag == null or not start.is_finite():
		print("FLAG_ROUTE_FAIL no suitable flag or obstacle fixture")
		quit(1)
		return
	for f in sim.st.fleets:
		if f.side == 0 and f.faction == flag.faction and f != flag: f.arrived = true
		for cat in f.next_fire: f.next_fire[cat] = 999990
	sim.st.ai_timer = 999999
	flag.pos = start
	flag.morale_bp = 2000
	flag.mstate = "retreat"
	flag.heading = 0.0
	var safe := true
	var steps := 0
	while not sim.st.over and steps < 1500:
		var before: Vector2 = flag.pos
		sim.step()
		safe = safe and sim.terrain.can_traverse(before, flag.pos)
		steps += 1
	var result: Dictionary = sim.st.result
	var ok: bool = not battle.rig.overview and safe and flag.arrived and flag.out == "" and sim.st.over and result.get("win", false) and result.get("limited", false) and result.get("reason", "") == "alliance_escaped"
	print("FLAG_ROUTE_RESULT ok=", ok, " start=", start, " exit=", exit, " direct_blocked=", not sim.terrain.can_traverse(start, exit), " pos=", flag.pos, " arrived=", flag.arrived, " out=", flag.out, " steps=", steps, " reason=", result.get("reason", ""), " safe=", safe)
	quit(0 if ok else 1)
