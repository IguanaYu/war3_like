extends RefCounted
## 关卡搭建：读 data/levels.json，把地图、两个基地、中立营地摆出来。
## PR2–PR6 这里是写死的开发地图；PR7 起开发地图就是 "standard" 这一关，数值一点没变，
## 所以双 AI 模拟的时间线不变。全部是静态函数，直接操作 World 和 PathGrid 两个 autoload。
## 地图只写友方这一侧（左下），敌方那一侧（右上）是它绕地图中心旋转 180 度的镜像。

const FactionAIScript := preload("res://scripts/ai/faction_ai.gd")
const ArmyBrainScript := preload("res://scripts/ai/army_brain.gd")
const ResourceScript := preload("res://scripts/buildings/resource_node.gd")
const EnemyWaveController := preload("res://scripts/ai/enemy_wave_controller.gd")

const DEFAULT_LEVEL := "standard"
const SIDE_FACTIONS := {"ally": "human", "enemy": "orc"}
const SIDE_TEAMS := {"ally": 0, "enemy": 1}      # World.TEAM_ALLY / World.TEAM_ENEMY


## 按 order 排好的关卡 key
static func level_keys() -> Array:
	return DataRegistry.level_keys()


## 摆出一关。返回 {"ally": {...}, "enemy": {...}, "camps": [...], "level": 关卡定义,
## "hero_spawn": 英雄出生点, "ally_blueprint_slots": 预留地, "round_seed": 本局种子}，
## 每个势力是 {"player": 势力, "hall": 主基地, "ai": 势力 AI, "army": 军队大脑}。
## round_seed 是本局随机种子（总览 3.1）：挑每波抽哪套兵种组合（10）用，返回值里原样带回
static func build_level(level_key: String, round_seed: int = 20261128) -> Dictionary:
	var level: Dictionary = DataRegistry.get_level(level_key)
	var map: Dictionary = DataRegistry.get_map(String(level.get("map", "")))
	var cells := Vector2i(int(map["cells"][0]), int(map["cells"][1]))
	var rect := Rect2(Vector2.ZERO, Vector2(cells.x, cells.y) * 32.0)
	World.reset()
	World.map_rect = rect
	# 关卡从第 0 秒开始计时：冷却、buff 的到期时间都是按 GameClock.now 算的
	GameClock.reset()
	PathGrid.setup(rect)
	var tree_lumber := float(DataRegistry.const_value("economy.tree_lumber", 40))
	# 中部的岩石和树：摆一份，再摆它旋转 180 度的镜像，保证双方对称。
	# 有的岩石互为镜像，转完会和自己重合，所以先去重再生成
	var rock_cells := {}
	for r in _rects(map.get("rocks", [])):
		rock_cells[r] = true
		rock_cells[_rotate_rect(r, cells)] = true
	for r in rock_cells:
		World.spawn_resource(ResourceScript.Kind.ROCK, r)
	var tree_cells := {}
	for c in _cells(map.get("middle_trees", [])):
		tree_cells[c] = true
		tree_cells[_rotate_cell(c, cells)] = true
	for c in tree_cells:
		World.spawn_resource(ResourceScript.Kind.LUMBER, Rect2i(c, Vector2i(1, 1)), tree_lumber)
	# 两个基地：友方照配置摆，敌方摆友方的镜像
	var ally_trees: Array[Vector2i] = _cells(map.get("ally_trees", []))
	var sides := {}
	var blueprint_slots: Array[Rect2i] = []   # 友军建筑的合法预留地（V2-03）
	var hybrid_cfg: Dictionary = {}          # 混合敌军（V3-11）：镜像基地摆完以后再处理
	for side in ["ally", "enemy"]:
		if side == "enemy" and level.has("enemy_layout"):
			var cfg = level["enemy_layout"]
			if String(cfg.get("mode", "")) == "hybrid_pve":
				hybrid_cfg = cfg
			else:
				var reason := validate_enemy_layout(cfg, sides["ally"]["hall"], blueprint_slots)
				if not reason.is_empty():
					World.reset()
					return {"error": "关卡 %s，敌军布局：%s" % [level_key, reason]}
				sides[side] = place_scripted_enemy(cfg, sides["ally"]["hall"], round_seed)
				continue
		var hall_cells := _rect(map["ally_hall"])
		var mine_cells := _rect(map["ally_mine"])
		var rally := _vec2(map["ally_rally"])
		var trees: Array[Vector2i] = ally_trees
		if side == "enemy":
			trees = []
			for c in ally_trees:
				trees.append(_rotate_cell(c, cells))
			hall_cells = _rotate_rect(hall_cells, cells)
			mine_cells = _rotate_rect(mine_cells, cells)
			rally = Vector2(rect.size.x, rect.size.y) - rally
		var options: Dictionary = level.get("sides", {}).get(side, {})
		sides[side] = place_base(SIDE_FACTIONS[side], SIDE_TEAMS[side], hall_cells, mine_cells, trees, rally,
			int(options.get("start_gold", 500)), int(options.get("start_lumber", 150)),
			float(options.get("income_mult", 1.0)), options.get("ai", {}), options.get("army", {}))
		if side == "ally":
			# 预留地在友军基地摆好之后校验：不合法的丢掉并报错，关卡照常可玩（V2-03）
			blueprint_slots = valid_blueprint_slots(level)
		elif not hybrid_cfg.is_empty():
			# 混合敌军（V3-11）：镜像基地已经摆好，校验通过再摆前哨、地堡和波次导演
			var reserve := int(options.get("ai", {}).get("reserve_food", 0))
			var reason := validate_enemy_layout(hybrid_cfg, sides["ally"]["hall"], blueprint_slots,
				sides[side]["hall"], reserve)
			if not reason.is_empty():
				World.reset()
				return {"error": "关卡 %s，敌军布局：%s" % [level_key, reason]}
			sides[side] = place_hybrid_enemy(hybrid_cfg, sides[side], sides["ally"]["hall"], round_seed)
	# 分矿的金矿：先校验再摆放（V3-03）。营地校验要在它之后：分矿营地的中心必须压在一座金矿上
	var mine_errors := validate_extra_gold_mines(level)
	if not mine_errors.is_empty():
		World.reset()
		return {"error": "关卡 %s，分矿金矿：%s" % [level_key, "、".join(mine_errors)]}
	place_extra_gold_mines(level)
	# 分矿大厅的地块（V3-16）：写了就要是合法的一块地，不合法的关卡搭不起来
	var expansion_errors := validate_expansion_site(level)
	if not expansion_errors.is_empty():
		World.reset()
		return {"error": "关卡 %s，分矿地块：%s" % [level_key, "、".join(expansion_errors)]}
	# 中立据点：先校验布局，再显式摆放（V3-03：只支持 explicit）
	var camp_errors := validate_camp_placements(level)
	if not camp_errors.is_empty():
		World.reset()
		return {"error": "、".join(camp_errors)}
	var camps: Array = place_camps(level)
	return {"ally": sides["ally"], "enemy": sides["enemy"], "camps": camps, "level": level,
		"hero_spawn": _vec2(map.get("hero_spawn", [0, 0])), "ally_blueprint_slots": blueprint_slots,
		"round_seed": round_seed}


