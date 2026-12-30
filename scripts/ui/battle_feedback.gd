extends Control
## 底栏战报与反馈。
## 监听 EventBus.battle_feedback，维护最近战报历史（最多 30 条）和通知队列（最多 6 张）。
## HUD 指定按钮、短消息和详情面板在底栏中的容器。
## 只接收纯值数据，不存 Node / WeakRef / Callable，界面显示和定位不要求来源还活着。

const UITheme := preload("res://scripts/ui/ui_theme.gd")

const HISTORY_MAX := 30
const QUEUE_MAX := 6
const CARD_SECONDS := 3.6

## 各受众的文字颜色（颜色之外还有「英雄 / 友军 / 敌军」文字，不单靠颜色）
const AUDIENCE_COLORS := {
	"hero": Color(0.98, 0.82, 0.3),
	"ally": Color(0.35, 0.65, 1.0),
	"enemy": Color(1.0, 0.45, 0.4),
	"system": Color(0.7, 0.68, 0.62),
}

var main: Node = null            # 关卡场景，取友军 / 英雄加成详情
var toolbar_parent: Control = null
var message_parent: Control = null
var context_parent: Control = null

var _history: Array = []         # 最近战报（含 seq、time、payload）
var _queue: Array = []           # 待播通知
var _seq: int = 0
var _card_remaining := 0.0
var _last_tick := 0.0
var _current_card: Dictionary = {}
var _drawer_open: bool = false   # 抽屉（RailPanel）开着：卡收起、队列暂停，关闭后接着播
var _detail_open: bool = false
var _detail_mode: String = ""    # "report" / "ally" / "hero"
var _detail_rows: Array = []
var _next_refresh := 0.0

var _ally_button: Button
var _report_button: Button
var _hero_button: Button
var _card_panel: HBoxContainer
var _card_title: Label
var _card_body: Label
var _detail_panel: PanelContainer
var _detail_title: Label
var _detail_scroll: ScrollContainer
var _detail_box: VBoxContainer


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)


func _ready() -> void:
	_last_tick = GameClock.now
	_build()
	EventBus.battle_feedback.connect(_on_battle_feedback)


## HUD 准备好后调用，绑定关卡场景
func setup(game: Node) -> void:
	main = game


func _build() -> void:
	var buttons := HBoxContainer.new()
	buttons.name = "BattleToolbar"
	buttons.add_theme_constant_override("separation", 4)
	buttons.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	buttons.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var toolbar_host := toolbar_parent if toolbar_parent != null else self
	toolbar_host.add_child(buttons)
	_ally_button = UITheme.compact_button("友军")
	_ally_button.name = "AllyButton"
	_ally_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ally_button.pressed.connect(func() -> void: _open_detail("ally"))
	buttons.add_child(_ally_button)
	_report_button = UITheme.compact_button("战报")
	_report_button.name = "ReportButton"
	_report_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_report_button.pressed.connect(func() -> void: _open_detail("report"))
	buttons.add_child(_report_button)
	_hero_button = UITheme.compact_button("英雄属性")
	_hero_button.name = "HeroButton"
	_hero_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hero_button.pressed.connect(func() -> void: _open_detail("hero"))
	buttons.add_child(_hero_button)

	_card_panel = HBoxContainer.new()
	_card_panel.name = "FeedbackCard"
	_card_panel.add_theme_constant_override("separation", 4)
	_card_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_card_panel.visible = false
	var message_host := message_parent if message_parent != null else self
	message_host.add_child(_card_panel)
	_card_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_card_title = UITheme.label("", UITheme.FONT_SMALL, UITheme.COLOR_GOLD)
	_card_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_card_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_card_title.size_flags_stretch_ratio = 0.85
	_card_panel.add_child(_card_title)
	_card_body = UITheme.label("", UITheme.FONT_SMALL)
	_card_body.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_card_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_card_panel.add_child(_card_body)

	_detail_panel = PanelContainer.new()
	_detail_panel.name = "FeedbackDetail"
	var style := UITheme.panel_box(Color(0.07, 0.08, 0.1), Color(0.5, 0.4, 0.22))
	style.set_content_margin_all(4)
	_detail_panel.add_theme_stylebox_override("panel", style)
	_detail_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_detail_panel.mouse_force_pass_scroll_events = false
	_detail_panel.clip_contents = true
	_detail_panel.visible = false
	var detail_host := context_parent if context_parent != null else self
	detail_host.add_child(_detail_panel)
	_detail_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var detail_box := VBoxContainer.new()
	detail_box.add_theme_constant_override("separation", 4)
	_detail_panel.add_child(detail_box)
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 4)
	detail_box.add_child(header)
	_detail_title = UITheme.label("", UITheme.FONT_BODY, UITheme.COLOR_GOLD)
	_detail_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(_detail_title)
	var close := UITheme.compact_button("关闭", UITheme.FONT_SMALL)
	close.name = "FeedbackCloseButton"
	close.custom_minimum_size = Vector2(44.0, 24.0)
	close.pressed.connect(func() -> void: close_detail())
	header.add_child(close)
	_detail_scroll = ScrollContainer.new()
	_detail_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_detail_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_detail_scroll.follow_focus = true
	detail_box.add_child(_detail_scroll)
	_detail_box = VBoxContainer.new()
	_detail_box.add_theme_constant_override("separation", 4)
	_detail_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_detail_scroll.add_child(_detail_box)


