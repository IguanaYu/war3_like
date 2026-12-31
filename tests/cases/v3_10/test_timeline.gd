extends "res://tests/support/test_case.gd"
## V3-10 新时间轴（教学关）：五波的固定数据、搭建时的校验、每波按本局种子抽一套
## 兵种方案、平时也有下一波的预告、调数值目录的按关嵌套（第 1 小块）；
## 拆前哨改道、预警中拆、守住大波的奖励、界面（第 2、3 小块）。

const LevelBuilder := preload("res://scripts/systems/level_builder.gd")
const MAIN := preload("res://scenes/main.tscn")
## 起正式关卡的测试把存档指到别的文件，别写玩家的真存档
const SAVE_PATH := "user://test_timeline_save.json"

## w_1000 的三套方案（规格第 2 节；V3-18 起每套末尾多一个剑圣），抽方案测试按编成签名对号
const W1000_VARIANTS := [
	"or_grunt:5、or_headhunter:3、or_shaman:2、or_blademaster:1",
	"or_grunt:6、or_headhunter:4、or_blademaster:1",
	"or_grunt:4、or_headhunter:4、or_shaman:3、or_blademaster:1",
]

var bases: Dictionary
var enemy: Dictionary
var director: Node
var transitions: Array[String]
var _feedback: Array = []            # 关卡期间发出来的所有战报
var _wave_clears: Array = []         # 收到的 wave_cleared（[波 ID, 是否大波]）
var _save_path: String = ""


func setup() -> void:
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	World.reset()
	World.rng.seed = 20261128
	bases = LevelBuilder.build_level("tutorial")
	enemy = bases["enemy"]
	director = enemy["wave_controller"]
	director.set_physics_process(false)
	transitions = []
	listen(director.wave_state_changed, func(id: String, state: String, _when: float) -> void:
		transitions.append(id + ":" + state))
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void:
		_feedback.append(payload))
	listen(EventBus.wave_cleared, func(id: String, big: bool) -> void:
		_wave_clears.append([id, big]))
	_save_path = SaveData.file_path


func teardown() -> void:
	# 抽方案的测试里重搭过关卡：旧导演已经随 World.reset() 释放，先从名单里摘掉，
	# 免得基类去 is_connected 一个空对象
	if not is_instance_valid(director):
		_connections = _connections.filter(func(connection: Array) -> bool:
			return is_instance_valid(connection[0].get_object()))
	super.teardown()
	tree.paused = false
	Tuning.reset_all()
	DataRegistry.reload_all()
	World.reset()
	if SaveData.file_path != _save_path:
		SaveData.file_path = _save_path
		SaveData.load_data()


func _at(time: float) -> Dictionary:
	GameClock.now = time
	director._step(time)
	return director.snapshot()


## 一波编成的签名："兵种:数量、兵种:数量"
func _signature(wave: Dictionary) -> String:
	var parts := PackedStringArray()
	for group: Dictionary in wave["units"]:
		parts.append("%s:%d" % [group["key"], group["count"]])
	return "、".join(parts)


func _wave_signatures(seed_value: int) -> Array:
	var built: Dictionary = LevelBuilder.build_level("tutorial", seed_value)
	var result: Array = []
	for wave in built["enemy"]["wave_controller"]._waves:
		result.append(_signature(wave))
	return result


func test_tutorial_layout_builds() -> void:
	ok(not bases.has("error"), "教学关搭得起来，校验无错（%s）" % str(bases.get("error", "")))
	eq(World.buildings_of(enemy["player"]).size(), 32, "兽族三十二栋建筑（V4-04 起是主堡要塞 + 三座前哨）")
	eq(World.alive_units_of(enemy["player"]).size(), 28, "二十八名开局守卫")
	eq(enemy["player"].food_used, 69, "驻军人口 69")
	eq(enemy["player"].food_cap, 131, "建筑人口 131（主堡 11 + 十二个地堡 120）")
	eq(bases["round_seed"], 20261128, "本局种子原样带回")


