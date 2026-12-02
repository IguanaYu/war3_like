extends "res://tests/support/test_case.gd"
## PR6 验收（中立营地）：数据和染色、守卫的中立阵营和活动范围、野怪回血、
## 清营只算一次、四类奖励、奖励归清营一方、援军的周期和上限、开发地图上的营地不挡主路。

const LevelBuilder := preload("res://scripts/systems/level_builder.gd")

const MAP := Rect2(0, 0, 1600, 1600)
const CAMP_POS := Vector2(800, 800)
const TROLL_KIND := "merc_troll"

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


## 造一个营地，再造一个属于 killer_team 的步兵站在 500 像素外，杀守卫时当击杀者
func _make_camp(key: String, killer_team: PlayerState) -> Dictionary:
	var camp = World.spawn_camp(key, CAMP_POS)
	var killer = World.spawn_unit("hu_footman", killer_team, CAMP_POS + Vector2(500, 0))
	await frames(2)
	return {"camp": camp, "killer": killer}


## 把营地的守卫全部杀掉
func _clear(camp, killer) -> void:
	for g in camp.guards.duplicate():
		g.take_damage(99999.0, killer, "spell", true)
	await frames(2)


func _count_trolls() -> int:
	var n := 0
	for u in World.alive_units_of(ally):
		if u.stats.key == TROLL_KIND:
			n += 1
	return n


func _first_troll():
	for u in World.alive_units_of(ally):
		if u.stats.key == TROLL_KIND:
			return u
	return null


## 点到折线的最近距离
func _distance_to_route(pos: Vector2, route: PackedVector2Array) -> float:
	var best := INF
	for i in route.size() - 1:
		var closest := Geometry2D.get_closest_point_to_segment(pos, route[i], route[i + 1])
		best = minf(best, pos.distance_to(closest))
	return best


func test_camp_data_loads() -> void:
	eq(DataRegistry.load_errors.size(), 0, "数据文件都存在且能解析")
	eq(DataRegistry.camp_keys(), ["boss_camp", "gnoll_camp", "ruin", "troll_tribe", "v2_gnoll_scouts", "v2_ogre_valley", "v2_troll_watch"], "七个营地")
	for key in ["nt_gnoll", "nt_gnoll_warden", "nt_troll", "nt_ogre", "nt_ogre_lord"]:
		eq(DataRegistry.get_unit(key).kind, "creep", "%s 是野怪" % key)
	eq(DataRegistry.get_unit(TROLL_KIND).kind, "unit", "巨魔援军算部队")
	ok(not DataRegistry.fighter_keys("human").has(TROLL_KIND) and not DataRegistry.fighter_keys("orc").has(TROLL_KIND),
		"援军不在任何势力的兵种表里（AI 不会去造它）")
	near(DataRegistry.get_unit("nt_gnoll").tint.r, Color("#a07a48").r, 0.001, "豺狼人的染色读到了")
	near(DataRegistry.get_unit("nt_troll").tint.a, 0.0, 0.001, "没写染色的是透明的（不染）")
	eq(DataRegistry.get_camp("gnoll_camp").get("kind", ""), "economy", "豺狼人营地是经济型")
	eq(DataRegistry.get_camp("troll_tribe").get("kind", ""), "reinforce", "巨魔部落是援军型")
	eq(DataRegistry.get_camp("ruin").get("kind", ""), "tech", "废墟是科技型")
	eq(DataRegistry.get_camp("boss_camp").get("kind", ""), "boss", "食人魔营地是首领型")


func test_camp_spawns_neutral_guards() -> void:
	ok(World.player_of_team(World.TEAM_NEUTRAL) == null, "没有营地时没有野怪阵营")
	eq(World.camps.size(), 0, "一开始没有营地")
	var camp = World.spawn_camp("gnoll_camp", CAMP_POS)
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
	var camp = World.spawn_camp("gnoll_camp", CAMP_POS)
	await frames(2)
	var passerby = World.spawn_unit("hu_footman", ally, CAMP_POS + Vector2(500, 0))
	await seconds(1.5)
	near(passerby.hp, passerby.max_hp(), 0.01, "从 500 像素外路过不会被打")
	for g in camp.guards:
		ok(g.global_position.distance_to(CAMP_POS) < 120.0, "守卫没有追出去")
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
	# 目标一下子跑出追击范围：守卫回到营地
	hero.teleport_to(CAMP_POS + Vector2(900, 0))
	passerby.teleport_to(CAMP_POS + Vector2(900, 200))
	await wait_until(func() -> bool:
		for g in camp.guards:
			if is_instance_valid(g) and g.global_position.distance_to(CAMP_POS) > 110.0:
				return false
		return true, 600)
	var far := 0
	for g in camp.guards:
		if is_instance_valid(g) and g.global_position.distance_to(CAMP_POS) > 110.0:
			far += 1
	eq(far, 0, "守卫都回到了营地（最多追 320 像素）")
	eq(camp.alive_guard_count(), 4, "守卫没死也不会再生成")


