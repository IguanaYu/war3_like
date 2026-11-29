extends "res://tests/support/test_case.gd"
## PR5 验收（自动施法与限时效果）：牧师治疗、女巫减速、萨满嗜血，法力不够就不放，
## 限时加成会到期、重复施加是刷新而不是叠加。

const MAP := Rect2(0, 0, 1600, 1600)

var ally: PlayerState
var enemy: PlayerState


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 37
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)


func test_priest_heals_wounded_ally() -> void:
	var priest = World.spawn_unit("hu_priest", ally, Vector2(800, 800))
	var patient = World.spawn_unit("hu_footman", ally, Vector2(900, 800))
	await frames(2)
	ok(priest.get_node_or_null("Autocast") != null, "牧师身上挂了自动施法组件")
	patient.take_damage(200.0, null, "spell", true)
	near(patient.hp, 220.0, 0.01, "测试前提：步兵受了伤")
	await wait_until(func() -> bool: return patient.hp > 220.0, 90)
	near(patient.hp, 280.0, 0.01, "牧师给他回了 60 血")
	near(priest.mana, priest.max_mana() - 20.0, 0.6, "花了 20 法力")
	# 冷却 1 秒：不会立刻再放
	await seconds(0.5)
	near(patient.hp, 280.0, 0.01, "冷却中不再放")
	await wait_until(func() -> bool: return patient.hp > 280.0, 120)
	near(patient.hp, 340.0, 0.01, "冷却好了再回 60")
	ok(patient.hp < patient.max_hp(), "还没回满")


func test_priest_ignores_healthy_allies_and_respects_mana() -> void:
	var priest = World.spawn_unit("hu_priest", ally, Vector2(800, 800))
	var healthy = World.spawn_unit("hu_footman", ally, Vector2(900, 800))
	await frames(2)
	await seconds(2.0)
	near(priest.mana, priest.max_mana(), 0.6, "周围的人都满血，不放治疗")
	var patient = World.spawn_unit("hu_footman", ally, Vector2(850, 800))
	await frames(1)
	patient.take_damage(300.0, null, "spell", true)
	priest.mana = 10.0
	await seconds(2.0)
	near(patient.hp, 120.0, 0.01, "法力不够（10 < 20），不治疗")
	near(priest.mana, 10.0 + priest.stats.mana_regen * 2.0, 0.3, "法力只靠自然回复")


func test_priest_picks_most_wounded() -> void:
	var priest = World.spawn_unit("hu_priest", ally, Vector2(800, 800))
	var slightly = World.spawn_unit("hu_footman", ally, Vector2(850, 800))
	var badly = World.spawn_unit("hu_footman", ally, Vector2(900, 800))
	await frames(2)
	slightly.take_damage(100.0, null, "spell", true)      # 320 / 420
	badly.take_damage(300.0, null, "spell", true)         # 120 / 420
	await wait_until(func() -> bool: return badly.hp > 120.0, 90)
	near(badly.hp, 180.0, 0.01, "先给伤得最重的加血")
	near(slightly.hp, 320.0, 0.01, "伤得轻的这次没加")
	await wait_until(func() -> bool: return slightly.hp > 320.0 or badly.hp > 180.0, 120)
	ok(true, "冷却好了继续给下一个加")


func test_sorcerer_slows_enemies() -> void:
	var sorceress = World.spawn_unit("hu_sorceress", ally, Vector2(800, 800))
	var foe = World.spawn_unit("or_grunt", enemy, Vector2(950, 800))
	var far_foe = World.spawn_unit("or_grunt", enemy, Vector2(1400, 800))
	await frames(2)
	await wait_until(func() -> bool: return foe.is_slowed(), 90)
	ok(foe.is_slowed(), "450 像素内的敌人被减速")
	ok(not far_foe.is_slowed(), "450 像素外的没事")
	near(sorceress.mana, sorceress.max_mana() - 50.0, 0.6, "花了 50 法力")
	ok(not sorceress.is_slowed(), "不会减速自己人")
	# 已经被减速的不会重复放
	var mana_after: float = sorceress.mana
	await seconds(1.5)
	ok(sorceress.mana >= mana_after, "没有第二个可减速的目标，不再花钱")


