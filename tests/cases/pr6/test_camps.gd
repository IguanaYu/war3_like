extends "res://tests/support/test_case.gd"
## PR6 验收（中立营地 → V3-03 据点）：数据和分档、守卫的中立阵营和托管守卫的活动范围、
## 清营只算一次、清营只给经验和玩家的金币（队友的金木不变）、奖励归清营一方、
## 三关 explicit 布局的营地圈不挡行军路线、HUD 的营地进度行。

const LevelBuilder := preload("res://scripts/systems/level_builder.gd")

const MAP := Rect2(0, 0, 1600, 1600)
const CAMP_POS := Vector2(800, 800)

var ally: PlayerState
var enemy: PlayerState
var alerts: Array[String] = []
var captured_camps: Array = []     # 每次清营时记下营地
var feedbacks: Array = []          # 每次清营战报（V2-01）


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 43
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	alerts = []
	captured_camps = []
	feedbacks = []
	listen(EventBus.alert, func(message: String, _pos: Vector2) -> void:
		alerts.append(message))
	listen(EventBus.camp_captured, func(camp: Node) -> void:
		captured_camps.append(camp))
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void:
		feedbacks.append(payload))


## 造一个营地，再造一个属于 killer_team 的步兵站在追击边界内（60 像素），
## 杀守卫时当击杀者。托管守卫挡圈外伤害，击杀者必须进圈
func _make_camp(key: String, killer_team: PlayerState) -> Dictionary:
	var camp = World.spawn_camp(key, CAMP_POS)
	var killer = World.spawn_unit("hu_footman", killer_team, CAMP_POS + Vector2(60, 0))
	await frames(2)
	return {"camp": camp, "killer": killer}


## 把营地的守卫全部杀掉
func _clear(camp, killer) -> void:
	for g in camp.guards.duplicate():
		g.take_damage(99999.0, killer, "spell", true)
	await frames(2)


## 点到折线的最近距离
func _distance_to_route(pos: Vector2, route: PackedVector2Array) -> float:
	var best := INF
	for i in route.size() - 1:
		var closest := Geometry2D.get_closest_point_to_segment(pos, route[i], route[i + 1])
		best = minf(best, pos.distance_to(closest))
	return best


## 集结锚若落在实心格，归一化到最近空格心（V2-05）
func _normalize_rally(pos: Vector2) -> Vector2:
	var cell := PathGrid.to_cell(pos)
	if PathGrid.is_solid(cell):
		cell = PathGrid.nearest_free_cell(cell)
	return PathGrid.cell_center(cell)


func test_camp_data_loads() -> void:
	eq(DataRegistry.load_errors.size(), 0, "数据文件都存在且能解析")
	eq(DataRegistry.camp_keys(), ["camp_lab_heavy", "camp_mercenary_medium", "camp_mine_medium",
		"camp_normal_heavy", "camp_normal_light", "camp_normal_medium", "camp_shop_heavy", "camp_shop_medium"],
		"八个据点，按字母排")
	for key in ["nt_gnoll", "nt_gnoll_warden", "nt_troll", "nt_ogre", "nt_ogre_lord", "nt_v2_gnoll_scout"]:
		eq(DataRegistry.get_unit(key).kind, "creep", "%s 是野怪" % key)
	ok(not DataRegistry.units.has("merc_troll"), "巨魔援军不再存在（units 段删掉了）")
	near(DataRegistry.get_unit("nt_gnoll").tint.r, Color("#a07a48").r, 0.001, "豺狼人的染色读到了")
	near(DataRegistry.get_unit("nt_troll").tint.a, 0.0, 0.001, "没写染色的是透明的（不染）")
	eq(DataRegistry.get_camp("camp_normal_light").get("type", ""), "normal", "斥候营是普通营地")
	eq(DataRegistry.get_camp("camp_normal_light").get("tier", ""), "light", "斥候营是轻档")
	eq(DataRegistry.get_camp("camp_normal_medium").get("type", ""), "normal", "豺狼人营地是普通营地")
	eq(DataRegistry.get_camp("camp_normal_medium").get("tier", ""), "medium", "豺狼人营地是中档")
	eq(DataRegistry.get_camp("camp_normal_heavy").get("type", ""), "normal", "食人魔山谷是普通营地")
	eq(DataRegistry.get_camp("camp_normal_heavy").get("tier", ""), "heavy", "食人魔山谷是重档")
	eq(DataRegistry.get_camp("camp_shop_medium").get("type", ""), "hero_shop", "英雄商店是商店")
	eq(DataRegistry.get_camp("camp_shop_heavy").get("type", ""), "hero_shop", "重档英雄商店也是商店")
	eq(DataRegistry.get_camp("camp_mercenary_medium").get("type", ""), "mercenary", "雇佣兵营地是雇佣兵")
	eq(DataRegistry.get_camp("camp_lab_heavy").get("type", ""), "lab", "地精实验室是实验室")
	eq(DataRegistry.get_camp("camp_mine_medium").get("type", ""), "mine", "废弃金矿是分矿")


