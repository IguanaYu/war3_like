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
## 会玩的人带帮手（队友的兵，或自己的召唤物）时不会自己第一个冲进去（风筝类打法）：
##   开场  先走到营地圈外的一个站位等着：离最近的守卫站位刚好比英雄自己的索敌范围远一点
##         （站近了英雄一闲下来就会自己开火，远程守卫也够得着）。队友的兵自己去上；
##         法师快到站位时（还在走）放召唤物：它们在身边 80 像素内落地，离守卫的站位进了它们的
##         索敌范围（240）才会自己去打。有守卫缠上帮手（或者来打英雄了）才上去。
##         带的是队友的兵最多等 ENGAGE_WAIT 秒；带的是召唤物，到了站位只等 SUMMON_WAIT 秒，
##         召唤物没去找守卫（落点偏了）就照常打（英雄带头）。
##   打谁  帮手还活着、还有守卫没事干的时候英雄不出手：每一下伤害都会把攻击者告诉全体守卫，
##         没事干的守卫会丢下帮手冲英雄来。等帮手把它们都缠住了再打。
##         范围技能（暴风雪、雷霆一击）、风暴之锤、大招都守这条规矩；大招（天神下凡）在上去之前先放
##         （加的血和甲要一开始就在身上，蓝也先留给它）。
##   退    往闲着的召唤物那边退，追过来的守卫进了它们的索敌范围它们就会出手。
## 帮手都倒了就照常打最近的。近战的“打一下退一下”只在没有帮手顶着、守卫全是近战时用。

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
const ENGAGE_WAIT := 10.0           # 带帮手的开场：最多等这么多秒让帮手接住守卫
const HOLD_GAP := 40.0              # 等的时候至少站在营地圈外多远
const ACQUIRE_CLEAR := 250.0        # 站位离每个守卫的站位至少这么远（英雄和召唤物的索敌范围是 240）
const RELEASE_BEFORE := 14.0        # 快到站位时（还差这么远）放召唤物：那时还在走，站着放完一闲下来就会自己开火
const SUMMON_WAIT := 2.5            # 到了站位只等这么久看召唤物去不去找守卫；没去就照常打（英雄带头）

var hero: Node = null
var camp: Node = null
var tactic := ""
var think_seconds := 0.25
var fumble := 0.0                   # 每一次操作点空了的概率（0 到 1）
var help_units: Array = []          # 帮手（队友的兵），开打时进攻移动到营地，闲下来再叫一次
var started := false
var trace_seconds := 0.0            # 过程追踪：隔多少秒打一行（0 不打）；duel_runner.gd 从 --trace 设
var casts := 0                      # 这一场放了几次技能（记录用）
var fumbles := 0                    # 这一场点空了几次（记录用）

var _next_think := 0.0
var _rng := RandomNumberGenerator.new()
var _next_trace := 0.0
var _hold_until := 0.0               # 开场等帮手接到哪一刻为止
var _arrived := false                # 开场：走到站位了没有
var _help_engaged := false           # 帮手（或英雄自己）已经被守卫缠上了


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
	_help_engaged = false
	_arrived = false
	_hold_until = GameClock.now + ENGAGE_WAIT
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
	if trace_seconds > 0.0 and GameClock.now >= _next_trace:
		_next_trace = GameClock.now + trace_seconds
		_trace()
	if GameClock.now < _next_think:
		return
	_next_think = GameClock.now + think_seconds
	_order_help()
	if fumble > 0.0 and _rng.randf() < fumble:
		fumbles += 1
		return
	if tactic.begins_with("kite") and _wait_for_help():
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
		var targets := _targets()
		if targets.is_empty() or (smart and not _may_hit()):
			return                      # 帮手还没把守卫都缠住：等着，别去惹没事干的守卫
		var nearest = _nearest(targets)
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
	var targets := _targets()
	var nearest = _nearest(targets)
	var d_near := _dist(nearest)
	var ready: bool = hero._cooldown_left <= think_seconds + 0.02
	# 1 近战守卫贴身：先退
	var threat = _nearest_melee_threat(hittable)
	if threat != null:
		_back_off(threat, STEP_BACK)
		return
	if nearest == null:
		return                      # 守卫都在回巢（打不掉血）：等它们站定
	if smart and not _may_hit():
		return                      # 帮手还没把守卫都缠住：先不打（打了没事干的守卫就冲英雄来了）
	# 2 守卫在射程里、这一下打得出去：开火
	if ready and d_near <= hero.stats.attack_range_px - 10.0:
		if hero.attack_target != nearest:
			hero.issue_attack(nearest)
		return
	# 3 冷却没好、守卫在附近又在追我：边退边等（守卫在打帮手的，不用退，站着打）
	if not ready and d_near < hero.stats.attack_range_px + 140.0 and nearest.attack_target == hero:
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
	if not _has_ranged_guard() and not _screens_alive():
		for g in _targets():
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
## 召唤物什么时候都放；暴风雪要英雄站在追击圈里（圈外的冰雨打不掉守卫的血）。
## 帮手还活着、还有守卫没被缠住的时候，范围技能和锤子不去惹那些没事干的守卫
func _cast_skills(smart: bool) -> bool:
	var living := _living()
	if living.is_empty():
		return false
	var hittable := _hittable()
	var targets := _targets()
	var nearest = _nearest(hittable if not hittable.is_empty() else living)
	var inside_leash: bool = hero.global_position.distance_to(camp.global_position) <= camp.leash_radius - 10.0
	var keep_idle: bool = smart and not _may_hit()
	# 大招（天神下凡）先放：加的血和甲要一开始就在身上，蓝也先留给它，不然放完锤子和雷霆就没蓝了。
	# 会玩的人在上去之前放（身边已经有守卫、或者守卫都被帮手缠住了）；不会玩的照旧血少了才放
	if smart and _cast_ultimate(keep_idle):
		return true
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
			if not inside_leash or nearest == null or keep_idle:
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
			if targets.is_empty() or keep_idle:
				continue
			var p: Dictionary = data.params(hero.skill_level(i))
			var target = _bolt_target(targets, float(data.range_px), float(p.get("damage", 0.0)))
			if target != null and hero.cast_skill(i, target.global_position, target):
				casts += 1
				return true
		elif data.key == "thunder_clap":
			var close := _count_within(hittable, hero.skill_radius(data) * 0.9)
			if close >= (2 if smart else 1) and not keep_idle and hero.cast_skill(i):
				casts += 1
				return true
		elif data.key == "avatar":
			if hero.hp / hero.max_hp() < 0.6 and _count_within(living, 260.0) >= 2 and hero.cast_skill(i):
				casts += 1
				return true
	return false


