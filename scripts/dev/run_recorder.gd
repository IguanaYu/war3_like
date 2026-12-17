extends Node
## 对局记录器（PT-01）：一局挂一个，只听信号、只读状态，对局结束（或被叫停）时写一份 JSON。
## main.gd 带 --record（真人试玩）或 --out=（代打机器人）启动时才创建本节点；
## 平时启动、跑测试、跑模拟都不挂，不写任何文件。机器人和真人写同一种格式。
## 挂着它和没挂，对局结果必须一样：这里不改任何游戏状态、不发信号、不碰 World.rng。
## 规格：docs/plans/pt/01_对局记录器.md

const VERSION := 5                     # 5：顶层多了 economy、systems、checkpoints、enemy_hero，时间线每行多了钱、卡、科技、装备、分矿、剑圣
                                      #    （V3 的玩法）；营地的 kind 是 V3-03 的五种类型。
                                      # 4：记录顶层多了 skill_casts、encounters（01f、01g）；3：营地条目多了 first_fight_at（01d）
const ENEMY_HERO_KEY := "or_blademaster"   # 敌方前线英雄剑圣（V3-18）的单位 key
const SAMPLE_SECONDS := 1.0            # 多少游戏秒采一次样
const DEFAULT_STUCK_SECONDS := 120.0   # 连续这么多秒没进展算"卡住"
const COMBAT_MEMORY_SECONDS := 3.0     # 最近一次交战后这么多秒内算"在打架"
const CAMP_ENTER_MARGIN := 50.0        # 走进营地圈外这么多像素算"到过这个营地"
const DEATH_NEAR_MARGIN := 60.0        # 死在营地追击范围外这么多像素内算"死在这个营地"
const TIMELINE_SECONDS := 10.0         # 多少游戏秒记一行时间线（01b）
const SKILL_SNAP_SECONDS := 0.25       # 多少游戏秒拍一次英雄周围的战况快照（01f）
const SKILL_WINDOW_SECONDS := 6.0      # 放技能之后记多久的战况（01f）
const SKILL_NEAR_RADIUS := 350.0       # "放技能前后周围"是多少像素（01f）
const ENC_GAP_SECONDS := 8.0           # 遭遇战：最后一次交火后这么多秒没有新的就算结束（01g）
const ENC_RADIUS := 450.0              # 遭遇战：离中心这么多像素内的交火算同一场（01g）
const ENC_START_RADIUS := 500.0        # 遭遇战：开场的兵力记交火点这么远内的兵（01g）

var game: Node = null                  # 关卡场景（main.gd）
var run_meta: Dictionary = {}          # 这一局是谁、怎么跑的，见规格 4.1
var stuck_seconds: float = DEFAULT_STUCK_SECONDS
var out_path: String = ""              # 写到哪；空 = 不写文件
var last_record: Dictionary = {}       # finish() 算出来的记录
var finished: bool = false
var extras: Dictionary = {}            # 结束时要并进记录的附加内容：名字 -> Callable（01b），见规格 4.2

var _start_ms: int = 0
var _next_sample_at: float = 0.0
var _next_timeline_at: float = 0.0
var _timeline: Array = []              # 每 TIMELINE_SECONDS 一行的整局快照（01b，4.5）
var _damage_taken_by: Dictionary = {}  # 英雄挨的打按"谁打的"分组：stats.key -> 总伤害（01b）
var _min_hero_hp_ratio: float = 1.0
var _min_ally_hall_ratio: float = 1.0
var _ally_hall = null                  # 友军主基地（可能是已释放的建筑，不标类型）
var _army_brain = null                 # 友军大脑（同上，不标类型）
var _director_connected: bool = false  # 波次导演的信号连上了没有（只有教学关开局就有）
var _camps: Array = []                 # 营地记录条目（4.3），按 World.camps 的顺序
var _camp_nodes: Array = []            # 营地节点，下标和 _camps 一一对应，用时先 is_instance_valid
var _waves: Dictionary = {}            # 波次 id -> 条目（4.4）
var _wave_order: Array = []            # 波次 id，按收到信号的顺序
var _levels: Array = []                # 每次升级 {t, level}
var _deaths: Array = []                # 每次阵亡 {t, killer, pos, respawn_seconds, t_respawned}
var _signals: Array = []               # 队友每次接令 {t, text}
var _army: Array = []                  # 友军大脑每次切换状态 {t, state}
var _feedback: Array = []              # 每条战报 {t, kind, title, source_id}
var _minute_bins: Dictionary = {}      # 游戏分钟 -> per_minute 的一格
var _time_budget: Dictionary = {"fight": 0.0, "move": 0.0, "idle": 0.0, "dead": 0.0, "heal": 0.0, "samples": 0.0}
var _progress_times: Array = []        # "进展时间"（清营、升级），算 stuck 用，自然升序
var _pending_respawn: bool = false     # 阵亡那一刻 respawn_seconds 还没算出来，下一帧补记
var _director_retry_timer: float = 0.0
var _skill_snap: Dictionary = {}       # 英雄周围的最新战况快照（01f），放技能那一刻当 before 用
var _next_skill_snap_at: float = 0.0   # 下一次拍快照的时间
var _open_casts: Array = []            # 还开着（6 秒窗口没到）的技能记录（01f）
var _skill_casts: Array = []           # 已关掉的技能记录（01f）
var _open_encounters: Array = []       # 还开着（8 秒没到）的遭遇战（01g）
var _encounters: Array = []            # 已结束的遭遇战（01g）
var _economy: Array = []               # 钱包每次变动 {t, delta, gold}（V3-02）
var _checkpoints: Array = []           # 每个存档点 {t, wave_id, state_time}（V3-19B）
var _checkpoint_seen: String = ""      # 已经记过的存档点是哪一波的
var _enemy_hero: Dictionary = {"first_seen_at": -1.0, "down": []}   # 敌方剑圣（V3-18）：第一次出现在场上、每次倒下


