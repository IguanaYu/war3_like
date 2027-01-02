extends "res://tests/support/test_case.gd"
## V4-07 第一块验收：中立建筑的“威名”——数据和经验等级的计算。规格：docs/plans/v4/07_中立建筑升级.md 第 3、4 节。
##   数据：constants.json 的 neutral_progress 三个数、校验的三种坏数据、调数值路径（立刻生效）；
##   经验和等级：空图上自己造营、自己清——友军清营涨营地的 xp、拨表每分钟涨 20、敌方清的不算；
##   2 / 3 级的门槛、next_level_need、调数值改了门槛等级跟着变（每次现算、不抄状态）。
## 不开 main.tscn：假关卡（只有 ally_player）+ 真的 Shops 节点，照 v5_04 的 FakeGame 办法；
## 时间直接拨 GameClock.now（照 v3_19 的写法）。造营照 v5_04（World.spawn_camp）、清营照 v3_05（圈内步兵结算）。

const ShopsScript := preload("res://scripts/systems/shops.gd")

const MAP := Rect2(0, 0, 2400, 1600)
const TEST_SAVE := "user://test_v4_07_neutral_save.json"
## 四座普通轻营的位置（camp_normal_light，清营经验各 140，总和 560：2 级门槛 140、3 级 336）
const CAMP_SPOTS := [Vector2(600, 400), Vector2(1800, 400), Vector2(600, 1200), Vector2(1800, 1200)]

var ally: PlayerState = null
var enemy: PlayerState = null
var _tuning
var _registry
var _save_path: String = ""
var _fake: Node = null
var shops = null


## shops 需要的假关卡：只有队伍玩家这一个方法。后面几块要什么再补什么
class FakeGame extends Node:
	var ally: PlayerState = null
	var hero = null              # 空图上没有英雄；shops._hero_pos() 要读它，不给会报 invalid get

	func ally_player():
		return ally


func setup() -> void:
	World.reset()
	GameClock.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 47
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	_tuning = tree.root.get_node("Tuning")
	_registry = tree.root.get_node("DataRegistry")
	_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()


func teardown() -> void:
	super.teardown()
	tree.paused = false
	_close_shops()
	_tuning.reset_all()
	_registry.reload_all()
	World.reset()
	GameClock.reset()
	SaveData.file_path = _save_path
	SaveData.load_data()


func _close_shops() -> void:
	if shops != null and is_instance_valid(shops):
		shops.free()
	shops = null
	if _fake != null and is_instance_valid(_fake):
		_fake.free()
	_fake = null


## 重开一段：世界、时钟、路径网格都还原（后面一段另造营，别搅进前一段的总和里）
func _fresh_world() -> void:
	_close_shops()
	World.reset()
	GameClock.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 47


## 空图上挂假关卡和真的 Shops（照 v5_04 的 FakeGame 办法；configure 会连 EventBus 的信号）
func _open_shops() -> void:
	_close_shops()
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	_fake = FakeGame.new()
	_fake.ally = ally
	shops = ShopsScript.new()
	shops.configure(_fake)
	tree.root.add_child(_fake)
	tree.root.add_child(shops)


## 造 n 座普通轻营（照 v5_04 的 World.spawn_camp），返回营地清单
func _make_camps(n: int) -> Array:
	var camps: Array = []
	for i in n:
		camps.append(World.spawn_camp("camp_normal_light", CAMP_SPOTS[i]))
	await frames(2)   # 守卫进场
	return camps


## 用一方的一个步兵当击杀者清掉一个营地（照 v3_05 的写法：人站在营地圈里，圈外守卫挡伤害）
func _clear_camp(camp, player) -> void:
	var killer = World.spawn_unit("hu_footman", player, camp.global_position + Vector2(60, 0))
	await frames(2)
	for g in camp.guards.duplicate():
		if is_instance_valid(g):
			g.take_damage(99999.0, killer, "spell", true)
	await frames(2)
	ok(bool(camp.is_captured), "营地清掉了（%s 清的）" % ("友军" if player == ally else "敌方"))


func _has_line(problems, fragment: String) -> bool:
	for line in problems:
		if String(line).contains(fragment):
			return true
	return false


