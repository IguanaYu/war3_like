extends "res://tests/support/test_case.gd"
## PR2 验收（资源与工人）：资源点占格与采集点、工人采金循环、伐木循环、
## 资源枯竭后换目标、工人建造、建完后回去接着采、多个工人一起建更快。

const ResourceScript := preload("res://scripts/buildings/resource_node.gd")
const WorkerScript := preload("res://scripts/units/worker.gd")

const MAP := Rect2(0, 0, 1600, 1600)

var player: PlayerState
var hall
var deliveries: Array = []       # 每次交付记录 [资源种类, 数量]


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 11
	player = World.add_player(World.TEAM_ALLY, "human", 500, 150)
	hall = World.spawn_building("hu_town_hall", player, Rect2i(8, 8, 4, 4), 1.0)
	deliveries = []
	listen(World.resource_delivered, func(_p, kind: String, amount: int) -> void:
		deliveries.append([kind, amount]))


## 主基地在格子 (8..11, 8..11)，也就是像素 (256..384, 256..384)
func test_gold_mine_setup() -> void:
	var mine = World.spawn_resource(ResourceScript.Kind.GOLD, Rect2i(6, 16, 3, 3), 2500.0)
	await frames(1)
	eq(mine.resource_kind(), "gold", "种类是金矿")
	ok(PathGrid.is_solid(Vector2i(7, 17)), "金矿占的格子是障碍")
	ok(not PathGrid.is_solid(Vector2i(5, 17)), "金矿旁边的格子能走")
	ok(World.resource_nodes.has(mine), "登记到世界的资源列表")
	var point: Vector2 = mine.harvest_point_near(Vector2(320, 400))
	ok(not PathGrid.is_solid_at(point), "采集点不在障碍里")
	ok(not Rect2(192, 512, 96, 96).has_point(point), "采集点在金矿外面")
	var other: Vector2 = mine.harvest_point_near(Vector2(320, 400), 1)
	ok(point != other, "站位槽位不同，采集点错开")
	near(mine.take(10.0), 10.0, 0.001, "取走 10 金")
	near(mine.amount_left, 2490.0, 0.001, "剩 2490")
	mine.amount_left = 5.0
	near(mine.take(10.0), 5.0, 0.001, "只剩 5 时最多取 5")
	ok(mine.is_depleted(), "取完就枯竭")
	near(mine.take(10.0), 0.0, 0.001, "枯竭后取不到")
	ok(PathGrid.is_solid(Vector2i(7, 17)), "枯竭的金矿仍然是障碍")


func test_tree_depleted_frees_cell() -> void:
	var tree = World.spawn_resource(ResourceScript.Kind.LUMBER, Rect2i(20, 20, 1, 1), 40.0)
	await frames(1)
	ok(PathGrid.is_solid(Vector2i(20, 20)), "树占的格子是障碍")
	tree.take(40.0)
	ok(tree.is_depleted(), "砍完的树枯竭")
	ok(not World.resource_nodes.has(tree), "枯竭的树从资源列表移除")
	ok(not PathGrid.is_solid(Vector2i(20, 20)), "树倒了，格子能走了")
	await frames(2)
	ok(not is_instance_valid(tree), "树节点被释放")


func test_spawned_worker_is_worker() -> void:
	var w = World.spawn_worker("hu_peasant", player, Vector2(430, 320))
	await frames(1)
	ok(w is WorkerScript, "spawn_worker 生成的是工人脚本")
	ok(not w.stats.can_fight, "工人不自动索敌")
	ok(not w.is_busy(), "刚出生没有活")
	eq(player.food_used, 1, "工人占 1 人口")


func test_gold_cycle() -> void:
	var mine = World.spawn_resource(ResourceScript.Kind.GOLD, Rect2i(6, 16, 3, 3), 5000.0)
	var w = World.spawn_worker("hu_peasant", player, Vector2(340, 420))
	await frames(2)
	w.order_gather(mine, hall, 0)
	eq(w.job, WorkerScript.Job.TO_NODE, "下令后去资源点")
	eq(w.resource_type, "gold", "采的是金")
	# 一趟：走到矿边 -> 采 1 秒 -> 走回主基地 -> 交付。这段距离很近，一趟两秒多
	await seconds(30.0)
	var trips := deliveries.size()
	ok(trips >= 6, "30 秒内至少交付 6 趟金子，实际 %d" % trips)
	# 一趟至少要走过去、采 1 秒、走回来，30 秒不该超过 15 趟；超过说明资源凭空产生
	ok(trips <= 15, "30 秒内不该超过 15 趟，实际 %d" % trips)
	eq(player.gold, 500 + 10 * trips, "每趟 10 金")
	ok(w.is_busy(), "工人一直在循环干活")
	for d in deliveries:
		eq(d[0], "gold", "交付的是金子")
		eq(d[1], 10, "每趟数量是 10")


