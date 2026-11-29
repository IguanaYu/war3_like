extends Node
## 寻路网格（autoload：PathGrid）。AStarGrid2D 的薄封装：32 像素一格，只记静态障碍
## （建筑、树、岩石、金矿、地图边框）。单位之间不进网格，靠碰撞体和局部避让解决。

const CELL := 32

var _astar := AStarGrid2D.new()
var cols := 0
var rows := 0
var rect := Rect2()            # 地图像素范围，原点固定 (0, 0)


func _ready() -> void:
	_astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	_astar.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	_astar.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE


## 建立空网格并封一圈 1 格宽的边框。关卡开始时调用一次。
## 注意 AStarGrid2D.update() 不会清掉上一次的障碍标记，必须显式清空，
## 否则重开关卡或测试之间会残留旧的障碍。
func setup(map_rect: Rect2) -> void:
	rect = Rect2(Vector2.ZERO, map_rect.size)
	cols = int(ceil(rect.size.x / CELL))
	rows = int(ceil(rect.size.y / CELL))
	_astar.region = Rect2i(0, 0, cols, rows)
	_astar.cell_size = Vector2(CELL, CELL)
	_astar.update()
	_astar.fill_solid_region(Rect2i(0, 0, cols, rows), false)
	set_rect_solid(Rect2i(0, 0, cols, 1), true)
	set_rect_solid(Rect2i(0, rows - 1, cols, 1), true)
	set_rect_solid(Rect2i(0, 0, 1, rows), true)
	set_rect_solid(Rect2i(cols - 1, 0, 1, rows), true)


## 世界坐标 -> 格子
func to_cell(p: Vector2) -> Vector2i:
	return Vector2i(int(floor(p.x / CELL)), int(floor(p.y / CELL)))


## 格子 -> 该格中心的世界坐标
func cell_center(c: Vector2i) -> Vector2:
	return Vector2(c.x * CELL + CELL * 0.5, c.y * CELL + CELL * 0.5)


## 格子矩形 -> 世界矩形
func cells_to_rect(r: Rect2i) -> Rect2:
	return Rect2(r.position.x * CELL, r.position.y * CELL, r.size.x * CELL, r.size.y * CELL)


func in_bounds(c: Vector2i) -> bool:
	return c.x >= 0 and c.y >= 0 and c.x < cols and c.y < rows


func set_solid(c: Vector2i, solid: bool) -> void:
	if in_bounds(c):
		_astar.set_point_solid(c, solid)


func set_rect_solid(r: Rect2i, solid: bool) -> void:
	for x in range(r.position.x, r.end.x):
		for y in range(r.position.y, r.end.y):
			set_solid(Vector2i(x, y), solid)


func is_solid(c: Vector2i) -> bool:
	return not in_bounds(c) or _astar.is_point_solid(c)


func is_solid_at(p: Vector2) -> bool:
	return is_solid(to_cell(p))


## 一块格子矩形（可带外扩 margin 格）是否全部空闲。选址用
func is_rect_free(r: Rect2i, margin: int = 0) -> bool:
	var grown := r.grow(margin)
	for x in range(grown.position.x, grown.end.x):
		for y in range(grown.position.y, grown.end.y):
			if is_solid(Vector2i(x, y)):
				return false
	return true


## 离 c 最近的空闲格（由近到远一圈圈找）。找不到时原样返回 c
func nearest_free_cell(c: Vector2i, max_radius: int = 16) -> Vector2i:
	if not is_solid(c):
		return c
	for r in range(1, max_radius + 1):
		for x in range(c.x - r, c.x + r + 1):
			for y in [c.y - r, c.y + r]:
				if not is_solid(Vector2i(x, y)):
					return Vector2i(x, y)
		for y in range(c.y - r + 1, c.y + r):
			for x in [c.x - r, c.x + r]:
				if not is_solid(Vector2i(x, y)):
					return Vector2i(x, y)
	return c


## 求一条从 from 到 to 的世界坐标路径（不含起点）。
## 起点或终点落在障碍里时，会先挪到最近的空闲格。
## 普通寻路要求完整路径。移动指令可允许走到离目标最近的可达格。
func find_path(from: Vector2, to: Vector2, allow_partial: bool = false) -> PackedVector2Array:
	var start_cell := nearest_free_cell(to_cell(from))
	var goal_cell := to_cell(to)
	var target_cell := nearest_free_cell(goal_cell)
	if is_solid(start_cell) or is_solid(target_cell):
		return PackedVector2Array()
	var ids := _astar.get_id_path(start_cell, target_cell, allow_partial)
	if ids.is_empty():
		return PackedVector2Array()
	if ids.size() == 1 and ids[0] == start_cell and start_cell != target_cell:
		return PackedVector2Array()
	var points := PackedVector2Array()
	for id in ids:
		points.append(cell_center(id))
	# 走到了所点的空闲格才使用精确坐标，不能把部分路径接到障碍另一端。
	if ids[-1] == goal_cell:
		points[-1] = to
	return _smooth(from, points)


func has_path(from: Vector2, to: Vector2) -> bool:
	return not find_path(from, to).is_empty()


## 拉绳：从锚点能直线看到的最远点之前的中间点都删掉。
## 每次最多向后看 12 个点，避免长路径上做 O(n²) 的视线检查。
func _smooth(from: Vector2, points: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	var anchor := from
	var i := 0
	while i < points.size():
		var far := i
		var last := mini(points.size() - 1, i + 12)
		for j in range(last, i - 1, -1):
			if _line_clear(anchor, points[j]):
				far = j
				break
		out.append(points[far])
		anchor = points[far]
		i = far + 1
	return out


## a 到 b 的直线是否不穿过障碍格（每半个格子采样一次）
func _line_clear(a: Vector2, b: Vector2) -> bool:
	var dist := a.distance_to(b)
	var steps := int(ceil(dist / (CELL * 0.5))) + 1
	for i in range(steps + 1):
		if is_solid_at(a.lerp(b, float(i) / float(steps))):
			return false
	return true
