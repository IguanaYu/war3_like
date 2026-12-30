extends Node
## 英雄指令（V2-04）：把鼠标和快捷键翻译成英雄的命令，并提供只读查看、命令提示和友军信号回执。
##   右键          = 移动；点到敌人身上 = 攻击它
##   A 再左键      = 攻击移动（再按一次 A 取消）
##   S / H         = 停止 / 驻守
##   空格 / F1     = 镜头回到英雄
##   Q W E R       = 放对应位置的技能；还没学的直接学
##   Ctrl + QWER   = 给已学会的技能升一级
##   1             = 使用野外补给（V2-02）
##   左键          = 选技能目标 / 攻击移动落点 / 打开或清除查看
##   Alt + 左/右   = 友军进攻 / 防守信号
## 选目标时按右键或 Esc 取消。

const HeroScript := preload("res://scripts/units/hero.gd")
const SignalMarkerScript := preload("res://scripts/systems/signal_marker.gd")
const BuildingScript := preload("res://scripts/buildings/building.gd")
const UnitScript := preload("res://scripts/units/unit.gd")

const SKILL_ACTIONS := ["skill_1", "skill_2", "skill_3", "skill_4"]
const SKILL_KEYS := ["Q", "W", "E", "R"]

signal inspected_changed(target)
signal command_hint_changed(text: String)
signal ally_signal_display_changed(display: Dictionary)

var hero: HeroScript
var sustain: Node = null            # 补给系统（V2-02）
var _pending_attack_move := false
var _aiming := -1                  # 正在给第几个技能选目标（-1 = 没有）

var _is_input_blocked = null
var _request_ally_signal = null
var _inspected = null               # WeakRef，查看对象
var _command_hint := ""
var _hint_until := INF
var _command_marker: Dictionary = {}
var _locked_target: WeakRef
var _ally_signal_display: Dictionary = {}
var _minimap_signal: Dictionary = {}


## 关卡生成英雄后调用。英雄始终处于选中状态
func bind_hero(unit: HeroScript) -> void:
	hero = unit
	hero.is_selected = true


## 注入世界输入门控和友军信号同步入口（由 Main 调用，V2-04）
func setup_context(is_input_blocked: Callable, request_ally_signal: Callable) -> void:
	_is_input_blocked = is_input_blocked
	_request_ally_signal = request_ally_signal


## 由 Main 注入补给系统（V2-02）
func bind_sustain(node: Node) -> void:
	sustain = node


func _process(_delta: float) -> void:
	if is_instance_valid(hero) and hero.dead and (_aiming >= 0 or _pending_attack_move or not _command_marker.is_empty()):
		_cancel_aim()
		_clear_command_marker()
	elif GameClock.now >= _hint_until:
		_set_hint("")


