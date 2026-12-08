extends "res://tests/support/test_case.gd"
## V3-08 第一块（队友科技：抽卡和生效）。数据表和检查；每个据点一次、档位、从低档补、
## 种子定住；选走的规矩；援军、补给、铁匠铺升级、经济卡的效果；蓝图建筑被拆；详情行；
## 结束清账；改数据行为跟着变；可调目录登记。

const AllyTechs := preload("res://scripts/systems/ally_techs.gd")
const AllyBlueprints := preload("res://scripts/systems/ally_blueprints.gd")
const FactionAIScript := preload("res://scripts/ai/faction_ai.gd")
const ResourceScript := preload("res://scripts/buildings/resource_node.gd")

const MAP := Rect2(0, 0, 1600, 1600)
const SITE := Rect2i(14, 44, 2, 2)
const LIGHT_CAMP := "camp_normal_light"
const MEDIUM_CAMP := "camp_shop_medium"
const HEAVY_CAMP := "camp_normal_heavy"

var ally: PlayerState
var enemy: PlayerState
var ally_ai: FactionAIScript
var hall: Node
var techs: AllyTechs
var blueprints: AllyBlueprints
var game: GameMock
var reports: Array[Dictionary] = []
var _tuning: Node


class GameMock extends Node:
	var ally: PlayerState
	var hero: Node = null
	var blueprints: Node = null
	var level := {"key": "tutorial"}
	var ended := false

	func ally_player() -> PlayerState:
		return ally

	func has_talent(_key: String) -> bool:
		return false


class MockCamp extends Node:
	var camp_instance_id: String
	var tier := "light"
	var captured_by: PlayerState = null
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
	techs.configure(game, ally_ai, 42)
	_tuning = tree.root.get_node("Tuning")
	reports.clear()
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void: reports.append(payload))


func teardown() -> void:
	super.teardown()
	if is_instance_valid(game):
		game.free()
	game = null
	techs = null
	blueprints = null
	World.reset()


# ---------------------------------------------------------------------------
# 数据和检查
# ---------------------------------------------------------------------------

## 21 张卡（V3-09 加了 7 张）、六类每类至少一张（重档蓝图空着）、援军兵种登记了且和原兵种一样、不占人口、load_errors 空
func test_data_table() -> void:
	eq(DataRegistry.ally_techs.size(), 21, "21 张卡")
	var by_category := {}
	for key in DataRegistry.ally_techs:
		var tech: Dictionary = DataRegistry.ally_techs[key]
		if not tech is Dictionary:
			continue
		by_category[String(tech.get("category", ""))] = true
		if String(tech.get("category", "")) == "blueprint" and String(tech.get("tier", "")) == "heavy":
			fail("重档的蓝图这一格应该空着：%s" % String(key))
	for category in ["blueprint", "research", "buff", "economy", "reinforce", "supply"]:
		ok(by_category.has(category), "六类里 %s 至少一张" % category)
	for pair: Array in [["ally_reinf_footman", "hu_footman"], ["ally_reinf_rifleman", "hu_rifleman"], ["ally_reinf_priest", "hu_priest"]]:
		var unit_key := String(pair[0])
		var stats: UnitStats = DataRegistry.units.get(unit_key)
		ok(stats != null, "援军兵种 %s 登记了" % unit_key)
		if stats == null:
			continue
		var base: Dictionary = DataRegistry.raw_defaults["wc3_units_buildings"]["units"][String(pair[1])]
		eq(stats.name_cn, String(DataRegistry.raw_defaults["ally_techs"]["units"][unit_key]["name_cn"]), "%s 用自己的名字" % unit_key)
		eq(stats.hp, int(base["hp"]), "%s 血量和原兵种一样" % unit_key)
		eq(stats.damage_min, float(base["damage_min"]), "%s 最小攻击和原兵种一样" % unit_key)
		eq(stats.damage_max, float(base["damage_max"]), "%s 最大攻击和原兵种一样" % unit_key)
		eq(stats.armor, float(base["armor"]), "%s 护甲和原兵种一样" % unit_key)
		eq(stats.move_speed_px, float(base["move_speed_px"]), "%s 移速和原兵种一样" % unit_key)
		eq(stats.food, 0, "%s 不占人口" % unit_key)
	eq(DataRegistry.load_errors.size(), 0, "load_errors 为空")


