extends "res://tests/support/test_case.gd"
## V4-08 验收 B1-B3、C1-C3：库存、换批、升级、真实购买和失败保护。规格：docs/plans/v4/08_雇佣兵刷新.md 第 3、4 节。

const ShopsScript := preload("res://scripts/systems/shops.gd")
const MAIN := preload("res://scenes/main.tscn")
const TEST_SAVE := "user://test_v4_08_trade_save.json"
const MAP := Rect2(0, 0, 2400, 1600)


class FakeWallet extends Node:
	var gold: int = 1000


class FakeGame extends Node:
	var ally: PlayerState = null
	var hero = null
	var wallet: Node = null
	var ally_techs: Node = null
	var round_seed: int = 20270102

	func ally_player():
		return ally

	func shop_price_mult() -> float:
		return 1.0


class FailingAllyTechs extends Node:
	func spawn_reinforcements(_units: Array) -> Array:
		return []


var game_inst = null
var _fake: Node = null
var _fake_shops = null
var _save_path := ""
var _tuning
var _registry
var _roots_before := 0
var _reports: Array = []
var _alerts: Array = []
var _open: Array = []


func setup() -> void:
	World.reset()
	GameClock.reset()
	PathGrid.setup(Rect2(0, 0, 2560, 1920))
	World.rng.seed = 71
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	_tuning = tree.root.get_node("Tuning")
	_registry = tree.root.get_node("DataRegistry")
	_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()
	_reports = []
	_alerts = []
	_roots_before = tree.root.get_child_count()
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void:
		_reports.append(payload))
	listen(EventBus.alert, func(message: String, _pos: Vector2) -> void:
		_alerts.append(message))


func teardown() -> void:
	super.teardown()
	_close_game()
	_close_fake()
	_free_open()
	tree.paused = false
	_tuning.reset_all()
	_registry.reload_all()
	World.reset()
	GameClock.reset()
	SaveData.file_path = _save_path
	SaveData.load_data()
	eq(tree.root.get_child_count(), _roots_before, "场景树根节点数量回到测试前")


func _free_open() -> void:
	for node in _open:
		if node != null and is_instance_valid(node):
			node.free()
	_open.clear()


func _close_game() -> void:
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
		World.reset()
		GameClock.reset()
	game_inst = null


func _close_fake() -> void:
	if _fake_shops != null and is_instance_valid(_fake_shops):
		_fake_shops.free()
	_fake_shops = null
	if _fake != null and is_instance_valid(_fake):
		_fake.free()
	_fake = null


func _open_game(level_key: String = "standard", seed_value: int = 20270102):
	_close_game()
	game_inst = (MAIN as PackedScene).instantiate()
	game_inst.level_key = level_key
	game_inst.round_seed_override = seed_value
	tree.root.add_child(game_inst)
	await frames(3)
	return game_inst


func _camp_of(instance_id: String):
	for camp in World.camps:
		if is_instance_valid(camp) and String(camp.camp_instance_id) == instance_id:
			return camp
	return null


## 用一方的步兵清掉营地（圈内结算，照 v3_13 / v4_07 的写法）
func _clear_camp(camp, player = null) -> void:
	ok(camp != null, "找到了营地")
	if camp == null:
		return
	if player == null:
		player = game_inst.ally_player()
	var killer = World.spawn_unit("hu_footman", player, camp.global_position + Vector2(60, 0))
	await frames(2)
	for guard in camp.guards.duplicate():
		if is_instance_valid(guard):
			guard.take_damage(99999.0, killer, "spell", true)
	await frames(2)
	ok(bool(camp.is_captured), "营地清掉了（%s）" % String(camp.camp_instance_id))


func _reports_of(kind: String) -> Array:
	var result: Array = []
	for payload in _reports:
		if String(payload.get("kind", "")) == kind:
			result.append(payload)
	return result


func _line_of(payload: Dictionary, label: String) -> Dictionary:
	for line in payload.get("lines", []):
		if String(line.get("label", "")) == label:
			return line
	return {}


func _last_capture() -> Dictionary:
	var captures := _reports_of("camp_capture")
	return captures.back() if not captures.is_empty() else {}


func _unlock_alert_count() -> int:
	var count := 0
	for message in _alerts:
		if String(message).contains("可以用了"):
			count += 1
	return count


func _merc_entry(offer_key: String) -> Dictionary:
	for entry in DataRegistry.get_shop("mercenary").get("pool", []):
		if entry is Dictionary and String(entry.get("key", "")) == offer_key:
			return entry
	return {}


func _row_of(request: Dictionary, id: String) -> Dictionary:
	for row in request.get("rows", {}).get("buy", []):
		if String(row.get("id", "")) == id:
			return row
	return {}


func _row_by_key(request: Dictionary, key: String) -> Dictionary:
	for row in request.get("rows", {}).get("buy", []):
		if String(row.get("key", "")) == key:
			return row
	return {}


