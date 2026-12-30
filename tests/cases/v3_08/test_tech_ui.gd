extends "res://tests/support/test_case.gd"
## V3-08 第二块（队友科技界面）：待选行左半边的「友军升级待选 ×N」入口和抽屉里的三张卡。
##   清掉据点后入口亮起、文字带数量、钉在待选行的左半；按一下开抽屉，三张卡的标签是类别、
##   右下写着花费、不用滚动放得下；抽屉开着不挡世界输入、不门控；选走一张抽屉关、卡入账、
##   "友军"详情看得到；Esc 先关抽屉、不出暂停菜单；三次待选选完第一张接着显示第二组。

const TEST_SAVE := "user://test_v3_08_tech_ui_save.json"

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


func _camp_of(id: String):
	for camp in World.camps:
		if is_instance_valid(camp) and camp.camp_instance_id == id:
			return camp
	return null


## 英雄走到营地里把守卫全杀掉（清营奖励走真的清营流程）
func _clear_camp(camp, game) -> void:
	game.hero.teleport_to(camp.global_position)
	await frames(2)
	for guard in camp.guards.duplicate():
		guard.take_damage(10000.0, game.hero, "spell", true)
	await frames(2)


# ---------------------------------------------------------------------------
# 入口按钮和抽屉里的三张卡
# ---------------------------------------------------------------------------

## 清掉教学第一营：入口可见、文字「友军升级待选 ×1」、钉在待选行左半（右下指令区，x 952–1106、y 582–614，
## V3-22 起在底栏里）；
## 按一下抽屉打开，标题"选一项队友升级"、小标题是营地名，三张卡的标签是类别、
## 右下是 cost_text，三张卡和页脚不用滚动放得下；抽屉开着 is_world_input_blocked 仍是假
func test_pending_button_and_drawer_cards() -> void:
	var game = await _open_game()
	var hud = game.hud
	var button: Button = hud.ally_pending_button
	ok(button != null and is_instance_valid(button), "hud 有 ally_pending_button")
	eq(button.visible, false, "开局没有待选，入口隐藏")
	var camp = _camp_of("tutorial_scouts")
	ok(camp != null, "教学关有第一营")
	if camp == null:
		return
	await _clear_camp(camp, game)
	eq(game.ally_techs.pending_count(), 1, "清掉第一营有一次待选")
	eq(button.visible, true, "入口可见")
	eq(String(button.text), "友军升级待选 ×1", "文字带数量")
	var rect: Rect2 = button.get_global_rect()
	var viewport_rect: Rect2 = game.get_viewport().get_visible_rect()
	var hero_rect: Rect2 = (hud.find_child("HeroPanel", true, false) as Control).get_global_rect()
	ok(rect.position.y >= game.camera.view_rect().end.y and viewport_rect.encloses(rect), "入口在底栏内")
	ok(not rect.intersects(hero_rect), "入口不盖英雄面板")
	button.pressed.emit()
	await frames(3)
	ok(hud.rail.is_open() and hud.rail.visible, "按一下入口，抽屉打开")
	eq(String((hud.rail.get_node("Panel/Box/Header/TitleRow/Titles/TitleLabel") as Label).text), "选一项队友升级", "标题")
	eq(String((hud.rail.get_node("Panel/Box/Header/TitleRow/Titles/SubtitleLabel") as Label).text), "豺狼人斥候营", "小标题是营地名")
	var body: Node = hud.rail.get_node("Panel/Box/BodyScroll/BodyBox")
	eq(body.get_child_count(), 3, "抽屉里三张卡")
	var options: Array = game.ally_techs.first_pending()["options"]
	for i in 3:
		var card: Button = body.get_child(i)
		var tech: Dictionary = DataRegistry.get_ally_tech(String(options[i]))
		var category := String(tech["category"])
		var expected_tag := String(DataRegistry.ally_tech_rules["category_names"][category])
		var tag_label: Label = card.get_node("CardContent/CardHead/CardTagLabel")
		ok(String(tag_label.text).begins_with(expected_tag),
			"第 %d 张的标签是类别（%s）" % [i + 1, tag_label.text])
		var cost: Label = card.get_node("CardContent/CardCostLabel")
		eq(String(cost.text), game.ally_techs.cost_text(String(options[i])), "第 %d 张右下是花费行" % (i + 1))
		if category == "reinforce" or category == "supply":
			ok(String(cost.text).contains("不花钱"), "援军、补给写不花钱：%s" % String(cost.text))
		else:
			ok(String(cost.text).begins_with("队友要花"), "投资型写队友要花：%s" % String(cost.text))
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
	ok(not hud.is_world_input_blocked(), "抽屉不是弹窗：世界输入不被门控")
	eq(String((hud.rail.get_node("Panel/Box/Header/FooterRow/ProgressLabel") as Label).text), "还剩 1 次", "页脚进度")


## 选走一张：抽屉关了、卡入账、"友军"详情看得到、入口藏起来
func test_choose_closes_drawer_and_records() -> void:
	var game = await _open_game()
	var hud = game.hud
	await _clear_camp(_camp_of("tutorial_scouts"), game)
	await frames(2)
	hud.ally_pending_button.pressed.emit()
	await frames(3)
	var options: Array = game.ally_techs.first_pending()["options"]
	var chosen := String(options[0])
	(hud.rail.get_node("Panel/Box/BodyScroll/BodyBox").get_child(0) as Button).pressed.emit()
	await frames(2)
	ok(not hud.rail.is_open(), "选完一张，抽屉关了")
	eq(game.ally_techs.owned_techs(), [chosen] as Array[String], "选的卡入账")
	eq(hud.ally_pending_button.visible, false, "没有待选了，入口藏起来")
	var found := false
	for row in game.get_ally_bonus_rows():
		if String(row.get("source_id", "")) == "tech:%s" % chosen:
			found = true
	ok(found, "友军详情里看得到拿到的科技（tech:%s）" % chosen)


