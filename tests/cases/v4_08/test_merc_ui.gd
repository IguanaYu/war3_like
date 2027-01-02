extends "res://tests/support/test_case.gd"
## V4-08 验收 E1：界面。规格：docs/plans/v4/08_雇佣兵刷新.md 第 5、7 节。
##   1280×720 打开雇佣兵抽屉，金币和等级不变直到换批：倒计时连续、按钮可点、自动更新货物，
##   只走秒数时不重建按钮；最长兵名和按钮不截断；查看卡写现货；切店、Esc、三选一不被抢占；
##   买不起时有数量、禁用“买”、悬停写金币不够；失败提示区分已经换批 / 本批售罄 / 金币不够。

const TEST_SAVE := "user://test_v4_08_ui_save.json"

var game_inst = null
var _save_path := ""
var _alerts: Array = []


func setup() -> void:
	World.reset()
	GameClock.reset()
	PathGrid.setup(Rect2(0, 0, 2560, 1920))
	World.rng.seed = 29
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()
	_alerts = []
	listen(EventBus.alert, func(message: String, _world_pos: Vector2) -> void:
		_alerts.append(message))


func teardown() -> void:
	super.teardown()
	tree.paused = false
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
	tree.root.get_node("Tuning").reset_all()
	tree.root.get_node("DataRegistry").reload_all()
	World.reset()
	GameClock.reset()
	SaveData.file_path = _save_path
	SaveData.load_data()


func _open_game(level_key: String = "standard"):
	game_inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game_inst.level_key = level_key
	game_inst.round_seed_override = 20270102
	tree.root.add_child(game_inst)
	await frames(3)
	return game_inst


func _camp_of(instance_id: String):
	for camp in World.camps:
		if is_instance_valid(camp) and String(camp.camp_instance_id) == instance_id:
			return camp
	return null


func _clear_camp(camp) -> void:
	ok(camp != null, "找到了营地")
	if camp == null:
		return
	var killer = World.spawn_unit("hu_footman", game_inst.ally_player(), camp.global_position + Vector2(60, 0))
	await frames(2)
	for guard in camp.guards.duplicate():
		if is_instance_valid(guard):
			guard.take_damage(99999.0, killer, "spell", true)
	await frames(2)
	ok(bool(camp.is_captured), "营地清掉了（%s）" % String(camp.camp_instance_id))


## 当前商店库存改成指定两行（测试构造）
func _force_stock(shops, key_a: String, left_a: int, key_b: String, left_b: int, batch: int) -> void:
	shops._merc_batch = batch
	shops._merc_rows = [{"key": key_a, "left": left_a}, {"key": key_b, "left": left_b}]
	shops._merc_next_at = GameClock.now + 60.0


func _row_of(request: Dictionary, id: String) -> Dictionary:
	for row in request["rows"]["buy"]:
		if String(row.get("id", "")) == id:
			return row
	return {}


func _row_by_key(request: Dictionary, key: String) -> Dictionary:
	for row in request["rows"]["buy"]:
		if String(row.get("key", "")) == key:
			return row
	return {}


func _body_of(rail: Node) -> Node:
	return rail.get_node("Panel/Box/BodyScroll/BodyBox")


func _title_of(rail: Node) -> Label:
	return rail.get_node("Panel/Box/Header/TitleRow/Titles/TitleLabel")


func _footer_of(rail: Node) -> Label:
	return rail.get_node("Panel/Box/Header/FooterRow/FooterLabel")


## 点抽屉里某一行右边的按钮（按当前节点名找），等界面刷新
func _click_action(hud, row_id: String) -> void:
	var body := _body_of(hud.rail)
	var row: Node = body.get_node_or_null("Row_buy_%s" % row_id)
	ok(row != null, "抽屉里有行 Row_buy_%s" % row_id)
	if row == null:
		return
	var button: Button = row.get_node_or_null("RowAction_buy_%s" % row_id)
	ok(button != null, "行 %s 有按钮" % row_id)
	if button == null:
		return
	button.pressed.emit()
	await frames(3)


func _last_alert() -> String:
	if _alerts.is_empty():
		return ""
	return String(_alerts[_alerts.size() - 1])


func _buy_alerts() -> Array:
	var result: Array = []
	for message in _alerts:
		if String(message).begins_with("没买成："):
			result.append(String(message))
	return result


# ---------------------------------------------------------------------------
# E1：倒计时、购买、售罄、金币和等级不变时自动换批
# ---------------------------------------------------------------------------