## 启动参数里有 --record 或 --out= 才挂记录器
static func wanted() -> bool:
	return arg_value("--out=") != "" or OS.get_cmdline_user_args().has("--record")


## 取启动参数 "--xxx=" 的值；没有返回空串
static func arg_value(prefix: String) -> String:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with(prefix):
			return arg.substr(prefix.length())
	return ""


## 关卡场景进场景树之后调用（main.gd 的 _ready() 里，hud.setup(self) 之后）
func setup(game_node: Node) -> void:
	game = game_node
	var seed_arg := arg_value("--seed=")
	var profile := arg_value("--profile=")
	var minutes_arg := arg_value("--minutes=")
	var out_arg := arg_value("--out=")
	var source := "human"
	if profile != "" and profile != "none":
		source = "bot"
	elif out_arg != "":
		source = "none"
	run_meta = {
		"level": String(game.level.get("key", "")),
		"seed": int(seed_arg) if seed_arg != "" else -1,
		"profile": profile,
		"source": source,
		"hero": String(game.hero.stats.key),
		"talents": SaveData.talents.duplicate(),
		"items": SaveData.equipped.duplicate(),
		"tuning": {},
		"bot": {},
		"max_minutes": float(minutes_arg) if minutes_arg != "" else 0.0,
		"tag": arg_value("--tag="),
		"build": "",
	}
	if out_arg != "":
		out_path = out_arg
	elif OS.get_cmdline_user_args().has("--record"):
		# Windows 的文件名里不能有冒号，把时间串里的冒号去掉
		var stamp := Time.get_datetime_string_from_system().replace(":", "")
		out_path = "user://runs/%s_%s.json" % [String(run_meta["level"]), stamp]
	for camp in World.camps:
		if not is_instance_valid(camp):
			continue
		_camp_nodes.append(camp)
		var instance_id := String(camp.camp_instance_id)
		var camp_pos: Vector2 = camp.global_position
		_camps.append({
			"id": instance_id if instance_id != "" else "%s@%d,%d" % [String(camp.camp_key), int(camp_pos.x), int(camp_pos.y)],
			"pos": [int(camp_pos.x), int(camp_pos.y)],
			"key": String(camp.camp_key),
			"name": String(camp.name_cn),
			"tier": String(camp.data.get("tier", "")),
			"kind": String(camp.camp_type),   # V3-03 起营地的 kind 换成了 camp_type
			"first_enter_at": -1.0,
			"first_fight_at": -1.0,
			"t_cleared": -1.0,
			"hero_level_at_clear": 0,
			"hero_hp_ratio_at_clear": 0.0,
			"deaths_near": 0,
		})
	var ally: Dictionary = game.side("ally")
	_ally_hall = ally.get("hall")
	_army_brain = ally.get("army")
	EventBus.camp_captured.connect(_on_camp_captured)
	EventBus.hero_leveled_up.connect(_on_leveled_up)
	EventBus.level_ended.connect(_on_level_ended)
	EventBus.battle_feedback.connect(_on_feedback)
	World.unit_died.connect(_on_unit_died)
	World.unit_damaged.connect(_on_unit_damaged)
	game.hero.skill_cast.connect(_on_skill_cast)
	game.hero.respawned.connect(_on_hero_respawned)
	if game.wallet != null and is_instance_valid(game.wallet):
		game.wallet.changed.connect(_on_wallet_changed)
	if _army_brain != null and is_instance_valid(_army_brain):
		_army_brain.state_changed.connect(_on_army_state)
	_try_connect_director()
	_start_ms = Time.get_ticks_msec()
	_next_sample_at = GameClock.now + SAMPLE_SECONDS
	_next_timeline_at = GameClock.now + TIMELINE_SECONDS
	_next_skill_snap_at = GameClock.now
	_damage_taken_by = {}


func _exit_tree() -> void:
	if EventBus.camp_captured.is_connected(_on_camp_captured):
		EventBus.camp_captured.disconnect(_on_camp_captured)
	if EventBus.hero_leveled_up.is_connected(_on_leveled_up):
		EventBus.hero_leveled_up.disconnect(_on_leveled_up)
	if EventBus.level_ended.is_connected(_on_level_ended):
		EventBus.level_ended.disconnect(_on_level_ended)
	if EventBus.battle_feedback.is_connected(_on_feedback):
		EventBus.battle_feedback.disconnect(_on_feedback)
	if World.unit_died.is_connected(_on_unit_died):
		World.unit_died.disconnect(_on_unit_died)
	if World.unit_damaged.is_connected(_on_unit_damaged):
		World.unit_damaged.disconnect(_on_unit_damaged)
	if game != null and is_instance_valid(game) and game.hero != null and is_instance_valid(game.hero) \
			and game.hero.respawned.is_connected(_on_hero_respawned):
		game.hero.respawned.disconnect(_on_hero_respawned)
	if game != null and is_instance_valid(game) and game.hero != null and is_instance_valid(game.hero) \
			and game.hero.skill_cast.is_connected(_on_skill_cast):
		game.hero.skill_cast.disconnect(_on_skill_cast)
	if game != null and is_instance_valid(game) and game.wallet != null and is_instance_valid(game.wallet) \
			and game.wallet.changed.is_connected(_on_wallet_changed):
		game.wallet.changed.disconnect(_on_wallet_changed)
	if _army_brain != null and is_instance_valid(_army_brain) and _army_brain.state_changed.is_connected(_on_army_state):
		_army_brain.state_changed.disconnect(_on_army_state)
	if _director_connected and game != null and is_instance_valid(game):
		var director = game.enemy_wave_controller()
		if director != null and is_instance_valid(director) and director.wave_state_changed.is_connected(_on_wave_state):
			director.wave_state_changed.disconnect(_on_wave_state)


