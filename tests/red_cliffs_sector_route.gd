extends SceneTree

const ENTRY := "res://scenes/entry/EntryBoot.tscn"
const SECTOR := "res://scenes/RedCliffsSectorBattle.tscn"
const STANDARD := preload("res://scenes/FleetBattle3D.tscn")
const SectorFormation := preload("res://view/sector/sector_formation.gd")
const SectorMap := preload("res://view/sector/sector_map.gd")
const ScreenRecorder := preload("res://view/sector/sector_screen_recorder.gd")

var capture_directory := ""
var failures := 0

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if not args.is_empty():
		capture_directory = args[0]
	_run.call_deferred()

func _check(condition: bool, label: String) -> bool:
	if condition:
		print("SECTOR_PASS ", label)
	else:
		failures += 1
		push_error("SECTOR_FAIL " + label)
	return condition

func _frames(count: int = 2) -> void:
	for i in count:
		await process_frame

func _capture(file: String) -> void:
	if capture_directory.is_empty() or DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	_check(image != null and image.save_png(capture_directory.path_join(file + ".png")) == OK, "capture " + file)

func _find_button(node: Node, label: String) -> Button:
	if node is Button and node.text == label and node.is_visible_in_tree():
		return node
	for child in node.get_children():
		var button := _find_button(child, label)
		if button:
			return button
	return null

func _mouse(button: int, point: Vector2, pressed: bool, shift := false, ctrl := false) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.pressed = pressed
	event.position = point
	event.shift_pressed = shift
	event.ctrl_pressed = ctrl
	root.push_input(event, true)

func _click(point: Vector2, button := MOUSE_BUTTON_LEFT, shift := false) -> void:
	_mouse(button, point, true, shift)
	_mouse(button, point, false, shift)

func _key(code: Key, ctrl := false) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.ctrl_pressed = ctrl
	event.pressed = true
	root.push_input(event, true)

func _roster(sim: BattleSim) -> Array:
	return sim.st.fleets.map(func(f): return [f.id, f.side, f.faction, f.commander_id, f.comp0])

