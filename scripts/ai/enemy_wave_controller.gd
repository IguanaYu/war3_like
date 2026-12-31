extends Node
## 教学关兽族驻军与预定出击。防区补位和已离营的小队拥有独立的存活记录。
## 驻军会援护被打的本方建筑（V3-21），见 _on_building_damaged()；
## 驻军的兵自己挨打时也会还手（V4-01），波次里和电脑养的兵也一样（V4-04），见 _on_unit_damaged()。

signal wave_state_changed(wave_id: String, state: String, at_seconds: float)
signal garrison_refilled(source_id: String, unit_key: String, at_seconds: float)

## 主堡的撤退点离主堡占地边缘多远（V4-03 起按主堡算，见 retreat_point()）
const RETREAT_MARGIN := 96.0
const MIN_PROGRESS := 24.0

var _player: PlayerState
var _structures: Dictionary
var _ally_hall: Node
var _main_id: String
var _rules: Dictionary
var _round_seed: int = 20261128
var _main_retreat := Vector2.INF   # 主堡的撤退点：configure() 里按主堡的占地算一次，主堡没了也还留着
var _garrisons: Dictionary = {}
var _routes: Dictionary = {}
var _waves: Array[Dictionary] = []
var _lost_sources: Dictionary = {}
var _target_query: Callable = Callable()   # "分矿大厅在哪"的查询（main.gd 注入，V3-17）
var _target_hall: Node = null       # 查询最后一次给出的、活着的分矿大厅（大厅死了以后 is_targeting() 用）
var _peak_active := 0
var _closed := false
var _defending: Dictionary = {}     # 正在援护的守军：unit -> {"target": 攻击者, "center": 圈心, "home": 站岗点, "radius": 最多追多远, "phase": "chase" / "return"}


func configure(player: PlayerState, structures_by_id: Dictionary, ally_hall: Node, cfg: Dictionary,
		round_seed: int = 20261128) -> void:
	_player = player
	_structures = structures_by_id.duplicate()
	_ally_hall = ally_hall
	_main_id = cfg["main_id"]
	_main_retreat = retreat_point((_structures[_main_id] as Node2D).rect())
	_rules = cfg["wave_rules"].duplicate()
	_round_seed = round_seed
	for source_cfg: Dictionary in cfg["garrisons"]:
		var source_id: String = source_cfg["structure_id"]
		var source := source_cfg.duplicate(true)
		source["refilled"] = 0
		source["next_at"] = 0.0
		for slot: Dictionary in source["slots"]:
			slot["unit"] = _spawn_guard(slot["key"], _point(slot["pos"]), source)
			slot["ready_at"] = INF
		_garrisons[source_id] = source
	for route: Dictionary in cfg["routes"]:
		_routes[route["id"]] = route.duplicate(true)
	for data: Dictionary in cfg["waves"]:
		var wave := data.duplicate(true)
		# 每一波抽哪套兵种方案由本局种子定住（总览 3.1 的子种子）：同一局重放抽到的都一样
		if wave.has("variants"):
			var draw := RandomNumberGenerator.new()
			draw.seed = round_seed ^ ("waves:" + String(wave["id"])).hash()
			var variants: Array = wave["variants"]
			wave["units"] = variants[draw.randi_range(0, variants.size() - 1)]["units"].duplicate(true)
		wave["big"] = bool(data.get("big", false))
		wave["fallback_route_id"] = String(data.get("fallback_route_id", ""))
		wave["rerouted"] = false
		wave["target"] = "main"   # 冲哪儿去（V3-17）：预警那一刻定一次，之前都当 main
		wave["state"] = "scheduled"
		wave["warn_at"] = float(data["launch_at"]) - float(_rules["warn_seconds"])
		wave["departed_at"] = -1.0
		wave["departed_count"] = 0
		wave["retry_reason"] = ""
		wave["last_phase_at"] = 0.0
		wave["retry_at"] = 0.0
		wave["members"] = []
		_waves.append(wave)


func _ready() -> void:
	World.building_damaged.connect(_on_building_damaged)
	World.unit_damaged.connect(_on_unit_damaged)
	World.building_died.connect(_on_building_died)
	World.unit_died.connect(_on_unit_died)


## 注入"分矿大厅在哪"的查询（main.gd 在建好分矿系统以后调，V3-17）。
## 查询返回分矿大厅（没有 / 没开矿返回 null）；不注入时每一波都是打主基地
func set_target_query(query: Callable) -> void:
	_target_query = query


## 有没有正在路上、目标正是这座建筑的一波（expansions.gd 发"分矿被拆了"时问的）。
## 问的时候大厅已经死了（_alive 是假），所以这里不看它活不活：_target_hall 记的是查询最后一次
## 给出的活着的分矿大厅，对得上、又有活着的一波目标是分矿，就算。
## 成员改去主基地不在这里做：大厅一死查询就给 null，_advance_wave() 下一拍自己会改
func is_targeting(hall: Node) -> bool:
	if hall == null or hall != _target_hall:
		return false
	for wave in _waves:
		if wave["state"] == "active" and String(wave["target"]) == "expansion":
			return true
	return false


func _physics_process(_delta: float) -> void:
	_step(GameClock.now)


