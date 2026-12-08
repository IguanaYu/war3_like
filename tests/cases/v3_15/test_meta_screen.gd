extends "res://tests/support/test_case.gd"
## V3-15 养成画面：五个页签、格子的状态和买 / 退、"树里已花 X / 总数"跟着现价走、
## 通用页签买 gen_1 后出现"开局带"的下拉框、两个尺寸的越界检查。
## 存档指到测试文件，不碰玩家的真存档；开过的壳当场 free()。

const TEST_PATH := "user://test_v3_15_meta_screen.json"

var shell = null
var original_path: String


func setup() -> void:
	World.reset()
	World.rng.seed = 15
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	original_path = SaveData.file_path
	SaveData.file_path = TEST_PATH
	SaveData.reset()


func teardown() -> void:
	super.teardown()
	tree.paused = false
	if shell != null:
		shell._clear_game()
		shell.free()
		shell = null
	World.reset()
	SaveData.reset()
	SaveData.file_path = original_path
	SaveData.load_data()


func _open_shell() -> void:
	shell = (load("res://scenes/shell.tscn") as PackedScene).instantiate()
	tree.root.add_child(shell)
	await frames(3)


func _show_meta() -> void:
	shell.show_meta(shell.select_screen)
	await frames(3)


## 五个页签、树的行和格子的状态、英雄区的纯数据
func test_tabs_and_cell_states() -> void:
	SaveData.merits = 500
	await _open_shell()
	_show_meta()
	var meta = shell.meta_screen
	for key in ["archmage", "mountain_king", "army", "economy", "general"]:
		ok(meta.find_button("Tab_" + String(key)) != null, "页签 %s 在" % String(key))
	ok(meta.find_button("Tab_archmage").button_pressed, "当前页签是按下态")
	# 大法师树：三行三列九个格子，按行的先后排
	var request: Dictionary = meta.tree_request("archmage")
	eq((request["rows"] as Array).size(), 3, "大法师树三行")
	var first: Array = request["rows"][0]
	eq(first.size(), 3, "每行三格")
	eq(String(first[0]["key"]), "am_1", "第一行从 am_1 起")
	eq(String(request["rows"][2][2]["key"]), "am_9", "第三行最后是 am_9")
	eq(String(first[0]["state"]), "affordable", "买得起：affordable")
	eq(String(first[0]["price_text"]), "功勋 20", "价钱文案")
	eq(String(request["rows"][1][0]["state"]), "locked", "没买满时第二行锁着")
	eq(String(request["rows"][1][0]["tooltip"]), "上一行买满 2 格才开", "锁着的格子说明上一行的规矩")
	eq(String(request["rows"][2][0]["state"]), "locked", "第三行也锁着")
	ok(meta.find_button("Cell_am_4").disabled, "锁着的格子灰掉")
	ok(not meta.find_button("Cell_am_1").disabled, "买得起的格子亮着")
	# 通用树一行六格
	var general: Dictionary = meta.tree_request("general")
	eq((general["rows"] as Array).size(), 1, "通用树一行")
	eq((general["rows"][0] as Array).size(), 6, "一行六格")
	# 英雄区：两个英雄，山丘之王 100 功勋解锁
	var heroes: Array = meta.hero_rows()
	eq(heroes.size(), 2, "两个英雄")
	eq(String(heroes[0]["key"]), "hu_archmage", "大法师免解锁且已选")
	eq(bool(heroes[0]["selected"]), true, "大法师默认选中")
	eq(String(heroes[1]["price_text"]), "100 功勋解锁", "山丘之王 100 功勋解锁")


## 点格子买、功勋数字变、第二行亮起来、再点退回
func test_buy_refund_and_row_opens() -> void:
	SaveData.merits = 100
	await _open_shell()
	_show_meta()
	var meta = shell.meta_screen
	ok(meta.find_button("Cell_am_4").disabled, "第二行开始是暗的")
	meta.find_button("Cell_am_1").pressed.emit()
	await frames(2)
	eq(SaveData.merits, 80, "买了扣 20")
	ok(meta.merit_text().contains("80"), "功勋数字变了")
	ok(meta.spent_text() == "树里已花 20 / 880", "已花跟着变（%s）" % meta.spent_text())
	eq(String(meta.tree_request("archmage")["rows"][1][0]["state"]), "locked", "只买一格第二行还锁着")
	meta.find_button("Cell_am_2").pressed.emit()
	await frames(2)
	eq(SaveData.merits, 60, "再买一格剩 60")
	eq(String(meta.tree_request("archmage")["rows"][1][0]["state"]), "affordable", "第一行买满 2 格，第二行亮起来")
	eq(meta.spent_text(), "树里已花 40 / 880", "已花是 20+20")
	# 退回：功勋还回来，第二行又锁上
	meta.find_button("Cell_am_2").pressed.emit()
	await frames(2)
	eq(SaveData.merits, 80, "退回还 20")
	eq(String(meta.tree_request("archmage")["rows"][1][0]["state"]), "locked", "第二行又锁上")
	ok(meta.spent_text() == "树里已花 20 / 880", "已花回到 20")