func test_five_waves_schedule() -> void:
	var snapshot: Dictionary = director.snapshot()
	eq(snapshot["scheduled_count"], 5, "教学关预设五波")
	var times: Array[float] = []
	var ids: Array[String] = []
	for wave in director._waves:
		times.append(float(wave["launch_at"]))
		ids.append(String(wave["id"]))
	eq(ids, ["w_0300", "w_0530", "w_1000", "w_1300", "w_1600"], "五波的 ID")
	eq(times, [180.0, 330.0, 600.0, 780.0, 960.0], "出发时刻 3:00 / 5:30 / 10:00 / 13:00 / 16:00")
	var waves: Dictionary = snapshot["waves"]
	eq(bool(waves["w_1000"]["big"]), true, "10:00 是大波")
	eq(bool(waves["w_1600"]["big"]), true, "16:00 是大波")
	eq(bool(waves["w_0300"]["big"]), false, "3:00 不是大波")
	eq(bool(waves["w_1300"]["big"]), false, "13:00 不是大波")


func test_variant_draw_is_seed_determined() -> void:
	# 同一个种子搭两次：五波抽到的编成完全一样
	eq(_wave_signatures(20261128), _wave_signatures(20261128), "同一个种子搭两次，五波的方案完全一样")
	# 换 30 个种子：w_1000 三套都出现，每一套至少一次
	var counts := {}
	for i in 30:
		var signatures: Array = _wave_signatures(1000 + i)
		var big_wave: String = signatures[2]
		counts[big_wave] = int(counts.get(big_wave, 0)) + 1
	eq(counts.size(), 3, "30 个种子里 w_1000 三套方案都出现过")
	for variant: String in W1000_VARIANTS:
		ok(int(counts.get(variant, 0)) >= 1, "方案「%s」至少抽中一次（实际 %d 次）" % [variant, int(counts.get(variant, 0))])


func test_scheduled_forecast_in_peacetime() -> void:
	var forecast: Dictionary = director.snapshot()["forecast"]
	eq(String(forecast["wave_id"]), "w_0300", "开局预告最早的一波")
	eq(String(forecast["state"]), "scheduled", "平时是 scheduled")
	eq(float(forecast["launch_at"]), 180.0, "预告里带出发时刻")
	eq(String(forecast["source_id"]), "mid_post", "这一波从前哨出发")
	var drawn: Array = director._waves[0]["units"]
	eq(forecast["units"].size(), drawn.size(), "预告的兵种数和抽中的那套一致")
	for i in drawn.size():
		eq(String(forecast["units"][i]["key"]), String(drawn[i]["key"]), "预告第 %d 个兵种" % (i + 1))
		eq(String(forecast["units"][i]["name"]), DataRegistry.get_unit(drawn[i]["key"]).name_cn, "预告第 %d 个名称" % (i + 1))
		eq(int(forecast["units"][i]["count"]), int(drawn[i]["count"]), "预告第 %d 个数量" % (i + 1))
	# 到点前 0.05 秒还是 scheduled；160.00 整变 warned，同一转换只发一次
	eq(String(_at(159.95)["forecast"]["state"]), "scheduled", "159.95 还没预警")
	eq(transitions, [], "平时的预告不发状态信号")
	transitions.clear()
	eq(String(_at(160.0)["forecast"]["state"]), "warned", "160.00 变预警")
	eq(transitions, ["w_0300:warned"], "预警发一次 wave_state_changed")


func test_tuning_catalog_paths() -> void:
	var path := "levels.levels.tutorial.enemy_layout.waves[id=w_0300].launch_at"
	ok(Tuning.has_path(path), "出发时间在可调目录里：%s" % path)
	var entry := {}
	for candidate in Tuning.entries():
		if candidate["path"] == path:
			entry = candidate
			break
	eq(String(entry.get("section", "")), "敌军波次：什么时候来 · 初到边境 · 3:00 那波", "小节名按关嵌套")


# ---------------------------------------------------------------------------
# 第 2、3 小块的公共辅助
# ---------------------------------------------------------------------------

## 这一类的战报卡
func _cards(kind: String) -> Array:
	return _feedback.filter(func(payload: Dictionary) -> bool:
		return String(payload.get("kind")) == kind)


## 开一局正式教学关（种子定死）。level_key / round_seed_override 必须在 add_child 之前设
func _open_game(seed_value: int = 20261128) -> Node:
	var game: Node = MAIN.instantiate()
	game.level_key = "tutorial"
	game.round_seed_override = seed_value
	tree.root.add_child(game)
	await frames(3)
	return game


