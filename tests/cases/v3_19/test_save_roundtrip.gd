extends "res://tests/support/test_case.gd"
## V3-19B 存档读档（第 2 小块）：玩一段再读档 + 英雄倒着的时候。
## 玩的一段照规格 6.2：标准关、固定种子——英雄清一个普通营地（必掉装备）并捡起来、
## 学一个技能拿一张卡、清掉英雄商店并买一件最便宜的（商店营地还带一份野外补给）、
## 请友军建好军械工坊、清掉废弃金矿并下令开矿、等分矿运转、分成进钱包、用一次野外补给、
## 选一次要队友花钱的队友科技（让它停在攒钱里）；推到 150 秒再存。
## 抄一份（甲）→ 存 → 重开一局放回去 → 再抄一份（乙）→ 所有块逐块相同。
## 比的时候把场景树暂停住：放回去以后的"头一帧"要和存档那一刻一模一样。
## LevelSave.dir 指到别的目录，不碰玩家的真存档。

const StateDump := preload("res://tests/support/state_dump.gd")
const LevelSaveScript := preload("res://scripts/systems/level_save.gd")

const TEST_DIR := "user://test_v3_19_save/"
const LEVEL := "standard"
const SEED := 41

var game_inst = null
var _save_path: String = ""
var _old_dir: String = ""
var _ended: Array = []
var _reports: Array = []


func setup() -> void:
	World.reset()
	PathGrid.setup(Rect2(0, 0, 2560, 1920))
	World.rng.seed = SEED
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	_save_path = SaveData.file_path
	SaveData.file_path = "user://test_v3_19_roundtrip_save.json"
	SaveData.reset()
	_old_dir = LevelSaveScript.dir
	LevelSaveScript.dir = TEST_DIR
	DirAccess.make_dir_recursive_absolute(TEST_DIR)
	LevelSaveScript.erase(LEVEL)
	_ended = []
	_reports = []
	listen(EventBus.level_ended, func(result: String) -> void: _ended.append(result))
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void: _reports.append(payload))


func teardown() -> void:
	super.teardown()
	tree.paused = false
	_close_game()
	SaveData.file_path = _save_path
	SaveData.load_data()
	LevelSaveScript.erase(LEVEL)
	LevelSaveScript.dir = _old_dir


func _close_game() -> void:
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
		World.reset()
	game_inst = null


func _open_game(saved_state: Dictionary = {}):
	_close_game()
	game_inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game_inst.level_key = LEVEL
	game_inst.round_seed_override = SEED
	game_inst.saved_state = saved_state
	tree.root.add_child(game_inst)
	await frames(3)
	return game_inst


## 在关卡里按实例 ID 找据点
func _camp_of(instance_id: String):
	for camp in World.camps:
		if is_instance_valid(camp) and String(camp.camp_instance_id) == instance_id:
			return camp
	return null


## 英雄亲手把一个营地的守卫全打死（take_damage 直接结算，营地的清营流程照走）
func _kill_camp_guards(game, camp) -> void:
	for g in camp.guards.duplicate():
		if is_instance_valid(g) and not g.dead:
			g.take_damage(99999.0, game.hero, "spell", true)


## 读档那一下收到的清营战报
func _capture_cards() -> Array:
	return _reports.filter(func(payload: Dictionary) -> bool:
		return String(payload.get("kind", "")) == "camp_capture")


## 波次导演
func _director(game):
	return game.enemy_wave_controller()


## 导演账上的某一波（内部的字典，看成员和出发时刻用）
func _wave_internal(game, id: String) -> Dictionary:
	for wave: Dictionary in _director(game)._waves:
		if String(wave["id"]) == id:
			return wave
	return {}


## 友方在干活的农民数（worker.job 不是 NONE）
func _workers_with_jobs(game) -> int:
	var count := 0
	for u in World.alive_units_of(game.ally_player()):
		if u.stats.kind == "worker" and int(u.get("job")) != 0:
			count += 1
	return count


