extends Node
## 分矿（V3-16）：清掉分矿营地（camp_type 是 mine）的守卫以后，玩家决定开不开；
## 队友出钱、出人、出时间：先攒钱（那段时间不出兵、不研究，08 的规矩），攒够在金矿旁边
## 盖一座大厅、派农民过去，建好以后再养 workers 个农民专门采这座矿。不花玩家的钱。
## 大厅被拆了等 reopen_seconds 秒能重开；分矿被拆不算输，胜负只看主基地。
## 开矿前列清楚三样（花费 / 出兵会慢多久 / 离敌方多近），都在 info_rows() 里。

signal state_changed

var game: Node = null
var ally_ai: Node = null
var _site := Rect2i()            # 大厅的地块（关卡数据的 expansion_site）
var _status := "none"            # none / locked / ready / saving / building / active / lost
var _hall: Node = null           # 分矿大厅（工地也算，完工前是它）
var _reopen_at := 0.0            # 分矿丢了以后到什么时候能重开
var _funding_id := -1            # 攒钱预约号（saving 期间有效）
var _funding_cost := {}          # 下令那刻算出的花费（退钱、战报用）
var _workers_before := 0         # 下令前队友要养的农民数（分矿丢了以后减回去）
var _workers_used := 0           # 这次开矿给队友加的农民数
var _income_log: Array = []      # 队友最近交付的金子 [{at, amount}]，估"出兵会慢多久"用
var _finished := false


func configure(game_node: Node, ally_ai_node: Node) -> void:
	game = game_node
	ally_ai = ally_ai_node
	var level: Dictionary = game.level
	var raw: Array = level.get("expansion_site", [])
	if raw.is_empty():
		_status = "none"
	else:
		_site = Rect2i(int(raw[0]), int(raw[1]), int(raw[2]), int(raw[3]))
		if not PathGrid.is_rect_free(_site, 0):
			_status = "none"
			push_warning("expansions: 关卡 %s 的分矿地块被占了，这一局开不了矿" % String(level.get("key", "")))
		else:
			_status = "locked"
	EventBus.camp_capture_rewards.connect(_on_camp_capture_rewards)
	World.building_completed.connect(_on_building_completed)
	World.building_died.connect(_on_building_died)
	World.resource_delivered.connect(_on_resource_delivered)


func status() -> String:
	return _status


## 按钮和查看卡上的那句话；没有按钮的状态返回空串
func status_text() -> String:
	match _status:
		"ready":
			return "开矿"
		"saving":
			return "开矿中：等队友攒钱"
		"building":
			if _hall != null and is_instance_valid(_hall):
				return "开矿中：施工 %d%%" % int(_hall.progress * 100.0)
			return "开矿中"
		"active":
			return "分矿运转中（%d 个农民）" % worker_count()
		"lost":
			return "分矿被拆了，%d 秒后可以重开" % maxi(0, roundi(_reopen_at - GameClock.now))
	return ""


## 开矿前列清楚的三行（战报、查看卡都用）
func info_rows() -> Array:
	var cost := _cost()
	return [
		{"audience": "ally", "label": "花费", "text": "队友要花 %d 金 %d 木" % [int(cost["gold"]), int(cost["lumber"])]},
		{"audience": "ally", "label": "出兵", "text": "攒够以前出兵会慢：约 %d 秒" % _slowdown_seconds(int(cost["gold"]))},
		{"audience": "ally", "label": "位置", "text": _position_text()},
	]


func can_request() -> bool:
	return not _finished and _status == "ready" and is_instance_valid(ally_ai) \
		and PathGrid.is_rect_free(_site, 0)


## 玩家点了"开矿"：队友先加养农民的目标、登记攒钱预约，状态变 saving。只在 ready 时行
func request_build() -> bool:
	if not can_request():
		return false
	_funding_cost = _cost()
	_workers_before = int(ally_ai.target_workers)
	_workers_used = worker_count()
	ally_ai.target_workers = _workers_before + _workers_used
	_funding_id = ally_ai.request_funding(
		{"gold": int(_funding_cost["gold"]), "lumber": int(_funding_cost["lumber"])}, "分矿大厅", _on_funded)
	_status = "saving"
	EventBus.battle_feedback.emit({
		"kind": "expansion_requested",
		"title": "下令开矿",
		"source_id": _source_id(),
		"world_pos": site_center(),
		"lines": info_rows(),
	})
	state_changed.emit()
	return true


