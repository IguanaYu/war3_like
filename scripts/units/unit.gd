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
