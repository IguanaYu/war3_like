extends "res://tests/support/test_case.gd"
## V3-04 第三块：掉落与捡取。普通据点必掉、同一个种子同一营地抽到的永远一样、
## 档位权重（轻全过渡、中不出流派、重能出流派）、非普通据点按调数值的机会、
## 候选的过滤（地上已有的、局外装备着的、英雄不符的）、物品栏满了换成钱、
## 英雄走近就捡、敌方清营不掉、关卡结束清场。物品栏本体和装备数值在 test_hero_items.gd。

const TEST_SAVE := "user://test_v3_04_loot_save.json"

## 造营地用的空地（照 v3_03 的 SPAWN_SPOTS：field 地图东南角，避开了岩石、树、建筑和行军路线）
const SPOT_LIGHT := Vector2(1856, 960)
const SPOT_MEDIUM := Vector2(2144, 832)
const SPOT_HEAVY := Vector2(2368, 1120)
const SPOT_SHOP := Vector2(1856, 1440)
const SPOT_SHOP_2 := Vector2(1824, 1680)

var game_inst = null
var _save_path: String
var _captures: Array = []          # 收到的 kind == "camp_capture" 战报
var _pickups: Array = []           # 收到的 kind == "item_pickup" 战报


func setup() -> void:
	World.reset()
	PathGrid.setup(Rect2(0, 0, 2560, 1920))
	World.rng.seed = 53
	tree.paused = false
	# 无头模式下窗口默认不是 1280 x 720，界面按错的尺寸排版
	tree.root.size = Vector2i(1280, 720)
	_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()
	_captures = []
	_pickups = []
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void:
		var kind := String(payload.get("kind", ""))
		if kind == "camp_capture":
			_captures.append(payload)
		elif kind == "item_pickup":
			_pickups.append(payload))


func teardown() -> void:
	super.teardown()
	tree.paused = false
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
	# 改过的调参数值恢复默认，再重读一遍底表
	tree.root.get_node("Tuning").reset_all()
	tree.root.get_node("DataRegistry").reload_all()
	World.reset()
	SaveData.file_path = _save_path
	SaveData.load_data()


func _open_game():
	game_inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game_inst.level_key = "tutorial"
	game_inst.round_seed_override = 7
	tree.root.add_child(game_inst)
	await frames(3)
	return game_inst


## 在关卡里按实例 ID 找据点
func _camp_of(instance_id: String):
	for camp in World.camps:
		if is_instance_valid(camp) and String(camp.camp_instance_id) == instance_id:
			return camp
	return null


func _last_capture() -> Dictionary:
	if _captures.is_empty():
		return {}
	return _captures[_captures.size() - 1]


## 一张战报里"掉落"那一行；没有返回 {}
func _capture_line(payload: Dictionary) -> Dictionary:
	for line in payload.get("lines", []):
		if String(line.get("label", "")) == "掉落":
			return line
	return {}


# ---------------------------------------------------------------------------
# 必掉
# ---------------------------------------------------------------------------

