extends "res://tests/support/test_case.gd"
## PT-02 代打机器人用 V3 玩法的测试（2026-12-15 加）：技能卡、装备、升级书、雇佣兵、队友科技、开矿
## 六样东西各有一个开关，默认全关；关着时一样都不碰，打开一样做一样。
## 没有规格，做法记在 docs/plans/PROGRESS.md 的回执 61 里。
## 起正式关卡的测试把存档指到别的文件，别写玩家的真存档。
## 监听了这一局对象上的信号（skill_upgrades、expansions 的 state_changed）的用例只开一局：
## 重开一局以后收尾时那个对象已经没了，teardown 里 is_connected 会报错

const Bot := preload("res://scripts/dev/player_bot.gd")
const MAIN := preload("res://scenes/main.tscn")
const TEST_SAVE := "user://test_pt_02_systems_save.json"
const SWITCHES := ["use_cards", "use_shop", "use_books", "use_mercenaries", "use_lab", "use_expansion"]

var game: Node = null
var bot: Node = null
var real_save_path: String = ""


func setup() -> void:
	World.reset()
	GameClock.reset()
	World.rng.seed = 20261128
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	real_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()


func teardown() -> void:
	super.teardown()
	if bot != null and is_instance_valid(bot):
		bot.free()
	bot = null
	if game != null and is_instance_valid(game):
		game.free()
	game = null
	tree.paused = false
	World.reset()
	GameClock.reset()
	SaveData.file_path = real_save_path
	SaveData.load_data()


## merged() 的结果，先断言 errors 是空的，返回合并后的参数（含 name）
func _profile(key: String, overrides: Dictionary) -> Dictionary:
	var result: Dictionary = Bot.merged(key, overrides)
	ok(result["errors"].is_empty(), "画像 %s 合并没有错误（%s）" % [key, str(result["errors"])])
	return result["profile"]


## 开一局（重开时先清掉上一局的世界、机器人、关卡场景）
func _open_level(key: String, hero_key: String = "hu_archmage") -> void:
	if bot != null and is_instance_valid(bot):
		bot.free()
	bot = null
	if game != null and is_instance_valid(game):
		game.free()
	game = null
	World.reset()
	GameClock.reset()
	World.rng.seed = 20261128
	game = MAIN.instantiate()
	game.level_key = key
	game.hero_key = hero_key
	game.round_seed_override = 20261128
	tree.root.add_child(game)


func _attach_bot(profile_data: Dictionary) -> void:
	bot = Bot.new()
	bot.name = "PlayerBot"
	game.add_child(bot)
	bot.setup(game, profile_data, 20261128)


func _find_camp(id: String):
	for camp in World.camps:
		if is_instance_valid(camp) and String(camp.camp_instance_id) == id:
			return camp
	return null


## 用一个友军步兵当击杀者清掉一个营地（照 tests/cases/v3_05/test_hero_shop.gd 的做法：
## 人要站在营地圈里，圈外守卫挡伤害）。这是测试替队友清营，好把商店和分矿打开；不是机器人的行为
func _clear_camp(camp) -> void:
	ok(camp != null, "找到了营地")
	if camp == null:
		return
	var killer = World.spawn_unit("hu_footman", game.ally_player(), camp.global_position + Vector2(60, 0))
	await frames(2)
	for guard in camp.guards.duplicate():
		if is_instance_valid(guard):
			guard.take_damage(99999.0, killer, "spell", true)
	await frames(2)
	ok(camp.is_captured, "测试把营地清掉了（%s）" % String(camp.camp_instance_id))


## 轨迹里某种 kind 的行
func _trace_rows(kind: String) -> Array:
	var rows: Array = []
	for row in bot.trace():
		if row is Dictionary and String(row.get("kind", "")) == kind:
			rows.append(row)
	return rows


## 一家商店货架上不灰的行里最贵（或最便宜）的价钱；英雄商店不算升级书和药水（V4-06 起药水
## 在装备表里、但归 use_potions 管，机器人买装备不碰它）；没有返回 -1
func _shelf_price(shop_type: String, cheapest: bool) -> int:
	var request: Dictionary = game.shops.call("%s_request" % shop_type)
	var best := -1
	for row in request["rows"]["buy"]:
		if bool(row["disabled"]):
			continue
		if shop_type == "hero_shop":
			var item: Dictionary = DataRegistry.get_equipment(String(row["id"]))
			if item.is_empty() or String(item.get("kind", "")) == "consumable":
				continue
		var price := int(String(row["price_text"]).split(" ")[0])
		var better := price > best if not cheapest else price < best
		if best < 0 or better:
			best = price
	return best