## 路线的入口、路点附近这么宽以内，敌方 AI 不选工地（V3-11）
const KEEP_CLEAR_PX := {"entry": 48.0, "waypoint": 64.0}


## 混合敌军（V3-11）：镜像基地已经摆好（base 是 place_base 的返回），再摆前哨、地堡和波次导演。
## 金矿、树、农民、势力 AI、军队大脑都照常留在 base 里
static func place_hybrid_enemy(cfg: Dictionary, base: Dictionary, ally_hall: Node, round_seed: int = 20261128) -> Dictionary:
	var player: PlayerState = base["player"]
	var structures := {String(cfg["main_id"]): base["hall"]}
	for data: Dictionary in cfg["structures"]:
		structures[data["id"]] = World.spawn_building(data["key"], player, _rect(data["rect"]), 1.0)
	# 路线的入口和路点附近不给敌方 AI 选工地
	var keep: Array = []
	for route: Dictionary in cfg["routes"]:
		for point in route["entry"]:
			keep.append({"pos": _vec2(point), "radius": KEEP_CLEAR_PX["entry"]})
		for point in route["waypoints"]:
			keep.append({"pos": _vec2(point), "radius": KEEP_CLEAR_PX["waypoint"]})
	base["ai"].set_keep_clear(keep)
	var controller := EnemyWaveController.new()
	controller.name = "EnemyWaveController"
	controller.configure(player, structures, ally_hall, cfg, round_seed)
	World.add_level_node(controller)
	base["wave_controller"] = controller
	base["structures"] = structures
	return base


static func place_scripted_enemy(cfg: Dictionary, ally_hall: Node, round_seed: int = 20261128) -> Dictionary:
	var player := World.add_player(World.TEAM_ENEMY, "orc")
	var structures := {}
	for data: Dictionary in cfg["structures"]:
		structures[data["id"]] = World.spawn_building(data["key"], player, _rect(data["rect"]), 1.0)
	var controller := EnemyWaveController.new()
	controller.name = "EnemyWaveController"
	controller.configure(player, structures, ally_hall, cfg, round_seed)
	World.add_level_node(controller)
	return {"player": player, "hall": structures[cfg["main_id"]], "ai": null, "army": null,
		"wave_controller": controller, "structures": structures}


