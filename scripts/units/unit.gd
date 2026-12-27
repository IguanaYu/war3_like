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
##      离目的地很近只是被人挡着，算作到达；拖太久先等一会儿再重试，实在不行才放弃。
##      在动、却绕着目的地转了一圈多还进不去的（几个兵攻向同一个点时会这样），停在原地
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
## 绕着目的地转圈也算到不了（见 _track_sweep）：允许“接近就算到”的移动，绕目的地累计转过的角度到了
## ORBIT_SWEEP_RAD（约 300 度）还停不下来、离目的地又不到 ORBIT_RADIUS_PX，就停在原地
const ORBIT_SWEEP_RAD := 5.2
const ORBIT_RADIUS_PX := 120.0
## 被人群挡住时不会立刻放弃：先等 RETRY_DELAY 秒再试，最多重试 MAX_RETRIES 次
const MAX_RETRIES := 4
const RETRY_DELAY := 1.0
## 相邻两个生成序号的固定方向相差这个角度（金角，约 137.5°），重叠的单位总能分开
const SEPARATION_ANGLE_STEP := 2.399963229728653

const ProjectileScript := preload("res://scripts/units/projectile.gd")
const CampFx := preload("res://scripts/fx/fx.gd")
## 野怪（kind = creep）待命时每秒回最大血量的多少
const CREEP_REGEN_PER_SECOND := 0.02
const AutocastScript := preload("res://scripts/units/autocast.gd")

@onready var body_sprite: Sprite2D = $Body
@onready var collision: CollisionShape2D = $CollisionShape2D
@onready var overlay: Node2D = $Overlay

var stats: UnitStats
var player: PlayerState
var modifiers: StatSet             # 运行时属性：升级、buff、减速都加在这上面
var autocast_mult: Dictionary = {} # 自动施法的倍率表（V3-09 队友科技写进来）：{"heal": 1.5}；空 = 没有加成
var autocast: Node = null          # 自动施法的子节点（会放法术的单位才有）。V5-03 留个引用，联动卡"法术回响"用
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
var scripted: bool = false         # 归波次导演管的单位（驻军、波次的兵）：军队大脑不调度、势力 AI 不算进养兵名额（V3-11）
var provoked: bool = false         # 野怪被玩家"点名"了（进攻信号点在营地上）：此后和谁都打（PR7）
var spawn_index: int = -1          # 这一局里第几个出生的（World.register_unit() 里发号）；读档放回单位时用它对号（V3-19B）
var last_combat_at: float = -INF   # 最近一次出手 / 受伤 / 施法的游戏时间（V2-02，脱战判定用）
var distance_moved: float = 0.0     # 这一局一共走了多远（像素），个人记录用（V3-12）
# 托管营地守卫（V2-05）：新营地（tier light/medium/heavy）的守卫不走旧自动索敌
var camp_guard: Node = null
var camp_guard_slot_pos := Vector2.ZERO
var camp_guard_index: int = -1     # 在营地最初那一批守卫里的序号（camp.gd 摆人时写上）；存档按它对号（V3-19B）
var camp_guard_returning := false
var camp_guard_combat := false
var camp_guard_engaged_team := -1
var camp_guard_attacker: Node
var _camp_combat_started_at := -INF
var _camp_return_destination := Vector2.INF
var _camp_return_retry_at := -INF
var _camp_return_notice_at := -INF
var _camp_elite_action: Dictionary = {}
var _camp_stomp_center := Vector2.ZERO
var _camp_stomp_hit_at := -INF
var _camp_stomp_next_at := -INF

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
var _goal_sweep := 0.0              # 这次移动里绕目的地累计转过的角度（弧度，带方向；见 _track_sweep）
var _last_to_goal := Vector2.ZERO   # 上一帧“自己指向目的地”的方向，用来算这一帧转了多少
var _probe_history: Array[Vector2] = []   # 最近几次卡住采样的位置
var _probe_timer: float = 0.0
var _jitter_dir := Vector2.ZERO
var _jitter_time: float = 0.0
var _separation_index: int = 0     # 本局生成序号，决定完全重叠时的固定方向（见 _unique_dir）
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
var _attack_move_engaged := false   # 本次攻击移动是否已接战（V2-04，拆掉建筑后继续走原目的地）
var _stun_until: float = -1.0       # 眩晕到什么时候（游戏时间）
var _slow_until: float = -1.0       # 减速到什么时候
var _slow_value: float = 1.0        # 当前减速的倍率
var _slow_mult: float = 1.0
var _attack_flash_time: float = 0.0
var _walk_phase: float = 0.0         # 走路晃动的相位
var _base_modulate := Color.WHITE    # 贴图的本色（数据里的 tint），攻击闪白之后要恢复成它
# 限时效果（PR5）：到点自动消失的属性加成、召唤物的存活时间
var _timed_modifiers: Array = []    # 每项 {"source": 来源, "stat": 属性, "until": 到期时间}
var timed_life_until: float = -1.0  # > 0 表示活到这个游戏时间为止（召唤物用）
## 召唤物按技能等级放大血量和攻击的倍数（1 = 不放大）。skill_effects._summon 召唤时记下，
## refresh_from_data 重算基础值时要乘上，不然一调数值召唤物就被打回原形
var summon_hp_scale: float = 1.0
var summon_damage_scale: float = 1.0
## 寒冰淬体（联动卡，V5-01）攒下的层数：暴风雪每打中一个敌人，落点附近的水元素生命上限 +1。
## 层数跟着单位走，它没了就清零（召唤物不存进局内存档）
var link_temper_stacks: int = 0
## 潮汐猎人（联动卡，V5-02）攒下的层数：自己每打死一个敌人加一层，攻击跟着涨；它没了就清零
var link_kill_stacks: int = 0
## 下一次可以嘲讽的游戏时间（惊涛骇浪，V5-02）：-1 = 随时可以，放了一次记成"当时 + 间隔"
var link_taunt_ready_at: float = -1.0
var _taunt_until: float = -1.0     # 被嘲讽到什么时候（嘲讽结束以后 _taunter 清空，所以看 _taunter 判断是不是被嘲讽着）
var _taunter = null                # 嘲讽它的那个水元素（不标类型：它可能已经释放）
var _taunt_saved: Dictionary = {}  # 被嘲讽前手里的命令，嘲讽结束以后放回去
## 下一次可以因联动卡触发的游戏时间（V5-03，辉煌光环名下的两张卡）：-1 = 随时可以，触发了一次记成"当时 + 间隔"。
## link_gate_ready_at 是紫罗兰之门（队友放法术时身边冒小水元素），link_echo_ready_at 是法术回响（免费再放一次）。
## 两张卡各算各的。计时跟着单位走，不存进局内存档
var link_gate_ready_at: float = -1.0
var link_echo_ready_at: float = -1.0
## true = 离英雄再远也不叫回来（紫罗兰之门在队友身旁冒出来的小水元素，站在冒出来的地方）
var summon_stays: bool = false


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
		"max_mana": float(stats.mana),
		"mana_regen": stats.mana_regen,
	})
	hp = float(stats.hp)
	mana = float(stats.mana)
	_load_unit_rules()
	_overlay_phase = World.rng.randi_range(0, 5)


