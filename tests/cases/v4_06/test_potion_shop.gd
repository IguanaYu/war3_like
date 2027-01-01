extends "res://tests/support/test_case.gd"
## V4-06 验收（消耗品）——商店这一半。规格：docs/plans/v4/06_消耗品.md 第 4 节 shops.gd。
## 货架上一直挂着两种药水（不受档位限制，轻档也卖；排在装备后面、升级书前面）；
## 买了往已有的一格里叠，一格最多 5 个；灰的原因只有“金币不够”“物品栏满了”；
## 卖页不列药水（药水不回收）。界面和点格子用是下一块。
## 用 main.tscn 开教学关（种子 7，照 v4_05 的写法），清掉它自己的商店营（中档）：药水行不看货架档位，
## 数据里的英雄商店营只有中档和重档两档，重档的也在 v3_05 的 test_stock_rows 里查。存档指到测试文件，不碰玩家的真存档。

const TEST_SAVE := "user://test_v4_06_shop_save.json"

var game_inst = null
var _save_path: String
var _reports: Array = []           # item_bought / item_sold 战报


func setup() -> void:
	World.reset()
	PathGrid.setup(Rect2(0, 0, 2560, 1920))
	World.rng.seed = 29
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()
	_reports = []
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void:
		var kind := String(payload.get("kind", ""))
		if kind == "item_bought" or kind == "item_sold":
			_reports.append(payload))


func teardown() -> void:
	super.teardown()
	tree.paused = false
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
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


func _camp_of(instance_id: String):
	for camp in World.camps:
		if is_instance_valid(camp) and String(camp.camp_instance_id) == instance_id:
			return camp
	return null


## 替英雄清掉教学关的英雄商店营（camp_shop_medium · 中档，实例 ID tutorial_shop）
func _clear_shop() -> void:
	var camp = _camp_of("tutorial_shop")
	ok(camp != null, "教学关有 tutorial_shop")
	if camp == null:
		return
	var killer = World.spawn_unit("hu_footman", game_inst.ally_player(), camp.global_position + Vector2(60, 0))
	await frames(2)
	for g in camp.guards.duplicate():
		g.take_damage(99999.0, killer, "spell", true)
	await frames(2)


func _row_of(shops, id: String) -> Dictionary:
	for row in shops.hero_shop_request()["rows"]["buy"]:
		if String(row["id"]) == id:
			return row
	return {}


## 战报里金币那一行的 delta（没有这行返回 null）
func _gold_delta(report: Dictionary):
	for line in report.get("lines", []):
		if String(line.get("label", "")) == "金币":
			return line.get("delta", null)
	return null


func test_potions_always_on_the_shelf() -> void:
	var game = await _open_game()
	var shops = game.shops
	# 开门以前：买页是空的
	eq((shops.hero_shop_request()["rows"]["buy"] as Array).size(), 0, "商店没开门时买页是空的")
	# 清掉教学关自己的商店营（中档）：药水行不看货架档位，商店一开门就有
	await _clear_shop()
	eq(String(shops.best_tier("hero_shop")), "medium", "开门的是中档商店")
	# 开局的钱不够买药水：先把钱包填上，再看货架的行（灰的原因只看钱和格子）
	game.wallet.gold = 1000
	var rows: Array = shops.hero_shop_request()["rows"]["buy"]
	var ids := []
	for r in rows:
		ids.append(String(r["id"]))
	ok(ids.has("potion_heal") and ids.has("potion_mana"), "货架上有两种药水")
	ok(not ids.has("frost_staff"), "中档货架没有流派装备（药水不跟着档位走：冰霜法杖要重档才有，药水不用）")
	# 排在装备后面、升级书前面；价钱从便宜到贵（治疗 100 在前、魔法 150 在后）
	var heal_i := ids.find("potion_heal")
	var mana_i := ids.find("potion_mana")
	var book_i := ids.find("book_random")
	var equip_last := -1
	for i in rows.size():
		var id := String(rows[i]["id"])
		if id != "potion_heal" and id != "potion_mana" and id != "book_random" and id != "book_point":
			equip_last = i
	ok(heal_i == equip_last + 1 and mana_i == heal_i + 1,
		"药水排在装备后面、从便宜到贵（装备末行 %d、治疗 %d、魔法 %d）" % [equip_last, heal_i, mana_i])
	ok(book_i == mana_i + 1, "药水排在升级书前面（升级书在 %d）" % book_i)
	for key in ["potion_heal", "potion_mana"]:
		var row := _row_of(shops, key)
		if not row.is_empty():
			eq(String(row["tag"]), "消耗品", "%s 的标签是消耗品" % key)
			eq(int(row.get("owned", -1)), 0, "%s 没买过：owned 是 0" % key)
			eq(bool(row["disabled"]), false, "%s 不灰" % key)
			eq(String(row["disabled_reason"]), "", "%s 没有灰的原因" % key)