func test_lumber_cycle() -> void:
	var tree = World.spawn_resource(ResourceScript.Kind.LUMBER, Rect2i(13, 9, 1, 1), 100.0)
	var w = World.spawn_worker("hu_peasant", player, Vector2(430, 310))
	await frames(2)
	w.order_gather(tree, hall, 0)
	eq(w.resource_type, "lumber", "采的是木")
	await seconds(25.0)
	var trips := deliveries.size()
	ok(trips >= 3, "25 秒内至少交付 3 趟木头，实际 %d" % trips)
	eq(player.lumber, 150 + 10 * trips, "每趟 10 木")
	near(tree.amount_left, 100.0 - 10.0 * trips, 0.001, "树的木材相应减少")


func test_worker_retargets_when_depleted() -> void:
	# 第一棵树只够采一趟，采完工人要自己换到第二棵
	var tree_a = World.spawn_resource(ResourceScript.Kind.LUMBER, Rect2i(13, 9, 1, 1), 10.0)
	var tree_b = World.spawn_resource(ResourceScript.Kind.LUMBER, Rect2i(13, 12, 1, 1), 100.0)
	var w = World.spawn_worker("hu_peasant", player, Vector2(430, 310))
	await frames(2)
	w.order_gather(tree_a, hall, 0)
	await seconds(20.0)
	ok(not is_instance_valid(tree_a), "第一棵树被砍倒")
	ok(w.is_busy(), "工人没有闲下来")
	if is_instance_valid(w.resource_node):
		eq(w.resource_node, tree_b, "换到了第二棵树")
	ok(player.lumber >= 150 + 20, "两棵树都采到了，实际多了 %d 木" % (player.lumber - 150))


func test_worker_constructs() -> void:
	var site = World.spawn_building("hu_farm", player, Rect2i(14, 6, 2, 2), 0.0)
	await frames(1)
	ok(not site.is_constructed, "刚放下的建筑没建好")
	near(site.progress, 0.0, 0.001, "进度是 0")
	ok(site.hp < site.max_hp() * 0.2, "刚放下的建筑只有一成血")
	ok(PathGrid.is_solid(Vector2i(14, 6)), "工地已经占了格子")
	var w = World.spawn_worker("hu_peasant", player, Vector2(520, 260))
	await frames(2)
	var food_before := player.food_cap
	w.order_construct(site)
	ok(site.builders.has(w), "工人登记为建造者")
	ok(w.is_constructing(), "工人在建造")
	var built: bool = await wait_until(func() -> bool: return not is_instance_valid(site) or site.is_constructed, 60 * 60)
	ok(built, "一分钟内建完农场（建造时间 35 秒，加上走路）")
	ok(site.is_constructed, "农场建成")
	eq(player.food_cap, food_before + 6, "建成后提供 6 人口")
	near(site.hp, site.max_hp(), 0.001, "建成后血量回满")
	await frames(5)
	ok(not site.builders.has(w), "建完后工人不再登记为建造者")
	ok(not w.is_busy(), "没安排后续采集的工人，建完后待命")


func test_builder_resumes_gathering() -> void:
	var mine = World.spawn_resource(ResourceScript.Kind.GOLD, Rect2i(6, 16, 3, 3), 5000.0)
	var w = World.spawn_worker("hu_peasant", player, Vector2(340, 420))
	await frames(2)
	w.order_gather(mine, hall, 0)
	await seconds(3.0)
	var site = World.spawn_building("hu_farm", player, Rect2i(14, 6, 2, 2), 0.0)
	w.order_construct(site)
	ok(w.is_constructing(), "被叫去建造")
	await wait_until(func() -> bool: return not is_instance_valid(site) or site.is_constructed, 60 * 60)
	await frames(10)
	ok(w.is_busy() and w.resource_type == "gold", "建完后回去接着采金（job=%d，type=%s）" % [w.job, w.resource_type])


func test_two_builders_are_faster() -> void:
	var solo = World.spawn_building("hu_barracks", player, Rect2i(14, 8, 3, 3), 0.0)
	var w1 = World.spawn_worker("hu_peasant", player, Vector2(520, 300))
	w1.order_construct(solo)
	await frames(2)
	for i in 300:
		solo.add_build_progress(0.1)
	near(solo.progress, 30.0 / 60.0, 0.05, "一个工人建 30 秒，进度一半")
	var duo = World.spawn_building("hu_barracks", player, Rect2i(14, 14, 3, 3), 0.0)
	var w2 = World.spawn_worker("hu_peasant", player, Vector2(520, 500))
	var w3 = World.spawn_worker("hu_peasant", player, Vector2(560, 500))
	w2.order_construct(duo)
	w3.order_construct(duo)
	await wait_until(func() -> bool: return w2.is_actively_building() and w3.is_actively_building(), 180)
	ok(w2.is_actively_building() and w3.is_actively_building(), "两位工人都到了工地开始建造")
	var before: float = duo.progress
	for i in 300:
		duo.add_build_progress(0.1)
		duo.add_build_progress(0.1)
	# 两个工人效率是 1.6 倍：30 秒建了 48 秒的量
	near(duo.progress - before, 48.0 / 60.0, 0.05, "两个工人建 30 秒，增加八成进度")
	ok(duo.progress > solo.progress, "两个工人比一个快")
