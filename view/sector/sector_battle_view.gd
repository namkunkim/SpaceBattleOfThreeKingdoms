extends BattleView3D

const SectorMap := preload("res://view/sector/sector_map.gd")
const Terrain := preload("res://view/sector/sector_transit_terrain.gd")

var map: SectorMap
var map_parent: CanvasItem
var terrain: Node3D
var mapped_extent := Vector2.ZERO

func setup(h: Node3D, camera_rig: CameraRig) -> void:
	host = h
	rig = camera_rig
	_load_ship_textures()
	_build_sector_environment()

func _build_sector_environment() -> void:
	var sky := WorldEnvironment.new()
	sky.environment = Environment.new()
	sky.environment.background_mode = Environment.BG_COLOR
	sky.environment.background_color = Color("#080d19")
	sky.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	sky.environment.ambient_light_color = Color("#a3b8db")
	sky.environment.ambient_light_energy = 0.35
	host.add_child(sky)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-31, 124, 0)
	light.light_color = Color("#ffe5c5")
	light.light_energy = 1.22
	host.add_child(light)
	rig.attach(host, rig.vsize)

func build_backdrop(_terrain_field := {}) -> void:
	if is_instance_valid(map):
		if mapped_extent.is_equal_approx(rig.limit):
			return
		map.hide()
		map.queue_free()
		terrain.queue_free()

	mapped_extent = rig.limit
	map = SectorMap.new()
	map.hide()
	if is_instance_valid(map_parent):
		map_parent.add_child(map)
	else:
		host.add_child(map)
	map.show_behind_parent = true

	terrain = Terrain.new()
	terrain.name = "SectorTerrain"
	var span := rig.limit * CameraRig.S / SectorMap.MAP.size
	terrain.position = rig.w3(rig.limit * 0.5)
	terrain.scale = Vector3(span.x, sqrt(span.x * span.y), span.y)
	host.add_child(terrain)
	terrain.build_background_stars()
	terrain.build_gas(map, SectorMap.MAP)
	terrain.build_rocks(map)
	var volume := terrain.get_node("SectorGasVolume") as MeshInstance3D
	volume.material_override.set_shader_parameter("world_offset", terrain.position)
	volume.material_override.set_shader_parameter("world_scale", terrain.scale)
	terrain.visible = rig.detail_blend > 0.001

func mount_map(parent: CanvasItem) -> void:
	map_parent = parent
	map.reparent(parent, false)

func update_map(active: bool) -> void:
	if is_instance_valid(map):
		var opacity := 1.0 - smoothstep(0.0, 0.75, float(rig.detail_blend)) if active else 0.0
		map.set_view(SectorMap.from_battle(rig.cam_pos, rig.limit), rig.limit / (SectorMap.MAP.size * rig.cam_z), opacity)

func update_focus() -> void:
	if not is_instance_valid(terrain):
		return
	terrain.visible = rig.detail_blend > 0.001
	if not terrain.visible:
		return
	var scale := SectorMap.model_scale(rig.limit)
	var span := rig.vsize.y * CameraRig.S * rig.cam_z
	var near_fleet: bool = host.fleets.any(func(f):
		return not f.dead and f.contact in ["", "confirmed"] and f.pos.distance_to(rig.cam_pos) * CameraRig.S <= span * 0.23)
	var radius := clampf(span * 0.29, 7.5 * scale, 18.0 * scale) if near_fleet else 0.0
	terrain.set_fleet_focus(rig.w3(rig.cam_pos), radius)
