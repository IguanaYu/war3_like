# PR2 AI 完整运营

> 状态：规格就绪，待执行。规模：大。前置：PR1 已完成并回写 `PROGRESS.md`。

## 1. 目标与边界

让两个 AI 势力**各自把一套 War3 经济从头跑到二本**，没有玩家参与。做完后：

- 金矿、树、岩石出现在地图上；农民会去采金、伐木、把资源送回主基地。
- 建筑可以建造：工人走到工地，建筑从一成血慢慢建满。
- 主基地能训练农民，兵营能出兵，队列、人口、退款都有。
- 铁匠铺能研究攻防升级；主基地能升二本。
- 势力 AI 会补农民、分配采集、按顺序造建筑、出兵、研究、升二本。
- **12 分钟双 AI 模拟**：双方都在 6 分钟左右升到二本，造出二本建筑和二本兵，农民全程有活干。
- `tools\verify.bat`：35 个脚本，48 项测试，988 次检查全过。

**这个 PR 里没有人打架。** AI 造出来的兵会走到集结点然后待命，进攻是 PR4 的事。英雄在这个 PR 里仍然只是个会走的单位。

## 2. 前置与必读

- `docs/plans/00_实施总纲.md` 第 5、6、7、8 节。
- `scripts/units/unit.gd` 的 4.2 到 4.4（指令、状态、移动）。工人是它的子类，会大量用到 `_follow_path`、`_path_to` 这些内部函数。
- PR1 的回执。

## 3. 文件清单

新建：

- `scripts/ai/faction_ai.gd`
- `scripts/buildings/building.gd`
- `scripts/buildings/building_overlay.gd`
- `scripts/buildings/resource_node.gd`
- `scripts/systems/level_builder.gd`
- `scripts/systems/sim_ai_vs_ai.gd`
- `scripts/units/worker.gd`
- `scenes/buildings/building.tscn`
- `scenes/dev/sim_ai_vs_ai.tscn`
- `scenes/resources/resource_node.tscn`
- `tests/cases/pr2/test_building.gd`
- `tests/cases/pr2/test_faction_ai.gd`
- `tests/cases/pr2/test_resource_and_worker.gd`

修改（整文件替换）：

- `data/constants.json`
- `scripts/core/world.gd`
- `scripts/systems/main.gd`
- `scripts/units/unit.gd`
- `scripts/units/unit_overlay.gd`
- `scenes/main.tscn`
- `tests/cases/pr0/test_data_and_core.gd`
- `tests/cases/pr1/test_unit_movement.gd`
- `tests/support/test_case.gd`

## 4. 设计

### 4.1 资源点 `ResourceNode`

一个脚本管三种东西，用 `World.spawn_resource(种类, 格子矩形, 总量)` 生成：

| 种类 | 占地 | 总量 | 采完之后 |
|---|---|---|---|
| 金矿 `GOLD` | 3×3 格 | 12000 | 留在原地，仍然是障碍，不能再采 |
| 树 `LUMBER` | 1×1 格 | 100 | 消失，格子变成可以走 |
| 岩石 `ROCK` | 矩形 | 无 | 纯地形 |

占的格子会标进寻路网格，同时有一个矩形的物理碰撞体。`harvest_point_near(位置, 槽位)` 返回资源周围一圈能站人的格子中心，按离工人由近到远排，`槽位 % 4` 轮着用，让几个工人分散站。

### 4.2 建筑 `Building`

原点在占地矩形的左上角，用 `World.spawn_building(key, 势力, 格子矩形, 初始进度)` 生成。进度传 1 表示一上来就是建好的（开局的主基地）。

| 功能 | 要点 |
|---|---|
| 建造 | 刚放下时 10% 血。工人每帧调 `add_build_progress(秒数)`。多个工人一起建会快，但收益递减：第 2 个出 60%，第 3 个出 36% |
| 人口 | 建成时把 `provides_food` 加到势力的 `food_cap` 上 |
| 生产 | 队列最多 5 个。**下单时扣钱，取消时退款**。训练完的新兵出现在朝集结点方向的墙外 |
| 能不能训练 | `can_queue_unit` 查六项：建好了、这栋建筑能训这个兵、队列没满、科技等级和前置建筑满足、**人口够**（已在场的 + 该势力**所有**建筑队列里排着的 + 这个兵）、钱够 |
| 研究 | `start_research("attack")`，费用和耗时读 `constants.json`。完成后 `World.apply_upgrades(势力)` 让在场单位立刻吃到加成 |
| 升二本 | `start_hall_upgrade()`。140 秒后主基地的数据换成 `hu_keep` / `or_stronghold`，血量按比例带过去，势力进入二本。首版只能升到二本 |

新兵出营时发 `World.unit_trained(建筑, 单位)`。如果出来的是农民，势力 AI 收到信号后马上派活；如果是战斗单位，自己走向集结点。

**人口检查要用所有建筑的队列。** 修复前只算本建筑的队列，两三个建筑各排一个兵，各自看都没超上限，一起出营就超了（模拟里出现过 78/71）。

### 4.3 工人 `Worker`

继承 `Unit`。不自动索敌。势力 AI 给它派活，之后自己循环：

```
        order_gather(资源点)                 order_construct(工地)
               │                                     │
               ▼                                     ▼
          TO_NODE ──走到──▶ WORKING ──采完──▶ TO_SITE ──走到──▶ CONSTRUCTING
          走到资源点      采矿 1 秒 / 砍树 4 秒          │                │
               │              │                      │          工地建好 / 没了
   资源没了：换最近的 │              背着 10 资源            │                │
   同类资源，没有就待命│                  │                └──── 去了就发现工地已经好了：回去接着采 ──┘
               ▼              ▼
             （循环）      TO_DEPOT ──走到主基地墙边──▶ 交付 ──▶ 回 TO_NODE
                            主基地没了：换最近的主基地
```

两条和普通单位不同的规则：

- **必须走到点。** 采集、交付、施工都把 `_path_to` 的第二个参数传 `false`，不走"离目的地 28 像素内就算到"的规则。
- **走完路径却没够着**（被挡后放弃）：最多重新走 6 次，超过就停下待命，等 AI 下次派活。

工人死亡时（PR3 起会死）会把自己从工地名单里去掉，AI 会另派一个人。

### 4.4 势力 AI `FactionAI`

友方和敌方各一个实例，用 `World.add_level_node()` 挂到世界下。每 2 秒思考一次，顺序固定：

| 步骤 | 做什么 |
|---|---|
| 1 补农民 | 不够 12 个就在主基地排一个（队列里已经有就不重复排） |
| 1 分配采集 | 按编号：前 5 个采金，其余伐木。已经在干该干的活的不打扰。手里背着资源的先让他送完 |
| 1 照看工地 | 有建到一半但没人的工地，派一个人去 |
| 2 建造 | 按下面的规则表，从上往下找第一件该做又没做的事 |
| 3 研究 | 铁匠铺 / 战争磨坊空闲、钱够，就研究下一级攻击或护甲 |
| 4 生产 | 每栋生产建筑队列里最多排 2 个。按权重随机挑一个能训的兵。兵力到上限就停 |

**建造规则表**（从上往下，排在前面的优先）：

| 顺序 | 建筑 | 条件 | 上限 |
|---|---|---|---|
| 1 | 人口建筑 | 剩余人口少于 6，且当前没有一栋正在建 | 不限 |
| 2 | 兵营 | 总是 | 1 |
| 3 | 升二本 | 第 3 分钟之后，且兵营已建成 | 1 |
| 4 | 铁匠铺 / 战争磨坊 | 兵营已建成 | 1 |
| 5 | 祭坛 | **只有友方**；兵营已建成 | 1 |
| 6 | 法师建筑（神秘圣地 / 灵魂归宿） | 二本 | 1 |
| 7 | 防御塔 | 二本 | 2 |
| 8 | 第二个兵营 | 二本 | 2 |

**攒钱**：轮到某件东西但钱不够时，AI 记下"_正在为它攒钱"，然后生产和研究暂停，直到买下它。人口建筑例外，攒钱期间照造。这样不会因为不停出兵而永远凑不齐升二本的 320 金。

**选址**（`_find_site`）：从主基地朝集结点方向 176 像素的地方开始，一圈一圈往外找。一块地要满足：

- 它自己加上周围 **2 格**全是空的。所以任意两栋建筑之间、建筑和树之间至少留 64 像素；
- 离主基地不超过 520 像素；
- 从主基地门口到它门口有路。

找到后：从伐木工人里挑离主基地最近的一个，扣钱，放下工地（进度 0），让工人去建。

留白为什么是 2 格而不是 1 格：1 格时建筑之间只有 32 像素的缝，派去施工的工人会被来回采集的工人堵在里面。模拟里有一栋农场因此用了 101 秒才建好。

### 4.5 开发地图 `LevelBuilder`

`scripts/systems/level_builder.gd` 全是静态函数。`build_dev_level()` 摆出这个 PR 和模拟用的地图，80×60 格（2560×1920 像素）：

- **友方**在左下角：主基地、下面的金矿、两片树林（左上方 18 棵，主基地右下方 12 棵）、集结点 `(900, 1150)`。
- 全图一共 78 棵树（7800 木）、2 座金矿（各 12000）、12 块岩石。
- **敌方**在右上角：布局是把友方的旋转 180°。集结点 `(1660, 770)`。
- 中间有几块岩石和几撮树，给 PR6 的野怪营地留位置。
- 每方开局 500 金 150 木、5 个农民、一个势力 AI。

PR7 会换成读关卡配置，但 `place_base()`（摆一个基地）这个函数会留着复用。

### 4.6 双 AI 模拟

`scenes/dev/sim_ai_vs_ai.tscn` 是这个 PR 的验收工具，之后**每个 PR 做完都要重跑**，确认没有把运营弄坏。它没有玩家：摆出开发地图，让两个 AI 跑 N 分钟，每分钟打印一行状态，最后做 20 条断言。

| 参数 | 作用 |
|---|---|
| `--minutes=12` | 跑几分钟游戏时间。默认 12 |
| `--verbose` | 打印 AI 的每一步决策（建造、研究、升级） |

加 `--headless --fixed-fps 60` 时全速快进，12 分钟游戏时间约 30 秒跑完；去掉就是真实速度，可以带窗口看。

随机种子是固定的，同样的代码重跑结果一样，所以下面的时间线可以逐项对照。

## 5. 代码

#### 新建的文件

共 13 个，全部原样录入：

- `scripts/ai/faction_ai.gd`
- `scripts/buildings/building.gd`
- `scripts/buildings/building_overlay.gd`
- `scripts/buildings/resource_node.gd`
- `scripts/systems/level_builder.gd`
- `scripts/systems/sim_ai_vs_ai.gd`
- `scripts/units/worker.gd`
- `scenes/buildings/building.tscn`
- `scenes/dev/sim_ai_vs_ai.tscn`
- `scenes/resources/resource_node.tscn`
- `tests/cases/pr2/test_building.gd`
- `tests/cases/pr2/test_faction_ai.gd`
- `tests/cases/pr2/test_resource_and_worker.gd`


##### `scripts/ai/faction_ai.gd`（新建，413 行）

```gdscript
extends Node
## 势力 AI 的经济脑：补农民、分配采集、按建造规则表造建筑、生产、研究、升二本。
## 友方和敌方各一个实例，每 think_interval 秒思考一次。
## 军队什么时候进攻、什么时候回防是 PR4 的 ArmyBrain；这里只管把经济和科技跑起来。
## 用 World.add_level_node() 挂到世界下，重开关卡时自动释放。
##
## 思考顺序（每项都会花钱，排在前面的优先）：
##   1. 补农民、给闲着的工人派活、给没人建的工地派人
##   2. 建造规则表：人口不够先造房子，然后兵营 -> 升二本 -> 铁匠铺 / 战争磨坊 -> 祭坛 -> 法师建筑 -> 塔
##      钱不够就"攒钱"（_saving_for），攒钱期间生产和研究暂停，房子照造
##   3. 研究、生产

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

var player: PlayerState
var hall: BuildingScript               # 主基地
var rally_point := Vector2.ZERO        # 新兵集合点，由关卡设置
var faction: String = "human"
var think_interval: float = 2.0
var target_workers: int = 12           # 农民养到多少个为止
var gold_workers: int = 5              # 其中几个采金，其余伐木
var tier2_minute: float = 3.0          # 开局第几分钟开始攒钱升二本
var food_margin: int = 6               # 剩余人口少于这个数就造房子
var army_cap: int = 12                 # 没有进攻任务时最多养这么多兵；PR4 的军队大脑会放开

var _cfg: Dictionary = {}
var _rules: Array = []                 # 建造规则表
var _timer: float = 1.0
var _saving_for: String = ""           # 正在攒钱要买的东西（建筑 key 或 "tier2"）


## 加入场景树之前调用
func configure(faction_name: String) -> void:
	faction = faction_name
	_cfg = FACTIONS[faction_name]
	_build_rules()


func _ready() -> void:
	var c: Dictionary = DataRegistry.constants.get("ai", {})
	think_interval = float(c.get("think_interval", 2.0))
	target_workers = int(c.get("target_workers", 12))
	gold_workers = int(c.get("gold_workers", 5))
	tier2_minute = float(c.get("tier2_minute", 3.0))
	food_margin = int(c.get("food_margin", 6))
	army_cap = int(c.get("army_cap_t1", 12))
	World.unit_trained.connect(_on_unit_trained)
	EventBus.tier_changed.connect(_on_tier_changed)


func _physics_process(delta: float) -> void:
	_timer -= delta
	if _timer <= 0.0:
		_timer = think_interval
		think()


## 难度：采集倍率和思考频率。敌方用；友方保持 1.0
func set_difficulty(income_mult: float, interval: float) -> void:
	player.income_mult = income_mult
	think_interval = interval


# ---------------------------------------------------------------------------
# 思考
# ---------------------------------------------------------------------------

func think() -> void:
	if hall == null or not is_instance_valid(hall) or hall.dead:
		hall = _find_hall()
		if hall == null:
			return
	_tick_workers()
	_tick_construction()
	_tick_research()
	_tick_production()


## 补农民、分配采集、给没人建的工地派人
func _tick_workers() -> void:
	var workers := _workers()
	# 补农民：队列里已经排着就不重复排
	if workers.size() < target_workers and hall.is_constructed and not hall.queue.has(_cfg["worker"]):
		var w := DataRegistry.get_unit(_cfg["worker"])
		if player.food_used + World.queued_food(player) + w.food <= player.food_cap and player.can_afford(w.gold, w.lumber):
			hall.queue_unit(_cfg["worker"])
	# 分配采集：编号靠前的采金，其余伐木。已经在干该干的活的不打扰
	var has_gold := World.find_resource("gold", hall.center(), 1600.0) != null
	for i in workers.size():
		var w = workers[i]
		if w.is_constructing() or w.job == WorkerScript.Job.TO_DEPOT:
			continue
		var want := "gold" if (has_gold and i < gold_workers) else "lumber"
		if w.is_busy() and w.resource_type == want:
			continue
		_assign_gather(w, want, i)
	# 建到一半没人管的建筑（建造者死了或被叫走）：再派一个
	for b in World.buildings_of(player):
		if not b.is_constructed and b.builders.is_empty():
			var builder = _pick_builder(workers, b.center())
			if builder != null:
				builder.order_construct(b)


## 按规则表从上往下找第一件该做且还没做的事
func _tick_construction() -> void:
	_saving_for = ""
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
		if not player.can_afford(gold_cost + SAVING_BUFFER, lumber_cost):
			# 钱不够：开始攒钱。规则表里靠后的东西、生产和研究都先让路
			if not rule.get("urgent", false):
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
				return player.food_cap - player.food_used < food_margin and not _has_one_under_construction(house)},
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
	for u in World.alive_units_of(player):
		if u.stats.kind == "unit":
			n += 1
	return n


func _find_hall() -> BuildingScript:
	for b in World.buildings_of(player):
		if b.is_constructed and b.stats.is_main_hall:
			return b
	return null


## 给工人派采集任务。kind = "gold" / "lumber"
func _assign_gather(w, kind: String, index: int) -> void:
	var node = World.find_resource(kind, w.global_position, 2400.0)
	if node != null:
		w.order_gather(node, hall, index % 4)


## 挑一个工人去干活：优先找伐木的、离 near 最近的，手里背着资源的不叫
func _pick_builder(workers: Array, near: Vector2) -> Node:
	for round_index in range(2):
		var best: Node = null
		var best_dist := INF
		for w in workers:
			if w.is_constructing() or w.job == WorkerScript.Job.TO_DEPOT:
				continue
			# 第一轮只找伐木的（采金的最好别动，保证金币收入），第二轮随便
			if round_index == 0 and w.resource_type != "lumber":
				continue
			var d: float = w.global_position.distance_to(near)
			if d < best_dist:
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
	var builder = _pick_builder(workers, hall.center())
	if builder == null:
		return false
	var site := _find_site(cost.size)
	if site == Rect2i():
		report.emit("%s 找不到地方建 %s" % [faction, cost.name_cn])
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
	var c := PathGrid.cells_to_rect(site).get_center()
	if c.distance_to(hall.center()) > 520.0:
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


# ---------------------------------------------------------------------------
# 信号处理
# ---------------------------------------------------------------------------

## 新单位出营。工人马上派活，不用等下一个思考周期
func _on_unit_trained(_building: Node, unit: Node) -> void:
	if unit.player != player or unit.stats.kind != "worker":
		return
	var gold_count := 0
	for w in _workers():
		if w.resource_type == "gold" and w.job != WorkerScript.Job.NONE:
			gold_count += 1
	var want := "gold" if gold_count < gold_workers else "lumber"
	if World.find_resource("gold", hall.center(), 1600.0) == null:
		want = "lumber"
	_assign_gather(unit, want, World.next_slot())


func _on_tier_changed(player_id: int, tier: int) -> void:
	if player_id == player.id and tier >= 2:
		army_cap = int(DataRegistry.const_value("ai.army_cap_t2", 24))
		report.emit("%s 升到二本（%s）" % [faction, GameClock.format(GameClock.now)])


## 调试和模拟日志用：一行状态
func status_line() -> String:
	return "%s 金%d 木%d 人口%d/%d 农%d 兵%d T%d%s" % [faction, player.gold, player.lumber,
		player.food_used, player.food_cap, _workers().size(), _army_count(), player.tier,
		" 攒钱中:" + _saving_for if _saving_for != "" else ""]
```


##### `scripts/buildings/building.gd`（新建，362 行）