## 从 data/constants.json 的 unit 一节读规则常量
func _load_unit_rules() -> void:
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


## 按数据表里现在的数值重算这个单位（调数值页面改了兵种数值时由 main.gd 调）。
## 单位生成时把血量上限、攻击、护甲、移速、索敌范围这些抄了一份，这里换成新值；
## 升级、光环、减速这些修正是另记的，不受影响。当前的血量和法力超过新上限才会被截掉。
## 死了的单位不处理
func refresh_from_data() -> void:
	if dead or stats == null:
		return
	modifiers.set_base("max_hp", float(stats.hp) * summon_hp_scale)
	modifiers.set_base("move_speed", stats.move_speed_px)
	modifiers.set_base("armor", stats.armor)
	modifiers.set_base("attack_damage", (stats.damage_min + stats.damage_max) * 0.5 * summon_damage_scale)
	modifiers.set_base("attack_cooldown", stats.attack_cooldown)
	modifiers.set_base("max_mana", float(stats.mana))
	modifiers.set_base("mana_regen", stats.mana_regen)
	_load_unit_rules()
	# 攻防升级的加成是研究完那一下加上的：同一个来源再加一次会覆盖旧值，所以已经研究完的等级也跟着新数值走
	apply_upgrades()
	hp = minf(hp, max_hp())
	mana = minf(mana, max_mana())
	overlay.queue_redraw()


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
	# 数据的 abilities 里列了自动施法的技能（牧师治疗、女巫减速、萨满嗜血），挂一个自动施法组件
	if not stats.abilities.is_empty():
		autocast = AutocastScript.new()
		autocast.name = "Autocast"
		add_child(autocast)
	_separation_index = World.units.size()
	World.register_unit(self)


