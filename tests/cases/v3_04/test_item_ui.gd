extends "res://tests/support/test_case.gd"
## V3-04 第四块：物品栏界面。英雄面板第二行金币右边 6 个物品格（格号 0 到 5 顺序对）、
## 一开局全是"空"、放进装备后显示 short 字和悬停提示、按下把说明发到左上角提示行、
## 取走以后回到"空"且后面的格子不往前挪、面板还是原来的位置和大小。
## 小地图上的金黄掉落点无头模式截不了图，用截图确认（v3_04_drop / v3_04_bag），不在这里断言。

const TEST_SAVE := "user://test_v3_04_ui_save.json"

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


func _open_game():
	game_inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game_inst.level_key = "tutorial"
	game_inst.round_seed_override = 7
	tree.root.add_child(game_inst)
	await frames(3)
	return game_inst


# ---------------------------------------------------------------------------
# 布局
# ---------------------------------------------------------------------------

## ItemRow 里金币后面是 6 个物品格（格号 0 到 5 顺序对），开局 6 格都是"空"、没有提示；
## 面板还是 x 283–940、y 572–712（第二行比第一行窄，面板没有被撑大）
func test_layout_and_empty_slots() -> void:
	var game = await _open_game()
	var hud = game.hud
	var panel: Control = hud.get_node("Root/HeroPanel")
	var row: Control = panel.get_node("Rows/ItemRow")
	await frames(5)      # 布局要过几帧才稳定
	# 顺序：WalletLabel、WalletDeltaLabel 之后依序 ItemSlot_0 到 ItemSlot_5
	var names: Array = []
	for child in row.get_children():
		names.append(String(child.name))
	var expected: Array = ["WalletLabel", "WalletDeltaLabel"]
	for i in 6:
		expected.append("ItemSlot_%d" % i)
	eq(names, expected, "ItemRow 里金币后面是 6 个物品格，顺序 0 到 5")
	for i in 6:
		var slot: Button = row.get_node("ItemSlot_%d" % i)
		eq(String(slot.text), "空", "第 %d 格开局是空" % i)
		eq(String(slot.tooltip_text), "", "第 %d 格开局没有提示" % i)
		eq(slot.custom_minimum_size, Vector2(40.0, 40.0), "第 %d 格是 40×40" % i)
	# 面板的位置和大小不变
	var rect: Rect2 = panel.get_global_rect()
	near(rect.position.x, 283.0, 0.5, "英雄面板左边在 283")
	near(rect.end.x, 940.0, 0.5, "英雄面板右边在 940")
	near(rect.position.y, 572.0, 0.5, "英雄面板顶在 572")
	near(rect.end.y, 712.0, 0.5, "英雄面板底在 712")
	# 第二行的格子都在面板内容里，没有越出右边
	var row_rect: Rect2 = row.get_global_rect()
	var last: Rect2 = (row.get_node("ItemSlot_5") as Control).get_global_rect()
	ok(last.end.x <= rect.end.x - 8.0, "最后一格没越出面板右边（格尾 %.1f，面板右缘 %.1f）" % [last.end.x, rect.end.x])
	ok(row_rect.size.x <= rect.size.x, "第二行没有把面板撑宽（行宽 %.1f，面板宽 %.1f）" % [row_rect.size.x, rect.size.x])
	print("    第二行内容宽度 %.1f（金币 150 + 6×40 + 间隙，第一行最宽 641）"
		% (last.end.x - row_rect.position.x))


# ---------------------------------------------------------------------------
# 放进、按下
# ---------------------------------------------------------------------------

## 放一件力量护符：第一格显示"力"、提示含名字；再放速度之靴和冰霜法杖到第二、三格；
## 按下有东西的格子把"名称：说明"发到左上角提示行（带英雄位置），空格子按下什么都不做
func test_slots_show_items_and_press() -> void:
	var game = await _open_game()
	var hud = game.hud
	var hero = game.hero
	var panel: Control = hud.get_node("Root/HeroPanel")
	var slot0: Button = panel.get_node("Rows/ItemRow/ItemSlot_0")
	var slot1: Button = panel.get_node("Rows/ItemRow/ItemSlot_1")
	var slot2: Button = panel.get_node("Rows/ItemRow/ItemSlot_2")
	var slot5: Button = panel.get_node("Rows/ItemRow/ItemSlot_5")
	ok(hero.items.add("amulet"), "英雄拿到了力量护符")
	hud.refresh()
	eq(String(slot0.text), "力", "第一格显示'力'")
	eq(String(slot0.tooltip_text), "力量护符\n力量 +6", "第一格的提示是名称加说明")
	for i in range(1, 6):
		eq(String((panel.get_node("Rows/ItemRow/ItemSlot_%d" % i) as Button).text), "空", "第 %d 格还是空" % i)
	# 再放两件到第二、三格
	ok(hero.items.add("speed_boots"), "英雄拿到了速度之靴")
	ok(hero.items.add("frost_staff"), "英雄拿到了冰霜法杖")
	hud.refresh()
	eq(String(slot1.text), "速", "第二格显示'速'")
	eq(String(slot2.text), "冰", "第三格显示'冰'")
	# 按下第一格：左上角提示行收到"名称：说明"，带英雄位置
	var alerts: Array = []
	listen(EventBus.alert, func(msg: String, pos: Vector2) -> void: alerts.append([msg, pos]))
	slot0.pressed.emit()
	eq(alerts.size(), 1, "按下有东西的格子发了一次提示")
	if alerts.size() == 1:
		eq(String(alerts[0][0]), "力量护符：力量 +6", "提示是'名称：说明'")
		near((alerts[0][1] as Vector2).distance_to(hero.global_position), 0.0, 0.5, "提示带英雄位置")
	# 空格子按下什么都不做
	slot5.pressed.emit()
	eq(alerts.size(), 1, "空格子按下没有提示")


# ---------------------------------------------------------------------------
# 取走
# ---------------------------------------------------------------------------

## 取走第一格：它回到"空"、提示清掉；后面的格子留在原位不往前挪（取走哪格就空哪格）
func test_remove_restores_empty_slot() -> void:
	var game = await _open_game()
	var hud = game.hud
	var hero = game.hero
	var panel: Control = hud.get_node("Root/HeroPanel")
	for key in ["amulet", "speed_boots", "frost_staff"]:
		ok(hero.items.add(key), "放进一件：%s" % key)
	hud.refresh()
	eq(String((panel.get_node("Rows/ItemRow/ItemSlot_0") as Button).text), "力", "放好以后第一格是'力'")
	# 取走第一格
	eq(String(hero.items.remove_at(0)), "amulet", "取走第一格拿到力量护符")
	hud.refresh()
	var slot0: Button = panel.get_node("Rows/ItemRow/ItemSlot_0")
	eq(String(slot0.text), "空", "第一格回到'空'")
	eq(String(slot0.tooltip_text), "", "第一格的提示清掉了")
	eq(String((panel.get_node("Rows/ItemRow/ItemSlot_1") as Button).text), "速", "第二格还在原位")
	eq(String((panel.get_node("Rows/ItemRow/ItemSlot_2") as Button).text), "冰", "第三格还在原位")
	eq(hero.items.used(), 2, "物品栏里剩两件")