## 存档 → 重开一局放回去 → 抄乙。返回 [乙快照, 用时毫秒]
func _save_and_reopen(snapshot_a: Dictionary, state: Dictionary):
	var save_started := Time.get_ticks_msec()
	ok(LevelSaveScript.write(LEVEL, state, "manual"), "档写到本地了")
	_reports.clear()
	_ended.clear()
	game_inst.free()
	World.reset()
	var game = await _open_game(state)
	await frames(2)
	# 拨到和存档同一拍：两局是在一帧里不同的时刻挂进去的，按时钟对齐
	GameClock.now = float(state["time"])
	var snapshot_b: Dictionary = StateDump.capture(game)
	return [snapshot_b, game, Time.get_ticks_msec() - save_started]


func test_play_then_restore() -> void:
	var started := Time.get_ticks_msec()
	var game = await _open_game()
	# 1) 清一个普通营地（必掉装备），捡起来
	var near_camp = _camp_of("std_near")
	ok(is_instance_valid(near_camp), "找到普通营地")
	game.hero.teleport_to(near_camp.global_position + Vector2(0.0, 72.0))
	await frames(2)
	_kill_camp_guards(game, near_camp)
	await frames(3)
	ok(bool(near_camp.is_captured), "普通营地清掉了")
	game.hero.teleport_to(near_camp.global_position)
	# 掉落系统每 0.2 秒看一次英雄走到没有
	ok(await wait_until(func() -> bool: return game.hero.items.used() > 0, 90),
		"英雄捡到了掉落的一件装备")
	eq(game.hero.items.used(), 1, "物品栏里就这一件")
	# 2) 学一个技能，拿一张卡
	eq(game.hero.learn_skill(0), true, "学了一个技能")
	ok(game.skill_upgrades.pending_count() >= 1, "技能卡抽出来了")
	var card: String = String(game.skill_upgrades.first_pending()["cards"][0])
	eq(game.skill_upgrades.take(card), true, "拿了一张卡：%s" % card)
	ok(game.skill_upgrades.has_card(card), "卡进了已拿")
	# 3) 请友军建军械工坊（队友科技付清后走的就是这一个入口），建好
	eq(game.blueprints.request_build("armory"), true, "蓝图下了单")
	ok(await wait_until(func() -> bool:
		var entry: Dictionary = game.blueprints._buildings.get("armory", {})
		return String(entry.get("phase", "")) == "BUILDING" and is_instance_valid(entry.get("building"))
	, 2400), "工人到场开工了")
	var armory = (game.blueprints._buildings.get("armory", {}) as Dictionary).get("building")
	ok(is_instance_valid(armory), "找到军械工坊的工地")
	if is_instance_valid(armory):
		armory.add_build_progress(float(armory.stats.build_time))
	eq(String(game.blueprints.phase_of("armory")), "ACTIVE", "军械工坊建好了")
	# 4) 清英雄商店（这个营地还带一份野外补给），买一件最便宜的装备
	var shop_camp = _camp_of("std_shop")
	game.hero.teleport_to(shop_camp.global_position + Vector2(0.0, 72.0))
	await frames(2)
	_kill_camp_guards(game, shop_camp)
	await frames(4)
	eq(int(game.sustain.field_count()), 1, "英雄商店的野外补给捡到了")
	var request: Dictionary = game.shops.hero_shop_request()
	var bought := ""
	for row in request["rows"]["buy"]:
		if String(row.get("tag", "")) == "升级书" or bool(row.get("disabled", true)):
			continue
		bought = String(row.get("id", ""))
		break
	ok(bought != "", "货架上有一件买得起的装备：%s" % bought)
	eq(game.shops.buy(bought), true, "买了它")
	eq(game.hero.items.has_item(bought), true, "装备在物品栏里了")
	# 5) 清废弃金矿、下令开矿、等大厅完工
	var mine_camp = _camp_of("std_mine")
	game.hero.teleport_to(mine_camp.global_position + Vector2(0.0, 72.0))
	await frames(2)
	_kill_camp_guards(game, mine_camp)
	await frames(3)
	eq(String(game.expansions.status()), "ready", "废弃金矿清了，分矿可以开")
	# 给队友足够的钱（照 16/17 的测试做法），付清立刻开始施工；工期直接补满
	game.ally_player().gold = 3000
	game.ally_player().lumber = 1500
	eq(game.expansions.request_build(), true, "下令开矿")
	ok(await wait_until(func() -> bool: return String(game.expansions.status()) == "building", 600),
		"队友付了钱，工地放下了")
	var hall = game.expansions.hall()
	ok(is_instance_valid(hall), "找到分矿大厅的工地")
	if is_instance_valid(hall):
		hall.add_build_progress(float(hall.stats.build_time))
	eq(String(game.expansions.status()), "active", "分矿大厅完工、开始运转")
	# 6) 等分成进钱包（农民要走过去采几趟；帧自己会推着时钟走）
	ok(await wait_until(func() -> bool: return int(game.wallet.earned.get("expansion", 0)) > 0, 3600),
		"分矿的分成进钱包了（%d）" % int(game.wallet.earned.get("expansion", 0)))
	# 7) 用一次野外补给：脱战 4 秒、站定、要有缺口（没缺口先扣一点血）
	GameClock.now += 5.0
	await frames(5)
	if game.hero.hp >= game.hero.max_hp():
		game.hero.hp = game.hero.max_hp() * 0.5
	eq(game.sustain.request_use_field_supply(), true, "开始用野外补给")
	GameClock.now += 3.0
	await frames(8)
	eq(int(game.sustain.field_count()), 0, "野外补给用掉了")
	# 8) 选一次要队友花钱的队友科技：选完立刻暂停，AI 没有思考的帧，付不了钱
	var pending: Dictionary = game.ally_techs.first_pending()
	ok(not pending.is_empty(), "有待选的队友科技（%s）" % str(pending.get("options", [])))
	var picked := ""
	for key in pending.get("options", []):
		var tech: Dictionary = DataRegistry.get_ally_tech(String(key))
		var cost: Dictionary = tech.get("ally_cost", {})
		if not game.ally_techs.INVEST_CATEGORIES.has(String(tech.get("category", ""))):
			continue
		if int(cost.get("gold", 0)) <= 0 and int(cost.get("lumber", 0)) <= 0:
			continue
		if not game.ally_techs.is_available(String(key)):
			continue
		picked = String(key)
		break
	ok(picked != "", "待选里有要队友花钱的卡：%s" % picked)
	eq(game.ally_techs.choose(picked), true, "选了它，进入攒钱")
	ok(game.ally_techs._funding_ids.has(picked), "这张卡还没付清（在攒钱）")
	# 9) 推到 150 秒，暂停住抄甲、capture、写档——中间不跑物理帧
	var workers_at_save := _workers_with_jobs(game)
	GameClock.now = 150.0
	await frames(2)
	tree.paused = true
	var snapshot_a: Dictionary = StateDump.capture(game)
	var state: Dictionary = LevelSaveScript.new().capture(game)
	ok(not state.is_empty(), "存档攒齐了")
	_reports.clear()
	_ended.clear()
	var result: Array = await _save_and_reopen(snapshot_a, state)
	var snapshot_b: Dictionary = result[0]
	game = result[1]
	var restore_ms: int = result[2]
	# 10) 所有块逐块相同
	var differing: PackedStringArray = StateDump.diff(snapshot_a, snapshot_b)
	var relevant := PackedStringArray()
	for block in differing:
		if StateDump.BLOCKS.has(block):
			relevant.append(block)
	if not relevant.is_empty():
		for block in relevant:
			print("    块 %s 不一样。甲：\n%s\n    乙：\n%s" % [block,
				String(snapshot_a[block]), String(snapshot_b[block])])
	eq(relevant, PackedStringArray(), "读档以后状态逐块相同（不一样：%s）" % "、".join(relevant))
	# 写出去的档要走一遍 read() 的校验：真实的 state 里有卡和科技，确认没有误伤
	var read_back: Dictionary = LevelSaveScript.read(LEVEL)
	ok(bool(read_back["ok"]), "写出去的档读回来校验通过（%s）" % String(read_back["reason"]))
	eq(_ended.size(), 0, "读档那一下没有发 level_ended")
	eq(_capture_cards().size(), 0, "读档那一下没有发清营的战报")
	print("    重开一局放回去用了 %d 毫秒；这一条用例（含玩的 150 秒）用了 %d 毫秒" % [
		restore_ms, Time.get_ticks_msec() - started])
	# 头几秒的愣（规格 6.2）：读档后农民手上的活都丢了，电脑几秒内重新安排——打印给人看，不断言
	tree.paused = false
	var workers_at_reopen := _workers_with_jobs(game)
	await frames(180)
	print("    头几秒的愣：存档时 %d 个农民在干活，读档刚放回去 %d 个，3 秒后 %d 个" % [
		workers_at_save, workers_at_reopen, _workers_with_jobs(game)])
	game.free()
	World.reset()
	tree.paused = false


