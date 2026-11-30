extends RefCounted

const POLICY := {
	"ids": ["FRM-06", "FRM-05", "FRM-01", "FRM-03", "FRM-02"],
	"fallbacks": {"FRM-04": "FRM-01", "FRM-07": "FRM-03"},
}

const PURPOSE := {
	"FRM-06": "신속 이동",
	"FRM-05": "집중 돌파",
	"FRM-01": "정면 압박",
	"FRM-03": "방어·호위",
	"FRM-02": "양익 포위",
}

static func draw_symbol(canvas: CanvasItem, id: String, center: Vector2, tint: Color, scale := 1.0) -> void:
	var apex := center + Vector2(0, -7) * scale
	var right := center + Vector2(8, 7) * scale
	var left := center + Vector2(-8, 7) * scale
	match id:
		"FRM-06":
			canvas.draw_line(center + Vector2.UP * 8.0 * scale, center + Vector2.DOWN * 8.0 * scale, tint, 2.4, true)
		"FRM-05":
			canvas.draw_polyline(PackedVector2Array([apex, right, left, apex]), tint, 2.0, true)
		"FRM-01":
			canvas.draw_colored_polygon(PackedVector2Array([apex, right, left]), tint)
		"FRM-03":
			canvas.draw_circle(center, 7.0 * scale, tint, false, 2.0, true)
			canvas.draw_circle(center, 2.5 * scale, tint, false, 1.6, true)
		"FRM-02":
			canvas.draw_arc(center + Vector2.UP * 3.0 * scale, 8.0 * scale, 0.0, PI, 24, tint, 2.4, true)

static func group_offsets(count: int, id: String, heading: float, gap: float) -> Array[Vector2]:
	var offsets: Array[Vector2] = []
	if count < 1:
		return offsets
	var center := Vector2.ZERO
	for i in count:
		var p := Vector2.ZERO
		if id == "FRM-03" and count > 1:
			p = Vector2.from_angle(TAU * i / count) * gap / (2.0 * sin(PI / count))
		elif i > 0:
			p = _rank_point(i - 1, id) * gap * 0.5
		p = p.rotated(heading)
		offsets.append(p)
		center += p
	center /= count
	for i in count:
		offsets[i] -= center
	return offsets

static func _rank_point(rank: int, id: String) -> Vector2:
	match id:
		"FRM-06":
			return Vector2(-3.5 - rank * 2.0, 0.0)
		"FRM-05":
			var row := 0
			var column := rank
			while column > row:
				column -= row + 1
				row += 1
			return Vector2(-3.5 - row * 2.3, (column - row * 0.5) * 2.5)
		"FRM-01":
			var row := rank >> 2
			var column := rank % 4
			return Vector2(-3.5 - row * 2.4 - absf(column - 1.5) * 0.5, (column - 1.5) * 2.3 + (row % 2) * 1.1)
		_:
			var wing := -1.0 if rank % 2 == 0 else 1.0
			var distance := 1.0 + float(rank >> 1)
			return Vector2(-3.5 - distance * 0.65, wing * distance * 2.15)