func _run() -> void:
	change_scene_to_file(ENTRY)
	await _frames(6)
	var menu := _find_button(current_scene, "적벽대전 3D")
	if not _check(menu != null, "new home menu"):
		quit(1)
		return
	await _capture("01-home-menu")
	_click(menu.get_global_rect().get_center())
	await _frames(8)
	var battle = current_scene
	if not _check(battle.scene_file_path == SECTOR and battle.sim != null, "mouse click opens sector scene"):
		quit(1)
		return
	await _capture("02-battle-brief")
	var expected = STANDARD.instantiate()
	root.add_child(expected)
	expected.set_process(false)
	_check(_roster(battle.sim) == _roster(expected.sim), "main roster and commanders match")
	_check(battle.sim.rs.c.damage == expected.sim.rs.c.damage and battle.sim.rs.c.ship_types == expected.sim.rs.c.ship_types, "damage and ship stats match the standard battle")
	_check(is_equal_approx(battle.sim.detect.D.view_r, 54.0) and is_equal_approx(battle.sim.detect.D.radar_r, 108.0)
		and expected.sim.detect.D.view_r == 150.0 and expected.sim.detect.D.radar_r == 300.0, "only the sector edition uses the shorter visual and scouting ranges")
	_check(is_equal_approx(battle.sim.salvo.C.weapons.artillery.platforms["SHP-03"].range, 93.6)
		and expected.sim.salvo.C.weapons.artillery.platforms["SHP-03"].range == 260.0, "only the sector edition uses the shorter artillery range")
	var map := SectorMap.new()
	var bounds: Vector2 = battle.sim.rs.world
	var opening: Array = battle.sim.st.fleets
	_check(opening.all(func(f): return map.lane_clearance(SectorMap.from_battle(f.pos, bounds)) >= 100.0), "all initial fleets are inside the clear cross lanes")
	var terrain: BattleTerrain = battle.sim.terrain
	var open_lanes := true
	for i in range(-10, 11):
		var x := SectorMap.MAP.size.x * float(i) / 20.0
		var y := SectorMap.MAP.size.y * float(i) / 20.0
		var horizontal := SectorMap.to_battle(Vector2(x, map.horizontal_axis(x)), bounds)
		var vertical := SectorMap.to_battle(Vector2(map.vertical_axis(y), y), bounds)
		open_lanes = open_lanes and terrain.can_traverse(horizontal, horizontal) and terrain.can_traverse(vertical, vertical)
	_check(open_lanes and not terrain.navigation_blockers().is_empty(), "density blockers leave both visible cross lanes open")
	var blocked_area := 0.0
	var expected_edges := PackedVector3Array()
	for polygon in terrain.navigation_blockers():
		var twice_area := 0.0
		for index in polygon.size():
			var next := (index + 1) % polygon.size()
			twice_area += polygon[index].cross(polygon[next])
			expected_edges.append(battle.w3(polygon[index]))
			expected_edges.append(battle.w3(polygon[next]))
		blocked_area += absf(twice_area) * 0.5
	_check(absf(blocked_area / (bounds.x * bounds.y) - 0.60) < 0.001,
		"navigation blockers cover approximately 60 percent of the map")
	var blocked_mesh: ArrayMesh = battle.view3d.navigation_blockers.mesh
	_check(blocked_mesh.get_surface_count() == 2
		and blocked_mesh.surface_get_arrays(1)[Mesh.ARRAY_VERTEX] == expected_edges,
		"3D mesh follows every movement blocker edge in world coordinates")
	var recorded_from := [Vector2(721.718, 555.473), Vector2(674.107, 580.161), Vector2(693.551, 568.871)]
	var recorded_goals := [Vector2(806.214, 597.031), Vector2(758.603, 621.719), Vector2(778.047, 610.429)]
	var recorded_routes_open := true
	for i in recorded_from.size():
		recorded_routes_open = recorded_routes_open and terrain.can_traverse(recorded_from[i], recorded_goals[i])
	_check(recorded_routes_open, "three formerly blocked destinations in the recording now have clear direct routes")
	var allies_at_start := opening.filter(func(f): return f.side == 0 and f.wait == 0)
	var enemies_at_start := opening.filter(func(f): return f.side == 1 and f.wait == 0)
	var clear_start := true
	for ally in allies_at_start:
		for enemy in enemies_at_start:
			var distance: float = ally.pos.distance_to(enemy.pos)
			for weapon in battle.sim.salvo.C.weapons:
				if distance <= maxf(battle.sim.salvo._range_cap(ally, weapon), battle.sim.salvo._range_cap(enemy, weapon)):
					clear_start = false
	_check(clear_start, "every opposing opening pair starts outside its loaded weapon range")
	map.free()
	seed(683210)
	var baseline: BattleSim = expected._prepare_game({}).sim
	seed(683210)
	var port: BattleSim = battle._prepare_game({}).sim
	for candidate in [baseline, port]:
		var flagship: FleetState = candidate.st.flag(0)
		var opponent: FleetState = candidate.st.flag(1)
		candidate.debug_damage(opponent.id, flagship.id, 10000000.0)
		for i in candidate.victory.period:
			candidate.step()
	_check(baseline.st.over and port.st.over and baseline.st.win == port.st.win and baseline.st.end_reason == port.st.end_reason and baseline.st.result == port.st.result, "same seed and flagship-loss fixture settle identically")
	var lifetime := preload("res://scripts/legacy_battle_lifetime.gd")
	lifetime.release(baseline)
	lifetime.release(port)
	expected.queue_free()
	await _frames()

	var approach: BattleSim = battle._prepare_game({}).sim
	_check_close_approach(approach)
	_check_hex_weapon_roles(approach)
	lifetime.release(approach)

	var deck = battle.presentation.hud
	deck.begin_battle()
	battle.set_process(false)
	battle.show_sector_extent()
	await _frames(5)
	_check(battle.sector_hex_active() and battle.sim.sector_hex_ranges and not battle.cmds.hex_destinations,
		"2D starts with hex display and combat ranges, and direct navigation")
	var minimap: RadarScope = deck.radar
	var map_rect := minimap._map()
	_check(minimap._w2r(Vector2.ZERO).is_equal_approx(map_rect.position)
		and minimap._w2r(battle.field()).is_equal_approx(map_rect.end)
		and minimap._r2w(map_rect.end).is_equal_approx(battle.field()), "sector minimap plots fleets and handles clicks in the background map coordinates")
	await _check_sector_hex(battle)
	_key(KEY_F8)
	await _frames()
	_check(not battle.sector_hex_active() and not battle.sim.sector_hex_ranges and not battle.cmds.hex_destinations,
		"F8 switches off the 2D hex display and ranges while leaving direct navigation")
	var overview = battle.sector_controls.overview_button
	var detail = battle.sector_controls.detail_button
	_check(battle.view3d.map.visible and overview.visible, "2D sector renders above main battle")
	_check(not battle.view3d.navigation_blockers.visible, "2D draws blockers through the map overlay")
	_check_sector_landmarks(battle)
	_check_strategic_approaches(battle)
	_check_satellite_volley_presentation(battle)
	_check(_map_covers_viewport(battle), "maximum zoom-out fills all four viewport edges")
	var overview_center: Vector2 = battle.cam_pos
	battle.rig.pan(Vector2.ZERO, Vector2(900, 900))
	_check(_map_covers_viewport(battle), "panning at maximum zoom-out keeps the viewport filled")
	battle.cam_pos = overview_center
	battle.rig.update()
	await _capture("03-sector-overview")
	await _capture("36-free-space-no-hex")

	var allies: Array = battle.alive(0)
	var first = allies[1]
	var second = allies[0]
	_click(battle.w2s(first.pos))
	await _frames()
	_check(battle.selected == [first], "map selection updates battle selection")
	_check(not deck.src.detail(first.id).get("commander", "").is_empty(), "panel source resolves main commander")
	await _capture("06-map-selection")
	_click(battle.w2s(first.pos), MOUSE_BUTTON_RIGHT)
	await _frames()
	_check(battle.sector_controls.context_panel.visible and battle.selected == [first], "right click opens fleet context without issuing an attack")
	await _capture("66-context")
	_key(KEY_ESCAPE)
	_check(not battle.sector_controls.context_panel.visible and battle.selected.is_empty(), "Escape closes context and clears selection")
	var first_location: Vector2 = first.pos
	first.pos = second.pos
	_click(battle.w2s(second.pos))
	await _frames()
	var choose := battle.sector_controls.choice_layer.get_node_or_null("FleetChoice%d" % second.id) as Button
	_check(choose != null and battle.sector_controls.choice_layer.get_child_count() >= 2, "2D overlap opens separate POC fleet choices")
	await _capture("31-overlap-selection")
	if choose:
		_click(choose.get_global_rect().get_center())
		await _frames()
		_check(battle.selected == [second], "spread candidate selects the right fleet")
	_click(battle.w2s(second.pos), MOUSE_BUTTON_RIGHT)
	await _frames()
	var context_choice := battle.sector_controls.choice_layer.get_node_or_null("FleetChoice%d" % first.id) as Button
	if _check(context_choice != null, "right click opens choices for overlapping fleets"):
		_click(context_choice.get_global_rect().get_center())
		await _frames()
		_check(battle.selected == [first] and battle.sector_controls.context_panel.visible, "right click choice opens the selected fleet context")
		await _capture("67-overlap-context")
		_key(KEY_ESCAPE)
	var overlap_point: Vector2 = battle.w2s(second.pos)
	var box_motion := InputEventMouseMotion.new()
	box_motion.position = overlap_point - Vector2(31, 31)
	box_motion.relative = Vector2(-62, -62)
	box_motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	_mouse(MOUSE_BUTTON_LEFT, overlap_point + Vector2(31, 31), true)
	root.push_input(box_motion, true)
	await _frames()
	await _capture("68-box-selection")
	_mouse(MOUSE_BUTTON_LEFT, box_motion.position, false)
	_check(battle.selected.has(first) and battle.selected.has(second), "box selects both overlapping friendly fleets")
	var initial_camera: Vector2 = battle.cam_pos
	battle.cam_pos = second.pos
	battle.set_sector_overview(false)
	battle.rig.advance(0.33)
	await _frames()
	_click(battle.w2s(second.pos))
	_check(battle.selected.size() == 1 and battle.selected[0] in [first, second] and deck.src.detail(battle.selected[0].id).commander != "" and battle.sector_controls.choice_layer.get_child_count() == 0, "3D overlap selects one nearby fleet and shows its commander in the panel")
	await _capture("35-overlap-selection-3d")
	battle.cam_pos = initial_camera
	battle.set_sector_overview(true)
	battle.rig.advance(0.33)
	first.pos = first_location
	battle.selected.assign([first])
	_click(battle.w2s(second.pos), MOUSE_BUTTON_LEFT, true)
	await _frames()
	_check(battle.same_sel([first, second]), "shift adds another fleet")
	_key(KEY_5, true)
	battle.selected.clear()
	_key(KEY_5)
	_check(battle.same_sel([first, second]), "numbered group assignment and recall remain available")
	battle.groups.erase(5)
	var loose_formation: Array = battle.my_sel()
	var loose_lead = loose_formation.back()
	var loose_point := _free_move_point(battle)
	if _check(loose_point.is_finite(), "loose selection has a free-space destination"):
		var move_button := _find_button(battle, "이동")
		if move_button:
			_click(move_button.get_global_rect().get_center())
			_click(loose_point)
			await _frames()
		var free_move: Dictionary = battle.sim.command_log.back() if not battle.sim.command_log.is_empty() else {}
		var free_offsets: Dictionary = free_move.get("args", {}).get("fleet_offsets", {})
		_check(free_move.get("kind") == "move" and free_offsets.get(str(loose_lead.id)) == Vector2.ZERO and free_offsets.get(str(loose_formation.front().id)) == loose_formation.front().pos - loose_lead.pos, "loose formation anchors the last POC selection and preserves offsets")
		await _capture("37-loose-fleet-move")
		if deck.undo_bar.visible:
			deck.undo_bar.undo()
	var group := _find_button(battle, "그룹 생성")
	if group:
		_click(group.get_global_rect().get_center())
	await _frames()
	_check(battle.same_sel(battle.group_fleets(3)), "map group creation uses the main group")
	await _capture("07-group-created")
	battle.selected.clear()
	battle._select_sector_fleet(first, false)
	_check(battle.same_sel([first, second]), "one stored group member selects the complete POC group")
	deck._set_tab(1)
	await _frames(3)
	var formation: Control
	var options: Array = deck.src.formation_options()
	var visible_ids: Array = options.map(func(option): return option.id)
	_check(visible_ids == ["FRM-06", "FRM-05", "FRM-01", "FRM-03", "FRM-02"], "the 3D edition offers exactly the five confirmed formations in order")
	var sim: BattleSim = battle.sim
	_check(sim.st.fleets.all(func(f): return f.formation_id in visible_ids), "all initial fleets use the approved formations")
	_check(sim.salvo.form_block(sim.st.flag(0), "FRM-04") == "unknown_formation" and sim.salvo.form_block(sim.st.flag(0), "FRM-07") == "unknown_formation", "other formations are rejected at the battle authority")
	await _capture("33-five-formations")
	var guide = deck.screens["formation_guide"]
	_check(guide.formation_picker.item_count == 5, "battle guide also lists only five formations")
	guide.open_guide()
	await _frames()
	await _capture("34-five-formation-guide")
	guide.close_guide()
	await _frames()
	for card in deck.cmd_buttons:
		if card is FormationTab.FormButton and card.opt.id == "FRM-02" and card.opt.state != "locked":
			formation = card
			break
	if _check(formation != null, "main formation panel enables a group formation"):
		var before_formation: int = battle.sim.command_log.size()
		formation.pressed.emit()
		await _frames()
		var commands: Array = battle.sim.command_log.slice(before_formation)
		_check(commands.size() == 1 and commands[0].kind == "formation" and commands[0].ids.size() == 2 and commands[0].args.fleet_offsets.size() == 2, "one formation order applies both POC group slots without duplicating the command")
		await _capture("23-group-formation")
	battle.cam_pos = (first.pos + second.pos) * 0.5
	battle.rig.update()
	var face_button := _find_button(battle, "방향")
	var face_point := _free_move_point(battle)
	if _check(face_button != null and face_point.is_finite(), "group facing control has a map point"):
		var lead = battle.my_sel().back()
		var expected_face: float = (battle.s2w(face_point) - lead.pos).angle()
		var before_face: int = battle.sim.command_log.size()
		_click(face_button.get_global_rect().get_center())
		_click(face_point)
		await _frames()
		_check(battle.sim.command_log.size() == before_face + 1 and battle.sim.command_log.back().kind == "face"
			and absf(angle_difference(float(battle.sector_groups[3].heading), expected_face)) < 0.001,
			"separate facing order stores the group heading")
		await _capture("56-group-facing")
	var group_move := _free_move_point(battle)
	if _check(group_move.is_finite(), "group has a common reachable destination"):
		var before_move: int = battle.sim.command_log.size()
		_click(group_move, MOUSE_BUTTON_RIGHT)
		await _frames()
		var latest: Dictionary = battle.sim.command_log.back()
		var offsets: Dictionary = latest.get("args", {}).get("fleet_offsets", {})
		var actual_slots := [first, second].all(func(member):
			var slot: Vector2 = offsets.get(str(member.id), Vector2.INF)
			return slot.is_finite() and battle.sim.st.by_id(member.id).move_to == BattleRules.quant_v(latest.point + slot))
		_check(battle.sim.command_log.size() == before_move + 1 and latest.kind == "move" and latest.ids.size() == 2 and actual_slots and absf(angle_difference(deg_to_rad(latest.args.facing_deg), float(battle.sector_groups[3].heading))) < 0.001, "map issues one main move and preserves POC group slots and facing")
		await _capture("24-group-move")
		var pending: Array = [first.has_move, second.has_move, first.move_to, second.move_to]
		battle.set_sector_overview(false)
		battle.rig.advance(0.33)
		await _frames()
		_check(battle.same_sel([first, second]) and pending == [first.has_move, second.has_move, first.move_to, second.move_to], "view transition preserves group and active destinations")
		await _capture("25-group-move-3d")
		battle.set_sector_overview(true)
		battle.rig.advance(0.33)
		if deck.undo_bar.visible:
			deck.undo_bar.undo()
	var gather := _find_button(battle, "그룹 집결")
	if _check(gather != null, "POC group gather control is available"):
		var gather_point := _free_move_point(battle)
		if gather_point.is_finite():
			_click(gather.get_global_rect().get_center())
			await _frames()
			_check(battle.sector_controls.order_mode == "gather", "group gather waits for a map destination")
			await _capture("38-group-gather-targeting")
			var before_gather: int = battle.sim.command_log.size()
			_click(gather_point)
			await _frames()
			_check(battle.sim.command_log.size() == before_gather + 1 and battle.sim.command_log.back().ids.size() == 2, "group gather submits one move for both members")
			await _capture("39-group-gather")
			if deck.undo_bar.visible:
				deck.undo_bar.undo()
	var release := _find_button(battle, "그룹 해제")
	if release:
		_click(release.get_global_rect().get_center())
	await _frames()
	_check(battle.group_fleets(3).is_empty(), "map group can be released")
	await _capture("08-group-released")
	battle.selected.assign([first, second])
	battle.store_sector_group()
	_key(KEY_3, true)
	_check(battle.sector_groups.has(3), "reassigning the same members retains the sector group")
	battle.selected.assign([second])
	_key(KEY_3, true)
	_check(not battle.sector_groups.has(3) and battle.group_fleets(3) == [second], "overwriting a group number drops the old formation and heading")
	battle.groups.erase(3)

	var strip: Control = deck.strip
	_click(strip.get_global_rect().position + strip.cell_rect(0).get_center())
	await _frames()
	_check(battle.selected == [second], "main lower fleet card selects the same map fleet")
	await _capture("09-panel-selection")
	var ui_point: Vector2 = deck.cmd_panel.get_global_rect().position + Vector2(8, 8)
	var ui_orders: int = battle.sim.command_log.size()
	var ui_zoom: float = battle.cam_z
	_mouse(MOUSE_BUTTON_WHEEL_UP, ui_point, true)
	_mouse(MOUSE_BUTTON_WHEEL_UP, ui_point, false)
	await _frames()
	_check(battle.sim.command_log.size() == ui_orders and is_equal_approx(ui_zoom, battle.cam_z), "wheel over lower panel leaves map camera and orders alone")
	await _capture("32-panel-input-boundary")
	battle.cam_pos = second.pos
	battle.rig.update()
	var orders: int = battle.sim.command_log.size()
	var previous = battle.sim.st.by_id(second.id)
	var previous_move: Array = [previous.has_move, previous.move_to]
	var dest := _free_move_point(battle)
	if _check(dest.is_finite(), "reachable ground target is visible"):
		_click(dest, MOUSE_BUTTON_RIGHT)
	await _frames()
	var actual: Dictionary = battle.sim.command_log.back()
	_check(battle.sim.command_log.size() == orders + 1 and actual.kind == "move" and actual.point.distance_to(battle.s2w(dest)) < 0.1, "right click issues one move to the exact free-space destination")
	await _capture("10-map-move-order")
	if _check(deck.undo_bar.visible, "main lower undo panel appears"):
		var undo: Button = deck.undo_bar._btn
		_click(undo.get_global_rect().get_center())
		await _frames()
		var restored = battle.sim.st.by_id(second.id)
		_check([restored.has_move, restored.move_to] == previous_move and not deck.undo_bar.visible, "lower undo panel restores the previous map route")
		await _capture("20-panel-undo")
	var heading_order: int = battle.sim.command_log.size()
	dest = _free_move_point(battle)
	if dest.is_finite():
		_mouse(MOUSE_BUTTON_RIGHT, dest, true)
		var heading := InputEventMouseMotion.new()
		heading.position = dest + Vector2(7, 0)
		heading.relative = Vector2(7, 0)
		heading.button_mask = MOUSE_BUTTON_MASK_RIGHT
		root.push_input(heading, true)
		_check(battle.presentation.touch.face_preview.is_empty(), "right drag ignores movement under eight pixels")
		heading.position += Vector2.RIGHT
		heading.relative = Vector2.RIGHT
		root.push_input(heading, true)
		_check(not battle.presentation.touch.face_preview.is_empty(), "eight pixels starts the direction preview")
		heading.position = dest + Vector2(42, -36)
		heading.relative = Vector2(34, -36)
		root.push_input(heading, true)
		await _frames()
		_check(not battle.presentation.touch.face_preview.is_empty(), "right drag shows direction preview")
		await _capture("26-direction-preview")
		_mouse(MOUSE_BUTTON_RIGHT, heading.position, false)
		await _frames()
		_check(battle.sim.command_log.size() == heading_order + 1 and battle.sim.command_log.back().args.has("facing_deg"), "one move-and-face order reaches main")
		await _capture("27-direction-order")
		var heading_target: Vector2 = battle.sim.st.by_id(second.id).move_to
		_key(KEY_ESCAPE)
		_check(battle.selected.is_empty() and battle.sim.st.by_id(second.id).has_move and battle.sim.st.by_id(second.id).move_to == heading_target, "Escape clears map selection and preserves its running move")
		_click(battle.w2s(second.pos))
	_click(detail.get_global_rect().get_center())
	await _frames(5)
	_check(not battle.rig.overview and battle.view3d.terrain.visible and battle.selected == [second], "3D switch retains selection")
	_check(battle.view3d.navigation_blockers.visible
		and battle.view3d.navigation_blockers.mesh == blocked_mesh,
		"camera zoom and the 3D switch preserve the same blocker geometry")
	await _capture("04-sector-3d")
	battle.cam_pos = second.pos
	battle.cam_z = battle.rig.zoom_for_span(battle.rig.DETAIL_SPAN)
	battle.rig.update()
	await _frames(5)
	var renderer = battle.presentation.renderer
	_check(not renderer._sector_models.is_empty() and renderer._sector_models.values().all(func(hull): return hull is Mesh), "3D zoom loads the worktree hulls")
	await _capture("11-3d-hulls")
	var fleet_visual = renderer.vis[second.id]
	var model_scale := SectorMap.model_scale(battle.field())
	_check(fleet_visual.slots.size() == int(second.max_ships) and fleet_visual.alive_n == ceili(second.ships), "3D hull slots and live visuals follow the actual fleet count")
	_check(fleet_visual.slots.all(func(slot):
		return is_equal_approx(slot.half_len * 2.0, renderer.POC_LENGTHS[slot.hull] * 1.6 * model_scale)), "displayed hulls match POC length relative to the map")
	var standard_renderer := FleetRenderer.new()
	for id in SectorFormation.POLICY.ids:
		var kind: int = BattleRules.FORM_SHAPE[int(id.get_slice("-", 1)) - 1]
		var original := standard_renderer.formation_points(kind, 74)
		var packed: Array = renderer.formation_points(kind, 74)
		_check(packed.size() == original.size() and _has_compact_slots(original, packed, model_scale),
			"sector formation %s tightens horizontal slots and preserves vertical spacing" % id)
	standard_renderer.free()
	var before: Vector2 = battle.rig.orbit
	var pivot := root.get_visible_rect().get_center() + Vector2(0, -160)
	_mouse(MOUSE_BUTTON_LEFT, pivot, true, false, true)
	var motion := InputEventMouseMotion.new()
	motion.position = pivot + Vector2(110, 90)
	motion.relative = Vector2(110, 90)
	motion.ctrl_pressed = true
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(motion, true)
	_mouse(MOUSE_BUTTON_LEFT, motion.position, false, false, true)
	await _frames()
	_check(battle.rig.orbit != before, "Ctrl drag orbits the 3D map")
	await _capture("12-3d-orbit")
	var camera_orders: int = battle.sim.command_log.size()
	_key(KEY_C)
	_check(battle.rig.orbit == Vector2.ZERO, "C resets orbit without issuing a combat order")
	_key(KEY_1)
	battle.rig.advance(0.33)
	var overview_zoom: float = battle.cam_z
	_check(battle.rig.overview and battle.rig.roster_count() == 0, "1 displays the map overview with compact markers")
	_key(KEY_2)
	battle.rig.advance(0.33)
	_check(battle.rig.overview and battle.cam_z < overview_zoom and battle.rig.roster_count() > 0, "2 displays intermediate map with progressive hull thumbnails")
	await _capture("58-camera-intermediate")
	_key(KEY_3)
	battle.rig.advance(0.16)
	_check(battle.rig.detail_blend > 0.0 and battle.rig.detail_blend < 1.0, "3 blends the overview and 3D camera")
	await _capture("59-camera-transition")
	battle.rig.advance(0.33)
	_check(not battle.rig.overview and battle.cam_pos.distance_to(second.pos) < 0.01, "3 focuses the selected fleet in 3D")
	await _capture("60-camera-detail")
	battle.rig.orbit = Vector2(0.65, 0.42)
	battle.rig.update()
	await _capture("63-camera-above")
	battle.rig.orbit = Vector2(1.30, -0.54)
	battle.rig.update()
	await _capture("64-camera-below")
	_key(KEY_C)
	var detail_zoom: float = battle.cam_z
	_key(KEY_4)
	battle.rig.advance(0.33)
	_check(battle.cam_z < detail_zoom and battle.sim.command_log.size() == camera_orders and battle.selected == [second], "4 approaches the selected fleet without affecting orders")
	await _capture("61-camera-closest")
	var boundary: float = battle.rig.zoom_for_span(battle.rig.TILT_SPAN)
	for i in 9:
		_key(KEY_MINUS)
	battle.rig.advance(0.33)
	_check(battle.rig.overview and battle.cam_z > boundary, "minus zooms out across the 3D-to-2D threshold")
	for i in 3:
		_key(KEY_EQUAL)
	battle.rig.advance(0.33)
	_check(not battle.rig.overview and battle.cam_z <= boundary, "plus zooms in across the 2D-to-3D threshold")
	battle.set_sector_overview(true)
	battle.rig.advance(0.33)
	battle.cam_z = boundary * 1.10
	battle.rig.update()
	var anchor := root.get_visible_rect().get_center() + Vector2(100, 35)
	var ground: Vector2 = battle.s2w(anchor)
	_mouse(MOUSE_BUTTON_WHEEL_UP, anchor, true)
	_mouse(MOUSE_BUTTON_WHEEL_UP, anchor, false)
	await _frames()
	_check(not battle.rig.overview and battle.cam_z < boundary and battle.s2w(anchor).distance_to(ground) < 2.0, "wheel zoom crosses into 3D around the pointer")
	await _capture("18-anchor-zoom")
	var from := root.get_visible_rect().get_center() + Vector2(-80, -90)
	var to := from + Vector2(-90, 0)
	var old_center: Vector2 = battle.cam_pos
	_mouse(MOUSE_BUTTON_MIDDLE, from, true)
	var pan := InputEventMouseMotion.new()
	pan.position = to
	pan.relative = to - from
	pan.button_mask = MOUSE_BUTTON_MASK_MIDDLE
	root.push_input(pan, true)
	_mouse(MOUSE_BUTTON_MIDDLE, to, false)
	await _frames()
	_check(battle.cam_pos.distance_to(old_center) > battle.cam_z * 40.0, "middle mouse drags the sector camera")
	await _capture("21-sector-pan")

	await _record_clip(battle)
	await _fighter(battle)
	deck.to_title()
	await _frames(6)
	_check(current_scene.scene_file_path == ENTRY, "main deck returns to home")
	await _capture("05-returned-home")
	var original := _find_button(current_scene, "적벽대전 시작")
	if original:
		original.pressed.emit()
		await _frames()
	var entry = current_scene
	_check(entry.screen.flow.state == entry.screen.Flow.State.STORY, "original Red Cliffs menu still opens its story")
	await _capture("22-original-menu")
	await create_timer(0.30).timeout
	var back := _find_button(entry, "뒤로 가기")
	if back:
		back.pressed.emit()
	await create_timer(0.30).timeout
	_check(entry.screen.flow.state == entry.screen.Flow.State.SELECT, "original story still returns to home selection")
	menu = _find_button(current_scene, "적벽대전 3D")
	if menu:
		menu.pressed.emit()
		await _frames(7)
	if _check(current_scene.scene_file_path == SECTOR and current_scene.G.state == "brief" and current_scene.selected.is_empty(), "home re-entry starts a fresh battle"):
		await _capture("17-reentry")
		_capture_result(current_scene)
		await _frames(5)
		await _capture("29-battle-result")
	if current_scene != null and current_scene.scene_file_path == SECTOR:
		var audio_release := preload("res://tests/lib/headless_audio_shutdown.gd")
		_check(await audio_release.release(self, current_scene), "battle audio and scene release")
	quit(0 if failures == 0 else 1)

