extends "res://tests/support/test_case.gd"
## V3-13 雇佣兵营地与地精实验室：数据和检查（按商店类型分别查）、没开门、清掉就开门
## （清营卡加"解锁"行、各报一次 alert；教学关两个按钮不显示）、买雇佣兵（立刻到、不占人口、
## 不占队友的养兵名额；V4-08 起是随机现货，一次一名、按本批余量买）、实验室的货架（五类、
## 没有援军、按档位卖、要天赋的灰着）、买科技（花玩家的钱、队友照样出建造费、不能重复、
## 前置、补给反复买）、界面（抽屉、买、换一家、Esc）、改了数据行为跟着变（雇佣兵单价，立刻生效）。

const TEST_SAVE := "user://test_v3_13_merc_lab_save.json"

var game_inst = null
var _save_path: String
var _reports: Array = []           # 收到的战报（camp_capture / mercenaries_bought / tech_taken 都要挑）
var _alerts: Array = []            # 收到的 EventBus.alert 的文字


func setup() -> void:
	World.reset()
	PathGrid.setup(Rect2(0, 0, 2560, 1920))
	World.rng.seed = 71
	tree.paused = false
	# 无头模式下窗口默认不是 1280 x 720，界面按错的尺寸排版
	tree.root.size = Vector2i(1280, 720)
	_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()
	_reports = []
	_alerts = []
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void:
		_reports.append(payload))
	listen(EventBus.alert, func(message: String, _world_pos: Vector2) -> void:
		_alerts.append(message))


func teardown() -> void:
	super.teardown()
	tree.paused = false
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
	# 改过的调参数值、临时改过的数据表恢复默认，再重读一遍底表
	tree.root.get_node("Tuning").reset_all()
	tree.root.get_node("DataRegistry").reload_all()
	World.reset()
	SaveData.file_path = _save_path
	SaveData.load_data()


func _open_game(level_key: String = "standard"):
	game_inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game_inst.level_key = level_key
	game_inst.round_seed_override = 13
	tree.root.add_child(game_inst)
	await frames(3)
	# V4-07：货架改看中立建筑的等级（清掉商店营只管开门）。这个文件的老前提是“清掉就三档全卖”，
	# 统一用调数值把威名拨到 3 级（收尾的 reset_all 还原）
	tree.root.get_node("Tuning").set_value("constants.neutral_progress.level2_at", 0.0, false)
	tree.root.get_node("Tuning").set_value("constants.neutral_progress.level3_at", 0.0, false)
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


## 收到的某一类战报
func _reports_of(kind: String) -> Array:
	var result: Array = []
	for payload in _reports:
		if String(payload.get("kind", "")) == kind:
			result.append(payload)
	return result


## 一张战报里某个 label 的那一行；没有返回 {}
func _line_of(payload: Dictionary, label: String) -> Dictionary:
	for line in payload.get("lines", []):
		if String(line.get("label", "")) == label:
			return line
	return {}


## 清营卡的总数里挑出最新的一张
func _last_capture() -> Dictionary:
	var captures := _reports_of("camp_capture")
	if captures.is_empty():
		return {}
	return captures[captures.size() - 1]


## alert 里写着"可以用了"的条数
func _unlock_alert_count() -> int:
	var count := 0
	for message in _alerts:
		if String(message).contains("可以用了"):
			count += 1
	return count


## 货架请求里某个 id 的那一行；没有返回 {}
func _row_of(request: Dictionary, id: String) -> Dictionary:
	for row in request["rows"]["buy"]:
		if String(row["id"]) == id:
			return row
	return {}


## 货架上所有行的 id
func _shelf_ids(request: Dictionary) -> Array:
	var ids: Array = []
	for row in request["rows"]["buy"]:
		ids.append(String(row["id"]))
	return ids


## 雇佣兵候选池里某个商品 key 的那一项（V4-08）；没有返回 {}
func _merc_entry(offer_key: String) -> Dictionary:
	for entry in DataRegistry.get_shop("mercenary").get("pool", []):
		if entry is Dictionary and String(entry.get("key", "")) == offer_key:
			return entry
	return {}