## 英雄倒下时存的档，读出来是满血站在祭坛（19B 规格定的简化：等复活的那一套不存）。
## 英雄这一块按规格就是不一样；势力那一块也只该差"已用人口"（甲里英雄倒着不占人口）
func test_hero_down_restores_alive_at_hall() -> void:
	var started := Time.get_ticks_msec()
	var game = await _open_game()
	GameClock.now = 100.0
	await frames(3)
	var killer = World.spawn_unit("or_grunt", game.side("enemy")["player"],
		game.hero.global_position + Vector2(60.0, 0.0))
	game.hero.take_damage(99999.0, killer)
	await frames(2)
	ok(game.hero.dead, "英雄倒下了")
	tree.paused = true
	var snapshot_a: Dictionary = StateDump.capture(game)
	var state: Dictionary = LevelSaveScript.new().capture(game)
	eq(bool(state["hero"].get("dead", false)), true, "存档里英雄是倒着的")
	_reports.clear()
	_ended.clear()
	var result: Array = await _save_and_reopen(snapshot_a, state)
	var snapshot_b: Dictionary = result[0]
	game = result[1]
	var restore_ms: int = result[2]
	ok(not game.hero.dead, "读出来英雄活着")
	ok(absf(game.hero.hp - game.hero.max_hp()) < 0.001, "读出来满血")
	# 站在祭坛；标准关没建祭坛，就是主基地门口（approach_point 保证在墙边 30 像素）
	var hall: Node = game.side("ally")["hall"]
	ok(game.hero.global_position.distance_to(hall.center()) < 160.0,
		"读出来站在主基地门口（离大厅 %.0f 像素）" % game.hero.global_position.distance_to(hall.center()))
	# 其余块逐块相同；势力那一块只差友方已用人口这一行（差数 = 英雄的人口）
	var differing: PackedStringArray = StateDump.diff(snapshot_a, snapshot_b)
	var relevant := PackedStringArray()
	for block in differing:
		if StateDump.BLOCKS.has(block) and block != "hero":
			relevant.append(block)
	eq(relevant, PackedStringArray(["sides"]), "除了英雄，只有势力不一样（%s）" % "、".join(relevant))
	var lines_a: PackedStringArray = String(snapshot_a["sides"]).split("\n")
	var lines_b: PackedStringArray = String(snapshot_b["sides"]).split("\n")
	eq(lines_a.size(), lines_b.size(), "sides 行数一样")
	var changed_lines := 0
	for i in mini(lines_a.size(), lines_b.size()):
		if lines_a[i] != lines_b[i]:
			changed_lines += 1
			ok(lines_a[i].begins_with("ally gold=") and lines_a[i].contains("food_used"),
				"不一样的是友方人口那一行：%s → %s" % [lines_a[i], lines_b[i]])
	eq(changed_lines, 1, "sides 只有一行不一样")
	var hero_food := int(DataRegistry.get_unit(String(state["hero"]["key"])).food)
	eq(_food_used_of(String(snapshot_b["sides"])) - _food_used_of(String(snapshot_a["sides"])), hero_food,
		"人口差的就是英雄的 %d 点" % hero_food)
	eq(_ended.size(), 0, "读档那一下没有发 level_ended")
	eq(_capture_cards().size(), 0, "读档那一下没有发清营的战报")
	print("    英雄倒着：重开放回去用了 %d 毫秒；用例共 %d 毫秒" % [restore_ms, Time.get_ticks_msec() - started])
	game.free()
	World.reset()
	tree.paused = false


