extends Node2D

const ORIGINAL_MAP := Rect2(-3200.0, -2100.0, 6400.0, 4200.0)
const MAP := Rect2(ORIGINAL_MAP.position * 2.0, ORIGINAL_MAP.size * 2.0)
const CLEAR := Vector2(285.0, 235.0)
const CENTRAL_SYSTEM := Vector2(72.0, -42.0)
const GAS_COLORS := [Color("#627ba3"), Color("#876686"), Color("#508e87"), Color("#927056")]
const MAP_SEED := 683210
const NAVIGATION_GRID := Vector2i(256, 168)
const NAVIGATION_DENSITY := 0.106
const OUTER_NAVIGATION_DENSITY := 0.284

static var _navigation := {}

var random := RandomNumberGenerator.new()
var coverage := FastNoiseLite.new()
var strands := FastNoiseLite.new()
var gas: ImageTexture
var _minimap: ImageTexture
var stars := PackedVector2Array()
var stones: Array[Dictionary] = []
var systems: Array[Dictionary] = []
var center := Vector2.ZERO
var zoom := 1.0
var view_scale := Vector2.ONE
var _last_size := Vector2.ZERO

func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	generate_map()
	zoom = get_viewport_rect().size.x / MAP.size.x


func horizontal_axis(x: float) -> float:
	return sin(x * 0.0019) * 115.0 + sin(x * 0.0049) * 36.0

func vertical_axis(y: float) -> float:
	return sin(y * 0.0026) * 124.0 - sin(y * 0.0061) * 31.0

func lane_clearance(point: Vector2) -> float:
	var horizontal_width := CLEAR.y + 35.0 * sin(point.x * 0.0031 + 0.8)
	var vertical_width := CLEAR.x + 47.0 * sin(point.y * 0.0039 - 0.7)
	return maxf(horizontal_width - absf(point.y - horizontal_axis(point.x)),
		vertical_width - absf(point.x - vertical_axis(point.y)))

static func model_scale(battle_size: Vector2) -> float:
	var size := battle_size * CameraRig.S / MAP.size
	return sqrt(size.x * size.y)

static func from_battle(point: Vector2, battle_size: Vector2) -> Vector2:
	return MAP.position + point / battle_size * MAP.size

static func to_battle(point: Vector2, battle_size: Vector2) -> Vector2:
	return (point - MAP.position) / MAP.size * battle_size

func clear_lane(point: Vector2) -> bool:
	return lane_clearance(point) >= 0.0

func density(point: Vector2) -> float:
	var warp := Vector2(strands.get_noise_2dv(point + Vector2(1700.0, 230.0)),
		strands.get_noise_2dv(point + Vector2(-640.0, 1830.0))) * 145.0
	var warped := point + warp
	var broad := coverage.get_noise_2dv(warped * Vector2(0.74, 1.12))
	var fine := strands.get_noise_2dv(warped)
	return smoothstep(-0.31, 0.37, broad + fine * 0.25)

func stone_banding(point: Vector2) -> float:
	var bend := coverage.get_noise_2dv(point * 0.55 + Vector2(918.0, 257.0)) * 480.0
	var ridge := strands.get_noise_2dv(Vector2(point.x * 0.72, point.y + bend))
	return lerpf(0.28, 0.92, smoothstep(-0.37, 0.42, ridge))

func _configure_density() -> void:
	random.seed = MAP_SEED
	coverage.seed = random.randi_range(1, 2000000000)
	coverage.frequency = 0.0015
	coverage.fractal_octaves = 3
	strands.seed = random.randi_range(1, 2000000000)
	strands.frequency = 0.007
	strands.fractal_octaves = 4

func _stone_density(point: Vector2) -> float:
	var edge_density := smoothstep(5.0, 130.0, -lane_clearance(point))
	return pow(density(point + Vector2(144.0, -73.0)), 1.65) * edge_density * stone_banding(point)

func _gas_edge_density(point: Vector2, boundary: float) -> float:
	var ragged_edge := 42.0 + smoothstep(-0.28, 0.42, coverage.get_noise_2dv(point + Vector2(925.0, 0.0))) * 270.0
	return smoothstep(15.0, ragged_edge, boundary)

func _gas_density(point: Vector2, boundary: float, cloud: float) -> float:
	return pow(cloud, 1.65) * _gas_edge_density(point, boundary)

