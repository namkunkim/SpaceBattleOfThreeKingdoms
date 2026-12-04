extends SceneTree

func _initialize() -> void:
	run.call_deferred()

func emit_order(battle: Node, replica: BattleSim, cmd: Dictionary) -> bool:
	var original = battle.sim
	var before: int = original.command_log.size()
	battle.issue(cmd)
	if original.command_log.size() != before + 1: return false
	var recorded: Dictionary = original.command_log.back().duplicate(true)
	if int(recorded.tick) != original.st.tick: return false
	replica.issue(recorded)
	replica.drain_events()
	return true

func run() -> void:
	change_scene_to_file("res://scenes/RedCliffsSectorBattle.tscn")
	for i in 8: await process_frame
	var battle = current_scene
	battle.set_process(false)
	seed(683210)
	var first: Dictionary = battle._prepare_game({})
	seed(683210)
	var second: Dictionary = battle._prepare_game({})
	if not first.ok or not second.ok or first.seed != second.seed:
		print("FULL_REPLAY_FAIL preparation")
		quit(1)
		return
	battle._publish_game(first, {})
	battle._start()
	battle.placing = false
	var sim: BattleSim = battle.sim
	var replica: BattleSim = second.sim
	var ok: bool = sim.fingerprint() == replica.fingerprint() and sim.operation_snapshot() == replica.operation_snapshot()
	var allies = sim.st.fleets.filter(func(f): return f.side == 0 and f.faction == "liu_bei")
	var wu = sim.st.fleets.filter(func(f): return f.side == 0 and f.faction == "sun_quan" and not f.is_flag)
	if allies.size() < 2 or wu.is_empty():
		print("FULL_REPLAY_FAIL roster")
		quit(1)
		return
	var mover = allies[0]
	var mover_origin: Vector2 = mover.pos
	var mover_moved := false
	var attacker = allies[1]
	var retreating = wu[0]
	var ids: Array = allies.map(func(f): return f.id)
	var center: Vector2 = sim.rs.world * 0.5
	var destination: Vector2 = sim.terrain.next_waypoint(mover.pos, center)
	ok = ok and destination.is_finite() and destination.distance_to(mover.pos) > 1.0
	ok = ok and emit_order(battle, replica, BattleSim.command(0, [mover.id], "move", -1, destination))
	ok = ok and mover.has_move and mover.move_to.distance_to(mover.pos) > 1.0
	ok = ok and emit_order(battle, replica, BattleSim.command(0, [retreating.id], "retreat"))
	var attack_sent := false
	var attack_accepted := false
	var combat_events := 0
	var switches := 0
	var checkpoints := 0
	var max_ticks := 13000
	while ok and not sim.st.over and sim.st.tick < max_ticks:
		var tick: int = sim.st.tick
		if tick == 20:
			ok = ok and mover_moved
			ok = ok and emit_order(battle, replica, BattleSim.command(0, ids, "delegate"))
		if not attack_sent and tick > 20 and not attacker.dead and attacker.out == "":
			for enemy in sim.st.fleets:
				if enemy.side == 1 and not enemy.dead and sim.detect.can_target(0, enemy.id):
					ok = ok and emit_order(battle, replica, BattleSim.command(0, [attacker.id], "attack", enemy.id))
					attack_sent = true
					attack_accepted = attacker.target_id == enemy.id
					break
		var event_start: int = sim._events.size()
		sim.step()
		replica.step()
		mover_moved = mover_moved or mover.pos.distance_to(mover_origin) > 1.0
		for event in sim._events.slice(event_start):
			if event.kind in ["salvo", "hit", "damage", "ship_kill"]: combat_events += 1
		if sim.st.tick % 100 == 0 or sim.st.over:
			battle._pump()
			replica.drain_events()
			checkpoints += 1
			ok = ok and sim.fingerprint() == replica.fingerprint() and sim.operation_snapshot() == replica.operation_snapshot()
			if sim.st.tick % 1000 == 0:
				battle.set_sector_overview(not battle.rig.overview)
				battle.rig.advance(0.33)
				switches += 1
				print("FULL_REPLAY_PROGRESS tick=", sim.st.tick, " attack=", attack_sent, " events=", combat_events, " retreat=", retreating.out)
				await process_frame
	var result: Dictionary = sim.st.result
	ok = ok and sim.st.over and replica.st.over and sim.st.tick == replica.st.tick and result == replica.st.result and sim.st.end_reason == replica.st.end_reason and sim.st.win == replica.st.win and sim.command_log == replica.command_log
	ok = ok and mover_moved and retreating.out == "escaped" and attack_sent and attack_accepted and combat_events > 0 and switches >= 2 and sim.command_log.size() >= 4
	print("FULL_REPLAY_RESULT ok=", ok, " ticks=", sim.st.tick, " result=", result.get("reason", ""), " win=", sim.st.win, " attack=", attack_sent, "/", attack_accepted, " events=", combat_events, " moved=", mover_moved, " retreat=", retreating.out, " views=", switches, " checks=", checkpoints, " commands=", sim.command_log.size())
	preload("res://scripts/legacy_battle_lifetime.gd").release(replica)
	current_scene.queue_free()
	await process_frame
	quit(0 if ok else 1)
