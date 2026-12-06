class_name FleetRenderer
extends Node3D
const P05V3 := preload("res://view/fleet_render/first_operation_v3_formation_geometry.gd")
const P05Schedule := preload("res://view/fleet_render/p05_formation_schedule.gd")
const P05Presentation := preload("res://view/fleet_render/p05_formation_presentation.gd")
const P05Policy := preload("res://core/battle/p05_p07_first_operation.gd")
const P05Dev := preload("res://core/battle/first_operation_dev.gd")
const P05Product := preload("res://scripts/first_operation_source_reference.gd")

# 함대 대량 표시와 전투 연출.
# - 함대 하나 = 함종별 MultiMesh(저폴리 LOD) + 엔진광 MultiMesh. 함선 수는 남은 전력에 비례한다.
# - 전투 상태는 BattleSource로만 읽고 바꾸지 않는다. 연출용 난수는 전투 난수와 분리한다.
# - 사격은 2초 안팎 주기의 일제 포화로 재생한다. 앞줄부터 물결처럼 쏘고 방어막 섬광·피격·격침을 그린다.

# 소리 훅: "volley"(일제 포화), "ship_kill"(함선 격침). 표현 계층이 효과음으로 잇는다.
signal fx_event(kind: String)

const CLASS_NAMES := ["전열함", "화력함", "공성함", "보급_수리함", "전자전함", "호위함", "항모"]
enum { LINE, FIRE, SIEGE, SUPPLY, EW, ESCORT, CARRIER }
# 보고서 v2.5 도판의 함종. 고속정은 기존 호위함 분류를 공유하지만 별도 선체를 쓴다.
const HULL_ROLES := ["line", "artillery", "siege", "supply", "electronic-warfare", "interceptor", "carrier", "fast-craft"]
const FAST_HULL := 7
const HULL_ROOT := "res://assets/ships/fleet-report-v25/"
const HULL_FACTIONS := ["wei", "shu", "wu"]
const CLASS_LABEL := ["전열", "화력", "공성", "보급", "전자전", "호위", "항모"]
const RoleLayout := preload("res://view/fleet_render/fleet_role_layout.gd")
var _role_layout: Dictionary = RoleLayout.load_config()
# 함종별 선체 길이(3D 단위). 원본 모델은 길이 약 1.9.
const CLASS_LEN := [1.15, 1.0, 1.2, 0.9, 0.88, 0.6, 1.25]
const MODEL_LEN := 1.9
# 함선은 3D 모델이 아니라 바닥에 눕힌 평면 위의 셰이더 실루엣이다(`ship_sprite.gdshader`, 참고 영상 방식).
# 평면 길이 = MODEL_LEN, 폭 = SHIP_WIDTH(길이:폭 약 4:1). 실제 크기는 CLASS_LEN과 _ship_xform의 배율이 정한다.
const SHIP_WIDTH := 0.48
const PLANE_K := 1.6   # ship_sprite.gdshader의 PLANE_K와 같아야 한다
const HULL_STRETCH := Vector3(0.75, 1.0, 1.0)   # x = 길이 배율(대열에서 앞뒤 함선이 겹치지 않게)
const CLASS_FAT := [1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0]   # 함종별 폭 미세 조정(실루엣 자체는 셰이더 kind가 정한다)
# 외관(skin): 0 = 아군(유비군), 1 = 적, 2 = 손권군(오). 손권군은 아군이지만 선체·엔진·빔 색을 세력 색(보라)으로 구분한다.
const C_WU_HULL := Color(0.14, 0.1, 0.22)
const C_WU_OUTLINE := Color(0.78, 0.7, 1.0)
const C_WU_ENGINE := Color(0.7, 0.55, 1.0)
const C_WU_TINT := Color(1.0, 0.95, 1.06)
const C_ALLY_HULL := Color(0.09, 0.13, 0.19)
const C_FOE_HULL := Color(0.17, 0.11, 0.1)
const C_ALLY_OUTLINE := Color(0.62, 0.9, 1.0)
const C_FOE_OUTLINE := Color(1.0, 0.72, 0.5)
# 표시 함선 = 정원 × 고정 배율(리뷰 C-1). 손실은 같은 배율로 줄어든다. 화면 숫자는 언제나 실제 척 수다.
# 배율은 설정의 "함선 표시"(낮음·보통·높음)로 고른다(리뷰 C-4, 모바일 성능).
const VIS_RATIOS := [0.35, 0.6, 0.85]

static func vis_ratio() -> float:
	return VIS_RATIOS[clampi(GameSettings.ship_density, 0, VIS_RATIOS.size() - 1)]
const GAP_LAT := 13.0
const GAP_FWD := 25.0
const LAYER_H := 0.34
const LOD_NEAR_ZOOM := 1.05
const WORLD_AABB := AABB(Vector3(-120, -6, -120), Vector3(240, 12, 240))   # 함선이 월드 좌표로 움직이므로 컬링 상자를 전장 전체로 둔다
# 대형 추종(뷰 전용 연출). 함선마다 자기 슬롯 목표를 지연 추종한다. 코어 상태·전역 난수와 무관하다(리뷰 REVIEW-FLEET-VISUAL).
const SIM_STEP := 0.0     # 추종 갱신 주기: 매 프레임(30Hz로 묶으면 75Hz 화면에서 함선이 2프레임 멈췄다 점프한다). 정지한 전대는 갱신하지 않는다
const TAU_MIN := 0.3             # 함선별 추종 시간 상수(초). 모든 함선이 같다: 다르면 지연이 짧은 함선부터 차례로 출발해 보인다
const TAU_MAX := 0.3
const MOVE_EPS := 0.3            # 이 속도(3D 단위/초) 이상이면 항적을 켠다
const YAW_RATE := PI             # 함선 선회 속도(rad/초): 180°를 1초에(PoC FLIP_TIME)
const SPEED_REF := 62.0          # 기준 이동 속도(월드 단위/초, 전술 오버레이의 62와 같다)

const C_ALLY_BEAM := Color(0.42, 0.9, 1.0, 1.0)
const C_FOE_BEAM := Color(1.0, 0.52, 0.28, 1.0)
const C_ALLY_ENGINE := Color(0.42, 0.82, 1.0)
const C_FOE_ENGINE := Color(1.0, 0.52, 0.24)
const C_ALLY_TINT := Color(0.94, 1.0, 1.05)
const C_FOE_TINT := Color(1.07, 0.9, 0.84)
const C_FLASH := Color(2.4, 2.4, 2.6)

class Slot:
	var cls := 0
	var hull := 0
	var ship_type := ""
	var idx := 0
	var pos := Vector3.ZERO      # 현재 월드 위치(대형 추종 결과)
	var home := Vector3.ZERO     # 진형 슬롯(전대 로컬: 전방 -Z, 측면 +X). 전환 중에는 from→goal 진행률 보간값
	var from := Vector3.ZERO     # 전환 시작 때의 home
	var goal := Vector3.ZERO     # 전환 목표 home
	var vel := Vector3.ZERO
	var yaw := 0.0               # 월드 yaw(모델 기준)
	var tau := 0.5
	var trail := 0.0             # 항적 세기 0~1(속도에 따라)
	var trail_sent := 0.0        # 마지막으로 MultiMesh에 쓴 항적 값(변화가 작으면 다시 쓰지 않는다)
	var scl := Vector3.ONE       # 선체 배율(함종·기함)
	var gsz := 0.4               # 엔진광 크기
	var half_len := 0.4
	var rank := 0.0
	var alive := true
	var flag := false
	var flash_until := 0.0
	var hit_t := -10.0

class FleetVis:
	var id := 0
	var side := 0
	var skin := 0
	var faction := ""
	var node: Node3D
	var mmis: Array = []
	var glow: MultiMeshInstance3D
	var slots: Array = []
	var visual_max_ships := 0
	var alive_n := 0
	var volley_t := 0.0
	var dying := false
	var die_acc := 0.0
	var lod := -1
	var formation := -1
	var aim := false              # 조준 중인 적 함대가 있다(함선이 그쪽을 본다)
	var aim_pos := Vector3.ZERO   # 조준 중인 적 함대의 월드 위치(3D)
	var rtotal := 0.0            # 진형 전환 표시 총 시간(초, 0이면 즉시)
	var rk := 1.0                # 전환 진행률 0~1(코어 form_left_s 기준, 표시 전용)
	var rest := 0                # 연속으로 목표에 닿아 있던 갱신 횟수(3 이상이면 갱신 생략)
	var last_pos := Vector3(1e9, 0, 0)
	var last_rot := 1e9
	var acc := 0.0
	var p05: P05Schedule
	var p05_v3: P05V3
	var p05_route := {}
	var p05_from := ""
	var p05_to := ""
	var p05_time := 0.0
	var p05_position := {}
	var p05_origin := Vector2.ZERO
	var p05_heading := 0.0
	var p05_goal := 0.0
	var p05_start := 0.0
	var p05_elapsed := 0.0
	var p05_tick := -1
	var p05_terminal := {}
	var p05_committed := {}

