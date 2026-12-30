extends Node
## 单局启动器的逻辑（PT-03）：按参数开一局，挂记录器和代打机器人，跑到分出胜负
## 或到时间为止，返回一局的结果摘要。入口是 tools/play_one.gd：它运行时才 load() 本文件，
## 所以这里可以直接写全局单例（scripts/dev/tuning_server.gd 就是这个分法）。
## run() 不调 quit()，测试里也能用。它不能嵌套、不能并行：第 3 步和第 15 步动的是
## 内存里的数据表，同一时刻只能跑一局；批量是靠开多个引擎进程做的。
## 规格：docs/plans/pt/03_单局启动器与批量跑器.md 第 2.1、3.2 节

const MAIN_SCENE := "res://scenes/main.tscn"
const PLAY_SAVE := "user://play_one_save.json"   # 这一批对局用的存档文件，不碰玩家的真存档
const ErrorLogger := preload("res://tests/support/error_logger.gd")
const Bot := preload("res://scripts/dev/player_bot.gd")
const LevelSaveScript := preload("res://scripts/systems/level_save.gd")
## 这一批对局用的局内存档目录（V3-19B 起每一波出发前会往本地写档），不碰玩家的真目录
const PLAY_LEVEL_SAVE_DIR := "user://play_one_level_save/"

## 2.1 表里的默认值；options 里缺的键当它用。
## minutes 原来是 15，2026-12-15 改成 30（用户定：应该达不到 30 分钟）。V3-11 的时间轴要到 16:00 的大波守住、
## 再反攻才分得出胜负，15 分钟装不下一局；20 分钟实测也分不出（清完营地以后兽族主堡的血量一直是满的）
const DEFAULTS := {
	"level": "standard",
	"seed": 20261128,
	"profile": "none",
	"out": "",
	"minutes": 30.0,
	"hero": "hu_archmage",
	"tag": "",
}

var game: Node = null                 # 跑的过程中是关卡场景；跑完会释放，用之前先 is_instance_valid
var bot: Node = null

var _end_result := ""                 # level_ended 记下的结果；空 = 还没分出胜负
var _logger = null                    # 这局的引擎报错记录器；装上了才卸
var _real_save_path := ""             # 玩家存档路径，收尾时改回去
var _real_level_save_dir := ""        # 局内存档目录，收尾时改回去
var _level_key := ""                  # 这一局的关卡 key，收尾时用它删掉测试目录里这一关的档


## 解析命令行参数（"--" 后面的那些）。不认识的参数、格式不对的值往 errors 里加一条，不中断
static func parse_args(raw: PackedStringArray) -> Dictionary:
	var options: Dictionary = DEFAULTS.duplicate()
	options["talents"] = {}      # 买了的天赋格子：key -> 1（V3-15 起天赋没有等级）
	options["items"] = []        # 开局带的装备 key（V3-15 起最多一件）
	options["bot"] = {}          # 覆盖画像的参数：键 -> 值
	options["tune"] = []         # 每项 {"path": 路径, "value": 浮点}；路径里的 {level} 在 run() 时才换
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
	match key:
		"level", "profile", "out", "hero", "tag":
			if eq < 0:
				errors.append("参数 %s 缺少值（写成 --%s=…）" % [key, key])
			else:
				options[key] = value
		"seed":
			if value.is_valid_int():
				options["seed"] = int(value)
			else:
				errors.append("seed 不是整数：%s" % arg)
		"minutes":
			if value.is_valid_float():
				options["minutes"] = value.to_float()
			else:
				errors.append("minutes 不是数字：%s" % arg)
		"talent":
			# V3-15 起天赋是“买没买的格子”，没有等级：写成 --talent=天赋key；带着 :1 也认，别的级数报错
			var colon := value.find(":")
			var talent_key := value if colon < 0 else value.substr(0, colon)
			var level_text := "" if colon < 0 else value.substr(colon + 1)
			if eq < 0 or talent_key == "" or (level_text != "" and level_text != "1"):
				errors.append("talent 格式不对（写成 --talent=天赋key；V3-15 起天赋没有等级）：%s" % arg)
			else:
				options["talents"][talent_key] = 1
		"item":
			if eq < 0 or value == "":
				errors.append("item 缺少值（写成 --item=装备key）")
			else:
				options["items"].append(value)
		"bot":
			var beq := value.find("=")
			if beq <= 0:
				errors.append("bot 格式不对（写成 --bot=键=值）：%s" % arg)
			else:
				options["bot"][value.substr(0, beq)] = _bot_value(value.substr(beq + 1))
		"tune":
			var teq := value.find("=")
			if teq <= 0 or not value.substr(teq + 1).is_valid_float():
				errors.append("tune 格式不对（写成 --tune=路径=数值）：%s" % arg)
			else:
				options["tune"].append({"path": value.substr(0, teq), "value": value.substr(teq + 1).to_float()})
		_:
			errors.append("不认识的参数：%s" % arg)