## 把当前批的两行改成指定两种、给定余量（测试构造用；批号和截止时刻保持有效）
func _force_stock(shops, key_a: String, left_a: int, key_b: String, left_b: int, batch: int = 1) -> void:
	shops._merc_batch = batch
	shops._merc_rows = [{"key": key_a, "left": left_a}, {"key": key_b, "left": left_b}]
	shops._merc_next_at = GameClock.now + 120.0


func _alive_ally(game, key: String) -> Array:
	return World.alive_units_of(game.ally_player()).filter(func(unit: Node) -> bool:
		return String(unit.stats.key) == key)


## 目标单位数（全图）——保存/恢复时检查“不重复派兵”用
func _all_alive_units() -> int:
	var count := 0
	for unit in World.units:
		if is_instance_valid(unit) and not unit.dead:
			count += 1
	return count


# ---------------------------------------------------------------------------
# B1：三关开门
# ---------------------------------------------------------------------------

## 教学关没有雇佣兵营地：按钮不显示、没货、买不了
func test_b1_tutorial_has_no_mercenary() -> void:
	var game = await _open_game("tutorial")
	var shops = game.shops
	eq(shops.is_open("mercenary"), false, "教学关雇佣兵营地没开")
	eq((game.hud.shop_buttons["mercenary"] as Button).visible, false, "教学关没有雇佣兵按钮")
	var request: Dictionary = shops.mercenary_request()
	eq(int(request.get("batch", 0)), 0, "没开门没有批次")
	eq(request["rows"]["buy"], [] as Array, "没开门没有货")
	eq(String(request["footer_text"]), "开门后每 120 秒换一批", "没开门页脚只介绍规则")
	game.wallet.gold = 500
	eq(shops.buy_mercenaries("merc_1_kobold"), false, "教学关买不了雇佣兵")
	eq(int(game.wallet.gold), 500, "钱没变")
	await frames(70)
	eq(shops._merc_batch, 0, "等了一会儿也不会凭空有货")


## 标准关：敌方清营不算开门；友方清 std_merc 当场开首批、只报一次解锁、多清同类不重置；
## 不开抽屉也会换批
func test_b1_standard_enemy_first_capture_repeat_and_closed_drawer() -> void:
	var game = await _open_game("standard")
	var shops = game.shops
	var merc = _camp_of("std_merc")
	ok(merc != null, "标准关有 std_merc")
	if merc == null:
		return
	eq(shops.is_open("mercenary"), false, "开局没开门")
	game.wallet.gold = 500
	eq(shops.buy_mercenaries("merc_1_kobold"), false, "没开门买不了")
	eq(int(game.wallet.gold), 500, "没开门钱没变")
	# 敌方清营：不算开门
	await _clear_camp(merc, game.side("enemy")["player"])
	eq(merc.captured_by, game.side("enemy")["player"], "std_merc 归了敌方")
	eq(shops.is_open("mercenary"), false, "敌方清的不开门")
	eq(shops._merc_batch, 0, "敌方清的不出首批")
	eq(_unlock_alert_count(), 0, "敌方清的不发解锁提示")
	eq(shops.mercenary_request()["rows"]["buy"], [] as Array, "敌方清完仍然没货")
	# 重开一局：友方首占
	await _open_game("standard")
	game = game_inst
	shops = game.shops
	merc = _camp_of("std_merc")
	game.wallet.gold = 500
	GameClock.now = 190.0
	_reports.clear()
	_alerts.clear()
	var capture_before: int = _reports_of("camp_capture").size()
	await _clear_camp(merc)
	eq(shops.is_open("mercenary"), true, "友方清掉 std_merc 开门")
	eq(shops._merc_batch, 1, "开门当场出第 1 批")
	eq(_reports_of("camp_capture").size(), capture_before + 1, "发了一张清营卡")
	var unlock := _line_of(_last_capture(), "解锁")
	ok(not unlock.is_empty(), "清营卡里有解锁一行")
	if not unlock.is_empty():
		eq(String(unlock.get("text", "")), "雇佣兵营地可以用了（右下角）", "解锁行的文字")
	eq(_unlock_alert_count(), 1, "只发一条解锁提示")
	var request: Dictionary = shops.mercenary_request()
	eq(request["rows"]["buy"].size(), 2, "开门当时就有两行现货")
	eq(int(request["batch"]), 1, "请求里是第 1 批")
	near(float(request["refresh_left"]), 120.0 - (GameClock.now - 190.0), 0.05, "首批截止时刻是开门时间加 120 秒")
	var rows_before: Array = shops._merc_rows.duplicate(true)
	var next_before: float = shops._merc_next_at
	var batch_before: int = shops._merc_batch
	# 同类再占：再清一座雇佣兵营地，不重置库存、不再报解锁
	var extra = World.spawn_camp("camp_mercenary_medium", Vector2(420, 420))
	await frames(2)
	await _clear_camp(extra)
	eq(extra.is_captured, true, "第二座雇佣兵营地清掉了（前置）")
	eq(shops._merc_batch, batch_before, "多清同类不重置批次")
	eq(shops._merc_rows, rows_before, "多清同类不变动当前货和余量")
	near(shops._merc_next_at, next_before, 0.0001, "多清同类不改换批时刻")
	eq(_unlock_alert_count(), 1, "解锁提示还是一条")
	var unlock2 := _line_of(_last_capture(), "解锁")
	ok(unlock2.is_empty(), "第二张清营卡没有解锁行")
	# 不开抽屉也会换批：把时钟拨过换批点，等物理帧，不调 request
	GameClock.now = next_before + 0.5
	await frames(2)
	eq(shops._merc_batch, batch_before + 1, "抽屉关着也会自动换批")
	request = shops.mercenary_request()
	eq(request["rows"]["buy"].size(), 2, "新批还是两种")
	ok(int(request["batch"]) == batch_before + 1, "请求里是新批次")