var src: BattleSource
var meshes := [[], []]
var mats := [{}, {}, {}]   # 전투 소속 색상 → 진영 → 함선 재질
var wreck_mat: StandardMaterial3D
var vis := {}
var shots: Array = []
var wrecks: Array = []
var fx_add: FxPool
var fx_mix: FxPool
var beams: BeamPool
var dust: MultiMeshInstance3D
var rng := RandomNumberGenerator.new()
var clock := 0.0
var _detail := -1.0   # 확대 정도에 따른 함선 세부 표현(0~1)
var _missile_last := {}
var _p05_fleet_ids := {}
var _p05_operation_id := ""
var _p05_certified_presentation := false
var _p05_multi_formation := false

func setup(source: BattleSource, default_backdrop := true) -> void:
	src = source
	rng.seed = 20261003
	_load_assets()
	fx_mix = FxPool.new(900, false)
	add_child(fx_mix)
	beams = BeamPool.new(900)
	add_child(beams)
	fx_add = FxPool.new(2600, true)
	add_child(fx_add)
	if default_backdrop:
		_build_dust()
		_build_far_backdrop()

# An operation adapter must explicitly bind its verified operation roster IDs before first update.
# Legacy squadron IDs alone carry no operation identity.
# An optional operation identity selects the authority-clock prototype. Its
# source rows must include operation_id and tick from the same live projection.
# A fresh renderer is needed for another operation or a rewound timeline.
# A committed snapshot is immutable within its tick. A terminal row may carry
# terminal_tick from the operation outcome once its formation is committed.
func enable_p05_formation_routes(fleet_ids: Dictionary, operation_id := "", certified_presentation := false, multi_formation := false) -> bool:
	if certified_presentation and (operation_id.is_empty() or fleet_ids.size() != 1 \
			or fleet_ids.values()[0] != P05Presentation.FLEET_ID):
		return false
	if not _p05_operation_id.is_empty() or not vis.is_empty() or fleet_ids.is_empty() or FileAccess.get_sha256(P05Dev.INPUT_PATHS.roster) != P05Product.INPUT_SHA256.roster:
		return false
	var loaded := P05Policy.load_source()
	if not loaded.ok:
		return false
	var roster: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(P05Dev.INPUT_PATHS.roster))
	var enabled := {}
	for id in fleet_ids:
		var roster_id: String = fleet_ids[id]
		if not id is int or roster_id not in ["RC-LIU-SQ-01", "RC-LIU-SQ-02"]:
			return false
		var fleet: Dictionary = loaded.definition.fleets.filter(func(row): return row.id == roster_id)[0]
		var squad: Dictionary = roster.squadrons.filter(func(row): return row.id == roster_id)[0]
		var spawn: Array = loaded.definition.space.nodes[fleet.spawn]
		var offset: Array = fleet.offset_xy
		enabled[id] = {"fleet": fleet, "squad": squad,
			"spawn_origin": Vector2(spawn[0] + offset[0], spawn[1] + offset[1])}
	_p05_fleet_ids = enabled
	_p05_operation_id = operation_id
	_p05_certified_presentation = certified_presentation
	_p05_multi_formation = multi_formation
	return true


func _p05_build(v: FleetVis, sq: Dictionary) -> void:
	if not _p05_fleet_ids.has(v.id) or sq.side != 0 or sq.get("flip", false) or not is_equal_approx(src.unit_scale(), CameraRig.S):
		return
	if not _p05_operation_id.is_empty() and _p05_authority_tick(sq) < 0:
		return
	var approved: Dictionary = _p05_fleet_ids[v.id]
	var fleet: Dictionary = approved.fleet
	var squad: Dictionary = approved.squad
	var resumed: bool = _p05_certified_presentation and sq.get("formation_resume", false) == true
	var resume_ticks := 0
	if resumed:
		resume_ticks = _p05_resume_ticks(sq, fleet, approved.spawn_origin)
		if resume_ticks < 0:
			return
	elif not _p05_multi_formation and (sq.get("formation_id", "") != fleet.formation_id or sq.form_to != ""):
		return
	if sq.flagship != squad.flagship or (not _p05_multi_formation and sq.ships != fleet.ship_count) or v.slots.size() != int(fleet.ship_count):
		return
	var expected := {}
	for entry: Dictionary in squad.composition:
		expected[entry.ship_type_id] = int(entry.count)
	var counts := {}
	var rows: Array = []
	var scale := src.unit_scale()
	for slot: Slot in v.slots:
		counts[slot.ship_type] = counts.get(slot.ship_type, 0) + 1
		var half := Vector2(slot.half_len, SHIP_WIDTH * slot.scl.z * 0.5) / scale
		rows.append({"id": "%s/%d" % [slot.ship_type, counts[slot.ship_type]], "half": half})
	if counts != expected:
		return
	if _p05_multi_formation:
		var geometry := P05V3.new()
		if not geometry.prepare(fleet.id, rows, fleet.outer_radius):
			return
		v.p05_v3 = geometry
		v.p05 = geometry.schedule
		_p05_update_v3(v, sq, true)
		return
	var schedule: P05Schedule
	if _p05_certified_presentation:
		var presentation := P05Presentation.new()
		if not presentation.prepare_frozen(rows, fleet.outer_radius):
			return
		if resumed:
			presentation.restore_progress(resume_ticks)
			v.p05_time = float(presentation.sample_index) / P05Presentation.RATE
		schedule = presentation
	else:
		schedule = P05Schedule.new()
		if not schedule.prepare(fleet.id, rows, fleet.outer_radius):
			return
	v.p05 = schedule
	v.p05_from = fleet.formation_id
	v.p05_to = fleet.allowed_formations[1]
	v.p05_origin = sq.pos
	v.p05_heading = sq.heading
	if not _p05_operation_id.is_empty():
		v.p05_tick = _p05_authority_tick(sq)
		if _p05_certified_presentation:
			v.p05_committed = sq.duplicate(true)
	v.p05_position = schedule.sample(v.p05_time)
	_p05_homes(v)


func _p05_update_v3(v: FleetVis, sq: Dictionary, initialize := false) -> bool:
	var tick := _p05_authority_tick(sq)
	if tick < v.p05_tick:
		return true
	var geometry := v.p05_v3
	var state: Dictionary = sq.get("formation_v3", {})
	var interrupted: Dictionary = state.get("interrupted", {})
	var active: Dictionary = state.get("active", {})
	var points := {}
	if not interrupted.is_empty():
		points = geometry.sample(interrupted.source, interrupted.target, interrupted.elapsed_ticks)
	elif not active.is_empty() and geometry.accepts(active.source, active.target):
		if v.p05_route.get("start_tick", -1) != active.start_tick:
			v.p05_route = active.duplicate()
			v.p05_time = 0.0
		if initialize:
			v.p05_time = float(active.elapsed_ticks) / 10.0
			points = geometry.sample(active.source, active.target, active.elapsed_ticks)
		else:
			var advance := geometry.advance(active.source, active.target, active.elapsed_ticks, v.p05_time)
			if advance.ok:
				v.p05_time = advance.cursor
				points = advance.positions
	elif not v.p05_route.is_empty():
		var advance := geometry.advance(v.p05_route.source, v.p05_route.target, 50, v.p05_time)
		if advance.ok:
			v.p05_time = advance.cursor
			points = advance.positions
		if v.p05_time >= 5.0:
			v.p05_route.clear()
	else:
		points = geometry.sample(geometry.source_id, geometry.target_id, 50 if sq.formation_id == geometry.target_id else 0)
	v.p05_tick = tick
	if not points.is_empty() and points != v.p05_position:
		v.p05_position = points
		_p05_homes(v)
		v.rest = 0
	return true


func _p05_resume_ticks(sq: Dictionary, fleet: Dictionary, spawn_origin: Vector2) -> int:
	var remaining: Variant = sq.get("form_left_s")
	if typeof(remaining) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(remaining):
		return -1
	if remaining == 0.0 and sq.form_to == "" and sq.formation_id == fleet.formation_id:
		return 0
	if sq.pos != spawn_origin or not is_equal_approx(sq.heading, deg_to_rad(fleet.heading_deg)) 			or sq.dead or sq.ships != sq.max_ships or sq.get("has_move", false):
		return -1
	if remaining == 0.0 and sq.form_to == "" and sq.formation_id == fleet.allowed_formations[1] and sq.tick >= 51:
		return 50
	var ticks := roundi((P05Schedule.DURATION - float(remaining)) * 10.0)
	if sq.formation_id != fleet.formation_id or sq.form_to != fleet.allowed_formations[1] 			or ticks < 1 or ticks > 49 or sq.tick <= ticks or not is_equal_approx(remaining, (50 - ticks) / 10.0):
		return -1
	return ticks

func _p05_homes(v: FleetVis) -> void:
	var scale := src.unit_scale()
	for i in v.slots.size():
		var slot: Slot = v.slots[i]
		var point: Vector2 = v.p05_position[v.p05.rows[i].id]
		slot.home = Vector3(point.y * scale, slot.home.y, -point.x * scale)


func _p05_authority_tick(sq: Dictionary) -> int:
	var tick: Variant = sq.get("tick")
	if sq.get("operation_id") != _p05_operation_id or typeof(tick) != TYPE_INT:
		return -1
	return tick


