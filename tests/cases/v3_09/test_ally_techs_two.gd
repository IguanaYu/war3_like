extends "res://tests/support/test_case.gd"
## V3-09（队友科技二）：加 8 张卡（步兵举盾等 4 张带 talent，15 接上天赋树才进池）、
##   按兵种加属性和自动施法倍率两种新效果、开矿更便宜（16 的分矿调 expansion_cost_mult()）。
##   按兵种生效的卡对援军版本的兵也生效（DataRegistry.unit_matches）。

const AllyTechs := preload("res://scripts/systems/ally_techs.gd")
const AllyBlueprints := preload("res://scripts/systems/ally_blueprints.gd")
const FactionAIScript := preload("res://scripts/ai/faction_ai.gd")
const ResourceScript := preload("res://scripts/buildings/resource_node.gd")

const MAP := Rect2(0, 0, 1600, 1600)
const SITE := Rect2i(14, 44, 2, 2)
## V3-09 加了 7 张（规格第 2 节的固定数据），加上 08 的 14 张一共 21 张；
## 规格 1、4 节写的"8 张 / 22 张"和它自己的固定数据、档位数（6+9+6）对不上，按固定数据做
const TOTAL := 21

var ally: PlayerState
var enemy: PlayerState
var ally_ai: FactionAIScript
var hall: Node
var techs: AllyTechs
var blueprints: AllyBlueprints
var game: GameMock
var _tuning: Node


class GameMock extends Node:
	var ally: PlayerState
	var hero: Node = null
	var blueprints: Node = null
	var level := {"key": "tutorial"}
	var ended := false
	var talents: Dictionary = {}

	func ally_player() -> PlayerState:
		return ally

	func has_talent(key: String) -> bool:
		return talents.has(key)


class MockCamp extends Node:
	var camp_instance_id: String
	var tier := "medium"
	var captured_by: PlayerState = null
	var name_cn := "测试营地"
	var global_position := Vector2(800, 800)


func setup() -> void:
	World.reset()
	GameClock.reset()
	World.map_rect = MAP
	PathGrid.setup(MAP)
	World.rng.seed = 23
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	hall = World.spawn_building("hu_town_hall", ally, Rect2i(10, 10, 4, 4), 1.0)
	ally_ai = FactionAIScript.new()
	ally_ai.configure("human")
	ally_ai.player = ally
	ally_ai.hall = hall
	ally_ai.rally_point = Vector2(1000, 400)
	hall.rally_point = ally_ai.rally_point
	World.add_level_node(ally_ai)
	ally_ai.set_physics_process(false)
	ally_ai.target_workers = 12   # 和真局一样（补农民的钱也照出），不影响这里的断言
	game = GameMock.new()
	tree.root.add_child(game)
	game.ally = ally
	blueprints = AllyBlueprints.new()
	game.add_child(blueprints)
	game.blueprints = blueprints
	blueprints.configure(game, ally_ai, [SITE])
	techs = AllyTechs.new()
	game.add_child(techs)
	techs.configure(game, ally_ai, 77)
	_tuning = tree.root.get_node("Tuning")


func teardown() -> void:
	super.teardown()
	if is_instance_valid(game):
		game.free()
	game = null
	techs = null
	blueprints = null
	World.reset()


# ---------------------------------------------------------------------------
# 数据和天赋
# ---------------------------------------------------------------------------

## 21 张；带 talent 的正好 4 张、key 是 army_3 / army_4 / eco_3 / eco_4；轻 6、中 9、重 6
func test_data_table() -> void:
	eq(DataRegistry.ally_techs.size(), TOTAL, "一共 %d 张卡" % TOTAL)
	var talent_keys: Array[String] = []
	var by_tier := {"light": 0, "medium": 0, "heavy": 0}
	for key in DataRegistry.ally_techs:
		var tech: Dictionary = DataRegistry.ally_techs[key]
		if not tech is Dictionary:
			continue
		var tier := String(tech.get("tier", ""))
		if by_tier.has(tier):
			by_tier[tier] += 1
		if tech.has("talent"):
			talent_keys.append(String(tech["talent"]))
	eq(talent_keys.size(), 4, "带 talent 的正好 4 张")
	for expected in ["army_3", "army_4", "eco_3", "eco_4"]:
		ok(talent_keys.has(expected), "talent key 里有 %s" % expected)
	eq(by_tier["light"], 6, "轻档 6 张")
	eq(by_tier["medium"], 9, "中档 9 张（含 3 张要天赋）")
	eq(by_tier["heavy"], 6, "重档 6 张（含 1 张要天赋）")
	eq(DataRegistry.load_errors.size(), 0, "load_errors 为空")


