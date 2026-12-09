extends Node
## 分矿（V3-16）：清掉分矿营地（camp_type 是 mine）的守卫以后，玩家决定开不开；
## 队友出钱、出人、出时间：先攒钱（那段时间不出兵、不研究，08 的规矩），攒够在金矿旁边
## 盖一座大厅、派农民过去，建好以后再养 workers 个农民专门采这座矿。不花玩家的钱。
## 大厅被拆了等 reopen_seconds 秒能重开；分矿被拆不算输，胜负只看主基地。
## 开矿前列清楚三样（花费 / 出兵会慢多久 / 离敌方多近），都在 info_rows() 里。
## 分矿运转时每隔 account_seconds 对一次账（V3-17）：矿的余量少了多少就是采走的量，
## 按 player_share 分一份进玩家的钱包（钱包自己攒战报，不在这里刷屏）。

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
var _mine_amount := -1.0         # 上次对账时分矿金矿的余量；-1 = 还没有基准（大厅刚完工）
var _next_account_at := 0.0      # 下一次对账的时间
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


## 分矿的金矿（对账用，V3-17）。找法和半径都要和 faction_ai.gd 的 _tick_workers 一致
## （480.0），两边找的必须是同一座矿——农民采的就是这一座
func mine() -> Node:
	var hall_node := hall()
	if hall_node == null or not hall_node.is_constructed:
		return null
	return World.find_resource("gold", hall_node.center(), 480.0)


## 给波次导演问的"分矿大厅在哪"（V3-17，main.gd 注入）：只有运转中的大厅才算目标，
## 施工中的工地不算；没有返回 null
func target_hall() -> Node:
	return hall() if _status == "active" else null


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


## 存档（V3-19B）：状态、大厅（按占地格子记）、重开还剩几秒、这次多养的农民数、
## 下令前的农民数、对账的基准、下次对账还剩几秒、攒钱的花费。预约号不存：读档重新预约
func snapshot() -> Dictionary:
	var data := {"status": _status, "workers_before": _workers_before, "workers_used": _workers_used,
		"mine_amount": _mine_amount}
	if _hall != null and is_instance_valid(_hall):
		data["hall_cells"] = [(_hall.cells as Rect2i).position.x, (_hall.cells as Rect2i).position.y,
			(_hall.cells as Rect2i).size.x, (_hall.cells as Rect2i).size.y]
	if _status == "lost":
		data["reopen_in"] = maxf(0.0, _reopen_at - GameClock.now)
	if _status == "active":
		data["account_in"] = maxf(0.0, _next_account_at - GameClock.now)
	if _status == "saving":
		data["funding_cost"] = {"gold": int(_funding_cost.get("gold", 0)), "lumber": int(_funding_cost.get("lumber", 0))}
	return data


## 读档照着放回去。大厅按占地找回来；状态是 saving 时向势力 AI 重新预约（号是新的），
## active 时把大厅和农民数交给势力 AI。施工中的大厅不用管：建筑那一行放回来的是没建完的，
## 完工信号照常发，_on_building_completed 自己会把状态推进到 active
func restore(data: Dictionary) -> void:
	if data.is_empty() or game == null:
		return
	_status = String(data.get("status", _status))
	_workers_before = int(data.get("workers_before", 0))
	_workers_used = int(data.get("workers_used", 0))
	_mine_amount = float(data.get("mine_amount", -1.0))
	_hall = null
	if data.has("hall_cells"):
		_hall = _building_at(_saved_rect(data["hall_cells"]))
	if data.has("reopen_in"):
		_reopen_at = GameClock.now + float(data["reopen_in"])
	if data.has("account_in"):
		_next_account_at = GameClock.now + float(data["account_in"])
	if _status == "saving":
		_funding_cost = {"gold": int((data.get("funding_cost", {}) as Dictionary).get("gold", 0)),
			"lumber": int((data.get("funding_cost", {}) as Dictionary).get("lumber", 0))}
		_funding_id = -1
		if is_instance_valid(ally_ai) and ally_ai.has_method("request_funding"):
			_funding_id = ally_ai.request_funding({"gold": int(_funding_cost["gold"]),
				"lumber": int(_funding_cost["lumber"])}, "分矿大厅", _on_funded)
	if _status == "active" and _hall != null and is_instance_valid(ally_ai) \
			and ally_ai.has_method("set_expansion"):
		ally_ai.set_expansion(_hall, worker_count())


## 按占地格子找建筑（同一局没有两栋建筑占同一块地）
func _building_at(cells: Rect2i) -> Node:
	for b in World.buildings:
		if is_instance_valid(b) and not b.dead and b.cells == cells:
			return b
	return null


func _saved_rect(cells) -> Rect2i:
	return Rect2i(int(cells[0]), int(cells[1]), int(cells[2]), int(cells[3]))


