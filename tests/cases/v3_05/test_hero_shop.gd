extends "res://tests/support/test_case.gd"
## V3-05 第一块：英雄商店的数据和逻辑（界面在下一块）。没开门、清掉开门并只报一次"解锁"、
## 现价和卖价、货架按档位和英雄过滤、买、买不成的原因、卖、满了先卖再买、
## 改了数据（调数值、商店折扣）行为跟着变、Tuning 的 shops 分支能落到 shops.json。

const TEST_SAVE := "user://test_v3_05_shop_save.json"

## 造营地用的空地（照 v3_04 的写法：field 地图东南角，避开了岩石、树、建筑和行军路线）
const SPOT_HEAVY := Vector2(2368, 1120)
const SPOT_SHOP_2 := Vector2(1824, 1680)

var game_inst = null
var _save_path: String
var _captures: Array = []          # 收到的 kind == "camp_capture" 战报
var _reports: Array = []           # 收到的 kind == "item_bought" / "item_sold" 战报
var _alerts: Array = []            # 收到的 EventBus.alert 的文字


func setup() -> void:
	World.reset()
	PathGrid.setup(Rect2(0, 0, 2560, 1920))
	World.rng.seed = 29
	tree.paused = false
	# 无头模式下窗口默认不是 1280 x 720，界面按错的尺寸排版
	tree.root.size = Vector2i(1280, 720)
	_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()
	_captures = []
	_reports = []
	_alerts = []
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void:
		var kind := String(payload.get("kind", ""))
		if kind == "camp_capture":
			_captures.append(payload)
		elif kind == "item_bought" or kind == "item_sold":
			_reports.append(payload))
	listen(EventBus.alert, func(message: String, _world_pos: Vector2) -> void:
		_alerts.append(message))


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


func _open_game(hero_key: String = ""):
	game_inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game_inst.level_key = "tutorial"
	game_inst.round_seed_override = 7
	if hero_key != "":
		game_inst.hero_key = hero_key
	tree.root.add_child(game_inst)
	await frames(3)
	return game_inst


## 在关卡里按实例 ID 找据点
func _camp_of(instance_id: String):
	for camp in World.camps:
		if is_instance_valid(camp) and String(camp.camp_instance_id) == instance_id:
			return camp
	return null


## 用一个友军步兵当击杀者清掉一个营地（替英雄清营：人要站在营地圈里，圈外守卫挡伤害）
func _clear_camp(camp) -> void:
	var killer = World.spawn_unit("hu_footman", game_inst.ally_player(), camp.global_position + Vector2(60, 0))
	await frames(2)
	for g in camp.guards.duplicate():
		g.take_damage(99999.0, killer, "spell", true)
	await frames(2)


## 清掉教学关的英雄商店营（camp_shop_medium · 中档，实例 ID tutorial_shop）
func _clear_shop() -> void:
	var camp = _camp_of("tutorial_shop")
	ok(camp != null, "教学关有 tutorial_shop（英雄商店·中档）")
	if camp == null:
		return
	await _clear_camp(camp)


## 清营卡里某一项的那一行；没有返回 {}
func _line_of(payload: Dictionary, label: String) -> Dictionary:
	for line in payload.get("lines", []):
		if String(line.get("label", "")) == label:
			return line
	return {}


## 清营卡的总数里挑出最新的一张
func _last_capture() -> Dictionary:
	if _captures.is_empty():
		return {}
	return _captures[_captures.size() - 1]


## alert 里写着"可以用了"的条数
func _unlock_alert_count() -> int:
	var count := 0
	for message in _alerts:
		if String(message).contains("可以用了"):
			count += 1
	return count


## 商店请求里某一页、某个 id 的那一行；没有返回 {}
func _row_of(request: Dictionary, tab: String, id: String) -> Dictionary:
	for row in request["rows"][tab]:
		if String(row["id"]) == id:
			return row
	return {}


## "买"页里的装备 key 清单
func _stock_keys(shops) -> Array:
	var keys: Array = []
	for row in shops.hero_shop_request()["rows"]["buy"]:
		keys.append(String(row["id"]))
	return keys


# ---------------------------------------------------------------------------
# 没开门
# ---------------------------------------------------------------------------

