extends "res://tests/support/test_case.gd"
## V4-04 验收（敌人主要塞和多座前哨）——布局这一半。规格：docs/plans/v4/04_要塞和前哨.md。
## 用 LevelBuilder 搭真实关卡来查，不开主场景：三关都有主堡要塞（3 兵营、8 塔、9 地堡、16 个驻军）、
## 三座前哨（中、北、南，各配一座塔、一个地堡、4 个驻军，数据里标了 is_outpost，小地图上都画菱形）、四条路线（长度、
## 入口和路点都通、营地圈不压路）、每座前哨是一条波次路线的起点、拆了改走主堡、人口够最大的一波出发、
## 旧存档被拒。
## 挨打还手的用例在 test_fighters_retaliate.gd。存档目录指到测试目录，不碰玩家的真存档。

const LevelBuilder := preload("res://scripts/systems/level_builder.gd")
const LevelSaveScript := preload("res://scripts/systems/level_save.gd")
const MinimapScript := preload("res://scripts/ui/minimap.gd")

const MAP_SIZE := Vector2(5120, 3840)
const ROAD_GAP := 48.0            # 营地圈离敌军路线（圈边到路线）至少这么宽（V4-03 的规矩）
const MAIN_HALL := Rect2i(148, 44, 4, 4)
const MAIN_GUARDS := 16
const OUTPOST_GUARDS := 4
const KEEP_BARRACKS := ["keep_barracks_n", "keep_barracks_e", "keep_barracks_w"]
const KEEP_TOWERS := ["keep_tower_w", "keep_tower_e", "keep_tower_nw", "keep_tower_sw",
	"out_tower_w1", "out_tower_w2", "out_tower_sw1", "out_tower_s1"]
const KEEP_BURROWS := ["keep_burrow_n", "keep_burrow_ne", "out_burrow_w1", "out_burrow_w2",
	"out_burrow_sw1", "out_burrow_s1", "rear_burrow_w", "rear_burrow_m", "rear_burrow_e"]
## 前哨的 ID：占地、数据里的 key、名字、从它出发的路线、路线长度的范围
const OUTPOSTS := {
	"mid_post": {"rect": Rect2i(79, 59, 3, 3), "key": "or_v2_forward_post", "name": "中路前哨",
		"road": "mid_road", "length": [2000.0, 2600.0]},
	"north_post": {"rect": Rect2i(104, 24, 3, 3), "key": "or_v2_north_post", "name": "北路前哨",
		"road": "north_road", "length": [2500.0, 4200.0]},
	"south_post": {"rect": Rect2i(104, 96, 3, 3), "key": "or_v2_south_post", "name": "南路前哨",
		"road": "south_road", "length": [2500.0, 4200.0]},
}
## 每一波从哪座前哨出发（教学关的大波走中路，标准和 Boss 的大波直接从主堡出发）
const WAVE_ROADS := {
	"tutorial": {"w_0300": "mid_road", "w_0530": "north_road", "w_1000": "mid_road", "w_1300": "south_road", "w_1600": "mid_road"},
	"standard": {"w_0300": "mid_road", "w_0530": "north_road", "w_1000": "main_road", "w_1300": "south_road", "w_1600": "main_road"},
	"boss": {"w_0300": "mid_road", "w_0530": "north_road", "w_1000": "main_road", "w_1300": "south_road", "w_1600": "main_road"},
}
const TEST_DIR := "user://test_v4_04_save/"
const SAVE_LEVEL := "tutorial"


var _old_dir: String = ""
var _feedback: Array = []       # 搭关卡以后发出来的所有战报


func setup() -> void:
	World.reset()
	World.rng.seed = 404
	_old_dir = LevelSaveScript.dir
	LevelSaveScript.dir = TEST_DIR
	DirAccess.make_dir_recursive_absolute(TEST_DIR)
	LevelSaveScript.erase(SAVE_LEVEL)
	_feedback = []
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void:
		_feedback.append(payload))


func teardown() -> void:
	super.teardown()
	World.reset()
	LevelSaveScript.erase(SAVE_LEVEL)
	LevelSaveScript.dir = _old_dir


## 搭一关（种子定死）。搭不起来记一条失败，返回值里带着 error
func _build(level_key: String) -> Dictionary:
	World.reset()
	World.rng.seed = 20261128
	_feedback = []
	var bases: Dictionary = LevelBuilder.build_level(level_key, 20261128)
	ok(not bases.has("error"), "%s 搭起来了：%s" % [level_key, str(bases.get("error", ""))])
	return bases


