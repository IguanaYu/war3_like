extends "res://tests/support/test_case.gd"
## PT-02b 代打机器人配合和走位的测试。规格：docs/plans/pt/02_代打机器人.md 第 6.2 节
## （共 5 条）。辅助函数和 test_player_bot.gd 相同，两个文件各自独立。
## 起正式关卡的测试把存档指到别的文件，别写玩家的真存档。

const Bot := preload("res://scripts/dev/player_bot.gd")
const MAIN := preload("res://scenes/main.tscn")
const TEST_SAVE := "user://test_pt_02_save.json"

var game: Node = null
var bot: Node = null
var real_save_path: String = ""


func setup() -> void:
	World.reset()
	GameClock.reset()
	World.rng.seed = 20261128
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	real_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()


func teardown() -> void:
	super.teardown()
	if bot != null and is_instance_valid(bot):
		bot.free()
	bot = null
	if game != null and is_instance_valid(game):
		game.free()
	game = null
	tree.paused = false
	World.reset()
	GameClock.reset()
	SaveData.file_path = real_save_path
	SaveData.load_data()


## merged() 的结果，先断言 errors 是空的，返回合并后的参数（含 name）
func _profile(key: String, overrides: Dictionary) -> Dictionary:
	var result: Dictionary = Bot.merged(key, overrides)
	ok(result["errors"].is_empty(), "画像 %s 合并没有错误（%s）" % [key, str(result["errors"])])
	return result["profile"]


## 开一局教学关（重开时先清掉上一局的世界、机器人、关卡场景）
func _open_level(key: String) -> void:
	if bot != null and is_instance_valid(bot):
		bot.free()
	bot = null
	if game != null and is_instance_valid(game):
		game.free()
	game = null
	World.reset()
	GameClock.reset()
	World.rng.seed = 20261128
	game = MAIN.instantiate()
	game.level_key = key
	game.hero_key = "hu_archmage"
	game.round_seed_override = 20261128
	tree.root.add_child(game)


func _attach_bot(profile_data: Dictionary) -> void:
	bot = Bot.new()
	bot.name = "PlayerBot"
	game.add_child(bot)
	bot.setup(game, profile_data, 20261128)


func _find_camp(id: String):
	for camp in World.camps:
		if is_instance_valid(camp) and String(camp.camp_instance_id) == id:
			return camp
	return null


## 等斥候营被清掉，最多 45 秒。返回营地节点（null = 没等到）
func _clear_scouts():
	var camp = _find_camp("tutorial_scouts")
	ok(camp != null, "找到了斥候营")
	if camp == null:
		return null
	var waited := 0
	while not camp.is_captured and waited < 45 * 60:
		await frames(15)
		waited += 15
	ok(camp.is_captured, "45 秒内清掉了斥候营（用了 %.1f 秒）" % (waited / 60.0))
	if not camp.is_captured:
		return null
	return camp


## 打不下来就点名营地（5.4 的 d 步）：熟练画像走最近路线，15 秒里至少发一次信号
func test_camp_signal_when_stuck() -> void:
	await frames(2)
	_open_level("tutorial")
	_attach_bot(_profile("expert", {"route": "nearest", "signal_after_seconds": 2.0}))
	await seconds(15)
	ok(int(bot.counts["signals"]) >= 1, "打不下来会点名营地（signals=%d）" % int(bot.counts["signals"]))


## 新手画像不点名营地
func test_novice_never_signals() -> void:
	await frames(2)
	_open_level("tutorial")
	_attach_bot(_profile("novice", {}))
	await seconds(15)
	eq(int(bot.counts["signals"]), 0, "新手不点名营地（signals=%d）" % int(bot.counts["signals"]))


## 远程英雄不被贴身（5.4 的 b2 步、5.9 的 _back_off）：守卫进了 120 像素、血量低于退开线
## 就往营地外退 200 像素；不让退开、或者血量还没掉到退开线，就照常下攻击令。
## 必须用 4 个守卫的英雄商店营地（tutorial_shop）：斥候营只有 2 个守卫，不到 keep_distance_min_guards，照规则不退开
func test_keep_distance_backs_off() -> void:
	await frames(2)
	# 1. 血 70%、守卫贴身：下移动令往外退，终点离营地中心比英雄当时远 150 像素以上
	_open_level("tutorial")
	_attach_bot(_profile("expert", {"prepare_before_camp": false}))
	var first: Dictionary = _back_off_probe(0.7)
	ok(not first["path"].is_empty(), "血 70% 时下了移动令（往营地外退）")
	if first["path"].is_empty():
		return
	ok(first["end_dist"] - first["hero_dist"] >= 150.0,
		"退开终点离营地中心比英雄远 150 像素以上（实测 %d 对 %d）"
			% [int(first["end_dist"]), int(first["hero_dist"])])
	# 2. keep_distance 关掉：下的是攻击令，移动路径是空的
	_open_level("tutorial")
	_attach_bot(_profile("expert", {"prepare_before_camp": false, "keep_distance": false}))
	var second: Dictionary = _back_off_probe(0.7)
	eq(second["path"].is_empty(), true, "不让退开时下的是攻击令（移动路径为空）")
	# 3. 血 90%，还没掉到退开线 0.85：也是攻击令
	_open_level("tutorial")
	_attach_bot(_profile("expert", {"prepare_before_camp": false}))
	var third: Dictionary = _back_off_probe(0.9)
	eq(third["path"].is_empty(), true, "血 90% 还没到退开线，下的是攻击令（移动路径为空）")


