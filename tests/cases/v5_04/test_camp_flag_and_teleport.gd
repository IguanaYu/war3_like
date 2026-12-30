extends "res://tests/support/test_case.gd"
## V5-04：营地旗帜（己方清掉的据点中心的一座标记建筑，群体传送的落点）和群体传送名下的三张联动卡。
##   风雪随行（落地免费放一轮伤害翻倍的暴风雪）、时间扭曲（传送后几秒暴风雪和召唤水元素不看冷却）、
##   天涯咫尺（可以落在地图上任意位置）。
##   都在 2400×1600 的空图上做：真英雄、真的技能卡系统、假关卡（照 v5_03 的办法）；读档那一条开标准关。
##   英雄 6 级（群体传送要 6 级才能学），在 (500, 800)。大法师的技能序号：Q 暴风雪 0、W 召唤水元素 1、R 群体传送 3。
##   据点是轻营（2 个豺狼人斥候，追击边界 272），在 (1200, 944)（格子中心）。守卫只在追击边界以内吃伤害，
##   清营的人要先站过去。

const SkillUpgradesScript := preload("res://scripts/systems/skill_upgrades.gd")
const HeroCommandScript := preload("res://scripts/systems/hero_command.gd")
const ArmyBrainScript := preload("res://scripts/ai/army_brain.gd")
const LevelSaveScript := preload("res://scripts/systems/level_save.gd")
const EffectScript := preload("res://scripts/fx/effect.gd")

const MAP := Rect2(0, 0, 2400, 1600)
const TEST_SAVE := "user://test_v5_04_camp_flag_save.json"
const TEST_DIR := "user://test_v5_04_level/"
const LEVEL := "standard"
const LEVEL_SEED := 41
const BLIZZARD := 0
const WATER := 1
const TELEPORT := 3
const HERO_POS := Vector2(500, 800)
const CAMP_POS := Vector2(1200, 944)      # 格子中心（32 的倍数 + 16）
const CAMP_KEY := "camp_normal_light"
const OPEN_POINT := Vector2(1600, 1200)   # 一块空地：天涯咫尺落在它这儿
const LANDING_MULT := "skill_upgrades.cards.teleport_blizzard.mods.mass_teleport.landing_blizzard.damage_mult"
const WARP_SECONDS := "skill_upgrades.cards.teleport_warp.mods.mass_teleport.warp_window.seconds"
const FLAG_PICK_RADIUS := 72.0

var ally: PlayerState
var enemy: PlayerState
var _tuning
var _registry
var _save_path: String
var _old_dir: String
var _card_nodes: Array = []        # 本测试建的技能卡系统和假 game，teardown 释放
var _commands: Array = []          # 本测试建的指令脚本，teardown 释放
var _completed: Array = []         # World.building_completed 发出来的建筑
var _died: Array = []              # World.unit_died 发出来的单位
var _alerts: Array = []            # EventBus.alert 发出来的提示
var game_inst = null               # 开着的整关（只有读档那几条用）


## 技能卡系统把效果登记在 game.hero 上；不开整关时用一个只带 hero 的假 game
class FakeGame extends Node:
	var hero = null
	var talents: Array = []

	func has_talent(key: String) -> bool:
		return talents.has(key)


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 64
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	_tuning = tree.root.get_node("Tuning")
	_registry = tree.root.get_node("DataRegistry")
	_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()
	_old_dir = LevelSaveScript.dir
	LevelSaveScript.dir = TEST_DIR
	_completed = []
	_died = []
	_alerts = []
	listen(World.building_completed, func(building: Node) -> void: _completed.append(building))
	listen(World.unit_died, func(unit, _killer) -> void: _died.append(unit))
	listen(EventBus.alert, func(message: String, _pos: Vector2) -> void: _alerts.append(message))


func teardown() -> void:
	super.teardown()
	_close_game()
	for node in _commands:
		if is_instance_valid(node):
			node.free()
	_commands = []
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
	LevelSaveScript.erase(LEVEL)
	LevelSaveScript.dir = _old_dir


# ---------------------------------------------------------------------------
# 公用的造法
# ---------------------------------------------------------------------------

## 造一个 6 级的大法师，等它进场，按顺序学几个技能（技能点补够）
func _hero(learn: Array, pos: Vector2 = HERO_POS):
	var hero = World.spawn_unit("hu_archmage", ally, pos)
	await frames(2)
	hero.level = 6
	hero.skill_points += learn.size()
	for index in learn:
		ok(hero.learn_skill(index), "学会技能 %d" % index)
	return hero


## 给英雄配一个技能卡系统（真的 grant 路径），返回它
func _cards(hero):
	var fake := FakeGame.new()
	fake.hero = hero
	var upgrades = SkillUpgradesScript.new()
	upgrades.configure(fake, 64)
	tree.root.add_child(fake)
	tree.root.add_child(upgrades)
	_card_nodes.append(fake)
	_card_nodes.append(upgrades)
	return upgrades


## 一座己方主基地，离英雄很远；群体传送的目标
func _hall():
	var hall = World.spawn_building("hu_town_hall", ally, Rect2i(60, 10, 4, 4), 1.0)
	await frames(2)
	return hall