## 预检在友军和地形摆放之后、敌军出生之前运行。临时障碍在返回前还原。
## existing_hall 不为空 = 混合模式（V3-11）：主堡已由镜像基地摆好，structures 只列额外的建筑，
## reserve_food 是给波次导演留的人口
static func validate_enemy_layout(cfg, ally_hall: Node, blueprint_slots: Array = [], existing_hall: Node = null,
		reserve_food: int = 0) -> String:
	var hybrid := existing_hall != null
	if not cfg is Dictionary or String(cfg.get("mode", "")) != ("hybrid_pve" if hybrid else "scripted_pve"):
		return "未知 enemy_layout.mode"
	for field in ["structures", "garrisons", "routes", "waves"]:
		if not cfg.get(field) is Array or cfg[field].is_empty():
			return "缺少有效 %s" % field
	var rules = cfg.get("wave_rules")
	if not rules is Dictionary:
		return "缺少 wave_rules"
	for field in ["active_limit", "warn_seconds", "launch_grace_seconds", "attack_limit_seconds",
			"return_limit_seconds", "arrival_radius_px", "stuck_retry_seconds"]:
		if not _positive_number(rules.get(field)):
			return "非法 wave_rules.%s" % field
	if float(rules["active_limit"]) != floorf(float(rules["active_limit"])):
		return "active_limit 必须为整数"
	var footprints := {}
	var capacity := 0
	var halls := 0
	var main_id: String = String(cfg.get("main_id", ""))
	if hybrid:
		# 主堡那一本账：先核对，再把它的格子和人口记进来（V3-11）
		if not existing_hall.stats.is_main_hall:
			return "混合模式的主堡不是主基地"
		footprints[main_id] = existing_hall.cells
		capacity += existing_hall.stats.provides_food
		halls = 1
	var temp_tiles: Array[Rect2i] = []    # 校验期间要临时设成障碍的格子（混合模式的主堡本来就是障碍，不碰）
	for entry in cfg["structures"]:
		if not entry is Dictionary:
			return "非法建筑记录"
		var id := String(entry.get("id", ""))
		var stats: BuildingStats = DataRegistry.buildings.get(entry.get("key", ""))
		if id.is_empty() or footprints.has(id) or stats == null or stats.faction != "orc" or not _numeric_array(entry.get("rect"), 4):
			return "非法或重复的建筑 %s" % id
		if hybrid and stats.is_main_hall:
			return "混合模式的 structures 里不要再列主堡"
		var tile := _rect(entry["rect"])
		if tile.size != stats.size or not PathGrid.is_rect_free(tile):
			return "建筑 %s 的占地规格不符或有重叠" % id
		for other: Rect2i in footprints.values():
			if tile.intersects(other):
				return "建筑 %s 重叠" % id
		for slot: Rect2i in blueprint_slots:
			if tile.intersects(slot.grow(1)):
				return "建筑 %s 占用友军图纸地块" % id
		if stats.is_main_hall:
			halls += 1
			if id != main_id:
				return "主堡 ID 与 main_id 不一致：%s" % id
		footprints[id] = tile
		capacity += stats.provides_food
		temp_tiles.append(tile)
	if halls != 1:
		return "必须恰有一座主堡"
	for tile in temp_tiles:
		PathGrid.set_rect_solid(tile, true)
	var result := _validate_enemy_roster(cfg, footprints, capacity, ally_hall, reserve_food)
	for tile in temp_tiles:
		PathGrid.set_rect_solid(tile, false)
	return result


