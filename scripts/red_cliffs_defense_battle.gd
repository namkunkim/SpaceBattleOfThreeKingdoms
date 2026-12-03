extends "res://scripts/red_cliffs_sector_battle.gd"

const PLAYER_IDS := ["RC-LIU-SQ-01", "RC-LIU-SQ-02", "RC-LIU-SQ-03"]
const WU_IDS := ["RC-SUN-SQ-01", "RC-SUN-SQ-02", "RC-SUN-SQ-03"]
const PLANET_OPERATION_DATA := "res://data/profiles/red_cliffs_defense_planet.json"
const REINFORCEMENT_ALERTS := [
	[180.0, "북쪽 경보 · 위 본대 진입. 엄호 교대."],
	[360.0, "북쪽 경보 · 위 후열 진입. 점령권 유지."],
]
const RELAY_NOTICE_INTERVAL_S := 20
const CLOSE_SITE_MENU := 9999
const FACILITY_MENU := {
	"fortress": {
		"name": "우주 군사 요새", "site": "Fortress",
		"controls": [
			["fortress_fire", "고정포 자동 사격"],
			["fortress_repair", "함대 수리 · 80%까지"],
			["fortress_resupply", "탄약 자동 보급"],
			["fortress_recon", "근거리 탐지"],
		],
	},
	"relay": {
		"name": "우주 중계 도시", "site": "RelayCity",
		"controls": [
			["relay_repair", "함대 수리 · 40%까지"],
			["relay_resupply", "탄약 자동 보급"],
			["relay_recon", "근거리 탐지"],
		],
	},
	"outpost": {
		"name": "소형 중계 기지", "site": "RelayOutpost",
		"controls": [
			["outpost_resupply", "탄약 자동 보급"],
			["outpost_recon", "근거리 탐지"],
		],
	},
}
const RESULTS := {
	"red_cliffs_fortress_captured": "조조군이 적벽 관제소를 점령했습니다.",
	"red_cliffs_planet_captured": "조조군이 거주 행성의 궤도를 점령했습니다.",
	"red_cliffs_player_fleets_lost": "연합 지휘 함대가 모두 적벽을 떠났습니다.",
	"red_cliffs_invasion_defeated": "북쪽 항로의 마지막 침공 함대를 격퇴했습니다.",
	"red_cliffs_held_to_deadline": "제한 시간까지 적벽을 지켰습니다.",
}

var _operation_panel: PanelContainer
var _operation_text: Label
var _facility_context: PopupMenu
var selected_facility := ""
var _context_fleet_id := -1
var _facility_actions := {}
var _site_gauges := {}


var _wu_dialog: ConfirmationDialog
var _wu_choice_sent := false
var _operation_text_key: Array = []
var _next_reinforcement_alert := 0
var _next_relay_notice_tick := 0
var _planet_occupation_announced := false


func _ready() -> void:
	# The existing advanced profile fields all fourteen defined Wei fleets.
	difficulty = "상급"
	# The extended operation needs time for the player to react to the approach.
	move_mul = 7.5
	super._ready()
	if sim != null:
		sector_controls.hex_button.tooltip_text = "헥사 격자·교전 규칙 전환 · 3D에서도 유지 (F8)"
		_build_operation_ui()
		_update_operation_ui()


func _sector_hex_combat_enabled() -> bool:
	return sector_hex_enabled


func operation_briefing() -> Dictionary:
	return {
		"title": "적벽 방어전 · 강하의 마지막 교신",
		"overview": [
			"위군의 점령을 10분간 막거나 후속 전력까지 격퇴하십시오.",
			"요새 무력화 후 20초 또는 표적 행성에서 30초간 단독 점령을 허용하면 패배합니다.",
			"유비·관우·유기 세 함대가 모두 전투에서 이탈해도 패배합니다.",
		],
		"enemy_warning": "북쪽 침공 · 3분부터 행성 별동대",
		"controls": [
			"좌클릭 · 함대 선택 / 드래그로 범위 선택",
			"빈 항로 우클릭 · 이동 / 함대 우클릭 · 명령 메뉴",
			"휠 · 확대 / 휠 버튼 드래그 · 화면 이동 / Space · 일시정지",
			"오군 첫 접선 · 세 함대를 직접 지휘하거나 AI에 맡깁니다.",
		],
	}


