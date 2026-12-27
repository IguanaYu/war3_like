extends "res://tests/support/test_case.gd"
## V3-16 分矿（一）：数据和校验（三关的地块、教学关没有分矿）、没清守卫开不了、清掉就绪
## （清营卡加"解锁"行、info_rows 三样）、下令（队友先攒钱、多养农民、出兵变慢）、攒够盖大厅、
## 完工 5 个农民采分矿、折扣（卡 + 天赋）、被拆（不算输、农民回主基地、3 分钟后能重开）、
## 界面（查看卡的三行和"开矿"按钮）、改了数据行为跟着变。
## 存档指到临时文件，不碰玩家的真存档。

const LevelBuilder := preload("res://scripts/systems/level_builder.gd")
const SITE := Rect2i(30, 81, 4, 4)   # V4-03 起地图放大，地块下移 28 格

const TEST_SAVE := "user://test_v3_16_expansion_save.json"

var game_inst = null
var _save_path: String
var _reports: Array = []
var _alerts: Array = []


func setup() -> void:
	World.reset()
	PathGrid.setup(Rect2(0, 0, 2560, 1920))
	World.rng.seed = 71
	tree.paused = false
	# 无头模式下窗口默认不是 1280 x 720，界面按错的尺寸排版
	tree.root.size = Vector2i(1280, 720)
	_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()
	_reports = []
	_alerts = []
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void:
		_reports.append(payload))
	listen(EventBus.alert, func(message: String, _world_pos: Vector2) -> void:
		_alerts.append(message))


func teardown() -> void:
	super.teardown()
	tree.paused = false
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
	tree.root.get_node("Tuning").reset_all()
	tree.root.get_node("DataRegistry").reload_all()
	World.reset()
	SaveData.file_path = _save_path
	SaveData.load_data()


func _open_game(level_key: String = "standard"):
	game_inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game_inst.level_key = level_key
	game_inst.round_seed_override = 13
	tree.root.add_child(game_inst)
	await frames(3)
	return game_inst


## 在关卡里按实例 ID 找据点
func _camp_of(instance_id: String):
	for camp in World.camps:
		if is_instance_valid(camp) and String(camp.camp_instance_id) == instance_id:
			return camp
	return null


## 用一个友军步兵当击杀者清掉一个营地（替英雄清营：人要站在营地圈里，圈外守卫挡伤害）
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


## 清营卡的总数里挑出最新的一张
func _last_capture() -> Dictionary:
	var captures := _reports_of("camp_capture")
	if captures.is_empty():
		return {}
	return captures[captures.size() - 1]


## 走到"清掉了、随时可以下令"这一步
func _ready_game():
	var game = await _open_game()
	var ally: PlayerState = game.ally_player()
	ally.food_cap = 50   # 人口给足，别让补房子搅了后面的账
	await _clear_camp(_camp_of("std_mine"))
	return game


## 开矿全流程走到"大厅完工、开始运转"
func _active_game():
	var game = await _ready_game()
	var ally: PlayerState = game.ally_player()
	var army = game.side("ally")["ai"]
	eq(game.expansions.request_build(), true, "下令开矿")
	ally.gold = 5000
	ally.lumber = 2000
	ok(await wait_until(func() -> bool: return game.expansions.status() == "building", 180),
		"队友攒够了，工地放下了")
	var hall: Node = game.expansions.hall()
	ok(hall != null and is_instance_valid(hall), "expansions.hall() 是工地")
	if hall == null:
		return game
	eq(hall.cells, SITE, "工地落在 [30,81,4,4]")
	hall.add_build_progress(float(hall.stats.build_time))
	ok(hall.is_constructed, "补满工期后完工")
	eq(game.expansions.status(), "active", "完工后状态是 active")
	eq(army.expansion_hall, hall, "势力 AI 记下了分矿大厅")
	return game


# ---------------------------------------------------------------------------
# 数据和校验
# ---------------------------------------------------------------------------

