extends FleetRenderer

const MODEL_LOD := 2
const SPRITE_LOD := 1
const MODEL_ENTER_PX := 24.0
const MODEL_LEAVE_PX := 20.0
const POC_LENGTHS := [0.75, 0.90, 1.05, 0.80, 0.40, 0.48, 1.30, 0.18]
const POC_FORMATION_SCALE := 1.6
const HORIZONTAL_SLOT_SCALE := 0.8
const SectorMap := preload("res://view/sector/sector_map.gd")
const SECTOR_MODELS := "res://assets/models/sector_hulls/"

var _sector_models := {}
var _model_trail: PlaneMesh
var _lod_camera: Camera3D
var _lod_half_span := Vector3.ZERO

func _can_aim_hulls(sq: Dictionary) -> bool:
	return not src.battle.sim.has_ordered_heading(int(sq.id))

func _hull_lod(fleet: FleetVis, _near: bool) -> int:
	if _lod_camera == null or _lod_camera.is_position_behind(fleet.last_pos):
		return SPRITE_LOD
	# Project across the camera's horizontal axis so heading does not switch LOD.
	var left := _lod_camera.unproject_position(fleet.last_pos - _lod_half_span)
	var right := _lod_camera.unproject_position(fleet.last_pos + _lod_half_span)
	var threshold := MODEL_LEAVE_PX if fleet.lod == MODEL_LOD else MODEL_ENTER_PX
	return MODEL_LOD if absf(right.x - left.x) >= threshold else SPRITE_LOD

func _size_slot(s: Slot) -> void:
	var length: float = POC_LENGTHS[s.hull] * POC_FORMATION_SCALE * _map_scale()
	s.half_len = length * 0.5
	s.scl = Vector3.ONE * (length / MODEL_LEN)

func formation_points(kind: int, n: int) -> Array:
	var points := super.formation_points(kind, n)
	var scale := _map_scale()
	for i in points.size():
		var p: Vector3 = points[i]
		# Express the compact POC fleet spacing in the renderer's legacy slot coordinates.
		p *= Vector3(0.40 * HORIZONTAL_SLOT_SCALE / CameraRig.S, 8.0, 0.48 * HORIZONTAL_SLOT_SCALE / CameraRig.S) * scale
		points[i] = p
	return points

func _map_scale() -> float:
	return SectorMap.model_scale(src.battle.field())

func _hull_mesh(fleet: FleetVis, hull: int, lod: int) -> Mesh:
	if lod == MODEL_LOD:
		var model := _sector_hull(fleet.faction, hull)
		if model:
			return model
	return super._hull_mesh(fleet, hull, mini(lod, 1))

func _hull_material(fleet: FleetVis, hull: int, lod: int, material: Material) -> Material:
	return null if lod == MODEL_LOD and _sector_hull(fleet.faction, hull) else material

func _sector_hull(faction: String, hull: int) -> Mesh:
	if not HULL_FACTIONS.has(faction):
		return null
	var role: String = HULL_ROLES[hull]
	match role:
		"fast-craft": role = "fast"
		"electronic-warfare": role = "ew"
	var key := "%s-%s" % [faction, role]
	if _sector_models.has(key):
		return _sector_models[key]
	var asset := load(SECTOR_MODELS + key + ".glb") as PackedScene
	if asset == null:
		_sector_models[key] = null
		return null
	var model := asset.instantiate() as Node3D
	var branches: Array[Node3D] = [model]
	var poses := {model: model.transform}
	var parts: Array[MeshInstance3D] = []
	var bounds := AABB()
	while not branches.is_empty():
		var node: Node3D = branches.pop_back()
		var pose: Transform3D = poses[node]
		if node is MeshInstance3D and node.mesh:
			var part: MeshInstance3D = node
			bounds = bounds.merge(pose * part.get_aabb()) if not parts.is_empty() else pose * part.get_aabb()
			parts.append(part)
		for child in node.get_children():
			if child is Node3D:
				poses[child] = pose * child.transform
				branches.append(child)
	var length := maxf(bounds.size.x, bounds.size.z)
	if parts.is_empty() or length <= 0.0:
		model.free()
		_sector_models[key] = null
		return null
	var yaw := PI * 0.5 if bounds.size.z > bounds.size.x else 0.0
	if faction != "wei":
		yaw += PI
	var basis := Basis(Vector3.UP, yaw).scaled(Vector3.ONE * MODEL_LEN / length)
	var normalize := Transform3D(basis, -(basis * bounds.get_center()))
	var batches := {}
	for part in parts:
		for index in part.mesh.get_surface_count():
			if part.mesh.surface_get_primitive_type(index) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			var material := part.get_active_material(index)
			if not batches.has(material):
				var batch := SurfaceTool.new()
				batch.begin(Mesh.PRIMITIVE_TRIANGLES)
				batch.set_material(material)
				batches[material] = batch
			var batch: SurfaceTool = batches[material]
			batch.append_from(part.mesh, index, normalize * poses[part])
	var merged := ArrayMesh.new()
	for batch: SurfaceTool in batches.values():
		batch.commit(merged)
	model.free()
	if merged.get_surface_count() == 0:
		_sector_models[key] = null
		return null
	_add_model_trail(merged)
	_sector_models[key] = merged
	return merged

