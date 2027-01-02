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
var talent_trees: Dictionary = {}     # meta.json 里 talent_trees 整段（规则 + 树的名单，V3-15）
var talent_nodes: Dictionary = {}     # key -> 一格天赋（原字典 + tree / row 两项，V3-15）
var items: Dictionary = {}        # key -> 装备定义
var meta_heroes: Dictionary = {}  # key -> 英雄在养成里的定义（价钱、介绍）
var equipment: Dictionary = {}    # key -> equipment.json 里的一件局内装备（原始字典，V3-04）
var equipment_rules: Dictionary = {}  # equipment.json 里 items 以外的规则（卖价、掉落，V3-04）
var shops: Dictionary = {}        # key -> shops.json 里的一家商店（原始字典，V3-05）
var skill_upgrades: Dictionary = {}   # key -> skill_upgrades.json 里的一张卡（原始字典，V3-06）
var skill_upgrade_rules: Dictionary = {}  # skill_upgrades.json 里 cards 以外的规则（稀有度、概率，V3-06）
var ally_techs: Dictionary = {}       # key -> ally_techs.json 里的一项队友科技（原始字典，V3-08）
var ally_tech_rules: Dictionary = {}  # ally_techs.json 里 techs、units 以外的部分（类别名单等，V3-08）
var reinforcement_bases: Dictionary = {}  # 援军兵种 key -> 原兵种 key（{"ally_reinf_footman": "hu_footman"}，V3-09）
var constants: Dictionary = {}
## 技能卡 mods 里的项目分三类（V3-07 起用写死的名单判断，不再看 _mult 后缀——
## ally_mana_mult、bounce_mult、recast_mult、avatar_speed_mult 这几个名字以 _mult 结尾却是取值）：
## 倍率：几个来源相乘，同一个技能可以有多张卡写它
const SKILL_CARD_MULTIPLIERS := ["damage_mult", "radius_mult", "summon_hp_mult", "summon_damage_mult",
	"mana_mult", "cooldown_mult", "range_mult", "duration_mult", "mana_regen_mult", "self_regen_mult",
	"stun_mult", "bonus_mult"]
## 取值：卡优先，后面的覆盖前面的；同一个技能只许一张卡写它（数据检查拦）
const SKILL_CARD_VALUES := ["count_set", "summon_armor_type", "channel_seconds", "slow", "delegate_radius",
	"haste_aura", "ally_mana_mult", "stun_add", "bounce_radius", "bounce_mult", "aoe_stun",
	"slow_seconds_add", "recast_seconds", "recast_mult", "chance_add", "avatar_speed_mult",
	"freeze", "split",
	# 联动卡（V5-01）：暴风雪名下的五张
	"waves_add", "cast_summon", "wave_cooldown_cut", "hit_temper", "hit_mana",
	# 联动卡（V5-02）：召唤水元素名下的六张（弱水三千的 summon_hp_mult 是倍率，在上面的名单里）
	"count_add", "taunt", "death_blizzard", "summon_buff", "kill_attack", "inherit_items",
	# 联动卡（V5-03）：辉煌光环名下的两张
	"ally_cast_summon", "ally_cast_echo",
	# 联动卡（V5-04）：群体传送名下的两张（天涯咫尺是开关，在下面的名单里）
	"landing_blizzard", "warp_window"]
## 开关：flags 数组里允许出现的
const SKILL_CARD_FLAGS := ["delegate_cast", "summon_haste_aura", "bounce", "recast", "avatar_haste",
	"split_on_death", "free_landing"]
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
	talent_trees.clear()
	talent_nodes.clear()
	items.clear()
	equipment.clear()
	equipment_rules.clear()
	shops.clear()
	skill_upgrades.clear()
	skill_upgrade_rules.clear()
	ally_techs.clear()
	ally_tech_rules.clear()
	reinforcement_bases.clear()
	meta_heroes.clear()
	raw_defaults.clear()
	load_errors = PackedStringArray()
	constants = _read_json("constants.json")
	# 中立建筑等级的几个数（V4-07）：不依赖别的表，读完就查
	load_errors.append_array(validate_neutral_progress(constants.get("neutral_progress", {})))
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
	# 中立营地：野怪当普通单位数据注册，营地定义原样存着（跳过 _note 这类说明项）
	var camp_doc := _read_json("camps.json")
	for key in _data_keys(camp_doc.get("creeps", {})):
		units[key] = UnitStats.from_dict(camp_doc["creeps"][key])
	camps = camp_doc.get("camps", {})
	# 商店表（V3-05）：整份原样存着（跳过 _ 开头的说明项）。检查在下面的队友科技表
	# 也读进来以后做（13 起雇佣兵套装的兵要对着它的 units 段查）
	var shop_doc := _read_json("shops.json")
	for key in _data_keys(shop_doc):
		shops[key] = shop_doc[key]
	_load_blueprint_data()
	# 队友科技表（V3-08）：援军兵种要对着兵种表登记、蓝图的 key 要对着蓝图目录查，
	# 所以放在两张表都读进来之后
	_load_ally_tech_data()
	load_errors.append_array(apply_mercenary_units(shop_doc))
	load_errors.append_array(validate_shop_table(shop_doc))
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
	# 营地表的检查（V3-03）：类型、档位、守卫、威胁、奖励，旧写法的字段报错
	load_errors.append_array(validate_camp_table(camp_doc))
	# 局内装备表（V3-04）：字段名单、tier、hero 和 skill_mods 的引用、掉落规则的范围。
	# equipment_rules 是 items 以外那部分的深拷贝，别和整份文档共用引用
	var equipment_doc := _read_json("equipment.json")
	equipment = _index_by_key(equipment_doc.get("items", []))
	equipment_rules = equipment_doc.duplicate(true)
	equipment_rules.erase("items")
	# 放在其它检查之后，这样 hero 和 skill_mods 能对着已经读进来的 heroes、skills 查
	load_errors.append_array(validate_equipment_table(equipment_doc))
	# 技能卡表（V3-06）：整份原样存卡（跳过 _ 开头的说明项），cards 以外的规则另存一份深拷贝，
	# 别和整份文档共用引用。检查要对着已经读进来的 skills 查，卡和卡之间还要互查取值项目，所以放在最后
	var skill_upgrade_doc := _read_json("skill_upgrades.json")
	for key in _data_keys(skill_upgrade_doc.get("cards", {})):
		skill_upgrades[key] = skill_upgrade_doc["cards"][key]
	skill_upgrade_rules = skill_upgrade_doc.duplicate(true)
	skill_upgrade_rules.erase("cards")
	load_errors.append_array(validate_skill_upgrade_table(skill_upgrade_doc))
	# 天赋树的检查（V3-15）：要对着已读进来的卡和队友科技查（加卡的格子、加科技的格子），
	# 880 的账还要英雄解锁价，所以放在最后
	load_errors.append_array(validate_talent_trees(meta))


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


## 营地表的检查（V3-03）。camp_doc 是 camps.json 整份（reload_all 用），也可以传 {"camps": {...}}
## 这样改坏的数据来测（测试用）。对 camps 里每一项（跳过 _ 开头的说明项）检查，不满足就返回
## 一行点名的中文（哪个营地、哪个字段、现在是什么）。检查这些：
##   1. type 是 normal/hero_shop/mercenary/lab/mine 之一；
##   2. tier 是 light/medium/heavy 之一；
##   3. xp、radius、leash_radius 都是非负数，radius > 0 且 leash_radius > radius；
##   4. guards 里每个守卫 key 都是已登记的野怪（kind == "creep"）、数量是正整数，
##      guard_offsets 的个数和守卫总数相等；
##   5. threats 是数组，每一项是 summon/aoe/self/ranged 之一；
##   6. intro 是非空字符串；prop 是存在的资源路径（没写 prop 的没有装饰图，不查）；
##   7. reward 只允许有 field_supply，值是 0 或 1；
##   8. 出现旧写法的 kind、recommendation 或 reward 里的其它键就报错，防止照旧写法加营地。
## 查守卫 key 要用注册表的 units（creeps 在 reload_all 里已注册），所以是实例函数，不做 static
func validate_camp_table(camp_doc: Dictionary) -> PackedStringArray:
	var problems := PackedStringArray()
	var types := ["normal", "hero_shop", "mercenary", "lab", "mine"]
	var tiers := ["light", "medium", "heavy"]
	var threat_names := ["summon", "aoe", "self", "ranged"]
	for key in _data_keys(camp_doc.get("camps", {})):
		var camp = camp_doc["camps"][key]
		if not camp is Dictionary:
			problems.append("camps.json 的营地 %s 必须是字典，现在是 %s" % [key, str(camp)])
			continue
		var camp_type := String(camp.get("type", ""))
		if not types.has(camp_type):
			problems.append("camps.json 的营地 %s 的 type 必须是 normal/hero_shop/mercenary/lab/mine 之一，现在是 %s" % [key, camp_type])
		var tier := String(camp.get("tier", ""))
		if not tiers.has(tier):
			problems.append("camps.json 的营地 %s 的 tier 必须是 light/medium/heavy 之一，现在是 %s" % [key, tier])
		for field in ["xp", "radius", "leash_radius"]:
			var value = camp.get(field)
			if not _is_number(value) or float(value) < 0.0:
				problems.append("camps.json 的营地 %s 的 %s 必须是非负数，现在是 %s" % [key, field, str(value)])
		if _is_number(camp.get("radius")) and float(camp["radius"]) <= 0.0:
			problems.append("camps.json 的营地 %s 的 radius 必须大于 0，现在是 %s" % [key, str(camp["radius"])])
		if _is_number(camp.get("radius")) and _is_number(camp.get("leash_radius")) \
				and float(camp["leash_radius"]) <= float(camp["radius"]):
			problems.append("camps.json 的营地 %s 的 leash_radius 必须大于 radius（现在 %s <= %s）" % [key, str(camp["leash_radius"]), str(camp["radius"])])
		var guards = camp.get("guards")
		var offsets = camp.get("guard_offsets")
		var total := -1
		if not guards is Array or guards.is_empty():
			problems.append("camps.json 的营地 %s 的 guards 必须是非空数组，现在是 %s" % [key, str(guards)])
		else:
			total = 0
			for group in guards:
				if not group is Dictionary or not (group.get("key") is String):
					problems.append("camps.json 的营地 %s 的 guards 记录必须是带 key 的字典，现在是 %s" % [key, str(group)])
					continue
				var stats: UnitStats = units.get(String(group["key"]))
				if stats == null or stats.kind != "creep":
					problems.append("camps.json 的营地 %s 的守卫 %s 不是已登记的野怪" % [key, String(group["key"])])
				var count = group.get("count")
				if not _is_number(count) or float(count) < 1.0 or float(count) != floorf(float(count)):
					problems.append("camps.json 的营地 %s 的守卫 %s 的数量必须是正整数，现在是 %s" % [key, String(group["key"]), str(count)])
				else:
					total += int(count)
		if not offsets is Array:
			problems.append("camps.json 的营地 %s 的 guard_offsets 必须是数组，现在是 %s" % [key, str(offsets)])
		elif total >= 0 and offsets.size() != total:
			problems.append("camps.json 的营地 %s 的 guard_offsets 有 %d 个，和守卫总数 %d 不一致" % [key, offsets.size(), total])
		var threats = camp.get("threats")
		if not threats is Array:
			problems.append("camps.json 的营地 %s 的 threats 必须是数组，现在是 %s" % [key, str(threats)])
		else:
			for threat in threats:
				if not threat_names.has(String(threat)):
					problems.append("camps.json 的营地 %s 的 threats 里有 %s，只允许 summon/aoe/self/ranged" % [key, str(threat)])
		if String(camp.get("intro", "")).is_empty():
			problems.append("camps.json 的营地 %s 的 intro 必须是非空字符串，现在是 %s" % [key, str(camp.get("intro", ""))])
		var prop := String(camp.get("prop", ""))
		if not prop.is_empty() and not ResourceLoader.exists(prop):
			problems.append("camps.json 的营地 %s 的 prop 资源不存在：%s" % [key, prop])
		var reward = camp.get("reward")
		if reward != null:
			if not reward is Dictionary:
				problems.append("camps.json 的营地 %s 的 reward 必须是字典，现在是 %s" % [key, str(reward)])
			else:
				for field in reward:
					if field != "field_supply":
						problems.append("camps.json 的营地 %s 的 reward 里有旧字段 %s，现在只允许 field_supply" % [key, String(field)])
				if reward.has("field_supply"):
					var supply = reward["field_supply"]
					if not _is_number(supply) or (float(supply) != 0.0 and float(supply) != 1.0):
						problems.append("camps.json 的营地 %s 的 reward.field_supply 必须是 0 或 1，现在是 %s" % [key, str(supply)])
		if camp.has("kind"):
			problems.append("camps.json 的营地 %s 还有旧字段 kind，现在的写法没有它" % key)
		if camp.has("recommendation"):
			problems.append("camps.json 的营地 %s 还有旧字段 recommendation，现在的写法没有它" % key)
	return problems


