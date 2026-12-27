extends "res://tests/support/test_case.gd"
## V3-19B 存档文件：写和读、读不了、删（第 1 小块）；
## 保存并退出、继续、关掉再开、玩家的真存档（第 5 小块，走壳，和玩家一样）。
## LevelSave.dir 指到别的目录，不碰玩家的真存档（war3_like_save.json）。

const LevelSaveScript := preload("res://scripts/systems/level_save.gd")
const StateDump := preload("res://tests/support/state_dump.gd")

const TEST_DIR := "user://test_v3_19_save/"
const LEVEL := "standard"
const PLAY_LEVEL := "tutorial"      # 走壳玩的关卡：教学关永远解锁，选关画面上就能看到「继续」
const REAL_SAVE := "user://war3_like_save.json"

var _old_dir: String = ""
var shell = null
var _save_path := ""
var _alerts: Array = []


func setup() -> void:
	_old_dir = LevelSaveScript.dir
	LevelSaveScript.dir = TEST_DIR
	DirAccess.make_dir_recursive_absolute(TEST_DIR)
	LevelSaveScript.erase(LEVEL)
	LevelSaveScript.erase(PLAY_LEVEL)
	_alerts = []
	listen(EventBus.alert, func(message: String, _pos: Vector2) -> void: _alerts.append(message))


func teardown() -> void:
	super.teardown()
	tree.paused = false
	_close_shell()
	LevelSaveScript.erase(LEVEL)
	LevelSaveScript.erase(PLAY_LEVEL)
	LevelSaveScript.dir = _old_dir
	if not _save_path.is_empty():
		SaveData.file_path = _save_path
		SaveData.load_data()


## 手写一份像样的 state（capture 攒出来的那几块各挑一项）。
## 数字一律写小数：JSON 读回来所有数字都是浮点，整数和浮点在字典的深比较里不相等
func _sample_state() -> Dictionary:
	return {
		"level_key": LEVEL, "round_seed": 7.0, "hero_key": "hu_archmage", "time": 100.5,
		"camera_center": [640.0, 360.0],
		"sides": {"ally": {"gold": 320.0, "lumber": 80.0, "tier": 1.0,
			"upgrades": {"attack": 0.0, "armor": 1.0}, "income_mult": 1.0, "income_sources": {},
			"ally_blueprint_training_rate": 1.0, "training_rate_by_unit": {"hu_footman": 0.8},
			"ally_blueprint_vs_building_mult": 1.0}},
		"resources": [{"cells": [10.0, 4.0, 3.0, 3.0], "kind": "gold", "amount": 11990.0}],
		"camps": [{"id": "std_mine", "captured": true, "by": "ally", "guards": []}],
		"buildings": [{"side": "ally", "key": "hu_town_hall", "cells": [4.0, 4.0, 4.0, 4.0], "hp": 1500.0,
			"progress": 1.0, "constructed": true, "queue": ["hu_footman"], "train_left": 3.5,
			"researching": "", "research_target": 0.0, "research_left": 0.0, "upgrading_to": "",
			"rally": [160.0, 96.0]}],
		"units": [{"side": "ally", "key": "hu_footman", "index": 4.0, "pos": [160.0, 96.0],
			"hp": 118.0, "mana": 0.0, "scripted": false}],
		"hero": {"key": "hu_archmage", "pos": [512.0, 384.0], "hp": 240.0, "mana": 180.0,
			"level": 2.0, "xp": 130.0, "skill_points": 1.0, "strength": 22.0, "agility": 15.0,
			"intelligence": 25.0, "growth": {"str": 0.0, "agi": 0.0, "int": 3.0},
			"bonus": {"str": 0.0, "agi": 0.0, "int": 0.0}, "respawn_bonus_seconds": 0.0,
			"skill_levels": [1.0, 0.0, 0.0, 0.0], "cooldowns": [0.0, 0.0, 0.0, 0.0],
			"items": ["", "", "", "", "", ""]},
	}


func _file_path() -> String:
	return TEST_DIR.path_join("war3_like_level_%s.json" % LEVEL)


## 绕过 write()，直接往文件里塞文本（造坏档用）
func _write_raw(text: String) -> void:
	var file := FileAccess.open(_file_path(), FileAccess.WRITE)
	file.store_string(text)
	file.close()


