extends "res://tests/support/test_case.gd"
## V3-06 第三块（技能卡界面）：待选行右半边的「英雄技能待选 ×N」入口和抽屉里的三张卡。
##   学技能后入口亮起、文字带数量、钉在待选行的右半；按一下开抽屉，三张卡的标签和颜色
##   是稀有度、不用滚动放得下；选走一张抽屉关、卡记进已拿；「稍后再选」关抽屉待选还在，
##   再按入口还是那三张；两次待选选完第一张接着显示第二组；抽屉开着不挡世界输入。

const TEST_SAVE := "user://test_v3_06_card_ui_save.json"

var game_inst = null
var _save_path: String


func setup() -> void:
	World.reset()
	PathGrid.setup(Rect2(0, 0, 2560, 1920))
	World.rng.seed = 46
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


func _open_game():
	game_inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game_inst.level_key = "tutorial"
	game_inst.round_seed_override = 46
	tree.root.add_child(game_inst)
	await frames(3)
	return game_inst


## 一个卡片的稀有度
func _rarity(card_key: String) -> String:
	return String(DataRegistry.get_skill_upgrade(card_key)["rarity"])


# ---------------------------------------------------------------------------
# 入口按钮和抽屉里的三张卡
# ---------------------------------------------------------------------------

## 开教学关让英雄学一次暴风雪：入口可见、文字「英雄技能待选 ×1」、钉在待选行右半
## （右下指令区，x 1110–1264、y 582–614；V3-22 起在底栏里）；按一下抽屉打开，三张卡的标签是稀有度、颜色和表里一致、
## 1 级没有金卡；三张卡和页脚不用滚动就放得下
func test_pending_button_and_drawer_cards() -> void:
	var game = await _open_game()
	var hud = game.hud
	var button: Button = hud.hero_pending_button
	ok(button != null and is_instance_valid(button), "hud 有 hero_pending_button")
	eq(button.visible, false, "开局没有待选，入口隐藏")
	game.hero.skill_points += 1
	ok(game.hero.learn_skill(0), "学一次暴风雪")
	await frames(2)
	eq(game.skill_upgrades.pending_count(), 1, "学完有一次待选")
	eq(button.visible, true, "入口可见")
	eq(String(button.text), "英雄技能待选 ×1", "文字带数量")
	var rect: Rect2 = button.get_global_rect()
	var viewport_rect: Rect2 = game.get_viewport().get_visible_rect()
	var hero_rect: Rect2 = (hud.find_child("HeroPanel", true, false) as Control).get_global_rect()
	ok(rect.position.y >= game.camera.view_rect().end.y and viewport_rect.encloses(rect), "入口在底栏内")
	ok(not rect.intersects(hero_rect), "入口不盖英雄面板")
	# 按一下：抽屉打开
	button.pressed.emit()
	await frames(3)
	ok(hud.rail.is_open() and hud.rail.visible, "按一下入口，抽屉打开")
	var request: Dictionary = game.skill_upgrades.request_for(game.skill_upgrades.first_pending())
	eq(String((hud.rail.get_node("Panel/Box/Header/TitleRow/Titles/TitleLabel") as Label).text), "选一张卡", "标题")
	eq(String((hud.rail.get_node("Panel/Box/Header/TitleRow/Titles/SubtitleLabel") as Label).text), "暴风雪", "小标题是技能名")
	var body: Node = hud.rail.get_node("Panel/Box/BodyScroll/BodyBox")
	eq(body.get_child_count(), 3, "抽屉里三张卡")
	var cards: Array = game.skill_upgrades.first_pending()["cards"]
	for i in 3:
		var card: Button = body.get_child(i)
		var card_key := String(cards[i])
		var rarity := _rarity(card_key)
		var rarity_def: Dictionary = DataRegistry.skill_upgrade_rules["rarities"][rarity]
		var tag_label: Label = card.get_node("CardContent/CardHead/CardTagLabel")
		ok(String(tag_label.text).begins_with(String(rarity_def["name_cn"])),
			"第 %d 张的标签是稀有度（%s）" % [i + 1, tag_label.text])
		eq(tag_label.get_theme_color("font_color"), Color(String(rarity_def["color"])),
			"第 %d 张的颜色和 rarities 的 color 一致" % (i + 1))
		ok(rarity != "gold", "教学关 1 级学第一下：没有金卡（%s）" % card_key)
		eq(card.disabled, false, "第 %d 张能按" % (i + 1))
	# 三张卡不用滚动就放得下，进度和稍后再选也位于抽屉内。
	var scroll: ScrollContainer = hud.rail.get_node("Panel/Box/BodyScroll")
	var v_bar: ScrollBar = scroll.get_v_scroll_bar()
	ok(v_bar.page >= v_bar.max_value, "三张卡放得下，不用滚动（内容 %.0f，窗口 %.0f）" % [v_bar.max_value, v_bar.page])
	var rail_rect: Rect2 = hud.rail.get_global_rect()
	var actions_rect: Rect2 = (hud.rail.get_node("Panel/Box/Header/FooterRow") as Control).get_global_rect()
	ok(rail_rect.encloses(actions_rect), "待选按钮在抽屉内")
	ok(rail_rect.position.y >= game.camera.view_rect().end.y and viewport_rect.encloses(rail_rect), "抽屉在底栏内")
	ok(not rail_rect.intersects(hero_rect), "抽屉不盖英雄面板")


