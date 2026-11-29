extends "res://tests/support/test_case.gd"
## PR2 验收（建筑）：建成登记与人口、接近点、生产队列规则、按时出兵、取消退款、
## 主基地训练出的是工人、研究升级、主基地升二本。

const WorkerScript := preload("res://scripts/units/worker.gd")

const MAP := Rect2(0, 0, 1600, 1600)

var player: PlayerState
var hall
var trained: Array = []          # 每次出兵记录 [建筑, 单位]


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 13
	player = World.add_player(World.TEAM_ALLY, "human", 500, 150)
	hall = World.spawn_building("hu_town_hall", player, Rect2i(8, 8, 4, 4), 1.0)
	trained = []
	World.unit_trained.connect(func(b, u) -> void: trained.append([b, u]))


## 直接把一栋建筑建好，省得测试里等
func _finish(building) -> void:
	building.add_build_progress(10000.0)


func test_completed_building_registers() -> void:
	await frames(1)
	eq(player.food_cap, 12, "城镇大厅提供 12 人口")
	ok(World.buildings.has(hall), "登记到世界")
	eq(hall.rect(), Rect2(256, 256, 128, 128), "占地矩形")
	eq(hall.center(), Vector2(320, 320), "中心")
	ok(PathGrid.is_solid(Vector2i(8, 8)) and PathGrid.is_solid(Vector2i(11, 11)), "占地格是障碍")
	ok(not PathGrid.is_solid(Vector2i(12, 8)), "旁边一格不是障碍")
	ok(hall.stats.is_depot, "是资源交付点")
	ok(hall.is_constructed, "开局的主基地是建好的")
	var p: Vector2 = hall.approach_point(Vector2(600, 320))
	ok(not hall.rect().has_point(p), "接近点在建筑外面")
	var on_wall: Vector2 = p.clamp(hall.rect().position, hall.rect().end)
	ok(p.distance_to(on_wall) >= 19.0, "接近点离墙约 20 像素（工人的半径之外）")
	var inside: Vector2 = hall.approach_point(Vector2(320, 320))
	ok(not hall.rect().has_point(inside), "从建筑内部问接近点，也给一个外面的点")
	var exit_point: Vector2 = hall.exit_point_toward(Vector2(900, 900))
	ok(not hall.rect().has_point(exit_point), "出兵点在建筑外面")
	ok(exit_point.y > hall.rect().position.y, "出兵点朝目标方向")


func test_construction_progress() -> void:
	var site = World.spawn_building("hu_farm", player, Rect2i(14, 6, 2, 2), 0.0)
	var completed_count := [0]
	site.completed.connect(func(_b) -> void: completed_count[0] += 1)
	var hp_before: float = site.hp
	for i in 350:
		site.add_build_progress(0.1)
		ok(site.hp >= hp_before, "建造中血量只涨不跌")
		hp_before = site.hp
		if site.is_constructed:
			break
	ok(site.is_constructed, "35 秒建完农场")
	eq(completed_count[0], 1, "建成时发一次 completed 信号")
	eq(player.food_cap, 12 + 6, "建成后提供人口")


func test_queue_rules() -> void:
	var barracks = World.spawn_building("hu_barracks", player, Rect2i(14, 8, 3, 3), 0.0)
	ok(not barracks.can_queue_unit("hu_footman"), "没建好不能训练")
	_finish(barracks)
	ok(barracks.can_queue_unit("hu_footman"), "建好后能训练步兵")
	ok(not barracks.can_queue_unit("hu_peasant"), "兵营不能训练农民")
	ok(not barracks.can_queue_unit("hu_priest"), "兵营不能训练牧师（要在神秘圣地）")
	ok(not barracks.can_queue_unit("hu_rifleman"), "没有铁匠铺不能训练火枪手")
	var cap := player.food_cap
	player.food_cap = player.food_used
	ok(not barracks.can_queue_unit("hu_footman"), "人口不够不能训练")
	player.food_cap = cap
	player.gold = 10
	ok(not barracks.can_queue_unit("hu_footman"), "钱不够不能训练")
	ok(not barracks.queue_unit("hu_footman"), "排队失败")
	player.gold = 500
	ok(barracks.queue_unit("hu_footman"), "排队成功")
	eq(player.gold, 500 - 135, "下单时扣钱")
	eq(barracks.queue.size(), 1, "队列里有 1 个")
	# 人口：已在场的 + 队列里排着的，不能超过上限
	player.food_cap = player.food_used + 2
	ok(not barracks.can_queue_unit("hu_footman"), "队列里排着的单位也占人口")
	player.gold = 100000
	player.food_cap = 100
	for i in 4:
		barracks.queue_unit("hu_footman")
	eq(barracks.queue.size(), 5, "队列最多 5 个")
	ok(not barracks.queue_unit("hu_footman"), "满了不能再排")
	eq(barracks.queued_food(), 10, "队列里的单位一共占 10 人口")


