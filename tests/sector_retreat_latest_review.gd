extends SceneTree
func _initialize() -> void:
	run.call_deferred()
func run() -> void:
	change_scene_to_file("res://scenes/RedCliffsSectorBattle.tscn")
	for i in 8: await process_frame
	var sim = current_scene.sim
	var retreating: Array = []
	for f in sim.st.fleets:
		if f.side == 0 and f.faction == "sun_quan" and not f.is_flag:
			retreating.append(f)
			f.morale_bp = 2000
			f.mstate = "retreat"
		else:
			f.dead = true
	var exit: Vector2 = sim.morale.exit_point(0)
	var clear = retreating.size() == 3 and sim.operation_snapshot().get("logistics_only", false) and sim.terrain.can_traverse(exit, exit)
	var steps = 0
	while retreating.any(func(f): return f.out == "") and steps < 1500:
		var previous = retreating.map(func(f): return f.pos)
		sim._fleet_phase(true)
		for i in retreating.size():
			var f = retreating[i]
			clear = clear and sim.terrain.can_traverse(previous[i], f.pos)
			if f.out == "": sim.morale._update_state(f)
		steps += 1
	print("MULTI_RETREAT count=", retreating.size(), " outcomes=", retreating.map(func(f): return [f.id, f.pos, f.out]), " steps=", steps, " clear=", clear)
	quit(0 if clear and retreating.all(func(f): return f.out == "escaped") else 1)
