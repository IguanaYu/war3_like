extends "res://tests/support/test_case.gd"
## V3-22 验收（底部指令区）：右下指令区的各行都在镜头留出的底栏里；平时右上角是空的；
## 信息行只有时间和营地数字；「友军」面板里有队友的资源、军队、营地连类型；战报是左上的几行字；
## 抽屉、查看卡、详情面板贴着底栏，窗口变高时跟着底栏走；三个叠在同一列里，同一时间只开一个；
## 完整的按键提示在暂停菜单里；队友资源的闪现没了。
## 存档目录和功勋存档都指到测试目录，不碰玩家的真存档。

const UITheme := preload("res://scripts/ui/ui_theme.gd")

const TEST_SAVE := "user://test_v3_22_console_save.json"
## 平时右上角这一块不该有任何可见控件：x 944–1272、y 0–544
const TOP_RIGHT := Rect2(944.0, 0.0, 336.0, 544.0)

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


## 量一个控件的全局矩形，四边误差不超过 0.5
func _check_rect(control: Control, left: float, top: float, right: float, bottom: float, label: String) -> void:
	var rect: Rect2 = control.get_global_rect()
	near(rect.position.x, left, 0.5, "%s 左边在 %d" % [label, int(left)])
	near(rect.position.y, top, 0.5, "%s 顶边在 %d" % [label, int(top)])
	near(rect.end.x, right, 0.5, "%s 右边在 %d" % [label, int(right)])
	near(rect.end.y, bottom, 0.5, "%s 底边在 %d" % [label, int(bottom)])


func _root() -> Control:
	return game_inst.hud.get_node("Root")


## node 下面看得见的控件（只看一层），BattleFeedback 自己是铺满全屏的空壳，要看它的子控件
func _visible_controls(node: Node) -> Array:
	var out := []
	for child in node.get_children():
		if child is Control and child.visible:
			if child.name == "BattleFeedback":
				out.append_array(_visible_controls(child))
			else:
				out.append(child)
	return out


# ---------------------------------------------------------------------------
# 指令区
# ---------------------------------------------------------------------------

## 右下指令区（连底板）x 944–1272、y 554–712，里面从上到下：信息行、待选行、商店行、详情按钮行、按键提示，
## 都在底板内沿 x 952–1264 上，整块在镜头留出的底栏（y 544 起）里
func test_command_card_rows_are_in_the_bottom_band() -> void:
	var game = await _open_game()
	var body := "ConsoleRight/ConsolePanel/ConsoleBody/CommandCard"
	var root := _root()
	await frames(5)      # 布局要过几帧才稳定
	_check_rect(root.get_node("ConsoleRight/ConsolePanel"), 944.0, 554.0, 1272.0, 712.0, "指令区的底板")
	_check_rect(root.get_node(body + "/InfoLine"), 952.0, 558.0, 1264.0, 578.0, "信息行")
	_check_rect(root.get_node(body + "/PendingRow"), 952.0, 582.0, 1264.0, 614.0, "待选行")
	_check_rect(root.get_node(body + "/ShopRow"), 952.0, 618.0, 1264.0, 650.0, "商店行")
	_check_rect(root.get_node(body + "/InfoRow/BattleToolbar"), 952.0, 654.0, 1264.0, 686.0, "详情按钮行")
	_check_rect(root.get_node(body + "/Help"), 952.0, 690.0, 1264.0, 708.0, "按键提示")
	# 两个待选入口各占待选行的一半（平时没有待选的东西，是隐藏的，位置照样排好）
	_check_rect(root.get_node(body + "/PendingRow/AllyPendingButton"), 952.0, 582.0, 1106.0, 614.0, "队友待选入口")
	_check_rect(root.get_node("ConsoleRight/ConsolePanel/ConsoleBody/HeroPendingButton"), 1110.0, 582.0, 1264.0, 614.0, "英雄待选入口")
	# 不压英雄面板：面板的右边缘在指令区左边以外
	var panel_rect: Rect2 = root.get_node("HeroPanel").get_global_rect()
	ok(panel_rect.end.x <= 944.0, "指令区不压英雄面板（面板右边 %.0f）" % panel_rect.end.x)


## 开局过几帧，HUD 上没有任何看得见的控件伸进右上角那一块
func test_top_right_is_empty_in_steady_state() -> void:
	var game = await _open_game()
	await frames(30)
	ok(_root().get_node_or_null("TopRight") == null, "右上的文字块没有了")
	var offenders := []
	for control in _visible_controls(_root()):
		var rect: Rect2 = control.get_global_rect()
		if rect.intersects(TOP_RIGHT):
			offenders.append("%s %s" % [control.name, str(rect)])
	eq(offenders, [], "右上角 x 944–1272、y 0–544 里没有看得见的控件")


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
	for row in _root().get_node("BattleFeedback/FeedbackDetail").find_children("*", "Label", true, false):
		texts.append(String(row.text))
	# 队友的钱一直在变（它会花钱造东西），所以只查行的开头，不查具体的数
	ok(texts.any(func(t: String) -> bool: return t.contains("资源：金 ")),
		"「友军」面板里画出了资源那一行：%s" % str(texts))
	ok(texts.any(func(t: String) -> bool: return t.contains("营地：已清 1 / 16（普通 1）")),
		"「友军」面板里画出了营地那一行：%s" % str(texts))


# ---------------------------------------------------------------------------
# 战报消息
# ---------------------------------------------------------------------------

