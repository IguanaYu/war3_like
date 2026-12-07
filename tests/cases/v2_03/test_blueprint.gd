extends "res://tests/support/test_case.gd"

const AllyBlueprints := preload("res://scripts/systems/ally_blueprints.gd")
const FactionAIScript := preload("res://scripts/ai/faction_ai.gd")
const LevelBuilder := preload("res://scripts/systems/level_builder.gd")
const MAIN := preload("res://scenes/main.tscn")
const MAP := Rect2(0, 0, 1600, 1600)
const SITE := Rect2i(14, 44, 2, 2)
const IDS: Array[String] = ["kobold_barracks", "armory", "hero_workshop", "recruiting_post", "field_infirmary", "siege_workshop"]

var ally: PlayerState
var enemy: PlayerState
var ally_ai: FactionAIScript
var hero
var blueprint: AllyBlueprints
var game: GameMock
var actual_game: Node
var reports: Array[Dictionary] = []


class GameMock extends Node:
	var ally: PlayerState
	var hero: Node
	var level := {"key": "tutorial"}
	var ended := false

	func ally_player() -> PlayerState:
		return ally


class MockCamp extends RefCounted:
	var camp_instance_id: String
	var blueprint_pool: Array[String] = []
	var captured_by: PlayerState
	var name_cn := "测试营地"
	var global_position := Vector2(800, 800)


func setup() -> void:
	World.reset()
	GameClock.reset()
	World.map_rect = MAP
	PathGrid.setup(MAP)
	World.rng.seed = 17
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	var hall := World.spawn_building("hu_town_hall", ally, Rect2i(10, 10, 4, 4), 1.0)
	ally_ai = FactionAIScript.new()
	ally_ai.configure("human")
	ally_ai.player = ally
	ally_ai.hall = hall
	ally_ai.rally_point = Vector2(1000, 400)
	hall.rally_point = ally_ai.rally_point
	World.add_level_node(ally_ai)
	ally_ai.set_physics_process(false)
	hero = World.spawn_unit("hu_archmage", ally, Vector2(700, 1200))
	game = GameMock.new()
	tree.root.add_child(game)
	game.ally = ally
	game.hero = hero
	reports.clear()
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void: reports.append(payload))
	_new_blueprint(42)


func teardown() -> void:
	super.teardown()
	if is_instance_valid(actual_game):
		actual_game.free()
	actual_game = null
	if is_instance_valid(game):
		game.free()
	game = null
	blueprint = null
	World.reset()


func _new_blueprint(seed: int) -> void:
	if is_instance_valid(blueprint):
		blueprint.free()
	blueprint = AllyBlueprints.new()
	game.add_child(blueprint)
	blueprint.configure(game, ally_ai, [SITE], seed)


func _grant(camp_id: String = "camp_a", team: int = 0, pool: Array[String] = IDS) -> void:
	var camp := MockCamp.new()
	camp.camp_instance_id = camp_id
	camp.blueprint_pool = pool
	if team == World.TEAM_ALLY:
		camp.captured_by = ally
	elif team == World.TEAM_ENEMY:
		camp.captured_by = enemy
	EventBus.camp_captured.emit(camp)


func _choose(id: String) -> void:
	for seed in 32:
		_new_blueprint(seed)
		_grant()
		if blueprint.current_offer().get("options", []).has(id):
			ok(blueprint.choose("camp_a", id), "合法方案确认成功")
			return
	fail("%s 从未出现在抽签" % id)


func _building(id: String):
	var key := String(DataRegistry.get_blueprint(id).get("building_key", ""))
	for building in World.buildings_of(ally):
		if building.stats.key == key:
			return building
	return null


func _start(id: String):
	World.spawn_worker("hu_peasant", ally, Vector2(410, 1440))
	_choose(id)
	ok(await wait_until(func() -> bool: return _building(id) != null, 40), "工人分配后建立真实工地")
	return _building(id)


func _complete(id: String):
	var building = await _start(id)
	if is_instance_valid(building):
		building.add_build_progress(18.0)
		ok(building.is_constructed, "完成信号来自真实建筑")
	return building