## 关掉正式关卡，把世界和存档还原
func _close_game(game: Node) -> void:
	if game != null and is_instance_valid(game):
		game.free()
	World.reset()


## 把英雄挪到中路路线的最后一个路点附近：离友军主堡和两条路线的出生点都超过
## 击杀经验的范围（420 像素），后面清波时的经验账最干净
func _park_hero(game: Node) -> void:
	game.hero.teleport_to(Vector2(912, 2064))
	await frames(1)


## 放到某个时刻、等导演走完，再把场上还在的那一波全打死（die(null)：没有击杀经验）
func _kill_wave(waves: Array, index: int) -> void:
	for member: Dictionary in waves[index]["members"]:
		member["unit"].die(null)


# ---------------------------------------------------------------------------
# 拆前哨：改道，不取消
# ---------------------------------------------------------------------------

func test_demolished_post_reroutes_pending_waves() -> void:
	_at(160.0)   # 先走完预警，再让第一波 180 秒出发
	_at(180.0)
	eq(String(director.snapshot()["waves"]["w_0300"]["state"]), "active", "第一波已经在路上")
	var members: Array = director._waves[0]["members"]
	eq(members.size(), 4, "第一波四人")
	var before: Vector2 = members[0]["unit"].global_position
	GameClock.now = 200.0
	enemy["structures"]["mid_post"].destroy(null)
	var state := _at(200.0)
	eq(int(state["canceled_count"]), 0, "没有取消")
	for id in ["w_1000", "w_1600"]:
		eq(String(state["waves"][id]["source_id"]), "orc_main", "%s 改走主堡路线" % id)
		eq(bool(state["waves"][id]["rerouted"]), true, "%s 标记改道" % id)
		eq(String(state["waves"][id]["state"]), "scheduled", "%s 还是 scheduled" % id)
	# V4-04 起 5:30 从北路、13:00 从南路出发的波不归中路前哨管
	for id in ["w_0530", "w_1300"]:
		eq(bool(state["waves"][id]["rerouted"]), false, "%s 不标改道" % id)
	eq(String(state["waves"]["w_0300"]["source_id"]), "mid_post", "已经在路上的一波不改")
	# 发了一张改道卡：标题“<建筑名>已摧毁”，正文有“2 波”和新来源名（数据里主堡的名称是“大厅”）
	var cards: Array = _cards("wave_rerouted")
	eq(cards.size(), 1, "发了一张 wave_rerouted 卡")
	if not cards.is_empty():
		ok(String(cards[0]["title"]).contains("前哨已摧毁"), "标题是“中路前哨已摧毁”（%s）" % cards[0]["title"])
		var body := String(cards[0]["lines"][0]["text"])
		ok(body.contains("2 波"), "正文说改道了 2 波（%s）" % body)
		ok(body.contains("大厅"), "正文写明新来源（%s）" % body)
		ok(body.contains("已出发的部队仍在战场"), "路上还有兵时正文加一句（%s）" % body)
	# 已在路上的成员照旧行军，不回头
	await frames(30)
	ok(members[0]["unit"].global_position.distance_to(before) > 30.0,
		"第一波成员还在路上（半秒挪了 %.0f 像素）" % members[0]["unit"].global_position.distance_to(before))
	# 把第一波收掉，把外场腾出来（它“还在路上”上面已经查过）
	_kill_wave(director._waves, 0)
	# 5:30 那波照旧从北路前哨出发（它没改道）；把它收掉，外场腾出来
	eq(String(_at(330.0)["waves"]["w_0530"]["source_id"]), "north_post", "第二波照常出发，来源是北路前哨")
	_kill_wave(director._waves, 1)
	# 580 秒改道的 10:00 大波用新来源报警，600 秒从主堡入口出生、沿主堡路线走
	var warned := _at(580.0)
	eq(String(warned["forecast"]["state"]), "warned", "580 秒用新来源预警")
	eq(String(warned["forecast"]["source_id"]), "orc_main", "预警里是新来源")
	eq(String(warned["forecast"]["wave_id"]), "w_1000", "预警的是 10:00 的大波")
	var launch := _at(600.0)
	var w: Dictionary = launch["waves"]["w_1000"]
	eq(int(launch["launched_count"]), 3, "改道后的大波照常出发（第三波）")
	eq(int(w["departed_count"]), int(w["planned_count"]), "人数照常（抽中的那套）")
	var spawned := 0
	for member: Dictionary in director._waves[2]["members"]:
		var p: Vector2 = member["unit"].global_position
		if p.x > 4500.0:
			spawned += 1
	eq(spawned, director._waves[2]["members"].size(), "出生在主堡入口那一带（大厅西南，入口 x 4592 起）")
	# 沿主堡路线走：让导演恢复跑 8 秒（路点的前进记在导演手里），再数过了第一个路点的人
	director.set_physics_process(true)
	await frames(480)
	director.set_physics_process(false)
	var advanced := 0
	for member: Dictionary in director._waves[2]["members"]:
		if int(member["waypoint"]) >= 1:
			advanced += 1
	ok(advanced >= 1, "沿主堡路线走：8 秒后有人过了第一个路点 (4280, 1864)（过了 %d 名）" % advanced)


