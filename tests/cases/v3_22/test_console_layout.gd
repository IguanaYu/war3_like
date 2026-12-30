extends "res://tests/support/test_case.gd"
## 战斗 HUD 排布和互动。战场与底栏必须在同一个逻辑分界线上，
## 并检查详情互斥、通知、暂停菜单及原有友军信息。

const UITheme := preload("res://scripts/ui/ui_theme.gd")

const TEST_SAVE := "user://test_v3_22_console_save.json"
var game_inst = null
var _save_path: String


func setup() -> void:
	World.reset()
	PathGrid.setup(Rect2(0, 0, 2560, 1920))
	World.rng.seed = 23
	tree.paused = false
	# 无头模式下窗口默认不是 1280 x 720，界面按错的尺寸排版
	tree.root.size = Vector2i(1280, 720)
	_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()


func teardown() -> void:
	super.teardown()
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
	World.reset()
	SaveData.file_path = _save_path
	SaveData.load_data()


func _open_game(level_key: String = "standard"):
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
	game_inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game_inst.level_key = level_key
	game_inst.round_seed_override = 7
	tree.root.add_child(game_inst)
	await frames(5)
	return game_inst


## 英雄站进营地圈里，替它把守卫都打死，营地就清掉了
func _clear_camp(camp) -> void:
	var hero = game_inst.hero
	hero.teleport_to(camp.global_position)
	await frames(2)
	for guard in camp.guards.duplicate():
		guard.take_damage(10000.0, hero, "spell", true)
	await frames(4)


func _camp_of(instance_id: String):
	for camp in World.camps:
		if is_instance_valid(camp) and String(camp.camp_instance_id) == instance_id:
			return camp
	return null


func _root() -> Control:
	return game_inst.hud.get_node("Root")


func _in_dock(control: Control, label: String) -> void:
	var rect := control.get_global_rect()
	var viewport := tree.root.get_visible_rect()
	ok(rect.has_area() and viewport.encloses(rect), "%s 在视口内：%s" % [label, rect])
	ok(not rect.intersects(game_inst.camera.view_rect()), "%s 不进战场：%s" % [label, rect])


func test_command_card_rows_are_in_the_bottom_band() -> void:
	var game = await _open_game()
	var root := _root()
	for control_name in ["InfoLine", "ShopRow", "BattleToolbar", "HeroPanel", "MapFrame", "EnemyWaveWarning"]:
		_in_dock(root.find_child(control_name, true, false), control_name)
	_in_dock(game.hud.ally_pending_button, "友军待选入口")
	_in_dock(game.hud.hero_pending_button, "英雄待选入口")
	var hero: Control = root.find_child("HeroPanel", true, false)
	var shop: Control = root.find_child("ShopRow", true, false)
	ok(not hero.get_global_rect().intersects(shop.get_global_rect()), "商店行不压英雄面板")


func test_world_is_clear_of_visible_hud() -> void:
	var game = await _open_game()
	for viewport_size in [Vector2i(1280, 720), Vector2i(1024, 768), Vector2i(1920, 720)]:
		tree.root.size = viewport_size
		await frames(5)
		var offenders := []
		var view: Rect2 = game.camera.view_rect()
		for control in _root().find_children("*", "Control", true, false):
			if control.get_class() == "Control" or not control.is_visible_in_tree():
				continue
			if control.get_global_rect().intersects(view):
				offenders.append("%s %s" % [control.name, control.get_global_rect()])
		eq(offenders, [], "%s 的可见 HUD 不覆盖战场" % str(viewport_size))


## 信息行：时间、“营地 0 / 16”（不带类型）；连类型的那一行在「友军」面板里
func test_info_line_shows_time_and_camp_count() -> void:
	var game = await _open_game()
	var hud = game.hud
	await frames(3)
	eq(hud.time_label.text, "0:00", "信息行的用时")
	eq(hud.camp_label.text, "营地 0 / 16", "信息行的营地进度只写数字：%s" % hud.camp_label.text)
	eq(game.camp_progress_text(), "已清 0 / 16（还没清）", "连类型的营地进度")