func _p05_accept_presentation(v: FleetVis, sq: Dictionary, dt: float) -> bool:
	if not is_finite(dt) or dt <= 0.0:
		return false
	var tick := _p05_authority_tick(sq)
	if tick < v.p05_tick:
		return false
	if tick == v.p05_tick:
		return sq == v.p05_committed
	if not v.p05_terminal.is_empty():
		return false
	var remaining: Variant = sq.get("form_left_s")
	if typeof(remaining) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(remaining) \
			or remaining < 0.0 or remaining > P05Schedule.DURATION:
		return false
	var current: Variant = sq.get("formation_id")
	var target: Variant = sq.get("form_to")
	if current not in [v.p05_from, v.p05_to] or target not in ["", v.p05_to] 			or (target == "" and remaining != 0.0) 			or (target != "" and (current != v.p05_from or remaining <= 0.0)):
		return false
	if target != "" and v.p05_committed.form_to == target 			and remaining > v.p05_committed.form_left_s:
		return false
	v.p05_tick = tick
	v.p05_committed = sq.duplicate(true)
	return true


func _p05_present(v: FleetVis, sq: Dictionary, dt: float) -> bool:
	var path: P05Presentation = v.p05 as P05Presentation
	var settled: bool = sq.form_to == "" and sq.formation_id == v.p05_to
	var active: bool = sq.form_to == v.p05_to and sq.formation_id == v.p05_from and sq.form_left_s > 0.0
	if not active and not settled:
		if sq.form_to == "" and sq.formation_id == v.p05_from and path.sample_index == 0:
			return true
		v.p05 = null
		_reform(v, sq)
		return false
	var confirmed := P05Schedule.DURATION if settled else P05Schedule.DURATION - float(sq.form_left_s)
	if settled and sq.get("terminal_tick") == v.p05_tick:
		v.p05_terminal = sq.duplicate(true)
	if path.consume(confirmed, dt):
		v.p05_time = float(path.sample_index) / P05Presentation.RATE
		v.p05_position = path.sample(v.p05_time)
		_p05_homes(v)
		v.rest = 0
	v.formation = sq.formation
	return true


func _p05_update(v: FleetVis, sq: Dictionary, dt: float) -> bool:
	if v.p05 == null:
		return false
	var current: String = sq.get("formation_id", "")
	var target: String = sq.form_to if sq.form_to != "" else current
	if target not in [v.p05_from, v.p05_to] or sq.get("flip", false) or v.aim or sq.dead 			or sq.ships != sq.max_ships or sq.pos != v.p05_origin or sq.heading != v.p05_heading:
		# The certificate covers stationary, fixed-heading, no-loss formations.
		v.p05 = null
		_reform(v, sq)
		return false
	if v.p05 is P05Presentation:
		return _p05_present(v, sq, dt)
	var goal := P05Schedule.DURATION if target == v.p05_to else 0.0
	var requested := goal
	if _p05_operation_id.is_empty():
		if goal != v.p05_goal:
			v.p05_start = v.p05_time
			v.p05_elapsed = 0.0
			v.p05_goal = goal
		v.p05_elapsed += maxf(0.0, dt)
		requested = move_toward(v.p05_start, goal, v.p05_elapsed)
	else:
		var remaining: Variant = sq.get("form_left_s")
		if typeof(remaining) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(remaining) \
				or remaining < 0.0 or remaining > P05Schedule.DURATION:
			return true
		if current not in [v.p05_from, v.p05_to] or (sq.form_to != "" and (current == target or remaining <= 0.0)) \
				or (sq.form_to == "" and remaining != 0.0):
			return true
		v.p05_tick = _p05_authority_tick(sq)
		var terminal_tick: Variant = sq.get("terminal_tick")
		if typeof(terminal_tick) == TYPE_INT and terminal_tick == v.p05_tick and sq.form_to == "":
			v.p05_terminal = sq.duplicate(true)
		if sq.form_to != "":
			requested = P05Schedule.DURATION - remaining if goal > 0.0 else float(remaining)
	v.p05_time = v.p05.advance(v.p05_time, requested, v.p05_position)
	v.p05_position = v.p05.sample(v.p05_time)
	_p05_homes(v)
	v.formation = sq.formation
	v.rest = 0
	return true



func _load_assets() -> void:
	var plane := PlaneMesh.new()
	plane.size = Vector2(MODEL_LEN * PLANE_K, SHIP_WIDTH)   # 뒤쪽 (PLANE_K-1)/PLANE_K 구간은 항적 자리
	plane.center_offset = Vector3(MODEL_LEN * (PLANE_K - 1.0) * 0.5, 0.0, 0.0)   # 선체 중심이 원점에 오게
	for lod in 2:
		meshes[lod] = []
		for hull in HULL_ROLES:
			meshes[lod].append(plane)
	var sh := load("res://view/fleet_render/ship_sprite.gdshader") as Shader
	for side in mats.size():
		var fallback: Array[ShaderMaterial] = []
		for hull in HULL_ROLES.size():
			var c := ESCORT if hull == FAST_HULL else hull
			var m := ShaderMaterial.new()
			m.shader = sh
			m.set_shader_parameter("hull_color", [C_ALLY_HULL, C_FOE_HULL, C_WU_HULL][side])
			m.set_shader_parameter("rim_color", [C_ALLY_OUTLINE, C_FOE_OUTLINE, C_WU_OUTLINE][side])
			m.set_shader_parameter("fat", CLASS_FAT[c])
			m.set_shader_parameter("kind", c)
			# Unknown factions use the Han imperial escort.
			var texture := load(HULL_ROOT + "han/imperial-falcon.png") as Texture2D
			m.set_shader_parameter("ship_tex", texture)
			m.set_shader_parameter("use_tex", true)
			fallback.append(m)
		mats[side][""] = fallback
		for faction in HULL_FACTIONS:
			var faction_mats: Array[ShaderMaterial] = []
			for hull in HULL_ROLES.size():
				var m := fallback[hull].duplicate() as ShaderMaterial
				var texture := load(HULL_ROOT + faction + "/" + HULL_ROLES[hull] + ".png") as Texture2D
				m.set_shader_parameter("ship_tex", texture)
				m.set_shader_parameter("use_tex", true)
				faction_mats.append(m)
			mats[side][faction] = faction_mats
	wreck_mat = StandardMaterial3D.new()
	wreck_mat.albedo_color = Color(0.09, 0.08, 0.08)
	wreck_mat.emission_enabled = true
	wreck_mat.emission = Color(1.0, 0.35, 0.1)
	wreck_mat.emission_energy_multiplier = 0.2
	wreck_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA

func _build_far_backdrop() -> void:
	# 넓은 화면·원거리 확대에서 전장 배경판 바깥이 보이지 않도록 아래에 더 큰 원경판을 깐다.
	var ws := src.world_size() * src.unit_scale()
	var far := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = ws * 3.2
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_texture = load("res://assets/backgrounds/red_cliffs_starfield_v1.png")
	m.albedo_color = Color(0.32, 0.38, 0.46)
	m.uv1_scale = Vector3(2.0, 2.0, 1.0)
	m.texture_repeat = true
	plane.material = m
	far.mesh = plane
	far.position = src.to3(src.world_size() * 0.5, -6.0)
	far.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(far)

func _build_dust() -> void:
	# 함대 평면 위아래에 흩어진 먼지와 원거리 별. 화면을 옮길 때 시차로 깊이가 보인다.
	var ws := src.world_size()
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	mm.mesh = quad
	var n := 1400
	mm.instance_count = n
	for i in n:
		var p := Vector2(rng.randf() * ws.x, rng.randf() * ws.y)
		var y := rng.randf_range(-0.8, 7.0) if i % 3 else rng.randf_range(-0.9, -0.2)
		var s := rng.randf_range(0.04, 0.12) * (1.6 if rng.randf() < 0.04 else 1.0)
		mm.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ONE * s), src.to3(p, y)))
		var warm := rng.randf() < 0.18
		mm.set_instance_color(i, Color(1.0, 0.85, 0.6) if warm else Color(0.7, 0.85, 1.0))
		mm.set_instance_custom_data(i, Color(0.0, 0.0, rng.randf(), rng.randf_range(0.15, 0.55)))
	dust = MultiMeshInstance3D.new()
	dust.multimesh = mm
	var mat := ShaderMaterial.new()
	mat.shader = load("res://view/fleet_render/fx_sprite_add.gdshader")
	dust.material_override = mat
	dust.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(dust)

# ------------------------------------------------------------ formation
# 진형 이름 순서는 POC FORM_NAMES와 같다.
func formation_points(kind: int, n: int) -> Array:
	var per := ceili(n / 2.0)
	var base := _pattern(kind, per)
	var pts := []
	for i in n:
		var layer := i % 2
		var p: Vector2 = base[mini(i / 2, base.size() - 1)]
		var off := Vector2(GAP_FWD * 0.5, GAP_LAT * 0.5) if layer == 1 else Vector2.ZERO
		pts.append(Vector3(p.x + off.x, (LAYER_H if layer == 1 else -LAYER_H * 0.5), p.y + off.y))
	var c := Vector3.ZERO
	for p in pts:
		c += p
	c /= maxf(1.0, pts.size())
	for i in pts.size():
		pts[i] = Vector3(pts[i].x - c.x, pts[i].y, pts[i].z - c.z)
	return pts

