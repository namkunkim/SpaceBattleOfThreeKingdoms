extends SalvoCombat

const SectorFormation := preload("res://view/sector/sector_formation.gd")
const CombatHex := preload("res://scripts/sector/sector_combat_hex.gd")
const HEX_WEAPON_BALANCE := {
	"intercept": {"base_damage": 100},
	"line_fire": {"base_damage": 150, "shot": {"energy": 20, "heat": 30}},
	"artillery": {"base_accuracy_bp": 9000},
	"fighter": {"base_damage": 180},
}

var _ordered_fighters: Dictionary[int, int] = {}
var _base_weapons: Dictionary
var _collecting_hex_volley := false
var _hex_volley: Array[Dictionary] = []

func _init(host: BattleSim, combat: Dictionary) -> void:
	super(host, combat)
	_base_weapons = combat.weapons

func set_hex_weapon_balance(enabled: bool) -> void:
	C.weapons = _base_weapons
	if not enabled:
		return
	C.weapons = _base_weapons.duplicate(true)
	for category: String in HEX_WEAPON_BALANCE:
		var changes: Dictionary = HEX_WEAPON_BALANCE[category]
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
	return CombatHex.CELL_DISTANCE * (1.0 + mobility / BattleRules.BP)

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
	if kind != "fighter" or fleet.side != 0:
		return super.pull(fleet, kind)
	var requested := int(sim.get("sector_fighter_target"))
	var reason := super.pull(fleet, kind)
	if reason.is_empty() and requested >= 0:
		_ordered_fighters[fleet.id] = requested
	return reason

func step() -> void:
	for fleet in sim.st.fleets:
		if fleet.side == 0:
			fleet.counter_pending = false
	_collecting_hex_volley = bool(sim.get("sector_hex_ranges"))
	super.step()
	_collecting_hex_volley = false
	if not _hex_volley.is_empty():
		_resolve_volley(_hex_volley)
		_hex_volley.clear()
	_ordered_fighters.clear()

func _resolve(shot: Dictionary) -> void:
	if _collecting_hex_volley:
		_hex_volley.append(shot)
	else:
		super._resolve(shot)

func _resolve_volley(shots: Array[Dictionary]) -> void:
	if sim.get("sector_hex_ranges"):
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

func platforms(fleet: FleetState, category: String) -> Array:
	var available := super.platforms(fleet, category)
	if sim.get("sector_hex_ranges") and CombatHex.WEAPON_CELLS.has(category):
		for platform: Dictionary in available:
			platform.range = CombatHex.WEAPON_CELLS[category] * CombatHex.CELL_DISTANCE
	return available

func _range_cap(fleet: FleetState, category: String) -> float:
	if sim.get("sector_hex_ranges") and CombatHex.WEAPON_CELLS.has(category):
		# Both fleets may sit off-center. Keep the prefilter conservative and let qualifying check cells.
		return (CombatHex.WEAPON_CELLS[category] + 2) * CombatHex.CELL_DISTANCE
	return super._range_cap(fleet, category)

func qualifying(fleet: FleetState, category: String, target: FleetState, cap := -1.0) -> Array:
	if not sim.get("sector_hex_ranges") or not CombatHex.WEAPON_CELLS.has(category):
		return super.qualifying(fleet, category, target, cap)
	var aim := _aim(fleet, target)
	var reach: int = CombatHex.WEAPON_CELLS[category]
	if CombatHex.distance(fleet.pos, target.pos) > reach or CombatHex.distance(fleet.pos, aim) > reach:
		return []
	var offset := aim - fleet.pos
	var angle := rad_to_deg(absf(BattleRules.ang_diff(fleet.heading, offset.angle())))
	var arc_delta := terr.arc_delta(fleet.pos, aim) if terr else 0.0
	return platforms(fleet, category).filter(func(platform):
		return offset.is_zero_approx() or angle <= maxf(0.0, platform.arc + arc_delta) * 0.5 + 0.001)

func _pick_target(fleet: FleetState, category: String) -> Dictionary:
	if category != "fighter" or fleet.side != 0:
		return super._pick_target(fleet, category)
	var target_id := int(sim.get("sector_fighter_target"))
	if target_id < 0:
		target_id = _ordered_fighters.get(fleet.id, -1)
	var target := sim.st.by_id(target_id)
	if target == null or target.side == fleet.side or not sim.sees(fleet, target) or (sim.chain and sim.chain.truce(fleet, target)):
		return {"tgt": null, "q": []}
	var qualified := qualifying(fleet, category, target)
	return {"tgt": target if not qualified.is_empty() else null, "q": qualified}

func _sector_formation(formation: String) -> String:
	if formation in SectorFormation.POLICY.ids:
		return formation
	return SectorFormation.POLICY.fallbacks.get(formation, C.default_formation)
