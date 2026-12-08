extends "res://tests/support/test_case.gd"
## PR8 验收（局外养成）：数据读入、天赋的价钱和等级、装备的购买 / 携带 / 格子、英雄的解锁和选择、
## 存档新旧版本、开局时天赋和装备真的加到了英雄和队友身上、选了哪个英雄就生成哪个。

const MAP := Rect2(0, 0, 1600, 1600)

var real_path: String
var game_inst = null


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 59
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	real_path = SaveData.file_path
	SaveData.file_path = "user://test_meta_save.json"
	SaveData.reset()


func teardown() -> void:
	super.teardown()
	tree.paused = false
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
	game_inst = null
	World.reset()
	SaveData.reset()
	SaveData.file_path = real_path
	SaveData.load_data()


func test_meta_data_loads() -> void:
	eq(DataRegistry.load_errors.size(), 0, "数据文件都存在且能解析")
	eq(DataRegistry.talents.size(), 3, "三系天赋")
	eq(DataRegistry.items.size(), 6, "六件装备")
	eq(DataRegistry.meta_heroes.size(), 2, "两个英雄")
	eq(int(DataRegistry.meta.get("equip_slots", 0)), 2, "两格装备")
	var costs: Array = DataRegistry.get_talent("might")["costs"]
	eq(costs.map(func(c) -> int: return int(c)), [80, 160, 280], "勇武的价钱按级排")
	eq(int(DataRegistry.get_hero_meta("hu_mountain_king")["cost"]), 300, "山丘之王 300 功勋解锁")
	eq(int(DataRegistry.get_hero_meta("hu_archmage")["cost"]), 0, "大法师免费")


func test_new_save_has_default_hero_and_nothing_bought() -> void:
	ok(SaveData.is_hero_unlocked("hu_archmage"), "开局就有大法师")
	ok(not SaveData.is_hero_unlocked("hu_mountain_king"), "山丘之王锁着")
	eq(SaveData.selected_hero, "hu_archmage", "默认用大法师")
	eq(SaveData.talent_level("might"), 0, "没买天赋")
	ok(not SaveData.owns_item("ring") and SaveData.equipped.is_empty(), "没买装备")


func test_buy_talent_costs_merit_and_caps_at_max_level() -> void:
	SaveData.merits = 1000
	eq(SaveData.talent_cost("might"), 80, "勇武第 1 级 80")
	ok(SaveData.buy_talent("might"), "买得起")
	eq(SaveData.merits, 920, "扣了 80")
	eq(SaveData.talent_level("might"), 1, "1 级")
	eq(SaveData.talent_cost("might"), 160, "第 2 级 160")
	SaveData.buy_talent("might")
	SaveData.buy_talent("might")
	eq(SaveData.talent_level("might"), 3, "3 级")
	eq(SaveData.merits, 480, "一共花了 80 + 160 + 280")
	eq(SaveData.talent_cost("might"), -1, "满级之后没有下一级")
	ok(not SaveData.buy_talent("might"), "满级不能再买")
	eq(SaveData.merits, 480, "没扣钱")
	ok(FileAccess.file_exists(SaveData.file_path), "买了就存盘")


func test_cannot_buy_without_enough_merit() -> void:
	SaveData.merits = 50
	ok(not SaveData.buy_talent("might"), "50 功勋买不起 80 的天赋")
	eq(SaveData.talent_level("might"), 0, "等级没变")
	eq(SaveData.merits, 50, "钱没动")
	ok(not SaveData.buy_item("ring"), "装备也买不起")


