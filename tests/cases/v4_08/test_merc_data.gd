extends "res://tests/support/test_case.gd"
## V4-08 验收 A1、A2：数据、校验、调数值和纯抽取函数。规格：docs/plans/v4/08_雇佣兵刷新.md 第 2、3 节。
## A1：默认表装载无错；8 种候选和 4 名新友军的固定数值；改坏 key/野怪/工人/英雄/占人口/价格/数量/
##     间隔/候选数都逐项报错；调数值目录没有旧三套价、8 个单价立刻生效、间隔和上限重开生效。
## A2：三级候选准确为 3、6、8 种；固定种子抽多批每批两种、每种 1 到 3 名；样本覆盖全部兵种、
##     组合和数量；重跑一致，抽取前后不动 World.rng 的状态。

const ShopsScript := preload("res://scripts/systems/shops.gd")

const MAP := Rect2(0, 0, 2400, 1600)
const TEST_SAVE := "user://test_v4_08_data_save.json"


class FakeWallet extends Node:
	var gold: int = 1000


class FakeGame extends Node:
	var ally: PlayerState = null
	var hero = null
	var wallet: Node = null
	var ally_techs: Node = null
	var round_seed: int = 20270102

	func ally_player():
		return ally

	func shop_price_mult() -> float:
		return 1.0


var _tuning
var _registry
var _save_path := ""
var _roots_before := 0
var _open: Array = []
var _shops = null
var _fake: Node = null


func setup() -> void:
	World.reset()
	GameClock.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 71
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	_tuning = tree.root.get_node("Tuning")
	_registry = tree.root.get_node("DataRegistry")
	_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()
	_roots_before = tree.root.get_child_count()


func teardown() -> void:
	super.teardown()
	_close_shops()
	for node in _open:
		if node != null and is_instance_valid(node):
			node.free()
	_open.clear()
	tree.paused = false
	_tuning.reset_all()
	_registry.reload_all()
	World.reset()
	GameClock.reset()
	SaveData.file_path = _save_path
	SaveData.load_data()
	eq(tree.root.get_child_count(), _roots_before, "场景树根节点数量回到测试前")


func _close_shops() -> void:
	if _shops != null and is_instance_valid(_shops):
		_shops.free()
	_shops = null
	if _fake != null and is_instance_valid(_fake):
		_fake.free()
	_fake = null


func _stub_game(seed_value: int = 20270102) -> FakeGame:
	var fake := FakeGame.new()
	var ally := World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	fake.ally = ally
	var wallet := FakeWallet.new()
	wallet.gold = 1000
	_open.append(wallet)
	fake.wallet = wallet
	fake.round_seed = seed_value
	return fake


func _has_line(problems, fragment: String) -> bool:
	for line in problems:
		if String(line).contains(fragment):
			return true
	return false