## 改坏的表各返回一行点名的错误：类别写错、援军卡的花费不是 0、名字 11 个字、
## 建筑的 key 和卡的 key 不一样、援军的 base 是不存在的兵
func test_validate_broken_docs() -> void:
	var doc: Dictionary = DataRegistry.raw_defaults["ally_techs"].duplicate(true)
	doc["techs"]["kobold_barracks"]["category"] = "magic"
	var problems := DataRegistry.validate_ally_tech_table(doc)
	var hit := false
	for line in problems:
		if String(line).contains("category 必须是"):
			hit = true
	ok(hit, "类别写错被点名：%s" % str(problems))
	doc = DataRegistry.raw_defaults["ally_techs"].duplicate(true)
	doc["techs"]["reinforce_light"]["ally_cost"]["gold"] = 5
	problems = DataRegistry.validate_ally_tech_table(doc)
	hit = false
	for line in problems:
		if String(line).contains("reinforce_light") and String(line).contains("ally_cost.gold 必须是 0"):
			hit = true
	ok(hit, "援军卡的花费不是 0 被点名：%s" % str(problems))
	doc = DataRegistry.raw_defaults["ally_techs"].duplicate(true)
	doc["techs"]["gather_10"]["name_cn"] = "这个名字一共有十一个字"
	problems = DataRegistry.validate_ally_tech_table(doc)
	hit = false
	for line in problems:
		if String(line).contains("gather_10") and String(line).contains("name_cn 最多 10 个字"):
			hit = true
	ok(hit, "名字 11 个字被点名：%s" % str(problems))
	doc = DataRegistry.raw_defaults["ally_techs"].duplicate(true)
	doc["techs"]["kobold_barracks"]["effect"]["building"] = "armory"
	problems = DataRegistry.validate_ally_tech_table(doc)
	hit = false
	for line in problems:
		if String(line).contains("要和卡的 key 相同"):
			hit = true
	ok(hit, "建筑的 key 和卡的 key 不一样被点名：%s" % str(problems))
	doc = DataRegistry.raw_defaults["ally_techs"].duplicate(true)
	doc["units"]["ally_reinf_footman"]["base"] = "no_such_unit"
	problems = DataRegistry.validate_ally_tech_table(doc)
	hit = false
	for line in problems:
		if String(line).contains("ally_reinf_footman") and String(line).contains("不是已登记的友军战斗单位"):
			hit = true
	ok(hit, "base 是不存在的兵被点名：%s" % str(problems))


# ---------------------------------------------------------------------------
# 抽卡
# ---------------------------------------------------------------------------