func _step(now: float) -> void:
	if _closed or not _alive(_ally_hall) or not _alive(_structures.get(_main_id)):
		shutdown()
		return
	for wave in _waves:
		if wave["state"] in ["active", "retreating"]:
			_advance_wave(wave, now)
	for wave in _waves:
		if wave["state"] not in ["scheduled", "warned", "waiting"]:
			continue
		var route: Dictionary = _routes[wave["route_id"]]
		var source_id: String = route["source_id"]
		if not _alive(_structures.get(source_id)):
			_handle_source_lost(source_id, now)
			continue
		if wave["state"] == "scheduled" and now >= float(wave["warn_at"]):
			_pick_target(wave)
			_set_wave_state(wave, "warned", now)
			var goal_name := "分矿" if String(wave["target"]) == "expansion" else "主基地"
			_publish_wave(wave, "wave_warning", "敌军即将从%s出击" % _structures[source_id].stats.name_cn,
				"%d 秒后进攻友军%s · %s" % [ceili(float(wave["launch_at"]) - now), goal_name, _formation_text(wave)])
			Audio.play("alert")
		if now < float(wave["launch_at"]):
			continue
		var deadline: float = float(wave["launch_at"]) + float(_rules["launch_grace_seconds"])
		if now < deadline and now < float(wave["retry_at"]):
			continue
		var reason := _launch(wave, route, now) if now <= deadline + 1.0 / 60.0 + 0.0001 else String(wave["retry_reason"])
		if reason.is_empty() and wave["state"] == "active":
			continue
		if reason.is_empty():
			reason = "已超过出击宽限"
		wave["retry_reason"] = reason
		if now >= deadline:
			_set_wave_state(wave, "canceled", now)
			_publish_wave(wave, "wave_canceled", "敌军本次出击取消", reason)
		else:
			wave["retry_at"] = now + 1.0
			if wave["state"] != "waiting":
				_set_wave_state(wave, "waiting", now)
				_publish_wave(wave, "wave_waiting", "敌军出击延后", reason)
	_refill_garrisons(now)
	_update_defenses()


func shutdown() -> void:
	_closed = true
	set_physics_process(false)
	_defending.clear()


func _set_wave_state(wave: Dictionary, state: String, now: float) -> void:
	wave["state"] = state
	wave["last_phase_at"] = now
	wave_state_changed.emit(wave["id"], state, now)


func _launch(wave: Dictionary, route: Dictionary, now: float) -> String:
	if _active_count() >= int(_rules["active_limit"]):
		return "上一波敌军仍在战场"
	var food := 0
	var keys: Array[String] = []
	for group: Dictionary in wave["units"]:
		var key: String = group["key"]
		food += DataRegistry.get_unit(key).food * int(group["count"])
		for unused in int(group["count"]):
			keys.append(key)
	if _player.food_used + food > _player.food_cap:
		return "敌军人口不足"
	var spots: Array[Vector2] = []
	var radii: Array[float] = []
	var first := _point(route["waypoints"][0])
	for index in keys.size():
		var radius: float = DataRegistry.get_unit(keys[index]).radius
		var spot := _find_spawn(_point(route["entry"][index]), 64.0, first, radius, spots, radii)
		if not spot.is_finite():
			return "出击路口被封锁"
		spots.append(spot)
		radii.append(radius)
	var members: Array = []
	for index in keys.size():
		var unit = World.spawn_unit(keys[index], _player, spots[index])
		unit.scripted = true
		members.append({"unit": unit, "entry": spots[index], "waypoint": 0, "probe_at": now, "probe_pos": unit.global_position,
			"return_at": -1.0, "return_goal": Vector2.INF, "fallback": false})
		if not unit.global_position.is_equal_approx(spots[index]):
			for member: Dictionary in members:
				_disband(member["unit"])
			return "出击路口临时被占"
		unit.issue_attack_move(first)
	wave["members"] = members
	wave["departed_at"] = now
	wave["departed_count"] = members.size()
	wave["retry_reason"] = ""
	_set_wave_state(wave, "active", now)
	_peak_active = maxi(_peak_active, _active_count())
	_publish_wave(wave, "wave_started", "%s敌军已出击" % _structures[route["source_id"]].stats.name_cn,
		_formation_text(wave))
	return ""


func _advance_wave(wave: Dictionary, now: float) -> void:
	var route: Dictionary = _routes[wave["route_id"]]
	var waypoints: Array = route["waypoints"]
	# 这一波冲哪儿去（V3-17）：预警那一刻定了打分矿的，分矿还活着就去打它；
	# 半路上被拆了就改回 main，还活着的成员调去主基地。
	# 走不走得到在 _pick_target() 里查过一次，不在这里每拍查（那要找一次路）
	var target_hall: Node = _ally_hall
	if String(wave["target"]) == "expansion":
		var hall = _query_hall()
		if hall == null:
			wave["target"] = "main"
			_redirect_members(wave, waypoints)
		else:
			target_hall = hall
	var attack_goal: Vector2 = target_hall.approach_point(_point(waypoints.back()), 22.0)
	if wave["state"] == "active" and now >= float(wave["departed_at"]) + float(_rules["attack_limit_seconds"]):
		_set_wave_state(wave, "retreating", now)
	var members: Array = wave["members"]
	for index in range(members.size() - 1, -1, -1):
		var member: Dictionary = members[index]
		var unit = member["unit"]
		if not _alive(unit):
			members.remove_at(index)
			continue
		if wave["state"] == "retreating" or float(member["return_at"]) >= 0.0:
			if _advance_retreat(member, route, now):
				members.remove_at(index)
			continue
		if unit.is_attacking():
			member["probe_at"] = now
			member["probe_pos"] = unit.global_position
			continue
		var step: int = int(member["waypoint"])
		var goal := _point(waypoints[step]) if step < waypoints.size() else attack_goal
		if step < waypoints.size() and unit.global_position.distance_to(goal) <= float(_rules["arrival_radius_px"]):
			step += 1
			member["waypoint"] = step
			goal = _point(waypoints[step]) if step < waypoints.size() else attack_goal
			unit.issue_attack_move(goal)
			member["probe_at"] = now
			member["probe_pos"] = unit.global_position
		if step >= waypoints.size() and unit.global_position.distance_to(target_hall.hit_point(unit.global_position)) <= unit.stats.attack_range_px:
			unit.issue_attack(target_hall)
			continue
		var probe_pos: Vector2 = member["probe_pos"]
		if unit.global_position.distance_to(probe_pos) >= MIN_PROGRESS:
			member["probe_at"] = now
			member["probe_pos"] = unit.global_position
			member["fallback"] = false
		elif now - float(member["probe_at"]) >= float(_rules["stuck_retry_seconds"]):
			if bool(member["fallback"]):
				_begin_retreat(member, _retreat_goal(route, member["entry"]), now)
				continue
			var alternative := _reachable_near(goal, unit.global_position, 64.0)
			if not alternative.is_finite() and strict_path(unit.global_position, attack_goal):
				member["waypoint"] = waypoints.size()
				alternative = attack_goal
			if not alternative.is_finite():
				_begin_retreat(member, _retreat_goal(route, member["entry"]), now)
				continue
			member["fallback"] = true
			member["probe_at"] = now
			unit.issue_attack_move(alternative)
		elif unit.is_idle() and not bool(member["fallback"]):
			unit.issue_attack_move(goal)
	if members.is_empty():
		# 全被打死（不是撤退离场）才算守住（V3-10）：守住大波的奖励由 main.gd 发
		if wave["state"] == "active":
			EventBus.wave_cleared.emit(wave["id"], bool(wave["big"]))
		_set_wave_state(wave, "resolved", now)


