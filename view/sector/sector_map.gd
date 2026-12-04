extends Node2D

const ORIGINAL_MAP := Rect2(-3200.0, -2100.0, 6400.0, 4200.0)
const MAP := Rect2(ORIGINAL_MAP.position * 2.0, ORIGINAL_MAP.size * 2.0)
const CLEAR := Vector2(285.0, 235.0)
const CENTRAL_SYSTEM := Vector2(72.0, -42.0)
# Sector map units. Vessel models and this layout use the same terrain scale.
const STAR_RADIUS := 64.0
const ORBIT_RADII := [86.0, 123.0, 163.0, 206.0, 250.0]
const PLANET_RADII := [8.0, 11.0, 20.0, 15.0, 10.0]
const SYSTEM_EXTENT := 260.0
const SYSTEM_ELEVATION := -80.0
const FACILITY_CLEARANCE := 5.0
const HABITABLE_PLANET := 1
const DEFENSE_RADIUS := 48.0
const DEFENSE_ORBIT_RADIUS := 24.0
const DEFENSE_SATELLITE_COUNT := 6
const DEFENSE_SYSTEM_SIDES := {"SYS 02": 0, "SYS 03": 1, "SYS 05": 0}
const LANDMARK_FONT := preload("res://assets/fonts/Pretendard-Medium.otf")
const RELOCATED_SYSTEMS := {
	"SYS 02": Vector2(-1920.0, 55.0),
	"SYS 03": Vector2(2238.0, -48.0),
	"SYS 05": Vector2(66.0, 580.0),
}
const FACILITIES := [
	{"id": "Fortress", "name": "우주 군사 요새", "p": Vector2(-255.0, -250.0),
		"radius": 18.0, "color": Color("#f2ae70")},
	{"id": "RelayCity", "name": "우주 중계 도시", "p": Vector2(-107.0, -137.0),
		"radius": 16.0, "color": Color("#70d7dd")},
	{"id": "RelayOutpost", "name": "소형 중계 기지", "p": Vector2(320.0, 145.0),
		"radius": 8.0, "color": Color("#93baf0")},
]
const GAS_COLORS := [Color("#627ba3"), Color("#876686"), Color("#508e87"), Color("#927056")]
const MAP_SEED := 683210
const NAVIGATION_GRID := Vector2i(256, 168)
# Keep the original area threshold and calibrate the expanded area to 60% overall.
const NAVIGATION_DENSITY := 0.067
const OUTER_NAVIGATION_DENSITY := 0.287
const BLOCKED_FILL := Color(0.86, 0.30, 0.24, 0.23)
const BLOCKED_EDGE := Color(1.0, 0.57, 0.42, 0.58)

static var _navigation := {}
static var _layout := {}

var random := RandomNumberGenerator.new()
var coverage := FastNoiseLite.new()
var strands := FastNoiseLite.new()
var gas: Texture2D = preload("res://assets/sector_gas.png")
var _minimap: ImageTexture
var stars := PackedVector2Array()
var stones: Array[Dictionary] = []
var systems: Array[Dictionary] = []
var operation_site_owners: Dictionary[String, int] = {}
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

static func defended_planets() -> Array[Dictionary]:
	var layout := _sector_layout()
	return layout.defenses.duplicate(true)


static func defense_color(side: int) -> Color:
	return Color("#79e2d5") if side == 0 else Color("#f59ca7")


static func _sector_layout() -> Dictionary:
	if _layout.is_empty():
		var map = load("res://view/sector/sector_map.gd").new()
		map._generate_layout()
		var defenses: Array[Dictionary] = []
		for system: Dictionary in map.systems:
			if DEFENSE_SYSTEM_SIDES.has(system.name):
				var defense: Dictionary = _system_defense(system)
				system.defense = defense
				defenses.append(defense)
		_layout = {"stars": map.stars, "stones": map.stones, "systems": map.systems, "defenses": defenses}
		map.free()
	return _layout


