extends "res://tests/support/test_case.gd"

const HeroScript := preload("res://scripts/units/hero.gd")
const HeroCommand := preload("res://scripts/systems/hero_command.gd")
const ResourceScript := preload("res://scripts/buildings/resource_node.gd")
const MAP := Rect2(0, 0, 2400, 1600)

var ally: PlayerState
var enemy: PlayerState
var alerts: Array[String] = []


func setup() -> void:
	World.reset()
	GameClock.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 101
	ally = World.add_player(World.TEAM_ALLY, "human", 1000, 1000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 1000, 1000)
	alerts.clear()
	listen(EventBus.alert, func(message: String, _pos: Vector2) -> void:
		alerts.append(message))


func _hero(key: String = "hu_archmage") -> HeroScript:
	return World.spawn_unit(key, ally, Vector2(800, 800)) as HeroScript


func _command(hero: HeroScript) -> HeroCommand:
	var command := HeroCommand.new()
	World.add_level_node(command)
	command.bind_hero(hero)
	return command


func _press_action(command: HeroCommand, name: String) -> void:
	var event := InputEventAction.new()
	event.action = name
	event.pressed = true
	command._unhandled_input(event)


func test_right_click_clears_pending_attack_move() -> void:
	var hero := _hero()
	var command := _command(hero)
	_press_action(command, "cmd_attack_move")
	ok(command.is_aiming_attack_move(), "A 进入攻击移动选点")
	_press_action(command, "cmd_move")
	ok(not command.is_aiming_attack_move(), "右键下令时取消攻击移动选点")
	eq(hero.state, hero.State.MOVE, "右键走普通移动")
	_press_action(command, "select_click")
	eq(hero.state, hero.State.MOVE, "之后的左键不会补发攻击移动")


func test_range_feedback_at_both_skill_boundaries() -> void:
	var mage := _hero()
	var command := _command(mage)
	command._press_skill(0)
	command._press_skill(0)
	var outside := mage.global_position + Vector2(701, 0)
	command._confirm_aim(outside)
	eq(alerts.back(), "暴风雪：距离不够", "点地技能给出超距原因")
	near(mage.mana, mage.max_mana(), 0.001, "超距不扣法力")
	near(mage.cooldown_left(0), 0.0, 0.001, "超距不触发冷却")
	ok(mage.can_cast(0, mage.global_position + Vector2(700, 0)), "700 像素边界可施法")
	eq(mage.cannot_cast_reason(0, Vector2(INF, 0)), "目标无效", "无穷坐标不是地面目标")

	var king := _hero("hu_mountain_king")
	var king_command := _command(king)
	king_command._press_skill(0)
	var enemy_unit = World.spawn_unit("or_peon", enemy, king.global_position + Vector2(501, 0))
	await frames(2)
	enemy_unit.teleport_to(king.global_position + Vector2(501, 0))
	await frames(1)
	king_command._press_skill(0)
	king_command._confirm_aim(enemy_unit.global_position)
	eq(alerts.back(), "风暴之锤：距离不够", "单位目标技能给出超距原因")
	enemy_unit.teleport_to(king.global_position + Vector2(500, 0))
	ok(king.can_cast(0, Vector2.ZERO, enemy_unit), "500 像素边界可施法")
	var expired := Node2D.new()
	expired.free()
	eq(king.cannot_cast_reason(0, Vector2.ZERO, expired), "要点一个敌方单位", "已释放的目标安全拒绝")


func test_channel_stops_and_does_not_drop_for_invalid_cast() -> void:
	var hero := _hero()
	hero.learn_skill(0)
	var target = World.spawn_unit("or_peon", enemy, Vector2(1200, 800))
	await frames(2)
	var origin := hero.global_position
	hero.issue_move(origin + Vector2(0, 400))
	ok(hero.cast_skill(0, target.global_position), "移动中开始引导暴风雪")
	ok(hero.move_path.is_empty() and hero.velocity == Vector2.ZERO, "开始引导清掉旧移动命令")
	ok(not hero.cast_skill(1), "还没学的技能放不出")
	hero.issue_attack(null)
	eq(hero.channel_count(), 1, "无效施法和无效攻击都不打断")
	await frames(4)
	near(hero.global_position.distance_to(origin), 0.0, 0.1, "旧移动命令没有推进")
	near(target.hp, target.max_hp() - 40.0, 0.01, "第一波伤害已生效")
	hero.issue_move(origin + Vector2(0, 400))
	eq(hero.channel_count(), 0, "新移动命令打断引导")
	await seconds(1.0)
	near(target.hp, target.max_hp() - 40.0, 0.01, "被打断后不再落下剩余波数")


