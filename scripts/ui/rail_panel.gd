class_name RailPanel
extends Control
## 右上角抽屉（V3-05）：右上角那块地方展开成的面板，x 944–1272、y 232–644（宽 328，和查看卡对齐）。
## 商店用它买卖装备，06 的技能三选一、08 的队友三选一也用它。
## 它不是弹窗：不暂停、不挡世界操作（点在面板上被面板拦住，点别处照常进世界）。
## 同一时间只显示一种内容；再调一次显示函数就是替换（先把上一次的控件清掉）。

signal choice_made(id: String)
signal later_requested
signal action_requested(tab: String, id: String)
signal closed

const UITheme := preload("res://scripts/ui/ui_theme.gd")

var _open := false
var _mode := ""                  # "choices" / "shop" / ""
var _request: Dictionary = {}
var _current_tab := ""           # 商店当前页签；抽屉开着刷新时保持这一页
var _title_label: Label
var _subtitle_label: Label
var _body_scroll: ScrollContainer
var _body_box: VBoxContainer
var _footer_row: HBoxContainer


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS    # 暂停时也能用
	mouse_filter = Control.MOUSE_FILTER_STOP   # 点在它身上不会穿到世界
	visible = false


func _ready() -> void:
	theme = UITheme.build()
	# 位置：右上角 x 944–1272、y 232–644，坐标读 UITheme.RAIL
	set_anchors_preset(Control.PRESET_TOP_LEFT)
	anchor_left = 1.0
	anchor_right = 1.0
	anchor_top = 0.0
	anchor_bottom = 0.0
	offset_left = -UITheme.RAIL.drawer_width - UITheme.RAIL.right
	offset_right = -UITheme.RAIL.right
	offset_top = UITheme.RAIL.drawer_top
	offset_bottom = UITheme.RAIL.drawer_bottom

	var panel := PanelContainer.new()
	panel.name = "Panel"
	# 背景不透明（照 battle_feedback 详情面板的底子，抽屉下面还有查看卡）
	var style := theme.get_stylebox("panel", "PanelContainer").duplicate() as StyleBoxFlat
	style.bg_color.a = 1.0
	panel.add_theme_stylebox_override("panel", style)
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(panel)
	var box := VBoxContainer.new()
	box.name = "Box"
	box.add_theme_constant_override("separation", 6)
	panel.add_child(box)

	# 标题行：左边标题（可选一行小标题），右边「关闭」
	var title_row := HBoxContainer.new()
	title_row.name = "TitleRow"
	title_row.add_theme_constant_override("separation", 4)
	box.add_child(title_row)
	var titles := VBoxContainer.new()
	titles.name = "Titles"
	titles.add_theme_constant_override("separation", 2)
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	titles.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_row.add_child(titles)
	_title_label = UITheme.label("", UITheme.FONT_TITLE, UITheme.COLOR_GOLD)
	_title_label.name = "TitleLabel"
	_title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	titles.add_child(_title_label)
	_subtitle_label = UITheme.label("", UITheme.FONT_SMALL, UITheme.COLOR_DIM)
	_subtitle_label.name = "SubtitleLabel"
	_subtitle_label.visible = false
	titles.add_child(_subtitle_label)
	var close_button := UITheme.button("关闭", UITheme.FONT_SMALL, 64.0)
	close_button.name = "CloseButton"
	close_button.custom_minimum_size = Vector2(64.0, 24.0)
	close_button.pressed.connect(close)
	title_row.add_child(close_button)

	# 可滚动的正文：行多到放不下时滚动
	_body_scroll = ScrollContainer.new()
	_body_scroll.name = "BodyScroll"
	_body_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_body_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(_body_scroll)
	_body_box = VBoxContainer.new()
	_body_box.name = "BodyBox"
	_body_box.add_theme_constant_override("separation", 6)
	_body_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body_scroll.add_child(_body_box)

	# 页脚行：三选一是进度 + 稍后再选；商店是页签 + 页脚文字
	_footer_row = HBoxContainer.new()
	_footer_row.name = "FooterRow"
	_footer_row.add_theme_constant_override("separation", 4)
	box.add_child(_footer_row)


func is_open() -> bool:
	return _open


