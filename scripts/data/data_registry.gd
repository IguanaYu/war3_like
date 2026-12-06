extends Node
## 数据注册表（autoload：DataRegistry）。启动时把 data/ 下的 JSON 读成内存对象。
## 改数值的流程：改 tools/import_wc3_data.py 里的名单（兵种 / 建筑数值），
## 或 data/constants.json（规则参数）、data/heroes.json 和 data/skills.json（英雄与技能）、
## data/camps.json（中立营地）、data/levels.json（关卡）、data/meta.json（局外养成），
## 然后重跑导入脚本（只有兵种建筑数值需要）、重启游戏。
## 也可以在调数值页面里改（scripts/data/tuning.gd）：改动存进 data/tuning.json，叠在这些表之上。

var units: Dictionary = {}        # key -> UnitStats（含召唤物）
var buildings: Dictionary = {}    # key -> BuildingStats
var heroes: Dictionary = {}       # key -> HeroStats
var skills: Dictionary = {}       # key -> SkillData
var autocast: Dictionary = {}     # key -> 普通单位自动施法的参数
var hero_rules: Dictionary = {}   # heroes.json 里的 rules
var camps: Dictionary = {}        # key -> camps.json 里的营地定义（原始字典）
var blueprints: Dictionary = {}   # key -> ally_blueprints.json 里的蓝图目录（原始字典，V2-03）
var maps: Dictionary = {}         # key -> levels.json 里的地图（原始字典）
var levels: Dictionary = {}       # key -> levels.json 里的关卡（原始字典）
var meta: Dictionary = {}         # meta.json 整份
var talents: Dictionary = {}      # key -> 天赋定义
var items: Dictionary = {}        # key -> 装备定义
var meta_heroes: Dictionary = {}  # key -> 英雄在养成里的定义（价钱、介绍）
var constants: Dictionary = {}
## 干净的底表副本：文件名 -> 解析后的 JSON（深拷贝）。调数值页面（Tuning）拿它当"默认值"，
## 运行时的调参不会改到这里。DataRegistry 里真正在用的那些字典和对象才是被改的对象
var raw_defaults: Dictionary = {}
var load_errors: PackedStringArray = PackedStringArray()


func _ready() -> void:
	reload_all()


## 读（或重读）全部数据文件。load_errors 非空说明有文件缺失或格式错误
func reload_all() -> void:
	units.clear()
	buildings.clear()
	heroes.clear()
	skills.clear()
	camps.clear()
	blueprints.clear()
	maps.clear()
	levels.clear()
	meta.clear()
	talents.clear()
	items.clear()
	meta_heroes.clear()
	raw_defaults.clear()
	load_errors = PackedStringArray()
	constants = _read_json("constants.json")
	DamageTable.load_table(_read_json("damage_table.json"))
	var roster := _read_json("wc3_units_buildings.json")
	for key in roster.get("units", {}):
		units[key] = UnitStats.from_dict(roster["units"][key])
	for key in roster.get("buildings", {}):
		buildings[key] = BuildingStats.from_dict(roster["buildings"][key])
	var pve_doc := _read_json("pve_structures.json")
	for key in _data_keys(pve_doc.get("buildings", {})):
		if buildings.has(key):
			load_errors.append("pve_structures.json 建筑重复: %s" % key)
			continue
		buildings[key] = BuildingStats.from_dict(pve_doc["buildings"][key])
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
	# 中立营地：野怪和援军当普通单位数据注册，营地定义原样存着（跳过 _note 这类说明项）
	var camp_doc := _read_json("camps.json")
	for key in _data_keys(camp_doc.get("creeps", {})):
		units[key] = UnitStats.from_dict(camp_doc["creeps"][key])
	for key in _data_keys(camp_doc.get("units", {})):
		units[key] = UnitStats.from_dict(camp_doc["units"][key])
	camps = camp_doc.get("camps", {})
	_load_blueprint_data()
	# 关卡和地图（PR7）
	var level_doc := _read_json("levels.json")
	maps = level_doc.get("maps", {})
	levels = level_doc.get("levels", {})
	# 局外养成（PR8）：整份原样存着，再整理成三张表
	meta = _read_json("meta.json")
	_index_meta()
	# 英雄三份数据的交叉检查（V3-01）：经验表、学技能门槛、技能每一级的字段。
	# 有问题不算解析失败，但要逐条记进 load_errors
	load_errors.append_array(validate_hero_tables())