func _new_battle_sim(seed_id: int, profile: Dictionary) -> BattleSim:
	if profile.get("rules", {}).is_empty() or not profile.has("combat"):
		return super._new_battle_sim(seed_id, profile)
	_restore_garrison_commander(profile)
	_apply_operation_deployment(profile)
	profile["sector_operation"] = {
		"entry": "north", "liu_ids": PLAYER_IDS.slice(0, 2),
		"garrison_id": PLAYER_IDS[2], "wu_ids": WU_IDS,
		"planet_capture": ProfileLoader.read_json(PLANET_OPERATION_DATA),
	}
	return SectorSim.new(seed_id, BattleRules.TICK_HZ, profile)


func _restore_garrison_commander(profile: Dictionary) -> void:
	# Auto organization may put Ma Chao in this slot. The operation calls for Liu Qi.
	var authored := ScenarioProfile.load_profile(profile_def, str(profile.get("difficulty", difficulty)))
	for original: Dictionary in authored.get("ally", []):
		if original.squadron_id != PLAYER_IDS[2]:
			continue
		for fleet: Dictionary in profile.get("ally", []):
			if fleet.squadron_id == PLAYER_IDS[2]:
				for key in ["name", "role", "commander_id", "command", "might", "intellect", "traits",
						"level", "vice_commander", "staff", "p"]:
					fleet[key] = original[key]
				return


func _apply_operation_deployment(profile: Dictionary) -> void:
	var bounds := Vector2(float(profile.rules.world_w), float(profile.rules.world_h))
	var map := SectorMap.new()
	var fortress: Vector2
	for facility in SectorMap.FACILITIES:
		if facility.id == "Fortress":
			fortress = facility.p
			break
	for fleet: Dictionary in profile.get("ally", []):
		var p := Vector2(fleet.x, fleet.y)
		match str(fleet.squadron_id):
			"RC-LIU-SQ-01": p = SectorMap.to_battle(Vector2(-610.0, -115.0), bounds)
			"RC-LIU-SQ-02": p = SectorMap.to_battle(Vector2(-630.0, 20.0), bounds)
			"RC-LIU-SQ-03": p = SectorMap.to_battle(fortress + Vector2(42.0, 90.0), bounds)
			"RC-SUN-SQ-01": p = SectorMap.to_battle(Vector2(420.0, 115.0), bounds)
			"RC-SUN-SQ-02": p = SectorMap.to_battle(Vector2(1730.0, map.horizontal_axis(1730.0)), bounds)
			"RC-SUN-SQ-03": p = SectorMap.to_battle(Vector2(map.vertical_axis(995.0), 995.0), bounds)
		fleet.x = p.x
		fleet.y = p.y
		fleet["sector_heading"] = (SectorMap.to_battle(fortress, bounds) - p).angle()

	var waves := {}
	for roster in ["foe", "reinf"]:
		for fleet: Dictionary in profile.get(roster, []):
			var delay := float(fleet.get("wait", 0.0))
			var index: int = waves.get(delay, 0)
			waves[delay] = index + 1
			var wave_y := -1690.0 if delay < 1.0 else (-1810.0 if delay < 300.0 else -1930.0)
			var y := wave_y + floorf(index / 3.0) * 154.0
			var x := map.vertical_axis(y) + (float(index % 3) - 1.0) * 92.0
			var p := SectorMap.to_battle(Vector2(x, y), bounds)
			fleet.x = p.x
			fleet.y = p.y
			fleet["sector_heading"] = PI * 0.5
	map.free()


func _publish_game(candidate: Dictionary, candidate_org: Dictionary) -> void:
	_wu_choice_sent = false
	_operation_text_key.clear()
	_next_reinforcement_alert = 0
	_next_relay_notice_tick = 0
	_planet_occupation_announced = false
	if is_instance_valid(_wu_dialog):
		_wu_dialog.hide()
	super._publish_game(candidate, candidate_org)
	_update_operation_ui()


func _start() -> void:
	super._start()
	if G.state == "play":
		add_log("유기: 북쪽 병목에서 적 선봉을 막겠습니다. 요새를 엄호해 주십시오.", "", flag(0))