## 一个敌方农民当靶子（240 血，不还手也不能动别人），站在 pos
func _target(pos: Vector2):
	var unit = World.spawn_unit("hu_peasant", enemy, pos)
	unit.teleport_to(pos)
	await frames(2)
	return unit


## 一个轻营
func _camp(pos: Vector2 = CAMP_POS):
	var camp = World.spawn_camp(CAMP_KEY, pos)
	await frames(2)
	return camp


## 把营地的守卫全部杀掉。守卫只在追击边界以内才吃伤害，killer 要先站过去
func _clear(camp, killer) -> void:
	for g in camp.guards.duplicate():
		if is_instance_valid(g) and not g.dead:
			g.take_damage(99999.0, killer, "spell", true)
	await frames(2)


## 英雄站到据点边上把它清掉（追击边界 272，站在正下方 120 处）
func _hero_clears(hero, camp) -> void:
	hero.teleport_to(camp.global_position + Vector2(0.0, 120.0))
	await frames(2)
	await _clear(camp, hero)


## 世界上的标记建筑（营地旗帜）
func _flags() -> Array:
	var result: Array = []
	for b in World.buildings:
		if is_instance_valid(b) and not b.dead and b.stats.is_marker:
			result.append(b)
	return result


## 那一面营地旗帜。不是正好一面就先记一条失败、返回 null（调用的地方要就此打住，不去取下标）
func _the_flag():
	var flags := _flags()
	if flags.size() != 1:
		fail("应该正好有一面营地旗帜，现在 %d 面" % flags.size())
		return null
	return flags[0]


func _living(hero) -> Array:
	var result: Array = []
	for s in hero.summons:
		if is_instance_valid(s) and not s.dead:
			result.append(s)
	return result


func _text_count(text: String) -> int:
	var count := 0
	for n in World.unit_root.get_children():
		if n.get_script() == EffectScript and int(n.get("kind")) == EffectScript.Kind.TEXT and String(n.get("text")) == text:
			count += 1
	return count


func _rarity_count(rarity: String) -> int:
	var count := 0
	for key in DataRegistry.skill_upgrades:
		if String(DataRegistry.skill_upgrades[key].get("rarity", "")) == rarity:
			count += 1
	return count


## 改一个卡上的数。假关卡里 main 不会听调数值的变化，调完要自己调一次 refresh_from_data()
func _tune(upgrades, path: String, value: float) -> void:
	var result: Dictionary = _tuning.set_value(path, value, false)
	ok(bool(result.get("ok", false)), "调数值 %s" % path)
	upgrades.refresh_from_data()


## 给英雄配一个指令脚本
func _command(hero):
	var command = HeroCommandScript.new()
	tree.root.add_child(command)
	command.bind_hero(hero)
	_commands.append(command)
	return command


## 英雄落地以后别自己跑去平砍靶子（索敌范围设成 0），量冰雨的伤害才准
func _calm(hero) -> void:
	hero.acquire_range = 0.0


# ---------------------------------------------------------------------------
# 卡和进池
# ---------------------------------------------------------------------------

## 三张卡的字段、卡数、营地旗帜的数据
func test_card_data() -> void:
	eq(DataRegistry.load_errors.size(), 0, "底表装载没有错误")
	var expect := {
		"teleport_blizzard": ["风雪随行", ["blizzard"]],
		"teleport_warp": ["时间扭曲", ["blizzard", "water_elemental"]],
		"teleport_anywhere": ["天涯咫尺", []],
	}
	for key in expect:
		var card: Dictionary = DataRegistry.skill_upgrades[key]
		eq(String(card.get("key", "")), key, "%s 的 key" % key)
		eq(String(card.get("name_cn", "")), String(expect[key][0]), "%s 的名字" % key)
		eq(String(card.get("skill", "")), "mass_teleport", "%s 归群体传送" % key)
		eq(String(card.get("rarity", "")), "gold", "%s 是金卡" % key)
		var required := DataRegistry.card_requires(card)
		var wanted: Array = expect[key][1]
		eq(required.size(), wanted.size(), "%s 的进池条件有几个技能" % key)
		for i in mini(required.size(), wanted.size()):
			eq(required[i], String(wanted[i]), "%s 的进池条件 %d" % [key, i])
		var desc := String(card.get("desc", ""))
		ok(not desc.is_empty() and desc.length() <= 40, "%s 的描述不超过 40 个字（现在 %d）" % [key, desc.length()])
	eq(DataRegistry.skill_upgrades.size(), 64, "大法师名下 64 张卡")
	eq(_rarity_count("white"), 20, "白卡 20 张")
	eq(_rarity_count("blue"), 24, "蓝卡 24 张")
	eq(_rarity_count("gold"), 20, "金卡 20 张")
	var teleport := 0
	for key in DataRegistry.skill_upgrades:
		if String(DataRegistry.skill_upgrades[key].get("skill", "")) == "mass_teleport":
			teleport += 1
	eq(teleport, 7, "群体传送 7 张")
	# 营地旗帜：标记建筑
	var flag: BuildingStats = DataRegistry.get_building("hu_camp_flag")
	eq(flag.name_cn, "营地旗帜", "名字")
	ok(flag.is_marker, "是标记建筑")
	eq(flag.size, Vector2i(1, 1), "1×1")
	eq(flag.provides_food, 0, "不提供人口")
	eq(flag.trains.size(), 0, "不训练")
	eq(flag.researches.size(), 0, "不研究")
	ok(not flag.is_main_hall and not flag.is_tower and not flag.is_depot, "不是主基地、塔、资源交付点")
	ok(not DataRegistry.get_building("hu_town_hall").is_marker, "普通建筑不是标记建筑")
	ok(not DataRegistry.get_building("or_v2_forward_post").is_marker, "中路前哨不是标记建筑")


