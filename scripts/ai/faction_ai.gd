extends Node
## 势力 AI 的经济脑：补农民、分配采集、按建造规则表造建筑、生产、研究、升二本。
## 友方和敌方各一个实例，每 think_interval 秒思考一次。
## 军队什么时候进攻、什么时候回防是 PR4 的 ArmyBrain；这里只管把经济和科技跑起来。
## 用 World.add_level_node() 挂到世界下，重开关卡时自动释放。
##
## 思考顺序（每项都会花钱，排在前面的优先）：
##   1. 补农民、给闲着的工人派活、给没人建的工地派人
##   2. 队友科技的攒钱预约（V3-08）：队首那笔攒够就付钱并回调；队列非空时生产和研究暂停
##   3. 建造规则表：人口不够先造房子，然后兵营 -> 升二本 -> 铁匠铺 / 战争磨坊 -> 祭坛 -> 法师建筑 -> 塔
##      钱不够就"攒钱"（_saving_for），攒钱期间生产和研究暂停，房子照造
##   4. 研究、生产
##      混合敌军的关卡（V3-11）：出兵时给波次导演留 reserve_food 人口

const WorkerScript := preload("res://scripts/units/worker.gd")
const BuildingScript := preload("res://scripts/buildings/building.gd")

## 模拟和调试用的日志，例如 "human 开始建造 兵营"
signal report(message: String)

## 两个势力各用哪套建筑和兵种。army 是按科技等级分的出兵权重表
const FACTIONS := {
	"human": {
		"worker": "hu_peasant", "hall": "hu_town_hall", "house": "hu_farm", "barracks": "hu_barracks",
		"smith": "hu_blacksmith", "caster_house": "hu_arcane_sanctum", "tower": "hu_guard_tower",
		"altar": "hu_altar_of_kings",
		"army": {
			1: [["hu_footman", 3], ["hu_rifleman", 2]],
			2: [["hu_footman", 2], ["hu_rifleman", 2], ["hu_priest", 1], ["hu_sorceress", 1]],
		},
	},
	"orc": {
		"worker": "or_peon", "hall": "or_great_hall", "house": "or_orc_burrow", "barracks": "or_barracks",
		"smith": "or_war_mill", "caster_house": "or_spirit_lodge", "tower": "or_watch_tower",
		"altar": "or_altar_of_storms",
		"army": {
			1: [["or_grunt", 3], ["or_headhunter", 2]],
			2: [["or_grunt", 2], ["or_headhunter", 2], ["or_shaman", 1]],
		},
	},
}

## 攒钱买某样东西时，手里还要留这么多金子周转（补农民、造房子）
const SAVING_BUFFER := 60
## 建筑选址的外扩格数。每栋建筑周围 2 格内不能有别的障碍，所以任意两栋建筑之间、
## 建筑和树之间至少留 64 像素。留 1 格（32 像素）时，派去施工的工人会被来往的采集工人
## 堵在缝里走不动（模拟实测卡了 50 秒）
const SITE_MARGIN := 2
## 同一种建筑找不到工地时，两次报告之间至少隔这么多秒（V4-04）
const NO_SITE_REPORT_SECONDS := 30.0

var player: PlayerState
var hall: BuildingScript               # 主基地
var rally_point := Vector2.ZERO        # 新兵集合点，由关卡设置
var _blueprint_reserved_sites: Array = []   # 蓝图建筑的预留地（V2-03，普通选址避开）
var faction: String = "human"
var think_interval: float = 2.0
var target_workers: int = 9            # 农民最多养到多少个
var gold_workers: int = 5              # 其中几个采金，其余伐木
var lumber_full: float = 300.0         # 木头攒到这么多就不补砍树的农民，花了再补（V4-02）
var tier2_minute: float = 3.0          # 开局第几分钟开始攒钱升二本
var food_margin: int = 6               # 剩余人口少于这个数就造房子
var army_cap: int = 12                 # 没有进攻任务时最多养这么多兵；PR4 的军队大脑会放开
var army_cap_t1: int = 12              # 一本时的兵力上限（关卡配置可以覆盖）
var army_cap_t2: int = 24              # 二本时的
var reserve_food: int = 0              # 给波次导演留的人口（V3-11 混合敌军）；0 = 不留，行为和原来一样
var expansion_hall: Node = null        # 分矿大厅（V3-16），建好才有效
var expansion_workers: int = 0         # 其中几个农民归分矿

