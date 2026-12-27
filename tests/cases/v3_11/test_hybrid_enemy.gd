extends "res://tests/support/test_case.gd"
## V3-11 新时间轴（二）：标准关和 Boss 关的混合敌军。镜像基地 + 前哨 / 地堡 + 五波导演搭得起来、
## 坏数据被校验拦下（第 1 小块）；驻军和波次的兵归导演管、敌方军队只守不攻、势力 AI 给波次
## 留人口并避开路线（第 2 小块）；界面预告、调数值立刻生效（第 3 小块）。

const LevelBuilder := preload("res://scripts/systems/level_builder.gd")
const MAIN := preload("res://scenes/main.tscn")
## 起正式关卡的测试把存档指到别的文件，别写玩家的真存档
const SAVE_PATH := "user://test_hybrid_enemy_save.json"

## 主堡 4 名守军的守位（规格 2.2）：跑一段时间后还得在各自 leash（176 像素）以内
const MAIN_SLOTS := [Vector2(4720, 1424), Vector2(4720, 1488), Vector2(4784, 1584), Vector2(4848, 1584)]

var _feedback: Array = []            # 关卡期间发出来的所有战报
var _save_path: String = ""


func setup() -> void:
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	World.reset()
	World.rng.seed = 20261128
	_feedback = []
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void:
		_feedback.append(payload))
	_save_path = SaveData.file_path


func teardown() -> void:
	super.teardown()
	tree.paused = false
	Tuning.reset_all()
	DataRegistry.reload_all()
	World.reset()
	if SaveData.file_path != _save_path:
		SaveData.file_path = _save_path
		SaveData.load_data()


## 定种子搭一关（总览 3.1：本局种子决定每一波抽哪套方案）
func _build(key: String, seed_value: int = 20261128) -> Dictionary:
	World.reset()
	World.rng.seed = seed_value
	return LevelBuilder.build_level(key, seed_value)


func _cards(kind: String) -> Array:
	return _feedback.filter(func(payload: Dictionary) -> bool:
		return String(payload.get("kind")) == kind)


## 开一局正式关卡（种子定死）。level_key / round_seed_override 必须在 add_child 之前设
func _open_game(level_key: String, seed_value: int = 20261128) -> Node:
	SaveData.file_path = SAVE_PATH
	SaveData.reset()
	var game: Node = MAIN.instantiate()
	game.level_key = level_key
	game.round_seed_override = seed_value
	tree.root.add_child(game)
	await frames(3)
	return game


## 关掉正式关卡，把世界还原
func _close_game(game: Node) -> void:
	if game != null and is_instance_valid(game):
		game.free()
	World.reset()


## 五波抽中的编成签名："兵种:数量、兵种:数量"
func _wave_signatures(key: String, seed_value: int) -> Array:
	var built: Dictionary = _build(key, seed_value)
	var result: Array = []
	for wave in built["enemy"]["wave_controller"]._waves:
		var parts := PackedStringArray()
		for group: Dictionary in wave["units"]:
			parts.append("%s:%d" % [group["key"], group["count"]])
		result.append("、".join(parts))
	return result


# ---------------------------------------------------------------------------
# 第 1 小块：布局、五波、校验
# ---------------------------------------------------------------------------

