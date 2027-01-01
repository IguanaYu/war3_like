extends "res://tests/support/test_case.gd"
## V3-04 验收：局内装备的数据表、调数值路径，以及英雄的物品栏（第二块）。
##   数据：equipment.json 13 件、装载无错误、validate_equipment_table 对改坏的字典逐条点名；
##   改了数据落到数据表：equipment.items.ring.hp 和掉落规则（equipment_rules）。
##   物品栏：过渡 / 功能 / 流派装备的效果、英雄不符、取走还原、六格、
##   上限变了血跟着走、改了数据行为跟着变；技能倍率的口子（skill_mod / skill_radius）和读的地方。
## 掉落、捡、界面在后面的块里。

const SkillEffects := preload("res://scripts/skills/skill_effects.gd")

const MAP := Rect2(0, 0, 2400, 1600)

var _tuning
var _registry
var ally: PlayerState
var enemy: PlayerState


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 31
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	tree.paused = false
	_tuning = tree.root.get_node("Tuning")
	_registry = tree.root.get_node("DataRegistry")


func teardown() -> void:
	super.teardown()
	# 改过的都是 DataRegistry 里正在用的字典：恢复默认，再重读一遍底表才是干净的
	_tuning.reset_all()
	_registry.reload_all()
	World.reset()


func _has_line(problems, fragment: String) -> bool:
	for line in problems:
		if String(line).contains(fragment):
			return true
	return false


## 造一个英雄，等它进场，按顺序学几个技能（开局有 1 个技能点）
func _hero(key: String, pos: Vector2, learn: Array = []):
	var hero = World.spawn_unit(key, ally, pos)
	await frames(2)
	for index in learn:
		hero.learn_skill(index)
	return hero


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
	eq(DataRegistry.equipment.size(), 15, "13 件局内装备 + 2 种药水（V4-06 的消耗品也在这张表里）")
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


func test_transitional_equipment_stats() -> void:
	# 大法师（主属性智力）：基础血上限 50 + 16×25 = 450，法力上限 27×15 = 405
	var hero = await _hero("hu_archmage", Vector2(800, 800))
	var hp0: float = hero.max_hp()
	var mana0: float = hero.max_mana()
	var damage0: float = hero.modifiers.get_value("attack_damage")
	var armor0: float = hero.get_armor()
	# 力量护符：力量 6 → 血上限 6 × 25；大法师主属性是智力，攻击不变
	ok(hero.items.add("amulet"), "大法师带力量护符")
	near(hero.max_hp(), hp0 + 150.0, 0.001, "力量护符：血上限 +150（6 力 × 25）")
	near(hero.modifiers.get_value("attack_damage"), damage0, 0.001, "力量护符：大法师攻击不变（主属性是智力）")
	eq(hero.items.remove_at(0), "amulet", "取走力量护符")
	near(hero.max_hp(), hp0, 0.001, "取走后血上限还原")
	# 智慧之书：智力 6 → 法力上限 6 × 15，攻击 +6（主属性智力）
	ok(hero.items.add("tome"), "带智慧之书")
	near(hero.max_mana(), mana0 + 90.0, 0.001, "智慧之书：法力上限 +90（6 智 × 15）")
	near(hero.modifiers.get_value("attack_damage"), damage0 + 6.0, 0.001, "智慧之书：攻击 +6（主属性智力）")
	hero.items.remove_at(0)
	# 敏捷之靴：敏捷 6 → 护甲 6 × 0.3
	ok(hero.items.add("boots"), "带敏捷之靴")
	near(hero.get_armor(), armor0 + 1.8, 0.001, "敏捷之靴：护甲 +1.8（6 敏 × 0.3）")
	hero.items.remove_at(0)
	# 生命戒指 / 蓝宝石 / 淬毒之刃：同名平加
	ok(hero.items.add("ring"), "带生命戒指")
	near(hero.max_hp(), hp0 + 150.0, 0.001, "生命戒指：血上限 +150")
	hero.items.remove_at(0)
	ok(hero.items.add("sapphire"), "带蓝宝石")
	near(hero.max_mana(), mana0 + 150.0, 0.001, "蓝宝石：法力上限 +150")
	hero.items.remove_at(0)
	ok(hero.items.add("blade"), "带淬毒之刃")
	near(hero.modifiers.get_value("attack_damage"), damage0 + 6.0, 0.001, "淬毒之刃：攻击 +6")
	hero.items.remove_at(0)
	near(hero.max_hp(), hp0, 0.001, "全取走后血上限还原")
	# 山丘之王（主属性力量）：智慧之书不加攻击，力量护符加攻击
	var mk = await _hero("hu_mountain_king", Vector2(1600, 800))
	var mk_damage: float = mk.modifiers.get_value("attack_damage")
	ok(mk.items.add("tome"), "山丘之王带智慧之书")
	near(mk.modifiers.get_value("attack_damage"), mk_damage, 0.001, "智慧之书：山丘之王攻击不变（主属性是力量）")
	mk.items.remove_at(0)
	ok(mk.items.add("amulet"), "山丘之王带力量护符")
	near(mk.modifiers.get_value("attack_damage"), mk_damage + 6.0, 0.001, "力量护符：山丘之王攻击 +6（主属性力量）")
	mk.items.remove_at(0)


