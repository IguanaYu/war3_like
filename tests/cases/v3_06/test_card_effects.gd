extends "res://tests/support/test_case.gd"
## V3-06 第二块：16 张卡的效果真正生效（界面在第三块）。
##   倍率和取值的"读的地方"：暴风雪的伤害/范围/耗蓝/冷却/施法距离、引导节奏、命中减速，
##   召唤物的血量攻击/存活/数量/护甲类型；两张金卡的打法：水元素代放暴风雪、水元素的加速光环；
##   卡和装备叠、调数值页面改了卡上的数跟着变。不带卡时行为和原来一样。

const SkillEffects := preload("res://scripts/skills/skill_effects.gd")
const SkillUpgradesScript := preload("res://scripts/systems/skill_upgrades.gd")
const UnitScript := preload("res://scripts/units/unit.gd")

const MAP := Rect2(0, 0, 2400, 1600)
const TEST_SAVE := "user://test_v3_06_card_effects_save.json"
const NO_CARD_WAVES := [0.0, 0.25, 0.5, 0.75]   # 没有卡：四波的时刻（间隔 0.25）
const FASTCAST_WAVES := [0.0, 0.2, 0.4, 0.6]    # 快速引导：0.6 ÷（4 − 1）= 0.2 间隔

var ally: PlayerState
var enemy: PlayerState
var _tuning
var _registry
var _save_path: String
var _card_nodes: Array = []        # 本测试建的技能卡系统和假 game，teardown 释放


## 技能卡系统把效果登记在 game.hero 上；不开整关时用一个只带 hero 的假 game
class FakeGame extends Node:
	var hero = null

	## 07 起带 talent 的卡进池前要问 game.has_talent；假关卡一律答"没买"（07 的 test_skill_cards_two
	## 里有一个会答"买了"的版本）
	func has_talent(_key: String) -> bool:
		return false


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 53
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

## 造一个英雄，等它进场，按顺序学几个技能（开局 1 个技能点，要多学就补上）
func _hero(key: String, pos: Vector2, learn: Array = []):
	var hero = World.spawn_unit(key, ally, pos)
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
	upgrades.configure(fake, 7)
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


## 造一个友方步兵
func _footman(pos: Vector2):
	var unit = World.spawn_unit("hu_footman", ally, pos)
	unit.global_position = pos
	await frames(2)
	return unit


# ---------------------------------------------------------------------------
# 暴风雪的数字卡
# ---------------------------------------------------------------------------

## 扩大范围：半径 110 × 1.18 = 129.8；离中心 125 的敌人被打到，135 的打不到
func test_widen() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), [0])
	var upgrades = _cards(hero)
	var blizzard: SkillData = hero.skill_data(0)
	near(hero.skill_radius(blizzard), 110.0, 0.001, "没有卡：半径 110")
	ok(upgrades.grant("blizzard_widen"), "拿到'扩大范围'")
	near(hero.skill_radius(blizzard), 129.8, 0.001, "半径 110 × 1.18 = 129.8")
	var center: Vector2 = hero.global_position + Vector2(300, 0)
	var inside = await _peasant(center + Vector2(-125, 0))
	var outside = await _peasant(center + Vector2(0, 135))
	var hp_inside: float = inside.hp
	var hp_outside: float = outside.hp
	SkillEffects.blizzard_wave(hero, blizzard, 1, center)
	near(hp_inside - inside.hp, 40.0, 0.01, "离中心 125 的敌人被打到（第一波 40，农民不减免）")
	near(outside.hp, hp_outside, 0.01, "离中心 135 的敌人没被打到（在 129.8 的圈外）")


