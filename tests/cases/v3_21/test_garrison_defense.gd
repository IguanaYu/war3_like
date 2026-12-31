extends "res://tests/support/test_case.gd"
## V3-21 验收（守军援护）：兽族的建筑被打，援护半径里的驻军去打攻击者；攻击者出圈、守军自己出圈、
## 不再打攻击者都算放弃，回站岗点，到家把站岗点对齐槽位；攻击者在圈外、守军不在圈里的不叫；
## 打完回家；打基地里任何一栋都行；被别的命令叫走还能再被叫动；死了的守军记录划掉；
## 半径能调、立刻生效；前哨被拆时照旧撤往主堡；读档以后离岗的守军回槽位。
## 都在教学关的真实关卡里做（驻军是搭关卡时摆的）。
## 存档目录和功勋存档都指到测试目录，不碰玩家的真存档。

const LevelSaveScript := preload("res://scripts/systems/level_save.gd")
const WaveController := preload("res://scripts/ai/enemy_wave_controller.gd")

const LEVEL := "tutorial"
const SEED := 41
const TEST_DIR := "user://test_v3_21_save/"

var game_inst = null
var _save_path: String = ""
var _old_dir: String = ""
var _old_call_px = null


func setup() -> void:
	World.reset()
	PathGrid.setup(Rect2(0, 0, 2560, 1920))
	World.rng.seed = SEED
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)


func teardown() -> void:
	super.teardown()
	tree.paused = false
	_close_game()
	if _old_call_px != null:
		DataRegistry.constants["garrison"]["call_px"] = _old_call_px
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
		SaveData.file_path = "user://test_v3_21_meta_save.json"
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


## 英雄站住不还手，血厚到打不死
func _prepare_hero():
	var hero = game_inst.hero
	hero.set_physics_process(false)
	hero.modifiers.add_modifier("test", "max_hp", 9000.0)
	hero.hp = hero.max_hp()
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


func test_outpost_guards_answer_an_attack_from_range() -> void:
	var game = await _open_game()
	var hero = _prepare_hero()
	var guards := _guards_of("mid_post")
	eq(guards.size(), 4, "前哨有四个守军（V4-04 起）")
	near(guards[0].acquire_range, 128.0, 0.001, "守军平时的索敌范围没变（128）")
	hero.global_position = _post().center() + Vector2(-230.0, 0.0)
	await seconds(1.0)
	for u in guards:
		eq(u.attack_target, null, "只是站在射程边上、没打建筑：守军不动")
	_post().take_damage(20.0, hero, "spell", true)
	ok(await wait_until(func() -> bool: return _targeting(guards, hero), 30), "打了前哨，两个守军都以英雄为目标")
	ok(await wait_until(func() -> bool: return hero.hp < hero.max_hp() - 0.5, 300), "守军走到跟前，打到了英雄")


func test_guards_give_up_once_the_attacker_leaves_the_circle() -> void:
	var game = await _open_game()
	var hero = _prepare_hero()
	var guards := _guards_of("mid_post")
	hero.global_position = _post().center() + Vector2(-230.0, 0.0)
	_post().take_damage(20.0, hero, "spell", true)
	ok(await wait_until(func() -> bool: return _targeting(guards, hero), 30), "打了前哨，守军出来")
	hero.global_position = _post().center() + Vector2(-650.0, 0.0)
	ok(await wait_until(func() -> bool: return _none_targeting(guards, hero), 30), "英雄出了圈，守军不再追")
	ok(await wait_until(func() -> bool: return _all_home("mid_post"), 480), "守军都回到了自己的站岗点")
	for slot in _slots("mid_post"):
		var u = slot["unit"]
		near(u.acquire_range, 128.0, 0.001, "索敌范围没被改")
		near(u.guard_leash, 144.0, 0.001, "追击距离没被改")
		near(u.guard_pos.distance_to(_home_of(slot)), 0.0, 48.0, "站岗点对回了槽位")