## 查询给出的分矿大厅（V3-17）：没注入、关卡没有分矿、没开矿或已经死了，都返回 null。
## 活着的那一个记在 _target_hall 里：它死了以后 is_targeting() 还认得出"就是这一座"
func _query_hall() -> Node:
	if not _target_query.is_valid() or _target_query.is_null():
		return null
	var hall = _target_query.call()
	if _alive(hall):
		_target_hall = hall
		return hall
	return null


## 每一波从 scheduled 变 warned 的那一刻定一次冲哪儿去（V3-17），以后不改：
## 查询给出活着的大厅、最后一个路点走得到它、并且按子种子抽中了 enemy_target_chance 才打分矿，否则 main。
## 没有分矿的关卡（教学关）和分矿没开的时候查询是 null，永远是 main，行为和现在一字不差。
## 子种子按波定（总览 3.1）：同一局重放结果一样
func _pick_target(wave: Dictionary) -> void:
	wave["target"] = "main"
	var chance := float(DataRegistry.const_value("expansion.enemy_target_chance", 0.5))
	if chance <= 0.0:
		return
	var hall = _query_hall()
	if hall == null:
		return
	# 最后一个路点走不到分矿大厅门口：当 main
	var last: Vector2 = _point(_routes[wave["route_id"]]["waypoints"].back())
	if not strict_path(last, hall.approach_point(last, 22.0)):
		return
	var draw := RandomNumberGenerator.new()
	draw.seed = _round_seed ^ ("target:" + String(wave["id"])).hash()
	if draw.randf() < chance:
		wave["target"] = "expansion"


## 半路分矿没了（或最后一个路点走不到它）：还活着、还没接到撤退令的成员，
## 各下一次攻击移动去主基地那边的目标
func _redirect_members(wave: Dictionary, waypoints: Array) -> void:
	var goal: Vector2 = _ally_hall.approach_point(_point(waypoints.back()), 22.0)
	for member: Dictionary in wave["members"]:
		var unit = member["unit"]
		if not _alive(unit) or wave["state"] == "retreating" or float(member["return_at"]) >= 0.0:
			continue
		unit.issue_attack_move(goal)


func _advance_retreat(member: Dictionary, route: Dictionary, now: float) -> bool:
	var goal := _retreat_goal(route, member["entry"])
	if float(member["return_at"]) < 0.0:
		_begin_retreat(member, goal, now)
	elif member["return_goal"] != goal:
		member["return_goal"] = goal
		member["unit"].issue_move(goal)
	var unit = member["unit"]
	if unit.global_position.distance_to(goal) <= float(_rules["arrival_radius_px"]) \
			or now - float(member["return_at"]) >= float(_rules["return_limit_seconds"]):
		_disband(unit)
		return true
	if unit.is_idle():
		unit.issue_move(goal)
	return false


func _begin_retreat(member: Dictionary, goal: Vector2, now: float) -> void:
	member["return_at"] = now
	member["return_goal"] = goal
	member["unit"].issue_move(goal)


func _retreat_goal(route: Dictionary, entry: Vector2) -> Vector2:
	return entry if _alive(_structures.get(route["source_id"])) else _main_retreat


func main_retreat_point() -> Vector2:
	return _main_retreat


## 主堡的撤退点（V4-03）：从主堡中心朝地图中心方向走出占地边缘，再多走 RETREAT_MARGIN。
## 地图放大以后主堡的位置变了，不再写死坐标；主堡在地图右上，算出来的点在它朝着战场的那一侧
static func retreat_point(footprint: Rect2) -> Vector2:
	var center := footprint.get_center()
	var nearest: Vector2 = World.map_rect.get_center().clamp(footprint.position, footprint.end)
	return nearest + center.direction_to(nearest) * RETREAT_MARGIN


func _disband(unit: Node) -> void:
	unit.dead = true
	unit.set_physics_process(false)
	World.unregister_unit(unit)
	unit.queue_free()


func _spawn_guard(key: String, pos: Vector2, source: Dictionary) -> Node:
	var unit = World.spawn_unit(key, _player, pos)
	unit.scripted = true
	unit.acquire_range = float(source["acquire_px"])
	unit.guard_leash = float(source["leash_px"])
	unit.guard_pos = unit.global_position
	return unit


func _on_unit_died(unit: Node, _killer) -> void:
	if unit.player != _player or _closed:
		return
	for source: Dictionary in _garrisons.values():
		for slot: Dictionary in source["slots"]:
			if slot["unit"] == unit:
				slot["unit"] = null
				slot["ready_at"] = GameClock.now + float(source["refill_seconds"])
				return


