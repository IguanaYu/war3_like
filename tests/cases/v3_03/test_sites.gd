extends "res://tests/support/test_case.gd"
## V3-03 第 1、2 小块（数据、数据检查、搭建、本局种子）：据点的固定数据（V4-03 起 6 / 16 / 16 个）、
## 营地表的检查、三关搭建的逐个实例、分矿金矿与友军预留地、同一个种子搭出同一个布局、
## 四种配置出错的点名报错、调数值目录。
## 营地脚本的改写、查看卡和界面是下一小块，这里不测。

const LevelBuilder := preload("res://scripts/systems/level_builder.gd")
const ResourceScript := preload("res://scripts/buildings/resource_node.gd")
const EnemyWaveController := preload("res://scripts/ai/enemy_wave_controller.gd")

## 三关布局：实例 ID、营地 key、坐标、档位、类型（搭建逐个核对用）。
## V4-03 起地图长宽各翻倍，营地排在左半边的四列网格上：教学关 6 个、标准关和 Boss 关各 16 个，
## 普通营地按离友军大厅远近分档（近轻远重，Boss 关比标准关重一档）。
## 原来的 3 个教学关 ID、8 个标准关 ID 都留着（位置变了），新营地按方位起名；
## 位置和 data/levels.json 一致（规格 03_地图放大.md 第 3 节）
const TUTORIAL_CAMPS := [
	{"id": "tutorial_ogres", "key": "camp_normal_heavy", "pos": Vector2(500, 520), "tier": "heavy", "type": "normal"},
	{"id": "tutorial_west", "key": "camp_normal_medium", "pos": Vector2(330, 1250), "tier": "medium", "type": "normal"},
	{"id": "tutorial_shop", "key": "camp_shop_medium", "pos": Vector2(960, 1240), "tier": "medium", "type": "hero_shop"},
	{"id": "tutorial_road", "key": "camp_normal_light", "pos": Vector2(1290, 2650), "tier": "light", "type": "normal"},
	{"id": "tutorial_south", "key": "camp_normal_medium", "pos": Vector2(1150, 3400), "tier": "medium", "type": "normal"},
	{"id": "tutorial_scouts", "key": "camp_normal_light", "pos": Vector2(520, 3350), "tier": "light", "type": "normal"},
]
const STANDARD_CAMPS := [
	{"id": "std_north_west", "key": "camp_normal_medium", "pos": Vector2(500, 520), "tier": "medium", "type": "normal"},
	{"id": "std_north_far", "key": "camp_normal_medium", "pos": Vector2(1150, 480), "tier": "medium", "type": "normal"},
	{"id": "std_corner", "key": "camp_normal_heavy", "pos": Vector2(1750, 480), "tier": "heavy", "type": "normal"},
	{"id": "std_lab", "key": "camp_lab_heavy", "pos": Vector2(2300, 700), "tier": "heavy", "type": "lab"},
	{"id": "std_west", "key": "camp_normal_light", "pos": Vector2(330, 1250), "tier": "light", "type": "normal"},
	{"id": "std_shop", "key": "camp_shop_medium", "pos": Vector2(960, 1240), "tier": "medium", "type": "hero_shop"},
	{"id": "std_north", "key": "camp_normal_medium", "pos": Vector2(1750, 1250), "tier": "medium", "type": "normal"},
	{"id": "std_north_east", "key": "camp_normal_heavy", "pos": Vector2(2300, 1300), "tier": "heavy", "type": "normal"},
	{"id": "std_mine", "key": "camp_mine_medium", "pos": Vector2(848, 2640), "tier": "medium", "type": "mine"},
	{"id": "std_merc", "key": "camp_mercenary_medium", "pos": Vector2(1290, 2650), "tier": "medium", "type": "mercenary"},
	{"id": "std_east", "key": "camp_normal_light", "pos": Vector2(1720, 2660), "tier": "light", "type": "normal"},
	{"id": "std_east_far", "key": "camp_normal_medium", "pos": Vector2(2260, 2640), "tier": "medium", "type": "normal"},
	{"id": "std_near", "key": "camp_normal_light", "pos": Vector2(520, 3350), "tier": "light", "type": "normal"},
	{"id": "std_south", "key": "camp_normal_light", "pos": Vector2(1150, 3400), "tier": "light", "type": "normal"},
	{"id": "std_south_far", "key": "camp_normal_medium", "pos": Vector2(1750, 3400), "tier": "medium", "type": "normal"},
	{"id": "std_south_east", "key": "camp_normal_heavy", "pos": Vector2(2300, 3350), "tier": "heavy", "type": "normal"},
]
const BOSS_CAMPS := [
	{"id": "boss_north_west", "key": "camp_normal_medium", "pos": Vector2(500, 520), "tier": "medium", "type": "normal"},
	{"id": "boss_north_far", "key": "camp_normal_heavy", "pos": Vector2(1150, 480), "tier": "heavy", "type": "normal"},
	{"id": "boss_corner", "key": "camp_normal_heavy", "pos": Vector2(1750, 480), "tier": "heavy", "type": "normal"},
	{"id": "boss_lab", "key": "camp_lab_heavy", "pos": Vector2(2300, 700), "tier": "heavy", "type": "lab"},
	{"id": "boss_west", "key": "camp_normal_light", "pos": Vector2(330, 1250), "tier": "light", "type": "normal"},
	{"id": "boss_shop", "key": "camp_shop_heavy", "pos": Vector2(960, 1240), "tier": "heavy", "type": "hero_shop"},
	{"id": "boss_north", "key": "camp_normal_medium", "pos": Vector2(1750, 1250), "tier": "medium", "type": "normal"},
	{"id": "boss_north_east", "key": "camp_normal_heavy", "pos": Vector2(2300, 1300), "tier": "heavy", "type": "normal"},
	{"id": "boss_mine", "key": "camp_mine_medium", "pos": Vector2(848, 2640), "tier": "medium", "type": "mine"},
	{"id": "boss_merc", "key": "camp_mercenary_medium", "pos": Vector2(1290, 2650), "tier": "medium", "type": "mercenary"},
	{"id": "boss_east", "key": "camp_normal_medium", "pos": Vector2(1720, 2660), "tier": "medium", "type": "normal"},
	{"id": "boss_east_far", "key": "camp_normal_heavy", "pos": Vector2(2260, 2640), "tier": "heavy", "type": "normal"},
	{"id": "boss_near", "key": "camp_normal_light", "pos": Vector2(520, 3350), "tier": "light", "type": "normal"},
	{"id": "boss_south", "key": "camp_normal_medium", "pos": Vector2(1150, 3400), "tier": "medium", "type": "normal"},
	{"id": "boss_south_far", "key": "camp_normal_medium", "pos": Vector2(1750, 3400), "tier": "medium", "type": "normal"},
	{"id": "boss_south_east", "key": "camp_normal_heavy", "pos": Vector2(2300, 3350), "tier": "heavy", "type": "normal"},
]
## 三关的友军建筑预留地和分矿金矿（规格 2.2、总览第 7 节：预留地三关相同；V4-03 起整体下移 28 格）
const SLOTS := [Rect2i(14, 72, 2, 2), Rect2i(14, 76, 2, 2), Rect2i(14, 68, 2, 2),
	Rect2i(4, 76, 2, 2), Rect2i(8, 78, 2, 2), Rect2i(17, 72, 2, 2)]