## --bot=键=值 的值怎么读：true/false 是布尔；是数字就是数字（统一按浮点）；
## 带逗号就拆成列表（给 route 用，拆成普通 Array，PackedStringArray 和 Array 比不了）；
## 其余是字符串
static func _bot_value(text: String) -> Variant:
	if text == "true":
		return true
	if text == "false":
		return false
	if text.is_valid_float():
		return text.to_float()
	if text.contains(","):
		var list: Array = []
		for part in text.split(","):
			list.append(part)
		return list
	return text


## 跑一局。返回 {"exit_code", "result", "seconds", "camps_cleared", "camps_total",
## "hero_level", "deaths", "record"}。按 3.2 的 15 步来；第 3 步之后任何一处带着
## 参数错误返回，都先做第 15 步的收尾再返回
func run(options: Dictionary) -> Dictionary:
	var opt: Dictionary = DEFAULTS.duplicate()
	for key in DEFAULTS:
		if options.has(key):
			opt[key] = options[key]
	var level := String(opt["level"])
	var profile_key := String(opt["profile"])
	# 1 参数解析就发现的问题：列出全部原因，一局都不跑
	var parse_errors: Array = options.get("errors", [])
	for message in parse_errors:
		print("PLAY ONE: 参数错误：%s" % String(message))
	if not parse_errors.is_empty():
		return _summary(2)
	# 2 先查关卡（不要去实例化：未知的关卡会在 LevelBuilder 里报引擎错误、当场中断），
	# 再合画像
	if not DataRegistry.level_keys().has(level):
		print("PLAY ONE: 参数错误：没有这个关卡：%s（有：%s）" % [level, ", ".join(PackedStringArray(DataRegistry.level_keys()))])
		return _summary(2)
	var merged: Dictionary = {"profile": {}, "errors": []}
	if profile_key != "none":
		merged = Bot.merged(profile_key, options.get("bot", {}))
		if not merged["errors"].is_empty():
			for message in merged["errors"]:
				print("PLAY ONE: 参数错误：%s" % String(message))
			return _summary(2)
	# 3 不读页面上保存的调参：从底表重来，然后逐条改（{level} 换成本局关卡 key）
	Tuning.forget_saved()
	DataRegistry.reload_all()
	var tune_problem := ""
	for entry in options.get("tune", []):
		var path := String(entry.get("path", "")).replace("{level}", level)
		var result: Dictionary = Tuning.set_value(path, float(entry.get("value", 0.0)), false)
		if not bool(result.get("ok", false)):
			tune_problem = "%s：%s" % [path, String(result.get("error", ""))]
			break
	if tune_problem != "":
		print("PLAY ONE: 参数错误：%s" % tune_problem)
		_cleanup()
		return _summary(2)
	# 4 不写真存档：指到别的文件并清掉，只改内存（英雄当已解锁、天赋、装备）
	_real_save_path = SaveData.file_path
	SaveData.file_path = PLAY_SAVE
	SaveData.reset()
	# 局内存档（V3-19B）：指到这一批自己的目录，先清掉这一关上一次留下的
	_real_level_save_dir = LevelSaveScript.dir
	LevelSaveScript.dir = PLAY_LEVEL_SAVE_DIR
	_level_key = level
	LevelSaveScript.erase(level)
	var hero_key := String(opt["hero"])
	var problem := ""
	if not DataRegistry.meta_heroes.has(hero_key):
		problem = "没有这个英雄：%s" % hero_key
	else:
		SaveData.heroes[hero_key] = true
	# 天赋（V3-15）：天赋是“买没买的格子”，直接记上；不看功勋够不够、前一行开没开
	# （实验要什么给什么，带了哪些都记在记录的 run_meta.talents 里）
	for talent_key in options.get("talents", {}):
		if DataRegistry.get_talent_node(String(talent_key)).is_empty():
			problem = "没有这个天赋：%s" % String(talent_key)
			break
		SaveData.talents[String(talent_key)] = true
	# 开局带的装备（V3-04 的过渡装备；V3-15 起最多带一件，游戏里要买了 gen_1 才能带）。
	# 没给 --talent=gen_1 就当作买了，记录的 run_meta.talents 里看得到
	var item_keys: Array = options.get("items", [])
	if problem == "" and not item_keys.is_empty():
		var item_key := String(item_keys[0])
		if item_keys.size() > 1:
			problem = "开局最多带一件装备（V3-15），给了 %d 件" % item_keys.size()
		elif not DataRegistry.items.has(item_key):
			problem = "没有这件装备：%s" % item_key
		else:
			SaveData.talents["gen_1"] = true
			SaveData.equipped = [item_key]
	if problem != "":
		print("PLAY ONE: 参数错误：%s" % problem)
		_cleanup()
		return _summary(2)
	# 5 数这局自己报的错
	_logger = ErrorLogger.new()
	OS.add_logger(_logger)
	# 6 全新的一局：时钟和世界清干净，世界随机用本局种子
	GameClock.reset()
	World.reset()
	World.rng.seed = int(opt["seed"])
	get_tree().root.size = Vector2i(1280, 720)
	# 7 开局。种子属性两个名字都认（v3 会把 blueprint_seed_override 改名成 round_seed_override）
	game = load(MAIN_SCENE).instantiate()
	game.level_key = level
	game.hero_key = hero_key
	if "round_seed_override" in game:
		game.round_seed_override = int(opt["seed"])
	elif "blueprint_seed_override" in game:
		game.blueprint_seed_override = int(opt["seed"])
	get_tree().root.add_child(game)
	await get_tree().process_frame
	if game == null or not is_instance_valid(game):
		print("PLAY ONE: 参数错误：关卡场景没能进场景树")
		_cleanup()
		return _summary(2)
	if String(game.load_error) != "":
		print("PLAY ONE: 参数错误：关卡加载失败：%s" % String(game.load_error))
		_cleanup()
		return _summary(2)
	# 8 记录器：out 非空就要保证关卡场景下有一个，按 options 填 run_meta；out 为空就不动
	#（命令行里另外带了 --record 时，main.gd 挂的那个照常工作；都没有就不写记录）
	var recorder = null
	var out_path := String(opt["out"])
	if out_path != "":
		recorder = _ensure_recorder()
		if recorder != null:
			recorder.out_path = out_path
			var run_meta: Dictionary = recorder.run_meta
			run_meta["seed"] = int(opt["seed"])
			run_meta["profile"] = profile_key
			run_meta["source"] = "none" if profile_key == "none" else "bot"
			run_meta["bot"] = merged["profile"] if profile_key != "none" else {}
			run_meta["max_minutes"] = float(opt["minutes"])
			run_meta["tag"] = String(opt["tag"])
			run_meta["build"] = _git_build()
	else:
		if game != null and is_instance_valid(game):
			recorder = game.run_recorder   # --record 的那个：timeout 时这里要替它 finish
	# 9 机器人
	if profile_key != "none":
		bot = Bot.new()
		bot.name = "PlayerBot"
		game.add_child(bot)
		bot.setup(game, merged["profile"], int(opt["seed"]))
		if recorder != null and is_instance_valid(recorder):
			recorder.extras["bot_trace"] = bot.trace
	# 10 连结果信号
	_end_result = ""
	EventBus.level_ended.connect(_on_level_ended)
	# 11 跑到分出胜负或到时间
	var minutes: float = float(opt["minutes"])
	while game != null and is_instance_valid(game) and not game.ended and GameClock.now < minutes * 60.0:
		# “这一波没守住”的面板（V3-19B）：战场停住等玩家选重打还是放弃，这期间不发 level_ended。
		# 先把这一下的情况抄下来（记进记录顶层的 not_held），再按「放弃本局」收场。
		# 记完是收场还是回到存档点重打，等用户定
		if game.awaiting_retry:
			var held: Dictionary = _not_held_details()
			var held_t := float(held.get("t", 0.0))
			print("PLAY ONE: 这一波没守住（%s，%d 分 %02d 秒），机器人放弃本局" % [
				String(held.get("wave_id", "")), int(held_t) / 60, int(held_t) % 60])
			# 先挂到记录器上再放弃：记录器自己监听着 level_ended，放弃的那一刻它就把记录写完了
			if recorder != null and is_instance_valid(recorder):
				recorder.extras["not_held"] = func() -> Dictionary: return held
			game.on_retry_give_up()
			break
		await get_tree().physics_frame
	# 12 结果：关卡结束了用记下的，否则是 timeout
	var result := _end_result
	if result == "":
		result = "timeout"
	var record: Dictionary = {}
	if recorder != null and is_instance_valid(recorder):
		record = recorder.finish(result)
	# 13 打一行结果
	var stats: Dictionary = {}
	if game != null and is_instance_valid(game):
		stats = game.get_result_stats()
	var seconds: float = GameClock.now
	var deaths := 0
	if not record.is_empty():
		deaths = (record.get("deaths", []) as Array).size()
	print("PLAY ONE: level=%s seed=%d profile=%s result=%s seconds=%.0f camps=%d/%d hero_level=%d deaths=%d out=%s" % [
		level, int(opt["seed"]), profile_key, result, seconds,
		int(stats.get("camps_cleared", 0)), int(stats.get("camps_total", 0)), int(stats.get("hero_level", 0)),
		deaths, out_path if out_path != "" else "-"])
	# 14 报错：有就把这一局判成失败（退出码 1）
	var exit_code := 0
	if _logger != null and not _logger.errors.is_empty():
		exit_code = 1
		print("PLAY ONE: 引擎报错 %d 条，第一条：%s" % [_logger.errors.size(), String(_logger.errors[0])])
	# 15 收尾：数据表和存档路径恢复干净，测试里还能接着跑下一局
	_cleanup()
	return {
		"exit_code": exit_code,
		"result": result,
		"seconds": seconds,
		"camps_cleared": int(stats.get("camps_cleared", 0)),
		"camps_total": int(stats.get("camps_total", 0)),
		"hero_level": int(stats.get("hero_level", 0)),
		"deaths": deaths,
		"record": record,
	}


