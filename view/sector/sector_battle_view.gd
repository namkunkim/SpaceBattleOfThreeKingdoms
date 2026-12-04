extends BattleView3D

const SectorMap := preload("res://view/sector/sector_map.gd")
const Terrain := preload("res://view/sector/sector_transit_terrain.gd")
const Landmarks := preload("res://view/sector/sector_landmarks.gd")
const PLANET_FRAME_SPAN := 160.0

var map: SectorMap
var map_parent: CanvasItem
var terrain: Node3D
var mapped_extent := Vector2.ZERO
var navigation_blockers: MeshInstance3D
var planet_marker: Label3D
var landmarks: Landmarks
var site_owners: Dictionary[String, int] = {}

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
	_build_navigation_blockers(host.sim.terrain)
	if is_instance_valid(map):
		if mapped_extent.is_equal_approx(rig.limit):
			_update_planet_marker()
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
	var operation: Dictionary = host.sim.operation_snapshot()
	if not operation.is_empty():
		for system in map.systems:
			if system.has("defense"):
				system.defense.side = 0

	terrain = Terrain.new()
	terrain.name = "SectorTerrain"
	var span := rig.limit * CameraRig.S / SectorMap.MAP.size
	terrain.position = rig.w3(rig.limit * 0.5)
	terrain.scale = Vector3(span.x, sqrt(span.x * span.y), span.y)
	host.add_child(terrain)
	terrain.build_background_stars()
	terrain.build_gas(map, SectorMap.MAP)
	terrain.build_rocks(map)
	site_owners.clear()
	landmarks = Landmarks.new()
	landmarks.name = "Landmarks"
	terrain.add_child(landmarks)
	landmarks.build(map)
	_update_site_owners()
	planet_marker = null
	_update_planet_marker()
	var volume := terrain.get_node("SectorGasVolume") as MeshInstance3D
	volume.material_override.set_shader_parameter("world_offset", terrain.position)
	volume.material_override.set_shader_parameter("world_scale", terrain.scale)
	terrain.visible = rig.detail_blend > 0.001

func _update_site_owners() -> void:
	if host.sim == null or not is_instance_valid(landmarks):
		return
	var sites: Dictionary = host.sim.operation_snapshot().get("sites", {})
	for site: String in sites:
		var owner := int(sites[site].get("owner", 0))
		if site_owners.get(site, -1) == owner:
			continue
		site_owners[site] = owner
		map.set_operation_site_owner(site, owner)
		landmarks.set_site_owner(site, owner)


func _update_planet_marker() -> void:
	if not is_instance_valid(terrain) or host.sim == null:
		return
	var planet: Dictionary = host.sim.operation_snapshot().get("planet", {})
	if planet.is_empty():
		if is_instance_valid(planet_marker):
			planet_marker.hide()
		return
	if not is_instance_valid(planet_marker):
		planet_marker = Label3D.new()
		planet_marker.name = "PlanetObjective"
		planet_marker.font = SectorMap.LANDMARK_FONT
		planet_marker.font_size = 40
		planet_marker.pixel_size = 0.13
		planet_marker.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		planet_marker.no_depth_test = true
		terrain.add_child(planet_marker)
	var local := SectorMap.from_battle(planet.point, rig.limit)
	planet_marker.position = Vector3(local.x, SectorMap.SYSTEM_ELEVATION + 32.0, local.y)
	var owner := int(site_owners.get(str(planet.site), 0))
	var state := "경합" if planet.contested else ("위군 소유" if owner == 1 else "연합 소유")
	var label := "%s 거주 행성 · %s" % [planet.site, state]
	if planet.active:
		label += " %d/%d초" % [floori(float(planet.progress_s)), int(planet.required_s)]
	if planet_marker.text != label:
		planet_marker.text = label
		planet_marker.modulate = Color("#a9d4ae") if planet.contested else (
			SectorMap.defense_color(owner))
	planet_marker.show()

func _habitable_body(site: String) -> MeshInstance3D:
	var path := NodePath("Landmarks/%s/Planet%d" % [site, SectorMap.HABITABLE_PLANET + 1])
	return terrain.get_node_or_null(path) as MeshInstance3D