func test_hybrid_layout_builds() -> void:
	for key in ["standard", "boss"]:
		var bases: Dictionary = _build(key)
		ok(not bases.has("error"), "%s 搭得起来，校验无错（%s）" % [key, str(bases.get("error", ""))])
		eq(DataRegistry.load_errors.size(), 0, "%s：数据文件没有加载错误" % key)
		var enemy: Dictionary = bases["enemy"]
		ok(is_instance_valid(enemy["ai"]), "%s：敌方有势力 AI" % key)
		ok(is_instance_valid(enemy["army"]), "%s：敌方有军队大脑" % key)
		ok(is_instance_valid(enemy["wave_controller"]), "%s：敌方有波次导演" % key)
		eq(enemy["structures"].size(), 8, "%s：敌方 8 栋建筑（镜像主堡 + 7 栋）" % key)
		ok(enemy["structures"]["orc_main"] == enemy["hall"], "%s：主堡就是镜像基地摆的那座" % key)
		# 9 名驻军全部归导演管
		var garrisons := 0
		var scripted := 0
		for u in World.alive_units_of(enemy["player"]):
			if u.stats.kind == "unit":
				garrisons += 1
				if u.scripted:
					scripted += 1
		eq(garrisons, 9, "%s：9 名驻军" % key)
		eq(scripted, 9, "%s：驻军全部标了 scripted" % key)
		eq(enemy["player"].food_used, 28, "%s：开局已用人口 28（驻军 23 + 苦工 5）" % key)
		eq(enemy["player"].food_cap, 71, "%s：人口上限 71（主堡 11 + 六个地堡 60）" % key)
		# 主堡还是镜像位置：两座主基地绕地图中心对称
		var a: Rect2 = bases["ally"]["hall"].rect()
		var b: Rect2 = enemy["hall"].rect()
		near(a.position.x + b.end.x, 5120.0, 0.001, "%s：主基地绕地图中心对称（横）" % key)
		near(a.position.y + b.end.y, 3840.0, 0.001, "%s：主基地绕地图中心对称（纵）" % key)
		# 敌方有金矿、树、5 个苦工（照常能运营）
		var workers := 0
		for u in World.alive_units_of(enemy["player"]):
			if u.stats.kind == "worker":
				workers += 1
		eq(workers, 5, "%s：5 个苦工" % key)
		var mines := 0
		var trees := 0
		for node in World.resource_nodes:
			if (node.cells as Rect2i).position.x <= 80:
				continue
			if node.resource_kind() == "gold":
				mines += 1
			elif node.resource_kind() == "lumber":
				trees += 1
		eq(mines, 1, "%s：敌方一座金矿" % key)
		eq(trees, 69, "%s：敌方半场 69 棵树（镜像林 30 + 中部树转到敌方半场的 39）" % key)
		World.reset()


func test_five_waves_schedule() -> void:
	for key in ["standard", "boss"]:
		var director: Node = _build(key)["enemy"]["wave_controller"]
		var snapshot: Dictionary = director.snapshot()
		eq(snapshot["scheduled_count"], 5, "%s：预设五波" % key)
		var times: Array[float] = []
		var ids: Array[String] = []
		for wave in director._waves:
			times.append(float(wave["launch_at"]))
			ids.append(String(wave["id"]))
		eq(ids, ["w_0300", "w_0530", "w_1000", "w_1300", "w_1600"], "%s：五波的 ID" % key)
		eq(times, [180.0, 330.0, 600.0, 780.0, 960.0], "%s：出发时刻 3:00 / 5:30 / 10:00 / 13:00 / 16:00" % key)
		var waves: Dictionary = snapshot["waves"]
		eq(bool(waves["w_1000"]["big"]), true, "%s：10:00 是大波" % key)
		eq(bool(waves["w_1600"]["big"]), true, "%s：16:00 是大波" % key)
		eq(bool(waves["w_0300"]["big"]), false, "%s：3:00 不是大波" % key)
		World.reset()


func test_variant_draw_follows_round_seed() -> void:
	for key in ["standard", "boss"]:
		eq(_wave_signatures(key, 20261128), _wave_signatures(key, 20261128),
			"%s：同一个种子搭两次，五波的方案完全一样" % key)
	# 换种子：标准关 16:00 大波（第 5 波）在 20 个种子里至少抽中两套方案，说明抽签吃的是本局种子
	var seen := {}
	for i in 20:
		var signatures: Array = _wave_signatures("standard", 100 + i)
		seen[signatures[4]] = true
	ok(seen.size() >= 2, "20 个种子里 16:00 大波至少抽中两套方案（实际 %d 套）" % seen.size())
	World.reset()


func test_validate_reserve_food_too_small() -> void:
	# 测试里改内存数据：把标准关的留人口改成 40（最大的一波是 41，V3-18 起大波里多一个剑圣）
	DataRegistry.levels["standard"]["sides"]["enemy"]["ai"]["reserve_food"] = 40
	var bases: Dictionary = _build("standard")
	ok(String(bases.get("error", "")).contains("reserve_food（40）不够最大的一波（41 人口）"),
		"留的人口不够最大一波会被拦下（%s）" % bases.get("error", ""))
	DataRegistry.reload_all()


