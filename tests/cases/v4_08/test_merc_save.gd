extends "res://tests/support/test_case.gd"
## V4-08 验收 D1、D2：商店库存的存档与读盘校验。规格：docs/plans/v4/08_雇佣兵刷新.md 第 6 节。
## D1：真写盘再读，覆盖未开门、一行售罄一行部分售出、两行售罄、剩 0.25 秒、恰好到期；
##     钱、兵数、批号、余量和剩余时间正确，继续到下一批与不读档的对照局一致，无重复派兵/扣款/战报。
## D2：V4-07 版本 4 旧档提示版本不符；版本 5 的坏库存（缺库存、重复、负数、超上限、未知 key 等）拒绝读入。

const LevelSaveScript := preload("res://scripts/systems/level_save.gd")
const MAIN := preload("res://scenes/main.tscn")
const TEST_DIR := "user://test_v4_08_save/"
const LEVEL := "standard"
const SEED := 20270102

var game_inst = null
var _save_path := ""
var _old_dir := ""
var _tuning
var _registry
var _roots_before := 0
var _reports: Array = []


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
	SaveData.file_path = "user://test_v4_08_save_save.json"
	SaveData.reset()
	_old_dir = LevelSaveScript.dir
	LevelSaveScript.dir = TEST_DIR
	DirAccess.make_dir_recursive_absolute(TEST_DIR)
	LevelSaveScript.erase(LEVEL)
	_reports = []
	_roots_before = tree.root.get_child_count()
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void:
		_reports.append(payload))


func teardown() -> void:
	super.teardown()
	tree.paused = false
	_close_game()
	tree.paused = false
	_tuning.reset_all()
	_registry.reload_all()
	SaveData.file_path = _save_path
	SaveData.load_data()
	LevelSaveScript.erase(LEVEL)
	LevelSaveScript.dir = _old_dir
	World.reset()
	GameClock.reset()
	eq(tree.root.get_child_count(), _roots_before, "场景树根节点数量回到测试前")


func _close_game() -> void:
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
		World.reset()
		GameClock.reset()
	game_inst = null


func _open_game(level_key: String = LEVEL, saved_state: Dictionary = {}, keep_paused: bool = false):
	_close_game()
	tree.paused = keep_paused
	game_inst = MAIN.instantiate()
	game_inst.level_key = level_key
	game_inst.round_seed_override = SEED
	game_inst.saved_state = saved_state
	tree.root.add_child(game_inst)
	await frames(3)
	return game_inst


func _camp_of(instance_id: String):
	for camp in World.camps:
		if is_instance_valid(camp) and String(camp.camp_instance_id) == instance_id:
			return camp
	return null


func _clear_camp(camp) -> void:
	ok(camp != null, "找到了营地")
	if camp == null:
		return
	var killer = World.spawn_unit("hu_footman", game_inst.ally_player(), camp.global_position + Vector2(60, 0))
	await frames(2)
	for guard in camp.guards.duplicate():
		if is_instance_valid(guard):
			guard.take_damage(99999.0, killer, "spell", true)
	await frames(2)
	ok(bool(camp.is_captured), "营地清掉了（%s）" % String(camp.camp_instance_id))


func _count_reports(kind: String) -> int:
	var count := 0
	for payload in _reports:
		if String(payload.get("kind", "")) == kind:
			count += 1
	return count


func _alive_units_of_side(game, side_name: String) -> int:
	return World.alive_units_of(game.side(side_name)["player"]).size()


func _all_units() -> int:
	var count := 0
	for unit in World.units:
		if is_instance_valid(unit) and not unit.dead:
			count += 1
	return count


## 当前商店库存改成指定两行（测试构造）
func _force_stock(shops, key_a: String, left_a: int, key_b: String, left_b: int, batch: int, remaining: float) -> void:
	shops._merc_batch = batch
	shops._merc_rows = [{"key": key_a, "left": left_a}, {"key": key_b, "left": left_b}]
	shops._merc_next_at = GameClock.now + remaining


func _write_read(level_key: String) -> Dictionary:
	var state: Dictionary = LevelSaveScript.new().capture(game_inst)
	ok(not state.is_empty(), "存档攒齐了")
	ok(LevelSaveScript.write(level_key, state, "manual"), "档写到本地了")
	var back: Dictionary = LevelSaveScript.read(level_key)
	ok(bool(back["ok"]), "写出去的档读回校验通过（%s）" % String(back["reason"]))
	return back


# ---------------------------------------------------------------------------
# D1
# ---------------------------------------------------------------------------

