extends "res://tests/support/test_case.gd"
## V3-06 第一块：技能卡的数据、抽卡和选卡的规则（每张卡的效果怎么生效、界面，在后面两块）。
##   数据：16 张卡、装载无错误、validate_skill_upgrade_table 对改坏的字典逐条点名；
##   抽卡：花一点抽一次、结果按种子定住、1 到 2 级不出金、概率随等级、往下找和补齐、
##   不重复、池子快空、选走和战报、grant 和合并、调数值改了卡的数值跟着变；
##   目录：Tuning 的 skill_upgrades 分支能落到表上、技能卡分组正好 96 项（07 加卡后 74，V5-01 加 7，V5-02 加 11，V5-03 加 4）。

const TEST_SAVE := "user://test_v3_06_cards_save.json"

## 暴风雪的三张白卡（往下找、补齐那一条用）
const BLIZZARD_WHITES := ["blizzard_widen", "blizzard_deepen", "blizzard_save"]

var game_inst = null
var _save_path: String
var _reports: Array = []           # 收到的 kind == "card_taken" 战报


func setup() -> void:
	World.reset()
	PathGrid.setup(Rect2(0, 0, 2560, 1920))
	World.rng.seed = 46
	tree.paused = false
	# 无头模式下窗口默认不是 1280 x 720，界面按错的尺寸排版
	tree.root.size = Vector2i(1280, 720)
	_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()
	_reports = []
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void:
		if String(payload.get("kind", "")) == "card_taken":
			_reports.append(payload))


func teardown() -> void:
	super.teardown()
	tree.paused = false
	_close_game()
	# 改过的调参数值恢复默认，再重读一遍底表
	tree.root.get_node("Tuning").reset_all()
	tree.root.get_node("DataRegistry").reload_all()
	World.reset()
	SaveData.file_path = _save_path
	SaveData.load_data()


func _open_game(seed_value: int = 46):
	game_inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game_inst.level_key = "tutorial"
	game_inst.round_seed_override = seed_value
	tree.root.add_child(game_inst)
	await frames(3)
	return game_inst


func _close_game() -> void:
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
	game_inst = null


## 一张卡的稀有度
func _rarity(card_key: String) -> String:
	return String(DataRegistry.get_skill_upgrade(card_key)["rarity"])


## 整份技能卡表（内容同 skill_upgrades.json 解析出来的样子），给"正常数据查不出问题"用。
## cards 以外的部分（rarities、odds）从 rules 里拿
func _card_doc() -> Dictionary:
	var cards: Dictionary = {}
	for key in DataRegistry.skill_upgrades:
		cards[key] = (DataRegistry.skill_upgrades[key] as Dictionary).duplicate(true)
	var doc: Dictionary = DataRegistry.skill_upgrade_rules.duplicate(true)
	doc["cards"] = cards
	return doc


## 把英雄等级设成 level，连抽 rolls 次（每次的子种子都不同），返回金卡占三张总张数的比例
func _gold_ratio(upgrades, level: int, rolls: int) -> float:
	upgrades.game.hero.level = level
	var golds := 0
	var total := 0
	for i in rolls:
		var entry: Dictionary = upgrades.roll("blizzard")
		for key in entry["cards"]:
			total += 1
			if _rarity(String(key)) == "gold":
				golds += 1
	return float(golds) / float(maxi(total, 1))


# ---------------------------------------------------------------------------
# 数据
# ---------------------------------------------------------------------------