func test_functional_equipment() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800))
	# 速度之靴：移速 1.1 倍
	var speed0: float = hero.modifiers.get_value("move_speed")
	ok(hero.items.add("speed_boots"), "带速度之靴")
	near(hero.modifiers.get_value("move_speed"), speed0 * 1.1, 0.001, "速度之靴：移速是 1.1 倍")
	hero.items.remove_at(0)
	# 恢复戒指：每秒回 1 点血。不写死"英雄本身不回血"，用带与不带两秒的差值
	hero.take_damage(100.0, null, "spell", true)
	await frames(1)
	var hp0: float = hero.hp
	await seconds(2.0)
	var hp_without: float = hero.hp - hp0
	ok(hero.items.add("regen_ring"), "带恢复戒指")
	hero.take_damage(100.0, null, "spell", true)
	await frames(1)
	hp0 = hero.hp
	await seconds(2.0)
	var hp_with: float = hero.hp - hp0
	near(hp_with - hp_without, 2.0, 0.001, "恢复戒指：两秒多回 2 点血（带 %.3f 对不带 %.3f）" % [hp_with, hp_without])
	hero.items.remove_at(0)
	# 法师长袍：每秒回 1 点蓝。大法师自己每秒回 1 点基础蓝，比差值
	hero.mana = 100.0
	await frames(1)
	var mana0: float = hero.mana
	await seconds(2.0)
	var mana_without: float = hero.mana - mana0
	ok(hero.items.add("robe"), "带法师长袍")
	hero.mana = 100.0
	await frames(1)
	mana0 = hero.mana
	await seconds(2.0)
	var mana_with: float = hero.mana - mana0
	near(mana_with - mana_without, 2.0, 0.001, "法师长袍：两秒多回 2 点蓝（带 %.3f 对不带 %.3f）" % [mana_with, mana_without])
	hero.items.remove_at(0)
	# 守护指环：护甲 +2
	var armor0: float = hero.get_armor()
	ok(hero.items.add("guard_ring"), "带守护指环")
	near(hero.get_armor(), armor0 + 2.0, 0.001, "守护指环：护甲 +2")
	hero.items.remove_at(0)


