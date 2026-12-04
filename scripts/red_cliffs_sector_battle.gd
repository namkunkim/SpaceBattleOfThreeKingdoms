extends "res://scripts/FleetBattle3D.gd"

const SectorCamera := preload("res://view/sector/sector_camera.gd")
const SectorMap := preload("res://view/sector/sector_map.gd")
const SectorView := preload("res://view/sector/sector_battle_view.gd")
const SectorControls := preload("res://view/sector/sector_battle_controls.gd")
const SectorOverlay := preload("res://view/sector/sector_battle_overlay.gd")
const SectorFire := preload("res://view/sector/sector_fire_effects.gd")
const SectorFormation := preload("res://view/sector/sector_formation.gd")
const LogisticsPopup := preload("res://view/sector/sector_logistics_popup.gd")
const SectorSim := preload("res://scripts/sector/sector_battle_sim.gd")

var sector_controls: Control
var logistics_popup: PopupMenu
var _logistics_refresh_s := 0.0
var sector_overlay: Node2D
var sector_groups: Dictionary[int, Dictionary] = {}
var _synchronizing_sector_group := false
var _rejected_orders := 0

func _ready() -> void:
	rig = SectorCamera.new()
	view3d = SectorView.new()

	super._ready()
	if sim == null:
		return
	var layer := CanvasLayer.new()
	layer.layer = 3
	add_child(layer)
	sector_overlay = SectorOverlay.new()
	sector_overlay.battle = self
	var sector_fire := SectorFire.new()
	sector_fire.name = "SectorFire"
	add_child(sector_fire)
	sector_overlay.fire_3d = sector_fire
	layer.add_child(sector_overlay)
	view3d.mount_map(sector_overlay)
	sector_controls = SectorControls.new()
	layer.add_child(sector_controls)
	sector_controls.setup(self)
	if sim.operation_snapshot().get("logistics_only", false):
		logistics_popup = LogisticsPopup.new()
		layer.add_child(logistics_popup)
		logistics_popup.setup(self)

func _new_battle_sim(seed_id: int, profile: Dictionary) -> BattleSim:
	if not profile.get("rules", {}).is_empty() and profile.has("combat"):
		_extend_sector_field(profile)
		_place_fleets_in_lanes(profile)
		profile["sector_operation"] = {"logistics_only": true}
	return SectorSim.new(seed_id, BattleRules.TICK_HZ, profile)

func _extend_sector_field(profile: Dictionary) -> void:
	var previous := Vector2(float(profile.rules.world_w), float(profile.rules.world_h))
	var padding := previous * 0.5
	profile.rules.world_w = previous.x * 2.0
	profile.rules.world_h = previous.y * 2.0
	var terrain: Dictionary = profile.combat.get("terrain", {})
	for zone: Dictionary in terrain.get("zones", []):
		zone.rect[0] += padding.x
		zone.rect[1] += padding.y
	var sites: Array = profile.combat.get("supply", {}).get("bases", []) \
		+ profile.get("scenario", {}).get("escape_points", {}).values()
	for site: Dictionary in sites:
		site.position[0] += padding.x
		site.position[1] += padding.y
	# The standard sector alliance exit must lie on the open western lane.
	# Operation-specific profiles can still replace it in SectorSim.
	var exits: Dictionary = profile.get("scenario", {}).get("escape_points", {})
	if exits.has("liu_sun_alliance"):
		var exit: Dictionary = exits.liu_sun_alliance
		var bounds := Vector2(float(profile.rules.world_w), float(profile.rules.world_h))
		var map := SectorMap.new()
		var x := SectorMap.from_battle(Vector2(float(exit.position[0]), 0.0), bounds).x
		var point := SectorMap.to_battle(Vector2(x, map.horizontal_axis(x)), bounds)
		exit.position = [point.x, point.y]
		map.free()
	var movement: Dictionary = terrain.get("movement_field", {})
	if not movement.is_empty():
		var columns := int(movement.columns)
		var rows := int(movement.rows)
		var expanded_columns := columns * 2 - 1
		var expanded_rows := rows * 2 - 1
		var x_offset := columns >> 1
		var y_offset := rows >> 1
		var costs: Array = []
		costs.resize(expanded_columns * expanded_rows)
		costs.fill(BattleRules.BP)
		for y in rows:
			for x in columns:
				costs[(y + y_offset) * expanded_columns + x + x_offset] = movement.move_cost_bp[y * columns + x]
		movement.columns = expanded_columns
		movement.rows = expanded_rows
		movement.move_cost_bp = costs

