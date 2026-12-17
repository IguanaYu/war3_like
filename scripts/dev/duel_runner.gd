extends Node
## “清营单挑”的逻辑（数值平衡验证用，不是玩法功能）：加载一关的地图，把两边的电脑和
## 军队大脑停掉，在地图上一块没人的空地上摆一个真实的营地，让英雄按一种写死的打法
## （scripts/dev/duel_pilot.gd）去打，记下清没清掉、用了几秒、剩多少血、什么时候倒的。
## 给数值平衡找“能让门槛成立的那组数”用。一次进程只加载一关的地图；英雄的等级 / 技能配置
## 变了就重载一次关卡场景（学过的技能退不掉）。入口是 tools/camp_duel.gd：它运行时才 load()
## 本文件，所以这里可以直接写全局单例。run() 不调 quit()。不能嵌套、不能并行：动的是内存里
## 的数据表（并行靠多开引擎进程，见 tools/duel_batch.py）。
## 用法（在工程根目录运行，"--" 后面是本启动器的参数）：
##   "GODOT" --headless --fixed-fps 60 --path . --script res://tools/camp_duel.gd -- --plan=清单.json
##   "GODOT" --headless --fixed-fps 60 --path . --script res://tools/camp_duel.gd -- --hero=hu_archmage --hero-level=1 --camp=camp_normal_light --tactic=amove --repeats=20
## 可选：--level=tutorial（在哪一关的地图上打）、--seed=20261128、--cap=180（每场最多多少秒游戏时间）、
##   --build=技能:级,技能:级（英雄学了什么）、--help=兵种*数量,兵种*数量（开打时在英雄身边的队友兵，
##   营地同时被“点名”）、--think=0.25（“玩家”多久操作一次，秒）、--fumble=0（每一次操作点空了的概率，
##   0 到 1）、--tune=路径=值（临时改一个可调数值，可以写多次；不保存、不动 data/tuning.json）、
##   --out=F:/.../duels.json（把每一场的结果写成 JSON）、--trace（每一步“操作”打一行过程，--trace=0.5 每 0.5 秒
##   打一行；调打法时看它和谁在打谁）。
## 清单是一个 JSON 数组，每一项一场（或 repeats 场）：{"hero", "hero_level", "build", "camp", "tactic",
##   "help", "repeats", "cap", "think", "fumble", "id"}，缺的用命令行上的值。每一场从满血满蓝、技能都没有冷却开始，
##   英雄的经验冻结（营地和击杀给的经验不会让它在中途升级）。每一场换一个随机种子和出发方向。
## 每一场一行 DUEL RESULT: id=… repeat=… outcome=… seconds=… hp_end=… hp_min=… camp_left=… …；
## 最后一行 DUEL DONE: n=… cleared=… died=… timeout=…。
## 退出码：0 正常跑完；2 参数错误（一场都不打）；1 引擎报错。

const MAIN_SCENE := "res://scenes/main.tscn"
const DUEL_SAVE := "user://duel_save.json"   # 这一轮用的存档文件，不碰玩家的真存档
const LevelSaveScript := preload("res://scripts/systems/level_save.gd")
const DUEL_LEVEL_SAVE_DIR := "user://duel_level_save/"   # 单挑用的局内存档目录，不碰玩家的真目录
const ErrorLogger := preload("res://tests/support/error_logger.gd")
const Pilot := preload("res://scripts/dev/duel_pilot.gd")

const TACTICS := ["amove", "amove_skills", "kite", "kite_skills"]

## 参数默认值；options 里缺的键当它用
const DEFAULTS := {
	"level": "tutorial",
	"seed": 20261128,
	"cap": 180.0,
	"think": 0.25,
	"fumble": 0.0,
	"repeats": 1,
	"hero": "hu_archmage",
	"hero_level": 1,
	"build": "",
	"camp": "camp_normal_light",
	"tactic": "amove",
	"help": "",
	"out": "",
	"plan": "",
	"trace": 0.0,                  # 过程追踪：隔多少秒打一行；0 不打
}

