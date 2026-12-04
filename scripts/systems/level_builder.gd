extends RefCounted
## 关卡搭建：读 data/levels.json，把地图、两个基地、中立营地摆出来。
## PR2–PR6 这里是写死的开发地图；PR7 起开发地图就是 "standard" 这一关，数值一点没变，
## 所以双 AI 模拟的时间线不变。全部是静态函数，直接操作 World 和 PathGrid 两个 autoload。
## 地图只写友方这一侧（左下），敌方那一侧（右上）是它绕地图中心旋转 180 度的镜像。

const FactionAIScript := preload("res://scripts/ai/faction_ai.gd")
const ArmyBrainScript := preload("res://scripts/ai/army_brain.gd")
const ResourceScript := preload("res://scripts/buildings/resource_node.gd")

const DEFAULT_LEVEL := "standard"
const SIDE_FACTIONS := {"ally": "human", "enemy": "orc"}
const SIDE_TEAMS := {"ally": 0, "enemy": 1}      # World.TEAM_ALLY / World.TEAM_ENEMY


## 按 order 排好的关卡 key
static func level_keys() -> Array:
	return DataRegistry.level_keys()


## 摆出一关。返回 {"ally": {...}, "enemy": {...}, "camps": [...], "level": 关卡定义, "hero_spawn": 英雄出生点}，
## 每个势力是 {"player": 势力, "hall": 主基地, "ai": 势力 AI, "army": 军队大脑}
static func build_level(level_key: String) -> Dictionary:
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
	for side in ["ally", "enemy"]:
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
	# 中立营地：先校验布局，再显式摆放（V2-05：explicit / legacy_mirror）
	var camp_errors := validate_camp_placements(level)
	if not camp_errors.is_empty():
		World.reset()
		return {"error": "、".join(camp_errors)}
	var camps: Array = place_camps(level)
	return {"ally": sides["ally"], "enemy": sides["enemy"], "camps": camps, "level": level,
		"hero_spawn": _vec2(map.get("hero_spawn", [0, 0])), "ally_blueprint_slots": blueprint_slots}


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


## 校验关卡的营地布局（V2-05）。返回错误列表，空 = 通过
static func validate_camp_placements(level: Dictionary) -> PackedStringArray:
	var errors := PackedStringArray()
	var level_key := String(level.get("key", ""))
	var layout: String = String(level.get("camp_layout", "legacy_mirror"))
	if layout != "explicit" and layout != "legacy_mirror":
		errors.append("关卡 %s：未知 camp_layout %s" % [level_key, layout])
		return errors
	if layout == "legacy_mirror":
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
		if not _numeric_array(c.get("pos"), 2) or PathGrid.is_solid_at(_vec2(c["pos"])):
			errors.append(prefix + "pos 必须为地图内可通行的坐标")
			continue
		var tier := String(camp_def.get("tier", ""))
		if tier != "" and tier != "light" and tier != "medium" and tier != "heavy":
			errors.append(prefix + "非法 tier " + tier)
		var pool = c.get("blueprint_pool", [])
		if not pool is Array or (not pool.is_empty() and pool.size() != 6):
			errors.append(prefix + "blueprint_pool 必须为空或包含 6 项")
		else:
			var unique := {}
			for option in pool:
				if not option is String or option.is_empty() or unique.has(option):
					errors.append(prefix + "blueprint_pool 项重复、为空或不是字符串")
				else:
					unique[option] = true
		var reward = camp_def.get("reward", {})
		if not reward is Dictionary or not _nonnegative_integer(reward.get("field_supply", 0)) \
				or int(reward.get("field_supply", 0)) > 1:
			errors.append(prefix + "reward.field_supply 必须为 0 或 1")
		if tier != "":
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


## 摆放一关的营地（V2-05）。explicit 只摆给出实例一次；legacy_mirror 摆一份 + 镜像
static func place_camps(level: Dictionary) -> Array:
	var camps: Array = []
	var layout: String = String(level.get("camp_layout", "legacy_mirror"))
	if layout == "explicit":
		for c in level.get("camps", []):
			camps.append(World.spawn_camp(String(c["key"]), _vec2(c["pos"]), c))
		return camps
	var rect: Rect2 = World.map_rect
	for c in level.get("camps", []):
		var pos := _vec2(c["pos"])
		camps.append(World.spawn_camp(String(c["key"]), pos))
		camps.append(World.spawn_camp(String(c["key"]), Vector2(rect.size.x, rect.size.y) - pos))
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
