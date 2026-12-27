extends "res://tests/support/test_case.gd"
## V3-07 技能卡（二）的数据、规则和全部效果。
##   数据：48 张卡（八个技能都有白卡和蓝卡）、装载无错误、6 张带 talent 的卡、
##   validate_skill_upgrade_table 对改坏的字典逐条点名；
##   抽卡：天赋没买的卡不进池、山丘之王四个技能各抽一次；
##   卡的效果：辉煌光环（回蓝倍率、英雄自己的倍率、范围两张、法力潮汐）、
##   群体传送（耗蓝冷却、范围、急返）、风暴之锤（加重、余震、连锁、震地锤）、
##   雷霆一击（扩震、长震、二次震击）、重击（延长、重碾、破甲、加重+破甲）、
##   天神下凡（强化、持久、疾行、快速化身）、暴风雪（深度冰冻，含代放组合）、
##   召唤水元素（分裂，小的不再分裂）。

const SkillUpgradesScript := preload("res://scripts/systems/skill_upgrades.gd")

const MAP := Rect2(0, 0, 2400, 1600)
const TEST_SAVE := "user://test_v3_07_cards_save.json"
const ALL_SKILLS := ["blizzard", "water_elemental", "brilliance_aura", "mass_teleport",
	"storm_bolt", "thunder_clap", "bash", "avatar"]
const TALENT_KEYS := ["am_4", "am_5", "am_6", "mk_4", "mk_5", "mk_6"]

var ally: PlayerState
var enemy: PlayerState
var _save_path: String
var _card_nodes: Array = []        # 本测试建的技能卡系统和假 game，teardown 释放
var _bash_hits: Array = []         # 重击触发的战报（unit_damaged 里正好等于额外伤害的那几笔）


## 技能卡系统把效果登记在 game.hero 上；不开整关时用一个只带 hero 的假 game。
## talents 是假关卡"已经买下的天赋"（15 做天赋树后换成真的）
class FakeGame extends Node:
	var hero = null
	var talents: Array = []

	func has_talent(key: String) -> bool:
		return talents.has(key)


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 61
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()


func teardown() -> void:
	super.teardown()
	for node in _card_nodes:
		if is_instance_valid(node):
			node.free()
	_card_nodes = []
	# 改过的调参数值恢复默认，再重读一遍底表才是干净的
	tree.root.get_node("Tuning").reset_all()
	tree.root.get_node("DataRegistry").reload_all()
	World.reset()
	SaveData.file_path = _save_path
	SaveData.load_data()


# ---------------------------------------------------------------------------
# 公用的造法
# ---------------------------------------------------------------------------

## 造一个英雄，等它进场，按顺序学几个技能（开局 1 个技能点，要多学就补上）
func _hero(key: String, pos: Vector2, learn: Array = []):
	var hero = World.spawn_unit(key, ally, pos)
	await frames(2)
	hero.skill_points += maxi(0, learn.size() - 1)
	for index in learn:
		hero.learn_skill(index)
	return hero


## 给英雄配一个技能卡系统（真的 grant / roll 路径），talents 是已买天赋的 key。返回它
func _cards(hero, talents: Array = []):
	var fake := FakeGame.new()
	fake.hero = hero
	fake.talents = talents
	var upgrades = SkillUpgradesScript.new()
	upgrades.configure(fake, 7)
	tree.root.add_child(fake)
	tree.root.add_child(upgrades)
	_card_nodes.append(fake)
	_card_nodes.append(upgrades)
	return upgrades


## 造一个敌方兽人步兵当靶子（生成时会挪到最近的空位，摆完再放回精确位置）
func _grunt(pos: Vector2):
	var unit = World.spawn_unit("or_grunt", enemy, pos)
	unit.global_position = pos
	await frames(2)
	return unit


## 造一个友方牧师
func _priest(pos: Vector2):
	var unit = World.spawn_unit("hu_priest", ally, pos)
	unit.global_position = pos
	await frames(2)
	return unit


## 造一个友方步兵
func _footman(pos: Vector2):
	var unit = World.spawn_unit("hu_footman", ally, pos)
	unit.global_position = pos
	await frames(2)
	return unit


## 驱动普攻直到重击触发（几率 25%~35%，几十下内几乎必中）。触发与否看 _bash_hits
func _swing_until_bash(hero, target) -> void:
	var swings := 0
	while swings < 60 and is_instance_valid(target) and not target.dead and _bash_hits.is_empty():
		hero.attack_target = target
		hero._perform_attack()
		swings += 1


## 整份技能卡表（内容同 skill_upgrades.json 解析出来的样子），给"正常数据查不出问题"用。
## cards 以外的部分（rarities、odds、_note）从 rules 里拿
func _card_doc() -> Dictionary:
	var cards: Dictionary = {}
	for key in DataRegistry.skill_upgrades:
		cards[key] = (DataRegistry.skill_upgrades[key] as Dictionary).duplicate(true)
	var doc: Dictionary = DataRegistry.skill_upgrade_rules.duplicate(true)
	doc["cards"] = cards
	return doc