func _refill_garrisons(now: float) -> void:
	for source_id: String in _garrisons:
		var source: Dictionary = _garrisons[source_id]
		if not _alive(_structures.get(source_id)) or now < float(source["next_at"]) \
				or int(source["refilled"]) >= int(source["refill_budget"]):
			continue
		for slot: Dictionary in source["slots"]:
			if now < float(slot["ready_at"]):
				continue
			var stats: UnitStats = DataRegistry.get_unit(slot["key"])
			source["next_at"] = now + 1.0
			if _player.food_used + stats.food > _player.food_cap:
				continue
			var origin := _point(slot["pos"])
			var target := PathGrid.cell_center(PathGrid.nearest_free_cell(PathGrid.to_cell(origin), 2))
			var spot := _find_spawn(origin, 48.0, target, stats.radius, [], [])
			if not spot.is_finite():
				continue
			slot["unit"] = _spawn_guard(slot["key"], spot, source)
			slot["ready_at"] = INF
			source["refilled"] = int(source["refilled"]) + 1
			source["next_at"] = now + float(source["refill_seconds"])
			garrison_refilled.emit(source_id, slot["key"], now)
			break


func _on_building_died(building: Node, _killer) -> void:
	if building == _ally_hall or building == _structures.get(_main_id):
		shutdown()
		return
	for source_id: String in _structures:
		if building != _structures[source_id]:
			continue
		_handle_source_lost(source_id, GameClock.now)
		if _garrisons.has(source_id):
			var main_source: Dictionary = _garrisons.get(_main_id, {})
			for slot: Dictionary in _garrisons[source_id]["slots"]:
				var unit = slot["unit"]
				if _alive(unit):
					# 先划掉援护记录，不然下一拍会被"走回站岗点"盖掉撤退命令
					_defending.erase(unit)
					unit.acquire_range = float(main_source.get("acquire_px", unit.acquire_range))
					unit.guard_leash = float(main_source.get("leash_px", unit.guard_leash))
					unit.issue_move(_main_retreat)
		return


## 守军援护（V3-21）：兽族的建筑被敌对单位打掉血，援护半径里的驻军都去打攻击者。
## 驻军平时的索敌范围很小（前哨 128 像素），只认自己身边的敌人；不这样的话，
## 站在射程边上打建筑，守军就在旁边看着。已经在追一个还活着的攻击者的不打扰
func _on_building_damaged(building: Node, amount: float, source: Node) -> void:
	if _closed or amount <= 0.0 or not _alive(building) or building.player != _player:
		return
	if not _hostile_source(source):
		return
	var center: Vector2 = building.center()
	var radius := _call_px()
	if source.global_position.distance_to(center) > radius:
		return
	for source_id: String in _garrisons:
		_call_garrison(source_id, source, center, radius, radius)


## 兽族的战斗单位被敌对单位打掉血——普通攻击、暴风雪这类法术都算，一下打死也算——
## 离圈心一个援护半径以内（_call_px）的兽族战斗单位都去打攻击者，最多追到追击半径（_chase_px，比援护建筑的圈大得多）。
## 圈心：驻军是它的站岗点（V4-01：同一个据点的，加上旁边据点的）；不在驻军槽位上的普通兵——
## 波次里的兵、电脑养的兵——是它挨打时站的地方（V4-04，用户 2026-12-30 定的"敌方的战斗兵挨打也还手"）。
## 兵平时只认身边的敌人（前哨 128 像素）：英雄站在 230 像素外平 A、或者从 700 像素外
## 下暴风雪，不这样的话它们一步不动（暴风雪只打单位，走不到“建筑挨打”那条路）
func _on_unit_damaged(unit: Node, amount: float, source: Node) -> void:
	if _closed or amount <= 0.0 or not _hostile_source(source):
		return
	var chase := _chase_px()
	var center := _garrison_home_of(unit)
	if center == Vector2.INF:
		# 不是驻军：只管兽族自己的战斗兵（苦工不算），圈心换成它挨打时站的地方
		if not _is_fighter(unit):
			return
		center = unit.global_position
	if source.global_position.distance_to(center) > chase:
		return
	for source_id: String in _garrisons:
		_call_garrison(source_id, source, center, _call_px(), chase)
	_call_fighters(source, center, _call_px(), chase)


## 这个单位是哪个驻军槽位上的：返回它的站岗点；不是驻军、或者槽位的来源已经被拆了，返回 Vector2.INF。
## 查每个槽位之前先看死没死：被打一下就死的兵，发信号的时候还没死，调用方才走得通
func _garrison_home_of(unit: Node) -> Vector2:
	if not _alive(unit):
		return Vector2.INF
	for source: Dictionary in _garrisons.values():
		if _lost_sources.has(String(source["structure_id"])):
			continue
		for slot: Dictionary in source["slots"]:
			if slot["unit"] == unit:
				return _point(slot["pos"])
	return Vector2.INF


## 攻击者还活着、是敌对的
func _hostile_source(source: Node) -> bool:
	return _alive(source) and source.player != null and World.is_hostile(_player, source.player)


## 叫一个据点的驻军去打 attacker：离圈心 center 不超过 call_radius 的守军都去，
## 追的时候以 center 为心、最多追到 chase_radius（记在各自的记录里，_update_defenses 用）。
## 已经在追一个还活着的攻击者的不打扰
func _call_garrison(source_id: String, attacker: Node, center: Vector2, call_radius: float,
		chase_radius: float) -> void:
	if _lost_sources.has(source_id):
		return
	for slot: Dictionary in _garrisons[source_id]["slots"]:
		var unit = slot["unit"]
		if not _alive(unit) or unit.global_position.distance_to(center) > call_radius:
			continue
		if _defending.has(unit) and String(_defending[unit]["phase"]) == "chase" \
				and _alive(_defending[unit]["target"]):
			continue
		_defending[unit] = {"target": attacker, "center": center, "home": _point(slot["pos"]),
			"radius": chase_radius, "phase": "chase"}
		unit.issue_attack(attacker)