func _pattern(kind: int, m: int) -> Array:
	var out := []
	match kind:
		4: # 원진
			var ring := 0
			while out.size() < m:
				var cnt := 1 if ring == 0 else ring * 7
				for k in cnt:
					if out.size() >= m:
						break
					var a := TAU * k / cnt + ring * 0.3
					out.append(Vector2(cos(a), sin(a)) * ring * GAP_LAT * 1.25)
				ring += 1
			return out
		3, 9: # 종진, 장사진
			var cols := 3 if kind == 3 else 2
			for k in m:
				var r := k / cols
				var cc := k % cols - (cols - 1) * 0.5
				var wob := sin(r * 0.5) * GAP_LAT * 0.6 if kind == 9 else 0.0
				out.append(Vector2(-r * GAP_FWD * 0.85, cc * GAP_LAT * 1.2 + wob))
			return out
	var cols := ceili(sqrt(m * (1.4 if kind == 2 else 3.0)))
	for k in m:
		var r := k / cols
		var c := k % cols
		var cc := c - (cols - 1) * 0.5
		var f := -r * GAP_FWD
		var l := cc * GAP_LAT
		match kind:
			1: f -= absf(cc) * GAP_FWD * 0.5   # 쐐기진
			5: f += absf(cc) * GAP_FWD * 0.42  # 학익진
			6: f += cc * GAP_FWD * 0.3         # 사선진
			7: l += (GAP_LAT * 0.5 if r % 2 == 1 else 0.0)  # 어린진
			8: f += absf(cc) * GAP_FWD * 0.5 - (cols * 0.5) * GAP_FWD * 0.2  # 안행진
		out.append(Vector2(f, l))
	return out

# 편성이 있는 전대(시나리오 salvo 규칙)는 화면 함선 = 실제 척 수, 함종도 편성대로다. 안개 속 적 접촉·POC는 편성이 없어 아래 _assign_class를 쓴다.
# 선체 생성 순서. 실제 위치는 _role_points가 함종 역할에 따라 정한다.
const REAL_ORDER := [LINE, SIEGE, FIRE, EW, CARRIER, SUPPLY, ESCORT]
func _real_ship_ids(counts: Dictionary) -> Array:
	var out := []
	var ids := counts.keys()
	ids.sort()
	for c in REAL_ORDER:
		for t in ids:
			var model: String = ScenarioRoster.SHIP_TYPES.get(t, {}).get("model", "")
			var k := CLASS_NAMES.find(model) if model != "" else ESCORT   # 고속정은 편제상 호위함으로 분류한다
			if k == c:
				for i in (counts[t] as Array).reduce(func(a, b): return a + b, 0):
					out.append(t)
	return out

func _real_classes(counts: Dictionary) -> Array:
	return _real_ship_ids(counts).map(func(t): return _model_class(t))

func _model_class(t: String) -> int:
	var model: String = ScenarioRoster.SHIP_TYPES.get(t, {}).get("model", "")
	return CLASS_NAMES.find(model) if model != "" else ESCORT

# 기존 진형의 점을 그대로 사용하되 함종에 알맞은 자리로 대응시킨다.
# 좌표: 전방 +x, 양익 ±z. 부족한 자리는 가장 가까운 가용 자리로 배치한다.
# 순서는 보호가 필요한 지원함 → 외곽 초계 → 전열 → 화력선이다.
# 우선순위·선호 좌표 정본: data/fleet-role-layout.md (렌더러 생성 시 한 번 읽는다).

func _role_points(pts: Array, ship_ids: Array) -> Array:
	if ship_ids.is_empty():
		return pts
	var lo := INF
	var hi := -INF
	var width := 1.0
	for p: Vector3 in pts:
		lo = minf(lo, p.x)
		hi = maxf(hi, p.x)
		width = maxf(width, absf(p.z))
	var depth := maxf(1.0, hi - lo)
	var free := range(pts.size())
	var out := []
	out.resize(pts.size())
	var roles: Array = _role_layout.order.duplicate()
	for t in ship_ids:
		if not roles.has(t):
			roles.append(t)
	for t in roles:
		var balance := 0
		var coordinates: Array = _role_layout.targets.get(t, [0.5, 0.5])
		var target := Vector2(float(coordinates[0]), float(coordinates[1]))
		for i in ship_ids.size():
			if ship_ids[i] != t:
				continue
			var best := -1
			var score := INF
			for j in free:
				var p: Vector3 = pts[j]
				var front := (p.x - lo) / depth
				var edge := absf(p.z) / width
				var side := signf(p.z)
				var cost := 2.0 * pow(front - target.x, 2) + pow(edge - target.y, 2)
				cost += 0.12 * maxf(0.0, balance * side) # 같은 함종은 좌우 균형
				if cost < score:
					score = cost
					best = j
			out[i] = pts[best]
			balance += int(signf(pts[best].z))
			free.erase(best)
	return out

func _assign_real(pts: Array, types: Array, flag: bool, ordered := false) -> Array:
	var idx := range(pts.size())
	if not ordered:
		idx.sort_custom(func(a, b): return pts[a].x > pts[b].x)
	var lo := INF
	var hi := -INF
	for p: Vector3 in pts:
		lo = minf(lo, p.x)
		hi = maxf(hi, p.x)
	var out := []
	out.resize(pts.size())
	for i in idx.size():
		out[idx[i]] = {"cls": types[i], "rank": (hi - pts[idx[i]].x) / maxf(1.0, hi - lo)}
	if flag:
		var best := 0
		for i in pts.size():
			if Vector2(pts[i].x, pts[i].z).length() < Vector2(pts[best].x, pts[best].z).length():
				best = i
		out[best]["flag"] = true
	return out

func _assign_class(pts: Array, flag: bool, seed_v: int) -> Array:
	var r := RandomNumberGenerator.new()
	r.seed = seed_v
	var minf_ := 1e9
	var maxf_ := -1e9
	var maxl := 1.0
	for p in pts:
		minf_ = minf(minf_, p.x)
		maxf_ = maxf(maxf_, p.x)
		maxl = maxf(maxl, absf(p.z))
	var span := maxf(1.0, maxf_ - minf_)
	var out := []
	var carriers := 0
	for p in pts:
		var rank: float = (maxf_ - p.x) / span
		var edge: float = absf(p.z) / maxl
		var c := FIRE
		if rank < 0.2:
			c = LINE
		elif edge > 0.86:
			c = ESCORT
		elif rank > 0.78 and edge < 0.4 and carriers < pts.size() / 9:
			c = CARRIER
			carriers += 1
		elif rank > 0.6:
			c = [SUPPLY, EW, SIEGE, FIRE][r.randi() % 4]
		elif r.randf() < 0.35:
			c = LINE
		out.append({"cls": c, "rank": rank})
	if flag:
		var best := 0
		var bd := 1e9
		for i in pts.size():
			var d: float = Vector2(pts[i].x, pts[i].z).length()
			if d < bd:
				bd = d
				best = i
		out[best].cls = LINE
		out[best]["flag"] = true
	return out

# ------------------------------------------------------------ 대형 추종 (뷰 전용)
# 함선은 모두 같은 시간 상수로 자기 슬롯을 따라간다(동시 출발·평행 진로). 흔들림·난수 편차·회피 변위는 없다.
# 함선 방향은 전대 방향을 공유하고, 조준 중인 적 함대가 있으면 모두 같은 방향(함대 중심 → 적 중심)을 본다(진형 배치는 그대로).
# 이동 중에도 슬롯 간격은 정지 때와 같다(이동 늘림 없음, PoC 사용자 결정). 코어 상태·전투 난수에 닿지 않는다.
func _can_aim_hulls(_sq: Dictionary) -> bool:
	return true