func _physics_process(delta: float) -> void:
	if dead:
		return
	_tick_count += 1
	_tick_common(delta)
	if is_stunned():
		_cancel_camp_stomp()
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
			body_sprite.modulate = _base_modulate
			body_sprite.position.x = 0.0
	# 走路时上下轻晃（PR9 的程序动效，没有走路动画就用这个顶一下）
	if velocity.length_squared() > 1.0:
		_walk_phase += delta * 14.0
		body_sprite.position.y = -absf(sin(_walk_phase)) * 3.0
		distance_moved += velocity.length() * delta
	else:
		_walk_phase = 0.0
		body_sprite.position.y = 0.0
	_slow_mult = _slow_value if GameClock.now < _slow_until else 1.0
	if max_mana() > 0.0 and mana < max_mana():
		mana = minf(max_mana(), mana + modifiers.get_value("mana_regen") * delta)
	# 每秒回血（英雄装备的恢复戒指、联动卡冰冷血脉）按帧结算；死了的不进来
	var regen := modifiers.get_value("hp_regen")
	if regen > 0.0:
		hp = minf(max_hp(), hp + regen * delta)
	_tick_timed_effects()


## 按状态推进。工人覆盖了它来接管行为；英雄（PR5）在 super 之前处理技能
func _tick_state(delta: float) -> void:
	if _tick_taunt(delta):
		return
	if camp_guard != null and is_instance_valid(camp_guard):
		_tick_camp_guard(delta)
		return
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
	if _attack_move_engaged:
		# 已接战但目标没了（建筑被拆 / 单位死了）：继续去攻击移动的原目的地
		_after_target_lost()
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
	# 野怪待命时回血：被打掉一半血后又没人打了，过一会儿就回满
	if stats.kind == "creep" and hp < max_hp():
		hp = minf(max_hp(), hp + max_hp() * CREEP_REGEN_PER_SECOND * delta)
		overlay.queue_redraw()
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
	_attack_move_engaged = state == State.ATTACK_MOVE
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
	_attack_move_engaged = false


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
	move_path = PathGrid.find_path(global_position, dest, relax_arrive)
	_repath_timer = repath_interval
	_stuck_time = 0.0
	_goal_sweep = 0.0
	_last_to_goal = Vector2.ZERO
	_probe_history = [global_position]
	_probe_timer = PROBE_WINDOW
	_relax_arrive = relax_arrive


# ---------------------------------------------------------------------------
# 移动
# ---------------------------------------------------------------------------

## 按当前的 path_goal 重新算一条路（卡住重试、定期重算都用它）
func _repath() -> void:
	move_path = PathGrid.find_path(global_position, path_goal, _relax_arrive)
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
		var fresh := PathGrid.find_path(global_position, path_goal, _relax_arrive)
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
	_track_sweep()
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
	# 绕着目的地转了一圈多还停不下来、目的地就在附近：停在原地（见 _track_sweep）
	var circled := _relax_arrive and absf(_goal_sweep) >= ORBIT_SWEEP_RAD
	if circled:
		_goal_sweep = 0.0
		if global_position.distance_to(path_goal) < ORBIT_RADIUS_PX:
			return true
	if _probe_history[0].distance_to(global_position) >= STUCK_MOVE_PX and not circled:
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


## 在动、却到不了：绕着目的地转圈。几个兵攻向同一个点（军队大脑回防时就是这么下令的），到跟前
## 互相推开，谁也进不了到达圈，却贴着那个点转圈——每秒绕大半圈，只看位移发现不了，会一直“赶路”
## （V3-18 收尾时教学关的模拟里 4 个友军这样卡了 90 秒）。转圈的快慢、圈的大小都不固定，所以不量
## 距离也不量时间，量角度：每一帧把“自己指向目的地的方向”转过的角度累加起来，方向反过来了就清零；
## 累计转过 ORBIT_SWEEP_RAD（约 300 度）就是绕了一圈多，_check_stuck 据此让它停在原地。
## 正常赶路只是在接近目的地，方向转不了这么多；绕过障碍也不会绕着目的地转上一圈
func _track_sweep() -> void:
	if not _relax_arrive:
		_goal_sweep = 0.0
		_last_to_goal = Vector2.ZERO
		return
	var to_goal := path_goal - global_position
	if _last_to_goal == Vector2.ZERO or to_goal.length() < 1.0:
		_last_to_goal = to_goal
		return
	var turn := _last_to_goal.angle_to(to_goal)
	_last_to_goal = to_goal
	if absf(turn) > 0.5:
		# 一帧转了太多（被传送、刚换了目的地）：不算
		_goal_sweep = 0.0
		return
	if turn * _goal_sweep < 0.0:
		_goal_sweep = 0.0
	_goal_sweep += turn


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


## 每个单位一个固定方向，完全重叠时用它分开。
## 按本局生成序号算，不用 instance_id：它随运行环境变，模拟结果就不能跨目录复现
func _unique_dir() -> Vector2:
	return Vector2.RIGHT.rotated(_separation_index * SEPARATION_ANGLE_STEP)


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
	var target = _nearest_auto_target(radius)
	if target == null:
		return false
	_begin_attack(target, state != State.ATTACK_MOVE)
	return true