## 分矿大厅（下令以后是工地，完工后是建好的大厅）；没有返回 null
func hall() -> Node:
	if _hall != null and is_instance_valid(_hall) and not _hall.dead:
		return _hall
	return null


## 分矿专用的农民数（调数值页面改了马上按新数算）
func worker_count() -> int:
	return int(DataRegistry.const_value("expansion.workers", 5))


func finish_match() -> void:
	set_physics_process(false)
	_finished = true
	if EventBus.camp_capture_rewards.is_connected(_on_camp_capture_rewards):
		EventBus.camp_capture_rewards.disconnect(_on_camp_capture_rewards)
	if World.building_completed.is_connected(_on_building_completed):
		World.building_completed.disconnect(_on_building_completed)
	if World.building_died.is_connected(_on_building_died):
		World.building_died.disconnect(_on_building_died)
	if World.resource_delivered.is_connected(_on_resource_delivered):
		World.resource_delivered.disconnect(_on_resource_delivered)
	# 还没付清的攒钱预约撤掉；付清了的按正常流程走
	if _status == "saving" and _funding_id >= 0 and ally_ai != null \
			and is_instance_valid(ally_ai) and ally_ai.has_method("cancel_funding"):
		ally_ai.cancel_funding(_funding_id)
	state_changed.emit()


func _physics_process(_delta: float) -> void:
	if _finished or _status != "lost":
		return
	if GameClock.now >= _reopen_at:
		_status = "ready"
		EventBus.alert.emit("分矿可以重开", site_center())
		state_changed.emit()


# ---------------------------------------------------------------------------
# 内部
# ---------------------------------------------------------------------------

## 战报来源：关卡 key（同一关的重放对得上号，总览 3.4）
func _source_id() -> String:
	if not is_instance_valid(game):
		return "expansion"
	return "expansion:%s" % String(game.level.get("key", ""))


func site_center() -> Vector2:
	return PathGrid.cells_to_rect(_site).get_center()


## 大厅的造价（四舍五入）：建筑表里的价钱 × 已付清的开矿折扣卡（09，按效果类型乘）
## × 天赋"开矿便宜"（15 的 eco_6）。都在用的那刻读表，调数值不用专门重算
func _cost() -> Dictionary:
	var b := DataRegistry.get_building(String(DataRegistry.const_value("expansion.hall_key", "hu_town_hall")))
	var mult := 1.0
	if game != null and is_instance_valid(game) and game.ally_techs != null and is_instance_valid(game.ally_techs):
		mult *= game.ally_techs.expansion_cost_mult()
	if game != null and is_instance_valid(game) and game.has_talent("eco_6"):
		mult *= float(DataRegistry.get_talent_node("eco_6").get("effect", {}).get("mult", 1.0))
	return {"gold": roundi(float(b.gold) * mult), "lumber": roundi(float(b.lumber) * mult)}


## "出兵会慢" 的秒数：花费的金子 ÷ 队友最近 30 秒的每秒采金（resource_delivered 记的）；
## 还没有数（开局头 30 秒、或者这 30 秒里一次金子都没交付）就用表里的估计值
func _slowdown_seconds(gold_cost: int) -> int:
	var rate := 0.0
	if GameClock.now >= 30.0:
		var sum := 0
		for entry in _income_log:
			if GameClock.now - float(entry["at"]) <= 30.0:
				sum += int(entry["amount"])
		rate = float(sum) / 30.0
	if rate <= 0.0:
		rate = float(DataRegistry.const_value("expansion.income_estimate_gold_per_second", 8.0))
	return roundi(float(gold_cost) / rate)


## "位置"那行：离最近的敌方波次来源（关卡数据里驻军挂的那几座建筑）多少像素，
## 按兽族步兵的移动速度走过来约几秒；距离不到 expansion.near_px 算"近"，否则"中距离"
func _position_text() -> String:
	var center := site_center()
	var nearest: Node = null
	var best := INF
	if game != null and is_instance_valid(game):
		var structures: Dictionary = game.side("enemy").get("structures", {})
		for g in game.level.get("enemy_layout", {}).get("garrisons", []):
			var b = structures.get(String(g.get("structure_id", "")))
			if not is_instance_valid(b) or b.dead:
				continue
			var d: float = center.distance_to(b.center())
			if d < best:
				best = d
				nearest = b
	if nearest == null:
		return "附近没有敌方波次来源"
	var speed := 175.0
	var grunt := DataRegistry.get_unit("or_grunt")
	if grunt != null:
		speed = grunt.move_speed_px
	var near_px := float(DataRegistry.const_value("expansion.near_px", 600.0))
	var closeness := "近" if best < near_px else "中距离"
	return "离敌方%s %d 像素，走过来约 %d 秒（%s）" % [String(nearest.stats.name_cn), roundi(best),
		roundi(best / speed), closeness]


