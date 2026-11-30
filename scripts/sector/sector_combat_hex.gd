extends RefCounted

const Grid := preload("res://core/battle/hex_battle_rules.gd")
const CELL_DISTANCE := 24.0
const DETECTION_CELLS := 2
const SCOUT_CELLS := 4
const WEAPON_CELLS := {"line_fire": 2, "intercept": 3, "torpedo": 3, "artillery": 4, "fighter": 3}

static func distance(a: Vector2, b: Vector2) -> int:
	return Grid.distance(a * (Grid.WIDTH / CELL_DISTANCE), b * (Grid.WIDTH / CELL_DISTANCE))
