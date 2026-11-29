extends Node
## 存档（autoload：SaveData）。记五样：解锁了哪些关和每关的最好成绩、功勋、天赋、装备、英雄。
## 文件是 user:// 下的一个 JSON。读不出来就当新存档；旧版本（PR7 的 1 版）自动补上新字段，不让坏文件卡死游戏。
## 天赋、装备、英雄的价钱和效果在 data/meta.json，这里只管"买了没有、带没带"。
## 测试里改 file_path 指到别的文件，免得把玩家的真存档写了。

const FILE_PATH := "user://war3_like_save.json"
const VERSION := 2
## 第一关永远是开的（关卡配置里 order 最小的那个）
const FIRST_LEVEL := "tutorial"
## 开局就有的英雄
const DEFAULT_HERO := "hu_archmage"
## 已经通关的关再打一遍，功勋只给这么多（三成），免得刷教学关就能买光养成
const REPLAY_MERIT_RATIO := 0.3

var file_path: String = FILE_PATH
var merits: int = 0
var best: Dictionary = {}          # 关卡 key -> {"time": 最快通关秒数, "camps": 最多清营数}
var talents: Dictionary = {}       # 天赋 key -> 等级
var items: Dictionary = {}         # 装备 key -> true（拥有）
var equipped: Array = []           # 开局携带的装备 key，最多 equip_slots 个
var heroes: Dictionary = {}        # 英雄 key -> true（已解锁）
var selected_hero: String = DEFAULT_HERO
var _unlocked: Dictionary = {}     # 关卡 key -> true


func _ready() -> void:
	load_data()


## 从文件读。文件不存在、不是 JSON、版本不认识：都从头开始。
## 版本 1（PR7）的存档只有关卡和功勋：照读，养成部分按新的算
func load_data() -> void:
	_reset_fields()
	if not FileAccess.file_exists(file_path):
		return
	# 用 JSON.parse() 而不是 JSON.parse_string()：读不懂时它只返回错误码，不会往控制台打 ERROR。
	# 这里也不用 push_warning：测试会把它算成错误，而坏存档是允许出现的情况
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(file_path)) != OK:
		print("SaveData: 存档不是 JSON，按新存档处理：%s" % file_path)
		return
	var parsed = json.data
	if not (parsed is Dictionary) or int(parsed.get("version", 0)) < 1 or int(parsed.get("version", 0)) > VERSION:
		print("SaveData: 存档格式不对，按新存档处理：%s" % file_path)
		return
	merits = int(parsed.get("merits", 0))
	best = parsed.get("best", {})
	for key in parsed.get("unlocked", []):
		_unlocked[String(key)] = true
	# 第一关永远是开的：配置改了也不会全锁上
	_unlocked[FIRST_LEVEL] = true
	# ---- PR8 起才有的部分 ----
	var saved_talents = parsed.get("talents", {})
	if saved_talents is Dictionary:
		talents = saved_talents
	for key in parsed.get("items", []):
		items[String(key)] = true
	for key in parsed.get("equipped", []):
		equipped.append(String(key))
	for key in parsed.get("heroes", []):
		heroes[String(key)] = true
	var hero: String = String(parsed.get("selected_hero", DEFAULT_HERO))
	selected_hero = hero if heroes.has(hero) else DEFAULT_HERO
	# 默认英雄永远可用；带的装备不能超过格子数
	heroes[DEFAULT_HERO] = true
	var slots := equip_slot_count()
	while equipped.size() > slots:
		equipped.remove_at(equipped.size() - 1)


func _reset_fields() -> void:
	merits = 0
	best = {}
	talents = {}
	items = {}
	equipped = []
	heroes = {DEFAULT_HERO: true}
	selected_hero = DEFAULT_HERO
	_unlocked = {FIRST_LEVEL: true}


func save_data() -> void:
	var f := FileAccess.open(file_path, FileAccess.WRITE)
	if f == null:
		push_warning("SaveData: 存档写不进去：%s（错误 %d）" % [file_path, FileAccess.get_open_error()])
		return
	f.store_string(JSON.stringify({
		"version": VERSION, "merits": merits, "best": best, "unlocked": _unlocked.keys(),
		"talents": talents, "items": items.keys(), "equipped": equipped,
		"heroes": heroes.keys(), "selected_hero": selected_hero,
	}, "\t"))


# ---------------------------------------------------------------------------
# 关卡
# ---------------------------------------------------------------------------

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


# ---------------------------------------------------------------------------
# 天赋
# ---------------------------------------------------------------------------

func talent_level(talent_key: String) -> int:
	return int(talents.get(talent_key, 0))


## 把这一级的天赋升上去要多少功勋；已经满级返回 -1
func talent_cost(talent_key: String) -> int:
	var data: Dictionary = DataRegistry.get_talent(talent_key)
	var level := talent_level(talent_key)
	var costs: Array = data.get("costs", [])
	if level >= int(data.get("max_level", 0)) or level >= costs.size():
		return -1
	return int(costs[level])


## 花功勋升一级天赋。功勋不够或已满级返回 false、什么都不改
func buy_talent(talent_key: String) -> bool:
	var cost := talent_cost(talent_key)
	if cost < 0 or merits < cost:
		return false
	merits -= cost
	talents[talent_key] = talent_level(talent_key) + 1
	save_data()
	return true


# ---------------------------------------------------------------------------
# 装备
# ---------------------------------------------------------------------------

## 每局最多带几件装备
func equip_slot_count() -> int:
	return int(DataRegistry.meta.get("equip_slots", 2))


func owns_item(item_key: String) -> bool:
	return items.has(item_key)


func is_equipped(item_key: String) -> bool:
	return equipped.has(item_key)


## 买一件装备（一次买断，之后每局都可以带）
func buy_item(item_key: String) -> bool:
	if owns_item(item_key):
		return false
	var cost := int(DataRegistry.get_item(item_key).get("cost", 0))
	if merits < cost:
		return false
	merits -= cost
	items[item_key] = true
	save_data()
	return true


## 带上 / 取下一件装备。没买的、或者格子已经满了（要带上时）返回 false
func toggle_equip(item_key: String) -> bool:
	if not owns_item(item_key):
		return false
	if is_equipped(item_key):
		equipped.erase(item_key)
	else:
		if equipped.size() >= equip_slot_count():
			return false
		equipped.append(item_key)
	save_data()
	return true


# ---------------------------------------------------------------------------
# 英雄
# ---------------------------------------------------------------------------

func is_hero_unlocked(hero_key: String) -> bool:
	return heroes.has(hero_key)


func can_unlock_hero(hero_key: String) -> bool:
	return not is_hero_unlocked(hero_key) and merits >= int(DataRegistry.get_hero_meta(hero_key).get("cost", 0))


func unlock_hero(hero_key: String) -> bool:
	if not can_unlock_hero(hero_key):
		return false
	merits -= int(DataRegistry.get_hero_meta(hero_key).get("cost", 0))
	heroes[hero_key] = true
	save_data()
	return true


## 下一局用哪个英雄。没解锁的不能选
func select_hero(hero_key: String) -> bool:
	if not is_hero_unlocked(hero_key):
		return false
	selected_hero = hero_key
	save_data()
	return true


## 清空存档并删掉文件（测试、玩家想重开时用）
func reset() -> void:
	_reset_fields()
	if FileAccess.file_exists(file_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(file_path))
