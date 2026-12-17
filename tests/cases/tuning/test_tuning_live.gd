extends "res://tests/support/test_case.gd"
## 调数值页面改了数值之后，场上已有的东西怎么跟上：
##   技能这类"用到时才查表"的，改完就是新值；
##   生成时抄了一份的（单位、工人、英雄、势力 AI、军队大脑）靠 refresh_from_data()；
##   完工时一次性加上的（三选一建筑的几种效果）靠 ally_blueprints.refresh_from_data() 重新加一遍。
##   都由关卡场景（main.gd）监听 EventBus.tuning_changed 来调。
## 开局时才定、对局中间不跟着变、页面上标"重开本局生效"的（天赋装备、人口、波次、守卫编成）不在这里。

const SkillEffects := preload("res://scripts/skills/skill_effects.gd")

const MAP := Rect2(0, 0, 2400, 1600)
const TEST_SAVE := "user://test_tuning_live_save.json"
const BLIZZARD := "skills.skills.blizzard.levels[0].wave_damage"
const FOOTMAN_HP := "wc3_units_buildings.units.hu_footman.hp"
const ARCHMAGE_BASE_HP := "heroes.heroes.hu_archmage.base_hp"

var ally: PlayerState
var enemy: PlayerState
var _tuning
var _registry
var _save_path: String


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 61
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	_tuning = tree.root.get_node("Tuning")
	_registry = tree.root.get_node("DataRegistry")
	_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()


func teardown() -> void:
	super.teardown()
	# 数据回到默认，再重读一遍底表才是干净的
	_tuning.reset_all()
	_registry.reload_all()
	_tuning.forget_saved()
	SaveData.file_path = _save_path
	SaveData.load_data()
	tree.paused = false
	World.reset()


func test_unit_refresh_follows_new_data() -> void:
	var unit = World.spawn_unit("hu_footman", ally, Vector2(400, 400))
	await frames(2)
	eq(unit.max_hp(), 420.0, "生成时血量上限 420")
	unit.hp = 300.0
	_tuning.set_value(FOOTMAN_HP, 800.0)
	eq(unit.max_hp(), 420.0, "只改数据：场上已有的单位不变（它生成时抄了一份）")
	unit.refresh_from_data()
	eq(unit.max_hp(), 800.0, "重算之后是 800")
	near(unit.hp, 300.0, 0.001, "当前血量不动")
	_tuning.set_value("wc3_units_buildings.units.hu_footman.damage_min", 20.0, false)
	_tuning.set_value("wc3_units_buildings.units.hu_footman.damage_max", 20.0, false)
	unit.refresh_from_data()
	near(unit.modifiers.get_value("attack_damage"), 20.0, 0.001, "攻击跟着数据")
	_tuning.set_value("constants.unit.acquire_range_px", 500.0, false)
	unit.refresh_from_data()
	near(unit.acquire_range, 500.0, 0.001, "索敌范围跟着数据")
	unit.hp = 700.0
	_tuning.set_value(FOOTMAN_HP, 600.0, false)
	unit.refresh_from_data()
	near(unit.hp, 600.0, 0.001, "上限变小了，当前血量被截到上限")
	unit.modifiers.add_modifier("test", "max_hp", 100.0)
	near(unit.max_hp(), 700.0, 0.001, "另记的修正还在")
	# 死了的单位不处理
	unit.dead = true
	_tuning.set_value(FOOTMAN_HP, 1000.0, false)
	unit.refresh_from_data()
	near(unit.max_hp(), 700.0, 0.001, "死了的不重算")
	unit.dead = false
	_tuning.reset_all()
	unit.refresh_from_data()
	eq(unit.max_hp(), 520.0, "恢复默认后重算：420 + 另记的 100")
	World.reset()


func test_worker_refresh_follows_economy() -> void:
	var worker = World.spawn_unit("hu_peasant", ally, Vector2(500, 500))
	await frames(2)
	near(worker._gold_per_trip, 10.0, 0.001, "默认每趟 10 金")
	_tuning.set_value("constants.economy.gold_per_trip", 25.0, false)
	near(worker._gold_per_trip, 10.0, 0.001, "只改数据：已有的工人不变")
	worker.refresh_from_data()
	near(worker._gold_per_trip, 25.0, 0.001, "重算后每趟 25 金")
	near(worker.max_hp(), 240.0, 0.001, "工人自己的血量上限也一并重算")