func test_demolish_while_warned_reroutes_and_rewarns() -> void:
	_at(160.0)
	eq(String(director.snapshot()["forecast"]["state"]), "warned", "170 秒前已经预警")
	GameClock.now = 170.0
	enemy["structures"]["mid_post"].destroy(null)
	var state := _at(170.0)
	var w: Dictionary = state["waves"]["w_0300"]
	eq(String(w["source_id"]), "orc_main", "改走主堡路线")
	eq(String(w["state"]), "warned", "改回 scheduled 后，这一步用新来源重新预警")
	eq(int(state["canceled_count"]), 0, "不取消")
	eq(transitions, ["w_0300:warned", "w_0300:scheduled", "w_0300:warned"],
		"先回到 scheduled，再报一次新来源的预警")


func test_wave_already_in_field_keeps_marching() -> void:
	_at(180.0)
	var members: Array = director._waves[0]["members"]
	var hall: Vector2 = bases["ally"]["hall"].center()
	var dist_before: float = members[0]["unit"].global_position.distance_to(hall)
	GameClock.now = 200.0
	enemy["structures"]["mid_post"].destroy(null)
	_at(200.0)
	await frames(90)
	var dist_after: float = members[0]["unit"].global_position.distance_to(hall)
	ok(dist_after < dist_before - 100.0, "第一波成员照旧走向友军主基地，不回头（离主堡近了 %.0f 像素）"
		% (dist_before - dist_after))


func test_wave_without_fallback_still_cancels() -> void:
	_at(160.0)
	# 测试里改内存数据：把 10:00 大波（从中路前哨出发）的备用路线去掉
	director._waves[2]["fallback_route_id"] = ""
	GameClock.now = 170.0
	enemy["structures"]["mid_post"].destroy(null)
	var state := _at(170.0)
	eq(String(state["waves"]["w_1000"]["state"]), "canceled", "没有备用路线的波照旧取消")
	eq(int(state["canceled_count"]), 1, "只有这一波取消")
	for id in ["w_1600"]:
		eq(bool(state["waves"][id]["rerouted"]), true, "%s 照常改道" % id)
	for id in ["w_0530", "w_1300"]:
		eq(bool(state["waves"][id]["rerouted"]), false, "%s 不归中路前哨管，不动" % id)
	eq(String(state["waves"]["w_0300"]["source_id"]), "orc_main", "已预警的首波也改道（下一帧重新预警）")


# ---------------------------------------------------------------------------
# 守住大波的奖励
# ---------------------------------------------------------------------------