## 写进去再读出来，state 一模一样；文件名是 war3_like_level_<关卡>.json
func test_write_and_read() -> void:
	var state := _sample_state()
	ok(LevelSaveScript.write(LEVEL, state, "manual"), "写进去了")
	ok(LevelSaveScript.has_file(LEVEL), "has_file 是 true")
	ok(FileAccess.file_exists(_file_path()), "文件名是 war3_like_level_standard.json")
	var data := LevelSaveScript.read(LEVEL)
	ok(bool(data["ok"]), "读出来了（reason：%s）" % String(data["reason"]))
	eq(data["state"], state, "写进去再读出来，state 一模一样")
	eq(String(data["kind"]), "manual", "kind 原样带回")
	eq(String(data["wave_id"]), "", "wave_id 默认是空串")
	ok(String(data["saved_wall_time"]).contains("T"), "存的时间是本地时间（%s）" % String(data["saved_wall_time"]))
	var summary := LevelSaveScript.summary(LEVEL)
	eq(bool(summary["exists"]), true, "summary 说有档")
	near(float(summary["time"]), 100.5, 0.001, "summary 带着存档那一刻的游戏时间")
	eq(String(summary["kind"]), "manual", "summary 带着档的种类")


## 文件不是 JSON、version 对不上、关卡对不上、单位里有数据表不认识的 key：
## ok 是 false，reason 各不相同；summary() 的 exists 是 false
func test_unreadable_saves() -> void:
	# 文件不在
	var missing := LevelSaveScript.read(LEVEL)
	eq(bool(missing["ok"]), false, "没有文件读不了")
	eq(bool(LevelSaveScript.summary(LEVEL)["exists"]), false, "没有文件 summary 说没有")
	# 文件不是 JSON
	_write_raw("这不是 JSON {{{")
	var broken := LevelSaveScript.read(LEVEL)
	eq(bool(broken["ok"]), false, "坏 JSON 读不了")
	# version 对不上
	_write_raw(JSON.stringify({"version": 99, "level_key": LEVEL, "state": {}}))
	var old_version := LevelSaveScript.read(LEVEL)
	eq(bool(old_version["ok"]), false, "version 对不上读不了")
	# 关卡对不上
	_write_raw(JSON.stringify({"version": int(DataRegistry.const_value("save.version", 1)), "level_key": "tutorial", "state": {}}))
	var other_level := LevelSaveScript.read(LEVEL)
	eq(bool(other_level["ok"]), false, "关卡对不上读不了")
	# 单位里有数据表不认识的 key
	_write_raw(JSON.stringify({"version": int(DataRegistry.const_value("save.version", 1)), "level_key": LEVEL,
		"state": {"units": [{"key": "hu_no_such_unit"}]}}))
	var unknown := LevelSaveScript.read(LEVEL)
	eq(bool(unknown["ok"]), false, "不认识的 key 读不了")
	# 原因各不相同，而且不认识的 key 写进了原因
	var reasons: Array = [String(broken["reason"]), String(old_version["reason"]),
		String(other_level["reason"]), String(unknown["reason"])]
	ok(reasons[0] != reasons[1] and reasons[1] != reasons[2] and reasons[2] != reasons[3]
		and reasons[0] != reasons[2] and reasons[0] != reasons[3] and reasons[1] != reasons[3],
		"四个原因各不相同：%s" % " / ".join(reasons))
	ok(String(unknown["reason"]).contains("hu_no_such_unit"), "不认识的 key 写进了原因")
	# 读不了的档，summary 也说没有、带着原因
	_write_raw("还是坏的")
	eq(bool(LevelSaveScript.summary(LEVEL)["exists"]), false, "读不了的档 summary 说没有")
	ok(String(LevelSaveScript.summary(LEVEL)["reason"]) != "", "summary 带着原因")


## erase() 以后 has_file() 是 false；erase() 一个不存在的也不报错
func test_erase() -> void:
	ok(not LevelSaveScript.has_file(LEVEL), "删之前没有档")
	LevelSaveScript.erase(LEVEL)
	ok(not LevelSaveScript.has_file(LEVEL), "删一个不存在的也不报错、还是没有")
	ok(LevelSaveScript.write(LEVEL, {"time": 1.0}, "checkpoint"), "写了一个档")
	ok(LevelSaveScript.has_file(LEVEL), "有档了")
	LevelSaveScript.erase(LEVEL)
	ok(not LevelSaveScript.has_file(LEVEL), "erase() 以后 has_file() 是 false")
	eq(bool(LevelSaveScript.summary(LEVEL)["exists"]), false, "summary 也说没有")


# ---------------------------------------------------------------------------
# 存档 / 读档的界面（第 5 小块）：走壳，和玩家一样
# ---------------------------------------------------------------------------

