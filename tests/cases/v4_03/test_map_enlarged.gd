extends "res://tests/support/test_case.gd"
## V4-03 验收（地图放大一倍、营地翻倍均匀铺开）。规格：docs/plans/v4/03_地图放大.md。
## 前八条用 LevelBuilder 搭真实关卡来查，不开主场景：尺寸和镜像、营地数和原来的 ID、按远近分档、
## 都在左半边且彼此不挤、从出生点走得到、营地圈里没有障碍也不压敌军路线、中路前哨和两条路线、
## 主堡撤退点按占地算；再查地面贴图的烘焙、镜头不出新地图、旧存档被拒时给一句原因。
## 存档目录和功勋存档都指到测试目录，不碰玩家的真存档。

const LevelBuilder := preload("res://scripts/systems/level_builder.gd")
const EnemyWaveController := preload("res://scripts/ai/enemy_wave_controller.gd")
const LevelSaveScript := preload("res://scripts/systems/level_save.gd")
const FieldGroundMask := preload("res://scripts/systems/field_ground_mask.gd")
const ResourceScript := preload("res://scripts/buildings/resource_node.gd")

const MAP_SIZE := Vector2(5120, 3840)
const CAMP_COUNTS := {"tutorial": 6, "standard": 16, "boss": 16}
const TIER_ORDER := {"light": 0, "medium": 1, "heavy": 2}
const NORMAL_TIERS := {"tutorial": [2, 2, 1], "standard": [4, 5, 3], "boss": [2, 5, 5]}   # 普通营地 轻 / 中 / 重 各几个
## V4-03 以前就有的 19 个营地 ID（存档、用例按 ID 找营地），放大以后一个都不能少
const OLD_IDS := [
	"tutorial_scouts", "tutorial_shop", "tutorial_ogres",
	"std_near", "std_west", "std_north", "std_corner", "std_shop", "std_merc", "std_lab", "std_mine",
	"boss_near", "boss_west", "boss_north", "boss_corner", "boss_shop", "boss_merc", "boss_lab", "boss_mine",
]
const SPECIAL_TYPES := ["hero_shop", "mercenary", "lab", "mine"]
const CAMP_GAP := 400.0      # 任意两个营地中心至少离这么远
const ROAD_GAP := 48.0       # 营地圈离敌军路线（圈边到路线）至少这么宽
const COLUMN_X := [800.0, 1500.0, 2000.0]   # 左半边的四列：西边两列窄一点，东边两列宽一点
const ID_PREFIX := {"tutorial": "tutorial", "standard": "std", "boss": "boss"}   # 营地 ID 的前缀
const RETREAT_MARGIN := 96.0
const TEST_DIR := "user://test_v4_03_save/"
const PLAY_LEVEL := "tutorial"      # 走壳用的关卡：教学关永远解锁
const BAD_LEVEL := "v4_03_blocked_retreat"

var game_inst = null
var shell = null
var _save_path: String = ""
var _old_dir: String = ""


func setup() -> void:
	World.reset()
	World.rng.seed = 403
	_old_dir = LevelSaveScript.dir
	LevelSaveScript.dir = TEST_DIR
	DirAccess.make_dir_recursive_absolute(TEST_DIR)
	LevelSaveScript.erase(PLAY_LEVEL)


func teardown() -> void:
	super.teardown()
	tree.paused = false
	_close_all()
	LevelSaveScript.erase(PLAY_LEVEL)
	LevelSaveScript.dir = _old_dir
	DataRegistry.levels.erase(BAD_LEVEL)
	if _save_path != "":
		SaveData.file_path = _save_path
		SaveData.load_data()


func _close_all() -> void:
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
	game_inst = null
	if shell != null and is_instance_valid(shell):
		shell.free()
	shell = null
	World.reset()


## 搭一关（种子定死）。搭不起来记一条失败，返回值里带着 error
func _build(level_key: String) -> Dictionary:
	World.reset()
	World.rng.seed = 20261128
	var bases: Dictionary = LevelBuilder.build_level(level_key, 20261128)
	ok(not bases.has("error"), "%s 搭起来了：%s" % [level_key, str(bases.get("error", ""))])
	return bases


