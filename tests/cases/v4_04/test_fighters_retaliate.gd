extends "res://tests/support/test_case.gd"
## V4-04 验收——敌方的战斗兵挨打还手（用户 2026-12-30 定的：V4-01 只做了驻军，这一步推广到
## 波次里的兵和电脑养的兵）。规格：docs/plans/v4/04_要塞和前哨.md 第 4 节。
## 不在驻军槽位上的兽族战斗兵被敌对单位打掉血：它和它周围一个援护半径（420）以内的兽族战斗单位
## （普通兵、旁边据点的驻军都算）都去打攻击者，最多追到追击半径（800）；攻击者出圈、死了：
## 普通兵停下、划掉记录，波次导演 / 军队大脑原来的逻辑接着接管，驻军回站岗点。
## 正在赶路（普通移动）的兵不叫、苦工不叫、攻击者在追击圈外不叫；已经在追一个还活着的攻击者的兵
## 不被重新叫；同一个阵营打的、没有来源的伤害不叫。半径用到的时候才读。
## 用 LevelBuilder 搭真实关卡，英雄是用例自己生成的（血厚、站住不还手）。不碰玩家的真存档。

const LevelBuilder := preload("res://scripts/systems/level_builder.gd")

const SEED := 44
## 中路前哨西边的路上（中路路线的第一、二个路点之间）：离营地圈远，离前哨的驻军远
const HERO_POS := Vector2(2000.0, 2000.0)
## 前哨西边 250 像素：在这里挨打，前哨的四个驻军都在援护圈里
const POST_WEST := Vector2(2326.0, 1936.0)
## 路南边的一块空地（教学关这一带没有营地）：放大炮、苦工用的
const CLEAR_SOUTH := Vector2(2000.0, 2600.0)
const CALL_PX := 420.0
const CHASE_PX := 800.0

var bases: Dictionary
var director: Node
var orc_player: PlayerState
var hero
var _old_garrison: Dictionary = {}


func setup() -> void:
	World.reset()
	World.rng.seed = SEED
	_old_garrison = (DataRegistry.constants["garrison"] as Dictionary).duplicate()
	bases = LevelBuilder.build_level("tutorial", SEED)
	ok(not bases.has("error"), "教学关搭起来了：%s" % str(bases.get("error", "")))
	director = bases["enemy"]["wave_controller"]
	orc_player = bases["enemy"]["player"]
	hero = World.spawn_unit("hu_archmage", bases["ally"]["player"], HERO_POS)
	hero.modifiers.add_modifier("test", "max_hp", 9000.0)
	hero.hp = hero.max_hp()
	hero.set_physics_process(false)


func teardown() -> void:
	super.teardown()
	World.reset()
	(DataRegistry.constants["garrison"] as Dictionary).merge(_old_garrison, true)


func _controller() -> Node:
	return director


## 等到 3:00 那一波出发。出发时刻是 180 秒，把时钟拨到 179 秒再等一秒多
func _launch_first_wave() -> Dictionary:
	GameClock.now = 179.0
	ok(await wait_until(func() -> bool: return String(_wave("w_0300")["state"]) == "active", 240), "3:00 的那一波出发了")
	return _wave("w_0300")


func _wave(id: String) -> Dictionary:
	return director._wave_by_id(id)


func _members(wave: Dictionary) -> Array:
	var out := []
	for member: Dictionary in wave["members"]:
		var u = member["unit"]
		if u != null and is_instance_valid(u) and not u.dead:
			out.append(u)
	return out


func _targeting(units: Array, target) -> bool:
	for u in units:
		if u.attack_target != target:
			return false
	return true


func _none_targeting(units: Array, target) -> bool:
	for u in units:
		if u.attack_target == target:
			return false
	return true


func _spawn_orc(key: String, pos: Vector2):
	var u = World.spawn_unit(key, orc_player, pos)
	await frames(1)
	return u


func _all_in_state(units: Array, wanted) -> bool:
	for u in units:
		if is_instance_valid(u) and not u.dead and u.state != wanted:
			return false
	return true


# ---------------------------------------------------------------------------
# 波次里的兵
# ---------------------------------------------------------------------------

