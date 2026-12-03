extends RefCounted
## Distances in the continuous battle plane. Range checks never snap a fleet.

const DISTANCE_PER_PROVISION := 24.0
const COURSE_DIRECTIONS := 32


static func units(former_cells: int) -> float:
	return float(former_cells) * DISTANCE_PER_PROVISION


static func within(position: Vector2, point: Vector2, radius: float, terrain: BattleTerrain) -> bool:
	return position.distance_squared_to(point) <= radius * radius \
		and (terrain == null or terrain.can_traverse(position, point))


static func shortest_course(terrain: BattleTerrain, from: Vector2, center: Vector2, radius: float) -> Dictionary:
	if within(from, center, radius, terrain):
		return {"point": from, "distance": 0.0}
	var offset := center.direction_to(from)
	var candidates := PackedVector2Array([center + offset * maxf(0.0, radius - 0.05), center])
	for proportion in [0.999, 0.75, 0.40]:
		for direction in COURSE_DIRECTIONS:
			candidates.append(center + offset.rotated(TAU * direction / COURSE_DIRECTIONS) * radius * proportion)
	var best := Vector2.INF
	var distance := INF
	for point in candidates:
		if from.distance_to(point) >= distance or not within(point, center, radius, terrain):
			continue
		var route := _route_distance(terrain, from, point)
		if route < distance:
			best = point
			distance = route
	return {"point": best, "distance": distance}


static func _route_distance(terrain: BattleTerrain, from: Vector2, destination: Vector2) -> float:
	if terrain == null or terrain.can_traverse(from, destination):
		return from.distance_to(destination)
	var cursor := from
	var distance := 0.0
	var visited := {}
	while cursor != destination:
		var waypoint := terrain.next_waypoint(cursor, destination)
		if not waypoint.is_finite() or waypoint == cursor or visited.has(waypoint):
			return INF
		visited[waypoint] = true
		distance += cursor.distance_to(waypoint)
		cursor = waypoint
	return distance