func test_camp_spawns_neutral_guards() -> void:
	ok(World.player_of_team(World.TEAM_NEUTRAL) == null, "没有营地时没有野怪阵营")
	eq(World.camps.size(), 0, "一开始没有营地")
	var camp = World.spawn_camp("camp_normal_medium", CAMP_POS)
	await frames(2)
	eq(World.camps.size(), 1, "营地登记在 World 里")
	eq(camp.guards.size(), 4, "3 个豺狼人 + 1 个卫兵")
	eq(camp.alive_guard_count(), 4, "四个守卫都活着")
	ok(not camp.is_captured, "还没被清")
	var neutral := World.neutral_player()
	ok(neutral != null and neutral.team == World.TEAM_NEUTRAL, "有了野怪阵营")
	ok(World.neutral_player() == neutral, "野怪阵营只有一个")
	var tinted := 0
	for g in camp.guards:
		ok(g.player == neutral, "守卫属于野怪阵营")
		ok(World.is_hostile(g.player, ally) and World.is_hostile(g.player, enemy), "野怪和双方都敌对")
		ok(g.global_position.distance_to(CAMP_POS) < 120.0, "守卫站在营地边上")
		if g.stats.key == "nt_gnoll":
			tinted += 1
			near(g.body_sprite.modulate.r, Color("#a07a48").r, 0.001, "豺狼人的贴图被染成土黄色")
			near(g.body_sprite.modulate.a, 1.0, 0.001, "染色是不透明的")
	eq(tinted, 3, "三个染色的豺狼人")
	eq(ally.food_used, 0, "野怪不占友方人口")


func test_guards_hold_their_ground_and_chase_only_so_far() -> void:
	var camp = World.spawn_camp("camp_normal_medium", CAMP_POS)
	await frames(2)
	var passerby = World.spawn_unit("hu_footman", ally, CAMP_POS + Vector2(500, 0))
	await seconds(1.5)
	near(passerby.hp, passerby.max_hp(), 0.01, "从 500 像素外路过不会被打")
	for g in camp.guards:
		ok(g.global_position.distance_to(CAMP_POS) < 120.0, "守卫守在站位上")
	# AI 的部队走到跟前也不会被打：营地是留给英雄清的，野怪不主动打 AI 的部队（PR7）
	passerby.teleport_to(CAMP_POS + Vector2(150, 0))
	await seconds(2.0)
	near(passerby.hp, passerby.max_hp(), 0.01, "AI 的部队走到 150 像素内，守卫也不主动打")
	eq(camp.guards.size(), 4, "步兵也没有主动去打野怪")
	# 英雄走近到 150 像素：守卫围上来打
	var hero = World.spawn_unit("hu_archmage", ally, CAMP_POS + Vector2(600, 0))
	await frames(1)
	hero.teleport_to(CAMP_POS + Vector2(150, 0))
	await wait_until(func() -> bool: return hero.hp < hero.max_hp() - 1.0, 120)
	ok(hero.hp < hero.max_hp() - 1.0, "英雄靠近营地会被守卫攻击")
	# 目标一下子跑出追击边界（320）：守卫脱战回巢。
	# V3-20：回巢不回血。先让英雄停手、等飞着的弹道落地，再亲手打掉一个守卫 30 点血，
	# 回巢以后这一截必须还在
	hero.set_physics_process(false)
	await frames(30)
	var wounded = camp.guards[0]
	wounded.take_damage(30.0, hero, "spell", true)
	var wounded_hp: float = wounded.hp
	ok(wounded_hp < wounded.max_hp() - 0.01, "追击边界内打掉了守卫的血")
	hero.teleport_to(CAMP_POS + Vector2(900, 0))
	passerby.teleport_to(CAMP_POS + Vector2(900, 200))
	ok(await wait_until(func() -> bool:
		for g in camp.guards:
			if is_instance_valid(g) and not g.camp_guard_returning:
				return false
		return true, 120), "目标出界后守卫脱战回巢")
	ok(await wait_until(func() -> bool:
		for g in camp.guards:
			if is_instance_valid(g) and g.global_position.distance_to(CAMP_POS) > 110.0:
				return false
		return true, 600), "守卫都回到了营地（最多追 320 像素）")
	ok(await wait_until(func() -> bool:
		for g in camp.guards:
			if is_instance_valid(g) and g.camp_guard_returning:
				return false
		return true, 240), "守卫都走回了站位")
	var hp_at_post := {}
	for g in camp.guards:
		if is_instance_valid(g):
			hp_at_post[g] = g.hp
	near(wounded.hp, wounded_hp, 0.001, "打掉的那一截还在：回巢不回血")
	await seconds(3.0)
	for g in camp.guards:
		if is_instance_valid(g):
			near(g.hp, hp_at_post[g], 0.001, "回到站位 3 秒以内血量不变（待命也不回血）")
	eq(camp.alive_guard_count(), 4, "守卫没死也不会再生成")


