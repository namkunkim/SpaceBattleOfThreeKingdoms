extends Victory

const CombatHex := preload("res://scripts/sector/sector_combat_hex.gd")
const SectorMap := preload("res://view/sector/sector_map.gd")
const SiteCapture := preload("res://scripts/sector/sector_site_capture.gd")
const FORTRESS_SITE := "Fortress"
const RELAY_SITE := "RelayCity"
const OUTPOST_SITE := "RelayOutpost"
const SECONDARY_RAID_MS := 360000
const PLANET_LIFE := 150
const PLANET_SUPPLY_CELLS := 2
const PLANET_ATTACK_CELLS := 3

const PLANET_DRAW_SALT := 0x50A1
const WU_FACTION := "sun_quan"
const CONTACT_CELLS := 3
const FORTRESS_FIRE_CELLS := 4
const SIEGE_CELLS := 3
const ASSAULT_LIMIT := 4
const RELAY_CELLS := 3
const OUTPOST_CELLS := 2
const FORTRESS_SUPPORT_CELLS := 4
const FORTRESS_REPAIR_PERCENT := 80
const RELAY_REPAIR_PERCENT := 40
const FORTRESS_MAX_SUPPLY := 3
const FORTRESS_START_SUPPLY := 2
const FORTRESS_AMMO_PERCENT := 30
const RELAY_AMMO_PERCENT := 20
const OUTPOST_AMMO_PERCENT := 10
const PLANET_AMMO_PERCENT := 10
const FORTRESS_HEALTH := 1000
const FORTRESS_DAMAGE := 250.0
const SIEGE_DAMAGE := 50
const OCCUPATION_REQUIRED_MS := 20000
const MAX_SUPPLY := 3
const FORTRESS_PULSE_MS := 5000
const RELAY_PULSE_MS := 10000
const PRODUCTION_PULSE_MS := 30000

var facility_controls := {
	"fortress_fire": true,
	"fortress_repair": true,
	"fortress_resupply": true,
	"fortress_recon": true,
	"relay_repair": true,
	"relay_resupply": true,
	"relay_recon": true,
	"outpost_resupply": true,
	"outpost_recon": true,
}

var fortress := Vector2.ZERO
var relay := Vector2.ZERO
var outpost := Vector2.INF
var outpost_supply := 1
var fortress_hp := FORTRESS_HEALTH
var fortress_supply := FORTRESS_START_SUPPLY
var fortress_screened := false
var capture: SiteCapture
var _site_attack_cells: Dictionary[Vector2, int] = {}
var _planet_supply: Dictionary[String, int] = {}
var _secondary_raids: Dictionary[String, int] = {}
var _secondary_goals: Dictionary[int, Vector2] = {}
var supply_units := 1
var entry := "north"
var occupation_ms := 0
var occupation_contested := false
var occupation_active := false
var _allied_in_zone := 0
var _last_check_ms := 0
var wu_choice := "unavailable"
var deadline_s := 600
var _player_ids: Array = []
var _wu_ids: Array = []
var _attack_pulse_ms := FORTRESS_PULSE_MS
var _relay_pulse_ms := RELAY_PULSE_MS
var _production_pulse_ms := PRODUCTION_PULSE_MS
var _approach_targets := {}
var _assault_ids: Array[int] = []
var _reserve_ids: Array[int] = []
var _reserve_points := PackedVector2Array()
var planet_site := ""
var planet_point := Vector2.ZERO
var planet_goal := Vector2.ZERO
var planet_radius := 0
var planet_mobilize_ms := 0
var planet_required_ms := 0
var planet_progress_ms := 0
var planet_fleet_id := -1
var planet_launched := false
var planet_active := false
var planet_contested := false
var planet_defenders := 0


func _init(battle: BattleSim, settings: Dictionary, config: Dictionary) -> void:
	super(battle, settings)
	entry = config.get("entry", "north")
	deadline_s = maxi(1, int(config.get("deadline_s", 600)))
	_player_ids = config.get("liu_ids", [])
	_player_ids = _player_ids.duplicate()
	var garrison_id: String = config.get("garrison_id", "")
	if not garrison_id.is_empty() and not _player_ids.has(garrison_id):
		_player_ids.append(garrison_id)
	_wu_ids = config.get("wu_ids", []).duplicate()
	for facility in SectorMap.FACILITIES:
		if facility.id == "Fortress":
			fortress = SectorMap.to_battle(facility.p, sim.rs.world)
		elif facility.id == "RelayCity":
			relay = SectorMap.to_battle(facility.p, sim.rs.world)
		elif facility.id == "RelayOutpost":
			outpost = SectorMap.to_battle(facility.p, sim.rs.world)
	capture = SiteCapture.new(sim.st.hz)
	_register_site(FORTRESS_SITE, fortress, FORTRESS_HEALTH, SIEGE_CELLS)
	_register_site(RELAY_SITE, relay, 250, RELAY_CELLS)
	if outpost.is_finite():
		_register_site(OUTPOST_SITE, outpost, 150, OUTPOST_CELLS)
	for site in SectorMap.defended_planets():
		var point := SectorMap.to_battle(site.p, sim.rs.world)
		_register_site(site.system, point, PLANET_LIFE, PLANET_ATTACK_CELLS)
		_planet_supply[site.system] = 1
	_build_reserve_points()
	_select_planet(config.get("planet_capture", {}))
	for fleet in sim.st.alive(0):
		fleet.control = "direct" if _is_player(fleet) else "delegate"