func test_qualification_draw_is_unique_stable_and_private() -> void:
	var state_before := World.rng.state
	_grant("empty", World.TEAM_ALLY, [])
	_grant("enemy", World.TEAM_ENEMY)
	_grant("no_owner", World.TEAM_NEUTRAL)
	eq(blueprint.pending_count(), 0, "无池与非友军不发资格")
	_grant()
	_grant()
	eq(blueprint.pending_count(), 1, "同一营地只发一次")
	var expected: Array = blueprint.current_offer()["options"]
	var returned := blueprint.current_offer()
	returned["options"].clear()
	eq(blueprint.current_offer()["options"], expected, "查询返回副本")
	_new_blueprint(42)
	_grant()
	eq(blueprint.current_offer()["options"], expected, "固定种子、关卡、营地得到同一顺序")
	var seen := {}
	var orders := {}
	for seed in 32:
		_new_blueprint(seed)
		_grant()
		var options: Array = blueprint.current_offer()["options"]
		var unique := {}
		for key in options:
			unique[key] = true
			seen[key] = true
		eq(unique.size(), 3, "每次均有三个不同方案")
		orders[str(options)] = true
	eq(seen.size(), 6, "各固定种子覆盖了全部六种")
	ok(orders.size() > 1, "不同种子有变化")
	eq(World.rng.state, state_before, "不改变战斗随机数")


func test_wait_build_pause_and_reassign_worker() -> void:
	_choose("armory")
	eq(blueprint.active_effects()[0]["phase"], "WAITING_WORKER", "选择后记录等待")
	eq(blueprint.active_effects()[0]["progress"], 0.0, "没工人时进度为零")
	ok(not blueprint.choose("camp_a", "armory"), "双击不能重复确认")
	await seconds(3.0)
	eq(_building("armory"), null, "没有可达工人就不建工地")
	var worker := World.spawn_worker("hu_peasant", ally, Vector2(410, 1440))
	ok(await wait_until(func() -> bool: return _building("armory") != null, 40), "工人到场路径启动")
	var building = _building("armory")
	if not is_instance_valid(building):
		return
	eq(building.cells, SITE, "建筑落在预留地")
	eq(ally.gold, 5000, "不扣金")
	eq(ally.lumber, 5000, "不扣木")
	ok(await wait_until(func() -> bool: return building.progress >= 0.4, 600), "工人实际走到地块并施工")
	var paused_progress: float = building.progress
	tree.paused = true
	await frames(20)
	tree.paused = false
	near(building.progress, paused_progress, 0.001, "暂停期间施工冻结")
	worker.die(null)
	var progress: float = building.progress
	await seconds(1.0)
	near(building.progress, progress, 0.001, "死后保持进度")
	World.spawn_worker("hu_peasant", ally, Vector2(410, 1440))
	ally_ai._tick_workers()
	ok(await wait_until(func() -> bool: return building.is_constructed, 760), "新工人从原进度续建")
	eq(blueprint.get_building_detail(building)["phase"], "ACTIVE", "效果只在完工后生效")


func test_discarded_site_unblocks_queued_camp() -> void:
	var building = await _start("armory")
	if not is_instance_valid(building):
		return
	_grant("camp_b")
	eq(blueprint.pending_count(), 1, "第二个营地排队")
	eq(blueprint.current_offer(), {}, "地块占用时先等待")
	building.destroy(null)
	eq(blueprint.current_offer().get("camp_instance_id"), "camp_b", "拆除工地立即释放地块")
	ok(not blueprint.choose("camp_a", "armory"), "旧营地不能再次确认")
	game.ended = true
	var offered: Array = blueprint.current_offer()["options"]
	ok(not blueprint.choose("camp_b", offered[0]), "结算后不接收旧按钮确认")
	blueprint.finish_match()
	eq(blueprint.current_offer(), {}, "结算清除待选")


