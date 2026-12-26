extends "res://tests/support/test_case.gd"
## V5-01：联动卡的规则和暴风雪名下的五张卡。
##   规则：带 requires 的卡要那个技能学了才进池；requires 写错了数据检查拦；英雄身上可以同时有好几轮
##   不站着引导的暴风雪；免费的暴风雪不耗蓝、不进冷却、不算施放。
##   五张卡：暴雪唤潮、无尽风雪、川流不息、寒冰淬体、奥术洪流；联动时冒字；卡上的数能调、立刻生效。
##   都在 2400×1600 的空图上做：真英雄、真的技能卡系统、假关卡（照 v3_06 的办法）。
##   靶子用敌方农民（不反击、不走动）。英雄和水元素离靶子 240 像素以上，它们不会自己去打。

const SkillEffects := preload("res://scripts/skills/skill_effects.gd")
const SkillUpgradesScript := preload("res://scripts/systems/skill_upgrades.gd")
const EffectScript := preload("res://scripts/fx/effect.gd")

const MAP := Rect2(0, 0, 2400, 1600)
const TEST_SAVE := "user://test_v5_01_blizzard_links_save.json"
const BLIZZARD := 0                 # 大法师的技能序号：Q 暴风雪、W 召唤水元素
const WATER := 1
const WAVE_DAMAGE := 40.0           # 1 级暴风雪每一波（农民护甲 0、中等甲，法术不减免）
const MANA_PATH := "skill_upgrades.cards.blizzard_arcane.mods.blizzard.hit_mana"
const NEW_CARDS := ["blizzard_calltide", "blizzard_endless", "blizzard_flow", "blizzard_temper", "blizzard_arcane"]
const GATED := ["blizzard_calltide", "blizzard_flow", "blizzard_temper"]   # 要学了召唤水元素才进池的三张

var ally: PlayerState
var enemy: PlayerState
var _tuning
var _registry
var _save_path: String
var _card_nodes: Array = []        # 本测试建的技能卡系统和假 game，teardown 释放


## 技能卡系统把效果登记在 game.hero 上；不开整关时用一个只带 hero 的假 game
class FakeGame extends Node:
	var hero = null

	func has_talent(_key: String) -> bool:
		return false


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 59
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	_tuning = tree.root.get_node("Tuning")
	_registry = tree.root.get_node("DataRegistry")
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
	_tuning.reset_all()
	_registry.reload_all()
	World.reset()
	SaveData.file_path = _save_path
	SaveData.load_data()


# ---------------------------------------------------------------------------
# 公用的造法
# ---------------------------------------------------------------------------

## 造一个大法师，等它进场，按顺序学几个技能（开局 1 个技能点，要多学就补上）
func _hero(pos: Vector2, learn: Array = []):
	var hero = World.spawn_unit("hu_archmage", ally, pos)
	await frames(2)
	hero.skill_points += maxi(0, learn.size() - 1)
	for index in learn:
		hero.learn_skill(index)
	return hero


## 给英雄配一个技能卡系统（真的 grant 路径），返回它
func _cards(hero):
	var fake := FakeGame.new()
	fake.hero = hero
	var upgrades = SkillUpgradesScript.new()
	upgrades.configure(fake, 59)
	tree.root.add_child(fake)
	tree.root.add_child(upgrades)
	_card_nodes.append(fake)
	_card_nodes.append(upgrades)
	return upgrades


## 造一个敌方农民当靶子（生成时会挪到最近的空位，摆完再放回精确位置）
func _peasant(pos: Vector2):
	var target = World.spawn_unit("hu_peasant", enemy, pos)
	target.global_position = pos
	await frames(2)
	return target


## 靶子的满血（数据表里农民的血；护甲 0、中等甲，法术伤害不减免，所以每一波正好掉 40）
func _peasant_hp() -> float:
	return float(DataRegistry.get_unit("hu_peasant").hp)


## 血厚的靶子：挨完九波也不死
func _tough_peasant(pos: Vector2):
	var target = await _peasant(pos)
	target.modifiers.set_base("max_hp", 1000.0)
	target.hp = 1000.0
	return target