## 数据：三个数读进来了；越界、顺序和类型错误都点名；正常数据查不出问题；调数值路径立刻生效
func test_neutral_progress_data_and_validation() -> void:
	near(float(DataRegistry.const_value("neutral_progress.level2_at", 0.0)), 0.25, 0.0001, "2 级门槛是全图的两成半")
	near(float(DataRegistry.const_value("neutral_progress.level3_at", 0.0)), 0.6, 0.0001, "3 级门槛是全图的六成")
	eq(int(DataRegistry.const_value("neutral_progress.per_minute", 0)), 20, "每分钟自动涨 20")
	# 校验：正常数据查不出问题；坏数据都被点名
	var doc: Dictionary = (DataRegistry.constants.get("neutral_progress", {}) as Dictionary).duplicate(true)
	eq(Array(DataRegistry.validate_neutral_progress(doc)), [], "正常数据查不出问题")
	var bad: Dictionary = doc.duplicate(true)
	bad["level2_at"] = 1.5
	var problems: Array = DataRegistry.validate_neutral_progress(bad)
	ok(problems.size() >= 1, "比例超过 1 查出来了")
	ok(_has_line(problems, "neutral_progress.level2_at"), "单独指出 2 级的比例越界：%s" % str(problems))
	bad = doc.duplicate(true)
	bad["level3_at"] = 1.1
	ok(_has_line(DataRegistry.validate_neutral_progress(bad), "neutral_progress.level3_at"), "3 级的比例也不能大于 1")
	for field in ["level2_at", "level3_at", "per_minute"]:
		bad = doc.duplicate(true)
		bad[field] = "abc"
		ok(_has_line(DataRegistry.validate_neutral_progress(bad), "neutral_progress." + field), "拒绝非数字的 " + field)
	bad = doc.duplicate(true)
	bad["level3_at"] = 0.2
	problems = DataRegistry.validate_neutral_progress(bad)
	ok(problems.size() >= 1, "3 级的门槛不比 2 级大查出来了")
	ok(_has_line(problems, "level3_at"), "点名 level3_at：%s" % str(problems))
	bad = doc.duplicate(true)
	bad["per_minute"] = -5
	problems = DataRegistry.validate_neutral_progress(bad)
	ok(problems.size() >= 1, "per_minute 是负的查出来了")
	ok(_has_line(problems, "per_minute"), "点名 per_minute：%s" % str(problems))
	# 调数值页面能改到（立刻生效，落到数据表；改回默认）
	ok(_tuning.has_path("constants.neutral_progress.level2_at"), "目录里登记过 level2_at")
	ok(_tuning.has_path("constants.neutral_progress.level3_at"), "目录里登记过 level3_at")
	ok(_tuning.has_path("constants.neutral_progress.per_minute"), "目录里登记过 per_minute")
	ok(bool(_tuning.set_value("constants.neutral_progress.level3_at", 0.9, false)["ok"]), "改 level3_at")
	near(float(DataRegistry.const_value("neutral_progress.level3_at", 0.0)), 0.9, 0.0001, "落到数据表")
	_tuning.reset_value("constants.neutral_progress.level3_at", false)
	near(float(DataRegistry.const_value("neutral_progress.level3_at", 0.0)), 0.6, 0.0001, "恢复默认回到 0.6")