func _segment_distance(point: Vector2, a: Vector2, b: Vector2) -> float:
	var axis := b - a
	var length_squared := maxf(axis.length_squared(), 0.0001)
	var t := clampf((point - a).dot(axis) / length_squared, 0.0, 1.0)
	return point.distance_to(a + axis * t)


## 敌军路线的每一段，两两一组：入口到首路点、路点到路点、末路点到友军大厅门口
func _road_segments(bases: Dictionary) -> Array[Vector2]:
	var road: Array[Vector2] = []
	var hall: Node2D = bases["ally"]["hall"]
	for route: Dictionary in (bases["level"] as Dictionary)["enemy_layout"]["routes"]:
		var points: Array[Vector2] = []
		for raw in route["waypoints"]:
			points.append(Vector2(float(raw[0]), float(raw[1])))
		var goal: Vector2 = hall.approach_point(points.back(), 22.0)
		for raw in route["entry"]:
			road.append(Vector2(float(raw[0]), float(raw[1])))
			road.append(points[0])
		for i in points.size():
			road.append(points[i])
			road.append(points[i + 1] if i + 1 < points.size() else goal)
	return road


func _alive_guards(controller: Node, source_id: String) -> int:
	var count := 0
	for slot: Dictionary in controller._garrisons[source_id]["slots"]:
		var u = slot["unit"]
		if u != null and is_instance_valid(u) and not u.dead:
			count += 1
	return count


# ---------------------------------------------------------------------------
# 主堡要塞
# ---------------------------------------------------------------------------

## 主堡：大厅在 [148,44]，三座兵营、八座了望塔、九个地堡都在它周围 640 像素以内（一座紧凑的堡垒），
## 塔能打、地堡各给 10 人口；三关一样
func test_main_keep_has_three_rings() -> void:
	for level_key in LevelBuilder.level_keys():
		var bases: Dictionary = _build(level_key)
		if bases.has("error"):
			continue
		var structures: Dictionary = bases["enemy"]["structures"]
		var main: Node2D = structures["orc_main"]
		eq(main.cells, MAIN_HALL, "%s：兽族主堡（大厅）的占地" % level_key)
		ok(main.stats.is_main_hall, "%s：它是主基地（胜负判定用）" % level_key)
		var center: Vector2 = main.center()
		for id in KEEP_BARRACKS:
			ok(structures.has(id), "%s：要塞里有兵营 %s" % [level_key, id])
			if structures.has(id):
				eq((structures[id] as Node).stats.key, "or_barracks", "%s：%s 是兵营" % [level_key, id])
				ok((structures[id] as Node2D).center().distance_to(center) <= 640.0, "%s：兵营 %s 在大厅周围 640 像素以内" % [level_key, id])
		for id in KEEP_TOWERS:
			ok(structures.has(id), "%s：要塞里有了望塔 %s" % [level_key, id])
			if structures.has(id):
				ok((structures[id] as Node).stats.is_tower, "%s：%s 是防御塔" % [level_key, id])
				ok((structures[id] as Node2D).center().distance_to(center) <= 640.0, "%s：塔 %s 在大厅周围 640 像素以内" % [level_key, id])
		for id in KEEP_BURROWS:
			ok(structures.has(id), "%s：要塞里有地堡 %s" % [level_key, id])
			if structures.has(id):
				eq((structures[id] as Node).stats.key, "or_orc_burrow", "%s：%s 是地堡" % [level_key, id])
				eq((structures[id] as Node).stats.provides_food, 10, "%s：%s 给 10 人口" % [level_key, id])
				ok((structures[id] as Node2D).center().distance_to(center) <= 640.0, "%s：地堡 %s 在大厅周围 640 像素以内" % [level_key, id])
		# 大厅门口（西南）是主堡路线的出口：从主堡路线的第一个入口走得到第一个路点（搭关卡时校验过，这里再核一遍）
		var main_road: Dictionary = bases["enemy"]["wave_controller"]._routes["main_road"]
		var first: Vector2 = Vector2(float(main_road["entry"][0][0]), float(main_road["entry"][0][1]))
		ok(first.distance_to(center) <= 240.0 and not PathGrid.is_solid_at(first),
			"%s：主堡路线的入口在大厅西南侧的空地上（离大厅中心 %.0f 像素）" % [level_key, first.distance_to(center)])