func test_big_wave_clear_grants_floor_level() -> void:
	SaveData.file_path = SAVE_PATH
	SaveData.reset()
	var game: Node = await _open_game()
	var hero = game.hero
	await _park_hero(game)
	hero.level = 3
	hero.xp = 900.0
	hero.skill_points = 3
	var waves: Node = game.enemy_wave_controller()
	# 3:00、5:30 两波放出来后全灭（轻波不算守住，也没有奖励）
	GameClock.now = 180.0
	await frames(3)
	_kill_wave(waves._waves, 0)
	await frames(2)
	eq(String(waves.snapshot()["waves"]["w_0300"]["state"]), "resolved", "轻波全灭直接收队")
	GameClock.now = 330.0
	await frames(3)
	_kill_wave(waves._waves, 1)
	await frames(2)
	eq(float(hero.xp), 900.0, "前面两波全灭没有奖励")
	# 10:00 大波出发后全灭：保底补到 6 级
	GameClock.now = 600.0
	await frames(3)
	eq(String(waves.snapshot()["waves"]["w_1000"]["state"]), "active", "大波已出发")
	_wave_clears.clear()
	_kill_wave(waves._waves, 2)
	await frames(3)
	eq(float(hero.xp), 2000.0, "经验正好补到 6 级的累计值 2000")
	eq(int(hero.level), 6, "正好 6 级")
	eq(int(hero.skill_points), 6, "技能点跟着等级（每级 1 点，都没花）")
	eq(_wave_clears, [["w_1000", true]], "收到 wave_cleared(big = true)")
	var cards: Array = _cards("wave_cleared")
	eq(cards.size(), 1, "发了一张守住大波的战报")
	if not cards.is_empty():
		eq(String(cards[0]["title"]), "守住了 10:00 的大波！", "战报标题")
		var labels := {}
		for line: Dictionary in cards[0]["lines"]:
			labels[String(line["label"])] = line
		ok(labels.has("等级"), "有等级行")
		ok(labels.has("大招"), "有大招那一行")
		near(float(labels.get("经验", {}).get("delta", 0.0)), 1100.0, 0.001, "经验行的差值是补的 1100")
	_close_game(game)


func test_big_wave_clear_grants_flat_xp() -> void:
	SaveData.file_path = SAVE_PATH
	SaveData.reset()
	var game: Node = await _open_game()
	var hero = game.hero
	await _park_hero(game)
	hero.level = 8
	hero.xp = 4000.0
	hero.skill_points = 8
	var waves: Node = game.enemy_wave_controller()
	GameClock.now = 180.0
	await frames(3)
	_kill_wave(waves._waves, 0)
	GameClock.now = 330.0
	await frames(3)
	_kill_wave(waves._waves, 1)
	GameClock.now = 600.0
	await frames(3)
	_kill_wave(waves._waves, 2)
	await frames(3)
	eq(float(hero.xp), 4800.0, "已经过了保底等级：给固定的 800，累计 4800")
	eq(int(hero.level), 9, "4800 越过 9 级的门槛（xp 表里正好是 4800），跟着升级")
	var cards: Array = _cards("wave_cleared")
	eq(cards.size(), 1, "发了一张守住大波的战报")
	if not cards.is_empty():
		var labels := {}
		for line: Dictionary in cards[0]["lines"]:
			labels[String(line["label"])] = line
		ok(not labels.has("大招"), "6 级以后守住不再提大招")
	_close_game(game)