## 自动索敌的目标：radius 里最近的、可以主动打的敌人单位；没有的话找敌人建筑
func _nearest_auto_target(radius: float):
	var best = null
	var best_dist := radius
	for u in UnitGrid.query(global_position, radius + 16.0):
		if u.dead or u.player == null or not World.is_hostile(player, u.player):
			continue
		if not _may_auto_acquire(u):
			continue
		var d: float = u.global_position.distance_to(global_position)
		if d < best_dist:
			best_dist = d
			best = u
	return best if best != null else World.nearest_hostile_building(global_position, radius, player)


## 自动索敌时要不要主动打这个单位。营地是留给英雄清的，所以野怪和 AI 的部队互不主动找对方：
## 野怪只主动打英雄和召唤物，英雄和召唤物之外的单位不主动打野怪。
## 两头都限制，路过的部队才不会和营地守卫缠在一起把营地清掉。被打会还手（见 take_damage），
## 玩家把进攻信号点在营地上时守卫会被"点名"（provoked），之后谁都可以打
func _may_auto_acquire(target) -> bool:
	# 不是单位（比如防御塔）的，不归这条规则管
	if target == null or target.get("stats") == null or not (target.stats is UnitStats):
		return true
	if provoked or target.get("provoked") == true:
		return true
	var mine_is_creep: bool = player != null and player.team == World.TEAM_NEUTRAL
	var theirs_is_creep: bool = target.player != null and target.player.team == World.TEAM_NEUTRAL
	if not mine_is_creep and not theirs_is_creep:
		return true
	var kind: String = target.stats.kind if mine_is_creep else stats.kind
	return kind == "hero" or kind == "summon"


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


# ---------------------------------------------------------------------------
# 被嘲讽（联动卡"惊涛骇浪"，V5-02）
# ---------------------------------------------------------------------------

## 被嘲讽 seconds 秒：这段时间只打 taunter。返回 false = 不吃嘲讽（死了的、不战斗的、正在回巢的
## 营地守卫、不在营地追击边界内的）。原来的命令记在 _taunt_saved 里，嘲讽结束以后接着执行；
## 已经被嘲讽着就只换嘲讽者和时间
func apply_taunt(taunter, seconds: float) -> bool:
	if dead or stats == null or not stats.can_fight:
		return false
	if is_instance_valid(camp_guard) and (camp_guard_returning or not camp_guard.is_guard_target_allowed(taunter, false)):
		return false
	if _taunter == null:
		_taunt_saved = _taunt_snapshot()
	_taunt_until = GameClock.now + seconds
	_taunter = taunter
	if is_instance_valid(camp_guard):
		# 营地守卫只换目标：走还是打、出了追击边界回巢，都还是营地的规矩管
		camp_guard_attacker = taunter
		_begin_attack(taunter, true)
		return true
	_turn_to_taunter()
	return true


func _tick_taunt(delta: float) -> bool:
	if GameClock.now >= _taunt_until:
		if _taunter != null:
			_end_taunt()
		return false
	if not _target_valid(_taunter):
		_end_taunt()
		return false
	if is_instance_valid(camp_guard):
		return false
	# 嘲讽期间被别的命令改了状态或目标：那是新命令，记下来替换掉原来的，嘲讽结束以后执行它
	if attack_target != _taunter or state != State.ATTACK:
		_taunt_saved = _taunt_snapshot()
		_turn_to_taunter()
	_engage(delta, true)
	return true


## 嘲讽结束：把原来的命令放回去。原来的目标已经没了的，照"目标丢了"处理；
## 原来待命的，被拽离了站岗点就走回去
func _end_taunt() -> void:
	_taunt_until = -1.0
	_taunter = null
	var saved: Dictionary = _taunt_saved
	_taunt_saved = {}
	if saved.is_empty():
		return
	if is_instance_valid(camp_guard):
		# 守卫交还给营地：下一帧按营地的规矩重新选目标，离站岗点远了就回巢
		camp_guard_attacker = saved["attacker"]
		_drop_target()
		return
	move_dest = saved["dest"]
	path_goal = saved["goal"]
	move_path = saved["path"]
	_relax_arrive = saved["relax"]
	attack_target = saved["target"]
	_auto_acquired = saved["auto"]
	_attack_move_engaged = saved["engaged"]
	state = saved["state"]
	_repath_timer = 0.0
	if _target_valid(attack_target):
		return
	match state:
		State.MOVE, State.RETURN:
			pass
		State.ATTACK, State.ATTACK_MOVE:
			_after_target_lost()
		_:
			if global_position.distance_to(guard_pos) > 24.0:
				state = State.RETURN
				_path_to(guard_pos)
			else:
				_set_idle()


