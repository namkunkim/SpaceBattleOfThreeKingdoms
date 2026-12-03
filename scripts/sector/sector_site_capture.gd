extends RefCounted
## Shared LIFE and ownership for sector facilities, planets, and satellites.

const ATTACK_INTERVAL_S := 5
const ATTACK_DAMAGE := 50
const RECHARGE_DELAY_S := 30
const RECHARGE_INTERVAL_S := 5
const RECHARGE_FRACTION := 0.2

var _sites: Dictionary = {}
var _orders: Dictionary = {}
var _events: Array[Dictionary] = []
var _attack_ticks: int
var _recharge_delay_ticks: int
var _recharge_ticks: int
var _last_pulse_tick := -1
var _clock_tick := 0
var _hits: Array[Dictionary] = []


func _init(hz: int) -> void:
	var ticks_per_second := maxi(1, hz)
	_attack_ticks = ATTACK_INTERVAL_S * ticks_per_second
	_recharge_delay_ticks = RECHARGE_DELAY_S * ticks_per_second
	_recharge_ticks = RECHARGE_INTERVAL_S * ticks_per_second


func register_site(id: String, point: Vector2, owner: int, life_max: int, attack_radius: float) -> bool:
	if id.is_empty() or _sites.has(id) or not point.is_finite() or owner < 0 or owner > 1 \
			or life_max <= 0 or not is_finite(attack_radius) or attack_radius <= 0.0:
		return false
	_sites[id] = {
		"id": id, "point": point, "owner": owner, "life": life_max, "life_max": life_max,
		"attack_radius": attack_radius, "recharge_tick": -1, "last_hit_tick": -1,
	}
	return true


func set_player_order(fleet_id: int, side: int, site_id: String, can_control: Callable) -> bool:
	return can_control.is_valid() and bool(can_control.call(fleet_id)) \
		and _set_order(fleet_id, side, site_id)


func set_automatic_order(fleet_id: int, side: int, site_id: String) -> bool:
	return _set_order(fleet_id, side, site_id)


func _set_order(fleet_id: int, side: int, site_id: String) -> bool:
	var site: Dictionary = _sites.get(site_id, {})
	if fleet_id < 0 or side < 0 or side > 1 or site.is_empty() or int(site.owner) == side:
		return false
	_orders[fleet_id] = {"side": side, "site": site_id}
	return true


func clear_order(fleet_id: int) -> void:
	_orders.erase(fleet_id)


func target_for(fleet_id: int) -> String:
	return String(_orders.get(fleet_id, {}).get("site", ""))


func ordered_fleets() -> Array:
	var ids := _orders.keys()
	ids.sort()
	return ids


func queue_hit(site_id: String, side: int, damage: int, tick: int, event_id: int,
		source_id: int, hit_index := 0) -> bool:
	var site: Dictionary = _sites.get(site_id, {})
	if site.is_empty() or site.owner == side or site.life <= 0 or damage <= 0:
		return false
	_hits.append({"site": site_id, "side": side, "damage": damage, "tick": tick,
		"event_id": event_id, "source_id": source_id, "index": hit_index})
	return true


func resolve_hits_and_recovery(tick: int) -> void:
	_clock_tick = maxi(_clock_tick, tick)
	_hits.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a.tick != b.tick:
			return a.tick < b.tick
		return a.index < b.index if a.event_id == b.event_id else a.event_id < b.event_id)
	var pending: Array[Dictionary] = []
	for hit in _hits:
		if hit.tick > tick:
			pending.append(hit)
			continue
		if apply_damage(hit.site, hit.side, hit.damage, hit.tick, hit.source_id) and not _events.is_empty():
			# The next emitted event carries the original shot identity too.
			var event_index := _events.size() - 1
			_events[event_index].value.event_id = hit.event_id
			_events[event_index].value.hit_index = hit.index
			if _events[event_index].kind == "sector_site_captured":
				_events[event_index - 1].value.event_id = hit.event_id
				_events[event_index - 1].value.hit_index = hit.index
	_hits = pending
	_update_recharge(tick)