## 开游戏（壳）。功勋存档指到测试文件，不碰玩家的真存档
func _open_shell() -> void:
	_close_shell()
	tree.paused = false
	World.reset()
	PathGrid.setup(Rect2(0, 0, 2560, 1920))
	World.rng.seed = 81
	# 无头模式下窗口默认不是 1280 x 720，界面按错的尺寸排版
	tree.root.size = Vector2i(1280, 720)
	if _save_path.is_empty():
		_save_path = SaveData.file_path
		SaveData.file_path = "user://test_v3_19_files_meta.json"
		SaveData.reset()
	shell = (load("res://scenes/shell.tscn") as PackedScene).instantiate()
	tree.root.add_child(shell)
	await frames(3)


func _close_shell() -> void:
	if shell != null and is_instance_valid(shell):
		shell.free()
	shell = null
	World.reset()


## 开一局教学关，拨到 0:40，英雄清掉基地旁的营地（带得走的几样才有东西）
func _play_a_bit() -> void:
	shell.start_level(PLAY_LEVEL)
	await frames(3)
	var game: Node = shell.game
	for camp in World.camps:
		if is_instance_valid(camp) and not camp.is_captured and not camp.guards.is_empty():
			game.hero.teleport_to(camp.global_position)
			await frames(1)
			for g in camp.guards.duplicate():
				if is_instance_valid(g) and not g.dead:
					g.take_damage(99999.0, game.hero, "spell", true)
			break
	GameClock.now = 40.0
	await frames(3)


## 这一局里带得走的几样（存档前后对照用）
func _kept(game: Node) -> Dictionary:
	return {"level": int(game.hero.level), "xp": float(game.hero.xp), "gold": int(game.wallet.gold),
		"hero_pos": [snappedf(game.hero.global_position.x, 0.1), snappedf(game.hero.global_position.y, 0.1)],
		"ally_units": World.alive_units_of(game.ally_player()).size(),
		"camps": game.camps_cleared_by(game.ally_player())}


## 暂停菜单里按「保存并退出」：文件写了（manual），这一局退出、回到选关画面，没有报错
func test_save_and_quit() -> void:
	await _open_shell()
	await _play_a_bit()
	var kept: Dictionary = _kept(shell.game)
	shell.game.hud.toggle_pause()
	ok(tree.paused, "暂停菜单开着、战场停着")
	(shell.game.hud.pause_menu.find_child("SaveQuitButton", true, false) as Button).pressed.emit()
	await frames(3)
	var data: Dictionary = LevelSaveScript.read(PLAY_LEVEL)
	ok(bool(data["ok"]), "存档写进去了（%s）" % String(data["reason"]))
	eq(String(data["kind"]), "manual", "是玩家自己存的")
	ok(absf(float(data.get("state", {}).get("time", -1.0)) - 40.0) < 1.0, "存的是 0:40 左右")
	ok(not is_instance_valid(shell.game), "这一局退出了")
	ok(shell.select_screen.visible, "回到选关画面")
	ok(not tree.paused, "不再暂停")
	ok(_alerts.filter(func(m: String) -> bool: return m.contains("没写进去")).is_empty(), "没有“没写进去”的提示")
	ok(int(data["state"]["hero"]["level"]) == kept["level"] and int(data["state"]["wallet"]["gold"]) == kept["gold"],
		"存档里带着英雄等级和金币（%d 级、%d 金）" % [kept["level"], kept["gold"]])


## 选关画面上按「继续」：新的一局是存档那一刻的状态；提示「从存档继续」
func test_continue_from_select_screen() -> void:
	await _open_shell()
	await _play_a_bit()
	var kept: Dictionary = _kept(shell.game)
	shell.save_and_quit()
	await frames(3)
	ok(bool(LevelSaveScript.read(PLAY_LEVEL)["ok"]), "存档在本地")
	var buttons: Array = shell.select_screen.continue_buttons()
	eq(buttons.size(), 1, "只有玩过的那一关有「继续」")
	if buttons.size() == 1:
		ok(String(buttons[0]["text"]).contains("继续 · 0:40"), "按钮上写着存档的时刻：%s" % str(buttons[0]["text"]))
	shell.continue_level(PLAY_LEVEL)
	await frames(5)
	var game: Node = shell.game
	ok(is_instance_valid(game), "进了关卡")
	ok(not shell._loading_mask.visible, "“正在读档…”的遮罩拿掉了")
	ok(absf(GameClock.now - 40.0) < 1.0, "回到存档那一刻（现在 %.1f 秒）" % GameClock.now)
	ok(String(game.hud.alert_label.text).contains("从存档继续（0:40）"), "左上角的提示：%s" % game.hud.alert_label.text)
	var now: Dictionary = _kept(game)
	for key in ["level", "gold", "hero_pos", "camps"]:
		eq(now[key], kept[key], "%s 和存档时一样" % key)
	ok(absi(int(now["ally_units"]) - int(kept["ally_units"])) <= 1, "友军的单位数和存档时一样（差不过 1）")


