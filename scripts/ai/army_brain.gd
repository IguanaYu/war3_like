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
var defend_radius: float = 700.0          # 基地附近多远要考虑回防
var min_threat_force: int = 2              # 未交火的敌人达到这个兵力也要回防
var attack_wave_seconds: float = 100.0    # 一轮进攻多久没拆建筑就撤回集结
var attack_wave_limit_seconds: float = 150.0 # 一轮持续多久后必须重新集结
var first_attack_after: float = 0.0       # 自主进攻最早何时出发，玩家信号不受限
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
var _signal_squad: Array = []
var _signal_camp: Node = null
var _attack_deadline: float = -1.0
var _attack_hard_stop: float = -1.0
var _signal_reached_at: float = -1.0
var _signal_expires_at: float = -1.0   # 点名进攻的硬时限（V2-04，超过走撤退）
var _defend_until: float = -1.0
var _no_attack_before: float = -1.0
var _retreat_started_at: float = -1.0
var _last_signal_at: float = -100.0
var _last_base_hit_at: float = -INF
var _last_base_hit_pos := Vector2.ZERO


## 加入场景树之前调用
func configure(owner_player: PlayerState, home: BuildingScript, rally: Vector2) -> void:
	player = owner_player
	hall = home
	rally_point = rally


func _ready() -> void:
	_load_defaults()
	if player.tier >= 2:
		attack_size = attack_size_t2
	EventBus.ally_signal.connect(_on_ally_signal)
	EventBus.tier_changed.connect(_on_tier_changed)
	World.building_damaged.connect(_on_base_damaged)
	World.unit_damaged.connect(_on_base_damaged)
	World.building_died.connect(_on_building_died)


## 从 data/constants.json 的 ai.army 一节读默认参数
func _load_defaults() -> void:
	var c: Dictionary = DataRegistry.constants.get("ai", {}).get("army", {})
	think_interval = float(c.get("think_interval", 1.0))
	attack_size = int(c.get("attack_size", 6))
	attack_size_t2 = int(c.get("attack_size_t2", 10))
	min_signal_force = int(c.get("min_signal_force", 4))
	hero_assist_bonus = int(c.get("hero_assist_bonus", 2))
	defend_radius = float(c.get("defend_radius", 700.0))
	min_threat_force = int(c.get("min_threat_force", 2))
	attack_wave_seconds = float(c.get("attack_wave_seconds", 100.0))
	attack_wave_limit_seconds = float(c.get("attack_wave_limit_seconds", 150.0))
	first_attack_after = float(c.get("first_attack_after", 0.0))
	retreat_ratio = float(c.get("retreat_ratio", 0.35))
	retreat_ratio_with_hero = float(c.get("retreat_ratio_with_hero", 0.22))
	regroup_seconds = float(c.get("regroup_seconds", 12.0))
	signal_hold_seconds = float(c.get("signal_hold_seconds", 20.0))
	signal_cooldown = float(c.get("signal_cooldown", 4.0))


## 调数值页面改了军队大脑的参数之后重读默认值（见 unit.gd 的 refresh_from_data）。
## 关卡配置里的覆盖由 main.gd 紧接着用 apply_overrides() 再叠一遍
func refresh_from_data() -> void:
	_load_defaults()
	if player.tier >= 2:
		attack_size = attack_size_t2


func _exit_tree() -> void:
	if EventBus.ally_signal.is_connected(_on_ally_signal):
		EventBus.ally_signal.disconnect(_on_ally_signal)
	if EventBus.tier_changed.is_connected(_on_tier_changed):
		EventBus.tier_changed.disconnect(_on_tier_changed)
	if World.building_damaged.is_connected(_on_base_damaged):
		World.building_damaged.disconnect(_on_base_damaged)
	if World.unit_damaged.is_connected(_on_base_damaged):
		World.unit_damaged.disconnect(_on_base_damaged)
	if World.building_died.is_connected(_on_building_died):
		World.building_died.disconnect(_on_building_died)