func test_items_are_bought_once_and_equipped_in_two_slots() -> void:
	SaveData.merits = 1000
	ok(SaveData.buy_item("ring"), "买生命戒指")
	ok(not SaveData.buy_item("ring"), "已经有了不能再买")
	eq(SaveData.merits, 940, "只扣一次 60")
	ok(not SaveData.is_equipped("ring"), "买了不等于带上")
	ok(SaveData.toggle_equip("ring"), "带上")
	ok(SaveData.is_equipped("ring"), "带上了")
	SaveData.buy_item("blade")
	SaveData.buy_item("amulet")
	ok(SaveData.toggle_equip("blade"), "第二件")
	ok(not SaveData.toggle_equip("amulet"), "两格都满了，第三件带不上")
	eq(SaveData.equipped.size(), 2, "还是两件")
	ok(SaveData.toggle_equip("ring"), "取下生命戒指")
	ok(not SaveData.is_equipped("ring"), "取下了")
	ok(SaveData.toggle_equip("amulet"), "空出格子就能带")
	ok(not SaveData.toggle_equip("tome"), "没买的不能带")


func test_hero_unlock_and_select() -> void:
	ok(not SaveData.select_hero("hu_mountain_king"), "没解锁的不能选")
	eq(SaveData.selected_hero, "hu_archmage", "还是大法师")
	SaveData.merits = 250
	ok(not SaveData.unlock_hero("hu_mountain_king"), "250 功勋不够 300")
	SaveData.merits = 320
	ok(SaveData.unlock_hero("hu_mountain_king"), "解锁")
	eq(SaveData.merits, 20, "扣了 300")
	ok(not SaveData.unlock_hero("hu_mountain_king"), "已解锁的不能再解锁")
	eq(SaveData.merits, 20, "没再扣")
	ok(SaveData.select_hero("hu_mountain_king"), "选山丘之王")
	eq(SaveData.selected_hero, "hu_mountain_king", "下一局用他")


func test_meta_survives_save_and_load() -> void:
	SaveData.merits = 1000
	SaveData.buy_talent("might")
	SaveData.buy_talent("resilience")
	SaveData.buy_item("ring")
	SaveData.toggle_equip("ring")
	SaveData.unlock_hero("hu_mountain_king")
	SaveData.select_hero("hu_mountain_king")
	SaveData.merits = 0
	SaveData.talents = {}
	SaveData.items = {}
	SaveData.equipped = []
	SaveData.heroes = {}
	SaveData.selected_hero = "hu_archmage"
	SaveData.load_data()
	eq(SaveData.talent_level("might"), 1, "天赋读回来")
	eq(SaveData.talent_level("resilience"), 1, "第二系也读回来")
	ok(SaveData.owns_item("ring") and SaveData.is_equipped("ring"), "装备和携带读回来")
	ok(SaveData.is_hero_unlocked("hu_mountain_king"), "英雄解锁读回来")
	eq(SaveData.selected_hero, "hu_mountain_king", "选择读回来")
	eq(SaveData.merits, 1000 - 80 - 60 - 60 - 300, "功勋读回来")


func test_version_one_save_is_upgraded() -> void:
	# PR7 的存档：只有版本号、功勋、成绩、解锁的关卡
	var f := FileAccess.open(SaveData.file_path, FileAccess.WRITE)
	f.store_string('{"version": 1, "merits": 77, "best": {"tutorial": {"time": 300, "camps": 1}}, "unlocked": ["tutorial", "standard"]}')
	f.close()
	SaveData.load_data()
	eq(SaveData.merits, 77, "功勋照读")
	ok(SaveData.is_level_unlocked("standard"), "关卡解锁照读")
	eq(SaveData.talent_level("might"), 0, "养成部分按新的算")
	ok(SaveData.equipped.is_empty(), "没带装备")
	ok(SaveData.is_hero_unlocked("hu_archmage") and not SaveData.is_hero_unlocked("hu_mountain_king"), "只有默认英雄")
	SaveData.save_data()
	SaveData.load_data()
	eq(SaveData.merits, 77, "再存再读也不丢")


func _open_game(level_key: String = "tutorial"):
	game_inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game_inst.level_key = level_key
	game_inst.round_seed_override = 59   # 本局种子定死（V3-03，总览 3.1）
	tree.root.add_child(game_inst)
	await frames(3)
	return game_inst


