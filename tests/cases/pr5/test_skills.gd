extends "res://tests/support/test_case.gd"
## PR5 验收（技能）：八个技能各自的效果、施法距离、法术伤害的算法、召唤物、被动技能。
## 为了不让英雄自己跑去平砍干扰测量，需要贴近目标的测试里英雄都先"驻守"（驻守只打射程内的）。

const HeroScript := preload("res://scripts/units/hero.gd")
const ArmyBrainScript := preload("res://scripts/ai/army_brain.gd")

const MAP := Rect2(0, 0, 2400, 1600)

var ally: PlayerState
var enemy: PlayerState
var hits: Array = []         # 每次受伤记录 [受击者, 实际伤害, 来源, 攻击类型]


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 31
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	hits = []
	listen(World.unit_damaged, func(unit, amount: float, source) -> void:
		hits.append([unit, amount, source]))


## 造一个英雄，给够经验和技能点，然后按顺序学几个技能
func _hero(key: String, pos: Vector2, xp: float, learn: Array):
	var hero = World.spawn_unit(key, ally, pos)
	await frames(2)
	if xp > 0.0:
		hero.gain_xp(xp)
	for index in learn:
		hero.learn_skill(index)
	hero.hold_position()
	return hero


## 在英雄右边 dx 处放一个敌方农民当靶子（农民不还手）
func _target(hero, dx: float, dy: float = 0.0, key: String = "hu_peasant"):
	return World.spawn_unit(key, enemy, hero.global_position + Vector2(dx, dy))


func test_blizzard() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), 0.0, [0])
	# 三个靶子在同一个点附近，一个友军在圈里，一个敌人在圈外
	var a = _target(hero, 400, -40)
	var b = _target(hero, 400, 40)
	# 圈里的友军用农民：农民不还手，不会干扰测量
	var friend = World.spawn_unit("hu_peasant", ally, hero.global_position + Vector2(400, 0))
	var outside = _target(hero, 620, 0)
	await frames(2)
	var center: Vector2 = hero.global_position + Vector2(400, 0)
	eq(hero.channel_count(), 0, "还没开始引导")
	ok(hero.cast_skill(0, center), "在 400 像素外放暴风雪")
	eq(hero.channel_count(), 1, "开始引导")
	near(hero.mana, hero.max_mana() - 75.0, 0.001, "扣 75 法力")
	var first_wave: float = a.hp
	ok(a.hp < first_wave + 0.001 and a.hp >= 240.0 - 40.0 + 0.001, "第一波立刻落下，每个靶子掉 40 血")
	ok(await wait_until(func() -> bool: return hero.channel_count() == 0, 240), "四波放完，引导结束")
	near(a.hp, 80.0, 0.01, "4 波 x 40 = 160，靶子从 240 掉到 80")
	near(b.hp, 80.0, 0.01, "圈里的另一个靶子一样")
	near(friend.hp, friend.max_hp(), 0.001, "圈里的友军没事")
	near(outside.hp, outside.max_hp(), 0.001, "圈外的敌人没事")
	ok(hero.cooldown_left(0) > 4.0, "冷却 6 秒")
	# 法术伤害只看护甲类型、不看护甲值：给靶子加 10 点护甲，掉血不变
	var tough = _target(hero, 400, 0, "or_grunt")
	tough.modifiers.add_modifier("test", "armor", 10.0)
	var grunt_hp: float = tough.hp
	var center2: Vector2 = tough.global_position
	hero.cooldown_left(0)
	hero.skills[0].cooldown_left = 0.0
	hero.mana = hero.max_mana()
	await frames(1)
	ok(hero.cast_skill(0, center2), "再放一次")
	await wait_until(func() -> bool: return hero.channel_count() == 0, 240)
	near(grunt_hp - tough.hp, 160.0, 0.01, "兽人步兵（重甲）也是 160：法术对重甲 100%，护甲值不参与")


func test_blizzard_respects_range_and_cooldown() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), 0.0, [0])
	ok(not hero.cast_skill(0, hero.global_position + Vector2(760, 0)), "超过 700 像素放不了")
	ok(hero.cast_skill(0, hero.global_position + Vector2(650, 0)), "700 像素内可以")
	ok(not hero.cast_skill(0, hero.global_position), "冷却中放不了")
	eq(hero.channel_count(), 1, "只有一次引导")