## 未开门：快照只有间隔和上限，没有批次/货物/剩余；写盘重读后仍没开门、没货
func test_d1_unopened_roundtrip() -> void:
	var game = await _open_game(LEVEL)
	var shops = game.shops
	eq(shops.is_open("mercenary"), false, "开局没开门（前置）")
	tree.paused = true
	var back: Dictionary = _write_read(LEVEL)
	var saved_merc: Dictionary = back["state"]["shops"]["mercenary"]
	eq(int(saved_merc.get("refresh_seconds", 0)), 120, "未开门也存了换批间隔")
	eq(int(saved_merc.get("max_count", 0)), 3, "未开门也存了每种最多几名")
	ok(not saved_merc.has("batch"), "未开门没有批次")
	ok(not saved_merc.has("rows"), "未开门没有货物")
	ok(not saved_merc.has("remaining"), "未开门没有剩余时间")
	var loaded = await _open_game(LEVEL, back["state"], true)
	eq(loaded.shops.is_open("mercenary"), false, "读档后仍未开门")
	var request: Dictionary = loaded.shops.mercenary_request()
	eq(int(request.get("batch", 0)), 0, "读档后没有批次")
	eq(request["rows"]["buy"], [] as Array, "读档后没有货")
	tree.paused = false
	loaded.wallet.gold = 500
	eq(loaded.shops.buy_mercenaries("merc_1_kobold"), false, "读档后未开门仍买不了")
	eq(int(loaded.wallet.gold), 500, "读档后未开门钱不变")


## 一行售罄、一行部分售出：钱、兵数、批号、余量、剩余时间都恢复；继续到下一批与不读档对照一致
func test_d1_sold_out_and_partial_roundtrip() -> void:
	var game = await _open_game(LEVEL)
	var shops = game.shops
	GameClock.now = 100.0
	await _clear_camp(_camp_of("std_merc"))
	game.wallet.gold = 500
	_force_stock(shops, "footman", 0, "kobold", 2, 1, 75.0)
	var saved_now: float = GameClock.now
	var gold_before: int = game.wallet.gold
	var ally_units_before: int = _alive_units_of_side(game, "ally")
	var all_units_before: int = _all_units()
	var level_before: int = shops.neutral_level()
	# 在飞一个已发出的兵：记下兵数，读档后不该再发一遍
	World.spawn_unit("ally_reinf_footman", game.ally_player(), Vector2(700, 700))
	await frames(1)
	ally_units_before = _alive_units_of_side(game, "ally")
	all_units_before = _all_units()
	# 不读档的对照局：在同一个未读档的局里把时钟拨过下一批
	var control_next: float = shops._merc_next_at
	control_next = saved_now + 75.0
	var control_rows: Array = shops._roll_merc_batch(2, level_before)
	# 真正拨到过期点，对照局的批次和货是实际跑出来的
	GameClock.now = control_next
	var control_request: Dictionary = shops.mercenary_request()
	eq(int(control_request["batch"]), 2, "对照局（不读档）到点换成第 2 批")
	eq(shops._merc_rows, control_rows, "对照局第 2 批按种子和等级抽出")
	# 把库存改回存档那一刻，再写盘（时钟也拨回）
	GameClock.now = saved_now
	_force_stock(shops, "footman", 0, "kobold", 2, 1, 75.0)
	tree.paused = true
	var back: Dictionary = _write_read(LEVEL)
	var saved_merc: Dictionary = back["state"]["shops"]["mercenary"]
	eq(int(saved_merc.get("batch", 0)), 1, "快照里是第 1 批")
	eq(int(saved_merc.get("rows", [])[0]["left"]), 0, "快照里一行余量 0（售罄）")
	eq(int(saved_merc.get("rows", [])[1]["left"]), 2, "快照里一行余量 2（部分售出）")
	near(float(saved_merc.get("remaining", -1.0)), 75.0, 0.001, "快照里剩余 75 秒")
	# 读档（暂停着开，时钟不被帧推着走）
	var loaded = await _open_game(LEVEL, back["state"], true)
	var lshops = loaded.shops
	eq(lshops.is_open("mercenary"), true, "读档后雇佣兵营地开着")
	eq(lshops._merc_batch, 1, "读档后批号是 1")
	eq(lshops._merc_rows, [{"key": "footman", "left": 0}, {"key": "kobold", "left": 2}], "读档后两行货物和余量一致")
	near(lshops._merc_next_at - GameClock.now, 75.0, 0.01, "读档后剩余时间 75 秒")
	eq(int(loaded.wallet.gold), gold_before, "读档后金币一致")
	eq(_alive_units_of_side(loaded, "ally"), ally_units_before, "读档后友军兵数一致（没重复派兵）")
	eq(_all_units(), all_units_before, "读档后全图单位数一致")
	eq(_count_reports("mercenaries_bought"), 0, "读档不发雇佣兵战报")
	eq(int(loaded.wallet.spent_on_ally), 0, "读档不扣钱")
	var request: Dictionary = lshops.mercenary_request()
	var by_key := {}
	for row in request["rows"]["buy"]:
		by_key[String(row["key"])] = row
	eq(String(by_key["footman"]["desc"]), "本批售罄", "售罄那行读档后仍写本批售罄")
	eq(bool(by_key["footman"]["disabled"]), true, "售罄那行读档后仍灰着")
	eq(int(by_key["kobold"]["left"]), 2, "部分售出那行读档后还剩 2 名")
	# 继续：不到时换批
	tree.paused = false
	GameClock.now = saved_now + 74.9
	request = lshops.mercenary_request()
	eq(int(request["batch"]), 1, "差 0.1 秒还是第 1 批")
	var deadline: float = lshops._merc_next_at
	near(deadline - saved_now, 75.0, 0.001, "读档算出的到期点就是存档时刻加 75 秒")
	GameClock.now = deadline
	request = lshops.mercenary_request()
	eq(int(request["batch"]), 2, "读到到期点换成第 2 批")
	eq(lshops._merc_rows, control_rows, "读档后的下一批与不读档对照局一致")
	eq(_all_units(), all_units_before, "换批不再派兵")
	eq(_count_reports("mercenaries_bought"), 0, "换批不发战报")
	eq(int(loaded.wallet.gold), gold_before, "换批不扣钱")


