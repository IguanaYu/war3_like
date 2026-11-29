extends Node2D
## 双 AI 对战模拟：没有玩家，两个势力各自运营若干分钟，打印时间线并做断言。
## 这是 PR2 的验收工具，之后每个 PR 跑完也要重跑一遍，确认没有把经济和运营弄坏。
##
## 用法（在工程根目录）：
##   加速跑（无头，几十秒跑完）：godot --headless --fixed-fps 60 --path . res://scenes/dev/sim_ai_vs_ai.tscn -- --minutes=12
##   带窗口观看（真实速度）：    godot --path . res://scenes/dev/sim_ai_vs_ai.tscn -- --minutes=12
##   参数：--minutes=N 模拟几分钟（默认 12）；--verbose 把每个势力的决策日志都打出来
## 退出码：0 = 断言全过，1 = 有失败。

const LevelBuilder := preload("res://scripts/systems/level_builder.gd")

@onready var ground: Node2D = $Ground

var minutes: float = 12.0
var verbose: bool = false

var _bases: Dictionary = {}
var _tier2_time: Dictionary = {}       # player_id -> 升到二本的游戏时间
var _delivered: Dictionary = {}        # player_id -> {"gold": 累计, "lumber": 累计}
var _failures: Array[String] = []
var _start_ms: int = 0
var _food_violation: Dictionary = {}   # side -> 第一次超出人口上限的描述


func _ready() -> void:
	_parse_args()
	_start_ms = Time.get_ticks_msec()
	_bases = LevelBuilder.build_dev_level()
	for side in ["ally", "enemy"]:
		var ai = _bases[side]["ai"]
		ai.report.connect(_on_report)
		_delivered[_bases[side]["player"].id] = {"gold": 0, "lumber": 0}
	EventBus.tier_changed.connect(_on_tier_changed)
	World.resource_delivered.connect(_on_delivered)
	ground.map_rect = World.map_rect
	ground.queue_redraw()
	var gold_total := 0.0
	var lumber_total := 0.0
	var tree_count := 0
	for node in World.resource_nodes:
		if node.resource_kind() == "gold":
			gold_total += node.amount_left
		elif node.resource_kind() == "lumber":
			lumber_total += node.amount_left
			tree_count += 1
	print("[SIM] 开始：%s 分钟游戏时间；友方左下（human），敌方右上（orc）" % minutes)
	print("[SIM] 地图资源：金 %.0f，木 %.0f（%d 棵树）" % [gold_total, lumber_total, tree_count])
	_run()


func _run() -> void:
	var end := minutes * 60.0
	var next_status := 60.0
	while GameClock.now < end:
		await get_tree().physics_frame
		# 全程盯着人口：已用人口任何时候都不能超过上限（多栋建筑同时排队时容易漏算）
		for side in ["ally", "enemy"]:
			var p: PlayerState = _bases[side]["player"]
			if p.food_used > p.food_cap and not _food_violation.has(side):
				_food_violation[side] = "%s 已用人口 %d 超过上限 %d（%s）" % [side, p.food_used, p.food_cap, GameClock.format(GameClock.now)]
		if GameClock.now >= next_status and GameClock.now < end - 0.5:
			_print_status()
			next_status += 60.0
	_finish()


# ---------------------------------------------------------------------------
# 断言
# ---------------------------------------------------------------------------

func _finish() -> void:
	_print_status()
	for side in ["ally", "enemy"]:
		var player: PlayerState = _bases[side]["player"]
		var hall = _bases[side]["hall"]
		var ai = _bases[side]["ai"]
		var who := "友方" if side == "ally" else "敌方"
		var t2_text := "%.1f 分钟" % (_tier2_time[player.id] / 60.0) if _tier2_time.has(player.id) else "没有"
		_check(player.tier >= 2, "%s在 %s 分钟内升到二本（实际：%s）" % [who, minutes, t2_text])
		var has_t2_building := false
		for key in ["hu_arcane_sanctum", "or_spirit_lodge"]:
			if World.has_building(player, key):
				has_t2_building = true
		_check(has_t2_building, "%s建成了二本建筑（神秘圣地 / 灵魂归宿）" % who)
		var t2_units := 0
		var workers := 0
		var idle_workers := 0
		for u in World.alive_units_of(player):
			if u.stats.kind == "unit" and u.stats.requires_tier >= 2:
				t2_units += 1
			if u.stats.kind == "worker":
				workers += 1
				if not u.is_busy():
					idle_workers += 1
		_check(t2_units >= 1, "%s训练出了二本兵（实际 %d 个）" % [who, t2_units])
		_check(workers >= ai.target_workers, "%s农民养到了 %d 个（实际 %d 个）" % [who, ai.target_workers, workers])
		_check(idle_workers == 0, "%s没有闲着的农民（实际闲着 %d 个）" % [who, idle_workers])
		_check(_delivered[player.id]["gold"] >= 1000, "%s累计采金不少于 1000（实际 %d）" % [who, _delivered[player.id]["gold"]])
		_check(_delivered[player.id]["lumber"] >= 500, "%s累计采木不少于 500（实际 %d）" % [who, _delivered[player.id]["lumber"]])
		var orphan_sites := 0
		for b in World.buildings_of(player):
			if not b.is_constructed and b.builders.is_empty():
				orphan_sites += 1
		_check(orphan_sites == 0, "%s没有建到一半没人管的工地（实际 %d 个）" % [who, orphan_sites])
		_check(is_instance_valid(hall) and not hall.dead, "%s主基地还在" % who)
		_check(not _food_violation.has(side), "%s全程没有超出人口上限（%s）" % [who, _food_violation.get(side, "")])
	var real_seconds := (Time.get_ticks_msec() - _start_ms) / 1000.0
	print("== 模拟结束：%s 分钟游戏时间，实际用时 %.1f 秒 ==" % [minutes, real_seconds])
	for failure in _failures:
		print("  失败: %s" % failure)
	print("SIM RESULT: %s" % ("PASS" if _failures.is_empty() else "FAIL"))
	World.reset()
	get_tree().quit(0 if _failures.is_empty() else 1)


func _check(condition: bool, message: String) -> void:
	if condition:
		print("  通过: %s" % message)
	else:
		_failures.append(message)


# ---------------------------------------------------------------------------
# 输出
# ---------------------------------------------------------------------------

func _print_status() -> void:
	for side in ["ally", "enemy"]:
		var ai = _bases[side]["ai"]
		print("[SIM %s] %s" % [GameClock.format(GameClock.now), ai.status_line()])


func _on_report(message: String) -> void:
	if verbose:
		print("[SIM %s] %s" % [GameClock.format(GameClock.now), message])


func _on_tier_changed(player_id: int, tier: int) -> void:
	if tier >= 2 and not _tier2_time.has(player_id):
		_tier2_time[player_id] = GameClock.now


func _on_delivered(player: PlayerState, kind: String, amount: int) -> void:
	if _delivered.has(player.id) and _delivered[player.id].has(kind):
		_delivered[player.id][kind] += amount


func _parse_args() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--minutes="):
			minutes = float(arg.trim_prefix("--minutes="))
		elif arg == "--verbose":
			verbose = true