## 会玩的人放大招（天神下凡）：帮手把守卫都缠住了、英雄要上了，或者已经有守卫贴到英雄身边来了。
## 放成了返回真
func _cast_ultimate(keep_idle: bool) -> bool:
	if keep_idle:
		return false
	for i in hero.skill_count():
		if hero.skill_level(i) <= 0 or not hero.cannot_cast_reason(i, null, null).is_empty():
			continue
		var data = hero.skill_data(i)
		if not bool(data.ultimate):
			continue
		var close := _count_within(_hittable(), 320.0)
		if (close >= 2 and _may_hit()) or _count_within(_hittable(), 150.0) >= 1:
			if hero.cast_skill(i):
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
		if p.distance_to(center) > max_r or PathGrid.is_solid_at(p) or PathGrid.is_solid_at(hero.global_position + offset * 0.5):
			continue
		var score := 1e9
		for g in threats:
			score = minf(score, p.distance_to(g.global_position))
		# 身后有闲着的召唤物：往它们那边退，追过来的守卫进了它们的索敌范围它们就会出手
		for u in _idle_summons():
			score -= maxf(0.0, p.distance_to(u.global_position) - 120.0) * 0.6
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


## 带帮手的开场（规矩见文件头）：走到营地圈外的站位等着，帮手先去接守卫。这一下还要等返回真。
## 有守卫缠上别人或英雄了就不再等。等的上限：带的是召唤物时，到了站位只等 SUMMON_WAIT 秒
## （召唤物没去找守卫就照常打，英雄带头）；带的是队友的兵时最多等 ENGAGE_WAIT 秒
func _wait_for_help() -> bool:
	if _help_engaged or GameClock.now >= _hold_until or not _has_help():
		return false
	var center: Vector2 = camp.global_position
	var out: Vector2 = hero.global_position - center
	if out.length() < 1.0:
		out = Vector2.UP
	# 站位：从营地圈外一点点往外来，取“离最近的守卫站位还有 ACQUIRE_CLEAR”的那一圈
	# （英雄自己的索敌范围是 240：站得再近，一闲下来就会自己开火）
	var dir: Vector2 = out.normalized()
	var hold_r: float = camp.arena_radius + HOLD_GAP
	for g in _living():
		hold_r = maxf(hold_r, center.distance_to(_slot_of(g)) + ACQUIRE_CLEAR)
	while hold_r > camp.arena_radius + HOLD_GAP and _dist_to_slots(center + dir * hold_r) >= ACQUIRE_CLEAR:
		hold_r -= 5.0
	hold_r += 5.0
	var p: Vector2 = center + dir * hold_r
	if hero.global_position.distance_to(p) > 16.0:
		# 快到站位了（还在走，走着不会自己开火）：放召唤物。它们在身边 80 像素内落地，离守卫的站位进了
		# 它们的索敌范围（240）才会自己去打；落点偏了也不要紧，等一会儿没动静就照常打
		if hero.global_position.distance_to(p) <= RELEASE_BEFORE:
			_cast_summons()
		if hero.state != hero.State.MOVE:
			hero.issue_move(p)
		return true
	if not _arrived:
		_arrived = true
		_hold_until = minf(_hold_until, GameClock.now + (ENGAGE_WAIT if not help_units.is_empty() else SUMMON_WAIT))
	_cast_summons()
	if _screens_alive() or _hero_engaged():
		_help_engaged = true
		return false
	return true


## 有帮手可等：带了队友的兵，或者学了召唤技能
func _has_help() -> bool:
	if not help_units.is_empty():
		return true
	for i in hero.skill_count():
		if hero.skill_level(i) > 0 and hero.skill_data(i).summon_key != "":
			return true
	return false