func test_reward_goes_to_the_side_that_cleared_it() -> void:
	var enemy_hero = World.spawn_unit("hu_mountain_king", enemy, Vector2(300, 1300))
	await frames(2)
	var made = await _make_camp("camp_normal_medium", enemy)
	var ally_gold: int = ally.gold
	var ally_lumber: int = ally.lumber
	near(ally.income_mult, 1.0, 0.001, "测试前提：友方收入倍率是 1")
	await _clear(made["camp"], made["killer"])
	ok(made["camp"].captured_by == enemy, "敌方清的营")
	near(enemy_hero.xp, 140.0, 0.001, "清营的 140 经验给了敌方的英雄（他离得很远，击杀经验不算）")
	eq(ally.gold, ally_gold, "友方的金一分没有")
	eq(ally.lumber, ally_lumber, "友方的木一分没有")
	near(ally.income_mult, 1.0, 0.001, "友方的采集倍率没变")
	eq(ally.tier, 1, "友方的主基地没有升级")
	var last: Dictionary = feedbacks[feedbacks.size() - 1]
	var has_ally := false
	for line in last.get("lines", []):
		if String(line.get("audience", "")) == "ally":
			has_ally = true
	ok(feedbacks.size() >= 1 and not has_ally, "战报里没有给友军的行：%s" % str(feedbacks))


func test_no_reward_when_nobody_killed_the_last_guard() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(300, 300))
	var foe_hero = World.spawn_unit("hu_mountain_king", enemy, Vector2(300, 1300))
	await frames(2)
	var camp = World.spawn_camp("camp_normal_medium", CAMP_POS)
	await frames(2)
	# 直接 die(null)：托管守卫挡住空来源的伤害，这里要的就是"死但没人领奖"
	for g in camp.guards.duplicate():
		g.die(null)
	await frames(2)
	ok(camp.is_captured, "也算清营")
	ok(camp.captured_by == null, "但没有人领奖")
	near(hero.xp, 0.0, 0.001, "无归属时友方英雄经验不涨")
	near(foe_hero.xp, 0.0, 0.001, "无归属时敌方英雄经验也不涨")
	eq(ally.gold, 5000, "友方没有奖励")
	eq(enemy.gold, 5000, "敌方也没有")
	eq(captured_camps.size(), 1, "camp_captured 照样发（界面要更新）")
	eq(feedbacks.size(), 1, "未归属营地也发一条战报")
	eq(String(feedbacks[0].get("kind", "")), "camp_capture", "是清营战报")


func test_camp_falls_only_when_every_guard_is_dead() -> void:
	var made = await _make_camp("camp_normal_medium", ally)
	var camp = made["camp"]
	var guards: Array = camp.guards.duplicate()
	for i in 3:
		guards[i].take_damage(99999.0, made["killer"], "spell", true)
	await frames(2)
	ok(not camp.is_captured, "还剩一个守卫：不算清营")
	eq(camp.alive_guard_count(), 1, "还活着一个")
	eq(captured_camps.size(), 0, "没有发 camp_captured")
	eq(ally.gold, 5000, "没有奖励")
	guards[3].take_damage(99999.0, made["killer"], "spell", true)
	await frames(2)
	ok(camp.is_captured, "最后一个也死了：清营")
	eq(captured_camps.size(), 1, "发了 camp_captured")
	eq(ally.gold, 5000, "队友的金木不变（清营只给经验和玩家的金币）")