func test_a_guard_that_leaves_the_circle_gives_up() -> void:
	var game = await _open_game()
	var hero = _prepare_hero()
	var guards := _guards_of("mid_post")
	hero.global_position = _post().center() + Vector2(-230.0, 0.0)
	_post().take_damage(20.0, hero, "spell", true)
	ok(await wait_until(func() -> bool: return _targeting(guards, hero), 30), "打了前哨，守军出来")
	# 英雄还在圈里，把一个守军挪到圈外：守军自己出圈了就该放弃、回家
	var u = guards[0]
	var slot: Dictionary = _slots("mid_post")[0]
	u.global_position = _post().center() + Vector2(0.0, -520.0)
	ok(_controller()._defending.has(u) and String(_controller()._defending[u]["phase"]) == "chase", "挪之前还在追")
	await frames(2)
	ok(_controller()._defending.has(u) and String(_controller()._defending[u]["phase"]) == "return", "守军自己出了圈：改成回家")
	ok(await wait_until(func() -> bool: return not _controller()._defending.has(u), 480), "守军回了家，记录划掉")
	near(u.global_position.distance_to(_home_of(slot)), 0.0, 48.0, "回到了槽位附近")
	near(u.guard_pos.distance_to(_home_of(slot)), 0.0, 0.5, "到家以后站岗点对齐槽位")
	eq(u.attack_target, null, "不再追英雄")
	eq(guards[1].attack_target, hero, "圈里的那个守军照旧在追英雄")


func test_an_attack_from_outside_the_circle_calls_nobody() -> void:
	var game = await _open_game()
	var hero = _prepare_hero()
	var guards := _guards_of("mid_post")
	# 圈边：离前哨中心 421 像素（刚出圈）和 650 像素处打，守军不出来；退到 419 像素再打就出来。
	# 谁来援护是挨打的同一拍就定下的（下命令、记一笔），所以打完当场查记录，不等
	hero.global_position = _post().center() + Vector2(-421.0, 0.0)
	_post().take_damage(20.0, hero, "spell", true)
	eq(_controller()._defending.size(), 0, "攻击者刚出圈（421 像素）：没有守军被叫到")
	hero.global_position = _post().center() + Vector2(-650.0, 0.0)
	_post().take_damage(20.0, hero, "spell", true)
	eq(_controller()._defending.size(), 0, "攻击者在 650 像素处：没有守军被叫到")
	await seconds(0.5)
	for u in guards:
		eq(u.attack_target, null, "攻击者在圈外：守军不动")
	hero.global_position = _post().center() + Vector2(-419.0, 0.0)
	_post().take_damage(20.0, hero, "spell", true)
	eq(_controller()._defending.size(), 4, "攻击者退回到圈里（419 像素）再打：四个守军都被叫到")
	ok(await wait_until(func() -> bool: return _targeting(guards, hero), 30), "守军出来")


func test_a_guard_far_from_the_building_is_not_called() -> void:
	var game = await _open_game()
	var hero = _prepare_hero()
	var guards := _guards_of("mid_post")
	hero.global_position = _post().center() + Vector2(-230.0, 0.0)
	# 一个守军不在圈里（被别的事叫远了）：打前哨只叫圈里的那个
	guards[0].global_position = _post().center() + Vector2(0.0, -520.0)
	_post().take_damage(20.0, hero, "spell", true)
	eq(_controller()._defending.has(guards[0]), false, "离建筑超过援护半径的守军没有被叫到")
	ok(await wait_until(func() -> bool: return guards[1].attack_target == hero, 30), "圈里的守军出来")
	await seconds(0.5)
	ok(guards[0].attack_target != hero, "离建筑超过援护半径的守军不来")
	eq(_controller()._defending.has(guards[0]), false, "它也没有援护记录")


func test_guards_go_home_after_killing_the_attacker() -> void:
	var game = await _open_game()
	var victim = World.spawn_unit("hu_footman", game.ally_player(), _post().center() + Vector2(-120.0, 0.0))
	victim.set_physics_process(false)
	victim.hp = 10.0
	var guards := _guards_of("mid_post")
	_post().take_damage(20.0, victim, "spell", true)
	ok(await wait_until(func() -> bool: return _targeting(guards, victim), 30), "步兵打了前哨，守军去打它")
	ok(await wait_until(func() -> bool: return not is_instance_valid(victim) or victim.dead, 300), "守军把步兵打死了")
	ok(await wait_until(func() -> bool: return _all_home("mid_post"), 480), "打完以后守军回到原来的站岗点，不是留在步兵倒下的地方")


