extends SceneTree

const CombatHex := preload("res://scripts/sector/sector_combat_hex.gd")
const OperationRules := preload("res://scripts/sector/sector_operation_victory.gd")
const SectorMap := preload("res://view/sector/sector_map.gd")
const MENU := "적벽 방어전 · 강하의 마지막 교신"
const PLAYER_IDS := ["RC-LIU-SQ-01", "RC-LIU-SQ-02", "RC-LIU-SQ-03"]
const WU_IDS := ["RC-SUN-SQ-01", "RC-SUN-SQ-02", "RC-SUN-SQ-03"]
var strategy := "hold"
var capture_directory := ""
var failures := 0
var prompt_count := 0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if not args.is_empty():
		strategy = args[0]
	if args.size() > 1:
		capture_directory = args[1]
	_play.call_deferred()


func _play() -> void:
	seed(683210)
	change_scene_to_file("res://scenes/entry/EntryBoot.tscn")
	await _frames(8)
	var launch := _button(current_scene, MENU)
	if not _check(launch != null, "entry menu is available"):
		quit(1)
		return
	await _capture("01-menu")
	seed(683210)
	launch.pressed.emit()
	await _frames(8)
	var battle = current_scene
	if not _check(battle.scene_file_path == "res://scenes/RedCliffsDefenseBattle.tscn", "menu opens the new product scene"):
		quit(1)
		return
	battle.set_process(false)
	battle.presentation.hud.begin_battle()
	_test_forced_retreat_undo(battle)
	_test_relay_outpost(battle)
	# The product seeds the first launch randomly; restart via its normal init path
	# with a repeatable generator before issuing any commands.
	seed(683210)
	_check(battle.init_game().ok, "repeatable product restart is available")
	battle.presentation.hud.begin_battle()
	battle.show_sector_extent()
	await _frames(5)
	var sim: BattleSim = battle.sim
	_test_camera_combat(battle)
	_test_card_drag_cancel(battle)
	var bounds: Vector2 = battle.field()
	print("DEFENSE PLAY ", strategy, " DIFFICULTY ", battle.difficulty, " SEED ", battle.battle_seed, " FIELD ", bounds)
	var initial: Dictionary = sim.operation_snapshot()
	var planet: Dictionary = initial.get("planet", {})
	var guard := _orbit_guard(planet)
	var commands_wu := strategy != "evacuate"
	_check(not planet.is_empty() and battle._operation_text.text.contains(String(planet.site))
		and is_instance_valid(battle.view3d.planet_marker)
		and battle.view3d.planet_marker.text.contains(String(planet.site)),
		"actual menu launch names the seeded objective in both map status and 3D")
	_test_planet_focus(battle, planet)
	_test_occupation_urgency(battle)
	_test_planet_occupation_notice(battle)
	_check(not initial.is_empty(), "sector operation starts at its normal scene")
	_check(battle._operation_text.text.contains("남은 시간 10:00")
		and battle._operation_text.text.contains("10분간 점령 저지 또는 위군 격퇴"),
		"operation HUD explains the deadline and victory alternatives")
	var occupation_snapshot := initial.duplicate()
	occupation_snapshot.fortress_hp = 0
	occupation_snapshot.occupation_s = 19.95
	occupation_snapshot.occupation_active = true
	occupation_snapshot.allied_in_zone = 0
	var objective: String = battle._operation_objective(occupation_snapshot)
	_check(objective.contains("요새 무력화") and objective.contains("위군 점령 진행 19/20초")
		and objective.contains("함대를 보내 경합"),
		"operation HUD does not declare twenty seconds before capture completes")
	occupation_snapshot.occupation_contested = true
	occupation_snapshot.allied_in_zone = 2
	objective = battle._operation_objective(occupation_snapshot)
	_check(objective.contains("점령 경합 19/20초") and objective.contains("점령권 아군 2개")
		and objective.contains("함대를 남겨 경합"),
		"occupation HUD identifies contested progress and counts participating allies")
	occupation_snapshot.occupation_contested = false
	occupation_snapshot.occupation_active = false
	occupation_snapshot.occupation_s = 0.0
	_check(battle._operation_objective(occupation_snapshot).contains("위군 점령 대기 0/20초"),
		"occupation HUD identifies an empty capture zone")
	var reinforcement_alerts: Array[Dictionary] = []
	battle.battle_event.connect(func(kind: String, text: String, fleet_id: int):
		if kind == "foe" and text.begins_with("북쪽 경보"):
			reinforcement_alerts.append({"elapsed": sim.operation_snapshot().elapsed_s, "fleet_id": fleet_id, "text": text}))
	var cao: Array = sim.st.fleets.filter(func(f): return f.side == 1)
	var initial_selected := 0
	for roster_id in PLAYER_IDS + WU_IDS:
		var fleet := _fleet(sim, roster_id)
		var direct: bool = roster_id in PLAYER_IDS
		_check(fleet != null and sim.operation_can_control(fleet.id) == direct,
			"opening order authority " + roster_id)
		if direct and fleet.control == "direct":
			initial_selected += 1
		_check(sim.terrain.can_traverse(fleet.pos, fleet.pos), "clear opening spawn " + roster_id)
	_check(initial_selected == 3, "three defending fleets are directly commanded")
	_check(_fleet(sim, PLAYER_IDS[2]).commander_id == "CHR-0325", "Liu Qi commands the fortress garrison")
	var baseline := Organization.load_auto("res://data/profiles/red_cliffs_rt.json", battle.difficulty)
	for authorized: Dictionary in baseline.ally + baseline.foe:
		var id := String(authorized.squadron_id)
		if id not in WU_IDS and not id.begins_with("RC-CAO-SQ-"):
			continue
		var deployed := _fleet(sim, id)
		var authored_composition := {}
		for kind: Dictionary in authorized.composition:
			authored_composition[kind.ship_type_id] = int(authored_composition.get(kind.ship_type_id, 0)) + int(kind.count)
		_check(deployed.commander_id == authorized.commander_id and deployed.comp0 == authored_composition,
			"existing product officers and hull counts preserved " + id)
	_check(cao.size() == 14, "all original Wei formations in the default advanced profile")
	var wei_by_id := {}
	for f in cao:
		wei_by_id[f.id] = f.sq_id
		var origin := SectorMap.from_battle(f.pos, bounds)
		_check(origin.y < -1350.0 and sim.terrain.can_traverse(f.pos, f.pos), "clear north entry " + f.sq_id)
		var goal: Vector2 = sim.operation.siege_goal(f)
		_check(CombatHex.distance(goal, initial.fortress) <= 3
			and sim.terrain.next_waypoint(f.pos, goal).is_finite(), "north entry connects to siege line " + f.sq_id)
		print("ROSTER ", f.sq_id, " ", f.commander_id, " ships=", float(f.ships) / BattleRules.MILLI,
			" wait_s=", float(f.wait) / sim.st.hz)
	var garrison := _fleet(sim, PLAYER_IDS[2])
	_check(CombatHex.distance(garrison.pos, initial.fortress) <= 3
		and sim.terrain.can_traverse(garrison.pos, initial.fortress), "Liu Qi remains connected to the relocated fortress")
	var front := _fleet(sim, PLAYER_IDS[0])
	var wing := _fleet(sim, PLAYER_IDS[1])
	_check(front.pos.distance_to(wing.pos) < 48.0 and front.pos.distance_to(wing.pos) > 24.0,
		"Liu Bei and Guan Yu start together on separate positions")
	await _capture("02-opening")

	# Issue actual movement commands. The play clock is accelerated without changing fleet state.
	var deployments := [Vector2(-350.0, -235.0), Vector2(-215.0, -618.0), Vector2(-100.0, -600.0)]
	if strategy == "evacuate":
		deployments = [Vector2(400.0, 104.0), Vector2(-1150.0, -15.0), Vector2(-860.0, -130.0)]
	for index in PLAYER_IDS.size():
		_move(battle, PLAYER_IDS[index], deployments[index])

	var last_hp := int(initial.fortress_hp)
	var last_supply := int(initial.supply)
	var last_occupy := -1
	var next_status := 0
	var first_siege := -1.0
	var r0 := {}
	var wu_orders := false
	var points := [Vector2(-285.0, -500.0), Vector2(-38.0, -501.0), Vector2(-165.0, -385.0)]
	var defense_ordered := {}
	var rotating := {}
	var next_volley := 54.0
	var reserve_committed := false
	while not sim.st.over and sim.st.tick < 625 * sim.st.hz:
		var snap: Dictionary = sim.operation_snapshot()
		var elapsed: float = snap.elapsed_s
		if snap.wu_choice == "pending":
			battle._update_operation_ui()
			var dialog := battle.get_node("WuCommandChoice") as ConfirmationDialog
			if not _check(dialog.visible and battle.G.state == "pause", "command choice visibly pauses the battle"):
				break
			prompt_count += 1
			print("CONTACT ", elapsed, " choice=", "direct" if commands_wu else "ai")
			await _capture("03-wu-choice")
			if commands_wu:
				dialog.get_ok_button().pressed.emit()
			else:
				dialog.get_cancel_button().pressed.emit()
			await _frames(2)
			_check(not dialog.visible and battle.G.state == "play", "choice resumes the same battle")
		elif snap.wu_choice in ["direct", "ai"] and not wu_orders:
			wu_orders = true
			_test_wu_arrival_notice(battle, _fleet(sim, WU_IDS[0]).id, commands_wu)
			for index in WU_IDS.size():
				var id: String = WU_IDS[index]
				var fleet := _fleet(sim, id)
				_check(sim.operation_can_control(fleet.id) == commands_wu,
					"chosen Wu mode applies to " + id)
				if commands_wu and not fleet.dead:
					var destination: Vector2 = points[index]
					if strategy == "hold" and id == guard:
						destination = SectorMap.from_battle(planet.point, bounds)
					_move(battle, id, destination)
			if strategy == "evacuate":
				_move(battle, PLAYER_IDS[0], Vector2(-1050.0, -115.0))
			await _capture("04-after-choice")
		if commands_wu and elapsed >= 24.0:
			if not reserve_committed and elapsed >= 490.0 and int(snap.fortress_hp) == 0:
				reserve_committed = true
				var reserve := _fleet(sim, PLAYER_IDS[0])
				if not reserve.dead and reserve.mstate != "retreat":
					_move(battle, PLAYER_IDS[0], Vector2(-160.0, -215.0))
					print("RESERVE_CONTEST ", elapsed)
			# Preserve the player command cadre and cycle the two front line chiefs through the relay.
			for index in range(1, PLAYER_IDS.size()):
				var id: String = PLAYER_IDS[index]
				var defender := _fleet(sim, id)
				if defender.dead or defender.mstate == "retreat" or rotating.has(id):
					continue
				var remaining := float(defender.hull) / maxf(1.0, float(defender.max_hull))
				if remaining < 0.38:
					rotating[id] = elapsed
					_move(battle, id, Vector2(-310.0 - (index - 1) * 86.0, -122.0))
					print("ROTATE ", elapsed, " ", id, " hull=", remaining)
			for id in PLAYER_IDS + WU_IDS:
				if defense_ordered.has(id):
					continue
				var defender := _fleet(sim, id)
				if defender.dead or not sim.operation_can_control(defender.id) or defender.has_move:
					continue
				var selection: Variant = battle.by_id(defender.id)
				if selection != null:
					battle._select_sector_fleet(selection, false)
					battle.order_face(-PI * 0.5)
					battle.cmds.do_formation("FRM-03")
					battle.do_cmd("def")
					defense_ordered[id] = true
					print("DEFENSE_ORDER ", elapsed, " ", id)
			if elapsed >= next_volley:
				next_volley += 60.0
				for id in PLAYER_IDS + WU_IDS:
					var squadron := _fleet(sim, id)
					if squadron.dead or not sim.operation_can_control(squadron.id):
						continue
					if squadron.pos.distance_to(snap.fortress) > 97.0:
						continue
					var view: Variant = battle.by_id(squadron.id)
					if view != null:
						battle._select_sector_fleet(view, false)
						battle.do_cmd("volley")
				print("VOLLEY_SCREEN ", elapsed)
		if int(snap.fortress_hp) < last_hp:
			if first_siege < 0.0:
				first_siege = elapsed
				print("FIRST_SIEGE ", elapsed, " HP ", snap.fortress_hp)
				await _capture("05-first-siege")
			last_hp = snap.fortress_hp
		if int(snap.supply) != last_supply:
			print("SUPPLY ", elapsed, " inventory=", snap.supply)
			last_supply = snap.supply
		var occupation := int(snap.occupation_s)
		if occupation != last_occupy and occupation > 0:
			print("OCCUPATION ", elapsed, " progress=", snap.occupation_s, " contested=", snap.occupation_contested)
			last_occupy = occupation
		if int(elapsed) >= next_status:
			var dist := -1.0
			for f in sim.st.fleets:
				if f.side == 1 and not f.dead and f.wait <= sim.st.tick:
					var d: float = f.pos.distance_to(snap.fortress)
					if dist < 0.0 or d < dist:
						dist = d
					if d <= 72.0:
						r0[f.sq_id] = true
			print("CLOCK ", elapsed, " hp=", snap.fortress_hp, " supply=", snap.supply,
				" screened=", snap.get("fortress_screened"), " wei_in_range=", r0.size(), " nearest=", dist, " live_allied=", sim.st.alive(0).size(),
				" live_wei=", sim.st.alive(1).size())
			next_status += 30
		battle.update_sim(0.25 if elapsed < 30.0 else 0.5)
		battle._update_operation_ui()
		if sim.st.tick % 40 == 0:
			await process_frame
	_check(sim.st.over, "actual combat reaches an operation conclusion")
	if strategy == "hold":
		_check(sim.st.win and sim.st.end_reason == "red_cliffs_held_to_deadline",
			"stationing an orbital guard while screening the fortress holds Red Cliffs to the deadline")
	elif strategy == "planet":
		_check(not sim.st.win and sim.st.end_reason == "red_cliffs_planet_captured"
			and sim.st.result.operation.planet.site == planet.site,
			"Wei wins at the seeded planet against a fortress-only defense")
	else:
		_check(not sim.st.win and sim.st.end_reason == "red_cliffs_fortress_captured",
			"Wei captures Red Cliffs when the player withdraws")
	print("FINAL ", strategy, " time=", float(sim.st.tick) / sim.st.hz, " win=", sim.st.win,
		" reason=", sim.st.end_reason, " hp=", sim.operation_snapshot().get("fortress_hp"), " prompts=", prompt_count)
	for i in 9:
		battle.update_sim(0.25)
		await process_frame
	await _capture("06-result")
	_check(prompt_count == 1, "Wu prompt occurs exactly once")
	var expected_alerts := mini(2, floori(sim.st.clock_s() / 180.0))
	_check(reinforcement_alerts.size() == expected_alerts, "released reinforcement waves each alert once")
	for index in reinforcement_alerts.size():
		var alert := reinforcement_alerts[index]
		var expected_time := 180.0 * (index + 1)
		_check(alert.elapsed >= expected_time and alert.elapsed < expected_time + 1.0,
			"reinforcement alert follows battle time " + str(index + 1))
		_check(alert.fleet_id == -1, "reinforcement alert does not expose a fleet identifier")
		_check(String(alert.text).length() <= 26, "reinforcement alert is short enough for the radio log")
	_test_relay_notice(battle, _fleet(sim, PLAYER_IDS[0]).id, cao[0].id)
	change_scene_to_file("res://scenes/entry/EntryBoot.tscn")
	await _frames(6)
	quit(1 if failures else 0)


