extends Control
## 暂停菜单（PR7）：Esc 呼出。打开时暂停整棵场景树（逻辑和游戏时钟都停），菜单自己照常响应。
## 按钮只发信号：继续、重新开始、返回关卡选择。后两个由游戏流程壳（shell.gd）处理。
## 显示关卡目标、简报和操作说明。

const UITheme := preload("res://scripts/ui/ui_theme.gd")

signal resumed
signal restart_requested
signal quit_requested
signal save_requested       # “保存并退出”（V3-19B）：把这一局存到本地再回选关画面，由 shell.gd 处理

var is_open: bool = false
var level_label: Label
var objective_label: Label
var briefing_label: Label
var _help_text: String = ""


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false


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
	panel.custom_minimum_size = Vector2(408.0, 0.0)
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)
	box.add_child(UITheme.label("暂停", UITheme.FONT_HUGE))
	level_label = UITheme.label("", UITheme.FONT_TITLE, UITheme.COLOR_GOLD)
	level_label.name = "LevelLabel"
	box.add_child(level_label)
	objective_label = UITheme.label("")
	objective_label.name = "ObjectiveLabel"
	objective_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(objective_label)
	briefing_label = UITheme.label("", UITheme.FONT_SMALL, UITheme.COLOR_DIM)
	briefing_label.name = "BriefingLabel"
	briefing_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(briefing_label)
	var resume := UITheme.button("继续", UITheme.FONT_BODY, 256.0)
	resume.pressed.connect(close)
	box.add_child(resume)
	# 保存并退出（V3-19B）：存档时树是暂停着的，capture() 只读状态，不依赖帧在走
	var save_quit := UITheme.button("保存并退出", UITheme.FONT_BODY, 256.0)
	save_quit.name = "SaveQuitButton"
	save_quit.pressed.connect(func() -> void: save_requested.emit())
	box.add_child(save_quit)
	var restart := UITheme.button("重新开始", UITheme.FONT_BODY, 256.0)
	restart.pressed.connect(func() -> void: restart_requested.emit())
	box.add_child(restart)
	var quit := UITheme.button("返回关卡选择", UITheme.FONT_BODY, 256.0)
	quit.pressed.connect(func() -> void: quit_requested.emit())
	box.add_child(quit)
	# 完整的按键提示（V3-22）：HUD 在把菜单加进场景树之前用 set_help_text() 设好
	if _help_text != "":
		var help := UITheme.label(_help_text, UITheme.FONT_SMALL, UITheme.COLOR_DIM)
		help.name = "Help"
		box.add_child(help)


## 完整的按键提示。HUD 在 add_child 之前调；要在 _ready() 里建，所以先存着
func set_help_text(text: String) -> void:
	_help_text = text


## 菜单里显示的按键提示；测试用
func help_text() -> String:
	return _help_text


func open() -> void:
	if is_open:
		return
	is_open = true
	visible = true
	get_tree().paused = true


func close() -> void:
	if not is_open:
		return
	is_open = false
	visible = false
	get_tree().paused = false
	resumed.emit()