# ---------------------------------------------------------------------------
# 数据
# ---------------------------------------------------------------------------

## 64 张卡（06 的 16、07 的 32、V5-01 的 5、V5-02 的 6、V5-03 的 2、V5-04 的 3）、装载无错误；八个技能都有白卡和蓝卡；带 talent 的正好 6 张、是那六个 key；
## _note 里有 talent 的说明；四种改坏各返回一行点名的错误
func test_data() -> void:
	eq(DataRegistry.skill_upgrades.size(), 64, "64 张卡（06 的 16 + 07 的 32 + V5 的 16）")
	eq(DataRegistry.load_errors.size(), 0, "底表装载没有错误")
	for skill_key in ALL_SKILLS:
		var rarities := {}
		for key in DataRegistry.skill_upgrades:
			var card: Dictionary = DataRegistry.skill_upgrades[key]
			if String(card["skill"]) == skill_key:
				rarities[String(card["rarity"])] = true
		ok(rarities.has("white") and rarities.has("blue"), "%s 有白卡和蓝卡" % skill_key)
	var talents: Array = []
	for key in DataRegistry.skill_upgrades:
		var card: Dictionary = DataRegistry.skill_upgrades[key]
		if card.has("talent"):
			talents.append(String(card["talent"]))
	eq(talents.size(), 6, "带 talent 的正好 6 张")
	for talent_key in TALENT_KEYS:
		ok(talents.has(talent_key), "天赋 key 之一：%s" % talent_key)
	ok(String(DataRegistry.skill_upgrade_rules.get("_note", "")).contains("talent"),
		"_note 里写了 talent 的规矩")
	eq(DataRegistry.validate_skill_upgrade_table(_card_doc()).size(), 0, "正常的表查不出问题")
	# talent 写成空字符串
	var doc := _card_doc()
	doc["cards"]["aura_focus"]["talent"] = ""
	var problems: PackedStringArray = DataRegistry.validate_skill_upgrade_table(doc)
	eq(problems.size(), 1, "talent 空字符串：一行错误")
	if problems.size() == 1:
		ok(String(problems[0]).contains("aura_focus") and String(problems[0]).contains("talent"),
			"点名卡和字段：%s" % problems[0])
	# talent 写成数字
	doc = _card_doc()
	doc["cards"]["aura_focus"]["talent"] = 7
	problems = DataRegistry.validate_skill_upgrade_table(doc)
	eq(problems.size(), 1, "talent 是数字：一行错误")
	if problems.size() == 1:
		ok(String(problems[0]).contains("aura_focus"), "点名卡：%s" % problems[0])
	# 项目名拼错
	doc = _card_doc()
	var mods: Dictionary = doc["cards"]["bolt_aftershock"]["mods"]["storm_bolt"]
	mods["stun_addt"] = 1.0
	problems = DataRegistry.validate_skill_upgrade_table(doc)
	eq(problems.size(), 1, "项目名拼错：一行错误")
	if problems.size() == 1:
		ok(String(problems[0]).contains("stun_addt"), "点名拼错的项：%s" % problems[0])
	# 开关不认识
	doc = _card_doc()
	mods = doc["cards"]["bolt_chain"]["mods"]["storm_bolt"]
	mods["flags"] = ["fly"]
	problems = DataRegistry.validate_skill_upgrade_table(doc)
	eq(problems.size(), 1, "flags 里是不认识的开关：一行错误")
	if problems.size() == 1:
		ok(String(problems[0]).contains("fly"), "点名不认识的开关：%s" % problems[0])
	# 倍率写成 0：以 _mult 结尾的取值（法力潮汐的 ally_mana_mult）不算倍率，不受"大于 0"管；
	# 真倍率写成 0 要被拦
	doc = _card_doc()
	doc["cards"]["aura_power"]["mods"]["brilliance_aura"]["mana_regen_mult"] = 0.0
	problems = DataRegistry.validate_skill_upgrade_table(doc)
	eq(problems.size(), 1, "倍率写成 0：一行错误")
	if problems.size() == 1:
		ok(String(problems[0]).contains("mana_regen_mult"), "点名哪个倍率：%s" % problems[0])


# ---------------------------------------------------------------------------
# 抽卡
# ---------------------------------------------------------------------------

## 天赋没买：山丘之王抽风暴之锤 200 次，从来不出"震地锤"（mk_4）；
## 换一个 has_talent 恒真的假关卡再抽，能出
func test_talent_locked_cards() -> void:
	var hero = await _hero("hu_mountain_king", Vector2(800, 800), [0])
	hero.level = 15
	var upgrades = _cards(hero)
	var seen_quake := 0
	var drawn := 0
	for i in 200:
		var entry: Dictionary = upgrades.roll("storm_bolt")
		for key in entry["cards"]:
			drawn += 1
			if String(key) == "bolt_quake":
				seen_quake += 1
	eq(seen_quake, 0, "没买天赋：200 次抽不到'震地锤'（共抽 %d 张）" % drawn)
	var buyer = await _hero("hu_mountain_king", Vector2(1600, 800), [0])
	buyer.level = 15
	var upgrades2 = _cards(buyer, TALENT_KEYS)
	var found := false
	for i in 50:
		var entry: Dictionary = upgrades2.roll("storm_bolt")
		if (entry["cards"] as Array).has("bolt_quake"):
			found = true
			break
	ok(found, "买了天赋（mk_4）：'震地锤'能进池抽到")