func _check_sector_hex(battle: Node) -> void:
	const CombatHex := preload("res://scripts/sector/sector_combat_hex.gd")
	var full_zoom: float = battle.cam_z
	var full_result := _hex_combat_probe(battle.sim)
	var fleet_state: FleetState = battle.sim.st.flag(0)
	var fleet_position := fleet_state.pos
	var grid_scale: float = battle.sector_overlay.hex_scale()
	var grid := BattleCommands.HexRules
	var fleet_view = battle.by_id(fleet_state.id)
	var cell := grid.cell(fleet_position / grid_scale)
	var cell_center := grid.center(cell) * grid_scale
	_check(is_equal_approx(grid.WIDTH * grid_scale, CombatHex.CELL_DISTANCE)
		and CombatHex.cell(fleet_position) == cell, "2D visible hexes use the same spacing and coordinates as combat range cells")
	_check(full_result.size() == 8 and full_result.all(func(entry): return entry), "2D limits all weapons to one hex and preserves three detection cases")
	var tested_zooms: Array[float] = []
	var markers_fit := true
	var fleet_stays_in_cell := true
	var combat_unchanged := true
	var marker_ratio_fixed := true
	var roster_counts: Array[int] = []
	var near_2d: float = battle.rig.zoom_for_span(battle.rig.TILT_SPAN) * 1.08
	for factor: float in [1.0, 0.68, 0.58, near_2d / (full_zoom * 0.68 * 0.58), 2.0, full_zoom / near_2d]:
		battle.sector_controls._zoom_map(battle.w2s(cell_center), factor)
		tested_zooms.append(battle.cam_z)
		var area: Rect2 = battle.sector_overlay.fleet_area(fleet_view)
		var displayed_position: Vector2 = battle.s2w(area.get_center())
		fleet_stays_in_cell = fleet_stays_in_cell and fleet_state.pos == fleet_position and displayed_position.distance_to(cell_center) < 0.05
		fleet_stays_in_cell = fleet_stays_in_cell and is_equal_approx(battle.sector_overlay.hex_scale(), grid_scale)
		var roster: int = battle.rig.roster_count()
		roster_counts.append(roster)
		var radius: float = battle.sector_overlay.fleet_marker.marker_radius(battle.sector_overlay._map_marker_scale(roster), roster)
		var cell_width: float = grid.WIDTH * grid_scale / battle.cam_z
		marker_ratio_fixed = marker_ratio_fixed and is_equal_approx(radius * 2.0 / cell_width, 0.60)
		for corner: Vector2 in [Vector2(-radius, -radius), Vector2(radius, -radius), Vector2(-radius, radius), Vector2(radius, radius)]:
			var world_corner: Vector2 = battle.s2w(area.get_center() + corner)
			markers_fit = markers_fit and grid.cell(world_corner / grid_scale) == cell
		combat_unchanged = combat_unchanged and _hex_combat_probe(battle.sim) == full_result
	_check(tested_zooms.min() < full_zoom and is_equal_approx(tested_zooms.back(), full_zoom) and combat_unchanged,
		"2D combat and detection hex limits are independent of zoom in and out")
	_check(fleet_stays_in_cell and markers_fit, "2D fleet display and selection square fit the same world hex across zooms")
	_check(marker_ratio_fixed and tested_zooms.min() <= near_2d * 1.01,
		"2D hex fleet image keeps the same width ratio from overview to close zoom and back")
	_check(roster_counts.front() == 0 and roster_counts.max() == 8 and roster_counts.back() == 0,
		"2D hex fleet image adds representative hulls on zoom in and removes them on zoom out")
	battle.show_sector_extent()
	await _frames()
	var checkbox: CheckBox = battle.sector_controls.hex_lines_checkbox
	_check(checkbox.is_visible_in_tree() and checkbox.button_pressed and battle.sector_hex_lines_visible(),
		"2D grid-lines checkbox starts checked")
	_click(checkbox.get_global_rect().get_center())
	await _frames()
	_check(not checkbox.button_pressed and not battle.sector_hex_lines_visible()
		and battle.sector_hex_active() and battle.sim.sector_hex_ranges, "hiding lines leaves 2D hex ranges active")
	await _capture("79-2d-hex-lines-hidden")
	var hex := BattleCommands.HexRules
	var fleet = battle.alive(0)[0]
	var state: FleetState = battle.sim.st.by_id(fleet.id)
	var original_move: Vector2 = state.move_to
	var selection: Array = battle.selected.duplicate()
	battle.selected.assign([fleet])
	var origin: Vector2 = fleet.pos
	var scale: float = battle.sector_overlay.hex_scale()
	var initial_width: float = hex.WIDTH * scale / battle.cam_z
	var destination := Vector2.INF
	var start := hex.cell(origin / scale)
	for direction in hex.NEIGHBORS:
		var center: Vector2 = hex.center(start + direction * 5) * scale
		var point := center + Vector2(2, -1)
		var on_screen: Vector2 = battle.w2s(point)
		if root.get_visible_rect().grow(-80).has_point(on_screen) and not battle.sector_controls._over_hud(on_screen) and battle._hit_fleet(on_screen) == null:
			if battle.sim.terrain.can_traverse(origin, center):
				destination = point
				break
	var reachable := _check(destination.is_finite(), "2D has a clear, off-center destination across several cells")
	_click(checkbox.get_global_rect().get_center())
	await _frames()
	_check(checkbox.button_pressed and battle.sector_hex_lines_visible(), "checking the box restores the grid lines")
	if reachable:
		var before: int = battle.sim.command_log.size()
		var center: Vector2 = hex.center(hex.cell(destination / scale)) * scale
		_click(battle.w2s(destination), MOUSE_BUTTON_RIGHT)
		var command: Dictionary = battle.sim.command_log.back()
		_check(battle.sim.command_log.size() == before + 1 and command.kind == "move" and command.point.distance_to(center) < 0.05
			and state.has_move and state.move_to.distance_to(center) < 0.05 and battle.marker.pos == command.point and state.route.is_empty(),
			"2D right click places the direct destination and its marker at the clicked hex center")
	await _capture("74-sector-hex")
	var logged: int = battle.sim.command_log.size()
	var pending_destination := state.move_to
	battle.order_move(Vector2(-900, -900))
	_check(battle.sim.command_log.size() == logged and state.move_to == pending_destination, "2D rejects a destination outside the navigable field")
	battle.show_sector_detail()
	battle.rig.advance(0.33)
	await _frames()
	_key(KEY_F8)
	_check(not battle.sim.sector_hex_ranges and is_equal_approx(state.ranges.get("line_fire", 0.0), 64.8)
		and not battle.cmds.hex_destinations and not battle.sector_controls.hex_button.visible and not checkbox.visible and state.move_to == pending_destination,
		"3D hides hex controls and preserves an existing move")
	_check(not battle.view3d.map.visible and battle.view3d.terrain.visible, "3D replaces the live 2D map with terrain")
	await _capture("75-sector-3d-background")
	battle.show_sector_intermediate()
	battle.rig.advance(0.33)
	await _frames()
	var map = battle.view3d.map
	_check(map.visible and map.zoom > 0.65 and map.get_parent() == battle.sector_overlay,
		"zoomed 2D map draws at the live scale on the canvas")
	_check(not battle.cmds.hex_destinations and battle.sim.sector_hex_ranges
		and is_equal_approx(state.ranges.get("line_fire", 0.0), 24.0), "2D restores its hex setting and weapon range")
	var detail_width: float = hex.WIDTH * battle.sector_overlay.hex_scale() / battle.cam_z
	_check(detail_width > initial_width and is_equal_approx(battle.sector_overlay.hex_scale(), scale),
		"2D hex grows on screen while keeping its world width")
	await _capture("76-sector-live-2d")
	battle.cam_pos = SectorMap.to_battle(SectorMap.RELOCATED_SYSTEMS["SYS 05"], battle.field())
	battle.rig.clamp_cam()
	battle.toggle_sector_hex()
	await _frames()
	await _capture("77-sector-system-detail")
	battle.toggle_sector_hex()
	battle.sim.issue(BattleSim.command(0, [fleet.id], "stop"))
	state.move_to = original_move
	battle._pump()
	battle.selected.assign(selection)
	battle.marker.clear()
	battle.show_sector_extent()
	await _frames()