## 是有限的数字（int 或 float，不含 NaN / INF）
static func _is_number(value) -> bool:
	return (value is float or value is int) and is_finite(float(value))


## 局内装备表的检查（V3-04）。doc 是 equipment.json 整份。对 items 里每一件和规则部分检查，
## 不满足就返回一行点名的中文（哪件装备、哪个字段、现在是什么）。检查这些：
##   1. key、name_cn、desc 非空；short 恰好一个字；tier 是 transitional/functional/school 之一；
##      price 是非负整数；
##   2. 效果字段只允许 stats（三个数的数组）、hp、mana、damage、armor、hp_regen、mana_regen、
##      move_speed_mult、skill_mods、hero，出现别的键报错；
##   3. hero 写了就必须是已登记的英雄；
##   4. skill_mods 的技能 key 必须存在，项目只允许 radius_mult/damage_mult/summon_hp_mult/
##      summon_damage_mult，值是大于 0 的数；
##   5. 规则：sell_ratio 在 0 和 1 之间；overflow_gold 非负整数；pickup_radius 正数；
##      drop_chance_by_type 的每一项在 0 和 1 之间；drop_weights 的每个档位里三档装备都出现、
##      权重非负；
##   6. 消耗品（V4-06，kind 写 consumable）：kind 只能不写（装备）或者写 consumable；
##      use 是字典，键只允许 hp/mana，至少一项、每项数不小于 0；stack 是不小于 1 的整数；
##      不许有 tier、hero 和装备的效果字段；装备不许有 use、stack。
## 查 hero 和 skill_mods 要用注册表的 heroes、skills（reload_all 里已先读进来），所以是实例
## 函数，不做规格里写的 static（V3-01、V3-03 的检查函数也是这么处理的）
func validate_equipment_table(doc: Dictionary) -> PackedStringArray:
	var problems := PackedStringArray()
	var tiers := ["transitional", "functional", "school"]
	var desc_fields := ["key", "name_cn", "desc", "short", "tier", "price"]
	var effect_fields := ["stats", "hp", "mana", "damage", "armor", "hp_regen", "mana_regen", "move_speed_mult", "skill_mods", "hero", "kind", "use", "stack"]
	var mod_names := ["radius_mult", "damage_mult", "summon_hp_mult", "summon_damage_mult"]
	var items = doc.get("items", [])
	if not items is Array:
		problems.append("equipment.json 的 items 必须是数组，现在是 %s" % str(items))
		return problems
	for item in items:
		if not item is Dictionary:
			problems.append("equipment.json 的 items 里有一项不是字典，现在是 %s" % str(item))
			continue
		var key := String(item.get("key", ""))
		for field in ["key", "name_cn", "desc"]:
			if String(item.get(field, "")).is_empty():
				problems.append("equipment.json 的装备 %s 的 %s 必须是非空字符串，现在是 %s" % [key, field, str(item.get(field, ""))])
		if String(item.get("short", "")).length() != 1:
			problems.append("equipment.json 的装备 %s 的 short 必须恰好一个字，现在是 %s" % [key, str(item.get("short", ""))])
		var kind := String(item.get("kind", ""))
		# kind 只能不写（装备）或者写 consumable（消耗品，V4-06）：拼错的会被当成装备，游戏里没效果
		if kind != "" and kind != "consumable":
			problems.append("equipment.json 的装备 %s 的 kind 必须不写（装备）或者是 consumable（消耗品），现在是 %s" % [key, kind])
		var consumable := kind == "consumable"
		var tier := String(item.get("tier", ""))
		if not consumable and not tiers.has(tier):
			problems.append("equipment.json 的装备 %s 的 tier 必须是 transitional/functional/school 之一，现在是 %s" % [key, tier])
		var price = item.get("price")
		if not _is_number(price) or float(price) < 0.0 or float(price) != floorf(float(price)):
			problems.append("equipment.json 的装备 %s 的 price 必须是非负整数，现在是 %s" % [key, str(price)])
		for field in item:
			if String(field).begins_with("_") or desc_fields.has(field):
				continue
			if not effect_fields.has(field):
				problems.append("equipment.json 的装备 %s 有不认识的效果字段 %s，只允许 stats/hp/mana/damage/armor/hp_regen/mana_regen/move_speed_mult/skill_mods/hero/kind/use/stack" % [key, String(field)])
		# 消耗品（V4-06）：效果只在 use 里，不进掉落、不看货架档位，下面的装备形状检查不做
		if consumable:
			var use = item.get("use")
			if not use is Dictionary or (use as Dictionary).is_empty():
				problems.append("equipment.json 的消耗品 %s 的 use 必须是至少一项的字典，现在是 %s" % [key, str(use)])
			else:
				for use_key in use:
					if not ["hp", "mana"].has(String(use_key)):
						problems.append("equipment.json 的消耗品 %s 的 use.%s 不认识，只允许 hp/mana" % [key, String(use_key)])
					var use_value = use[use_key]
					if not _is_number(use_value) or float(use_value) < 0.0:
						problems.append("equipment.json 的消耗品 %s 的 use.%s 必须是不小于 0 的数，现在是 %s" % [key, String(use_key), str(use_value)])
			var stack = item.get("stack")
			if not _is_number(stack) or float(stack) < 1.0 or float(stack) != floorf(float(stack)):
				problems.append("equipment.json 的消耗品 %s 的 stack 必须是不小于 1 的整数，现在是 %s" % [key, str(stack)])
			if item.has("tier"):
				problems.append("equipment.json 的消耗品 %s 不许有 tier（它不进掉落、不看货架档位）" % key)
			for field in ["stats", "hp", "mana", "damage", "armor", "hp_regen", "mana_regen", "move_speed_mult", "skill_mods", "hero"]:
				if item.has(field):
					problems.append("equipment.json 的消耗品 %s 不许有效果字段 %s（效果只写在 use 里）" % [key, String(field)])
			continue
		for field in ["use", "stack"]:
			if item.has(field):
				problems.append("equipment.json 的装备 %s 不许有 %s（那是消耗品的字段）" % [key, String(field)])
		var stats = item.get("stats")
		if stats != null:
			if not stats is Array or stats.size() != 3:
				problems.append("equipment.json 的装备 %s 的 stats 必须是三个数的数组，现在是 %s" % [key, str(stats)])
			else:
				for value in stats:
					if not _is_number(value):
						problems.append("equipment.json 的装备 %s 的 stats 里有不是数的项，现在是 %s" % [key, str(stats)])
						break
		var hero := String(item.get("hero", ""))
		if not hero.is_empty() and not heroes.has(hero):
			problems.append("equipment.json 的装备 %s 的 hero 写的是 %s，不是已登记的英雄" % [key, hero])
		var skill_mods = item.get("skill_mods")
		if skill_mods != null:
			if not skill_mods is Dictionary:
				problems.append("equipment.json 的装备 %s 的 skill_mods 必须是字典，现在是 %s" % [key, str(skill_mods)])
				continue
			for skill_key in skill_mods:
				if not skills.has(String(skill_key)):
					problems.append("equipment.json 的装备 %s 的 skill_mods 里的技能 %s 不存在" % [key, String(skill_key)])
					continue
				var mods = skill_mods[skill_key]
				if not mods is Dictionary:
					problems.append("equipment.json 的装备 %s 的 skill_mods.%s 必须是字典，现在是 %s" % [key, String(skill_key), str(mods)])
					continue
				for mod_name in mods:
					if not mod_names.has(String(mod_name)):
						problems.append("equipment.json 的装备 %s 的 skill_mods.%s 有不认识的项 %s，只允许 radius_mult/damage_mult/summon_hp_mult/summon_damage_mult" % [key, String(skill_key), String(mod_name)])
					var mod_value = mods[mod_name]
					if not _is_number(mod_value) or float(mod_value) <= 0.0:
						problems.append("equipment.json 的装备 %s 的 skill_mods.%s.%s 必须是大于 0 的数，现在是 %s" % [key, String(skill_key), String(mod_name), str(mod_value)])
	var sell_ratio = doc.get("sell_ratio")
	if not _is_number(sell_ratio) or float(sell_ratio) < 0.0 or float(sell_ratio) > 1.0:
		problems.append("equipment.json 的 sell_ratio 必须在 0 和 1 之间，现在是 %s" % str(sell_ratio))
	var overflow = doc.get("overflow_gold")
	if not _is_number(overflow) or float(overflow) < 0.0 or float(overflow) != floorf(float(overflow)):
		problems.append("equipment.json 的 overflow_gold 必须是非负整数，现在是 %s" % str(overflow))
	var pickup = doc.get("pickup_radius")
	if not _is_number(pickup) or float(pickup) <= 0.0:
		problems.append("equipment.json 的 pickup_radius 必须是正数，现在是 %s" % str(pickup))
	var chances = doc.get("drop_chance_by_type")
	if not chances is Dictionary:
		problems.append("equipment.json 的 drop_chance_by_type 必须是字典，现在是 %s" % str(chances))
	else:
		for camp_type in chances:
			var chance = chances[camp_type]
			if not _is_number(chance) or float(chance) < 0.0 or float(chance) > 1.0:
				problems.append("equipment.json 的 drop_chance_by_type.%s 必须在 0 和 1 之间，现在是 %s" % [String(camp_type), str(chance)])
	var weights = doc.get("drop_weights")
	if not weights is Dictionary:
		problems.append("equipment.json 的 drop_weights 必须是字典，现在是 %s" % str(weights))
	else:
		for camp_tier in ["light", "medium", "heavy"]:
			var table = weights.get(camp_tier)
			if not table is Dictionary:
				problems.append("equipment.json 的 drop_weights.%s 必须是字典，现在是 %s" % [camp_tier, str(table)])
				continue
			for equip_tier in tiers:
				var weight = table.get(equip_tier)
				if not _is_number(weight) or float(weight) < 0.0:
					problems.append("equipment.json 的 drop_weights.%s.%s 必须是非负数（三档都要出现），现在是 %s" % [camp_tier, equip_tier, str(weight)])
	return problems


