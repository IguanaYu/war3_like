extends "res://tests/support/test_case.gd"
## V4-07 第三块验收：界面。规格：docs/plans/v4/07_中立建筑升级.md 第 2、4 节。
##   抽屉标题带等级（“英雄商店 · 1 级 · 金币 N”，悬停提示写着还差多少升下一级），标题没有被截；
##   清掉的中立建筑查看卡写着“威名 1 级：…”和“营地旗帜：…”，没清的没有这两行。
## setup、_open_game()、清营照 v4_06/test_potion_shop.gd 原样抄（教学关，存档指到测试文件）。

const TEST_SAVE := "user://test_v4_07_ui_save.json"

var game_inst = null
var _save_path: String


func setup() -> void:
	World.reset()
	PathGrid.setup(Rect2(0, 0, 2560, 1920))
	World.rng.seed = 29
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()


func teardown() -> void:
	super.teardown()
	tree.paused = false
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
	tree.root.get_node("Tuning").reset_all()
	tree.root.get_node("DataRegistry").reload_all()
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


func _camp_of(instance_id: String):
	for camp in World.camps:
		if is_instance_valid(camp) and String(camp.camp_instance_id) == instance_id:
			return camp
	return null


## 替英雄清掉一座营地（照 v4_06 的写法：圈内步兵结算）
func _clear_camp(instance_id: String) -> void:
	var camp = _camp_of(instance_id)
	ok(camp != null, "教学关有 %s" % instance_id)
	if camp == null:
		return
	var killer = World.spawn_unit("hu_footman", game_inst.ally_player(), camp.global_position + Vector2(60, 0))
	await frames(2)
	for g in camp.guards.duplicate():
		g.take_damage(99999.0, killer, "spell", true)
	await frames(2)


## 从真正的商店入口打开一次，保持打开直到升级，检查玩家看到的标题和商品行。
func test_drawer_title_shows_level() -> void:
	var game = await _open_game()
	await _clear_camp("tutorial_shop")
	game.wallet.gold = 30
	game.hud.open_rail("hero_shop")
	await frames(3)
	var rail = game.hud.rail
	var title: Label = rail.get_node("Panel/Box/Header/TitleRow/Titles/TitleLabel")
	var rows: GridContainer = rail.get_node("Panel/Box/BodyScroll/BodyBox")
	eq(title.text, "英雄商店 · 1 级 · 金币 30", "标题是店名 · 等级 · 金币")
	ok(title.tooltip_text.contains("再 115 升 2 级"), "悬停提示写着还差多少")
	ok(title.mouse_filter != Control.MOUSE_FILTER_IGNORE, "标题接收悬停事件")
	var width := title.get_theme_font("font").get_string_size(title.text, HORIZONTAL_ALIGNMENT_LEFT,
		-1, title.get_theme_font_size("font_size")).x
	ok(width <= title.size.x + 0.5, "标题没有被截（要 %.0f 像素，有 %.0f）" % [width, title.size.x])
	ok(not rows.has_node("Row_buy_speed_boots"), "1 级没卖速度之靴")
	# 只停主场景的定时刷新，确保升级信号本身就能驱动货架。
	game.set_process(false)
	await _clear_camp("tutorial_west")
	game.set_process(true)
	eq(game.shops.neutral_level(), 2, "清掉两座到 2 级")
	eq(title.text, "英雄商店 · 2 级 · 金币 %d" % game.wallet.gold, "升级自动更新标题")
	ok(rows.has_node("Row_buy_speed_boots"), "不用关店重开就能买功能装备")
	var buy_path := "Row_buy_speed_boots/RowAction_buy_speed_boots"
	if rows.has_node(buy_path):
		ok(rows.get_node(buy_path).disabled, "升到 2 级但余额不足，速度之靴还买不了")
	await _clear_camp("tutorial_road")
	await frames(16)
	eq(title.text, "英雄商店 · 2 级 · 金币 %d" % game.wallet.gold, "后续清营的金币也同步")
	ok(rows.has_node(buy_path) and not rows.get_node(buy_path).disabled, "清营后付得起，按钮可点")
	ok(title.tooltip_text.contains("再 192 升 3 级"), "清营没升级时也会刷新进度")
	GameClock.now = 61.0
	await frames(16)
	ok(title.tooltip_text.contains("再 172 升 3 级"), "时间经验也会更新进度")
	game.hud.close_rail()
	rail.show_choices({"title": "选一张", "cards": []})
	eq(title.tooltip_text, "", "三选一不沿用商店的提示")
	rail.close()


## 升级不会把打开的三选一切回商店。
func test_level_up_preserves_choices() -> void:
	var game = await _open_game()
	await _clear_camp("tutorial_shop")
	game.hud.open_rail("hero_shop")
	game.hud.close_rail()
	game.hud.rail.show_choices({"title": "选一张", "cards": []})
	await _clear_camp("tutorial_west")
	await frames(16)
	var title: Label = game.hud.rail.get_node("Panel/Box/Header/TitleRow/Titles/TitleLabel")
	eq(title.text, "选一张", "升级不会顶走三选一")


## 查看卡：清掉的商店营写着“威名 1 级：过渡装备”和“营地旗帜：群体传送可以落在它这儿”；
## 没清的 tutorial_ogres 没有这两行
func test_inspect_card_shows_neutral_level() -> void:
	var game = await _open_game()
	await _clear_camp("tutorial_shop")
	var panel = game.hud.inspect_panel
	var shop = _camp_of("tutorial_shop")
	game.hero_command._inspect_at(shop.global_position)
	ok(panel.visible, "点到商店营可以查看")
	var text: String = panel._body.text
	ok(text.get_slice("\n", 0).contains("威名 1 级"), "首行可以直接看到威名")
	ok(text.get_slice("\n", 1).contains("营地旗帜"), "第二行看得到旗帜说明")
	var flag := shop.get_node_or_null("Flag") as Node2D
	ok(flag != null and flag.z_index > shop.get_node("Prop").z_index, "旗帜在屋顶上面")
	ok(flag != null and flag.z_index + shop.z_index < 0, "旗帜在单位下面")
	ok(text.contains("威名 1 级：过渡装备"), "清掉的商店营写着威名等级和货：%s" % text)
	ok(text.contains("营地旗帜：群体传送可以落在它这儿"), "写着营地旗帜那行")
	var uncleared: String = panel._describe_camp(_camp_of("tutorial_ogres"))
	ok(not uncleared.contains("威名 1 级"), "没清的营地不写威名行")
	ok(not uncleared.contains("营地旗帜："), "没清的营地不写旗帜行")