## 关卡配置（data/levels.json 的 sides.X.army）可以覆盖的参数，按类型分开，覆盖时好转换
const INT_FIELDS := ["attack_size", "attack_size_t2", "min_signal_force", "hero_assist_bonus", "min_threat_force"]
const FLOAT_FIELDS := ["think_interval", "defend_radius", "retreat_ratio", "retreat_ratio_with_hero",
	"regroup_seconds", "signal_hold_seconds", "signal_cooldown", "attack_wave_seconds",
	"attack_wave_limit_seconds", "first_attack_after"]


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
			push_warning("army_brain: 不认识的参数 %s，忽略了" % key)
	if player.tier >= 2:
		attack_size = attack_size_t2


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
		_enter_gather("没有部队")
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
		_defend_base(threat)
		return
	if GameClock.now >= maxf(first_attack_after, _no_attack_before) and army.size() >= _attack_threshold(army):
		var target = _enemy_base_point()
		if target != null:
			_enter_attack(target, false)
			return
	_keep_gathering(army)


func _think_defend(army: Array, threat) -> void:
	if threat != null:
		_signal_squad.clear()
		# 威胁还在：跟着它走，并把"再守一会儿"的时间往后推
		defend_point = threat
		_defend_until = maxf(_defend_until, GameClock.now + 6.0)
	elif GameClock.now >= _defend_until:
		_enter_gather("威胁解除")
		return
	elif not _signal_squad.is_empty():
		army = _live_signal_squad(army)
		if army.is_empty():
			_enter_gather("信号编组已解散")
			return
	for u in army:
		var d: float = u.global_position.distance_to(defend_point)
		# 已经在威胁点附近的不打扰（它们会自己打）；还在路上的、或者站着不动的，攻过去
		if d > 260.0 or (u.is_idle() and not u.is_attacking()):
			u.issue_attack_move(defend_point)


func _think_attack(army: Array, threat) -> void:
	if threat != null and _far_from_home(army):
		# 老家被打了而部队正在外面：回防。回防之后先集结一阵再说
		_defend_base(threat)
		return
	if _attack_point_is_signal:
		army = _live_signal_squad(army)
		if army.is_empty():
			_enter_gather("信号编组已解散")
			return
	var ratio := retreat_ratio_with_hero if _hero_assisting(army) else retreat_ratio
	if army.size() <= maxi(1, int(float(_attack_origin) * ratio)):
		_enter_retreat("损失过大")
		return
	if not _attack_point_is_signal and GameClock.now >= minf(_attack_deadline, _attack_hard_stop):
		_enter_retreat("攻势受阻，回营集结")
		return
	# 确实清掉点名的营地、部队到了信号点附近以后，才继续推敌方基地。
	if _attack_point_is_signal:
		if GameClock.now >= _signal_expires_at:
			_enter_retreat("前往信号点受阻，友军回营集结")
			EventBus.alert.emit("前往信号点受阻，友军回营集结", _attack_point)
			return
		var cleared: bool = not is_instance_valid(_signal_camp) or _signal_camp.is_captured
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
				_signal_squad.clear()
				_start_attack_window()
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
		_no_attack_before = GameClock.now + regroup_seconds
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
	_signal_squad.clear()
	_signal_camp = null
	defend_point = Vector2.ZERO
	_signal_reached_at = -1.0
	_attack_point_is_signal = false
	_set_state(State.GATHER, reason)


func _enter_attack(point: Vector2, is_signal: bool, squad: Array = []) -> void:
	_signal_squad = squad
	var attackers := squad if is_signal else _army()
	_attack_origin = attackers.size()
	_attack_point = point
	_attack_point_is_signal = is_signal
	_start_attack_window()
	_signal_reached_at = -1.0
	attack_count += 1
	_set_state(State.ATTACK, "响应进攻信号" if is_signal else "%d 个兵" % _attack_origin)
	for u in attackers:
		u.issue_attack_move(point)