func test_hero_refresh_keeps_growth_and_bonuses() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(600, 600))
	await frames(2)
	near(hero.max_hp(), 450.0, 0.001, "大法师 1 级 450 血")
	hero.gain_xp(200.0)
	eq(hero.level, 2, "升到 2 级")
	near(hero.strength, 18.2, 0.0001, "升级长出 2.2 力量")
	hero.add_bonus_stats(3.0, 0.0, 0.0)
	near(hero.strength, 21.2, 0.0001, "再加 3 点额外力量")
	near(hero.max_hp(), 50.0 + 21.2 * 25.0, 0.01, "2 级带 3 点力量的血量")
	_tuning.set_value(ARCHMAGE_BASE_HP, 200.0, false)
	near(hero.max_hp(), 50.0 + 21.2 * 25.0, 0.01, "只改数据：已有的英雄不变")
	hero.refresh_from_data()
	near(hero.strength, 21.2, 0.0001, "重算不丢成长和加成")
	near(hero.max_hp(), 200.0 + 21.2 * 25.0, 0.01, "基础血量用了新值")
	_tuning.set_value("heroes.rules.hp_per_str", 30.0, false)
	hero.refresh_from_data()
	near(hero.max_hp(), 200.0 + 21.2 * 30.0, 0.01, "换算规则也用了新值")
	_tuning.set_value("wc3_units_buildings.units.hu_archmage.move_speed_px", 300.0, false)
	hero.refresh_from_data()
	near(hero.modifiers.get_value("move_speed"), 300.0, 0.001, "英雄自己的移速跟着数据")
	# 和一上来就按新数据生成的英雄完全一样
	_tuning.reset_all()
	hero.refresh_from_data()
	near(hero.max_hp(), 50.0 + 21.2 * 25.0, 0.01, "恢复默认后回到原值")
	World.reset()
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)


func test_skill_numbers_are_read_when_cast() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(800, 800))
	await frames(2)
	hero.hold_position()
	ok(hero.learn_skill(0), "学暴风雪")
	var target = World.spawn_unit("hu_peasant", enemy, Vector2(1200, 800))
	await frames(2)
	var center: Vector2 = target.global_position
	var before: float = target.hp
	SkillEffects.blizzard_wave(hero, hero.skill_data(0), 1, center)
	near(before - target.hp, DamageTable.compute(40.0, "spell", 0.0, target.stats.armor_type), 0.01, "默认每波 40")
	before = target.hp
	# 不用任何人重算：技能是施放时才读数据
	_tuning.set_value(BLIZZARD, 100.0)
	SkillEffects.blizzard_wave(hero, hero.skill_data(0), 1, center)
	near(before - target.hp, DamageTable.compute(100.0, "spell", 0.0, target.stats.armor_type), 0.01, "改完立刻按 100 算")
	_tuning.reset_all()
	World.reset()
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)


func test_level_scene_applies_tuning_to_live_objects() -> void:
	var game = await _open_game("boss")   # Boss 关的敌方 AI 有关卡覆盖（14 个农民）
	var footman = World.spawn_unit("hu_footman", game.ally_player(), Vector2(700, 1300))
	await frames(2)
	eq(footman.max_hp(), 420.0, "步兵生成时 420")
	_tuning.set_value(FOOTMAN_HP, 800.0)
	eq(footman.max_hp(), 800.0, "关卡场景让场上的单位重算了")
	near(game.hero.max_hp(), 450.0, 0.01, "英雄生成时 450")
	_tuning.set_value(ARCHMAGE_BASE_HP, 200.0)
	near(game.hero.max_hp(), 200.0 + 16.0 * 25.0, 0.01, "英雄血量跟着变：200 + 16 × 25")
	eq(game.side("ally").army.attack_size, 6, "友军默认进攻门槛 6")
	_tuning.set_value("constants.ai.army.attack_size", 9.0)
	eq(game.side("ally").army.attack_size, 9, "友军大脑用了新值")
	_tuning.set_value("constants.ai.target_workers", 20.0)
	eq(game.side("ally").ai.target_workers, 20, "友军 AI 用了新值")
	eq(game.side("enemy").ai.target_workers, 10, "敌方 AI 有关卡覆盖，仍然是 10（V4-02 起）")
	eq(game.side("enemy").ai.army_cap, 16, "敌方一本兵力上限也是关卡里的 16")
	_tuning.set_value("levels.levels.boss.sides.ally.army.first_attack_after", 111.0)
	near(game.side("ally").army.first_attack_after, 111.0, 0.001, "关卡里的覆盖值改了也跟着变")
	near(game.side("enemy").army.first_attack_after, 0.0, 0.001, "敌方没写这一项，用默认的 0")
	_tuning.set_value("constants.economy.mine_time", 0.5)
	var workers := 0
	for u in World.units:
		if is_instance_valid(u) and u.stats.key == "hu_peasant":
			near(u._mine_time, 0.5, 0.001, "场上的工人用了新的采矿时间")
			workers += 1
	ok(workers >= 5, "友方至少有 5 个农民（实际 %d）" % workers)
	# 全部恢复默认：发一次空路径的信号，场上的一样跟着回去
	_tuning.reset_all()
	eq(footman.max_hp(), 420.0, "步兵回到 420")
	eq(game.side("ally").ai.target_workers, 9, "友军 AI 回到 9 个农民（V4-02 起）")
	eq(game.side("enemy").ai.target_workers, 10, "敌方仍然是关卡覆盖的 10")
	game.queue_free()
	await frames(2)
	World.reset()