## 加深冰雨：一波 48（40 × 1.2）
func test_deepen() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), [0])
	var upgrades = _cards(hero)
	ok(upgrades.grant("blizzard_deepen"), "拿到'加深冰雨'")
	near(hero.skill_mod("blizzard", "damage_mult"), 1.2, 0.0001, "伤害倍率 1.2")
	var target = await _peasant(hero.global_position + Vector2(300, 0))
	var hp0: float = target.hp
	SkillEffects.blizzard_wave(hero, hero.skill_data(0), 1, target.global_position)
	near(hp0 - target.hp, 48.0, 0.01, "一波 48（40 × 1.2）")


## 节省（暴风雪）：1 级耗蓝 60（75 × 0.8），冷却不变
func test_blizzard_save() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), [0])
	var upgrades = _cards(hero)
	eq(hero.skill_runtime(0).mana_cost(), 75, "没有卡：1 级耗蓝 75")
	ok(upgrades.grant("blizzard_save"), "拿到'节省'")
	eq(hero.skill_runtime(0).mana_cost(), 60, "1 级耗蓝 60（75 × 0.8）")
	near(hero.skill_runtime(0).cooldown_total(), 6.0, 0.001, "冷却不受影响")


## 冰霜减速：被打中的敌人 1 秒后移速是 70%，2.1 秒后恢复
func test_frost_slow() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), [0])
	var upgrades = _cards(hero)
	ok(upgrades.grant("blizzard_frost"), "拿到'冰霜减速'")
	var target = await _peasant(hero.global_position + Vector2(300, 0))
	var base_speed: float = target.modifiers.get_value("move_speed")
	SkillEffects.blizzard_wave(hero, hero.skill_data(0), 1, target.global_position)
	await frames(2)
	ok(target.is_slowed(), "被打中的敌人被减速")
	near(target.modifiers.get_value("move_speed") * target._speed_mult(), base_speed * 0.7, 0.001,
		"被打中后移速是 70%")
	await seconds(1.0)
	ok(target.is_slowed(), "1 秒后还在减速")
	near(target.modifiers.get_value("move_speed") * target._speed_mult(), base_speed * 0.7, 0.001,
		"1 秒后移速还是 70%")
	await seconds(1.1)
	ok(not target.is_slowed(), "2.1 秒后恢复")
	near(target.modifiers.get_value("move_speed") * target._speed_mult(), base_speed, 0.001,
		"2.1 秒后移速回到原值")


## 快速引导：四波落在 0、0.2、0.4、0.6 秒（没有卡是 0、0.25、0.5、0.75）
func test_fastcast() -> void:
	var plain = await _hero("hu_archmage", Vector2(600, 600), [0])
	var fast = await _hero("hu_archmage", Vector2(1800, 600), [0])
	var upgrades = _cards(fast)
	ok(upgrades.grant("blizzard_fastcast"), "拿到'快速引导'")
	var center_plain: Vector2 = plain.global_position + Vector2(400, 0)
	var center_fast: Vector2 = fast.global_position + Vector2(-400, 0)
	var target_plain = await _peasant(center_plain)
	var target_fast = await _peasant(center_fast)
	var hits_plain: Array = []
	var hits_fast: Array = []
	listen(World.unit_damaged, func(unit, _amount: float, _source) -> void:
		if unit == target_plain:
			hits_plain.append(GameClock.now)
		if unit == target_fast:
			hits_fast.append(GameClock.now))
	var t0 := GameClock.now
	ok(plain.cast_skill(0, center_plain), "没有卡：放暴风雪")
	ok(fast.cast_skill(0, center_fast), "有卡：放暴风雪")
	eq(plain.channel_count(), 1, "没有卡：英雄站着引导")
	eq(fast.channel_count(), 1, "快速引导还是站着引导，只是更快")
	await seconds(1.2)
	eq(plain.channel_count(), 0, "四波落完，引导结束")
	eq(hits_plain.size(), 4, "没有卡：四波都落了")
	eq(hits_fast.size(), 4, "有卡：四波都落了")
	# 每一波落在原定的时刻（晚得再多也不超过一帧）：下一波是按"上一波原定的时刻 + 间隔"排的，节拍不往后漂
	for i in 4:
		if i < hits_plain.size():
			var plain_t: float = float(hits_plain[i]) - t0
			near(plain_t, float(NO_CARD_WAVES[i]), 0.05, "没有卡：第 %d 波落在 %.2f 秒" % [i + 1, NO_CARD_WAVES[i]])
		if i < hits_fast.size():
			var fast_t: float = float(hits_fast[i]) - t0
			near(fast_t, float(FASTCAST_WAVES[i]), 0.05, "快速引导：第 %d 波落在 %.2f 秒" % [i + 1, FASTCAST_WAVES[i]])