## 现在手里的命令。路径拷一份：原来那个数组以后被改了也不受影响
func _taunt_snapshot() -> Dictionary:
	return {
		"state": state,
		"target": attack_target,
		"auto": _auto_acquired,
		"engaged": _attack_move_engaged,
		"dest": move_dest,
		"goal": path_goal,
		"path": move_path.duplicate(),
		"relax": _relax_arrive,
		"attacker": camp_guard_attacker,
	}


## 丢下手里的路径，回过头来打嘲讽者；不算自动索敌来的，所以不受追击距离限制
func _turn_to_taunter() -> void:
	attack_target = _taunter
	_auto_acquired = false
	_attack_move_engaged = false
	move_path = PackedVector2Array()
	_repath_timer = 0.0
	state = State.ATTACK


func _attack_range() -> float:
	return stats.attack_range_px


## 记录一次实际战斗（出手 / 受伤 / 施法），脱战判定用它（V2-02）
func note_combat() -> void:
	last_combat_at = GameClock.now


# ---------------------------------------------------------------------------
# 托管营地守卫（V2-05）：只在新营地（tier light/medium/heavy）启用
# ---------------------------------------------------------------------------

## 绑定到营地，站到指定槽位
func bind_camp_guard(camp: Node, slot_pos: Vector2, elite_action: Dictionary = {}) -> void:
	camp_guard = camp
	camp_guard_slot_pos = slot_pos
	guard_pos = slot_pos
	_camp_elite_action = elite_action


## 营地守卫收到攻击者引用（受击共享追踪）
func note_camp_attacker(attacker) -> void:
	camp_guard_attacker = attacker


func camp_engaged_team() -> int:
	if not is_instance_valid(camp_guard) or not camp_guard_combat \
			or not is_instance_valid(attack_target) or attack_target.dead:
		return -1
	if not camp_guard.is_guard_target_allowed(attack_target, false) \
			or not camp_guard.can_keep_guard_target(attack_target):
		return -1
	return camp_guard_engaged_team


func _tick_camp_guard(delta: float) -> void:
	if camp_guard.is_captured:
		_cancel_camp_stomp()
		velocity = Vector2.ZERO
		return
	if camp_guard_returning:
		_tick_camp_guard_return(delta)
		return
	if global_position.distance_to(camp_guard.global_position) > camp_guard.leash_radius:
		_start_camp_guard_return()
		return
	if _target_valid(attack_target):
		if not camp_guard.is_guard_target_allowed(attack_target, false) \
				or not camp_guard.can_keep_guard_target(attack_target):
			_start_camp_guard_return()
			return
		if not camp_guard_combat:
			camp_guard_combat = true
			_camp_combat_started_at = GameClock.now
			camp_guard.queue_redraw()
		camp_guard_engaged_team = attack_target.player.team
		if not _tick_camp_stomp():
			_engage(delta, true)
		return
	if camp_guard_combat:
		if _camp_stomp_hit_at != -INF and global_position.distance_to(guard_pos) <= 24.0:
			_tick_camp_stomp()
			return
		_stop_camp_guard_combat()
	if global_position.distance_to(guard_pos) > 24.0:
		_start_camp_guard_return()
		return
	_drop_target()
	state = State.IDLE
	if _acquire_timer <= 0.0:
		_acquire_timer = acquire_interval
		var target = _find_camp_guard_target()
		if target != null:
			_begin_attack(target, true)
			return
	velocity = Vector2.ZERO


func _find_camp_guard_target():
	if camp_guard.is_guard_target_allowed(camp_guard_attacker, false):
		return camp_guard_attacker
	camp_guard_attacker = null
	var best = null
	var best_dist := INF
	for u in UnitGrid.query(camp_guard.global_position, camp_guard.arena_radius):
		if not camp_guard.is_guard_target_allowed(u, true):
			continue
		var d: float = u.global_position.distance_squared_to(global_position)
		if d < best_dist or (d == best_dist and World.units.find(u) < World.units.find(best)):
			best_dist = d
			best = u
	return best


func _stop_camp_guard_combat() -> void:
	camp_guard_combat = false
	camp_guard_engaged_team = -1
	_cancel_camp_stomp()
	camp_guard.queue_redraw()


func _start_camp_guard_return() -> void:
	camp_guard_returning = true
	camp_guard_attacker = null
	_stop_camp_guard_combat()
	_drop_target()
	_clear_path()
	state = State.RETURN
	velocity = Vector2.ZERO
	_wait_timer = 0.0
	_retries = 0
	_camp_return_destination = Vector2.INF
	_camp_return_retry_at = GameClock.now
	_camp_return_notice_at = GameClock.now + 5.0
	CampFx.text(global_position - Vector2(0.0, sprite_height()), "返回营地", Color(0.8, 0.8, 0.8))