## 从势力块的第一行里抠出友方已用人口（"ally gold=… food_used=N tier=…"）
func _food_used_of(sides_text: String) -> int:
	for line in sides_text.split("\n"):
		if not String(line).begins_with("ally gold="):
			continue
		for part in String(line).split(" "):
			if String(part).begins_with("food_used="):
				return int(String(part).trim_prefix("food_used="))
	return -1


## 波次进行中（规格 6.2）：标准关拨到 3:10（第一波在路上），存、放回去：
## 这一波还是 active、成员数和每个成员的位置一样；读档以后 60 秒内成员走到友军主基地
## 开始打（和一局没存过的对比）
func test_wave_in_flight() -> void:
	var started := Time.get_ticks_msec()
	var game = await _open_game()
	# 直接拨到出发时刻：宽限只有 8 秒，跳过了就真会取消（那是游戏本来就该有的行为）
	GameClock.now = 175.0
	await frames(2)
	GameClock.now = 182.0
	await frames(4)
	var wave_id := "w_0300"
	eq(String(_director(game).snapshot()["waves"][wave_id]["state"]), "active", "第一波在路上")
	var members_at_save := 0
	for member: Dictionary in _wave_internal(game, wave_id)["members"]:
		if is_instance_valid(member["unit"]) and not member["unit"].dead:
			members_at_save += 1
	tree.paused = true
	var snapshot_a: Dictionary = StateDump.capture(game)
	var state: Dictionary = LevelSaveScript.new().capture(game)
	_reports.clear()
	_ended.clear()
	var result: Array = await _save_and_reopen(snapshot_a, state)
	var snapshot_b: Dictionary = result[0]
	game = result[1]
	var restore_ms: int = result[2]
	var differing: PackedStringArray = StateDump.diff(snapshot_a, snapshot_b)
	var relevant := PackedStringArray()
	for block in differing:
		if StateDump.BLOCKS.has(block):
			relevant.append(block)
	if not relevant.is_empty():
		for block in relevant:
			print("    块 %s 不一样。甲：\n%s\n    乙：\n%s" % [block,
				String(snapshot_a[block]), String(snapshot_b[block])])
	eq(relevant, PackedStringArray(), "波次进行中读档，状态逐块相同（不一样：%s）" % "、".join(relevant))
	eq(String(_director(game).snapshot()["waves"][wave_id]["state"]), "active", "读档后这一波还是 active")
	var members_after := 0
	for member: Dictionary in _wave_internal(game, wave_id)["members"]:
		if is_instance_valid(member["unit"]) and not member["unit"].dead:
			members_after += 1
	eq(members_after, members_at_save, "成员数一样（%d）" % members_at_save)
	# 60 秒内成员走到友军主基地开始打（路上先接住友军的部队也算"到了主基地开始打"）
	tree.paused = false
	var ally_hall: Node = game.side("ally")["hall"]
	ok(await wait_until(func() -> bool:
		for member: Dictionary in _wave_internal(game, wave_id)["members"]:
			var unit = member["unit"]
			if is_instance_valid(unit) and not unit.dead and unit.attack_target != null \
					and unit.global_position.distance_to(ally_hall.center()) < 600.0:
				return true
		return false
	, 9000), "读档以后成员到了友军主基地附近开打")
	# 和没存过的一局对比：同样拨进宽限窗口让第一波出发，再走同样的时间
	print("    WAVE: restored phase done")
	game.free()
	World.reset()
	print("    WAVE: old game freed")
	var fresh = await _open_game()
	GameClock.now = 175.0
	await frames(2)
	GameClock.now = 182.0
	await frames(4)
	var fresh_hall: Node = fresh.side("ally")["hall"]
	ok(await wait_until(func() -> bool:
		for member: Dictionary in _wave_internal(fresh, wave_id)["members"]:
			var unit = member["unit"]
			if is_instance_valid(unit) and not unit.dead and unit.attack_target != null \
					and unit.global_position.distance_to(fresh_hall.center()) < 600.0:
				return true
		return false
	, 9000), "没存过的一局同样走到主基地开始打")
	print("    波次进行中：读档 %d 毫秒；用例共 %d 毫秒" % [restore_ms, Time.get_ticks_msec() - started])
	fresh.free()
	World.reset()
	tree.paused = false


