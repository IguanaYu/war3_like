# PR1 地图与寻路

> 状态：规格就绪，待执行。规模：中。前置：PR0 已完成并回写 `PROGRESS.md`。

## 1. 目标与边界

让"单位"出现，并且**走得动、不卡死**。做完后：

- 工程里有了单位基类 `Unit`：寻路跟随、单位间避让、卡住处理、指令状态机。
- 寻路网格 `PathGrid` 能算出绕开障碍的路径。
- 主场景里有一个可以指挥的大法师（右键移动），有镜头（平移、缩放、回英雄）。
- `tools\verify.bat`：25 个脚本，26 项测试，409 次检查全过。

**这个 PR 里单位还不会打架。** 攻击移动和普通移动暂时没区别，驻守也只是站着。战斗在 PR3。单位此时也没有出生、死亡、采集。

## 2. 前置与必读

- `docs/plans/00_实施总纲.md` 第 9 节（编码规范）和第 10 节（工作流程）。
- PR0 的回执。
- 回头看一眼 `scripts/core/path_grid.gd`（PR0 已有，这个 PR 会改一处）。

## 3. 文件清单

新建：

- `scripts/systems/game_camera.gd`
- `scripts/systems/hero_command.gd`
- `scripts/units/unit.gd`
- `scripts/units/unit_overlay.gd`
- `scenes/units/unit.tscn`
- `tests/cases/pr1/test_path_grid.gd`
- `tests/cases/pr1/test_unit_movement.gd`

修改（整文件替换）：

- `scripts/core/path_grid.gd`
- `scripts/core/world.gd`
- `scripts/systems/ground.gd`
- `scripts/systems/main.gd`
- `scenes/main.tscn`
- `tests/cases/pr0/test_data_and_core.gd`

## 4. 设计

### 4.1 单位的节点结构

`scenes/units/unit.tscn`：

```
Unit (CharacterBody2D)   collision_layer = 2，collision_mask = 15，motion_mode = Floating
├─ CollisionShape2D     圆形，半径 12
├─ Body (Sprite2D)      单位贴图，底边对齐原点（原点在脚底）
└─ Overlay (Node2D)     影子、选中圈、血条；没有贴图时画一个阵营色圆点
```

生成单位一律用 `World.spawn_unit(key, 势力, 位置)`。它会按数据里的碰撞半径给每个单位建一份碰撞形状，把出生点挪到最近的空位。**不要直接 `instantiate()` 场景。**

### 4.2 指令与状态

| 指令 | 函数 | 行为 |
|---|---|---|
| 移动 | `issue_move(目标点)` | 走过去，途中不理任何事 |
| 攻击移动 | `issue_attack_move(目标点)` | 这个 PR 里和移动一样；PR3 起沿途见敌就打 |
| 停止 | `stop()` | 立刻停下，原地成为新的站岗点 |
| 驻守 | `hold_position()` | 原地不动（PR3 起会打射程内的敌人） |

状态存在 `state` 里，取值 `State.IDLE / MOVE / ATTACK_MOVE / RETURN / HOLD`（`ATTACK`、`DEAD` 在 PR3 用）。`is_idle()`、`is_moving()` 是给外部查询用的。

### 4.3 移动是怎么不卡死的

这是这个 PR 最重要的部分，四层：

1. **全局路径**：`PathGrid.find_path(起点, 终点)` 用 A* 算出绕开静态障碍的路径，再做"拉绳"（能直线看到的最远点之前的中间点删掉）。单位之间不进网格。
2. **单位之间的分离**：`_steer()` 给前进方向加一个背离 nearby 单位的分量。两个单位迎面走来时，各自往自己的右手边偏一点，自然错开。
3. **物理碰撞**：单位之间是实体，不会重叠。
4. **卡住处理**（`_check_stuck`）：每 0.5 秒采样一次位置，和大约 1 秒前的位置比。1 秒内没走出 12 像素就算卡住，于是：
   - 立刻重算路径；
   - 随机往一侧偏一下，同时**短暂关闭单位和单位之间的碰撞**（0.3 秒），从人堆里穿出去；
   - 如果离目的地已经不到 28 像素，只是挤不进去，算作到达；
   - 卡了 3 秒以上：不直接放弃，原地等 1 秒再试，最多试 4 次；还不行才放弃这次移动。

另外两条：

- **出生找空位**（`World.find_free_spot`）：出生点被占或落在障碍里时，由近到远找一个不压着别人的位置。同一帧里连续生成多个单位也能各自错开。
- **待命时微调**（`_separate_if_overlapping`，每 6 帧一次）：和别人重叠就挪开；有人朝自己走来就侧身让路；没人挤但偏离了站岗点就走回去。没有第三条的话，到达目标的单位会被路过的队友一点点推出 50 到 100 像素。

