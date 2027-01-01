extends "res://tests/support/test_case.gd"
## V4-05 验收（装备可以重复买，效果叠加）——商店这一半。规格：docs/plans/v4/05_装备重复买.md。
## 同一件能反复买；货架那一行不灰、第二行说明前面带“已有 N”；买不成的原因只剩“金币不够”“物品栏满了”；
## 局外带进来的那件也能再买；卖掉一件再买；掉落还是不掉英雄已有的。
## 用 main.tscn 开教学关（种子 7）。存档指到测试文件，不碰玩家的真存档。

const TEST_SAVE := "user://test_v4_05_shop_save.json"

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


func test_buy_the_same_item_twice() -> void:
	var game = await _open_game()
	var shops = game.shops
	var hero = game.hero
	await _clear_shop()
	game.wallet.gold = 300
	eq(shops.buy("amulet"), true, "第一次买力量护符")
	eq(int(game.wallet.gold), 240, "240 金")
	eq(shops.buy("amulet"), true, "第二次买力量护符（V4-05）")
	eq(int(game.wallet.gold), 180, "180 金")
	eq(hero.items.count("amulet"), 2, "物品栏里两件力量护符")
	eq(hero.items.used(), 2, "占了两格")
	eq(_reports.size(), 2, "两张 item_bought")
	if _reports.size() == 2:
		eq(String(_reports[0].get("source_id", "")), "shop:hero_shop:buy:amulet:1", "第一张来源 :1")
		eq(String(_reports[1].get("source_id", "")), "shop:hero_shop:buy:amulet:2", "第二张来源 :2（连号）")
	near(hero.max_hp(), 450.0 + 300.0, 0.001, "大法师两件力量护符：血上限 +300")


func test_shelf_row_shows_how_many_owned() -> void:
	var game = await _open_game()
	var shops = game.shops
	var hero = game.hero
	await _clear_shop()
	game.wallet.gold = 1000
	var row := _row_of(shops, "amulet")
	ok(not row.is_empty(), "货架上列着力量护符")
	if not row.is_empty():
		eq(String(row["name"]), "力量护符", "标题是装备名")
		eq(int(row.get("owned", -1)), 0, "没买过：owned 是 0")
		eq(bool(row["disabled"]), false, "不灰")
		eq(String(row["disabled_reason"]), "", "没有灰的原因")
	eq(shops.buy("amulet"), true, "买一件")
	row = _row_of(shops, "amulet")
	if not row.is_empty():
		eq(int(row.get("owned", -1)), 1, "买过一次：owned 是 1")
		eq(bool(row["disabled"]), false, "有了也不灰（V4-05）")
	eq(shops.buy("amulet"), true, "再买一件")
	row = _row_of(shops, "amulet")
	if not row.is_empty():
		eq(int(row.get("owned", -1)), 2, "买过两次：owned 是 2")
		eq(String(row["name"]), "力量护符", "标题还是装备名（后缀不放在标题里：底栏里会被截）")
	# 别的行没有后缀
	row = _row_of(shops, "tome")
	if not row.is_empty():
		eq(String(row["name"]), "智慧之书", "没买过的行没有后缀")
		eq(int(row.get("owned", -1)), 0, "没买过的 owned 是 0")
	# 没有“已拥有”这个灰态了：每一行的 disabled_reason 只会是这两种
	for r in shops.hero_shop_request()["rows"]["buy"]:
		var reason := String(r["disabled_reason"])
		ok(reason == "" or reason == "金币不够" or reason == "物品栏满了", "行 %s 的原因“%s”是认识的那几种" % [String(r["id"]), reason])


## 界面：开着的面板里，力量护符那一行的第二行写着“已有 2 · 力量 +6”，标题还是“过渡 · 力量护符”、没有被截。
## 后缀不放在标题里——V3-23 的底栏里标题那一行只有二百来像素宽，放在那里会被截成“已有…”（截图查出来的）
func test_panel_row_shows_owned_in_the_second_line() -> void:
	var game = await _open_game()
	var shops = game.shops
	var hero = game.hero
	await _clear_shop()
	game.wallet.gold = 1000
	eq(shops.buy("amulet"), true, "买一件")
	eq(shops.buy("amulet"), true, "再买一件")
	var rail = game.hud.rail
	rail.show_shop(shops.hero_shop_request())
	await frames(2)
	var body: Node = rail.get_node("Panel/Box/BodyScroll/BodyBox")
	var row: Control = body.get_node_or_null("Row_buy_amulet")
	ok(row != null, "面板里有力量护符那一行")
	if row == null:
		rail.close()
		return
	var title: Label = row.get_node("RowInfo/RowTitleLabel")
	var desc: Label = row.get_node("RowInfo/RowDescLabel")
	eq(title.text, "过渡 · 力量护符", "标题是档位加名字，没有后缀")
	eq(desc.text, "已有 2 · 力量 +6", "第二行说明的前面写着已有几件")
	# 标题在这一行里放得下（没有被截成“…”）：量出来的宽不超过它拿到的宽
	await tree.process_frame
	await tree.process_frame
	ok(title.get_theme_font("font").get_string_size(title.text, HORIZONTAL_ALIGNMENT_LEFT, -1, title.get_theme_font_size("font_size")).x <= title.size.x + 0.5,
		"标题没有被截（要 %.0f 像素，有 %.0f）" % [
			title.get_theme_font("font").get_string_size(title.text, HORIZONTAL_ALIGNMENT_LEFT, -1, title.get_theme_font_size("font_size")).x, title.size.x])
	rail.close()


