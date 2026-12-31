extends "res://tests/support/test_case.gd"
## PR2 验收（势力 AI）：开发地图能摆出来、AI 三分钟内把经济跑起来、人口不够时造房子但不重复下单、
## 选址避开障碍。
## 完整的 12 分钟双 AI 模拟不放在这里，用场景跑（约 30 秒）：
##   godot --headless --fixed-fps 60 --path . res://scenes/dev/sim_ai_vs_ai.tscn -- --minutes=12

const LevelBuilder := preload("res://scripts/systems/level_builder.gd")
const FactionAIScript := preload("res://scripts/ai/faction_ai.gd")

const FACTION_KEYS := {
	"human": {"barracks": "hu_barracks", "house": "hu_farm", "smith": "hu_blacksmith"},
	"orc": {"barracks": "or_barracks", "house": "or_orc_burrow", "smith": "or_war_mill"},
}


func setup() -> void:
	World.reset()
	World.rng.seed = 3


func _count_kind(player: PlayerState, kind: String) -> int:
	var n := 0
	for u in World.alive_units_of(player):
		if u.stats.kind == kind:
			n += 1
	return n


func test_build_dev_level() -> void:
	var bases := LevelBuilder.build_dev_level()
	await frames(2)
	eq(World.players.size(), 3, "两个势力 + 野怪阵营（PR6 起）")
	eq(PathGrid.cols, 160, "地图 160 列（V4-03 起长宽各翻倍）")
	eq(PathGrid.rows, 120, "地图 120 行")
	for side in ["ally", "enemy"]:
		var player: PlayerState = bases[side]["player"]
		var hall = bases[side]["hall"]
		eq(_count_kind(player, "worker"), 5, "%s 开局 5 个农民" % side)
		ok(hall.is_constructed, "%s 的主基地是建好的" % side)
		ok(hall.stats.is_main_hall, "%s 的主基地带主基地标记" % side)
		eq(player.gold, 500, "%s 开局 500 金" % side)
		eq(player.lumber, 150, "%s 开局 150 木" % side)
		# V3-11 起敌方多 9 名波次驻军（23 人口）和 5 个苦工一起占 28
		eq(player.food_used, 5 if side == "ally" else 82, "%s 开局人口（友方 5，敌方驻军 77 + 苦工 5）" % side)
		ok(bases[side]["ai"] is FactionAIScript, "%s 有势力 AI" % side)
		ok(World.find_resource("gold", hall.center(), 600.0) != null, "%s 主基地附近有金矿" % side)
		ok(World.find_resource("lumber", hall.center(), 600.0) != null, "%s 主基地附近有树" % side)
	eq(bases["ally"]["player"].team, World.TEAM_ALLY, "友方是 ally 阵营")
	eq(bases["enemy"]["player"].team, World.TEAM_ENEMY, "敌方是 enemy 阵营")
	ok(World.is_hostile(bases["ally"]["player"], bases["enemy"]["player"]), "两个势力互为敌人")


func test_ai_runs_economy_for_three_minutes() -> void:
	var bases := LevelBuilder.build_dev_level()
	await frames(2)
	var start_cap := {}
	for side in ["ally", "enemy"]:
		start_cap[side] = bases[side]["player"].food_cap
	await seconds(180.0)
	for side in ["ally", "enemy"]:
		var player: PlayerState = bases[side]["player"]
		var keys: Dictionary = FACTION_KEYS[player.faction]
		var who := "友方" if side == "ally" else "敌方"
		# V4-02 起：标准关（开发地图就是它）友军养 8 个（5 采金 3 砍树），敌方用默认的 9 个，木头够了就不补
		eq(_count_kind(player, "worker"), 8 if side == "ally" else 9, "%s 三分钟养满 %d 个农民" % [who, 8 if side == "ally" else 9])
		ok(World.has_building(player, keys["barracks"]), "%s 建好了兵营" % who)
		ok(World.count_buildings(player, keys["smith"], true) >= 1, "%s 造了铁匠铺 / 战争磨坊" % who)
		ok(player.food_cap > int(start_cap[side]), "%s 造了人口建筑（%d -> %d）" % [who, start_cap[side], player.food_cap])
		ok(_count_kind(player, "unit") >= 2, "%s 开始出兵，实际 %d 个" % [who, _count_kind(player, "unit")])
		ok(player.food_used <= player.food_cap, "%s 人口没有超上限" % who)
		var idle := 0
		for u in World.alive_units_of(player):
			if u.stats.kind == "worker" and not u.is_busy():
				idle += 1
		eq(idle, 0, "%s 没有闲着的农民" % who)


