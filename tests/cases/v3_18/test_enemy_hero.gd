extends "res://tests/support/test_case.gd"
## V3-18 敌方前线英雄（剑圣）：三关大波的编成和留人口、教学关人口装得下、
## 剑圣随 10:00 大波出场并标了 scripted、预警卡和预警框里有剑圣和"敌将出战"、
## 赏金按英雄算（45 不是小兵的 4）、另给 300 经验、掉一件流派装备
## （英雄不符的往下找到功能档，全都不行换成钱）、同种子掉同一件、战报卡、改数据跟着变。

const LevelBuilder := preload("res://scripts/systems/level_builder.gd")
const MAIN := preload("res://scenes/main.tscn")
## 起正式关卡的测试把存档指到别的文件，别写玩家的真存档
const SAVE_PATH := "user://test_enemy_hero_save.json"

## 中路路线的出生点（levels.json 教学关 mid_road 的 entry），在这里生剑圣
const KILL_SPOT := Vector2(2512, 1936)
## 英雄停的位置（照 v3_10 的 _park_hero）：离 KILL_SPOT 1605 像素（V4-03 以前是 577），超过击杀经验的 420，
## 经验账里只剩 V3-18 的那一笔
const HERO_SPOT := Vector2(912, 2064)

var game_inst = null
var _save_path: String = ""
var _feedback: Array = []            # 关卡期间发出来的所有战报


func setup() -> void:
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	World.reset()
	World.rng.seed = 20261128
	_feedback = []
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void:
		_feedback.append(payload))
	_save_path = SaveData.file_path
	SaveData.file_path = SAVE_PATH
	SaveData.reset()


func teardown() -> void:
	super.teardown()
	tree.paused = false
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
	tree.root.get_node("Tuning").reset_all()
	tree.root.get_node("DataRegistry").reload_all()
	World.reset()
	if SaveData.file_path != _save_path:
		SaveData.file_path = _save_path
		SaveData.load_data()


func _cards(kind: String) -> Array:
	return _feedback.filter(func(payload: Dictionary) -> bool:
		return String(payload.get("kind")) == kind)


## 开一局正式关卡（种子定死）。level_key / hero_key / round_seed_override 必须在 add_child 之前设
func _open_game(level_key: String = "tutorial", hero_key: String = "hu_archmage", seed_value: int = 20261128) -> Node:
	SaveData.heroes[hero_key] = true   # 测试存档里两个英雄都当已解锁，不然没解锁的会回退成大法师
	game_inst = MAIN.instantiate()
	game_inst.level_key = level_key
	game_inst.hero_key = hero_key
	game_inst.round_seed_override = seed_value
	tree.root.add_child(game_inst)
	await frames(3)
	return game_inst


## 关掉正式关卡，把世界还原
func _close_game() -> void:
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
	game_inst = null
	World.reset()


func _park_hero(game: Node) -> void:
	game.hero.teleport_to(HERO_SPOT)
	await frames(1)


## 在 KILL_SPOT 生一个剑圣并冻住（不动、不还手），返回它
func _spawn_blademaster(game: Node):
	var bm = World.spawn_unit("or_blademaster", game.side("enemy")["player"], KILL_SPOT)
	bm.set_physics_process(false)
	return bm


## 地上躺着的装备 key 列表
func _ground_keys(game: Node) -> Array:
	var keys: Array = []
	for entry: Dictionary in game.item_loot.ground_items():
		keys.append(String(entry["key"]))
	return keys


## 放到某个时刻，把场上还在的那一波全打死（die(null)：没有击杀经验、没有赏金）
func _kill_wave(waves: Node, index: int) -> void:
	for member: Dictionary in waves._waves[index]["members"]:
		member["unit"].die(null)


# ---------------------------------------------------------------------------
# 数据和人口
# ---------------------------------------------------------------------------