## 山丘之王 6 级把四个技能各学一次：4 项待选，skill 各不相同
func test_king_draw() -> void:
	var hero = await _hero("hu_mountain_king", Vector2(800, 800), [])
	hero.level = 6
	var upgrades = _cards(hero)
	hero.skill_points += 4
	for index in 4:
		ok(hero.learn_skill(index), "学了第 %d 个技能" % (index + 1))
	eq(upgrades.pending_count(), 4, "花四点抽了四次")
	var skills := {}
	for entry in upgrades.pending():
		skills[String(entry["skill"])] = true
	eq(skills.size(), 4, "四个技能各一项")
	for skill_key in ["storm_bolt", "thunder_clap", "bash", "avatar"]:
		ok(skills.has(skill_key), "抽的是：%s" % skill_key)


# ---------------------------------------------------------------------------
# 辉煌光环
# ---------------------------------------------------------------------------

## 光环增效 + 秒表：友军回蓝 ×1.2；英雄自己再乘 1.5，一共 ×1.8
func test_aura_regen_cards() -> void:
	var hero_a = await _hero("hu_archmage", Vector2(600, 600), [2])
	var hero_b = await _hero("hu_archmage", Vector2(1800, 600), [2])
	var upgrades = _cards(hero_b)
	ok(upgrades.grant("aura_power"), "拿到'光环增效'")
	ok(upgrades.grant("aura_stopwatch"), "拿到'秒表'")
	var priest_a = await _priest(hero_a.global_position + Vector2(250, 0))
	var priest_b = await _priest(hero_b.global_position + Vector2(250, 0))
	for u in [hero_a, hero_b, priest_a, priest_b]:
		u.mana = 50.0
	await seconds(2.0)
	near(priest_b.mana - 50.0, priest_b.stats.mana_regen * 2.0 + 0.75 * 1.2 * 2.0, 0.15,
		"光环增效：圈里的友军 2 秒回了自回 1.0 + 光环 1.8")
	near((hero_b.mana - 50.0) - (hero_a.mana - 50.0), 0.75 * (1.2 * 1.5 - 1.0) * 2.0, 0.2,
		"秒表：英雄自己的回蓝是 1.2 × 1.5 = 1.8 倍（比没卡的同伴 2 秒多回 1.2）")


## 扩大范围、聚力：圈半径 420 → 504 → 655.2；圈外的牧师只靠自己的回魔
func test_aura_radius_cards() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), [2])
	var upgrades = _cards(hero)
	var aura: SkillData = hero.skill_data(2)
	near(hero.skill_radius(aura), 420.0, 0.001, "没有卡：半径 420")
	var p450 = await _priest(hero.global_position + Vector2(450, 0))
	var p650 = await _priest(hero.global_position + Vector2(0, 650))
	var p700 = await _priest(hero.global_position + Vector2(-700, 0))
	# 阶段 1：没有卡，450 / 650 / 700 都在 420 的圈外
	p450.mana = 50.0
	p650.mana = 50.0
	p700.mana = 50.0
	await seconds(2.0)
	near(p450.mana - 50.0, 0.5 * 2.0, 0.15, "没卡：450 的牧师只靠自回（450 > 420）")
	near(p650.mana - 50.0, 0.5 * 2.0, 0.15, "650 也在圈外")
	# 阶段 2：扩大范围，504
	ok(upgrades.grant("aura_widen"), "拿到'扩大范围'")
	near(hero.skill_radius(aura), 504.0, 0.001, "420 × 1.2 = 504")
	p450.mana = 50.0
	p650.mana = 50.0
	await seconds(2.0)
	near(p450.mana - 50.0, 0.5 * 2.0 + 0.75 * 2.0, 0.15, "扩大范围后 450 的牧师享受光环")
	near(p650.mana - 50.0, 0.5 * 2.0, 0.15, "650 的还在圈外（504 < 650）")
	# 阶段 3：再拿聚力，两张的倍率相乘
	ok(upgrades.grant("aura_focus"), "拿到'聚力'")
	near(hero.skill_radius(aura), 420.0 * 1.2 * 1.3, 0.001, "两张都拿：420 × 1.2 × 1.3 = 655.2")
	p650.mana = 50.0
	p700.mana = 50.0
	await seconds(2.0)
	near(p650.mana - 50.0, 0.5 * 2.0 + 0.75 * 2.0, 0.15, "聚力后 650 的牧师也享受光环")
	near(p700.mana - 50.0, 0.5 * 2.0, 0.15, "700 的还在圈外（700 > 655.2）")


