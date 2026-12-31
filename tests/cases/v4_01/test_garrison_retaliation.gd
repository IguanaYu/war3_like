extends "res://tests/support/test_case.gd"
## V4-01 验收（驻军还手）：驻军的兵被敌对单位打到——平 A、暴风雪这类法术都算——离它站岗点
## 一个援护半径以内的驻军都去打攻击者，最多追到追击半径（800 像素）；攻击者出圈、死了就走回站岗点；
## 平时的索敌范围不变（没被打到就不动）；挨打的不是兽族驻军不叫人；离得远的守军不叫；
## 追击半径能调、立刻生效；读档以后追出去的守军回槽位。
## 都在教学关的真实关卡里做（驻军是搭关卡时摆的）。
## 存档目录和功勋存档都指到测试目录，不碰玩家的真存档。

const LevelSaveScript := preload("res://scripts/systems/level_save.gd")
const WaveController := preload("res://scripts/ai/enemy_wave_controller.gd")

const LEVEL := "tutorial"
const SEED := 43
const TEST_DIR := "user://test_v4_01_save/"

var game_inst = null
var _save_path: String = ""
var _old_dir: String = ""
var _old_garrison: Dictionary = {}


func setup() -> void:
	World.reset()
	PathGrid.setup(Rect2(0, 0, 2560, 1920))
	World.rng.seed = SEED
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	if _old_garrison.is_empty():
		_old_garrison = (DataRegistry.constants["garrison"] as Dictionary).duplicate()


func teardown() -> void:
	super.teardown()
	tree.paused = false
	_close_game()
	(DataRegistry.constants["garrison"] as Dictionary).merge(_old_garrison, true)
	if _save_path != "":
		SaveData.file_path = _save_path
		SaveData.load_data()
	if _old_dir != "":
		LevelSaveScript.erase(LEVEL)
		LevelSaveScript.dir = _old_dir


func _close_game() -> void:
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
		World.reset()
	game_inst = null


func _open_game(saved_state: Dictionary = {}):
	_close_game()
	if _save_path == "":
		_save_path = SaveData.file_path
		SaveData.file_path = "user://test_v4_01_meta_save.json"
		SaveData.reset()
		_old_dir = LevelSaveScript.dir
		LevelSaveScript.dir = TEST_DIR
		DirAccess.make_dir_recursive_absolute(TEST_DIR)
		LevelSaveScript.erase(LEVEL)
	game_inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game_inst.level_key = LEVEL
	game_inst.round_seed_override = SEED
	game_inst.saved_state = saved_state
	tree.root.add_child(game_inst)
	await frames(3)
	return game_inst


func _controller():
	return game_inst.enemy_wave_controller()


func _structure(id: String):
	return _controller()._structures.get(id)


func _slots(source_id: String) -> Array:
	return _controller()._garrisons[source_id]["slots"]


func _guards_of(source_id: String) -> Array:
	var out := []
	for slot in _slots(source_id):
		var u = slot["unit"]
		if u != null and is_instance_valid(u) and not u.dead:
			out.append(u)
	return out


## 英雄血厚到打不死。still = true 时站住不还手（只测守军的动作）；false 时照常行动
func _prepare_hero(still := true):
	var hero = game_inst.hero
	hero.modifiers.add_modifier("test", "max_hp", 9000.0)
	hero.hp = hero.max_hp()
	if still:
		hero.set_physics_process(false)
	return hero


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


func _home_of(slot: Dictionary) -> Vector2:
	return Vector2(float(slot["pos"][0]), float(slot["pos"][1]))


## 这个来源的守军都回到了各自的槽位（32 像素内），手里没有目标
func _all_home(source_id: String) -> bool:
	for slot in _slots(source_id):
		var u = slot["unit"]
		if u == null or not is_instance_valid(u) or u.dead:
			continue
		if u.attack_target != null or u.global_position.distance_to(_home_of(slot)) > 32.0:
			return false
	return true


