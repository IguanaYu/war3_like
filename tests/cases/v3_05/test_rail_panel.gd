extends "res://tests/support/test_case.gd"
## V3-05 第三块（抽屉面板）：三选一卡片、商店页签和行、打开 / 关闭的流程
## （不挡世界输入、Esc 先关抽屉、队列里的战报关掉以后接着播）、抽屉的位置、
## 清掉商店以后点商店行能打开抽屉。

const RailPanelScript := preload("res://scripts/ui/rail_panel.gd")
const UITheme := preload("res://scripts/ui/ui_theme.gd")

const TEST_SAVE := "user://test_v3_05_panel_save.json"

var game_inst = null
var rail_inst = null               # 三选一用例单独建的 RailPanel
var _save_path: String
var _choices: Array = []           # 收到的 choice_made
var _laters: int = 0
var _actions: Array = []           # 收到的 action_requested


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
	_choices = []
	_laters = 0
	_actions = []


func teardown() -> void:
	super.teardown()
	tree.paused = false
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
	if rail_inst != null and is_instance_valid(rail_inst):
		rail_inst.free()
	World.reset()
	SaveData.file_path = _save_path
	SaveData.load_data()


func _open_game():
	game_inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game_inst.level_key = "tutorial"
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
	for camp in World.camps:
		if is_instance_valid(camp) and String(camp.camp_instance_id) == "tutorial_shop":
			await _clear_camp(camp)
			return
	fail("找不到教学关的英雄商店营")


## 量一个控件的全局矩形，四边误差不超过 0.5
func _check_rect(control: Control, left: float, top: float, right: float, bottom: float, label: String) -> void:
	var rect: Rect2 = control.get_global_rect()
	near(rect.position.x, left, 0.5, "%s 左边在 %d" % [label, int(left)])
	near(rect.position.y, top, 0.5, "%s 顶边在 %d" % [label, int(top)])
	near(rect.end.x, right, 0.5, "%s 右边在 %d" % [label, int(right)])
	near(rect.end.y, bottom, 0.5, "%s 底边在 %d" % [label, int(bottom)])


## 一份三张卡的三选一请求（第二张是灰的）
func _choices_request() -> Dictionary:
	return {
		"title": "英雄升到了 3 级",
		"subtitle": "选一张技能卡",
		"cards": [
			{"id": "a", "name": "冰霜新星", "tag": "技能", "tag_color": UITheme.COLOR_ALLY,
				"desc": "冻结身边的敌人两秒", "cost_text": "30 金", "disabled": false, "disabled_reason": ""},
			{"id": "b", "name": "暴风雪", "tag": "技能", "tag_color": UITheme.COLOR_GOLD,
				"desc": "一片区域持续落雪", "cost_text": "45 金", "disabled": true, "disabled_reason": "等级不够"},
			{"id": "c", "name": "召唤水人", "tag": "技能", "tag_color": UITheme.COLOR_TEXT,
				"desc": "召一个水元素帮忙", "cost_text": "", "disabled": false, "disabled_reason": ""},
		],
		"later_text": "稍后再选",
		"later_enabled": true,
		"progress": "1 / 2",
	}


# ---------------------------------------------------------------------------
# 抽屉：三选一
# ---------------------------------------------------------------------------