## 法力潮汐：光环里的牧师放一次治疗扣 18 蓝（20 × 0.9）；
## 走出光环 0.3 秒后限时修正到期，再放一次治疗扣 20
func test_mana_tide() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), [2])
	var upgrades = _cards(hero)
	ok(upgrades.grant("aura_tide"), "拿到'法力潮汐'")
	var priest = await _priest(hero.global_position + Vector2(250, 0))
	priest.modifiers.set_base("mana_regen", 0.0)   # 关掉牧师自回，量出来的就是纯扣蓝
	var wounded = await _footman(priest.global_position + Vector2(80, 0))
	wounded.hp = wounded.max_hp() * 0.3
	priest.mana = priest.max_mana()
	# 第一击：等牧师第一次花钱（治疗冷却 1 秒，1.5 秒里必有一次）
	var mana_full: float = priest.max_mana()
	var first_cost := -1.0
	for i in 90:
		await frames(1)
		if priest.mana < mana_full - 0.001:
			first_cost = mana_full - priest.mana
			break
	near(first_cost, 18.0, 0.05, "法力潮汐：光环里的牧师放一次治疗扣 18 蓝（20 × 0.9）")
	near(priest.mana_cost_multiplier(), 0.9, 0.001, "光环里牧师的耗蓝倍率是 0.9")
	# 走出光环：0.3 秒的限时修正到期，倍率回 1.0
	priest.teleport_to(hero.global_position + Vector2(900, 0))
	wounded.teleport_to(priest.global_position + Vector2(80, 0))
	wounded.hp = wounded.max_hp() * 0.3
	await seconds(0.5)
	near(priest.mana_cost_multiplier(), 1.0, 0.001, "走出光环 0.3 秒后倍率回 1.0")
	priest.mana = priest.max_mana()
	var second_cost := -1.0
	for i in 90:
		await frames(1)
		if priest.mana < mana_full - 0.001:
			second_cost = mana_full - priest.mana
			break
	near(second_cost, 20.0, 0.05, "走出光环后再放一次治疗扣 20")


# ---------------------------------------------------------------------------
# 群体传送
# ---------------------------------------------------------------------------

## 节省 + 快速冷却：耗蓝 80、冷却 12 秒；远行：390 的友军带走、450 的不带；
## 急返：只有它一张时冷却 15 × 0.667 ≈ 10 秒
func test_teleport_cards() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), [])
	hero.level = 6
	hero.skill_points += 1
	ok(hero.learn_skill(3), "6 级学群体传送")
	var upgrades = _cards(hero)
	ok(upgrades.grant("teleport_save"), "拿到'节省'")
	ok(upgrades.grant("teleport_quick"), "拿到'快速冷却'")
	eq(hero.skill_runtime(3).mana_cost(), 80, "耗蓝 80（100 × 0.8）")
	near(hero.skill_runtime(3).cooldown_total(), 12.0, 0.001, "冷却 12 秒（15 × 0.8）")
	# 远行：能带走的范围 250 → 400
	ok(upgrades.grant("teleport_far"), "拿到'远行'")
	near(hero.skill_radius(hero.skill_data(3)), 400.0, 0.001, "250 × 1.6 = 400")
	var hall = World.spawn_building("hu_town_hall", ally, Rect2i(60, 10, 4, 4), 1.0)
	var buddy = await _priest(hero.global_position + Vector2(390, 0))
	var distant = await _priest(hero.global_position + Vector2(450, 0))
	hero.mana = hero.max_mana()
	ok(hero.cast_skill(3, Vector2.ZERO, hall), "把主基地当目标放群体传送")
	ok(hall.rect().grow(160.0).has_point(buddy.global_position), "390 像素内的友军一起过去")
	ok(not hall.rect().grow(300.0).has_point(distant.global_position), "450 像素外的友军不动")
	# 急返：单独一张（别的冷却卡会相乘，所以另配一个英雄）
	var hero2 = await _hero("hu_archmage", Vector2(1600, 800), [])
	hero2.level = 6
	hero2.skill_points += 1
	ok(hero2.learn_skill(3), "6 级学群体传送")
	var upgrades2 = _cards(hero2)
	ok(upgrades2.grant("teleport_return"), "拿到'急返'")
	near(hero2.skill_runtime(3).cooldown_total(), 15.0 * 0.667, 0.05, "急返：冷却 15 × 0.667 ≈ 10 秒")


# ---------------------------------------------------------------------------
# 风暴之锤、雷霆一击
# ---------------------------------------------------------------------------

