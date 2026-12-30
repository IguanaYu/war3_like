extends Node
## “打一架”的逻辑（PT 第 2 轮工具）：加载一关，把两边的电脑和军队大脑停掉，在地图上
## 一块没人的空地摆两队兵让它们真打，记下谁赢、剩几个、挨了多少伤害。给
## tools/combat_power.py 的公式做验证和标定用的。一次进程只加载一关，然后挨个打
## （加载一关要好几秒，别每架都重载）。入口是 tools/arena.gd：它运行时才 load() 本文件，
## 所以这里可以直接写全局单例（scripts/dev/play_runner.gd 就是这个分法）。
## run() 不调 quit()，测试里也能用。它不能嵌套、不能并行：动的是内存里的数据表。
## 用法（在工程根目录运行，"--" 后面是本启动器的参数）：
##   "GODOT" --headless --fixed-fps 60 --path . --script res://tools/arena.gd -- --a="hu_footman*3" --b="or_grunt*2" [--repeats=5]
##   "GODOT" --headless --fixed-fps 60 --path . --script res://tools/arena.gd -- --fights=清单.json
## 可选：--level=standard（在哪个关卡地图上打）、--seed=20261128（本局种子）、
##   --seconds=240（每一架最多打多少秒游戏时间；兵的血厚、打得慢，60 秒常常打不完）、
##   --out=F:/.../arena.json（把每一架的结果写成 JSON）。
## 队伍写法和 combat_power.py 一样：key*数量,key*数量（数量省略算 1）。清单是一个 JSON 数组：
##   [{"a": "hu_footman*3", "b": "or_grunt*2", "repeats": 5}, {"a": "hu_rifleman*2", "b": "or_headhunter*2"}]
## （repeats 可省略，默认 1）。单对和清单二选一；都给或都不给，退出码 2。
## 每一架一行：ARENA RESULT: a=… b=… repeat=… result=… seconds=… left_a=… left_b=…（后面还有
## hp_a、hp_b（幸存者的平均血量比例）、damage_a、damage_b（各挨了多少伤害））；最后一行：
## ARENA DONE: n=… a赢=… b赢=… draw=… timeout=…
## 退出码：0 正常跑完；2 参数错误（一架都不打）；1 这一局里有引擎报错。
## 结果和公式对一下：python -I tools/combat_power.py check <arena.json>

const MAIN_SCENE := "res://scenes/main.tscn"
const ARENA_SAVE := "user://arena_save.json"   # 这一轮用的存档文件，不碰玩家的真存档
const LevelSaveScript := preload("res://scripts/systems/level_save.gd")
const ARENA_LEVEL_SAVE_DIR := "user://arena_level_save/"   # 打一架用的局内存档目录，不碰玩家的真目录
const ErrorLogger := preload("res://tests/support/error_logger.gd")

## 参数默认值；options 里缺的键当它用
const DEFAULTS := {
	"level": "standard",
	"seed": 20261128,
	"seconds": 240.0,
	"repeats": 1,
	"out": "",
}

const FACINGS := [Vector2.RIGHT, Vector2.LEFT, Vector2.UP, Vector2.DOWN]   # 阵型朝向四选一
const UNIT_GAP := 60.0        # 横排里两个单位间隔多少像素
const TEAM_HALF_GAP := 110.0  # 每队中点到打架中心的距离（两队相距 220 像素）
const SPREAD := 200.0         # 每次重复整块阵型在空地附近随机平移的范围（±像素）

var game: Node = null         # 跑的过程中是关卡场景；跑完会释放，用之前先 is_instance_valid

var _logger = null            # 这一轮的引擎报错记录器；装上了才卸
var _real_save_path := ""     # 玩家存档路径，收尾时改回去


## 解析命令行参数（"--" 后面的那些）。不认识的参数、格式不对的值往 errors 里加一条，不中断
static func parse_args(raw: PackedStringArray) -> Dictionary:
	var options: Dictionary = DEFAULTS.duplicate()
	options["a"] = ""
	options["b"] = ""
	options["fights"] = ""
	options["errors"] = []
	for arg in raw:
		_parse_one(arg, options)
	return options