func _test_relay_outpost(battle) -> void:
	var sim: BattleSim = battle.sim
	var operation = sim.operation
	var facility: Dictionary = sim.operation_snapshot().outpost
	if not _check(not facility.is_empty() and facility.radius == 2 and facility.supply == 1 and facility.ammo_percent == 10
			and sim.terrain.can_traverse(facility.point, facility.point),
			"playable map has a traversable two-hex relay outpost with one 10% ammunition transfer"):
		return
	var ally := _fleet(sim, PLAYER_IDS[1])
	var foe := _fleet(sim, "RC-CAO-SQ-02")
	var initial_foe := foe.pos
	var west: Vector2 = ally.pos
	for fleet in sim.st.alive(0):
		fleet.pos = west if fleet.sq_id in PLAYER_IDS else Vector2(1200.0, 200.0)
	var center := CombatHex.cell(facility.point)
	var ring := PackedVector2Array()
	for x in range(-2, 3):
		for y in range(-2, 3):
			var cell := center + Vector2i(x, y)
			var point := CombatHex.Grid.center(cell) * CombatHex.GRID_SCALE
			if CombatHex.Grid.cell_distance(center, cell) == 2 and sim.terrain.can_traverse(point, facility.point):
				ring.append(point)
	var operator := Vector2.INF
	var enemy := Vector2.INF
	for point in ring:
		for other in ring:
			if CombatHex.distance(point, other) == 4:
				operator = point
				enemy = other
				break
		if operator.is_finite():
			break
	if not _check(operator.is_finite(), "outpost has two connected approach points on opposite sides"):
		return
	foe.pos = enemy
	_check(not operation.outpost_reveals(0, foe), "idle outpost grants no contacts without a nearby ally")
	ally.pos = operator
	_check(not sim.detect.in_view(ally, foe) and operation.outpost_reveals(0, foe)
		and not operation.outpost_reveals(1, ally) and not sim.skills.reveals(0, foe, true),
		"staffed relay adds allied local contacts beyond the observer's view without exposing orders")
	sim.detect._eval(0)
	_check(sim.detect.state(0, foe.id) == "confirmed", "staffed relay confirms into the normal fog contact table")
	foe.wait = 1
	_check(not operation.outpost_reveals(0, foe), "relay does not reveal a delayed enemy")
	foe.wait = 0
	foe.pos = initial_foe
	sim.detect._eval(0)
	_check(not operation.outpost_reveals(0, foe) and sim.detect.state(0, foe.id) == "estimated",
		"leaving the relay ring removes live tracking and returns to ordinary fog memory")

	var support: Dictionary = sim.operation_snapshot()
	var service_point := Vector2.INF
	for point in ring:
		if CombatHex.distance(point, support.fortress) > OperationRules.FORTRESS_SUPPORT_CELLS 			and CombatHex.distance(point, support.relay) > OperationRules.RELAY_CELLS:
			service_point = point
			break
	if not _check(service_point.is_finite(), "outpost has a supply position outside other facilities' ranges"):
		return
	ally.pos = service_point

	var category := ""
	for key in ally.ammo:
		if sim.supply.ammo_cap(ally, key) > 0 and int(sim.salvo.C.weapons[key].shot.ammo) > 0:
			category = key
			break
	if not _check(not category.is_empty(), "player fixture has standard ammunition"):
		return
	var expected := ceili(float(sim.supply.ammo_cap(ally, category)) * int(facility.ammo_percent) / 100.0)
	var stages := ally.stages.duplicate(true)
	var charge := ally.wch.duplicate()
	for key in ally.ammo:
		ally.ammo[key] = sim.supply.ammo_cap(ally, key)
	ally.ammo[category] = 0
	ally.sup_still = true
	ally.has_move = true
	sim.st.clock_ms = 10000
	operation.check()
	_check(ally.ammo[category] == 0 and sim.operation_snapshot().outpost.supply == 1,
		"relay pulse keeps ammunition stock while the nearby fleet has a movement order")
	ally.has_move = false
	sim.st.clock_ms = 20000
	operation.check()
	_check(ally.ammo[category] == expected and ally.stages == stages and ally.wch == charge
		and sim.operation_snapshot().outpost.supply == 0 and sim.operation_snapshot().supply == 1,
		"next pulse grants capped ammunition once, without repairs, special charges or city stock")
	var events := sim.drain_events()
	var transfer := events.filter(func(event):
		return event.kind == "sector_outpost_resupply" and event.sq == ally.id)
	_check(transfer.size() == 1 and transfer[0].value.ammo == expected, "transfer emits the actual ammunition amount")
	battle._update_operation_ui()
	_check(battle._operation_text.text.contains("중계소 탄약 0/1 · 탐지 가동"),
		"operation panel reports depleted ammunition and independent recon status")
	sim.st.clock_ms = 30000
	operation.check()
	_check(ally.ammo[category] == expected and sim.operation_snapshot().outpost.supply == 0,
		"city production does not replenish the relay's single-use stock")


