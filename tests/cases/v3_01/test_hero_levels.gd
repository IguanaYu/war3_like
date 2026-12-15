extends "res://tests/support/test_case.gd"
## V3-01 验收：英雄最高 20 级（经验表前 9 级不变）、小技能 5 级、大招还是 3 级、
## 学技能的英雄等级门槛（普通 1/3/5/7/9，大招 6/11/16）、三份英雄数据的交叉检查、
## 以及"改了门槛数据，行为跟着变"。界面文字（4 级 / 满级）用教学关的真界面查。

const TEST_SAVE := "user://test_v3_01_save.json"

const MAP := Rect2(0, 0, 1600, 1600)

var ally: PlayerState
var enemy: PlayerState
var game_inst = null
var _save_path: String


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 73
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()


func teardown() -> void:
	super.teardown()
	tree.paused = false
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
	# 改过的调参数值恢复默认，再重读一遍底表
	tree.root.get_node("Tuning").reset_all()
	tree.root.get_node("DataRegistry").reload_all()
	World.reset()
	SaveData.file_path = _save_path
	SaveData.load_data()


# ---------------------------------------------------------------------------
# 经验表
# ---------------------------------------------------------------------------

func test_xp_table_first_nine_levels_unchanged() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(800, 800))
	await frames(2)
	near(hero.xp_for_level(2), 200.0, 0.001, "200 经验到 2 级（前 9 级没变）")
	near(hero.xp_for_level(3), 500.0, 0.001, "500 经验到 3 级")
	near(hero.xp_for_level(9), 4800.0, 0.001, "4800 经验到 9 级")


func test_levels_after_nine() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(800, 800))
	await frames(2)
	near(hero.xp_for_level(10), 5900.0, 0.001, "5900 到 10 级（新表）")
	near(hero.xp_for_level(16), 16700.0, 0.001, "16700 到 16 级")
	near(hero.xp_for_level(20), 27900.0, 0.001, "27900 到 20 级")
	hero.gain_xp(99999.0)
	eq(hero.level, 20, "99999 经验还是 20 级")
	eq(hero.skill_points, 20, "20 级一共 20 个技能点")
	near(hero.xp_to_next_level(), 0.0, 0.001, "满级后没有下一级")


# ---------------------------------------------------------------------------
# 学技能的等级门槛
# ---------------------------------------------------------------------------

func test_small_skill_gates() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(800, 800))
	await frames(2)
	hero.gain_xp(1400.0)                     # 5 级，5 个技能点
	eq(hero.level, 5, "1400 经验到 5 级")
	ok(hero.learn_skill(0), "暴风雪第 1 级：英雄 1 级门槛")
	ok(hero.learn_skill(0), "第 2 级：门槛 3 已过")
	ok(hero.learn_skill(0), "第 3 级：门槛 5 刚好")
	eq(hero.skill_level(0), 3, "5 级英雄能把暴风雪学到 3 级")
	ok(not hero.can_learn(0), "5 级英雄到不了暴风雪第 4 级")
	eq(hero.cannot_learn_reason(0), "7 级才能学", "提示写 7 级才能学")
	hero.gain_xp(1500.0)                     # 累计 2900 = 7 级
	eq(hero.level, 7, "到 7 级")
	ok(hero.learn_skill(0), "7 级学到第 4 级")
	hero.gain_xp(1900.0)                     # 累计 4800 = 9 级
	eq(hero.level, 9, "到 9 级")
	ok(hero.learn_skill(0), "9 级学到第 5 级")
	eq(hero.skill_level(0), 5, "暴风雪满级")
	ok(not hero.learn_skill(0), "再学失败")
	eq(hero.cannot_learn_reason(0), "已经满级", "满级后提示已经满级")