## 英雄相关三份数据的交叉检查（V3-01）。GDScript 不支持同名重载，"无参"和"带参"两种调用
## 合成一个函数：参数留空（默认 {}）时从注册表现取（reload_all 用），测试传纯字典进来检查改坏的数据。
## constants_doc 是 constants.json 的 hero 段；hero_doc 是 heroes.json 的 rules；
## skill_doc 是 技能 key -> {ultimate, levels}。检查四条：
##   1. xp_table 非空、第一项 0、逐项严格递增、项数不少于 max_level，max_level 至少 1；
##   2. 两张学技能门槛表非空、逐项不减；
##   3. 技能的级数不超过对应门槛表的项数；
##   4. 每个技能每一级的参数字典，键集合和第 1 级完全一样。
## 每条不满足返回一行中文，写明哪个文件、哪个技能、哪个数
func validate_hero_tables(constants_doc: Dictionary = {}, hero_doc: Dictionary = {}, skill_doc: Dictionary = {}) -> PackedStringArray:
	if constants_doc.is_empty():
		constants_doc = constants.get("hero", {})
	if hero_doc.is_empty():
		hero_doc = hero_rules
	if skill_doc.is_empty():
		skill_doc = {}
		for key in skills:
			var data: SkillData = skills[key]
			skill_doc[key] = {"ultimate": data.ultimate, "levels": data.levels}
	var problems := PackedStringArray()
	var max_level := int(constants_doc.get("max_level", 0))
	var xp_table = constants_doc.get("xp_table", [])
	if max_level < 1:
		problems.append("constants.json 的 hero.max_level 至少是 1，现在是 %d" % max_level)
	if not (xp_table is Array) or xp_table.is_empty():
		problems.append("constants.json 的 hero.xp_table 是空的，至少要有 %d 项（每一级一项）" % maxi(max_level, 1))
	else:
		if int(xp_table[0]) != 0:
			problems.append("constants.json 的 hero.xp_table 第一项要是 0，现在是 %d" % int(xp_table[0]))
		for i in range(1, xp_table.size()):
			if float(xp_table[i]) <= float(xp_table[i - 1]):
				problems.append("constants.json 的 hero.xp_table 不是逐项严格递增的：第 %d 项 %s 不比第 %d 项 %s 大" % [i + 1, str(xp_table[i]), i, str(xp_table[i - 1])])
				break
		if xp_table.size() < max_level:
			problems.append("constants.json 的 hero.xp_table 只有 %d 项，覆盖不了 max_level=%d" % [xp_table.size(), max_level])
	for rule_name in ["skill_min_hero_level", "ultimate_min_hero_level"]:
		var table = hero_doc.get(rule_name, [])
		if not (table is Array) or table.is_empty():
			problems.append("heroes.json 的 rules.%s 是空的，至少要有一项" % rule_name)
			continue
		for i in range(1, table.size()):
			if float(table[i]) < float(table[i - 1]):
				problems.append("heroes.json 的 rules.%s 不是逐项不减的：第 %d 项 %s 比第 %d 项 %s 小" % [rule_name, i + 1, str(table[i]), i, str(table[i - 1])])
				break
	var count_reported := false
	var keys_reported := false
	for key in skill_doc:
		var entry = skill_doc[key]
		if not (entry is Dictionary):
			continue
		var levels = entry.get("levels", [])
		var ultimate := bool(entry.get("ultimate", false))
		var gate_name := "ultimate_min_hero_level" if ultimate else "skill_min_hero_level"
		var gate = hero_doc.get(gate_name, [])
		var gate_size: int = gate.size() if gate is Array else 0
		if not count_reported and levels is Array and levels.size() > gate_size:
			problems.append("skills.json 的技能 %s 有 %d 级，超过 heroes.json 的 rules.%s 的 %d 项" % [key, levels.size(), gate_name, gate_size])
			count_reported = true
		if not (levels is Array) or levels.is_empty() or not (levels[0] is Dictionary):
			continue
		var first: Dictionary = levels[0]
		for l in range(1, levels.size()):
			if not (levels[l] is Dictionary):
				continue
			var params: Dictionary = levels[l]
			for field in first:
				if not params.has(field) and not keys_reported:
					problems.append("skills.json 的技能 %s 第 %d 级少了第 1 级就有的字段 %s" % [key, l + 1, str(field)])
					keys_reported = true
					break
			for field in params:
				if not first.has(field) and not keys_reported:
					problems.append("skills.json 的技能 %s 第 %d 级多了第 1 级没有的字段 %s" % [key, l + 1, str(field)])
					keys_reported = true
					break
	return problems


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


## 营地定义（camps.json 里的一项）。key 不存在时记错误并返回 {}
func get_camp(key: String) -> Dictionary:
	var data: Dictionary = camps.get(key, {})
	if data.is_empty():
		push_error("DataRegistry: 未知的营地 key: %s" % key)
	return data


## 蓝图目录（ally_blueprints.json 里的一项，V2-03）。key 不存在返回 {}
func get_blueprint(key: String) -> Dictionary:
	return blueprints.get(key, {})


