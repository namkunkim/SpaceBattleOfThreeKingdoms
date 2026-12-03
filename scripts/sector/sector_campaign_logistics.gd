extends RefCounted
## Facility logistics for the continuous-coordinate Red Cliffs campaign map.
## The existing battle Victory instance owns all campaign results.

const Geometry := preload("res://scripts/sector/sector_campaign_geometry.gd")
const SectorMap := preload("res://view/sector/sector_map.gd")
const SiteCapture := preload("res://scripts/sector/sector_site_capture.gd")
const ProvisionLedger := preload("res://scripts/sector/sector_campaign_provisions.gd")
const FORTRESS_SITE := "Fortress"
const RELAY_SITE := "RelayCity"
const OUTPOST_SITE := "RelayOutpost"
const PLANET_LIFE := 150
const PLANET_SUPPLY_CELLS := 2
const PLANET_ATTACK_CELLS := 3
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

var planet_controls: Dictionary[String, Dictionary] = {}
var fortress := Vector2.ZERO
var relay := Vector2.ZERO
var outpost := Vector2.INF
var outpost_supply := 1
var fortress_hp := FORTRESS_HEALTH
var fortress_supply := FORTRESS_START_SUPPLY
var fortress_screened := false

var _battle_ref: WeakRef
var sim: BattleSim:
	get:
		return _battle_ref.get_ref() as BattleSim
var capture: SiteCapture
var _site_attack_cells: Dictionary[Vector2, int] = {}
var _planet_supply: Dictionary[String, int] = {}
var supply_units := 1
var _last_check_ms := 0
var _attack_pulse_ms := FORTRESS_PULSE_MS
var _relay_pulse_ms := RELAY_PULSE_MS
var _production_elapsed_ms := 0
var _relay_was_active := true
var _siege_blocked: Dictionary[int, String] = {}
var _player_order_sequence: Dictionary[int, int] = {}
var _next_order_sequence := 0


func _init(battle: BattleSim) -> void:
	_battle_ref = weakref(battle)
	capture = SiteCapture.new(sim.st.hz)
	for facility: Dictionary in SectorMap.FACILITIES:
		var point := SectorMap.to_battle(facility.p, sim.rs.world)
		match facility.id:
			FORTRESS_SITE:
				fortress = point
				_register_site(facility.id, point, FORTRESS_HEALTH, SIEGE_CELLS)
			RELAY_SITE:
				relay = point
				_register_site(facility.id, point, 250, RELAY_CELLS)
			OUTPOST_SITE:
				outpost = point
				_register_site(facility.id, point, 150, OUTPOST_CELLS)
	for planet: Dictionary in SectorMap.defended_planets():
		_register_site(planet.system, SectorMap.to_battle(planet.p, sim.rs.world), PLANET_LIFE, PLANET_ATTACK_CELLS)
		_planet_supply[planet.system] = 1
		planet_controls[planet.system] = {"planet_fire": true, "planet_resupply": true}


func _register_site(id: String, point: Vector2, life: int, cells: int) -> void:
	_site_attack_cells[point] = cells
	capture.register_site(id, point, 0, life, Geometry.units(cells))


func player_can_control(fleet: FleetState) -> bool:
	return fleet != null and fleet.side == 0 and not fleet.dead and fleet.out.is_empty()


func set_player_order(fleet: FleetState, id: String) -> void:
	if capture.set_player_order(fleet.id, fleet.side, id, func(_id): return player_can_control(fleet)):
		_player_order_sequence[fleet.id] = _next_order_sequence
		_next_order_sequence += 1


func clear_order(id: int) -> void:
	capture.clear_order(id)
	_player_order_sequence.erase(id)


func snapshot() -> Dictionary:
	var support := _facility_support_snapshot()
	return {"logistics_only": true, "elapsed_s": sim.st.clock_s(), "fortress": fortress, "relay": relay,
		"fortress_hp": fortress_hp, "fortress_max_hp": FORTRESS_HEALTH, "fortress_screened": fortress_screened,
		"supply": supply_units, "supply_max": MAX_SUPPLY, "outpost": support.outpost,
		"facility_controls": facility_controls.duplicate(), "facility_support": support, "sites": _site_snapshot(support)}


