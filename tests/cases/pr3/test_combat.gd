extends "res://tests/support/test_case.gd"
## PR3 验收（战斗行为）：近战对打、远程弹道、自动索敌与回位、追击距离上限、攻击移动、
## 驻守、普通移动不理敌人、防御塔、小规模会战。

const MAP := Rect2(0, 0, 1600, 1600)
const ProjectileScript := preload("res://scripts/units/projectile.gd")

var ally: PlayerState
var enemy: PlayerState


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 19
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)


func _has_projectile_in_flight() -> bool:
	for child in World.unit_root.get_children():
		if child is ProjectileScript:
			return true
	return false


func test_melee_duel() -> void:
	var footman = World.spawn_unit("hu_footman", ally, Vector2(700, 800))
	var grunt = World.spawn_unit("or_grunt", enemy, Vector2(740, 800))
	await frames(2)
	footman.issue_attack(grunt)
	grunt.issue_attack(footman)
	eq(footman.state, footman.State.ATTACK, "下令后是攻击状态")
	var start := GameClock.now
	await wait_until(func() -> bool: return footman.dead or grunt.dead, 80 * 60)
	var elapsed := GameClock.now - start
	# 兽人步兵（200 金 / 700 血）打步兵（135 金 / 420 血）：
	# 兽人步兵每 1.6 秒打 18~21，步兵约 39 秒死；步兵每 1.35 秒打 12~13，兽人步兵要 80 秒才死
	ok(footman.dead, "更贵更硬的兽人步兵赢了")
	ok(not grunt.dead, "兽人步兵活着")
	ok(elapsed > 30.0 and elapsed < 55.0, "击杀用时接近 War3 的慢节奏（预计 39 秒），实际 %.1f 秒" % elapsed)
	ok(grunt.hp > 250.0, "赢家还剩不少血（实际 %.0f / 700）" % grunt.hp)
	eq(World.alive_units_of(ally).size(), 0, "输的一方从世界注销")
	await frames(3)
	ok(grunt.is_idle() or grunt.state == grunt.State.RETURN, "打完后不再处于攻击状态")


func test_ranged_unit_uses_projectile() -> void:
	var rifleman = World.spawn_unit("hu_rifleman", ally, Vector2(500, 800))
	# 靶子用敌方农民：它不会反击，也不会走动
	var target = World.spawn_unit("hu_peasant", enemy, Vector2(700, 800))
	await frames(2)
	var spawn_pos: Vector2 = rifleman.global_position
	rifleman.issue_attack(target)
	await frames(3)
	ok(_has_projectile_in_flight(), "远程攻击发射弹道")
	near(target.hp, target.max_hp(), 0.001, "弹道还在飞，目标暂时没掉血")
	ok(rifleman.global_position.distance_to(spawn_pos) < 1.0, "目标在射程内，远程单位站着不动")
	await wait_until(func() -> bool: return target.hp < target.max_hp(), 60)
	var first_hit: float = target.max_hp() - target.hp
	# 穿刺打中甲（农民 0 护甲）是 75%：18~24 的伤害变成 13.5~18
	ok(first_hit >= 18.0 * 0.75 and first_hit <= 24.0 * 0.75, "第一发伤害在 18~24 再乘克制倍率，实际 %.1f" % first_hit)
	var start := GameClock.now
	await wait_until(func() -> bool: return target.dead, 60 * 60)
	var elapsed := GameClock.now - start
	ok(target.dead, "远程单位最终打死目标")
	# 火枪手每 1.4 秒 21 点上下 x 75%，DPS 约 11，240 血的农民约 20 秒
	ok(elapsed > 12.0 and elapsed < 35.0, "击杀用时符合预期，实际 %.1f 秒" % elapsed)
	await frames(30)
	ok(not _has_projectile_in_flight(), "目标死后弹道消失")


func test_ranged_unit_walks_into_range() -> void:
	var rifleman = World.spawn_unit("hu_rifleman", ally, Vector2(300, 800))
	var target = World.spawn_unit("hu_peasant", enemy, Vector2(900, 800))
	await frames(2)
	rifleman.issue_attack(target)
	await wait_until(func() -> bool: return target.hp < target.max_hp(), 180)
	var dist: float = rifleman.global_position.distance_to(target.global_position)
	ok(dist <= 230.0 + 6.0, "走进 230 像素射程才开火，实际距离 %.0f" % dist)
	ok(dist > 170.0, "不会贴到敌人脸上，实际距离 %.0f" % dist)


