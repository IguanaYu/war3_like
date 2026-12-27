extends "res://tests/support/test_case.gd"
## V4-02 验收（队友只在自己的矿采金、按需要养农民）。都在标准关的真实关卡里做：
## 标准关的分矿金矿上压着豺狼人营，离友军的伐木区和新兵集结点都很近——改以前 AI 派采集时找的是
## “离这个农民最近的金矿”，新出的、被改派的、自己矿枯竭以后另找目标的农民都会跑去采它。
## 用例里让 AI 不自己思考，直接调它的函数。存档目录和功勋存档都指到测试目录，不碰玩家的真存档。

const ResourceScript := preload("res://scripts/buildings/resource_node.gd")

const CREEP_MINE := Rect2i(25, 81, 3, 3)     # 标准关的分矿金矿（野怪占着的那座）
const EXPANSION_SITE := Rect2i(30, 81, 4, 4)  # 分矿大厅的地块

var game_inst = null
var _save_path: String = ""
var _old_ai: Dictionary = {}
var _old_expansion: Dictionary = {}


func setup() -> void:
	World.reset()
	PathGrid.setup(Rect2(0, 0, 2560, 1920))
	World.rng.seed = 17
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	if _old_ai.is_empty():
		_old_ai = (DataRegistry.constants["ai"] as Dictionary).duplicate()
		_old_expansion = (DataRegistry.constants["expansion"] as Dictionary).duplicate()


func teardown() -> void:
	super.teardown()
	tree.paused = false
	_close_game()
	(DataRegistry.constants["ai"] as Dictionary).merge(_old_ai, true)
	(DataRegistry.constants["expansion"] as Dictionary).merge(_old_expansion, true)
	if _save_path != "":
		SaveData.file_path = _save_path
		SaveData.load_data()


func _close_game() -> void:
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
		World.reset()
	game_inst = null


func _open_game(level_key: String = "standard"):
	_close_game()
	if _save_path == "":
		_save_path = SaveData.file_path
		SaveData.file_path = "user://test_v4_02_meta_save.json"
		SaveData.reset()
	game_inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game_inst.level_key = level_key
	game_inst.round_seed_override = 13
	tree.root.add_child(game_inst)
	await frames(3)
	# 让两边的 AI 不自己思考，用例里直接调它们的函数。开局的农民是 AI 第一次思考时才派活的，
	# 这里替它派一次（临时把上限设成现有人数，这一轮不会补农民）
	for side_name in ["ally", "enemy"]:
		var ai = game_inst.side(side_name).get("ai")
		if ai == null:
			continue
		ai.set_physics_process(false)
		var goal: int = ai.target_workers
		ai.target_workers = ai._workers().size()
		ai._tick_workers()
		ai.target_workers = goal
	return game_inst


func _ally():
	return game_inst.side("ally")["ai"]


func _mine_at(cells: Rect2i) -> Node:
	for node in World.resource_nodes:
		if is_instance_valid(node) and node.kind == ResourceScript.Kind.GOLD and (node.cells as Rect2i) == cells:
			return node
	return null


func _own_mine() -> Node:
	return World.find_owned_gold(_ally().player, _ally().hall.center())


func _creep_mine() -> Node:
	return _mine_at(CREEP_MINE)


func _spawn_worker(pos: Vector2):
	return World.spawn_unit("hu_peasant", _ally().player, pos)


## 让“补农民”不受钱和人口的限制，只看这一步的规则
func _make_room() -> void:
	_ally().player.gold = 2000
	_ally().player.food_cap = 100


## 这一轮分配以后，没有一个农民在野怪的矿上
func _nobody_on_the_creep_mine(ai) -> bool:
	for u in ai._workers():
		if is_instance_valid(u) and u.resource_node == _creep_mine():
			return false
	return true


