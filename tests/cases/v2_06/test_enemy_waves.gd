extends "res://tests/support/test_case.gd"

const LevelBuilder := preload("res://scripts/systems/level_builder.gd")
const MAIN := preload("res://scenes/main.tscn")
const SHELL := preload("res://scenes/shell.tscn")
## 起正式关卡 / 壳的测试把存档指到别的文件，别写玩家的真存档
const SAVE_PATH := "user://test_enemy_waves_save.json"

var bases: Dictionary
var enemy: Dictionary
var director: Node
var transitions: Array[String]
var corpses: int


func setup() -> void:
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	World.rng.seed = 20261128
	bases = LevelBuilder.build_level("tutorial")
	enemy = bases["enemy"]
	director = enemy["wave_controller"]
	director.set_physics_process(false)
	transitions = []
	corpses = 0
	listen(director.wave_state_changed, func(id: String, state: String, _when: float) -> void:
		transitions.append(id + ":" + state))
	listen(World.unit_died, func(_unit, _killer) -> void: corpses += 1)


func teardown() -> void:
	# 导演挂在 World 下：重开或重搭关卡的测试里它已经随 World.reset() 释放，
	# 它上面的信号连接没法再断开，先从名单里摘掉，免得基类去 is_connected 一个空对象
	if not is_instance_valid(director):
		_connections = _connections.filter(func(connection: Array) -> bool:
			return is_instance_valid(connection[0].get_object()))
	super.teardown()
	tree.paused = false
	World.reset()


func _at(time: float) -> Dictionary:
	GameClock.now = time
	director._step(time)
	return director.snapshot()


func test_asymmetric_layout() -> void:
	eq(World.buildings_of(enemy["player"]).size(), 32, "兽族三十二栋建筑（V4-04 起是主堡要塞 + 三座前哨）")
	eq(World.alive_units_of(enemy["player"]).size(), 28, "二十八名开局守卫")
	eq(enemy["player"].food_used, 69, "驻军人口")
	eq(enemy["player"].food_cap, 131, "建筑人口（主堡 11 + 十二个地堡 120）")
	eq(enemy["ai"], null, "无经济 AI")
	eq(enemy["army"], null, "无普通军队大脑")
	ok(enemy["hall"] != enemy["structures"]["mid_post"], "前哨独立于主堡")
	eq(World.camps.size(), 6, "六座野地营地保留")
	var mines := 0
	for resource in World.resource_nodes:
		if resource.resource_kind() == "gold":
			mines += 1
	eq(mines, 1, "只有友军金矿")


func test_first_forecast_and_launch_exact_boundaries() -> void:
	eq(String(_at(159.95)["forecast"]["state"]), "scheduled", "2:40 前是平时的预告，未预警")
	var forecast: Dictionary = _at(160.0)["forecast"]
	eq(forecast["state"], "warned", "2:40 预警")
	eq(forecast["seconds_left"], 20.0, "预警提前20秒")
	eq(_at(179.95)["launched_count"], 0, "3:00 前未出击")
	var result := _at(180.0)
	eq(result["launched_count"], 1, "整组首波出击")
	eq(result["waves"]["w_0300"]["departed_count"], 4, "首波4名")
	eq(enemy["player"].food_used, 78, "进攻部队占用人口")
	eq(transitions, ["w_0300:warned", "w_0300:active"], "同一转换只发一次")
	var members: Array = director._waves[0]["members"]
	var positions := {}
	for entry: Dictionary in members:
		positions[entry["unit"].global_position] = true
	eq(positions.size(), 4, "所有成员占不同出生点")