func _test_planet_occupation_notice(battle) -> void:
	var sim: BattleSim = battle.sim
	var operation = sim.operation
	var deck = battle.presentation.hud
	var report: Array[String] = []
	var receive := func(kind: String, line: String, fleet_id: int):
		if kind == "operation_alert" and fleet_id == -1:
			report.append(line)
	battle.battle_event.connect(receive)
	var mode: int = deck.pacing.mode
	var old_speed: int = battle.G.speed
	deck.pacing.mode = deck.pacing.Mode.SKIP
	battle.G.speed = 4
	operation.planet_active = true
	operation.planet_contested = true
	battle._update_operation_ui()
	_check(report.is_empty(), "a planet entered under contest sends no exclusive occupation warning")
	operation.planet_contested = false
	var previous_log = deck.log_items.back().node
	battle._update_operation_ui()
	battle._update_operation_ui()
	var text := "%s 위군 점령 시작 · 함대 투입" % operation.planet_site
	_check(report == [text] and deck.log_items.back().node != previous_log
		and UiDraw.text_w(text, "bold", 13) <= 320.0,
		"first uncontested capture shows one short action warning in the actual radio log")
	operation.planet_contested = true
	battle._update_operation_ui()
	operation.planet_contested = false
	battle._update_operation_ui()
	_check(report.size() == 1, "temporary contest does not replay a warning on the same occupation clock")
	operation.planet_active = false
	battle._update_operation_ui()
	operation.planet_active = true
	battle._update_operation_ui()
	_check(report.size() == 2, "a new hostile incursion after the ring is cleared sends a new warning")
	_check(deck.pacing.mode == deck.pacing.Mode.SKIP and battle.G.speed == 4,
		"operation warnings preserve manual speed and the pacing mode")
	operation.planet_active = false
	battle.G.speed = old_speed
	deck.pacing.mode = mode
	battle._update_operation_ui()
	battle.battle_event.disconnect(receive)