## 友军清掉分矿营地：变成可开，清营卡加一行、报一条提示
func _on_camp_capture_rewards(camp, lines: Array) -> void:
	if _finished or game == null or camp == null or not is_instance_valid(camp):
		return
	if String(camp.camp_type) != "mine" or camp.captured_by != game.ally_player():
		return
	if _status != "locked":
		return
	_status = "ready"
	lines.append({"audience": "ally", "label": "解锁", "text": "这里可以开矿了（点营地，再点开矿）"})
	EventBus.alert.emit("这里可以开矿了", camp.global_position)
	state_changed.emit()


## 队友攒够了：地块还空着就放下工地派人，状态变 building
func _on_funded() -> void:
	if _finished:
		return
	_funding_id = -1
	var building: Node = null
	if PathGrid.is_rect_free(_site, 0) and is_instance_valid(ally_ai) \
			and ally_ai.has_method("build_at_site"):
		building = ally_ai.build_at_site(
			String(DataRegistry.const_value("expansion.hall_key", "hu_town_hall")), _site)
	if building == null:
		# 地块被占了、或者派不出工人（都极少见）：钱退给队友，回到可开
		if is_instance_valid(ally_ai) and ally_ai.player != null:
			ally_ai.player.add_resource("gold", int(_funding_cost["gold"]))
			ally_ai.player.add_resource("lumber", int(_funding_cost["lumber"]))
		_status = "ready"
		EventBus.alert.emit("矿没开成，钱退给了队友", site_center())
		state_changed.emit()
		return
	_hall = building
	_status = "building"
	state_changed.emit()


## 工地完工：状态变 active，把大厅和分矿农民的数目交给势力 AI，发战报
func _on_building_completed(building: Node) -> void:
	if _finished or building == null or building != _hall:
		return
	_status = "active"
	var workers := worker_count()
	if is_instance_valid(ally_ai) and ally_ai.has_method("set_expansion"):
		ally_ai.set_expansion(building, workers)
	EventBus.battle_feedback.emit({
		"kind": "expansion_started",
		"title": "分矿开始运转",
		"source_id": _source_id(),
		"world_pos": building.center(),
		"lines": [{"audience": "ally", "label": "农民", "text": "%d 个农民去采分矿" % workers}],
	})
	state_changed.emit()


## 大厅被拆：状态变 lost，农民交还给主基地，过 reopen_seconds 能重开。
## 分矿被拆不算输，胜负只看主基地（main._check_end 不看这里）
func _on_building_died(building: Node, _killer: Node) -> void:
	if _finished or building == null or building != _hall:
		return
	_hall = null
	_status = "lost"
	_reopen_at = GameClock.now + float(DataRegistry.const_value("expansion.reopen_seconds", 180.0))
	if is_instance_valid(ally_ai) and ally_ai.has_method("set_expansion"):
		ally_ai.set_expansion(null, 0)
		ally_ai.target_workers = maxi(_workers_before, int(ally_ai.target_workers) - _workers_used)
	EventBus.battle_feedback.emit({
		"kind": "expansion_lost",
		"title": "分矿被拆了",
		"source_id": _source_id(),
		"world_pos": site_center(),
		"priority": 2,
		"lines": [{"audience": "ally", "label": "状态", "text": "%d 秒后可以重开" % roundi(float(DataRegistry.const_value("expansion.reopen_seconds", 180.0)))}],
	})
	state_changed.emit()


## 记队友交付的金子（估"出兵会慢多久"用），只留最近 30 秒的
func _on_resource_delivered(player: PlayerState, kind: String, amount: int) -> void:
	if _finished or game == null or kind != "gold":
		return
	if player != game.ally_player():
		return
	_income_log.append({"at": GameClock.now, "amount": amount})
	while not _income_log.is_empty() and GameClock.now - float(_income_log[0]["at"]) > 30.0:
		_income_log.pop_front()