## 标准关、Boss 关搭得起来，大厅的地四周留 2 格是空的；教学关没有分矿（status 是 none）
func test_layouts() -> void:
	for level_key in ["standard", "boss"]:
		var result: Dictionary = LevelBuilder.build_level(level_key)
		ok(not result.has("error"), "%s 搭得起来（%s）" % [level_key, String(result.get("error", ""))])
		ok(PathGrid.is_rect_free(SITE, 2), "%s 分矿大厅的地 [30,81,4,4] 外扩 2 格是空的" % level_key)
		World.reset()
	var game = await _open_game("tutorial")
	eq(String(game.expansions.status()), "none", "教学关没有分矿地块，status 是 none")


## 关卡数据里 expansion_site 写坏：搭建返回错误
func test_bad_expansion_site() -> void:
	var base: Dictionary = DataRegistry.get_level("standard")
	var bad: Dictionary = base.duplicate(true)
	bad["expansion_site"] = [8, 44, 0, 0]   # 宽高是 0
	DataRegistry.levels["v3_bad_expansion"] = bad
	var result: Dictionary = LevelBuilder.build_level("v3_bad_expansion")
	ok(result.has("error"), "宽高是 0 的地块搭不起来：%s" % String(result.get("error", "")))
	ok(String(result.get("error", "")).contains("expansion_site"), "报错点名了 expansion_site")
	bad = base.duplicate(true)
	bad["expansion_site"] = [9999, 9999, 4, 4]   # 出了地图
	DataRegistry.levels["v3_bad_expansion2"] = bad
	result = LevelBuilder.build_level("v3_bad_expansion2")
	ok(result.has("error"), "出了地图的地块搭不起来：%s" % String(result.get("error", "")))
	DataRegistry.reload_all()   # 恢复底表（teardown 里还会再恢复一次）


# ---------------------------------------------------------------------------
# 没清守卫 / 清掉
# ---------------------------------------------------------------------------

## 守卫没清：locked，开不了
func test_locked_until_cleared() -> void:
	var game = await _open_game()
	eq(String(game.expansions.status()), "locked", "守卫没清时 status 是 locked")
	eq(game.expansions.request_build(), false, "没清守卫下令开不成")
	eq(String(game.expansions.status()), "locked", "状态没变")


## 清掉分矿营地：ready，清营卡有"解锁"行，info_rows 正好三样，
## 花费按数据块（大厅 385 金 205 木，没拿折扣），位置含"前哨"和"中距离"
func test_cleared_ready() -> void:
	var game = await _ready_game()
	eq(String(game.expansions.status()), "ready", "清掉守卫以后 status 是 ready")
	var unlock: Dictionary = {}
	for line in _last_capture().get("lines", []):
		if String(line.get("label", "")) == "解锁":
			unlock = line
	eq(String(unlock.get("text", "")), "这里可以开矿了（点营地，再点开矿）", "清营卡有'解锁'行，文字对")
	var unlock_alerts := 0
	for message in _alerts:
		if String(message).contains("这里可以开矿了"):
			unlock_alerts += 1
	eq(unlock_alerts, 1, "发了一条 alert")
	var rows: Array = game.expansions.info_rows()
	eq(rows.size(), 3, "info_rows 正好三行")
	if rows.size() == 3:
		eq(String(rows[0].get("label", "")), "花费", "第一行是花费")
		eq(String(rows[0].get("text", "")), "队友要花 385 金 205 木", "花费 = 大厅的造价（385 金 205 木）")
		eq(String(rows[1].get("label", "")), "出兵", "第二行是出兵")
		eq(String(rows[1].get("text", "")), "攒够以前出兵会慢：约 48 秒", "出兵按估计采金速度 8/秒 = 48 秒")
		eq(String(rows[2].get("label", "")), "位置", "第三行是位置")
		var pos_text := String(rows[2].get("text", ""))
		ok(pos_text.contains("前哨"), "位置行写了来源：%s" % pos_text)
		ok(pos_text.contains("中距离"), "位置行判定是中距离（1711 像素 > 600，V4-03 起前哨挪到了地图中央）：%s" % pos_text)
		ok(pos_text.contains("1711 像素"), "位置行写了距离 1711 像素：%s" % pos_text)


