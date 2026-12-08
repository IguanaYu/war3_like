extends Control
## 养成画面（PR8）：解锁和选择英雄。天赋和装备的三列界面随 V3-15 天赋树撤掉，
## 第 3 小块按五棵树重写；这里先留着英雄列，让壳场景照常能进能出。

const UITheme := preload("res://scripts/ui/ui_theme.gd")

signal back_requested
signal changed              # 功勋或选择变了，别的画面上的数字要跟着改

var _merit_label: Label
var _hero_box: VBoxContainer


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
	var page := MarginContainer.new()
	page.name = "Page"
	page.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		page.add_theme_constant_override(side, 24)
	bg.add_child(page)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 16)
	page.add_child(column)
	# 顶上一行：标题、功勋、返回
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 16)
	column.add_child(header)
	header.add_child(UITheme.label("养成", UITheme.FONT_HUGE, UITheme.COLOR_GOLD))
	_merit_label = UITheme.label("", UITheme.FONT_TITLE, UITheme.COLOR_GOLD)
	_merit_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_merit_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header.add_child(_merit_label)
	var back := UITheme.button("返回", UITheme.FONT_BODY, 120.0)
	back.name = "BackButton"
	back.pressed.connect(func() -> void: back_requested.emit())
	header.add_child(back)
	# 简介换行或内容重建时，滚动区吸收高度变化，外层页面仍随窗口布局。
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(scroll)
	var body := HBoxContainer.new()
	body.name = "Body"
	body.add_theme_constant_override("separation", 16)
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(body)
	_hero_box = _column(body, "英雄")


## 一列：一个面板，标题在上，内容区在下面。返回内容区
func _column(parent: Control, title: String) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(380.0, 0.0)
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)
	box.add_child(UITheme.label(title, UITheme.FONT_TITLE))
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 8)
	box.add_child(rows)
	return rows


## 按存档重画英雄列
func refresh() -> void:
	_merit_label.text = "功勋 %d" % SaveData.merits
	_rebuild(_hero_box, _hero_rows())


## 换掉一列的内容。旧控件用 queue_free：它们多半是刚被点的按钮，正在发信号，不能当场释放
func _rebuild(box: VBoxContainer, rows: Array) -> void:
	for child in box.get_children():
		box.remove_child(child)
		child.queue_free()
	for row in rows:
		box.add_child(row)


# ---------------------------------------------------------------------------
# 英雄
# ---------------------------------------------------------------------------

func _hero_rows() -> Array:
	var rows: Array = []
	for key in DataRegistry.meta_heroes:
		var data: Dictionary = DataRegistry.meta_heroes[key]
		var hero_name := String(data.get("name_cn", key))
		var row := VBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		var top := HBoxContainer.new()
		row.add_child(top)
		var unlocked := SaveData.is_hero_unlocked(key)
		var selected: bool = SaveData.selected_hero == key
		var name_label := UITheme.label(hero_name, UITheme.FONT_BODY, UITheme.COLOR_TEXT if unlocked else UITheme.COLOR_DIM)
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		top.add_child(name_label)
		top.add_child(UITheme.label("已选择" if selected else ("" if unlocked else "未解锁"), UITheme.FONT_SMALL,
			UITheme.COLOR_GOOD if selected else UITheme.COLOR_BAD))
		var desc := UITheme.label(String(data.get("desc", "")), UITheme.FONT_SMALL, UITheme.COLOR_DIM)
		desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		row.add_child(desc)
		var button := UITheme.button("", UITheme.FONT_SMALL)
		button.name = "Hero_" + key
		button.custom_minimum_size = Vector2(0.0, 28.0)
		if selected:
			button.text = "下一局就用他"
			button.disabled = true
		elif unlocked:
			button.text = "选择"
			button.pressed.connect(func() -> void:
				_after_change(SaveData.select_hero(key)))
		else:
			var cost := int(data.get("cost", 0))
			button.text = "解锁（%d 功勋）" % cost
			button.disabled = SaveData.merits < cost
			button.pressed.connect(func() -> void:
				_after_change(SaveData.unlock_hero(key)))
		row.add_child(button)
		rows.append(row)
	return rows


## 买了东西之后：通知别人、重画
func _after_change(saved: bool) -> void:
	if not saved:
		_merit_label.text = "功勋 %d　保存失败，请重试" % SaveData.merits
		return
	changed.emit()
	refresh()


## 测试和截图用
func merit_text() -> String:
	return _merit_label.text


func button_count(prefix: String) -> int:
	var n := 0
	for node in find_children(prefix + "*", "Button", true, false):
		n += 1
	return n


func find_button(button_name: String) -> Button:
	return find_child(button_name, true, false) as Button