func _site_attack_goal(from: Vector2, point: Vector2) -> Vector2:
	return Geometry.shortest_course(sim.terrain, from, point, Geometry.units(_site_attack_cells[point])).point


func check() -> void:
	var clock := sim.st.clock_ms
	var delta_ms := clock - _last_check_ms
	_last_check_ms = clock
	var ai := sim.cai
	if ai != null and ai.has_method("mark_service_attempts"):
		ai.mark_service_attempts(clock)
	var owner := site_owner(FORTRESS_SITE)
	fortress_screened = site_active(FORTRESS_SITE) and _support_staffed(fortress, SIEGE_CELLS, owner)
	if clock >= _attack_pulse_ms:
		_attack_pulse_ms += FORTRESS_PULSE_MS
		_assign_local_attacks()
		_fire_site_attacks(owner)
	capture.resolve_hits_and_recovery(sim.st.tick)
	fortress_hp = int(capture.site_snapshot(FORTRESS_SITE).life)
	for event in capture.drain_events():
		if event.kind == "sector_site_captured":
			_reset_site_controls(event.value.site)
		sim.emit(event.kind, event.sq, event.other, event.pos, event.value)
	if fortress_hp <= 0:
		fortress_screened = false
	_update_site_support(clock, delta_ms)
	if ai != null and ai.has_method("revalidate_resupply"):
		ai.revalidate_resupply(clock)


func _assign_local_attacks() -> void:
	var sites: Dictionary = capture.snapshot()
	for fleet: FleetState in sim.st.fleets:
		if not _active(fleet):
			clear_order(fleet.id)
			continue
		if fleet.side == 0 and fleet.control == "direct":
			continue
		var best := ""
		var distance := INF
		for id: String in sites:
			var site: Dictionary = sites[id]
			if site.owner == fleet.side or site.life <= 0 or not _site_attack_range(fleet.pos, site.point):
				continue
			var current := fleet.pos.distance_squared_to(site.point)
			if current < distance or (current == distance and id < best):
				best = id
				distance = current
		if best.is_empty():
			clear_order(fleet.id)
		else:
			capture.set_automatic_order(fleet.id, fleet.side, best)


func _fire_site_attacks(owner: int) -> void:
	var fortress_up := site_active(FORTRESS_SITE)
	var ordered := capture.ordered_fleets()
	ordered.sort_custom(func(a: int, b: int):
		var first: int = _player_order_sequence.get(a, 2147483647)
		var second: int = _player_order_sequence.get(b, 2147483647)
		return a < b if first == second else first < second)
	var attackers := 0
	_siege_blocked.clear()
	for id: int in ordered:
		var fleet := sim.st.by_id(id)
		var site_id := capture.target_for(id)
		if not _active(fleet) or site_owner(site_id) == fleet.side:
			clear_order(id)
			continue
		if sim.cai != null and sim.cai.has_method("is_resupplying") and sim.cai.is_resupplying(id):
			continue
		if site_id == FORTRESS_SITE and (attackers >= ASSAULT_LIMIT or not fortress_up):
			continue
		var site := capture.site_snapshot(site_id)
		if site.is_empty() or site.life <= 0 or not _site_attack_range(fleet.pos, site.point):
			continue
		var payment := _siege_payment(fleet)
		var stock: ProvisionLedger = sim.get("provisions")
		if not payment.ready:
			_siege_blocked[id] = site_id
			if payment.needs_provisions:
				stock.flag_block(fleet, true)
			continue
		stock.pay_shot(fleet, payment.ships)
		if not payment.category.is_empty():
			fleet.ammo[payment.category] -= payment.ammo
		if site_id == FORTRESS_SITE:
			attackers += 1
		else:
			capture.queue_hit(site_id, fleet.side, SIEGE_DAMAGE, sim.st.tick, sim.st.new_event_id(), fleet.id)
	if attackers > 0:
		var incoming := attackers * SIEGE_DAMAGE
		var blocked := incoming * 3 / 4 if fortress_screened else 0
		var damage := mini(fortress_hp, incoming - blocked)
		if capture.queue_hit(FORTRESS_SITE, 1 - owner, damage, sim.st.tick, sim.st.new_event_id(), -1):
			sim.emit("sector_fortress_hit", -1, -1, fortress, {"attackers": attackers,
				"hp": fortress_hp - damage, "damage": damage, "screened": fortress_screened, "blocked_damage": blocked})
	if not fortress_up or not _service_enabled("fortress", "fire", owner):
		return
	var target: FleetState
	var distance := INF
	for enemy in sim.st.alive(1 - owner):
		if not _active(enemy) or not _in_support_range(enemy.pos, fortress, FORTRESS_FIRE_CELLS):
			continue
		var current := fortress.distance_squared_to(enemy.pos)
		if target == null or current < distance or (current == distance and enemy.id < target.id):
			target = enemy
			distance = current
	if target != null:
		sim.call("_fire_sector_installation", FORTRESS_SITE, -1, owner, fortress, target, FORTRESS_DAMAGE)


