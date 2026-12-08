extends Control
## 养成画面（V3-15）：五棵天赋树 + 英雄解锁 + 开局带的装备。功勋是唯一的货币，
## 买了的格子随时可以退回；上一行买满 2 格下一行才开（只有一行的树不限）。
## 数据走三个纯数据入口（测试用）：tree_request(tree_key)、hero_rows()、start_item_options()。
## "树里已花 X / 总数"的总数不写死：按现在的格子价钱加山丘之王当时的解锁价现算，
## 调数值页面改了价钱，这个数马上跟着变。
## 每次显示之前和每点一下之后都 refresh()，重画一遍，数字和按钮状态才对。

const UITheme := preload("res://scripts/ui/ui_theme.gd")

signal back_requested
signal changed              # 功勋或选择变了，别的画面上的数字要跟着改

## 五棵树的页签顺序（meta.json 的 talent_trees.trees 的 key）
const TAB_KEYS := ["archmage", "mountain_king", "army", "economy", "general"]

var _merit_label: Label
var _spent_label: Label
var _hint_label: Label
var _tab_box: HBoxContainer
var _tree_box: VBoxContainer
var _start_item_box: HBoxContainer
var _hero_box: VBoxContainer
var _current_tab := "archmage"


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP


func _ready() -> void:
	theme = UITheme.build()
	var bg := ColorRect.new()
	bg.name = "Background"
	bg.color = Color(0.06, 0.09, 0.05)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	# 面板 x 140–1140、y 60–680（规格 3.5）：左右留 140、上留 60、下留 40
	var page := MarginContainer.new()
	page.name = "Page"
	page.set_anchors_preset(Control.PRESET_FULL_RECT)
	page.add_theme_constant_override("margin_left", 140)
	page.add_theme_constant_override("margin_right", 140)
	page.add_theme_constant_override("margin_top", 60)
	page.add_theme_constant_override("margin_bottom", 40)
	bg.add_child(page)
	var column := VBoxContainer.new()
	column.name = "Column"
	column.add_theme_constant_override("separation", 8)
	page.add_child(column)
	# 顶上一行：功勋、树里已花、返回
	var header := HBoxContainer.new()
	header.name = "Header"
	header.add_theme_constant_override("separation", 16)
	column.add_child(header)
	_merit_label = UITheme.label("", UITheme.FONT_TITLE, UITheme.COLOR_GOLD)
	_merit_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_merit_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header.add_child(_merit_label)
	_spent_label = UITheme.label("", UITheme.FONT_TITLE, UITheme.COLOR_DIM)
	_spent_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header.add_child(_spent_label)
	var back := UITheme.button("返回", UITheme.FONT_BODY, 120.0)
	back.name = "BackButton"
	back.pressed.connect(func() -> void: back_requested.emit())
	header.add_child(back)
	# 五棵树的页签
	_tab_box = HBoxContainer.new()
	_tab_box.name = "Tabs"
	_tab_box.alignment = BoxContainer.ALIGNMENT_CENTER
	_tab_box.add_theme_constant_override("separation", 8)
	column.add_child(_tab_box)
	# 鼠标悬停的格子的说明放在这一行
	_hint_label = UITheme.label("", UITheme.FONT_SMALL, UITheme.COLOR_DIM)
	_hint_label.name = "Hint"
	_hint_label.custom_minimum_size = Vector2(0.0, 20.0)
	_hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(_hint_label)
	# 树的格子（滚动区吸收高度变化，外层页面仍随窗口布局）
	var scroll := ScrollContainer.new()
	scroll.name = "TreeScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(scroll)
	var panel := PanelContainer.new()
	panel.name = "TreePanel"
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(panel)
	_tree_box = VBoxContainer.new()
	_tree_box.name = "TreeGrid"
	_tree_box.add_theme_constant_override("separation", 24)
	panel.add_child(_tree_box)
	# 通用页签下、树和英雄区之间：开局带的装备
	_start_item_box = HBoxContainer.new()
	_start_item_box.name = "StartItem"
	_start_item_box.alignment = BoxContainer.ALIGNMENT_CENTER
	_start_item_box.add_theme_constant_override("separation", 8)
	column.add_child(_start_item_box)
	# 英雄区
	var hero_panel := PanelContainer.new()
	hero_panel.name = "HeroPanel"
	column.add_child(hero_panel)
	_hero_box = VBoxContainer.new()
	_hero_box.name = "Heroes"
	_hero_box.add_theme_constant_override("separation", 8)
	hero_panel.add_child(_hero_box)


