extends Control
## 底栏查看卡，显示点选的单位、建筑或据点，并提供可用的据点动作。
## 每 0.2 秒刷新，对象死亡或释放时自动收起。

const UITheme := preload("res://scripts/ui/ui_theme.gd")
const REFRESH_SECONDS := 0.2

signal action_pressed            # 最下面的动作按钮被按下（V3-16，hud 接）

var command: Node = null
var main: Node = null

var _title: Label
var _body: Label
var _scroll: ScrollContainer
var _action_button: Button
var _timer: float = 0.0


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_force_pass_scroll_events = false


func setup(command_node: Node, main_node: Node) -> void:
	command = command_node
	main = main_node
	command.inspected_changed.connect(_on_inspected_changed)


func _on_inspected_changed(_target) -> void:
	_scroll.scroll_vertical = 0
	_refresh()


func _ready() -> void:
	theme = UITheme.build()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	clip_contents = true
	visible = false
	var panel := PanelContainer.new()
	panel.name = "InspectPanel"
	var style := UITheme.panel_box(Color(0.07, 0.08, 0.1), Color(0.5, 0.4, 0.22))
	style.set_content_margin_all(4)
	panel.add_theme_stylebox_override("panel", style)
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	panel.add_child(box)
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 4)
	box.add_child(header)
	_title = UITheme.label("", UITheme.FONT_BODY, UITheme.COLOR_GOLD)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	header.add_child(_title)
	_action_button = UITheme.compact_button("", UITheme.FONT_SMALL)
	_action_button.name = "ActionButton"
	_action_button.custom_minimum_size = Vector2(48.0, 24.0)
	_action_button.visible = false
	_action_button.pressed.connect(func() -> void: action_pressed.emit())
	header.add_child(_action_button)
	var close_button := UITheme.compact_button("关闭", UITheme.FONT_SMALL)
	close_button.name = "CloseButton"
	close_button.custom_minimum_size = Vector2(44.0, 24.0)
	close_button.pressed.connect(func() -> void:
		if is_instance_valid(command):
			command.clear_inspection())
	header.add_child(close_button)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(_scroll)
	_body = UITheme.label("", UITheme.FONT_SMALL)
	_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_scroll.add_child(_body)


func _process(delta: float) -> void:
	_timer -= delta
	if _timer <= 0.0:
		_timer = REFRESH_SECONDS
		_refresh()


## 可选的据点动作：label 空串隐藏；enabled 是 false 时灰着
func set_action(label: String, enabled: bool, tooltip: String) -> void:
	_action_button.visible = label != ""
	_action_button.text = label
	_action_button.disabled = not enabled
	_action_button.tooltip_text = tooltip


## 立刻刷一遍（状态变化的信号来了用；平时每 0.2 秒自己刷）
func refresh_now() -> void:
	_refresh()


func _refresh() -> void:
	if command == null or not is_instance_valid(command):
		visible = false
		return
	var target = command.get_inspected_target()
	if not is_instance_valid(target) or target.is_queued_for_deletion() or target.get("dead") == true:
		visible = false
		return
	visible = true
	_title.text = _title_of(target)
	_body.text = _describe(target)


func _title_of(target) -> String:
	if target.get("stats") != null and target.stats is UnitStats:
		var kind: String = target.stats.kind
		var prefix := ""
		if kind == "hero":
			prefix = "英雄 "
		elif kind == "worker":
			prefix = "工人 "
		elif kind == "creep":
			prefix = "野怪 "
		return "%s%s" % [prefix, target.stats.name_cn]
	if target.get("stats") != null and target.stats is BuildingStats:
		return target.stats.name_cn
	if target.get("name_cn") != null:
		return String(target.name_cn)
	return "对象"


func _describe(target) -> String:
	if target.get("stats") != null and target.stats is UnitStats:
		return _describe_unit(target)
	if target.get("stats") != null and target.stats is BuildingStats:
		return _describe_building(target)
	if target.has_method("feedback_source_id"):
		return _describe_camp(target)
	return ""


func _describe_unit(target) -> String:
	var lines: Array[String] = []
	var team: String = "友军"
	if target.player != null:
		if target.player.team == 1:
			team = "敌军"
		elif target.player.team == 2:
			team = "中立"
	var vitals := "阵营：%s  ·  生命：%d / %d" % [team, int(target.hp), int(target.max_hp())]
	if target.max_mana() > 0.0:
		vitals += "  ·  法力：%d / %d" % [int(target.mana), int(target.max_mana())]
	lines.append(vitals)
	var stats := "攻击：%.0f  ·  护甲：%.1f" % [target.modifiers.get_value("attack_damage"), target.get_armor()]
	if target.stats.kind == "hero":
		stats += "  ·  等级：%d（经验 %d）" % [target.level, int(target.xp)]
	lines.append(stats)
	# 英雄加成 / 友军加成来源（V2-01 复用）
	if main != null and is_instance_valid(main) and target.stats.kind == "hero" and target.player != null \
			and target.player.team == 0:
		var rows: Array = main.get_hero_bonus_rows()
		if not rows.is_empty():
			lines.append("本局加成：")
			for row in rows:
				lines.append("  %s：%s" % [String(row.get("label", "")), String(row.get("text", ""))])
	elif is_instance_valid(main) and is_instance_valid(main.blueprints):
		for row: Dictionary in main.blueprints.get_unit_effects(target):
			lines.append("%s · %s" % [row["label"], row["text"]])
	return "\n".join(lines)