func _tick_camp_guard_return(delta: float) -> void:
	if GameClock.now >= _camp_return_retry_at:
		_camp_return_retry_at = GameClock.now + 0.8
		_choose_camp_return_path()
	if _camp_return_destination != Vector2.INF and not PathGrid.is_solid_at(_camp_return_destination) \
			and global_position.distance_squared_to(_camp_return_destination) <= 400.0:
		camp_guard_returning = false
		# 到位不回血（V3-20）：守卫带着剩下的血量站岗，待命时也不回血。
		# V2-05 到 V3-19 这里是 hp = max_hp()，用户 2026-12-15 试玩后定改掉
		_clear_path()
		_set_idle()
		guard_pos = _camp_return_destination
		overlay.queue_redraw()
		CampFx.text(global_position - Vector2(0.0, sprite_height()), "已回巢", Color(0.8, 0.8, 0.8))
		return
	if not move_path.is_empty():
		_follow_path(delta)
	else:
		velocity = Vector2.ZERO
		if GameClock.now >= _camp_return_notice_at:
			_camp_return_notice_at = GameClock.now + 5.0
			CampFx.text(global_position - Vector2(0.0, sprite_height()), "回巢路线受阻", Color(0.8, 0.8, 0.8))


func _choose_camp_return_path() -> void:
	var best_path := _camp_return_path(camp_guard_slot_pos)
	var destination := camp_guard_slot_pos
	if best_path.is_empty():
		destination = Vector2.INF
		var slot_cell := PathGrid.to_cell(camp_guard_slot_pos)
		var best_distance := float(2 * PathGrid.CELL) ** 2 + 0.001
		for x in range(slot_cell.x - 2, slot_cell.x + 3):
			for y in range(slot_cell.y - 2, slot_cell.y + 3):
				var candidate := PathGrid.cell_center(Vector2i(x, y))
				var distance := candidate.distance_squared_to(camp_guard_slot_pos)
				if distance >= best_distance \
						or candidate.distance_to(camp_guard.global_position) > camp_guard.arena_radius:
					continue
				var path := _camp_return_path(candidate)
				if not path.is_empty():
					best_distance = distance
					best_path = path
					destination = candidate
	_camp_return_destination = destination
	move_path = best_path
	path_goal = destination
	_relax_arrive = false
	_repath_timer = INF  # 回巢由自己的 0.8 秒节流控制重算


func _camp_return_path(destination: Vector2) -> PackedVector2Array:
	if PathGrid.is_solid_at(destination):
		return PackedVector2Array()
	return PathGrid.find_path(global_position, destination, false)


func camp_stomp_warning() -> Dictionary:
	if _camp_stomp_hit_at == -INF:
		return {}
	var windup := float(_camp_elite_action["windup"])
	return {"center": _camp_stomp_center, "radius": float(_camp_elite_action["radius"]),
		"progress": clampf(1.0 - (_camp_stomp_hit_at - GameClock.now) / windup, 0.0, 1.0)}


func _tick_camp_stomp() -> bool:
	if _camp_elite_action.is_empty():
		return false
	var now := GameClock.now
	var radius := float(_camp_elite_action["radius"])
	if _camp_stomp_hit_at != -INF:
		velocity = Vector2.ZERO
		if now >= _camp_stomp_hit_at:
			_cancel_camp_stomp()
			for victim in UnitGrid.query(_camp_stomp_center, radius):
				if _is_stomp_target(victim, _camp_stomp_center, radius):
					victim.take_damage(float(_camp_elite_action["damage"]), self, "spell", true)
					if is_instance_valid(victim) and not victim.dead:
						victim.apply_slow(float(_camp_elite_action["move_speed_mult"]), float(_camp_elite_action["slow_seconds"]))
			CampFx.ring(_camp_stomp_center, radius, Color(1.0, 0.54, 0.16), 0.35)
		else:
			camp_guard.queue_redraw()
		return true
	if now < maxf(_camp_stomp_next_at, _camp_combat_started_at + float(_camp_elite_action["first_after"])):
		return false
	for target in UnitGrid.query(global_position, radius):
		if _is_stomp_target(target, global_position, radius):
			_camp_stomp_center = global_position
			_camp_stomp_hit_at = now + float(_camp_elite_action["windup"])
			_camp_stomp_next_at = now + float(_camp_elite_action["cooldown"])
			velocity = Vector2.ZERO
			_clear_path()
			camp_guard.queue_redraw()
			return true
	return false