## 驻军的账：主堡 16 个（补位最多 6 个），每座前哨 4 个（补位最多 3 个），都是归导演管的兵；
## 混合关多一个伐木区的地堡（3 个）。主堡的兵站得比前哨的散（索敌 144、追击 176；前哨 128、144）
func test_garrison_counts() -> void:
	for level_key in LevelBuilder.level_keys():
		var bases: Dictionary = _build(level_key)
		if bases.has("error"):
			continue
		var controller: Node = bases["enemy"]["wave_controller"]
		var garrisons: Dictionary = controller._garrisons
		eq(garrisons.size(), 4 if level_key == "tutorial" else 5, "%s：主堡、三座前哨%s各有一组驻军" % [
			level_key, "" if level_key == "tutorial" else "、伐木区"])
		eq(_alive_guards(controller, "orc_main"), MAIN_GUARDS, "%s：主堡 %d 个驻军" % [level_key, MAIN_GUARDS])
		eq(int(garrisons["orc_main"]["refill_budget"]), 6, "%s：主堡最多补 6 个" % level_key)
		eq(float(garrisons["orc_main"]["acquire_px"]), 144.0, "%s：主堡驻军的索敌范围 144" % level_key)
		eq(float(garrisons["orc_main"]["leash_px"]), 176.0, "%s：主堡驻军的追击距离 176" % level_key)
		var total := MAIN_GUARDS
		for id: String in OUTPOSTS:
			ok(garrisons.has(id), "%s：%s 有驻军" % [level_key, id])
			if not garrisons.has(id):
				continue
			eq(_alive_guards(controller, id), OUTPOST_GUARDS, "%s：%s 有 %d 个驻军" % [level_key, id, OUTPOST_GUARDS])
			eq(int(garrisons[id]["refill_budget"]), 3, "%s：%s 最多补 3 个" % [level_key, id])
			eq(float(garrisons[id]["acquire_px"]), 128.0, "%s：%s 驻军的索敌范围 128" % [level_key, id])
			total += OUTPOST_GUARDS
		if level_key != "tutorial":
			eq(_alive_guards(controller, "lumber_burrow"), 3, "%s：伐木区的地堡有 3 个驻军" % level_key)
			total += 3
		var scripted := 0
		for u in World.units:
			if is_instance_valid(u) and not u.dead and u.player == bases["enemy"]["player"] and u.scripted:
				scripted += 1
		eq(scripted, total, "%s：归导演管的兵一共 %d 个" % [level_key, total])


## 要塞的驻军多了以后，开局的人口上限要够最大的一波直接出发（教学关 31、标准关 41、Boss 关 47），
## 不能等电脑自己造了地堡才出发；混合关还得给电脑留出 reserve_food
func test_food_is_enough_for_the_biggest_wave() -> void:
	for level_key in LevelBuilder.level_keys():
		var bases: Dictionary = _build(level_key)
		if bases.has("error"):
			continue
		var player: PlayerState = bases["enemy"]["player"]
		var biggest := 0
		for wave: Dictionary in (bases["enemy"]["wave_controller"] as Node)._waves:
			var food := 0
			for group: Dictionary in wave["units"]:
				food += DataRegistry.get_unit(String(group["key"])).food * int(group["count"])
			biggest = maxi(biggest, food)
		var free: int = player.food_cap - player.food_used
		ok(free >= biggest, "%s：开局空闲人口 %d，够最大的一波（%d）" % [level_key, free, biggest])
		if level_key != "tutorial":
			var reserve := int((bases["level"] as Dictionary)["sides"]["enemy"]["ai"].get("reserve_food", 0))
			ok(free >= reserve, "%s：开局空闲人口 %d，不少于给波次导演留的 %d" % [level_key, free, reserve])
		# 地堡：要塞 9 个 + 每座前哨 1 个，混合关多一个伐木区的
		eq(player.food_cap, 11 + 10 * (KEEP_BURROWS.size() + 3 + (0 if level_key == "tutorial" else 1)),
			"%s：人口上限 = 大厅 11 + 每个地堡 10" % level_key)


# ---------------------------------------------------------------------------
# 三座前哨
# ---------------------------------------------------------------------------