func _post() -> Node:
	return _structure("mid_post")


## 至少一个守军离开了自己的站岗点 distance 像素以上
func _any_guard_away(source_id: String, distance: float) -> bool:
	for slot in _slots(source_id):
		var u = slot["unit"]
		if u != null and is_instance_valid(u) and not u.dead \
				and u.global_position.distance_to(_home_of(slot)) > distance:
			return true
	return false


func test_a_normal_attack_on_a_guard_calls_the_whole_garrison() -> void:
	var game = await _open_game()
	var hero = _prepare_hero(false)
	var guards := _guards_of("mid_post")
	eq(guards.size(), 4, "前哨有四个守军（V4-04 起）")
	# 英雄站在前哨西南 390 像素处：守军的索敌范围（128）够不着，前哨的建筑也在英雄的射程外
	# （英雄自己会开火，站得离建筑太近它会先打建筑，走的就是“援护建筑”那条路了）
	hero.global_position = _post().center() + Vector2(-312.0, 136.0)
	hero.hold_position()
	await seconds(1.0)
	eq(_controller()._defending.size(), 0, "也没有还手的记录")
	for u in guards:
		eq(u.attack_target, null, "只是站在 390 像素处：守军不动（平时的索敌范围还是 128）")
	# 英雄平 A 前哨的一个守军（英雄自己会走近到射程再开火）
	hero.issue_attack(guards[0])
	ok(await wait_until(func() -> bool: return guards[0].hp < guards[0].max_hp(), 180), "英雄打到了守军")
	ok(await wait_until(func() -> bool: return _targeting(guards, hero), 30), "守军挨了平 A：两个守军都以英雄为目标")
	eq(_controller()._defending.size(), 4, "四个守军都有还手的记录")
	for u in guards:
		near(float(_controller()._defending[u]["radius"]), 800.0, 0.001, "追击半径记在记录里")
	ok(await wait_until(func() -> bool: return hero.hp < hero.max_hp() - 0.5, 300), "守军走到跟前，打到了英雄")
	for u in guards:
		near(u.acquire_range, 128.0, 0.001, "索敌范围没被改")
		near(u.guard_leash, 144.0, 0.001, "追击距离没被改")


## 暴风雪从施法距离上砸到守军（只打单位，不打建筑）：守军来追，追出 800 像素的圈才放弃
func test_blizzard_on_guards_calls_them_and_they_chase_far() -> void:
	var game = await _open_game()
	var hero = _prepare_hero(false)
	var guards := _guards_of("mid_post")
	var home: Vector2 = _home_of(_slots("mid_post")[0])
	hero.skill_points += 1
	hero.learn_skill(0)
	# 英雄站在 650 像素外（暴风雪的施法距离是 700），对着守军的站岗点下。站北边，离友军的集结点远
	hero.global_position = home + Vector2(0.0, -650.0)
	hero.mana = hero.max_mana()
	hero.hold_position()
	await frames(3)
	for u in guards:
		eq(u.attack_target, null, "英雄站在 650 像素外：守军不动")
	ok(hero.cast_skill(0, home), "暴风雪放出去了")
	ok(await wait_until(func() -> bool: return _targeting(guards, hero), 30), "暴风雪砸到守军：两个守军都以英雄为目标")
	ok(await wait_until(func() -> bool: return _any_guard_away("mid_post", 300.0), 300), "守军离开站岗点 300 像素以上，一路朝英雄追")
	ok(await wait_until(func() -> bool: return hero.hp < hero.max_hp() - 0.5, 300), "追到跟前，打到了英雄")
	# 英雄一下跳到 900 像素外的北边（地图内）：守军不再追，走回站岗点
	hero.teleport_to(home + Vector2(0.0, -900.0))
	ok(await wait_until(func() -> bool: return _none_targeting(guards, hero), 30), "攻击者出了追击圈，守军不再追")
	ok(await wait_until(func() -> bool: return _all_home("mid_post") and _controller()._defending.is_empty(), 480), \
		"守军都回到了自己的站岗点，记录划掉")
	for slot in _slots("mid_post"):
		var u = slot["unit"]
		near(u.guard_pos.distance_to(_home_of(slot)), 0.0, 48.0, "站岗点对回了槽位")


