extends "res://tests/support/test_case.gd"
## PR5 验收（英雄本体）：数据读入、生成的是英雄、经验与升级、 nearby 击杀给经验、
## 学技能的规则、施放的规则、被动技能不能主动放、死亡与复活。

const HeroScript := preload("res://scripts/units/hero.gd")

const MAP := Rect2(0, 0, 1600, 1600)

var ally: PlayerState
var enemy: PlayerState
var level_ups: Array = []      # 每次 [英雄, 新等级]


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 29
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	level_ups = []
	listen(EventBus.hero_leveled_up, func(hero, new_level: int) -> void:
		level_ups.append([hero, new_level]))


func test_hero_data_loads() -> void:
	eq(DataRegistry.load_errors.size(), 0, "数据文件都存在且能解析")
	eq(DataRegistry.heroes.size(), 2, "两个英雄")
	eq(DataRegistry.skills.size(), 8, "八个技能")
	for key in ["heal", "slow", "bloodlust"]:
		ok(DataRegistry.autocast.has(key), "自动施法里有 %s" % key)
	ok(DataRegistry.units.has("hu_water_elemental"), "召唤物注册成了单位数据")
	eq(DataRegistry.units["hu_water_elemental"].kind, "summon", "召唤物的 kind 是 summon")
	eq(int(DataRegistry.hero_rules.get("hp_per_str", 0)), 25, "英雄规则读到了")


func test_spawned_hero_is_hero_script() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(800, 800))
	await frames(2)
	ok(hero is HeroScript, "生成的是英雄脚本")
	eq(hero.level, 1, "1 级")
	near(hero.xp, 0.0, 0.001, "经验 0")
	eq(hero.skill_points, 1, "开局 1 个技能点")
	eq(hero.skill_count(), 4, "四个技能")
	eq(hero.skill_data(0).key, "blizzard", "第一个技能是暴风雪")
	near(hero.max_hp(), 450.0, 0.001, "大法师血量 = 50 + 16 x 25")
	near(hero.max_mana(), 405.0, 0.001, "大法师法力 = 27 x 15")
	near(hero.get_armor(), 3.0, 0.001, "大法师 1 级 3 护甲")
	near(hero.modifiers.get_value("attack_damage"), 24.0, 0.001, "大法师平均攻击 24")
	eq(ally.food_used, 5, "英雄占 5 人口")
	var king = World.spawn_unit("hu_mountain_king", ally, Vector2(900, 800))
	await frames(1)
	near(king.max_hp(), 700.0, 0.001, "山丘之王血量 = 75 + 25 x 25")
	near(king.max_mana(), 270.0, 0.001, "山丘之王法力 = 18 x 15")
	eq(king.skill_data(0).key, "storm_bolt", "山丘之王第一个技能是风暴之锤")


func test_xp_levels_up() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(800, 800))
	await frames(2)
	hero.gain_xp(199.0)
	eq(hero.level, 1, "199 经验还不够升 2 级")
	near(hero.xp, 199.0, 0.001, "经验累加")
	hero.gain_xp(1.0)
	eq(hero.level, 2, "200 经验升到 2 级")
	eq(hero.skill_points, 2, "升级得到 1 个技能点")
	near(hero.strength, 18.2, 0.001, "力量涨了")
	near(hero.intelligence, 30.1, 0.001, "智力涨了")
	near(hero.max_hp(), 505.0, 0.001, "血量上限 +55（2.2 点力量 x 25）")
	near(hero.hp, 505.0, 0.001, "升级长出来的血是满的")
	near(hero.max_mana(), 451.5, 0.001, "法力上限 +46.5（3.1 点智力 x 15）")
	near(hero.get_armor(), 3.51, 0.001, "护甲 +0.51（1.7 点敏捷 x 0.3）")
	near(hero.modifiers.get_value("attack_damage"), 27.1, 0.001, "主属性智力涨 3.1，攻击 +3.1")
	eq(level_ups.size(), 1, "发了一次升级信号")
	ok(level_ups[0][0] == hero and level_ups[0][1] == 2, "信号带英雄和新等级")


func test_level_caps_at_20() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(800, 800))
	await frames(2)
	hero.gain_xp(2000.0)
	eq(hero.level, 6, "2000 经验到 6 级")
	eq(hero.skill_points, 6, "6 个技能点")
	near(hero.xp_to_next_level(), 900.0, 0.001, "离 7 级还差 900")
	hero.gain_xp(99999.0)
	eq(hero.level, 20, "最多 20 级")
	eq(hero.skill_points, 20, "20 个技能点")
	near(hero.xp_to_next_level(), 0.0, 0.001, "满级后没有下一级")
	eq(level_ups.size(), 19, "从 1 级到 20 级一共升了 19 次")