func _open_game(level_key: String) -> Node:
	_close_all()
	tree.paused = false
	World.rng.seed = 46
	# 无头模式下窗口默认不是 1280 x 720，界面按错的尺寸排版
	tree.root.size = Vector2i(1280, 720)
	if _save_path == "":
		_save_path = SaveData.file_path
		SaveData.file_path = "user://test_v4_03_meta.json"
		SaveData.reset()
	var game: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game.level_key = level_key
	game.round_seed_override = 46
	tree.root.add_child(game)
	game_inst = game
	await frames(3)
	return game


func _open_shell() -> void:
	_close_all()
	tree.paused = false
	World.rng.seed = 81
	tree.root.size = Vector2i(1280, 720)
	if _save_path == "":
		_save_path = SaveData.file_path
		SaveData.file_path = "user://test_v4_03_meta.json"
		SaveData.reset()
	shell = (load("res://scenes/shell.tscn") as PackedScene).instantiate()
	tree.root.add_child(shell)
	await frames(3)


func _segment_distance(point: Vector2, a: Vector2, b: Vector2) -> float:
	var axis := b - a
	var length_squared := maxf(axis.length_squared(), 0.0001)
	var t := clampf((point - a).dot(axis) / length_squared, 0.0, 1.0)
	return point.distance_to(a + axis * t)


## 敌军路线的每一段，两两一组：入口到首路点、路点到路点、末路点到友军大厅门口
func _road_segments(bases: Dictionary) -> Array[Vector2]:
	var road: Array[Vector2] = []
	var hall: Node2D = bases["ally"]["hall"]
	for route: Dictionary in (bases["level"] as Dictionary)["enemy_layout"]["routes"]:
		var points: Array[Vector2] = []
		for raw in route["waypoints"]:
			points.append(Vector2(float(raw[0]), float(raw[1])))
		var goal: Vector2 = hall.approach_point(points.back(), 22.0)
		for raw in route["entry"]:
			road.append(Vector2(float(raw[0]), float(raw[1])))
			road.append(points[0])
		for i in points.size():
			road.append(points[i])
			road.append(points[i + 1] if i + 1 < points.size() else goal)
	return road


# ---------------------------------------------------------------------------
# 尺寸和镜像
# ---------------------------------------------------------------------------

func test_maps_are_doubled() -> void:
	for map_key in ["field", "pass"]:
		var map: Dictionary = DataRegistry.get_map(map_key)
		eq(map["cells"], [160.0, 120.0], "%s 的尺寸是 160×120 格（原来是 80×60）" % map_key)
		eq(Vector2(float(map["ally_rally"][0]), float(map["ally_rally"][1])), Vector2(900, 2046), "%s 的友军集结点" % map_key)
	for level_key in LevelBuilder.level_keys():
		var bases: Dictionary = _build(level_key)
		if not bases.has("error"):
			eq(World.map_rect, Rect2(Vector2.ZERO, MAP_SIZE), "%s：地图 5120×3840" % level_key)
			eq(PathGrid.cols, 160, "%s：寻路 160 列" % level_key)
			eq(PathGrid.rows, 120, "%s：寻路 120 行" % level_key)
			eq(bases["hero_spawn"], Vector2(560, 2226), "%s：英雄出生点" % level_key)
			var ally_hall: Node2D = bases["ally"]["hall"]
			var enemy_hall: Node2D = bases["enemy"]["hall"]
			eq(ally_hall.cells, Rect2i(8, 72, 4, 4), "%s：友军大厅的占地（整体下移 28 格）" % level_key)
			var mines: Array[Rect2i] = []
			for node in World.resource_nodes:
				if is_instance_valid(node) and node.kind == ResourceScript.Kind.GOLD:
					mines.append(node.cells)
			ok(mines.has(Rect2i(3, 82, 3, 3)), "%s：友方的金矿在 [3,82,3,3]" % level_key)
			var hybrid := String((bases["level"] as Dictionary)["enemy_layout"]["mode"]) == "hybrid_pve"
			if hybrid:
				var a: Rect2 = ally_hall.rect()
				var b: Rect2 = enemy_hall.rect()
				near(a.position.x + b.end.x, MAP_SIZE.x, 0.001, "%s：两座主基地绕地图中心对称（横）" % level_key)
				near(a.position.y + b.end.y, MAP_SIZE.y, 0.001, "%s：两座主基地绕地图中心对称（纵）" % level_key)
				var ally_rally: Vector2 = (bases["ally"]["army"] as Node).rally_point
				eq((bases["enemy"]["army"] as Node).rally_point, MAP_SIZE - ally_rally, "%s：敌方集结点是友方的镜像" % level_key)
				eq(mines.size(), 3, "%s：三座金矿" % level_key)
				ok(mines.has(Rect2i(25, 81, 3, 3)), "%s：分矿金矿在 [25,81,3,3]" % level_key)
			else:
				eq(enemy_hall.cells, Rect2i(148, 44, 4, 4), "%s：兽族主堡的占地（V4-04 起和混合关的镜像大厅在同一个位置）" % level_key)
				eq(mines.size(), 1, "%s：只有友方一座金矿（教学关的敌军是写死的驻军）" % level_key)
		World.reset()