## 两行售罄 + 剩 0.25 秒：读档后两行都没货，不到时不补货，到点才换
func test_d1_both_sold_out_and_quarter_second() -> void:
	var game = await _open_game(LEVEL)
	var shops = game.shops
	GameClock.now = 200.0
	await _clear_camp(_camp_of("std_merc"))
	game.wallet.gold = 321
	_force_stock(shops, "footman", 0, "kobold", 0, 1, 0.25)
	var saved_now: float = GameClock.now
	var level_before: int = shops.neutral_level()
	var expected_next: Array = shops._roll_merc_batch(2, level_before)
	tree.paused = true
	var back: Dictionary = _write_read(LEVEL)
	var saved_merc: Dictionary = back["state"]["shops"]["mercenary"]
	eq(int(saved_merc["rows"][0]["left"]), 0, "快照第一行 0")
	eq(int(saved_merc["rows"][1]["left"]), 0, "快照第二行 0")
	near(float(saved_merc.get("remaining", -1.0)), 0.25, 0.001, "快照剩 0.25 秒")
	var loaded = await _open_game(LEVEL, back["state"], true)
	var lshops = loaded.shops
	eq(lshops._merc_batch, 1, "读档后批号 1")
	eq(lshops._merc_rows, [{"key": "footman", "left": 0}, {"key": "kobold", "left": 0}], "读档后两行都是 0")
	near(lshops._merc_next_at - GameClock.now, 0.25, 0.01, "读档后剩 0.25 秒")
	eq(int(loaded.wallet.gold), 321, "读档后金币一致")
	var request: Dictionary = lshops.mercenary_request()
	for row in request["rows"]["buy"]:
		eq(bool(row["disabled"]), true, "%s 售罄灰着" % String(row["key"]))
		eq(String(row["action_label"]), "售罄", "%s 按钮写售罄" % String(row["key"]))
	tree.paused = false
	GameClock.now = saved_now + 0.24
	request = lshops.mercenary_request()
	eq(int(request["batch"]), 1, "差 0.01 秒还是第 1 批（两行仍售罄）")
	eq(lshops._merc_batch, 1, "不到时不补货")
	eq(_count_reports("mercenaries_bought"), 0, "读档和等待不发战报")
	# 用真实过期时刻（读档时时钟停在 saved_now）拨到 0.25 秒的边界
	var deadline: float = lshops._merc_next_at
	near(deadline - saved_now, 0.25, 0.001, "读档算出的到期点就是存档时刻加 0.25 秒")
	GameClock.now = deadline
	request = lshops.mercenary_request()
	eq(int(request["batch"]), 2, "到 0.25 秒换成第 2 批")
	eq(lshops._merc_rows, expected_next, "新批按种子和等级抽")
	for row in request["rows"]["buy"]:
		ok(int(row["left"]) >= 1, "新批有货")