func test_xp_from_nearby_kills() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(800, 800))
	var footman = World.spawn_unit("hu_footman", ally, Vector2(900, 800))
	await frames(2)
	# 友军杀敌：英雄在 420 像素内，拿到经验。农民 1 级 = 30 经验
	var victim = World.spawn_unit("hu_peasant", enemy, Vector2(850, 820))
	await frames(1)
	victim.take_damage(9999.0, footman, "normal")
	near(hero.xp, 30.0, 0.001, "友军在英雄旁边杀人，英雄拿到 30 经验")
	# 友军在远处杀敌：英雄拿不到
	var far_victim = World.spawn_unit("hu_peasant", enemy, Vector2(1500, 1500))
	await frames(1)
	far_victim.take_damage(9999.0, footman, "normal")
	near(hero.xp, 30.0, 0.001, "死得太远，没有经验")
	# 敌人在英雄旁边杀友军：不算
	var lost = World.spawn_unit("hu_footman", ally, Vector2(820, 850))
	var enemy_grunt = World.spawn_unit("or_grunt", enemy, Vector2(860, 860))
	await frames(1)
	lost.take_damage(9999.0, enemy_grunt, "normal")
	near(hero.xp, 30.0, 0.001, "敌人杀的人不算")
	# 友军杀的是召唤物：不给经验
	var summon = World.spawn_unit("hu_water_elemental", enemy, Vector2(840, 800))
	await frames(1)
	summon.take_damage(9999.0, footman, "normal")
	near(hero.xp, 30.0, 0.001, "召唤物不给经验")
	# 兵种等级决定经验：兽人步兵 3 级 = 80
	var grunt = World.spawn_unit("or_grunt", enemy, Vector2(840, 760))
	await frames(1)
	grunt.take_damage(9999.0, footman, "normal")
	near(hero.xp, 110.0, 0.001, "兽人步兵值 80 经验")
	eq(hero.level, 1, "110 经验还没升级")


func test_xp_from_tower_and_hero_kills() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(800, 800))
	# 友方的防御塔在英雄旁边，它打死的人也算英雄的经验
	var tower = World.spawn_building("hu_guard_tower", ally, Rect2i(27, 24, 2, 2), 1.0)
	var victim = World.spawn_unit("hu_peasant", enemy, Vector2(900, 800))
	await frames(2)
	ok(await wait_until(func() -> bool: return not is_instance_valid(victim) or victim.dead, 30 * 60), "塔把农民打死了")
	near(hero.xp, 30.0, 0.001, "防御塔在英雄旁边杀人，英雄拿到经验")
	# 杀死敌方英雄：100 + 40 x 等级
	var enemy_hero = World.spawn_unit("hu_mountain_king", enemy, Vector2(880, 760))
	var footman = World.spawn_unit("hu_footman", ally, Vector2(900, 760))
	await frames(1)
	enemy_hero.take_damage(99999.0, footman, "normal")
	near(hero.xp, 170.0, 0.001, "杀死 1 级敌方英雄值 140 经验")


func test_learn_rules() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(800, 800))
	await frames(2)
	ok(hero.can_learn(0), "有技能点，暴风雪 1 级 1 级就能学")
	eq(hero.cannot_learn_reason(0), "", "没有不能学的理由")
	ok(hero.learn_skill(0), "学了暴风雪")
	eq(hero.skill_level(0), 1, "暴风雪 1 级")
	eq(hero.skill_points, 0, "技能点用掉")
	ok(not hero.can_learn(1), "没有技能点了")
	ok(hero.cannot_learn_reason(1).contains("技能点"), "理由是没有技能点")
	hero.gain_xp(200.0)                      # 升到 2 级，又有 1 个技能点
	ok(not hero.can_learn(0), "暴风雪 2 级要 3 级才能学")
	ok(hero.cannot_learn_reason(0).contains("3 级"), "理由写了等级")
	ok(hero.can_learn(3) == false, "大招要 6 级")
	hero.gain_xp(1800.0)                     # 6 级
	ok(hero.can_learn(3), "6 级可以学大招")
	ok(not hero.can_learn(99), "没有这个技能")
	ok(not hero.learn_skill(99), "学不了")
	ok(hero.can_learn(-1) == false, "负数下标也不行")