static func _validate_enemy_roster(cfg: Dictionary, footprints: Dictionary, capacity: int, ally_hall: Node,
		reserve_food: int = 0) -> String:
	# 主堡撤退点两种模式都查：它在主堡路线的入口群里，必须是空的（V3-11）。
	# V4-03 起按主堡的占地算，不再写死坐标
	if PathGrid.is_solid_at(EnemyWaveController.retreat_point(PathGrid.cells_to_rect(footprints[cfg["main_id"]]))):
		return "主堡撤退点被挡"
	var guard_food := 0
	var guard_cells := {}
	var guard_sources := {}
	for group in cfg["garrisons"]:
		if not group is Dictionary:
			return "非法驻军记录"
		var id := String(group.get("structure_id", ""))
		if not footprints.has(id) or guard_sources.has(id) or not group.get("slots") is Array:
			return "驻军来源非法或重复：%s" % id
		for key in ["acquire_px", "leash_px", "refill_seconds"]:
			if not _positive_number(group.get(key)):
				return "驻军 %s 的 %s 非法" % [id, key]
		var budget = group.get("refill_budget", -1)
		if not _nonnegative_integer(budget):
			return "驻军 %s 的补兵预算非法" % id
		guard_sources[id] = true
		for slot in group["slots"]:
			if not slot is Dictionary:
				return "驻军 %s 的守位非法" % id
			var unit := _enemy_unit(slot.get("key"))
			if unit == null or not _numeric_array(slot.get("pos"), 2):
				return "驻军 %s 的守卫数据非法" % id
			var cell := PathGrid.to_cell(_vec2(slot["pos"]))
			if PathGrid.is_solid(cell) or guard_cells.has(cell):
				return "驻军 %s 的守位重复或被挡" % id
			guard_cells[cell] = true
			guard_food += unit.food
	var routes := {}
	var route_sources := {}
	for route in cfg["routes"]:
		if not route is Dictionary:
			return "非法进攻路线记录"
		var id := String(route.get("id", ""))
		var source := String(route.get("source_id", ""))
		# 路线的来源可以是主堡（V3-10：前哨被拆以后，波次改从主堡出发）
		if id.is_empty() or routes.has(id) or not footprints.has(source) or route.get("target") != "ally_main":
			return "路线 %s 的 ID 或攻防来源非法" % id
		var entry = route.get("entry")
		var points = route.get("waypoints")
		if not entry is Array or entry.is_empty() or not points is Array or points.is_empty():
			return "路线 %s 缺入口或路点" % id
		for point in entry + points:
			if not _numeric_array(point, 2) or PathGrid.is_solid_at(_vec2(point)):
				return "路线 %s 有非法或被挡的路点" % id
		var entrance_cells := {}
		for point in entry:
			var start := _vec2(point)
			var cell := PathGrid.to_cell(start)
			if entrance_cells.has(cell) or not EnemyWaveController.strict_path(start, _vec2(points[0])):
				return "路线 %s 的入口重复或无法到达首路点" % id
			entrance_cells[cell] = true
		var last := _vec2(points.back())
		var goal: Vector2 = ally_hall.approach_point(last, 22.0)
		if not EnemyWaveController.strict_path(last, goal):
			return "路线 %s 无法到达友军大厅" % id
		for i in range(1, points.size()):
			if not EnemyWaveController.strict_path(_vec2(points[i - 1]), _vec2(points[i])):
				return "路线 %s 的第 %d 段无法通过" % [id, i]
		routes[id] = entry.size()
		route_sources[id] = source
	var ids := {}
	var latest := -1.0
	var max_wave_food := 0
	for wave in cfg["waves"]:
		if not wave is Dictionary:
			return "非法波次记录"
		var id := String(wave.get("id", ""))
		var route_id := String(wave.get("route_id", ""))
		if id.is_empty() or ids.has(id) or not routes.has(route_id) or not _positive_number(wave.get("launch_at")):
			return "波次 %s 的 ID、路线或时间非法" % id
		var when: float = float(wave["launch_at"])
		if when <= latest or when < float(cfg["wave_rules"]["warn_seconds"]):
			return "波次 %s 的时间顺序与预警非法" % id
		# 编成：要么直接给 units，要么给 variants（每一套都有自己的 units），两者必有其一
		var rosters: Array = []
		if wave.get("units") is Array and not (wave["units"] as Array).is_empty():
			rosters.append(wave["units"])
		elif wave.get("variants") is Array and not (wave["variants"] as Array).is_empty():
			for variant in wave["variants"]:
				if not variant is Dictionary or not variant.get("units") is Array or (variant["units"] as Array).is_empty():
					return "波次 %s 的方案缺编成" % id
				rosters.append(variant["units"])
		else:
			return "波次 %s 的 ID、路线、时间或成员非法" % id
		# 备用路线：必须存在，而且不能和本波路线从同一栋建筑出发
		var possible: Array[String] = [route_id]
		var fallback := String(wave.get("fallback_route_id", ""))
		if not fallback.is_empty():
			if not routes.has(fallback) or route_sources[fallback] == route_sources[route_id]:
				return "波次 %s 的备用路线非法" % id
			possible.append(fallback)
		# 标了大波的：守住之后的奖励要有、而且合法
		if bool(wave.get("big", false)):
			var reward = cfg["wave_rules"].get("clear_reward")
			if not reward is Dictionary or not _nonnegative_integer(reward.get("floor_level", 0)) \
					or int(reward.get("floor_level", 0)) < 1 or not _nonnegative_integer(reward.get("flat_xp", -1)):
				return "大波 %s 缺合法的 clear_reward" % id
		# 每一套编成分别查：成员合法，人数不超过它可能走的每条路线的入口数
		var wave_food := 0
		for roster in rosters:
			var count := 0
			var food := 0
			for members in roster:
				if not members is Dictionary:
					return "波次 %s 的成员非法" % id
				var stats := _enemy_unit(members.get("key"))
				var amount = members.get("count", 0)
				if stats == null or not _nonnegative_integer(amount) or int(amount) <= 0:
					return "波次 %s 的成员非法" % id
				count += int(amount)
				food += stats.food * int(amount)
			for name in possible:
				if count > int(routes[name]):
					return "波次 %s 超过同路入口容量" % id
			wave_food = maxi(wave_food, food)
		latest = when
		ids[id] = true
		# 人口按所有波、所有方案里最大的一套算
		max_wave_food = maxi(max_wave_food, wave_food)
	if reserve_food > 0:
		# 混合模式：敌方自己有经济、房子会跟着造，只要求给最大的一波留够人口（V3-11）
		if max_wave_food > reserve_food:
			return "reserve_food（%d）不够最大的一波（%d 人口）" % [reserve_food, max_wave_food]
		if guard_food > capacity:
			return "开局人口装不下驻军"
	elif guard_food + max_wave_food > capacity:
		return "驻军与最大波次超过开局人口"
	return ""