## 64 张卡（06 的 16 + 07 的 32 + V5-01 的 5 + V5-02 的 6 + V5-03 的 2 + V5-04 的 3）、装载无错误、概率表 5 行；五种改坏各返回一行点名的错误；
## 同一个技能两张卡写同一个取值项目也被拦
func test_data() -> void:
	eq(DataRegistry.skill_upgrades.size(), 64, "64 张卡（V5-01 到 V5-04 加了 16 张联动卡）")
	eq((DataRegistry.skill_upgrade_rules["odds"] as Array).size(), 5, "概率表 5 行")
	eq(DataRegistry.load_errors.size(), 0, "底表装载没有错误")
	eq(DataRegistry.validate_skill_upgrade_table(_card_doc()).size(), 0, "正常的表查不出问题")
	# 名字 11 个字
	var doc := _card_doc()
	var widen: Dictionary = doc["cards"]["blizzard_widen"]
	widen["name_cn"] = "这张卡的名字有十一个字"
	var problems: PackedStringArray = DataRegistry.validate_skill_upgrade_table(doc)
	eq(problems.size(), 1, "名字 11 个字：一行错误")
	if problems.size() == 1:
		ok(String(problems[0]).contains("blizzard_widen") and String(problems[0]).contains("name_cn"),
			"点名卡和字段：%s" % problems[0])
	# 说明 41 个字
	doc = _card_doc()
	widen = doc["cards"]["blizzard_widen"]
	widen["desc"] = "字".repeat(41)
	problems = DataRegistry.validate_skill_upgrade_table(doc)
	eq(problems.size(), 1, "说明 41 个字：一行错误")
	if problems.size() == 1:
		ok(String(problems[0]).contains("blizzard_widen") and String(problems[0]).contains("desc"),
			"点名卡和字段：%s" % problems[0])
	# 项目名拼错
	doc = _card_doc()
	var mods: Dictionary = doc["cards"]["blizzard_widen"]["mods"]["blizzard"]
	mods["radius_multt"] = 1.18
	problems = DataRegistry.validate_skill_upgrade_table(doc)
	eq(problems.size(), 1, "项目名拼错：一行错误")
	if problems.size() == 1:
		ok(String(problems[0]).contains("radius_multt"), "点名拼错的项：%s" % problems[0])
	# 两行概率加起来不是 1
	doc = _card_doc()
	var odds_row: Dictionary = doc["odds"][1]
	odds_row["gold"] = 0.05
	problems = DataRegistry.validate_skill_upgrade_table(doc)
	eq(problems.size(), 1, "概率加起来不是 1：一行错误")
	if problems.size() == 1:
		ok(String(problems[0]).contains("odds") and String(problems[0]).contains("加起来要是 1"),
			"点名哪一行、现在加起来是多少：%s" % problems[0])
	# flags 里是不认识的开关
	doc = _card_doc()
	var delegate_mods: Dictionary = doc["cards"]["blizzard_delegate"]["mods"]["blizzard"]
	delegate_mods["flags"] = ["fly"]
	problems = DataRegistry.validate_skill_upgrade_table(doc)
	eq(problems.size(), 1, "flags 里是不认识的开关：一行错误")
	if problems.size() == 1:
		ok(String(problems[0]).contains("fly"), "点名不认识的开关：%s" % problems[0])
	# 同一个技能两张卡写同一个取值项目（倍率可以重复，取值不行）。
	# 用 count_set：暴风雪现有的卡里还没有它（channel_seconds 已经被快速引导写了，会撞出两行）
	doc = _card_doc()
	doc["cards"]["blizzard_widen"]["mods"]["blizzard"]["count_set"] = 1
	doc["cards"]["blizzard_deepen"]["mods"]["blizzard"]["count_set"] = 1
	problems = DataRegistry.validate_skill_upgrade_table(doc)
	eq(problems.size(), 1, "两张卡写同一个取值项目：一行错误")
	if problems.size() == 1:
		ok(String(problems[0]).contains("blizzard_widen") and String(problems[0]).contains("blizzard_deepen"),
			"两张卡都点名：%s" % problems[0])


# ---------------------------------------------------------------------------
# 抽卡
# ---------------------------------------------------------------------------

