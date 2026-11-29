extends Node2D
## 地面底色。PR9 会换成真正的地形贴图。
## 现在画三样：底色、可开关的网格、障碍格（调寻路时用）。

@export var map_rect: Rect2 = Rect2(0, 0, 2560, 1920)
@export var base_color: Color = Color("55893c")
@export var grid_color: Color = Color(0, 0, 0, 0.12)
@export var solid_color: Color = Color("6b5537")
@export var show_grid: bool = false
@export var show_solid: bool = false


func _init() -> void:
	# 地面要垫在所有东西下面。World 是 autoload，比主场景先画，
	# z 相同的话主场景里的地面就会盖住全部单位和建筑（PR4 修复的 PR0 遗留问题）
	z_index = -10


func _draw() -> void:
	draw_rect(map_rect, base_color)
	if show_solid:
		for x in range(1, PathGrid.cols - 1):
			for y in range(1, PathGrid.rows - 1):
				if PathGrid.is_solid(Vector2i(x, y)):
					draw_rect(PathGrid.cells_to_rect(Rect2i(x, y, 1, 1)), solid_color)
	if not show_grid:
		return
	var cell := 32
	var x := cell
	while x < map_rect.size.x:
		draw_line(Vector2(x, 0), Vector2(x, map_rect.size.y), grid_color, 1.0)
		x += cell
	var y := cell
	while y < map_rect.size.y:
		draw_line(Vector2(0, y), Vector2(map_rect.size.x, y), grid_color, 1.0)
		y += cell


## 按 G 切换网格显示
func toggle_grid() -> void:
	show_grid = not show_grid
	queue_redraw()
