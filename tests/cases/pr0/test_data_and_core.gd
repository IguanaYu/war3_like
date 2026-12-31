extends "res://tests/support/test_case.gd"
## PR0 验收：数据导入正确、克制表和护甲公式、属性叠加、势力资源、输入动作、主场景能加载。


func test_data_files_load() -> void:
	eq(DataRegistry.load_errors.size(), 0, "数据文件都存在且能解析")
	ok(DataRegistry.units.size() >= 12, "至少导入 12 个单位，实际 %d" % DataRegistry.units.size())
	ok(DataRegistry.buildings.size() >= 16, "至少导入 16 个建筑，实际 %d" % DataRegistry.buildings.size())
	ok(DataRegistry.const_value("economy.start_gold", 0) == 500, "能读到常量 economy.start_gold")


func test_armor_types_are_fixed() -> void:
	# 调研数据里这些实体的护甲类型字段是材质（Flesh / Metal），导入脚本必须修正
	eq(DataRegistry.get_unit("hu_footman").armor_type, "heavy", "步兵是重甲")
	eq(DataRegistry.get_unit("hu_rifleman").armor_type, "medium", "火枪手是中甲")
	eq(DataRegistry.get_unit("hu_priest").armor_type, "unarmored", "牧师是无甲")
	eq(DataRegistry.get_unit("hu_archmage").armor_type, "hero", "大法师是英雄甲")
	eq(DataRegistry.get_unit("or_peon").armor_type, "medium", "苦工是中甲")
	eq(DataRegistry.get_unit("or_grunt").armor_type, "heavy", "兽人步兵是重甲")
	eq(DataRegistry.get_building("hu_farm").armor_type, "fortified", "农场是城甲")
	eq(DataRegistry.get_building("hu_guard_tower").armor_type, "heavy", "防御塔是重甲")


func test_imported_numbers() -> void:
	var footman := DataRegistry.get_unit("hu_footman")
	eq(footman.name_cn, "步兵", "步兵中文名")
	eq(footman.gold, 135, "步兵造价 135 金")
	eq(footman.food, 2, "步兵占 2 人口")
	eq(footman.hp, 420, "步兵 420 血")
	near(footman.damage_min, 12.0, 0.001, "步兵最小伤害")
	near(footman.damage_max, 13.0, 0.001, "步兵最大伤害")
	near(footman.attack_cooldown, 1.35, 0.001, "步兵攻击间隔 1.35 秒（小数不能被截断）")
	eq(footman.attack_type, "normal", "步兵普通攻击")
	near(footman.armor, 2.0, 0.001, "步兵 2 点护甲")
	near(footman.move_speed_px, 175.5, 0.1, "步兵移速 = War3 的 270 x 0.65")
	eq(footman.attack_range_px, 44.0, "近战射程 44 像素")
	ok(footman.can_fight, "步兵会自动索敌")

	var rifleman := DataRegistry.get_unit("hu_rifleman")
	eq(rifleman.attack_type, "pierce", "火枪手穿刺攻击")
	eq(rifleman.attack_range_px, 230.0, "远程射程 230 像素")
	eq(rifleman.requires_buildings, PackedStringArray(["hu_blacksmith"]), "火枪手需要铁匠铺")

	var peasant := DataRegistry.get_unit("hu_peasant")
	ok(not peasant.can_fight, "工人不自动索敌")
	near(peasant.move_speed_px, 123.5, 0.1, "农民移速 = 190 x 0.65")

	eq(DataRegistry.get_unit("or_blademaster").attack_type, "hero", "剑圣是英雄攻击（原始数据里为空，靠名单补上）")

	var hall := DataRegistry.get_building("hu_town_hall")
	eq(hall.provides_food, 12, "城镇大厅提供 12 人口")
	eq(hall.size, Vector2i(4, 4), "城镇大厅占地 4x4 格")
	ok(hall.is_depot, "城镇大厅是资源交付点")
	eq(hall.upgrades_to, "hu_keep", "城镇大厅升级成主城堡")
	eq(DataRegistry.get_building("hu_keep").provides_tier, 2, "主城堡把势力带到二本")
	ok(DataRegistry.get_building("hu_guard_tower").is_tower, "防御塔会攻击")


func test_damage_table() -> void:
	near(DamageTable.multiplier("normal", "medium"), 1.5, 0.0001, "普通攻击打中甲 150%")
	near(DamageTable.multiplier("pierce", "light"), 2.0, 0.0001, "穿刺打轻甲 200%")
	near(DamageTable.multiplier("pierce", "hero"), 0.5, 0.0001, "穿刺打英雄 50%（旧分析文档写错了这一格）")
	near(DamageTable.multiplier("siege", "fortified"), 1.5, 0.0001, "攻城打城甲 150%")
	near(DamageTable.multiplier("magic", "heavy"), 2.0, 0.0001, "魔法打重甲 200%")
	near(DamageTable.multiplier("hero", "fortified"), 0.5, 0.0001, "英雄攻击打城甲 50%")
	near(DamageTable.multiplier("spell", "hero"), 0.7, 0.0001, "法术打英雄 70%")
	near(DamageTable.multiplier("chaos", "hero"), 1.0, 0.0001, "混乱攻击对英雄 100%")
	near(DamageTable.multiplier("normal", "unknown_type"), 1.0, 0.0001, "未知护甲类型按 100%")


