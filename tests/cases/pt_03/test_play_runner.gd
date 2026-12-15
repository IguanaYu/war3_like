extends "res://tests/support/test_case.gd"
## PT-03a 单局启动器的测试。规格：docs/plans/pt/03_单局启动器与批量跑器.md 第 6 节（共 7 条）。
## run() 会改内存里的数据表和存档路径，teardown 把它们恢复干净；测试自己不开局。

const Runner := preload("res://scripts/dev/play_runner.gd")
const Bot := preload("res://scripts/dev/player_bot.gd")
## 测试自己的目录：不往玩家的真目录里写东西（以前记录直接写在 user:// 下，跑一次留一个文件）
const TEST_DIR := "user://test_runs_pt/"
const TEST_RECORD := TEST_DIR + "record.json"
const TEST_SAVE := TEST_DIR + "save.json"

var real_save_path: String = ""


func setup() -> void:
	World.reset()
	GameClock.reset()
	World.rng.seed = 61
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	DirAccess.make_dir_recursive_absolute(TEST_DIR)
	real_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()


func teardown() -> void:
	super.teardown()
	tree.paused = false
	DirAccess.remove_absolute(TEST_RECORD)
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


## --level=tutorial --seed=7 --minutes=2.5 --profile=novice --talent=gen_3 --talent=gen_1:1 --item=ring
## --bot=daze_after_camp=4 --bot=route=a,b --tune=…income_mult=0.8
func test_parse_args() -> void:
	var options: Dictionary = Runner.parse_args(PackedStringArray([
		"--level=tutorial", "--seed=7", "--minutes=2.5", "--profile=novice",
		"--talent=gen_3", "--talent=gen_1:1", "--item=ring", "--bot=daze_after_camp=4", "--bot=route=a,b",
		"--tune=levels.levels.{level}.sides.ally.income_mult=0.8",
	]))
	eq(String(options["level"]), "tutorial", "level 是 tutorial")
	eq(int(options["seed"]), 7, "seed 是 7")
	near(float(options["minutes"]), 2.5, 0.0001, "minutes 是 2.5")
	eq(options["talents"], {"gen_3": 1, "gen_1": 1}, "talents 是 {\"gen_3\": 1, \"gen_1\": 1}（V3-15 起天赋没有等级，带 :1 也认）")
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
	var first: Dictionary = Runner.parse_args(PackedStringArray(["--nonsense=1", "--talent=bad:2", "--tune=abc"]))
	eq(first["errors"].size(), 3, "第一次 errors 有 3 条（未知参数、talent 的级数不是 1、tune 格式）")
	var second: Dictionary = Runner.parse_args(PackedStringArray(["--tune=a=b"]))
	eq(second["errors"].size(), 1, "第二次 errors 有 1 条（tune 的值不是数字）")


## V3 玩法的开关（2026-12-15 加）：--bot=use_cards=true 读成布尔，和画像合在一起开关是开的；
## 没写的还是关的。时间上限默认 30 分钟
func test_parse_args_opens_v3_switches() -> void:
	var options: Dictionary = Runner.parse_args(PackedStringArray([
		"--profile=average", "--bot=use_cards=true", "--bot=use_expansion=true", "--bot=gold_reserve=100",
	]))
	eq(options["errors"].size(), 0, "errors 是空的")
	eq(options["bot"], {"use_cards": true, "use_expansion": true, "gold_reserve": 100.0}, "开关读成布尔，备用金读成数字")
	var merged: Dictionary = Bot.merged(String(options["profile"]), options["bot"])
	ok(merged["errors"].is_empty(), "和画像合并没有错误（%s）" % str(merged["errors"]))
	eq(bool(merged["profile"]["use_cards"]), true, "use_cards 是开的")
	eq(bool(merged["profile"]["use_expansion"]), true, "use_expansion 是开的")
	eq(bool(merged["profile"]["use_shop"]), false, "没写的 use_shop 还是关的")
	near(float(merged["profile"]["gold_reserve"]), 100.0, 0.0001, "备用金是 100")
	var plain: Dictionary = Bot.merged(String(options["profile"]), {})
	eq(bool(plain["profile"]["use_cards"]), false, "不带 --bot 的时候 use_cards 是关的")
	near(float(options["minutes"]), 30.0, 0.0001, "不带 --minutes 的时候默认 30 分钟")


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


