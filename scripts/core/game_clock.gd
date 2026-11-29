extends Node
## 游戏时钟（autoload：GameClock）。
## 所有冷却、计时都用 GameClock.now（单位：秒），不要用 Time.get_ticks_msec()，
## 这样暂停和倍速才是正确的。无头测试里配合 --fixed-fps 60 可以全速快进。

signal clock_reset

var now: float = 0.0
var running: bool = true


func _ready() -> void:
	# 比所有单位先跑，单位在同一帧里读到的是本帧开始后的时间
	process_physics_priority = -1000


func _physics_process(delta: float) -> void:
	if running:
		now += delta


## 新关卡从第 0 秒开始，跨关的单例也要丢掉旧时间戳。
func reset() -> void:
	now = 0.0
	clock_reset.emit()


## 距离时间点 t 过去了多久
func since(t: float) -> float:
	return now - t


## 把秒数格式化成 m:ss，日志用
static func format(t: float) -> String:
	var total := int(t)
	return "%d:%02d" % [total / 60, total % 60]