## 没清商店：没开门、没有档位、买不了、"买"的行是空的；标题 / 页签 / 页脚 / 金币照给
func test_locked_by_default() -> void:
	var game = await _open_game()
	var shops = game.shops
	ok(shops != null and is_instance_valid(shops), "main.shops 建好了")
	eq(shops.is_open("hero_shop"), false, "没清商店：没开门")
	eq(shops.best_tier("hero_shop"), "", "没清商店：没有档位")
	eq(shops.buy("amulet"), false, "没开门买不了")
	# 查看卡上"清掉后能干什么"那一行靠 handles 决定显不显示（13 起三家都做出来了）
	eq(shops.handles("hero_shop"), true, "英雄商店这一家做出来了")
	eq(shops.handles("mercenary"), true, "雇佣兵营地 13 起也做出来了")
	eq(shops.handles("lab"), true, "实验室 13 起也做出来了")
	var request: Dictionary = shops.hero_shop_request()
	eq(String(request.get("title", "")), "英雄商店", "标题是英雄商店")
	eq(request["rows"]["buy"], [], "没开门：'买'的行是空的")
	eq(request["rows"]["sell"], [], "物品栏是空的，'卖'的行也是空的")
	eq(request["tabs"].size(), 2, "两个页签：买装备 / 卖装备")
	eq(String(request["tabs"][0]["id"]), "buy", "第一个页签是买")
	eq(String(request["tabs"][1]["id"]), "sell", "第二个页签是卖")
	eq(String(request["footer_text"]), "卖装备拿回六成", "页脚跟着卖价比率走（0.6 → 六成）")
	eq(int(request["wallet"]), int(game.wallet.gold), "wallet 是现在的金币")


# ---------------------------------------------------------------------------
# 清掉商店
# ---------------------------------------------------------------------------

## 清掉 tutorial_shop：开门、档位是中档、清营卡里有"解锁"一行、发一条 alert；
## 只报一次：再清一个同类型据点不再报（行、alert、state_changed 都不再因为解锁发）
func test_unlock_and_report_once() -> void:
	var game = await _open_game()
	var shops = game.shops
	var camp = _camp_of("tutorial_shop")
	ok(camp != null, "教学关有 tutorial_shop（英雄商店·中档）")
	if camp == null:
		return
	eq(String(camp.camp_type), "hero_shop", "它是英雄商店类型的据点")
	eq(String(camp.tier), "medium", "它是中档")
	var changes := [0]             # 数组当计数器：lambda 里的 int 是按值捕获的，改不到外面
	listen(shops.state_changed, func() -> void: changes[0] += 1)
	await _clear_camp(camp)
	ok(camp.is_captured, "商店营清掉了")
	eq(camp.captured_by, game.ally_player(), "归属是友军")
	eq(shops.is_open("hero_shop"), true, "清掉商店：开门了")
	eq(shops.best_tier("hero_shop"), "medium", "开门的档位是中档")
	var unlock := _line_of(_last_capture(), "解锁")
	ok(not unlock.is_empty(), "清营卡里有'解锁'一行")
	if not unlock.is_empty():
		eq(String(unlock.get("audience", "")), "hero", "受众是英雄")
		eq(String(unlock.get("text", "")), "英雄商店可以用了（右下角）", "解锁行写商店名")
	ok(changes[0] >= 1, "开门时发了 state_changed（%d 次）" % changes[0])
	eq(_unlock_alert_count(), 1, "发了一条 alert")
	if _unlock_alert_count() == 1:
		var message := ""
		for item in _alerts:
			if String(item).contains("可以用了"):
				message = String(item)
		eq(message, "英雄商店可以用了（右下角）", "alert 就是同一句话")
	# 只报一次：再造一个同类型的营地清掉
	var camp2 = World.spawn_camp("camp_shop_medium", SPOT_SHOP_2)
	await frames(1)
	var captures_before: int = _captures.size()
	await _clear_camp(camp2)
	ok(camp2.is_captured, "第二个商店营清掉了")
	eq(_captures.size() - captures_before, 1, "第二个商店也发了一张清营卡")
	var second: Dictionary = _last_capture()
	eq(String(second.get("source_id", "")), camp2.feedback_source_id(), "卡来自第二个商店营")
	ok(_line_of(second, "解锁").is_empty(), "同类型再清不再报'解锁'")
	eq(_unlock_alert_count(), 1, "alert 还是只有一条")
	# 直接再发一次奖励信号也不加行、不发 state_changed（钱包 / 掉落会照常响应，这里只查解锁）
	var lines: Array = []
	var direct_before: int = changes[0]
	EventBus.camp_capture_rewards.emit(camp2, lines)
	ok(_line_of({"lines": lines}, "解锁").is_empty(), "再发一次奖励信号也不加'解锁'行")
	eq(changes[0] - direct_before, 0, "再发一次奖励信号也不发 state_changed")