## 场上某兵种的友军单位
func _alive_key(game, key: String) -> Array:
	return World.alive_units_of(game.ally_player()).filter(func(unit: Node) -> bool: return unit.stats.key == key)


# ---------------------------------------------------------------------------
# 数据和检查
# ---------------------------------------------------------------------------

## 底表装载没有错误；雇佣兵 8 种候选、实验室卖五类（援军不卖）；改坏的写法各能查出一条
func test_data() -> void:
	eq(DataRegistry.load_errors.size(), 0, "底表装载没有错误（含 shops.json 的两家新商店）")
	var merc: Dictionary = DataRegistry.get_shop("mercenary")
	var pool: Array = merc.get("pool", [])
	eq(pool.size(), 8, "雇佣兵候选 8 种（V4-08）")
	eq(int(merc.get("refresh_seconds", 0)), 120, "120 秒换一批")
	eq(int(merc.get("kinds_per_batch", 0)), 2, "每批 2 种")
	eq(String(merc.get("camp_type", "")), "mercenary", "雇佣兵对雇佣兵类型的据点")
	eq(DataRegistry.get_shop("lab").get("sells_categories", []),
		["blueprint", "research", "buff", "economy", "supply"] as Array, "实验室卖五类（援军归雇佣兵营地）")
	# 候选里的兵不认识
	var doc: Dictionary = DataRegistry.shops.duplicate(true)
	(doc["mercenary"]["pool"][0] as Dictionary)["unit_key"] = "no_such_unit"
	var problems: PackedStringArray = DataRegistry.validate_shop_table(doc)
	ok(problems.size() >= 1 and str(problems).contains("no_such_unit"),
		"不认识的兵被点名：%s" % str(problems))
	# 类别不存在
	doc = DataRegistry.shops.duplicate(true)
	(doc["lab"]["sells_categories"] as Array).append("magic")
	problems = DataRegistry.validate_shop_table(doc)
	var hit := false
	for line in problems:
		if String(line).contains("magic"):
			hit = true
	ok(hit, "不存在的类别被点名：%s" % str(problems))
	# 英雄商店和书架的老规矩还在（V3-14 的检查保留）
	doc = DataRegistry.shops.duplicate(true)
	(doc["hero_shop"]["books"] as Array).append({"key": "tome", "name_cn": "名字", "desc": "说明", "price": 10})
	eq(DataRegistry.validate_shop_table(doc).size(), 1, "书的 key 不以 book_ 开头：一条错误（老规矩保留）")


# ---------------------------------------------------------------------------
# 没开门
# ---------------------------------------------------------------------------

## 标准关开局两家都没开门，买不了、钱不变
func test_locked_by_default() -> void:
	var game = await _open_game()
	var shops = game.shops
	eq(shops.is_open("mercenary"), false, "标准关开局：雇佣兵没开门")
	eq(shops.is_open("lab"), false, "标准关开局：实验室没开门")
	game.wallet.gold = 300
	eq(shops.buy_mercenaries("merc_1_kobold"), false, "没开门买不了雇佣兵")
	eq(shops.buy_tech("armory"), false, "没开门买不了科技")
	eq(int(game.wallet.gold), 300, "钱没变")


# ---------------------------------------------------------------------------
# 清掉就开
# ---------------------------------------------------------------------------

