extends Node
## 游戏流程壳（PR7）：标题 -> 选关 -> 关卡（scenes/main.tscn）-> 结算 -> 选关。
## 关卡场景挂在本节点的 GameHost 下面；各画面画在 Screens 这个 CanvasLayer 上（关卡里的 HUD 在更低的层）。
## 结算和暂停时暂停整棵场景树，所以 Screens 和它的子节点都是 ALWAYS 处理。
## 本场景是工程的启动场景（project.godot 的 run/main_scene）。

const TitleScreen := preload("res://scripts/ui/title_screen.gd")
const LevelSelectScreen := preload("res://scripts/ui/level_select_screen.gd")
const ResultScreen := preload("res://scripts/ui/result_screen.gd")
const LevelBuilder := preload("res://scripts/systems/level_builder.gd")

## 主基地倒下之后，让玩家看两秒再弹结算
const RESULT_DELAY := 2.0

var current_level_key := ""
var game = null
var title_screen
var select_screen
var result_screen

@onready var game_host: Node = $GameHost
@onready var screens: CanvasLayer = $Screens


func _ready() -> void:
	screens.process_mode = Node.PROCESS_MODE_ALWAYS
	title_screen = TitleScreen.new()
	title_screen.name = "TitleScreen"
	select_screen = LevelSelectScreen.new()
	select_screen.name = "LevelSelectScreen"
	result_screen = ResultScreen.new()
	result_screen.name = "ResultScreen"
	for screen in [title_screen, select_screen, result_screen]:
		screens.add_child(screen)
	title_screen.start_requested.connect(_go_to_level_select)
	select_screen.level_chosen.connect(start_level)
	select_screen.back_requested.connect(_show.bind(title_screen))
	result_screen.retry_requested.connect(func() -> void: start_level(current_level_key))
	result_screen.next_requested.connect(_on_next_level)
	result_screen.quit_requested.connect(_quit_to_menu)
	EventBus.level_ended.connect(_on_level_ended)
	EventBus.restart_requested.connect(_restart)
	EventBus.return_to_menu_requested.connect(_quit_to_menu)
	_show(title_screen)


## 开始一关：清掉上一关，摆新的，生成英雄。之后的胜负由 main.gd 监视并发 EventBus.level_ended
func start_level(level_key: String) -> void:
	current_level_key = level_key
	_clear_game()
	get_tree().paused = false
	game = load("res://scenes/main.tscn").instantiate()
	game.level_key = level_key
	game_host.add_child(game)
	for screen in [title_screen, select_screen, result_screen]:
		screen.visible = false


## 关卡结束了：记功勋和解锁，等两秒，停住战场，弹结算
func _on_level_ended(result: String) -> void:
	if game == null or not is_instance_valid(game):
		return
	var stats: Dictionary = game.get_result_stats()
	var level: Dictionary = game.level
	var gain: int = SaveData.record_result(level, result == "victory", float(stats.get("time", 0.0)), int(stats.get("camps_cleared", 0)))
	var next_key := _next_level_key(level)
	await get_tree().create_timer(RESULT_DELAY, true, false, true).timeout
	# 等待的这两秒里玩家可能已经退回了菜单
	if game == null or not is_instance_valid(game):
		return
	get_tree().paused = true
	result_screen.show_result(result, stats, gain, level, next_key)
	result_screen.visible = true


func _restart() -> void:
	start_level(current_level_key)


func _on_next_level() -> void:
	start_level(result_screen.next_level_key)


func _quit_to_menu() -> void:
	_clear_game()
	get_tree().paused = false
	select_screen.refresh()
	_show(select_screen)


func _go_to_level_select() -> void:
	select_screen.refresh()
	_show(select_screen)


func _show(screen) -> void:
	for s in [title_screen, select_screen, result_screen]:
		s.visible = s == screen


func _clear_game() -> void:
	if game != null and is_instance_valid(game):
		game.queue_free()
	game = null
	World.reset()


## 下一关的 key：没有下一关、或者下一关没解锁，返回空串
func _next_level_key(level: Dictionary) -> String:
	var keys: Array = LevelBuilder.level_keys()
	var index := keys.find(String(level.get("key", "")))
	if index < 0 or index + 1 >= keys.size():
		return ""
	var next_key: String = keys[index + 1]
	return next_key if SaveData.is_level_unlocked(next_key) else ""