func _in_support_range(position: Vector2, point: Vector2, cells: int) -> bool:
	return Geometry.within(position, point, Geometry.units(cells), sim.terrain)


func _shortest_supply_course(from: Vector2, site: Dictionary) -> Dictionary:
	return Geometry.shortest_course(sim.terrain, from, site.point, Geometry.units(site.radius))


func state_key() -> String:
	return str([_last_check_ms, _attack_pulse_ms, _relay_pulse_ms, _production_elapsed_ms,
		_relay_was_active, _siege_blocked, _player_order_sequence, _next_order_sequence,
		fortress_hp, fortress_supply, fortress_screened, supply_units, outpost_supply, _planet_supply,
		facility_controls, planet_controls, capture.state_key()])


func site_owner(site_id: String) -> int:
	return int(capture.site_snapshot(site_id).get("owner", -1))


func site_active(site_id: String) -> bool:
	return int(capture.site_snapshot(site_id).get("life", 0)) > 0


func _site_attack_range(from: Vector2, to: Vector2) -> bool:
	return _in_support_range(from, to, _site_attack_cells[to])


func player_site_attack_plan(ids: Array, site_id: String) -> Dictionary:
	var site: Dictionary = capture.site_snapshot(site_id)
	if site.is_empty():
		return {"reason": "bad_target", "goals": {}}
	if site.owner == 0:
		return {"reason": "friendly", "goals": {}}
	if site.life <= 0:
		return {"reason": "lifeless", "goals": {}}
	if ids.is_empty():
		return {"reason": "no_command", "goals": {}}
	var goals := {}
	for value in ids:
		if not value is int or goals.has(value):
			return {"reason": "no_command", "goals": {}}
		var fleet := sim.st.by_id(value)
		if not player_can_control(fleet):
			return {"reason": "no_command", "goals": {}}
		if not _active(fleet):
			return {"reason": "inactive", "goals": {}}
		var goal := _site_attack_goal(fleet.pos, site.point)
		if not goal.is_finite():
			return {"reason": "blocked", "goals": {}}
		goals[value] = goal
	return {"reason": "", "goals": goals}


func can_set_facility_control(control: String, site_id := "") -> bool:
	if sim.st.over:
		return false
	if planet_controls.has(site_id):
		return planet_controls[site_id].has(control) and site_owner(site_id) == 0 and site_active(site_id)
	if not facility_controls.has(control):
		return false
	var target := FORTRESS_SITE
	if control.begins_with("relay_"):
		target = RELAY_SITE
	elif control.begins_with("outpost_"):
		target = OUTPOST_SITE
	return (site_id.is_empty() or site_id == target) and site_owner(target) == 0 and site_active(target)


