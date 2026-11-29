extends "res://tests/support/test_case.gd"


func setup() -> void:
	World.reset()
	World.rng.seed = 1010
	GameClock.reset()
	Audio.set_muted(false)
	PathGrid.setup(Rect2(0, 0, 640, 480))


func teardown() -> void:
	super.teardown()
	Audio.set_muted(false)
	GameClock.reset()
	World.reset()


func test_partial_path_stops_on_reachable_side_of_wall() -> void:
	PathGrid.set_rect_solid(Rect2i(9, 0, 1, 15), true)
	var start := PathGrid.cell_center(Vector2i(3, 7))
	var goal := PathGrid.cell_center(Vector2i(14, 7)) + Vector2(4, 8)
	ok(not PathGrid.has_path(start, goal), "工人和 AI 仍能用完整路径判断目标不可达")
	var route := PathGrid.find_path(start, goal, true)
	ok(not route.is_empty(), "移动指令可走到墙前")
	if not route.is_empty():
		eq(PathGrid.to_cell(route[-1]), Vector2i(8, 7), "部分路径停在离目标最近的可达格")
	ok(PathGrid.find_path(start, Vector2(-10000.0, -10000.0), true).is_empty(), "完全在地图外的目标不会触发引擎报错")


func test_clock_reset_does_not_suppress_sounds_in_the_next_match() -> void:
	GameClock.now = 120.0
	ok(Audio.play("hit"), "上一局的受击音可播放")
	ok(not Audio.play("hit"), "当前时钟内仍有原来的节流")
	GameClock.reset()
	ok(not Audio.is_playing_any(), "清除上一局仍在响的音效")
	ok(Audio.play("hit"), "新局也立刻可以播放受击音")
	Audio.set_muted(true)
	GameClock.reset()
	ok(Audio.muted and not Audio.play("hit"), "重开不会覆盖玩家的静音设置")