## 中路前哨在原位，北路在地图右上、南路在右下；数据里三座都标了 is_outpost、名字各不相同；
## 每座旁边 200 像素以内有一座塔和一个地堡；三座互相至少隔 1300 像素
func test_three_outposts() -> void:
	var flags := 0
	for key in DataRegistry.buildings:
		if bool(DataRegistry.buildings[key].is_outpost):
			flags += 1
	eq(flags, 3, "数据表里标了 is_outpost 的建筑正好三种（三座前哨）")
	for level_key in LevelBuilder.level_keys():
		var bases: Dictionary = _build(level_key)
		if bases.has("error"):
			continue
		var structures: Dictionary = bases["enemy"]["structures"]
		var centers := {}
		var names := []
		for id: String in OUTPOSTS:
			var wanted: Dictionary = OUTPOSTS[id]
			ok(structures.has(id), "%s：有 %s" % [level_key, id])
			if not structures.has(id):
				continue
			var post: Node2D = structures[id]
			eq(post.cells, wanted["rect"], "%s：%s 的占地" % [level_key, id])
			eq(post.stats.key, wanted["key"], "%s：%s 的数据 key" % [level_key, id])
			ok(post.stats.is_outpost, "%s：%s 标了 is_outpost" % [level_key, id])
			ok(not post.stats.is_tower and not post.stats.is_main_hall, "%s：%s 是一栋普通的建筑（不是塔、不是主基地）" % [level_key, id])
			names.append(String(post.stats.name_cn))
			centers[id] = post.center()
			var tower := false
			var burrow := false
			for other_id: String in structures:
				if other_id == id:
					continue
				var other: Node2D = structures[other_id]
				var d: float = other.center().distance_to(post.center())
				if other.stats.is_tower and d <= 200.0:
					tower = true
				if other.stats.key == "or_orc_burrow" and d <= 200.0:
					burrow = true
			ok(tower, "%s：%s 旁边 200 像素以内有一座了望塔" % [level_key, id])
			ok(burrow, "%s：%s 旁边 200 像素以内有一个地堡" % [level_key, id])
		eq(names.size(), 3, "%s：三座前哨" % level_key)
		var distinct := {}
		for name in names:
			distinct[name] = true
		eq(distinct.size(), 3, "%s：三座前哨的名字各不相同（%s）" % [level_key, "、".join(names)])
		if centers.size() == 3:
			var keys := centers.keys()
			for i in 3:
				for j in range(i + 1, 3):
					ok((centers[keys[i]] as Vector2).distance_to(centers[keys[j]]) >= 1300.0,
						"%s：%s 和 %s 至少隔 1300 像素" % [level_key, keys[i], keys[j]])


## 小地图上三座前哨都画菱形（波次的起点）：按数据里的 is_outpost 认，不按 key；塔、地堡、大厅不画，
## 倒掉的前哨也不画。菱形本身在 _draw() 里画（无头模式画不出来，看截图），这里查的是它用的那个判断
func test_minimap_marks_all_three_outposts() -> void:
	var minimap: Control = MinimapScript.new()
	for level_key in LevelBuilder.level_keys():
		var bases: Dictionary = _build(level_key)
		if bases.has("error"):
			continue
		var marked := 0
		for b in World.buildings:
			if not is_instance_valid(b) or b.dead or b.stats.is_marker:
				continue
			if minimap.outpost_marked(b):
				marked += 1
		eq(marked, 3, "%s：小地图上画菱形的建筑正好三座" % level_key)
		var structures: Dictionary = bases["enemy"]["structures"]
		for id: String in OUTPOSTS:
			if structures.has(id):
				ok(minimap.outpost_marked(structures[id]), "%s：%s 在小地图上画菱形" % [level_key, id])
		for other in ["mid_tower", "mid_burrow", "orc_main"]:
			if structures.has(other):
				ok(not minimap.outpost_marked(structures[other]), "%s：%s 不画菱形" % [level_key, other])
		var post: Node2D = structures["mid_post"]
		post.destroy(null)
		ok(not minimap.outpost_marked(post), "%s：倒掉的前哨不画菱形" % level_key)
	minimap.free()


# ---------------------------------------------------------------------------
# 路线
# ---------------------------------------------------------------------------