## 盯着战报，数某种 kind 发了几次。返回一个下标 0 是计数的数组
func _count_feedback(kind: String) -> Array:
	var counter := [0]
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void:
		if String(payload.get("kind", "")) == kind:
			counter[0] += 1)
	return counter


## 盯着分矿的状态，每次变了记一笔。返回状态清单
func _watch_expansion() -> Array:
	var seen: Array = []
	listen(game.expansions.state_changed, func() -> void:
		var status := String(game.expansions.status())
		if seen.is_empty() or String(seen[seen.size() - 1]) != status:
			seen.append(status))
	return seen


# ---------------------------------------------------------------------------
# 开关
# ---------------------------------------------------------------------------

## 六个开关默认都是关的，三个画像都没有自己打开；--bot 能打开，没打开的还是关的
func test_switches_off_by_default() -> void:
	await frames(2)
	for key in ["expert", "average", "novice"]:
		var params: Dictionary = _profile(key, {})
		for name in SWITCHES:
			eq(bool(params[name]), false, "%s 的 %s 默认是关的" % [key, name])
		# 打开开关不用再改别的：挑法的参数每个画像都有
		for name in ["card_pick", "card_delay_seconds", "shop_pick", "book_pick",
				"spend_cooldown_seconds", "gold_reserve", "expansion_delay_seconds"]:
			ok(params.has(name), "%s 的表里有 %s" % [key, name])
	var on: Dictionary = _profile("expert", {"use_cards": true, "use_shop": true})
	eq(bool(on["use_cards"]), true, "--bot use_cards=true 能打开")
	eq(bool(on["use_shop"]), true, "--bot use_shop=true 能打开")
	eq(bool(on["use_books"]), false, "没打开的还是关的")


## 开关全关：三家商店开着、钱够、有待选的技能卡、能开矿，机器人也不买、不选、不下令
func test_switches_off_bot_leaves_them_alone() -> void:
	await frames(2)
	_open_level("standard")
	game.wallet.add(2000, "test")
	await _clear_camp(_find_camp("std_shop"))
	await _clear_camp(_find_camp("std_merc"))
	await _clear_camp(_find_camp("std_lab"))
	await _clear_camp(_find_camp("std_mine"))
	ok(game.shops.is_open("hero_shop"), "英雄商店开着（前置：测试替队友清了商店营）")
	ok(game.shops.is_open("mercenary"), "雇佣兵营地开着（前置）")
	ok(game.shops.is_open("lab"), "实验室开着（前置）")
	eq(game.expansions.status(), "ready", "能开矿了（前置：测试替队友清了分矿营）")
	_attach_bot(_profile("expert", {}))
	await seconds(8)
	ok(game.skill_upgrades.pending_count() >= 1, "有待选的技能卡放着没动（%d 份）" % game.skill_upgrades.pending_count())
	eq(game.skill_upgrades.owned_cards().size(), 0, "技能卡一张没拿")
	eq(int(game.wallet.spent_on_self), 0, "没给自己花钱")
	eq(int(game.wallet.spent_on_ally), 0, "没给队友花钱")
	eq(game.expansions.status(), "ready", "没下令开矿")
	for kind in ["card", "buy", "book", "expansion"]:
		eq(_trace_rows(kind).size(), 0, "轨迹里没有 %s 的行" % kind)


# ---------------------------------------------------------------------------
# 技能卡
# ---------------------------------------------------------------------------