func _follow(v: FleetVis, sq: Dictionary, dt: float) -> void:
	if dt <= 0.0:
		return
	v.acc += dt
	if v.acc < SIM_STEP:
		return
	var step := minf(v.acc, 0.25)
	v.acc = 0.0
	var fpos := src.to3(sq.pos)
	var frot := -float(sq.heading) - PI * 0.5
	var fvel := (fpos - v.last_pos) / step if v.last_pos.x < 1e8 else Vector3.ZERO   # 전대 속도: 지수 추종의 정상 지연(속도×tau)을 목표에 미리 더해 상쇄한다
	var moved := fpos.distance_squared_to(v.last_pos) > 1e-8 or absf(frot - v.last_rot) > 1e-5
	v.last_pos = fpos
	v.last_rot = frot
	if not moved and v.rest >= 3 and not v.aim:
		return
	var fb := Basis(Vector3.UP, frot)
	var fs := -1.0 if bool(sq.get("flip", false)) else 1.0
	var h_fleet := -float(sq.heading) - PI   # 전대 방향의 모델 yaw
	var maxerr := 0.0
	var maxtr := 0.0
	var maxyaw := 0.0
	var ym := YAW_RATE * step
	var aim_yaw := -atan2(v.aim_pos.z - fpos.z, v.aim_pos.x - fpos.x) - PI   # 조준 중이면 함대 중심에서 적 함대 중심 쪽(함선 전부 같은 방향)
	var eps2 := MOVE_EPS * MOVE_EPS
	var inv := 1.0 / step
	var gl := v.glow.multimesh
	var gi := -1
	for s: Slot in v.slots:
		gi += 1
		if not s.alive:
			continue
		var t := fpos + fb * Vector3(s.home.x * fs, s.home.y, s.home.z * fs) + fvel * s.tau
		var follow_weight := 1.0 if v.p05 != null else step / (s.tau + step)
		var d := (t - s.pos) * follow_weight   # 지수 추종의 유리 근사(안정, 오버슈트 없음)
		s.pos += d
		s.vel = d * inv
		maxerr = maxf(maxerr, (t - s.pos).length_squared())
		var want := h_fleet
		if v.aim:
			want = aim_yaw
		var dy := wrapf(want - s.yaw, -PI, PI)
		s.yaw += clampf(dy, -ym, ym)
		maxyaw = maxf(maxyaw, absf(wrapf(want - s.yaw, -PI, PI)))
		var c := cos(s.yaw)
		var sn := sin(s.yaw)
		var mm: MultiMesh = v.mmis[s.hull].multimesh
		mm.set_instance_transform(s.idx, _xform_cs(s, c, sn))
		s.trail += (smoothstep(MOVE_EPS, 2.5, s.vel.length()) - s.trail) * 0.3
		maxtr = maxf(maxtr, s.trail)
		var visible_trail := s.trail if s.trail > 0.02 else 0.0
		if absf(visible_trail - s.trail_sent) > 0.02:
			s.trail_sent = visible_trail
			mm.set_instance_custom_data(s.idx, Color(visible_trail, 0.0, 0.0, 0.0))
		# 엔진광은 선미(전방의 반대)에: 전방 = (-cos yaw, 0, sin yaw)
		gl.set_instance_transform(gi, Transform3D(Basis.from_scale(Vector3.ONE * s.gsz), s.pos + Vector3(c, 0.0, -sn) * (s.half_len * 0.98)))
	v.rest = v.rest + 1 if (maxerr < 0.0004 and maxtr < 0.02 and maxyaw < 0.002) else 0

# 진형 전환 때도 함종 역할을 유지한다. 격침 슬롯도 배정에 포함해 빈자리는 그대로 남긴다.
func _reform(v: FleetVis, sq: Dictionary) -> void:
	v.formation = sq.formation
	v.rest = 0
	v.rtotal = float(sq.get("form_left_s", 0.0)) if sq.get("form_to", "") != "" else 0.0
	v.rk = 0.0 if v.rtotal > 0.0 else 1.0
	var n := v.slots.size()
	if n == 0:
		return
	var pts := formation_points(sq.formation, n)
	var ship_ids := v.slots.map(func(s): return s.ship_type)
	if ship_ids.any(func(t): return t != ""):
		pts = _role_points(pts, ship_ids)
	var S := src.unit_scale()
	var minf_ := 1e9
	var maxf_ := -1e9
	for p in pts:
		minf_ = minf(minf_, p.x)
		maxf_ = maxf(maxf_, p.x)
	var span := maxf(1.0, maxf_ - minf_)
	for i in n:
		var s: Slot = v.slots[i]
		var p: Vector3 = pts[i]
		s.rank = (maxf_ - p.x) / span   # 앞줄 = 0(일제사격 출발점·격침 순서가 새 진형 기준이 되게)
		s.from = s.home   # 지금 보이는 위치에서 새 목표로(전환 중 재명령·취소도 부드럽게)
		s.goal = Vector3(p.z * S, p.y, -p.x * S)
		s.home = s.goal if v.rtotal <= 0.0 else s.from

# 전환 중에는 코어 남은 시간(form_left_s)에 맞춰 슬롯을 현재 모양에서 목표 모양으로 진행시킨다(5초, 팔진 2.5초 - 투영 값 그대로, 표시 전용).
func _form_progress(v: FleetVis, sq: Dictionary) -> void:
	if v.rk >= 1.0:
		return
	var k := 1.0
	if v.rtotal > 0.0 and sq.get("form_to", "") != "":
		k = clampf(1.0 - float(sq.get("form_left_s", 0.0)) / v.rtotal, 0.0, 1.0)
	if k == v.rk:
		return
	v.rk = k
	v.rest = 0
	for s: Slot in v.slots:
		if s.alive:
			s.home = s.from.lerp(s.goal, k)

# ------------------------------------------------------------ fleets
func _hull_lod(_fleet: FleetVis, near: bool) -> int:
	return 0 if near else 1

func _hull_mesh(_fleet: FleetVis, hull: int, lod: int) -> Mesh:
	return meshes[lod][hull]

func _hull_material(_fleet: FleetVis, _hull: int, _lod: int, material: Material) -> Material:
	return material

func _make_vis(sq: Dictionary) -> FleetVis:
	var v := FleetVis.new()
	v.id = sq.id
	v.side = sq.side
	v.skin = 2 if (sq.side == 0 and sq.faction == "wu") else sq.side
	v.faction = ScenarioRoster.FACTION_KEY.get(sq.faction, sq.faction)
	v.node = Node3D.new()
	v.node.name = "FleetVis-%d" % sq.id
	add_child(v.node)
	_build_slots(v, sq)
	return v

func _size_slot(s: Slot) -> void:
	var length: float = CLASS_LEN[s.cls] * (1.8 if s.flag else 1.0)
	s.half_len = length * HULL_STRETCH.x * 0.5
	s.scl = HULL_STRETCH * (length / MODEL_LEN)

func _build_slots(v: FleetVis, sq: Dictionary) -> void:
	for m in v.mmis:
		if m:
			m.queue_free()
	if v.glow:
		v.glow.queue_free()
	v.mmis = []
	v.slots = []
	v.formation = sq.formation
	var ship_ids := _real_ship_ids(sq.get("counts", {}))
	var types := ship_ids.map(func(t): return _model_class(t))
	v.visual_max_ships = int(sq.get("visual_max_ships", 0))
	var visual_size: float = float(v.visual_max_ships) if v.visual_max_ships > 0 else sq.max_ships
	var n := types.size() if not types.is_empty() else maxi(12, roundi(visual_size * vis_ratio()))
	var layout := int(sq.formation)
	if _p05_multi_formation and _p05_fleet_ids.has(v.id):
		var canonical: String = _p05_fleet_ids[v.id].fleet.formation_id
		layout = BattleRules.FORM_SHAPE[int(canonical.get_slice("-", 1)) - 1]
	elif _p05_certified_presentation and sq.get("formation_resume", false) == true and _p05_fleet_ids.has(v.id) \
			and _p05_resume_ticks(sq, _p05_fleet_ids[v.id].fleet, _p05_fleet_ids[v.id].spawn_origin) >= 0:
		# Slot role and flagship sizing must match the original launch geometry.
		var canonical: String = _p05_fleet_ids[v.id].fleet.formation_id
		layout = BattleRules.FORM_SHAPE[int(canonical.get_slice("-", 1)) - 1]
	var pts := formation_points(layout, n)
	pts = _role_points(pts, ship_ids)
	var cls := _assign_real(pts, types, sq.flagship, true) if not types.is_empty() else _assign_class(pts, sq.flagship, sq.id * 7919)
	var S := src.unit_scale()
	var per_class := []
	per_class.resize(HULL_ROLES.size())
	for i in per_class.size():
		per_class[i] = []
	var jr := RandomNumberGenerator.new()
	jr.seed = sq.id * 104729
	for i in pts.size():
		var s := Slot.new()
		s.cls = cls[i].cls
		s.ship_type = ship_ids[i] if not ship_ids.is_empty() else ""
		s.hull = FAST_HULL if s.ship_type == "SHP-08" else s.cls
		s.rank = cls[i].rank
		s.flag = cls[i].get("flag", false)
		var p: Vector3 = pts[i]
		# 함대 로컬 공간: 전방 = -Z, 측면 = +X (POC _build_fleet_3d와 같은 축)
		s.home = Vector3(p.z * S, p.y, -p.x * S)
		s.tau = TAU_MIN
		_size_slot(s)
		s.gsz = s.half_len * (0.6 if s.cls != ESCORT else 0.5)
		s.idx = per_class[s.hull].size()
		per_class[s.hull].append(s)
		v.slots.append(s)
	_p05_build(v, sq)
	var fpos := src.to3(sq.pos)
	var frot := -float(sq.heading) - PI * 0.5
	for s in v.slots:
		s.pos = _target(s, fpos, frot, bool(sq.get("flip", false)))
		s.yaw = -float(sq.heading) - PI
	v.last_pos = fpos
	v.last_rot = frot
	var faction: String = sq.get("faction", "")
	faction = ScenarioRoster.FACTION_KEY.get(faction, faction)
	var hull_materials: Array = mats[v.skin].get(faction, mats[v.skin][""])
	for c in HULL_ROLES.size():
		var list: Array = per_class[c]
		if list.is_empty():
			v.mmis.append(null)
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = true
		mm.mesh = _hull_mesh(v, c, 1)
		mm.instance_count = list.size()
		var tint: Color = [C_ALLY_TINT, C_FOE_TINT, C_WU_TINT][v.skin]
		for s in list:
			mm.set_instance_transform(s.idx, _ship_xform(s))
			mm.set_instance_color(s.idx, tint)
		var mi := MultiMeshInstance3D.new()
		mi.multimesh = mm
		mi.custom_aabb = WORLD_AABB
		mi.material_override = hull_materials[c]
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		v.node.add_child(mi)
		v.mmis.append(mi)
	# 엔진광
	var gm := MultiMesh.new()
	gm.transform_format = MultiMesh.TRANSFORM_3D
	gm.use_colors = true
	gm.use_custom_data = true
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	gm.mesh = quad
	gm.instance_count = v.slots.size()
	var ec: Color = [C_ALLY_ENGINE, C_FOE_ENGINE, C_WU_ENGINE][v.skin]
	for i in v.slots.size():
		var s: Slot = v.slots[i]
		var sz := s.half_len * (0.6 if s.cls != ESCORT else 0.5)
		gm.set_instance_transform(i, _glow_xform(s, sz))
		gm.set_instance_color(i, ec)
		gm.set_instance_custom_data(i, Color(0.0, 0.0, jr.randf(), 0.75 if s.cls != ESCORT else 0.55))
	v.glow = MultiMeshInstance3D.new()
	v.glow.multimesh = gm
	var gmat := ShaderMaterial.new()
	gmat.shader = load("res://view/fleet_render/fx_sprite_add.gdshader")
	v.glow.material_override = gmat
	v.glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	v.glow.custom_aabb = WORLD_AABB
	v.node.add_child(v.glow)
	v.alive_n = v.slots.size()
	v.lod = 1

