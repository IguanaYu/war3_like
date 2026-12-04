extends Control
## 友军建筑蓝图三选一弹窗（V2-03）。全屏遮罩 + 置中面板，三卡横排，下方「稍后决定」。
## 打开不改变 SceneTree.paused；点击遮罩和卡片拦截鼠标穿透。

const UITheme := preload("res://scripts/ui/ui_theme.gd")

signal chosen(camp_instance_id: String, blueprint_id: String)
signal later_requested

var blueprints: Node = null
var _card_panel: PanelContainer
var _title: Label
var _cards: BoxContainer
var _later: Button


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false


func setup(bp_node: Node) -> void:
	blueprints = bp_node
	if blueprints != null and is_instance_valid(blueprints):
		blueprints.state_changed.connect(_refresh)


func _ready() -> void:
	theme = UITheme.build()
	var bg := ColorRect.new()
	bg.name = "Shade"
	bg.color = Color(0.0, 0.0, 0.0, 0.6)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	_card_panel = PanelContainer.new()
	_card_panel.name = "ChoicePanel"
	_card_panel.custom_minimum_size = Vector2(816.0, 280.0)
	var style := theme.get_stylebox("panel", "PanelContainer").duplicate() as StyleBoxFlat
	var panel_color := style.bg_color
	panel_color.a = 1.0
	style.bg_color = panel_color
	_card_panel.add_theme_stylebox_override("panel", style)
	center.add_child(_card_panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	_card_panel.add_child(box)
	_title = UITheme.label("", UITheme.FONT_TITLE, UITheme.COLOR_GOLD)
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_title)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(scroll)
	_cards = BoxContainer.new()
	_cards.name = "OfferCards"
	_cards.add_theme_constant_override("separation", 8)
	_cards.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_cards)
	_later = UITheme.button("稍后决定", UITheme.FONT_BODY, 140.0)
	_later.name = "LaterButton"
	_later.pressed.connect(func() -> void: later_requested.emit())
	box.add_child(_later)
	resized.connect(_layout_cards)
	_layout_cards()


func open_panel() -> void:
	visible = true
	move_to_front()
	_refresh()


func close_panel() -> void:
	visible = false


func _refresh() -> void:
	if blueprints == null or not is_instance_valid(blueprints):
		return
	var offer: Dictionary = blueprints.current_offer()
	if offer.is_empty():
		_title.text = "等待可用建筑或地块"
		_clear_cards()
		return
	_title.text = "%s：选择一座友军建筑" % String(offer.get("source_name", ""))
	_clear_cards()
	var camp_id := String(offer.get("camp_instance_id", ""))
	for pid in offer.get("options", []):
		var bp: Dictionary = DataRegistry.get_blueprint(String(pid))
		var card := VBoxContainer.new()
		card.add_theme_constant_override("separation", 4)
		card.custom_minimum_size = Vector2(250.0, 0.0)
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var name := UITheme.label(String(bp.get("name_cn", pid)), UITheme.FONT_BODY, UITheme.COLOR_GOLD)
		name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		card.add_child(name)
		var desc := UITheme.label(blueprints.preview_text(pid, true), UITheme.FONT_SMALL, UITheme.COLOR_DIM)
		desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		desc.size_flags_vertical = Control.SIZE_EXPAND_FILL
		card.add_child(desc)
		var btn := UITheme.button("选择并建造", UITheme.FONT_SMALL)
		btn.name = "Select_" + String(pid)
		btn.custom_minimum_size = Vector2(0.0, 28.0)
		btn.pressed.connect(func() -> void: chosen.emit(camp_id, String(pid)))
		card.add_child(btn)
		_cards.add_child(card)
	_layout_cards()


func _clear_cards() -> void:
	for child in _cards.get_children():
		_cards.remove_child(child)
		child.queue_free()


func _layout_cards() -> void:
	_cards.vertical = size.x < 856.0 or size.y < 360.0
	_card_panel.custom_minimum_size = Vector2(minf(816.0, maxf(0.0, size.x - 32.0)),
		minf(280.0, maxf(0.0, size.y - 32.0)))
	for card: Control in _cards.get_children():
		card.custom_minimum_size.x = 0.0 if _cards.vertical else 250.0
