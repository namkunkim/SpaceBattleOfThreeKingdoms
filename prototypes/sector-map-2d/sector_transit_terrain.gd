extends Node3D

const GAS_SHADER := preload("res://sector_terrain_gas.gdshader")
const CHUNK_SIZE := 128.0
const GAS_HEIGHTS := [-32.0, -12.0, 9.0, 28.0]


func build_gas(map: Node2D, bounds: Rect2) -> void:
	_build_distant_stars(bounds)
	var quad := PlaneMesh.new()
	quad.size = bounds.size
	for index in GAS_HEIGHTS.size():
		var layer := MeshInstance3D.new()
		layer.name = "GasLayer%d" % index
		layer.mesh = quad
		layer.position = Vector3(bounds.get_center().x, GAS_HEIGHTS[index], bounds.get_center().y)
		layer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var material := ShaderMaterial.new()
		material.shader = GAS_SHADER
		material.set_shader_parameter("sector_gas", map.gas)
		material.set_shader_parameter("sector_origin", bounds.position)
		material.set_shader_parameter("sector_size", bounds.size)
		material.set_shader_parameter("seed", float(index) * 43.0)
		layer.material_override = material
		add_child(layer)


func _build_distant_stars(bounds: Rect2) -> void:
	var random := RandomNumberGenerator.new()
	random.seed = 78127
	var points := PackedVector3Array()
	var colors := PackedColorArray()
	for z in range(int(bounds.position.y), int(bounds.end.y), 25):
		for x in range(int(bounds.position.x), int(bounds.end.x), 25):
			if random.randf() > 0.47:
				continue
			var position := Vector3(x + random.randf_range(0.0, 25.0),
				random.randf_range(-170.0, -90.0), z + random.randf_range(0.0, 25.0))
			points.append(position)
			var strength := pow(random.randf(), 2.5)
			colors.append(Color("#233851").lerp(Color("#a8bdd6"), strength))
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

func build_rock_details(map: Node2D) -> void:
	var mesh := _make_rock()
	var chunks: Dictionary[Vector2i, Array] = {}
	var random := RandomNumberGenerator.new()
	random.seed = 4837
	# Each mapped rock seeds a group of smaller debris. Leave the empty lanes clear at every altitude.
	for stone in map.stones:
		var center: Vector2 = stone.p
		for piece in 18:
			var direction := Vector2.from_angle(random.randf_range(0.0, TAU))
			var p := center + direction * (sqrt(random.randf()) * 53.0)
			if map.lane_clearance(p) > -7.0:
				continue
			var size := 0.30 + pow(random.randf(), 2.1) * 2.2
			var rotation := Basis.from_euler(Vector3(
				random.randf_range(0.0, TAU), random.randf_range(0.0, TAU), random.randf_range(0.0, TAU)))
			var shape := rotation.scaled_local(Vector3(1.65, 0.57, 0.87) * size)
			var position := Vector3(p.x, clampf(random.randfn(0.0, 12.0), -30.0, 30.0), p.y)
			var chunk := Vector2i((p / CHUNK_SIZE).floor())
			if not chunks.has(chunk):
				chunks[chunk] = []
			chunks[chunk].append(Transform3D(shape, position))
	for poses in chunks.values():
		var instances := MultiMesh.new()
		instances.transform_format = MultiMesh.TRANSFORM_3D
		instances.mesh = mesh
		instances.instance_count = poses.size()
		for index in poses.size():
			instances.set_instance_transform(index, poses[index])
		var batch := MultiMeshInstance3D.new()
		batch.multimesh = instances
		batch.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(batch)


func _make_rock() -> ArrayMesh:
	var source := SphereMesh.new()
	source.radial_segments = 9
	source.rings = 5
	var arrays := source.get_mesh_arrays()
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for i in vertices.size():
		var point := vertices[i]
		var ripple := sin(point.x * 29.0 + point.y * 19.0) * cos(point.z * 31.0)
		vertices[i] = point * (1.0 + 0.38 * ripple)
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	surface.set_smooth_group(-1)
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	for index in indices:
		surface.add_vertex(vertices[index])
	surface.generate_normals()
	var rock := surface.commit()
	var material := StandardMaterial3D.new()
	material.albedo_color = Color("#817b80")
	material.roughness = 0.95
	rock.surface_set_material(0, material)
	return rock