# ---------------------------------------------------------------------------
# 价钱
# ---------------------------------------------------------------------------

## 现价是底表价钱（折扣 1.0）；卖价 = 现价 × 0.6 向下取整到 10：
## 60 → 30、150 → 90、180 → 100、340 → 200、400 → 240
func test_prices() -> void:
	var game = await _open_game()
	var shops = game.shops
	eq(shops.price_of("amulet"), 60, "力量护符现价 60")
	eq(shops.sell_price("amulet"), 30, "卖价：60 → 30")
	eq(shops.sell_price("regen_ring"), 90, "卖价：150 → 90")
	eq(shops.sell_price("speed_boots"), 100, "卖价：180 → 100")
	eq(shops.sell_price("thunder_amulet"), 200, "卖价：340 → 200")
	eq(shops.sell_price("summon_amulet"), 240, "卖价：400 → 240")
	eq(shops.sell_price("nosuch"), 0, "没有的装备卖价是 0")


# ---------------------------------------------------------------------------
# 货架
# ---------------------------------------------------------------------------

## 中档货架没有三件流派装备；开一家重档商店以后有大法师的两件、没有山丘之王的雷霆护符；
## 局外装备着的淬毒之刃也进货（V4-05 起同一件可以再买）；货架按现价从便宜到贵排。
## 药水（V4-06）两档货架都有，它单独一块排在货架最前面（装备前面），不参与装备的排序
func test_stock_rows() -> void:
	var game = await _open_game()
	var shops = game.shops
	await _clear_shop()
	var keys := _stock_keys(shops)
	for key in ["summon_amulet", "frost_staff", "thunder_amulet"]:
		ok(not keys.has(key), "中档货架没有流派装备：%s" % key)
	ok(keys.has("amulet"), "中档货架有过渡装备：力量护符")
	ok(keys.has("potion_heal") and keys.has("potion_mana"), "中档货架有药水（V4-06：不受货架档位限制）")
	# 开一家重档商店：三档都卖，货架升到 heavy
	var heavy = World.spawn_camp("camp_shop_heavy", SPOT_HEAVY)
	await frames(1)
	await _clear_camp(heavy)
	eq(shops.best_tier("hero_shop"), "heavy", "重档开门后货架升到 heavy")
	# V4-07：货架改看中立建筑的等级，清掉重档商店营不再直接三档全卖——
	# best_tier 的断言留着（它还管开没开门），货架用调数值把威名拨到 3 级
	tree.root.get_node("Tuning").set_value("constants.neutral_progress.level2_at", 0.0, false)
	tree.root.get_node("Tuning").set_value("constants.neutral_progress.level3_at", 0.0, false)
	keys = _stock_keys(shops)
	ok(keys.has("summon_amulet") and keys.has("frost_staff"), "重档货架有大法师的两件流派装备")
	ok(not keys.has("thunder_amulet"), "大法师的货架没有雷霆护符（山丘之王专属）")
	ok(keys.has("potion_heal") and keys.has("potion_mana"), "重档货架也有药水（V4-06）")
	# 局外装备着的淬毒之刃也进货（V4-05 起同一件可以再买一件；以前是不进货的）
	SaveData.equipped = ["blade"]
	ok(_stock_keys(shops).has("blade"), "局外装备着的淬毒之刃也在货架上（V4-05）")
	SaveData.equipped = []
	# 行的内容和排序
	var request: Dictionary = shops.hero_shop_request()
	var amulet := _row_of(request, "buy", "amulet")
	ok(not amulet.is_empty(), "货架上列出了力量护符")
	if not amulet.is_empty():
		eq(String(amulet["tag"]), "过渡", "档位标签是过渡")
		eq(String(amulet["price_text"]), "60 金", "价钱文字是 60 金")
		eq(String(amulet["action_label"]), "买", "按钮文字是买")
	var prices: Array = []
	for row in request["rows"]["buy"]:
		var row_id := String(row["id"])
		if row_id.begins_with("book_"):
			continue    # 升级书（V3-14）钉在货架最后，不按价钱参与排序
		if game.hero.items.is_consumable(row_id):
			continue    # 药水（V4-06）单独一块排在货架最前面，也不参与装备的排序
		prices.append(shops.price_of(row_id))
	var sorted := prices.duplicate()
	sorted.sort()
	eq(prices, sorted, "货架的装备按现价从便宜到贵排")
	if prices.size() > 0:
		# 货架最前面是两种药水（V4-06），药水后面第一行是最便宜的装备
		var ids: Array = []
		for row in request["rows"]["buy"]:
			ids.append(String(row["id"]))
		eq(ids.slice(0, 2), ["potion_heal", "potion_mana"], "货架最前面是治疗药水、魔法药水（V4-06）")
		eq(String(ids[2]), "amulet", "药水后面第一行是最便宜的力量护符")


