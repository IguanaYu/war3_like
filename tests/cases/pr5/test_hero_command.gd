extends "res://tests/support/test_case.gd"
## PR5 验收（英雄指令的决策逻辑）：按技能键时是"学"还是"放"、选目标的流程、
## 放不了时的提示、取消选目标。这里直接调用指令脚本的函数；真实的按键要带窗口试。

const HeroScript := preload("res://scripts/units/hero.gd")
const HeroCommandScript := preload("res://scripts/systems/hero_command.gd")

const MAP := Rect2(0, 0, 1600, 1600)

var ally: PlayerState
var enemy: PlayerState
var alerts: Array[String] = []
var _commands: Array = []   # 本用例造出来的指令节点（都挂在 root 下），teardown 要放掉


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 41
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	alerts = []
	_commands = []
	listen(EventBus.alert, func(message: String, _pos: Vector2) -> void:
		alerts.append(message))


## 指令节点是往 root 下加的，用完要放掉：不放的话它会一直活在树里、连着输入和全局信号，
## 干扰后面的测试文件（2026-12-08 排查“测试跑完 root 下还留着节点”时查出来的）
func teardown() -> void:
	for command in _commands:
		if is_instance_valid(command):
			command.free()
	_commands = []
	super.teardown()


## 造英雄和指令节点
func _make(key: String) -> Dictionary:
	var hero = World.spawn_unit(key, ally, Vector2(800, 800))
	var command: HeroCommandScript = HeroCommandScript.new()
	tree.root.add_child(command)
	_commands.append(command)
	command.bind_hero(hero)
	await frames(2)
	return {"hero": hero, "command": command}


func test_unlearned_skill_key_learns_it() -> void:
	var made := await _make("hu_archmage")
	var hero = made["hero"]
	var command = made["command"]
	command._press_skill(0)
	eq(hero.skill_level(0), 1, "没学的技能按一下就学")
	eq(hero.skill_points, 0, "用掉技能点")
	ok(alerts.size() == 1 and alerts[0].contains("暴风雪"), "提示学会了什么：%s" % str(alerts))
	ok(not command.is_aiming(), "这一下只是学，没有进入选目标")


func test_point_skill_asks_for_target_then_casts() -> void:
	var made := await _make("hu_archmage")
	var hero = made["hero"]
	var command = made["command"]
	command._press_skill(0)                     # 学
	command._press_skill(0)                     # 已经学了：暴风雪要选点
	ok(command.is_aiming(), "进入选目标")
	ok(command.aiming_text().contains("暴风雪"), "提示里写了技能名")
	near(hero.mana, hero.max_mana(), 0.001, "还没放，法力没扣")
	command._confirm_aim(hero.global_position + Vector2(400, 0))
	ok(not command.is_aiming(), "选完退出选目标")
	eq(hero.channel_count(), 1, "开始引导暴风雪")
	near(hero.mana, hero.max_mana() - 75.0, 0.001, "扣了法力")


func test_right_click_or_escape_cancels_aiming() -> void:
	var made := await _make("hu_archmage")
	var hero = made["hero"]
	var command = made["command"]
	command._press_skill(0)
	command._press_skill(0)
	ok(command.is_aiming(), "在选目标")
	command._cancel_aim()
	ok(not command.is_aiming(), "取消")
	eq(hero.channel_count(), 0, "没有放")
	eq(command.aiming_text(), "", "没有提示")


func test_enemy_target_skill_rejects_allies_and_buildings() -> void:
	var made := await _make("hu_mountain_king")
	var hero = made["hero"]
	var command = made["command"]
	var friend = World.spawn_unit("hu_footman", ally, Vector2(900, 800))
	var foe = World.spawn_unit("or_grunt", enemy, Vector2(1000, 800))
	var hall = World.spawn_building("hu_town_hall", ally, Rect2i(30, 30, 4, 4), 1.0)
	await frames(2)
	command._press_skill(0)                     # 学风暴之锤
	command._press_skill(0)                     # 选目标
	ok(command.is_aiming(), "风暴之锤要选一个敌方单位")
	command._confirm_aim(friend.global_position)
	ok(alerts.size() >= 1 and alerts[alerts.size() - 1].contains("敌方单位"), "点到自己人：提示要点敌方单位：%s" % str(alerts[alerts.size() - 1]))
	near(hero.mana, hero.max_mana(), 0.001, "没放，法力没扣")
	command._press_skill(0)
	command._confirm_aim(hall.center())
	near(hero.mana, hero.max_mana(), 0.001, "点到建筑也不放")
	command._press_skill(0)
	command._confirm_aim(foe.global_position)
	near(hero.mana, hero.max_mana() - 75.0, 0.001, "点到敌人：放出去了")
	ok(foe._stun_until > GameClock.now, "敌人被眩晕")


