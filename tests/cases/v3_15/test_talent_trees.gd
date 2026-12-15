extends "res://tests/support/test_case.gd"
## V3-15 天赋树。数据和存档（第 1 小块）：树的固定数据、买 / 退 / 行的开合、功勋不够和
## 写盘失败、山丘之王的树先买后解锁、第 2 版存档自动迁移退款、改了价钱存档跟着变。
## 生效（第 2 小块）：英雄树只对本英雄生效、卡池、队友树、通用树、出门带书、
## 改内存里的表重开一局效果跟着变。界面在第 3 小块。
## 每个用例都把 SaveData.file_path 指到测试文件，不碰玩家的真存档。

const TEST_PATH := "user://test_v3_15_talents.json"
const LoadoutPreview := preload("res://scripts/stats/loadout_preview.gd")

var real_path: String
var game_inst = null
var _reports: Array = []          # 收到的 kind == loadout / book_used 的战报


func setup() -> void:
	World.reset()
	PathGrid.setup(Rect2(0, 0, 2560, 1920))
	World.rng.seed = 15
	tree.paused = false
	# 无头模式下窗口默认不是 1280 x 720，界面按错的尺寸排版
	tree.root.size = Vector2i(1280, 720)
	real_path = SaveData.file_path
	SaveData.file_path = TEST_PATH
	SaveData.reset()
	_reports = []
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void:
		var kind := String(payload.get("kind", ""))
		if kind == "loadout" or kind == "book_used":
			_reports.append(payload))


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


## 开一局教学关（英雄按存档里选的来，种子固定）
func _open_game(seed_value: int = 15):
	game_inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game_inst.level_key = "tutorial"
	game_inst.round_seed_override = seed_value
	tree.root.add_child(game_inst)
	await frames(3)
	return game_inst


## 关掉这一局（当场释放，全局信号不能留到下一个用例）
func _close_game() -> void:
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
	game_inst = null
	World.reset()


func _ally_unit_count(game, stats_key: String) -> int:
	var count := 0
	for unit in World.alive_units_of(game.ally_player()):
		if is_instance_valid(unit) and not unit.dead and unit.stats.key == stats_key:
			count += 1
	return count


func _ally_building_count(game, stats_key: String) -> int:
	var count := 0
	for building in World.buildings_of(game.ally_player()):
		if is_instance_valid(building) and not building.dead and building.is_constructed \
				and building.stats.key == stats_key:
			count += 1
	return count


func _worker_count(game) -> int:
	var count := 0
	for unit in World.alive_units_of(game.ally_player()):
		if is_instance_valid(unit) and not unit.dead and unit.stats.kind == "worker":
			count += 1
	return count


func _gathering_workers(game) -> int:
	var count := 0
	for unit in World.alive_units_of(game.ally_player()):
		if is_instance_valid(unit) and not unit.dead and unit.stats.kind == "worker" \
				and String(unit.resource_type) != "":
			count += 1
	return count


func _entry_has_blue_or_better(entry: Dictionary) -> bool:
	for key in entry.get("cards", []):
		if String(DataRegistry.get_skill_upgrade(String(key)).get("rarity", "")) != "white":
			return true
	return false