## 换成山丘之王：重档货架有雷霆护符，没有大法师的两件
func test_stock_rows_for_mountain_king() -> void:
	SaveData.heroes["hu_mountain_king"] = true    # 存档认它已解锁（存档已指到临时文件）
	var game = await _open_game("hu_mountain_king")
	eq(String(game.hero.stats.key), "hu_mountain_king", "这一局用的是山丘之王")
	var shops = game.shops
	await _clear_shop()
	var heavy = World.spawn_camp("camp_shop_heavy", SPOT_HEAVY)
	await frames(1)
	await _clear_camp(heavy)
	eq(shops.best_tier("hero_shop"), "heavy", "重档开门")
	# V4-07：货架看中立建筑的等级，清掉重档商店营不再直接三档全卖——拨到 3 级（best_tier 断言留着）
	tree.root.get_node("Tuning").set_value("constants.neutral_progress.level2_at", 0.0, false)
	tree.root.get_node("Tuning").set_value("constants.neutral_progress.level3_at", 0.0, false)
	var keys := _stock_keys(shops)
	ok(keys.has("thunder_amulet"), "山丘之王的货架有雷霆护符")
	ok(not keys.has("summon_amulet"), "没有大法师的召唤护符")
	ok(not keys.has("frost_staff"), "没有大法师的冰霜法杖")


# ---------------------------------------------------------------------------
# 买
# ---------------------------------------------------------------------------

## 钱够、格子空：买到、钱少了、物品栏里有了、spent_on_self 加了、item_bought 卡对
func test_buy() -> void:
	var game = await _open_game()
	var shops = game.shops
	var hero = game.hero
	await _clear_shop()
	game.wallet.gold = 200
	var spent_before: int = game.wallet.spent_on_self
	eq(shops.buy("amulet"), true, "钱够格子空：买到了")
	eq(int(game.wallet.gold), 140, "钱少了 60")
	ok(hero.items.has_item("amulet"), "物品栏里有了")
	eq(int(game.wallet.spent_on_self) - spent_before, 60, "spent_on_self 加了 60")
	eq(_reports.size(), 1, "发了一张 item_bought")
	if _reports.size() == 1:
		var payload: Dictionary = _reports[0]
		eq(String(payload.get("kind", "")), "item_bought", "kind 是 item_bought")
		eq(String(payload.get("title", "")), "买到 力量护符", "标题是'买到 力量护符'")
		eq(String(payload.get("source_id", "")), "shop:hero_shop:buy:amulet:1", "来源稳定：shop:hero_shop:buy:amulet:1")
		var lines: Array = payload.get("lines", [])
		eq(lines.size(), 2, "卡上两行")
		if lines.size() == 2:
			eq(String(lines[0].get("audience", "")), "hero", "第一行受众是英雄")
			eq(String(lines[0].get("label", "")), "金币", "第一行是金币")
			eq(int(lines[0].get("before", -1)), 200, "before 是 200")
			eq(int(lines[0].get("after", -1)), 140, "after 是 140")
			eq(int(lines[0].get("delta", 0)), -60, "delta 是 -60")
			eq(String(lines[1].get("label", "")), "装备", "第二行是装备")
			eq(String(lines[1].get("text", "")), "力量 +6", "文字是装备说明")


# ---------------------------------------------------------------------------
# 买不成
# ---------------------------------------------------------------------------