func test_validate_no_extra_main_hall_in_structures() -> void:
	DataRegistry.levels["standard"]["enemy_layout"]["structures"].append(
		{"id": "extra_main", "key": "or_great_hall", "rect": [56, 12, 4, 4]})
	var bases: Dictionary = _build("standard")
	ok(String(bases.get("error", "")).contains("混合模式的 structures 里不要再列主堡"),
		"structures 里再列主堡会被拦下（%s）" % bases.get("error", ""))
	DataRegistry.reload_all()


func test_validate_route_blocked_by_structure() -> void:
	# 把主堡旁边的地堡挪到主堡路线的入口群里（挪到 [64,12] 会连主堡撤退点一起挡住，
	# 那样报的是"主堡撤退点被挡"，这里挑一个只挡入口的位置，专门查路线那条）
	DataRegistry.levels["standard"]["enemy_layout"]["structures"][0]["rect"] = [144, 42, 2, 2]
	var bases: Dictionary = _build("standard")
	ok(String(bases.get("error", "")).contains("路线 main_road 有非法或被挡的路点"),
		"建筑挡住路线入口会被拦下（%s）" % bases.get("error", ""))
	DataRegistry.reload_all()


func test_tuning_catalog_paths() -> void:
	for path in [
		"levels.levels.standard.enemy_layout.waves[id=w_1000].launch_at",
		"levels.levels.boss.enemy_layout.garrisons[structure_id=lumber_burrow].refill_budget",
		"levels.levels.boss.sides.enemy.ai.reserve_food",
		"constants.ai.reserve_food",
	]:
		ok(Tuning.has_path(path), "目录里有：%s" % path)
	var entry := {}
	for candidate in Tuning.entries():
		if candidate["path"] == "levels.levels.standard.enemy_layout.waves[id=w_1000].launch_at":
			entry = candidate
			break
	eq(String(entry.get("section", "")), "敌军波次：什么时候来 · 边境拉锯 · 10:00 大波", "标准关的波次小节按关嵌套")
	entry = {}
	for candidate in Tuning.entries():
		if candidate["path"] == "levels.levels.standard.enemy_layout.garrisons[structure_id=lumber_burrow].acquire_px":
			entry = candidate
			break
	eq(String(entry.get("section", "")), "每一关的驻军 · 边境拉锯 · 伐木区地堡驻军", "新驻军在驻军小节里分得清")
	entry = {}
	for candidate in Tuning.entries():
		if candidate["path"] == "levels.levels.boss.sides.enemy.ai.reserve_food":
			entry = candidate
			break
	eq(String(entry.get("name", "")), "给敌军波次留多少人口", "reserve_food 的名字")
	eq(String(entry.get("effect", "")), "live", "reserve_food 立刻生效")


# ---------------------------------------------------------------------------
# 第 2 小块：驻军和波次的兵归导演、只守不攻、留人口、避开路线
# ---------------------------------------------------------------------------

func test_garrisons_belong_to_director() -> void:
	var bases: Dictionary = _build("standard")
	var enemy: Dictionary = bases["enemy"]
	var director: Node = enemy["wave_controller"]
	eq((enemy["army"] as Node)._army().size(), 0, "军队大脑的部队名单不含驻军（开局敌方没有自己养的兵）")
	eq((enemy["ai"] as Node)._army_count(), 0, "势力 AI 的养兵名额不含驻军")
	# 跑到 120 秒：守军还在主堡守位附近，没有被军队大脑叫去集结点
	GameClock.now = 120.0
	await frames(240)
	eq(int(director.snapshot()["launched_count"]), 0, "120 秒时还没有波次出发")
	var main_garrison: Array = []
	for slot: Dictionary in director._garrisons["orc_main"]["slots"]:
		if is_instance_valid(slot["unit"]):
			main_garrison.append(slot["unit"])
	eq(main_garrison.size(), 4, "主堡 4 名守军都活着")
	for unit in main_garrison:
		var nearest := INF
		for pos: Vector2 in MAIN_SLOTS:
			nearest = minf(nearest, unit.global_position.distance_to(pos))
		ok(nearest <= 176.0, "守军离最近的守位 %.0f 像素（leash 176 以内）" % nearest)
	World.reset()