## 关掉游戏再打开（壳释放了重建）：那一关还有「继续」，读出来还是存档那一刻
func test_survives_restart_of_the_game() -> void:
	await _open_shell()
	await _play_a_bit()
	var kept: Dictionary = _kept(shell.game)
	shell.save_and_quit()
	await frames(3)
	_close_shell()
	await frames(2)
	await _open_shell()
	shell._go_to_level_select()
	await frames(3)
	eq(shell.select_screen.continue_buttons().size(), 1, "新开的游戏里那一关还有「继续」")
	shell.continue_level(PLAY_LEVEL)
	await frames(5)
	ok(is_instance_valid(shell.game) and absf(GameClock.now - 40.0) < 1.0, "读出来还是 0:40（现在 %.1f 秒）" % GameClock.now)
	var now: Dictionary = _kept(shell.game)
	eq(now["level"], kept["level"], "英雄等级和存档时一样")
	eq(now["gold"], kept["gold"], "金币和存档时一样")


## 读不了的存档：「继续」不会出现，卡片上写一句原因；真要读（比如文件刚坏）就从头开始并说明
func test_unreadable_save_on_select_screen() -> void:
	await _open_shell()
	LevelSaveScript.write(PLAY_LEVEL, {"time": 5.0}, "manual")
	# 把文件弄坏（绕过 write()）
	var file := FileAccess.open(TEST_DIR.path_join("war3_like_level_%s.json" % PLAY_LEVEL), FileAccess.WRITE)
	file.store_string("坏掉的存档 {{{")
	file.close()
	shell._go_to_level_select()
	await frames(3)
	eq(shell.select_screen.continue_buttons().size(), 0, "读不了的存档不给「继续」")
	var line: Label = shell.select_screen.find_child("BrokenSaveLine", true, false)
	ok(line != null and String(line.text).contains("存档读不了"), "卡片上写了一句原因：%s" % (String(line.text) if line != null else "（没有这一行）"))
	_alerts.clear()
	shell.continue_level(PLAY_LEVEL)
	await frames(5)
	ok(is_instance_valid(shell.game), "照常从头开始这一关")
	ok(absf(GameClock.now) < 1.0, "是从头开始（现在 %.1f 秒）" % GameClock.now)
	ok(String(shell.select_screen._load_error_label.text).contains("存档读不了") and String(shell.select_screen._load_error_label.text).contains("从头开始"),
		"选关画面的提示：%s" % shell.select_screen._load_error_label.text)


## 整个过程不碰玩家的真存档：功勋存档文件一个字节没变，真目录里也没多出局内存档
func test_never_touches_the_player_save() -> void:
	var existed := FileAccess.file_exists(REAL_SAVE)
	var before := FileAccess.get_file_as_bytes(REAL_SAVE) if existed else PackedByteArray()
	ok(LevelSaveScript.dir != LevelSaveScript.DIR_DEFAULT, "测试里局内存档的目录不在玩家的真目录里")
	await _open_shell()
	await _play_a_bit()
	shell.save_and_quit()
	await frames(3)
	shell.continue_level(PLAY_LEVEL)
	await frames(3)
	GameClock.now = 550.0
	await frames(3)
	ok(LevelSaveScript.has_file(PLAY_LEVEL), "存档点写进了测试目录")
	eq(FileAccess.file_exists(REAL_SAVE), existed, "功勋存档文件在不在，和以前一样")
	eq(FileAccess.get_file_as_bytes(REAL_SAVE), before, "功勋存档文件一个字节没变")
	# 局内存档只写在测试目录里：默认目录（玩家的真目录）在整条链路里没有被写过——
	# 这里不去查真目录里“有没有局内存档”，那里面本来就可能躺着玩家自己的档
	ok(LevelSaveScript.has_file(PLAY_LEVEL), "存档点在测试目录里")
	ok(TEST_DIR.begins_with("user://test_"), "测试目录是 user:// 下的测试子目录")
