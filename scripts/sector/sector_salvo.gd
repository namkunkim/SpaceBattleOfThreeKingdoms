extends SalvoCombat

const SectorFormation := preload("res://view/sector/sector_formation.gd")
const WEAPON_RANGE := 24.0
const BASE_FORMATION_SPEED := 24.0
const WEAPON_BALANCE := {
	"intercept": {"base_damage": 100},
	"line_fire": {"base_damage": 150, "shot": {"energy": 20, "heat": 30}},
	"artillery": {"base_accuracy_bp": 9000},
	"fighter": {"base_damage": 180},
}

var _ordered_fighters: Dictionary[int, int] = {}
var _collecting_salvo_batch := false
var _salvo_batch: Array[Dictionary] = []

func _init(host: BattleSim, combat: Dictionary) -> void:
	super(host, combat)
	for weapon: Dictionary in C.weapons.values():
		for platform: Dictionary in weapon.platforms.values() + weapon.equipment.values():
			platform.range = WEAPON_RANGE
	for category: String in WEAPON_BALANCE:
		var changes: Dictionary = WEAPON_BALANCE[category]
		for key: String in changes:
			if key == "shot":
				C.weapons[category].shot.merge(changes[key], true)
			else:
				C.weapons[category][key] = changes[key]

func init_fleet(fleet: FleetState, definition: Dictionary) -> void:
	var mapped := definition.duplicate()
	mapped["formation_id"] = _sector_formation(str(definition.get("formation_id", C.default_formation)))
	if fleet.side == 0:
		mapped["counter_launch"] = false
	super.init_fleet(fleet, mapped)

func formation_speed_limit(fleet: FleetState) -> float:
	var mobility := float(C.formations[_form_id(fleet)].mobility_bp)
	return BASE_FORMATION_SPEED * (1.0 + mobility / BattleRules.BP)

func _speed(fleet: FleetState) -> float:
	return minf(super._speed(fleet), formation_speed_limit(fleet))

func form_block(fleet: FleetState, formation: String) -> String:
	if formation not in SectorFormation.POLICY.ids:
		return "unknown_formation"
	return super.form_block(fleet, formation)

func force_formation(fleet: FleetState, formation: String) -> void:
	super.force_formation(fleet, _sector_formation(formation))

func _enforce_terrain(fleet: FleetState) -> void:
	super._enforce_terrain(fleet)
	if fleet.formation_id not in SectorFormation.POLICY.ids:
		for formation: String in SectorFormation.POLICY.ids:
			if terrain_allowed(formation):
				force_formation(fleet, formation)
				return

func pull(fleet: FleetState, kind := "volley") -> String:
	if fleet.side != 0 or kind == "volley":
		return super.pull(fleet, kind)
	var category: String = C.charges.commands[kind]
	if platforms(fleet, category).is_empty():
		return "none"
	if int(fleet.wch[category]) < 1:
		return "charges"
	# Manual prompts use the contact's public aim point. The shot pass
	# still checks the actual target position before consuming a charge.
	if kind == "fighter":
		var requested := int(sim.get("sector_fighter_target"))
		if not _public_aim_qualifies(fleet, category, sim.st.by_id(requested)):
			return "no_target"
		_ordered_fighters[fleet.id] = requested
	elif not sim.st.fleets.any(func(target): return _public_aim_qualifies(fleet, category, target)):
		return "no_target"
	fleet.next_fire[category] = mini(fleet.next_fire[category], sim.st.tick)
	return ""

func _public_aim_qualifies(fleet: FleetState, category: String, target: FleetState) -> bool:
	return target != null and target.side != fleet.side and sim.sees(fleet, target) \
		and (sim.chain == null or not sim.chain.truce(fleet, target)) \
		and not _aim_platforms(fleet, category, _aim(fleet, target), WEAPON_RANGE).is_empty()

func step() -> void:
	for fleet in sim.st.fleets:
		if fleet.side == 0:
			fleet.counter_pending = false
	_collecting_salvo_batch = true
	super.step()
	_collecting_salvo_batch = false
	if not _salvo_batch.is_empty():
		_resolve_volley(_salvo_batch)
		_salvo_batch.clear()
	_ordered_fighters.clear()

func _resolve(shot: Dictionary) -> void:
	if _collecting_salvo_batch:
		_salvo_batch.append(shot)
	else:
		super._resolve(shot)

func _resolve_volley(shots: Array[Dictionary]) -> void:
	var sorties := {}
	for shot in shots:
		if shot.cat == "fighter":
			sorties[Vector2i(shot.src.id, shot.tgt.id)] = float(shot.n)
	for shot in shots:
		if shot.cat != "fighter":
			continue
		var opposing := float(sorties.get(Vector2i(shot.tgt.id, shot.src.id), 0.0))
		if opposing > 0.0:
			var survivors := maxf(0.0, float(shot.n) - opposing)
			shot.dmg *= survivors / float(shot.n)
			shot.hit = shot.hit and survivors > 0.0
	for shot in shots:
		super._resolve(shot)

func range_mul(_fleet: FleetState, _category: String) -> float:
	return 1.0

func _range_cap(_fleet: FleetState, _category: String) -> float:
	return WEAPON_RANGE

func qualifying(fleet: FleetState, category: String, target: FleetState, cap := -1.0) -> Array:
	if not sim.sees(fleet, target) or (sim.chain and sim.chain.truce(fleet, target)):
		return []
	var aim := _aim(fleet, target)
	var reach := minf(cap, WEAPON_RANGE) if cap >= 0.0 else WEAPON_RANGE
	if fleet.pos.distance_squared_to(target.pos) > reach * reach:
		return []
	return _aim_platforms(fleet, category, aim, reach)

func _aim_platforms(fleet: FleetState, category: String, aim: Vector2, reach: float) -> Array:
	if fleet.pos.distance_squared_to(aim) > reach * reach:
		return []
	var offset := aim - fleet.pos
	var angle := rad_to_deg(absf(BattleRules.ang_diff(fleet.heading, offset.angle())))
	var arc_delta := terr.arc_delta(fleet.pos, aim) if terr else 0.0
	return platforms(fleet, category).filter(func(platform):
		return offset.is_zero_approx() or angle <= maxf(0.0, platform.arc + arc_delta) * 0.5 + 0.001)

func _pick_target(fleet: FleetState, category: String) -> Dictionary:
	if category != "fighter" or fleet.side != 0:
		return super._pick_target(fleet, category)
	var target := sim.st.by_id(_ordered_fighters.get(fleet.id, -1))
	if target == null or target.side == fleet.side:
		return {"tgt": null, "q": []}
	var qualified := qualifying(fleet, category, target)
	return {"tgt": target if not qualified.is_empty() else null, "q": qualified}

func _sector_formation(formation: String) -> String:
	if formation in SectorFormation.POLICY.ids:
		return formation
	return SectorFormation.POLICY.fallbacks.get(formation, C.default_formation)