## 英雄站在路上，3:00 出发的那一波朝他走来。对着带头的兵砸一下（法术伤害）：同一拍里全队的兵
## 都以英雄为目标，记录里没有站岗点（无穷远）、追击半径 800、圈心是挨打的兵站的地方；
## 他们走到跟前真的打英雄。英雄一下跳到 900 像素外：不再追，记录划掉，接着走原来的路
## （波次的入口就在前哨旁边，前哨的驻军也在援护圈里：它们有一条带站岗点的记录，打完回站岗点）
func test_a_hit_wave_member_turns_its_squad_on_the_attacker() -> void:
	var wave: Dictionary = await _launch_first_wave()
	var units: Array = _members(wave)
	ok(units.size() >= 3, "这一波至少三个兵（实际 %d）" % units.size())
	var guards: Array = []
	for slot: Dictionary in _controller()._garrisons["mid_post"]["slots"]:
		guards.append(slot["unit"])
	ok(_none_targeting(units, hero), "英雄离他们 450 像素以上：兵不理他，照常赶路")
	var victim = units[0]
	var victim_pos: Vector2 = victim.global_position
	victim.take_damage(20.0, hero, "spell", true)
	eq(victim.attack_target, hero, "挨打的兵以英雄为目标")
	ok(_targeting(units, hero), "旁边的兵（援护圈 420 以内）也都以英雄为目标")
	for u in units:
		ok(_controller()._defending.has(u), "%s：有还手的记录" % u.stats.key)
		if not _controller()._defending.has(u):
			continue
		var record: Dictionary = _controller()._defending[u]
		eq(record["home"], Vector2.INF, "%s：普通兵没有站岗点" % u.stats.key)
		near(float(record["radius"]), CHASE_PX, 0.001, "%s：追击半径记在记录里" % u.stats.key)
		near((record["center"] as Vector2).distance_to(victim_pos), 0.0, 0.5, "%s：圈心是挨打的兵站的地方" % u.stats.key)
	ok(_targeting(guards, hero), "波次的入口就在前哨旁边：前哨的驻军也来打英雄")
	for u in guards:
		if _controller()._defending.has(u):   # 没记录时上面数记录的那一条已经红了
			ok((_controller()._defending[u]["home"] as Vector2).is_finite(), "%s：驻军的记录带着站岗点" % u.stats.key)
	eq(_controller()._defending.size(), units.size() + guards.size(), "每个兵、每个驻军各有一条记录")
	ok(await wait_until(func() -> bool: return hero.hp < hero.max_hp() - 0.5, 600), "他们走到跟前，打到了英雄")
	# 英雄跳到 900 像素外的北边（地图里的空地）：出了追击圈
	var far := HERO_POS + Vector2(0.0, -900.0)
	ok(not PathGrid.is_solid_at(far), "跳去的地方是空地")
	hero.teleport_to(far)
	ok(await wait_until(func() -> bool: return _none_targeting(units + guards, hero), 30), "攻击者出了追击圈：都不追了")
	ok(await wait_until(func() -> bool: return _all_in_state(units, hero.State.ATTACK_MOVE), 60), "划掉记录以后波次的兵接着走原来的路（攻击移动）")
	# 目的地是路线上它还没走到的那一个路点（走到跟前的兵可能已经过了第一个路点）
	var waypoints: Array = _controller()._routes["mid_road"]["waypoints"]
	for u in units:
		if not is_instance_valid(u) or u.dead:
			continue
		var on_route := false
		for raw: Array in waypoints:
			if u.move_dest.distance_to(Vector2(float(raw[0]), float(raw[1]))) <= 1.0:
				on_route = true
		ok(on_route, "%s：目的地是路线上的一个路点（%.0f, %.0f）" % [u.stats.key, u.move_dest.x, u.move_dest.y])
	ok(await wait_until(func() -> bool: return _all_home("mid_post") and _controller()._defending.is_empty(), 480), \
		"驻军回到各自的站岗点，记录都划掉")
	eq(String(wave["state"]), "active", "这一波没有因此撤退")