func _process(delta: float) -> void:
	super._process(delta)
	_update_operation_ui()


func _select_sector_fleet(fleet: Variant, additive: bool) -> void:
	sector_set_context_fleet(fleet)
	if fleet != null and fleet.side == 0 and not _can_direct(fleet.id):
		if not additive:
			selected.clear()
		inspect = fleet
		refresh_panel()
		return
	super._select_sector_fleet(fleet, additive)


func sector_set_context_fleet(fleet: Variant) -> void:
	selected_facility = ""
	_context_fleet_id = -1 if fleet == null else int(fleet.id)


func sector_select_at(point: Vector2, additive: bool) -> void:
	if _facility_commands_available() and not additive:
		var site: String = view3d.operation_site_at(point)
		if not site.is_empty():
			sector_controls.close_context()
			selected_facility = site
			_context_fleet_id = -1
			return
	selected_facility = ""
	_context_fleet_id = -1
	super.sector_select_at(point, additive)


func sector_facility_context_at(point: Vector2) -> bool:
	return not selected_facility.is_empty() and _facility_commands_available() \
		and view3d.operation_site_at(point) == selected_facility


func sector_context_fleet_selected(fleet: BattleViewModel.FleetView) -> bool:
	return selected_facility.is_empty() and not fleet.dead and fleet.id == _context_fleet_id


func sector_context_blocks_move_at(point: Vector2) -> bool:
	return (not selected_facility.is_empty()
		or not _map_fleets_at(point).is_empty()
		or not view3d.operation_site_at(point).is_empty())

func sector_right_click(point: Vector2) -> void:
	if sector_facility_context_at(point):
		sector_controls.close_context()
		_open_facility_context(point)
		return
	var hits := _map_fleets_at(point)
	for fleet in hits:
		if sector_context_fleet_selected(fleet):
			sector_open_fleet_context(fleet, point)
			return
	if not selected_facility.is_empty() or not hits.is_empty() or not view3d.operation_site_at(point).is_empty():
		sector_controls.close_context()
		return
	super.sector_right_click(point)


func sector_open_fleet_context(fleet: BattleViewModel.FleetView, point: Vector2) -> void:
	if G.state != "play" or placing or hud_hidden or operation_choice_visible():
		return
	sector_set_context_fleet(fleet)
	sector_controls.close_context()
	if _can_direct(fleet.id):
		selected.assign([fleet])
		inspect = null
	else:
		selected.clear()
		inspect = fleet
	refresh_panel()
	sector_controls.open_context(fleet, point)


func sector_select_box(area: Rect2, additive: bool) -> void:
	selected_facility = ""
	_context_fleet_id = -1
	super.sector_select_box(area, additive)
	selected.assign(my_sel())
	refresh_panel()


func my_sel() -> Array:
	return super.my_sel().filter(func(fleet): return _can_direct(fleet.id))


func can_command_sector_fleet(fleet_id: int) -> bool:
	return _can_direct(fleet_id)


func _can_note_arrival(fleet_id: int) -> bool:
	return _can_direct(fleet_id)


func _can_direct(fleet_id: int) -> bool:
	return sim != null and sim.operation_can_control(fleet_id)


func _on_event(event: Dictionary) -> void:
	super._on_event(event)
	match event.kind:
		"sector_wu_contact": _show_wu_choice()
		"sector_relay_repair": _announce_relay_repair(event)
		"sector_outpost_resupply":
			var fleet: BattleViewModel.FleetView = by_id(int(event.sq))
			if fleet != null:
				add_log("소형 중계소 · %s 탄약 +%d" % [fleet.fname, int(event.value.ammo)], "", fleet)
		"sector_planet_raid":
			add_log("위군 별동대 · %s 행성으로 진격" % event.value.site, "foe", null)
		"sector_fortress_hit":
			if int(event.value.hp) == 0:
				toast("북쪽 요새가 무력화됐습니다. 점령 구역의 위군을 밀어내십시오.")


func end_game(win: bool, text: String) -> void:
	if is_instance_valid(_wu_dialog):
		_wu_dialog.hide()
	var result: String = RESULTS.get(text, RESULTS.get(sim.st.end_reason, text))
	if sim.st.end_reason == "red_cliffs_planet_captured":
		result = "조조군이 거주 행성 %s의 궤도를 점령했습니다." % sim.operation_snapshot().planet.site
	super.end_game(win, result)