## 加重：一锤 120（100 × 1.2）；余震：眩晕 2 + 1 = 3 秒
func test_storm_bolt_cards() -> void:
	var hero = await _hero("hu_mountain_king", Vector2(800, 800), [0])
	var upgrades = _cards(hero)
	var grunt = await _grunt(hero.global_position + Vector2(300, 0))
	ok(upgrades.grant("bolt_heavy"), "拿到'加重'")
	var hp0: float = grunt.hp
	ok(hero.cast_skill(0, Vector2.ZERO, grunt), "对敌人放风暴之锤")
	near(hp0 - grunt.hp, 120.0, 0.01, "加重：一锤 120（100 × 1.2，兽人步兵的法术克制是 100%）")
	# 余震：换一个靶子再放一锤
	ok(upgrades.grant("bolt_aftershock"), "拿到'余震'")
	hero.skills[0].cooldown_left = 0.0
	hero.mana = hero.max_mana()
	var grunt2 = await _grunt(hero.global_position + Vector2(260, 0))
	ok(hero.cast_skill(0, Vector2.ZERO, grunt2), "再放一锤")
	near(float(grunt2._stun_until) - GameClock.now, 3.0, 0.05, "余震：眩晕 2 + 1 = 3 秒")


## 扩震：半径 264（220 × 1.2）；长震：减速 4 + 2 = 6 秒
func test_thunder_clap_cards() -> void:
	var hero = await _hero("hu_mountain_king", Vector2(800, 800), [1])
	var upgrades = _cards(hero)
	var inner = await _grunt(hero.global_position + Vector2(250, 0))
	var outer = await _grunt(hero.global_position + Vector2(285, 0))
	ok(upgrades.grant("clap_widen"), "拿到'扩震'")
	near(hero.skill_radius(hero.skill_data(1)), 264.0, 0.001, "220 × 1.2 = 264")
	inner.global_position = hero.global_position + Vector2(250, 0)
	outer.global_position = hero.global_position + Vector2(285, 0)
	var inner_hp: float = inner.hp
	ok(hero.cast_skill(1), "雷霆一击")
	near(inner_hp - inner.hp, 60.0, 0.01, "250 的敌人被打到（220 打不到、264 打得到）")
	near(outer.hp, outer.max_hp(), 0.001, "285 的敌人没被打到")
	ok(inner.is_slowed(), "被打到的敌人被减速")
	# 长震：再震一次，减速 6 秒
	ok(upgrades.grant("clap_long"), "拿到'长震'")
	hero.skills[1].cooldown_left = 0.0
	hero.mana = hero.max_mana()
	var inner2 = await _grunt(hero.global_position + Vector2(-240, 0))
	inner2.global_position = hero.global_position + Vector2(-240, 0)
	ok(hero.cast_skill(1), "再震一次")
	ok(inner2.is_slowed(), "又被减速")
	await seconds(5.6)
	ok(inner2.is_slowed(), "5.6 秒后还在减速（原来的 4 秒撑不到这么久）")
	await seconds(0.7)
	ok(not inner2.is_slowed(), "6.3 秒后恢复（4 + 2 = 6 秒）")


## 连锁：锤子弹给落点 250 内最近的另一个敌方单位，伤害减半、不眩晕；250 外的不弹
func test_bolt_chain() -> void:
	var hero = await _hero("hu_mountain_king", Vector2(800, 800), [0])
	var upgrades = _cards(hero)
	ok(upgrades.grant("bolt_chain"), "拿到'连锁'")
	var t1 = await _grunt(hero.global_position + Vector2(300, 0))
	var close_one = await _grunt(hero.global_position + Vector2(540, 0))   # 离落点 240 < 250
	var far_one = await _grunt(hero.global_position + Vector2(600, 0))     # 离落点 300 > 250
	var t1_hp: float = t1.hp
	var close_hp: float = close_one.hp
	var far_hp: float = far_one.hp
	ok(hero.cast_skill(0, Vector2.ZERO, t1), "对第一个敌人放风暴之锤")
	near(t1_hp - t1.hp, 100.0, 0.01, "第一个目标挨满 100")
	near(close_hp - close_one.hp, 50.0, 0.01, "连锁：240 内的另一个敌人挨 50（100 × 0.5）")
	near(far_one.hp, far_hp, 0.01, "300 外的不挨")
	ok(not close_one.is_stunned(), "连锁的第二个目标不眩晕")
	near(float(t1._stun_until) - GameClock.now, 2.0, 0.05, "第一个目标照常晕 2 秒")


## 震地锤（带 talent 的卡，grant() 不看天赋）：落点 150 内的其他敌人也晕 1 秒，160 的不晕
func test_bolt_quake() -> void:
	var hero = await _hero("hu_mountain_king", Vector2(1200, 800), [0])
	var upgrades = _cards(hero)
	ok(upgrades.grant("bolt_quake"), "拿到'震地锤'")
	var t1 = await _grunt(hero.global_position + Vector2(300, 0))
	var inner = await _grunt(hero.global_position + Vector2(440, 0))    # 离落点 140 < 150
	var outer = await _grunt(hero.global_position + Vector2(140, 0))    # 离落点 160 > 150
	ok(hero.cast_skill(0, Vector2.ZERO, t1), "放风暴之锤")
	near(float(inner._stun_until) - GameClock.now, 1.0, 0.05, "震地锤：落点 140 内的敌人晕 1 秒")
	ok(not outer.is_stunned(), "160 的不晕")
	near(float(t1._stun_until) - GameClock.now, 2.0, 0.05, "第一个目标还是锤子的 2 秒")