func _physics_process(delta: float) -> void:
	if finished:
		return
	var hero = null
	if game != null and is_instance_valid(game) and game.hero != null and is_instance_valid(game.hero):
		hero = game.hero
	# 1 每帧都要跟的最低值（帧间可能漏掉瞬间的低血量）
	if hero != null and not hero.dead:
		_min_hero_hp_ratio = minf(_min_hero_hp_ratio, _node_hp_ratio(hero))
	for id in _wave_order:
		var wave: Dictionary = _waves[id]
		if wave["t_started"] < 0.0 or wave["t_ended"] >= 0.0:
			continue
		if hero != null:
			wave["hero_hp_min"] = minf(wave["hero_hp_min"], 0.0 if hero.dead else _node_hp_ratio(hero))
		if _ally_hall != null and is_instance_valid(_ally_hall) and not _ally_hall.dead:
			wave["ally_hall_hp_min"] = minf(wave["ally_hall_hp_min"], _node_hp_ratio(_ally_hall))
	if _ally_hall != null and is_instance_valid(_ally_hall) and not _ally_hall.dead:
		_min_ally_hall_ratio = minf(_min_ally_hall_ratio, _node_hp_ratio(_ally_hall))
	# 2 到过哪些营地
	if hero != null and not hero.dead:
		for i in _camps.size():
			var entry: Dictionary = _camps[i]
			if entry["first_enter_at"] >= 0.0:
				continue
			var camp = _camp_nodes[i]
			if not is_instance_valid(camp):
				continue
			var reach: float = maxf(camp.arena_radius, 96.0) + CAMP_ENTER_MARGIN
			if hero.global_position.distance_to(camp.global_position) <= reach:
				entry["first_enter_at"] = GameClock.now
	# 3 采样
	while GameClock.now >= _next_sample_at:
		if GameClock.now - _next_sample_at > 2.0:
			_next_sample_at = GameClock.now   # 时钟被拨快了（测试里会这样）：对齐，不补采样
		else:
			_classify_sample()
			_tick_systems()
			_next_sample_at += SAMPLE_SECONDS
	# 4 阵亡后的补记：respawn_seconds 这一帧才从英雄身上读得到
	if _pending_respawn and hero != null:
		_deaths[-1]["respawn_seconds"] = hero.respawn_seconds
		_pending_respawn = false
	# 5 时间线（01b）：和采样一样，时钟被拨快就对齐、不补行
	while GameClock.now >= _next_timeline_at:
		if GameClock.now - _next_timeline_at > 2.0:
			_next_timeline_at = GameClock.now   # 时钟被拨快了：对齐，不补行
		else:
			_timeline.append(_timeline_row())
			_next_timeline_at += TIMELINE_SECONDS
	# 6 波次导演没连上就再试一次（每秒最多一次）
	if not _director_connected:
		_director_retry_timer += delta
		if _director_retry_timer >= 1.0:
			_director_retry_timer = 0.0
			_try_connect_director()
	# 7 战况快照（01f）：英雄活着时每 0.25 秒拍一次英雄周围的战况，放技能那一刻当 before 用。
	#   信号是在伤害结算之后才发的，"放之前"不能现拍，只能用缓存的这一份
	if hero != null and not hero.dead:
		while GameClock.now >= _next_skill_snap_at:
			if GameClock.now - _next_skill_snap_at > 2.0:
				_next_skill_snap_at = GameClock.now   # 时钟被拨快了（测试里会这样）：对齐，不补拍
			else:
				_skill_snap = _near_snapshot(hero.global_position)
				_next_skill_snap_at += SKILL_SNAP_SECONDS
	# 8 技能的 6 秒窗口到点就关掉（01f）
	if not _open_casts.is_empty():
		var still_open: Array = []
		for entry in _open_casts:
			if GameClock.now >= float(entry["t_end"]):
				_close_cast(entry)
				_skill_casts.append(entry)
			else:
				still_open.append(entry)
		_open_casts = still_open
	# 9 遭遇战（01g）：8 秒没有新交火就算结束
	if not _open_encounters.is_empty():
		var still_fighting: Array = []
		for entry in _open_encounters:
			if GameClock.now - float(entry["last"]) >= ENC_GAP_SECONDS:
				# _close_encounter() 自己把整理好的那一条放进 _encounters：这里不要再放，
				# 不然没整理的内部条目（带单位引用）也会进记录，每场变两条（主对话核对时修）
				_close_encounter(entry)
			else:
				still_fighting.append(entry)
		_open_encounters = still_fighting


