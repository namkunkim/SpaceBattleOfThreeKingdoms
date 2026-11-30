extends Node3D

const GAS_SHADER := preload("res://view/sector/sector_terrain_gas.gdshader")
const ROCK_SHADER := preload("res://view/sector/sector_terrain_rock.gdshader")
const SectorMap := preload("res://view/sector/sector_map.gd")
const CHUNK_SIZE := 180.0
const ROCK_LAYER := 4
const SATELLITE_ROCK_CLEARANCE := 118.0

var boulder_surface := ShaderMaterial.new()
var debris_surface := ShaderMaterial.new()
var protected_pivot := Vector3.ZERO
var protected_radius := 0.0


func build_gas(map: Node2D, bounds: Rect2) -> void:
	var noise := FastNoiseLite.new()
	noise.seed = 74123
	noise.frequency = 0.052
	noise.fractal_octaves = 4
	var texture := NoiseTexture3D.new()
	texture.seamless = true
	texture.noise = noise

	var quad := QuadMesh.new()
	quad.size = Vector2(2.0, 2.0)
	var volume := MeshInstance3D.new()
	volume.name = "SectorGasVolume"
	volume.mesh = quad
	volume.custom_aabb = AABB(Vector3(-100000.0, -100000.0, -100000.0), Vector3.ONE * 200000.0)
	volume.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var material := ShaderMaterial.new()
	material.shader = GAS_SHADER
	material.render_priority = -5
	material.set_shader_parameter("sector_gas", map.gas)
	material.set_shader_parameter("sector_origin", bounds.position)
	material.set_shader_parameter("sector_size", bounds.size)
	material.set_shader_parameter("turbulence", texture)
	volume.material_override = material
	add_child(volume)


func build_background_stars() -> void:
	var random := RandomNumberGenerator.new()
	random.seed = 78127
	var points := PackedVector3Array()
	var colors := PackedColorArray()
	for i in 17200:
		var rise := random.randf_range(-1.0, 1.0)
		var angle := random.randf_range(0.0, TAU)
		var ring := sqrt(1.0 - rise * rise)
		var direction := Vector3(ring * cos(angle), rise, ring * sin(angle))
		points.append(direction * random.randf_range(6500.0, 7350.0))
		var strength := pow(random.randf(), 3.8)
		colors.append(Color("#233851").lerp(Color("#c1d0e7"), strength))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_COLOR] = colors
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_POINTS, arrays)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.vertex_color_use_as_albedo = true
	mesh.surface_set_material(0, material)
	var stars := MeshInstance3D.new()
	stars.name = "TransitStars"
	stars.mesh = mesh
	stars.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(stars)