func test_kobold_batches_cap_and_demolition() -> void:
	var building = await _complete("kobold_barracks")
	if not is_instance_valid(building):
		return
	var detail := blueprint.get_building_detail(building)
	eq(detail["reinforcement_alive"], 2, "完工即出两名")
	near(detail["reinforcement_remaining"], 50.0, 0.05, "首批之后等待50秒")
	var finished := reports.filter(func(row: Dictionary) -> bool: return row["kind"] == "blueprint_completed")
	eq(finished.size(), 1, "只记一条完工")
	eq(finished[0]["lines"][0].get("delta"), 2.0, "首批计入完工")
	var before_food := ally.food_used
	var next: float = blueprint._kobold_next_spawn_at
	GameClock.now = next
	blueprint._physics_process(0.0)
	eq(blueprint.get_building_detail(building)["reinforcement_alive"], 4, "第二批达到四名")
	eq(ally.food_used, before_food, "援军不占人口")
	blueprint._kobolds[0].die(null)
	GameClock.now = blueprint._kobold_next_spawn_at
	blueprint._physics_process(0.0)
	eq(blueprint.get_building_detail(building)["reinforcement_alive"], 4, "只补一个空位")
	building.destroy(null)
	GameClock.now += 100.0
	blueprint._physics_process(0.0)
	eq(World.alive_units_of(ally).filter(func(unit: Node) -> bool: return unit.stats.key == "ally_kobold").size(),
		4, "已出场保留、拆除后停发")


func test_armory_applies_existing_and_new_units_then_removes_only_its_source() -> void:
	var soldier = World.spawn_unit("hu_footman", ally, Vector2(500, 500))
	var base_attack: float = soldier.modifiers.get_value("attack_damage")
	var base_armor: float = soldier.get_armor()
	var building = await _complete("armory")
	if not is_instance_valid(building):
		return
	near(soldier.modifiers.get_value("attack_damage"), base_attack + 2.0, 0.001, "现役攻击")
	near(soldier.get_armor(), base_armor + 1.0, 0.001, "现役护甲")
	var new_soldier = World.spawn_unit("hu_rifleman", ally, Vector2(620, 500))
	eq(blueprint.get_unit_effects(new_soldier).size(), 1, "生成后的真实详情")
	ok(new_soldier.modifiers.has_modifier("blueprint_armory", "attack_damage"), "后续火枪手获加成")
	soldier.modifiers.add_modifier("another", "attack_damage", 3.0)
	building.destroy(null)
	near(soldier.modifiers.get_value("attack_damage"), base_attack + 3.0, 0.001, "只移除本来源")


func test_hero_charm_applies_hp_once() -> void:
	hero.hp = 300.0
	var before: float = hero.max_hp()
	var building = await _complete("hero_workshop")
	if not is_instance_valid(building):
		return
	near(hero.max_hp(), before + 100.0, 0.001, "真实完工增加100血上限")
	near(hero.hp, 400.0, 0.001, "保留缺血额")
	building.completed.emit(building)
	near(hero.hp, 400.0, 0.001, "重复完工不额外补血")
	building.destroy(null)
	near(hero.max_hp(), before + 100.0, 0.001, "拆除后护符保留")


func test_training_preserves_inflight_progress() -> void:
	ally.food_cap = 50
	var barracks := World.spawn_building("hu_barracks", ally, Rect2i(20, 20, 3, 3), 1.0)
	barracks.set_physics_process(false)
	ok(barracks.queue_unit("hu_footman"), "实际列入训练队列")
	barracks._tick_production(8.0)
	var building = await _complete("recruiting_post")
	if not is_instance_valid(building):
		return
	near(barracks.train_progress(), 0.4, 0.001, "完工不清除训练进度")
	barracks._tick_production(9.9)
	ok(not barracks.queue.is_empty(), "略早于10秒时仍在训练")
	barracks._tick_production(0.12)
	ok(barracks.queue.is_empty(), "剩余12秒按1.2用10秒完成")
	building.destroy(null)
	eq(ally.ally_blueprint_training_rate, 1.0, "拆除后恢复训练速度")