几个参数都在 `data/constants.json` 的 `unit` 里（`repath_interval`、`give_up_seconds`、`separation_radius`、`separation_weight`），另外几个写在 `unit.gd` 顶部当常量。

### 4.4 寻路网格的一处修改

`PathGrid.setup()` 现在会先 `fill_solid_region(..., false)` 清空全部障碍标记，再封边框。原因是 `AStarGrid2D.update()` **不会**清掉上一次的障碍。测试之间、重开关卡时都会调 `setup()`，不清的话旧障碍会留着。PR1 的测试会检查这一点。

### 4.5 镜头和英雄指令

- `scripts/systems/game_camera.gd` 挂在 `Camera2D` 上，自己处理输入：方向键平移、鼠标贴屏幕边缘滚动、中键拖拽、滚轮缩放（0.5 到 2.0 倍）、不跑出地图。`jump_to(位置)` 给"空格回英雄"和小地图用。
- `scripts/systems/hero_command.gd` 把输入翻译成英雄的指令。调用 `bind_hero(英雄)` 之后英雄一直处于选中状态（脚下有绿色圈）。玩家只控英雄，所以没有框选和编队。

### 4.6 主场景

```
Main (Node2D, main.gd)
├─ Ground (ground.gd)      绿色地面；棕色方块是障碍格；按 G 显示网格
├─ Camera2D                game_camera.gd
└─ HeroCommand             hero_command.gd
```

`main.gd` 里放了几块**开发用的障碍**（只是一些被标成障碍的格子，没有贴图）：`x = 25` 那一列是一堵竖墙，上下各留了一行缺口；左下和右侧各有一条矮墙。它们是用来试绕路的，PR2 会被真正的地图替换。

## 5. 代码

#### 新建的文件

共 7 个，全部原样录入：

- `scripts/systems/game_camera.gd`
- `scripts/systems/hero_command.gd`
- `scripts/units/unit.gd`
- `scripts/units/unit_overlay.gd`
- `scenes/units/unit.tscn`
- `tests/cases/pr1/test_path_grid.gd`
- `tests/cases/pr1/test_unit_movement.gd`


##### `scripts/systems/game_camera.gd`（新建，92 行）

```gdscript
extends Camera2D
## 镜头：方向键平移、屏幕边缘滚动、中键拖拽、滚轮缩放、不跑出地图。
## 做法沿用旧工程 godot_rts_start 的 scripts/systems/game_camera.gd，
## 改成直接挂在 Camera2D 上、自己处理输入，不再依赖 main.gd 每帧调用。

@export var camera_speed: float = 700.0       # 每秒移动的像素（按 zoom = 1 算）
@export var edge_margin: float = 24.0         # 鼠标离屏幕边缘多少像素开始滚动
@export var enable_edge_scroll: bool = true
@export var zoom_step: float = 0.15
@export var min_zoom: float = 0.5
@export var max_zoom: float = 2.0
@export var bottom_ui_px: float = 0.0         # 底部 HUD 条高度（PR7 设成实际值），镜头要避开它

var _dragging := false
var _drag_start_mouse := Vector2.ZERO
var _drag_start_cam := Vector2.ZERO


func _ready() -> void:
	make_current()


func _process(delta: float) -> void:
	var dir := Vector2.ZERO
	if Input.is_action_pressed("camera_left"):
		dir.x -= 1.0
	if Input.is_action_pressed("camera_right"):
		dir.x += 1.0
	if Input.is_action_pressed("camera_up"):
		dir.y -= 1.0
	if Input.is_action_pressed("camera_down"):
		dir.y += 1.0
	# 边缘滚动：鼠标必须在窗口内才算
	if enable_edge_scroll and not _dragging:
		var mouse := get_viewport().get_mouse_position()
		var size := get_viewport().get_visible_rect().size
		if mouse.x >= 0.0 and mouse.y >= 0.0 and mouse.x <= size.x and mouse.y <= size.y:
			if mouse.x < edge_margin:
				dir.x -= 1.0
			elif mouse.x > size.x - edge_margin:
				dir.x += 1.0
			if mouse.y < edge_margin:
				dir.y -= 1.0
			elif mouse.y > size.y - edge_margin:
				dir.y += 1.0
	if dir != Vector2.ZERO:
		position += dir.normalized() * camera_speed * delta / zoom.x
	if _dragging:
		position = _drag_start_cam - (get_viewport().get_mouse_position() - _drag_start_mouse) / zoom.x
	_clamp_to_map()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("camera_drag"):
		_dragging = true
		_drag_start_mouse = get_viewport().get_mouse_position()
		_drag_start_cam = position
	elif event.is_action_released("camera_drag"):
		_dragging = false
	elif event.is_action_pressed("zoom_in"):
		_set_zoom(zoom.x + zoom_step)
	elif event.is_action_pressed("zoom_out"):
		_set_zoom(zoom.x - zoom_step)


## 镜头直接跳到某点（空格回英雄、小地图点击）
func jump_to(world_pos: Vector2) -> void:
	position = world_pos
	_clamp_to_map()


func _set_zoom(value: float) -> void:
	var z := clampf(value, min_zoom, max_zoom)
	zoom = Vector2(z, z)
	_clamp_to_map()


## 不让镜头跑出地图；地图比屏幕还小时居中。底部 HUD 条要算进去
func _clamp_to_map() -> void:
	var bounds := World.map_rect
	var half := get_viewport().get_visible_rect().size * 0.5 / zoom.x
	var min_pos := bounds.position + half
	var max_pos := bounds.end - half
	# 镜头往下多走 bottom_ui_px / zoom，地图底边才会抬到 HUD 条上方
	max_pos.y += bottom_ui_px / zoom.x
	if min_pos.x > max_pos.x:
		min_pos.x = bounds.get_center().x
		max_pos.x = min_pos.x
	if min_pos.y > max_pos.y:
		min_pos.y = bounds.get_center().y + bottom_ui_px / zoom.x * 0.5
		max_pos.y = min_pos.y
	position = position.clamp(min_pos, max_pos)
```