## 进池条件是任选其一：只学群体传送时只有天涯咫尺；学了召唤水元素多出时间扭曲；学了暴风雪风雪随行也进来
func test_requires_any_of() -> void:
	var only_teleport = await _hero([TELEPORT])
	var upgrades = _cards(only_teleport)
	var pool: Array = upgrades._available_cards("mass_teleport")
	ok(pool.has("teleport_anywhere"), "只学群体传送：天涯咫尺进池")
	ok(not pool.has("teleport_warp"), "只学群体传送：时间扭曲不进池")
	ok(not pool.has("teleport_blizzard"), "只学群体传送：风雪随行不进池")
	ok(pool.has("teleport_save") and pool.has("teleport_far"), "原来四张照旧在池子里")

	var with_water = await _hero([WATER, TELEPORT], Vector2(700, 800))
	var upgrades2 = _cards(with_water)
	pool = upgrades2._available_cards("mass_teleport")
	ok(pool.has("teleport_anywhere") and pool.has("teleport_warp"), "学了召唤水元素：时间扭曲进池")
	ok(not pool.has("teleport_blizzard"), "学了召唤水元素：风雪随行还是要暴风雪")

	var with_blizzard = await _hero([BLIZZARD, TELEPORT], Vector2(900, 800))
	var upgrades3 = _cards(with_blizzard)
	pool = upgrades3._available_cards("mass_teleport")
	ok(pool.has("teleport_blizzard") and pool.has("teleport_warp") and pool.has("teleport_anywhere"), "学了暴风雪：三张都进池")

	var all = await _hero([BLIZZARD, WATER, TELEPORT], Vector2(1100, 800))
	var upgrades4 = _cards(all)
	eq(upgrades4._available_cards("mass_teleport").size(), 7, "三个技能都学：群体传送 7 张全在池子里")


## requires 写数组的检查：空数组、数组里有不是字符串的、带不存在的技能、带自己的技能，各报一行点名的错
func test_requires_array_is_validated() -> void:
	var registry = tree.root.get_node("DataRegistry")
	var doc := _card_doc()
	eq(registry.validate_skill_upgrade_table(doc).size(), 0, "正常的表查不出问题")
	doc = _card_doc()
	(doc["cards"]["teleport_warp"] as Dictionary)["requires"] = []
	var problems: PackedStringArray = registry.validate_skill_upgrade_table(doc)
	eq(problems.size(), 1, "requires 是空数组：一行错误")
	if problems.size() == 1:
		ok(String(problems[0]).contains("teleport_warp"), "点名卡：%s" % problems[0])
	doc = _card_doc()
	(doc["cards"]["teleport_warp"] as Dictionary)["requires"] = ["blizzard", 7]
	problems = registry.validate_skill_upgrade_table(doc)
	eq(problems.size(), 1, "requires 的数组里有不是字符串的：一行错误")
	if problems.size() == 1:
		ok(String(problems[0]).contains("teleport_warp"), "点名卡：%s" % problems[0])
	doc = _card_doc()
	(doc["cards"]["teleport_warp"] as Dictionary)["requires"] = ["blizzard", "no_such_skill"]
	problems = registry.validate_skill_upgrade_table(doc)
	eq(problems.size(), 1, "requires 带了不存在的技能：一行错误")
	if problems.size() == 1:
		ok(String(problems[0]).contains("teleport_warp") and String(problems[0]).contains("no_such_skill"),
			"点名卡和那个技能：%s" % problems[0])
	doc = _card_doc()
	(doc["cards"]["teleport_warp"] as Dictionary)["requires"] = ["water_elemental", "mass_teleport"]
	problems = registry.validate_skill_upgrade_table(doc)
	eq(problems.size(), 1, "requires 带了自己的技能：一行错误")
	if problems.size() == 1:
		ok(String(problems[0]).contains("teleport_warp"), "点名卡：%s" % problems[0])


func _card_doc() -> Dictionary:
	var cards: Dictionary = {}
	for key in DataRegistry.skill_upgrades:
		cards[key] = (DataRegistry.skill_upgrades[key] as Dictionary).duplicate(true)
	var doc: Dictionary = DataRegistry.skill_upgrade_rules.duplicate(true)
	doc["cards"] = cards
	return doc


# ---------------------------------------------------------------------------
# 营地旗帜
# ---------------------------------------------------------------------------