## Boss 关：同样由友方清 boss_merc 开门，敌方清不算
func test_b1_boss_level() -> void:
	var game = await _open_game("boss")
	var shops = game.shops
	var merc = _camp_of("boss_merc")
	ok(merc != null, "Boss 关有 boss_merc")
	if merc == null:
		return
	eq(shops.is_open("mercenary"), false, "Boss 关开局没开门")
	eq(shops.mercenary_request()["rows"]["buy"], [] as Array, "Boss 关开局没货")
	await _clear_camp(merc, game.side("enemy")["player"])
	eq(shops.is_open("mercenary"), false, "Boss 关敌方清的不开门")
	await _open_game("boss")
	game = game_inst
	shops = game.shops
	merc = _camp_of("boss_merc")
	GameClock.now = 230.0
	await _clear_camp(merc)
	eq(shops.is_open("mercenary"), true, "Boss 关友方清掉 boss_merc 开门")
	eq(shops._merc_batch, 1, "Boss 关开门当场出第 1 批")
	eq(shops.mercenary_request()["rows"]["buy"].size(), 2, "Boss 关也有两行现货")
	near(shops._merc_next_at, GameClock.now + 120.0, 0.2, "Boss 关首批截止时刻也是开门加 120 秒")


# ---------------------------------------------------------------------------
# B2：换批的时间算术、暂停和结算（假关卡，时间直接拨）
# ---------------------------------------------------------------------------

func test_b2_batch_clock_pause_and_finish() -> void:
	World.reset()
	GameClock.reset()
	PathGrid.setup(MAP)
	var ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	var wallet := FakeWallet.new()
	_open.append(wallet)
	_fake = FakeGame.new()
	_fake.ally = ally
	_fake.wallet = wallet
	_fake.round_seed = 424242
	var camp := World.spawn_camp("camp_mercenary_medium", Vector2(600, 400))
	await frames(2)
	GameClock.now = 190.0
	camp.is_captured = true
	camp.captured_by = ally
	_fake_shops = ShopsScript.new()
	_fake_shops.configure(_fake)
	tree.root.add_child(_fake)
	tree.root.add_child(_fake_shops)
	var seen_batches: Array = []
	var on_change := func() -> void:
		seen_batches.append(int(_fake_shops._merc_batch))
	_fake_shops.state_changed.connect(on_change)
	var request: Dictionary = _fake_shops.mercenary_request()
	eq(int(request["batch"]), 1, "190 秒开门：第 1 批")
	near(float(request["refresh_left"]), 120.0, 0.001, "首批还剩 120 秒")
	near(_fake_shops._merc_next_at, 310.0, 0.001, "下次换批在 310 秒")
	var rows1: Array = request["rows"]["buy"].duplicate(true)
	# 309.99：还是第 1 批
	GameClock.now = 309.99
	request = _fake_shops.mercenary_request()
	eq(int(request["batch"]), 1, "309.99 秒还是第 1 批")
	eq(_sorted_keys(request), _sorted_keys_rows(rows1), "309.99 秒货物不变")
	near(float(request["refresh_left"]), 0.01, 0.001, "309.99 秒还剩 0.01 秒")
	near(_fake_shops._merc_next_at, 310.0, 0.001, "截止时刻还是 310")
	# 310：换成第 2 批；同一时刻再查不重复换批
	var changes_before: int = seen_batches.size()
	GameClock.now = 310.0
	request = _fake_shops.mercenary_request()
	eq(int(request["batch"]), 2, "310 秒换成第 2 批")
	eq(request["rows"]["buy"].size(), 2, "新批还是两行（旧货不累加）")
	near(_fake_shops._merc_next_at, 430.0, 0.001, "下次换批顺延到 430 秒")
	near(float(request["refresh_left"]), 120.0, 0.001, "第 2 批剩 120 秒")
	eq(seen_batches.size(), changes_before + 1, "换批只通知一次")
	var rows2: Array = request["rows"]["buy"].duplicate(true)
	var next2: float = _fake_shops._merc_next_at
	request = _fake_shops.mercenary_request()
	eq(int(request["batch"]), 2, "310 秒再查一次还是第 2 批")
	eq(_sorted_keys(request), _sorted_keys_rows(rows2), "重复查询不改货")
	near(_fake_shops._merc_next_at, next2, 0.0001, "重复查询不改截止时刻")
	eq(seen_batches.size(), changes_before + 1, "重复查询不多发通知")
	eq(int(seen_batches.back()), 2, "通知时状态已经写完整（是第 2 批）")
	# 671：跳过 2 批，到第 5 批，下次在 790
	GameClock.now = 671.0
	request = _fake_shops.mercenary_request()
	eq(int(request["batch"]), 5, "671 秒是第 5 批")
	near(_fake_shops._merc_next_at, 790.0, 0.001, "下次换批在 790 秒")
	near(float(request["refresh_left"]), 119.0, 0.001, "671 秒时还剩 119 秒")
	eq(request["rows"]["buy"].size(), 2, "跨多批只有当前两行，旧货不累加")
	for i in 4:
		eq(int(_fake_shops.mercenary_request()["batch"]), 5, "重复查询不推进批次")
	# 暂停：不推进
	tree.paused = true
	GameClock.now = 800.0
	await frames(3)
	eq(_fake_shops._merc_batch, 5, "暂停时时钟过了 790 也不换批")
	tree.paused = false
	await frames(2)
	eq(_fake_shops._merc_batch, 6, "恢复以后补一次换批到第 6 批")
	# 结算：不再刷新、不再交易
	GameClock.now = 2000.0
	_fake_shops.finish_match()
	request = _fake_shops.mercenary_request()
	eq(int(request["batch"]), 6, "结算后不刷新")
	eq(wallet.gold, 1000, "结算后钱包没动")
	for row in request["rows"]["buy"]:
		eq(_fake_shops.buy_mercenaries(String(row["id"])), false, "结算后买不了")
	eq(wallet.gold, 1000, "结算后购买不减钱")
	_fake_shops.state_changed.disconnect(on_change)