## 清掉 std_merc 雇佣兵开门（清营卡有"解锁"一行、发一条 alert）、清掉 std_lab 实验室开门
## （各报一次）；教学关两个按钮不可见
func test_clear_opens() -> void:
	var game = await _open_game()
	var shops = game.shops
	var merc = _camp_of("std_merc")
	ok(merc != null, "标准关有 std_merc（雇佣兵·中档）")
	if merc == null:
		return
	eq(String(merc.camp_type), "mercenary", "它是雇佣兵类型的据点")
	await _clear_camp(merc)
	eq(shops.is_open("mercenary"), true, "清掉 std_merc：雇佣兵开门")
	eq(shops.handles("mercenary"), true, "雇佣兵这家做出来了")
	var unlock := _line_of(_last_capture(), "解锁")
	ok(not unlock.is_empty(), "清营卡里有'解锁'一行")
	if not unlock.is_empty():
		eq(String(unlock.get("text", "")), "雇佣兵营地可以用了（右下角）", "解锁行写雇佣兵营地的名字")
	eq(_unlock_alert_count(), 1, "发了一条 alert")
	var lab = _camp_of("std_lab")
	ok(lab != null, "标准关有 std_lab（实验室·重档）")
	if lab == null:
		return
	eq(String(lab.camp_type), "lab", "它是实验室类型的据点")
	await _clear_camp(lab)
	eq(shops.is_open("lab"), true, "清掉 std_lab：实验室开门")
	unlock = _line_of(_last_capture(), "解锁")
	if not unlock.is_empty():
		eq(String(unlock.get("text", "")), "地精实验室可以用了（右下角）", "解锁行写实验室的名字")
	eq(_unlock_alert_count(), 2, "两种类型各报一次，一共两条 alert")
	# 教学关没有这两种据点：两个按钮不显示
	game.free()
	game_inst = null
	var tutorial = await _open_game("tutorial")
	eq((tutorial.hud.shop_buttons["mercenary"] as Button).visible, false, "教学关没有雇佣兵按钮")
	eq((tutorial.hud.shop_buttons["lab"] as Button).visible, false, "教学关没有实验室按钮")


# ---------------------------------------------------------------------------
# 买雇佣兵
# ---------------------------------------------------------------------------

## 钱够：买到一名本批的兵、扣实际单价、spent_on_ally 同步加、队友基地旁多 1 名并走向集结点、
## mercenaries_bought 卡上三行对；余量还有就再买一次，剩最后一名买完显示售罄
func test_buy_mercenaries() -> void:
	var game = await _open_game()
	var shops = game.shops
	await _clear_camp(_camp_of("std_merc"))
	game.wallet.gold = 500
	_reports.clear()
	var request: Dictionary = shops.mercenary_request()
	var rows: Array = request["rows"]["buy"]
	eq(rows.size(), 2, "开门后两行现货")
	if rows.size() != 2:
		return
	# 挑余量最多的一行，方便验“再买一次还能买”
	var offer: Dictionary = rows[0]
	for row in rows:
		if int(row["left"]) > int(offer["left"]):
			offer = row
	var offer_id := String(offer["id"])
	var offer_key := String(offer["key"])
	var entry := _merc_entry(offer_key)
	var unit_key := String(entry.get("unit_key", ""))
	var price := int(entry.get("price", 0))
	var merc_name := String(entry.get("name_cn", offer_key))
	var left_before := int(offer["left"])
	var gold_before: int = game.wallet.gold
	ok(gold_before >= price, "金币够买（前置）")
	var spent_before: int = game.wallet.spent_on_ally
	var units_before: int = World.alive_units_of(game.ally_player()).size()
	var kind_before: int = _alive_key(game, unit_key).size()
	eq(shops.buy_mercenaries(offer_id), true, "钱够：买到了 %s" % merc_name)
	eq(int(game.wallet.gold), gold_before - price, "钱少了 %d" % price)
	eq(game.wallet.spent_on_ally, spent_before + price, "spent_on_ally 加了 %d" % price)
	eq(_alive_key(game, unit_key).size(), kind_before + 1, "队友基地旁多了 1 名 %s" % merc_name)
	eq(World.alive_units_of(game.ally_player()).size(), units_before + 1, "场上的单位数 +1")
	var marching := true
	for unit in _alive_key(game, unit_key):
		if unit.move_path.is_empty():
			marching = false
	ok(marching, "援军走向集结点")
	var bought := _reports_of("mercenaries_bought")
	eq(bought.size(), 1, "发了一张 mercenaries_bought")
	if bought.size() == 1:
		var card: Dictionary = bought[0]
		eq(String(card.get("title", "")), "雇佣兵：%s" % merc_name, "标题是'雇佣兵：%s'" % merc_name)
		eq(String(card.get("source_id", "")), "shop:mercenary:buy:%s:1" % offer_id, "来源是 offer id 加累计购买次数")
		var lines: Array = card.get("lines", [])
		eq(lines.size(), 3, "卡上三行：金币、援军、库存")
		if lines.size() == 3:
			eq(int(lines[0].get("before", -1)), gold_before, "before 是买前的金币")
			eq(int(lines[0].get("after", -1)), gold_before - price, "after 是扣完的金币")
			eq(int(lines[0].get("delta", 0)), -price, "delta 是 -%d" % price)
			eq(String(lines[1].get("label", "")), "援军", "第二行是援军")
			eq(String(lines[1].get("text", "")), "队友得到了 %s" % merc_name, "援军行写队友得到了哪名兵")
			eq(String(lines[2].get("label", "")), "库存", "第三行是库存")
			var left_after := left_before - 1
			var stock_text := ("本批还剩 %d 名" % left_after) if left_after > 0 else "本批售罄"
			eq(String(lines[2].get("text", "")), stock_text, "库存行写本批还剩几名或售罄")
	# 余量还有就再买一次；只剩一名买完就售罄、再点买不成
	request = shops.mercenary_request()
	var again := _row_of(request, offer_id)
	if left_before >= 2:
		eq(shops.buy_mercenaries(offer_id), true, "再买一次还能买（本批还有余量）")
		eq(_alive_key(game, unit_key).size(), kind_before + 2, "又是一名 %s" % merc_name)
	else:
		eq(bool(again.get("disabled", false)), true, "只有一名买完就灰了")
		eq(String(again.get("action_label", "")), "售罄", "按钮写售罄")
		eq(shops.buy_mercenaries(offer_id), false, "售罄后再买买不成")


