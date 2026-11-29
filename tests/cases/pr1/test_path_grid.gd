extends "res://tests/support/test_case.gd"
## PR1 验收（寻路）：网格尺寸与边框、坐标换算、直线路径、绕墙、不连通、
## 起点 / 终点在障碍里、最近空闲格、带外扩的矩形空闲判断。

const MAP := Rect2(0, 0, 1600, 1200)


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)


func test_grid_size_and_border() -> void:
	eq(PathGrid.cols, 50, "1600 / 32 = 50 列")
	eq(PathGrid.rows, 38, "1200 / 32 向上取整 = 38 行")
	ok(PathGrid.is_solid(Vector2i(0, 0)), "左上角边框格是障碍")
	ok(PathGrid.is_solid(Vector2i(49, 37)), "右下角边框格是障碍")
	ok(not PathGrid.is_solid(Vector2i(25, 19)), "地图中间是通的")


func test_coordinate_conversion() -> void:
	eq(PathGrid.to_cell(Vector2(16.5, 80.2)), Vector2i(0, 2), "世界坐标转格子（向下取整）")
	eq(PathGrid.cell_center(Vector2i(3, 4)), Vector2(112, 144), "格子中心 = 格子号 x 32 + 16")
	eq(PathGrid.cells_to_rect(Rect2i(2, 3, 4, 2)), Rect2(64, 96, 128, 64), "格子矩形转世界矩形")


func test_straight_path() -> void:
	var target := Vector2(700, 100)
	var path := PathGrid.find_path(Vector2(100, 100), target)
	ok(not path.is_empty(), "开阔地有路")
	eq(path[path.size() - 1], target, "终点是目标点本身")
	ok(path.size() <= 2, "直线路径经过拉绳只剩 1~2 个点，实际 %d" % path.size())
	for p in path:
		ok(not PathGrid.is_solid_at(p), "路径点不落在障碍里")


func test_path_goes_around_wall() -> void:
	# x = 25 这一列从顶边一直到 y = 32 都是墙，只能从下面的缺口（y = 33 起）绕
	PathGrid.set_rect_solid(Rect2i(25, 0, 1, 33), true)
	var from := Vector2(400, 300)
	var to := Vector2(900, 300)
	var path := PathGrid.find_path(from, to)
	ok(not path.is_empty(), "有路")
	eq(path[path.size() - 1], to, "终点正确")
	var lowest := 0.0
	var previous := from
	for p in path:
		ok(not PathGrid.is_solid_at(p), "路径点不落在障碍里")
		lowest = maxf(lowest, p.y)
		# 相邻路径点之间每 8 像素采样一次，确认没有穿墙
		var steps := int(previous.distance_to(p) / 8.0) + 1
		for i in range(steps + 1):
			ok(not PathGrid.is_solid_at(previous.lerp(p, float(i) / float(steps))), "路径线段没有穿墙")
		previous = p
	ok(lowest >= 33.0 * 32.0, "从墙下方缺口绕过去，最低点 y = %.0f" % lowest)
	ok(path.size() <= 5, "拉绳后路径点不多，实际 %d" % path.size())


func test_unreachable_is_empty() -> void:
	# 把 (10, 10) 四周围死
	PathGrid.set_rect_solid(Rect2i(9, 9, 3, 3), true)
	PathGrid.set_solid(Vector2i(10, 10), false)
	var path := PathGrid.find_path(Vector2(800, 800), PathGrid.cell_center(Vector2i(10, 10)))
	ok(path.is_empty(), "被围死的点返回空路径")
	ok(not PathGrid.has_path(Vector2(800, 800), PathGrid.cell_center(Vector2i(10, 10))), "has_path 返回 false")


func test_start_in_solid_snaps_out() -> void:
	PathGrid.set_rect_solid(Rect2i(20, 20, 3, 3), true)
	var start := PathGrid.cell_center(Vector2i(21, 21))
	var path := PathGrid.find_path(start, Vector2(600, 600))
	ok(not path.is_empty(), "起点在障碍里也能找到路（先挪到最近空闲格）")
	if not path.is_empty():
		ok(not PathGrid.is_solid_at(path[0]), "第一个路径点在障碍外")


func test_end_in_solid_snaps_out() -> void:
	PathGrid.set_rect_solid(Rect2i(20, 20, 3, 3), true)
	var path := PathGrid.find_path(Vector2(600, 600), PathGrid.cell_center(Vector2i(21, 21)))
	ok(not path.is_empty(), "终点在障碍里时挪到旁边")
	ok(not path.is_empty() and not PathGrid.is_solid_at(path[path.size() - 1]), "最终点在空闲格里")


func test_nearest_free_cell() -> void:
	PathGrid.set_rect_solid(Rect2i(10, 10, 3, 3), true)
	var c := PathGrid.nearest_free_cell(Vector2i(11, 11))
	ok(not PathGrid.is_solid(c), "找到的是空闲格")
	eq(maxi(absi(c.x - 11), absi(c.y - 11)), 2, "离中心最近的空闲格紧贴方块外一圈")
	eq(PathGrid.nearest_free_cell(Vector2i(30, 30)), Vector2i(30, 30), "本来就是空闲格时原样返回")


func test_is_rect_free_with_margin() -> void:
	PathGrid.set_rect_solid(Rect2i(10, 10, 2, 2), true)
	ok(not PathGrid.is_rect_free(Rect2i(9, 9, 2, 2)), "和障碍重叠时不空闲")
	ok(PathGrid.is_rect_free(Rect2i(8, 8, 2, 2)), "不重叠时空闲")
	ok(not PathGrid.is_rect_free(Rect2i(8, 8, 2, 2), 1), "外扩 1 格后碰到障碍")
	ok(PathGrid.is_rect_free(Rect2i(6, 6, 2, 2), 1), "离得远，外扩 1 格仍然空闲")
