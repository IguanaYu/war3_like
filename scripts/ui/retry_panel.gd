extends Control
## "这一波没守住"面板（V3-19B）：友军主基地倒下、有存档点、且那一波已经出发的时候，
## 关卡暂停战场并弹出本面板。两个按钮：回到存档点重打（不结算功勋，壳用存档重开一局）、
## 放弃本局（走原来的失败结算，删掉这一关的存档）。挂在 HUD 下面（照 pause_menu 的挂法），
## 战场暂停了按钮也点得动。

const UITheme := preload("res://scripts/ui/ui_theme.gd")

signal rollback_requested
signal give_up_requested


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP


func _ready() -> void:
	theme = UITheme.build()
	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)
	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var panel := PanelContainer.new()
	panel.name = "Panel"
	panel.custom_minimum_size = Vector2(520.0, 0.0)
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.name = "Box"
	box.add_theme_constant_override("separation", 12)
	panel.add_child(box)
	# 标题（红字）和两句说明
	var title := UITheme.label("这一波没守住", UITheme.FONT_HUGE, UITheme.COLOR_BAD)
	title.name = "Title"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)
	var wave_line := UITheme.label("", UITheme.FONT_BODY)
	wave_line.name = "WaveLine"
	wave_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(wave_line)
	var ask_line := UITheme.label("", UITheme.FONT_BODY)
	ask_line.name = "AskLine"
	ask_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(ask_line)
	# 两个按钮（绿 / 灰，各 120 宽）
	var row := HBoxContainer.new()
	row.name = "Buttons"
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 16)
	box.add_child(row)
	var retry := UITheme.button("回到存档点重打", UITheme.FONT_BODY, 120.0)
	retry.name = "RetryButton"
	retry.add_theme_color_override("font_color", UITheme.COLOR_GOOD)
	retry.pressed.connect(func() -> void:
		rollback_requested.emit()
		queue_free())
	row.add_child(retry)
	var give_up := UITheme.button("放弃本局", UITheme.FONT_BODY, 120.0)
	give_up.name = "GiveUpButton"
	give_up.add_theme_color_override("font_color", Color(0.7, 0.7, 0.68))
	give_up.pressed.connect(func() -> void:
		give_up_requested.emit()
		queue_free())
	row.add_child(give_up)


## 填上两句说明并弹出来：wave_text 是"没守住的是哪一波"，checkpoint_text 是存档点的时刻
func show_panel(wave_text: String, checkpoint_text: String) -> void:
	(get_node("Center/Panel/Box/WaveLine") as Label).text = wave_text
	(get_node("Center/Panel/Box/AskLine") as Label).text = \
		"回到存档点（%s）重打，还是放弃这一局？" % checkpoint_text
	visible = true
