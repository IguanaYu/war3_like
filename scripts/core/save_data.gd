extends Node
## 存档（autoload：SaveData）。记三样：解锁了哪些关、每关的最好成绩、功勋。
## 文件是 user:// 下的一个 JSON。读不出来或版本不对就当新存档，不让坏文件卡死游戏。
## PR8 会往里加天赋、装备、英雄解锁。
## 测试里改 file_path 指到别的文件，免得把玩家的真存档写了。

const FILE_PATH := "user://war3_like_save.json"
const VERSION := 1
## 第一关永远是开的（关卡配置里 order 最小的那个）
const FIRST_LEVEL := "tutorial"
## 已经通关的关再打一遍，功勋只给这么多（三成），免得刷教学关就能买光养成
const REPLAY_MERIT_RATIO := 0.3

var file_path: String = FILE_PATH
var merits: int = 0
var best: Dictionary = {}          # 关卡 key -> {"time": 最快通关秒数, "camps": 最多清营数}
var _unlocked: Dictionary = {}     # 关卡 key -> true


func _ready() -> void:
	load_data()


## 从文件读。文件不存在、不是 JSON、版本不对：都从头开始
func load_data() -> void:
	merits = 0
	best = {}
	_unlocked.clear()
	_unlocked[FIRST_LEVEL] = true
	if not FileAccess.file_exists(file_path):
		return
	# 用 JSON.parse() 而不是 JSON.parse_string()：读不懂时它只返回错误码，不会往控制台打 ERROR。
	# 这里也不用 push_warning：测试会把它算成错误，而坏存档是允许出现的情况
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(file_path)) != OK:
		print("SaveData: 存档不是 JSON，按新存档处理：%s" % file_path)
		return
	var parsed = json.data
	if not (parsed is Dictionary) or int(parsed.get("version", 0)) != VERSION:
		print("SaveData: 存档格式不对，按新存档处理：%s" % file_path)
		return
	merits = int(parsed.get("merits", 0))
	best = parsed.get("best", {})
	for key in parsed.get("unlocked", []):
		_unlocked[String(key)] = true
	# 第一关永远是开的：配置改了也不会全锁上
	_unlocked[FIRST_LEVEL] = true


func save_data() -> void:
	var f := FileAccess.open(file_path, FileAccess.WRITE)
	if f == null:
		push_warning("SaveData: 存档写不进去：%s（错误 %d）" % [file_path, FileAccess.get_open_error()])
		return
	f.store_string(JSON.stringify({
		"version": VERSION, "merits": merits, "best": best, "unlocked": _unlocked.keys(),
	}, "\t"))


func is_level_unlocked(level_key: String) -> bool:
	return _unlocked.has(level_key)


## 某关的最好成绩；没通关过返回空字典
func best_result(level_key: String) -> Dictionary:
	var b = best.get(level_key, {})
	return b if b is Dictionary else {}


## 关卡是不是已经通关过
func is_level_cleared(level_key: String) -> bool:
	return not best_result(level_key).is_empty()


## 结算一次：加功勋、记最好成绩、解锁下一关。返回这次拿到的功勋。
## 胜利：通关奖励 + 每个清掉的营地一份；失败：只有营地那份的一半
func record_result(level: Dictionary, victory: bool, seconds: float, camps_cleared: int) -> int:
	var reward: Dictionary = level.get("reward", {})
	var per_camp := int(reward.get("merit_per_camp", 10))
	var gain := camps_cleared * per_camp
	if victory:
		gain += int(reward.get("merit_win", 100))
	var key := String(level.get("key", ""))
	if victory:
		var first_clear := not is_level_cleared(key)
		# 最快的时间、最多的清营数记下来（重复通关也会刷新）
		var record: Dictionary = best_result(key)
		record["time"] = float(record.get("time", INF)) if not first_clear else seconds
		record["time"] = minf(float(record["time"]), seconds)
		record["camps"] = maxi(int(record.get("camps", 0)), camps_cleared)
		best[key] = record
		if not first_clear:
			gain = int(float(gain) * REPLAY_MERIT_RATIO)
		for next_key in level.get("unlocks", []):
			_unlocked[String(next_key)] = true
	else:
		gain = int(float(gain) * 0.5)
	merits += gain
	save_data()
	return gain


## 清空存档并删掉文件（测试、玩家想重开时用）
func reset() -> void:
	merits = 0
	best = {}
	_unlocked.clear()
	_unlocked[FIRST_LEVEL] = true
	if FileAccess.file_exists(file_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(file_path))