## 英雄放一次召唤水元素（蓝先补满）
func _cast_water(hero) -> void:
	hero.mana = hero.max_mana()
	ok(hero.cast_skill(WATER), "放一次召唤水元素")
	await frames(2)


## 落一波冰雨（直接调那一波，不走施法）
func _wave(hero, center: Vector2) -> void:
	SkillEffects.blizzard_wave(hero, hero.skill_data(BLIZZARD), hero.skill_level(BLIZZARD), center)


## 还活着的水元素
func _living(hero) -> Array:
	var result: Array = []
	for s in hero.summons:
		if is_instance_valid(s) and not s.dead:
			result.append(s)
	return result


## 世界上文字是 text 的飘字有几个
func _text_count(text: String) -> int:
	var count := 0
	for n in World.unit_root.get_children():
		if n.get_script() == EffectScript and int(n.get("kind")) == EffectScript.Kind.TEXT and String(n.get("text")) == text:
			count += 1
	return count


## 把 skill_upgrades.json 的内容拼回一份整表（改坏了再拿去检查）
func _card_doc() -> Dictionary:
	var cards: Dictionary = {}
	for key in DataRegistry.skill_upgrades:
		cards[key] = (DataRegistry.skill_upgrades[key] as Dictionary).duplicate(true)
	var doc: Dictionary = DataRegistry.skill_upgrade_rules.duplicate(true)
	doc["cards"] = cards
	return doc


# ---------------------------------------------------------------------------
# 数据和规则
# ---------------------------------------------------------------------------

## 五张卡的 key、名字、档、归属、进池条件照规格第 3 节；描述不超过 40 个字；名字不和别的卡重复
func test_card_data() -> void:
	var expect := {
		"blizzard_calltide": ["暴雪唤潮", "gold", "water_elemental"],
		"blizzard_endless": ["无尽风雪", "gold", ""],
		"blizzard_flow": ["川流不息", "blue", "water_elemental"],
		"blizzard_temper": ["寒冰淬体", "blue", "water_elemental"],
		"blizzard_arcane": ["奥术洪流", "blue", ""],
	}
	for key in expect:
		var card: Dictionary = DataRegistry.get_skill_upgrade(key)
		ok(not card.is_empty(), "数据表里有 %s" % key)
		if card.is_empty():
			continue
		eq(String(card.get("name_cn", "")), String(expect[key][0]), "%s 的名字" % key)
		eq(String(card.get("rarity", "")), String(expect[key][1]), "%s 的档" % key)
		eq(String(card.get("skill", "")), "blizzard", "%s 归暴风雪" % key)
		eq(String(card.get("requires", "")), String(expect[key][2]), "%s 的进池条件" % key)
		var desc := String(card.get("desc", ""))
		ok(not desc.is_empty() and desc.length() <= 40, "%s 的描述不超过 40 个字（现在 %d 个）" % [key, desc.length()])
		var same_name := 0
		for other in DataRegistry.skill_upgrades:
			if String(DataRegistry.skill_upgrades[other].get("name_cn", "")) == String(expect[key][0]):
				same_name += 1
		eq(same_name, 1, "'%s' 这个名字只有一张卡用" % String(expect[key][0]))
	eq(DataRegistry.load_errors.size(), 0, "底表装载没有错误")


## 只学了暴风雪：池子里有无尽风雪、奥术洪流，没有要召唤水元素的三张；学了召唤水元素以后五张都在
func test_requires_gates_pool() -> void:
	var hero = await _hero(Vector2(400, 800), [BLIZZARD])
	var upgrades = _cards(hero)
	var pool: Array = upgrades._available_cards("blizzard")
	for key in ["blizzard_endless", "blizzard_arcane"]:
		ok(pool.has(key), "只学了暴风雪：池子里有 %s" % key)
	for key in GATED:
		ok(not pool.has(key), "只学了暴风雪：池子里没有 %s" % key)
	hero.skill_points += 1
	ok(hero.learn_skill(WATER), "再学召唤水元素")
	pool = upgrades._available_cards("blizzard")
	for key in NEW_CARDS:
		ok(pool.has(key), "学了召唤水元素以后：%s 进池" % key)