func test_idle_unit_auto_acquires_and_returns() -> void:
	var footman = World.spawn_unit("hu_footman", ally, Vector2(600, 800))
	# 敌方农民不会反击，当靶子
	var victim = World.spawn_unit("hu_peasant", enemy, Vector2(750, 800))
	await frames(2)
	var guard: Vector2 = footman.global_position
	ok(footman.global_position.distance_to(victim.global_position) < 240.0, "测试前提：靶子在索敌范围内")
	await wait_until(func() -> bool: return footman.is_attacking(), 60)
	ok(footman.is_attacking(), "待命单位自动发现了索敌范围内的敌人")
	ok(footman.attack_target == victim, "目标是那个敌人")
	await wait_until(func() -> bool: return victim.dead, 40 * 60)
	ok(victim.dead, "把目标打死")
	await wait_until(func() -> bool: return footman.is_idle(), 12 * 60)
	ok(footman.global_position.distance_to(guard) < 24.0, "打完后回到站岗点，离 %.0f 像素" % footman.global_position.distance_to(guard))


func test_no_auto_acquire_beyond_range() -> void:
	var footman = World.spawn_unit("hu_footman", ally, Vector2(600, 800))
	var far_enemy = World.spawn_unit("hu_peasant", enemy, Vector2(900, 800))
	await frames(2)
	await seconds(2.0)
	ok(footman.is_idle(), "300 像素外的敌人不会触发攻击（索敌范围 240）")
	ok(footman.attack_target == null, "没有目标")
	ok(not far_enemy.dead, "远处的敌人没事")


func test_leash_brings_unit_back() -> void:
	var footman = World.spawn_unit("hu_footman", ally, Vector2(600, 800))
	var bait = World.spawn_unit("or_grunt", enemy, Vector2(600, 620))
	await frames(2)
	var guard: Vector2 = footman.global_position
	await wait_until(func() -> bool: return footman.is_attacking(), 60)
	ok(footman.is_attacking(), "先发现了 180 像素内的敌人")
	# 目标瞬间跑远（超出追击范围 320 像素）
	bait.global_position = Vector2(600, 100)
	await frames(3)
	ok(not footman.is_attacking(), "目标跑出追击范围后放弃")
	# 刚发现目标就放弃了，人还没离开站岗点，所以直接待命；已经追出去的才会先进入返回状态
	ok(footman.state == footman.State.RETURN or footman.is_idle(), "不再追击（返回或待命）")
	await wait_until(func() -> bool: return footman.is_idle(), 12 * 60)
	ok(footman.global_position.distance_to(guard) < 24.0, "回到站岗点，离 %.0f 像素" % footman.global_position.distance_to(guard))


func test_explicit_attack_has_no_leash() -> void:
	var footman = World.spawn_unit("hu_footman", ally, Vector2(600, 800))
	var victim = World.spawn_unit("hu_peasant", enemy, Vector2(1200, 800))
	await frames(2)
	footman.issue_attack(victim)
	await wait_until(func() -> bool: return victim.dead, 60 * 60)
	ok(victim.dead, "明确下令攻击时追多远都追（600 像素）")
	ok(footman.global_position.x > 1000.0, "单位跟着追了过去")
	await frames(3)
	ok(footman.is_idle(), "打完后原地待命，不回原位")


func test_attack_move_engages_then_continues() -> void:
	var footman = World.spawn_unit("hu_footman", ally, Vector2(300, 800))
	var victim = World.spawn_unit("hu_peasant", enemy, Vector2(700, 800))
	await frames(2)
	footman.issue_attack_move(Vector2(1300, 800))
	await wait_until(func() -> bool: return footman.is_attacking(), 15 * 60)
	ok(footman.is_attacking(), "攻击移动途中发现敌人，停下来打")
	ok(footman.global_position.x < 780.0, "在敌人跟前停下")
	await wait_until(func() -> bool: return victim.dead, 40 * 60)
	await wait_until(func() -> bool: return footman.is_idle(), 30 * 60)
	ok(footman.global_position.distance_to(Vector2(1300, 800)) < 30.0,
		"打完后继续走向原目的地，离 %.0f 像素" % footman.global_position.distance_to(Vector2(1300, 800)))