##### `scripts/systems/hero_command.gd`（新建，44 行）

```gdscript
extends Node
## 英雄指令：把鼠标和快捷键翻译成英雄的命令。
## 玩家只控英雄，所以不需要框选和编队。
##   右键        = 移动；点到敌人身上 = 攻击它（PR3）
##   A 再左键    = 攻击移动（再按一次 A 取消）
##   S / H       = 停止 / 驻守
##   空格 / F1   = 镜头回到英雄

const UnitScript := preload("res://scripts/units/unit.gd")

var hero: UnitScript
var _pending_attack_move := false


## 关卡生成英雄后调用。英雄始终处于选中状态
func bind_hero(unit: UnitScript) -> void:
	hero = unit
	hero.is_selected = true


func _unhandled_input(event: InputEvent) -> void:
	if hero == null or not is_instance_valid(hero) or hero.dead:
		return
	if event.is_action_pressed("cmd_move"):
		# PR3 会在这里先判断点到的是不是敌人
		hero.issue_move(hero.get_global_mouse_position())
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


## 是否正等着玩家点一个攻击移动的目标点（镜头 / 鼠标样式会用到）
func is_aiming_attack_move() -> bool:
	return _pending_attack_move
```


##### `scripts/units/unit.gd`（新建，404 行）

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
	World.register_unit(self)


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


##### `scripts/units/unit_overlay.gd`（新建，46 行）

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
	# 血条：选中或受伤时显示
	if unit.hp < unit.max_hp() - 0.01 or unit.is_selected:
		var ratio: float = clampf(unit.hp / unit.max_hp(), 0.0, 1.0)
		var top: float = -unit.sprite_height() - 9.0
		draw_rect(Rect2(-BAR_W * 0.5, top, BAR_W, BAR_H), Color(0, 0, 0, 0.75))
		var fill := Color(0.2, 0.9, 0.25) if ratio > 0.35 else Color(0.95, 0.2, 0.15)
		draw_rect(Rect2(-BAR_W * 0.5 + 1.0, top + 1.0, (BAR_W - 2.0) * ratio, BAR_H - 2.0), fill)
```


##### `scenes/units/unit.tscn`（新建，21 行）

```ini
[gd_scene load_steps=4 format=3]

[ext_resource type="Script" path="res://scripts/units/unit.gd" id="1"]
[ext_resource type="Script" path="res://scripts/units/unit_overlay.gd" id="2"]

[sub_resource type="CircleShape2D" id="CircleShape2D_unit"]
radius = 12.0

[node name="Unit" type="CharacterBody2D"]
collision_layer = 2
collision_mask = 15
motion_mode = 1
script = ExtResource("1")

[node name="CollisionShape2D" type="CollisionShape2D" parent="."]
shape = SubResource("CircleShape2D_unit")

[node name="Body" type="Sprite2D" parent="."]

