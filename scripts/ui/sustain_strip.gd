extends Control
## 补给条（V2-02）：底中锚定，显示英雄基地补给的恢复 / 冷却状态和野外补给按钮。
## 只读状态，野外补给按钮转给 hero_command。挂在 HUD 的 Root 下。

const UITheme := preload("res://scripts/ui/ui_theme.gd")

var sustain: Node = null
var command: Node = null

var _base_label: Label
var _field_button: Button


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	# 底中锚定：横向 ±248，底偏移 -188 ~ -152（V3-02 起英雄面板加高一行，上移 44；参考 x=392–888、y=532–568）
	set_anchors_preset(Control.PRESET_TOP_LEFT)
	anchor_left = 0.5
	anchor_right = 0.5
	anchor_top = 1.0
	anchor_bottom = 1.0
	offset_left = -248.0
	offset_right = 248.0
	offset_top = -188.0
	offset_bottom = -152.0
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_BEGIN


func setup(sustain_node: Node, command_node: Node) -> void:
	sustain = sustain_node
	command = command_node


func _ready() -> void:
	theme = UITheme.build()
	var row := HBoxContainer.new()
	row.name = "SustainRow"
	row.add_theme_constant_override("separation", 8)
	row.set_anchors_preset(Control.PRESET_FULL_RECT)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(row)
	_base_label = UITheme.label("", UITheme.FONT_BODY, UITheme.COLOR_GOOD)
	_base_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(_base_label)
	_field_button = UITheme.button("野外补给", UITheme.FONT_BODY)
	_field_button.name = "FieldSupplyButton"
	_field_button.custom_minimum_size = Vector2(0.0, 32.0)
	_field_button.pressed.connect(func() -> void:
		if command != null and is_instance_valid(command) and command.has_method("request_use_field_supply"):
			command.request_use_field_supply())
	row.add_child(_field_button)


func _process(_delta: float) -> void:
	if sustain == null or not is_instance_valid(sustain):
		return
	var st: Dictionary = sustain.get_hero_supply_state()
	_base_label.text = _base_text(st)
	_base_label.add_theme_color_override("font_color", _base_color(st))
	var count: int = int(st.get("field_count", 0))
	_field_button.tooltip_text = ""
	match String(st.get("field_state", "empty")):
		"channeling":
			_field_button.text = "补给中 %.1f 秒" % float(st.get("field_remaining", 0.0))
			_field_button.disabled = true
		"blocked":
			_field_button.text = "1 野外补给 ×%d" % count
			_field_button.disabled = false
			_field_button.tooltip_text = String(st.get("field_reason", ""))
		"ready":
			_field_button.text = "1 野外补给 ×%d" % count
			_field_button.disabled = false
		_:
			_field_button.text = "1 野外补给"
			_field_button.disabled = true


func _base_text(st: Dictionary) -> String:
	match String(st.get("base_state", "unavailable")):
		"restoring":
			return "补给恢复 %d 秒 / 下次 %d 秒" % [
				ceili(float(st.get("remaining", 0.0))), ceili(float(st.get("next_ready_in", 0.0)))]
		"cooldown":
			return "冷却 %d 秒" % ceili(float(st.get("next_ready_in", 0.0)))
		"ready":
			return "基地补给可用"
		_:
			return "基地补给不可用"
	return ""


func _base_color(st: Dictionary) -> Color:
	match String(st.get("base_state", "unavailable")):
		"restoring":
			return UITheme.COLOR_GOOD
		"ready":
			return UITheme.COLOR_GOLD
		_:
			return UITheme.COLOR_DIM
	return UITheme.COLOR_DIM


## 测试用：基地补给文本
func base_text() -> String:
	return _base_label.text


func field_button_text() -> String:
	return _field_button.text