func test_workers_only_go_to_the_halls_own_mine() -> void:
	var game = await _open_game()
	var ai = _ally()
	var own: Node = _own_mine()
	var creep: Node = _creep_mine()
	ok(own != null and creep != null and own != creep, "标准关有两座金矿：友军大厅旁的、野怪占着的分矿")
	eq(World.is_owned_gold(ai.player, own), true, "自己大厅旁的矿是自己的")
	eq(World.is_owned_gold(ai.player, creep), false, "野怪的矿（旁边没有友军的大厅）不是自己的")
	var w = _spawn_worker(creep.center() + Vector2(-60.0, 0.0))
	ok(World.find_resource("gold", w.global_position, 2400.0) == creep, "站在野怪的矿旁边，最近的金矿是它（改以前农民就去采它了）")
	eq(World.find_owned_gold(ai.player, w.global_position, 2400.0), own, "自己的金矿只有大厅旁那一座")
	ai._assign_gather(w, "gold", 0)
	eq(w.resource_node, own, "派它采金：去的是自己大厅旁的矿")
	eq(w.depot, ai.hall, "送回主基地")


func test_a_newly_trained_worker_goes_to_the_halls_mine() -> void:
	var game = await _open_game()
	var ai = _ally()
	var own: Node = _own_mine()
	# 新兵的集结点 (900, 2046)：离野怪的矿（中心 848, 2640）比离自己的矿（144, 2672）近（V4-03 起地图放大，坐标跟着变）
	var w = _spawn_worker(ai.rally_point)
	ok(World.find_resource("gold", w.global_position, 2400.0) == _creep_mine(), "在集结点看，最近的金矿是野怪的那座")
	ai.gold_workers = 6   # 采金的还缺一个，新出的这个该去采金
	ai._on_unit_trained(ai.hall, w)
	eq(w.resource_node, own, "新出的农民被派去自己大厅旁的矿")
	var lumberjack = _spawn_worker(ai.rally_point)
	ai.gold_workers = 5
	ai._on_unit_trained(ai.hall, lumberjack)
	eq(lumberjack.resource_type, "lumber", "采金的够了：再出的去伐木")


## 伐木区在野怪的矿西边：站在那儿被改派去采金，也不去野怪的矿
func test_a_lumberjack_reassigned_to_gold_does_not_switch_to_the_creep_mine() -> void:
	var game = await _open_game()
	var ai = _ally()
	var own: Node = _own_mine()
	var w = _spawn_worker(Vector2(688.0, 1712.0))
	ok(World.find_resource("gold", w.global_position, 2400.0) == _creep_mine(), "伐木区里最近的金矿是野怪的")
	var nearest: Node = World.find_resource("lumber", w.global_position, 2400.0)
	ai._assign_gather(w, "lumber", 1)
	eq(w.resource_node, nearest, "派它伐木：照旧去最近的树")
	eq(w.depot, ai.hall, "伐木送回主基地")
	ai._assign_gather(w, "gold", 1)
	eq(w.resource_node, own, "改派采金：去的是自己大厅旁的矿")


## 已经在野怪的矿上干活的农民，下一轮分配时被叫回来
func test_workers_on_a_creep_mine_are_called_back() -> void:
	var game = await _open_game()
	var ai = _ally()
	ai.gold_workers = 6
	var creep: Node = _creep_mine()
	var w = _spawn_worker(creep.center() + Vector2(-60.0, 0.0))
	w.order_gather(creep, ai.hall, 0)
	eq(w.resource_node, creep, "农民在野怪的矿上干活")
	ai._tick_workers()
	eq(w.resource_node, _own_mine(), "一轮分配以后它回到自己的矿")
	ok(_nobody_on_the_creep_mine(ai), "没有农民留在野怪的矿上")


func test_when_the_halls_mine_runs_out_nobody_moves_to_a_creep_mine() -> void:
	var game = await _open_game()
	var ai = _ally()
	var own: Node = _own_mine()
	var miners := 0
	for u in ai._workers():
		if u.resource_node == own:
			miners += 1
	eq(miners, 5, "开局的 5 个农民都在采大厅旁的矿")
	own.amount_left = 1.0
	own.take(10.0)
	ok(own.depleted, "大厅旁的矿采空了")
	eq(World.find_owned_gold(ai.player, ai.hall.center()), null, "友军没有自己的金矿了")
	var w = ai._workers()[0]
	eq(w._retarget_node(), false, "矿枯竭以后附近没有自己的矿：不去野怪的矿")
	ok(await wait_until(func() -> bool: return not w.is_busy(), 240), "它手上这一趟做完，原地待命")
	ai._tick_workers()
	ok(_nobody_on_the_creep_mine(ai), "一轮分配以后也没有人去野怪的矿")
	ok(w.is_busy() and w.resource_type == "lumber", "闲下来的那个被派去伐木")


