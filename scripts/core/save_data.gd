extends Node
## 功勋、关卡和养成存档。第 1 版只有关卡进度和功勋；第 2 版加天赋装备；第 3 版（V3-15）
## 换成天赋树：talents 是"买没买"的集合，旧天赋和旧装备读入时自动退款升级。

const FILE_PATH := "user://war3_like_save.json"
const VERSION := 3
const FIRST_LEVEL := "tutorial"
const DEFAULT_HERO := "hu_archmage"
## 开局最多带几件过渡装备（通用树 gen_1 买了以后）。以后想带回两件就改这里
const START_ITEM_COUNT := 1
## JSON 的数字以双精度浮点读入，这是能无损保存的最大整数。
const MAX_EXACT_INTEGER := 9007199254740991

## 迁移老存档（第 2 版）用：旧天赋每一级的价钱、旧装备的价钱、山丘之王多付的部分
## （解锁价从 300 降到 100，多付的 200 退回）
const LEGACY_TALENT_COSTS := {"might": [80, 160, 280], "logistics": [80, 160, 280], "resilience": [60, 120, 200]}
const LEGACY_ITEM_COSTS := {"amulet": 60, "tome": 60, "boots": 60, "ring": 60, "sapphire": 60, "blade": 80}
const LEGACY_HERO_OVERPAY := 200

var file_path: String = FILE_PATH
var merits: int = 0
var best: Dictionary = {}
var talents: Dictionary = {}          # key -> true：天赋树里买着的格子（V3-15，没有等级）
var items: Dictionary = {}            # key -> true：可以带的过渡装备（V3-15 起不再用功勋买）
var equipped: Array = []              # 开局带的那一件（最多 START_ITEM_COUNT 件，gen_1 买了才有）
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

	# 第 2 版的存档（V3-15 之前）：旧天赋、旧装备不再存在，花掉的功勋全部退回，玩家在新树里重新买。
	# 退款按 LEGACY_TALENT_COSTS / LEGACY_ITEM_COSTS 累加，解锁过山丘之王的再退多付的 200；
	# 英雄解锁照旧保留
	if int(data.get("version", 0)) < VERSION:
		var refund := 0
		var old_levels = data.get("talents", {})
		if old_levels is Dictionary:
			for key in old_levels:
				var costs: Array = LEGACY_TALENT_COSTS.get(String(key), [])
				var bought_level := _read_integer(old_levels[key], costs.size())
				for i in bought_level:
					refund += int(costs[i])
		var old_items = data.get("items", [])
		if old_items is Array:
			for key in old_items:
				refund += int(LEGACY_ITEM_COSTS.get(String(key), 0))
		if _read_known_keys(data.get("heroes", []), DataRegistry.meta_heroes).has("hu_mountain_king"):
			refund += LEGACY_HERO_OVERPAY
		merits = mini(merits + refund, MAX_EXACT_INTEGER)
		talents = {}
		items = {}
		equipped = []
	else:
		talents = _read_known_keys(data.get("talents", []), DataRegistry.talent_nodes)
		items = _read_known_keys(data.get("items", []), DataRegistry.items)
		# 开局带的那一件不在 items（功勋买断）的集合里，对着 6 件过渡装备的总表过滤
		equipped = _read_known_keys(data.get("equipped", []), DataRegistry.items).keys().slice(0, START_ITEM_COUNT)
		# 开局带装备是通用树第一格（gen_1）买来的：没买它就不带着
		if not talents.has("gen_1"):
			equipped = []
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
		"unlocked": _unlocked.keys(), "talents": talents.keys(), "items": items.keys(),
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
# 天赋树、开局带的装备和英雄（V3-15）
# ---------------------------------------------------------------------------

## 一格天赋买没买
func has_talent(talent_key: String) -> bool:
	return talents.has(talent_key)


## 一格天赋现在的价钱（跟着调数值页面的改动走）。不认识的格子返回 -1
func talent_cost(talent_key: String) -> int:
	if not DataRegistry.talent_nodes.has(talent_key):
		return -1
	return DataRegistry.talent_node_price(DataRegistry.talent_nodes[talent_key])