func _register_site(id: String, point: Vector2, life: int, cells: int) -> void:
	_site_attack_cells[point] = cells
	# The final eligibility test uses hex distance and traversable terrain.
	capture.register_site(id, point, 0, life, CombatHex.CELL_DISTANCE * (cells + 2))


func site_owner(site_id: String) -> int:
	return int(capture.site_snapshot(site_id).get("owner", -1))


func site_active(site_id: String) -> bool:
	return int(capture.site_snapshot(site_id).get("life", 0)) > 0


func _site_attack_range(from: Vector2, to: Vector2) -> bool:
	return _in_support_range(from, to, _site_attack_cells[to])


func _site_fleet_info(fleet_id: int) -> Dictionary:
	var fleet := sim.st.by_id(fleet_id)
	if fleet == null:
		return {}
	return {"side": fleet.side, "point": fleet.pos, "active": _deployed(fleet) and not sim.morale.fleeing(fleet)}


func player_site_attack_goals(ids: Array, site_id: String) -> Dictionary:
	var site: Dictionary = capture.site_snapshot(site_id)
	if site.is_empty() or site.owner == 0 or ids.is_empty():
		return {}
	var goals := {}
	for value in ids:
		if not value is int or goals.has(value):
			return {}
		var fleet := sim.st.by_id(value)
		if not player_can_control(fleet) or not _deployed(fleet) or sim.morale.fleeing(fleet):
			return {}
		var goal := _site_attack_goal(fleet.pos, site.point)
		if not goal.is_finite():
			return {}
		goals[value] = goal
	return goals


func _site_attack_goal(start: Vector2, point: Vector2) -> Vector2:
	if _site_attack_range(start, point):
		return start
	var center := CombatHex.cell(point)
	var cells := _site_attack_cells[point]
	var best := Vector2.INF
	var nearest := INF
	for x in range(-cells, cells + 1):
		for y in range(-cells, cells + 1):
			var cell := center + Vector2i(x, y)
			if CombatHex.Grid.cell_distance(center, cell) != cells:
				continue
			var candidate := CombatHex.Grid.center(cell) * CombatHex.GRID_SCALE
			var distance := start.distance_squared_to(candidate)
			if distance < nearest and _site_attack_range(candidate, point) \
					and (sim.terrain == null or sim.terrain.next_waypoint(start, candidate).is_finite()):
				best = candidate
				nearest = distance
	return best


func _select_planet(config: Dictionary) -> void:
	if config.is_empty() or sim.terrain == null:
		return
	var allowed: Array = config.get("candidate_systems", [])
	var candidates: Array[Dictionary] = []
	var north: Vector2 = sim.morale.exit_point(1)
	var radius := maxi(1, int(config.get("radius_cells", 3)))
	for site in SectorMap.defended_planets():
		if site.system not in allowed:
			continue
		var point := SectorMap.to_battle(site.p, sim.rs.world)
		var goal := _orbital_goal(point, radius, north)
		if goal.is_finite():
			candidates.append({"id": site.system, "point": point, "goal": goal})
	if candidates.is_empty():
		return
	candidates.sort_custom(func(a, b): return a.id < b.id)
	var target := candidates[sim.rng.index(candidates.size(), 0, PLANET_DRAW_SALT)]
	planet_site = target.id
	planet_point = target.point
	planet_goal = target.goal
	planet_radius = radius
	planet_mobilize_ms = maxi(0, int(config.get("mobilize_s", 180))) * BattleRules.MILLI
	planet_required_ms = maxi(1, int(config.get("occupation_s", 30))) * BattleRules.MILLI


