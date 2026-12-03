extends PopupMenu

const SectorMap := preload("res://view/sector/sector_map.gd")
const TITLES := {"Fortress": "우주 군사 요새", "RelayCity": "우주 중계 도시", "RelayOutpost": "소형 중계 기지"}
const SHORT_NAMES := {"Fortress": "요새", "RelayCity": "도시", "RelayOutpost": "중계소"}
const CONTROL_NAMES := {
	"fortress_fire": "요새 포대", "fortress_recon": "요새 탐지", "fortress_repair": "함대 수리",
	"fortress_resupply": "물자·탄약 보급", "relay_recon": "도시 탐지", "relay_repair": "함대 수리",
	"relay_resupply": "물자·탄약 보급", "outpost_recon": "기지 탐지", "outpost_resupply": "물자·탄약 보급",
	"planet_fire": "방어 위성 사격", "planet_resupply": "물자·탄약 보급",
}
const ATTACK_REASONS := {
	"friendly": "아군 시설", "no_command": "지휘할 함대를 선택하세요", "blocked": "통행 차단",
	"inactive": "가동 대기", "bad_target": "표적 없음", "out_of_range": "공격 범위 밖",
}
const DETAIL_ROWS := ["life", "supply", "range", "support", "timers"]
const ATTACK := 100
const FOCUS := 101

var battle: Node
var site_id := ""
var _control_rows: Dictionary[int, String] = {}


func setup(host: Node) -> void:
	battle = host
	name = "SectorLogisticsPopup"
	hide_on_checkable_item_selection = false
	add_theme_font_override("font", SectorMap.LANDMARK_FONT)
	add_theme_font_override("font_separator", SectorMap.LANDMARK_FONT)
	var panel := StyleBoxFlat.new()
	panel.bg_color = Color("#101b27")
	panel.border_color = Color("#496173")
	panel.set_border_width_all(1)
	panel.set_content_margin_all(8.0)
	add_theme_stylebox_override("panel", panel)
	add_theme_color_override("font_disabled_color", Color("#b9cbd9"))
	add_theme_color_override("font_color", Color("#f3f6fa"))
	add_theme_color_override("font_separator_color", Color("#f3d49a"))
	id_pressed.connect(_activate)


func open_site(id: String, cursor: Vector2) -> void:
	site_id = id
	clear()
	_control_rows.clear()
	var sites: Dictionary = battle.sim.operation_snapshot().get("sites", {})
	if not sites.has(id):
		return
	add_separator(str(TITLES.get(id, id + " 거주 행성")))
	for row: String in DETAIL_ROWS:
		add_item(row)
		set_item_disabled(item_count - 1, true)
	var site: Dictionary = sites[id]
	var controls: Dictionary = site.get("controls", {})
	for control: String in controls:
		if CONTROL_NAMES.has(control):
			var index := item_count
			_control_rows[index] = control
			add_check_item(CONTROL_NAMES[control], index)
	add_item("점령 명령", ATTACK)
	add_item("위치 보기", FOCUS)
	refresh_site()
	var limits := get_viewport().get_visible_rect().size
	var extent := get_contents_minimum_size().max(Vector2i(280, 1))
	var position_in_view := (cursor + Vector2(10, 10)).clamp(Vector2(8, 8), (limits - Vector2(extent) - Vector2(8, 8)).max(Vector2(8, 8)))
	popup(Rect2i(Vector2i(position_in_view), extent))