# ---------------------------------------------------------------------------
# 营地：数量、原来的 ID、分档、位置
# ---------------------------------------------------------------------------

func test_camp_counts_and_old_ids() -> void:
	for level_key in LevelBuilder.level_keys():
		var bases: Dictionary = _build(level_key)
		if not bases.has("error"):
			var wanted := int(CAMP_COUNTS[level_key])
			eq(((bases["level"] as Dictionary)["camps"] as Array).size(), wanted, "%s：数据里的营地数" % level_key)
			eq(World.camps.size(), wanted, "%s：摆出来的营地数" % level_key)
			var by_id := {}
			var types := {}
			for camp in World.camps:
				by_id[String(camp.camp_instance_id)] = camp
				var camp_type := String((camp.data as Dictionary).get("type", ""))
				types[camp_type] = int(types.get(camp_type, 0)) + 1
			eq(by_id.size(), wanted, "%s：实例 ID 没有重复" % level_key)
			for id in OLD_IDS:
				if String(id).split("_")[0] != String(ID_PREFIX[level_key]):
					continue
				var camp = by_id.get(id)
				ok(camp != null and is_instance_valid(camp), "%s：原来的营地 %s 还在" % [level_key, id])
			for camp_type in SPECIAL_TYPES:
				var count := 0 if (level_key == "tutorial" and camp_type != "hero_shop") else 1
				eq(int(types.get(camp_type, 0)), count, "%s：%s 营地的数量" % [level_key, camp_type])
		World.reset()


## 普通营地按离友军大厅的远近分档：由近到远越来越重，不能反过来
func test_normal_camps_tier_by_distance() -> void:
	for level_key in LevelBuilder.level_keys():
		var bases: Dictionary = _build(level_key)
		if not bases.has("error"):
			var hall_center: Vector2 = (bases["ally"]["hall"] as Node2D).center()
			var rows: Array = []    # [离大厅的距离, ID, 档位]
			for camp in World.camps:
				var data: Dictionary = camp.data
				if String(data.get("type", "")) != "normal":
					continue
				rows.append([hall_center.distance_to(camp.global_position), String(camp.camp_instance_id), String(data.get("tier", ""))])
			rows.sort_custom(func(p, q) -> bool: return p[0] < q[0])
			var counts := [0, 0, 0]
			var previous := -1
			for row in rows:
				var order := int(TIER_ORDER.get(row[2], -1))
				ok(order >= 0, "%s 营地 %s：档位是轻、中、重之一（现在是 %s）" % [level_key, row[1], row[2]])
				if order < 0:
					continue
				counts[order] += 1
				ok(order >= previous, "%s：由近到远，营地 %s（%s）不该比排在它前面的营地轻" % [level_key, row[1], row[2]])
				previous = maxi(previous, order)
			eq(counts, NORMAL_TIERS[level_key], "%s：普通营地 轻/中/重 各几个" % level_key)
		World.reset()