## 没买天赋：中档营地抽 200 次从来不出那三张要天赋的；grant 了天赋以后能出
func test_talent_cards_stay_out_until_bought() -> void:
	var talent_cards := ["footman_shield", "hero_workshop", "extra_workers_3"]
	for key in talent_cards:
		ok(not techs.is_available(String(key)), "没买天赋时 %s 不可给" % String(key))
	var camp := MockCamp.new()
	camp.camp_instance_id = "talent_camp"
	camp.tier = "medium"
	for i in 200:
		techs.round_seed = 8000 + i
		for key in techs.roll_for_camp(camp):
			ok(not talent_cards.has(String(key)), "没买天赋抽不到 %s" % String(key))
	for key in talent_cards:
		game.talents[{"footman_shield": "army_3", "hero_workshop": "army_4", "extra_workers_3": "eco_3"}[String(key)]] = true
	for key in talent_cards:
		ok(techs.is_available(String(key)), "买了天赋 %s 可给" % String(key))
	var seen := {}
	for i in 120:
		techs.round_seed = 8500 + i
		for key in techs.roll_for_camp(camp):
			seen[String(key)] = true
	for key in talent_cards:
		ok(seen.has(String(key)), "买了天赋以后 %s 出得来" % String(key))


## 数据检查：unit_stat / autocast_mult / expansion_discount 的坏字段各被点名
func test_validate_new_effect_fields() -> void:
	var doc: Dictionary = DataRegistry.raw_defaults["ally_techs"].duplicate(true)
	doc["techs"]["rifle_marksmanship"]["effect"]["units"] = ["no_such_unit"]
	var problems := DataRegistry.validate_ally_tech_table(doc)
	ok(_has_line(problems, "rifle_marksmanship", "不是已登记的友军战斗单位"), "unit_stat 的兵不存在被点名：%s" % str(problems))
	doc = DataRegistry.raw_defaults["ally_techs"].duplicate(true)
	doc["techs"]["priest_mastery"]["effect"]["autocast"] = "no_such_cast"
	problems = DataRegistry.validate_ally_tech_table(doc)
	ok(_has_line(problems, "priest_mastery", "不在自动施法目录里"), "autocast 写错被点名：%s" % str(problems))
	doc = DataRegistry.raw_defaults["ally_techs"].duplicate(true)
	doc["techs"]["rifle_marksmanship"]["effect"]["attack_mult"] = 0.0
	problems = DataRegistry.validate_ally_tech_table(doc)
	ok(_has_line(problems, "rifle_marksmanship", "attack_mult"), "attack_mult 是 0 被点名：%s" % str(problems))
	doc = DataRegistry.raw_defaults["ally_techs"].duplicate(true)
	doc["techs"]["expansion_discount"]["effect"]["mult"] = 0.0
	problems = DataRegistry.validate_ally_tech_table(doc)
	ok(_has_line(problems, "expansion_discount", "effect.mult"), "expansion_discount 的 mult 是 0 被点名：%s" % str(problems))
	problems = DataRegistry.validate_ally_tech_table(DataRegistry.raw_defaults["ally_techs"])
	eq(problems.size(), 0, "没改过的表查不出问题")


func _has_line(problems: PackedStringArray, key: String, fragment: String) -> bool:
	for line in problems:
		if String(line).contains(key) and String(line).contains(fragment):
			return true
	return false


# ---------------------------------------------------------------------------
# 按兵种生效
# ---------------------------------------------------------------------------

