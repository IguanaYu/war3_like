extends Node2D
## 游戏场景根节点。
## PR1：世界 + 开发用障碍 + 可移动的英雄。按 G 切换网格显示。
## PR2 起在这里生成两个 AI 势力的基地；PR7 换成读关卡配置。

const HeroCommandScript := preload("res://scripts/systems/hero_command.gd")

## 开发用障碍（格子坐标），验证绕路用。PR2 换成真正的地图
const DEV_OBSTACLES: Array[Rect2i] = [
	Rect2i(25, 2, 1, 31),      # 中间一堵竖墙，下方留缺口
	Rect2i(6, 30, 8, 2),
	Rect2i(36, 12, 6, 2),
]

var hero

@onready var ground: Node2D = $Ground
@onready var camera: Camera2D = $Camera2D
@onready var hero_command: HeroCommandScript = $HeroCommand


func _ready() -> void:
	World.reset()
	PathGrid.setup(World.map_rect)
	for r in DEV_OBSTACLES:
		PathGrid.set_rect_solid(r, true)
	ground.map_rect = World.map_rect
	ground.queue_redraw()
	var ally := World.add_player(World.TEAM_ALLY, "human")
	hero = World.spawn_unit("hu_archmage", ally, Vector2(320, 1100))
	hero_command.bind_hero(hero)
	camera.jump_to(hero.global_position)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("debug_grid"):
		ground.toggle_grid()