static func _parse_one(arg: String, options: Dictionary) -> void:
	var errors: Array = options["errors"]
	if not arg.begins_with("--"):
		errors.append("不认识的参数：%s（参数都写成 --键=值）" % arg)
		return
	var body := arg.substr(2)
	var eq := body.find("=")
	var key := body
	var value := ""
	if eq >= 0:
		key = body.substr(0, eq)
		value = body.substr(eq + 1)
	match key:
		"a", "b", "fights", "level", "out":
			if eq < 0:
				errors.append("参数 %s 缺少值（写成 --%s=…）" % [key, key])
			else:
				options[key] = value
		"seed":
			if value.is_valid_int():
				options["seed"] = int(value)
			else:
				errors.append("seed 不是整数：%s" % arg)
		"seconds":
			if value.is_valid_float() and value.to_float() > 0.0:
				options["seconds"] = value.to_float()
			else:
				errors.append("seconds 要是大于 0 的数字：%s" % arg)
		"repeats":
			if value.is_valid_int() and int(value) > 0:
				options["repeats"] = int(value)
			else:
				errors.append("repeats 要是大于 0 的整数：%s" % arg)
		_:
			errors.append("不认识的参数：%s" % arg)


## 跑一轮。返回退出码：0 正常；2 参数错误（一架都不打）；1 这一局里有引擎报错。
var _real_level_save_dir := ""    # 局内存档目录，收尾时改回去
var _level_key := ""              # 这一轮的关卡 key，收尾时用它删掉测试目录里这一关的档


func run(raw: PackedStringArray) -> int:
	# 1 参数解析就发现的问题：列出全部原因，一架都不打
	var options: Dictionary = parse_args(raw)
	for message in options["errors"]:
		print("ARENA: 参数错误：%s" % String(message))
	if not options["errors"].is_empty():
		return 2
	# 2 单对和清单二选一
	var spec_a := String(options["a"])
	var spec_b := String(options["b"])
	var fights_path := String(options["fights"])
	if fights_path != "":
		if spec_a != "" or spec_b != "":
			print("ARENA: 参数错误：--a/--b 和 --fights 只能给一个")
			return 2
	elif spec_a == "" and spec_b == "":
		print("ARENA: 参数错误：要给 --a 和 --b（打一架），或者 --fights=清单.json（挨个打）；现在都没给")
		return 2
	elif spec_a == "" or spec_b == "":
		print("ARENA: 参数错误：--a 和 --b 要一起给（现在只有一半）")
		return 2
	# 3 这一轮要打哪些：每项 {"a", "b", "repeats"}
	var plan: Array = []
	if fights_path != "":
		var problem := _read_plan(fights_path, plan)
		if problem != "":
			print("ARENA: 参数错误：%s" % problem)
			return 2
	else:
		plan.append({"a": spec_a, "b": spec_b, "repeats": int(options["repeats"])})
	# 4 先查关卡（不要去实例化：未知的关卡会在 LevelBuilder 里报引擎错误、当场中断）
	var level := String(options["level"])
	if not DataRegistry.level_keys().has(level):
		print("ARENA: 参数错误：没有这个关卡：%s（有：%s）" % [level, ", ".join(PackedStringArray(DataRegistry.level_keys()))])
		return 2
	# 5 队伍写法先检查（key 要能在 DataRegistry 里查到，数量大于 0）；检查不过一架都不打
	for entry in plan:
		for team_key in ["a", "b"]:
			var problem := _check_team(String(entry[team_key]))
			if problem != "":
				print("ARENA: 参数错误：%s" % problem)
				return 2
	var seed_v := int(options["seed"])
	# 6 加载关卡（照 play_runner.gd 的第 3 到 7 步）
	Tuning.forget_saved()
	DataRegistry.reload_all()
	_real_save_path = SaveData.file_path
	SaveData.file_path = ARENA_SAVE
	SaveData.reset()
	# 局内存档（V3-19B）：开着真实关卡、时钟在走，到存档点游戏就会往本地写档。
	# 指到打一架自己的目录，先清掉上一轮留下的
	_real_level_save_dir = LevelSaveScript.dir
	LevelSaveScript.dir = ARENA_LEVEL_SAVE_DIR
	_level_key = level
	LevelSaveScript.erase(level)
	# 7 数这一轮自己报的错
	_logger = ErrorLogger.new()
	OS.add_logger(_logger)
	GameClock.reset()
	World.reset()
	World.rng.seed = seed_v
	get_tree().root.size = Vector2i(1280, 720)
	game = load(MAIN_SCENE).instantiate()
	game.level_key = level
	game.hero_key = "hu_archmage"
	if "round_seed_override" in game:
		game.round_seed_override = seed_v
	elif "blueprint_seed_override" in game:
		game.blueprint_seed_override = seed_v
	get_tree().root.add_child(game)
	await get_tree().process_frame
	if game == null or not is_instance_valid(game):
		print("ARENA: 参数错误：关卡场景没能进场景树")
		_cleanup()
		return 2
	if String(game.load_error) != "":
		print("ARENA: 参数错误：关卡加载失败：%s" % String(game.load_error))
		_cleanup()
		return 2
	# 8 把两边的电脑和军队大脑停掉，打的时候没人来插手
	_disable_brains()
	# 9 打架地点：离所有单位、建筑、营地最远的那个网格点，整局只选一次
	var center := _free_spot()
	var nearest := 1e9
	for u in World.units + World.buildings + World.camps:
		if is_instance_valid(u) and u != game.hero:
			nearest = minf(nearest, u.global_position.distance_to(center))
	print("ARENA: level=%s seed=%d seconds=%d pairs=%d 打架地点 (%.0f, %.0f)，离最近的东西 %.0f 像素" % [
		level, seed_v, int(options["seconds"]), plan.size(), center.x, center.y, nearest])
	# 10 挨个打（每架之间不留上一架的任何单位）
	var players := {"a": game.ally_player(), "b": World.player_of_team(World.TEAM_ENEMY)}
	var results: Array = []
	var wins := {"a": 0, "b": 0, "draw": 0, "timeout": 0}
	for i in plan.size():
		var entry: Dictionary = plan[i]
		for r in int(entry["repeats"]):
			var record: Dictionary = await _fight(String(entry["a"]), String(entry["b"]), r, i,
				center, float(options["seconds"]), players, seed_v)
			results.append(record)
			var outcome := String(record["result"])
			wins[outcome] = int(wins[outcome]) + 1
	print("ARENA DONE: n=%d a赢=%d b赢=%d draw=%d timeout=%d" % [
		results.size(), wins["a"], wins["b"], wins["draw"], wins["timeout"]])
	# 11 写 JSON
	var out_path := String(options["out"])
	if out_path != "":
		var write_problem := _write_results(out_path, level, seed_v, float(options["seconds"]), results)
		if write_problem != "":
			print("ARENA: %s" % write_problem)
	# 12 报错：有就把这一轮判成失败（退出码 1）
	var exit_code := 0
	if _logger != null and not _logger.errors.is_empty():
		exit_code = 1
		print("ARENA: 引擎报错 %d 条，第一条：%s" % [_logger.errors.size(), String(_logger.errors[0])])
	# 13 收尾：数据表和存档路径恢复干净
	_cleanup()
	return exit_code


