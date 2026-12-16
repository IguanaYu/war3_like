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

## 右下角指令区和它的弹出面板的坐标（1280×720 下，V3-22）。宽 328、右边距 8，也就是 x 944–1272。
## 底栏 y 544–712 是镜头留出来的（main.tscn 里 game_camera 的 bottom_ui_px），band_height 要和它相等。
## 窗口比 4:3 更高时底栏整体下移（拉伸方式是 expand），所以这里的东西都用贴着底边的锚点
const CONSOLE := {
	"band_height": 176.0,
	"width": 328.0,
	"right": 8.0,
	"bottom": 8.0,
	"pad_x": 8.0,             # 指令区底板的内边距：左右 8、上下 4（主题默认四边都是 8，那样整块高 166，离底栏顶边只剩 2）
	"pad_y": 4.0,
	"gap": 4.0,
	"row_height": 32.0,       # 三行按钮每一行的高
	"info_height": 20.0,      # 信息行（时间、营地进度）
	"help_height": 18.0,      # 按键提示那一行
	"drawer_height": 412.0,   # 抽屉：y 132–544
	"inspect_height": 244.0,  # 查看卡：y 300–544
	"detail_height": 160.0,   # 友军 / 战报 / 英雄属性详情：y 384–544
	"message_left": 8.0,      # 战报消息：左上、预警框下面
	"message_top": 240.0,
	"message_width": 400.0,   # 360 的时候“（右下角）”会被折成两行
}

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


## 指令区那一行按钮（高 32）：内边距上下压到 4 才装得进 32 高的行（默认内边距最小高 36）。
## 右下指令区的待选、商店、详情按钮都用它（V3-22）
static func compact_button(text: String, font_size: int = FONT_BODY) -> Button:
	var b := button(text, font_size)
	b.custom_minimum_size = Vector2(0.0, float(CONSOLE.row_height))
	for style_name in ["normal", "hover", "pressed", "disabled"]:
		var box: StyleBox = build().get_stylebox(style_name, "Button").duplicate()
		box.content_margin_top = 4.0
		box.content_margin_bottom = 4.0
		b.add_theme_stylebox_override(style_name, box)
	return b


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


## 指令区整块的高（连底板的上下内边距）：信息行 + 三行按钮 + 按键提示，行间都是 gap（V3-22）
static func console_height() -> float:
	return float(CONSOLE.info_height) + float(CONSOLE.row_height) * 3.0 \
		+ float(CONSOLE.help_height) + float(CONSOLE.gap) * 4.0 + float(CONSOLE.pad_y) * 2.0


## 指令区里按钮能用的宽（扣掉底板左右的内边距）：312
static func console_inner_width() -> float:
	return float(CONSOLE.width) - float(CONSOLE.pad_x) * 2.0


## 指令区里第 row_index 行按钮（0 待选、1 商店、2 详情）的顶边，从底板内沿的顶边往下算（V3-22）
static func console_row_top(row_index: int) -> float:
	return float(CONSOLE.info_height) + float(CONSOLE.gap) \
		+ float(row_index) * (float(CONSOLE.row_height) + float(CONSOLE.gap))


## 把一个控件钉在屏幕右下、贴着底栏顶边往上的地方：宽读 CONSOLE 的 width，高是 height，
## 底边在底栏的顶边（1280×720 下是 y 544）。抽屉、查看卡、详情面板用它（V3-22）
static func pin_above_console(control: Control, height: float) -> void:
	control.set_anchors_preset(Control.PRESET_TOP_LEFT)
	control.anchor_left = 1.0
	control.anchor_right = 1.0
	control.anchor_top = 1.0
	control.anchor_bottom = 1.0
	control.offset_left = -float(CONSOLE.width) - float(CONSOLE.right)
	control.offset_right = -float(CONSOLE.right)
	control.offset_top = -float(CONSOLE.band_height) - height
	control.offset_bottom = -float(CONSOLE.band_height)
	control.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	control.grow_vertical = Control.GROW_DIRECTION_BEGIN


## 把一个控件钉在屏幕右下角、指令区的某一行按钮上（0 待选、1 商店、2 详情）：
## 宽 width、右缘贴着指令区的右缘。单独建的 battle_feedback 用它给自己排工具栏（V3-22）
static func pin_console_row(control: Control, row_index: int, width: float) -> void:
	control.set_anchors_preset(Control.PRESET_TOP_LEFT)
	control.anchor_left = 1.0
	control.anchor_right = 1.0
	control.anchor_top = 1.0
	control.anchor_bottom = 1.0
	control.offset_left = -width - float(CONSOLE.right)
	control.offset_right = -float(CONSOLE.right)
	control.offset_top = float(CONSOLE.pad_y) + console_row_top(row_index) - console_height() - float(CONSOLE.bottom)
	control.offset_bottom = control.offset_top + float(CONSOLE.row_height)
	control.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	control.grow_vertical = Control.GROW_DIRECTION_BEGIN


## 秒数 -> m:ss
static func clock(seconds: float) -> String:
	var total := int(seconds)
	return "%d:%02d" % [total / 60, total % 60]