# ---------------------------------------------------------------------------
# 不占名额
# ---------------------------------------------------------------------------

## 买雇佣兵前后队友势力 AI 的 _army_count() 不变、人口不变，队友照常训练自己的兵；
## 名额的新规矩按数据：自己的步兵照旧占名额。V4-08 起一次一名、每批有限，跨几批买到 8 名对账
func test_mercenaries_take_no_army_slot() -> void:
	var game = await _open_game()
	var shops = game.shops
	await _clear_camp(_camp_of("std_merc"))
	var ally: PlayerState = game.ally_player()
	var army = game._bases["ally"]["ai"]   # 势力 AI（管生产和攒钱的就是它，side 里的 army 是军队大脑）
	ok(army != null and is_instance_valid(army), "队友的势力 AI 在")
	game.wallet.gold = 5000
	ally.food_cap = 50   # 给足人口余量：不然开局顶到上限时队友在补房子，大厅队列是空的，照常训练看不出差别
	var count_before: int = army._army_count()
	var food_before: int = ally.food_used
	var merc_units: Array = []
	for entry in DataRegistry.get_shop("mercenary").get("pool", []):
		merc_units.append(String((entry as Dictionary).get("unit_key", "")))
	var bought := 0
	for pass_index in 12:
		if bought >= 8:
			break
		var request: Dictionary = shops.mercenary_request()
		for row in request["rows"]["buy"]:
			if bool(row.get("disabled", false)):
				continue
			if shops.buy_mercenaries(String(row["id"])):
				bought += 1
		if bought < 8:
			GameClock.now += 121.0   # 拨过换批点再查下一批
	var spawned := 0
	for unit in World.alive_units_of(ally):
		if merc_units.has(String(unit.stats.key)):
			spawned += 1
	ok(bought >= 8, "跨几批买到至少 8 名（实际 %d 名）" % bought)
	eq(spawned, bought, "场上的雇佣兵数量和买到次数一致")
	eq(army._army_count(), count_before, "买前后 _army_count 不变（雇佣兵不占名额）")
	eq(ally.food_used, food_before, "人口没变")
	# 队友照常训练自己的兵：大厅的队列里很快有自己的农民在排
	ok(await wait_until(func() -> bool: return is_instance_valid(army.hall) and not army.hall.queue.is_empty(), 180),
		"队友照常训练自己的兵")
	# 名额的新规矩按数据：人口大于 0 的战斗单位照旧占名额（food 是 0 的不占，不再写死狗头人的 key）
	World.spawn_unit("hu_footman", ally, Vector2(1000, 400))
	await frames(1)
	eq(army._army_count(), count_before + 1, "自己的步兵照旧占名额")