const BAD_LEVEL_NAMES := ["v3_bad_mirror", "v3_bad_key", "v3_bad_mine", "v3_bad_minerect"]


func setup() -> void:
	World.reset()
	World.rng.seed = 311


func teardown() -> void:
	super.teardown()
	for key in BAD_LEVEL_NAMES:
		DataRegistry.levels.erase(key)
	World.reset()


# ---------------------------------------------------------------------------
# 数据
# ---------------------------------------------------------------------------

func test_camp_data() -> void:
	eq(DataRegistry.camp_keys(), ["camp_lab_heavy", "camp_mercenary_medium", "camp_mine_medium",
		"camp_normal_heavy", "camp_normal_light", "camp_normal_medium", "camp_shop_heavy", "camp_shop_medium"],
		"八个据点，按字母排")
	var types := {"normal": 0, "hero_shop": 0, "mercenary": 0, "lab": 0, "mine": 0}
	var tiers := {"light": 0, "medium": 0, "heavy": 0}
	for key in DataRegistry.camp_keys():
		var camp: Dictionary = DataRegistry.get_camp(key)
		var camp_type := String(camp.get("type", ""))
		var tier := String(camp.get("tier", ""))
		ok(types.has(camp_type), "%s 的 type 合法：%s" % [key, camp_type])
		ok(tiers.has(tier), "%s 的 tier 合法：%s" % [key, tier])
		if types.has(camp_type):
			types[camp_type] = int(types[camp_type]) + 1
		if tiers.has(tier):
			tiers[tier] = int(tiers[tier]) + 1
	eq(int(types["normal"]), 3, "普通营地 3 个")
	eq(int(types["hero_shop"]), 2, "英雄商店 2 档")
	eq(int(types["mine"]), 1, "分矿 1 个")
	eq(int(tiers["light"]), 1, "轻档 1 个")
	eq(int(tiers["medium"]), 4, "中档 4 个")
	eq(int(tiers["heavy"]), 3, "重档 3 个")
	eq(DataRegistry.load_errors.size(), 0, "数据装载没有错误")
	ok(not DataRegistry.units.has("merc_troll"), "巨魔援军不再存在")
	ok(DataRegistry.get_unit("nt_v2_gnoll_scout").kind == "creep", "斥候还是已登记的野怪")