## show_choices：可见；三张卡的文字、标签、右侧价钱都对；按第一张发 choice_made("a")；
## 灰卡按了没反应；「稍后再选」发 later_requested；close() 之后不可见、再调不报错
func test_choices_cards_and_signals() -> void:
	rail_inst = RailPanelScript.new()
	rail_inst.name = "RailPanel"
	tree.root.add_child(rail_inst)
	listen(rail_inst.choice_made, func(id: String) -> void: _choices.append(id))
	listen(rail_inst.later_requested, func() -> void: _laters += 1)
	await frames(2)
	rail_inst.show_choices(_choices_request())
	await frames(2)
	ok(rail_inst.visible and rail_inst.is_open(), "show_choices 之后抽屉可见")
	var title: Label = rail_inst.get_node("Panel/Box/TitleRow/Titles/TitleLabel")
	eq(String(title.text), "英雄升到了 3 级", "标题行是请求里的标题")
	var body: Node = rail_inst.get_node("Panel/Box/BodyScroll/BodyBox")
	eq(body.get_child_count(), 3, "正文里三张卡")
	# 第一张卡的文字：左边「类别 · 名称」，右边价钱
	var card_a: Button = body.get_node("ChoiceCard_a")
	eq(String((card_a.get_node("CardContent/CardHead/CardTagLabel") as Label).text), "技能 · 冰霜新星", "第一张卡是「技能 · 冰霜新星」")
	eq(String((card_a.get_node("CardContent/CardHead/CardCostLabel") as Label).text), "30 金", "第一张卡右侧的价钱")
	eq(String((card_a.get_node("CardContent/CardDescLabel") as Label).text), "冻结身边的敌人两秒", "第一张卡的说明")
	eq(card_a.disabled, false, "第一张卡能按")
	# 灰卡：按钮灰掉、提示原因、按了没反应
	var card_b: Button = body.get_node("ChoiceCard_b")
	eq(card_b.disabled, true, "第二张卡是灰的")
	eq(String(card_b.tooltip_text), "等级不够", "灰卡提示原因")
	card_b.pressed.emit()
	eq(_choices.size(), 0, "灰卡按了没发 choice_made")
	# 按第一张发 choice_made("a")
	card_a.pressed.emit()
	eq(_choices, ["a"], "按第一张发 choice_made(\"a\")")
	# 页脚：进度 + 稍后再选
	var progress: Label = rail_inst.get_node("Panel/Box/FooterRow/ProgressLabel")
	eq(String(progress.text), "1 / 2", "页脚左边是进度")
	var later: Button = rail_inst.get_node("Panel/Box/FooterRow/LaterButton")
	eq(String(later.text), "稍后再选", "页脚右边是稍后再选")
	later.pressed.emit()
	eq(_laters, 1, "稍后再选发 later_requested")
	# 关掉：不可见；再关一次不报错
	rail_inst.close()
	ok(not rail_inst.visible and not rail_inst.is_open(), "close() 之后不可见")
	rail_inst.close()
	ok(not rail_inst.visible, "重复 close() 不报错")


## later_enabled 为假时「稍后再选」灰掉；subtitle 缺省时不留空行
func test_choices_later_disabled_and_subtitle() -> void:
	rail_inst = RailPanelScript.new()
	tree.root.add_child(rail_inst)
	await frames(2)
	var request := _choices_request()
	request["later_enabled"] = false
	request.erase("subtitle")
	rail_inst.show_choices(request)
	await frames(2)
	var later: Button = rail_inst.get_node("Panel/Box/FooterRow/LaterButton")
	eq(later.disabled, true, "later_enabled 为假：稍后再选灰掉")
	var subtitle: Label = rail_inst.get_node("Panel/Box/TitleRow/Titles/SubtitleLabel")
	eq(subtitle.visible, false, "没有小标题就不显示那一行")


# ---------------------------------------------------------------------------
# 抽屉：商店
# ---------------------------------------------------------------------------