func test_no_target_skill_casts_immediately() -> void:
	var made := await _make("hu_mountain_king")
	var hero = made["hero"]
	var command = made["command"]
	command._press_skill(1)                     # 学雷霆一击
	command._press_skill(1)                     # 不用选目标
	ok(not command.is_aiming(), "雷霆一击不用选目标")
	ok(hero.cooldown_left(1) > 5.0, "直接放了")


func test_passive_key_explains() -> void:
	var made := await _make("hu_mountain_king")
	var hero = made["hero"]
	var command = made["command"]
	command._press_skill(2)                     # 学重击（被动）
	command._press_skill(2)
	near(hero.cooldown_left(2), 0.0, 0.001, "被动技能没有冷却")
	ok(alerts.size() >= 1 and alerts[alerts.size() - 1].contains("被动"), "提示是被动技能")


func test_ctrl_key_upgrades_and_explains_why_not() -> void:
	var made := await _make("hu_archmage")
	var hero = made["hero"]
	var command = made["command"]
	command._try_learn(0)
	ok(alerts.size() == 1 and alerts[0].contains("还没学"), "还没学的时候 Ctrl+键：提示先按一下学")
	command._press_skill(0)                     # 学 1 级
	hero.gain_xp(200.0)                         # 2 级，1 个技能点
	command._try_learn(0)
	eq(hero.skill_level(0), 1, "2 级还不能学暴风雪 2 级")
	ok(alerts[alerts.size() - 1].contains("3 级"), "提示要 3 级：%s" % alerts[alerts.size() - 1])
	hero.gain_xp(300.0)                         # 3 级
	command._try_learn(0)
	eq(hero.skill_level(0), 2, "3 级升到暴风雪 2 级")


func test_ultimate_needs_level_6() -> void:
	var made := await _make("hu_archmage")
	var hero = made["hero"]
	var command = made["command"]
	command._press_skill(3)
	eq(hero.skill_level(3), 0, "1 级学不了大招")
	ok(alerts[alerts.size() - 1].contains("6 级"), "提示要 6 级：%s" % alerts[alerts.size() - 1])
	hero.gain_xp(2000.0)
	command._press_skill(3)
	eq(hero.skill_level(3), 1, "6 级学了大招")
	ok(not command.is_aiming(), "这一下只是学")
	command._try_learn(3)
	eq(hero.skill_level(3), 1, "6 级学不了大招第 2 级")
	ok(alerts[alerts.size() - 1].contains("11 级"), "提示要 11 级：%s" % alerts[alerts.size() - 1])
	command._press_skill(3)
	ok(command.is_aiming(), "再按一次才进入选目标：群体传送要选一个己方单位或建筑")


func test_hero_lines_when_dead() -> void:
	var made := await _make("hu_archmage")
	var hero = made["hero"]
	var command = made["command"]
	hero.take_damage(99999.0, null, "spell", true)
	command._press_skill(0)
	eq(hero.skill_level(0), 0, "死了不能学技能")
	ok(alerts.size() >= 1 and alerts[alerts.size() - 1].contains("倒下了"), "死亡时发提示：%s" % alerts[alerts.size() - 1])
	near(hero.respawn_time_left(), 17.0, 0.5, "在等复活")


func test_main_scene_shows_hero_panel() -> void:
	# 主场景里的英雄是英雄脚本，HUD 的英雄面板里有他的名字、等级、技能点提示和四个技能按钮（PR7 换成了 HUD）
	var inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	inst.round_seed_override = 41   # 本局种子定死（V3-03，总览 3.1）
	tree.root.add_child(inst)
	await frames(6)
	var hero = null
	for u in World.units:
		if u.stats.kind == "hero":
			hero = u
	ok(hero != null, "主场景里有一个英雄")
	if hero != null:
		ok(hero is HeroScript, "是英雄脚本")
		eq(hero.skill_count(), 4, "四个技能")
		eq(hero.skill_points, 1, "开局 1 个技能点")
	var hud = inst.get_node("Hud")
	ok(hud.hero_name_label.text.contains("大法师") and hud.hero_name_label.text.contains("Lv1"), "面板里有名字和等级：%s" % hud.hero_name_label.text)
	ok(hud.hero_status_label.text.contains("技能点"), "有技能点时提示去学技能：%s" % hud.hero_status_label.text)
	eq(hud.skill_buttons.size(), 4, "四个技能按钮")
	ok(hud.skill_buttons[0].name_text() == "暴风雪" and hud.skill_buttons[0].level_text() == "未学", "第一个按钮是没学的暴风雪")
	ok(hud.skill_buttons[3].name_text() == "群体传送", "第四个按钮是大招")
	ok(hud.help_text().contains("Alt+左键"), "按键提示里有发信号的按键")
	inst.free()
	World.reset()