## 关卡配置（data/levels.json 的 sides.X.ai）可以覆盖的参数，按类型分开，覆盖时好转换
const INT_FIELDS := ["target_workers", "gold_workers", "food_margin", "army_cap_t1", "army_cap_t2", "reserve_food"]
const FLOAT_FIELDS := ["think_interval", "tier2_minute", "lumber_full"]

var _cfg: Dictionary = {}
var _rules: Array = []                 # 建造规则表
var _timer: float = 1.0
var _saving_for: String = ""           # 正在攒钱要买的东西（建筑 key 或 "tier2"）
var _forest_rects: Array[Rect2i] = []
var _funding: Array[Dictionary] = []   # 队友科技的攒钱预约（V3-08），按登记先后排队
var _funding_next_id: int = 1          # 预约号，从 1 起递增
var _keep_clear: Array = []            # [{pos, radius}]：这些点附近不给工地（V3-11 波次路线的入口和路点）
var _no_site_report_at: Dictionary = {}   # {建筑 key: 上一次报"找不到地方建"的时刻}（V4-04）


## 加入场景树之前调用
func configure(faction_name: String) -> void:
	faction = faction_name
	_cfg = FACTIONS[faction_name]
	_build_rules()


func _ready() -> void:
	_load_defaults()
	for resource in World.resource_nodes:
		if resource.resource_kind() == "lumber":
			_forest_rects.append(resource.cells)
	World.unit_trained.connect(_on_unit_trained)
	EventBus.tier_changed.connect(_on_tier_changed)


## 从 data/constants.json 的 ai 一节读默认参数
func _load_defaults() -> void:
	var c: Dictionary = DataRegistry.constants.get("ai", {})
	think_interval = float(c.get("think_interval", 2.0))
	target_workers = int(c.get("target_workers", 9))
	gold_workers = int(c.get("gold_workers", 5))
	lumber_full = float(c.get("lumber_full", 300.0))
	tier2_minute = float(c.get("tier2_minute", 3.0))
	food_margin = int(c.get("food_margin", 6))
	army_cap_t1 = int(c.get("army_cap_t1", 12))
	army_cap_t2 = int(c.get("army_cap_t2", 24))
	reserve_food = int(c.get("reserve_food", 0))
	army_cap = army_cap_t1


## 调数值页面改了 AI 参数之后重读默认值（见 unit.gd 的 refresh_from_data）。
## 关卡配置里的覆盖由 main.gd 紧接着用 apply_overrides() 再叠一遍
func refresh_from_data() -> void:
	_load_defaults()
	army_cap = army_cap_t2 if player.tier >= 2 else army_cap_t1


## 用关卡配置覆盖参数。加进场景树之后调用（_ready 已经把默认值填好了）
func apply_overrides(values: Dictionary) -> void:
	for key in INT_FIELDS:
		if values.has(key):
			set(key, int(values[key]))
	for key in FLOAT_FIELDS:
		if values.has(key):
			set(key, float(values[key]))
	for key in values:
		if not (INT_FIELDS.has(key) or FLOAT_FIELDS.has(key)):
			push_warning("faction_ai: 不认识的参数 %s，忽略了" % key)
	army_cap = army_cap_t2 if player.tier >= 2 else army_cap_t1


func _physics_process(delta: float) -> void:
	_timer -= delta
	if _timer <= 0.0:
		_timer = think_interval
		think()


## 难度：采集倍率和思考频率。敌方用；友方保持 1.0
func set_difficulty(income_mult: float, interval: float) -> void:
	player.income_mult = income_mult
	think_interval = interval