func _build_operation_ui() -> void:
	var layer := CanvasLayer.new()
	layer.name = "DefenseOperationHUD"
	layer.layer = 4
	add_child(layer)

	_operation_panel = PanelContainer.new()
	_operation_panel.name = "OperationStatus"
	_operation_panel.anchor_left = 1.0
	_operation_panel.anchor_right = 1.0
	_operation_panel.offset_left = -348.0
	_operation_panel.offset_right = -68.0
	_operation_panel.offset_top = 192.0
	_operation_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.035, 0.055, 0.090, 0.91)
	style.border_color = Color("#947747")
	style.set_border_width_all(1)
	style.content_margin_left = 12.0
	style.content_margin_right = 12.0
	style.content_margin_top = 8.0
	style.content_margin_bottom = 8.0
	_operation_panel.add_theme_stylebox_override("panel", style)
	layer.add_child(_operation_panel)

	var status := VBoxContainer.new()
	status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_operation_panel.add_child(status)
	_operation_text = Label.new()
	_operation_text.add_theme_font_override("font", SectorMap.LANDMARK_FONT)
	_operation_text.add_theme_font_size_override("font_size", 15)
	_operation_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	status.add_child(_operation_text)
	_facility_context = PopupMenu.new()
	_facility_context.name = "FacilityContextMenu"
	_facility_context.hide_on_checkable_item_selection = false
	var menu_style := StyleBoxFlat.new()
	menu_style.bg_color = Color("#121b2a")
	menu_style.border_color = Color("#8d794f")
	menu_style.set_border_width_all(1)
	menu_style.content_margin_left = 10
	menu_style.content_margin_right = 10
	menu_style.content_margin_top = 7
	menu_style.content_margin_bottom = 7
	_facility_context.add_theme_stylebox_override("panel", menu_style)
	_facility_context.add_theme_color_override("font_color", Color("#eef3f8"))
	_facility_context.add_theme_color_override("font_disabled_color", Color("#a2adc0"))
	_facility_context.add_theme_color_override("font_separator_color", Color("#e9cc9a"))
	_facility_context.add_theme_font_override("font", SectorMap.LANDMARK_FONT)
	_facility_context.add_theme_font_override("font_separator", SectorMap.LANDMARK_FONT)
	_facility_context.add_theme_font_size_override("font_size", 15)
	_facility_context.add_theme_font_size_override("font_separator_size", 14)
	_facility_context.id_pressed.connect(_operation_site_action)
	add_child(_facility_context)


	_wu_dialog = ConfirmationDialog.new()
	_wu_dialog.name = "WuCommandChoice"
	_wu_dialog.title = "오군과 첫 접선"
	_wu_dialog.dialog_text = "주유가 합동 지휘를 제안했습니다.\n오군의 세 함대에 선택한 모드가 전투 종료까지 적용됩니다."
	_wu_dialog.ok_button_text = "직접 지휘"
	_wu_dialog.cancel_button_text = "AI 유지"
	var dialog_theme := Theme.new()
	dialog_theme.set_font("font", "Label", SectorMap.LANDMARK_FONT)
	dialog_theme.set_font("font", "Button", SectorMap.LANDMARK_FONT)
	dialog_theme.set_stylebox("panel", "AcceptDialog", style.duplicate())
	_wu_dialog.theme = dialog_theme
	_wu_dialog.confirmed.connect(func(): _choose_wu("direct"))
	_wu_dialog.canceled.connect(func(): _choose_wu("ai"))
	add_child(_wu_dialog)


func _facility_key(site: String) -> String:
	for key: String in FACILITY_MENU:
		if FACILITY_MENU[key].site == site:
			return key
	return ""