func test_idle_creeps_regenerate() -> void:
	var camp = World.spawn_camp("gnoll_camp", CAMP_POS)
	await frames(2)
	var guard = camp.guards[0]
	near(guard.max_hp(), 400.0, 0.001, "测试前提：豺狼人 400 血")
	guard.take_damage(300.0, null, "spell", true)
	near(guard.hp, 100.0, 0.01, "测试前提：打掉 300 血")
	await seconds(3.0)
	ok(guard.hp > 115.0 and guard.hp < 135.0, "待命时每秒回 2%% 最大血量（3 秒约 24 点）：%.0f" % guard.hp)
	await wait_until(func() -> bool: return guard.hp >= guard.max_hp() - 0.01, 2400)
	near(guard.hp, guard.max_hp(), 0.01, "过一会儿回满")


func test_economy_camp_pays_once() -> void:
	var made = await _make_camp("gnoll_camp", ally)
	var camp = made["camp"]
	var gold_before: int = ally.gold
	var lumber_before: int = ally.lumber
	near(ally.income_mult, 1.0, 0.001, "测试前提：收入倍率是 1")
	await _clear(camp, made["killer"])
	ok(camp.is_captured, "守卫全灭就算清营")
	ok(camp.captured_by == ally, "清营的是友方")
	eq(ally.gold, gold_before + 300, "拿到 300 金")
	eq(ally.lumber, lumber_before + 100, "拿到 100 木")
	near(ally.income_mult, 1.2, 0.001, "采集收入 +20%")
	eq(captured_camps.size(), 1, "发了一次 camp_captured")
	ok(feedbacks.size() >= 1 and String(feedbacks[feedbacks.size() - 1].get("title", "")).contains("豺狼人营地"), "有清营战报：%s" % str(feedbacks))
	await seconds(5.0)
	eq(camp.guards.size(), 0, "营地不刷新守卫")
	# 没有守卫之后再报死亡，不会重复给奖励
	camp._on_unit_died(made["killer"], made["killer"])
	eq(ally.gold, gold_before + 300, "不会重复给奖励")
	eq(captured_camps.size(), 1, "camp_captured 只发一次")


func test_reward_goes_to_the_side_that_cleared_it() -> void:
	var made = await _make_camp("gnoll_camp", enemy)
	var ally_gold: int = ally.gold
	await _clear(made["camp"], made["killer"])
	ok(made["camp"].captured_by == enemy, "敌方清的营")
	eq(enemy.gold, 5000 + 300, "金归敌方")
	eq(ally.gold, ally_gold, "友方一分没有")
	var last: Dictionary = feedbacks[feedbacks.size() - 1]
	var has_enemy := false
	for line in last.get("lines", []):
		if String(line.get("audience", "")) == "enemy":
			has_enemy = true
	ok(feedbacks.size() >= 1 and has_enemy, "战报里写的是敌方：%s" % str(feedbacks))


func test_no_reward_when_nobody_killed_the_last_guard() -> void:
	var camp = World.spawn_camp("gnoll_camp", CAMP_POS)
	await frames(2)
	for g in camp.guards.duplicate():
		g.take_damage(99999.0, null, "spell", true)
	await frames(2)
	ok(camp.is_captured, "也算清营")
	ok(camp.captured_by == null, "但没有人领奖")
	eq(ally.gold, 5000, "友方没有奖励")
	eq(enemy.gold, 5000, "敌方也没有")
	eq(captured_camps.size(), 1, "camp_captured 照样发（界面要更新）")
	eq(feedbacks.size(), 1, "未归属营地也发一条战报")
	eq(String(feedbacks[0].get("kind", "")), "camp_capture", "是清营战报")