## 选走一张：抽屉关了、卡记进已拿、入口藏起来
func test_take_closes_drawer_and_grants_card() -> void:
	var game = await _open_game()
	var hud = game.hud
	game.hero.skill_points += 1
	ok(game.hero.learn_skill(0), "学一次暴风雪")
	await frames(2)
	hud.hero_pending_button.pressed.emit()
	await frames(2)
	var cards: Array = game.skill_upgrades.first_pending()["cards"]
	var chosen := String(cards[0])
	(hud.rail.get_node("Panel/Box/BodyScroll/BodyBox").get_child(0) as Button).pressed.emit()
	await frames(2)
	ok(not hud.rail.is_open(), "选完一张，抽屉关了")
	ok(game.skill_upgrades.has_card(chosen), "选的卡记进已拿：%s" % chosen)
	eq(hud.hero_pending_button.visible, false, "没有待选了，入口藏起来")


## 「稍后再选」：抽屉关了、待选还在、入口还亮着；再按一下入口，抽屉重新打开还是那三张
func test_later_keeps_pending_and_reopens_same_cards() -> void:
	var game = await _open_game()
	var hud = game.hud
	game.hero.skill_points += 1
	ok(game.hero.learn_skill(0), "学一次暴风雪")
	await frames(2)
	hud.hero_pending_button.pressed.emit()
	await frames(2)
	var cards: Array = game.skill_upgrades.first_pending()["cards"]
	var later: Button = hud.rail.get_node("Panel/Box/Header/FooterRow/LaterButton")
	eq(String(later.text), "稍后再选", "页脚右边是稍后再选")
	later.pressed.emit()
	await frames(2)
	ok(not hud.rail.is_open(), "稍后再选：抽屉关了")
	eq(game.skill_upgrades.pending_count(), 1, "待选还在")
	eq(hud.hero_pending_button.visible, true, "入口还亮着")
	eq(String(hud.hero_pending_button.text), "英雄技能待选 ×1", "入口文字不变")
	# 再按一下：重新打开，还是那三张
	hud.hero_pending_button.pressed.emit()
	await frames(2)
	ok(hud.rail.is_open(), "再按入口，抽屉重新打开")
	var again: Array = []
	var body: Node = hud.rail.get_node("Panel/Box/BodyScroll/BodyBox")
	for child in body.get_children():
		again.append(String((child as Button).name).trim_prefix("ChoiceCard_"))
	eq(again, cards, "还是抽到的那三张")


# ---------------------------------------------------------------------------
# 两次待选
# ---------------------------------------------------------------------------