func _sorted_keys(request: Dictionary) -> Array:
	var keys: Array = []
	for row in request.get("rows", {}).get("buy", []):
		keys.append("%s:%d" % [String(row["key"]), int(row["left"])])
	keys.sort()
	return keys


func _sorted_keys_rows(rows: Array) -> Array:
	var keys: Array = []
	for row in rows:
		keys.append("%s:%d" % [String(row["key"]), int(row["left"])])
	keys.sort()
	return keys


func _row_keys_in_order(_request: Dictionary) -> Array:
	return ["text", "placeholder"]


# ---------------------------------------------------------------------------
# B3：首次清营同时升级；中途升降级、查看、重开、改请求副本
# ---------------------------------------------------------------------------

func test_b3_level_change_mid_batch() -> void:
	# 找一个种子，让 1 级和 2 级抽出来的首批不一样（这样能看出首批是按清营后的 2 级抽的）
	var probe := ShopsScript.new()
	var probe_game := FakeGame.new()
	probe.game = probe_game
	var chosen_seed := -1
	var expected_level2: Array = []
	for s in range(1, 80):
		probe_game.round_seed = s
		var r1: Array = probe._roll_merc_batch(1, 1)
		var r2: Array = probe._roll_merc_batch(1, 2)
		if r1 != r2:
			chosen_seed = s
			expected_level2 = r2
			break
	probe.free()
	probe_game.free()
	ok(chosen_seed > 0, "找到首批按 1 级和 2 级抽结果不同的种子")
	var game = await _open_game("standard", chosen_seed)
	var shops = game.shops
	game.wallet.gold = 1000
	var cards: Array = []
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void:
		if String(payload.get("kind", "")) == "neutral_level_up":
			cards.append(payload))
	GameClock.now = 190.0
	# 先清两座共 640 经验（不到 745 的 2 级门槛），再清 std_merc 的 150 同时跨过门槛
	await _clear_camp(_camp_of("std_lab"))
	await _clear_camp(_camp_of("std_corner"))
	eq(shops.neutral_level(), 1, "清两座后还是 1 级（640 < 745）")
	var open_at := [-1.0]
	var merc_camp = _camp_of("std_merc")
	listen(EventBus.camp_captured, func(camp) -> void:
		if camp == merc_camp:
			open_at[0] = GameClock.now)
	await _clear_camp(merc_camp)
	eq(shops.neutral_level(), 2, "首次清营同时升到 2 级")
	eq(shops._merc_batch, 1, "开门当场是第 1 批")
	eq(shops._merc_rows, expected_level2, "首批按清营后的 2 级候选抽")
	ok(open_at[0] > 0.0, "记到了清营时刻")
	near(shops._merc_next_at, open_at[0] + 120.0, 0.001, "截止时刻是开门加 120 秒")
	ok(cards.size() >= 1, "升到 2 级发了升级卡")
	var merc_line := ""
	for card in cards:
		if String(card.get("title", "")) == "威名升到 2 级":
			merc_line = String((card["lines"][1] as Dictionary).get("text", ""))
	eq(merc_line, "以后可能来牧师、豺狼人卫兵、骑士", "升级卡只提示可能新来的兵")
	var rows_before: Array = shops._merc_rows.duplicate(true)
	var next_before: float = shops._merc_next_at
	var batch_before: int = shops._merc_batch
	# 中途升到 3 级：当前货、余量、截止时刻不变，本批仍能买；升级卡只说可能来
	_tuning.set_value("constants.neutral_progress.level2_at", 0.0, false)
	_tuning.set_value("constants.neutral_progress.level3_at", 0.0, false)
	eq(shops.neutral_level(), 3, "拨到 3 级")
	await seconds(1.1)
	var got_lv3 := false
	for card in cards:
		if String(card.get("title", "")) == "威名升到 3 级":
			got_lv3 = true
			eq(String((card["lines"][1] as Dictionary).get("text", "")), "以后可能来食人魔、石头人", "3 级卡只提示可能新来的兵")
	ok(got_lv3, "升到 3 级有升级卡")
	var request: Dictionary = shops.mercenary_request()
	eq(request["rows"]["buy"].size(), 2, "升到 3 级当前还是两行")
	eq(shops._merc_rows, rows_before, "升到 3 级不改当前货和余量")
	near(shops._merc_next_at, next_before, 0.0001, "升到 3 级不改截止时刻")
	eq(shops._merc_batch, batch_before, "升到 3 级不额外换批")
	# 本批已经上架的仍能买
	var buy_row: Dictionary = request["rows"]["buy"][0]
	var price := int(_merc_entry(String(buy_row["key"]))["price"])
	var gold_before: int = game.wallet.gold
	eq(shops.buy_mercenaries(String(buy_row["id"])), true, "升到 3 级后本批已有的兵还能买")
	eq(int(game.wallet.gold), gold_before - price, "按原单价扣钱")
	# 查看、关闭重开抽屉不改库存
	shops._sync_merc_stock()
	var rows_after_buy: Array = shops._merc_rows.duplicate(true)
	game.hud.open_rail("mercenary")
	await frames(2)
	eq(shops._merc_batch, batch_before, "打开抽屉不换批")
	eq(shops._merc_rows, rows_after_buy, "打开抽屉不改库存")
	game.hud.close_rail()
	shops._sync_merc_stock()
	eq(shops._merc_rows, rows_after_buy, "关闭抽屉不改库存")
	# 修改请求返回的副本不影响库存
	var copy: Dictionary = shops.mercenary_request()
	(copy["rows"]["buy"] as Array).clear()
	copy["batch"] = 99
	var again: Dictionary = shops.mercenary_request()
	eq(int(again["batch"]), batch_before, "改请求副本的批号不影响库存")
	eq(again["rows"]["buy"].size(), 2, "改请求副本的行不影响库存")
	eq(shops._merc_rows, rows_after_buy, "库存还是原样")
	# 中途降到 1 级：不换批
	_tuning.set_value("constants.neutral_progress.level2_at", 1.0, false)
	_tuning.set_value("constants.neutral_progress.level3_at", 1.0, false)
	eq(shops.neutral_level(), 1, "拨回 1 级")
	request = shops.mercenary_request()
	eq(shops._merc_batch, batch_before, "降到 1 级不额外换批")
	eq(shops._merc_rows, rows_after_buy, "降到 1 级不改当前货和余量")
	# 到期才按新等级 1 级抽下一批
	GameClock.now = next_before + 0.1
	request = shops.mercenary_request()
	eq(int(request["batch"]), batch_before + 1, "到期换成下一批")
	eq(shops._merc_rows, shops._roll_merc_batch(batch_before + 1, 1), "下一批按新等级 1 级的候选抽")
	for row in request["rows"]["buy"]:
		ok(_merc_entry(String(row["key"])).get("min_level", 0) <= 1, "下一批只有 1 级候选里的兵")
	_tuning.reset_all()