func _hex_combat_probe(sim: BattleSim) -> Array[bool]:
	const Rules := preload("res://scripts/sector/sector_combat_hex.gd")
	var results: Array[bool] = []
	var target := sim.st.flag(1)
	var original_target := target.pos
	var stored: Dictionary = sim.detect.contacts[0].get(target.id, {})
	sim.detect.contacts[0].erase(target.id)
	var origin := Rules.Grid.center(Vector2i(8, 8)) * (Rules.CELL_DISTANCE / Rules.Grid.WIDTH)
	var ally_fleets := sim.st.fleets.filter(func(fleet): return fleet.side == 0)
	var expected := {"line_fire": 1, "intercept": 1, "torpedo": 1, "artillery": 1, "fighter": 1}
	for category in expected:
		var sources := ally_fleets.filter(func(fleet): return not sim.salvo.platforms(fleet, category).is_empty())
		var source: FleetState = ally_fleets.front() if sources.is_empty() else sources.front()
		var original_equipment := source.equip
		if sources.is_empty() and category == "torpedo":
			source.equip = "FAST-EQ-TORPEDO"
		var original_position := source.pos
		var original_heading := source.heading
		source.pos = origin
		source.heading = 0.0
		var cells: int = expected[category]
		target.pos = origin + Vector2.RIGHT * (cells * Rules.CELL_DISTANCE)
		var accepted := not sim.salvo.qualifying(source, category, target).is_empty()
		target.pos += Vector2.RIGHT * Rules.CELL_DISTANCE
		results.append(accepted and sim.salvo.qualifying(source, category, target).is_empty())
		source.pos = original_position
		source.heading = original_heading
		source.equip = original_equipment
	for support in ["ordinary", "equipped", "skill"]:
		var source: FleetState = ally_fleets.front()
		var original_position := source.pos
		var original_equipment := source.equip
		var original_stages := source.stages
		var original_fx := source.fx
		source.stages = original_stages.duplicate()
		source.stages.erase("SHP-06")
		source.equip = "FAST-EQ-RECON" if support == "equipped" else ""
		if support == "skill":
			source.fx = [{"e": {"reveal_radius": 168, "reveal_orders": true}}]
		source.pos = origin
		var cells := 2 if support == "ordinary" else 3
		target.pos = origin + Vector2.RIGHT * (cells * Rules.CELL_DISTANCE)
		var accepted := sim.detect.in_view(source, target)
		if support == "skill":
			accepted = accepted and sim.skills.reveals(source.side, target) and sim.skills.reveals(source.side, target, true)
		target.pos += Vector2.RIGHT * Rules.CELL_DISTANCE
		results.append(accepted and not sim.detect.in_view(source, target) and sim.detect.score(1000, source, target) < 0
			and (support != "skill" or not sim.skills.reveals(source.side, target, true)))
		source.pos = original_position
		source.stages = original_stages
		source.equip = original_equipment
		source.fx = original_fx
	target.pos = original_target
	if not stored.is_empty():
		sim.detect.contacts[0][target.id] = stored
	return results