## 二次震击（带 talent 的卡）：第一下不进冷却；1 秒后再放成功、第二下 30（60 × 0.5）、
## 放完进正常冷却 6 秒；8.5 秒没放第二次的，冷却从过期那一刻起算
func test_clap_recast() -> void:
	var hero = await _hero("hu_mountain_king", Vector2(800, 800), [1])
	var upgrades = _cards(hero)
	ok(upgrades.grant("clap_double"), "拿到'二次震击'")
	var g1 = await _grunt(hero.global_position + Vector2(200, 0))
	var hp0: float = g1.hp
	hero.mana = hero.max_mana()
	ok(hero.cast_skill(1), "放第一下雷霆一击")
	near(hp0 - g1.hp, 60.0, 0.01, "第一下 60")
	near(hero.skills[1].cooldown_left, 0.0, 0.001, "放完第一次冷却显示 0")
	await seconds(1.0)
	var g2 = await _grunt(hero.global_position + Vector2(-200, 0))
	hero.mana = hero.max_mana()
	var hp1: float = g2.hp
	ok(hero.cast_skill(1), "1 秒后能再放")
	near(hp1 - g2.hp, 30.0, 0.01, "第二下 30（60 × 0.5）")
	near(hero.skills[1].cooldown_left, 6.0, 0.05, "第二下放完进正常冷却 6 秒")
	# 窗口过期：另一个英雄放完不下，8.5 秒后再看冷却
	var hero2 = await _hero("hu_mountain_king", Vector2(1800, 800), [1])
	var upgrades2 = _cards(hero2)
	ok(upgrades2.grant("clap_double"), "第二个英雄也拿到'二次震击'")
	hero2.mana = hero2.max_mana()
	ok(hero2.cast_skill(1), "放第一下")
	near(hero2.skills[1].cooldown_left, 0.0, 0.001, "第一下不进冷却")
	await seconds(8.5)
	near(hero2.skills[1].cooldown_left, 5.5, 0.05, "8.5 秒没放第二次：冷却 6 − 0.5 = 5.5，从过期那一刻起算")


# ---------------------------------------------------------------------------
# 重击
# ---------------------------------------------------------------------------

## 延长：触发时眩晕 1 × 1.2 = 1.2 秒
func test_bash_long() -> void:
	var hero = await _hero("hu_mountain_king", Vector2(800, 800), [2])
	var upgrades = _cards(hero)
	var target = await _grunt(hero.global_position + Vector2(60, 0))
	ok(upgrades.grant("bash_long"), "拿到'延长'")
	target.global_position = hero.global_position + Vector2(60, 0)
	listen(World.unit_damaged, func(unit, amount: float, _source) -> void:
		if unit == target and absf(float(amount) - 25.0) < 0.001:
			_bash_hits.append(GameClock.now))
	_swing_until_bash(hero, target)
	ok(_bash_hits.size() >= 1, "触发了一次重击（额外伤害正好 25）")
	if _bash_hits.size() >= 1:
		var triggered_at: float = float(_bash_hits[_bash_hits.size() - 1])
		near(float(target._stun_until) - triggered_at, 1.2, 0.05,
			"延长：眩晕 1 × 1.2 = 1.2 秒")


## 重碾：算出来的触发几率是 0.35（没卡是 0.25）
func test_bash_crush() -> void:
	var hero = await _hero("hu_mountain_king", Vector2(800, 800), [2])
	var upgrades = _cards(hero)
	var p: Dictionary = hero.skill_runtime(2).params()
	near(hero._bash_chance(p), 0.25, 0.0001, "没有卡：几率 0.25")
	ok(upgrades.grant("bash_crush"), "拿到'重碾'")
	near(hero._bash_chance(p), 0.35, 0.0001, "重碾：0.25 + 0.10 = 0.35")


## 破甲：额外伤害 25 × 1.5 = 37.5；加重和破甲一起是 25 × 1.2 × 1.5 = 45
func test_bash_pierce_and_heavy() -> void:
	var hero = await _hero("hu_mountain_king", Vector2(800, 800), [2])
	var upgrades = _cards(hero)
	var target = await _grunt(hero.global_position + Vector2(60, 0))
	ok(upgrades.grant("bash_pierce"), "拿到'破甲'")
	target.global_position = hero.global_position + Vector2(60, 0)
	var pierce_hits: Array = []
	var heavy_hits: Array = []
	listen(World.unit_damaged, func(unit, amount: float, _source) -> void:
		if unit != target:
			return
		if absf(float(amount) - 37.5) < 0.001:
			pierce_hits.append(amount)
		elif absf(float(amount) - 45.0) < 0.001:
			heavy_hits.append(amount))
	_bash_hits = []
	listen(World.unit_damaged, func(unit, amount: float, _source) -> void:
		if unit == target and (absf(float(amount) - 37.5) < 0.001 or absf(float(amount) - 45.0) < 0.001):
			_bash_hits.append(amount))
	_swing_until_bash(hero, target)
	ok(pierce_hits.size() >= 1, "破甲：触发了一次 37.5（25 × 1.5）")
	# 再拿加重：两个倍率相乘
	ok(upgrades.grant("bash_heavy"), "再拿'加重'")
	ok(is_instance_valid(target) and not target.dead, "靶子还活着，接着打")
	_bash_hits = []
	_swing_until_bash(hero, target)
	ok(heavy_hits.size() >= 1, "加重 + 破甲：触发了一次 45（25 × 1.2 × 1.5）")