func focus_planet(site: String) -> bool:
	if not is_instance_valid(terrain):
		return false
	var body := _habitable_body(site)
	if body == null:
		return false
	var subject := body.global_position
	var objective: Dictionary = host.sim.operation_snapshot().get("planet", {})
	if is_instance_valid(planet_marker) and objective.get("site", "") == site:
		subject = subject.lerp(planet_marker.global_position, 0.4)
	rig.focus_world_subject(subject, PLANET_FRAME_SPAN)
	return true


func facility_screen_point(site: String) -> Vector2:
	if not is_instance_valid(terrain) or not is_instance_valid(map):
		return Vector2.INF
	var landmark := terrain.get_node_or_null(NodePath("Landmarks/" + site)) as Node3D
	if landmark == null:
		return Vector2.INF
	if site.begins_with("SYS "):
		var body := _habitable_body(site)
		if body == null:
			return Vector2.INF
		if rig.overview:
			var local := landmark.position + body.position
			return _map_screen_point(Vector2(local.x, local.z))
		return _project_site(body.global_position)
	if rig.overview:
		return _map_screen_point(Vector2(landmark.position.x, landmark.position.z))
	var bounds: AABB = landmark.get_meta("pick_bounds", AABB())
	return _project_site(landmark.to_global(bounds.get_center()))


func _map_screen_point(position: Vector2) -> Vector2:
	return (position - map.center) * map.view_scale + map.get_viewport_rect().size * 0.5


func _project_site(position: Vector3) -> Vector2:
	return Vector2.INF if rig.camera.is_position_behind(position) else rig.camera.unproject_position(position)


# Screen areas which the existing operation-site hit test can consume.
func operation_site_hit_rects() -> Array[Rect2]:
	var result: Array[Rect2] = []
	if not is_instance_valid(terrain) or not is_instance_valid(map):
		return result
	var viewport := map.get_viewport_rect()
	for facility in SectorMap.FACILITIES:
		var center := facility_screen_point(facility.id)
		if center.is_finite():
			var radius := maxf(14.0, float(facility.radius) * map.zoom)
			var hit := Rect2(center - Vector2.ONE * radius, Vector2.ONE * radius * 2.0)
			if hit.intersects(viewport):
				result.append(hit.intersection(viewport))
		if rig.overview:
			var label: Rect2 = map.facility_label_rect(facility)
			if label.intersects(viewport):
				result.append(label.intersection(viewport))
		else:
			var anchor := terrain.get_node_or_null(NodePath("Landmarks/" + facility.id)) as Node3D
			if anchor == null:
				continue
			var bounds: AABB = anchor.get_meta("pick_bounds", AABB())
			var corners: Array[Vector3] = []
			for x in 2:
				for y in 2:
					for z in 2:
						corners.append(anchor.to_global(bounds.position + bounds.size * Vector3(x, y, z)))
			var clip_z: float = -rig.camera.near * 1.01
			var visible_points: Array[Vector3] = []
			for world in corners:
				if rig.camera.to_local(world).z <= clip_z:
					visible_points.append(world)
			for i in 8:
				for axis in [1, 2, 4]:
					if i & axis:
						continue
					var a: Vector3 = corners[i]
					var b: Vector3 = corners[i | axis]
					var az: float = rig.camera.to_local(a).z
					var bz: float = rig.camera.to_local(b).z
					if (az < clip_z and bz > clip_z) or (bz < clip_z and az > clip_z):
						visible_points.append(a.lerp(b, (clip_z - az) / (bz - az)))
			var projected := Rect2()
			var count := 0
			for world in visible_points:
				var point := rig.camera.unproject_position(world)
				if point.is_finite():
					projected = Rect2(point, Vector2.ZERO) if count == 0 else projected.expand(point)
					count += 1
			if count > 0 and projected.intersects(viewport):
				result.append(projected.intersection(viewport))
	for site in SectorMap.RELOCATED_SYSTEMS:
		var center := facility_screen_point(site)
		if center.is_finite():
			var hit := Rect2(center - Vector2.ONE * 18.0, Vector2.ONE * 36.0)
			if hit.intersects(viewport):
				result.append(hit.intersection(viewport))
	return result


