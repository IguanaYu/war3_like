extends "res://tests/support/test_case.gd"
## V3-14 升级书：两种书的数据和检查、技能点书加了点、随机书只从已学技能的卡里出（不重复、
## 同种子一样、池子空了改成技能点）、非普通据点的随机掉落里有机会是书（普通营地一定不是书、
## 物品栏满了照样掉）、捡到就用（物品栏满也一样）、英雄商店能买（钱少 120 / 220），
## 货架最后两行是书（钱不够灰）、书的小包和小地图点是蓝色的。

const UITheme := preload("res://scripts/ui/ui_theme.gd")
const GroundItemScript := preload("res://scripts/systems/ground_item.gd")
const MinimapScript := preload("res://scripts/ui/minimap.gd")

const TEST_SAVE := "user://test_v3_14_books_save.json"

## 造营地用的空地（照 v3_04 的写法：field 地图东南角，避开了岩石、树、建筑和行军路线）
const SPOT_LIGHT := Vector2(1856, 960)
const SPOT_SHOP := Vector2(1856, 1440)

var game_inst = null
var _save_path: String
var _reports: Array = []           # 收到的战报，按先后来（book_used / card_taken 都要挑）


func setup() -> void:
	World.reset()
	PathGrid.setup(Rect2(0, 0, 2560, 1920))
	World.rng.seed = 61
	tree.paused = false
	# 无头模式下窗口默认不是 1280 x 720，界面按错的尺寸排版
	tree.root.size = Vector2i(1280, 720)
	_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()
	_reports = []
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void:
		_reports.append(payload))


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


func _open_game(seed_value: int = 7):
	game_inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game_inst.level_key = "tutorial"
	game_inst.round_seed_override = seed_value
	tree.root.add_child(game_inst)
	await frames(3)
	return game_inst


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


## 英雄升到 3 级，把前两个技能（暴风雪、水元素）学掉，剩 1 点没用
func _level3_with_two_skills(hero) -> void:
	hero.gain_xp(hero.xp_for_level(3) - hero.xp)
	ok(hero.learn_skill(0), "学了暴风雪")
	ok(hero.learn_skill(1), "学了水元素")


## 清掉教学关的英雄商店营（camp_shop_medium · 中档，实例 ID tutorial_shop）
func _clear_shop(game) -> void:
	for camp in World.camps:
		if is_instance_valid(camp) and String(camp.camp_instance_id) == "tutorial_shop":
			var killer = World.spawn_unit("hu_footman", game.ally_player(), camp.global_position + Vector2(60, 0))
			await frames(2)
			for g in camp.guards.duplicate():
				g.take_damage(99999.0, killer, "spell", true)
			await frames(2)
			return


# ---------------------------------------------------------------------------
# 数据
# ---------------------------------------------------------------------------