static func _system_defense(system: Dictionary) -> Dictionary:
	var angle: float = system.orbits[HABITABLE_PLANET]
	var center: Vector2 = Vector2(system.p) + planet_offset(HABITABLE_PLANET, angle)
	var satellites := PackedVector2Array()
	for index in DEFENSE_SATELLITE_COUNT:
		var bearing := angle + PI / DEFENSE_SATELLITE_COUNT + TAU * index / DEFENSE_SATELLITE_COUNT
		satellites.append(center + Vector2.from_angle(bearing) * DEFENSE_ORBIT_RADIUS)
	return {"system": system.name, "p": center, "side": DEFENSE_SYSTEM_SIDES[system.name],
		"satellites": satellites}


func generate_map() -> void:
	_configure_density()
	var layout := _sector_layout()
	stars = layout.stars
	stones.assign(layout.stones.duplicate(true))
	systems.assign(layout.systems.duplicate(true))

func _generate_layout() -> void:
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
	# Keep the seeded orbit layouts for the three strategic systems.
	systems.assign(systems.filter(func(system: Dictionary) -> bool:
		return RELOCATED_SYSTEMS.has(system.name)))
	for system in systems:
		system.p = RELOCATED_SYSTEMS[system.name]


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

static func planet_offset(index: int, angle: float) -> Vector2:
	return Vector2.from_angle(angle) * float(ORBIT_RADII[index])


static func planet_color(index: int) -> Color:
	return Color(GAS_COLORS[index % GAS_COLORS.size()]).lightened(0.29)


func random_point() -> Vector2:
	return Vector2(random.randf_range(MAP.position.x, MAP.end.x),
		random.randf_range(MAP.position.y, MAP.end.y))


# Offline generator for refreshing the baked texture; never called during map initialization.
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
func set_operation_site_owner(site: String, owner: int) -> void:
	operation_site_owners[site] = owner
	queue_redraw()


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
	for system in systems:
		var pixel := Vector2i((Vector2(system.p) - MAP.position) / MAP.size * Vector2(PREVIEW_SIZE))
		preview.set_pixelv(pixel, Color(system.color))
	for facility in FACILITIES:
		var pixel := Vector2i((Vector2(facility.p) - MAP.position) / MAP.size * Vector2(PREVIEW_SIZE))
		var marker_size := 2 if facility.id == "RelayOutpost" else 3
		preview.fill_rect(Rect2i(pixel - Vector2i.ONE, Vector2i(marker_size, marker_size)), facility.color)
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
		if visible.grow(SYSTEM_EXTENT).has_point(system.p):
			draw_system(system)
	for facility in FACILITIES:
		if visible.has_point(facility.p):
			draw_facility(facility)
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
	for i in orbits.size():
		var radius: float = ORBIT_RADII[i]
		draw_arc(p, radius, 0.0, TAU, 96, Color(0.40, 0.59, 0.78, 0.23), 0.75 / zoom, true)
		var body := p + planet_offset(i, orbits[i])
		var color := planet_color(i)
		var body_radius: float = PLANET_RADII[i]
		draw_circle(body, body_radius, color.darkened(0.35), true, -1.0, true)
		if body_radius * zoom > 4.0:
			draw_circle(body - Vector2.ONE * body_radius * 0.21,
				body_radius * 0.63, color, true, -1.0, true)
	for i in range(4, 0, -1):
		draw_circle(p, STAR_RADIUS * (1.0 + i * 0.12), Color(tint, 0.045), true, -1.0, true)
	draw_circle(p, STAR_RADIUS, tint, true, -1.0, true)
	if zoom < 0.65:
		draw_landmark_label(p, STAR_RADIUS, system.name, Color("#c7d2e5"))
	if system.has("defense"):
		_draw_planet_defense(system.defense, p, str(system.name))