func _open_facility_context(point: Vector2) -> void:
	var snapshot: Dictionary = sim.operation_snapshot()
	if not snapshot.get("sites", {}).has(selected_facility):
		return
	_facility_context.clear()
	_facility_actions.clear()
	_site_gauges.clear()
	var key := _facility_key(selected_facility)
	var title: String = FACILITY_MENU[key].name if not key.is_empty() else selected_facility + " 거주 행성"
	_facility_context.add_separator(title)
	for field: String in ["life", "supply"]:
		_site_gauges[field] = _facility_context.item_count
		_facility_context.add_item("")
		_facility_context.set_item_disabled(_site_gauges[field], true)
	if not key.is_empty():
		_facility_context.add_separator("시설 제어")
		for action: Array in FACILITY_MENU[key].controls:
			var index := _facility_context.item_count
			_facility_context.add_check_item(action[1], index)
			_facility_actions[index] = {"facility": key, "control": action[0]}
	_add_site_action("선택 함대로 점령 명령", "attack")
	_add_site_action("위치 보기", "focus")
	_facility_context.add_item("닫기", CLOSE_SITE_MENU)
	_refresh_facility_context(snapshot)

	var viewport_size := get_viewport().get_visible_rect().size
	var menu_size := _facility_context.get_contents_minimum_size().max(Vector2i(280, 1))
	var origin := point + Vector2(10.0, 10.0)
	origin.x = clampf(origin.x, 8.0, maxf(8.0, viewport_size.x - menu_size.x - 8.0))
	origin.y = clampf(origin.y, 8.0, maxf(8.0, viewport_size.y - menu_size.y - 8.0))
	_facility_context.popup(Rect2i(Vector2i(origin), menu_size))


func _add_site_action(label: String, action_type: String) -> void:
	var index := _facility_context.item_count
	_facility_context.add_item(label, index)
	_facility_actions[index] = {"type": action_type}


func _facility_commands_available() -> bool:
	return sim != null and not sim.st.over and not placing and not hud_hidden \
		and not operation_choice_visible() and G.state in ["play", "pause"]


func _facility_control_available(snapshot: Dictionary, site: Dictionary, facility: String) -> bool:
	var info: Dictionary = snapshot.get("facility_support", {}).get(facility, {})
	return int(site.get("owner", 0)) == 0 and bool(info.get("operational", false)) \
		and int(site.get("life", 0)) > 0


func _refresh_facility_context(snapshot: Dictionary) -> void:
	var site: Dictionary = snapshot.get("sites", {}).get(selected_facility, {})
	if site.is_empty():
		_facility_context.hide()
		return
	var controls: Dictionary = snapshot.get("facility_controls", {})
	for field: String in _site_gauges:
		var index: int = _site_gauges[field]
		var value := int(site.get(field, 0))
		var maximum := int(site.get(field + "_max", 0))
		var label := "LIFE %d/%d" % [value, maximum]
		if field == "supply":
			label = "보급 %d/%d회" % [value, maximum]
			if int(site.get("ammo_percent", 0)) > 0:
				label += " · 1회 %d%%" % int(site.ammo_percent)
			if value <= 0:
				label += " · 고갈"
		else:
			label += " · 위군" if int(site.get("owner", 0)) == 1 else " · 연합군"
			if value <= 0:
				label += " · 무력화"
			elif bool(site.get("under_attack", false)):
				label += " · 공격받는 중"
			elif bool(site.get("recovering", false)):
				label += " · 회복 중"
		if _facility_context.get_item_text(index) != label:
			_facility_context.set_item_text(index, label)
			_facility_context.set_item_icon(index, _site_gauge_icon(value, maximum,
				Color("#77cbd8") if field == "supply" else Color("#dba06a")))
	for index: int in _facility_actions:
		var action: Dictionary = _facility_actions[index]
		if action.has("control"):
			_facility_context.set_item_checked(index, bool(controls.get(action.control, false)))
			_facility_context.set_item_disabled(index, not _facility_control_available(snapshot, site, action.facility))
		elif action.type == "attack":
			_facility_context.set_item_disabled(index, int(site.get("owner", 0)) == 0 or my_sel().is_empty())


func _site_gauge_icon(value: int, maximum: int, ink: Color) -> ImageTexture:
	var image := Image.create_empty(58, 8, false, Image.FORMAT_RGBA8)
	image.fill(Color("#263645"))
	var width := clampi(roundi(56.0 * value / maxi(1, maximum)), 0, 56)
	if width > 0:
		image.fill_rect(Rect2i(1, 1, width, 6), ink)
	return ImageTexture.create_from_image(image)