## 打过的波次不再来：拨到 4:30（第一波已经出门打过了）存、放回去，再拨过 5:31：
## 第一波没有再出发一遍，第二波照常出发
func test_finished_waves_do_not_relaunch() -> void:
	var started := Time.get_ticks_msec()
	var game = await _open_game()
	# 友军主基地加到打不穿；敌方 AI 不养兵（这一条只看波的账，别让人口和补兵搅局）
	game.side("ally")["hall"].hp = 1000000.0
	game.side("enemy")["ai"].army_cap = 0
	# 分几步推到 4:30，让第一波出门、打过
	for i in 9:
		GameClock.now += 30.0
		await frames(30)
	ok(GameClock.now >= 270.0, "推到 4:30（%.1f 秒）" % GameClock.now)
	var wave1: Dictionary = _wave_internal(game, "w_0300")
	var saved_departed: float = float(wave1["departed_at"])
	var saved_state := String(wave1["state"])
	print("    4:30 时第一波：%s，出发时刻 %.1f" % [saved_state, saved_departed])
	tree.paused = true
	var snapshot_a: Dictionary = StateDump.capture(game)
	var state: Dictionary = LevelSaveScript.new().capture(game)
	_reports.clear()
	_ended.clear()
	var result: Array = await _save_and_reopen(snapshot_a, state)
	game = result[1]
	tree.paused = false
	# 再拨过 5:31（最后一步落在宽限窗口里：330 到 338 之间得有帧，不然这一波真会取消）
	GameClock.now += 21.0
	await frames(30)
	GameClock.now = 326.0
	await frames(2)
	GameClock.now = 333.0
	await frames(3)
	# 第一波没有再出发一遍：出发时刻还是存档时的那一次
	eq(float(_wave_internal(game, "w_0300")["departed_at"]), saved_departed,
		"第一波没有再出发（出发时刻 %.1f 不变）" % saved_departed)
	# 第二波（5:30）照常出发
	var wave2_state := String(_wave_internal(game, "w_0530")["state"])
	var wave2_reason := String(_director(game).snapshot()["waves"].get("w_0530", {}).get("retry_reason", ""))
	eq(wave2_state, "active", "第二波照常出发（状态 %s，原因 %s）" % [wave2_state, wave2_reason])
	eq(_ended.size(), 0, "没有发 level_ended")
	print("    打过的波不再来：用例共 %d 毫秒" % [Time.get_ticks_msec() - started])
	game.free()
	World.reset()
	tree.paused = false