func _exit_tree() -> void:
	if EventBus.level_ended.is_connected(_on_level_ended):
		EventBus.level_ended.disconnect(_on_level_ended)


func _on_level_ended(result) -> void:
	_end_result = String(result)


# ---------------------------------------------------------------------------
# 内部
# ---------------------------------------------------------------------------

## 关卡场景下要有一个记录器：main.gd 带 --out= / --record 启动时已经挂了一个；
## 没有（测试里直接调 run()）就自己挂
func _ensure_recorder():
	if game == null or not is_instance_valid(game):
		return null
	if game.run_recorder != null and is_instance_valid(game.run_recorder):
		return game.run_recorder
	var existing = game.get_node_or_null("RunRecorder")
	if existing != null:
		return existing
	var recorder = load("res://scripts/dev/run_recorder.gd").new()
	recorder.name = "RunRecorder"
	game.add_child(recorder)
	recorder.setup(game)
	return recorder


## “这一波没守住”那一刻的情况（V3-19B 的面板弹出来时）：记的是数值，不是输赢。
## 哪一波、存档点在几分钟、英雄几级多少血、清了几个营地、多少钱、几张卡、几项科技、几件装备、双方还有多少兵
func _not_held_details() -> Dictionary:
	var details: Dictionary = {
		"t": GameClock.now, "wave_id": "", "wave_launch_at": -1.0, "big": false, "checkpoint_time": -1.0,
		"hero_level": 0, "hero_hp_ratio": -1.0, "hero_dead": false,
		"camps_cleared": 0, "camps_total": 0,
		"gold": 0, "cards": 0, "techs": 0, "items": 0, "ally_units": 0, "enemy_units": 0,
	}
	if game == null or not is_instance_valid(game):
		return details
	details["wave_id"] = String(game.checkpoint_wave_id)
	details["checkpoint_time"] = float(game.checkpoint_state.get("time", -1.0))
	var waves = game.enemy_wave_controller()
	if waves != null and is_instance_valid(waves):
		var wave: Dictionary = waves.snapshot().get("waves", {}).get(String(details["wave_id"]), {})
		details["wave_launch_at"] = float(wave.get("launch_at", -1.0))
		details["big"] = bool(wave.get("big", false))
	if game.hero != null and is_instance_valid(game.hero):
		details["hero_level"] = int(game.hero.level)
		details["hero_dead"] = bool(game.hero.dead)
		var max_hp: float = game.hero.max_hp()
		details["hero_hp_ratio"] = 0.0 if max_hp <= 0.0 else float(game.hero.hp) / max_hp
		if game.hero.items != null and is_instance_valid(game.hero.items):
			details["items"] = int(game.hero.items.used())
	details["camps_cleared"] = int(game.camps_cleared_by(game.ally_player()))
	details["camps_total"] = World.camps.size()
	if game.wallet != null and is_instance_valid(game.wallet):
		details["gold"] = int(game.wallet.gold)
	if game.skill_upgrades != null and is_instance_valid(game.skill_upgrades):
		details["cards"] = (game.skill_upgrades.owned_cards() as Array).size()
	if game.ally_techs != null and is_instance_valid(game.ally_techs):
		details["techs"] = (game.ally_techs.owned_techs() as Array).size()
	# 双方还有多少兵（农民不算）：按“属于哪个玩家”分，同记录器的 _timeline_side_row
	var ally_player = game.side("ally").get("player")
	var enemy_player = game.side("enemy").get("player")
	for unit in World.units:
		if not is_instance_valid(unit) or unit.dead or unit.get("stats") == null or String(unit.stats.kind) != "unit":
			continue
		if ally_player != null and is_instance_valid(ally_player) and unit.player == ally_player:
			details["ally_units"] = int(details["ally_units"]) + 1
		elif enemy_player != null and is_instance_valid(enemy_player) and unit.player == enemy_player:
			details["enemy_units"] = int(details["enemy_units"]) + 1
	return details


## 这局跑在哪一版代码上：工程目录下 git rev-parse --short HEAD。取不到给空串，不报错
func _git_build() -> String:
	var out := []
	OS.execute("git", ["rev-parse", "--short", "HEAD"], out, true)
	if out.is_empty():
		return ""
	return String(out[0]).strip_edges()


## 第 15 步：断开信号、释放关卡场景（机器人和记录器是它的子节点，一起释放）、
## 世界和时钟清干净、存档路径改回去、数据表从底表重来、卸掉日志记录器
func _cleanup() -> void:
	if EventBus.level_ended.is_connected(_on_level_ended):
		EventBus.level_ended.disconnect(_on_level_ended)
	if game != null and is_instance_valid(game):
		game.free()
	game = null
	bot = null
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


## 参数错误、一局没跑时的返回
func _summary(code: int) -> Dictionary:
	return {
		"exit_code": code,
		"result": "",
		"seconds": 0.0,
		"camps_cleared": 0,
		"camps_total": 0,
		"hero_level": 0,
		"deaths": 0,
		"record": {},
	}