func _start_attack_window() -> void:
	_attack_deadline = GameClock.now + attack_wave_seconds
	_attack_hard_stop = GameClock.now + attack_wave_limit_seconds


## 进攻信号点在营地附近（320 像素内）：点名那个营地，让部队和守卫可以互相打。
## 不点名的话，AI 的部队不主动打野怪、野怪也不主动打 AI 的部队，帮不上英雄清营
func _provoke_camp_at(point: Vector2) -> Node:
	var nearest: Node = null
	var best_distance := 320.0
	for camp in World.camps:
		if not is_instance_valid(camp) or camp.is_captured:
			continue
		var distance: float = camp.global_position.distance_to(point)
		if distance <= best_distance:
			best_distance = distance
			nearest = camp
	if nearest != null:
		nearest.provoke()
		_report("点名了 %s" % nearest.name_cn)
	return nearest


func _defend_base(point: Vector2) -> void:
	_enter_defend(point, 6.0, "基地遇袭")
	if player.team == World.TEAM_ALLY:
		EventBus.alert.emit("友军：基地遇袭，正在回防", point)


func _enter_defend(point: Vector2, hold_seconds: float, reason: String, squad: Array = []) -> void:
	_signal_squad = squad
	_signal_camp = null
	defend_point = point
	_defend_until = GameClock.now + hold_seconds
	_signal_reached_at = -1.0
	_attack_point_is_signal = false
	_no_attack_before = GameClock.now + regroup_seconds
	_set_state(State.DEFEND, reason)
	for u in (_army() if squad.is_empty() else squad):
		if not squad.is_empty() or u.global_position.distance_to(point) > 260.0:
			u.issue_attack_move(point)


func _enter_retreat(reason: String) -> void:
	_signal_squad.clear()
	_signal_camp = null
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
	var result := request_player_signal(kind, pos)
	match String(result.get("reason", "")):
		"accepted":
			if kind == "attack" and String(result.get("camp_name", "")) != "":
				EventBus.alert.emit("友军：一起打%s" % result["camp_name"], pos)
			elif kind == "attack":
				EventBus.alert.emit("友军：收到，%d 个兵赶往进攻点" % int(result.get("assigned", 0)), pos)
			else:
				EventBus.alert.emit("友军：马上回防", pos)
		"cooldown":
			EventBus.alert.emit("友军：刚收到信号，请等 %d 秒" % ceili(float(result.get("cooldown_left", 0.0))), pos)
		"insufficient":
			if state == State.RETREAT:
				_enter_gather("响应集结")
			_keep_gathering(_army())
			EventBus.alert.emit("友军：兵力不足（%d 个），先集结" % _army().size(), pos)