# ---------------------------------------------------------------------------
# 天神下凡
# ---------------------------------------------------------------------------

## 强化：血量、护甲、攻击加成 ×1.2；持久：75 秒后才消失；疾行：期间移速 ×1.1。
## 三张卡一个英雄一起拿（互不冲突）
func test_avatar_power_lasting_swift() -> void:
	var hero = await _hero("hu_mountain_king", Vector2(800, 800), [])
	hero.level = 6
	hero.skill_points += 1
	ok(hero.learn_skill(3), "6 级学天神下凡")
	var upgrades = _cards(hero)
	ok(upgrades.grant("avatar_power"), "拿到'强化'")
	ok(upgrades.grant("avatar_lasting"), "拿到'持久'")
	ok(upgrades.grant("avatar_swift"), "拿到'疾行'")
	near(hero.skill_runtime(3).cooldown_total(), 180.0, 0.001, "没拿快速化身：冷却还是 180 秒")
	var hp0: float = hero.max_hp()
	var armor0: float = hero.get_armor()
	var damage0: float = hero.modifiers.get_value("attack_damage")
	var speed0: float = hero.modifiers.get_value("move_speed")
	hero.take_damage(300.0, null, "spell", true)
	var wounded: float = hero.hp
	hero.mana = hero.max_mana()
	ok(hero.cast_skill(3), "放天神下凡")
	near(hero.max_hp(), hp0 + 600.0, 0.01, "强化：血量加成 600（500 × 1.2）")
	near(hero.get_armor(), armor0 + 6.0, 0.01, "护甲加成 6（5 × 1.2）")
	near(hero.modifiers.get_value("attack_damage"), damage0 + 48.0, 0.01, "攻击加成 48（40 × 1.2）")
	near(hero.hp, wounded + 600.0, 0.01, "同时回 600 血（加成的血量一起放大）")
	near(hero.modifiers.get_value("move_speed"), speed0 * 1.1, 0.001, "疾行：期间移速 ×1.1")
	# 持久：60 × 1.25 = 75 秒
	await seconds(74.0)
	ok(hero.has_timed_modifier("avatar", "max_hp"), "74 秒时加成还在")
	near(hero.modifiers.get_value("move_speed"), speed0 * 1.1, 0.001, "74 秒时移速还是 ×1.1")
	await seconds(2.0)
	ok(not hero.has_timed_modifier("avatar", "max_hp"), "76 秒时加成撤掉了（75 秒到期）")
	near(hero.modifiers.get_value("move_speed"), speed0, 0.001, "移速也回原值")


## 快速化身：冷却 180 × 0.833 ≈ 150 秒
func test_avatar_quick() -> void:
	var hero = await _hero("hu_mountain_king", Vector2(800, 800), [])
	hero.level = 6
	hero.skill_points += 1
	ok(hero.learn_skill(3), "6 级学天神下凡")
	var upgrades = _cards(hero)
	ok(upgrades.grant("avatar_quick"), "拿到'快速化身'")
	near(hero.skill_runtime(3).cooldown_total(), 180.0 * 0.833, 0.05, "冷却 180 × 0.833 ≈ 150 秒")


# ---------------------------------------------------------------------------
# 深度冰冻、分裂
# ---------------------------------------------------------------------------

## 量一个敌人从被冻住到解开经过了几秒（自己累计的时间，不用全局帧号）。
## 返回 {stunned: 是否冻过, duration: 冻了几秒}
func _measure_stun_seconds(target, max_seconds: float) -> Dictionary:
	var stunned := false
	var frozen_at := 0.0
	for i in int(max_seconds * 60.0) + 30:
		await frames(1)
		if not stunned and target.is_stunned():
			stunned = true
			frozen_at = GameClock.now
		elif stunned and not target.is_stunned():
			break
	var duration := 0.0
	if stunned:
		duration = GameClock.now - frozen_at
	return {"stunned": stunned, "duration": duration}


