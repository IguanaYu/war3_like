extends Control
## 结算画面（PR7）：胜利或失败、这一关的数字、拿到的功勋，三个按钮：下一关 / 再来一次 / 返回关卡选择。
## 显示的时候整棵场景树是暂停的，所以本节点是 ALWAYS 处理，画面就压在停住的战场上。

const UITheme := preload("res://scripts/ui/ui_theme.gd")

signal next_requested
signal retry_requested
signal quit_requested
signal save_requested

var _title: Label
var _lines: VBoxContainer
var _advice: VBoxContainer
var _merit_label: Label
var _next_button: Button
var _save_button: Button
var next_level_key := ""


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false


func _ready() -> void:
	theme = UITheme.build()
	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0, 0, 0, 0.55)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)
	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(480.0, 0.0)
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	panel.add_child(box)
	_title = UITheme.label("", UITheme.FONT_HUGE)
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_title)
	_lines = VBoxContainer.new()
	_lines.add_theme_constant_override("separation", 4)
	box.add_child(_lines)
	_advice = VBoxContainer.new()
	_advice.add_theme_constant_override("separation", 4)
	_advice.visible = false
	box.add_child(_advice)
	var merit_row := HBoxContainer.new()
	merit_row.alignment = BoxContainer.ALIGNMENT_CENTER
	merit_row.add_theme_constant_override("separation", 8)
	box.add_child(merit_row)
	_merit_label = UITheme.label("", UITheme.FONT_TITLE, UITheme.COLOR_GOLD)
	_merit_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	merit_row.add_child(_merit_label)
	_save_button = UITheme.button("重试保存", UITheme.FONT_BODY, 120.0)
	_save_button.name = "SaveButton"
	_save_button.pressed.connect(func() -> void: save_requested.emit())
	_save_button.hide()
	merit_row.add_child(_save_button)
	var buttons := HBoxContainer.new()
	buttons.name = "Buttons"
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	buttons.add_theme_constant_override("separation", 12)
	box.add_child(buttons)
	_next_button = UITheme.button("下一关", UITheme.FONT_BODY, 120.0)
	_next_button.name = "NextButton"
	_next_button.pressed.connect(func() -> void: next_requested.emit())
	buttons.add_child(_next_button)
	var retry := UITheme.button("再来一次", UITheme.FONT_BODY, 120.0)
	retry.name = "RetryButton"
	retry.pressed.connect(func() -> void: retry_requested.emit())
	buttons.add_child(retry)
	var quit := UITheme.button("返回关卡选择", UITheme.FONT_BODY, 152.0)
	quit.name = "QuitButton"
	quit.pressed.connect(func() -> void: quit_requested.emit())
	buttons.add_child(quit)


## 显示结算。stats 是 main.gd 的 get_result_stats()，merit_gain 是这次拿到的功勋，
## next_level_key 为空表示没有下一关（或下一关没解锁）
func show_result(result: String, stats: Dictionary, merit_gain: int, level: Dictionary, next_key: String) -> void:
	next_level_key = next_key
	var victory := result == "victory"
	_title.text = "胜 利" if victory else "失 败"
	_title["theme_override_colors/font_color"] = UITheme.COLOR_GOOD if victory else UITheme.COLOR_BAD
	for child in _lines.get_children():
		_lines.remove_child(child)
		child.queue_free()
	_add_line("%s   用时 %s" % [String(level.get("name_cn", "")), UITheme.clock(float(stats.get("time", 0.0)))])
	_add_line("英雄 %s  Lv%d   击杀 %d" % [String(stats.get("hero_name", "")), int(stats.get("hero_level", 1)), int(stats.get("kills", 0))])
	_add_line("清掉的营地 %d / %d" % [int(stats.get("camps_cleared", 0)), int(stats.get("camps_total", 0))])
	var saved := merit_gain >= 0
	_merit_label.text = "功勋 +%d" % merit_gain if saved else "保存失败，离开将放弃本局进度"
	_merit_label.add_theme_color_override("font_color", UITheme.COLOR_GOLD if saved else UITheme.COLOR_BAD)
	_save_button.visible = not saved
	_next_button.visible = victory and next_key != ""
	visible = true
	for child in _advice.get_children():
		_advice.remove_child(child)
		child.queue_free()
	_advice.visible = not victory
	if not victory:
		_add_advice("差一点什么", UITheme.COLOR_DIM)
		var next := int(stats.get("next_key_level", 0))
		if next > 0:
			_add_advice("离 %d 级还差 %d 经验" % [next, int(stats.get("xp_to_key_level", 0.0))], UITheme.COLOR_TEXT)
		else:
			_add_advice("能学大招的等级都到了", UITheme.COLOR_TEXT)
		var lost := String(stats.get("lost_wave", ""))
		_add_advice("没守住：%s" % lost if lost != "" else "主基地不是被波次打掉的", UITheme.COLOR_TEXT)
		_add_advice("这局的钱：给自己 %d，给队友 %d" % [int(stats.get("spent_self", 0)), int(stats.get("spent_ally", 0))], UITheme.COLOR_TEXT)
		_add_advice("想换个打法再试一次吗", UITheme.COLOR_DIM)


func _add_line(text: String) -> void:
	var l := UITheme.label(text, UITheme.FONT_BODY)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_lines.add_child(l)


func _add_advice(text: String, color: Color) -> void:
	var l := UITheme.label(text, UITheme.FONT_BODY, color)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_advice.add_child(l)


func title_text() -> String:
	return _title.text


func merit_text() -> String:
	return _merit_label.text