func _navigation_density(point: Vector2) -> float:
	var boundary := -lane_clearance(point)
	if boundary < 110.0:
		return 0.0
	var gas_density := _gas_density(point, boundary, density(point))
	return maxf(_stone_density(point), gas_density)

static func navigation_field() -> Dictionary:
	if _navigation.is_empty():
		var map = load("res://view/sector/sector_map.gd").new()
		map._configure_density()
		_navigation = map._build_navigation_field()
		map.free()
	return _navigation.duplicate(true)

func _build_navigation_field() -> Dictionary:
	var mask := Image.create_empty(NAVIGATION_GRID.x, NAVIGATION_GRID.y, false, Image.FORMAT_RGBA8)
	var resolution := Vector2(NAVIGATION_GRID)
	for y in NAVIGATION_GRID.y:
		for x in NAVIGATION_GRID.x:
			var point := MAP.position + (Vector2(x, y) + Vector2(0.5, 0.5)) / resolution * MAP.size
			var threshold := NAVIGATION_DENSITY if ORIGINAL_MAP.has_point(point) else OUTER_NAVIGATION_DENSITY
			if _navigation_density(point) >= threshold:
				mask.set_pixel(x, y, Color.WHITE)
	var bitmap := BitMap.new()
	bitmap.create_from_image_alpha(mask)
	var blocked := []
	for polygon in bitmap.opaque_to_polygons(Rect2i(Vector2i.ZERO, NAVIGATION_GRID), 1.0):
		var area := 0.0
		for i in polygon.size():
			area += polygon[i].cross(polygon[(i + 1) % polygon.size()])
		if absf(area) * 0.5 < 14.0:
			continue
		var vertices := []
		for point in polygon:
			var uv := point / resolution
			vertices.append([uv.x, uv.y])
		blocked.append(vertices)
	var waypoints := [[0.5, 0.5]]
	for fraction: float in [-0.38, -0.20, 0.20, 0.38]:
		var x := MAP.size.x * fraction
		var y := MAP.size.y * fraction
		waypoints.append([0.5 + fraction, 0.5 + horizontal_axis(x) / MAP.size.y])
		waypoints.append([0.5 + vertical_axis(y) / MAP.size.x, 0.5 + fraction])
	return {"blocked": blocked, "waypoints": waypoints}

func generate_map() -> void:
	_configure_density()
	for i in 2300:
		stars.append(random_point())
	for i in 21000:
		var p := random_point()
		if lane_clearance(p) >= -5.0 or random.randf() > _stone_density(p):
			continue
		stones.append({"p": p, "radius": 0.8 + pow(random.randf(), 1.85) * 12.4,
			"angle": random.randf_range(0.0, TAU), "shape": random.randf(),
			"shade": random.randf_range(0.35, 0.88)})
	add_system(CENTRAL_SYSTEM)
	for pass_index in 2:
		for arm in 4:
			if systems.size() >= 8:
				break
			var track := -1.0 if (arm + pass_index) % 2 == 0 else 1.0
			place_system(arm, track)
	for attempt in 32:
		if systems.size() >= 8:
			break
		var track := -1.0 if attempt % 2 == 0 else 1.0
		place_system(random.randi_range(0, 3), track)
	build_gas()

func place_system(arm: int, track: float) -> void:
	var direction := -1.0 if arm % 2 == 0 else 1.0
	for attempt in 64:
		var p: Vector2
		if arm < 2:
			var x := direction * random.randf_range(380.0, 2960.0)
			p = Vector2(x, horizontal_axis(x) + random.randf_range(-100.0, 100.0))
		else:
			var y := direction * random.randf_range(330.0, 1860.0)
			p = Vector2(vertical_axis(y) + track * random.randf_range(114.0, 151.0), y)
		if lane_clearance(p) < 110.0:
			continue
		var separated := true
		for existing in systems:
			if p.distance_to(existing.p) < 470.0:
				separated = false
				break
		if not separated:
			continue
		add_system(p)
		return

func add_system(p: Vector2) -> void:
	var orbits: Array[float] = []
	for orbit in random.randi_range(3, 5):
		orbits.append(random.randf_range(0.0, TAU))
	systems.append({"p": p, "orbits": orbits,
		"color": Color("#ffd391").lerp(Color("#b6dcff"), random.randf()),
		"name": "SYS %02d" % (systems.size() + 1)})

