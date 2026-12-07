extends Control
## 养成画面（PR8）：花功勋买天赋、买装备并选两件带着、解锁和选择英雄。
## 三列：英雄、天赋、装备。数据在 data/meta.json，买了没有记在 SaveData。
## 每次显示之前和每点一下按钮之后都 refresh()，重画一遍，数字和按钮状态才对。

const UITheme := preload("res://scripts/ui/ui_theme.gd")
const LoadoutPreview := preload("res://scripts/stats/loadout_preview.gd")

signal back_requested
signal changed              # 功勋或选择变了，别的画面上的数字要跟着改

var _back: Button
var _merit_label: Label
var _hero_box: VBoxContainer
var _talent_box: VBoxContainer
var _item_box: VBoxContainer
var _slot_label: Label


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
	add_child(bg)
	var page := MarginContainer.new()
	page.name = "Page"
	page.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		page.add_theme_constant_override(side, 24)
	bg.add_child(page)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 16)
	page.add_child(column)
	# 顶上一行：标题、功勋、返回
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 16)
	column.add_child(header)
	header.add_child(UITheme.label("养成", UITheme.FONT_HUGE, UITheme.COLOR_GOLD))
	_merit_label = UITheme.label("", UITheme.FONT_TITLE, UITheme.COLOR_GOLD)
	_merit_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_merit_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header.add_child(_merit_label)
	_back = UITheme.menu_button("返回", UITheme.MENU_SECONDARY, 120.0)
	_back.name = "BackButton"
	_back.pressed.connect(func() -> void: back_requested.emit())
	header.add_child(_back)
	# 简介换行或内容重建时，滚动区吸收高度变化，外层页面仍随窗口布局。
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(scroll)
	var body := HBoxContainer.new()
	body.name = "Body"
	body.add_theme_constant_override("separation", 16)
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(body)
	_hero_box = _column(body, "英雄")
	_talent_box = _column(body, "天赋")
	_item_box = _column(body, "装备")
	_slot_label = UITheme.label("", UITheme.FONT_SMALL, UITheme.COLOR_DIM)
	var item_column := _item_box.get_parent()
	item_column.add_child(_slot_label)
	item_column.move_child(_slot_label, _item_box.get_index())
	_item_box.name = "Items"


## 一列：一个面板，标题在上，内容区在下面。返回内容区
func _column(parent: Control, title: String) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(380.0, 0.0)
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)
	box.add_child(UITheme.label(title, UITheme.FONT_TITLE))
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 8)
	box.add_child(rows)
	return rows


## 按存档重画三列
func refresh() -> void:
	_merit_label.text = "功勋 %d" % SaveData.merits
	_slot_label.text = "每局最多带 %d 件，已带 %d 件。买了就永久拥有" % [SaveData.equip_slot_count(), SaveData.equipped.size()]
	_rebuild(_hero_box, _hero_rows())
	_rebuild(_talent_box, _talent_rows())
	_rebuild(_item_box, _item_rows())


## 换掉一列的内容。旧控件用 queue_free：它们多半是刚被点的按钮，正在发信号，不能当场释放
func _rebuild(box: VBoxContainer, rows: Array) -> void:
	for child in box.get_children():
		box.remove_child(child)
		child.queue_free()
	for row in rows:
		box.add_child(row)


# ---------------------------------------------------------------------------
# 英雄
# ---------------------------------------------------------------------------