func set_facility_control(control: String, enabled: bool, site_id := "") -> bool:
	if not can_set_facility_control(control, site_id):
		return false
	var controls := planet_controls[site_id] if planet_controls.has(site_id) else facility_controls
	if controls[control] != enabled:
		controls[control] = enabled
		sim.emit("sector_facility_control", -1, -1, Vector2.ZERO,
			{"control": control, "site": site_id, "enabled": enabled})
	return true


func planet_fire_enabled(site_id: String) -> bool:
	return site_active(site_id) and bool(planet_controls.get(site_id, {}).get("planet_fire", false))


func _reset_site_controls(site_id: String) -> void:
	if planet_controls.has(site_id):
		for action in planet_controls[site_id]:
			planet_controls[site_id][action] = true
		return
	var prefix := _facility_key(site_id) + "_"
	for action: String in facility_controls:
		if action.begins_with(prefix):
			facility_controls[action] = true
	if site_id == RELAY_SITE:
		_production_elapsed_ms = 0
		_relay_was_active = false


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
	var recon := active and _service_enabled(facility, "recon", site.owner)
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
			var key := _facility_key(id)
			site.kind = key
			site.merge(support[key], true)
		site.controls = planet_controls[id].duplicate() if planet_controls.has(id) else _controls_for(site.kind)
		site.support_range = Geometry.units(site.radius)
		site.next_recovery_s = float(site.recharge_tick) / sim.st.hz if site.recharge_tick >= 0 else -1.0
		site.next_production_s = sim.st.clock_s() + float(PRODUCTION_PULSE_MS - _production_elapsed_ms) / BattleRules.MILLI 			if id == RELAY_SITE and site.life > 0 else -1.0
	return sites


func _controls_for(key: String) -> Dictionary:
	var result := {}
	for action: String in facility_controls:
		if action.begins_with(key + "_"):
			result[action] = facility_controls[action]
	return result


func _facility_key(id: String) -> String:
	return "fortress" if id == FORTRESS_SITE else ("relay" if id == RELAY_SITE else "outpost")


func _update_site_support(clock: int, delta_ms: int) -> void:
	var active := site_active(RELAY_SITE)
	if active and _relay_was_active:
		_production_elapsed_ms += delta_ms
		while _production_elapsed_ms >= PRODUCTION_PULSE_MS:
			_production_elapsed_ms -= PRODUCTION_PULSE_MS
			supply_units = mini(MAX_SUPPLY, supply_units + 1)
	_relay_was_active = active
	if clock >= _relay_pulse_ms:
		_relay_pulse_ms += RELAY_PULSE_MS
		_pulse_site_support()
		if sim.cai != null and sim.cai.has_method("finish_service_attempts"):
			sim.cai.finish_service_attempts(clock)


func _deployed(fleet: FleetState) -> bool:
	return fleet.out.is_empty() and not fleet.dead and sim.st.tick >= fleet.wait


func _active(fleet: FleetState) -> bool:
	return fleet != null and _deployed(fleet) and not fleet.retreat_order 		and fleet.mstate != "retreat" and not sim.morale.fleeing(fleet)


func _siege_payment(fleet: FleetState) -> Dictionary:
	var category := ""
	var ammo := 0
	for candidate: String in ["artillery", "torpedo", "line_fire", "intercept"]:
		if not fleet.ammo.has(candidate) or sim.supply.ammo_cap(fleet, candidate) <= 0:
			continue
		var spent := int(sim.salvo.C.weapons[candidate].shot.ammo)
		if spent <= 0:
			continue
		category = candidate
		ammo = spent
		if int(fleet.ammo[candidate]) >= spent:
			break
	var ships := sim.salvo.present_ships(fleet)
	var stock: ProvisionLedger = sim.get("provisions")
	var has_provisions: bool = ships > 0 and stock.shot_available(fleet, ships)
	var has_ammo := category.is_empty() or int(fleet.ammo[category]) >= ammo
	return {"ships": ships, "category": category, "ammo": ammo, "ready": has_provisions and has_ammo,
		"needs_provisions": not has_provisions, "needs_ammo": not has_ammo}