func test_school_equipment() -> void:
	# 召唤护符：水元素的血量和攻击 1.25 倍
	var with_amulet = await _hero("hu_archmage", Vector2(400, 400), [1])
	ok(with_amulet.items.add("summon_amulet"), "带召唤护符")
	near(with_amulet.skill_mod("water_elemental", "summon_hp_mult"), 1.25, 0.001, "召唤血量倍率 1.25")
	near(with_amulet.skill_mod("water_elemental", "summon_damage_mult"), 1.25, 0.001, "召唤攻击倍率 1.25")
	ok(with_amulet.cast_skill(1), "召出水元素（开局 1 个技能点、法力够）")
	await frames(2)
	eq(with_amulet.summons.size(), 1, "召出了 1 个水元素")
	var summon = with_amulet.summons[0]
	var summon_stats := DataRegistry.get_unit("hu_water_elemental")
	near(summon.max_hp(), float(summon_stats.hp) * 1.25, 0.001, "水元素血量 400 × 1.25 = 500")
	near(summon.summon_hp_scale, 1.25, 0.001, "召唤物身上记的倍数是乘完以后的")
	near(summon.modifiers.get_value("attack_damage"), (summon_stats.damage_min + summon_stats.damage_max) * 0.5 * 1.25,
		0.001, "水元素攻击 17.5 × 1.25 = 21.875")
	var plain = await _hero("hu_archmage", Vector2(400, 700), [1])
	ok(plain.cast_skill(1), "不带装备也召一个作对照")
	await frames(2)
	near(plain.summons[0].max_hp(), float(summon_stats.hp), 0.001, "不带护符：水元素血量就是 400")
	# 冰霜法杖：暴风雪半径 110 × 1.15 = 126.5，120 的打得到、130 的打不到
	var staff_hero = await _hero("hu_archmage", Vector2(1400, 400))
	ok(staff_hero.items.add("frost_staff"), "带冰霜法杖")
	var blizzard: SkillData = staff_hero.skill_data(0)
	near(staff_hero.skill_radius(blizzard), 126.5, 0.001, "暴风雪半径 110 × 1.15 = 126.5")
	var center: Vector2 = staff_hero.global_position + Vector2(300, 0)
	# 生成时会挪到最近的空位，摆完再放回精确位置；两个靶子岔开角度，不重叠
	var inside = World.spawn_unit("hu_peasant", enemy, center + Vector2(-260, -100))
	var outside = World.spawn_unit("hu_peasant", enemy, center + Vector2(-300, 130))
	inside.global_position = center + Vector2(120, 0)
	outside.global_position = center + Vector2(0, 130)
	await frames(2)
	var hp_inside: float = inside.hp
	var hp_outside: float = outside.hp
	SkillEffects.blizzard_wave(staff_hero, blizzard, 1, center)
	near(hp_inside - inside.hp, 40.0, 0.01, "离中心 120 像素的敌人被打到（第一波 40，农民不减免）")
	near(outside.hp, hp_outside, 0.01, "离中心 130 像素的敌人没被打到（在 126.5 的圈外）")
	# 雷霆护符给山丘之王：三个技能的伤害倍率都是 1.2
	var mk = await _hero("hu_mountain_king", Vector2(1400, 1000))
	ok(mk.items.add("thunder_amulet"), "山丘之王带雷霆护符")
	near(mk.skill_mod("storm_bolt", "damage_mult"), 1.2, 0.001, "风暴之锤倍率 1.2")
	near(mk.skill_mod("thunder_clap", "damage_mult"), 1.2, 0.001, "雷霆一击倍率 1.2")
	near(mk.skill_mod("bash", "damage_mult"), 1.2, 0.001, "重击倍率 1.2")
	var bolt: SkillData = mk.skill_data(0)
	var victim = World.spawn_unit("hu_peasant", enemy, mk.global_position + Vector2(-400, -260))
	victim.global_position = mk.global_position + Vector2(400, 0)
	await frames(2)
	var victim_hp: float = victim.hp
	SkillEffects.apply(mk, bolt, 1, Vector2.ZERO, victim)
	near(victim_hp - victim.hp, 120.0, 0.01, "风暴之锤一锤 100 × 1.2 = 120（农民吃法术不减免）")
	# 重击的额外伤害：真打。把触发几率临时调成 1（必定重击），不靠随机数：
	# 山丘之王 1.82 秒一锤，打 8 秒，每一锤都是"普通伤害 + 额外 30"
	var basher = await _hero("hu_mountain_king", Vector2(2000, 1200), [2])
	ok(basher.items.add("thunder_amulet"), "带雷霆护符再打（重击吃它的倍率）")
	var chance_set: Dictionary = _tuning.set_value("skills.skills.bash.levels[0].chance", 1.0, false)
	ok(bool(chance_set.get("ok", false)), "把重击的触发几率调成 1：%s" % str(chance_set.get("error", "")))
	basher.hold_position()
	var dummy = World.spawn_unit("or_grunt", enemy, basher.global_position + Vector2(60, 0))
	await frames(2)
	var seen: Array = []
	listen(World.unit_damaged, func(unit, amount: float, _source) -> void:
		if unit == dummy:
			seen.append(amount))
	basher.issue_attack(dummy)
	await seconds(8.0)
	var bashes := 0
	var plain_bashes := 0
	var normal_hits := 0
	for amount in seen:
		if absf(amount - 30.0) < 0.001:
			bashes += 1
		elif absf(amount - 25.0) < 0.001:
			plain_bashes += 1
		else:
			normal_hits += 1
	ok(normal_hits >= 2, "普通攻击命中 %d 次" % normal_hits)
	ok(plain_bashes == 0, "带了护符，没有 25 的重击了（%d 次）" % plain_bashes)
	ok(bashes == normal_hits and bashes >= 2, "%d 锤、%d 次重击：每一锤都触发，额外伤害都是 25 × 1.2 = 30" % [normal_hits, bashes])
	ok(not dummy.dead, "700 血的兽人步兵还没死")