## 开了 use_cards：英雄学完技能出现待选，机器人选走一张，拿的是三张里最好的那张
func test_picks_cards() -> void:
	await frames(2)
	_open_level("tutorial")
	_attach_bot(_profile("expert", {"use_cards": true}))
	# 待选一出来先记下它原来是哪三张（选走以后这一份就没了）
	var offers: Array = []
	listen(game.skill_upgrades.state_changed, func() -> void:
		if game.skill_upgrades.pending_count() > offers.size():
			offers.append(game.skill_upgrades.first_pending().duplicate(true)))
	await seconds(3)
	var owned: Array = game.skill_upgrades.owned_cards()
	eq(owned.size(), 1, "3 秒内选走一张技能卡（实际 %d 张）" % owned.size())
	eq(offers.size(), 1, "这段时间只出现过一份待选")
	if owned.size() == 1 and offers.size() == 1:
		var best: Array = bot._card_order(offers[0])
		eq(String(owned[0]), String(best[0]), "拿的是这份待选里排在最前面的那张（原来是 %s）" % str(offers[0]["cards"]))
	eq(_trace_rows("card").size(), 1, "轨迹里有一条选卡")
	eq(int(bot.counts["cards"]), 1, "counts 里记了一次")
	# _card_order()：拿真卡拼一份白、蓝、金都有的待选
	var by_rarity := {"white": "", "blue": "", "gold": ""}
	for key in DataRegistry.skill_upgrades:
		var rarity := String(DataRegistry.get_skill_upgrade(String(key)).get("rarity", "white"))
		if by_rarity.has(rarity) and String(by_rarity[rarity]) == "":
			by_rarity[rarity] = String(key)
	ok(String(by_rarity["white"]) != "" and String(by_rarity["blue"]) != "" and String(by_rarity["gold"]) != "",
		"卡表里白、蓝、金三种卡都有")
	var entry := {"skill": "x", "cards": [by_rarity["white"], by_rarity["gold"], by_rarity["blue"]]}
	var expected: Array = [by_rarity["gold"], by_rarity["blue"], by_rarity["white"]]
	eq(bot._card_order(entry), expected, "best：金 → 蓝 → 白，不管给出的次序")
	bot.profile["card_pick"] = "first"
	eq(bot._card_order(entry), entry["cards"], "first：给出的次序")
	bot.profile["card_pick"] = "random"
	var shuffled: Array = bot._card_order(entry)
	eq(shuffled.size(), 3, "random：还是这三张")
	for card_key in entry["cards"]:
		ok(shuffled.has(card_key), "random：没有多出来也没有丢（%s）" % str(shuffled))


## card_delay_seconds：6 秒，4 秒时还没选，9 秒内选了
func test_card_delay() -> void:
	await frames(2)
	_open_level("tutorial")
	_attach_bot(_profile("expert", {"use_cards": true, "card_delay_seconds": 6.0}))
	await seconds(4)
	eq(game.skill_upgrades.owned_cards().size(), 0, "没到 6 秒不选")
	ok(game.skill_upgrades.pending_count() >= 1, "待选已经在了（前置）")
	await seconds(5)
	eq(game.skill_upgrades.owned_cards().size(), 1, "过了 6 秒选了一张")


# ---------------------------------------------------------------------------
# 花钱
# ---------------------------------------------------------------------------

