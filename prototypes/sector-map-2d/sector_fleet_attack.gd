extends RefCounted
## Schedules player-ordered volleys and feeds the shared tactical effects.

const Combat := preload("res://tactical_fleet_combat.gd")
const FLIGHT_TIMES := [0.20, 1.48, 0.40]
const IMPACT_TIMES := [0.10, 0.18, 0.12]
const RELOAD_TIMES := [1.10, 2.80, 1.45]
# Preserve the original three-shot volley damage as every ship fires.
const VOLLEY_DAMAGE_SCALE := 3.0
const VOLLEY_SPREAD := 0.48
const MAX_SIMULTANEOUS_SHIPS := 4

var combat := Combat.new()
var active_shots: Array[Dictionary] = []
var launched_shots: Array[Dictionary] = []
var repeat_orders: Dictionary[int, Dictionary] = {}
var pending_shots: Array[Dictionary] = []
var ship_counts: PackedInt32Array
var elapsed := 0.0
var next_emitter := 0


func _init(counts: PackedInt32Array) -> void:
	ship_counts = counts
	combat.reset_fleets(counts)


func fire(sources: Array[int], target: int, weapon: Combat.Weapon, repeating: bool) -> void:
	for source in sources:
		if source == target or combat.life[source] <= 0.0 or combat.life[target] <= 0.0:
			continue
		stop(source)
		_queue_volley(source, target, weapon, elapsed, repeating)
		if repeating:
			repeat_orders[source] = {
				"target": target, "weapon": weapon, "next_fire": elapsed + RELOAD_TIMES[weapon],
			}


func stop(source: int) -> void:
	if repeat_orders.erase(source):
		# Launched shots and independent single volleys still complete.
		pending_shots.assign(pending_shots.filter(func(shot: Dictionary) -> bool:
			return shot.source != source or not shot.repeating or shot.launch <= elapsed))


func advance(delta: float) -> void:
	launched_shots.clear()
	var steps := maxi(1, ceili(delta * 60.0))
	var step := delta / steps
	for i in steps:
		_advance_step(step)


func _advance_step(delta: float) -> void:
	elapsed += delta
	for source in repeat_orders.keys():
		var order := repeat_orders[source]
		var target: int = order.target
		if combat.life[source] <= 0.0 or combat.life[target] <= 0.0:
			stop(source)
		elif elapsed >= order.next_fire:
			_queue_volley(source, target, order.weapon, order.next_fire, true)
			order.next_fire += RELOAD_TIMES[order.weapon]
	active_shots.clear()
	var remaining: Array[Dictionary] = []
	for shot in pending_shots:
		var age: float = elapsed - shot.launch
		var flight: float = FLIGHT_TIMES[shot.weapon]
		var impact_time: float = IMPACT_TIMES[shot.weapon]
		if age >= flight + impact_time:
			continue
		remaining.append(shot)
		if age < 0.0:
			continue
		if not shot.has("progress"):
			launched_shots.append(shot)
		shot.impact = age >= flight
		shot.progress = (age - flight) / impact_time if shot.impact else age / flight
		active_shots.append(shot)
	pending_shots = remaining
	combat.resolve_hits(active_shots, 0, delta)


func _queue_volley(source: int, target: int, weapon: Combat.Weapon,
		start: float, repeating: bool) -> void:
	var source_count := ship_counts[source]
	var damage_scale := VOLLEY_DAMAGE_SCALE / source_count
	var firing_order := range(source_count)
	firing_order.shuffle()
	var group_sizes: Array[int] = []
	var unassigned := source_count
	while unassigned > 0:
		var size := mini(unassigned, randi_range(1, MAX_SIMULTANEOUS_SHIPS))
		group_sizes.append(size)
		unassigned -= size

	var interval := VOLLEY_SPREAD / maxi(1, group_sizes.size() - 1)
	var next_ship := 0
	for group in group_sizes.size():
		var launch := start + group * interval
		for member in group_sizes[group]:
			var ship: int = firing_order[next_ship]
			pending_shots.append({
				"source": source, "target": target, "target_fleet": target,
				"source_ship": ship,
				"target_ship": (ship + source + target) % ship_counts[target],
				"weapon": weapon, "emitter": next_emitter, "launch": launch,
				"damage_scale": damage_scale, "repeating": repeating,
			})
			next_emitter += 1
			next_ship += 1