# ---------------------------------------------------------------------------
# 数据检查
# ---------------------------------------------------------------------------

## 复制整个营地表，对其中一个营地做一处修改（改坏数据用）
func _tweaked(key: String, mutate: Callable) -> Dictionary:
	var camps := {}
	for camp_key in DataRegistry.camp_keys():
		camps[camp_key] = (DataRegistry.camps[camp_key] as Dictionary).duplicate(true)
	mutate.call(camps[key])
	return {"camps": camps}


func _has_line(problems, fragment: String) -> bool:
	for line in problems:
		if String(line).contains(fragment):
			return true
	return false


func test_validate_camp_table() -> void:
	eq(Array(DataRegistry.validate_camp_table({"camps": DataRegistry.camps})), [], "正常的营地表查不出问题")
	# type 写成不认识的
	var problems: Array = DataRegistry.validate_camp_table(
		_tweaked("camp_normal_light", func(c: Dictionary) -> void: c["type"] = "shop"))
	ok(problems.size() >= 1, "type 写错查出来了")
	ok(_has_line(problems, "camp_normal_light") and _has_line(problems, "type"), "点名营地和字段：%s" % str(problems))
	# threats 里多了一项不认识的
	problems = DataRegistry.validate_camp_table(
		_tweaked("camp_normal_light", func(c: Dictionary) -> void: (c["threats"] as Array).append("boss")))
	ok(problems.size() >= 1, "threats 里多了 boss 查出来了")
	ok(_has_line(problems, "camp_normal_light") and _has_line(problems, "boss"), "点名 threats 里的坏项：%s" % str(problems))
	# 加回旧写法的 kind
	problems = DataRegistry.validate_camp_table(
		_tweaked("camp_normal_light", func(c: Dictionary) -> void: c["kind"] = "economy"))
	ok(problems.size() >= 1, "旧字段 kind 查出来了")
	ok(_has_line(problems, "camp_normal_light") and _has_line(problems, "kind"), "点名旧字段 kind：%s" % str(problems))
	# guard_offsets 少了一个
	problems = DataRegistry.validate_camp_table(
		_tweaked("camp_shop_medium", func(c: Dictionary) -> void: (c["guard_offsets"] as Array).pop_back()))
	ok(problems.size() >= 1, "guard_offsets 少一个查出来了")
	ok(_has_line(problems, "camp_shop_medium") and _has_line(problems, "guard_offsets"), "点名 guard_offsets：%s" % str(problems))


# ---------------------------------------------------------------------------
# 三关搭建
# ---------------------------------------------------------------------------