func test_buy_failures() -> void:
	var game = await _open_game()
	var shops = game.shops
	var hero = game.hero
	await _clear_shop()
	# 钱不够
	game.wallet.gold = 10
	eq(shops.buy("amulet"), false, "钱不够：买不成")
	var row := _row_of(shops, "amulet")
	if not row.is_empty():
		eq(bool(row["disabled"]), true, "灰")
		eq(String(row["disabled_reason"]), "金币不够", "原因：金币不够")
	# 物品栏满（其中有一件力量护符）：灰的原因是“物品栏满了”，不是“已拥有”
	game.wallet.gold = 1000
	for key in ["amulet", "tome", "boots", "ring", "sapphire", "blade"]:
		ok(hero.items.add(key), "物品栏放进一件：%s" % key)
	eq(hero.items.used(), 6, "六格全满")
	eq(shops.buy("amulet"), false, "物品栏满：买不成")
	eq(int(game.wallet.gold), 1000, "钱没变")
	row = _row_of(shops, "amulet")
	if not row.is_empty():
		eq(bool(row["disabled"]), true, "灰")
		eq(String(row["disabled_reason"]), "物品栏满了", "有了、又满了：原因是物品栏满了（V4-05 起不是“已拥有”）")
		eq(int(row.get("owned", -1)), 1, "owned 是 1")
	eq(shops.buy("regen_ring"), false, "没有的、物品栏满：也买不成")


func test_the_carried_item_can_be_bought_again() -> void:
	# 局外带一件力量护符开局（V3-15 的 gen_1）：它占着 0 号格。货架上照样列着、不灰，买了以后两件
	SaveData.equipped = ["amulet"]
	var game = await _open_game()
	var shops = game.shops
	var hero = game.hero
	eq(hero.items.slots[0], "amulet", "开局带的在 0 号格")
	await _clear_shop()
	game.wallet.gold = 300
	var row := _row_of(shops, "amulet")
	ok(not row.is_empty(), "局外带的那件也在货架上（V4-05 起不再从货架上去掉）")
	if not row.is_empty():
		eq(bool(row["disabled"]), false, "不灰")
		eq(int(row.get("owned", -1)), 1, "owned 是 1")
	eq(shops.buy("amulet"), true, "再买一件")
	eq(hero.items.count("amulet"), 2, "两件力量护符")
	near(hero.max_hp(), 450.0 + 300.0, 0.001, "血上限 +300")


func test_sell_one_then_buy_again() -> void:
	var game = await _open_game()
	var shops = game.shops
	var hero = game.hero
	await _clear_shop()
	game.wallet.gold = 300
	eq(shops.buy("amulet"), true, "买第一件")
	eq(shops.buy("amulet"), true, "买第二件")
	game.wallet.gold = 100
	var hp_two: float = hero.max_hp()
	eq(shops.sell(0), true, "卖掉 0 号格")
	eq(hero.items.count("amulet"), 1, "剩一件")
	near(hero.max_hp(), hp_two - 150.0, 0.001, "血上限按一件算")
	eq(int(game.wallet.gold), 130, "钱加了卖价 30")
	eq(_reports.size(), 3, "两张 item_bought、一张 item_sold")
	var sell_report: Dictionary = _reports[2] if _reports.size() == 3 else {}
	eq(String(sell_report.get("kind", "")), "item_sold", "第三张是 item_sold")
	eq(shops.buy("amulet"), true, "再买一件（160 金够）")
	eq(hero.items.count("amulet"), 2, "又是两件")
	eq(hero.items.slots[0], "amulet", "放进腾出来的 0 号格")
	near(hero.max_hp(), hp_two, 0.001, "血上限回到两件的数")


func test_drops_still_skip_what_the_hero_has() -> void:
	# 掉落的规矩没动：英雄带着力量护符时，掉落的候选里没有它（要第二件去商店买）
	var game = await _open_game()
	var hero = game.hero
	await _clear_shop()
	ok(hero.items.add("amulet"), "英雄带上一件力量护符")
	var loot = game.item_loot
	for i in 40:
		var key: String = loot._pick_from_tier("transitional", World.rng)
		ok(key != "amulet", "第 %d 次抽样不是力量护符（抽到 %s）" % [i + 1, key])
		if key == "amulet":
			break
