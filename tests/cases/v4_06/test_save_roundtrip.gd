extends "res://tests/support/test_case.gd"
## V4-06 验收（消耗品）——存读档这一半。规格：docs/plans/v4/06_消耗品.md 第 4 节。
## 物品栏每格存 {"key", "count"}：药水叠几个、装备 1、空格 {"key": "", "count": 0}；读档照放回去，
## 用掉一个照常。版本 3 的老档（没有 count）读不了，原因写明两边的版本。
## 存读档要开主场景，所以单独一个文件（照 v3_19 的写法）；存档目录指到测试目录，不碰玩家的真存档。

const LevelSaveScript := preload("res://scripts/systems/level_save.gd")

const TEST_DIR := "user://test_v4_06_save/"
const LEVEL := "tutorial"
const SEED := 7

var game_inst = null
var _save_path: String = ""
var _old_dir: String = ""


func setup() -> void:
	World.reset()
	PathGrid.setup(Rect2(0, 0, 2560, 1920))
	World.rng.seed = 29
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	_save_path = SaveData.file_path
	SaveData.file_path = "user://test_v4_06_roundtrip_save.json"
	SaveData.reset()
	_old_dir = LevelSaveScript.dir
	LevelSaveScript.dir = TEST_DIR
	DirAccess.make_dir_recursive_absolute(TEST_DIR)
	LevelSaveScript.erase(LEVEL)


func teardown() -> void:
	super.teardown()
	tree.paused = false
	_close_game()
	SaveData.file_path = _save_path
	SaveData.load_data()
	LevelSaveScript.erase(LEVEL)
	LevelSaveScript.dir = _old_dir
	World.reset()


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


## 2 格药水（魔法药水 3 个、治疗药水 1 个）+ 1 件装备，存了再读：数量、格位都对，用掉也照常
func test_potions_survive_save_and_load() -> void:
	var game = await _open_game()
	var hero = game.hero
	for i in 3:
		ok(hero.items.add("potion_mana"), "第 %d 个魔法药水放进去了" % (i + 1))
	ok(hero.items.add("potion_heal"), "治疗药水放进去了")
	ok(hero.items.add("ring"), "生命戒指放进去了")
	eq(hero.items.used(), 3, "三格都占了（魔法药水叠一格）")
	tree.paused = true
	var state: Dictionary = LevelSaveScript.new().capture(game)
	ok(not state.is_empty(), "存档攒齐了")
	var saved_items: Array = state["hero"]["items"]
	eq(saved_items.size(), 6, "存档里物品栏是 6 项")
	eq(String((saved_items[0] as Dictionary)["key"]), "potion_mana", "存档 0 号格是魔法药水")
	eq(int((saved_items[0] as Dictionary)["count"]), 3, "存档 0 号格是 3 个")
	eq(String((saved_items[1] as Dictionary)["key"]), "potion_heal", "存档 1 号格是治疗药水")
	eq(int((saved_items[1] as Dictionary)["count"]), 1, "存档 1 号格是 1 个")
	eq(String((saved_items[2] as Dictionary)["key"]), "ring", "存档 2 号格是生命戒指")
	eq(int((saved_items[2] as Dictionary)["count"]), 1, "存档里装备格是 1")
	eq(String((saved_items[5] as Dictionary)["key"]), "", "存档空格是空 key")
	eq(int((saved_items[5] as Dictionary)["count"]), 0, "存档空格数量是 0")
	ok(LevelSaveScript.write(LEVEL, state, "manual"), "档写到本地了")
	game.free()
	World.reset()
	game_inst = null
	var game2 = await _open_game(state)
	var hero2 = game2.hero
	eq(String(hero2.items.slots[0]), "potion_mana", "读档 0 号格还是魔法药水")
	eq(hero2.items.counts[0], 3, "读档 0 号格还是 3 个")
	eq(String(hero2.items.slots[1]), "potion_heal", "读档 1 号格是治疗药水")
	eq(hero2.items.counts[1], 1, "读档 1 号格是 1 个")
	eq(String(hero2.items.slots[2]), "ring", "读档 2 号格是生命戒指")
	eq(hero2.items.counts[2], 1, "装备格是 1")
	eq(hero2.items.count("potion_mana"), 3, "count 还是 3")
	eq(hero2.items.used(), 3, "还是三格")
	# 读出来的药水是真能用的：用掉一个回蓝、数量减一
	hero2.mana = 100.0
	ok(hero2.items.use_at(0), "读档以后魔法药水用得掉")
	eq(hero2.items.counts[0], 2, "数量减到 2")
	near(hero2.mana, 225.0, 0.001, "回 125 蓝（100 + 125）")
	# 读完的局再存一遍：写出去的档要能过 read() 的校验
	ok(LevelSaveScript.write(LEVEL, LevelSaveScript.new().capture(game2), "manual"), "读完的局再存一遍")
	var read_back: Dictionary = LevelSaveScript.read(LEVEL)
	ok(bool(read_back["ok"]), "写出去的档读回来校验通过（%s）" % String(read_back["reason"]))


## 版本 3 的老档（物品栏里没有 count）读不了，原因写明两边的版本
func test_version_3_save_is_rejected() -> void:
	eq(int(DataRegistry.const_value("save.version", 1)), 5, "存档版本是 5（V4-08 雇佣兵随机库存）")
	var path := TEST_DIR.path_join("war3_like_level_%s.json" % LEVEL)
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify({"version": 3, "level_key": LEVEL, "state": {"time": 300.0}}))
	file.close()
	var data: Dictionary = LevelSaveScript.read(LEVEL)
	eq(bool(data["ok"]), false, "版本 3 的存档读不了")
	eq(String(data["reason"]), "存档版本不符（档 3，游戏 5）", "原因写明档 3、游戏 5")
	var summary: Dictionary = LevelSaveScript.summary(LEVEL)
	eq(bool(summary["exists"]), false, "summary 说不能继续")
