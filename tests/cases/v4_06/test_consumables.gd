extends "res://tests/support/test_case.gd"
## V4-06 验收（消耗品）——数据和物品栏这一半。规格：docs/plans/v4/06_消耗品.md。
## 药水（kind 是 consumable）同 key 叠一格、一格最多 5 个；用掉一个少一个，血蓝满了喝不下去；
## 和装备抢那 6 个格子。商店、存读档、界面在后面的块里。不开主场景，直接造英雄（照 v4_05 的写法）。
## 大法师（主属性智力）基础血上限 450、法力上限 405。

const MAP := Rect2(0, 0, 2400, 1600)

var _tuning
var _registry
var ally: PlayerState
var enemy: PlayerState


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 406
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	tree.paused = false
	_tuning = tree.root.get_node("Tuning")
	_registry = tree.root.get_node("DataRegistry")


func teardown() -> void:
	super.teardown()
	_tuning.reset_all()
	_registry.reload_all()
	World.reset()


func _hero(key: String, pos: Vector2):
	var hero = World.spawn_unit(key, ally, pos)
	await frames(2)
	return hero


## 放 n 个同名药水；每放一个都要放进去
func _add_n(hero, key: String, n: int) -> void:
	for i in n:
		ok(hero.items.add(key), "第 %d 个 %s 放进去了" % [i + 1, key])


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


func test_consumable_data_and_validation() -> void:
	# 两项消耗品都在表里，kind、use、stack、价钱对
	var heal: Dictionary = DataRegistry.get_equipment("potion_heal")
	var mana: Dictionary = DataRegistry.get_equipment("potion_mana")
	eq(String(heal.get("kind", "")), "consumable", "治疗药水是消耗品")
	eq(String(mana.get("kind", "")), "consumable", "魔法药水是消耗品")
	near(float((heal.get("use", {}) as Dictionary).get("hp", 0.0)), 250.0, 0.001, "治疗药水喝一个回 250 血")
	near(float((mana.get("use", {}) as Dictionary).get("mana", 0.0)), 125.0, 0.001, "魔法药水喝一个回 125 蓝")
	eq(int(heal.get("stack", 0)), 5, "治疗药水一格叠 5 个")
	eq(int(mana.get("stack", 0)), 5, "魔法药水一格叠 5 个")
	eq(int(heal.get("price", 0)), 100, "治疗药水 100 金")
	eq(int(mana.get("price", 0)), 150, "魔法药水 150 金")
	near(float(DataRegistry.equipment_rules.get("potion_low", 0.0)), 0.3, 0.001, "代打机器人的买药线是三成")
	# 老装备没有 kind（就是装备）
	eq(String(DataRegistry.get_equipment("ring").get("kind", "")), "", "生命戒指没有 kind（是装备）")
	eq(String(DataRegistry.get_equipment("thunder_amulet").get("kind", "")), "", "雷霆护符没有 kind（是装备）")
	eq(Array(DataRegistry.validate_equipment_table(_equipment_doc())), [], "正常数据查不出问题")
	# 消耗品缺 use
	var problems: Array = DataRegistry.validate_equipment_table(
		_tweaked_item("potion_heal", func(d: Dictionary) -> void: d.erase("use")))
	ok(problems.size() >= 1, "消耗品缺 use 查出来了")
	ok(_has_line(problems, "potion_heal") and _has_line(problems, "use"), "点名消耗品和字段：%s" % str(problems))
	# stack 是 0
	problems = DataRegistry.validate_equipment_table(
		_tweaked_item("potion_mana", func(d: Dictionary) -> void: d["stack"] = 0))
	ok(problems.size() >= 1, "stack 是 0 查出来了")
	ok(_has_line(problems, "potion_mana") and _has_line(problems, "stack"), "点名消耗品和 stack：%s" % str(problems))
	# 消耗品带了 tier
	problems = DataRegistry.validate_equipment_table(
		_tweaked_item("potion_heal", func(d: Dictionary) -> void: d["tier"] = "transitional"))
	ok(problems.size() >= 1, "消耗品带了 tier 查出来了")
	ok(_has_line(problems, "potion_heal") and _has_line(problems, "tier"), "点名消耗品和 tier：%s" % str(problems))
	# 装备带了 use
	problems = DataRegistry.validate_equipment_table(
		_tweaked_item("ring", func(d: Dictionary) -> void: d["use"] = {"hp": 5.0}))
	ok(problems.size() >= 1, "装备带了 use 查出来了")
	ok(_has_line(problems, "ring") and _has_line(problems, "use"), "点名装备和 use：%s" % str(problems))
	# kind 拼错（会被当成装备去走后面的检查，连带报 tier 也没关系，点名 kind 就行）
	problems = DataRegistry.validate_equipment_table(
		_tweaked_item("potion_heal", func(d: Dictionary) -> void: d["kind"] = "consumble"))
	ok(problems.size() >= 1, "kind 拼错查出来了")
	ok(_has_line(problems, "potion_heal") and _has_line(problems, "kind"), "点名消耗品和 kind：%s" % str(problems))
	# use 里写了不认识的键
	problems = DataRegistry.validate_equipment_table(
		_tweaked_item("potion_mana", func(d: Dictionary) -> void: d["use"] = {"foo": 5.0}))
	ok(problems.size() >= 1, "use 里不认识的键查出来了")
	ok(_has_line(problems, "potion_mana") and _has_line(problems, "foo"), "点名消耗品和 use 的键：%s" % str(problems))
	# 调数值页面能改到药水的效果（立刻生效，落到数据表）
	ok(_tuning.has_path("equipment.items[potion_heal].use.hp"), "目录里登记过：治疗药水的回血")
	ok(not _tuning.has_path("equipment.items[ring].use.hp"), "老装备没有 use，不登记这条")
	ok(bool(_tuning.set_value("equipment.items[potion_heal].use.hp", 300.0, false)["ok"]), "改治疗药水的回血")
	near(float(DataRegistry.equipment["potion_heal"]["use"]["hp"]), 300.0, 0.001, "落到数据表")
	_tuning.reset_value("equipment.items[potion_heal].use.hp", false)
	near(float(DataRegistry.equipment["potion_heal"]["use"]["hp"]), 250.0, 0.001, "恢复默认回到 250")