func test_hero_restriction() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800))
	ok(not hero.items.add("thunder_amulet"), "大法师带不了雷霆护符（山丘之王专属）")
	eq(hero.items.used(), 0, "格子没变")
	ok(hero.items.add("frost_staff"), "冰霜法杖是大法师的，能带")
	hero.items.remove_at(0)
	var mk = await _hero("hu_mountain_king", Vector2(1600, 800))
	ok(not mk.items.add("frost_staff"), "山丘之王带不了冰霜法杖（大法师专属）")
	eq(mk.items.used(), 0, "格子没变")
	ok(mk.items.add("thunder_amulet"), "雷霆护符是山丘之王的，能带")


func test_remove_restores() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800))
	var hp0: float = hero.max_hp()
	var armor0: float = hero.get_armor()
	var speed0: float = hero.modifiers.get_value("move_speed")
	var regen0: float = hero.modifiers.get_value("hp_regen")
	ok(hero.items.add("ring"), "带生命戒指")
	ok(hero.items.add("speed_boots"), "带速度之靴")
	ok(hero.items.add("frost_staff"), "带冰霜法杖")
	ok(hero.items.add("regen_ring"), "带恢复戒指")
	ok(hero.items.add("guard_ring"), "带守护指环")
	near(hero.skill_mod("blizzard", "radius_mult"), 1.15, 0.001, "带着法杖：暴风雪范围 1.15 倍")
	# 血补满再取走：上限降了，当前血压回新上限以内
	hero.hp = hero.max_hp()
	eq(hero.items.remove_at(0), "ring", "取走生命戒指")
	near(hero.max_hp(), hp0, 0.001, "血上限还原")
	near(hero.hp, hp0, 0.001, "当前血被压回新上限以内")
	eq(hero.items.remove_at(1), "speed_boots", "取走速度之靴")
	near(hero.modifiers.get_value("move_speed"), speed0, 0.001, "移速还原")
	eq(hero.items.remove_at(2), "frost_staff", "取走冰霜法杖")
	near(hero.skill_mod("blizzard", "radius_mult"), 1.0, 0.001, "范围倍率回到 1")
	eq(hero.items.remove_at(3), "regen_ring", "取走恢复戒指")
	near(hero.modifiers.get_value("hp_regen"), regen0, 0.001, "回血还原")
	eq(hero.items.remove_at(4), "guard_ring", "取走守护指环")
	near(hero.get_armor(), armor0, 0.001, "护甲还原")
	eq(hero.items.used(), 0, "全空了")
	eq(hero.items.remove_at(0), "", "空格取不出东西")


