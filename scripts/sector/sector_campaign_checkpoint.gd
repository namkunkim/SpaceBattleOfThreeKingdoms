extends RefCounted
## Completed-tick checkpoint for the Red Cliffs continuous-coordinate campaign.

const Lifetime := preload("res://scripts/legacy_battle_lifetime.gd")
const StateFields := preload("res://core/battle/operation_private_state.gd")
const MAX_BYTES := 16 * 1024 * 1024
const FORMAT := "red-cliffs-campaign-logistics/checkpoint"
const SIM_FIELDS := ["hex_combat", "_hex_ordered_moves", "_hex_move_status", "command_log",
	"_queue", "sub_ms", "_reinf_def", "first_hit_tick", "endless", "_sector_formation_args",
	"_ordered_headings", "_planet_batteries", "sector_fighter_target", "_waiting_for_berth",
	"_berth_reservations", "_berth_holds", "_berth_relocations"]
const SERVICE_FIELDS := {
	"salvo": ["_ordered_fighters", "_collecting_salvo_batch", "_salvo_batch"],
	"detect": ["contacts"],
	"terrain": ["zones"],
	"morale": ["plague_ticks", "crisis_sent", "rally_uses", "plague_bp_total", "recoveries",
		"_cost_total", "_dispersed", "_plague"],
	"supply": ["bases"],
	"cmd": ["stats"],
	"assault": ["stats"],
	"skills": ["side_fx", "used_n", "stats", "_views"],
	"decisions": ["cards", "done", "_seq", "_crisis_armed", "_seen_retreat"],
	"chain": ["host_sq", "charges", "letters", "mode", "susp_m", "warned", "win_off",
		"win_start", "win_end", "_win_state", "fires", "_revert", "_hazards", "_zone_seq",
		"sensor_until", "card_id", "stats"],
	"cai": ["last_view", "last_known", "stats", "_focus", "_resupply", "_ready_ms"],
}
const OPERATION_FIELDS := ["facility_controls", "planet_controls", "outpost_supply", "fortress_hp",
	"fortress_supply", "fortress_screened", "_planet_supply", "supply_units", "_last_check_ms",
	"_attack_pulse_ms", "_relay_pulse_ms", "_production_elapsed_ms", "_relay_was_active",
	"_siege_blocked", "_player_order_sequence", "_next_order_sequence"]
const CAPTURE_FIELDS := ["_sites", "_orders", "_hits", "_last_pulse_tick", "_clock_tick"]


static func capture(sim: BattleSim, profile: Dictionary, rules_version: int) -> Dictionary:
	var operation: RefCounted = sim.get("campaign_logistics")
	if operation == null:
		return {}
	var services := {}
	for key in SERVICE_FIELDS:
		var service: Object = sim.get(key)
		if service != null:
			services[key] = StateFields._take(service, SERVICE_FIELDS[key])
	var provisions: RefCounted = sim.get("provisions")
	var fingerprint := sim.fingerprint()
	return {"format": FORMAT, "rules_version": rules_version,
		"seed": sim.st.seed_id, "hz": sim.st.hz, "rng_key": sim.rng.profile_id,
		"profile": profile.duplicate(true),
		"sim": StateFields._take(sim, SIM_FIELDS), "state": StateFields._take(sim.st, StateFields.STATE),
		"fleets": _take_list(sim.st.fleets, StateFields.FLEET),
		"missiles": _take_list(sim.st.missiles, StateFields.MISSILE),
		"swarms": _take_list(sim.st.swarms, StateFields.SWARM),
		"services": services, "operation": StateFields._take(operation, OPERATION_FIELDS),
		"sites": StateFields._take(operation.get("capture"), CAPTURE_FIELDS),
		"provisions": StateFields._take(provisions, ["_ledgers"]), "fingerprint": fingerprint}