func test_buy_and_stack() -> void:
	var game = await _open_game()
	var shops = game.shops
	var hero = game.hero
	await _clear_shop()
	game.wallet.gold = 150
	eq(shops.buy("potion_mana"), true, "150 金买一个魔法药水")
	eq(int(game.wallet.gold), 0, "剩 0 金")
	eq(hero.items.count("potion_mana"), 1, "count 是 1")
	eq(hero.items.used(), 1, "占 1 格")
	game.wallet.gold = 1000
	for i in 4:
		eq(shops.buy("potion_mana"), true, "第 %d 个买到了" % (i + 2))
	eq(hero.items.count("potion_mana"), 5, "叠成 5 个")
	eq(hero.items.used(), 1, "还是 1 格")
	eq(hero.items.counts[0], 5, "0 号格叠满 5 个")
	eq(shops.buy("potion_mana"), true, "第 6 个买到了")
	eq(String(hero.items.slots[1]), "potion_mana", "第 6 个开 1 号格")
	eq(hero.items.counts[1], 1, "1 号格是 1 个")
	eq(_reports.size(), 6, "六张 item_bought 卡")
	if _reports.size() == 6:
		for i in 6:
			eq(String(_reports[i].get("source_id", "")), "shop:hero_shop:buy:potion_mana:%d" % (i + 1),
				"第 %d 张的来源连号" % (i + 1))
			eq(_gold_delta(_reports[i]), -150, "第 %d 张的金币 delta 是 -150" % (i + 1))


func test_buy_potion_failures() -> void:
	var game = await _open_game()
	var shops = game.shops
	var hero = game.hero
	await _clear_shop()
	# 钱不够
	game.wallet.gold = 10
	var row := _row_of(shops, "potion_mana")
	if not row.is_empty():
		eq(bool(row["disabled"]), true, "灰")
		eq(String(row["disabled_reason"]), "金币不够", "原因：金币不够")
	eq(shops.buy("potion_mana"), false, "钱不够：买不成")
	eq(int(game.wallet.gold), 10, "钱没变")
	eq(hero.items.count("potion_mana"), 0, "数量没变")
	# 六格都占了、药水格也叠满：物品栏满了
	game.wallet.gold = 1000
	for key in ["amulet", "tome", "boots", "ring", "sapphire"]:
		ok(hero.items.add(key), "物品栏放进一件：%s" % key)
	for i in 5:
		ok(hero.items.add("potion_mana"), "魔法药水放进第 %d 个" % (i + 1))
	eq(hero.items.used(), 6, "六格都占了")
	eq(hero.items.counts[5], 5, "药水格叠满 5 个")
	row = _row_of(shops, "potion_mana")
	if not row.is_empty():
		eq(bool(row["disabled"]), true, "灰")
		eq(String(row["disabled_reason"]), "物品栏满了", "叠满了也没有空格：原因是物品栏满了")
		eq(int(row.get("owned", -1)), 5, "owned 是 5")
	eq(shops.buy("potion_mana"), false, "叠满了：买不成")
	row = _row_of(shops, "potion_heal")
	if not row.is_empty():
		eq(bool(row["disabled"]), true, "别的药水也灰")
		eq(String(row["disabled_reason"]), "物品栏满了", "原因也是物品栏满了")
	eq(shops.buy("potion_heal"), false, "没有空格：也买不成")
	eq(int(game.wallet.gold), 1000, "钱没变")
	eq(hero.items.count("potion_mana"), 5, "数量没变")


func test_sell_page_has_no_potions() -> void:
	var game = await _open_game()
	var shops = game.shops
	var hero = game.hero
	await _clear_shop()
	ok(hero.items.add("potion_mana"), "带一瓶魔法药水")
	ok(hero.items.add("ring"), "带一件生命戒指")
	var sell_rows: Array = shops.hero_shop_request()["rows"]["sell"]
	eq(sell_rows.size(), 1, "卖页只有装备那一行")
	if sell_rows.size() == 1:
		eq(String(sell_rows[0]["name"]), "生命戒指", "卖页列的是装备")
		eq(String(sell_rows[0]["id"]), "1", "生命戒指在 1 号格（药水那格没有列出来）")


