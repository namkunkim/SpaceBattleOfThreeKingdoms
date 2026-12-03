extends SceneTree

const HOME := "res://scenes/entry/EntryBoot.tscn"
const SECTOR := "res://scenes/RedCliffsSectorBattle.tscn"
const DEFENSE := "res://scenes/RedCliffsDefenseBattle.tscn"

var _failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.content_scale_size = Vector2i(1280, 720)
	root.size = Vector2i(1280, 720)
	change_scene_to_file(HOME)
	await _frames()
	var launch := _button_named(current_scene, "적벽대전 3D")
	if not _check(launch != null, "home offers the existing 3D battle"):
		quit(1)
		return
	launch.pressed.emit()
	await _frames()
	var battle = current_scene
	if not _check(battle.scene_file_path == SECTOR and battle.logistics_popup != null,
			"home uses the original scene and equips its logistics UI"):
		quit(1)
		return
	battle.set_process(false)
	battle.presentation.hud.begin_battle()
	battle.show_sector_extent()
	battle.rig.advance(1.0)
	battle.view3d.update_map(true)

	var sim = battle.sim
	var snapshot: Dictionary = sim.operation_snapshot()
	_check(snapshot.logistics_only and not sim.hex_combat and snapshot.sites.size() == 6,
		"the product exposes six sites in continuous-coordinate combat")
	var selected: Array = battle.my_sel().duplicate()
	var point: Vector2 = battle.view3d.facility_screen_point("Fortress")
	var popup: PopupMenu = battle.logistics_popup
	battle.sector_right_click(point)
	if not _check(popup.visible and popup.site_id == "Fortress",
			"right-clicking the original fortress opens the popup"):
		quit(1)
		return
	_check(battle.my_sel() == selected and _popup_has(popup, "연합군 · LIFE")
		and _popup_has(popup, "재고 2/3회") and _popup_has(popup, "지원 거리 96"),
		"the popup preserves selection and shows owner, hull, stock and continuous range")
	_check(popup.is_item_disabled(popup.get_item_index(popup.ATTACK)),
		"the ally site shows a disabled capture command")
	var popup_panel := popup.get_theme_stylebox("panel") as StyleBoxFlat
	var disabled := popup.get_theme_color("font_disabled_color")
	var actionable := popup.get_theme_color("font_color")
	_check(popup_panel != null and (disabled.get_luminance() + 0.05) / (popup_panel.bg_color.get_luminance() + 0.05) >= 4.5
		and actionable.get_luminance() > disabled.get_luminance() and popup.is_item_disabled(1),
		"popup information has readable contrast and remains distinct from controls")
	var toggle := _popup_row(popup, "물자·탄약 보급")
	if _check(toggle >= 0, "the fortress exposes its supply toggle"):
		popup.id_pressed.emit(popup.get_item_id(toggle))
		_check(not sim.operation_snapshot().sites.Fortress.controls.fortress_resupply,
			"the popup toggle reaches the active simulation")
	popup.hide()

	var fleet = selected[0]
	var deck: Control = battle.presentation.hud
	_check(deck.objectives.is_visible_in_tree(), "logistics keeps the original sector objectives and collision rectangle")
	deck._refresh_fleet_provisions()
	var ledger: Dictionary = deck.fleet_provision(fleet.id, 0)
	var life: Vector2i = deck.fleet_life(fleet.id)
	_check(int(ledger.current) > 0 and int(ledger.max) >= int(ledger.current)
		and life.x > 0 and life.y >= life.x, "the selected panel has both exact LIFE and provision values")
	var fingerprint: String = sim.fingerprint()
	battle.show_sector_detail()
	battle.rig.advance(1.0)
	battle.view3d.focus_facility("Fortress")
	battle.view3d.update_focus()
	await _frames()
	battle.sector_right_click(battle.view3d.facility_screen_point("Fortress"))
	_check(popup.visible and popup.site_id == "Fortress" and _popup_has(popup, "보급 · 꺼짐"),
		"the 3D popup shares the same facility and toggle state")
	popup.hide()
	battle.show_sector_extent()
	battle.rig.advance(1.0)
	_check(battle.my_sel() == selected and sim.fingerprint() == fingerprint,
		"2D/3D switching preserves selection and the continuous combat state")
	var meta: Dictionary = battle.operation_recording_metadata()
	_check(meta.operation == "red_cliffs_3d" and meta.seed == snapshot.seed
		and meta.rules_version == snapshot.rules_version, "the MP4 provider identifies the actual battle and rules")

	deck._clear_log()
	deck.add_log_entry("foe", "위군 보고 1", -1)
	deck.add_log_entry("", "이전 보급 보고", -1)
	deck.add_log_entry("foe", "위군 보고 2", -1)
	var reported := PackedStringArray()
	battle.battle_event.connect(func(kind: String, text: String, _fleet_id: int):
		if kind == "site_service":
			reported.append(text))
	battle._on_event({"kind": "sector_site_service", "sq": fleet.id, "other": -1, "pos": fleet.pos,
		"value": {"owner": 0, "site": "Fortress", "hull_restored": 7, "provisions": 13, "ammo": 2, "supply": 0}})
	_check(reported.size() == 1 and reported[0] == "요새 재고 0회 · %s\n수리 +7 · 물자 +13 · 탄약 +2" % fleet.fname.trim_suffix(" 함대"),
		"the service event logs exact stock and payout on two lines")
	_check(deck.log_items.size() == 3 and deck.log_items.map(func(item): return item.kind) == ["foe", "foe", "site_service"]
		and deck.log_items.back().node.custom_minimum_size.y == 45,
		"a full radio log retains enemy reports and renders the new two-line service entry")
	var service_item: Control = deck.log_items.back().node
	var lines := reported[0].split("\n")
	var center_start: float = deck.top_bar.global_position.x
	_check(service_item.global_position.x + 52.0 + UiDraw.text_w(lines[0], "medium", 13) < center_start
		and service_item.global_position.x + 10.0 + UiDraw.text_w(lines[1], "medium", 13) < center_start,
		"the beneficiary and all payout text fit to the left of the 1280×720 center HUD")

	var captured: bool = sim.campaign_logistics.capture.apply_damage("Fortress", 1, 1000, sim.st.tick)
	battle.view3d.update_map(true)
	var ink: Color = battle.SectorMap.defense_color(1)
	_check(captured and battle.view3d.map.operation_site_owners.Fortress == 1
		and battle.view3d.landmarks.site_labels.Fortress.modulate == ink,
		"capture updates the matching fortress ownership in 2D and 3D")
	battle.sector_right_click(battle.view3d.facility_screen_point("Fortress"))
	_check(popup.visible and _popup_has(popup, "위군 · LIFE 0") and _popup_has(popup, "재가동 대기"),
		"the live popup shows the transferred owner and disabled facility")
	popup.hide()

	change_scene_to_file(DEFENSE)
	await _frames()
	battle = current_scene
	_check(battle.scene_file_path == DEFENSE and battle.logistics_popup == null,
		"the separate defense scene keeps its original UI")
	battle.presentation.hud.begin_battle()
	_check(not battle.presentation.hud.objectives.visible, "the separate defense displays its own objectives only")
	quit(0 if _failures == 0 else 1)


func _frames() -> void:
	for _i in 8:
		await process_frame


func _button_named(root_node: Node, label: String) -> Button:
	for node: Button in root_node.find_children("*", "Button", true, false):
		if node.text == label:
			return node
	return null


func _popup_has(popup: PopupMenu, text: String) -> bool:
	return _popup_row(popup, text) >= 0


func _popup_row(popup: PopupMenu, text: String) -> int:
	for index in popup.item_count:
		if popup.get_item_text(index).contains(text):
			return index
	return -1


func _check(ok: bool, description: String) -> bool:
	if ok:
		print("LOGISTICS_UI_PASS ", description)
	else:
		_failures += 1
		push_error("LOGISTICS_UI_FAIL " + description)
	return ok