## 两次待选：选走第一组的一张以后抽屉不关、接着显示第二组，页脚「还剩 1 次」；
## 再选一张，抽屉关
func test_two_pendings_show_next_group() -> void:
	var game = await _open_game()
	var hud = game.hud
	game.hero.skill_points += 2
	ok(game.hero.learn_skill(0), "学暴风雪第 1 级")
	game.hero.level = 3
	ok(game.hero.learn_skill(0), "3 级升暴风雪第 2 级")
	await frames(2)
	eq(game.skill_upgrades.pending_count(), 2, "两次待选")
	eq(String(hud.hero_pending_button.text), "英雄技能待选 ×2", "入口文字 ×2")
	hud.hero_pending_button.pressed.emit()
	await frames(3)
	var first_cards: Array = game.skill_upgrades.first_pending()["cards"]
	(hud.rail.get_node("Panel/Box/BodyScroll/BodyBox").get_child(0) as Button).pressed.emit()
	await frames(2)
	ok(hud.rail.is_open(), "还有待选：抽屉不关")
	eq(String((hud.rail.get_node("Panel/Box/Header/FooterRow/ProgressLabel") as Label).text), "还剩 1 次", "页脚进度是还剩 1 次")
	# 抽屉里换成了第二组
	var second_cards: Array = game.skill_upgrades.first_pending()["cards"]
	var shown: Array = []
	var body: Node = hud.rail.get_node("Panel/Box/BodyScroll/BodyBox")
	for child in body.get_children():
		shown.append(String((child as Button).name).trim_prefix("ChoiceCard_"))
	eq(shown, second_cards, "抽屉里显示的是第二组")
	ok(game.skill_upgrades.has_card(String(first_cards[0])), "第一组选走的那张已入账")
	# 已经拿过的卡在后面的待选里再出现时要灰掉、写明原因（同一个技能的两组待选是选走之前抽的，
	# 可能都有它；一张卡一局只能拿一次）。把第二组的第一张直接算拿到，再看给抽屉的数据和抽屉里的按钮
	var granted: bool = game.skill_upgrades.grant(String(second_cards[0]))
	var request: Dictionary = game.skill_upgrades.request_for(game.skill_upgrades.first_pending())
	var row: Dictionary = {}
	for entry in request["cards"]:
		if String(entry["id"]) == String(second_cards[0]):
			row = entry
	ok(bool(row.get("disabled", false)), "已拿过的卡在待选里是灰的：%s" % second_cards[0])
	eq(String(row.get("disabled_reason", "")), "已拥有", "灰的原因写的是已拥有")
	hud.open_rail("hero_cards")
	await frames(3)
	var grey: Button = body.get_child(0) as Button
	ok(grey.disabled, "抽屉里这张卡的按钮是灰的")
	eq(String(grey.tooltip_text), "已拥有", "鼠标放上去提示已拥有")
	grey.pressed.emit()
	await frames(2)
	ok(hud.rail.is_open(), "按灰卡没反应：抽屉还开着")
	eq(game.skill_upgrades.pending_count(), 1, "按灰卡没反应：待选没少")
	# 第二组里可能有第一组作废又抽到的卡（两次抽都发生在选走之前）：
	# 这里和玩家一样选一张还没拿过的
	var chosen2 := ""
	for key in second_cards:
		if not game.skill_upgrades.has_card(String(key)):
			chosen2 = String(key)
			break
	ok(chosen2 != "", "第二组里有一张还没拿过的卡")
	if chosen2 != "":
		var index2: int = second_cards.find(chosen2)
		(body.get_child(index2) as Button).pressed.emit()
		await frames(2)
		ok(not hud.rail.is_open(), "选完第二张，抽屉关了")
		eq(game.skill_upgrades.pending_count(), 0, "待选清空")
		eq(game.skill_upgrades.owned_cards().size(), 2 + (1 if granted else 0), "拿了的卡数对得上")
		ok(game.skill_upgrades.has_card(chosen2), "第二组选的那张也入账：%s" % chosen2)


# ---------------------------------------------------------------------------
# 不挡世界输入
# ---------------------------------------------------------------------------

## 抽屉开着时右键点地图（避开抽屉的矩形），英雄照走
func test_drawer_does_not_block_world_click() -> void:
	var game = await _open_game()
	var hud = game.hud
	game.hero.skill_points += 1
	ok(game.hero.learn_skill(0), "学一次暴风雪")
	await frames(2)
	hud.hero_pending_button.pressed.emit()
	await frames(3)
	ok(hud.rail.is_open(), "抽屉开着")
	ok(not hud.is_world_input_blocked(), "抽屉不是弹窗：世界输入不被门控")
	# 右键点地面：英雄照走（挑一个在屏内、不在抽屉上、能走到点）
	var canvas: Transform2D = game.get_viewport().get_canvas_transform()
	var drawer_rect: Rect2 = hud.rail.get_global_rect()
	var target_world := Vector2.ZERO
	for offset in [Vector2(-300, -100), Vector2(-350, 40), Vector2(-260, -200), Vector2(-380, -60), Vector2(-300, 80)]:
		var world: Vector2 = game.hero.global_position + offset
		if not PathGrid.rect.has_point(world):
			continue
		if PathGrid.find_path(game.hero.global_position, world, true).is_empty():
			continue
		var screen: Vector2 = canvas * world
		var view: Rect2 = game.camera.view_rect()
		if not view.has_point(screen) or drawer_rect.has_point(screen):
			continue
		target_world = world
		break
	ok(target_world != Vector2.ZERO, "找到了一个可用的右键落点")
	if target_world != Vector2.ZERO:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_RIGHT
		click.pressed = true
		click.position = canvas * target_world
		tree.root.push_input(click)
		await frames(2)
		ok(not game.hero.move_path.is_empty(), "抽屉开着：右键点地面英雄有了移动路径")