func test_water_elemental() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), 0.0, [1])
	var mana_before: float = hero.mana
	ok(hero.cast_skill(1), "召唤水元素不用选目标")
	eq(hero.summons.size(), 1, "召唤出 1 个")
	var summon = hero.summons[0]
	ok(is_instance_valid(summon) and not summon.dead, "水元素活着")
	eq(summon.stats.kind, "summon", "是召唤物")
	ok(summon.player == ally, "属于英雄这边")
	near(summon.max_hp(), 400.0, 0.001, "1 级技能的水元素 400 血")
	ok(summon.timed_life_until > GameClock.now + 55.0, "60 秒后消失")
	ok(summon.global_position.distance_to(hero.global_position) < 150.0, "出现在英雄身边")
	near(hero.mana, mana_before - 125.0, 0.001, "扣 125 法力")
	# 不算部队：军队大脑数兵时不数它
	var brain: ArmyBrainScript = ArmyBrainScript.new()
	brain.configure(ally, null, Vector2.ZERO)
	World.add_level_node(brain)
	eq(brain._army().size(), 0, "召唤物不算军队")
	# 召唤物会跟着英雄走
	hero.hold_position()
	hero.teleport_to(hero.global_position + Vector2(600, 0))
	await frames(2)
	ok(summon.global_position.distance_to(hero.global_position) > 200.0, "测试前提：英雄走远了")
	await wait_until(func() -> bool: return not is_instance_valid(summon) or summon.global_position.distance_to(hero.global_position) < 260.0, 10 * 60)
	ok(summon.global_position.distance_to(hero.global_position) < 260.0, "水元素跟了上来")
	# 到点消失
	await wait_until(func() -> bool: return not is_instance_valid(summon) or summon.dead, 70 * 60)
	ok(not is_instance_valid(summon) or summon.dead, "60 秒后消失")
	await seconds(1.0)
	eq(hero.summons.size(), 0, "从英雄的召唤物名单里去掉")


func test_water_elemental_scales_with_skill_level() -> void:
	# 普通技能 1 / 3 / 5 级才能学到 1 / 2 / 3 级，所以给到 5 级的经验
	var hero = await _hero("hu_archmage", Vector2(800, 800), 1400.0, [1, 1, 1])
	eq(hero.skill_level(1), 3, "水元素 3 级")
	hero.cast_skill(1)
	eq(hero.summons.size(), 3, "3 级召唤 3 个")
	near(hero.summons[0].max_hp(), 400.0 * 1.7, 0.01, "3 级的水元素血量 x1.7")
	near(hero.summons[0].modifiers.get_value("attack_damage"), 17.5 * 1.8, 0.01, "攻击 x1.8")


func test_brilliance_aura() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), 0.0, [2])
	var near_ally = World.spawn_unit("hu_priest", ally, hero.global_position + Vector2(300, 0))
	var far_ally = World.spawn_unit("hu_priest", ally, hero.global_position + Vector2(600, 0))
	var foe = World.spawn_unit("hu_priest", enemy, hero.global_position + Vector2(200, 0))
	await frames(2)
	for u in [near_ally, far_ally, foe, hero]:
		u.mana = 50.0
	await seconds(2.0)
	ok(near_ally.mana > 50.0 + 1.0, "光环内的友军回魔，2 秒回了 %.1f" % (near_ally.mana - 50.0))
	ok(hero.mana > 50.0 + 2.0, "英雄自己也享受光环（2 秒回了 %.1f，光靠自己回只有 1 点）" % (hero.mana - 50.0))
	near(far_ally.mana, 50.0 + far_ally.stats.mana_regen * 2.0, 0.3, "光环外的友军只靠自己的回魔")
	near(foe.mana, 50.0 + foe.stats.mana_regen * 2.0, 0.3, "敌人不享受光环")
	# 没学光环的英雄没有这个效果
	var king = await _hero("hu_mountain_king", Vector2(1400, 800), 0.0, [])
	var plain = World.spawn_unit("hu_priest", ally, king.global_position + Vector2(100, 0))
	await frames(1)
	plain.mana = 50.0
	await seconds(2.0)
	near(plain.mana, 50.0 + plain.stats.mana_regen * 2.0, 0.3, "山丘之王旁边的人只靠自己的回魔")