## 英雄在圈边：离站岗点 799 像素处挨打会来，801 像素处不会。谁来还是挨打的同一拍就定下的，打完当场查记录
func test_an_attack_from_beyond_the_chase_circle_calls_nobody() -> void:
	var game = await _open_game()
	var hero = _prepare_hero()
	var guards := _guards_of("mid_post")
	var home: Vector2 = _home_of(_slots("mid_post")[0])
	hero.global_position = home + Vector2(0.0, -801.0)
	guards[0].take_damage(20.0, hero, "spell", true)
	eq(_controller()._defending.size(), 0, "攻击者在 801 像素处（刚出圈）：没有守军被叫到")
	hero.global_position = home + Vector2(0.0, -799.0)
	guards[0].take_damage(20.0, hero, "spell", true)
	eq(_controller()._defending.size(), 4, "攻击者在 799 像素处：四个守军都被叫到")


## 守军不在站岗点上时挨打：追击圈还是以它的站岗点为心（不是以它当时站的地方），
## 所以英雄跑到离站岗点 850 像素处，守军就不追了——离它当时站的地方其实只有 550
func test_the_chase_circle_is_centered_on_the_slot() -> void:
	var game = await _open_game()
	var hero = _prepare_hero()
	var guards := _guards_of("mid_post")
	var home: Vector2 = _home_of(_slots("mid_post")[0])
	# 一个守军被别的事带到了站岗点北边 300 像素处，英雄在那里打它（离站岗点 600，在追击圈里）
	guards[0].global_position = home + Vector2(0.0, -300.0)
	hero.global_position = home + Vector2(0.0, -600.0)
	guards[0].take_damage(20.0, hero, "spell", true)
	eq(_controller()._defending.size(), 4, "挨打的守军和留在站岗点上的那三个都被叫到了")
	for u in guards:
		var record: Dictionary = _controller()._defending[u]
		near((record["center"] as Vector2).distance_to(home), 0.0, 0.5, "%s 的圈心是站岗点" % u.stats.key)
		near(float(record["radius"]), 800.0, 0.001, "%s 的追击半径是 800" % u.stats.key)
	# 英雄跳到站岗点北边 850 像素处：出了追击圈
	hero.global_position = home + Vector2(0.0, -850.0)
	ok(await wait_until(func() -> bool: return _none_targeting(guards, hero), 30), "攻击者离站岗点 850 像素：守军不追了")
	ok(await wait_until(func() -> bool: return _all_home("mid_post") and _controller()._defending.is_empty(), 480), \
		"守军回到各自的站岗点，记录划掉")


func test_guards_go_home_after_killing_the_attacker() -> void:
	var game = await _open_game()
	var victim = World.spawn_unit("hu_footman", game.ally_player(), _post().center() + Vector2(-120.0, 0.0))
	victim.set_physics_process(false)
	victim.hp = 10.0
	var guards := _guards_of("mid_post")
	eq(_controller()._defending.size(), 0, "步兵站在 154 像素处（索敌范围外）：守军没理它")
	guards[0].take_damage(5.0, victim, "normal")
	eq(_controller()._defending.size(), 4, "步兵打了守军：四个守军都去打它")
	ok(await wait_until(func() -> bool: return not is_instance_valid(victim) or victim.dead, 300), "守军把步兵打死了")
	ok(await wait_until(func() -> bool: return _all_home("mid_post") and _controller()._defending.is_empty(), 480), \
		"打完以后守军回到原来的站岗点，不是留在步兵倒下的地方")


