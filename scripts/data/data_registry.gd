extends Node
## 数据注册表（autoload：DataRegistry）。启动时把 data/ 下的 JSON 读成内存对象。
## 改数值的流程：改 tools/import_wc3_data.py 里的名单（兵种 / 建筑数值），
## 或 data/constants.json（规则参数）、data/heroes.json 和 data/skills.json（英雄与技能），
## 然后重跑导入脚本（只有兵种建筑数值需要）、重启游戏。

var units: Dictionary = {}        # key -> UnitStats（含召唤物）
var buildings: Dictionary = {}    # key -> BuildingStats
var heroes: Dictionary = {}       # key -> HeroStats
var skills: Dictionary = {}       # key -> SkillData
var autocast: Dictionary = {}     # key -> 普通单位自动施法的参数
var hero_rules: Dictionary = {}   # heroes.json 里的 rules
var constants: Dictionary = {}
var load_errors: PackedStringArray = PackedStringArray()


func _ready() -> void:
	reload_all()


## 读（或重读）全部数据文件。load_errors 非空说明有文件缺失或格式错误
func reload_all() -> void:
	units.clear()
	buildings.clear()
	heroes.clear()
	skills.clear()
	load_errors = PackedStringArray()
	constants = _read_json("constants.json")
	DamageTable.load_table(_read_json("damage_table.json"))
	var roster := _read_json("wc3_units_buildings.json")
	for key in roster.get("units", {}):
		units[key] = UnitStats.from_dict(roster["units"][key])
	for key in roster.get("buildings", {}):
		buildings[key] = BuildingStats.from_dict(roster["buildings"][key])
	var hero_doc := _read_json("heroes.json")
	hero_rules = hero_doc.get("rules", {})
	for key in hero_doc.get("heroes", {}):
		heroes[key] = HeroStats.from_dict(hero_doc["heroes"][key])
	var skill_doc := _read_json("skills.json")
	for key in skill_doc.get("skills", {}):
		skills[key] = SkillData.from_dict(skill_doc["skills"][key])
	autocast = skill_doc.get("autocast", {})
	# 召唤物（水元素等）当普通单位数据注册进 units，走同一套生成流程
	for key in skill_doc.get("summons", {}):
		units[key] = UnitStats.from_dict(skill_doc["summons"][key])


func get_unit(key: String) -> UnitStats:
	var stats: UnitStats = units.get(key)
	if stats == null:
		push_error("DataRegistry: 未知的单位 key: %s" % key)
	return stats


func get_building(key: String) -> BuildingStats:
	var stats: BuildingStats = buildings.get(key)
	if stats == null:
		push_error("DataRegistry: 未知的建筑 key: %s" % key)
	return stats


func get_skill(key: String) -> SkillData:
	var data: SkillData = skills.get(key)
	if data == null:
		push_error("DataRegistry: 未知的技能 key: %s" % key)
	return data


## 某势力的战斗单位 key（不含工人、英雄、召唤物），按 key 排序
func fighter_keys(faction: String) -> Array:
	var result: Array = []
	for key in units:
		var s: UnitStats = units[key]
		if s.faction == faction and s.kind == "unit":
			result.append(key)
	result.sort()
	return result


## 读常量，路径用点分隔，例如 const_value("economy.mine_time", 1.0)
func const_value(path: String, default_value = null):
	var node = constants
	for part in path.split("."):
		if node is Dictionary and node.has(part):
			node = node[part]
		else:
			return default_value
	return node


## 某项升级升到 next_level 级（从 1 开始）的花费和耗时。返回 {} 表示没有这一级
func upgrade_level_info(key: String, next_level: int) -> Dictionary:
	var levels: Array = const_value("upgrades.%s.levels" % key, [])
	if next_level < 1 or next_level > levels.size():
		return {}
	return levels[next_level - 1]


## 读 data/ 下的一个 JSON 文件。缺失或格式错误时记进 load_errors 并返回 {}
func _read_json(file_name: String) -> Dictionary:
	var path := "res://data/%s" % file_name
	if not FileAccess.file_exists(path):
		load_errors.append("缺少数据文件: %s" % path)
		return {}
	var text := FileAccess.get_file_as_string(path)
	var parsed = JSON.parse_string(text)
	if parsed == null or not (parsed is Dictionary):
		load_errors.append("JSON 解析失败: %s" % path)
		return {}
	return parsed
