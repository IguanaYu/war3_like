class_name RailPanel
extends Control
## 底栏的商店和三选一，和查看卡、详情面板共享位置。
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
var _body_box: GridContainer
var _footer_row: HBoxContainer
var _footer_label: Label


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS    # 暂停时也能用
	mouse_filter = Control.MOUSE_FILTER_STOP   # 点在它身上不会穿到世界
	mouse_force_pass_scroll_events = false
	visible = false


func _ready() -> void:
	theme = UITheme.build()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	clip_contents = true

	var panel := PanelContainer.new()
	panel.name = "Panel"
	var style := UITheme.panel_box(Color(0.07, 0.08, 0.1), Color(0.5, 0.4, 0.22))
	style.set_content_margin_all(4)
	panel.add_theme_stylebox_override("panel", style)
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(panel)
	var box := VBoxContainer.new()
	box.name = "Box"
	box.add_theme_constant_override("separation", 4)
	panel.add_child(box)

	# 标题、页签或待选进度共用一行，下方留给正文。
	var header := HBoxContainer.new()
	header.name = "Header"
	header.add_theme_constant_override("separation", 4)
	box.add_child(header)
	var title_row := HBoxContainer.new()
	title_row.name = "TitleRow"
	title_row.add_theme_constant_override("separation", 4)
	title_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title_row)
	var titles := HBoxContainer.new()
	titles.name = "Titles"
	titles.add_theme_constant_override("separation", 4)
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	titles.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_row.add_child(titles)
	_title_label = UITheme.label("", UITheme.FONT_BODY, UITheme.COLOR_GOLD)
	_title_label.name = "TitleLabel"
	_title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	titles.add_child(_title_label)
	_subtitle_label = UITheme.label("", UITheme.FONT_SMALL, UITheme.COLOR_DIM)
	_subtitle_label.name = "SubtitleLabel"
	_subtitle_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_subtitle_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_subtitle_label.visible = false
	titles.add_child(_subtitle_label)

	_footer_row = HBoxContainer.new()
	_footer_row.name = "FooterRow"
	_footer_row.add_theme_constant_override("separation", 4)
	header.add_child(_footer_row)
	var close_button := UITheme.compact_button("关闭", UITheme.FONT_SMALL)
	close_button.name = "CloseButton"
	close_button.custom_minimum_size = Vector2(44.0, 24.0)
	close_button.pressed.connect(close)
	header.add_child(close_button)

	_body_scroll = ScrollContainer.new()
	_body_scroll.name = "BodyScroll"
	_body_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_body_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body_scroll.follow_focus = true
	box.add_child(_body_scroll)
	_body_box = GridContainer.new()
	_body_box.name = "BodyBox"
	_body_box.add_theme_constant_override("h_separation", 4)
	_body_box.add_theme_constant_override("v_separation", 12)
	_body_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body_scroll.add_child(_body_box)


func is_open() -> bool:
	return _open


## 三选一（06 技能卡、08 队友科技用）。request 结构见 V3-05 规格 3.4 节
func show_choices(request: Dictionary) -> void:
	_clear_content()
	_open = true
	_mode = "choices"
	_request = request.duplicate(true)
	_title_label.text = String(_request.get("title", ""))
	_title_label.tooltip_text = ""
	_title_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var subtitle := String(_request.get("subtitle", ""))
	_subtitle_label.text = subtitle
	_subtitle_label.visible = subtitle != ""
	_body_box.columns = 3
	_body_box.add_theme_constant_override("h_separation", 4)
	for card_data in _request.get("cards", []):
		_body_box.add_child(_build_choice_card(card_data))
	var progress := UITheme.label(String(_request.get("progress", "")), UITheme.FONT_SMALL, UITheme.COLOR_DIM)
	progress.name = "ProgressLabel"
	progress.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_footer_row.add_child(progress)
	var later := UITheme.compact_button(String(_request.get("later_text", "稍后再选")), UITheme.FONT_SMALL)
	later.name = "LaterButton"
	later.custom_minimum_size = Vector2(64.0, 24.0)
	later.disabled = not bool(_request.get("later_enabled", true))
	later.pressed.connect(func() -> void: later_requested.emit())
	_footer_row.add_child(later)
	visible = true