## 按存档重画整页
func refresh() -> void:
	_merit_label.text = "功勋 %d" % SaveData.merits
	_spent_label.text = "树里已花 %d / %d" % [SaveData.talents_spent(), total_price()]
	_hint_label.text = ""
	_rebuild_tabs()
	_rebuild(_tree_box, _tree_rows(_current_tab))
	_rebuild(_start_item_box, _start_item_rows())
	_start_item_box.visible = _current_tab == "general"
	_rebuild(_hero_box, _hero_rows())


## 树里已花和总数的算法（"总数"不写死 880）：所有格子的现价加山丘之王当时的解锁价
func total_price() -> int:
	var total := 0
	for tree in DataRegistry.talent_trees.get("trees", []):
		if not tree is Dictionary:
			continue
		var rows: Array = tree.get("rows", [])
		var prices: Array = tree.get("prices", [])
		for r in rows.size():
			if r < prices.size():
				total += int(prices[r]) * int(rows[r])
	return total + int(DataRegistry.get_hero_meta("hu_mountain_king").get("cost", 0))


## 换掉一个容器的内容。旧控件用 queue_free：它们多半是刚被点的按钮，正在发信号，不能当场释放
func _rebuild(box: Control, children: Array) -> void:
	for child in box.get_children():
		box.remove_child(child)
		child.queue_free()
	for child in children:
		box.add_child(child)


# ---------------------------------------------------------------------------
# 纯数据入口（测试和界面共用）
# ---------------------------------------------------------------------------

## 一棵树的格子：每行一格一个字典（key、name、desc、price、price_text、state、tooltip）。
## state：locked（上一行没开）/ affordable（买得起）/ too_expensive（买不起）/
## owned（买了、能退）/ owned_locked（买了、下一行靠它开着）
func tree_request(tree_key: String) -> Dictionary:
	for tree in DataRegistry.talent_trees.get("trees", []):
		if not (tree is Dictionary) or String(tree.get("key", "")) != tree_key:
			continue
		var rows: Array = tree.get("rows", [])
		var prices: Array = tree.get("prices", [])
		var nodes: Array = tree.get("nodes", [])
		var grid: Array = []
		var cursor := 0
		for r in rows.size():
			var line: Array = []
			for i in int(rows[r]):
				if cursor >= nodes.size():
					break
				var node = nodes[cursor]
				cursor += 1
				var price := int(prices[r]) if r < prices.size() else 0
				if node is Dictionary:
					line.append(_cell_request(node, price))
			grid.append(line)
		return {"key": tree_key, "name": String(tree.get("name_cn", tree_key)), "rows": grid}
	return {}


func _cell_request(node: Dictionary, price: int) -> Dictionary:
	var key := String(node.get("key", ""))
	var state := ""
	var tooltip := ""
	var price_text := ""
	if SaveData.has_talent(key):
		if SaveData.can_refund_talent(key):
			state = "owned"
			price_text = "已买 · 点一下退回"
		else:
			state = "owned_locked"
			price_text = "已买 · 先退下一行"
			tooltip = "先退掉下一行"
	elif not SaveData.is_row_unlocked(key):
		state = "locked"
		price_text = "功勋 %d" % price
		tooltip = "上一行买满 2 格才开"
	elif SaveData.merits >= price:
		state = "affordable"
		price_text = "功勋 %d" % price
	else:
		state = "too_expensive"
		price_text = "功勋 %d" % price
	return {"key": key, "name": String(node.get("name_cn", key)), "desc": String(node.get("desc", "")),
		"price": price, "price_text": price_text, "state": state, "tooltip": tooltip}