func _draw_planet_defense(defense: Dictionary, system_position: Vector2, site: String) -> void:
	var p: Vector2 = defense.p
	var tint := defense_color(operation_site_owners.get(site, int(defense.side)))
	var satellites: PackedVector2Array = defense.satellites
	if zoom < 0.65:
		var radius := maxf(DEFENSE_ORBIT_RADIUS, 5.0 / zoom)
		draw_arc(p, radius, 0.0, TAU, 36, tint, 1.0 / zoom, true)
		var font := LANDMARK_FONT
		var text := "×%d" % satellites.size()
		var size := maxi(1, roundi(12.0 / zoom))
		var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
		var horizontal := -1.0 if p.x < system_position.x else 1.0
		var at := p + Vector2(horizontal * (radius + 3.0 / zoom), 11.0 / zoom)
		if horizontal < 0.0:
			at.x -= width
		draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size,
			maxi(1, roundi(3.0 / zoom)), Color("#080d19"))
		draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, tint)
		return
	draw_arc(p, DEFENSE_ORBIT_RADIUS, 0.0, TAU, 48, Color(tint, 0.65), 1.0 / zoom, true)
	for satellite in satellites:
		var radial := p.direction_to(satellite)
		var lateral := radial.orthogonal()
		var reach := maxf(3.2, 2.0 / zoom)
		draw_line(satellite - lateral * reach, satellite + lateral * reach, tint, 1.2 / zoom, true)
		draw_colored_polygon(PackedVector2Array([satellite + radial * reach, satellite + lateral * reach * 0.5,
			satellite - radial * reach, satellite - lateral * reach * 0.5]), Color("#effaff"))


func facility_label_rect(facility: Dictionary) -> Rect2:
	var radius := _facility_radius(facility)
	var font_size := maxi(1, roundi(13.0 / zoom))
	var label_position: Vector2 = facility.p + Vector2(radius + 5.0 / zoom, -5.0 / zoom)
	var baseline := (label_position - center) * view_scale + get_viewport_rect().size * 0.5
	var label_size := LANDMARK_FONT.get_string_size(facility.name, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var ascent := LANDMARK_FONT.get_ascent(font_size)
	return Rect2(baseline - Vector2(0.0, ascent * view_scale.y), label_size * view_scale).grow(2.0)


func _facility_radius(facility: Dictionary) -> float:
	var minimum_pixels := 5.0 if facility.id == "RelayOutpost" else 7.0
	return maxf(float(facility.radius), minimum_pixels / zoom)


func draw_facility(facility: Dictionary) -> void:
	var p: Vector2 = facility.p
	var tint: Color = facility.color
	if operation_site_owners.has(str(facility.id)):
		tint = defense_color(operation_site_owners[str(facility.id)])
	var radius := _facility_radius(facility)
	if facility.id == "Fortress":
		var outline := PackedVector2Array([
			p + Vector2(-radius, -radius), p + Vector2(radius, -radius),
			p + Vector2(radius, radius), p + Vector2(-radius, radius),
			p + Vector2(-radius, -radius)])
		draw_colored_polygon(outline.slice(0, 4), Color("#312b33"))
		draw_polyline(outline, tint, 1.4 / zoom, true)
		draw_line(p - Vector2(radius, 0), p + Vector2(radius, 0), tint, 1.0 / zoom, true)
		draw_line(p - Vector2(0, radius), p + Vector2(0, radius), tint, 1.0 / zoom, true)
	else:
		draw_circle(p, radius, Color("#203742"), true, -1.0, true)
		draw_arc(p, radius, 0.0, TAU, 48, tint, 1.4 / zoom, true)
		draw_line(p - Vector2(radius * 1.35, 0), p + Vector2(radius * 1.35, 0), tint, 1.0 / zoom, true)
	draw_circle(p, maxf(radius * 0.21, 2.2 / zoom), tint, true, -1.0, true)
	draw_landmark_label(p, radius, facility.name, tint)


func draw_landmark_label(p: Vector2, radius: float, label: String, color: Color) -> void:
	var font := LANDMARK_FONT
	var at := p + Vector2(radius + 5.0 / zoom, -5.0 / zoom)
	var size := maxi(1, roundi(13.0 / zoom))
	draw_string_outline(font, at, label, HORIZONTAL_ALIGNMENT_LEFT, -1, size,
		maxi(1, roundi(2.0 / zoom)), Color("#080d19"))
	draw_string(font, at, label, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)