func _ship_xform(s: Slot) -> Transform3D:
	return _xform_cs(s, cos(s.yaw), sin(s.yaw))

# 회전 행렬 Basis(UP, yaw)와 배율을 직접 조립한다(갱신 루프의 비용을 줄이려고).
func _xform_cs(s: Slot, c: float, sn: float) -> Transform3D:
	return Transform3D(Basis(Vector3(c * s.scl.x, 0.0, -sn * s.scl.x), Vector3(0.0, s.scl.y, 0.0), Vector3(sn * s.scl.z, 0.0, c * s.scl.z)), s.pos)

# 선체 전방(월드). 모델 yaw a = -h - PI 이므로 전방각 h = -a - PI, 전방 = (cos h, 0, sin h).
func _fwd(s: Slot) -> Vector3:
	var h := -s.yaw - PI
	return Vector3(cos(h), 0.0, sin(h))

func _glow_xform(s: Slot, sz: float) -> Transform3D:
	return Transform3D(Basis.from_scale(Vector3.ONE * sz), s.pos - _fwd(s) * (s.half_len * 0.98))

# 슬롯 목표(월드): 전대 위치 + 전대 회전 x 슬롯
# 제자리 반전한 함대는 슬롯을 점대칭으로 뒤집어 읽는다(방향이 180° 돌아도 함선 위치가 그대로다)
func _target(s: Slot, fpos: Vector3, frot: float, flip := false) -> Vector3:
	return fpos + Basis(Vector3.UP, frot) * (s.home * Vector3(-1.0, 1.0, -1.0) if flip else s.home)

func _hide_slot(v: FleetVis, s: Slot) -> void:
	s.alive = false
	v.alive_n -= 1
	var mi: MultiMeshInstance3D = v.mmis[s.hull]
	if mi:
		mi.multimesh.set_instance_transform(s.idx, Transform3D(Basis.from_scale(Vector3.ZERO), s.pos))
	var gi := v.slots.find(s)
	v.glow.multimesh.set_instance_custom_data(gi, Color(0, 0, 0, 0))

func slot_world(_v: FleetVis, s: Slot) -> Vector3:
	return s.pos

func bow_world(_v: FleetVis, s: Slot) -> Vector3:
	return s.pos + _fwd(s) * s.half_len

# 지금 화면에 살아 있는 표시 함선 수(성능 측정용, 규칙 값 아님)
func visible_ship_count() -> int:
	var n := 0
	for k in vis:
		n += (vis[k] as FleetVis).alive_n
	return n

func composition(id: int) -> Array:
	# 함종별 남은 표시 척수 [[라벨, 수], ...]
	var v: FleetVis = vis.get(id)
	var cnt := []
	cnt.resize(CLASS_NAMES.size())
	cnt.fill(0)
	if v:
		for s in v.slots:
			if s.alive:
				cnt[s.cls] += 1
	var out := []
	for c in [LINE, FIRE, CARRIER, ESCORT, EW, SUPPLY, SIEGE]:
		if cnt[c] > 0:
			out.append([CLASS_LABEL[c], cnt[c], c])
	return out

# ------------------------------------------------------------ frame
func update(dt: float) -> void:
	# 강조 포화의 화면 흔들림(카메라 오프셋만 건드린다. 실제 시간으로 줄인다)
	var cam := src.camera()
	if cam:
		shake = maxf(0.0, shake - get_process_delta_time() / maxf(0.001, Engine.time_scale) * 0.9)
		cam.h_offset = rng.randf_range(-1.0, 1.0) * shake
		cam.v_offset = rng.randf_range(-1.0, 1.0) * shake
	clock += dt
	var sqs := src.squadrons()
	var seen := {}
	var by_id := {}
	for sq in sqs:
		seen[sq.id] = true
		by_id[sq.id] = sq
		if vis.has(sq.id) and vis[sq.id].visual_max_ships != int(sq.get("visual_max_ships", 0)):
			_free_vis(vis[sq.id])
			vis.erase(sq.id)
		if not vis.has(sq.id):
			vis[sq.id] = _make_vis(sq)
	for id in vis.keys():
		if not seen.has(id):
			_free_vis(vis[id])
			vis.erase(id)
	var near := src.zoom() >= LOD_NEAR_ZOOM
	var detail := smoothstep(1.0, 1.9, src.zoom())
	if absf(detail - _detail) > 0.01:
		_detail = detail
		for side in mats:
			for hull_materials in side.values():
				for m: ShaderMaterial in hull_materials:
					m.set_shader_parameter("detail", detail)
	for sq in sqs:
		var v: FleetVis = vis[sq.id]
		if v.p05_v3 != null:
			if _p05_authority_tick(sq) < v.p05_tick:
				continue
		elif v.p05 is P05Presentation:
			if not _p05_accept_presentation(v, sq, dt):
				continue
		elif v.p05 != null and not _p05_operation_id.is_empty():
			if not is_finite(dt) or dt <= 0.0:
				continue
			if not v.p05_terminal.is_empty():
				if sq != v.p05_terminal or v.p05_time == (P05Schedule.DURATION if sq.formation_id == v.p05_to else 0.0):
					continue
			elif _p05_authority_tick(sq) <= v.p05_tick:
				continue
		var aim_id: int = sq.firing_at if sq.firing_at >= 0 else sq.target_id
		var foe: Dictionary = by_id.get(aim_id, {}) if v.p05_terminal.is_empty() else {}
		var was_aim := v.aim
		v.aim = not sq.dead and not foe.is_empty() and not foe.dead and _can_aim_hulls(sq)
		if was_aim != v.aim:
			v.rest = 0   # 조준이 바뀌면 정지 전대도 함선 방향을 다시 맞춘다
		if v.aim:
			v.aim_pos = src.to3(foe.pos)
		v.node.visible = sq.contact != "lost"   # 상실 접촉은 마지막 위치에 모델 없이 표식만 남는다
		if v.p05_v3 != null:
			_p05_update_v3(v, sq)
			v.aim = false
		elif not _p05_update(v, sq, dt):
			if sq.formation != v.formation:
				_reform(v, sq)
			_form_progress(v, sq)
		if not sq.dead:
			_follow(v, sq, dt)
		var want := _hull_lod(v, near)
		if v.lod != want:
			v.lod = want
			var hull_materials: Array = mats[v.skin].get(v.faction, mats[v.skin][""])
			for c in v.mmis.size():
				if v.mmis[c]:
					v.mmis[c].multimesh.mesh = _hull_mesh(v, c, want)
					v.mmis[c].material_override = _hull_material(v, c, want, hull_materials[c])
		if sq.dead:
			_dying(v, dt)
		else:
			var target := clampi(ceili(v.slots.size() * sq.ships / maxf(1.0, sq.max_ships)), 1, v.slots.size())
			var guard := 0
			while v.alive_n > target and guard < 8:
				_kill_one(v)
				guard += 1
			if dt > 0.0 and sq.firing_at >= 0 and vis.has(sq.firing_at):
				v.volley_t -= dt
				if v.volley_t <= 0.0:
					v.volley_t = rng.randf_range(1.5, 2.3)
					_volley(v, vis[sq.firing_at])
		_update_flash(v)
	for q in src.drain_salvo_fx():
		_spawn_weapon_fx(q)
	if dt > 0.0:
		_update_shots(dt)
		_update_missiles()
		_update_swarms()
		_update_weapon_fx(dt)
		_update_wrecks(dt)
		fx_add.step(dt)
		fx_mix.step(dt)
	else:
		_draw_shots_static()

func _free_vis(v: FleetVis) -> void:
	v.node.queue_free()
	shots = shots.filter(func(s): return s.av != v and s.bv != v)
	weapon_fx = weapon_fx.filter(func(w): return w.av != v and w.bv != v)