## 当前货架的等级。抽屉关着或显示三选一时为 0。
func shop_level() -> int:
	return int(_request.get("level", 0)) if _mode == "shop" else 0


## 余额决定购买按钮能不能按。即使没升级，清营后也得核对。
func shop_gold() -> int:
	return int(_request.get("wallet", 0))


## 等级、余额不变时，只更新提示，不打断滚动和选中的页签。
func set_level_tip(tip: String) -> void:
	if _title_label.tooltip_text != tip:
		_title_label.tooltip_text = tip


## 只改页脚那一句（V4-08 雇佣兵倒计时每秒变，不重建整页、不拆按钮）
func set_footer_text(text: String) -> void:
	if _mode == "shop":
		_request["footer_text"] = text
	if _footer_label != null and is_instance_valid(_footer_label) and _footer_label.text != text:
		_footer_label.text = text


## 抽屉正在显示的商店请求（副本；界面用来比较批号、余量、价格有没有变）
func shop_request() -> Dictionary:
	return _request.duplicate(true)


## 商店。request 是 shops.hero_shop_request() 的那个字典；
## 抽屉开着再调一次（买了东西以后刷新）保持当前页签
func show_shop(request: Dictionary) -> void:
	_clear_content()
	_open = true
	_mode = "shop"
	_request = request.duplicate(true)
	# 中立建筑带等级（V4-07）：标题写“英雄商店 · 2 级 · 金币 N”，悬停看还差多少升下一级
	var level := shop_level()
	_title_label.mouse_filter = Control.MOUSE_FILTER_STOP if level > 0 else Control.MOUSE_FILTER_IGNORE
	if level > 0:
		_title_label.text = "%s · %d 级 · 金币 %d" % [String(_request.get("title", "")), level, int(_request.get("wallet", 0))]
		_title_label.tooltip_text = String(_request.get("level_tip", ""))
	else:
		_title_label.text = "%s · 金币 %d" % [String(_request.get("title", "")), int(_request.get("wallet", 0))]
		_title_label.tooltip_text = ""
	_subtitle_label.visible = false
	_body_box.columns = 2
	_body_box.add_theme_constant_override("h_separation", 12)
	var tabs: Array = _request.get("tabs", [])
	var tab_ids: Array = []
	for tab in tabs:
		tab_ids.append(String(tab.get("id", "")))
	if not tab_ids.has(_current_tab):
		_current_tab = String(tab_ids[0]) if not tab_ids.is_empty() else ""
	var group := ButtonGroup.new()
	for tab in tabs:
		var tab_id := String(tab.get("id", ""))
		var tab_button := UITheme.compact_button(String(tab.get("label", tab_id)), UITheme.FONT_SMALL)
		tab_button.name = "Tab_%s" % tab_id
		tab_button.toggle_mode = true
		tab_button.button_group = group
		tab_button.custom_minimum_size = Vector2(52.0, 24.0)
		tab_button.button_pressed = tab_id == _current_tab
		tab_button.pressed.connect(_set_shop_tab.bind(tab_id))
		_footer_row.add_child(tab_button)
	var footer_text := String(_request.get("footer_text", ""))
	var footer := UITheme.label(footer_text, UITheme.FONT_SMALL, UITheme.COLOR_DIM)
	footer.name = "FooterLabel"
	footer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	footer.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	footer.custom_minimum_size.x = 112.0 if not footer_text.is_empty() else 0.0
	footer.mouse_filter = Control.MOUSE_FILTER_STOP
	footer.tooltip_text = String(_request.get("footer_tip", footer_text))
	_footer_row.add_child(footer)
	_footer_label = footer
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
	_footer_label = null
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