## 开了 use_shop：英雄商店开了以后买装备。expensive 买买得起的最贵的一件，cheap 买最便宜的；
## 一次逛街只买一样；留够 gold_reserve 才买；商店没开不买。钱从玩家的钱包出
func test_buys_equipment() -> void:
	await frames(2)
	# 1. expensive
	_open_level("tutorial")
	game.wallet.add(1000, "test")
	await _clear_camp(_find_camp("tutorial_shop"))
	var priciest := _shelf_price("hero_shop", false)
	ok(priciest > 0, "货架上有买得起的装备（最贵的 %d 金）" % priciest)
	_attach_bot(_profile("expert", {"use_shop": true}))
	await seconds(2)
	eq(int(game.wallet.spent_on_self), priciest, "花了最贵那件的钱")
	var rows: Array = _trace_rows("buy")
	eq(rows.size(), 1, "2 秒里只买了一样（下一回逛街要过 3 秒）")
	if rows.size() == 1:
		eq(String(rows[0]["shop"]), "hero_shop", "是在英雄商店买的")
		eq(int(rows[0]["price"]), priciest, "轨迹里记的价钱")
		ok(game.hero.items.has_item(String(rows[0]["id"])), "买的那件在物品栏里（%s）" % String(rows[0]["id"]))
		eq(game.hero.items.slots.count(String(rows[0]["id"])), 1, "物品栏里只有这一件")
	# 再过一回逛街：买的是别的装备（V4-05 起同一件能重复买，机器人不买英雄已有的）
	await seconds(2)
	rows = _trace_rows("buy")
	ok(rows.size() >= 2, "第二回也买了一样（轨迹里 %d 行）" % rows.size())
	if rows.size() >= 2:
		ok(String(rows[0]["id"]) != String(rows[1]["id"]), "第二回买的是别的装备（%s、%s）" % [String(rows[0]["id"]), String(rows[1]["id"])])
	# 2. cheap
	_open_level("tutorial")
	game.wallet.add(1000, "test")
	await _clear_camp(_find_camp("tutorial_shop"))
	var cheapest := _shelf_price("hero_shop", true)
	_attach_bot(_profile("expert", {"use_shop": true, "shop_pick": "cheap"}))
	await seconds(2)
	eq(int(game.wallet.spent_on_self), cheapest, "花了最便宜那件的钱（%d）" % cheapest)
	rows = _trace_rows("buy")
	if rows.size() == 1:
		ok(game.hero.items.has_item(String(rows[0]["id"])), "买的那件在物品栏里")
	# 3. 备用金：钱包里只许花 50，货架上一件都买不起。
	# 路线写一个不认识的名字，路线是空的，英雄留在基地：打仗的赏金不会让钱包变多
	_open_level("tutorial")
	game.wallet.add(1000, "test")
	await _clear_camp(_find_camp("tutorial_shop"))
	var reserve := int(game.wallet.gold) - 50
	_attach_bot(_profile("expert", {"use_shop": true, "gold_reserve": float(reserve), "route": "stay"}))
	await seconds(8)
	eq(int(game.wallet.spent_on_self), 0, "留了备用金，买不起，什么都没买")
	eq(_trace_rows("buy").size(), 0, "轨迹里没有买的行")
	# 4. 商店没开：不买
	_open_level("tutorial")
	game.wallet.add(1000, "test")
	_attach_bot(_profile("expert", {"use_shop": true, "route": "stay"}))
	await seconds(4)
	eq(int(game.wallet.spent_on_self), 0, "英雄商店没开，什么都没买")


## 开了 use_books：英雄商店开着、学过技能、钱够，买一本随机升级书；一个技能都没学时先不买
## （买了只会换成一点技能点）。book_pick=point 买技能点书，不用等。
## 花了多少书钱、本局用过几本书（use_book 发的战报）都要对上
func test_buys_books() -> void:
	await frames(2)
	# 1. 随机书：头一回逛街（0.5 秒）英雄还没学技能，不买；下一回（3.5 秒）买
	_open_level("tutorial")
	game.wallet.add(1000, "test")
	await _clear_camp(_find_camp("tutorial_shop"))
	var used_random: Array = _count_feedback("book_used")
	_attach_bot(_profile("expert", {"use_books": true}))
	await seconds(2)
	eq(used_random[0], 0, "头一回逛街英雄还没学技能，随机书先不买")
	ok(bot._learned_skill_count() >= 1, "英雄学过技能了（前置）")
	await seconds(3)
	eq(used_random[0], 1, "下一回逛街买了一本")
	eq(int(game.wallet.spent_on_self), game.shops.book_price("book_random"), "花的是随机书的钱")
	eq(game.skill_upgrades.owned_cards().size(), 1, "随机书给了一张卡")
	var rows: Array = _trace_rows("book")
	eq(rows.size(), 1, "轨迹里有一条买书")
	if rows.size() == 1:
		eq(String(rows[0]["id"]), "book_random", "买的是随机书")
		eq(int(rows[0]["price"]), game.shops.book_price("book_random"), "轨迹里记的价钱")
	# 2. 技能点书
	_open_level("tutorial")
	game.wallet.add(1000, "test")
	await _clear_camp(_find_camp("tutorial_shop"))
	var used_point: Array = _count_feedback("book_used")
	_attach_bot(_profile("expert", {"use_books": true, "book_pick": "point"}))
	await seconds(2)
	eq(used_point[0], 1, "技能点书头一回逛街就买")
	eq(int(game.wallet.spent_on_self), game.shops.book_price("book_point"), "花的是技能点书的钱")
	rows = _trace_rows("book")
	if rows.size() == 1:
		eq(String(rows[0]["id"]), "book_point", "买的是技能点书")