func _describe_building(target) -> String:
	var lines: Array[String] = []
	var status := "已建成" if target.is_constructed else "建造中 %d%%" % int(target.progress * 100.0)
	lines.append("生命：%d / %d  ·  状态：%s" % [int(target.hp), int(target.max_hp()), status])
	if not target.queue.is_empty():
		lines.append("生产队列：%d 个" % target.queue.size())
	if target.is_busy():
		lines.append("研究进度：%d%%" % int(target.research_progress() * 100.0))
	var waves = main.enemy_wave_controller() if is_instance_valid(main) else null
	if is_instance_valid(waves):
		var details: Dictionary = waves.get_source_details(target)
		if not details.is_empty():
			var remaining: int = details["remaining"]
			lines.append("剩余出击波次 %d" % remaining)
			if remaining > 0:
				lines.append("下次出击约 %d 秒后" % ceili(details["seconds_left"]))
	if is_instance_valid(main) and is_instance_valid(main.blueprints):
		var detail: Dictionary = main.blueprints.get_building_detail(target)
		for row: Dictionary in detail.get("lines", []):
			lines.append("%s · %s" % [row["label"], row["text"]])
	if target.player != null and target.stats.key in ["hu_barracks", "hu_arcane_sanctum"] \
			and target.player.ally_blueprint_training_rate > 1.0:
		lines.append("募兵所 · 训练速度 %.0f%%" % (target.player.ally_blueprint_training_rate * 100.0))
	return "\n".join(lines)


func _describe_camp(target) -> String:
	var details: Dictionary = target.get_inspect_details()
	var lines: Array[String] = []
	var states := {"neutral": "未清", "resetting": "守卫正在回巢", "ally": "友军已占领", "enemy": "敌方已占领", "empty": "已清理"}
	var status: String = states.get(details["status"], "")
	lines.append("%s · %s · 守卫 %d / %d · 状态：%s" % [
		details["tier_label"], details["name"], details["guard_count"], details["guard_total"], status,
	])
	var camp_type: String = String(details.get("type", ""))
	if not target.is_captured:
		var intro: String = String(details.get("intro", ""))
		if not intro.is_empty():
			lines.append(intro)
		var guard_names: Array[String] = []
		for guard in details["guards"]:
			guard_names.append("%s %d/%d" % [guard["name"], guard["alive"], guard["total"]])
		if not guard_names.is_empty():
			lines.append("守卫：%s" % "、".join(guard_names))
		var threats: Array = details.get("threats", [])
		if not threats.is_empty():
			lines.append("威胁：%s" % "、".join(threats))
		for reward in details["reward_lines"]:
			lines.append(String(reward))
		if _unlock_shown(camp_type):
			lines.append(String(details.get("unlock_text", "")))
	elif String(details.get("status", "")) == "ally":
		if _unlock_shown(camp_type):
			lines.append(String(details.get("unlock_text", "")))
		# 中立建筑的等级（V4-07）：底栏首屏放得下两行，优先显示等级、进度和传送说明
		var shops = main.get("shops") if is_instance_valid(main) else null
		if is_instance_valid(shops):
			if camp_type in ["hero_shop", "mercenary", "lab"]:
				var level: int = shops.neutral_level()
				var need: int = shops.next_level_need()
				var progress := "已是最高级" if need < 0 else "再 %d 升 %d 级" % [need, level + 1]
				lines.push_front("威名 %d 级：%s · %s" % [level, shops.stock_summary(camp_type), progress])
			lines.insert(1, "营地旗帜：群体传送可以落在它这儿")
	# 分矿营地（V3-16）：解锁以后把"开矿前列清楚的三样"也列在卡里（守卫没清、这一关
	# 没有分矿时不列；按钮和它的文字归 hud 管）
	var expansions = main.get("expansions") if is_instance_valid(main) else null
	if is_instance_valid(expansions) and camp_type == "mine" \
			and String(expansions.status()) not in ["none", "locked"]:
		for row in expansions.info_rows():
			lines.append("%s：%s" % [String(row.get("label", "")), String(row.get("text", ""))])
	if is_instance_valid(main) and is_instance_valid(main.sustain):
		if main.sustain.get_field_pickup_state(target.feedback_source_id()) == "pending":
			lines.append("有一份野外补给可领取")
	return "\n".join(lines)


## 解锁提示只在对应功能做出来以后才显示（V3-03）：系统没挂上时不写这一行
func _unlock_shown(camp_type: String) -> bool:
	if main == null or not is_instance_valid(main):
		return false
	match camp_type:
		"normal":
			return is_instance_valid(main.get("item_loot"))
		"hero_shop", "mercenary", "lab":
			# 商店系统挂上了还不够，要看这一家做出来没有：shops.json 里有哪几家，哪几种据点才显示
			# （V3-05 只有英雄商店，雇佣兵营地和实验室到 13 加进 shops.json 才显示）
			var shops = main.get("shops")
			return is_instance_valid(shops) and shops.handles(camp_type)
		"mine":
			return is_instance_valid(main.get("expansions"))
	return false


## 测试用：当前是否可见
func is_visible_panel() -> bool:
	return visible
