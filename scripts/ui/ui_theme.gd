extends RefCounted
## 界面的统一外观（PR7）。所有界面用它建主题和常用控件，保证风格一致：
## 字号只用 13 / 14 / 16 / 18 / 22，间距是 4 的倍数（见总纲第 13 节）。
## 用法：const UITheme := preload("res://scripts/ui/ui_theme.gd")，然后 UITheme.build() / UITheme.button("开始")

const FONT_SMALL := 13
const FONT_BODY := 14
const FONT_TITLE := 18
const FONT_HUGE := 22
const COLOR_TEXT := Color(0.93, 0.91, 0.84)
const COLOR_DIM := Color(0.7, 0.68, 0.62)
const COLOR_GOLD := Color(0.98, 0.82, 0.3)
const COLOR_ALERT := Color(1.0, 0.9, 0.45)
const COLOR_GOOD := Color(0.45, 1.0, 0.55)
const COLOR_BAD := Color(1.0, 0.4, 0.35)
const COLOR_ALLY := Color(0.25, 0.55, 1.0)
const COLOR_ENEMY := Color(1.0, 0.25, 0.2)
const COLOR_NEUTRAL := Color(0.85, 0.75, 0.3)

const HUD_HEIGHT := 128.0

static var _theme: Theme = null


## 整套界面的主题（只建一次）
static func build() -> Theme:
	if _theme != null:
		return _theme
	var t := Theme.new()
	t.default_font_size = FONT_BODY
	t.set_color("font_color", "Label", COLOR_TEXT)
	t.set_stylebox("panel", "PanelContainer", panel_box(Color(0.07, 0.08, 0.1, 0.88), Color(0.5, 0.4, 0.22)))
	t.set_stylebox("panel", "Panel", panel_box(Color(0.07, 0.08, 0.1, 0.88), Color(0.5, 0.4, 0.22)))
	var normal := panel_box(Color(0.16, 0.18, 0.22), Color(0.55, 0.46, 0.28))
	var hover := panel_box(Color(0.26, 0.3, 0.36), Color(0.95, 0.8, 0.4))
	var pressed := panel_box(Color(0.1, 0.11, 0.14), Color(0.95, 0.8, 0.4))
	var disabled := panel_box(Color(0.11, 0.11, 0.12), Color(0.3, 0.3, 0.3))
	for kind in ["Button"]:
		t.set_stylebox("normal", kind, normal)
		t.set_stylebox("hover", kind, hover)
		t.set_stylebox("pressed", kind, pressed)
		t.set_stylebox("disabled", kind, disabled)
		t.set_stylebox("focus", kind, StyleBoxEmpty.new())
		t.set_color("font_color", kind, COLOR_TEXT)
		t.set_color("font_hover_color", kind, Color.WHITE)
		t.set_color("font_pressed_color", kind, COLOR_GOLD)
		t.set_color("font_disabled_color", kind, Color(0.5, 0.5, 0.5))
	t.set_constant("separation", "HBoxContainer", 8)
	t.set_constant("separation", "VBoxContainer", 8)
	_theme = t
	return t


## 带边框的深色底板
static func panel_box(bg: Color, border: Color, radius: int = 4, border_width: int = 1) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = bg
	box.border_color = border
	box.set_border_width_all(border_width)
	box.set_corner_radius_all(radius)
	box.set_content_margin_all(8)
	return box


static func label(text: String, font_size: int = FONT_BODY, color: Color = COLOR_TEXT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# 文字描边：压在地图上也看得清
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	l.add_theme_constant_override("outline_size", 4)
	return l


static func button(text: String, font_size: int = FONT_BODY, min_width: float = 0.0) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", font_size)
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	if min_width > 0.0:
		b.custom_minimum_size = Vector2(min_width, 36.0)
	else:
		b.custom_minimum_size = Vector2(0.0, 36.0)
	# 所有用这里建的按钮点下去都有声（PR9）。静音时 Audio.play 自己会拦住
	b.pressed.connect(func() -> void: Audio.play("click"))
	return b


## 底栏内的按钮共用紧凑内边距，保持正文居中。
static func compact_button(text: String, font_size: int = FONT_BODY, height: float = 26.0) -> Button:
	var control := button(text, font_size)
	set_button_height(control, height)
	return control


static func set_button_height(control: Button, height: float) -> void:
	control.custom_minimum_size.y = height
	for style_name in ["normal", "hover", "pressed", "disabled"]:
		var box: StyleBox
		if control.has_theme_stylebox_override(style_name):
			box = control.get_theme_stylebox(style_name)
		else:
			box = build().get_stylebox(style_name, "Button").duplicate()
		box.content_margin_top = 2.0
		box.content_margin_bottom = 2.0
		control.add_theme_stylebox_override(style_name, box)


## 把一个控件钉在父控件的某个角上：anchor 是 0 到 1，offset 是离那个角的像素
static func anchor(control: Control, anchor_x: float, anchor_y: float, offset: Vector2) -> void:
	control.set_anchors_preset(Control.PRESET_TOP_LEFT)
	control.anchor_left = anchor_x
	control.anchor_right = anchor_x
	control.anchor_top = anchor_y
	control.anchor_bottom = anchor_y
	control.offset_left = offset.x
	control.offset_top = offset.y
	control.offset_right = offset.x
	control.offset_bottom = offset.y


## 秒数 -> m:ss
static func clock(seconds: float) -> String:
	var total := int(seconds)
	return "%d:%02d" % [total / 60, total % 60]
