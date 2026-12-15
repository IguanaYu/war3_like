extends Control
## 暂停菜单（PR7）：Esc 呼出。打开时暂停整棵场景树（逻辑和游戏时钟都停），菜单自己照常响应。
## 按钮只发信号：继续、重新开始、返回关卡选择。后两个由游戏流程壳（shell.gd）处理。

const UITheme := preload("res://scripts/ui/ui_theme.gd")

signal resumed
signal restart_requested
signal quit_requested
signal save_requested       # “保存并退出”（V3-19B）：把这一局存到本地再回选关画面，由 shell.gd 处理

var is_open: bool = false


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
	panel.custom_minimum_size = Vector2(272.0, 0.0)
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)
	box.add_child(UITheme.label("暂停", UITheme.FONT_HUGE))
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