func test_destroyed_post_preserves_wave_already_in_field() -> void:
	_at(160.0)
	_at(180.0)
	var member = director._waves[0]["members"][0]["unit"]
	var original: Vector2 = member.global_position
	GameClock.now = 181.0
	enemy["structures"]["mid_post"].destroy(null)
	var state := _at(181.0)
	eq(state["canceled_count"], 0, "拆前哨不再取消")
	eq(state["waves"]["w_0300"]["state"], "active", "首波仍在进攻")
	ok(bool(state["waves"]["w_1000"]["rerouted"]), "后面的波改道了")
	eq(String(state["waves"]["w_1000"]["source_id"]), "orc_main", "改走主堡路线")
	eq(String(state["waves"]["w_1000"]["state"]), "scheduled", "改道后回到 scheduled")
	ok(bool(state["waves"]["w_1600"]["rerouted"]), "16:00 的大波也改道了")
	eq(String(state["waves"]["w_0530"]["source_id"]), "north_post", "从北路前哨出发的波不归它管")
	eq(bool(state["waves"]["w_1300"]["rerouted"]), false, "从南路前哨出发的波不动")
	eq(state["lost_sources"]["mid_post"], 181.0, "记前哨摧毁时间")
	await frames(30)
	ok(member.global_position.distance_to(original) > 1, "已发部队继续行军")
	# 第一波在 265 秒到点撤退；撤退的一波还占着外场（上限一波），解散后第二波才出发
	eq(_at(266.0)["waves"]["w_0300"]["state"], "retreating", "第一波到点撤退")
	eq(_at(292.0)["waves"]["w_0300"]["state"], "resolved", "撤退离场解散")
	var later := _at(333.0)
	eq(int(later["launched_count"]), 2, "第二波在 5:30 的窗口内照常出发")
	eq(String(later["waves"]["w_0530"]["source_id"]), "north_post", "出发来源是北路前哨（没改道）")
	eq(bool(later["waves"]["w_0530"]["rerouted"]), false, "它没有改道")
	# 改走主堡的 10:00 大波也照常出发，改道标记保留
	later = _at(600.0)
	eq(int(later["launched_count"]), 3, "改道的 10:00 大波到点出发")
	eq(String(later["waves"]["w_1000"]["source_id"]), "orc_main", "出发来源是主堡")
	eq(bool(later["waves"]["w_1000"]["rerouted"]), true, "改道标记保留")


func test_destroyed_post_before_launch_reroutes_all() -> void:
	_at(160.0)
	GameClock.now = 180.0
	enemy["structures"]["mid_post"].destroy(null)
	var result := _at(180.0)
	eq(result["canceled_count"], 0, "拆前哨不再取消任何波")
	eq(result["launched_count"], 1, "第一波 180 秒照常出发（改从主堡）")
	eq(String(result["waves"]["w_0300"]["source_id"]), "orc_main", "首波也改走主堡路线")
	eq(String(result["waves"]["w_0300"]["state"]), "active", "首波已出发")
	for id in ["w_1000", "w_1600"]:
		eq(String(result["waves"][id]["source_id"]), "orc_main", "%s 改走主堡路线" % id)
		eq(bool(result["waves"][id]["rerouted"]), true, "%s 标记改道" % id)
		eq(String(result["waves"][id]["state"]), "scheduled", "%s 还是 scheduled" % id)
	# V4-04 起 5:30 从北路、13:00 从南路出发的波不归中路前哨管
	for id in ["w_0530", "w_1300"]:
		eq(bool(result["waves"][id]["rerouted"]), false, "%s 不标改道" % id)


func _block_entries() -> Array[Vector2i]:
	var changed: Array[Vector2i] = []
	for x in range(75, 83):
		for y in range(57, 66):
			var cell := Vector2i(x, y)
			if not PathGrid.is_solid(cell):
				PathGrid.set_solid(cell, true)
				changed.append(cell)
	return changed


func test_blocked_entrance_retries_within_grace() -> void:
	_at(160.0)
	var changed := _block_entries()
	eq(_at(180.0)["waves"]["w_0300"]["state"], "waiting", "封住路口后等待")
	eq(enemy["player"].food_used, 69, "等待时未扣人口")
	for cell in changed:
		PathGrid.set_solid(cell, false)
	eq(_at(185.0)["waves"]["w_0300"]["state"], "active", "宽限期重新开放后出击")
	eq(_at(186.0)["launched_count"], 1, "一次等待只出一波")


func test_blocked_entrance_after_grace_cancels_without_partial_wave() -> void:
	_at(160.0)
	_block_entries()
	_at(180.0)
	eq(_at(188.0)["waves"]["w_0300"]["state"], "canceled", "宽限到点取消")
	eq(enemy["player"].food_used, 69, "没有半队或额外人口")
	eq(corpses, 0, "取消不计死亡")