func _is_stomp_target(target, center: Vector2, radius: float) -> bool:
	return camp_guard.is_guard_target_allowed(target, false) \
		and target.global_position.distance_squared_to(center) <= radius * radius


func _cancel_camp_stomp() -> void:
	if _camp_stomp_hit_at != -INF:
		_camp_stomp_hit_at = -INF
		if is_instance_valid(camp_guard):
			camp_guard.queue_redraw()


## 这一击的伤害：在最小值和最大值之间随机，再加上升级等加成
func attack_damage_roll() -> float:
	var base_avg := (stats.damage_min + stats.damage_max) * 0.5
	var bonus := modifiers.get_value("attack_damage") - base_avg
	return World.rng.randf_range(stats.damage_min, stats.damage_max) + bonus


func _perform_attack() -> void:
	_cooldown_left = modifiers.get_value("attack_cooldown")
	var dmg := attack_damage_roll()
	var target := attack_target
	# 攻城倍率（V2-03）：普通战斗单位普攻敌方建筑时乘倍率，出手时确定
	if stats.kind == "unit" and player != null and target != null and is_instance_valid(target) \
			and target.get("stats") != null and target.stats is BuildingStats \
			and not target.dead and World.is_hostile(player, target.player):
		dmg *= player.ally_blueprint_vs_building_mult
	# 出手时闪一下白、朝目标顿一下，表示在攻击
	body_sprite.modulate = Color(_base_modulate.r * 1.6, _base_modulate.g * 1.6, _base_modulate.b * 1.6)
	_attack_flash_time = 0.12
	if target != null and is_instance_valid(target):
		body_sprite.position.x = signf(target.hit_point(global_position).x - global_position.x) * 6.0
		note_combat()   # 实际出手（近战命中帧 / 远程弹道发射帧），按 A、锁定、走向目标都不算
	if stats.attack_range_px > MELEE_RANGE_MAX:
		var p: ProjectileScript = ProjectileScript.new()
		p.setup(global_position + Vector2(0, -14), target, dmg, stats.attack_type, self, projectile_speed)
		World.add_effect(p)
	elif target != null and is_instance_valid(target):
		target.take_damage(dmg, self, stats.attack_type)


## 受到伤害。amount 是对方掷出来的基础伤害，这里再乘克制倍率和护甲减免。
## ignore_armor = true 时不算护甲值（法术伤害：只吃"法术对护甲类型"的克制倍率）
func take_damage(amount: float, source: Node, attack_type: String = "normal", ignore_armor: bool = false) -> void:
	if dead:
		return
	# 托管守卫：圈外射入、回巢中的进一步伤害不扣血（V2-05）
	if camp_guard != null and is_instance_valid(camp_guard):
		if not camp_guard.can_damage_guard(self, source):
			camp_guard.show_guard_damage_block(self, source)
			return
	var dealt := DamageTable.compute(amount, attack_type, 0.0 if ignore_armor else get_armor(), stats.armor_type)
	hp -= dealt
	# 先写时戳再发事件；零实际伤害不刷新脱战时间（V2-02）
	if dealt > 0.0:
		note_combat()
		if source != null and is_instance_valid(source) and source.has_method("note_combat"):
			source.note_combat()
		if camp_guard != null and is_instance_valid(camp_guard):
			camp_guard.note_guard_damage(self, source)
	World.unit_damaged.emit(self, dealt, source)
	overlay.queue_redraw()
	if hp <= 0.0:
		die(source)
		return
	# 平时不主动打对方的两方（野怪对 AI 的部队），被打了也要还手。
	# 正在赶路的单位例外：和原来一样，走路时不理会攻击
	if not is_instance_valid(camp_guard) and stats.can_fight and state != State.MOVE and is_instance_valid(source) \
			and source.get("stats") != null and _target_valid(source) and not _may_auto_acquire(source):
		_begin_attack(source, stats.kind == "creep")


func heal(amount: float) -> void:
	if dead:
		return
	hp = minf(max_hp(), hp + amount)


## 闪一下白（联动卡"法术回响"，V5-03）：和出手时那一下是同一套，到点在 _tick_common() 里自己复原
func flash(seconds: float = 0.15) -> void:
	if dead:
		return
	body_sprite.modulate = Color(_base_modulate.r * 1.6, _base_modulate.g * 1.6, _base_modulate.b * 1.6)
	_attack_flash_time = seconds


func die(killer: Node) -> void:
	if dead:
		return
	_mark_dead(killer)
	_play_death()


## 死亡的公共部分：标记、清状态、注销、发信号。普通单位和英雄都用，
## 区别只在之后：普通单位留一具尸体然后释放，英雄等一会儿复活
func _mark_dead(killer: Node) -> void:
	_cancel_camp_stomp()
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