## 经验和等级：空图上 4 座轻营（总和 560：2 级 140、3 级 336）。
## 没清是 1 级、经验 0；拨到 61 秒是 20（每分钟 20）；友军清一座 +140 到 2 级、还差 196；
## 清到三座（420 + 20）到 3 级、还差 -1；调数值把 3 级门槛改到 0.9 以后回到 2 级（每次现算）
func test_xp_and_level_math() -> void:
	_fresh_world()
	_open_shops()
	var camps: Array = await _make_camps(4)
	# 没清、时间 0：1 级、0 经验
	eq(shops.neutral_level(), 1, "没清任何营地是 1 级")
	near(shops.neutral_xp(), 0.0, 0.001, "经验是 0")
	# 拨到 61 秒：过了一整个分钟，自动涨 20
	GameClock.now = 61.0
	near(shops.neutral_xp(), 20.0, 0.001, "61 秒时自动涨了 20")
	# 把表拨回去，账干净：友军清一座 +140，到 2 级，还差 196 到 3 级
	GameClock.now = 0.0
	await _clear_camp(camps[0], ally)
	near(shops.neutral_xp(), 140.0, 0.001, "友军清一座涨它的 140")
	eq(shops.neutral_level(), 2, "140 达到 2 级门槛（560 的两成半）")
	eq(String(shops.level_tier()), "medium", "2 级对应中档")
	eq(shops.next_level_need(), 196, "到 3 级还差 336 - 140 = 196")
	# 敌方清掉的不算（另造一座给敌方清，别搅进 560 里）：另开一段
	_fresh_world()
	_open_shops()
	camps = await _make_camps(2)
	await _clear_camp(camps[0], enemy)
	ok(camps[0].captured_by == enemy, "这座是敌方清掉的（前置）")
	await _clear_camp(camps[1], ally)
	near(shops.neutral_xp(), 140.0, 0.001, "敌方清的那座的 140 不算（两座里只有友军那座）")
	eq(shops.neutral_level(), 2, "两座总和 280 的两成半是 70，友军那座 140 够 2 级")
	# 回到主段：清到三座（420 + 20 的自动涨）到 3 级，还差 -1
	_fresh_world()
	_open_shops()
	camps = await _make_camps(4)
	GameClock.now = 61.0
	await _clear_camp(camps[0], ally)
	await _clear_camp(camps[1], ally)
	await _clear_camp(camps[2], ally)
	near(shops.neutral_xp(), 440.0, 0.001, "三座 420 + 每分钟 20 = 440")
	eq(shops.neutral_level(), 3, "440 过了 3 级门槛（560 的六成 336）")
	eq(String(shops.level_tier()), "heavy", "3 级对应重档")
	eq(shops.next_level_need(), -1, "已是最高级，返回 -1")
	# 调数值把 3 级门槛改成 0.9：440 不够 504，回到 2 级（每次现算，不抄状态）
	ok(bool(_tuning.set_value("constants.neutral_progress.level3_at", 0.9, false)["ok"]), "把 3 级门槛改成 0.9")
	eq(shops.neutral_level(), 2, "门槛改了等级跟着变：回到 2 级")
	_tuning.reset_value("constants.neutral_progress.level3_at", false)
	eq(shops.neutral_level(), 3, "恢复默认回到 3 级")


# ---------------------------------------------------------------------------
# 第 2 块：货架按等级、升级的反馈、存读档
# ---------------------------------------------------------------------------

const LevelSaveScript := preload("res://scripts/systems/level_save.gd")
const MAIN := preload("res://scenes/main.tscn")
const SAVE_LEVEL := "tutorial"
const MAIN_SAVE := "user://test_v4_07_level_save.json"
const MAIN_DIR := "user://test_v4_07_level/"

var game_inst = null                 # 开着的整关（货架和存读档那几条用）


## 开标准关（std_shop / std_merc / std_lab 三种商店营都有，照 v3_13 的办法）
func _open_level():
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
	game_inst = (MAIN as PackedScene).instantiate()
	game_inst.level_key = "standard"
	game_inst.round_seed_override = 13
	tree.root.add_child(game_inst)
	await frames(3)
	return game_inst


## 在整关里按实例 ID 找据点
func _main_camp(instance_id: String):
	for camp in World.camps:
		if is_instance_valid(camp) and String(camp.camp_instance_id) == instance_id:
			return camp
	return null


## 替英雄清掉整关里的一座营地（照 v3_13 的写法）
func _clear_main_camp(game: Node, instance_id: String) -> void:
	var camp = _main_camp(instance_id)
	ok(camp != null, "找到了 %s" % instance_id)
	if camp == null:
		return
	var killer = World.spawn_unit("hu_footman", game.ally_player(), camp.global_position + Vector2(60, 0))
	await frames(2)
	for g in camp.guards.duplicate():
		if is_instance_valid(g):
			g.take_damage(99999.0, killer, "spell", true)
	await frames(2)
	ok(bool(camp.is_captured), "%s 清掉了" % instance_id)


## 用调数值把威名拨到指定级（照规格“旧用例”那段的办法）：两个门槛都 1.0 是 1 级、
## level2_at 0.0 + level3_at 1.0 是 2 级、level3_at 0.0 是 3 级。用完由 reset_all 还原
func _set_level(level: int) -> void:
	match level:
		2:
			ok(bool(_tuning.set_value("constants.neutral_progress.level2_at", 0.0, false)["ok"]), "2 级：level2_at 调到 0")
			ok(bool(_tuning.set_value("constants.neutral_progress.level3_at", 1.0, false)["ok"]), "2 级：level3_at 调到 1")
		3:
			ok(bool(_tuning.set_value("constants.neutral_progress.level2_at", 0.0, false)["ok"]), "3 级：level2_at 调到 0")
			ok(bool(_tuning.set_value("constants.neutral_progress.level3_at", 0.0, false)["ok"]), "3 级：level3_at 调到 0")
		_:
			ok(bool(_tuning.set_value("constants.neutral_progress.level2_at", 1.0, false)["ok"]), "1 级：level2_at 调到 1")
			ok(bool(_tuning.set_value("constants.neutral_progress.level3_at", 1.0, false)["ok"]), "1 级：level3_at 调到 1")