func test_cast_rules() -> void:
	var hero = World.spawn_unit("hu_mountain_king", ally, Vector2(800, 800))
	var grunt = World.spawn_unit("or_grunt", enemy, Vector2(1100, 800))
	await frames(2)
	ok(not hero.cast_skill(0, Vector2.ZERO, grunt), "没学过，放不了")
	ok(hero.cannot_cast_reason(0).contains("还没学"), "理由是还没学")
	hero.learn_skill(0)
	hero.mana = 10.0
	ok(not hero.cast_skill(0, Vector2.ZERO, grunt), "法力不够，放不了")
	ok(hero.cannot_cast_reason(0).contains("法力"), "理由是法力不够")
	hero.mana = hero.max_mana()
	var ally_unit = World.spawn_unit("hu_footman", ally, Vector2(1000, 800))
	await frames(1)
	ok(not hero.cast_skill(0, Vector2.ZERO, ally_unit), "风暴之锤不能砸自己人")
	var far_enemy = World.spawn_unit("or_grunt", enemy, Vector2(1500, 800))
	await frames(1)
	ok(not hero.cast_skill(0, Vector2.ZERO, far_enemy), "超出 500 像素射程")
	ok(not hero.cast_skill(0, Vector2.ZERO, enemy_hall()), "不能砸建筑")
	var mana_before: float = hero.mana
	ok(hero.cast_skill(0, Vector2.ZERO, grunt), "条件都满足，放出去了")
	near(hero.mana, mana_before - 75.0, 0.001, "扣了 75 法力")
	ok(hero.cooldown_left(0) > 7.0, "冷却开始了")
	ok(not hero.cast_skill(0, Vector2.ZERO, grunt), "冷却中不能再放")
	ok(hero.cannot_cast_reason(0).contains("冷却"), "理由是冷却中")
	await seconds(8.5)
	ok(hero.cooldown_left(0) <= 0.0, "8 秒后冷却结束，实际还剩 %.2f" % hero.cooldown_left(0))


func enemy_hall():
	return World.spawn_building("or_great_hall", enemy, Rect2i(40, 40, 4, 4), 1.0)


func test_passive_skill_cannot_be_cast() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(800, 800))
	await frames(2)
	hero.gain_xp(500.0)
	hero.learn_skill(2)                      # 辉煌光环，被动
	eq(hero.skill_level(2), 1, "辉煌光环学了")
	ok(not hero.cast_skill(2), "被动技能不能主动放")
	eq(hero.cannot_cast_reason(2), "被动技能", "理由写明是被动")


func test_hero_dies_and_respawns_at_altar() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(800, 800))
	var altar = World.spawn_building("hu_altar_of_kings", ally, Rect2i(40, 30, 3, 3), 1.0)
	await frames(2)
	eq(ally.food_used, 5, "活着时占 5 人口")
	hero.take_damage(99999.0, null, "spell", true)
	await frames(2)
	ok(hero.dead, "死了")
	ok(is_instance_valid(hero), "英雄的节点没有被释放")
	ok(not hero.visible, "尸体藏起来了")
	ok(not World.units.has(hero), "从世界的单位列表里注销")
	eq(ally.food_used, 0, "人口退还")
	near(hero.respawn_time_left(), 17.0, 0.2, "1 级英雄等 15 + 2 秒")
	await seconds(5.0)
	ok(hero.dead, "时间没到，还没复活")
	await wait_until(func() -> bool: return not hero.dead, 20 * 60)
	ok(not hero.dead, "时间到了，复活")
	ok(hero.visible, "又能看见了")
	ok(World.units.has(hero), "重新登记")
	eq(ally.food_used, 5, "人口重新占上")
	near(hero.hp, hero.max_hp(), 0.001, "复活时血是满的")
	near(hero.mana, hero.max_mana() * 0.5, 0.01, "复活时法力是一半")
	eq(hero.state, hero.State.IDLE, "复活后待命")
	var altar_rect: Rect2 = altar.rect()
	ok(altar_rect.grow(80.0).has_point(hero.global_position), "复活在祭坛旁边，位置 %s" % hero.global_position)
	# 等级越高等得越久
	hero.gain_xp(2000.0)
	hero.take_damage(99999.0, null, "spell", true)
	near(hero.respawn_time_left(), 27.0, 0.2, "6 级英雄等 15 + 2 x 6 秒")


func test_respawn_falls_back_to_hall_then_spawn_point() -> void:
	var hero = World.spawn_unit("hu_mountain_king", ally, Vector2(800, 800))
	var hall = World.spawn_building("hu_town_hall", ally, Rect2i(40, 40, 4, 4), 1.0)
	await frames(2)
	hero.take_damage(99999.0, null, "spell", true)
	hero._respawn()
	ok(hall.rect().grow(80.0).has_point(hero.global_position), "没有祭坛就在主基地旁边复活")
	# 主基地也没了：回到出生点
	hall.take_damage(999999.0, null, "siege")
	await frames(2)
	hero.take_damage(99999.0, null, "spell", true)
	hero._respawn()
	ok(hero.global_position.distance_to(Vector2(800, 800)) < 80.0, "什么都没有就回到出生点")


func test_dead_hero_gains_no_xp() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(800, 800))
	var footman = World.spawn_unit("hu_footman", ally, Vector2(900, 800))
	await frames(2)
	hero.take_damage(99999.0, null, "spell", true)
	hero.gain_xp(500.0)
	near(hero.xp, 0.0, 0.001, "死了不给经验")
	var victim = World.spawn_unit("hu_peasant", enemy, Vector2(850, 820))
	await frames(1)
	victim.take_damage(9999.0, footman, "normal")
	near(hero.xp, 0.0, 0.001, "死了的时候队友杀人也不给")