func _test_occupation_urgency(battle) -> void:
	var fort := {"fortress_hp": 0, "occupation_active": true, "occupation_contested": false,
		"occupation_required_s": 20.0, "occupation_s": 17.8}
	var planet := {"active": true, "contested": false, "required_s": 30.0, "progress_s": 24.9}
	_check(battle._occupation_urgency(fort, planet) == "먼저 함락 요새 3초",
		"simultaneous occupation prioritizes the fortress when its actual remaining clock is shorter")
	planet.progress_s = 29.1
	_check(battle._occupation_urgency(fort, planet) == "먼저 함락 행성 1초",
		"the planet is prioritized if its clock would complete first")
	fort.occupation_s = 18.0
	planet.progress_s = 28.0
	_check(battle._occupation_urgency(fort, planet) == "먼저 함락 요새·행성 2초",
		"equal active deadlines name both objectives")
	planet.contested = true
	_check(battle._occupation_urgency(fort, planet).is_empty(), "a contested planet hides simultaneous urgency")
	planet.contested = false
	fort.occupation_active = false
	_check(battle._occupation_urgency(fort, planet).is_empty(), "an inactive fortress hides simultaneous urgency")
	var label: Label = battle._operation_text
	_check(label.get_theme_font("font").get_string_size("남은 10:00 · 먼저 함락 요새·행성 20초",
		HORIZONTAL_ALIGNMENT_LEFT, -1, label.get_theme_font_size("font_size")).x <= 256.0,
		"urgency fits in the existing timer line without moving the planet control")