## 英雄清掉教学第一营（普通·轻）：地上正好一件、是过渡装备、掉的就是清营前抽到的那件，
## 清营卡里有"掉落"一行。同一个种子同一个实例 ID 抽两次结果相同；20 个种子至少两种结果
func test_first_camp_always_drops() -> void:
	var game = await _open_game()
	var loot = game.item_loot
	var hero = game.hero
	# 抽签只和种子、实例 ID、当时的世界状态有关：两个同 ID 的营地抽两次，结果一样
	var det_a = World.spawn_camp("camp_normal_light", SPOT_LIGHT)
	det_a.camp_instance_id = "det_same"
	await frames(1)
	var first: String = loot.roll_for_camp(det_a)
	var det_b = World.spawn_camp("camp_normal_light", SPOT_MEDIUM)
	det_b.camp_instance_id = "det_same"
	await frames(1)
	eq(loot.roll_for_camp(det_b), first, "同一个种子同一个实例 ID：抽两次结果相同")
	# 换 20 个种子：至少出现两种结果
	var det_c = World.spawn_camp("camp_normal_light", SPOT_HEAVY)
	det_c.camp_instance_id = "det_seeds"
	await frames(1)
	var original_seed: int = loot.round_seed
	var seen: Dictionary = {}
	for s in 20:
		loot.round_seed = 1000 + s
		seen[loot.roll_for_camp(det_c)] = true
	loot.round_seed = original_seed
	ok(seen.size() >= 2, "20 个种子里至少出现两种结果（实际 %d 种）" % seen.size())
	# 教学第一营：清营前抽到什么，清营后地上掉的就是什么
	var camp = _camp_of("tutorial_scouts")
	ok(camp != null, "教学关有 tutorial_scouts（普通·轻）")
	if camp == null:
		return
	eq(String(camp.camp_type), "normal", "第一营是普通营地")
	eq(String(camp.tier), "light", "第一营是轻档")
	var expected: String = loot.roll_for_camp(camp)
	ok(expected != "" and expected != "gold", "普通营地抽到的是装备 key（%s）" % expected)
	hero.teleport_to(camp.global_position + Vector2(60, 0))
	await frames(1)
	for g in camp.guards.duplicate():
		g.take_damage(99999.0, hero, "spell", true)
	await frames(2)
	ok(camp.is_captured, "第一营清掉了")
	var items: Array = loot.ground_items()
	eq(items.size(), 1, "地上正好一件")
	if items.size() == 1:
		eq(String(items[0]["key"]), String(expected), "掉的就是清营前抽到的那件")
		near((items[0]["pos"] as Vector2).distance_to(camp.global_position), 0.0, 0.5, "掉在营地中心")
		eq(String(DataRegistry.equipment[String(items[0]["key"])].get("tier", "")), "transitional", "轻营掉的是过渡装备")
	var payload := _last_capture()
	eq(String(payload.get("source_id", "")), "camp:tutorial_scouts", "清营卡来自第一营")
	var drop_line := _capture_line(payload)
	ok(not drop_line.is_empty(), "清营卡里有'掉落'一行")
	if not drop_line.is_empty():
		eq(String(drop_line.get("text", "")),
			"地上有一件：%s" % String(DataRegistry.equipment[String(expected)].get("name_cn", expected)),
			"掉落行写的是装备名")


# ---------------------------------------------------------------------------
# 档位
# ---------------------------------------------------------------------------

## 直接调 roll_for_camp 抽 200 次（每换一个实例 ID 抽一次，同一个 ID 抽多少次都一样）：
## 轻档全是过渡；中档不出流派；重档能出流派
func test_tier_weights() -> void:
	var game = await _open_game()
	var loot = game.item_loot
	var counts := {}
	var camps := {
		"light": [World.spawn_camp("camp_normal_light", SPOT_LIGHT), SPOT_LIGHT],
		"medium": [World.spawn_camp("camp_normal_medium", SPOT_MEDIUM), SPOT_MEDIUM],
		"heavy": [World.spawn_camp("camp_normal_heavy", SPOT_HEAVY), SPOT_HEAVY],
	}
	await frames(2)
	for tier_name in camps:
		var camp = camps[tier_name][0]
		var tally := {"transitional": 0, "functional": 0, "school": 0, "": 0}
		for i in 200:
			camp.camp_instance_id = "tier_%s_%d" % [tier_name, i]
			var key := String(loot.roll_for_camp(camp))
			var item: Dictionary = DataRegistry.equipment.get(key, {})
			tally[String(item.get("tier", ""))] = int(tally.get(String(item.get("tier", "")), 0)) + 1
		counts[tier_name] = tally
	eq(counts["light"]["transitional"], 200, "轻档 200 次全是过渡装备（%s）" % str(counts["light"]))
	eq(counts["medium"]["school"], 0, "中档不出流派")
	eq(counts["medium"]["transitional"] + counts["medium"]["functional"], 200, "中档 200 次都有结果（%s）" % str(counts["medium"]))
	ok(counts["heavy"]["school"] > 0, "重档能出流派（%s）" % str(counts["heavy"]))
	eq(counts["heavy"]["transitional"] + counts["heavy"]["functional"] + counts["heavy"]["school"], 200,
		"重档 200 次都有结果")