## 每一拍：按钮跟着门控设灰；战报消息倒计时，播完一张从队列里取下一张
func _process(_delta: float) -> void:
	var now := GameClock.now
	var elapsed := maxf(0.0, now - _last_tick)
	_last_tick = now
	var blocked := _is_blocked()
	for button in [_ally_button, _report_button, _hero_button]:
		button.disabled = blocked
	if _drawer_open:
		return    # 抽屉盖着这块：卡的倒计时停住，不从队列里取下一张
	if _detail_open:
		if not blocked and now >= _next_refresh:
			_next_refresh = now + 0.2
			_refresh_detail()
		return
	if not blocked:
		_card_remaining = maxf(0.0, _card_remaining - elapsed)
	if _card_remaining > 0.0:
		return
	_current_card = {}
	_card_panel.hide()
	if not _queue.is_empty():
		_show_card(_queue.pop_front())


func _is_blocked() -> bool:
	return is_instance_valid(main) and (main.is_queued_for_deletion() or main.hud.is_world_input_blocked())


# ---------------------------------------------------------------------------
# 接收战报
# ---------------------------------------------------------------------------

func _on_battle_feedback(payload: Dictionary) -> void:
	if is_instance_valid(main) and (main.is_queued_for_deletion() or main.ended):
		return
	var cleaned := _clean_payload(payload)
	if cleaned.is_empty():
		return
	_seq += 1
	cleaned["seq"] = _seq
	cleaned["time"] = GameClock.now
	_history.append(cleaned)
	if _history.size() > HISTORY_MAX:
		_history.pop_front()
	_enqueue(cleaned)


## 过滤无效行，返回一份干净的 payload 副本；全部行无效时返回 {}
func _clean_payload(payload: Dictionary) -> Dictionary:
	if not (payload.get("lines") is Array) or not (payload.get("world_pos") is Vector2):
		return {}
	for key in ["kind", "title", "source_id"]:
		if not (payload.get(key) is String) or String(payload[key]).is_empty():
			return {}
	var lines: Array = []
	for line in payload.get("lines", []):
		if _valid_line(line):
			lines.append(line.duplicate())
	if lines.is_empty():
		return {}
	var cleaned := payload.duplicate(true)
	cleaned["lines"] = lines
	return cleaned


func _valid_line(line) -> bool:
	if not (line is Dictionary):
		return false
	if not AUDIENCE_COLORS.has(line.get("audience")) or not (line.get("label") is String) or line["label"].is_empty():
		return false
	if line.get("text") is String:
		return true
	for key in ["before", "after", "delta"]:
		var amount = line.get(key)
		if not (amount is float or amount is int) or not is_finite(float(amount)):
			return false
	return line.get("unit") is String


