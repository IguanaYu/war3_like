extends "res://tests/support/test_case.gd"
## V3-08 第一块（队友科技：队友攒钱）。势力 AI 的攒钱预约：排队、先付先选的那笔、
## 已付的删不掉；攒钱期间不出兵不研究、房子照造；付清后工地出现、生产恢复。
## 蓝图卡的完整流程（选卡 → 等队友攒钱 → 付钱 → 工地 → 完工出狗头人）也在这里。

const AllyTechs := preload("res://scripts/systems/ally_techs.gd")
const AllyBlueprints := preload("res://scripts/systems/ally_blueprints.gd")
const FactionAIScript := preload("res://scripts/ai/faction_ai.gd")

const MAP := Rect2(0, 0, 1600, 1600)
const SITE := Rect2i(14, 44, 2, 2)

var ally: PlayerState
var ally_ai: FactionAIScript
var techs: AllyTechs
var blueprints: AllyBlueprints
var game: GameMock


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


func setup() -> void:
	World.reset()
	GameClock.reset()
	World.map_rect = MAP
	PathGrid.setup(MAP)
	World.rng.seed = 23
	ally = World.add_player(World.TEAM_ALLY, "human", 0, 0)
	var hall := World.spawn_building("hu_town_hall", ally, Rect2i(10, 10, 4, 4), 1.0)
	ally_ai = FactionAIScript.new()
	ally_ai.configure("human")
	ally_ai.player = ally
	ally_ai.hall = hall
	ally_ai.rally_point = Vector2(1000, 400)
	hall.rally_point = ally_ai.rally_point
	World.add_level_node(ally_ai)
	ally_ai.set_physics_process(false)
	ally_ai.target_workers = 0   # 不补农民，别让补农民的开销搅了攒钱的账（要在 add 之后设，_ready 会重读默认值）
	# 建造规则表里的几样都摆好，攒钱期间的思考不会再往别的建筑花钱
	World.spawn_building("hu_barracks", ally, Rect2i(20, 20, 3, 3), 1.0)
	World.spawn_building("hu_blacksmith", ally, Rect2i(30, 20, 3, 3), 1.0)
	World.spawn_building("hu_altar_of_kings", ally, Rect2i(40, 20, 3, 3), 1.0)
	ally.food_cap = 50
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


func teardown() -> void:
	super.teardown()
	if is_instance_valid(game):
		game.free()
	game = null
	techs = null
	blueprints = null
	World.reset()


# ---------------------------------------------------------------------------
# 势力 AI 的攒钱预约
# ---------------------------------------------------------------------------

## 登记两笔：预约号不重复、队列按登记先后、funding_queue 是纯值、没付的能撤、号是乱的不崩
func test_funding_queue_basics() -> void:
	var calls: Array[String] = []
	var id_a := ally_ai.request_funding({"gold": 100, "lumber": 0}, "甲", func() -> void: calls.append("甲"))
	var id_b := ally_ai.request_funding({"gold": 200, "lumber": 10}, "乙", func() -> void: calls.append("乙"))
	ok(id_a != id_b, "预约号不重复")
	var queue: Array = ally_ai.funding_queue()
	eq(queue.size(), 2, "队列里两笔")
	eq(String(queue[0]["label"]), "甲", "按登记先后")
	eq(int(queue[0]["cost"]["gold"]), 100, "金额抄走了")
	eq(int(queue[1]["cost"]["lumber"]), 10, "第二笔金额也对")
	queue[0]["cost"]["gold"] = 999
	eq(int(ally_ai.funding_queue()[0]["cost"]["gold"]), 100, "返回的是纯值，改了不影响队列")
	ally_ai.cancel_funding(id_b)
	eq(ally_ai.funding_queue().size(), 1, "没付的预约能撤")
	ally_ai.cancel_funding(id_b)
	ally_ai.cancel_funding(9999)
	eq(ally_ai.funding_queue().size(), 1, "撤不存在的号不崩")


## 攒够队首那笔才付：钱不够时不付、回调不调；付完队首下一轮才轮到第二笔
func test_think_pays_head_first() -> void:
	var calls: Array[String] = []
	ally.gold = 250
	ally.lumber = 0
	ally_ai.request_funding({"gold": 200, "lumber": 0}, "乙", func() -> void: calls.append("乙"))
	ally_ai.request_funding({"gold": 100, "lumber": 0}, "甲", func() -> void: calls.append("甲"))
	# 先登记乙再登记甲，队首是乙；乙要 200 加 60 周转 = 260，250 不够
	ally_ai.think()
	eq(calls, [] as Array[String], "钱不够不付")
	eq(ally.gold, 250, "没扣钱")
	eq(String(ally_ai.funding_queue()[0]["label"]), "乙", "队首还是乙")
	ally.gold = 400
	ally_ai.think()
	eq(calls, ["乙"] as Array[String], "先付队首的乙")
	eq(ally.gold, 200, "乙扣了 200")
	eq(String(ally_ai.funding_queue()[0]["label"]), "甲", "轮到甲")
	ally_ai.think()
	eq(calls, ["乙", "甲"] as Array[String], "付完乙才轮到甲")
	eq(ally.gold, 100, "甲扣了 100")
	eq(ally_ai.funding_queue().size(), 0, "队列空了")