func _test_planet_focus(battle, planet: Dictionary) -> void:
	var sim: BattleSim = battle.sim
	var key := sim.fingerprint()
	var selected: Array = battle.selected.duplicate()
	battle.show_sector_extent()
	battle._focus_planet()
	_check(battle.rig.overview and battle.rig.cam_pos.is_equal_approx(planet.point)
		and battle.selected == selected and sim.fingerprint() == key,
		"planet focus centers the 2D map without changing simulation or selection")
	battle.show_sector_detail()
	battle._focus_planet()
	battle.rig.advance(1.0)
	battle.view3d.update_focus()
	battle.view3d.update_map(true)
	var camera: Camera3D = battle.camera
	var planet_path := NodePath("Landmarks/%s/Planet%d" % [planet.site, SectorMap.HABITABLE_PLANET + 1])
	var body := battle.view3d.terrain.get_node(planet_path) as MeshInstance3D
	var marker: Label3D = battle.view3d.planet_marker
	var view: Rect2 = battle.get_viewport().get_visible_rect()
	var central := Rect2(view.position + view.size * 0.25, view.size * 0.5)
	var projected_body := camera.unproject_position(body.global_position)
	var projected_marker := camera.unproject_position(marker.global_position)
	var body_radius := float(body.mesh.radius) * body.global_basis.x.length()
	var edge := camera.unproject_position(body.global_position + camera.global_basis.x * body_radius)
	_check(not battle.rig.overview and body.is_visible_in_tree() and marker.is_visible_in_tree()
		and not camera.is_position_behind(body.global_position)
		and not camera.is_position_behind(marker.global_position) and central.has_point(projected_body)
		and central.has_point(projected_marker) and projected_body.distance_to(edge) * 2.0 >= 25.0,
		"focused 3D planet mesh and locator are framed in the central viewport at visible size")
	_check(battle.selected == selected and sim.fingerprint() == key,
		"framing the actual 3D mesh retains selection and leaves the simulation unchanged")
	battle.show_sector_extent()
	battle.rig.advance(1.0)