## 对局结束（result 是 "victory" / "defeat" / "timeout"）。重复调用返回同一份记录
func finish(result: String) -> Dictionary:
	if finished:
		return last_record
	finished = true
	set_physics_process(false)
	# 这局改过的可调数值（调数值页面），路径 -> 现在的值
	var tuning: Dictionary = {}
	for path in Tuning.changed_paths():
		tuning[path] = Tuning.current_value(path)
	run_meta["tuning"] = tuning
	# 每段波的出发计划时间：导演有效就从快照里取，否则 -1
	var planned: Dictionary = {}
	var director = null
	if game != null and is_instance_valid(game):
		director = game.enemy_wave_controller()
	if director != null and is_instance_valid(director):
		var snapshot: Dictionary = director.snapshot()
		var snapshot_waves: Dictionary = snapshot.get("waves", {})
		for wave_id in snapshot_waves:
			planned[wave_id] = float(snapshot_waves[wave_id].get("launch_at", -1.0))
	var waves_out: Array = []
	for wave_id in _wave_order:
		var wave: Dictionary = _waves[wave_id].duplicate()
		wave["launch_at"] = planned.get(wave_id, -1.0)
		waves_out.append(wave)
	# 结果数字
	var camps_cleared := 0
	var camps_total: int = _camps.size()
	var hero_level := 0
	var kills_by_hero := 0
	if game != null and is_instance_valid(game):
		var stats: Dictionary = game.get_result_stats()
		camps_cleared = int(stats.get("camps_cleared", 0))
		camps_total = int(stats.get("camps_total", camps_total))
		hero_level = int(stats.get("hero_level", 0))
		kills_by_hero = int(stats.get("kills", 0))
	var seconds: float = GameClock.now
	var outcome := {
		"result": result,
		"seconds": seconds,
		"camps_cleared": camps_cleared,
		"camps_total": camps_total,
		"hero_level": hero_level,
		"kills_by_hero": kills_by_hero,
		"min_hero_hp_ratio": _min_hero_hp_ratio,
		"min_ally_hall_hp_ratio": _min_ally_hall_ratio,
	}
	# 卡住的时段：从 0 秒起，相邻两个进展时间之间、最后一个到 seconds 之间
	var stuck: Array = []
	if stuck_seconds > 0.0:
		var times: Array = _progress_times.duplicate()
		times.sort()
		var previous: float = 0.0
		for item in times:
			var at: float = float(item)
			if at - previous >= stuck_seconds:
				stuck.append({"from": previous, "to": at, "seconds": at - previous})
			previous = at
		if seconds - previous >= stuck_seconds:
			stuck.append({"from": previous, "to": seconds, "seconds": seconds - previous})
	# 每游戏分钟一格，不足一分钟的最后一格也算一项
	var last_minute := int(seconds / 60.0)
	for m in last_minute + 1:
		if not _minute_bins.has(m):
			_minute_bins[m] = _new_minute_bin(m)
	var minutes: Array = _minute_bins.keys()
	minutes.sort()
	var per_minute: Array = []
	for m in minutes:
		per_minute.append(_minute_bins[m])
	# 时间线收尾（01b）：空的，或者最后一行比结束早 2 秒以上，补一行
	if _timeline.is_empty() or seconds - float(_timeline[-1]["t"]) > 2.0:
		_timeline.append(_timeline_row())
	# 还开着的技能记录和遭遇战都关掉（01f、01g）
	for entry in _open_casts:
		_close_cast(entry)
		_skill_casts.append(entry)
	_open_casts.clear()
	for entry in _open_encounters:
		_close_encounter(entry)   # 它自己放进 _encounters，见 _physics_process 第 9 步的说明
	_open_encounters.clear()
	var record := {
		"version": VERSION,
		"run_meta": run_meta,
		"outcome": outcome,
		"camps": _camps,
		"waves": waves_out,
		"levels": _levels,
		"deaths": _deaths,
		"signals": _signals,
		"army": _army,
		"feedback": _feedback,
		"time_budget": _time_budget,
		"per_minute": per_minute,
		"damage_taken_by": _damage_taken_by,
		"timeline": _timeline,
		"stuck": stuck,
		"skill_casts": _skill_casts,
		"encounters": _encounters,
		"economy": _economy,
		"systems": _systems_snapshot(),
		"checkpoints": _checkpoints,
		"enemy_hero": _enemy_hero,
		"wall_seconds": float(Time.get_ticks_msec() - _start_ms) / 1000.0,
	}
	# extras（01b）：值是 Callable 就调一次，结果放进记录顶层；不是 Callable 的跳过
	for extra_name in extras:
		var extra_value = extras[extra_name]
		if extra_value is Callable:
			record[extra_name] = extra_value.call()
	last_record = record
	if out_path != "":
		DirAccess.make_dir_recursive_absolute(out_path.get_base_dir())
		var file := FileAccess.open(out_path, FileAccess.WRITE)
		if file == null:
			# 不要 push_error：测试里的日志记录器会把它算成报错
			print("RUN RECORD: 写不了 %s（%s）" % [out_path, error_string(FileAccess.get_open_error())])
		else:
			file.store_string(JSON.stringify(record))
			file.close()
	print("RUN RECORD: level=%s result=%s seconds=%.0f camps=%d/%d hero_level=%d deaths=%d out=%s" % [
		String(run_meta.get("level", "")), result, seconds, camps_cleared, camps_total, hero_level,
		_deaths.size(), out_path if out_path != "" else "-"])
	return record


# ---------------------------------------------------------------------------
# 内部
# ---------------------------------------------------------------------------

## 波次导演现在只有教学关有；_physics_process 每秒再试一次，有了就连（只连一次）
func _try_connect_director() -> void:
	if _director_connected or game == null or not is_instance_valid(game):
		return
	var director = game.enemy_wave_controller()
	if director == null or not is_instance_valid(director):
		return
	director.wave_state_changed.connect(_on_wave_state)
	_director_connected = true


func _node_hp_ratio(node) -> float:
	var max_hp_value: float = node.max_hp()
	if max_hp_value <= 0.0:
		return 0.0
	return clampf(node.hp / max_hp_value, 0.0, 1.0)


func _new_minute_bin(minute: int) -> Dictionary:
	return {"minute": minute, "hero_damage_taken": 0.0, "hero_damage_dealt": 0.0,
		"hero_deaths": 0, "ally_units_lost": 0}


## 当前这一分钟的事件格子
func _minute_bin() -> Dictionary:
	var minute := int(GameClock.now / 60.0)
	if not _minute_bins.has(minute):
		_minute_bins[minute] = _new_minute_bin(minute)
	return _minute_bins[minute]


## 采样怎么分类：按顺序判第一个成立的（dead → fight → move → heal → idle）
func _classify_sample() -> void:
	var hero = null
	if game != null and is_instance_valid(game) and game.hero != null and is_instance_valid(game.hero):
		hero = game.hero
	if hero == null:
		return
	_time_budget["samples"] += 1.0
	var category := "idle"
	if hero.dead:
		category = "dead"
	elif hero.channel_count() > 0 or GameClock.now - hero.last_combat_at < COMBAT_MEMORY_SECONDS:
		category = "fight"
	elif hero.is_moving():
		category = "move"
	elif game.sustain != null and is_instance_valid(game.sustain):
		var supply: Dictionary = game.sustain.get_hero_supply_state()
		if String(supply.get("base_state", "")) == "restoring" or String(supply.get("field_state", "")) == "channeling":
			category = "heal"
	_time_budget[category] += SAMPLE_SECONDS