## 中立建筑等级的检查（V4-07）。doc 是 constants.json 的 neutral_progress 段。检查这些：
##   1. level2_at、level3_at、per_minute 是数；
##   2. 两个比例在 0 和 1 之间（含）；
##   3. level3_at 大于 level2_at（升到 3 级的门槛要比 2 级的高）；
##   4. per_minute 不小于 0。
## 出错点名是哪个字段、现在是多少（照 hero 段那些检查的写法）。不依赖别的表，是静态函数
static func validate_neutral_progress(doc: Dictionary) -> PackedStringArray:
	var problems := PackedStringArray()
	for field in ["level2_at", "level3_at", "per_minute"]:
		var value = doc.get(field)
		if not _is_number(value):
			problems.append("constants.json 的 neutral_progress.%s 必须是数，现在是 %s" % [field, str(value)])
	var low = doc.get("level2_at")
	var high = doc.get("level3_at")
	if _is_number(low) and _is_number(high):
		if float(low) < 0.0 or float(low) > 1.0:
			problems.append("constants.json 的 neutral_progress.level2_at 必须在 0 和 1 之间，现在是 %s" % str(low))
		if float(high) < 0.0 or float(high) > 1.0:
			problems.append("constants.json 的 neutral_progress.level3_at 必须在 0 和 1 之间，现在是 %s" % str(high))
		if float(high) <= float(low):
			problems.append("constants.json 的 neutral_progress.level3_at 必须大于 level2_at，现在是 %s（level2_at 是 %s）" % [str(high), str(low)])
	var per_minute = doc.get("per_minute")
	if _is_number(per_minute) and float(per_minute) < 0.0:
		problems.append("constants.json 的 neutral_progress.per_minute 不能是负数，现在是 %s" % str(per_minute))
	return problems


## 是整数（数字并且没有小数）
static func _is_int(value) -> bool:
	return _is_number(value) and float(value) == floorf(float(value))


## 雇佣兵营地（V4-08）的校验：刷新参数、pool 的 8 个商品、mercenary.units 的四名新友军。
## 每条报错都带字段和商品 key；候选不够抽时会报错，避免抽取时死循环
func _validate_mercenary_shop(shop: Dictionary, reinf_units: Dictionary) -> PackedStringArray:
	var problems := PackedStringArray()
	var refresh = shop.get("refresh_seconds")
	if not _is_int(refresh) or int(refresh) <= 0:
		problems.append("shops.json 的 mercenary.refresh_seconds 必须是正整数，现在是 %s" % str(refresh))
	var kinds = shop.get("kinds_per_batch")
	if not _is_int(kinds) or int(kinds) <= 0:
		problems.append("shops.json 的 mercenary.kinds_per_batch 必须是正整数，现在是 %s" % str(kinds))
	var min_count = shop.get("min_count")
	var max_count = shop.get("max_count")
	var counts_ok := true
	if not _is_int(min_count) or int(min_count) < 1:
		problems.append("shops.json 的 mercenary.min_count 必须是正整数，现在是 %s" % str(min_count))
		counts_ok = false
	if not _is_int(max_count) or int(max_count) < 1:
		problems.append("shops.json 的 mercenary.max_count 必须是正整数，现在是 %s" % str(max_count))
		counts_ok = false
	if counts_ok and int(min_count) > int(max_count):
		problems.append("shops.json 的 mercenary.min_count 不能大于 max_count（现在 %s > %s）" % [str(min_count), str(max_count)])
	var units_doc = shop.get("units")
	var unit_keys := {}
	if not units_doc is Dictionary or units_doc.is_empty():
		problems.append("shops.json 的 mercenary.units 必须是非空字典，现在是 %s" % str(units_doc))
	else:
		for unit_key in _data_keys(units_doc):
			unit_keys[String(unit_key)] = true
			problems.append_array(_validate_mercenary_unit(String(unit_key), units_doc[unit_key]))
	var allowed := {}
	for k in reinf_units:
		allowed[String(k)] = true
	allowed["ally_kobold"] = true
	for k in unit_keys:
		allowed[String(k)] = true
	var pool = shop.get("pool")
	var seen_keys := {}
	var seen_unit_keys := {}
	var level_counts := {1: 0, 2: 0, 3: 0}
	if not pool is Array or pool.is_empty():
		problems.append("shops.json 的 mercenary.pool 必须是非空数组，现在是 %s" % str(pool))
	else:
		for entry in pool:
			if not entry is Dictionary:
				problems.append("shops.json 的 mercenary.pool 里每一项必须是字典，现在是 %s" % str(entry))
				continue
			var entry_key := String(entry.get("key", ""))
			if entry_key.is_empty():
				problems.append("shops.json 的 mercenary.pool 里有一项没有 key")
			elif seen_keys.has(entry_key):
				problems.append("shops.json 的 mercenary.pool 里的商品 key 重复了：%s" % entry_key)
			seen_keys[entry_key] = true
			var name := String(entry.get("name_cn", ""))
			if name.is_empty() or name.length() > 10:
				problems.append("shops.json 的 mercenary.pool 里 %s 的 name_cn 要 1 到 10 个字，现在是 %d 个字" % [entry_key, name.length()])
			var desc := String(entry.get("desc", ""))
			if desc.is_empty() or desc.length() > 40:
				problems.append("shops.json 的 mercenary.pool 里 %s 的 desc 要 1 到 40 个字，现在是 %d 个字" % [entry_key, desc.length()])
			var min_level = entry.get("min_level")
			if not _is_int(min_level) or int(min_level) < 1 or int(min_level) > 3:
				problems.append("shops.json 的 mercenary.pool 里 %s 的 min_level 必须是 1 到 3 的整数，现在是 %s" % [entry_key, str(min_level)])
			else:
				for lv in range(1, 4):
					if int(min_level) <= lv:
						level_counts[lv] += 1
			var price = entry.get("price")
			if not _is_int(price) or int(price) < 0:
				problems.append("shops.json 的 mercenary.pool 里 %s 的 price 必须是非负整数，现在是 %s" % [entry_key, str(price)])
			var unit_key := String(entry.get("unit_key", ""))
			if seen_unit_keys.has(unit_key):
				problems.append("shops.json 的 mercenary.pool 里的 unit_key 重复了：%s（%s）" % [unit_key, entry_key])
			seen_unit_keys[unit_key] = true
			var stats: UnitStats = units.get(unit_key)
			if not allowed.has(unit_key) or stats == null or stats.kind != "unit" \
					or stats.faction != "human" or stats.food != 0:
				problems.append("shops.json 的 mercenary.pool 里 %s 的 unit_key %s 不是允许的友军来源（现有援军、狗头人或 mercenary.units 里不占人口的友军）" % [entry_key, unit_key])
	if _is_int(kinds) and int(kinds) > 0:
		for lv in [1, 2, 3]:
			if int(level_counts[lv]) < int(kinds):
				problems.append("shops.json 的 mercenary.pool 在 %d 级只有 %d 种候选，不够每批抽 %d 种" % [lv, int(level_counts[lv]), int(kinds)])
	return problems