## 两本书都在书架上：key、名字、说明、价钱 120 / 220；两个掉落比例在 0 和 1 之间；
## 整份底表装载没有错误（书的检查过了）；改坏的书写法各能查出一条
func test_data() -> void:
	eq(DataRegistry.load_errors.size(), 0, "底表装载没有错误（含 shops.json 的书架检查）")
	var books: Array = DataRegistry.get_shop("hero_shop").get("books", [])
	eq(books.size(), 2, "书架上两本书")
	if books.size() == 2:
		eq(String(books[0].get("key", "")), "book_random", "第一本是随机升级书")
		eq(String(books[1].get("key", "")), "book_point", "第二本是技能点书")
		eq(int(books[0].get("price", 0)), 120, "随机升级书 120 金")
		eq(int(books[1].get("price", 0)), 220, "技能点书 220 金")
	var rules: Dictionary = DataRegistry.equipment_rules.get("rules", {})
	var drop_share := float(rules.get("book_drop_share", -1.0))
	var random_share := float(rules.get("book_random_share", -1.0))
	ok(drop_share >= 0.0 and drop_share <= 1.0, "随机掉落里书的机会在 0 和 1 之间（实际 %s）" % str(drop_share))
	ok(random_share >= 0.0 and random_share <= 1.0, "书里随机书占多少在 0 和 1 之间（实际 %s）" % str(random_share))
	# 正常的商店表再查一遍查不出问题
	eq(DataRegistry.validate_shop_table(DataRegistry.shops.duplicate(true)).size(), 0, "正常的商店表查不出问题")
	# key 不是 book_ 开头
	var doc: Dictionary = DataRegistry.shops.duplicate(true)
	(doc["hero_shop"]["books"] as Array).append({"key": "tome", "name_cn": "名字", "desc": "说明", "price": 10})
	var problems: PackedStringArray = DataRegistry.validate_shop_table(doc)
	eq(problems.size(), 1, "key 不以 book_ 开头：一条错误")
	if problems.size() == 1:
		ok(String(problems[0]).contains("book_"), "点名写明规矩：%s" % problems[0])
	# key 重复
	doc = DataRegistry.shops.duplicate(true)
	(doc["hero_shop"]["books"] as Array).append({"key": "book_random", "name_cn": "名字", "desc": "说明", "price": 10})
	eq(DataRegistry.validate_shop_table(doc).size(), 1, "key 重复：一条错误")
	# 价钱不是正整数
	doc = DataRegistry.shops.duplicate(true)
	(doc["hero_shop"]["books"] as Array).append({"key": "book_extra", "name_cn": "名字", "desc": "说明", "price": 0})
	eq(DataRegistry.validate_shop_table(doc).size(), 1, "价钱 0：一条错误")
	# 名字超过 10 个字
	doc = DataRegistry.shops.duplicate(true)
	(doc["hero_shop"]["books"] as Array).append({"key": "book_extra", "name_cn": "这本书的名字有十一个字", "desc": "说明", "price": 10})
	eq(DataRegistry.validate_shop_table(doc).size(), 1, "名字 11 个字：一条错误")


# ---------------------------------------------------------------------------
# 技能点书
# ---------------------------------------------------------------------------

## 英雄 3 级、学了两个技能剩 1 点：用了以后 2 点；战报有技能点那一行（delta 1、单位"点"）
func test_point_book() -> void:
	var game = await _open_game()
	var hero = game.hero
	_level3_with_two_skills(hero)
	eq(hero.skill_points, 1, "英雄 3 级、学了两个技能，剩 1 点")
	ok(game.use_book("book_point"), "用了技能点书")
	eq(hero.skill_points, 2, "技能点 1 + 1 = 2")
	var used := _reports_of("book_used")
	eq(used.size(), 1, "发了一张 book_used")
	if used.size() == 1:
		var payload: Dictionary = used[0]
		eq(String(payload.get("title", "")), "用了升级书", "标题是'用了升级书'")
		ok(String(payload.get("source_id", "")).begins_with("book:book_point:"), "来源是 book:book_point:序号")
		var line := _line_of(payload, "技能点")
		ok(not line.is_empty(), "卡上有技能点那一行")
		if not line.is_empty():
			eq(String(line.get("audience", "")), "hero", "受众是英雄")
			near(float(line.get("before", 0.0)), 1.0, 0.0001, "前面是 1")
			near(float(line.get("after", 0.0)), 2.0, 0.0001, "后面是 2")
			near(float(line.get("delta", 0.0)), 1.0, 0.0001, "加了 1 点")
			eq(String(line.get("unit", "")), "点", "单位是'点'")
	# 没有这种书
	eq(game.use_book("no_such_book"), false, "不存在的书返回 false")
	eq(hero.skill_points, 2, "用了不存在的书：技能点不变")


# ---------------------------------------------------------------------------
# 随机书：范围
# ---------------------------------------------------------------------------

