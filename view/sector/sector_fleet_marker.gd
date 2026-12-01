extends RefCounted

const Formation := preload("res://view/sector/sector_formation.gd")
const SYM_OFFSETS := [Vector2(0, -6), Vector2(-10, 5), Vector2(10, 5)]
var label_font: Font = preload("res://assets/fonts/Pretendard-Medium.otf")
var _previews := {}

func tint(fleet: BattleViewModel.FleetView) -> Color:
	match ScenarioRoster.FACTION_KEY.get(fleet.faction, fleet.faction):
		"wei": return Color("#ffd37a")
		"wu": return Color("#1dcae5")
		"shu": return Color("#2c8967")
		_: return Color("#a0b7cb")

func draw(canvas: Node2D, fleet: BattleViewModel.FleetView, point: Vector2, scale: float, opacity: float, roster: int, renderer: Node, selected: bool, show_name := true) -> void:
	var ink := Color(tint(fleet), opacity)
	var roles: Array = renderer.marker_hulls(fleet.id, 3 + roster)
	var faction: String = ScenarioRoster.FACTION_KEY.get(fleet.faction, fleet.faction)
	for i in roles.size():
		var ship := _texture(canvas, renderer, faction, int(roles[i]))
		if ship == null:
			continue
		var size := Vector2.ONE * (20.0 if i < 3 else 22.0) * scale
		var offset: Vector2 = SYM_OFFSETS[i] if i < 3 else Vector2.from_angle(TAU * float(((i - 3) >> 1) + (i - 3) % 2 * 4) / 8.0) * 37.0
		canvas.draw_set_transform(point + offset.rotated(fleet.heading) * scale, fleet.heading)
		canvas.draw_texture_rect(ship, Rect2(-size * 0.5, size), false, Color(1, 1, 1, opacity))
	canvas.draw_set_transform(point + Vector2(0, -marker_radius(scale, roster) * 0.65), fleet.heading + PI * 0.5)
	Formation.draw_symbol(canvas, fleet.formation_id, Vector2.ZERO, ink, scale)
	canvas.draw_set_transform(Vector2.ZERO)
	var radius := marker_radius(scale, roster)
	if selected:
		canvas.draw_rect(Rect2(point - Vector2.ONE * radius, Vector2.ONE * radius * 2.0), Color(ink, opacity * 0.86), false, 1.0)
	if show_name:
		draw_label(canvas, fleet.fname + " 함대", point + Vector2(0, radius + 12), ink)

func marker_radius(scale: float, roster: int) -> float:
	return (25.0 if roster == 0 else 46.0) * scale

func draw_label(canvas: Node2D, name: String, point: Vector2, ink: Color) -> void:
	var width := label_font.get_string_size(name, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x
	canvas.draw_string_outline(label_font, point - Vector2(width * 0.5, 0), name, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, 3, Color(0.02, 0.04, 0.07, ink.a))
	canvas.draw_string(label_font, point - Vector2(width * 0.5, 0), name, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, ink)

func _texture(parent: Node, renderer: Node, faction: String, role: int) -> Texture2D:
	var key := "%s/%d" % [faction, role]
	if _previews.has(key):
		return _previews[key]
	var mesh: Mesh = renderer._sector_hull(faction, role)
	if mesh == null:
		_previews[key] = null
		return null
	var viewport := SubViewport.new()
	viewport.size = Vector2i(64, 64)
	viewport.own_world_3d = true
	viewport.transparent_bg = true
	parent.add_child(viewport)
	var sky := WorldEnvironment.new()
	sky.environment = Environment.new()
	sky.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	sky.environment.ambient_light_color = Color("#e1efff")
	sky.environment.ambient_light_energy = 0.85
	viewport.add_child(sky)
	var lamp := DirectionalLight3D.new()
	lamp.rotation_degrees = Vector3(-60, 28, 0)
	lamp.light_energy = 1.5
	viewport.add_child(lamp)
	var camera := Camera3D.new()
	viewport.add_child(camera)
	camera.transform = Transform3D(Basis(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP), Vector3.UP * 12.0)
	camera.set_orthogonal(2.25, 0.1, 30.0)
	camera.make_current()
	var hull := MeshInstance3D.new()
	hull.mesh = mesh
	hull.rotation.y = PI
	viewport.add_child(hull)
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	_previews[key] = viewport.get_texture()
	return _previews[key]
