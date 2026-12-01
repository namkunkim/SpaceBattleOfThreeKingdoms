extends RefCounted

const Grid := preload("res://core/battle/hex_battle_rules.gd")
const CELL_DISTANCE := 24.0
const GRID_SCALE := CELL_DISTANCE / Grid.WIDTH
const DETECTION_CELLS := 2
const SCOUT_CELLS := 3
const FLEET_CAPACITY := 2
const WEAPON_CELLS := {"line_fire": 1, "intercept": 1, "torpedo": 1, "artillery": 1, "fighter": 1}

static func distance(a: Vector2, b: Vector2) -> int:
	return Grid.cell_distance(cell(a), cell(b))

static func cell(point: Vector2) -> Vector2i:
	return Grid.cell(BattleRules.quant_v(point) * (Grid.WIDTH / CELL_DISTANCE))