```gdscript
extends StaticBody2D
## 建筑：建造进度、血量、人口、生产队列、研究升级、主基地升级。
## 原点在占地矩形的左上角。生成用 World.spawn_building()，不要直接 instantiate。
## 防御塔攻击、受伤和摧毁在 PR3 加。
##
## 生产和研究的钱都是下单时扣、取消时退。

signal completed(building: Node)
signal destroyed(building: Node)

const QUEUE_MAX := 5
## 刚放下的建筑只有 10% 血，随建造进度涨满
const START_HP_RATIO := 0.1
## 多个工人一起建不是线性加速：第 2 个工人出 60%，第 3 个 36%……
const EXTRA_BUILDER_EFFICIENCY := 0.6

@onready var body_sprite: Sprite2D = $Body
@onready var collision: CollisionShape2D = $CollisionShape2D
@onready var overlay: Node2D = $Overlay

var stats: BuildingStats
var player: PlayerState
var cells := Rect2i()               # 占地格
var progress: float = 0.0           # 0~1
var is_constructed: bool = false
var hp: float = 1.0
var dead: bool = false
var rally_point := Vector2.ZERO     # 新兵出来后去哪
var queue: Array[String] = []       # 生产队列里排着的单位 key
var researching: String = ""        # 正在研究的升级 key，"" = 没在研究
var upgrading_to: String = ""       # 主基地正在升级成哪个建筑
var builders: Array = []            # 正在参与建造的工人

var _train_left: float = 0.0
var _train_total: float = 0.0
var _research_left: float = 0.0
var _research_total: float = 0.0


# ---------------------------------------------------------------------------
# 生命周期
# ---------------------------------------------------------------------------

## 加入场景树之前调用。start_progress = 1 表示一上来就是建好的（开局的主基地）
func setup(stats_key: String, owner_player: PlayerState, cell_rect: Rect2i, start_progress: float = 0.0) -> void:
	stats = DataRegistry.get_building(stats_key)
	player = owner_player
	cells = cell_rect
	progress = clampf(start_progress, 0.0, 1.0)
	hp = float(stats.hp) * (START_HP_RATIO + (1.0 - START_HP_RATIO) * progress)
	position = PathGrid.cells_to_rect(cell_rect).position
	var r := PathGrid.cells_to_rect(cell_rect)
	rally_point = r.get_center() + Vector2(0.0, r.size.y * 0.5 + 96.0)


func _ready() -> void:
	var size := PathGrid.cells_to_rect(cells).size
	var shape := RectangleShape2D.new()
	shape.size = size
	collision.shape = shape
	collision.position = size * 0.5
	PathGrid.set_rect_solid(cells, true)
	_apply_sprite()
	World.register_building(self)
	if progress >= 1.0:
		_finish_construction()
	else:
		body_sprite.modulate.a = 0.55


func _physics_process(delta: float) -> void:
	if dead or not is_constructed:
		return
	_tick_production(delta)
	_tick_research(delta)
	if Engine.get_physics_frames() % 10 == 0:
		overlay.queue_redraw()


# ---------------------------------------------------------------------------
# 几何
# ---------------------------------------------------------------------------

## 占地的世界矩形
func rect() -> Rect2:
	return Rect2(global_position, PathGrid.cells_to_rect(cells).size)


func center() -> Vector2:
	return rect().get_center()


## 离 from 最近的、位于占地矩形边缘外侧 margin 像素的点。
## 工人交付资源、走向工地、新兵出营都用它。
func approach_point(from: Vector2, margin: float = 20.0) -> Vector2:
	var r := rect()
	var nearest := from.clamp(r.position, r.end)
	var dir := from - nearest
	if dir.length_squared() < 0.01:
		# from 在矩形里面：朝下方出去
		dir = Vector2(0.0, 1.0)
		nearest = Vector2(from.x, r.end.y)
	return nearest + dir.normalized() * margin


## 从中心朝 target 方向、位于边缘外侧的出兵点
func exit_point_toward(target: Vector2) -> Vector2:
	var c := center()
	var half := rect().size * 0.5
	var d := target - c
	if d.length_squared() < 1.0:
		return approach_point(c + Vector2(0.0, half.y + 40.0))
	var sx := half.x / absf(d.x) if absf(d.x) > 0.001 else INF
	var sy := half.y / absf(d.y) if absf(d.y) > 0.001 else INF
	return c + d * minf(sx, sy) + d.normalized() * 24.0


func max_hp() -> float:
	return float(stats.hp)


# ---------------------------------------------------------------------------
# 建造
# ---------------------------------------------------------------------------

func register_builder(worker: Node) -> void:
	if not builders.has(worker):
		builders.append(worker)


func unregister_builder(worker: Node) -> void:
	builders.erase(worker)


## 工人每帧调用。多个工人一起建会快一些，但收益递减
func add_build_progress(delta: float) -> void:
	if is_constructed or dead:
		return
	var count := maxi(1, builders.size())
	var rate := 0.0
	for i in count:
		rate += pow(EXTRA_BUILDER_EFFICIENCY, i)
	progress = minf(1.0, progress + delta * rate / float(count) / maxf(1.0, stats.build_time))
	hp = float(stats.hp) * (START_HP_RATIO + (1.0 - START_HP_RATIO) * progress)
	if progress >= 1.0:
		_finish_construction()
	overlay.queue_redraw()


func _finish_construction() -> void:
	if is_constructed:
		return
	is_constructed = true
	progress = 1.0
	hp = float(stats.hp)
	player.food_cap += stats.provides_food
	if stats.provides_tier > player.tier:
		_set_tier(stats.provides_tier)
	body_sprite.modulate.a = 1.0
	overlay.queue_redraw()
	completed.emit(self)
	World.building_completed.emit(self)


func _set_tier(tier: int) -> void:
	if tier <= player.tier:
		return
	player.tier = tier
	EventBus.tier_changed.emit(player.id, tier)


# ---------------------------------------------------------------------------
# 生产
# ---------------------------------------------------------------------------

## 队列里的单位一共占多少人口（还没出营的也要算）
func queued_food() -> int:
	var total := 0
	for key in queue:
		total += DataRegistry.get_unit(key).food
	return total


## 能不能排这个单位。ignore_cost = 只查规则不查钱（界面置灰用）
func can_queue_unit(key: String, ignore_cost: bool = false) -> bool:
	if dead or not is_constructed or not stats.trains.has(key):
		return false
	if queue.size() >= QUEUE_MAX:
		return false
	var u := DataRegistry.get_unit(key)
	if player.tier < u.requires_tier:
		return false
	for b in u.requires_buildings:
		if not World.has_building(player, b):
			return false
	# 排队中的单位也算占人口，而且要算上该势力所有建筑的队列
	if player.food_used + World.queued_food(player) + u.food > player.food_cap:
		return false
	return ignore_cost or player.can_afford(u.gold, u.lumber)


## 排队训练一个单位。成功返回 true（钱已扣）
func queue_unit(key: String) -> bool:
	if not can_queue_unit(key):
		return false
	var u := DataRegistry.get_unit(key)
	player.spend(u.gold, u.lumber)
	queue.append(key)
	if queue.size() == 1:
		_train_total = maxf(0.1, u.build_time)
		_train_left = _train_total
	overlay.queue_redraw()
	return true


## 取消队列里第 index 个（0 是正在训练的那个），钱退回
func cancel_queue(index: int) -> void:
	if index < 0 or index >= queue.size():
		return
	var u := DataRegistry.get_unit(queue[index])
	player.refund(u.gold, u.lumber)
	queue.remove_at(index)
	if index == 0 and not queue.is_empty():
		_train_total = maxf(0.1, DataRegistry.get_unit(queue[0]).build_time)
		_train_left = _train_total
	overlay.queue_redraw()


## 正在训练的进度 0~1；队列空时返回 0
func train_progress() -> float:
	return 1.0 - _train_left / _train_total if not queue.is_empty() and _train_total > 0.0 else 0.0


func _tick_production(delta: float) -> void:
	if queue.is_empty():
		return
	_train_left -= delta
	if _train_left > 0.0:
		return
	var key: String = queue.pop_front()
	_spawn_trained(key)
	if not queue.is_empty():
		_train_total = maxf(0.1, DataRegistry.get_unit(queue[0]).build_time)
		_train_left = _train_total
	overlay.queue_redraw()


func _spawn_trained(key: String) -> void:
	var u := DataRegistry.get_unit(key)
	var unit = World.spawn_unit(key, player, exit_point_toward(rally_point))
	if unit.stats.kind == "worker":
		# 工人出来先闲着，势力 AI 收到 unit_trained 信号后马上派活
		unit.slot = World.next_slot()
	else:
		unit.issue_move(rally_point)
	World.unit_trained.emit(self, unit)


# ---------------------------------------------------------------------------
# 研究和升二本
# ---------------------------------------------------------------------------

func is_busy() -> bool:
	return researching != "" or upgrading_to != ""


## 正在进行的研究 / 升级进度 0~1；空闲时返回 0
func research_progress() -> float:
	if not is_busy() or _research_total <= 0.0:
		return 0.0
	return 1.0 - _research_left / _research_total


func can_start_research(key: String, ignore_cost: bool = false) -> bool:
	if dead or not is_constructed or not stats.researches.has(key) or is_busy():
		return false
	var info := DataRegistry.upgrade_level_info(key, player.upgrade_level(key) + 1)
	if info.is_empty():
		return false
	if player.tier < int(info.get("min_tier", 1)):
		return false
	return ignore_cost or player.can_afford(int(info.get("gold", 0)), int(info.get("lumber", 0)))


## 开始研究下一级。成功返回 true（钱已扣）
func start_research(key: String) -> bool:
	if not can_start_research(key):
		return false
	var info := DataRegistry.upgrade_level_info(key, player.upgrade_level(key) + 1)
	player.spend(int(info.get("gold", 0)), int(info.get("lumber", 0)))
	researching = key
	_research_total = maxf(0.1, float(info.get("time", 60.0)))
	_research_left = _research_total
	return true


func _finish_research() -> void:
	var key := researching
	researching = ""
	player.upgrades[key] = player.upgrade_level(key) + 1
	# 已经在场的单位立刻吃到加成；之后生成的单位在自己 _ready 里取
	World.apply_upgrades(player)
	overlay.queue_redraw()


## 主基地能不能升二本（首版只到二本）
func can_upgrade_hall(ignore_cost: bool = false) -> bool:
	if dead or not is_constructed or stats.upgrades_to == "" or is_busy() or player.tier >= 2:
		return false
	var next := DataRegistry.get_building(stats.upgrades_to)
	return ignore_cost or player.can_afford(next.gold, next.lumber)


func start_hall_upgrade() -> bool:
	if not can_upgrade_hall():
		return false
	var next := DataRegistry.get_building(stats.upgrades_to)
	player.spend(next.gold, next.lumber)
	upgrading_to = stats.upgrades_to
	_research_total = maxf(0.1, next.build_time)
	_research_left = _research_total
	return true


func _tick_research(delta: float) -> void:
	if not is_busy():
		return
	_research_left -= delta
	if _research_left > 0.0:
		return
	if upgrading_to != "":
		_become(upgrading_to)
	else:
		_finish_research()


## 主基地升级完成：换成新建筑的数据，血量按比例带过去
func _become(key: String) -> void:
	var ratio := hp / float(stats.hp)
	player.food_cap += DataRegistry.get_building(key).provides_food - stats.provides_food
	stats = DataRegistry.get_building(key)
	hp = ratio * float(stats.hp)
	upgrading_to = ""
	_apply_sprite()
	_set_tier(maxi(player.tier, stats.provides_tier))
	overlay.queue_redraw()
	completed.emit(self)
	World.building_completed.emit(self)


# ---------------------------------------------------------------------------
# 显示
# ---------------------------------------------------------------------------

func _apply_sprite() -> void:
	var size := PathGrid.cells_to_rect(cells).size
	var tex: Texture2D = load(stats.sprite) if ResourceLoader.exists(stats.sprite) else null
	body_sprite.texture = tex
	body_sprite.scale = Vector2(stats.sprite_scale, stats.sprite_scale)
	# 贴图底边贴在占地矩形的底边，往上方伸出来
	body_sprite.position = Vector2(size.x * 0.5, size.y)
	body_sprite.offset = Vector2(0.0, -tex.get_height() * 0.5) if tex != null else Vector2.ZERO
```


##### `scripts/buildings/building_overlay.gd`（新建，55 行）

```gdscript
extends Node2D
## 建筑头顶的建造进度条、研究进度条、血条和队列数；没有贴图时画出占地框。
## 挂在 Building 的 Overlay 子节点上，由 Building 调用 queue_redraw()。

const BuildingScript := preload("res://scripts/buildings/building.gd")

const TEAM_COLORS := {
	0: Color(0.25, 0.55, 1.0),     # 友方：蓝
	1: Color(1.0, 0.25, 0.2),      # 敌方：红
	2: Color(0.85, 0.75, 0.3),     # 中立：黄
}

var building: BuildingScript


func _ready() -> void:
	building = get_parent() as BuildingScript


func _draw() -> void:
	if building == null or building.stats == null:
		return
	var size := building.rect().size
	var team: int = building.player.team if building.player != null else 2
	var color: Color = TEAM_COLORS.get(team, Color.GRAY)
	if building.body_sprite.texture == null:
		draw_rect(Rect2(Vector2.ZERO, size), color, false, 2.0)
		draw_rect(Rect2(Vector2(5, 5), size - Vector2(10, 10)), color.darkened(0.45))
		draw_string(ThemeDB.fallback_font, Vector2(6, size.y * 0.5 + 5), building.stats.name_cn,
			HORIZONTAL_ALIGNMENT_LEFT, size.x - 12, 12, Color.WHITE)
	var y := -10.0
	if not building.is_constructed:
		_bar(y, size.x, building.progress, Color(1.0, 0.8, 0.2), "建造 %d%%" % roundi(building.progress * 100.0))
		y -= 8.0
	elif building.is_busy():
		var label: String = "升级二本" if building.upgrading_to != "" else "研究中"
		_bar(y, size.x, building.research_progress(), Color(0.45, 0.8, 1.0), label)
		y -= 8.0
	if building.hp < building.max_hp() - 0.5:
		var ratio: float = building.hp / building.max_hp()
		_bar(y, size.x, ratio, Color(0.2, 0.9, 0.25) if ratio > 0.35 else Color(0.95, 0.2, 0.15), "")
		y -= 8.0
	if building.queue.size() > 0:
		var text := "%d" % building.queue.size()
		draw_string(ThemeDB.fallback_font, Vector2(size.x * 0.5 - 6, y), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color.WHITE)
	if building.queue.size() > 0 and building.is_constructed:
		_bar(-6.0, size.x * 0.5, building.train_progress(), Color(0.9, 0.9, 0.9), "")


func _bar(y: float, width: float, ratio: float, color: Color, label: String) -> void:
	var x := 0.0
	draw_rect(Rect2(x - 1.0, y - 1.0, width + 2.0, 6.0), Color(0, 0, 0, 0.75))
	draw_rect(Rect2(x, y, width * clampf(ratio, 0.0, 1.0), 4.0), color)
	if label != "":
		draw_string(ThemeDB.fallback_font, Vector2(x, y - 3.0), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color.WHITE)
```


##### `scripts/buildings/resource_node.gd`（新建，117 行）

```gdscript
extends StaticBody2D
## 资源点：金矿、树、岩石。
## 占据若干格子：在寻路网格上是障碍，物理上也是一堵墙，单位绕着走。
## 金矿和树能被工人采；岩石只是地形。原点在占地矩形的左上角。
## 生成用 World.spawn_resource()，不要直接 instantiate。

enum Kind { GOLD, LUMBER, ROCK }

const CELL := 32
const KIND_NAMES := {Kind.GOLD: "gold", Kind.LUMBER: "lumber", Kind.ROCK: "rock"}

var kind: int = Kind.ROCK
var cells := Rect2i()
var amount_left: float = 0.0
var depleted: bool = false

@onready var collision: CollisionShape2D = $CollisionShape2D


## 加入场景树之前调用
func setup(node_kind: int, cell_rect: Rect2i, amount: float = 0.0) -> void:
	kind = node_kind
	cells = cell_rect
	amount_left = amount
	position = PathGrid.cells_to_rect(cell_rect).position


func _ready() -> void:
	var size := PathGrid.cells_to_rect(cells).size
	var shape := RectangleShape2D.new()
	shape.size = size
	collision.shape = shape
	collision.position = size * 0.5
	PathGrid.set_rect_solid(cells, true)
	World.register_resource(self)


## "gold" / "lumber" / "rock"
func resource_kind() -> String:
	return KIND_NAMES[kind]


func is_depleted() -> bool:
	return depleted


func center() -> Vector2:
	return PathGrid.cells_to_rect(cells).get_center()


## 工人取走 n 单位资源，返回实际取到的数量（可能少于 n）。
## 取完就枯竭：树会消失并让出格子；金矿留着但不能再采。
func take(n: float) -> float:
	if depleted or kind == Kind.ROCK:
		return 0.0
	var got: float = minf(n, amount_left)
	amount_left -= got
	if amount_left <= 0.0:
		_set_depleted()
	return got


func _set_depleted() -> void:
	depleted = true
	if kind == Kind.LUMBER:
		PathGrid.set_rect_solid(cells, false)
		World.unregister_resource(self)
		queue_free()
	else:
		queue_redraw()


## 资源周围一圈能站人的格子中心，按离 from 由近到远排好。
## 工人多的时候用 slot 错开站位，避免全挤在同一个点。
func harvest_point_near(from: Vector2, slot: int = 0) -> Vector2:
	var points: Array[Vector2] = []
	for x in range(cells.position.x - 1, cells.end.x + 1):
		for y in range(cells.position.y - 1, cells.end.y + 1):
			var cell := Vector2i(x, y)
			# 只取外圈
			if x >= cells.position.x and x < cells.end.x and y >= cells.position.y and y < cells.end.y:
				continue
			if not PathGrid.is_solid(cell):
				points.append(PathGrid.cell_center(cell))
	if points.is_empty():
		return center()
	points.sort_custom(func(a: Vector2, b: Vector2) -> bool:
		return a.distance_squared_to(from) < b.distance_squared_to(from))
	# 最近的 4 个点轮流用
	return points[slot % mini(4, points.size())]


## 程序化画一个占位图（PR9 换正式美术）
func _draw() -> void:
	var size := PathGrid.cells_to_rect(cells).size
	var middle := size * 0.5
	match kind:
		Kind.GOLD:
			draw_rect(Rect2(Vector2.ZERO, size), Color("6b5537"))
			draw_circle(middle, minf(size.x, size.y) * 0.42, Color("4a3a26"))
			var gold := Color("e6b422") if not depleted else Color("5a4a30")
			for i in 6:
				var angle := TAU * float(i) / 6.0
				draw_circle(middle + Vector2(cos(angle), sin(angle)) * size.x * 0.22, 3.5, gold)
			draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.35), false, 2.0)
		Kind.LUMBER:
			draw_rect(Rect2(middle - Vector2(3, 3), Vector2(6, 8)), Color("5b3f24"))
			draw_circle(middle - Vector2(4, 2), 13.0, Color("2f6b2a"))
			draw_circle(middle + Vector2(5, 3), 11.0, Color("3d8534"))
			draw_circle(middle - Vector2(2, 7), 8.0, Color("4fa045"))
		Kind.ROCK:
			var grey := Color("7d7d78")
			draw_colored_polygon(PackedVector2Array([
				Vector2(2, size.y - 2), Vector2(0, middle.y), Vector2(middle.x * 0.6, 2),
				Vector2(size.x - 3, 4), Vector2(size.x, size.y - 4)]), grey)
			draw_colored_polygon(PackedVector2Array([
				Vector2(middle.x * 0.6, 2), Vector2(size.x - 3, 4), Vector2(middle.x, middle.y)]), grey.darkened(0.2))
```


##### `scripts/systems/level_builder.gd`（新建，107 行）