func refresh_site() -> void:
	var operation: Dictionary = battle.sim.operation_snapshot()
	var site: Dictionary = operation.get("sites", {}).get(site_id, {})
	if site.is_empty() or battle.sim.st.over:
		hide()
		return
	var own := int(site.owner) == 0
	var active := int(site.life) > 0
	var controls: Dictionary = site.get("controls", {})
	var radius := float(site.get("support_range", site.get("radius", 0)))
	var life_state := " · 재가동 대기" if not active else ""
	set_item_text(1, "%s · LIFE %d/%d%s" % ["연합군" if own else "위군", site.life, site.life_max, life_state])
	set_item_text(2, "재고 %d/%d회 · 1회 %d%%" % [site.supply, site.supply_max, site.get("ammo_percent", 0)])
	set_item_text(3, "지원 거리 %.0f" % radius)
	set_item_text(4, _support_status(site, own, active, radius, controls, operation.get("fleet_provisions", {})))
	set_item_text(5, _timers(site, float(operation.elapsed_s)))
	for index in _control_rows:
		var control := _control_rows[index]
		var enabled := bool(controls.get(control, false))
		var label: String = CONTROL_NAMES[control]
		set_item_text(index, label if enabled else label + " · 꺼짐")
		set_item_checked(index, enabled)
		set_item_disabled(index, not own or not active)
	var reason := _attack_reason()
	var attack_index := get_item_index(ATTACK)
	set_item_disabled(attack_index, not reason.is_empty())
	set_item_text(attack_index, "선택 함대로 점령 명령" if reason.is_empty() else "점령 · " + str(ATTACK_REASONS.get(reason, reason)))


func _attack_reason() -> String:
	return str(battle.sim.operation_site_attack_reason(site_id, _selected_ids()))


func _selected_ids() -> Array:
	return battle.my_sel().map(func(fleet): return fleet.id)


func _support_status(site: Dictionary, own: bool, active: bool, radius: float, controls: Dictionary, ledgers: Dictionary) -> String:
	if not own:
		return "위군 시설"
	if not active:
		return "지원 중단 · LIFE 0"
	if int(site.supply) <= 0:
		return "지원 중단 · 재고 0"
	var supply_enabled := false
	for control: String in controls:
		if control.ends_with("_resupply"):
			supply_enabled = bool(controls[control])
	var selected := _selected_ids()
	if selected.is_empty():
		return "선택 함대 없음"
	var longest_stop := -1
	var blocked := false
	for id: int in selected:
		var fleet: FleetState = battle.sim.st.by_id(id)
		if fleet == null or fleet.pos.distance_to(site.point) > radius:
			continue
		if battle.sim.terrain != null and not battle.sim.terrain.can_traverse(fleet.pos, site.point):
			blocked = true
			continue
		var since := int(ledgers.get(id, {}).get("stationary_since_ms", -1))
		var stopped_ms := maxi(0, battle.sim.st.clock_ms - since) if since >= 0 else 0
		if stopped_ms >= 10000:
			return "선택 함대 · 정차 충족" if supply_enabled else "보급 꺼짐 · 정차 충족"
		longest_stop = maxi(longest_stop, stopped_ms)
	if longest_stop >= 0:
		return "선택 함대 · 정차 %d/10초%s" % [int(longest_stop / 1000.0), "" if supply_enabled else " · 보급 꺼짐"]
	if blocked:
		return "선택 함대 · 통행 차단"
	return "선택 함대 · 지원 범위 밖" if supply_enabled else "보급 꺼짐 · 지원 범위 밖"


func _timers(site: Dictionary, elapsed: float) -> String:
	var labels := PackedStringArray()
	for entry in [["next_recovery_s", "회복"], ["next_production_s", "생산"]]:
		var due := float(site.get(entry[0], -1))
		if due >= 0:
			labels.append("%s %d초" % [entry[1], maxi(0, ceili(due - elapsed))])
	return " · ".join(labels) if not labels.is_empty() else "회복·생산 예정 없음"


func _activate(id: int) -> void:
	var snapshot: Dictionary = battle.sim.operation_snapshot()
	var site: Dictionary = snapshot.get("sites", {}).get(site_id, {})
	if site.is_empty():
		return
	if id == FOCUS:
		if battle.rig.overview:
			battle.cam_pos = site.point
			battle.rig.clamp_cam()
		elif site_id.begins_with("SYS "):
			battle.view3d.focus_planet(site_id)
		else:
			battle.view3d.focus_facility(site_id)
		battle.view3d.update_focus()
	elif id == ATTACK and _attack_reason().is_empty():
		battle.issue(BattleCommands.make("sector_site_attack", _selected_ids(), -1, site.point, {"site": site_id}))
	elif _control_rows.has(id):
		var control := _control_rows[id]
		var enabled := not bool(site.get("controls", {}).get(control, false))
		battle.issue(BattleCommands.make("sector_facility_control", [], -1, Vector2.ZERO,
			{"site": site_id, "control": control, "enabled": enabled}))
	refresh_site()
