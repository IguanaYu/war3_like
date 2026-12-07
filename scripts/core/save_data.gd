extends Node
## 功勋、关卡和养成存档。第 1 版只有关卡进度和功勋，读入后补上养成字段。

const FILE_PATH := "user://war3_like_save.json"
const VERSION := 2
const FIRST_LEVEL := "tutorial"
const DEFAULT_HERO := "hu_archmage"
## JSON 的数字以双精度浮点读入，这是能无损保存的最大整数。
const MAX_EXACT_INTEGER := 9007199254740991

var file_path: String = FILE_PATH
var merits: int = 0
var best: Dictionary = {}
var talents: Dictionary = {}
var items: Dictionary = {}
var equipped: Array = []
var heroes: Dictionary = {}
var selected_hero: String = DEFAULT_HERO
var _unlocked: Dictionary = {}


func _ready() -> void:
	load_data()


## 主文件缺失或读不出时，尝试恢复上一次保存的文件。
func load_data() -> void:
	var data := _read_save(file_path)
	if data.is_empty():
		data = _read_save(file_path + ".bak")
	_load_fields(data if data.get("version", 0) <= VERSION else {})


func _read_save(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK or not (json.data is Dictionary):
		return {}
	var version = json.data.get("version", 0)
	if not _is_nonnegative_number(version) or version < 1 or floorf(float(version)) != float(version):
		return {}
	return json.data


func _load_fields(data: Dictionary) -> void:
	merits = _read_integer(data.get("merits", 0), MAX_EXACT_INTEGER)
	best = {}
	var records = data.get("best", {})
	if records is Dictionary:
		for key in DataRegistry.levels:
			var saved = records.get(key)
			if not (saved is Dictionary):
				continue
			var record := {}
			var time = saved.get("time")
			if _is_nonnegative_number(time) and float(time) <= float(MAX_EXACT_INTEGER):
				record["time"] = float(time)
			var camps = saved.get("camps")
			if _is_nonnegative_number(camps):
				record["camps"] = _read_integer(camps, MAX_EXACT_INTEGER)
			var kills = saved.get("kills")
			if _is_nonnegative_number(kills):
				record["kills"] = _read_integer(kills, MAX_EXACT_INTEGER)
			var cells = saved.get("cells")
			if _is_nonnegative_number(cells):
				record["cells"] = float(cells)
			if not record.is_empty():
				best[key] = record
	_unlocked = _read_known_keys(data.get("unlocked", []), DataRegistry.levels)
	_unlocked[FIRST_LEVEL] = true

	talents = {}
	var levels = data.get("talents", {})
	if levels is Dictionary:
		for key in DataRegistry.talents:
			var maximum: int = int(DataRegistry.talents[key].get("max_level", 0))
			var talent_level_in_save := _read_integer(levels.get(key, 0), maximum)
			if talent_level_in_save > 0:
				talents[key] = talent_level_in_save
	items = _read_known_keys(data.get("items", []), DataRegistry.items)
	equipped = _read_known_keys(data.get("equipped", []), items).keys().slice(0, equip_slot_count())
	heroes = _read_known_keys(data.get("heroes", []), DataRegistry.meta_heroes)
	heroes[DEFAULT_HERO] = true
	var saved_hero = data.get("selected_hero", DEFAULT_HERO)
	selected_hero = saved_hero if saved_hero is String and is_hero_unlocked(saved_hero) else DEFAULT_HERO


func _is_nonnegative_number(value) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and value >= 0


func _read_integer(value, maximum: int) -> int:
	return int(minf(float(value), float(maximum))) if _is_nonnegative_number(value) else 0


func _read_known_keys(values, allowed: Dictionary) -> Dictionary:
	var keys := {}
	if values is Array:
		for value in values:
			if value is String and allowed.has(value):
				keys[value] = true
	return keys


func _snapshot() -> Dictionary:
	return {
		"version": VERSION, "merits": merits, "best": best.duplicate(true),
		"unlocked": _unlocked.keys(), "talents": talents.duplicate(), "items": items.keys(),
		"equipped": equipped.duplicate(), "heroes": heroes.keys(), "selected_hero": selected_hero,
	}


func save_data() -> bool:
	return _write_save(_snapshot())


## 内存只在写盘成功后更新，操作失败时可以直接重试。
func _commit(next: Dictionary) -> bool:
	if not _write_save(next):
		return false
	_load_fields(next)
	return true


func _write_save(data: Dictionary) -> bool:
	var backup := file_path + ".bak"
	var temp := file_path + ".tmp"
	var had_file := FileAccess.file_exists(file_path)
	var current := _read_save(file_path)
	var previous := _read_save(backup)
	# 旧程序可以从头进入，但不能覆盖新版产生的存档。
	if current.get("version", 0) > VERSION or previous.get("version", 0) > VERSION:
		return false
	if had_file and OS.get_name() == "Windows" and FileAccess.get_read_only_attribute(file_path):
		return false
	var payload := JSON.stringify(data, "\t")
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file == null:
		return false
	var wrote := file.store_string(payload)
	file.flush()
	file.close()
	if not wrote or FileAccess.get_file_as_string(temp) != payload:
		DirAccess.remove_absolute(temp)
		return false
	# Windows 上重命名会先删除目标。先保留当前文件，再安装写好的临时文件。
	# 当前文件已损坏时，保留仍可恢复的备份。
	var move_old := had_file and (not current.is_empty() or previous.is_empty())
	if move_old and DirAccess.rename_absolute(file_path, backup) != OK:
		DirAccess.remove_absolute(temp)
		return false
	if DirAccess.rename_absolute(temp, file_path) == OK:
		return true
	if move_old and not FileAccess.file_exists(file_path):
		DirAccess.rename_absolute(backup, file_path)
	DirAccess.remove_absolute(temp)
	return false


# ---------------------------------------------------------------------------
# 关卡
# ---------------------------------------------------------------------------

func is_level_unlocked(level_key: String) -> bool:
	return _unlocked.has(level_key)


func best_result(level_key: String) -> Dictionary:
	return best.get(level_key, {})


func is_level_cleared(level_key: String) -> bool:
	return not best_result(level_key).is_empty()


## 返回写盘成功后获得的功勋。返回 -1 时，整次结算可以重试。
## 第一次通关有额外奖励，重复通关只有基础的，输了不扣：清营的功勋照给，再补一点安慰（V3-12）
func record_result(level: Dictionary, victory: bool, seconds: float, camps_cleared: int,
		kills: int = 0, cells_moved: float = 0.0) -> int:
	var key := String(level.get("key", ""))
	if not DataRegistry.levels.has(key) or not _is_nonnegative_number(seconds) or camps_cleared < 0 \
			or kills < 0 or not _is_nonnegative_number(cells_moved):
		return -1
	var next := _snapshot()
	var reward: Dictionary = level.get("reward", {})
	var rules: Dictionary = DataRegistry.meta.get("rules", {})
	var gain := camps_cleared * int(reward.get("merit_per_camp", 10))
	if victory:
		gain += int(reward.get("merit_win", 100))
		var record: Dictionary = next["best"].get(key, {})
		if record.is_empty():
			gain += int(rules.get("first_clear_bonus", 50))
		record["time"] = minf(float(record.get("time", seconds)), seconds)
		record["camps"] = maxi(int(record.get("camps", 0)), camps_cleared)
		record["kills"] = maxi(int(record.get("kills", 0)), kills)
		record["cells"] = minf(float(record.get("cells", cells_moved)), cells_moved)
		next["best"][key] = record
		for next_key in level.get("unlocks", []):
			next["unlocked"].append(next_key)
	else:
		gain += int(rules.get("defeat_consolation", 20))
	var applied_gain := mini(gain, MAX_EXACT_INTEGER - merits)
	next["merits"] = merits + applied_gain
	return applied_gain if _commit(next) else -1


# ---------------------------------------------------------------------------
# 天赋、装备和英雄
# ---------------------------------------------------------------------------

func talent_level(talent_key: String) -> int:
	var maximum: int = int(DataRegistry.talents.get(talent_key, {}).get("max_level", 0))
	return _read_integer(talents.get(talent_key, 0), maximum)


## 已经满级或没有这项天赋时返回 -1。
func talent_cost(talent_key: String) -> int:
	var data: Dictionary = DataRegistry.talents.get(talent_key, {})
	var level := talent_level(talent_key)
	var costs: Array = data.get("costs", [])
	return int(costs[level]) if level < int(data.get("max_level", 0)) and level < costs.size() else -1


func buy_talent(talent_key: String) -> bool:
	var cost := talent_cost(talent_key)
	if cost < 0 or merits < cost:
		return false
	var next := _snapshot()
	next["merits"] = merits - cost
	next["talents"][talent_key] = talent_level(talent_key) + 1
	return _commit(next)


func equip_slot_count() -> int:
	return int(DataRegistry.meta.get("equip_slots", 2))


func owns_item(item_key: String) -> bool:
	return DataRegistry.items.has(item_key) and items.has(item_key)


func is_equipped(item_key: String) -> bool:
	return owns_item(item_key) and equipped.has(item_key)


func buy_item(item_key: String) -> bool:
	if not DataRegistry.items.has(item_key) or owns_item(item_key):
		return false
	var cost := int(DataRegistry.get_item(item_key).get("cost", 0))
	if merits < cost:
		return false
	var next := _snapshot()
	next["merits"] = merits - cost
	next["items"].append(item_key)
	return _commit(next)


func toggle_equip(item_key: String) -> bool:
	if not owns_item(item_key):
		return false
	var next := _snapshot()
	if is_equipped(item_key):
		next["equipped"].erase(item_key)
	elif equipped.size() < equip_slot_count():
		next["equipped"].append(item_key)
	else:
		return false
	return _commit(next)


func is_hero_unlocked(hero_key: String) -> bool:
	return DataRegistry.meta_heroes.has(hero_key) and heroes.has(hero_key)


func can_unlock_hero(hero_key: String) -> bool:
	return DataRegistry.meta_heroes.has(hero_key) and not is_hero_unlocked(hero_key) \
		and merits >= int(DataRegistry.get_hero_meta(hero_key).get("cost", 0))


func unlock_hero(hero_key: String) -> bool:
	if not can_unlock_hero(hero_key):
		return false
	var next := _snapshot()
	next["merits"] = merits - int(DataRegistry.get_hero_meta(hero_key).get("cost", 0))
	next["heroes"].append(hero_key)
	return _commit(next)


func select_hero(hero_key: String) -> bool:
	if not is_hero_unlocked(hero_key):
		return false
	var next := _snapshot()
	next["selected_hero"] = hero_key
	return _commit(next)


## 测试和重开用，清除当前存档及它的恢复文件。
func reset() -> void:
	_load_fields({})
	for path in [file_path, file_path + ".bak", file_path + ".tmp"]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