## "已花 X / 总数"的总数按现价现算：改一个格子价、改山丘之王解锁价，总数跟着变；底表校验不报错
func test_spent_total_follows_current_prices() -> void:
	SaveData.merits = 100
	await _open_shell()
	_show_meta()
	var meta = shell.meta_screen
	meta.find_button("Cell_am_1").pressed.emit()
	await frames(2)
	ok(meta.spent_text() == "树里已花 20 / 880", "总数是底表的 880（%s）" % meta.spent_text())
	# 改一个格子的价钱（调数值页面对 paths 做的就是这件事）
	var tree: Dictionary = DataRegistry.talent_trees["trees"][0]
	var original_price = tree["prices"][0]
	tree["prices"][0] = 30
	meta.refresh()
	await frames(1)
	ok(meta.spent_text() == "树里已花 30 / 910", "改价后总数现算成 910（第一行三格各贵 10；%s）" % meta.spent_text())
	ok(DataRegistry.load_errors.is_empty(), "改价不触发数据校验也不报错")
	tree["prices"][0] = original_price
	# 山丘之王的解锁价也按当时算
	var mk: Dictionary = DataRegistry.meta_heroes["hu_mountain_king"]
	var original_cost = mk["cost"]
	mk["cost"] = 200
	meta.refresh()
	await frames(1)
	ok(meta.spent_text() == "树里已花 20 / 980", "解锁价改了总数跟着变（%s）" % meta.spent_text())
	mk["cost"] = original_cost
	meta.refresh()
	await frames(1)
	ok(meta.spent_text() == "树里已花 20 / 880", "改回去总数也回去")


## 通用页签：没买 gen_1 是灰字说明，买了出现"开局带"下拉框，选装备和不带都落存档
func test_start_item_row() -> void:
	SaveData.merits = 100
	await _open_shell()
	_show_meta()
	var meta = shell.meta_screen
	meta.find_button("Tab_general").set_pressed(true)
	await frames(2)
	eq(meta.start_item_options().size(), 7, "六个过渡装备加'不带'")
	ok(bool(meta.start_item_options()[0]["selected"]), "默认'不带'选中")
	ok(meta.find_button("StartItemOption") == null, "没买 gen_1 没有下拉框")
	# 买通用树第一格（单行树随时买）
	meta.find_button("Cell_gen_1").pressed.emit()
	await frames(2)
	var option: OptionButton = meta.find_button("StartItemOption")
	ok(option != null, "买了 gen_1 出现'开局带'的下拉框")
	eq(option.selected, 0, "当前是'不带'")
	# 选力量护符（下拉框第 1 项）
	option.item_selected.emit(1)
	await frames(2)
	eq(SaveData.equipped, ["amulet"], "选了力量护符，记在存档的 equipped 里")
	# 退掉 gen_1：存档清空 equipped，下拉框消失
	meta.find_button("Cell_gen_1").pressed.emit()
	await frames(2)
	ok(meta.find_button("StartItemOption") == null, "退了 gen_1 下拉框消失")
	eq(SaveData.equipped, [], "gen_1 没了开局装备也清空")


## 两个尺寸的越界检查：大法师页签和通用页签（多"开局带"一行）
func test_layout_passes_bounds_check_at_two_sizes() -> void:
	SaveData.merits = 500
	ok(SaveData.buy_talent("gen_1"), "买 gen_1，让通用页签多一行下拉框")
	ok(SaveData.set_start_item("amulet"), "选一件装备")
	await _open_shell()
	_show_meta()
	var validator: Node = tree.root.get_node("UIBoundsValidator")
	tree.root.size = Vector2i(1280, 720)
	await frames(3)
	eq(validator.validate_all().size(), 0, "1280×720 没有越界和重叠")
	tree.root.size = Vector2i(1024, 768)
	await frames(3)
	eq(validator.validate_all().size(), 0, "1024×768 没有越界和重叠")
	shell.meta_screen.find_button("Tab_general").set_pressed(true)
	await frames(3)
	eq(validator.validate_all().size(), 0, "通用页签在 1024×768 也没有越界和重叠")
	tree.root.size = Vector2i(1280, 720)
	await frames(3)