func _orbit_guard(planet: Dictionary) -> String:
	match planet.get("site", ""):
		"SYS 02": return WU_IDS[0]
		"SYS 03": return WU_IDS[1]
		"SYS 05": return WU_IDS[2]
	return ""


func _test_forced_retreat_undo(battle) -> void:
	var undo: Control = battle.presentation.hud.undo_bar
	var sim: BattleSim = battle.sim
	var defender := _fleet(sim, PLAYER_IDS[0])
	var garrison := _fleet(sim, PLAYER_IDS[2])
	undo._process(0.0)
	var destination := SectorMap.to_battle(Vector2(-350.0, -235.0), battle.field())
	battle.issue(BattleSim.command(0, [defender.id], "move", -1, destination))
	battle._sync()
	undo._process(0.0)
	_check(undo.visible and undo._undo.has(defender.id), "latest player move can be undone")
	garrison.morale_bp = 1
	sim.morale.step()
	sim._fleet_phase(false)
	battle._sync()
	undo._process(0.0)
	_check(sim.morale.forced(garrison) and garrison.has_move
		and garrison.move_to == sim.morale.exit_point(0),
		"low morale generates the normal forced retreat route")
	_check(undo.visible and undo._undo.keys() == [defender.id],
		"forced retreat does not replace the latest player move receipt")
	undo.undo()
	_check(not defender.has_move and garrison.has_move and not undo.visible,
		"undo keeps the forced retreat and restores the player's former route")
	battle.issue(BattleSim.command(0, [defender.id], "retreat"))
	battle._sync()
	undo._process(0.0)
	_check(defender.retreat_order and undo.visible and undo._undo.has(defender.id),
		"explicit retreat still offers undo")
	undo.undo()
	_check(not defender.has_move and not undo.visible,
		"explicit retreat undo restores the former movement")
	undo._last = {}


