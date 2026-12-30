extends "res://tests/support/test_case.gd"
## PT-01 对局记录器的测试。规格：docs/plans/pt/01_对局记录器.md 第 6 节。
## 记录器只挂测试自己 new() 出来的实例；main.gd 的挂接用 wanted()（看启动参数），
## 测试进程没有 --record / --out=，所以关卡场景下永远不会有自动挂上的记录器。

const Recorder := preload("res://scripts/dev/run_recorder.gd")
const MAIN := preload("res://scenes/main.tscn")
## 测试自己的目录：存档、记录都不写玩家的真目录
const TEST_DIR := "user://test_runs_pt/"
const TEST_SAVE := TEST_DIR + "save_01.json"
const TEST_RECORD := TEST_DIR + "record_01.json"

var game: Node = null
var real_save_path: String = ""


func setup() -> void:
	World.reset()
	GameClock.reset()
	World.rng.seed = 20261128
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	DirAccess.make_dir_recursive_absolute(TEST_DIR)
	real_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()
	if FileAccess.file_exists(TEST_RECORD):
		DirAccess.remove_absolute(TEST_RECORD)
	game = MAIN.instantiate()
	game.level_key = "tutorial"
	game.hero_key = "hu_archmage"
	game.round_seed_override = 20261128
	tree.root.add_child(game)


func teardown() -> void:
	super.teardown()
	if game != null and is_instance_valid(game):
		game.free()
	game = null
	tree.paused = false
	World.reset()
	GameClock.reset()
	SaveData.file_path = real_save_path
	SaveData.load_data()


## 挂一个记录器到关卡场景下。path 为空 = 不写文件。返回记录器节点
func _start_recorder(path: String) -> Node:
	var recorder: Node = Recorder.new()
	recorder.name = "RunRecorder"
	game.add_child(recorder)
	recorder.setup(game)
	recorder.out_path = path
	return recorder


func _find_camp(id: String):
	for camp in World.camps:
		if is_instance_valid(camp) and String(camp.camp_instance_id) == id:
			return camp
	return null


## 营地里第一个还活着的守卫；没有返回 null
func _first_guard(camp):
	if camp == null:
		return null
	for candidate in camp.guards:
		if is_instance_valid(candidate) and not candidate.dead:
			return candidate
	return null


## 营地里离 pos 最近还活着的守卫；没有返回 null（test_skill_cast_damage 用：
## 死亡要落在施法点 350 像素里，挑近的稳）
func _nearest_guard(camp, pos: Vector2):
	if camp == null:
		return null
	var best = null
	var best_d := 1e9
	for candidate in camp.guards:
		if is_instance_valid(candidate) and not candidate.dead:
			var d: float = candidate.global_position.distance_to(pos)
			if d < best_d:
				best_d = d
				best = candidate
	return best


## 离所有单位、建筑、营地最远的网格点（照 scripts/dev/arena_runner.gd 的 _free_spot）
func _free_spot() -> Vector2:
	var best := Vector2.ZERO
	var best_d := -1.0
	var x := World.map_rect.position.x + 240.0
	while x < World.map_rect.end.x - 240.0:
		var y := World.map_rect.position.y + 240.0
		while y < World.map_rect.end.y - 240.0:
			var p := Vector2(x, y)
			var d := 1e9
			for u in World.units:
				if is_instance_valid(u):
					d = minf(d, u.global_position.distance_to(p))
			for b in World.buildings:
				if is_instance_valid(b):
					d = minf(d, b.global_position.distance_to(p))
			for c in World.camps:
				if is_instance_valid(c):
					d = minf(d, c.global_position.distance_to(p))
			if d > best_d:
				best_d = d
				best = p
			y += 160.0
		x += 160.0
	return best


## 不带 --record / --out= 启动：wanted() 是 false，场景下没有 RunRecorder 节点
func test_hook_stays_off_without_switch() -> void:
	await frames(2)
	eq(Recorder.wanted(), false, "启动参数里没有开关，wanted() 是 false")
	var found := false
	for child in game.get_children():
		if child.name == "RunRecorder":
			found = true
	eq(found, false, "关卡场景下没有 RunRecorder 节点")