func test_no_reward_for_retreat_or_light_wave() -> void:
	SaveData.file_path = SAVE_PATH
	SaveData.reset()
	var game: Node = await _open_game()
	var hero = game.hero
	await _park_hero(game)
	var waves: Node = game.enemy_wave_controller()
	# 撤退离场的不算守住：3:00 那波放过攻击时限（85 秒），让它自己撤退。
	# 成员刚出生还站在入口：先挪到半路，否则一撤退就因为"已到入口"直接收队
	GameClock.now = 180.0
	await frames(3)
	for member: Dictionary in waves._waves[0]["members"]:
		member["unit"].teleport_to(Vector2(1232, 2160))
	GameClock.now = 266.0
	await frames(2)
	eq(String(waves.snapshot()["waves"]["w_0300"]["state"]), "retreating", "85 秒后开始撤退")
	for member: Dictionary in waves._waves[0]["members"]:
		member["unit"].teleport_to(member["entry"])   # 挪回各自的出生点，下一步就收队
	await frames(2)
	eq(String(waves.snapshot()["waves"]["w_0300"]["state"]), "resolved", "撤退离场收队")
	eq(_wave_clears, [], "撤退不算守住")
	# 5:30 那波全灭（轻波）：没有奖励、没有卡
	GameClock.now = 330.0
	await frames(3)
	_kill_wave(waves._waves, 1)
	await frames(2)
	# 10:00 大波这次不杀，让它打完自己撤退：撤退同样不算守住
	GameClock.now = 600.0
	await frames(3)
	for member: Dictionary in waves._waves[2]["members"]:
		member["unit"].teleport_to(Vector2(1232, 2160))
	GameClock.now = 686.0
	await frames(2)
	eq(String(waves.snapshot()["waves"]["w_1000"]["state"]), "retreating", "大波到点也开始撤退")
	for member: Dictionary in waves._waves[2]["members"]:
		member["unit"].teleport_to(member["entry"])   # 挪回各自的出生点（前哨还在，撤退目标就是它）
	await frames(2)
	eq(String(waves.snapshot()["waves"]["w_1000"]["state"]), "resolved", "大波撤退离场收队")
	eq(_wave_clears, [["w_0530", false]], "到目前为止只有 5:30 那波全灭发过信号，两次撤退都没有")
	# 13:00 那波（不是大波）全打死：没有奖励、没有卡
	GameClock.now = 780.0
	await frames(3)
	eq(String(waves.snapshot()["waves"]["w_1300"]["state"]), "active", "13:00 那波出发")
	_kill_wave(waves._waves, 3)
	await frames(2)
	eq(_wave_clears, [["w_0530", false], ["w_1300", false]],
		"两次全灭发的信号都是 big = false（奖励由 main.gd 按 big 过滤），两次撤退都没有信号")
	eq(float(hero.xp), 0.0, "英雄一点经验都没拿到")
	eq(_cards("wave_cleared"), [], "没有发过守住大波的卡")
	_close_game(game)


func test_reward_awaits_hero_respawn() -> void:
	SaveData.file_path = SAVE_PATH
	SaveData.reset()
	var game: Node = await _open_game()
	var hero = game.hero
	await _park_hero(game)
	hero.level = 3
	hero.xp = 900.0
	hero.skill_points = 3
	hero.respawn_bonus_seconds = -1000.0   # 测试里把复活等到最短的 3 秒
	var waves: Node = game.enemy_wave_controller()
	GameClock.now = 180.0
	await frames(3)
	_kill_wave(waves._waves, 0)
	GameClock.now = 330.0
	await frames(3)
	_kill_wave(waves._waves, 1)
	GameClock.now = 600.0
	await frames(3)
	eq(String(waves.snapshot()["waves"]["w_1000"]["state"]), "active", "大波已出发")
	_wave_clears.clear()
	hero.die(null)   # 清波这一刻英雄是倒下的
	ok(hero.dead, "英雄倒下了")
	_kill_wave(waves._waves, 2)
	await frames(3)
	eq(_wave_clears, [["w_1000", true]], "守住大波的信号照发")
	eq(float(hero.xp), 900.0, "倒着的时候当场不给")
	eq(_cards("wave_cleared"), [], "战报也等复活再发")
	var back := await wait_until(func() -> bool: return not hero.dead, 480)
	ok(back, "英雄复活了")
	await frames(2)
	eq(float(hero.xp), 2000.0, "复活那一帧补到 2000")
	eq(int(hero.level), 6, "复活补发照样升到 6 级")
	eq(_cards("wave_cleared").size(), 1, "补发一张守住大波的战报")
	_close_game(game)


func test_flat_xp_follows_tuning() -> void:
	var tuning: Node = tree.root.get_node("Tuning")
	ok(bool(tuning.set_value("levels.levels.tutorial.enemy_layout.wave_rules.clear_reward.flat_xp", 500.0, false)["ok"]),
		"把固定经验改成 500（重开本局生效）")
	SaveData.file_path = SAVE_PATH
	SaveData.reset()
	var game: Node = await _open_game()   # 重开一局才吃到新值
	var hero = game.hero
	await _park_hero(game)
	hero.level = 8
	hero.xp = 4000.0
	hero.skill_points = 8
	var waves: Node = game.enemy_wave_controller()
	GameClock.now = 180.0
	await frames(3)
	_kill_wave(waves._waves, 0)
	GameClock.now = 330.0
	await frames(3)
	_kill_wave(waves._waves, 1)
	GameClock.now = 600.0
	await frames(3)
	_kill_wave(waves._waves, 2)
	await frames(3)
	eq(float(hero.xp), 4500.0, "8 级英雄守住大波加的是改过的 500（累计 4500）")
	eq(int(hero.level), 8, "4500 还不到 9 级的门槛，不升级")
	_close_game(game)