## 树的固定数据：36 格、行数、880 的账、卡和科技的 talent 指回
func test_tree_data_defines_thirty_six_nodes() -> void:
	eq(DataRegistry.load_errors.size(), 0, "数据文件都存在且能解析（含天赋树检查）")
	eq(DataRegistry.talent_nodes.size(), 36, "五棵树一共 36 格")
	eq(int(DataRegistry.talent_trees.get("rules", {}).get("row_unlock_count", 0)), 2, "上一行买满 2 格下一行才开")
	var rows_expect := {"archmage": [3, 3, 3], "mountain_king": [3, 3, 3], "army": [2, 2, 2], "economy": [2, 2, 2], "general": [6]}
	var total := 0
	for tree in DataRegistry.talent_trees.get("trees", []):
		var tree_key := String(tree.get("key", ""))
		# JSON 里的数读进来是浮点，比之前先收成整数
		eq(tree.get("rows", []).map(func(x) -> int: return int(x)), rows_expect[tree_key], "%s 的行数" % tree_key)
		var prices: Array = tree.get("prices", [])
		for r in tree.get("rows", []).size():
			total += int(prices[r]) * int(tree["rows"][r])
		if tree.has("hero"):
			ok(DataRegistry.meta_heroes.has(String(tree["hero"])), "%s 的 hero 是已登记的英雄" % tree_key)
	eq(total + int(DataRegistry.get_hero_meta("hu_mountain_king").get("cost", 0)), 880,
		"全树价钱加山丘之王解锁价 = 880")
	# 展开表里的每一格都带着它属于哪棵树、第几行
	eq(String(DataRegistry.talent_nodes["am_4"].get("tree", "")), "archmage", "am_4 在大法师树")
	eq(int(DataRegistry.talent_nodes["am_4"].get("row", -1)), 1, "am_4 在第二行")
	eq(String(DataRegistry.talent_nodes["eco_6"].get("tree", "")), "economy", "eco_6 在经济树")
	# 6 个加卡的格子和 4 个加科技的格子：指向的东西存在，并且它的 talent 就是这一格
	for key in ["am_4", "am_5", "am_6", "mk_4", "mk_5", "mk_6"]:
		var card: Dictionary = DataRegistry.get_skill_upgrade(String(DataRegistry.talent_nodes[key].get("effect", {}).get("card", "")))
		ok(not card.is_empty(), "%s 指向的卡存在" % key)
		eq(String(card.get("talent", "")), key, "%s 指向的卡的 talent 指回来" % key)
	for key in ["army_3", "army_4", "eco_3", "eco_4"]:
		var tech: Dictionary = DataRegistry.get_ally_tech(String(DataRegistry.talent_nodes[key].get("effect", {}).get("tech", "")))
		ok(not tech.is_empty(), "%s 指向的科技存在" % key)
		eq(String(tech.get("talent", "")), key, "%s 指向的科技的 talent 指回来" % key)


## 校验（规格 3.1）：把一格的 card 改成不存在的，检查要报错
func test_validation_reports_a_bad_card_reference() -> void:
	var doc: Dictionary = DataRegistry.raw_defaults.get("meta", {}).duplicate(true)
	var fixed := false
	for tree in doc.get("talent_trees", {}).get("trees", []):
		for node in tree.get("nodes", []):
			if String(node.get("key", "")) == "am_4":
				node["effect"]["card"] = "no_such_card"
				fixed = true
	ok(fixed, "测试自己先把深度冰冻指向一张不存在的卡")
	var problems := DataRegistry.validate_talent_trees(doc)
	var named := false
	for problem in problems:
		if String(problem).contains("am_4"):
			named = true
	ok(named and not problems.is_empty(), "指向不存在的卡会被查出来并点到 am_4")


## 买：扣功勋；第一行买满 2 格第二行才开，第三行还锁着
func test_buy_deducts_merit_and_opens_the_next_row() -> void:
	SaveData.merits = 100
	ok(SaveData.buy_talent("am_1"), "买初始法力（第一行 20）")
	eq(SaveData.merits, 80, "扣了 20")
	ok(SaveData.has_talent("am_1"), "买着了")
	ok(not SaveData.is_row_unlocked("am_4"), "第一行只买了 1 格，第二行还没开")
	ok(not SaveData.buy_talent("am_4"), "没开的行买不了")
	ok(SaveData.buy_talent("am_2"), "再买初始生命（也是第一行的 20）")
	eq(SaveData.merits, 60, "剩 60")
	ok(SaveData.is_row_unlocked("am_4"), "第一行买满 2 格，第二行开了")
	ok(not SaveData.is_row_unlocked("am_7"), "第三行还锁着")