## Esc 先关抽屉、不出暂停菜单；再按一下才是暂停菜单
func test_escape_closes_drawer_without_pause() -> void:
	var game = await _open_game()
	var hud = game.hud
	await _clear_camp(_camp_of("tutorial_scouts"), game)
	await frames(2)
	hud.ally_pending_button.pressed.emit()
	await frames(3)
	ok(hud.rail.is_open(), "抽屉开着")
	var esc := InputEventAction.new()
	esc.action = "pause"
	esc.pressed = true
	tree.root.push_input(esc)
	await frames(1)
	ok(not hud.rail.is_open() and not tree.paused, "Esc 只收抽屉，不出暂停菜单")
	tree.root.push_input(esc)
	await frames(1)
	ok(tree.paused, "第二下 Esc 才是暂停菜单")
	tree.paused = false
	hud.toggle_pause()
	await frames(1)
	ok(not hud.is_paused(), "收尾：暂停菜单关掉")


# ---------------------------------------------------------------------------
# 抽屉不挡世界
# ---------------------------------------------------------------------------

## 抽屉开着时右键点地图（避开抽屉的矩形），英雄照走
func test_drawer_does_not_block_world_click() -> void:
	var game = await _open_game()
	var hud = game.hud
	await _clear_camp(_camp_of("tutorial_scouts"), game)
	await frames(2)
	hud.ally_pending_button.pressed.emit()
	await frames(3)
	ok(hud.rail.is_open(), "抽屉开着")
	ok(not hud.is_world_input_blocked(), "世界输入不被门控")
	# 右键点地面：英雄照走（挑一个在屏内、不在抽屉和界面面板上、能走到点）。
	# V4-03 起按镜头中心挑，不按英雄：地图放大以后教学关的斥候营离出生点一千多像素，
	# 英雄是被挪过去清营的，镜头还停在出生点，按英雄挑会挑到屏幕外面
	var canvas: Transform2D = game.get_viewport().get_canvas_transform()
	var drawer_rect: Rect2 = hud.rail.get_global_rect()
	var hero_panel: Rect2 = (hud.find_child("HeroPanel", true, false) as Control).get_global_rect()
	var map_frame: Rect2 = (hud.find_child("MapFrame", true, false) as Control).get_global_rect()
	var target_world := Vector2.ZERO
	for offset in [Vector2(0, -160), Vector2(120, -60), Vector2(-120, -60), Vector2(220, 60), Vector2(60, 120)]:
		var world: Vector2 = game.camera.get_screen_center_position() + offset
		if not PathGrid.rect.has_point(world):
			continue
		if PathGrid.find_path(game.hero.global_position, world, true).is_empty():
			continue
		var screen: Vector2 = canvas * world
		var view: Rect2 = game.camera.view_rect()
		if not view.has_point(screen) or drawer_rect.has_point(screen) \
				or hero_panel.has_point(screen) or map_frame.has_point(screen):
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


# ---------------------------------------------------------------------------
# 三次待选
# ---------------------------------------------------------------------------

## 清掉三个营地后有三次待选、入口 ×3；选完第一组的一张，抽屉不关、
## 接着显示第二组（页脚「还剩 2 次」），小标题换成第二个营地
func test_three_camps_show_next_group() -> void:
	var game = await _open_game()
	var hud = game.hud
	await _clear_camp(_camp_of("tutorial_scouts"), game)
	await _clear_camp(_camp_of("tutorial_shop"), game)
	await _clear_camp(_camp_of("tutorial_ogres"), game)
	await frames(2)
	eq(game.ally_techs.pending_count(), 3, "三个营地三次待选")
	eq(String(hud.ally_pending_button.text), "友军升级待选 ×3", "入口文字 ×3")
	hud.ally_pending_button.pressed.emit()
	await frames(3)
	var first_subtitle := String((hud.rail.get_node("Panel/Box/Header/TitleRow/Titles/SubtitleLabel") as Label).text)
	var body: Node = hud.rail.get_node("Panel/Box/BodyScroll/BodyBox")
	(body.get_child(0) as Button).pressed.emit()
	await frames(2)
	ok(hud.rail.is_open(), "还有待选：抽屉不关")
	eq(String((hud.rail.get_node("Panel/Box/Header/FooterRow/ProgressLabel") as Label).text), "还剩 2 次", "页脚进度是还剩 2 次")
	# 抽屉里换成了第二组
	var second_cards: Array = game.ally_techs.first_pending()["options"]
	var shown: Array = []
	for child in body.get_children():
		shown.append(String((child as Button).name).trim_prefix("ChoiceCard_"))
	eq(shown, second_cards, "抽屉里显示的是第二组")
	var second_subtitle := String((hud.rail.get_node("Panel/Box/Header/TitleRow/Titles/SubtitleLabel") as Label).text)
	ok(second_subtitle != first_subtitle, "小标题换成了第二个营地（%s → %s）" % [first_subtitle, second_subtitle])