func test_successful_orders_and_stun_interrupt_channel() -> void:
	var hero := _hero()
	hero.gain_xp(500.0)
	hero.learn_skill(0)
	hero.learn_skill(1)
	var target = World.spawn_unit("or_peon", enemy, Vector2(1300, 800))
	await frames(2)
	var orders: Array[Callable] = [
		func() -> void: hero.issue_attack_move(Vector2(900, 1000)),
		func() -> void: hero.issue_attack(target),
		hero.stop,
		hero.hold_position,
		func() -> void: hero.teleport_to(Vector2(750, 850)),
		func() -> void: ok(hero.cast_skill(1), "另一主动技能正常施放"),
		func() -> void: hero.apply_stun(0.5),
	]
	for i in orders.size():
		hero.skills[0].cooldown_left = 0.0
		hero.mana = hero.max_mana()
		ok(hero.cast_skill(0, hero.global_position + Vector2(400, 0)), "重新开始一次引导")
		orders[i].call()
		eq(hero.channel_count(), 0, "命令或状态中断了引导（%d）" % i)

	hero.skills[0].cooldown_left = 0.0
	var command := _command(hero)
	var mana := hero.mana
	ok(not hero.cast_skill(0, hero.global_position), "眩晕不能施法")
	command._press_skill(0)
	ok(not command.is_aiming(), "眩晕时不会进入选点")
	eq(alerts.back(), "暴风雪：正在眩晕", "眩晕原因明确")
	near(hero.mana, mana, 0.001, "眩晕时不消耗法力")
	near(hero.cooldown_left(0), 0.0, 0.001, "眩晕时不触发冷却")
	await seconds(0.6)
	ok(hero.cast_skill(0, hero.global_position), "眩晕结束后恢复施法")


func test_upgrade_keeps_active_cooldown() -> void:
	var king := _hero("hu_mountain_king")
	king.gain_xp(500.0)
	king.learn_skill(0)
	var target = World.spawn_unit("or_peon", enemy, Vector2(1150, 800))
	await frames(2)
	ok(king.cast_skill(0, Vector2.ZERO, target), "第一次锤击成功")
	await seconds(0.5)
	var before := king.cooldown_left(0)
	ok(king.learn_skill(0), "冷却期间可以升级技能")
	near(king.cooldown_left(0), before, 0.001, "升级保留原有的剩余冷却")
	ok(not king.cast_skill(0, Vector2.ZERO, target), "升级不能避开冷却立即再放")


func test_mass_teleport_ends_combat_and_worker_jobs() -> void:
	var hero := _hero()
	hero.gain_xp(2000.0)
	hero.learn_skill(3)
	var hall = World.spawn_building("hu_town_hall", ally, Rect2i(60, 10, 4, 4), 1.0)
	var mine = World.spawn_resource(ResourceScript.Kind.GOLD, Rect2i(16, 20, 3, 3), 2000.0)
	var attacking = World.spawn_unit("hu_footman", ally, Vector2(800, 880))
	var moving = World.spawn_unit("hu_footman", ally, Vector2(800, 720))
	var worker = World.spawn_unit("hu_peasant", ally, Vector2(900, 800))
	var target = World.spawn_unit("or_peon", enemy, Vector2(650, 800))
	await frames(2)
	attacking.issue_attack(target)
	moving.issue_attack_move(Vector2(500, 730))
	worker.order_gather(mine, hall)
	ok(attacking.attack_target == target and not moving.move_path.is_empty() and worker.is_busy(),
		"传送前分别有攻击、攻击移动和采集命令")
	ok(hero.cast_skill(3, Vector2.ZERO, hall), "对远处己方建筑的群体传送仍可用")
	for unit in [hero, attacking, moving, worker]:
		eq(unit.state, unit.State.IDLE, "传送后进入待命")
		ok(unit.attack_target == null and unit.move_path.is_empty(), "旧攻击和旧路径同时清掉")
		ok(unit.guard_pos == unit.global_position and hall.rect().grow(160.0).has_point(unit.guard_pos),
			"落点是主基地旁的新岗点")
	ok(not worker.is_busy(), "工人不会回原处继续采集")
	var position_after: Vector2 = attacking.global_position
	await seconds(1.0)
	near(attacking.global_position.distance_to(position_after), 0.0, 8.0, "攻击单位不会追回原来的敌人")


func test_stunned_priest_does_not_cast_and_can_heal_itself() -> void:
	var priest = World.spawn_unit("hu_priest", ally, Vector2(800, 800))
	await frames(2)
	priest.hp = 100.0
	priest.apply_stun(0.8)
	await seconds(0.7)
	near(priest.hp, 100.0, 0.001, "眩晕期间不会给自己治疗")
	near(priest.mana, priest.max_mana(), 0.001, "眩晕期间不扣法力")
	ok(await wait_until(func() -> bool: return priest.hp > 100.0, 90), "眩晕过后恢复自动施法")
	near(priest.hp, 160.0, 0.01, "没有其他伤员时会治疗自己")
	near(priest.mana, priest.max_mana() - 20.0, 0.6, "自疗正常消耗法力")


func test_ordinary_move_takes_a_partial_path_to_barrier() -> void:
	var hero := _hero()
	PathGrid.set_rect_solid(Rect2i(35, 0, 1, PathGrid.rows), true)
	var target := Vector2(1400, 800)
	hero.issue_move(target)
	ok(not hero.move_path.is_empty(), "隔着封死的墙仍有一段可走路径")
	ok(await wait_until(func() -> bool: return hero.state == hero.State.IDLE, 360), "走到最后一个可达格停下")
	eq(PathGrid.to_cell(hero.global_position).x, 34, "停在障碍前一格")
	ok(hero.global_position.x < 1120.0, "没有穿过障碍")


func test_blademaster_uses_regular_unit_script() -> void:
	var blademaster = World.spawn_unit("or_blademaster", enemy, Vector2(800, 800))
	ok(blademaster != null and not (blademaster is HeroScript), "按普通单位生成，无需英雄配置")
	eq(blademaster.stats.kind, "unit", "普通单位类型")
	eq(blademaster.stats.attack_type, "hero", "保留英雄攻击类型")
	near(blademaster.stats.mana_regen, 0.5, 0.001, "沿用普通魔法单位回蓝")