```gdscript
extends RefCounted
## 开发地图：PR2 的双 AI 模拟和主场景都用它摆出"两个势力各一个基地 + 中间的中立地带"。
## PR7 换成读关卡配置，但这里摆基地、放资源的函数会保留复用。
## 全部是静态函数，直接操作 World 和 PathGrid 两个 autoload。
## 地图 80 x 60 格（2560 x 1920 像素），友方在左下，敌方在右上，两点对称。

const FactionAIScript := preload("res://scripts/ai/faction_ai.gd")
const ResourceScript := preload("res://scripts/buildings/resource_node.gd")

const MAP_CELLS := Vector2i(80, 60)

# 开局布局（格子坐标）
const ALLY_HALL := Rect2i(8, 44, 4, 4)
const ALLY_MINE := Rect2i(3, 54, 3, 3)
const ALLY_RALLY := Vector2(900, 1150)
const ENEMY_HALL := Rect2i(68, 12, 4, 4)
const ENEMY_MINE := Rect2i(74, 3, 3, 3)
const ENEMY_RALLY := Vector2(1660, 770)

## 友方的树：左上一片林子 + 大厅右下方一撮。敌方的是它旋转 180 度
const ALLY_TREES: Array[Vector2i] = [
	Vector2i(2, 37), Vector2i(4, 37), Vector2i(6, 38), Vector2i(3, 39), Vector2i(5, 40), Vector2i(7, 40),
	Vector2i(2, 41), Vector2i(4, 42), Vector2i(6, 42), Vector2i(3, 43), Vector2i(5, 38), Vector2i(7, 37),
	Vector2i(2, 39), Vector2i(6, 41), Vector2i(4, 40), Vector2i(8, 38), Vector2i(9, 41), Vector2i(2, 44),
	Vector2i(13, 50), Vector2i(15, 51), Vector2i(17, 50), Vector2i(14, 54), Vector2i(16, 55), Vector2i(18, 53),
	Vector2i(20, 50), Vector2i(19, 56), Vector2i(13, 57), Vector2i(15, 58), Vector2i(21, 53), Vector2i(12, 52),
]

## 地图中部的岩石（纯障碍）
const ROCKS: Array[Rect2i] = [
	Rect2i(36, 27, 4, 2), Rect2i(40, 31, 4, 2),
	Rect2i(45, 31, 3, 3), Rect2i(32, 26, 3, 3),
	Rect2i(31, 34, 2, 2), Rect2i(48, 25, 2, 2),
	Rect2i(50, 24, 2, 3), Rect2i(29, 33, 2, 3),
]

## 地图中部的树，给野怪营地和行军路线当掩体（PR6 会在旁边放营地）
const MIDDLE_TREES: Array[Vector2i] = [
	Vector2i(22, 18), Vector2i(23, 18), Vector2i(22, 19), Vector2i(25, 20), Vector2i(24, 22),
	Vector2i(57, 41), Vector2i(56, 41), Vector2i(57, 40), Vector2i(54, 39), Vector2i(55, 37),
	Vector2i(38, 44), Vector2i(39, 45), Vector2i(41, 44), Vector2i(38, 15), Vector2i(39, 14), Vector2i(41, 15),
]


## 摆出整个开发地图，返回 {"ally": {...}, "enemy": {...}}，
## 每项是 {"player": 势力, "hall": 主基地, "ai": 势力 AI}
static func build_dev_level(start_gold: int = 500, start_lumber: int = 150) -> Dictionary:
	var rect := Rect2(Vector2.ZERO, Vector2(MAP_CELLS.x, MAP_CELLS.y) * 32.0)
	World.reset()
	World.map_rect = rect
	PathGrid.setup(rect)
	var tree_lumber := float(DataRegistry.const_value("economy.tree_lumber", 40))
	# 中部的岩石和树：摆一份，再摆它旋转 180 度的镜像，保证双方对称。
	# 有的岩石互为镜像，转完会和自己重合，所以先去重再生成
	var rock_cells := {}
	for r in ROCKS:
		rock_cells[r] = true
		rock_cells[_rotate_rect(r)] = true
	for r in rock_cells:
		World.spawn_resource(ResourceScript.Kind.ROCK, r)
	var tree_cells := {}
	for c in MIDDLE_TREES:
		tree_cells[c] = true
		tree_cells[_rotate_cell(c)] = true
	for c in tree_cells:
		World.spawn_resource(ResourceScript.Kind.LUMBER, Rect2i(c, Vector2i(1, 1)), tree_lumber)
	var ally := place_base("human", World.TEAM_ALLY, ALLY_HALL, ALLY_MINE, ALLY_TREES, ALLY_RALLY, start_gold, start_lumber)
	var enemy_trees: Array[Vector2i] = []
	for c in ALLY_TREES:
		enemy_trees.append(_rotate_cell(c))
	var enemy := place_base("orc", World.TEAM_ENEMY, ENEMY_HALL, ENEMY_MINE, enemy_trees, ENEMY_RALLY, start_gold, start_lumber)
	return {"ally": ally, "enemy": enemy}


## 摆一个基地：势力、主基地、金矿、树、开局的农民、势力 AI
static func place_base(faction: String, team: int, hall_cells: Rect2i, mine_cells: Rect2i, trees: Array,
		rally: Vector2, start_gold: int, start_lumber: int) -> Dictionary:
	var player := World.add_player(team, faction, start_gold, start_lumber)
	var eco: Dictionary = DataRegistry.constants.get("economy", {})
	var hall := World.spawn_building(FactionAIScript.FACTIONS[faction]["hall"], player, hall_cells, 1.0)
	hall.rally_point = rally
	World.spawn_resource(ResourceScript.Kind.GOLD, mine_cells, float(eco.get("mine_gold", 6000)))
	for c in trees:
		World.spawn_resource(ResourceScript.Kind.LUMBER, Rect2i(c, Vector2i(1, 1)), float(eco.get("tree_lumber", 40)))
	# 开局的农民站在大厅朝金矿那一侧
	var mine_center := PathGrid.cells_to_rect(mine_cells).get_center()
	var born := hall.approach_point(mine_center, 30.0)
	var count := int(DataRegistry.const_value("ai.start_workers", 5))
	for i in count:
		World.spawn_worker(FactionAIScript.FACTIONS[faction]["worker"], player,
			born + Vector2((i - count / 2) * 28.0, (i % 2) * 28.0))
	var ai: FactionAIScript = FactionAIScript.new()
	ai.configure(faction)
	ai.player = player
	ai.hall = hall
	ai.rally_point = rally
	World.add_level_node(ai)
	return {"player": player, "hall": hall, "ai": ai}


## 格子坐标绕地图中心旋转 180 度（敌方布局 = 友方布局转半圈）
static func _rotate_cell(c: Vector2i) -> Vector2i:
	return Vector2i(MAP_CELLS.x - 1 - c.x, MAP_CELLS.y - 1 - c.y)


static func _rotate_rect(r: Rect2i) -> Rect2i:
	return Rect2i(Vector2i(MAP_CELLS.x - r.end.x, MAP_CELLS.y - r.end.y), r.size)
```


##### `scripts/systems/sim_ai_vs_ai.gd`（新建，154 行）

```gdscript
extends Node2D
## 双 AI 对战模拟：没有玩家，两个势力各自运营若干分钟，打印时间线并做断言。
## 这是 PR2 的验收工具，之后每个 PR 跑完也要重跑一遍，确认没有把经济和运营弄坏。
##
## 用法（在工程根目录）：
##   加速跑（无头，几十秒跑完）：godot --headless --fixed-fps 60 --path . res://scenes/dev/sim_ai_vs_ai.tscn -- --minutes=12
##   带窗口观看（真实速度）：    godot --path . res://scenes/dev/sim_ai_vs_ai.tscn -- --minutes=12
##   参数：--minutes=N 模拟几分钟（默认 12）；--verbose 把每个势力的决策日志都打出来
## 退出码：0 = 断言全过，1 = 有失败。

const LevelBuilder := preload("res://scripts/systems/level_builder.gd")

@onready var ground: Node2D = $Ground

var minutes: float = 12.0
var verbose: bool = false

var _bases: Dictionary = {}
var _tier2_time: Dictionary = {}       # player_id -> 升到二本的游戏时间
var _delivered: Dictionary = {}        # player_id -> {"gold": 累计, "lumber": 累计}
var _failures: Array[String] = []
var _start_ms: int = 0
var _food_violation: Dictionary = {}   # side -> 第一次超出人口上限的描述


func _ready() -> void:
	_parse_args()
	_start_ms = Time.get_ticks_msec()
	_bases = LevelBuilder.build_dev_level()
	for side in ["ally", "enemy"]:
		var ai = _bases[side]["ai"]
		ai.report.connect(_on_report)
		_delivered[_bases[side]["player"].id] = {"gold": 0, "lumber": 0}
	EventBus.tier_changed.connect(_on_tier_changed)
	World.resource_delivered.connect(_on_delivered)
	ground.map_rect = World.map_rect
	ground.queue_redraw()
	var gold_total := 0.0
	var lumber_total := 0.0
	var tree_count := 0
	for node in World.resource_nodes:
		if node.resource_kind() == "gold":
			gold_total += node.amount_left
		elif node.resource_kind() == "lumber":
			lumber_total += node.amount_left
			tree_count += 1
	print("[SIM] 开始：%s 分钟游戏时间；友方左下（human），敌方右上（orc）" % minutes)
	print("[SIM] 地图资源：金 %.0f，木 %.0f（%d 棵树）" % [gold_total, lumber_total, tree_count])
	_run()


func _run() -> void:
	var end := minutes * 60.0
	var next_status := 60.0
	while GameClock.now < end:
		await get_tree().physics_frame
		# 全程盯着人口：已用人口任何时候都不能超过上限（多栋建筑同时排队时容易漏算）
		for side in ["ally", "enemy"]:
			var p: PlayerState = _bases[side]["player"]
			if p.food_used > p.food_cap and not _food_violation.has(side):
				_food_violation[side] = "%s 已用人口 %d 超过上限 %d（%s）" % [side, p.food_used, p.food_cap, GameClock.format(GameClock.now)]
		if GameClock.now >= next_status and GameClock.now < end - 0.5:
			_print_status()
			next_status += 60.0
	_finish()


# ---------------------------------------------------------------------------
# 断言
# ---------------------------------------------------------------------------

func _finish() -> void:
	_print_status()
	for side in ["ally", "enemy"]:
		var player: PlayerState = _bases[side]["player"]
		var hall = _bases[side]["hall"]
		var ai = _bases[side]["ai"]
		var who := "友方" if side == "ally" else "敌方"
		var t2_text := "%.1f 分钟" % (_tier2_time[player.id] / 60.0) if _tier2_time.has(player.id) else "没有"
		_check(player.tier >= 2, "%s在 %s 分钟内升到二本（实际：%s）" % [who, minutes, t2_text])
		var has_t2_building := false
		for key in ["hu_arcane_sanctum", "or_spirit_lodge"]:
			if World.has_building(player, key):
				has_t2_building = true
		_check(has_t2_building, "%s建成了二本建筑（神秘圣地 / 灵魂归宿）" % who)
		var t2_units := 0
		var workers := 0
		var idle_workers := 0
		for u in World.alive_units_of(player):
			if u.stats.kind == "unit" and u.stats.requires_tier >= 2:
				t2_units += 1
			if u.stats.kind == "worker":
				workers += 1
				if not u.is_busy():
					idle_workers += 1
		_check(t2_units >= 1, "%s训练出了二本兵（实际 %d 个）" % [who, t2_units])
		_check(workers >= ai.target_workers, "%s农民养到了 %d 个（实际 %d 个）" % [who, ai.target_workers, workers])
		_check(idle_workers == 0, "%s没有闲着的农民（实际闲着 %d 个）" % [who, idle_workers])
		_check(_delivered[player.id]["gold"] >= 1000, "%s累计采金不少于 1000（实际 %d）" % [who, _delivered[player.id]["gold"]])
		_check(_delivered[player.id]["lumber"] >= 500, "%s累计采木不少于 500（实际 %d）" % [who, _delivered[player.id]["lumber"]])
		var orphan_sites := 0
		for b in World.buildings_of(player):
			if not b.is_constructed and b.builders.is_empty():
				orphan_sites += 1
		_check(orphan_sites == 0, "%s没有建到一半没人管的工地（实际 %d 个）" % [who, orphan_sites])
		_check(is_instance_valid(hall) and not hall.dead, "%s主基地还在" % who)
		_check(not _food_violation.has(side), "%s全程没有超出人口上限（%s）" % [who, _food_violation.get(side, "")])
	var real_seconds := (Time.get_ticks_msec() - _start_ms) / 1000.0
	print("== 模拟结束：%s 分钟游戏时间，实际用时 %.1f 秒 ==" % [minutes, real_seconds])
	for failure in _failures:
		print("  失败: %s" % failure)
	print("SIM RESULT: %s" % ("PASS" if _failures.is_empty() else "FAIL"))
	World.reset()
	get_tree().quit(0 if _failures.is_empty() else 1)


func _check(condition: bool, message: String) -> void:
	if condition:
		print("  通过: %s" % message)
	else:
		_failures.append(message)


# ---------------------------------------------------------------------------
# 输出
# ---------------------------------------------------------------------------

func _print_status() -> void:
	for side in ["ally", "enemy"]:
		var ai = _bases[side]["ai"]
		print("[SIM %s] %s" % [GameClock.format(GameClock.now), ai.status_line()])


func _on_report(message: String) -> void:
	if verbose:
		print("[SIM %s] %s" % [GameClock.format(GameClock.now), message])


func _on_tier_changed(player_id: int, tier: int) -> void:
	if tier >= 2 and not _tier2_time.has(player_id):
		_tier2_time[player_id] = GameClock.now


func _on_delivered(player: PlayerState, kind: String, amount: int) -> void:
	if _delivered.has(player.id) and _delivered[player.id].has(kind):
		_delivered[player.id][kind] += amount


func _parse_args() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--minutes="):
			minutes = float(arg.trim_prefix("--minutes="))
		elif arg == "--verbose":
			verbose = true
```


##### `scripts/units/worker.gd`（新建，276 行）

```gdscript
extends "res://scripts/units/unit.gd"
## 工人：采金、伐木、建造。不自动索敌。
## 势力 AI（faction_ai.gd）给它派活，之后它自己循环干到被叫走为止：
##   去资源点 -> 采集一段时间 -> 背着资源回主基地 -> 交付 -> 再去资源点
## 采集和建造必须真的走到点，所以不走"接近就算到"的规则（_path_to 的第二个参数传 false）。

const BuildingScript := preload("res://scripts/buildings/building.gd")

enum Job { NONE, TO_NODE, WORKING, TO_DEPOT, TO_SITE, CONSTRUCTING }

## 路径走完却没够着目标时，最多重新走这么多次，超过就停下等 AI 重新派活
const MAX_APPROACH_RETRIES := 6

var job: int = Job.NONE
var resource_type: String = ""     # "gold" / "lumber"，正在采什么
var resource_node: Node = null
var depot: BuildingScript = null    # 交付资源的主基地
var site: BuildingScript = null     # 正在建造的建筑
var carry_type: String = ""
var carry_amount: int = 0
var slot: int = 0                   # 采集站位槽位：同一个资源点上的工人用它错开

var _work_left: float = 0.0
var _approach_retries: int = 0
var _gold_per_trip: float = 10.0
var _lumber_per_trip: float = 10.0
var _mine_time: float = 2.0
var _chop_time: float = 4.0


func setup(stats_key: String, owner_player: PlayerState) -> void:
	super.setup(stats_key, owner_player)
	var eco: Dictionary = DataRegistry.constants.get("economy", {})
	_gold_per_trip = float(eco.get("gold_per_trip", 10))
	_lumber_per_trip = float(eco.get("lumber_per_trip", 10))
	_mine_time = float(eco.get("mine_time", 2.0))
	_chop_time = float(eco.get("chop_time", 4.0))


# ---------------------------------------------------------------------------
# 指令（势力 AI 调用）
# ---------------------------------------------------------------------------

## 去采某个资源点。depot 留空时自动找最近的主基地
func order_gather(node: Node, depot_node: BuildingScript = null, slot_index: int = -1) -> void:
	if node == null or not is_instance_valid(node) or node.is_depleted():
		_go_idle()
		return
	_leave_site()
	resource_node = node
	resource_type = node.resource_kind()
	if depot_node != null:
		depot = depot_node
	elif depot == null or not is_instance_valid(depot):
		depot = World.nearest_depot(player, global_position)
	if depot == null:
		_go_idle()
		return
	if slot_index >= 0:
		slot = slot_index
	_approach_retries = 0
	job = Job.TO_NODE
	state = State.MOVE
	_path_to(resource_node.harvest_point_near(global_position, slot), false)


## 去建某个建筑（已经放好的工地）
func order_construct(building: BuildingScript) -> void:
	if building == null or not is_instance_valid(building) or building.is_constructed:
		return
	_leave_site()
	site = building
	site.register_builder(self)
	_approach_retries = 0
	job = Job.TO_SITE
	state = State.MOVE
	_path_to(site.approach_point(global_position, 22.0), false)


## 手上的活全放下，原地待命
func cancel_job() -> void:
	_leave_site()
	_go_idle()


func is_busy() -> bool:
	return job != Job.NONE


## 采集、送资源、建造时返回 true（正在工地路上也算）
func is_constructing() -> bool:
	return job == Job.TO_SITE or job == Job.CONSTRUCTING


func _go_idle() -> void:
	job = Job.NONE
	_clear_path()
	_set_idle()


func _leave_site() -> void:
	if site != null and is_instance_valid(site):
		site.unregister_builder(self)
	site = null


# ---------------------------------------------------------------------------
# 每帧
# ---------------------------------------------------------------------------

func _tick_state(delta: float) -> void:
	match job:
		Job.TO_NODE:
			_tick_to_node(delta)
		Job.WORKING:
			_tick_working(delta)
		Job.TO_DEPOT:
			_tick_to_depot(delta)
		Job.TO_SITE:
			_tick_to_site(delta)
		Job.CONSTRUCTING:
			_tick_constructing(delta)
		_:
			super._tick_state(delta)


func _tick_to_node(delta: float) -> void:
	if _node_gone():
		if not _retarget_node():
			_go_idle()
			return
	if _follow_path(delta):
		if _in_reach(resource_node):
			job = Job.WORKING
			_work_left = _mine_time if resource_type == "gold" else _chop_time
		elif _retry_approach(resource_node.harvest_point_near(global_position, slot)):
			pass
		else:
			_go_idle()


func _tick_working(delta: float) -> void:
	velocity = Vector2.ZERO
	if _node_gone():
		# 还没采完资源就没了（树被别人砍倒）：直接回去
		_head_home()
		return
	_face_point(resource_node.center())
	_work_left -= delta
	if _work_left <= 0.0:
		var per_trip := _gold_per_trip if resource_type == "gold" else _lumber_per_trip
		carry_type = resource_type
		carry_amount = int(resource_node.take(per_trip))
		_head_home()


func _tick_to_depot(delta: float) -> void:
	if _depot_gone():
		depot = World.nearest_depot(player, global_position)
		if depot == null:
			_go_idle()
			return
		_approach_retries = 0
		_path_to(_drop_point(), false)
	if _follow_path(delta):
		if _in_reach(depot):
			_deposit()
			_back_to_node()
		elif _retry_approach(_drop_point()):
			pass
		else:
			_go_idle()


func _tick_to_site(delta: float) -> void:
	if _site_done():
		_resume_gather()
		return
	if _follow_path(delta):
		if _in_reach(site):
			job = Job.CONSTRUCTING
		elif _retry_approach(site.approach_point(global_position, 22.0)):
			pass
		else:
			_resume_gather()


func _tick_constructing(delta: float) -> void:
	if _site_done():
		_resume_gather()
		return
	velocity = Vector2.ZERO
	_face_point(site.center())
	site.add_build_progress(delta)


# ---------------------------------------------------------------------------
# 内部
# ---------------------------------------------------------------------------

func _node_gone() -> bool:
	return resource_node == null or not is_instance_valid(resource_node) or resource_node.is_depleted()


func _depot_gone() -> bool:
	return depot == null or not is_instance_valid(depot) or depot.dead or not depot.is_constructed


func _site_done() -> bool:
	return site == null or not is_instance_valid(site) or site.dead or site.is_constructed


## 站的地方够不够得着目标（资源的占地矩形，或建筑）
func _in_reach(node: Node) -> bool:
	var r: Rect2 = node.rect() if node is BuildingScript else Rect2(node.global_position, PathGrid.cells_to_rect(node.cells).size)
	var nearest := global_position.clamp(r.position, r.end)
	return global_position.distance_to(nearest) <= stats.radius + 30.0


## 走完路径却没够着：再走一次。返回 false = 重试太多次，放弃
func _retry_approach(target: Vector2) -> bool:
	_approach_retries += 1
	if _approach_retries > MAX_APPROACH_RETRIES:
		return false
	_path_to(target, false)
	return true


func _drop_point() -> Vector2:
	return depot.approach_point(global_position, 22.0)


func _head_home() -> void:
	_approach_retries = 0
	job = Job.TO_DEPOT
	_path_to(_drop_point(), false)


func _deposit() -> void:
	if carry_amount > 0:
		player.add_resource(carry_type, carry_amount)
		World.resource_delivered.emit(player, carry_type, carry_amount)
	carry_amount = 0
	carry_type = ""


func _back_to_node() -> void:
	if _node_gone() and not _retarget_node():
		_go_idle()
		return
	_approach_retries = 0
	job = Job.TO_NODE
	_path_to(resource_node.harvest_point_near(global_position, slot), false)


## 资源枯竭后找同类的最近一个。返回 false = 附近没有了
func _retarget_node() -> bool:
	if resource_type == "":
		return false
	var node = World.find_resource(resource_type, global_position, 2400.0)
	if node == null:
		return false
	order_gather(node, depot, slot)
	return true


## 建造结束后回去接着采原来的资源
func _resume_gather() -> void:
	_leave_site()
	if not _retarget_node():
		_go_idle()


func _face_point(target: Vector2) -> void:
	if absf(target.x - global_position.x) > 4.0:
		body_sprite.flip_h = target.x < global_position.x
```