# ---------------------------------------------------------------------------
# 实验室的货架
# ---------------------------------------------------------------------------

## 五类的每一张都在货架上（重档实验室档位全卖）、援军类不在；按价钱排；
## 行上有类别标签和价钱、说明带花费那句；四张要天赋的灰着（15 前买不了）；
## 买过一张以后这一行灰掉、原因"已拿过"
func test_lab_shelf() -> void:
	var game = await _open_game()
	var shops = game.shops
	await _clear_camp(_camp_of("std_lab"))
	game.wallet.add(2000, "test", true)
	var request: Dictionary = shops.lab_request()
	eq(String(request.get("title", "")), "地精实验室", "标题是地精实验室")
	eq(request["tabs"], [{"id": "buy", "label": "买科技"}] as Array, "一个页签：买科技")
	eq(String(request.get("footer_text", "")), "买下的科技队友照样要出建造费", "页脚写队友照样出建造费")
	var ids := _shelf_ids(request)
	eq(ids.size(), 18, "五类的 18 张都在货架上")
	for key in DataRegistry.ally_techs:
		var tech: Dictionary = DataRegistry.ally_techs[key]
		var key_name := String(key)
		if String(tech.get("category", "")) == "reinforce":
			ok(not ids.has(key_name), "援军不在货架上：%s" % key_name)
		else:
			ok(ids.has(key_name), "五类的卡都在：%s" % key_name)
	var prices: Array = []
	for row in request["rows"]["buy"]:
		prices.append(int(DataRegistry.get_ally_tech(String(row["id"])).get("lab_price", 0)))
	var sorted := prices.duplicate()
	sorted.sort()
	eq(prices, sorted, "按实验室价钱从便宜到贵排")
	# 行的样子：类别标签、价钱、说明带花费那句
	var armory := _row_of(request, "armory")
	ok(not armory.is_empty(), "货架上列出了军械工坊")
	if not armory.is_empty():
		eq(String(armory["tag"]), "强化", "类别标签是强化")
		eq(String(armory["price_text"]), "160 金", "价钱文字 160 金")
		ok(String(armory["desc"]).contains("队友要花 150 金 60 木"), "说明带花费那句：%s" % armory["desc"])
	var supply := _row_of(request, "supply_light")
	if not supply.is_empty():
		ok(String(supply["desc"]).contains("不花钱，立刻生效"), "补给的说明写不花钱立刻生效")
	# 四张要天赋的灰着，原因"天赋没买"（V3-15 以前买不了）
	for key in ["footman_shield", "hero_workshop", "extra_workers_3", "gather_20"]:
		var row := _row_of(request, key)
		eq(bool(row.get("disabled", true)), true, "%s 是灰的（要天赋）" % key)
		eq(String(row.get("disabled_reason", "")), "天赋没买", "%s 的原因是天赋没买" % key)
	# 买过一张以后这一行灰掉、原因"已拿过"
	eq(shops.buy_tech("armory"), true, "先买一张军械工坊")
	request = shops.lab_request()
	var bought := _row_of(request, "armory")
	eq(bool(bought.get("disabled", false)), true, "买过的这一行灰了")
	eq(String(bought.get("disabled_reason", "")), "已拿过", "原因是已拿过")


# ---------------------------------------------------------------------------
# 买科技
# ---------------------------------------------------------------------------