## 清掉教学关的英雄商店以后 show_shop：标题里有金币；页签能切换；
## 「买」页的行数和货架一致；灰行的按钮 disabled（钱不够时）；点「买」发 action_requested("buy", "amulet")
func test_shop_pages_and_rows() -> void:
	var game = await _open_game()
	await _clear_shop()
	var hud = game.hud
	var rail: RailPanel = hud.rail
	listen(rail.action_requested, func(tab: String, id: String) -> void: _actions.append([tab, id]))
	# 钱不够：力量护符那一行是灰的
	game.wallet.gold = 10
	var request: Dictionary = game.shops.hero_shop_request()
	rail.show_shop(request)
	await frames(2)
	ok(rail.visible and rail.is_open(), "show_shop 之后抽屉可见")
	var title: Label = rail.get_node("Panel/Box/TitleRow/Titles/TitleLabel")
	ok(String(title.text).contains("金币"), "标题里有金币（%s）" % title.text)
	ok(String(title.text).contains("英雄商店"), "标题里有商店名")
	var body: Node = rail.get_node("Panel/Box/BodyScroll/BodyBox")
	eq(body.get_child_count(), request["rows"]["buy"].size(), "「买」页的行数和货架一致（%d）" % request["rows"]["buy"].size())
	var amulet_button: Button = body.get_node("Row_buy_amulet/RowAction_buy_amulet")
	eq(amulet_button.disabled, true, "钱不够：力量护符的按钮灰掉")
	eq(String(amulet_button.tooltip_text), "金币不够", "提示金币不够")
	amulet_button.pressed.emit()
	eq(_actions, [], "灰行按了没发 action_requested")
	eq(int(game.wallet.gold), 10, "钱不够：钱包没变")
	# 钱够以后点「买」：发 action_requested("buy", "amulet")，hud 走 shops.buy 真的买到
	game.wallet.gold = 200
	rail.show_shop(game.shops.hero_shop_request())
	await frames(2)
	amulet_button = body.get_node("Row_buy_amulet/RowAction_buy_amulet")
	eq(amulet_button.disabled, false, "刷新以后钱够：按钮能点了")
	amulet_button.pressed.emit()
	eq(_actions, [["buy", "amulet"]], "点「买」发 action_requested(\"buy\", \"amulet\")")
	await frames(2)
	ok(game.hero.items.has_item("amulet"), "点「买」真的买到了")
	eq(int(game.wallet.gold), 140, "金币少了 60")
	# 切到卖页：刚买的力量护符在 0 号格；页脚文字还在
	var sell_tab: Button = rail.get_node("Panel/Box/FooterRow/Tab_sell")
	sell_tab.pressed.emit()
	await frames(2)
	eq(body.get_child_count(), 1, "卖页有一行（刚买的护符）")
	var footer: Label = rail.get_node("Panel/Box/FooterRow/FooterLabel")
	eq(String(footer.text), "卖装备拿回六成", "页脚右边是那句话")
	# 切回买页：行回来了
	var buy_tab: Button = rail.get_node("Panel/Box/FooterRow/Tab_buy")
	buy_tab.pressed.emit()
	await frames(2)
	eq(body.get_child_count(), request["rows"]["buy"].size(), "切回买页行数恢复")


## 抽屉开着再 show_shop（买东西之后的刷新）：保持当前页签，金币数字跟着变
func test_shop_refresh_keeps_tab() -> void:
	var game = await _open_game()
	await _clear_shop()
	var rail: RailPanel = game.hud.rail
	var hero = game.hero
	hero.items.add("amulet")
	game.wallet.gold = 200
	rail.show_shop(game.shops.hero_shop_request())
	await frames(2)
	rail.get_node("Panel/Box/FooterRow/Tab_sell").pressed.emit()
	await frames(2)
	# 刷新：金币变了、还在卖页、卖页多了一行
	game.wallet.gold = 260
	rail.show_shop(game.shops.hero_shop_request())
	await frames(2)
	var body: Node = rail.get_node("Panel/Box/BodyScroll/BodyBox")
	eq(body.get_child_count(), 1, "刷新以后还在卖页（一格货）")
	var row: Control = body.get_node("Row_sell_0")
	eq(String((row.get_node("RowInfo/RowTitleLabel") as Label).text), "力量护符", "卖页第一行是力量护符（卖行没有档位标签）")
	eq(String((row.get_node("RowPriceLabel") as Label).text), "+30 金", "卖价文字 +30 金")
	eq((row.get_node("RowPriceLabel") as Label).get_theme_color("font_color"), UITheme.COLOR_GOOD, "卖页价钱是绿字")
	var title: Label = rail.get_node("Panel/Box/TitleRow/Titles/TitleLabel")
	ok(String(title.text).contains("260"), "标题里的金币刷新成 %s" % title.text)