## 英雄区：两位英雄的解锁 / 选择状态
func hero_rows() -> Array:
	var rows: Array = []
	for key in DataRegistry.meta_heroes:
		var data: Dictionary = DataRegistry.meta_heroes[key]
		var unlocked := SaveData.is_hero_unlocked(key)
		var selected: bool = SaveData.selected_hero == key
		var row := {"key": key, "name": String(data.get("name_cn", key)),
			"desc": String(data.get("desc", "")), "unlocked": unlocked, "selected": selected}
		if selected:
			row["price_text"] = "下一局就用他"
			row["enabled"] = false
		elif unlocked:
			row["price_text"] = "选择"
			row["enabled"] = true
		else:
			var cost := int(data.get("cost", 0))
			row["price_text"] = "%d 功勋解锁" % cost
			row["enabled"] = SaveData.merits >= cost
		rows.append(row)
	return rows


## 开局带的装备：六个过渡装备 + "不带"，标出现在带的是哪件
func start_item_options() -> Array:
	var options: Array = [{"key": "", "name": "不带", "selected": SaveData.equipped.is_empty()}]
	for key in DataRegistry.items:
		options.append({"key": String(key), "name": String(DataRegistry.items[key].get("name_cn", key)),
			"selected": SaveData.equipped.has(String(key))})
	return options


# ---------------------------------------------------------------------------
# 画各个部分
# ---------------------------------------------------------------------------

func _rebuild_tabs() -> void:
	var buttons: Array = []
	for tree_key in TAB_KEYS:
		var tree_name := String(tree_key)
		for tree in DataRegistry.talent_trees.get("trees", []):
			if tree is Dictionary and String(tree.get("key", "")) == tree_key:
				tree_name = String(tree.get("name_cn", tree_key))
				break
		var b := UITheme.button(tree_name, UITheme.FONT_SMALL, 120.0)
		b.name = "Tab_" + String(tree_key)
		b.custom_minimum_size = Vector2(120.0, 32.0)
		b.toggle_mode = true
		b.set_pressed_no_signal(String(tree_key) == _current_tab)
		var key := String(tree_key)
		b.toggled.connect(func(on: bool) -> void:
			if on:
				_current_tab = key
				refresh())
		buttons.append(b)
	_rebuild(_tab_box, buttons)


## 一行一行摆格子，每行居中
func _tree_rows(tree_key: String) -> Array:
	var rows: Array = []
	var request: Dictionary = tree_request(tree_key)
	for line in request.get("rows", []):
		var row := HBoxContainer.new()
		row.alignment = BoxContainer.ALIGNMENT_CENTER
		row.add_theme_constant_override("separation", 16)
		for cell in line:
			row.add_child(_make_cell(cell))
		rows.append(row)
	return rows