func test_a_guard_far_from_the_hit_one_is_not_called() -> void:
	var game = await _open_game()
	var hero = _prepare_hero()
	var guards := _guards_of("mid_post")
	hero.global_position = _post().center() + Vector2(-230.0, 0.0)
	# 一个守军被别的事叫远了（离另一个守军的站岗点 760 像素以上，出了援护圈）：打另一个，不叫它
	guards[0].global_position = _post().center() + Vector2(0.0, -760.0)
	guards[1].take_damage(20.0, hero, "spell", true)
	eq(_controller()._defending.has(guards[1]), true, "挨打的那个守军有还手的记录")
	eq(_controller()._defending.has(guards[0]), false, "离它站岗点超过援护半径的守军没有被叫到")


func test_the_main_base_garrison_answers_too() -> void:
	var game = await _open_game()
	var hero = _prepare_hero()
	var guards := _guards_of("orc_main")
	eq(guards.size(), 16, "主堡有 16 个守军（V4-04 起）")
	hero.global_position = _home_of(_slots("orc_main")[0]) + Vector2(-230.0, 0.0)
	# 主堡的守军站得散（三道防线）：离挨打的那个站岗点一个援护半径以内的才来
	var near := []
	for u in guards:
		if u.global_position.distance_to(_home_of(_slots("orc_main")[0])) <= 420.0:
			near.append(u)
	guards[0].take_damage(20.0, hero, "spell", true)
	eq(_controller()._defending.size(), near.size(), "主堡的守军挨打：援护圈里的 %d 个都去打英雄" % near.size())
	ok(_targeting(near, hero), "圈里的都以英雄为目标")
	eq(near.size(), 13, "站岗点离它 420 像素以内的有 13 个")


## 挨打的不是兽族驻军（友军的兵）：不叫人。打它的自己人（兽族的普通兵）、没有来源的伤害也不算敌对攻击
func test_a_hit_on_an_ally_unit_calls_nobody() -> void:
	var game = await _open_game()
	var hero = _prepare_hero()
	var footman = World.spawn_unit("hu_footman", game.ally_player(), _post().center() + Vector2(-120.0, 0.0))
	footman.set_physics_process(false)
	# 一个不在驻军槽位上的兽族兵（比如路过的步兵），站在前哨西边 230 像素处（追击圈里）
	var orc = World.spawn_unit("or_grunt", _controller()._player, _post().center() + Vector2(-230.0, 0.0))
	orc.set_physics_process(false)
	footman.take_damage(5.0, orc, "normal")
	eq(_controller()._defending.size(), 0, "友军的步兵挨了打：没有守军被叫到")
	for u in _guards_of("mid_post"):
		eq(u.attack_target, null, "前哨的守军不动")
	_guards_of("mid_post")[0].take_damage(5.0, orc, "normal")
	eq(_controller()._defending.size(), 0, "守军被自己人打了一下：不叫人（只认敌对单位的攻击）")
	eq(_guards_of("mid_post")[0].attack_target, null, "守军不动")
	_guards_of("mid_post")[0].take_damage(5.0, null, "normal")
	eq(_controller()._defending.size(), 0, "没有来源的伤害：不叫人")


