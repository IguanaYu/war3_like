extends "res://tests/support/test_case.gd"
## PR3 验收（伤害结算）：克制表和护甲公式确实接到了实际伤害上、单位死亡与人口退还、
## 治疗上限、眩晕和减速、建筑受伤与摧毁、鼠标点选敌人。

const MAP := Rect2(0, 0, 1600, 1600)

var ally: PlayerState
var enemy: PlayerState
var hits: Array = []         # 每次受伤记录 [受击者, 实际伤害, 来源]


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 17
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	hits = []
	listen(World.unit_damaged, func(unit, amount: float, source) -> void:
		hits.append([unit, amount, source]))
	listen(World.building_damaged, func(building, amount: float, source) -> void:
		hits.append([building, amount, source]))


func test_damage_uses_armor_table() -> void:
	var grunt = World.spawn_unit("or_grunt", enemy, Vector2(900, 800))          # 重甲，1 点护甲
	var footman = World.spawn_unit("hu_footman", ally, Vector2(500, 800))       # 重甲，2 点护甲
	var priest = World.spawn_unit("hu_priest", ally, Vector2(500, 900))         # 无甲
	var archmage = World.spawn_unit("hu_archmage", ally, Vector2(500, 1000))    # 英雄甲，3 点护甲
	await frames(2)
	grunt.take_damage(100.0, footman, "normal")
	near(hits[0][1], 94.34, 0.05, "普通攻击打 1 点护甲的重甲：100 x 100% x (1 - 5.66%)")
	grunt.take_damage(100.0, footman, "pierce")
	near(hits[1][1], 94.34, 0.05, "穿刺打重甲是 100%")
	grunt.take_damage(100.0, footman, "magic")
	near(hits[2][1], 188.68, 0.05, "魔法打重甲是 200%")
	priest.take_damage(100.0, grunt, "pierce")
	near(hits[3][1], 150.0, 0.01, "穿刺打无甲是 150%")
	priest.take_damage(100.0, grunt, "normal")
	near(hits[4][1], 100.0, 0.01, "普通攻击打无甲是 100%")
	archmage.take_damage(100.0, grunt, "pierce")
	near(hits[5][1], 50.0 * (1.0 - 0.1525), 0.05, "穿刺打英雄甲减半，再算 3 点护甲")
	archmage.take_damage(100.0, grunt, "spell")
	near(hits[6][1], 70.0 * (1.0 - 0.1525), 0.05, "法术打英雄甲是 70%")
	eq(hits.size(), 7, "一共 7 次受伤")
	ok(hits[0][2] == footman, "记录了伤害来源")
	near(grunt.hp, 700.0 - hits[0][1] - hits[1][1] - hits[2][1], 0.001, "血量相应减少")


func test_upgrade_raise_damage() -> void:
	var footman = World.spawn_unit("hu_footman", ally, Vector2(500, 800))
	var grunt = World.spawn_unit("or_grunt", enemy, Vector2(540, 800))
	await frames(2)
	near(footman.modifiers.get_value("attack_damage"), 12.5, 0.001, "升级前平均伤害 12.5")
	ally.upgrades["attack"] = 2
	ally.upgrades["armor"] = 1
	footman.apply_upgrades()
	near(footman.modifiers.get_value("attack_damage"), 15.5, 0.001, "攻击升到 2 级后平均伤害 +3")
	near(footman.get_armor(), 4.0, 0.001, "护甲升级 1 级后 +2")
	footman.issue_attack(grunt)
	await wait_until(func() -> bool: return hits.size() >= 3, 120)
	ok(hits.size() >= 3, "近战攻击每 1.35 秒结算一次")
	for h in hits:
		# 升级后每击 13 + 1 ~ 14 + 3，再乘护甲减免 94.34%
		ok(h[1] >= 14.0 * 0.94 and h[1] <= 17.0 * 0.95, "每击伤害落在升级后的范围内，实际 %.2f" % h[1])