func reset() -> void:
	for id in vis.keys():
		vis[id].node.queue_free()
	vis.clear()
	shots.clear()
	weapon_fx.clear()
	for w in wrecks:
		w.node.queue_free()
	wrecks.clear()
	fx_add.clear()
	fx_mix.clear()
	beams.begin()
	beams.commit()
	_missile_last.clear()

func _update_flash(v: FleetVis) -> void:
	var tint: Color = [C_ALLY_TINT, C_FOE_TINT, C_WU_TINT][v.skin]
	for s in v.slots:
		if s.flash_until > 0.0 and clock >= s.flash_until:
			s.flash_until = 0.0
			if s.alive and v.mmis[s.hull]:
				v.mmis[s.hull].multimesh.set_instance_color(s.idx, tint)

func _flash(v: FleetVis, s: Slot) -> void:
	if not s.alive or v.mmis[s.hull] == null:
		return
	s.flash_until = clock + 0.08
	v.mmis[s.hull].multimesh.set_instance_color(s.idx, C_FLASH)

# 격침 대상: 최근 피격 함선, 없으면 조준 중인 적에게 가장 가까운 함선(없으면 앞쪽 슬롯). 난수 없음, 빈자리는 메우지 않는다.
func _pick_victim(v: FleetVis, allow_flag := false) -> Slot:
	var best: Slot = null
	var bt := clock - 0.8
	for s in v.slots:
		if s.alive and (allow_flag or not s.flag) and s.hit_t > bt:
			bt = s.hit_t
			best = s
	if best:
		return best
	var bd := 1e18
	for s in v.slots:
		if not s.alive or (s.flag and not allow_flag):
			continue
		var d: float = s.pos.distance_squared_to(v.aim_pos) if v.aim else s.rank * 1e3
		if d < bd:
			bd = d
			best = s
	return best

func _kill_one(v: FleetVis) -> void:
	fx_event.emit("ship_kill")
	var s := _pick_victim(v)
	if s == null:
		return
	var w := slot_world(v, s)
	_hide_slot(v, s)
	explode(w, s.half_len * 2.0, v.side)
	_spawn_wreck(v, s, w)

func _dying(v: FleetVis, dt: float) -> void:
	if not v.dying:
		v.dying = true
		v.die_acc = 0.0
	if v.alive_n <= 0:
		v.node.visible = false
		return
	# 함대 궤멸: 1.6초에 걸쳐 남은 함선이 연쇄로 폭발한다.
	v.die_acc += dt * maxf(6.0, v.slots.size() / 1.6)
	while v.die_acc >= 1.0 and v.alive_n > 0:
		v.die_acc -= 1.0
		var s: Slot = _pick_victim(v, true)
		var w := slot_world(v, s)
		_hide_slot(v, s)
		explode(w, s.half_len * (3.2 if s.flag else 2.0), v.side)
		if rng.randf() < 0.5:
			_spawn_wreck(v, s, w)

func explode(w: Vector3, size: float, side: int) -> void:
	fx_add.spawn(FxPool.FLARE, w, size * 2.6, 0.22, Color(1.0, 0.95, 0.85), 1.4)
	fx_add.spawn(FxPool.FIRE, w, size * 1.6, rng.randf_range(0.9, 1.3), Color.WHITE, 1.2, Vector3.ZERO, 0.9)
	fx_add.spawn(FxPool.RING, w + Vector3(0, 0.05, 0), size * 3.6, 0.7, Color(1.0, 0.86, 0.66), 0.9)
	for i in 9:
		var d := Vector3(rng.randf_range(-1, 1), rng.randf_range(-0.4, 0.8), rng.randf_range(-1, 1)).normalized()
		fx_add.spawn(FxPool.EMBER, w, rng.randf_range(0.08, 0.16), rng.randf_range(0.6, 1.5), Color(1.0, 0.7, 0.35), 1.0, d * rng.randf_range(1.5, 4.5), 0.0, 1.4)
	fx_mix.spawn(FxPool.SMOKE, w, size * 1.4, 2.4, Color(0.22, 0.2, 0.2), 0.55, Vector3(0, 0.2, 0), 1.6)

func _spawn_wreck(v: FleetVis, s: Slot, w: Vector3) -> void:
	if wrecks.size() >= 48:
		return
	var mi := MeshInstance3D.new()
	mi.mesh = meshes[1][s.cls]
	var mat := wreck_mat.duplicate() as StandardMaterial3D
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	mi.global_transform = _ship_xform(s)
	mi.scale *= 0.4   # 잔해는 작은 파편으로(평면 실루엣 그대로면 큰 판자로 보인다)
	var drift := Vector3(rng.randf_range(-0.6, 0.6), rng.randf_range(-0.5, -0.1), rng.randf_range(-0.6, 0.6))
	var spin := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)).normalized() * rng.randf_range(0.6, 1.8)
	wrecks.append({"node": mi, "mat": mat, "vel": drift, "spin": spin, "age": 0.0, "life": rng.randf_range(2.2, 3.2), "ember": 0.0})

func _update_wrecks(dt: float) -> void:
	var keep := []
	for w in wrecks:
		w.age += dt
		var mi: MeshInstance3D = w.node
		if w.age >= w.life:
			mi.queue_free()
			continue
		mi.global_position += w.vel * dt
		mi.rotate(w.spin.normalized(), w.spin.length() * dt)
		var k: float = w.age / w.life
		var mat: StandardMaterial3D = w.mat
		mat.albedo_color.a = 1.0 - k * k
		mat.emission_energy_multiplier = 0.4 * (1.0 - k)
		w.ember -= dt
		if w.ember <= 0.0 and k < 0.7:
			w.ember = 0.12
			fx_add.spawn(FxPool.EMBER, mi.global_position, 0.18, 0.5, Color(1.0, 0.55, 0.2), 0.8, Vector3(0, 0.3, 0))
		keep.append(w)
	wrecks = keep

# ------------------------------------------------------------ volleys
# 강조 포화(리뷰 C-2): 코어의 일제사격 사건(Q46, 무기 범주마다 60초에 한 번)이 오면 부른다.
# 상시 포화(분위기 연출)보다 굵고 밝은 광선을 두 배로 쏘고, 화면을 짧게 흔들고, "salvo" 소리 훅을 낸다.
# 지금 POC에는 이 사건이 없어 게임에서는 부르지 않는다(캡처·테스트만).
var shake := 0.0

func emphasis_volley(squadron_id: int) -> bool:
	if not vis.has(squadron_id):
		return false
	var a: FleetVis = vis[squadron_id]
	var sq := src.squadron(squadron_id)
	var tid: int = sq.get("firing_at", -1)
	if tid < 0:
		tid = sq.get("target_id", -1)
	if tid < 0 or not vis.has(tid):
		return false
	fx_event.emit("salvo")
	_volley(a, vis[tid], 2.2)
	shake = maxf(shake, 0.35)
	return true

func _volley(a: FleetVis, b: FleetVis, boost := 1.0) -> void:
	if boost <= 1.0:
		fx_event.emit("volley")
	var front := a.slots.filter(func(s): return s.alive and s.rank < 0.4 and s.cls != CARRIER)
	if front.size() < 6:
		front = a.slots.filter(func(s): return s.alive)
	var tgt := b.slots.filter(func(s): return s.alive)
	if front.is_empty() or tgt.is_empty():
		return
	var n := roundi(clampi(a.alive_n / 4, 6, 26) * boost)
	var col := (C_ALLY_BEAM if a.side == 0 else C_FOE_BEAM) * (1.0 + (boost - 1.0) * 0.8)
	for i in n:
		var s: Slot = front[rng.randi() % front.size()]
		shots.append({"av": a, "slot": s, "bv": b, "tslot": tgt[rng.randi() % tgt.size()],
			"t": -(s.rank * 0.5 + rng.randf() * 0.14), "speed": 75.0, "len": 9.0 * boost, "hit": false, "muzzle": false,
			"jit": Vector3(rng.randf_range(-0.15, 0.15), rng.randf_range(-0.1, 0.1), rng.randf_range(-0.15, 0.15)), "col": col})

func _update_shots(dt: float) -> void:
	beams.begin()
	var keep := []
	for sh in shots:
		sh.t += dt
		var a: FleetVis = sh.av
		var s: Slot = sh.slot
		if not s.alive or a.dying:
			continue
		if sh.t < 0.0:
			keep.append(sh)
			continue
		var b: FleetVis = sh.bv
		var ts: Slot = sh.tslot
		if not ts.alive:
			var alt := b.slots.filter(func(x): return x.alive)
			if alt.is_empty():
				continue
			ts = alt[rng.randi() % alt.size()]
			sh.tslot = ts
		var A := bow_world(a, s)
		var B: Vector3 = slot_world(b, ts) + sh.jit
		if not sh.muzzle:
			sh.muzzle = true
			fx_add.spawn(FxPool.FLARE, A, 0.7, 0.12, sh.col, 1.0)
		var dist := maxf(0.01, A.distance_to(B))
		var travel: float = sh.t * sh.speed
		var head := minf(1.0, travel / dist)
		var tail := clampf((travel - sh.len) / dist, 0.0, 1.0)
		if head >= 1.0 and not sh.hit:
			sh.hit = true
			_impact(a, b, ts, A, B)
		if tail >= 1.0:
			continue
		sh["head"] = head
		sh["tail"] = tail
		beams.add(A, B, head, tail, 0.045, sh.col)
		keep.append(sh)
	shots = keep
	beams.commit()

