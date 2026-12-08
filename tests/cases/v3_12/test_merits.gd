extends "res://tests/support/test_case.gd"
## V3-12 功勋与结算：首通额外奖励、重复通关不打折、输了不扣（清营照给 + 安慰）；
## 个人记录存最多击杀和跑动量；输了的时候结算画面有“差一点什么”，赢了没有；
## 功勋规则在调数值目录里，改了立刻生效。

const MAIN := preload("res://scenes/main.tscn")
## 起正式关卡的测试把存档指到别的文件，别写玩家的真存档
const SAVE_PATH := "user://test_merits_save.json"
## 结算画面在主基地倒下两秒后出现
const RESULT_FRAMES := 200

var tutorial: Dictionary
var standard: Dictionary
var real_path: String
var shell = null


func setup() -> void:
	tree.paused = false
	# 无头模式下窗口默认不是 1280 x 720，界面按错的尺寸排版
	tree.root.size = Vector2i(1280, 720)
	World.reset()
	PathGrid.setup(Rect2(0, 0, 1600, 1600))
	World.rng.seed = 20261128
	real_path = SaveData.file_path
	SaveData.file_path = SAVE_PATH
	SaveData.reset()
	tutorial = DataRegistry.get_level("tutorial")
	standard = DataRegistry.get_level("standard")


func teardown() -> void:
	super.teardown()
	tree.paused = false
	Tuning.reset_all()
	DataRegistry.reload_all()
	if shell != null:
		shell._clear_game()
		# queue_free 要等下一帧才释放，下一个用例的 setup 已经开始了；当场释放
		shell.free()
		shell = null
	World.reset()
	SaveData.reset()
	SaveData.file_path = real_path
	SaveData.load_data()


# ---------------------------------------------------------------------------
# 功勋规则（save_data.gd）
# ---------------------------------------------------------------------------

func test_first_clear_pays_the_bonus() -> void:
	eq(SaveData.record_result(tutorial, true, 500.0, 3), 180, "教学首通：100 + 三个营地 30 + 首通的 50")
	eq(SaveData.merits, 180, "功勋记在账上")
	ok(not SaveData.best_result("tutorial").is_empty(), "存档里这一关有通关记录")
	ok(SaveData.is_level_unlocked("standard"), "下一关解锁了")


func test_replay_pays_the_full_base_without_the_bonus() -> void:
	eq(SaveData.record_result(tutorial, true, 500.0, 3), 180, "首通 180")
	eq(SaveData.record_result(tutorial, true, 400.0, 3), 130, "再通一次：100 + 30，不打折、没有首通的 50")
	eq(SaveData.merits, 310, "两次都记在账上")


func test_defeat_pays_full_camps_plus_consolation() -> void:
	eq(SaveData.record_result(standard, false, 300.0, 2), 40, "输了：两个营地照给 20，再补 20 安慰")
	eq(SaveData.merits, 40, "只有这一点")
	ok(not SaveData.is_level_cleared("standard"), "输了不算通关")
	ok(not SaveData.is_level_unlocked("boss"), "输了不解锁下一关")


func test_records_keep_the_best_kills_and_fewest_cells() -> void:
	SaveData.record_result(tutorial, true, 500.0, 3, 12, 300.0)
	SaveData.record_result(tutorial, true, 400.0, 2, 20, 250.0)
	var record: Dictionary = SaveData.best_result("tutorial")
	eq(int(record["kills"]), 20, "最多击杀取多的")
	near(float(record["cells"]), 250.0, 0.001, "跑动量取历史最少的")
	near(float(record["time"]), 400.0, 0.001, "用时取短的")
	eq(int(record["camps"]), 3, "清营数取多的")
	SaveData.load_data()
	var reloaded: Dictionary = SaveData.best_result("tutorial")
	eq(int(reloaded["kills"]), 20, "最多击杀写进了存档文件")
	near(float(reloaded["cells"]), 250.0, 0.001, "跑动量写进了存档文件")


func test_defeat_consolation_follows_the_tuned_value() -> void:
	eq(Tuning.set_value("meta.rules.defeat_consolation", 35.0, false).get("ok", false), true, "功勋规则在可调目录里")
	eq(SaveData.record_result(standard, false, 300.0, 0), 35, "改了目录以后输一局补 35")


func test_old_save_records_without_kills_and_cells_load() -> void:
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	f.store_string('{"version": 2, "merits": 10, "best": {"tutorial": {"time": 300, "camps": 1}}, "unlocked": ["tutorial"]}')
	f.close()
	SaveData.load_data()
	var record: Dictionary = SaveData.best_result("tutorial")
	near(float(record.get("time", 0.0)), 300.0, 0.001, "旧记录的用时读回来了")
	eq(int(record.get("camps", 0)), 1, "旧记录的清营数读回来了")
	ok(not record.has("kills"), "旧记录没有击杀字段")
	eq(int(record.get("kills", 0)), 0, "击杀按 0 用")