## 雇佣兵营地新增友军（V4-08）的校验：key、类型、战斗值、贴图路径
func _validate_mercenary_unit(key: String, entry) -> PackedStringArray:
	var problems := PackedStringArray()
	if not entry is Dictionary:
		problems.append("shops.json 的 mercenary.units 的 %s 必须是字典，现在是 %s" % [key, str(entry)])
		return problems
	if String(entry.get("key", "")) != key:
		problems.append("shops.json 的 mercenary.units 的 %s 的 key 和它的键不一致，现在是 %s" % [key, str(entry.get("key", ""))])
	var name := String(entry.get("name_cn", ""))
	if name.is_empty() or name.length() > 10:
		problems.append("shops.json 的 mercenary.units 的 %s 的 name_cn 要 1 到 10 个字，现在是 %d 个字" % [key, name.length()])
	if String(entry.get("kind", "")) != "unit":
		problems.append("shops.json 的 mercenary.units 的 %s 的 kind 必须是 unit，现在是 %s" % [key, str(entry.get("kind", ""))])
	if String(entry.get("faction", "")) != "human":
		problems.append("shops.json 的 mercenary.units 的 %s 的 faction 必须是 human，现在是 %s" % [key, str(entry.get("faction", ""))])
	if entry.get("can_fight") != true:
		problems.append("shops.json 的 mercenary.units 的 %s 的 can_fight 必须是 true，现在是 %s" % [key, str(entry.get("can_fight"))])
	if String(entry.get("armor_type", "")) != "heavy":
		problems.append("shops.json 的 mercenary.units 的 %s 的 armor_type 必须是 heavy，现在是 %s" % [key, str(entry.get("armor_type", ""))])
	if String(entry.get("attack_type", "")) != "normal":
		problems.append("shops.json 的 mercenary.units 的 %s 的 attack_type 必须是 normal，现在是 %s" % [key, str(entry.get("attack_type", ""))])
	if not _is_int(entry.get("level")) or int(entry.get("level")) != 1:
		problems.append("shops.json 的 mercenary.units 的 %s 的 level 必须是 1，现在是 %s" % [key, str(entry.get("level"))])
	if not _is_int(entry.get("food")) or int(entry.get("food")) != 0:
		problems.append("shops.json 的 mercenary.units 的 %s 的 food 必须是 0，现在是 %s" % [key, str(entry.get("food"))])
	for field in ["mana", "mana_regen", "gold", "lumber", "build_time"]:
		if not _is_number(entry.get(field)) or float(entry.get(field)) != 0.0:
			problems.append("shops.json 的 mercenary.units 的 %s 的 %s 必须是 0，现在是 %s" % [key, field, str(entry.get(field))])
	if not _is_int(entry.get("requires_tier")) or int(entry.get("requires_tier")) != 1:
		problems.append("shops.json 的 mercenary.units 的 %s 的 requires_tier 必须是 1，现在是 %s" % [key, str(entry.get("requires_tier"))])
	for field in ["requires_buildings", "abilities"]:
		var list = entry.get(field)
		if not list is Array or not list.is_empty():
			problems.append("shops.json 的 mercenary.units 的 %s 的 %s 必须是空数组，现在是 %s" % [key, field, str(list)])
	if not _is_int(entry.get("hp")) or int(entry.get("hp")) <= 0:
		problems.append("shops.json 的 mercenary.units 的 %s 的 hp 必须是正整数，现在是 %s" % [key, str(entry.get("hp"))])
	if not _is_number(entry.get("armor")) or float(entry.get("armor")) < 0.0:
		problems.append("shops.json 的 mercenary.units 的 %s 的 armor 必须是非负数，现在是 %s" % [key, str(entry.get("armor"))])
	for field in ["damage_min", "damage_max"]:
		if not _is_number(entry.get(field)) or float(entry.get(field)) < 0.0:
			problems.append("shops.json 的 mercenary.units 的 %s 的 %s 必须是非负数，现在是 %s" % [key, field, str(entry.get(field))])
	if _is_number(entry.get("damage_min")) and _is_number(entry.get("damage_max")) \
			and float(entry.get("damage_max")) < float(entry.get("damage_min")):
		problems.append("shops.json 的 mercenary.units 的 %s 的 damage_max 不能小于 damage_min" % key)
	for field in ["attack_cooldown", "move_speed_px", "radius", "sprite_scale"]:
		if not _is_number(entry.get(field)) or float(entry.get(field)) <= 0.0:
			problems.append("shops.json 的 mercenary.units 的 %s 的 %s 必须大于 0，现在是 %s" % [key, field, str(entry.get(field))])
	if not _is_number(entry.get("attack_range_px")) or float(entry.get("attack_range_px")) != 44.0:
		problems.append("shops.json 的 mercenary.units 的 %s 的 attack_range_px 必须是 44，现在是 %s" % [key, str(entry.get("attack_range_px"))])
	var sprite := String(entry.get("sprite", ""))
	if sprite.is_empty() or not ResourceLoader.exists(sprite):
		problems.append("shops.json 的 mercenary.units 的 %s 的贴图不存在：%s" % [key, sprite])
	return problems


## 商店表的检查（V3-05 写，13 改成按商店类型分别查）。doc 是 shops.json 整份。对每家商店
## （跳过 _ 开头的说明项）检查公共字段，再按类型各查各的货：
##   公共：key、name_cn、camp_type 是非空字符串，key 和它在文件里的键一致，
##        camp_type 是营地数据里的类型之一（从 camps 里各条的 type 收集）；
##   hero_shop：stock_tiers 是字典，light/medium/heavy 三个档位都有，每一项是非空数组、
##        内容是 transitional/functional/school 之一（05 的规矩不变）；books 的检查照 V3-14；
##   mercenary：sets 是非空数组；每一项 key 唯一、name_cn 不超过 10 个字、desc 不超过 40 个字、
##        tier 是 light/medium/heavy 之一、price 是正整数、units 非空且每一项的 key 在
##        队友科技数据的 units 段里（登记的援军兵种）、count 是正整数；
##   lab：sells_categories 是非空数组，每一项在队友科技的六类里。
## 查 camp_type 要用注册表的 camps、查援军兵种要用队友科技数据的 units 段，都是 reload_all 里
## 已先读进来的（所以这个检查排在 _load_ally_tech_data 之后），因此是实例函数，不做规格里
## 写的 static（V3-01、03、04 的检查函数也是这么处理的）
func validate_shop_table(doc: Dictionary) -> PackedStringArray:
	var problems := PackedStringArray()
	var equip_tiers := ["transitional", "functional", "school"]
	var camp_tiers := ["light", "medium", "heavy"]
	var tech_categories := ["blueprint", "research", "buff", "economy", "reinforce", "supply"]
	var reinf_units: Dictionary = raw_defaults.get("ally_techs", {}).get("units", {})
	var camp_types := {}
	for camp_key in _data_keys(camps):
		var camp = camps[camp_key]
		if camp is Dictionary:
			camp_types[String(camp.get("type", ""))] = true
	for file_key in _data_keys(doc):
		var shop = doc[file_key]
		if not shop is Dictionary:
			problems.append("shops.json 的商店 %s 必须是字典，现在是 %s" % [file_key, str(shop)])
			continue
		for field in ["key", "name_cn", "camp_type"]:
			if String(shop.get(field, "")).is_empty():
				problems.append("shops.json 的商店 %s 的 %s 必须是非空字符串，现在是 %s" % [file_key, field, str(shop.get(field, ""))])
		if not String(shop.get("key", "")).is_empty() and String(shop["key"]) != String(file_key):
			problems.append("shops.json 的商店 %s 的 key 和它在文件里的键不一致，现在是 %s" % [file_key, str(shop["key"])])
		var camp_type := String(shop.get("camp_type", ""))
		if not camp_types.has(camp_type):
			problems.append("shops.json 的商店 %s 的 camp_type 必须是营地数据里的类型之一，现在是 %s" % [file_key, camp_type])
		# 英雄商店（V3-05）：stock_tiers 按档位给货架；升级书（V3-14）多查一个书架。
		# 非空数组，每项 key 以 book_ 开头且唯一、name_cn 不超过 10 个字、desc 不超过 40 个字、
		# price 是正整数
		if String(file_key) == "hero_shop":
			var stock = shop.get("stock_tiers")
			if not stock is Dictionary:
				problems.append("shops.json 的商店 %s 的 stock_tiers 必须是字典，现在是 %s" % [file_key, str(stock)])
			else:
				for tier_name in ["light", "medium", "heavy"]:
					var list = stock.get(tier_name)
					if not list is Array or list.is_empty():
						problems.append("shops.json 的商店 %s 的 stock_tiers.%s 必须是非空数组，现在是 %s" % [file_key, tier_name, str(list)])
						continue
					for entry in list:
						if not equip_tiers.has(String(entry)):
							problems.append("shops.json 的商店 %s 的 stock_tiers.%s 里有 %s，只允许 transitional/functional/school" % [file_key, tier_name, str(entry)])
			var books = shop.get("books")
			if not books is Array or books.is_empty():
				problems.append("shops.json 的 hero_shop 的 books 必须是非空数组，现在是 %s" % str(books))
			else:
				var seen_books := {}
				for book in books:
					if not book is Dictionary:
						problems.append("shops.json 的 hero_shop 的 books 里每一项必须是字典，现在是 %s" % str(book))
						continue
					var book_key := String(book.get("key", ""))
					if not book_key.begins_with("book_"):
						problems.append("shops.json 的 hero_shop 的 books 里的 key 必须以 book_ 开头，现在是 %s" % book_key)
					if seen_books.has(book_key):
						problems.append("shops.json 的 hero_shop 的 books 里的 key 重复了：%s" % book_key)
					seen_books[book_key] = true
					var book_name := String(book.get("name_cn", ""))
					if book_name.length() > 10:
						problems.append("shops.json 的 hero_shop 的 books 里 %s 的 name_cn 最多 10 个字，现在是 %d 个字" % [book_key, book_name.length()])
					var book_desc := String(book.get("desc", ""))
					if book_desc.length() > 40:
						problems.append("shops.json 的 hero_shop 的 books 里 %s 的 desc 最多 40 个字，现在是 %d 个字" % [book_key, book_desc.length()])
					var book_price = book.get("price")
					if not _is_number(book_price) or float(book_price) <= 0.0 or float(book_price) != floorf(float(book_price)):
						problems.append("shops.json 的 hero_shop 的 books 里 %s 的 price 必须是正整数，现在是 %s" % [book_key, str(book_price)])
		# 雇佣兵营地（V4-08）：随机刷新、有限库存。见 _validate_mercenary_shop()
		elif String(file_key) == "mercenary":
			problems.append_array(_validate_mercenary_shop(shop, reinf_units))
		# 地精实验室（V3-13）：指定卖哪几类队友科技。sells_categories 非空数组，
		# 每一项在六类里（援军归雇佣兵营地，正常的数据里不写它，但写了也不算错）
		elif String(file_key) == "lab":
			var sells = shop.get("sells_categories")
			if not sells is Array or sells.is_empty():
				problems.append("shops.json 的 lab 的 sells_categories 必须是非空数组，现在是 %s" % str(sells))
			else:
				for category in sells:
					if not tech_categories.has(String(category)):
						problems.append("shops.json 的 lab 的 sells_categories 里有 %s，只允许 blueprint/research/buff/economy/reinforce/supply" % str(category))
	return problems