## 玩家信号的同步确认入口（V2-04）。返回结构化回执，正式 HeroCommand 依据它画形状，
## 不用发两次信号或重复执行。校验 → 选择编组 → 提交的顺序保证失败不改变现有命令。
func request_player_signal(kind: String, point: Vector2, request_id: int = 0) -> Dictionary:
	var result := {
		"request_id": request_id, "kind": kind, "status": "rejected", "reason": "unknown",
		"requested": point, "actual": point, "assigned": 0, "camp_name": "",
		"cooldown_left": 0.0, "message": "",
	}
	if player == null or player.team != World.TEAM_ALLY:
		result["reason"] = "no_army"
		result["message"] = "没有友军大脑"
		return result
	if kind != "attack" and kind != "defend":
		result["reason"] = "unknown"
		return result
	if not point.is_finite() or not PathGrid.rect.has_point(point):
		result["reason"] = "out_of_map"
		result["message"] = "目标在地图外"
		return result
	var remaining := signal_cooldown - (GameClock.now - _last_signal_at)
	if remaining > 0.0:
		result["reason"] = "cooldown"
		result["cooldown_left"] = remaining
		result["message"] = "友军请等 %d 秒" % ceili(remaining)
		return result
	var army := _army()
	if kind == "attack" and army.size() < min_signal_force:
		result["reason"] = "insufficient"
		result["message"] = "兵力不足 · %d/%d，先集结" % [army.size(), min_signal_force]
		return result
	# 营地点名（仅进攻）
	var camp = null
	if kind == "attack":
		camp = _find_signal_camp(point)
	var target_point: Vector2 = camp.global_position if is_instance_valid(camp) else point
	var destination = _find_signal_destination(army, target_point, kind)
	if destination == null:
		result["reason"] = "unreachable"
		result["message"] = "友军到不了这个位置"
		return result
	var actual: Vector2 = destination[0]
	var squad: Array = destination[1]
	var assigned := squad.size()
	# 提交
	_last_signal_at = GameClock.now
	result["status"] = "accepted"
	result["reason"] = "accepted"
	result["actual"] = actual
	result["assigned"] = assigned
	if kind == "attack":
		_signal_expires_at = GameClock.now + 90.0
		_signal_camp = camp
		if is_instance_valid(camp):
			camp.provoke()
			result["camp_name"] = camp.name_cn
			result["message"] = "友军 · %d 人前往【%s】" % [assigned, camp.name_cn]
		else:
			result["message"] = "友军 · %d 人赶往进攻点" % assigned
		_enter_attack(actual, true, squad)
	else:
		_enter_defend(actual, signal_hold_seconds, "响应防守信号", squad)
		result["message"] = "友军 · %d 人回防" % assigned
	return result


## 找范围内最近的未占领营地（只对进攻）。营地实现 signal_radius() 时读它，否则 320 px
func _find_signal_camp(point: Vector2) -> Node:
	var nearest: Node = null
	var best_distance := 320.0
	for camp in World.camps:
		if not is_instance_valid(camp) or camp.is_captured:
			continue
		var radius := 320.0
		if camp.has_method("signal_radius"):
			radius = float(camp.signal_radius())
		var d: float = camp.global_position.distance_to(point)
		if d <= best_distance and d <= radius:
			best_distance = d
			nearest = camp
	return nearest


## 可达落点：目标格空闲优先用原始点，否则枚举周围 3 格内的非障碍格。
## 第一个达到人数的候选即实际落点。返回 [落点, 可达编组]。
func _find_signal_destination(army: Array, target: Vector2, kind: String):
	var need := min_signal_force if kind == "attack" else 1
	var target_cell := PathGrid.to_cell(target)
	var cells: Array = []
	if not PathGrid.is_solid(target_cell):
		cells.append(target_cell)
	for r in range(1, 4):
		for dx in range(-r, r + 1):
			for dy in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var cell := Vector2i(target_cell.x + dx, target_cell.y + dy)
				if not PathGrid.is_solid(cell):
					cells.append(cell)
				if cells.size() >= 9:
					break
			if cells.size() >= 9:
				break
		if cells.size() >= 9:
			break
	for i in cells.size():
		var cell: Vector2i = cells[i]
		var cand: Vector2 = PathGrid.cell_center(cell)
		var reachable: Array = []
		for u in army:
			var path := PathGrid.find_path(u.global_position, cand, false)
			if not path.is_empty() and path[path.size() - 1].distance_to(cand) <= 1.0:
				reachable.append(u)
		if reachable.size() >= need:
			# 目标格本身可达时，落点保留玩家原始点，不吸附到格中心
			return [target if cell == target_cell else cand, reachable]
	return null


func _live_signal_squad(army: Array) -> Array:
	var squad: Array = []
	for unit in army:
		if _signal_squad.has(unit):
			squad.append(unit)
	return squad


# ---------------------------------------------------------------------------
# 查询与指令
# ---------------------------------------------------------------------------