## 接到撤退令的兵正在往回走（普通移动）：旁边的兵挨打，不叫它；它手里的目的地也不变
func test_a_retreating_member_is_not_called() -> void:
	var wave: Dictionary = await _launch_first_wave()
	var members: Array = wave["members"]
	var walker = members[0]["unit"]
	var goal: Vector2 = walker.global_position + Vector2(0.0, 300.0)
	_controller()._begin_retreat(members[0], goal, GameClock.now)
	eq(walker.state, walker.State.MOVE, "它在往回走")
	var others: Array = _members(wave).filter(func(u) -> bool: return u != walker)
	var victim = others[0]
	victim.take_damage(20.0, hero, "spell", true)
	ok(_targeting(others, hero), "没撤退的兵都以英雄为目标")
	eq(walker.attack_target, null, "正在撤退的兵不回头")
	eq(_controller()._defending.has(walker), false, "它没有还手的记录")
	near(walker.move_dest.distance_to(goal), 0.0, 0.5, "它的目的地没变")


# ---------------------------------------------------------------------------
# 电脑养的兵、旁边据点的驻军
# ---------------------------------------------------------------------------

## 一个不在驻军槽位上的兽族步兵站在前哨西边 250 像素处，英雄在 340 像素外的路上打它：
## 它自己还手，前哨的四个驻军（援护圈 420 以内）也来——驻军的记录带站岗点，普通兵的没有。
## 英雄跳到 900 像素外：普通兵停下、记录划掉，驻军回到各自的站岗点
func test_a_fighter_near_a_post_calls_the_garrison_too() -> void:
	var grunt = await _spawn_orc("or_grunt", POST_WEST)
	var guards: Array = []
	for slot: Dictionary in _controller()._garrisons["mid_post"]["slots"]:
		guards.append(slot["unit"])
	eq(_controller()._defending.size(), 0, "没人挨打：没有记录")
	grunt.take_damage(20.0, hero, "spell", true)
	eq(_controller()._defending.size(), guards.size() + 1, "挨打的步兵和前哨的四个驻军都被叫到")
	eq(grunt.attack_target, hero, "步兵以英雄为目标")
	ok(_targeting(guards, hero), "前哨的驻军也都以英雄为目标")
	if _controller()._defending.has(grunt):
		eq(_controller()._defending[grunt]["home"], Vector2.INF, "普通兵的记录没有站岗点")
	for slot: Dictionary in _controller()._garrisons["mid_post"]["slots"]:
		var u = slot["unit"]
		var home := Vector2(float(slot["pos"][0]), float(slot["pos"][1]))
		if _controller()._defending.has(u):
			near(((_controller()._defending[u]["home"] as Vector2).distance_to(home)), 0.0, 0.001, "%s：驻军的记录带着自己的站岗点" % u.stats.key)
	ok(await wait_until(func() -> bool: return hero.hp < hero.max_hp() - 0.5, 600), "他们走到跟前，打到了英雄")
	hero.teleport_to(HERO_POS + Vector2(0.0, -900.0))
	ok(await wait_until(func() -> bool: return _none_targeting(guards + [grunt], hero), 30), "攻击者出了追击圈：都不追了")
	ok(await wait_until(func() -> bool: return _all_home("mid_post") and _controller()._defending.is_empty(), 480), "驻军回到各自的站岗点，记录都划掉")
	eq(grunt.state, grunt.State.IDLE, "普通兵停在原地待命（没有站岗点可回）")


func _all_home(source_id: String) -> bool:
	for slot: Dictionary in _controller()._garrisons[source_id]["slots"]:
		var u = slot["unit"]
		if u == null or not is_instance_valid(u) or u.dead:
			continue
		var home := Vector2(float(slot["pos"][0]), float(slot["pos"][1]))
		if u.attack_target != null or u.global_position.distance_to(home) > 32.0:
			return false
	return true


## 英雄在圈边：离步兵 801 像素处打它，没有兽族被叫到；799 像素处，步兵和驻军都被叫到
func test_an_attack_from_beyond_the_chase_circle_calls_nobody() -> void:
	var grunt = await _spawn_orc("or_grunt", POST_WEST)
	hero.global_position = POST_WEST + Vector2(0.0, -(CHASE_PX + 1.0))
	grunt.take_damage(20.0, hero, "spell", true)
	eq(_controller()._defending.size(), 0, "攻击者在 801 像素处（刚出圈）：没有兽族被叫到")
	eq(grunt.attack_target, null, "步兵不动")
	hero.global_position = POST_WEST + Vector2(0.0, -(CHASE_PX - 1.0))
	grunt.take_damage(20.0, hero, "spell", true)
	eq(grunt.attack_target, hero, "攻击者在 799 像素处：步兵还手")
	eq(_controller()._defending.size(), 5, "步兵和前哨的四个驻军都被叫到")