## 行的规矩：队友树每行两格要买满；通用树只有一行，六格随便买
func test_row_rules_per_tree() -> void:
	SaveData.merits = 300
	ok(not SaveData.is_row_unlocked("army_3"), "队友树第二行没开")
	ok(not SaveData.buy_talent("army_3"), "没开就买不了")
	ok(SaveData.buy_talent("army_1") and SaveData.buy_talent("army_2"), "买满第一行两格")
	ok(SaveData.is_row_unlocked("army_3"), "第二行开了")
	ok(SaveData.buy_talent("gen_4"), "通用树没买 gen_1 也能买 gen_4")
	ok(SaveData.buy_talent("gen_6"), "同一行里想买几格买几格")


## 退：功勋还回来；下一行靠它才开着的格子要先退下一行
func test_refund_gives_merits_back_and_respects_row_lock() -> void:
	SaveData.merits = 100
	SaveData.buy_talent("am_1")
	SaveData.buy_talent("am_2")
	SaveData.buy_talent("am_4")
	eq(SaveData.talents_spent(), 65, "已花 20+20+25（第三格在第二行）")
	ok(not SaveData.can_refund_talent("am_1"), "退了 am_1 第二行就关了：先退下一行")
	ok(SaveData.can_refund_talent("am_4"), "第二行的格子随时能退")
	ok(SaveData.refund_talent("am_4"), "退回深度冰冻")
	eq(SaveData.merits, 60, "25 功勋还回来了")
	ok(SaveData.can_refund_talent("am_1"), "下一行没有买着的格子了，可以退")
	ok(SaveData.refund_talent("am_1") and SaveData.refund_talent("am_2"), "剩下的也退掉")
	eq(SaveData.merits, 100, "功勋一分不少")
	eq(SaveData.talents_spent(), 0, "树里已花 0")


## 功勋不够买不起；写盘失败也返回 false，内存不变
func test_insufficient_merits_and_failed_write_do_not_change_memory() -> void:
	SaveData.merits = 10
	ok(not SaveData.buy_talent("am_1"), "功勋不够买不起")
	eq(SaveData.merits, 10, "功勋没动")
	ok(not SaveData.has_talent("am_1"), "天赋没买着")
	# 指到一个写不了的路径：目录不存在，临时文件建不出来
	SaveData.merits = 100
	SaveData.file_path = "user://v3_15_no_such_dir/save.json"
	ok(not SaveData.buy_talent("am_1"), "写盘失败返回 false")
	eq(SaveData.merits, 100, "内存里的功勋不变")
	ok(not SaveData.has_talent("am_1"), "内存里的天赋不变")
	SaveData.file_path = TEST_PATH


## 没解锁山丘之王也能买他的树（设计文档：先点着他的格子，第 2 关首通后就能加满）。
## 带着大法师进关时这些格子不生效——那一半在生效的用例里（第 2 小块补）
func test_mountain_king_tree_can_be_bought_before_he_is_unlocked() -> void:
	ok(not SaveData.is_hero_unlocked("hu_mountain_king"), "山丘之王还没解锁")
	SaveData.merits = 100
	ok(SaveData.buy_talent("mk_1"), "他的树照样能买")
	eq(SaveData.merits, 80, "扣了 20")


## 老存档（第 2 版）自动升级：旧天赋、旧装备的功勋全部退回，英雄解锁保留
func test_v2_save_migrates_with_full_refund() -> void:
	var f := FileAccess.open(TEST_PATH, FileAccess.WRITE)
	f.store_string('{"version":2,"merits":50,"best":{},"unlocked":["tutorial","standard"],"talents":{"might":2,"resilience":1},"items":["amulet","blade"],"equipped":["amulet"],"heroes":["hu_mountain_king"],"selected_hero":"hu_mountain_king"}')
	f.close()
	SaveData.load_data()
	eq(SaveData.merits, 690, "功勋 = 50 + 勇武 2 级 240 + 坚韧 1 级 60 + 装备 140 + 山丘之王多付的 200")
	ok(SaveData.talents.is_empty(), "旧天赋清空")
	ok(SaveData.items.is_empty(), "旧装备清空")
	ok(SaveData.equipped.is_empty(), "带着的装备也清了")
	ok(SaveData.is_hero_unlocked("hu_mountain_king"), "英雄解锁保留")
	eq(SaveData.selected_hero, "hu_mountain_king", "选中的英雄保留")
	ok(SaveData.is_level_unlocked("standard"), "关卡进度保留")
	ok(SaveData.save_data(), "迁移后能存盘")
	var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(TEST_PATH))
	eq(int(saved.get("version", 0)), 3, "存盘以后是第 3 版")