func test_enemy_army_never_attacks_on_its_own() -> void:
	for key in ["standard", "boss"]:
		var bases: Dictionary = _build(key)
		var brain = bases["enemy"]["army"]
		eq(int(brain.attack_size), 999, "%s：一本进攻门槛 999（只守不攻）" % key)
		eq(int(brain.attack_size_t2), 999, "%s：二本进攻门槛 999" % key)
		# 推到 700 秒、让大脑想几轮（波次导演停掉，只看它自己的账）
		bases["enemy"]["wave_controller"].set_physics_process(false)
		GameClock.now = 700.0
		await frames(240)
		eq(int(brain.attack_count), 0, "%s：军队大脑没有自行进攻过" % key)
		World.reset()


func test_allies_only_counterattack_after_1700() -> void:
	for key in ["tutorial", "standard", "boss"]:
		var bases: Dictionary = _build(key)
		eq(float(bases["ally"]["army"].first_attack_after), 1020.0, "%s：友军 17:00（1020 秒）以后才自行反攻" % key)
		World.reset()


func test_reserve_food_keeps_food_for_waves() -> void:
	eq(int(_build("standard")["enemy"]["ai"].reserve_food), 41, "标准关给波次留 41 人口")
	World.reset()
	eq(int(_build("boss")["enemy"]["ai"].reserve_food), 47, "Boss 关给波次留 47 人口")
	World.reset()
	# 同一个局面：空闲人口不够留的数就不训兵；不留了就照训
	var bases: Dictionary = _build("standard")
	var enemy: Dictionary = bases["enemy"]
	var ai = enemy["ai"]
	var player: PlayerState = enemy["player"]
	player.food_cap = 30
	player.food_used = 25
	ai.reserve_food = 10
	ok(bool((ai._rules[0]["when"] as Callable).call()), "空闲人口 5 < 6 + 10：造房那条规则的 when 为真")
	var site: Rect2i = ai._find_site(DataRegistry.get_building("or_barracks").size)
	ok(site != Rect2i(), "找得到兵营工地")
	if site == Rect2i():
		return
	var barracks = World.spawn_building("or_barracks", player, site, 1.0)
	var before: int = barracks.queue.size()
	ai._tick_production()
	eq(barracks.queue.size(), before, "空闲人口不够留的数：一个兵也不排")
	ai.reserve_food = 0
	ai._tick_production()
	eq(barracks.queue.size(), before + 1, "不留人口以后：同一个局面会排兵")
	World.reset()


func test_sites_avoid_wave_routes() -> void:
	var bases: Dictionary = _build("standard")
	var enemy: Dictionary = bases["enemy"]
	var ai = enemy["ai"]
	var layout: Dictionary = bases["level"]["enemy_layout"]
	# 开局就有的建筑记下来，300 秒后只查 AI 自己放下的
	var preplaced := {}
	for b in World.buildings_of(enemy["player"]):
		preplaced[b.get_instance_id()] = true
	ok(not ai._keep_clear.is_empty(), "敌方 AI 拿到了路线留空名单")
	GameClock.now = 300.0
	await frames(720)
	var placed := 0
	var violations := 0
	for b in World.buildings_of(enemy["player"]):
		if preplaced.has(b.get_instance_id()):
			continue
		placed += 1
		var site_rect: Rect2 = PathGrid.cells_to_rect(b.cells)
		for route: Dictionary in layout["routes"]:
			for point in route["entry"]:
				if site_rect.grow(48.0).has_point(Vector2(point[0], point[1])):
					violations += 1
			for point in route["waypoints"]:
				if site_rect.grow(64.0).has_point(Vector2(point[0], point[1])):
					violations += 1
	eq(violations, 0, "AI 放下的工地不压任何入口和路点")
	ok(placed >= 1, "300 秒里敌方 AI 放下了 %d 栋自己的建筑（留人口逼着它造房子）" % placed)
	# 直接调 _site_ok：压到主堡路线留空圈（入口和路点）的工地被拒绝；清掉留空名单以后同一块地就合法了
	var keep: Array = ai._keep_clear
	var from: Vector2 = ai.hall.approach_point(ai.rally_point, 24.0)
	# V4-03：这块地压着主堡路线第一个路点 (4620, 1760) 的留空圈，300 秒以后敌方 AI 也不会在它旁边建房
	var blocked := Rect2i(144, 54, 2, 2)
	ok(not ai._site_ok(blocked, from), "压到主堡路线留空圈的工地被拒绝")
	ai._keep_clear = []
	ok(ai._site_ok(blocked, from), "同一块地没有入口约束时是合法的")
	ai._keep_clear = keep
	World.reset()


