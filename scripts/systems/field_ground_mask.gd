extends RefCounted
## 烘焙边境旷野的地表混合权重。每像素对应八个世界像素，只在进关时生成。
## 红通道的中值为普通草地，两侧分别为林地和浅草；绿、蓝、Alpha 是磨损草、夯土和板岩。

const MASK_STEP := 8.0
const LIGHT_GRASS := 0
const FOREST := 1
const WORN_GRASS := 2
const EARTH := 3
const SLATE := 4

# 主路绕过现有中央岩群的南侧和东侧。
const MAIN_TRAIL := [
	Vector2(350, 1465), Vector2(510, 1420), Vector2(710, 1320), Vector2(900, 1200),
	Vector2(1080, 1220), Vector2(1264, 1245), Vector2(1460, 1165), Vector2(1622, 1120),
	Vector2(1705, 1005), Vector2(1740, 880), Vector2(1830, 750), Vector2(1995, 635),
	Vector2(2140, 550), Vector2(2220, 470),
]

# 只在旷地画浅草。每组是圆斑中心及横纵半径，边缘由噪声打散。
const OPEN_PATCHES := [
	Vector4(550, 1030, 245, 143), Vector4(865, 1560, 285, 190),
	Vector4(1190, 1580, 190, 128), Vector4(1380, 1780, 245, 128),
	Vector4(1760, 1485, 158, 190), Vector4(2220, 1250, 240, 174),
	Vector4(2010, 995, 206, 143), Vector4(1060, 550, 267, 133),
	Vector4(865, 365, 180, 121), Vector4(1600, 465, 240, 132),
	Vector4(415, 425, 164, 116), Vector4(445, 810, 141, 95),
]

var _image: Image
var _noise := FastNoiseLite.new()


func bake(map_size: Vector2, map: Dictionary, level: Dictionary) -> Image:
	var dimensions := Vector2i((map_size / MASK_STEP).ceil())
	_image = Image.create_empty(dimensions.x, dimensions.y, false, Image.FORMAT_RGBA8)
	_image.fill(Color(0.5, 0, 0, 0))
	_noise.seed = 84
	_noise.frequency = 0.015
	for patch in OPEN_PATCHES:
		_spot(Vector2(patch.x, patch.y), Vector2(patch.z, patch.w), LIGHT_GRASS, 0.93)

	# 树与岩石的位置跟关卡数据和镜像对应，画出的颜色没有通行属性。
	var tree_cells: Array = map.get("ally_trees", []) + map.get("middle_trees", [])
	for cell in tree_cells:
		var tree := (Vector2(float(cell[0]), float(cell[1])) + Vector2.ONE * 0.5) * PathGrid.CELL
		_spot(tree, Vector2(80, 64), FOREST, 0.91)
		_spot(map_size - tree, Vector2(80, 64), FOREST, 0.91)
	for cells in map.get("rocks", []):
		var center := _cell_rect_center(cells)
		var radii := Vector2(float(cells[2]), float(cells[3])) * PathGrid.CELL * 0.5 + Vector2(36, 33)
		_spot(center, radii, SLATE, 0.94)
		_spot(map_size - center, radii, SLATE, 0.94)

	var hall := _cell_rect_center(map["ally_hall"])
	var mine := _cell_rect_center(map["ally_mine"])
	_paint_base(hall, mine, 1.0)
	_paint_base(map_size - hall, map_size - mine, -1.0)

	for index in range(MAIN_TRAIL.size() - 1):
		_trail(MAIN_TRAIL[index], MAIN_TRAIL[index + 1], 76.0, 37.0, 0.82)

	# 只给本关实际存在的营地绘制入口，教学关不会留下其他营地的空土圈。
	for camp in level.get("camps", []):
		var position := Vector2(float(camp["pos"][0]), float(camp["pos"][1]))
		_paint_camp(position, map_size * 0.5)
		_paint_camp(map_size - position, map_size * 0.5)

	return _image


func _paint_base(hall: Vector2, mine: Vector2, direction: float) -> void:
	var yard := hall + Vector2(36, 0) * direction
	_spot(yard, Vector2(210, 144), WORN_GRASS, 0.92)
	_spot(yard, Vector2(151, 103), EARTH, 0.95)
	_spot(mine, Vector2(112, 100), WORN_GRASS, 0.90)
	_spot(mine, Vector2(81, 72), EARTH, 0.96)
	var turn := hall.lerp(mine, 0.56) + Vector2(45, 8) * direction
	_trail(hall, turn, 60.0, 29.0, 0.91)
	_trail(turn, mine, 60.0, 29.0, 0.91)


func _paint_camp(center: Vector2, field_center: Vector2) -> void:
	var direction := center.direction_to(field_center)
	var entrance := center + direction * 124.0
	_spot(center, Vector2(118, 84), WORN_GRASS, 0.82)
	_spot(center, Vector2(74, 51), EARTH, 0.70)
	_trail(center + direction * 33.0, entrance, 42.0, 19.0, 0.67)


func _trail(start: Vector2, end: Vector2, shoulder: float, core: float, earth_strength: float) -> void:
	_brush(start, end, Vector2.ONE * shoulder, WORN_GRASS, 0.94)
	_brush(start, end, Vector2.ONE * core, EARTH, earth_strength)


func _spot(center: Vector2, radii: Vector2, layer: int, strength: float) -> void:
	_brush(center, center, radii, layer, strength)


func _brush(start: Vector2, end: Vector2, radii: Vector2, layer: int, strength: float) -> void:
	var padding := radii * 1.25
	var min_x := maxi(0, floori((minf(start.x, end.x) - padding.x) / MASK_STEP))
	var min_y := maxi(0, floori((minf(start.y, end.y) - padding.y) / MASK_STEP))
	var max_x := mini(_image.get_width(), ceili((maxf(start.x, end.x) + padding.x) / MASK_STEP))
	var max_y := mini(_image.get_height(), ceili((maxf(start.y, end.y) + padding.y) / MASK_STEP))
	var axis := (end - start) / radii
	var length_squared := maxf(axis.length_squared(), 0.0001)
	for y in range(min_y, max_y):
		for x in range(min_x, max_x):
			var point := (Vector2(x, y) + Vector2.ONE * 0.5) * MASK_STEP
			var relative := (point - start) / radii
			var projection := clampf(relative.dot(axis) / length_squared, 0.0, 1.0)
			var distance := (relative - axis * projection).length()
			var edge := 1.0 + _noise.get_noise_2d(point.x, point.y) * 0.28
			var weight := (1.0 - smoothstep(edge - 0.49, edge, distance)) * strength
			if weight > 0.004:
				_write_weight(x, y, layer, weight)


func _write_weight(x: int, y: int, layer: int, weight: float) -> void:
	var value := _image.get_pixel(x, y)
	match layer:
		LIGHT_GRASS:
			value.r = maxf(value.r, 0.5 + weight * 0.5)
		FOREST:
			value.r = minf(value.r, maxf(0.5 - weight * 0.5, value.r - weight))
		WORN_GRASS:
			value.g = maxf(value.g, weight)
		EARTH:
			value.b = maxf(value.b, weight)
		SLATE:
			value.a = maxf(value.a, weight)
	_image.set_pixel(x, y, value)


func _cell_rect_center(cells: Array) -> Vector2:
	return Vector2(
		float(cells[0]) + float(cells[2]) * 0.5,
		float(cells[1]) + float(cells[3]) * 0.5
	) * PathGrid.CELL