## 存档（V3-19B）：只存它自己的几样——要养几个农民、采金采木的分工数、
## 它自己攒钱要买的东西、主基地的占地。攒钱队列不在这里：那些预约是队友科技和分矿
## 发起的，读档时由它们重新预约（号是新的），这里碰了会把刚挂好的预约冲掉。
## 思考计时器不存（几秒后自然到点）
func snapshot() -> Dictionary:
	var data := {"target_workers": target_workers, "gold_workers": gold_workers,
		"saving_for": String(_saving_for)}
	if is_instance_valid(hall):
		data["hall_cells"] = [hall.cells.position.x, hall.cells.position.y,
			hall.cells.size.x, hall.cells.size.y]
	return data


## 读档照着放回去。主基地换成放回来的新建筑（搭关卡的那座已经撤了）；
## 分矿大厅和农民数由分矿那一行交接，保留的工地由队友建筑那一行交接，这里都不碰
func restore(data: Dictionary) -> void:
	if data.is_empty():
		return
	target_workers = int(data.get("target_workers", target_workers))
	gold_workers = int(data.get("gold_workers", gold_workers))
	_saving_for = String(data.get("saving_for", ""))
	var cells: Array = data.get("hall_cells", [])
	if cells.size() == 4:
		for b in World.buildings:
			if is_instance_valid(b) and not b.dead \
					and b.cells == Rect2i(int(cells[0]), int(cells[1]), int(cells[2]), int(cells[3])):
				hall = b
				break


# ---------------------------------------------------------------------------
# 思考
# ---------------------------------------------------------------------------

func think() -> void:
	if hall == null or not is_instance_valid(hall) or hall.dead:
		hall = _find_hall()
		if hall == null:
			return
	_tick_workers()
	var funding := _tick_funding()
	_tick_construction()
	if funding:
		# 队友科技的预约排在最前：队首那笔没付清以前不出兵、不研究（房子和农民照常）。
		# 付掉最后一笔的这一次思考里队列已经空了，就不用再写状态行
		if not _funding.is_empty():
			_saving_for = "队友科技：" + String(_funding[0]["label"])
	else:
		_tick_research()
		_tick_production()


## 登记一笔要攒的钱（V3-08，队友科技）。登记以后 AI 先攒它：攒够以前不出兵、不研究，房子和农民照常。
## 攒够了 AI 自己扣钱，然后调 on_funded()。同时攒几笔时按登记的先后排队。返回预约号
func request_funding(cost: Dictionary, label: String, on_funded: Callable) -> int:
	var id := _funding_next_id
	_funding_next_id += 1
	_funding.append({"id": id, "label": label,
		"cost": {"gold": int(cost.get("gold", 0)), "lumber": int(cost.get("lumber", 0))},
		"on_funded": on_funded})
	return id


## 撤掉一笔还没付的预约（关卡结束时用）。已经付过钱的删不掉：付钱时它已经出队了
func cancel_funding(id: int) -> void:
	for i in _funding.size():
		if int(_funding[i]["id"]) == id:
			_funding.remove_at(i)
			return


## 还没付的预约，按付钱的先后（纯值，调用方改了不影响队列）
func funding_queue() -> Array:
	var result: Array = []
	for entry in _funding:
		result.append({"id": int(entry["id"]), "label": String(entry["label"]),
			"cost": (entry["cost"] as Dictionary).duplicate()})
	return result


## 队友科技的攒钱（V3-08）。队列空返回 false；队首那笔攒够（手上还要留 SAVING_BUFFER 周转）
## 就扣钱、出队、报一条日志、调它的 on_funded。只要队列非空就返回 true，生产和研究都让路
func _tick_funding() -> bool:
	if _funding.is_empty():
		return false
	var head: Dictionary = _funding[0]
	var cost: Dictionary = head["cost"]
	var gold_cost := int(cost.get("gold", 0))
	var lumber_cost := int(cost.get("lumber", 0))
	if player.can_afford(gold_cost + SAVING_BUFFER, lumber_cost):
		_funding.pop_front()
		player.spend(gold_cost, lumber_cost)
		report.emit("%s 为%s花了 %d 金 %d 木" % [faction, String(head["label"]), gold_cost, lumber_cost])
		head["on_funded"].call()
	return true