func _orbital_goal(center: Vector2, radius: int, entry_point: Vector2) -> Vector2:
	# Keep the capture wing on the edge of the occupation ring, clear of the inner batteries.
	var central_cell := CombatHex.cell(center)
	var goal := Vector2.INF
	var nearest := INF
	for x in range(-radius, radius + 1):
		for y in range(-radius, radius + 1):
			var cell := central_cell + Vector2i(x, y)
			if CombatHex.Grid.cell_distance(central_cell, cell) != radius:
				continue
			var point := CombatHex.Grid.center(cell) * CombatHex.GRID_SCALE
			var dist := entry_point.distance_squared_to(point)
			if dist < nearest and point.distance_to(center) > SectorMap.DEFENSE_RADIUS + 4.0 \
					and _can_reach(point, center) and sim.terrain.next_waypoint(entry_point, point).is_finite():
				goal = point
				nearest = dist
	return goal


func player_can_control(fleet: FleetState) -> bool:
	return fleet != null and not fleet.dead and fleet.side == 0 \
		and (_is_player(fleet) or (_is_wu(fleet) and wu_choice == "direct"))


func _is_wu(fleet: FleetState) -> bool:
	return fleet.side == 0 and (_wu_ids.has(fleet.sq_id) if not _wu_ids.is_empty() else fleet.faction == WU_FACTION)


func _is_player(fleet: FleetState) -> bool:
	return fleet.side == 0 and not _is_wu(fleet) \
		and (_player_ids.is_empty() or _player_ids.has(fleet.sq_id))


func choose_wu(mode: String) -> bool:
	if sim.st.over or wu_choice != "pending" or mode not in ["ai", "direct"]:
		return false
	wu_choice = mode
	for fleet in sim.st.alive(0):
		if _is_wu(fleet):
			fleet.control = "direct" if mode == "direct" else "delegate"
			if mode == "direct":
				fleet.target_id = -1
				fleet.has_move = false
				sim._clear_path(fleet)
	sim.emit("sector_wu_choice", -1, -1, Vector2.ZERO, {"mode": mode})
	return true


func can_set_facility_control(control: String) -> bool:
	if sim.st.over or not facility_controls.has(control):
		return false
	var site_id := FORTRESS_SITE
	if control.begins_with("relay_"):
		site_id = RELAY_SITE
	elif control.begins_with("outpost_"):
		site_id = OUTPOST_SITE
	return site_owner(site_id) == 0 and site_active(site_id)


func set_facility_control(control: String, enabled: bool) -> bool:
	if not can_set_facility_control(control):
		return false
	if facility_controls[control] != enabled:
		facility_controls[control] = enabled
		sim.emit("sector_facility_control", -1, -1, Vector2.ZERO, {"control": control, "enabled": enabled})
	return true


func snapshot() -> Dictionary:
	var support := _facility_support_snapshot()
	return {
		"entry": entry, "wu_choice": wu_choice,
		"fortress": fortress, "relay": relay,
		"fortress_hp": fortress_hp, "fortress_max": FORTRESS_HEALTH,
		"fortress_screened": fortress_screened,
		"fortress_max_hp": FORTRESS_HEALTH, "supply": supply_units,
		"supply_max": MAX_SUPPLY, "outpost": support.outpost if outpost.is_finite() else {},
		"facility_controls": facility_controls.duplicate(), "facility_support": support,
		"sites": _site_snapshot(support),
		"elapsed_s": sim.st.clock_s(), "deadline_s": deadline_s,
		"occupation_s": float(occupation_ms) / BattleRules.MILLI,
		"occupation_required_s": float(OCCUPATION_REQUIRED_MS) / BattleRules.MILLI,
		"occupation_active": occupation_active, "occupation_contested": occupation_contested,
		"allied_in_zone": _allied_in_zone, "planet": _planet_snapshot(),
	}


func _facility_support_snapshot() -> Dictionary:
	return {
		"fortress": _support_state("fortress", FORTRESS_SITE, FORTRESS_SUPPORT_CELLS, fortress_supply,
			FORTRESS_MAX_SUPPLY, FORTRESS_REPAIR_PERCENT, FORTRESS_AMMO_PERCENT),
		"relay": _support_state("relay", RELAY_SITE, RELAY_CELLS, supply_units,
			MAX_SUPPLY, RELAY_REPAIR_PERCENT, RELAY_AMMO_PERCENT),
		"outpost": _support_state("outpost", OUTPOST_SITE, OUTPOST_CELLS, outpost_supply,
			1, 0, OUTPOST_AMMO_PERCENT),
	}


func _support_state(facility: String, id: String, cells: int, stock: int, max_stock: int,
		repair_cap: int, ammo_percent: int) -> Dictionary:
	var site: Dictionary = capture.site_snapshot(id)
	if site.is_empty():
		return {}
	var active: bool = site.life > 0
	var recon := active and _service_enabled(facility, "recon", site.owner) \
		and _support_staffed(site.point, cells, site.owner)
	return {"point": site.point, "owner": site.owner, "radius": cells, "supply": stock,
		"supply_max": max_stock, "operational": active and site.owner == 0, "active": active,
		"repair_cap_percent": repair_cap, "ammo_percent": ammo_percent, "recon": recon}