func _place_fleets_in_lanes(profile: Dictionary) -> void:
	var map := SectorMap.new()
	var bounds := Vector2(float(profile.rules.world_w), float(profile.rules.world_h))
	var counts := {}
	for roster in ["ally", "foe", "reinf"]:
		for fleet: Dictionary in profile.get(roster, []):
			var faction: String = fleet.get("faction_id", "")
			var lane := "east"
			if roster == "reinf" or (roster == "foe" and float(fleet.get("wait", 0.0)) > 0.0):
				lane = "north"
			elif roster == "ally":
				lane = "south" if ScenarioRoster.FACTION_KEY.get(faction, faction) == "wu" else "west"
			var index := int(counts.get(lane, 0))
			counts[lane] = index + 1
			var rank := floori(float(index) / 2.0)
			var track := -76.0 if index % 2 == 0 else 76.0
			var point: Vector2
			if lane in ["east", "west"]:
				var x := minf(1050.0 + rank * 245.0, 2875.0) * (1.0 if lane == "east" else -1.0)
				point = Vector2(x, map.horizontal_axis(x) + track)
			else:
				var y := minf(1030.0 + rank * 145.0, 1900.0) * (1.0 if lane == "south" else -1.0)
				point = Vector2(map.vertical_axis(y) + track, y)
			var world_point := SectorMap.to_battle(point, bounds)
			fleet.x = world_point.x
			fleet.y = world_point.y
			fleet["sector_heading"] = (bounds * 0.5 - world_point).angle()
	map.free()

func uses_sector_map() -> bool:
	return true

func campaign_menu_label() -> String:
	return "홈으로"

func return_to_entry() -> Error:
	return get_tree().change_scene_to_file("res://scenes/entry/EntryBoot.tscn")

func _process(delta: float) -> void:
	var viewport_size := get_viewport().get_visible_rect().size
	if viewport_size != vsize and viewport_size.x > 0.0 and viewport_size.y > 0.0:
		var was_full: bool = is_equal_approx(rig.cam_z, rig.overview_zoom())
		var zoom: float = rig.cam_z * vsize.y / viewport_size.y
		vsize = viewport_size
		rig.vsize = viewport_size
		rig.cam_z = rig.overview_zoom() if was_full else zoom
		rig.clamp_cam()
	super._process(delta)
	if is_instance_valid(logistics_popup) and logistics_popup.visible:
		_logistics_refresh_s -= delta
		if _logistics_refresh_s <= 0.0:
			_logistics_refresh_s = 0.1
			logistics_popup.refresh_site()

func _publish_game(candidate: Dictionary, candidate_org: Dictionary) -> void:
	sector_groups.clear()
	if is_instance_valid(sector_overlay):
		sector_overlay.events.clear()
	super._publish_game(candidate, candidate_org)

func _on_event(event: Dictionary) -> void:
	super._on_event(event)
	if event.kind == "rejected":
		_rejected_orders += 1
	if event.kind == "salvo" and is_instance_valid(sector_overlay):
		sector_overlay.add_salvo(event)
	if not is_instance_valid(logistics_popup):
		return
	match event.kind:
		"sector_site_service":
			var report: Dictionary = event.value
			var fleet: BattleViewModel.FleetView = by_id(int(event.sq))
			if int(report.owner) == 0 and fleet != null:
				var site: String = str(report.site)
				var beneficiary := fleet.fname.trim_suffix(" 함대")
				add_log("%s 재고 %d회 · %s\n수리 +%d · 물자 +%d · 탄약 +%d" % [
					LogisticsPopup.SHORT_NAMES.get(site, site), report.supply, beneficiary,
					report.hull_restored, report.provisions, report.ammo], "site_service", fleet)
		"sector_site_captured":
			var site: String = str(event.value.site)
			add_log("%s · %s 소유로 이전" % [LogisticsPopup.SHORT_NAMES.get(site, site),
				"연합군" if int(event.value.owner) == 0 else "위군"], "", null)
		"sector_site_recharged":
			if int(event.value.life) == int(event.value.amount):
				var site: String = str(event.value.site)
				add_log("%s 재가동" % LogisticsPopup.SHORT_NAMES.get(site, site), "", null)

