extends Control
## 选择关卡（PR7）：每个关卡一张卡片——关名、标签、通关情况、简介、开始按钮。
## 没解锁的关卡卡片变灰、按钮不能点。数据来自 data/levels.json，解锁情况来自 SaveData。
## 每次显示之前调 refresh()，刚通关解锁的下一关才会亮起来。

const UITheme := preload("res://scripts/ui/ui_theme.gd")
const LevelBuilder := preload("res://scripts/systems/level_builder.gd")

signal level_chosen(level_key: String)
signal back_requested
signal meta_requested         # PR8：去养成画面

const CARD_WIDTH := 360.0
const LOCKED := "未解锁"

var _cards: HBoxContainer
var _merit_label: Label
var _load_error_label: Label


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
	page.add_theme_constant_override("margin_left", 24)
	page.add_theme_constant_override("margin_right", 24)
	page.add_theme_constant_override("margin_top", 16)
	page.add_theme_constant_override("margin_bottom", 16)
	bg.add_child(page)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 16)
	page.add_child(column)
	# 顶上一行：标题、功勋、返回
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 16)
	column.add_child(header)
	header.add_child(UITheme.label("选择关卡", UITheme.FONT_HUGE, UITheme.COLOR_GOLD))
	_merit_label = UITheme.label("", UITheme.FONT_BODY, UITheme.COLOR_GOLD)
	_merit_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_merit_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header.add_child(_merit_label)
	var meta := UITheme.button("养成", UITheme.FONT_BODY, 80.0)
	meta.name = "MetaButton"
	meta.pressed.connect(func() -> void: meta_requested.emit())
	header.add_child(meta)
	var back := UITheme.button("返回标题", UITheme.FONT_BODY, 120.0)
	back.name = "BackButton"
	back.pressed.connect(func() -> void: back_requested.emit())
	header.add_child(back)
	_load_error_label = UITheme.label("", UITheme.FONT_BODY, UITheme.COLOR_BAD)
	_load_error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_load_error_label.hide()
	column.add_child(_load_error_label)
	# 关卡卡片横着排，整排竖直居中
	var cards_center := CenterContainer.new()
	cards_center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	cards_center.mouse_filter = Control.MOUSE_FILTER_PASS
	column.add_child(cards_center)
	_cards = HBoxContainer.new()
	_cards.name = "Cards"
	_cards.add_theme_constant_override("separation", 16)
	cards_center.add_child(_cards)


## 按照 data/levels.json 和存档重画卡片
func show_load_error(reason: String) -> void:
	_load_error_label.text = "无法开始关卡。%s" % reason if not reason.is_empty() else ""
	_load_error_label.visible = not reason.is_empty()


func refresh() -> void:
	var hero_name := String(DataRegistry.get_hero_meta(SaveData.selected_hero).get("name_cn", SaveData.selected_hero))
	_merit_label.text = "功勋 %d      下一局的英雄：%s" % [SaveData.merits, hero_name]
	for child in _cards.get_children():
		child.queue_free()
	for key in LevelBuilder.level_keys():
		_cards.add_child(_make_card(DataRegistry.get_level(key)))


func _make_card(level: Dictionary) -> Control:
	var key := String(level.get("key", ""))
	var unlocked := SaveData.is_level_unlocked(key)
	var record: Dictionary = SaveData.best_result(key)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(CARD_WIDTH, 380.0)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)
	var title := UITheme.label("第 %d 关 · %s" % [int(level.get("order", 0)), String(level.get("name_cn", ""))], UITheme.FONT_TITLE)
	box.add_child(title)
	var tag := "%s关" % String(level.get("tag", ""))
	if not unlocked:
		tag += "   " + LOCKED
	elif not record.is_empty():
		tag += "   已通关"
		if record.has("time"):
			tag += " · 最快 %s" % UITheme.clock(float(record["time"]))
	else:
		tag += "   可挑战"
	box.add_child(UITheme.label(tag, UITheme.FONT_SMALL, UITheme.COLOR_DIM if unlocked else UITheme.COLOR_BAD))
	var desc := UITheme.label(String(level.get("briefing", "")), UITheme.FONT_BODY)
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	desc.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	box.add_child(desc)
	box.add_child(UITheme.label("奖励：通关 %d 功勋，每清一个营地 %d 功勋" % [
		int(level.get("reward", {}).get("merit_win", 0)), int(level.get("reward", {}).get("merit_per_camp", 0))],
		UITheme.FONT_SMALL, UITheme.COLOR_DIM))
	var start := UITheme.button("开始" if unlocked else LOCKED, UITheme.FONT_BODY, 0.0)
	start.disabled = not unlocked
	start.pressed.connect(func() -> void: level_chosen.emit(key))
	box.add_child(start)
	if not unlocked:
		panel.modulate = Color(0.6, 0.6, 0.6)
	return panel


## 某一关卡片的"开始"按钮；测试和截图用
func card_count() -> int:
	var n := 0
	for child in _cards.get_children():
		if not child.is_queued_for_deletion():
			n += 1
	return n