[node name="Overlay" type="Node2D" parent="."]
script = ExtResource("2")
```


##### `tests/cases/pr1/test_path_grid.gd`（新建，97 行）

```gdscript
extends "res://tests/support/test_case.gd"
## PR1 验收（寻路）：网格尺寸与边框、坐标换算、直线路径、绕墙、不连通、
## 起点 / 终点在障碍里、最近空闲格、带外扩的矩形空闲判断。

const MAP := Rect2(0, 0, 1600, 1200)


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)


func test_grid_size_and_border() -> void:
	eq(PathGrid.cols, 50, "1600 / 32 = 50 列")
	eq(PathGrid.rows, 38, "1200 / 32 向上取整 = 38 行")
	ok(PathGrid.is_solid(Vector2i(0, 0)), "左上角边框格是障碍")
	ok(PathGrid.is_solid(Vector2i(49, 37)), "右下角边框格是障碍")
	ok(not PathGrid.is_solid(Vector2i(25, 19)), "地图中间是通的")


func test_coordinate_conversion() -> void:
	eq(PathGrid.to_cell(Vector2(16.5, 80.2)), Vector2i(0, 2), "世界坐标转格子（向下取整）")
	eq(PathGrid.cell_center(Vector2i(3, 4)), Vector2(112, 144), "格子中心 = 格子号 x 32 + 16")
	eq(PathGrid.cells_to_rect(Rect2i(2, 3, 4, 2)), Rect2(64, 96, 128, 64), "格子矩形转世界矩形")


func test_straight_path() -> void:
	var target := Vector2(700, 100)
	var path := PathGrid.find_path(Vector2(100, 100), target)
	ok(not path.is_empty(), "开阔地有路")
	eq(path[path.size() - 1], target, "终点是目标点本身")
	ok(path.size() <= 2, "直线路径经过拉绳只剩 1~2 个点，实际 %d" % path.size())
	for p in path:
		ok(not PathGrid.is_solid_at(p), "路径点不落在障碍里")


func test_path_goes_around_wall() -> void:
	# x = 25 这一列从顶边一直到 y = 32 都是墙，只能从下面的缺口（y = 33 起）绕
	PathGrid.set_rect_solid(Rect2i(25, 0, 1, 33), true)
	var from := Vector2(400, 300)
	var to := Vector2(900, 300)
	var path := PathGrid.find_path(from, to)
	ok(not path.is_empty(), "有路")
	eq(path[path.size() - 1], to, "终点正确")
	var lowest := 0.0
	var previous := from
	for p in path:
		ok(not PathGrid.is_solid_at(p), "路径点不落在障碍里")
		lowest = maxf(lowest, p.y)
		# 相邻路径点之间每 8 像素采样一次，确认没有穿墙
		var steps := int(previous.distance_to(p) / 8.0) + 1
		for i in range(steps + 1):
			ok(not PathGrid.is_solid_at(previous.lerp(p, float(i) / float(steps))), "路径线段没有穿墙")
		previous = p
	ok(lowest >= 33.0 * 32.0, "从墙下方缺口绕过去，最低点 y = %.0f" % lowest)
	ok(path.size() <= 5, "拉绳后路径点不多，实际 %d" % path.size())


func test_unreachable_is_empty() -> void:
	# 把 (10, 10) 四周围死
	PathGrid.set_rect_solid(Rect2i(9, 9, 3, 3), true)
	PathGrid.set_solid(Vector2i(10, 10), false)
	var path := PathGrid.find_path(Vector2(800, 800), PathGrid.cell_center(Vector2i(10, 10)))
	ok(path.is_empty(), "被围死的点返回空路径")
	ok(not PathGrid.has_path(Vector2(800, 800), PathGrid.cell_center(Vector2i(10, 10))), "has_path 返回 false")


func test_start_in_solid_snaps_out() -> void:
	PathGrid.set_rect_solid(Rect2i(20, 20, 3, 3), true)
	var start := PathGrid.cell_center(Vector2i(21, 21))
	var path := PathGrid.find_path(start, Vector2(600, 600))
	ok(not path.is_empty(), "起点在障碍里也能找到路（先挪到最近空闲格）")
	if not path.is_empty():
		ok(not PathGrid.is_solid_at(path[0]), "第一个路径点在障碍外")


func test_end_in_solid_snaps_out() -> void:
	PathGrid.set_rect_solid(Rect2i(20, 20, 3, 3), true)
	var path := PathGrid.find_path(Vector2(600, 600), PathGrid.cell_center(Vector2i(21, 21)))
	ok(not path.is_empty(), "终点在障碍里时挪到旁边")
	ok(not path.is_empty() and not PathGrid.is_solid_at(path[path.size() - 1]), "最终点在空闲格里")