## 远掷：离英雄 880 像素的目标能放（700 × 1.286 = 900.2），920 的不能
func test_farcast() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), [0])
	var upgrades = _cards(hero)
	var target_880: Vector2 = hero.global_position + Vector2(880, 0)
	var target_920: Vector2 = hero.global_position + Vector2(920, 0)
	eq(hero.can_cast(0, target_880), false, "没有卡：880 的目标放不出来（射程 700）")
	eq(hero.cannot_cast_reason(0, target_920), "距离不够", "920 也不行")
	ok(upgrades.grant("blizzard_farcast"), "拿到'远掷'")
	near(hero.skill_mod("blizzard", "range_mult"), 1.286, 0.0001, "施法距离倍率 1.286")
	eq(hero.can_cast(0, target_880), true, "880 的目标能放")
	eq(hero.cannot_cast_reason(0, target_920), "距离不够", "920 的目标不能放")


# ---------------------------------------------------------------------------
# 金卡：水元素代放
# ---------------------------------------------------------------------------

## 没有水元素放不出来；落点要在水元素 300 内；放完英雄不站着引导、马上能走，四波照样落完；
## 水元素在第二波后死掉，后两波照样落
func test_delegate() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), [0, 1])
	var upgrades = _cards(hero)
	ok(upgrades.grant("blizzard_delegate"), "拿到'水元素代放'")
	eq(hero.skill_flags("blizzard"), ["delegate_cast"], "开关登记了")
	eq(hero.cannot_cast_reason(0), "没有水元素，放不出来", "没有水元素：不选目标也提示放不出来")
	eq(hero.cannot_cast_reason(0, hero.global_position + Vector2(100, 0)),
		"没有水元素，放不出来", "选了目标也一样")
	# 召一个水元素
	ok(hero.cast_skill(1), "召出水元素")
	await frames(2)
	eq(hero.summons.size(), 1, "1 个水元素")
	var summon = hero.summons[0]
	# 落点限制改看水元素：320 的放不出来，280 的能放
	var too_far: Vector2 = summon.global_position + Vector2(320, 0)
	eq(hero.cannot_cast_reason(0, too_far), "落点要在水元素附近", "离水元素 320 的目标放不出来")
	var center: Vector2 = summon.global_position + Vector2(280, 0)
	var target = await _peasant(center)
	eq(hero.can_cast(0, center), true, "目标在水元素 280 内能放")
	hero.mana = hero.max_mana()
	var hero_pos: Vector2 = hero.global_position
	ok(hero.cast_skill(0, center), "代放暴风雪")
	eq(hero.channel_count(), 0, "英雄不进入引导")
	near(hero.global_position.x, hero_pos.x, 0.001, "英雄原地不动")
	var hits: Array = []
	# 只数 40 的一波冰雨（别的来源也可能伤到靶子，量对不上）
	listen(World.unit_damaged, func(unit, amount: float, _source) -> void:
		if unit == target and absf(amount - 40.0) < 0.01:
			hits.append(GameClock.now))
	hero.issue_move(hero.global_position + Vector2(-400, 0))
	eq(int(hero.state), int(UnitScript.State.MOVE), "放完立刻接受移动命令")
	await seconds(1.2)
	eq(hits.size(), 4, "英雄在走，四波照样落完")
	ok(hero.global_position.x < hero_pos.x - 100.0, "英雄确实走动了")
	eq(hero.delegated_count(), 0, "代放结束")
	# 水元素在第二波后死掉：后两波照样落（再开一个英雄从头来）
	var hero2 = await _hero("hu_archmage", Vector2(2000, 1200), [0, 1])
	var upgrades2 = _cards(hero2)
	ok(upgrades2.grant("blizzard_delegate"), "第二个英雄也拿到代放")
	ok(hero2.cast_skill(1), "召出水元素")
	await frames(2)
	var summon2 = hero2.summons[0]
	var center2: Vector2 = summon2.global_position + Vector2(200, 0)
	var target2 = await _peasant(center2)
	var hits2: Array = []
	listen(World.unit_damaged, func(unit, amount: float, _source) -> void:
		if unit == target2 and absf(amount - 40.0) < 0.01:
			hits2.append(GameClock.now))
	ok(hero2.cast_skill(0, center2), "代放")
	eq(hero2.delegated_count(), 1, "正在代放中")
	await seconds(0.3)
	eq(hits2.size(), 2, "前两波落在水元素死前")
	summon2.take_damage(999999.0, hero2, "chaos", true)
	ok(summon2.dead, "水元素死了")
	await seconds(1.0)
	eq(hits2.size(), 4, "水元素死后，后两波照样落完")


