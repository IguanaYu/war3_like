# PR4 军队大脑与信号

> 状态：规格就绪，待执行。规模：中。前置：PR3 已完成并回写 `PROGRESS.md`。
> **先看 4.0**：这个 PR 开头要先修一个 PR0 留下来的显示问题（地面盖住了所有单位），一分钟的事，但必须做。

## 1. 目标与边界

让 AI 的部队**会打仗**，并且玩家能指挥 AI 队友。做完后：

- 每个势力多了一个"军队大脑"：部队造出来之后，它决定什么时候集结、防守、进攻、撤退。兵够了自动去打敌方主基地，基地被打了会回防，损失太大知道撤。
- 玩家可以给 AI 队友发信号：`Alt + 左键`"进攻此处"，`Alt + 右键`"防守此处"。队友兵力够就执行，不够会告诉你。
- 玩家英雄走到部队旁边，算"协助进攻"：队友更愿意出击，也更不容易撤退。
- 测试期间只要引擎报错，就算测试失败（之前引擎报错不会让测试变红，带病的代码也能全绿）。
- `tools\verify.bat`：43 个脚本，89 项测试，1203 次检查全过；12 分钟模拟仍然 `PASS`。

**这个 PR 里英雄还是 PR3 那个普通单位**，只是多了"站在部队旁边算助阵"这一条。经验、技能、复活是 PR5。野怪营地是 PR6。

## 2. 前置与必读

- `docs/plans/00_实施总纲.md` 第 8 节（信号）、第 9 节（编码规范，尤其是 9.4 测试）。
- `scripts/ai/faction_ai.gd` 的开头注释：搞清楚经济归它、打仗归军队大脑。
- `scripts/units/unit.gd` 里的 `issue_move`、`issue_attack_move`、`is_idle`、`is_attacking`、`is_moving`：大脑只通过这几个接口指挥部队。

## 3. 文件清单

新建：

- `scripts/ai/army_brain.gd`
- `scripts/systems/signal_marker.gd`
- `tools/screenshot.gd`
- `tests/cases/pr4/test_army_brain.gd`
- `tests/support/error_logger.gd`

修改（整文件替换）：

- `data/constants.json`
- `scripts/systems/ground.gd`
- `scripts/systems/hero_command.gd`
- `scripts/systems/level_builder.gd`
- `scripts/systems/main.gd`
- `scripts/systems/sim_ai_vs_ai.gd`
- `scripts/units/unit.gd`
- `tests/cases/pr3/test_combat.gd`
- `tests/run_tests.gd`
- `tests/support/test_runner.gd`

## 4. 设计

### 4.0 先修一个问题：地面盖住了所有单位

PR0 的主场景里有个 `Ground` 节点画绿色地面。它和 `World`（autoload，单位建筑都挂在它下面）的 `z_index` 都是 0，而 autoload 比主场景先加入场景树，于是**后画的地面把先画的单位、建筑、英雄全盖住了**：无头测试全绿，带窗口一看只有绿色和障碍格。

修法在 `scripts/systems/ground.gd`：加一个 `_init()`，把 `z_index` 设成 -10。地面永远垫在最下面。以后任何新场景里用 `Ground` 都自动生效。

这类问题无头测试查不出来，所以这个 PR 同时加了 `tools/screenshot.gd`：打开一个场景、等几秒、存一张截图就退出（会弹窗口，不要加 `--headless`）。在工程根目录：

```
"GODOT" --path . --script res://tools/screenshot.gd -- --out=C:/temp/hero.png --seconds=3
"GODOT" --path . --script res://tools/screenshot.gd -- --out=C:/temp/map.png --seconds=30 --at=1280,960 --zoom=0.5
```

| 参数 | 含义 | 默认 |
|---|---|---|
| `--out` | 图片存到哪（绝对路径） | `user://screenshot.png`，路径会打印出来 |
| `--scene` | 打开哪个场景 | `res://scenes/main.tscn` |
| `--seconds` | 等几秒再截 | 2 |
| `--at` | 先把镜头移到哪个世界坐标（`x,y`） | 用场景自己的镜头 |
| `--zoom` | 镜头缩放 | 1 |

成功时打印 `SCREENSHOT: 已保存 …`，退出码 0。改了任何显示相关的东西，都用它存张图看看。

### 4.1 军队大脑

`scripts/ai/army_brain.gd`。每个势力一个实例，`LevelBuilder.place_base()` 在摆基地时创建，挂在 `World.level_root` 下，重开关卡时跟着释放。它每 1 秒（`think_interval`）调用一次 `think()`。

它只管 `kind == "unit"` 的战斗单位：**不指挥英雄，不指挥工人，召唤物也不算兵力**。

| 状态 | 怎么进入 | 每次思考做什么 | 怎么离开 |
|---|---|---|---|
| 集结 `GATHER` | 一开始；撤退回来了；威胁解除 | 闲着、又离集结点 150 像素以外的兵，走回自己的站位 | 兵数到了门槛 → 进攻；基地 700 像素内出现敌人 → 防守 |
| 进攻 `ATTACK` | 兵够了；收到进攻信号 | 闲着的兵攻击移动到目标点 | 兵数掉到出发时的 35% 以下 → 撤退；部队在外面时基地被袭 → 回防 |
| 防守 `DEFEND` | 基地附近有敌人；收到防守信号；回防 | 离防守点 260 像素以外的、或者闲着的兵，攻击移动到防守点 | 威胁消失后再守 6 秒（防守信号是 20 秒）→ 集结 |
| 撤退 `RETREAT` | 损失过大 | 普通移动回集结点（路上不还手） | 全部回到集结点 220 像素内，或者超过 30 秒 → 集结 |

- **站位**：第 i 个兵站第 `i / 8` 圈、第 `i % 8` 个方位，半径 `48 + 36 × 圈数`。所以集结点周围是几圈错开的兵，不是挤成一团。
- **进攻门槛**：一本 6 个，二本 10 个。英雄离部队中心 360 像素以内算助阵，门槛减 2。
- **撤退线**：进攻开始时记下兵力，只剩 35% 就撤；英雄助阵时是 22%。
- **回防和撤退之后 12 秒内不会自行进攻**（`regroup_seconds`），先集结。
- **进攻目标**：敌方主基地；主基地没了打最近的敌方建筑；敌方没有建筑了就没有目标。
- "闲着的兵"= `is_idle()` 为真且手里没有攻击目标。正在打的、还在走的不打断。

所有参数都在 `data/constants.json` 的 `ai.army` 里（见 4.5）。

### 4.2 玩家的信号

`hero_command.gd` 里：`Alt + 左键` 发 `EventBus.ally_signal("attack", 鼠标的世界坐标)`，`Alt + 右键` 发 `("defend", 坐标)`。发信号不依赖英雄，英雄倒下了也能发。

只有**友方**的军队大脑响应（敌方的收到也不理）。两次信号之间至少隔 4 秒。

| 信号 | 部队 ≥ 4 个 | 部队 < 4 个 |
|---|---|---|
| 进攻此处 | 全军攻击移动到那个点。到了、附近清干净了（所有兵都在 320 像素内待了 6 秒），自动转向敌方主基地扩大战果 | 回一句"兵力不足（N 个），先集结"，继续集结；正在撤退的话先停下 |
| 防守此处 | 全军到那个点防守 20 秒 | 同左（防守不看兵力） |

每次响应都发 `EventBus.alert`（一句话 + 位置），主场景把它显示 5 秒。地上同时出现一个信号标记（`scripts/systems/signal_marker.gd`）：进攻是绿色、防守是红色的扩散圈，1.4 秒后消失。

### 4.3 引擎报错算测试失败

Godot 的引擎报错（`SCRIPT ERROR`、`ERROR:`）**不会改变退出码**。PR0–PR3 的做法是让执行者自己搜输出，容易漏。这个 PR 加了 `tests/support/error_logger.gd`：

- 它继承 Godot 的 `Logger`，`run_tests.gd` 启动时 `OS.add_logger()`，之后引擎的每条报错都会进它的 `errors` 数组。
- `test_runner.gd` 在每个测试前后各数一次，多出来了就把这条测试记为失败，失败信息里带第一个报错的文件、行号和内容。

所以从 PR4 起，**`tools\verify.bat` 的退出码是可信的**：全绿就代表测试期间没有引擎报错。代价是以前被忽略的报错现在会让测试变红，这正是我们想要的。

### 4.4 模拟的断言

`sim_ai_vs_ai.gd` 重写了断言，分两类：

- **战斗类**（总是检查）：双方都发动过进攻；人口任何时候不超上限；死亡单位不少于 6 个；20 秒内最多死亡不少于 6 个（算一场大交战）；没有战斗单位连续 90 秒处于"一直在赶路、从没停下来打过人"的状态。
- **运营类**（这一方的主基地还在时才检查）：升二本、建成二本建筑、训练出过二本兵、农民峰值 ≥ 12、没有闲着的农民、累计采金采木、没有孤儿工地。打仗会死人，所以"出过二本兵""养过 12 个农民"按累计算。

主基地被拆算这一方战败，运营类跳过并打印战况。

### 4.5 `data/constants.json` 的改动

`ai` 里新增 `army` 一节，就是 4.1、4.2 里那些参数：`think_interval` 1、`attack_size` 6、`attack_size_t2` 10、`min_signal_force` 4、`hero_assist_bonus` 2、`defend_radius` 700、`retreat_ratio` 0.35、`retreat_ratio_with_hero` 0.22、`regroup_seconds` 12、`signal_hold_seconds` 20、`signal_cooldown` 4。

### 4.6 `unit.gd` 的一处修改

`_target_valid(target)` 的参数**去掉了 `: Node` 类型标注**。原因：农场被拆掉后节点在帧末被释放，攻击者手里还攥着它的引用，下一帧把这个已释放的对象传进来时，带类型的参数会让引擎直接报错（`Invalid type in function '_target_valid' … (previously freed)`），连函数体都进不去。于是 `attack_target` 永远清不掉，报错每帧重来。不标类型就没有这个问题，函数体里的 `is_instance_valid` 会拦住它。

这个问题在 PR3 的状态下的真实表现（2026-11-29 用探针实测，不是"一条报错"）：一群单位自己拆掉一栋建筑之后，**场景树里排在打出最后一击的那个单位之前的所有攻击者（加上它自己）都会卡在攻击状态**，每秒各刷 60 条报错，不再还手、不再索敌、也不动，直到收到新命令。PR3 里只有英雄会拆建筑，所以表现是"英雄拆完一栋建筑就呆住，控制台刷屏"。PR4 起军队大脑只给"待命"的单位下令，卡住的单位永远等不到新命令，所以不修的话 AI 部队每拆一栋建筑就瘫掉一批——这也是为什么必须在 PR4 修。

PR3 的测试没发现它：`test_units_attack_building` 等到建筑倒下就结束了，下一行的 `World.reset()` 在卡住的单位再跑一帧之前就把它们释放了。这个 PR 给它补的检查（"再跑几帧"）加上日志记录器，就是为了让这类问题再也藏不住。

## 5. 代码

#### 新建的文件

共 5 个，全部原样录入：

- `scripts/ai/army_brain.gd`
- `scripts/systems/signal_marker.gd`
- `tools/screenshot.gd`
- `tests/cases/pr4/test_army_brain.gd`
- `tests/support/error_logger.gd`


##### `scripts/ai/army_brain.gd`（新建，387 行）