## 己方清掉一个据点：中心出现一面营地旗帜，是一座标记建筑
func test_flag_on_ally_capture() -> void:
	var hero = await _hero([])
	var camp = await _camp()
	eq(_flags().size(), 0, "清营以前没有旗帜")
	await _hero_clears(hero, camp)
	ok(camp.is_captured and camp.captured_by == ally, "据点是己方清掉的")
	var flags := _flags()
	eq(flags.size(), 1, "己方清掉以后多了一面营地旗帜")
	if flags.is_empty():
		return
	var flag = flags[0]
	eq(flag.stats.key, "hu_camp_flag", "是营地旗帜")
	ok(flag.stats.is_marker, "标记建筑")
	eq(flag.player, ally, "归属己方")
	ok(flag.is_constructed and flag.progress >= 1.0, "一上来就是建好的")
	eq(flag.cells.size, Vector2i(1, 1), "占 1×1")
	eq(flag.cells.position, PathGrid.to_cell(camp.global_position), "在营地中心那一格")
	near(flag.center().distance_to(camp.global_position), 0.0, 0.001, "旗帜的中心就是营地中心")
	ok(not PathGrid.is_solid(flag.cells.position), "那一格还是可走的")
	ok(flag.collision.shape == null, "没有碰撞体")
	ok(not flag.overlay.visible, "头顶的占地框不显示")
	ok(not flag.is_physics_processing(), "每帧不跑逻辑")
	eq(_completed.size(), 0, "没有为它发完工信号")
	eq(World.buildings_of(ally).size(), 1, "己方的建筑就是这一面旗帜")


## 敌方清掉的不出旗帜；没人领的也不出
func test_no_flag_for_enemy_or_nobody() -> void:
	var camp = await _camp()
	var foe = World.spawn_unit("or_grunt", enemy, CAMP_POS + Vector2(0.0, 120.0))
	foe.teleport_to(CAMP_POS + Vector2(0.0, 120.0))
	await frames(2)
	await _clear(camp, foe)
	eq(camp.captured_by, enemy, "据点是敌方清掉的")
	eq(_flags().size(), 0, "敌方清掉的不出旗帜")

	var other = await _camp(Vector2(1700, 944))
	other._capture(null)
	ok(other.is_captured and other.captured_by == null, "没人领的据点")
	eq(_flags().size(), 0, "没人领的不出旗帜")


## 不挡路、不能被打、敌人不选它
func test_flag_blocks_nothing_and_is_untargetable() -> void:
	var hero = await _hero([])
	var camp = await _camp()
	await _hero_clears(hero, camp)
	var flag = _the_flag()
	if flag == null:
		return
	hero.teleport_to(HERO_POS)
	var foe = World.spawn_unit("or_grunt", enemy, CAMP_POS + Vector2(200.0, 0.0))
	foe.teleport_to(CAMP_POS + Vector2(200.0, 0.0))
	await frames(2)
	var hp_before: float = flag.hp
	flag.take_damage(99999.0, foe, "spell", true)
	await frames(2)
	if not is_instance_valid(flag):
		fail("旗帜挨了 99999 伤害就没了：标记建筑不能被打")
		return
	ok(not flag.dead, "打了 99999 也没死")
	near(flag.hp, hp_before, 0.001, "血没变")
	ok(World.buildings.has(flag), "还在建筑名单里")
	eq(World.nearest_hostile_building(foe.global_position, 2000.0, enemy), null, "敌人找最近的敌方建筑：没有")
	eq(World.nearest_hostile_building(flag.center(), 2000.0, World.neutral_player()), null, "野怪找也是：没有")
	eq(World.pick_hostile_at(flag.center(), 20.0, enemy), null, "敌人点旗帜的中心：选不到")
	eq(World.nearest_hostile(foe.global_position, 300.0, enemy), null, "旗帜周围 300 以内敌人自动索敌找不到目标")
	var brain = ArmyBrainScript.new()
	brain.configure(enemy, null, foe.global_position)
	eq(brain._enemy_base_point(), null, "敌军大脑找不到可打的敌方建筑")
	brain.free()


## 旗帜不占格子：它站的格子本来就是实心的（分矿的营地在金矿里），放上、撤掉都不变
func test_flag_never_frees_a_solid_cell() -> void:
	var cell := PathGrid.to_cell(CAMP_POS)
	PathGrid.set_solid(cell, true)
	var hero = await _hero([])
	var camp = await _camp()
	await _hero_clears(hero, camp)
	var flag = _the_flag()
	if flag == null:
		return
	ok(PathGrid.is_solid(cell), "放上旗帜：那一格还是实心的")
	# 读档时撤建筑走的是这个
	LevelSaveScript.new()._remove_building_quietly(flag)
	await frames(1)
	eq(_flags().size(), 0, "撤掉了")
	ok(PathGrid.is_solid(cell), "撤掉旗帜：那一格还是实心的")
	# 对照：普通建筑放上占格子，撤掉让出来
	PathGrid.set_solid(cell, false)
	var house = World.spawn_building("hu_town_hall", ally, Rect2i(60, 10, 4, 4), 1.0)
	await frames(1)
	ok(PathGrid.is_solid(Vector2i(61, 11)), "普通建筑放上：格子变实心")
	LevelSaveScript.new()._remove_building_quietly(house)
	await frames(1)
	ok(not PathGrid.is_solid(Vector2i(61, 11)), "普通建筑撤掉：格子让出来了")