func _site_snapshot(support: Dictionary) -> Dictionary:
	var sites: Dictionary = capture.snapshot()
	for id in sites:
		var site: Dictionary = sites[id]
		site.kind = "planet"
		if _planet_supply.has(id):
			site.merge({"radius": PLANET_SUPPLY_CELLS, "supply": _planet_supply[id],
				"supply_max": 1, "ammo_percent": PLANET_AMMO_PERCENT})
		else:
			var key := "fortress" if id == FORTRESS_SITE else ("relay" if id == RELAY_SITE else "outpost")
			site.kind = key
			site.merge(support[key], true)
	return sites


func _planet_snapshot() -> Dictionary:
	if planet_site.is_empty():
		return {}
	return {
		"site": planet_site, "point": planet_point, "radius": planet_radius,
		"mobilize_s": float(planet_mobilize_ms) / BattleRules.MILLI,
		"progress_s": float(planet_progress_ms) / BattleRules.MILLI,
		"required_s": float(planet_required_ms) / BattleRules.MILLI,
		"owner": site_owner(planet_site), "life": capture.site_snapshot(planet_site).life,
		"wing_id": planet_fleet_id, "launched": planet_launched,
		"active": planet_active, "contested": planet_contested, "defenders": planet_defenders,
	}


func state_key() -> String:
	return "%s:%s:%d:%d:%d:%d:%d:%d:%s:%s:%s" % [
		entry, wu_choice, fortress_hp, supply_units,
		_attack_pulse_ms, _relay_pulse_ms, _production_pulse_ms,
		occupation_ms, str(occupation_active), str(occupation_contested), str(fortress_screened),
	] + "|" + str(_assault_ids) + "|" + str([
		planet_site, planet_point, planet_goal, planet_radius, planet_mobilize_ms, planet_required_ms,
		planet_fleet_id, planet_launched, planet_progress_ms, planet_active,
		planet_contested, planet_defenders]) + "|" + str([outpost_supply, fortress_supply, facility_controls.values(),
			_planet_supply, _secondary_raids]) + "|" + capture.state_key()


func check() -> void:
	if sim.st.over:
		return
	refresh_assault_line()
	_find_wu_contact()
	var clock: int = sim.st.clock_ms
	var delta_ms := clock - _last_check_ms
	_last_check_ms = clock
	var fortress_owner := site_owner(FORTRESS_SITE)
	var planet_owner := site_owner(planet_site)
	_allied_in_zone = _count_allied_in_zone()
	fortress_screened = fortress_hp > 0 and _support_staffed(fortress, SIEGE_CELLS, fortress_owner)
	if clock >= _attack_pulse_ms:
		_attack_pulse_ms += FORTRESS_PULSE_MS
		_apply_siege(fortress_owner)
	if planet_launched and planet_fleet_id >= 0 and planet_owner == 0:
		capture.set_automatic_order(planet_fleet_id, 1, planet_site)
	capture.step(sim.st.tick, _site_fleet_info, _site_attack_range)
	fortress_hp = int(capture.site_snapshot(FORTRESS_SITE).life)
	for event in capture.drain_events():
		sim.emit(event.kind, event.sq, event.other, event.pos, event.value)
	var fort_captured := site_owner(FORTRESS_SITE) == 1
	if fortress_hp <= 0:
		fortress_screened = false
	_update_occupation(0 if fortress_owner == 0 else delta_ms, fort_captured)
	if not planet_site.is_empty():
		_update_planet_occupation(0 if planet_owner == 0 else delta_ms, site_owner(planet_site) == 1)
	if occupation_ms >= OCCUPATION_REQUIRED_MS:
		_finish_operation(false, "red_cliffs_fortress_captured")
		return
	if planet_launched and planet_progress_ms >= planet_required_ms:
		_finish_operation(false, "red_cliffs_planet_captured")
		return
	if not _has_player_fleet():
		_finish_operation(false, "red_cliffs_player_fleets_lost")
		return
	if not _has_invasion_force():
		_finish_operation(true, "red_cliffs_invasion_defeated")
		return
	if clock >= deadline_s * BattleRules.MILLI:
		_finish_operation(true, "red_cliffs_held_to_deadline")
		return
	if clock >= _production_pulse_ms:
		_production_pulse_ms += PRODUCTION_PULSE_MS
		if site_active(RELAY_SITE):
			supply_units = mini(MAX_SUPPLY, supply_units + 1)
	if clock >= _relay_pulse_ms:
		_relay_pulse_ms += RELAY_PULSE_MS
		_pulse_site_support()