# ---------------------------------------------------------------------------
# 输入
# ---------------------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.echo:
		return
	# 世界输入被门控（暂停、结算、蓝图模态等）时，世界控制直接返回
	if _is_input_blocked != null and _is_input_blocked.call():
		return
	if event is InputEventMouse:
		var camera := get_viewport().get_camera_2d()
		if camera != null and camera.has_method("view_rect") and not camera.view_rect().has_point(event.position):
			return
	# Alt 信号不依赖英雄（英雄死了也能发）
	if event.is_action_pressed("signal_attack"):
		_send_signal("attack", _world_from_event(event))
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("signal_defend"):
		_send_signal("defend", _world_from_event(event))
		get_viewport().set_input_as_handled()
		return
	# Esc：有选点先取消，吞掉这一下；没有选点交给 HUD（暂停菜单）
	if event.is_action_pressed("pause"):
		if _aiming >= 0 or _pending_attack_move:
			_cancel_aim()
			get_viewport().set_input_as_handled()
		return
	if hero == null or not is_instance_valid(hero):
		return
	# 空格 / F1 回英雄（倒下或正在选点也可定位）
	if event.is_action_pressed("hero_center"):
		var cam := get_viewport().get_camera_2d()
		if cam != null and cam.has_method("jump_to"):
			cam.jump_to(hero.global_position)
		get_viewport().set_input_as_handled()
		return
	# 1 野外补给
	if event.is_action_pressed("use_field_supply"):
		request_use_field_supply()
		get_viewport().set_input_as_handled()
		return
	# QWER / Ctrl+QWER
	for i in SKILL_ACTIONS.size():
		if event.is_action_pressed(SKILL_ACTIONS[i]):
			if (event.ctrl_pressed if event is InputEventKey else Input.is_key_pressed(KEY_CTRL)):
				_try_learn(i)
			else:
				_press_skill(i)
			get_viewport().set_input_as_handled()
			return
	if hero.dead:
		if event.is_action_pressed("select_click"):
			_inspect_at(_world_from_event(event))
			get_viewport().set_input_as_handled()
		return
	# S / H / A
	if event.is_action_pressed("cmd_stop"):
		_cancel_aim()
		hero.stop()
		_cancel_sustain_use()
		_set_command_marker("stop", hero.global_position, hero.global_position, PackedVector2Array(), "accepted", 0.35)
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("cmd_hold"):
		_cancel_aim()
		hero.hold_position()
		_cancel_sustain_use()
		_set_command_marker("hold", hero.global_position, hero.global_position, PackedVector2Array(), "accepted", INF)
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("cmd_attack_move"):
		_pending_attack_move = not _pending_attack_move
		if _aiming >= 0:
			_aiming = -1
		_set_hint("攻击移动 · 左键确认，右键或 Esc 取消" if _pending_attack_move else "", INF)
		get_viewport().set_input_as_handled()
		return
	# 技能选点先消费地图点击，避免一次点击同时移动和施放。
	if _aiming >= 0:
		if event.is_action_pressed("select_click"):
			_confirm_aim(_world_from_event(event))
			get_viewport().set_input_as_handled()
		elif event.is_action_pressed("cmd_move"):
			_cancel_aim()
			get_viewport().set_input_as_handled()
		return
	# 普通右键
	if event.is_action_pressed("cmd_move"):
		var click := _world_from_event(event)
		if _pending_attack_move:
			_pending_attack_move = false
			_set_hint("")
			_issue_attack_order(click)
		else:
			_issue_attack_order(click)
		get_viewport().set_input_as_handled()
		return
	# 普通左键
	if event.is_action_pressed("select_click"):
		var click := _world_from_event(event)
		if _pending_attack_move:
			_pending_attack_move = false
			_set_hint("")
			_issue_ground_order(click, true)
		else:
			_inspect_at(click)
		get_viewport().set_input_as_handled()
		return


## 事件坐标 -> 世界坐标（鼠标事件用事件坐标，合成非鼠标事件回退读当前光标）
func _world_from_event(event: InputEvent) -> Vector2:
	if event is InputEventMouseButton or event is InputEventMouseMotion:
		return get_viewport().get_canvas_transform().affine_inverse() * (event as InputEventMouse).position
	if hero != null and is_instance_valid(hero):
		return hero.get_global_mouse_position()
	return Vector2.ZERO


# ---------------------------------------------------------------------------
# 技能
# ---------------------------------------------------------------------------

## 按了一下技能键。还没学：学它。学了：按技能的类型，要么直接放，要么进入选目标
func _press_skill(index: int) -> void:
	if hero.dead:
		return
	_cancel_aim()
	var data: SkillData = hero.skill_data(index)
	if hero.skill_level(index) == 0:
		if hero.can_learn(index):
			_learn(index)
		else:
			_say("%s：%s" % [data.name_cn, hero.cannot_learn_reason(index)])
		return
	match data.target:
		"passive":
			_say("%s 是被动技能" % data.name_cn)
		"none":
			_cast_or_say(index, Vector2.ZERO, null)
		_:
			var reason: String = hero.cannot_cast_reason(index)
			if not reason.is_empty():
				_say("%s：%s" % [data.name_cn, reason])
				return
			_aiming = index
			_set_hint(_aim_hint(data), INF)