# ---------------------------------------------------------------------------
# C1：逐种真实购买
# ---------------------------------------------------------------------------

func test_c1_buy_every_unit_kind() -> void:
	var game = await _open_game("standard")
	var shops = game.shops
	await _clear_camp(_camp_of("std_merc"))
	game.wallet.gold = 5000
	var ally: PlayerState = game.ally_player()
	var army = game._bases["ally"]["ai"]
	var expected_buys := 0
	var request: Dictionary = {}
	var row: Dictionary = {}
	for entry in DataRegistry.get_shop("mercenary").get("pool", []):
		var offer_key := String((entry as Dictionary)["key"])
		var unit_key := String(entry["unit_key"])
		var price := int(entry["price"])
		var merc_name := String(entry["name_cn"])
		var other_key := "kobold" if offer_key != "kobold" else "footman"
		_force_stock(shops, offer_key, 1, other_key, 1)
		request = shops.mercenary_request()
		row = _row_by_key(request, offer_key)
		ok(not row.is_empty(), "%s 在请求里" % offer_key)
		if row.is_empty():
			continue
		var offer_id := String(row["id"])
		eq(offer_id, "merc_1_%s" % offer_key, "%s 的 id 是 merc_批号_key" % offer_key)
		eq(String(row["price_text"]), "%d 金" % price, "%s 的单价" % merc_name)
		eq(int(row["left"]), 1, "%s 先剩 1 名" % merc_name)
		var gold_before: int = game.wallet.gold
		var spent_before: int = game.wallet.spent_on_ally
		var total_units_before: int = World.alive_units_of(ally).size()
		var same_kind_before: int = _alive_ally(game, unit_key).size()
		var army_count_before: int = army._army_count()
		var food_before: int = ally.food_used
		var kobolds_before: int = game.blueprints._kobolds.size()
		var buys_before: int = shops._buys
		_reports.clear()
		eq(shops.buy_mercenaries(offer_id), true, "买一名 %s" % merc_name)
		eq(int(game.wallet.gold), gold_before - price, "%s 扣了单价 %d" % [merc_name, price])
		eq(game.wallet.spent_on_ally, spent_before + price, "%s 算在给队友花的钱里" % merc_name)
		eq(_alive_ally(game, unit_key).size(), same_kind_before + 1, "场上只多了一名 %s" % merc_name)
		eq(World.alive_units_of(ally).size(), total_units_before + 1, "友军单位总数 +1")
		var spawned: Array = _alive_ally(game, unit_key)
		var unit = spawned.back()
		eq(String(unit.stats.key), unit_key, "生成的是 %s" % unit_key)
		eq(unit.player, ally, "新兵归友方")
		eq(String(unit.stats.faction), "human", "新兵是友方阵营")
		ok(unit.stats.can_fight, "新兵能战斗")
		eq(unit.stats.food, 0, "新兵不占人口")
		ok(not unit.move_path.is_empty(), "新兵走向集结点")
		eq(army._army_count(), army_count_before, "%s 不计入 AI 的养兵名额" % merc_name)
		eq(ally.food_used, food_before, "买 %s 不加人口" % merc_name)
		eq(game.blueprints._kobolds.size(), kobolds_before, "买 %s 不动营房的狗头人名单" % merc_name)
		if offer_key == "kobold":
			ok(not game.blueprints._kobolds.has(unit), "雇来的狗头人不在营房维护的 _kobolds 里")
		eq(shops._buys, buys_before + 1, "购买次数加一")
		eq(int(_row_by_key(shops.mercenary_request(), offer_key).get("left", -1)), 0, "%s 的余量减到 0" % merc_name)
		var bought := _reports_of("mercenaries_bought")
		eq(bought.size(), 1, "发了一张 mercenaries_bought")
		if bought.size() == 1:
			expected_buys += 1
			var card: Dictionary = bought[0]
			eq(String(card.get("title", "")), "雇佣兵：%s" % merc_name, "战报标题")
			eq(String(card.get("source_id", "")), "shop:mercenary:buy:%s:%d" % [offer_id, shops._buys], "战报来源带批号和累计次数")
			var lines: Array = card.get("lines", [])
			eq(lines.size(), 3, "卡上三行")
			if lines.size() == 3:
				eq(int(lines[0].get("before", -1)), gold_before, "金币行 before")
				eq(int(lines[0].get("after", -1)), gold_before - price, "金币行 after")
				eq(int(lines[0].get("delta", 0)), -price, "金币行 delta")
				eq(String(lines[1].get("text", "")), "队友得到了 %s" % merc_name, "援军行文字")
				eq(String(lines[2].get("text", "")), "本批售罄", "库存行写售罄")
	eq(expected_buys, 8, "8 种兵都买过一次")
	eq(game.blueprints._kobolds.size(), 0, "整个流程里营房名单一直是空的")
	# 价格倍率生效：买通用树“商店便宜一成”，显示和实扣都打九折
	SaveData.merits = 500
	ok(SaveData.buy_talent("gen_3"), "买下 gen_3：商店便宜一成")
	near(game.shop_price_mult(), 0.9, 0.001, "加成生效（乘数 0.9）")
	_force_stock(shops, "footman", 1, "kobold", 1)
	request = shops.mercenary_request()
	row = _row_by_key(request, "footman")
	var discounted := roundi(35.0 * 0.9)
	eq(String(row.get("price_text", "")), "%d 金" % discounted, "折扣后的显示价")
	var gold_before_disc: int = game.wallet.gold
	eq(shops.buy_mercenaries(String(row["id"])), true, "折扣价买步兵")
	eq(int(game.wallet.gold), gold_before_disc - discounted, "实扣折扣价 %d" % discounted)
	ok(SaveData.refund_talent("gen_3"), "退掉 gen_3 恢复原价")