## 天赋和开局装备（V3-15）：--talent 记成“买过的格子”，--item 只带一件、自动当作买了 gen_1；
## 都写进记录的 run_meta。以前 --item 会调到已经不存在的 SaveData.equip_slot_count()，运行时才炸
func test_run_applies_talents_and_start_item() -> void:
	var summary: Dictionary = await _run_once({
		"level": "tutorial", "minutes": 0.1, "profile": "none", "seed": 20261128, "out": TEST_RECORD,
		"talents": {"gen_3": 1}, "items": ["ring"],
	})
	eq(int(summary["exit_code"]), 0, "退出码 0")
	var record: Dictionary = _read_record()
	var run_meta: Dictionary = record.get("run_meta", {})
	eq(run_meta.get("talents", {}), {"gen_3": true, "gen_1": true},
		"run_meta.talents：给了的 gen_3 和带装备用的 gen_1 都在")
	eq(run_meta.get("items", []), ["ring"], "run_meta.items 是开局带的那一件")


## 认不出的天赋、带两件装备：一局都不跑，退出码 2
func test_run_rejects_bad_talent_or_two_items() -> void:
	var first: Dictionary = await _run_once({
		"level": "tutorial", "minutes": 0.1, "profile": "none", "seed": 20261128,
		"talents": {"no_such_talent": 1},
	})
	eq(int(first["exit_code"]), 2, "认不出的天赋：退出码 2")
	ok(World.units.is_empty(), "没有实例化关卡")
	var second: Dictionary = await _run_once({
		"level": "tutorial", "minutes": 0.1, "profile": "none", "seed": 20261128,
		"items": ["ring", "tome"],
	})
	eq(int(second["exit_code"]), 2, "带两件装备：退出码 2")
	ok(World.units.is_empty(), "也没有实例化关卡")


## “这一波没守住”的面板（V3-19B）：战场停住、不发 level_ended，等玩家选。
## 启动器要把这一下的情况记进记录（顶层的 not_held），再按「放弃本局」收场，这一局记成败局。
## 这里直接把面板的状态摆出来，不真的去拆友军主基地
func test_run_stops_at_retry_panel() -> void:
	var runner: Node = Runner.new()
	tree.root.add_child(runner)
	var box := {"done": false, "summary": {}}
	_run_in_background(runner, {
		"level": "tutorial", "minutes": 0.5, "profile": "none", "seed": 20261128, "out": TEST_RECORD,
	}, box)
	for i in 90:
		await frames(1)
	eq(bool(box["done"]), false, "局还在打（上限 0.5 分钟，没到）")
	ok(runner.game != null and is_instance_valid(runner.game), "局已经开起来了")
	if runner.game == null or not is_instance_valid(runner.game):
		runner.free()
		return
	runner.game.awaiting_retry = true
	tree.paused = true
	var finished := false
	for i in 600:
		await frames(1)
		if bool(box["done"]):
			finished = true
			break
	eq(finished, true, "面板出来以后启动器收了场（没有一直等下去）")
	if not finished:
		# 没收场（测试失败）：把战场放开，等这一局到时间上限自然结束，别把没跑完的局留给后面的测试
		tree.paused = false
		if runner.game != null and is_instance_valid(runner.game):
			runner.game.awaiting_retry = false
		for i in 2400:
			await frames(1)
			if bool(box["done"]):
				break
	eq(tree.paused, false, "收场以后战场不再是停着的")
	if finished:
		var summary: Dictionary = box["summary"]
		eq(String(summary.get("result", "")), "defeat", "这一局记成败局")
		var record: Dictionary = _read_record()
		ok(record.has("not_held") and record["not_held"] is Dictionary, "记录顶层有 not_held")
		if record.has("not_held") and record["not_held"] is Dictionary:
			var held: Dictionary = record["not_held"]
			ok(float(held.get("t", -1.0)) > 0.0, "not_held.t 是没守住那一刻的时间（实际 %s）" % str(held.get("t")))
			ok(held.has("hero_level") and held.has("camps_cleared") and held.has("gold")
				and held.has("cards") and held.has("techs") and held.has("items"),
				"not_held 里有英雄等级、清营数、钱、卡、科技、装备")
	ok(World.units.is_empty(), "跑完 World.units 是空的")
	runner.free()


## 在后台跑一局（不等它）：跑完把 run() 的摘要放进 box["summary"]，再把 box["done"] 置真
func _run_in_background(runner: Node, options: Dictionary, box: Dictionary) -> void:
	box["summary"] = await runner.run(options)
	box["done"] = true