```gdscript
extends Node
## 势力 AI 的军队大脑：已经造出来的部队什么时候集结、防守、进攻、撤退。
## 经济（补农民、造建筑、出兵）在 faction_ai.gd；这里只管战斗单位。
## 友方和敌方各一个实例，每 think_interval 秒思考一次。
##
## 四个状态：
##   集结 GATHER   部队在集结点附近待命。兵够了下令进攻；基地附近出现敌人转防守
##   进攻 ATTACK   全军攻击移动到目标（敌方主基地，或玩家指定的点）。打到只剩出发时的一部分就撤退
##   防守 DEFEND   全军攻击移动到威胁点。威胁消失、又守够了一段时间，回集结
##   撤退 RETREAT  全军普通移动回集结点（路上不还手）。人到齐了回集结
##
## 玩家的信号（只有友方响应）：Alt + 左键"进攻此处"，Alt + 右键"防守此处"。
## 英雄跟着部队时算"玩家协助进攻"：进攻门槛降低，也更不容易撤退。

const BuildingScript := preload("res://scripts/buildings/building.gd")

signal report(message: String)
signal state_changed(new_state: int, old_state: int)

enum State { GATHER, DEFEND, ATTACK, RETREAT }

const STATE_NAMES := {
	State.GATHER: "集结",
	State.DEFEND: "防守",
	State.ATTACK: "进攻",
	State.RETREAT: "撤退",
}

var player: PlayerState
var hall: BuildingScript                 # 我方主基地，防守的中心
var rally_point := Vector2.ZERO          # 集结点
var think_interval: float = 1.0
var attack_size: int = 6                 # 集结到几个兵就自行进攻
var attack_size_t2: int = 10             # 二本之后
var min_signal_force: int = 4             # 玩家发进攻信号时，至少几个兵才执行
var hero_assist_bonus: int = 2            # 英雄跟着部队时，进攻门槛降低多少
var defend_radius: float = 700.0          # 敌人离基地多近算"基地被攻击"
var retreat_ratio: float = 0.35           # 进攻部队打到只剩出发时的这个比例就撤退
var retreat_ratio_with_hero: float = 0.22
var regroup_seconds: float = 12.0         # 撤退或回防之后，至少集结多久才会再自行进攻
var signal_hold_seconds: float = 20.0     # 防守信号：在信号点守多久
var signal_cooldown: float = 4.0          # 两次响应信号之间至少隔几秒

var state: int = State.GATHER
var attack_count: int = 0                 # 发动过几次进攻（模拟断言用）
var defend_point := Vector2.ZERO          # 当前防守的点（给界面画旗用）

var _timer: float = 0.5
var _attack_origin: int = 0               # 出发时的兵力
var _attack_point := Vector2.ZERO
var _attack_point_is_signal: bool = false
var _signal_reached_at: float = -1.0
var _defend_until: float = -1.0
var _no_attack_before: float = -1.0
var _retreat_started_at: float = -1.0
var _last_signal_at: float = -100.0


## 加入场景树之前调用
func configure(owner_player: PlayerState, home: BuildingScript, rally: Vector2) -> void:
	player = owner_player
	hall = home
	rally_point = rally


func _ready() -> void:
	var c: Dictionary = DataRegistry.constants.get("ai", {}).get("army", {})
	think_interval = float(c.get("think_interval", 1.0))
	attack_size = int(c.get("attack_size", 6))
	attack_size_t2 = int(c.get("attack_size_t2", 10))
	min_signal_force = int(c.get("min_signal_force", 4))
	hero_assist_bonus = int(c.get("hero_assist_bonus", 2))
	defend_radius = float(c.get("defend_radius", 700.0))
	retreat_ratio = float(c.get("retreat_ratio", 0.35))
	retreat_ratio_with_hero = float(c.get("retreat_ratio_with_hero", 0.22))
	regroup_seconds = float(c.get("regroup_seconds", 12.0))
	signal_hold_seconds = float(c.get("signal_hold_seconds", 20.0))
	signal_cooldown = float(c.get("signal_cooldown", 4.0))
	if player.tier >= 2:
		attack_size = attack_size_t2
	EventBus.ally_signal.connect(_on_ally_signal)
	EventBus.tier_changed.connect(_on_tier_changed)


func _physics_process(delta: float) -> void:
	_timer -= delta
	if _timer <= 0.0:
		_timer = think_interval
		think()


func state_name() -> String:
	return STATE_NAMES.get(state, "?")


# ---------------------------------------------------------------------------
# 思考
# ---------------------------------------------------------------------------

func think() -> void:
	var army := _army()
	if army.is_empty():
		_set_state(State.GATHER, "没有部队")
		return
	var threat = _threat_point()
	match state:
		State.GATHER:
			_think_gather(army, threat)
		State.DEFEND:
			_think_defend(army, threat)
		State.ATTACK:
			_think_attack(army, threat)
		State.RETREAT:
			_think_retreat(army, threat)


func _think_gather(army: Array, threat) -> void:
	if threat != null:
		_enter_defend(threat, 6.0, "基地附近发现敌人")
		return
	if GameClock.now >= _no_attack_before and army.size() >= _attack_threshold(army):
		var target = _enemy_base_point()
		if target != null:
			_enter_attack(target, false)
			return
	_keep_gathering(army)


func _think_defend(army: Array, threat) -> void:
	if threat != null:
		# 威胁还在：跟着它走，并把"再守一会儿"的时间往后推
		defend_point = threat
		_defend_until = maxf(_defend_until, GameClock.now + 6.0)
	elif GameClock.now >= _defend_until:
		_enter_gather("威胁解除")
		return
	for u in army:
		var d: float = u.global_position.distance_to(defend_point)
		# 已经在威胁点附近的不打扰（它们会自己打）；还在路上的、或者站着不动的，攻过去
		if d > 260.0 or (u.is_idle() and not u.is_attacking()):
			u.issue_attack_move(defend_point)


func _think_attack(army: Array, threat) -> void:
	if threat != null and _far_from_home(army):
		# 老家被打了而部队正在外面：回防。回防之后先集结一阵再说
		_enter_defend(threat, 6.0, "回防")
		return
	var ratio := retreat_ratio_with_hero if _hero_assisting(army) else retreat_ratio
	if army.size() <= maxi(1, int(float(_attack_origin) * ratio)):
		_enter_retreat("损失过大")
		return
	# 打的是玩家指定的点，到了、附近也清干净了：过几秒转向敌方基地，扩大战果
	if _attack_point_is_signal:
		var cleared := true
		for u in army:
			if u.global_position.distance_to(_attack_point) > 320.0:
				cleared = false
				break
		if not cleared:
			_signal_reached_at = -1.0
		elif _signal_reached_at < 0.0:
			_signal_reached_at = GameClock.now
		elif GameClock.now - _signal_reached_at >= 6.0:
			var base = _enemy_base_point()
			if base != null:
				_attack_point = base
				_attack_point_is_signal = false
				_report("信号点已清空，转向敌方基地")
	for u in army:
		# 站着没事干的继续往前压；正在打的、还在走的不打扰
		if u.is_idle() and not u.is_attacking():
			u.issue_attack_move(_attack_point)


func _think_retreat(army: Array, threat) -> void:
	if threat != null and _far_from_home(army):
		# 撤退路上老家被打：接着撤，回去就是回防
		defend_point = threat
	var home := 0
	for u in army:
		if u.global_position.distance_to(rally_point) < 220.0:
			home += 1
		elif not u.is_attacking() and not u.is_moving():
			u.issue_move(rally_point)
	if home >= army.size() or GameClock.now - _retreat_started_at > 30.0:
		_enter_gather("撤回来了")


# ---------------------------------------------------------------------------
# 状态切换
# ---------------------------------------------------------------------------

func _set_state(new_state: int, reason: String) -> void:
	if new_state == state:
		return
	var old := state
	state = new_state
	state_changed.emit(new_state, old)
	_report("%s -> %s（%s）" % [STATE_NAMES.get(old, "?"), STATE_NAMES.get(new_state, "?"), reason])


func _enter_gather(reason: String) -> void:
	defend_point = Vector2.ZERO
	_signal_reached_at = -1.0
	_attack_point_is_signal = false
	_set_state(State.GATHER, reason)


func _enter_attack(point: Vector2, is_signal: bool) -> void:
	_attack_origin = _army().size()
	_attack_point = point
	_attack_point_is_signal = is_signal
	_signal_reached_at = -1.0
	attack_count += 1
	_set_state(State.ATTACK, "响应进攻信号" if is_signal else "%d 个兵" % _attack_origin)
	for u in _army():
		u.issue_attack_move(point)


func _enter_defend(point: Vector2, hold_seconds: float, reason: String) -> void:
	defend_point = point
	_defend_until = GameClock.now + hold_seconds
	_signal_reached_at = -1.0
	_attack_point_is_signal = false
	_no_attack_before = GameClock.now + regroup_seconds
	_set_state(State.DEFEND, reason)
	for u in _army():
		if u.global_position.distance_to(point) > 260.0:
			u.issue_attack_move(point)


func _enter_retreat(reason: String) -> void:
	_retreat_started_at = GameClock.now
	_no_attack_before = GameClock.now + regroup_seconds
	_signal_reached_at = -1.0
	_attack_point_is_signal = false
	_set_state(State.RETREAT, reason)
	for u in _army():
		# 普通移动：路上不理敌人
		u.issue_move(rally_point)


# ---------------------------------------------------------------------------
# 玩家的信号
# ---------------------------------------------------------------------------

func _on_ally_signal(kind: String, pos: Vector2) -> void:
	if player == null or player.team != World.TEAM_ALLY:
		return
	if GameClock.now - _last_signal_at < signal_cooldown:
		return
	_last_signal_at = GameClock.now
	var army := _army()
	if kind == "attack":
		if army.size() >= min_signal_force:
			_enter_attack(pos, true)
			EventBus.alert.emit("友军：收到，%d 个兵赶往进攻点" % army.size(), pos)
		else:
			if state == State.RETREAT:
				_enter_gather("响应集结")
			_keep_gathering(army)
			EventBus.alert.emit("友军：兵力不足（%d 个），先集结" % army.size(), pos)
	elif kind == "defend":
		_enter_defend(pos, signal_hold_seconds, "响应防守信号")
		EventBus.alert.emit("友军：马上回防", pos)


# ---------------------------------------------------------------------------
# 查询与指令
# ---------------------------------------------------------------------------

## 该势力全部战斗单位（不含工人、不含英雄）
func _army() -> Array:
	var result: Array = []
	if player == null:
		return result
	for u in World.alive_units_of(player):
		if u.stats.kind == "unit":
			result.append(u)
	return result


## 进攻门槛：英雄跟着部队时降低
func _attack_threshold(army: Array) -> int:
	return attack_size - hero_assist_bonus if _hero_assisting(army) else attack_size


## 玩家英雄是否在部队附近（算作协助进攻）
func _hero_assisting(army: Array) -> bool:
	var hero = _ally_hero()
	if hero == null or army.is_empty():
		return false
	return hero.global_position.distance_to(_centroid(army)) <= 360.0


func _ally_hero() -> Node:
	for u in World.units:
		if is_instance_valid(u) and not u.dead and u.stats.kind == "hero" and u.player != null \
				and u.player.team == player.team:
			return u
	return null


func _centroid(army: Array) -> Vector2:
	var sum := Vector2.ZERO
	for u in army:
		sum += u.global_position
	return sum / float(army.size())


func _base_center() -> Vector2:
	if hall != null and is_instance_valid(hall) and not hall.dead:
		return hall.center()
	for b in World.buildings_of(player):
		return b.center()
	return rally_point


## 基地附近（defend_radius 内）有没有敌方单位。有就返回它的位置，没有返回 null
func _threat_point():
	var center := _base_center()
	var enemy = World.nearest_hostile_unit(center, defend_radius, player)
	return enemy.global_position if enemy != null else null


## 部队是否离基地很远（回防判断用）
func _far_from_home(army: Array) -> bool:
	return _centroid(army).distance_to(_base_center()) > defend_radius * 0.8


## 敌方主基地的位置；主基地没了就打最近的一栋敌方建筑；敌方没有建筑了返回 null
func _enemy_base_point():
	var main: BuildingScript = null
	var nearest: BuildingScript = null
	var nearest_dist := INF
	var from := _base_center()
	for b in World.buildings:
		if not is_instance_valid(b) or b.dead or b.player == null or not World.is_hostile(player, b.player):
			continue
		if b.stats.is_main_hall and b.is_constructed:
			main = b
			break
		var d: float = b.center().distance_to(from)
		if d < nearest_dist:
			nearest_dist = d
			nearest = b
	if main != null:
		return main.center()
	return nearest.center() if nearest != null else null


## 集结：离集结点太远、又闲着的兵回集结点附近各自的位置
func _keep_gathering(army: Array) -> void:
	for i in army.size():
		var u = army[i]
		if u.is_idle() and not u.is_attacking() and u.global_position.distance_to(rally_point) > 150.0:
			u.issue_move(_slot_point(i))


## 集结点周围的一圈站位：第 i 个兵站第 i / 8 圈、第 i % 8 个方位
func _slot_point(i: int) -> Vector2:
	var ring := i / 8
	var angle := TAU * float(i % 8) / 8.0 + float(ring) * 0.39
	return rally_point + Vector2.from_angle(angle) * (48.0 + 36.0 * float(ring))


func _on_tier_changed(player_id: int, tier: int) -> void:
	if player_id == player.id and tier >= 2:
		attack_size = attack_size_t2


func _report(message: String) -> void:
	report.emit("%s 军队 %s" % [player.faction, message])


## 调试和模拟日志用
func status_line() -> String:
	var extra := ""
	match state:
		State.ATTACK:
			extra = " -> (%.0f, %.0f)" % [_attack_point.x, _attack_point.y]
		State.DEFEND:
			extra = " @ (%.0f, %.0f)" % [defend_point.x, defend_point.y]
		_:
			extra = ""
	return "军队 %s%d 人%s" % [state_name(), _army().size(), extra]
```


##### `scripts/systems/signal_marker.gd`（新建，32 行）

```gdscript
extends Node2D
## 信号标记：玩家给 AI 队友发"进攻此处 / 防守此处"时，在地上画一个扩散后消失的圈。
## 用 SignalMarkerScript.new() 创建，setup() 之后用 World.add_effect() 加进世界。

const LIFETIME := 1.4

var _color := Color.GREEN
var _age: float = 0.0


## kind = "attack"（绿）/ "defend"（红）
func setup(world_pos: Vector2, kind: String) -> void:
	global_position = world_pos
	_color = Color(0.3, 1.0, 0.45) if kind == "attack" else Color(1.0, 0.35, 0.25)


func _process(delta: float) -> void:
	_age += delta
	if _age >= LIFETIME:
		queue_free()
		return
	queue_redraw()


func _draw() -> void:
	var t := _age / LIFETIME
	var alpha: float = 1.0 - t
	# 外圈扩散，内圈固定
	draw_arc(Vector2.ZERO, 30.0 + 70.0 * t, 0.0, TAU, 40, Color(_color.r, _color.g, _color.b, alpha * 0.9), 3.0)
	draw_arc(Vector2.ZERO, 22.0, 0.0, TAU, 32, Color(_color.r, _color.g, _color.b, alpha), 2.0)
	draw_line(Vector2(-30, 0), Vector2(30, 0), Color(_color.r, _color.g, _color.b, alpha), 2.0)
	draw_line(Vector2(0, -30), Vector2(0, 30), Color(_color.r, _color.g, _color.b, alpha), 2.0)
```


##### `tools/screenshot.gd`（新建，48 行）

