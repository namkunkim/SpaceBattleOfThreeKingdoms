extends SalvoCombat

const SectorFormation := preload("res://view/sector/sector_formation.gd")
const CombatHex := preload("res://scripts/sector/sector_combat_hex.gd")

var _ordered_fighters: Dictionary[int, int] = {}

func _init(host: BattleSim, combat: Dictionary) -> void:
	super(host, combat)

func init_fleet(fleet: FleetState, definition: Dictionary) -> void:
	var mapped := definition.duplicate()
	mapped["formation_id"] = _sector_formation(str(definition.get("formation_id", C.default_formation)))
	if fleet.side == 0:
		mapped["counter_launch"] = false
	super.init_fleet(fleet, mapped)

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
	super.step()
	_ordered_fighters.clear()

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
	if CombatHex.distance(fleet.pos, aim) > CombatHex.WEAPON_CELLS[category]:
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
