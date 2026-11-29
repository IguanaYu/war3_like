extends Node
## 英雄指令：把鼠标和快捷键翻译成英雄的命令。
## 玩家只控英雄，所以不需要框选和编队。
##   右键        = 移动；点到敌人身上 = 攻击它
##   A 再左键    = 攻击移动（再按一次 A 取消）
##   S / H       = 停止 / 驻守
##   空格 / F1   = 镜头回到英雄
##   Alt + 左键  = 让 AI 队友进攻此处（PR4）
##   Alt + 右键  = 让 AI 队友防守此处（PR4）

const UnitScript := preload("res://scripts/units/unit.gd")
const SignalMarkerScript := preload("res://scripts/systems/signal_marker.gd")

var hero: UnitScript
var _pending_attack_move := false


## 关卡生成英雄后调用。英雄始终处于选中状态
func bind_hero(unit: UnitScript) -> void:
	hero = unit
	hero.is_selected = true


func _unhandled_input(event: InputEvent) -> void:
	# 给队友发信号不依赖英雄（英雄死了也能发）
	if event.is_action_pressed("signal_attack"):
		_send_signal("attack")
		return
	if event.is_action_pressed("signal_defend"):
		_send_signal("defend")
		return
	if hero == null or not is_instance_valid(hero) or hero.dead:
		return
	if event.is_action_pressed("cmd_move"):
		# 点到敌人身上 = 攻击它，点空地 = 移动
		var click := hero.get_global_mouse_position()
		var target = World.pick_hostile_at(click, 18.0, hero.player)
		if target != null:
			hero.issue_attack(target)
		else:
			hero.issue_move(click)
	elif event.is_action_pressed("cmd_attack_move"):
		_pending_attack_move = not _pending_attack_move
	elif event.is_action_pressed("select_click") and _pending_attack_move:
		_pending_attack_move = false
		hero.issue_attack_move(hero.get_global_mouse_position())
	elif event.is_action_pressed("cmd_stop"):
		hero.stop()
	elif event.is_action_pressed("cmd_hold"):
		hero.hold_position()
	elif event.is_action_pressed("hero_center"):
		var cam := get_viewport().get_camera_2d()
		if cam != null and cam.has_method("jump_to"):
			cam.jump_to(hero.global_position)


## 给 AI 队友发信号，并在地上画个标记
func _send_signal(kind: String) -> void:
	var pos: Vector2 = get_viewport().get_camera_2d().get_global_mouse_position() if get_viewport().get_camera_2d() != null else Vector2.ZERO
	EventBus.ally_signal.emit(kind, pos)
	var marker: SignalMarkerScript = SignalMarkerScript.new()
	marker.setup(pos, kind)
	World.add_effect(marker)


## 是否正等着玩家点一个攻击移动的目标点（镜头 / 鼠标样式会用到）
func is_aiming_attack_move() -> bool:
	return _pending_attack_move
