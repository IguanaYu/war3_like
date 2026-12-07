extends Control
## 选关画面：左侧预览任意关卡，右侧显示所选关卡的简报与出战按钮。

const UITheme := preload("res://scripts/ui/ui_theme.gd")
const LevelBuilder := preload("res://scripts/systems/level_builder.gd")

signal level_chosen(level_key: String)
signal back_requested
signal meta_requested

var _keys: Array = []
var _choices: Dictionary = {}
var _selected_key := ""
var _merit_label: Label
var _load_error: Label
var _heading: Label
var _status: Label
var _briefing: Label
var _reward: Label
var _hero_label: Label
var _record: Label
var _enter: Button
var _meta: Button
var _back: Button


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP


func _ready() -> void:
	theme = UITheme.build()
	add_child(UITheme.menu_backdrop())
	var shade := ColorRect.new()
	shade.color = Color("#0c1614bc")
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(shade)

	var page := MarginContainer.new()
	page.name = "Page"
	page.set_anchors_preset(Control.PRESET_FULL_RECT)
	page.add_theme_constant_override("margin_left", 64)
	page.add_theme_constant_override("margin_right", 64)
	page.add_theme_constant_override("margin_top", 40)
	page.add_theme_constant_override("margin_bottom", 40)
	add_child(page)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 16)
	page.add_child(column)
	_build_header(column)

	_load_error = UITheme.menu_label("", UITheme.FONT_BODY, Color("#ffad9a"))
	_load_error.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_load_error.hide()
	column.add_child(_load_error)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.follow_focus = true
	column.add_child(scroll)
	var body := HBoxContainer.new()
	body.name = "Campaign"
	body.add_theme_constant_override("separation", 24)
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(body)

	_keys = LevelBuilder.level_keys()
	_build_levels(body)
	_build_briefing(body)


func _build_header(parent: VBoxContainer) -> void:
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 16)
	parent.add_child(header)
	var heading := UITheme.menu_label("选择关卡", UITheme.FONT_HUGE, UITheme.MENU_GOLD)
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header.add_child(heading)
	_merit_label = UITheme.menu_label("", UITheme.FONT_BODY, UITheme.MENU_GOLD)
	_merit_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header.add_child(_merit_label)
	_meta = UITheme.menu_button("英雄与养成")
	_meta.name = "MetaButton"
	_meta.pressed.connect(func() -> void: meta_requested.emit())
	header.add_child(_meta)
	_back = UITheme.menu_button("返回标题", UITheme.MENU_QUIET)
	_back.name = "BackButton"
	_back.pressed.connect(func() -> void: back_requested.emit())
	header.add_child(_back)


func _build_levels(parent: HBoxContainer) -> void:
	var list := VBoxContainer.new()
	list.name = "Levels"
	list.custom_minimum_size.x = 312.0
	list.add_theme_constant_override("separation", 8)
	parent.add_child(list)
	var group := ButtonGroup.new()
	for key in _keys:
		var choice := UITheme.menu_button("", UITheme.MENU_CHOICE, 0.0, UITheme.FONT_TITLE)
		choice.name = "Level_%s" % key
		choice.alignment = HORIZONTAL_ALIGNMENT_LEFT
		choice.custom_minimum_size.y = 64.0
		choice.toggle_mode = true
		choice.button_group = group
		choice.pressed.connect(_select_level.bind(key))
		_choices[key] = choice
		list.add_child(choice)


func _build_briefing(parent: HBoxContainer) -> void:
	var panel := UITheme.menu_panel()
	panel.name = "Briefing"
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	parent.add_child(panel)
	var details := VBoxContainer.new()
	details.add_theme_constant_override("separation", 16)
	panel.add_child(details)
	_status = UITheme.menu_label("", UITheme.FONT_SMALL, UITheme.MENU_GOLD)
	details.add_child(_status)
	_heading = UITheme.menu_label("", UITheme.FONT_HUGE)
	details.add_child(_heading)
	_briefing = UITheme.menu_label("")
	_briefing.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	details.add_child(_briefing)
	details.add_child(HSeparator.new())
	_hero_label = UITheme.menu_label("", UITheme.FONT_BODY, UITheme.MENU_MUTED)
	details.add_child(_hero_label)
	_reward = UITheme.menu_label("", UITheme.FONT_BODY, UITheme.MENU_MUTED)
	_reward.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	details.add_child(_reward)
	_record = UITheme.menu_label("", UITheme.FONT_BODY, UITheme.MENU_MUTED)
	details.add_child(_record)
	_enter = UITheme.menu_button("进入关卡", UITheme.MENU_PRIMARY, 192.0, UITheme.FONT_TITLE)
	_enter.name = "EnterLevelButton"
	_enter.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_enter.pressed.connect(_enter_level)
	details.add_child(_enter)
	for choice in _choices.values():
		choice.focus_neighbor_right = choice.get_path_to(_enter)