func operation_recording_metadata() -> Dictionary:
	var snapshot: Dictionary = sim.operation_snapshot()
	if not bool(snapshot.get("logistics_only", false)):
		return {}
	var metadata := {"operation": "red_cliffs_3d", "seed": snapshot.seed,
		"rules_version": snapshot.rules_version, "tick": sim.st.tick, "difficulty": difficulty,
		"camera": "2d" if rig.overview else "3d", "finished": sim.st.over}
	if sim.st.over:
		metadata["winner"] = "coalition" if sim.st.win else "wei"
		metadata["result"] = sim.st.end_reason
	return metadata


func set_sector_overview(value: bool, anchor := Vector2.INF) -> void:
	if rig.overview == value:
		rig.clamp_cam()
		return
	rig.set_mode(value, anchor)
	rig.clamp_cam()
	view3d.update_focus()

func do_cmd(id: String) -> void:
	if id != "fighter":
		super.do_cmd(id)
		return
	if G.state != "play" or placing:
		return
	var selection := my_sel()
	if selection.is_empty():
		toast("먼저 아군 함대를 선택하세요")
		return
	sector_controls.begin_fighter_targeting(selection)

func issue_fighter_once(ids: Array, target: int) -> void:
	if G.state != "play" or placing:
		return
	issue(BattleCommands.make("fighter", ids, target))
	refresh_panel()

func _map_fleets_at(point: Vector2) -> Array:
	var hud_fleet = sector_overlay.hud_fleet_at(point)
	if hud_fleet != null:
		return [hud_fleet]
	var hits: Array = []
	for f in fleets:
		if f.dead or f.contact == "lost" or camera.is_position_behind(w3(f.pos)):
			continue
		if sector_overlay.fleet_area(f).has_point(point):
			hits.append(f)
	hits.sort_custom(func(a, b): return sector_overlay.fleet_area(a).get_center().distance_squared_to(point) < sector_overlay.fleet_area(b).get_center().distance_squared_to(point))
	var seen_groups := {}
	return hits.filter(func(f):
		var number := _sector_membership(f)
		if number == 0:
			return true
		if seen_groups.has(number):
			return false
		seen_groups[number] = true
		return true)

func _hit_fleet(point: Vector2):
	if sector_overlay == null:
		return super._hit_fleet(point)
	var hits := _map_fleets_at(point)
	return hits.front() if not hits.is_empty() else null

func order_face(radians: float) -> void:
	var members := my_sel()
	var number := sector_group_number(members)
	super.order_face(radians)
	if number == 0 or placing:
		return
	for view in members:
		var fleet := sim.st.by_id(view.id)
		if fleet.face_set and absf(angle_difference(fleet.face_to, radians)) < 0.001:
			sector_groups[number].heading = fleet.face_to
			return

func can_command_sector_fleet(_fleet_id: int) -> bool:
	return true


func sector_select_at(point: Vector2, additive: bool) -> void:
	if is_instance_valid(sector_overlay) and sector_overlay.has_method("offscreen_fleet_at"):
		var offscreen = sector_overlay.offscreen_fleet_at(point)
		if offscreen != null:
			focus_sector_fleet(offscreen)
			return
	sector_controls.close_context()
	var hits := _map_fleets_at(point)
	if rig.overview and hits.size() > 1:
		sector_controls.show_fleet_choices(hits, point, func(fleet): _select_sector_fleet(fleet, additive))
		return
	_select_sector_fleet(hits[0] if not hits.is_empty() else null, additive)

func sector_highlighted_site() -> String:
	return logistics_popup.site_id if is_instance_valid(logistics_popup) and logistics_popup.visible else ""


func sector_facility_context_at(point: Vector2) -> bool:
	return is_instance_valid(logistics_popup) and G.state == "play" and not placing and not hud_hidden \
		and not sim.st.over and _map_fleets_at(point).is_empty() and not view3d.operation_site_at(point).is_empty()