## 叫圈心附近的普通兵（不在驻军槽位上的兽族战斗兵：波次里的、电脑养的）去打 attacker（V4-04）。
## 正在赶路的（普通移动：撤退、回营、回集结点）不叫，和 unit.gd 里"走路时不理会攻击"是同一个规矩；
## 已经在追一个还活着的攻击者的不打扰。普通兵没有站岗点：记录里 home 是无穷远，
## 放弃以后不叫它回去（见 _update_defenses），波次导演、军队大脑原来的逻辑接着接管
func _call_fighters(attacker: Node, center: Vector2, call_radius: float, chase_radius: float) -> void:
	for unit in World.units:
		if not _is_fighter(unit) or unit.global_position.distance_to(center) > call_radius:
			continue
		if _defending.has(unit) and String(_defending[unit]["phase"]) == "chase" \
				and _alive(_defending[unit]["target"]):
			continue
		_defending[unit] = {"target": attacker, "center": center, "home": Vector2.INF,
			"radius": chase_radius, "phase": "chase"}
		unit.issue_attack(attacker)


## 普通兵：这个导演管的一方的战斗单位（苦工不算）、不在驻军槽位上、没有在赶路（普通移动）
func _is_fighter(unit) -> bool:
	return _alive(unit) and unit.player == _player and unit.stats != null and unit.stats.can_fight \
		and unit.state != unit.State.MOVE and _garrison_home_of(unit) == Vector2.INF


## 援护半径（像素）：建筑挨打时叫多大圈里的驻军、最多追多远，也是兵挨打时“叫谁”的范围。
## 用到的时候才读，调数值页面改了立刻生效
func _call_px() -> float:
	return float(DataRegistry.constants.get("garrison", {}).get("call_px", 420.0))


## 追击半径（像素，V4-01）：驻军的兵挨打时，最多追到离它的站岗点这么远。用到的时候才读
func _chase_px() -> float:
	return float(DataRegistry.constants.get("garrison", {}).get("chase_px", 800.0))


## 每一拍看一遍正在援护的守军。追的时候：攻击者没了、出了圈，或者守军自己出了圈、打完了，
## 就走回站岗点（打完以后单位会就地待命、把脚下当成新的站岗点，所以要把它叫回去）；
## 回的时候：到了家把站岗点对齐、划掉记录。
## 普通兵（V4-04，记录里 home 是无穷远）没有家可回：还在追的停下，划掉记录——
## 波次导演下一拍给它重新下攻击移动，电脑的兵交给军队大脑。手里的目标已经换了的只划掉记录
## （是别的逻辑接管了它，比如军队大脑的回防）
func _update_defenses() -> void:
	for unit in _defending.keys():
		if not _alive(unit):
			_defending.erase(unit)
			continue
		var record: Dictionary = _defending[unit]
		var home: Vector2 = record["home"]
		if String(record["phase"]) == "return":
			if not unit.is_moving():
				if unit.global_position.distance_to(home) <= 48.0:
					unit.guard_pos = home
				_defending.erase(unit)
			continue
		var attacker = record["target"]
		var center: Vector2 = record["center"]
		# 追多远记在各自的记录里：援护建筑是援护半径，兵挨打是追击半径
		var radius: float = float(record.get("radius", _call_px()))
		var give_up := not _alive(attacker) or attacker.player == null \
			or not World.is_hostile(_player, attacker.player)
		if not give_up:
			give_up = attacker.global_position.distance_to(center) > radius \
				or unit.global_position.distance_to(center) > radius \
				or unit.attack_target != attacker
		if not give_up:
			continue
		if home.is_finite():
			record["phase"] = "return"
			unit.issue_move(home)
		else:
			if unit.attack_target == attacker:
				unit.stop()
			_defending.erase(unit)


## 来源被拆（V3-10）：还没出发的波改走备用路线（改道，不取消），已经在路上的不动；
## 没有备用路线的才照旧取消。来源第一次丢的时候发一张卡：有改道的发 wave_rerouted，
## 只有取消的（或这栋建筑只有驻军）发原来的 wave_canceled；三种都不是不发卡
func _handle_source_lost(source_id: String, now: float) -> void:
	if _lost_sources.has(source_id):
		return
	_lost_sources[source_id] = now
	var rerouted := 0
	var canceled := 0
	var in_field := false
	var new_source := ""
	for wave in _waves:
		if _routes[wave["route_id"]]["source_id"] != source_id:
			continue
		if wave["state"] in ["active", "retreating"]:
			in_field = true
		elif wave["state"] in ["scheduled", "warned", "waiting"]:
			var fallback: String = wave["fallback_route_id"]
			if _routes.has(fallback) and _alive(_structures.get(_routes[fallback]["source_id"])):
				wave["route_id"] = fallback
				wave["rerouted"] = true
				if new_source.is_empty():
					new_source = _structures[_routes[fallback]["source_id"]].stats.name_cn
				# 预警中或延后的改回 scheduled：下一帧过了预警时间就用新来源再报一次
				if wave["state"] in ["warned", "waiting"]:
					_set_wave_state(wave, "scheduled", now)
				rerouted += 1
			else:
				wave["retry_reason"] = "出发的建筑已摧毁"
				_set_wave_state(wave, "canceled", now)
				canceled += 1
	if rerouted == 0 and canceled == 0 and not _garrisons.has(source_id):
		return
	var building = _structures.get(source_id)
	if not is_instance_valid(building):
		return
	var suffix := "。已出发的部队仍在战场" if in_field else ""
	if rerouted > 0:
		_publish("wave_rerouted", "%s已摧毁" % building.stats.name_cn, "enemy_site:" + source_id,
			building.center(), "以后的 %d 波改从%s出发，路上更久%s" % [rerouted, new_source, suffix])
	elif canceled > 0:
		_publish("wave_canceled", "%s已摧毁" % building.stats.name_cn, "enemy_site:" + source_id,
			building.center(), "取消 %d 波后续出击%s" % [canceled, suffix])
	else:
		_publish("wave_canceled", "%s已摧毁" % building.stats.name_cn, "enemy_site:" + source_id,
			building.center(), "这里的驻军已撤往主堡")