## 加入通知队列。高优先级抢占当前卡；普通卡超容量时优先丢最早的普通待播卡
func _enqueue(payload: Dictionary) -> void:
	var priority := int(payload.get("priority", 0))
	if priority >= 2 and priority > int(_current_card.get("priority", 0)):
		if _card_remaining > 0.0:
			_current_card["_remaining"] = _card_remaining
			_queue.push_front(_current_card)
		_trim_queue()
		_show_card(payload)
		return
	_queue.append(payload)
	_trim_queue()
	# 抽屉开着时只排队，不抽下一张（关掉以后从这里接着播）
	if not _drawer_open and _card_remaining <= 0.0 and not _queue.is_empty():
		_show_card(_queue.pop_front())


func _trim_queue() -> void:
	while _queue.size() > QUEUE_MAX:
		var dropped := false
		for i in _queue.size():
			if int(_queue[i].get("priority", 0)) < 2:
				_queue.remove_at(i)
				dropped = true
				break
		if not dropped:
			_queue.pop_front()


func _show_card(payload: Dictionary) -> void:
	_current_card = payload.duplicate()
	_card_remaining = float(payload.get("_remaining", CARD_SECONDS))
	_card_title.text = String(payload.get("title", "")).replace("\n", " ")
	var lines: Array = payload.get("lines", [])
	_card_body.text = _render_line(lines[0]).replace("\n", " ") if not lines.is_empty() else ""
	_card_body.modulate = _audience_color(payload)
	_card_panel.visible = not _detail_open and not _drawer_open


# ---------------------------------------------------------------------------
# 详情面板
# ---------------------------------------------------------------------------

func _open_detail(mode: String) -> void:
	if _is_blocked():
		return
	# 详情、查看卡、抽屉占同一块地方（V3-22）：开详情先收掉另外两个。
	# 抽屉在最上层，不收的话详情在它底下打开，看不见（回执 30 记过的毛病）
	var command = main.hero_command if main != null and is_instance_valid(main) else null
	if command != null and is_instance_valid(command) and command.get_inspected_target() != null:
		command.clear_inspection()
	var hud = main.hud if main != null and is_instance_valid(main) else null
	if hud != null and is_instance_valid(hud):
		hud.close_rail()
	if _detail_mode != mode:
		_detail_rows = []
	_detail_mode = mode
	_detail_open = true
	_detail_panel.visible = true
	_card_panel.visible = false
	match mode:
		"ally":
			_detail_title.text = "友军状态"
		"hero":
			_detail_title.text = "英雄属性"
		_:
			_detail_title.text = "战报"
	_refresh_detail()


func _refresh_detail() -> void:
	match _detail_mode:
		"ally":
			_fill_detail(_ally_rows())
		"hero":
			_fill_detail(_hero_rows())
		_:
			_fill_detail(_history_rows())


## 关闭详情面板。返回是否有打开项（供 04 的 Esc 优先级使用）
func close_detail() -> bool:
	if not _detail_open:
		return false
	_detail_open = false
	_detail_panel.visible = false
	# 还没播完的通知卡继续播（抽屉开着时仍然收着）
	if _card_remaining > 0.0 and not _drawer_open:
		_card_panel.visible = true
	return true


## 抽屉开合（V3-05）。打开：关掉详情、把正在播的消息收起来（队列不动，
## 之后进来的战报照常排队）；关闭：队列里的消息接着播
func set_drawer_open(open: bool) -> void:
	_drawer_open = open
	if open:
		_card_remaining = 0.0
		_current_card = {}
		_card_panel.hide()
		close_detail()


func _fill_detail(rows: Array) -> void:
	if rows == _detail_rows:
		return
	_detail_rows = rows
	var scroll := _detail_scroll.scroll_vertical
	var bar := _detail_scroll.get_v_scroll_bar()
	var follow := _detail_mode == "report" and scroll >= bar.max_value - bar.page - 2.0
	for child in _detail_box.get_children():
		_detail_box.remove_child(child)
		child.queue_free()
	for row in rows:
		_detail_box.add_child(_render_detail_row(row))
	_restore_scroll.call_deferred(scroll, follow)


func _restore_scroll(scroll: int, follow: bool) -> void:
	var bar := _detail_scroll.get_v_scroll_bar()
	_detail_scroll.scroll_vertical = int(bar.max_value) if follow else scroll