func test_data_and_layout() -> void:
	for key in ["tutorial", "standard", "boss"]:
		var bases: Dictionary = LevelBuilder.build_level(key, 20261128)
		ok(not bases.has("error"), "%s 搭得起来，校验无错（%s）" % [key, str(bases.get("error", ""))])
		# 两波大波的每一套方案末尾都有剑圣（V3-18）
		for wave_cfg: Dictionary in DataRegistry.levels[key]["enemy_layout"]["waves"]:
			if not bool(wave_cfg.get("big", false)):
				continue
			for variant: Dictionary in wave_cfg["variants"]:
				var last: Dictionary = variant["units"][variant["units"].size() - 1]
				eq(String(last["key"]), "or_blademaster", "%s %s 每套方案末尾是剑圣" % [key, String(wave_cfg["id"])])
				eq(int(last["count"]), 1, "%s %s 方案里剑圣一个" % [key, String(wave_cfg["id"])])
		# 本局种子抽中的那一套里也带着剑圣
		var big_seen := 0
		for wave in bases["enemy"]["wave_controller"]._waves:
			if not bool(wave["big"]):
				continue
			big_seen += 1
			var counts := {}
			for group: Dictionary in wave["units"]:
				counts[String(group["key"])] = int(group["count"])
			eq(int(counts.get("or_blademaster", 0)), 1, "%s %s 抽中的那一套里有剑圣" % [key, String(wave["id"])])
		eq(big_seen, 2, "%s 预设两波大波" % key)
		if key == "tutorial":
			eq(bases["enemy"]["structures"].size(), 32, "教学关 32 栋敌建筑（V4-04 起是主堡要塞 + 三座前哨，人口够大波里的剑圣）")
		elif key == "standard":
			eq(int(bases["enemy"]["ai"].reserve_food), 41, "标准关给波次留 41 人口")
		else:
			eq(int(bases["enemy"]["ai"].reserve_food), 47, "Boss 关给波次留 47 人口")
		World.reset()


func test_tutorial_food_fits_the_biggest_wave() -> void:
	# 人口：教学关驻军 69 + 最大的一波 31 ≤ 开局人口 131（搭关卡时的校验也在查这一条）
	var bases: Dictionary = LevelBuilder.build_level("tutorial", 20261128)
	var enemy: Dictionary = bases["enemy"]
	eq(enemy["player"].food_used, 69, "驻军人口 69")
	eq(enemy["player"].food_cap, 131, "开局人口 131（主堡 11 + 十二个地堡 120）")
	var max_wave_food := 0
	for wave_cfg: Dictionary in DataRegistry.levels["tutorial"]["enemy_layout"]["waves"]:
		for variant: Dictionary in wave_cfg["variants"]:
			var food := 0
			for group: Dictionary in variant["units"]:
				food += DataRegistry.get_unit(String(group["key"])).food * int(group["count"])
			max_wave_food = maxi(max_wave_food, food)
	eq(max_wave_food, 31, "所有方案里最大的一波 31 人口（10 的 26 + 剑圣 5）")
	ok(15 + max_wave_food <= 51, "驻军加最大一波装得下开局人口")
	World.reset()


# ---------------------------------------------------------------------------
# 出场：随波出生、scripted、预警卡和预警框
# ---------------------------------------------------------------------------

func test_wave_member_scripted_and_announcements() -> void:
	var game: Node = await _open_game()
	var waves: Node = game.enemy_wave_controller()
	# 前两波轻波放出来收掉，把外场腾出来（同时最多一波在外）
	GameClock.now = 180.0
	await frames(3)
	_kill_wave(waves, 0)
	GameClock.now = 330.0
	await frames(3)
	_kill_wave(waves, 1)
	# 580 秒预警：预警框标题有"敌将出战"、阵容有剑圣；预警卡的阵容里也有剑圣
	GameClock.now = 580.0
	await frames(2)
	var hud: Node = game.hud
	hud._refresh_enemy_wave()
	ok(String(hud._wave_title.text).contains("敌将出战"), "预警框标题有「敌将出战」（%s）" % hud._wave_title.text)
	ok(String(hud._wave_detail.text).contains("剑圣"), "预警框阵容有剑圣（%s）" % hud._wave_detail.text)
	var announced := false
	for card: Dictionary in _cards("wave_warning"):
		for line: Dictionary in card["lines"]:
			if String(line.get("text", "")).contains("剑圣"):
				announced = true
	ok(announced, "预警卡的阵容里有剑圣")
	# 600 秒出击：这一波的成员里恰好一个剑圣，标了 scripted（军队大脑调不走它）
	GameClock.now = 600.0
	await frames(3)
	eq(String(waves.snapshot()["waves"]["w_1000"]["state"]), "active", "10:00 大波已出发")
	var blademasters: Array = []
	for member: Dictionary in waves._waves[2]["members"]:
		if String(member["unit"].stats.key) == "or_blademaster":
			blademasters.append(member["unit"])
	eq(blademasters.size(), 1, "这一波里恰好一个剑圣")
	if blademasters.size() == 1:
		ok(bool(blademasters[0].scripted), "剑圣标了 scripted")
	_close_game()