func _add_model_trail(mesh: ArrayMesh) -> void:
	if _model_trail == null:
		# Model local +X points aft. Use the sprite trail and its per-slot speed.
		var trail_length := MODEL_LEN * (PLANE_K - 1.0)
		_model_trail = PlaneMesh.new()
		_model_trail.size = Vector2(trail_length, SHIP_WIDTH)
		_model_trail.center_offset.x = (MODEL_LEN + trail_length) * 0.5
		var material := ShaderMaterial.new()
		material.shader = preload("res://view/fleet_render/ship_sprite.gdshader")
		material.set_shader_parameter("trail_only", true)
		_model_trail.material = material
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _model_trail.get_mesh_arrays())
	mesh.surface_set_material(mesh.get_surface_count() - 1, _model_trail.material)

func update(dt: float) -> void:
	var overview := float(src.battle.rig.detail_blend) <= 0.001
	_lod_camera = null if overview else src.camera()
	if _lod_camera != null:
		var reference_length := float(POC_LENGTHS.max()) * POC_FORMATION_SCALE * _map_scale()
		_lod_half_span = _lod_camera.global_basis.x.normalized() * (reference_length * 0.5)
	super.update(dt)
	if overview:
		for fleet: FleetVis in vis.values():
			fleet.node.hide()

func marker_hulls(id: int, count: int) -> Array[int]:
	var fleet: FleetVis = vis.get(id)
	var distinct: Array[int] = []
	var repeated: Array[int] = []
	if fleet == null:
		return distinct
	for slot: Slot in fleet.slots:
		if not slot.alive:
			continue
		if slot.hull in distinct:
			repeated.append(slot.hull)
		else:
			distinct.append(slot.hull)
	distinct.append_array(repeated)
	distinct.resize(mini(count, distinct.size()))
	return distinct

func fleet_screen_area(id: int, camera: Camera3D, center: Vector2) -> Rect2:
	var fleet: FleetVis = vis.get(id)
	var area := Rect2(center, Vector2.ZERO)
	if fleet == null:
		return area.grow(10)
	for slot: Slot in fleet.slots:
		if slot.alive and not camera.is_position_behind(slot.pos):
			area = area.expand(camera.unproject_position(slot.pos))
	return area.grow(9.0)

func shot_slots(id: int, category: String) -> Array:
	var fleet: FleetVis = vis.get(id)
	if fleet == null:
		return []
	var active := fleet.slots.filter(func(slot): return slot.alive)
	var roles := {"line_fire": LINE, "artillery": FIRE, "siege": SIEGE}
	if not roles.has(category):
		return active
	var matching := active.filter(func(slot): return slot.cls == roles[category])
	return matching if not matching.is_empty() else active

func _volley(_source: FleetVis, _target: FleetVis, _boost := 1.0) -> void:
	# Sector fire is driven only by the authoritative salvo events.
	pass

func _spawn_weapon_fx(_shot: Dictionary) -> void:
	# The sector scene draws these salvos from the same authoritative events.
	pass