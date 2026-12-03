class_name BattleViewModel
extends RefCounted

# 공개 투영(BattleProjection 사전)을 화면이 읽기 좋은 객체로 옮긴 것. 화면은 코어 상태를 직접 읽지 않고 이것만 읽는다.
# 객체의 정체성(identity)은 전대 ID로 유지된다(렌더러가 객체 비교로 재시작을 알아챈다).
# 척 수는 투영의 1/1000척 정수를 실수 척으로, 시간은 초로 바꿔 둔다(POC 화면 코드가 쓰던 단위).

class FleetView:
	var id := 0
	var side := 0
	var faction := ""
	var fname := ""
	var role := ""
	var portrait := 0
	var form_id := 0
	var shape := 0                   # 투영 formation(배치도 번호). 진형 전환마다 갱신된다
	var band := 0                    # 적 확인 접촉의 전력 구간(0이면 비공개/아군)
	var max_band := 0
	var form: Array[Vector2] = []
	var ships := 0.0
	var max_ships := 0.0
	var visual_max_ships := 0 # 확인 접촉의 화면 전용 규모 구간
	var shown := 0.0
	var lv := 1
	var spd := 1.0
	var pos := Vector2.ZERO          # 화면에 그릴 위치(틱 사이 보간)
	var heading := 0.0
	var flip := false                # 제자리 반전 상태(배치 점대칭). 바뀌는 틱에는 방향 보간을 건너뛴다(함선 위치가 휙 돌지 않게)
	var tpos := Vector2.ZERO         # 이번 틱 위치
	var ppos := Vector2.ZERO         # 직전 틱 위치
	var cgoal := Vector2.INF         # 접촉 위치(탐지 평가 주기마다 바뀜). 표시 위치는 여기로 일정 속도로 미끄러진다
	var cstep := 0.0                 # 틱당 미끄러질 거리
	var theading := 0.0
	var pheading := 0.0
	var target: FleetView = null
	var fire_t: FleetView = null
	var under_fire := false          # 아군 전용: 적이 겨누고 있다(회피 연출)
	var has_move := false
	var move_to := Vector2.ZERO
	var face_set := false   # 도착 방향 지정(M1 도착 진형 미리보기가 이 방향으로 놓인다)
	var face_to := 0.0
	var missile_cd := 0.0
	var fighter_cd := 0.0
	var defense := false
	var charge_t := 0.0
	var in_cmd := true
	var is_flag := false
	var dead := false
	var out := ""
	var range_r := 300.0
	var charges := {}                 # 미사일·함재기 남은 횟수(salvo 규칙의 아군만). charges_max가 0이면 그 무기가 없다
	var charges_max := {}
	var counter_launch := false
	var supply := {}                  # 보급 상태·메뉴(아군만. 보급함 전대는 supply.menu가 있다)
	var ranges := {}                  # 무기 범주별 최대 사거리(salvo 규칙의 아군만 값이 있다)
	var skills := {}                  # 장수 특기 {slots, fx}(P8a 투영, 아군만. 적 접촉에는 없다)
	var control := ""
	var formation_id := ""            # 진형 탭용(salvo 규칙에서만 값이 있다)
	var form_to := ""
	var form_left_s := 0.0
	var form_info := {}
	var spawn := Vector2.ZERO         # 초기 배치 허용 구역 중심(아군)
	var place_r := 0.0                # 같은 반경(전장 px)
	var contact := ""                 # 적 접촉 상태: confirmed | estimated | lost. 자기 전대는 빈 문자열
	var err_r := 0.0                  # 접촉 오차 반경(전장 px)
	var conf := 1.0                   # 접촉 신뢰도 0~1
	var counts := {}                  # 함종 × 손상 단계 [무손상, 경파, 중파, 대파, 격침](자기 전대만. salvo 규칙에서만 값이 있다)
	# 화면 전용
	var speech := ""
	var speech_t := 0.0
	var root: Node3D = null
	var nodes: Array[Node3D] = []

class MissileView:
	var id := 0
	var pos := Vector2.ZERO
	var tpos := Vector2.ZERO
	var ppos := Vector2.ZERO
	var side := 0
	var trail := PackedVector2Array()

class SwarmView:
	var id := 0
	var side := 0
	var pts: Array[Dictionary] = []     # {pos}
	var life := 0.0
	var striking := false
	var target_id := -1
	var src_id := -1

var fleets: Array[FleetView] = []
var missiles: Array[MissileView] = []
var swarms: Array[SwarmView] = []
var by_id := {}
var tick := 0
var hz := 10
var clock_s := 0.0
var cp := 0.0                  # CP 점수(실수). 투영의 bp / 10000
var reinf := false
var killed := 0.0
var lost := 0.0
var outcome := {}
var result_fleets: Array[Dictionary] = []   # 종료 후에만 공개되는 실제 결산. 전투 중 접촉 객체와 분리한다.
var _missile_map := {}
var alpha := 1.0              # 틱 사이 보간 비율(0~1). 표현 구동기가 프레임마다 정한다
var _last_tick := -1