```gdscript
extends SceneTree
## 开发工具：打开一个场景，等几秒，存一张截图，然后退出。
## 无头测试看不到画面。改了显示（贴图、颜色、图层、界面布局）之后用它存图，再打开图片看。
## 会弹一个窗口，不要加 --headless（无头模式没有画面，截出来是黑的）。在工程根目录运行：
##   "GODOT" --path . --script res://tools/screenshot.gd -- --out=C:/temp/main.png --scene=res://scenes/main.tscn --seconds=2 --at=1280,960 --zoom=0.6
## --out     存到哪（绝对路径）。不写就存到 user://screenshot.png，路径会打印出来
## --scene   打开哪个场景，默认主场景
## --seconds 等多少秒再截，默认 2
## --at      先把镜头移到哪个世界坐标（x,y）。不写就用场景自己的镜头
## --zoom    镜头缩放，默认 1
## 退出码：0 = 存好了，1 = 失败。图的大小是窗口大小（1280 x 720）。

func _initialize() -> void:
	_run()


func _run() -> void:
	var args := {}
	for arg in OS.get_cmdline_user_args():
		var i := arg.find("=")
		if arg.begins_with("--") and i > 0:
			args[arg.substr(2, i - 2)] = arg.substr(i + 1)
	var out: String = args.get("out", "")
	if out == "":
		out = OS.get_user_data_dir().path_join("screenshot.png")
	var scene_path: String = args.get("scene", "res://scenes/main.tscn")
	var seconds := float(args.get("seconds", "2"))
	var packed: PackedScene = load(scene_path)
	if packed == null:
		print("SCREENSHOT: 打不开场景 %s" % scene_path)
		quit(1)
		return
	root.add_child(packed.instantiate())
	await process_frame
	if args.has("at"):
		var parts: PackedStringArray = String(args["at"]).split(",")
		var camera: Camera2D = root.get_viewport().get_camera_2d()
		if camera != null:
			camera.position = Vector2(float(parts[0]), float(parts[1]))
			camera.zoom = Vector2.ONE * float(args.get("zoom", "1"))
		else:
			print("SCREENSHOT: 场景里没有镜头，--at 不起作用")
	for i in int(seconds * 60.0):
		await physics_frame
	var image: Image = root.get_viewport().get_texture().get_image()
	var err := image.save_png(out)
	print("SCREENSHOT: %s  %s" % ["已保存" if err == OK else "保存失败（错误 %d）" % err, out])
	quit(0 if err == OK else 1)
```


##### `tests/cases/pr4/test_army_brain.gd`（新建，275 行）

```gdscript
extends "res://tests/support/test_case.gd"
## PR4 验收（军队大脑）：集结、到门槛进攻、基地遇袭回防、进攻 / 防守信号、兵力不足的回应、
## 信号冷却、敌方不理会玩家的信号、损失过大撤退、英雄助阵降低门槛、信号点清完转向敌方基地、信号标记。
## 完整的带兵 12 分钟模拟用场景跑：
##   godot --headless --fixed-fps 60 --path . res://scenes/dev/sim_ai_vs_ai.tscn -- --minutes=12

const ArmyBrainScript := preload("res://scripts/ai/army_brain.gd")
const SignalMarkerScript := preload("res://scripts/systems/signal_marker.gd")

const MAP := Rect2(0, 0, 2400, 1600)
const ALLY_RALLY := Vector2(700, 1200)
const ENEMY_RALLY := Vector2(1700, 400)

var ally: PlayerState
var enemy: PlayerState
var ally_hall
var enemy_hall
var ally_brain: ArmyBrainScript
var enemy_brain: ArmyBrainScript
var alerts: Array = []          # 每条 AI 队友的回应记录 [文字, 位置]
var reports: Array[String] = []


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 23
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	# 友方基地在左下 (192..320, 1408..1536)，敌方基地在右上 (2176..2304, 192..320)
	ally_hall = World.spawn_building("hu_town_hall", ally, Rect2i(6, 44, 4, 4), 1.0)
	enemy_hall = World.spawn_building("or_great_hall", enemy, Rect2i(68, 6, 4, 4), 1.0)
	ally_brain = _make_brain(ally, ally_hall, ALLY_RALLY)
	enemy_brain = _make_brain(enemy, enemy_hall, ENEMY_RALLY)
	enemy_brain.attack_size = 999          # 测试里敌方不主动进攻，免得干扰
	alerts = []
	reports = []
	listen(EventBus.alert, func(message: String, pos: Vector2) -> void:
		alerts.append([message, pos]))
	listen(ally_brain.report, func(message: String) -> void:
		reports.append(message))


func _make_brain(player: PlayerState, hall, rally: Vector2) -> ArmyBrainScript:
	var brain: ArmyBrainScript = ArmyBrainScript.new()
	brain.configure(player, hall, rally)
	World.add_level_node(brain)
	brain.think_interval = 0.2
	return brain


## 在集结点附近造 n 个兵。它们一出来就待命，大脑会让它们各就各位
func _squad(player: PlayerState, key: String, n: int, near: Vector2) -> Array:
	var units: Array = []
	for i in n:
		units.append(World.spawn_unit(key, player, near + Vector2((i % 4) * 40.0 - 60.0, (i / 4) * 40.0)))
	return units


func _wait_state(brain: ArmyBrainScript, expected: int, max_frames: int) -> bool:
	return await wait_until(func() -> bool: return brain.state == expected, max_frames)


func test_brain_starts_gathering() -> void:
	eq(ally_brain.state, ArmyBrainScript.State.GATHER, "一开始是集结")
	eq(ally_brain.status_line(), "军队 集结0 人", "状态文字")
	eq(ally_brain.attack_count, 0, "还没进攻过")


func test_idle_units_are_called_back_to_rally() -> void:
	var units := _squad(ally, "hu_footman", 3, ALLY_RALLY + Vector2(500, 0))
	await frames(2)
	var far := 0
	for u in units:
		if u.global_position.distance_to(ALLY_RALLY) > 150.0:
			far += 1
	eq(far, 3, "测试前提：三个兵都离集结点很远")
	await wait_until(func() -> bool:
		for u in units:
			if u.global_position.distance_to(ALLY_RALLY) > 150.0:
				return false
		return true, 400)
	for u in units:
		ok(u.global_position.distance_to(ALLY_RALLY) <= 150.0, "被叫回集结点附近，离 %.0f" % u.global_position.distance_to(ALLY_RALLY))
	eq(ally_brain.state, ArmyBrainScript.State.GATHER, "兵不够，还是集结")


func test_attacks_when_army_reaches_threshold() -> void:
	var units := _squad(ally, "hu_footman", 5, ALLY_RALLY)
	await seconds(2.0)
	eq(ally_brain.state, ArmyBrainScript.State.GATHER, "5 个兵不够（门槛 6），继续集结")
	units.append(World.spawn_unit("hu_footman", ally, ALLY_RALLY))
	ok(await _wait_state(ally_brain, ArmyBrainScript.State.ATTACK, 120), "第 6 个兵到了，两秒内下令进攻")
	eq(ally_brain.attack_count, 1, "进攻次数加一")
	eq(ally_brain._attack_point, enemy_hall.center(), "进攻目标是敌方主基地")
	ok(ally_brain._attack_point_is_signal == false, "不是信号触发的")
	await frames(20)
	var moving := 0
	for u in units:
		if u.is_moving() or u.is_attacking():
			moving += 1
	eq(moving, 6, "六个兵全都动起来了")
	ok(reports.size() >= 1 and reports[0].contains("集结 -> 进攻"), "日志记下了状态切换：%s" % str(reports))


func test_defends_base_when_enemy_comes() -> void:
	var units := _squad(ally, "hu_footman", 3, ALLY_RALLY)
	var invader = World.spawn_unit("hu_peasant", enemy, ally_hall.center() + Vector2(0, 420))
	await frames(2)
	ok(await _wait_state(ally_brain, ArmyBrainScript.State.DEFEND, 120), "基地附近出现敌人，转防守")
	ok(ally_brain.defend_point.distance_to(invader.global_position) < 60.0, "防守点跟着入侵者")
	ok(await wait_until(func() -> bool: return invader.dead, 60 * 60), "部队把入侵者打死")
	ok(await _wait_state(ally_brain, ArmyBrainScript.State.GATHER, 30 * 60), "威胁解除后又守了几秒，回到集结")
	eq(ally_brain.attack_count, 0, "防守不算进攻")


func test_signal_attack_with_enough_troops() -> void:
	var units := _squad(ally, "hu_footman", 5, ALLY_RALLY)
	await frames(2)
	var target := Vector2(1300, 900)
	EventBus.ally_signal.emit("attack", target)
	eq(ally_brain.state, ArmyBrainScript.State.ATTACK, "兵够（5 个，不少于 4），立刻进攻")
	eq(ally_brain._attack_point, target, "进攻点是玩家指定的地方")
	ok(ally_brain._attack_point_is_signal, "记下这是信号触发的")
	eq(alerts.size(), 1, "给了玩家一句回应")
	ok(String(alerts[0][0]).contains("5 个兵") and alerts[0][1] == target, "回应里说了兵力，位置也对：%s" % str(alerts[0]))
	await frames(20)
	var moving := 0
	for u in units:
		if u.is_moving() or u.is_attacking():
			moving += 1
	eq(moving, 5, "五个兵都出发了")


func test_signal_attack_without_enough_troops() -> void:
	_squad(ally, "hu_footman", 3, ALLY_RALLY)
	await frames(2)
	EventBus.ally_signal.emit("attack", Vector2(1300, 900))
	eq(ally_brain.state, ArmyBrainScript.State.GATHER, "只有 3 个兵，不执行进攻")
	eq(alerts.size(), 1, "同样给了回应")
	ok(String(alerts[0][0]).contains("兵力不足"), "回应里说了兵力不足：%s" % str(alerts[0]))


func test_signal_defend() -> void:
	_squad(ally, "hu_footman", 3, ALLY_RALLY)
	await frames(2)
	var spot := Vector2(900, 900)
	EventBus.ally_signal.emit("defend", spot)
	eq(ally_brain.state, ArmyBrainScript.State.DEFEND, "防守信号：转防守")
	eq(ally_brain.defend_point, spot, "防守点是玩家指定的地方")
	near(ally_brain._defend_until - GameClock.now, 20.0, 0.5, "守 20 秒")
	ok(String(alerts[0][0]).contains("回防"), "回应里说了回防：%s" % str(alerts[0]))


func test_signals_have_cooldown() -> void:
	_squad(ally, "hu_footman", 5, ALLY_RALLY)
	await frames(2)
	EventBus.ally_signal.emit("attack", Vector2(1300, 900))
	eq(alerts.size(), 1, "第一个信号有回应")
	EventBus.ally_signal.emit("defend", Vector2(900, 900))
	eq(alerts.size(), 1, "4 秒冷却内的第二个信号不响应")
	eq(ally_brain.state, ArmyBrainScript.State.ATTACK, "状态没被第二个信号改掉")
	await seconds(4.5)
	EventBus.ally_signal.emit("defend", Vector2(900, 900))
	eq(alerts.size(), 2, "冷却过了就响应")
	eq(ally_brain.state, ArmyBrainScript.State.DEFEND, "改成防守")


func test_enemy_ignores_player_signals() -> void:
	_squad(enemy, "or_grunt", 5, ENEMY_RALLY)
	await frames(2)
	EventBus.ally_signal.emit("attack", Vector2(1300, 900))
	EventBus.ally_signal.emit("defend", Vector2(1300, 900))
	eq(enemy_brain.state, ArmyBrainScript.State.GATHER, "信号是给友方的，敌方不动")
	eq(enemy_brain._last_signal_at, -100.0, "敌方连冷却计时都没启动")


func test_retreats_after_heavy_losses() -> void:
	# 6 个步兵去打敌方基地；敌方 12 个同样的步兵守在集结点，敌方大脑被设成不主动进攻
	_squad(enemy, "hu_footman", 12, ENEMY_RALLY)
	var attackers := _squad(ally, "hu_footman", 6, ALLY_RALLY)
	ally_brain.attack_size = 6
	await frames(2)
	ok(await _wait_state(ally_brain, ArmyBrainScript.State.ATTACK, 120), "出发")
	# 同样的兵对打，一个要三四十秒才死。打到只剩 2 个（6 x 0.35）时应该撤退
	ok(await _wait_state(ally_brain, ArmyBrainScript.State.RETREAT, 240 * 60), "损失过大后撤退")
	var survivors: Array = []
	for u in attackers:
		# 死掉的单位过一秒就被释放了，先判断还在不在
		if is_instance_valid(u) and not u.dead:
			survivors.append(u)
	ok(survivors.size() <= 2, "撤退时最多还剩 2 个，实际 %d" % survivors.size())
	ok(survivors.size() >= 1, "测试前提：还有人活着能撤退")
	var retreating := 0
	for u in survivors:
		# 撤退 = 普通移动回集结点（不是攻击移动）
		if u.state == u.State.MOVE:
			retreating += 1
	ok(retreating == survivors.size(), "幸存的人都在往回走")
	# 撤回来之后先集结，不会立刻再进攻
	ok(await _wait_state(ally_brain, ArmyBrainScript.State.GATHER, 60 * 60), "回到集结")
	eq(ally_brain.attack_count, 1, "没有发动第二次进攻")


func test_no_new_attack_until_regrouped() -> void:
	_squad(ally, "hu_footman", 6, ALLY_RALLY)
	ally_brain.attack_size = 6
	ally_brain.regroup_seconds = 3.0
	await frames(2)
	ok(await _wait_state(ally_brain, ArmyBrainScript.State.ATTACK, 120), "第一次进攻")
	ally_brain._enter_retreat("测试需要")
	_squad(ally, "hu_footman", 6, ALLY_RALLY)
	await seconds(1.0)
	ok(ally_brain.state == ArmyBrainScript.State.RETREAT or ally_brain.state == ArmyBrainScript.State.GATHER, "刚撤退完还在回集结")
	ok(ally_brain.attack_count == 1, "集结时间没到，不进攻")
	await seconds(8.0)
	eq(ally_brain.attack_count, 2, "集结时间过了，兵也够了，再次进攻")


func test_hero_with_army_lowers_threshold() -> void:
	# 门槛 6，英雄跟在部队旁边时降到 4
	var units := _squad(ally, "hu_footman", 4, ALLY_RALLY)
	var hero = World.spawn_unit("hu_archmage", ally, ALLY_RALLY + Vector2(900, -300))
	await seconds(2.0)
	eq(ally_brain.state, ArmyBrainScript.State.GATHER, "4 个兵、英雄离得远（将近 1000 像素）：不进攻")
	hero.issue_move(ALLY_RALLY + Vector2(80, 80))
	ok(await _wait_state(ally_brain, ArmyBrainScript.State.ATTACK, 300), "英雄走到部队旁边：4 个兵就进攻了")
	ok(not hero.is_attacking(), "英雄自己不被大脑指挥")


func test_attack_target_falls_back_to_other_buildings() -> void:
	eq(ally_brain._enemy_base_point(), enemy_hall.center(), "先打敌方主基地")
	var tower = World.spawn_building("or_watch_tower", enemy, Rect2i(60, 6, 2, 2), 1.0)
	eq(ally_brain._enemy_base_point(), enemy_hall.center(), "有主基地时还是打主基地")
	enemy_hall.take_damage(999999.0, null, "siege")
	await frames(2)
	eq(ally_brain._enemy_base_point(), tower.center(), "主基地没了就打剩下的建筑")
	tower.take_damage(999999.0, null, "siege")
	await frames(2)
	ok(ally_brain._enemy_base_point() == null, "敌方没有建筑了，没有进攻目标")


func test_signal_point_cleared_then_push_to_base() -> void:
	_squad(ally, "hu_footman", 6, ALLY_RALLY)
	ally_brain.think_interval = 0.2
	await frames(2)
	var spot := ALLY_RALLY + Vector2(240, 0)      # 附近一个没有敌人的点
	EventBus.ally_signal.emit("attack", spot)
	eq(ally_brain.state, ArmyBrainScript.State.ATTACK, "进攻信号点")
	await wait_until(func() -> bool: return ally_brain._attack_point_is_signal == false, 40 * 60)
	eq(ally_brain._attack_point, enemy_hall.center(), "到了信号点、清干净了，过几秒转向敌方基地")


func test_tier2_raises_attack_size() -> void:
	eq(ally_brain.attack_size, 6, "一本门槛 6")
	EventBus.tier_changed.emit(ally.id, 2)
	eq(ally_brain.attack_size, 10, "二本门槛 10")
	eq(enemy_brain.attack_size, 999, "别的势力升二本不影响自己")


func test_signal_marker_fades_out() -> void:
	var marker: SignalMarkerScript = SignalMarkerScript.new()
	marker.setup(Vector2(500, 500), "attack")
	World.add_effect(marker)
	await frames(2)
	ok(is_instance_valid(marker), "标记刚出现")
	eq(marker.global_position, Vector2(500, 500), "标记在信号的位置")
	ok(marker._color.g > 0.9 and marker._color.r < 0.5, "进攻信号是绿色")
	var defend_marker: SignalMarkerScript = SignalMarkerScript.new()
	defend_marker.setup(Vector2(600, 600), "defend")
	World.add_effect(defend_marker)
	ok(defend_marker._color.r > 0.9, "防守信号是红色")
	await seconds(2.0)
	ok(not is_instance_valid(marker), "一秒多之后消失")
	ok(not is_instance_valid(defend_marker), "防守标记也消失")
```


