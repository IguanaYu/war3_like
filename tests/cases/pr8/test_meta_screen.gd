extends "res://tests/support/test_case.gd"
## PR8 验收（养成画面）：三列都画出来、按钮状态和功勋对得上、点按钮真的买东西、
## 从标题进和从选关进返回时回得对、选了英雄之后选关画面上的名字会变、画面没有越界和重叠。

var real_path: String
var shell = null


func setup() -> void:
	World.reset()
	PathGrid.setup(Rect2(0, 0, 1600, 1600))
	World.rng.seed = 61
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	real_path = SaveData.file_path
	SaveData.file_path = "user://test_meta_screen_save.json"
	SaveData.reset()


func teardown() -> void:
	super.teardown()
	tree.paused = false
	if shell != null and is_instance_valid(shell):
		shell.free()
	shell = null
	World.reset()
	SaveData.reset()
	SaveData.file_path = real_path
	SaveData.load_data()


func _open_shell():
	shell = (load("res://scenes/shell.tscn") as PackedScene).instantiate()
	tree.root.add_child(shell)
	await frames(3)
	return shell


func _press(button_name: String) -> void:
	var b: Button = shell.meta_screen.find_button(button_name)
	ok(b != null, "找到按钮 %s" % button_name)
	if b != null and not b.disabled:
		b.pressed.emit()
	await frames(2)


func test_meta_screen_lists_everything() -> void:
	SaveData.merits = 2000
	await _open_shell()
	shell.show_meta(shell.title_screen)
	await frames(2)
	var meta = shell.meta_screen
	ok(meta.visible and not shell.title_screen.visible, "养成画面显示出来，标题藏起来")
	eq(meta.merit_text(), "功勋 2000", "功勋数字")
	eq(meta.button_count("Hero_"), 2, "两个英雄")
	eq(meta.button_count("Talent_"), 3, "三个天赋")
	eq(meta.button_count("Item_"), 6, "六件装备")
	var king: Button = meta.find_button("Hero_hu_mountain_king")
	eq(king.text, "解锁（300 功勋）", "没解锁的英雄显示解锁价")
	ok(not king.disabled, "功勋够就能点")
	var might: Button = meta.find_button("Talent_might")
	eq(might.text, "升级（80 功勋）", "天赋按钮显示下一级的价钱")
	var ring: Button = meta.find_button("Item_ring")
	eq(ring.text, "购买 60", "没买的装备显示购买")


func test_buttons_are_disabled_when_merit_is_short() -> void:
	SaveData.merits = 10
	await _open_shell()
	shell.show_meta(shell.title_screen)
	await frames(2)
	ok(shell.meta_screen.find_button("Hero_hu_mountain_king").disabled, "功勋不够：英雄解锁按钮灰着")
	var might: Button = shell.meta_screen.find_button("Talent_might")
	ok(might.disabled and might.text.contains("功勋不够"), "天赋按钮灰着并说明原因：%s" % might.text)
	ok(shell.meta_screen.find_button("Item_ring").disabled, "装备购买灰着")


func test_pressing_buttons_buys_and_updates_the_screen() -> void:
	SaveData.merits = 500
	await _open_shell()
	shell.show_meta(shell.title_screen)
	await frames(2)
	var changes: Array = []
	listen(shell.meta_screen.changed, func() -> void: changes.append(true))
	await _press("Talent_might")
	eq(SaveData.talent_level("might"), 1, "点一下买了 1 级勇武")
	eq(SaveData.merits, 420, "扣了 80")
	eq(shell.meta_screen.merit_text(), "功勋 420", "画面上的功勋跟着变")
	eq(shell.meta_screen.find_button("Talent_might").text, "升级（160 功勋）", "按钮变成下一级的价钱")
	await _press("Item_ring")
	ok(SaveData.owns_item("ring"), "买了生命戒指")
	eq(shell.meta_screen.find_button("Item_ring").text, "带上", "按钮变成带上")
	await _press("Item_ring")
	ok(SaveData.is_equipped("ring"), "带上了")
	eq(shell.meta_screen.find_button("Item_ring").text, "卸下", "按钮变成卸下")
	ok(shell.meta_screen._slot_label.text.contains("已带 1 件"), "格子用量：%s" % shell.meta_screen._slot_label.text)
	await _press("Item_amulet")
	await _press("Item_amulet")
	ok(SaveData.is_equipped("amulet"), "第二件也带上")
	await _press("Item_boots")
	await _press("Item_boots")
	ok(SaveData.owns_item("boots") and not SaveData.is_equipped("boots"), "第三件买得到、带不上")
	ok(shell.meta_screen.find_button("Item_boots").disabled, "按钮显示格子满了")
	eq(changes.size(), 6, "只为成功的购买或装备发通知")
	eq(SaveData.merits, 500 - 80 - 60 - 60 - 60, "一共花的功勋")


func test_unlock_and_select_hero_from_the_screen() -> void:
	SaveData.merits = 700
	await _open_shell()
	shell.show_meta(shell.title_screen)
	await frames(2)
	await _press("Hero_hu_mountain_king")
	ok(SaveData.is_hero_unlocked("hu_mountain_king"), "解锁了")
	eq(shell.meta_screen.find_button("Hero_hu_mountain_king").text, "选择", "按钮变成选择")
	await _press("Hero_hu_mountain_king")
	eq(SaveData.selected_hero, "hu_mountain_king", "选了山丘之王")
	ok(shell.meta_screen.find_button("Hero_hu_mountain_king").disabled, "已选择的按钮灰着")
	var mage: Button = shell.meta_screen.find_button("Hero_hu_archmage")
	ok(not mage.disabled and mage.text == "选择", "大法师变成可选：%s" % mage.text)
	eq(SaveData.merits, 400, "只扣了解锁的 300")


func test_back_returns_to_where_you_came_from() -> void:
	await _open_shell()
	shell.show_meta(shell.title_screen)
	await frames(2)
	shell.meta_screen.back_requested.emit()
	await frames(2)
	ok(shell.title_screen.visible, "从标题进的，回标题")
	shell._go_to_level_select()
	await frames(2)
	shell.show_meta(shell.select_screen)
	await frames(2)
	shell.meta_screen.back_requested.emit()
	await frames(2)
	ok(shell.select_screen.visible and not shell.title_screen.visible, "从选关进的，回选关")


func test_level_select_shows_the_selected_hero_and_new_merits() -> void:
	SaveData.merits = 700
	await _open_shell()
	shell._go_to_level_select()
	await frames(2)
	ok(shell.select_screen._merit_label.text.contains("功勋 700") and shell.select_screen._merit_label.text.contains("大法师"),
		"选关画面上的功勋和英雄：%s" % shell.select_screen._merit_label.text)
	shell.show_meta(shell.select_screen)
	await frames(2)
	await _press("Talent_resilience")
	ok(shell.select_screen._merit_label.text.contains("功勋 640"), "养成里花了功勋，选关画面跟着变：%s" % shell.select_screen._merit_label.text)
	await _press("Hero_hu_mountain_king")
	await _press("Hero_hu_mountain_king")
	ok(shell.select_screen._merit_label.text.contains("山丘之王"), "选了英雄，选关画面上的名字跟着变")


func test_meta_screen_passes_the_bounds_check() -> void:
	SaveData.merits = 2000
	await _open_shell()
	shell.show_meta(shell.title_screen)
	await frames(3)
	var issues: Array = UIBoundsValidator.validate_all()
	ok(issues.is_empty(), "养成画面：%s" % UIBoundsValidator.format_issues(issues))