func _test_card_drag_cancel(battle) -> void:
	var deck = battle.presentation.hud
	var strip: Control = deck.strip
	var card: Vector2 = strip.cell_rect(1).get_center()
	var original_selection: Array = battle.selected.duplicate()
	var signals: Array[String] = []
	var receive := func(kind: String, text: String, _id: int):
		if kind == "toast":
			signals.append(text)
	battle.battle_event.connect(receive)
	var before: int = battle.sim.command_log.size()
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = card
	strip._gui_input(click)
	var motion := InputEventMouseMotion.new()
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	motion.position = strip.get_global_transform().affine_inverse() * battle.w2s(Vector2(912.0, 581.969))
	strip._gui_input(motion)
	_check(strip._dragging and not deck.overlay.touch.order.cancel,
		"drag away from a fleet card prepares a tactical order")
	click.pressed = false
	strip._gui_input(click)
	battle.battle_event.disconnect(receive)
	_check(battle.sim.command_log.size() == before and signals.is_empty()
		and battle.selected.size() == 1 and battle.selected[0].id == 2,
		"release back on a fleet card cancels the order and keeps the selected squadron")
	battle.selected.assign(original_selection)
	battle.refresh_panel()


func _test_camera_combat(battle) -> void:
	var sim: BattleSim = battle.sim
	var opening_tick: int = sim.st.tick
	var continuous := _sector_combat_metrics(sim)
	_check(continuous[0] == 24.0 and continuous[1] in [48.0, 72.0]
		and continuous[2] == 18.0, "defense uses the continuous weapon, detection and AI distances")
	battle.show_sector_detail()
	_check(not battle.rig.overview and _sector_combat_metrics(sim) == continuous,
		"switching to 3D keeps continuous weapon, detection and AI distances")
	battle.show_sector_extent()
	_check(battle.rig.overview and _sector_combat_metrics(sim) == continuous
		and sim.st.tick == opening_tick, "2D camera round trip preserves combat rules and tick")


