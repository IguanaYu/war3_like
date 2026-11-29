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


## 关卡配置（data/levels.json 的 sides.X.army）可以覆盖的参数，按类型分开，覆盖时好转换
const INT_FIELDS := ["attack_size", "attack_size_t2", "min_signal_force", "hero_assist_bonus"]
const FLOAT_FIELDS := ["think_interval", "defend_radius", "retreat_ratio", "retreat_ratio_with_hero",
	"regroup_seconds", "signal_hold_seconds", "signal_cooldown"]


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
	if is_signal:
		_provoke_camp_at(point)
	for u in _army():
		u.issue_attack_move(point)


## 进攻信号点在营地附近（320 像素内）：点名那个营地，让部队和守卫可以互相打。
## 不点名的话，AI 的部队不主动打野怪、野怪也不主动打 AI 的部队，帮不上英雄清营
func _provoke_camp_at(point: Vector2) -> void:
	for camp in World.camps:
		if is_instance_valid(camp) and not camp.is_captured and camp.global_position.distance_to(point) <= 320.0:
			camp.provoke()
			_report("点名了 %s" % camp.name_cn)
			EventBus.alert.emit("友军：一起打%s" % camp.name_cn, camp.global_position)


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


## 基地附近（defend_radius 内）有没有敌方的单位。有就返回它的位置，没有返回 null。
## 野怪不算：守卫只会待在营地附近，把它们当威胁会让部队跑去清营，奖励就被 AI 拿走了（PR7 修复）
func _threat_point():
	var center := _base_center()
	var best = null
	var best_dist := defend_radius
	for u in UnitGrid.query(center, defend_radius + 16.0):
		if u.dead or u.player == null or u.player.team == World.TEAM_NEUTRAL \
				or not World.is_hostile(player, u.player):
			continue
		var d: float = u.global_position.distance_to(center)
		if d < best_dist:
			best_dist = d
			best = u
	return best.global_position if best != null else null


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