## 一张卡进池以前还要学会的技能（V5-01 的 requires）：写一个技能（字符串），或者写几个（数组，学会任意一个
## 就进池，V5-04 的时间扭曲）。统一成技能 key 的列表返回，没写是空数组。写法对不对由 validate_skill_upgrade_table() 查
func card_requires(card: Dictionary) -> PackedStringArray:
	var requires = card.get("requires")
	var result := PackedStringArray()
	if requires is String:
		if not String(requires).is_empty():
			result.append(String(requires))
	elif requires is Array:
		for r in requires:
			if r is String and not String(r).is_empty():
				result.append(String(r))
	return result


## requires 的写法：字符串（空的不算条件）、或者每项都是非空字符串的非空数组
func _requires_shape_ok(requires) -> bool:
	if requires is String:
		return true
	if not (requires is Array):
		return false
	var list: Array = requires
	if list.is_empty():
		return false
	for r in list:
		if not (r is String) or String(r).is_empty():
			return false
	return true


## 技能卡表的检查（V3-06，07 补全）。doc 是 skill_upgrades.json 整份。对 cards 里每一张卡和概率表检查，
## 不满足就返回一行点名的中文（哪张卡、哪个字段、现在是什么）。检查这些：
##   1. key、name_cn 非空，name_cn 不超过 10 个字；desc 非空且不超过 40 个字；
##   2. skill 是已登记的技能；rarity 是 white/blue/gold 之一；talent 写了就必须是非空字符串
##      （要和天赋树那一格的英雄相符这条 15 再加）；requires 写了就必须是另一个已登记的技能（V5-01），
##      可以写几个、学会任意一个就进池（V5-04）；
##   3. mods 的技能 key 存在，项目在倍率 / 取值两张名单（上面的常量）或 flags 里，
##      倍率必须是大于 0 的数，flags 必须是数组且每一项是 SKILL_CARD_FLAGS 之一；
##   4. 同一个技能下没有两张卡写同一个取值项目（倍率项目可以重复，拿到时相乘；flags 也可以，并起来）；
##   5. odds 非空、第一行 min_hero_level 是 1、逐行递增、每行三个数加起来是 1（差不超过 0.001）。
## 查 skill 要用注册表的 skills（reload_all 里已先读进来），取值项目还要对着整份 cards 互查，
## 所以是实例函数，不做规格里写的 static（V3-01、03、04、05 的检查函数也是这么处理的）
func validate_skill_upgrade_table(doc: Dictionary) -> PackedStringArray:
	var problems := PackedStringArray()
	var rarities := ["white", "blue", "gold"]
	var cards = doc.get("cards", {})
	if not cards is Dictionary:
		problems.append("skill_upgrades.json 的 cards 必须是字典，现在是 %s" % str(cards))
		return problems
	var value_owners := {}     # 技能 key -> {取值项目: 第一张写它的卡的 key}
	for card_key in _data_keys(cards):
		var card = cards[card_key]
		if not card is Dictionary:
			problems.append("skill_upgrades.json 的卡 %s 必须是字典，现在是 %s" % [card_key, str(card)])
			continue
		var name_cn := String(card.get("name_cn", ""))
		if name_cn.is_empty():
			problems.append("skill_upgrades.json 的卡 %s 的 name_cn 必须是非空字符串，现在是 %s" % [card_key, str(card.get("name_cn", ""))])
		elif name_cn.length() > 10:
			problems.append("skill_upgrades.json 的卡 %s 的 name_cn 最多 10 个字，现在是 %d 个字（%s）" % [card_key, name_cn.length(), name_cn])
		var desc := String(card.get("desc", ""))
		if desc.is_empty():
			problems.append("skill_upgrades.json 的卡 %s 的 desc 必须是非空字符串，现在是 %s" % [card_key, str(card.get("desc", ""))])
		elif desc.length() > 40:
			problems.append("skill_upgrades.json 的卡 %s 的 desc 最多 40 个字，现在是 %d 个字（%s…）" % [card_key, desc.length(), desc.substr(0, 10)])
		var skill_key := String(card.get("skill", ""))
		if not skills.has(skill_key):
			problems.append("skill_upgrades.json 的卡 %s 的 skill 写的是 %s，不是已登记的技能" % [card_key, skill_key])
		var rarity := String(card.get("rarity", ""))
		if not rarities.has(rarity):
			problems.append("skill_upgrades.json 的卡 %s 的 rarity 必须是 white/blue/gold 之一，现在是 %s" % [card_key, rarity])
		var talent = card.get("talent")
		if talent != null and (not (talent is String) or String(talent).is_empty()):
			problems.append("skill_upgrades.json 的卡 %s 的 talent 必须是非空字符串（天赋树那一格的 key），现在是 %s" % [card_key, str(talent)])
		# requires（V5-01）：效果用到另一个技能的联动卡，那个技能学了才进池。写了就必须是已登记的技能，
		# 而且不能是这张卡自己的技能（自己的技能抽这张卡时一定学过了，写了没有意义，多半是写错）。
		# V5-04 起可以写几个（数组）：学会任意一个就进池
		var requires = card.get("requires")
		if requires != null and not _requires_shape_ok(requires):
			problems.append("skill_upgrades.json 的卡 %s 的 requires 要写一个技能 key，或者几个技能 key 的数组（不能空、每一项都是字符串），现在是 %s" % [card_key, str(requires)])
		else:
			for required in card_requires(card):
				if not skills.has(required):
					problems.append("skill_upgrades.json 的卡 %s 的 requires 写的是 %s，不是已登记的技能" % [card_key, required])
				elif required == skill_key:
					problems.append("skill_upgrades.json 的卡 %s 的 requires 不能写它自己的技能 %s" % [card_key, required])
		var mods = card.get("mods")
		if mods == null:
			problems.append("skill_upgrades.json 的卡 %s 没有 mods，拿到它就没有效果" % card_key)
			continue
		if not mods is Dictionary:
			problems.append("skill_upgrades.json 的卡 %s 的 mods 必须是字典，现在是 %s" % [card_key, str(mods)])
			continue
		for mod_skill in mods:
			if not skills.has(String(mod_skill)):
				problems.append("skill_upgrades.json 的卡 %s 的 mods 里的技能 %s 不存在" % [card_key, String(mod_skill)])
				continue
			var stat_mods = mods[mod_skill]
			if not stat_mods is Dictionary:
				problems.append("skill_upgrades.json 的卡 %s 的 mods.%s 必须是字典，现在是 %s" % [card_key, String(mod_skill), str(stat_mods)])
				continue
			for stat in stat_mods:
				var stat_name := String(stat)
				var is_multiplier: bool = SKILL_CARD_MULTIPLIERS.has(stat_name)
				if not is_multiplier and not SKILL_CARD_VALUES.has(stat_name) and stat_name != "flags":
					problems.append("skill_upgrades.json 的卡 %s 的 mods.%s 有不认识的项 %s" % [card_key, String(mod_skill), stat_name])
				var value = stat_mods[stat]
				if is_multiplier and (not _is_number(value) or float(value) <= 0.0):
					problems.append("skill_upgrades.json 的卡 %s 的 mods.%s.%s 必须是大于 0 的数，现在是 %s" % [card_key, String(mod_skill), stat_name, str(value)])
				if stat_name == "flags":
					if not value is Array:
						problems.append("skill_upgrades.json 的卡 %s 的 mods.%s.flags 必须是数组，现在是 %s" % [card_key, String(mod_skill), str(value)])
					else:
						for flag in value:
							if not SKILL_CARD_FLAGS.has(String(flag)):
								problems.append("skill_upgrades.json 的卡 %s 的 mods.%s.flags 里有 %s，只允许 %s" % [card_key, String(mod_skill), str(flag), "/".join(SKILL_CARD_FLAGS)])
				elif not is_multiplier:
					# 取值项目：同一个技能下只许一张卡写它（别的卡再写会互相覆盖）
					var owners: Dictionary = value_owners.get(String(mod_skill), {})
					if owners.has(stat_name):
						problems.append("skill_upgrades.json 的卡 %s 和卡 %s 都给技能 %s 写了取值项目 %s，同一个技能的取值项目只能有一张卡写（倍率项目才可以重复）" % [String(owners[stat_name]), card_key, String(mod_skill), stat_name])
					else:
						owners[stat_name] = card_key
						value_owners[String(mod_skill)] = owners
	var odds = doc.get("odds", [])
	if not odds is Array or odds.is_empty():
		problems.append("skill_upgrades.json 的 odds 必须是非空数组，现在是 %s" % str(odds))
	else:
		var previous := -1
		for i in odds.size():
			var row = odds[i]
			if not row is Dictionary:
				problems.append("skill_upgrades.json 的 odds 第 %d 项必须是字典，现在是 %s" % [i + 1, str(row)])
				continue
			var min_level = row.get("min_hero_level")
			if not _is_number(min_level) or float(min_level) != floorf(float(min_level)):
				problems.append("skill_upgrades.json 的 odds 第 %d 行的 min_hero_level 必须是整数，现在是 %s" % [i + 1, str(min_level)])
			else:
				if i == 0 and int(min_level) != 1:
					problems.append("skill_upgrades.json 的 odds 第一行的 min_hero_level 必须是 1（1 级就要抽卡），现在是 %s" % str(min_level))
				if i > 0 and int(min_level) <= previous:
					problems.append("skill_upgrades.json 的 odds 不是逐行递增的：第 %d 行的 min_hero_level 是 %s，不比上一行的 %d 大" % [i + 1, str(min_level), previous])
				previous = int(min_level)
			var total := 0.0
			for chance_name in ["white", "blue", "gold"]:
				var chance = row.get(chance_name)
				if not _is_number(chance):
					problems.append("skill_upgrades.json 的 odds 第 %d 行的 %s 必须是数，现在是 %s" % [i + 1, chance_name, str(chance)])
				else:
					total += float(chance)
			if absf(total - 1.0) > 0.001:
				problems.append("skill_upgrades.json 的 odds 第 %d 行的白 / 蓝 / 金三个机会加起来要是 1（差不超过 0.001），现在是 %s" % [i + 1, str(total)])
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