static func _numeric_array(value, expected_length: int) -> bool:
	if not value is Array or value.size() != expected_length:
		return false
	for n in value:
		if not (n is float or n is int) or not is_finite(float(n)):
			return false
	return true


static func _positive_number(value) -> bool:
	return (value is float or value is int) and is_finite(float(value)) and float(value) > 0.0


static func _nonnegative_integer(value) -> bool:
	return (value is float or value is int) and is_finite(float(value)) and float(value) >= 0.0 and float(value) == floorf(float(value))


static func _enemy_unit(key) -> UnitStats:
	var stats: UnitStats = DataRegistry.units.get(key)
	return stats if stats != null and stats.kind == "unit" and stats.faction == "orc" else null


## 校验友军建筑的预留地（V2-03）。返回错误列表，空 = 通过。
## 要在地图障碍和友军基地摆好之后调用：每块地要是 [x, y, 宽, 高] 的非负整数（宽高大于 0）、在地图内、
## 尺寸和蓝图建筑一致、不压障碍或已有建筑、彼此不相交（相交时只留先出现的那块）
static func validate_blueprint_slots(level: Dictionary) -> PackedStringArray:
	var checked: Dictionary = _check_blueprint_slots(level)
	var errors: PackedStringArray = checked["errors"]
	return errors


## 关卡里能用的预留地（V2-03）。有不合法的就报一条带关卡和序号的错，合法的照常返回，关卡照常可玩
static func valid_blueprint_slots(level: Dictionary) -> Array[Rect2i]:
	var checked: Dictionary = _check_blueprint_slots(level)
	var errors: PackedStringArray = checked["errors"]
	if not errors.is_empty():
		push_error("友军建筑预留地配置有误，不合法的地块已忽略：%s" % "；".join(errors))
	var valid: Array[Rect2i] = checked["valid"]
	return valid


static func _check_blueprint_slots(level: Dictionary) -> Dictionary:
	var errors := PackedStringArray()
	var valid: Array[Rect2i] = []
	var level_key := String(level.get("key", ""))
	var raw = level.get("ally_blueprint_slots", [])
	if not raw is Array:
		errors.append("关卡 %s：ally_blueprint_slots 必须是数组" % level_key)
		return {"errors": errors, "valid": valid}
	# 蓝图建筑的占地：目录里的蓝图建筑共用 building_common 的 size
	var need := Vector2i.ZERO
	for id: String in DataRegistry.blueprints:
		var stats: BuildingStats = DataRegistry.buildings.get(String(DataRegistry.blueprints[id].get("building_key", "")))
		if stats != null:
			need = stats.size
			break
	var bounds := Rect2i(Vector2i.ZERO, Vector2i(PathGrid.cols, PathGrid.rows))
	for i in raw.size():
		var slot = raw[i]
		var well_formed: bool = _numeric_array(slot, 4) and _nonnegative_integer(slot[0]) \
			and _nonnegative_integer(slot[1]) and _nonnegative_integer(slot[2]) and _nonnegative_integer(slot[3]) \
			and int(slot[2]) > 0 and int(slot[3]) > 0
		var problem := ""
		if not well_formed:
			problem = "必须是 [x, y, 宽, 高] 的非负整数，宽和高大于 0"
		else:
			var rect := Rect2i(int(slot[0]), int(slot[1]), int(slot[2]), int(slot[3]))
			if not bounds.encloses(rect):
				problem = "超出地图边界 %s" % rect
			elif need != Vector2i.ZERO and rect.size != need:
				problem = "尺寸必须是 %d×%d，实际 %d×%d" % [need.x, need.y, rect.size.x, rect.size.y]
			elif not PathGrid.is_rect_free(rect):
				problem = "压到了障碍或已有建筑 %s" % rect
			else:
				for other: Rect2i in valid:
					if rect.intersects(other):
						problem = "和前面的预留地相交 %s" % rect
						break
				if problem.is_empty():
					valid.append(rect)
		if not problem.is_empty():
			errors.append("关卡 %s：ally_blueprint_slots[%d] %s" % [level_key, i, problem])
	return {"errors": errors, "valid": valid}