func test_hold_position_never_moves() -> void:
	var footman = World.spawn_unit("hu_footman", ally, Vector2(600, 800))
	await frames(2)
	var guard: Vector2 = footman.global_position
	footman.hold_position()
	var close = World.spawn_unit("hu_peasant", enemy, guard + Vector2(32, 0))
	var faraway = World.spawn_unit("hu_peasant", enemy, guard + Vector2(0, -200))
	await seconds(2.5)
	ok(footman.global_position.distance_to(guard) < 2.0, "驻守时原地不动")
	ok(close.hp < close.max_hp(), "驻守时打射程内的敌人")
	ok(faraway.hp == faraway.max_hp(), "驻守时不打射程外的敌人")
	eq(footman.state, footman.State.HOLD, "仍然是驻守状态")


func test_plain_move_ignores_enemies() -> void:
	var footman = World.spawn_unit("hu_footman", ally, Vector2(300, 800))
	var bystander = World.spawn_unit("hu_peasant", enemy, Vector2(800, 800))
	await frames(2)
	footman.issue_move(Vector2(1300, 800))
	await frames(10)
	eq(footman.state, footman.State.MOVE, "是普通移动")
	await wait_until(func() -> bool: return footman.is_idle(), 12 * 60)
	ok(footman.attack_target == null, "普通移动途中不主动攻击")
	ok(footman.global_position.distance_to(Vector2(1300, 800)) < 30.0, "径直走到目的地")
	ok(not bystander.dead, "路过的敌人没事")


func test_stop_cancels_attack() -> void:
	# 靶子放在索敌范围（240）之外：否则停下之后马上又会自动攻击它
	var footman = World.spawn_unit("hu_footman", ally, Vector2(600, 800))
	var victim = World.spawn_unit("hu_peasant", enemy, Vector2(1100, 800))
	await frames(2)
	footman.issue_attack(victim)
	await seconds(1.0)
	ok(footman.is_attacking(), "正在追击")
	var stop_pos: Vector2 = footman.global_position
	footman.stop()
	ok(footman.attack_target == null, "停止后目标清空")
	eq(footman.state, footman.State.IDLE, "停止后待命")
	await seconds(2.0)
	ok(footman.global_position.distance_to(stop_pos) < 2.0, "停止后不再移动")
	eq(victim.hp, victim.max_hp(), "停止后不再出手")


func test_tower_shoots_enemies_in_range() -> void:
	# 防御塔在 (320..384, 384..448)，中心 (352, 416)，射程 250
	var tower = World.spawn_building("hu_guard_tower", ally, Rect2i(10, 12, 2, 2), 1.0)
	var near_enemy = World.spawn_unit("or_grunt", enemy, Vector2(520, 416))
	var far_enemy = World.spawn_unit("or_grunt", enemy, Vector2(900, 416))
	await frames(2)
	ok(tower.is_constructed and tower.stats.is_tower, "测试前提：塔建好了")
	await seconds(4.0)
	ok(near_enemy.hp < near_enemy.max_hp(), "塔在打射程内的敌人")
	ok(far_enemy.hp == far_enemy.max_hp(), "射程外的敌人不挨打")
	await wait_until(func() -> bool: return near_enemy.dead, 90 * 60)
	ok(near_enemy.dead, "塔把射程内的敌人打死了")
	ok(far_enemy.hp == far_enemy.max_hp(), "另一个始终没挨打")


func test_destroyed_tower_stops_shooting() -> void:
	var tower = World.spawn_building("hu_guard_tower", ally, Rect2i(10, 12, 2, 2), 1.0)
	var raider = World.spawn_unit("or_grunt", enemy, Vector2(520, 416))
	await frames(2)
	tower.take_damage(999999.0, raider, "siege")
	ok(tower.dead, "塔被拆了")
	var late_enemy = World.spawn_unit("or_grunt", enemy, Vector2(400, 416))
	await seconds(3.0)
	ok(late_enemy.hp == late_enemy.max_hp(), "塔没了就不会再打人")
	eq(World.buildings_of(ally).size(), 0, "塔从建筑列表移除")