## 干站着跑 12 秒：全在待机，没有卡住段，元信息对得上，文件写出来且内容和记录一致
func test_idle_match_record() -> void:
	var rec: Node = _start_recorder(TEST_RECORD)
	await frames(2)
	await seconds(12)
	var record: Dictionary = rec.finish("timeout")
	eq(String(record["outcome"]["result"]), "timeout", "结果是 timeout")
	near(float(record["outcome"]["seconds"]), 12.0, 0.6, "seconds 在 11.4 到 12.6 之间")
	eq(int(record["outcome"]["camps_total"]), 6, "六座营地（V4-03 起教学关 6 个）")
	eq(int(record["outcome"]["camps_cleared"]), 0, "没清营")
	var budget: Dictionary = record["time_budget"]
	ok(float(budget["samples"]) >= 10.0 and float(budget["samples"]) <= 12.0,
		"采样 10 到 12 次（实际 %s）" % str(budget["samples"]))
	ok(float(budget["idle"]) >= float(budget["samples"]) - 1.0, "几乎全在待机")
	eq(float(budget["fight"]), 0.0, "没有打架")
	eq(float(budget["dead"]), 0.0, "没有阵亡")
	eq(float(budget["heal"]), 0.0, "没有恢复")
	eq(record["stuck"].size(), 0, "12 秒没有卡住段")
	eq(record["per_minute"].size(), 1, "不足一分钟的最后一格也算一项")
	eq(String(record["run_meta"]["level"]), "tutorial", "关卡 key")
	eq(String(record["run_meta"]["hero"]), "hu_archmage", "英雄 key")
	eq(String(record["run_meta"]["source"]), "human", "来源是真人")
	ok(FileAccess.file_exists(TEST_RECORD), "文件写出来了")
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(TEST_RECORD))
	ok(parsed is Dictionary, "文件是 JSON 对象")
	if parsed is Dictionary:
		eq(String(parsed["outcome"]["result"]), String(record["outcome"]["result"]), "文件里的 result 和记录一致")


## 打掉斥候营：清营时间、升级、到营时间、伤害和时间分类都记下来
func test_camp_capture_and_level_up() -> void:
	var rec: Node = _start_recorder("")
	await frames(2)
	var camp = _find_camp("tutorial_scouts")
	ok(camp != null, "找到了斥候营")
	if camp == null:
		return
	game.hero.teleport_to(camp.global_position + Vector2(0.0, 150.0))
	var waited_frames := 0
	while not camp.is_captured and waited_frames < 40 * 60:
		await frames(15)
		waited_frames += 15
		for guard in camp.guards:
			if is_instance_valid(guard) and not guard.dead:
				game.hero.issue_attack(guard)
	ok(camp.is_captured, "营地被清掉了")
	await frames(5)
	var record: Dictionary = rec.finish("timeout")
	var entry: Dictionary = {}
	for item: Dictionary in record["camps"]:
		if String(item["id"]) == "tutorial_scouts":
			entry = item
	ok(not entry.is_empty(), "记录里有斥候营这一项")
	if entry.is_empty():
		return
	var t_cleared: float = float(entry["t_cleared"])
	ok(t_cleared >= 0.0 and t_cleared <= 40.0, "清营时间在 0 到 40 之间（实际 %.2f）" % t_cleared)
	eq(int(entry["hero_level_at_clear"]), 2, "清营 140 经验加两个斥候各 30，正好升到 2 级")
	var first_enter: float = float(entry["first_enter_at"])
	ok(first_enter >= 0.0 and first_enter <= t_cleared, "到营时间在 0 和清营时间之间")
	eq(record["levels"].size(), 1, "升级记录一项")
	eq(int(record["levels"][0]["level"]), 2, "升到 2 级")
	eq(int(record["outcome"]["camps_cleared"]), 1, "清了一座营")
	eq(int(record["outcome"]["kills_by_hero"]), 2, "英雄收了两个人头")
	ok(float(record["time_budget"]["fight"]) >= 2.0, "打架时间至少 2 秒")
	ok(float(record["per_minute"][0]["hero_damage_dealt"]) >= 350.0, "第一分钟英雄输出够数")
	eq(record["deaths"].size(), 0, "英雄没死过")


## 阵亡与复活：死亡条目、复活秒数、复活时间差、死亡时长、最低血量
func test_death_and_respawn_recorded() -> void:
	var rec: Node = _start_recorder("")
	await frames(2)
	game.hero.die(null)
	await seconds(24)
	var record: Dictionary = rec.finish("timeout")
	eq(record["deaths"].size(), 1, "死亡记录一项")
	var death: Dictionary = record["deaths"][0]
	near(float(death["respawn_seconds"]), 17.0, 0.001, "一级复活要 15+2×1=17 秒")
	near(float(death["t_respawned"]) - float(death["t"]), 17.0, 1.5, "复活时间差在 15.5 到 18.5 之间")
	ok(float(record["time_budget"]["dead"]) >= 14.0 and float(record["time_budget"]["dead"]) <= 19.0,
		"死亡时长在 14 到 19 之间（实际 %s）" % str(record["time_budget"]["dead"]))
	near(float(record["outcome"]["min_hero_hp_ratio"]), 0.0, 0.001, "最低血量比例是 0")


