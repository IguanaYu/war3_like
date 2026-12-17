extends Node
## 清营单挑里的“玩家”（数值平衡验证用，不是玩法功能）：按一种写死的打法替英雄下命令。
## 入口是 tools/camp_duel.gd，逻辑在 scripts/dev/duel_runner.gd。
## 只走玩家的正式入口（issue_move / issue_attack / issue_attack_move / cast_skill），不改英雄、
## 守卫、营地的任何状态。每 think_seconds “操作”一次，模拟人的反应快慢；每一次操作有 fumble 的
## 可能“点空了”（这一次什么都不做），模拟人的失误。两者都用工具自己的随机数，不碰 World.rng。
##
## 打法（tactic）：
##   amove          A 地板：开局往营地中心攻击移动一次，之后什么都不做，不放技能
##   amove_skills   A 地板 + 有技能就放（冷却好就放，不看时机），闲下来继续攻击移动
##   kite           风筝（远程英雄）：打一下退一下，不让近战守卫贴身；不放技能
##   kite_skills    风筝 + 看时机放技能
## 近战英雄没有风筝可言：kite / kite_skills 对近战英雄按“会看时机的 amove_skills”打，
## 但雷霆一击把守卫减速以后会打一下退一下。带帮手（help_units）时帮手一直进攻移动到营地。
##
## 风筝的规矩（每一步按顺序判，命中一条就做完这一下为止）：
##   1 近战守卫进了“它的攻击距离 + 两次操作之间它走得过来的路 + 40 像素”：退 150 像素
##     （反应越慢，这条界线越远，所以慢的人也不会因为来不及反应而白挨打，慢的代价是打得少）
##   2 守卫在射程里、冷却好了：开火
##   3 冷却没好、守卫正在追：边退边等（不朝它走）
##   4 守卫够不着：它在朝我来就原地等它进射程；没在追（在槽位上站着）就走到射程边上
## 圈里退无可退就退出追击圈（守卫追到边界就回头）。远程守卫（巨魔猎头者）射程和大法师一样，
## 躲不开，只能对射——风筝对它们没有优势，这是有意的。

const MELEE_RANGE := 100.0          # 攻击距离不超过它的算近战（同 unit.gd）
const STEP_BACK := 150.0            # 守卫贴身时每次后退走多远
const WAIT_BACK := 90.0             # 等冷却时每次往后挪多少
const SLOW_GAP := 110.0             # 近战英雄打被减速的守卫时想保持的距离
const BLIZZARD_SAFE := 130.0        # 引导暴风雪时，最近的守卫至少这么远（引导的 1 秒里贴不了身）

var hero: Node = null
var camp: Node = null
var tactic := ""
var think_seconds := 0.25
var fumble := 0.0                   # 每一次操作点空了的概率（0 到 1）
var help_units: Array = []          # 帮手（队友的兵），开打时进攻移动到营地，闲下来再叫一次
var started := false
var casts := 0                      # 这一场放了几次技能（记录用）
var fumbles := 0                    # 这一场点空了几次（记录用）

var _next_think := 0.0
var _rng := RandomNumberGenerator.new()


func setup(hero_node: Node, camp_node: Node, tactic_name: String, think: float, fumble_chance: float,
		help: Array, seed_value: int) -> void:
	hero = hero_node
	camp = camp_node
	tactic = tactic_name
	think_seconds = think
	fumble = fumble_chance
	help_units = help
	started = false
	casts = 0
	fumbles = 0
	_rng.seed = seed_value


func start() -> void:
	started = true
	_next_think = GameClock.now
	if tactic == "amove" or tactic == "amove_skills":
		_attack_move_to_camp()
	_order_help()


func stop() -> void:
	started = false


func _physics_process(_delta: float) -> void:
	if not started or hero == null or not is_instance_valid(hero) or hero.dead:
		return
	if camp == null or not is_instance_valid(camp) or camp.is_captured:
		return
	if GameClock.now < _next_think:
		return
	_next_think = GameClock.now + think_seconds
	_order_help()
	if fumble > 0.0 and _rng.randf() < fumble:
		fumbles += 1
		return
	if tactic == "amove_skills":
		_think_amove_skills(false)
	elif tactic == "kite":
		_think_kite(false)
	elif tactic == "kite_skills":
		_think_kite(true)


# ---------------------------------------------------------------------------
# 几种打法
# ---------------------------------------------------------------------------

