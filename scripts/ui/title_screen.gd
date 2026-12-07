extends Control
## 标题画面：开始战役、查看英雄与养成、退出游戏。

const UITheme := preload("res://scripts/ui/ui_theme.gd")

signal start_requested
signal meta_requested

var _start: Button
var _meta: Button
var _hero_name: Label
var _portrait: TextureRect


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP


func _ready() -> void:
	theme = UITheme.build()
	add_child(UITheme.menu_backdrop())
	var page := MarginContainer.new()
	page.name = "Page"
	page.set_anchors_preset(Control.PRESET_FULL_RECT)
	page.add_theme_constant_override("margin_left", 72)
	page.add_theme_constant_override("margin_right", 32)
	page.add_theme_constant_override("margin_top", 32)
	page.add_theme_constant_override("margin_bottom", 32)
	page.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(page)

	var menu := VBoxContainer.new()
	menu.name = "Menu"
	menu.custom_minimum_size.x = 360.0
	menu.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	menu.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	menu.mouse_filter = Control.MOUSE_FILTER_IGNORE
	menu.add_theme_constant_override("separation", 16)
	page.add_child(menu)

	var heading := VBoxContainer.new()
	heading.add_theme_constant_override("separation", 8)
	menu.add_child(heading)
	var title := UITheme.menu_label("War3 Like", UITheme.FONT_HUGE, UITheme.MENU_GOLD)
	heading.add_child(title)
	var intro := UITheme.menu_label("亲自上阵，协助友军攻破兽族主堡。", UITheme.FONT_BODY, UITheme.MENU_MUTED)
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.add_child(intro)
	menu.add_child(HSeparator.new())

	var hero := HBoxContainer.new()
	hero.add_theme_constant_override("separation", 12)
	menu.add_child(hero)
	_portrait = TextureRect.new()
	_portrait.custom_minimum_size = Vector2(64, 64)
	_portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_portrait.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hero.add_child(_portrait)
	var identity := VBoxContainer.new()
	identity.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	identity.add_theme_constant_override("separation", 4)
	hero.add_child(identity)
	identity.add_child(UITheme.menu_label("出战英雄", UITheme.FONT_SMALL, UITheme.MENU_MUTED))
	_hero_name = UITheme.menu_label("", UITheme.FONT_TITLE)
	identity.add_child(_hero_name)

	var actions := VBoxContainer.new()
	actions.name = "Actions"
	actions.add_theme_constant_override("separation", 8)
	menu.add_child(actions)
	_start = UITheme.menu_button("开始战役", UITheme.MENU_PRIMARY, 0.0, UITheme.FONT_TITLE)
	_start.name = "StartButton"
	_start.custom_minimum_size.y = 56.0
	_start.pressed.connect(func() -> void: start_requested.emit())
	actions.add_child(_start)
	_meta = UITheme.menu_button("英雄与养成")
	_meta.name = "MetaButton"
	_meta.pressed.connect(func() -> void: meta_requested.emit())
	actions.add_child(_meta)
	var quit := UITheme.menu_button("退出游戏", UITheme.MENU_QUIET)
	quit.name = "QuitButton"
	quit.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	quit.pressed.connect(func() -> void: get_tree().quit())
	actions.add_child(quit)


func focus_menu(from_meta: bool = false) -> void:
	var key := SaveData.selected_hero
	_hero_name.text = String(DataRegistry.get_hero_meta(key).get("name_cn", key))
	var stats := DataRegistry.get_unit(key)
	_portrait.texture = load(stats.sprite) as Texture2D if stats != null and not stats.sprite.is_empty() else null
	if from_meta:
		_meta.grab_focus()
	else:
		_start.grab_focus()