## 营地都在左半边（敌人铺在玩家这一侧，右半边是兽族的）、圈不出地图、彼此不挤；标准关和 Boss 关四列都有营地
func test_camps_stay_on_the_left_half_and_spread_out() -> void:
	for level_key in LevelBuilder.level_keys():
		var bases: Dictionary = _build(level_key)
		if not bases.has("error"):
			var columns := [0, 0, 0, 0]
			for camp in World.camps:
				var radius: float = camp.arena_radius
				var pos: Vector2 = camp.global_position
				ok(pos.x + radius <= MAP_SIZE.x * 0.5, "%s：营地 %s 的圈伸到右半边去了" % [level_key, camp.camp_instance_id])
				ok(pos.x - radius >= 0.0 and pos.y - radius >= 0.0 and pos.y + radius <= MAP_SIZE.y,
					"%s：营地 %s 的圈在地图里" % [level_key, camp.camp_instance_id])
				var column := 0
				for edge in COLUMN_X:
					if pos.x > float(edge):
						column += 1
				columns[column] += 1
			for i in World.camps.size():
				for j in range(i + 1, World.camps.size()):
					var distance: float = World.camps[i].global_position.distance_to(World.camps[j].global_position)
					ok(distance >= CAMP_GAP, "%s：%s 和 %s 的中心只隔 %.0f 像素（至少 %.0f）" % [
						level_key, World.camps[i].camp_instance_id, World.camps[j].camp_instance_id, distance, CAMP_GAP])
			var wanted_columns := 4 if level_key != "tutorial" else 2
			for i in wanted_columns:
				ok(columns[i] >= 2, "%s：从西往东第 %d 列有 %d 个营地（至少 2 个）" % [level_key, i + 1, columns[i]])
		World.reset()


## 每个营地都走得到（从英雄出生点到入营格）；圈里没有障碍格（分矿营地压着金矿，是应该的）；圈不压敌军路线
func test_camps_are_reachable_clear_and_off_the_roads() -> void:
	for level_key in LevelBuilder.level_keys():
		var bases: Dictionary = _build(level_key)
		if not bases.has("error"):
			var spawn: Vector2 = bases["hero_spawn"]
			var road := _road_segments(bases)
			for camp in World.camps:
				var id := String(camp.camp_instance_id)
				var pos: Vector2 = camp.global_position
				var radius: float = camp.arena_radius
				if String((camp.data as Dictionary).get("type", "")) != "mine":
					var span := int(radius / PathGrid.CELL) + 1
					var base_cell: Vector2i = PathGrid.to_cell(pos)
					for x in range(base_cell.x - span, base_cell.x + span + 1):
						for y in range(base_cell.y - span, base_cell.y + span + 1):
							if not PathGrid.is_solid(Vector2i(x, y)):
								continue
							var cell: Rect2 = PathGrid.cells_to_rect(Rect2i(x, y, 1, 1))
							var nearest: Vector2 = pos.clamp(cell.position, cell.end)
							ok(nearest.distance_to(pos) >= radius - 16.0, "%s 营地 %s：圈里有障碍格 (%d, %d)" % [level_key, id, x, y])
				var direction: Vector2 = pos.direction_to(spawn)
				if direction.is_zero_approx():
					direction = Vector2.LEFT
				var door: Vector2 = PathGrid.cell_center(PathGrid.to_cell(pos + direction * maxf(radius - 16.0, 0.0)))
				var path: PackedVector2Array = PathGrid.find_path(spawn, door, false)
				ok(not path.is_empty() and PathGrid.to_cell(path[path.size() - 1]) == PathGrid.to_cell(door),
					"%s 营地 %s：从英雄出生点走不到入营格" % [level_key, id])
				for i in range(0, road.size(), 2):
					var gap: float = _segment_distance(pos, road[i], road[i + 1]) - radius
					ok(gap >= ROAD_GAP, "%s 营地 %s：圈边离敌军路线只有 %.0f 像素（至少 %.0f）" % [level_key, id, gap, ROAD_GAP])
		World.reset()


# ---------------------------------------------------------------------------
# 前哨、路线、撤退点
# ---------------------------------------------------------------------------