func test_camp_falls_only_when_every_guard_is_dead() -> void:
	var made = await _make_camp("gnoll_camp", ally)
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
	eq(ally.gold, 5300, "这时才给奖励")


func test_reinforce_camp_sends_trolls_on_a_timer() -> void:
	var hall = World.spawn_building("hu_town_hall", ally, Rect2i(10, 10, 4, 4), 1.0)
	hall.rally_point = Vector2(1000, 400)
	var made = await _make_camp("troll_tribe", ally)
	var camp = made["camp"]
	await _clear(camp, made["killer"])
	ok(camp.is_captured, "巨魔部落清掉了")
	eq(_count_trolls(), 0, "先等一个周期才有援军")
	var food_before: int = ally.food_used
	await seconds(46.0)
	eq(_count_trolls(), 2, "45 秒后来了 2 个巨魔")
	ok(ally.food_used == food_before, "援军不占人口")
	var troll = _first_troll()
	ok(troll.player == ally and troll.stats.kind == "unit", "巨魔援军是友方的部队")
	await seconds(3.0)
	ok(_first_troll().global_position.distance_to(Vector2(1000, 400)) < 140.0, "援军到主基地后会去集结点")
	await seconds(42.0)
	eq(_count_trolls(), 4, "90 秒后 4 个")
	await seconds(46.0)
	eq(_count_trolls(), 6, "135 秒后 6 个（上限）")
	await seconds(46.0)
	eq(_count_trolls(), 6, "到了上限就不再来")
	# 死了几个，下一波会补
	_first_troll().take_damage(99999.0, null, "spell", true)
	_first_troll().take_damage(99999.0, null, "spell", true)
	await seconds(46.0)
	eq(_count_trolls(), 6, "补回到上限")


func test_tech_camp_upgrades_the_hall_or_researches() -> void:
	var hall = World.spawn_building("hu_town_hall", ally, Rect2i(10, 10, 4, 4), 1.0)
	var killer = World.spawn_unit("hu_footman", ally, CAMP_POS + Vector2(500, 0))
	await frames(2)
	eq(ally.tier, 1, "测试前提：友方是一本")
	var first = World.spawn_camp("ruin", CAMP_POS)
	await frames(2)
	await _clear(first, killer)
	eq(ally.tier, 2, "清掉废墟：立刻升到二本")
	eq(hall.stats.key, "hu_keep", "主基地变成了主堡")
	eq(ally.gold, 5000, "免费")
	eq(ally.lumber, 5000, "没花木头")
	# 已经是二本：再清一个废墟就变成免费研究
	var second = World.spawn_camp("ruin", CAMP_POS + Vector2(0, 600))
	await frames(2)
	await _clear(second, killer)
	eq(ally.upgrade_level("attack"), 1, "攻击升级 +1 级")
	eq(ally.upgrade_level("armor"), 1, "护甲升级 +1 级")
	eq(ally.gold, 5000, "还是没花钱")
	near(killer.get_armor(), killer.stats.armor + 2.0, 0.001, "已经在场上的单位也吃到护甲升级")


func test_boss_camp_pays_gold_and_hero_stats() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(300, 300))
	await frames(2)
	var stats: HeroStats = hero.hero_stats
	var strength_before: float = hero.strength
	var hp_before: float = hero.max_hp()
	var mana_before: float = hero.max_mana()
	var made = await _make_camp("boss_camp", ally)
	await _clear(made["camp"], made["killer"])
	eq(ally.gold, 5000 + 500, "拿到 500 金")
	# 清营的 400 经验刚好够升到 2 级，所以三围里还带着升级的成长
	eq(hero.level, 2, "测试前提：英雄升到了 2 级")
	near(hero.strength, strength_before + stats.strength_growth + 3.0, 0.001, "力量 +3（另加升级的成长）")
	near(hero.agility, stats.agility + stats.agility_growth + 3.0, 0.001, "敏捷 +3（另加升级的成长）")
	near(hero.intelligence, stats.intelligence + stats.intelligence_growth + 3.0, 0.001, "智力 +3（另加升级的成长）")
	near(hero.max_hp(), hp_before + stats.strength_growth * 25.0 + 75.0, 0.001, "血上限 +75（另加升级的成长）")
	near(hero.max_mana(), mana_before + stats.intelligence_growth * 15.0 + 45.0, 0.001, "法上限 +45（另加升级的成长）")
	near(hero.hp, hero.max_hp(), 0.01, "满血的时候加属性还是满血")