func test_infirmary_checks_recent_combat_and_cap() -> void:
	var unit = World.spawn_unit("hu_footman", ally, Vector2(500, 500))
	var building = await _complete("field_infirmary")
	if not is_instance_valid(building):
		return
	unit.hp = unit.max_hp() * 0.5
	unit.note_combat()
	blueprint._physics_process(3.0)
	near(unit.hp, unit.max_hp() * 0.5, 0.001, "近期交战暂不回复")
	GameClock.now += 6.0
	blueprint._physics_process(3.0)
	near(unit.hp, unit.max_hp() * 0.56, 0.001, "脱战每秒恢复2%")
	blueprint._physics_process(20.0)
	near(unit.hp, unit.max_hp() * 0.75, 0.001, "最多到75%")


func test_siege_enters_real_damage_path() -> void:
	var foe := World.spawn_building("or_great_hall", enemy, Rect2i(40, 30, 4, 4), 1.0)
	var foot = World.spawn_unit("hu_footman", ally, Vector2(1250, 1000))
	foot.set_physics_process(false)
	foot.attack_target = foe
	World.rng.seed = 999
	var before: float = foe.hp
	foot._perform_attack()
	var baseline: float = before - foe.hp
	var rifle = World.spawn_unit("hu_rifleman", ally, Vector2(1120, 1000))
	rifle.set_physics_process(false)
	rifle.attack_target = foe
	World.rng.seed = 999
	before = foe.hp
	rifle._perform_attack()
	ok(await wait_until(func() -> bool: return foe.hp < before, 120), "普通远程弹道实际命中")
	var ranged_baseline: float = before - foe.hp
	var building = await _complete("siege_workshop")
	if not is_instance_valid(building):
		return
	World.rng.seed = 999
	before = foe.hp
	foot._perform_attack()
	near(before - foe.hp, baseline * 1.25, 0.001, "普攻实际扣血乘1.25")
	World.rng.seed = 999
	before = foe.hp
	rifle._perform_attack()
	near(foe.hp, before, 0.001, "飞行阶段尚未伤害")
	building.destroy(null)
	eq(ally.ally_blueprint_vs_building_mult, 1.0, "失去建筑恢复普通倍率")
	ok(await wait_until(func() -> bool: return foe.hp < before, 120), "拆楼后在途弹道仍实际命中")
	near(before - foe.hp, ranged_baseline * 1.25, 0.001, "弹道保留出手时倍率")


func test_actual_tutorial_picker_escape_reopens_same_options() -> void:
	game.free()
	game = null
	blueprint = null
	actual_game = MAIN.instantiate()
	actual_game.level_key = "tutorial"
	actual_game.round_seed_override = 42
	tree.root.add_child(actual_game)
	await frames(2)
	var camp
	for entry in World.camps:
		if entry.camp_instance_id == "tutorial_scouts":
			camp = entry
	if not is_instance_valid(camp):
		fail("找不到教学首营")
		return
	actual_game.hero.teleport_to(camp.global_position)
	for guard in camp.guards.duplicate():
		guard.take_damage(10000.0, actual_game.hero, "spell", true)
	var active = actual_game.blueprints
	var original: Dictionary = active.current_offer()
	eq(original.get("options", []).size(), 3, "真实清营触发三选")
	var hud = actual_game.hud
	ok(hud.blueprint_open_button.visible, "显示待选入口")
	ok(not hud.blueprint_picker.visible, "没有强制弹窗")
	hud.blueprint_open_button.pressed.emit()
	ok(hud.blueprint_picker.visible and hud.is_world_input_blocked(), "打开时阻断世界输入")
	var esc := InputEventAction.new()
	esc.action = "pause"
	esc.pressed = true
	tree.root.push_input(esc)
	await frames(1)
	ok(not hud.blueprint_picker.visible and not tree.paused, "Esc 仅收起面板")
	hud.blueprint_open_button.pressed.emit()
	eq(active.current_offer(), original, "重开与首次结果一致")
	var picker_button = hud.blueprint_picker.find_child("Select_" + original["options"][0], true, false)
	if not is_instance_valid(picker_button):
		fail("找不到方案按钮")
		return
	picker_button.pressed.emit()
	eq(active.pending_count(), 0, "真实按钮消耗一次资格")
	ok(not hud.blueprint_picker.visible and not hud.is_world_input_blocked(), "确认后恢复地图输入")