func test_unit_dies_once() -> void:
	var grunt = World.spawn_unit("or_grunt", enemy, Vector2(900, 800))
	var footman = World.spawn_unit("hu_footman", ally, Vector2(500, 800))
	await frames(2)
	var deaths: Array = []
	listen(World.unit_died, func(unit, killer) -> void: deaths.append([unit, killer]))
	eq(enemy.food_used, 3, "活着时占 3 人口")
	grunt.take_damage(10000.0, footman, "normal")
	ok(grunt.dead, "受到致命伤害后死亡")
	eq(deaths.size(), 1, "发了死亡信号")
	ok(deaths[0][0] == grunt and deaths[0][1] == footman, "死亡信号带单位和击杀者")
	eq(grunt.state, grunt.State.DEAD, "状态是死亡")
	ok(not World.units.has(grunt), "从世界注销")
	eq(enemy.food_used, 0, "死亡后人口退还")
	hits.clear()
	grunt.take_damage(100.0, footman, "normal")
	eq(deaths.size(), 1, "不会死两次")
	eq(hits.size(), 0, "尸体不再受伤")
	await seconds(1.5)
	ok(not is_instance_valid(grunt), "尸体留一小会儿后消失")


func test_heal_is_capped() -> void:
	var grunt = World.spawn_unit("or_grunt", enemy, Vector2(900, 800))
	await frames(2)
	grunt.take_damage(300.0, null, "normal")
	near(grunt.hp, 700.0 - 300.0 * 0.9434, 0.05, "先打掉一些血")
	grunt.heal(100.0)
	ok(grunt.hp > 500.0, "治疗回血（417 -> 517）")
	grunt.heal(99999.0)
	near(grunt.hp, 700.0, 0.001, "治疗不会超过上限")


func test_stun_and_slow() -> void:
	var stunned = World.spawn_unit("hu_footman", ally, Vector2(300, 800))
	var slowed = World.spawn_unit("hu_footman", ally, Vector2(300, 1100))
	await frames(2)
	stunned.issue_move(Vector2(1300, 800))
	await seconds(1.0)
	var pos_before: Vector2 = stunned.global_position
	stunned.apply_stun(2.0)
	await seconds(1.5)
	ok(stunned.global_position.distance_to(pos_before) < 1.0, "眩晕期间不能动")
	ok(stunned.is_moving(), "眩晕不会取消命令")
	await seconds(2.0)
	ok(stunned.global_position.distance_to(pos_before) > 80.0, "眩晕结束后继续走")

	slowed.issue_move(Vector2(1300, 1100))
	await seconds(0.5)
	slowed.apply_slow(0.5, 3.0)
	var slow_before: Vector2 = slowed.global_position
	await seconds(1.0)
	var traveled: float = slowed.global_position.distance_to(slow_before)
	ok(traveled > 70.0 and traveled < 105.0, "减速一半后 1 秒走约 88 像素，实际 %.0f" % traveled)
	await seconds(3.0)
	var normal_before: Vector2 = slowed.global_position
	await seconds(1.0)
	ok(slowed.global_position.distance_to(normal_before) > 150.0, "减速到期后恢复速度")


func test_building_damage_and_destroy() -> void:
	var grunt = World.spawn_unit("or_grunt", enemy, Vector2(900, 800))
	var farm = World.spawn_building("hu_farm", ally, Rect2i(10, 10, 2, 2), 1.0)
	await frames(1)
	eq(ally.food_cap, 6, "农场提供 6 人口")
	ok(PathGrid.is_solid(Vector2i(10, 10)), "农场占着格子")
	farm.take_damage(100.0, grunt, "normal")
	near(hits[0][1], 100.0 * 0.7 * (1.0 - 0.2308), 0.05, "普通攻击打城甲是 70%，再算 5 点护甲")
	farm.take_damage(100.0, grunt, "siege")
	near(hits[1][1], 100.0 * 1.5 * (1.0 - 0.2308), 0.05, "攻城打城甲是 150%")
	farm.take_damage(100.0, grunt, "pierce")
	near(hits[2][1], 100.0 * 0.35 * (1.0 - 0.2308), 0.05, "穿刺打城甲只有 35%")
	eq(farm.hit_point(Vector2(500, 400)), Vector2(384, 384), "从右下方打，瞄准右下角")
	eq(farm.hit_point(Vector2(400, 200)), Vector2(384, 320), "从右上方打，瞄准右边")
	var gone: Array = []
	listen(World.building_died, func(building, killer) -> void: gone.append([building, killer]))
	farm.take_damage(100000.0, grunt, "normal")
	ok(farm.dead, "血扣完就摧毁")
	eq(gone.size(), 1, "发了摧毁信号")
	ok(gone[0][0] == farm and gone[0][1] == grunt, "摧毁信号带建筑和击杀者")
	ok(not World.buildings.has(farm), "从世界注销")
	eq(ally.food_cap, 0, "建筑没了，人口上限降回去")
	ok(not PathGrid.is_solid(Vector2i(10, 10)), "格子让出来了")
	await frames(2)
	ok(not is_instance_valid(farm), "建筑节点被释放")


