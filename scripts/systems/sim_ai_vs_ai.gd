extends Node2D
## 双 AI 对战模拟：没有玩家，两个势力各自运营并交战若干分钟，打印时间线并做断言。
## 每个 PR 跑完都要重跑一遍，确认没有把已经做好的东西弄坏。
##
## 用法（在工程根目录）：
##   加速跑（无头，半分钟左右）：godot --headless --fixed-fps 60 --path . res://scenes/dev/sim_ai_vs_ai.tscn -- --minutes=12
##   带窗口观看（真实速度）：    godot --path . res://scenes/dev/sim_ai_vs_ai.tscn -- --minutes=12
##   参数：--minutes=N 模拟几分钟（默认 12）；--verbose 把每个势力的决策日志都打出来；
##         --level=KEY 跑哪一关（默认 standard，PR7 起）；--seed=N 固定随机种子（默认 20261128）
## 退出码：0 = 断言全过，1 = 有失败。
## 注意：引擎报错（SCRIPT ERROR / ERROR）不会改变退出码，跑完要自己搜一下输出里有没有。
##      这个脚本自己有解析错误时，场景就没有脚本、不会自己退出，表现为一直不结束：
##      先跑 tests/check_scripts.gd，或者给命令加超时。
##
## PR4 起双方会真正交战，断言分两类：
##   战斗类（总是检查）：发动过进攻、确实打死了人、没有单位长时间卡在赶路状态、人口不超上限
##           对局可能是一边倒的（先手的一方堵在对方家门口，对方一直防守），所以"发动过进攻"按整场算
##   运营类：升二本、训练出过二本兵、农民有活干……只在"这一方的主基地还在"时检查。
##           主基地被拆算这一方战败，运营类检查跳过并打印战况。
##           打仗会死人，所以"出过二本兵""养过 12 个农民"按累计算，不按最后一刻还活着的算
##   "建成了二本建筑"按整场检查（至少一方建成）：被打到家门口的一方要先出兵防守，来不及盖

const LevelBuilder := preload("res://scripts/systems/level_builder.gd")

## 一个战斗单位连续"在赶路、从没停下来打过人"超过这么多秒，算卡住
const STUCK_SECONDS := 90.0
## 这么多秒之内死了这么多单位，算一场"大交战"
const FIGHT_WINDOW := 20.0
const FIGHT_MIN_DEATHS := 6
## 或者：同一窗口内双方各至少这么多名战斗单位实际交过火，也算一场"大交战"。
## V2-04 起单位打掉目标后继续走向原目的地，Boss 关最大一场会战少死 1 个；
## 门槛取实测四个种子的最低值（用户 2026-12-04 定）
const FIGHT_MIN_COMBATANTS_PER_SIDE := 5
## 工地连续这么久没有建造者才算"没人管"：打仗时建造者刚被打死、过几秒才有人补上是正常的（PR7）
const ORPHAN_SECONDS := 30.0
const SIDES := ["ally", "enemy"]
const SIDE_NAMES := {"ally": "友方", "enemy": "敌方"}

@onready var ground: Node2D = $Ground

var minutes: float = 12.0
var verbose: bool = false
var level_key: String = LevelBuilder.DEFAULT_LEVEL
var sim_seed: int = 20261128

var _bases: Dictionary = {}
var _enemy_waves: Node
var _scripted_contacts := 0
var _tier2_time: Dictionary = {}       # player_id -> 升到二本的游戏时间
var _delivered: Dictionary = {}        # player_id -> {"gold": 累计, "lumber": 累计}
var _food_violation: Dictionary = {}   # side -> 第一次超出人口上限的描述
var _houses_lost: Dictionary = {}      # side -> 被拆掉的提供人口的建筑数（房子被拆后人口短时超上限是正常的）
var _first_attack: Dictionary = {}      # side -> 第一次进攻的时间
var _hall_fallen: Dictionary = {}      # side -> 主基地被拆的游戏时间
var _t2_buildings: Dictionary = {}    # side -> 曾经完工的二本建筑
var _t2_trained: Dictionary = {}       # side -> 累计训练出的二本兵
var _max_workers: Dictionary = {}      # side -> 农民数量的峰值
var _death_times: Array[float] = []    # 每个单位死亡的游戏时间
var _combat_contacts: Array[Array] = [] # 命中时间、参战友军 ID、参战敌军 ID
var _moving_since: Dictionary = {}     # instance_id -> 开始"一直在赶路"的时间
var _orphan_since: Dictionary = {}     # 工地 instance_id -> 第一次发现没人建的游戏时间
var _stuck_violations: Array[String] = []
var _failures: Array[String] = []
var _start_ms: int = 0
var _last_stuck_check: float = 0.0