## 时间线的一行（01b，4.5）：整局在这个游戏时刻的快照，一行是一个切片不是一段时间
func _timeline_row() -> Dictionary:
	var row := {
		"t": GameClock.now,
		"hero": {"x": -1.0, "y": -1.0, "hp": -1.0, "mana": -1.0, "level": -1, "xp": -1.0},
		"ally": _timeline_side_row("ally"),
		"enemy": _timeline_side_row("enemy"),
		"camps_cleared": 0,
		# V3 的玩法：玩家的钱、技能卡、队友科技、物品栏里的件数、分矿状态、场上的敌方剑圣
		"gold": -1, "cards": -1, "techs": -1, "items": -1, "expansion": "", "enemy_hero": {"alive": 0, "hp": -1.0},
	}
	if game != null and is_instance_valid(game):
		row["camps_cleared"] = game.camps_cleared_by(game.ally_player())
		if game.wallet != null and is_instance_valid(game.wallet):
			row["gold"] = int(game.wallet.gold)
		if game.skill_upgrades != null and is_instance_valid(game.skill_upgrades):
			row["cards"] = (game.skill_upgrades.owned_cards() as Array).size()
		if game.ally_techs != null and is_instance_valid(game.ally_techs):
			row["techs"] = (game.ally_techs.owned_techs() as Array).size()
		if game.expansions != null and is_instance_valid(game.expansions):
			row["expansion"] = String(game.expansions.status())
		var alive := 0
		var hp := -1.0
		for unit in World.units:
			if not unit.dead and _is_enemy_hero(unit):
				alive += 1
				hp = maxf(hp, _node_hp_ratio(unit))
		row["enemy_hero"] = {"alive": alive, "hp": hp}
		if game.hero != null and is_instance_valid(game.hero):
			var hero = game.hero
			if hero.items != null and is_instance_valid(hero.items):
				row["items"] = int(hero.items.used())
			var mana_max: float = hero.max_mana()
			row["hero"] = {
				"x": hero.global_position.x,
				"y": hero.global_position.y,
				"hp": _node_hp_ratio(hero),
				"mana": 0.0 if mana_max <= 0.0 else clampf(hero.mana / mana_max, 0.0, 1.0),
				"level": int(hero.level),
				"xp": float(hero.xp),
			}
	return row


## 时间线里一个势力的快照；这一边取不到（关卡没有这一边）就写空字典
func _timeline_side_row(side_name: String) -> Dictionary:
	if game == null or not is_instance_valid(game):
		return {}
	var side: Dictionary = game.side(side_name)
	var player = side.get("player")
	if player == null or not is_instance_valid(player):
		return {}
	var units := 0
	var workers := 0
	for unit in World.units:
		if not is_instance_valid(unit) or unit.dead or unit.get("stats") == null:
			continue
		if unit.player != player:
			continue
		var kind: String = unit.stats.kind
		if kind == "unit":
			units += 1
		elif kind == "worker":
			workers += 1
	var hall = side.get("hall")
	var hall_ratio := 0.0
	if hall != null and is_instance_valid(hall) and not hall.dead:
		hall_ratio = _node_hp_ratio(hall)
	return {
		"gold": int(player.gold),
		"lumber": int(player.lumber),
		"units": units,
		"workers": workers,
		"hall": hall_ratio,
	}


# ---------------------------------------------------------------------------
# 事件回调
# ---------------------------------------------------------------------------

func _on_camp_captured(camp) -> void:
	var index := -1
	for i in _camp_nodes.size():
		if _camp_nodes[i] == camp:
			index = i
			break
	if index < 0:
		return
	var entry: Dictionary = _camps[index]
	if entry["t_cleared"] >= 0.0:
		return
	entry["t_cleared"] = GameClock.now
	if game != null and is_instance_valid(game) and game.hero != null and is_instance_valid(game.hero):
		entry["hero_level_at_clear"] = int(game.hero.level)
		entry["hero_hp_ratio_at_clear"] = _node_hp_ratio(game.hero)
	_progress_times.append(GameClock.now)


func _on_leveled_up(_hero, new_level: int) -> void:
	_levels.append({"t": GameClock.now, "level": new_level})
	_progress_times.append(GameClock.now)


func _on_hero_respawned(_hero) -> void:
	if not _deaths.is_empty():
		_deaths[-1]["t_respawned"] = GameClock.now


func _on_unit_died(unit, killer) -> void:
	if game == null or not is_instance_valid(game):
		return
	# 01f：死在施法点附近的敌我，开着的每条技能记录各记各的
	_note_skill_cast_death(unit)
	if unit == game.hero:
		var killer_name := ""
		if killer != null and is_instance_valid(killer) and killer.get("stats") != null:
			killer_name = String(killer.stats.name_cn)
		var pos = unit.global_position
		_deaths.append({
			"t": GameClock.now,
			"killer": killer_name,
			"pos": [pos.x, pos.y],
			"respawn_seconds": 0.0,
			"t_respawned": -1.0,
		})
		_pending_respawn = true
		# 直接调 die() 去世的英雄，血量可能还没掉到 0
		_min_hero_hp_ratio = 0.0
		for i in _camps.size():
			var camp = _camp_nodes[i]
			if not is_instance_valid(camp):
				continue
			if pos.distance_to(camp.global_position) <= camp.leash_radius + DEATH_NEAR_MARGIN:
				_camps[i]["deaths_near"] = int(_camps[i]["deaths_near"]) + 1
		for wave_id in _wave_order:
			var wave: Dictionary = _waves[wave_id]
			if wave["t_started"] >= 0.0 and wave["t_ended"] < 0.0:
				wave["hero_died"] = true
		var bin: Dictionary = _minute_bin()
		bin["hero_deaths"] = int(bin["hero_deaths"]) + 1
		return
	# 敌方剑圣倒下（V3-18）：记时间和是谁打死的
	if _is_enemy_hero(unit):
		var hero_killer := ""
		if killer != null and is_instance_valid(killer) and killer.get("stats") != null:
			hero_killer = String(killer.stats.key)
		(_enemy_hero["down"] as Array).append({"t": GameClock.now, "killer": hero_killer})
	if not is_instance_valid(unit):
		return
	var stats = unit.get("stats")
	if unit.player == null or stats == null:
		return
	if unit.player.team != World.TEAM_ALLY or stats.kind != "unit":
		return
	var ally_bin: Dictionary = _minute_bin()
	ally_bin["ally_units_lost"] = int(ally_bin["ally_units_lost"]) + 1
	for wave_id in _wave_order:
		var wave: Dictionary = _waves[wave_id]
		if wave["t_started"] >= 0.0 and wave["t_ended"] < 0.0:
			wave["ally_units_lost"] = int(wave["ally_units_lost"]) + 1