##### `tests/support/error_logger.gd`（新建，20 行）

```gdscript
extends Logger
## 引擎日志记录器：把引擎报的错（SCRIPT ERROR、ERROR）记到 errors 里。
## 引擎报错不会让程序退出码变成非 0，所以测试运行器（tests/run_tests.gd）装上它，
## 在每个测试前后数一数：多了错误，就把这个测试判为失败。
## 用法见 tests/run_tests.gd 和 tests/support/test_runner.gd。

## 每条错误的 "文件:行号 错误码 原因"
var errors: Array[String] = []


## 引擎每报一个错调一次
func _log_error(_function: String, file: String, line: int, code: String, rationale: String,
		_editor_notify: bool, _error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
	var where := file.get_file() if file.contains("/") else file
	errors.append("%s:%d  %s%s" % [where, line, code, "  " + rationale if rationale != "" else ""])


## 普通打印。不记，引擎自己会输出
func _log_message(_message: String, _error: bool) -> void:
	pass
```

#### 修改的文件

共 10 个，用下面的内容**整个替换**原文件（不要手工合并）：

- `data/constants.json`
- `scripts/systems/ground.gd`
- `scripts/systems/hero_command.gd`
- `scripts/systems/level_builder.gd`
- `scripts/systems/main.gd`
- `scripts/systems/sim_ai_vs_ai.gd`
- `scripts/units/unit.gd`
- `tests/cases/pr3/test_combat.gd`
- `tests/run_tests.gd`
- `tests/support/test_runner.gd`


##### `data/constants.json`（修改，整文件替换，67 行）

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
  "chase_repath_interval": 0.4,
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
  "army_cap_t2": 24,
  "army": {
   "think_interval": 1.0,
   "attack_size": 6,
   "attack_size_t2": 10,
   "min_signal_force": 4,
   "hero_assist_bonus": 2,
   "defend_radius": 700,
   "retreat_ratio": 0.35,
   "retreat_ratio_with_hero": 0.22,
   "regroup_seconds": 12,
   "signal_hold_seconds": 20,
   "signal_cooldown": 4
  }
 }
}
```


##### `scripts/systems/ground.gd`（修改，整文件替换，42 行）

```gdscript
extends Node2D
## 地面底色。PR9 会换成真正的地形贴图。
## 现在画三样：底色、可开关的网格、障碍格（调寻路时用）。

@export var map_rect: Rect2 = Rect2(0, 0, 2560, 1920)
@export var base_color: Color = Color("55893c")
@export var grid_color: Color = Color(0, 0, 0, 0.12)
@export var solid_color: Color = Color("6b5537")
@export var show_grid: bool = false
@export var show_solid: bool = false


func _init() -> void:
	# 地面要垫在所有东西下面。World 是 autoload，比主场景先画，
	# z 相同的话主场景里的地面就会盖住全部单位和建筑（PR4 修复的 PR0 遗留问题）
	z_index = -10


func _draw() -> void:
	draw_rect(map_rect, base_color)
	if show_solid:
		for x in range(1, PathGrid.cols - 1):
			for y in range(1, PathGrid.rows - 1):
				if PathGrid.is_solid(Vector2i(x, y)):
					draw_rect(PathGrid.cells_to_rect(Rect2i(x, y, 1, 1)), solid_color)
	if not show_grid:
		return
	var cell := 32
	var x := cell
	while x < map_rect.size.x:
		draw_line(Vector2(x, 0), Vector2(x, map_rect.size.y), grid_color, 1.0)
		x += cell
	var y := cell
	while y < map_rect.size.y:
		draw_line(Vector2(0, y), Vector2(map_rect.size.x, y), grid_color, 1.0)
		y += cell


## 按 G 切换网格显示
func toggle_grid() -> void:
	show_grid = not show_grid
	queue_redraw()
```


##### `scripts/systems/hero_command.gd`（修改，整文件替换，68 行）

```gdscript
extends Node
## 英雄指令：把鼠标和快捷键翻译成英雄的命令。
## 玩家只控英雄，所以不需要框选和编队。
##   右键        = 移动；点到敌人身上 = 攻击它
##   A 再左键    = 攻击移动（再按一次 A 取消）
##   S / H       = 停止 / 驻守
##   空格 / F1   = 镜头回到英雄
##   Alt + 左键  = 让 AI 队友进攻此处（PR4）
##   Alt + 右键  = 让 AI 队友防守此处（PR4）

const UnitScript := preload("res://scripts/units/unit.gd")
const SignalMarkerScript := preload("res://scripts/systems/signal_marker.gd")

var hero: UnitScript
var _pending_attack_move := false


## 关卡生成英雄后调用。英雄始终处于选中状态
func bind_hero(unit: UnitScript) -> void:
	hero = unit
	hero.is_selected = true


func _unhandled_input(event: InputEvent) -> void:
	# 给队友发信号不依赖英雄（英雄死了也能发）
	if event.is_action_pressed("signal_attack"):
		_send_signal("attack")
		return
	if event.is_action_pressed("signal_defend"):
		_send_signal("defend")
		return
	if hero == null or not is_instance_valid(hero) or hero.dead:
		return
	if event.is_action_pressed("cmd_move"):
		# 点到敌人身上 = 攻击它，点空地 = 移动
		var click := hero.get_global_mouse_position()
		var target = World.pick_hostile_at(click, 18.0, hero.player)
		if target != null:
			hero.issue_attack(target)
		else:
			hero.issue_move(click)
	elif event.is_action_pressed("cmd_attack_move"):
		_pending_attack_move = not _pending_attack_move
	elif event.is_action_pressed("select_click") and _pending_attack_move:
		_pending_attack_move = false
		hero.issue_attack_move(hero.get_global_mouse_position())
	elif event.is_action_pressed("cmd_stop"):
		hero.stop()
	elif event.is_action_pressed("cmd_hold"):
		hero.hold_position()
	elif event.is_action_pressed("hero_center"):
		var cam := get_viewport().get_camera_2d()
		if cam != null and cam.has_method("jump_to"):
			cam.jump_to(hero.global_position)


## 给 AI 队友发信号，并在地上画个标记
func _send_signal(kind: String) -> void:
	var pos: Vector2 = get_viewport().get_camera_2d().get_global_mouse_position() if get_viewport().get_camera_2d() != null else Vector2.ZERO
	EventBus.ally_signal.emit(kind, pos)
	var marker: SignalMarkerScript = SignalMarkerScript.new()
	marker.setup(pos, kind)
	World.add_effect(marker)


## 是否正等着玩家点一个攻击移动的目标点（镜头 / 鼠标样式会用到）
func is_aiming_attack_move() -> bool:
	return _pending_attack_move
```


##### `scripts/systems/level_builder.gd`（修改，整文件替换，112 行）

```gdscript
extends RefCounted
## 开发地图：PR2 的双 AI 模拟和主场景都用它摆出"两个势力各一个基地 + 中间的中立地带"。
## PR7 换成读关卡配置，但这里摆基地、放资源的函数会保留复用。
## 全部是静态函数，直接操作 World 和 PathGrid 两个 autoload。
## 地图 80 x 60 格（2560 x 1920 像素），友方在左下，敌方在右上，两点对称。

const FactionAIScript := preload("res://scripts/ai/faction_ai.gd")
const ArmyBrainScript := preload("res://scripts/ai/army_brain.gd")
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
## 每项是 {"player": 势力, "hall": 主基地, "ai": 势力 AI, "army": 军队大脑}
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


## 摆一个基地：势力、主基地、金矿、树、开局的农民、势力 AI、军队大脑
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
	# 军队大脑：管已经造出来的部队（PR4）
	var brain: ArmyBrainScript = ArmyBrainScript.new()
	brain.configure(player, hall, rally)
	World.add_level_node(brain)
	return {"player": player, "hall": hall, "ai": ai, "army": brain}


## 格子坐标绕地图中心旋转 180 度（敌方布局 = 友方布局转半圈）
static func _rotate_cell(c: Vector2i) -> Vector2i:
	return Vector2i(MAP_CELLS.x - 1 - c.x, MAP_CELLS.y - 1 - c.y)


static func _rotate_rect(r: Rect2i) -> Rect2i:
	return Rect2i(Vector2i(MAP_CELLS.x - r.end.x, MAP_CELLS.y - r.end.y), r.size)
```


##### `scripts/systems/main.gd`（修改，整文件替换，54 行）

```gdscript
extends Node2D
## 游戏场景根节点。
## PR2：用开发地图摆出两个 AI 势力的基地，玩家有一个能移动的英雄；左上角的文字是调试状态。
## PR4：文字里多了军队状态和 AI 队友对信号的回应。
## PR7 换成读关卡配置 + 正式 HUD。

const HeroCommandScript := preload("res://scripts/systems/hero_command.gd")
const LevelBuilder := preload("res://scripts/systems/level_builder.gd")

## 英雄出生点：友方主基地右上方
const HERO_SPAWN := Vector2(560, 1330)
const HELP_TEXT := "右键移动 / A 再左键攻击移动 / S 停 / H 驻守 / 空格回英雄 / Alt+左键 友军进攻 / Alt+右键 友军防守 / 方向键或屏幕边缘移镜头 / 滚轮缩放 / G 网格"
const ALERT_SECONDS := 5.0

var hero
var _bases: Dictionary = {}
var _alert_text := ""
var _alert_until: float = -1.0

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
	EventBus.alert.connect(_on_alert)


func _process(_delta: float) -> void:
	var lines: Array[String] = [HELP_TEXT]
	if GameClock.now < _alert_until:
		lines.append(_alert_text)
	for side in ["ally", "enemy"]:
		lines.append("%s   %s" % [_bases[side]["ai"].status_line(), _bases[side]["army"].status_line()])
	debug_label.text = "\n".join(lines)


## AI 队友对信号的回应等提示，在屏幕上停几秒
func _on_alert(message: String, _world_pos: Vector2) -> void:
	_alert_text = message
	_alert_until = GameClock.now + ALERT_SECONDS


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("debug_grid"):
		ground.toggle_grid()
```


##### `scripts/systems/sim_ai_vs_ai.gd`（修改，整文件替换，262 行）

```gdscript
extends Node2D
## 双 AI 对战模拟：没有玩家，两个势力各自运营并交战若干分钟，打印时间线并做断言。
## 每个 PR 跑完都要重跑一遍，确认没有把已经做好的东西弄坏。
##
## 用法（在工程根目录）：
##   加速跑（无头，半分钟左右）：godot --headless --fixed-fps 60 --path . res://scenes/dev/sim_ai_vs_ai.tscn -- --minutes=12
##   带窗口观看（真实速度）：    godot --path . res://scenes/dev/sim_ai_vs_ai.tscn -- --minutes=12
##   参数：--minutes=N 模拟几分钟（默认 12）；--verbose 把每个势力的决策日志都打出来
## 退出码：0 = 断言全过，1 = 有失败。
## 注意：引擎报错（SCRIPT ERROR / ERROR）不会改变退出码，跑完要自己搜一下输出里有没有。
##
## PR4 起双方会真正交战，断言分两类：
##   战斗类（总是检查）：双方都发动过进攻、确实打死了人、没有单位长时间卡在赶路状态、人口不超上限
##   运营类：升二本、造二本建筑、训练出过二本兵、农民有活干……只在"这一方的主基地还在"时检查。
##           主基地被拆算这一方战败，运营类检查跳过并打印战况。
##           打仗会死人，所以"出过二本兵""养过 12 个农民"按累计算，不按最后一刻还活着的算