func fortress_protects(fleet: FleetState) -> bool:
	return fortress_hp > 0 and fleet.side == site_owner(FORTRESS_SITE) and _within_fortress_zone(fleet)


func _within_fortress_zone(fleet: FleetState) -> bool:
	return _deployed(fleet) and _in_support_range(fleet.pos, fortress, SIEGE_CELLS)


func _service_enabled(facility: String, action: String, _owner: int) -> bool:
	return facility_controls.get(facility + "_" + action, false)


func _pulse_site_support() -> void:
	if sim.supply == null:
		return
	var stock: ProvisionLedger = sim.get("provisions")
	var sites := _site_snapshot(_facility_support_snapshot())
	var clients: Array[Dictionary] = []
	for fleet in sim.st.fleets:
		if not stock.is_stationary_for_service(fleet, sim.st.clock_ms) or sim.morale.fleeing(fleet):
			continue
		var offers := _service_offers(fleet, sites)
		if offers.is_empty():
			continue
		var row: Dictionary = stock.ledger(fleet)
		var max_repair := 0
		var deficit := Vector2i(0, 1)
		var ammo := _standard_ammo(fleet)
		for offer in offers:
			max_repair = maxi(max_repair, offer.repair)
			if offer.provisions > 0:
				deficit = _larger_ratio(deficit, Vector2i(int(row.max) - int(row.current), int(row.max)))
			if offer.ammo_total > 0:
				deficit = _larger_ratio(deficit, Vector2i(int(ammo.missing), int(ammo.capacity)))
		clients.append({"fleet": fleet, "deficit": deficit, "repair": max_repair})
	clients.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var first := _compare_ratio(a.deficit, b.deficit)
		if first != 0:
			return first > 0
		var second := _compare_ratio(Vector2i(a.repair, a.fleet.max_hull), Vector2i(b.repair, b.fleet.max_hull))
		return a.fleet.id < b.fleet.id if second == 0 else second > 0)
	for client in clients:
		var fleet: FleetState = client.fleet
		var offers := _service_offers(fleet, sites)
		if offers.is_empty():
			continue
		offers.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			for field in ["repair", "provisions", "ammo_total"]:
				if a[field] != b[field]:
					return a[field] > b[field]
			return a.site < b.site if a.distance == b.distance else a.distance < b.distance)
		var offer: Dictionary = offers[0]
		var site: Dictionary = sites[offer.site]
		_apply_support(fleet, site, offer)
		site.supply -= 1


func _compare_ratio(a: Vector2i, b: Vector2i) -> int:
	return int(signi(a.x * maxi(1, b.y) - b.x * maxi(1, a.y)))


func _larger_ratio(a: Vector2i, b: Vector2i) -> Vector2i:
	return b if _compare_ratio(a, b) < 0 else a


func _service_offers(fleet: FleetState, sites: Dictionary) -> Array[Dictionary]:
	var offers: Array[Dictionary] = []
	for id: String in sites:
		var site: Dictionary = sites[id]
		if not _can_use_support(fleet, site.point, site.radius):
			continue
		var offer := _support_offer(fleet, site)
		if not offer.is_empty():
			offers.append(offer)
	return offers


