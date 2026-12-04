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
    for i in 3:
        await process_frame
    var ok := true
    for overview in [true, false]:
        battle.set_sector_overview(overview)
        for i in 30:
            battle.rig.advance(0.02)
            await process_frame
        var rects: Array[Rect2] = battle.view3d.operation_site_hit_rects()
        var viewport: Rect2 = root.get_visible_rect()
        var checked := 0
        for facility in SectorMap.FACILITIES:
            var center: Vector2 = battle.view3d.facility_screen_point(facility.id)
            if not center.is_finite() or not viewport.has_point(center):
                continue
            var hit: String = battle.view3d.facility_at(center)
            if hit.is_empty():
                continue
            checked += 1
            var covered := rects.any(func(r): return r.has_point(center))
            print("SITE_BOUND overview=", overview, " facility=", facility.id, " hit=", hit, " covered=", covered)
            ok = ok and covered
        print("SITE_CONTEXT state= ", battle.G.state, " popup= ", is_instance_valid(battle.logistics_popup), " placing= ", battle.placing, " hidden= ", battle.hud_hidden, " over= ", battle.sim.st.over, " sites= ", battle.sim.operation_snapshot().get("sites", {}).keys())
        var tested_click := false
        for facility in SectorMap.FACILITIES:
            var center: Vector2 = battle.view3d.facility_screen_point(facility.id)
            if not center.is_finite() or not viewport.has_point(center) or not battle.sector_facility_context_at(center):
                continue
            if battle.sector_controls._over_hud(center):
                continue
            var fleet = battle.alive(0)[0]
            battle.selected.assign([fleet])
            battle.sector_overlay._offscreen_fleet_labels[fleet.id] = Rect2(center - Vector2.ONE * 8.0, Vector2.ONE * 16.0)
            var previous_orders: int = battle.sim.command_log.size()
            for pressed in [true, false]:
                var event := InputEventMouseButton.new()
                event.button_index = MOUSE_BUTTON_RIGHT
                event.pressed = pressed
                event.position = center
                root.push_input(event, true)
            for i in 3:
                await process_frame
            var clicked: bool = battle.logistics_popup.visible and battle.logistics_popup.site_id == facility.id and battle.sim.command_log.size() == previous_orders
            print("SITE_CLICK overview=", overview, " facility=", facility.id, " ok=", clicked, " visible=", battle.logistics_popup.visible, " site=", battle.logistics_popup.site_id, " orders=", previous_orders, "->", battle.sim.command_log.size())
            ok = ok and clicked
            battle.logistics_popup.hide()
            battle.sector_overlay._offscreen_fleet_labels.clear()
            tested_click = true
            break
        ok = ok and tested_click
        ok = ok and checked > 0
        for rect: Rect2 in battle.sector_controls._choice_hud_rects():
            if rect.has_area() and not rect.is_finite():
                ok = false
    print("SITE_BOUNDS_RESULT ok=", ok)
    quit(0 if ok else 1)
