extends SceneTree
const SectorMap = preload("res://view/sector/sector_map.gd")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	change_scene_to_file("res://scenes/RedCliffsSectorBattle.tscn")
	for i in 10:
		await process_frame
	var battle = current_scene
	battle.presentation.hud.begin_battle()
	battle.presentation.hud.guard.enabled = false
	battle.set_process(false)
	battle.show_sector_detail()
	battle.rig.advance(1.0)
	await process_frame
	var camera: Camera3D = battle.rig.camera
	var view = battle.view3d
	var anchor: Node3D = view.terrain.get_node("Landmarks/" + SectorMap.FACILITIES[0].id)
	var original: Transform3D = anchor.global_transform
	# Isolate the subject so unrelated facilities/systems cannot satisfy coverage.
	var saved_transforms := {}
	var landmark_root: Node = view.terrain.get_node("Landmarks")
	for other in landmark_root.get_children():
		if other is Node3D and other != anchor:
			saved_transforms[other] = other.global_transform
			other.global_transform = camera.global_transform * Transform3D(Basis.IDENTITY, Vector3(0, 0, 10000))
	var old_bounds: AABB = anchor.get_meta("pick_bounds", AABB())
	var near: float = camera.near
	var bounds := AABB(Vector3(-near * 0.3, -near * 0.3, -near * 0.4), Vector3(near * 0.6, near * 0.6, near * 0.8))
	anchor.set_meta("pick_bounds", bounds)
	var viewport: Rect2 = root.get_visible_rect()
	var passed := true
	var checked := 0
	var covered := 0
	for offset in [Vector3(near * 0.3, 0, -near * 1.2), Vector3(near * 1.8, 0, -near * 1.2)]:
		anchor.global_transform = camera.global_transform * Transform3D(Basis.IDENTITY, offset)
		var rects: Array[Rect2] = view.operation_site_hit_rects()
		var front_z: float = offset.z - near * 0.4
		var back_z: float = offset.z + near * 0.4
		passed = passed and front_z < -near and back_z > -near
		var hit_count := 0
		var covered_count := 0
		for y in range(0, int(viewport.size.y), 24):
			for x in range(0, int(viewport.size.x), 24):
				var p := Vector2(x + 0.5, y + 0.5)
				var local := anchor.global_transform.affine_inverse()
				var origin := local * camera.project_ray_origin(p)
				var direction := local.basis * camera.project_ray_normal(p)
				if bounds.intersects_ray(origin, direction) != null and view.facility_at(p) == SectorMap.FACILITIES[0].id:
					hit_count += 1
					if rects.any(func(r): return r.has_point(p)):
						covered_count += 1
		checked += hit_count
		covered += covered_count
		var full := rects.any(func(r): return r.encloses(viewport))
		print("NEAR_CASE offset=", offset, " hits=", hit_count, " covered=", covered_count, " full=", full, " rects=", rects)
		var on_screen_case: bool = offset.x < near
		var case_pass: bool = (hit_count > 0 and hit_count == covered_count and not rects.is_empty() and not full) if on_screen_case else (hit_count == 0 and rects.is_empty() and not full)
		print("NEAR_CASE_RESULT on_screen= ", on_screen_case, " ok= ", case_pass)
		passed = passed and case_pass
	# Put the near-plane obstacle back in front while the selected fleet is offscreen.
	anchor.global_transform = camera.global_transform * Transform3D(Basis.IDENTITY, Vector3(near * 0.3, 0, -near * 1.2))
	var reserved: Array[Rect2] = view.operation_site_hit_rects()
	var all_reserved: Array[Rect2] = battle.sector_controls._choice_hud_rects()
	for hit in reserved:
		if not all_reserved.has(hit):
			passed = false
	var fleet = battle.alive(0)[0]
	var fleet_position: Vector2 = fleet.pos
	battle.selected.assign([fleet])
	fleet.pos = battle.s2w(Vector2(-100, viewport.size.y * 0.5))
	battle.sector_overlay.queue_redraw()
	for i in 3:
		await process_frame
	var label: Rect2 = battle.sector_overlay._offscreen_fleet_labels.get(fleet.id, Rect2())
	var no_overlap := label.has_area() and not reserved.any(func(r): return r.intersects(label))
	var initial_orders: int = battle.sim.command_log.size()
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://tmp/ui-review-20261204"))
		var image := root.get_texture().get_image()
		var saved := image.save_png("res://tmp/ui-review-20261204/near-plane-selected-fleet.png") == OK
		passed = passed and saved
	var camera_before: Vector2 = battle.cam_pos
	if label.has_area():
		for press in [true, false]:
			var event := InputEventMouseButton.new()
			event.button_index = MOUSE_BUTTON_LEFT
			event.pressed = press
			event.position = label.get_center()
			root.push_input(event, true)
		for i in 3:
			await process_frame
	var selected: bool = battle.selected.has(fleet)
	var unchanged: bool = battle.sim.command_log.size() == initial_orders
	var camera_moved: bool = not battle.cam_pos.is_equal_approx(camera_before)
	print("NEAR_LABEL valid=", label.has_area(), " avoids=", no_overlap, " selected=", selected, " orders_unchanged=", unchanged, " camera_moved=", camera_moved)
	passed = passed and no_overlap and selected and unchanged and camera_moved
	fleet.pos = fleet_position
	for other in saved_transforms:
		other.global_transform = saved_transforms[other]
	anchor.global_transform = original
	anchor.set_meta("pick_bounds", old_bounds)
	print("NEAR_RESULT checked=", checked, " covered=", covered, " ok=", passed and checked > 0, " viewport=", viewport.size, " physical=", DisplayServer.window_get_size())
	quit(0 if passed and checked > 0 else 1)