func _draw_shots_static() -> void:
	# 일시정지 중에도 광선이 사라지지 않게 마지막 상태로 다시 그린다.
	beams.begin()
	for sh in shots:
		if sh.has("head") and sh.slot.alive and sh.tslot.alive:
			beams.add(bow_world(sh.av, sh.slot), slot_world(sh.bv, sh.tslot) + sh.jit, sh.head, sh.tail, 0.045, sh.col)
	beams.commit()

func _impact(a: FleetVis, b: FleetVis, ts: Slot, A: Vector3, B: Vector3) -> void:
	ts.hit_t = clock
	if rng.randf() < 0.24:
		_flash(b, ts)
		fx_add.spawn(FxPool.FLARE, B, 0.6, 0.14, Color(1.0, 0.8, 0.5), 1.0)
		for i in 3:
			var d := Vector3(rng.randf_range(-1, 1), rng.randf_range(0, 1), rng.randf_range(-1, 1)).normalized()
			fx_add.spawn(FxPool.EMBER, B, 0.07, rng.randf_range(0.25, 0.5), Color(1.0, 0.75, 0.4), 1.0, d * 2.5, 0.0, 2.0)
	else:
		var back := (A - B).normalized()
		fx_add.spawn(FxPool.SHIELD, B + back * 0.3, 0.62, 0.26, Color(0.55, 0.78, 1.0) if b.side == 0 else Color(1.0, 0.7, 0.5), 0.55)

# ------------------------------------------------------------ missiles, fighters
func _update_missiles() -> void:
	var now := {}
	for m in src.missiles():
		var p := src.to3(m.pos, 0.55)
		now[m.key] = p
		var col := Color(0.75, 0.88, 1.0) if m.side == 0 else Color(1.0, 0.75, 0.5)
		fx_add.spawn(FxPool.FLARE, p, 0.55, 0.035, col, 1.2)
		fx_mix.spawn(FxPool.SMOKE, p, 0.22, 1.5, Color(0.55, 0.6, 0.68), 0.45, Vector3(0, 0.05, 0), 2.5)
	for k in _missile_last.keys():
		if not now.has(k):
			var p: Vector3 = _missile_last[k]
			fx_add.spawn(FxPool.FIRE, p, 0.9, 0.5, Color.WHITE, 1.0, Vector3.ZERO, 0.8)
			fx_add.spawn(FxPool.FLARE, p, 1.4, 0.12, Color(1.0, 0.9, 0.7), 1.2)
	_missile_last = now

func _update_swarms() -> void:
	for sw in src.swarms():
		var col := Color(0.8, 0.95, 1.0) if sw.side == 0 else Color(1.0, 0.8, 0.6)
		for p in sw.pts:
			fx_add.spawn(FxPool.GLOW, src.to3(p, 0.9), 0.16, 0.035, col, 1.3)

# salvo 규칙의 미사일(포격 범주)·함재기 사격: 코어에는 비행체가 없어 사건 하나를 비행 연출로 바꾼다(표시 전용, 피해와 무관).
# 미사일 = 쏜 함선에서 표적 함선까지 포물선으로 날아가 폭발. 함재기 = 표적 둘레로 날아가 선회하며 기관포를 쏘다 사라진다.
const MISSILE_S := 1.3    # 미사일 비행 시간(초)
const FIGHTER_S := 3.2    # 함재기 출격~소멸(초), 앞 0.9초가 접근
var weapon_fx: Array = []

func _spawn_weapon_fx(q: Dictionary) -> void:
	if not vis.has(q.from) or not vis.has(q.to):
		return
	var a: FleetVis = vis[q.from]
	var b: FleetVis = vis[q.to]
	var own := a.slots.filter(func(s): return s.alive)
	if own.is_empty() or b.slots.filter(func(s): return s.alive).is_empty():
		return
	var missile: bool = q.cat == "artillery"
	var n := clampi(int(q.n) * 2, 10, 18) if missile else 16
	for i in n:
		weapon_fx.append({"missile": missile, "av": a, "bv": b, "slot": own[rng.randi() % own.size()], "tslot": null, "fired": false,
			"t": -rng.randf_range(0.0, 0.6), "ph": rng.randf() * TAU, "jit": Vector3(rng.randf_range(-1, 1), 0, rng.randf_range(-1, 1)) * 0.6,
			"arc": rng.randf_range(0.12, 0.3), "side_k": rng.randf_range(-0.12, 0.12), "r": rng.randf_range(1.8, 3.4),
			"col": (Color(0.75, 0.88, 1.0) if a.side == 0 else Color(1.0, 0.75, 0.5))})
	shake = maxf(shake, 0.18 if missile else 0.1)

func _burst(p: Vector3, size: float, n: int) -> void:
	fx_add.spawn(FxPool.FIRE, p, 1.2 * size, 0.6, Color.WHITE, 1.0, Vector3.ZERO, 0.8)
	fx_add.spawn(FxPool.FLARE, p, 2.2 * size, 0.16, Color(1.0, 0.9, 0.7), 1.3)
	fx_add.spawn(FxPool.SHIELD, p, 1.6 * size, 0.3, Color(1.0, 0.75, 0.45), 0.6)
	for i in n:
		var d := Vector3(rng.randf_range(-1, 1), rng.randf_range(-0.2, 1), rng.randf_range(-1, 1)).normalized()
		fx_add.spawn(FxPool.EMBER, p, 0.08, rng.randf_range(0.3, 0.7), Color(1.0, 0.7, 0.35), 1.0, d * rng.randf_range(2.0, 4.5), 0.0, 2.0)
	fx_mix.spawn(FxPool.SMOKE, p, 0.9 * size, 2.0, Color(0.45, 0.42, 0.4), 0.5, Vector3(0, 0.1, 0), 1.5)

func _update_weapon_fx(dt: float) -> void:
	var keep := []
	for w in weapon_fx:
		w.t += dt
		if w.t < 0.0:
			keep.append(w)
			continue
		var b: FleetVis = w.bv
		if w.tslot == null or not w.tslot.alive:
			var alt := b.slots.filter(func(x): return x.alive)
			if alt.is_empty():
				continue
			w.tslot = alt[rng.randi() % alt.size()]
		var A := bow_world(w.av, w.slot)
		var B: Vector3 = slot_world(b, w.tslot) + w.jit
		if not w.fired:   # 발사구 섬광
			w.fired = true
			fx_add.spawn(FxPool.FLARE, A, 1.1 if w.missile else 0.7, 0.15, w.col, 1.3)
		if w.missile:
			var k: float = w.t / MISSILE_S
			if k >= 1.0:
				_burst(B, 1.0, 6)
				_flash(b, w.tslot)
				continue
			var dist := A.distance_to(B)
			var lat: Vector3 = (B - A).cross(Vector3.UP).normalized() * dist * w.side_k * sin(PI * k)
			var p: Vector3 = A.lerp(B, k) + Vector3.UP * sin(PI * k) * dist * w.arc + lat
			fx_add.spawn(FxPool.FLARE, p, 0.85, 0.04, w.col, 1.5)
			fx_add.spawn(FxPool.GLOW, p, 0.35, 0.12, Color(1.0, 0.8, 0.5), 1.2)   # 추진 불꽃
			if rng.randf() < 30.0 * dt:
				fx_mix.spawn(FxPool.SMOKE, p, 0.3, 1.6, Color(0.6, 0.64, 0.72), 0.55, Vector3(0, 0.05, 0), 2.5)
		else:
			if w.t >= FIGHTER_S:
				continue
			var ang: float = w.ph + w.t * 2.6
			var orbit: Vector3 = B + Vector3(cos(ang), 0.3 + 0.25 * sin(ang * 2.0), sin(ang)) * w.r
			var p: Vector3 = A.lerp(orbit, smoothstep(0.0, 0.9, w.t))
			fx_add.spawn(FxPool.GLOW, p, 0.38, 0.06, w.col, 1.6)
			fx_add.spawn(FxPool.GLOW, p, 0.18, 0.25, w.col * 0.8, 0.9)   # 엔진 잔광 꼬리
			if w.t > 0.9 and rng.randf() < 9.0 * dt:   # 선회 중 기관포: 예광탄 점선 + 착탄
				for j in 4:
					fx_add.spawn(FxPool.FLARE, p.lerp(B, (j + 1) / 5.0), 0.22, 0.06, Color(1.0, 0.85, 0.4), 1.2)
				fx_add.spawn(FxPool.FLARE, B, 0.6, 0.1, Color(1.0, 0.85, 0.5), 1.2)
				w.tslot.hit_t = clock
			if w.t >= FIGHTER_S - dt * 1.5 and rng.randf() < 0.15:   # 일부는 격추되어 터진다
				_burst(p, 0.4, 3)
		keep.append(w)
	weapon_fx = keep