func test_a_hit_on_any_enemy_building_calls_nearby_guards() -> void:
	var game = await _open_game()
	var hero = _prepare_hero()
	# V4-04 起西边的了望塔叫 keep_tower_w；主堡有 16 个守军，站得散：援护半径（420）以内的才来
	var tower = _structure("keep_tower_w")
	ok(tower != null, "教学关有西边的了望塔")
	var guards := _guards_of("orc_main")
	eq(guards.size(), 16, "主堡有 16 个守军")
	var near := []
	var far := []
	for u in guards:
		if u.global_position.distance_to(tower.center()) <= 420.0:
			near.append(u)
		else:
			far.append(u)
	ok(near.size() >= 4 and far.size() >= 1, "有的在援护圈里、有的在圈外（%d / %d）" % [near.size(), far.size()])
	hero.global_position = tower.center() + Vector2(-230.0, 0.0)
	tower.take_damage(20.0, hero, "spell", true)
	ok(await wait_until(func() -> bool: return _targeting(near, hero), 30), "打了望塔（不是驻军的来源建筑），援护圈里的主堡守军都来")
	ok(_none_targeting(far, hero), "援护圈外的守军不来")


func test_a_guard_taken_off_the_attacker_goes_home_and_can_be_called_again() -> void:
	var game = await _open_game()
	var hero = _prepare_hero()
	var guards := _guards_of("mid_post")
	var u = guards[0]
	var slot: Dictionary = _slots("mid_post")[0]
	hero.global_position = _post().center() + Vector2(-230.0, 0.0)
	_post().take_damage(20.0, hero, "spell", true)
	ok(await wait_until(func() -> bool: return _targeting(guards, hero), 30), "打了前哨，守军出来")
	# 另一道命令把一个守军叫走了（它不再以英雄为目标）：算它放弃，回家去。
	# 记录不能留着，不然下一次呼叫会被"它还在追"挡掉
	u.issue_move(u.global_position + Vector2(0.0, -60.0))
	ok(await wait_until(func() -> bool: return _controller()._defending.has(u) \
			and String(_controller()._defending[u]["phase"]) == "return", 5), "守军不再打攻击者了：改成回家")
	ok(await wait_until(func() -> bool: return not _controller()._defending.has(u), 480), "回了家，记录划掉")
	near(u.guard_pos.distance_to(_home_of(slot)), 0.0, 0.5, "到家以后站岗点对齐槽位")
	eq(guards[1].attack_target, hero, "另一个守军照旧在追英雄")
	_post().take_damage(20.0, hero, "spell", true)
	ok(await wait_until(func() -> bool: return u.attack_target == hero, 30), "记录划掉了，下一次呼叫还叫得动它")


func test_a_guard_killed_while_defending_is_forgotten() -> void:
	var game = await _open_game()
	var hero = _prepare_hero()
	var guards := _guards_of("mid_post")
	hero.global_position = _post().center() + Vector2(-230.0, 0.0)
	_post().take_damage(20.0, hero, "spell", true)
	ok(await wait_until(func() -> bool: return _targeting(guards, hero), 30), "打了前哨，守军出来")
	eq(_controller()._defending.size(), 4, "四个守军都有援护记录")
	guards[0].take_damage(99999.0, hero, "spell", true)
	ok(await wait_until(func() -> bool: return is_instance_valid(guards[0]) \
			and not _controller()._defending.has(guards[0]), 10), "死掉的那个守军：记录划掉了")
	eq(_controller()._defending.size(), 3, "只剩另外三个守军的记录")