## 该势力全部战斗单位（不含工人、不含英雄；波次导演的驻军和波次的兵也不算，V3-11）
func _army() -> Array:
	var result: Array = []
	if player == null:
		return result
	for u in World.alive_units_of(player):
		if u.stats.kind == "unit" and not u.scripted:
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


## 敌军确实接战或有一队敌兵逼近时才回防。一个路过的苦工、落单待命的兵和野怪不算。
func _threat_point():
	var center := _base_center()
	var nearest: Node = null
	var best_distance := defend_radius
	var force := 0
	for u in UnitGrid.query(center, defend_radius + 16.0):
		if not _is_invader(u) or u.dead or u.stats.kind == "worker":
			continue
		var distance: float = u.global_position.distance_to(center)
		if distance > defend_radius:
			continue
		if u.is_attacking() and u.attack_target.player == player \
				and u.attack_target.global_position.distance_to(center) <= defend_radius:
			return u.global_position
		force += 1
		if distance <= best_distance:
			best_distance = distance
			nearest = u
	if nearest != null and force >= min_threat_force:
		return nearest.global_position
	if GameClock.now - _last_base_hit_at <= 6.0:
		return _last_base_hit_pos
	return null


func _is_invader(unit) -> bool:
	return is_instance_valid(unit) and unit.player != null and unit.player.team != World.TEAM_NEUTRAL \
		and World.is_hostile(player, unit.player)


func _on_base_damaged(target: Node, amount: float, source: Node) -> void:
	if amount <= 0.0 or target.player != player or not _is_invader(source):
		return
	var center := _base_center()
	if target.global_position.distance_to(center) > defend_radius:
		return
	var new_attack := GameClock.now - _last_base_hit_at > 6.0
	_last_base_hit_at = GameClock.now
	_last_base_hit_pos = source.global_position
	if new_attack and player.team == World.TEAM_ALLY and _army().is_empty():
		EventBus.alert.emit("友军基地受到攻击", _last_base_hit_pos)


func _on_building_died(building: Node, killer) -> void:
	if state == State.ATTACK and not _attack_point_is_signal and building.is_constructed \
			and World.is_hostile(player, building.player) and is_instance_valid(killer) \
			and killer.player == player:
		_attack_deadline = GameClock.now + attack_wave_seconds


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
		if not is_instance_valid(b) or b.dead or b.player == null or b.stats.is_marker \
				or not World.is_hostile(player, b.player):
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


## 状态和人数，不带坐标（V3-22：「友军」面板用；坐标对玩家没有意义）
func status_summary() -> String:
	return "%s · %d 人" % [state_name(), _army().size()]


## 存档（V3-19B）：状态、进攻次数、各个截止时刻、进攻点 / 防守点 / 集结点、
## 信号小队（写出生号）、点名的营地（写实例 ID）、主基地的占地。
## 截止时刻都按"开局算起的游戏时钟读数"存（读档时时钟先被设成存档时刻，直接放回去就对）；
## 里面的 -INF 存成哨兵值 -1e30（JSON 写不了无穷大）
func snapshot() -> Dictionary:
	var squad := []
	for unit in _signal_squad:
		if is_instance_valid(unit) and not unit.dead:
			squad.append(int(unit.spawn_index))
	var data := {
		"state": state, "attack_count": attack_count, "attack_origin": _attack_origin,
		"attack_point": [_attack_point.x, _attack_point.y],
		"attack_point_is_signal": _attack_point_is_signal,
		"defend_point": [defend_point.x, defend_point.y],
		"rally_point": [rally_point.x, rally_point.y],
		"signal_squad": squad,
		"signal_camp": String(_signal_camp.camp_instance_id) if is_instance_valid(_signal_camp) else "",
		"attack_deadline": _save_time(_attack_deadline), "attack_hard_stop": _save_time(_attack_hard_stop),
		"signal_reached_at": _save_time(_signal_reached_at), "signal_expires_at": _save_time(_signal_expires_at),
		"defend_until": _save_time(_defend_until), "no_attack_before": _save_time(_no_attack_before),
		"retreat_started_at": _save_time(_retreat_started_at), "last_signal_at": _save_time(_last_signal_at),
		"last_base_hit_at": _save_time(_last_base_hit_at),
		"last_base_hit_pos": [_last_base_hit_pos.x, _last_base_hit_pos.y],
	}
	if is_instance_valid(hall):
		data["hall_cells"] = [hall.cells.position.x, hall.cells.position.y,
			hall.cells.size.x, hall.cells.size.y]
	return data