## 空地上三个兽族：一个正在赶路（普通移动）、一个步兵站着、一个苦工。英雄打站着的步兵：
## 只有它还手——赶路的不叫（走路时不理会攻击），苦工不算战斗兵。友军的兵挨打也不叫兽族
func test_walking_units_workers_and_ally_units_are_not_called() -> void:
	hero.global_position = CLEAR_SOUTH
	var walker = await _spawn_orc("or_grunt", CLEAR_SOUTH + Vector2(64.0, 48.0))
	walker.issue_move(CLEAR_SOUTH + Vector2(0.0, 300.0))
	var idle_grunt = await _spawn_orc("or_grunt", CLEAR_SOUTH + Vector2(-64.0, 48.0))
	var peon = await _spawn_orc("or_peon", CLEAR_SOUTH + Vector2(0.0, 96.0))
	idle_grunt.take_damage(20.0, hero, "spell", true)
	eq(_controller()._defending.size(), 1, "只有挨打的步兵还手")
	eq(idle_grunt.attack_target, hero, "步兵以英雄为目标")
	eq(walker.attack_target, null, "正在赶路的兵不回头")
	eq(_controller()._defending.has(walker), false, "赶路的兵没有记录")
	eq(peon.attack_target, null, "苦工不还手")
	eq(_controller()._defending.has(peon), false, "苦工没有记录")
	peon.take_damage(20.0, hero, "spell", true)
	eq(_controller()._defending.size(), 1, "苦工挨打：也不叫人")
	eq(_controller()._defending.has(peon), false, "苦工没有记录")
	var footman = World.spawn_unit("hu_footman", bases["ally"]["player"], CLEAR_SOUTH + Vector2(96.0, 48.0))
	footman.set_physics_process(false)
	idle_grunt.attack_target = hero
	footman.take_damage(5.0, idle_grunt, "normal")
	eq(_controller()._defending.size(), 1, "友军的兵挨了兽族的打：不叫人（只管兽族自己的兵挨打）")


## 混合敌军（标准关，电脑养兵的那一关）也一样：电脑的一个兵在中路前哨西边挨打，它、420 以内的同伴和
## 前哨的四个驻军都还手，离得远的同伴不动。两边的军队大脑和势力 AI 都停掉，免得它们插手
func test_the_hybrid_enemys_soldiers_answer_too() -> void:
	World.reset()
	World.rng.seed = SEED
	bases = LevelBuilder.build_level("standard", SEED)
	ok(not bases.has("error"), "标准关搭起来了：%s" % str(bases.get("error", "")))
	director = bases["enemy"]["wave_controller"]
	orc_player = bases["enemy"]["player"]
	for side in ["ally", "enemy"]:
		bases[side]["army"].set_physics_process(false)
		bases[side]["ai"].set_physics_process(false)
	var spot := Vector2(2400.0, 1760.0)     # 中路前哨西边的空地
	hero = World.spawn_unit("hu_archmage", bases["ally"]["player"], spot)
	hero.modifiers.add_modifier("test", "max_hp", 9000.0)
	hero.hp = hero.max_hp()
	hero.set_physics_process(false)
	var near_a = await _spawn_orc("or_grunt", spot + Vector2(80.0, 40.0))
	var near_b = await _spawn_orc("or_headhunter", spot + Vector2(40.0, 88.0))
	var far_one = await _spawn_orc("or_grunt", Vector2(2000.0, 1700.0))
	eq(near_a.scripted, false, "电脑养的兵不归波次导演管（scripted 是假）")
	ok(near_a.global_position.distance_to(far_one.global_position) > CALL_PX, "远处的同伴在援护圈外")
	near_a.take_damage(20.0, hero, "spell", true)
	eq(_controller()._defending.size(), 6, "挨打的兵、旁边的猎头者和前哨的四个驻军都被叫到（远处的同伴不算）")
	eq(near_a.attack_target, hero, "挨打的兵以英雄为目标")
	eq(near_b.attack_target, hero, "420 以内的同伴也以英雄为目标")
	eq(far_one.attack_target, null, "420 以外的同伴不动")
	eq(_controller()._defending.has(far_one), false, "它没有记录")