func test_e1_countdown_buy_sold_out_and_auto_refresh() -> void:
	var game = await _open_game()
	var hud = game.hud
	var shops = game.shops
	await _clear_camp(_camp_of("std_merc"))
	game.wallet.gold = 1000
	var level_before: int = shops.neutral_level()
	eq(level_before, 1, "标准关只清雇佣兵营地是威名 1 级")
	hud.open_rail("mercenary")
	await frames(2)
	ok(hud.rail.is_open() and hud.rail.visible, "雇佣兵抽屉开着")
	eq(String(hud._rail_shop), "mercenary", "_rail_shop 是 mercenary")
	var title := _title_of(hud.rail)
	var footer := _footer_of(hud.rail)
	var body := _body_of(hud.rail)
	eq(title.text, "雇佣兵营地 · 1 级 · 金币 1000", "标题是店名 · 等级 · 金币")
	ok(title.tooltip_text.contains("再 ") and title.tooltip_text.contains("升 2 级"), "标题悬停写着还差多少升级")
	ok(footer.text.begins_with("换批 "), "页脚显示换批倒计时：%s" % footer.text)
	eq(footer.tooltip_text, "每次买一名，立刻到队友主堡，不占人口", "页脚悬停说明")
	var request: Dictionary = shops.mercenary_request()
	eq(int(request["batch"]), 1, "开门首批是第 1 批")
	var rows: Array = request["rows"]["buy"]
	eq(rows.size(), 2, "这一批两种现货")
	if rows.size() != 2:
		return
	eq(body.get_child_count(), 2, "抽屉两列各一件")
	var first: Dictionary = rows[0]
	var first_id := String(first["id"])
	ok(first_id == "merc_1_%s" % String(first["key"]), "行 id 是 merc_1_<商品key>：%s" % first_id)
	var row_node: Node = body.get_child(0)
	eq(String(row_node.name), "Row_buy_%s" % first_id, "第一行节点名和请求一致")
	var title_label: Label = row_node.get_node("RowInfo/RowTitleLabel")
	var desc_label: Label = row_node.get_node("RowInfo/RowDescLabel")
	var price_label: Label = row_node.get_node("RowPriceLabel")
	var action: Button = row_node.get_node("RowAction_buy_%s" % first_id)
	eq(title_label.text, String(first["name"]), "行标题是兵名")
	eq(desc_label.text, String(first["desc"]), "行说明写着剩几名和介绍：%s" % desc_label.text)
	ok(desc_label.text.begins_with("剩 %d 名" % int(first["left"])), "行说明优先写剩余量")
	eq(price_label.text, String(first["price_text"]), "行价格写实际单价")
	eq(action.text, "买", "有货按钮写买")
	eq(action.disabled, false, "金币足够时按钮可点")
	eq(String(rows[1]["price_text"]), "%d 金" % int(String(rows[1]["price_text"]).trim_suffix(" 金")), "价格文字是整数金")
	# 只走过去 1 秒：只换页脚倒计时，不拆按钮
	var old_footer: String = footer.text
	var old_row: Node = row_node
	var old_action: Button = action
	GameClock.now += 1.0
	await frames(20)
	footer = _footer_of(hud.rail)
	ok(footer.text != old_footer and footer.text.begins_with("换批 "), "倒计时连续走秒：%s -> %s" % [old_footer, footer.text])
	ok(is_instance_valid(old_row) and body.get_child_count() == 2 and body.get_child(0) == old_row,
		"只走秒数时行节点不重建")
	ok(is_instance_valid(old_action) and is_same(old_action, action), "只走秒数时按钮实例不变")
	# 点第一行买一名
	var gold_before: int = game.wallet.gold
	await _click_action(hud, first_id)
	var price_first := int(String(first["price_text"]).trim_suffix(" 金"))
	eq(game.wallet.gold, gold_before - price_first, "点第一行扣了实际单价 %d" % price_first)
	ok(hud.rail.is_open(), "买完抽屉还开着")
	eq(String(hud._rail_shop), "mercenary", "买完还是雇佣兵抽屉")
	eq(title.text, "雇佣兵营地 · 1 级 · 金币 %d" % game.wallet.gold, "买兵后标题同步余额")
	request = shops.mercenary_request()
	var first_after: Dictionary = _row_of(request, first_id)
	eq(int(first_after["left"]), int(first["left"]) - 1, "库存只减一")
	# 把第一行买空：最后一名售罄，按钮置灰写“售罄”，说明写“本批售罄”，行留在原位
	var guard := 0
	while int(_row_of(shops.mercenary_request(), first_id).get("left", 0)) > 0 and guard < 10:
		guard += 1
		await _click_action(hud, first_id)
	request = shops.mercenary_request()
	first_after = _row_of(request, first_id)
	eq(int(first_after["left"]), 0, "第一行卖光了")
	eq(String(first_after["action_label"]), "售罄", "售罄行按钮写售罄")
	eq(bool(first_after["disabled"]), true, "售罄行灰着")
	eq(String(first_after["desc"]), "本批售罄", "售罄行说明写本批售罄")
	eq(int(first_after["left"]), 0, "售罄行余量 0")
	body = _body_of(hud.rail)
	eq(body.get_child_count(), 2, "售罄行仍在原位，还是两行")
	var sold_node: Node = body.get_node_or_null("Row_buy_%s" % first_id)
	ok(sold_node != null, "售罄行节点还在原位")
	var sold_action: Button = sold_node.get_node("RowAction_buy_%s" % first_id)
	eq(sold_action.text, "售罄", "售罄行按钮文字")
	eq(sold_action.disabled, true, "售罄行按钮点不了")
	eq(sold_action.tooltip_text, "本批售罄", "售罄行按钮悬停写本批售罄")
	var other_id := String(rows[1]["id"])
	var other_row := _row_of(request, other_id)
	eq(String(other_row["action_label"]), "买", "另一行还有货，按钮写买")
	ok(int(other_row["left"]) >= 1, "另一行余量不变")
	# 记下此刻：金币、等级、当前批号、另一行余量
	var gold_hold: int = game.wallet.gold
	var level_hold: int = shops.neutral_level()
	var batch_before: int = int(request["batch"])
	var other_left_before: int = int(other_row["left"])
	var deadline: float = shops._merc_next_at
	# 金币和等级都不动，把时钟拨到换批点
	GameClock.now = deadline
	await frames(20)
	ok(hud.rail.is_open(), "换批后抽屉还开着")
	eq(String(hud._rail_shop), "mercenary", "换批后仍是雇佣兵抽屉")
	eq(game.wallet.gold, gold_hold, "换批不扣钱")
	eq(shops.neutral_level(), level_hold, "换批不改等级")
	eq(title.text, "雇佣兵营地 · 1 级 · 金币 %d" % gold_hold, "换批后标题不变钱和等级")
	var request2: Dictionary = shops.mercenary_request()
	eq(int(request2["batch"]), batch_before + 1, "到点自动换成下一批")
	ok(_footer_of(hud.rail).text.begins_with("换批 0"), "换批后倒计时从头走：%s" % _footer_of(hud.rail).text)
	body = _body_of(hud.rail)
	eq(body.get_child_count(), 2, "新批仍是两行")
	for row in request2["rows"]["buy"]:
		var id := String(row["id"])
		ok(id.begins_with("merc_%d_" % int(request2["batch"])), "新批行 id 带新批号：%s" % id)
		var node: Node = body.get_node_or_null("Row_buy_%s" % id)
		ok(node != null, "新批行节点已自动更新：Row_buy_%s" % id)
		if node == null:
			continue
		var btn: Button = node.get_node("RowAction_buy_%s" % id)
		eq(btn.text, "买" if int(row["left"]) > 0 else "售罄", "新行按钮和库存一致")
		eq(btn.disabled, bool(row["disabled"]), "金币 1000 下新批有货就能买")
		var desc: Label = node.get_node("RowInfo/RowDescLabel")
		if int(row["left"]) > 0:
			ok(desc.text.begins_with("剩 %d 名" % int(row["left"])), "新批说明写实际余量：%s" % desc.text)
		else:
			eq(desc.text, "本批售罄", "新批余量 0 写售罄")
	# 上批售罄的行节点已经换掉：如果新批碰巧还是同一个 key，也是新节点、新余量
	ok(not is_instance_valid(sold_node) or int(request2["batch"]) != batch_before, "旧批节点已不在")
	# 新批按钮可点：挑一条有货的买一名
	var pick: Dictionary = {}
	for row in request2["rows"]["buy"]:
		if int(row["left"]) > 0:
			pick = row
			break
	ok(not pick.is_empty(), "新批至少一种有货")
	if not pick.is_empty():
		var gold2: int = game.wallet.gold
		var pick_price := int(String(pick["price_text"]).trim_suffix(" 金"))
		await _click_action(hud, String(pick["id"]))
		eq(game.wallet.gold, gold2 - pick_price, "新批按钮可以买，扣实际单价")
		eq(int(_row_of(shops.mercenary_request(), String(pick["id"]))["left"]), int(pick["left"]) - 1, "新批库存减一")
		# 没买成不发提示
		eq(_buy_alerts().size(), 0, "成功购买不发没买成的提示")
	hud.close_rail()