# ---------------------------------------------------------------------------
# 赏金和经验
# ---------------------------------------------------------------------------

func test_bounty_and_xp_for_hero_kill() -> void:
	var game: Node = await _open_game()
	var hero = game.hero
	await _park_hero(game)
	var bm = _spawn_blademaster(game)
	var gold_before: int = game.wallet.gold
	var xp_before: float = hero.xp
	bm.die(hero)
	await frames(2)
	eq(game.wallet.gold - gold_before, 45, "赏金按英雄算 45（不是小兵的 4）")
	near(hero.xp - xp_before, 300.0, 0.001, "英雄打死的另给 300 经验")
	_close_game()


func test_no_bounty_or_xp_for_ally_kill() -> void:
	var game: Node = await _open_game()
	var hero = game.hero
	await _park_hero(game)
	var bm = _spawn_blademaster(game)
	var footman = World.spawn_unit("hu_footman", game.ally_player(), KILL_SPOT + Vector2(40, 0))
	footman.set_physics_process(false)
	var gold_before: int = game.wallet.gold
	var xp_before: float = hero.xp
	bm.die(footman)
	await frames(2)
	eq(game.wallet.gold - gold_before, 0, "友军的兵打死的没有赏金")
	near(hero.xp - xp_before, 0.0, 0.001, "友军的兵打死的没有那 300 经验")
	_close_game()


# ---------------------------------------------------------------------------
# 掉落：流派、往下找、换钱、同种子
# ---------------------------------------------------------------------------

func test_trophy_is_a_school_item_the_hero_can_use() -> void:
	# 大法师：流派装备里抽不到山丘之王的雷霆护符
	var game: Node = await _open_game("tutorial", "hu_archmage")
	var hero = game.hero
	await _park_hero(game)
	var bm = _spawn_blademaster(game)
	bm.die(hero)
	await frames(2)
	var keys: Array = _ground_keys(game)
	eq(keys.size(), 1, "地上掉了一件装备")
	if keys.size() == 1:
		eq(String(DataRegistry.get_equipment(String(keys[0])).get("tier", "")), "school", "掉的是流派装备")
		ok(String(keys[0]) != "thunder_amulet", "大法师抽不到雷霆护符（%s）" % keys[0])
	_close_game()
	# 山丘之王：召唤护符和冰霜法杖是大法师的，抽不到
	game = await _open_game("tutorial", "hu_mountain_king")
	hero = game.hero
	await _park_hero(game)
	bm = _spawn_blademaster(game)
	bm.die(hero)
	await frames(2)
	keys = _ground_keys(game)
	eq(keys.size(), 1, "地上掉了一件装备")
	if keys.size() == 1:
		eq(String(DataRegistry.get_equipment(String(keys[0])).get("tier", "")), "school", "掉的是流派装备")
		ok(String(keys[0]) != "summon_amulet" and String(keys[0]) != "frost_staff",
			"山丘之王抽不到召唤护符和冰霜法杖（%s）" % keys[0])
	_close_game()


func test_trophy_goes_down_tiers_then_gold() -> void:
	# 三件流派装备两件在英雄身上、一件躺在地上：往下找到功能档
	var game: Node = await _open_game("tutorial", "hu_archmage")
	var hero = game.hero
	await _park_hero(game)
	ok(hero.items.add("summon_amulet"), "给英雄一件召唤护符")
	ok(hero.items.add("frost_staff"), "给英雄一件冰霜法杖")
	game.item_loot.drop("thunder_amulet", KILL_SPOT + Vector2(64, 0))
	var bm = _spawn_blademaster(game)
	bm.die(hero)
	await frames(2)
	var dropped := ""
	for key: String in _ground_keys(game):
		if key != "thunder_amulet":
			dropped = key
	ok(dropped != "", "剑圣掉了东西（地上：%s）" % str(_ground_keys(game)))
	if dropped != "":
		eq(String(DataRegistry.get_equipment(dropped).get("tier", "")), "functional", "流派都不行：往下找到功能装备")
	_close_game()
	# 三件流派全都不行（13 件全部装备在局外）：换成 overflow_gold；用友军的兵打死的，没有赏金混进来
	SaveData.equipped.assign(DataRegistry.equipment.keys())
	game = await _open_game("tutorial", "hu_archmage")
	hero = game.hero
	await _park_hero(game)
	bm = _spawn_blademaster(game)
	var footman = World.spawn_unit("hu_footman", game.ally_player(), KILL_SPOT + Vector2(40, 0))
	footman.set_physics_process(false)
	var gold_before: int = game.wallet.gold
	bm.die(footman)
	await frames(2)
	eq(_ground_keys(game).size(), 0, "地上什么都没掉")
	eq(game.wallet.gold - gold_before, 40, "全都不行：换成 overflow_gold 的 40 金")
	_close_game()