## 召唤物的血量和攻击是召唤那一下按技能等级放大过的。全场重算时不能把它打回没放大的样子
func test_summon_keeps_its_scaling_on_refresh() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(600, 600))
	await frames(2)
	SkillEffects._summon(hero, DataRegistry.get_skill("water_elemental"), {"count": 1, "summon_level": 3, "duration": 60.0})
	var summon = hero.summons[0]
	await frames(2)
	near(summon.max_hp(), 400.0 * 1.7, 0.01, "3 级召唤的水元素血量是 400 × 1.7")
	near(summon.modifiers.get_value("attack_damage"), 17.5 * 1.8, 0.001, "攻击是 17.5 × 1.8")
	_tuning.set_value(FOOTMAN_HP, 800.0, false)
	summon.refresh_from_data()
	near(summon.max_hp(), 400.0 * 1.7, 0.01, "改了别的数值、全场重算：放大倍数还在")
	near(summon.modifiers.get_value("attack_damage"), 17.5 * 1.8, 0.001, "攻击的放大倍数也在")
	_tuning.set_value("skills.summons.hu_water_elemental.hp", 500.0, false)
	summon.refresh_from_data()
	near(summon.max_hp(), 500.0 * 1.7, 0.01, "召唤物自己的血量改了：新值 × 放大倍数")


## 攻防升级的加成是研究完那一下加上的；重算时重新读一遍，已经研究完的等级也跟着新数值走
func test_upgrades_follow_new_data() -> void:
	var unit = World.spawn_unit("hu_footman", ally, Vector2(400, 400))
	await frames(2)
	ally.upgrades["attack"] = 1
	ally.upgrades["armor"] = 1
	unit.apply_upgrades()
	near(unit.modifiers.get_value("attack_damage"), 12.5 + 1.5, 0.001, "一级攻击升级 +1.5")
	near(unit.modifiers.get_value("armor"), 2.0 + 2.0, 0.001, "一级护甲升级 +2")
	_tuning.set_value("constants.upgrades.attack.levels[0].damage_bonus", 10.0, false)
	_tuning.set_value("constants.upgrades.armor.levels[0].armor_bonus", 7.0, false)
	near(unit.modifiers.get_value("attack_damage"), 14.0, 0.001, "只改数据：已经加上的加成不变")
	unit.refresh_from_data()
	near(unit.modifiers.get_value("attack_damage"), 12.5 + 10.0, 0.001, "重算后已研究完的那一级也按新值")
	near(unit.modifiers.get_value("armor"), 2.0 + 7.0, 0.001, "护甲升级同理")


## 建筑的数据是同一种建筑共用一份：护甲、塔的射程这些用到时才读，本来就跟着变；
## 只有"当前血量不超过上限"要有人来管
func test_building_refresh_clamps_hp_and_reads_armor_live() -> void:
	var hall = World.spawn_building("hu_town_hall", ally, Rect2i(20, 20, 4, 4), 1.0)
	await frames(2)
	ok(hall.is_constructed, "一上来就是建好的")
	eq(hall.max_hp(), 1500.0, "主城堡 1500 血")
	eq(hall.hp, 1500.0, "当前血量也是满的")
	_tuning.set_value("wc3_units_buildings.buildings.hu_town_hall.hp", 900.0, false)
	eq(hall.max_hp(), 900.0, "上限是读到的时候才算：已经是 900")
	eq(hall.hp, 1500.0, "只改数据：当前血量不动")
	hall.refresh_from_data()
	eq(hall.hp, 900.0, "重算后当前血量被压到上限之内")
	var before: float = hall.hp
	hall.take_damage(100.0, null)
	near(before - hall.hp, DamageTable.compute(100.0, "normal", 5.0, "fortified"), 0.001, "护甲 5 时挨这一下")
	_tuning.set_value("wc3_units_buildings.buildings.hu_town_hall.armor", 50.0, false)
	before = hall.hp
	hall.take_damage(100.0, null)
	near(before - hall.hp, DamageTable.compute(100.0, "normal", 50.0, "fortified"), 0.001, "护甲改成 50：不用任何人重算，立刻更硬")