const START_GAP := 170.0        # 出发点离追击圈边缘多远
const START_CLEAR := 420.0      # 出发点离所有别的单位、建筑、营地至少这么远（不然会被别的东西插手）

var game: Node = null           # 跑的过程中是关卡场景；换了英雄配置会重载
var pilot: Node = null          # “玩家”

var _free := Vector2.ZERO       # 营地摆在哪：离所有东西最远的一块空地
var _logger = null              # 这一轮的引擎报错记录器；装上了才卸
var _real_save_path := ""       # 玩家存档路径，收尾时改回去
var _real_level_save_dir := ""  # 局内存档目录，收尾时改回去
var _level_key := ""
var _seed := 20261128
var _hero_config: Dictionary = {}   # 现在关卡场景里那个英雄的配置：{"hero", "level", "build"}


## 解析命令行参数（"--" 后面的那些）。不认识的参数、格式不对的值往 errors 里加一条，不中断
static func parse_args(raw: PackedStringArray) -> Dictionary:
	var options: Dictionary = DEFAULTS.duplicate()
	options["tune"] = []         # 每项 {"path": 路径, "value": 浮点}
	options["errors"] = []       # 解析时发现的问题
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
	key = key.replace("-", "_")   # --hero-level 和 --hero_level 是同一个参数
	match key:
		"plan", "out", "build", "help", "level", "hero", "camp":
			if eq < 0:
				errors.append("参数 %s 缺少值（写成 --%s=…）" % [key, key])
			else:
				options[key] = value
		"tactic":
			if eq < 0 or not TACTICS.has(value):
				errors.append("tactic 要是 %s 之一：%s" % [", ".join(TACTICS), arg])
			else:
				options[key] = value
		"seed", "hero_level", "repeats":
			if value.is_valid_int() and int(value) > 0:
				options[key] = int(value)
			else:
				errors.append("%s 要是大于 0 的整数：%s" % [key, arg])
		"cap", "think":
			if value.is_valid_float() and value.to_float() > 0.0:
				options[key] = value.to_float()
			else:
				errors.append("%s 要是大于 0 的数字：%s" % [key, arg])
		"fumble":
			if value.is_valid_float() and value.to_float() >= 0.0 and value.to_float() <= 1.0:
				options[key] = value.to_float()
			else:
				errors.append("fumble 要是 0 到 1 之间的数字：%s" % arg)
		"trace":
			if eq < 0:
				options[key] = 1.0
			elif value.is_valid_float() and value.to_float() > 0.0:
				options[key] = value.to_float()
			else:
				errors.append("trace 要么不带值（每一步都打），要么是大于 0 的数字：%s" % arg)
		"tune":
			var teq := value.find("=")
			if eq < 0 or teq <= 0 or not value.substr(teq + 1).is_valid_float():
				errors.append("tune 格式不对（写成 --tune=路径=数值）：%s" % arg)
			else:
				options["tune"].append({"path": value.substr(0, teq), "value": value.substr(teq + 1).to_float()})
		_:
			errors.append("不认识的参数：%s" % arg)