const LevelBuilder := preload("res://scripts/systems/level_builder.gd")

## 一个战斗单位连续"在赶路、从没停下来打过人"超过这么多秒，算卡住
const STUCK_SECONDS := 90.0
## 这么多秒之内死了这么多单位，算一场"大交战"
const FIGHT_WINDOW := 20.0
const FIGHT_MIN_DEATHS := 6
const SIDES := ["ally", "enemy"]
const SIDE_NAMES := {"ally": "友方", "enemy": "敌方"}

@onready var ground: Node2D = $Ground

var minutes: float = 12.0
var verbose: bool = false

var _bases: Dictionary = {}
var _tier2_time: Dictionary = {}       # player_id -> 升到二本的游戏时间
var _delivered: Dictionary = {}        # player_id -> {"gold": 累计, "lumber": 累计}
var _food_violation: Dictionary = {}   # side -> 第一次超出人口上限的描述
var _hall_fallen: Dictionary = {}      # side -> 主基地被拆的游戏时间
var _t2_trained: Dictionary = {}       # side -> 累计训练出的二本兵
var _max_workers: Dictionary = {}      # side -> 农民数量的峰值
var _death_times: Array[float] = []    # 每个单位死亡的游戏时间
var _moving_since: Dictionary = {}     # instance_id -> 开始"一直在赶路"的时间
var _stuck_violations: Array[String] = []
var _failures: Array[String] = []
var _start_ms: int = 0
var _last_stuck_check: float = 0.0


func _ready() -> void:
	_parse_args()
	_start_ms = Time.get_ticks_msec()
	_bases = LevelBuilder.build_dev_level()
	for side in SIDES:
		var ai = _bases[side]["ai"]
		var brain = _bases[side]["army"]
		ai.report.connect(_on_report)
		brain.report.connect(_on_report)
		_delivered[_bases[side]["player"].id] = {"gold": 0, "lumber": 0}
		_t2_trained[side] = 0
		_max_workers[side] = 0
	EventBus.tier_changed.connect(_on_tier_changed)
	World.unit_trained.connect(_on_unit_trained)
	World.resource_delivered.connect(_on_delivered)
	World.unit_died.connect(func(_unit, _killer) -> void:
		_death_times.append(GameClock.now))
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
		for side in SIDES:
			var p: PlayerState = _bases[side]["player"]
			# 全程盯着人口：已用人口任何时候都不能超过上限（多栋建筑同时排队时容易漏算）
			if p.food_used > p.food_cap and not _food_violation.has(side):
				_food_violation[side] = "%s 已用人口 %d 超过上限 %d（%s）" % [side, p.food_used, p.food_cap, GameClock.format(GameClock.now)]
			# 主基地被拆：记下时间，之后不再查这一方的运营
			var hall = _bases[side]["hall"]
			if not _hall_fallen.has(side) and (not is_instance_valid(hall) or hall.dead):
				_hall_fallen[side] = GameClock.now
				print("[SIM %s] %s的主基地被拆了" % [GameClock.format(GameClock.now), SIDE_NAMES[side]])
		if GameClock.now - _last_stuck_check >= 1.0:
			_last_stuck_check = GameClock.now
			_check_stuck()
			for side in SIDES:
				_max_workers[side] = maxi(_max_workers[side], _count_kind(_bases[side]["player"], "worker"))
		if GameClock.now >= next_status and GameClock.now < end - 0.5:
			_print_status()
			next_status += 60.0
	_finish()


# ---------------------------------------------------------------------------
# 断言
# ---------------------------------------------------------------------------

func _finish() -> void:
	_print_status()
	for side in SIDES:
		var player: PlayerState = _bases[side]["player"]
		var hall = _bases[side]["hall"]
		var ai = _bases[side]["ai"]
		var brain = _bases[side]["army"]
		var who: String = SIDE_NAMES[side]
		var fallen: float = _hall_fallen.get(side, -1.0)
		# ---- 战斗类：总是检查 ----
		_check(brain.attack_count >= 1, "%s发动过进攻（实际 %d 次）" % [who, brain.attack_count])
		_check(not _food_violation.has(side), "%s全程没有超出人口上限（%s）" % [who, _food_violation.get(side, "")])
		# ---- 运营类：主基地还在才检查 ----
		if fallen >= 0.0:
			print("  战况: %s的主基地在 %s 被拆，运营类检查跳过" % [who, GameClock.format(fallen)])
			continue
		var t2_text := "%.1f 分钟" % (_tier2_time[player.id] / 60.0) if _tier2_time.has(player.id) else "没有"
		_check(player.tier >= 2, "%s在 %s 分钟内升到二本（实际：%s）" % [who, minutes, t2_text])
		var has_t2_building := false
		for key in ["hu_arcane_sanctum", "or_spirit_lodge"]:
			if World.has_building(player, key):
				has_t2_building = true
		_check(has_t2_building, "%s建成了二本建筑（神秘圣地 / 灵魂归宿）" % who)
		var idle_workers := 0
		for u in World.alive_units_of(player):
			if u.stats.kind == "worker" and not u.is_busy():
				idle_workers += 1
		_check(_t2_trained[side] >= 1, "%s训练出过二本兵（累计 %d 个）" % [who, _t2_trained[side]])
		_check(_max_workers[side] >= ai.target_workers, "%s农民养到过 %d 个（峰值 %d 个）" % [who, ai.target_workers, _max_workers[side]])
		_check(idle_workers == 0, "%s没有闲着的农民（实际闲着 %d 个）" % [who, idle_workers])
		_check(_delivered[player.id]["gold"] >= 1000, "%s累计采金不少于 1000（实际 %d）" % [who, _delivered[player.id]["gold"]])
		_check(_delivered[player.id]["lumber"] >= 500, "%s累计采木不少于 500（实际 %d）" % [who, _delivered[player.id]["lumber"]])
		var orphan_sites := 0
		for b in World.buildings_of(player):
			if not b.is_constructed and b.builders.is_empty():
				orphan_sites += 1
		_check(orphan_sites == 0, "%s没有建到一半没人管的工地（实际 %d 个）" % [who, orphan_sites])
		_check(is_instance_valid(hall) and not hall.dead, "%s主基地还在" % who)
	# ---- 全局 ----
	var biggest := _biggest_fight()
	_check(_death_times.size() >= FIGHT_MIN_DEATHS, "确实发生了战斗：死亡单位 %d 个（不少于 %d）" % [_death_times.size(), FIGHT_MIN_DEATHS])
	_check(biggest >= FIGHT_MIN_DEATHS, "至少发生过一场大交战：%d 秒内最多死亡 %d 个（不少于 %d）" % [FIGHT_WINDOW, biggest, FIGHT_MIN_DEATHS])
	_check(_stuck_violations.is_empty(), "没有战斗单位连续 %d 秒卡在赶路状态（实际 %d 个）" % [STUCK_SECONDS, _stuck_violations.size()])
	for violation in _stuck_violations:
		print("    %s" % violation)
	var real_seconds := (Time.get_ticks_msec() - _start_ms) / 1000.0
	print("== 模拟结束：%s 分钟游戏时间，实际用时 %.1f 秒 ==" % [minutes, real_seconds])
	print("  交战统计：友方进攻 %d 次、敌方进攻 %d 次；共死亡 %d 个单位；最大一场交战 %d 个单位死亡" % [
		_bases["ally"]["army"].attack_count, _bases["enemy"]["army"].attack_count, _death_times.size(), biggest])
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


func _count_kind(player: PlayerState, kind: String) -> int:
	var n := 0
	for u in World.alive_units_of(player):
		if u.stats.kind == kind:
			n += 1
	return n


## 任意 FIGHT_WINDOW 秒内死亡单位数的最大值（衡量交战规模）
func _biggest_fight() -> int:
	if _death_times.is_empty():
		return 0
	var times := _death_times.duplicate()
	times.sort()
	var best := 0
	var start := 0
	for i in times.size():
		while times[i] - times[start] > FIGHT_WINDOW:
			start += 1
		best = maxi(best, i - start + 1)
	return best


## 战斗单位如果一直处于"赶路"状态、从没停下来打过人，说明它卡住了。
## 工人在采集路上永远是移动状态，所以不看工人
func _check_stuck() -> void:
	var now := GameClock.now
	var moving := {}
	for u in World.units:
		if u.stats.kind != "unit":
			continue
		if u.is_moving() and not u.is_attacking():
			moving[u.get_instance_id()] = u
	for id in moving:
		if not _moving_since.has(id):
			_moving_since[id] = now
		elif now - _moving_since[id] > STUCK_SECONDS:
			var u = moving[id]
			_stuck_violations.append("%s 的 %s 在 (%.0f, %.0f) 已经连续赶路 %.0f 秒（状态 %d）" % [
				"ally" if u.player.team == World.TEAM_ALLY else "enemy", u.stats.key,
				u.global_position.x, u.global_position.y, now - _moving_since[id], u.state])
			_moving_since[id] = INF
	for id in _moving_since.keys():
		if not moving.has(id):
			_moving_since.erase(id)


# ---------------------------------------------------------------------------
# 输出
# ---------------------------------------------------------------------------

func _print_status() -> void:
	for side in SIDES:
		var ai = _bases[side]["ai"]
		var brain = _bases[side]["army"]
		print("[SIM %s] %s   %s" % [GameClock.format(GameClock.now), ai.status_line(), brain.status_line()])


func _on_report(message: String) -> void:
	if verbose:
		print("[SIM %s] %s" % [GameClock.format(GameClock.now), message])


func _on_tier_changed(player_id: int, tier: int) -> void:
	if tier >= 2 and not _tier2_time.has(player_id):
		_tier2_time[player_id] = GameClock.now


## 哪一方训练出了二本兵，记一笔（按累计算：打仗会死人，不能只看最后一刻还活着几个）
func _on_unit_trained(_building: Node, unit: Node) -> void:
	if unit.stats.kind != "unit" or unit.stats.requires_tier < 2:
		return
	for side in SIDES:
		if unit.player == _bases[side]["player"]:
			_t2_trained[side] += 1
			return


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


##### `scripts/units/unit.gd`（修改，整文件替换，746 行）