func test_refills_and_retreat_keep_separate_accounting() -> void:
	var main_guards: Array = director._garrisons["orc_main"]["slots"]
	for slot: Dictionary in main_guards:
		slot["unit"].die(null)
	eq(_at(54.9)["guard_refills"]["orc_main"], 0, "55秒前未补位")
	eq(_at(55.0)["guard_refills"]["orc_main"], 1, "到点补一名")
	eq(_at(100.0)["guard_refills"]["orc_main"], 1, "同来源等待55秒")
	eq(_at(110.0)["guard_refills"]["orc_main"], 2, "再次补位")
	eq(_at(165.0)["guard_refills"]["orc_main"], 3, "第三名到点补上")
	_at(180.0)
	var deaths_before := corpses
	_at(265.0)
	eq(_at(290.0)["waves"]["w_0300"]["state"], "resolved", "撤退25秒后收队")
	eq(corpses, deaths_before, "撤退不计死亡")
	# 16 个守军都死了（39 人口）。补位的间隔是 55 秒，按上一次补位的时刻算：55、110、165，然后这一步跳到 265 再补第四个
	# （步步猎猎 = 3+3+2+2，10 人口）：69 - 39 + 10 = 40，加上 3:00 那一波（9）是 49，撤退以后回到 40
	eq(_at(301.0)["guard_refills"]["orc_main"], 4, "第四名在 265 秒那一步补上")
	eq(enemy["player"].food_used, 40, "撤退释放波次人口")
	eq(_at(330.0)["guard_refills"]["orc_main"], 5, "第五名到点补上（V4-04 起预算是 6）")
	eq(_at(385.0)["guard_refills"]["orc_main"], 6, "最多补六名，预算耗尽")
	eq(_at(440.0)["guard_refills"]["orc_main"], 6, "预算耗尽以后不再补")


func test_physics_warning_freezes_during_pause() -> void:
	director.set_physics_process(true)
	GameClock.now = 159.99
	await frames(3)
	eq(director.snapshot()["forecast"]["state"], "warned", "实际物理帧触发预警")
	var before := GameClock.now
	tree.paused = true
	await frames(8)
	eq(GameClock.now, before, "暂停不推进时间")
	eq(director.snapshot()["launched_count"], 0, "暂停期间无新出击")
	tree.paused = false
	GameClock.now = 179.99
	await frames(3)
	eq(director.snapshot()["launched_count"], 1, "继续后正常出击")


## 活波占满、人口不够时下一波延后；宽限内恢复就出发，用完宽限就取消；预定时间点不动
func test_next_wave_waits_for_capacity_food_and_grace() -> void:
	director._rules["attack_limit_seconds"] = 400.0   # 让出发的波次一直留在外场
	_at(180.0)
	var state := _at(330.0)
	eq(String(state["waves"]["w_0530"]["state"]), "waiting", "上一波还在战场时下一波延后")
	eq(String(state["waves"]["w_0530"]["retry_reason"]), "上一波敌军仍在战场", "写明延后原因")
	eq(state["launched_count"], 1, "延后期间不出发")
	eq(float(state["waves"]["w_0530"]["launch_at"]), 330.0, "预定时间点不变")
	for member: Dictionary in director._waves[0]["members"]:
		director._disband(member["unit"])
	enemy["player"].food_cap = enemy["player"].food_used + 5
	state = _at(331.0)
	eq(String(state["waves"]["w_0530"]["state"]), "waiting", "人口不够时继续等")
	eq(String(state["waves"]["w_0530"]["retry_reason"]), "敌军人口不足", "写明人口不足")
	eq(enemy["player"].food_used, 69, "等待期间不占人口")
	enemy["player"].food_cap = 131
	state = _at(332.0)
	eq(String(state["waves"]["w_0530"]["state"]), "active", "条件恢复后一秒内出发")
	_at(600.0)
	state = _at(608.02)
	eq(String(state["waves"]["w_1000"]["state"]), "canceled", "宽限 8 秒用完仍未恢复就取消")
	eq(state["launched_count"], 2, "取消的波次不再出发")
	eq(state["max_active_count"], 1, "同时最多一波在外")
	eq(corpses, 0, "延后和取消都不产生死亡")
	eq(float(state["waves"]["w_1300"]["launch_at"]), 780.0, "后面的时间点不变")