func _sector_combat_metrics(sim: BattleSim) -> Array:
	var fleet: FleetState = sim.st.alive(0)[0]
	return [sim.salvo._range_cap(fleet, "line_fire"), sim.detect.view_range(fleet),
		sim.rs.rt("range_band_hold.engagement_distance"),
		sim.salvo.C.weapons.line_fire.base_damage, sim.salvo.C.weapons.fighter.base_damage,
		sim.cai.A.slack]


func _test_wu_arrival_notice(battle, wu_id: int, expect_notice: bool) -> void:
	var arrivals: Array[String] = []
	var receive := func(_kind: String, text: String, fleet_id: int):
		if fleet_id == wu_id and text.ends_with("이동 완료"):
			arrivals.append(text)
	battle.battle_event.connect(receive)
	var fleet: BattleViewModel.FleetView = battle.by_id(wu_id)
	var original := [fleet.has_move, fleet.move_to, fleet.target]
	fleet.has_move = true
	fleet.move_to = fleet.pos
	fleet.target = null
	battle._note_arrivals()
	fleet.has_move = false
	battle._note_arrivals()
	fleet.has_move = original[0]
	fleet.move_to = original[1]
	fleet.target = original[2]
	battle.battle_event.disconnect(receive)
	_check(arrivals.size() == int(expect_notice), "Wu arrival log respects player command rights")


func _test_relay_notice(battle, ally_id: int, enemy_id: int) -> void:
	var notices: Array[Dictionary] = []
	battle.battle_event.connect(func(_kind: String, text: String, fleet_id: int):
		if text.contains("중파 1척→경파"):
			notices.append({"text": text, "fleet_id": fleet_id}))
	var hz: int = battle.sim.st.hz
	var clock: int = battle.sim.st.tick + 30 * hz
	var event := {"kind": "sector_relay_repair", "tick": clock, "sq": enemy_id,
		"other": -1, "value": {"supply": 1}}
	battle._on_event(event)
	event.sq = ally_id
	battle._on_event(event)
	event.tick = clock + 10 * hz
	battle._on_event(event)
	_check(notices.size() == 1 and notices[0].fleet_id == ally_id
		and String(notices[0].text).begins_with("도시 수리 · 유비") and String(notices[0].text).ends_with("보급 1"),
		"relay log reports a visible ally's repair and stock, with no enemy or rapid duplicate")
	event.tick = clock + 20 * hz
	event.value.supply = 0
	battle._on_event(event)
	_check(notices.size() == 2 and String(notices[1].text).ends_with("보급 0"),
		"the next relay report uses its own current stock after the quiet period")


func _move(battle, id: String, point: Vector2) -> void:
	var state := _fleet(battle.sim, id)
	var target := SectorMap.to_battle(point, battle.field())
	var view: Variant = battle.by_id(state.id) if state != null else null
	if not _check(view != null and battle.sim.operation_can_control(state.id), "can move " + id):
		return
	battle._select_sector_fleet(view, false)
	var before: int = battle.sim.command_log.size()
	battle.issue_sector_move(target, battle.my_sel())
	_check(battle.sim.command_log.size() == before + 1, "product move order applied " + id)
	print("ORDER ", id, " region=", point, " target=", target)


func _fleet(sim: BattleSim, id: String) -> FleetState:
	for fleet in sim.st.fleets:
		if fleet.sq_id == id:
			return fleet
	return null


func _frames(count: int) -> void:
	for i in count:
		await process_frame


func _button(node: Node, text: String) -> Button:
	if node is Button and node.text == text and node.is_visible_in_tree():
		return node
	for child in node.get_children():
		var found := _button(child, text)
		if found != null:
			return found
	return null


func _check(condition: bool, label: String) -> bool:
	print("PRODUCT_", "PASS " if condition else "FAIL ", label)
	if not condition:
		failures += 1
	return condition


func _capture(name_: String) -> void:
	if capture_directory.is_empty() or DisplayServer.get_name() == "headless":
		return
	await process_frame
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if image != null:
		_check(image.save_png(capture_directory.path_join(name_ + ".png")) == OK, "captured " + name_)
