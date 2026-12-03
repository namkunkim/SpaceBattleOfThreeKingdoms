extends RefCounted

# Facility and occupation areas use fixed operation cells.

const Grid := preload("res://core/battle/hex_battle_rules.gd")
const CELL_DISTANCE := 24.0
const GRID_SCALE := CELL_DISTANCE / Grid.WIDTH

static func distance(a: Vector2, b: Vector2) -> int:
	return Grid.cell_distance(cell(a), cell(b))

static func cell(point: Vector2) -> Vector2i:
	return Grid.cell(point * (Grid.WIDTH / CELL_DISTANCE))