## 旗帜是传送落点：清营以前对着营地中心放不出来；清营以后点中心、点旗子都是旗帜
func test_flag_is_a_teleport_target() -> void:
	var hero = await _hero([TELEPORT])
	var camp = await _camp()
	hero.mana = hero.max_mana()
	eq(World.pick_ally_at(CAMP_POS, 20.0, ally), null, "清营以前点营地中心选不到己方目标")
	eq(hero.cannot_cast_reason(TELEPORT, CAMP_POS, null), "要点一个己方单位或建筑", "清营以前对着营地中心放不出来")
	ok(not hero.cast_skill(TELEPORT, CAMP_POS, null), "没放出来")
	await _hero_clears(hero, camp)
	var flag = _the_flag()
	if flag == null:
		return
	eq(World.pick_ally_at(CAMP_POS, 20.0, ally), flag, "点营地中心：旗帜")
	eq(World.pick_ally_at(CAMP_POS + Vector2(0.0, -50.0), 20.0, ally), flag, "点中心上方 50（旗子那儿）：也是旗帜")
	eq(World.pick_ally_at(CAMP_POS + Vector2(0.0, -(FLAG_PICK_RADIUS + 10.0)), 20.0, ally), null, "再远就选不到了")
	eq(World.pick_ally_at(CAMP_POS + Vector2(FLAG_PICK_RADIUS - 4.0, 0.0), 20.0, ally), flag, "72 像素以内都算")
	hero.teleport_to(HERO_POS)
	await frames(2)
	eq(hero.cannot_cast_reason(TELEPORT, Vector2.ZERO, flag), "", "旗帜能当目标")
	hero.mana = hero.max_mana()
	ok(hero.cast_skill(TELEPORT, Vector2.ZERO, flag), "把旗帜当目标放群体传送")
	ok(hero.global_position.distance_to(CAMP_POS) <= 160.0, "英雄到了营地中心 160 以内：%s" % hero.global_position)


## 清掉的据点照样能点开（查看用的点选跳过旗帜）
func test_captured_camp_still_inspectable() -> void:
	var hero = await _hero([])
	var camp = await _camp()
	await _hero_clears(hero, camp)
	eq(_flags().size(), 1, "有旗帜")
	eq(World.pick_inspectable_at(camp.global_position), camp, "点营地中心选到的还是营地")
	var details: Dictionary = camp.get_inspect_details()
	eq(String(details.get("status", "")), "ally", "查看卡上是己方清掉的")


## 读档带着旗帜；这一步以前存的档（里面没有旗帜）读出来补一面；读档把时间扭曲的窗口清零
func test_save_keeps_flag_and_old_save_gets_one() -> void:
	var game = await _open_game()
	var camp = _camp_of(game, "std_near")
	ok(camp != null, "找到普通营地")
	game.hero.teleport_to(camp.global_position + Vector2(0.0, 72.0))
	await frames(2)
	for g in camp.guards.duplicate():
		if is_instance_valid(g) and not g.dead:
			g.take_damage(99999.0, game.hero, "spell", true)
	await frames(3)
	eq(_flags().size(), 1, "清营以后有一面旗帜")
	var state: Dictionary = LevelSaveScript.new().capture(game)
	eq(_saved_flags(state).size(), 1, "存档里有这面旗帜")

	# 读回去：旗帜跟着回来，不用补
	game = await _reopen(state)
	eq(_flags().size(), 1, "读回来有一面旗帜")
	eq(World.ensure_camp_flags(), 0, "已经有了，不用补")
	# 读档把时间扭曲的窗口清零
	game.hero.link_warp_until = GameClock.now + 100.0
	LevelSaveScript.new()._apply_hero(game, {"hero": state.get("hero", {})})
	near(game.hero.link_warp_until, -1.0, 0.001, "读档以后窗口清零")

	# 这一步以前存的档：去掉存档里的旗帜再读
	var old_state: Dictionary = state.duplicate(true)
	old_state["buildings"] = old_state["buildings"].filter(func(b) -> bool: return String(b.get("key", "")) != "hu_camp_flag")
	eq(_saved_flags(old_state).size(), 0, "旧档里没有旗帜")
	game = await _reopen(old_state)
	var again = _camp_of(game, "std_near")
	ok(again != null and again.is_captured and again.captured_by == game.ally_player(), "读出来据点还是己方清掉的")
	eq(_flags().size(), 1, "旧档读出来补了一面旗帜")
	if _flags().is_empty():
		return
	ok(_flags()[0].cells.position == PathGrid.to_cell(again.global_position), "补在营地中心那一格")


func _saved_flags(state: Dictionary) -> Array:
	return (state.get("buildings", []) as Array).filter(func(b) -> bool: return String(b.get("key", "")) == "hu_camp_flag")


func _camp_of(game, instance_id: String):
	for camp in World.camps:
		if is_instance_valid(camp) and String(camp.camp_instance_id) == instance_id:
			return camp
	return null


func _close_game() -> void:
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
		World.reset()
	game_inst = null


func _open_game(saved_state: Dictionary = {}):
	_close_game()
	DirAccess.make_dir_recursive_absolute(TEST_DIR)
	game_inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game_inst.level_key = LEVEL
	game_inst.round_seed_override = LEVEL_SEED
	game_inst.saved_state = saved_state
	tree.root.add_child(game_inst)
	await frames(3)
	return game_inst


func _reopen(state: Dictionary):
	_close_game()
	return await _open_game(state)


# ---------------------------------------------------------------------------
# 风雪随行
# ---------------------------------------------------------------------------