# ---------------------------------------------------------------------------
# 不是普通营地
# ---------------------------------------------------------------------------

## 商店的掉落机会用调数值改：设成 0，抽 50 次一件不掉、真清一次地上也没东西；
## 设成 1，抽 50 次每次都掉、真清一次真的掉一件
func test_non_normal_camp_chance() -> void:
	var game = await _open_game()
	var loot = game.item_loot
	var tuning = tree.root.get_node("Tuning")
	var camp = World.spawn_camp("camp_shop_medium", SPOT_SHOP)
	await frames(1)
	ok(tuning.has_path("equipment.drop_chance_by_type.hero_shop"), "调数值目录里登记过商店的掉落机会")
	ok(bool(tuning.set_value("equipment.drop_chance_by_type.hero_shop", 0.0, false)["ok"]), "商店掉落机会设成 0")
	var none := 0
	for i in 50:
		camp.camp_instance_id = "shop_zero_%d" % i
		if loot.roll_for_camp(camp) == "":
			none += 1
	eq(none, 50, "机会 0：50 次抽签一件不掉")
	# 真清一次：地上没东西、卡里没有"掉落"行、钱包没进换钱的金币
	var overflow_before: int = int(game.wallet.earned.get("item_overflow", 0))
	var killer = World.spawn_unit("hu_footman", game.ally_player(), camp.global_position + Vector2(60, 0))
	await frames(2)
	for g in camp.guards.duplicate():
		g.take_damage(99999.0, killer, "spell", true)
	await frames(2)
	ok(camp.is_captured, "商店营清掉了")
	eq(loot.ground_items().size(), 0, "地上没有东西")
	eq(int(game.wallet.earned.get("item_overflow", 0)), overflow_before, "钱包没进换钱的金币")
	eq(String(_last_capture().get("source_id", "")), camp.feedback_source_id(), "卡来自这个商店营")
	ok(_capture_line(_last_capture()).is_empty(), "清营卡里没有'掉落'一行")
	# 机会设成 1
	ok(bool(tuning.set_value("equipment.drop_chance_by_type.hero_shop", 1.0, false)["ok"]), "商店掉落机会设成 1")
	var always := 0
	for i in 50:
		camp.camp_instance_id = "shop_one_%d" % i
		if loot.roll_for_camp(camp) != "":
			always += 1
	eq(always, 50, "机会 1：50 次抽签每次都掉")
	var camp2 = World.spawn_camp("camp_shop_medium", SPOT_SHOP_2)
	await frames(1)
	var killer2 = World.spawn_unit("hu_footman", game.ally_player(), camp2.global_position + Vector2(60, 0))
	await frames(2)
	for g in camp2.guards.duplicate():
		g.take_damage(99999.0, killer2, "spell", true)
	await frames(2)
	ok(camp2.is_captured, "第二家商店营清掉了")
	eq(loot.ground_items().size(), 1, "机会 1：清营真的掉了一件在地上")


# ---------------------------------------------------------------------------
# 不重复、不带局外的
# ---------------------------------------------------------------------------

## 地上已经躺着一版力量护符，再抽不会又是它；局外装备着的淬毒之刃不掉；
## 大法师的抽样里没有山丘之王专属的雷霆护符
func test_candidates_filtered() -> void:
	var game = await _open_game()
	var loot = game.item_loot
	var camp = World.spawn_camp("camp_normal_light", SPOT_LIGHT)
	await frames(1)
	loot.drop("amulet", Vector2(600, 600))
	var amulet_again := 0
	for i in 200:
		camp.camp_instance_id = "dup_%d" % i
		if loot.roll_for_camp(camp) == "amulet":
			amulet_again += 1
	eq(amulet_again, 0, "地上已有的力量护符不会再抽到（200 次）")
	SaveData.equipped = ["blade"]
	var blade_seen := 0
	for i in 200:
		camp.camp_instance_id = "meta_%d" % i
		if loot.roll_for_camp(camp) == "blade":
			blade_seen += 1
	eq(blade_seen, 0, "局外装备着的淬毒之刃不掉（200 次）")
	SaveData.equipped = []
	var heavy = World.spawn_camp("camp_normal_heavy", SPOT_HEAVY)
	await frames(1)
	var mk_only := 0
	for i in 200:
		heavy.camp_instance_id = "owner_%d" % i
		if loot.roll_for_camp(heavy) == "thunder_amulet":
			mk_only += 1
	eq(mk_only, 0, "大法师的抽样里没有雷霆护符（山丘之王专属，200 次）")