## 补农民、分配采集、给没人建的工地派人
func _tick_workers() -> void:
	var workers := _workers()
	# 补农民：队列里已经排着就不重复排。木头够了（lumber_full 以上）就不补砍树的农民，花了再补；
	# 采金的农民不够时照补（V4-02）
	if workers.size() < target_workers and hall.is_constructed and not hall.queue.has(_cfg["worker"]) \
			and (_short_of_miners(workers) or player.lumber < lumber_full):
		var w := DataRegistry.get_unit(_cfg["worker"])
		if player.food_used + World.queued_food(player) + w.food <= player.food_cap and player.can_afford(w.gold, w.lumber):
			hall.queue_unit(_cfg["worker"])
	# 分矿的农民（V3-16）：编号排在最后的 expansion_workers 个去采分矿（建好才算）。
	# 这一段先算好起点，下面的主基地分配跳过他们；分矿没了以后他们下一轮自然被派回主基地
	var expansion_start := -1
	var mine: Node = null
	if expansion_hall != null and is_instance_valid(expansion_hall) and not expansion_hall.dead \
			and expansion_hall.is_constructed and expansion_workers > 0:
		expansion_start = maxi(0, workers.size() - expansion_workers)
		mine = World.hall_mine(expansion_hall)
		if mine == null:
			expansion_start = -1
	# 分配采集：编号靠前的采金，其余伐木。已经在干该干的活的不打扰
	# （在野怪的矿上采金的算没干该干的活，下一轮派回自己的矿，V4-02）
	var has_gold := World.find_owned_gold(player, hall.center()) != null
	var has_lumber := World.find_resource("lumber", hall.center(), 1600.0) != null
	for i in workers.size():
		var w = workers[i]
		if w.is_constructing() or w.job == WorkerScript.Job.TO_DEPOT:
			continue
		if i >= expansion_start and expansion_start >= 0:
			continue
		var want := "gold" if has_gold and (i < gold_workers or not has_lumber) else "lumber"
		if w.is_busy() and w.resource_type == want \
				and (want != "gold" or World.is_owned_gold(player, w.resource_node)):
			continue
		_assign_gather(w, want, i)
	# 分矿的农民：已经在分矿干活的不打扰，其余的派过去，交付点用分矿大厅
	if expansion_start >= 0:
		for i in range(expansion_start, workers.size()):
			var w = workers[i]
			if w.is_constructing() or w.job == WorkerScript.Job.TO_DEPOT:
				continue
			if w.is_busy() and w.resource_type == "gold" and w.depot == expansion_hall:
				continue
			w.order_gather(mine, expansion_hall, i % 4)
	# 建到一半没人管的建筑（建造者死了或被叫走）：再派一个
	for b in World.buildings_of(player):
		if not b.is_constructed and b.builders.is_empty():
			var builder = _pick_builder(workers, b.rect())
			if builder != null:
				builder.order_construct(b)


## 采金的农民够不够（V4-02）：主基地的 gold_workers 个，分矿开着时再加归分矿的 expansion_workers 个。
## 不够的时候不管木头多少都补农民
func _short_of_miners(workers: Array) -> bool:
	var want := gold_workers
	if expansion_hall != null and is_instance_valid(expansion_hall) and not expansion_hall.dead \
			and expansion_hall.is_constructed:
		want += expansion_workers
	return workers.size() < want


