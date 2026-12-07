extends "res://tests/support/test_case.gd"
## V3-05 第二块（右上角排版）：工具栏 / 商店行 / 待选行 / 战报卡 / 查看卡都在 UITheme.RAIL 的位置上、
## 商店行按关卡据点决定显示哪几个按钮、按开门状态设灰、清掉商店以后能点、
## 蓝图入口挪进待选行以后入口还在。抽屉（RailPanel）和"点一下抽屉打开"在 test_rail_panel.gd 里测。

const TEST_SAVE := "user://test_v3_05_rail_save.json"

var game_inst = null
var _save_path: String


func setup() -> void:
	World.reset()
	PathGrid.setup(Rect2(0, 0, 2560, 1920))
	World.rng.seed = 29
	tree.paused = false
	# 无头模式下窗口默认不是 1280 x 720，界面按错的尺寸排版
	tree.root.size = Vector2i(1280, 720)
	_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()


func teardown() -> void:
	super.teardown()
	tree.paused = false
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
	World.reset()
	SaveData.file_path = _save_path
	SaveData.load_data()


func _open_game(level_key: String = "tutorial"):
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
	game_inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game_inst.level_key = level_key
	game_inst.round_seed_override = 7
	tree.root.add_child(game_inst)
	await frames(3)
	return game_inst


## 用一个友军步兵当击杀者清掉一个营地（替英雄清营：人要站在营地圈里，圈外守卫挡伤害）
func _clear_camp(camp) -> void:
	var killer = World.spawn_unit("hu_footman", game_inst.ally_player(), camp.global_position + Vector2(60, 0))
	await frames(2)
	for g in camp.guards.duplicate():
		g.take_damage(99999.0, killer, "spell", true)
	await frames(2)


## 清掉教学关的英雄商店营（camp_shop_medium · 中档，实例 ID tutorial_shop）
func _clear_shop() -> void:
	var camp = _camp_of("tutorial_shop")
	ok(camp != null, "教学关有 tutorial_shop（英雄商店·中档）")
	if camp == null:
		return
	await _clear_camp(camp)


## 在关卡里按实例 ID 找据点
func _camp_of(instance_id: String):
	for camp in World.camps:
		if is_instance_valid(camp) and String(camp.camp_instance_id) == instance_id:
			return camp
	return null


## 量一个控件的全局矩形，四边误差不超过 0.5
func _check_rect(control: Control, left: float, top: float, right: float, bottom: float, label: String) -> void:
	var rect: Rect2 = control.get_global_rect()
	near(rect.position.x, left, 0.5, "%s 左边在 %d" % [label, int(left)])
	near(rect.position.y, top, 0.5, "%s 顶边在 %d" % [label, int(top)])
	near(rect.end.x, right, 0.5, "%s 右边在 %d（离屏幕右边 8）" % [label, int(right)])
	near(rect.end.y, bottom, 0.5, "%s 底边在 %d" % [label, int(bottom)])


# ---------------------------------------------------------------------------
# 右上角的位置
# ---------------------------------------------------------------------------

## 教学关：工具栏 y 120–156、商店行 y 160–192、待选行 y 196–228、战报卡 y 232–392、
## 查看卡（显示时）y 400–644，都在 x 920–1272 这一条上（查看卡按总览 3.5 是 x 944–1272）
func test_rail_positions() -> void:
	var game = await _open_game()
	var root: Control = game.hud.get_node("Root")
	await frames(5)      # 布局要过几帧才稳定
	_check_rect(root.get_node("BattleFeedback/BattleToolbar"), 920.0, 120.0, 1272.0, 156.0, "工具栏")
	var shop_row: Control = root.get_node("ShopRow")
	_check_rect(shop_row, 920.0, 160.0, 1272.0, 192.0, "商店行")
	_check_rect(root.get_node("PendingRow"), 920.0, 196.0, 1272.0, 228.0, "待选行")
	# 教学关只有英雄商店一个按钮：另两家没有对应据点，隐藏
	eq((shop_row.get_node("ShopButton_hero_shop") as Button).visible, true, "教学关有英雄商店按钮")
	eq((shop_row.get_node("ShopButton_mercenary") as Button).visible, false, "教学关没有雇佣兵按钮")
	eq((shop_row.get_node("ShopButton_lab") as Button).visible, false, "教学关没有实验室按钮")
	# 战报卡：发一张合规的战报（格式见总览 3.4），等它上台
	EventBus.battle_feedback.emit({
		"kind": "camp_capture",
		"title": "已占领豺狼人营地",
		"source_id": "camp:test",
		"world_pos": Vector2(640, 520),
		"lines": [
			{"audience": "hero", "label": "清营经验", "before": 0.0, "after": 120.0, "delta": 120.0, "unit": "点"},
			{"audience": "ally", "label": "采集收入", "before": 100.0, "after": 120.0, "delta": 20.0, "unit": "%"},
		],
	})
	var card: Control = root.get_node("BattleFeedback/FeedbackCard")
	ok(await wait_until(func() -> bool: return card.visible, 30), "战报卡上台了")
	_check_rect(card, 920.0, 232.0, 1272.0, 392.0, "战报卡")
	# 查看卡：查看一个营地让它显示
	var camp = _camp_of("tutorial_scouts")
	ok(camp != null, "教学关有营地可查看")
	if camp != null:
		game.hero_command.inspect_target(camp)
		var inspect: Control = root.get_node("InspectPanel")
		ok(await wait_until(func() -> bool: return inspect.visible, 30), "查看卡显示了")
		_check_rect(inspect, 944.0, 400.0, 1272.0, 644.0, "查看卡")