## 校验分矿的金矿（V3-03）。extra_gold_mines 省略或空表示没有。返回错误列表，空 = 通过。
## 要在两边的基地和地形摆好之后调用：每一项要是 [x, y, 宽, 高] 的非负整数（宽高大于 0）、
## 在地图内、不压到任何东西（PathGrid.is_rect_free，压到建筑或岩石都会被发现）
static func validate_extra_gold_mines(level: Dictionary) -> PackedStringArray:
	var errors := PackedStringArray()
	var level_key := String(level.get("key", ""))
	var raw = level.get("extra_gold_mines", [])
	if not raw is Array:
		errors.append("关卡 %s：extra_gold_mines 必须是数组" % level_key)
		return errors
	var bounds := Rect2i(Vector2i.ZERO, Vector2i(PathGrid.cols, PathGrid.rows))
	for i in raw.size():
		var entry = raw[i]
		var problem := ""
		if not _numeric_array(entry, 4) or not _nonnegative_integer(entry[0]) or not _nonnegative_integer(entry[1]) \
				or not _nonnegative_integer(entry[2]) or not _nonnegative_integer(entry[3]) \
				or int(entry[2]) <= 0 or int(entry[3]) <= 0:
			problem = "必须是 [x, y, 宽, 高] 的非负整数，宽和高大于 0"
		else:
			var rect := _rect(entry)
			if not bounds.encloses(rect):
				problem = "超出地图边界 %s" % rect
			elif not PathGrid.is_rect_free(rect):
				problem = "压到了障碍或已有建筑 %s" % rect
		if not problem.is_empty():
			errors.append("关卡 %s：extra_gold_mines[%d] %s" % [level_key, i, problem])
	return errors


## 摆分矿的金矿（V3-03）：每一项一座金矿，储量用 economy.mine_gold。
## 只摆友军这一侧，不做镜像
static func place_extra_gold_mines(level: Dictionary) -> Array:
	var placed: Array = []
	var mine_gold := float(DataRegistry.constants.get("economy", {}).get("mine_gold", 6000))
	for entry in level.get("extra_gold_mines", []):
		placed.append(World.spawn_resource(ResourceScript.Kind.GOLD, _rect(entry), mine_gold))
	return placed


## 校验分矿大厅的地块（V3-16）。省略或空表示这一关没有分矿。返回错误列表，空 = 通过。
## 要是 [x, y, 宽, 高] 的非负整数（宽高大于 0）、在地图内
static func validate_expansion_site(level: Dictionary) -> PackedStringArray:
	var errors := PackedStringArray()
	var raw = level.get("expansion_site", [])
	if raw == null or (raw is Array and raw.is_empty()):
		return errors
	var level_key := String(level.get("key", ""))
	if not _numeric_array(raw, 4) or not _nonnegative_integer(raw[0]) or not _nonnegative_integer(raw[1]) \
			or not _nonnegative_integer(raw[2]) or not _nonnegative_integer(raw[3]) \
			or int(raw[2]) <= 0 or int(raw[3]) <= 0:
		errors.append("关卡 %s：expansion_site 必须是 [x, y, 宽, 高] 的非负整数，宽和高大于 0" % level_key)
		return errors
	var rect := _rect(raw)
	if not Rect2i(Vector2i.ZERO, Vector2i(PathGrid.cols, PathGrid.rows)).encloses(rect):
		errors.append("关卡 %s：expansion_site 超出地图边界 %s" % [level_key, rect])
	return errors


## 分矿营地的中心所在格，是否落在某一座金矿的格子里（V3-03）
static func _center_on_gold_mine(center: Vector2) -> bool:
	var cell := PathGrid.to_cell(center)
	for node in World.resource_nodes:
		if is_instance_valid(node) and node.kind == ResourceScript.Kind.GOLD \
				and (node.cells as Rect2i).has_point(cell):
			return true
	return false