## 付过的预约再撤是空操作：付完队首立刻撤它的号不崩也不影响下一笔
func test_cancel_after_paid_is_noop() -> void:
	var calls: Array[String] = []
	ally.gold = 400
	var id_a := ally_ai.request_funding({"gold": 100, "lumber": 0}, "甲", func() -> void: calls.append("甲"))
	var id_b := ally_ai.request_funding({"gold": 100, "lumber": 0}, "乙", func() -> void: calls.append("乙"))
	ally_ai.think()
	ally_ai.cancel_funding(id_a)
	eq(calls, ["甲"] as Array[String], "甲付过了")
	eq(ally.gold, 300, "只付了甲")
	ally_ai.think()
	eq(calls, ["甲", "乙"] as Array[String], "乙照付")
	ally_ai.cancel_funding(id_b)
	eq(ally_ai.funding_queue().size(), 0, "队列空了")


# ---------------------------------------------------------------------------
# 攒钱期间队友在干什么
# ---------------------------------------------------------------------------

## 队友只有一点钱时选军械工坊（150 金）：思考里不研究、不出兵、状态行写着在为科技攒钱；
## 钱够了下一次思考付钱、工地出现，再下一次恢复出兵
func test_funding_pauses_research_and_production() -> void:
	var forge: Node = null
	var barracks: Node = null
	for b in World.buildings_of(ally):
		if b.stats.key == "hu_blacksmith":
			forge = b
		if b.stats.key == "hu_barracks":
			barracks = b
	World.spawn_worker("hu_peasant", ally, Vector2(410, 1440))
	World.spawn_worker("hu_peasant", ally, Vector2(430, 1440))
	ally.gold = 200
	ally.lumber = 1000
	ok(techs.grant("armory"), "选了军械工坊（150 金）")
	# 200 金够研究和出兵（各自只要 100+60 / 135），不够付军械工坊（150+60）
	ally_ai.think()
	ok(String(ally_ai.status_line()).contains("队友科技"), "状态行上写着在为队友科技攒钱")
	eq(String(forge.researching), "", "不研究")
	eq(barracks.queue.size(), 0, "不出兵")
	eq(blueprints.phase_of("armory"), "", "没付钱就没有工地")
	ally.gold = 600
	ally_ai.think()
	eq(blueprints.phase_of("armory"), "WAITING_WORKER", "付了钱，工地记下了")
	ok(await wait_until(func() -> bool: return blueprints.phase_of("armory") == "BUILDING", 60), "工人到场开工")
	ally_ai.think()
	ok(barracks.queue.size() > 0, "付完钱的生产恢复了")


## 攒钱期间房子照造：人口压力大时，钱不够付科技也先造房子
func test_funding_keeps_houses_going() -> void:
	World.spawn_worker("hu_peasant", ally, Vector2(410, 1440))
	World.spawn_worker("hu_peasant", ally, Vector2(430, 1440))
	ally.food_cap = 4
	ally.gold = 160
	ally.lumber = 1000
	ok(techs.grant("armory"), "选了军械工坊")
	# 160 金：付军械工坊（150+60）不够，够造一座房子（80 金）
	ally_ai.think()
	var farm_under_construction := false
	for b in World.buildings_of(ally):
		if b.stats.key == "hu_farm" and not b.is_constructed:
			farm_under_construction = true
	ok(farm_under_construction, "钱不够付科技，房子照造")
	eq(ally_ai.funding_queue().size(), 1, "科技还在攒钱")


## 蓝图卡的完整流程：选卡先记"等队友攒钱"；付清后扣的是友军的金木；工地落在预留地上；
## 完工出狗头人；战报里有花费和效果
func test_blueprint_card_full_flow() -> void:
	var reports: Array[Dictionary] = []
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void: reports.append(payload))
	World.spawn_worker("hu_peasant", ally, Vector2(410, 1440))
	ally.gold = 100
	ally.lumber = 50
	ok(techs.grant("kobold_barracks"), "选了狗头人营房（120 金 20 木）")
	eq(String(techs.status_of("kobold_barracks")), "等队友攒钱", "没付钱时是等队友攒钱")
	eq(blueprints.phase_of("kobold_barracks"), "", "没付钱不开工")
	ally.gold = 500
	ally.lumber = 200
	ally_ai.think()
	eq(ally.gold, 380, "友军付了 120 金")
	eq(ally.lumber, 180, "友军付了 20 木")
	eq(blueprints.phase_of("kobold_barracks"), "WAITING_WORKER", "付清后记下工地")
	var building = null
	ok(await wait_until(func() -> bool: return _blueprint_building("kobold_barracks") != null, 60),
		"工人到场，工建在预留地上")
	building = _blueprint_building("kobold_barracks")
	if building == null:
		return
	eq(building.cells, SITE, "建筑落在预留地上")
	building.add_build_progress(18.0)
	ok(building.is_constructed, "补满工期（蓝图建筑 18 秒）后完工")
	eq(blueprints.get_building_detail(building)["reinforcement_alive"], 2, "完工来两个狗头人")
	eq(String(techs.status_of("kobold_barracks")), "已完工", "状态是已完工")
	var taken: Array = reports.filter(func(row: Dictionary) -> bool: return row.get("kind") == "tech_taken" \
		and String(row.get("source_id", "")) == "tech:kobold_barracks")
	ok(taken.size() >= 1, "有 tech_taken 战报")
	if not taken.is_empty():
		var labels: Array[String] = []
		for line in taken[0].get("lines", []):
			labels.append(String(line.get("label", "")))
		ok(labels.has("花费"), "战报里有花费行")
		ok(labels.has("效果"), "战报里有效果行")
		eq(String((taken[0]["lines"][0] as Dictionary).get("text", "")), "等队友攒钱", "没付钱时花费行写等队友攒钱")


## 场上蓝图 id 对应的那栋建筑（工地的 stats.key 是建筑 key，不是蓝图 id）
func _blueprint_building(id: String):
	var key := String(DataRegistry.get_blueprint(id).get("building_key", ""))
	for b in World.buildings_of(ally):
		if b.stats.key == key:
			return b
	return null