## 按规则表从上往下找第一件该做且还没做的事
func _tick_construction() -> void:
	_saving_for = ""
	var has_gold := World.find_owned_gold(player, hall.center()) != null
	var has_lumber := World.find_resource("lumber", hall.center(), 2400.0) != null
	var reserve := SAVING_BUFFER if has_gold else 0
	for rule in _rules:
		if not rule["when"].call():
			continue
		var key: String = rule["key"]
		var done := player.tier >= 2 if key == "tier2" else World.count_buildings(player, key, true) >= int(rule["max"])
		if done:
			continue
		if key != "tier2" and not _requirements_met(key):
			continue
		if key == "tier2" and hall.is_busy():
			continue
		var gold_cost := 0
		var lumber_cost := 0
		if key == "tier2":
			var next := DataRegistry.get_building(hall.stats.upgrades_to)
			gold_cost = next.gold
			lumber_cost = next.lumber
		else:
			var b := DataRegistry.get_building(key)
			gold_cost = b.gold
			lumber_cost = b.lumber
		if not player.can_afford(gold_cost + reserve, lumber_cost):
			# 缺的资源已经采空时，先做手头买得起的事，等新的收入再看。
			var shortage_is_final := (player.gold < gold_cost and not has_gold) \
				or (player.lumber < lumber_cost and not has_lumber)
			if not shortage_is_final and not rule.get("urgent", false):
				_saving_for = key
				return
			continue
		if key == "tier2":
			if hall.start_hall_upgrade():
				report.emit("%s 开始升二本" % faction)
			return
		if _start_building(key):
			return


func _tick_research() -> void:
	if _saving_for != "":
		return
	for b in World.buildings_of(player):
		if not b.is_constructed or b.stats.researches.is_empty() or b.is_busy():
			continue
		for key in b.stats.researches:
			if b.can_start_research(key) and player.gold >= _research_cost(key) + SAVING_BUFFER:
				b.start_research(key)
				report.emit("%s 开始研究 %s %d 级" % [faction, _upgrade_name(key), player.upgrade_level(key) + 1])
				return


func _tick_production() -> void:
	if _saving_for != "":
		return
	var army := _army_count()
	if army >= army_cap:
		return
	for b in World.buildings_of(player):
		# 主基地只出农民；队列里排 2 个就够了，钱留着干别的
		if not b.is_constructed or b.stats.trains.is_empty() or b.stats.is_depot or b.queue.size() >= 2:
			continue
		var key := _pick_unit(b)
		# 给波次导演留人口（V3-11）：空闲人口扣掉排队中的和这一个，不够留的数这一栋就不训，接着看下一栋
		# （和原来 queue_unit 因为人口不够失败以后一样；reserve_food 是 0 时这里判的就是 queue_unit 自己那条人口检查）
		if key != "" and player.food_cap - player.food_used - World.queued_food(player) - DataRegistry.get_unit(key).food < reserve_food:
			continue
		if key != "" and b.queue_unit(key):
			army += 1
		if army >= army_cap:
			return


# ---------------------------------------------------------------------------
# 内部
# ---------------------------------------------------------------------------

func _build_rules() -> void:
	var barracks: String = _cfg["barracks"]
	var house: String = _cfg["house"]
	_rules = [
		# 人口快满了：最急，攒钱期间也照造。但同一时间只造一个，
		# 否则上一个还没建完、人口还是不够，AI 会一单接一单地下单
			{"key": house, "max": 99, "urgent": true,
				"when": func() -> bool:
					return player.food_cap - player.food_used < food_margin + reserve_food and not _has_one_under_construction(house)},
		{"key": barracks, "max": 1, "when": func() -> bool: return true},
		{"key": "tier2", "max": 1,
			"when": func() -> bool: return GameClock.now >= tier2_minute * 60.0 and World.has_building(player, barracks)},
		{"key": _cfg["smith"], "max": 1, "when": func() -> bool: return World.has_building(player, barracks)},
		# 祭坛只有友方需要（英雄复活点）
		{"key": _cfg["altar"], "max": 1,
			"when": func() -> bool: return player.team == World.TEAM_ALLY and World.has_building(player, barracks)},
		{"key": _cfg["caster_house"], "max": 1, "when": func() -> bool: return player.tier >= 2},
		{"key": _cfg["tower"], "max": 2, "when": func() -> bool: return player.tier >= 2},
		{"key": barracks, "max": 2, "when": func() -> bool: return player.tier >= 2},
	]