func _find_wu_contact() -> void:
	if wu_choice != "unavailable":
		return
	for wu in sim.st.alive(0):
		if not _is_wu(wu) or not _deployed(wu):
			continue
		for fleet in sim.st.alive(0):
			if not _is_player(fleet) or not _deployed(fleet):
				continue
			if CombatHex.distance(wu.pos, fleet.pos) <= CONTACT_CELLS \
					and (sim.terrain == null or sim.terrain.can_traverse(wu.pos, fleet.pos)):
				wu_choice = "pending"
				sim.emit("sector_wu_contact", fleet.id, wu.id, wu.pos)
				return


func _deployed(fleet: FleetState) -> bool:
	return fleet.out.is_empty() and not fleet.dead and sim.st.tick >= fleet.wait


func _has_player_fleet() -> bool:
	for fleet in sim.st.fleets:
		if _is_player(fleet) and fleet.out.is_empty() and not fleet.dead:
			return true
	return false


func _has_invasion_force() -> bool:
	if not sim.st.reinf and not sim._reinf_def.is_empty():
		return true
	for fleet in sim.st.fleets:
		if fleet.side == 1 and fleet.out.is_empty() and not fleet.dead:
			return true
	return false


func _can_reach(from: Vector2, to: Vector2) -> bool:
	return sim.terrain == null or sim.terrain.can_traverse(from, to)


func _apply_siege(owner: int) -> void:
	if fortress_hp <= 0:
		return
	var targets: Array[FleetState] = []
	var attackers := 0
	for enemy in sim.st.alive(1 - owner):
		if not _deployed(enemy) or sim.morale.fleeing(enemy) or not _can_reach(enemy.pos, fortress):
			continue
		var cells := CombatHex.distance(enemy.pos, fortress)
		if cells <= FORTRESS_FIRE_CELLS:
			targets.append(enemy)
		if owner == 0 and cells <= SIEGE_CELLS and is_assault_fleet(enemy):
			attackers += 1
	if attackers > 0:
		var incoming := attackers * SIEGE_DAMAGE
		# Calculate cover after summing the pulse: 50 -> 13 and 100 -> 25 damage.
		var blocked := incoming * 3 / 4 if fortress_screened else 0
		var damage := mini(fortress_hp, incoming - blocked)
		if capture.apply_damage(FORTRESS_SITE, 1, damage, sim.st.tick):
			fortress_hp = int(capture.site_snapshot(FORTRESS_SITE).life)
			sim.emit("sector_fortress_hit", -1, -1, fortress, {"attackers": attackers,
				"hp": fortress_hp, "damage": damage, "screened": fortress_screened, "blocked_damage": blocked})
	if not _service_enabled("fortress", "fire", owner) or targets.is_empty() or fortress_hp <= 0:
		return
	targets.sort_custom(func(a: FleetState, b: FleetState):
		var a_distance := fortress.distance_squared_to(a.pos)
		var b_distance := fortress.distance_squared_to(b.pos)
		return a.id < b.id if a_distance == b_distance else a_distance < b_distance)
	sim.call("_fire_sector_installation", FORTRESS_SITE, -1, owner, fortress, targets[0], FORTRESS_DAMAGE)


func _update_occupation(delta_ms: int, captured: bool) -> void:
	occupation_active = captured and _enemy_zone_occupied()
	occupation_contested = occupation_active and _allied_in_zone > 0
	if not occupation_active:
		occupation_ms = 0
	elif not occupation_contested:
		occupation_ms += delta_ms


func _update_planet_occupation(delta_ms: int, captured: bool) -> void:
	var occupied := false
	planet_defenders = 0
	for fleet: FleetState in sim.st.fleets:
		if not _deployed(fleet) or sim.morale.fleeing(fleet) \
				or CombatHex.distance(fleet.pos, planet_point) > planet_radius \
				or not _can_reach(fleet.pos, planet_point):
			continue
		if fleet.side == 0:
			planet_defenders += 1
		elif planet_launched and captured:
			occupied = true
	var was_active := planet_active
	planet_active = occupied
	planet_contested = occupied and planet_defenders > 0
	if not occupied:
		planet_progress_ms = 0
	elif was_active and not planet_contested:
		planet_progress_ms = mini(planet_progress_ms + delta_ms, planet_required_ms)


func fortress_protects(fleet: FleetState) -> bool:
	return fortress_hp > 0 and fleet.side == site_owner(FORTRESS_SITE) and _within_fortress_zone(fleet)