##### `scenes/buildings/building.tscn`（新建，16 行）

```ini
[gd_scene load_steps=3 format=3]

[ext_resource type="Script" path="res://scripts/buildings/building.gd" id="1"]
[ext_resource type="Script" path="res://scripts/buildings/building_overlay.gd" id="2"]

[node name="Building" type="StaticBody2D"]
collision_layer = 4
collision_mask = 0
script = ExtResource("1")

[node name="CollisionShape2D" type="CollisionShape2D" parent="."]

[node name="Body" type="Sprite2D" parent="."]

[node name="Overlay" type="Node2D" parent="."]
script = ExtResource("2")
```


##### `scenes/dev/sim_ai_vs_ai.tscn`（新建，15 行）

```ini
[gd_scene load_steps=3 format=3]

[ext_resource type="Script" path="res://scripts/systems/sim_ai_vs_ai.gd" id="1"]
[ext_resource type="Script" path="res://scripts/systems/ground.gd" id="2"]

[node name="SimAiVsAi" type="Node2D"]
script = ExtResource("1")

[node name="Ground" type="Node2D" parent="."]
script = ExtResource("2")
show_solid = true

[node name="Camera2D" type="Camera2D" parent="."]
position = Vector2(1280, 960)
zoom = Vector2(0.6, 0.6)
```


##### `scenes/resources/resource_node.tscn`（新建，10 行）

```ini
[gd_scene load_steps=2 format=3]

[ext_resource type="Script" path="res://scripts/buildings/resource_node.gd" id="1"]

[node name="ResourceNode" type="StaticBody2D"]
collision_layer = 1
collision_mask = 0
script = ExtResource("1")

[node name="CollisionShape2D" type="CollisionShape2D" parent="."]
```


##### `tests/cases/pr2/test_building.gd`（新建，220 行）

```gdscript
extends "res://tests/support/test_case.gd"
## PR2 验收（建筑）：建成登记与人口、接近点、生产队列规则、按时出兵、取消退款、
## 主基地训练出的是工人、研究升级、主基地升二本。

const WorkerScript := preload("res://scripts/units/worker.gd")

const MAP := Rect2(0, 0, 1600, 1600)

var player: PlayerState
var hall
var trained: Array = []          # 每次出兵记录 [建筑, 单位]


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 13
	player = World.add_player(World.TEAM_ALLY, "human", 500, 150)
	hall = World.spawn_building("hu_town_hall", player, Rect2i(8, 8, 4, 4), 1.0)
	trained = []
	World.unit_trained.connect(func(b, u) -> void: trained.append([b, u]))


## 直接把一栋建筑建好，省得测试里等
func _finish(building) -> void:
	building.add_build_progress(10000.0)


func test_completed_building_registers() -> void:
	await frames(1)
	eq(player.food_cap, 12, "城镇大厅提供 12 人口")
	ok(World.buildings.has(hall), "登记到世界")
	eq(hall.rect(), Rect2(256, 256, 128, 128), "占地矩形")
	eq(hall.center(), Vector2(320, 320), "中心")
	ok(PathGrid.is_solid(Vector2i(8, 8)) and PathGrid.is_solid(Vector2i(11, 11)), "占地格是障碍")
	ok(not PathGrid.is_solid(Vector2i(12, 8)), "旁边一格不是障碍")
	ok(hall.stats.is_depot, "是资源交付点")
	ok(hall.is_constructed, "开局的主基地是建好的")
	var p: Vector2 = hall.approach_point(Vector2(600, 320))
	ok(not hall.rect().has_point(p), "接近点在建筑外面")
	var on_wall: Vector2 = p.clamp(hall.rect().position, hall.rect().end)
	ok(p.distance_to(on_wall) >= 19.0, "接近点离墙约 20 像素（工人的半径之外）")
	var inside: Vector2 = hall.approach_point(Vector2(320, 320))
	ok(not hall.rect().has_point(inside), "从建筑内部问接近点，也给一个外面的点")
	var exit_point: Vector2 = hall.exit_point_toward(Vector2(900, 900))
	ok(not hall.rect().has_point(exit_point), "出兵点在建筑外面")
	ok(exit_point.y > hall.rect().position.y, "出兵点朝目标方向")


func test_construction_progress() -> void:
	var site = World.spawn_building("hu_farm", player, Rect2i(14, 6, 2, 2), 0.0)
	var completed_count := [0]
	site.completed.connect(func(_b) -> void: completed_count[0] += 1)
	var hp_before: float = site.hp
	for i in 350:
		site.add_build_progress(0.1)
		ok(site.hp >= hp_before, "建造中血量只涨不跌")
		hp_before = site.hp
		if site.is_constructed:
			break
	ok(site.is_constructed, "35 秒建完农场")
	eq(completed_count[0], 1, "建成时发一次 completed 信号")
	eq(player.food_cap, 12 + 6, "建成后提供人口")


func test_queue_rules() -> void:
	var barracks = World.spawn_building("hu_barracks", player, Rect2i(14, 8, 3, 3), 0.0)
	ok(not barracks.can_queue_unit("hu_footman"), "没建好不能训练")
	_finish(barracks)
	ok(barracks.can_queue_unit("hu_footman"), "建好后能训练步兵")
	ok(not barracks.can_queue_unit("hu_peasant"), "兵营不能训练农民")
	ok(not barracks.can_queue_unit("hu_priest"), "兵营不能训练牧师（要在神秘圣地）")
	ok(not barracks.can_queue_unit("hu_rifleman"), "没有铁匠铺不能训练火枪手")
	var cap := player.food_cap
	player.food_cap = player.food_used
	ok(not barracks.can_queue_unit("hu_footman"), "人口不够不能训练")
	player.food_cap = cap
	player.gold = 10
	ok(not barracks.can_queue_unit("hu_footman"), "钱不够不能训练")
	ok(not barracks.queue_unit("hu_footman"), "排队失败")
	player.gold = 500
	ok(barracks.queue_unit("hu_footman"), "排队成功")
	eq(player.gold, 500 - 135, "下单时扣钱")
	eq(barracks.queue.size(), 1, "队列里有 1 个")
	# 人口：已在场的 + 队列里排着的，不能超过上限
	player.food_cap = player.food_used + 2
	ok(not barracks.can_queue_unit("hu_footman"), "队列里排着的单位也占人口")
	player.gold = 100000
	player.food_cap = 100
	for i in 4:
		barracks.queue_unit("hu_footman")
	eq(barracks.queue.size(), 5, "队列最多 5 个")
	ok(not barracks.queue_unit("hu_footman"), "满了不能再排")
	eq(barracks.queued_food(), 10, "队列里的单位一共占 10 人口")


func test_food_is_reserved_across_buildings() -> void:
	# 修复前的 bug：每栋建筑只算自己队列里的人口，几栋建筑同时排队会超出人口上限
	var barracks_a = World.spawn_building("hu_barracks", player, Rect2i(14, 8, 3, 3), 0.0)
	var barracks_b = World.spawn_building("hu_barracks", player, Rect2i(14, 14, 3, 3), 0.0)
	_finish(barracks_a)
	_finish(barracks_b)
	player.gold = 5000
	player.food_cap = player.food_used + 5        # 只够出 2 个步兵（各 2 人口）多 1
	ok(barracks_a.queue_unit("hu_footman"), "第一个兵营排一个步兵")
	ok(barracks_b.queue_unit("hu_footman"), "第二个兵营排一个步兵")
	ok(not barracks_a.queue_unit("hu_footman"), "第三个会被人口上限挡住，哪怕它排在另一栋建筑里")
	ok(not barracks_b.queue_unit("hu_footman"), "另一栋也排不进")
	eq(World.queued_food(player), 4, "队列里一共占 4 人口")
	await seconds(22.0)
	eq(trained.size(), 2, "只出了两个")
	eq(player.food_used, 4, "占 4 人口，没有超上限")


func test_trains_unit_in_time() -> void:
	var barracks = World.spawn_building("hu_barracks", player, Rect2i(14, 8, 3, 3), 0.0)
	_finish(barracks)
	barracks.rally_point = Vector2(900, 320)
	barracks.queue_unit("hu_footman")
	await seconds(10.0)
	eq(trained.size(), 0, "步兵要训练 20 秒，10 秒时还没出来")
	eq(barracks.queue.size(), 1, "还在队列里")
	await seconds(12.0)
	eq(trained.size(), 1, "22 秒后训练出 1 个")
	eq(barracks.queue.size(), 0, "出营后从队列移除")
	var unit = trained[0][1]
	ok(is_instance_valid(unit), "新兵存在")
	if not is_instance_valid(unit):
		return
	eq(unit.stats.key, "hu_footman", "训练的是步兵")
	ok(trained[0][0] == barracks, "信号里带的是出它的建筑")
	ok(World.alive_units_of(player).has(unit), "新兵登记到世界")
	eq(player.food_used, 2, "新兵占 2 人口")
	ok(unit.global_position.distance_to(barracks.center()) > 60.0, "新兵出生在兵营外面")
	await seconds(3.0)
	ok(unit.global_position.x > 600.0, "新兵朝集结点走")


func test_cancel_queue_refunds() -> void:
	var barracks = World.spawn_building("hu_barracks", player, Rect2i(14, 8, 3, 3), 0.0)
	_finish(barracks)
	player.food_cap = 100
	barracks.queue_unit("hu_footman")
	barracks.queue_unit("hu_footman")
	eq(player.gold, 500 - 135 * 2, "两个都扣了钱")
	barracks.cancel_queue(1)
	eq(player.gold, 500 - 135, "取消后退款")
	eq(barracks.queue, ["hu_footman"] as Array[String], "队列里剩一个步兵")
	await seconds(22.0)
	eq(trained.size(), 1, "只出了没取消的那个")
	eq(player.gold, 500 - 135, "出兵时不会再扣一次钱")


func test_hall_trains_worker() -> void:
	hall.queue_unit("hu_peasant")
	eq(player.gold, 500 - 75, "农民 75 金")
	await seconds(17.0)
	eq(trained.size(), 1, "15 秒训练出农民")
	var unit = trained[0][1]
	ok(unit is WorkerScript, "主基地训练出的农民是工人脚本")
	ok(not unit.is_busy(), "没有 AI 派活时，新农民先待命")


func test_research() -> void:
	var smith = World.spawn_building("hu_blacksmith", player, Rect2i(14, 14, 3, 3), 0.0)
	_finish(smith)
	var footman = World.spawn_unit("hu_footman", player, Vector2(700, 700))
	await frames(2)
	near(footman.modifiers.get_value("attack_damage"), 12.5, 0.001, "升级前步兵平均伤害 12.5")
	near(footman.modifiers.get_value("armor"), 2.0, 0.001, "升级前步兵 2 护甲")
	ok(not smith.can_start_research("armor_bogus"), "不认识的升级不能研究")
	player.gold = 10
	ok(not smith.can_start_research("attack"), "没钱不能研究")
	player.gold = 500
	ok(smith.start_research("attack"), "开始研究攻击")
	eq(player.gold, 400, "研究扣 100 金")
	eq(player.lumber, 100, "研究扣 50 木")
	ok(smith.is_busy(), "研究中")
	ok(not smith.start_research("attack"), "同一时间只能研究一项")
	ok(not smith.start_research("armor"), "研究中不能再排别的")
	await seconds(62.0)
	eq(player.upgrade_level("attack"), 1, "60 秒后攻击升到 1 级")
	ok(not smith.is_busy(), "研究完成后空闲")
	near(footman.modifiers.get_value("attack_damage"), 14.0, 0.001, "已经在场的步兵攻击 +1.5")
	near(footman.modifiers.get_value("armor"), 2.0, 0.001, "护甲升级没研究，护甲不变")
	var later = World.spawn_unit("hu_footman", player, Vector2(720, 700))
	await frames(1)
	near(later.modifiers.get_value("attack_damage"), 14.0, 0.001, "之后生成的步兵也带加成")
	player.gold = 5000
	player.lumber = 5000
	ok(not smith.can_start_research("attack"), "2 级攻击要二本才能研究")
	ok(smith.start_research("armor"), "可以研究护甲")
	await seconds(62.0)
	eq(player.upgrade_level("armor"), 1, "护甲升到 1 级")
	near(footman.modifiers.get_value("armor"), 4.0, 0.001, "步兵护甲 +2")
	player.tier = 2
	ok(smith.can_start_research("attack"), "二本后可以研究 2 级攻击")
	player.upgrades["attack"] = 2
	ok(not smith.can_start_research("attack"), "升满后不能再研究")


func test_hall_upgrade_to_tier2() -> void:
	await frames(1)
	player.lumber = 300
	ok(hall.can_upgrade_hall(), "可以升二本")
	ok(hall.start_hall_upgrade(), "开始升级")
	eq(player.gold, 500 - 320, "升级扣 320 金")
	eq(player.lumber, 300 - 210, "升级扣 210 木")
	ok(hall.is_busy(), "升级中")
	ok(not hall.start_research("attack"), "升级中不能做别的")
	await seconds(80.0)
	eq(player.tier, 1, "80 秒时还没升完")
	await seconds(62.0)
	eq(player.tier, 2, "140 秒后进入二本")
	eq(hall.stats.key, "hu_keep", "主基地变成主城堡")
	eq(player.food_cap, 14, "二本主基地提供 14 人口")
	ok(hall.is_constructed, "仍然是建好的状态")
	ok(not hall.is_busy(), "升级完成后空闲")
	ok(not hall.can_upgrade_hall(), "首版只到二本，不能继续升")
	eq(World.buildings_of(player).size(), 1, "升级是原地替换，不会多出一栋建筑")
```


##### `tests/cases/pr2/test_faction_ai.gd`（新建，107 行）

```gdscript
extends "res://tests/support/test_case.gd"
## PR2 验收（势力 AI）：开发地图能摆出来、AI 三分钟内把经济跑起来、人口不够时造房子但不重复下单、
## 选址避开障碍。
## 完整的 12 分钟双 AI 模拟不放在这里，用场景跑（约 30 秒）：
##   godot --headless --fixed-fps 60 --path . res://scenes/dev/sim_ai_vs_ai.tscn -- --minutes=12

const LevelBuilder := preload("res://scripts/systems/level_builder.gd")
const FactionAIScript := preload("res://scripts/ai/faction_ai.gd")

const FACTION_KEYS := {
	"human": {"barracks": "hu_barracks", "house": "hu_farm", "smith": "hu_blacksmith"},
	"orc": {"barracks": "or_barracks", "house": "or_orc_burrow", "smith": "or_war_mill"},
}


func setup() -> void:
	World.reset()
	World.rng.seed = 3


func _count_kind(player: PlayerState, kind: String) -> int:
	var n := 0
	for u in World.alive_units_of(player):
		if u.stats.kind == kind:
			n += 1
	return n


func test_build_dev_level() -> void:
	var bases := LevelBuilder.build_dev_level()
	await frames(2)
	eq(World.players.size(), 2, "两个势力")
	eq(PathGrid.cols, 80, "地图 80 列")
	eq(PathGrid.rows, 60, "地图 60 行")
	for side in ["ally", "enemy"]:
		var player: PlayerState = bases[side]["player"]
		var hall = bases[side]["hall"]
		eq(_count_kind(player, "worker"), 5, "%s 开局 5 个农民" % side)
		ok(hall.is_constructed, "%s 的主基地是建好的" % side)
		ok(hall.stats.is_main_hall, "%s 的主基地带主基地标记" % side)
		eq(player.gold, 500, "%s 开局 500 金" % side)
		eq(player.lumber, 150, "%s 开局 150 木" % side)
		eq(player.food_used, 5, "%s 开局占 5 人口" % side)
		ok(bases[side]["ai"] is FactionAIScript, "%s 有势力 AI" % side)
		ok(World.find_resource("gold", hall.center(), 600.0) != null, "%s 主基地附近有金矿" % side)
		ok(World.find_resource("lumber", hall.center(), 600.0) != null, "%s 主基地附近有树" % side)
	eq(bases["ally"]["player"].team, World.TEAM_ALLY, "友方是 ally 阵营")
	eq(bases["enemy"]["player"].team, World.TEAM_ENEMY, "敌方是 enemy 阵营")
	ok(World.is_hostile(bases["ally"]["player"], bases["enemy"]["player"]), "两个势力互为敌人")


func test_ai_runs_economy_for_three_minutes() -> void:
	var bases := LevelBuilder.build_dev_level()
	await frames(2)
	var start_cap := {}
	for side in ["ally", "enemy"]:
		start_cap[side] = bases[side]["player"].food_cap
	await seconds(180.0)
	for side in ["ally", "enemy"]:
		var player: PlayerState = bases[side]["player"]
		var keys: Dictionary = FACTION_KEYS[player.faction]
		var who := "友方" if side == "ally" else "敌方"
		eq(_count_kind(player, "worker"), 12, "%s 三分钟养满 12 个农民" % who)
		ok(World.has_building(player, keys["barracks"]), "%s 建好了兵营" % who)
		ok(World.count_buildings(player, keys["smith"], true) >= 1, "%s 造了铁匠铺 / 战争磨坊" % who)
		ok(player.food_cap > int(start_cap[side]), "%s 造了人口建筑（%d -> %d）" % [who, start_cap[side], player.food_cap])
		ok(_count_kind(player, "unit") >= 2, "%s 开始出兵，实际 %d 个" % [who, _count_kind(player, "unit")])
		ok(player.food_used <= player.food_cap, "%s 人口没有超上限" % who)
		var idle := 0
		for u in World.alive_units_of(player):
			if u.stats.kind == "worker" and not u.is_busy():
				idle += 1
		eq(idle, 0, "%s 没有闲着的农民" % who)


func test_house_is_not_ordered_twice() -> void:
	# 修复前的 bug：上一个农场还没建完，AI 认为人口还是不够，又下一个单
	var bases := LevelBuilder.build_dev_level()
	await frames(2)
	var player: PlayerState = bases["ally"]["player"]
	await seconds(45.0)
	var farms_started := World.count_buildings(player, "hu_farm", true)
	ok(farms_started >= 1, "人口快满时开始造农场")
	ok(farms_started <= 1, "第一个农场建完之前不会再下一个单，实际 %d 个" % farms_started)
	await seconds(60.0)
	ok(World.has_building(player, "hu_farm"), "农场建好")
	ok(player.food_cap >= 12 + 6, "建好后人口上限提高")


func test_site_finder_avoids_obstacles() -> void:
	var bases := LevelBuilder.build_dev_level()
	await frames(2)
	var ai = bases["ally"]["ai"]
	var hall = bases["ally"]["hall"]
	for size in [Vector2i(2, 2), Vector2i(3, 3), Vector2i(4, 4)]:
		var site: Rect2i = ai._find_site(size)
		ok(site != Rect2i(), "找得到 %dx%d 的地" % [size.x, size.y])
		if site == Rect2i():
			continue
		ok(PathGrid.is_rect_free(site, 2), "%dx%d：选的地外扩两格都是空的" % [size.x, size.y])
		var c := PathGrid.cells_to_rect(site).get_center()
		ok(c.distance_to(hall.center()) <= 520.0, "%dx%d：离主基地 520 像素内" % [size.x, size.y])
		ok(not hall.rect().intersects(PathGrid.cells_to_rect(site)), "%dx%d：不压着主基地" % [size.x, size.y])
		var to_hall: Vector2 = hall.center() - c
		var entry: Vector2 = c + to_hall.normalized() * (maxf(size.x, size.y) * 16.0 + 24.0)
		var from: Vector2 = hall.approach_point(c, 24.0)
		ok(PathGrid.has_path(from, entry), "%dx%d：从主基地走得过去" % [size.x, size.y])
```