func _on_unit_damaged(unit, amount, source) -> void:
	if amount == null or float(amount) <= 0.0 or game == null or not is_instance_valid(game):
		return
	_note_camp_fight(unit, source)
	# 01f：开着的那几条技能记录各记各的（窗口重叠没关系）
	for entry in _open_casts:
		if _is_hero_side(source):
			entry["dmg_dealt"] = float(entry["dmg_dealt"]) + float(amount)
		if unit == game.hero:
			entry["dmg_taken"] = float(entry["dmg_taken"]) + float(amount)
	# 01g：两个不同势力的普通兵之间的交火，归进某一场遭遇战
	_enc_on_damaged(unit, source)
	if unit == game.hero:
		var bin: Dictionary = _minute_bin()
		bin["hero_damage_taken"] = float(bin["hero_damage_taken"]) + float(amount)
		# 挨的打按"谁打的"分组（01b）；来源不明的记在空串下
		var source_key := ""
		if source != null and is_instance_valid(source):
			var source_stats = source.get("stats")
			if source_stats != null and source_stats.get("key") is String:
				source_key = source_stats.get("key")
		_damage_taken_by[source_key] = float(_damage_taken_by.get(source_key, 0.0)) + float(amount)
		return
	if source == game.hero:
		var bin: Dictionary = _minute_bin()
		bin["hero_damage_dealt"] = float(bin["hero_damage_dealt"]) + float(amount)
		return
	# 英雄召唤物（比如水元素）打的也算英雄打的。stats 可能是 BuildingStats（箭塔打人），
	# 它没有 kind，要先判是不是 UnitStats（照 main.gd 的写法）
	if source != null and is_instance_valid(source) and source.get("stats") != null \
			and source.stats is UnitStats and source.stats.kind == "summon" \
			and source.player == game.ally_player():
		var bin: Dictionary = _minute_bin()
		bin["hero_damage_dealt"] = float(bin["hero_damage_dealt"]) + float(amount)


## 01d：英雄（或它的召唤物）和某个营地的守卫第一次互相出手。守卫身上记着自己属于哪个
## 营地（unit.gd 的 camp_guard）。远程英雄站在圈外就能把营地清掉，first_enter_at 会一直是 -1，
## 所以另外记这一条。哪一方是英雄这边、哪一方是守卫都行
func _note_camp_fight(unit, source) -> void:
	var guard_unit = null
	if _is_hero_side(unit):
		guard_unit = source
	elif _is_hero_side(source):
		guard_unit = unit
	if guard_unit == null or not is_instance_valid(guard_unit):
		return
	var camp = _camp_of_guard(guard_unit)
	if camp == null:
		return
	var i: int = _camp_nodes.find(camp)
	if i < 0:
		return
	var entry: Dictionary = _camps[i]
	if float(entry.get("first_fight_at", -1.0)) < 0.0:
		entry["first_fight_at"] = GameClock.now


## 出手的一方是哪个营地的守卫。托管守卫（新营地，比如教学关）身上有 camp_guard；老式营地
## （标准和 Boss 关）的守卫不是托管的，身上没有，就去营地的守卫名单里找
func _camp_of_guard(guard_unit):
	var camp = guard_unit.get("camp_guard")
	if camp != null and is_instance_valid(camp):
		return camp
	for node in _camp_nodes:
		if is_instance_valid(node) and node.guards.has(guard_unit):
			return node
	return null


## 英雄自己，或者英雄的召唤物（友军这一边的 summon；和 _on_unit_damaged 里算英雄输出的是同一个判断）
func _is_hero_side(node) -> bool:
	if node == null or not is_instance_valid(node):
		return false
	if node == game.hero:
		return true
	if node.get("stats") == null or not (node.stats is UnitStats):
		return false
	return node.stats.kind == "summon" and node.player == game.ally_player()


## 英雄周围 pos 350 像素内的战况（01f）：敌人（不是友军势力的）数量和血量、
## 友军（不是英雄也不是召唤物）数量和血量、友军召唤物数量和血量
func _near_snapshot(pos: Vector2) -> Dictionary:
	var snap := {
		"enemies": 0, "enemy_hp": 0.0, "enemy_hp_max": 0.0,
		"allies": 0, "ally_hp": 0.0,
		"summons": 0, "summon_hp": 0.0,
	}
	for u in World.units:
		if not is_instance_valid(u) or u.dead or u == game.hero or u.player == null or u.get("stats") == null:
			continue
		if u.global_position.distance_to(pos) > SKILL_NEAR_RADIUS:
			continue
		if u.player.team == World.TEAM_ALLY:
			if u.stats is UnitStats and u.stats.kind == "summon":
				snap["summons"] = int(snap["summons"]) + 1
				snap["summon_hp"] = float(snap["summon_hp"]) + u.hp
			else:
				snap["allies"] = int(snap["allies"]) + 1
				snap["ally_hp"] = float(snap["ally_hp"]) + u.hp
		else:
			snap["enemies"] = int(snap["enemies"]) + 1
			snap["enemy_hp"] = float(snap["enemy_hp"]) + u.hp
			snap["enemy_hp_max"] = float(snap["enemy_hp_max"]) + u.max_hp()
	return snap


