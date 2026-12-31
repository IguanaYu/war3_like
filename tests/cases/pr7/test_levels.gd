extends "res://tests/support/test_case.gd"
## PR7 验收（关卡）：配置读入、standard 关的基地与营地布局（V3-03 起是 explicit 的据点，V4-03 起 16 个）、
## 每关的 AI 参数覆盖生效、三关的营地圈都不挡行军路线、主基地倒下分出胜负、
## 野怪和 AI 部队互不主动开战、主基地被拆后工人不报错。

const LevelBuilder := preload("res://scripts/systems/level_builder.gd")
const ArmyBrainScript := preload("res://scripts/ai/army_brain.gd")

const MAP := Rect2(0, 0, 1600, 1600)

var ally: PlayerState
var enemy: PlayerState
var endings: Array = []        # 每次关卡结束记下结果


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 47
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	endings = []
	tree.paused = false
	listen(EventBus.level_ended, func(result: String) -> void:
		endings.append(result))


func teardown() -> void:
	super.teardown()
	tree.paused = false


func test_level_data_loads() -> void:
	eq(DataRegistry.load_errors.size(), 0, "数据文件都存在且能解析")
	eq(DataRegistry.level_keys(), ["tutorial", "standard", "boss"], "三关，按顺序")
	for key in ["tutorial", "standard", "boss"]:
		var level: Dictionary = DataRegistry.get_level(key)
		ok(level.has("map") and level.has("camps") and level.has("sides") and level.has("reward"), "%s 的字段齐全" % key)
		ok(not DataRegistry.get_map(String(level["map"])).is_empty(), "%s 的地图存在" % key)
	eq(DataRegistry.get_map("field")["cells"], [160.0, 120.0], "地图尺寸读到了（V4-03 起长宽各翻倍）")


## 标准关：基地、资源这些和营地无关的东西照旧；十六个据点按 V4-03 规格（03_地图放大.md）第 3 节逐个核对
func test_standard_level_layout() -> void:
	var bases: Dictionary = LevelBuilder.build_level("standard")
	await frames(2)
	eq(World.players.size(), 3, "两个势力 + 野怪阵营")
	eq(World.units.size(), 101, "双方各 5 个农民 + 60 个据点守卫 + 31 名敌方驻军（V3-11 混合敌军；V4-03 起 16 个据点；V4-04 起要塞和三座前哨的驻军）")
	eq(World.resource_nodes.size(), 169, "169 个资源点（28 块岩石、138 棵树、3 座金矿）")
	eq(World.camps.size(), 16, "16 个据点")
	near(GameClock.now, 0.0, 0.05, "关卡从第 0 秒开始计时")
	var ally_side: Dictionary = bases["ally"]
	var enemy_side: Dictionary = bases["enemy"]
	eq(ally_side["player"].gold, 500, "友方开局 500 金")
	eq(enemy_side["army"].rally_point, Vector2(4220, 1794), "敌方集结点（镜像）")
	eq(ally_side["ai"].target_workers, 8, "标准关友军养 8 个农民（5 采金 3 砍树，V4-02 起的关卡覆盖；默认是 9，原来是 12）")
	eq(enemy_side["ai"].target_workers, 9, "标准关敌方没写覆盖，用默认值 9（原来是 12）")
	eq(ally_side["army"].attack_size, 6, "默认进攻门槛 6")
	near(enemy_side["player"].income_mult, 1.0, 0.001, "默认收入倍率 1")
	eq(bases["hero_spawn"], Vector2(560, 2226), "英雄出生点")
	eq(bases["level"]["key"], "standard", "返回值里带着关卡定义")
	# 敌方基地是友方的镜像
	var a: Rect2 = ally_side["hall"].rect()
	var b: Rect2 = enemy_side["hall"].rect()
	near(a.position.x + b.end.x, 5120.0, 0.001, "两座主基地绕地图中心对称（横）")
	near(a.position.y + b.end.y, 3840.0, 0.001, "两座主基地绕地图中心对称（纵）")
	# 十六个据点：实例 ID、营地 key、位置和 data/levels.json 一致（V4-03：左半边四列网格，离友军大厅近的轻、远的重）
	var by_id := {}
	for camp in World.camps:
		by_id[String(camp.camp_instance_id)] = camp
	var expected := [
		["std_north_west", "camp_normal_medium", Vector2(500, 520)],
		["std_north_far", "camp_normal_medium", Vector2(1150, 480)],
		["std_corner", "camp_normal_heavy", Vector2(1750, 480)],
		["std_lab", "camp_lab_heavy", Vector2(2300, 700)],
		["std_west", "camp_normal_light", Vector2(330, 1250)],
		["std_shop", "camp_shop_medium", Vector2(960, 1240)],
		["std_north", "camp_normal_medium", Vector2(1750, 1250)],
		["std_north_east", "camp_normal_heavy", Vector2(2300, 1300)],
		["std_mine", "camp_mine_medium", Vector2(848, 2640)],
		["std_merc", "camp_mercenary_medium", Vector2(1290, 2650)],
		["std_east", "camp_normal_light", Vector2(1720, 2660)],
		["std_east_far", "camp_normal_medium", Vector2(2260, 2640)],
		["std_near", "camp_normal_light", Vector2(520, 3350)],
		["std_south", "camp_normal_light", Vector2(1150, 3400)],
		["std_south_far", "camp_normal_medium", Vector2(1750, 3400)],
		["std_south_east", "camp_normal_heavy", Vector2(2300, 3350)],
	]
	for entry in expected:
		var camp = by_id.get(entry[0])
		ok(camp != null and is_instance_valid(camp), "有实例 %s" % entry[0])
		if camp == null or not is_instance_valid(camp):
			continue
		eq(String(camp.camp_key), entry[1], "%s 用的营地" % entry[0])
		near(camp.global_position.x, entry[2].x, 0.01, "%s x 坐标" % entry[0])
		near(camp.global_position.y, entry[2].y, 0.01, "%s y 坐标" % entry[0])
	World.reset()


