extends Control
## 标题画面（PR7）：左边一张英雄图，右边标题、一句话介绍、开始 / 养成 / 退出。
## 养成入口是 PR8 加的。

const UITheme := preload("res://scripts/ui/ui_theme.gd")

signal start_requested
signal meta_requested         # PR8：去养成画面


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
	bg.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(bg)
	var row := HBoxContainer.new()
	row.name = "Row"
	row.set_anchors_preset(Control.PRESET_FULL_RECT)
	row.offset_left = 80.0
	row.offset_right = -80.0
	row.offset_top = 40.0
	row.offset_bottom = -40.0
	row.add_theme_constant_override("separation", 64)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.add_child(row)
	var picture := TextureRect.new()
	picture.name = "Picture"
	picture.custom_minimum_size = Vector2(420.0, 0.0)
	picture.size_flags_vertical = Control.SIZE_EXPAND_FILL
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	picture.texture = load("res://assets/sprites/units/hu_archmage.png")
	picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(picture)
	var box := VBoxContainer.new()
	box.name = "Menu"
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 12)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(box)
	box.add_child(UITheme.label("War3 Like", UITheme.FONT_HUGE, UITheme.COLOR_GOLD))
	var intro := UITheme.label("只控制一个英雄的 War3 风格小 RTS：打野清营地喂强队友，帮 AI 队友推掉兽族主基地。", UITheme.FONT_BODY, UITheme.COLOR_DIM)
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(intro)
	var start := UITheme.button("开始", UITheme.FONT_TITLE, 240.0)
	start.name = "StartButton"
	start.pressed.connect(func() -> void: start_requested.emit())
	var spacer1 := Control.new()
	spacer1.custom_minimum_size = Vector2(0.0, 16.0)
	spacer1.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(spacer1)
	box.add_child(start)
	var meta := UITheme.button("养成", UITheme.FONT_BODY, 240.0)
	meta.name = "MetaButton"
	meta.pressed.connect(func() -> void: meta_requested.emit())
	box.add_child(meta)
	var quit := UITheme.button("退出", UITheme.FONT_BODY, 240.0)
	quit.name = "QuitButton"
	quit.pressed.connect(func() -> void: get_tree().quit())
	box.add_child(quit)
