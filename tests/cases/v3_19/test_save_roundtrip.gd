extends "res://tests/support/test_case.gd"
## V3-19B 存档读档（第 1 小块）：玩一段再读档。
## 标准关、固定种子：英雄传送到废弃金矿清掉守卫（营地清了、英雄升级了），再等 90 秒游戏时间
## （电脑队友会补农民、盖房子、出兵、研究，英雄站在原地），推到 100 秒；
## 抄一份（甲）→ capture → 写档 → 释放这一局 → 重开一局带上存档 → 等两帧、再拨到和存档
## 同一拍 → 抄一份（乙）→ 逐块相同。这一小块只比上面这半清单：时钟、势力、资源、营地、
## 建筑、单位、英雄（钱包、技能卡……后面的小块接着加）。
## 比的时候把场景树暂停住：放回去以后的"头一帧"要和存档那一刻一模一样，不让世界往前走。
## LevelSave.dir 指到别的目录，不碰玩家的真存档。

const StateDump := preload("res://tests/support/state_dump.gd")
const LevelSaveScript := preload("res://scripts/systems/level_save.gd")

const TEST_DIR := "user://test_v3_19_save/"
const LEVEL := "standard"
const SEED := 41
## 这一小块要逐块相同的那些块
const BLOCKS := ["clock", "sides", "resources", "camps", "buildings", "units", "hero"]

var game_inst = null
var _save_path: String = ""
var _old_dir: String = ""
var _ended: Array = []
var _reports: Array = []


func setup() -> void:
	World.reset()
	PathGrid.setup(Rect2(0, 0, 2560, 1920))
	World.rng.seed = SEED
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	_save_path = SaveData.file_path
	SaveData.file_path = "user://test_v3_19_roundtrip_save.json"
	SaveData.reset()
	_old_dir = LevelSaveScript.dir
	LevelSaveScript.dir = TEST_DIR
	DirAccess.make_dir_recursive_absolute(TEST_DIR)
	LevelSaveScript.erase(LEVEL)
	_ended = []
	_reports = []
	listen(EventBus.level_ended, func(result: String) -> void: _ended.append(result))
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void: _reports.append(payload))


func teardown() -> void:
	super.teardown()
	tree.paused = false
	_close_game()
	SaveData.file_path = _save_path
	SaveData.load_data()
	LevelSaveScript.erase(LEVEL)
	LevelSaveScript.dir = _old_dir


func _close_game() -> void:
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
		World.reset()
	game_inst = null


func _open_game(saved_state: Dictionary = {}):
	_close_game()
	game_inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game_inst.level_key = LEVEL
	game_inst.round_seed_override = SEED
	game_inst.saved_state = saved_state
	tree.root.add_child(game_inst)
	await frames(3)
	return game_inst


## 在关卡里按实例 ID 找据点
func _camp_of(instance_id: String):
	for camp in World.camps:
		if is_instance_valid(camp) and String(camp.camp_instance_id) == instance_id:
			return camp
	return null


## 读档那一下收到的清营战报
func _capture_cards() -> Array:
	return _reports.filter(func(payload: Dictionary) -> bool:
		return String(payload.get("kind", "")) == "camp_capture")


## 玩一段：英雄清掉废弃金矿（营地清了、英雄升级了），等 90 秒，推到 100 秒
func _play_a_while(game) -> void:
	var mine = _camp_of("std_mine")
	ok(is_instance_valid(mine), "找到废弃金矿")
	game.hero.teleport_to(mine.global_position + Vector2(0.0, 72.0))
	await frames(2)
	for g in mine.guards.duplicate():
		if is_instance_valid(g) and not g.dead:
			g.take_damage(99999.0, game.hero, "spell", true)
	await frames(3)
	ok(bool(mine.is_captured), "废弃金矿清掉了")
	ok(game.hero.level > 1, "英雄升级了（现在是 %d 级）" % game.hero.level)
	# 再等 90 秒游戏时间：电脑队友会补农民、盖房子、出兵、研究，英雄站在原地
	await frames(90 * 60)
	# 推到 100 秒，再来两帧：存档和甲都在这一拍上
	GameClock.now = 100.0
	await frames(2)


func test_play_then_restore() -> void:
	var game = await _open_game()
	await _play_a_while(game)
	# 存档：暂停住树，抄甲、capture、写档——这几步中间不跑物理帧，两边是同一时刻
	tree.paused = true
	var snapshot_a: Dictionary = StateDump.capture(game)
	var started := Time.get_ticks_msec()
	var state: Dictionary = LevelSaveScript.new().capture(game)
	ok(not state.is_empty(), "存档攒齐了")
	ok(LevelSaveScript.write(LEVEL, state, "manual"), "档写到本地了")
	var save_ms := Time.get_ticks_msec() - started
	_reports.clear()
	_ended.clear()
	game.free()
	World.reset()
	# 重开一局、带上存档（树保持暂停：先和存档那一刻逐块比，不让世界往前走）
	var restored_ms := 0
	game = await _open_game(state)
	await frames(2)
	# 拨到和存档同一拍：两局是在一帧里不同的时刻挂进去的，按时钟对齐
	GameClock.now = float(state["time"])
	var snapshot_b: Dictionary = StateDump.capture(game)
	restored_ms = Time.get_ticks_msec() - started - save_ms
	var differing: PackedStringArray = StateDump.diff(snapshot_a, snapshot_b)
	var relevant := PackedStringArray()
	for block in differing:
		if BLOCKS.has(block):
			relevant.append(block)
	if not relevant.is_empty():
		for block in relevant:
			print("    块 %s 不一样。甲：\n%s\n    乙：\n%s" % [block,
				String(snapshot_a[block]), String(snapshot_b[block])])
	eq(relevant, PackedStringArray(), "读档以后状态逐块相同（不一样：%s）" % "、".join(relevant))
	eq(_ended.size(), 0, "读档那一下没有发 level_ended")
	eq(_capture_cards().size(), 0, "读档那一下没有发清营的战报")
	print("    存档 capture+write 用了 %d 毫秒；重开一局放回去用了 %d 毫秒" % [save_ms, restored_ms])
	game.free()
	World.reset()
	tree.paused = false