func _operation_site_action(index: int) -> void:
	if index == CLOSE_SITE_MENU:
		_facility_context.hide()
		return
	if not _facility_commands_available():
		return
	var action: Dictionary = _facility_actions.get(index, {})
	if action.is_empty():
		return
	var snapshot: Dictionary = sim.operation_snapshot()
	var site: Dictionary = snapshot.get("sites", {}).get(selected_facility, {})
	if site.is_empty():
		return
	if action.has("control"):
		if not _facility_control_available(snapshot, site, action.facility):
			return
		var enabled := not bool(snapshot.facility_controls.get(action.control, false))
		issue(BattleCommands.make("sector_facility_control", [], -1, Vector2.ZERO,
			{"control": action.control, "enabled": enabled}))
	elif action.type == "focus":
		_focus_operation_site(selected_facility, site.point)
	elif int(site.get("owner", 0)) != 0 and not my_sel().is_empty():
		var ids: Array = my_sel().map(func(fleet): return fleet.id)
		issue(BattleCommands.make("sector_site_attack", ids, -1, site.point, {"site": selected_facility}))
	_refresh_facility_context(sim.operation_snapshot())


func _focus_operation_site(site: String, point: Vector2) -> void:
	sector_controls.cancel_fighter_targeting()
	var focused := false
	if not rig.overview:
		focused = view3d.focus_planet(site) if site.begins_with("SYS ") else view3d.focus_facility(site)
	if not focused:
		rig.cam_pos = point
		rig.cam_z = minf(rig.cam_z, rig.zoom_for_span(SectorCamera.INTERMEDIATE_SPAN))
		rig.clamp_cam()
	view3d.update_focus()


func operation_choice_visible() -> bool:
	return is_instance_valid(_wu_dialog) and _wu_dialog.visible


func _show_wu_choice() -> void:
	if not is_instance_valid(_wu_dialog) or _wu_dialog.visible or _wu_choice_sent:
		return
	if String(G.get("state", "")) != "play":
		return
	_facility_context.hide()
	G.state = "pause"
	_wu_dialog.popup_centered(Vector2i(510, 175))


func _choose_wu(mode: String) -> void:
	if _wu_choice_sent or sim.operation_snapshot().get("wu_choice") != "pending":
		return
	_wu_choice_sent = true
	sim.queue(BattleSim.command(0, [], "sector_wu_choice", -1, Vector2.ZERO, {"mode": mode}))
	if G.state == "pause":
		G.state = "play"


func _focus_planet() -> void:
	var planet: Dictionary = sim.operation_snapshot().get("planet", {})
	if not planet.is_empty() and G.state in ["play", "pause"]:
		_focus_operation_site(planet.site, planet.point)


func _update_operation_ui() -> void:
	if sim == null or not is_instance_valid(_operation_panel):
		return
	var snapshot: Dictionary = sim.operation_snapshot()
	var state := String(G.get("state", ""))
	_operation_panel.visible = not hud_hidden and not snapshot.is_empty() and state != "end"
	if snapshot.is_empty():
		return
	if snapshot.wu_choice == "pending":
		_show_wu_choice()
	var elapsed := float(snapshot.elapsed_s)
	if state in ["play", "pause"] and not sim.st.over:
		_announce_reinforcements(elapsed)
	var time_left := maxi(0, ceili(float(snapshot.deadline_s) - elapsed))
	var screened := bool(snapshot.get("fortress_screened", false))
	var objective := _operation_objective(snapshot)
	var planet: Dictionary = snapshot.get("planet", {})
	if state == "play" and not sim.st.over:
		_announce_planet_occupation(planet)
	if _facility_context.visible:
		if not _facility_commands_available():
			_facility_context.hide()
		else:
			_refresh_facility_context(snapshot)
	if not planet.is_empty():
		objective += "\n" + _planet_objective(planet)
	var urgency := _occupation_urgency(snapshot, planet)
	var clock_text := "남은 시간 %02d:%02d" % [time_left / 60, time_left % 60]
	if not urgency.is_empty():
		clock_text = "남은 %02d:%02d · %s" % [time_left / 60, time_left % 60, urgency]
	var outpost: Dictionary = snapshot.get("outpost", {})
	var outpost_text := ""
	if not outpost.is_empty():
		outpost_text = "\n중계소 탄약 %d/1 · 탐지 %s" % [outpost.supply, "가동" if outpost.recon else "대기"]
	var key := [snapshot.fortress_hp, snapshot.supply, snapshot.wu_choice, clock_text, screened, objective, outpost_text]
	if key == _operation_text_key:
		return
	_operation_text_key = key
	var wu := {"unavailable": "접선 대기", "pending": "지휘 선택", "ai": "AI 유지", "direct": "직접 지휘"}
	_operation_text.text = "%s\n%s\n요새 %d/%d%s   도시 보급 %d/%d%s\n오군 %s" % [
		clock_text, objective,
		snapshot.fortress_hp, snapshot.fortress_max_hp, " 엄호" if screened else "",
		snapshot.supply, snapshot.supply_max, outpost_text,
		wu.get(snapshot.wu_choice, "접선 대기")]