## 校验关卡的营地布局（V2-05 引入，V3-03 起只有 explicit 一种）。返回错误列表，空 = 通过
static func validate_camp_placements(level: Dictionary) -> PackedStringArray:
	var errors := PackedStringArray()
	var level_key := String(level.get("key", ""))
	var layout: String = String(level.get("camp_layout", ""))
	if layout != "explicit":
		errors.append("关卡 %s：camp_layout 必须是 explicit，现在是 %s" % [level_key, layout])
		return errors
	var placements = level.get("camps", [])
	if not placements is Array:
		errors.append("关卡 %s：camps 必须是数组" % level_key)
		return errors
	var map: Dictionary = DataRegistry.maps.get(level.get("map", ""), {})
	var entry_origin := PathGrid.rect.get_center()
	if _numeric_array(map.get("hero_spawn"), 2):
		entry_origin = _vec2(map["hero_spawn"])
	var ids := {}
	for c in placements:
		if not c is Dictionary:
			errors.append("关卡 %s：营地记录必须是字典" % level_key)
			continue
		var id = c.get("id", "")
		if not id is String or id.is_empty():
			errors.append("关卡 %s：营地缺 id" % level_key)
			continue
		elif ids.has(id):
			errors.append("关卡 %s：营地 id 重复 %s" % [level_key, id])
		else:
			ids[id] = true
		var prefix := "关卡 %s 营地 %s：" % [level_key, id]
		var camp_key = c.get("key")
		if not camp_key is String or not DataRegistry.camps.has(camp_key):
			errors.append(prefix + "未知营地 key")
			continue
		var camp_def: Dictionary = DataRegistry.camps[camp_key]
		var camp_type := String(camp_def.get("type", ""))
		if camp_type != "normal" and camp_type != "hero_shop" and camp_type != "mercenary" \
				and camp_type != "lab" and camp_type != "mine":
			errors.append(prefix + "非法 type " + camp_type)
		var tier := String(camp_def.get("tier", ""))
		if tier != "light" and tier != "medium" and tier != "heavy":
			errors.append(prefix + "非法 tier " + tier)
		if not _numeric_array(c.get("pos"), 2):
			errors.append(prefix + "pos 必须为地图内可通行的坐标")
			continue
		if camp_type == "mine":
			# 分矿营地的中心要压在一座金矿上（金矿在 build_level 里先于营地摆放）
			if not _center_on_gold_mine(_vec2(c["pos"])):
				errors.append(prefix + "分矿营地的中心必须在一座金矿上")
				continue
		elif PathGrid.is_solid_at(_vec2(c["pos"])):
			errors.append(prefix + "pos 必须为地图内可通行的坐标")
			continue
		var reward = camp_def.get("reward", {})
		if not reward is Dictionary or not _nonnegative_integer(reward.get("field_supply", 0)) \
				or int(reward.get("field_supply", 0)) > 1:
			errors.append(prefix + "reward.field_supply 必须为 0 或 1")
		var problem := _validate_new_camp(camp_def, _vec2(c["pos"]), entry_origin)
		if not problem.is_empty():
			errors.append(prefix + problem)
	return errors


static func _validate_new_camp(camp: Dictionary, center: Vector2, entry_origin: Vector2) -> String:
	if not _positive_number(camp.get("radius")) or not _positive_number(camp.get("leash_radius")) \
			or float(camp["leash_radius"]) <= float(camp["radius"]):
		return "radius/leash_radius 非法"
	var radius := float(camp["radius"])
	var groups = camp.get("guards")
	var offsets = camp.get("guard_offsets")
	if not groups is Array or groups.is_empty() or not offsets is Array:
		return "缺少 guards 或 guard_offsets"
	var guard_stats: Array[UnitStats] = []
	for group in groups:
		if not group is Dictionary or not (group.get("key") is String):
			return "guards 记录非法"
		var stats: UnitStats = DataRegistry.units.get(group["key"])
		if stats == null or stats.kind != "creep" or not _nonnegative_integer(group.get("count")) \
				or int(group["count"]) == 0 or int(group["count"]) > offsets.size():
			return "guards 包含非法守卫或数量"
		for i in int(group["count"]):
			guard_stats.append(stats)
	if guard_stats.size() != offsets.size():
		return "guard_offsets 数量与守卫数量不一致"
	var direction := center.direction_to(entry_origin)
	if direction.is_zero_approx():
		direction = Vector2.LEFT
	var entry_cell := PathGrid.to_cell(center + direction * maxf(radius - 16.0, 0.0))
	var entry_point := PathGrid.cell_center(entry_cell)
	if PathGrid.is_solid(entry_cell) or entry_point.distance_to(center) > radius:
		return "入营格在障碍或营地圈外"
	var previous_slots: Array[Vector2] = []
	for i in offsets.size():
		if not _numeric_array(offsets[i], 2):
			return "guard_offsets[%d] 必须是有效坐标" % i
		var slot := center + _vec2(offsets[i])
		if PathGrid.is_solid_at(slot) or slot.distance_to(center) > radius:
			return "guard_offsets[%d] 在障碍或营地圈外" % i
		for j in previous_slots.size():
			if slot.distance_to(previous_slots[j]) < guard_stats[i].radius + guard_stats[j].radius + 1.0:
				return "guard_offsets[%d] 与 %d 太近" % [i, j]
		var path := PathGrid.find_path(entry_point, slot, false)
		if path.is_empty() or PathGrid.to_cell(path[-1]) != PathGrid.to_cell(slot):
			return "guard_offsets[%d] 从入营格不可到达" % i
		previous_slots.append(slot)
	var elite = camp.get("elite_action", {})
	if not elite is Dictionary:
		return "elite_action 必须是字典"
	if not elite.is_empty():
		if not guard_stats.any(func(stats: UnitStats) -> bool: return stats.key == elite.get("unit_key")):
			return "elite_action.unit_key 必须对应本营守卫"
		for field in ["first_after", "cooldown", "windup", "radius", "damage", "move_speed_mult", "slow_seconds"]:
			if not _positive_number(elite.get(field)):
				return "elite_action.%s 非法" % field
		if float(elite["move_speed_mult"]) > 1.0:
			return "elite_action.move_speed_mult 不能大于 1"
	return ""