## 伤害进当前分钟的格子，帧间最低血量两个都跟住
func test_damage_bins_and_minimums() -> void:
	var rec: Node = _start_recorder("")
	await frames(2)
	var hero = game.hero
	var hp_before: float = hero.hp
	var max_hp_value: float = hero.max_hp()
	hero.take_damage(60.0, null, "hero", true)
	var hall = game.side("ally")["hall"]
	hall.hp = hall.max_hp() / 2.0
	await seconds(2)
	var record: Dictionary = rec.finish("timeout")
	var hp_after: float = hero.hp
	near(float(record["per_minute"][0]["hero_damage_taken"]), hp_before - hp_after, 0.001,
		"当前分钟记下英雄实际掉的血")
	near(float(record["outcome"]["min_hero_hp_ratio"]), hp_after / max_hp_value, 0.001, "最低血量比例是掉血后的比例")
	near(float(record["outcome"]["min_ally_hall_hp_ratio"]), 0.5, 0.001, "主基地最低血量比例是 0.5")


## 默认 120 秒没进展不算卡住；stuck_seconds 调小之后从 0 到结束记一段
func test_stuck_window() -> void:
	var rec: Node = _start_recorder("")
	rec.stuck_seconds = 4.0
	await frames(2)
	await seconds(10)
	var record: Dictionary = rec.finish("timeout")
	eq(record["stuck"].size(), 1, "卡住段一项")
	near(float(record["stuck"][0]["from"]), 0.0, 0.001, "从 0 秒起")
	ok(float(record["stuck"][0]["to"]) >= 9.4 and float(record["stuck"][0]["to"]) <= 10.6,
		"到结束（实际 %.2f）" % float(record["stuck"][0]["to"]))


## 波次台账：预警、出发、结束的时间，出发时的等级，计划出发时间从导演快照里取
func test_wave_bookkeeping() -> void:
	var rec: Node = _start_recorder("")
	await frames(2)
	var director = game.enemy_wave_controller()
	ok(director != null and is_instance_valid(director), "教学关有波次导演")
	if director == null or not is_instance_valid(director):
		return
	GameClock.now = 160.0
	await frames(2)
	GameClock.now = 180.0
	await frames(2)
	GameClock.now = 200.0
	director._set_wave_state(director._waves[0], "resolved", 200.0)
	var record: Dictionary = rec.finish("timeout")
	eq(record["waves"].size(), 1, "波次记录一项")
	var wave: Dictionary = record["waves"][0]
	eq(String(wave["id"]), "w_0300", "第一波是 w_0300（V3-10 的新时间轴按出发时间编号）")
	near(float(wave["launch_at"]), 180.0, 0.001, "计划出发时间来自导演快照")
	ok(absf(float(wave["warned_at"]) - 160.0) < 0.5, "预警时间和 160 相差不到 0.5")
	ok(absf(float(wave["t_started"]) - 180.0) < 0.5, "出发时间和 180 相差不到 0.5")
	near(float(wave["t_ended"]), 200.0, 0.001, "结束时间是 200")
	eq(String(wave["end_state"]), "resolved", "结束状态是 resolved")
	ok(int(wave["hero_level_at_start"]) >= 1, "出发时的英雄等级至少 1")


## 挂记录器和没挂，同样种子各跑 15 秒，友军的金、木、单位数、主基地血量完全一样
func test_recorder_does_not_change_the_game() -> void:
	await frames(2)
	game.free()
	game = null
	World.reset()
	GameClock.reset()
	World.rng.seed = 20261128
	var game_a: Node = MAIN.instantiate()
	game_a.level_key = "tutorial"
	game_a.hero_key = "hu_archmage"
	game_a.round_seed_override = 20261128
	tree.root.add_child(game_a)
	await frames(2)
	await seconds(15)
	var ally_a: Dictionary = game_a.side("ally")
	var gold_a: int = ally_a["player"].gold
	var lumber_a: int = ally_a["player"].lumber
	var units_a: int = World.units.size()
	var hall_hp_a: float = ally_a["hall"].hp
	game_a.free()
	game_a = null
	World.reset()
	GameClock.reset()
	World.rng.seed = 20261128
	var game_b: Node = MAIN.instantiate()
	game_b.level_key = "tutorial"
	game_b.hero_key = "hu_archmage"
	game_b.round_seed_override = 20261128
	tree.root.add_child(game_b)
	game = game_b
	_start_recorder("")
	await frames(2)
	await seconds(15)
	var ally_b: Dictionary = game_b.side("ally")
	var gold_b: int = ally_b["player"].gold
	var lumber_b: int = ally_b["player"].lumber
	var units_b: int = World.units.size()
	var hall_hp_b: float = ally_b["hall"].hp
	eq(gold_b, gold_a, "金一样（%d 对 %d）" % [gold_b, gold_a])
	eq(lumber_b, lumber_a, "木一样（%d 对 %d）" % [lumber_b, lumber_a])
	eq(units_b, units_a, "单位数一样（%d 对 %d）" % [units_b, units_a])
	near(hall_hp_b, hall_hp_a, 0.001, "主基地血量一样")
	game_b.free()
	game_b = null
	game = null
	World.reset()
	GameClock.reset()