func _check_hex_weapon_roles(sim: BattleSim) -> void:
	var baseline: Dictionary = sim.salvo.C.weapons.duplicate(true)
	var original_hold: float = sim.rs.rt("range_band_hold.engagement_distance")
	sim.set_sector_hex_ranges(true)
	var weapons: Dictionary = sim.salvo.C.weapons
	_check(weapons.intercept.base_damage == 100 and weapons.intercept.shot.energy < weapons.line_fire.shot.energy
		and weapons.line_fire.base_damage > weapons.intercept.base_damage and weapons.artillery.base_accuracy_bp == 9000
		and weapons.fighter.base_damage > weapons.line_fire.base_damage, "hex weapon stats support rail sustained fire, heavy laser, precision missiles and fighter damage")
	_check(float(sim.rs.rt("range_band_hold.engagement_distance")) < 24.0 and float(sim.cai.A.factions.cao_cao.standoff) < 24.0,
		"hex AI closes far enough for the one-cell weapon range")
	var source := sim.st.flag(0)
	var target := sim.st.flag(1)
	var outgoing := {"src": source, "tgt": target, "cat": "fighter", "n": 4.0, "dmg": 180.0, "hit": true,
		"acc": 7000, "band": "engagement", "wband": "engagement", "sector": "front", "eid": sim.st.new_event_id()}
	var incoming := {"src": target, "tgt": source, "cat": "fighter", "n": 2.0, "dmg": 180.0, "hit": true,
		"acc": 7000, "band": "engagement", "wband": "engagement", "sector": "front", "eid": sim.st.new_event_id()}
	var source_hull := source.hull
	var target_hull := target.hull
	var volleys: Array[Dictionary] = [outgoing, incoming]
	sim.salvo._resolve_volley(volleys)
	_check(not incoming.hit and incoming.dmg == 0.0 and source.hull == source_hull
		and outgoing.hit and outgoing.dmg == 90.0 and target.hull < target_hull, "mutual fighter sorties suppress the enemy strike and apply surviving fighter damage")
	sim.set_sector_hex_ranges(false)
	_check(sim.salvo.C.weapons == baseline and is_equal_approx(float(sim.rs.rt("range_band_hold.engagement_distance")), original_hold),
		"switching out of hex combat restores the 3D weapon and AI distance rules")

