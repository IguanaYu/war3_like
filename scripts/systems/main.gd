extends Node2D
## 关卡场景。PR7 起由游戏流程壳（shell.gd）在选关之后打开；直接运行本场景、测试、截图时加载 standard 关。
## 这里做四件事：按关卡配置摆出世界、生成英雄、监视胜负、给 HUD 提供状态。
## 镜头、英雄指令、HUD 各是自己的脚本。PR2–PR6 这里是开发地图 + 左上角的调试文字。

const HeroScript := preload("res://scripts/units/hero.gd")
const HeroCommandScript := preload("res://scripts/systems/hero_command.gd")
const LevelBuilder := preload("res://scripts/systems/level_builder.gd")

## 多久看一次双方的主基地还在不在
const END_CHECK_SECONDS := 0.5

## 要加载哪一关（data/levels.json 的 key）。空 = standard
@export var level_key := ""

var level: Dictionary
var ended := false                 # 这一关已经分出胜负，不再重复发信号
var hero: HeroScript
var _bases: Dictionary = {}
var _kills_by_hero := 0
var _end_timer: float = END_CHECK_SECONDS

@onready var ground: Node2D = $Ground
@onready var camera: Camera2D = $Camera2D
@onready var hud: CanvasLayer = $Hud
@onready var hero_command: HeroCommandScript = $HeroCommand


func _ready() -> void:
	var key := level_key if level_key != "" else LevelBuilder.DEFAULT_LEVEL
	_bases = LevelBuilder.build_level(key)
	level = _bases["level"]
	hero = World.spawn_unit("hu_archmage", ally_player(), _bases["hero_spawn"])
	hero_command.bind_hero(hero)
	camera.jump_to(hero.global_position)
	ground.map_rect = World.map_rect
	ground.queue_redraw()
	hud.setup(self)
	World.unit_died.connect(_on_unit_died)


func _process(_delta: float) -> void:
	if is_queued_for_deletion():
		return
	hud.refresh()


func _physics_process(delta: float) -> void:
	if ended:
		return
	_end_timer -= delta
	if _end_timer <= 0.0:
		_end_timer = END_CHECK_SECONDS
		_check_end()


func ally_player() -> PlayerState:
	return _bases["ally"]["player"]


## 某一方的 {"player", "hall", "ai", "army"}，side 是 "ally" 或 "enemy"
func side(side_name: String) -> Dictionary:
	return _bases[side_name]


## 某一方清掉了几个营地
func camps_cleared_by(team: PlayerState) -> int:
	var n := 0
	for camp in World.camps:
		if is_instance_valid(camp) and camp.is_captured and camp.captured_by == team:
			n += 1
	return n


# ---------------------------------------------------------------------------
# 胜负
# ---------------------------------------------------------------------------

## 敌方主基地没了算赢，友方主基地没了算输。两边同一帧都没了算输（守好自己的基地优先）
func _check_end() -> void:
	if _hall_gone("enemy"):
		_end("victory")
	elif _hall_gone("ally"):
		_end("defeat")


func _hall_gone(side_name: String) -> bool:
	var hall = _bases[side_name]["hall"]
	return not is_instance_valid(hall) or hall.dead


func _end(result: String) -> void:
	ended = true
	EventBus.level_ended.emit(result)


## 结算画面要的数字
func get_result_stats() -> Dictionary:
	var hero_level := 0
	var hero_name := ""
	if hero != null and is_instance_valid(hero):
		hero_level = hero.level
		hero_name = hero.stats.name_cn
	return {
		"time": GameClock.now,
		"hero_name": hero_name,
		"hero_level": hero_level,
		"kills": _kills_by_hero,
		"camps_cleared": camps_cleared_by(ally_player()),
		"camps_total": World.camps.size(),
	}


func _on_unit_died(_unit, killer) -> void:
	if killer == hero:
		_kills_by_hero += 1


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("debug_grid"):
		ground.toggle_grid()
