extends "res://tests/support/test_case.gd"
## V3-20 验收（守卫回巢不回血）：回巢后保留剩下的血量、待命不回血、再进来带着残血接着打、
## 分几次进出能磨掉守卫、读档不替守卫回血。
## 前三条在空白地图上只让一个守卫动；最后一条开标准关，走真正的存档读档。

const LevelSaveScript := preload("res://scripts/systems/level_save.gd")

const MAP := Rect2(0, 0, 1600, 1600)
const CAMP_POS := Vector2(800, 800)
## 轻型营地：营地圈 112，追击边界 272
const INSIDE := Vector2(-220, 0)    # 营地圈外、追击边界内：从这儿打，守卫会来
const OUTSIDE := Vector2(-330, 0)   # 追击边界外：到这儿守卫就回巢
const ARENA := Vector2(0, -80)      # 营地圈内：走到这儿守卫主动来打

const LEVEL := "standard"
const SEED := 41
const TEST_DIR := "user://test_v3_20_save/"

var ally: PlayerState
var enemy: PlayerState
var game_inst = null
var _save_path: String = ""
var _old_dir: String = ""


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 93
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)


func teardown() -> void:
	super.teardown()
	_close_game()
	if _save_path != "":
		SaveData.file_path = _save_path
		SaveData.load_data()
	if _old_dir != "":
		LevelSaveScript.erase(LEVEL)
		LevelSaveScript.dir = _old_dir


## 轻型营地只让第一个守卫动；英雄站着不还手，血厚到打不死
func _one_guard_fight() -> Dictionary:
	var camp = World.spawn_camp("camp_normal_light", CAMP_POS)
	var guard = camp.guards[0]
	for g in camp.guards:
		if g != guard:
			g.set_physics_process(false)
	var hero = World.spawn_unit("hu_archmage", ally, CAMP_POS + OUTSIDE)
	hero.set_physics_process(false)
	hero.modifiers.add_modifier("test", "max_hp", 3000.0)
	hero.hp = hero.max_hp()
	await frames(2)
	return {"camp": camp, "guard": guard, "hero": hero}


## 英雄在追击边界内打守卫一下，等守卫真的离开站岗点来追，再退到边界外让它回巢。
## 返回实际打掉多少血。守卫挨这一下就死了的话，直接返回
func _pull_back(guard, hero, amount: float) -> float:
	hero.global_position = CAMP_POS + INSIDE
	var before: float = guard.hp
	guard.take_damage(amount, hero, "spell", true)
	var dealt: float = before - guard.hp
	if guard.dead:
		return dealt
	ok(await wait_until(func() -> bool: return guard.camp_guard_combat, 30), "边界内挨了打，守卫进入交战")
	ok(await wait_until(func() -> bool: return guard.global_position.distance_to(guard.guard_pos) > 60.0, 120), "守卫离开站岗点来追")
	hero.global_position = CAMP_POS + OUTSIDE
	ok(await wait_until(func() -> bool: return guard.camp_guard_returning, 30), "英雄出了追击边界，守卫回巢")
	ok(await wait_until(func() -> bool: return not guard.camp_guard_returning, 240), "守卫走回了站岗点")
	return dealt


func test_guard_keeps_its_damage_after_returning() -> void:
	var fight := await _one_guard_fight()
	var guard = fight["guard"]
	var hero = fight["hero"]
	var top: float = guard.max_hp()
	# 追击边界外：打不掉
	guard.take_damage(60.0, hero, "spell", true)
	near(guard.hp, top, 0.001, "追击边界外打不掉守卫血")
	# 营地圈外、追击边界内：打得掉，守卫来追
	hero.global_position = CAMP_POS + INSIDE
	guard.take_damage(60.0, hero, "spell", true)
	ok(guard.hp < top - 0.01, "追击边界内实际受击")
	var after_hit: float = guard.hp
	ok(await wait_until(func() -> bool: return guard.camp_guard_combat, 30), "守卫进入交战")
	ok(await wait_until(func() -> bool: return guard.global_position.distance_to(guard.guard_pos) > 60.0, 120), "守卫离开站岗点来追")
	# 英雄退出边界：回巢。途中英雄回到边界内再打一下，不掉血
	hero.global_position = CAMP_POS + OUTSIDE
	ok(await wait_until(func() -> bool: return guard.camp_guard_returning, 30), "英雄出了追击边界，守卫回巢")
	hero.global_position = CAMP_POS + INSIDE
	guard.take_damage(60.0, hero, "spell", true)
	near(guard.hp, after_hit, 0.001, "回巢途中免伤")
	hero.global_position = CAMP_POS + OUTSIDE
	ok(await wait_until(func() -> bool: return not guard.camp_guard_returning, 240), "守卫走回了站岗点")
	near(guard.hp, after_hit, 0.001, "回巢以后保留剩下的血量，不回满")
	ok(guard.hp < top - 0.01, "回到站岗点的守卫还是残血")