func test_same_seed_drops_the_same_item() -> void:
	var game: Node = await _open_game("tutorial", "hu_archmage", 20261128)
	await _park_hero(game)
	var bm = _spawn_blademaster(game)
	bm.die(game.hero)
	await frames(2)
	var first_keys: Array = _ground_keys(game)
	eq(first_keys.size(), 1, "第一局掉了一件")
	var first := String(first_keys[0]) if first_keys.size() == 1 else ""
	_close_game()
	game = await _open_game("tutorial", "hu_archmage", 20261128)
	await _park_hero(game)
	bm = _spawn_blademaster(game)
	bm.die(game.hero)
	await frames(2)
	var second_keys: Array = _ground_keys(game)
	var second := String(second_keys[0]) if second_keys.size() == 1 else ""
	eq(second, first, "同一个种子、同样的局面打死两次，掉的是同一件（%s / %s）" % [first, second])
	_close_game()


# ---------------------------------------------------------------------------
# 战报和调数值
# ---------------------------------------------------------------------------

func test_battle_report_card() -> void:
	var game: Node = await _open_game()
	var hero = game.hero
	await _park_hero(game)
	var bm = _spawn_blademaster(game)
	bm.die(hero)
	await frames(2)
	var cards: Array = _cards("enemy_hero_down")
	# 只能有这一张。第一次全量跑时多出过一张：前面 tests/cases/pr8/test_meta.gd 有个用例开了一局关卡
	# 没关，那一局连着 World.unit_died，也跟着发了一张（2026-12-08 修了，那边用完就关）。
	# 这里按“只有一张”断言，再有测试把关卡场景漏在树里，这条会立刻红
	eq(cards.size(), 1, "发了 enemy_hero_down 卡（只能有这一张）")
	if cards.is_empty():
		return
	var card: Dictionary = cards[0]
	eq(String(card["title"]), "剑圣倒下了", "战报标题")
	var labels := {}
	for line: Dictionary in card["lines"]:
		labels[String(line["label"])] = true
	ok(labels.has("掉落"), "有「掉落」那一行")
	ok(labels.has("经验"), "英雄打死的还有「经验」那一行")
	for line: Dictionary in card["lines"]:
		# 界面只显示合格的行（battle_feedback.gd 的 _valid_line）：数字行必须带 "unit"，不带会被悄悄丢掉。
		# 第一版的经验行就没带，数据里有、卡上看不到（主对话从截图上发现的）
		ok(line.get("text") is String or line.get("unit") is String, "每一行都是界面肯显示的：%s" % String(line.get("label", "")))
	ok(bool(card.get("focus_map", false)), "卡上标了 focus_map")
	_close_game()


func test_hero_kill_xp_follows_tuning() -> void:
	ok(Tuning.has_path("constants.wallet.hero_kill_xp"), "调数值目录里登记了打死敌方英雄的经验")
	var tuning: Node = tree.root.get_node("Tuning")
	ok(bool(tuning.set_value("constants.wallet.hero_kill_xp", 500.0, false)["ok"]), "把另给的经验改成 500")
	var game: Node = await _open_game()
	var hero = game.hero
	await _park_hero(game)
	var bm = _spawn_blademaster(game)
	var xp_before: float = hero.xp
	bm.die(hero)
	await frames(2)
	near(hero.xp - xp_before, 500.0, 0.001, "改了数据，另给的经验跟着变（500）")
	_close_game()