func _check_level_layout(level_key: String, expected: Array) -> void:
	var result: Dictionary = LevelBuilder.build_level(level_key, 20261128)
	ok(not result.has("error"), "%s 搭建没有错误：%s" % [level_key, str(result.get("error", ""))])
	eq(result["camps"].size(), expected.size(), "%s 的据点数" % level_key)
	eq(World.camps.size(), expected.size(), "%s 的据点都登记了" % level_key)
	var by_id := {}
	for camp in World.camps:
		by_id[String(camp.camp_instance_id)] = camp
	for entry in expected:
		var camp = by_id.get(String(entry["id"]))
		ok(camp != null and is_instance_valid(camp), "%s 有实例 %s" % [level_key, entry["id"]])
		if camp == null or not is_instance_valid(camp):
			continue
		eq(String(camp.camp_key), String(entry["key"]), "%s 的 %s 用的营地" % [level_key, entry["id"]])
		var pos: Vector2 = entry["pos"]
		near(camp.global_position.x, pos.x, 0.01, "%s 的 %s x 坐标" % [level_key, entry["id"]])
		near(camp.global_position.y, pos.y, 0.01, "%s 的 %s y 坐标" % [level_key, entry["id"]])
		eq(String((camp.data as Dictionary).get("tier", "")), String(entry["tier"]), "%s 的 %s 档位" % [level_key, entry["id"]])
		eq(String((camp.data as Dictionary).get("type", "")), String(entry["type"]), "%s 的 %s 类型" % [level_key, entry["id"]])


func test_build_three_levels() -> void:
	_check_level_layout("tutorial", TUTORIAL_CAMPS)
	World.reset()
	_check_level_layout("standard", STANDARD_CAMPS)
	World.reset()
	_check_level_layout("boss", BOSS_CAMPS)
	World.reset()
	# 本局种子：不传是 20261128，传进去的原样带回
	var result: Dictionary = LevelBuilder.build_level("tutorial")
	eq(int(result.get("round_seed", -1)), 20261128, "不传种子时是默认的 20261128")
	World.reset()
	result = LevelBuilder.build_level("standard", 777)
	eq(int(result.get("round_seed", -1)), 777, "传进去的种子原样带回")
	World.reset()


# ---------------------------------------------------------------------------
# 营地圈不重叠
# ---------------------------------------------------------------------------

## 2026-12-07 用户要求：基地旁的营地要离分矿营地远一点。现在的规矩：任何两个营地圈不重叠，
## 教学关两处之间至少留 16 像素，标准和 Boss 关营地多、圈大，至少留 64 像素；
## 基地旁那一处（*_near）离分矿营地的圈至少 80 像素；英雄出生点、友军集结点都在所有营地圈外面
func test_camp_circles_do_not_overlap() -> void:
	for level_key in ["tutorial", "standard", "boss"]:
		var result: Dictionary = LevelBuilder.build_level(level_key)
		var camps: Array = World.camps
		ok(camps.size() >= 3, "%s 有营地" % level_key)
		var min_gap := 16.0 if level_key == "tutorial" else 64.0
		for i in camps.size():
			for j in range(i + 1, camps.size()):
				var pair_gap: float = camps[i].global_position.distance_to(camps[j].global_position) \
					- camps[i].arena_radius - camps[j].arena_radius
				ok(pair_gap >= min_gap, "%s：%s 和 %s 的圈之间留 %.0f 像素（至少 %.0f）" % [
					level_key, camps[i].name_cn, camps[j].name_cn, pair_gap, min_gap])
		var by_id := {}
		for camp in camps:
			by_id[String(camp.camp_instance_id)] = camp
		if level_key != "tutorial":
			var prefix := "std" if level_key == "standard" else "boss"
			var near_camp = by_id[prefix + "_near"]
			var mine_camp = by_id[prefix + "_mine"]
			ok(near_camp != null and mine_camp != null, "%s 有基地旁的营地和分矿营地" % level_key)
			if near_camp != null and mine_camp != null:
				var mine_gap: float = near_camp.global_position.distance_to(mine_camp.global_position) \
					- near_camp.arena_radius - mine_camp.arena_radius
				ok(mine_gap >= 80.0, "%s：基地旁的营地离分矿营地的圈 %.0f 像素（至少 80）" % [level_key, mine_gap])
		# 英雄出生点、友军集结点都在所有营地圈外面
		var marks: Array = [[result["hero_spawn"], 96.0, "英雄出生点"]]
		var army = (result["ally"] as Dictionary).get("army")
		if army != null:
			marks.append([army.rally_point, 64.0, "友军集结点"])
		for mark in marks:
			for camp in camps:
				var clearance: float = (mark[0] as Vector2).distance_to(camp.global_position) - camp.arena_radius
				ok(clearance >= float(mark[1]), "%s：%s 离 %s 的圈 %.0f 像素（至少 %.0f）" % [
					level_key, mark[2], camp.name_cn, clearance, mark[1]])
		World.reset()