##### `tests/cases/pr2/test_resource_and_worker.gd`（新建，172 行）

```gdscript
extends "res://tests/support/test_case.gd"
## PR2 验收（资源与工人）：资源点占格与采集点、工人采金循环、伐木循环、
## 资源枯竭后换目标、工人建造、建完后回去接着采、多个工人一起建更快。

const ResourceScript := preload("res://scripts/buildings/resource_node.gd")
const WorkerScript := preload("res://scripts/units/worker.gd")

const MAP := Rect2(0, 0, 1600, 1600)

var player: PlayerState
var hall
var deliveries: Array = []       # 每次交付记录 [资源种类, 数量]


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 11
	player = World.add_player(World.TEAM_ALLY, "human", 500, 150)
	hall = World.spawn_building("hu_town_hall", player, Rect2i(8, 8, 4, 4), 1.0)
	deliveries = []
	World.resource_delivered.connect(func(_p, kind: String, amount: int) -> void:
		deliveries.append([kind, amount]))


## 主基地在格子 (8..11, 8..11)，也就是像素 (256..384, 256..384)
func test_gold_mine_setup() -> void:
	var mine = World.spawn_resource(ResourceScript.Kind.GOLD, Rect2i(6, 16, 3, 3), 2500.0)
	await frames(1)
	eq(mine.resource_kind(), "gold", "种类是金矿")
	ok(PathGrid.is_solid(Vector2i(7, 17)), "金矿占的格子是障碍")
	ok(not PathGrid.is_solid(Vector2i(5, 17)), "金矿旁边的格子能走")
	ok(World.resource_nodes.has(mine), "登记到世界的资源列表")
	var point: Vector2 = mine.harvest_point_near(Vector2(320, 400))
	ok(not PathGrid.is_solid_at(point), "采集点不在障碍里")
	ok(not Rect2(192, 512, 96, 96).has_point(point), "采集点在金矿外面")
	var other: Vector2 = mine.harvest_point_near(Vector2(320, 400), 1)
	ok(point != other, "站位槽位不同，采集点错开")
	near(mine.take(10.0), 10.0, 0.001, "取走 10 金")
	near(mine.amount_left, 2490.0, 0.001, "剩 2490")
	mine.amount_left = 5.0
	near(mine.take(10.0), 5.0, 0.001, "只剩 5 时最多取 5")
	ok(mine.is_depleted(), "取完就枯竭")
	near(mine.take(10.0), 0.0, 0.001, "枯竭后取不到")
	ok(PathGrid.is_solid(Vector2i(7, 17)), "枯竭的金矿仍然是障碍")


func test_tree_depleted_frees_cell() -> void:
	var tree = World.spawn_resource(ResourceScript.Kind.LUMBER, Rect2i(20, 20, 1, 1), 40.0)
	await frames(1)
	ok(PathGrid.is_solid(Vector2i(20, 20)), "树占的格子是障碍")
	tree.take(40.0)
	ok(tree.is_depleted(), "砍完的树枯竭")
	ok(not World.resource_nodes.has(tree), "枯竭的树从资源列表移除")
	ok(not PathGrid.is_solid(Vector2i(20, 20)), "树倒了，格子能走了")
	await frames(2)
	ok(not is_instance_valid(tree), "树节点被释放")


func test_spawned_worker_is_worker() -> void:
	var w = World.spawn_worker("hu_peasant", player, Vector2(430, 320))
	await frames(1)
	ok(w is WorkerScript, "spawn_worker 生成的是工人脚本")
	ok(not w.stats.can_fight, "工人不自动索敌")
	ok(not w.is_busy(), "刚出生没有活")
	eq(player.food_used, 1, "工人占 1 人口")


func test_gold_cycle() -> void:
	var mine = World.spawn_resource(ResourceScript.Kind.GOLD, Rect2i(6, 16, 3, 3), 5000.0)
	var w = World.spawn_worker("hu_peasant", player, Vector2(340, 420))
	await frames(2)
	w.order_gather(mine, hall, 0)
	eq(w.job, WorkerScript.Job.TO_NODE, "下令后去资源点")
	eq(w.resource_type, "gold", "采的是金")
	# 一趟：走到矿边 -> 采 1 秒 -> 走回主基地 -> 交付。这段距离很近，一趟两秒多
	await seconds(30.0)
	var trips := deliveries.size()
	ok(trips >= 6, "30 秒内至少交付 6 趟金子，实际 %d" % trips)
	# 一趟至少要走过去、采 1 秒、走回来，30 秒不该超过 15 趟；超过说明资源凭空产生
	ok(trips <= 15, "30 秒内不该超过 15 趟，实际 %d" % trips)
	eq(player.gold, 500 + 10 * trips, "每趟 10 金")
	ok(w.is_busy(), "工人一直在循环干活")
	for d in deliveries:
		eq(d[0], "gold", "交付的是金子")
		eq(d[1], 10, "每趟数量是 10")


func test_lumber_cycle() -> void:
	var tree = World.spawn_resource(ResourceScript.Kind.LUMBER, Rect2i(13, 9, 1, 1), 100.0)
	var w = World.spawn_worker("hu_peasant", player, Vector2(430, 310))
	await frames(2)
	w.order_gather(tree, hall, 0)
	eq(w.resource_type, "lumber", "采的是木")
	await seconds(25.0)
	var trips := deliveries.size()
	ok(trips >= 3, "25 秒内至少交付 3 趟木头，实际 %d" % trips)
	eq(player.lumber, 150 + 10 * trips, "每趟 10 木")
	near(tree.amount_left, 100.0 - 10.0 * trips, 0.001, "树的木材相应减少")


func test_worker_retargets_when_depleted() -> void:
	# 第一棵树只够采一趟，采完工人要自己换到第二棵
	var tree_a = World.spawn_resource(ResourceScript.Kind.LUMBER, Rect2i(13, 9, 1, 1), 10.0)
	var tree_b = World.spawn_resource(ResourceScript.Kind.LUMBER, Rect2i(13, 12, 1, 1), 100.0)
	var w = World.spawn_worker("hu_peasant", player, Vector2(430, 310))
	await frames(2)
	w.order_gather(tree_a, hall, 0)
	await seconds(20.0)
	ok(not is_instance_valid(tree_a), "第一棵树被砍倒")
	ok(w.is_busy(), "工人没有闲下来")
	if is_instance_valid(w.resource_node):
		eq(w.resource_node, tree_b, "换到了第二棵树")
	ok(player.lumber >= 150 + 20, "两棵树都采到了，实际多了 %d 木" % (player.lumber - 150))


func test_worker_constructs() -> void:
	var site = World.spawn_building("hu_farm", player, Rect2i(14, 6, 2, 2), 0.0)
	await frames(1)
	ok(not site.is_constructed, "刚放下的建筑没建好")
	near(site.progress, 0.0, 0.001, "进度是 0")
	ok(site.hp < site.max_hp() * 0.2, "刚放下的建筑只有一成血")
	ok(PathGrid.is_solid(Vector2i(14, 6)), "工地已经占了格子")
	var w = World.spawn_worker("hu_peasant", player, Vector2(520, 260))
	await frames(2)
	var food_before := player.food_cap
	w.order_construct(site)
	ok(site.builders.has(w), "工人登记为建造者")
	ok(w.is_constructing(), "工人在建造")
	var built: bool = await wait_until(func() -> bool: return not is_instance_valid(site) or site.is_constructed, 60 * 60)
	ok(built, "一分钟内建完农场（建造时间 35 秒，加上走路）")
	ok(site.is_constructed, "农场建成")
	eq(player.food_cap, food_before + 6, "建成后提供 6 人口")
	near(site.hp, site.max_hp(), 0.001, "建成后血量回满")
	await frames(5)
	ok(not site.builders.has(w), "建完后工人不再登记为建造者")
	ok(not w.is_busy(), "没安排后续采集的工人，建完后待命")


func test_builder_resumes_gathering() -> void:
	var mine = World.spawn_resource(ResourceScript.Kind.GOLD, Rect2i(6, 16, 3, 3), 5000.0)
	var w = World.spawn_worker("hu_peasant", player, Vector2(340, 420))
	await frames(2)
	w.order_gather(mine, hall, 0)
	await seconds(3.0)
	var site = World.spawn_building("hu_farm", player, Rect2i(14, 6, 2, 2), 0.0)
	w.order_construct(site)
	ok(w.is_constructing(), "被叫去建造")
	await wait_until(func() -> bool: return not is_instance_valid(site) or site.is_constructed, 60 * 60)
	await frames(10)
	ok(w.is_busy() and w.resource_type == "gold", "建完后回去接着采金（job=%d，type=%s）" % [w.job, w.resource_type])


func test_two_builders_are_faster() -> void:
	var solo = World.spawn_building("hu_barracks", player, Rect2i(14, 8, 3, 3), 0.0)
	var w1 = World.spawn_worker("hu_peasant", player, Vector2(520, 300))
	w1.order_construct(solo)
	await frames(2)
	for i in 300:
		solo.add_build_progress(0.1)
	near(solo.progress, 30.0 / 60.0, 0.05, "一个工人建 30 秒，进度一半")
	var duo = World.spawn_building("hu_barracks", player, Rect2i(14, 14, 3, 3), 0.0)
	var w2 = World.spawn_worker("hu_peasant", player, Vector2(520, 500))
	var w3 = World.spawn_worker("hu_peasant", player, Vector2(560, 500))
	duo.register_builder(w2)
	duo.register_builder(w3)
	for i in 300:
		duo.add_build_progress(0.1)
		duo.add_build_progress(0.1)
	# 两个工人效率是 1.6 倍：30 秒建了 48 秒的量
	near(duo.progress, 48.0 / 60.0, 0.05, "两个工人建 30 秒，进度八成")
	ok(duo.progress > solo.progress, "两个工人比一个快")
```

#### 修改的文件

共 9 个，用下面的内容**整个替换**原文件（不要手工合并）：

- `data/constants.json`
- `scripts/core/world.gd`
- `scripts/systems/main.gd`
- `scripts/units/unit.gd`
- `scripts/units/unit_overlay.gd`
- `scenes/main.tscn`
- `tests/cases/pr0/test_data_and_core.gd`
- `tests/cases/pr1/test_unit_movement.gd`
- `tests/support/test_case.gd`


##### `data/constants.json`（修改，整文件替换，53 行）

```json
{
 "_note": "规则参数。改这个文件不用重跑导入脚本，重启游戏即可。数值在 PR10 用模拟校准。",
 "economy": {
  "start_gold": 500,
  "start_lumber": 150,
  "gold_per_trip": 10,
  "lumber_per_trip": 10,
  "mine_time": 1.0,
  "chop_time": 4.0,
  "tree_lumber": 100,
  "mine_gold": 12000
 },
 "upgrades": {
  "attack": {
   "name_cn": "攻击升级",
   "_source": "人族铁匠铺剑 / 火药升级的官方费用；兽族战争磨坊首版先用同一套，PR10 再分族",
   "levels": [
    {"gold": 100, "lumber": 50, "time": 60, "min_tier": 1, "damage_bonus": 1.5},
    {"gold": 150, "lumber": 175, "time": 60, "min_tier": 2, "damage_bonus": 3.0}
   ]
  },
  "armor": {
   "name_cn": "护甲升级",
   "_source": "人族铁匠铺护甲升级的官方费用",
   "levels": [
    {"gold": 100, "lumber": 50, "time": 60, "min_tier": 1, "armor_bonus": 2},
    {"gold": 125, "lumber": 75, "time": 60, "min_tier": 2, "armor_bonus": 4}
   ]
  }
 },
 "unit": {
  "acquire_range_px": 240,
  "guard_leash_px": 320,
  "acquire_interval": 0.3,
  "repath_interval": 0.8,
  "stuck_seconds": 0.8,
  "give_up_seconds": 3.0,
  "separation_radius": 44.0,
  "separation_weight": 1.2,
  "projectile_speed_px": 600.0,
  "corpse_seconds": 0.6
 },
 "ai": {
  "think_interval": 2.0,
  "target_workers": 12,
  "gold_workers": 5,
  "start_workers": 5,
  "tier2_minute": 3.0,
  "food_margin": 6,
  "army_cap_t1": 12,
  "army_cap_t2": 24
 }
}
```


##### `scripts/core/world.gd`（修改，整文件替换，322 行）