## 把英雄传送到英雄商店营地第一个活守卫旁边 110 像素处、血量设成给定的比例，
## 直接调 _fight（不等物理帧）。返回移动路径、路径终点和英雄当时离营地中心的距离
func _back_off_probe(hp_ratio: float) -> Dictionary:
	var empty: Dictionary = {"path": PackedVector2Array(), "end_dist": -1.0, "hero_dist": -1.0}
	var camp = _find_camp("tutorial_shop")
	ok(camp != null, "找到了英雄商店营地")
	if camp == null:
		return empty
	var hero = game.hero
	var guard = null
	for g in camp.guards:
		if is_instance_valid(g) and not g.dead:
			guard = g
			break
	ok(guard != null, "巨魔哨营有活守卫")
	if guard == null:
		return empty
	var to_hero: Vector2 = hero.global_position - guard.global_position
	var dir := Vector2.RIGHT
	if to_hero.length() > 0.01:
		dir = to_hero.normalized()
	hero.global_position = guard.global_position + dir * 110.0
	hero.hp = hero.max_hp() * hp_ratio
	bot._fight(camp)
	var path: PackedVector2Array = hero.move_path
	var end_dist := -1.0
	if not path.is_empty():
		end_dist = Vector2(path[path.size() - 1]).distance_to(camp.global_position)
	var hero_dist: float = hero.global_position.distance_to(camp.global_position)
	return {"path": path, "end_dist": end_dist, "hero_dist": hero_dist}


## 轨迹（5.11）：state 行、cast 行，每一行都有 t 和 kind
func test_trace_records_states_and_casts() -> void:
	await frames(2)
	_open_level("tutorial")
	_attach_bot(_profile("expert", {}))
	if await _clear_scouts() == null:
		return
	var saw_camp_state := false
	var saw_cast := false
	var all_have_fields := true
	for row in bot.trace():
		if not (row is Dictionary) or not row.has("t") or not row.has("kind"):
			all_have_fields = false
			continue
		if String(row["kind"]) == "state" and String(row.get("state", "")) == "camp":
			saw_camp_state = true
		if String(row["kind"]) == "cast":
			saw_cast = true
	ok(saw_camp_state, "轨迹里有 state=camp 的行")
	ok(saw_cast, "轨迹里有放技能的行")
	ok(all_have_fields, "每一行都有 t 和 kind（共 %d 行）" % bot.trace().size())


## 敌军预警发防守信号、敌军进场回主基地（5.10）；新手两样都不做。
## 教学关波次 160 秒预警、180 秒出击（launch_at 180、warn_seconds 20）
func test_defend_signal_and_return() -> void:
	await frames(2)
	_open_level("tutorial")
	_attach_bot(_profile("expert", {}))
	await seconds(2)
	var camp = _find_camp("tutorial_scouts")
	var hero = game.hero
	hero.global_position = camp.global_position
	# 拨到预警之后：发一次防守信号，波次还没进场，人还守在斥候营
	GameClock.now = 160.0
	await frames(2)
	await seconds(2)
	ok(int(bot.counts["signals"]) >= 1, "敌军预警后发了防守信号（signals=%d）" % int(bot.counts["signals"]))
	var dist_before: float = hero.global_position.distance_to(camp.global_position)
	# 拨到出击之后：回防，人往主基地走，离斥候营中心远 150 像素以上（实测 0 → 384）
	GameClock.now = 180.0
	await frames(2)
	await seconds(3)
	eq(String(bot.state), "defend", "敌军进场后进入回防状态")
	var dist_after: float = hero.global_position.distance_to(camp.global_position)
	ok(dist_after - dist_before >= 150.0,
		"回防把英雄拉回主基地（离斥候营中心 %d → %d）" % [int(dist_before), int(dist_after)])
	# 新手：不回防、不发信号
	_open_level("tutorial")
	_attach_bot(_profile("novice", {}))
	GameClock.now = 160.0
	await frames(2)
	await seconds(2)
	GameClock.now = 180.0
	await frames(2)
	await seconds(3)
	eq(int(bot.counts["signals"]), 0, "新手不发防守信号（signals=%d）" % int(bot.counts["signals"]))
	ok(String(bot.state) != "defend", "新手不回防（state=%s）" % String(bot.state))