# ---------------------------------------------------------------------------
# 其余的卡
# ---------------------------------------------------------------------------

## 暴雪连发：冷却 3 秒（6 × 0.5）、耗蓝 150（75 × 2.0）
func test_rapid() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), [0])
	var upgrades = _cards(hero)
	ok(upgrades.grant("blizzard_rapid"), "拿到'暴雪连发'")
	eq(hero.skill_runtime(0).mana_cost(), 150, "耗蓝 150（75 × 2.0）")
	near(hero.skill_runtime(0).cooldown_total(), 3.0, 0.001, "冷却 3 秒（6 × 0.5）")
	hero.mana = hero.max_mana()
	ok(hero.cast_skill(0, hero.global_position + Vector2(200, 0)), "放一次")
	near(hero.skill_runtime(0).cooldown_left, 3.0, 0.05, "放完冷却按 3 秒走")


## 聚霜：一波 80（40 × 2.0）、半径 77（110 × 0.7）
func test_focus() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), [0])
	var upgrades = _cards(hero)
	ok(upgrades.grant("blizzard_focus"), "拿到'聚霜'")
	near(hero.skill_mod("blizzard", "damage_mult"), 2.0, 0.0001, "伤害倍率 2.0")
	near(hero.skill_mod("blizzard", "radius_mult"), 0.7, 0.0001, "范围倍率 0.7")
	var blizzard: SkillData = hero.skill_data(0)
	near(hero.skill_radius(blizzard), 77.0, 0.001, "半径 110 × 0.7 = 77")
	var center: Vector2 = hero.global_position + Vector2(300, 0)
	var at_center = await _peasant(center)
	var inside = await _peasant(center + Vector2(0, 60))
	var outside = await _peasant(center + Vector2(0, 85))
	var hp_center: float = at_center.hp
	var hp_inside: float = inside.hp
	var hp_outside: float = outside.hp
	SkillEffects.blizzard_wave(hero, blizzard, 1, center)
	near(hp_center - at_center.hp, 80.0, 0.01, "中心一波 80（40 × 2.0）")
	near(hp_inside - inside.hp, 80.0, 0.01, "离中心 60 的敌人也被打到")
	near(outside.hp, hp_outside, 0.01, "离中心 85 的敌人没被打到（在 77 的圈外）")