## 队友科技表（V3-08）：整份原样存卡（跳过 _ 开头的说明项），techs、units 以外的部分另存一份
## 深拷贝，别和整份文档共用引用。援军兵种照 wc3 兵种原始字典的拷贝登记（key、name_cn 换成自己的，
## food 改成 0 不占人口），和 ally_blueprints.json 的狗头人援军是同一个做法
func _load_ally_tech_data() -> void:
	var doc := _read_json("ally_techs.json")
	for key in _data_keys(doc.get("techs", {})):
		ally_techs[key] = doc["techs"][key]
	ally_tech_rules = doc.duplicate(true)
	ally_tech_rules.erase("techs")
	ally_tech_rules.erase("units")
	var roster: Dictionary = raw_defaults.get("wc3_units_buildings", {}).get("units", {})
	for key in _data_keys(doc.get("units", {})):
		var entry = doc["units"][key]
		if not entry is Dictionary or not roster.has(String(entry.get("base", ""))):
			load_errors.append("ally_techs.json 无效援军兵种：%s" % key)
			continue
		var stats: Dictionary = roster[String(entry["base"])].duplicate(true)
		stats["key"] = String(entry.get("key", key))
		stats["name_cn"] = String(entry.get("name_cn", key))
		stats["food"] = 0
		units[String(stats["key"])] = UnitStats.from_dict(stats)
		reinforcement_bases[String(stats["key"])] = String(entry["base"])
	load_errors.append_array(validate_ally_tech_table(doc))


## 雇佣兵营地的新增友军（V4-08）：在蓝图和队友科技的援军都登记完以后，把 shops.json 的
## mercenary.units 逐项登记成 UnitStats。新 key 不得覆盖已有单位（重名报错、不登记）
func apply_mercenary_units(doc: Dictionary) -> PackedStringArray:
	var problems := PackedStringArray()
	var merc = doc.get("mercenary", {})
	if not merc is Dictionary:
		return problems
	var units_doc = merc.get("units", {})
	if not units_doc is Dictionary:
		return problems
	for key in _data_keys(units_doc):
		var entry = units_doc[key]
		if not entry is Dictionary:
			problems.append("shops.json 的 mercenary.units 的 %s 必须是字典，现在是 %s" % [key, str(entry)])
			continue
		if units.has(String(key)):
			problems.append("shops.json 的 mercenary.units 的 %s 和已有单位重名，不能覆盖" % key)
			continue
		units[String(key)] = UnitStats.from_dict(entry)
	return problems


## 这个单位算不算 keys 里的某一种（V3-09）：key 相同，或者它是 keys 里某种兵的援军版本。
## 实例函数不做规格里写的 static：要查实例变量 reinforcement_bases（validate_ally_tech_table 的注释里有同样的先例）
func unit_matches(stats_key: String, keys: Array) -> bool:
	for key in keys:
		if String(key) == stats_key:
			return true
		if String(reinforcement_bases.get(stats_key, "")) == String(key):
			return true
	return false


## 队友科技表的检查（V3-08）。doc 是 ally_techs.json 整份。检查这些：
##   1. categories 正好是六类，category_names 六类都有；
##   2. units 里每一项的 base 是已登记的友军战斗单位；
##   3. 每张科技：name_cn 非空且不超过 10 个字、desc 非空且不超过 40 个字、category 在六类里、
##      tier 在三档里、ally_cost 的两个数是非负整数、lab_price 是非负整数；
##      援军和补给的 ally_cost 必须是 0；
##   4. effect.type 在名单里，字段对得上：建筑的 key 在蓝图目录里且和卡的 key 相同、
##      援军的兵在 units 里且数量是正整数、补给的金木、升级的级数、农民数、采集加成都是非负数
##      （worker / upgrade_levels 的数量要至少 1，加成 0 没有意义）。
## 查 base、蓝图的 key 要用注册表的 units、blueprints（reload_all 里已先读进来），所以是实例函数，
## 不做规格里写的 static（V3-01、03、04、05、06 的检查函数也是这么处理的）
func validate_ally_tech_table(doc: Dictionary) -> PackedStringArray:
	var problems := PackedStringArray()
	var categories: Array = ["blueprint", "research", "buff", "economy", "reinforce", "supply"]
	var tiers := ["light", "medium", "heavy"]
	var effect_types := ["building", "upgrade_levels", "workers", "income", "reinforce", "supply",
		"unit_stat", "autocast_mult", "expansion_discount"]
	var listed = doc.get("categories")
	if listed is Array and listed.size() == categories.size():
		for name in categories:
			if not listed.has(name):
				problems.append("ally_techs.json 的 categories 里少了 %s，现在正好要是这六类" % String(name))
	else:
		problems.append("ally_techs.json 的 categories 必须是正好六类的数组，现在是 %s" % str(listed))
	var names = doc.get("category_names")
	if not names is Dictionary:
		problems.append("ally_techs.json 的 category_names 必须是字典，现在是 %s" % str(names))
	else:
		for name in categories:
			if String(names.get(name, "")).is_empty():
				problems.append("ally_techs.json 的 category_names 里没有 %s 的中文名" % String(name))
	var roster: Dictionary = raw_defaults.get("wc3_units_buildings", {}).get("units", {})
	var reinf_units: Dictionary = {}
	for key in _data_keys(doc.get("units", {})):
		var entry = doc["units"][key]
		if not entry is Dictionary:
			problems.append("ally_techs.json 的援军兵种 %s 必须是字典，现在是 %s" % [key, str(entry)])
			continue
		var base := String(entry.get("base", ""))
		var stats: UnitStats = units.get(base)
		if stats == null or stats.faction != "human" or stats.kind != "unit":
			problems.append("ally_techs.json 的援军兵种 %s 的 base 写的是 %s，不是已登记的友军战斗单位" % [key, base])
		reinf_units[String(entry.get("key", key))] = true
	var techs = doc.get("techs", {})
	for key in _data_keys(techs):
		var tech = techs[key]
		if not tech is Dictionary:
			problems.append("ally_techs.json 的科技 %s 必须是字典，现在是 %s" % [key, str(tech)])
			continue
		var name_cn := String(tech.get("name_cn", ""))
		if name_cn.is_empty():
			problems.append("ally_techs.json 的科技 %s 的 name_cn 必须是非空字符串，现在是 %s" % [key, str(tech.get("name_cn", ""))])
		elif name_cn.length() > 10:
			problems.append("ally_techs.json 的科技 %s 的 name_cn 最多 10 个字，现在是 %d 个字（%s）" % [key, name_cn.length(), name_cn])
		var desc := String(tech.get("desc", ""))
		if desc.is_empty():
			problems.append("ally_techs.json 的科技 %s 的 desc 必须是非空字符串，现在是 %s" % [key, str(tech.get("desc", ""))])
		elif desc.length() > 40:
			problems.append("ally_techs.json 的科技 %s 的 desc 最多 40 个字，现在是 %d 个字（%s…）" % [key, desc.length(), desc.substr(0, 10)])
		var category := String(tech.get("category", ""))
		if not categories.has(category):
			problems.append("ally_techs.json 的科技 %s 的 category 必须是 blueprint/research/buff/economy/reinforce/supply 之一，现在是 %s" % [key, category])
		var tier := String(tech.get("tier", ""))
		if not tiers.has(tier):
			problems.append("ally_techs.json 的科技 %s 的 tier 必须是 light/medium/heavy 之一，现在是 %s" % [key, tier])
		var cost = tech.get("ally_cost")
		if not cost is Dictionary:
			problems.append("ally_techs.json 的科技 %s 的 ally_cost 必须是字典，现在是 %s" % [key, str(cost)])
		else:
			for field in ["gold", "lumber"]:
				var value = cost.get(field)
				if not _is_number(value) or float(value) < 0.0 or float(value) != floorf(float(value)):
					problems.append("ally_techs.json 的科技 %s 的 ally_cost.%s 必须是非负整数，现在是 %s" % [key, field, str(value)])
			if category == "reinforce" or category == "supply":
				for field in ["gold", "lumber"]:
					if cost.get(field, 0) != 0:
						problems.append("ally_techs.json 的科技 %s 是%s卡，ally_cost.%s 必须是 0，现在是 %s" % [key, category, field, str(cost.get(field, 0))])
		var price = tech.get("lab_price")
		if not _is_number(price) or float(price) < 0.0 or float(price) != floorf(float(price)):
			problems.append("ally_techs.json 的科技 %s 的 lab_price 必须是非负整数，现在是 %s" % [key, str(price)])
		var effect = tech.get("effect")
		if not effect is Dictionary:
			problems.append("ally_techs.json 的科技 %s 没有 effect，拿到它就没有效果" % key)
			continue
		var effect_type := String(effect.get("type", ""))
		if not effect_types.has(effect_type):
			problems.append("ally_techs.json 的科技 %s 的 effect.type 必须是 building/upgrade_levels/workers/income/reinforce/supply/unit_stat/autocast_mult/expansion_discount 之一，现在是 %s" % [key, effect_type])
			continue
		match effect_type:
			"building":
				var building := String(effect.get("building", ""))
				if building == "":
					problems.append("ally_techs.json 的科技 %s 的 effect.building 是空的" % key)
				elif not blueprints.has(building):
					problems.append("ally_techs.json 的科技 %s 的 effect.building 写的是 %s，不在蓝图目录里" % [key, building])
				elif building != String(key):
					problems.append("ally_techs.json 的科技 %s 的 effect.building 写的是 %s，蓝图卡的 building 要和卡的 key 相同" % [key, building])
			"reinforce":
				var list = effect.get("units")
				if not list is Array or list.is_empty():
					problems.append("ally_techs.json 的科技 %s 的 effect.units 必须是非空数组，现在是 %s" % [key, str(list)])
				else:
					for item in list:
						if not item is Dictionary:
							problems.append("ally_techs.json 的科技 %s 的 effect.units 里有一项不是字典，现在是 %s" % [key, str(item)])
							continue
						if not reinf_units.has(String(item.get("key", ""))):
							problems.append("ally_techs.json 的科技 %s 的 effect.units 里的兵 %s 不在 units 里" % [key, String(item.get("key", ""))])
						var count = item.get("count")
						if not _is_number(count) or float(count) < 1.0 or float(count) != floorf(float(count)):
							problems.append("ally_techs.json 的科技 %s 的 effect.units 里 %s 的数量必须是正整数，现在是 %s" % [key, String(item.get("key", "")), str(count)])
			"supply":
				for field in ["gold", "lumber"]:
					var value = effect.get(field)
					if not _is_number(value) or float(value) < 0.0:
						problems.append("ally_techs.json 的科技 %s 的 effect.%s 必须是非负数，现在是 %s" % [key, field, str(value)])
			"upgrade_levels":
				for field in ["attack", "armor"]:
					var value = effect.get(field)
					if not _is_number(value) or float(value) < 0.0:
						problems.append("ally_techs.json 的科技 %s 的 effect.%s 必须是非负数，现在是 %s" % [key, field, str(value)])
			"workers":
				var count = effect.get("count")
				if not _is_number(count) or float(count) < 1.0:
					problems.append("ally_techs.json 的科技 %s 的 effect.count 必须至少是 1，现在是 %s" % [key, str(count)])
			"income":
				var addition = effect.get("addition")
				if not _is_number(addition) or float(addition) <= 0.0:
					problems.append("ally_techs.json 的科技 %s 的 effect.addition 必须是正数（0.1 = +10%），现在是 %s" % [key, str(addition)])
			"unit_stat", "autocast_mult":
				# 按兵种生效的两种卡（V3-09）：units 是兵种 key 的数组，必须是已登记的友军战斗单位
				var target_units = effect.get("units")
				if not target_units is Array or target_units.is_empty():
					problems.append("ally_techs.json 的科技 %s 的 effect.units 必须是非空数组，现在是 %s" % [key, str(target_units)])
				else:
					for item in target_units:
						var unit_stats: UnitStats = units.get(String(item))
						if unit_stats == null or unit_stats.faction != "human" or unit_stats.kind != "unit":
							problems.append("ally_techs.json 的科技 %s 的 effect.units 里的兵 %s 不是已登记的友军战斗单位" % [key, str(item)])
				if effect_type == "unit_stat":
					var has_stat := false
					for field in ["attack_mult", "attack_flat", "armor_flat"]:
						if not effect.has(field):
							continue
						has_stat = true
						var value = effect.get(field)
						if not _is_number(value) or float(value) < 0.0 \
								or (field == "attack_mult" and float(value) <= 0.0):
							problems.append("ally_techs.json 的科技 %s 的 effect.%s 必须是正数，平加不能是负数，现在是 %s" % [key, field, str(value)])
					if not has_stat:
						problems.append("ally_techs.json 的科技 %s 是 unit_stat 卡，effect 里要有 attack_mult / attack_flat / armor_flat 之一" % key)
				else:
					var cast_key := String(effect.get("autocast", ""))
					if not autocast.has(cast_key):
						problems.append("ally_techs.json 的科技 %s 的 effect.autocast 写的是 %s，不在自动施法目录里" % [key, cast_key])
					var mult = effect.get("mult")
					if not _is_number(mult) or float(mult) <= 0.0:
						problems.append("ally_techs.json 的科技 %s 的 effect.mult 必须是正数（1.5 = +50%），现在是 %s" % [key, str(mult)])
			"expansion_discount":
				var discount = effect.get("mult")
				if not _is_number(discount) or float(discount) <= 0.0:
					problems.append("ally_techs.json 的科技 %s 的 effect.mult 必须是正数（0.9 = 少一成），现在是 %s" % [key, str(discount)])
	return problems