func test_armor_formula() -> void:
	near(DamageTable.armor_reduction(0.0), 0.0, 0.0001, "0 护甲不减伤")
	near(DamageTable.armor_reduction(1.0), 0.0566, 0.0005, "1 护甲减伤 5.66%")
	near(DamageTable.armor_reduction(5.0), 0.2308, 0.0005, "5 护甲减伤 23.08%")
	near(DamageTable.armor_reduction(20.0), 0.5455, 0.0005, "20 护甲减伤 54.55%")
	near(DamageTable.compute(200.0, "normal", 0.0, "heavy"), 200.0, 0.001, "0 护甲全额伤害")
	near(DamageTable.compute(100.0, "pierce", 0.0, "light"), 200.0, 0.001, "克制倍率生效")
	near(DamageTable.compute(100.0, "normal", 5.0, "heavy"), 76.92, 0.05, "护甲减免生效")
	# 负护甲是加伤：-1 点护甲时受伤 2 - 0.94^1 = 1.06 倍
	near(DamageTable.compute(100.0, "normal", -1.0, "heavy"), 106.0, 0.01, "负护甲加伤")


func test_stat_set() -> void:
	var stats := StatSet.new({"attack_damage": 12.0, "move_speed": 100.0})
	near(stats.get_value("attack_damage"), 12.0, 0.0001, "基础值")
	stats.add_modifier("upgrade_attack", "attack_damage", 1.5)
	near(stats.get_value("attack_damage"), 13.5, 0.0001, "升级后 +1.5")
	stats.add_modifier("upgrade_attack", "attack_damage", 3.0)
	near(stats.get_value("attack_damage"), 15.0, 0.0001, "同一来源再添加是覆盖而不是叠加")
	stats.add_modifier("bloodlust", "attack_damage", 0.0, 1.4)
	near(stats.get_value("attack_damage"), 21.0, 0.0001, "先加后乘：(12 + 3) x 1.4")
	stats.remove_source("upgrade_attack")
	near(stats.get_value("attack_damage"), 16.8, 0.0001, "移除来源后 (12) x 1.4")
	near(stats.get_value("move_speed"), 100.0, 0.0001, "别的属性不受影响")
	ok(not stats.has_modifier("upgrade_attack", "attack_damage"), "has_modifier 能查到来源已被移除")


func test_player_state() -> void:
	var p := PlayerState.new()
	p.gold = 100
	p.lumber = 50
	ok(p.can_afford(100, 50), "刚好买得起")
	ok(p.spend(100, 50), "花费成功")
	ok(not p.can_afford(1, 0), "花完就买不起")
	ok(not p.spend(10, 0), "买不起时花费返回 false")
	eq(p.gold, 0, "失败的花费不扣钱")
	p.refund(30, 5)
	eq(p.gold, 30, "退款加回金币")
	p.income_mult = 1.5
	p.add_resource("gold", 10.0)
	eq(p.gold, 45, "采集收入乘难度倍率")
	p.add_resource("lumber", 10.0)
	eq(p.lumber, 20, "木材也乘倍率（退款剩的 5 + 10 x 1.5）")
	eq(p.upgrade_level("attack"), 0, "初始没有升级")
	ok(not p.is_upgrade_maxed("attack"), "攻击升级未满")
	p.upgrades["attack"] = 2
	ok(p.is_upgrade_maxed("attack"), "两级后攻击升满")
	eq(p.food_cap, 0, "初始人口上限为 0（由建筑提供）")


func test_input_actions_exist() -> void:
	var actions := ["cmd_move", "cmd_attack_move", "cmd_stop", "cmd_hold", "select_click",
		"hero_center", "signal_attack", "signal_defend", "camera_up", "camera_down",
		"camera_left", "camera_right", "camera_drag", "zoom_in", "zoom_out", "pause",
		"debug_grid", "skill_1", "skill_2", "skill_3", "skill_4"]
	for action in actions:
		ok(InputMap.has_action(action), "输入动作存在: %s" % action)
		if InputMap.has_action(action):
			ok(InputMap.action_get_events(action).size() > 0, "输入动作绑定了按键: %s" % action)


func test_main_scene_loads() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")
	ok(packed != null, "main.tscn 能加载")
	if packed == null:
		return
	var inst := packed.instantiate()
	# 本局种子定死（V3-03 起战斗里的随机跟着它走，总览 3.1）
	inst.set("round_seed_override", 1)
	tree.root.add_child(inst)
	await frames(5)
	ok(inst.get_node_or_null("HeroCommand") != null, "场景里有英雄指令节点")
	ok(inst.get_node_or_null("Camera2D") != null, "场景里有镜头")
	# PR2 起主场景用开发地图：两个势力各 5 个农民 + 1 个英雄；PR6 起还有 8 个营地的 30 个野怪守卫；
	# V3-11 起标准关敌方另有 9 名波次驻军
	eq(World.units.size(), 102, "主场景生成了 102 个单位（双方各 5 个农民 + 英雄 + 60 个野怪 + 31 名敌方驻军）")
	var hero = null
	for u in World.units:
		if u.stats.key == "hu_archmage":
			hero = u
	ok(hero != null, "有一个大法师英雄")
	if hero != null:
		ok(hero.is_selected, "英雄处于选中状态")
		ok(hero.body_sprite.texture != null, "英雄贴图已导入并能加载（没导入时会是 null）")
	ok(PathGrid.cols > 0, "主场景启动后寻路网格已建立")
	inst.free()
	World.reset()