func _shelf_ids(request: Dictionary) -> Array:
	var ids: Array = []
	for row in request["rows"]["buy"]:
		ids.append(String(row["id"]))
	return ids


## 某一级威名的雇佣兵候选 key（升序）：按 shops.json 的 mercenary.pool 过滤 min_level <= level（V4-08）
func _merc_pool_keys(level: int) -> Array:
	var keys: Array = []
	for entry in DataRegistry.get_shop("mercenary").get("pool", []):
		if entry is Dictionary and int(entry.get("min_level", 0)) <= level:
			keys.append(String(entry.get("key", "")))
	keys.sort()
	return keys


## 英雄商店按等级：1 级只有过渡装备（药水在最前面、书在最后）、买不了功能装备；
## 2 级多出功能装备；3 级多出大法师的两件流派装备（雷霆护符不列）、买得动了
func test_hero_shelf_follows_level() -> void:
	var game = await _open_level()
	shops = game.shops
	var hero = game.hero
	await _clear_main_camp(game, "std_shop")
	game.wallet.gold = 2000
	_set_level(1)
	eq(shops.neutral_level(), 1, "调数值拨到 1 级（前置）")
	var request: Dictionary = shops.hero_shop_request()
	var ids := _shelf_ids(request)
	ok(ids.has("amulet") and ids.has("blade"), "1 级货架上有过渡装备")
	ok(not ids.has("speed_boots"), "1 级没有功能装备")
	ok(ids.has("potion_heal") and ids.has("potion_mana"), "药水一直都在")
	eq(ids.find("potion_heal"), 0, "药水排在最前面")
	eq(String(ids[ids.size() - 1]), "book_point", "书排在最后")
	eq(int(request["level"]), 1, "请求里带着等级")
	ok(String(request["level_tip"]).contains("再"), "提示里写着还差多少：%s" % String(request["level_tip"]))
	ok(not shops.buy("speed_boots"), "1 级买不了功能装备")
	# 2 级：多出功能装备
	_set_level(2)
	eq(shops.neutral_level(), 2, "调数值拨到 2 级（前置）")
	ids = _shelf_ids(shops.hero_shop_request())
	ok(ids.has("speed_boots"), "2 级货架上有了功能装备")
	# 3 级：大法师的两件流派装备（雷霆护符不列）、买得动功能装备
	_set_level(3)
	eq(shops.neutral_level(), 3, "调数值拨到 3 级（前置）")
	request = shops.hero_shop_request()
	ids = _shelf_ids(request)
	ok(ids.has("summon_amulet") and ids.has("frost_staff"), "3 级有大法师的两件流派装备")
	ok(not ids.has("thunder_amulet"), "雷霆护符是山丘之王的，大法师的货架不列")
	eq(String(request["level_tip"]), "威名：现在 3 级，已是最高级", "满级的提示")
	ok(shops.buy("speed_boots"), "3 级能买功能装备")
	ok(hero.items.has_item("speed_boots"), "买到了（前置确认）")
	_tuning.reset_all()
	game_inst.free()
	game_inst = null
	shops = null


