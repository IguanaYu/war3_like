extends "res://tests/support/test_case.gd"
## V2-05 验收（营地分级与关卡布置）：三关营地数、explicit 布局与路径、配置校验、
## 轻营奖励、中营野战补给、查看字典、signal_radius、蓝图表与实例 ID。

const LevelBuilder := preload("res://scripts/systems/level_builder.gd")

const MAP := Rect2(0, 0, 1600, 1600)
const CAMP_POS := Vector2(800, 800)

var ally: PlayerState
var enemy: PlayerState


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 91
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)


func _make_camp(key: String, killer_team: PlayerState, placement: Dictionary = {}) -> Dictionary:
	var camp = World.spawn_camp(key, CAMP_POS, placement)
	var killer = World.spawn_unit("hu_footman", killer_team, CAMP_POS + Vector2(60, 0))
	await frames(2)
	return {"camp": camp, "killer": killer}


func _clear(camp, killer) -> void:
	for g in camp.guards.duplicate():
		g.take_damage(99999.0, killer, "spell", true)
	await frames(2)


## 三关营地数：教学 3、标准 8、Boss 8；教学是 explicit 三档
func test_build_level_camp_counts() -> void:
	var tut: Dictionary = LevelBuilder.build_level("tutorial")
	eq(tut["camps"].size(), 3, "教学 3 个营地")
	var ids := {}
	var tiers := {}
	for camp in World.camps:
		ids[camp.camp_instance_id] = true
		tiers[camp.data.get("tier", "")] = true
	eq(World.camps.size(), 3, "教学都登记了")
	ok(ids.has("tutorial_scouts") and ids.has("tutorial_trolls") and ids.has("tutorial_ogres"), "三个实例 ID 齐全")
	ok(tiers.has("light") and tiers.has("medium") and tiers.has("heavy"), "轻中重三档都有")
	var first = World.camps[0]
	near(first.global_position.x, 816.0, 0.01, "首营 x 坐标")
	near(first.global_position.y, 1552.0, 0.01, "首营 y 坐标")
	eq(first.blueprint_pool.size(), 6, "首营 6 个蓝图候选")
	World.reset()
	var std: Dictionary = LevelBuilder.build_level("standard")
	eq(std["camps"].size(), 8, "标准 8 个营地")
	World.reset()
	var boss: Dictionary = LevelBuilder.build_level("boss")
	eq(boss["camps"].size(), 8, "Boss 8 个营地")
	World.reset()


## explicit 布局的配置校验：重复 ID、蓝图池数量错误
func test_validate_camp_placements() -> void:
	var level := {
		"key": "t", "camp_layout": "explicit",
		"camps": [
			{"id": "a", "key": "v2_gnoll_scouts", "pos": [800, 800]},
			{"id": "a", "key": "v2_troll_watch", "pos": [500, 500]},
		],
	}
	var errors := LevelBuilder.validate_camp_placements(level)
	ok(not errors.is_empty(), "重复 ID 报错：%s" % str(errors))
	var level2 := {
		"key": "t", "camp_layout": "explicit",
		"camps": [{"id": "a", "key": "v2_gnoll_scouts", "pos": [800, 800], "blueprint_pool": ["x", "y"]}],
	}
	var errors2 := LevelBuilder.validate_camp_placements(level2)
	ok(not errors2.is_empty(), "蓝图池数量错误报错：%s" % str(errors2))


func test_validate_camp_geometry_and_guard_offsets() -> void:
	var level := {"key": "probe", "camp_layout": "explicit",
		"camps": [{"id": "light", "key": "v2_gnoll_scouts", "pos": [800, 800]}]}
	eq(LevelBuilder.validate_camp_placements(level).size(), 0, "模板加合法坐标可布置")
	var slot := PathGrid.to_cell(CAMP_POS + Vector2(32, 0))
	PathGrid.set_solid(slot, true)
	var blocked := LevelBuilder.validate_camp_placements(level)
	ok(" ".join(blocked).contains("guard_offsets[1]"), "守位被岩石占用时明确报告")
	PathGrid.set_solid(slot, false)
	var key := "test_unguarded_camp"
	var invalid := DataRegistry.get_camp("v2_gnoll_scouts").duplicate(true)
	DataRegistry.camps[key] = invalid
	level["camps"][0]["key"] = key
	invalid["guard_offsets"] = [[-32, 0], [-31, 0]]
	var overlapped := LevelBuilder.validate_camp_placements(level)
	ok(" ".join(overlapped).contains("太近"), "距离不足的守位不能部署")
	invalid["guard_offsets"] = [[-32, 0]]
	var incomplete := LevelBuilder.validate_camp_placements(level)
	ok(" ".join(incomplete).contains("guards") or " ".join(incomplete).contains("guard_offsets"), "数量不符不能布置")
	DataRegistry.camps.erase(key)