## 三张卡并排，悬停可读完整说明。
func _build_choice_card(card_data: Dictionary) -> Button:
	var card_id := String(card_data.get("id", ""))
	var card := UITheme.compact_button("", UITheme.FONT_SMALL)
	card.name = "ChoiceCard_%s" % card_id
	card.custom_minimum_size = Vector2(0.0, 40.0)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.disabled = bool(card_data.get("disabled", false))
	var desc_text := String(card_data.get("desc", ""))
	var reason := String(card_data.get("disabled_reason", ""))
	var cost_text := String(card_data.get("cost_text", ""))
	card.tooltip_text = desc_text if reason.is_empty() else reason
	card.pressed.connect(func() -> void:
		if not card.disabled:
			choice_made.emit(card_id))
	var content := VBoxContainer.new()
	content.name = "CardContent"
	content.set_anchors_preset(Control.PRESET_FULL_RECT)
	content.offset_left = 4.0
	content.offset_right = -4.0
	content.offset_top = 4.0
	content.offset_bottom = -4.0
	content.add_theme_constant_override("separation", 0)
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
	var tag_label := UITheme.label(head_text, UITheme.FONT_SMALL,
		card_data.get("tag_color", UITheme.COLOR_TEXT))
	tag_label.name = "CardTagLabel"
	tag_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tag_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	head.add_child(tag_label)
	var cost_label := UITheme.label(cost_text, UITheme.FONT_SMALL, UITheme.COLOR_GOLD)
	cost_label.name = "CardCostLabel"
	cost_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	cost_label.visible = not cost_text.is_empty()
	content.add_child(cost_label)
	var desc := UITheme.label(desc_text, UITheme.FONT_SMALL, UITheme.COLOR_DIM)
	desc.name = "CardDescLabel"
	desc.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	desc.visible = cost_text.is_empty()
	content.add_child(desc)
	return card


## 商店每行显示名称、说明、价格和操作。更多货品上下滚动。
func _build_shop_row(row_data: Dictionary, selling: bool) -> HBoxContainer:
	var row_id := String(row_data.get("id", ""))
	var row := HBoxContainer.new()
	row.name = "Row_%s_%s" % [_current_tab, row_id]
	row.custom_minimum_size = Vector2(0.0, 36.0)
	row.add_theme_constant_override("separation", 4)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var info := VBoxContainer.new()
	info.name = "RowInfo"
	info.add_theme_constant_override("separation", 0)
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
	# 英雄已经带着几件的（V4-05 起能重复买）：写在第二行说明的前面——“已有 2 · 力量 +6”。
	# 标题行放不下这个后缀（V3-23 的底栏里只有二百来像素宽，会被截成“已有…”）
	var desc_text := String(row_data.get("desc", ""))
	var owned := int(row_data.get("owned", 0))
	if owned > 0:
		desc_text = "已有 %d · %s" % [owned, desc_text]
	var desc := UITheme.label(desc_text, UITheme.FONT_SMALL, UITheme.COLOR_DIM)
	desc.name = "RowDescLabel"
	desc.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	info.add_child(desc)
	var price := UITheme.label(String(row_data.get("price_text", "")), UITheme.FONT_BODY,
		UITheme.COLOR_GOOD if selling else UITheme.COLOR_TEXT)
	price.name = "RowPriceLabel"
	price.custom_minimum_size = Vector2(52.0, 0.0)
	price.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	price.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(price)
	var action := UITheme.compact_button(String(row_data.get("action_label", "")), UITheme.FONT_SMALL)
	action.name = "RowAction_%s_%s" % [_current_tab, row_id]
	action.custom_minimum_size = Vector2(44.0, 24.0)
	action.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	action.disabled = bool(row_data.get("disabled", false))
	var reason := String(row_data.get("disabled_reason", ""))
	action.tooltip_text = desc.text if reason.is_empty() else reason
	action.pressed.connect(func() -> void:
		if not action.disabled:
			action_requested.emit(_current_tab, row_id))
	row.add_child(action)
	return row