## 雇佣兵和实验室按等级：雇佣兵候选 1 级 3 种、2 级 6 种、3 级 8 种（V4-08）；
## 升级不改当前已经开出的两行（货物、余量、换批时刻都不变），下批才按新池抽；
## 实验室 1 级轻档、2 级多中档、3 级五类 18 张全有
func test_merc_and_lab_shelf_follows_level() -> void:
	var game = await _open_level()
	shops = game.shops
	await _clear_main_camp(game, "std_merc")
	await _clear_main_camp(game, "std_lab")
	game.wallet.gold = 2000
	_set_level(1)
	eq(shops.neutral_level(), 1, "调数值拨到 1 级（前置）")
	# 候选池：1 级 3 种、2 级 6 种、3 级 8 种
	eq(_merc_pool_keys(1), ["footman", "kobold", "rifleman"], "1 级候选 3 种")
	eq(_merc_pool_keys(2), ["footman", "gnoll_warden", "knight", "kobold", "priest", "rifleman"], "2 级候选 6 种")
	eq(_merc_pool_keys(3).size(), 8, "3 级候选 8 种")
	eq(shops._merc_candidates(1).size(), 3, "抽取用的候选 1 级是 3 种")
	eq(shops._merc_candidates(2).size(), 6, "抽取用的候选 2 级是 6 种")
	eq(shops._merc_candidates(3).size(), 8, "抽取用的候选 3 级是 8 种")
	var lab_ids := _shelf_ids(shops.lab_request())
	for key in ["kobold_barracks", "recruiting_post", "extra_workers_2"]:
		ok(lab_ids.has(key), "1 级实验室有轻档科技 %s" % key)
	for key in ["field_infirmary", "armory", "gather_10"]:
		ok(not lab_ids.has(key), "1 级实验室没有中档科技 %s" % key)
	ok(not shops.buy_tech("armory"), "1 级买不了中档的科技")
	# 记下 1 级时开着的那两行（清营时已经开出首批）
	var request: Dictionary = shops.mercenary_request()
	eq(int(request["batch"]), 1, "首批是第 1 批")
	var stock_before: Array = request["rows"]["buy"].duplicate(true)
	var footer_before := String(request["footer_text"])
	# 2 级：候选多出牧师、豺狼人卫兵、骑士；实验室多中档科技；当前两行不变
	_set_level(2)
	eq(shops.neutral_level(), 2, "拨到 2 级（前置）")
	request = shops.mercenary_request()
	eq(request["rows"]["buy"], stock_before, "升到 2 级：当前两行（货物、余量、单价）不变")
	eq(String(request["footer_text"]), footer_before, "升到 2 级：换批截止时刻不变")
	eq(int(request["batch"]), 1, "升到 2 级：不额外换批")
	lab_ids = _shelf_ids(shops.lab_request())
	ok(lab_ids.has("armory"), "2 级有了中档科技")
	ok(not lab_ids.has("siege_workshop"), "2 级还没有重档科技")
	# 3 级：候选 8 种；实验室五类 18 张全有；当前两行仍不变；下批才用新池
	_set_level(3)
	eq(shops.neutral_level(), 3, "拨到 3 级（前置）")
	request = shops.mercenary_request()
	eq(request["rows"]["buy"], stock_before, "升到 3 级：当前两行仍不变")
	eq(int(request["batch"]), 1, "升到 3 级：仍不额外换批")
	lab_ids = _shelf_ids(shops.lab_request())
	ok(lab_ids.has("siege_workshop"), "3 级有了重档科技")
	eq(lab_ids.size(), 18, "3 级五类的 18 张全在货架上")
	GameClock.now += 121.0
	request = shops.mercenary_request()
	eq(int(request["batch"]), 2, "到期换成第 2 批")
	eq(request["rows"]["buy"].size(), 2, "新批还是两种现货")
	for row in request["rows"]["buy"]:
		ok(_merc_pool_keys(3).has(String(row["key"])), "下一批的 %s 在 3 级候选里" % String(row["key"]))
	_tuning.reset_all()
	game_inst.free()
	game_inst = null
	shops = null