func test_level_overrides_apply_to_both_ais() -> void:
	var bases: Dictionary = LevelBuilder.build_level("tutorial")
	await frames(2)
	eq(bases["enemy"]["ai"], null, "教学关：敌军使用关卡驻军而非经济 AI")
	eq(bases["enemy"]["army"], null, "教学关：敌军使用波次导演")
	var waves: Dictionary = bases["enemy"]["wave_controller"].snapshot()
	eq(waves["scheduled_count"], 5, "教学关预设五波")
	eq(waves["waves"]["w_0300"]["launch_at"], 180.0, "教学关首波 3:00 那波")
	World.reset()
	bases = LevelBuilder.build_level("boss")
	await frames(2)
	var enemy_ai = bases["enemy"]["ai"]
	var enemy_brain: ArmyBrainScript = bases["enemy"]["army"]
	eq(bases["enemy"]["player"].gold, 800, "Boss 关：敌方开局 800 金")
	near(bases["enemy"]["player"].income_mult, 1.35, 0.001, "Boss 关：敌方收入 1.35 倍")
	near(bases["ally"]["player"].income_mult, 1.1, 0.001, "Boss 关：友方收入 1.1 倍")
	eq(enemy_ai.target_workers, 10, "Boss 关：敌方养 10 个农民（6 采金 4 砍树，V4-02 起；原来是 14）")
	near(enemy_ai.think_interval, 1.6, 0.001, "Boss 关：敌方想得更快")
	eq(enemy_brain.attack_size, 999, "Boss 关：敌方不自行出击，进攻交给波次导演")
	eq(enemy_brain.attack_size_t2, 999, "Boss 关：二本之后也不自行出击")
	# 升二本时用的也是覆盖后的上限
	eq(enemy_ai.army_cap, 16, "Boss 关：敌方一本上限 16")
	EventBus.tier_changed.emit(bases["enemy"]["player"].id, 2)
	eq(enemy_ai.army_cap, 30, "Boss 关：敌方二本上限 30")
	eq(enemy_brain.attack_size, 999, "Boss 关：升二本后仍然不自行出击（覆盖值）")
	eq(bases["ally"]["army"].attack_size, 6, "友方还是一本门槛")
	EventBus.tier_changed.emit(bases["ally"]["player"].id, 2)
	eq(bases["ally"]["army"].attack_size, 10, "友方升二本后门槛 10（默认值）")
	World.reset()