# ---------------------------------------------------------------------------
# 下令 / 攒钱
# ---------------------------------------------------------------------------

## 下令：saving、多养 5 个农民、攒钱队列里有一笔"分矿大厅"、战报三行；saving 期间再下令不行
func test_request_saves() -> void:
	var game = await _ready_game()
	var army = game.side("ally")["ai"]
	var workers_before: int = army.target_workers
	var player_gold: int = game.wallet.gold
	_reports.clear()
	eq(game.expansions.request_build(), true, "下令开矿")
	eq(String(game.expansions.status()), "saving", "状态变 saving")
	eq(army.target_workers, workers_before + 5, "队友要多养 5 个农民")
	eq(game.wallet.gold, player_gold, "下令不花玩家的钱")
	var queue: Array = army.funding_queue()
	eq(queue.size(), 1, "攒钱队列里有一笔")
	if queue.size() == 1:
		eq(String(queue[0]["label"]), "分矿大厅", "名字是分矿大厅")
		eq(int(queue[0]["cost"]["gold"]), 385, "要攒 385 金")
		eq(int(queue[0]["cost"]["lumber"]), 205, "要攒 205 木")
	eq(game.expansions.request_build(), false, "saving 期间再下令不行")
	var requested := _reports_of("expansion_requested")
	eq(requested.size(), 1, "发了一张 expansion_requested")
	if requested.size() == 1:
		eq(requested[0].get("lines", []).size(), 3, "卡上三行（就是 info_rows 那三样）")
		eq(String(requested[0].get("title", "")), "下令开矿", "标题是下令开矿")


## 攒钱期间（08 的规矩）：兵营队列不涨，状态行写着在攒钱
func test_saving_pauses_production() -> void:
	var game = await _open_game()
	var ally: PlayerState = game.ally_player()
	var army = game.side("ally")["ai"]
	ally.food_cap = 50
	ally.gold = 0   # 一个子儿都不留：开不了兵也付不起大厅（385 + 60 周转）
	ally.lumber = 0
	await _clear_camp(_camp_of("std_mine"))
	eq(game.expansions.request_build(), true, "下令开矿")
	await seconds(1.6)   # 等 AI 的第一次思考，攒钱状态才写进状态行
	var queue_size: int = 0
	for b in World.buildings_of(ally):
		if b.stats.key == "hu_barracks":
			queue_size = b.queue.size()
	eq(queue_size, 0, "兵营队列是空的")
	ok(String(army.status_line()).contains("分矿大厅"), "状态行写着在为分矿攒钱：%s" % army.status_line())
	await seconds(5.0)
	for b in World.buildings_of(ally):
		if b.stats.key == "hu_barracks":
			eq(b.queue.size(), 0, "攒钱期间兵营队列没有增加")
	eq(String(game.expansions.status()), "saving", "还在攒钱")


## 把队友的金木直接加够：下一阵 AI 思考里付钱、工地落在地块上、有人去施工，状态变 building
func test_funded_builds() -> void:
	var game = await _ready_game()
	var ally: PlayerState = game.ally_player()
	var player_spent: Vector2i = Vector2i(game.wallet.spent_on_self, game.wallet.spent_on_ally)
	eq(game.expansions.request_build(), true, "下令开矿")
	ally.gold = 5000
	ally.lumber = 2000
	ok(await wait_until(func() -> bool: return game.expansions.status() == "building", 180),
		"付清以后状态变 building")
	var hall: Node = game.expansions.hall()
	ok(hall != null and is_instance_valid(hall) and not hall.is_constructed, "大厅工地放下了")
	if hall != null and is_instance_valid(hall):
		eq(hall.cells, SITE, "工地在 [30,81,4,4]")
		ok(hall.builders.size() >= 1, "有农民在去施工（已经在工地名单里）")
	eq(Vector2i(game.wallet.spent_on_self, game.wallet.spent_on_ally), player_spent, "大厅是队友付的钱，玩家的钱包没花一分")


