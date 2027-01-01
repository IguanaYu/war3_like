extends "res://tests/support/test_case.gd"
## V4-05 验收（装备可以重复买，效果叠加）——物品栏这一半。规格：docs/plans/v4/05_装备重复买.md。
## 同一件装备能带多件、一件占一格；数值平加、倍率相乘（同名的和不同名的一个规矩）；
## 取走一件剩一件；清单每格一行；调数值改了两件一起变。商店那一半在 test_shop_repeat.gd。
## 不开主场景，直接造英雄。大法师（主属性智力）基础血上限 450、法力上限 405。

const MAP := Rect2(0, 0, 2400, 1600)

var _tuning
var _registry
var ally: PlayerState
var enemy: PlayerState


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 405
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


## 放 n 件同名的；每放一件都要成功
func _add_n(hero, key: String, n: int) -> void:
	for i in n:
		ok(hero.items.add(key), "第 %d 件 %s 放进去了" % [i + 1, key])


## 把物品栏清空：每次取走第一个非空的格
func _take_all(hero) -> Array:
	var out := []
	while hero.items.used() > 0:
		var slot := _first_used(hero)
		if slot < 0:
			break
		out.append(hero.items.remove_at(slot))
	return out


func _first_used(hero) -> int:
	for i in hero.items.slots.size():
		if hero.items.slots[i] != "":
			return i
	return -1


## 两秒里回了多少血（放一件、放两件比差值；英雄自己回多少不用管）
func _hp_gain_in_two_seconds(hero) -> float:
	hero.take_damage(100.0, null, "spell", true)
	await frames(1)
	var before: float = hero.hp
	await seconds(2.0)
	return hero.hp - before


func _mana_gain_in_two_seconds(hero) -> float:
	hero.mana = 100.0
	await frames(1)
	var before: float = hero.mana
	await seconds(2.0)
	return hero.mana - before


func test_same_item_twice_takes_two_slots() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800))
	_add_n(hero, "ring", 2)
	eq(hero.items.used(), 2, "两件生命戒指占两格")
	eq(hero.items.count("ring"), 2, "count 是 2")
	eq(hero.items.slots[0], "ring", "第一格是生命戒指")
	eq(hero.items.slots[1], "ring", "第二格也是它")
	ok(hero.items.has_item("ring"), "has_item 还是真")
	for i in 4:
		ok(hero.items.add("ring"), "再放第 %d 件" % (i + 3))
	eq(hero.items.used(), 6, "六格全是生命戒指")
	eq(hero.items.count("ring"), 6, "count 是 6")
	ok(not hero.items.add("ring"), "第七件放不进去（满了）")
	eq(hero.items.used(), 6, "还是六件")
	# 英雄不符的照旧放不进去（去掉的只是“已有这件”那一条）
	ok(not hero.items.add("thunder_amulet"), "大法师带不了雷霆护符（山丘之王专属）")


func test_flat_stats_add_up() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800))
	var hp0: float = hero.max_hp()
	var mana0: float = hero.max_mana()
	var damage0: float = hero.modifiers.get_value("attack_damage")
	var armor0: float = hero.get_armor()
	_add_n(hero, "ring", 2)
	near(hero.max_hp(), hp0 + 300.0, 0.001, "两枚生命戒指：血上限 +300")
	_take_all(hero)
	_add_n(hero, "sapphire", 2)
	near(hero.max_mana(), mana0 + 300.0, 0.001, "两颗蓝宝石：法力上限 +300")
	_take_all(hero)
	_add_n(hero, "tome", 2)
	near(hero.max_mana(), mana0 + 180.0, 0.001, "两本智慧之书：法力上限 +180（每本智力 6 × 15）")
	near(hero.modifiers.get_value("attack_damage"), damage0 + 12.0, 0.001, "两本智慧之书：攻击 +12（大法师主属性智力）")
	_take_all(hero)
	_add_n(hero, "blade", 2)
	near(hero.modifiers.get_value("attack_damage"), damage0 + 12.0, 0.001, "两把淬毒之刃：攻击 +12")
	_take_all(hero)
	_add_n(hero, "guard_ring", 2)
	near(hero.get_armor(), armor0 + 4.0, 0.001, "两枚守护指环：护甲 +4")
	# 同名的和平名的（不同装备改同一项）一个规矩：一枚生命戒指 + 一枚力量护符
	_take_all(hero)
	_add_n(hero, "ring", 1)
	_add_n(hero, "amulet", 1)
	near(hero.max_hp(), hp0 + 150.0 + 150.0, 0.001, "生命戒指 + 力量护符（力量 6 × 25）：血上限 +300")