func operation_site_at(screen_point: Vector2) -> String:
	var facility := facility_at(screen_point)
	if not facility.is_empty():
		return facility
	for site in SectorMap.RELOCATED_SYSTEMS:
		var center := facility_screen_point(site)
		if center.distance_squared_to(screen_point) <= 18.0 * 18.0:
			return site
	return ""


func facility_at(screen_point: Vector2) -> String:
	if not is_instance_valid(terrain) or not is_instance_valid(map):
		return ""
	var picked := ""
	var closest := INF
	var origin := rig.camera.project_ray_origin(screen_point)
	var direction := rig.camera.project_ray_normal(screen_point)
	for facility in SectorMap.FACILITIES:
		var center := facility_screen_point(facility.id)
		var distance := center.distance_squared_to(screen_point)
		if distance >= closest:
			continue
		var radius := maxf(14.0, float(facility.radius) * map.zoom)
		var matches := distance <= radius * radius
		if rig.overview:
			matches = matches or map.facility_label_rect(facility).has_point(screen_point)
		if not rig.overview and center.is_finite():
			var anchor := terrain.get_node(NodePath("Landmarks/" + facility.id)) as Node3D
			var local := anchor.global_transform.affine_inverse()
			var bounds: AABB = anchor.get_meta("pick_bounds", AABB())
			matches = matches or bounds.intersects_ray(local * origin, local.basis * direction) != null
		if matches:
			closest = distance
			picked = facility.id
	return picked


func focus_facility(site: String) -> bool:
	if not is_instance_valid(terrain):
		return false
	var anchor := terrain.get_node_or_null(NodePath("Landmarks/" + site)) as Node3D
	if anchor == null:
		return false
	var subject := anchor.global_position + Vector3.DOWN * 5.0 * SectorMap.model_scale(rig.limit)
	rig.focus_world_subject(subject, 115.0)
	return true


func _build_navigation_blockers(navigation: BattleTerrain) -> void:
	if not is_instance_valid(navigation_blockers):
		navigation_blockers = MeshInstance3D.new()
		navigation_blockers.name = "SectorNavigationBlockers"
		navigation_blockers.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		host.add_child(navigation_blockers)
	navigation_blockers.hide()
	var fill := PackedVector3Array()
	var edges := PackedVector3Array()
	if navigation != null:
		for polygon in navigation.navigation_blockers():
			# The flight plane is shared with 2D map projection and movement picking.
			for index in Geometry2D.triangulate_polygon(polygon):
				fill.append(rig.w3(polygon[index]))
			for index in polygon.size():
				edges.append(rig.w3(polygon[index]))
				edges.append(rig.w3(polygon[(index + 1) % polygon.size()]))
	var mesh := ArrayMesh.new()
	_add_navigation_surface(mesh, Mesh.PRIMITIVE_TRIANGLES, fill, SectorMap.BLOCKED_FILL)
	_add_navigation_surface(mesh, Mesh.PRIMITIVE_LINES, edges, SectorMap.BLOCKED_EDGE)
	navigation_blockers.mesh = mesh


func _add_navigation_surface(mesh: ArrayMesh, mode: Mesh.PrimitiveType,
		vertices: PackedVector3Array, color: Color) -> void:
	if vertices.is_empty():
		return
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	mesh.add_surface_from_arrays(mode, arrays)
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.surface_set_material(mesh.get_surface_count() - 1, material)


func mount_map(parent: CanvasItem) -> void:
	map_parent = parent
	map.reparent(parent, false)

func update_map(active: bool) -> void:
	if is_instance_valid(navigation_blockers):
		navigation_blockers.visible = active and rig.detail_blend > 0.001
	if is_instance_valid(map):
		_update_site_owners()
		var opacity := 1.0 - smoothstep(0.0, 0.75, float(rig.detail_blend)) if active else 0.0
		if rig.detail_blend > 0.001 and not host.hud_hidden:
			_update_planet_marker()
		elif is_instance_valid(planet_marker):
			planet_marker.hide()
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