## 用真实营地说了算的清营入口：友军清掉的每个据点各给一次，待选按清的先后排；
## 清营卡里每次都有"队友三选一"一行；敌方清掉的不给
func test_each_ally_camp_gives_one_roll() -> void:
	var camp_a = World.spawn_camp(LIGHT_CAMP, Vector2(600, 600), {"id": "camp_a"})
	var camp_b = World.spawn_camp(MEDIUM_CAMP, Vector2(1000, 600), {"id": "camp_b"})
	var camp_c = World.spawn_camp(HEAVY_CAMP, Vector2(1400, 1000), {"id": "camp_c"})
	var camp_d = World.spawn_camp(LIGHT_CAMP, Vector2(200, 1000), {"id": "camp_d"})
	for i in 4:
		await frames(2)
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(640, 640))
	var raider = World.spawn_unit("or_grunt", enemy, Vector2(240, 1040))
	await frames(2)
	await _clear_camp(camp_a, hero)
	await _clear_camp(camp_b, hero)
	await _clear_camp(camp_d, raider)
	await _clear_camp(camp_c, hero)
	eq(techs.pending_count(), 3, "友军清掉的三个据点各一次，敌方清掉的不给")
	var pending: Array = techs.pending()
	eq(String(pending[0]["camp"]), "camp_a", "第 1 项是 camp_a")
	eq(String(pending[1]["camp"]), "camp_b", "第 2 项是 camp_b")
	eq(String(pending[2]["camp"]), "camp_c", "第 3 项是 camp_c")
	for entry: Dictionary in pending:
		eq((entry["options"] as Array).size(), 3, "%s 的三张都抽到了" % String(entry["camp"]))
	var with_line := 0
	for row in reports:
		if String(row.get("kind", "")) != "camp_capture":
			continue
		for line in row.get("lines", []):
			if String(line.get("label", "")) == "队友三选一":
				with_line += 1
	eq(with_line, 3, "三张清营卡里都有队友三选一那一行（敌营那张没有）")
	var raider_report: Dictionary = {}
	for row in reports:
		if String(row.get("kind", "")) == "camp_capture" and String(row.get("source_id", "")).contains("camp_d"):
			raider_report = row
	for line in raider_report.get("lines", []):
		ok(String(line.get("label", "")) != "队友三选一", "敌方清的营地不加队友三选一那一行")


func _clear_camp(camp, killer) -> void:
	killer.teleport_to(camp.global_position)
	await frames(2)
	for guard in camp.guards.duplicate():
		guard.take_damage(100000.0, killer, "spell", true)
	await frames(2)


## 档位：轻档营地抽 100 次（100 个种子）三张全是轻档；中档全中档；重档三张都在池子里时每次都是这三张
func test_tier_pools() -> void:
	var light := MockCamp.new()
	light.camp_instance_id = "seed_light"
	light.tier = "light"
	var medium := MockCamp.new()
	medium.camp_instance_id = "seed_medium"
	medium.tier = "medium"
	var heavy := MockCamp.new()
	heavy.camp_instance_id = "seed_heavy"
	heavy.tier = "heavy"
	var heavy_set: Array[String] = []
	for key in DataRegistry.ally_techs:
		if String(DataRegistry.ally_techs[key].get("tier", "")) == "heavy":
			heavy_set.append(String(key))
	for i in 100:
		techs.round_seed = 9000 + i
		for key in techs.roll_for_camp(light):
			eq(String(DataRegistry.get_ally_tech(String(key)).get("tier", "")), "light", "轻档营地只出轻档卡")
		for key in techs.roll_for_camp(medium):
			eq(String(DataRegistry.get_ally_tech(String(key)).get("tier", "")), "medium", "中档营地只出中档卡")
		var rolled := techs.roll_for_camp(heavy)
		eq(rolled.size(), 3, "重档营地三张")
		var unique := {}
		for key in rolled:
			unique[String(key)] = true
			ok(heavy_set.has(String(key)), "重档出的都在三张里：%s" % String(key))
		eq(unique.size(), 3, "三张不重复")


## 从低档补：把重档的卡从表里拿掉、只留一张以后，重档的三张出现中档卡、
## 没有高档卡出现在更低的营地（V3-09 重档有 6 张了，拿掉到只剩一张才有"缺两张"的场景）
func test_fill_from_lower_tier() -> void:
	var heavy_tier_keys: Array[String] = []
	for key in DataRegistry.ally_techs:
		if String(DataRegistry.ally_techs[key].get("tier", "")) == "heavy":
			heavy_tier_keys.append(String(key))
	for i in range(1, heavy_tier_keys.size()):
		DataRegistry.ally_techs.erase(heavy_tier_keys[i])
	var heavy := MockCamp.new()
	heavy.camp_instance_id = "fill_heavy"
	heavy.tier = "heavy"
	var light := MockCamp.new()
	light.camp_instance_id = "fill_light"
	light.tier = "light"
	for i in 40:
		techs.round_seed = 7000 + i
		var rolled := techs.roll_for_camp(heavy)
		eq(rolled.size(), 3, "重档不够的从低档补齐三张")
		var heavy_left := 0
		var medium := 0
		for key in rolled:
			var tier := String(DataRegistry.get_ally_tech(String(key)).get("tier", ""))
			if tier == "heavy":
				heavy_left += 1
			elif tier == "medium":
				medium += 1
			else:
				fail("重档营地不该出轻档卡：%s" % String(key))
		eq(heavy_left, 1, "剩下的那张重档一直在")
		eq(medium, 2, "缺的两张从中档补")
		for key in techs.roll_for_camp(light):
			eq(String(DataRegistry.get_ally_tech(String(key)).get("tier", "")), "light",
				"轻档营地从来没有高档卡")
	# 表还原（teardown 里不再依赖改过的表）
	DataRegistry.reload_all()