func _attack_move_to_camp() -> void:
	if hero != null and is_instance_valid(hero) and not hero.dead and camp != null and is_instance_valid(camp):
		hero.issue_attack_move(camp.global_position)


## A 地板 + 技能：引导暴风雪的时候不打断；放了技能这一下到此为止；
## 手上没有目标了（闲下来）就再往营地中心攻击移动
func _think_amove_skills(smart: bool) -> void:
	if hero.channel_count() > 0:
		return
	if _cast_skills(smart):
		return
	var target = hero.attack_target
	if target == null or not is_instance_valid(target) or target.dead:
		var nearest = _nearest(_hittable())
		if nearest != null and hero.stats.attack_range_px <= MELEE_RANGE:
			hero.issue_attack(nearest)   # 近战：走到最近的守卫跟前打，不一头扎进营地中间
		elif hero.state != hero.State.ATTACK_MOVE:
			_attack_move_to_camp()


## 风筝（远程英雄）。近战英雄转到 _think_melee。规矩见文件头
func _think_kite(smart: bool) -> void:
	if hero.stats.attack_range_px <= MELEE_RANGE:
		_think_melee(smart)
		return
	if hero.channel_count() > 0:
		return
	if smart and _cast_skills(true):
		return
	var hittable := _hittable()
	var nearest = _nearest(hittable)
	var d_near := _dist(nearest)
	var ready: bool = hero._cooldown_left <= think_seconds + 0.02
	# 1 近战守卫贴身：先退
	var threat = _nearest_melee_threat(hittable)
	if threat != null:
		_back_off(threat, STEP_BACK)
		return
	if nearest == null:
		return                      # 守卫都在回巢（打不掉血）：等它们站定
	# 2 守卫在射程里、这一下打得出去：开火
	if ready and d_near <= hero.stats.attack_range_px - 10.0:
		if hero.attack_target != nearest:
			hero.issue_attack(nearest)
		return
	# 3 冷却没好、守卫在附近（多半正在追）：边退边等
	if not ready and d_near < hero.stats.attack_range_px + 140.0:
		if hero.state != hero.State.MOVE:
			_back_off(nearest, WAIT_BACK)
		return
	# 4 守卫够不着：它在朝我来、冷却也好了，就原地等它进射程（不迎上去，省得冲过头）；
	#   没在追（站在槽位上）就走到射程边上（站在营地外侧、追击圈里）
	if d_near > hero.stats.attack_range_px - 25.0:
		if ready and nearest.attack_target == hero and d_near <= hero.stats.attack_range_px + 80.0:
			return
		_approach(nearest)
	# 其余：冷却好了、守卫正在进射程：原地等它进来


## 近战英雄：照 amove_skills 打；雷霆一击把身边的守卫减速以后，趁它们慢打一下退一下
func _think_melee(smart: bool) -> void:
	if _dodge_stomp():
		return
	var slowed: Array = []
	for g in _hittable():
		if g.is_slowed() and g.global_position.distance_to(hero.global_position) <= 170.0:
			slowed.append(g)
	if slowed.is_empty():
		_think_amove_skills(smart)
		return
	var nearest = _nearest(slowed)
	var d := _dist(nearest)
	if hero._cooldown_left > think_seconds + 0.02 and d < SLOW_GAP:
		_back_off(nearest, 110.0)
	elif hero.attack_target != nearest:
		hero.issue_attack(nearest)


# ---------------------------------------------------------------------------
# 技能
# ---------------------------------------------------------------------------