## 1 级学暴风雪抽一次：1 项待选、skill 是 blizzard、三张各不相同、没有金卡；
## 3 级再升一次：2 项
func test_roll_once_per_point() -> void:
	var game = await _open_game()
	var hero = game.hero
	var upgrades = game.skill_upgrades
	ok(upgrades != null and is_instance_valid(upgrades), "main.skill_upgrades 建好了")
	eq(upgrades.pending_count(), 0, "开局没有待选")
	hero.skill_points += 1
	ok(hero.learn_skill(0), "1 级学暴风雪第 1 级")
	eq(upgrades.pending_count(), 1, "花一点抽了一次")
	var entry: Dictionary = upgrades.first_pending()
	eq(String(entry["skill"]), "blizzard", "抽的是暴风雪的卡")
	eq(String(entry["source"]), "learn", "来源是学技能")
	var cards: Array = entry["cards"]
	eq(cards.size(), 3, "三张")
	ok(cards[0] != cards[1] and cards[1] != cards[2] and cards[0] != cards[2], "三张各不相同")
	for key in cards:
		ok(_rarity(String(key)) != "gold", "1 级抽不到金卡：%s" % key)
	hero.level = 3
	hero.skill_points += 1
	ok(hero.learn_skill(0), "3 级升暴风雪第 2 级")
	eq(upgrades.pending_count(), 2, "又花一点又抽一次：2 项")
	eq(String(upgrades.pending()[1]["skill"]), "blizzard", "第二项也是暴风雪")


## 同一个种子、同样的抽法结果一样；换个种子 20 次里至少有一次不一样
func test_result_is_deterministic() -> void:
	var first := await _roll_sequences(101, 20)
	var again := await _roll_sequences(101, 20)
	eq(first, again, "同一个种子同样的抽法，两次 20 连抽完全一样")
	var other := await _roll_sequences(202, 20)
	var differs := 0
	for i in 20:
		if first[i] != other[i]:
			differs += 1
	ok(differs >= 1, "换个种子 20 次里至少有一次不一样（%d 次不一样）" % differs)


func _roll_sequences(seed_value: int, times: int) -> Array:
	var game = await _open_game(seed_value)
	var upgrades = game.skill_upgrades
	game.hero.level = 10
	var sequences: Array = []
	for i in times:
		var entry: Dictionary = upgrades.roll("blizzard")
		sequences.append("|".join(entry["cards"]))
	_close_game()
	return sequences


## 1、2 级抽 200 次（每次的子种子都不同），没有金卡
func test_no_gold_below_level_3() -> void:
	var game = await _open_game()
	var upgrades = game.skill_upgrades
	eq(_gold_ratio(upgrades, 1, 200), 0.0, "1 级抽 200 次：没有金卡")
	eq(_gold_ratio(upgrades, 2, 200), 0.0, "2 级抽 200 次：也没有金卡")


## 10 级抽 600 次，金卡比例在 22% 到 38% 之间（概率表写的 30%）；
## 6 级的金卡比例比 3 级高（0.2 对 0.1）
func test_gold_odds_rise_with_level() -> void:
	var game = await _open_game()
	var upgrades = game.skill_upgrades
	var ratio10 := _gold_ratio(upgrades, 10, 600)
	print("    10 级抽 600 次：金卡比例 %.1f%%（概率表写 30%%）" % (ratio10 * 100.0))
	ok(ratio10 > 0.22 and ratio10 < 0.38, "10 级金卡比例在 22%% 到 38%% 之间（实际 %.1f%%）" % (ratio10 * 100.0))
	var ratio6 := _gold_ratio(upgrades, 6, 300)
	var ratio3 := _gold_ratio(upgrades, 3, 300)
	print("    6 级抽 300 次：金卡比例 %.1f%%；3 级抽 300 次：%.1f%%" % [ratio6 * 100.0, ratio3 * 100.0])
	ok(ratio6 > ratio3, "6 级的金卡比例比 3 级高（%.1f%% 对 %.1f%%）" % [ratio6 * 100.0, ratio3 * 100.0])