func test_nearest_free_cell() -> void:
	PathGrid.set_rect_solid(Rect2i(10, 10, 3, 3), true)
	var c := PathGrid.nearest_free_cell(Vector2i(11, 11))
	ok(not PathGrid.is_solid(c), "找到的是空闲格")
	eq(maxi(absi(c.x - 11), absi(c.y - 11)), 2, "离中心最近的空闲格紧贴方块外一圈")
	eq(PathGrid.nearest_free_cell(Vector2i(30, 30)), Vector2i(30, 30), "本来就是空闲格时原样返回")


func test_is_rect_free_with_margin() -> void:
	PathGrid.set_rect_solid(Rect2i(10, 10, 2, 2), true)
	ok(not PathGrid.is_rect_free(Rect2i(9, 9, 2, 2)), "和障碍重叠时不空闲")
	ok(PathGrid.is_rect_free(Rect2i(8, 8, 2, 2)), "不重叠时空闲")
	ok(not PathGrid.is_rect_free(Rect2i(8, 8, 2, 2), 1), "外扩 1 格后碰到障碍")
	ok(PathGrid.is_rect_free(Rect2i(6, 6, 2, 2), 1), "离得远，外扩 1 格仍然空闲")
```


##### `tests/cases/pr1/test_unit_movement.gd`（新建，184 行）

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


## 等到 condition() 为 true 或超时。返回是否等到了
func _wait_until(condition: Callable, max_frames: int) -> bool:
	for i in max_frames:
		if condition.call():
			return true
		await frames(1)
	return condition.call()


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
	var arrived: bool = await _wait_until(func() -> bool: return u.is_idle(), 400)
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
	var all_idle: bool = await _wait_until(func() -> bool:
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
	var done: bool = await _wait_until(func() -> bool: return a.is_idle() and b.is_idle(), 480)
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
	var free: bool = await _wait_until(func() -> bool: return not PathGrid.is_solid_at(u.global_position), 120)
	ok(free, "2 秒内走出障碍格")
	var done: bool = await _wait_until(func() -> bool: return u.is_idle(), 600)
	ok(done and u.global_position.distance_to(Vector2(1200, 400)) < 12.0, "脱困后继续走到目标点")
```

#### 修改的文件

共 6 个，用下面的内容**整个替换**原文件（不要手工合并）：

- `scripts/core/path_grid.gd`
- `scripts/core/world.gd`
- `scripts/systems/ground.gd`
- `scripts/systems/main.gd`
- `scenes/main.tscn`
- `tests/cases/pr0/test_data_and_core.gd`


##### `scripts/core/path_grid.gd`（修改，整文件替换，152 行）