## out_path 留空：finish 返回记录但不写文件
func test_no_file_without_out_path() -> void:
	var rec: Node = _start_recorder("")
	await frames(2)
	await seconds(2)
	var record: Dictionary = rec.finish("timeout")
	ok(not record.is_empty(), "返回了记录")
	ok(not FileAccess.file_exists(TEST_RECORD), "没有写文件")


## 时间线（01b）：每 10 秒一行，结束时补一行；每行字段齐全，开局快照的数对得上
func test_timeline_rows() -> void:
	var rec: Node = _start_recorder("")
	await frames(2)
	await seconds(25)
	var record: Dictionary = rec.finish("timeout")
	var timeline: Array = record["timeline"]
	ok(timeline.size() >= 3, "时间线至少 3 行（10 秒、20 秒各一行，结束时补一行，实际 %d）" % timeline.size())
	if timeline.is_empty():
		return
	near(float(timeline[0]["t"]), 10.0, 0.5, "第一行在 10 秒附近")
	for row: Dictionary in timeline:
		ok(row.has("hero") and row.has("ally") and row.has("enemy") and row.has("camps_cleared"),
			"每一行都有 hero、ally、enemy、camps_cleared")
	var first: Dictionary = timeline[0]
	eq(int(first["hero"]["level"]), 1, "第一行英雄是 1 级")
	near(float(first["ally"]["hall"]), 1.0, 0.001, "第一行友军主基地满血")
	eq(int(first["camps_cleared"]), 0, "第一行还没清营")
	ok(float(first["ally"]["gold"]) >= 0.0, "第一行友军的金不小于 0")


## 时钟被拨快（01b）：时间线对齐，最多一行，不连补 16 行
func test_timeline_aligns_after_clock_jump() -> void:
	var rec: Node = _start_recorder("")
	await frames(2)
	GameClock.now = 160.0
	await frames(2)
	var record: Dictionary = rec.finish("timeout")
	ok(record["timeline"].size() <= 1, "时间线最多 1 行（对齐了，实际 %d）" % record["timeline"].size())


## extras（01b）：Callable 并进记录顶层，不是 Callable 的跳过；挨的打按"谁打的"分组
func test_extras_and_damage_by_source() -> void:
	var rec: Node = _start_recorder("")
	await frames(2)
	rec.extras["answer"] = func() -> int: return 42
	rec.extras["not_callable"] = 7
	var camp = _find_camp("tutorial_scouts")
	var guard = null
	if camp != null:
		for candidate in camp.guards:
			if is_instance_valid(candidate) and not candidate.dead:
				guard = candidate
				break
	ok(guard != null, "找到了还活着的斥候营守卫")
	if guard == null:
		return
	game.hero.take_damage(30.0, guard, "hero", true)
	await frames(2)
	var record: Dictionary = rec.finish("timeout")
	eq(int(record.get("answer", -1)), 42, "extras 里的 Callable 被调了一次，结果并进记录")
	ok(not record.has("not_callable"), "不是 Callable 的跳过")
	var taken: Dictionary = record["damage_taken_by"]
	var guard_key := String(guard.stats.key)
	ok(taken.has(guard_key) and float(taken[guard_key]) > 0.0, "守卫的 key 在 damage_taken_by 里且大于 0")
	near(float(taken.get(guard_key, -1.0)), float(record["per_minute"][0]["hero_damage_taken"]), 0.001,
		"按来源分组的伤害和当分钟的 hero_damage_taken 一致")
	var scouts_entry: Dictionary = {}
	for item: Dictionary in record["camps"]:
		if String(item["id"]) == "tutorial_scouts":
			scouts_entry = item
	ok(not scouts_entry.is_empty() and float(scouts_entry.get("first_fight_at", -1.0)) >= 0.0,
		"守卫打英雄也算交手：斥候营的 first_fight_at 不小于 0（实际 %s）" % str(scouts_entry.get("first_fight_at", "没有这一项")))