## 同一个种子同一个营地抽两次（两次开局）三张和顺序一样；换种子 20 次里至少一次不同
func test_roll_is_stable_and_seed_dependent() -> void:
	var camp := MockCamp.new()
	camp.camp_instance_id = "stable_camp"
	camp.tier = "light"
	techs.round_seed = 4242
	var first: Array = techs.roll_for_camp(camp)
	var again := techs.roll_for_camp(camp)
	eq(again, first, "同一个种子、同一个营地抽到的三张和顺序一样")
	var other := AllyTechs.new()
	game.add_child(other)
	other.configure(game, ally_ai, 4242)
	eq(other.roll_for_camp(camp), first, "两次开局（新实例）也一样")
	var seen_different := false
	for i in 20:
		techs.round_seed = 100 + i
		if techs.roll_for_camp(camp) != first:
			seen_different = true
			break
	ok(seen_different, "换种子 20 次里至少一次不同")


## 拿过不再出：选了狗头人营房以后它不再出现在任何三张里；援军、补给拿过以后还能再出
func test_invested_leaves_pool_repeatables_stay() -> void:
	ok(techs.grant("kobold_barracks"), "拿到狗头人营房")
	ok(not techs.is_available("kobold_barracks"), "投资型拿过就不再可给")
	ok(techs.grant("reinforce_light"), "援军拿一次")
	ok(techs.grant("supply_light"), "补给拿一次")
	ok(techs.is_available("reinforce_light") and techs.is_available("supply_light"), "援军、补给还能再出")
	var camp := MockCamp.new()
	camp.camp_instance_id = "pool_camp"
	camp.tier = "light"
	for i in 100:
		techs.round_seed = 3000 + i
		ok(not techs.roll_for_camp(camp).has("kobold_barracks"), "狗头人营房不再出现在三张里")


## 选走：不在 options 里的卡返回 false、待选不变；选对以后待选少一项、发 tech_taken 战报
func test_choose_rules_and_report() -> void:
	var camp = World.spawn_camp(LIGHT_CAMP, Vector2(600, 600), {"id": "choose_camp"})
	await frames(2)
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(640, 640))
	await frames(2)
	await _clear_camp(camp, hero)
	eq(techs.pending_count(), 1, "清营后有一次待选")
	var options: Array = techs.first_pending()["options"]
	var outsider := ""
	for key in DataRegistry.ally_techs:
		if not options.has(String(key)):
			outsider = String(key)
			break
	ok(not techs.choose(outsider), "不在 options 里的卡被拒绝")
	ok(not techs.choose("no_such_tech"), "不认识的 key 被拒绝")
	eq(techs.pending_count(), 1, "被拒绝的选卡不消耗待选")
	var chosen := String(options[0])
	ok(techs.choose(chosen), "选对成功")
	eq(techs.pending_count(), 0, "待选少一项")
	eq(techs.owned_techs(), [chosen] as Array[String], "选的卡记进已拿")
	var taken: Array = reports.filter(func(row: Dictionary) -> bool: return row.get("kind") == "tech_taken")
	eq(taken.size(), 1, "发了一张 tech_taken")
	if not taken.is_empty():
		eq(String(taken[0].get("source_id", "")), "tech:%s" % chosen, "来源 ID 是 tech:<key>")
		ok(String(taken[0].get("title", "")).contains(String(DataRegistry.get_ally_tech(chosen).get("name_cn", ""))), "标题带卡名")