## 天赋树数据的检查（V3-15）。doc 是 meta.json 整份（reload_all 用），测试可以传改过的拷贝
## 进来检查改坏的数据。对 talent_trees 和它用到的引用检查，不满足就返回一行点名的中文：
##   1. rules.row_unlock_count 是正整数；
##   2. 每棵树 rows 非空、加起来等于 nodes 的个数、prices 的个数等于 rows 的个数、价钱是正整数；
##   3. 每一格的 key 全树唯一、name_cn 最多 8 个字、desc 最多 20 个字；
##   4. effect.type 在名单里，字段对得上：stat 的 stat 是 max_hp/max_mana/armor 之一；
##      card / tech 要是存在的卡 / 队友科技，并且它的 talent 就是这一格的 key；
##      summon / train_rate / unit_stat / start_units / start_building 的兵和建筑要存在；
##   5. 有 hero 的树，hero 是已登记的英雄；
##   6. 多行的树每一行的格子数都不少于 row_unlock_count（不然下一行永远开不了）；
##      只有一行的树没有下一行，不查；
##   7. 全树的价钱加起来 + 山丘之王的解锁价 = 880（对不上就报错，免得改了价钱忘了改这句话；
##      只在启动读底表时查，调数值页面改价不触发）。
## 查卡、科技、兵、建筑、英雄要用注册表的几张表（reload_all 里已先读进来），所以是实例函数，
## 不做规格里写的 static（V3-01、03、04、05、06 的检查函数也是这么处理的）
func validate_talent_trees(doc: Dictionary) -> PackedStringArray:
	var problems := PackedStringArray()
	var effect_types := ["stat", "attributes", "card", "tech", "book", "summon", "skill_point",
		"supply", "train_rate", "unit_stat", "start_units", "start_building", "income",
		"expansion_discount", "start_item", "gold", "shop_discount", "first_draw_blue", "respawn"]
	var stat_names := ["max_hp", "max_mana", "armor"]
	var trees = doc.get("talent_trees", {})
	if not trees is Dictionary:
		problems.append("meta.json 的 talent_trees 必须是字典，现在是 %s" % str(trees))
		return problems
	var rules = trees.get("rules", {})
	var row_unlock_count := 0
	if not rules is Dictionary or not _is_number(rules.get("row_unlock_count")) \
			or float(rules.get("row_unlock_count", 0)) < 1.0 \
			or float(rules.get("row_unlock_count", 0)) != floorf(float(rules.get("row_unlock_count", 0))):
		problems.append("meta.json 的 talent_trees.rules.row_unlock_count 必须是正整数，现在是 %s"
			% str(rules.get("row_unlock_count", "") if rules is Dictionary else rules))
	else:
		row_unlock_count = int(rules["row_unlock_count"])
	var seen_keys := {}
	var total_price := 0
	for tree in trees.get("trees", []):
		if not tree is Dictionary:
			problems.append("meta.json 的 talent_trees.trees 里有一项不是字典，现在是 %s" % str(tree))
			continue
		var tree_key := String(tree.get("key", ""))
		var rows = tree.get("rows")
		var nodes = tree.get("nodes")
		var prices = tree.get("prices")
		if not rows is Array or rows.is_empty():
			problems.append("meta.json 的天赋树 %s 的 rows 必须是非空数组，现在是 %s" % [tree_key, str(rows)])
			continue
		var row_counts: Array = []
		for r in rows:
			if not _is_number(r) or float(r) < 1.0 or float(r) != floorf(float(r)):
				problems.append("meta.json 的天赋树 %s 的 rows 里有一项不是正整数，现在是 %s" % [tree_key, str(r)])
				row_counts.append(0)
			else:
				row_counts.append(int(r))
		var row_total := 0
		for count in row_counts:
			row_total += count
		if not nodes is Array:
			problems.append("meta.json 的天赋树 %s 的 nodes 必须是数组，现在是 %s" % [tree_key, str(nodes)])
			continue
		if row_total != nodes.size():
			problems.append("meta.json 的天赋树 %s 的 rows 加起来是 %d，和 nodes 的个数 %d 不一致" % [tree_key, row_total, nodes.size()])
		if not prices is Array or prices.size() != rows.size():
			problems.append("meta.json 的天赋树 %s 的 prices 要给每一行一个价钱（%d 行），现在是 %s" % [tree_key, rows.size(), str(prices)])
		else:
			for r in prices.size():
				var price = prices[r]
				if not _is_number(price) or float(price) < 1.0 or float(price) != floorf(float(price)):
					problems.append("meta.json 的天赋树 %s 的 prices 第 %d 项必须是正整数，现在是 %s" % [tree_key, r + 1, str(price)])
				elif r < row_counts.size() and row_counts[r] > 0:
					total_price += int(price) * row_counts[r]
		# 多行的树：每一行的格子数都要够 row_unlock_count，否则下一行永远开不了
		if row_counts.size() > 1 and row_unlock_count > 0:
			for r in row_counts.size():
				if row_counts[r] < row_unlock_count:
					problems.append("meta.json 的天赋树 %s 的第 %d 行只有 %d 格，少于 row_unlock_count 的 %d 格，下一行永远开不了" % [tree_key, r + 1, row_counts[r], row_unlock_count])
		var hero := String(tree.get("hero", ""))
		if not hero.is_empty() and not meta_heroes.has(hero):
			problems.append("meta.json 的天赋树 %s 的 hero 写的是 %s，不是已登记的英雄" % [tree_key, hero])
		for node in nodes:
			if not node is Dictionary:
				problems.append("meta.json 的天赋树 %s 的 nodes 里有一项不是字典，现在是 %s" % [tree_key, str(node)])
				continue
			var key := String(node.get("key", ""))
			if key.is_empty():
				problems.append("meta.json 的天赋树 %s 的 nodes 里有一格没有 key" % tree_key)
			elif seen_keys.has(key):
				problems.append("meta.json 的天赋树的 key 重复了：%s" % key)
			else:
				seen_keys[key] = true
			var name_cn := String(node.get("name_cn", ""))
			# 长度不算空格：数据里"初始生命 +100"这类带空格的写法是准的
			if name_cn.replace(" ", "").length() > 8:
				problems.append("meta.json 的天赋格 %s 的 name_cn 最多 8 个字（不算空格，格子上放得下），现在是 %d 个字（%s）" % [key, name_cn.replace(" ", "").length(), name_cn])
			var desc := String(node.get("desc", ""))
			if desc.length() > 20:
				problems.append("meta.json 的天赋格 %s 的 desc 最多 20 个字（提示里放得下），现在是 %d 个字" % [key, desc.length()])
			var effect = node.get("effect")
			if not effect is Dictionary:
				problems.append("meta.json 的天赋格 %s 没有 effect，买到它也没有效果" % key)
				continue
			var effect_type := String(effect.get("type", ""))
			if not effect_types.has(effect_type):
				problems.append("meta.json 的天赋格 %s 的 effect.type 必须是 %s 之一，现在是 %s" % [key, "/".join(effect_types), effect_type])
				continue
			match effect_type:
				"stat":
					if not stat_names.has(String(effect.get("stat", ""))):
						problems.append("meta.json 的天赋格 %s 的 effect.stat 必须是 max_hp/max_mana/armor 之一，现在是 %s" % [key, str(effect.get("stat", ""))])
					if not _is_number(effect.get("add")):
						problems.append("meta.json 的天赋格 %s 的 effect.add 必须是数，现在是 %s" % [key, str(effect.get("add", ""))])
				"attributes", "income", "gold", "respawn":
					var add = effect.get("add", effect.get("addition"))
					if not _is_number(add):
						problems.append("meta.json 的天赋格 %s 的 effect 数值必须是数，现在是 %s" % [key, str(add)])
				"card":
					var card_key := String(effect.get("card", ""))
					if not skill_upgrades.has(card_key):
						problems.append("meta.json 的天赋格 %s 的 effect.card 写的是 %s，不是已登记的技能卡" % [key, card_key])
					elif String(skill_upgrades[card_key].get("talent", "")) != key:
						problems.append("meta.json 的天赋格 %s 指向卡 %s，但那张卡的 talent 写的是 %s，要和格子一致" % [key, card_key, str(skill_upgrades[card_key].get("talent", ""))])
				"tech":
					var tech_key := String(effect.get("tech", ""))
					if not ally_techs.has(tech_key):
						problems.append("meta.json 的天赋格 %s 的 effect.tech 写的是 %s，不是已登记的队友科技" % [key, tech_key])
					elif String(ally_techs[tech_key].get("talent", "")) != key:
						problems.append("meta.json 的天赋格 %s 指向科技 %s，但那条科技的 talent 写的是 %s，要和格子一致" % [key, tech_key, str(ally_techs[tech_key].get("talent", ""))])
				"summon", "train_rate", "unit_stat":
					var unit_key := String(effect.get("unit", ""))
					if not units.has(unit_key):
						problems.append("meta.json 的天赋格 %s 的 effect.unit 写的是 %s，不是已登记的单位" % [key, unit_key])
					if effect_type != "summon":
						var mult = effect.get("mult", effect.get("hp_mult"))
						if not _is_number(mult) or float(mult) <= 0.0:
							problems.append("meta.json 的天赋格 %s 的 effect 倍率必须是正数，现在是 %s" % [key, str(mult)])
				"start_units":
					var list = effect.get("units")
					if not list is Array or list.is_empty():
						problems.append("meta.json 的天赋格 %s 的 effect.units 必须是非空数组，现在是 %s" % [key, str(list)])
					else:
						for item in list:
							if not item is Dictionary:
								problems.append("meta.json 的天赋格 %s 的 effect.units 里有一项不是字典，现在是 %s" % [key, str(item)])
								continue
							if not units.has(String(item.get("key", ""))):
								problems.append("meta.json 的天赋格 %s 的 effect.units 里的兵 %s 不是已登记的单位" % [key, str(item.get("key", ""))])
							var count = item.get("count")
							if not _is_number(count) or float(count) < 1.0 or float(count) != floorf(float(count)):
								problems.append("meta.json 的天赋格 %s 的 effect.units 里 %s 的 count 必须是正整数，现在是 %s" % [key, str(item.get("key", "")), str(count)])
				"start_building":
					if not buildings.has(String(effect.get("building", ""))):
						problems.append("meta.json 的天赋格 %s 的 effect.building 写的是 %s，不是已登记的建筑" % [key, str(effect.get("building", ""))])
				"expansion_discount", "shop_discount":
					if not _is_number(effect.get("mult")) or float(effect.get("mult", 0)) <= 0.0:
						problems.append("meta.json 的天赋格 %s 的 effect.mult 必须是正数，现在是 %s" % [key, str(effect.get("mult", ""))])
	# 880 的账（V3-15）：两棵英雄树 480 + 山丘之王解锁 100 + 两支队友树 240 + 通用树 60
	var mk_cost := -1
	for hero_entry in doc.get("heroes", []):
		if hero_entry is Dictionary and String(hero_entry.get("key", "")) == "hu_mountain_king":
			mk_cost = int(hero_entry.get("cost", -1))
	if mk_cost < 0:
		problems.append("meta.json 的 heroes 里找不到山丘之王的解锁价，880 的账算不了")
	else:
		total_price += mk_cost
		if total_price != 880:
			problems.append("meta.json 的天赋树全部价钱加山丘之王解锁价是 %d，不是 880——改了价钱要一起对账" % total_price)
	return problems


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