func _hero_rows() -> Array:
	var rows: Array = []
	for key in DataRegistry.meta_heroes:
		var data: Dictionary = DataRegistry.meta_heroes[key]
		var hero_name := String(data.get("name_cn", key))
		var row := VBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		var top := HBoxContainer.new()
		row.add_child(top)
		var unlocked := SaveData.is_hero_unlocked(key)
		var selected: bool = SaveData.selected_hero == key
		var name_label := UITheme.label(hero_name, UITheme.FONT_BODY, UITheme.COLOR_TEXT if unlocked else UITheme.COLOR_DIM)
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		top.add_child(name_label)
		top.add_child(UITheme.label("已选择" if selected else ("" if unlocked else "未解锁"), UITheme.FONT_SMALL,
			UITheme.COLOR_GOOD if selected else UITheme.COLOR_BAD))
		var desc := UITheme.label(String(data.get("desc", "")), UITheme.FONT_SMALL, UITheme.COLOR_DIM)
		desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		row.add_child(desc)
		var button := UITheme.button("", UITheme.FONT_SMALL)
		button.name = "Hero_" + key
		button.custom_minimum_size = Vector2(0.0, 28.0)
		if selected:
			button.text = "下一局就用他"
			button.disabled = true
		elif unlocked:
			button.text = "选择"
			button.pressed.connect(func() -> void:
				_after_change(SaveData.select_hero(key)))
		else:
			var cost := int(data.get("cost", 0))
			button.text = "解锁（%d 功勋）" % cost
			button.disabled = SaveData.merits < cost
			button.pressed.connect(func() -> void:
				_after_change(SaveData.unlock_hero(key)))
		row.add_child(button)
		rows.append(row)
	return rows


# ---------------------------------------------------------------------------
# 天赋
# ---------------------------------------------------------------------------

func _talent_rows() -> Array:
	var rows: Array = []
	for key in DataRegistry.talents:
		var data: Dictionary = DataRegistry.talents[key]
		var level := SaveData.talent_level(key)
		var max_level := int(data.get("max_level", 0))
		var cost := SaveData.talent_cost(key)
		var row := VBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		var top := HBoxContainer.new()
		row.add_child(top)
		var name_label := UITheme.label(String(data.get("name_cn", key)), UITheme.FONT_BODY)
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		top.add_child(name_label)
		top.add_child(UITheme.label("%d / %d 级" % [level, max_level], UITheme.FONT_SMALL, UITheme.COLOR_DIM))
		var desc := UITheme.label(String(data.get("desc", "")), UITheme.FONT_SMALL, UITheme.COLOR_DIM)
		desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		row.add_child(desc)
		var button := UITheme.button("", UITheme.FONT_SMALL)
		button.name = "Talent_" + key
		button.custom_minimum_size = Vector2(0.0, 28.0)
		if cost < 0:
			button.text = "已满级"
			button.disabled = true
		else:
			button.text = ("升级（%d 功勋）" % cost) if SaveData.merits >= cost else ("功勋不够（要 %d）" % cost)
			button.disabled = SaveData.merits < cost
			button.pressed.connect(func() -> void:
				_after_change(SaveData.buy_talent(key)))
		row.add_child(button)
		rows.append(row)
	return rows


# ---------------------------------------------------------------------------
# 装备
# ---------------------------------------------------------------------------

func _item_rows() -> Array:
	var rows: Array = []
	for key in DataRegistry.items:
		var data: Dictionary = DataRegistry.items[key]
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var name_label := UITheme.label(String(data.get("name_cn", key)), UITheme.FONT_BODY)
		name_label.custom_minimum_size = Vector2(76.0, 0.0)
		row.add_child(name_label)
		var desc_text := String(data.get("desc", ""))
		var preview := _item_preview_text(key)
		if preview != "":
			desc_text += "\n" + preview
		var desc := UITheme.label(desc_text, UITheme.FONT_SMALL, UITheme.COLOR_DIM)
		desc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		desc.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		row.add_child(desc)
		var button := UITheme.button("", UITheme.FONT_SMALL, 108.0)
		button.name = "Item_" + key
		button.custom_minimum_size = Vector2(108.0, 28.0)
		if not SaveData.owns_item(key):
			var cost := int(data.get("cost", 0))
			button.text = "购买 %d" % cost
			button.disabled = SaveData.merits < cost
			button.pressed.connect(func() -> void:
				var paid := SaveData.merits
				if not SaveData.buy_item(key):
					_after_change(false)
					return
				_after_change(true)
				_merit_label.text = "功勋 %d　获得 %s（-%d 功勋）" % [
					SaveData.merits, String(DataRegistry.get_item(key).get("name_cn", key)), paid - SaveData.merits])
		elif SaveData.is_equipped(key):
			button.text = "卸下"
			button.pressed.connect(func() -> void:
				_after_equip_change(SaveData.toggle_equip(key), key, false))
		else:
			var full := SaveData.equipped.size() >= SaveData.equip_slot_count()
			button.text = "格子满了" if full else "带上"
			button.disabled = full
			button.pressed.connect(func() -> void:
				_after_equip_change(SaveData.toggle_equip(key), key, true))
		row.add_child(button)
		rows.append(row)
	return rows