## 战报是左上的几行字：x 8–408、y 240 起，没有底板（是个 VBoxContainer），不拦鼠标，3.6 秒后消失
func test_battle_message_is_text_at_top_left() -> void:
	var game = await _open_game()
	var card: Control = _root().get_node("BattleFeedback/FeedbackCard")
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
	var rect: Rect2 = card.get_global_rect()
	near(rect.position.x, 8.0, 0.5, "消息左边在 8")
	near(rect.position.y, 240.0, 0.5, "消息顶边在 240（预警框下面）")
	near(rect.end.x, 408.0, 0.5, "消息右边在 408")
	ok(card is VBoxContainer, "没有底板：是一列文字")
	for child in card.get_children():
		ok(child is Label, "消息里只有文字（%s）" % child.get_class())
	eq(card.mouse_filter, Control.MOUSE_FILTER_IGNORE, "消息不拦鼠标")
	eq((card.get_child(0) as Label).text, "已占领豺狼人营地", "标题")
	ok((card.get_child(1) as Label).text.contains("清营经验"), "正文：%s" % (card.get_child(1) as Label).text)
	eq((card.get_child(1) as Label).max_lines_visible, 6, "正文最多显示 6 行")
	ok(not rect.intersects(TOP_RIGHT), "消息不在右上角")
	ok(await wait_until(func() -> bool: return not card.visible, 300), "3.6 秒以后消失")


# ---------------------------------------------------------------------------
# 弹出面板
# ---------------------------------------------------------------------------

## 抽屉、查看卡、详情面板的底边都在 y 544（底栏的顶边），左右是 x 944–1272；
## 窗口换成 1024×768（逻辑高度 960）以后底边都在 y 784，跟着底栏走。
## 三个面板同一时间只开一个（下一个用例），所以一个一个量
func test_panels_sit_on_the_bottom_band() -> void:
	var game = await _open_game()
	var hud = game.hud
	var camp = _camp_of("std_near")
	ok(camp != null, "标准关有 std_near")
	if camp == null:
		return
	await _clear_camp(camp)
	hud.open_rail("ally_techs")
	await frames(8)
	ok(hud.rail.is_open() and hud.rail.visible, "抽屉开着")
	_check_rect(hud.rail, 944.0, 132.0, 1272.0, 544.0, "抽屉")
	hud.battle_feedback._open_detail("hero")
	await frames(8)
	_check_rect(_root().get_node("BattleFeedback/FeedbackDetail"), 944.0, 384.0, 1272.0, 544.0, "详情面板")
	game.hero_command.inspect_target(_camp_of("std_merc"))
	await frames(8)
	var inspect: Control = _root().get_node("InspectPanel")
	ok(inspect.visible, "查看卡显示了")
	_check_rect(inspect, 944.0, 300.0, 1272.0, 544.0, "查看卡")
	# 窗口变高：底栏整体下移 240，面板和指令区都跟着走
	tree.root.size = Vector2i(1024, 768)
	await frames(8)
	eq(tree.root.get_visible_rect().size, Vector2(1280.0, 960.0), "1024×768 的窗口逻辑高度是 960")
	_check_rect(_root().get_node("ConsoleRight/ConsolePanel"), 944.0, 794.0, 1272.0, 952.0, "变高以后的指令区")
	_check_rect(inspect, 944.0, 540.0, 1272.0, 784.0, "变高以后的查看卡")
	hud.battle_feedback._open_detail("hero")
	await frames(8)
	_check_rect(_root().get_node("BattleFeedback/FeedbackDetail"), 944.0, 624.0, 1272.0, 784.0, "变高以后的详情面板")
	hud.battle_feedback.close_detail()
	hud.open_rail("ally_techs")
	await frames(8)
	_check_rect(hud.rail, 944.0, 372.0, 1272.0, 784.0, "变高以后的抽屉")
	hud.close_rail()


## 详情和查看卡占同一块地方：开详情会收掉查看；查看一个对象会关掉详情
func test_detail_and_inspect_hide_each_other() -> void:
	var game = await _open_game()
	var hud = game.hud
	var inspect: Control = _root().get_node("InspectPanel")
	var detail: Control = _root().get_node("BattleFeedback/FeedbackDetail")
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
	var inspect: Control = _root().get_node("InspectPanel")
	var detail: Control = _root().get_node("BattleFeedback/FeedbackDetail")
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


## 指令区最下面只有一行；完整的三行在暂停菜单里
func test_pause_menu_has_the_full_key_hints() -> void:
	var game = await _open_game()
	var hud = game.hud
	var short: Label = _root().get_node("ConsoleRight/ConsolePanel/ConsoleBody/CommandCard/Help")
	ok(not short.text.contains("\n"), "指令区的按键提示只有一行：%s" % short.text)
	ok(short.text.contains("右键移动") and short.text.contains("QWER") and short.text.contains("Esc 菜单"),
		"一行里有最常用的几个键：%s" % short.text)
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
	eq(UITheme.CONSOLE.band_height, game.camera.bottom_ui_px, "坐标表里的底栏高等于镜头留出的高度")
	eq(float(UITheme.CONSOLE.band_height), 176.0, "底栏高 176：y 544–720")


## 以前常驻在右上的三个标签没有了
func test_ally_resource_labels_are_gone() -> void:
	var game = await _open_game()
	eq(game.hud.get("resource_label"), null, "没有 resource_label")
	eq(game.hud.get("resource_delta_label"), null, "没有 resource_delta_label（队友资源的 +N 闪现）")
	eq(game.hud.get("team_label"), null, "没有 team_label")