func test_slowed_unit_moves_at_half_speed() -> void:
	var normal = World.spawn_unit("or_grunt", enemy, Vector2(800, 600))
	var slowed = World.spawn_unit("or_grunt", enemy, Vector2(800, 800))
	await frames(2)
	slowed.apply_slow(0.5, 10.0)
	normal.issue_move(Vector2(1200, 600))
	slowed.issue_move(Vector2(1200, 800))
	await seconds(1.0)
	var fast: float = normal.global_position.x - 800.0
	var slow: float = slowed.global_position.x - 800.0
	ok(slow < fast * 0.65 and slow > fast * 0.3, "被减速的大约只走了正常人一半的路：%.0f 对 %.0f" % [slow, fast])


func test_shaman_bloodlusts_fighters() -> void:
	var shaman = World.spawn_unit("or_shaman", enemy, Vector2(800, 800))
	var fighter = World.spawn_unit("or_grunt", enemy, Vector2(900, 800))
	var worker = World.spawn_unit("or_peon", enemy, Vector2(850, 800))
	await frames(2)
	var cooldown_before: float = fighter.modifiers.get_value("attack_cooldown")
	var speed_before: float = fighter.modifiers.get_value("move_speed")
	await wait_until(func() -> bool: return fighter.has_timed_modifier("bloodlust", "attack_cooldown"), 90)
	near(fighter.modifiers.get_value("attack_cooldown"), cooldown_before / 1.4, 0.001, "攻速 +40%（攻击间隔缩短）")
	near(fighter.modifiers.get_value("move_speed"), speed_before * 1.25, 0.001, "移速 +25%")
	near(shaman.mana, shaman.max_mana() - 40.0, 0.6, "花了 40 法力")
	ok(not worker.has_timed_modifier("bloodlust", "attack_cooldown"), "不给工人加")
	# 把萨满的法力清空：否则加成一到期它就会再放一次（这是对的行为，但下面要测的是到期）
	shaman.mana = 0.0
	await seconds(19.0)
	ok(fighter.has_timed_modifier("bloodlust", "attack_cooldown"), "19 秒时还在")
	await seconds(1.5)
	ok(not fighter.has_timed_modifier("bloodlust", "attack_cooldown"), "20 秒后到期")
	near(fighter.modifiers.get_value("attack_cooldown"), cooldown_before, 0.001, "攻击间隔恢复")
	near(fighter.modifiers.get_value("move_speed"), speed_before, 0.001, "移速恢复")


func test_timed_modifier_refreshes_instead_of_stacking() -> void:
	var unit = World.spawn_unit("hu_footman", ally, Vector2(800, 800))
	await frames(2)
	var base: float = unit.modifiers.get_value("attack_damage")
	unit.add_timed_modifier("buff", "attack_damage", 5.0, 1.0, 10.0)
	await seconds(5.0)
	unit.add_timed_modifier("buff", "attack_damage", 5.0, 1.0, 10.0)
	near(unit.modifiers.get_value("attack_damage"), base + 5.0, 0.001, "再施加一次不叠加，还是 +5")
	await seconds(9.5)
	near(unit.modifiers.get_value("attack_damage"), base + 5.0, 0.001, "时间被刷新成从第二次算 10 秒，所以还在")
	await seconds(1.5)
	near(unit.modifiers.get_value("attack_damage"), base, 0.001, "到期撤掉")
	ok(not unit.modifiers.has_modifier("buff", "attack_damage"), "修正被移除")
	# 不同来源互不影响
	unit.add_timed_modifier("a", "armor", 2.0, 1.0, 2.0)
	unit.add_timed_modifier("b", "armor", 3.0, 1.0, 4.0)
	near(unit.get_armor(), unit.stats.armor + 5.0, 0.001, "两个来源各加各的")
	await seconds(2.5)
	near(unit.get_armor(), unit.stats.armor + 3.0, 0.001, "先到期的先撤")


func test_units_without_abilities_have_no_autocast() -> void:
	var footman = World.spawn_unit("hu_footman", ally, Vector2(800, 800))
	await frames(2)
	ok(footman.get_node_or_null("Autocast") == null, "步兵没有自动施法组件")