## 落地放一轮双倍暴风雪：不耗蓝、不引导、不进冷却，冒“风雪”
func test_landing_blizzard() -> void:
	var hero = await _hero([BLIZZARD, TELEPORT])
	_calm(hero)
	var upgrades = _cards(hero)
	ok(upgrades.grant("teleport_blizzard"), "拿到风雪随行")
	var hall = await _hall()
	var center: Vector2 = hall.center()
	var a = await _target(center + Vector2(-92.0, -36.0))
	var b = await _target(center + Vector2(-92.0, 36.0))
	hero.mana = hero.max_mana()
	var mana_before: float = hero.mana
	ok(hero.cast_skill(TELEPORT, Vector2.ZERO, hall), "传到主基地")
	ok(hall.rect().grow(160.0).has_point(hero.global_position), "英雄到了主基地旁")
	eq(hero.delegated_count(), 1, "落地有一轮不站着引导的暴风雪")
	eq(hero.channel_count(), 0, "英雄不用站着引导")
	near(hero.mana, mana_before - 100.0, 0.001, "只扣了传送的 100 蓝")
	near(hero.cooldown_left(BLIZZARD), 0.0, 0.001, "暴风雪没进冷却")
	eq(_text_count("风雪"), 1, "冒了一个“风雪”")
	await frames(2)
	eq(a.hp, 160.0, "第一波每个靶子掉 80 血（40 × 2）")
	eq(b.hp, 160.0, "另一个靶子也是 80")
	ok(await wait_until(func() -> bool: return hero.delegated_count() == 0, 150), "四波放完")
	ok(_died.has(a) and _died.has(b), "四波 320 血，靶子没了")


## 落地那一轮算“落下”不算“施放”：暴雪唤潮不触发，川流不息触发
func test_landing_blizzard_is_a_landing_not_a_cast() -> void:
	var hero = await _hero([BLIZZARD, WATER, TELEPORT])
	var upgrades = _cards(hero)
	ok(upgrades.grant("teleport_blizzard"), "拿到风雪随行")
	ok(upgrades.grant("blizzard_calltide"), "拿到暴雪唤潮")
	ok(upgrades.grant("blizzard_flow"), "拿到川流不息")
	var hall = await _hall()
	hero.mana = hero.max_mana()
	ok(hero.cast_skill(WATER), "先召一个水元素（冷却 30 秒开始走）")
	eq(_living(hero).size(), 1, "一个水元素")
	var cast_at: float = GameClock.now
	ok(hero.cast_skill(TELEPORT, Vector2.ZERO, hall), "传送：落地的那一轮不认“施放”")
	ok(await wait_until(func() -> bool: return hero.delegated_count() == 0, 150), "四波放完")
	eq(_living(hero).size(), 1, "暴雪唤潮没有被落地那一轮触发：还是 1 个水元素")
	# 冷却自己也在往下走：30 - 过去的时间 - 四波各减的 0.5
	var expected: float = 30.0 - (GameClock.now - cast_at) - 4.0 * 0.5
	near(hero.cooldown_left(WATER), expected, 0.1, "四波各减 0.5 秒冷却（现在 %.2f，应该是 %.2f）" % [hero.cooldown_left(WATER), expected])


## 落地那一轮的伤害倍率能调
func test_landing_blizzard_mult_is_tunable() -> void:
	var hero = await _hero([BLIZZARD, TELEPORT])
	_calm(hero)
	var upgrades = _cards(hero)
	_tune(upgrades, LANDING_MULT, 3.0)
	ok(upgrades.grant("teleport_blizzard"), "拿到风雪随行")
	var hall = await _hall()
	var a = await _target(hall.center() + Vector2(-92.0, -36.0))
	hero.mana = hero.max_mana()
	ok(hero.cast_skill(TELEPORT, Vector2.ZERO, hall), "传送")
	await frames(2)
	eq(a.hp, 120.0, "第一波每个靶子掉 120 血（40 × 3）")


# ---------------------------------------------------------------------------
# 时间扭曲
# ---------------------------------------------------------------------------