func test_six_slots() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800))
	var keys := ["amulet", "tome", "boots", "ring", "sapphire", "blade"]
	for key in keys:
		ok(hero.items.add(key), "放进去一件：%s" % key)
	eq(hero.items.used(), 6, "六格全满")
	ok(not hero.items.has_empty(), "没有空格")
	eq(hero.items.first_empty(), -1, "first_empty 返回 -1")
	ok(not hero.items.add("speed_boots"), "第七件放不进去")
	eq(hero.items.used(), 6, "还是六件")
	# 已经有的也能再放一件（V4-05：同一件装备可以带多件，一件占一格）
	eq(hero.items.remove_at(3), "ring", "取走生命戒指")
	ok(hero.items.add("blade"), "淬毒之刃已经在身上，再放一件也放得进去（V4-05）")
	eq(hero.items.used(), 6, "还是六件")
	eq(hero.items.count("blade"), 2, "淬毒之刃有两件")
	eq(hero.items.remove_at(3), "blade", "取走第二把淬毒之刃")
	ok(hero.items.add("ring"), "取走之后可以再放回来")
	eq(hero.items.slots[3], "ring", "放回空出来的第三格")
	# rows()：每格一件的清单，给"英雄属性"详情用
	var rows: Array = hero.items.rows()
	eq(rows.size(), 6, "六行清单")
	eq(String(rows[0]["key"]), "amulet", "第一件是力量护符")
	eq(String(rows[0]["source_id"]), "item:0", "来源是 item:0")
	eq(String(rows[3]["key"]), "ring", "第四件是放回来的生命戒指")
	eq(String(rows[5]["key"]), "blade", "第六件还是淬毒之刃")


func test_max_change_follows() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800))
	var hp_max: float = hero.max_hp()
	var mana_max: float = hero.max_mana()
	hero.hp = hp_max * 0.5
	ok(hero.items.add("ring"), "半血时带生命戒指")
	near(hero.max_hp(), hp_max + 150.0, 0.001, "血上限 +150")
	near(hero.hp, hp_max * 0.5 + 150.0, 0.001, "当前血跟着增加 150")
	# 补满再取走：当前血压回新上限以内
	hero.hp = hero.max_hp()
	eq(hero.items.remove_at(0), "ring", "取走生命戒指")
	near(hero.max_hp(), hp_max, 0.001, "血上限还原")
	near(hero.hp, hp_max, 0.001, "当前血不超过新上限")
	hero.mana = mana_max * 0.5
	ok(hero.items.add("sapphire"), "半蓝时带蓝宝石")
	near(hero.mana, mana_max * 0.5 + 150.0, 0.001, "当前蓝跟着增加 150")
	# 补满再取走：当前蓝压回新上限以内
	hero.mana = hero.max_mana()
	eq(hero.items.remove_at(0), "sapphire", "取走蓝宝石")
	near(hero.max_mana(), mana_max, 0.001, "法力上限还原")
	near(hero.mana, mana_max, 0.001, "当前蓝被压回新上限以内")


func test_refresh_follows_data() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800))
	ok(hero.items.add("ring"), "带生命戒指")
	ok(hero.items.add("regen_ring"), "带恢复戒指")
	near(hero.max_hp(), 600.0, 0.001, "带戒指的血上限（基础 450 + 150）")
	# 调数值页面改了英雄的数，重算后装备的效果不丢
	hero.refresh_from_data()
	near(hero.modifiers.get_value("hp_regen"), 1.0, 0.001, "重算英雄数据：恢复戒指还在回血")
	near(hero.max_hp(), 600.0, 0.001, "血上限还是带戒指的数")
	# 调数值页面把生命戒指的血上限改成 300：重算后上限多涨 150，当前血也跟着涨
	var result: Dictionary = _tuning.set_value("equipment.items[ring].hp", 300.0, false)
	ok(bool(result.get("ok", false)), "改 ring 的血上限：%s" % str(result.get("error", "")))
	near(float(DataRegistry.equipment["ring"]["hp"]), 300.0, 0.001, "落到数据表")
	hero.refresh_from_data()
	near(hero.max_hp(), 750.0, 0.001, "重算后血上限 450 + 300 = 750，多涨了 150")
	near(hero.hp, 750.0, 0.001, "上限涨了，当前血跟着涨")
	near(hero.modifiers.get_value("hp_regen"), 1.0, 0.001, "回血还是每秒 1 点")
	_tuning.reset_value("equipment.items[ring].hp", false)
	near(float(DataRegistry.equipment["ring"]["hp"]), 150.0, 0.001, "恢复默认回到 150")