func step(tick: int, fleet_info: Callable, can_reach: Callable) -> void:
	_clock_tick = maxi(_clock_tick, tick)
	# One pulse per aligned tick, with fleet ID as the stable tie-break.
	if tick > _last_pulse_tick and tick > 0 and tick % _attack_ticks == 0:
		_last_pulse_tick = tick
		var fleet_ids := _orders.keys()
		fleet_ids.sort()
		for id in fleet_ids:
			var order: Dictionary = _orders.get(id, {})
			if not order.is_empty():
				_attack_site(int(id), order, tick, fleet_info, can_reach)
	_update_recharge(tick)


func _attack_site(fleet_id: int, order: Dictionary, tick: int,
		fleet_info: Callable, can_reach: Callable) -> void:
	var site: Dictionary = _sites[order.site]
	var info: Dictionary = fleet_info.call(fleet_id)
	if info.is_empty() or not bool(info.get("active", false)) or int(info.get("side", -1)) != int(order.side):
		return
	var point: Vector2 = info.point
	if point.distance_squared_to(site.point) > float(site.attack_radius) ** 2.0:
		return
	if bool(can_reach.call(point, site.point)):
		apply_damage(order.site, order.side, ATTACK_DAMAGE, tick, fleet_id)


func apply_damage(site_id: String, attacker_side: int, amount: int, tick: int, source_id := -1) -> bool:
	var site: Dictionary = _sites.get(site_id, {})
	if site.is_empty() or amount <= 0 or tick < 0 or attacker_side < 0 or attacker_side > 1 \
			or int(site.owner) == attacker_side or int(site.life) <= 0:
		return false
	var damage := mini(amount, int(site.life))
	_clock_tick = maxi(_clock_tick, tick)
	site.life -= damage
	site.last_hit_tick = tick
	site.recharge_tick = tick + _recharge_delay_ticks
	_emit("sector_site_hit", tick, source_id, site, {"damage": damage, "attacker_side": attacker_side})
	if int(site.life) == 0:
		var previous_owner: int = site.owner
		site.owner = attacker_side
		for id in _orders.keys():
			var order: Dictionary = _orders[id]
			if order.site == site_id and int(order.side) == attacker_side:
				clear_order(int(id))
		_emit("sector_site_captured", tick, source_id, site, {"previous_owner": previous_owner})
	return true


func _update_recharge(tick: int) -> void:
	var ids := _sites.keys()
	ids.sort()
	for id in ids:
		var site: Dictionary = _sites[id]
		if int(site.recharge_tick) < 0 or tick < int(site.recharge_tick):
			continue
		var amount := mini(int(site.life_max) - int(site.life),
			ceili(float(site.life_max) * RECHARGE_FRACTION))
		site.life += amount
		site.recharge_tick = tick + _recharge_ticks if int(site.life) < int(site.life_max) else -1
		_emit("sector_site_recharged", tick, -1, site, {"amount": amount})


func _emit(kind: String, tick: int, source_id: int, site: Dictionary, extra: Dictionary) -> void:
	var value := {
		"site": site.id, "owner": site.owner, "life": site.life, "life_max": site.life_max,
	}
	value.merge(extra)
	_events.append({"kind": kind, "tick": tick, "sq": source_id, "other": -1,
		"pos": site.point, "value": value})


func site_snapshot(id: String) -> Dictionary:
	var site: Dictionary = _sites.get(id, {}).duplicate(true)
	if not site.is_empty():
		var hit: int = site.last_hit_tick
		site.under_attack = hit >= 0 and _clock_tick - hit < _attack_ticks
		site.recovering = int(site.recharge_tick) >= 0 and _clock_tick - hit >= _recharge_delay_ticks
	return site


func snapshot() -> Dictionary:
	var result := {}
	for id in _sites:
		result[id] = site_snapshot(id)
	return result


func drain_events() -> Array[Dictionary]:
	var events := _events
	_events = []
	return events


func state_key() -> String:
	var values: Array = [_clock_tick, _last_pulse_tick, _hits]
	var site_ids := _sites.keys()
	site_ids.sort()
	for id in site_ids:
		values.append(_sites[id])
	var fleet_ids := _orders.keys()
	fleet_ids.sort()
	for id in fleet_ids:
		values.append([id, _orders[id]])
	return str(values)