## 一格天赋的定义（V3-15）。key 不存在返回 {}。返回的是带 price 的拷贝：
## 价钱从树的 prices 里按行现算，调数值页面改了价钱马上生效
func get_talent_node(talent_key: String) -> Dictionary:
	var node: Dictionary = talent_nodes.get(talent_key, {})
	if node.is_empty():
		return {}
	var result := node.duplicate()
	result["price"] = talent_node_price(node)
	return result


## 一格天赋现在的价钱（V3-15）：它那棵树的 prices 按行取。不认识的格子返回 0
func talent_node_price(node: Dictionary) -> int:
	var prices: Array = _talent_tree_def(String(node.get("tree", ""))).get("prices", [])
	var row := int(node.get("row", -1))
	return int(prices[row]) if row >= 0 and row < prices.size() else 0


## 一棵天赋树的定义（talent_trees.trees 里的一项）。key 不存在返回 {}
func _talent_tree_def(tree_key: String) -> Dictionary:
	for tree in talent_trees.get("trees", []):
		if tree is Dictionary and String(tree.get("key", "")) == tree_key:
			return tree
	return {}


## 一件装备的定义。key 不存在返回 {}
func get_item(item_key: String) -> Dictionary:
	var data: Dictionary = items.get(item_key, {})
	if data.is_empty():
		push_error("DataRegistry: 未知的装备 key: %s" % item_key)
	return data


## 一件局内装备的定义（equipment.json 里的一项，V3-04）。key 不存在返回 {}，不报错
func get_equipment(key: String) -> Dictionary:
	return equipment.get(key, {})


## 一家商店的定义（shops.json 里的一项，V3-05）。key 不存在返回 {}，不报错
func get_shop(shop_type: String) -> Dictionary:
	return shops.get(shop_type, {})


## 一张技能卡的定义（skill_upgrades.json 里的一项，V3-06）。key 不存在返回 {}，不报错
func get_skill_upgrade(key: String) -> Dictionary:
	return skill_upgrades.get(key, {})


## 一项队友科技的定义（ally_techs.json 里的一项，V3-08）。key 不存在返回 {}，不报错
func get_ally_tech(key: String) -> Dictionary:
	return ally_techs.get(key, {})


## 一个英雄在养成里的定义（价钱、介绍）。key 不存在返回 {}
func get_hero_meta(hero_key: String) -> Dictionary:
	var data: Dictionary = meta_heroes.get(hero_key, {})
	if data.is_empty():
		push_error("DataRegistry: 未知的英雄 key: %s" % hero_key)
	return data


## 把 meta.json 的列表整理成 key -> 定义。天赋树展开成一格一格的平表：
## 每个格子的原字典里补上 tree（树的 key）和 row（第几行），价钱不抄进来——
## talent_node_price 按行现算，调数值页面改了价钱才不用重新读表
func _index_meta() -> void:
	var trees = meta.get("talent_trees", {})
	talent_trees = trees if trees is Dictionary else {}
	talent_nodes = {}
	for tree in talent_trees.get("trees", []):
		if not tree is Dictionary:
			continue
		var tree_key := String(tree.get("key", ""))
		var rows: Array = tree.get("rows", []) if tree.get("rows", []) is Array else []
		var nodes: Array = tree.get("nodes", []) if tree.get("nodes", []) is Array else []
		var cursor := 0
		for row in rows.size():
			var count := int(rows[row]) if _is_number(rows[row]) else 0
			for i in count:
				if cursor >= nodes.size():
					break
				var node = nodes[cursor]
				cursor += 1
				if not node is Dictionary or not (node.get("key") is String) or String(node["key"]).is_empty():
					continue
				if talent_nodes.has(String(node["key"])):
					continue
				node["tree"] = tree_key
				node["row"] = row
				talent_nodes[String(node["key"])] = node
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