## 钱不够、物品栏满：都买不成，钱和物品栏不变；行里的原因分别是"金币不够""物品栏满了"。
## 已经有了不再挡（V4-05：同一件可以反复买）：腾出一格以后再买一件买成了
func test_buy_failures() -> void:
	var game = await _open_game()
	var shops = game.shops
	var hero = game.hero
	await _clear_shop()
	# 钱不够
	game.wallet.gold = 10
	eq(shops.buy("amulet"), false, "钱不够：买不成")
	eq(int(game.wallet.gold), 10, "钱没变")
	eq(hero.items.used(), 0, "物品栏没变")
	var row := _row_of(shops.hero_shop_request(), "buy", "amulet")
	ok(not row.is_empty(), "货架上照样列出力量护符")
	if not row.is_empty():
		eq(bool(row["disabled"]), true, "这一行是灰的")
		eq(String(row["disabled_reason"]), "金币不够", "原因是金币不够")
	# 物品栏满
	game.wallet.gold = 1000
	for key in ["tome", "boots", "ring", "sapphire", "regen_ring", "speed_boots"]:
		ok(hero.items.add(key), "物品栏放进一件：%s" % key)
	eq(hero.items.used(), 6, "六格全满")
	eq(shops.buy("amulet"), false, "物品栏满：买不成")
	eq(int(game.wallet.gold), 1000, "钱没变")
	row = _row_of(shops.hero_shop_request(), "buy", "amulet")
	if not row.is_empty():
		eq(bool(row["disabled"]), true, "这一行是灰的")
		eq(String(row["disabled_reason"]), "物品栏满了", "原因是物品栏满了")
	# 已经有了：物品栏还满着，买不成的原因是“物品栏满了”（V4-05 起不再是“已拥有”）
	hero.items.remove_at(5)
	ok(hero.items.add("amulet"), "力量护符放进物品栏")
	eq(hero.items.used(), 6, "物品栏还是满的")
	eq(shops.buy("amulet"), false, "已经有了、物品栏满：买不成")
	eq(int(game.wallet.gold), 1000, "钱没变")
	row = _row_of(shops.hero_shop_request(), "buy", "amulet")
	if not row.is_empty():
		eq(bool(row["disabled"]), true, "这一行是灰的")
		eq(String(row["disabled_reason"]), "物品栏满了", "原因是物品栏满了（V4-05 起有了也能再买）")
		eq(int(row.get("owned", -1)), 1, "行里记着英雄带着几件（界面写在第二行说明的前面）")
	# 腾出一格：有了也能再买一件
	hero.items.remove_at(4)
	eq(shops.buy("amulet"), true, "有了一件、格子够、钱够：第二件也买成了（V4-05）")
	eq(int(game.wallet.gold), 940, "钱少了 60")
	eq(hero.items.count("amulet"), 2, "物品栏里两件力量护符")


# ---------------------------------------------------------------------------
# 卖
# ---------------------------------------------------------------------------

## 卖掉 0 号格：东西没了、钱按卖价加、item_sold 的 delta 是正数、earned["sold"] 加了；
## 空格和越界卖不了
func test_sell() -> void:
	var game = await _open_game()
	var shops = game.shops
	var hero = game.hero
	ok(hero.items.add("amulet"), "物品栏放进力量护符")
	game.wallet.gold = 100
	var earned_before: int = int(game.wallet.earned.get("sold", 0))
	eq(shops.sell(0), true, "卖掉 0 号格")
	ok(not hero.items.has_item("amulet"), "东西没了")
	eq(int(game.wallet.gold), 130, "钱按卖价加了 30")
	eq(int(game.wallet.earned.get("sold", 0)) - earned_before, 30, "earned['sold'] 加了 30")
	eq(_reports.size(), 1, "发了一张 item_sold")
	if _reports.size() == 1:
		var payload: Dictionary = _reports[0]
		eq(String(payload.get("kind", "")), "item_sold", "kind 是 item_sold")
		eq(String(payload.get("title", "")), "卖掉 力量护符", "标题是'卖掉 力量护符'")
		eq(String(payload.get("source_id", "")), "shop:hero_shop:sell:amulet:1", "来源稳定：shop:hero_shop:sell:amulet:1")
		var lines: Array = payload.get("lines", [])
		eq(lines.size(), 2, "卡上两行")
		if lines.size() == 2:
			eq(int(lines[0].get("before", -1)), 100, "before 是 100")
			eq(int(lines[0].get("after", -1)), 130, "after 是 130")
			eq(int(lines[0].get("delta", 0)), 30, "delta 是正数 30")
			eq(String(lines[1].get("label", "")), "装备", "第二行是装备")
			eq(String(lines[1].get("text", "")), "力量 +6", "文字是装备说明")
	eq(shops.sell(0), false, "空格卖不了")
	eq(shops.sell(-1), false, "越界也卖不了")
	eq(shops.sell(6), false, "超出 6 格也卖不了")