# ---------------------------------------------------------------------------
# 界面、友军不抢跑、调数值目录
# ---------------------------------------------------------------------------

func test_hud_peacetime_forecast_and_warning() -> void:
	SaveData.file_path = SAVE_PATH
	SaveData.reset()
	var game: Node = await _open_game()
	var hud: Node = game.hud
	hud._refresh_enemy_wave()
	ok(hud._wave_warning.visible, "左上的预警框平时也显示")
	var title: String = hud._wave_title.text
	ok(title.begins_with("下一波 3:00"), "标题以「下一波 3:00」开头（%s）" % title)
	ok(title.contains("前哨"), "标题写明从哪出发（%s）" % title)
	ok(hud._wave_detail.text.contains("×"), "第二行是兵种和数量（%s）" % hud._wave_detail.text)
	ok(hud.minimap._enemy_forecast.is_empty(), "小地图平时不画预告")
	# 拨到 160 秒：变红倒计时，小地图画路线
	GameClock.now = 160.0
	await frames(2)
	hud._refresh_enemy_wave()
	ok(hud._wave_title.text.contains("秒后出击"), "预警时标题是倒计时（%s）" % hud._wave_title.text)
	ok(not hud.minimap._enemy_forecast.is_empty(), "预警了小地图才画路线")
	_close_game(game)


func test_big_wave_forecast_marked() -> void:
	SaveData.file_path = SAVE_PATH
	SaveData.reset()
	var game: Node = await _open_game()
	var hud: Node = game.hud
	var waves: Node = game.enemy_wave_controller()
	# 把 3:00、5:30 两波放出来收掉，拨到 10:00 前 21 秒：预告的是 10:00 的大波
	GameClock.now = 180.0
	await frames(3)
	_kill_wave(waves._waves, 0)
	GameClock.now = 330.0
	await frames(3)
	_kill_wave(waves._waves, 1)
	GameClock.now = 579.0
	await frames(2)
	hud._refresh_enemy_wave()
	ok(hud._wave_title.text.begins_with("大波"), "大波的预告以「大波」开头（%s）" % hud._wave_title.text)
	ok(hud._wave_title.text.contains("10:00"), "预告里是大波的出发时刻（%s）" % hud._wave_title.text)
	_close_game(game)


func test_ally_army_waits_for_player() -> void:
	var army = bases["ally"]["army"]
	ok(army != null and is_instance_valid(army), "教学关有友军军队大脑")
	eq(float(army.first_attack_after), 1020.0, "友军自行反攻在 17:00（1020 秒）以后")
	eq(int(army.attack_count), 0, "开局没有出击过")


func test_variant_count_follows_tuning() -> void:
	# 找一个把 w_0300 抽到第二套方案的种子（和控制器的抽签同一个公式）
	var seed_value := -1
	for i in 500:
		var draw := RandomNumberGenerator.new()
		draw.seed = i ^ String("waves:w_0300").hash()
		if draw.randi_range(0, 1) == 1:
			seed_value = i
			break
	ok(seed_value >= 0, "找到了抽中第二套方案的种子（%d）" % seed_value)
	if seed_value < 0:
		return
	var tuning: Node = tree.root.get_node("Tuning")
	var path := "levels.levels.tutorial.enemy_layout.waves[id=w_0300].variants[1].units[or_headhunter].count"
	ok(bool(tuning.set_value(path, 5.0, false)["ok"]), "把第二套方案的猎头者数量改成 5")
	SaveData.file_path = SAVE_PATH
	SaveData.reset()
	var game: Node = await _open_game(seed_value)   # 重开一局才吃到新值
	var units: Array = game.enemy_wave_controller()._waves[0]["units"]
	eq(units.size(), 2, "第二套方案两种兵")
	eq(String(units[0]["key"]), "or_grunt", "步兵照旧")
	eq(int(units[0]["count"]), 1, "步兵数量照旧")
	eq(String(units[1]["key"]), "or_headhunter", "猎头者")
	eq(int(units[1]["count"]), 5, "抽中第二套时猎头者是改过的 5 个")
	_close_game(game)
