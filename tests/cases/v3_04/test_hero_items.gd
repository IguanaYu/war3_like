extends "res://tests/support/test_case.gd"
## V3-04（第一块）验收：局内装备的数据表和调数值路径。
##   数据：equipment.json 13 件、装载无错误、validate_equipment_table 对改坏的字典逐条点名；
##   改了数据落到数据表：equipment.items.ring.hp 和掉落规则（equipment_rules）。
## 物品栏、掉落、界面在后面的块里，这里只管数据。

var _tuning
var _registry


func setup() -> void:
	World.reset()
	tree.paused = false
	_tuning = tree.root.get_node("Tuning")
	_registry = tree.root.get_node("DataRegistry")


func teardown() -> void:
	super.teardown()
	# 改过的都是 DataRegistry 里正在用的字典：恢复默认，再重读一遍底表才是干净的
	_tuning.reset_all()
	_registry.reload_all()


func _has_line(problems, fragment: String) -> bool:
	for line in problems:
		if String(line).contains(fragment):
			return true
	return false


## 整份装备表（内容同 equipment.json 解析出来的样子），给"正常数据查不出问题"用
func _equipment_doc() -> Dictionary:
	var items: Array = []
	for key in DataRegistry.equipment:
		items.append((DataRegistry.equipment[key] as Dictionary).duplicate(true))
	var doc: Dictionary = DataRegistry.equipment_rules.duplicate(true)
	doc["items"] = items
	return doc


## 把某一件装备改坏（duplicate(true) 复制一份再改，不动 DataRegistry 里的真数据）
func _tweaked_item(key: String, tweak: Callable) -> Dictionary:
	var doc := _equipment_doc()
	for item in doc["items"]:
		if String(item["key"]) == key:
			tweak.call(item)
	return doc


func _bad_skill_mod(item: Dictionary) -> void:
	var mods: Dictionary = item["skill_mods"]["water_elemental"]
	mods["summon_hp_mults"] = mods["summon_hp_mult"]
	mods.erase("summon_hp_mult")


func test_equipment_data_and_validation() -> void:
	eq(DataRegistry.equipment.size(), 13, "13 件局内装备")
	eq(DataRegistry.load_errors.size(), 0, "数据表都能读、检查全过")
	eq(Array(DataRegistry.validate_equipment_table(_equipment_doc())), [], "正常数据查不出问题")
	# tier 写成不认识的
	var problems: Array = DataRegistry.validate_equipment_table(
		_tweaked_item("ring", func(d: Dictionary) -> void: d["tier"] = "epic"))
	ok(problems.size() >= 1, "tier 写错查出来了")
	ok(_has_line(problems, "ring") and _has_line(problems, "tier"), "点名装备和字段：%s" % str(problems))
	# stats 只有俩数
	problems = DataRegistry.validate_equipment_table(
		_tweaked_item("ring", func(d: Dictionary) -> void: d["stats"] = [6.0, 0.0]))
	ok(problems.size() >= 1, "stats 缺一项查出来了")
	ok(_has_line(problems, "ring") and _has_line(problems, "stats"), "点名装备和 stats：%s" % str(problems))
	# hero 写了不存在的英雄
	problems = DataRegistry.validate_equipment_table(
		_tweaked_item("thunder_amulet", func(d: Dictionary) -> void: d["hero"] = "hu_paladin"))
	ok(problems.size() >= 1, "不存在的英雄查出来了")
	ok(_has_line(problems, "thunder_amulet") and _has_line(problems, "hu_paladin"), "点名装备和英雄：%s" % str(problems))
	# skill_mods 里项目名拼错
	problems = DataRegistry.validate_equipment_table(_tweaked_item("summon_amulet", _bad_skill_mod))
	ok(problems.size() >= 1, "skill_mods 项目名拼错查出来了")
	ok(_has_line(problems, "summon_amulet") and _has_line(problems, "summon_hp_mults"), "点名装备和项目：%s" % str(problems))
	# 多了一个不认识的字段
	problems = DataRegistry.validate_equipment_table(
		_tweaked_item("amulet", func(d: Dictionary) -> void: d["crit_chance"] = 0.5))
	ok(problems.size() >= 1, "不认识的效果字段查出来了")
	ok(_has_line(problems, "amulet") and _has_line(problems, "crit_chance"), "点名装备和字段：%s" % str(problems))


func test_equipment_tuning_paths_reach_data() -> void:
	# 装备：each 展开的每一件，落到 DataRegistry.equipment。
	# items 是数组，目录里登记的写法带方括号（同 meta.items[ring].hp），set_value 只认登记过的路径
	ok(_tuning.has_path("equipment.items[ring].hp"), "目录里登记过：装备的每个数")
	near(float(DataRegistry.equipment["ring"]["hp"]), 150.0, 0.001, "默认血上限 150")
	var result: Dictionary = _tuning.set_value("equipment.items[ring].hp", 300.0, false)
	ok(bool(result.get("ok", false)), "改 ring 的血上限：%s" % str(result.get("error", "")))
	near(float(DataRegistry.equipment["ring"]["hp"]), 300.0, 0.001, "落到 DataRegistry.equipment")
	ok(_tuning.is_changed("equipment.items[ring].hp"), "算作改过")
	_tuning.reset_value("equipment.items[ring].hp", false)
	near(float(DataRegistry.equipment["ring"]["hp"]), 150.0, 0.001, "恢复默认回到 150")
	# "掉落规则"小节：items 以外的部分，落到 equipment_rules
	ok(_tuning.has_path("equipment.overflow_gold"), "目录里登记过：掉落规则")
	ok(bool(_tuning.set_value("equipment.overflow_gold", 55.0, false)["ok"]), "改溢出换成的金币")
	near(float(DataRegistry.equipment_rules["overflow_gold"]), 55.0, 0.001, "落到 equipment_rules")
	_tuning.reset_value("equipment.overflow_gold", false)
	near(float(DataRegistry.equipment_rules["overflow_gold"]), 40.0, 0.001, "恢复默认回到 40")
	# 技能倍率和掉落权重是两层字典通配，也要展开出来
	ok(_tuning.has_path("equipment.items[summon_amulet].skill_mods.water_elemental.summon_hp_mult"), "技能倍率登记过")
	ok(_tuning.has_path("equipment.drop_weights.heavy.school"), "掉落权重登记过")