func sector_right_click(point: Vector2) -> void:
	sector_controls.close_context()
	var hits := _map_fleets_at(point)
	if rig.overview and hits.size() > 1:
		sector_controls.show_fleet_choices(hits, point, sector_open_fleet_context.bind(point))
	elif hits.is_empty():
		if sector_facility_context_at(point):
			logistics_popup.open_site(view3d.operation_site_at(point), point)
		else:
			order_move(s2w(point))
	else:
		sector_open_fleet_context(hits.front(), point)

func sector_open_fleet_context(fleet: BattleViewModel.FleetView, point: Vector2) -> void:
	if not selected.has(fleet):
		_select_sector_fleet(fleet, false)
	else:
		refresh_panel()
	sector_controls.open_context(fleet, point)

func _select_sector_fleet(fleet: Variant, additive: bool) -> void:
	if fleet != null and fleet.side == 1:
		selected.clear()
		inspect = fleet
	else:
		if not additive:
			selected.clear()
		var candidates: Array = [fleet] if fleet != null else []
		SelectionSet.add_all(selected, _expand_sector_groups(candidates))
		inspect = null
	refresh_panel()

func sector_select_box(area: Rect2, additive: bool) -> void:
	var candidates: Array = []
	for f in alive(0):
		if area.intersects(sector_overlay.fleet_area(f)):
			candidates.append(f)
	if not additive:
		selected.clear()
	SelectionSet.add_all(selected, _expand_sector_groups(candidates))
	inspect = null
	refresh_panel()

func _expand_sector_groups(candidates: Array) -> Array:
	var expanded: Array = []
	for fleet in candidates:
		var members: Array = [fleet]
		for number in sector_groups:
			var group := group_fleets(number)
			if group.has(fleet):
				members = group
				break
		SelectionSet.add_all(expanded, members)
	return expanded

func _sector_membership(fleet: BattleViewModel.FleetView) -> int:
	for number in sector_groups:
		if group_fleets(number).has(fleet):
			return number
	return 0

func sector_group_number(selection: Array) -> int:
	if selection.size() < 2:
		return 0
	for number in sector_groups:
		if SelectionSet.same(group_fleets(number), selection):
			return number
	return 0

func assign_group(n: int) -> void:
	var selection := my_sel()
	if sector_groups.has(n) and not selection.is_empty():
		var current := group_fleets(n)
		if SelectionSet.same(current, selection):
			return
		sector_groups.erase(n)
	super.assign_group(n)

func store_sector_group() -> void:
	var selection := my_sel()
	if selection.size() < 2:
		toast("그룹을 만들려면 아군 함대를 두 개 이상 선택하세요")
		return
	if sector_group_number(selection) != 0:
		return
	for number in range(1, 10):
		if not group_fleets(number).is_empty():
			continue
		for prior in sector_groups.keys():
			if group_fleets(prior).any(func(f): return selection.has(f)):
				groups.erase(prior)
				sector_groups.erase(prior)
		assign_group(number)
		var lead = selection.back()
		sector_groups[number] = {"formation": lead.formation_id, "heading": lead.heading}
		if not selection.all(func(f): return f.formation_id == lead.formation_id or f.form_to == lead.formation_id):
			_synchronizing_sector_group = true
			cmds.formation_to(selection.map(func(f): return f.id), lead.formation_id)
			_synchronizing_sector_group = false
		refresh_panel()
		return
	toast("빈 그룹이 없습니다")

func release_sector_group() -> void:
	var number := sector_group_number(my_sel())
	if number == 0:
		toast("해제할 그룹을 선택하세요")
		return
	groups.erase(number)
	sector_groups.erase(number)
	refresh_panel()
	toast("%d번 그룹을 해제했습니다" % number)

func _ordered_sector_group(ids: Array) -> int:
	var selection := my_sel()
	if ids.size() == selection.size() and selection.all(func(f): return ids.has(f.id)):
		return sector_group_number(selection)
	return 0

func sector_group_formation_args(ids: Array, formation: String) -> Dictionary:
	var number := _ordered_sector_group(ids)
	if number == 0:
		return {}
	if _synchronizing_sector_group or sector_controls.order_mode == "gather":
		return {"keep_group_route": true}
	return {"fleet_offsets": _sector_group_offsets(number, formation)}

func sector_group_formation_changed(ids: Array, formation: String) -> void:
	var number := _ordered_sector_group(ids)
	if number != 0 and my_sel().all(func(f): return f.formation_id == formation or sim.st.by_id(f.id).form_to == formation):
		sector_groups[number].formation = formation