func _support_offer(fleet: FleetState, site: Dictionary) -> Dictionary:
	if site.life <= 0 or site.owner != fleet.side or site.supply <= 0:
		return {}
	var kind: String = site.kind
	var repair := 0
	var type := ""
	if int(site.get("repair_cap_percent", 0)) > 0 and _service_enabled(kind, "repair", fleet.side):
		var types: Array = fleet.stages.keys()
		types.sort()
		for id: String in types:
			if fleet.stages[id][2] > 0 and (type.is_empty() or fleet.stages[id][2] > fleet.stages[type][2]):
				type = id
		if not type.is_empty():
			var limit := mini(fleet.max_hull * int(site.repair_cap_percent) / 100, _surviving_hull_capacity(fleet))
			repair = mini(maxi(0, limit - fleet.hull), _ship_hull_capacity(type))
	var provisions := 0
	var rounds := {}
	var total := 0
	if bool(site.controls.get(kind + "_resupply", false)):
		var stock: ProvisionLedger = sim.get("provisions")
		var row: Dictionary = stock.ledger(fleet)
		provisions = _service_amount(row.max, row.current, site.ammo_percent)
		for category: String in fleet.ammo:
			if int(sim.salvo.C.weapons[category].shot.ammo) <= 0:
				continue
			var added := _service_amount(sim.supply.ammo_cap(fleet, category), fleet.ammo[category], site.ammo_percent)
			if added > 0:
				rounds[category] = added
				total += added
	if repair == 0 and provisions == 0 and total == 0:
		return {}
	return {"site": site.id, "type": type, "repair": repair, "provisions": provisions,
		"rounds": rounds, "ammo_total": total, "distance": fleet.pos.distance_to(site.point)}


func _service_amount(capacity: int, current: int, percent: int) -> int:
	return mini(maxi(0, capacity - current), (capacity * percent + 99) / 100)


func _apply_support(fleet: FleetState, site: Dictionary, offer: Dictionary) -> void:
	if offer.repair > 0:
		fleet.stages[offer.type][2] -= 1
		fleet.stages[offer.type][1] += 1
		fleet.healed_mod += 1
		fleet.hull += offer.repair
		sim.salvo.refresh_range(fleet)
	var stock: ProvisionLedger = sim.get("provisions")
	stock.refill(fleet, offer.provisions)
	for category in offer.rounds:
		fleet.ammo[category] += offer.rounds[category]
	var remaining := int(site.supply) - 1
	match site.id:
		FORTRESS_SITE: fortress_supply = remaining
		RELAY_SITE: supply_units = remaining
		OUTPOST_SITE: outpost_supply = remaining
		_: _planet_supply[site.id] = remaining
	if sim.cai != null and sim.cai.has_method("note_service"):
		sim.cai.note_service(fleet.id, offer)
	sim.emit("sector_site_service", fleet.id, -1, site.point,
		{"site": site.id, "owner": site.owner, "supply": remaining,
			"hull_restored": offer.repair, "provisions": offer.provisions,
			"ammo": offer.ammo_total, "rounds": offer.rounds})


func _ship_hull_capacity(ship_type: String) -> int:
	return int(sim.salvo.C.ship_types[ship_type].cost) * int(sim.salvo.C.hull.points_per_cost)


func _surviving_hull_capacity(fleet: FleetState) -> int:
	var capacity := 0
	for ship_type in fleet.stages:
		capacity += sim.salvo.present_of(fleet, ship_type) * _ship_hull_capacity(ship_type)
	return capacity


func _can_use_support(fleet: FleetState, point: Vector2, cells: int) -> bool:
	return _active(fleet) and _in_support_range(fleet.pos, point, cells)


func _support_staffed(point: Vector2, cells: int, owner: int) -> bool:
	for fleet in sim.st.alive(owner):
		if _can_use_support(fleet, point, cells):
			return true
	return false


func _support_reveals(facility: String, site_id: String, side: int, target: FleetState, cells: int) -> bool:
	var site: Dictionary = capture.site_snapshot(site_id)
	return not site.is_empty() and site.owner == side and site.life > 0 \
		and _service_enabled(facility, "recon", side) and _in_support_range(target.pos, site.point, cells)


func facility_reveals(side: int, target: FleetState) -> bool:
	return target.side != side and _deployed(target) and (
		_support_reveals("fortress", FORTRESS_SITE, side, target, FORTRESS_SUPPORT_CELLS)
		or _support_reveals("relay", RELAY_SITE, side, target, RELAY_CELLS)
		or _support_reveals("outpost", OUTPOST_SITE, side, target, OUTPOST_CELLS))