## 跑一轮。返回退出码：0 正常；2 参数错误（一场都不打）；1 这一轮里有引擎报错
func run(raw: PackedStringArray) -> int:
	# 1 参数解析就发现的问题：列出全部原因，一场都不打
	var options: Dictionary = parse_args(raw)
	for message in options["errors"]:
		print("DUEL: 参数错误：%s" % String(message))
	if not options["errors"].is_empty():
		return 2
	# 2 先查关卡（不要去实例化：未知的关卡会在 LevelBuilder 里报引擎错误、当场中断）
	_level_key = String(options["level"])
	if not DataRegistry.level_keys().has(_level_key):
		print("DUEL: 参数错误：没有这个关卡：%s（有：%s）" % [_level_key, ", ".join(PackedStringArray(DataRegistry.level_keys()))])
		return 2
	# 3 这一轮要打哪些
	var plan: Array = []
	if String(options["plan"]) != "":
		var problem := _read_plan(String(options["plan"]), plan, options)
		if problem != "":
			print("DUEL: 参数错误：%s" % problem)
			return 2
	else:
		plan.append(_scenario_from(options, int(options["repeats"])))
	if plan.is_empty():
		print("DUEL: 参数错误：清单是空的")
		return 2
	for sc in plan:
		var problem := _check_scenario(sc)
		if problem != "":
			print("DUEL: 参数错误：%s" % problem)
			return 2
	_seed = int(options["seed"])
	# 4 不读页面上保存的调参：从底表重来，然后逐条改（不保存）
	Tuning.forget_saved()
	DataRegistry.reload_all()
	for entry in options["tune"]:
		var result: Dictionary = Tuning.set_value(String(entry["path"]), float(entry["value"]), false)
		if not bool(result.get("ok", false)):
			print("DUEL: 参数错误：%s：%s" % [String(entry["path"]), String(result.get("error", ""))])
			Tuning.forget_saved()
			DataRegistry.reload_all()
			return 2
	# 5 不写真存档：指到别的文件并清掉；局内存档指到单挑自己的目录，先清掉上一轮留下的
	_real_save_path = SaveData.file_path
	SaveData.file_path = DUEL_SAVE
	SaveData.reset()
	_real_level_save_dir = LevelSaveScript.dir
	LevelSaveScript.dir = DUEL_LEVEL_SAVE_DIR
	LevelSaveScript.erase(_level_key)
	# 6 数这一轮自己报的错
	_logger = ErrorLogger.new()
	OS.add_logger(_logger)
	pilot = Pilot.new()
	pilot.name = "DuelPilot"
	pilot.trace_seconds = float(options["trace"])
	add_child(pilot)
	# 7 挨个打：英雄配置（哪个英雄、几级、学了什么）变了就重载关卡场景
	var results: Array = []
	var counts := {"cleared": 0, "died": 0, "timeout": 0}
	var loaded := true
	for index in plan.size():
		var sc: Dictionary = plan[index]
		var config := {"hero": String(sc["hero"]), "level": int(sc["hero_level"]), "build": String(sc["build"])}
		if not loaded or config != _hero_config:
			loaded = await _load_level(String(sc["hero"]))
			if loaded:
				_configure_hero(int(sc["hero_level"]), String(sc["build"]))
				_hero_config = config
		if not loaded:
			results.append({"id": String(sc["id"]), "outcome": "error", "note": "关卡没加载成功"})
			continue
		for repeat in int(sc["repeats"]):
			var record: Dictionary = await _duel(sc, repeat, index)
			results.append(record)
			counts[String(record["outcome"])] = int(counts.get(String(record["outcome"]), 0)) + 1
	print("DUEL DONE: n=%d cleared=%d died=%d timeout=%d error=%d" % [
		results.size(), counts["cleared"], counts["died"], counts["timeout"],
		results.size() - counts["cleared"] - counts["died"] - counts["timeout"]])
	# 8 写 JSON
	var out_path := String(options["out"])
	if out_path != "":
		var write_problem := _write_results(out_path, options, plan, results)
		if write_problem != "":
			print("DUEL: %s" % write_problem)
	# 9 报错：有就把这一轮判成失败（退出码 1）
	var exit_code := 0
	if _logger != null and not _logger.errors.is_empty():
		exit_code = 1
		print("DUEL: 引擎报错 %d 条，第一条：%s" % [_logger.errors.size(), String(_logger.errors[0])])
	# 10 收尾：数据表和存档路径恢复干净
	_cleanup()
	return exit_code


# ---------------------------------------------------------------------------
# 清单
# ---------------------------------------------------------------------------