## 火枪手射击术：付钱以后场上的火枪手攻击 ×1.1，步兵不变；之后新训练的火枪手也是；来源是 tech:rifle_marksmanship
func test_rifle_marksmanship() -> void:
	var rifle = World.spawn_unit("hu_rifleman", ally, Vector2(500, 500))
	var foot = World.spawn_unit("hu_footman", ally, Vector2(540, 500))
	await frames(2)
	var base_rifle: float = rifle.modifiers.get_value("attack_damage")
	var base_foot: float = foot.modifiers.get_value("attack_damage")
	ally.gold = 1000
	ally.lumber = 1000
	ok(techs.grant("rifle_marksmanship"), "拿到火枪手射击术")
	eq(String(techs.status_of("rifle_marksmanship")), "等队友攒钱", "付钱以前是等队友攒钱")
	ally_ai.think()
	near(rifle.modifiers.get_value("attack_damage"), base_rifle * 1.10, 0.001, "场上的火枪手攻击 ×1.1")
	near(foot.modifiers.get_value("attack_damage"), base_foot, 0.001, "步兵不变")
	eq(String(techs.status_of("rifle_marksmanship")), "已生效", "付完钱是已生效")
	var later = World.spawn_unit("hu_rifleman", ally, Vector2(520, 560))
	await frames(2)
	near(later.modifiers.get_value("attack_damage"), base_rifle * 1.10, 0.001, "之后生成的火枪手也 ×1.1")
	var found := false
	for entry in rifle.modifiers.get_modifier_entries("attack_damage"):
		if String(entry["source"]) == "tech:rifle_marksmanship":
			found = true
	ok(found, "来源是 tech:rifle_marksmanship")


## 步兵举盾：步兵护甲 +2，火枪手不变
func test_footman_shield() -> void:
	var foot = World.spawn_unit("hu_footman", ally, Vector2(500, 500))
	var rifle = World.spawn_unit("hu_rifleman", ally, Vector2(540, 500))
	await frames(2)
	var base_foot: float = foot.modifiers.get_value("armor")
	var base_rifle: float = rifle.modifiers.get_value("armor")
	ally.gold = 1000
	ally.lumber = 1000
	ok(techs.grant("footman_shield"), "拿到步兵举盾")
	ally_ai.think()
	near(foot.modifiers.get_value("armor"), base_foot + 2.0, 0.001, "步兵护甲 +2")
	near(rifle.modifiers.get_value("armor"), base_rifle, 0.001, "火枪手护甲不变")


## 牧师专精：牧师一次治疗回 90（60 × 1.5），飘字是 +90；女巫的减速不受影响
func test_priest_mastery_heal_90() -> void:
	var priest = World.spawn_unit("hu_priest", ally, Vector2(500, 500))
	var wounded = World.spawn_unit("hu_footman", ally, Vector2(460, 460))
	var sorceress = World.spawn_unit("hu_sorceress", ally, Vector2(700, 620))
	var foe = World.spawn_unit("or_grunt", enemy, Vector2(880, 700))
	await frames(2)
	ally.gold = 1000
	ally.lumber = 1000
	ok(techs.grant("priest_mastery"), "拿到牧师专精")
	ally_ai.think()
	var mult: Dictionary = priest.autocast_mult
	eq(mult.get("heal", 1.0), 1.5, "牧师的 heal 倍率是 1.5")
	ok(sorceress.autocast_mult.is_empty(), "女巫没有倍率")
	wounded.hp = 25.0
	var heal_at := GameClock.now
	ok(await wait_until(func() -> bool: return wounded.hp > 25.0, 240), "牧师给受伤的友军治了")
	# 治疗冷却 1 秒，此刻只可能治过一次：25 + 90 = 115
	near(wounded.hp, 115.0, 0.001, "一次回 90（25 → 115）")
	var text_seen := false
	for effect in World.unit_root.get_children():
		if effect.get("text") != null and String(effect.get("text")) == "+90":
			text_seen = true
	ok(text_seen, "飘字是 +90")
	ok(GameClock.now - heal_at < 4.0, "治疗在几秒内发生")
	ok(await wait_until(func() -> bool: return foe.is_slowed(), 240), "女巫照常减速敌人")


# ---------------------------------------------------------------------------
# 援军也算这种兵
# ---------------------------------------------------------------------------