func test_house_is_not_ordered_twice() -> void:
	# 修复前的 bug：上一个农场还没建完，AI 认为人口还是不够，又下一个单
	var bases := LevelBuilder.build_dev_level()
	await frames(2)
	var player: PlayerState = bases["ally"]["player"]
	await seconds(45.0)
	var farms_started := World.count_buildings(player, "hu_farm", true)
	ok(farms_started >= 1, "人口快满时开始造农场")
	ok(farms_started <= 1, "第一个农场建完之前不会再下一个单，实际 %d 个" % farms_started)
	await seconds(60.0)
	ok(World.has_building(player, "hu_farm"), "农场建好")
	ok(player.food_cap >= 12 + 6, "建好后人口上限提高")


func test_site_finder_avoids_obstacles() -> void:
	var bases := LevelBuilder.build_dev_level()
	await frames(2)
	var ai = bases["ally"]["ai"]
	var hall = bases["ally"]["hall"]
	for size in [Vector2i(2, 2), Vector2i(3, 3), Vector2i(4, 4)]:
		var site: Rect2i = ai._find_site(size)
		ok(site != Rect2i(), "找得到 %dx%d 的地" % [size.x, size.y])
		if site == Rect2i():
			continue
		ok(PathGrid.is_rect_free(site, 2), "%dx%d：选的地外扩两格都是空的" % [size.x, size.y])
		var c := PathGrid.cells_to_rect(site).get_center()
		ok(c.distance_to(hall.center()) <= 520.0, "%dx%d：离主基地 520 像素内" % [size.x, size.y])
		ok(not hall.rect().intersects(PathGrid.cells_to_rect(site)), "%dx%d：不压着主基地" % [size.x, size.y])
		var to_hall: Vector2 = hall.center() - c
		var entry: Vector2 = c + to_hall.normalized() * (maxf(size.x, size.y) * 16.0 + 24.0)
		var from: Vector2 = hall.approach_point(c, 24.0)
		ok(PathGrid.has_path(from, entry), "%dx%d：从主基地走得过去" % [size.x, size.y])


## 找不到工地时不每次思考都报（V4-04：要塞把大厅周围塞满，人口一到上限造房规则每 2 秒触发一次）：
## 同一种建筑 30 秒以内只报一次，隔了 30 秒再报；别的建筑各算各的
func test_no_site_is_reported_at_most_once_in_a_while() -> void:
	var bases := LevelBuilder.build_dev_level()
	await frames(2)
	var ai = bases["ally"]["ai"]
	ai.set_physics_process(false)
	var reports: Array[String] = []
	listen(ai.report, func(message: String) -> void: reports.append(message))
	# 把大厅周围填满：520 像素以内每一格上都盖一个 2×2 的方块，电脑就找不出一块 2×2 的空地了
	var center: Vector2 = ai.hall.center()
	for x in range(0, 160):
		for y in range(0, 120):
			if PathGrid.cells_to_rect(Rect2i(Vector2i(x, y), Vector2i(1, 1))).get_center().distance_to(center) > 540.0:
				continue
			var cell := Vector2i(x, y)
			if not PathGrid.is_solid(cell):
				PathGrid.set_solid(cell, true)
	eq(ai._find_site(Vector2i(2, 2)), Rect2i(), "大厅周围找不出一块 2×2 的工地")
	GameClock.now = 100.0
	ok(not ai._start_building("hu_farm"), "造不出农场")
	ok(not ai._start_building("hu_farm"), "再试一次还是造不出")
	eq(reports.size(), 1, "30 秒以内连着两次找不到，只报一次：%s" % str(reports))
	ok(reports.size() == 1 and reports[0].contains("找不到地方建 农场"), "报的是这一种建筑")
	GameClock.now = 120.0
	ok(not ai._start_building("hu_farm"), "20 秒以后还是造不出")
	eq(reports.size(), 1, "还没到 30 秒，不再报")
	ok(not ai._start_building("hu_blacksmith"), "铁匠铺也造不出")
	eq(reports.size(), 2, "别的建筑各算各的：%s" % str(reports))
	GameClock.now = 131.0
	ok(not ai._start_building("hu_farm"), "过了 30 秒还是造不出")
	eq(reports.size(), 3, "隔了 30 秒再报一次")