## 界面：面板里药水那一行第二行写着“已有 2 · …”；物品格的文字是 short、右下角小字是数量、
## 提示带“点一下用掉一个”；点格子英雄回蓝、数量减 1、小字跟着变、发一条“喝了……”的提示
func test_potion_ui() -> void:
	var game = await _open_game()
	var shops = game.shops
	var hero = game.hero
	await _clear_shop()
	game.wallet.gold = 1000
	eq(shops.buy("potion_mana"), true, "买了第一个魔法药水")
	eq(shops.buy("potion_mana"), true, "买了第二个魔法药水")
	eq(hero.items.counts[0], 2, "叠成 2 个")
	# 抽屉面板里药水那一行
	var rail = game.hud.rail
	rail.show_shop(shops.hero_shop_request())
	await frames(2)
	var body: Node = rail.get_node("Panel/Box/BodyScroll/BodyBox")
	var row: Control = body.get_node_or_null("Row_buy_potion_mana")
	ok(row != null, "面板里有魔法药水那一行")
	if row != null:
		var desc: Label = row.get_node("RowInfo/RowDescLabel")
		ok(String(desc.text).begins_with("已有 2 · 喝一个回 125 蓝"), "第二行以已有 2 开头：%s" % String(desc.text))
	# 物品格的样子
	var slot = game.hud.item_slots[0]
	eq(String(slot.text), "蓝", "格子的字是 short 那个字")
	eq(String(slot._count_label.text), "2", "右下角小字是 2")
	ok(String(slot.tooltip_text).begins_with("魔法药水（2 个）"), "提示第一行是名字（N 个）：%s" % String(slot.tooltip_text))
	ok(String(slot.tooltip_text).contains("点一下用掉一个"), "提示带着用法那句")
	# 点一下用掉一个
	hero.mana = 100.0
	var alerts: Array = []
	listen(EventBus.alert, func(text: String, _pos: Vector2) -> void: alerts.append(String(text)))
	slot.pressed.emit()
	await frames(2)
	near(hero.mana, 225.0, 2.0, "点一下回 125 蓝（100 到 225）")
	eq(hero.items.counts[0], 1, "数量减到 1")
	eq(String(slot._count_label.text), "", "1 个不显示小字")
	eq(alerts.size(), 1, "发了一条提示")
	if alerts.size() == 1:
		ok(String(alerts[0]).contains("喝了 魔法药水") and String(alerts[0]).contains("125 蓝"),
			"提示写着喝了魔法药水、125 蓝：%s" % String(alerts[0]))
	rail.close()


## 点格子用：蓝 100 点一下到 225，再点喝到回满；满蓝以后再点数量不减、提示“蓝是满的”。
## 大法师满蓝是 405：100 +125 → 225，+125 → 350，+125 → 405（clamp 到满），所以要 4 瓶才点得完
func test_click_slot_to_use() -> void:
	var game = await _open_game()
	var shops = game.shops
	var hero = game.hero
	await _clear_shop()
	game.wallet.gold = 1000
	for i in 4:
		eq(shops.buy("potion_mana"), true, "第 %d 瓶买到了" % (i + 1))
	eq(hero.items.counts[0], 4, "0 号格叠了 4 瓶")
	await frames(2)   # 等 HUD 把格子刷新出来（refresh 每帧跑一次；点的是画出来的按钮）
	var slot = game.hud.item_slots[0]
	var alerts: Array = []
	listen(EventBus.alert, func(text: String, _pos: Vector2) -> void: alerts.append(String(text)))
	hero.mana = 100.0
	slot.pressed.emit()
	await frames(2)
	near(hero.mana, 225.0, 2.0, "点一下回 125（到 225）")
	eq(hero.items.counts[0], 3, "剩 3 瓶")
	slot.pressed.emit()
	await frames(2)
	near(hero.mana, 350.0, 2.0, "再点一下到 350")
	eq(hero.items.counts[0], 2, "剩 2 瓶")
	slot.pressed.emit()
	await frames(2)
	ok(hero.mana >= hero.max_mana() - 0.01, "第三下喝到回满（405 封顶）")
	eq(hero.items.counts[0], 1, "剩 1 瓶")
	slot.pressed.emit()
	await frames(2)
	ok(hero.mana >= hero.max_mana() - 0.01, "满蓝时再点蓝没变")
	eq(hero.items.counts[0], 1, "数量不减")
	ok(alerts.size() >= 1 and String(alerts[alerts.size() - 1]) == "蓝是满的",
		"最后一条提示是蓝是满的：%s" % str(alerts))