## 开局带的装备：gen_1 买了才能选，选了存进 equipped，读档还在；gen_1 没买选不了
func test_start_item_needs_gen_1_and_survives_a_reload() -> void:
	ok(not SaveData.set_start_item("amulet"), "gen_1 没买，选不了开局装备")
	SaveData.merits = 100
	ok(SaveData.buy_talent("gen_1"), "买通用树第一格（10）")
	eq(SaveData.merits, 90, "扣了 10")
	ok(SaveData.set_start_item("amulet"), "选力量护符开局带着")
	eq(SaveData.equipped, ["amulet"], "记在 equipped 里")
	SaveData.load_data()
	eq(SaveData.equipped, ["amulet"], "读档以后还带着")
	ok(not SaveData.set_start_item("no_such_item"), "不认识的装备选不了")
	SaveData.clear_start_item()
	eq(SaveData.equipped, [], "清掉以后不带了")
	SaveData.load_data()
	eq(SaveData.equipped, [], "读档以后还是不带")


## 改了数据行为跟着变（存档和校验这一半；界面"已花 X / 880"那一半在第 3 小块）：
## 改一个格子的价钱，买、已花、退款都按新价钱算；校验只在读底表时做，改价不触发、不报错
func test_price_change_follows_data_and_validation_stays_clean() -> void:
	var tree: Dictionary = DataRegistry.talent_trees["trees"][0]
	var original_price: int = int(tree["prices"][0])
	SaveData.merits = 100
	tree["prices"][0] = 30
	eq(SaveData.talent_cost("am_1"), 30, "价钱按改过的算")
	ok(SaveData.buy_talent("am_1"), "买一格")
	eq(SaveData.merits, 70, "扣的是改过的 30")
	eq(SaveData.talents_spent(), 30, "已花也按改过的算")
	ok(DataRegistry.load_errors.is_empty(), "880 的账在启动时对过底表，改价不触发校验也不报错")
	tree["prices"][0] = original_price
	eq(SaveData.talents_spent(), 20, "价钱改回去，已花跟着回到 20")
	ok(SaveData.refund_talent("am_1"), "退回")
	eq(SaveData.merits, 90, "退款按现在的价钱还（30 买的、20 退的）")


# ---------------------------------------------------------------------------
# 生效（第 2 小块）
# ---------------------------------------------------------------------------