## 同名的营地分得开（01c）：标准关同 key 的营地有好几个（V4-03 起营地翻倍），名字靠实例 id（没有时靠位置）分得开
func test_camp_ids_tell_twins_apart() -> void:
	# 换成标准关（setup() 开的是教学关）
	if game != null and is_instance_valid(game):
		game.free()
	game = null
	World.reset()
	GameClock.reset()
	World.rng.seed = 20261128
	game = MAIN.instantiate()
	game.level_key = "standard"
	game.hero_key = "hu_archmage"
	game.round_seed_override = 20261128
	tree.root.add_child(game)
	var rec: Node = _start_recorder("")
	await frames(2)
	await seconds(2)
	var record: Dictionary = rec.finish("timeout")
	var camps: Array = record["camps"]
	eq(camps.size(), 16, "标准关有 16 个营地（V4-03 起）")
	var ids: Array[String] = []
	var light_ids: Array[String] = []
	for entry in camps:
		var camp_id := String(entry["id"])
		if not ids.has(camp_id):
			ids.append(camp_id)
		eq(entry["pos"].size(), 2, "每个营地都有 pos（两个数）")
		if String(entry["key"]) == "camp_normal_light":
			light_ids.append(camp_id)
	eq(ids.size(), camps.size(), "16 个营地的 id 各不相同")
	eq(light_ids.size(), 4, "标准关有四个轻营地（V4-03 起）")
	ok(light_ids.has("std_near") and light_ids.has("std_west") and light_ids.has("std_east") and light_ids.has("std_south"),
		"四个同 key 的轻营地靠实例 id 分得开：std_near、std_west、std_east、std_south（实际 %s）" % str(light_ids))


## 第一次交手（01d）：英雄在“到过”的圈外打守卫也算；召唤物打的算，友军单位打的不算
func test_first_fight_without_entering() -> void:
	var rec: Node = _start_recorder("")
	await frames(2)
	var scouts = _find_camp("tutorial_scouts")
	var trolls = _find_camp("tutorial_shop")
	var ogres = _find_camp("tutorial_ogres")
	ok(scouts != null and trolls != null and ogres != null, "找到了三个营地")
	if scouts == null or trolls == null or ogres == null:
		return
	# 英雄放进追击范围（272）、“到过”的圈（162）外：营心朝出生点方向 230 像素。
	# 不挪的话 take_damage 被"进追击范围才可攻击"挡掉，不发受击事件
	var toward: Vector2 = (game.hero.global_position - scouts.global_position).normalized()
	game.hero.teleport_to(scouts.global_position + toward * 230.0)
	await frames(2)
	var scouts_guard = _first_guard(scouts)
	var trolls_guard = _first_guard(trolls)
	var ogres_guard = _first_guard(ogres)
	ok(scouts_guard != null and trolls_guard != null and ogres_guard != null, "三个营地都有活着的守卫")
	if scouts_guard == null or trolls_guard == null or ogres_guard == null:
		return
	scouts_guard.take_damage(10.0, game.hero)
	# 召唤物打食人魔山谷的守卫
	var summon_index := -1
	for i in game.hero.skill_count():
		var data = game.hero.skill_data(i)
		if data.target == "none" and data.summon_key != "":
			summon_index = i
			break
	ok(summon_index >= 0, "找到了召唤技能（下标 %d）" % summon_index)
	if summon_index < 0:
		return
	ok(game.hero.learn_skill(summon_index) and game.hero.cast_skill(summon_index), "学了并放了召唤技能")
	var waited := 0
	while game.hero.summons.size() == 0 and waited < 240:
		await frames(1)
		waited += 1
	ok(game.hero.summons.size() > 0, "召唤物出来了（等了 %d 帧）" % waited)
	if game.hero.summons.size() > 0:
		var elemental = game.hero.summons[0]
		elemental.global_position = ogres.global_position + Vector2(0.0, -60.0)
		await frames(1)
		ogres_guard.take_damage(10.0, elemental)
	# 友军单位打巨魔哨营的守卫：不该算（守卫之间互相打会被敌对规则挡掉，负例要用友军）
	var ally_unit = null
	for u in World.units:
		if is_instance_valid(u) and u != game.hero and not u.dead \
				and u.player == game.ally_player() and u.stats is UnitStats \
				and (u.stats.kind == "unit" or u.stats.kind == "worker"):
			ally_unit = u
			break
	ok(ally_unit != null, "找到了友军单位")
	if ally_unit != null:
		ally_unit.teleport_to(trolls.global_position + Vector2(0.0, 60.0))
		await frames(1)
		trolls_guard.take_damage(10.0, ally_unit)
	await frames(1)
	var record: Dictionary = rec.finish("timeout")
	eq(int(record["version"]), 5, "记录版本是 5（V3 的玩法都记上了；01f、01g 起顶层多了 skill_casts、encounters）")
	var by_id: Dictionary = {}
	for entry: Dictionary in record["camps"]:
		by_id[String(entry["id"])] = entry
	eq(float(by_id["tutorial_shop"].get("first_fight_at", 0.0)), -1.0,
		"友军单位打的：巨魔哨营没有交手记录")
	ok(float(by_id["tutorial_scouts"].get("first_fight_at", -1.0)) >= 0.0,
		"英雄在圈外打的：斥候营记了交手")
	eq(float(by_id["tutorial_scouts"].get("first_enter_at", 0.0)), -1.0,
		"英雄没进“到过”的圈，first_enter_at 还是 -1")
	ok(float(by_id["tutorial_ogres"].get("first_fight_at", -1.0)) >= 0.0,
		"召唤物打的：食人魔山谷记了交手")


