extends RefCounted

const Grid := preload("res://core/battle/hex_battle_rules.gd")
const CELL_DISTANCE := 24.0
const GRID_SCALE := CELL_DISTANCE / Grid.WIDTH
const DETECTION_CELLS := 2
const SCOUT_CELLS := 3
const SHORT_CELLS := 1
const LONG_CELLS := 2
const WEAPON_CELLS := {"line_fire": SHORT_CELLS, "intercept": SHORT_CELLS, "torpedo": SHORT_CELLS,
	"artillery": LONG_CELLS, "fighter": LONG_CELLS}

static func distance(a: Vector2, b: Vector2) -> int:
	return Grid.cell_distance(cell(a), cell(b))

static func cell(point: Vector2) -> Vector2i:
	return Grid.cell(point * (Grid.WIDTH / CELL_DISTANCE))