## 这一格所在的行开了没有：第 0 行永远开着；第 r 行（r ≥ 1）开着 = 第 r−1 行里买着的
## 格子数够 row_unlock_count；只有一行的树（通用）不限
func is_row_unlocked(talent_key: String) -> bool:
	var node: Dictionary = DataRegistry.talent_nodes.get(talent_key, {})
	if node.is_empty():
		return false
	var row := int(node.get("row", 0))
	var tree_key := String(node.get("tree", ""))
	if row <= 0 or _tree_row_count(tree_key) <= 1:
		return true
	return _row_bought_count(tree_key, row - 1) >= _row_unlock_count()


## 买一格天赋。行没开、已经买着、功勋不够都返回 false
func buy_talent(talent_key: String) -> bool:
	var cost := talent_cost(talent_key)
	if cost < 0 or merits < cost or has_talent(talent_key) or not is_row_unlocked(talent_key):
		return false
	var next := _snapshot()
	next["merits"] = merits - cost
	next["talents"].append(talent_key)
	return _commit(next)


## 退回一格买了的天赋行不行。没买的不行；下一行是靠它才开着的（退掉它以后这一行的
## 已买数不够 row_unlock_count，而下一行还有买着的格子）也不行——要先退下一行
func can_refund_talent(talent_key: String) -> bool:
	if not has_talent(talent_key):
		return false
	var node: Dictionary = DataRegistry.talent_nodes.get(talent_key, {})
	if node.is_empty():
		return false
	var tree_key := String(node.get("tree", ""))
	var row := int(node.get("row", 0))
	if _tree_row_count(tree_key) > 1 and _row_bought_count(tree_key, row + 1) > 0 \
			and _row_bought_count(tree_key, row) - 1 < _row_unlock_count():
		return false
	return true


## 退回一格天赋，功勋按现在的价钱还给你
func refund_talent(talent_key: String) -> bool:
	if not can_refund_talent(talent_key):
		return false
	var next := _snapshot()
	next["merits"] = mini(merits + talent_cost(talent_key), MAX_EXACT_INTEGER)
	next["talents"].erase(talent_key)
	return _commit(next)


## 树里一共花了多少功勋（养成画面"已花 X"用，按现在的价钱算）
func talents_spent() -> int:
	var total := 0
	for key in talents:
		total += talent_cost(String(key))
	return total


## 换开局带的那一件过渡装备。gen_1 没买、或不认识的装备返回 false
func set_start_item(item_key: String) -> bool:
	if not has_talent("gen_1") or not DataRegistry.items.has(item_key):
		return false
	var next := _snapshot()
	next["equipped"] = [item_key]
	return _commit(next)


## 不带装备了
func clear_start_item() -> void:
	var next := _snapshot()
	next["equipped"] = []
	_commit(next)


func owns_item(item_key: String) -> bool:
	return DataRegistry.items.has(item_key) and items.has(item_key)


func is_equipped(item_key: String) -> bool:
	return equipped.has(item_key)


## rules.row_unlock_count：上一行要买满几格下一行才开
func _row_unlock_count() -> int:
	var rules: Dictionary = DataRegistry.talent_trees.get("rules", {})
	return int(rules.get("row_unlock_count", 1))


## 一棵树的定义（meta.json 的 talent_trees.trees 里的一项）。key 不存在返回 {}
func _tree_def(tree_key: String) -> Dictionary:
	for tree in DataRegistry.talent_trees.get("trees", []):
		if tree is Dictionary and String(tree.get("key", "")) == tree_key:
			return tree
	return {}


## 一棵树有几行
func _tree_row_count(tree_key: String) -> int:
	var rows: Array = _tree_def(tree_key).get("rows", [])
	return rows.size() if rows is Array else 0


## 一棵树某一行的格子里买着的个数
func _row_bought_count(tree_key: String, row: int) -> int:
	var count := 0
	for key in DataRegistry.talent_nodes:
		var node: Dictionary = DataRegistry.talent_nodes[key]
		if String(node.get("tree", "")) == tree_key and int(node.get("row", -1)) == row and talents.has(key):
			count += 1
	return count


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