## A1：默认表和校验
func test_data_and_validation() -> void:
	eq(DataRegistry.load_errors.size(), 0, "默认数据装载没有错误")
	var merc: Dictionary = DataRegistry.get_shop("mercenary")
	eq(String(merc.get("camp_type", "")), "mercenary", "雇佣兵对 mercenary 类型的营地")
	eq(int(merc.get("refresh_seconds", 0)), 120, "换批间隔 120 秒")
	eq(int(merc.get("kinds_per_batch", 0)), 2, "每批 2 种兵")
	eq(int(merc.get("min_count", 0)), 1, "每种最少 1 名")
	eq(int(merc.get("max_count", 0)), 3, "每种最多 3 名")
	ok(not merc.has("sets"), "旧的 sets 已经删掉")
	var pool: Array = merc.get("pool", [])
	eq(pool.size(), 8, "候选 8 种兵")
	var expected := {
		"kobold": ["狗头人", "ally_kobold", 1, 20],
		"footman": ["步兵", "ally_reinf_footman", 1, 35],
		"rifleman": ["火枪手", "ally_reinf_rifleman", 1, 70],
		"priest": ["牧师", "ally_reinf_priest", 2, 75],
		"gnoll_warden": ["豺狼人卫兵", "ally_merc_gnoll_warden", 2, 85],
		"knight": ["骑士", "ally_merc_knight", 2, 110],
		"ogre": ["食人魔", "ally_merc_ogre", 3, 130],
		"golem": ["石头人", "ally_merc_golem", 3, 160],
	}
	for entry in pool:
		var key := String((entry as Dictionary).get("key", ""))
		ok(expected.has(key), "候选 key 是名单里的：%s" % key)
		if not expected.has(key):
			continue
		var row: Array = expected[key]
		eq(String(entry.get("name_cn", "")), row[0], "%s 的名字" % key)
		eq(String(entry.get("unit_key", "")), row[1], "%s 的 unit_key" % key)
		eq(int(entry.get("min_level", 0)), row[2], "%s 的最低威名" % key)
		eq(int(entry.get("price", 0)), row[3], "%s 的单价" % key)
		ok(not String(entry.get("desc", "")).is_empty(), "%s 有一句简介" % key)
	# 四种新友军：数值、类型、贴图
	var new_units := {
		"ally_merc_gnoll_warden": {"name": "豺狼人卫兵", "hp": 700, "armor": 2.0, "dmg": [16.0, 20.0], "cd": 1.6, "speed": 176.0, "radius": 12.0, "scale": 0.13, "tint": "#D9B579", "sprite": "res://assets/sprites/units/or_grunt.png"},
		"ally_merc_knight": {"name": "骑士", "hp": 800, "armor": 4.0, "dmg": [20.0, 24.0], "cd": 1.4, "speed": 235.0, "radius": 13.0, "scale": 0.15, "tint": "#BFD9FF", "sprite": "res://assets/sprites/units/hu_footman.png"},
		"ally_merc_ogre": {"name": "食人魔", "hp": 900, "armor": 2.0, "dmg": [22.0, 28.0], "cd": 1.7, "speed": 160.0, "radius": 14.0, "scale": 0.17, "tint": "#E0B184", "sprite": "res://assets/sprites/units/or_grunt.png"},
		"ally_merc_golem": {"name": "石头人", "hp": 1200, "armor": 6.0, "dmg": [24.0, 30.0], "cd": 2.0, "speed": 135.0, "radius": 16.0, "scale": 0.19, "tint": "#99A9BE", "sprite": "res://assets/sprites/units/or_grunt.png"},
	}
	for key in new_units:
		var want: Dictionary = new_units[key]
		var stats: UnitStats = DataRegistry.units.get(key)
		ok(stats != null, "新友军 %s 已登记" % key)
		if stats == null:
			continue
		eq(stats.name_cn, want["name"], "%s 的名字" % key)
		eq(stats.kind, "unit", "%s 是 unit" % key)
		eq(stats.faction, "human", "%s 是 human" % key)
		eq(stats.food, 0, "%s 不占人口" % key)
		eq(stats.level, 1, "%s 是 1 级" % key)
		ok(stats.can_fight, "%s 能战斗" % key)
		eq(stats.armor_type, "heavy", "%s 重甲" % key)
		eq(stats.attack_type, "normal", "%s 普通攻击" % key)
		eq(stats.hp, int(want["hp"]), "%s 的血量" % key)
		eq(stats.armor, float(want["armor"]), "%s 的护甲" % key)
		eq(stats.damage_min, float(want["dmg"][0]), "%s 的最小伤害" % key)
		eq(stats.damage_max, float(want["dmg"][1]), "%s 的最大伤害" % key)
		eq(stats.attack_cooldown, float(want["cd"]), "%s 的攻击间隔" % key)
		eq(stats.move_speed_px, float(want["speed"]), "%s 的移速" % key)
		eq(stats.radius, float(want["radius"]), "%s 的半径" % key)
		eq(stats.attack_range_px, 44.0, "%s 的射程 44" % key)
		eq(stats.sprite, want["sprite"], "%s 的贴图" % key)
		eq(stats.sprite_scale, float(want["scale"]), "%s 的贴图缩放" % key)
		eq(stats.tint, Color(String(want["tint"])), "%s 的染色" % key)
		eq(stats.requires_buildings.size(), 0, "%s 没有前置建筑" % key)
		eq(stats.abilities.size(), 0, "%s 没有技能" % key)
		eq(stats.gold, 0, "%s 不标训练金" % key)
		eq(stats.lumber, 0, "%s 不标训练木" % key)
		eq(stats.build_time, 0.0, "%s 不标训练时间" % key)
		ok(ResourceLoader.exists(stats.sprite), "%s 的贴图文件在" % key)
	# 改坏各项：逐项点名
	var bad: Dictionary = DataRegistry.shops.duplicate(true)
	(bad["mercenary"]["pool"] as Array)[1]["key"] = (bad["mercenary"]["pool"] as Array)[0]["key"]
	ok(_has_line(DataRegistry.validate_shop_table(bad), "重复"), "重复的商品 key 被点名")
	bad = DataRegistry.shops.duplicate(true)
	(bad["mercenary"]["pool"] as Array)[1]["unit_key"] = (bad["mercenary"]["pool"] as Array)[0]["unit_key"]
	ok(_has_line(DataRegistry.validate_shop_table(bad), "unit_key 重复了"), "重复的 unit_key 被点名")
	for bad_unit in ["nt_ogre", "hu_peasant", "hu_archmage", "hu_footman", "or_grunt"]:
		bad = DataRegistry.shops.duplicate(true)
		(bad["mercenary"]["pool"] as Array)[0]["unit_key"] = bad_unit
		var probs: PackedStringArray = DataRegistry.validate_shop_table(bad)
		ok(_has_line(probs, bad_unit) and _has_line(probs, "不是允许的友军来源"), "拒绝 %s：%s" % [bad_unit, str(probs)])
	for bad_price in [-1, 1.5, "abc"]:
		bad = DataRegistry.shops.duplicate(true)
		(bad["mercenary"]["pool"] as Array)[0]["price"] = bad_price
		ok(_has_line(DataRegistry.validate_shop_table(bad), "price 必须是非负整数"), "拒绝价格 %s" % str(bad_price))
	for bad_level in [0, 4, 1.5]:
		bad = DataRegistry.shops.duplicate(true)
		(bad["mercenary"]["pool"] as Array)[0]["min_level"] = bad_level
		ok(_has_line(DataRegistry.validate_shop_table(bad), "min_level 必须是 1 到 3"), "拒绝最低威名 %s" % str(bad_level))
	bad = DataRegistry.shops.duplicate(true)
	(bad["mercenary"]["pool"] as Array)[0]["name_cn"] = ""
	ok(_has_line(DataRegistry.validate_shop_table(bad), "name_cn 要 1 到 10 个字"), "拒绝空名字")
	bad = DataRegistry.shops.duplicate(true)
	(bad["mercenary"]["pool"] as Array)[0]["desc"] = "很".repeat(41)
	ok(_has_line(DataRegistry.validate_shop_table(bad), "desc 要 1 到 40 个字"), "拒绝超长说明")
	for bad_refresh in [0, -5, 1.5]:
		bad = DataRegistry.shops.duplicate(true)
		bad["mercenary"]["refresh_seconds"] = bad_refresh
		ok(_has_line(DataRegistry.validate_shop_table(bad), "refresh_seconds 必须是正整数"), "拒绝换批间隔 %s" % str(bad_refresh))
	bad = DataRegistry.shops.duplicate(true)
	bad["mercenary"]["min_count"] = 0
	ok(_has_line(DataRegistry.validate_shop_table(bad), "min_count 必须是正整数"), "拒绝最少 0 名")
	bad = DataRegistry.shops.duplicate(true)
	bad["mercenary"]["max_count"] = 0
	ok(_has_line(DataRegistry.validate_shop_table(bad), "max_count 必须是正整数"), "拒绝最多 0 名")
	bad = DataRegistry.shops.duplicate(true)
	bad["mercenary"]["min_count"] = 4
	ok(_has_line(DataRegistry.validate_shop_table(bad), "min_count 不能大于 max_count"), "拒绝最少大于最多")
	bad = DataRegistry.shops.duplicate(true)
	bad["mercenary"]["kinds_per_batch"] = 4
	ok(_has_line(DataRegistry.validate_shop_table(bad), "1 级只有 3 种候选"), "拒绝每批种数超过 1 级候选")
	bad = DataRegistry.shops.duplicate(true)
	bad["mercenary"]["kinds_per_batch"] = 0
	ok(_has_line(DataRegistry.validate_shop_table(bad), "kinds_per_batch 必须是正整数"), "拒绝每批 0 种")
	# 新增友军的坏数据
	bad = DataRegistry.shops.duplicate(true)
	(bad["mercenary"]["units"]["ally_merc_knight"] as Dictionary)["hp"] = 0
	ok(_has_line(DataRegistry.validate_shop_table(bad), "ally_merc_knight 的 hp 必须是正整数"), "拒绝坏血量")
	bad = DataRegistry.shops.duplicate(true)
	(bad["mercenary"]["units"]["ally_merc_knight"] as Dictionary)["kind"] = "hero"
	ok(_has_line(DataRegistry.validate_shop_table(bad), "ally_merc_knight 的 kind 必须是 unit"), "拒绝把新友军改成英雄")
	bad = DataRegistry.shops.duplicate(true)
	(bad["mercenary"]["units"]["ally_merc_knight"] as Dictionary)["sprite"] = "res://assets/sprites/units/no_such.png"
	ok(_has_line(DataRegistry.validate_shop_table(bad), "贴图不存在"), "拒绝不存在的贴图")
	bad = DataRegistry.shops.duplicate(true)
	(bad["mercenary"]["units"]["ally_merc_knight"] as Dictionary)["key"] = "someone_else"
	ok(_has_line(DataRegistry.validate_shop_table(bad), "key 和它的键不一致"), "拒绝新友军 key 和键不一致")
	bad = DataRegistry.shops.duplicate(true)
	(bad["mercenary"]["units"]["ally_merc_knight"] as Dictionary)["damage_max"] = 1.0
	ok(_has_line(DataRegistry.validate_shop_table(bad), "damage_max 不能小于 damage_min"), "拒绝最大伤害小于最小")


