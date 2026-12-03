extends Node3D

const SectorMap := preload("res://view/sector/sector_map.gd")
# Game exports of the two approved final Blender models.
const FORTRESS_MODEL := preload("res://assets/models/sector_facilities/orbital-fortress.glb")
const RELAY_MODEL := preload("res://assets/models/sector_facilities/oth-04.glb")
const OUTPOST_MODEL := preload("res://assets/models/sector_facilities/srp-relay-outpost.glb")
const SATELLITE_MODEL := preload("res://assets/models/sector_facilities/ods-600-defense-satellite.glb")
const SATELLITE_DIAMETER := 8.0

var site_labels: Dictionary[String, Label3D] = {}
var defense_rings: Dictionary[String, StandardMaterial3D] = {}


func set_site_owner(site: String, owner: int) -> void:
	var tint := SectorMap.defense_color(owner)
	if site_labels.has(site):
		site_labels[site].modulate = tint
	if defense_rings.has(site):
		defense_rings[site].albedo_color = Color(tint, 0.65)


func build(map: SectorMap) -> void:
	var orbit_material := _material(Color(0.42, 0.60, 0.78, 0.32), true)
	orbit_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	for system in map.systems:
		var anchor := Node3D.new()
		anchor.name = system.name
		anchor.position = _map_position(system.p, SectorMap.SYSTEM_ELEVATION)
		add_child(anchor)
		var orbits: Array[float] = system.orbits
		var mesh := ImmediateMesh.new()
		mesh.surface_begin(Mesh.PRIMITIVE_LINES, orbit_material)
		for index in orbits.size():
			var radius: float = SectorMap.ORBIT_RADII[index]
			for segment in 96:
				for endpoint in [segment, segment + 1]:
					var offset := Vector2.from_angle(TAU * float(endpoint) / 96.0) * radius
					mesh.surface_add_vertex(_map_position(offset, 0.0))
			_add_sphere(anchor, "Planet%d" % (index + 1),
				_map_position(SectorMap.planet_offset(index, orbits[index]), 0.0),
				SectorMap.PLANET_RADII[index], _material(SectorMap.planet_color(index)))
		mesh.surface_end()
		_add_mesh(anchor, mesh, Vector3.ZERO, null)
		_add_sphere(anchor, "Star", Vector3.ZERO, SectorMap.STAR_RADIUS, _material(system.color, true))
		if system.has("defense"):
			_build_planet_defense(anchor, system.defense)
	for facility in SectorMap.FACILITIES:
		_build_facility(facility)


func _build_planet_defense(system: Node3D, defense: Dictionary) -> void:
	var anchor := Node3D.new()
	anchor.name = "PlanetDefense"
	anchor.position = _map_position(Vector2(defense.p) - Vector2(system.position.x, system.position.z), 0.0)
	system.add_child(anchor)
	var tint := SectorMap.defense_color(defense.side)
	var ring_material := _material(Color(tint, 0.65), true)
	ring_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	defense_rings[str(system.name)] = ring_material
	var orbit := ImmediateMesh.new()
	orbit.surface_begin(Mesh.PRIMITIVE_LINE_STRIP, ring_material)
	for index in range(65):
		var offset := Vector2.from_angle(TAU * index / 64.0) * SectorMap.DEFENSE_ORBIT_RADIUS
		orbit.surface_add_vertex(_map_position(offset, 0.0))
	orbit.surface_end()
	_add_mesh(anchor, orbit, Vector3.ZERO, null).name = "DefenseOrbit"

	var satellites: PackedVector2Array = defense.satellites
	for index in satellites.size():
		var offset: Vector2 = satellites[index] - Vector2(defense.p)
		var satellite := Node3D.new()
		satellite.name = "Satellite%d" % (index + 1)
		satellite.position = _map_position(offset, 0.0)
		# ODS Module 01 points along +X. Face it along the orbital radius.
		satellite.rotation.y = -offset.angle()
		anchor.add_child(satellite)
		var model := _add_landmark_model(satellite, SATELLITE_MODEL)
		var bounds := _mesh_bounds(model)
		var uniform_scale := SATELLITE_DIAMETER / maxf(bounds.size.x, bounds.size.z)
		model.scale = Vector3.ONE * uniform_scale
		# Keep the authored central armor datum at the existing satellite location.

	var label := Label3D.new()
	label.name = "DefenseCount"
	label.text = "방어 위성 ×%d" % satellites.size()
	label.font = SectorMap.LANDMARK_FONT
	label.font_size = 40
	label.pixel_size = 0.058
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.modulate = tint
	var outward := Vector2(anchor.position.x, anchor.position.z).normalized()
	label.position = _map_position(outward * (SectorMap.DEFENSE_ORBIT_RADIUS + 18.0), 10.0)
	anchor.add_child(label)
	site_labels[str(system.name)] = label


func _build_facility(facility: Dictionary) -> void:
	var anchor := Node3D.new()
	anchor.name = facility.id
	anchor.position = _map_position(facility.p, 0.0)
	add_child(anchor)
	var is_fortress: bool = facility.id == "Fortress"
	var scene := FORTRESS_MODEL if is_fortress else (
		OUTPOST_MODEL if facility.id == "RelayOutpost" else RELAY_MODEL)
	var model := _add_landmark_model(anchor, scene)
	var bounds := _mesh_bounds(model)

	var diameter: float = facility.radius * 2.0
	var model_scale := diameter / maxf(bounds.size.x, bounds.size.z)
	var yaw := PI if is_fortress else 0.0
	model.basis = Basis(Vector3.UP, yaw).scaled(Vector3.ONE * model_scale)
	model.position = -(model.basis * bounds.get_center())
	# Leave space for passing fleets on the movement plane above the structure.
	model.position.y -= bounds.size.y * model_scale * 0.5 + SectorMap.FACILITY_CLEARANCE
	anchor.set_meta("pick_bounds", model.transform * bounds)
	var label := Label3D.new()
	label.text = facility.name
	label.font = SectorMap.LANDMARK_FONT
	label.font_size = 40
	label.pixel_size = 0.045
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.modulate = facility.color
	label.position.y = -2.0
	anchor.add_child(label)
	site_labels[str(facility.id)] = label

func _add_landmark_model(anchor: Node3D, scene: PackedScene) -> Node3D:
	var model := scene.instantiate() as Node3D
	model.name = "Model"
	anchor.add_child(model)
	return model


func _mesh_bounds(model: Node3D) -> AABB:
	var bounds := AABB()
	var inverse := model.global_transform.affine_inverse()
	for part: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		var part_bounds := (inverse * part.global_transform) * part.get_aabb()
		bounds = bounds.merge(part_bounds) if bounds.has_volume() else part_bounds
		part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return bounds


func _add_sphere(anchor: Node3D, body_name: String, offset: Vector3, radius: float, material: Material) -> void:
	var sphere := SphereMesh.new()
	sphere.radius = radius
	sphere.height = radius * 2.0
	sphere.radial_segments = 32
	sphere.rings = 16
	var body := _add_mesh(anchor, sphere, offset, material)
	body.name = body_name


func _add_mesh(anchor: Node3D, mesh: Mesh, offset: Vector3, material: Material) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	instance.position = offset
	instance.material_override = material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	anchor.add_child(instance)
	return instance


func _material(color: Color, unshaded := false) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	if unshaded:
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return material


func _map_position(point: Vector2, elevation: float) -> Vector3:
	return Vector3(point.x, elevation, point.y)