# ---------------------------------------------------------------------------
# 生效
# ---------------------------------------------------------------------------

## 铁匠铺升级：付钱后攻击、护甲各多一级，场上的步兵跟着变；已经满级的项不再升，战报里写明
func test_smith_upgrade_levels() -> void:
	# 攻击先到满级（当作早就研究完的）：先重算一遍场上的兵，再记基准
	ally.upgrades["attack"] = DataRegistry.const_value("upgrades.attack.levels", []).size()
	World.apply_upgrades(ally)
	var soldier = World.spawn_unit("hu_footman", ally, Vector2(500, 500))
	var base_attack: float = soldier.modifiers.get_value("attack_damage")
	ally.gold = 1000
	ally.lumber = 1000
	ok(techs.grant("smith_upgrade"), "拿到铁匠铺升级")
	eq(String(techs.status_of("smith_upgrade")), "等队友攒钱", "付钱前是等队友攒钱")
	ally_ai.think()
	eq(ally.upgrade_level("attack"), DataRegistry.const_value("upgrades.attack.levels", []).size(), "满级的攻击不再升")
	eq(ally.upgrade_level("armor"), 1, "护甲升了一级")
	near(soldier.modifiers.get_value("attack_damage"), base_attack, 0.001, "满级的攻击不加到场上的兵")
	eq(String(techs.status_of("smith_upgrade")), "已生效", "付完钱是已生效")
	var attack_name := String(DataRegistry.const_value("upgrades.attack.name_cn", "攻击"))
	var armor_name := String(DataRegistry.const_value("upgrades.armor.name_cn", "护甲"))
	var taken: Array = reports.filter(func(row: Dictionary) -> bool: return row.get("kind") == "tech_taken" \
		and String(row.get("source_id", "")) == "tech:smith_upgrade")
	ok(taken.size() >= 2, "拿到和生效各一张战报")
	var applied: Dictionary = taken[taken.size() - 1]
	var armor_line := {}
	for line in applied.get("lines", []):
		if String(line.get("label", "")) == armor_name:
			armor_line = line
	eq(int(armor_line.get("delta", 0)), 1, "战报里护甲的 delta 是 1")
	var attack_line := {}
	for line in applied.get("lines", []):
		if String(line.get("label", "")) == attack_name:
			attack_line = line
	ok(not attack_line.is_empty() and String(attack_line.get("text", "")).contains("最高级"), "战报写明攻击满级不再升")


## 多造 2 个农民：目标 +2，付钱后当场多两个农民并且在采集
func test_workers_card() -> void:
	# 给主基地旁边放一座金矿，新农民才有的可采（不然派活那步找不到资源）
	World.spawn_resource(ResourceScript.Kind.GOLD, Rect2i(4, 16, 3, 3), 2500.0)
	var before_workers := ally_ai.target_workers
	var workers_before := _worker_count()
	ally.gold = 1000
	ally.lumber = 1000
	ok(techs.grant("extra_workers_2"), "拿到多造 2 个农民")
	ally_ai.think()
	eq(ally_ai.target_workers, before_workers + 2, "养兵目标 +2")
	eq(_worker_count(), workers_before + 2, "当场多两个农民")
	var gathering := 0
	for unit in World.alive_units_of(ally):
		if unit.stats.kind == "worker" and unit.resource_type != "":
			gathering += 1
	ok(gathering >= 2, "新农民被派去采集了（%d 个在干活）" % gathering)


func _worker_count() -> int:
	var n := 0
	for unit in World.alive_units_of(ally):
		if unit.stats.kind == "worker":
			n += 1
	return n


## 采集 +10%：income_mult 多 0.10，来源名是这张卡
func test_income_card() -> void:
	var before: float = ally.income_mult
	ally.gold = 1000
	ok(techs.grant("gather_10"), "拿到采集 +10%")
	ally_ai.think()
	near(ally.income_mult - before, 0.10, 0.0001, "采集收入多 10%")
	var row := {}
	for source in ally.income_bonus_rows():
		if String(source.get("source_id", "")) == "tech:gather_10":
			row = source
	eq(String(row.get("title", "")), "采集 +10%", "来源名是这张卡")