## 分矿大厅没建好时，分矿旁的矿不算自己的；建好了才算，而且采它送到分矿大厅
func test_the_expansion_mine_counts_only_after_its_hall_is_built() -> void:
	var game = await _open_game()
	var ai = _ally()
	var creep: Node = _creep_mine()
	var site = World.spawn_building("hu_town_hall", ai.player, EXPANSION_SITE, 0.0)
	await frames(2)
	ok(not site.is_constructed, "分矿大厅的工地放下了")
	eq(World.is_owned_gold(ai.player, creep), false, "大厅还在建：旁边的矿还不算自己的")
	var w = _spawn_worker(creep.center() + Vector2(-60.0, 0.0))
	ai._assign_gather(w, "gold", 0)
	eq(w.resource_node, _own_mine(), "农民还是去主基地旁的矿")
	site.add_build_progress(float(site.stats.build_time))
	await frames(2)
	ok(site.is_constructed, "分矿大厅建好了")
	eq(World.is_owned_gold(ai.player, creep), true, "旁边的矿现在是自己的")
	eq(World.find_owned_gold(ai.player, w.global_position, 2400.0), creep, "离它最近的自己的矿就是这一座")
	ai._assign_gather(w, "gold", 0)
	eq(w.resource_node, creep, "农民去采分矿的矿")
	eq(w.depot, site, "送到分矿大厅")
	eq(World.hall_mine(site), creep, "分矿大厅旁的矿就是这一座（对账和派农民都认它）")
	eq(World.hall_mine(ai.hall), _own_mine(), "主基地大厅旁的矿还是原来那座")
	# 分矿的矿采空了：hall_mine 返回 null，不会错拿主基地的矿（不然分成的账会算错）
	creep.amount_left = 1.0
	creep.take(10.0)
	eq(World.hall_mine(site), null, "分矿的矿采空了：没有自己的矿")
	eq(World.hall_mine(ai.hall), _own_mine(), "主基地的矿不受影响")


## 分矿的矿采空了：分矿的农民回到主基地的分配里，不会被派去主基地的矿、再把金子老远送回分矿大厅
func test_expansion_workers_go_back_to_the_main_base_when_their_mine_runs_out() -> void:
	var game = await _open_game()
	var ai = _ally()
	var creep: Node = _creep_mine()
	var site = World.spawn_building("hu_town_hall", ai.player, EXPANSION_SITE, 1.0)
	await frames(2)
	ai.set_expansion(site, 2)
	ai._tick_workers()
	var at_site := 0
	for u in ai._workers():
		if u.depot == site:
			at_site += 1
	eq(at_site, 2, "两个农民归分矿，采的矿送分矿大厅")
	creep.amount_left = 1.0
	creep.take(10.0)
	eq(World.hall_mine(site), null, "分矿大厅旁没有自己的矿了")
	ai._tick_workers()
	for u in ai._workers():
		ok(u.depot != site, "%s 不再往分矿大厅送（现在采 %s）" % [u.stats.key, u.resource_type])
	ok(_nobody_on_the_creep_mine(ai), "采空的矿上没有人")


func test_no_more_lumberjacks_once_lumber_is_piled_up() -> void:
	var game = await _open_game()
	var ai = _ally()
	_make_room()
	eq(ai._workers().size(), 5, "开局 5 个农民，都在采金")
	ai.target_workers = 9   # 标准关的友军关卡里覆盖成了 8，这里按默认值测规则
	near(ai.lumber_full, 300.0, 0.001, "木头攒到 300 就不补")
	ai.player.lumber = 300
	ai._tick_workers()
	eq(ai.hall.queue.count("hu_peasant"), 0, "木头 300：采金的已经够了，不再补砍树的农民")
	ai.player.lumber = 299
	ai._tick_workers()
	eq(ai.hall.queue.count("hu_peasant"), 1, "花了点、木头 299：补一个")


func test_miners_are_replaced_whatever_the_lumber_says() -> void:
	var game = await _open_game()
	var ai = _ally()
	_make_room()
	var workers: Array = ai._workers()
	workers[0].queue_free()
	workers[1].queue_free()
	await frames(2)
	eq(ai._workers().size(), 3, "采金的农民死了两个")
	ai.player.lumber = 1000
	ai._tick_workers()
	eq(ai.hall.queue.count("hu_peasant"), 1, "木头 1000 也照补：采金的农民不够")