func build_rocks(map: Node2D) -> void:
	var boulders: Array[Dictionary] = []
	for variant in SectorMap.ROCK_SHAPES:
		boulders.append({})
	var debris: Dictionary = {}
	var random := RandomNumberGenerator.new()
	random.seed = 4837
	for stone in map.stones:
		var center: Vector2 = stone.p
		var cluster_height := (sin(center.x * 0.006 + center.y * 0.004) * 91.0
			+ sin(center.y * 0.009 - center.x * 0.002) * 48.0)
		var height := cluster_height + clampf(random.randfn(0.0, 24.0), -54.0, 54.0)
		var variant := SectorMap.rock_variant(stone.shape)
		var pose := Basis.from_euler(Vector3(random.randf_range(-0.55, 0.55),
			-float(stone.angle), random.randf_range(-0.65, 0.65)))
		var radius: float = stone.radius
		var color := Color("#8792a6").lerp(Color("#ada494"), random.randf() * 0.65)
		var shade := 0.70 + float(stone.shade) * 0.38
		_add_rock(boulders[variant], Transform3D(pose.scaled_local(Vector3(1.92, 1.48, 1.68) * radius),
			Vector3(center.x, height, center.y)), color * Color(shade, shade, shade))

		# Sparse offshoots cross above or below the mapped flight lanes.
		var direction_index := floorf(stone.angle / (PI * 0.5))
		var offset := Vector2.from_angle((direction_index + 0.5) * PI * 0.5) * 370.0
		var satellite := center + offset
		var satellite_side := 1.0 if sin(center.x * 0.009 - center.y * 0.005) >= 0.0 else -1.0
		var satellite_height := satellite_side * (176.0 + absf(cluster_height) * 0.66)
		var has_satellite := float(stone.shade) > 0.59 and SectorMap.MAP.has_point(satellite)
		if has_satellite and float(stone.shape) > 0.40:
			_add_rock(boulders[variant], Transform3D(pose.scaled_local(Vector3(1.6, 1.4, 1.52)
				* maxf(1.7, radius)),
				Vector3(satellite.x, satellite_height, satellite.y)), color * Color(shade, shade, shade))
		for piece in 18:
			var direction := Vector2.from_angle(random.randf_range(0.0, TAU))
			var offshoot := has_satellite and piece >= 12
			var anchor := satellite if offshoot else center
			var point := anchor + direction * (sqrt(random.randf()) * 58.0)
			if not SectorMap.MAP.has_point(point) or (not offshoot and map.lane_clearance(point) > -7.0):
				continue
			var size := 0.42 + pow(random.randf(), 2.1) * 2.5
			var rotation := Basis.from_euler(Vector3(
				random.randf_range(0.0, TAU), random.randf_range(0.0, TAU), random.randf_range(0.0, TAU)))
			var shape := rotation.scaled_local(Vector3(1.49, 0.78, 0.91) * size)
			var fragment_offset := clampf(random.randfn(0.0, 27.0), -58.0, 58.0)
			var y := lerpf(cluster_height, height, 0.5) + fragment_offset
			if offshoot:
				y = satellite_side * maxf(SATELLITE_ROCK_CLEARANCE,
					absf(satellite_height) + fragment_offset)
			var tint := color.darkened(random.randf_range(0.08, 0.40))
			_add_rock(debris, Transform3D(shape, Vector3(point.x, y, point.y)), tint)

	boulder_surface.shader = ROCK_SHADER
	debris_surface.shader = ROCK_SHADER
	debris_surface.set_shader_parameter("debris", true)
	for variant in boulders.size():
		_add_batches(_make_rock(variant, 12, 7), boulders[variant], boulder_surface)
	_add_batches(_make_rock(7, 9, 5), debris, debris_surface)

	var fill := DirectionalLight3D.new()
	fill.name = "AsteroidUndersideFill"
	fill.rotation_degrees = Vector3(50.0, -65.0, 0.0)
	fill.light_color = Color("#b5c8ea")
	fill.light_energy = 0.58
	fill.light_cull_mask = ROCK_LAYER
	add_child(fill)


func set_fleet_focus(pivot: Vector3, radius: float) -> void:
	if protected_pivot.is_equal_approx(pivot) and is_equal_approx(protected_radius, radius):
		return
	protected_pivot = pivot
	protected_radius = radius
	for surface in [boulder_surface, debris_surface]:
		surface.set_shader_parameter("fleet_focus", pivot)
		surface.set_shader_parameter("fleet_clearance", radius)


func _add_rock(chunks: Dictionary, pose: Transform3D, color: Color) -> void:
	var point := Vector2(pose.origin.x, pose.origin.z)
	var chunk := Vector2i((point / CHUNK_SIZE).floor())
	if not chunks.has(chunk):
		chunks[chunk] = []
	chunks[chunk].append([pose, color])


func _add_batches(mesh: ArrayMesh, chunks: Dictionary, surface: ShaderMaterial) -> void:
	mesh.surface_set_material(0, surface)
	for poses in chunks.values():
		var instances := MultiMesh.new()
		instances.transform_format = MultiMesh.TRANSFORM_3D
		instances.use_colors = true
		instances.mesh = mesh
		instances.instance_count = poses.size()
		for index in poses.size():
			instances.set_instance_transform(index, poses[index][0])
			instances.set_instance_color(index, poses[index][1])
		var batch := MultiMeshInstance3D.new()
		batch.multimesh = instances
		batch.layers = ROCK_LAYER
		batch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(batch)


func _make_rock(variant: int, segments: int, rings: int) -> ArrayMesh:
	var source := SphereMesh.new()
	source.radial_segments = segments
	source.rings = rings
	var phase := float(variant) * 1.57
	var arrays := source.get_mesh_arrays()
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for i in vertices.size():
		var point := vertices[i]
		var mass := sin(point.dot(Vector3(11.0, 7.0, 9.0)) + phase)
		var facets := cos(point.dot(Vector3(-19.0, 17.0, 27.0)) - phase * 0.7)
		vertices[i] = point * (1.0 + mass * 0.24 + facets * 0.11)
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	surface.set_smooth_group(-1)
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	for index in indices:
		surface.add_vertex(vertices[index])
	surface.generate_normals()
	return surface.commit()
