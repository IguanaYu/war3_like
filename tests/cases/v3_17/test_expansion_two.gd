extends "res://tests/support/test_case.gd"
## V3-17 分矿（二）：分矿的收入分一份进玩家的钱包（对矿的余量、按来源记账、不刷屏、采空就停）、
## 敌军可能先打分矿（预警那一刻按子种子定目标、没分矿永远是主基地、走到分矿开打、半路被拆改去主基地、
## 预警框和小地图）、改了数据行为跟着变。
## 存档指到临时文件，不碰玩家的真存档。

const UITheme := preload("res://scripts/ui/ui_theme.gd")
const TEST_SAVE := "user://test_v3_17_expansion_two_save.json"
const FIRST_WAVE := "w_0300"

var game_inst = null
var _save_path: String
var _reports: Array = []
var _delivered: Array = []       # 这段时间里队友每一趟交付的金子
var _share_at_card: Array = []   # 每出一张分成战报卡时，钱包里来源是 expansion 的总数


func setup() -> void:
	World.reset()
	PathGrid.setup(Rect2(0, 0, 2560, 1920))
	World.rng.seed = 72
	tree.paused = false
	# 无头模式下窗口默认不是 1280 x 720，界面按错的尺寸排版
	tree.root.size = Vector2i(1280, 720)
	_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()
	_reports = []
	_delivered = []
	_share_at_card = []
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void:
		_reports.append(payload)
		if String(payload.get("source_id", "")) == "wallet:expansion" and game_inst != null \
				and is_instance_valid(game_inst) and is_instance_valid(game_inst.wallet):
			_share_at_card.append(_share(game_inst.wallet)))
	listen(World.resource_delivered, func(player, kind: String, amount: int) -> void:
		if kind == "gold" and game_inst != null and is_instance_valid(game_inst) \
				and player == game_inst.ally_player():
			_delivered.append(amount))


func teardown() -> void:
	super.teardown()
	tree.paused = false
	_close_game()
	tree.root.get_node("Tuning").reset_all()
	tree.root.get_node("DataRegistry").reload_all()
	World.reset()
	SaveData.file_path = _save_path
	SaveData.load_data()


func _close_game() -> void:
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
		World.reset()
	game_inst = null


func _open_game(level_key: String = "standard", seed_value: int = 13):
	_close_game()
	game_inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game_inst.level_key = level_key
	game_inst.round_seed_override = seed_value
	tree.root.add_child(game_inst)
	await frames(3)
	return game_inst


## 在关卡里按实例 ID 找据点
func _camp_of(instance_id: String):
	for camp in World.camps:
		if is_instance_valid(camp) and String(camp.camp_instance_id) == instance_id:
			return camp
	return null


## 用一个友军步兵当击杀者清掉一个营地
func _clear_camp(camp) -> void:
	var killer = World.spawn_unit("hu_footman", game_inst.ally_player(), camp.global_position + Vector2(60, 0))
	await frames(2)
	for g in camp.guards.duplicate():
		g.take_damage(99999.0, killer, "spell", true)
	await frames(2)


## 收到的某一类战报
func _reports_of(kind: String) -> Array:
	var result: Array = []
	for payload in _reports:
		if String(payload.get("kind", "")) == kind:
			result.append(payload)
	return result


## 一张战报卡上的所有文字
func _card_text(payload: Dictionary) -> String:
	var text: String = String(payload.get("title", ""))
	for line in payload.get("lines", []):
		text += "\n" + String(line.get("label", "")) + " " + String(line.get("text", ""))
	return text


## 调数值（只改内存，不写盘）
func _tune(key: String, value: float) -> void:
	ok(bool(tree.root.get_node("Tuning").set_value(key, value, false)["ok"]), "%s 改成 %s" % [key, value])


## 钱包里来源是 expansion 的那一项（队友这一局一共分到的钱）
func _share(wallet) -> int:
	return int(wallet.earned.get("expansion", 0))


## 让采矿停下来（经济脑停一拍、农民把手上的活放下），再等对账跟上：
## 矿的余量这以后不会再变，钱包里的数就是最终的数（量“采了多少、分了多少”之前用）
func _freeze_mining(game) -> void:
	game.side("ally")["ai"].set_physics_process(false)
	for u in World.alive_units_of(game.ally_player()):
		if u.stats.kind == "worker":
			u.cancel_job()
	await frames(75)