## 标准关：三家商店的按钮都在（英雄商店 / 雇佣兵 / 实验室），都是灰的，行还在原位
func test_standard_level_shows_all_shop_buttons() -> void:
	var game = await _open_game("standard")
	var shop_row: Control = game.hud.get_node("Root/ShopRow")
	await frames(5)
	_check_rect(shop_row, 920.0, 160.0, 1272.0, 192.0, "商店行")
	var hero: Button = shop_row.get_node("ShopButton_hero_shop")
	var mercenary: Button = shop_row.get_node("ShopButton_mercenary")
	var lab: Button = shop_row.get_node("ShopButton_lab")
	eq(hero.visible and mercenary.visible and lab.visible, true, "标准关三个商店按钮都在")
	eq(hero.disabled, true, "英雄商店没开门，是灰的")
	eq(mercenary.disabled, true, "雇佣兵 13 才能用，是灰的")
	eq(lab.disabled, true, "实验室 13 才能用，是灰的")


# ---------------------------------------------------------------------------
# 商店行
# ---------------------------------------------------------------------------

## 没清商店：英雄商店按钮是灰的、提示"清掉野外的英雄商店后开放"；清掉以后能点。
## "点一下抽屉打开"是下一个界面块的事，不在这里测
func test_shop_button_locks_until_cleared() -> void:
	var game = await _open_game()
	var hero_button: Button = game.hud.get_node("Root/ShopRow/ShopButton_hero_shop")
	await frames(2)      # 等每帧的刷新跑过
	eq(game.shops.is_open("hero_shop"), false, "没清商店：商店没开门")
	eq(hero_button.disabled, true, "没清商店：按钮是灰的")
	eq(String(hero_button.tooltip_text), "清掉野外的英雄商店后开放", "灰的时候提示怎么开")
	await _clear_shop()
	await frames(2)
	eq(game.shops.is_open("hero_shop"), true, "清掉商店：开门了")
	eq(hero_button.disabled, false, "清掉以后按钮能点了")
	eq(String(hero_button.tooltip_text), "", "开了门提示就清掉了")


# ---------------------------------------------------------------------------
# 队友升级待选入口还在（V3-08：原蓝图弹窗的入口，改成开抽屉）
# ---------------------------------------------------------------------------

## 清掉教学第一营以后：入口可见、文字照旧、位置在待选行的左半边（x 920–1094）
func test_blueprint_entry_stays_in_pending_row() -> void:
	var game = await _open_game()
	var hud = game.hud
	var button: Button = hud.ally_pending_button
	eq(button.visible, false, "开局没有待选，入口隐藏")
	var camp = _camp_of("tutorial_scouts")
	ok(camp != null, "教学关有第一营 tutorial_scouts")
	if camp == null:
		return
	game.hero.teleport_to(camp.global_position)
	await frames(2)
	for guard in camp.guards.duplicate():
		guard.take_damage(10000.0, game.hero, "spell", true)
	await frames(2)
	ok(button.visible, "清掉第一营：待选入口出现了")
	eq(String(button.text), "友军升级待选 ×1", "文字照旧")
	eq(button.get_parent(), hud.get_node("Root/PendingRow"), "入口在待选行里")
	_check_rect(button, 920.0, 196.0, 1094.0, 228.0, "待选入口")