```gdscript
extends Node
## 寻路网格（autoload：PathGrid）。AStarGrid2D 的薄封装：32 像素一格，只记静态障碍
## （建筑、树、岩石、金矿、地图边框）。单位之间不进网格，靠碰撞体和局部避让解决。

const CELL := 32

var _astar := AStarGrid2D.new()
var cols := 0
var rows := 0
var rect := Rect2()            # 地图像素范围，原点固定 (0, 0)


func _ready() -> void:
	_astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	_astar.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	_astar.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE


## 建立空网格并封一圈 1 格宽的边框。关卡开始时调用一次。
## 注意 AStarGrid2D.update() 不会清掉上一次的障碍标记，必须显式清空，
## 否则重开关卡或测试之间会残留旧的障碍。
func setup(map_rect: Rect2) -> void:
	rect = Rect2(Vector2.ZERO, map_rect.size)
	cols = int(ceil(rect.size.x / CELL))
	rows = int(ceil(rect.size.y / CELL))
	_astar.region = Rect2i(0, 0, cols, rows)
	_astar.cell_size = Vector2(CELL, CELL)
	_astar.update()
	_astar.fill_solid_region(Rect2i(0, 0, cols, rows), false)
	set_rect_solid(Rect2i(0, 0, cols, 1), true)
	set_rect_solid(Rect2i(0, rows - 1, cols, 1), true)
	set_rect_solid(Rect2i(0, 0, 1, rows), true)
	set_rect_solid(Rect2i(cols - 1, 0, 1, rows), true)


## 世界坐标 -> 格子
func to_cell(p: Vector2) -> Vector2i:
	return Vector2i(int(floor(p.x / CELL)), int(floor(p.y / CELL)))


## 格子 -> 该格中心的世界坐标
func cell_center(c: Vector2i) -> Vector2:
	return Vector2(c.x * CELL + CELL * 0.5, c.y * CELL + CELL * 0.5)


## 格子矩形 -> 世界矩形
func cells_to_rect(r: Rect2i) -> Rect2:
	return Rect2(r.position.x * CELL, r.position.y * CELL, r.size.x * CELL, r.size.y * CELL)


func in_bounds(c: Vector2i) -> bool:
	return c.x >= 0 and c.y >= 0 and c.x < cols and c.y < rows


func set_solid(c: Vector2i, solid: bool) -> void:
	if in_bounds(c):
		_astar.set_point_solid(c, solid)


func set_rect_solid(r: Rect2i, solid: bool) -> void:
	for x in range(r.position.x, r.end.x):
		for y in range(r.position.y, r.end.y):
			set_solid(Vector2i(x, y), solid)


func is_solid(c: Vector2i) -> bool:
	return not in_bounds(c) or _astar.is_point_solid(c)


func is_solid_at(p: Vector2) -> bool:
	return is_solid(to_cell(p))


## 一块格子矩形（可带外扩 margin 格）是否全部空闲。选址用
func is_rect_free(r: Rect2i, margin: int = 0) -> bool:
	var grown := r.grow(margin)
	for x in range(grown.position.x, grown.end.x):
		for y in range(grown.position.y, grown.end.y):
			if is_solid(Vector2i(x, y)):
				return false
	return true


## 离 c 最近的空闲格（由近到远一圈圈找）。找不到时原样返回 c
func nearest_free_cell(c: Vector2i, max_radius: int = 16) -> Vector2i:
	if not is_solid(c):
		return c
	for r in range(1, max_radius + 1):
		for x in range(c.x - r, c.x + r + 1):
			for y in [c.y - r, c.y + r]:
				if not is_solid(Vector2i(x, y)):
					return Vector2i(x, y)
		for y in range(c.y - r + 1, c.y + r):
			for x in [c.x - r, c.x + r]:
				if not is_solid(Vector2i(x, y)):
					return Vector2i(x, y)
	return c


## 求一条从 from 到 to 的世界坐标路径（不含起点）。
## 起点或终点落在障碍里时，会先挪到最近的空闲格。
## 两点之间不连通时返回空数组，调用方要自己兜底。
func find_path(from: Vector2, to: Vector2) -> PackedVector2Array:
	var from_cell := to_cell(from)
	var to_cell := to_cell(to)
	if is_solid(from_cell):
		from_cell = nearest_free_cell(from_cell)
	if is_solid(to_cell):
		to_cell = nearest_free_cell(to_cell)
	var ids := _astar.get_id_path(from_cell, to_cell)
	var points := PackedVector2Array()
	for id in ids:
		points.append(cell_center(id))
	if points.is_empty():
		return points
	# 终点所在格空闲时，把最后一个点换成真实目标，走位更自然
	if not is_solid(to_cell(to)):
		points[points.size() - 1] = to
	return _smooth(from, points)


func has_path(from: Vector2, to: Vector2) -> bool:
	return not find_path(from, to).is_empty()


## 拉绳：从锚点能直线看到的最远点之前的中间点都删掉。
## 每次最多向后看 12 个点，避免长路径上做 O(n²) 的视线检查。
func _smooth(from: Vector2, points: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	var anchor := from
	var i := 0
	while i < points.size():
		var far := i
		var last := mini(points.size() - 1, i + 12)
		for j in range(last, i - 1, -1):
			if _line_clear(anchor, points[j]):
				far = j
				break
		out.append(points[far])
		anchor = points[far]
		i = far + 1
	return out


## a 到 b 的直线是否不穿过障碍格（每半个格子采样一次）
func _line_clear(a: Vector2, b: Vector2) -> bool:
	var dist := a.distance_to(b)
	var steps := int(ceil(dist / (CELL * 0.5))) + 1
	for i in range(steps + 1):
		if is_solid_at(a.lerp(b, float(i) / float(steps))):
			return false
	return true
```


##### `scripts/core/world.gd`（修改，整文件替换，217 行）