# ---------------------------------------------------------------------------
# 内部
# ---------------------------------------------------------------------------

## 读清单：JSON 数组，每项 {"a", "b"[, "repeats"]}（repeats 可省略，默认 1）。
## 有问题往 plan 里什么都不加、返回原因；没问题返回空串
func _read_plan(path: String, plan: Array) -> String:
	if not FileAccess.file_exists(path):
		return "读不到清单文件：%s" % path
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed == null:
		return "清单不是合法的 JSON：%s" % path
	if not (parsed is Array):
		return "清单要是一个 JSON 数组：%s" % path
	if (parsed as Array).is_empty():
		return "清单是空的：%s" % path
	for entry in parsed:
		if not (entry is Dictionary) or not entry.has("a") or not entry.has("b"):
			return "清单里的每一项都要带 \"a\" 和 \"b\"：%s" % path
		var repeats := 1
		if entry.has("repeats"):
			var r: Variant = entry["repeats"]
			if typeof(r) != TYPE_INT and typeof(r) != TYPE_FLOAT:
				return "清单里有一项的 repeats 要是大于 0 的整数：%s" % JSON.stringify(entry)
			if float(r) <= 0.0 or absf(float(r) - floorf(float(r))) > 0.0001:
				return "清单里有一项的 repeats 要是大于 0 的整数：%s" % JSON.stringify(entry)
			repeats = int(r)
		plan.append({"a": String(entry["a"]), "b": String(entry["b"]), "repeats": repeats})
	return ""


## 队伍写法检查：key 要在 DataRegistry.units 里（World.spawn_unit 直接用它），数量要是
## 大于 0 的整数。有问题返回原因，没问题返回空串
func _check_team(text: String) -> String:
	var any := false
	for part in text.split(","):
		var piece := part.strip_edges()
		if piece == "":
			continue
		any = true
		var key := piece
		if piece.contains("*"):
			var pieces := piece.split("*")
			if pieces.size() != 2 or not pieces[1].strip_edges().is_valid_int() or int(pieces[1]) <= 0:
				return "队伍写法不对（要写成 key*数量，数量是大于 0 的整数）：%s" % piece
			key = pieces[0].strip_edges()
		if not DataRegistry.units.has(key):
			return "不认识的单位 key：%s（单位 key 可以用 python -I tools/combat_power.py units 看）" % key
	if not any:
		return "队伍是空的：%s" % text
	return ""