## 放一个技能，放成了返回真。smart = 会玩的人（看时机）；否则冷却好就放。
## 召唤物什么时候都放；暴风雪要英雄站在追击圈里（圈外的冰雨打不掉守卫的血）
func _cast_skills(smart: bool) -> bool:
	var living := _living()
	if living.is_empty():
		return false
	var hittable := _hittable()
	var nearest = _nearest(hittable if not hittable.is_empty() else living)
	var inside_leash: bool = hero.global_position.distance_to(camp.global_position) <= camp.leash_radius - 10.0
	for i in hero.skill_count():
		# 只问“学会了没有、冷却好没有、蓝够不够”。can_cast(i) 不带目标时等于问“能不能对地图原点放”，
		# 离原点超过射程就永远是假（代打机器人以前就栽在这里）
		if hero.skill_level(i) <= 0 or not hero.cannot_cast_reason(i, null, null).is_empty():
			continue
		var data = hero.skill_data(i)
		if data.key == "water_elemental":
			if hero.cast_skill(i):
				casts += 1
				return true
		elif data.key == "blizzard":
			if not inside_leash or nearest == null:
				continue
			var radius: float = hero.skill_radius(data)
			var point: Variant = _blizzard_point(living, radius)
			if point == null:
				continue
			if smart:
				# 守卫正在往这边冲、离得近：引导的 1 秒里会被贴身，不放；
				# 至少要盖住两个（只剩一个守卫时那一个也要在远处）
				var near_d := _dist(_nearest(hittable))
				if near_d < BLIZZARD_SAFE:
					continue
				if _covered(living, point, radius) < 2 and near_d < 2.0 * BLIZZARD_SAFE:
					continue
			if hero.can_cast(i, point) and hero.cast_skill(i, point):
				casts += 1
				return true
		elif data.key == "storm_bolt":
			var p: Dictionary = data.params(hero.skill_level(i))
			var target = _bolt_target(hittable, float(data.range_px), float(p.get("damage", 0.0)))
			if target != null and hero.cast_skill(i, target.global_position, target):
				casts += 1
				return true
		elif data.key == "thunder_clap":
			var close := _count_within(hittable, hero.skill_radius(data) * 0.9)
			if close >= (2 if smart else 1) and hero.cast_skill(i):
				casts += 1
				return true
		elif data.key == "avatar":
			if smart and hero.hp / hero.max_hp() < 0.6 and _count_within(living, 260.0) >= 2 and hero.cast_skill(i):
				casts += 1
				return true
	return false


## 暴风雪的落点：盖住最多活守卫的那个守卫的位置，一样多时取离英雄近的；没有活守卫返回 null
func _blizzard_point(living: Array, radius: float) -> Variant:
	var best: Variant = null
	var best_count := -1
	var best_d := INF
	for g in living:
		var center: Vector2 = g.global_position
		var count := _covered(living, center, radius)
		var d: float = center.distance_to(hero.global_position)
		if count > best_count or (count == best_count and d < best_d):
			best_count = count
			best = center
			best_d = d
	return best


func _covered(list: Array, center: Vector2, radius: float) -> int:
	var n := 0
	for g in list:
		if g.global_position.distance_to(center) <= radius:
			n += 1
	return n


## 风暴之锤打谁：打得着的里面先挑一锤能砸死的，其次挑血最多的（深渊领主、豺狼人卫兵这种
## 威胁最大的），一样时挑最近的。锤子的伤害按技能这一级的 damage 算
func _bolt_target(hittable: Array, cast_range: float, damage: float):
	var best = null
	var best_rank := -1
	var best_hp := -1.0
	var best_d := INF
	for g in hittable:
		var d: float = g.global_position.distance_to(hero.global_position)
		if d > cast_range:
			continue
		var rank := 1 if g.hp <= damage else 0
		var top: float = g.max_hp()
		if rank > best_rank or (rank == best_rank and (top > best_hp or (top == best_hp and d < best_d))):
			best = g
			best_rank = rank
			best_hp = top
			best_d = d
	return best


## 看到踩地板的圈就走出去（和代打机器人一样）。用了返回真
func _dodge_stomp() -> bool:
	for g in _living():
		var warning: Dictionary = g.camp_stomp_warning()
		if warning.is_empty():
			continue
		var center: Vector2 = warning["center"]
		var radius: float = warning["radius"]
		var to_hero: Vector2 = hero.global_position - center
		if to_hero.length() > radius - 12.0:
			continue
		var dir: Vector2 = to_hero.normalized() if to_hero.length() > 0.01 else Vector2.DOWN
		hero.issue_move(center + dir * (radius + 50.0))
		return true
	return false


func _count_within(list: Array, radius: float) -> int:
	var n := 0
	for g in list:
		if g.global_position.distance_to(hero.global_position) <= radius:
			n += 1
	return n


# ---------------------------------------------------------------------------
# 走位
# ---------------------------------------------------------------------------