func test_ultimate_gates() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(800, 800))
	await frames(2)
	hero.gain_xp(2000.0)                     # 6 级
	eq(hero.level, 6, "2000 经验到 6 级")
	ok(hero.learn_skill(3), "6 级学大招第 1 级")
	eq(hero.skill_level(3), 1, "大招 1 级")
	hero.gain_xp(3900.0)                     # 累计 5900 = 10 级
	eq(hero.level, 10, "到 10 级")
	ok(not hero.learn_skill(3), "10 级学不了大招第 2 级")
	eq(hero.cannot_learn_reason(3), "11 级才能学", "提示写 11 级才能学")
	hero.gain_xp(1300.0)                     # 累计 7200 = 11 级
	ok(hero.learn_skill(3), "11 级学到第 2 级")
	hero.gain_xp(7200.0)                     # 累计 14400 = 15 级
	eq(hero.level, 15, "到 15 级")
	ok(not hero.learn_skill(3), "15 级学不了大招第 3 级")
	eq(hero.cannot_learn_reason(3), "16 级才能学", "提示写 16 级才能学")
	hero.gain_xp(2300.0)                     # 累计 16700 = 16 级
	ok(hero.learn_skill(3), "16 级学到第 3 级")
	eq(hero.skill_level(3), 3, "大招满级")


# ---------------------------------------------------------------------------
# 技能级数和第 4、5 级的数值
# ---------------------------------------------------------------------------

func test_skill_level_counts() -> void:
	for key in ["blizzard", "water_elemental", "brilliance_aura", "storm_bolt", "thunder_clap", "bash"]:
		eq(DataRegistry.get_skill(key).level_count(), 5, "%s 有 5 级" % key)
	for key in ["mass_teleport", "avatar"]:
		eq(DataRegistry.get_skill(key).level_count(), 3, "%s 还是 3 级" % key)
	# 两个英雄身上查一遍：非大招 5 级，大招 3 级
	for hero_key in ["hu_archmage", "hu_mountain_king"]:
		var hero = World.spawn_unit(hero_key, ally, Vector2(800, 800))
		for i in hero.skill_count():
			var data: SkillData = hero.skill_data(i)
			var expected := 3 if data.ultimate else 5
			eq(data.level_count(), expected, "%s 的 %s 级数" % [hero_key, data.key])


func test_level_4_and_5_values_take_effect() -> void:
	var mage = World.spawn_unit("hu_archmage", ally, Vector2(800, 800))
	mage.gain_xp(27900.0)                    # 20 级
	var blizzard: SkillData = mage.skill_data(0)
	eq(blizzard.mana_cost(5), 175, "暴风雪 5 级耗蓝 175")
	eq(int(blizzard.params(5).get("wave_damage", 0)), 120, "暴风雪 5 级一波打 120")
	# 山丘之王的风暴之锤 5 级：造个敌人锤一下，量它的眩晕
	var king = World.spawn_unit("hu_mountain_king", ally, Vector2(800, 900))
	king.gain_xp(4800.0)                     # 9 级，9 个技能点
	for i in 5:
		ok(king.learn_skill(0), "风暴之锤学到第 %d 级" % (i + 1))
	eq(int(king.skill_data(0).params(5).get("damage", 0)), 500, "5 级伤害 500")
	eq(int(king.skill_data(0).params(5).get("stun", 0)), 6, "5 级眩晕 6 秒")
	king.mana = king.max_mana()
	var victim = World.spawn_unit("hu_peasant", enemy, Vector2(1100, 900))
	await frames(1)
	victim.modifiers.add_modifier("v3_test", "max_hp", 2000.0)
	victim.hp = victim.max_hp()
	ok(king.cast_skill(0, Vector2.ZERO, victim), "锤出去了")
	ok(not victim.dead, "垫了血量的靶子活着")
	ok(victim._stun_until > GameClock.now, "敌人被眩晕")
	near(victim._stun_until - GameClock.now, 6.0, 0.1, "晕 6 秒")


# ---------------------------------------------------------------------------
# 三份数据的交叉检查
# ---------------------------------------------------------------------------