## 轻营友方最后击杀：+100/+40、采集 +0.05、英雄 +140 XP
func test_light_camp_capture_rewards() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(300, 300))
	await frames(2)
	var gold_before: int = ally.gold
	var lumber_before: int = ally.lumber
	var made = await _make_camp("v2_gnoll_scouts", ally)
	await _clear(made["camp"], made["killer"])
	eq(ally.gold, gold_before + 100, "+100 金")
	eq(ally.lumber, lumber_before + 40, "+40 木")
	near(ally.income_mult, 1.05, 0.001, "采集 +0.05")
	near(hero.xp, 140.0, 0.001, "英雄 +140 XP（远距离无击杀经验）")
	eq(made["camp"].guards.size(), 0, "两个斥候都死了")


## 中营奖励带 field_supply=1（02 通过 camp_captured 读取）
func test_medium_camp_field_supply() -> void:
	var made = await _make_camp("v2_troll_watch", ally)
	eq(int(made["camp"].data.get("reward", {}).get("field_supply", 0)), 1, "中营带野战补给")
	await _clear(made["camp"], made["killer"])
	ok(made["camp"].is_captured, "中营清掉了")


## 查看字典：实例 ID、分级、守卫、奖励行
func test_camp_inspect_details() -> void:
	var made = await _make_camp("v2_gnoll_scouts", ally, {"id": "tutorial_scouts", "blueprint_pool": ["kobold_barracks", "armory", "hero_workshop", "recruiting_post", "field_infirmary", "siege_workshop"]})
	var d: Dictionary = made["camp"].get_inspect_details()
	eq(String(d.get("id", "")), "tutorial_scouts", "实例 ID")
	eq(String(d.get("tier", "")), "light", "轻型")
	eq(String(d.get("tier_label", "")), "轻型", "分级名")
	eq(int(d.get("guard_count", 0)), 2, "两个守卫")
	ok(int(d.get("guard_total", 0)) == 2, "守卫总数 2")
	var lines: Array = d.get("reward_lines", [])
	var joined := "".join(lines)
	ok(joined.contains("+100 金"), "奖励行有金木：%s" % joined)
	ok(joined.contains("三选一"), "奖励行有蓝图：%s" % joined)


## signal_radius：新营地用可见圈，legacy 用 320
func test_signal_radius() -> void:
	var light = World.spawn_camp("v2_gnoll_scouts", CAMP_POS)
	await frames(1)
	eq(light.signal_radius(), 112.0, "轻型营地信号半径 = 可见圈")
	light.queue_free()
	var legacy = World.spawn_camp("gnoll_camp", CAMP_POS)
	await frames(1)
	eq(legacy.signal_radius(), 320.0, "legacy 营地信号半径 = 320")
	legacy.queue_free()


func test_guard_acquires_in_ring_and_respects_signal_expiry() -> void:
	var camp = World.spawn_camp("v2_gnoll_scouts", CAMP_POS)
	var fighter = World.spawn_unit("hu_footman", ally, CAMP_POS + Vector2(0, 134))
	fighter.set_physics_process(false)
	var guard = camp.guards[0]
	camp.provoke()
	await seconds(0.4)
	eq(guard.attack_target, null, "即使点名，攻击目标仍须先进入索敌圈")
	fighter.global_position = CAMP_POS + Vector2(0, 104)
	await seconds(0.4)
	eq(guard.attack_target, fighter, "已点名的守卫会主动攻击进入内圈的步兵")
	GameClock.now = camp._provoked_until - 0.04
	await seconds(0.1)
	ok(not guard.provoked, "90秒后点名结束")
	eq(guard.attack_target, null, "结束后丢掉未经实际还击授权的步兵目标")


func test_leash_and_blocked_slot_return() -> void:
	var camp = World.spawn_camp("v2_gnoll_scouts", CAMP_POS)
	var guard = camp.guards[0]
	var hero = World.spawn_unit("hu_archmage", ally, CAMP_POS + Vector2(-310, 0))
	hero.set_physics_process(false)
	var max_hp: float = guard.max_hp()
	guard.take_damage(35, hero, "spell", true)
	near(guard.hp, max_hp, 0.001, "追击圈外打不掉守卫血")
	hero.global_position = CAMP_POS + Vector2(-198, 0)
	guard.take_damage(35, hero, "spell", true)
	ok(guard.hp < max_hp, "追击圈内实际受击")
	await seconds(0.55)
	eq(guard.attack_target, hero, "内圈外的实际攻击者引来守卫")
	PathGrid.set_solid(PathGrid.to_cell(guard.camp_guard_slot_pos), true)
	hero.global_position = CAMP_POS + Vector2(-320, 0)
	ok(await wait_until(func() -> bool: return guard.camp_guard_returning, 20), "目标脱离后回巢")
	hero.global_position = CAMP_POS + Vector2(-225, 0)
	var hp_before: float = guard.hp
	guard.take_damage(35, hero, "spell", true)
	near(guard.hp, hp_before, 0.001, "回巢途中免伤")
	eq(camp.get_inspect_details()["status"], "resetting", "查看卡显示复位")
	ok(await wait_until(func() -> bool: return not guard.camp_guard_returning, 240), "原槽已堵，守卫能回到备用点")
	near(guard.hp, max_hp, 0.001, "到备用点也会回满")
	ok(not PathGrid.is_solid_at(guard.guard_pos), "备用格可通行")
	hero.global_position = CAMP_POS + Vector2(-320, 0)
	await seconds(0.9)
	ok(not guard.camp_guard_returning, "备用格安置后不会不断重启回巢")