## 走到"清掉了、随时可以下令"这一步
func _ready_game(seed_value: int = 13):
	var game = await _open_game("standard", seed_value)
	game.ally_player().food_cap = 50   # 人口给足，别让补房子搅了后面的账
	await _clear_camp(_camp_of("std_mine"))
	return game


## 开矿全流程走到"大厅完工、开始运转"（工期直接补满）
func _active_game(seed_value: int = 13):
	var game = await _ready_game(seed_value)
	var ally: PlayerState = game.ally_player()
	eq(game.expansions.request_build(), true, "下令开矿")
	ally.gold = 5000
	ally.lumber = 2000
	ok(await wait_until(func() -> bool: return game.expansions.status() == "building", 180),
		"队友攒够了，工地放下了")
	var hall: Node = game.expansions.hall()
	if hall != null and is_instance_valid(hall):
		hall.add_build_progress(float(hall.stats.build_time))
	return game


## 某一波在快照里的那一项
func _wave_state(game, id: String) -> Dictionary:
	return game.enemy_wave_controller().snapshot()["waves"].get(id, {})


## 某一波内部的字典（看成员用）
func _wave_internal(game, id: String) -> Dictionary:
	for wave: Dictionary in game.enemy_wave_controller()._waves:
		if String(wave["id"]) == id:
			return wave
	return {}


## 把时钟拨到第一波预警的那一刻（这一波冲哪儿去就是在这时定的）
func _warn_first_wave(game) -> void:
	GameClock.now = float(_wave_state(game, FIRST_WAVE)["warn_at"])
	await frames(3)


## 把时钟拨到第一波出发的时刻
func _launch_first_wave(game) -> void:
	GameClock.now = float(_wave_state(game, FIRST_WAVE)["launch_at"])
	await frames(3)


## 这一波走完了全部路点、正在最后一段路上的活着的成员数
func _members_on_last_leg(game, wave: Dictionary) -> int:
	var waypoints: Array = game.enemy_wave_controller()._routes[wave["route_id"]]["waypoints"]
	var count := 0
	for member: Dictionary in wave["members"]:
		var unit = member["unit"]
		if is_instance_valid(unit) and not unit.dead and int(member["waypoint"]) >= waypoints.size():
			count += 1
	return count


# ---------------------------------------------------------------------------
# 收入分一份
# ---------------------------------------------------------------------------

## 过 30 秒：钱包多了钱，来源是 expansion，数目 = 这段时间矿少的量 × 队友的采集倍率 × 0.3（误差 1）；
## 队友每一趟照常拿到全部（交付的钱没有少）
func test_share_flows_to_wallet() -> void:
	var game = await _active_game()
	var mine: Node = game.expansions.mine()
	ok(mine != null, "找到分矿的金矿")
	if mine == null:
		return
	var wallet = game.wallet
	var ally: PlayerState = game.ally_player()
	var gold_before: int = wallet.gold
	var amount_before: float = float(mine.amount_left)
	_delivered.clear()
	await frames(30 * 60)
	await _freeze_mining(game)
	var mined: float = amount_before - float(mine.amount_left)
	ok(mined > 0.0, "30 秒里分矿被采了（%.0f）" % mined)
	var got: int = _share(wallet)
	var expected := int(round(mined * ally.income_mult * 0.3))
	print("    30 秒：矿少了 %.0f，玩家分到 %d（期望 %d），队友交付 %d 趟" % [mined, got, expected, _delivered.size()])
	ok(absi(got - expected) <= 1, "分到的钱 ≈ 采走的量 × %.1f × 0.3（期望 %d，实际 %d）" % [ally.income_mult, expected, got])
	ok(got > 0, "钱包多了钱")
	eq(wallet.gold, gold_before + got, "金币的增量就是分成（这段时间没有别的进项）")
	var trip := int(round(float(DataRegistry.const_value("economy.gold_per_trip", 10)) * ally.income_mult))
	var short_trips := 0
	for amount in _delivered:
		if int(amount) != trip:
			short_trips += 1
	ok(not _delivered.is_empty() and short_trips == 0, "队友每一趟照常拿到 %d（%d 趟都没少）" % [trip, _delivered.size()])
	ok(_reports_of("expansion_started").size() == 1 and _card_text(_reports_of("expansion_started")[0]).contains("三成归你"),
		"“分矿开始运转”的战报里说了三成归你")