## 读档以后还能接着玩（规格 6.2）：读档以后再推 60 秒：没有报错（记录器把关）；
## 队友照常采矿、出兵；英雄能动、能打（下一道攻击移动去打一个营地的守卫）
func test_playable_after_restore() -> void:
	var started := Time.get_ticks_msec()
	var game = await _open_game()
	GameClock.now = 100.0
	await frames(4)
	tree.paused = true
	var snapshot_a: Dictionary = StateDump.capture(game)
	var state: Dictionary = LevelSaveScript.new().capture(game)
	_reports.clear()
	_ended.clear()
	var result: Array = await _save_and_reopen(snapshot_a, state)
	game = result[1]
	tree.paused = false
	# 闭包按值抓局部变量，计数要用数组装（照 16/17 的做法）
	var delivered: Array = []
	var trained: Array = []
	listen(World.resource_delivered, func(_p, _k, _a): delivered.append(1))
	listen(World.unit_trained, func(_b, _u): trained.append(1))
	await frames(3600)
	ok(delivered.size() > 0, "队友在采矿（60 秒里交付了 %d 趟）" % delivered.size())
	ok(trained.size() > 0, "队友在出兵 / 补农民（这 60 秒里出生 %d 个）" % trained.size())
	# 下一道攻击移动去打一个营地的守卫：把英雄放到营地旁边（别让路线穿过敌方驻军），再下令。
	# 守卫会先朝英雄动手，英雄立刻还手（距离太近不会挪步，所以这里看的是"打"，不是"走"）
	var near_camp = _camp_of("std_near")
	ok(not bool(near_camp.is_captured), "东边的营地还没清")
	game.hero.teleport_to(near_camp.global_position + Vector2(0.0, 72.0))
	await frames(2)
	game.hero.issue_attack_move(near_camp.global_position)
	ok(await wait_until(func() -> bool:
		return game.hero.is_attacking()
	, 1200), "英雄照着命令开打了")
	var guard_fell: bool = await wait_until(func() -> bool:
		return int(near_camp.alive_guard_count()) < int(near_camp.guards_total())
	, 3600)
	if not guard_fell:
		print("    DEBUG: 守卫剩 %d/%d，英雄 hp %.0f pos %.0f,%.0f state %d 打着 %s 走着 %s" % [
			int(near_camp.alive_guard_count()), int(near_camp.guards_total()),
			game.hero.hp, game.hero.global_position.x, game.hero.global_position.y,
			int(game.hero.state), str(game.hero.attack_target), str(game.hero.is_moving())])
	ok(guard_fell, "英雄把营地的守卫打掉了一个")
	eq(_ended.size(), 0, "没有发 level_ended")
	print("    读档后接着玩：用例共 %d 毫秒" % [Time.get_ticks_msec() - started])
	game.free()
	World.reset()
	tree.paused = false