# ---------------------------------------------------------------------------
# 满了再买
# ---------------------------------------------------------------------------

## 物品栏满了买不成（原因"物品栏满了"），卖掉一件以后能买
func test_sell_then_buy_when_full() -> void:
	var game = await _open_game()
	var shops = game.shops
	var hero = game.hero
	await _clear_shop()
	# V4-07：货架看中立建筑的等级——这里查的是“物品栏满了”这个门，把等级拨到 3，恢复戒指才在货架上
	tree.root.get_node("Tuning").set_value("constants.neutral_progress.level2_at", 0.0, false)
	tree.root.get_node("Tuning").set_value("constants.neutral_progress.level3_at", 0.0, false)
	for key in ["amulet", "tome", "boots", "ring", "sapphire", "blade"]:
		ok(hero.items.add(key), "物品栏放进一件：%s" % key)
	game.wallet.gold = 300
	eq(shops.buy("regen_ring"), false, "物品栏满了：买不成")
	var row := _row_of(shops.hero_shop_request(), "buy", "regen_ring")
	if not row.is_empty():
		eq(String(row["disabled_reason"]), "物品栏满了", "原因是物品栏满了")
	eq(shops.sell(0), true, "先卖掉一件（力量护符）")
	eq(shops.buy("regen_ring"), true, "腾出格子以后买成了")
	ok(hero.items.has_item("regen_ring"), "恢复戒指进了物品栏")
	eq(hero.items.used(), 6, "物品栏又满了")
	eq(int(game.wallet.gold), 300 - 150 + 30, "金币对得上（300 + 30 卖 - 150 买）")


# ---------------------------------------------------------------------------
# 改了数据行为跟着变
# ---------------------------------------------------------------------------

## 调数值把生命戒指的底表价钱改成 123，现价跟着变；
## 买了通用树的"商店便宜一成"（gen_3），123 × 0.9 = 110.7，四舍五入是 111
func test_tuning_price_and_discount() -> void:
	var game = await _open_game()
	var shops = game.shops
	var tuning = tree.root.get_node("Tuning")
	eq(game.shop_price_mult(), 1.0, "没买 gen_3，商店价钱不打折")
	ok(bool(tuning.set_value("equipment.items[ring].price", 123.0, false)["ok"]), "把生命戒指的底表价钱改成 123")
	eq(shops.price_of("ring"), 123, "价钱跟着数据变")
	SaveData.merits = 100
	ok(SaveData.buy_talent("gen_3"), "买了通用树第三格：商店便宜一成")
	eq(game.shop_price_mult(), 0.9, "折扣是表里的 0.9")
	eq(shops.price_of("ring"), 111, "123 × 0.9 = 110.7，四舍五入是 111")
	ok(SaveData.refund_talent("gen_3"), "退掉 gen_3")
	eq(shops.price_of("ring"), 123, "退了折扣马上回原价")


# ---------------------------------------------------------------------------
# Tuning 的 shops 分支
# ---------------------------------------------------------------------------

## shops.json 这一步没有可调的数、目录也不登记，set_value 不认它的路径；
## 分支的落点直接用 _write_live 验证：往 shops 数据里临时塞一个数，写进去再删掉
func test_tuning_shops_branch() -> void:
	var tuning = tree.root.get_node("Tuning")
	eq(tuning.has_path("shops.hero_shop.probe_number"), false, "目录里没有 shops 的条目")
	var shop: Dictionary = DataRegistry.shops["hero_shop"]
	shop["probe_number"] = 1.0
	eq(tuning._write_live("shops.hero_shop.probe_number", 5.0), OK, "shops 分支把数写进了 shops.json 那份数据")
	eq(float(DataRegistry.shops["hero_shop"]["probe_number"]), 5.0, "写进去的是 5.0")
	shop.erase("probe_number")