# ---------------------------------------------------------------------------
# 分矿金矿
# ---------------------------------------------------------------------------

func test_extra_gold_mines_and_paths() -> void:
	for level_key in ["standard", "boss"]:
		var result: Dictionary = LevelBuilder.build_level(level_key)
		var gold_mines := 0
		var extra_found := false
		for node in World.resource_nodes:
			if is_instance_valid(node) and node.kind == ResourceScript.Kind.GOLD:
				gold_mines += 1
				if node.cells == Rect2i(25, 81, 3, 3):
					extra_found = true
		eq(gold_mines, 3, "%s 有三座金矿（双方开局 + 分矿）" % level_key)
		ok(extra_found, "%s 的分矿金矿在 [25,81,3,3]" % level_key)
		# "废弃金矿"据点的中心正好是金矿中心 (848, 2640)
		var mine_camp = null
		for camp in World.camps:
			if String(camp.camp_key) == "camp_mine_medium":
				mine_camp = camp
		ok(mine_camp != null and is_instance_valid(mine_camp), "%s 有废弃金矿据点" % level_key)
		if mine_camp != null and is_instance_valid(mine_camp):
			near(mine_camp.global_position.x, 848.0, 0.01, "%s 废弃金矿据点 x" % level_key)
			near(mine_camp.global_position.y, 2640.0, 0.01, "%s 废弃金矿据点 y" % level_key)
		# 分矿大厅要建的地 [30,81,4,4]，四周留 2 格也都是空的
		ok(PathGrid.is_rect_free(Rect2i(30, 81, 4, 4), 2), "%s 分矿大厅的地四周留 2 格是空的" % level_key)
		# 友军主堡门口和英雄出生点都走得到分矿
		var hall = result["ally"]["hall"]
		ok(EnemyWaveController.strict_path(hall.approach_point(Vector2(976, 2544), 22.0), Vector2(976, 2544)),
			"%s 友军主堡门口有严格路径到分矿旁边" % level_key)
		ok(EnemyWaveController.strict_path(result["hero_spawn"], Vector2(700, 2640)),
			"%s 英雄出生点有严格路径到分矿旁边" % level_key)
		World.reset()


# ---------------------------------------------------------------------------
# 预留地
# ---------------------------------------------------------------------------

func test_blueprint_slots() -> void:
	# 三关都是 6 块，和规格 2.2 一字不差（总览第 7 节：预留地三关相同；V4-03 起整体下移 28 格）
	for level_key in ["tutorial", "standard", "boss"]:
		var result: Dictionary = LevelBuilder.build_level(level_key)
		var slots: Array = result.get("ally_blueprint_slots", [])
		eq(slots.size(), SLOTS.size(), "%s 有 6 块预留地" % level_key)
		for i in mini(slots.size(), SLOTS.size()):
			eq(slots[i], SLOTS[i], "%s 预留地 %d 和 2.2 一致" % [level_key, i])
		World.reset()


# ---------------------------------------------------------------------------
# 同一个种子
# ---------------------------------------------------------------------------