func test_food_is_reserved_across_buildings() -> void:
	# 修复前的 bug：每栋建筑只算自己队列里的人口，几栋建筑同时排队会超出人口上限
	var barracks_a = World.spawn_building("hu_barracks", player, Rect2i(14, 8, 3, 3), 0.0)
	var barracks_b = World.spawn_building("hu_barracks", player, Rect2i(14, 14, 3, 3), 0.0)
	_finish(barracks_a)
	_finish(barracks_b)
	player.gold = 5000
	player.food_cap = player.food_used + 5        # 只够出 2 个步兵（各 2 人口）多 1
	ok(barracks_a.queue_unit("hu_footman"), "第一个兵营排一个步兵")
	ok(barracks_b.queue_unit("hu_footman"), "第二个兵营排一个步兵")
	ok(not barracks_a.queue_unit("hu_footman"), "第三个会被人口上限挡住，哪怕它排在另一栋建筑里")
	ok(not barracks_b.queue_unit("hu_footman"), "另一栋也排不进")
	eq(World.queued_food(player), 4, "队列里一共占 4 人口")
	await seconds(22.0)
	eq(trained.size(), 2, "只出了两个")
	eq(player.food_used, 4, "占 4 人口，没有超上限")


func test_trains_unit_in_time() -> void:
	var barracks = World.spawn_building("hu_barracks", player, Rect2i(14, 8, 3, 3), 0.0)
	_finish(barracks)
	barracks.rally_point = Vector2(900, 320)
	barracks.queue_unit("hu_footman")
	await seconds(10.0)
	eq(trained.size(), 0, "步兵要训练 20 秒，10 秒时还没出来")
	eq(barracks.queue.size(), 1, "还在队列里")
	await seconds(12.0)
	eq(trained.size(), 1, "22 秒后训练出 1 个")
	eq(barracks.queue.size(), 0, "出营后从队列移除")
	var unit = trained[0][1]
	ok(is_instance_valid(unit), "新兵存在")
	if not is_instance_valid(unit):
		return
	eq(unit.stats.key, "hu_footman", "训练的是步兵")
	ok(trained[0][0] == barracks, "信号里带的是出它的建筑")
	ok(World.alive_units_of(player).has(unit), "新兵登记到世界")
	eq(player.food_used, 2, "新兵占 2 人口")
	ok(unit.global_position.distance_to(barracks.center()) > 60.0, "新兵出生在兵营外面")
	await seconds(3.0)
	ok(unit.global_position.x > 600.0, "新兵朝集结点走")


func test_cancel_queue_refunds() -> void:
	var barracks = World.spawn_building("hu_barracks", player, Rect2i(14, 8, 3, 3), 0.0)
	_finish(barracks)
	player.food_cap = 100
	barracks.queue_unit("hu_footman")
	barracks.queue_unit("hu_footman")
	eq(player.gold, 500 - 135 * 2, "两个都扣了钱")
	barracks.cancel_queue(1)
	eq(player.gold, 500 - 135, "取消后退款")
	eq(barracks.queue, ["hu_footman"] as Array[String], "队列里剩一个步兵")
	await seconds(22.0)
	eq(trained.size(), 1, "只出了没取消的那个")
	eq(player.gold, 500 - 135, "出兵时不会再扣一次钱")


