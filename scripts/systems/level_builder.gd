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
	# 中立营地：先校验布局，再显式摆放（V2-05：explicit / legacy_mirror）
	var camp_errors := validate_camp_placements(level)
	if not camp_errors.is_empty():
		World.reset()
		return {"error": "、".join(camp_errors)}
	var camps: Array = place_camps(level)
	return {"ally": sides["ally"], "enemy": sides["enemy"], "camps": camps, "level": level,
		"hero_spawn": _vec2(map.get("hero_spawn", [0, 0]))}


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
	var ids := {}
	for c in level.get("camps", []):
		var id := String(c.get("id", ""))
		if id == "":
			errors.append("关卡 %s：营地缺 id" % level_key)
		elif ids.has(id):
			errors.append("关卡 %s：营地 id 重复 %s" % [level_key, id])
		else:
			ids[id] = true
		var camp_def: Dictionary = DataRegistry.get_camp(String(c.get("key", "")))
		var tier := String(camp_def.get("tier", ""))
		if tier != "" and tier != "light" and tier != "medium" and tier != "heavy":
			errors.append("关卡 %s 营地 %s：非法 tier %s" % [level_key, id, tier])
		var radius := float(camp_def.get("radius", 0.0))
		var leash := float(camp_def.get("leash_radius", 0.0))
		if tier != "" and (radius <= 0.0 or leash <= radius):
			errors.append("关卡 %s 营地 %s：radius/leash_radius 非法" % [level_key, id])
		var pool: Array = c.get("blueprint_pool", [])
		if not pool.is_empty():
			if pool.size() != 6:
				errors.append("关卡 %s 营地 %s：blueprint_pool 必须是 6 项" % [level_key, id])
			var uniq := {}
			for pid in pool:
				if String(pid) == "" or uniq.has(pid):
					errors.append("关卡 %s 营地 %s：blueprint_pool 项重复或为空" % [level_key, id])
				uniq[pid] = true
	return errors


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