## Ctrl + 技能键：升一级
func _try_learn(index: int) -> void:
	if hero.dead:
		return
	if hero.skill_level(index) == 0:
		_say("%s 还没学，直接按 %s 学会它" % [hero.skill_data(index).name_cn, SKILL_KEYS[index]])
		return
	if hero.can_learn(index):
		_learn(index)
	else:
		_say("%s：%s" % [hero.skill_data(index).name_cn, hero.cannot_learn_reason(index)])


func _learn(index: int) -> void:
	var name := hero.skill_data(index).name_cn
	hero.learn_skill(index)
	_say("学会了 %s %d 级" % [name, hero.skill_level(index)])


func _cast_or_say(index: int, target_pos: Vector2, target) -> void:
	if hero.cast_skill(index, target_pos, target):
		_cancel_sustain_use()
		return
	_say("%s：%s" % [hero.skill_data(index).name_cn, hero.cannot_cast_reason(index, target_pos, target)])


## 选目标时点了左键：按技能类型在点击处找目标
func _confirm_aim(click: Vector2) -> void:
	var index := _aiming
	_aiming = -1
	_set_hint("")
	var data: SkillData = hero.skill_data(index)
	var target = null
	if not click.is_finite() or not PathGrid.rect.has_point(click):
		_show_rejected(click, "目标在地图外")
		return
	match data.target:
		"enemy":
			target = World.pick_hostile_at(click, 20.0, hero.player)
			if target == null or target is BuildingScript:
				_say("%s：要点一个敌方单位" % data.name_cn)
				return
		"ally":
			target = World.pick_ally_at(click, 20.0, hero.player)
			# 天涯咫尺（V5-04）：群体传送可以落在任意位置，没点中己方目标就落在点击处
			if target == null and not hero.skill_flags(data.key).has("free_landing"):
				_say("%s：要点一个己方单位或建筑" % data.name_cn)
				return
	_cast_or_say(index, click, target)


func _cancel_aim() -> void:
	_aiming = -1
	_pending_attack_move = false
	_set_hint("")


## 取消所有待选（蓝图面板打开、关卡结束等用，V2-04）
func cancel_pending_targeting() -> void:
	_cancel_aim()


## 正在选目标时给玩家看的提示；没在选返回空串
func aiming_text() -> String:
	if _aiming < 0 or hero == null or not is_instance_valid(hero):
		return ""
	return _aim_hint(hero.skill_data(_aiming))


## 选目标时的提示文字。目标要是"友方"的只有群体传送：拿了天涯咫尺（V5-04）写"点地图上任意位置"，
## 没拿写清楚据点也能点（己方清掉的据点中心有一面营地旗帜）
func _aim_hint(data: SkillData) -> String:
	if data.target == "ally" and is_instance_valid(hero):
		if hero.skill_flags(data.key).has("free_landing"):
			return "给【%s】选落点：点地图上任意位置，左键确认，右键或 Esc 取消" % data.name_cn
		return "给【%s】选目标：点己方单位、建筑或己方清掉的据点，左键确认，右键或 Esc 取消" % data.name_cn
	return "给【%s】选目标：左键确认，右键或 Esc 取消" % data.name_cn


func is_aiming() -> bool:
	return _aiming >= 0


## 是否正等着玩家点一个攻击移动的目标点（镜头 / 鼠标样式会用到）
func is_aiming_attack_move() -> bool:
	return _pending_attack_move


# ---------------------------------------------------------------------------
# 地面命令与明确攻击
# ---------------------------------------------------------------------------

## 普通移动 / 攻击移动的地面命令。先探测可走性，再走英雄发令唯一入口
func _issue_ground_order(click: Vector2, attack_move: bool) -> void:
	if not click.is_finite() or not PathGrid.rect.has_point(click):
		_show_rejected(click, "目标在地图外")
		return
	var planned := PathGrid.find_path(hero.global_position, click, true)
	if planned.is_empty():
		_show_rejected(click, "没有可走的路线")
		return
	if attack_move:
		hero.issue_attack_move(click)
	else:
		hero.issue_move(click)
	var committed: PackedVector2Array = hero.move_path
	if committed.is_empty():
		_show_rejected(click, "没有可走的路线")
		return
	_cancel_sustain_use()
	var end: Vector2 = committed[committed.size() - 1]
	var partial: bool = end.distance_to(click) > 1.0
	var lifetime := 0.9 if partial else (0.8 if attack_move else 0.65)
	_set_command_marker("attack_move" if attack_move else "move", click, end, committed.duplicate(), "partial" if partial else "accepted", lifetime)
	_set_hint("眩晕中，恢复后执行" if hero.is_stunned() else ("已改走可达位置" if partial else ("攻击移动" if attack_move else "")))