## 英雄树只对本英雄生效：大法师树的格子都生效（含属性详情的来源），
## 同时买了 mk_1（山丘之王的血）和 mk_2（山丘之王的护甲）也不加——带着大法师进关，他的树不算。
## 注意 am_3 的三维会推高血蓝上限：血 = 50 + 18×25 + 100 = 600，蓝 = 29×15 + 60 = 495
func test_hero_tree_effects_at_level_start() -> void:
	SaveData.merits = 500
	for key in ["am_1", "am_2", "am_3", "am_4", "am_5", "am_9", "mk_1", "mk_2"]:
		ok(SaveData.buy_talent(key), "买 %s" % key)
	var game = await _open_game()
	var hero = game.hero
	eq(String(hero.stats.key), "hu_archmage", "默认英雄是大法师")
	near(hero.max_hp(), 600.0, 0.01, "am_2 + am_3：血 600；mk_1 的 +150 是山丘之王的，不在")
	near(hero.max_mana(), 495.0, 0.01, "am_1 + am_3：法力 495")
	near(float(hero.strength), 18.0, 0.01, "am_3：力量 +2")
	near(float(hero.agility), 20.0, 0.01, "am_3：敏捷 +2")
	near(float(hero.intelligence), 29.0, 0.01, "am_3：智力 +2")
	eq(hero.skill_points, 2, "am_9：开局技能点多 1（初始 1 + 天赋 1）")
	var preview: Dictionary = LoadoutPreview.project("hu_archmage", [], ["am_1", "am_2", "am_3"])
	near(hero.get_armor(), float(preview["armor"]), 0.01, "护甲和预览一致：mk_2 的 +1 是山丘之王的，不加")
	var sources: Array = []
	for row in game.get_hero_bonus_rows():
		sources.append(String(row.get("source_id", "")))
	ok(sources.has("meta:am_1") and sources.has("meta:am_2") and sources.has("meta:am_3"),
		"英雄属性详情里有这几笔来源")
	# 开局提示：对大法师生效的 6 个格子各一行、只列一次（mk_1、mk_2 是山丘之王的，不列）。
	# 第一版把英雄属性那一类又从“加成来源”里列了一遍，同一个天赋在卡上出现两次（主对话合并时修的）
	var talent_labels: Array = []
	for payload in _reports:
		if String(payload.get("kind", "")) == "loadout":
			for line in payload.get("lines", []):
				if String(line.get("label", "")).begins_with("天赋："):
					talent_labels.append(String(line.get("label", "")))
	eq(talent_labels.size(), 6, "开局提示里生效的格子各一行")
	for key in ["am_1", "am_2", "am_3", "am_4", "am_5", "am_9"]:
		var talent_name := String(DataRegistry.get_talent_node(key).get("name_cn", key))
		eq(talent_labels.count("天赋：%s" % talent_name), 1, "%s 在开局提示里只出现一次" % key)
	eq(talent_labels.count("天赋：初始生命 +150"), 0, "山丘之王的格子不列")


## 山丘之王的树对他自己生效：解锁并选他进关，mk_1 血 +150、mk_2 护甲比底表多 1
func test_mountain_king_tree_applies_to_him() -> void:
	SaveData.merits = 500
	ok(SaveData.unlock_hero("hu_mountain_king"), "解锁山丘之王（100 功勋）")
	ok(SaveData.select_hero("hu_mountain_king"), "选他进关")
	for key in ["mk_1", "mk_2"]:
		ok(SaveData.buy_talent(key), "买 %s" % key)
	var game = await _open_game()
	var hero = game.hero
	eq(String(hero.stats.key), "hu_mountain_king", "进关的是山丘之王")
	var base_armor := float(LoadoutPreview.project("hu_mountain_king")["armor"])
	var preview: Dictionary = LoadoutPreview.project("hu_mountain_king", [], ["mk_1", "mk_2"])
	near(float(preview["armor"]), base_armor + 1.0, 0.01, "预览里 mk_2 是底表护甲 +1")
	near(hero.max_hp(), 850.0, 0.01, "mk_1：血上限 +150（700 → 850）")
	near(hero.get_armor(), float(preview["armor"]), 0.01, "进关后护甲和预览一致（比底表多 1）")


## 带 talent 字段的卡：没买那格就不进池，买了就进池、也真的抽得到
func test_card_pool_gates_talent_cards() -> void:
	var game = await _open_game()
	var upgrades = game.skill_upgrades
	ok(not (upgrades._available_cards("blizzard") as Array).has("blizzard_deepfreeze"),
		"没买 am_4：深度冰冻不在暴风雪的卡池")
	# am_4 在第二行：上一行买满 2 格它才开
	SaveData.merits = 100
	ok(SaveData.buy_talent("am_1") and SaveData.buy_talent("am_2"), "买满第一行两格")
	ok(SaveData.buy_talent("am_4"), "买深度冰冻")
	ok((upgrades._available_cards("blizzard") as Array).has("blizzard_deepfreeze"), "买了就在卡池里")
	game.hero.level = 10
	var seen := false
	for i in 40:
		var entry: Dictionary = upgrades.roll("blizzard")
		if (entry.get("cards", []) as Array).has("blizzard_deepfreeze"):
			seen = true
			break
	ok(seen, "买的金卡真的抽得到（40 抽以内）")