func test_call_radius_is_read_when_used() -> void:
	var game = await _open_game()
	var hero = _prepare_hero()
	var guards := _guards_of("mid_post")
	hero.global_position = _post().center() + Vector2(-230.0, 0.0)
	_old_call_px = DataRegistry.constants["garrison"]["call_px"]
	near(float(_old_call_px), 420.0, 0.001, "数据表里的援护半径是 420")
	DataRegistry.constants["garrison"]["call_px"] = 150.0
	_post().take_damage(20.0, hero, "spell", true)
	await seconds(1.0)
	for u in guards:
		eq(u.attack_target, null, "援护半径调成 150：英雄在 230 像素处打，守军不出来")
	DataRegistry.constants["garrison"]["call_px"] = 420.0
	_post().take_damage(20.0, hero, "spell", true)
	ok(await wait_until(func() -> bool: return _targeting(guards, hero), 30), "改回 420 再打，守军就出来（不用重开）")


func test_guards_do_not_go_home_when_their_post_is_destroyed() -> void:
	var game = await _open_game()
	var hero = _prepare_hero()
	var guards := _guards_of("mid_post")
	hero.global_position = _post().center() + Vector2(-230.0, 0.0)
	_post().take_damage(20.0, hero, "spell", true)
	ok(await wait_until(func() -> bool: return _targeting(guards, hero), 30), "守军出来追英雄")
	var before := []
	for u in guards:
		before.append(u.global_position.distance_to(_controller().main_retreat_point()))
	_post().take_damage(99999.0, hero, "spell", true)
	ok(not is_instance_valid(_post()) or _post().dead, "前哨被拆了")
	for i in guards.size():
		var u = guards[i]
		ok(not _controller()._defending.has(u), "%s 的援护记录划掉了" % u.stats.key)
		near(u.move_dest.distance_to(_controller().main_retreat_point()), 0.0, 0.5, "%s 接到的是撤往主堡的命令" % u.stats.key)
	await seconds(2.0)
	for i in guards.size():
		var u = guards[i]
		ok(u.global_position.distance_to(_controller().main_retreat_point()) < float(before[i]) - 20.0, "%s 在往主堡走，没被叫回废墟" % u.stats.key)


func test_loading_a_save_brings_displaced_guards_home() -> void:
	var game = await _open_game()
	var hero = _prepare_hero()
	var guards := _guards_of("mid_post")
	hero.global_position = _post().center() + Vector2(-230.0, 0.0)
	_post().take_damage(20.0, hero, "spell", true)
	ok(await wait_until(func() -> bool: return _targeting(guards, hero), 30), "守军出来追英雄")
	# 近战的步兵要走到英雄跟前，会离开站岗点；猎头者是远程的，站在站岗点上就打得到，不动
	ok(await wait_until(func() -> bool:
		for slot in _slots("mid_post"):
			var u = slot["unit"]
			if u != null and is_instance_valid(u) and u.global_position.distance_to(_home_of(slot)) > 120.0:
				return true
		return false, 300), "至少一个守军离开了站岗点")
	var displaced := {}
	for slot in _slots("mid_post"):
		var u = slot["unit"]
		if u != null and is_instance_valid(u):
			displaced[int(u.spawn_index)] = u.global_position.distance_to(_home_of(slot)) > 48.0
	var state: Dictionary = LevelSaveScript.new().capture(game)
	ok(LevelSaveScript.write(LEVEL, state, "manual"), "档写到本地了")
	game = await _open_game(state)
	game.hero.set_physics_process(false)
	# 等到守军到家、援护记录划掉（站岗点是在划记录的同一拍对齐槽位的）再查
	ok(await wait_until(func() -> bool: return _all_home("mid_post") and _controller()._defending.is_empty(), 480), \
		"读档以后守军都回到了各自的槽位")
	var went_home := 0
	for slot in _slots("mid_post"):
		var u = slot["unit"]
		if u == null or not is_instance_valid(u):
			continue
		if bool(displaced.get(int(u.spawn_index), false)):
			went_home += 1
			near(u.guard_pos.distance_to(_home_of(slot)), 0.0, 0.5, "离开过站岗点的守军：读档以后的站岗点是槽位")
		else:
			near(u.guard_pos.distance_to(_home_of(slot)), 0.0, 48.0, "没离开过的守军：站岗点照旧在脚下附近")
	ok(went_home >= 1, "确实有守卫是离岗以后被叫回去的")
	eq(_controller()._defending.size(), 0, "读档以后没有留下援护记录")