## 命令行上的参数变成一场
static func _scenario_from(options: Dictionary, repeats: int) -> Dictionary:
	var build := String(options["build"])
	var help := String(options["help"])
	var id := "%s_L%d|%s|%s|%s|%s" % [String(options["hero"]).trim_prefix("hu_"), int(options["hero_level"]),
		build if build != "" else "noskill", String(options["camp"]), String(options["tactic"]),
		help if help != "" else "nohelp"]
	return {
		"id": id,
		"hero": String(options["hero"]),
		"hero_level": int(options["hero_level"]),
		"build": build,
		"camp": String(options["camp"]),
		"tactic": String(options["tactic"]),
		"help": help,
		"repeats": repeats,
		"cap": float(options["cap"]),
		"think": float(options["think"]),
		"fumble": float(options["fumble"]),
	}


## 读清单：JSON 数组，每一项的键见文件头；缺的用命令行上的值。
## 有问题往 plan 里什么都不加、返回原因；没问题返回空串
static func _read_plan(path: String, plan: Array, options: Dictionary) -> String:
	if not FileAccess.file_exists(path):
		return "读不到清单文件：%s" % path
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed == null or not (parsed is Array):
		return "清单要是一个 JSON 数组：%s" % path
	for entry in parsed:
		if not (entry is Dictionary):
			return "清单里的每一项都要是一个对象：%s" % JSON.stringify(entry)
		var sc := {}
		for key in ["hero", "hero_level", "build", "camp", "tactic", "help"]:
			sc[key] = entry[key] if entry.has(key) else options[key]
		sc["hero_level"] = int(sc["hero_level"])
		var repeats := 1
		if entry.has("repeats"):
			if typeof(entry["repeats"]) != TYPE_INT and typeof(entry["repeats"]) != TYPE_FLOAT:
				return "清单里有一项的 repeats 要是大于 0 的整数：%s" % JSON.stringify(entry)
			repeats = int(entry["repeats"])
		sc["repeats"] = maxi(1, repeats)
		sc["cap"] = float(entry["cap"]) if entry.has("cap") else float(options["cap"])
		sc["think"] = float(entry["think"]) if entry.has("think") else float(options["think"])
		sc["fumble"] = float(entry["fumble"]) if entry.has("fumble") else float(options["fumble"])
		var build := String(sc["build"])
		var help := String(sc["help"])
		sc["id"] = String(entry["id"]) if entry.has("id") else "%s_L%d|%s|%s|%s|%s" % [
			String(sc["hero"]).trim_prefix("hu_"), int(sc["hero_level"]),
			build if build != "" else "noskill", String(sc["camp"]), String(sc["tactic"]),
			help if help != "" else "nohelp"]
		plan.append(sc)
	return ""


## 一场的写法检查。有问题返回原因，没问题返回空串
static func _check_scenario(sc: Dictionary) -> String:
	var hero_key := String(sc["hero"])
	if not DataRegistry.heroes.has(hero_key):
		return "没有这个英雄：%s" % hero_key
	if int(sc["hero_level"]) < 1 or int(sc["hero_level"]) > int(DataRegistry.const_value("hero.max_level", 20)):
		return "hero_level 要在 1 到最大等级之间：%d" % int(sc["hero_level"])
	if not DataRegistry.camps.has(String(sc["camp"])):
		return "没有这个营地：%s" % String(sc["camp"])
	if not TACTICS.has(String(sc["tactic"])):
		return "tactic 要是 %s 之一：%s" % [", ".join(TACTICS), String(sc["tactic"])]
	if float(sc["cap"]) <= 0.0 or float(sc["think"]) <= 0.0:
		return "cap 和 think 要大于 0"
	if float(sc["fumble"]) < 0.0 or float(sc["fumble"]) > 1.0:
		return "fumble 要在 0 到 1 之间"
	for pair in String(sc["build"]).split(","):
		var piece := pair.strip_edges()
		if piece == "":
			continue
		var key := piece.split(":")[0].strip_edges()
		if not DataRegistry.skills.has(key):
			return "没有这个技能：%s" % key
	var any := false
	for part in String(sc["help"]).split(","):
		var piece := part.strip_edges()
		if piece == "":
			continue
		any = true
		var key := piece
		if piece.contains("*"):
			var pieces := piece.split("*")
			if pieces.size() != 2 or not pieces[1].strip_edges().is_valid_int() or int(pieces[1]) <= 0:
				return "帮手写法不对（要写成 key*数量，数量是大于 0 的整数）：%s" % piece
			key = pieces[0].strip_edges()
		if not DataRegistry.units.has(key):
			return "不认识的单位 key：%s" % key
	if String(sc["help"]).strip_edges() != "" and not any:
		return "帮手是空的"
	return ""