# ---------------------------------------------------------------------------
# C2：失败和重入保护
# ---------------------------------------------------------------------------

func test_c2_last_one_reentry_and_failures() -> void:
	var game = await _open_game("standard")
	var shops = game.shops
	await _clear_camp(_camp_of("std_merc"))
	game.wallet.gold = 1000
	_force_stock(shops, "footman", 1, "kobold", 2, 1)
	var request: Dictionary = shops.mercenary_request()
	var id_a := String(_row_by_key(request, "footman")["id"])
	var id_b := String(_row_by_key(request, "kobold")["id"])
	# 钱包信号里重入买另一行：最后一名只能成交一次
	var reentry: Array = []
	var on_wallet := func(_gold: int, _delta: int) -> void:
		if reentry.is_empty():
			reentry.append(shops.buy_mercenaries(id_b))
	listen(game.wallet.changed, on_wallet)
	var gold_before: int = game.wallet.gold
	var spent_before: int = game.wallet.spent_on_ally
	var units_before: int = World.alive_units_of(game.ally_player()).size()
	_reports.clear()
	var buys_before: int = shops._buys
	eq(shops.buy_mercenaries(id_a), true, "买走只剩一名的步兵")
	eq(game.wallet.changed.is_connected(on_wallet), true, "钱包信号连上了")
	game.wallet.changed.disconnect(on_wallet)
	eq(reentry, [false], "钱包信号同步回调里重入买另一行被挡住")
	eq(int(game.wallet.gold), gold_before - 35, "只扣了一次钱")
	eq(game.wallet.spent_on_ally, spent_before + 35, "只记一次给队友花费")
	eq(World.alive_units_of(game.ally_player()).size(), units_before + 1, "只多了一名兵")
	eq(_reports_of("mercenaries_bought").size(), 1, "只发一张成功战报")
	eq(shops._buys, buys_before + 1, "成功次数只加一")
	eq(int(_row_by_key(shops.mercenary_request(), "footman")["left"]), 0, "步兵余量归零")
	eq(int(_row_by_key(shops.mercenary_request(), "kobold")["left"]), 2, "狗头人余量没被重入买走")
	# 售罄再点、连点：库存、钱包各项、兵数、成功次数、战报数都不变
	var snap_gold: int = game.wallet.gold
	var snap_spent: int = game.wallet.spent_on_ally
	var snap_self: int = game.wallet.spent_on_self
	var snap_earned: int = game.wallet.total_earned()
	var snap_units: int = _all_alive_units()
	var snap_reports: int = _reports_of("mercenaries_bought").size()
	var snap_buys: int = shops._buys
	for i in 3:
		eq(shops.buy_mercenaries(id_a), false, "售罄后再点买不成")
	eq(int(game.wallet.gold), snap_gold, "售罄再点金币不变")
	eq(game.wallet.spent_on_ally, snap_spent, "售罄再点给队友花费不变")
	eq(game.wallet.spent_on_self, snap_self, "售罄再点自己花费不变")
	eq(game.wallet.total_earned(), snap_earned, "售罄再点累计收入不变")
	eq(_all_alive_units(), snap_units, "售罄再点兵数不变")
	eq(_reports_of("mercenaries_bought").size(), snap_reports, "售罄再点战报数不变")
	eq(shops._buys, snap_buys, "售罄再点成功次数不变")
	# 余额不足
	game.wallet.gold = 19
	eq(shops.buy_mercenaries(id_b), false, "余额 19 买不起 20 的狗头人")
	eq(int(game.wallet.gold), 19, "余额不足金币不变")
	eq(game.wallet.spent_on_ally, snap_spent, "余额不足给队友花费不变")
	eq(_all_alive_units(), snap_units, "余额不足兵数不变")
	eq(_reports_of("mercenaries_bought").size(), snap_reports, "余额不足战报数不变")
	eq(shops._buys, snap_buys, "余额不足成功次数不变")
	eq(int(_row_by_key(shops.mercenary_request(), "kobold")["left"]), 2, "余额不足库存不变")
	# 伪造 id
	game.wallet.gold = 1000
	for fake_id in ["merc_1_not_exist", "mercenaries_light", "merc_1_kobold_x", "merc_99_kobold", "merc_2_kobold", ""]:
		eq(shops.buy_mercenaries(String(fake_id)), false, "伪造/过期 id 买不成：%s" % String(fake_id))
	eq(int(game.wallet.gold), 1000, "伪造 id 金币不变")
	eq(int(_row_by_key(shops.mercenary_request(), "kobold")["left"]), 2, "伪造 id 库存不变")
	eq(_reports_of("mercenaries_bought").size(), snap_reports, "伪造 id 不发战报")
	# 派兵失败：钱包余额、给队友花费、累计收入、库存、成功次数、战报全恢复
	var original_techs = game.ally_techs
	var failing := FailingAllyTechs.new()
	_open.append(failing)
	game.ally_techs = failing
	var earned_before: Dictionary = game.wallet.earned.duplicate()
	gold_before = game.wallet.gold
	spent_before = game.wallet.spent_on_ally
	snap_units = _all_alive_units()
	snap_reports = _reports_of("mercenaries_bought").size()
	buys_before = shops._buys
	eq(shops.buy_mercenaries(id_b), false, "派兵返回空数组时购买失败")
	game.ally_techs = original_techs
	eq(int(game.wallet.gold), gold_before, "派兵失败余额恢复")
	eq(game.wallet.spent_on_ally, spent_before, "派兵失败 spent_on_ally 恢复")
	eq(game.wallet.earned, earned_before, "派兵失败 came earned 没有多记（不是普通收入）")
	eq(_all_alive_units(), snap_units, "派兵失败兵数不变")
	eq(_reports_of("mercenaries_bought").size(), snap_reports, "派兵失败不发战报")
	eq(shops._buys, buys_before, "派兵失败成功次数不变")
	eq(int(_row_by_key(shops.mercenary_request(), "kobold")["left"]), 2, "派兵失败库存恢复")
	# 结算后购买
	shops.finish_match()
	gold_before = game.wallet.gold
	units_before = _all_alive_units()
	snap_reports = _reports_of("mercenaries_bought").size()
	eq(shops.buy_mercenaries(id_b), false, "结算后买不了")
	eq(int(game.wallet.gold), gold_before, "结算后金币不变")
	eq(_all_alive_units(), units_before, "结算后兵数不变")
	eq(_reports_of("mercenaries_bought").size(), snap_reports, "结算后不发战报")