func test_storm_bolt() -> void:
	var hero = await _hero("hu_mountain_king", Vector2(800, 800), 0.0, [0])
	var grunt = World.spawn_unit("or_grunt", enemy, hero.global_position + Vector2(300, 0))
	await frames(2)
	grunt.issue_move(hero.global_position + Vector2(-500, 0))
	var hp_before: float = grunt.hp
	var mana_before: float = hero.mana
	ok(hero.cast_skill(0, Vector2.ZERO, grunt), "对敌人放风暴之锤")
	near(hp_before - grunt.hp, 100.0, 0.01, "1 级 100 点法术伤害（兽人步兵的 1 点护甲不参与）")
	near(hero.mana, mana_before - 75.0, 0.001, "扣 75 法力")
	ok(grunt._stun_until > GameClock.now + 1.5, "眩晕约 2 秒")
	var pos: Vector2 = grunt.global_position
	await seconds(1.0)
	ok(grunt.global_position.distance_to(pos) < 1.0, "眩晕期间不动")
	await seconds(1.5)
	ok(grunt.global_position.distance_to(pos) > 20.0, "眩晕结束后接着走")


func test_storm_bolt_is_weak_against_heroes() -> void:
	var hero = await _hero("hu_mountain_king", Vector2(800, 800), 0.0, [0])
	var enemy_hero = World.spawn_unit("hu_archmage", enemy, hero.global_position + Vector2(300, 0))
	await frames(2)
	var hp_before: float = enemy_hero.hp
	hero.cast_skill(0, Vector2.ZERO, enemy_hero)
	near(hp_before - enemy_hero.hp, 70.0, 0.01, "法术打英雄甲只有 70%，护甲值不参与")
	ok(enemy_hero.dead == false, "英雄没死")


func test_thunder_clap() -> void:
	var hero = await _hero("hu_mountain_king", Vector2(800, 800), 0.0, [1])
	var near_enemy = _target(hero, 150, 0)
	var far_enemy = _target(hero, 400, 0)
	await frames(2)
	var mana_before: float = hero.mana
	ok(hero.cast_skill(1), "雷霆一击不用选目标")
	near(near_enemy.hp, 240.0 - 60.0, 0.01, "圈里的敌人掉 60 血")
	near(far_enemy.hp, far_enemy.max_hp(), 0.001, "圈外的敌人没事")
	ok(near_enemy.is_slowed(), "圈里的敌人被减速")
	ok(not far_enemy.is_slowed(), "圈外的没有")
	near(hero.mana, mana_before - 80.0, 0.001, "扣 80 法力")
	# 被减速的走一半的路
	far_enemy.issue_move(far_enemy.global_position + Vector2(0, 200))
	near_enemy.issue_move(near_enemy.global_position + Vector2(0, 200))
	await seconds(1.0)
	var fast: float = far_enemy.global_position.y - 800.0 - 0.0
	var slow: float = near_enemy.global_position.y - 800.0
	ok(slow < fast * 0.65 and slow > fast * 0.3, "被减速的大约只走了正常人一半的路：%.0f 对 %.0f" % [slow, fast])


func test_bash() -> void:
	var hero = await _hero("hu_mountain_king", Vector2(800, 800), 0.0, [2])
	var target = _target(hero, 60, 0, "or_grunt")
	await frames(2)
	hero.issue_attack(target)
	var normal_hits := 0
	var bashes := 0
	var start_checks := hits.size()
	# 山丘之王 1.82 秒一锤，打 24 秒约 13 锤；25% 几率，平均 3 次重击
	await seconds(24.0)
	for i in range(start_checks, hits.size()):
		if hits[i][0] != target:
			continue
		if absf(float(hits[i][1]) - 25.0) < 0.001:
			bashes += 1
		else:
			normal_hits += 1
	ok(normal_hits >= 10, "普通攻击命中 %d 次" % normal_hits)
	ok(bashes >= 1 and bashes <= 8, "其中有 %d 次触发了重击（25%% 的几率）" % bashes)
	ok(not target.dead, "700 血的兽人步兵还没死")
	# 没学重击的山丘之王不会触发
	var learner = await _hero("hu_mountain_king", Vector2(1600, 800), 0.0, [])
	var dummy = _target(learner, 60, 0, "or_grunt")
	await frames(2)
	learner.hold_position()
	learner.issue_attack(dummy)
	start_checks = hits.size()
	await seconds(12.0)
	var learner_hits := 0
	for i in range(start_checks, hits.size()):
		if hits[i][0] != dummy:
			continue
		learner_hits += 1
		ok(absf(float(hits[i][1]) - 25.0) >= 0.001, "没学重击就没有额外的 25 点伤害，实际 %.3f" % float(hits[i][1]))
	ok(learner_hits >= 3, "测试期间这个山丘之王打中了几次：%d" % learner_hits)