func reset() -> void:
	result_fleets.clear()
	outcome = {}
	fleets.clear()
	missiles.clear()
	swarms.clear()
	by_id.clear()
	_missile_map.clear()
	_last_tick = -1
	tick = 0
	clock_s = 0.0

func fleet(id: int) -> FleetView:
	return by_id.get(id)

# 투영을 반영한다. 새 전대가 생기면 FleetView를 만든다(증원). 새로 생긴 전대 목록을 돌려준다.
func apply(proj: Dictionary) -> Array[FleetView]:
	var fresh: Array[FleetView] = []
	var advanced: bool = proj.tick != _last_tick
	_last_tick = proj.tick
	tick = proj.tick
	hz = proj.hz
	clock_s = proj.clock_s
	cp = proj.get("cp_bp", 0) / 10000.0
	reinf = proj.reinf
	killed = proj.killed_milli / 1000.0
	lost = proj.lost_milli / 1000.0
	outcome = proj.outcome
	result_fleets.assign(outcome.get("roster", []))
	var shown_contacts := {}
	for s in proj.squadrons:
		if s.has("contact"):
			_apply_contact(s, advanced, fresh)
			shown_contacts[s.id] = true
			continue
		var f: FleetView = by_id.get(s.id)
		if f == null:
			f = FleetView.new()
			f.id = s.id
			f.side = s.side
			f.faction = s.faction
			f.fname = s.name
			f.role = s.role
			f.portrait = s.portrait
			f.form_id = s.form_id
			f.form.assign(s.form)
			f.max_ships = s.max_ships_milli / 1000.0
			f.is_flag = s.flagship
			f.range_r = s.range
			f.spd = s.spd
			f.ppos = s.pos
			f.tpos = s.pos
			f.pheading = s.heading
			f.theading = s.heading
			by_id[f.id] = f
			fleets.append(f)
			fresh.append(f)
		elif advanced:
			f.ppos = f.tpos
			f.pheading = f.theading
		f.tpos = s.pos
		f.theading = s.heading
		var fl: bool = bool(s.get("flip", false))
		if fl != f.flip:
			f.flip = fl
			f.pheading = s.heading
		f.ships = s.ships_milli / 1000.0
		f.shown = s.shown_milli / 1000.0
		f.lv = s.lv
		f.has_move = s.has_move
		f.move_to = s.move_to
		f.face_set = bool(s.get("face_set", false))
		f.face_to = float(s.get("face_to", 0.0))
		f.missile_cd = s.missile_cd_s
		f.fighter_cd = s.fighter_cd_s
		f.defense = s.defense
		f.charge_t = s.charge_s
		f.in_cmd = s.in_cmd
		f.under_fire = s.get("under_fire", false)
		f.dead = s.dead
		f.out = str(s.get("out", ""))
		f.control = s.control
		f.shape = s.get("formation_to", s.get("formation", 0))   # 전환 중에는 명령 즉시 목표 모양으로 표시한다(P1 F-1)
		f.form.assign(s.get("form_to_pts", s.form))   # 효과(fx_layer.ship_pos)도 같은 배치를 따른다(P1 F-2)
		f.formation_id = s.get("formation_id", "")
		f.form_to = s.get("form_to", "")
		f.form_left_s = s.get("form_left_s", 0.0)
		f.form_info = s.get("form_info", {})
		f.spawn = s.get("spawn", Vector2.ZERO)
		f.place_r = s.get("place_r", 0.0)
		f.counts = s.get("counts", {})
	# 투영에서 빠진 접촉(탈출·격침·기억 만료)은 치운다. 남겨 두면 ppos≠tpos인 채 굳어 보간이 틱마다 되감겨 제자리에서 덜컥거린다.
	# 남은 참조(선택·표적)를 위해 dead로 표시하고, 목록에서 빼서 렌더러가 폭발 없이 지운다(이유를 모르므로 격침 연출은 하지 않는다).
	for i in range(fleets.size() - 1, -1, -1):
		var f := fleets[i]
		if f.contact != "" and not shown_contacts.has(f.id):
			f.dead = true
			f.ppos = f.pos
			f.tpos = f.pos
			if f.root:
				f.root.queue_free()
				f.root = null
			by_id.erase(f.id)
			fleets.remove_at(i)
	# 참조는 모두 생긴 뒤에 잇는다
	for s in proj.squadrons:
		if s.has("contact"):
			continue
		var f: FleetView = by_id[s.id]
		f.ranges = s.get("ranges", {})
		f.skills = s.get("skills", {})
		f.charges = s.get("charges", {})
		f.charges_max = s.get("charges_max", {})
		f.counter_launch = bool(s.get("counter_launch", false))
		f.supply = s.get("supply", {})
		f.target = by_id.get(s.target_id) if s.target_id >= 0 else null
		f.fire_t = by_id.get(s.firing_at) if s.firing_at >= 0 else null
	# 미사일: 식별자로 꼬리(trail)를 이어 간다
	var seen := {}
	missiles.clear()
	for m in proj.missiles:
		var mv: MissileView = _missile_map.get(m.id)
		if mv == null:
			mv = MissileView.new()
			mv.id = m.id
			mv.side = m.side
			mv.ppos = m.pos
			mv.tpos = m.pos
			_missile_map[m.id] = mv
		elif advanced:
			mv.ppos = mv.tpos
		mv.tpos = m.pos
		if mv.trail.is_empty() or mv.trail[mv.trail.size() - 1] != m.pos:
			mv.trail.append(m.pos)
			if mv.trail.size() > 8:
				mv.trail.remove_at(0)
		seen[m.id] = true
		missiles.append(mv)
	for id in _missile_map.keys():
		if not seen.has(id):
			_missile_map.erase(id)
	swarms.clear()
	for w in proj.swarms:
		var sv := SwarmView.new()
		sv.id = w.id
		sv.side = w.side
		sv.life = w.life_s
		sv.striking = w.striking
		sv.target_id = w.target_id
		sv.src_id = w.src_id
		for p in w.pts:
			sv.pts.append({"pos": p})
		swarms.append(sv)
	interpolate(alpha)
	return fresh