## 收到 skill_cast(index)（01f）：开一条，before 用缓存的快照（最多旧 0.25 秒，不能现拍——
## 信号是在伤害结算之后才发的）
func _on_skill_cast(index: int) -> void:
	if game == null or not is_instance_valid(game) or game.hero == null or not is_instance_valid(game.hero):
		return
	var hero = game.hero
	var mana_max: float = hero.max_mana()
	_open_casts.append({
		"t": GameClock.now,
		"skill": String(hero.skill_data(index).key),
		"level": int(hero.skill_level(index)),
		"pos": [hero.global_position.x, hero.global_position.y],
		"hero_hp": _node_hp_ratio(hero),
		"hero_mana": 0.0 if mana_max <= 0.0 else clampf(hero.mana / mana_max, 0.0, 1.0),
		"before": _skill_snap.duplicate(true),
		"dmg_dealt": 0.0,
		"dmg_taken": 0.0,
		"enemy_deaths": 0,
		"ally_deaths": 0,
		"hero_died": false,
		"t_end": GameClock.now + SKILL_WINDOW_SECONDS,
	})


## 关掉一条技能记录（01f）：after 以英雄当前位置（活着）或施法点（死了）再拍一次，
## 外加英雄当时的血量比例（死了是 0）
func _close_cast(entry: Dictionary) -> void:
	var hero = null
	if game != null and is_instance_valid(game) and game.hero != null and is_instance_valid(game.hero):
		hero = game.hero
	var alive: bool = hero != null and not hero.dead
	var pos: Vector2 = hero.global_position if alive else Vector2(entry["pos"][0], entry["pos"][1])
	entry["after"] = _near_snapshot(pos)
	entry["after"]["hero_hp"] = _node_hp_ratio(hero) if alive else 0.0


## 死在开着的技能记录的施法点附近（01f）：不是友军 → enemy_deaths；友军但不是召唤物 →
## ally_deaths；是英雄 → hero_died
func _note_skill_cast_death(unit) -> void:
	if not is_instance_valid(unit) or unit.player == null:
		return
	var pos: Vector2 = unit.global_position
	for entry in _open_casts:
		if pos.distance_to(Vector2(entry["pos"][0], entry["pos"][1])) > SKILL_NEAR_RADIUS:
			continue
		if unit.player.team == World.TEAM_ALLY:
			if unit == game.hero:
				entry["hero_died"] = true
			elif unit.get("stats") != null and unit.stats is UnitStats and unit.stats.kind != "summon":
				entry["ally_deaths"] = int(entry["ally_deaths"]) + 1
		else:
			entry["enemy_deaths"] = int(entry["enemy_deaths"]) + 1


## 参加遭遇战统计的普通兵（01g）：活着的、stats.kind == "unit"。
## 英雄和召唤物不参加（英雄打营地的记在 camps 里了），工人、建筑也不算
func _is_fighter(node) -> bool:
	if node == null or not is_instance_valid(node) or node.dead or node.player == null:
		return false
	if node.get("stats") == null or not (node.stats is UnitStats) or node.stats.kind != "unit":
		return false
	return true


## 一次交火（01g）：两个不同势力的普通兵之间的每一次受伤。同两个势力（不分顺序）、
## 离这场遭遇最后一次交火不超过 ENC_GAP_SECONDS、离中心不超过 ENC_RADIUS → 同一场
## （更新 last、把中心挪到这次交火的位置）；否则新开一场，开场兵力是交火点
## ENC_START_RADIUS 内这两队的普通兵
func _enc_on_damaged(unit, source) -> void:
	if not _is_fighter(unit) or not _is_fighter(source):
		return
	var team_unit: int = unit.player.team
	var team_source: int = source.player.team
	if team_unit == team_source:
		return
	var pair := [mini(team_unit, team_source), maxi(team_unit, team_source)]
	var pos: Vector2 = unit.global_position
	var now := GameClock.now
	for entry in _open_encounters:
		if entry["teams"] == pair and now - float(entry["last"]) <= ENC_GAP_SECONDS \
				and (entry["center"] as Vector2).distance_to(pos) <= ENC_RADIUS:
			entry["last"] = now
			entry["center"] = pos
			entry["events"] = int(entry["events"]) + 1
			_enc_note_member(entry, unit)
			_enc_note_member(entry, source)
			return
	var entry := {
		"t_start": now,
		"last": now,
		"center": pos,
		"teams": pair,
		"start": {team_unit: {}, team_source: {}},
		"units": [],
		"events": 0,
	}
	for u in World.units:
		if _is_fighter(u) and (u.player.team == team_unit or u.player.team == team_source) \
				and u.global_position.distance_to(pos) <= ENC_START_RADIUS:
			_enc_note_member(entry, u)
	_enc_note_member(entry, unit)
	_enc_note_member(entry, source)
	entry["events"] = 1
	_open_encounters.append(entry)


## 把一个兵记进一场遭遇（01g）：名单只记一次，开场的兵力按 key 累加
func _enc_note_member(entry: Dictionary, u) -> void:
	if entry["units"].has(u):
		return
	entry["units"].append(u)
	var by_key: Dictionary = entry["start"][u.player.team]
	var key := String(u.stats.key)
	by_key[key] = int(by_key.get(key, 0)) + 1


## 结束一场遭遇战（01g）：数这些单位里还活着的，按两边还有没有人记结果
func _close_encounter(entry: Dictionary) -> void:
	var left := {}
	for u in entry["units"]:
		if is_instance_valid(u) and not u.dead and u.player != null:
			var team: int = u.player.team
			if not left.has(team):
				left[team] = {}
			var by_key: Dictionary = left[team]
			var key := String(u.stats.key)
			by_key[key] = int(by_key.get(key, 0)) + 1
	var team_a: int = entry["teams"][0]
	var team_b: int = entry["teams"][1]
	var left_a: Dictionary = left.get(team_a, {})
	var left_b: Dictionary = left.get(team_b, {})
	var result := "both"
	if left_a.is_empty() and left_b.is_empty():
		result = "draw"
	elif left_b.is_empty():
		result = "a"
	elif left_a.is_empty():
		result = "b"
	_encounters.append({
		"t": float(entry["t_start"]),
		"seconds": float(entry["last"]) - float(entry["t_start"]),
		"teams": [_team_name(team_a), _team_name(team_b)],
		"start_a": entry["start"][team_a],
		"start_b": entry["start"][team_b],
		"left_a": left_a,
		"left_b": left_b,
		"result": result,
		"events": int(entry["events"]),
	})