## 右键：点到敌人攻击它，点空地移动。射程外要求能完整寻路到接触点
func _issue_attack_order(click: Vector2) -> void:
	if not click.is_finite() or not PathGrid.rect.has_point(click):
		_show_rejected(click, "目标在地图外")
		return
	var target = World.pick_hostile_at(click, 18.0, hero.player)
	if target == null:
		_issue_ground_order(click, false)
		return
	var hit: Vector2 = target.hit_point(hero.global_position)
	if hero.global_position.distance_to(hit) <= hero.stats.attack_range_px:
		hero.issue_attack(target)
		_cancel_sustain_use()
		_show_attack_lock(target)
		return
	# 射程外：要求能完整寻路到接触点
	if PathGrid.find_path(hero.global_position, hit, false).is_empty():
		_show_rejected(click, "无法接近目标")
		return
	hero.issue_attack(target)
	_cancel_sustain_use()
	_show_attack_lock(target)


func _show_attack_lock(target) -> void:
	_set_command_marker("attack", target.hit_point(hero.global_position), target.hit_point(hero.global_position), PackedVector2Array(), "accepted", 1.25)
	_locked_target = weakref(target)


func _show_rejected(click: Vector2, reason: String) -> void:
	_set_command_marker("rejected", click, click, PackedVector2Array(), "rejected", 0.7)
	_set_hint(reason)


func _set_command_marker(kind: String, requested: Vector2, actual: Vector2, path: PackedVector2Array, status: String, seconds: float) -> void:
	_locked_target = null
	_command_marker = {"kind": kind, "requested": requested, "actual": actual, "path": path, "status": status, "until": GameClock.now + seconds}


func _clear_command_marker() -> void:
	_locked_target = null
	_command_marker = {}


func _set_hint(text: String, seconds: float = 2.0) -> void:
	_hint_until = INF if text.is_empty() else GameClock.now + seconds
	if _command_hint == text:
		return
	_command_hint = text
	command_hint_changed.emit(text)


# ---------------------------------------------------------------------------
# 只读查看
# ---------------------------------------------------------------------------

func _inspect_at(click: Vector2) -> void:
	var target = World.pick_inspectable_at(click)
	if target == null:
		clear_inspection()
		return
	inspect_target(target)


func inspect_target(target) -> void:
	var ref: WeakRef = weakref(target)
	if _inspected != null and _inspected.get_ref() == target:
		return
	_inspected = ref
	inspected_changed.emit(target)


func clear_inspection() -> void:
	if _inspected == null or _inspected.get_ref() == null:
		_inspected = null
		return
	_inspected = null
	inspected_changed.emit(null)


func get_inspected_target() -> Node:
	if _inspected == null:
		return null
	return _inspected.get_ref() as Node


# ---------------------------------------------------------------------------
# 补给
# ---------------------------------------------------------------------------

## 请求使用野外补给（物理键 1 和 HUD 按钮都走这里）。返回是否开始引导
func request_use_field_supply() -> bool:
	if _is_input_blocked != null and _is_input_blocked.call():
		return false
	if sustain == null or not is_instance_valid(sustain):
		return false
	if _aiming >= 0:
		_cancel_aim()
	if _pending_attack_move:
		_pending_attack_move = false
		_set_hint("")
	if sustain.has_method("request_use_field_supply"):
		return sustain.request_use_field_supply()
	return false


## 发出移动 / 攻击 / 停止 / 技能等指令时，取消正在进行的补给引导
func _cancel_sustain_use() -> void:
	if sustain != null and is_instance_valid(sustain) and sustain.has_method("cancel_field_supply_use"):
		sustain.cancel_field_supply_use()


# ---------------------------------------------------------------------------
# 提示文字
# ---------------------------------------------------------------------------

