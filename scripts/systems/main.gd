extends Node2D
## 游戏场景根节点。
## PR2：用开发地图摆出两个 AI 势力的基地，玩家有一个能移动的英雄；左上角的文字是调试状态。
## PR7 换成读关卡配置 + 正式 HUD。

const HeroCommandScript := preload("res://scripts/systems/hero_command.gd")
const LevelBuilder := preload("res://scripts/systems/level_builder.gd")

## 英雄出生点：友方主基地右上方
const HERO_SPAWN := Vector2(560, 1330)
const HELP_TEXT := "右键移动 / A 再左键攻击移动 / S 停 / H 驻守 / 空格回英雄 / 方向键或屏幕边缘移镜头 / 滚轮缩放 / G 网格"

var hero
var _bases: Dictionary = {}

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


func _process(_delta: float) -> void:
	var lines: Array[String] = [HELP_TEXT]
	for side in ["ally", "enemy"]:
		lines.append(_bases[side]["ai"].status_line())
	debug_label.text = "\n".join(lines)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("debug_grid"):
		ground.toggle_grid()