func test_talents_and_items_apply_at_level_start() -> void:
	SaveData.merits = 3000
	SaveData.buy_talent("might")
	SaveData.buy_talent("might")
	SaveData.buy_talent("logistics")
	SaveData.buy_talent("resilience")
	SaveData.buy_talent("resilience")
	SaveData.buy_item("ring")
	SaveData.buy_item("blade")
	SaveData.buy_item("tome")
	SaveData.toggle_equip("ring")
	SaveData.toggle_equip("blade")
	var game = await _open_game("tutorial")
	var hero = game.hero
	var hs = hero.hero_stats
	# 勇武 2 级：三围各 +4
	near(hero.strength, hs.strength + 4.0, 0.001, "勇武加了力量")
	near(hero.agility, hs.agility + 4.0, 0.001, "勇武加了敏捷")
	near(hero.intelligence, hs.intelligence + 4.0, 0.001, "勇武加了智力")
	# 生命戒指：血上限 +150（力量 +4 还带 100 血）
	near(hero.max_hp(), 450.0 + 100.0 + 150.0, 0.001, "血上限：450 + 勇武的 100 + 戒指的 150")
	# 淬毒之刃：攻击 +6（带了，没带的智慧之书不算）
	near(hero.modifiers.get_value("attack_damage"), 24.0 + 4.0 + 6.0, 0.001, "攻击：24 + 主属性 4 + 刃 6")
	near(hero.mana, hero.max_mana(), 0.001, "装备是开局戴着的：加完回满")
	# 统御 1 级：友军收入 +10%
	near(game.ally_player().income_mult, 1.1, 0.001, "统御加了友军的收入")
	# 坚韧 2 级：复活时间 -6 秒
	near(hero.respawn_bonus_seconds, -6.0, 0.001, "坚韧改了复活时间")
	hero.take_damage(99999.0, null, "normal", true)
	near(hero.respawn_seconds, 17.0 - 6.0, 0.001, "1 级英雄 17 秒复活，减 6 秒")


func test_respawn_talent_stacks_and_has_a_floor() -> void:
	SaveData.merits = 1000
	for i in 3:
		SaveData.buy_talent("resilience")
	var game = await _open_game()
	game.hero.take_damage(99999.0, null, "normal", true)
	near(game.hero.respawn_seconds, 17.0 - 9.0, 0.001, "坚韧 3 级：17 - 9 = 8 秒")
	# 减得再多也不会低于 3 秒
	game.hero._respawn()
	game.hero.respawn_bonus_seconds = -99.0
	game.hero.take_damage(99999.0, null, "normal", true)
	near(game.hero.respawn_seconds, 3.0, 0.001, "复活时间最少 3 秒")


func test_selected_hero_is_spawned() -> void:
	SaveData.merits = 400
	SaveData.unlock_hero("hu_mountain_king")
	SaveData.select_hero("hu_mountain_king")
	var game = await _open_game()
	eq(game.hero.stats.key, "hu_mountain_king", "生成了山丘之王")
	eq(game.hero.skill_data(0).key, "storm_bolt", "技能是山丘之王的")
	eq(game.hud.skill_buttons[0].name_text(), "风暴之锤", "HUD 的技能按钮跟着换")
	ok(game.hud.hero_name_label.text.contains("山丘之王"), "HUD 的名字跟着换")
	# 第一局用完就关：不关的话这一局会一直活在 root 下、连着全局信号，干扰后面所有的测试文件
	# （2026-12-08 V3-18 收尾时查出来的：它的战报用例收到了这一局发来的卡）
	game.free()
	# 存档里选了个没解锁的（存档被改坏了）：退回默认英雄
	SaveData.heroes.erase("hu_mountain_king")
	var game2 = await _open_game("tutorial")
	eq(game2.hero.stats.key, "hu_archmage", "没解锁就用大法师")


func test_no_meta_means_no_change() -> void:
	var game = await _open_game()
	near(game.hero.strength, game.hero.hero_stats.strength, 0.001, "没买天赋三围不变")
	near(game.hero.max_hp(), 450.0, 0.001, "没带装备血上限不变")
	near(game.ally_player().income_mult, 1.0, 0.001, "友军收入不变")