## 三选一（06 技能卡、08 队友科技用）。request 结构见 V3-05 规格 3.4 节
func show_choices(request: Dictionary) -> void:
	_clear_content()
	_open = true
	_mode = "choices"
	_request = request.duplicate(true)
	_title_label.text = String(_request.get("title", ""))
	var subtitle := String(_request.get("subtitle", ""))
	_subtitle_label.text = subtitle
	_subtitle_label.visible = subtitle != ""
	for card_data in _request.get("cards", []):
		_body_box.add_child(_build_choice_card(card_data))
	var progress := UITheme.label(String(_request.get("progress", "")), UITheme.FONT_SMALL, UITheme.COLOR_DIM)
	progress.name = "ProgressLabel"
	progress.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_footer_row.add_child(progress)
	var later := UITheme.button(String(_request.get("later_text", "稍后再选")), UITheme.FONT_SMALL)
	later.name = "LaterButton"
	later.custom_minimum_size = Vector2(96.0, 28.0)
	later.disabled = not bool(_request.get("later_enabled", true))
	later.pressed.connect(func() -> void: later_requested.emit())
	_footer_row.add_child(later)
	visible = true


## 商店。request 是 shops.hero_shop_request() 的那个字典；
## 抽屉开着再调一次（买了东西以后刷新）保持当前页签
func show_shop(request: Dictionary) -> void:
	_clear_content()
	_open = true
	_mode = "shop"
	_request = request.duplicate(true)
	_title_label.text = "%s · 金币 %d" % [String(_request.get("title", "")), int(_request.get("wallet", 0))]
	_subtitle_label.visible = false
	var tabs: Array = _request.get("tabs", [])
	var tab_ids: Array = []
	for tab in tabs:
		tab_ids.append(String(tab.get("id", "")))
	if not tab_ids.has(_current_tab):
		_current_tab = String(tab_ids[0]) if not tab_ids.is_empty() else ""
	var group := ButtonGroup.new()
	for tab in tabs:
		var tab_id := String(tab.get("id", ""))
		var tab_button := UITheme.button(String(tab.get("label", tab_id)), UITheme.FONT_SMALL)
		tab_button.name = "Tab_%s" % tab_id
		tab_button.toggle_mode = true
		tab_button.button_group = group
		tab_button.custom_minimum_size = Vector2(96.0, 28.0)
		tab_button.button_pressed = tab_id == _current_tab
		tab_button.pressed.connect(_set_shop_tab.bind(tab_id))
		_footer_row.add_child(tab_button)
	var footer := UITheme.label(String(_request.get("footer_text", "")), UITheme.FONT_SMALL, UITheme.COLOR_DIM)
	footer.name = "FooterLabel"
	footer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	footer.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_footer_row.add_child(footer)
	_fill_shop_rows()
	visible = true


## 隐藏、清掉正文和页脚、发 closed。可以重复调用
func close() -> void:
	visible = false
	_clear_content()
	_open = false
	_mode = ""
	_current_tab = ""
	_request = {}
	closed.emit()


# ---------------------------------------------------------------------------
# 内部
# ---------------------------------------------------------------------------

## 清掉正文和页脚里的控件（换内容或关闭时用；queue_free 不当场释放）
func _clear_content() -> void:
	for parent in [_body_box, _footer_row]:
		for child in parent.get_children():
			parent.remove_child(child)
			child.queue_free()


## 切商店页签：重建正文，页签的按下态由 ButtonGroup 保持
func _set_shop_tab(tab_id: String) -> void:
	if _mode != "shop" or tab_id == _current_tab:
		return
	_current_tab = tab_id
	for child in _body_box.get_children():
		_body_box.remove_child(child)
		child.queue_free()
	_fill_shop_rows()


## 按当前页签重建商店的行
func _fill_shop_rows() -> void:
	var rows: Array = _request.get("rows", {}).get(_current_tab, [])
	var selling := _current_tab == "sell"
	for row_data in rows:
		_body_box.add_child(_build_shop_row(row_data, selling))


