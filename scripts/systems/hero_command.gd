extends Node
## 英雄指令：把鼠标和快捷键翻译成英雄的命令。玩家只控英雄，所以不需要框选和编队。
##   右键          = 移动；点到敌人身上 = 攻击它
##   A 再左键      = 攻击移动（再按一次 A 取消）
##   S / H         = 停止 / 驻守
##   空格 / F1     = 镜头回到英雄
##   Q W E R       = 放对应位置的技能。还没学的：直接学（PR5）
##   Ctrl + Q W E R = 给已经学会的技能升一级（PR5）
##   左键          = 正在选技能目标时，确认目标点 / 目标单位（PR5）
##   Alt + 左键    = 让 AI 队友进攻此处（PR4）
##   Alt + 右键    = 让 AI 队友防守此处（PR4）
## 选目标时按右键或 Esc 取消。

const HeroScript := preload("res://scripts/units/hero.gd")
const SignalMarkerScript := preload("res://scripts/systems/signal_marker.gd")
const BuildingScript := preload("res://scripts/buildings/building.gd")

const SKILL_ACTIONS := ["skill_1", "skill_2", "skill_3", "skill_4"]
const SKILL_KEYS := ["Q", "W", "E", "R"]

var hero: HeroScript
var sustain: Node = null            # 补给系统（V2-02）
var _pending_attack_move := false
var _aiming := -1                  # 正在给第几个技能选目标（-1 = 没有）


## 关卡生成英雄后调用。英雄始终处于选中状态
func bind_hero(unit: HeroScript) -> void:
	hero = unit
	hero.is_selected = true


## 由 Main 注入补给系统（V2-02）
func bind_sustain(node: Node) -> void:
	sustain = node


## 请求使用野外补给（物理键 1 和 HUD 按钮都走这里）。返回是否开始引导
func request_use_field_supply() -> bool:
	if sustain == null or not is_instance_valid(sustain):
		return false
	# 先清掉未提交的选点，再交给补给节点
	if _aiming >= 0:
		_cancel_aim()
	if _pending_attack_move:
		_pending_attack_move = false
	if sustain.has_method("request_use_field_supply"):
		return sustain.request_use_field_supply()
	return false


## 发出移动 / 攻击 / 停止 / 技能等指令时，取消正在进行的补给引导
func _cancel_sustain_use() -> void:
	if sustain != null and is_instance_valid(sustain) and sustain.has_method("cancel_field_supply_use"):
		sustain.cancel_field_supply_use()


func _unhandled_input(event: InputEvent) -> void:
	# 给队友发信号不依赖英雄（英雄死了也能发）
	if event.is_action_pressed("signal_attack"):
		_send_signal("attack")
		return
	if event.is_action_pressed("signal_defend"):
		_send_signal("defend")
		return
	if event.is_action_pressed("pause"):
		# 正在选技能目标或攻击移动：Esc 只取消这个，并且吞掉这一下，不让 HUD 的暂停菜单弹出来。
		# 本节点在场景树里排在 HUD 后面，会先收到未处理的输入
		if _aiming >= 0 or _pending_attack_move:
			_cancel_aim()
			get_viewport().set_input_as_handled()
		return
	if hero == null or not is_instance_valid(hero):
		return
	for i in SKILL_ACTIONS.size():
		if event.is_action_pressed(SKILL_ACTIONS[i]):
			if Input.is_key_pressed(KEY_CTRL):
				_try_learn(i)
			else:
				_press_skill(i)
			return
	# 正在选技能目标：左键确认，右键取消。别的指令先不响应
	if _aiming >= 0:
		if event.is_action_pressed("select_click"):
			_confirm_aim(hero.get_global_mouse_position())
		elif event.is_action_pressed("cmd_move"):
			_cancel_aim()
		return
	if hero.dead:
		return
	if event.is_action_pressed("use_field_supply"):
		request_use_field_supply()
		return
	if event.is_action_pressed("cmd_move"):
		_pending_attack_move = false
		# 点到敌人身上 = 攻击它，点空地 = 移动
		var click := hero.get_global_mouse_position()
		var target = World.pick_hostile_at(click, 18.0, hero.player)
		if target != null:
			hero.issue_attack(target)
		else:
			hero.issue_move(click)
		_cancel_sustain_use()
	elif event.is_action_pressed("cmd_attack_move"):
		_pending_attack_move = not _pending_attack_move
	elif event.is_action_pressed("select_click") and _pending_attack_move:
		_pending_attack_move = false
		hero.issue_attack_move(hero.get_global_mouse_position())
		_cancel_sustain_use()
	elif event.is_action_pressed("cmd_stop"):
		hero.stop()
		_cancel_sustain_use()
	elif event.is_action_pressed("cmd_hold"):
		hero.hold_position()
		_cancel_sustain_use()
	elif event.is_action_pressed("hero_center"):
		var cam := get_viewport().get_camera_2d()
		if cam != null and cam.has_method("jump_to"):
			cam.jump_to(hero.global_position)