## 升级的反馈：清营升到 2 级发一张卡（三行：没开门的写“开门以后卖：…”）、一条 alert、
## state_changed 一次；再清营没升级不发；光靠每分钟的自动涨到 2 级也发
func test_level_up_announces_once() -> void:
	_fresh_world()
	_open_shops()
	var camps: Array = await _make_camps(4)
	var cards: Array = []
	var alerts: Array = []
	var changes: Array = []
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void:
		if String(payload.get("kind", "")) == "neutral_level_up":
			cards.append(payload))
	listen(EventBus.alert, func(message: String, _pos: Vector2) -> void: alerts.append(String(message)))
	# state_changed 是这一局对象上的信号：手动连、段末手动断（shops 会被 _fresh_world 释放，
	# 留到 teardown 的 is_connected 会报错——v3_19 的教训）
	var on_change := func() -> void: changes.append(1)
	shops.state_changed.connect(on_change)
	eq(shops.neutral_level(), 1, "开局 1 级（前置）")
	# 清一座：140 达到 2 级门槛，清营那一帧就发
	await _clear_camp(camps[0], ally)
	eq(cards.size(), 1, "升到 2 级发了一张卡")
	if cards.size() == 1:
		var card: Dictionary = cards[0]
		eq(String(card["title"]), "威名升到 2 级", "卡的标题")
		eq(String(card["source_id"]), "neutral_level:2", "卡的来源")
		var lines: Array = card["lines"]
		eq(lines.size(), 3, "卡里三家各一行")
		if lines.size() == 3:
			eq(String(lines[0]["label"]), "英雄商店", "第一行是英雄商店")
			eq(String(lines[0]["text"]), "开门以后卖：功能装备", "没开门的写开门以后卖")
			eq(String(lines[1]["text"]), "开门后可能来牧师、豺狼人卫兵、骑士", "雇佣兵那行（V4-08：只说可能来）")
			eq(String(lines[2]["text"]), "开门以后卖：中档的科技", "实验室那行")
	eq(alerts.size(), 1, "发了一条提示")
	if alerts.size() == 1:
		eq(alerts[0], "威名升到 2 级：中立建筑的货更全了（右下角）", "提示的文字")
	eq(changes.size(), 1, "state_changed 发了一次")
	# 再清一座（280 还没到 336）：不升级，什么都不发
	var before_cards: int = cards.size()
	await _clear_camp(camps[1], ally)
	eq(shops.neutral_level(), 2, "还是 2 级（前置）")
	eq(cards.size(), before_cards, "没升级就没有新卡")
	eq(alerts.size(), 1, "没有新提示")
	eq(changes.size(), 1, "没有新通知")
	shops.state_changed.disconnect(on_change)   # 释放它以前断开（下一段 _fresh_world 会 free）
	# 光靠每分钟的自动涨到 2 级也发：重开一段（重置以后是 1 级），把表拨到 500 秒（8 分钟 160 经验）
	_fresh_world()
	_open_shops()
	camps = await _make_camps(4)
	var cards_before: int = cards.size()
	eq(shops.neutral_level(), 1, "重开一段回到 1 级（前置）")
	GameClock.now = 500.0
	await frames(3)
	eq(shops.neutral_level(), 2, "500 秒的自动经验（8 × 20 = 160）过了 2 级门槛")
	eq(cards.size(), cards_before + 1, "自动涨上来的升级也发了一张卡")
	if cards.size() > cards_before:
		eq(String(cards.back()["source_id"]), "neutral_level:2", "来源还是 neutral_level:2")