## 走到射程边上：站在目标外侧（营地的那一边）、不站出追击圈
func _approach(target) -> void:
	var away: Vector2 = target.global_position - camp.global_position
	if away.length() < 1.0:
		away = hero.global_position - camp.global_position
	if away.length() < 1.0:
		away = Vector2.DOWN
	var p: Vector2 = target.global_position + away.normalized() * (hero.stats.attack_range_px - 25.0)
	var to_center: Vector2 = p - camp.global_position
	var max_r: float = camp.leash_radius - 20.0
	if to_center.length() > max_r:
		p = camp.global_position + to_center.normalized() * max_r
	if hero.global_position.distance_to(p) > 12.0:
		hero.issue_move(p)


## 往离身边的近战守卫更远的方向退 step 像素，但尽量留在追击圈里：每 10 度试一个方向，
## 去掉朝着的方向、出了圈的、撞障碍的，剩下的里挑“退完以后离最近的近战守卫最远”的那个。
## 在圈边上时这样自然变成贴着圈往一侧绕（守卫在后面追不上），而不是一步跨出圈。
## 圈里退无可退才退出追击圈（守卫追到边界就回头）
func _back_off(threat, step: float) -> void:
	var center: Vector2 = camp.global_position
	var max_r: float = camp.leash_radius - 20.0
	var away: Vector2 = hero.global_position - (threat.global_position if threat != null and is_instance_valid(threat) else center)
	if away.length() < 1.0:
		away = Vector2.DOWN
	away = away.normalized()
	var threats: Array = []
	for g in _hittable():
		if g.stats.attack_range_px <= MELEE_RANGE and g.global_position.distance_to(hero.global_position) <= 330.0:
			threats.append(g)
	if threats.is_empty() and threat != null and is_instance_valid(threat):
		threats.append(threat)
	var best_offset := Vector2.ZERO
	var best_score := -1.0
	for i in 36:
		var dir := Vector2.from_angle(TAU * float(i) / 36.0)
		if dir.dot(away) < -0.34:
			continue
		var offset := dir * step
		var p: Vector2 = hero.global_position + offset
		if p.distance_to(center) > max_r or PathGrid.is_solid_at(p) 				or PathGrid.is_solid_at(hero.global_position + offset * 0.5):
			continue
		var score := 1e9
		for g in threats:
			score = minf(score, p.distance_to(g.global_position))
		if score > best_score:
			best_score = score
			best_offset = offset
	if best_offset != Vector2.ZERO:
		hero.issue_move(hero.global_position + best_offset)
		return
	var out: Vector2 = hero.global_position - center
	if out.length() < 1.0:
		out = -away
	hero.issue_move(center + out.normalized() * (camp.leash_radius + 60.0))


## 帮手：手上没有目标的，再下一次进攻移动（往营地中心）
func _order_help() -> void:
	for u in help_units:
		if not is_instance_valid(u) or u.dead:
			continue
		var t = u.attack_target
		if t == null or not is_instance_valid(t) or t.dead:
			if u.state != u.State.ATTACK_MOVE and camp != null and is_instance_valid(camp):
				u.issue_attack_move(camp.global_position)


# ---------------------------------------------------------------------------
## 查询
# ---------------------------------------------------------------------------

## 活着的守卫
func _living() -> Array:
	var out: Array = []
	if camp == null or not is_instance_valid(camp):
		return out
	for g in camp.guards:
		if is_instance_valid(g) and not g.dead:
			out.append(g)
	return out


## 现在打得到血的守卫（回巢途中的守卫免疫伤害，不算）
func _hittable() -> Array:
	var out: Array = []
	for g in _living():
		if not g.camp_guard_returning:
			out.append(g)
	return out


func _nearest(list: Array):
	var best = null
	var best_d := INF
	for g in list:
		var d: float = g.global_position.distance_to(hero.global_position)
		if d < best_d:
			best_d = d
			best = g
	return best


## 离英雄最近的、已经贴身的近战守卫；没有返回 null。
## “贴身”= 进了它的攻击距离 + 两次操作之间它走得过来的路 × 1.2 + 40 像素
func _nearest_melee_threat(hittable: Array):
	var best = null
	var best_d := INF
	for g in hittable:
		if g.stats.attack_range_px > MELEE_RANGE:
			continue
		var d: float = g.global_position.distance_to(hero.global_position)
		var danger: float = g.stats.attack_range_px + g.stats.move_speed_px * think_seconds * 1.2 + 40.0
		if d <= danger and d < best_d:
			best_d = d
			best = g
	return best


func _dist(a) -> float:
	return INF if a == null or not is_instance_valid(a) else a.global_position.distance_to(hero.global_position)