## 前哨被拆以后守军奉命撤往主堡：这时候再打它们，不会把它们叫回废墟（和 V3-21 援护建筑的规矩一样）
func test_guards_leaving_a_destroyed_post_are_not_called_back() -> void:
	var game = await _open_game()
	var hero = _prepare_hero()
	var guards := _guards_of("mid_post")
	# 英雄站在前哨西边 400 像素处：在前哨的援护圈（420）里，但出了守军拆掉前哨以后的索敌范围（144）
	hero.global_position = _post().center() + Vector2(-400.0, 0.0)
	_post().take_damage(99999.0, hero, "spell", true)
	ok(not is_instance_valid(_post()) or _post().dead, "前哨被拆了")
	for u in guards:
		ok(not _controller()._defending.has(u), "%s 的还手记录划掉了" % u.stats.key)
		near(u.move_dest.distance_to(_controller().main_retreat_point()), 0.0, 0.5, "%s 接到的是撤往主堡的命令" % u.stats.key)
	var walked := []
	for u in guards:
		walked.append(u.global_position.distance_to(_controller().main_retreat_point()))
	# 主堡的一个守军正好路过废墟旁边（离前哨的槽位 300 像素，在援护圈里）：也不该被叫到废墟去
	var passerby = _guards_of("orc_main")[0]
	passerby.global_position = _home_of(_slots("mid_post")[0]) + Vector2(0.0, 300.0)
	guards[0].take_damage(20.0, hero, "spell", true)
	guards[1].take_damage(20.0, hero, "spell", true)
	eq(_controller()._defending.size(), 0, "撤走的守军挨打：没有被叫回来，路过的主堡守军也没被叫到")
	await seconds(2.0)
	for i in guards.size():
		var u = guards[i]
		eq(u.attack_target, null, "%s 照旧往主堡走" % u.stats.key)
		near(u.move_dest.distance_to(_controller().main_retreat_point()), 0.0, 0.5, "%s 的目的地没变" % u.stats.key)
		ok(u.global_position.distance_to(_controller().main_retreat_point()) < float(walked[i]) - 20.0, "%s 在往主堡走，没被叫回废墟" % u.stats.key)
	eq(passerby.attack_target, null, "路过的主堡守军没去打英雄")
	near(passerby.global_position.distance_to(_home_of(_slots("mid_post")[0]) + Vector2(0.0, 300.0)), 0.0, 60.0, "它还留在路过的地方")


func test_chase_radius_is_read_when_used() -> void:
	var game = await _open_game()
	var hero = _prepare_hero()
	var guards := _guards_of("mid_post")
	hero.global_position = _post().center() + Vector2(-230.0, 0.0)
	near(float(DataRegistry.constants["garrison"]["chase_px"]), 800.0, 0.001, "数据表里的追击半径是 800")
	DataRegistry.constants["garrison"]["chase_px"] = 200.0
	guards[0].take_damage(20.0, hero, "spell", true)
	eq(_controller()._defending.size(), 0, "追击半径调成 200：英雄离站岗点 279 像素，守军不出来")
	DataRegistry.constants["garrison"]["chase_px"] = 800.0
	guards[0].take_damage(20.0, hero, "spell", true)
	eq(_controller()._defending.size(), 4, "改回 800 再打，四个守军都被叫到（不用重开）")


func test_loading_a_save_brings_chasing_guards_home() -> void:
	var game = await _open_game()
	var hero = _prepare_hero()
	var guards := _guards_of("mid_post")
	hero.global_position = _post().center() + Vector2(-230.0, 0.0)
	guards[0].take_damage(20.0, hero, "spell", true)
	ok(await wait_until(func() -> bool: return _targeting(guards, hero), 30), "守军挨打，出来追英雄")
	ok(await wait_until(func() -> bool: return _any_guard_away("mid_post", 120.0), 300), "至少一个守军离开了站岗点")
	var displaced := {}
	for slot in _slots("mid_post"):
		var u = slot["unit"]
		if u != null and is_instance_valid(u):
			displaced[int(u.spawn_index)] = u.global_position.distance_to(_home_of(slot)) > 48.0
	var state: Dictionary = LevelSaveScript.new().capture(game)
	ok(LevelSaveScript.write(LEVEL, state, "manual"), "档写到本地了")
	game = await _open_game(state)
	game.hero.set_physics_process(false)
	ok(await wait_until(func() -> bool: return _all_home("mid_post") and _controller()._defending.is_empty(), 480), \
		"读档以后守军都回到了各自的槽位")
	for slot in _slots("mid_post"):
		var u = slot["unit"]
		if u == null or not is_instance_valid(u):
			continue
		if bool(displaced.get(int(u.spawn_index), false)):
			near(u.guard_pos.distance_to(_home_of(slot)), 0.0, 0.5, "离开过站岗点的守军：读档以后的站岗点是槽位")
	eq(_controller()._defending.size(), 0, "读档以后没有留下还手的记录")