```gdscript
extends Node
## 世界注册表（autoload：World）。所有势力，以及它们拥有的单位、建筑、资源点都登记在这里，
## 提供"谁和谁敌对""谁离谁最近"这类全局查询。生成 / 受伤 / 死亡的信号也从这里发出。
##
## 阵营：TEAM_ALLY = 友方（AI 队友 + 玩家英雄），TEAM_ENEMY = 敌方，TEAM_NEUTRAL = 野怪（见谁都打）。

signal unit_spawned(unit: Node)
signal unit_damaged(unit: Node, amount: float, source: Node)
signal unit_died(unit: Node, killer: Node)
signal building_spawned(building: Node)
signal building_completed(building: Node)
signal building_damaged(building: Node, amount: float, source: Node)
signal building_died(building: Node, killer: Node)

const UnitScript := preload("res://scripts/units/unit.gd")
const UNIT_SCENE := preload("res://scenes/units/unit.tscn")

const TEAM_ALLY := 0
const TEAM_ENEMY := 1
const TEAM_NEUTRAL := 2

var players: Array = []            # PlayerState
var units: Array = []              # 存活单位（含工人、英雄）
var buildings: Array = []          # 存活建筑（含建造中）
var resource_nodes: Array = []     # 金矿和树
var map_rect: Rect2 = Rect2(0, 0, 2560, 1920)
var unit_root: Node2D              # 所有单位挂在这下面（开了 y 排序，下面的挡住上面的）
var rng := RandomNumberGenerator.new()


func _ready() -> void:
	# 固定种子：同样的操作得到同样的随机结果，无头模拟才可复现
	rng.seed = 20261128
	unit_root = Node2D.new()
	unit_root.name = "UnitRoot"
	unit_root.y_sort_enabled = true
	add_child(unit_root)


## 清空整个世界。测试之间、重开关卡时调用。
## immediate = true 会立刻释放节点（只能在测试或关卡切换时用，不能在这些节点自己的回调里用）。
func reset(immediate: bool = true) -> void:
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
	# 清掉残留的节点（尸体等）
	for child in unit_root.get_children().duplicate():
		if is_instance_valid(child):
			if immediate:
				child.free()
			else:
				child.queue_free()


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

## 生成一个单位并登记。script_override 用来把基类换成工人 / 英雄脚本。
## pos 被别的单位占着或落在障碍里时，会挪到最近的空位。
func spawn_unit(stats_key: String, owner_player: PlayerState, pos: Vector2, script_override: GDScript = null) -> UnitScript:
	var unit: UnitScript = UNIT_SCENE.instantiate()
	if script_override != null:
		unit.set_script(script_override)
	unit.setup(stats_key, owner_player)
	unit.global_position = find_free_spot(pos, unit.stats.radius)
	unit_root.add_child(unit)
	return unit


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
# 登记（单位在 _ready 里登记，销毁时注销）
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
```


##### `scripts/systems/ground.gd`（修改，整文件替换，36 行）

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


##### `scripts/systems/main.gd`（修改，整文件替换，37 行）

```gdscript
extends Node2D
## 游戏场景根节点。
## PR1：世界 + 开发用障碍 + 可移动的英雄。按 G 切换网格显示。
## PR2 起在这里生成两个 AI 势力的基地；PR7 换成读关卡配置。

const HeroCommandScript := preload("res://scripts/systems/hero_command.gd")

## 开发用障碍（格子坐标），验证绕路用。PR2 换成真正的地图
const DEV_OBSTACLES: Array[Rect2i] = [
	Rect2i(25, 2, 1, 31),      # 中间一堵竖墙，下方留缺口
	Rect2i(6, 30, 8, 2),
	Rect2i(36, 12, 6, 2),
]

var hero

@onready var ground: Node2D = $Ground
@onready var camera: Camera2D = $Camera2D
@onready var hero_command: HeroCommandScript = $HeroCommand


func _ready() -> void:
	World.reset()
	PathGrid.setup(World.map_rect)
	for r in DEV_OBSTACLES:
		PathGrid.set_rect_solid(r, true)
	ground.map_rect = World.map_rect
	ground.queue_redraw()
	var ally := World.add_player(World.TEAM_ALLY, "human")
	hero = World.spawn_unit("hu_archmage", ally, Vector2(320, 1100))
	hero_command.bind_hero(hero)
	camera.jump_to(hero.global_position)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("debug_grid"):
		ground.toggle_grid()
```


##### `scenes/main.tscn`（修改，整文件替换，20 行）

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
position = Vector2(320, 1100)
script = ExtResource("4")

[node name="HeroCommand" type="Node" parent="."]
script = ExtResource("3")
```


##### `tests/cases/pr0/test_data_and_core.gd`（修改，整文件替换，150 行）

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
	eq(World.units.size(), 1, "主场景生成了 1 个英雄单位")
	if World.units.size() == 1:
		var hero = World.units[0]
		eq(hero.stats.key, "hu_archmage", "英雄是大法师")
		ok(hero.is_selected, "英雄处于选中状态")
		ok(hero.body_sprite.texture != null, "英雄贴图已导入并能加载（没导入时会是 null）")
	ok(PathGrid.cols > 0, "主场景启动后寻路网格已建立")
	inst.free()
	World.reset()
```


## 6. 操作步骤