## 援军：不花钱立刻生效，往集结点走，不占人口；一大队是 5 个
func test_reinforce_cards() -> void:
	var food_before: int = ally.food_used
	var units_before := World.alive_units_of(ally).size()
	ok(techs.grant("reinforce_medium"), "拿到援军：火枪手 ×2")
	var rifles := _alive_key("ally_reinf_rifleman")
	eq(rifles.size(), 2, "多了两个火枪手援军")
	var marching := true
	for unit in rifles:
		if unit.move_path.is_empty():
			marching = false
	ok(marching, "援军往集结点走")
	eq(ally.food_used, food_before, "援军不占人口")
	eq(World.alive_units_of(ally).size(), units_before + 2, "场上的单位数 +2")
	var taken: Array = reports.filter(func(row: Dictionary) -> bool: return row.get("kind") == "tech_taken" \
		and String(row.get("source_id", "")) == "tech:reinforce_medium")
	eq(taken.size(), 1, "援军的战报有一张")
	if not taken.is_empty():
		eq(String((taken[0]["lines"][0] as Dictionary).get("text", "")), "不花钱，立刻生效", "第一行写不花钱立刻生效")
	ok(techs.grant("reinforce_heavy"), "拿到一大队援军")
	eq(_alive_key("ally_reinf_footman").size(), 4, "四个步兵")
	eq(_alive_key("ally_reinf_priest").size(), 1, "一个牧师")


func _alive_key(key: String) -> Array:
	return World.alive_units_of(ally).filter(func(unit: Node) -> bool: return unit.stats.key == key)


## 补给：友军多 80 金 40 木，战报的 delta 对
func test_supply_card() -> void:
	var before_gold: int = ally.gold
	var before_lumber: int = ally.lumber
	ok(techs.grant("supply_light"), "拿到一小批补给")
	eq(ally.gold, before_gold + 80, "金 +80")
	eq(ally.lumber, before_lumber + 40, "木 +40")
	var taken: Array = reports.filter(func(row: Dictionary) -> bool: return row.get("kind") == "tech_taken" \
		and String(row.get("source_id", "")) == "tech:supply_light")
	eq(taken.size(), 1, "补给的战报有一张")
	if not taken.is_empty():
		var gold_line := {}
		var lumber_line := {}
		for line in taken[0].get("lines", []):
			if String(line.get("label", "")) == "金":
				gold_line = line
			if String(line.get("label", "")) == "木":
				lumber_line = line
		eq(int(gold_line.get("delta", 0)), 80, "战报金的 delta 是 80")
		eq(int(lumber_line.get("delta", 0)), 40, "战报木的 delta 是 40")


## 蓝图建筑被拆：status_of 是"已被摧毁"，卡没有回到池子里
func test_blueprint_destroyed_status() -> void:
	ally.gold = 1000
	ally.lumber = 1000
	ok(techs.grant("kobold_barracks"), "拿到狗头人营房")
	ally_ai.think()
	World.spawn_worker("hu_peasant", ally, Vector2(410, 1440))
	ok(await wait_until(func() -> bool: return _blueprint_building("kobold_barracks") != null, 60), "工地出现")
	var building = _blueprint_building("kobold_barracks")
	if building == null:
		return
	building.add_build_progress(18.0)
	ok(building.is_constructed, "建筑建好了")
	building.destroy(null)
	await frames(2)
	eq(String(techs.status_of("kobold_barracks")), "已被摧毁", "拆了以后状态是已被摧毁")
	var camp := MockCamp.new()
	camp.camp_instance_id = "after_destroy"
	camp.tier = "light"
	for i in 40:
		techs.round_seed = 5100 + i
		ok(not techs.roll_for_camp(camp).has("kobold_barracks"), "拆了以后卡也不回池子")