# ---------------------------------------------------------------------------
# C3：连续两批都有步兵，旧批 id 不能买新货；售罄不会提前补货
# ---------------------------------------------------------------------------

func test_c3_old_batch_id_and_sold_out_no_early_refill() -> void:
	# 把候选池临时缩成步兵和狗头人两种：每批必定两种都有，方便验“同一兵种新旧批 id”
	var saved_pool: Array = DataRegistry.shops["mercenary"]["pool"]
	var footman_entry := _merc_entry("footman")
	var kobold_entry := _merc_entry("kobold")
	DataRegistry.shops["mercenary"]["pool"] = [footman_entry, kobold_entry]
	var game = await _open_game("standard")
	var shops = game.shops
	await _clear_camp(_camp_of("std_merc"))
	game.wallet.gold = 300
	var request: Dictionary = shops.mercenary_request()
	eq(int(request["batch"]), 1, "开局是第 1 批")
	var old_row := _row_by_key(request, "footman")
	ok(not old_row.is_empty(), "第 1 批有步兵")
	var old_id := String(old_row["id"])
	eq(old_id, "merc_1_footman", "第 1 批步兵 id")
	var old_next: float = shops._merc_next_at
	# 换批：第 2 批同样有步兵
	GameClock.now = old_next + 0.5
	request = shops.mercenary_request()
	eq(int(request["batch"]), 2, "到期换成第 2 批")
	var new_row := _row_by_key(request, "footman")
	ok(not new_row.is_empty(), "第 2 批也有步兵（同一兵种换了批号）")
	var new_id := String(new_row["id"])
	eq(new_id, "merc_2_footman", "第 2 批步兵 id 带新批号")
	var new_left := int(new_row["left"])
	var kobold_left := int(_row_by_key(request, "kobold")["left"])
	var rows_before: Array = request["rows"]["buy"].duplicate(true)
	# 点上一批的按钮 id：拒绝，新库存和余额不变
	eq(shops.buy_mercenaries(old_id), false, "旧批 id 不能买新货（哪怕新批也有步兵）")
	eq(int(game.wallet.gold), 300, "点旧 id 余额不变")
	request = shops.mercenary_request()
	eq(request["rows"]["buy"], rows_before, "点旧 id 新库存不变")
	eq(int(_row_by_key(request, "footman")["left"]), new_left, "新批步兵余量不变")
	eq(int(_row_by_key(request, "kobold")["left"]), kobold_left, "新批狗头人余量不变")
	eq(shops.mercenary_request()["batch"], 2, "仍是第 2 批")
	# 点新按钮能买
	eq(shops.buy_mercenaries(new_id), true, "第 2 批的新 id 能买")
	eq(int(game.wallet.gold), 300 - 35, "新 id 按 35 扣钱")
	eq(int(_row_by_key(shops.mercenary_request(), "footman")["left"]), new_left - 1, "新批步兵余量减一")
	# 两种都买光：不会提前补货
	game.wallet.gold = 5000
	var guard := 0
	while guard < 20:
		guard += 1
		var bought_any := false
		request = shops.mercenary_request()
		for row in request["rows"]["buy"]:
			if int(row["left"]) > 0 and shops.buy_mercenaries(String(row["id"])):
				bought_any = true
		if not bought_any:
			break
	request = shops.mercenary_request()
	eq(int(request["batch"]), 2, "买光以后还是第 2 批")
	for row in request["rows"]["buy"]:
		eq(int(row["left"]), 0, "%s 卖光" % String(row["key"]))
		eq(String(row["action_label"]), "售罄", "%s 按钮写售罄" % String(row["key"]))
		eq(bool(row["disabled"]), true, "%s 按钮灰着" % String(row["key"]))
		eq(String(row["desc"]), "本批售罄", "%s 说明写本批售罄" % String(row["key"]))
	eq(shops._merc_next_at, old_next + 120.0, "卖光不提前改截止时刻")
	# 离到期还差 1 秒：还是售罄，不补货
	GameClock.now = old_next + 120.0 - 1.0
	request = shops.mercenary_request()
	eq(int(request["batch"]), 2, "没到期不提前补货")
	for row in request["rows"]["buy"]:
		eq(int(row["left"]), 0, "没到期仍售罄")
	# 到点才换下一批
	GameClock.now = old_next + 120.0
	request = shops.mercenary_request()
	eq(int(request["batch"]), 3, "到点才换成第 3 批")
	for row in request["rows"]["buy"]:
		ok(int(row["left"]) >= 1, "第 3 批有货")
	DataRegistry.shops["mercenary"]["pool"] = saved_pool