## 源泉、悠长、节省、急流：召唤物血量攻击 ×1.2、活 80 秒、耗蓝 100、冷却 20 秒
func test_water_bonuses() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), [1])
	var upgrades = _cards(hero)
	ok(upgrades.grant("water_source"), "拿到'源泉'")
	ok(upgrades.grant("water_long"), "拿到'悠长'")
	ok(upgrades.grant("water_save"), "拿到'节省'")
	ok(upgrades.grant("water_swift"), "拿到'急流'")
	eq(hero.skill_runtime(1).mana_cost(), 100, "耗蓝 100（125 × 0.8）")
	near(hero.skill_runtime(1).cooldown_total(), 20.0, 0.05, "冷却 20 秒（30 × 0.667）")
	hero.mana = hero.max_mana()
	ok(hero.cast_skill(1), "召出水元素")
	await frames(2)
	eq(hero.summons.size(), 1, "1 个水元素")
	var summon = hero.summons[0]
	var summon_stats := DataRegistry.get_unit("hu_water_elemental")
	near(summon.max_hp(), float(summon_stats.hp) * 1.2, 0.01, "血量 400 × 1.2 = 480")
	near(summon.modifiers.get_value("attack_damage"), (summon_stats.damage_min + summon_stats.damage_max) * 0.5 * 1.2,
		0.001, "攻击 17.5 × 1.2")
	near(summon.timed_life_until - GameClock.now, 80.04, 0.2, "活 80 秒（60 × 1.334）")


## 坚冰：水元素的护甲类型是 heavy；共用的底表没被改；没有卡的英雄召出来还是 medium。
## 克制表里普通攻击对重甲是 100%、对中甲是 150%——比规格里写的"只有 75%"更狠，是 2/3
func test_hard_armor() -> void:
	var hero = await _hero("hu_archmage", Vector2(600, 600), [1])
	var upgrades = _cards(hero)
	ok(upgrades.grant("water_hard"), "拿到'坚冰'")
	hero.mana = hero.max_mana()
	ok(hero.cast_skill(1), "召出水元素")
	await frames(2)
	var summon = hero.summons[0]
	eq(String(summon.stats.armor_type), "heavy", "水元素的护甲类型是 heavy")
	eq(String(DataRegistry.get_unit("hu_water_elemental").armor_type), "medium", "共用的数据没被改")
	near(DamageTable.multiplier("normal", "heavy"), 1.0, 0.0001, "克制表：普通攻击对重甲 100%")
	near(DamageTable.multiplier("normal", "medium"), 1.5, 0.0001, "克制表：普通攻击对中甲 150%")
	var plain = await _hero("hu_archmage", Vector2(1200, 600), [1])
	plain.mana = plain.max_mana()
	ok(plain.cast_skill(1), "对照：没有卡也召一个")
	await frames(2)
	var plain_summon = plain.summons[0]
	eq(String(plain_summon.stats.armor_type), "medium", "没有卡的水元素还是 medium")
	# 同样的普通攻击 30 打上来（护甲都是 0，没有护甲减免）：中甲掉 45，重甲掉 30
	var heavy_hp: float = summon.hp
	var plain_hp: float = plain_summon.hp
	summon.take_damage(30.0, null, "normal")
	plain_summon.take_damage(30.0, null, "normal")
	near(heavy_hp - summon.hp, 30.0, 0.01, "重甲：30 的普通攻击掉 30（倍率 100%）")
	near(plain_hp - plain_summon.hp, 45.0, 0.01, "中甲：30 的普通攻击掉 45（倍率 150%，是重甲的 1.5 倍）")


## 战潮：每次只召唤 1 个（2 级数据里是 2 个，被卡盖住），冷却 8 秒（30 × 0.267）
func test_tide() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), [1])
	var upgrades = _cards(hero)
	ok(upgrades.grant("water_tide"), "拿到'战潮'")
	hero.level = 3
	hero.skill_points += 1
	ok(hero.learn_skill(1), "升到 2 级")
	eq(int(hero.skill_runtime(1).params()["count"]), 2, "2 级数据里是 2 个")
	eq(hero.skill_value("water_elemental", "count_set"), 1, "卡上的数量是 1")
	near(hero.skill_runtime(1).cooldown_total(), 8.0, 0.05, "冷却 8 秒（30 × 0.267）")
	hero.mana = hero.max_mana()
	ok(hero.cast_skill(1), "召唤")
	await frames(2)
	eq(hero.summons.size(), 1, "每次只召唤 1 个")