## 学了暴风雪和水元素、没学光环和传送：拿到的卡的技能只会是这两个之一，
## 同一张卡不出第二次，池子抽空以后返回 ""
func test_random_book_scope() -> void:
	var game = await _open_game()
	var hero = game.hero
	var upgrades = game.skill_upgrades
	_level3_with_two_skills(hero)
	var seen: Array = []
	var skills_seen := {}
	for i in 60:
		var key := String(upgrades.grant_book())
		if key == "":
			break
		ok(not seen.has(key), "同一张卡不出第二次：%s" % key)
		var card: Dictionary = DataRegistry.get_skill_upgrade(key)
		var skill_key := String(card.get("skill", ""))
		ok(skill_key == "blizzard" or skill_key == "water_elemental",
			"只出已学技能的卡：%s（%s）" % [key, skill_key])
		seen.append(key)
		skills_seen[skill_key] = true
	ok(seen.size() >= 10, "池子基本抽空了（拿到 %d 张）" % seen.size())
	var names: Array = skills_seen.keys()
	names.sort()
	eq(names, ["blizzard", "water_elemental"], "两个已学技能的卡都出过")
	eq(String(upgrades.grant_book()), "", "池子抽空以后再拿是空")
	eq(upgrades.owned_cards().size(), seen.size(), "拿到的卡都记在已拿清单里")


## 换 30 个种子：都不出没学的技能（光环、传送）的卡
func test_random_book_never_unlearned() -> void:
	var game = await _open_game()
	var hero = game.hero
	var upgrades = game.skill_upgrades
	_level3_with_two_skills(hero)
	var original_seed: int = upgrades.round_seed
	var got := 0
	for i in 30:
		upgrades.round_seed = 9000 + i
		var key := String(upgrades.grant_book())
		if key == "":
			continue
		got += 1
		var skill_key := String(DataRegistry.get_skill_upgrade(key).get("skill", ""))
		ok(skill_key != "brilliance_aura" and skill_key != "mass_teleport",
			"没学的技能不出卡：%s（%s）" % [key, skill_key])
	upgrades.round_seed = original_seed
	ok(got > 0, "30 个种子里确实拿到了卡（%d 张）" % got)


## 同一个种子、同样的英雄状态：两次开局各用一本，拿到同一张
func test_random_book_same_seed_same_card() -> void:
	var game = await _open_game(11)
	_level3_with_two_skills(game.hero)
	var first: String = String(game.skill_upgrades.grant_book())
	ok(first != "", "第一局拿到了一张（%s）" % first)
	game.free()
	game_inst = null
	var game2 = await _open_game(11)
	_level3_with_two_skills(game2.hero)
	eq(String(game2.skill_upgrades.grant_book()), first, "同种子同状态：拿到同一张")


## 把能拿的卡都先 grant 掉：grant_book 返回 ""，use_book 改成加一点技能点，战报写"改成技能点"
func test_random_book_pool_empty() -> void:
	var game = await _open_game()
	var hero = game.hero
	var upgrades = game.skill_upgrades
	ok(hero.learn_skill(0), "学了暴风雪")
	for key in DataRegistry.skill_upgrades:
		var card: Dictionary = DataRegistry.skill_upgrades[key]
		if String(card.get("skill", "")) == "blizzard":
			ok(upgrades.grant(String(key)), "先拿掉一张：%s" % String(key))
	eq(hero.skill_points, 0, "技能点用完了")
	eq(String(upgrades.grant_book()), "", "池子空了：grant_book 返回空")
	ok(game.use_book("book_random"), "用了随机书")
	eq(hero.skill_points, 1, "没卡可拿：改成技能点 +1")
	var used := _reports_of("book_used")
	eq(used.size(), 1, "发了一张 book_used")
	if used.size() == 1:
		var texts: Array = []
		for line in used[0].get("lines", []):
			texts.append(String(line.get("text", "")))
		ok(String("、".join(texts)).contains("改成技能点"), "战报写了改成技能点：%s" % str(texts))


