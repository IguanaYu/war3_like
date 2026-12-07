extends Control
## 结算压在停住的战场上。按结果和存档状态决定默认操作。

const UITheme := preload("res://scripts/ui/ui_theme.gd")

signal next_requested
signal retry_requested
signal quit_requested
signal save_requested

var _title: Label
var _level: Label
var _stats: Label
var _merit_label: Label
var _next_button: Button
var _retry_button: Button
var _quit_button: Button
var _save_button: Button
var _save_warning: Label
var next_level_key := ""


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false


func _ready() -> void:
	theme = UITheme.build()
	var dim := ColorRect.new()
	dim.color = Color("#070f12b8")
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var panel := UITheme.menu_panel()
	panel.custom_minimum_size.x = 560.0
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	panel.add_child(box)
	_title = UITheme.menu_label("", UITheme.FONT_HUGE)
	box.add_child(_title)
	_level = UITheme.menu_label("", UITheme.FONT_TITLE)
	box.add_child(_level)
	_merit_label = UITheme.menu_label("", UITheme.FONT_TITLE, UITheme.MENU_GOLD)
	box.add_child(_merit_label)
	_save_warning = UITheme.menu_label("离开将放弃本局进度。", UITheme.FONT_BODY, Color("#ffad9a"))
	_save_warning.hide()
	box.add_child(_save_warning)
	box.add_child(HSeparator.new())
	_stats = UITheme.menu_label("", UITheme.FONT_BODY, UITheme.MENU_MUTED)
	_stats.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_stats)

	var buttons := HBoxContainer.new()
	buttons.name = "Buttons"
	buttons.add_theme_constant_override("separation", 8)
	box.add_child(buttons)
	_save_button = UITheme.menu_button("重试保存", UITheme.MENU_PRIMARY, 112.0)
	_save_button.name = "SaveButton"
	_save_button.pressed.connect(func() -> void: save_requested.emit())
	buttons.add_child(_save_button)
	_next_button = UITheme.menu_button("下一关", UITheme.MENU_PRIMARY, 104.0)
	_next_button.name = "NextButton"
	_next_button.pressed.connect(func() -> void: next_requested.emit())
	buttons.add_child(_next_button)
	_retry_button = UITheme.menu_button("再试一次", UITheme.MENU_SECONDARY, 104.0)
	_retry_button.name = "RetryButton"
	_retry_button.pressed.connect(func() -> void: retry_requested.emit())
	buttons.add_child(_retry_button)
	_quit_button = UITheme.menu_button("返回关卡选择", UITheme.MENU_QUIET, 144.0)
	_quit_button.name = "QuitButton"
	_quit_button.pressed.connect(func() -> void: quit_requested.emit())
	buttons.add_child(_quit_button)


func show_result(result: String, stats: Dictionary, merit_gain: int, level: Dictionary, next_key: String) -> void:
	next_level_key = next_key
	var victory := result == "victory"
	_title.text = "胜 利" if victory else "失 败"
	_title.add_theme_color_override("font_color", Color("#b9d6a1") if victory else Color("#ffad9a"))
	_level.text = "%s  ·  %s" % [String(level.get("name_cn", "")), UITheme.clock(float(stats.get("time", 0.0)))]
	_stats.text = "%s Lv%d  ·  击杀 %d  ·  清营 %d / %d" % [
		String(stats.get("hero_name", "")), int(stats.get("hero_level", 1)), int(stats.get("kills", 0)),
		int(stats.get("camps_cleared", 0)), int(stats.get("camps_total", 0))]
	var saved := merit_gain >= 0
	var has_next := victory and not next_key.is_empty()
	_merit_label.text = "功勋 +%d" % merit_gain if saved else "保存失败"
	_merit_label.add_theme_color_override("font_color", UITheme.MENU_GOLD if saved else Color("#ffad9a"))
	_save_warning.visible = not saved
	_save_button.visible = not saved
	_next_button.visible = has_next
	_next_button.theme_type_variation = UITheme.MENU_PRIMARY if saved else UITheme.MENU_SECONDARY
	_retry_button.theme_type_variation = UITheme.MENU_PRIMARY if saved and not has_next else UITheme.MENU_SECONDARY
	var actions: Array[Button] = []
	if not saved:
		actions.append(_save_button)
	if has_next:
		actions.append(_next_button)
	actions.append(_retry_button)
	actions.append(_quit_button)
	UITheme.loop_menu_focus(actions, false)
	visible = true
	actions[0].grab_focus()


func title_text() -> String:
	return _title.text


func merit_text() -> String:
	return _merit_label.text + "，离开将放弃本局进度" if _save_warning.visible else _merit_label.text
