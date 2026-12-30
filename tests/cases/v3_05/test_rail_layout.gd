extends "res://tests/support/test_case.gd"
## 商店入口的显示与解锁，以及指令、查看、战报始终留在底栏。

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


func _in_dock(control: Control, label: String) -> void:
	var rect := control.get_global_rect()
	ok(rect.has_area() and tree.root.get_visible_rect().encloses(rect), "%s 在视口内：%s" % [label, rect])
	ok(not rect.intersects(game_inst.camera.view_rect()), "%s 不挡战场" % label)


func test_rail_positions() -> void:
	var game = await _open_game()
	var root: Control = game.hud.get_node("Root")
	await frames(5)      # 布局要过几帧才稳定
	var shop_row: Control = root.find_child("ShopRow", true, false)
	_in_dock(root.find_child("BattleToolbar", true, false), "工具栏")
	_in_dock(shop_row, "商店行")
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
	var card: Control = root.find_child("FeedbackCard", true, false)
	ok(await wait_until(func() -> bool: return card.visible, 30), "战报卡上台了")
	_in_dock(card, "战报消息")
	# 查看卡：查看一个营地让它显示
	var camp = _camp_of("tutorial_scouts")
	ok(camp != null, "教学关有营地可查看")
	if camp != null:
		game.hero_command.inspect_target(camp)
		var inspect: Control = root.find_child("InspectPanel", true, false)
		ok(await wait_until(func() -> bool: return inspect.visible, 30), "查看卡显示了")
		_in_dock(inspect, "查看卡")


## 标准关：三家商店的按钮都在（英雄商店 / 雇佣兵 / 实验室），都是灰的，行还在原位
func test_standard_level_shows_all_shop_buttons() -> void:
	var game = await _open_game("standard")
	var shop_row: Control = game.hud.find_child("ShopRow", true, false)
	await frames(5)
	_in_dock(shop_row, "商店行")
	var hero: Button = shop_row.get_node("ShopButton_hero_shop")
	var mercenary: Button = shop_row.get_node("ShopButton_mercenary")
	var lab: Button = shop_row.get_node("ShopButton_lab")
	eq(hero.visible and mercenary.visible and lab.visible, true, "标准关三个商店按钮都在")
	eq(hero.disabled, true, "英雄商店没开门，是灰的")
	eq(mercenary.disabled, true, "雇佣兵没开门，是灰的")
	eq(lab.disabled, true, "实验室没开门，是灰的")


# ---------------------------------------------------------------------------
# 商店行
# ---------------------------------------------------------------------------

## 没清商店：英雄商店按钮是灰的、提示"清掉野外的英雄商店后开放"；清掉以后能点。
## "点一下抽屉打开"是下一个界面块的事，不在这里测
func test_shop_button_locks_until_cleared() -> void:
	var game = await _open_game()
	var hero_button: Button = game.hud.find_child("ShopButton_hero_shop", true, false)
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

## 清掉教学第一营以后，待选入口在底栏出现并显示数量。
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
	_in_dock(button, "友军待选入口")