# ---------------------------------------------------------------------------
# 建好 / 被拆
# ---------------------------------------------------------------------------

## 完工：active、势力 AI 记下大厅；过一阵有 5 个农民在分矿采金（交付点用分矿大厅）
func test_active_workers_mine() -> void:
	var game = await _active_game()
	var ally: PlayerState = game.ally_player()
	var hall: Node = game.expansions.hall()
	ok(await wait_until(func() -> bool:
		var at_mine := 0
		for w in World.alive_units_of(ally):
			if w.stats.kind == "worker" and w.depot == hall and w.resource_type == "gold":
				at_mine += 1
		return at_mine >= 5
	, 2400), "5 个农民在分矿采金、交付给分矿大厅")
	eq(_reports_of("expansion_started").size(), 1, "发了一张 expansion_started")


## 拆掉大厅：关卡没有结束、状态 lost、target_workers 回到原值、农民回主基地、
## 到点（reopen_seconds）以后回到 ready；expansion_lost 战报发了
func test_hall_lost_and_reopen() -> void:
	var game = await _active_game()
	var ally: PlayerState = game.ally_player()
	var army = game.side("ally")["ai"]
	var hall: Node = game.expansions.hall()
	var workers_before: int = army.target_workers
	var killer = World.spawn_unit("or_grunt", game.side("enemy")["player"], hall.center() + Vector2(96, 0))
	hall.take_damage(99999.0, killer, "spell", true)
	await frames(3)
	eq(game.ended, false, "分矿被拆不算输")
	eq(String(game.expansions.status()), "lost", "状态是 lost")
	eq(army.target_workers, workers_before - 5, "target_workers 减回了原值（12）")
	eq(army.expansion_hall, null, "势力 AI 的分矿大厅清掉了")
	eq(game.expansions.hall(), null, "expansions.hall() 是 null")
	eq(_reports_of("expansion_lost").size(), 1, "发了一张 expansion_lost")
	# 农民下一轮被派回主基地（交付点又是主大厅）
	var main_hall: Node = game.side("ally")["hall"]
	ok(await wait_until(func() -> bool:
		var home := 0
		for w in World.alive_units_of(ally):
			if w.stats.kind == "worker" and w.depot == main_hall:
				home += 1
		return home >= 5
	, 600), "5 个农民回了主基地")
	# 到点能重开：把时钟拨过 reopen_seconds（180 秒）
	GameClock.now += 181.0
	await frames(3)
	eq(String(game.expansions.status()), "ready", "过了 reopen_seconds 回到 ready")
	ok(game.expansions.can_request(), "可以再下令")


# ---------------------------------------------------------------------------
# 折扣
# ---------------------------------------------------------------------------

## 拿了"开矿更便宜"并付清：花费 347 金 185 木（×0.9）；再买天赋 eco_6：295 金 157 木（×0.765）
func test_discount() -> void:
	var game = await _ready_game()
	var ally: PlayerState = game.ally_player()
	var army = game.side("ally")["ai"]
	var rows: Array = game.expansions.info_rows()
	eq(String(rows[0].get("text", "")), "队友要花 385 金 205 木", "没拿折扣是原价")
	# 09 的卡：grant 之后队友要付建造费，钱给够等付清，倍率才生效
	ok(game.ally_techs.grant("expansion_discount"), "拿到开矿更便宜")
	ally.gold = 5000
	ally.lumber = 2000
	ok(await wait_until(func() -> bool: return army.funding_queue().is_empty(), 120), "卡的钱付清了")
	rows = game.expansions.info_rows()
	eq(String(rows[0].get("text", "")), "队友要花 347 金 185 木", "×0.9 是 347 金 185 木")
	# 15 的天赋 eco_6（SaveData 指到临时文件，直接记账）
	SaveData.talents["eco_6"] = true
	rows = game.expansions.info_rows()
	eq(String(rows[0].get("text", "")), "队友要花 295 金 157 木", "再 ×0.85 是 295 金 157 木")