func _ready() -> void:
	_parse_args()
	_start_ms = Time.get_ticks_msec()
	World.rng.seed = sim_seed
	# 模拟的种子就是本局种子（总览 3.1）：同一份种子搭出同一张地图
	_bases = LevelBuilder.build_level(level_key, sim_seed)
	if _bases.has("error"):
		print("SIM RESULT: FAIL (%s)" % _bases["error"])
		get_tree().quit(1)
		return
	_enemy_waves = _bases["enemy"].get("wave_controller")
	if is_instance_valid(_enemy_waves):
		_enemy_waves.wave_state_changed.connect(_on_wave_state)
		World.unit_damaged.connect(_on_scripted_contact)
	for side in SIDES:
		var ai = _bases[side]["ai"]
		var brain = _bases[side]["army"]
		if is_instance_valid(ai):
			ai.report.connect(_on_report)
		if is_instance_valid(brain):
			brain.report.connect(_on_report)
		_delivered[_bases[side]["player"].id] = {"gold": 0, "lumber": 0}
		_t2_trained[side] = 0
		_max_workers[side] = 0
	EventBus.tier_changed.connect(_on_tier_changed)
	EventBus.camp_captured.connect(func(camp) -> void:
		var who := "没人"
		if camp.captured_by != null:
			who = "友方" if camp.captured_by.team == World.TEAM_ALLY else "敌方"
		print("[SIM %s] %s(%.0f,%.0f) 被 %s 清掉了" % [GameClock.format(GameClock.now), camp.name_cn,
			camp.global_position.x, camp.global_position.y, who]))
	World.unit_trained.connect(_on_unit_trained)
	World.resource_delivered.connect(_on_delivered)
	World.unit_died.connect(func(_unit, _killer) -> void:
		_death_times.append(GameClock.now))
	World.unit_damaged.connect(_remember_combat_contact)
	World.building_died.connect(_on_building_died)
	World.building_completed.connect(_on_building_completed)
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
	print("[SIM] 开始：%s 分钟游戏时间；关卡 %s；友方左下（human），敌方右上（orc）" % [minutes, level_key])
	print("[SIM] 随机种子：%d" % sim_seed)
	print("[SIM] 地图资源：金 %.0f，木 %.0f（%d 棵树）" % [gold_total, lumber_total, tree_count])
	print("[SIM] 中立营地：%d 个" % World.camps.size())
	_run()