## 队友树的按兵种三样：训练速度、血量倍率（场上和援军版步兵都算）
func test_army_tree_bonuses() -> void:
	SaveData.merits = 500
	for key in ["army_1", "army_2"]:
		ok(SaveData.buy_talent(key), "买 %s" % key)
	var game = await _open_game()
	var ally = game.ally_player()
	near(float(ally.training_rate_by_unit.get("hu_footman", 1.0)), 1.10, 0.001, "army_1：步兵训练快一成")
	var base_hp := float(DataRegistry.get_unit("hu_footman").hp)
	var spawned = World.spawn_unit("hu_footman", ally, game.hero.global_position + Vector2(120.0, 0.0))
	near(spawned.max_hp(), base_hp * 1.05, 0.01, "army_2：步兵最大生命 ×1.05（新生成的也套）")
	ok(game.ally_techs.grant("reinforce_light"), "拿一张援军卡造两个援军步兵")
	var reinf_base := float(DataRegistry.get_unit("ally_reinf_footman").hp)
	var reinf_found := false
	for unit in World.alive_units_of(ally):
		if is_instance_valid(unit) and not unit.dead and unit.stats.key == "ally_reinf_footman":
			reinf_found = true
			near(unit.max_hp(), reinf_base * 1.05, 0.01, "援军版步兵的最大生命也 ×1.05")
	ok(reinf_found, "援军步兵在场")


## 开局多兵多塔：买了 army_5 / army_6 和不买的对照，步兵多 2、建好的塔多 1。
## 它们在第三行：前面两行要先买满
func test_army_tree_start_units_and_building() -> void:
	SaveData.merits = 500
	for key in ["army_1", "army_2", "army_3", "army_4", "army_5", "army_6"]:
		ok(SaveData.buy_talent(key), "买 %s" % key)
	var game = await _open_game()
	var footmen := _ally_unit_count(game, "hu_footman")
	var towers := _ally_building_count(game, "hu_guard_tower")
	_close_game()
	ok(SaveData.refund_talent("army_5") and SaveData.refund_talent("army_6"), "退掉再开一局做对照")
	var game2 = await _open_game()
	eq(_ally_unit_count(game2, "hu_footman"), footmen - 2, "army_5：开局友军多 2 个步兵")
	eq(_ally_building_count(game2, "hu_guard_tower"), towers - 1, "army_6：开局友军多一座建好的防御塔")


## 经济树：eco_1 的收入来源、eco_5 的两个农民都被派去采集（eco_5 在第三行，前面先买满）
func test_economy_tree_effects() -> void:
	SaveData.merits = 500
	for key in ["eco_1", "eco_2", "eco_3", "eco_4", "eco_5"]:
		ok(SaveData.buy_talent(key), "买 %s" % key)
	var game = await _open_game()
	var ally = game.ally_player()
	ok(ally.income_sources.has("talent:eco_1"), "eco_1：income_sources 里有 talent:eco_1")
	var workers := _worker_count(game)
	ok(_gathering_workers(game) >= 2, "开局多出来的农民被派去采集了（%d 个在干活）" % _gathering_workers(game))
	_close_game()
	ok(SaveData.refund_talent("eco_5"), "退掉 eco_5 再开一局做对照")
	var game2 = await _open_game()
	eq(_worker_count(game2), workers - 2, "eco_5：开局友军多 2 个农民")


## 通用树：带的装备真的在物品栏里、开局的钱、商店折扣、首抽保底、复活加快、自带补给
func test_general_tree_effects() -> void:
	SaveData.merits = 500
	for key in ["gen_1", "gen_2", "gen_3", "gen_4", "gen_5", "gen_6"]:
		ok(SaveData.buy_talent(key), "买 %s" % key)
	ok(SaveData.set_start_item("amulet"), "开局带力量护符")
	var game = await _open_game()
	var hero = game.hero
	var rows: Array = hero.items.rows()
	ok(rows.size() >= 1 and String(rows[0].get("key", "")) == "amulet", "物品栏 0 号格是力量护符（真的进了栏，能卖）")
	# 物品栏的装备数值走 V3-04 的修正换算：力量 +6 → 血上限 +150（450 → 600），和装备栏的同一件一致
	near(hero.max_hp(), 600.0, 0.01, "力量护符：力量 +6 换算成血上限 +150")
	eq(int(game.wallet.gold), 100, "gen_2：开局钱包 100 金")
	near(game.shop_price_mult(), 0.9, 0.001, "gen_3：商店价钱九折")
	ok(bool(game.skill_upgrades.first_draw_guaranteed), "gen_4：首抽保底开着")
	near(hero.respawn_bonus_seconds, -3.0, 0.001, "gen_5：复活等待少 3 秒")
	eq(int(game.sustain.field_count()), 1, "gen_6：开局自带一瓶野外补给")