func _within_fortress_zone(fleet: FleetState) -> bool:
	return _deployed(fleet) and CombatHex.distance(fleet.pos, fortress) <= SIEGE_CELLS \
		and _can_reach(fleet.pos, fortress)


func _participates_in_fortress_zone(fleet: FleetState) -> bool:
	return not sim.morale.fleeing(fleet) and _within_fortress_zone(fleet)


func _count_allied_in_zone() -> int:
	var count := 0
	for fleet in sim.st.alive(0):
		if _participates_in_fortress_zone(fleet):
			count += 1
	return count


func _enemy_zone_occupied() -> bool:
	for fleet in sim.st.alive(1):
		if is_assault_fleet(fleet) and _participates_in_fortress_zone(fleet):
			return true
	return false


func _service_enabled(facility: String, action: String, owner: int) -> bool:
	return owner == 1 or facility_controls.get(facility + "_" + action, false)


func _pulse_site_support() -> void:
	# Service the larger repair installation first when two ranges overlap.
	var repaired := {}
	var resupplied := {}
	fortress_supply = _service_fleets("fortress", FORTRESS_SITE, FORTRESS_SUPPORT_CELLS,
		FORTRESS_REPAIR_PERCENT, FORTRESS_AMMO_PERCENT, fortress_supply, repaired, resupplied)
	supply_units = _service_fleets("relay", RELAY_SITE, RELAY_CELLS,
		RELAY_REPAIR_PERCENT, RELAY_AMMO_PERCENT, supply_units, repaired, resupplied)
	outpost_supply = _service_fleets("outpost", OUTPOST_SITE, OUTPOST_CELLS,
		0, OUTPOST_AMMO_PERCENT, outpost_supply, repaired, resupplied)
	for id in _planet_supply:
		_planet_supply[id] = _service_fleets("planet", id, PLANET_SUPPLY_CELLS,
			0, PLANET_AMMO_PERCENT, _planet_supply[id], repaired, resupplied)


func _service_fleets(facility: String, id: String, cells: int, repair_cap: int, ammo_percent: int,
		stock: int, repaired: Dictionary, resupplied: Dictionary) -> int:
	if stock <= 0 or sim.supply == null or not site_active(id):
		return stock
	var site: Dictionary = capture.site_snapshot(id)
	var point: Vector2 = site.point
	var owner: int = site.owner
	if repair_cap > 0 and _service_enabled(facility, "repair", owner):
		var repair := _repair_fleet(point, cells, repair_cap, owner, repaired)
		if not repair.is_empty():
			stock -= 1
			repaired[repair.id] = true
			sim.emit("sector_%s_repair" % facility, repair.id, -1, point,
				{"site": id, "owner": owner, "supply": stock, "hull_restored": repair.hull_restored})
	if stock > 0 and (facility == "planet" or _service_enabled(facility, "resupply", owner)):
		var refill := _resupply_fleet(point, cells, ammo_percent, owner, resupplied)
		if not refill.is_empty():
			stock -= 1
			resupplied[refill.id] = true
			sim.emit("sector_%s_resupply" % facility, refill.id, -1, point,
				{"site": id, "owner": owner, "supply": stock, "ammo": refill.ammo})
	return stock


func _repair_fleet(point: Vector2, cells: int, repair_cap: int, owner: int, used: Dictionary) -> Dictionary:
	var chosen: FleetState
	var chosen_damage := 0
	var chosen_room := 0
	for ally in sim.st.alive(owner):
		if used.has(ally.id) or not _can_use_support(ally, point, cells):
			continue
		var moderate := sim.supply.moderate_of(ally)
		var ceiling := mini(ally.max_hull * repair_cap / 100, _surviving_hull_capacity(ally))
		var room := ceiling - ally.hull
		if room > 0 and moderate > chosen_damage:
			chosen = ally
			chosen_damage = moderate
			chosen_room = room
	if chosen == null:
		return {}
	var types: Array = chosen.stages.keys()
	types.sort()
	var selected := ""
	for type in types:
		if chosen.stages[type][2] > 0 and (selected.is_empty() or chosen.stages[type][2] > chosen.stages[selected][2]):
			selected = type
	var restored := mini(chosen_room, _ship_hull_capacity(selected))
	chosen.stages[selected][2] -= 1
	chosen.stages[selected][1] += 1
	chosen.healed_mod += 1
	chosen.hull += restored
	sim.salvo.refresh_range(chosen)
	return {"id": chosen.id, "hull_restored": restored}


func _ship_hull_capacity(ship_type: String) -> int:
	return int(sim.salvo.C.ship_types[ship_type].cost) * int(sim.salvo.C.hull.points_per_cost)


