extends CameraRig

const SectorMap := preload("res://view/sector/sector_map.gd")
const CLOSE_SPAN := 21.0
const DETAIL_SPAN := 58.0
const TILT_SPAN := 120.0
const INTERMEDIATE_SPAN := 410.0
const ROSTER_SPAN := 540.0
const TRANSITION_SECONDS := 0.32

var overview := true
var orbit := Vector2.ZERO
var detail_blend := 0.0
var _transition := 0.0
var _anchor := Vector2.INF
var _anchor_world := Vector2.ZERO

func set_mode(value: bool, anchor: Vector2) -> void:
	_anchor = anchor
	if anchor.is_finite():
		_anchor_world = s2w(anchor)
	overview = value
	if value:
		orbit = Vector2.ZERO
	update()

func advance(delta: float) -> void:
	var goal := 0.0 if overview else 1.0
	if is_equal_approx(_transition, goal):
		return
	_transition = move_toward(_transition, goal, delta / TRANSITION_SECONDS)
	detail_blend = smoothstep(0.0, 1.0, _transition)
	update()
	if _anchor.is_finite():
		cam_pos += _anchor_world - s2w(_anchor)
		clamp_cam()
	if _transition == goal:
		_anchor = Vector2.INF

func zoom_for_span(span: float) -> float:
	return span * SectorMap.model_scale(limit) / (vsize.y * S)

func overview_zoom() -> float:
	return minf(limit.x / vsize.x, limit.y / vsize.y)

func marker_scale() -> float:
	var whole := overview_zoom()
	return lerpf(0.35, 1.12, 1.0 - smoothstep(log(zoom_for_span(TILT_SPAN)), log(whole), log(cam_z)))

func roster_count() -> int:
	return clampi(ceili(8.0 * (1.0 - smoothstep(log(zoom_for_span(TILT_SPAN)),
		log(zoom_for_span(ROSTER_SPAN)), log(cam_z)))), 0, 8)

func update() -> void:
	if camera == null:
		return
	var span := vsize.y * S * cam_z
	var target := w3(cam_pos)
	var pitch := lerpf(PI * 0.5, deg_to_rad(27.0), detail_blend) + orbit.y * detail_blend
	var yaw := orbit.x * detail_blend
	var tilt := Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
	var right := Vector3(cos(yaw), 0.0, -sin(yaw))
	var distance := span / lerpf(0.035, 0.56, detail_blend)
	camera.global_transform = Transform3D(Basis(right, tilt.cross(right), tilt), target + tilt * distance)
	if detail_blend <= 0.001:
		camera.set_orthogonal(span, 0.1, distance + 800.0)
	else:
		# A POC-style frustum preserves the vertical span at the fleet plane.
		var near_plane := maxf(0.05, distance - 90.0)
		camera.set_frustum(span * near_plane / distance, Vector2.ZERO, near_plane, distance + 800.0)

func s2w(sp: Vector2) -> Vector2:
	if detail_blend <= 0.001:
		return super.s2w(sp)
	var origin := camera.project_ray_origin(sp)
	var ray := camera.project_ray_normal(sp)
	if absf(ray.y) >= 0.12:
		var depth := -origin.y / ray.y
		if depth > 0.0 and depth <= (camera.global_position.distance_to(w3(cam_pos)) + vsize.y * S * cam_z * 6.0):
			return super.s2w(sp)
	var offset := (sp - vsize * 0.5) * cam_z
	return cam_pos + Vector2(cos(orbit.x), -sin(orbit.x)) * offset.x + Vector2(sin(orbit.x), cos(orbit.x)) * offset.y

func clamp_cam() -> void:
	cam_z = clampf(cam_z, zoom_for_span(CLOSE_SPAN), overview_zoom())
	var padding := (vsize * cam_z * 0.5).min(limit * 0.5) if overview else Vector2.ZERO
	cam_pos = cam_pos.clamp(padding, limit - padding)
	update()

func pan(from: Vector2, to: Vector2) -> void:
	_anchor = Vector2.INF
	cam_pos += s2w(from) - s2w(to)
	clamp_cam()