## requires 写了不存在的技能、写了自己的技能，各报一行点名的错；原样时不报
func test_requires_is_validated() -> void:
	var doc := _card_doc()
	var problems: PackedStringArray = DataRegistry.validate_skill_upgrade_table(doc)
	eq(problems.size(), 0, "正常的表查不出问题")
	doc = _card_doc()
	(doc["cards"]["blizzard_calltide"] as Dictionary)["requires"] = "no_such_skill"
	problems = DataRegistry.validate_skill_upgrade_table(doc)
	eq(problems.size(), 1, "requires 写了不存在的技能：一行错误")
	if problems.size() == 1:
		ok(String(problems[0]).contains("blizzard_calltide") and String(problems[0]).contains("no_such_skill"),
			"点名卡和那个技能：%s" % problems[0])
	doc = _card_doc()
	(doc["cards"]["blizzard_calltide"] as Dictionary)["requires"] = "blizzard"
	problems = DataRegistry.validate_skill_upgrade_table(doc)
	eq(problems.size(), 1, "requires 写了它自己的技能：一行错误")
	if problems.size() == 1:
		ok(String(problems[0]).contains("blizzard_calltide"), "点名卡：%s" % problems[0])


# ---------------------------------------------------------------------------
# 不站着引导的暴风雪
# ---------------------------------------------------------------------------

## 暴风雪没学放不出来；学了以后免费放一轮：四波共 160，不耗蓝、不进冷却、不站着引导；英雄倒下时清掉
func test_free_blizzard() -> void:
	var hero = await _hero(Vector2(400, 800), [WATER])
	ok(not hero.start_free_blizzard(Vector2(1000, 800)), "暴风雪没学：放不出来")
	eq(hero.delegated_count(), 0, "没有冰雨在落")

	hero = await _hero(Vector2(400, 800), [BLIZZARD])
	var center := Vector2(1000, 800)
	var target = await _peasant(center)
	var mana_before: float = hero.mana
	ok(hero.start_free_blizzard(center), "学了暴风雪：放出来了")
	eq(hero.delegated_count(), 1, "一轮在落")
	eq(hero.channel_count(), 0, "英雄不用站着引导")
	ok(await wait_until(func() -> bool: return hero.delegated_count() == 0, 120), "四波落完")
	near(target.hp, _peasant_hp() - 4.0 * WAVE_DAMAGE, 0.01, "一个农民挨满四波")
	ok(hero.mana >= mana_before - 0.001, "不耗蓝（英雄自己还会回一点）")
	near(hero.cooldown_left(BLIZZARD), 0.0, 0.001, "不进冷却")

	hero.start_free_blizzard(center)
	hero.start_free_blizzard(Vector2(1300, 800))
	eq(hero.delegated_count(), 2, "又放了两轮")
	hero.die(null)
	eq(hero.delegated_count(), 0, "英雄倒下：都清掉")
	await frames(3)
	ok(is_instance_valid(target), "事件之后再跑几帧，靶子还在")


## 三轮同时放（一轮代放、两轮免费的，其中一轮伤害减半），各落各的：1 秒内都落完；两个农民各挨 160，一个挨 80
func test_many_at_once() -> void:
	var hero = await _hero(Vector2(400, 800), [BLIZZARD])
	var centers: Array = [Vector2(1000, 400), Vector2(1000, 800), Vector2(1000, 1200)]
	var targets: Array = []
	for c in centers:
		targets.append(await _peasant(c))
	hero.start_delegated_blizzard(hero.skill_data(BLIZZARD), 1, centers[0])
	hero.start_free_blizzard(centers[1])
	hero.start_free_blizzard(centers[2], 0.5)
	eq(hero.delegated_count(), 3, "三轮同时落")
	# 一轮 4 波要 0.75 秒。三轮是同时落的，1 秒内就该都落完；一轮放完再放下一轮的话，最后一轮要到
	# 1.8 秒左右才落完（后开的那轮已经过了点，头两波会连着落）。原来等 2 秒，分不出来
	ok(await wait_until(func() -> bool: return hero.delegated_count() == 0, 60), "三轮同时落：1 秒内都落完")
	for i in 2:
		ok(is_instance_valid(targets[i]), "第 %d 个靶子还在" % i)
		if is_instance_valid(targets[i]):
			near(targets[i].hp, _peasant_hp() - 4.0 * WAVE_DAMAGE, 0.01, "第 %d 个农民挨满四波" % i)
	near(targets[2].hp, _peasant_hp() - 4.0 * WAVE_DAMAGE * 0.5, 0.01, "伤害减半的那一轮：一共 80")
	await frames(3)