# ---------------------------------------------------------------------------
# 技能
# ---------------------------------------------------------------------------

## 按了一下技能键。还没学：学它。学了：按技能的类型，要么直接放，要么进入选目标
func _press_skill(index: int) -> void:
	if hero.dead:
		return
	var data: SkillData = hero.skill_data(index)
	if hero.skill_level(index) == 0:
		if hero.can_learn(index):
			_learn(index)
		else:
			_say("%s：%s" % [data.name_cn, hero.cannot_learn_reason(index)])
		return
	if hero.is_stunned():
		_say("%s：%s" % [data.name_cn, hero.cannot_cast_reason(index)])
		return
	match data.target:
		"passive":
			_say("%s 是被动技能" % data.name_cn)
		"none":
			_cast_or_say(index, Vector2.ZERO, null)
		_:
			_aiming = index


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
	var data: SkillData = hero.skill_data(index)
	var target = null
	match data.target:
		"enemy":
			target = World.pick_hostile_at(click, 20.0, hero.player)
			if target == null or target is BuildingScript:
				_say("%s：要点一个敌方单位" % data.name_cn)
				return
		"ally":
			target = World.pick_ally_at(click, 20.0, hero.player)
			if target == null:
				_say("%s：要点一个己方单位或建筑" % data.name_cn)
				return
	_cast_or_say(index, click, target)


func _cancel_aim() -> void:
	_aiming = -1
	_pending_attack_move = false


## 正在选目标时给玩家看的提示；没在选返回空串
func aiming_text() -> String:
	if _aiming < 0 or hero == null or not is_instance_valid(hero):
		return ""
	return "给【%s】选目标：左键确认，右键或 Esc 取消" % hero.skill_data(_aiming).name_cn


func is_aiming() -> bool:
	return _aiming >= 0


## 是否正等着玩家点一个攻击移动的目标点（镜头 / 鼠标样式会用到）
func is_aiming_attack_move() -> bool:
	return _pending_attack_move


## 提示文字发到 EventBus.alert，主场景负责显示
func _say(message: String) -> void:
	var pos: Vector2 = hero.global_position if hero != null and is_instance_valid(hero) else Vector2.ZERO
	EventBus.alert.emit(message, pos)


# ---------------------------------------------------------------------------
# 信号
# ---------------------------------------------------------------------------

## 给 AI 队友发信号，并在地上画个标记
func _send_signal(kind: String) -> void:
	var cam := get_viewport().get_camera_2d()
	var pos: Vector2 = cam.get_global_mouse_position() if cam != null else Vector2.ZERO
	EventBus.ally_signal.emit(kind, pos)
	var marker: SignalMarkerScript = SignalMarkerScript.new()
	marker.setup(pos, kind)
	World.add_effect(marker)