## 第一次交手在标准关的营地上也记得上：V3-03 起三关的守卫一样带营地标记（01e 说的“老式营地”
## 已经没有了，记录器靠营地守卫名单找营地的这条路留着当保险）；同 key 的两个营地各记各的
func test_first_fight_on_standard_camps() -> void:
	# 换成标准关（setup() 开的是教学关）
	if game != null and is_instance_valid(game):
		game.free()
	game = null
	World.reset()
	GameClock.reset()
	World.rng.seed = 20261128
	game = MAIN.instantiate()
	game.level_key = "standard"
	game.hero_key = "hu_archmage"
	game.round_seed_override = 20261128
	tree.root.add_child(game)
	var rec: Node = _start_recorder("")
	await frames(2)
	var near = null
	for camp in World.camps:
		if is_instance_valid(camp) and String(camp.camp_instance_id) == "std_near":
			near = camp
			break
	ok(near != null, "找到了标准关近处的轻营地（std_near）")
	if near == null:
		return
	var guard = _first_guard(near)
	ok(guard != null, "营地里有活着的守卫")
	if guard == null:
		return
	# V3-03 起三关的守卫一样带营地标记：英雄得在追击范围里，打了才算交手（同 test_first_fight_without_entering）
	ok(guard.get("camp_guard") != null, "标准关营地的守卫身上带 camp_guard（V3-03 起三关一样）")
	var toward: Vector2 = (game.hero.global_position - near.global_position).normalized()
	game.hero.teleport_to(near.global_position + toward * 230.0)
	await frames(2)
	guard.take_damage(10.0, game.hero)
	await frames(2)
	var record: Dictionary = rec.finish("timeout")
	var by_id: Dictionary = {}
	for entry: Dictionary in record["camps"]:
		by_id[String(entry["id"])] = entry
	ok(float(by_id.get("std_near", {}).get("first_fight_at", -1.0)) >= 0.0,
		"标准关的营地也记了交手：std_near 的 first_fight_at 不小于 0（实际 %s）"
		% str(by_id.get("std_near", {}).get("first_fight_at", "没有这一项")))
	eq(float(by_id.get("std_west", {}).get("first_fight_at", 0.0)), -1.0,
		"同 key 的另一个没被带上：std_west 还是 -1")


## 放技能前后的战况（01f）：放一次召唤技能，开一条，before 里没有召唤物、after 里有
func test_skill_cast_before_after() -> void:
	var rec: Node = _start_recorder("")
	await frames(2)
	var summon_index := -1
	for i in game.hero.skill_count():
		if String(game.hero.skill_data(i).key) == "water_elemental":
			summon_index = i
			break
	ok(summon_index >= 0, "按 key 找到了召唤技能（下标 %d）" % summon_index)
	if summon_index < 0:
		return
	ok(game.hero.learn_skill(summon_index) and game.hero.cast_skill(summon_index), "学了并放了召唤技能")
	await seconds(7)
	var record: Dictionary = rec.finish("timeout")
	eq(int(record["version"]), 5, "记录版本是 5")
	var casts: Array = record["skill_casts"]
	eq(casts.size(), 1, "skill_casts 一条（实际 %d）" % casts.size())
	if casts.is_empty():
		return
	var entry: Dictionary = casts[0]
	eq(String(entry["skill"]), "water_elemental", "技能是 water_elemental")
	eq(int(entry["before"]["summons"]), 0, "放之前周围没有召唤物")
	ok(int(entry["after"]["summons"]) >= 1, "放之后周围有召唤物（实际 %d）" % int(entry["after"]["summons"]))
	eq(bool(entry["hero_died"]), false, "英雄没死")