## 读档照着放回去。直接写状态（不走 _set_state：那会发信号、写战报）。
## 主基地换成放回来的新建筑（搭关卡的那座已经撤了）。状态是进攻 / 防守 / 响应信号的，
## 给部队重新下一次命令（读档后它们都是刚放回来的、手上没有活）
func restore(data: Dictionary) -> void:
	if data.is_empty() or player == null:
		return
	state = int(data.get("state", State.GATHER))
	attack_count = int(data.get("attack_count", 0))
	_attack_origin = int(data.get("attack_origin", 0))
	_attack_point = _load_vec(data.get("attack_point"))
	_attack_point_is_signal = bool(data.get("attack_point_is_signal", false))
	defend_point = _load_vec(data.get("defend_point"))
	rally_point = _load_vec(data.get("rally_point"))
	_signal_squad = []
	for index in data.get("signal_squad", []):
		var unit = World.unit_by_index(int(index))
		if unit != null:
			_signal_squad.append(unit)
	_signal_camp = null
	var camp_id := String(data.get("signal_camp", ""))
	if camp_id != "":
		for camp in World.camps:
			if is_instance_valid(camp) and String(camp.camp_instance_id) == camp_id:
				_signal_camp = camp
				break
	_attack_deadline = _load_time(data.get("attack_deadline"))
	_attack_hard_stop = _load_time(data.get("attack_hard_stop"))
	_signal_reached_at = _load_time(data.get("signal_reached_at"))
	_signal_expires_at = _load_time(data.get("signal_expires_at"))
	_defend_until = _load_time(data.get("defend_until"))
	_no_attack_before = _load_time(data.get("no_attack_before"))
	_retreat_started_at = _load_time(data.get("retreat_started_at"))
	_last_signal_at = _load_time(data.get("last_signal_at"))
	_last_base_hit_at = _load_time(data.get("last_base_hit_at"))
	_last_base_hit_pos = _load_vec(data.get("last_base_hit_pos"))
	var cells: Array = data.get("hall_cells", [])
	if cells.size() == 4:
		for b in World.buildings:
			if is_instance_valid(b) and not b.dead \
					and b.cells == Rect2i(int(cells[0]), int(cells[1]), int(cells[2]), int(cells[3])):
				hall = b
				break
	match state:
		State.ATTACK:
			var attackers := _live_signal_squad(_army()) if _attack_point_is_signal else _army()
			for u in attackers:
				u.issue_attack_move(_attack_point)
		State.DEFEND:
			var squad := _live_signal_squad(_army()) if not _signal_squad.is_empty() else _army()
			for u in squad:
				u.issue_attack_move(defend_point)
		State.RETREAT:
			for u in _army():
				u.issue_move(rally_point)


## -INF 存成哨兵值（JSON 写不了无穷大）；比它还小（或相等）的读回来就是 -INF
func _save_time(value: float) -> float:
	return -1.0e30 if not is_finite(value) else value


func _load_time(value) -> float:
	var v := float(value)
	return -INF if v <= -1.0e29 else v


func _load_vec(raw) -> Vector2:
	if not (raw is Array) or (raw as Array).size() < 2:
		return Vector2.ZERO
	return Vector2(float(raw[0]), float(raw[1]))