# 안개(M6): 적은 접촉으로만 온다(확인·추정·상실). 위치는 접촉이 아는 위치(추정·상실은 마지막으로 안 위치)다.
# 정확한 척 수·진형·표적은 공개되지 않으므로 전력 구간을 고정 척 수에 비례해 보여 주고(표시 전용), 상실 접촉은 마지막 위치에 남긴다.
# 오차 반경·신뢰도·상실 표시는 TacticalOverlay._contact가 그린다.
const CONTACT_SHIPS := 10.0
const CONTACT_GLIDE_S := 1.0   # combat.detection.eval_period_s와 같게
func _apply_contact(s: Dictionary, advanced: bool, fresh: Array[FleetView]) -> void:
	var f: FleetView = by_id.get(s.id)
	if f == null:
		f = FleetView.new()
		f.id = s.id
		f.side = s.side
		f.fname = "미확인 함대"
		f.max_ships = CONTACT_SHIPS
		f.ships = CONTACT_SHIPS
		f.shown = CONTACT_SHIPS
		for i in 28:   # 진형은 비공개: 4열 횡대 격자
			f.form.append(Vector2(-(i / 7) * 20.0, (i % 7 - 3) * 20.0))
		f.ppos = s.pos
		f.tpos = s.pos
		by_id[f.id] = f
		fleets.append(f)
		fresh.append(f)
	elif advanced:
		f.ppos = f.tpos
		f.pheading = f.theading
	# 접촉 위치는 탐지 평가 주기(combat.detection.eval_period_s, 1초)마다만 바뀐다. 그대로 쓰면 1초마다 한 틱 만에 점프해
	# 움직이는 적 함대가 덜컥거린다(배속에서 더 심하다). 새 위치가 오면 한 주기 동안 일정 속도로 따라간다(표시 전용, 1주기 지연).
	if f.cgoal != s.pos:
		f.cgoal = s.pos
		f.cstep = f.tpos.distance_to(s.pos) / maxf(1.0, hz * CONTACT_GLIDE_S)
	if advanced:
		f.tpos = f.tpos.move_toward(f.cgoal, f.cstep)
	f.faction = s.faction
	f.contact = s.contact
	f.visual_max_ships = int(s.get("visual_max_ships", 0)) if s.contact == "confirmed" else 0
	f.err_r = s.err_r
	f.conf = s.conf_bp / 10000.0
	if s.contact != "confirmed":
		f.band = 0   # 확인이 풀린 접촉에 마지막 전력 구간을 남기지 않는다(패널은 "전력 ?")
		f.max_band = 0
	if s.contact == "confirmed":
		f.fname = s.name
		f.role = s.role
		f.portrait = s.portrait
		f.theading = s.heading
		var fl: bool = bool(s.get("flip", false))
		if fl != f.flip:
			f.flip = fl
			f.pheading = s.heading
		f.band = s.strength_band
		f.max_band = s.max_strength_band
		f.ships = CONTACT_SHIPS * float(s.strength_band) / float(s.max_strength_band)
		f.shown = f.ships

# 틱 사이 보간. alpha 0 = 직전 틱, 1 = 이번 틱.
func interpolate(a: float) -> void:
	alpha = a
	for f in fleets:
		f.pos = f.ppos.lerp(f.tpos, a)
		f.heading = lerp_angle(f.pheading, f.theading, a)
	for m in missiles:
		m.pos = m.ppos.lerp(m.tpos, a)

func alive(side: int) -> Array[FleetView]:
	var out: Array[FleetView] = []
	for f in fleets:
		if not f.dead and f.side == side:
			out.append(f)
	return out

func flag(side: int) -> FleetView:
	for f in fleets:
		if f.is_flag and f.side == side and not f.dead:
			return f
	return null

func nearest_foe(f: FleetView, max_r: float) -> FleetView:
	var best: FleetView = null
	var bd := max_r
	for o in fleets:
		if o.dead or o.side == f.side:
			continue
		var d := f.pos.distance_to(o.pos)
		if d < bd:
			bd = d
			best = o
	return best