## 关卡场景里：建筑的血量被压到新上限内；三选一建筑里完工时一次性加上的效果按新值重新加一遍
func test_level_scene_updates_buildings_and_blueprint_effects() -> void:
	var game = await _open_game("boss")
	var ally_player = game.ally_player()
	var hall: Node = null
	for b in World.buildings:
		if is_instance_valid(b) and b.player == ally_player and b.is_constructed and String(b.stats.key) == "hu_town_hall":
			hall = b
	if hall == null:
		fail("没找到友方的主城堡")
		return
	eq(hall.max_hp(), 1500.0, "主城堡 1500 血")
	_tuning.set_value("wc3_units_buildings.buildings.hu_town_hall.hp", 900.0)
	eq(hall.max_hp(), 900.0, "上限变成 900")
	ok(hall.hp <= 900.0, "关卡场景把当前血量压到了上限之内（实际 %f）" % hall.hp)
	# 假装四种"完工时加一次"的三选一建筑已经完工，并且按完工时的做法把效果加上了
	var bp = game.blueprints
	bp._buildings["armory"] = {"phase": "ACTIVE", "building": hall}
	bp._buildings["hero_workshop"] = {"phase": "ACTIVE", "building": hall}
	bp._buildings["recruiting_post"] = {"phase": "ACTIVE", "building": hall}
	bp._buildings["siege_workshop"] = {"phase": "ACTIVE", "building": hall}
	var footman = World.spawn_unit("hu_footman", ally_player, Vector2(700, 1300))
	await frames(2)
	bp._apply_armory(footman)
	bp._charm_granted = true
	game.hero.modifiers.add_modifier(bp.CHARM_SOURCE, "max_hp", 100.0)
	ally_player.ally_blueprint_training_rate = 1.2
	ally_player.ally_blueprint_vs_building_mult = 1.25
	var base_damage: float = (footman.stats.damage_min + footman.stats.damage_max) * 0.5
	near(footman.modifiers.get_value("attack_damage"), base_damage + 2.0, 0.001, "军械工坊：+2 攻击")
	near(game.hero.max_hp(), 450.0 + 100.0, 0.01, "英雄工坊的护符：+100 血")
	_tuning.set_value("ally_blueprints.blueprints.armory.effect.attack_flat", 9.0)
	_tuning.set_value("ally_blueprints.blueprints.hero_workshop.effect.hp_flat", 300.0)
	_tuning.set_value("ally_blueprints.blueprints.recruiting_post.effect.training_rate", 1.5)
	_tuning.set_value("ally_blueprints.blueprints.siege_workshop.effect.attack_vs_building_mult", 2.0)
	near(footman.modifiers.get_value("attack_damage"), base_damage + 9.0, 0.001, "军械工坊的攻击加成按新值重加")
	near(game.hero.max_hp(), 450.0 + 300.0, 0.01, "护符按新值重加")
	near(ally_player.ally_blueprint_training_rate, 1.5, 0.0001, "募兵所的训练速度")
	near(ally_player.ally_blueprint_vs_building_mult, 2.0, 0.0001, "攻城器械所的拆建筑倍率")
	_tuning.set_value("ally_blueprints.blueprints.hero_workshop.effect.hp_flat", 20.0)
	near(game.hero.max_hp(), 450.0 + 20.0, 0.01, "调小了也一样")
	ok(game.hero.hp <= game.hero.max_hp(), "英雄当前血量不超过新上限")
	bp._buildings.clear()
	game.queue_free()
	await frames(2)
	World.reset()


func _open_game(level_key: String):
	var inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	inst.level_key = level_key
	inst.round_seed_override = 1
	tree.root.add_child(inst)
	await frames(2)
	return inst