## 放技能 6 秒窗口里的伤害和击杀（01f）：英雄挪进营地追击范围再放、再打守卫，
## dmg_dealt 记下伤害，死在施法点 350 像素内的守卫记进 enemy_deaths
func test_skill_cast_damage() -> void:
	var rec: Node = _start_recorder("")
	await frames(2)
	var camp = _find_camp("tutorial_scouts")
	ok(camp != null, "找到了斥候营")
	if camp == null:
		return
	var summon_index := -1
	for i in game.hero.skill_count():
		if String(game.hero.skill_data(i).key) == "water_elemental":
			summon_index = i
			break
	ok(summon_index >= 0, "按 key 找到了召唤技能（下标 %d）" % summon_index)
	if summon_index < 0:
		return
	# 先把英雄挪到营地追击范围里（朝出生点方向 230 像素，照 01d 那条），再放技能：
	# 托管守卫只有英雄进了追击范围才打得动；出生点离营心约 340 像素，在那里放的话
	# 守卫死的时候会落在施法点 350 像素之外，enemy_deaths 数不上
	var toward: Vector2 = (game.hero.global_position - camp.global_position).normalized()
	game.hero.teleport_to(camp.global_position + toward * 230.0)
	await frames(1)
	ok(game.hero.learn_skill(summon_index) and game.hero.cast_skill(summon_index), "放了召唤技能")
	# 挑离英雄最近的守卫打，保证它死在施法点 350 像素里
	var guard = _nearest_guard(camp, game.hero.global_position)
	ok(guard != null, "有活着的守卫")
	if guard == null:
		return
	guard.take_damage(10.0, game.hero)
	guard.take_damage(99999.0, game.hero)
	await seconds(7)
	var record: Dictionary = rec.finish("timeout")
	var casts: Array = record["skill_casts"]
	eq(casts.size(), 1, "skill_casts 一条（实际 %d）" % casts.size())
	if casts.is_empty():
		return
	var entry: Dictionary = casts[0]
	ok(float(entry["dmg_dealt"]) >= 10.0, "6 秒内英雄输出不小于 10（实际 %s）" % str(entry["dmg_dealt"]))
	eq(int(entry["enemy_deaths"]), 1, "施法点附近的敌人死了 1 个（实际 %d）" % int(entry["enemy_deaths"]))


## 两队普通兵的遭遇战（01g）：标准关的空地上 2 个步兵对 2 个兽人步兵，
## 记下开场兵力、势力和结果。生成、停电脑这些动作测试自己负责收尾
func test_encounters() -> void:
	# 换成标准关（setup() 开的是教学关）
	if game != null and is_instance_valid(game):
		game.free()
	game = null
	World.reset()
	GameClock.reset()
	World.rng.seed = 20261128
	game = MAIN.instantiate()
	game.level_key = "standard"
	game.hero_key = "hu_archmage"
	game.round_seed_override = 20261128
	tree.root.add_child(game)
	var rec: Node = _start_recorder("")
	await frames(2)
	# 停掉两边的电脑、军队大脑和波次导演，打的时候没人来插手；测试结束前恢复
	var stopped: Array = []
	for side_name in ["ally", "enemy"]:
		var side: Dictionary = game.side(side_name)
		for part in ["ai", "army", "wave_controller"]:
			var node = side.get(part)
			if node != null and is_instance_valid(node):
				node.set_physics_process(false)
				node.set_process(false)
				stopped.append(node)
	var center := _free_spot()
	var team_a: Array = []
	var team_b: Array = []
	var ally_player = game.ally_player()
	var enemy_player = World.player_of_team(World.TEAM_ENEMY)
	for i in 2:
		var row_y := -20.0 if i == 0 else 20.0
		team_a.append(World.spawn_unit("hu_footman", ally_player, center + Vector2(-110.0, row_y)))
		team_b.append(World.spawn_unit("or_grunt", enemy_player, center + Vector2(110.0, row_y)))
	await frames(2)
	for u in team_a:
		if is_instance_valid(u):
			u.issue_attack_move(center + Vector2(110.0, 0.0))
	for u in team_b:
		if is_instance_valid(u):
			u.issue_attack_move(center + Vector2(-110.0, 0.0))
	var waited := 0
	while waited < 120 * 60:
		await frames(1)
		waited += 1
		var alive_a := 0
		var alive_b := 0
		for u in team_a:
			if is_instance_valid(u) and not u.dead:
				alive_a += 1
		for u in team_b:
			if is_instance_valid(u) and not u.dead:
				alive_b += 1
		if alive_a == 0 or alive_b == 0:
			break
	ok(waited < 120 * 60, "120 秒游戏时间内分出了胜负（等了 %.1f 秒）" % (float(waited) / 60.0))
	var record: Dictionary = rec.finish("timeout")
	var encounters: Array = record["encounters"]
	ok(encounters.size() >= 1, "encounters 至少一场（实际 %d）" % encounters.size())
	if encounters.is_empty():
		return
	var first: Dictionary = encounters[0]
	# 一场遭遇只出一条，而且是整理过的那一条（2026-12-07 主对话核对时发现每场记了两条：
	# 第二条是没整理的内部条目，带着单位引用）
	eq(encounters.size(), 1, "一场遭遇只记一条（实际 %d 条）" % encounters.size())
	var expected_keys: Array = ["t", "seconds", "teams", "start_a", "start_b", "left_a", "left_b", "result", "events"]
	for entry in encounters:
		eq(entry.keys(), expected_keys, "每一条都只有整理过的那几个字段（实际 %s）" % str(entry.keys()))
	eq(first["teams"], ["ally", "enemy"], "第一场的双方是 ally 对 enemy")
	eq(first["start_a"], {"hu_footman": 2}, "开场 a 队是 2 个步兵")
	eq(first["start_b"], {"or_grunt": 2}, "开场 b 队是 2 个兽人步兵")
	ok(String(first["result"]) == "a" or String(first["result"]) == "b",
		"结果分出了胜负（实际 %s）" % str(first["result"]))
	var loser_left: Dictionary = first["left_b"] if String(first["result"]) == "a" else first["left_a"]
	eq(loser_left, {}, "全灭那一边的 left 是空字典")
	# 收尾：自己生成的单位释放，停掉的节点恢复
	for u in team_a + team_b:
		if is_instance_valid(u):
			u.free()
	for node in stopped:
		if is_instance_valid(node):
			node.set_physics_process(true)
			node.set_process(true)


