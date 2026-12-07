class_name ItemSlot
extends Button
## 英雄面板第二行的物品格（V3-04）：40×40。空格显示暗灰的"空"，放了装备显示 short 那个字，
## 边框颜色按装备档位（和地上小包 GroundItem.TIER_COLORS 同一套）。悬停出"名称 + 说明"提示，
## 按下把说明发到左上角提示行（EventBus.alert）。不抢键盘焦点（QWER 是放技能的）。

const UITheme := preload("res://scripts/ui/ui_theme.gd")
const GroundItemScript := preload("res://scripts/systems/ground_item.gd")

## 空格子的字和边框：暗灰，看得出是不能用的
const COLOR_EMPTY := Color(0.5, 0.5, 0.52)

var _key := ""                      # 这一格现在放的装备 key，"" = 空
var _game: Node = null              # 关卡场景（main.gd）：按下提示要带英雄位置
var _box_normal: StyleBoxFlat
var _box_hover: StyleBoxFlat
var _box_pressed: StyleBoxFlat


func _init() -> void:
	custom_minimum_size = Vector2(40.0, 40.0)
	focus_mode = Control.FOCUS_NONE
	# 外观照整套按钮的底子（ui_theme.gd 的 Button 三个状态），只改边框和文字颜色
	var ui: Theme = UITheme.build()
	_box_normal = ui.get_stylebox("normal", "Button").duplicate()
	_box_hover = ui.get_stylebox("hover", "Button").duplicate()
	_box_pressed = ui.get_stylebox("pressed", "Button").duplicate()
	add_theme_stylebox_override("normal", _box_normal)
	add_theme_stylebox_override("hover", _box_hover)
	add_theme_stylebox_override("pressed", _box_pressed)
	add_theme_font_size_override("font_size", UITheme.FONT_TITLE)
	add_theme_color_override("font_color", COLOR_EMPTY)
	add_theme_color_override("font_pressed_color", COLOR_EMPTY)
	pressed.connect(_on_pressed)
	_show_empty()


## hud.setup 里调用：按下提示要把说明发到左上角，带上英雄的位置
func bind(game: Node) -> void:
	_game = game


## 更新这一格。key 没变就直接返回（refresh 每帧对 6 格各调一次，不要每帧重设文字）
func set_item(key: String) -> void:
	if key == _key:
		return
	var item: Dictionary = DataRegistry.get_equipment(key)
	if key == "" or item.is_empty():
		_show_empty()
		return
	_key = key
	var color: Color = GroundItemScript.TIER_COLORS.get(String(item.get("tier", "")), Color.WHITE)
	text = String(item.get("short", "?"))
	tooltip_text = "%s\n%s" % [String(item.get("name_cn", key)), String(item.get("desc", ""))]
	_set_look(color, color)


## 空格子的样子："空"、暗灰、没有提示。开局（_key 还是 ""）也走这里，把字先摆上
func _show_empty() -> void:
	_key = ""
	text = "空"
	tooltip_text = ""
	_set_look(COLOR_EMPTY, UITheme.COLOR_DIM)


## 边框三个状态一起换，文字平时暗一点、悬停亮一点
func _set_look(border: Color, font: Color) -> void:
	_box_normal.border_color = border
	_box_hover.border_color = border
	_box_pressed.border_color = border
	add_theme_color_override("font_color", font)
	add_theme_color_override("font_hover_color", font.lightened(0.25))
	add_theme_color_override("font_pressed_color", font)


func _on_pressed() -> void:
	if _key == "":
		return
	Audio.play("click")
	var item: Dictionary = DataRegistry.get_equipment(_key)
	var pos := Vector2.ZERO
	if _game != null and is_instance_valid(_game) and _game.hero != null and is_instance_valid(_game.hero):
		pos = _game.hero.global_position
	EventBus.alert.emit("%s：%s" % [String(item.get("name_cn", _key)), String(item.get("desc", ""))], pos)