func test_avatar() -> void:
	var hero = await _hero("hu_mountain_king", Vector2(800, 800), 2000.0, [3])
	eq(hero.level, 6, "大招要 6 级")
	var hp0: float = hero.max_hp()
	var armor0: float = hero.get_armor()
	var damage0: float = hero.modifiers.get_value("attack_damage")
	hero.take_damage(300.0, null, "spell", true)
	var wounded: float = hero.hp
	ok(hero.cast_skill(3), "放天神下凡")
	near(hero.max_hp(), hp0 + 500.0, 0.01, "血量上限 +500")
	near(hero.get_armor(), armor0 + 5.0, 0.01, "护甲 +5")
	near(hero.modifiers.get_value("attack_damage"), damage0 + 40.0, 0.01, "攻击 +40")
	near(hero.hp, wounded + 500.0, 0.01, "同时回 500 血")
	ok(hero.has_timed_modifier("avatar", "max_hp"), "是限时加成")
	await seconds(59.0)
	near(hero.max_hp(), hp0 + 500.0, 0.01, "59 秒时还在")
	await seconds(2.0)
	near(hero.max_hp(), hp0, 0.01, "60 秒后结束")
	near(hero.get_armor(), armor0, 0.01, "护甲回去")
	ok(hero.hp <= hero.max_hp(), "当前血量不超过上限")
	ok(not hero.has_timed_modifier("avatar", "max_hp"), "加成撤掉了")
	ok(hero.cooldown_left(3) > 100.0, "大招冷却 180 秒")


func test_mass_teleport() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), 2000.0, [3])
	var hall = World.spawn_building("hu_town_hall", ally, Rect2i(60, 10, 4, 4), 1.0)
	var buddy = World.spawn_unit("hu_footman", ally, hero.global_position + Vector2(120, 0))
	var distant = World.spawn_unit("hu_footman", ally, hero.global_position + Vector2(600, 0))
	var foe = _target(hero, 100, 100)
	await frames(2)
	ok(hero.cast_skill(3, Vector2.ZERO, hall), "把主基地当目标放群体传送")
	ok(hall.rect().grow(160.0).has_point(hero.global_position), "英雄到了主基地旁：%s" % hero.global_position)
	ok(hall.rect().grow(160.0).has_point(buddy.global_position), "250 像素内的友军一起过去")
	ok(not hall.rect().grow(300.0).has_point(distant.global_position), "250 像素外的友军不动")
	ok(not hall.rect().grow(300.0).has_point(foe.global_position), "敌人不动")
	eq(hero.state, hero.State.HOLD, "传送后还是驻守状态（测试里英雄先驻守了），不会往原来的目的地走")
	ok(not hero.cast_skill(3, Vector2.ZERO, foe), "不能传送到敌人那边")


func test_spell_damage_table() -> void:
	# 法术伤害吃"法术对护甲类型"的克制，不吃护甲值
	var hero = await _hero("hu_archmage", Vector2(800, 800), 0.0, [])
	var medium = _target(hero, 300, 0, "or_headhunter")
	var heavy = _target(hero, 300, 100, "or_grunt")
	var unarmored = _target(hero, 300, -100, "or_shaman")
	await frames(2)
	for u in [medium, heavy, unarmored]:
		u.modifiers.add_modifier("test", "armor", 20.0)
		var before: float = u.hp
		u.take_damage(100.0, hero, "spell", true)
		near(before - u.hp, 100.0, 0.01, "%s 受 100 法术伤害（加了 20 点护甲，不参与）" % u.stats.key)
		# 同一个单位挨 100 点普通攻击：克制倍率 x (1 - 护甲减免)，20 多点护甲减掉一半多
		before = u.hp
		u.take_damage(100.0, hero, "normal")
		var expected := DamageTable.compute(100.0, "normal", u.get_armor(), u.stats.armor_type)
		near(before - u.hp, expected, 0.01, "%s 受 100 普通攻击，护甲参与后是 %.1f" % [u.stats.key, expected])
		ok(before - u.hp < 75.0, "%s 挨普通攻击明显比挨法术疼得少" % u.stats.key)