func test_demolished_post_reroutes_pending_waves() -> void:
	var bases: Dictionary = _build("standard")
	var enemy: Dictionary = bases["enemy"]
	var director: Node = enemy["wave_controller"]
	director.set_physics_process(false)
	_feedback.clear()
	GameClock.now = 180.0
	director._step(180.0)
	eq(String(director.snapshot()["waves"]["w_0300"]["state"]), "active", "第一波已经在路上")
	GameClock.now = 200.0
	enemy["structures"]["mid_post"].destroy(null)
	director._step(200.0)
	var state: Dictionary = director.snapshot()
	eq(int(state["canceled_count"]), 0, "没有取消")
	for id in ["w_0530", "w_1300"]:
		eq(String(state["waves"][id]["source_id"]), "orc_main", "%s 改走主堡路线" % id)
		eq(bool(state["waves"][id]["rerouted"]), true, "%s 标记改道" % id)
	for id in ["w_1000", "w_1600"]:
		eq(String(state["waves"][id]["source_id"]), "orc_main", "%s 本来就走主堡路线" % id)
		eq(bool(state["waves"][id]["rerouted"]), false, "%s 不标改道" % id)
	eq(String(state["waves"]["w_0300"]["source_id"]), "mid_post", "已经在路上的一波不改")
	var cards: Array = _cards("wave_rerouted")
	eq(cards.size(), 1, "发了一张 wave_rerouted 卡")
	if not cards.is_empty():
		var body := String(cards[0]["lines"][0]["text"])
		ok(body.contains("2 波"), "正文说改道了 2 波（%s）" % body)
		ok(body.contains("已出发的部队仍在战场"), "路上还有兵时正文加一句（%s）" % body)
	World.reset()


func test_plain_burrow_demolition_sends_no_card() -> void:
	var bases: Dictionary = _build("standard")
	var enemy: Dictionary = bases["enemy"]
	var director: Node = enemy["wave_controller"]
	director.set_physics_process(false)
	_feedback.clear()
	var before: int = enemy["player"].food_cap
	enemy["structures"]["main_burrow_w1"].destroy(null)
	director._step(0.0)
	await frames(2)
	eq(_feedback.size(), 0, "拆没有驻军、没有波的地堡一张战报都不发（%s）" % str(_feedback))
	eq(enemy["player"].food_cap, before - 10, "敌方人口上限少 10")
	World.reset()


# ---------------------------------------------------------------------------
# 第 3 小块：界面、调数值立刻生效
# ---------------------------------------------------------------------------

func test_hud_peacetime_forecast_and_warning() -> void:
	var game: Node = await _open_game("standard")
	var hud: Node = game.hud
	hud._refresh_enemy_wave()
	ok(hud._wave_warning.visible, "左上的预警框平时也显示")
	var title: String = hud._wave_title.text
	ok(title.begins_with("下一波 3:00"), "标题以「下一波 3:00」开头（%s）" % title)
	ok(title.contains("前哨"), "标题写明从前哨出发（%s）" % title)
	ok(hud._wave_detail.text.contains("×"), "第二行是兵种和数量（%s）" % hud._wave_detail.text)
	ok(hud.minimap._enemy_forecast.is_empty(), "小地图平时不画预告")
	# 拨到 160 秒：变红倒计时
	GameClock.now = 160.0
	await frames(2)
	hud._refresh_enemy_wave()
	ok(hud._wave_title.text.contains("秒后出击"), "预警时标题是倒计时（%s）" % hud._wave_title.text)
	_close_game(game)


func test_reserve_food_follows_tuning_live() -> void:
	var game: Node = await _open_game("boss")
	var ai = game.side("enemy")["ai"]
	eq(int(ai.reserve_food), 47, "开局按数据留 47 人口")
	var tuning: Node = tree.root.get_node("Tuning")
	# set_value 第三参不传（默认发 tuning_changed 信号），main 收到后才 refresh + apply_overrides，
	# 敌方 AI 才会立刻按新值留人口——和页面上改数值走的同一条路
	var result: Dictionary = tuning.set_value("levels.levels.boss.sides.enemy.ai.reserve_food", 45.0)
	ok(bool(result.get("ok", false)), "页面上改 reserve_food（%s）" % result.get("error", ""))
	eq(int(ai.reserve_food), 45, "不用重开，敌方 AI 马上按 45 留人口")
	_close_game(game)