func _announce_planet_occupation(planet: Dictionary) -> void:
	if planet.is_empty() or not planet.active:
		_planet_occupation_announced = false
		return
	if planet.contested or _planet_occupation_announced:
		return
	_planet_occupation_announced = true
	add_log("%s 위군 점령 시작 · 함대 투입" % planet.site, "operation_alert", null)


func _occupation_urgency(fortress: Dictionary, planet: Dictionary) -> String:
	if int(fortress.fortress_hp) > 0 or not fortress.occupation_active or fortress.occupation_contested \
			or planet.is_empty() or not planet.active or planet.contested:
		return ""
	var fort_remaining := float(fortress.occupation_required_s) - float(fortress.occupation_s)
	var planet_remaining := float(planet.required_s) - float(planet.progress_s)
	var target := "요새·행성" if is_equal_approx(fort_remaining, planet_remaining) else (
		"요새" if fort_remaining < planet_remaining else "행성")
	return "먼저 함락 %s %d초" % [target, maxi(0, ceili(minf(fort_remaining, planet_remaining)))]


func _planet_objective(planet: Dictionary) -> String:
	var label := "행성 %s · 아군 %d개" % [planet.site, planet.defenders]
	if not planet.launched:
		return "%s\n%d분부터 위군 별동대" % [label, int(planet.mobilize_s) / 60]
	var status := "점령권에 위군 없음" if not planet.active else ("경합" if planet.contested else "위군 점령")
	return "%s\n%s · %d/%d초" % [label, status,
		floori(float(planet.progress_s)), int(planet.required_s)]


func _operation_objective(snapshot: Dictionary) -> String:
	if int(snapshot.fortress_hp) > 0:
		return "10분간 점령 저지 또는 위군 격퇴"
	var status := "위군 점령 대기"
	if bool(snapshot.occupation_contested):
		status = "점령 경합"
	elif bool(snapshot.occupation_active):
		status = "위군 점령 진행"
	var occupation := floori(float(snapshot.occupation_s))
	var allied := int(snapshot.allied_in_zone)
	var action := "함대를 보내 경합" if allied == 0 else "함대를 남겨 경합"
	return "요새 무력화 · %s %d/%d초\n점령권 아군 %d개 · %s" % [
		status, occupation, int(snapshot.occupation_required_s), allied, action]


func _announce_reinforcements(elapsed: float) -> void:
	while _next_reinforcement_alert < REINFORCEMENT_ALERTS.size():
		var alert: Array = REINFORCEMENT_ALERTS[_next_reinforcement_alert]
		if elapsed < float(alert[0]):
			return
		_next_reinforcement_alert += 1
		add_log(String(alert[1]), "foe", null)


func _announce_relay_repair(event: Dictionary) -> void:
	var tick := int(event.tick)
	if tick < _next_relay_notice_tick:
		return
	var fleet: BattleViewModel.FleetView = by_id(int(event.sq))
	if fleet == null or fleet.side != 0:
		return
	_next_relay_notice_tick = tick + RELAY_NOTICE_INTERVAL_S * sim.st.hz
	add_log("도시 수리 · %s 중파 1척→경파 · 보급 %d" % [fleet.fname, int(event.value.supply)], "", fleet)