# ---------------------------------------------------------------------------
# 抽屉的流程
# ---------------------------------------------------------------------------

## 开教学关清掉商店：open_rail("shop") 以后抽屉开着、战报卡和查看卡都看不见；
## is_world_input_blocked 仍为假，右键点地面英雄照走；Esc 关抽屉、不出暂停菜单；
## 抽屉开着时排队的战报，关掉以后接着播
func test_drawer_flow_does_not_block_world() -> void:
	var game = await _open_game()
	var hud = game.hud
	var root: Control = hud.get_node("Root")
	var rail: RailPanel = hud.rail
	await _clear_shop()
	# 先让查看卡和战报卡出现，再开抽屉：两块都要被收起来
	var camp = null
	for entry in World.camps:
		if is_instance_valid(entry) and String(entry.camp_instance_id) == "tutorial_scouts":
			camp = entry
	ok(camp != null, "教学关有第一营可查看")
	if camp == null:
		return
	game.hero_command.inspect_target(camp)
	var inspect: Control = root.get_node("InspectPanel")
	ok(await wait_until(func() -> bool: return inspect.visible, 30), "查看卡显示了")
	EventBus.battle_feedback.emit({
		"kind": "camp_capture",
		"title": "已占领豺狼人营地",
		"source_id": "camp:test",
		"world_pos": Vector2(640, 520),
		"lines": [
			{"audience": "hero", "label": "清营经验", "before": 0.0, "after": 120.0, "delta": 120.0, "unit": "点"},
		],
	})
	var card: Control = root.get_node("BattleFeedback/FeedbackCard")
	ok(await wait_until(func() -> bool: return card.visible, 30), "战报卡上台了")
	# 开抽屉
	hud.open_rail("shop")
	await frames(2)
	ok(rail.is_open(), "open_rail(\"shop\") 以后抽屉开着")
	ok(not card.visible, "战报卡被收起来了")
	ok(not inspect.visible, "查看卡被收起来了")
	ok(not hud.is_world_input_blocked(), "抽屉不是弹窗：世界输入不被门控")
	# 右键点地面：英雄照走（挑一个在屏内、不在抽屉上、能走到点）
	var canvas: Transform2D = game.get_viewport().get_canvas_transform()
	var drawer_rect: Rect2 = rail.get_global_rect()
	var target_world := Vector2.ZERO
	var target_screen := Vector2.ZERO
	for offset in [Vector2(-300, -100), Vector2(-350, 40), Vector2(-260, -200), Vector2(-380, -60), Vector2(-300, 80)]:
		var world: Vector2 = game.hero.global_position + offset
		if not PathGrid.rect.has_point(world):
			continue
		if PathGrid.find_path(game.hero.global_position, world, true).is_empty():
			continue
		var screen: Vector2 = canvas * world
		var view: Rect2 = Rect2(Vector2.ZERO, game.get_viewport().get_visible_rect().size)
		if not view.has_point(screen) or drawer_rect.has_point(screen):
			continue
		target_world = world
		target_screen = screen
		break
	ok(target_world != Vector2.ZERO, "找到了一个可用的右键落点")
	if target_world != Vector2.ZERO:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_RIGHT
		click.pressed = true
		click.position = target_screen
		tree.root.push_input(click)
		await frames(2)
		ok(not game.hero.move_path.is_empty(), "抽屉开着：右键点地面英雄有了移动路径")
	# 抽屉开着时发两张战报：只排队不上台
	var queue_before: int = hud.battle_feedback.queue_count()
	for i in 2:
		EventBus.battle_feedback.emit({
			"kind": "camp_capture",
			"title": "测试战报 %d" % i,
			"source_id": "camp:queue_test:%d" % i,
			"world_pos": Vector2(640, 520),
			"lines": [
				{"audience": "hero", "label": "清营经验", "before": 0.0, "after": 10.0, "delta": 10.0, "unit": "点"},
			],
		})
	await frames(2)
	ok(hud.battle_feedback.queue_count() - queue_before >= 2, "两张战报进了队列")
	ok(not card.visible, "抽屉开着：战报卡不上台")
	# Esc：关抽屉、不出暂停菜单；关掉以后队列里的卡接着播
	var esc := InputEventAction.new()
	esc.action = "pause"
	esc.pressed = true
	tree.root.push_input(esc)
	await frames(2)
	ok(not rail.is_open(), "Esc 关掉了抽屉")
	ok(not hud.is_paused() and not tree.paused, "Esc 关抽屉不弹暂停菜单")
	ok(await wait_until(func() -> bool: return card.visible, 30), "关掉抽屉以后队列里的战报卡接着播")