# ---------------------------------------------------------------------------
# 五张卡
# ---------------------------------------------------------------------------

## 无尽风雪：4 波变 9 波，每波 28，一共 252；再拿加深冰雨是每波 33.6。不站着引导的和站着引导的都是 9 波
func test_endless_waves() -> void:
	var hero = await _hero(Vector2(400, 800), [BLIZZARD])
	var upgrades = _cards(hero)
	eq(hero.blizzard_waves(hero.skill_data(BLIZZARD), 1), 4, "没有卡：4 波")
	ok(upgrades.grant("blizzard_endless"), "拿到'无尽风雪'")
	eq(hero.blizzard_waves(hero.skill_data(BLIZZARD), 1), 9, "4 波变 9 波")

	var center := Vector2(1000, 800)
	var first = await _tough_peasant(center)
	var hp0: float = first.hp
	hero.start_free_blizzard(center)
	await frames(2)
	near(hp0 - first.hp, 28.0, 0.01, "第一波就落了，每波 28（40 × 0.7）")
	ok(await wait_until(func() -> bool: return hero.delegated_count() == 0, 240), "九波落完")
	near(hp0 - first.hp, 252.0, 0.01, "九波一共 252")

	ok(upgrades.grant("blizzard_deepen"), "再拿'加深冰雨'")
	var second = await _tough_peasant(Vector2(1000, 1100))
	hp0 = second.hp
	ok(hero.cast_skill(BLIZZARD, Vector2(1000, 1100)), "站着引导放一轮")
	eq(hero.channel_count(), 1, "站着引导")
	ok(await wait_until(func() -> bool: return hero.channel_count() == 0, 240), "引导结束")
	near(hp0 - second.hp, 33.6 * 9.0, 0.05, "每波 33.6（40 × 0.7 × 1.2），九波")


## 川流不息：每落一波，召唤水元素的冷却少 0.5 秒；冷却已经好了就不动，也不会存起来
func test_wave_cut() -> void:
	var hero = await _hero(Vector2(400, 800), [BLIZZARD, WATER])
	var upgrades = _cards(hero)
	await _cast_water(hero)
	var water = hero.skill_runtime(WATER)
	near(water.cooldown_left, 30.0, 0.2, "刚放完：冷却 30 秒")
	var left: float = water.cooldown_left
	_wave(hero, Vector2(1000, 800))
	near(water.cooldown_left, left, 0.001, "没有卡：落一波不减")
	ok(upgrades.grant("blizzard_flow"), "拿到'川流不息'")
	_wave(hero, Vector2(1000, 800))
	near(water.cooldown_left, left - 0.5, 0.001, "落一波少 0.5 秒")
	_wave(hero, Vector2(1000, 800))
	near(water.cooldown_left, left - 1.0, 0.001, "再落一波又少 0.5 秒")
	water.cooldown_left = 0.2
	_wave(hero, Vector2(1000, 800))
	near(water.cooldown_left, 0.0, 0.001, "只剩 0.2 的时候减到 0 为止")
	_wave(hero, Vector2(1000, 800))
	near(water.cooldown_left, 0.0, 0.001, "冷却已经好了：不动，也不存起来")