## 预留地的纯校验入口：错误里带关卡名和序号；教学关的正式地块能通过
func test_blueprint_slot_validation_names_level_and_index() -> void:
	var level := {"key": "probe", "ally_blueprint_slots": [[14, 44, 2, 2]]}
	eq(LevelBuilder.validate_blueprint_slots(level).size(), 0, "合法的预留地不报错")
	eq(LevelBuilder.valid_blueprint_slots(level), [Rect2i(14, 44, 2, 2)], "合法地块原样可用")
	level["ally_blueprint_slots"] = [[12, 12, 2, 2]]
	var blocked: PackedStringArray = LevelBuilder.validate_blueprint_slots(level)
	eq(blocked.size(), 1, "压到主基地的地块报错")
	ok(String(blocked[0]).contains("probe") and String(blocked[0]).contains("[0]"), "错误带关卡名和序号：%s" % str(blocked))
	# 出界、尺寸、格式、相交各一条
	level["ally_blueprint_slots"] = [[49, 44, 2, 2], [20, 44, 3, 2], [24, 44, 2], [30, 44, 2, 2], [31, 45, 2, 2]]
	var faulty: PackedStringArray = LevelBuilder.validate_blueprint_slots(level)
	eq(faulty.size(), 4, "出界、尺寸、格式、相交各报一条：%s" % str(faulty))
	level["ally_blueprint_slots"] = [[30, 44, 2, 2], [31, 45, 2, 2]]
	eq(LevelBuilder.validate_blueprint_slots(level).size(), 1, "相交时只报后面那块，先出现的保留")
	World.reset()
	var tutorial: Dictionary = LevelBuilder.build_level("tutorial")
	# V3-03 起预留地三关相同，都是 6 块（总览第 7 节）
	eq(tutorial["ally_blueprint_slots"].size(), 6, "教学关的 6 块正式预留地都通过校验")
	eq(tutorial["ally_blueprint_slots"][0], Rect2i(14, 44, 2, 2), "第一块还是原来那块")


func test_choose_rejects_unknown_option_and_commits_once() -> void:
	_grant()
	var offered: Array = blueprint.current_offer()["options"]
	var unknown := ""
	for id in IDS:
		if not offered.has(id):
			unknown = id
	ok(not blueprint.choose("camp_a", unknown), "三个选项之外的方案被拒绝")
	ok(not blueprint.choose("other_camp", offered[0]), "别的营地不能替它确认")
	eq(blueprint.pending_count(), 1, "被拒绝的确认不消耗资格")
	eq(blueprint.active_effects().size(), 0, "被拒绝的确认不留施工承诺")
	ok(blueprint.choose("camp_a", offered[0]), "合法确认")
	eq(blueprint.active_effects().size(), 1, "只产生一个施工承诺")
	eq(blueprint.pending_count(), 0, "资格已消耗")


func test_kobolds_do_not_use_army_cap_and_site_stays_reserved() -> void:
	var army_before: int = ally_ai._army_count()
	var building = await _complete("kobold_barracks")
	if not is_instance_valid(building):
		return
	eq(blueprint.get_building_detail(building)["reinforcement_alive"], 2, "完工派出两名狗头人")
	eq(ally_ai._army_count(), army_before, "狗头人不占常规养兵名额")
	World.spawn_unit("hu_footman", ally, Vector2(500, 500))
	eq(ally_ai._army_count(), army_before + 1, "普通战斗单位照常计数")
	var reserved := Rect2i(16, 10, 2, 2)
	ally_ai.set_blueprint_reserved_sites([reserved])
	ok(not ally_ai._site_ok(reserved, Vector2(560, 352)), "普通选址不占用预留地")
	ok(ally_ai._site_ok(Rect2i(20, 10, 2, 2), Vector2(672, 352)), "预留地之外照常可以选")