func show_load_error(reason: String) -> void:
	_load_error.text = "无法开始关卡。%s" % reason if not reason.is_empty() else ""
	_load_error.visible = not reason.is_empty()


func refresh(preferred_key: String = "") -> void:
	var hero_name := String(DataRegistry.get_hero_meta(SaveData.selected_hero).get("name_cn", SaveData.selected_hero))
	_hero_label.text = "出战英雄  %s" % hero_name
	_merit_label.text = "功勋 %d" % SaveData.merits
	var last_unlocked := ""
	var first_unfinished := ""
	for key in _keys:
		var level: Dictionary = DataRegistry.get_level(key)
		var status := "未解锁"
		if SaveData.is_level_unlocked(key):
			last_unlocked = key
			if SaveData.is_level_cleared(key):
				status = "已通关"
			else:
				status = "可挑战"
				if first_unfinished.is_empty():
					first_unfinished = key
		_choices[key].text = "%02d   %s   ·   %s" % [int(level.get("order", 0)), level.get("name_cn", ""), status]
	if _choices.has(preferred_key):
		_selected_key = preferred_key
	if _selected_key.is_empty():
		_selected_key = first_unfinished if not first_unfinished.is_empty() else last_unlocked
	if _selected_key.is_empty() and not _keys.is_empty():
		_selected_key = _keys[0]
	if _choices.has(_selected_key):
		_show_briefing()
	else:
		_status.text = "没有可用关卡"
		_enter.disabled = true


func _select_level(level_key: String) -> void:
	_selected_key = level_key
	_show_briefing()


func _show_briefing() -> void:
	var choice: Button = _choices[_selected_key]
	choice.button_pressed = true
	_enter.focus_neighbor_left = _enter.get_path_to(choice)
	var level: Dictionary = DataRegistry.get_level(_selected_key)
	var unlocked := SaveData.is_level_unlocked(_selected_key)
	var record: Dictionary = SaveData.best_result(_selected_key)
	var reward: Dictionary = level.get("reward", {})
	_status.text = "%s关  ·  %s" % [level.get("tag", ""), "已通关" if not record.is_empty() else ("可挑战" if unlocked else "未解锁")]
	_heading.text = "第 %d 关 · %s" % [int(level.get("order", 0)), level.get("name_cn", "")]
	_briefing.text = String(level.get("briefing", ""))
	_reward.text = "功勋奖励  通关 %d  ·  每清一个营地 %d" % [int(reward.get("merit_win", 0)), int(reward.get("merit_per_camp", 0))]
	_record.visible = not unlocked or record.has("time")
	if not unlocked:
		var previous_index := _keys.find(_selected_key) - 1
		var previous: Dictionary = DataRegistry.get_level(_keys[previous_index]) if previous_index >= 0 else {}
		_record.text = "通关「%s」后解锁" % previous.get("name_cn", "前一关")
	else:
		_record.text = "最快通关  %s" % UITheme.clock(float(record.get("time", 0.0)))
	_enter.text = "进入关卡" if unlocked else "关卡未解锁"
	_enter.disabled = not unlocked


func _enter_level() -> void:
	if SaveData.is_level_unlocked(_selected_key):
		level_chosen.emit(_selected_key)


func focus_menu(from_meta: bool = false) -> void:
	if from_meta:
		_meta.grab_focus()
	elif not _enter.disabled:
		_enter.grab_focus()
	elif _choices.has(_selected_key):
		_choices[_selected_key].grab_focus()
	else:
		_back.grab_focus()


func card_count() -> int:
	return _choices.size()