## 中路前哨压着地图中心；路线的入口和路点都在地图里、没有被挡；从主堡出发的路线比从前哨出发的长一倍以上
func test_mid_post_and_roads() -> void:
	for level_key in LevelBuilder.level_keys():
		var bases: Dictionary = _build(level_key)
		if not bases.has("error"):
			var structures: Dictionary = bases["enemy"]["structures"]
			ok(structures.has("mid_post"), "%s：有中路前哨" % level_key)
			if structures.has("mid_post"):
				eq((structures["mid_post"] as Node2D).cells, Rect2i(79, 59, 3, 3), "%s：中路前哨压着地图中心" % level_key)
			var hall: Node2D = bases["ally"]["hall"]
			var lengths := {}
			for route: Dictionary in (bases["level"] as Dictionary)["enemy_layout"]["routes"]:
				var route_id := String(route["id"])
				var points: Array[Vector2] = []
				for raw in route["waypoints"]:
					var point := Vector2(float(raw[0]), float(raw[1]))
					points.append(point)
					ok(World.map_rect.has_point(point) and not PathGrid.is_solid_at(point),
						"%s 路线 %s：路点 (%.0f, %.0f) 在地图里、没有被挡" % [level_key, route_id, point.x, point.y])
				var length := INF
				for raw in route["entry"]:
					var entry := Vector2(float(raw[0]), float(raw[1]))
					ok(World.map_rect.has_point(entry) and not PathGrid.is_solid_at(entry),
						"%s 路线 %s：入口 (%.0f, %.0f) 在地图里、没有被挡" % [level_key, route_id, entry.x, entry.y])
					length = minf(length, entry.distance_to(points[0]))
				for i in range(1, points.size()):
					length += points[i - 1].distance_to(points[i])
				length += points.back().distance_to(hall.approach_point(points.back(), 22.0))
				lengths[String(route["source_id"])] = length
			ok(lengths.has("mid_post") and lengths.has("orc_main"), "%s：一条路线从前哨出发、一条从主堡出发（%s）" % [level_key, str(lengths.keys())])
			if lengths.has("mid_post") and lengths.has("orc_main"):
				var from_post: float = lengths["mid_post"]
				var from_main: float = lengths["orc_main"]
				ok(from_post >= 2000.0 and from_post <= 2600.0, "%s：从前哨出发的路线长约 %.0f 像素（2000 到 2600）" % [level_key, from_post])
				ok(from_main >= 4500.0, "%s：从主堡出发的路线长约 %.0f 像素（至少 4500）" % [level_key, from_main])
				ok(from_main >= from_post * 2.0, "%s：拆掉前哨以后敌人要多走一倍以上（主堡 %.0f，前哨 %.0f）" % [level_key, from_main, from_post])
		World.reset()


## 主堡的撤退点不再写死坐标：从主堡中心朝离地图中心最近的那条边走出占地，再多走 96 像素；
## 三关的波次导演用的都是这个点；把这一点堵上，关卡搭不起来
func test_retreat_point_follows_the_main_hall() -> void:
	var blocked_rect := Rect2i()
	for level_key in LevelBuilder.level_keys():
		var bases: Dictionary = _build(level_key)
		if not bases.has("error"):
			var main_id := String((bases["level"] as Dictionary)["enemy_layout"]["main_id"])
			var footprint: Rect2 = ((bases["enemy"]["structures"] as Dictionary)[main_id] as Node2D).rect()
			var center := footprint.get_center()
			var nearest: Vector2 = (MAP_SIZE * 0.5).clamp(footprint.position, footprint.end)
			var expected: Vector2 = nearest + center.direction_to(nearest) * RETREAT_MARGIN
			var actual: Vector2 = (bases["enemy"]["wave_controller"] as Node).main_retreat_point()
			near(actual.x, expected.x, 0.01, "%s：撤退点的 x 按主堡的占地算" % level_key)
			near(actual.y, expected.y, 0.01, "%s：撤退点的 y 按主堡的占地算" % level_key)
			eq(EnemyWaveController.retreat_point(footprint), expected, "%s：retreat_point() 给的是同一个点" % level_key)
			ok(not PathGrid.is_solid_at(actual), "%s：撤退点 (%.0f, %.0f) 没有被挡" % [level_key, actual.x, actual.y])
			ok(actual.distance_to(MAP_SIZE * 0.5) < center.distance_to(MAP_SIZE * 0.5), "%s：撤退点在主堡朝着战场的那一侧" % level_key)
			if level_key == "standard":
				var cell: Vector2i = PathGrid.to_cell(actual)
				# 一个 2×2 的地堡把这一点盖住（撤退点在格子 (145, 50) 的上沿附近，地堡往上挪一格整个盖住）
				blocked_rect = Rect2i(cell.x, cell.y - 1, 2, 2)
				ok(PathGrid.cells_to_rect(blocked_rect).has_point(actual), "测试用的地堡 %s 盖住了撤退点 (%.0f, %.0f)" % [blocked_rect, actual.x, actual.y])
		World.reset()
	# 标准关加一座地堡压住撤退点：搭建要报“主堡撤退点被挡”
	if blocked_rect != Rect2i():
		var level: Dictionary = (DataRegistry.get_level("standard") as Dictionary).duplicate(true)
		var structures: Array = (level["enemy_layout"] as Dictionary)["structures"]
		structures.append({"id": "v4_03_blocker", "key": "or_orc_burrow", "rect": [blocked_rect.position.x, blocked_rect.position.y, 2, 2]})
		DataRegistry.levels[BAD_LEVEL] = level
		var bad: Dictionary = LevelBuilder.build_level(BAD_LEVEL)
		ok(bad.has("error") and String(bad["error"]).contains("主堡撤退点被挡"),
			"撤退点被挡时搭建报错：%s" % str(bad.get("error", "")))
		eq(World.camps.size(), 0, "报错时没有营地")
		DataRegistry.levels.erase(BAD_LEVEL)
		World.reset()