```gdscript
extends CharacterBody2D
## 单位基类：移动、寻路跟随、局部避让、指令状态机、战斗。
## 工人（worker.gd）和英雄（hero.gd，PR5）继承本类。
## 场景是 scenes/units/unit.tscn。生成单位用 World.spawn_unit()，不要直接 instantiate。
##
## 移动分四层：
##   1. PathGrid 用 A* 算出绕开静态障碍的路径（只看建筑、树、岩石，不看别的单位）
##   2. _steer() 做单位之间的分离和"迎面错车靠右"
##   3. 物理碰撞兜底，单位之间不会重叠
##   4. 卡住处理：1 秒内几乎没动算卡住 -> 重算路径 + 随机侧移 + 短暂穿过别的单位；
##      离目的地很近只是被人挡着，算作到达；拖太久先等一会儿再重试，实在不行才放弃
##
## 战斗规则（照 War3）：
##   待命      自动攻击索敌范围（acquire_range）内的敌人，追出去超过 leash 就放弃并回到站岗点
##   移动      不主动攻击，途中不理敌人
##   攻击移动  沿途看到敌人就打，打完继续走向目的地
##   攻击目标  一直追到目标死或自己死，没有距离限制
##   驻守      原地不动，只打射程内的敌人
##   工人      不自动索敌

signal died(unit: Node)

enum State { IDLE, MOVE, ATTACK_MOVE, ATTACK, RETURN, HOLD, DEAD }

## 攻击距离不超过这个值的算近战，直接结算伤害；超过的发射弹道
const MELEE_RANGE_MAX := 100.0
## 卡住判定：1 秒内位移不到 STUCK_MOVE_PX 就算没进展。
## 每 PROBE_WINDOW 秒采样一次，保留最近 PROBE_SAMPLES 个采样点
const PROBE_WINDOW := 0.5
const PROBE_SAMPLES := 3
const STUCK_MOVE_PX := 12.0
## 离目的地这么近、又被挡住时，算作到达（工人采集不走这条规则，它们必须走到点）。
## 不要调大：调大了群体移动时会有一半人停在离目标很远的地方
const RELAXED_ARRIVE_PX := 28.0
## 被人群挡住时不会立刻放弃：先等 RETRY_DELAY 秒再试，最多重试 MAX_RETRIES 次
const MAX_RETRIES := 4
const RETRY_DELAY := 1.0

const ProjectileScript := preload("res://scripts/units/projectile.gd")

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
var move_dest := Vector2.ZERO      # 当前移动命令的最终目的地（攻击移动途中打完人要回到这里）
var path_goal := Vector2.ZERO      # 当前这条路径的终点：赶路时 = move_dest，追击时 = 目标的位置
var guard_pos := Vector2.ZERO      # 站岗点：自动索敌追出去超过 leash 就回到这里
var attack_target: Node = null     # 正在攻击的单位或建筑

# 规则常量，setup() 时从 data/constants.json 读一次，避免热路径里查字典
var acquire_range: float = 240.0
var guard_leash: float = 320.0
var acquire_interval: float = 0.3
var repath_interval: float = 0.8
var chase_repath_interval: float = 0.4
var give_up_seconds: float = 3.0
var separation_radius: float = 44.0
var separation_weight: float = 1.2
var projectile_speed: float = 600.0
var corpse_seconds: float = 0.6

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
var _tick_count: int = 0            # 单位自己的物理帧计数
var _overlay_phase: int = 0         # 低频检查的错峰相位（0~5）

# 战斗
var _cooldown_left: float = 0.0     # 距离下一次能攻击还有几秒
var _acquire_timer: float = 0.0     # 距离下一次自动索敌还有几秒
var _auto_acquired: bool = false    # 当前目标是不是自动索敌得来的（是的话受追击距离限制）
var _stun_until: float = -1.0       # 眩晕到什么时候（游戏时间）
var _slow_until: float = -1.0       # 减速到什么时候
var _slow_value: float = 1.0        # 当前减速的倍率
var _slow_mult: float = 1.0
var _attack_flash_time: float = 0.0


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
	chase_repath_interval = float(unit_cfg.get("chase_repath_interval", 0.4))
	give_up_seconds = float(unit_cfg.get("give_up_seconds", 3.0))
	separation_radius = float(unit_cfg.get("separation_radius", 44.0))
	separation_weight = float(unit_cfg.get("separation_weight", 1.2))
	projectile_speed = float(unit_cfg.get("projectile_speed_px", 600.0))
	corpse_seconds = float(unit_cfg.get("corpse_seconds", 0.6))
	_overlay_phase = World.rng.randi_range(0, 5)


func _ready() -> void:
	guard_pos = global_position
	move_dest = global_position
	_probe_history = [global_position]
	_acquire_timer = World.rng.randf_range(0.0, acquire_interval)
	# 碰撞形状每个单位一份（场景里的形状资源是共享的，不能直接改半径）
	var shape := CircleShape2D.new()
	shape.radius = stats.radius
	collision.shape = shape
	_apply_sprite()
	apply_upgrades()
	World.register_unit(self)


func _physics_process(delta: float) -> void:
	if dead:
		return
	_tick_count += 1
	_tick_common(delta)
	if GameClock.now < _stun_until:
		velocity = Vector2.ZERO
		return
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
	if _cooldown_left > 0.0:
		_cooldown_left -= delta
	if _acquire_timer > 0.0:
		_acquire_timer -= delta
	if _attack_flash_time > 0.0:
		_attack_flash_time -= delta
		if _attack_flash_time <= 0.0:
			body_sprite.modulate = Color.WHITE
	_slow_mult = _slow_value if GameClock.now < _slow_until else 1.0
	if stats.mana > 0 and mana < stats.mana:
		mana = minf(stats.mana, mana + stats.mana_regen * delta)


## 按状态推进。工人覆盖了它来接管行为；英雄（PR5）在 super 之前处理技能
func _tick_state(delta: float) -> void:
	match state:
		State.MOVE, State.RETURN:
			if _follow_path(delta):
				_finish_move()
		State.ATTACK_MOVE:
			_tick_attack_move(delta)
		State.ATTACK:
			_tick_attack(delta)
		State.HOLD:
			_tick_hold(delta)
		State.IDLE:
			_tick_idle(delta)


func _tick_attack_move(delta: float) -> void:
	if _target_valid(attack_target):
		_engage(delta, true)
		return
	if attack_target != null:
		attack_target = null
		# 目标死了：重新寻路，回到攻击移动的原目的地上
		_after_target_lost()
		return
	if _acquire_timer <= 0.0 and stats.can_fight:
		_acquire_timer = acquire_interval
		if _try_acquire(acquire_range):
			return
	if _follow_path(delta):
		_finish_move()


func _tick_attack(delta: float) -> void:
	if not _target_valid(attack_target):
		attack_target = null
		_after_target_lost()
		return
	# 自动索敌来的目标：追出站岗点太远就放弃，回去
	if _auto_acquired and _beyond_leash():
		attack_target = null
		_after_target_lost()
		return
	_engage(delta, true)


func _tick_hold(delta: float) -> void:
	velocity = Vector2.ZERO
	if _target_valid(attack_target):
		# 驻守不追：目标走出射程就放弃
		_engage(delta, false)
	elif stats.can_fight and _acquire_timer <= 0.0:
		_acquire_timer = acquire_interval
		_try_acquire(_attack_range() + 12.0)


func _tick_idle(delta: float) -> void:
	velocity = Vector2.ZERO
	if _target_valid(attack_target):
		if not _beyond_leash():
			_engage(delta, true)
			return
		attack_target = null
		_after_target_lost()
		return
	if stats.can_fight and _acquire_timer <= 0.0:
		_acquire_timer = acquire_interval
		if _try_acquire(acquire_range):
			return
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
	_drop_target()
	_path_to(dest)


## 攻击移动：沿途遇到敌人就打，打完继续走
func issue_attack_move(dest: Vector2) -> void:
	state = State.ATTACK_MOVE
	_retries = 0
	_drop_target()
	_path_to(dest)


## 攻击某个单位或建筑，一直追到它死（没有距离限制）
func issue_attack(target: Node) -> void:
	if not _target_valid(target):
		return
	_clear_path()
	_drop_target()
	state = State.ATTACK
	_begin_attack(target, false)


## 停下：原地待命，这里成为新的站岗点
func stop() -> void:
	_drop_target()
	_clear_path()
	_set_idle()


## 驻守：原地不动，只打射程内的敌人
func hold_position() -> void:
	_drop_target()
	_clear_path()
	state = State.HOLD
	guard_pos = global_position


func _begin_attack(target: Node, auto_acquired: bool) -> void:
	attack_target = target
	_auto_acquired = auto_acquired
	# 驻守、攻击移动保持原来的状态（否则驻守的单位会变成追击）；
	# 待命时自动索敌到的目标进入攻击状态，受追击距离限制
	if state != State.HOLD and state != State.ATTACK_MOVE:
		state = State.ATTACK
	move_path = PackedVector2Array()
	_repath_timer = 0.0
	_stuck_time = 0.0


func _drop_target() -> void:
	attack_target = null
	_auto_acquired = false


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
	_stuck_time = 0.0


## relax_arrive = false 时必须走到点（工人采矿、送资源用）
func _path_to(dest: Vector2, relax_arrive: bool = true) -> void:
	move_dest = dest
	path_goal = dest
	move_path = PathGrid.find_path(global_position, dest)
	_repath_timer = repath_interval
	_stuck_time = 0.0
	_probe_history = [global_position]
	_probe_timer = PROBE_WINDOW
	_relax_arrive = relax_arrive


# ---------------------------------------------------------------------------
# 移动
# ---------------------------------------------------------------------------

## 按当前的 path_goal 重新算一条路（卡住重试、定期重算都用它）
func _repath() -> void:
	move_path = PathGrid.find_path(global_position, path_goal)
	_repath_timer = repath_interval
	_stuck_time = 0.0
	_probe_history = [global_position]
	_probe_timer = PROBE_WINDOW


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
			_repath()
		return false
	if move_path.is_empty():
		velocity = Vector2.ZERO
		return true
	# 路上定期重算，适应新出现的建筑
	if _repath_timer <= 0.0 and move_path.size() > 1:
		var fresh := PathGrid.find_path(global_position, path_goal)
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
	velocity = dir * modifiers.get_value("move_speed") * _speed_mult()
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
	if _relax_arrive and global_position.distance_to(path_goal) < RELAXED_ARRIVE_PX:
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


func _face_point(target: Vector2) -> void:
	if absf(target.x - global_position.x) > 4.0:
		body_sprite.flip_h = target.x < global_position.x


# ---------------------------------------------------------------------------
# 战斗
# ---------------------------------------------------------------------------

## 自动索敌的目标是否已经超出追击范围：自己跑得太远，或者目标离站岗点太远
func _beyond_leash() -> bool:
	if not _auto_acquired:
		return false
	if global_position.distance_to(guard_pos) > guard_leash:
		return true
	return _target_valid(attack_target) and attack_target.hit_point(guard_pos).distance_to(guard_pos) > guard_leash


## 目标是否还能打：活着、存在、和自己是敌对关系。
## 参数故意不标类型：建筑被拆后节点就释放了，攻击者手里的引用还在。
## 标成 Node 的话，把一个已释放的对象传进来引擎会直接报错，连函数体都进不去
func _target_valid(target) -> bool:
	return target != null and is_instance_valid(target) and not target.dead \
		and (target.player == null or World.is_hostile(player, target.player))


## 找 radius 内最近的敌人（单位优先，其次建筑）并开始攻击。返回是否找到了
func _try_acquire(radius: float) -> bool:
	var target = World.nearest_hostile(global_position, radius, player)
	if target == null:
		return false
	_begin_attack(target, state != State.ATTACK_MOVE)
	return true


## 朝目标打一帧。allow_chase = false 时原地打（驻守），够不着就放弃目标
func _engage(delta: float, allow_chase: bool) -> void:
	var reach := _attack_range()
	if global_position.distance_to(attack_target.hit_point(global_position)) <= reach:
		velocity = Vector2.ZERO
		move_path = PackedVector2Array()
		_face_point(attack_target.hit_point(global_position))
		if _cooldown_left <= 0.0:
			_perform_attack()
		return
	if not allow_chase:
		attack_target = null
		return
	# 追击：目标会动，所以比赶路时更频繁地重算路径
	if _repath_timer <= 0.0 or move_path.is_empty():
		path_goal = attack_target.hit_point(global_position)
		move_path = PathGrid.find_path(global_position, path_goal)
		_repath_timer = chase_repath_interval
		_relax_arrive = false
	if _follow_path(delta):
		# 追丢了（走完路径还够不着，或者放弃）：下一帧重新算
		move_path = PackedVector2Array()
		_repath_timer = 0.0


## 目标没了（死了 / 太远）：按之前的状态决定下一步
func _after_target_lost() -> void:
	var was_auto := _auto_acquired
	_drop_target()
	if state == State.ATTACK_MOVE:
		# 接着走向原目的地
		_path_to(move_dest)
	elif state == State.HOLD:
		# 驻守的留在原地
		velocity = Vector2.ZERO
	elif was_auto and global_position.distance_to(guard_pos) > 24.0:
		# 自动索敌时追出去过：回站岗点
		state = State.RETURN
		_path_to(guard_pos)
	else:
		_set_idle()


func _attack_range() -> float:
	return stats.attack_range_px


## 这一击的伤害：在最小值和最大值之间随机，再加上升级等加成
func attack_damage_roll() -> float:
	var base_avg := (stats.damage_min + stats.damage_max) * 0.5
	var bonus := modifiers.get_value("attack_damage") - base_avg
	return World.rng.randf_range(stats.damage_min, stats.damage_max) + bonus


func _perform_attack() -> void:
	_cooldown_left = modifiers.get_value("attack_cooldown")
	var dmg := attack_damage_roll()
	var target := attack_target
	# 出手时闪一下白，表示在攻击（PR9 换成攻击动画）
	body_sprite.modulate = Color(1.6, 1.6, 1.6)
	_attack_flash_time = 0.12
	if stats.attack_range_px > MELEE_RANGE_MAX:
		var p: ProjectileScript = ProjectileScript.new()
		p.setup(global_position + Vector2(0, -14), target, dmg, stats.attack_type, self, projectile_speed)
		World.add_effect(p)
	elif target != null and is_instance_valid(target):
		target.take_damage(dmg, self, stats.attack_type)


## 受到伤害。amount 是对方掷出来的基础伤害，这里再乘克制倍率和护甲减免
func take_damage(amount: float, source: Node, attack_type: String = "normal") -> void:
	if dead:
		return
	var dealt := DamageTable.compute(amount, attack_type, get_armor(), stats.armor_type)
	hp -= dealt
	World.unit_damaged.emit(self, dealt, source)
	overlay.queue_redraw()
	if hp <= 0.0:
		die(source)


func heal(amount: float) -> void:
	if dead:
		return
	hp = minf(max_hp(), hp + amount)


func die(killer: Node) -> void:
	if dead:
		return
	dead = true
	state = State.DEAD
	_drop_target()
	move_path = PackedVector2Array()
	velocity = Vector2.ZERO
	_set_passing_through(false)
	collision.set_deferred("disabled", true)
	_on_death()
	World.unregister_unit(self)
	died.emit(self)
	World.unit_died.emit(self, killer)
	# 尸体留一小会儿再淡出（PR9 换成死亡动画）
	set_physics_process(false)
	overlay.visible = false
	body_sprite.modulate = Color(0.7, 0.45, 0.45, 0.85)
	var tween := create_tween()
	tween.tween_interval(corpse_seconds)
	tween.tween_property(body_sprite, "modulate:a", 0.0, 0.4)
	tween.tween_callback(queue_free)


## 死亡时的钩子，子类覆盖（工人用它把自己从工地名单里去掉）
func _on_death() -> void:
	pass


## 眩晕 duration 秒：不能移动、不能攻击。命令和路径都保留，醒过来接着执行
func apply_stun(duration: float) -> void:
	_stun_until = maxf(_stun_until, GameClock.now + duration)
	velocity = Vector2.ZERO


## 减速：持续期间移速乘 mult（0.5 = 减半）。多次施加取最慢的，时间取最长的
func apply_slow(mult: float, duration: float) -> void:
	_slow_value = minf(_slow_value, mult) if GameClock.now < _slow_until else mult
	_slow_until = maxf(_slow_until, GameClock.now + duration)


func _speed_mult() -> float:
	return _slow_mult


func get_armor() -> float:
	return modifiers.get_value("armor")


## 别人打我时瞄准的点。建筑会覆盖成"离攻击者最近的墙边点"
func hit_point(from: Vector2) -> Vector2:
	return global_position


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
	return state == State.MOVE or state == State.ATTACK_MOVE or state == State.RETURN or state == State.ATTACK


## 手里有没有正在打的目标（攻击、攻击移动、驻守时都可能有）
func is_attacking() -> bool:
	return attack_target != null and is_instance_valid(attack_target) and not attack_target.dead


func _apply_sprite() -> void:
	var tex: Texture2D = load(stats.sprite) if ResourceLoader.exists(stats.sprite) else null
	body_sprite.texture = tex
	body_sprite.scale = Vector2(stats.sprite_scale, stats.sprite_scale)
	if tex != null:
		# 贴图底边对齐原点（原点在脚底）
		body_sprite.offset = Vector2(0.0, -tex.get_height() * 0.5)
```


##### `tests/cases/pr3/test_combat.gd`（修改，整文件替换，291 行）