## A1：调数值目录：没有旧三套价、8 个单价立刻生效、间隔和上限开局读一次
func test_tuning_catalog_live_and_restart() -> void:
	var entries: Array = _tuning.entries()
	var old_paths: Array = []
	var price_paths := {}
	var refresh_entry: Dictionary = {}
	var max_entry: Dictionary = {}
	for item in entries:
		var path := String(item.get("path", ""))
		if path.contains("shops.mercenary.sets"):
			old_paths.append(path)
		if path.contains("shops.mercenary.pool[") and path.ends_with("].price"):
			price_paths[path] = item
		if path == "shops.mercenary.refresh_seconds":
			refresh_entry = item
		if path == "shops.mercenary.max_count":
			max_entry = item
	eq(old_paths, [], "调数值目录里没有旧的雇佣兵三套价")
	eq(price_paths.size(), 8, "8 个商品的单价都登记了")
	for entry in DataRegistry.get_shop("mercenary").get("pool", []):
		var key := String((entry as Dictionary).get("key", ""))
		var price_path := "shops.mercenary.pool[%s].price" % key
		ok(_tuning.has_path(price_path), "有 %s 的单价路径" % key)
		var item: Dictionary = price_paths.get(price_path, {})
		eq(String(item.get("effect", "")), "live", "%s 的价钱立刻生效" % key)
		ok(bool(item.get("int", false)), "%s 的价钱是整数" % key)
		eq(int(item.get("min", -1)), 0, "%s 的价钱最小 0" % key)
	ok(not refresh_entry.is_empty(), "换批间隔登记了")
	if not refresh_entry.is_empty():
		eq(String(refresh_entry.get("effect", "")), "restart", "换批间隔重开本局生效")
		eq(int(refresh_entry.get("min", -1)), 10, "换批间隔最小 10 秒")
		eq(int(refresh_entry.get("max", -1)), 600, "换批间隔最大 600 秒")
	ok(not max_entry.is_empty(), "每种最多几名登记了")
	if not max_entry.is_empty():
		eq(String(max_entry.get("effect", "")), "restart", "每种最多几名重开本局生效")
		eq(int(max_entry.get("min", -1)), 1, "每种最多最少 1 名")
		eq(int(max_entry.get("max", -1)), 9, "每种最多最多 9 名")
	# 开局读一次：先把间隔改成 45、上限改成 5，再开商店
	ok(bool(_tuning.set_value("shops.mercenary.refresh_seconds", 45.0, false)["ok"]), "把换批间隔改成 45")
	ok(bool(_tuning.set_value("shops.mercenary.max_count", 5.0, false)["ok"]), "把每种最多改成 5")
	_fake = _stub_game(20270102)
	var camp := World.spawn_camp("camp_mercenary_medium", Vector2(600, 400))
	await frames(2)
	camp.is_captured = true
	camp.captured_by = _fake.ally
	_shops = ShopsScript.new()
	_shops.configure(_fake)
	tree.root.add_child(_fake)
	tree.root.add_child(_shops)
	GameClock.now = 10.0
	var request: Dictionary = _shops.mercenary_request()
	eq(int(request.get("batch", 0)), 1, "首批是第 1 批")
	near(float(request.get("refresh_left", 0.0)), 45.0, 0.01, "首批 45 秒后换批（开局抄下的间隔）")
	var rows: Array = request["rows"]["buy"]
	eq(rows.size(), 2, "首批两行")
	for row in rows:
		ok(int(row["left"]) >= 1 and int(row["left"]) <= 5, "每种数量在 1 到 5 之间")
	# 改价立即生效，不换批、不改余量
	var offer: Dictionary = rows[0]
	var offer_key := String(offer["key"])
	var price_path := "shops.mercenary.pool[%s].price" % offer_key
	var old_price := int(offer["left"])
	ok(bool(_tuning.set_value(price_path, 99.0, false)["ok"]), "把 %s 的单价改成 99" % offer_key)
	var after: Dictionary = _shops.mercenary_request()
	eq(int(after.get("batch", 0)), 1, "改价不换批")
	var new_row: Dictionary = {}
	for row in after["rows"]["buy"]:
		if String(row["key"]) == offer_key:
			new_row = row
	eq(String(new_row.get("price_text", "")), "99 金", "改价后这一行显示新价格 99 金")
	eq(int(new_row.get("left", -1)), int(offer["left"]), "改价不改余量")
	ok(old_price >= 1, "改价前余量正常")
	# 已开着的这一局改间隔/上限不跟着变
	ok(bool(_tuning.set_value("shops.mercenary.refresh_seconds", 30.0, false)["ok"]), "中途把间隔改成 30")
	ok(bool(_tuning.set_value("shops.mercenary.max_count", 2.0, false)["ok"]), "中途把上限改成 2")
	after = _shops.mercenary_request()
	near(float(after.get("refresh_left", 0.0)), 45.0, 0.01, "已开的局仍按 45 秒换批")
	# 重开一局才用新值
	var kept_ally: PlayerState = _fake.ally
	_close_shops()
	GameClock.now = 0.0
	_fake = _stub_game(20270102)
	_fake.ally = kept_ally
	_shops = ShopsScript.new()
	_shops.configure(_fake)
	tree.root.add_child(_fake)
	tree.root.add_child(_shops)
	request = _shops.mercenary_request()
	near(float(request.get("refresh_left", 0.0)), 30.0, 0.01, "重开以后按 30 秒换批")
	for row in request["rows"]["buy"]:
		ok(int(row["left"]) >= 1 and int(row["left"]) <= 2, "重开以后每种最多 2 名")
	_tuning.reset_all()