func test_post_garrison_refill_budget_and_interval() -> void:
	var slots: Array = director._garrisons["mid_post"]["slots"]
	for slot: Dictionary in slots:
		slot["unit"].die(null)
	eq(_at(59.9)["guard_refills"]["mid_post"], 0, "前哨 60 秒前不补位")
	eq(_at(60.0)["guard_refills"]["mid_post"], 1, "到点补一名")
	eq(_at(119.0)["guard_refills"]["mid_post"], 1, "同一来源两次补位至少隔 60 秒")
	eq(_at(120.0)["guard_refills"]["mid_post"], 2, "第二名到点补上")
	for slot: Dictionary in slots:
		if slot["unit"] != null and is_instance_valid(slot["unit"]):
			slot["unit"].die(null)
	eq(_at(400.0)["guard_refills"]["mid_post"], 3, "前哨最多补三名（V4-04 起预算是 3）")


func test_demolished_post_cancels_queued_refill_and_moves_survivors() -> void:
	var post_garrison: Dictionary = director._garrisons["mid_post"]
	var victim = post_garrison["slots"][0]["unit"]
	var survivor = post_garrison["slots"][1]["unit"]
	GameClock.now = 10.0
	victim.die(null)
	GameClock.now = 50.0
	enemy["structures"]["mid_post"].destroy(null)
	var state := _at(70.0)
	eq(state["guard_refills"]["mid_post"], 0, "排好队的补位不会在前哨被拆后出现")
	ok(post_garrison["slots"][0]["unit"] == null, "空槽保持为空")
	near(float(survivor.guard_leash), 176.0, 0.001, "幸存守卫改归主堡防区")
	ok(not survivor.move_path.is_empty(), "幸存守卫撤向主堡入口")
	eq(transitions, [], "波次还没预警过，改道不改状态（V3-10 起不再取消）")
	ok(bool(state["waves"]["w_0300"]["rerouted"]), "未出发的首波改道了")
	ok(bool(state["waves"]["w_1600"]["rerouted"]), "后面的波次也改道了")


func test_retreating_members_can_be_killed_but_leaving_grants_nothing() -> void:
	_at(180.0)
	var members: Array = director._waves[0]["members"]
	var victim = members[0]["unit"]
	# 成员此刻还站在入口：先挪到半路，否则一开始撤退就因为"已到入口"直接收队
	for member: Dictionary in members:
		member["unit"].teleport_to(Vector2(1232, 2160))
	_at(265.0)
	eq(String(director.snapshot()["waves"]["w_0300"]["state"]), "retreating", "出发 85 秒后开始撤退")
	var ally: PlayerState = bases["ally"]["player"]
	var hero = World.spawn_unit("hu_archmage", ally, victim.global_position + Vector2(60, 0))
	hero.set_physics_process(false)
	var killer = World.spawn_unit("hu_footman", ally, victim.global_position + Vector2(40, 0))
	killer.set_physics_process(false)
	var xp_before: float = hero.xp
	victim.die(killer)
	eq(corpses, 1, "撤退中的兵仍可被击杀")
	ok(hero.xp > xp_before, "击杀照常给英雄经验")
	xp_before = hero.xp
	_at(290.0)
	eq(String(director.snapshot()["waves"]["w_0300"]["state"]), "resolved", "其余成员撤退后收队")
	eq(corpses, 1, "脚本退场不计死亡")
	eq(hero.xp, xp_before, "脚本退场不给经验")
	eq(enemy["player"].food_used, 69, "阵亡和退场都释放波次人口")


func test_hybrid_levels_keep_their_ai() -> void:
	# V3-11 起标准关和 Boss 关是混合敌军：波次导演、势力 AI、军队大脑三者都在
	for key in ["standard", "boss"]:
		var hybrid: Dictionary = LevelBuilder.build_level(key)
		ok(is_instance_valid(hybrid["enemy"].get("wave_controller")), "%s：有波次导演" % key)
		ok(is_instance_valid(hybrid["enemy"]["ai"]) and is_instance_valid(hybrid["enemy"]["army"]), "%s：照常用势力 AI 和军队大脑" % key)
		World.reset()