## 把暴风雪的三张白卡都拿掉以后，1 级再抽：三张各不相同、全是蓝卡
## （抽到"白"时往下已经没有卡，按补齐的规矩从蓝卡里补）
func test_fallback_and_fill() -> void:
	var game = await _open_game()
	var upgrades = game.skill_upgrades
	for key in BLIZZARD_WHITES:
		ok(upgrades.grant(key), "先拿掉一张白卡：%s" % key)
	game.hero.level = 1
	var entry: Dictionary = upgrades.roll("blizzard")
	var cards: Array = entry["cards"]
	eq(cards.size(), 3, "白卡没了也补齐三张")
	ok(cards[0] != cards[1] and cards[1] != cards[2] and cards[0] != cards[2], "三张各不相同")
	for key in cards:
		eq(_rarity(String(key)), "blue", "全是蓝卡：%s" % key)


## 拿过的卡不再出现；选走时作废的两张以后还能抽到
func test_no_repeats() -> void:
	var game = await _open_game()
	var upgrades = game.skill_upgrades
	game.hero.level = 10
	var entry: Dictionary = upgrades.roll("blizzard")
	var cards: Array = entry["cards"]
	var taken := String(cards[0])
	var discarded: Array = [String(cards[1]), String(cards[2])]
	ok(upgrades.take(taken), "选走三张里的一张")
	var seen_taken := 0
	var seen_discarded := 0
	for i in 200:
		var next: Dictionary = upgrades.roll("blizzard")
		if (next["cards"] as Array).has(taken):
			seen_taken += 1
		for key in discarded:
			if (next["cards"] as Array).has(key):
				seen_discarded += 1
	eq(seen_taken, 0, "拿过的卡 200 次里不再出现（出现 %d 次）" % seen_taken)
	ok(seen_discarded > 0, "作废的两张以后还能抽到（200 次里出现 %d 张次）" % seen_discarded)


## 池子快空：15 级（三档都能出）拿走暴风雪 9 张以后下一次抽只有 2 张，
## 再选走 1 张只有 1 张；全拿完 roll 返回空、待选数不变。
## V5-01 加的 5 张联动卡里无尽风雪、奥术洪流不要前置，一起先拿掉；另外三张要学过召唤水元素
## 才进池（这里没学），不影响
func test_pool_running_out() -> void:
	var game = await _open_game()
	var upgrades = game.skill_upgrades
	game.hero.level = 15
	for key in ["blizzard_widen", "blizzard_deepen", "blizzard_save", "blizzard_frost",
			"blizzard_fastcast", "blizzard_farcast", "blizzard_delegate",
			"blizzard_endless", "blizzard_arcane"]:
		ok(upgrades.grant(key), "先拿掉 9 张：%s" % key)
	var entry: Dictionary = upgrades.roll("blizzard")
	eq((entry["cards"] as Array).size(), 2, "拿走 9 张以后这一项只有 2 张")
	eq(upgrades.pending_count(), 1, "待选 1 项")
	ok(upgrades.take(String(entry["cards"][0])), "从待选里选走第十张（另一张作废）")
	eq(upgrades.owned_cards().size(), 10, "已拿 10 张")
	entry = upgrades.roll("blizzard")
	eq((entry["cards"] as Array).size(), 1, "拿走 10 张以后只有 1 张")
	eq(upgrades.pending_count(), 1, "待选又是 1 项")
	ok(upgrades.take(String(entry["cards"][0])), "最后一张也从待选里选走")
	eq(upgrades.owned_cards().size(), 11, "11 张全拿完")
	var before: int = upgrades.pending_count()
	eq(upgrades.roll("blizzard"), {}, "全拿完 roll 返回空")
	eq(upgrades.pending_count(), before, "待选数不变")


# ---------------------------------------------------------------------------
# 选走
# ---------------------------------------------------------------------------