# ---------------------------------------------------------------------------
# 满了怎么办
# ---------------------------------------------------------------------------

## 物品栏放满 6 件：roll 直接返回 "gold"，真清一个普通营地钱加 40、地上没东西；
## 再清一个（抽不到任何装备）也是 40
func test_full_bag_converts_to_gold() -> void:
	var game = await _open_game()
	var loot = game.item_loot
	var hero = game.hero
	var wallet = game.wallet
	for key in ["amulet", "tome", "boots", "ring", "sapphire", "blade"]:
		ok(hero.items.add(key), "物品栏放进一件：%s" % key)
	eq(hero.items.used(), 6, "六格全满")
	var camp = World.spawn_camp("camp_normal_light", SPOT_LIGHT)
	await frames(1)
	eq(loot.roll_for_camp(camp), "gold", "物品栏满了：抽签直接是换成钱")
	var overflow_before: int = int(wallet.earned.get("item_overflow", 0))
	var killer = World.spawn_unit("hu_footman", game.ally_player(), camp.global_position + Vector2(60, 0))
	await frames(2)
	for g in camp.guards.duplicate():
		g.take_damage(99999.0, killer, "spell", true)
	await frames(2)
	ok(camp.is_captured, "普通营地清掉了")
	eq(int(wallet.earned.get("item_overflow", 0)), overflow_before + 40, "满了换成钱：item_overflow 进了 40")
	eq(loot.ground_items().size(), 0, "地上没有东西")
	var drop_line := _capture_line(_last_capture())
	ok(not drop_line.is_empty() and String(drop_line.get("text", "")).contains("换成 40 金"),
		"清营卡里写换成 40 金：%s" % str(drop_line))
	# 再清一个：还是 40（六件过渡装备全在身上，轻营的候选全空了）
	overflow_before = int(wallet.earned.get("item_overflow", 0))
	var camp2 = World.spawn_camp("camp_normal_light", SPOT_MEDIUM)
	await frames(1)
	var killer2 = World.spawn_unit("hu_footman", game.ally_player(), camp2.global_position + Vector2(60, 0))
	await frames(2)
	for g in camp2.guards.duplicate():
		g.take_damage(99999.0, killer2, "spell", true)
	await frames(2)
	ok(camp2.is_captured, "第二个营地清掉了")
	eq(int(wallet.earned.get("item_overflow", 0)), overflow_before + 40, "候选全空也是 40")
	eq(loot.ground_items().size(), 0, "地上还是没有东西")


# ---------------------------------------------------------------------------
# 捡
# ---------------------------------------------------------------------------