1. 按第 3 节新建或替换文件。
2. `tools\verify.bat`。
3. 带窗口运行：`"E:\godot\tools\godot461\Godot_v4.6.1-stable_win64_console.exe" --path .`

## 7. 验证

### 7.1 自动验证

```
[verify] 2/3 script check
== 脚本检查：25 个文件，0 个失败 ==
[verify] 3/3 tests
test_data_and_core.gd
test_path_grid.gd
test_unit_movement.gd
      （群体绕墙用时 xx.x 秒，48 像素内到位 xx / 40，最远 xx 像素）
== 测试结束：运行 26 个，检查 409 次，失败 0 次，耗时 1.x 秒 ==
[verify] ALL PASSED
```

括号里那行是群体移动测试打印的参考信息，不是断言。到位数在 36 到 40 之间都正常。

测试覆盖了什么：

| 文件 | 测什么 |
|---|---|
| `test_path_grid.gd` | 网格尺寸和边框、坐标换算、直线路径、绕墙（路径不穿墙）、不连通时返回空、起点或终点在障碍里、最近空闲格、带外扩的矩形判定 |
| `test_unit_movement.gd` | 生成与登记、单个单位按时到达、停止、驻守不动、**40 个单位绕过墙到各自目标**、挤在一起出生不会重叠、两个单位迎面交换位置、被埋在障碍里能走出来 |

### 7.2 需要人眼确认

带窗口运行，逐条试：

- [ ] 画面里有一个大法师，脚下有影子，被绿色圈选中。镜头一开始对着他。
- [ ] 右键点右边的空地：他走过去，面朝前进方向。
- [ ] 右键点右上方的空地（越过那堵棕色竖墙）：他不穿墙，从墙的上端或下端绕过去。
- [ ] 走路途中按 S：立刻停下。
- [ ] 把镜头移远（方向键，或把鼠标贴到屏幕边缘），按空格：镜头跳回英雄。
- [ ] 滚轮：放大缩小。
- [ ] 按 G：出现网格线，再按一次消失。
- [ ] 关闭窗口时控制台没有报错。

## 8. 验收清单

- [ ] `tools\verify.bat` 输出 `ALL PASSED`，25 / 26 / 409 三个数字对上
- [ ] 输出里没有任何 `SCRIPT ERROR` 或 `ERROR:`
- [ ] 群体绕墙测试通过，输出里没有"x"开头的失败行
- [ ] 7.2 的八条都确认过
- [ ] `tools\verify.bat pr1` 能只跑 PR1 的测试

## 9. 易错点

1. **`PathGrid.setup()` 不清空障碍。** `AStarGrid2D.update()` 不会重置 solid 标记。症状是"上一个测试摆的墙还在""重开关卡后路被旧建筑挡住"。这是这个 PR 实际修掉的 bug。
2. **卡住判定只比较相邻两帧。** 单位原地来回摆动时每帧都"动了"，永远判不出卡住。要和 1 秒前的位置比。这也是实测出来的：有一个单位在缺口处摆了 40 秒。
3. **两个单位完全重叠会互相锁死。** 两个圆形碰撞体重合时谁也动不了。`_steer()` 对距离小于 0.01 的情况用了每个单位固定的方向来分开。
4. **待命单位让路之后不回去。** 实测 40 个单位到达目标后，有 7 个被路过的队友推离 50 到 100 像素。
5. **群体移动不保证人人踩点。** 40 个人从一个方向挤进目标区，先到的会挡住后到的。测试的标准是"没有人卡死、至少 36 个停在目标 1.5 格内、最远不超过 2.5 格"。玩家只控一个英雄，这个精度够用；想要更整齐要做"目标点预留"，记在候选库 C14。
6. **测试结果随运行顺序变化。** 原因是低频逻辑用了 `Engine.get_physics_frames()` 取余做错峰，之前的测试跑过多少帧会影响结果。改成用单位自己的 `_tick_count`。
7. **从无类型数组取元素做运算用了 `:=`。** `for u in UnitGrid.query(...)` 之后要写 `var off: Vector2 = pos - u.global_position`。
8. **用 `--script` 启动的入口脚本里直接引用全局单例。** 见 PR0 易错点 2。
9. **`instantiate()` 出来的节点直接当成脚本类型用。** `var unit: UnitScript = UNIT_SCENE.instantiate()` 要标类型；没标的话编辑器认为它是 `Node`，调 `setup()` 会报找不到。
10. **写测试时对"墙的缺口"做了错误假设。** 测试里的墙只到某个高度时，路径从上面绕还是从下面绕取决于哪边近。要让墙顶到边框，才能断言"从下面绕"。