func test_multipliers_multiply() -> void:
	# 速度之靴 ×2：移速 1.1 × 1.1 = 1.21（不是 1.2）
	var hero = await _hero("hu_archmage", Vector2(800, 800))
	var speed0: float = hero.modifiers.get_value("move_speed")
	_add_n(hero, "speed_boots", 2)
	near(hero.modifiers.get_value("move_speed"), speed0 * 1.21, 0.001, "两双速度之靴：移速是 1.21 倍")
	# 冰霜法杖 ×2：暴风雪半径 110 × 1.15²
	var staff_hero = await _hero("hu_archmage", Vector2(1400, 400))
	_add_n(staff_hero, "frost_staff", 2)
	var blizzard: SkillData = staff_hero.skill_data(0)
	near(staff_hero.skill_mod("blizzard", "radius_mult"), 1.15 * 1.15, 0.0001, "暴风雪范围倍率 1.15²")
	near(staff_hero.skill_radius(blizzard), 110.0 * 1.15 * 1.15, 0.01, "暴风雪半径 110 × 1.3225")
	# 雷霆护符 ×2：山丘之王三个技能的伤害倍率 1.2²
	var mk = await _hero("hu_mountain_king", Vector2(1400, 1000))
	_add_n(mk, "thunder_amulet", 2)
	for skill_key in ["storm_bolt", "thunder_clap", "bash"]:
		near(mk.skill_mod(skill_key, "damage_mult"), 1.44, 0.0001, "%s 的伤害倍率 1.2²" % skill_key)


func test_regen_adds_up() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800))
	var without: float = await _hp_gain_in_two_seconds(hero)
	_add_n(hero, "regen_ring", 2)
	var with_two: float = await _hp_gain_in_two_seconds(hero)
	near(with_two - without, 4.0, 0.01, "两枚恢复戒指：两秒多回 4 点血（带 %.3f 对不带 %.3f）" % [with_two, without])
	hero.items.remove_at(0)
	hero.items.remove_at(0)
	var mana_without: float = await _mana_gain_in_two_seconds(hero)
	_add_n(hero, "robe", 2)
	var mana_with: float = await _mana_gain_in_two_seconds(hero)
	near(mana_with - mana_without, 4.0, 0.01, "两件法师长袍：两秒多回 4 点蓝（带 %.3f 对不带 %.3f）" % [mana_with, mana_without])


func test_removing_one_leaves_one() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800))
	var hp0: float = hero.max_hp()
	hero.hp = hp0
	_add_n(hero, "ring", 2)
	near(hero.max_hp(), hp0 + 300.0, 0.001, "两枚：血上限 +300")
	near(hero.hp, hp0 + 300.0, 0.001, "当前血跟着加 300")
	eq(hero.items.remove_at(0), "ring", "取走一枚")
	near(hero.max_hp(), hp0 + 150.0, 0.001, "剩一枚：血上限 +150")
	eq(hero.items.count("ring"), 1, "count 是 1")
	eq(hero.items.slots[0], "", "0 号格空了")
	eq(hero.items.slots[1], "ring", "1 号格还在")
	ok(not hero.modifiers.has_modifier("item:0", "max_hp"), "来源 item:0 撤了")
	ok(hero.modifiers.has_modifier("item:1", "max_hp"), "只剩 item:1 那一件")
	hero.hp = hero.max_hp()
	eq(hero.items.remove_at(0), "", "0 号格已经空了，取不出东西")
	eq(hero.items.remove_at(1), "ring", "取走第二枚")
	near(hero.max_hp(), hp0, 0.001, "都取走：血上限还原")


func test_rows_and_data_changes_follow() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800))
	_add_n(hero, "ring", 2)
	var rows: Array = hero.items.rows()
	eq(rows.size(), 2, "清单两行")
	if rows.size() == 2:
		eq(String(rows[0]["key"]), "ring", "第一行是生命戒指")
		eq(String(rows[1]["key"]), "ring", "第二行也是它")
		eq(int(rows[0]["slot"]), 0, "第一行的格号 0")
		eq(int(rows[1]["slot"]), 1, "第二行的格号 1")
	# 调数值页面把生命戒指的血上限改成 200：两件一起变，当前血也跟着涨
	var result: Dictionary = _tuning.set_value("equipment.items[ring].hp", 200.0, false)
	ok(bool(result.get("ok", false)), "改 ring 的血上限：%s" % str(result.get("error", "")))
	hero.refresh_from_data()
	near(hero.max_hp(), 450.0 + 400.0, 0.001, "两枚各 +200：血上限 +400")