# ---------------------------------------------------------------------------
# 掉落
# ---------------------------------------------------------------------------

## 书的机会设成 1：非普通据点抽到的全是书（随机书占比 0 → 全是技能点书；1 → 全是随机书）；
## 普通营地 200 次怎么都不掉书；物品栏满了非普通据点照样掉书、普通营地还是换成钱
func test_loot_books() -> void:
	var game = await _open_game()
	var loot = game.item_loot
	var tuning = tree.root.get_node("Tuning")
	ok(bool(tuning.set_value("equipment.drop_chance_by_type.hero_shop", 1.0, false)["ok"]), "商店营的掉落机会设成 1")
	ok(bool(tuning.set_value("equipment.rules.book_drop_share", 1.0, false)["ok"]), "书的机会设成 1")
	ok(bool(tuning.set_value("equipment.rules.book_random_share", 0.0, false)["ok"]), "随机书占比设成 0")
	var camp = World.spawn_camp("camp_shop_medium", SPOT_SHOP)
	await frames(1)
	var point_books := 0
	for i in 20:
		camp.camp_instance_id = "book_point_%d" % i
		if String(loot.roll_for_camp(camp)) == "book_point":
			point_books += 1
	eq(point_books, 20, "占比 0：20 次全是技能点书")
	ok(bool(tuning.set_value("equipment.rules.book_random_share", 1.0, false)["ok"]), "随机书占比设成 1")
	var random_books := 0
	for i in 20:
		camp.camp_instance_id = "book_random_%d" % i
		if String(loot.roll_for_camp(camp)) == "book_random":
			random_books += 1
	eq(random_books, 20, "占比 1：20 次全是随机书")
	# 普通营地那件一定是装备：怎么都不掉书
	var normal = World.spawn_camp("camp_normal_light", SPOT_LIGHT)
	await frames(1)
	var normal_books := 0
	for i in 200:
		normal.camp_instance_id = "normal_%d" % i
		if String(loot.roll_for_camp(normal)).begins_with("book_"):
			normal_books += 1
	eq(normal_books, 0, "普通营地 200 次都不掉书")
	# 物品栏满了：非普通据点照样掉书，普通营地还是换成钱
	for key in ["amulet", "tome", "boots", "ring", "sapphire", "blade"]:
		ok(game.hero.items.add(key), "物品栏放进一件：%s" % key)
	camp.camp_instance_id = "book_full"
	eq(String(loot.roll_for_camp(camp)), "book_random", "物品栏满了照样掉书")
	normal.camp_instance_id = "normal_full"
	eq(String(loot.roll_for_camp(normal)), "gold", "普通营地满了还是换成钱")
	# 真清一次商店营：地上掉一本，清营卡里写"地上有一本：书名"（机会在上面已经设成 1）
	var captures_before := _reports_of("camp_capture").size()
	var killer = World.spawn_unit("hu_footman", game.ally_player(), camp.global_position + Vector2(60, 0))
	await frames(2)
	for g in camp.guards.duplicate():
		g.take_damage(99999.0, killer, "spell", true)
	await frames(2)
	ok(camp.is_captured, "商店营清掉了")
	var items: Array = loot.ground_items()
	eq(items.size(), 1, "地上正好一件")
	if items.size() == 1:
		ok(String(items[0]["key"]).begins_with("book_"), "掉的是一本书（%s）" % String(items[0]["key"]))
	var captures := _reports_of("camp_capture")
	eq(captures.size(), captures_before + 1, "发了一张清营卡")
	if captures.size() > captures_before:
		var line := _line_of(captures[captures.size() - 1], "掉落")
		ok(not line.is_empty() and String(line.get("text", "")).begins_with("地上有一本："),
			"清营卡写'地上有一本：'：%s" % str(line))


# ---------------------------------------------------------------------------
# 捡
# ---------------------------------------------------------------------------

