class_name ItemSlot
extends Button
## 英雄面板第二行的物品格（V3-04）：40×40。空格显示暗灰的"空"，放了装备显示 short 那个字，
## 边框颜色按装备档位（和地上小包 GroundItem.TIER_COLORS 同一套）。悬停出"名称 + 说明"提示，
## 按下把说明发到左上角提示行（EventBus.alert）。不抢键盘焦点（QWER 是放技能的）。
## V4-06 起消耗品格：边框是中性色，右下角小字标数量（2 个以上才显示），悬停是
## "名字（N 个）+ 说明 + 点一下用掉一个"，按下就是用掉一个（满了提示原因）；装备照旧。

const UITheme := preload("res://scripts/ui/ui_theme.gd")
const GroundItemScript := preload("res://scripts/systems/ground_item.gd")

## 空格子的字和边框：暗灰，看得出是不能用的
const COLOR_EMPTY := Color(0.5, 0.5, 0.52)

var _key := ""                      # 这一格现在放的装备 key，"" = 空
var _count := 0                     # 这一格叠了几个（V4-06）：消耗品看它变小字，装备是 1、空格是 0
var _slot := -1                     # 这是物品栏的第几格（消耗品按下要用，bind 时记下）
var _game: Node = null              # 关卡场景（main.gd）：按下提示要带英雄位置
var _count_label: Label             # 右下角的数量小字（V4-06）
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
	# 数量小字锚在右下角；mouse_filter 是 ignore，不许挡住按钮自己的按下（V4-06）
	_count_label = UITheme.label("", UITheme.FONT_SMALL, UITheme.COLOR_TEXT)
	_count_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_count_label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	add_child(_count_label)
	_count_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	_count_label.offset_right = -3.0
	_count_label.offset_bottom = -2.0
	_count_label.offset_left = -24.0
	_count_label.offset_top = -16.0
	pressed.connect(_on_pressed)
	_show_empty()


## hud.setup 里调用：按下提示要把说明发到左上角（带英雄的位置）；slot 是物品栏格号（V4-06）
func bind(game: Node, slot: int) -> void:
	_game = game
	_slot = slot


## 更新这一格。key 和数量都没变就直接返回（refresh 每帧对 6 格各调一次，不要每帧重设文字）
func set_item(key: String, count := 1) -> void:
	if key == _key and count == _count:
		return
	var item: Dictionary = DataRegistry.get_equipment(key)
	if key == "" or item.is_empty():
		_show_empty()
		return
	_key = key
	_count = count
	text = String(item.get("short", "?"))
	# 消耗品（V4-06）：边框用中性色，右下角小字标数量（2 个以上才显示），提示多一句用法
	if String(item.get("kind", "")) == "consumable":
		_set_look(UITheme.COLOR_NEUTRAL, UITheme.COLOR_NEUTRAL)
		tooltip_text = "%s（%d 个）\n%s\n点一下用掉一个" % [
			String(item.get("name_cn", key)), count, String(item.get("desc", ""))]
		_count_label.text = str(count) if count >= 2 else ""
		return
	var color: Color = GroundItemScript.TIER_COLORS.get(String(item.get("tier", "")), Color.WHITE)
	tooltip_text = "%s\n%s" % [String(item.get("name_cn", key)), String(item.get("desc", ""))]
	_set_look(color, color)
	_count_label.text = ""


## 空格子的样子："空"、暗灰、没有提示。开局（_key 还是 ""）也走这里，把字先摆上
func _show_empty() -> void:
	_key = ""
	_count = 0
	text = "空"
	tooltip_text = ""
	_count_label.text = ""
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
	var hero = null
	if _game != null and is_instance_valid(_game) and _game.hero != null and is_instance_valid(_game.hero):
		hero = _game.hero
		pos = hero.global_position
	# 消耗品按下就是用掉一个（V4-06）：用不掉发原因，用掉了发一条"喝了……"
	if String(item.get("kind", "")) == "consumable":
		if hero == null:
			return
		var reason: String = hero.items.can_use_at(_slot)
		if reason != "":
			EventBus.alert.emit(reason, pos)
			return
		if hero.items.use_at(_slot):
			EventBus.alert.emit("喝了 %s，%s" % [String(item.get("name_cn", _key)), _use_text(item)], pos)
		return
	EventBus.alert.emit("%s：%s" % [String(item.get("name_cn", _key)), String(item.get("desc", ""))], pos)


## 用掉一瓶回了什么（alert 那句的后半段）："回 125 蓝"、"回 250 血、125 蓝"
func _use_text(item: Dictionary) -> String:
	var use: Dictionary = item.get("use", {})
	var parts: Array[String] = []
	if use.has("hp"):
		parts.append("%d 血" % int(float(use["hp"])))
	if use.has("mana"):
		parts.append("%d 蓝" % int(float(use["mana"])))
	return "回 " + "、".join(parts)