func _surviving_hull_capacity(fleet: FleetState) -> int:
	var capacity := 0
	for ship_type in fleet.stages:
		capacity += sim.salvo.present_of(fleet, ship_type) * _ship_hull_capacity(ship_type)
	return capacity


func _in_support_range(position: Vector2, point: Vector2, cells: int) -> bool:
	return CombatHex.distance(position, point) <= cells and _can_reach(position, point)


func _can_use_support(fleet: FleetState, point: Vector2, cells: int) -> bool:
	return _deployed(fleet) and not sim.morale.fleeing(fleet) and _in_support_range(fleet.pos, point, cells)


func _support_staffed(point: Vector2, cells: int, owner: int) -> bool:
	for fleet in sim.st.alive(owner):
		if _can_use_support(fleet, point, cells):
			return true
	return false


func _support_reveals(facility: String, site_id: String, side: int, target: FleetState, cells: int) -> bool:
	var site: Dictionary = capture.site_snapshot(site_id)
	return not site.is_empty() and site.owner == side and site.life > 0 \
		and _service_enabled(facility, "recon", side) and _in_support_range(target.pos, site.point, cells) \
		and _support_staffed(site.point, cells, side)


func outpost_reveals(side: int, target: FleetState) -> bool:
	return target.side != side and _deployed(target) \
		and _support_reveals("outpost", OUTPOST_SITE, side, target, OUTPOST_CELLS)


func facility_reveals(side: int, target: FleetState) -> bool:
	return target.side != side and _deployed(target) and (
		_support_reveals("fortress", FORTRESS_SITE, side, target, FORTRESS_SUPPORT_CELLS)
		or _support_reveals("relay", RELAY_SITE, side, target, RELAY_CELLS)
		or _support_reveals("outpost", OUTPOST_SITE, side, target, OUTPOST_CELLS))


func _resupply_fleet(point: Vector2, cells: int, percent: int, owner: int, used: Dictionary) -> Dictionary:
	var chosen: FleetState
	var chosen_ammo_ratio := BattleRules.BP
	for ally in sim.st.alive(owner):
		if used.has(ally.id) or ally.has_move or not ally.sup_still or not _can_use_support(ally, point, cells):
			continue
		var ratio := _standard_ammo_ratio(ally)
		if ratio < chosen_ammo_ratio or (ratio == chosen_ammo_ratio and chosen != null and ally.id < chosen.id):
			chosen = ally
			chosen_ammo_ratio = ratio
	if chosen == null:
		return {}
	var added := 0
	for category in chosen.ammo:
		if int(sim.salvo.C.weapons[category].shot.ammo) <= 0:
			continue
		var capacity := sim.supply.ammo_cap(chosen, category)
		var restock := mini(maxi(0, capacity - int(chosen.ammo[category])),
			ceili(float(capacity) * percent / 100.0))
		chosen.ammo[category] += restock
		added += restock
	return {"id": chosen.id, "ammo": added}


func _standard_ammo_ratio(fleet: FleetState) -> int:
	var capacity := 0
	var ammo := 0
	for category in fleet.ammo:
		if int(sim.salvo.C.weapons[category].shot.ammo) > 0:
			var limit := sim.supply.ammo_cap(fleet, category)
			capacity += limit
			ammo += mini(limit, int(fleet.ammo[category]))
	return ammo * BattleRules.BP / capacity if capacity > 0 else BattleRules.BP


func refresh_assault_line() -> void:
	var candidates: Array[FleetState] = []
	var deployed_ids: Array[int] = []
	for fleet in sim.st.alive(1):
		if _deployed(fleet) and not sim.morale.fleeing(fleet):
			candidates.append(fleet)
			deployed_ids.append(fleet.id)
	# A fleet keeps its slot until it withdraws or is knocked out. The closest
	# ready escort takes a vacancy regardless of its original fleet order.
	for index in range(_assault_ids.size() - 1, -1, -1):
		if not deployed_ids.has(_assault_ids[index]):
			_assault_ids.remove_at(index)
	_refresh_planet_wing(candidates, deployed_ids)
	_refresh_secondary_raids(candidates, deployed_ids)
	if _assault_ids.size() < ASSAULT_LIMIT:
		candidates.sort_custom(func(a: FleetState, b: FleetState):
			var first := fortress.distance_squared_to(a.pos)
			var second := fortress.distance_squared_to(b.pos)
			return a.id < b.id if first == second else first < second)
		for fleet in candidates:
			if fleet.id != planet_fleet_id and not _assault_ids.has(fleet.id) and not _secondary_goals.has(fleet.id):
				_assault_ids.append(fleet.id)
				if _assault_ids.size() == ASSAULT_LIMIT:
					break
	_reserve_ids.clear()
	for id in deployed_ids:
		if id != planet_fleet_id and not _assault_ids.has(id) and not _secondary_goals.has(id):
			_reserve_ids.append(id)