func test_training_rate_only_speeds_combat_units_and_leaves_research_alone() -> void:
	ally.food_cap = 80
	var hall := World.spawn_building("hu_town_hall", ally, Rect2i(30, 30, 4, 4), 1.0)
	hall.set_physics_process(false)
	var forge := World.spawn_building("hu_blacksmith", ally, Rect2i(40, 40, 3, 3), 1.0)
	forge.set_physics_process(false)
	ok(hall.queue_unit("hu_peasant"), "主基地训练农民")
	ok(forge.start_research("attack"), "铁匠铺研究攻击升级")
	var building = await _complete("recruiting_post")
	if not is_instance_valid(building):
		return
	hall._tick_production(8.0)
	near(hall.train_progress(), 8.0 / DataRegistry.get_unit("hu_peasant").build_time, 0.001, "农民训练速度不变")
	forge._tick_research(8.0)
	near(forge.research_progress(), 8.0 / float(DataRegistry.upgrade_level_info("attack", 1)["time"]), 0.001, "研究速度不变")


func test_armory_stacks_with_research_and_leaves_priest_alone() -> void:
	var soldier = World.spawn_unit("hu_footman", ally, Vector2(500, 500))
	var priest = World.spawn_unit("hu_priest", ally, Vector2(560, 500))
	var priest_attack: float = priest.modifiers.get_value("attack_damage")
	var priest_armor: float = priest.get_armor()
	var forge := World.spawn_building("hu_blacksmith", ally, Rect2i(40, 40, 3, 3), 1.0)
	forge.set_physics_process(false)
	var building = await _complete("armory")
	if not is_instance_valid(building):
		return
	near(priest.modifiers.get_value("attack_damage"), priest_attack, 0.001, "牧师攻击不变")
	near(priest.get_armor(), priest_armor, 0.001, "牧师护甲不变")
	var with_armory: float = soldier.modifiers.get_value("attack_damage")
	var with_armory_armor: float = soldier.get_armor()
	ok(forge.start_research("attack"), "铁匠铺研究攻击升级")
	forge._tick_research(1000.0)
	ok(forge.start_research("armor"), "铁匠铺研究护甲升级")
	forge._tick_research(1000.0)
	var researched: float = soldier.modifiers.get_value("attack_damage")
	var researched_armor: float = soldier.get_armor()
	ok(researched > with_armory and researched_armor > with_armory_armor, "研究在军械加成之上继续叠加")
	building.destroy(null)
	near(soldier.modifiers.get_value("attack_damage"), researched - 2.0, 0.001, "拆掉军械只失去 +2 攻击")
	near(soldier.get_armor(), researched_armor - 1.0, 0.001, "拆掉军械只失去 +1 护甲")
	eq(ally.upgrade_level("attack"), 1, "付费的攻击研究保留")
	eq(ally.upgrade_level("armor"), 1, "付费的护甲研究保留")


func test_infirmary_only_heals_idle_fighters_up_to_cap() -> void:
	var unit = World.spawn_unit("hu_footman", ally, Vector2(500, 500))
	var worker = World.spawn_worker("hu_peasant", ally, Vector2(540, 500))
	var building = await _complete("field_infirmary")
	if not is_instance_valid(building):
		return
	unit.hp = unit.max_hp() * 0.5
	worker.hp = worker.max_hp() * 0.5
	hero.hp = 100.0
	var hero_hp: float = hero.hp
	blueprint._physics_process(3.0)
	near(unit.hp, unit.max_hp() * 0.56, 0.001, "脱战的战斗单位每秒回 2%")
	near(worker.hp, worker.max_hp() * 0.5, 0.001, "工人没有额外回复")
	near(hero.hp, hero_hp, 0.001, "英雄没有额外回复")
	unit.note_combat()
	blueprint._physics_process(3.0)
	near(unit.hp, unit.max_hp() * 0.56, 0.001, "刚交过战先不回")
	GameClock.now += 6.0
	unit.heal(unit.max_hp() * 0.9 - unit.hp)
	blueprint._physics_process(3.0)
	near(unit.hp, unit.max_hp() * 0.9, 0.001, "被治疗到 75% 以上后不再额外回，也不往下压")