## 分成不刷屏：钱每次对账都进钱包，战报卡攒着，share_report_seconds（10 秒）才出一张；
## 关卡结束时攒着的补发；几张卡加起来等于分到的总数
func test_share_card_is_pooled() -> void:
	var game = await _active_game()
	var wallet = game.wallet
	ok(await wait_until(func() -> bool: return _share(wallet) > 0, 1800), "分矿开始进钱")
	var cards := func() -> Array: return _reports_of("wallet_gain").filter(func(p: Dictionary) -> bool:
		return String(p.get("source_id", "")) == "wallet:expansion")
	eq(cards.call().size(), 0, "第一笔分成之后战报卡还没出")
	await frames(int(9.0 * 60))
	ok(_share(wallet) > 0, "这 9 秒里钱照常进了钱包")
	eq(cards.call().size(), 0, "9 秒以内一张卡也没有")
	ok(await wait_until(func() -> bool: return cards.call().size() >= 1, 300), "满了 10 秒出一张卡")
	var first_card: Dictionary = cards.call()[0]
	ok(String(first_card.get("title", "")).begins_with("分矿分成 +"), "卡名是“分矿分成 +N”")
	eq(int(first_card["lines"][0]["delta"]), int(_share_at_card[0]), "第一张卡上的数 = 出卡那一刻钱包里来源是 expansion 的总数")
	await _freeze_mining(game)
	var total: int = _share(wallet)
	wallet.finish_match()
	await frames(2)
	var sum := 0
	for payload in _reports_of("wallet_gain"):
		if String(payload.get("source_id", "")) == "wallet:expansion":
			sum += int(payload["lines"][0]["delta"])
	eq(sum, total, "几张分成卡加起来等于钱包里来源是 expansion 的总数")


## 矿采空：最后一笔也算了，以后不再进账、不报错；分矿照常是个交付点；
## 没有一波在打它时，“分矿被拆了”的战报不说“转向主基地”
func test_share_stops_when_depleted() -> void:
	var game = await _active_game()
	var mine: Node = game.expansions.mine()
	var wallet = game.wallet
	var ally: PlayerState = game.ally_player()
	ok(mine != null, "找到分矿的金矿")
	if mine == null:
		return
	var total: float = float(mine.amount_left)
	ok(await wait_until(func() -> bool: return float(mine.amount_left) < total, 1800), "开始采了")
	mine.amount_left = 5.0
	ok(await wait_until(func() -> bool: return bool(mine.depleted), 1800), "矿采空了")
	await _freeze_mining(game)
	var expected := int(round(total * ally.income_mult * 0.3))
	ok(absi(_share(wallet) - expected) <= 1, "最后一笔也算进了钱包（期望 %d，实际 %d）" % [expected, _share(wallet)])
	var got: int = _share(wallet)
	await frames(10 * 60)
	eq(_share(wallet), got, "矿空了不再进账")
	eq(String(game.expansions.status()), "active", "分矿还在（照常是个交付点）")
	var hall: Node = game.expansions.hall()
	var killer = World.spawn_unit("or_grunt", game.side("enemy")["player"], hall.center() + Vector2(96, 0))
	hall.take_damage(99999.0, killer, "spell", true)
	await frames(3)
	eq(String(game.expansions.status()), "lost", "大厅被拆")
	var lost := _reports_of("expansion_lost")
	ok(lost.size() == 1 and not _card_text(lost[0]).contains("转向主基地"),
		"没有一波在打它时，战报里不说“转向主基地”")


# ---------------------------------------------------------------------------
# 敌军先打分矿
# ---------------------------------------------------------------------------

## 教学关（没有分矿）、标准关没开矿：就算机会是 100%，每一波也是 main，预警文案不变
func test_no_expansion_targets_main() -> void:
	_tune("constants.expansion.enemy_target_chance", 1.0)
	var game = await _open_game("tutorial")
	var controller = game.enemy_wave_controller()
	ok(is_instance_valid(controller), "教学关有波次导演")
	var snapshot: Dictionary = controller.snapshot()
	for id in snapshot["waves"]:
		eq(String(snapshot["waves"][id]["target"]), "main", "教学关 %s 打主基地" % id)
	eq(String(game.expansions.status()), "none", "教学关没有分矿")
	_reports.clear()
	await _warn_first_wave(game)
	snapshot = controller.snapshot()
	eq(String(snapshot["forecast"].get("target", "")), "main", "预警：打主基地")
	var warned := _reports_of("wave_warning")
	ok(warned.size() == 1 and _card_text(warned[0]).contains("进攻友军主基地"), "预警卡写的还是进攻友军主基地")
	ok(String(game.hud._wave_detail.text).ends_with("友军主基地"), "预警框第二行还是 → 友军主基地")
	game = await _open_game("standard")
	controller = game.enemy_wave_controller()
	snapshot = controller.snapshot()
	for id in snapshot["waves"]:
		eq(String(snapshot["waves"][id]["target"]), "main", "标准关没开矿，%s 打主基地" % id)
	_reports.clear()
	await _warn_first_wave(game)
	eq(String(controller.snapshot()["forecast"].get("target", "")), "main", "预警：打主基地")