## 四条路线：中路原样（2000 到 2600），主堡至少 4500，北路和南路 2500 到 4200，主堡的最长；
## 入口和路点都在地图里、没有被挡；每座前哨是一条路线的起点，主堡是第四条的起点；营地圈不压路
func test_four_roads() -> void:
	for level_key in LevelBuilder.level_keys():
		var bases: Dictionary = _build(level_key)
		if bases.has("error"):
			continue
		var hall: Node2D = bases["ally"]["hall"]
		var routes: Array = (bases["level"] as Dictionary)["enemy_layout"]["routes"]
		eq(routes.size(), 4, "%s：四条路线" % level_key)
		var lengths := {}
		var sources := {}
		for route: Dictionary in routes:
			var route_id := String(route["id"])
			var points: Array[Vector2] = []
			for raw in route["waypoints"]:
				var point := Vector2(float(raw[0]), float(raw[1]))
				points.append(point)
				ok(World.map_rect.has_point(point) and not PathGrid.is_solid_at(point),
					"%s 路线 %s：路点 (%.0f, %.0f) 在地图里、没有被挡" % [level_key, route_id, point.x, point.y])
			var length := INF
			for raw in route["entry"]:
				var entry := Vector2(float(raw[0]), float(raw[1]))
				ok(World.map_rect.has_point(entry) and not PathGrid.is_solid_at(entry),
					"%s 路线 %s：入口 (%.0f, %.0f) 在地图里、没有被挡" % [level_key, route_id, entry.x, entry.y])
				length = minf(length, entry.distance_to(points[0]))
			for i in range(1, points.size()):
				length += points[i - 1].distance_to(points[i])
			length += points.back().distance_to(hall.approach_point(points.back(), 22.0))
			lengths[route_id] = length
			sources[route_id] = String(route["source_id"])
			eq(String(route["target"]), "ally_main", "%s：%s 打友军主基地" % [level_key, route_id])
		for id: String in OUTPOSTS:
			var wanted: Dictionary = OUTPOSTS[id]
			var road: String = wanted["road"]
			ok(lengths.has(road) and sources.get(road, "") == id, "%s：%s 从 %s 出发" % [level_key, road, id])
			if lengths.has(road):
				var length: float = lengths[road]
				ok(length >= float(wanted["length"][0]) and length <= float(wanted["length"][1]),
					"%s：%s 长约 %.0f 像素（%d 到 %d）" % [level_key, road, length, int(wanted["length"][0]), int(wanted["length"][1])])
		ok(lengths.has("main_road") and sources.get("main_road", "") == "orc_main", "%s：main_road 从主堡出发" % level_key)
		if lengths.has("main_road"):
			ok(float(lengths["main_road"]) >= 4500.0, "%s：从主堡出发的路线长约 %.0f 像素（至少 4500）" % [level_key, float(lengths["main_road"])])
			for road: String in lengths:
				ok(float(lengths["main_road"]) >= float(lengths[road]), "%s：主堡路线最远（%s %.0f，主堡 %.0f）" % [
					level_key, road, float(lengths[road]), float(lengths["main_road"])])
		# 营地圈离每一条路线的每一段至少 48 像素
		var road_segments := _road_segments(bases)
		for camp in World.camps:
			var pos: Vector2 = camp.global_position
			for i in range(0, road_segments.size(), 2):
				var gap: float = _segment_distance(pos, road_segments[i], road_segments[i + 1]) - camp.arena_radius
				ok(gap >= ROAD_GAP, "%s 营地 %s：圈边离路线只有 %.0f 像素（至少 %.0f）" % [
					level_key, camp.camp_instance_id, gap, ROAD_GAP])


# ---------------------------------------------------------------------------
# 波次从哪出发、拆了改走主堡
# ---------------------------------------------------------------------------

## 三关的五个波：3:00 从中路、5:30 从北路、13:00 从南路，大波教学关走中路、标准和 Boss 走主堡；
## 从前哨出发的波备用路线都是主堡，从主堡出发的没有备用
func test_waves_start_from_each_outpost() -> void:
	for level_key in LevelBuilder.level_keys():
		var bases: Dictionary = _build(level_key)
		if bases.has("error"):
			continue
		var controller: Node = bases["enemy"]["wave_controller"]
		var started := {}
		for id: String in OUTPOSTS:
			started[OUTPOSTS[id]["road"]] = 0
		started["main_road"] = 0
		for wave: Dictionary in controller._waves:
			var road := String(wave["route_id"])
			eq(road, WAVE_ROADS[level_key].get(wave["id"], "?"), "%s：%s 从 %s 出发" % [level_key, wave["id"], road])
			if started.has(road):
				started[road] += 1
			if road == "main_road":
				eq(String(wave.get("fallback_route_id", "")), "", "%s：从主堡出发的 %s 没有备用路线" % [level_key, wave["id"]])
			else:
				eq(String(wave.get("fallback_route_id", "")), "main_road", "%s：%s 的备用路线是主堡" % [level_key, wave["id"]])
		for road: String in started:
			if road == "main_road" and level_key == "tutorial":
				continue   # 教学关的大波走中路（拆了前哨才改走主堡）
			ok(int(started[road]) >= 1, "%s：%s 至少发起一波" % [level_key, road])