## 摆放一关的营地（V3-03：只有 explicit，摆给出实例一次）
static func place_camps(level: Dictionary) -> Array:
	var camps: Array = []
	for c in level.get("camps", []):
		camps.append(World.spawn_camp(String(c["key"]), _vec2(c["pos"]), c))
	return camps


## 兼容旧测试的名字：开发地图就是 standard 这一关
static func build_dev_level() -> Dictionary:
	return build_level(DEFAULT_LEVEL)


## 摆一个基地：势力、主基地、金矿、树、开局的农民、势力 AI、军队大脑。
## ai_options / army_options 是关卡配置里的参数覆盖，加进场景树之后生效
static func place_base(faction: String, team: int, hall_cells: Rect2i, mine_cells: Rect2i, trees: Array,
		rally: Vector2, start_gold: int, start_lumber: int, income_mult: float,
		ai_options: Dictionary, army_options: Dictionary) -> Dictionary:
	var player := World.add_player(team, faction, start_gold, start_lumber)
	player.income_mult = income_mult
	var eco: Dictionary = DataRegistry.constants.get("economy", {})
	var hall := World.spawn_building(FactionAIScript.FACTIONS[faction]["hall"], player, hall_cells, 1.0)
	hall.rally_point = rally
	World.spawn_resource(ResourceScript.Kind.GOLD, mine_cells, float(eco.get("mine_gold", 6000)))
	for c in trees:
		World.spawn_resource(ResourceScript.Kind.LUMBER, Rect2i(c, Vector2i(1, 1)), float(eco.get("tree_lumber", 40)))
	# 开局的农民站在大厅朝金矿那一侧
	var mine_center := PathGrid.cells_to_rect(mine_cells).get_center()
	var born := hall.approach_point(mine_center, 30.0)
	var count := int(DataRegistry.const_value("ai.start_workers", 5))
	for i in count:
		World.spawn_worker(FactionAIScript.FACTIONS[faction]["worker"], player,
			born + Vector2((i - count / 2) * 28.0, (i % 2) * 28.0))
	var ai: FactionAIScript = FactionAIScript.new()
	ai.configure(faction)
	ai.player = player
	ai.hall = hall
	ai.rally_point = rally
	World.add_level_node(ai)
	ai.apply_overrides(ai_options)
	# 军队大脑：管已经造出来的部队（PR4）
	var brain: ArmyBrainScript = ArmyBrainScript.new()
	brain.configure(player, hall, rally)
	World.add_level_node(brain)
	brain.apply_overrides(army_options)
	return {"player": player, "hall": hall, "ai": ai, "army": brain}


## [[x, y], ...] -> [Vector2i, ...]
static func _cells(list) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for c in list:
		result.append(Vector2i(int(c[0]), int(c[1])))
	return result


## [[x, y, w, h], ...] -> [Rect2i, ...]
static func _rects(list) -> Array[Rect2i]:
	var result: Array[Rect2i] = []
	for r in list:
		result.append(_rect(r))
	return result


static func _rect(r) -> Rect2i:
	return Rect2i(int(r[0]), int(r[1]), int(r[2]), int(r[3]))


static func _vec2(v) -> Vector2:
	return Vector2(float(v[0]), float(v[1]))


## 格子坐标绕地图中心旋转 180 度
static func _rotate_cell(c: Vector2i, cells: Vector2i) -> Vector2i:
	return Vector2i(cells.x - 1 - c.x, cells.y - 1 - c.y)


static func _rotate_rect(r: Rect2i, cells: Vector2i) -> Rect2i:
	return Rect2i(Vector2i(cells.x - r.end.x, cells.y - r.end.y), r.size)