# ---------------------------------------------------------------------------
# 界面
# ---------------------------------------------------------------------------

## 选中清掉的分矿营地：卡上有三行和"开矿"按钮；saving 时按钮灰、文字对；
## 守卫没清时不显示按钮
func test_ui_button() -> void:
	var game = await _open_game()
	var hud = game.hud
	var mine = _camp_of("std_mine")
	game.hero_command.inspect_target(mine)
	await frames(3)
	var button: Button = hud.inspect_panel.find_child("ActionButton", true, false)
	ok(button != null, "查看卡里有动作按钮")
	if button == null:
		return
	eq(button.visible, false, "守卫没清：按钮不显示")
	await _clear_camp(mine)
	await frames(3)
	eq(button.visible, true, "清掉以后按钮显示")
	eq(String(button.text), "开矿", "按钮文字是开矿")
	eq(button.disabled, false, "按钮能点")
	var has_cost := false
	for label in hud.inspect_panel.find_children("*", "Label", true, false):
		if String(label.text).contains("队友要花"):
			has_cost = true
	ok(has_cost, "卡上有花费那一行")
	ok(game.expansions.request_build(), "下令开矿")
	await frames(3)
	eq(button.disabled, true, "saving 时按钮灰了")
	eq(String(button.text), "开矿中：等队友攒钱", "saving 时文字对")


# ---------------------------------------------------------------------------
# 改了数据行为跟着变
# ---------------------------------------------------------------------------

## 调数值把分矿农民改成 3：下令只多养 3 个；把重开时间改成 5 秒：拆了 5 秒就能重开。
## 目录里登记了这四项，标的是立刻生效
func test_tuning_follows_data() -> void:
	var game = await _ready_game()
	var tuning = tree.root.get_node("Tuning")
	for path in ["constants.expansion.workers", "constants.expansion.reopen_seconds",
			"constants.expansion.income_estimate_gold_per_second", "constants.expansion.near_px"]:
		ok(tuning.has_path(path), "%s 登记在可调目录里" % path)
		var entry: Dictionary = {}
		for item in tuning.entries():
			if String(item.get("path", "")) == path:
				entry = item
		eq(String(entry.get("effect", "")), "live", "%s 标的是立刻生效" % path)
	var army = game.side("ally")["ai"]
	var workers_before: int = army.target_workers
	ok(bool(tuning.set_value("constants.expansion.workers", 3.0, false)["ok"]), "分矿农民改成 3")
	ok(bool(tuning.set_value("constants.expansion.reopen_seconds", 5.0, false)["ok"]), "重开时间改成 5 秒")
	ok(bool(tuning.set_value("constants.expansion.income_estimate_gold_per_second", 10.0, false)["ok"]),
		"估计采金改成 10/秒")
	var rows: Array = game.expansions.info_rows()
	eq(String(rows[1].get("text", "")), "攒够以前出兵会慢：约 39 秒", "估计改了出兵跟着变（385 ÷ 10 = 39）")
	ok(game.expansions.request_build(), "下令开矿")
	eq(army.target_workers, workers_before + 3, "只多养 3 个农民")
	ally_gold(game, 5000)
	ok(await wait_until(func() -> bool: return game.expansions.status() == "building", 180), "攒够盖大厅")
	var hall: Node = game.expansions.hall()
	if hall != null and is_instance_valid(hall):
		var killer = World.spawn_unit("or_grunt", game.side("enemy")["player"], hall.center() + Vector2(96, 0))
		hall.take_damage(99999.0, killer, "spell", true)
		await frames(3)
		eq(String(game.expansions.status()), "lost", "大厅被拆")
		GameClock.now += 6.0
		await frames(3)
		eq(String(game.expansions.status()), "ready", "5 秒后就能重开")


## 给队友加金子的辅助（上面用）
func ally_gold(game: Node, amount: int) -> void:
	game.ally_player().gold = amount
	game.ally_player().lumber = 2000
