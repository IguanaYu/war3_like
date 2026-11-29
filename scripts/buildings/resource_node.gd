extends StaticBody2D
## 资源点：金矿、树、岩石。
## 占据若干格子：在寻路网格上是障碍，物理上也是一堵墙，单位绕着走。
## 金矿和树能被工人采；岩石只是地形。原点在占地矩形的左上角。
## 生成用 World.spawn_resource()，不要直接 instantiate。

enum Kind { GOLD, LUMBER, ROCK }

const CELL := 32
const KIND_NAMES := {Kind.GOLD: "gold", Kind.LUMBER: "lumber", Kind.ROCK: "rock"}

var kind: int = Kind.ROCK
var cells := Rect2i()
var amount_left: float = 0.0
var depleted: bool = false

@onready var collision: CollisionShape2D = $CollisionShape2D


## 加入场景树之前调用
func setup(node_kind: int, cell_rect: Rect2i, amount: float = 0.0) -> void:
	kind = node_kind
	cells = cell_rect
	amount_left = amount
	position = PathGrid.cells_to_rect(cell_rect).position


func _ready() -> void:
	var size := PathGrid.cells_to_rect(cells).size
	var shape := RectangleShape2D.new()
	shape.size = size
	collision.shape = shape
	collision.position = size * 0.5
	PathGrid.set_rect_solid(cells, true)
	World.register_resource(self)


## "gold" / "lumber" / "rock"
func resource_kind() -> String:
	return KIND_NAMES[kind]


func is_depleted() -> bool:
	return depleted


func center() -> Vector2:
	return PathGrid.cells_to_rect(cells).get_center()


## 工人取走 n 单位资源，返回实际取到的数量（可能少于 n）。
## 取完就枯竭：树会消失并让出格子；金矿留着但不能再采。
func take(n: float) -> float:
	if depleted or kind == Kind.ROCK:
		return 0.0
	var got: float = minf(n, amount_left)
	amount_left -= got
	if amount_left <= 0.0:
		_set_depleted()
	return got


func _set_depleted() -> void:
	depleted = true
	if kind == Kind.LUMBER:
		PathGrid.set_rect_solid(cells, false)
		World.unregister_resource(self)
		queue_free()
	else:
		queue_redraw()


## 资源周围一圈能站人的格子中心，按离 from 由近到远排好。
## 工人多的时候用 slot 错开站位，避免全挤在同一个点。
func harvest_point_near(from: Vector2, slot: int = 0) -> Vector2:
	var points: Array[Vector2] = []
	for x in range(cells.position.x - 1, cells.end.x + 1):
		for y in range(cells.position.y - 1, cells.end.y + 1):
			var cell := Vector2i(x, y)
			# 只取外圈
			if x >= cells.position.x and x < cells.end.x and y >= cells.position.y and y < cells.end.y:
				continue
			if not PathGrid.is_solid(cell):
				points.append(PathGrid.cell_center(cell))
	if points.is_empty():
		return center()
	points.sort_custom(func(a: Vector2, b: Vector2) -> bool:
		return a.distance_squared_to(from) < b.distance_squared_to(from))
	# 最近的 4 个点轮流用
	return points[slot % mini(4, points.size())]


## 程序化画一个占位图（PR9 换正式美术）
func _draw() -> void:
	var size := PathGrid.cells_to_rect(cells).size
	var middle := size * 0.5
	match kind:
		Kind.GOLD:
			draw_rect(Rect2(Vector2.ZERO, size), Color("6b5537"))
			draw_circle(middle, minf(size.x, size.y) * 0.42, Color("4a3a26"))
			var gold := Color("e6b422") if not depleted else Color("5a4a30")
			for i in 6:
				var angle := TAU * float(i) / 6.0
				draw_circle(middle + Vector2(cos(angle), sin(angle)) * size.x * 0.22, 3.5, gold)
			draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.35), false, 2.0)
		Kind.LUMBER:
			draw_rect(Rect2(middle - Vector2(3, 3), Vector2(6, 8)), Color("5b3f24"))
			draw_circle(middle - Vector2(4, 2), 13.0, Color("2f6b2a"))
			draw_circle(middle + Vector2(5, 3), 11.0, Color("3d8534"))
			draw_circle(middle - Vector2(2, 7), 8.0, Color("4fa045"))
		Kind.ROCK:
			var grey := Color("7d7d78")
			draw_colored_polygon(PackedVector2Array([
				Vector2(2, size.y - 2), Vector2(0, middle.y), Vector2(middle.x * 0.6, 2),
				Vector2(size.x - 3, 4), Vector2(size.x, size.y - 4)]), grey)
			draw_colored_polygon(PackedVector2Array([
				Vector2(middle.x * 0.6, 2), Vector2(size.x - 3, 4), Vector2(middle.x, middle.y)]), grey.darkened(0.2))