func _load_blueprint_data() -> void:
	var doc := _read_json("ally_blueprints.json")
	var common = doc.get("building_common")
	var definitions = doc.get("blueprints")
	var roster = doc.get("units")
	if not common is Dictionary or not definitions is Dictionary or not roster is Dictionary:
		load_errors.append("ally_blueprints.json 缺少 building_common、blueprints 或 units")
		return
	for key in _data_keys(roster):
		var unit = roster[key]
		if units.has(key) or not unit is Dictionary or unit.get("key") != key \
				or not ResourceLoader.exists(String(unit.get("sprite", ""))):
			load_errors.append("ally_blueprints.json 无效兵种：%s" % key)
			continue
		units[key] = UnitStats.from_dict(unit)
	for key in _data_keys(definitions):
		var blueprint = definitions[key]
		if not blueprint is Dictionary:
			load_errors.append("ally_blueprints.json 无效方案：%s" % key)
			continue
		var building_key := String(blueprint.get("building_key", ""))
		var sprite := String(blueprint.get("sprite", ""))
		var effect = blueprint.get("effect")
		if building_key.is_empty() or buildings.has(building_key) or not ResourceLoader.exists(sprite) \
				or not effect is Dictionary or not _is_valid_blueprint_effect(key, effect):
			load_errors.append("ally_blueprints.json 无效或重名蓝图：%s" % key)
			continue
		var definition: Dictionary = common.duplicate(true)
		definition["key"] = building_key
		definition["name_cn"] = String(blueprint.get("name_cn", key))
		definition["sprite"] = sprite
		buildings[building_key] = BuildingStats.from_dict(definition)
		blueprints[key] = blueprint


func _is_valid_blueprint_effect(key: String, effect: Dictionary) -> bool:
	var numbers: Array
	match key:
		"kobold_barracks":
			if not units.has(effect.get("unit_key", "")):
				return false
			numbers = ["interval_seconds", "batch_count", "max_alive"]
		"armory":
			var targets = effect.get("units")
			if not targets is Array or targets.is_empty():
				return false
			for id in targets:
				if not units.has(id):
					return false
			numbers = ["attack_flat", "armor_flat"]
		"hero_workshop":
			if String(effect.get("item_name_cn", "")).is_empty():
				return false
			numbers = ["hp_flat"]
		"recruiting_post":
			numbers = ["training_rate"]
		"field_infirmary":
			numbers = ["out_of_combat_seconds", "regen_per_second", "regen_ceiling"]
		"siege_workshop":
			numbers = ["attack_vs_building_mult"]
		_:
			return false
	for field in numbers:
		var value = effect.get(field)
		if not (value is float or value is int) or not is_finite(float(value)) or float(value) <= 0.0:
			return false
	return true


func is_blueprint_building(key: String) -> bool:
	for blueprint: Dictionary in blueprints.values():
		if blueprint["building_key"] == key:
			return true
	return false


## 全部营地的 key，按 key 排序
func camp_keys() -> Array:
	var result: Array = _data_keys(camps)
	result.sort()
	return result


## 一关的定义（levels.json 里的一项）。key 不存在时记错误并返回 {}
func get_level(key: String) -> Dictionary:
	var data: Dictionary = levels.get(key, {})
	if data.is_empty():
		push_error("DataRegistry: 未知的关卡 key: %s" % key)
	return data


## 一张地图的定义。key 不存在时记错误并返回 {}
func get_map(key: String) -> Dictionary:
	var data: Dictionary = maps.get(key, {})
	if data.is_empty():
		push_error("DataRegistry: 未知的地图 key: %s" % key)
	return data


## 全部关卡的 key，按 order 排
func level_keys() -> Array:
	var ordered: Array = []
	for key in _data_keys(levels):
		ordered.append([int(levels[key].get("order", 0)), key])
	ordered.sort()
	var keys: Array = []
	for item in ordered:
		keys.append(item[1])
	return keys


# ---------------------------------------------------------------------------
# 局外养成（meta.json）
# ---------------------------------------------------------------------------

## 一条天赋的定义。key 不存在返回 {}
func get_talent(talent_key: String) -> Dictionary:
	var data: Dictionary = talents.get(talent_key, {})
	if data.is_empty():
		push_error("DataRegistry: 未知的天赋 key: %s" % talent_key)
	return data


## 一件装备的定义。key 不存在返回 {}
func get_item(item_key: String) -> Dictionary:
	var data: Dictionary = items.get(item_key, {})
	if data.is_empty():
		push_error("DataRegistry: 未知的装备 key: %s" % item_key)
	return data


## 一个英雄在养成里的定义（价钱、介绍）。key 不存在返回 {}
func get_hero_meta(hero_key: String) -> Dictionary:
	var data: Dictionary = meta_heroes.get(hero_key, {})
	if data.is_empty():
		push_error("DataRegistry: 未知的英雄 key: %s" % hero_key)
	return data


## 把 meta.json 的三个列表整理成 key -> 定义
func _index_meta() -> void:
	talents = _index_by_key(meta.get("talents", []))
	items = _index_by_key(meta.get("items", []))
	meta_heroes = _index_by_key(meta.get("heroes", []))


## [{"key": ..., ...}, ...] -> {key: 那一项, ...}，没有 key 的项跳过
static func _index_by_key(list) -> Dictionary:
	var result: Dictionary = {}
	for entry in list:
		if entry is Dictionary and entry.has("key"):
			result[String(entry["key"])] = entry
	return result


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


## 字典里真正是数据的 key（去掉 _note 这类以下划线开头的说明项）
static func _data_keys(table: Dictionary) -> Array:
	var result: Array = []
	for key in table:
		if not String(key).begins_with("_"):
			result.append(key)
	return result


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
	raw_defaults[file_name.get_basename()] = parsed.duplicate(true)
	return parsed