func _find_spawn(origin: Vector2, distance: float, goal: Vector2, radius: float,
		reserved: Array[Vector2], reserved_radii: Array[float]) -> Vector2:
	for candidate in _nearby_cells(origin, distance):
		if not strict_path(candidate, goal):
			continue
		var blocked := false
		for index in reserved.size():
			if reserved[index].distance_to(candidate) < radius + reserved_radii[index] + 1.0:
				blocked = true
				break
		if blocked:
			continue
		for unit in UnitGrid.query(candidate, radius * 3.0 + 4.0):
			if _alive(unit) and unit.global_position.distance_to(candidate) < radius + unit.stats.radius + 1.0:
				blocked = true
				break
		if not blocked:
			return candidate
	return Vector2.INF


func _reachable_near(goal: Vector2, from: Vector2, distance: float) -> Vector2:
	for candidate in _nearby_cells(goal, distance):
		if strict_path(from, candidate):
			return candidate
	return Vector2.INF


func _nearby_cells(origin: Vector2, max_dist: float) -> Array[Vector2]:
	var center := PathGrid.to_cell(origin)
	var radius := ceili(max_dist / float(PathGrid.CELL))
	var points: Array[Vector2] = []
	for x in range(center.x - radius, center.x + radius + 1):
		for y in range(center.y - radius, center.y + radius + 1):
			var cell := Vector2i(x, y)
			var point := PathGrid.cell_center(cell)
			if not PathGrid.is_solid(cell) and point.distance_to(origin) <= max_dist:
				points.append(point)
	points.sort_custom(func(a: Vector2, b: Vector2) -> bool:
		var d := a.distance_squared_to(origin)
		var other := b.distance_squared_to(origin)
		return d < other if not is_equal_approx(d, other) else (a.y < b.y if a.x == b.x else a.x < b.x))
	return points


static func strict_path(from: Vector2, to: Vector2) -> bool:
	if not from.is_finite() or not to.is_finite() or PathGrid.is_solid_at(from) or PathGrid.is_solid_at(to):
		return false
	var path: PackedVector2Array = PathGrid.find_path(from, to, false)
	return not path.is_empty() and PathGrid.to_cell(path[-1]) == PathGrid.to_cell(to)


func _active_count() -> int:
	var active := 0
	for wave in _waves:
		if wave["state"] in ["active", "retreating"]:
			active += 1
	return active


func _formation_text(wave: Dictionary) -> String:
	var text: Array[String] = []
	for group: Dictionary in wave["units"]:
		text.append("%s ×%d" % [DataRegistry.get_unit(group["key"]).name_cn, group["count"]])
	return "、".join(text)


func _publish_wave(wave: Dictionary, kind: String, title: String, detail: String) -> void:
	var source = _structures.get(_routes[wave["route_id"]]["source_id"])
	if is_instance_valid(source):
		_publish(kind, title, "enemy_wave:" + String(wave["id"]), source.center(), detail)


func _publish(kind: String, title: String, id: String, pos: Vector2, detail: String) -> void:
	EventBus.battle_feedback.emit({"kind": kind, "title": title, "source_id": id, "world_pos": pos,
		"priority": 2, "focus_map": true, "lines": [{"audience": "enemy", "label": "敌军动向", "text": detail}]})


func snapshot() -> Dictionary:
	var waves := {}
	var launched := 0
	var canceled := 0
	var forecast := {}
	for wave in _waves:
		waves[wave["id"]] = {"state": wave["state"], "warn_at": wave["warn_at"], "launch_at": wave["launch_at"],
			"departed_at": wave["departed_at"], "departed_count": wave["departed_count"], "retry_reason": wave["retry_reason"],
			"last_phase_at": wave["last_phase_at"], "source_id": _routes[wave["route_id"]]["source_id"],
			"planned_count": _planned_count(wave), "big": wave["big"], "rerouted": wave["rerouted"],
			"target": wave["target"], "units": _units_brief(wave)}
		launched += 1 if float(wave["departed_at"]) >= 0.0 else 0
		canceled += 1 if wave["state"] == "canceled" else 0
		if not _closed and forecast.is_empty() and (wave["state"] in ["warned", "waiting"] \
				or (wave["state"] == "active" and GameClock.now - float(wave["departed_at"]) < 6.0)):
			forecast = _forecast(wave)
	# 平时也有预告（V3-10）：没有警报、延后或刚出发的，就预告最早的一波还没出发的
	if not _closed and forecast.is_empty():
		for wave in _waves:
			if wave["state"] == "scheduled":
				forecast = _forecast(wave)
				break
	var refills := {}
	for id: String in _garrisons:
		refills[id] = _garrisons[id]["refilled"]
	var alive := PackedStringArray()
	for id: String in _structures:
		if _alive(_structures[id]):
			alive.append(id)
	return {"scheduled_count": _waves.size(), "launched_count": launched, "canceled_count": canceled,
		"max_active_count": _peak_active, "guard_refills": refills, "waves": waves,
		"forecast": forecast, "alive_source_ids": alive, "lost_sources": _lost_sources.duplicate(),
		"clear_reward": _rules.get("clear_reward", {}).duplicate()}