## 换 40 个种子，开着分矿推到第一波预警：打分矿的次数在 12 到 28 之间；
## 打分矿时 snapshot()["forecast"]["target_pos"] 在分矿大厅上
func test_target_distribution() -> void:
	var started := Time.get_ticks_msec()
	var expansion := 0
	for seed_value in range(1, 41):
		var game = await _active_game(seed_value)
		await _warn_first_wave(game)
		var forecast: Dictionary = game.enemy_wave_controller().snapshot()["forecast"]
		if String(forecast.get("target", "")) == "expansion":
			expansion += 1
			var hall: Node = game.expansions.hall()
			ok(hall != null and is_instance_valid(hall) and (forecast["target_pos"] as Vector2).distance_to(hall.center()) < 2.0,
				"种子 %d：target_pos 在分矿大厅上" % seed_value)
	_close_game()
	print("    40 个种子里第一波打分矿的：%d 次；这条用例用了 %d 毫秒" % [expansion, Time.get_ticks_msec() - started])
	ok(expansion >= 12 and expansion <= 28, "40 个种子里打分矿的在 12 到 28 次之间（实际 %d）" % expansion)


## 目标是分矿：预警框第二行是红色的“→ 友军分矿”，小地图的终点在分矿上；
## 成员走到分矿、开始打大厅（路上先打分矿的农民）；过了 attack_limit_seconds 还没拆掉照常撤退。
## 目标是主基地时预警框是原来的样子
func test_wave_attacks_expansion() -> void:
	_tune("constants.expansion.enemy_target_chance", 1.0)
	var game = await _active_game()
	var hall: Node = game.expansions.hall()
	hall.hp = 10000000.0     # 别让这一波真把大厅拆了
	var controller = game.enemy_wave_controller()
	_reports.clear()
	await _warn_first_wave(game)
	var forecast: Dictionary = controller.snapshot()["forecast"]
	eq(String(forecast.get("target", "")), "expansion", "预警：这一波冲分矿去")
	eq(String(_wave_state(game, FIRST_WAVE)["target"]), "expansion", "每一波多的一项 target")
	var warned := _reports_of("wave_warning")
	ok(warned.size() == 1 and _card_text(warned[0]).contains("进攻友军分矿"), "预警卡写进攻友军分矿")
	ok(String(game.hud._wave_detail.text).ends_with("友军分矿"), "预警框第二行是 → 友军分矿（实际：%s）" % game.hud._wave_detail.text)
	eq(game.hud._wave_detail["theme_override_colors/font_color"], UITheme.COLOR_BAD, "这一行是红字")
	var on_map: Dictionary = game.hud.minimap._enemy_forecast
	eq(String(on_map.get("target", "")), "expansion", "小地图拿到的是打分矿的路线")
	ok((on_map["target_pos"] as Vector2).distance_to(hall.center()) < 2.0, "小地图的终点在分矿大厅上")
	await _launch_first_wave(game)
	eq(String(_wave_state(game, FIRST_WAVE)["state"]), "active", "出发了")
	var wave := _wave_internal(game, FIRST_WAVE)
	ok(await wait_until(func() -> bool:
		for member: Dictionary in wave["members"]:
			var unit = member["unit"]
			if is_instance_valid(unit) and not unit.dead and unit.attack_target == hall:
				return true
		return false
	, 3600), "成员走到分矿、开始打大厅")
	var near := 0
	for member: Dictionary in wave["members"]:
		var unit = member["unit"]
		if is_instance_valid(unit) and not unit.dead:
			# 没在打大厅的，是在打分矿的农民；人都在分矿这一带
			var distance: float = unit.global_position.distance_to(hall.center())
			ok(distance < 420.0 or unit.attack_target == hall, "成员到了分矿这一带（离大厅 %.0f 像素）" % distance)
			near += 1
	ok(near > 0, "这一波还有活着的成员（%d 个）" % near)
	eq(String(_wave_state(game, FIRST_WAVE)["target"]), "expansion", "分矿还在，目标不变")
	GameClock.now += 95.0
	await frames(3)
	eq(String(_wave_state(game, FIRST_WAVE)["state"]), "retreating", "过了时限还没拆掉，照常撤退")
	# 目标是主基地：预警框是原来的样子
	_tune("constants.expansion.enemy_target_chance", 0.0)
	game = await _active_game()
	_reports.clear()
	await _warn_first_wave(game)
	eq(String(game.enemy_wave_controller().snapshot()["forecast"].get("target", "")), "main", "机会是 0：打主基地")
	ok(String(game.hud._wave_detail.text).ends_with("友军主基地"), "预警框第二行还是 → 友军主基地")
	eq(game.hud._wave_detail["theme_override_colors/font_color"], UITheme.COLOR_TEXT, "颜色变回原来的")
	_close_game()