## "key*数量,key*数量" 拆成 [[key, 数量], …]（数量省略算 1）。写法在 _check_scenario 里查过了
static func _parse_team(text: String) -> Array:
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


# ---------------------------------------------------------------------------
# 关卡和英雄
# ---------------------------------------------------------------------------

## 开一局新的关卡场景，停掉两边的电脑和军队大脑，选好营地摆在哪。返回加载成功没有
func _load_level(hero_key: String) -> bool:
	_release_level()
	GameClock.reset()
	World.reset()
	World.rng.seed = _seed
	get_tree().root.size = Vector2i(1280, 720)
	SaveData.heroes[hero_key] = true   # 直接当作已解锁（关卡场景里没解锁的英雄会换成默认英雄）；只在内存里
	game = load(MAIN_SCENE).instantiate()
	game.level_key = _level_key
	game.hero_key = hero_key
	game.round_seed_override = _seed
	get_tree().root.add_child(game)
	await get_tree().process_frame
	_hero_config = {}
	if game == null or not is_instance_valid(game):
		print("DUEL: 参数错误：关卡场景没能进场景树")
		game = null
		return false
	if String(game.load_error) != "":
		print("DUEL: 参数错误：关卡加载失败：%s" % String(game.load_error))
		_release_level()
		return false
	if game.hero == null or not is_instance_valid(game.hero):
		print("DUEL: 参数错误：关卡里没有英雄")
		_release_level()
		return false
	for side_name in ["ally", "enemy"]:
		var side: Dictionary = game.side(side_name)
		for key in ["ai", "army", "wave_controller"]:
			var node = side.get(key)
			if node != null and is_instance_valid(node):
				node.set_physics_process(false)
				node.set_process(false)
	_free = _free_spot()
	var nearest := 1e9
	for u in World.units + World.buildings + World.camps:
		if is_instance_valid(u) and u != game.hero:
			nearest = minf(nearest, u.global_position.distance_to(_free))
	print("DUEL: level=%s hero=%s seed=%d 营地摆在 (%.0f, %.0f)，离最近的东西 %.0f 像素" % [
		_level_key, hero_key, _seed, _free.x, _free.y, nearest])
	return true


func _release_level() -> void:
	if game != null and is_instance_valid(game):
		game.free()
	game = null


## 把英雄升到 hero_level 级、按 build 学技能，然后冻结经验
func _configure_hero(hero_level: int, build: String) -> void:
	var h = game.hero
	if hero_level > 1:
		h.gain_xp(h.xp_for_level(hero_level))
	# 冻结经验：压到离下一级很远的地方，营地和击杀给的经验不会再让它升级
	h.xp = h.xp_for_level(h.level) - 1000000.0
	for pair in build.split(","):
		var piece := pair.strip_edges()
		if piece == "":
			continue
		var parts := piece.split(":")
		var key := parts[0].strip_edges()
		var times := 1
		if parts.size() > 1 and parts[1].strip_edges().is_valid_int():
			times = int(parts[1])
		for n in times:
			if not h.learn_skill(h._skill_index(key)):
				print("DUEL: 注意：%d 级的 %s 学不了 %s（等级不够或点数用完），这一轮不带它" % [
					h.level, String(h.stats.name_cn), key])
	print("DUEL: 英雄 %s %d 级，血 %.0f，技能 %s" % [String(h.stats.name_cn), h.level, h.max_hp(),
		build if build != "" else "（没学）"])