func test_guard_does_not_heal_while_idle_and_fights_again_with_the_same_hp() -> void:
	var fight := await _one_guard_fight()
	var guard = fight["guard"]
	var hero = fight["hero"]
	var top: float = guard.max_hp()
	await _pull_back(guard, hero, 60.0)
	var after: float = guard.hp
	ok(not guard.dead and after < top - 0.01, "守卫带着残血回到了站岗点")
	await seconds(3.0)
	near(guard.hp, after, 0.001, "待命 3 秒，血量一点没涨")
	# 英雄走进营地圈：守卫带着残血接着打
	hero.global_position = CAMP_POS + ARENA
	ok(await wait_until(func() -> bool: return guard.attack_target == hero, 30), "英雄走进营地圈，守卫接着打")
	near(guard.hp, after, 0.001, "接着打的守卫还是那个血量")
	ok(not guard.camp_guard_returning, "守卫在打，不在回巢")


func test_a_guard_can_be_chipped_down_across_visits() -> void:
	var fight := await _one_guard_fight()
	var camp = fight["camp"]
	var guard = fight["guard"]
	var hero = fight["hero"]
	var top: float = guard.max_hp()
	var alive_before: int = camp.alive_guard_count()
	var xp_before: float = hero.xp
	var dealt_total := 0.0
	var visits := 0
	while is_instance_valid(guard) and not guard.dead and visits < 12:
		dealt_total += await _pull_back(guard, hero, 40.0)
		visits += 1
		if is_instance_valid(guard) and not guard.dead:
			await seconds(1.0)
			near(guard.hp, top - dealt_total, 0.001, "第 %d 次回巢以后等 1 秒，血量没变" % visits)
	ok(visits >= 2, "分了好几次才磨掉（实际 %d 次）" % visits)
	ok(not is_instance_valid(guard) or guard.dead, "最后一次守卫死了")
	near(dealt_total, top, 0.01, "几次加起来正好是它的血上限")
	eq(camp.alive_guard_count(), alive_before - 1, "营地少了一个活守卫")
	ok(not camp.is_captured, "另一个守卫还在，营地没被清")
	ok(hero.xp > xp_before, "击杀经验归了英雄")


# ---------------------------------------------------------------------------
# 标准关：存档读档
# ---------------------------------------------------------------------------

func _close_game() -> void:
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
		World.reset()
	game_inst = null


func _open_game(saved_state: Dictionary = {}):
	_close_game()
	game_inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game_inst.level_key = LEVEL
	game_inst.round_seed_override = SEED
	game_inst.saved_state = saved_state
	tree.root.add_child(game_inst)
	await frames(3)
	return game_inst


## 在关卡里按实例 ID 找据点
func _camp_of(instance_id: String):
	for camp in World.camps:
		if is_instance_valid(camp) and String(camp.camp_instance_id) == instance_id:
			return camp
	return null


func test_loading_a_save_keeps_guard_damage() -> void:
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	PathGrid.setup(Rect2(0, 0, 2560, 1920))
	World.rng.seed = SEED
	_save_path = SaveData.file_path
	SaveData.file_path = "user://test_v3_20_meta_save.json"
	SaveData.reset()
	_old_dir = LevelSaveScript.dir
	LevelSaveScript.dir = TEST_DIR
	DirAccess.make_dir_recursive_absolute(TEST_DIR)
	LevelSaveScript.erase(LEVEL)
	var game = await _open_game()
	var camp = _camp_of("std_near")
	ok(camp != null, "标准关里有 std_near 这个据点")
	if camp == null:
		return
	var guard = camp.guards[0]
	var index := int(guard.camp_guard_index)
	game.hero.set_physics_process(false)
	# 英雄站到追击边界内打一下，守卫来追；英雄退出边界，守卫回巢
	game.hero.global_position = camp.global_position + Vector2(-float(camp.leash_radius) * 0.8, 0)
	var before: float = guard.hp
	guard.take_damage(60.0, game.hero, "spell", true)
	ok(guard.hp < before - 0.01, "追击边界内实际受击")
	ok(await wait_until(func() -> bool: return guard.global_position.distance_to(guard.guard_pos) > 60.0, 120), "守卫离开站岗点来追")
	game.hero.global_position = camp.global_position + Vector2(-float(camp.leash_radius) * 1.3, 0)
	ok(await wait_until(func() -> bool: return guard.camp_guard_returning, 30), "英雄出了追击边界，守卫回巢")
	ok(await wait_until(func() -> bool: return not guard.camp_guard_returning, 240), "守卫走回了站岗点")
	var saved_hp: float = guard.hp
	ok(saved_hp < guard.max_hp() - 0.01, "存档的时候守卫是残血")
	var state: Dictionary = LevelSaveScript.new().capture(game)
	ok(LevelSaveScript.write(LEVEL, state, "manual"), "档写到本地了")
	game = await _open_game(state)
	game.hero.set_physics_process(false)
	camp = _camp_of("std_near")
	var restored = null
	for g in camp.guards:
		if is_instance_valid(g) and int(g.camp_guard_index) == index:
			restored = g
	ok(restored != null, "读档以后那个守卫还在")
	if restored == null:
		return
	near(restored.hp, saved_hp, 0.001, "读档以后守卫的血量和存的时候一样，没有回满")
	await seconds(2.0)
	near(restored.hp, saved_hp, 0.001, "读档 2 秒以后血量也没变")