```gdscript
extends "res://tests/support/test_case.gd"
## PR3 验收（战斗行为）：近战对打、远程弹道、自动索敌与回位、追击距离上限、攻击移动、
## 驻守、普通移动不理敌人、防御塔、小规模会战。

const MAP := Rect2(0, 0, 1600, 1600)
const ProjectileScript := preload("res://scripts/units/projectile.gd")

var ally: PlayerState
var enemy: PlayerState


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 19
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)


func _has_projectile_in_flight() -> bool:
	for child in World.unit_root.get_children():
		if child is ProjectileScript:
			return true
	return false


func test_melee_duel() -> void:
	var footman = World.spawn_unit("hu_footman", ally, Vector2(700, 800))
	var grunt = World.spawn_unit("or_grunt", enemy, Vector2(740, 800))
	await frames(2)
	footman.issue_attack(grunt)
	grunt.issue_attack(footman)
	eq(footman.state, footman.State.ATTACK, "下令后是攻击状态")
	var start := GameClock.now
	await wait_until(func() -> bool: return footman.dead or grunt.dead, 80 * 60)
	var elapsed := GameClock.now - start
	# 兽人步兵（200 金 / 700 血）打步兵（135 金 / 420 血）：
	# 兽人步兵每 1.6 秒打 18~21，步兵约 39 秒死；步兵每 1.35 秒打 12~13，兽人步兵要 80 秒才死
	ok(footman.dead, "更贵更硬的兽人步兵赢了")
	ok(not grunt.dead, "兽人步兵活着")
	ok(elapsed > 30.0 and elapsed < 55.0, "击杀用时接近 War3 的慢节奏（预计 39 秒），实际 %.1f 秒" % elapsed)
	ok(grunt.hp > 250.0, "赢家还剩不少血（实际 %.0f / 700）" % grunt.hp)
	eq(World.alive_units_of(ally).size(), 0, "输的一方从世界注销")
	await frames(3)
	ok(grunt.is_idle() or grunt.state == grunt.State.RETURN, "打完后不再处于攻击状态")


func test_ranged_unit_uses_projectile() -> void:
	var rifleman = World.spawn_unit("hu_rifleman", ally, Vector2(500, 800))
	# 靶子用敌方农民：它不会反击，也不会走动
	var target = World.spawn_unit("hu_peasant", enemy, Vector2(700, 800))
	await frames(2)
	var spawn_pos: Vector2 = rifleman.global_position
	rifleman.issue_attack(target)
	await frames(3)
	ok(_has_projectile_in_flight(), "远程攻击发射弹道")
	near(target.hp, target.max_hp(), 0.001, "弹道还在飞，目标暂时没掉血")
	ok(rifleman.global_position.distance_to(spawn_pos) < 1.0, "目标在射程内，远程单位站着不动")
	await wait_until(func() -> bool: return target.hp < target.max_hp(), 60)
	var first_hit: float = target.max_hp() - target.hp
	# 穿刺打中甲（农民 0 护甲）是 75%：18~24 的伤害变成 13.5~18
	ok(first_hit >= 18.0 * 0.75 and first_hit <= 24.0 * 0.75, "第一发伤害在 18~24 再乘克制倍率，实际 %.1f" % first_hit)
	var start := GameClock.now
	await wait_until(func() -> bool: return target.dead, 60 * 60)
	var elapsed := GameClock.now - start
	ok(target.dead, "远程单位最终打死目标")
	# 火枪手每 1.4 秒 21 点上下 x 75%，DPS 约 11，240 血的农民约 20 秒
	ok(elapsed > 12.0 and elapsed < 35.0, "击杀用时符合预期，实际 %.1f 秒" % elapsed)
	await frames(30)
	ok(not _has_projectile_in_flight(), "目标死后弹道消失")


func test_ranged_unit_walks_into_range() -> void:
	var rifleman = World.spawn_unit("hu_rifleman", ally, Vector2(300, 800))
	var target = World.spawn_unit("hu_peasant", enemy, Vector2(900, 800))
	await frames(2)
	rifleman.issue_attack(target)
	await wait_until(func() -> bool: return target.hp < target.max_hp(), 180)
	var dist: float = rifleman.global_position.distance_to(target.global_position)
	ok(dist <= 230.0 + 6.0, "走进 230 像素射程才开火，实际距离 %.0f" % dist)
	ok(dist > 170.0, "不会贴到敌人脸上，实际距离 %.0f" % dist)


func test_idle_unit_auto_acquires_and_returns() -> void:
	var footman = World.spawn_unit("hu_footman", ally, Vector2(600, 800))
	# 敌方农民不会反击，当靶子
	var victim = World.spawn_unit("hu_peasant", enemy, Vector2(750, 800))
	await frames(2)
	var guard: Vector2 = footman.global_position
	ok(footman.global_position.distance_to(victim.global_position) < 240.0, "测试前提：靶子在索敌范围内")
	await wait_until(func() -> bool: return footman.is_attacking(), 60)
	ok(footman.is_attacking(), "待命单位自动发现了索敌范围内的敌人")
	ok(footman.attack_target == victim, "目标是那个敌人")
	await wait_until(func() -> bool: return victim.dead, 40 * 60)
	ok(victim.dead, "把目标打死")
	await wait_until(func() -> bool: return footman.is_idle(), 12 * 60)
	ok(footman.global_position.distance_to(guard) < 24.0, "打完后回到站岗点，离 %.0f 像素" % footman.global_position.distance_to(guard))


func test_no_auto_acquire_beyond_range() -> void:
	var footman = World.spawn_unit("hu_footman", ally, Vector2(600, 800))
	var far_enemy = World.spawn_unit("hu_peasant", enemy, Vector2(900, 800))
	await frames(2)
	await seconds(2.0)
	ok(footman.is_idle(), "300 像素外的敌人不会触发攻击（索敌范围 240）")
	ok(footman.attack_target == null, "没有目标")
	ok(not far_enemy.dead, "远处的敌人没事")


func test_leash_brings_unit_back() -> void:
	var footman = World.spawn_unit("hu_footman", ally, Vector2(600, 800))
	var bait = World.spawn_unit("or_grunt", enemy, Vector2(600, 620))
	await frames(2)
	var guard: Vector2 = footman.global_position
	await wait_until(func() -> bool: return footman.is_attacking(), 60)
	ok(footman.is_attacking(), "先发现了 180 像素内的敌人")
	# 目标瞬间跑远（超出追击范围 320 像素）
	bait.global_position = Vector2(600, 100)
	await frames(3)
	ok(not footman.is_attacking(), "目标跑出追击范围后放弃")
	# 刚发现目标就放弃了，人还没离开站岗点，所以直接待命；已经追出去的才会先进入返回状态
	ok(footman.state == footman.State.RETURN or footman.is_idle(), "不再追击（返回或待命）")
	await wait_until(func() -> bool: return footman.is_idle(), 12 * 60)
	ok(footman.global_position.distance_to(guard) < 24.0, "回到站岗点，离 %.0f 像素" % footman.global_position.distance_to(guard))


func test_explicit_attack_has_no_leash() -> void:
	var footman = World.spawn_unit("hu_footman", ally, Vector2(600, 800))
	var victim = World.spawn_unit("hu_peasant", enemy, Vector2(1200, 800))
	await frames(2)
	footman.issue_attack(victim)
	await wait_until(func() -> bool: return victim.dead, 60 * 60)
	ok(victim.dead, "明确下令攻击时追多远都追（600 像素）")
	ok(footman.global_position.x > 1000.0, "单位跟着追了过去")
	await frames(3)
	ok(footman.is_idle(), "打完后原地待命，不回原位")


func test_attack_move_engages_then_continues() -> void:
	var footman = World.spawn_unit("hu_footman", ally, Vector2(300, 800))
	var victim = World.spawn_unit("hu_peasant", enemy, Vector2(700, 800))
	await frames(2)
	footman.issue_attack_move(Vector2(1300, 800))
	await wait_until(func() -> bool: return footman.is_attacking(), 15 * 60)
	ok(footman.is_attacking(), "攻击移动途中发现敌人，停下来打")
	ok(footman.global_position.x < 780.0, "在敌人跟前停下")
	await wait_until(func() -> bool: return victim.dead, 40 * 60)
	await wait_until(func() -> bool: return footman.is_idle(), 30 * 60)
	ok(footman.global_position.distance_to(Vector2(1300, 800)) < 30.0,
		"打完后继续走向原目的地，离 %.0f 像素" % footman.global_position.distance_to(Vector2(1300, 800)))


func test_hold_position_never_moves() -> void:
	var footman = World.spawn_unit("hu_footman", ally, Vector2(600, 800))
	await frames(2)
	var guard: Vector2 = footman.global_position
	footman.hold_position()
	var close = World.spawn_unit("hu_peasant", enemy, guard + Vector2(32, 0))
	var faraway = World.spawn_unit("hu_peasant", enemy, guard + Vector2(0, -200))
	await seconds(2.5)
	ok(footman.global_position.distance_to(guard) < 2.0, "驻守时原地不动")
	ok(close.hp < close.max_hp(), "驻守时打射程内的敌人")
	ok(faraway.hp == faraway.max_hp(), "驻守时不打射程外的敌人")
	eq(footman.state, footman.State.HOLD, "仍然是驻守状态")


func test_plain_move_ignores_enemies() -> void:
	var footman = World.spawn_unit("hu_footman", ally, Vector2(300, 800))
	var bystander = World.spawn_unit("hu_peasant", enemy, Vector2(800, 800))
	await frames(2)
	footman.issue_move(Vector2(1300, 800))
	await frames(10)
	eq(footman.state, footman.State.MOVE, "是普通移动")
	await wait_until(func() -> bool: return footman.is_idle(), 12 * 60)
	ok(footman.attack_target == null, "普通移动途中不主动攻击")
	ok(footman.global_position.distance_to(Vector2(1300, 800)) < 30.0, "径直走到目的地")
	ok(not bystander.dead, "路过的敌人没事")


func test_stop_cancels_attack() -> void:
	# 靶子放在索敌范围（240）之外：否则停下之后马上又会自动攻击它
	var footman = World.spawn_unit("hu_footman", ally, Vector2(600, 800))
	var victim = World.spawn_unit("hu_peasant", enemy, Vector2(1100, 800))
	await frames(2)
	footman.issue_attack(victim)
	await seconds(1.0)
	ok(footman.is_attacking(), "正在追击")
	var stop_pos: Vector2 = footman.global_position
	footman.stop()
	ok(footman.attack_target == null, "停止后目标清空")
	eq(footman.state, footman.State.IDLE, "停止后待命")
	await seconds(2.0)
	ok(footman.global_position.distance_to(stop_pos) < 2.0, "停止后不再移动")
	eq(victim.hp, victim.max_hp(), "停止后不再出手")


func test_tower_shoots_enemies_in_range() -> void:
	# 防御塔在 (320..384, 384..448)，中心 (352, 416)，射程 250
	var tower = World.spawn_building("hu_guard_tower", ally, Rect2i(10, 12, 2, 2), 1.0)
	var near_enemy = World.spawn_unit("or_grunt", enemy, Vector2(520, 416))
	var far_enemy = World.spawn_unit("or_grunt", enemy, Vector2(900, 416))
	await frames(2)
	ok(tower.is_constructed and tower.stats.is_tower, "测试前提：塔建好了")
	await seconds(4.0)
	ok(near_enemy.hp < near_enemy.max_hp(), "塔在打射程内的敌人")
	ok(far_enemy.hp == far_enemy.max_hp(), "射程外的敌人不挨打")
	await wait_until(func() -> bool: return near_enemy.dead, 90 * 60)
	ok(near_enemy.dead, "塔把射程内的敌人打死了")
	ok(far_enemy.hp == far_enemy.max_hp(), "另一个始终没挨打")


func test_destroyed_tower_stops_shooting() -> void:
	var tower = World.spawn_building("hu_guard_tower", ally, Rect2i(10, 12, 2, 2), 1.0)
	var raider = World.spawn_unit("or_grunt", enemy, Vector2(520, 416))
	await frames(2)
	tower.take_damage(999999.0, raider, "siege")
	ok(tower.dead, "塔被拆了")
	var late_enemy = World.spawn_unit("or_grunt", enemy, Vector2(400, 416))
	await seconds(3.0)
	ok(late_enemy.hp == late_enemy.max_hp(), "塔没了就不会再打人")
	eq(World.buildings_of(ally).size(), 0, "塔从建筑列表移除")


func test_units_attack_building() -> void:
	var farm = World.spawn_building("hu_farm", ally, Rect2i(20, 20, 2, 2), 1.0)
	var grunts: Array = []
	for i in 3:
		grunts.append(World.spawn_unit("or_grunt", enemy, Vector2(560 + i * 30, 560)))
	await frames(2)
	ok(World.nearest_hostile(grunts[0].global_position, 300.0, enemy) == farm, "附近没有敌方单位时，兽人的索敌找到友方建筑")
	ok(World.pick_hostile_at(Vector2(672, 672), 10.0, enemy) == farm, "点选也能点到建筑")
	# 农场被拆后节点会被释放，所以不把 farm 本身放进等待条件里（lambda 捕获的对象被释放会报错），
	# 改成用一个标志位
	var farm_gone := [false]
	listen(World.building_died, func(building, _killer) -> void:
		if building == farm:
			farm_gone[0] = true)
	var start := GameClock.now
	for g in grunts:
		g.issue_attack(farm)
	await wait_until(func() -> bool: return farm_gone[0], 120 * 60)
	ok(farm_gone[0], "三个兽人步兵把农场拆了")
	# 农场 500 血、城甲 5：普通攻击只打 70% x 77% = 54%，三人合计每秒约 20 点，25 秒左右
	var elapsed := GameClock.now - start
	ok(elapsed > 15.0 and elapsed < 60.0, "拆建筑用时合理，实际 %.1f 秒" % elapsed)
	for g in grunts:
		ok(g.global_position.distance_to(Vector2(672, 672)) > 40.0, "站在墙外打，没有钻进建筑里")
	# 建筑节点在帧末被释放。再跑几帧：攻击者手里还攥着它的引用，
	# _target_valid 必须先判断"对象还在不在"。写错的话引擎会报
	# "Invalid type in function '_target_valid' ... (previously freed)"，
	# 测试运行器会把引擎报错算成这个测试失败
	await frames(5)
	ok(not is_instance_valid(farm), "测试前提：农场的节点已经被释放")
	for g in grunts:
		ok(g.attack_target == null, "目标建筑没了之后，攻击者清空目标")
		ok(not g.is_attacking(), "不再攻击")


func test_small_battle_ends() -> void:
	# 8 步兵 + 2 火枪手 对 8 兽人步兵 + 2 猎头者，双方攻击移动到同一点
	var side_a: Array = []
	var side_b: Array = []
	for i in 8:
		side_a.append(World.spawn_unit("hu_footman", ally, Vector2(500 + (i % 4) * 30, 680 + (i / 4) * 30)))
		side_b.append(World.spawn_unit("or_grunt", enemy, Vector2(1100 + (i % 4) * 30, 680 + (i / 4) * 30)))
	for i in 2:
		side_a.append(World.spawn_unit("hu_rifleman", ally, Vector2(500 + i * 30, 760)))
		side_b.append(World.spawn_unit("or_headhunter", enemy, Vector2(1100 + i * 30, 760)))
	await frames(2)
	var start := GameClock.now
	for u in side_a:
		u.issue_attack_move(Vector2(800, 720))
	for u in side_b:
		u.issue_attack_move(Vector2(800, 720))
	var ended: bool = await wait_until(func() -> bool:
		return World.alive_units_of(ally).is_empty() or World.alive_units_of(enemy).is_empty(), 180 * 60)
	var elapsed := GameClock.now - start
	var left_a := World.alive_units_of(ally).size()
	var left_b := World.alive_units_of(enemy).size()
	ok(ended, "两军相遇后 3 分钟内分出胜负")
	ok(left_a == 0 or left_b == 0, "有一方被全歼（友方剩 %d，敌方剩 %d）" % [left_a, left_b])
	print("      （会战：用时 %.0f 秒，友方剩 %d，敌方剩 %d）" % [elapsed, left_a, left_b])
	# 没人一直卡住：幸存者最终都待命，且都不在障碍里
	var settled: bool = await wait_until(func() -> bool:
		for u in World.units:
			if not u.is_idle():
				return false
		return true, 30 * 60)
	ok(settled, "战斗结束后幸存者都回到待命")
	for u in World.units:
		ok(not PathGrid.is_solid_at(u.global_position), "没有单位卡在障碍里")
```