func _refresh_planet_wing(candidates: Array[FleetState], deployed_ids: Array[int]) -> void:
	var mobilize_tick := BattleRules.ticks(float(planet_mobilize_ms) / BattleRules.MILLI, sim.st.hz)
	if planet_site.is_empty() or sim.st.tick < mobilize_tick:
		return
	if deployed_ids.has(planet_fleet_id):
		return
	planet_fleet_id = -1
	if candidates.size() < 3:
		return
	var closest: FleetState
	var nearest := INF
	for fleet in candidates:
		if _assault_ids.has(fleet.id) or _secondary_goals.has(fleet.id):
			continue
		var distance := fleet.pos.distance_squared_to(planet_goal)
		if (distance < nearest or (distance == nearest and closest != null and fleet.id < closest.id)) \
				and sim.terrain.next_waypoint(fleet.pos, planet_goal).is_finite():
			closest = fleet
			nearest = distance
	if closest == null:
		return
	planet_fleet_id = closest.id
	if not planet_launched:
		planet_launched = true
		sim.emit("sector_planet_raid", -1, -1, planet_point, {"site": planet_site})


func _refresh_secondary_raids(candidates: Array[FleetState], deployed_ids: Array[int]) -> void:
	if sim.st.clock_ms < SECONDARY_RAID_MS:
		return
	for id in [RELAY_SITE, OUTPOST_SITE]:
		var site: Dictionary = capture.site_snapshot(id)
		if site.is_empty():
			continue
		var current: int = _secondary_raids.get(id, -1)
		if current >= 0 and (not deployed_ids.has(current) or site.owner == 1):
			_secondary_goals.erase(current)
			capture.clear_order(current)
			_secondary_raids.erase(id)
			current = -1
		if site.owner == 1 or current >= 0:
			continue
		var sorted := candidates.duplicate()
		sorted.sort_custom(func(a: FleetState, b: FleetState):
			return a.pos.distance_squared_to(site.point) < b.pos.distance_squared_to(site.point))
		for fleet in sorted:
			if fleet.id == planet_fleet_id or _assault_ids.has(fleet.id) or _secondary_goals.has(fleet.id):
				continue
			var goal := _site_attack_goal(fleet.pos, site.point)
			if not goal.is_finite():
				continue
			_secondary_raids[id] = fleet.id
			_secondary_goals[fleet.id] = goal
			capture.set_automatic_order(fleet.id, 1, id)
			sim.emit("sector_site_raid", fleet.id, -1, site.point, {"site": id})
			break


func secondary_raid_goal(fleet_id: int) -> Vector2:
	return _secondary_goals.get(fleet_id, Vector2.INF)


func is_assault_fleet(fleet: FleetState) -> bool:
	return _assault_ids.has(fleet.id)


func _build_reserve_points() -> void:
	var map := SectorMap.new()
	for index in 14:
		var column := float(index % 4) - 1.5
		var row := floori(float(index) / 4.0)
		var y := fortress.y - CombatHex.CELL_DISTANCE * (6.0 + 0.45 * row)
		var sector_y := SectorMap.from_battle(Vector2(fortress.x, y), sim.rs.world).y
		var center := SectorMap.to_battle(Vector2(map.vertical_axis(sector_y), sector_y), sim.rs.world)
		var point := center + Vector2.RIGHT * column * CombatHex.CELL_DISTANCE * 0.85
		_reserve_points.append(point if _can_reach(center, point) else center)
	map.free()


func reserve_goal(fleet: FleetState) -> Vector2:
	var index := _reserve_ids.find(fleet.id)
	return _reserve_points[clampi(index, 0, _reserve_points.size() - 1)]


func siege_goal(fleet: FleetState) -> Vector2:
	if _approach_targets.has(fleet.id):
		return _approach_targets[fleet.id]
	var index: int = fleet.id % 12
	var angle := TAU * float(index % 6) / 6.0 + (PI / 6.0 if index >= 6 else 0.0)
	var radius := CombatHex.CELL_DISTANCE * (1.0 if index < 6 else 2.0)
	var point := fortress + Vector2.from_angle(angle) * radius
	if not _can_reach(fortress, point):
		point = fortress
	_approach_targets[fleet.id] = point
	return point


func _finish_operation(won: bool, reason: String) -> void:
	var conditions := {"alliance": [] if won else [reason], "foe": [reason] if won else []}
	sim.st.result = settle(won, reason, false, conditions)
	sim.st.result["operation"] = snapshot()
	sim._end(won, reason)