```gdscript
extends Node
## 世界注册表（autoload：World）。所有势力，以及它们拥有的单位、建筑、资源点都登记在这里，
## 提供"谁和谁敌对""谁离谁最近"这类全局查询，也是所有生成函数的入口。
## 生成 / 训练完成 / 资源交付等信号从这里发出。
##
## 阵营：TEAM_ALLY = 友方（AI 队友 + 玩家英雄），TEAM_ENEMY = 敌方，TEAM_NEUTRAL = 野怪（见谁都打）。

signal unit_spawned(unit: Node)
signal unit_trained(building: Node, unit: Node)
signal unit_damaged(unit: Node, amount: float, source: Node)
signal unit_died(unit: Node, killer: Node)
signal building_spawned(building: Node)
signal building_completed(building: Node)
signal building_damaged(building: Node, amount: float, source: Node)
signal building_died(building: Node, killer: Node)
signal resource_delivered(player: PlayerState, kind: String, amount: int)

const UnitScript := preload("res://scripts/units/unit.gd")
const WorkerScript := preload("res://scripts/units/worker.gd")
const BuildingScript := preload("res://scripts/buildings/building.gd")
const ResourceScript := preload("res://scripts/buildings/resource_node.gd")
const UNIT_SCENE := preload("res://scenes/units/unit.tscn")
const BUILDING_SCENE := preload("res://scenes/buildings/building.tscn")
const RESOURCE_SCENE := preload("res://scenes/resources/resource_node.tscn")

const TEAM_ALLY := 0
const TEAM_ENEMY := 1
const TEAM_NEUTRAL := 2

var players: Array = []            # PlayerState
var units: Array = []              # 存活单位（含工人、英雄）
var buildings: Array = []          # 存活建筑（含建造中）
var resource_nodes: Array = []     # 金矿和树
var map_rect: Rect2 = Rect2(0, 0, 2560, 1920)
var unit_root: Node2D              # 所有单位挂在这下面（开了 y 排序，下面的挡住上面的）
var level_root: Node               # 这一关的 AI 节点等挂在下面，重开时整个释放
var rng := RandomNumberGenerator.new()
var _next_slot: int = 0            # 工人采集站位的轮转槽位


func _ready() -> void:
	# 固定种子：同样的操作得到同样的随机结果，无头模拟才可复现
	rng.seed = 20261128
	unit_root = Node2D.new()
	unit_root.name = "UnitRoot"
	unit_root.y_sort_enabled = true
	add_child(unit_root)
	level_root = Node.new()
	level_root.name = "LevelRoot"
	add_child(level_root)


## 清空整个世界。测试之间、重开关卡时调用。
## immediate = true 会立刻释放节点（只能在测试或关卡切换时用，不能在这些节点自己的回调里用）。
func reset(immediate: bool = true) -> void:
	# 先释放 AI 节点：它们手里还攥着建筑和单位的引用
	for child in level_root.get_children().duplicate():
		if is_instance_valid(child):
			if immediate:
				child.free()
			else:
				child.queue_free()
	for list in [units, buildings, resource_nodes]:
		for node in list:
			if is_instance_valid(node):
				if immediate:
					node.free()
				else:
					node.queue_free()
	units = []
	buildings = []
	resource_nodes = []
	players = []
	_next_slot = 0
	# 清掉残留的单位节点（尸体等）
	for child in unit_root.get_children().duplicate():
		if is_instance_valid(child):
			if immediate:
				child.free()
			else:
				child.queue_free()


## 把一个属于"这一关"的节点（势力 AI 等）挂到世界下，重开时会被自动释放
func add_level_node(node: Node) -> Node:
	level_root.add_child(node)
	return node


func add_player(team: int, faction: String, start_gold: int = 0, start_lumber: int = 0) -> PlayerState:
	var p := PlayerState.new()
	p.id = players.size()
	p.team = team
	p.faction = faction
	p.gold = start_gold
	p.lumber = start_lumber
	players.append(p)
	return p


func get_player(player_id: int) -> PlayerState:
	return players[player_id] if player_id >= 0 and player_id < players.size() else null


## 某阵营的第一个势力
func player_of_team(team: int) -> PlayerState:
	for p in players:
		if p.team == team:
			return p
	return null


## 两个势力是否敌对。不同阵营就敌对，所以野怪对双方都敌对
func is_hostile(a: PlayerState, b: PlayerState) -> bool:
	return a != null and b != null and a.team != b.team


# ---------------------------------------------------------------------------
# 生成
# ---------------------------------------------------------------------------

## 生成一个单位并登记。
## 工人会自动换成工人脚本（PR5 起英雄同理），所以一般不用传 script_override；
## 只有要做"把普通单位换成别的脚本"这种特殊事情时才传。
## pos 被别的单位占着或落在障碍里时，会挪到最近的空位。
func spawn_unit(stats_key: String, owner_player: PlayerState, pos: Vector2, script_override: GDScript = null) -> UnitScript:
	var unit: UnitScript = UNIT_SCENE.instantiate()
	var kind := DataRegistry.get_unit(stats_key).kind
	var script: GDScript = script_override
	if script == null and kind == "worker":
		script = WorkerScript
	if script != null:
		unit.set_script(script)
	unit.setup(stats_key, owner_player)
	unit.global_position = find_free_spot(pos, unit.stats.radius)
	unit_root.add_child(unit)
	return unit


## 生成一个工人
func spawn_worker(stats_key: String, owner_player: PlayerState, pos: Vector2) -> WorkerScript:
	return spawn_unit(stats_key, owner_player, pos, WorkerScript)


## 生成一栋建筑。start_progress = 1 表示直接是建好的
func spawn_building(stats_key: String, owner_player: PlayerState, cell_rect: Rect2i, start_progress: float = 0.0) -> BuildingScript:
	var building: BuildingScript = BUILDING_SCENE.instantiate()
	building.setup(stats_key, owner_player, cell_rect, start_progress)
	level_root.add_child(building)
	return building


## 生成一个资源点。kind 用 ResourceScript.Kind，amount 是总量（岩石可省略）
func spawn_resource(kind: int, cell_rect: Rect2i, amount: float = 0.0) -> ResourceScript:
	var node: ResourceScript = RESOURCE_SCENE.instantiate()
	node.setup(kind, cell_rect, amount)
	level_root.add_child(node)
	return node


## 工人采集站位的轮转槽位：0, 1, 2, 3, 0, 1 ...
func next_slot() -> int:
	var s := _next_slot % 4
	_next_slot += 1
	return s


## 从 pos 出发由近到远找一个空位：不在障碍里，也不压着别的单位。
## 同一帧里连续生成多个单位也能各自错开。找不到就原样返回 pos。
func find_free_spot(pos: Vector2, radius: float, max_radius: int = 10) -> Vector2:
	var start := PathGrid.nearest_free_cell(PathGrid.to_cell(pos))
	for r in range(0, max_radius + 1):
		for x in range(start.x - r, start.x + r + 1):
			for y in range(start.y - r, start.y + r + 1):
				# 只看当前这一圈
				if maxi(absi(x - start.x), absi(y - start.y)) != r:
					continue
				var cell := Vector2i(x, y)
				if PathGrid.is_solid(cell):
					continue
				var candidate := PathGrid.cell_center(cell)
				if _spot_is_clear(candidate, radius):
					return candidate
	return PathGrid.cell_center(start)


func _spot_is_clear(spot: Vector2, radius: float) -> bool:
	for u in UnitGrid.query(spot, radius * 3.0 + 4.0):
		if is_instance_valid(u) and not u.dead and u.global_position.distance_to(spot) < radius + u.stats.radius + 1.0:
			return false
	return true


# ---------------------------------------------------------------------------
# 登记（单位、建筑、资源点在 _ready 里登记，销毁时注销）
# ---------------------------------------------------------------------------

func register_unit(unit: Node) -> void:
	if units.has(unit):
		return
	units.append(unit)
	if unit.player != null:
		unit.player.food_used += unit.stats.food
	# 空间哈希每帧才重建一次；同一帧里再生成单位时也要能看见它
	UnitGrid.register(unit)
	unit_spawned.emit(unit)


func unregister_unit(unit: Node) -> void:
	var idx := units.find(unit)
	if idx >= 0:
		units.remove_at(idx)
		if unit.player != null and unit.stats != null:
			unit.player.food_used = maxi(0, unit.player.food_used - unit.stats.food)


func register_building(building: Node) -> void:
	if buildings.has(building):
		return
	buildings.append(building)
	building_spawned.emit(building)


func unregister_building(building: Node) -> void:
	var idx := buildings.find(building)
	if idx >= 0:
		buildings.remove_at(idx)
		if building.is_constructed and building.player != null:
			building.player.food_cap = maxi(0, building.player.food_cap - building.stats.provides_food)


func register_resource(node: Node) -> void:
	if not resource_nodes.has(node):
		resource_nodes.append(node)


func unregister_resource(node: Node) -> void:
	resource_nodes.erase(node)


## 升级研究完成后调用：让该势力所有已在场的单位重新取一遍升级加成
func apply_upgrades(player: PlayerState) -> void:
	for u in units:
		if is_instance_valid(u) and not u.dead and u.player == player:
			u.apply_upgrades()


# ---------------------------------------------------------------------------
# 查询
# ---------------------------------------------------------------------------

func alive_units_of(player: PlayerState) -> Array:
	var result: Array = []
	for u in units:
		if is_instance_valid(u) and not u.dead and u.player == player:
			result.append(u)
	return result


## player 是否有已建成的某 key 建筑
func has_building(player: PlayerState, key: String) -> bool:
	for b in buildings:
		if is_instance_valid(b) and not b.dead and b.player == player and b.stats.key == key and b.is_constructed:
			return true
	return false


## player 有几个某 key 的建筑。include_constructing = 是否算上还在建的
func count_buildings(player: PlayerState, key: String, include_constructing: bool = true) -> int:
	var n := 0
	for b in buildings:
		if not is_instance_valid(b) or b.dead or b.player != player or b.stats.key != key:
			continue
		if b.is_constructed or include_constructing:
			n += 1
	return n


## player 的建筑列表；key 不为空时只取该 key
func buildings_of(player: PlayerState, key: String = "") -> Array:
	var result: Array = []
	for b in buildings:
		if is_instance_valid(b) and not b.dead and b.player == player and (key == "" or b.stats.key == key):
			result.append(b)
	return result


## 离 pos 最近的某类资源（"gold" / "lumber"）。找不到或超出 max_dist 返回 null
func find_resource(kind: String, pos: Vector2, max_dist: float = INF) -> Node:
	var best: Node = null
	var best_dist := max_dist
	for node in resource_nodes:
		if not is_instance_valid(node) or node.depleted or node.resource_kind() != kind:
			continue
		var d: float = pos.distance_to(node.center())
		if d < best_dist:
			best_dist = d
			best = node
	return best


## 该势力所有生产建筑的队列里排着的单位一共占多少人口。
## 判断"还能不能出兵"必须用这个，而不是单栋建筑自己的队列：
## 两三个建筑各排一个兵，各自看都没超上限，一起出营就超了。
func queued_food(player: PlayerState) -> int:
	var total := 0
	for b in buildings_of(player):
		total += b.queued_food()
	return total


## 离 pos 最近的、已建成的资源交付点（主基地）。没有返回 null
func nearest_depot(player: PlayerState, pos: Vector2) -> BuildingScript:
	var best: BuildingScript = null
	var best_dist := INF
	for b in buildings_of(player):
		if b.is_constructed and b.stats.is_depot:
			var d: float = pos.distance_to(b.center())
			if d < best_dist:
				best_dist = d
				best = b
	return best
```


##### `scripts/systems/main.gd`（修改，整文件替换，41 行）

```gdscript
extends Node2D
## 游戏场景根节点。
## PR2：用开发地图摆出两个 AI 势力的基地，玩家有一个能移动的英雄；左上角的文字是调试状态。
## PR7 换成读关卡配置 + 正式 HUD。

const HeroCommandScript := preload("res://scripts/systems/hero_command.gd")
const LevelBuilder := preload("res://scripts/systems/level_builder.gd")

## 英雄出生点：友方主基地右上方
const HERO_SPAWN := Vector2(560, 1330)
const HELP_TEXT := "右键移动 / A 再左键攻击移动 / S 停 / H 驻守 / 空格回英雄 / 方向键或屏幕边缘移镜头 / 滚轮缩放 / G 网格"

var hero
var _bases: Dictionary = {}

@onready var ground: Node2D = $Ground
@onready var camera: Camera2D = $Camera2D
@onready var hero_command: HeroCommandScript = $HeroCommand
@onready var debug_label: Label = $Hud/DebugLabel


func _ready() -> void:
	_bases = LevelBuilder.build_dev_level()
	var ally: PlayerState = _bases["ally"]["player"]
	hero = World.spawn_unit("hu_archmage", ally, HERO_SPAWN)
	hero_command.bind_hero(hero)
	camera.jump_to(hero.global_position)
	ground.map_rect = World.map_rect
	ground.queue_redraw()


func _process(_delta: float) -> void:
	var lines: Array[String] = [HELP_TEXT]
	for side in ["ally", "enemy"]:
		lines.append(_bases[side]["ai"].status_line())
	debug_label.text = "\n".join(lines)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("debug_grid"):
		ground.toggle_grid()
```


##### `scripts/units/unit.gd`（修改，整文件替换，424 行）

```gdscript
extends CharacterBody2D
## 单位基类：移动、寻路跟随、局部避让、指令状态机。
## 工人（worker.gd）和英雄（hero.gd，PR5）继承本类。
## 场景是 scenes/units/unit.tscn。生成单位用 World.spawn_unit()，不要直接 instantiate。
##
## 移动分四层：
##   1. PathGrid 用 A* 算出绕开静态障碍的路径（只看建筑、树、岩石，不看别的单位）
##   2. _steer() 做单位之间的分离和"迎面错车靠右"
##   3. 物理碰撞兜底，单位之间不会重叠
##   4. 卡住处理：半秒内几乎没动算卡住 -> 重算路径 + 随机侧移 + 短暂穿过别的单位；
##      离目的地很近只是被人挡着，算作到达；太久没进展就放弃这次移动

signal died(unit: Node)

enum State { IDLE, MOVE, ATTACK_MOVE, ATTACK, RETURN, HOLD, DEAD }

## 卡住判定：1 秒内位移不到 STUCK_MOVE_PX 就算没进展。
## 每 PROBE_WINDOW 秒采样一次，保留最近 PROBE_SAMPLES 个采样点
const PROBE_WINDOW := 0.5
const PROBE_SAMPLES := 3
const STUCK_MOVE_PX := 12.0
## 离目的地这么近、又被挡住时，算作到达（工人采集不走这条规则，它们必须走到点）
const RELAXED_ARRIVE_PX := 28.0
## 被人群挡住时不会立刻放弃：先等 RETRY_DELAY 秒再试，最多重试 MAX_RETRIES 次
const MAX_RETRIES := 4
const RETRY_DELAY := 1.0

@onready var body_sprite: Sprite2D = $Body
@onready var collision: CollisionShape2D = $CollisionShape2D
@onready var overlay: Node2D = $Overlay

var stats: UnitStats
var player: PlayerState
var modifiers: StatSet             # 运行时属性：升级、buff、减速都加在这上面
var state: int = State.IDLE
var hp: float = 1.0
var mana: float = 0.0
var dead: bool = false
var is_selected: bool = false      # 只有玩家英雄会选中

var move_path := PackedVector2Array()
var move_dest := Vector2.ZERO      # 当前移动命令的最终目的地
var guard_pos := Vector2.ZERO      # 站岗点：自动索敌追出去超过 leash 就回到这里

# 规则常量，setup() 时从 data/constants.json 读一次，避免热路径里查字典
var acquire_range: float = 240.0
var guard_leash: float = 320.0
var acquire_interval: float = 0.3
var repath_interval: float = 0.8
var stuck_seconds: float = 0.8
var give_up_seconds: float = 3.0
var separation_radius: float = 44.0
var separation_weight: float = 1.2

var _repath_timer: float = 0.0
var _stuck_time: float = 0.0        # 连续"没进展"的秒数
var _probe_history: Array[Vector2] = []   # 最近几次卡住采样的位置
var _probe_timer: float = 0.0
var _jitter_dir := Vector2.ZERO
var _jitter_time: float = 0.0
var _pass_through_time: float = 0.0  # > 0 期间不和其他单位碰撞
var _passing_through: bool = false
var _relax_arrive: bool = true      # 这次的移动是否允许"接近就算到"
var _retries: int = 0               # 这次移动已经重试了几次
var _wait_timer: float = 0.0        # > 0 表示正在"等一会儿再重试"
var _speed_mult: float = 1.0        # 减速等效果用（PR3 / PR5）
var _tick_count: int = 0            # 单位自己的物理帧计数
var _overlay_phase: int = 0         # 低频检查的错峰相位（0~5）


# ---------------------------------------------------------------------------
# 生命周期
# ---------------------------------------------------------------------------

## 生成之后、加入场景树之前调用
func setup(stats_key: String, owner_player: PlayerState) -> void:
	stats = DataRegistry.get_unit(stats_key)
	player = owner_player
	modifiers = StatSet.new({
		"max_hp": float(stats.hp),
		"move_speed": stats.move_speed_px,
		"armor": stats.armor,
		"attack_damage": (stats.damage_min + stats.damage_max) * 0.5,
		"attack_cooldown": stats.attack_cooldown,
	})
	hp = float(stats.hp)
	mana = float(stats.mana)
	var unit_cfg: Dictionary = DataRegistry.constants.get("unit", {})
	acquire_range = float(unit_cfg.get("acquire_range_px", 240.0))
	guard_leash = float(unit_cfg.get("guard_leash_px", 320.0))
	acquire_interval = float(unit_cfg.get("acquire_interval", 0.3))
	repath_interval = float(unit_cfg.get("repath_interval", 0.8))
	give_up_seconds = float(unit_cfg.get("give_up_seconds", 3.0))
	separation_radius = float(unit_cfg.get("separation_radius", 44.0))
	separation_weight = float(unit_cfg.get("separation_weight", 1.2))
	_overlay_phase = World.rng.randi_range(0, 5)


func _ready() -> void:
	guard_pos = global_position
	move_dest = global_position
	_probe_history = [global_position]
	# 碰撞形状每个单位一份（场景里的形状资源是共享的，不能直接改半径）
	var shape := CircleShape2D.new()
	shape.radius = stats.radius
	collision.shape = shape
	_apply_sprite()
	apply_upgrades()
	World.register_unit(self)


## 读取本势力的攻击 / 护甲升级等级，刷新自己的加成。
## 生成时和研究完成时（World.apply_upgrades）各调用一次
func apply_upgrades() -> void:
	if player == null:
		return
	var attack_level := player.upgrade_level("attack")
	if attack_level > 0:
		var info := DataRegistry.upgrade_level_info("attack", attack_level)
		modifiers.add_modifier("upgrade", "attack_damage", float(info.get("damage_bonus", 0.0)))
	else:
		modifiers.remove_modifier("upgrade", "attack_damage")
	var armor_level := player.upgrade_level("armor")
	if armor_level > 0:
		var info := DataRegistry.upgrade_level_info("armor", armor_level)
		modifiers.add_modifier("upgrade", "armor", float(info.get("armor_bonus", 0.0)))
	else:
		modifiers.remove_modifier("upgrade", "armor")


func _physics_process(delta: float) -> void:
	if dead:
		return
	_tick_count += 1
	_tick_common(delta)
	_tick_state(delta)
	# 血条不用每帧重画，按单位错开，每 6 个物理帧轮到一次。
	# 用单位自己的帧计数而不是全局帧号：这样测试结果不随"之前跑过多少帧"变化，可以复现
	if _tick_count % 6 == _overlay_phase:
		overlay.queue_redraw()


## 每帧都要做的计时和回复
func _tick_common(delta: float) -> void:
	_repath_timer -= delta
	if _jitter_time > 0.0:
		_jitter_time -= delta


## 按状态推进。子类可以覆盖它来接管行为（工人就是这样做的）
func _tick_state(delta: float) -> void:
	match state:
		State.MOVE, State.RETURN:
			if _follow_path(delta):
				_finish_move()
		State.ATTACK_MOVE:
			# PR3 会在这里先打路上遇到的敌人；现在只负责走到目标点
			if _follow_path(delta):
				_finish_move()
		State.IDLE, State.HOLD:
			velocity = Vector2.ZERO
			# 和别的单位叠在一起时自己让开（每 6 帧查一次）
			if _tick_count % 6 == _overlay_phase:
				_separate_if_overlapping()


# ---------------------------------------------------------------------------
# 指令
# ---------------------------------------------------------------------------

## 移动到某点，途中不理敌人
func issue_move(dest: Vector2) -> void:
	state = State.MOVE
	_retries = 0
	_path_to(dest)


## 攻击移动：沿途遇到敌人就打，打完继续走
func issue_attack_move(dest: Vector2) -> void:
	state = State.ATTACK_MOVE
	_retries = 0
	_path_to(dest)


## 停下：原地待命，这里成为新的站岗点
func stop() -> void:
	_clear_path()
	_set_idle()


## 驻守：原地不动，只打射程内的敌人（PR3 实现攻击部分）
func hold_position() -> void:
	_clear_path()
	state = State.HOLD
	guard_pos = global_position


## 这次移动结束了（到达或放弃）：清掉路径，原地待命
func _finish_move() -> void:
	_clear_path()
	_set_idle()


func _set_idle() -> void:
	state = State.IDLE
	velocity = Vector2.ZERO
	_set_passing_through(false)
	guard_pos = global_position


func _clear_path() -> void:
	move_path = PackedVector2Array()
	move_dest = global_position
	_stuck_time = 0.0


## relax_arrive = false 时必须走到点（工人采矿、送资源用）
func _path_to(dest: Vector2, relax_arrive: bool = true) -> void:
	move_dest = dest
	move_path = PathGrid.find_path(global_position, dest)
	_repath_timer = repath_interval
	_stuck_time = 0.0
	_probe_history = [global_position]
	_probe_timer = PROBE_WINDOW
	_relax_arrive = relax_arrive


# ---------------------------------------------------------------------------
# 移动
# ---------------------------------------------------------------------------

## 沿路径走一帧。返回 true = 已到达（或放弃），调用方据此切回待命
func _follow_path(delta: float) -> bool:
	# 站在障碍格里（比如建筑刚好建在身上）：先直走到最近的空闲格
	if _escape_if_buried():
		return false
	# 重试前的等待期：先停一下，让挡路的人散开，时间一到重新寻路
	if _wait_timer > 0.0:
		_wait_timer -= delta
		velocity = Vector2.ZERO
		if _wait_timer <= 0.0:
			_path_to(move_dest, _relax_arrive)
		return false
	if move_path.is_empty():
		velocity = Vector2.ZERO
		return true
	# 路上定期重算，适应新出现的建筑
	if _repath_timer <= 0.0 and move_path.size() > 1:
		var fresh := PathGrid.find_path(global_position, move_dest)
		if not fresh.is_empty():
			move_path = fresh
		_repath_timer = repath_interval
	var wp := move_path[0]
	while move_path.size() > 1 and global_position.distance_to(wp) < 10.0:
		move_path.remove_at(0)
		wp = move_path[0]
	if move_path.size() == 1 and global_position.distance_to(wp) < 8.0:
		_clear_path()
		velocity = Vector2.ZERO
		return true
	var dir := (wp - global_position).normalized()
	dir = _steer(dir)
	velocity = dir * modifiers.get_value("move_speed") * _speed_mult
	if _pass_through_time > 0.0:
		_pass_through_time -= delta
	_set_passing_through(_pass_through_time > 0.0)
	move_and_slide()
	_update_facing()
	return _check_stuck(delta, dir)


## 卡住判定：每 PROBE_WINDOW 秒采样一次位置，和两个采样点之前（即 1 秒前）比。
## 只和半秒前比会被"原地来回摆动"骗过：每半秒都动了，净位移却是 0。
## 没进展就重算路径、侧移、短暂穿过别的单位。
## 返回 true = 这次移动可以结束了（接近目的地算到达，或者拖太久放弃）
func _check_stuck(delta: float, dir: Vector2) -> bool:
	_probe_timer -= delta
	if _probe_timer > 0.0:
		return false
	_probe_timer = PROBE_WINDOW
	_probe_history.append(global_position)
	if _probe_history.size() <= PROBE_SAMPLES:
		return false
	_probe_history.remove_at(0)
	if _probe_history[0].distance_to(global_position) >= STUCK_MOVE_PX:
		_stuck_time = 0.0
		return false
	_stuck_time += PROBE_WINDOW
	# 已经到目的地附近，只是挤不进去：算到了
	if _relax_arrive and global_position.distance_to(move_dest) < RELAXED_ARRIVE_PX:
		return true
	_repath_timer = 0.0
	if _jitter_time <= 0.0:
		var side := 1.0 if World.rng.randf() < 0.5 else -1.0
		_jitter_dir = dir.rotated(World.rng.randf_range(0.9, 2.0) * side)
		_jitter_time = 0.45
		_pass_through_time = 0.3
	if _stuck_time < give_up_seconds:
		return false
	# 拖太久了。先别放弃：原地等一会儿，让挡路的人先散开，再重试
	_stuck_time = 0.0
	_retries += 1
	if _retries > MAX_RETRIES:
		return true
	_wait_timer = RETRY_DELAY
	return false


## 单位之间的分离力 + 迎面错车靠右。返回调整后的方向（单位向量）
func _steer(dir: Vector2) -> Vector2:
	var sep := Vector2.ZERO
	var pos := global_position
	for u in UnitGrid.query(pos, separation_radius):
		if u == self or u.dead:
			continue
		# u 来自无类型数组，下面的局部变量要显式标类型
		var off: Vector2 = pos - u.global_position
		var dist: float = off.length()
		if dist < 0.01:
			# 完全重叠时按自己的固定方向分开，避免两边随机到同一边
			sep += _unique_dir() * 1.0
			continue
		if dist >= separation_radius:
			continue
		sep += off / dist * (1.0 - dist / separation_radius)
		# 对方朝我走来：双方都往自己的右手边偏，自然错开
		if dist < 40.0 and u.velocity.length() > 5.0 and dir.dot(u.velocity) < 0.0:
			sep += dir.rotated(-PI * 0.5) * 0.6
	var out := dir + sep * separation_weight
	if _jitter_time > 0.0:
		out += _jitter_dir * 1.5
	return out.normalized() if out.length_squared() > 0.0001 else dir


## 每个单位一个固定方向（0~360 度），完全重叠时用它分开
func _unique_dir() -> Vector2:
	return Vector2.RIGHT.rotated(TAU * float(get_instance_id() % 360) / 360.0)


## 待命时的位置微调（每 6 帧一次）：
##   1. 和别人叠在一起 -> 挪开
##   2. 有人朝我走来 -> 侧身让路（往对方前进方向的左侧，因为对方自己会往右手边偏）
##   3. 都没有，但偏离了站岗点 -> 走回去。
## 没有第 3 步的话，到达目标的单位会被路过的队友一点点推出 50~100 像素。
func _separate_if_overlapping() -> void:
	var push := Vector2.ZERO
	for u in UnitGrid.query(global_position, stats.radius * 3.0):
		if u == self or u.dead:
			continue
		var off: Vector2 = global_position - u.global_position
		var dist: float = off.length()
		var min_dist: float = stats.radius + u.stats.radius
		if dist < 0.01:
			push += _unique_dir() * min_dist
		elif dist < min_dist:
			push += off / dist * (min_dist - dist)
		elif dist < min_dist * 1.6 and u.is_moving() and u.velocity.length() > 5.0 and u.velocity.dot(off) > 0.0:
			push += u.velocity.rotated(PI * 0.5).normalized() * (min_dist * 1.6 - dist) * 0.6
	if push.length_squared() > 1.0:
		velocity = push.normalized() * modifiers.get_value("move_speed") * 0.35
	elif global_position.distance_to(guard_pos) > 6.0:
		var back := guard_pos - global_position
		velocity = back.normalized() * modifiers.get_value("move_speed") * minf(0.5, back.length() / 24.0)
	else:
		return
	move_and_slide()
	velocity = Vector2.ZERO


## 穿过其他单位期间关闭"单位"这一层的碰撞
func _set_passing_through(active: bool) -> void:
	if active == _passing_through:
		return
	_passing_through = active
	# 第 2 层是单位
	set_collision_mask_value(2, not active)


## 当前所在格是障碍时走向最近空闲格。返回 true = 正在脱困
func _escape_if_buried() -> bool:
	var cell := PathGrid.to_cell(global_position)
	if not PathGrid.is_solid(cell):
		return false
	var target := PathGrid.cell_center(PathGrid.nearest_free_cell(cell))
	velocity = (target - global_position).normalized() * modifiers.get_value("move_speed")
	move_and_slide()
	return true


func _update_facing() -> void:
	if absf(velocity.x) > 5.0:
		body_sprite.flip_h = velocity.x < 0.0


# ---------------------------------------------------------------------------
# 给外部用的查询
# ---------------------------------------------------------------------------

func max_hp() -> float:
	return modifiers.get_value("max_hp")


## 贴图在屏幕上的高度（像素），血条位置用。没有贴图时按碰撞半径估
func sprite_height() -> float:
	if body_sprite.texture != null:
		return body_sprite.texture.get_height() * body_sprite.scale.y
	return stats.radius * 2.0


func is_idle() -> bool:
	return state == State.IDLE


func is_moving() -> bool:
	return state == State.MOVE or state == State.ATTACK_MOVE or state == State.RETURN


func _apply_sprite() -> void:
	var tex: Texture2D = load(stats.sprite) if ResourceLoader.exists(stats.sprite) else null
	body_sprite.texture = tex
	body_sprite.scale = Vector2(stats.sprite_scale, stats.sprite_scale)
	if tex != null:
		# 贴图底边对齐原点（原点在脚底）
		body_sprite.offset = Vector2(0.0, -tex.get_height() * 0.5)
```