## 离所有单位、建筑、营地最远的一块空地：周围要放得下最大的营地（追击圈 384 像素），
## 圈里不能有障碍。候选点从远的往近的试，第一个四周都空的就是它
func _free_spot() -> Vector2:
	var candidates: Array = []
	var margin := 470.0
	var x := World.map_rect.position.x + margin
	while x < World.map_rect.end.x - margin:
		var y := World.map_rect.position.y + margin
		while y < World.map_rect.end.y - margin:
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
			candidates.append([d, p])
			y += 80.0
		x += 80.0
	candidates.sort_custom(func(a, b): return a[0] > b[0])
	for entry in candidates:
		if _area_clear(entry[1]):
			return entry[1]
	# 四周全空的点都没有（地图很挤）：退而求其次，用最远的那个
	return candidates[0][1] if not candidates.is_empty() else World.map_rect.get_center()


## 出发点：离营地中心（追击圈 + START_GAP）。方向在场与场之间换，但只在“空”的方向里挑：
## 候选方向里去掉脚下是障碍的，再按离所有别的单位、建筑、营地多远排序，取最空的几个
## （离营地越远越空的方向越不会被路过的东西插手）
func _start_point(leash: float, layout: RandomNumberGenerator) -> Vector2:
	var others: Array = []
	for u in World.units + World.buildings + World.camps:
		if is_instance_valid(u) and u != game.hero:
			others.append(u)
	var scored: Array = []
	for i in 24:
		var p: Vector2 = _free + Vector2.from_angle(TAU * float(i) / 24.0) * (leash + START_GAP)
		if PathGrid.is_solid_at(p):
			continue
		var d := 1e9
		var nearest_thing = null
		for u in others:
			var ud: float = u.global_position.distance_to(p)
			if ud < d:
				d = ud
				nearest_thing = u
		scored.append([d, p, nearest_thing])
	scored.sort_custom(func(a, b): return a[0] > b[0])
	if scored.is_empty():
		print("DUEL: 注意：营地四周找不到能站人的出发点，英雄从营地正下方出发")
		return _free + Vector2.DOWN * (leash + START_GAP)
	# 只在离所有东西至少 START_CLEAR 的方向里挑（挑不出就用最空的那个，并提醒一句）
	var safe: Array = []
	for entry in scored:
		if float(entry[0]) >= START_CLEAR:
			safe.append(entry)
	var pick: Array = safe[layout.randi_range(0, mini(5, safe.size() - 1))] if not safe.is_empty() else scored[0]
	if float(pick[0]) < START_CLEAR:
		var thing = pick[2]
		var name := "" if thing == null or not is_instance_valid(thing) else String(thing.get("name_cn") if thing.get("name_cn") != null else thing.get("stats").name_cn if thing.get("stats") != null else String(thing.name))
		print("DUEL: 注意：出发点离最近的东西（%s）只有 %.0f 像素，这一场可能被它插手" % [name, float(pick[0])])
	return pick[1]


func _area_clear(center: Vector2) -> bool:
	if PathGrid.is_solid_at(center):
		return false
	for radius in [120.0, 250.0, 380.0, 440.0]:
		for i in 24:
			if PathGrid.is_solid_at(center + Vector2.from_angle(TAU * float(i) / 24.0) * radius):
				return false
	return true


# ---------------------------------------------------------------------------
# 打一场
# ---------------------------------------------------------------------------

