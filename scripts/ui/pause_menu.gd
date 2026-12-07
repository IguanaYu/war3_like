extends Control
## 暂停菜单在战场上方运行。重开和离开都在确认以后才发出请求。

const UITheme := preload("res://scripts/ui/ui_theme.gd")

signal resumed
signal restart_requested
signal quit_requested

var is_open := false
var _actions: VBoxContainer
var _confirm: VBoxContainer
var _resume: Button
var _cancel: Button
var _accept: Button
var _confirm_title: Label
var _confirm_message: Label
var _previous: Button
var _pending_action: Callable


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
	panel.custom_minimum_size.x = 384.0
	center.add_child(panel)

	_actions = VBoxContainer.new()
	_actions.add_theme_constant_override("separation", 12)
	panel.add_child(_actions)
	_actions.add_child(UITheme.menu_label("游戏暂停", UITheme.FONT_HUGE, UITheme.MENU_GOLD))
	_resume = UITheme.menu_button("继续本局", UITheme.MENU_PRIMARY)
	_resume.name = "ResumeButton"
	_resume.pressed.connect(close)
	_actions.add_child(_resume)
	var restart := UITheme.menu_button("重新开始")
	restart.name = "RestartButton"
	restart.pressed.connect(func() -> void:
		_ask("重新开始这关？", "你会回到本关开局。", "重新开始", restart_requested.emit, restart))
	_actions.add_child(restart)
	var quit := UITheme.menu_button("返回关卡选择", UITheme.MENU_QUIET)
	quit.name = "QuitButton"
	quit.pressed.connect(func() -> void:
		_ask("离开这局？", "离开会丢弃本局进度。", "离开本局", quit_requested.emit, quit))
	_actions.add_child(quit)
	UITheme.loop_menu_focus([_resume, restart, quit], true)

	_confirm = VBoxContainer.new()
	_confirm.add_theme_constant_override("separation", 16)
	_confirm.hide()
	panel.add_child(_confirm)
	_confirm_title = UITheme.menu_label("", UITheme.FONT_HUGE, UITheme.MENU_GOLD)
	_confirm.add_child(_confirm_title)
	_confirm_message = UITheme.menu_label("", UITheme.FONT_BODY, UITheme.MENU_MUTED)
	_confirm_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_confirm.add_child(_confirm_message)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 12)
	_confirm.add_child(buttons)
	_cancel = UITheme.menu_button("取消", UITheme.MENU_PRIMARY)
	_cancel.name = "CancelButton"
	_cancel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_cancel.pressed.connect(_cancel_confirmation)
	buttons.add_child(_cancel)
	_accept = UITheme.menu_button("")
	_accept.name = "ConfirmButton"
	_accept.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_accept.pressed.connect(_apply_confirmation)
	buttons.add_child(_accept)
	UITheme.loop_menu_focus([_cancel, _accept], false)


func _ask(title: String, message: String, action_text: String, action: Callable, source: Button) -> void:
	_previous = source
	_pending_action = action
	_confirm_title.text = title
	_confirm_message.text = message
	_accept.text = action_text
	_actions.hide()
	_confirm.show()
	_cancel.grab_focus()


func _cancel_confirmation() -> void:
	_confirm.hide()
	_actions.show()
	_previous.grab_focus()
	_previous = null
	_pending_action = Callable()


func _apply_confirmation() -> void:
	var action := _pending_action
	_cancel_confirmation()
	if action.is_valid():
		action.call()


func open() -> void:
	if is_open:
		return
	is_open = true
	visible = true
	get_tree().paused = true
	_resume.grab_focus()


func dismiss() -> void:
	if _confirm.visible:
		_cancel_confirmation()
	else:
		close()


func close() -> void:
	if not is_open:
		return
	if _confirm.visible:
		_cancel_confirmation()
	is_open = false
	visible = false
	get_tree().paused = false
	resumed.emit()