# ---------------------------------------------------------------------------
# 旧存档
# ---------------------------------------------------------------------------

## 上一版的存档读不了：原因写明两边的版本，选关画面不给「继续」、照常从头开始新地图。
## V4-03 把版本从 1 改成 2（换地图）；V4-04 又改成 3（换敌方布局）；V4-06 改成 4（物品栏里
## 多了药水的数量）；V4-08 改成 5（雇佣兵随机库存），所以这里写的是版本 2 的档
func test_old_saves_are_rejected_with_a_reason() -> void:
	eq(int(DataRegistry.const_value("save.version", 1)), 5, "存档版本是 5（V4-08 雇佣兵随机库存）")
	var file := FileAccess.open(TEST_DIR.path_join("war3_like_level_%s.json" % PLAY_LEVEL), FileAccess.WRITE)
	file.store_string(JSON.stringify({"version": 2, "level_key": PLAY_LEVEL, "state": {"time": 300.0}}))
	file.close()
	var reason := "存档版本不符（档 2，游戏 5）"
	var data: Dictionary = LevelSaveScript.read(PLAY_LEVEL)
	eq(bool(data["ok"]), false, "版本 2 的存档读不了")
	eq(String(data["reason"]), reason, "原因写了两边的版本")
	var summary: Dictionary = LevelSaveScript.summary(PLAY_LEVEL)
	eq(bool(summary["exists"]), false, "summary 说不能继续")
	eq(bool(summary["present"]), true, "文件是在的")
	eq(String(summary["reason"]), reason, "summary 带着原因")
	# 版本检查没了的话，假存档的 state 只有一项，真去读它会报引擎错误；那就记一条失败、不看选关画面了
	if bool(data["ok"]):
		fail("版本 2 的存档读出来了")
		return
	await _open_shell()
	shell._go_to_level_select()
	await frames(3)
	eq(shell.select_screen.continue_buttons().size(), 0, "选关画面不给「继续」")
	var line: Label = shell.select_screen.find_child("BrokenSaveLine", true, false)
	ok(line != null and String(line.text).contains("存档读不了：%s" % reason),
		"卡片上写着原因：%s" % (String(line.text) if line != null else "（没有这一行）"))
	shell.continue_level(PLAY_LEVEL)
	await frames(5)
	ok(is_instance_valid(shell.game), "照常从头开始这一关")
	ok(absf(GameClock.now) < 1.0, "是从头开始（现在 %.1f 秒）" % GameClock.now)
	eq(World.map_rect.size, MAP_SIZE, "开的是新地图")
	eq(World.camps.size(), 6, "教学关 6 个营地")


# ---------------------------------------------------------------------------
# 显示：地面贴图、镜头
# ---------------------------------------------------------------------------

func _pixel(mask: Image, world: Vector2) -> Color:
	return mask.get_pixel(int(world.x / FieldGroundMask.MASK_STEP), int(world.y / FieldGroundMask.MASK_STEP))