## 这栋建筑的科技前置（科技等级、前置建筑）是否满足
func _requirements_met(key: String) -> bool:
	var b := DataRegistry.get_building(key)
	if player.tier < b.requires_tier:
		return false
	for req in b.requires_buildings:
		if not World.has_building(player, req):
			return false
	return true


## 是否有某 key 的建筑正在建（工地已经放下、还没建好）
func _has_one_under_construction(key: String) -> bool:
	return World.count_buildings(player, key, true) > World.count_buildings(player, key, false)


func _workers() -> Array:
	var result: Array = []
	for u in World.alive_units_of(player):
		if u.stats.kind == "worker":
			result.append(u)
	return result


func _army_count() -> int:
	var n := 0
	# 人口是 0 的战斗单位不占常规养兵名额（V3-13 起按数据判断：狗头人援军、雇佣兵都是，
	# 不再写死狗头人的 key，买了雇佣兵队友自己的兵照常训练）；波次导演的驻军和波次的兵也不占（V3-11）
	for u in World.alive_units_of(player):
		if u.stats.kind == "unit" and u.stats.food > 0 and not u.scripted:
			n += 1
	return n


func _find_hall() -> BuildingScript:
	for b in World.buildings_of(player):
		if b.is_constructed and b.stats.is_main_hall:
			return b
	return null


## 给工人派采集任务。kind = "gold" / "lumber"。金矿只去自己的（大厅旁的，V4-02），伐木找最近的树；
## 要的那种没有了就换成另一种。已经在采这个点的（伐木是同一类）不打扰
func _assign_gather(w, kind: String, index: int) -> void:
	var node = _gather_node(kind, w.global_position)
	if node == null:
		node = _gather_node("lumber" if kind == "gold" else "gold", w.global_position)
	if node == null:
		return
	if w.is_busy() and w.resource_type == node.resource_kind() \
			and (node.resource_kind() != "gold" or w.resource_node == node):
		return
	# 采金送到离矿最近的大厅（分矿的矿送分矿大厅），伐木照旧送主基地
	var depot = hall if node.resource_kind() == "lumber" else World.nearest_depot(player, node.center())
	w.order_gather(node, depot, index % 4)


## 离 from 最近的采集点：金矿只认自己大厅旁的，树找最近的。附近没有返回 null
func _gather_node(kind: String, from: Vector2) -> Node:
	if kind == "gold":
		return World.find_owned_gold(player, from, 2400.0)
	return World.find_resource("lumber", from, 2400.0)


## 优先派能走到工地的伐木工，手里背着资源的不叫。
func _pick_builder(workers: Array, site: Rect2) -> Node:
	for round_index in range(2):
		var best: Node = null
		var best_dist := INF
		for w in workers:
			if w.is_constructing() or w.job == WorkerScript.Job.TO_DEPOT:
				continue
			# 第一轮只找伐木的（采金的最好别动，保证金币收入），第二轮随便
			if round_index == 0 and w.resource_type != "lumber":
				continue
			var approach := BuildingScript.approach_rect(site, w.global_position, 22.0)
			var d: float = w.global_position.distance_squared_to(approach)
			if d < best_dist and PathGrid.has_path(w.global_position, approach):
				best_dist = d
				best = w
		if best != null:
			return best
	return null


## 按权重随机挑一个这栋建筑能训练的单位；都训练不了返回 ""
func _pick_unit(b: BuildingScript) -> String:
	var table: Array = _cfg["army"].get(player.tier, _cfg["army"][1])
	var options: Array = []
	var total := 0
	for entry in table:
		if b.can_queue_unit(entry[0]):
			options.append(entry)
			total += int(entry[1])
	if options.is_empty():
		return ""
	var roll := World.rng.randi_range(1, maxi(1, total))
	for entry in options:
		roll -= int(entry[1])
		if roll <= 0:
			return entry[0]
	return options[0][0]