func test_camp_xp_goes_to_the_capturing_sides_heroes() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(300, 300))
	var foe_hero = World.spawn_unit("hu_mountain_king", enemy, Vector2(300, 1300))
	await frames(2)
	var made = await _make_camp("camp_normal_medium", ally)
	await frames(1)
	var xp_before: float = hero.xp
	await _clear(made["camp"], made["killer"])
	near(hero.xp, xp_before + 140.0, 0.001, "清营的 140 经验给了友方英雄（他离得很远，击杀经验不算）")
	near(foe_hero.xp, 0.0, 0.001, "敌方英雄没有")
	# 倒下的英雄拿不到
	hero.take_damage(99999.0, null, "spell", true)
	var second = World.spawn_camp("camp_normal_medium", CAMP_POS + Vector2(0, 600))
	await frames(2)
	made["killer"].teleport_to(CAMP_POS + Vector2(60, 600))   # 击杀者要进第二个营地的追击边界
	await _clear(second, made["killer"])
	near(hero.xp, xp_before + 140.0, 0.001, "倒下时清营，经验不给")


## 三关都是 explicit 布局（V3-03）：真实寻路的行军路线上，营地圈离路线至少 32 像素
func test_camp_circles_clear_the_routes_in_every_level() -> void:
	for key in LevelBuilder.level_keys():
		var bases: Dictionary = LevelBuilder.build_level(key)
		ok(bases["camps"].size() == World.camps.size() and World.camps.size() > 0, "%s 的营地都登记了" % key)
		var routes: Array = []
		var level: Dictionary = bases["level"]
		if level.has("enemy_layout"):
			# 教学关：波次的出兵路线
			for route_cfg: Dictionary in level["enemy_layout"]["routes"]:
				var steps := PackedVector2Array()
				for raw in route_cfg["waypoints"]:
					steps.append(Vector2(raw[0], raw[1]))
				steps.append(bases["ally"]["hall"].approach_point(steps[-1], 22.0))
				for start in route_cfg["entry"]:
					var origin := Vector2(start[0], start[1])
					var route: PackedVector2Array = PathGrid.find_path(origin, steps[0])
					ok(not route.is_empty(), "%s：出兵入口能到首个路点" % key)
					route.insert(0, origin)
					routes.append(route)
				for i in range(1, steps.size()):
					var route := PathGrid.find_path(steps[i - 1], steps[i])
					ok(not route.is_empty(), "%s：波次路点之间有路" % key)
					route.insert(0, steps[i - 1])
					routes.append(route)
		if bases["enemy"]["army"] != null:
			# 双方大厅外侧→集结点、友方集结点→敌方大厅外侧（V2-05）
			var ally_rally := _normalize_rally(bases["ally"]["army"].rally_point)
			var enemy_rally := _normalize_rally(bases["enemy"]["army"].rally_point)
			var ally_out: Vector2 = bases["ally"]["hall"].approach_point(ally_rally, 22.0)
			var enemy_out: Vector2 = bases["enemy"]["hall"].approach_point(enemy_rally, 22.0)
			for p in [[ally_out, ally_rally], [enemy_out, enemy_rally], [ally_rally, enemy_out]]:
				var route: PackedVector2Array = PathGrid.find_path(p[0], p[1])
				ok(route.size() >= 2, "%s：行军路线有路" % key)
				routes.append(route)
		for camp in World.camps:
			var nearest := INF
			for route in routes:
				nearest = minf(nearest, _distance_to_route(camp.global_position, route))
			var clearance: float = nearest - camp.arena_radius
			ok(clearance >= 32.0, "%s：%s 的圈离行军路线 %.0f 像素" % [key, camp.name_cn, clearance])
			for g in camp.guards:
				ok(PathGrid.has_path(g.global_position, bases["ally"]["hall"].center()), "%s 的守卫所在的位置和外界连通" % camp.name_cn)
		World.reset()


func test_main_scene_lists_camps() -> void:
	# PR7 起调试文字换成了 HUD：营地进度在指令区的信息行（V3-22 起只写数字，连类型的那一行在「友军」面板里）
	var inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	inst.round_seed_override = 43   # 本局种子定死（V3-03，总览 3.1）
	tree.root.add_child(inst)
	await frames(6)
	var hud = inst.get_node("Hud")
	eq(hud.camp_label.text, "营地 0 / 16", "HUD 上的营地进度：%s" % hud.camp_label.text)
	eq(inst.camp_progress_text(), "已清 0 / 16（还没清）", "营地进度连类型：%s" % inst.camp_progress_text())
	inst.free()
	World.reset()