## 深度冰冻（带 talent 的卡）：离中心 40 像素的敌人冻 2 秒，四波只冻这一次（每波重冻会是 2.75+）；
## 离中心 80 的不冻。代放组合：水元素代放的暴风雪也会冻，同样一次施法只冻一次
func test_deepfreeze() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), [0])
	var upgrades = _cards(hero)
	ok(upgrades.grant("blizzard_deepfreeze"), "拿到'深度冰冻'")
	var center: Vector2 = hero.global_position + Vector2(300, 0)
	var inner = await _grunt(center + Vector2(40, 0))
	var outer = await _grunt(center + Vector2(80, 0))
	ok(hero.cast_skill(0, center), "放暴风雪（站着引导四波）")
	var result: Dictionary = await _measure_stun_seconds(inner, 4.0)
	ok(bool(result["stunned"]), "离中心 40 的敌人被冻住")
	near(float(result["duration"]), 2.0, 0.1, "一次施法只冻一次：总共冻 2 秒（四波都重冻会是 2.75 秒以上）")
	ok(not outer.is_stunned(), "离中心 80 的不冻（44 = 110 × 0.4 圈外）")
	# 代放 + 深度冰冻：代放的暴风雪也冻，同样只冻一次
	var hero2 = await _hero("hu_archmage", Vector2(1800, 800), [0, 1])
	var upgrades2 = _cards(hero2)
	ok(upgrades2.grant("blizzard_deepfreeze"), "拿到'深度冰冻'")
	ok(upgrades2.grant("blizzard_delegate"), "拿到'水元素代放'")
	hero2.mana = hero2.max_mana()
	ok(hero2.cast_skill(1), "召出水元素")
	await frames(2)
	eq(hero2.summons.size(), 1, "1 个水元素")
	var center2: Vector2 = hero2.summons[0].global_position + Vector2(200, 0)
	var target2 = await _grunt(center2)
	ok(hero2.cast_skill(0, center2), "代放暴风雪（英雄不用站着）")
	eq(hero2.channel_count(), 0, "英雄不进入引导")
	var result2: Dictionary = await _measure_stun_seconds(target2, 4.0)
	ok(bool(result2["stunned"]), "代放的暴风雪也把敌人冻住")
	near(float(result2["duration"]), 2.0, 0.1, "代放的四波同样只冻一次：总共冻 2 秒")


## 分裂（带 talent 的卡）：水元素（血 400）死了以后原地出现 2 个血 140 的小水元素
## （400 × 0.35），攻击 7（17.5 × 0.4），剩下的存活时间照旧；小的死了不再分裂
func test_water_split() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), [1])
	var upgrades = _cards(hero)
	ok(upgrades.grant("water_split"), "拿到'分裂'")
	eq(hero.skill_flags("water_elemental"), ["split_on_death"], "开关登记了")
	hero.mana = hero.max_mana()
	ok(hero.cast_skill(1), "召出水元素")
	await frames(2)
	eq(hero.summons.size(), 1, "1 个水元素")
	var parent = hero.summons[0]
	near(parent.max_hp(), 400.0, 0.01, "水元素血 400")
	var life: float = parent.timed_life_until
	parent.take_damage(999999.0, hero, "spell", true)
	ok(parent.dead, "水元素死了")
	# 死亡是每 0.5 秒看一次，最多等 1.5 秒
	var smalls: Array = []
	for i in 90:
		await frames(1)
		if hero.summons.size() == 2:
			smalls = hero.summons.duplicate()
			break
	eq(smalls.size(), 2, "原地出现 2 个小水元素")
	for s in smalls:
		near(s.max_hp(), 140.0, 0.01, "小的血 140（400 × 0.35）")
		near(s.modifiers.get_value("attack_damage"), 17.5 * 0.4, 0.001, "小的攻击 7（17.5 × 0.4）")
		near(s.timed_life_until, life, 0.2, "剩下的存活时间照旧")
	# 小的死了不再分裂
	smalls[0].take_damage(999999.0, hero, "spell", true)
	await seconds(0.9)
	eq(hero.summons.size(), 1, "小水元素死了没有再分裂")
	ok(hero.summons[0] == smalls[1], "剩下的还是另一个小的")


## 到了时间自己消失的水元素不算“死亡”：不分裂（分出来的小的没有剩下的存活时间，只会白响两声）
func test_water_split_skips_expired() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), [1])
	var upgrades = _cards(hero)
	ok(upgrades.grant("water_split"), "拿到'分裂'")
	hero.mana = hero.max_mana()
	ok(hero.cast_skill(1), "召出水元素")
	await frames(2)
	eq(hero.summons.size(), 1, "1 个水元素")
	hero.summons[0].timed_life_until = GameClock.now + 0.1
	await seconds(2.0)
	eq(hero.summons.size(), 0, "到点的水元素消失了")
	eq(hero._split_children.size(), 0, "到点消失的没有分裂")


# ---------------------------------------------------------------------------
# 存档
# ---------------------------------------------------------------------------

## 测试全程存档写到 F 盘以外的测试文件，不碰玩家的真存档
func test_save_path() -> void:
	eq(String(SaveData.file_path), TEST_SAVE, "存档路径是 setup 里换成的测试文件")
	ok(String(SaveData.file_path) != "user://war3_like_save.json", "不是玩家的真存档")