## 「友军」面板的头三行：资源、军队、营地；清掉一个营地以后营地那一行带着类型
func test_ally_detail_lists_resources_army_and_camps() -> void:
	var game = await _open_game()
	var rows: Array = game.get_ally_bonus_rows()
	eq(String(rows[0]["label"]), "资源", "第一行是资源")
	eq(String(rows[0]["text"]), "金 500 · 木 150 · 人口 10 / 12", "队友的金木人口")
	eq(String(rows[1]["label"]), "军队", "第二行是军队")
	eq(String(rows[1]["text"]), "集结 · 0 人", "队友军队的状态和人数")
	# 进攻、防守的时候也不带坐标：以前的状态行会写成“军队进攻 0 人 -> (300, 400)”。
	# 状态是照着本帧读的，设完马上查（下一拍它自己会改回去）
	var army = game.side("ally")["army"]
	for state_name in ["ATTACK", "DEFEND"]:
		army.state = army.State[state_name]
		army._attack_point = Vector2(300.0, 400.0)
		army.defend_point = Vector2(300.0, 400.0)
		var text := String(game.get_ally_bonus_rows()[1]["text"])
		eq(text, "%s · 0 人" % army.STATE_NAMES[army.state], "军队那一行不带坐标（%s）：%s" % [state_name, text])
	eq(String(rows[2]["label"]), "营地", "第三行是营地")
	eq(String(rows[2]["text"]), "已清 0 / 16（还没清）", "营地连类型")
	var camp = _camp_of("std_near")
	ok(camp != null, "标准关有 std_near")
	if camp == null:
		return
	await _clear_camp(camp)
	ok(await wait_until(func() -> bool:
		return String(game.get_ally_bonus_rows()[2]["text"]) == "已清 1 / 16（普通 1）", 60),
		"清掉一个营地以后：%s" % game.camp_progress_text())
	eq(game.hud.camp_label.text, "营地 1 / 16", "信息行的数字跟着变")
	game.hud.battle_feedback._open_detail("ally")
	await frames(3)
	var texts := []
	for row in _root().find_child("FeedbackDetail", true, false).find_children("*", "Label", true, false):
		texts.append(String(row.text))
	# 队友的钱一直在变（它会花钱造东西），所以只查行的开头，不查具体的数
	ok(texts.any(func(t: String) -> bool: return t.contains("资源：金 ")),
		"「友军」面板里画出了资源那一行：%s" % str(texts))
	ok(texts.any(func(t: String) -> bool: return t.contains("营地：已清 1 / 16（普通 1）")),
		"「友军」面板里画出了营地那一行：%s" % str(texts))


# ---------------------------------------------------------------------------
# 战报消息
# ---------------------------------------------------------------------------

## 战报通知在底栏内，不拦鼠标，3.6 秒后消失。
func test_battle_message_is_in_the_dock() -> void:
	var game = await _open_game()
	var card: Control = _root().find_child("FeedbackCard", true, false)
	eq(card.visible, false, "平时没有消息")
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
	ok(await wait_until(func() -> bool: return card.visible, 30), "消息上台了")
	_in_dock(card, "战报短消息")
	ok(card is HBoxContainer, "标题与摘要只占一行")
	eq(card.mouse_filter, Control.MOUSE_FILTER_IGNORE, "消息不拦鼠标")
	eq((card.get_child(0) as Label).text, "已占领豺狼人营地", "标题")
	ok((card.get_child(1) as Label).text.contains("清营经验"), "包含第一条关键细节")
	ok(await wait_until(func() -> bool: return not card.visible, 300), "3.6 秒以后消失")


# ---------------------------------------------------------------------------
# 弹出面板
# ---------------------------------------------------------------------------

## 打开任何上下文面板都不能夺走战场。横向或纵向扩展也必须守住边界。
func test_panels_stay_in_the_dock_after_window_resize() -> void:
	var game = await _open_game()
	var hud = game.hud
	var camp = _camp_of("std_near")
	ok(camp != null, "标准关有 std_near")
	if camp == null:
		return
	await _clear_camp(camp)
	var inspect: Control = _root().find_child("InspectPanel", true, false)
	var detail: Control = _root().find_child("FeedbackDetail", true, false)
	for viewport_size in [Vector2i(1280, 720), Vector2i(1024, 768), Vector2i(1920, 720)]:
		tree.root.size = viewport_size
		await frames(5)
		hud.open_rail("ally_techs")
		await frames(3)
		ok(hud.rail.is_open() and hud.rail.is_visible_in_tree(), "抽屉可见")
		_in_dock(hud.rail, "抽屉")
		hud.battle_feedback._open_detail("hero")
		await frames(3)
		ok(detail.is_visible_in_tree(), "详情可见")
		_in_dock(detail, "详情面板")
		game.hero_command.inspect_target(_camp_of("std_merc"))
		await frames(3)
		ok(inspect.is_visible_in_tree(), "查看卡可见")
		_in_dock(inspect, "查看卡")
		eq(inspect.get_global_rect(), detail.get_global_rect(), "查看与详情共用底栏位置")