func _say(message: String) -> void:
	var pos: Vector2 = hero.global_position if hero != null and is_instance_valid(hero) else Vector2.ZERO
	EventBus.alert.emit(message, pos)


## 当前命令提示（短提示 / 持续选点提示），由 HUD 显示
func command_hint() -> String:
	return _command_hint


## 选点状态快照（绘制和测试用，按值返回）
func targeting_snapshot() -> Dictionary:
	if _aiming >= 0 and is_instance_valid(hero) and not hero.dead:
		var data: SkillData = hero.skill_data(_aiming)
		var cursor := hero.get_global_mouse_position()
		var target = null
		if data.target == "enemy":
			target = World.pick_hostile_at(cursor, 20.0, hero.player)
		elif data.target == "ally":
			target = World.pick_ally_at(cursor, 20.0, hero.player)
		var valid: bool = PathGrid.rect.has_point(cursor) and hero.can_cast(_aiming, cursor, target)
		return {"mode": "skill", "index": _aiming, "message": aiming_text(),
			"range": data.range_px * hero.skill_mod(data.key, "range_mult"), "radius": hero.skill_radius(data), "target_kind": data.target,
			"origin": hero.global_position, "cursor": cursor, "target": target, "valid": valid}
	if _pending_attack_move:
		return {"mode": "attack_move", "index": -1, "message": "攻击移动 · 左键确认，右键或 Esc 取消"}
	return {"mode": "none", "index": -1, "message": ""}


## 命令标记快照（过期返回空字典）
func command_marker_snapshot() -> Dictionary:
	if _command_marker.is_empty():
		return {}
	if GameClock.now >= float(_command_marker.get("until", 0.0)):
		_clear_command_marker()
		return {}
	var snapshot := _command_marker.duplicate(true)
	if snapshot["kind"] == "hold":
		if not is_instance_valid(hero) or hero.state != UnitScript.State.HOLD:
			_clear_command_marker()
			return {}
		snapshot["actual"] = hero.global_position
	elif snapshot["kind"] == "attack":
		var target = _locked_target.get_ref() if _locked_target != null else null
		if not is_instance_valid(target) or target.dead or not is_instance_valid(hero):
			_clear_command_marker()
			return {}
		snapshot["actual"] = target.hit_point(hero.global_position)
		if target is BuildingScript:
			snapshot["rect"] = target.rect()
	return snapshot


## 友军信号显示快照
func ally_signal_marker_snapshot() -> Dictionary:
	return _ally_signal_display.duplicate(true) if GameClock.now < float(_ally_signal_display.get("until", 0.0)) else {}


func ally_signal_minimap_snapshot() -> Dictionary:
	return _minimap_signal.duplicate(true) if GameClock.now < float(_minimap_signal.get("until", 0.0)) else {}


# ---------------------------------------------------------------------------
# 友军信号
# ---------------------------------------------------------------------------

## 给 AI 队友发信号。正式入口走同步回执，兼容入口仍发 EventBus.ally_signal
func _send_signal(kind: String, pos: Vector2) -> void:
	if _request_ally_signal != null:
		var result: Dictionary = _request_ally_signal.call(kind, pos)
		var accepted: bool = result.get("status") == "accepted"
		var actual: Vector2 = result.get("actual", pos)
		result["until"] = GameClock.now + (1.4 if accepted else 0.7)
		_ally_signal_display = result
		ally_signal_display_changed.emit(result)
		var message := String(result.get("message", ""))
		_say(message)
		if accepted:
			_minimap_signal = result.duplicate()
			_minimap_signal["until"] = GameClock.now + 6.0
			Audio.play("signal")
			EventBus.battle_feedback.emit({
				"kind": "ally_signal", "title": "友军已接令", "source_id": "ally:signal", "world_pos": actual,
				"focus_map": true, "lines": [{"audience": "ally", "label": "行动", "text": message}],
			})
		return
	EventBus.ally_signal.emit(kind, pos)
	var marker: SignalMarkerScript = SignalMarkerScript.new()
	marker.setup(pos, kind)
	World.add_effect(marker)