## “key*数量,key*数量”拆成 [[key, 数量], …]（数量省略算 1）。写法在 _check_team 里查过了
func _parse_team(text: String) -> Array:
	var out: Array = []
	for part in text.split(","):
		var piece := part.strip_edges()
		if piece == "":
			continue
		if piece.contains("*"):
			var pieces := piece.split("*")
			out.append([pieces[0].strip_edges(), int(pieces[1])])
		else:
			out.append([piece, 1])
	return out


## 把两边的电脑和军队大脑停掉，打的时候没人来插手
func _disable_brains() -> void:
	for side_name in ["ally", "enemy"]:
		var side: Dictionary = game.side(side_name)
		for key in ["ai", "army", "wave_controller"]:
			var node = side.get(key)
			if node != null and is_instance_valid(node):
				node.set_physics_process(false)
				node.set_process(false)


## 离所有单位、建筑、营地最远的那个网格点（地图里圈 240 像素、间隔 160）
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


## 打一架：按写法生成两队（每一次重复换一个布阵），两帧后互相进攻，跑到一方全灭
## 或到 seconds_cap 秒。返回这一架的记录；返回前把这一架生成的单位全部释放
## （含尸体），两架之间不留上一架的任何单位。fight_index 是第几架（从 0 数），
## repeat 是第几次重复（从 0 数）；布阵随机用 本局种子 + 第几架 × 1000 + 第几次重复。
func _fight(spec_a: String, spec_b: String, repeat: int, fight_index: int, center: Vector2,
		seconds_cap: float, players: Dictionary, seed_v: int) -> Dictionary:
	# 每一次重复换一个布阵：用自己的随机数发生器，不碰 World.rng
	var layout := RandomNumberGenerator.new()
	layout.seed = seed_v + fight_index * 1000 + repeat
	var shift := Vector2(layout.randf_range(-SPREAD, SPREAD), layout.randf_range(-SPREAD, SPREAD))
	var facing: Vector2 = FACINGS[layout.randi_range(0, FACINGS.size() - 1)]
	var dirs := {"a": facing, "b": -facing}
	# 生成：横着排开，间隔 60 像素，两队相距 220 像素（各离中心 110）
	var sides := {"a": _parse_team(spec_a), "b": _parse_team(spec_b)}
	var spawned := {"a": [], "b": []}
	var team_center := {}
	for name in ["a", "b"]:
		var count := 0
		for entry in sides[name]:
			count += int(entry[1])
		var perpendicular := Vector2(-dirs[name].y, dirs[name].x)
		var i := 0
		for entry in sides[name]:
			for n in int(entry[1]):
				var offset: Vector2 = dirs[name] * TEAM_HALF_GAP \
					+ perpendicular * ((float(i) - (float(count) - 1.0) * 0.5) * UNIT_GAP)
				spawned[name].append(World.spawn_unit(String(entry[0]), players[name], center + shift + offset))
				i += 1
		team_center[name] = center + shift + dirs[name] * TEAM_HALF_GAP
	# 两帧以后，两队互相进攻：a 打 b 阵型的中点，b 打 a 的
	await get_tree().physics_frame
	await get_tree().physics_frame
	for name in ["a", "b"]:
		var other: String = "b" if name == "a" else "a"
		for u in spawned[name]:
			if is_instance_valid(u):
				u.issue_attack_move(team_center[other])
	# 数这一架各挨了多少伤害（damage_a 是 a 挨的，damage_b 是 b 挨的）
	var damage := {"a": 0.0, "b": 0.0}
	var _dmg := func(unit, amount, _source):
		if amount == null or float(amount) <= 0.0:
			return
		if spawned["a"].has(unit):
			damage["a"] = float(damage["a"]) + float(amount)
		elif spawned["b"].has(unit):
			damage["b"] = float(damage["b"]) + float(amount)
	World.unit_damaged.connect(_dmg)
	var t0 := GameClock.now
	while GameClock.now - t0 < seconds_cap:
		await get_tree().physics_frame
		if _alive(spawned["a"]) == 0 or _alive(spawned["b"]) == 0:
			break
	World.unit_damaged.disconnect(_dmg)
	var seconds := GameClock.now - t0
	# 结果：全灭一边算赢，两边同时打光算同归于尽，到时间算没打完
	var alive_a := _alive(spawned["a"])
	var alive_b := _alive(spawned["b"])
	var result := "timeout"
	if alive_a == 0 and alive_b == 0:
		result = "draw"
	elif alive_b == 0:
		result = "a"
	elif alive_a == 0:
		result = "b"
	# 幸存者按 key 数；幸存者的平均血量比例（0 到 1）
	var left := {"a": {}, "b": {}}
	var hp_ratio := {"a": 0.0, "b": 0.0}
	for name in ["a", "b"]:
		var survivors := 0
		var ratio_sum := 0.0
		for u in spawned[name]:
			if is_instance_valid(u) and not u.dead:
				var key := String(u.stats.key)
				left[name][key] = int(left[name].get(key, 0)) + 1
				ratio_sum += u.hp / u.max_hp()
				survivors += 1
		if survivors > 0:
			hp_ratio[name] = ratio_sum / float(survivors)
	var record := {
		"a": spec_a,
		"b": spec_b,
		"repeat": repeat,
		"seconds": seconds,
		"result": result,
		"left_a": left["a"],
		"left_b": left["b"],
		"hp_a": hp_ratio["a"],
		"hp_b": hp_ratio["b"],
		"damage_a": damage["a"],
		"damage_b": damage["b"],
	}
	print("ARENA RESULT: a=%s b=%s repeat=%d result=%s seconds=%.1f left_a=%s left_b=%s hp_a=%.2f hp_b=%.2f damage_a=%.0f damage_b=%.0f" % [
		spec_a, spec_b, repeat, result, seconds,
		_counts_text(left["a"]), _counts_text(left["b"]),
		hp_ratio["a"], hp_ratio["b"], damage["a"], damage["b"]])
	# 收拾：这一架生成的单位全部释放（死亡的还是尸体节点，也一并释放），等几帧再打下一架。
	# 释放前先从 World 注销：死亡时已经注销过（重复调没事），活着的直接 free 会在
	# World.units 里留下已释放的引用，下一架有人死亡时 _award_hero_xp 会踩到
	for name in ["a", "b"]:
		for u in spawned[name]:
			if is_instance_valid(u):
				World.unregister_unit(u)
				u.free()
	for i in 5:
		await get_tree().physics_frame
	return record