## 搭一关，把每个据点的 ID、位置、守卫种类和站位抄成可比较的数组
func _layout_snapshot(level_key: String) -> Array:
	LevelBuilder.build_level(level_key, 4242)
	var snapshot: Array = []
	for camp in World.camps:
		var entry := {
			"id": String(camp.camp_instance_id),
			"pos": camp.global_position,
			"guards": [],
		}
		for g in camp.guards:
			(entry["guards"] as Array).append([String(g.stats.key), g.camp_guard_slot_pos])
		snapshot.append(entry)
	World.reset()
	return snapshot


func test_same_seed_same_layout() -> void:
	for level_key in ["tutorial", "standard", "boss"]:
		var first: Array = _layout_snapshot(level_key)
		var second: Array = _layout_snapshot(level_key)
		eq(second, first, "%s 同一个种子搭两次，ID、位置、守卫和站位完全一样" % level_key)


# ---------------------------------------------------------------------------
# 配置出错
# ---------------------------------------------------------------------------

## 把改坏的关卡定义塞进 DataRegistry.levels，搭一次，返回 {"error", "World.camps 空"} 是否符合
func _build_bad_level(name: String, level: Dictionary, expect_fragment: String) -> void:
	DataRegistry.levels[name] = level
	var result: Dictionary = LevelBuilder.build_level(name)
	var error := String(result.get("error", ""))
	ok(result.has("error"), "%s 搭建返回错误：%s" % [name, error])
	ok(error.contains("关卡"), "%s 的报错里带关卡名：%s" % [name, error])
	ok(error.contains(expect_fragment), "%s 的报错点明了问题：%s" % [name, error])
	eq(World.camps.size(), 0, "%s 出错时没有营地" % name)


func test_config_errors() -> void:
	var base: Dictionary = DataRegistry.get_level("standard")
	# camp_layout 写成 legacy_mirror（现在是非法值）
	_build_bad_level("v3_bad_mirror", _with(base, "camp_layout", "legacy_mirror"), "explicit")
	# 未知的营地 key
	var bad_key: Dictionary = base.duplicate(true)
	(bad_key["camps"] as Array)[0]["key"] = "no_such_camp"
	_build_bad_level("v3_bad_key", bad_key, "未知营地 key")
	# type 是 mine 但中心不在金矿上：把废弃金矿挪到 std_west 的位置（那里没有金矿）
	var bad_mine: Dictionary = base.duplicate(true)
	(bad_mine["camps"] as Array)[8]["pos"] = [330, 1250]
	_build_bad_level("v3_bad_mine", bad_mine, "金矿")
	# extra_gold_mines 压到友军主堡（主堡在 [8,72,4,4]）
	var bad_rect: Dictionary = _with(base, "extra_gold_mines", [[8, 72, 2, 2]])
	_build_bad_level("v3_bad_minerect", bad_rect, "分矿金矿")


## 复制关卡定义，改一个顶层字段的值
func _with(level: Dictionary, field: String, value) -> Dictionary:
	var copy: Dictionary = level.duplicate(true)
	copy[field] = value
	return copy


# ---------------------------------------------------------------------------
# 调数值目录
# ---------------------------------------------------------------------------

func test_tuning_catalog() -> void:
	ok(Tuning.has_path("camps.camps.camp_normal_heavy.elite_action.damage"), "践踏参数登记在目录里")
	ok(Tuning.has_path("camps.camps.camp_normal_light.xp"), "清营经验登记在目录里")
	ok(Tuning.has_path("camps.camps.camp_mine_medium.guards[nt_gnoll].count"), "守卫数量登记在目录里")
	ok(not Tuning.has_path("camps.camps.camp_normal_heavy.reward.gold"), "奖励金币不再是可调项")
	ok(not Tuning.has_path("camps.camps.camp_shop_medium.reward.lumber"), "奖励木材不再是可调项")
	ok(not Tuning.has_path("camps.camps.camp_normal_heavy.reward.hero_stats"), "英雄三围奖励不再是可调项")
	ok(not Tuning.has_path("camps.units.merc_troll.hp"), "巨魔援军的数值不再是可调项")
	var effect := ""
	for entry in Tuning.entries():
		if String(entry["path"]) == "camps.camps.camp_normal_heavy.elite_action.damage":
			effect = String(entry["effect"])
	eq(effect, "restart", "践踏标的是重开本局生效")