## 详情和查看卡占同一块地方：开详情会收掉查看；查看一个对象会关掉详情
func test_detail_and_inspect_hide_each_other() -> void:
	var game = await _open_game()
	var hud = game.hud
	var inspect: Control = _root().find_child("InspectPanel", true, false)
	var detail: Control = _root().find_child("FeedbackDetail", true, false)
	var camp = _camp_of("std_merc")
	game.hero_command.inspect_target(camp)
	await frames(3)
	ok(inspect.visible, "查看卡显示了")
	hud.battle_feedback._open_detail("hero")
	await frames(3)
	ok(detail.visible, "详情面板开了")
	ok(not inspect.visible, "开详情收掉了查看卡")
	# 再查看另一个对象：详情关掉
	game.hero_command.clear_inspection()
	game.hero_command.inspect_target(_camp_of("std_lab"))
	await frames(3)
	ok(not detail.visible and not hud.battle_feedback.is_detail_open(), "查看一个对象会关掉详情")
	ok(inspect.visible, "查看卡出来了")


## 抽屉、详情、查看卡叠在同一列里，抽屉在最上层：同一时间只开一个。
## 以前抽屉开着的时候点「友军 / 战报 / 英雄属性」，详情在抽屉底下打开，看不见（回执 30）
func test_drawer_inspect_and_detail_keep_one_panel() -> void:
	var game = await _open_game()
	var hud = game.hud
	var inspect: Control = _root().find_child("InspectPanel", true, false)
	var detail: Control = _root().find_child("FeedbackDetail", true, false)
	var camp = _camp_of("std_near")
	ok(camp != null, "标准关有 std_near")
	if camp == null:
		return
	await _clear_camp(camp)
	# 抽屉开着的时候开详情：抽屉关、详情开
	hud.open_rail("ally_techs")
	await frames(3)
	ok(hud.rail.is_open(), "抽屉开着")
	hud.battle_feedback._open_detail("hero")
	await frames(3)
	ok(not hud.rail.is_open(), "开详情关掉了抽屉")
	ok(detail.visible and hud.battle_feedback.is_detail_open(), "详情面板开了")
	# 详情开着的时候开抽屉：详情关
	hud.open_rail("ally_techs")
	await frames(3)
	ok(hud.rail.is_open(), "抽屉又开了")
	ok(not hud.battle_feedback.is_detail_open(), "开抽屉关掉了详情")
	# 抽屉开着的时候查看一个营地（左键点它、或者点小地图）：抽屉关、查看卡开
	game.hero_command.inspect_target(_camp_of("std_merc"))
	await frames(3)
	ok(not hud.rail.is_open(), "查看一个对象关掉了抽屉")
	ok(inspect.visible, "查看卡显示了")
	# 查看卡开着的时候开抽屉：查看收掉（V3-05 起就这样）
	hud.open_rail("ally_techs")
	await frames(3)
	ok(hud.rail.is_open() and not inspect.visible, "开抽屉收掉了查看卡")
	hud.close_rail()
	# 左键点空地只是收掉查看，不开也不关抽屉
	hud.open_rail("ally_techs")
	game.hero_command.clear_inspection()
	await frames(3)
	ok(hud.rail.is_open(), "点空地不关抽屉")
	hud.close_rail()
	ok(hud.find_child("CommandCard", true, false).is_visible_in_tree(), "关闭抽屉立即恢复底栏入口")


## 在暂停菜单查完整操作说明。
func test_pause_menu_has_the_full_key_hints() -> void:
	var game = await _open_game()
	var hud = game.hud
	var full: String = hud.help_text()
	ok(full.contains("Alt+左键") and full.contains("Alt+右键") and full.contains("空格 回到英雄") \
		and full.contains("Esc 菜单"), "完整的按键提示有三行的内容")
	eq(hud.pause_menu.help_text(), full, "暂停菜单里的是同一份")
	hud.toggle_pause()
	await frames(2)
	var labels: Array = hud.pause_menu.find_children("Help", "Label", true, false)
	eq(labels.size(), 1, "暂停菜单里有一块按键提示")
	if labels.size() == 1:
		eq(String((labels[0] as Label).text), full, "暂停菜单里画出来的就是完整的三行")
	hud.toggle_pause()


func test_band_height_matches_the_camera() -> void:
	var game = await _open_game()
	eq(UITheme.HUD_HEIGHT, game.camera.bottom_ui_px, "底栏高度等于镜头留出的高度")
	eq(game.camera.view_rect().end.y, 592.0, "1280×720 下战场底边位于 y592")


## 以前常驻在右上的三个标签没有了
func test_ally_resource_labels_are_gone() -> void:
	var game = await _open_game()
	eq(game.hud.get("resource_label"), null, "没有 resource_label")
	eq(game.hud.get("resource_delta_label"), null, "没有 resource_delta_label（队友资源的 +N 闪现）")
	eq(game.hud.get("team_label"), null, "没有 team_label")