func _physics_process(_delta: float) -> void:
	if _finished:
		return
	if _status == "active":
		_account_share()
	if _status == "lost" and GameClock.now >= _reopen_at:
		_status = "ready"
		EventBus.alert.emit("分矿可以重开", site_center())
		state_changed.emit()


## 分成对账（V3-17）：分矿金矿的余量比上次少了多少，就是这段时间采走的量，
## 按 队友的 income_mult × player_share 分成进玩家的钱包（钱包自己攒着合并发战报）。
## 矿采空了不再进账、不报错，分矿照常是个交付点。
## 为什么对矿的余量、不去听交付信号：World.resource_delivered 不带"从哪座矿来"，
## 加参数要改所有听它的地方；看余量不用动任何现有的代码
func _account_share() -> void:
	if GameClock.now < _next_account_at:
		return
	_next_account_at = GameClock.now + float(DataRegistry.const_value("expansion.account_seconds", 1.0))
	var mine_node := mine()
	# 矿采空以后余量是 0（或者矿已经被收走、找不到）：都按 0 算，最后一笔分成照样记
	var amount := float(mine_node.amount_left) if mine_node != null else 0.0
	var mined := _mine_amount - amount
	_mine_amount = amount
	if mined <= 0.0:
		return
	var income_mult := 1.0
	if game != null and is_instance_valid(game) and game.ally_player() != null:
		income_mult = float(game.ally_player().income_mult)
	var share := int(round(mined * income_mult * float(DataRegistry.const_value("expansion.player_share", 0.3))))
	if share > 0 and game.wallet != null and is_instance_valid(game.wallet):
		# 战报卡落在分矿大厅上（走到这里 _hall 一定有效：mine() 就是从它找出去的）
		game.wallet.add_expansion_share(share, _hall.center())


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


## 工地完工：状态变 active，把大厅和分矿农民的数目交给势力 AI，发战报。
## 对账的基准从这一刻起算（矿在这之前可能已经被别人采过）
func _on_building_completed(building: Node) -> void:
	if _finished or building == null or building != _hall:
		return
	_status = "active"
	_mine_amount = -1.0
	_next_account_at = 0.0
	var workers := worker_count()
	if is_instance_valid(ally_ai) and ally_ai.has_method("set_expansion"):
		ally_ai.set_expansion(building, workers)
	EventBus.battle_feedback.emit({
		"kind": "expansion_started",
		"title": "分矿开始运转",
		"source_id": _source_id(),
		"world_pos": building.center(),
		"lines": [
			{"audience": "ally", "label": "农民", "text": "%d 个农民去采分矿" % workers},
			{"audience": "hero", "label": "分成", "text": "这座矿采到的金子有三成归你"},
		],
	})
	state_changed.emit()


## 大厅被拆：状态变 lost，农民交还给主基地，过 reopen_seconds 能重开。
## 分矿被拆不算输，胜负只看主基地（main._check_end 不看这里）。
## 正有一波冲着分矿来时多说一句：剩下的敌人会转向主基地（没有就不说，免得讲假话）
func _on_building_died(building: Node, _killer: Node) -> void:
	if _finished or building == null or building != _hall:
		return
	_hall = null
	_status = "lost"
	_mine_amount = -1.0
	_reopen_at = GameClock.now + float(DataRegistry.const_value("expansion.reopen_seconds", 180.0))
	if is_instance_valid(ally_ai) and ally_ai.has_method("set_expansion"):
		ally_ai.set_expansion(null, 0)
		ally_ai.target_workers = maxi(_workers_before, int(ally_ai.target_workers) - _workers_used)
	var lines: Array = [{"audience": "ally", "label": "状态", "text": "%d 秒后可以重开" % roundi(float(DataRegistry.const_value("expansion.reopen_seconds", 180.0)))}]
	if _wave_is_targeting(building):
		lines.append({"audience": "ally", "label": "敌情", "text": "这一波剩下的敌人会转向主基地"})
	EventBus.battle_feedback.emit({
		"kind": "expansion_lost",
		"title": "分矿被拆了",
		"source_id": _source_id(),
		"world_pos": site_center(),
		"priority": 2,
		"lines": lines,
	})
	state_changed.emit()


## 波次导演里有没有正在路上、目标正是这座分矿的一波（V3-17）；导演不在就不用问
func _wave_is_targeting(hall: Node) -> bool:
	var controller = game.enemy_wave_controller() if game != null and is_instance_valid(game) else null
	return controller != null and is_instance_valid(controller) and controller.is_targeting(hall)


## 记队友交付的金子（估"出兵会慢多久"用），只留最近 30 秒的
func _on_resource_delivered(player: PlayerState, kind: String, amount: int) -> void:
	if _finished or game == null or kind != "gold":
		return
	if player != game.ally_player():
		return
	_income_log.append({"at": GameClock.now, "amount": amount})
	while not _income_log.is_empty() and GameClock.now - float(_income_log[0]["at"]) > 30.0:
		_income_log.pop_front()
