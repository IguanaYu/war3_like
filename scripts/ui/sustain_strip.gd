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
	custom_minimum_size = Vector2(160.0, 28.0)


func setup(sustain_node: Node, command_node: Node) -> void:
	sustain = sustain_node
	command = command_node


func _ready() -> void:
	theme = UITheme.build()
	var row := HBoxContainer.new()
	row.name = "SustainRow"
	row.add_theme_constant_override("separation", 4)
	row.set_anchors_preset(Control.PRESET_FULL_RECT)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(row)
	_base_label = UITheme.label("", UITheme.FONT_SMALL, UITheme.COLOR_GOOD)
	_base_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_base_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_base_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(_base_label)
	_field_button = UITheme.compact_button("1 补给", UITheme.FONT_SMALL, 28.0)
	_field_button.name = "FieldSupplyButton"
	_field_button.pressed.connect(func() -> void:
		if command != null and is_instance_valid(command) and command.has_method("request_use_field_supply"):
			command.request_use_field_supply())
	row.add_child(_field_button)


func _process(_delta: float) -> void:
	if sustain == null or not is_instance_valid(sustain):
		return
	var st: Dictionary = sustain.get_hero_supply_state()
	_base_label.text = _base_text(st)
	_base_label.tooltip_text = _base_tooltip(st)
	_base_label.mouse_filter = Control.MOUSE_FILTER_PASS
	_base_label.add_theme_color_override("font_color", _base_color(st))
	var count: int = int(st.get("field_count", 0))
	_field_button.tooltip_text = ""
	match String(st.get("field_state", "empty")):
		"channeling":
			_field_button.text = "补给 %.1fs" % float(st.get("field_remaining", 0.0))
			_field_button.disabled = true
		"blocked":
			_field_button.text = "1 补给 ×%d" % count
			_field_button.disabled = false
			_field_button.tooltip_text = String(st.get("field_reason", ""))
		"ready":
			_field_button.text = "1 补给 ×%d" % count
			_field_button.disabled = false
		_:
			_field_button.text = "1 补给"
			_field_button.disabled = true


func _base_text(st: Dictionary) -> String:
	match String(st.get("base_state", "unavailable")):
		"restoring":
			return "恢复 %ds" % ceili(float(st.get("remaining", 0.0)))
		"cooldown":
			return "基地 %ds" % ceili(float(st.get("next_ready_in", 0.0)))
		"ready":
			return "基地补给可用"
		_:
			return "基地补给不可用"


func _base_tooltip(st: Dictionary) -> String:
	if String(st.get("base_state", "")) == "restoring":
		return "补给恢复 %d 秒 / 下次 %d 秒" % [
			ceili(float(st.get("remaining", 0.0))), ceili(float(st.get("next_ready_in", 0.0)))]
	return _base_text(st)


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