## 恰好到期（存下来的 remaining 是 0）：读档后只推进一次，不跳过两批
func test_d1_exact_expiry_advances_once() -> void:
	var game = await _open_game(LEVEL)
	var shops = game.shops
	GameClock.now = 50.0
	await _clear_camp(_camp_of("std_merc"))
	game.wallet.gold = 456
	_force_stock(shops, "footman", 1, "kobold", 1, 4, 10.0)
	var saved_now: float = GameClock.now
	tree.paused = true
	var state: Dictionary = LevelSaveScript.new().capture(game)
	# 手动把 remaining 改成 0，构造“存档那一刻恰好到期”
	state["shops"]["mercenary"]["remaining"] = 0.0
	ok(LevelSaveScript.write(LEVEL, state, "manual"), "恰好到期的档写到本地了")
	var back: Dictionary = LevelSaveScript.read(LEVEL)
	ok(bool(back["ok"]), "remaining 0 是合法存档（%s）" % String(back["reason"]))
	var loaded = await _open_game(LEVEL, back["state"], true)
	var lshops = loaded.shops
	eq(lshops._merc_batch, 4, "读档后还是存档里的第 4 批（暂停中还没推进）")
	eq(lshops._merc_rows, [{"key": "footman", "left": 1}, {"key": "kobold", "left": 1}], "读档后余量正确")
	near(lshops._merc_next_at - GameClock.now, 0.0, 0.01, "截止时刻就是读档时刻")
	GameClock.now = saved_now
	tree.paused = false
	await frames(2)
	eq(lshops._merc_batch, 5, "恰好到期只推进一批（到第 5 批）")
	eq(lshops._merc_rows, lshops._roll_merc_batch(5, lshops.neutral_level()), "第 5 批是正常抽出来的")
	near(lshops._merc_next_at, saved_now + 120.0, 0.1, "下次换批在 120 秒后")
	var request: Dictionary = lshops.mercenary_request()
	eq(int(request["batch"]), 5, "请求里是第 5 批")
	eq(_count_reports("mercenaries_bought"), 0, "恰好到期推进不发战报")


# ---------------------------------------------------------------------------
# D2：旧档与坏库存
# ---------------------------------------------------------------------------

func _base_state() -> Dictionary:
	return {
		"time": 300.0,
		"camps": [{"id": "std_merc", "captured": true, "by": "ally", "guards": []}],
		"shops": {
			"opened": ["mercenary"],
			"buys": 0,
			"sells": 0,
			"mercenary": {
				"refresh_seconds": 120,
				"max_count": 3,
				"batch": 1,
				"rows": [{"key": "footman", "left": 1}, {"key": "kobold", "left": 2}],
				"remaining": 60.0,
			},
		},
	}


func _expect_rejected(state: Dictionary, fragment: String, label: String) -> void:
	ok(LevelSaveScript.write(LEVEL, state, "manual"), "%s：写到盘上" % label)
	var data: Dictionary = LevelSaveScript.read(LEVEL)
	eq(bool(data["ok"]), false, "%s：拒绝读入" % label)
	ok(String(data["reason"]).contains(fragment), "%s：原因含“%s”（实际：%s）" % [label, fragment, String(data["reason"])])
	var summary: Dictionary = LevelSaveScript.summary(LEVEL)
	eq(bool(summary["exists"]), false, "%s：summary 也不能继续" % label)


## V4-07 的版本 4 档提示版本不符
func test_d2_version_4_save_rejected() -> void:
	eq(int(DataRegistry.const_value("save.version", 1)), 5, "游戏存档版本是 5")
	var path := TEST_DIR.path_join("war3_like_level_%s.json" % LEVEL)
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify({"version": 4, "level_key": LEVEL, "state": {"time": 300.0}}))
	file.close()
	var data: Dictionary = LevelSaveScript.read(LEVEL)
	eq(bool(data["ok"]), false, "版本 4 的 V4-07 测试档读不了")
	eq(String(data["reason"]), "存档版本不符（档 4，游戏 5）", "原因写明档 4、游戏 5")
	var summary: Dictionary = LevelSaveScript.summary(LEVEL)
	eq(bool(summary["exists"]), false, "版本 4 的档 summary 说不能继续")
	eq(String(summary["reason"]), "存档版本不符（档 4，游戏 5）", "summary 也写明原因")