func _check_close_approach(sim: BattleSim) -> void:
	var source := sim.st.flag(0)
	var target := sim.st.flag(1)
	var engagement_origin := source.pos
	source.heading = 0.0
	target.pos = engagement_origin + Vector2(47, 0)
	target.wait = 0
	sim.st.ai_timer = 999999
	sim.detect.contacts[0][target.id] = {"state": "confirmed", "pos": target.pos, "seen": 0, "conf_bp": 10000, "err_r": 0.0}
	var destination := engagement_origin + Vector2(26, 0)
	sim.issue(BattleSim.command(0, [source.id], "move", -1, destination))
	for tick in 15:
		sim.step()
		if source.pos.distance_to(target.pos) < 35.0:
			break
	_check(source.pos.distance_to(target.pos) < 35.0, "direct map move closes past the 44-unit AI engagement distance")
	source.control = "delegate"
	source.has_move = true
	source.pos = engagement_origin + Vector2(16, 0)
	_check(sim._hold_blocker(source, engagement_origin + Vector2(14, 0)).is_finite(), "delegated movement still respects the engagement distance")
	var recorded_position := Vector2(528.774, 573.728)
	var recorded_destination := Vector2(539.402, 572.451)
	var recorded_facing := -34.472
	source.pos = recorded_position
	source.heading = deg_to_rad(-26.8)
	target.pos = recorded_destination + Vector2(4, 45)
	sim.detect.contacts[0][target.id] = {"state": "confirmed", "pos": target.pos, "seen": sim.st.tick, "conf_bp": 10000, "err_r": 0.0}
	sim.issue(BattleSim.command(0, [source.id], "move", -1, recorded_destination, {"facing_deg": recorded_facing}))
	for tick in 40:
		sim.step()
	_check(not source.has_move and source.pos.distance_to(recorded_destination) < 0.1,
		"short drag reaches the destination recorded in the live trace")
	_check(absf(angle_difference(source.heading, deg_to_rad(recorded_facing))) < deg_to_rad(1.0)
		and sim.has_ordered_heading(source.id), "short drag preserves the ordered heading with an enemy nearby")
	sim.issue(BattleSim.command(0, [source.id], "move", -1, recorded_position))
	_check(not sim.has_ordered_heading(source.id), "a new move without facing clears the prior direction lock")

func _record_clip(battle: Node) -> void:
	var button := battle.sector_controls.get_node("RecordingToggle") as Button
	var recorder := battle.sector_controls.get_node("ScreenRecorder") as ScreenRecorder
	_check(button.is_visible_in_tree() and button.text == "● 녹화 시작" and battle.sector_controls.get_node("RecordingFolder").is_visible_in_tree(), "recording controls are available in the battle")
	if capture_directory.is_empty() or DisplayServer.get_name() == "headless" or ScreenRecorder._find_ffmpeg().is_empty():
		return
	_click(button.get_global_rect().get_center())
	await _frames()
	_check(recorder.state == ScreenRecorder.State.RECORDING and button.text == "■ 녹화 중지", "recording button starts an MP4")
	await _capture("71-recording-active")
	var selected_zoom: float = battle.cam_z
	_key(KEY_2)
	await create_timer(0.55).timeout
	_key(KEY_3)
	await create_timer(0.75).timeout
	_click(button.get_global_rect().get_center())
	await _frames()
	var deadline := Time.get_ticks_msec() + 18000
	while recorder.state != ScreenRecorder.State.IDLE and Time.get_ticks_msec() < deadline:
		await process_frame
	if _check(not recorder.last_clip.is_empty() and FileAccess.file_exists(recorder.last_clip), "recording button saves a playable MP4 file"):
		var copy := capture_directory.path_join("72-battle-recording.mp4")
		_check(DirAccess.copy_absolute(recorder.last_clip, copy) == OK, "recording evidence copied")
	await _capture("73-recording-saved")
	battle.cam_z = selected_zoom
	battle.rig.update()

func _has_compact_slots(original: Array, packed: Array, map_scale: float) -> bool:
	for i in original.size():
		var expected: Vector3 = original[i] * Vector3(0.32 / CameraRig.S, 8.0, 0.384 / CameraRig.S) * map_scale
		if not expected.is_equal_approx(packed[i]):
			return false
	return true

func _map_covers_viewport(battle: Node) -> bool:
	var view := root.get_visible_rect()
	var half: Vector2 = view.size * battle.cam_z * 0.5
	var low: Vector2 = battle.cam_pos - half
	var high: Vector2 = battle.cam_pos + half
	var field: Vector2 = battle.field()
	return low.x >= -0.01 and low.y >= -0.01 and high.x <= field.x + 0.01 and high.y <= field.y + 0.01

func _capture_result(battle: Node) -> void:
	battle.presentation.hud.begin_battle()
	battle.set_process(false)
	var sim: BattleSim = battle.sim
	sim.debug_damage(sim.st.flag(1).id, sim.st.flag(0).id, 10000000.0)
	for i in sim.victory.period:
		sim.step()
	battle._pump()
	battle._show_end()
	_check(battle.G.state == "end" and sim.st.end_reason == "liu_flagship_lost" and not sim.st.win, "main settlement reaches the product result screen")

func _free_move_point(battle: Node) -> Vector2:
	var selection: Array = battle.my_sel()
	var viewport := root.get_visible_rect()
	var safe := Rect2(viewport.size * Vector2(0.24, 0.20), viewport.size * Vector2(0.48, 0.48))
	var center: Vector2 = battle.w2s(selection.back().pos)
	var edge: float = battle.sim.R.edge
	var bounds := Rect2(Vector2.ONE * edge, battle.field() - Vector2.ONE * edge * 2.0)
	for offset in [Vector2(127, -83), Vector2(173, -116), Vector2(68, -164), Vector2(190, 23), Vector2(44, -217), Vector2(105, -190)]:
		var point: Vector2 = center + offset
		if safe.has_point(point) and bounds.has_point(battle.s2w(point)) and battle._hit_fleet(point) == null and not battle.sector_controls._over_hud(point):
			return point
	return Vector2.INF