## 场上蓝图 id 对应的那栋建筑（工地的 stats.key 是建筑 key，不是蓝图 id）
func _blueprint_building(id: String):
	var key := String(DataRegistry.get_blueprint(id).get("building_key", ""))
	for b in World.buildings_of(ally):
		if b.stats.key == key:
			return b
	return null


## 详情：effect_rows() 每张拿过的卡一行（援军、补给重复拿的各一行）
func test_effect_rows() -> void:
	ok(techs.grant("supply_light"), "拿一张补给")
	ok(techs.grant("reinforce_light"), "拿一张援军")
	var rows: Array = techs.effect_rows()
	eq(rows.size(), 2, "拿了两张就两行")
	for row in rows:
		eq(String(row.get("audience", "")), "ally", "行给友军看")
		ok(String(row.get("source_id", "")).begins_with("tech:"), "来源 ID 是 tech:<key>")
		ok(String(row.get("text", "")).contains("已生效"), "行里带状态")


## 结束：待选清空、势力 AI 的队列空、还没付的预约不会再付
func test_finish_match_cancels_funding() -> void:
	ally.gold = 10
	ally.lumber = 10
	var camp = World.spawn_camp(LIGHT_CAMP, Vector2(600, 600), {"id": "finish_camp"})
	await frames(2)
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(640, 640))
	await frames(2)
	await _clear_camp(camp, hero)
	eq(techs.pending_count(), 1, "先有一次待选")
	var options: Array = techs.first_pending()["options"]
	var chosen := ""
	for key in options:
		var tech: Dictionary = DataRegistry.get_ally_tech(String(key))
		if int(tech.get("ally_cost", {}).get("gold", 0)) > 0:
			chosen = String(key)
			ok(techs.choose(chosen), "选一张要攒钱的：%s" % chosen)
			break
	ok(chosen != "", "抽到的三张里有要攒钱的")
	eq(ally_ai.funding_queue().size(), 1, "势力 AI 有一笔预约")
	techs.finish_match()
	eq(techs.pending_count(), 0, "待选清空")
	eq(ally_ai.funding_queue().size(), 0, "势力 AI 的预约被撤掉")
	ally.gold = 1000
	ally.lumber = 1000
	ally_ai.think()
	eq(blueprints.phase_of(chosen), "", "撤掉的预约不会再开工")
	ok(not techs.choose(String(options[0])), "结束后选卡不再有结果")


## 改了数据行为跟着变：supply_light 的金改成 99 以后，选它给 99 金
func test_tuning_changes_behavior() -> void:
	var before_gold: int = ally.gold
	var result: Dictionary = _tuning.set_value("ally_techs.techs.supply_light.effect.gold", 99.0, false)
	ok(bool(result.get("ok", false)), "改数据成功")
	ok(techs.grant("supply_light"), "拿到一小批补给")
	eq(ally.gold, before_gold + 99, "按新数据给 99 金")
	_tuning.reset_value("ally_techs.techs.supply_light.effect.gold", false)


## 目录：ally_cost 是 restart，lab_price 是 live
func test_catalog_paths() -> void:
	var gold_path := "ally_techs.techs.kobold_barracks.ally_cost.gold"
	ok(_tuning.has_path(gold_path), "ally_cost.gold 登记了")
	eq(float(_tuning.current_value(gold_path)), float(_tuning.default_value(gold_path)), "当前值和底表一致")
	var gold_entry: Dictionary = {}
	for entry in _tuning.entries():
		if String(entry.get("path", "")) == gold_path:
			gold_entry = entry
	eq(String(gold_entry.get("effect", "")), "restart", "ally_cost 标的是重开本局")
	var lab_path := "ally_techs.techs.kobold_barracks.lab_price"
	ok(_tuning.has_path(lab_path), "lab_price 登记了")
	var lab_entry: Dictionary = {}
	for entry in _tuning.entries():
		if String(entry.get("path", "")) == lab_path:
			lab_entry = entry
	eq(String(lab_entry.get("effect", "")), "live", "lab_price 标的是立刻生效")