## 花钱、找地、派人，放下一栋建筑的工地。返回 false = 没成功（钱没扣）
func _start_building(key: String) -> bool:
	var cost := DataRegistry.get_building(key)
	var workers := _workers()
	if workers.is_empty():
		return false
	var site := _find_site(cost.size)
	if site == Rect2i():
		# 找不到工地不每次思考都报（V4-04 起要塞把大厅周围塞满，人口一到上限造房规则每次都触发）：
		# 同一种建筑 30 秒以内只报一次。读档以后清零，不用存
		var key_now := GameClock.now
		if key_now < float(_no_site_report_at.get(key, -INF)) + NO_SITE_REPORT_SECONDS:
			return false
		_no_site_report_at[key] = key_now
		report.emit("%s 找不到地方建 %s" % [faction, cost.name_cn])
		return false
	var builder = _pick_builder(workers, PathGrid.cells_to_rect(site))
	if builder == null:
		return false
	if not player.spend(cost.gold, cost.lumber):
		return false
	var building := World.spawn_building(key, player, site, 0.0)
	builder.order_construct(building)
	_saving_for = ""
	report.emit("%s 开始建造 %s" % [faction, cost.name_cn])
	return true


## 在主基地周围找一块空地：外扩 SITE_MARGIN 格都要空、离主基地 520 像素内、和主基地之间走得通。
## 建筑会朝着集结点那一侧长。找不到返回空的 Rect2i
func _find_site(size: Vector2i) -> Rect2i:
	var toward := (rally_point - hall.center()).normalized()
	var anchor := PathGrid.to_cell(hall.center() + toward * 176.0)
	var from := hall.approach_point(rally_point, 24.0)
	for r in range(0, 18):
		for cell in _ring(anchor, r):
			var site := Rect2i(cell, size)
			if _site_ok(site, from):
				return site
	return Rect2i()


func _site_ok(site: Rect2i, from: Vector2) -> bool:
	if not PathGrid.is_rect_free(site, SITE_MARGIN):
		return false
	# 蓝图预留地：普通选址不占用（V2-03）
	for reserved in _blueprint_reserved_sites:
		if site.intersects(reserved):
			return false
	# 树被砍光后也给原来的林区留出通道。
	for forest in _forest_rects:
		if site.intersects(forest):
			return false
	var c := PathGrid.cells_to_rect(site).get_center()
	if c.distance_to(hall.center()) > 520.0:
		return false
	# 保护未清的据点：工地最近点离据点中心小于 arena_radius + 32 就拒绝（V2-05；
	# V3-03 起每个营地都有档位，所有未清的据点周围都不许普通选址）
	var site_rect: Rect2 = PathGrid.cells_to_rect(site)
	# 波次路线的入口和路点附近不给工地，别把自己的出击路口盖住（V3-11）
	for keep: Dictionary in _keep_clear:
		if site_rect.grow(float(keep["radius"])).has_point(keep["pos"]):
			return false
	for camp in World.camps:
		if not is_instance_valid(camp) or camp.is_captured:
			continue
		var nearest: Vector2 = site_rect.position + (camp.global_position - site_rect.position).clamp(Vector2.ZERO, site_rect.size)
		if nearest.distance_to(camp.global_position) < camp.arena_radius + 32.0:
			return false
	# 放下去之前先确认主基地到它门口有路（放下去它自己就是障碍了）
	var entry := c + (hall.center() - c).normalized() * (maxf(site.size.x, site.size.y) * 16.0 + 24.0)
	return PathGrid.has_path(from, entry)


## 离 center 切比雪夫距离正好为 r 的所有格子（中心附近、由近到远搜索用）
func _ring(center: Vector2i, r: int) -> Array:
	var result: Array = []
	if r == 0:
		result.append(center)
		return result
	for x in range(center.x - r, center.x + r + 1):
		result.append(Vector2i(x, center.y - r))
		result.append(Vector2i(x, center.y + r))
	for y in range(center.y - r + 1, center.y + r):
		result.append(Vector2i(center.x - r, y))
		result.append(Vector2i(center.x + r, y))
	return result