func _fighter(battle: Node) -> void:
	# Set up a controlled contact in the real scenario so one manual salvo can be counted.
	var sim: BattleSim = battle.sim
	var carriers := sim.st.fleets.filter(func(f): return f.side == 0 and not sim.salvo.platforms(f, "fighter").is_empty())
	var enemies := sim.st.fleets.filter(func(f): return f.side == 1)
	if not _check(not carriers.is_empty() and not enemies.is_empty(), "scenario has carrier and opposition"):
		return
	var source: FleetState = carriers[0]
	var enemy: FleetState = enemies[0]
	var other: FleetState = enemies[1]
	sim.st.ai_timer = 999999
	source.pos = Vector2(760, 655)
	enemy.pos = source.pos + Vector2(46, 0)
	other.pos = source.pos + Vector2(50, 100)
	source.heading = (enemy.pos - source.pos).angle()
	var contact_pos := enemy.pos
	enemy.pos = source.pos + Vector2(sim.detect.view_range(source) + 1.0, 0)
	_check(sim.detect.score(1000, source, enemy) < int(sim.detect.D.estimated)
		and not sim.detect.in_view(source, enemy), "strong sensors and formation width cannot detect past the sector range")
	enemy.pos = source.pos + Vector2(150, 0)
	_check(sim.salvo.qualifying(source, "line_fire", enemy).is_empty()
		and sim.salvo.qualifying(source, "fighter", enemy).is_empty(), "visible coordinates beyond weapon range cannot trigger attacks")
	enemy.pos = contact_pos
	for f in sim.st.fleets:
		f.has_move = false
		for cat in f.next_fire:
			f.next_fire[cat] = 999990
	var contacts: Dictionary = sim.detect.contacts[0]
	for tgt in [enemy, other]:
		contacts[tgt.id] = {"pos": tgt.pos, "state": "confirmed", "seen": 0, "conf_bp": 10000, "err_r": 0.0}
	battle._pump()
	battle.vm.interpolate(1.0)
	battle.selected.assign([battle.by_id(source.id)])
	battle.cam_pos = (source.pos + enemy.pos) * 0.5
	battle.cam_z = 0.26
	battle.set_sector_overview(true)
	battle.rig.advance(0.33)
	battle.presentation.hud._set_tab(2)
	await _frames(3)
	_check(battle.presentation.hud.cmd_buttons.all(func(b): return b.cmd.id != "counter_launch"), "weapon tab exposes no repeat/counter mode")
	var normal_attack := _find_button(battle, "공격 지정")
	if _check(normal_attack != null, "POC normal attack control is available"):
		var before_attack := sim.command_log.size()
		_click(normal_attack.get_global_rect().get_center())
		_click(battle.w2s(enemy.pos))
		await _frames()
		_check(battle.sector_controls.order_mode == "attack_confirm" and sim.command_log.size() == before_attack, "attack target waits for POC confirmation")
		await _capture("40-attack-confirmation")
		_key(KEY_ESCAPE)
		await _frames()
		_check(sim.command_log.size() == before_attack and battle.sector_controls.order_mode.is_empty(), "normal attack cancel issues no order")
		_click(normal_attack.get_global_rect().get_center())
		_click(battle.w2s(enemy.pos))
		await _frames()
		var confirm: Button = battle.sector_controls.confirm_button
		if confirm.is_visible_in_tree():
			_click(confirm.get_global_rect().get_center())
			await _frames()
		_check(sim.command_log.size() == before_attack + 1 and sim.command_log.back().kind == "attack" and sim.command_log.back().target_id == enemy.id, "one confirmed attack uses the main target command")
		await _capture("41-normal-attack")
	var before := sim.command_log.size()
	_key(KEY_F)
	await _frames()
	_check(battle.sector_controls.fighter_sources == [source.id], "fighter shortcut opens target selection")
	await _capture("13-fighter-targeting")
	_click(battle.w2s(source.pos))
	await _frames()
	_check(sim.command_log.size() == before and battle.sector_controls.fighter_sources == [source.id], "friendly target is rejected without spending the order")
	await _capture("28-fighter-target-rejected")
	_key(KEY_ESCAPE)
	await _frames()
	_check(battle.sector_controls.fighter_sources.is_empty() and sim.command_log.size() == before, "cancel issues no fighter order")
	_key(KEY_F)
	_click(battle.w2s(enemy.pos))
	await _frames()
	if not _check(sim.command_log.size() == before + 1 and sim.command_log.back().kind == "fighter" and sim.command_log.back().target_id == enemy.id, "one explicit fighter order reaches main"):
		return
	sim.step()
	var shots := sim._events.filter(func(e): return e.kind == "salvo" and e.sq == source.id and e.value.cat == "fighter")
	if _check(shots.size() == 1 and shots[0].other == enemy.id, "one authoritative fighter salvo hits the designated contact"):
		battle._pump()
		var effects: Array = battle.sector_overlay.events.filter(func(e): return e.cat == "fighter")
		if _check(effects.size() == 1, "battle pump delivers one fighter pass to the active map"):
			# Fixed phases make capture comparisons reproducible after the real event.
			var effect: Dictionary = effects[0]
			effect.age = 0.60
			await _capture("14-fighter-pass-2d")
			battle.set_sector_overview(false)
			battle.rig.advance(0.33)
			await _frames()
			_check(battle.sector_overlay.events.filter(func(e): return e.cat == "fighter").size() == 1 and effect.age >= 0.60, "switching mid-flight keeps one advancing fighter event")
			await _capture("15-fighter-pass-3d")
			effect.age = 1.64
			await _capture("16-fighter-impact")
			var wait_started := Time.get_ticks_msec()
			while battle.sector_overlay.events.has(effect) and Time.get_ticks_msec() - wait_started < 4000:
				await process_frame
			_check(not battle.sector_overlay.events.has(effect), "fighter presentation ends after the single pass")
	for i in 3:
		sim.step()
		var repeat := sim.drain_events_for(0).any(func(e): return e.kind == "salvo" and e.sq == source.id and e.value.cat == "fighter")
		_check(not repeat, "no fighter repeat on subsequent tick")
	source.next_fire["fighter"] = sim.st.tick
	source.counter_pending = true
	var fighter_ammo: int = source.wch["fighter"]
	sim.step()
	var automatic := sim.drain_events_for(0).any(func(e): return e.kind == "salvo" and e.sq == source.id and e.value.cat == "fighter")
	_check(not automatic and source.wch["fighter"] == fighter_ammo, "ready or counter state cannot launch player fighters without an explicit order")
	sim.issue(BattleSim.command(0, [source.id], "counter_launch", -1, Vector2.ZERO, {"on": true}))
	var rejected := sim.drain_events_for(0).any(func(e): return e.kind == "rejected" and e.value == "unknown_command")
	_check(rejected and not source.counter_launch, "player cannot enable an automatic fighter order in this edition")
	source.next_fire["line_fire"] = sim.st.tick
	sim.step()
	var gunfire := sim.drain_events_for(0).filter(func(e): return e.kind == "salvo" and e.sq == source.id and e.value.cat == "line_fire")
	if _check(not gunfire.is_empty(), "main emits conventional fire in the same scenario"):
		battle._sync()
		battle.sector_overlay.events.clear()
		battle._on_event(gunfire[0])
		var gun_event: Dictionary = battle.sector_overlay.events.back()
		battle.sector_overlay.set_process(false)
		gun_event.age = 0.09
		battle.show_sector_extent()
		battle.rig.advance(0.33)
		battle.view3d.update_focus()
		battle.sector_overlay.queue_redraw()
		await _capture("62-sector-2d-salvo")
		var actual_speed: float = battle.G.speed
		var actual_slow: float = battle.G.slow
		battle.G.speed = 1.0
		battle.G.slow = 0.2
		battle.sector_overlay._process(0.05)
		_check(is_equal_approx(gun_event.age, 0.10), "normal volley follows the lower panel slow-motion factor")
		var actual_state: String = battle.G.state
		battle.G.state = "pause"
		battle.sector_overlay._process(0.05)
		_check(is_equal_approx(gun_event.age, 0.10), "pause freezes the volley without clearing it")
		battle.G.state = actual_state
		battle.G.speed = 8.0
		battle.G.slow = 1.0
		gun_event.age = 0.38
		# Exercise hit presentation even when the authoritative shot rolled a miss.
		gun_event.hit = true
		battle.sector_overlay._process(0.05)
		_check(battle.sector_overlay.events.has(gun_event) and gun_event.has("flash_age"), "high speed preserves the normal volley impact")
		await _capture("65-sector-2d-hit")
		battle.G.speed = actual_speed
		battle.G.slow = actual_slow
		gun_event.age = 0.09
		battle.cam_pos = battle.by_id(source.id).pos.lerp(battle.by_id(gun_event.target).pos, 0.5)
		battle.cam_z = 0.34
		battle.set_sector_overview(false)
		battle.rig.advance(0.33)
		battle.view3d.update_focus()
		battle.sector_overlay.queue_redraw()
		battle.sector_overlay._update_spatial_fire()
		_check(battle.sector_overlay.fire_3d.visible and battle.sector_overlay.fire_3d.battle_fx.get_surface_count() > 0, "worktree 3D fire renders the main event")
		await _capture("19-sector-3d-salvo")
		var ordinary_shots: Array = battle.sector_overlay._shots_for(gun_event)
		_check(ordinary_shots.size() > 1 and ordinary_shots[0].origin != ordinary_shots[1].origin, "normal volley uses distinct ship bows")
		if not ordinary_shots.is_empty() and gun_event.volley[0].target != null:
			var slot = gun_event.volley[0].target
			var prior: Vector3 = slot.pos
			slot.pos += Vector3(2, 0, 1)
			_check(battle.sector_overlay._shots_for(gun_event)[0].aim != ordinary_shots[0].aim, "shot follows the moving target hull through the view switch")
			slot.pos = prior
		if not capture_directory.is_empty() and DisplayServer.get_name() != "headless":
			var missile_fixture := gun_event.duplicate()
			missile_fixture.erase("volley")
			missile_fixture.cat = "artillery"
			missile_fixture.age = 0.44
			battle.sector_overlay.events.assign([missile_fixture])
			battle.sector_overlay._update_spatial_fire()
			await _capture("69-sector-3d-missile")
			missile_fixture.age = 0.75
			battle.sector_overlay._update_spatial_fire()
			await _capture("70-sector-3d-missile-impact")
			battle.sector_overlay.events.clear()
		battle.sector_overlay.set_process(true)