## 火枪手射击术 + 军械工坊：火枪手援军的攻击有 +10% 和 +2、护甲 +1；步兵援军有军械工坊的加成；
## 牧师援军的治疗也 ×1.5
func test_reinforcements_get_the_same_boosts() -> void:
	# 先建军械工坊（照 v3_08 的做法：给个工人，等工地出现，一下补完进度）
	ally.gold = 5000
	ally.lumber = 5000
	ok(techs.grant("armory"), "拿到军械工坊")
	ally_ai.think()
	World.spawn_worker("hu_peasant", ally, Vector2(410, 1440))
	ok(await wait_until(func() -> bool: return _blueprint_building("armory") != null, 90), "军械工坊工地出现")
	var building = _blueprint_building("armory")
	if building == null:
		return
	building.add_build_progress(18.0)
	ok(building.is_constructed, "军械工坊建好了")
	# 再拿火枪手射击术和牧师专精（付钱时场上的兵都套一遍；一次思考只付队首那笔，付两次）
	ok(techs.grant("rifle_marksmanship"), "拿到火枪手射击术")
	ok(techs.grant("priest_mastery"), "拿到牧师专精")
	ally_ai.think()
	ally_ai.think()
	eq(ally_ai.funding_queue().size(), 0, "两张卡都付清了")
	# 援军是拿了以后才来的：unit_spawned 两个入口（工坊、科技）都该套到它们
	ok(techs.grant("reinforce_medium"), "拿援军：火枪手 ×2")
	ok(techs.grant("reinforce_heavy"), "拿一大队援军")
	await frames(2)
	var rifles := _alive_key("ally_reinf_rifleman")
	var feet := _alive_key("ally_reinf_footman")
	var priests := _alive_key("ally_reinf_priest")
	eq(rifles.size(), 2, "两个火枪手援军")
	eq(feet.size(), 4, "四个步兵援军")
	eq(priests.size(), 1, "一个牧师援军")
	if rifles.is_empty() or feet.is_empty() or priests.is_empty():
		return
	var rifle_base := float(DataRegistry.units["hu_rifleman"].damage_min + DataRegistry.units["hu_rifleman"].damage_max) * 0.5
	near(rifles[0].modifiers.get_value("attack_damage"), (rifle_base + 2.0) * 1.10, 0.001,
		"火枪手援军：军械工坊 +2 之后再 ×1.1")
	near(rifles[0].modifiers.get_value("armor"), 1.0, 0.001, "火枪手援军护甲 +1（原来 0）")
	var foot_base := float(DataRegistry.units["hu_footman"].damage_min + DataRegistry.units["hu_footman"].damage_max) * 0.5
	near(feet[0].modifiers.get_value("attack_damage"), foot_base + 2.0, 0.001, "步兵援军有军械工坊的攻击 +2")
	near(feet[0].modifiers.get_value("armor"), 3.0, 0.001, "步兵援军护甲 2 + 1")
	eq(priests[0].autocast_mult.get("heal", 1.0), 1.5, "牧师援军的 heal 倍率也是 1.5")
	# 牧师援军的治疗真的回 90
	var wounded = World.spawn_unit("hu_footman", ally, Vector2(priests[0].global_position.x - 40.0,
		priests[0].global_position.y))
	await frames(2)
	wounded.hp = 25.0
	ok(await wait_until(func() -> bool: return wounded.hp > 25.0, 240), "牧师援军给受伤的友军治了")
	# 治疗冷却 1 秒，此刻只治过一次：60 的 1.5 倍正好是 90（不加强最多回 60，到不了 115）
	near(wounded.hp, 115.0, 0.001, "牧师援军一次也回 90（25 → 115）")


# ---------------------------------------------------------------------------
# 其它新卡
# ---------------------------------------------------------------------------

## 英雄工坊：完工后英雄最大生命 +100（远行者护符的行为不变，08 里只是没进池）
func test_hero_workshop_card() -> void:
	game.hero = World.spawn_unit("hu_archmage", ally, Vector2(700, 1200))
	await frames(2)
	var before: float = game.hero.max_hp()
	ally.gold = 1000
	ally.lumber = 1000
	ok(techs.grant("hero_workshop"), "拿到英雄工坊")
	ally_ai.think()
	World.spawn_worker("hu_peasant", ally, Vector2(410, 1440))
	ok(await wait_until(func() -> bool: return _blueprint_building("hero_workshop") != null, 90), "工地出现")
	var building = _blueprint_building("hero_workshop")
	if building == null:
		return
	building.add_build_progress(18.0)
	near(game.hero.max_hp(), before + 100.0, 0.001, "英雄最大生命 +100")
	eq(String(techs.status_of("hero_workshop")), "已完工", "状态是已完工")


## 多造 3 个农民：目标 +3，付钱后多三个农民在采集
func test_extra_workers_3_card() -> void:
	World.spawn_resource(ResourceScript.Kind.GOLD, Rect2i(4, 16, 3, 3), 2500.0)
	var before_workers := ally_ai.target_workers
	var workers_before := _worker_count()
	ally.gold = 1000
	ally.lumber = 1000
	ok(techs.grant("extra_workers_3"), "拿到多造 3 个农民")
	ally_ai.think()
	eq(ally_ai.target_workers, before_workers + 3, "养兵目标 +3")
	eq(_worker_count(), workers_before + 3, "当场多三个农民")
	var gathering := 0
	for unit in World.alive_units_of(ally):
		if unit.stats.kind == "worker" and unit.resource_type != "":
			gathering += 1
	ok(gathering >= 3, "新农民被派去采集了（%d 个在干活）" % gathering)