## 传送后 4 秒：暴风雪和召唤水元素不看冷却、放了也不进冷却；窗口过了照旧
func test_time_warp() -> void:
	var hero = await _hero([BLIZZARD, WATER, TELEPORT])
	var upgrades = _cards(hero)
	ok(upgrades.grant("teleport_warp"), "拿到时间扭曲")
	var hall = await _hall()
	hero.mana = hero.max_mana()
	ok(hero.cast_skill(BLIZZARD, HERO_POS + Vector2(300.0, 0.0)), "先放一次暴风雪")
	ok(hero.cooldown_left(BLIZZARD) > 5.0, "暴风雪进了冷却（6 秒）")
	await seconds(0.5)
	ok(hero.cast_skill(TELEPORT, Vector2.ZERO, hall), "传送")
	near(hero.link_warp_until, GameClock.now + 4.0, 0.001, "窗口 4 秒")
	eq(_text_count("时间扭曲"), 1, "冒了一个“时间扭曲”")
	near(hero.cooldown_left(BLIZZARD), 0.0, 0.001, "窗口里暴风雪不算冷却")
	ok(not hero.skill_text(BLIZZARD).contains("冷却"), "技能文字里不带“冷却”")
	var point: Vector2 = hero.global_position + Vector2(300.0, 0.0)
	eq(hero.cannot_cast_reason(BLIZZARD, point), "", "窗口里马上能再放")
	var mana_before: float = hero.mana
	ok(hero.cast_skill(BLIZZARD, point), "窗口里暴风雪马上能再放")
	near(hero.mana, mana_before - 75.0, 0.001, "这一次照常花蓝")
	near(hero.cooldown_left(BLIZZARD), 0.0, 0.001, "放了也不进冷却")
	hero.mana = hero.max_mana()
	ok(hero.cast_skill(WATER), "召唤水元素")
	ok(hero.cast_skill(WATER), "不等冷却再放一次")
	eq(_living(hero).size(), 2, "两个水元素")
	near(hero.cooldown_left(WATER), 0.0, 0.001, "召唤水元素也不进冷却")
	ok(not hero.warp_open("mass_teleport"), "群体传送自己的冷却照旧")
	ok(hero.cooldown_left(TELEPORT) > 10.0, "群体传送在冷却里")
	# 窗口过了：暴风雪剩下的还是传送前那一次的冷却；召唤水元素没进过冷却，是好的
	await seconds(4.3)
	ok(not hero.warp_open("blizzard") and not hero.warp_open("water_elemental"), "窗口过了")
	ok(hero.cannot_cast_reason(BLIZZARD, point).begins_with("冷却中"), "暴风雪又要等冷却")
	near(hero.cooldown_left(WATER), 0.0, 0.001, "窗口里放的召唤水元素，窗口过了也不用等")
	hero.mana = hero.max_mana()
	ok(hero.cast_skill(WATER), "还能再召")
	ok(hero.cooldown_left(WATER) > 25.0, "这一次照旧进冷却")


## 窗口的秒数能调
func test_time_warp_seconds_is_tunable() -> void:
	var hero = await _hero([BLIZZARD, WATER, TELEPORT])
	var upgrades = _cards(hero)
	_tune(upgrades, WARP_SECONDS, 1.0)
	ok(upgrades.grant("teleport_warp"), "拿到时间扭曲")
	var hall = await _hall()
	hero.mana = hero.max_mana()
	ok(hero.cast_skill(TELEPORT, Vector2.ZERO, hall), "传送")
	near(hero.link_warp_until, GameClock.now + 1.0, 0.001, "窗口 1 秒")
	await seconds(0.5)
	ok(hero.warp_open("water_elemental") and hero.warp_open("blizzard"), "0.5 秒时窗口还开着")
	ok(hero.cast_skill(WATER), "窗口里放一个")
	await seconds(1.0)
	ok(not hero.warp_open("water_elemental") and not hero.warp_open("blizzard"), "1.5 秒时窗口关了")
	near(hero.cooldown_left(WATER), 0.0, 0.001, "窗口里放的那个不用等冷却")
	hero.mana = hero.max_mana()
	ok(hero.cast_skill(BLIZZARD, hero.global_position + Vector2(300.0, 0.0)), "窗口关了以后放暴风雪")
	ok(hero.cooldown_left(BLIZZARD) > 5.0, "照旧进冷却")


# ---------------------------------------------------------------------------
# 天涯咫尺
# ---------------------------------------------------------------------------

## 落在地图上任意一点；地图外不行；没拿卡的对着空地放不出来
func test_free_landing() -> void:
	var hero = await _hero([TELEPORT])
	var upgrades = _cards(hero)
	ok(upgrades.grant("teleport_anywhere"), "拿到天涯咫尺")
	eq(hero.cannot_cast_reason(TELEPORT, OPEN_POINT, null), "", "对着空地能放")
	eq(hero.cannot_cast_reason(TELEPORT, Vector2(-500.0, -500.0), null), "目标在地图外", "地图外不行")
	hero.mana = hero.max_mana()
	ok(hero.cast_skill(TELEPORT, OPEN_POINT, null), "落在空地上")
	ok(hero.global_position.distance_to(OPEN_POINT) <= 100.0, "英雄到了那一点 100 以内：%s" % hero.global_position)

	# 没拿卡的另一个英雄
	var plain = await _hero([TELEPORT], Vector2(800, 800))
	var upgrades2 = _cards(plain)
	eq(upgrades2._available_cards("mass_teleport").size(), 5, "没拿卡的池子里有天涯咫尺")
	eq(plain.cannot_cast_reason(TELEPORT, OPEN_POINT, null), "要点一个己方单位或建筑", "没拿卡：对着空地放不出来")
	plain.mana = plain.max_mana()
	var start: Vector2 = plain.global_position
	ok(not plain.cast_skill(TELEPORT, OPEN_POINT, null), "没放出来")
	near(plain.mana, plain.max_mana(), 0.001, "蓝没扣")
	ok(plain.global_position.distance_to(start) < 1.0, "英雄没动：%s" % plain.global_position)