func test_camps_are_off_the_routes_in_every_level() -> void:
	# 三关都是 explicit 布局（V3-03）：真实寻路的路线，营地圈离路线至少 32 像素
	for key in LevelBuilder.level_keys():
		var bases: Dictionary = LevelBuilder.build_level(key)
		var level: Dictionary = bases["level"]
		eq(String(level.get("camp_layout", "")), "explicit", "%s 是 explicit 布局" % key)
		var routes: Array = []
		if level.has("enemy_layout"):
			for route_cfg: Dictionary in level["enemy_layout"]["routes"]:
				var steps := PackedVector2Array()
				for raw in route_cfg["waypoints"]:
					steps.append(Vector2(raw[0], raw[1]))
				steps.append(bases["ally"]["hall"].approach_point(steps[-1], 22.0))
				for start in route_cfg["entry"]:
					var origin := Vector2(start[0], start[1])
					var route := PathGrid.find_path(origin, steps[0])
					ok(not route.is_empty(), "教学关：出兵入口能到首个路点")
					route.insert(0, origin)
					routes.append(route)
				for i in range(1, steps.size()):
					var route := PathGrid.find_path(steps[i - 1], steps[i])
					ok(not route.is_empty(), "教学关：波次路点之间有路")
					route.insert(0, steps[i - 1])
					routes.append(route)
		else:
			# 3 条真实路线：双方大厅外侧→集结点、友方集结点→敌方大厅外侧（V2-05）
			var ally_rally := _normalize_rally(bases["ally"]["army"].rally_point)
			var enemy_rally := _normalize_rally(bases["enemy"]["army"].rally_point)
			var ally_out: Vector2 = bases["ally"]["hall"].approach_point(ally_rally, 22.0)
			var enemy_out: Vector2 = bases["enemy"]["hall"].approach_point(enemy_rally, 22.0)
			for p in [[ally_out, ally_rally], [enemy_out, enemy_rally], [ally_rally, enemy_out]]:
				var route: PackedVector2Array = PathGrid.find_path(p[0], p[1])
				ok(route.size() >= 2, "%s：路线有路" % key)
				routes.append(route)
		for camp in World.camps:
			var nearest := INF
			for route in routes:
				for i in route.size() - 1:
					nearest = minf(nearest, camp.global_position.distance_to(
						Geometry2D.get_closest_point_to_segment(camp.global_position, route[i], route[i + 1])))
			var clearance: float = nearest - camp.arena_radius
			ok(clearance >= 32.0, "%s：%s 的圈离行军路线 %.0f 像素" % [key, camp.name_cn, clearance])
		World.reset()


## 集结锚若落在实心格，归一化到最近空格心（V2-05）
func _normalize_rally(pos: Vector2) -> Vector2:
	var cell := PathGrid.to_cell(pos)
	if PathGrid.is_solid(cell):
		cell = PathGrid.nearest_free_cell(cell)
	return PathGrid.cell_center(cell)


func _open_game(level_key: String):
	var inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	inst.level_key = level_key
	inst.round_seed_override = 47   # 本局种子定死（V3-03，总览 3.1）
	tree.root.add_child(inst)
	await frames(2)
	return inst


func test_enemy_hall_falling_wins_the_level() -> void:
	var game = await _open_game("tutorial")
	ok(not game.ended, "刚开始没结束")
	eq(game.level["key"], "tutorial", "按指定的关卡加载")
	eq(World.camps.size(), 6, "教学关有 6 个营地（V4-03 起）")
	game.side("enemy")["hall"].destroy(game.hero)
	await wait_until(func() -> bool: return endings.size() > 0, 120)
	eq(endings, ["victory"], "敌方主基地被拆：胜利")
	ok(game.ended, "关卡标记为已结束")
	var stats: Dictionary = game.get_result_stats()
	eq(int(stats["camps_total"]), 6, "结算里的营地总数")
	eq(int(stats["hero_level"]), 1, "结算里的英雄等级")
	eq(String(stats["hero_name"]), "大法师", "结算里的英雄名字")
	await seconds(1.0)
	eq(endings.size(), 1, "只发一次 level_ended")
	game.free()
	World.reset()


func test_ally_hall_falling_loses_the_level() -> void:
	var game = await _open_game("standard")
	await seconds(1.5)
	eq(endings.size(), 0, "主基地都在：不会结束")
	game.side("ally")["hall"].destroy(null)
	await wait_until(func() -> bool: return endings.size() > 0, 120)
	eq(endings, ["defeat"], "友方主基地被拆：失败")
	game.free()
	World.reset()


func test_result_counts_hero_kills() -> void:
	var game = await _open_game("tutorial")
	var victim = World.spawn_unit("nt_gnoll", World.neutral_player(), game.hero.global_position + Vector2(60, 0))
	await frames(1)
	victim.take_damage(99999.0, game.hero, "spell", true)
	await frames(1)
	eq(int(game.get_result_stats()["kills"]), 1, "英雄杀的算进击杀")
	var other = World.spawn_unit("nt_gnoll", World.neutral_player(), game.hero.global_position + Vector2(80, 0))
	await frames(1)
	other.take_damage(99999.0, null, "spell", true)
	await frames(1)
	eq(int(game.get_result_stats()["kills"]), 1, "不是英雄杀的不算")
	eq(int(game.get_result_stats()["camps_total"]), 6, "营地总数")
	game.free()
	World.reset()