## 预览带上当前装备前后的属性。满槽时单独标明物品的加成。
func _item_preview_text(key: String) -> String:
	var before: Array = SaveData.equipped.duplicate()
	if before.has(key):
		before.erase(key)
	elif before.size() >= SaveData.equip_slot_count():
		return "装备已满 · " + _equipment_delta([], [key])
	var after := before.duplicate()
	after.append(key)
	return _equipment_delta(before, after)


func _equipment_delta(before: Array, after: Array) -> String:
	var might := SaveData.talent_level("might")
	var base := LoadoutPreview.project(SaveData.selected_hero, before, might)
	var with_item := LoadoutPreview.project(SaveData.selected_hero, after, might)
	if base.is_empty() or with_item.is_empty():
		return ""
	var parts: Array[String] = []
	for stat in ["max_hp", "max_mana", "armor", "attack_damage", "strength", "agility", "intelligence"]:
		var delta: float = float(with_item[stat]) - float(base[stat])
		if absf(delta) > 0.0001:
			parts.append("%s %s → %s" % [_stat_name(stat), _fmt_value(float(base[stat])), _fmt_value(float(with_item[stat]))])
	return " · ".join(parts)


func _stat_name(stat: String) -> String:
	match stat:
		"max_hp":
			return "最大生命"
		"max_mana":
			return "最大法力"
		"armor":
			return "护甲"
		"attack_damage":
			return "攻击"
		"strength":
			return "力量"
		"agility":
			return "敏捷"
		"intelligence":
			return "智力"
	return stat


func _fmt_value(value: float) -> String:
	if absf(value - roundf(value)) < 0.0001:
		return str(roundi(value))
	return "%.1f" % value


## 切换装备成功后，在顶栏就地显示实际差值（V2-01）
func _after_equip_change(saved: bool, key: String, equipped_now: bool) -> void:
	if not saved:
		_merit_label.text = "功勋 %d　保存失败，请重试" % SaveData.merits
		return
	changed.emit()
	refresh()
	var data: Dictionary = DataRegistry.get_item(key)
	var after: Array = SaveData.equipped.duplicate()
	var before := after.duplicate()
	if equipped_now:
		before.erase(key)
	else:
		before.append(key)
	# 标题列保持紧凑，完整的属性变化放提示和各装备行。
	_merit_label.text = "功勋 %d　%s %s" % [
		SaveData.merits, "已带上" if equipped_now else "已卸下", String(data.get("name_cn", key))]
	_merit_label.tooltip_text = _equipment_delta(before, after)
	var button := find_button("Item_" + key)
	if button != null:
		button.tooltip_text = _merit_label.tooltip_text


## 买了东西之后：通知别人、重画
func _after_change(saved: bool) -> void:
	if not saved:
		_merit_label.text = "功勋 %d　保存失败，请重试" % SaveData.merits
		return
	changed.emit()
	refresh()


## 测试和截图用
func merit_text() -> String:
	return _merit_label.text


func button_count(prefix: String) -> int:
	var n := 0
	for node in find_children(prefix + "*", "Button", true, false):
		n += 1
	return n


func find_button(button_name: String) -> Button:
	return find_child(button_name, true, false) as Button


func focus_menu() -> void:
	_back.grab_focus()