func test_units_attack_building() -> void:
	var farm = World.spawn_building("hu_farm", ally, Rect2i(20, 20, 2, 2), 1.0)
	var grunts: Array = []
	for i in 3:
		grunts.append(World.spawn_unit("or_grunt", enemy, Vector2(560 + i * 30, 560)))
	await frames(2)
	ok(World.nearest_hostile(grunts[0].global_position, 300.0, enemy) == farm, "附近没有敌方单位时，兽人的索敌找到友方建筑")
	ok(World.pick_hostile_at(Vector2(672, 672), 10.0, enemy) == farm, "点选也能点到建筑")
	# 农场被拆后节点会被释放，所以不把 farm 本身放进等待条件里（lambda 捕获的对象被释放会报错），
	# 改成用一个标志位
	var farm_gone := [false]
	listen(World.building_died, func(building, _killer) -> void:
		if building == farm:
			farm_gone[0] = true)
	var start := GameClock.now
	for g in grunts:
		g.issue_attack(farm)
	await wait_until(func() -> bool: return farm_gone[0], 120 * 60)
	ok(farm_gone[0], "三个兽人步兵把农场拆了")
	# 农场 500 血、城甲 5：普通攻击只打 70% x 77% = 54%，三人合计每秒约 20 点，25 秒左右
	var elapsed := GameClock.now - start
	ok(elapsed > 15.0 and elapsed < 60.0, "拆建筑用时合理，实际 %.1f 秒" % elapsed)
	for g in grunts:
		ok(g.global_position.distance_to(Vector2(672, 672)) > 40.0, "站在墙外打，没有钻进建筑里")
	# 建筑节点在帧末被释放。再跑几帧：攻击者手里还攥着它的引用，
	# _target_valid 必须先判断"对象还在不在"。写错的话引擎会报
	# "Invalid type in function '_target_valid' ... (previously freed)"，
	# 测试运行器会把引擎报错算成这个测试失败
	await frames(5)
	ok(not is_instance_valid(farm), "测试前提：农场的节点已经被释放")
	for g in grunts:
		ok(g.attack_target == null, "目标建筑没了之后，攻击者清空目标")
		ok(not g.is_attacking(), "不再攻击")


func test_small_battle_ends() -> void:
	# 8 步兵 + 2 火枪手 对 8 兽人步兵 + 2 猎头者，双方攻击移动到同一点
	var side_a: Array = []
	var side_b: Array = []
	for i in 8:
		side_a.append(World.spawn_unit("hu_footman", ally, Vector2(500 + (i % 4) * 30, 680 + (i / 4) * 30)))
		side_b.append(World.spawn_unit("or_grunt", enemy, Vector2(1100 + (i % 4) * 30, 680 + (i / 4) * 30)))
	for i in 2:
		side_a.append(World.spawn_unit("hu_rifleman", ally, Vector2(500 + i * 30, 760)))
		side_b.append(World.spawn_unit("or_headhunter", enemy, Vector2(1100 + i * 30, 760)))
	await frames(2)
	var start := GameClock.now
	for u in side_a:
		u.issue_attack_move(Vector2(800, 720))
	for u in side_b:
		u.issue_attack_move(Vector2(800, 720))
	var ended: bool = await wait_until(func() -> bool:
		return World.alive_units_of(ally).is_empty() or World.alive_units_of(enemy).is_empty(), 180 * 60)
	var elapsed := GameClock.now - start
	var left_a := World.alive_units_of(ally).size()
	var left_b := World.alive_units_of(enemy).size()
	ok(ended, "两军相遇后 3 分钟内分出胜负")
	ok(left_a == 0 or left_b == 0, "有一方被全歼（友方剩 %d，敌方剩 %d）" % [left_a, left_b])
	print("      （会战：用时 %.0f 秒，友方剩 %d，敌方剩 %d）" % [elapsed, left_a, left_b])
	# 没人一直卡住：幸存者最终都待命，且都不在障碍里
	var settled: bool = await wait_until(func() -> bool:
		for u in World.units:
			if not u.is_idle():
				return false
		return true, 30 * 60)
	ok(settled, "战斗结束后幸存者都回到待命")
	for u in World.units:
		ok(not PathGrid.is_solid_at(u.global_position), "没有单位卡在障碍里")