func _run() -> void:
	var end := minutes * 60.0
	var next_status := 60.0
	while GameClock.now < end:
		await get_tree().physics_frame
		for side in SIDES:
			var p: PlayerState = _bases[side]["player"]
			var brain = _bases[side]["army"]
			if not _first_attack.has(side) and is_instance_valid(brain) and brain.attack_count > 0:
				_first_attack[side] = GameClock.now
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
		_track_orphan_sites()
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
		if _food_violation.has(side) and int(_houses_lost.get(side, 0)) > 0:
			print("  战况: %s 的人口建筑被拆过，人口短时超过上限是正常的（%s）" % [who, _food_violation[side]])
		else:
			_check(not _food_violation.has(side), "%s全程没有超出人口上限（%s）" % [who, _food_violation.get(side, "")])
		if side == "enemy" and is_instance_valid(_enemy_waves):
			_check_scripted_wave_simulation()
			# 混合敌军（V3-11）：敌方照常查运营类；教学敌军没有运营，跳过
			if not _is_hybrid():
				continue
		# ---- 运营类：主基地还在才检查 ----
		if fallen >= 0.0:
			print("  战况: %s的主基地在 %s 被拆，运营类检查跳过" % [who, GameClock.format(fallen)])
			continue
		var t2_text := "%.1f 分钟" % (_tier2_time[player.id] / 60.0) if _tier2_time.has(player.id) else "没有"
		_check(player.tier >= 2, "%s在 %s 分钟内升到二本（实际：%s）" % [who, minutes, t2_text])
		var idle_workers := 0
		for u in World.alive_units_of(player):
			if u.stats.kind == "worker" and not u.is_busy():
				idle_workers += 1
		# 友军整局在等玩家（自行进攻的时间设在模拟结束以后）时，金子先紧着兵营和研究所，神秘圣地不一定排得上队。
		# 这时不查"出过二本兵"，只要求神秘圣地建成了
		var waiting: bool = side == "ally" and is_instance_valid(brain) and brain.first_attack_after >= minutes * 60.0
		if waiting:
			_check(_t2_buildings.has(side), "%s在等玩家，但建成了神秘圣地" % who)
		else:
			_check(_t2_trained[side] >= 1, "%s训练出过二本兵（累计 %d 个）" % [who, _t2_trained[side]])
		_check(_max_workers[side] >= ai.target_workers, "%s农民养到过 %d 个（峰值 %d 个）" % [who, ai.target_workers, _max_workers[side]])
		_check(idle_workers == 0, "%s没有闲着的农民（实际闲着 %d 个）" % [who, idle_workers])
		_check(_delivered[player.id]["gold"] >= 1000, "%s累计采金不少于 1000（实际 %d）" % [who, _delivered[player.id]["gold"]])
		_check(_delivered[player.id]["lumber"] >= 500, "%s累计采木不少于 500（实际 %d）" % [who, _delivered[player.id]["lumber"]])
		var orphan := _longest_orphan(player)
		_check(orphan < ORPHAN_SECONDS, "%s没有建到一半超过 %d 秒没人管的工地（最长没人管 %.0f 秒）" % [who, ORPHAN_SECONDS, orphan])
		_check(is_instance_valid(hall) and not hall.dead, "%s主基地还在" % who)
	# ---- 全局 ----
	var ally_attacks: int = _bases["ally"]["army"].attack_count
	var enemy_attacks: int = int(_enemy_waves.snapshot()["launched_count"]) if is_instance_valid(_enemy_waves) else _bases["enemy"]["army"].attack_count
	_check(ally_attacks + enemy_attacks >= 1, "发动过进攻（友方 %d 次、敌方 %d 次）" % [ally_attacks, enemy_attacks])
	var t2_builders: Array[String] = []
	for side in SIDES:
		if _t2_buildings.has(side):
			t2_builders.append(SIDE_NAMES[side])
	_check(not t2_builders.is_empty(), "至少一方建成了二本建筑（实际：%s）" % ("、".join(t2_builders) if not t2_builders.is_empty() else "没有"))
	var biggest := _biggest_fight()
	# 波次导演的关卡打的是"守波次"，不是两边对推；混合敌军（V3-11）的波次照样和友军真打，查
	if not is_instance_valid(_enemy_waves) or _is_hybrid():
		_check(_death_times.size() >= FIGHT_MIN_DEATHS, "确实发生了战斗：死亡单位 %d 个（不少于 %d）" % [_death_times.size(), FIGHT_MIN_DEATHS])
		var engaged := _largest_balanced_exchange()
		_check(biggest >= FIGHT_MIN_DEATHS or engaged >= FIGHT_MIN_COMBATANTS_PER_SIDE,
			"至少一场大交战：同一 %d 秒窗口最多 %d 人死亡，或双方各至少 %d 名战斗单位实际交火（实测较少一方 %d 名）" %
			[FIGHT_WINDOW, biggest, FIGHT_MIN_COMBATANTS_PER_SIDE, engaged])
	_check(_stuck_violations.is_empty(), "没有战斗单位连续 %d 秒卡在赶路状态（实际 %d 个）" % [STUCK_SECONDS, _stuck_violations.size()])
	for violation in _stuck_violations:
		print("    %s" % violation)
	# ---- 营地（PR6；V3-03 起每个营地都有自己的追击距离）：野怪守在各自营地附近，没有被带跑 ----
	var strayed := 0
	var captured := 0
	for camp in World.camps:
		if camp.is_captured:
			captured += 1
		var leash: float = float(camp.leash_radius) + 12.0
		for g in camp.guards:
			if is_instance_valid(g) and not g.dead and g.global_position.distance_to(camp.global_position) > leash:
				strayed += 1
	_check(strayed == 0, "野怪都守在各自营地追击距离 + 12 像素以内（跑远 %d 个）" % strayed)
	if is_instance_valid(_enemy_waves) and not _is_hybrid():
		_check(captured == 0, "没有误清教学关营地")
	print("  营地：%d 个，被清掉 %d 个" % [World.camps.size(), captured])
	var real_seconds := (Time.get_ticks_msec() - _start_ms) / 1000.0
	print("== 模拟结束：%s 分钟游戏时间，实际用时 %.1f 秒 ==" % [minutes, real_seconds])
	print("  交战统计：友方进攻 %d 次、敌方进攻 %d 次；共死亡 %d 个单位；最大一场交战 %d 个单位死亡" % [
		ally_attacks, enemy_attacks, _death_times.size(), biggest])
	print("  首次进攻：友方 %s、敌方 %s" % [_first_attack_label("ally"), _first_attack_label("enemy")])
	for failure in _failures:
		print("  失败: %s" % failure)
	print("SIM RESULT: %s" % ("PASS" if _failures.is_empty() else "FAIL"))
	World.reset()
	get_tree().quit(0 if _failures.is_empty() else 1)