## V3 的玩法都记上了（记录版本 5）：钱包每变一次、每个存档点、敌方剑圣、终局各系统的状态、时间线每行的新列
func test_records_v3_systems() -> void:
	var rec: Node = _start_recorder("")
	await frames(2)
	ok(game.wallet != null and is_instance_valid(game.wallet), "关卡有钱包")
	if game.wallet == null or not is_instance_valid(game.wallet):
		return
	var gold_before := int(game.wallet.gold)
	game.wallet.add(50, "test")
	# 摆一个存档点（真要到波前 50 秒才换，这里直接写）和一个场上的敌方剑圣
	game.checkpoint_wave_id = "w_test"
	game.checkpoint_state = {"time": 5.0}
	var enemy_player = game.side("enemy")["player"]
	var bm = World.spawn_unit("or_blademaster", enemy_player, game.hero.global_position + Vector2(700.0, 0.0))
	ok(bm != null and is_instance_valid(bm), "场上有一个敌方剑圣")
	await seconds(1.5)
	if bm != null and is_instance_valid(bm):
		bm.die(game.hero)
	await frames(2)
	var record: Dictionary = rec.finish("timeout")
	eq(int(record["version"]), 5, "记录版本是 5")
	var economy: Array = record.get("economy", [])
	ok(economy.size() >= 1, "钱包的变动记了至少一笔（实际 %d 笔）" % economy.size())
	var has_50 := false
	for row in economy:
		if int(row.get("delta", 0)) >= 50:
			has_50 = true
	ok(has_50, "其中有一笔是加 50")
	var checkpoints: Array = record.get("checkpoints", [])
	eq(checkpoints.size(), 1, "存档点记了一个（实际 %d 个）" % checkpoints.size())
	if checkpoints.size() == 1:
		eq(String(checkpoints[0].get("wave_id", "")), "w_test", "存档点对应 w_test")
	var systems: Dictionary = record.get("systems", {})
	for key in ["wallet", "inventory", "loot", "shops", "cards", "techs", "expansion"]:
		ok(systems.has(key), "终局的 systems 里有 %s" % key)
	ok(JSON.parse_string(JSON.stringify(record)) is Dictionary, "整份记录能存成 JSON 再读回来")
	var hero_block: Dictionary = record.get("enemy_hero", {})
	ok(float(hero_block.get("first_seen_at", -1.0)) >= 0.0,
		"记了剑圣第一次出现在场上（实际 %s）" % str(hero_block.get("first_seen_at")))
	var downs: Array = hero_block.get("down", [])
	eq(downs.size(), 1, "剑圣倒下记了一笔（实际 %d 笔）" % downs.size())
	if downs.size() == 1:
		eq(String(downs[0].get("killer", "")), "hu_archmage", "打死剑圣的是英雄")
	var last: Dictionary = record["timeline"][-1]
	for key in ["gold", "cards", "techs", "items", "expansion", "enemy_hero"]:
		ok(last.has(key), "时间线每行有 %s" % key)
	ok(int(last.get("gold", -1)) >= gold_before + 50,
		"时间线最后一行的 gold 是加过 50 的（实际 %s）" % str(last.get("gold")))
	var hero_row: Dictionary = last.get("enemy_hero", {})
	eq(int(hero_row.get("alive", -1)), 0, "时间线最后一行：剑圣已经倒下，场上 0 个（实际 %s）" % str(hero_row))