func test_army_and_creeps_ignore_each_other_until_provoked() -> void:
	var camp = World.spawn_camp("camp_normal_medium", Vector2(800, 800))
	await frames(2)
	var soldier = World.spawn_unit("hu_footman", ally, Vector2(950, 800))
	await seconds(2.5)
	near(soldier.hp, soldier.max_hp(), 0.01, "AI 的兵走到守卫跟前，守卫不主动打")
	ok(soldier.attack_target == null, "AI 的兵也不主动打野怪")
	# 被打了会还手（V3-03：守卫站固定摆法，打离步兵最近的那个守卫）
	var guard = camp.guards[0]
	for g in camp.guards:
		if g.global_position.distance_to(soldier.global_position) < guard.global_position.distance_to(soldier.global_position):
			guard = g
	soldier.issue_attack(guard)
	await wait_until(func() -> bool: return is_instance_valid(guard) and guard.attack_target == soldier, 120)
	ok(is_instance_valid(guard) and guard.attack_target == soldier, "步兵打守卫，守卫还手")
	# 点名之后守卫见谁打谁。
	# V3-03：托管守卫会把攻击者共享给全营（legacy 只有挨打的那只还手），
	# 先让上一段还手的步兵退场、守卫回巢，再点名看新目标
	var soldier2 = World.spawn_unit("hu_footman", ally, Vector2(680, 800))
	await frames(1)
	soldier2.hold_position()
	soldier.take_damage(99999.0, null, "spell", true)
	ok(await wait_until(func() -> bool:
		for g in camp.guards:
			if is_instance_valid(g) and not g.dead and (g.attack_target != null or g.camp_guard_returning):
				return false
		return true, 240), "守卫脱战回巢")
	camp.provoke()
	ok(camp.guards.size() >= 1 and camp.guards[0].provoked, "点名后守卫被标记")
	await wait_until(func() -> bool: return is_instance_valid(soldier2) and soldier2.hp < soldier2.max_hp() - 0.5, 240)
	ok(is_instance_valid(soldier2) and soldier2.hp < soldier2.max_hp() - 0.5, "点名后守卫主动打 AI 的兵")


func test_brain_does_not_defend_against_a_nearby_camp() -> void:
	# 营地摆在基地 400 像素内：没点名的野怪不算威胁
	var hall = World.spawn_building("hu_town_hall", ally, Rect2i(20, 20, 4, 4), 1.0)
	var camp = World.spawn_camp("camp_normal_medium", hall.center() + Vector2(300, 0))
	var brain: ArmyBrainScript = ArmyBrainScript.new()
	brain.configure(ally, hall, hall.center() + Vector2(200, 200))
	World.add_level_node(brain)
	_squad(ally, "hu_footman", 3, hall.center() + Vector2(0, 200))
	await seconds(2.5)
	eq(brain.state, ArmyBrainScript.State.GATHER, "附近的营地不会让部队去防守")
	ok(brain._threat_point() == null, "野怪不算基地威胁")
	eq(camp.alive_guard_count(), 4, "守卫一个没少")
	# 英雄走到基地附近才算威胁之外的事；敌人来了还是要防守
	var invader = World.spawn_unit("or_grunt", enemy, hall.center() + Vector2(250, 0))
	invader.issue_attack(hall)
	await wait_until(func() -> bool: return brain.state == ArmyBrainScript.State.DEFEND, 120)
	eq(brain.state, ArmyBrainScript.State.DEFEND, "真正的敌人来了照常防守")
	# 进攻信号点在营地上：点名
	invader.take_damage(99999.0, null, "spell", true)
	await seconds(7.0)
	_squad(ally, "hu_footman", 3, hall.center() + Vector2(0, 220))
	EventBus.ally_signal.emit("attack", camp.global_position)
	await frames(2)
	ok(camp.guards[0].provoked, "进攻信号点在营地上：守卫被点名")
	eq(brain.state, ArmyBrainScript.State.ATTACK, "部队进攻信号点")


func _squad(player: PlayerState, key: String, n: int, near: Vector2) -> void:
	for i in n:
		World.spawn_unit(key, player, near + Vector2((i % 4) * 40.0 - 60.0, (i / 4) * 40.0))


func test_workers_survive_losing_their_hall() -> void:
	var bases: Dictionary = LevelBuilder.build_level("standard")
	var hall = bases["ally"]["hall"]
	await seconds(4.0)
	var busy := 0
	for u in World.alive_units_of(bases["ally"]["player"]):
		if u.stats.kind == "worker" and u.is_busy():
			busy += 1
	ok(busy >= 4, "测试前提：农民在采集（%d 个）" % busy)
	hall.destroy(null)
	await seconds(3.0)
	# 引擎报错会被测试运行器算成失败：这里只需要跑过这几秒不报错
	var workers := 0
	for u in World.alive_units_of(bases["ally"]["player"]):
		if u.stats.kind == "worker":
			workers += 1
	eq(workers, 5, "主基地没了，农民还在")
	World.reset()