## 通过指令脚本：按下技能、点一块空地就落在那儿；提示文字对；没拿卡的照旧被拦
func test_free_landing_through_command() -> void:
	var hero = await _hero([TELEPORT])
	var upgrades = _cards(hero)
	ok(upgrades.grant("teleport_anywhere"), "拿到天涯咫尺")
	var command = _command(hero)
	command._press_skill(TELEPORT)
	ok(command.is_aiming(), "学了：进入选目标")
	eq(command.aiming_text(), "给【群体传送】选落点：点地图上任意位置，左键确认，右键或 Esc 取消", "提示写的是任意位置")
	var point := Vector2(1500, 1300)
	ok(hero.can_cast(TELEPORT, point, null), "对着空地是能放的")
	command._confirm_aim(point)
	ok(not command.is_aiming(), "选完退出选目标")
	ok(hero.global_position.distance_to(point) <= 100.0, "英雄过去了：%s" % hero.global_position)
	eq(_alerts.size(), 0, "没有被拒绝的提示")

	var plain = await _hero([TELEPORT], Vector2(800, 800))
	_cards(plain)
	var command2 = _command(plain)
	command2._press_skill(TELEPORT)
	eq(command2.aiming_text(), "给【群体传送】选目标：点己方单位、建筑或己方清掉的据点，左键确认，右键或 Esc 取消", "没拿卡的提示写清楚据点也能点")
	var start: Vector2 = plain.global_position
	command2._confirm_aim(point)
	ok(not command2.is_aiming(), "退出选目标")
	ok(plain.global_position.distance_to(start) < 1.0, "没拿卡：英雄没动：%s" % plain.global_position)
	eq(_alerts.size(), 1, "有一条提示")
	if _alerts.size() == 1:
		ok(String(_alerts[0]).contains("要点一个己方单位或建筑"), "提示的内容：%s" % _alerts[0])


## 选目标的提示要显示得完整：V5-04 的两条提示比别的技能长，V3-23 合进来以后底栏里那一格一开始放不下（2026-12-30 合并时查出来的）
func test_aim_hints_fit_the_bottom_bar() -> void:
	var game = await _open_game()
	var hero = game.hero
	var label: Label = game.hud.command_hint_label
	var font: Font = label.get_theme_font("font")
	var font_size: int = label.get_theme_font_size("font")
	hero.level = 6
	hero.skill_points += 1
	hero.learn_skill(TELEPORT)
	var texts: Array[String] = []
	game.hero_command._press_skill(TELEPORT)
	await frames(3)
	ok(label.visible and not label.text.is_empty(), "选目标时命令提示显示着：%s" % label.text)
	texts.append(label.text)
	ok(game.skill_upgrades.grant("teleport_anywhere"), "拿到天涯咫尺")
	game.hero_command._cancel_aim()
	await frames(2)
	game.hero_command._press_skill(TELEPORT)
	await frames(3)
	ok(label.visible and not label.text.is_empty(), "换了提示：%s" % label.text)
	texts.append(label.text)
	game.hero_command._cancel_aim()
	await frames(2)
	ok(not label.visible, "取消选点以后提示收起")
	for text in texts:
		var width: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
		ok(width <= label.size.x, "“%s”宽 %.0f，放得进命令提示的 %.0f 像素" % [text, width, label.size.x])


## 两张一起：对着敌方靶子站的空地放，人过去了，冰雨落在那一点
func test_landing_blizzard_with_free_landing() -> void:
	var hero = await _hero([BLIZZARD, TELEPORT])
	_calm(hero)
	var upgrades = _cards(hero)
	ok(upgrades.grant("teleport_anywhere"), "拿到天涯咫尺")
	ok(upgrades.grant("teleport_blizzard"), "拿到风雪随行")
	var foe = await _target(OPEN_POINT + Vector2(40.0, 0.0))
	hero.mana = hero.max_mana()
	ok(hero.cast_skill(TELEPORT, OPEN_POINT, null), "落在靶子旁边")
	ok(hero.global_position.distance_to(OPEN_POINT) <= 100.0, "英雄过去了")
	eq(hero.delegated_count(), 1, "落地有一轮暴风雪")
	eq(_text_count("风雪"), 1, "冒了“风雪”")
	await frames(2)
	eq(foe.hp, 160.0, "冰雨落在那一点：靶子掉 80 血")


## 没拿卡时和原来一样
func test_no_cards_unchanged() -> void:
	var hero = await _hero([BLIZZARD, WATER, TELEPORT])
	_cards(hero)
	var hall = await _hall()
	var foe = await _target(OPEN_POINT)
	eq(hero.cannot_cast_reason(TELEPORT, OPEN_POINT, null), "要点一个己方单位或建筑", "对着空地放不出来")
	hero.mana = hero.max_mana()
	ok(hero.cast_skill(TELEPORT, Vector2.ZERO, hall), "传到主基地")
	eq(hero.delegated_count(), 0, "没有免费暴风雪")
	eq(hero.channel_count(), 0, "英雄没在引导")
	near(hero.link_warp_until, -1.0, 0.001, "没有窗口")
	eq(_text_count("风雪"), 0, "没有“风雪”")
	eq(_text_count("时间扭曲"), 0, "没有“时间扭曲”")
	eq(foe.hp, 240.0, "靶子没掉血")
	ok(hero.cast_skill(BLIZZARD, hero.global_position + Vector2(300.0, 0.0)), "放暴风雪")
	ok(hero.cooldown_left(BLIZZARD) > 5.0, "暴风雪照旧进冷却")
	ok(hero.cannot_cast_reason(BLIZZARD, hero.global_position + Vector2(300.0, 0.0)).begins_with("冷却中"), "要等冷却")