## 已经分出胜负就不开抽屉；关卡结束抽屉自动收掉
func test_drawer_closes_at_level_end() -> void:
	var game = await _open_game()
	var hud = game.hud
	await _clear_shop()
	hud.open_rail("shop")
	await frames(2)
	ok(hud.rail.is_open(), "抽屉开着")
	game._end("victory")
	await frames(2)
	ok(not hud.rail.is_open() and not hud.rail.visible, "分出胜负：抽屉收掉了")
	hud.open_rail("shop")
	await frames(2)
	ok(not hud.rail.is_open(), "已经分出胜负：open_rail 不理")


# ---------------------------------------------------------------------------
# 位置（补 RailPanel 那一条；V3-22 起贴着底栏往上弹）
# ---------------------------------------------------------------------------

## 抽屉打开时占 x 944–1272、y 132–544 这一整块（V3-22 以前在右上，y 232–644）：底边贴着底栏的顶边。
## 宽 328 不是 352：英雄面板在 1280 宽下是 x 283–940，再宽会压住面板右上角 20 像素
## （第 4 个技能按钮被截掉一截），所以窄 24，和查看卡、详情面板对齐（见 UITheme.CONSOLE 的 width）
func test_rail_position() -> void:
	var game = await _open_game()
	await _clear_shop()
	game.hud.open_rail("shop")
	await frames(5)      # 布局要过几帧才稳定
	_check_rect(game.hud.rail, 944.0, 132.0, 1272.0, 544.0, "抽屉")
	# 不压英雄面板：面板的右边缘在抽屉左边以外
	var panel: Control = game.hud.get_node("Root/HeroPanel")
	var rail_rect: Rect2 = game.hud.rail.get_global_rect()
	var panel_rect: Rect2 = panel.get_global_rect()
	ok(panel_rect.end.x <= rail_rect.position.x, "抽屉不压英雄面板（面板右边 %.0f，抽屉左边 %.0f）" % [panel_rect.end.x, rail_rect.position.x])


# ---------------------------------------------------------------------------
# 商店行（补「点一下抽屉打开」）
# ---------------------------------------------------------------------------

## 没清商店：按钮是灰的，按了不开抽屉；清掉以后按一下 ShopButton_hero_shop，抽屉打开
func test_shop_button_opens_drawer() -> void:
	var game = await _open_game()
	var hud = game.hud
	var hero_button: Button = hud.get_node("Root/ConsoleRight/ConsolePanel/ConsoleBody/CommandCard/ShopRow/ShopButton_hero_shop")
	await frames(2)
	eq(hero_button.disabled, true, "没清商店：按钮是灰的")
	hero_button.pressed.emit()
	await frames(2)
	ok(not hud.rail.is_open(), "没清商店：按了不开抽屉")
	await _clear_shop()
	await frames(2)
	hero_button.pressed.emit()
	await frames(2)
	ok(hud.rail.is_open(), "清掉商店以后按一下，抽屉打开")
	ok(hud.rail.visible, "抽屉可见")