func test_potions_stack_in_one_slot() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800))
	_add_n(hero, "potion_mana", 5)
	eq(hero.items.slots[0], "potion_mana", "5 个都进 0 号格")
	eq(hero.items.counts[0], 5, "0 号格叠了 5 个")
	eq(hero.items.used(), 1, "只占 1 格")
	_add_n(hero, "potion_mana", 1)
	eq(hero.items.slots[1], "potion_mana", "第 6 个开 1 号格")
	eq(hero.items.counts[1], 1, "1 号格是 1 个")
	eq(hero.items.count("potion_mana"), 6, "count 是各格加起来的 6")
	# 26 个：前 5 格都叠满，第 6 格 1 个；第 6 格还叠得进，叠满 30 个以后才放不进
	_add_n(hero, "potion_mana", 20)
	eq(hero.items.used(), 6, "26 个占满 6 格")
	for i in 5:
		eq(hero.items.counts[i], 5, "%d 号格叠满 5 个" % i)
	eq(hero.items.counts[5], 1, "第 6 格只有 1 个")
	eq(hero.items.count("potion_mana"), 26, "count 是 26")
	_add_n(hero, "potion_mana", 1)
	eq(hero.items.counts[5], 2, "第 27 个叠进第 6 格（它还没满）")
	eq(hero.items.count("potion_mana"), 27, "count 是 27")
	_add_n(hero, "potion_mana", 3)
	eq(hero.items.count("potion_mana"), 30, "六格全是 5 个，一共 30")
	ok(not hero.items.add("potion_mana"), "第 31 个放不进（叠满了、也没有空格）")
	eq(hero.items.add_count("potion_mana"), 0, "add_count 返回 0 = 没放进去")
	eq(hero.items.count("potion_mana"), 30, "还是 30 个")


