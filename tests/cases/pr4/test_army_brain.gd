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
	var invader = World.spawn_unit("or_grunt", enemy, ally_hall.center() + Vector2(0, -420))
	invader.issue_attack(ally_hall)
	await frames(2)
	ok(await _wait_state(ally_brain, ArmyBrainScript.State.DEFEND, 120), "敌兵袭击主基地，转防守")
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
	eq(alerts.size(), 2, "冷却内的第二个信号给出等待提示")
	ok(String(alerts.back()[0]).contains("请等"), "玩家知道信号没有被接受")
	eq(ally_brain.state, ArmyBrainScript.State.ATTACK, "状态没被第二个信号改掉")
	await seconds(4.5)
	EventBus.ally_signal.emit("defend", Vector2(900, 900))
	eq(alerts.size(), 3, "冷却过了就响应")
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