## 拆掉一座前哨：还没出发、本来从它出发的波改走主堡，发一张“已摧毁、改从大厅出发”的战报，
## 它的驻军撤往主堡；别的波不动。三座前哨、教学关和标准关都试
func test_a_destroyed_outpost_sends_its_waves_to_the_main_keep() -> void:
	for level_key in ["tutorial", "standard"]:
		for id: String in OUTPOSTS:
			World.reset()
			var bases: Dictionary = _build(level_key)
			if bases.has("error"):
				continue
			var controller: Node = bases["enemy"]["wave_controller"]
			var structures: Dictionary = bases["enemy"]["structures"]
			var post: Node2D = structures[id]
			var road: String = OUTPOSTS[id]["road"]
			var affected: Array[String] = []
			for wave: Dictionary in controller._waves:
				if String(wave["route_id"]) == road:
					affected.append(String(wave["id"]))
			ok(affected.size() >= 1, "%s：%s 至少发起一波" % [level_key, id])
			post.destroy(null)
			var rerouted := 0
			for wave: Dictionary in controller._waves:
				if affected.has(String(wave["id"])):
					eq(String(wave["route_id"]), "main_road", "%s：%s 拆了，%s 改走主堡路线" % [level_key, id, wave["id"]])
					eq(bool(wave["rerouted"]), true, "%s：%s 标了改道" % [level_key, wave["id"]])
					if bool(wave["rerouted"]):
						rerouted += 1
				else:
					eq(bool(wave["rerouted"]), false, "%s：不是从 %s 出发的 %s 没被动" % [level_key, id, wave["id"]])
			var cards := 0
			for payload: Dictionary in _feedback:
				if String(payload.get("kind", "")) != "wave_rerouted":
					continue
				cards += 1
				eq(String(payload.get("title", "")), "%s已摧毁" % OUTPOSTS[id]["name"], "%s：战报的标题写着是哪座前哨" % level_key)
				var text := ""
				for line: Dictionary in payload.get("lines", []):
					text += String(line.get("text", ""))
				ok(text.contains("改从大厅出发") and text.contains("%d 波" % rerouted),
					"%s：正文说 %d 波改从大厅出发（%s）" % [level_key, rerouted, text])
			eq(cards, 1, "%s：拆 %s 发了一张改道的战报" % [level_key, id])
			var retreat: Vector2 = controller.main_retreat_point()
			for slot: Dictionary in controller._garrisons[id]["slots"]:
				var u = slot["unit"]
				if u != null and is_instance_valid(u) and not u.dead:
					near(u.move_dest.distance_to(retreat), 0.0, 0.5, "%s：%s 的驻军撤往主堡" % [level_key, id])


# ---------------------------------------------------------------------------
# 旧存档
# ---------------------------------------------------------------------------

## 存档版本一直是 3 -> 4（V4-06 物品栏里多了药水的数量）-> 5（V4-08 雇佣兵随机库存）：
## 版本 2、3 的旧档都读不了，原因写明两边的版本
func test_old_saves_are_rejected() -> void:
	eq(int(DataRegistry.const_value("save.version", 1)), 5, "存档版本是 5")
	var path := TEST_DIR.path_join("war3_like_level_%s.json" % SAVE_LEVEL)
	for version in [2, 3]:
		var file := FileAccess.open(path, FileAccess.WRITE)
		file.store_string(JSON.stringify({"version": version, "level_key": SAVE_LEVEL, "state": {"time": 300.0}}))
		file.close()
		var data: Dictionary = LevelSaveScript.read(SAVE_LEVEL)
		eq(bool(data["ok"]), false, "版本 %d 的存档读不了" % version)
		eq(String(data["reason"]), "存档版本不符（档 %d，游戏 5）" % version, "版本 %d：原因写了两边的版本" % version)
		var summary: Dictionary = LevelSaveScript.summary(SAVE_LEVEL)
		eq(bool(summary["exists"]), false, "版本 %d：summary 说不能继续" % version)