func _research_cost(key: String) -> int:
	return int(DataRegistry.upgrade_level_info(key, player.upgrade_level(key) + 1).get("gold", 0))


func _upgrade_name(key: String) -> String:
	return String(DataRegistry.const_value("upgrades.%s.name_cn" % key, key))


## 把蓝图建筑的全部预留地一次性设好（V2-03）。地面继续可走，只是普通选址避开
func set_blueprint_reserved_sites(sites: Array) -> void:
	_blueprint_reserved_sites = sites.duplicate()


## 波次路线的入口和路点附近不给工地（V3-11，level_builder 摆完混合敌军后调用）
func set_keep_clear(points: Array) -> void:
	_keep_clear = points.duplicate()


## 特殊工地入口（V2-03）：在预留地放下蓝图建筑并派工人。返回工地节点，没放下返回 null。
## 不调用常规 _start_building（那里有资源开支和自主选址）
func try_start_blueprint_building(building_key: String, site: Rect2i) -> Node:
	if player == null or hall == null or not is_instance_valid(hall) or hall.dead:
		return null
	if not _blueprint_reserved_sites.has(site) or not DataRegistry.is_blueprint_building(building_key):
		return null
	if not PathGrid.is_rect_free(site, 0):
		return null
	var workers := _workers()
	if workers.is_empty():
		return null
	var builder = _pick_builder(workers, PathGrid.cells_to_rect(site))
	if builder == null:
		return null
	var building := World.spawn_building(building_key, player, site, 0.0)
	builder.order_construct(building)
	return building


## 记下分矿大厅和归它的农民数（V3-16，expansions.gd 在完工 / 被拆时调）。
## hall 传 null（分矿没了）以后这些农民下一轮被派回主基地
func set_expansion(hall_node: Node, workers: int) -> void:
	expansion_hall = hall_node
	expansion_workers = workers


## 在指定地块放下工地并派人（V3-16，分矿大厅用）。钱已经付过了，这里不查预留地、不扣钱。
## 没放下（没有工人、地被占了）返回 null
func build_at_site(building_key: String, site: Rect2i) -> Node:
	if player == null or hall == null or not is_instance_valid(hall) or hall.dead:
		return null
	if not PathGrid.is_rect_free(site, 0):
		return null
	var workers := _workers()
	if workers.is_empty():
		return null
	var builder = _pick_builder(workers, PathGrid.cells_to_rect(site))
	if builder == null:
		return null
	var building := World.spawn_building(building_key, player, site, 0.0)
	builder.order_construct(building)
	report.emit("%s 开始建造分矿大厅" % faction)
	return building


# ---------------------------------------------------------------------------
# 信号处理
# ---------------------------------------------------------------------------

## 新单位出营。工人马上派活，不用等下一个思考周期
func _on_unit_trained(_building: Node, unit: Node) -> void:
	if unit.player != player or unit.stats.kind != "worker" or not is_instance_valid(hall) or hall.dead:
		return
	var gold_count := 0
	for w in _workers():
		if w.resource_type == "gold" and w.job != WorkerScript.Job.NONE:
			gold_count += 1
	var want := "gold" if gold_count < gold_workers else "lumber"
	if World.find_owned_gold(player, hall.center()) == null:
		want = "lumber"
	_assign_gather(unit, want, World.next_slot())


func _on_tier_changed(player_id: int, tier: int) -> void:
	if player_id == player.id and tier >= 2:
		army_cap = army_cap_t2
		report.emit("%s 升到二本（%s）" % [faction, GameClock.format(GameClock.now)])


## 调试和模拟日志用：一行状态
func status_line() -> String:
	return "%s 金%d 木%d 人口%d/%d 农%d 兵%d T%d%s" % [faction, player.gold, player.lumber,
		player.food_used, player.food_cap, _workers().size(), _army_count(), player.tier,
		" 攒钱中:" + _saving_for if _saving_for != "" else ""]