func _first_attack_label(side: String) -> String:
	return GameClock.format(_first_attack[side]) if _first_attack.has(side) else "未出击"


## 混合敌军（V3-11）：关卡数据里写了 mode = hybrid_pve 的（标准关、Boss 关）
func _is_hybrid() -> bool:
	return String(_bases["level"].get("enemy_layout", {}).get("mode", "")) == "hybrid_pve"


func _check_scripted_wave_simulation() -> void:
	var state: Dictionary = _enemy_waves.snapshot()
	var layout: Dictionary = _bases["level"]["enemy_layout"]
	var grace := float(layout["wave_rules"]["launch_grace_seconds"])
	if not _is_hybrid():
		_check(_max_workers["enemy"] == 0, "教学敌军没有工人")
	else:
		_check(_bases["enemy"]["army"].attack_count == 0, "敌方自己养的兵没有自行进攻")
	_check(int(state["max_active_count"]) <= int(layout["wave_rules"]["active_limit"]), "活跃敌方波次没有超出上限")
	for group: Dictionary in layout["garrisons"]:
		var id: String = group["structure_id"]
		_check(int(state["guard_refills"].get(id, 0)) <= int(group["refill_budget"]), "%s 补兵没有超过预算" % id)
	# 数据里写的路线 id -> 来源建筑 id（V3-10 起波可以改道，出发前后要分清原来和现在的来源）
	var route_source := {}
	for route: Dictionary in layout["routes"]:
		route_source[String(route["id"])] = String(route["source_id"])
	for wave_cfg: Dictionary in layout["waves"]:
		var id: String = wave_cfg["id"]
		var wave: Dictionary = state["waves"][id]
		var launch := float(wave["launch_at"])
		var departed := float(wave["departed_at"])
		var fallback: String = String(wave_cfg.get("fallback_route_id", ""))
		var source_lost := float(state["lost_sources"].get(wave["source_id"], INF))
		# 出发时限在模拟时长以内的波必须出发（教学关前三波；更晚的不在 12 分钟里，不查）
		var overdue := GameClock.now >= launch + grace and launch + grace <= minutes * 60.0 \
				and _hall_fallen.is_empty() and not _houses_lost.has("enemy")
		if departed >= 0.0:
			_check(departed >= launch and departed <= launch + grace + 0.02, "%s 在规定时间派出" % id)
			_check(wave["departed_count"] == wave["planned_count"], "%s 完整编成出击" % id)
			if bool(wave.get("rerouted", false)):
				_check(String(wave["source_id"]) == String(route_source.get(fallback, "")),
					"%s 改从备用路线的来源出发（现在 %s）" % [id, wave["source_id"]])
			else:
				_check(departed < source_lost, "%s 出发时来源仍存活" % id)
		elif float(state["lost_sources"].get(String(route_source.get(String(wave_cfg["route_id"]), "")), INF)) <= launch:
			# 出发前原来的来源就没了：有备用路线的是改道，没有的才取消（V3-10）
			if fallback != "":
				_check(String(wave["source_id"]) == String(route_source.get(fallback, "")),
					"%s 改从备用路线的来源出发（现在 %s）" % [id, wave["source_id"]])
			else:
				_check(wave["state"] == "canceled", "%s 因来源已拆而取消" % id)
		elif overdue and source_lost > launch + grace:
			_check(false, "%s 逾期未出击（%s）" % [id, wave["retry_reason"]])
	if int(state["launched_count"]) > 0:
		_check(_scripted_contacts > 0, "脚本波次实战发生了友敌伤害（%d）" % _scripted_contacts)


func _on_wave_state(id: String, state: String, when: float) -> void:
	print("[SIM %s] 波次 %s %s" % [GameClock.format(when), id, state])
	if state == "active" and not _first_attack.has("enemy"):
		_first_attack["enemy"] = when


func _on_scripted_contact(unit: Node, amount: float, source) -> void:
	if amount > 0.0 and is_instance_valid(source) and unit.player != null and source.player != null \
			and unit.player.team != World.TEAM_NEUTRAL and source.player.team != World.TEAM_NEUTRAL \
			and unit.player.team != source.player.team:
		_scripted_contacts += 1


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