# ---------------------------------------------------------------------------
# E1：最长兵名和按钮不被截断
# ---------------------------------------------------------------------------

func _assert_label_fits(label: Label, what: String) -> void:
	var font: Font = label.get_theme_font("font")
	var font_size: int = label.get_theme_font_size("font_size")
	var need: float = font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	ok(need <= label.size.x + 0.5, "%s“%s”没有被截（要 %.0f 像素，有 %.0f）" % [what, label.text, need, label.size.x])


func test_e1_long_names_and_buttons_not_clipped() -> void:
	var game = await _open_game()
	var hud = game.hud
	var shops = game.shops
	await _clear_camp(_camp_of("std_merc"))
	game.wallet.gold = 500
	# 用本关 3 级候选里名字最长的两种摆到当前批：豺狼人卫兵（5 字）和石头人
	_force_stock(shops, "gnoll_warden", 2, "golem", 1, 1)
	hud.open_rail("mercenary")
	await frames(3)
	var body := _body_of(hud.rail)
	var title := _title_of(hud.rail)
	_assert_label_fits(title, "标题")
	eq(body.get_child_count(), 2, "两行")
	var saw_long := false
	for row_data in shops.mercenary_request()["rows"]["buy"]:
		var id := String(row_data["id"])
		var node: Node = body.get_node_or_null("Row_buy_%s" % id)
		ok(node != null, "有行 %s" % id)
		if node == null:
			continue
		var row_title: Label = node.get_node("RowInfo/RowTitleLabel")
		eq(row_title.text, String(row_data["name"]), "行标题是兵名")
		if row_title.text == "豺狼人卫兵":
			saw_long = true
		_assert_label_fits(row_title, "兵名")
		var desc: Label = node.get_node("RowInfo/RowDescLabel")
		_assert_label_fits(desc, "行说明")
		var action: Button = node.get_node("RowAction_buy_%s" % id)
		var font: Font = action.get_theme_font("font")
		var font_size: int = action.get_theme_font_size("font_size")
		var need: float = font.get_string_size(action.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
		ok(need <= action.size.x - 4.0, "按钮“%s”没被截（要 %.0f 像素，按钮宽 %.0f）" % [action.text, need, action.size.x])
	ok(saw_long, "摆出的正是最长的兵名“豺狼人卫兵”")
	hud.close_rail()


# ---------------------------------------------------------------------------
# E1：买不起时的显示和三种失败提示
# ---------------------------------------------------------------------------

func test_e1_poor_display_and_failure_alerts() -> void:
	var game = await _open_game()
	var hud = game.hud
	var shops = game.shops
	await _clear_camp(_camp_of("std_merc"))
	game.wallet.gold = 0
	hud.open_rail("mercenary")
	await frames(2)
	var body := _body_of(hud.rail)
	var request: Dictionary = shops.mercenary_request()
	for row in request["rows"]["buy"]:
		var id := String(row["id"])
		var node: Node = body.get_node_or_null("Row_buy_%s" % id)
		ok(node != null, "有行 %s" % id)
		if node == null:
			continue
		var desc: Label = node.get_node("RowInfo/RowDescLabel")
		ok(desc.text.begins_with("剩 %d 名" % int(row["left"])), "买不起时仍显示数量：%s" % desc.text)
		var action: Button = node.get_node("RowAction_buy_%s" % id)
		eq(action.text, "买", "有货但买不起，按钮仍写买")
		eq(action.disabled, true, "有货但买不起，按钮灰着")
		eq(action.tooltip_text, "金币不够", "悬停写金币不够")
	# 失败一：金币不够
	var first_id := String(request["rows"]["buy"][0]["id"])
	_alerts.clear()
	hud._on_rail_action("buy", first_id)
	await frames(2)
	eq(_last_alert(), "没买成：金币不够", "买不起时提示金币不够")
	eq(game.wallet.gold, 0, "买不起不扣钱")
	eq(int(shops.mercenary_request()["rows"]["buy"][0]["left"]), int(request["rows"]["buy"][0]["left"]), "买不起不减库存")
	# 失败二：本批售罄（第一行 0，第二行还有货，金币够）
	var batch := int(request["batch"])
	var second_key := String(request["rows"]["buy"][1]["key"])
	var first_key := String(request["rows"]["buy"][0]["key"])
	_force_stock(shops, first_key, 0, second_key, 1, batch)
	game.wallet.gold = 300
	hud._refresh_open_shop()
	await frames(2)
	var sold_id := "merc_%d_%s" % [batch, first_key]
	_alerts.clear()
	hud._on_rail_action("buy", sold_id)
	await frames(2)
	eq(_last_alert(), "没买成：本批售罄", "售罄行提示本批售罄")
	eq(game.wallet.gold, 300, "售罄不扣钱")
	eq(int(_row_by_key(shops.mercenary_request(), first_key)["left"]), 0, "售罄行库存不变")
	# 失败三：已经换批（拿上一批的旧按钮 id 点，下一批也有同一种兵）
	var other_left_before := 1
	var deadline: float = shops._merc_next_at
	GameClock.now = deadline + 0.01
	await frames(20)
	var new_batch: int = int(shops.mercenary_request()["batch"])
	ok(new_batch > batch, "时钟越过换批点后已是新批：%d -> %d" % [batch, new_batch])
	# 让新批也含旧批那一种兵，证明旧 id 也不能买走新货
	_force_stock(shops, first_key, 2, second_key, other_left_before, new_batch)
	hud._refresh_open_shop()
	await frames(2)
	var gold_new: int = game.wallet.gold
	_alerts.clear()
	hud._on_rail_action("buy", sold_id)
	await frames(2)
	eq(_last_alert(), "没买成：已经换批", "旧批按钮提示已经换批")
	eq(game.wallet.gold, gold_new, "旧批按钮不扣钱")
	eq(int(_row_by_key(shops.mercenary_request(), first_key)["left"]), 2, "旧批按钮不碰新货")
	# 新 id 正常可买
	await _click_action(hud, "merc_%d_%s" % [new_batch, first_key])
	eq(game.wallet.gold, gold_new - int(String(_row_by_key(shops.mercenary_request(), first_key)["price_text"]).trim_suffix(" 金")), "新批按钮按实际单价扣钱")
	eq(int(_row_by_key(shops.mercenary_request(), first_key)["left"]), 1, "新批库存减一")
	# 去掉误用的科技提示之外，买成功不发没买成的提示
	eq(_buy_alerts().size(), 1, "第三次失败提示了一次")
	hud.close_rail()


# ---------------------------------------------------------------------------
# E1：查看卡、切店、Esc、三选一、升级不抢占
# ---------------------------------------------------------------------------

func test_e1_inspect_switch_esc_choices_and_level_up() -> void:
	var game = await _open_game()
	var hud = game.hud
	var shops = game.shops
	# 未开门：查看卡只介绍规则，不提前抽兵
	eq(shops.stock_summary("mercenary"), "每 120 秒换一批，每批 2 种兵", "未开门时库存摘要只写规则")
	var merc = _camp_of("std_merc")
	var panel = hud.inspect_panel
	game.hero_command._inspect_at(merc.global_position)
	ok(panel.visible, "点到没清的雇佣兵营地可以查看")
	var unopened_text: String = panel._describe_camp(merc)
	ok(not unopened_text.contains("×"), "未开门查看卡不写现货：%s" % unopened_text)
	ok(not unopened_text.contains("步兵") and not unopened_text.contains("火枪手") and not unopened_text.contains("狗头人"),
		"未开门查看卡不提前写兵种：%s" % unopened_text)
	ok(unopened_text.contains("清掉后可以在这里给队友买兵"), "未开门写着开门以后的作用")
	ok(not unopened_text.contains("威名"), "未开门不写威名行")
	# 开门后写现货
	await _clear_camp(merc)
	game.wallet.gold = 400
	var batch: int = int(shops.mercenary_request()["batch"])
	_force_stock(shops, "footman", 2, "rifleman", 0, batch)
	eq(shops.stock_summary("mercenary"), "步兵×2、火枪手售罄", "查看卡摘要：有货写数量、售罄写售罄")
	game.hero_command.clear_inspection()
	game.hero_command._inspect_at(merc.global_position)
	ok(panel.visible, "清掉后可以查看雇佣兵营地")
	var opened_text: String = panel._body.text
	ok(opened_text.get_slice("\n", 0).contains("威名 1 级：步兵×2、火枪手售罄"), "首行写威名、现货和进度：%s" % opened_text.get_slice("\n", 0))
	ok(opened_text.contains("营地旗帜：群体传送可以落在它这儿"), "保留营地旗帜说明")
	_force_stock(shops, "footman", 0, "rifleman", 0, batch)
	eq(shops.stock_summary("mercenary"), "本批售罄", "两种卖光写本批售罄")
	game.hero_command.clear_inspection()
	game.hero_command._inspect_at(merc.global_position)
	ok(String(panel._body.text).get_slice("\n", 0).contains("威名 1 级：本批售罄"), "查看卡也写本批售罄")
	# 抽屉打开：升级只更新这一页的标题和现货，不换批、不关抽屉
	_force_stock(shops, "footman", 2, "rifleman", 0, batch)
	hud.open_rail("mercenary")
	await frames(2)
	ok(hud.rail.is_open(), "雇佣兵抽屉开着")
	var title := _title_of(hud.rail)
	var footer := _footer_of(hud.rail)
	var body := _body_of(hud.rail)
	var gold_before: int = game.wallet.gold
	eq(title.text, "雇佣兵营地 · 1 级 · 金币 %d" % gold_before, "打开时标题 1 级")
	var rows_before: Array = shops.mercenary_request()["rows"]["buy"]
	await _clear_camp(_camp_of("std_lab"))
	await frames(4)
	ok(hud.rail.is_open() and String(hud._rail_shop) == "mercenary", "清实验室营地期间抽屉不被抢占")
	eq(shops.neutral_level(), 1, "只多清实验室还没到 2 级（进度更新）")
	ok(title.tooltip_text.contains("再 ") and title.tooltip_text.contains("升 2 级"), "进度提示跟着清营更新")
	await _clear_camp(_camp_of("std_corner"))
	await frames(6)
	ok(hud.rail.is_open() and String(hud._rail_shop) == "mercenary", "升到 2 级时抽屉还开着不被抢占")
	eq(shops.neutral_level(), 2, "清掉雇佣兵、实验室和一个重营地后升到 2 级")
	eq(title.text, "雇佣兵营地 · 2 级 · 金币 %d" % game.wallet.gold, "升级后标题自动变成 2 级和新金币")
	eq(String(title.tooltip_text), shops.level_tip(), "升级后悬停进度同步")
	var request_after: Dictionary = shops.mercenary_request()
	eq(int(request_after["batch"]), batch, "升级本身不换批")
	eq(request_after["rows"]["buy"], rows_before, "升级后当前两行和余量不变（下一批才用新池）")
	ok(_footer_of(hud.rail).text.begins_with("换批 "), "升级后倒计时还在")
	eq(body.get_child_count(), 2, "升级后还是两行")
	# 切到实验室：共享威名和余额，页脚不再是倒计时
	hud.open_rail("lab")
	await frames(2)
	ok(hud.rail.is_open(), "切到实验室抽屉")
	eq(String(hud._rail_shop), "lab", "_rail_shop 换成 lab")
	eq(title.text, "地精实验室 · 2 级 · 金币 %d" % game.wallet.gold, "实验室标题共享 2 级和余额")
	ok(not String(_footer_of(hud.rail).text).begins_with("换批 "), "实验室页脚不显示换批倒计时")
	# 切回雇佣兵：还是刚才那一批和余量
	hud.open_rail("mercenary")
	await frames(2)
	eq(String(hud._rail_shop), "mercenary", "切回雇佣兵")
	eq(int(shops.mercenary_request()["batch"]), batch, "切回后批次不变")
	eq(shops.mercenary_request()["rows"]["buy"], rows_before, "切回后货物和余量不变")
	ok(String(_footer_of(hud.rail).text).begins_with("换批 "), "切回后倒计时还在")
	# Esc 关抽屉
	var esc := InputEventAction.new()
	esc.action = "pause"
	esc.pressed = true
	tree.root.push_input(esc)
	await frames(1)
	ok(not hud.rail.is_open(), "Esc 关抽屉")
	eq(String(hud._rail_shop), "", "关了以后商店记号清掉")
	# 三选一开着时，换批和商店通知不能把它顶回商店
	hud.rail.show_choices({"title": "选一张", "cards": []})
	await frames(1)
	eq(String(hud.rail._mode), "choices", "抽屉切到三选一")
	GameClock.now = shops._merc_next_at + 0.01
	await frames(20)
	shops.state_changed.emit()
	await frames(4)
	ok(hud.rail.is_open(), "三选一还开着")
	eq(String(hud.rail._mode), "choices", "后台换批不抢走三选一")
	eq(_title_of(hud.rail).text, "选一张", "标题还是三选一")
	hud.rail.close()