## 买军械工坊（160）：钱少 160、spent_on_ally 加 160、is_invested 为真、
## 队友势力 AI 的攒钱队列里有一笔"军械工坊 150 金 60 木"（队友照样出建造费）；
## tech_taken 战报里有"你花了 160 金"和"队友要花 150 金 60 木"两行
func test_buy_tech() -> void:
	var game = await _open_game()
	var shops = game.shops
	await _clear_camp(_camp_of("std_lab"))
	game.wallet.gold = 300
	var ally: PlayerState = game.ally_player()
	var army = game._bases["ally"]["ai"]   # 势力 AI：攒钱预约在它这里
	var gold_before: int = game.wallet.gold
	var spent_before: int = game.wallet.spent_on_ally
	_reports.clear()
	eq(shops.buy_tech("armory"), true, "买军械工坊（160）")
	eq(int(game.wallet.gold), gold_before - 160, "钱少了 160")
	eq(game.wallet.spent_on_ally, spent_before + 160, "spent_on_ally 加了 160")
	eq(game.ally_techs.is_invested("armory"), true, "军械工坊入账")
	var queue: Array = army.funding_queue()
	eq(queue.size(), 1, "队友有一笔攒钱预约")
	if queue.size() == 1:
		eq(String(queue[0]["label"]), "军械工坊", "预约的名字是军械工坊")
		eq(int(queue[0]["cost"]["gold"]), 150, "队友要出 150 金")
		eq(int(queue[0]["cost"]["lumber"]), 60, "队友要出 60 木")
	var taken := _reports_of("tech_taken")
	eq(taken.size(), 1, "发了一张 tech_taken")
	if taken.size() == 1:
		eq(String(taken[0].get("source_id", "")), "tech:armory", "来源是 tech:armory")
		var texts: Array = []
		var gold_line := {}
		for line in taken[0].get("lines", []):
			texts.append(String(line.get("text", "")))
			if String(line.get("label", "")) == "金币":
				gold_line = line
		ok("、".join(texts).contains("你花了 160 金指定买这张"), "战报里有'你花了 160 金'：%s" % str(texts))
		ok("、".join(texts).contains("队友要花 150 金 60 木"), "战报里有'队友要花 150 金 60 木'那句：%s" % str(texts))
		eq(int(gold_line.get("delta", 1)), -160, "金币行的 delta 是 -160")
		eq(int(gold_line.get("before", -1)), 300, "金币行的 before 是 300")
		eq(int(gold_line.get("after", -1)), 140, "金币行的 after 是 140")


## 把队友的金木直接加够：下一阵 AI 的思考里预约出队、request_build 被调（工地记下了）
func test_funding_then_build() -> void:
	var game = await _open_game()
	var shops = game.shops
	await _clear_camp(_camp_of("std_lab"))
	game.wallet.gold = 300
	eq(shops.buy_tech("armory"), true, "先买军械工坊")
	var ally: PlayerState = game.ally_player()
	var army = game._bases["ally"]["ai"]   # 势力 AI：攒钱预约在它这里
	eq(army.funding_queue().size(), 1, "队友先欠着建造费")
	ally.gold = 5000
	ally.lumber = 2000
	ok(await wait_until(func() -> bool: return army.funding_queue().is_empty(), 60), "预约出队（付清了）")
	eq(game.blueprints.phase_of("armory"), "WAITING_WORKER", "request_build 被调，工地记下了")


## 再买一次军械工坊返回 false，钱不变
func test_no_repeat_buy() -> void:
	var game = await _open_game()
	var shops = game.shops
	await _clear_camp(_camp_of("std_lab"))
	game.wallet.gold = 1000
	eq(shops.buy_tech("armory"), true, "先买军械工坊")
	var gold_before: int = game.wallet.gold
	eq(shops.buy_tech("armory"), false, "再买返回 false（已拿过）")
	eq(int(game.wallet.gold), gold_before, "钱没变")


