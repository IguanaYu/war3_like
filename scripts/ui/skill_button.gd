extends Button
## HUD 上的技能按钮（PR7）：三行字——按键、技能名、等级。冷却时盖一层从下往上退的暗色并显示剩余秒数，
## 没学的变灰。左键 = 按一下技能键，右键 = 升一级。逻辑都在 hero_command 里，这里只是转过去。

const COLOR_KEY := Color(0.98, 0.82, 0.3)
const COLOR_NAME := Color(0.93, 0.91, 0.84)
const COLOR_LEVEL := Color(0.75, 0.9, 1.0)
const COLOR_DIM := Color(0.55, 0.55, 0.55)

var index: int = 0
var key_text: String = ""

var _key_label: Label
var _name_label: Label
var _level_label: Label
var _hero = null
var _command: Node = null
var _cooldown_fraction: float = 0.0
var _cooldown_seconds: float = 0.0


func _init() -> void:
	custom_minimum_size = Vector2(64.0, 60.0)
	focus_mode = Control.FOCUS_NONE
	# 三行各占 18 像素（13 号字的最小行高），互不重叠：按键 3-21、名字 21-39、等级 39-57
	_key_label = _make_label(3.0, 21.0, COLOR_KEY)
	_name_label = _make_label(21.0, 39.0, COLOR_NAME)
	_level_label = _make_label(39.0, 57.0, COLOR_LEVEL)
	pressed.connect(_on_pressed)
	gui_input.connect(_on_gui_input)


func _make_label(top: float, bottom: float, color: Color) -> Label:
	var l := Label.new()
	l.set_anchors_preset(Control.PRESET_TOP_WIDE)
	l.offset_top = top
	l.offset_bottom = bottom
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", 13)
	l.add_theme_color_override("font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(l)
	return l


## 按键字母在左上角
func _ready() -> void:
	_key_label.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_key_label.offset_left = 4.0
	_key_label.offset_right = 20.0
	_key_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_key_label.text = key_text


func setup(skill_index: int, key: String) -> void:
	index = skill_index
	key_text = key


## 关卡场景生成英雄之后调用
func bind(hero, command) -> void:
	_hero = hero
	_command = command
	refresh()


func _on_pressed() -> void:
	Audio.play("click")
	if _command != null:
		_command._press_skill(index)


func _on_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
		if _command != null:
			_command._try_learn(index)
		accept_event()


## 每帧根据英雄的状态更新文字、灰度和冷却
func refresh() -> void:
	if _hero == null or not is_instance_valid(_hero):
		return
	var data = _hero.skill_data(index)
	var learned: int = _hero.skill_level(index)
	var full: bool = learned >= data.level_count()
	_name_label.text = data.name_cn
	_cooldown_seconds = maxf(_hero.cooldown_left(index), 0.0)
	if _cooldown_seconds > 0.0:
		_level_label.text = "%d 秒" % ceili(_cooldown_seconds)
	elif data.target == "passive":
		_level_label.text = "被动" if learned > 0 else "未学"
	elif full:
		_level_label.text = "满级"
	else:
		_level_label.text = "未学" if learned == 0 else "%d 级" % learned
	# 冷却总时长走 SkillRuntime：吃"暴雪连发"这类卡改的冷却倍率
	var total: float = _hero.skill_runtime(index).cooldown_total() if learned > 0 else 0.0
	_cooldown_fraction = clampf(_cooldown_seconds / total, 0.0, 1.0) if total > 0.0 else 0.0
	# 没学、或者死了：变灰
	modulate = Color(1, 1, 1) if learned > 0 and not _hero.dead else Color(0.6, 0.6, 0.6)
	queue_redraw()


## 给测试和截图用：按钮上的三行字
func name_text() -> String:
	return _name_label.text


func level_text() -> String:
	return _level_label.text


func cooldown_seconds() -> float:
	return _cooldown_seconds


func _draw() -> void:
	if _cooldown_fraction <= 0.0:
		return
	var h: float = size.y * _cooldown_fraction
	draw_rect(Rect2(Vector2(0.0, size.y - h), Vector2(size.x, h)), Color(0, 0, 0, 0.6))