## 目标是分矿、走到最后一段路时分矿被拆：这一波的 target 变回 main，成员的目的地换到主基地，
## “分矿被拆了”的战报多说一句“这一波剩下的敌人会转向主基地”
func test_wave_redirects_when_hall_dies() -> void:
	_tune("constants.expansion.enemy_target_chance", 1.0)
	var game = await _active_game()
	var hall: Node = game.expansions.hall()
	var controller = game.enemy_wave_controller()
	var main_hall: Node = game.side("ally")["hall"]
	var main_center: Vector2 = main_hall.center()
	_reports.clear()
	await _warn_first_wave(game)
	await _launch_first_wave(game)
	eq(String(_wave_state(game, FIRST_WAVE)["state"]), "active", "出发了")
	var wave := _wave_internal(game, FIRST_WAVE)
	ok(await wait_until(func() -> bool: return _members_on_last_leg(game, wave) > 0, 3600), "成员走上了最后一段路（奔分矿去）")
	eq(String(_wave_state(game, FIRST_WAVE)["target"]), "expansion", "这时目标还是分矿")
	var killer = World.spawn_unit("hu_footman", game.ally_player(), hall.center() + Vector2(96, 0))
	hall.take_damage(99999.0, killer, "spell", true)
	await frames(3)
	eq(String(game.expansions.status()), "lost", "分矿被拆")
	eq(String(_wave_state(game, FIRST_WAVE)["target"]), "main", "这一波的目标改回主基地")
	var lost := _reports_of("expansion_lost")
	ok(lost.size() == 1 and _card_text(lost[0]).contains("这一波剩下的敌人会转向主基地"),
		"战报里说了这一波剩下的敌人会转向主基地")
	var redirected := 0
	for member: Dictionary in wave["members"]:
		var unit = member["unit"]
		if is_instance_valid(unit) and not unit.dead:
			var goal: Vector2 = unit.path_goal
			ok(goal.distance_to(main_center) < 240.0, "成员的目的地换到了主基地那边（离主基地 %.0f 像素）" % goal.distance_to(main_center))
			redirected += 1
	ok(redirected > 0, "有活着的成员改去了主基地（%d 个）" % redirected)
	_close_game()


# ---------------------------------------------------------------------------
# 改了数据行为跟着变
# ---------------------------------------------------------------------------

## 目录里登记了这四项，标的都是立刻生效；分成改成一半，行为跟着变
## （机会改成 0 下一波打主基地，在 test_wave_attacks_expansion 的后半段查了）
func test_tuning_follows_data() -> void:
	var tuning = tree.root.get_node("Tuning")
	for path in ["constants.expansion.player_share", "constants.expansion.enemy_target_chance",
			"constants.expansion.account_seconds", "constants.wallet.share_report_seconds"]:
		ok(tuning.has_path(path), "%s 登记在可调目录里" % path)
		var entry: Dictionary = {}
		for item in tuning.entries():
			if String(item.get("path", "")) == path:
				entry = item
		eq(String(entry.get("effect", "")), "live", "%s 标的是立刻生效" % path)
	_tune("constants.expansion.player_share", 0.5)
	var game = await _active_game()
	var mine: Node = game.expansions.mine()
	var wallet = game.wallet
	var ally: PlayerState = game.ally_player()
	var amount_before: float = float(mine.amount_left)
	await frames(25 * 60)
	await _freeze_mining(game)
	var mined: float = amount_before - float(mine.amount_left)
	ok(mined > 0.0, "25 秒里分矿被采了（%.0f）" % mined)
	var expected := int(round(mined * ally.income_mult * 0.5))
	ok(absi(_share(wallet) - expected) <= 1,
		"分成改成一半：分到的 ≈ 采走的量 × 0.5（期望 %d，实际 %d）" % [expected, _share(wallet)])
	_close_game()