## 把某张卡的 requires 临时指向一张没拿的卡：这一行灰着、原因"前置没满足"，买不成
func test_requires_block_row() -> void:
	var game = await _open_game()
	var shops = game.shops
	await _clear_camp(_camp_of("std_lab"))
	DataRegistry.ally_techs["siege_workshop"]["requires"] = ["kobold_barracks"]
	var request: Dictionary = shops.lab_request()
	var row := _row_of(request, "siege_workshop")
	eq(bool(row.get("disabled", false)), true, "前置没满足：这一行灰了")
	eq(String(row.get("disabled_reason", "")), "前置没满足", "原因是前置没满足")
	game.wallet.gold = 1000
	eq(shops.buy_tech("siege_workshop"), false, "前置没满足买不成")
	eq(int(game.wallet.gold), 1000, "钱没变")
	DataRegistry.reload_all()   # 恢复底表（teardown 里还会再恢复一次）


## 把实验室的档位临时改成中档：重档的卡不在货架里，中档和轻档的还在
func test_tier_gate() -> void:
	var game = await _open_game()
	var shops = game.shops
	var lab = _camp_of("std_lab")
	await _clear_camp(lab)
	eq(shops.best_tier("lab"), "heavy", "std_lab 是重档")
	lab.tier = "medium"
	eq(shops.best_tier("lab"), "medium", "改成中档")
	# V4-07：货架不再看营地自己的档位，看中立建筑的等级（best_tier 的断言留着，开没开门还靠它）。
	# 档位门改成了等级门：2 级卖中档、不卖重档
	tree.root.get_node("Tuning").set_value("constants.neutral_progress.level2_at", 0.0, false)
	tree.root.get_node("Tuning").set_value("constants.neutral_progress.level3_at", 1.0, false)
	var ids := _shelf_ids(shops.lab_request())
	ok(not ids.has("siege_workshop"), "2 级货架没有重档的攻城器械所")
	ok(not ids.has("gather_20"), "2 级货架没有重档的采集 +20%")
	ok(ids.has("armory"), "2 级货架有中档的军械工坊")
	ok(ids.has("kobold_barracks"), "2 级货架有轻档的狗头人营房")
	lab.tier = "heavy"


## 从实验室买"一小批补给"可以反复买，队友的金木各加
func test_supply_repeatable() -> void:
	var game = await _open_game()
	var shops = game.shops
	await _clear_camp(_camp_of("std_lab"))
	var ally: PlayerState = game.ally_player()
	game.wallet.gold = 1000
	var gold_before: int = ally.gold
	var lumber_before: int = ally.lumber
	eq(shops.buy_tech("supply_light"), true, "买一小批补给（80 金）")
	eq(ally.gold, gold_before + 80, "队友金 +80")
	eq(ally.lumber, lumber_before + 40, "队友木 +40")
	game.wallet.gold = 1000
	eq(shops.buy_tech("supply_light"), true, "补给可以反复买")
	eq(ally.gold, gold_before + 160, "又 +80")
	eq(ally.lumber, lumber_before + 80, "又 +40")


# ---------------------------------------------------------------------------
# 界面
# ---------------------------------------------------------------------------