## 授能：水元素 200 内的友军步兵移速 ×1.15，英雄自己不变，400 外的不变；走出范围 0.8 秒后恢复
func test_empower() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), [1])
	var upgrades = _cards(hero)
	ok(upgrades.grant("water_empower"), "拿到'授能'")
	eq(hero.skill_flags("water_elemental"), ["summon_haste_aura"], "开关登记了")
	hero.mana = hero.max_mana()
	ok(hero.cast_skill(1), "召出水元素")
	await frames(2)
	eq(hero.summons.size(), 1, "1 个水元素")
	var summon = hero.summons[0]
	var near_footman = await _footman(summon.global_position + Vector2(150, 0))
	var far_footman = await _footman(summon.global_position + Vector2(400, 0))
	var speed_near: float = near_footman.modifiers.get_value("move_speed")
	var speed_far: float = far_footman.modifiers.get_value("move_speed")
	var speed_hero: float = hero.modifiers.get_value("move_speed")
	await seconds(0.8)   # 0.5 秒一次的刷新至少走了一轮
	near(near_footman.modifiers.get_value("move_speed"), speed_near * 1.15, 0.001,
		"水元素 150 内的步兵移速 ×1.15")
	near(far_footman.modifiers.get_value("move_speed"), speed_far, 0.001, "400 外的步兵不变")
	near(hero.modifiers.get_value("move_speed"), speed_hero, 0.001, "英雄自己不变")
	# 水元素走开：走出范围后 0.8 秒加成到期
	summon.teleport_to(summon.global_position + Vector2(900, 0))
	await seconds(1.5)
	near(near_footman.modifiers.get_value("move_speed"), speed_near, 0.001, "走出范围 0.8 秒后恢复")


## 和装备叠：冰霜法杖（×1.15）+ 扩大范围（×1.18）= 半径 110 × 1.15 × 1.18
func test_stack_with_item() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), [0])
	var upgrades = _cards(hero)
	ok(hero.items.add("frost_staff"), "带冰霜法杖")
	ok(upgrades.grant("blizzard_widen"), "再拿'扩大范围'")
	near(hero.skill_mod("blizzard", "radius_mult"), 1.15 * 1.18, 0.0001, "装备和卡两个来源相乘")
	near(hero.skill_radius(hero.skill_data(0)), 110.0 * 1.15 * 1.18, 0.001, "半径 110 × 1.15 × 1.18")


## 改了数据行为跟着变：加深冰雨的倍率改成 1.5，重新登记后一波 60（写法照 test_tuning_live）
func test_tuning_follows() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), [0])
	var upgrades = _cards(hero)
	ok(upgrades.grant("blizzard_deepen"), "拿到'加深冰雨'")
	var target = await _peasant(hero.global_position + Vector2(300, 0))
	var hp0: float = target.hp
	SkillEffects.blizzard_wave(hero, hero.skill_data(0), 1, target.global_position)
	near(hp0 - target.hp, 48.0, 0.01, "改之前一波 48（40 × 1.2）")
	var result: Dictionary = _tuning.set_value("skill_upgrades.cards.blizzard_deepen.mods.blizzard.damage_mult",
		1.5, false)
	ok(bool(result.get("ok", false)), "把加深冰雨的伤害倍率改成 1.5：%s" % str(result.get("error", "")))
	upgrades.refresh_from_data()
	near(hero.skill_mod("blizzard", "damage_mult"), 1.5, 0.0001, "重新登记后英雄用 1.5")
	hp0 = target.hp
	SkillEffects.blizzard_wave(hero, hero.skill_data(0), 1, target.global_position)
	near(hp0 - target.hp, 60.0, 0.01, "一波 60（40 × 1.5）")