## 追击半径用的时候才读：调成 200，英雄在 300 像素处打步兵，没人出来；改回 800 再打，步兵和驻军都被叫到
func test_radii_are_read_when_used() -> void:
	var grunt = await _spawn_orc("or_grunt", POST_WEST)
	near(float(DataRegistry.constants["garrison"]["call_px"]), CALL_PX, 0.001, "数据表里的援护半径是 420")
	DataRegistry.constants["garrison"]["chase_px"] = 200.0
	grunt.take_damage(20.0, hero, "spell", true)
	eq(_controller()._defending.size(), 0, "追击半径调成 200：英雄离步兵 340 像素，没人出来")
	(DataRegistry.constants["garrison"] as Dictionary).merge(_old_garrison, true)
	grunt.take_damage(20.0, hero, "spell", true)
	eq(_controller()._defending.size(), 5, "改回 800 再打，步兵和前哨的四个驻军都被叫到（不用重开）")


# ---------------------------------------------------------------------------
# 不打扰、自己人打的
# ---------------------------------------------------------------------------

## 已经在追一个还活着的攻击者的兵不被重新叫：A 挨打，A 和 128 像素外的 B 都去打英雄（圈心是 A 站的地方）；
## 再打 B：还是这两条记录，圈心都没动（追击圈不跟着第二次挨打的兵走）
func test_a_fighter_already_chasing_is_left_alone() -> void:
	hero.global_position = CLEAR_SOUTH
	var a = await _spawn_orc("or_grunt", CLEAR_SOUTH + Vector2(-64.0, 48.0))
	var b = await _spawn_orc("or_grunt", CLEAR_SOUTH + Vector2(64.0, 48.0))
	var a_pos: Vector2 = a.global_position
	a.take_damage(20.0, hero, "spell", true)
	eq(_controller()._defending.size(), 2, "A 挨打：A 和援护圈里的 B 都被叫到")
	ok(_targeting([a, b], hero), "两个人都以英雄为目标")
	if _controller()._defending.has(b):   # 没记录时上面数记录的那一条已经红了
		near((_controller()._defending[b]["center"] as Vector2).distance_to(a_pos), 0.0, 0.5, "B 的圈心是 A 挨打时站的地方")
	b.take_damage(20.0, hero, "spell", true)
	eq(_controller()._defending.size(), 2, "再打 B：还是这两条记录")
	if _controller()._defending.has(b):
		near((_controller()._defending[b]["center"] as Vector2).distance_to(a_pos), 0.0, 0.5, "B 正在追英雄：它的记录没被动，圈心不变")
	if _controller()._defending.has(a):
		near((_controller()._defending[a]["center"] as Vector2).distance_to(a_pos), 0.0, 0.5, "A 的记录也没动")
	ok(_targeting([a, b], hero), "两个人还是以英雄为目标")


## 自己人打的不算：兽族的兵被同一个阵营的兵打了、或者挨了没有来源的伤害，不叫人、也不记还手的记录
func test_friendly_fire_calls_nobody() -> void:
	hero.global_position = CLEAR_SOUTH
	var a = await _spawn_orc("or_grunt", CLEAR_SOUTH + Vector2(-64.0, 48.0))
	var b = await _spawn_orc("or_grunt", CLEAR_SOUTH + Vector2(64.0, 48.0))
	a.take_damage(20.0, b, "normal")
	eq(_controller()._defending.size(), 0, "同一个阵营的兵打的：没有记录")
	eq(b.attack_target, null, "旁边的兵不动")
	a.take_damage(20.0, null, "spell", true)
	eq(_controller()._defending.size(), 0, "没有来源的法术伤害：也没有记录")
	eq(b.attack_target, null, "旁边的兵还是不动")