## 打一场：摆营地、把英雄放回满血满蓝、叫上帮手，交给“玩家”，跑到清掉 / 倒下 / 到时间。
## 返回这一场的记录；返回前把这一场生成的单位全部释放，英雄收拾干净
func _duel(sc: Dictionary, repeat: int, index: int) -> Dictionary:
	var h = game.hero
	# 每一场换一个种子（伤害掷骰）和出发方向；布阵随机用自己的发生器，不碰 World.rng
	var layout := RandomNumberGenerator.new()
	layout.seed = _seed + repeat * 7919 + index * 104729
	World.rng.seed = _seed + repeat * 104729 + index * 7919
	var camp_data: Dictionary = DataRegistry.get_camp(String(sc["camp"]))
	var start: Vector2 = _start_point(float(camp_data.get("leash_radius", 300.0)), layout)
	# 先把英雄挪到出发点、收拾干净，再摆营地：英雄还站在上一场清掉的营地中间时摆新营地，
	# 新守卫一落地就会打它
	_reset_hero(start)
	var camp = World.spawn_camp(String(sc["camp"]), _free, {"id": "duel_%d" % index})
	var camp_hp_total := 0.0
	for g in camp.guards:
		camp_hp_total += g.max_hp()
	var help: Array = []
	var help_total := 0
	for entry in _parse_team(String(sc["help"])):
		for k in int(entry[1]):
			var pos: Vector2 = start + Vector2.from_angle(TAU * float(help_total % 6) / 6.0 + 0.3) * 70.0
			help.append(World.spawn_unit(String(entry[0]), game.ally_player(), pos))
			help_total += 1
	if not help.is_empty():
		camp.provoke()   # 和玩家把进攻信号点在营地上一样：守卫此后和谁都打
	pilot.setup(h, camp, String(sc["tactic"]), float(sc["think"]), float(sc["fumble"]), help, layout.randi())
	# 记录：英雄挨了多少伤害、第一次挨打是什么时候、营地什么时候清掉
	var damage := [0.0]
	var first_hit := [-1.0]
	var cleared := [false]
	var t_clear := [-1.0]
	var on_damaged := func(unit, amount, _source):
		if unit == h and amount != null and float(amount) > 0.0:
			damage[0] = float(damage[0]) + float(amount)
			if first_hit[0] < 0.0:
				first_hit[0] = GameClock.now
	var on_captured := func(_camp):
		cleared[0] = true
		t_clear[0] = GameClock.now
	World.unit_damaged.connect(on_damaged)
	camp.captured.connect(on_captured)
	for i in 3:
		await get_tree().physics_frame
	var cap := float(sc["cap"])
	var t0 := GameClock.now
	pilot.start()
	var hp_min: float = h.hp / h.max_hp()
	while GameClock.now - t0 < cap:
		await get_tree().physics_frame
		if is_instance_valid(h) and not h.dead:
			hp_min = minf(hp_min, h.hp / h.max_hp())
		if cleared[0] or camp.is_captured or h.dead:
			break
	var t_end := GameClock.now
	var t_death := GameClock.now
	# 结果
	var is_cleared: bool = cleared[0] or camp.is_captured
	var outcome := "timeout"
	if is_cleared:
		outcome = "cleared"
	elif h.dead:
		outcome = "died"
	var left := 0.0
	for g in camp.guards:
		if is_instance_valid(g) and not g.dead:
			left += g.hp
	var hp_end: float = 0.0 if h.dead else h.hp / h.max_hp()
	var hp_at_clear: float = hp_end if (is_cleared and not h.dead) else -1.0
	var record := {
		"id": String(sc["id"]),
		"hero": String(sc["hero"]),
		"hero_level": int(sc["hero_level"]),
		"build": String(sc["build"]),
		"camp": String(sc["camp"]),
		"tactic": String(sc["tactic"]),
		"help": String(sc["help"]),
		"think": float(sc["think"]),
		"fumble": float(sc["fumble"]),
		"repeat": repeat,
		"seed": int(World.rng.seed),
		"outcome": outcome,
		"seconds": t_end - t0,
		"t_first_hit": (first_hit[0] - t0) if first_hit[0] >= 0.0 else -1.0,
		"t_clear": (t_clear[0] - t0) if t_clear[0] >= 0.0 else -1.0,
		"t_death": (t_death - t0) if h.dead else -1.0,
		"hp_max": h.max_hp(),
		"hp_end": hp_end,
		"hp_min": hp_min,
		"hp_at_clear": hp_at_clear,
		"camp_total_hp": camp_hp_total,
		"camp_left": (left / camp_hp_total) if camp_hp_total > 0.0 else 0.0,
		"guards_left": camp.guards.size(),
		"damage_taken": damage[0],
		"casts": pilot.casts,
		"fumbles": pilot.fumbles,
		"help_total": help_total,
		"help_left": _alive(help),
	}
	print("DUEL RESULT: id=%s repeat=%d outcome=%s seconds=%.1f hp_end=%.2f hp_min=%.2f camp_left=%.2f first_hit=%.1f death=%.1f clear=%.1f dmg=%.0f casts=%d help_left=%d/%d" % [
		record["id"], repeat, outcome, record["seconds"], hp_end, hp_min, record["camp_left"],
		record["t_first_hit"], record["t_death"], record["t_clear"], damage[0], pilot.casts,
		record["help_left"], help_total])
	# 收拾
	World.unit_damaged.disconnect(on_damaged)
	pilot.stop()
	for u in help:
		if is_instance_valid(u):
			World.unregister_unit(u)
			u.free()
	for g in camp.guards:
		if is_instance_valid(g):
			World.unregister_unit(g)
			g.free()
	camp.free()
	await _strip_hero()
	return record