func test_hero_charm_survives_death_and_saves_nothing() -> void:
	var real_path: String = SaveData.file_path
	SaveData.file_path = "user://test_blueprint_save.json"
	if FileAccess.file_exists(SaveData.file_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SaveData.file_path))
	var before_state: Dictionary = SaveData._snapshot()
	var before: float = hero.max_hp()
	hero.hp = 300.0
	hero.die(null)
	var building = await _complete("hero_workshop")
	SaveData.file_path = real_path
	if not is_instance_valid(building):
		return
	near(hero.max_hp(), before + 100.0, 0.001, "等待复活时完工照样加上限")
	ok(hero.dead, "完工不让英雄提前复活")
	eq(blueprint.get_unit_effects(hero).size(), 1, "只有一个装备来源")
	hero._respawn_left = 0.01
	await frames(3)
	ok(not hero.dead, "到点复活")
	near(hero.hp, hero.max_hp(), 0.001, "复活后满血，上限包含护符")
	eq(SaveData._snapshot(), before_state, "功勋、天赋、装备都没被改动")
	ok(not FileAccess.file_exists("user://test_blueprint_save.json"), "局外存档没有被写入")


func test_pause_freezes_build_progress_and_next_batch() -> void:
	var building = await _start("kobold_barracks")
	var reached: bool = await wait_until(func() -> bool: return is_instance_valid(building) and building.progress >= 0.2, 600)
	tree.paused = false
	ok(reached, "工人到场开始施工")
	if not is_instance_valid(building):
		return
	var progress: float = building.progress
	tree.paused = true
	await seconds(5.0)
	tree.paused = false
	near(building.progress, progress, 0.001, "暂停期间实际工期不推进")
	building.add_build_progress(18.0)
	var remaining: float = blueprint._kobold_next_spawn_at - GameClock.now
	near(remaining, 50.0, 0.05, "首批之后排下一批")
	tree.paused = true
	await seconds(5.0)
	tree.paused = false
	near(blueprint._kobold_next_spawn_at - GameClock.now, remaining, 0.001, "暂停期间下一批倒计时不推进")


## 退出旧关卡、同帧开新关卡：营地事件只有新关卡响应；结算后点旧面板的按钮不会施工
func test_same_frame_reopen_and_ended_game_ignore_stale_input() -> void:
	game.free()
	game = null
	blueprint = null
	var stale = MAIN.instantiate()
	stale.level_key = "tutorial"
	tree.root.add_child(stale)
	await frames(2)
	actual_game = MAIN.instantiate()
	actual_game.level_key = "tutorial"
	actual_game.round_seed_override = 42
	stale.free()
	tree.root.add_child(actual_game)
	await frames(2)
	var reports_before := reports.size()
	_clear_tutorial_camp()
	eq(actual_game.blueprints.pending_count(), 1, "新开的关卡登记一次资格")
	var earned := 0
	for row in reports.slice(reports_before):
		if row["kind"] == "blueprint_earned":
			earned += 1
	eq(earned, 1, "营地事件只有新关卡响应")
	var hud = actual_game.hud
	hud.set_build_picker_open(true)
	ok(hud.blueprint_picker.visible, "打开选择面板")
	var option: String = actual_game.blueprints.current_offer()["options"][0]
	var picker_button = hud.blueprint_picker.find_child("Select_" + option, true, false)
	ok(is_instance_valid(picker_button), "找到方案按钮")
	actual_game._end("victory")
	ok(not hud.blueprint_picker.visible, "结算收起弹窗")
	if is_instance_valid(picker_button):
		picker_button.pressed.emit()
	await frames(2)
	eq(actual_game.blueprints.active_effects().size(), 0, "结算后旧按钮不产生施工承诺")
	ok(PathGrid.is_rect_free(Rect2i(14, 44, 2, 2)), "预留地上没有落下工地")


func _clear_tutorial_camp() -> void:
	for camp in World.camps:
		if camp.camp_instance_id == "tutorial_scouts":
			actual_game.hero.teleport_to(camp.global_position)
			for guard in camp.guards.duplicate():
				guard.take_damage(10000.0, actual_game.hero, "spell", true)
			return