func test_validate_hero_tables() -> void:
	eq(DataRegistry.load_errors.size(), 0, "正常数据没有任何装载错误")
	eq(Array(DataRegistry.validate_hero_tables()), [], "正常数据查不出问题")
	# 经验表砍到 3 项：覆盖不了 20 级
	var bad_xp := {"max_level": 20, "xp_table": [0.0, 200.0, 500.0]}
	var problems: Array = DataRegistry.validate_hero_tables(bad_xp, {}, {})
	ok(problems.size() >= 1, "砍短的经验表查出来了")
	ok(String(problems[0]).contains("constants.json") and String(problems[0]).contains("xp_table"), "点名 constants.json 的 xp_table：%s" % problems[0])
	# 某个技能第 4 级少了 mana
	var levels := []
	for entry in DataRegistry.get_skill("blizzard").levels:
		levels.append(entry)
	var bad_levels: Array = levels.duplicate(true)
	bad_levels[3].erase("mana")
	var bad_skill := {"blizzard": {"ultimate": false, "levels": bad_levels}}
	problems = DataRegistry.validate_hero_tables({}, {}, bad_skill)
	ok(problems.size() >= 1, "缺字段的第 4 级查出来了")
	var named := false
	for line in problems:
		if String(line).contains("skills.json") and String(line).contains("blizzard") and String(line).contains("第 4 级") and String(line).contains("mana"):
			named = true
	ok(named, "点名 skills.json 的 blizzard 第 4 级少了 mana：%s" % str(problems))
	# 普通技能门槛表改成两项：五个小技能都装不下
	var bad_rules := {"skill_min_hero_level": [1.0, 3.0], "ultimate_min_hero_level": [6.0, 11.0, 16.0]}
	problems = DataRegistry.validate_hero_tables({}, bad_rules, {})
	ok(problems.size() >= 1, "改短的门槛表查出来了")
	named = false
	for line in problems:
		if String(line).contains("heroes.json") and String(line).contains("skill_min_hero_level"):
			named = true
	ok(named, "点名 heroes.json 的 skill_min_hero_level：%s" % str(problems))


# ---------------------------------------------------------------------------
# 改了数据，行为跟着变
# ---------------------------------------------------------------------------

func test_gate_change_takes_effect_live() -> void:
	var tuning = tree.root.get_node("Tuning")
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(800, 800))
	await frames(2)
	hero.gain_xp(4800.0)                     # 9 级，9 个技能点
	eq(hero.level, 9, "到 9 级")
	for i in 4:
		ok(hero.learn_skill(0), "先学到暴风雪第 %d 级" % (i + 1))
	eq(hero.skill_level(0), 4, "暴风雪 4 级")
	ok(bool(tuning.set_value("heroes.rules.skill_min_hero_level[4]", 12.0, false)["ok"]), "把第 5 级的门槛改成 12 级")
	ok(not hero.can_learn(0), "9 级英雄学不了第 5 级了")
	ok(hero.cannot_learn_reason(0).contains("12 级"), "提示跟着写 12 级才能学：%s" % hero.cannot_learn_reason(0))
	tuning.reset_value("heroes.rules.skill_min_hero_level[4]")
	ok(hero.can_learn(0), "恢复默认之后又能学")
	ok(hero.learn_skill(0), "学到第 5 级")
	eq(hero.skill_level(0), 5, "暴风雪满级")


# ---------------------------------------------------------------------------
# 界面文字：4 级 / 满级
# ---------------------------------------------------------------------------

func test_skill_button_text_at_level_4_and_5() -> void:
	game_inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game_inst.level_key = "tutorial"
	game_inst.round_seed_override = 73   # 本局种子定死（V3-03，总览 3.1）
	tree.root.add_child(game_inst)
	await frames(3)
	var hud = game_inst.hud
	var hero = game_inst.hero
	ok(hero != null and is_instance_valid(hero), "教学关里有英雄")
	if hero == null:
		return
	hero.gain_xp(2900.0)                     # 累计 2900 = 7 级，7 个技能点
	for i in 4:
		hero.learn_skill(0)
	await frames(2)
	eq(hero.skill_level(0), 4, "暴风雪 4 级")
	eq(hud.skill_buttons[0].level_text(), "4 级", "按钮上写 4 级")
	hero.gain_xp(1900.0)                     # 累计 4800 = 9 级
	hero.learn_skill(0)
	await frames(2)
	eq(hero.skill_level(0), 5, "暴风雪满级")
	eq(hud.skill_buttons[0].level_text(), "满级", "按钮上写满级")