## 开了 use_potions：血（蓝）低于 potion_low、商店开着就买一瓶对应的药水，买了当场喝（数量归零）。
## use_shop 开着、use_potions 关着：不买药水（药水归 use_potions 管，不归 use_shop，V4-06）——
## 第二段先把物品栏塞满（装备行全灰、药水行还亮着）；第三段把装备都涨价，让药水成了最便宜的候选——
## 这两种时候 use_shop 要是不把药水挑出去，买的就是它
func test_buys_and_drinks_potions() -> void:
	await frames(2)
	# 1. use_potions：血蓝都压到两成，先血后蓝各买一瓶，当场喝掉
	_open_level("tutorial")
	game.wallet.add(1000, "test")
	await _clear_camp(_find_camp("tutorial_shop"))
	var hero = game.hero
	hero.hp = hero.max_hp() * 0.2
	hero.mana = hero.max_mana() * 0.2
	var hp_before: float = hero.hp
	var mana_before: float = hero.mana
	_attach_bot(_profile("expert", {"use_potions": true, "route": "stay"}))
	await seconds(2)
	eq(game.hero.items.count("potion_heal"), 0, "治疗药水买了当场喝（数量 0）")
	eq(game.hero.items.count("potion_mana"), 0, "魔法药水买了当场喝（数量 0）")
	ok(game.hero.hp >= hp_before + 230.0, "血回了药水的 250（喝前 %.0f，现在 %.0f）" % [hp_before, game.hero.hp])
	ok(game.hero.mana >= mana_before + 115.0, "蓝回了药水的 125（喝前 %.0f，现在 %.0f）" % [mana_before, game.hero.mana])
	var rows: Array = _trace_rows("buy")
	eq(rows.size(), 2, "轨迹里两行 buy")
	if rows.size() == 2:
		eq(String(rows[0]["id"]), "potion_heal", "先买治疗药水")
		eq(String(rows[1]["id"]), "potion_mana", "再买魔法药水")
		eq(int(rows[0]["price"]), game.shops.price_of("potion_heal"), "轨迹里记的价钱")
		eq(int(rows[1]["price"]), game.shops.price_of("potion_mana"), "轨迹里记的价钱")
	eq(int(bot.counts["buys"]), 2, "counts.buys 是 2")
	# 2. use_shop 开着、use_potions 关着：不买药水。物品栏塞满（5 件装备 + 1 格魔法药水没叠满）：
	#    装备行全灰、药水行亮着，use_shop 要是不把药水挑出去，这时买的就是它
	_open_level("tutorial")
	game.wallet.add(1000, "test")
	await _clear_camp(_find_camp("tutorial_shop"))
	hero = game.hero
	for key in ["amulet", "tome", "boots", "ring", "sapphire"]:
		ok(hero.items.add(key), "物品栏放进一件：%s" % key)
	ok(hero.items.add("potion_mana"), "物品栏放进一瓶魔法药水")
	hero.hp = hero.max_hp() * 0.2
	hero.mana = hero.max_mana() * 0.2
	_attach_bot(_profile("expert", {"use_shop": true, "use_potions": false, "route": "stay"}))
	await seconds(2)
	eq(game.hero.items.count("potion_heal"), 0, "use_shop 不买治疗药水")
	eq(game.hero.items.count("potion_mana"), 1, "use_shop 不买魔法药水（还是开局放的那一瓶）")
	eq(game.hero.items.used(), 6, "物品栏还是这 6 格")
	var potion_rows := 0
	for row in _trace_rows("buy"):
		if String(row.get("id", "")).begins_with("potion_"):
			potion_rows += 1
	eq(potion_rows, 0, "轨迹里没有药水的 buy 行")
	# 3. 默认数据下 use_shop 本来就挑不中药水（它既不是最贵的也不是最便宜的候选）。把装备都涨到 200 金
	#    （调数值页面改的）：货架上最便宜的成了治疗药水，挑最便宜的 use_shop 也不许买它
	var tuning = tree.root.get_node("Tuning")
	_open_level("tutorial")
	game.wallet.add(1000, "test")
	await _clear_camp(_find_camp("tutorial_shop"))
	for key in ["amulet", "tome", "boots", "ring", "sapphire", "blade", "regen_ring", "robe", "guard_ring", "speed_boots"]:
		ok(bool(tuning.set_value("equipment.items[%s].price" % key, 200.0, false)["ok"]), "把 %s 涨到 200 金" % key)
	var cheapest := -1
	for row in game.shops.hero_shop_request()["rows"]["buy"]:
		if bool(row["disabled"]):
			continue
		var price := int(String(row["price_text"]).split(" ")[0])
		if cheapest < 0 or price < cheapest:
			cheapest = price
	eq(cheapest, 100, "货架上最便宜的是治疗药水（100 金）")
	_attach_bot(_profile("expert", {"use_shop": true, "use_potions": false, "shop_pick": "cheap", "route": "stay"}))
	await seconds(2)
	eq(game.hero.items.count("potion_heal"), 0, "装备再贵，use_shop 也不买治疗药水")
	eq(game.hero.items.count("potion_mana"), 0, "也不买魔法药水")
	eq(game.hero.items.used(), 1, "买的是一件装备")
	ok(game.hero.items.has_item("amulet"), "买到的是力量护符（200 金里排在最前面的）")
	tuning.reset_all()