## 存档（V3-19B）。上面那个 snapshot() 是给 HUD 和模拟看的只读视图；这份是要写进档的账：
## 每一波的状态、当前用的路线、换没换路线、目标、出发时刻，活着成员的出生号和走到第几个
## 路点（含撤退相关的时间和目的地）、丢了哪些来源、每个驻军槽位上是哪个单位（出生号，没有
## 就是 -1）、补兵的账、最大同时数，还有各座敌方建筑和友军主基地的占地（读档后按它把导演
## 手里已经空掉的引用指到新建筑上）。时刻都按"开局算起的游戏时钟读数"存
func save_state() -> Dictionary:
	var waves := []
	for wave in _waves:
		var members := []
		for member: Dictionary in wave["members"]:
			var unit = member["unit"]
			if not _alive(unit):
				continue
			var m := {"index": int(unit.spawn_index), "entry": [member["entry"].x, member["entry"].y],
				"waypoint": int(member["waypoint"]), "probe_at": float(member["probe_at"]),
				"probe_pos": [member["probe_pos"].x, member["probe_pos"].y],
				"return_at": float(member["return_at"]), "fallback": bool(member["fallback"])}
			var return_goal: Vector2 = member["return_goal"]
			if return_goal.is_finite():
				m["return_goal"] = [return_goal.x, return_goal.y]
			members.append(m)
		waves.append({"id": String(wave["id"]), "state": String(wave["state"]),
			"route_id": String(wave["route_id"]), "rerouted": bool(wave["rerouted"]),
			"target": String(wave["target"]), "launch_at": float(wave["launch_at"]),
			"warn_at": float(wave["warn_at"]), "departed_at": float(wave["departed_at"]),
			"departed_count": int(wave["departed_count"]), "retry_reason": String(wave["retry_reason"]),
			"last_phase_at": float(wave["last_phase_at"]), "retry_at": float(wave["retry_at"]),
			"members": members})
	var structures := {}
	for source_id in _structures:
		if _alive(_structures[source_id]):
			var cells: Rect2i = (_structures[source_id] as Node2D).get("cells")
			structures[String(source_id)] = [cells.position.x, cells.position.y, cells.size.x, cells.size.y]
	var garrisons := []
	for source_id: String in _garrisons:
		var source: Dictionary = _garrisons[source_id]
		var slots := []
		for slot: Dictionary in source["slots"]:
			var unit = slot["unit"]
			# ready_at 的 INF（没有在等的补兵）写成 -1：JSON 表达不了无穷大
			var ready_at: float = float(slot["ready_at"])
			slots.append({"index": int(unit.spawn_index) if _alive(unit) else -1,
				"ready_at": ready_at if is_finite(ready_at) else -1.0})
		garrisons.append({"source_id": source_id, "refilled": int(source["refilled"]),
			"next_at": float(source["next_at"]), "slots": slots})
	var data := {"waves": waves, "structures": structures, "garrisons": garrisons,
		"lost_sources": {}, "peak_active": _peak_active, "closed": _closed}
	for source_id in _lost_sources:
		data["lost_sources"][String(source_id)] = float(_lost_sources[source_id])
	if _alive(_ally_hall):
		var cells: Rect2i = (_ally_hall as Node2D).get("cells")
		data["ally_hall_cells"] = [cells.position.x, cells.position.y, cells.size.x, cells.size.y]
	if _alive(_target_hall):
		var cells: Rect2i = (_target_hall as Node2D).get("cells")
		data["target_hall_cells"] = [cells.position.x, cells.position.y, cells.size.x, cells.size.y]
	return data


## 读档照着放回去。三步：
## 1. 先把 _structures、_ally_hall、目标分矿大厅按占地指到读档后新的建筑——这些引用还指着
##    搭关卡时的旧建筑的话，_step() 第一拍就会把自己关掉；
## 2. 把驻军按出生号重新挂回槽位，索敌范围和追击距离按来源重设（单位是照单位那一行回来的，
##    手上的活已经丢了）；
## 3. 把波次的状态和成员接回去，在路上的成员重新下一次命令（没撤的朝它该去的路点攻击移动，
##    在撤的走回撤退点）。
## 打过 / 取消的波照存档放回去，configure() 摆出来的 scheduled 会被盖掉，不会再出发一遍
func restore(data: Dictionary) -> void:
	if data.is_empty() or _player == null:
		return
	for source_id in data.get("structures", {}):
		var building = _building_at((data["structures"][source_id] as Array))
		if building != null:
			_structures[String(source_id)] = building
	if data.has("ally_hall_cells"):
		_ally_hall = _building_at(data["ally_hall_cells"])
	_target_hall = null
	if data.has("target_hall_cells"):
		_target_hall = _building_at(data["target_hall_cells"])
	_peak_active = int(data.get("peak_active", 0))
	_closed = bool(data.get("closed", false))
	_lost_sources = {}
	for source_id in data.get("lost_sources", {}):
		_lost_sources[String(source_id)] = float(data["lost_sources"][source_id])
	for saved: Dictionary in data.get("garrisons", []):
		var source: Dictionary = _garrisons.get(String(saved.get("source_id", "")), {})
		if source.is_empty():
			continue
		source["refilled"] = int(saved.get("refilled", 0))
		source["next_at"] = float(saved.get("next_at", 0.0))
		var saved_slots: Array = saved.get("slots", [])
		for i in mini(saved_slots.size(), (source["slots"] as Array).size()):
			var slot: Dictionary = source["slots"][i]
			var saved_slot: Dictionary = saved_slots[i]
			var unit = World.unit_by_index(int(saved_slot.get("index", -1)))
			slot["unit"] = unit
			var saved_ready := float(saved_slot.get("ready_at", -1.0))
			slot["ready_at"] = INF if saved_ready < 0.0 else saved_ready
			if unit != null:
				# 照 _spawn_guard 的做法把驻军的账接上：归导演管、索敌和追击按来源。
				# 站岗点：就站在槽位附近的是原地；离得远的（V3-21：援护追出去、存档时还没回来）
				# 回槽位去，槽位被占就用旁边的空格（和补位一个找法）。以前是站在哪儿哪儿就是新的站岗点。
				# 回家的登记成"回"：单位走到以后会就地待命、把脚下当成站岗点，要由 _update_defenses()
				# 到家时把站岗点对齐槽位。来源已经丢了的照旧站在原地：它们奉命撤往主堡，不能被叫回废墟
				var home := _point(slot["pos"])
				if _lost_sources.has(String(saved.get("source_id", ""))) \
						or unit.global_position.distance_to(home) <= 48.0:
					home = unit.global_position
				else:
					unit.issue_move(PathGrid.cell_center(PathGrid.nearest_free_cell(PathGrid.to_cell(home), 2)))
					_defending[unit] = {"target": null, "center": home, "home": home, "phase": "return"}
				unit.scripted = true
				unit.acquire_range = float(source["acquire_px"])
				unit.guard_leash = float(source["leash_px"])
				unit.guard_pos = home
	for saved_wave: Dictionary in data.get("waves", []):
		var wave := _wave_by_id(String(saved_wave.get("id", "")))
		if wave.is_empty():
			continue
		wave["state"] = String(saved_wave.get("state", wave["state"]))
		wave["route_id"] = String(saved_wave.get("route_id", wave["route_id"]))
		wave["rerouted"] = bool(saved_wave.get("rerouted", false))
		wave["target"] = String(saved_wave.get("target", "main"))
		wave["departed_at"] = float(saved_wave.get("departed_at", -1.0))
		wave["departed_count"] = int(saved_wave.get("departed_count", 0))
		wave["retry_reason"] = String(saved_wave.get("retry_reason", ""))
		wave["last_phase_at"] = float(saved_wave.get("last_phase_at", 0.0))
		wave["retry_at"] = float(saved_wave.get("retry_at", 0.0))
		var route: Dictionary = _routes[wave["route_id"]]
		var waypoints: Array = route["waypoints"]
		var members := []
		for saved_member: Dictionary in saved_wave.get("members", []):
			var unit = World.unit_by_index(int(saved_member.get("index", -1)))
			if not _alive(unit):
				continue
			var member := {"unit": unit, "entry": _point(saved_member.get("entry", [0, 0])),
				"waypoint": int(saved_member.get("waypoint", 0)),
				"probe_at": float(saved_member.get("probe_at", 0.0)),
				"probe_pos": _point(saved_member.get("probe_pos", [0, 0])),
				"return_at": float(saved_member.get("return_at", -1.0)),
				"return_goal": Vector2.INF, "fallback": bool(saved_member.get("fallback", false))}
			if saved_member.has("return_goal"):
				member["return_goal"] = _point(saved_member["return_goal"])
			members.append(member)
			# 在路上的重新下一次命令：在撤的走回撤退点，没撤的朝该去的路点（或目标）攻击移动
			if wave["state"] == "retreating" or float(member["return_at"]) >= 0.0:
				var retreat_goal := _retreat_goal(route, member["entry"])
				member["return_goal"] = retreat_goal
				unit.issue_move(retreat_goal)
			else:
				var target_hall: Node = _ally_hall
				if String(wave["target"]) == "expansion":
					var hall = _query_hall()
					if hall != null:
						target_hall = hall
				var step := int(member["waypoint"])
				var goal: Vector2 = _point(waypoints[step]) if step < waypoints.size() \
					else target_hall.approach_point(_point(waypoints.back()), 22.0)
				unit.issue_attack_move(goal)
		wave["members"] = members