func _worker_count() -> int:
	var n := 0
	for unit in World.alive_units_of(ally):
		if unit.stats.kind == "worker":
			n += 1
	return n


## 开矿更便宜：没拿时 expansion_cost_mult() 是 1.0；付钱以前还是 1.0；付了是 0.9
func test_expansion_discount_card() -> void:
	near(techs.expansion_cost_mult(), 1.0, 0.0001, "没拿是 1.0")
	ally.gold = 1000
	ally.lumber = 1000
	ok(techs.grant("expansion_discount"), "拿到开矿更便宜")
	near(techs.expansion_cost_mult(), 1.0, 0.0001, "付钱以前还是 1.0")
	eq(String(techs.status_of("expansion_discount")), "等队友攒钱", "状态是等队友攒钱")
	ally_ai.think()
	near(techs.expansion_cost_mult(), 0.90, 0.0001, "付了钱是 0.9")


## 采集 +20%：income_mult 多 0.20；和"采集 +10%"可以都有（两张不同的卡）
func test_gather_20_card() -> void:
	var before: float = ally.income_mult
	ally.gold = 2000
	ally.lumber = 200
	ok(techs.grant("gather_20"), "拿到采集 +20%")
	ally_ai.think()
	near(ally.income_mult - before, 0.20, 0.0001, "采集收入多 20%")
	ok(techs.grant("gather_10"), "再拿采集 +10%")
	ally_ai.think()
	near(ally.income_mult - before, 0.30, 0.0001, "两张采集卡都生效（+30%）")


# ---------------------------------------------------------------------------
# 调数值
# ---------------------------------------------------------------------------

## 改了数据行为跟着变：拿了火枪手射击术以后把 attack_mult 改成 1.25、refresh_from_data()：攻击 ×1.25
func test_tuning_changes_behavior() -> void:
	var rifle = World.spawn_unit("hu_rifleman", ally, Vector2(500, 500))
	await frames(2)
	var base_rifle: float = rifle.modifiers.get_value("attack_damage")
	ally.gold = 1000
	ally.lumber = 1000
	ok(techs.grant("rifle_marksmanship"), "拿到火枪手射击术")
	ally_ai.think()
	near(rifle.modifiers.get_value("attack_damage"), base_rifle * 1.10, 0.001, "先按 1.10 生效")
	var result: Dictionary = _tuning.set_value("ally_techs.techs.rifle_marksmanship.effect.attack_mult", 1.25, false)
	ok(bool(result.get("ok", false)), "改数据成功")
	techs.refresh_from_data()
	near(rifle.modifiers.get_value("attack_damage"), base_rifle * 1.25, 0.001, "重套以后按 1.25 生效")
	_tuning.reset_value("ally_techs.techs.rifle_marksmanship.effect.attack_mult", false)


## 目录：unit_stat / autocast_mult / expansion_discount 的效果数值登记了（通配条目）
func test_catalog_paths() -> void:
	for path in ["ally_techs.techs.rifle_marksmanship.effect.attack_mult",
			"ally_techs.techs.footman_shield.effect.armor_flat",
			"ally_techs.techs.priest_mastery.effect.mult",
			"ally_techs.techs.expansion_discount.effect.mult"]:
		ok(_tuning.has_path(path), "%s 登记了" % path)
		var entry: Dictionary = {}
		for item in _tuning.entries():
			if String(item.get("path", "")) == path:
				entry = item
		eq(String(entry.get("effect", "")), "restart", "%s 按通配条目标重开本局" % path)


# ---------------------------------------------------------------------------
# 内部
# ---------------------------------------------------------------------------

## 场上蓝图 id 对应的那栋建筑（工地的 stats.key 是建筑 key，不是蓝图 id）
func _blueprint_building(id: String):
	var key := String(DataRegistry.get_blueprint(id).get("building_key", ""))
	for b in World.buildings_of(ally):
		if b.stats.key == key:
			return b
	return null


func _alive_key(key: String) -> Array:
	return World.alive_units_of(ally).filter(func(unit: Node) -> bool: return unit.stats.key == key)