## 开了 use_mercenaries、use_lab：雇佣兵营地和实验室清掉以后，各买一样买得起的最贵的；
## 钱算在"给队友花的"里。买下的科技在队友的已拿列表里，雇佣兵发了一次战报
func test_hires_mercenaries_and_buys_tech() -> void:
	await frames(2)
	_open_level("standard")
	game.wallet.add(2000, "test")
	await _clear_camp(_find_camp("std_merc"))
	await _clear_camp(_find_camp("std_lab"))
	var merc_price := _shelf_price("mercenary", false)
	var lab_price := _shelf_price("lab", false)
	ok(merc_price > 0, "雇佣兵营地有买得起的（最贵的 %d 金）" % merc_price)
	ok(lab_price > 0, "实验室有买得起的（最贵的 %d 金）" % lab_price)
	var hired: Array = _count_feedback("mercenaries_bought")
	var techs_before: int = game.ally_techs.owned_techs().size()
	_attach_bot(_profile("expert", {"use_mercenaries": true, "use_lab": true}))
	await seconds(2)
	var by_shop := {}
	for row in _trace_rows("buy"):
		by_shop[String(row["shop"])] = row
	eq(by_shop.size(), 2, "两家各买了一样（实际 %d 条）" % by_shop.size())
	ok(by_shop.has("mercenary"), "雇佣兵营地买了一套")
	ok(by_shop.has("lab"), "实验室买了一张科技")
	if by_shop.has("mercenary"):
		eq(int(by_shop["mercenary"]["price"]), merc_price, "雇佣兵买的是最贵的一套")
	if by_shop.has("lab"):
		eq(int(by_shop["lab"]["price"]), lab_price, "科技买的是最贵的一张")
		ok(game.ally_techs.owned_techs().has(String(by_shop["lab"]["id"])),
			"买下的科技在队友的已拿列表里（%s）" % String(by_shop["lab"]["id"]))
	eq(hired[0], 1, "发了一次雇佣兵的战报")
	eq(int(game.wallet.spent_on_ally), merc_price + lab_price, "两样的钱都算给队友花的")
	eq(int(game.wallet.spent_on_self), 0, "没算在自己头上")
	ok(game.ally_techs.owned_techs().size() > techs_before, "队友的科技多了一张")


# ---------------------------------------------------------------------------
# 开矿
# ---------------------------------------------------------------------------

## 开了 use_expansion：能开矿以后机器人下令开矿（状态经过 saving）；
## expansion_delay_seconds 让它等够了才下。花的是队友的金和木，钱包不动；只下一遍
func test_requests_expansion() -> void:
	await frames(2)
	_open_level("standard")
	await _clear_camp(_find_camp("std_mine"))
	eq(game.expansions.status(), "ready", "分矿营地清掉以后能开矿了（前置）")
	var seen: Array = _watch_expansion()
	_attach_bot(_profile("expert", {"use_expansion": true, "expansion_delay_seconds": 5.0}))
	await seconds(3)
	eq(game.expansions.status(), "ready", "没到 5 秒不下令")
	eq(seen.size(), 0, "分矿的状态一次都没变过")
	await seconds(4)
	ok(seen.has("saving"), "过了 5 秒下令了（等队友攒钱）；之后的状态：%s" % str(seen))
	eq(_trace_rows("expansion").size(), 1, "轨迹里有一条下令开矿")
	eq(int(game.wallet.spent_on_self), 0, "开矿不花玩家的钱")
	eq(int(game.wallet.spent_on_ally), 0, "开矿不走玩家的钱包")
	# 下令以后状态离开 ready：不会再下一遍
	await seconds(4)
	eq(_trace_rows("expansion").size(), 1, "还是只有一条，没有下第二遍")
	eq(seen.count("saving"), 1, "saving 只出现过一次")