func _make_cell(cell: Dictionary) -> Button:
	var key := String(cell["key"])
	var state := String(cell["state"])
	var b := UITheme.button("", UITheme.FONT_BODY)
	b.name = "Cell_" + key
	b.custom_minimum_size = Vector2(150.0, 72.0)
	b.disabled = state == "locked" or state == "owned_locked" or state == "too_expensive"
	if String(cell.get("tooltip", "")) != "":
		b.tooltip_text = String(cell["tooltip"])
	# 格子里两行字：名字一行、价钱/状态一行。标签不吃鼠标，点的是按钮
	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_FULL_RECT)
	box.offset_left = 8.0
	box.offset_right = -8.0
	box.offset_top = 6.0
	box.offset_bottom = -6.0
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 2)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var dimmed := state == "locked" or state == "owned_locked"
	var name_color := UITheme.COLOR_DIM if dimmed else UITheme.COLOR_TEXT
	var price_color := UITheme.COLOR_DIM
	if state == "affordable":
		price_color = UITheme.COLOR_TEXT
	elif state == "owned":
		price_color = UITheme.COLOR_GOOD
	var name_label := UITheme.label(String(cell.get("name", key)), UITheme.FONT_BODY, name_color)
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(name_label)
	var price_label := UITheme.label(String(cell.get("price_text", "")), UITheme.FONT_SMALL, price_color)
	price_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(price_label)
	b.add_child(box)
	# 悬停时格子下方那行提示显示说明
	b.mouse_entered.connect(func() -> void:
		_hint_label.text = String(cell.get("desc", "")))
	b.pressed.connect(func() -> void:
		var saved := SaveData.refund_talent(key) if state == "owned" else SaveData.buy_talent(key)
		if not saved:
			_merit_label.text = "功勋 %d　保存失败，请重试" % SaveData.merits
			return
		changed.emit()
		refresh())
	return b


## 通用页签的那一行：买了 gen_1 才有下拉框，没买是灰字说明
func _start_item_rows() -> Array:
	if _current_tab != "general":
		return []
	if not SaveData.has_talent("gen_1"):
		var note := UITheme.label("通用树第一格买了以后可以带一件装备", UITheme.FONT_BODY, UITheme.COLOR_DIM)
		return [note]
	var options := start_item_options()
	var line := HBoxContainer.new()
	line.alignment = BoxContainer.ALIGNMENT_CENTER
	line.add_theme_constant_override("separation", 8)
	line.add_child(UITheme.label("开局带：", UITheme.FONT_BODY))
	var option := OptionButton.new()
	option.name = "StartItemOption"
	for i in options.size():
		option.add_item(String(options[i]["name"]), i)
		if bool(options[i]["selected"]):
			option.select(i)
	option.item_selected.connect(func(index: int) -> void:
		var chosen: Dictionary = options[index]
		var saved := true
		if String(chosen["key"]) == "":
			SaveData.clear_start_item()
		else:
			saved = SaveData.set_start_item(String(chosen["key"]))
		if not saved:
			_merit_label.text = "功勋 %d　保存失败，请重试" % SaveData.merits
			return
		changed.emit()
		refresh())
	line.add_child(option)
	return [line]


func _hero_rows() -> Array:
	var rows: Array = []
	for row_data in hero_rows():
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 16)
		var name_label := UITheme.label(String(row_data["name"]), UITheme.FONT_BODY,
			UITheme.COLOR_TEXT if bool(row_data["unlocked"]) else UITheme.COLOR_DIM)
		name_label.custom_minimum_size = Vector2(90.0, 0.0)
		line.add_child(name_label)
		var desc := UITheme.label(String(row_data["desc"]), UITheme.FONT_SMALL, UITheme.COLOR_DIM)
		desc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		desc.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		line.add_child(desc)
		var b := UITheme.button(String(row_data["price_text"]), UITheme.FONT_SMALL, 150.0)
		b.name = "Hero_" + String(row_data["key"])
		b.disabled = not bool(row_data["enabled"])
		var key := String(row_data["key"])
		b.pressed.connect(func() -> void:
			var saved := SaveData.select_hero(key) if SaveData.is_hero_unlocked(key) else SaveData.unlock_hero(key)
			if not saved:
				_merit_label.text = "功勋 %d　保存失败，请重试" % SaveData.merits
				return
			changed.emit()
			refresh())
		line.add_child(b)
		rows.append(line)
	return rows


## 测试和截图用
func merit_text() -> String:
	return _merit_label.text


func spent_text() -> String:
	return _spent_label.text


func button_count(prefix: String) -> int:
	var n := 0
	for node in find_children(prefix + "*", "Button", true, false):
		n += 1
	return n


func find_button(button_name: String) -> Button:
	return find_child(button_name, true, false) as Button