func test_using_one_potion() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800))
	_add_n(hero, "potion_heal", 2)
	hero.hp = 100.0
	eq(hero.items.can_use_at(0), "", "没满时用得掉")
	ok(hero.items.use_at(0), "半血时用掉一个治疗药水")
	near(hero.hp, 350.0, 0.001, "回了 250 血（100 + 250）")
	eq(hero.items.counts[0], 1, "0 号格剩 1 个")
	eq(hero.items.count("potion_heal"), 1, "count 减到 1")
	ok(hero.items.use_at(0), "再用掉最后一个")
	eq(hero.items.slots[0], "", "用到 0 的时候格子变空")
	eq(hero.items.counts[0], 0, "格子的数量也归 0")
	eq(hero.items.used(), 0, "物品栏空了")
	# 装备格用不了
	ok(hero.items.add("ring"), "带一件生命戒指")
	eq(hero.items.slots[0], "ring", "戒指放进腾出来的 0 号格")
	eq(hero.items.can_use_at(0), "这是装备", "装备格不能喝")
	ok(not hero.items.use_at(0), "装备格 use_at 返回 false")
	eq(hero.items.slots[0], "ring", "装备还在")
	eq(hero.items.counts[0], 1, "装备格的数量没变")
	ok(hero.modifiers.has_modifier("item:0", "max_hp"), "装备的效果也没动")
	# 空格也是
	eq(hero.items.can_use_at(1), "空格", "空格不能喝")
	ok(not hero.items.use_at(1), "空格 use_at 返回 false")
	eq(hero.items.used(), 1, "格子没变")


func test_no_drink_when_full() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800))
	_add_n(hero, "potion_heal", 2)
	hero.hp = hero.max_hp()
	eq(hero.items.can_use_at(0), "血是满的", "满血时提示血是满的")
	ok(not hero.items.use_at(0), "满血时用不掉")
	eq(hero.items.counts[0], 2, "数量不少")
	near(hero.hp, hero.max_hp(), 0.001, "血没变")
	_add_n(hero, "potion_mana", 1)
	hero.mana = hero.max_mana()
	eq(hero.items.can_use_at(1), "蓝是满的", "满蓝时提示蓝是满的")
	ok(not hero.items.use_at(1), "满蓝时用不掉")
	eq(hero.items.counts[1], 1, "数量不少")
	near(hero.mana, hero.max_mana(), 0.001, "蓝没变")


func test_consumables_share_slots_with_equipment() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800))
	# 4 件装备占 0 到 3 号格，魔法药水叠 3 个占 4 号格
	_add_n(hero, "amulet", 1)
	_add_n(hero, "tome", 1)
	_add_n(hero, "boots", 1)
	_add_n(hero, "ring", 1)
	_add_n(hero, "potion_mana", 3)
	eq(hero.items.used(), 5, "4 件装备 + 1 格药水，还有 1 格空")
	eq(hero.items.counts[4], 3, "4 号格叠了 3 个魔法药水")
	_add_n(hero, "potion_heal", 1)
	eq(hero.items.slots[5], "potion_heal", "第 6 格放得进治疗药水")
	eq(hero.items.used(), 6, "六格都占了")
	# 魔法药水还能叠进自己那格
	_add_n(hero, "potion_mana", 1)
	eq(hero.items.counts[4], 4, "魔法药水叠进自己那格，变成 4 个")
	eq(hero.items.used(), 6, "还是 6 格")
	eq(hero.items.count("potion_mana"), 4, "魔法药水一共 4 个")
	# 新的一种放不进：没有空格给它开新格
	ok(not hero.items.add("blade"), "淬毒之刃放不进（6 格都占了）")
	ok(not hero.items.has_empty(), "没有空格")
	eq(hero.items.used(), 6, "还是 6 格")
	# rows()：每格一行，装备那行的数量是 1、药水那行带着数量
	eq(hero.items.remove_at(0), "amulet", "取走力量护符")
	var rows: Array = hero.items.rows()
	eq(rows.size(), 5, "清单剩 5 行")
	if rows.size() == 5:
		eq(int(rows[3]["count"]), 4, "药水那行带着数量 4")
		eq(int(rows[0]["count"]), 1, "装备那行的数量是 1")