## take 以后 owned_cards 有它、待选少一项；card_taken 战报的标签是稀有度里对的那一个；
## 不在三张里的卡 take 返回 false
func test_take_and_report() -> void:
	var game = await _open_game()
	var upgrades = game.skill_upgrades
	game.hero.level = 10
	var entry: Dictionary = upgrades.roll("blizzard")
	var cards: Array = entry["cards"]
	var taken := String(cards[0])
	var taken_card: Dictionary = DataRegistry.get_skill_upgrade(taken)
	var label: String = {"white": "白卡", "blue": "蓝卡", "gold": "金卡"}[_rarity(taken)]
	ok(upgrades.take(taken), "选走三张里的一张")
	eq(upgrades.owned_cards(), [taken], "owned_cards 有了它")
	ok(upgrades.has_card(taken), "has_card 是真")
	eq(upgrades.pending_count(), 0, "待选少了一项")
	eq(_reports.size(), 1, "发了一张 card_taken")
	if _reports.size() == 1:
		var payload: Dictionary = _reports[0]
		eq(String(payload["kind"]), "card_taken", "kind 是 card_taken")
		eq(String(payload["title"]), "获得卡：%s" % String(taken_card["name_cn"]), "标题点名卡名")
		eq(String(payload["source_id"]), "card:%s" % taken, "来源稳定：card:<卡 key>")
		var lines: Array = payload["lines"]
		eq(lines.size(), 2, "卡上两行")
		if lines.size() == 2:
			eq(String(lines[0]["audience"]), "hero", "受众是英雄")
			eq(String(lines[0]["label"]), label, "第一行标签是稀有度（%s）" % label)
			eq(String(lines[0]["text"]), String(taken_card["name_cn"]), "第一行文字是卡名")
			eq(String(lines[1]["label"]), "效果", "第二行标签是效果")
			eq(String(lines[1]["text"]), String(taken_card["desc"]), "第二行文字是说明")
	# 不在三张里的卡 take 返回 false，待选不变
	entry = upgrades.roll("blizzard")
	eq(upgrades.pending_count(), 1, "又抽了一项")
	ok(not (entry["cards"] as Array).has("water_source"), "这一项里没有别的技能的卡")
	eq(upgrades.take("water_source"), false, "不在三张里的卡 take 返回 false")
	eq(upgrades.pending_count(), 1, "待选没变")


## 给抽屉的纯数据：标题、副标题、进度、稍后、三张卡的标签和颜色
func test_request_for() -> void:
	var game = await _open_game()
	var upgrades = game.skill_upgrades
	var entry: Dictionary = upgrades.roll("blizzard")
	var request: Dictionary = upgrades.request_for(entry)
	eq(String(request["title"]), "选一张卡", "标题")
	eq(String(request["subtitle"]), "暴风雪", "副标题是技能名")
	eq(String(request["progress"]), "还剩 1 次", "进度是剩余次数")
	eq(String(request["later_text"]), "稍后再选", "稍后的文字")
	eq(bool(request["later_enabled"]), true, "稍后可用")
	var cards: Array = request["cards"]
	eq(cards.size(), 3, "三张卡的行")
	for card in cards:
		var key := String(card["id"])
		var data: Dictionary = DataRegistry.get_skill_upgrade(key)
		var rarity := _rarity(key)
		eq(String(card["name"]), String(data["name_cn"]), "名字是卡名：%s" % key)
		eq(String(card["tag"]), {"white": "白卡", "blue": "蓝卡", "gold": "金卡"}[rarity], "标签是稀有度：%s" % key)
		eq(Color(card["tag_color"]), Color(String(DataRegistry.skill_upgrade_rules["rarities"][rarity]["color"])), "颜色是稀有度的颜色：%s" % key)
		eq(String(card["desc"]), String(data["desc"]), "说明是卡的说明：%s" % key)
		eq(String(card["cost_text"]), "", "没有价钱")
		eq(bool(card["disabled"]), false, "可选")
		eq(String(card["disabled_reason"]), "", "没有灰的原因")