## 地上一件、英雄在 50 像素内：进了物品栏、地上的节点没了、有一张 item_pickup；
## 80 像素外（pickup_radius 56 的圈外）等一会儿它还在
func test_pickup() -> void:
	var game = await _open_game()
	var loot = game.item_loot
	var hero = game.hero
	var node = loot.drop("amulet", hero.global_position + Vector2(40, 0))
	await seconds(0.5)
	ok(hero.items.has_item("amulet"), "英雄捡起了力量护符")
	eq(loot.ground_items().size(), 0, "地上没有东西了")
	await frames(2)
	ok(not is_instance_valid(node), "地上的节点释放了")
	eq(_pickups.size(), 1, "发了一张拾取战报")
	if _pickups.size() >= 1:
		var payload: Dictionary = _pickups[0]
		eq(String(payload.get("title", "")), "拾取 力量护符", "标题是'拾取 力量护符'")
		eq(String(payload.get("source_id", "")), "item_pickup:amulet:1", "来源是稳定的 item_pickup:amulet:1")
		eq(String(payload.get("kind", "")), "item_pickup", "kind 是 item_pickup")
		var lines: Array = payload.get("lines", [])
		eq(lines.size(), 1, "卡上只有一行")
		if lines.size() == 1:
			eq(String(lines[0].get("audience", "")), "hero", "受众是英雄")
			eq(String(lines[0].get("label", "")), "装备", "项目是装备")
			eq(String(lines[0].get("text", "")), "力量 +6", "文字是装备说明")
		near((payload.get("world_pos") as Vector2).distance_to(hero.global_position), 0.0, 0.5, "world_pos 是英雄位置")
	# 圈外的不捡
	var far = loot.drop("tome", hero.global_position + Vector2(80, 0))
	await seconds(1.0)
	eq(loot.ground_items().size(), 1, "80 像素外的还在地上")
	if loot.ground_items().size() == 1:
		eq(String(loot.ground_items()[0]["key"]), "tome", "地上的还是智慧之书")
	ok(not hero.items.has_item("tome"), "智慧之书没进物品栏")
	ok(is_instance_valid(far), "圈外的节点没被释放")


# ---------------------------------------------------------------------------
# 敌方清营
# ---------------------------------------------------------------------------

## 敌方单位当击杀者真清一次：地上没东西、卡里没有"掉落"行、钱包没进金币；
## 直接再发一次奖励信号（captured_by 还是敌方）也不加行
func test_enemy_capture_no_drop() -> void:
	var game = await _open_game()
	var loot = game.item_loot
	var camp = World.spawn_camp("camp_normal_light", SPOT_LIGHT)
	await frames(1)
	var foe = World.spawn_unit("or_grunt", game.side("enemy")["player"], camp.global_position + Vector2(60, 0))
	await frames(2)
	for g in camp.guards.duplicate():
		g.take_damage(99999.0, foe, "spell", true)
	await frames(2)
	ok(camp.is_captured, "敌方清掉了营地")
	eq(camp.captured_by, game.side("enemy")["player"], "归属是敌方")
	eq(loot.ground_items().size(), 0, "地上没有东西")
	eq(String(_last_capture().get("source_id", "")), camp.feedback_source_id(), "卡来自这个营地")
	ok(_capture_line(_last_capture()).is_empty(), "清营卡里没有'掉落'一行")
	eq(int(game.wallet.earned.get("item_overflow", 0)), 0, "钱包没进换钱的金币")
	var lines: Array = []
	EventBus.camp_capture_rewards.emit(camp, lines)
	eq(lines.size(), 0, "敌方清营再发一次信号也不加行")


# ---------------------------------------------------------------------------
# 结束
# ---------------------------------------------------------------------------

## 地上放三件以后 finish_match()：地上的节点全没了、ground_items 是空的、发一次 changed
func test_finish_match() -> void:
	var game = await _open_game()
	var loot = game.item_loot
	var changed_count := [0]          # 数组当计数器：lambda 里的 int 是按值捕获的，改不到外面
	listen(loot.changed, func() -> void: changed_count[0] += 1)
	var nodes: Array = []
	nodes.append(loot.drop("amulet", Vector2(600, 600)))
	nodes.append(loot.drop("speed_boots", Vector2(640, 600)))
	nodes.append(loot.drop("frost_staff", Vector2(680, 600)))
	await frames(2)
	eq(loot.ground_items().size(), 3, "地上有三件")
	var changed_before: int = changed_count[0]
	loot.finish_match()
	await frames(2)
	eq(loot.ground_items().size(), 0, "地上清空了")
	for node in nodes:
		ok(not is_instance_valid(node), "地上的节点释放了")
	eq(changed_count[0] - changed_before, 1, "finish_match 发了一次 changed")
	ok(not loot.is_physics_processing(), "物理处理停了")