##### `tests/run_tests.gd`（修改，整文件替换，30 行）

```gdscript
extends SceneTree
## 无头测试入口。在工程根目录运行：
##   godot --headless --fixed-fps 60 --path . --script res://tests/run_tests.gd
## 只跑某一步的测试（路径里含 pr2 的文件）：
##   godot --headless --fixed-fps 60 --path . --script res://tests/run_tests.gd -- pr2
## 退出码：0 = 全部通过，1 = 有失败。
## "失败"包括两种：断言没过，或者测试期间引擎报了错（SCRIPT ERROR / ERROR）。
## 引擎报错本身不会改变退出码，所以这里装了一个日志记录器把它抓出来。

const ErrorLogger := preload("res://tests/support/error_logger.gd")


func _initialize() -> void:
	_run()


func _run() -> void:
	# 物理世界在第一帧之后才建立，之前调用 move_and_slide 会报 "get_space() is null"
	await process_frame
	var filter := ""
	for arg in OS.get_cmdline_user_args():
		if not arg.begins_with("--"):
			filter = arg
	var logger := ErrorLogger.new()
	OS.add_logger(logger)
	var runner := preload("res://tests/support/test_runner.gd").new(self)
	runner.logger = logger
	var passed: bool = await runner.run_dir("res://tests/cases", filter)
	OS.remove_logger(logger)
	quit(0 if passed else 1)
```


##### `tests/support/test_runner.gd`（修改，整文件替换，76 行）

```gdscript
extends RefCounted
## 测试运行器：找出某目录下所有 test_*.gd，运行其中每个 test_ 开头的方法。
## filter 不为空时，只跑路径里包含该字符串的文件（例如 "pr2" 只跑 PR2 的测试）。

var tree: SceneTree
var ran: int = 0
var total_checks: int = 0
var total_failures: int = 0
var logger = null    # tests/support/error_logger.gd 的实例（可以不设）。设了之后，测试期间引擎报的错也算这个测试失败


func _init(t: SceneTree) -> void:
	tree = t


## 返回 true = 全部通过。一个测试都没运行也算失败（说明测试文件没加载上）
func run_dir(dir_path: String, filter: String = "") -> bool:
	var files: Array[String] = []
	_collect(dir_path, files)
	files.sort()
	var started_ms := Time.get_ticks_msec()
	for path in files:
		if filter != "" and not path.contains(filter):
			continue
		await _run_file(path)
	var elapsed := Time.get_ticks_msec() - started_ms
	print("== 测试结束：运行 %d 个，检查 %d 次，失败 %d 次，耗时 %.1f 秒 ==" % [ran, total_checks, total_failures, elapsed / 1000.0])
	return total_failures == 0 and ran > 0


func _run_file(path: String) -> void:
	var script: GDScript = load(path)
	# 有语法错误的脚本 load() 也能拿到对象，但一个测试方法都列不出来。所以两者都查
	if script == null or not script.can_instantiate():
		total_failures += 1
		print("加载失败（先用 tests/check_scripts.gd 看是哪一行）: %s" % path)
		return
	print(path.get_file())
	for method in script.get_script_method_list():
		var method_name := String(method["name"])
		if not method_name.begins_with("test_"):
			continue
		var case = script.new()
		case.tree = tree
		case.case_name = method_name
		case.setup()
		var errors_before: int = logger.errors.size() if logger != null else 0
		await case.call(method_name)
		case.teardown()
		ran += 1
		# 引擎报错不会让断言失败，这里手动把它算成失败，否则"带病"的代码也能全绿通过
		if logger != null and logger.errors.size() > errors_before:
			var new_errors: int = logger.errors.size() - errors_before
			case.failures.append("测试期间引擎报了 %d 个错，第一个：%s" % [new_errors, logger.errors[errors_before]])
		total_checks += case.checks
		total_failures += case.failures.size()
		if not case.failures.is_empty():
			for failure in case.failures:
				print("  失败 %s: %s" % [method_name, failure])


func _collect(dir_path: String, out: Array[String]) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		var full := dir_path.path_join(entry)
		if dir.current_is_dir():
			if not entry.begins_with("."):
				_collect(full, out)
		elif entry.begins_with("test_") and entry.ends_with(".gd"):
			out.append(full)
		entry = dir.get_next()
	dir.list_dir_end()
```


## 6. 操作步骤

1. 先做 4.0：替换 `scripts/systems/ground.gd`，新建 `tools/screenshot.gd`，**跑一次导入**（新增了脚本）。
2. 按第 3 节新建或替换剩下的文件。
3. `tools\verify.bat`。
4. 跑 12 分钟模拟：`"E:\godot\tools\godot461\Godot_v4.6.1-stable_win64_console.exe" --headless --fixed-fps 60 --path . res://scenes/dev/sim_ai_vs_ai.tscn -- --minutes=12`
5. 用 4.0 的两条截图命令各存一张图，打开看（见 7.2）。
6. 带窗口运行主场景试信号：`"E:\godot\tools\godot461\Godot_v4.6.1-stable_win64_console.exe" --path .`

## 7. 验证

### 7.1 自动验证

`tools\verify.bat`：

```
== 脚本检查：43 个文件，0 个失败 ==
...
test_army_brain.gd
...
== 测试结束：运行 89 个，检查 1203 次，失败 0 次，耗时 x.x 秒 ==
[verify] ALL PASSED
```

测试覆盖了什么：

| 文件 | 测什么 |
|---|---|
| `test_army_brain.gd`（16 项） | 一开始是集结、状态文字；闲着的兵被叫回集结点；5 个兵不动、第 6 个到了就进攻敌方主基地、6 个兵都动起来；基地 700 像素内来了敌人转防守、防守点跟着入侵者、打死了再守几秒回集结；进攻信号兵够就执行并回话、兵不够回"兵力不足"；防守信号守 20 秒；4 秒冷却；敌方不理会玩家的信号；损失过大撤退、幸存者往回走、回集结；撤退后 12 秒内不再进攻、过了再进攻；英雄在部队旁边 4 个兵就进攻、英雄自己不被指挥；主基地没了打剩下的建筑、没建筑了没目标；信号点清空后转向敌方基地；二本后门槛变 10；信号标记的颜色和 1.4 秒消失 |
| `test_combat.gd`（PR3 的，加了一段） | 农场节点被释放之后再跑几帧：攻击者清空目标，引擎不报错。这一段就是 4.6 那个修改的回归测试 |

12 分钟模拟的预期：`SIM RESULT: PASS`，25 行"通过"。PR4 之后双方会真的打起来，时间线变成这样：

```
[SIM 4:00] human ... 兵5 T1   军队 进攻5 人 -> (2240, 448)
[SIM 4:00] orc ... 兵4 T1   军队 防守4 人 @ (1700, 720)
[SIM 8:00] human ... 兵2 T2   军队 撤退2 人
[SIM 10:00] human ... 兵10 T2   军队 进攻10 人 -> (2240, 448)
[SIM 10:00] orc ... 兵10 T2   军队 进攻10 人 -> (320, 1472)
[SIM 12:00] human ... 农10 兵3 T2   军队 防守3 人 @ (809, 1382)
```

结尾的交战统计：`友方进攻 2 次、敌方进攻 1 次；共死亡 51 个单位；最大一场交战 8 个单位死亡`。升二本：友方约 5.9 分钟，敌方约 5.3 分钟。全程 23 到 30 秒。

看时间线的方法：友方 4 分钟凑够兵就去打右上角的敌方基地（目标 `(2240, 448)` 就是敌方主基地），敌方回防；打到 8 分钟友方只剩 2 个人，撤退；双方各自集结到二本门槛 10 个，10 分钟同时出击，于是友方基地门口打起来。坐标就是地图上的像素位置，左下是友方（大厅在 `(320, 1472)` 附近），右上是敌方。

### 7.2 需要人眼确认

先用截图工具存两张图打开看：

- [ ] `--seconds=3` 的那张：绿色地面上**能看到东西**——左下蓝色的人族主基地和一栋农场、一栋兵营，农民在走动，中间偏右有大法师（脚下绿色选中圈）。左上角三行调试文字，后两行是 `human 金… 农… 兵… T1   军队 集结0 人` 和 `orc …`。这就是 4.0 修好了的样子；如果还是只有绿色和几个灰色方块，说明 `ground.gd` 没替换。
- [ ] `--seconds=30 --at=1280,960 --zoom=0.5` 的那张：整张地图。左下友方基地、右上敌方基地各有三四栋建筑，农民在金矿和树之间走。中部的灰色岩石两边是空的（兵还没造出来）。

再带窗口运行主场景，等友方造出四五个兵（真实速度要 3 分钟左右，看左上角文字里"兵"后面的数字）：

- [ ] 镜头移到友方集结点（大厅右上方，约 `(900, 1150)`）：兵站在集结点周围的几圈站位上，不是挤成一团。
- [ ] `Alt + 左键` 点地图上一点：地上出现绿色的扩散圈，一秒多后消失；左上角出现"友军：收到，N 个兵赶往进攻点"或"友军：兵力不足（N 个），先集结"，5 秒后消失。兵够的话它们朝那个点走。
- [ ] `Alt + 右键` 点另一处：红色的扩散圈，提示"友军：马上回防"，兵往那里走。
- [ ] 紧接着再发一次：没有反应（4 秒冷却）。
- [ ] 关闭窗口时控制台没有报错。

## 8. 验收清单

- [ ] 4.0 做了：`ground.gd` 已替换，截图里能看到单位和建筑
- [ ] `tools\verify.bat` 输出 `ALL PASSED`，43 / 89 / 1203 三个数字对上
- [ ] 模拟输出 `SIM RESULT: PASS`，25 行"通过"，交战统计和 7.1 一致
- [ ] 两份输出里都没有 `SCRIPT ERROR` 或 `ERROR:` 开头的行
- [ ] 7.2 的七条都确认过
- [ ] `tools\verify.bat pr4` 能只跑 PR4 的测试

## 9. 易错点

1. **军队大脑要先 `configure()` 再 `add_child()`。** `_ready()` 里要读 `player.tier` 决定进攻门槛，先加进场景树再设 `player` 的话，那一刻 `player` 还是 null。
2. **从返回 `Variant` 的函数取值不能用 `:=` 推断类型。** `_enemy_base_point()` 可能返回 `Vector2` 也可能返回 `null`，写 `var target := _enemy_base_point()` 报 `Cannot infer the type`。GDScript 没有 `Vector2?` 这种写法，要不标类型、要写成 `var target = …`。
3. **等待条件里不要放会死的单位。** 撤退测试里等"进攻的人都死了"，lambda 捕获了单位本身，单位被释放后报 `Lambda capture … was freed`。改成数活人，查状态前先 `is_instance_valid`。
4. **测试里把靶子放在会自动索敌的友军步兵旁边**，步兵会替你把靶子打死，测的就不是你要测的东西。靶子用农民，或者把双方隔开 240 像素以上。
5. **`eq()` 只接受三个参数**（实际、期望、说明）。多传一个不会报编译错误，但说明文字会变成一串别的东西。
6. **函数不能重载，`pass` 这类关键字不能当变量名，子类不能重复声明父类已有的成员**（常量也不行）。报错分别是 `The function signature doesn't match the parent`、`Expected variable name`、`The member "X" already exists in parent class`。
7. **带类型的参数别接收可能已经被释放的对象**，见 4.6。写接口时，"目标""来源"这类参数一律不标类型。
8. **截图命令加了 `--headless`**：没有画面，存下来是黑图或空的。这个命令必须带窗口跑。
9. **模拟一直不结束**：多半是 `sim_ai_vs_ai.gd` 有解析错误。场景的脚本没加载上，场景就没了脚本、不会自己退出。先跑 `tests\check_scripts.gd`，或者给命令加超时。
10. **格式化字符串里的 `%`**（比如"35%"）要写成 `%%`，否则报 `unsupported format character`。