func test_hall_trains_worker() -> void:
	hall.queue_unit("hu_peasant")
	eq(player.gold, 500 - 75, "农民 75 金")
	await seconds(17.0)
	eq(trained.size(), 1, "15 秒训练出农民")
	var unit = trained[0][1]
	ok(unit is WorkerScript, "主基地训练出的农民是工人脚本")
	ok(not unit.is_busy(), "没有 AI 派活时，新农民先待命")


func test_research() -> void:
	var smith = World.spawn_building("hu_blacksmith", player, Rect2i(14, 14, 3, 3), 0.0)
	_finish(smith)
	var footman = World.spawn_unit("hu_footman", player, Vector2(700, 700))
	await frames(2)
	near(footman.modifiers.get_value("attack_damage"), 12.5, 0.001, "升级前步兵平均伤害 12.5")
	near(footman.modifiers.get_value("armor"), 2.0, 0.001, "升级前步兵 2 护甲")
	ok(not smith.can_start_research("armor_bogus"), "不认识的升级不能研究")
	player.gold = 10
	ok(not smith.can_start_research("attack"), "没钱不能研究")
	player.gold = 500
	ok(smith.start_research("attack"), "开始研究攻击")
	eq(player.gold, 400, "研究扣 100 金")
	eq(player.lumber, 100, "研究扣 50 木")
	ok(smith.is_busy(), "研究中")
	ok(not smith.start_research("attack"), "同一时间只能研究一项")
	ok(not smith.start_research("armor"), "研究中不能再排别的")
	await seconds(62.0)
	eq(player.upgrade_level("attack"), 1, "60 秒后攻击升到 1 级")
	ok(not smith.is_busy(), "研究完成后空闲")
	near(footman.modifiers.get_value("attack_damage"), 14.0, 0.001, "已经在场的步兵攻击 +1.5")
	near(footman.modifiers.get_value("armor"), 2.0, 0.001, "护甲升级没研究，护甲不变")
	var later = World.spawn_unit("hu_footman", player, Vector2(720, 700))
	await frames(1)
	near(later.modifiers.get_value("attack_damage"), 14.0, 0.001, "之后生成的步兵也带加成")
	player.gold = 5000
	player.lumber = 5000
	ok(not smith.can_start_research("attack"), "2 级攻击要二本才能研究")
	ok(smith.start_research("armor"), "可以研究护甲")
	await seconds(62.0)
	eq(player.upgrade_level("armor"), 1, "护甲升到 1 级")
	near(footman.modifiers.get_value("armor"), 4.0, 0.001, "步兵护甲 +2")
	player.tier = 2
	ok(smith.can_start_research("attack"), "二本后可以研究 2 级攻击")
	player.upgrades["attack"] = 2
	ok(not smith.can_start_research("attack"), "升满后不能再研究")


func test_hall_upgrade_to_tier2() -> void:
	await frames(1)
	player.lumber = 300
	ok(hall.can_upgrade_hall(), "可以升二本")
	ok(hall.start_hall_upgrade(), "开始升级")
	eq(player.gold, 500 - 320, "升级扣 320 金")
	eq(player.lumber, 300 - 210, "升级扣 210 木")
	ok(hall.is_busy(), "升级中")
	ok(not hall.start_research("attack"), "升级中不能做别的")
	await seconds(80.0)
	eq(player.tier, 1, "80 秒时还没升完")
	await seconds(62.0)
	eq(player.tier, 2, "140 秒后进入二本")
	eq(hall.stats.key, "hu_keep", "主基地变成主城堡")
	eq(player.food_cap, 14, "二本主基地提供 14 人口")
	ok(hall.is_constructed, "仍然是建好的状态")
	ok(not hall.is_busy(), "升级完成后空闲")
	ok(not hall.can_upgrade_hall(), "首版只到二本，不能继续升")
	eq(World.buildings_of(player).size(), 1, "升级是原地替换，不会多出一栋建筑")