func test_under_construction_building_can_be_destroyed() -> void:
	var grunt = World.spawn_unit("or_grunt", enemy, Vector2(900, 800))
	var site = World.spawn_building("hu_farm", ally, Rect2i(10, 10, 2, 2), 0.0)
	await frames(1)
	ok(site.hp < site.max_hp() * 0.2, "工地的血只有一成")
	eq(ally.food_cap, 0, "没建好不提供人口")
	site.take_damage(60.0, grunt, "normal")
	ok(not site.dead, "第一下没拆掉（城甲减伤很多）")
	site.take_damage(60.0, grunt, "normal")
	ok(site.dead, "工地很脆，两下就拆了")
	eq(ally.food_cap, 0, "拆掉时不该把人口扣成负数")


func test_worker_death_leaves_site() -> void:
	var grunt = World.spawn_unit("or_grunt", enemy, Vector2(900, 800))
	var site = World.spawn_building("hu_farm", ally, Rect2i(10, 10, 2, 2), 0.0)
	var w = World.spawn_worker("hu_peasant", ally, Vector2(450, 450))
	await frames(2)
	w.order_construct(site)
	ok(site.builders.has(w), "工人在工地名单里")
	w.take_damage(9999.0, grunt, "normal")
	ok(w.dead, "工人死了")
	ok(site.builders.is_empty(), "从工地名单移除，AI 会另派人")


func test_pick_hostile_at() -> void:
	var grunt = World.spawn_unit("or_grunt", enemy, Vector2(900, 800))
	var footman = World.spawn_unit("hu_footman", ally, Vector2(500, 800))
	var farm = World.spawn_building("hu_farm", enemy, Rect2i(20, 20, 2, 2), 1.0)
	await frames(2)
	ok(World.pick_hostile_at(grunt.global_position, 18.0, ally) == grunt, "点在敌人身上选中它")
	ok(World.pick_hostile_at(grunt.global_position + Vector2(25, 0), 18.0, ally) == grunt, "点在敌人身体边缘也算")
	ok(World.pick_hostile_at(footman.global_position, 18.0, ally) == null, "点在自己人身上不会选成攻击目标")
	ok(World.pick_hostile_at(Vector2(200, 1300), 18.0, ally) == null, "点空地没有目标")
	ok(World.pick_hostile_at(Vector2(672, 672), 18.0, ally) == farm, "点在敌方建筑里选中建筑")
	ok(World.nearest_hostile(footman.global_position, 500.0, ally) == grunt, "索敌先找单位")
	ok(World.nearest_hostile(footman.global_position, 100.0, ally) == null, "索敌范围外没有目标")


func test_nearest_hostile_ignores_allies() -> void:
	var a = World.spawn_unit("hu_footman", ally, Vector2(500, 800))
	World.spawn_unit("hu_footman", ally, Vector2(530, 800))
	var e = World.spawn_unit("or_grunt", enemy, Vector2(700, 800))
	await frames(2)
	ok(World.nearest_hostile_unit(a.global_position, 300.0, ally) == e, "只找敌人的单位")
	ok(World.nearest_hostile_unit(a.global_position, 300.0, enemy) == a, "换一方看，敌人是另一方")
	ok(World.is_hostile(ally, enemy) and not World.is_hostile(ally, ally), "敌对关系")