## 版本 5 的好档能读；各种坏库存都被明确拒绝，不能神奇刷新
func test_d2_bad_version5_inventory_rejected() -> void:
	# 好档：基准能通过
	var good := _base_state()
	ok(LevelSaveScript.write(LEVEL, good, "manual"), "好的版本 5 档写到本地")
	var good_read: Dictionary = LevelSaveScript.read(LEVEL)
	ok(bool(good_read["ok"]), "好的版本 5 档校验通过（%s）" % String(good_read["reason"]))
	var bad: Dictionary
	# 已开门但缺库存 / 缺商店段 / 缺批次
	bad = _base_state()
	(bad["shops"] as Dictionary).erase("mercenary")
	_expect_rejected(bad, "缺少库存", "已开门但缺 mercenary 段")
	bad = _base_state()
	bad.erase("shops")
	_expect_rejected(bad, "商店那一段", "已开门但删掉 shops 段")
	bad = _base_state()
	(bad["shops"]["mercenary"] as Dictionary).erase("batch")
	_expect_rejected(bad, "缺少当前批次", "已开门缺批次")
	bad = _base_state()
	bad["shops"]["mercenary"]["batch"] = 0
	_expect_rejected(bad, "批次不对", "批次 0")
	# 重复商品
	bad = _base_state()
	bad["shops"]["mercenary"]["rows"] = [{"key": "footman", "left": 1}, {"key": "footman", "left": 1}]
	_expect_rejected(bad, "商品重复", "重复商品")
	# 负数、超上限、非整数
	bad = _base_state()
	bad["shops"]["mercenary"]["rows"] = [{"key": "footman", "left": -1}, {"key": "kobold", "left": 1}]
	_expect_rejected(bad, "余量越界", "负数余量")
	bad = _base_state()
	bad["shops"]["mercenary"]["rows"] = [{"key": "footman", "left": 4}, {"key": "kobold", "left": 1}]
	_expect_rejected(bad, "余量越界", "余量超过上限 3")
	bad = _base_state()
	bad["shops"]["mercenary"]["rows"] = [{"key": "footman", "left": 1.5}, {"key": "kobold", "left": 1}]
	_expect_rejected(bad, "余量越界", "余量不是整数")
	# 未知 key（商品不存在）
	bad = _base_state()
	bad["shops"]["mercenary"]["rows"] = [{"key": "nope", "left": 1}, {"key": "kobold", "left": 1}]
	_expect_rejected(bad, "nope", "未知商品 key")
	# 行数不对 / 行不是数组
	bad = _base_state()
	bad["shops"]["mercenary"]["rows"] = [{"key": "footman", "left": 1}]
	_expect_rejected(bad, "应有 2 种商品", "只有一行商品")
	bad = _base_state()
	bad["shops"]["mercenary"]["rows"] = [{"key": "footman", "left": 1}, {"key": "kobold", "left": 1}, {"key": "rifleman", "left": 1}]
	_expect_rejected(bad, "应有 2 种商品", "三行商品")
	bad = _base_state()
	bad["shops"]["mercenary"]["rows"] = "not an array"
	_expect_rejected(bad, "缺少当前批的商品", "rows 不是数组")
	# 剩余时间：缺失、负数、超间隔、非数字
	bad = _base_state()
	bad["shops"]["mercenary"].erase("remaining")
	_expect_rejected(bad, "剩余时间不对", "缺剩余时间")
	bad = _base_state()
	bad["shops"]["mercenary"]["remaining"] = -0.1
	_expect_rejected(bad, "剩余时间越界", "剩余时间是负的")
	bad = _base_state()
	bad["shops"]["mercenary"]["remaining"] = 120.5
	_expect_rejected(bad, "剩余时间越界", "剩余时间超过间隔")
	bad = _base_state()
	bad["shops"]["mercenary"]["remaining"] = "abc"
	_expect_rejected(bad, "剩余时间不对", "剩余时间不是数字")
	# 间隔和上限
	bad = _base_state()
	(bad["shops"]["mercenary"] as Dictionary).erase("refresh_seconds")
	_expect_rejected(bad, "换批间隔不对", "缺换批间隔")
	bad = _base_state()
	bad["shops"]["mercenary"]["max_count"] = 0
	_expect_rejected(bad, "每种最多几名不对", "上限 0")
	# 没开门却有库存（想用删营地归属刷货）
	bad = _base_state()
	bad["camps"] = [{"id": "std_merc", "captured": false, "by": "none", "guards": []}]
	_expect_rejected(bad, "还没开门", "没开门却有库存")
	# 没有雇佣兵营地的地图（教学关）允许没有 shops 段
	var tutorial_state := {"time": 300.0, "camps": []}
	ok(LevelSaveScript.write("tutorial", tutorial_state, "manual"), "教学关没有 shops 段的版本 5 档写到本地")
	var tut_read: Dictionary = LevelSaveScript.read("tutorial")
	ok(bool(tut_read["ok"]), "教学关没有 shops 段允许读（%s）" % String(tut_read["reason"]))
	LevelSaveScript.erase("tutorial")