## 阵营的名字（01g）：teams 里按 team 常量从小到大排，小的叫 a
func _team_name(team: int) -> String:
	match team:
		World.TEAM_ALLY:
			return "ally"
		World.TEAM_ENEMY:
			return "enemy"
	return "neutral"


func _on_feedback(payload) -> void:
	var kind := String(payload.get("kind", ""))
	_feedback.append({
		"t": GameClock.now,
		"kind": kind,
		"title": String(payload.get("title", "")),
		"source_id": String(payload.get("source_id", "")),
	})
	if kind == "ally_signal":
		var text := ""
		var lines: Array = payload.get("lines", [])
		if not lines.is_empty() and lines[0] is Dictionary:
			text = String(lines[0].get("text", ""))
		_signals.append({"t": GameClock.now, "text": text})


func _on_army_state(new_state, _old_state) -> void:
	var state_name := str(new_state)
	if _army_brain != null and is_instance_valid(_army_brain):
		state_name = String(_army_brain.STATE_NAMES.get(new_state, str(new_state)))
	_army.append({"t": GameClock.now, "state": state_name})


func _on_wave_state(id, state, at) -> void:
	var wave_id := String(id)
	var wave: Dictionary = _waves.get(wave_id, {})
	if wave.is_empty():
		wave = {
			"id": wave_id,
			"launch_at": -1.0,
			"warned_at": -1.0,
			"t_started": -1.0,
			"retreat_at": -1.0,
			"t_ended": -1.0,
			"end_state": "",
			"hero_level_at_start": 0,
			"hero_died": false,
			"hero_hp_min": -1.0,
			"ally_units_lost": 0,
			"ally_hall_hp_min": -1.0,
		}
		_waves[wave_id] = wave
		_wave_order.append(wave_id)
	var at_value: float = float(at)
	match String(state):
		"warned":
			wave["warned_at"] = at_value
		"active":
			wave["t_started"] = at_value
			if game != null and is_instance_valid(game) and game.hero != null and is_instance_valid(game.hero):
				wave["hero_level_at_start"] = int(game.hero.level)
				wave["hero_hp_min"] = 0.0 if game.hero.dead else _node_hp_ratio(game.hero)
			if _ally_hall != null and is_instance_valid(_ally_hall) and not _ally_hall.dead:
				wave["ally_hall_hp_min"] = _node_hp_ratio(_ally_hall)
		"retreating":
			wave["retreat_at"] = at_value
		"resolved", "canceled":
			wave["t_ended"] = at_value
			wave["end_state"] = String(state)
		# 别的状态名（scheduled、waiting）不记


func _on_level_ended(result) -> void:
	finish(String(result))


# ---------------------------------------------------------------------------
# V3 的玩法（钱、装备、技能卡、队友科技、分矿、剑圣、存档点）
# ---------------------------------------------------------------------------

## 钱包每变一次记一笔（V3-02）：多少游戏秒、变了多少、变完有多少
func _on_wallet_changed(gold: int, delta: int) -> void:
	if finished:
		return
	_economy.append({"t": GameClock.now, "delta": delta, "gold": gold})


## 每个采样看一次：存档点换了没有（V3-19B，每一波出发前换一次）、敌方剑圣是不是第一次出现在场上（V3-18）
func _tick_systems() -> void:
	if game == null or not is_instance_valid(game):
		return
	var wave_id := String(game.checkpoint_wave_id)
	if wave_id != "" and wave_id != _checkpoint_seen:
		_checkpoint_seen = wave_id
		_checkpoints.append({"t": GameClock.now, "wave_id": wave_id,
			"state_time": float(game.checkpoint_state.get("time", -1.0))})
	if float(_enemy_hero["first_seen_at"]) < 0.0:
		for unit in World.units:
			if not unit.dead and _is_enemy_hero(unit):
				_enemy_hero["first_seen_at"] = GameClock.now
				break


## 这个单位是不是敌方剑圣（不管死没死：阵亡那一刻也要认得出来）
func _is_enemy_hero(unit) -> bool:
	return is_instance_valid(unit) and unit.get("stats") != null and String(unit.stats.key) == ENEMY_HERO_KEY


## 终局时各系统的状态，都是系统自己的 snapshot()（存档功能用的那一份纯数据）：
## 钱包（收入按来源、花在自己和队友身上各多少）、物品栏和地上的装备、商店（开了哪几家、买了几次卖了几次）、
## 技能卡（拿了哪些、抽了几次、书）、队友科技（拿了哪些、还有几份没选）、分矿（状态、投了多少）
func _systems_snapshot() -> Dictionary:
	var out: Dictionary = {}
	if game == null or not is_instance_valid(game):
		return out
	if game.wallet != null and is_instance_valid(game.wallet):
		out["wallet"] = game.wallet.snapshot()
	if game.hero != null and is_instance_valid(game.hero) and game.hero.items != null and is_instance_valid(game.hero.items):
		out["inventory"] = Array(game.hero.items.slots)
	if game.item_loot != null and is_instance_valid(game.item_loot):
		out["loot"] = game.item_loot.snapshot()
	if game.shops != null and is_instance_valid(game.shops):
		out["shops"] = game.shops.snapshot()
	if game.skill_upgrades != null and is_instance_valid(game.skill_upgrades):
		out["cards"] = game.skill_upgrades.snapshot()
	if game.ally_techs != null and is_instance_valid(game.ally_techs):
		out["techs"] = game.ally_techs.snapshot()
	if game.expansions != null and is_instance_valid(game.expansions):
		out["expansion"] = game.expansions.snapshot()
	return out