func _sector_group_offsets(number: int, formation: String, heading := INF) -> Dictionary:
	var gap: float = sim.salvo.C.movement.bundle_gap
	var members := group_fleets(number)
	var direction: float = heading if is_finite(heading) else sector_groups[number].heading
	var positions := SectorFormation.group_offsets(members.size(), formation, direction, gap)
	var offsets := {}
	for i in members.size():
		offsets[str(members[i].id)] = positions[i]
	return offsets

func issue_sector_move(target: Vector2, selection: Array, strafe := false, facing: Variant = null) -> void:
	if not target.is_finite() or selection.is_empty():
		return
	var ids := selection.map(func(f): return f.id)
	var number := sector_group_number(selection)
	var offsets := {}
	var edge: float = sim.R.edge
	var low := Vector2.ZERO
	var high := Vector2.ZERO
	if number != 0:
		var group: Dictionary = sector_groups[number]
		var direction: float = deg_to_rad(float(facing)) if facing != null else group.heading
		facing = rad_to_deg(direction)
		offsets = _sector_group_offsets(number, group.formation, direction)
		for offset: Vector2 in offsets.values():
			low = low.min(offset)
			high = high.max(offset)
		var minimum := Vector2.ONE * edge - low
		var maximum := field() - Vector2.ONE * edge - high
		target = target.clamp(minimum, maximum)
	else:
		var origin: Vector2 = sim.st.by_id(selection.back().id).pos
		var minimum := Vector2.ONE * edge
		var maximum := field() - minimum
		for fleet in selection:
			var offset: Vector2 = sim.st.by_id(fleet.id).pos - origin
			if (target + offset).clamp(minimum, maximum) != target + offset:
				toast("함대 이동 지점이 전장 범위를 벗어났습니다")
				return
			offsets[str(fleet.id)] = offset
	if sim.terrain != null:
		for offset: Vector2 in offsets.values():
			var destination := target + offset
			if not sim.terrain.can_traverse(destination, destination):
				toast("목적지에 통행 금지 구역이 있습니다")
				return
	var args := {"fleet_offsets": offsets, "strafe": strafe}
	if facing != null:
		args["facing_deg"] = float(facing)
	var rejected_before := _rejected_orders
	issue(BattleCommands.make("move", ids, -1, target, args))
	if _rejected_orders != rejected_before:
		return
	if number != 0 and facing != null:
		sector_groups[number].heading = deg_to_rad(float(facing))
	marker = {"pos": target, "t": 1.2, "foe": false, "sector_move": not placing}
	refresh_panel()

func show_sector_extent() -> void:
	rig.cam_pos = field() * 0.5
	rig.cam_z = rig.overview_zoom()
	set_sector_overview(true)
func show_sector_intermediate() -> void:
	rig.cam_z = rig.zoom_for_span(SectorCamera.INTERMEDIATE_SPAN)
	set_sector_overview(true)
	_focus_selected_sector_fleet()

func show_sector_detail(close := false) -> void:
	rig.cam_z = rig.zoom_for_span(SectorCamera.CLOSE_SPAN if close else SectorCamera.DETAIL_SPAN)
	set_sector_overview(false)
	_focus_selected_sector_fleet()

func _focus_selected_sector_fleet() -> void:
	var selection := my_sel()
	if not selection.is_empty():
		focus_sector_fleet(selection.back())
	elif inspect != null and not inspect.dead:
		focus_sector_fleet(inspect)

func focus_sector_fleet(fleet: BattleViewModel.FleetView) -> void:
	rig.cam_pos = fleet.pos
	if rig.overview and rig.detail_blend <= 0.001 and not hud_hidden and is_instance_valid(sector_controls):
		rig.update()
		var deck = presentation.hud
		var center := vsize * 0.5
		var upper := sector_controls.get_global_rect().end.y + 16.0
		var lower: float = deck.info.get_global_rect().position.y - 24.0 if deck.info.is_visible_in_tree() else vsize.y * 0.82
		if lower > upper:
			center.y = (upper + lower) * 0.5
			rig.cam_pos += fleet.pos - rig.s2w(center)
	rig.clamp_cam()