##### `scripts/units/unit_overlay.gd`（修改，整文件替换，51 行）

```gdscript
extends Node2D
## 单位脚下的绘制：影子、选中圈、血条；没有贴图时画一个阵营色圆点占位。
## 挂在 Unit 的 Overlay 子节点上，由 Unit 定期调用 queue_redraw()。

const BAR_W := 30.0
const BAR_H := 4.0

## 三种阵营的占位颜色和选中圈颜色（PR9 换成正式阵营色配置）
const TEAM_COLORS := {
	0: Color(0.25, 0.55, 1.0),     # 友方：蓝
	1: Color(1.0, 0.25, 0.2),      # 敌方：红
	2: Color(0.85, 0.75, 0.3),     # 中立：黄
}

const UnitScript := preload("res://scripts/units/unit.gd")

var unit: UnitScript


func _ready() -> void:
	unit = get_parent() as UnitScript


func _draw() -> void:
	if unit == null or unit.stats == null:
		return
	var radius: float = unit.stats.radius
	# 影子（压扁的圆）
	draw_set_transform(Vector2.ZERO, 0.0, Vector2(1.0, 0.5))
	draw_circle(Vector2.ZERO, radius * 1.15, Color(0, 0, 0, 0.28))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	var color: Color = TEAM_COLORS.get(unit.player.team if unit.player != null else 2, Color.GRAY)
	# 没有贴图时用阵营色圆点占位
	if unit.body_sprite.texture == null:
		draw_circle(Vector2.ZERO, radius, color)
		draw_arc(Vector2.ZERO, radius, 0.0, TAU, 20, color.darkened(0.5), 1.5)
	# 选中圈
	if unit.is_selected:
		draw_arc(Vector2(0, 2), radius + 5.0, 0.0, TAU, 28, Color(0.3, 1.0, 0.45, 0.95), 1.6)
	# 工人背着资源：头顶画个小点（金 = 黄，木 = 棕）
	var carry = unit.get("carry_amount")
	if carry != null and carry > 0:
		var carry_color := Color("f2c230") if unit.get("carry_type") == "gold" else Color("8a5a2b")
		draw_circle(Vector2(0.0, -unit.sprite_height() - 15.0), 4.0, carry_color)
	# 血条：选中或受伤时显示
	if unit.hp < unit.max_hp() - 0.01 or unit.is_selected:
		var ratio: float = clampf(unit.hp / unit.max_hp(), 0.0, 1.0)
		var top: float = -unit.sprite_height() - 9.0
		draw_rect(Rect2(-BAR_W * 0.5, top, BAR_W, BAR_H), Color(0, 0, 0, 0.75))
		var fill := Color(0.2, 0.9, 0.25) if ratio > 0.35 else Color(0.95, 0.2, 0.15)
		draw_rect(Rect2(-BAR_W * 0.5 + 1.0, top + 1.0, (BAR_W - 2.0) * ratio, BAR_H - 2.0), fill)
```


##### `scenes/main.tscn`（修改，整文件替换，31 行）

```ini
[gd_scene load_steps=5 format=3]

[ext_resource type="Script" path="res://scripts/systems/main.gd" id="1"]
[ext_resource type="Script" path="res://scripts/systems/ground.gd" id="2"]
[ext_resource type="Script" path="res://scripts/systems/hero_command.gd" id="3"]
[ext_resource type="Script" path="res://scripts/systems/game_camera.gd" id="4"]

[node name="Main" type="Node2D"]
script = ExtResource("1")

[node name="Ground" type="Node2D" parent="."]
script = ExtResource("2")
show_solid = true

[node name="Camera2D" type="Camera2D" parent="."]
position = Vector2(560, 1330)
script = ExtResource("4")

[node name="HeroCommand" type="Node" parent="."]
script = ExtResource("3")

[node name="Hud" type="CanvasLayer" parent="."]

[node name="DebugLabel" type="Label" parent="Hud"]
offset_left = 12.0
offset_top = 8.0
offset_right = 1100.0
offset_bottom = 90.0
theme_override_colors/font_outline_color = Color(0, 0, 0, 1)
theme_override_constants/outline_size = 5
theme_override_font_sizes/font_size = 14
```


##### `tests/cases/pr0/test_data_and_core.gd`（修改，整文件替换，154 行）

```gdscript
extends "res://tests/support/test_case.gd"
## PR0 验收：数据导入正确、克制表和护甲公式、属性叠加、势力资源、输入动作、主场景能加载。


func test_data_files_load() -> void:
	eq(DataRegistry.load_errors.size(), 0, "数据文件都存在且能解析")
	ok(DataRegistry.units.size() >= 12, "至少导入 12 个单位，实际 %d" % DataRegistry.units.size())
	ok(DataRegistry.buildings.size() >= 16, "至少导入 16 个建筑，实际 %d" % DataRegistry.buildings.size())
	ok(DataRegistry.const_value("economy.start_gold", 0) == 500, "能读到常量 economy.start_gold")


func test_armor_types_are_fixed() -> void:
	# 调研数据里这些实体的护甲类型字段是材质（Flesh / Metal），导入脚本必须修正
	eq(DataRegistry.get_unit("hu_footman").armor_type, "heavy", "步兵是重甲")
	eq(DataRegistry.get_unit("hu_rifleman").armor_type, "medium", "火枪手是中甲")
	eq(DataRegistry.get_unit("hu_priest").armor_type, "unarmored", "牧师是无甲")
	eq(DataRegistry.get_unit("hu_archmage").armor_type, "hero", "大法师是英雄甲")
	eq(DataRegistry.get_unit("or_peon").armor_type, "medium", "苦工是中甲")
	eq(DataRegistry.get_unit("or_grunt").armor_type, "heavy", "兽人步兵是重甲")
	eq(DataRegistry.get_building("hu_farm").armor_type, "fortified", "农场是城甲")
	eq(DataRegistry.get_building("hu_guard_tower").armor_type, "heavy", "防御塔是重甲")


func test_imported_numbers() -> void:
	var footman := DataRegistry.get_unit("hu_footman")
	eq(footman.name_cn, "步兵", "步兵中文名")
	eq(footman.gold, 135, "步兵造价 135 金")
	eq(footman.food, 2, "步兵占 2 人口")
	eq(footman.hp, 420, "步兵 420 血")
	near(footman.damage_min, 12.0, 0.001, "步兵最小伤害")
	near(footman.damage_max, 13.0, 0.001, "步兵最大伤害")
	near(footman.attack_cooldown, 1.35, 0.001, "步兵攻击间隔 1.35 秒（小数不能被截断）")
	eq(footman.attack_type, "normal", "步兵普通攻击")
	near(footman.armor, 2.0, 0.001, "步兵 2 点护甲")
	near(footman.move_speed_px, 175.5, 0.1, "步兵移速 = War3 的 270 x 0.65")
	eq(footman.attack_range_px, 44.0, "近战射程 44 像素")
	ok(footman.can_fight, "步兵会自动索敌")

	var rifleman := DataRegistry.get_unit("hu_rifleman")
	eq(rifleman.attack_type, "pierce", "火枪手穿刺攻击")
	eq(rifleman.attack_range_px, 230.0, "远程射程 230 像素")
	eq(rifleman.requires_buildings, PackedStringArray(["hu_blacksmith"]), "火枪手需要铁匠铺")

	var peasant := DataRegistry.get_unit("hu_peasant")
	ok(not peasant.can_fight, "工人不自动索敌")
	near(peasant.move_speed_px, 123.5, 0.1, "农民移速 = 190 x 0.65")

	eq(DataRegistry.get_unit("or_blademaster").attack_type, "hero", "剑圣是英雄攻击（原始数据里为空，靠名单补上）")

	var hall := DataRegistry.get_building("hu_town_hall")
	eq(hall.provides_food, 12, "城镇大厅提供 12 人口")
	eq(hall.size, Vector2i(4, 4), "城镇大厅占地 4x4 格")
	ok(hall.is_depot, "城镇大厅是资源交付点")
	eq(hall.upgrades_to, "hu_keep", "城镇大厅升级成主城堡")
	eq(DataRegistry.get_building("hu_keep").provides_tier, 2, "主城堡把势力带到二本")
	ok(DataRegistry.get_building("hu_guard_tower").is_tower, "防御塔会攻击")


func test_damage_table() -> void:
	near(DamageTable.multiplier("normal", "medium"), 1.5, 0.0001, "普通攻击打中甲 150%")
	near(DamageTable.multiplier("pierce", "light"), 2.0, 0.0001, "穿刺打轻甲 200%")
	near(DamageTable.multiplier("pierce", "hero"), 0.5, 0.0001, "穿刺打英雄 50%（旧分析文档写错了这一格）")
	near(DamageTable.multiplier("siege", "fortified"), 1.5, 0.0001, "攻城打城甲 150%")
	near(DamageTable.multiplier("magic", "heavy"), 2.0, 0.0001, "魔法打重甲 200%")
	near(DamageTable.multiplier("hero", "fortified"), 0.5, 0.0001, "英雄攻击打城甲 50%")
	near(DamageTable.multiplier("spell", "hero"), 0.7, 0.0001, "法术打英雄 70%")
	near(DamageTable.multiplier("chaos", "hero"), 1.0, 0.0001, "混乱攻击对英雄 100%")
	near(DamageTable.multiplier("normal", "unknown_type"), 1.0, 0.0001, "未知护甲类型按 100%")


func test_armor_formula() -> void:
	near(DamageTable.armor_reduction(0.0), 0.0, 0.0001, "0 护甲不减伤")
	near(DamageTable.armor_reduction(1.0), 0.0566, 0.0005, "1 护甲减伤 5.66%")
	near(DamageTable.armor_reduction(5.0), 0.2308, 0.0005, "5 护甲减伤 23.08%")
	near(DamageTable.armor_reduction(20.0), 0.5455, 0.0005, "20 护甲减伤 54.55%")
	near(DamageTable.compute(200.0, "normal", 0.0, "heavy"), 200.0, 0.001, "0 护甲全额伤害")
	near(DamageTable.compute(100.0, "pierce", 0.0, "light"), 200.0, 0.001, "克制倍率生效")
	near(DamageTable.compute(100.0, "normal", 5.0, "heavy"), 76.92, 0.05, "护甲减免生效")
	# 负护甲是加伤：-1 点护甲时受伤 2 - 0.94^1 = 1.06 倍
	near(DamageTable.compute(100.0, "normal", -1.0, "heavy"), 106.0, 0.01, "负护甲加伤")


func test_stat_set() -> void:
	var stats := StatSet.new({"attack_damage": 12.0, "move_speed": 100.0})
	near(stats.get_value("attack_damage"), 12.0, 0.0001, "基础值")
	stats.add_modifier("upgrade_attack", "attack_damage", 1.5)
	near(stats.get_value("attack_damage"), 13.5, 0.0001, "升级后 +1.5")
	stats.add_modifier("upgrade_attack", "attack_damage", 3.0)
	near(stats.get_value("attack_damage"), 15.0, 0.0001, "同一来源再添加是覆盖而不是叠加")
	stats.add_modifier("bloodlust", "attack_damage", 0.0, 1.4)
	near(stats.get_value("attack_damage"), 21.0, 0.0001, "先加后乘：(12 + 3) x 1.4")
	stats.remove_source("upgrade_attack")
	near(stats.get_value("attack_damage"), 16.8, 0.0001, "移除来源后 (12) x 1.4")
	near(stats.get_value("move_speed"), 100.0, 0.0001, "别的属性不受影响")
	ok(not stats.has_modifier("upgrade_attack", "attack_damage"), "has_modifier 能查到来源已被移除")


func test_player_state() -> void:
	var p := PlayerState.new()
	p.gold = 100
	p.lumber = 50
	ok(p.can_afford(100, 50), "刚好买得起")
	ok(p.spend(100, 50), "花费成功")
	ok(not p.can_afford(1, 0), "花完就买不起")
	ok(not p.spend(10, 0), "买不起时花费返回 false")
	eq(p.gold, 0, "失败的花费不扣钱")
	p.refund(30, 5)
	eq(p.gold, 30, "退款加回金币")
	p.income_mult = 1.5
	p.add_resource("gold", 10.0)
	eq(p.gold, 45, "采集收入乘难度倍率")
	p.add_resource("lumber", 10.0)
	eq(p.lumber, 20, "木材也乘倍率（退款剩的 5 + 10 x 1.5）")
	eq(p.upgrade_level("attack"), 0, "初始没有升级")
	ok(not p.is_upgrade_maxed("attack"), "攻击升级未满")
	p.upgrades["attack"] = 2
	ok(p.is_upgrade_maxed("attack"), "两级后攻击升满")
	eq(p.food_cap, 0, "初始人口上限为 0（由建筑提供）")


func test_input_actions_exist() -> void:
	var actions := ["cmd_move", "cmd_attack_move", "cmd_stop", "cmd_hold", "select_click",
		"hero_center", "signal_attack", "signal_defend", "camera_up", "camera_down",
		"camera_left", "camera_right", "camera_drag", "zoom_in", "zoom_out", "pause",
		"debug_grid", "skill_1", "skill_2", "skill_3", "skill_4"]
	for action in actions:
		ok(InputMap.has_action(action), "输入动作存在: %s" % action)
		if InputMap.has_action(action):
			ok(InputMap.action_get_events(action).size() > 0, "输入动作绑定了按键: %s" % action)


func test_main_scene_loads() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")
	ok(packed != null, "main.tscn 能加载")
	if packed == null:
		return
	var inst := packed.instantiate()
	tree.root.add_child(inst)
	await frames(5)
	ok(inst.get_node_or_null("HeroCommand") != null, "场景里有英雄指令节点")
	ok(inst.get_node_or_null("Camera2D") != null, "场景里有镜头")
	# PR2 起主场景用开发地图：两个势力各 5 个农民 + 1 个英雄
	eq(World.units.size(), 11, "主场景生成了 11 个单位（双方各 5 个农民 + 英雄）")
	var hero = null
	for u in World.units:
		if u.stats.key == "hu_archmage":
			hero = u
	ok(hero != null, "有一个大法师英雄")
	if hero != null:
		ok(hero.is_selected, "英雄处于选中状态")
		ok(hero.body_sprite.texture != null, "英雄贴图已导入并能加载（没导入时会是 null）")
	ok(PathGrid.cols > 0, "主场景启动后寻路网格已建立")
	inst.free()
	World.reset()
```


