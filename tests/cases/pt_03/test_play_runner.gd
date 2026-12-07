extends "res://tests/support/test_case.gd"
## PT-03a 单局启动器的测试。规格：docs/plans/pt/03_单局启动器与批量跑器.md 第 6 节（共 7 条）。
## run() 会改内存里的数据表和存档路径，teardown 把它们恢复干净；测试自己不开局。

const Runner := preload("res://scripts/dev/play_runner.gd")
const TEST_RECORD := "user://test_pt_03_record.json"
const TEST_SAVE := "user://test_pt_03_save.json"

var real_save_path: String = ""


func setup() -> void:
	World.reset()
	GameClock.reset()
	World.rng.seed = 61
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	real_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()


func teardown() -> void:
	super.teardown()
	tree.paused = false
	World.reset()
	GameClock.reset()
	Tuning.reset_all()
	DataRegistry.reload_all()
	Tuning.forget_saved()
	SaveData.file_path = real_save_path
	SaveData.load_data()


## 开一个 runner、跑一局、释放。返回 run() 的摘要
func _run_once(options: Dictionary) -> Dictionary:
	var runner: Node = Runner.new()
	tree.root.add_child(runner)
	var summary: Dictionary = await runner.run(options)
	runner.free()
	return summary


## 读 TEST_RECORD 并解析成字典（读不出给空字典，并记一条失败）
func _read_record() -> Dictionary:
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(TEST_RECORD))
	ok(parsed is Dictionary, "记录读得出来：%s" % TEST_RECORD)
	return parsed if parsed is Dictionary else {}


## --level=tutorial --seed=7 --minutes=2.5 --profile=novice --talent=might:2 --item=ring
## --bot=daze_after_camp=4 --bot=route=a,b --tune=…income_mult=0.8
func test_parse_args() -> void:
	var options: Dictionary = Runner.parse_args(PackedStringArray([
		"--level=tutorial", "--seed=7", "--minutes=2.5", "--profile=novice",
		"--talent=might:2", "--item=ring", "--bot=daze_after_camp=4", "--bot=route=a,b",
		"--tune=levels.levels.{level}.sides.ally.income_mult=0.8",
	]))
	eq(String(options["level"]), "tutorial", "level 是 tutorial")
	eq(int(options["seed"]), 7, "seed 是 7")
	near(float(options["minutes"]), 2.5, 0.0001, "minutes 是 2.5")
	eq(options["talents"], {"might": 2}, "talents 是 {\"might\": 2}")
	eq(options["items"], ["ring"], "items 是 [\"ring\"]")
	near(float(options["bot"]["daze_after_camp"]), 4.0, 0.0001, "bot 的 daze_after_camp 是 4.0")
	eq(options["bot"]["route"], ["a", "b"], "bot 的 route 是 [\"a\", \"b\"]")
	eq(options["tune"].size(), 1, "tune 有一项")
	if options["tune"].size() == 1:
		eq(String(options["tune"][0]["path"]), "levels.levels.{level}.sides.ally.income_mult",
			"tune 路径原样带着 {level}")
		near(float(options["tune"][0]["value"]), 0.8, 0.0001, "tune 的值是 0.8")
	eq(options["errors"].size(), 0, "errors 是空的")


func test_parse_args_reports_problems() -> void:
	var first: Dictionary = Runner.parse_args(PackedStringArray(["--nonsense=1", "--talent=bad", "--tune=abc"]))
	eq(first["errors"].size(), 3, "第一次 errors 有 3 条（未知参数、talent 格式、tune 格式）")
	var second: Dictionary = Runner.parse_args(PackedStringArray(["--tune=a=b"]))
	eq(second["errors"].size(), 1, "第二次 errors 有 1 条（tune 的值不是数字）")


func test_run_without_bot_writes_record() -> void:
	var summary: Dictionary = await _run_once({
		"level": "tutorial", "minutes": 0.2, "profile": "none", "seed": 20261128, "out": TEST_RECORD,
	})
	eq(int(summary["exit_code"]), 0, "退出码 0")
	eq(String(summary["result"]), "timeout", "0.2 分钟没打完，是 timeout")
	near(float(summary["seconds"]), 12.0, 0.5, "seconds 在 11.5 到 12.5 之间")
	ok(FileAccess.file_exists(TEST_RECORD), "记录文件写出来了")
	var record: Dictionary = _read_record()
	if not record.is_empty():
		var run_meta: Dictionary = record.get("run_meta", {})
		eq(String(run_meta.get("profile", "")), "none", "run_meta.profile 是 none")
		eq(String(run_meta.get("source", "")), "none", "run_meta.source 是 none")
		ok(run_meta.get("build", null) is String, "run_meta.build 是字符串（机器上没有 git 也不能报错）")
	ok(World.units.is_empty(), "跑完 World.units 是空的（世界清干净了）")


func test_run_rejects_unknown_tuning_path() -> void:
	var summary: Dictionary = await _run_once({
		"level": "tutorial", "minutes": 0.1, "profile": "none", "seed": 20261128,
		"tune": [{"path": "nope", "value": 1.0}],
	})
	eq(int(summary["exit_code"]), 2, "退出码 2")
	ok(Tuning.changed_paths().is_empty(), "返回以后 Tuning.changed_paths() 是空的（带着错误返回之前做了收尾）")


func test_run_rejects_unknown_level() -> void:
	var summary: Dictionary = await _run_once({
		"level": "no_such_level", "minutes": 0.1, "profile": "none", "seed": 20261128,
	})
	eq(int(summary["exit_code"]), 2, "退出码 2")
	ok(World.units.is_empty(), "没有实例化关卡，世界是空的")
	ok(DataRegistry.level_keys().has("tutorial"), "DataRegistry.level_keys() 里还有 tutorial（数据表恢复干净）")


func test_run_applies_tuning_and_records_it() -> void:
	var summary: Dictionary = await _run_once({
		"level": "tutorial", "minutes": 0.2, "profile": "none", "seed": 20261128, "out": TEST_RECORD,
		"tune": [{"path": "levels.levels.tutorial.sides.ally.start_gold", "value": 300}],
	})
	eq(int(summary["exit_code"]), 0, "退出码 0")
	var record: Dictionary = _read_record()
	var tuning: Dictionary = record.get("run_meta", {}).get("tuning", {})
	var path := "levels.levels.tutorial.sides.ally.start_gold"
	ok(tuning.has(path), "记录的 run_meta.tuning 里有这一项")
	if tuning.has(path):
		near(float(tuning[path]), 300.0, 0.001, "值是 300")


func test_run_with_bot_records_profile() -> void:
	var summary: Dictionary = await _run_once({
		"level": "tutorial", "minutes": 0.25, "profile": "expert",
		"bot": {"daze_after_camp": 3.0}, "seed": 20261128, "out": TEST_RECORD,
	})
	eq(int(summary["exit_code"]), 0, "退出码 0")
	var record: Dictionary = _read_record()
	var run_meta: Dictionary = record.get("run_meta", {})
	eq(String(run_meta.get("profile", "")), "expert", "run_meta.profile 是 expert")
	eq(String(run_meta.get("source", "")), "bot", "run_meta.source 是 bot")
	var bot_meta: Dictionary = run_meta.get("bot", {})
	if bot_meta.has("daze_after_camp"):
		near(float(bot_meta["daze_after_camp"]), 3.0, 0.001, "run_meta.bot.daze_after_camp 是 3.0")
	else:
		fail("run_meta.bot 里没有 daze_after_camp")
	ok(record.has("bot_trace") and record["bot_trace"] is Array, "记录里有 bot_trace，是数组")
