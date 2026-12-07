extends Node
## 游戏流程壳（PR7）：标题 -> 选关 -> 关卡（scenes/main.tscn）-> 结算 -> 选关。
## 关卡场景挂在本节点的 GameHost 下面；各画面画在 Screens 这个 CanvasLayer 上（关卡里的 HUD 在更低的层）。
## 结算和暂停时暂停整棵场景树，所以 Screens 和它的子节点都是 ALWAYS 处理。
## 本场景是工程的启动场景（project.godot 的 run/main_scene）。
## PR8：标题和选关都能进养成画面（meta_screen.gd），养成里选的英雄是下一局用的英雄。
## 调数值页面（scripts/dev/tuning_server.gd）：带窗口运行时在后台开一个只让本机访问的小服务，按 F8 打开页面。

const TitleScreen := preload("res://scripts/ui/title_screen.gd")
const LevelSelectScreen := preload("res://scripts/ui/level_select_screen.gd")
const ResultScreen := preload("res://scripts/ui/result_screen.gd")
const MetaScreen := preload("res://scripts/ui/meta_screen.gd")
const LevelBuilder := preload("res://scripts/systems/level_builder.gd")
const TuningServerScript := preload("res://scripts/dev/tuning_server.gd")

## 主基地倒下之后，让玩家看两秒再弹结算
const RESULT_DELAY := 2.0

var current_level_key := ""
var game = null
var tuning_server: Node = null   # 调数值页面的本地小服务，只有带窗口运行时才有
var title_screen
var select_screen
var result_screen
var meta_screen
var _pending_result := {}
var _screen_before_meta = null     # 从哪个画面进的养成，返回时就回哪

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
	meta_screen = MetaScreen.new()
	meta_screen.name = "MetaScreen"
	for screen in _all_screens():
		screens.add_child(screen)
	title_screen.start_requested.connect(_go_to_level_select)
	title_screen.meta_requested.connect(show_meta.bind(title_screen))
	select_screen.level_chosen.connect(start_level)
	select_screen.back_requested.connect(_back_to_title)
	select_screen.meta_requested.connect(show_meta.bind(select_screen))
	result_screen.retry_requested.connect(func() -> void: start_level(current_level_key))
	result_screen.next_requested.connect(_on_next_level)
	result_screen.quit_requested.connect(_quit_to_menu)
	result_screen.save_requested.connect(_retry_result_save)
	meta_screen.back_requested.connect(_back_from_meta)
	# 养成里买了东西：选关画面上的功勋和英雄名要跟着变
	meta_screen.changed.connect(func() -> void: select_screen.refresh())
	EventBus.level_ended.connect(_on_level_ended)
	EventBus.restart_requested.connect(_restart)
	EventBus.return_to_menu_requested.connect(_quit_to_menu)
	_back_to_title()
	_start_tuning_server()


func _unhandled_input(event: InputEvent) -> void:
	if not event.is_action_pressed("ui_cancel"):
		return
	if meta_screen.visible:
		_back_from_meta()
	elif select_screen.visible:
		_back_to_title()
	else:
		return
	get_viewport().set_input_as_handled()


## 调数值页面的本地小服务。无头运行（测试、模拟、截图脚本）不开；加 -- --tuning=off 也不开。
## 启动后在控制台打印网址，游戏里按 F8 打开页面
func _start_tuning_server() -> void:
	if not TuningServerScript.should_start():
		return
	var server = TuningServerScript.new()
	server.name = "TuningServer"
	add_child(server)
	if server.start() != OK:
		print("TUNING: 调数值页面没启动（端口被占用或被系统拒绝）")
		server.queue_free()
		return
	tuning_server = server
	server.state_provider = _tuning_state
	print("TUNING PAGE: %s   (press F8 in game to open; add -- --tuning=off to disable)" % server.url())


## 页面顶上的对局状态：在不在一关里、哪一关、第几秒
func _tuning_state() -> Dictionary:
	var in_level: bool = game != null and is_instance_valid(game)
	return {
		"live": true,
		"in_level": in_level,
		"level_key": current_level_key if in_level else "",
		"level_name": String(game.level.get("name_cn", "")) if in_level else "",
		"time": GameClock.now,
		"paused": get_tree().paused,
	}


func _all_screens() -> Array:
	return [title_screen, select_screen, result_screen, meta_screen]


## 打开养成画面。from 是进来之前的画面，返回时回到它
func show_meta(from) -> void:
	_screen_before_meta = from
	_show(meta_screen)
	meta_screen.refresh()
	meta_screen.focus_menu()


func _back_from_meta() -> void:
	var target = _screen_before_meta if _screen_before_meta != null else title_screen
	if target == select_screen:
		select_screen.refresh()
	_show(target)
	target.focus_menu(true)


## 开始一关：清掉上一关，摆新的，生成英雄。之后的胜负由 main.gd 监视并发 EventBus.level_ended
func start_level(level_key: String) -> void:
	current_level_key = level_key
	_clear_game()
	get_tree().paused = false
	game = load("res://scenes/main.tscn").instantiate()
	game.level_key = level_key
	game_host.add_child(game)
	var load_error: String = game.load_error
	select_screen.show_load_error(load_error)
	if not load_error.is_empty():
		_quit_to_menu()
		return
	for screen in _all_screens():
		screen.visible = false


## 关卡结束了：记功勋和解锁，等两秒，停住战场，弹结算
func _on_level_ended(result: String) -> void:
	if not is_instance_valid(game) or not _pending_result.is_empty():
		return
	var game_id: int = game.get_instance_id()
	_pending_result = {"outcome": result, "stats": game.get_result_stats(), "level": game.level}
	_save_result()
	await get_tree().create_timer(RESULT_DELAY, true, false, true).timeout
	# 旧关卡的计时器可能在重开或切关之后触发。
	if not is_instance_valid(game) or game.get_instance_id() != game_id:
		return
	get_tree().paused = true
	_show_result()


func _save_result() -> void:
	var stats: Dictionary = _pending_result["stats"]
	_pending_result["gain"] = SaveData.record_result(_pending_result["level"],
		_pending_result["outcome"] == "victory", float(stats.get("time", 0.0)), int(stats.get("camps_cleared", 0)))


func _show_result() -> void:
	var level: Dictionary = _pending_result["level"]
	result_screen.show_result(_pending_result["outcome"], _pending_result["stats"],
		_pending_result["gain"], level, _next_level_key(level))


func _retry_result_save() -> void:
	if _pending_result.is_empty() or not result_screen.visible or int(_pending_result["gain"]) >= 0:
		return
	_save_result()
	_show_result()


func _restart() -> void:
	start_level(current_level_key)


func _on_next_level() -> void:
	start_level(result_screen.next_level_key)


func _quit_to_menu() -> void:
	_clear_game()
	get_tree().paused = false
	select_screen.refresh(current_level_key)
	_show(select_screen)
	select_screen.focus_menu()


func _back_to_title() -> void:
	select_screen.show_load_error("")
	_show(title_screen)
	title_screen.focus_menu()


func _go_to_level_select() -> void:
	select_screen.refresh()
	_show(select_screen)
	select_screen.focus_menu()


func _show(screen) -> void:
	for s in _all_screens():
		s.visible = s == screen


func _clear_game() -> void:
	_pending_result.clear()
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