func _make_stomp_fight() -> Dictionary:
	var camp = World.spawn_camp("v2_ogre_valley", CAMP_POS)
	var elite = camp.guards[0]
	for guard in camp.guards:
		if guard != elite:
			guard.set_physics_process(false)
	var hero = World.spawn_unit("hu_archmage", ally, CAMP_POS + Vector2(62, 0))
	hero.set_physics_process(false)
	hero.modifiers.add_modifier("test", "max_hp", 3000.0)
	hero.hp = hero.max_hp()
	elite._cooldown_left = 60.0  # 只测践踏，隔离普通攻击的随机伤害
	return {"camp": camp, "elite": elite, "hero": hero}


func test_elite_stomp_hits_at_windup_end_and_can_be_dodged() -> void:
	var fight := _make_stomp_fight()
	var elite = fight["elite"]
	var hero = fight["hero"]
	ok(await wait_until(func() -> bool: return elite.camp_guard_combat, 30), "首领进入交战")
	var entered_at := GameClock.now
	await seconds(3.8)
	ok(elite.camp_stomp_warning().is_empty(), "交战未满4秒，无预警")
	ok(await wait_until(func() -> bool: return not elite.camp_stomp_warning().is_empty(), 30), "到时出现践踏预警")
	ok(GameClock.now - entered_at >= 3.96, "首次预警不早于交战4秒")
	var center: Vector2 = elite.camp_stomp_warning()["center"]
	var dodger = World.spawn_unit("hu_footman", ally, center + Vector2(0, 75))
	dodger.set_physics_process(false)
	var dodger_hp: float = dodger.hp
	var hero_hp: float = hero.hp
	await seconds(0.5)
	dodger.global_position = center + Vector2(0, 112)
	eq(elite.camp_stomp_warning()["center"], center, "预警锁定同一个地面点")
	near(hero.hp, hero_hp, 0.001, "预警期间无伤害")
	ok(await wait_until(func() -> bool: return elite.camp_stomp_warning().is_empty(), 50), "蓄力1.1秒后结算")
	var dealt := DamageTable.compute(45.0, "spell", 0.0, hero.stats.armor_type)
	near(hero.hp, hero_hp - dealt, 0.001, "圈内目标收到45点法术基础伤害")
	ok(hero.is_slowed(), "圈内目标受到减速")
	near(hero._slow_value, 0.70, 0.001, "减速移速倍率为70%")
	near(dodger.hp, dodger_hp, 0.001, "蓄力中出圈的目标未受践踏")
	ok(not dodger.is_slowed(), "躲出圈后也不减速")


func test_elite_stomp_interruptions_and_pause() -> void:
	var fight := _make_stomp_fight()
	var elite = fight["elite"]
	var hero = fight["hero"]
	ok(await wait_until(func() -> bool: return not elite.camp_stomp_warning().is_empty(), 280), "首领开始蓄力")
	var hero_hp: float = hero.hp
	var warning: Dictionary = elite.camp_stomp_warning()
	tree.paused = true
	await frames(30)
	tree.paused = false
	eq(elite.camp_stomp_warning(), warning, "场景暂停期间预警进度冻结")
	elite.apply_stun(1.0)
	ok(elite.camp_stomp_warning().is_empty(), "眩晕立即撤掉预警")
	await seconds(1.2)
	near(hero.hp, hero_hp, 0.001, "打断后不结算法术伤害")
	ok(not hero.is_slowed(), "打断后不减速")
	ok(await wait_until(func() -> bool: return not elite.camp_stomp_warning().is_empty(), 610), "冷却到期仍可重新施放")
	elite.die(hero)
	ok(elite.camp_stomp_warning().is_empty(), "首领死亡会撤掉预警")
	hero_hp = hero.hp  # 击杀经验可能立即升级并提高当前生命
	await seconds(1.2)
	near(hero.hp, hero_hp, 0.001, "死亡之后没有迟到的践踏")


func test_elite_stomp_cancels_when_guard_returns() -> void:
	var fight := _make_stomp_fight()
	var elite = fight["elite"]
	var hero = fight["hero"]
	ok(await wait_until(func() -> bool: return not elite.camp_stomp_warning().is_empty(), 280), "首领开始预警")
	var hero_hp: float = hero.hp
	hero.global_position = CAMP_POS + Vector2(410, 0)
	ok(await wait_until(func() -> bool: return elite.camp_guard_returning, 30), "目标出外圈则回巢")
	ok(elite.camp_stomp_warning().is_empty(), "回巢立即取消预警")
	await seconds(1.2)
	near(hero.hp, hero_hp, 0.001, "回巢不再有延迟伤害")