func _standard_ammo(fleet: FleetState) -> Dictionary:
	var capacity := 0
	var ammo := 0
	for category in fleet.ammo:
		if int(sim.salvo.C.weapons[category].shot.ammo) > 0:
			var limit := sim.supply.ammo_cap(fleet, category)
			capacity += limit
			ammo += mini(limit, int(fleet.ammo[category]))
	return {"capacity": capacity, "missing": capacity - ammo}


func ai_supply_reason(fleet: FleetState) -> Dictionary:
	var stock: ProvisionLedger = sim.get("provisions")
	var siege_target := capture.target_for(fleet.id)
	var target := capture.site_snapshot(siege_target)
	if not target.is_empty() and target.life > 0 and target.owner != fleet.side \
			and (sim.st.clock_ms >= _attack_pulse_ms or _siege_blocked.get(fleet.id) == siege_target) \
			and _site_attack_range(fleet.pos, target.point):
		var shot := _siege_payment(fleet)
		if not shot.ready:
			return {"kind": "shot", "provisions": shot.needs_provisions,
				"ammo": [shot.category] if shot.needs_ammo else []}
	var next_shot: Dictionary = sim.salvo.call("next_logistics_block", fleet)
	if not next_shot.is_empty():
		return next_shot
	var row: Dictionary = stock.ledger(fleet)
	var ammo := _standard_ammo(fleet)
	var needs_provisions: bool = row.max > 0 and row.current * 4 <= row.max
	var needs_ammo: bool = ammo.capacity > 0 and ammo.missing * 4 >= ammo.capacity * 3
	return {"kind": "ratio", "provisions": needs_provisions, "ammo_ratio": needs_ammo} \
		if needs_provisions or needs_ammo else {}


func ai_supply_options(fleet: FleetState, reason: Dictionary, ignore := "") -> Dictionary:
	var sites := _site_snapshot(_facility_support_snapshot())
	var chosen := {}
	for id: String in sites:
		if id == ignore:
			continue
		var site: Dictionary = sites[id]
		var offer := _support_offer(fleet, site)
		if not satisfies_supply_reason(reason, offer):
			continue
		var course := _shortest_supply_course(fleet.pos, site)
		if not is_finite(course.distance):
			continue
		var candidate := {"site": id, "point": course.point, "distance": course.distance,
			"provisions": offer.provisions, "ammo_total": offer.ammo_total}
		if chosen.is_empty() or _is_shorter_support_course(candidate, chosen):
			chosen = candidate
	return chosen


func ai_supply_destination_valid(fleet: FleetState, attempt: Dictionary) -> bool:
	var site: Dictionary = _site_snapshot(_facility_support_snapshot()).get(attempt.site, {})
	return not site.is_empty() and _in_support_range(attempt.point, site.point, site.radius) \
		and satisfies_supply_reason(attempt.reason, _support_offer(fleet, site)) \
		and (sim.terrain == null or sim.terrain.next_waypoint(fleet.pos, attempt.point).is_finite())


func ai_within_supply_range(fleet: FleetState, site_id: String) -> bool:
	var site: Dictionary = _site_snapshot(_facility_support_snapshot()).get(site_id, {})
	return not site.is_empty() and _in_support_range(fleet.pos, site.point, site.radius)


func satisfies_supply_reason(reason: Dictionary, offer: Dictionary) -> bool:
	if offer.is_empty():
		return false
	var provisions: bool = reason.provisions and offer.provisions > 0
	if reason.kind == "ratio":
		return provisions or (reason.ammo_ratio and offer.ammo_total > 0)
	if reason.provisions and not provisions:
		return false
	for category in reason.ammo:
		if int(offer.rounds.get(category, 0)) <= 0:
			return false
	return provisions or not reason.ammo.is_empty()


func _is_shorter_support_course(a: Dictionary, b: Dictionary) -> bool:
	for field in ["distance", "provisions", "ammo_total"]:
		if a[field] != b[field]:
			return a[field] < b[field] if field == "distance" else a[field] > b[field]
	return a.site < b.site