##### `tests/cases/pr1/test_unit_movement.gd`（修改，整文件替换，176 行）

```gdscript
extends "res://tests/support/test_case.gd"
## PR1 验收（单位移动）：生成与登记、单单位到达、群体绕墙、不重叠、迎面错车、
## 被埋在障碍里能脱困、停止指令。

const MAP := Rect2(0, 0, 1600, 1200)

var ally: PlayerState


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	ally = World.add_player(World.TEAM_ALLY, "human")
	# 固定随机种子：卡住时的侧移方向是随机的，固定后测试结果不随运行顺序变化
	World.rng.seed = 7


## 打印离目标点 48 像素以外的单位（测试失败时用来定位）
func _print_far(units: Array, targets: Array) -> void:
	for i in units.size():
		var u = units[i]
		var d: float = u.global_position.distance_to(targets[i])
		if d < 48.0:
			continue
		print("      #%-2d pos=(%.0f,%.0f) target=(%.0f,%.0f) d=%.0f state=%d stuck=%.1f retries=%d start=(%.0f,%.0f)" % [
			i, u.global_position.x, u.global_position.y, targets[i].x, targets[i].y, d, u.state, u._stuck_time, u._retries,
			200 + (i % 8) * 30, 500 + (i / 8) * 30])


## 打印一群单位里还没待命的（测试失败时用来定位）
func _print_moving(units: Array, targets: Array) -> void:
	for i in units.size():
		var u = units[i]
		if u.is_idle():
			continue
		print("      #%-2d pos=(%.0f,%.0f) target=(%.0f,%.0f) d=%.0f state=%d stuck=%.1f path=%d jitter=%.2f vel=%.0f" % [
			i, u.global_position.x, u.global_position.y, targets[i].x, targets[i].y,
			u.global_position.distance_to(targets[i]), u.state, u._stuck_time, u.move_path.size(), u._jitter_time, u.velocity.length()])



func test_spawn_registers_unit() -> void:
	var u = World.spawn_unit("hu_footman", ally, Vector2(200, 200))
	await frames(2)
	eq(u.stats.key, "hu_footman", "单位数据正确")
	near(u.hp, 420.0, 0.001, "血量等于数据里的值")
	near(u.max_hp(), 420.0, 0.001, "最大血量")
	eq(u.player, ally, "归属友方势力")
	eq(ally.food_used, 2, "单位占用人口已登记")
	ok(World.units.has(u), "单位已登记到世界")
	ok(not u.dead, "单位活着")
	eq(u.state, u.State.IDLE, "生成后是待命状态")
	eq(u.guard_pos, u.global_position, "站岗点是出生点")


func test_move_arrives() -> void:
	var u = World.spawn_unit("hu_footman", ally, Vector2(200, 200))
	await frames(1)
	var target := Vector2(700, 260)
	u.issue_move(target)
	eq(u.state, u.State.MOVE, "下令后是移动状态")
	var start := GameClock.now
	var arrived: bool = await wait_until(func() -> bool: return u.is_idle(), 400)
	ok(arrived, "最终回到待命")
	var elapsed := GameClock.now - start
	ok(u.global_position.distance_to(target) < 10.0, "停在目标点 10 像素内，实际差 %.1f" % u.global_position.distance_to(target))
	# 距离约 504 像素，速度 175.5 像素/秒，理论 2.9 秒
	ok(elapsed > 2.0 and elapsed < 4.5, "用时在 2.0~4.5 秒之间，实际 %.2f" % elapsed)
	near(u.velocity.length(), 0.0, 0.001, "停下后速度为 0")


func test_stop_halts() -> void:
	var u = World.spawn_unit("hu_footman", ally, Vector2(200, 200))
	await frames(1)
	u.issue_move(Vector2(1200, 200))
	await seconds(1.0)
	u.stop()
	var pos: Vector2 = u.global_position
	await seconds(1.0)
	ok(u.is_idle(), "停止后是待命")
	ok(pos.distance_to(u.global_position) < 1.0, "停止后不再移动")
	eq(u.guard_pos, u.global_position, "停止位置成为新的站岗点")


func test_hold_keeps_position() -> void:
	var u = World.spawn_unit("hu_footman", ally, Vector2(200, 200))
	await frames(1)
	u.hold_position()
	await seconds(0.5)
	eq(u.state, u.State.HOLD, "驻守状态")
	ok(u.global_position.distance_to(Vector2(208, 208)) < 2.0, "驻守时原地不动（出生点被挪到格心 208,208）")


func test_group_move_around_wall() -> void:
	# x = 25 这一列从顶边到 y = 32 是墙，只能从下方缺口绕
	PathGrid.set_rect_solid(Rect2i(25, 0, 1, 33), true)
	var units: Array = []
	var targets: Array = []
	for i in 40:
		var col := i % 8
		var row := i / 8
		units.append(World.spawn_unit("hu_footman", ally, Vector2(200 + col * 30, 500 + row * 30)))
		targets.append(Vector2(1000 + col * 30, 500 + row * 30))
	await frames(2)
	var start := GameClock.now
	for i in units.size():
		units[i].issue_move(targets[i])
	# 绕路约 1800 像素，单跑 10 秒左右，40 人挤一个 4 格宽的缺口要留余量
	var all_idle: bool = await wait_until(func() -> bool:
		for u in units:
			if not u.is_idle():
				return false
		return true, 2700)
	var elapsed := GameClock.now - start
	# 判定标准：40 人从一个方向挤进 8x5 的目标区，先到的人会挡住后到的人，
	# 所以不要求人人踩到点。要求：没有 人一直卡着；绝大多数停在目标点 1.5 格内；最远的也不超过 3 格。
	# 想让群体精确到位需要做"目标点预留"，首版不做（见 PR1 规格的易错点）。
	var arrived := 0
	var buried := 0
	var farthest := 0.0
	for i in units.size():
		var d: float = units[i].global_position.distance_to(targets[i])
		farthest = maxf(farthest, d)
		if d < 48.0:
			arrived += 1
		if PathGrid.is_solid_at(units[i].global_position):
			buried += 1
	ok(all_idle, "45 秒内全部走完（没有人一直卡着），实际用时 %.1f 秒" % elapsed)
	if not all_idle:
		_print_moving(units, targets)
	ok(arrived >= 36, "至少 36 / 40 个单位停在各自目标点 48 像素（1.5 格）内，实际 %d" % arrived)
	ok(farthest < 80.0, "离目标最远的单位也不超过 80 像素（2.5 格），实际 %.0f" % farthest)
	eq(buried, 0, "没有单位卡在障碍里")
	print("      （群体绕墙用时 %.1f 秒，48 像素内到位 %d / 40，最远 %.0f 像素）" % [elapsed, arrived, farthest])
	if arrived < 36 or farthest >= 80.0:
		_print_far(units, targets)


func test_units_do_not_overlap() -> void:
	# 30 个单位挤在同一点出生，物理碰撞要把它们推开
	var units: Array = []
	for i in 30:
		units.append(World.spawn_unit("hu_footman", ally, Vector2(800, 600)))
	await seconds(4.0)
	var min_dist := INF
	for i in units.size():
		for j in range(i + 1, units.size()):
			min_dist = minf(min_dist, units[i].global_position.distance_to(units[j].global_position))
	# 半径 12，完全不重叠时圆心距 24；允许少量穿插
	ok(min_dist >= 20.0, "任意两个单位圆心距不小于 20 像素，实际最小 %.1f" % min_dist)


func test_head_on_units_pass_each_other() -> void:
	# 两个单位迎面交换位置，靠"各自靠右"错开，不能顶牛
	var a = World.spawn_unit("hu_footman", ally, Vector2(300, 600))
	var b = World.spawn_unit("hu_footman", ally, Vector2(700, 600))
	await frames(2)
	a.issue_move(Vector2(700, 600))
	b.issue_move(Vector2(300, 600))
	var done: bool = await wait_until(func() -> bool: return a.is_idle() and b.is_idle(), 480)
	ok(done, "8 秒内两个单位都走完")
	ok(a.global_position.distance_to(Vector2(700, 600)) < 12.0, "a 到达 b 的起点")
	ok(b.global_position.distance_to(Vector2(300, 600)) < 12.0, "b 到达 a 的起点")


func test_buried_unit_escapes() -> void:
	# 建筑建在单位身上：单位所在格变成障碍，它应该自己走出来
	var u = World.spawn_unit("hu_footman", ally, Vector2(400, 400))
	await frames(2)
	PathGrid.set_rect_solid(Rect2i(10, 10, 6, 6), true)
	ok(PathGrid.is_solid_at(u.global_position), "测试前提：单位被埋在障碍里")
	u.issue_move(Vector2(1200, 400))
	var free: bool = await wait_until(func() -> bool: return not PathGrid.is_solid_at(u.global_position), 120)
	ok(free, "2 秒内走出障碍格")
	var done: bool = await wait_until(func() -> bool: return u.is_idle(), 600)
	ok(done and u.global_position.distance_to(Vector2(1200, 400)) < 12.0, "脱困后继续走到目标点")
```


##### `tests/support/test_case.gd`（修改，整文件替换，63 行）

```gdscript
extends RefCounted
## 测试用例基类。测试文件用路径继承它：
##   extends "res://tests/support/test_case.gd"
## 每个以 test_ 开头的方法是一个测试，运行器会逐个调用；方法里可以 await frames(n) / seconds(s)。

var tree: SceneTree
var case_name: String = ""
var failures: Array[String] = []
var checks: int = 0


## 每个测试开始前调用，可覆盖
func setup() -> void:
	pass


## 每个测试结束后调用（无论成功失败），可覆盖
func teardown() -> void:
	pass


## 断言条件成立
func ok(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failures.append(message)
		print("    x %s" % message)


## 断言相等
func eq(actual, expected, message: String) -> void:
	ok(actual == expected, "%s（期望 %s，实际 %s）" % [message, str(expected), str(actual)])


## 断言两个浮数相近
func near(actual: float, expected: float, tolerance: float, message: String) -> void:
	ok(absf(actual - expected) <= tolerance, "%s（期望 %.4f，误差不超过 %.4f，实际 %.4f）" % [message, expected, tolerance, actual])


## 直接记一条失败
func fail(message: String) -> void:
	ok(false, message)


## 等待 n 个物理帧（60 帧 = 1 秒游戏时间）
func frames(n: int) -> void:
	for i in n:
		await tree.physics_frame


## 等待 n 秒游戏时间
func seconds(s: float) -> void:
	await frames(int(ceil(s * 60.0)))


## 等到 condition() 返回 true，或超过 max_frames 帧。返回是否等到了。
## condition 里引用的节点可能已被释放，调用方要自己判断 is_instance_valid
func wait_until(condition: Callable, max_frames: int) -> bool:
	for i in max_frames:
		if condition.call():
			return true
		await frames(1)
	return condition.call()
```


## 6. 数据

`data/constants.json` 新增和改动的部分：

| 路径 | 值 | 含义 |
|---|---|---|
| `economy.start_gold` / `start_lumber` | 500 / 150 | 开局资源 |
| `economy.gold_per_trip` / `lumber_per_trip` | 10 / 10 | 每趟携带 |
| `economy.mine_time` / `chop_time` | 1.0 / 4.0 | 采一次的秒数 |
| `economy.tree_lumber` / `mine_gold` | 100 / 12000 | 每棵树、每座矿的总量 |
| `upgrades.attack.levels` | 100/50、150/175，各 60 秒 | 每级的金/木、耗时、需要的科技等级、累计伤害加成 |
| `upgrades.armor.levels` | 100/50、125/75，各 60 秒 | 同上，累计护甲加成 |
| `ai.*` | 见下 | 势力 AI 的参数 |

`ai` 的参数：

| 键 | 值 | 含义 |
|---|---|---|
| `think_interval` | 2.0 | 几秒思考一次 |
| `target_workers` | 12 | 农民养到几个 |
| `gold_workers` | 5 | 其中几个采金 |
| `start_workers` | 5 | 开局几个农民 |
| `tier2_minute` | 3.0 | 第几分钟开始考虑升二本 |
| `food_margin` | 6 | 剩余人口少于几就造房子 |
| `army_cap_t1` / `army_cap_t2` | 12 / 24 | 没有进攻任务时最多养几个兵（PR4 的军队大脑会放开） |

## 7. 操作步骤

1. 按第 3 节新建或替换文件。
2. `tools\verify.bat`。
3. 跑模拟：`"E:\godot\tools\godot461\Godot_v4.6.1-stable_win64_console.exe" --headless --fixed-fps 60 --path . res://scenes/dev/sim_ai_vs_ai.tscn -- --minutes=12`
4. 带窗口看模拟：去掉 `--headless --fixed-fps 60`，再跑一次。

## 8. 验证

### 8.1 自动验证

`tools\verify.bat`：

```
== 脚本检查：35 个文件，0 个失败 ==
...
test_building.gd
test_faction_ai.gd
test_resource_and_worker.gd
== 测试结束：运行 48 个，检查 988 次，失败 0 次，耗时 x.x 秒 ==
[verify] ALL PASSED
```

测试覆盖了什么：

| 文件 | 测什么 |
|---|---|
| `test_resource_and_worker.gd` | 金矿占格与采集点、树砍倒后格子放开、采金循环（每趟 10 金、趟数合理）、伐木循环、资源枯竭后换目标、工人建造、建完后回去接着采、两个工人比一个快 |
| `test_building.gd` | 建成登记与人口、接近点和出兵点在墙外、建造进度、生产队列的六项检查、按时出兵、取消退款、主基地训出的农民是工人、研究升级、升二本、**多栋建筑同时排队不超人口** |
| `test_faction_ai.gd` | 开发地图摆得对、AI 跑三分钟把经济带起来、人口建筑不会重复下单、选址避开障碍 |

12 分钟模拟的预期：结尾是 `SIM RESULT: PASS`，前面有 20 行 `通过:`。

正常的运营节奏（实测）：

| 时间 | 发生什么 |
|---|---|
| 0:01 | 双方造兵营 |
| 1:00 | 8 个农民。双方开始造铁匠铺 / 战争磨坊，友方造祭坛 |
| 2:00 左右 | 12 个农民。开始研究攻击升级 |
| 3:00 | 人口约 20，各 3 到 4 个兵。开始升二本 |
| 5:20–6:10 | 双方升到二本，接着造法师建筑和塔 |
| 6:00 | 各 9 到 11 个兵 |
| 12:00 | 各 24 个兵（到了兵力上限，PR4 之前不会再多），农民 12 个全部在干活 |

友方第 12 分钟的状态行（数值应该完全一致或只差个位）：

```
[SIM 12:00] human 金850 木2490 人口61/68 农12 兵24 T2
[SIM 12:00] orc 金990 木2215 人口70/81 农12 兵24 T2
```

升二本的时间：友方约 6.0 分钟，敌方约 5.3 分钟。全程实际用时 27 到 36 秒。

第 12 分钟双方都攒着八九百金，是因为兵已经造到上限 24 个，而 PR4 之前 AI 还不会进攻、也没有别的可买。

### 8.2 需要人眼确认

带窗口看模拟（真实速度），至少看前 3 分钟：

- [ ] 左下角是人族基地：大建筑是主基地，下面有个棕色带黄点的是金矿，绿色的是树。
- [ ] 5 个农民一开始站在主基地边上，很快分头走向金矿和树。
- [ ] 采金的农民走到金矿边停一下，然后走回主基地，头顶有个黄点；到主基地墙边黄点消失。
- [ ] 伐木的农民走到树边砍一会儿，再背着一个棕点回来。树被砍光后会消失。
- [ ] 第 1 秒左右，一个农民离开采集队伍，走到空地上；地上出现一个半透明的兵营和黄色的"建造 xx%"进度条。农民站在旁边不动，进度条慢慢涨满，建筑变成不透明。
- [ ] 农民来来回回，不挤成一团，没有谁长时间原地踏步。
- [ ] 右上角的兽族基地同样在运转。

再带窗口运行主场景 `--path .`：

- [ ] 英雄在友方基地右上方，可以被指挥。
- [ ] 左上角有三行文字：操作说明、human 的状态、orc 的状态，数字在变。

## 9. 验收清单

- [ ] `tools\verify.bat` 输出 `ALL PASSED`，35 / 48 / 988 三个数字对上
- [ ] 模拟输出 `SIM RESULT: PASS`，20 条断言全是"通过"
- [ ] 两份输出里都没有 `SCRIPT ERROR` 或 `ERROR:` 开头的行
- [ ] 双方都在 12 分钟内升到二本
- [ ] 8.2 的九条都确认过
- [ ] `tools\verify.bat pr2` 能只跑 PR2 的测试

## 10. 易错点

1. **训练出来的"农民"不是工人。** 生成单位时没有按兵种换成工人脚本，AI 一调工人的接口就报 `Nonexistent function 'is_constructing'`。`World.spawn_unit()` 现在会按数据的 `kind` 字段自动换脚本。**生成单位只走这一个入口。**
2. **人口建筑被重复下单。** 上一个农场还没建完，AI 认为人口还是不够，又下一个单。模拟里连下了 5 个农场。规则表里加了"当前没有一栋正在建"。
3. **控制台一直在刷报错时，模拟会慢到接近真实速度。** 看起来像卡住，其实是输出拖慢了进程。先修报错。
4. **人口检查只算本建筑的队列。** 见 4.2。
5. **建筑贴着建，施工工人被人群堵住。** 见 4.4，留白改成了 2 格。
6. **主矿按 War3 的 2500 金，第 10 分钟就采空。** 之后 12 个农民全部闲置。首版不开分矿，所以把矿调成 12000。
7. **测试里用匿名函数监听了全局单例的信号。** 测试结束后它不会断开，后面的测试再触发时报 `Lambda capture at index 0 was freed`。用基类的 `listen()`。
8. **等待条件里放了会被释放的节点。** 树被砍倒后节点就没了。改用标志数组，见总纲 9.4。
9. **子类声明了和父类同名的常量或变量**（`The member "MAX_RETRIES" already exists in parent class`）。工人里的重试次数改叫 `_approach_retries`。
10. **用 `pass` 当循环变量名**（`Expected loop variable name after "for"`）。`pass` 是关键字。
11. **两个同名函数靠参数类型区分**（`_rotate(Vector2i)` 和 `_rotate(Rect2i)`）。GDScript 不支持重载，改叫 `_rotate_cell` 和 `_rotate_rect`。
12. **`var x := 某个无类型节点.global_position`。** 写明 `Vector2`。
13. **测试里的靶子选错了。** 测"工人循环采集"时不要同时放敌人：PR3 之后单位会自动攻击，靶子要用不会反击的敌方农民。