# ---------------------------------------------------------------------------
# 英雄跑动量（unit.gd）
# ---------------------------------------------------------------------------

func test_hero_distance_moved_is_recorded() -> void:
	var game: Node = await _open_game()
	var hero = game.hero
	hero.teleport_to(Vector2(912, 1168))
	await frames(1)
	await seconds(1.0)
	eq(hero.distance_moved, 0.0, "站着不动的英雄跑动量是 0")
	var speed: float = hero.modifiers.get_value("move_speed")
	hero.issue_move(Vector2(912, 468))
	await seconds(3.0)
	near(hero.distance_moved, speed * 3.0, speed * 3.0 * 0.1, "走直线 3 秒 ≈ 速度 × 时间（误差 10%）")
	game.free()
	World.reset()


# ---------------------------------------------------------------------------
# 结算画面的“差一点什么”（result_screen.gd）
# ---------------------------------------------------------------------------

func test_defeat_screen_shows_the_advice() -> void:
	await _open_shell()
	shell.start_level("tutorial")
	await frames(3)
	var hero = shell.game.hero
	hero.level = 3
	hero.xp = 900.0
	shell.game.side("ally")["hall"].take_damage(100000.0, null, "normal", true)
	var shown := await wait_until(func() -> bool: return shell.result_screen.visible, RESULT_FRAMES)
	ok(shown, "输了以后结算画面出现")
	var advice := _advice_text()
	ok(advice.contains("差一点什么"), "有“差一点什么”标题：%s" % advice)
	ok(advice.contains("离 6 级还差"), "有离下一个关键等级还差的经验：%s" % advice)
	ok(advice.contains("主基地不是被波次打掉的"), "没守住的是空时写中性说明：%s" % advice)
	ok(advice.contains("给自己"), "有这一局钱的去向：%s" % advice)
	ok(advice.contains("想换个打法再试一次吗"), "结尾是中性的邀请：%s" % advice)
	# 拨到 10:05，让 10:00 的大波在路上再输一次：没守住的那一行要写它
	shell.start_level("tutorial")
	await frames(3)
	var game: Node = shell.game
	var waves: Node = game.enemy_wave_controller()
	GameClock.now = 180.0
	await frames(3)
	_kill_wave(waves._waves, 0)
	await frames(2)
	GameClock.now = 330.0
	await frames(3)
	_kill_wave(waves._waves, 1)
	await frames(2)
	GameClock.now = 605.0
	await frames(3)
	eq(String(waves.snapshot()["waves"]["w_1000"]["state"]), "active", "10:00 的大波已经在路上")
	game.side("ally")["hall"].take_damage(100000.0, null, "normal", true)
	shown = await wait_until(func() -> bool: return shell.result_screen.visible, RESULT_FRAMES)
	ok(shown, "第二次的结算画面出现")
	advice = _advice_text()
	ok(advice.contains("10:00 的大波"), "没守住的那一行写大波：%s" % advice)


func test_victory_screen_has_no_advice() -> void:
	await _open_shell()
	shell.start_level("tutorial")
	await frames(3)
	EventBus.level_ended.emit("victory")
	await frames(RESULT_FRAMES)
	eq(shell.result_screen.title_text(), "胜 利", "胜利")
	ok(not shell.result_screen._advice.visible, "胜利时建议块藏着")
	eq(shell.result_screen._advice.get_child_count(), 0, "也没有残留的建议行")


# ---------------------------------------------------------------------------
# 公共辅助
# ---------------------------------------------------------------------------

## 开一局正式教学关（种子定死）。level_key / round_seed_override 必须在 add_child 之前设
func _open_game() -> Node:
	var game: Node = MAIN.instantiate()
	game.level_key = "tutorial"
	game.round_seed_override = 20261128
	tree.root.add_child(game)
	await frames(3)
	return game


func _open_shell() -> void:
	shell = (load("res://scenes/shell.tscn") as PackedScene).instantiate()
	tree.root.add_child(shell)
	await frames(3)


## 结算画面建议块的全部文字，拼成一段方便断言
func _advice_text() -> String:
	var parts := PackedStringArray()
	for child in shell.result_screen._advice.get_children():
		parts.append(child.text)
	return "\n".join(parts)


## 把某一波还在场上的成员全打死（die(null)：没有击杀经验和赏金）
func _kill_wave(waves: Array, index: int) -> void:
	for member: Dictionary in waves[index]["members"]:
		member["unit"].die(null)