## 按波 ID 找导演账上的那一波；没有返回空字典
func _wave_by_id(wave_id: String) -> Dictionary:
	for wave in _waves:
		if String(wave["id"]) == wave_id:
			return wave
	return {}


## 按占地格子找建筑（同一局没有两栋建筑占同一块地）
func _building_at(cells) -> Node:
	if not (cells is Array) or (cells as Array).size() < 4:
		return null
	var rect := Rect2i(int(cells[0]), int(cells[1]), int(cells[2]), int(cells[3]))
	for b in World.buildings:
		if is_instance_valid(b) and not b.dead and b.cells == rect:
			return b
	return null


func _planned_count(wave: Dictionary) -> int:
	var count := 0
	for group: Dictionary in wave["units"]:
		count += int(group["count"])
	return count


## 预告和快照里的兵种清单：[{key, name, count}]，抽中的那一套
func _units_brief(wave: Dictionary) -> Array:
	var units: Array = []
	for item: Dictionary in wave["units"]:
		units.append({"key": item["key"], "name": DataRegistry.get_unit(item["key"]).name_cn, "count": item["count"]})
	return units


func _forecast(wave: Dictionary) -> Dictionary:
	var route: Dictionary = _routes[wave["route_id"]]
	var source = _structures.get(route["source_id"])
	if not _alive(_ally_hall) or not is_instance_valid(source):
		return {}
	# 这一波冲哪儿去（V3-17）：目标是分矿且活着就画到分矿，否则主基地
	var target_hall: Node = _ally_hall
	if String(wave["target"]) == "expansion":
		var hall = _query_hall()
		if hall != null:
			target_hall = hall
	var points := PackedVector2Array([source.center(), _point(route["entry"][0])])
	var destinations: Array[Vector2] = []
	for waypoint in route["waypoints"]:
		destinations.append(_point(waypoint))
	destinations.append(target_hall.approach_point(destinations[-1], 22.0))
	for destination in destinations:
		var path := PathGrid.find_path(points[-1], destination)
		if path.is_empty():
			points.append(destination)
		else:
			points.append_array(path)
	return {"wave_id": wave["id"], "source_id": route["source_id"], "source_name": source.stats.name_cn,
		"source_pos": source.center(), "target": String(wave["target"]), "target_pos": target_hall.center(),
		"route_points": points, "state": wave["state"], "launch_at": float(wave["launch_at"]),
		"seconds_left": maxf(0.0, float(wave["launch_at"]) - GameClock.now), "units": _units_brief(wave)}


func get_source_details(target: Node) -> Dictionary:
	for route: Dictionary in _routes.values():
		var source_id: String = route["source_id"]
		if target != _structures.get(source_id):
			continue
		var remaining := 0
		var next_at := INF
		for wave in _waves:
			if _routes[wave["route_id"]]["source_id"] == source_id and wave["state"] in ["scheduled", "warned", "waiting"]:
				remaining += 1
				next_at = minf(next_at, float(wave["launch_at"]))
		return {"remaining": remaining, "seconds_left": maxf(0.0, next_at - GameClock.now)}
	return {}


static func _alive(node) -> bool:
	return is_instance_valid(node) and not node.dead


static func _point(raw: Array) -> Vector2:
	return Vector2(float(raw[0]), float(raw[1]))