## 一行三选一卡片：Button 高 96、宽占满正文（正文宽 = 抽屉宽减内边距），里面「类别 · 名称 + 价钱」一行、说明最多三行。
## 抽屉正文的高减掉标题和页脚后约 311：三张 100 放不下（差 1 像素出滚动条），96 × 3 + 两个间距正好
func _build_choice_card(card_data: Dictionary) -> Button:
	var card_id := String(card_data.get("id", ""))
	var card := UITheme.button("", UITheme.FONT_BODY)
	card.name = "ChoiceCard_%s" % card_id
	card.custom_minimum_size = Vector2(0.0, 96.0)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.disabled = bool(card_data.get("disabled", false))
	card.tooltip_text = String(card_data.get("disabled_reason", ""))
	card.pressed.connect(func() -> void:
		if not card.disabled:
			choice_made.emit(card_id))
	var content := VBoxContainer.new()
	content.name = "CardContent"
	content.set_anchors_preset(Control.PRESET_FULL_RECT)
	content.offset_left = 8.0
	content.offset_right = -8.0
	content.offset_top = 8.0
	content.offset_bottom = -8.0
	content.add_theme_constant_override("separation", 4)
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(content)
	var head := HBoxContainer.new()
	head.name = "CardHead"
	head.add_theme_constant_override("separation", 4)
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.add_child(head)
	var tag_text := String(card_data.get("tag", ""))
	var name_text := String(card_data.get("name", ""))
	var head_text := name_text
	if tag_text != "":
		head_text = "%s · %s" % [tag_text, name_text]
	var tag_label := UITheme.label(head_text, UITheme.FONT_BODY,
		card_data.get("tag_color", UITheme.COLOR_TEXT))
	tag_label.name = "CardTagLabel"
	tag_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tag_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	head.add_child(tag_label)
	var cost_label := UITheme.label(String(card_data.get("cost_text", "")), UITheme.FONT_SMALL, UITheme.COLOR_GOLD)
	cost_label.name = "CardCostLabel"
	head.add_child(cost_label)
	var desc := UITheme.label(String(card_data.get("desc", "")), UITheme.FONT_SMALL, UITheme.COLOR_DIM)
	desc.name = "CardDescLabel"
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc.max_lines_visible = 3
	content.add_child(desc)
	return card


## 一行商店货：左边「档位 · 名称 + 说明（两行）」占满，右边价钱和操作按钮
func _build_shop_row(row_data: Dictionary, selling: bool) -> HBoxContainer:
	var row_id := String(row_data.get("id", ""))
	var row := HBoxContainer.new()
	row.name = "Row_%s_%s" % [_current_tab, row_id]
	row.custom_minimum_size = Vector2(0.0, 60.0)
	row.add_theme_constant_override("separation", 4)
	var info := VBoxContainer.new()
	info.name = "RowInfo"
	info.add_theme_constant_override("separation", 2)
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(info)
	var title_text := String(row_data.get("name", ""))
	var tag := String(row_data.get("tag", ""))
	if tag != "":
		title_text = "%s · %s" % [tag, title_text]
	var title := UITheme.label(title_text, UITheme.FONT_SMALL,
		row_data.get("tag_color", UITheme.COLOR_TEXT))
	title.name = "RowTitleLabel"
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	info.add_child(title)
	var desc := UITheme.label(String(row_data.get("desc", "")), UITheme.FONT_SMALL, UITheme.COLOR_DIM)
	desc.name = "RowDescLabel"
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc.max_lines_visible = 2
	info.add_child(desc)
	var price := UITheme.label(String(row_data.get("price_text", "")), UITheme.FONT_BODY,
		UITheme.COLOR_GOOD if selling else UITheme.COLOR_TEXT)
	price.name = "RowPriceLabel"
	price.custom_minimum_size = Vector2(80.0, 0.0)
	price.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	price.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(price)
	var action := UITheme.button(String(row_data.get("action_label", "")), UITheme.FONT_SMALL)
	action.name = "RowAction_%s_%s" % [_current_tab, row_id]
	action.custom_minimum_size = Vector2(64.0, 28.0)
	action.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	action.disabled = bool(row_data.get("disabled", false))
	action.tooltip_text = String(row_data.get("disabled_reason", ""))
	action.pressed.connect(func() -> void:
		if not action.disabled:
			action_requested.emit(_current_tab, row_id))
	row.add_child(action)
	return row