func _remember_combat_contact(target, amount: float, source) -> void:
	if amount <= 0.0 or not is_instance_valid(target) or not is_instance_valid(source):
		return
	if not target.stats is UnitStats or not source.get("stats") is UnitStats:
		return
	if target.stats.kind != "unit" or source.stats.kind != "unit":
		return
	var target_team: int = target.player.team
	var source_team: int = source.player.team
	if target_team == World.TEAM_ALLY and source_team == World.TEAM_ENEMY:
		_combat_contacts.append([GameClock.now, target.get_instance_id(), source.get_instance_id()])
	elif target_team == World.TEAM_ENEMY and source_team == World.TEAM_ALLY:
		_combat_contacts.append([GameClock.now, source.get_instance_id(), target.get_instance_id()])


## 围绕命中事件滑动窗口，按较少一方实际参战的人数计规模。
func _largest_balanced_exchange() -> int:
	var ally := {}
	var enemy := {}
	var first := 0
	var largest := 0
	for hit in _combat_contacts:
		ally[hit[1]] = ally.get(hit[1], 0) + 1
		enemy[hit[2]] = enemy.get(hit[2], 0) + 1
		while hit[0] - _combat_contacts[first][0] > FIGHT_WINDOW:
			var past := _combat_contacts[first]
			ally[past[1]] -= 1
			enemy[past[2]] -= 1
			if ally[past[1]] == 0:
				ally.erase(past[1])
			if enemy[past[2]] == 0:
				enemy.erase(past[2])
			first += 1
		largest = maxi(largest, mini(ally.size(), enemy.size()))
	return largest


## 每秒记一次哪些工地没有建造者。建成、被拆或者有人去建了就从名单里去掉，下次再没人管重新计时
func _track_orphan_sites() -> void:
	var seen := {}
	for side in SIDES:
		for b in World.buildings_of(_bases[side]["player"]):
			if not is_instance_valid(b) or b.is_constructed or not b.builders.is_empty():
				continue
			var id: int = b.get_instance_id()
			seen[id] = true
			if not _orphan_since.has(id):
				_orphan_since[id] = GameClock.now
	for id in _orphan_since.keys():
		if not seen.has(id):
			_orphan_since.erase(id)


## 某一方现在有没有人管的工地里，连续没人管最久的是多少秒
func _longest_orphan(player: PlayerState) -> float:
	var longest := 0.0
	for b in World.buildings_of(player):
		if is_instance_valid(b) and not b.is_constructed and b.builders.is_empty() and _orphan_since.has(b.get_instance_id()):
			longest = maxf(longest, GameClock.now - float(_orphan_since[b.get_instance_id()]))
	return longest


## 战斗单位如果一直处于"赶路"状态、从没停下来打过人，说明它卡住了。
## 工人在采集路上永远是移动状态，所以不看工人
func _check_stuck() -> void:
	# 有一方的主基地被拆，对局就已经分出胜负了：之后部队会朝已经不存在的目标反复下令，不算卡住
	if not _hall_fallen.is_empty():
		_moving_since.clear()
		return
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
		if side == "enemy" and is_instance_valid(_enemy_waves):
			var status: Dictionary = _enemy_waves.snapshot()
			print("[SIM %s] 敌军波次：已出击 %d，取消 %d" % [GameClock.format(GameClock.now),
				status["launched_count"], status["canceled_count"]])
			# 混合敌军（V3-11）：波次那行和 AI 状态那行都打
			if not _is_hybrid():
				continue
		var ai = _bases[side]["ai"]
		var brain = _bases[side]["army"]
		print("[SIM %s] %s   %s" % [GameClock.format(GameClock.now), ai.status_line(), brain.status_line()])


func _on_report(message: String) -> void:
	if verbose:
		print("[SIM %s] %s" % [GameClock.format(GameClock.now), message])


func _on_tier_changed(player_id: int, tier: int) -> void:
	if tier >= 2 and not _tier2_time.has(player_id):
		_tier2_time[player_id] = GameClock.now


## 提供人口的建筑被拆：记一笔。之后的"人口超上限"不算 AI 的错
func _on_building_died(building, _killer) -> void:
	if building.player == null or building.stats == null or building.stats.provides_food <= 0:
		return
	for side in SIDES:
		if building.player == _bases[side]["player"]:
			_houses_lost[side] = int(_houses_lost.get(side, 0)) + 1
			return


## 完工后即计入，即使建筑后来在战斗中被拆。
func _on_building_completed(building: Node) -> void:
	if building.stats.key not in ["hu_arcane_sanctum", "or_spirit_lodge"]:
		return
	for side in SIDES:
		if building.player == _bases[side]["player"]:
			_t2_buildings[side] = true
			return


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
		elif arg.begins_with("--seed="):
			var value := arg.trim_prefix("--seed=")
			if value.is_valid_int():
				sim_seed = int(value)
		elif arg == "--verbose":
			verbose = true
		elif arg.begins_with("--level="):
			level_key = arg.trim_prefix("--level=")