func test_the_expansions_miners_count_as_miners() -> void:
	var game = await _open_game()
	var ai = _ally()
	_make_room()
	for i in 4:
		_spawn_worker(ai.hall.center() + Vector2(40.0 * i, -70.0))
	await frames(2)
	eq(ai._workers().size(), 9, "9 个农民")
	ai.player.lumber = 1000
	ai._tick_workers()
	eq(ai.hall.queue.count("hu_peasant"), 0, "没有分矿：9 个够了，木头也够，不补")
	ai.set_expansion(ai.hall, 5)
	ai.target_workers = 14
	ai._tick_workers()
	eq(ai.hall.queue.count("hu_peasant"), 1, "分矿开着：分矿的 5 个采金农民也算，不够就补")


func test_defaults_are_nine_workers_and_a_full_pile_of_three_hundred() -> void:
	var game = await _open_game()
	eq(int(DataRegistry.constants["ai"]["target_workers"]), 9, "数据表里农民上限是 9")
	eq(int(DataRegistry.constants["ai"]["gold_workers"]), 5, "其中 5 个采金（没变）")
	near(float(DataRegistry.constants["ai"]["lumber_full"]), 300.0, 0.001, "木头够了的标准是 300")
	near(float(DataRegistry.constants["expansion"]["mine_px"]), 480.0, 0.001, "大厅旁 480 像素内的金矿算自己的")
	eq(_ally().target_workers, 8, "标准关友军 8 个（5 采金 3 砍树）")
	game = await _open_game("tutorial")
	eq(_ally().target_workers, 8, "教学关友军也是 8")
	game = await _open_game("boss")
	eq(_ally().target_workers, 9, "Boss 关友军 9 个（6 采金 3 砍树）")
	eq(game.side("enemy")["ai"].target_workers, 10, "Boss 关敌方 10（6 采金 4 砍树，原来 14）")
	eq(game.side("enemy")["ai"].gold_workers, 6, "Boss 关敌方 6 个采金（没变）")
	game = await _open_game("standard")
	eq(game.side("enemy")["ai"].target_workers, 9, "标准关敌方用默认值 9")


func test_the_enemy_ai_mines_only_its_own_gold_too() -> void:
	var game = await _open_game()
	var enemy = game.side("enemy")["ai"]
	var ally_mine: Node = _own_mine()
	var enemy_own: Node = World.find_owned_gold(enemy.player, enemy.hall.center())
	ok(enemy_own != null and enemy_own != ally_mine, "兽族自己的矿是它大厅旁的那座，不是友军的")
	eq(World.is_owned_gold(enemy.player, ally_mine), false, "友军的矿对兽族来说不是自己的")
	eq(World.find_owned_gold(enemy.player, ally_mine.center(), 2400.0), null, "兽族的农民站在友军的矿旁边：2400 像素内没有自己的矿")
	var peon = World.spawn_unit("or_peon", enemy.player, ally_mine.center() + Vector2(-60.0, 0.0))
	enemy._assign_gather(peon, "gold", 0)
	ok(peon.resource_node == null or peon.resource_node != ally_mine, "兽族的农民不会去采友军的矿")


func test_the_mine_radius_is_read_when_used() -> void:
	var game = await _open_game()
	var ai = _ally()
	var w = _spawn_worker(ai.hall.center() + Vector2(0.0, 120.0))
	ok(ai.hall.center().distance_to(_own_mine().center()) < 480.0, "自己的矿在大厅 480 像素内")
	(DataRegistry.constants["expansion"] as Dictionary)["mine_px"] = 100.0
	eq(World.find_owned_gold(ai.player, ai.hall.center()), null, "半径调成 100：大厅旁的矿不算自己的了")
	ai._assign_gather(w, "gold", 0)
	eq(w.resource_type, "lumber", "没有自己的金矿：改去伐木")
	(DataRegistry.constants["expansion"] as Dictionary)["mine_px"] = 480.0
	ai._assign_gather(w, "gold", 0)
	eq(w.resource_node, _own_mine(), "改回 480：又去自己的矿（不用重开）")