func _check_sector_landmarks(battle) -> void:
	var map: SectorMap = battle.view3d.map
	var landmarks: Node3D = battle.view3d.terrain.get_node("Landmarks")
	var system_names := map.systems.map(func(system: Dictionary) -> String: return system.name)
	_check(system_names == ["SYS 02", "SYS 03", "SYS 05"] and landmarks.get_child_count() == 6,
		"only the three strategic systems and three facilities share the sector layout")
	for system in map.systems:
		var center: Vector2 = system.p
		var anchor := landmarks.get_node(NodePath(system.name)) as Node3D
		_check(center == SectorMap.RELOCATED_SYSTEMS[system.name]
			and Vector2(anchor.position.x, anchor.position.z).is_equal_approx(center),
			"same strategic position in 2D and 3D for " + system.name)
		var star := anchor.get_node("Star") as MeshInstance3D
		var outer := anchor.get_node("Planet%d" % system.orbits.size()) as MeshInstance3D
		var offset := Vector2(outer.position.x, outer.position.z)
		_check(is_equal_approx(star.mesh.radius, SectorMap.STAR_RADIUS)
			and offset.is_equal_approx(SectorMap.planet_offset(system.orbits.size() - 1, system.orbits.back())),
			"shared sphere and orbit scale for " + system.name)
		var reserved: bool = map.systems.any(func(other):
			return other.name != system.name and center.distance_to(other.p) < SectorMap.SYSTEM_EXTENT * 2.0)
		_check(not reserved, "system orbit footprints are separated for " + system.name)
		if system.has("defense"):
			var dedicated := true
			var centers: PackedVector2Array = system.defense.satellites
			for i in centers.size():
				var satellite := anchor.get_node("PlanetDefense/Satellite%d" % (i + 1)) as Node3D
				var model := satellite.get_node("Model") as Node3D
				var satellite_offset: Vector2 = centers[i] - Vector2(system.defense.p)
				dedicated = dedicated and model.scene_file_path.get_file() == "ods-600-defense-satellite.glb" 					and Vector2(satellite.position.x, satellite.position.z).is_equal_approx(satellite_offset)
			_check(centers.size() == 6 and dedicated,
				"each defensive orbit uses six dedicated ODS-600 models on shared positions: " + system.name)
	for facility in SectorMap.FACILITIES:
		var point := SectorMap.to_battle(facility.p, battle.field())
		var anchor := landmarks.get_node(NodePath(facility.id)) as Node3D
		_check(Vector2(anchor.position.x, anchor.position.z).is_equal_approx(facility.p)
			and battle.sim.terrain.can_traverse(point, point),
			"facility is shared by both views and accessible from a clear lane: " + facility.id)
		var model := anchor.get_node("Model") as Node3D
		_check(not model.scene_file_path.is_empty()
			and not model.find_children("*", "MeshInstance3D", true, false).is_empty(),
			"facility instantiates its final POC model: " + facility.id)


	var relay_model := landmarks.get_node("RelayCity/Model") as Node3D
	var outpost_model := landmarks.get_node("RelayOutpost/Model") as Node3D
	_check(outpost_model.scene_file_path.get_file() == "srp-relay-outpost.glb"
		and relay_model.scene_file_path.get_file() == "oth-04.glb",
		"the outpost uses the dedicated SRP while the city keeps its own model")
	_check(is_equal_approx(_facility_plane_diameter(outpost_model), 16.0)
		and is_equal_approx(_facility_plane_diameter(relay_model), 32.0),
		"the dedicated outpost preserves a plane diameter half that of the relay city")


func _facility_plane_diameter(model: Node3D) -> float:
	var local := (model.get_parent() as Node3D).global_transform.affine_inverse()
	var bounds := AABB()
	for part: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		var mesh_bounds := (local * part.global_transform) * part.get_aabb()
		bounds = bounds.merge(mesh_bounds) if bounds.has_volume() else mesh_bounds
	return maxf(bounds.size.x, bounds.size.z)


func _check_strategic_approaches(battle) -> void:
	var map: SectorMap = battle.view3d.map
	var bounds: Vector2 = battle.field()
	var terrain: BattleTerrain = battle.sim.terrain
	var sites := SectorMap.RELOCATED_SYSTEMS.duplicate()
	for facility in SectorMap.FACILITIES:
		sites[facility.id] = facility.p
	for site_name in sites:
		var p: Vector2 = sites[site_name]
		var entries := PackedVector2Array()
		if site_name == "RelayCity":
			# The terminal is accessible directly from all three arms it serves.
			entries.append(Vector2(-500.0, map.horizontal_axis(-500.0)))
			entries.append(Vector2(500.0, map.horizontal_axis(500.0)))
			entries.append(Vector2(map.vertical_axis(620.0), 620.0))
		elif site_name == "RelayOutpost":
			entries.append(Vector2(-107.0, -137.0))
			entries.append(Vector2(620.0, map.horizontal_axis(620.0)))
			entries.append(Vector2(map.vertical_axis(450.0), 450.0))

		elif absf(p.x) > absf(p.y):
			for x in [p.x - 300.0, p.x + 300.0]:
				entries.append(Vector2(x, map.horizontal_axis(x)))
		else:
			for y in [p.y - 300.0, p.y + 300.0]:
				entries.append(Vector2(map.vertical_axis(y), y))
		var destination := SectorMap.to_battle(p, bounds)
		var passable := true
		for entry in entries:
			var origin := SectorMap.to_battle(entry, bounds)
			for target: Vector2 in [destination, battle.sector_overlay.hex_center(destination)]:
				for formation_id in SectorFormation.POLICY.ids:
					for offset in SectorFormation.group_offsets(6, formation_id,
							origin.direction_to(target).angle(), battle.sim.salvo.C.movement.bundle_gap):
						passable = passable and terrain.can_traverse(origin + offset, target + offset)
		_check(passable, "all six-fleet formations can approach " + site_name + " in free and hex map modes")

	var fortress: Vector2 = sites.Fortress
	var gate := SectorMap.to_battle(Vector2(map.vertical_axis(-780.0), -780.0), bounds)
	var inside := SectorMap.to_battle(fortress, bounds)
	var deployment_span := Vector2(bounds.x * 0.08, 0.0)
	_check(terrain.can_traverse(inside - deployment_span, inside + deployment_span)
		and not terrain.can_traverse(gate - deployment_span, gate + deployment_span)
		and terrain.can_traverse(gate, inside),
		"the fortress has room to deploy on the inner side of the northern choke point")


func _check_satellite_volley_presentation(battle) -> void:
	var overlay = battle.sector_overlay
	var target = battle.alive(0)[0]
	var origin: Vector2 = target.pos + Vector2(12.0, -9.0)
	var event := {
		"tick": 1, "sq": -1, "other": target.id, "kind": "salvo", "pos": target.pos,
		"value": {"origin": origin, "site": "fixture", "satellite": 0,
			"side": 1, "cat": "line_fire", "hit": true, "n": 1},
	}
	var previous_count: int = overlay.events.size()
	overlay.add_salvo(event)
	_check(overlay.events.size() == previous_count + 1,
		"visible defense satellite volley does not need a source fleet")
	if overlay.events.size() > previous_count:
		var salvo: Dictionary = overlay.events.pop_back()
		var shots: Array = overlay._shots_for(salvo)
		var elevation := SectorMap.SYSTEM_ELEVATION * SectorMap.model_scale(battle.field())
		_check(shots.size() == 1 and shots[0].origin.is_equal_approx(battle.w3(origin, elevation))
			and salvo.source_offset == Vector2.ZERO,
			"satellite shot originates at the modeled orbit and ignores fleet map offsets")
		var original_contact: String = target.contact
		target.contact = "lost"
		var suppressed: Array = overlay._shots_for(salvo)
		overlay.add_salvo(event)
		target.contact = original_contact
		_check(suppressed.is_empty() and overlay.events.size() == previous_count,
			"lost target suppresses new and in-flight satellite beams")
	event.other = -1
	overlay.add_salvo(event)
	_check(overlay.events.size() == previous_count,
		"fog-redacted targets receive no precise satellite beam")