func test_camp_xp_goes_to_the_capturing_sides_heroes() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(300, 300))
	var foe_hero = World.spawn_unit("hu_mountain_king", enemy, Vector2(300, 1300))
	await frames(2)
	var made = await _make_camp("gnoll_camp", ally)
	await frames(1)
	var xp_before: float = hero.xp
	await _clear(made["camp"], made["killer"])
	near(hero.xp, xp_before + 120.0, 0.001, "清营的 120 经验给了友方英雄（他离得很远，击杀经验不算）")
	near(foe_hero.xp, 0.0, 0.001, "敌方英雄没有")
	# 倒下的英雄拿不到
	hero.take_damage(99999.0, null, "spell", true)
	var second = World.spawn_camp("gnoll_camp", CAMP_POS + Vector2(0, 600))
	await frames(2)
	await _clear(second, made["killer"])
	near(hero.xp, xp_before + 120.0, 0.001, "倒下时清营，经验不给")


func test_dev_map_places_camps_off_the_army_route() -> void:
	var bases: Dictionary = LevelBuilder.build_dev_level()
	eq(bases["camps"].size(), 8, "开发地图上有 8 个营地（4 种各 2 个）")
	eq(World.camps.size(), 8, "都登记了")
	var kinds := {}
	var by_key := {}
	var anchors := {
		"ally_rally": bases["ally"]["army"].rally_point, "enemy_rally": bases["enemy"]["army"].rally_point,
		"ally_hall": bases["ally"]["hall"].center(), "enemy_hall": bases["enemy"]["hall"].center(),
	}
	# 两个基地、两个集结点两两之间的路都算行军路线
	var names: Array = anchors.keys()
	var routes: Array = []
	for i in names.size():
		for j in range(i + 1, names.size()):
			var route: PackedVector2Array = PathGrid.find_path(anchors[names[i]], anchors[names[j]])
			ok(route.size() >= 2, "%s 到 %s 有路" % [names[i], names[j]])
			routes.append(route)
	for camp in World.camps:
		kinds[camp.kind] = true
		by_key[camp.camp_key] = int(by_key.get(camp.camp_key, 0)) + 1
		for rally in [anchors["ally_rally"], anchors["enemy_rally"]]:
			ok(camp.global_position.distance_to(rally) >= 400.0, "%s 离集结点够远" % camp.name_cn)
		var nearest := INF
		for route in routes:
			nearest = minf(nearest, _distance_to_route(camp.global_position, route))
		ok(nearest >= 450.0, "%s 不在行军路线上（最近 %.0f 像素）" % [camp.name_cn, nearest])
		var mirrored: Vector2 = Vector2(2560.0, 1920.0) - camp.global_position
		var has_mirror := false
		for other in World.camps:
			if other == camp:
				continue
			ok(camp.global_position.distance_to(other.global_position) >= 450.0, "%s 和 %s 隔得够远" % [camp.name_cn, other.name_cn])
			if other.camp_key == camp.camp_key and other.global_position.distance_to(mirrored) < 1.0:
				has_mirror = true
		ok(has_mirror, "%s 在敌方那一侧有一个镜像" % camp.name_cn)
		for g in camp.guards:
			ok(PathGrid.has_path(g.global_position, anchors["ally_rally"]), "%s 的守卫所在的位置和外界连通" % camp.name_cn)
	eq(kinds.size(), 4, "四种营地都有")
	for key in ["gnoll_camp", "ruin", "boss_camp", "troll_tribe"]:
		eq(by_key.get(key, 0), 2, "%s 有 2 个" % key)
	World.reset()


func test_main_scene_lists_camps() -> void:
	# PR7 起调试文字换成了 HUD：营地进度在右上角那一行
	var inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	tree.root.add_child(inst)
	await frames(6)
	var hud = inst.get_node("Hud")
	ok(hud.camp_label.text.contains("营地 已清 0 / 8"), "HUD 上的营地进度：%s" % hud.camp_label.text)
	ok(hud.camp_label.text.contains("还没清"), "还没清任何营地")
	inst.free()
	World.reset()
