extends Node
## 音效（autoload：Audio，PR9）。两件事：
##   1. Audio.play("hit")：找一个空闲的播放器放 assets/sfx/hit.wav。同一个音有最短间隔，免得几十个单位
##      同时挨打时变成噪音。8 个播放器都忙的话就放弃这个音。
##   2. 监听游戏里的事件决定放什么：提示、升级、清营、信号、胜负、英雄打人和挨打、施法、倒下和复活。
##      都写在这里，别的脚本不用管音效。按 M 静音 / 取消静音。
## 音效文件是 tools/make_sfx.py 生成的占位音。无头测试里音频驱动是空的，play() 照样能调、不报错。

const SFX_DIR := "res://assets/sfx/"
const VOICES := 8
## 同一个音最短隔多少秒再放
const THROTTLE := {"hit": 0.12, "alert": 0.3, "cast": 0.1}

var muted: bool = false
var last_key: String = ""            # 最后一次真正放出来的音（测试用）
var history: Array = []              # 这一局放过的音，按顺序，最多留 50 个（测试用）
var _players: Array = []
var _streams: Dictionary = {}
var _last_played: Dictionary = {}
## 无头模式（测试、模拟）里音频驱动是空的：播放对象永远不会被回收，退出时会报"资源还在用"。
## 所以无头时只记账不真放，is_playing_any() 按记账的结束时间回答
var _headless: bool = DisplayServer.get_name() == "headless"
var _virtual_until: Dictionary = {}


func _ready() -> void:
	# 暂停菜单按按钮也要有声
	process_mode = Node.PROCESS_MODE_ALWAYS
	GameClock.clock_reset.connect(_on_clock_reset)
	for i in VOICES:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_players.append(p)
	EventBus.alert.connect(func(_message: String, _pos: Vector2) -> void: play("alert"))
	EventBus.hero_leveled_up.connect(func(_hero, _level: int) -> void: play("level_up"))
	EventBus.camp_captured.connect(func(_camp) -> void: play("camp"))
	EventBus.ally_signal.connect(func(_kind: String, _pos: Vector2) -> void: play("signal"))
	EventBus.level_ended.connect(func(result: String) -> void: play("victory" if result == "victory" else "defeat"))
	World.unit_damaged.connect(_on_unit_damaged)
	World.unit_died.connect(_on_unit_died)
	World.unit_spawned.connect(_on_unit_spawned)


## 放一个音。返回 false = 被静音、节流、找不到文件或者没有空闲的播放器
func play(key: String) -> bool:
	if muted:
		return false
	var now := GameClock.now
	if _last_played.has(key) and now - float(_last_played[key]) < float(THROTTLE.get(key, 0.0)):
		return false
	var stream = _stream(key)
	if stream == null:
		return false
	if _headless:
		_virtual_until[key] = now + stream.get_length()
	else:
		var voice: AudioStreamPlayer = null
		for player in _players:
			if not player.playing:
				voice = player
				break
		if voice == null:
			return false
		voice.stream = stream
		voice.play()
	_last_played[key] = now
	last_key = key
	history.append(key)
	if history.size() > 50:
		history.pop_front()
	return true


## 文件在第一次用到时才加载。没有这个文件就记一次，以后不再找
func _stream(key: String):
	if _streams.has(key):
		return _streams[key]
	var path: String = SFX_DIR + key + ".wav"
	var stream = load(path) if ResourceLoader.exists(path) else null
	if stream == null:
		push_warning("Audio: 找不到音效 %s" % path)
	_streams[key] = stream
	return stream


func set_muted(value: bool) -> void:
	muted = value
	if muted:
		_virtual_until.clear()
		for p in _players:
			p.stop()


func toggle_muted() -> bool:
	set_muted(not muted)
	EventBus.alert.emit("音效已关闭（按 M 打开）" if muted else "音效已打开", Vector2.ZERO)
	return muted


## 有没有正在响的（测试用）
func is_playing_any() -> bool:
	if _headless:
		var now := GameClock.now
		for key in _virtual_until:
			if now < float(_virtual_until[key]):
				return true
		return false
	for p in _players:
		if p.playing:
			return true
	return false


## 关卡重开时清掉上一局的播放时间，保留静音设置。
func _on_clock_reset() -> void:
	reset_throttle()
	last_key = ""
	_virtual_until.clear()
	for player in _players:
		player.stop()


## 忘掉节流记录（测试用）
func reset_throttle() -> void:
	_last_played.clear()
	history.clear()


## 退出前把还在响的停掉、手里的音频资源放掉：否则退出时会报"resources still in use"
func _exit_tree() -> void:
	for p in _players:
		p.stop()
		p.stream = null
	_streams.clear()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_M:
		toggle_muted()
		get_viewport().set_input_as_handled()


## 只有和英雄有关的打斗才有声音：英雄打人、英雄挨打。全场都响太吵
func _on_unit_damaged(unit, amount: float, source) -> void:
	if amount < 1.0:
		return
	if _is_hero(unit) or _is_hero(source):
		play("hit")


func _on_unit_died(unit, _killer) -> void:
	if _is_hero(unit):
		play("hero_down")


## 英雄一出生就接上它自己的信号：施法、复活
func _on_unit_spawned(unit) -> void:
	if not _is_hero(unit):
		return
	unit.skill_cast.connect(func(_index: int) -> void: play("cast"))
	unit.respawned.connect(func(_hero) -> void: play("hero_up"))


func _is_hero(unit) -> bool:
	return unit != null and is_instance_valid(unit) and unit.get("stats") != null \
		and unit.stats is UnitStats and unit.stats.kind == "hero"