## 信号：存之前让英雄发一次进攻信号，大脑进入响应信号的状态并存档；
## 读档后状态和小队一样，小队继续朝信号点走
func test_signal_squad_restored() -> void:
	var started := Time.get_ticks_msec()
	var game = await _open_game()
	GameClock.now = 100.0
	await frames(4)
	var attack_state: int = game.side("ally")["army"].State.ATTACK
	var ally_ai = game.side("ally")["ai"]
	var rally: Vector2 = ally_ai.rally_point
	# 给友军凑一支队伍：直接生成 4 个步兵站在集结点附近
	for i in 4:
		World.spawn_unit("hu_footman", game.ally_player(), rally + Vector2(float(i) * 40.0, 0.0))
	await frames(3)
	var brain = game.side("ally")["army"]
	var west = _camp_of("std_west")
	var result: Dictionary = brain.request_player_signal("attack", west.global_position)
	eq(String(result.get("status", "")), "accepted", "信号被接受了（%s）" % String(result.get("message", "")))
	eq(brain.state, attack_state, "大脑进入进攻（响应信号）")
	eq(bool(brain._attack_point_is_signal), true, "进攻点就是信号点")
	var saved_point: Vector2 = brain._attack_point
	var saved_indices := PackedInt32Array()
	for unit in brain._signal_squad:
		saved_indices.append(int(unit.spawn_index))
	ok(saved_indices.size() > 0, "信号小队有 %d 个兵" % saved_indices.size())
	await frames(30)
	tree.paused = true
	var snapshot_a: Dictionary = StateDump.capture(game)
	var state: Dictionary = LevelSaveScript.new().capture(game)
	_reports.clear()
	_ended.clear()
	var reopened: Array = await _save_and_reopen(snapshot_a, state)
	var snapshot_b: Dictionary = reopened[0]
	game = reopened[1]
	var brain2 = game.side("ally")["army"]
	eq(brain2.state, attack_state, "读档后大脑还在进攻（响应信号）")
	eq(bool(brain2._attack_point_is_signal), true, "进攻点还是信号点")
	ok(brain2._attack_point.distance_to(saved_point) < 1.0, "进攻点没变")
	var restored_indices := PackedInt32Array()
	for unit in brain2._signal_squad:
		restored_indices.append(int(unit.spawn_index))
	eq(restored_indices, saved_indices, "小队还是同一批兵（%d 个）" % saved_indices.size())
	# 小队继续朝信号点走：每个成员的目的地都在信号点上
	var squad_walks := true
	for unit in brain2._signal_squad:
		if unit.move_dest.distance_to(brain2._attack_point) > 4.0:
			squad_walks = false
	ok(squad_walks, "小队继续朝信号点走")
	# 状态快照也逐块相同
	var differing: PackedStringArray = StateDump.diff(snapshot_a, snapshot_b)
	var relevant := PackedStringArray()
	for block in differing:
		if StateDump.BLOCKS.has(block):
			relevant.append(block)
	if not relevant.is_empty():
		for block in relevant:
			print("    块 %s 不一样。甲：\n%s\n    乙：\n%s" % [block,
				String(snapshot_a[block]), String(snapshot_b[block])])
	eq(relevant, PackedStringArray(), "信号局读档，状态逐块相同（不一样：%s）" % "、".join(relevant))
	eq(_ended.size(), 0, "没有发 level_ended")
	print("    信号：用例共 %d 毫秒" % [Time.get_ticks_msec() - started])
	game.free()
	World.reset()
	tree.paused = false
