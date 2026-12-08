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
	var arrived: bool = await wait_until(func() -> bool: return u.is_idle(), 400)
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
	var all_idle: bool = await wait_until(func() -> bool:
		for u in units:
			if not u.is_idle():
				return false
		return true, 2700)
	var elapsed := GameClock.now - start
	# 判定标准：40 人从一个方向挤进 8x5 的目标区，先到的人会挡住后到的人，
	# 所以不要求人人踩到点。要求：没有人一直卡着；绝大多数停在目标点 1.5 格内；最远的也不超过 3 格。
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
	var done: bool = await wait_until(func() -> bool: return a.is_idle() and b.is_idle(), 480)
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
	var free: bool = await wait_until(func() -> bool: return not PathGrid.is_solid_at(u.global_position), 120)
	ok(free, "2 秒内走出障碍格")
	var done: bool = await wait_until(func() -> bool: return u.is_idle(), 600)
	ok(done and u.global_position.distance_to(Vector2(1200, 400)) < 12.0, "脱困后继续走到目标点")


## V3-18 收尾时查出来的（教学关模拟里 4 个友军卡在赶路 90 秒）：几个兵攻向同一个点（军队大脑回防时
## 就是这么下令的），到跟前以后互相推开，谁也进不了 8 像素的到达圈，却贴着那个点转圈——一直在动，
## 只看位移的卡住判定发现不了，就永远“赶路”。现在离目的地很近、这一秒里没有更近，也算没进展，
## 按“接近就算到”收尾。这个摆法（四个方向各 140 像素、同时出发）不改代码时必现
func test_units_ordered_to_one_point_do_not_circle_it() -> void:
	var center := Vector2(800, 600)
	var offsets: Array = [Vector2(140, 0), Vector2(0, 140), Vector2(-140, 0), Vector2(0, -140)]
	var units: Array = []
	for i in offsets.size():
		var key := "hu_rifleman" if i == 2 else "hu_footman"
		units.append(World.spawn_unit(key, ally, center + offsets[i]))
	await frames(2)
	for u in units:
		u.issue_attack_move(center)
	var settled: bool = await wait_until(func() -> bool:
		for u in units:
			if u.is_moving() and not u.is_attacking():
				return false
		return true, 480)
	if not settled:
		_print_moving(units, [center, center, center, center])
	ok(settled, "8 秒内 4 个兵都不再赶路")
	for u in units:
		ok(u.is_idle(), "停下以后是待命")
		ok(u.global_position.distance_to(center) < 48.0, "停在那个点 48 像素以内")