## 地上一本技能点书、英雄走近：书没了、技能点多 1、发 book_used；物品栏 6 格全满也一样
## （随机书捡到就是一张卡）
func test_pickup_book() -> void:
	var game = await _open_game()
	var loot = game.item_loot
	var hero = game.hero
	var node = loot.drop("book_point", hero.global_position + Vector2(40, 0))
	var points_before: int = hero.skill_points
	await seconds(0.6)
	eq(loot.ground_items().size(), 0, "地上的书没了")
	await frames(2)
	ok(not is_instance_valid(node), "地上的节点释放了")
	eq(hero.skill_points, points_before + 1, "捡到就用：技能点 +1")
	eq(_reports_of("book_used").size(), 1, "发了一张 book_used")
	eq(hero.items.used(), 0, "书不进物品栏")
	# 物品栏全满也捡（随机书）：先学一个技能让池子有卡
	ok(hero.learn_skill(0), "学了暴风雪")
	for key in ["amulet", "tome", "boots", "ring", "sapphire", "blade"]:
		ok(hero.items.add(key), "物品栏放进一件：%s" % key)
	eq(hero.items.used(), 6, "六格全满")
	loot.drop("book_random", hero.global_position + Vector2(40, 0))
	await seconds(0.6)
	eq(loot.ground_items().size(), 0, "满了也把书捡了")
	eq(game.skill_upgrades.owned_cards().size(), 1, "随机书直接得一张卡")
	eq(hero.items.used(), 6, "物品栏还是 6 格（书不占格）")


# ---------------------------------------------------------------------------
# 买
# ---------------------------------------------------------------------------

## 清掉英雄商店以后买随机书：钱少 120、花在自己身上 120、拿到一张卡；
## 技能点书 220、加了 1 点；钱不够返回 false、钱和卡都不变
func test_buy_book() -> void:
	var game = await _open_game()
	var shops = game.shops
	var hero = game.hero
	ok(hero.learn_skill(0), "学了暴风雪（池子里有卡）")
	await _clear_shop(game)
	ok(shops.is_open("hero_shop"), "清掉商店：开门了")
	game.wallet.add(1000, "test", true)
	var gold_before: int = game.wallet.gold
	var spent_before: int = game.wallet.spent_on_self
	var owned_before: int = game.skill_upgrades.owned_cards().size()
	_reports.clear()
	ok(shops.buy_book("book_random"), "买了随机书")
	eq(int(game.wallet.gold), gold_before - 120, "钱少了 120")
	eq(game.wallet.spent_on_self, spent_before + 120, "花在自己身上的多了 120")
	eq(game.skill_upgrades.owned_cards().size(), owned_before + 1, "拿到一张卡")
	eq(_reports_of("book_used").size(), 1, "发了一张 book_used")
	eq(_reports_of("card_taken").size(), 1, "跟着发了一张 card_taken")
	# 技能点书
	gold_before = game.wallet.gold
	var points_before: int = hero.skill_points
	ok(shops.buy_book("book_point"), "买了技能点书")
	eq(int(game.wallet.gold), gold_before - 220, "钱少了 220")
	eq(hero.skill_points, points_before + 1, "技能点 +1")
	# 钱不够
	game.wallet.gold = 50
	owned_before = game.skill_upgrades.owned_cards().size()
	eq(shops.buy_book("book_random"), false, "钱不够：买不成")
	eq(int(game.wallet.gold), 50, "钱没变")
	eq(game.skill_upgrades.owned_cards().size(), owned_before, "卡也没多")
	eq(shops.buy_book("book_no_such"), false, "书架上没有的买不成")