func random_point() -> Vector2:
	return Vector2(random.randf_range(MAP.position.x, MAP.end.x),
		random.randf_range(MAP.position.y, MAP.end.y))

func build_gas() -> void:
	var dimensions := Vector2i(1728, 1134)
	var image := Image.create_empty(dimensions.x, dimensions.y, false, Image.FORMAT_RGBA8)
	for y in dimensions.y:
		for x in dimensions.x:
			var uv := (Vector2(x, y) + Vector2(0.5, 0.5)) / Vector2(dimensions)
			var p := MAP.position + uv * MAP.size
			var boundary := -lane_clearance(p)
			if boundary <= 15.0:
				continue
			var cloud := density(p)
			var contour := coverage.get_noise_2dv(p * 0.75 + Vector2(440, -960)) * 40.0
			var stream := Vector2(p.x * 0.69 + p.y * 0.45, p.y * 2.0 + p.x * 0.28 + contour)
			var grain := strands.get_noise_2dv(stream * 3.7)
			var thread := smoothstep(0.01, 0.61, grain) * smoothstep(0.29, 0.78, cloud)
			var filament := 0.5 + strands.get_noise_2dv(p * 2.0) * 0.5
			var vacancy := smoothstep(-0.43, 0.24, coverage.get_noise_2dv(p * 0.43 + Vector2(760.0, -360.0)))
			var gas_density := _gas_density(p, boundary, cloud)
			var haze := smoothstep(0.075, 0.31, gas_density) * 0.22
			var alpha := minf(1.0, (gas_density * (0.16 + filament * 0.34 + thread * 0.34) + haze) * lerpf(0.42, 1.0, vacancy))
			var temperature := smoothstep(-0.49, 0.48, coverage.get_noise_2dv(p * 0.58 + Vector2(2250, -740)))
			var tint := Color("#475d78").lerp(Color("#79695f"), temperature)
			tint = tint.lightened(thread * 0.14)
			tint.a = alpha
			image.set_pixel(x, y, tint)
	gas = ImageTexture.create_from_image(image)

func set_view(focus: Vector2, scale: Vector2, alpha: float) -> void:
	visible = alpha > 0.001
	if not visible:
		return
	self_modulate.a = alpha
	var screen := get_viewport_rect().size
	if focus.is_equal_approx(center) and scale.is_equal_approx(view_scale) and screen == _last_size:
		return
	center = focus
	view_scale = scale
	zoom = sqrt(scale.x * scale.y)
	_last_size = screen
	queue_redraw()

func world_at(pixel: Vector2) -> Vector2:
	return (pixel - get_viewport_rect().size * 0.5) / view_scale + center

func minimap_texture() -> Texture2D:
	if _minimap != null or gas == null:
		return _minimap
	const PREVIEW_SIZE := Vector2i(456, 300)
	var cloud := gas.get_image()
	if cloud == null:
		return null
	cloud.resize(PREVIEW_SIZE.x, PREVIEW_SIZE.y, Image.INTERPOLATE_LANCZOS)
	var preview := Image.create_empty(PREVIEW_SIZE.x, PREVIEW_SIZE.y, false, Image.FORMAT_RGBA8)
	preview.fill(Color("#0b1020"))
	preview.blend_rect(cloud, Rect2i(Vector2i.ZERO, PREVIEW_SIZE), Vector2i.ZERO)
	for stone in stones:
		var shade := Color(0.63, 0.70, 0.81, 0.20) if stone.radius < 5.0 else Color(0.76, 0.82, 0.93, 0.42)
		var pixel := Vector2i((Vector2(stone.p) - MAP.position) / MAP.size * Vector2(PREVIEW_SIZE))
		if Rect2i(Vector2i.ZERO, PREVIEW_SIZE).has_point(pixel):
			preview.set_pixelv(pixel, preview.get_pixelv(pixel).blend(shade))
	_minimap = ImageTexture.create_from_image(preview)
	return _minimap