## 守卫的站位（营地里的槽位；回巢以后是它实际站的地方）
func _slot_of(g) -> Vector2:
	return g.guard_pos


## 闲着的召唤物（手里没有目标的）
func _idle_summons() -> Array:
	var out: Array = []
	for u in hero.summons:
		if not is_instance_valid(u) or u.dead:
			continue
		var t = u.attack_target
		if t == null or not is_instance_valid(t) or t.dead:
			out.append(u)
	return out


## 一个点离最近的活守卫站位多远
func _dist_to_slots(point: Vector2) -> float:
	var best := INF
	for g in _living():
		best = minf(best, point.distance_to(_slot_of(g)))
	return best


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


## 该打谁：有守卫正被别人（帮手、召唤物）缠着时只打这些——守卫盯着当前目标不放，打它不会把
## 没事干的守卫引过来。没有守卫被缠住、也没有帮手活着时就都打；
## 帮手还活着却还没有守卫被缠住（刚开始接）时返回空表：这一下谁都别打
func _targets() -> Array:
	var out: Array = []
	for g in _hittable():
		if _guard_focus(g) == "other":
			out.append(g)
	if out.is_empty() and not _screens_alive():
		return _hittable()
	return out


## 这个守卫现在在打谁：没事干（或者目标已经没了）返回空串；打英雄返回 "hero"；打别人返回 "other"
func _guard_focus(g) -> String:
	var t = g.attack_target
	if t == null or not is_instance_valid(t) or t.dead:
		return ""
	return "hero" if t == hero else "other"


## 有守卫正被别人缠着（帮手、召唤物在前面顶着）
func _screens_alive() -> bool:
	for g in _hittable():
		if _guard_focus(g) == "other":
			return true
	return false


## 打得着的守卫里有远程的（巨魔猎头者这种）
func _has_ranged_guard() -> bool:
	for g in _hittable():
		if g.stats.attack_range_px > MELEE_RANGE:
			return true
	return false


func _hero_engaged() -> bool:
	for g in _hittable():
		if _guard_focus(g) == "hero":
			return true
	return false


## 打得着的守卫是不是都有事干了（都被缠住了）
func _all_engaged() -> bool:
	for g in _hittable():
		if _guard_focus(g) == "":
			return false
	return true


## 这一下英雄能不能出手：每一下伤害都会把攻击者告诉全体守卫，没事干的守卫会丢下帮手冲英雄来。
## 帮手还活着、还有守卫没事干的时候不能出手，等帮手把它们都缠住
func _may_hit() -> bool:
	return not _screens_alive() or _all_engaged()


## 只放召唤技能（学会了、冷却好了就放）。放成了返回真
func _cast_summons() -> bool:
	for i in hero.skill_count():
		if hero.skill_level(i) <= 0 or not hero.cannot_cast_reason(i, null, null).is_empty():
			continue
		if hero.skill_data(i).summon_key != "" and hero.cast_skill(i):
			casts += 1
			return true
	return false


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
		if g.stats.attack_range_px > MELEE_RANGE or _guard_focus(g) == "other":
			continue
		var d: float = g.global_position.distance_to(hero.global_position)
		var danger: float = g.stats.attack_range_px + g.stats.move_speed_px * think_seconds * 1.2 + 40.0
		if d <= danger and d < best_d:
			best_d = d
			best = g
	return best


func _dist(a) -> float:
	return INF if a == null or not is_instance_valid(a) else a.global_position.distance_to(hero.global_position)


## 过程追踪（--trace）：英雄的状态，每个守卫离多远、在打谁、还剩多少血，帮手和召唤物还剩多少血、在打谁
func _trace() -> void:
	var parts: PackedStringArray = ["t=%.1f 英雄 血%.0f%% 蓝%.0f%% %s 离营地%.0f" % [
		GameClock.now, 100.0 * hero.hp / hero.max_hp(), 100.0 * hero.mana / hero.max_mana(),
		hero.State.keys()[hero.state], hero.global_position.distance_to(camp.global_position)]]
	for g in _living():
		var who: String = "回巢" if g.camp_guard_returning else String({"": "没事", "hero": "打英雄", "other": "打帮手"}.get(_guard_focus(g), "?"))
		parts.append("%s[离%.0f %s 血%.0f%%]" % [String(g.stats.name_cn), _dist(g), who, 100.0 * g.hp / g.max_hp()])
	parts.append("｜")
	var others: Array = help_units.duplicate()
	for u in hero.summons:
		if not others.has(u):
			others.append(u)
	if others.is_empty():
		parts.append("（没有帮手）")
	for u in others:
		if not is_instance_valid(u) or u.dead:
			parts.append("（倒了）")
			continue
		var t = u.attack_target
		var target := "没事" if t == null or not is_instance_valid(t) or t.dead else "打" + String(t.stats.name_cn)
		parts.append("%s[血%.0f%% %s]" % [String(u.stats.name_cn), 100.0 * u.hp / u.max_hp(), target])
	print("DUEL TRACE: " + " ".join(parts))
