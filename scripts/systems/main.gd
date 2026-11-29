extends Node2D
## 游戏场景根节点。
## PR2：用开发地图摆出两个 AI 势力的基地，玩家有一个英雄；左上角的文字是调试状态。
## PR4：文字里多了军队状态和 AI 队友对信号的回应。
## PR5：文字里多了英雄的等级、经验、技能和学技能的提示。
## PR6：地图上有了中立营地，文字里列出还没清的。
## PR7 换成读关卡配置 + 正式 HUD。

const HeroScript := preload("res://scripts/units/hero.gd")
const HeroCommandScript := preload("res://scripts/systems/hero_command.gd")
const LevelBuilder := preload("res://scripts/systems/level_builder.gd")

## 英雄出生点：友方主基地右上方
const HERO_SPAWN := Vector2(560, 1330)
const HELP_TEXT := "右键移动 / A 再左键攻击移动 / S 停 / H 驻守 / 空格回英雄 / Alt+左键 友军进攻 / Alt+右键 友军防守 / 方向键或屏幕边缘移镜头 / 滚轮缩放 / G 网格"
const SKILL_HINT := "Q W E R 放技能（没学的按一下就学，Ctrl+键 升一级）/ 选目标时左键确认、右键或 Esc 取消"
const ALERT_SECONDS := 5.0
const SKILL_KEYS := ["Q", "W", "E", "R"]

var hero: HeroScript
var _bases: Dictionary = {}
var _alert_text := ""
var _alert_until: float = -1.0

@onready var ground: Node2D = $Ground
@onready var camera: Camera2D = $Camera2D
@onready var hero_command: HeroCommandScript = $HeroCommand
@onready var debug_label: Label = $Hud/DebugLabel


func _ready() -> void:
	_bases = LevelBuilder.build_dev_level()
	var ally: PlayerState = _bases["ally"]["player"]
	hero = World.spawn_unit("hu_archmage", ally, HERO_SPAWN)
	hero_command.bind_hero(hero)
	camera.jump_to(hero.global_position)
	ground.map_rect = World.map_rect
	ground.queue_redraw()
	EventBus.alert.connect(_on_alert)
	EventBus.hero_leveled_up.connect(_on_hero_leveled_up)


func _process(_delta: float) -> void:
	var lines: Array[String] = [HELP_TEXT, SKILL_HINT]
	for line in _hero_lines():
		lines.append(line)
	if GameClock.now < _alert_until:
		lines.append(">> " + _alert_text)
	for side in ["ally", "enemy"]:
		lines.append("%s   %s" % [_bases[side]["ai"].status_line(), _bases[side]["army"].status_line()])
	lines.append(_camp_line())
	debug_label.text = "\n".join(lines)


## 还没清的营地，按名字合并计数（PR7 换成小地图上的标记）
func _camp_line() -> String:
	var left := {}
	for camp in World.camps:
		if is_instance_valid(camp) and not camp.is_captured:
			left[camp.name_cn] = int(left.get(camp.name_cn, 0)) + 1
	if left.is_empty():
		return "营地：全部清掉了"
	var names: Array = left.keys()
	names.sort()
	var parts: Array[String] = []
	for n in names:
		parts.append("%s ×%d" % [n, left[n]])
	return "营地（未清）：" + "  ".join(parts)


## 左上角关于英雄的几行文字（PR7 换成正式的英雄面板）
func _hero_lines() -> Array[String]:
	var lines: Array[String] = []
	if hero == null or not is_instance_valid(hero):
		return lines
	if hero.dead:
		lines.append("%s 倒下了，%.0f 秒后复活" % [hero.stats.name_cn, hero.respawn_time_left()])
		return lines
	lines.append("%s  Lv%d   血 %.0f/%.0f   法力 %.0f/%.0f   经验 %.0f（再 %s 升级）   技能点 %d" % [
		hero.stats.name_cn, hero.level, hero.hp, hero.max_hp(), hero.mana, hero.max_mana(), hero.xp,
		("%.0f" % hero.xp_to_next_level()) if hero.level < hero.max_level() else "—", hero.skill_points])
	var parts: Array[String] = []
	for i in hero.skill_count():
		parts.append("%s %s" % [SKILL_KEYS[i], hero.skill_text(i)])
	lines.append("  ".join(parts))
	var hint: String = hero_command.aiming_text()
	if hint != "":
		lines.append(hint)
	return lines


## AI 队友对信号的回应、学技能的提示等，在屏幕上停几秒
func _on_alert(message: String, _world_pos: Vector2) -> void:
	_alert_text = message
	_alert_until = GameClock.now + ALERT_SECONDS


func _on_hero_leveled_up(_hero, new_level: int) -> void:
	_on_alert("英雄升到 %d 级，得到 1 个技能点" % new_level, hero.global_position)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("debug_grid"):
		ground.toggle_grid()