## 清掉两家且威名为 3 级时，雇佣兵抽屉标题显示等级和金币、货架两行（V4-08 一批两种现货）、
## 页脚写换批倒计时、点第一行钱扣实际单价、抽屉刷新；open_rail("lab") 换一家；
## Esc 关抽屉、记号清掉
func test_drawer_ui() -> void:
	var game = await _open_game()
	var hud = game.hud
	await _clear_camp(_camp_of("std_merc"))
	await _clear_camp(_camp_of("std_lab"))
	game.wallet.gold = 400
	var request0: Dictionary = game.shops.mercenary_request()
	var rows0: Array = request0["rows"]["buy"]
	eq(rows0.size(), 2, "这一批两种现货")
	if rows0.size() != 2:
		return
	var first_id := String(rows0[0]["id"])
	var first_price := int(_merc_entry(String(rows0[0]["key"])).get("price", 0))
	hud.open_rail("mercenary")
	await frames(2)
	ok(hud.rail.is_open() and hud.rail.visible, "雇佣兵抽屉开了")
	eq(String(hud._rail_shop), "mercenary", "_rail_shop 是 mercenary")
	var title: Label = hud.rail.get_node("Panel/Box/Header/TitleRow/Titles/TitleLabel")
	eq(title.text, "雇佣兵营地 · 3 级 · 金币 400", "雇佣兵标题带等级和金币")
	ok(title.tooltip_text.contains("已是最高级"), "雇佣兵标题提示满级")
	var body: Node = hud.rail.get_node("Panel/Box/BodyScroll/BodyBox")
	eq(body.get_child_count(), 2, "两行（一批两种现货）")
	var first: HBoxContainer = body.get_child(0)
	eq(String(first.name), "Row_buy_%s" % first_id, "第一行是较便宜的那一种")
	var footer: Label = hud.rail.get_node("Panel/Box/Header/FooterRow/FooterLabel")
	ok(footer.text.begins_with("换批 "), "页脚显示换批倒计时：%s" % footer.text)
	eq(footer.tooltip_text, "每次买一名，立刻到队友主堡，不占人口", "页脚悬停说明")
	(first.get_node("RowAction_buy_%s" % first_id) as Button).pressed.emit()
	await frames(2)
	eq(int(game.wallet.gold), 400 - first_price, "点第一行：钱扣了实际单价 %d" % first_price)
	ok(hud.rail.is_open(), "抽屉刷新了还开着")
	eq(body.get_child_count(), 2, "刷新后还是两行")
	eq(title.text, "雇佣兵营地 · 3 级 · 金币 %d" % (400 - first_price), "买兵后标题同步余额，等级不变")
	# 换一家
	hud.open_rail("lab")
	await frames(2)
	ok(hud.rail.is_open(), "实验室抽屉开了")
	eq(String(hud._rail_shop), "lab", "_rail_shop 换成 lab")
	eq(title.text, "地精实验室 · 3 级 · 金币 %d" % (400 - first_price), "切到实验室仍共享 3 级威名和余额")
	ok(title.tooltip_text.contains("已是最高级"), "实验室标题提示满级")
	# Esc 关抽屉，商店记号清掉
	var esc := InputEventAction.new()
	esc.action = "pause"
	esc.pressed = true
	tree.root.push_input(esc)
	await frames(1)
	ok(not hud.rail.is_open(), "Esc 关抽屉")
	eq(String(hud._rail_shop), "", "关了以后商店记号清掉")


# ---------------------------------------------------------------------------
# 改了数据行为跟着变
# ---------------------------------------------------------------------------

## 调数值把本批一种兵的价钱改成 99：行上的价钱文字跟着变、买的时候扣 99；目录里登记了这一项、立刻生效
func test_price_follows_data() -> void:
	var game = await _open_game()
	var shops = game.shops
	var tuning = tree.root.get_node("Tuning")
	await _clear_camp(_camp_of("std_merc"))
	var request: Dictionary = shops.mercenary_request()
	var offer: Dictionary = request["rows"]["buy"][0]
	var offer_id := String(offer["id"])
	var offer_key := String(offer["key"])
	# 列表里按 key 找的项，路径写成简写 [footman]（join_path 的规矩，同 guards[nt_troll]）
	var price_path := "shops.mercenary.pool[%s].price" % offer_key
	ok(tuning.has_path(price_path), "雇佣兵的价钱登记在可调目录里（%s）" % price_path)
	var entry: Dictionary = {}
	for item in tuning.entries():
		if String(item.get("path", "")) == price_path:
			entry = item
	eq(String(entry.get("effect", "")), "live", "标的是立刻生效")
	ok(bool(tuning.set_value(price_path, 99.0, false)["ok"]), "把 %s 的价钱改成 99" % offer_key)
	game.wallet.gold = 200
	request = shops.mercenary_request()
	eq(String(_row_of(request, offer_id).get("price_text", "")), "99 金", "行上的价钱文字是 99 金")
	var before: int = game.wallet.gold
	eq(shops.buy_mercenaries(offer_id), true, "买一名 %s" % offer_key)
	eq(int(game.wallet.gold), before - 99, "按新价钱扣 99")