## 还活着（节点在、没死）的有几个
func _alive(team: Array) -> int:
	var n := 0
	for u in team:
		if is_instance_valid(u) and not u.dead:
			n += 1
	return n


## 幸存者按 key 数打印成 key*数量,key*数量；一个不剩打 "-"
func _counts_text(counts: Dictionary) -> String:
	var parts: Array = []
	for key in counts:
		parts.append("%s*%d" % [String(key), int(counts[key])])
	return ",".join(PackedStringArray(parts)) if not parts.is_empty() else "-"


## 把每一架的结果写成 JSON（UTF-8）。写不了返回原因，没问题返回空串
func _write_results(path: String, level: String, seed_v: int, seconds_cap: float, results: Array) -> String:
	var payload := {
		"level": level,
		"seed": seed_v,
		"seconds_cap": seconds_cap,
		"build": _git_build(),
		"fights": results,
	}
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return "写不进结果文件 %s（%s）" % [path, error_string(FileAccess.get_open_error())]
	file.store_string(JSON.stringify(payload, "  ", true))
	file.close()
	print("ARENA: 结果写到 %s" % path)
	return ""


## 这一轮跑在哪一版代码上：工程目录下 git rev-parse --short HEAD。取不到给空串，不报错
func _git_build() -> String:
	var out := []
	OS.execute("git", ["rev-parse", "--short", "HEAD"], out, true)
	if out.is_empty():
		return ""
	return String(out[0]).strip_edges()


## 收尾：释放关卡场景、世界和时钟清干净、存档路径改回去、数据表从底表重来、卸掉日志记录器
func _cleanup() -> void:
	if game != null and is_instance_valid(game):
		game.free()
	game = null
	World.reset()
	GameClock.reset()
	if _real_save_path != "":
		SaveData.file_path = _real_save_path
		SaveData.load_data()
		_real_save_path = ""
	if _real_level_save_dir != "":
		LevelSaveScript.erase(_level_key)
		LevelSaveScript.dir = _real_level_save_dir
		_real_level_save_dir = ""
	Tuning.forget_saved()
	DataRegistry.reload_all()
	if _logger != null:
		OS.remove_logger(_logger)
		_logger = null