## 尸体留一小会儿再淡出，然后释放节点（PR9 换成死亡动画）
func _play_death() -> void:
	set_physics_process(false)
	overlay.visible = false
	body_sprite.modulate = Color(0.7, 0.45, 0.45, 0.85) * _base_modulate
	var tween := create_tween()
	tween.tween_interval(corpse_seconds)
	tween.tween_property(body_sprite, "modulate:a", 0.0, 0.4)
	tween.tween_callback(queue_free)


## 死亡时的钩子，子类覆盖（工人用它把自己从工地名单里去掉）
func _on_death() -> void:
	pass


# ---------------------------------------------------------------------------
# 限时效果（PR5）：嗜血、天神下凡这类到点消失的加成；召唤物的存活时间
# ---------------------------------------------------------------------------

## 加一个到点自动消失的属性修正。同一个来源、同一个属性再次施加 = 刷新时间（不叠加）
func add_timed_modifier(source: String, stat: String, flat: float, mult: float, seconds: float) -> void:
	modifiers.add_modifier(source, stat, flat, mult)
	for m in _timed_modifiers:
		if m["source"] == source and m["stat"] == stat:
			m["until"] = GameClock.now + seconds
			return
	_timed_modifiers.append({"source": source, "stat": stat, "until": GameClock.now + seconds})


## 是不是正被某个来源的限时加成影响着
func has_timed_modifier(source: String, stat: String) -> bool:
	return modifiers.has_modifier(source, stat) and _find_timed(source, stat) != null


func _find_timed(source: String, stat: String):
	for m in _timed_modifiers:
		if m["source"] == source and m["stat"] == stat:
			return m
	return null


## 到期的限时加成撤掉；召唤物到点消失
func _tick_timed_effects() -> void:
	var now := GameClock.now
	for i in range(_timed_modifiers.size() - 1, -1, -1):
		var m: Dictionary = _timed_modifiers[i]
		if now >= float(m["until"]):
			modifiers.remove_modifier(m["source"], m["stat"])
			_timed_modifiers.remove_at(i)
	# 加成到期后血量上限可能降了（天神下凡结束），当前血量不能超过上限
	hp = minf(hp, max_hp())
	if hp <= 0.0:
		die(null)
	if timed_life_until > 0.0 and now >= timed_life_until:
		timed_life_until = -1.0
		die(null)


## 召唤物：活 seconds 秒
func apply_timed_life(seconds: float) -> void:
	timed_life_until = GameClock.now + seconds


## 瞬间移动到 pos（群体传送用）。清掉攻击和移动命令，到了之后重新站岗
func teleport_to(pos: Vector2) -> void:
	_drop_target()
	_clear_path()
	move_dest = pos
	path_goal = pos
	guard_pos = pos
	_wait_timer = 0.0
	_retries = 0
	_jitter_time = 0.0
	_pass_through_time = 0.0
	_probe_history = [pos]
	_probe_timer = PROBE_WINDOW
	global_position = pos
	if not dead:
		_set_idle()


func is_stunned() -> bool:
	return GameClock.now < _stun_until


func is_slowed() -> bool:
	return GameClock.now < _slow_until


func max_mana() -> float:
	return modifiers.get_value("max_mana")


## 自动施法耗蓝的倍率：法力潮汐（07）光环里的友军省一成蓝，没被光环罩到时是 1.0。
## 不用 get_value("mana_cost_mult")：这项没有底值，只有倍率修正，get_value 恒是 0，
## 所以把各来源的倍率乘起来（规格原文的公式在这里行不通，见 V3-07 的实施记录）
func mana_cost_multiplier() -> float:
	var mult := 1.0
	for entry in modifiers.get_modifier_entries("mana_cost_mult"):
		mult *= float(entry["mult"])
	return mult if mult > 0.0 else 1.0


## 眩晕 duration 秒：不能移动、不能攻击。命令和路径都保留，醒过来接着执行
func apply_stun(duration: float) -> void:
	_stun_until = maxf(_stun_until, GameClock.now + duration)
	if is_stunned():
		_cancel_camp_stomp()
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
	# 数据里的 tint 给换色的占位图用（野怪、召唤物）：没写就是白色
	_base_modulate = stats.tint if stats.tint.a > 0.0 else Color.WHITE
	body_sprite.modulate = _base_modulate
	body_sprite.texture = tex
	body_sprite.scale = Vector2(stats.sprite_scale, stats.sprite_scale)
	if tex != null:
		# 贴图底边对齐原点（原点在脚底）
		body_sprite.offset = Vector2(0.0, -tex.get_height() * 0.5)