## 两场之间把英雄收拾干净：散掉召唤物、复活、清掉冷却 / 眩晕 / 减速 / 限时加成、
## 拿掉装备、清掉地上的东西，然后满血满蓝站到 pos
func _reset_hero(pos: Vector2) -> void:
	var h = game.hero
	for s in h.summons:
		if is_instance_valid(s) and not s.dead:
			World.unregister_unit(s)
			s.free()
	h.summons.clear()
	h._split_children.clear()
	if h.dead:
		h._respawn()
	h.stop()
	h._channel.clear()
	h._delegated.clear()
	h._recast.clear()
	h._stun_until = -1.0
	h._slow_until = -1.0
	for m in h._timed_modifiers:
		h.modifiers.remove_modifier(m["source"], m["stat"])
	h._timed_modifiers.clear()
	for s in h.skills:
		s.cooldown_left = 0.0
	h.hp = h.max_hp()
	h.mana = h.max_mana()
	h.teleport_to(pos)


## 清营掉的装备可能已经被英雄捡走：物品栏和地上的都清掉，下一场从干净的英雄开始
func _strip_hero() -> void:
	var items = game.hero.items
	for slot in items.SLOT_COUNT:
		while items.remove_at(slot) != "":
			pass
	var loot = game.item_loot
	if loot != null and is_instance_valid(loot):
		for node in loot._ground.duplicate():
			loot._remove_ground(node)
	for i in 5:
		await get_tree().physics_frame


func _alive(team: Array) -> int:
	var n := 0
	for u in team:
		if is_instance_valid(u) and not u.dead:
			n += 1
	return n


## 把这一轮的结果写成 JSON（UTF-8）。写不了返回原因，没问题返回空串
func _write_results(path: String, options: Dictionary, plan: Array, results: Array) -> String:
	var payload := {
		"tool": "camp_duel",
		"level": String(options["level"]),
		"seed": int(options["seed"]),
		"build": _git_build(),
		"tuning": options["tune"],
		"plan": plan,
		"duels": results,
	}
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return "写不进结果文件 %s（%s）" % [path, error_string(FileAccess.get_open_error())]
	file.store_string(JSON.stringify(payload, "  ", true))
	file.close()
	print("DUEL: 结果写到 %s" % path)
	return ""


## 这一轮跑在哪一版代码上：工程目录下 git rev-parse --short HEAD。取不到给空串，不报错
func _git_build() -> String:
	var out := []
	OS.execute("git", ["rev-parse", "--short", "HEAD"], out, true)
	if out.is_empty():
		return ""
	return String(out[0]).strip_edges()


## 收尾：释放关卡场景和“玩家”、世界和时钟清干净、存档路径改回去、数据表从底表重来、卸掉日志记录器
func _cleanup() -> void:
	if pilot != null and is_instance_valid(pilot):
		pilot.stop()
		pilot.free()
	pilot = null
	_release_level()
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