## 存读档：2 级时存了再读，等级还是 2（从营地和时间现算）、不发“威名升级”卡；
## 把存档里的 shops 段删掉再读（模拟缺少可选字段的档）也一样
func test_save_and_load_keeps_level_quiet() -> void:
	var save_path: String = SaveData.file_path
	SaveData.file_path = MAIN_SAVE
	SaveData.reset()
	var old_dir: String = LevelSaveScript.dir
	LevelSaveScript.dir = MAIN_DIR
	DirAccess.make_dir_recursive_absolute(MAIN_DIR)
	LevelSaveScript.erase(SAVE_LEVEL)
	# 开教学关，替英雄清两座营（各 140，280 >= 2 级门槛 255）
	var game = (MAIN as PackedScene).instantiate()
	game.level_key = SAVE_LEVEL
	game.round_seed_override = 7
	tree.root.add_child(game)
	await frames(3)
	await _clear_main_camp(game, "tutorial_shop")
	await _clear_main_camp(game, "tutorial_west")
	eq(game.shops.neutral_level(), 2, "清掉两座营到 2 级（前置）")
	# 从这里开始记卡：前面清营升到 2 级的那张（活着的一局里发的）不算在“读档发不发”的账里
	var cards: Array = []
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void:
		if String(payload.get("kind", "")) == "neutral_level_up":
			cards.append(payload))
	GameClock.now = 125.0
	var stock_before := _shelf_ids(game.shops.hero_shop_request())
	ok(stock_before.has("speed_boots") and not stock_before.has("frost_staff"), "存档前是 2 级货架")
	var state: Dictionary = LevelSaveScript.new().capture(game)
	ok(bool(state.has("shops")), "存档里有 shops 这一段（前置）")
	ok(LevelSaveScript.write(SAVE_LEVEL, state, "manual"), "档写到本地了")
	game.free()
	World.reset()
	GameClock.reset()
	# 读档：等级现算回来，不发卡
	game = (MAIN as PackedScene).instantiate()
	game.level_key = SAVE_LEVEL
	game.round_seed_override = 7
	game.saved_state = state
	tree.root.add_child(game)
	await frames(3)
	await seconds(2)   # 读档以后的每秒检查跑几轮
	eq(game.shops.neutral_level(), 2, "读档以后等级还是 2")
	eq(game.shops.neutral_xp(), 320.0, "清营和两整分钟的经验都恢复")
	eq(_shelf_ids(game.shops.hero_shop_request()), stock_before, "读档后货架一致")
	var loaded = _main_camp("tutorial_shop")
	ok(loaded.has_node("Flag") and loaded.get_node("Flag").z_index > loaded.get_node("Prop").z_index,
		"读档后屋顶仍在旗帜下面")
	eq(cards.size(), 0, "读档不发“威名升级”卡")
	game.free()
	World.reset()
	GameClock.reset()
	# 把 shops 段删掉再读，验证缺段时的兼容路径
	LevelSaveScript.erase(SAVE_LEVEL)
	state.erase("shops")
	ok(LevelSaveScript.write(SAVE_LEVEL, state, "manual"), "没有 shops 段的档写到本地了")
	game = (MAIN as PackedScene).instantiate()
	game.level_key = SAVE_LEVEL
	game.round_seed_override = 7
	game.saved_state = state
	tree.root.add_child(game)
	await frames(3)
	await seconds(2)
	eq(game.shops.neutral_level(), 2, "没有 shops 段：等级还是 2")
	eq(game.shops.neutral_xp(), 320.0, "清营和两整分钟的经验都恢复")
	eq(_shelf_ids(game.shops.hero_shop_request()), stock_before, "读档后货架一致")
	var partial = _main_camp("tutorial_shop")
	ok(partial.has_node("Flag") and partial.get_node("Flag").z_index > partial.get_node("Prop").z_index,
		"读档后屋顶仍在旗帜下面")
	eq(cards.size(), 0, "没有 shops 段：读档也不发卡")
	game.free()
	World.reset()
	GameClock.reset()
	LevelSaveScript.erase(SAVE_LEVEL)
	LevelSaveScript.dir = old_dir
	SaveData.file_path = save_path
	SaveData.load_data()


## 三家都开着门时升级：卡里三行都写“货更全了：…”（上面那条查的是没开门的“开门以后卖：…”）；
## 从 1 级一下拨到 3 级是跨两级，逐级各发一张（主对话审查时补的）
func test_level_up_card_for_open_shops() -> void:
	var game = await _open_level()
	shops = game.shops
	await _clear_main_camp(game, "std_shop")
	await _clear_main_camp(game, "std_merc")
	await _clear_main_camp(game, "std_lab")
	_set_level(1)
	eq(shops.neutral_level(), 1, "拨到 1 级（前置）")
	await frames(3)   # 让每秒的查先跑一轮，把上报的等级对齐到 1
	var cards: Array = []
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void:
		if String(payload.get("kind", "")) == "neutral_level_up":
			cards.append(payload))
	_set_level(3)   # 门槛归零：一下到 3 级，下一次每秒的查发现跨了两级
	await frames(75)   # 过 1 秒多一点
	eq(cards.size(), 2, "跨两级发了两张卡（2 级、3 级各一张）")
	for i in mini(cards.size(), 2):
		eq(String(cards[i]["source_id"]), "neutral_level:%d" % (i + 2), "第 %d 张是升到 %d 级" % [i + 1, i + 2])
		var lines: Array = cards[i]["lines"]
		if lines.size() == 3:
			eq(String(lines[0]["text"]), "货更全了：%s" % ("功能装备" if i == 0 else "流派装备"), "第 %d 张的英雄商店那行" % (i + 1))
			eq(String(lines[1]["text"]), "以后可能来%s" % ("牧师、豺狼人卫兵、骑士" if i == 0 else "食人魔、石头人"), "第 %d 张的雇佣兵那行" % (i + 1))
			eq(String(lines[2]["text"]), "货更全了：%s" % ("中档的科技" if i == 0 else "重档的科技"), "第 %d 张的实验室那行" % (i + 1))
	_tuning.reset_all()
	game_inst.free()
	game_inst = null
	shops = null