## 寒冰淬体：一波打中 2 个敌人，落点 300 以内的水元素生命上限 +2、回 2 点血；外面的不变
func test_hit_temper() -> void:
	var hero = await _hero(Vector2(400, 800), [WATER])
	var upgrades = _cards(hero)
	await _cast_water(hero)
	var inside = _living(hero)[0]
	var outside = SkillEffects.spawn_summon(hero, "hu_water_elemental", 1, Vector2(1700, 800), 60.0)
	await frames(2)
	var center := Vector2(1000, 800)
	var near_a = await _peasant(Vector2(900, 800))
	var near_b = await _peasant(Vector2(950, 870))
	# 一个站在落点 300 以内（朝着远离靶子的方向），一个站在 600 以外
	inside.global_position = center + Vector2(200, 0)
	outside.global_position = center + Vector2(700, 0)
	inside.hp -= 10.0
	var hp_in: float = inside.hp
	var max_in: float = inside.max_hp()
	var hp_out: float = outside.hp
	var max_out: float = outside.max_hp()
	_wave(hero, center)
	eq(inside.link_temper_stacks, 0, "没有卡：层数不变")
	near(inside.max_hp(), max_in, 0.001, "没有卡：生命上限不变")
	ok(upgrades.grant("blizzard_temper"), "拿到'寒冰淬体'")
	_wave(hero, center)
	eq(inside.link_temper_stacks, 2, "打中 2 个敌人：2 层")
	near(inside.max_hp(), max_in + 2.0, 0.001, "生命上限 +2")
	near(inside.hp, hp_in + 2.0, 0.001, "回了 2 点血")
	eq(outside.link_temper_stacks, 0, "600 以外的没有层数")
	near(outside.max_hp(), max_out, 0.001, "外面的生命上限不变")
	near(outside.hp, hp_out, 0.001, "外面的血不变")
	await frames(3)


## 奥术洪流：一波打中 3 个敌人回 6 点蓝；没有卡不回；快满的时候不超过上限
func test_hit_mana() -> void:
	var hero = await _hero(Vector2(400, 800), [BLIZZARD])
	var upgrades = _cards(hero)
	var center := Vector2(1000, 800)
	await _peasant(Vector2(900, 800))
	await _peasant(Vector2(1000, 745))
	await _peasant(Vector2(1100, 800))
	hero.mana = 100.0
	_wave(hero, center)
	near(hero.mana, 100.0, 0.001, "没有卡：不回蓝")
	ok(upgrades.grant("blizzard_arcane"), "拿到'奥术洪流'")
	hero.mana = 100.0
	_wave(hero, center)
	near(hero.mana, 106.0, 0.001, "打中 3 个敌人：回 6 点")
	hero.mana = hero.max_mana() - 3.0
	_wave(hero, center)
	near(hero.mana, hero.max_mana(), 0.001, "只差 3 点：回到上限就停")


## 暴雪唤潮：施放暴风雪多召 1 个水元素，血 200、攻击 8.75，站在落点旁朝英雄那一侧，存活时间和普通的一样
func test_cast_summon() -> void:
	var hero = await _hero(Vector2(400, 800), [BLIZZARD, WATER])
	var upgrades = _cards(hero)
	var center := Vector2(1000, 800)
	hero.mana = hero.max_mana()
	ok(hero.cast_skill(BLIZZARD, center), "放一次暴风雪")
	eq(_living(hero).size(), 0, "没有卡：暴风雪不召水元素")
	ok(upgrades.grant("blizzard_calltide"), "拿到'暴雪唤潮'")
	hero.skill_runtime(BLIZZARD).cooldown_left = 0.0
	hero.mana = hero.max_mana()
	var now: float = GameClock.now
	ok(hero.cast_skill(BLIZZARD, center), "再放一次")
	var summons := _living(hero)
	eq(summons.size(), 1, "多召了 1 个水元素")
	if summons.is_empty():
		return
	var unit = summons[0]
	near(unit.max_hp(), 400.0 * 0.5, 0.01, "血量是一半")
	near(unit.modifiers.get_value("attack_damage"), 17.5 * 0.5, 0.01, "攻击是一半")
	near(unit.timed_life_until - now, 60.0, 0.1, "存活时间和普通的一样")
	var offset: Vector2 = unit.global_position - center
	# 找空位时会对齐到 32 像素的格子中心，所以不会正好是 90，但一定是落在落点旁、朝英雄那一侧
	ok(offset.length() > 60.0 and offset.length() < 140.0, "站在落点旁（离落点 %.0f 像素）" % offset.length())
	ok(signf(offset.x) == signf(hero.global_position.x - center.x), "朝英雄那一侧")