func _render_detail_row(row) -> Control:
	if row is String:
		var text_row := UITheme.label(row, UITheme.FONT_SMALL)
		text_row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		return text_row
	if not (row is Dictionary):
		return UITheme.label("", UITheme.FONT_SMALL)
	if row.has("focus_point"):
		var button := UITheme.compact_button(String(row["heading"]), UITheme.FONT_SMALL)
		button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		var point: Vector2 = row["focus_point"]
		button.pressed.connect(func() -> void:
			if is_instance_valid(main) and not _is_blocked():
				main.camera.jump_to(point))
		return button
	var text := _render_line(row)
	var label := UITheme.label(text, UITheme.FONT_SMALL, _line_color(row))
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label


func _ally_rows() -> Array:
	if main == null or not is_instance_valid(main):
		return ["友军信息暂不可用"]
	var rows: Array = []
	var got: Array = main.get_ally_bonus_rows()
	if got.is_empty():
		return ["本局暂无友军加成"]
	for row in got:
		rows.append(row)
	return rows


func _hero_rows() -> Array:
	if main == null or not is_instance_valid(main):
		return ["英雄信息暂不可用"]
	var hero = main.hero
	if not is_instance_valid(hero):
		return ["英雄信息暂不可用"]
	var rows: Array = [
		"最大生命 %s · 最大法力 %s" % [_format_num(hero.max_hp()), _format_num(hero.max_mana())],
		"攻击 %s · 护甲 %s" % [_format_num(hero.modifiers.get_value("attack_damage")), _format_num(hero.get_armor())],
		"力量 %s · 敏捷 %s · 智力 %s" % [_format_num(hero.strength), _format_num(hero.agility), _format_num(hero.intelligence)],
	]
	rows.append_array(main.get_hero_bonus_rows())
	return rows


func _history_rows() -> Array:
	var rows: Array = []
	for entry in _history:
		var heading := "%s  %s" % [UITheme.clock(float(entry.get("time", 0.0))), String(entry.get("title", ""))]
		if entry.get("focus_map", false) and entry["world_pos"].is_finite():
			rows.append({"heading": heading, "focus_point": entry["world_pos"]})
		else:
			rows.append(heading)
		for line in entry.get("lines", []):
			rows.append("  " + _render_line(line))
	return rows


# ---------------------------------------------------------------------------
# 文案
# ---------------------------------------------------------------------------

func _render_line(line: Dictionary) -> String:
	var audience := String(line.get("audience", ""))
	var label := String(line.get("label", ""))
	var tag := _audience_tag(audience)
	if line.has("text"):
		return "%s%s：%s" % [tag, label, String(line.get("text", ""))]
	var before := _format_num(float(line.get("before", 0.0)))
	var after := _format_num(float(line.get("after", 0.0)))
	var delta := float(line.get("delta", 0.0))
	var unit := String(line.get("unit", ""))
	var sign := "+" if delta > 0.0 else ""
	return "%s%s %s → %s（%s%s%s）" % [tag, label, before, after, sign, _format_num(delta), unit]


func _audience_tag(audience: String) -> String:
	match audience:
		"hero":
			return "[英雄] "
		"ally":
			return "[友军] "
		"enemy":
			return "[敌军] "
		_:
			return ""


func _audience_color(payload: Dictionary) -> Color:
	var lines: Array = payload.get("lines", [])
	if lines.is_empty():
		return Color.WHITE
	return _line_color(lines[0])


func _line_color(line: Dictionary) -> Color:
	var audience := String(line.get("audience", ""))
	return AUDIENCE_COLORS.get(audience, Color(0.93, 0.91, 0.84))


## 圆整显示，去掉无意义的 .0
func _format_num(value: float) -> String:
	if absf(value - roundf(value)) < 0.0001:
		return str(int(round(value)))
	return "%.1f" % value


## 测试用：当前历史条数、待播条数
func history_count() -> int:
	return _history.size()


func queue_count() -> int:
	return _queue.size()


func is_detail_open() -> bool:
	return _detail_open