func _draw() -> void:
	var screen := get_viewport_rect().size
	draw_rect(Rect2(Vector2.ZERO, screen), Color("#060912"))
	if gas == null:
		return
	var visible := Rect2(world_at(Vector2.ZERO), screen / view_scale).grow(24.0)
	draw_set_transform(screen * 0.5 - center * view_scale, 0.0, view_scale)
	draw_rect(MAP, Color("#0b1020"))
	for i in stars.size():
		var p := stars[i]
		if visible.has_point(p):
			var strength := 0.20 + float(i % 7) * 0.073
			draw_circle(p, (0.45 + float(i % 3) * 0.14) / zoom, Color(0.69, 0.79, 0.91, strength))
	draw_texture_rect(gas, MAP, false)
	draw_rect(MAP, Color("#3c4d68"), false, 1.0 / zoom)
	for stone in stones:
		var p: Vector2 = stone.p
		if visible.has_point(p):
			draw_stone(stone)
	for system in systems:
		if visible.grow(130.0).has_point(system.p):
			draw_system(system)
	draw_set_transform(Vector2.ZERO)

const ROCK_SHAPES := 12

static func rock_variant(value: float) -> int:
	return clampi(floori(value * ROCK_SHAPES), 0, ROCK_SHAPES - 1)

static func rock_outline(variant: int) -> PackedVector2Array:
	var shape := (float(variant) + 0.5) / ROCK_SHAPES
	var corners := 5 + floori(shape * 5.0)
	var stretch := lerpf(0.95, 1.75, shape)
	var thickness := lerpf(0.78, 0.47, shape)
	var outline := PackedVector2Array()
	for corner in corners:
		var direction := (corner + 0.13 * sin(corner * 2.4 + shape * 8.0)) * TAU / corners
		var irregularity := 0.78 + 0.24 * sin(corner * 2.77 + shape * 27.0)
		outline.append(Vector2(cos(direction) * stretch, sin(direction) * thickness) * irregularity)
	return outline


func draw_stone(stone: Dictionary) -> void:
	var p: Vector2 = stone.p
	var radius: float = stone.radius
	var tint := Color("#8993a9").darkened(1.0 - float(stone.shade))
	if radius * zoom < 2.0:
		draw_circle(p, maxf(radius, 0.42 / zoom), tint)
		return
	var hull := PackedVector2Array()
	var shape: float = stone.shape
	var angle: float = stone.angle
	var outline := rock_outline(rock_variant(shape))
	var corners := outline.size()
	for point in outline:
		hull.append(p + point.rotated(angle) * radius)
	var base_colors := PackedColorArray([tint.darkened(0.30)])
	for corner in corners:
		draw_primitive(PackedVector2Array([p, hull[corner], hull[(corner + 1) % corners]]),
			base_colors, PackedVector2Array())
	var crest := p + Vector2(-0.22, -0.17).rotated(angle) * radius
	for side in 3:
		var index := (side + floori(shape * 11.0)) % corners
		draw_primitive(PackedVector2Array([crest, hull[index], hull[(index + 1) % corners]]),
			PackedColorArray([tint.lightened(0.12 + 0.10 * side)]), PackedVector2Array())
	if radius * zoom > 8.0:
		draw_line(hull[1], crest, tint.darkened(0.47), 0.9 / zoom, true)
		draw_line(crest, hull[corners - 1], tint.lightened(0.22), 0.65 / zoom, true)

func draw_system(system: Dictionary) -> void:
	var p: Vector2 = system.p
	var tint: Color = system.color
	var orbits: Array[float] = system.orbits
	var font := ThemeDB.fallback_font
	if zoom < 0.65:
		draw_circle(p, 7.0 / zoom, Color(0.95, 0.77, 0.54, 0.14))
		draw_circle(p, 3.3 / zoom, tint, true, -1.0, true)
		draw_string(font, p + Vector2(10.0, -6.0) / zoom, system.name,
			HORIZONTAL_ALIGNMENT_LEFT, -1, roundi(13.0 / zoom), Color("#c7d2e5"))
		return
	for i in orbits.size():
		var radius := 20.0 + i * 19.0
		draw_arc(p, radius, 0.0, TAU, 72, Color(0.40, 0.59, 0.78, 0.30), 0.75 / zoom, true)
		var body := p + Vector2.from_angle(orbits[i]) * radius
		var color: Color = GAS_COLORS[i % GAS_COLORS.size()].lightened(0.29)
		draw_circle(body, 2.2 + float(i % 3) * 0.9, color, true, -1.0, true)
		if zoom >= 2.0:
			draw_circle(body + Vector2(-0.6, -0.6), 1.1, color.lightened(0.35), true, -1.0, true)
	for i in range(5, 1, -1):
		draw_circle(p, i * 2.5, Color(tint, 0.035), true, -1.0, true)
	draw_circle(p, 5.2, tint, true, -1.0, true)