## 首抽保底只管这一局第一次三选一：换 30 个种子第一次都有蓝卡或金卡，
## 第二次不再保底（1 级抽卡八成是白，第二次抽得出全白）
func test_first_draw_guarantee() -> void:
	SaveData.merits = 100
	ok(SaveData.buy_talent("gen_4"), "买首抽保底")
	var game = await _open_game()
	var upgrades = game.skill_upgrades
	ok(bool(upgrades.first_draw_guaranteed), "天赋把保底打开了")
	var rescued := 0
	for seed_value in 30:
		upgrades.round_seed = 1000 + seed_value
		upgrades._rolls = 0            # 测试里把"这一局第一次抽"拨回去
		upgrades._pending.clear()
		if _entry_has_blue_or_better(upgrades.roll("blizzard")):
			rescued += 1
	eq(rescued, 30, "换了 30 个种子，第一次三选一都有蓝卡或金卡")
	var second_all_white := 0
	for seed_value in 30:
		upgrades.round_seed = 1000 + seed_value
		upgrades._rolls = 0
		upgrades._pending.clear()
		upgrades.roll("blizzard")      # 第一次（保底管它）
		if not _entry_has_blue_or_better(upgrades.roll("blizzard")):
			second_all_white += 1
	ok(second_all_white > 0, "第二次不保底（%d 个种子的第二次抽出了全白）" % second_all_white)


## 出门带书（am_7）：开局不马上用；英雄学第一个技能以后书自动用掉，得一张那个技能的卡
## （am_7 在第三行，前面两行先买满）
func test_book_talent_waits_for_first_skill() -> void:
	SaveData.merits = 500
	for key in ["am_1", "am_2", "am_4", "am_5", "am_7"]:
		ok(SaveData.buy_talent(key), "买 %s" % key)
	var game = await _open_game()
	var upgrades = game.skill_upgrades
	eq(upgrades.owned_cards().size(), 0, "开局没有马上用书")
	ok(game.hero.learn_skill(0), "英雄学第一个技能（初始就有一点技能点）")
	var cards: Array = upgrades.owned_cards()
	eq(cards.size(), 1, "学技能以后书用掉了，得了一张卡")
	if cards.size() == 1:
		eq(String(DataRegistry.get_skill_upgrade(String(cards[0])).get("skill", "")),
			String(game.hero.skill_data(0).key), "这张卡是刚学的那个技能的")
	var book_used_seen := false
	for payload in _reports:
		if String(payload.get("kind", "")) == "book_used":
			book_used_seen = true
	ok(book_used_seen, "用了书的战报是 main 发的（book_used）")


## 改了数据行为跟着变（第 2 小块）：天赋的效果数值不进调数值目录（规格第 4 节），
## 直接改内存里的表，重开一局，效果跟着变；改回去再开，回到原值
func test_data_change_follows_into_a_new_level() -> void:
	SaveData.merits = 100
	ok(SaveData.buy_talent("am_1"), "买 am_1")
	var node: Dictionary = DataRegistry.talent_nodes["am_1"]
	var original_add = node["effect"]["add"]
	node["effect"]["add"] = 200
	var game = await _open_game()
	near(game.hero.max_mana(), 605.0, 0.01, "改表后重开一局：法力上限 +200（405 + 200）")
	_close_game()
	node["effect"]["add"] = original_add
	var game2 = await _open_game()
	near(game2.hero.max_mana(), 465.0, 0.01, "改回去再开：回到 +60（405 + 60）")