static func restore(packet: Variant, sim_script: Script, rules_version: int) -> Dictionary:
	if not packet is Dictionary or packet.get("format") != FORMAT or packet.get("rules_version") != rules_version:
		return _failed("incompatible_checkpoint")
	if not packet.get("seed") is int or not packet.get("hz") is int:
		return _failed("invalid_checkpoint")
	var profile: Variant = packet.get("profile")
	if packet.hz != BattleRules.TICK_HZ or not profile is Dictionary or not profile.get("sector_operation") is Dictionary \
			or not profile.sector_operation.get("logistics_only", false) \
			or not profile.has("profile_id") or not profile.has("combat") or not profile.has("rules") \
			or not profile.has("ally") or not profile.has("foe"):
		return _failed("invalid_checkpoint")
	var sim: BattleSim = sim_script.new(packet.seed, packet.hz, profile)
	var operation: RefCounted = sim.get("campaign_logistics")
	if operation == null or sim.rng.profile_id != packet.get("rng_key"):
		return _reject_restore(sim, "invalid_checkpoint")
	sim.drain_events()
	var provisions: RefCounted = sim.get("provisions")
	var capture_core: RefCounted = operation.get("capture")
	if not _assign(sim, packet.get("sim"), SIM_FIELDS) or not _assign(sim.st, packet.get("state"), StateFields.STATE) \
			or not _assign(operation, packet.get("operation"), OPERATION_FIELDS) \
			or not _assign(capture_core, packet.get("sites"), CAPTURE_FIELDS) \
			or not _assign(provisions, packet.get("provisions"), ["_ledgers"]):
		return _reject_restore(sim, "invalid_checkpoint")
	if not _restore_rosters(sim.st, packet) or not _restore_services(sim, packet.get("services")):
		return _reject_restore(sim, "invalid_checkpoint")
	if sim.fingerprint() != packet.get("fingerprint"):
		return _reject_restore(sim, "checkpoint_state_mismatch")
	return {"ok": true, "sim": sim, "profile": profile.duplicate(true), "error": ""}


static func write(path: String, packet: Dictionary) -> Error:
	if packet.is_empty():
		return ERR_UNAVAILABLE
	var bytes := var_to_bytes(packet)
	if bytes.size() > MAX_BYTES:
		return ERR_OUT_OF_MEMORY
	var temporary := path + ".pending"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_buffer(bytes)
	file.flush()
	var error := file.get_error()
	file.close()
	if error != OK:
		return error
	return DirAccess.rename_absolute(ProjectSettings.globalize_path(temporary), ProjectSettings.globalize_path(path))


static func read(path: String) -> Variant:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() <= 0 or file.get_length() > MAX_BYTES:
		return null
	return bytes_to_var(file.get_buffer(file.get_length()))


static func _take_list(values: Array, fields: Array) -> Array[Dictionary]:
	var records: Array[Dictionary] = []
	for value in values:
		records.append(StateFields._take(value, fields))
	return records


static func _assign(object: Object, record: Variant, fields: Array) -> bool:
	if not StateFields._shape(record, object, fields):
		return false
	StateFields._put(object, record, fields)
	return true


static func _restore_rosters(state: BattleState, packet: Dictionary) -> bool:
	if not packet.get("fleets") is Array or not packet.get("missiles") is Array or not packet.get("swarms") is Array:
		return false
	state.fleets.clear()
	state.missiles.clear()
	state.swarms.clear()
	for row in packet.fleets:
		var fleet := FleetState.new()
		if not _assign(fleet, row, StateFields.FLEET):
			return false
		state.fleets.append(fleet)
	for row in packet.missiles:
		var missile := BattleState.Missile.new()
		if not _assign(missile, row, StateFields.MISSILE):
			return false
		state.missiles.append(missile)
	for row in packet.swarms:
		var swarm := BattleState.Swarm.new()
		if not _assign(swarm, row, StateFields.SWARM):
			return false
		state.swarms.append(swarm)
	state._idx_n = -1
	return true


static func _restore_services(sim: BattleSim, services: Variant) -> bool:
	if not services is Dictionary:
		return false
	for key in SERVICE_FIELDS:
		var service: Object = sim.get(key)
		if service == null:
			if services.has(key):
				return false
		elif not _assign(service, services.get(key), SERVICE_FIELDS[key]):
			return false
	return true


static func _reject_restore(sim: BattleSim, reason: String) -> Dictionary:
	Lifetime.release(sim)
	return _failed(reason)


static func _failed(reason: String) -> Dictionary:
	return {"ok": false, "sim": null, "error": reason}