## grant 不动待选、不发战报；合并规矩：倍率相乘、取值和开关登记进英雄
func test_grant_and_merge() -> void:
	var game = await _open_game()
	var upgrades = game.skill_upgrades
	var hero = game.hero
	var tuning = tree.root.get_node("Tuning")
	ok(upgrades.grant("blizzard_save"), "直接拿到'节省'（耗蓝 ×0.8）")
	near(hero.skill_mod("blizzard", "mana_mult"), 0.8, 0.0001, "耗蓝倍率登记进英雄")
	ok(upgrades.grant("blizzard_rapid"), "再拿到'暴雪连发'（耗蓝 ×2.0、冷却 ×0.5）")
	near(hero.skill_mod("blizzard", "mana_mult"), 1.6, 0.0001, "两个倍率相乘：0.8 × 2.0 = 1.6")
	near(hero.skill_mod("blizzard", "cooldown_mult"), 0.5, 0.0001, "冷却倍率也登记了")
	near(float(upgrades.card_mods()["blizzard"]["mana_mult"]), 1.6, 0.0001, "card_mods 里是相乘后的值")
	ok(upgrades.grant("water_source"), "拿到水元素的'源泉'")
	near(hero.skill_mod("water_elemental", "summon_hp_mult"), 1.2, 0.0001, "别的技能的倍率分开登记")
	eq(upgrades.grant("blizzard_save"), false, "拿过的卡再 grant 返回 false")
	eq(upgrades.grant("nosuch_card"), false, "不存在的卡 grant 返回 false")
	eq(upgrades.pending_count(), 0, "grant 不动待选")
	eq(_reports.size(), 0, "grant 不发战报")
	# 取值项目和开关
	ok(upgrades.grant("blizzard_delegate"), "拿到金卡'水元素代放'")
	eq(hero.skill_flags("blizzard"), ["delegate_cast"], "开关并进英雄")
	near(float(hero.skill_value("blizzard", "delegate_radius")), 300.0, 0.0001, "取值项目先看 cards 来源")
	ok(hero.skill_value("blizzard", "channel_seconds") == null, "没登记过的项目返回 null")
	# 调数值页面改了卡的数值：refresh 之前英雄还用旧值（抄了一份），重新登记后立刻生效
	ok(bool(tuning.set_value("skill_upgrades.cards.blizzard_save.mods.blizzard.mana_mult", 0.5, false)["ok"]),
		"把'节省'的耗蓝倍率改成 0.5")
	near(hero.skill_mod("blizzard", "mana_mult"), 1.6, 0.0001, "没刷新前英雄还是 1.6")
	upgrades.refresh_from_data()
	near(hero.skill_mod("blizzard", "mana_mult"), 1.0, 0.0001, "重新登记：0.5 × 2.0 = 1.0")


# ---------------------------------------------------------------------------
# 目录
# ---------------------------------------------------------------------------

## 四条路径都能落到表上；技能卡分组正好 96 项（06 是 36，07 加了 38 项，V5-01 加了 7 项，V5-02 加了 11 项，V5-03 加了 4 项）；概率路径改的是正在用的规则表
func test_catalog() -> void:
	var tuning = tree.root.get_node("Tuning")
	for path in [
		"skill_upgrades.cards.blizzard_widen.mods.blizzard.radius_mult",
		"skill_upgrades.odds[4].gold",
		"skill_upgrades.cards.blizzard_delegate.mods.blizzard.delegate_radius",
		"skill_upgrades.cards.water_empower.mods.water_elemental.haste_aura.radius",
	]:
		ok(tuning.has_path(path), "目录里有：%s" % path)
	var cards_count := 0
	for entry in tuning.entries():
		if String(entry["group"]) == "cards":
			cards_count += 1
	eq(cards_count, 98, "技能卡分组正好 98 项（15 项概率 + 83 项卡片数值；V5-01 的五张联动卡加了 7 项，V5-02 的六张加了 11 项，V5-03 的两张加了 4 项，V5-04 的三张加了 2 项）")
	# 改了要落在正在用的数据上
	ok(bool(tuning.set_value("skill_upgrades.odds[4].gold", 0.5, false)["ok"]), "改 14 级起的金卡机会")
	near(float(DataRegistry.skill_upgrade_rules["odds"][4]["gold"]), 0.5, 0.0001, "写进了正在用的概率表")
	near(float(tuning.default_value("skill_upgrades.odds[4].gold")), 0.4, 0.0001, "底表里的还是 0.4")