## 货架："买"页最后两行是书（顺序照数据），标签"升级书"、友军蓝、价钱文字；钱不够时灰
func test_shop_shelf() -> void:
	var game = await _open_game()
	await _clear_shop(game)
	game.wallet.add(1000, "test", true)
	var request: Dictionary = game.shops.hero_shop_request()
	var rows: Array = request["rows"]["buy"]
	ok(rows.size() >= 2, "买页有货")
	var first: Dictionary = rows[rows.size() - 2]
	var second: Dictionary = rows[rows.size() - 1]
	eq(String(first.get("id", "")), "book_random", "倒数第二行是随机书")
	eq(String(second.get("id", "")), "book_point", "最后一行是技能点书")
	eq(String(first.get("tag", "")), "升级书", "标签是升级书")
	# 显示名不带"升级书："前缀（V3-13 修：标签已经写了升级书，再带一遍抽屉里放不下）
	eq(String(first.get("name", "")), "随机升级", "随机书的行名是'随机升级'")
	eq(String(second.get("name", "")), "技能点", "技能点书的行名是'技能点'")
	eq(Color(first.get("tag_color", Color.WHITE)), UITheme.COLOR_ALLY, "标签是友军蓝")
	eq(String(first.get("price_text", "")), "120 金", "价钱文字 120 金")
	eq(String(second.get("price_text", "")), "220 金", "价钱文字 220 金")
	eq(bool(first.get("disabled", true)), false, "钱够：能买")
	eq(String(first.get("action_label", "")), "买", "按钮是买")
	# 钱不够：两本都灰，原因金币不够；装备行不受影响
	game.wallet.gold = 50
	request = game.shops.hero_shop_request()
	rows = request["rows"]["buy"]
	eq(bool(rows[rows.size() - 2].get("disabled", false)), true, "钱不够：随机书灰了")
	eq(String(rows[rows.size() - 2].get("disabled_reason", "")), "金币不够", "原因金币不够")
	eq(bool(rows[rows.size() - 1].get("disabled", false)), true, "钱不够：技能点书也灰了")
	# 装备的行还在书的前面
	var equipment_rows := 0
	for row in rows:
		if not String(row.get("id", "")).begins_with("book_"):
			equipment_rows += 1
	eq(rows.size() - equipment_rows, 2, "书只有两行，前面的都是装备")


# ---------------------------------------------------------------------------
# 界面
# ---------------------------------------------------------------------------

## 地上的书：小包颜色友军蓝、中间写"书"（装备照档位、写 short 那个字）；
## 小地图的点：书友军蓝、装备金黄；书掉在地上以后地上清单里有它（小地图照这个画）
func test_ui_colors() -> void:
	var book: Node2D = GroundItemScript.new()
	book.setup("book_random", Vector2.ZERO)
	eq(book.pack_color(), UITheme.COLOR_ALLY, "书的小包是友军蓝")
	eq(String(book.pack_text()), "书", "书的小包中间写'书'")
	book.setup("amulet", Vector2.ZERO)
	eq(book.pack_color(), Color(0.86, 0.86, 0.82), "过渡装备还是灰白")
	eq(String(book.pack_text()), "力", "装备写 short 那个字")
	book.free()
	var minimap: Control = MinimapScript.new()
	eq(minimap.item_dot_color("book_point"), MinimapScript.BOOK_COLOR, "小地图上书是蓝点")
	eq(minimap.item_dot_color("amulet"), MinimapScript.LOOT_COLOR, "小地图上装备还是金黄点")
	minimap.free()
	# 书掉在地上：地上清单里有它（key 以 book_ 开头，小地图照 key 选颜色）
	var game = await _open_game()
	game.item_loot.drop("book_point", game.hero.global_position + Vector2(80, 0))
	var items: Array = game.item_loot.ground_items()
	eq(items.size(), 1, "地上有一本书")
	if items.size() == 1:
		ok(String(items[0]["key"]).begins_with("book_"), "地上清单里是书的 key")
		eq(game.hud.minimap.item_dot_color(String(items[0]["key"])), MinimapScript.BOOK_COLOR,
			"小地图会把它画成蓝点")