## 免费的暴风雪不算施放：不触发暴雪唤潮
func test_free_blizzard_does_not_summon() -> void:
	var hero = await _hero(Vector2(400, 800), [BLIZZARD, WATER])
	var upgrades = _cards(hero)
	ok(upgrades.grant("blizzard_calltide"), "拿到'暴雪唤潮'")
	hero.start_free_blizzard(Vector2(1000, 800))
	await frames(2)
	eq(_living(hero).size(), 0, "免费的暴风雪不召水元素")


## 水元素代放也算施放：也多召 1 个，英雄不站着引导
func test_delegate_cast_also_summons() -> void:
	var hero = await _hero(Vector2(400, 800), [BLIZZARD, WATER])
	var upgrades = _cards(hero)
	ok(upgrades.grant("blizzard_calltide"), "拿到'暴雪唤潮'")
	ok(upgrades.grant("blizzard_delegate"), "拿到'水元素代放'")
	await _cast_water(hero)
	var before: int = _living(hero).size()
	eq(before, 1, "先有一个水元素")
	hero.mana = hero.max_mana()
	ok(hero.cast_skill(BLIZZARD, hero.global_position + Vector2(100, 0)), "代放一次暴风雪")
	eq(hero.channel_count(), 0, "不站着引导")
	eq(_living(hero).size(), before + 1, "代放的也算施放：又多 1 个")


## 冒字：暴雪唤潮触发时，世界上有一个“唤潮”的飘字
func test_cast_summon_word() -> void:
	var hero = await _hero(Vector2(400, 800), [BLIZZARD, WATER])
	var upgrades = _cards(hero)
	eq(_text_count("唤潮"), 0, "还没有")
	ok(upgrades.grant("blizzard_calltide"), "拿到'暴雪唤潮'")
	hero.mana = hero.max_mana()
	ok(hero.cast_skill(BLIZZARD, Vector2(1000, 800)), "放一次暴风雪")
	eq(_text_count("唤潮"), 1, "冒了“唤潮”")
	hero.start_free_blizzard(Vector2(1300, 800))
	eq(_text_count("唤潮"), 1, "免费的暴风雪不冒")


## 能调、立刻生效：把奥术洪流的回蓝从 2 改成 5，再改回去
func test_tuning_live() -> void:
	var hero = await _hero(Vector2(400, 800), [BLIZZARD])
	var upgrades = _cards(hero)
	ok(upgrades.grant("blizzard_arcane"), "拿到'奥术洪流'")
	var center := Vector2(1000, 800)
	await _peasant(center)
	hero.mana = 100.0
	_wave(hero, center)
	near(hero.mana, 102.0, 0.001, "默认回 2 点")
	# 游戏里是 main 监听调数值的变化、调 skill_upgrades.refresh_from_data()；假关卡里自己调一次
	var result: Dictionary = _tuning.set_value(MANA_PATH, 5.0, false)
	ok(bool(result.get("ok", false)), "页面能改这一项：%s" % str(result.get("error", "")))
	upgrades.refresh_from_data()
	hero.mana = 100.0
	_wave(hero, center)
	near(hero.mana, 105.0, 0.001, "改完马上回 5 点")
	_tuning.reset_value(MANA_PATH, false)
	upgrades.refresh_from_data()
	hero.mana = 100.0
	_wave(hero, center)
	near(hero.mana, 102.0, 0.001, "恢复默认又回 2 点")


## 没拿卡时和原来一样：4 波、每波 40、不回蓝、水元素的血量上限不变
func test_no_card_unchanged() -> void:
	var hero = await _hero(Vector2(400, 800), [BLIZZARD, WATER])
	_cards(hero)
	var center := Vector2(1000, 800)
	var target = await _peasant(center)
	await _cast_water(hero)
	var elemental = _living(hero)[0]
	elemental.global_position = center + Vector2(200, 0)
	var max_hp: float = elemental.max_hp()
	var hp: float = elemental.hp
	near(max_hp, 400.0, 0.01, "1 级水元素 400 血")
	hero.mana = 100.0
	_wave(hero, center)
	near(target.hp, _peasant_hp() - WAVE_DAMAGE, 0.01, "每波 40")
	near(hero.mana, 100.0, 0.001, "不回蓝")
	near(elemental.max_hp(), max_hp, 0.001, "生命上限不变")
	near(elemental.hp, hp, 0.001, "血不变")
	await frames(3)