## 拆前哨不结算；两座主堡同一次检查倒下判负、只结算一次；结算后不再出发新波次；只拆主堡胜利一次
func test_post_fall_does_not_end_level_but_halls_decide_once() -> void:
	var real_path: String = SaveData.file_path
	SaveData.file_path = SAVE_PATH
	SaveData.reset()
	var endings: Array = []
	listen(EventBus.level_ended, func(result: String) -> void: endings.append(result))
	var game = MAIN.instantiate()
	game.level_key = "tutorial"
	game.round_seed_override = 20261128   # 本局种子定死（V3-03，总览 3.1）
	tree.root.add_child(game)
	await frames(3)
	GameClock.now = 180.0
	await frames(3)
	var launched: int = game.enemy_wave_controller().snapshot()["launched_count"]
	eq(launched, 1, "首波已经出发")
	game.side("enemy")["structures"]["mid_post"].destroy(game.hero)
	await seconds(1.2)
	ok(not game.ended, "拆前哨不结束关卡")
	eq(endings.size(), 0, "拆前哨不弹结算")
	game.side("enemy")["hall"].destroy(game.hero)
	game.side("ally")["hall"].destroy(null)
	await wait_until(func() -> bool: return endings.size() > 0, 120)
	eq(endings, ["defeat"], "两座主堡同一次检查倒下：判负")
	GameClock.now = 400.0
	await seconds(1.0)
	eq(endings.size(), 1, "只结算一次")
	eq(game.enemy_wave_controller().snapshot()["launched_count"], launched, "结算后不再出发新波次")
	game.free()
	World.reset()
	game = MAIN.instantiate()
	game.level_key = "tutorial"
	game.round_seed_override = 20261128
	tree.root.add_child(game)
	await frames(3)
	game.side("enemy")["hall"].destroy(game.hero)
	await wait_until(func() -> bool: return endings.size() > 1, 120)
	eq(endings, ["defeat", "victory"], "只拆主堡：胜利")
	await seconds(1.0)
	eq(endings.size(), 2, "胜利只结算一次")
	game.free()
	World.reset()
	SaveData.file_path = real_path
	SaveData.load_data()


## 重开：时间归零，敌方建筑、守军、波次回到初始，旧局的战报和预警不串进新局
func test_restart_resets_waves_clock_and_reports() -> void:
	var real_path: String = SaveData.file_path
	SaveData.file_path = SAVE_PATH
	SaveData.reset()
	var shell = SHELL.instantiate()
	tree.root.add_child(shell)
	await frames(3)
	shell.start_level("tutorial")
	await frames(3)
	var first = shell.game
	var feedback = first.hud.battle_feedback
	var history_before: int = feedback.history_count()
	EventBus.battle_feedback.emit({"kind": "camp_capture", "title": "旧局战报", "source_id": "test:old",
		"world_pos": Vector2.ZERO, "lines": [{"audience": "hero", "label": "测试", "text": "旧局的一条"}]})
	GameClock.now = 160.0
	await frames(2)
	ok(feedback.history_count() >= history_before + 1, "旧局记下了新战报（%d 条）" % feedback.history_count())
	eq(String(first.enemy_wave_controller().snapshot()["forecast"].get("state", "")), "warned", "旧局已经预警")
	EventBus.restart_requested.emit()
	await frames(3)
	var second = shell.game
	ok(second != first and is_instance_valid(second), "换了一个新的关卡场景")
	near(GameClock.now, 0.0, 0.1, "重开后时间归零")
	var snapshot: Dictionary = second.enemy_wave_controller().snapshot()
	eq(snapshot["launched_count"], 0, "波次从零开始")
	eq(String(snapshot["waves"]["w_0300"]["state"]), "scheduled", "旧局的预警不串进新局")
	var forecast: Dictionary = snapshot["forecast"]
	eq(String(forecast.get("state", "")), "scheduled", "新局的预告是平时那张")
	eq(String(forecast.get("wave_id", "")), "w_0300", "预告的是最早的一波")
	eq(World.buildings_of(second.side("enemy")["player"]).size(), 32, "敌方三十二栋建筑重新摆过")
	eq(World.alive_units_of(second.side("enemy")["player"]).size(), 28, "二十八名守卫重新生成")
	eq(second.hud.battle_feedback.history_count(), history_before, "新局只有自己的开局战报，旧局的不串进来")
	shell.free()
	World.reset()
	SaveData.file_path = real_path
	SaveData.load_data()