## 地面贴图按新尺寸烘焙：每个营地的位置画了踩秃的草、镜像的位置不再画；主路每一段都是夯土；
## 敌方基地的院子照画；四个象限都有浅草圆斑
func test_ground_mask_covers_the_whole_map() -> void:
	for level_key in LevelBuilder.level_keys():
		var level: Dictionary = DataRegistry.get_level(level_key)
		var map: Dictionary = DataRegistry.get_map(String(level["map"]))
		var mask: Image = FieldGroundMask.new().bake(MAP_SIZE, map, level)
		eq(mask.get_size(), Vector2i(640, 480), "%s：贴图每 8 像素一格，是 640×480" % level_key)
		for camp in level["camps"]:
			var pos := Vector2(float(camp["pos"][0]), float(camp["pos"][1]))
			ok(_pixel(mask, pos).g >= 0.5, "%s：营地 %s 的位置画了踩秃的草" % [level_key, camp["id"]])
			ok(_pixel(mask, MAP_SIZE - pos).g < 0.01, "%s：营地 %s 的镜像位置 (%.0f, %.0f) 不再画营地" % [
				level_key, camp["id"], MAP_SIZE.x - pos.x, MAP_SIZE.y - pos.y])
		var trail: Array = FieldGroundMask.MAIN_TRAIL
		for i in range(1, trail.size()):
			var mid: Vector2 = ((trail[i - 1] as Vector2) + (trail[i] as Vector2)) * 0.5
			ok(_pixel(mask, mid).b >= 0.5, "%s：主路第 %d 段的中点 (%.0f, %.0f) 是夯土" % [level_key, i, mid.x, mid.y])
		var hall_center := Vector2(float(map["ally_hall"][0]) + float(map["ally_hall"][2]) * 0.5,
			float(map["ally_hall"][1]) + float(map["ally_hall"][3]) * 0.5) * PathGrid.CELL
		ok(_pixel(mask, MAP_SIZE - hall_center + Vector2(-36.0, 0.0)).g >= 0.5, "%s：敌方基地的院子照画" % level_key)
		# 四个象限里浅草（红通道大于 0.9）的格数
		var light := [0, 0, 0, 0]
		for y in mask.get_height():
			for x in mask.get_width():
				if mask.get_pixel(x, y).r > 0.9:
					light[int(x >= (mask.get_width() >> 1)) + int(y >= (mask.get_height() >> 1)) * 2] += 1
		for i in 4:
			ok(light[i] >= 200, "%s：第 %d 个象限有 %d 格浅草（至少 200）" % [level_key, i + 1, light[i]])
	World.reset()


## 开局镜头在英雄那儿，贴着新地图的左缘（英雄离左边不到半个屏幕）；往地图外跳时停在地图边上
func test_camera_stays_inside_the_new_map() -> void:
	var game: Node = await _open_game("standard")
	eq(World.map_rect.size, MAP_SIZE, "开的是新地图")
	# 关卡搭不起来的时候没有英雄（数据被改坏时会这样）：记一条失败就走，别去读空对象
	var hero_node = game.get("hero")
	ok(hero_node != null and is_instance_valid(hero_node), "标准关开起来了，英雄在了")
	if hero_node == null or not is_instance_valid(hero_node):
		return
	var camera: Camera2D = game.camera
	# V3-23 起镜头按“扣掉底栏以后的战场”夹取（上下对称），战场矩形从 view_rect() 拿
	var half: Vector2 = camera.view_rect().size * 0.5 / camera.zoom.x
	# 无头模式下鼠标停在 (0, 0)，边缘滚动会把镜头往左上推；这里只查镜头出不出地图，先关掉它
	camera.enable_edge_scroll = false
	var hero: Vector2 = hero_node.global_position
	ok(hero.x < half.x, "英雄 (%.0f, %.0f) 离左边不到半个屏幕（%.0f）" % [hero.x, hero.y, half.x])
	camera.jump_to(hero)
	near(camera.position.x, half.x, 0.01, "镜头贴着地图左缘")
	near(camera.position.y, hero.y, 0.01, "镜头和英雄一样高")
	camera.jump_to(MAP_SIZE + Vector2(500.0, 500.0))
	near(camera.position.x, MAP_SIZE.x - half.x, 0.01, "跳到地图外时镜头停在右缘")
	near(camera.position.y, MAP_SIZE.y - half.y, 0.01, "跳到地图外时镜头停在下缘（战场是扣掉底栏以后的，上下对称）")
	camera.jump_to(Vector2(-500.0, -500.0))
	near(camera.position.x, half.x, 0.01, "跳到左上角外面时镜头停在左缘")
	near(camera.position.y, half.y, 0.01, "跳到左上角外面时镜头停在上缘")