## A2：三级候选 3、6、8 种；固定种子抽多批可复现、覆盖所有兵种和数量，不动 World.rng
func test_candidates_and_roll() -> void:
	var shops := ShopsScript.new()
	var fake := FakeGame.new()
	fake.round_seed = 20270102
	shops.game = fake
	var level1 := shops._merc_candidates(1)
	var level2 := shops._merc_candidates(2)
	var level3 := shops._merc_candidates(3)
	eq(level1.size(), 3, "1 级候选 3 种")
	eq(level2.size(), 6, "2 级候选 6 种")
	eq(level3.size(), 8, "3 级候选 8 种")
	eq(_keys_of(level1), ["footman", "kobold", "rifleman"], "1 级候选集合准确")
	eq(_keys_of(level2), ["footman", "gnoll_warden", "knight", "kobold", "priest", "rifleman"], "2 级候选集合准确")
	eq(_keys_of(level3), ["footman", "gnoll_warden", "golem", "knight", "kobold", "ogre", "priest", "rifleman"], "3 级候选集合准确")
	# 种子、批号、等级相同就同一份货；World.rng.state 前后一样
	var first_run := {}
	var seen_keys := {}
	var seen_counts := {}
	var seen_combos := {}
	var rng_untouched := true
	for seed_value in [1, 7, 12345, 20270102]:
		fake.round_seed = seed_value
		for level in [1, 2, 3]:
			var allowed := {}
			for entry in shops._merc_candidates(level):
				allowed[String(entry["key"])] = true
			for batch in range(1, 13):
				var state_before: int = World.rng.state
				var rows: Array = shops._roll_merc_batch(batch, level)
				if World.rng.state != state_before:
					rng_untouched = false
				eq(rows.size(), 2, "每批两种（种子 %d %d 级第 %d 批）" % [seed_value, level, batch])
				var key_a := String(rows[0]["key"])
				var key_b := String(rows[1]["key"])
				ok(key_a != key_b, "同一批两种不重复")
				ok(allowed.has(key_a) and allowed.has(key_b), "抽到的都在本级候选里")
				var left_a := int(rows[0]["left"])
				var left_b := int(rows[1]["left"])
				ok(left_a >= 1 and left_a <= 3, "数量 1 到 3（实际 %d）" % left_a)
				ok(left_b >= 1 and left_b <= 3, "数量 1 到 3（实际 %d）" % left_b)
				seen_keys[key_a] = true
				seen_keys[key_b] = true
				seen_counts[left_a] = true
				seen_counts[left_b] = true
				var combo := [key_a, key_b] if key_a < key_b else [key_b, key_a]
				seen_combos["%s|%s" % [combo[0], combo[1]]] = true
				first_run["%d:%d:%d" % [seed_value, level, batch]] = rows
	ok(rng_untouched, "抽取前后 World.rng.state 没变")
	eq(seen_keys.size(), 8, "样本覆盖全部 8 种兵")
	eq(seen_counts.keys().size(), 3, "数量覆盖 1、2、3")
	ok(seen_counts.has(1) and seen_counts.has(2) and seen_counts.has(3), "三种数量都抽到过")
	ok(seen_combos.size() >= 12, "覆盖多种组合（%d 种）" % seen_combos.size())
	# 相同输入再跑一遍，逐批一致
	for seed_value in [1, 7, 12345, 20270102]:
		fake.round_seed = seed_value
		for level in [1, 2, 3]:
			for batch in range(1, 13):
				var again: Array = shops._roll_merc_batch(batch, level)
				eq(again, first_run["%d:%d:%d" % [seed_value, level, batch]],
					"重跑一致（种子 %d %d 级第 %d 批）" % [seed_value, level, batch])
	# 相邻两批允许碰巧相同（不是错误），但换批次数不同会重新抽
	var differs := false
	fake.round_seed = 20270102
	for batch in range(1, 20):
		if shops._roll_merc_batch(batch, 3) != shops._roll_merc_batch(batch + 1, 3):
			differs = true
	ok(differs, "不同批号会重新抽")
	# 数量上限换了也跟着变（用默认 max_count=3；这里设成 5 看范围）
	shops._merc_max_count = 5
	var max_seen := 0
	for batch in range(1, 30):
		var rows: Array = shops._roll_merc_batch(batch, 3)
		for row in rows:
			max_seen = maxi(max_seen, int(row["left"]))
	ok(max_seen > 3 and max_seen <= 5, "上限 5 时数量能到 4 或 5（实际最大 %d）" % max_seen)
	fake.free()
	shops.free()


func _keys_of(entries: Array) -> Array:
	var keys: Array = []
	for entry in entries:
		keys.append(String((entry as Dictionary)["key"]))
	return keys
