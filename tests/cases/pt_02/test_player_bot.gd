extends "res://tests/support/test_case.gd"
## PT-02a 代打机器人核心的测试。规格：docs/plans/pt/02_代打机器人.md 第 6.1 节
## （b93529b 修订版，共 10 条）。
## 起正式关卡的测试把存档指到别的文件，别写玩家的真存档。

const Bot := preload("res://scripts/dev/player_bot.gd")
const MAIN := preload("res://scenes/main.tscn")
const TEST_SAVE := "user://test_pt_02_save.json"

var game: Node = null
var bot: Node = null
var real_save_path: String = ""


func setup() -> void:
	World.reset()
	GameClock.reset()
	World.rng.seed = 20261128
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	real_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()


func teardown() -> void:
	super.teardown()
	if bot != null and is_instance_valid(bot):
		bot.free()
	bot = null
	if game != null and is_instance_valid(game):
		game.free()
	game = null
	tree.paused = false
	World.reset()
	GameClock.reset()
	SaveData.file_path = real_save_path
	SaveData.load_data()


## merged() 的结果，先断言 errors 是空的，返回合并后的参数（含 name）
func _profile(key: String, overrides: Dictionary) -> Dictionary:
	var result: Dictionary = Bot.merged(key, overrides)
	ok(result["errors"].is_empty(), "画像 %s 合并没有错误（%s）" % [key, str(result["errors"])])
	return result["profile"]


## 开一局（重开时先清掉上一局的世界、机器人、关卡场景）。
## 英雄不是默认解锁的（比如山丘之王）要先 SaveData.heroes[key] = true
func _open_level(key: String, hero_key: String = "hu_archmage") -> void:
	if bot != null and is_instance_valid(bot):
		bot.free()
	bot = null
	if game != null and is_instance_valid(game):
		game.free()
	game = null
	World.reset()
	GameClock.reset()
	World.rng.seed = 20261128
	game = MAIN.instantiate()
	game.level_key = key
	game.hero_key = hero_key
	game.round_seed_override = 20261128
	tree.root.add_child(game)


func _attach_bot(profile_data: Dictionary) -> void:
	bot = Bot.new()
	bot.name = "PlayerBot"
	game.add_child(bot)
	bot.setup(game, profile_data, 20261128)


func _find_camp(id: String):
	for camp in World.camps:
		if is_instance_valid(camp) and String(camp.camp_instance_id) == id:
			return camp
	return null


## 学过的召唤技能里排在前面的那个的下标（大法师的水元素是 1）；没有返回 -1
func _summon_skill(hero) -> int:
	for i in hero.skill_count():
		var data = hero.skill_data(i)
		if data.target == "none" and data.summon_key != "":
			return i
	return -1


## 按技能的 data key 找下标（大招不写死数字）；没有返回 -1
func _find_skill_by_key(hero, key: String) -> int:
	for i in hero.skill_count():
		if String(hero.skill_data(i).key) == key:
			return i
	return -1


## 轨迹里有没有这样一条放技能记录（skill 是技能下标）
func _trace_has_cast(ult: int) -> bool:
	for row in bot.trace():
		if row is Dictionary and String(row.get("kind", "")) == "cast" \
				and int(row.get("skill", -1)) == ult:
			return true
	return false


## 等斥候营被清掉，最多 45 秒。返回营地节点（null = 没等到）
func _clear_scouts():
	var camp = _find_camp("tutorial_scouts")
	ok(camp != null, "找到了斥候营")
	if camp == null:
		return null
	var waited := 0
	while not camp.is_captured and waited < 45 * 60:
		await frames(15)
		waited += 15
	ok(camp.is_captured, "45 秒内清掉了斥候营（用了 %.1f 秒）" % (waited / 60.0))
	if not camp.is_captured:
		return null
	return camp


## 不开局：画像表能读、合并正确、defaults 不被改到
func test_profiles_load_and_merge() -> void:
	await frames(2)
	var all: Dictionary = Bot.load_profiles()
	ok(all.has("defaults"), "表里有 defaults")
	var profiles: Dictionary = all.get("profiles", {})
	for key in ["expert", "average", "novice"]:
		ok(profiles.has(key), "表里有画像 %s" % key)
	var novice: Dictionary = Bot.merged("novice", {})
	ok(novice["errors"].is_empty(), "novice 合并没有错误")
	eq(String(novice["profile"]["route"]), "nearest", "novice 的 route 是 nearest")
	var expert: Dictionary = Bot.merged("expert", {})
	ok(expert["errors"].is_empty(), "expert 合并没有错误")
	eq(String(expert["profile"]["route"]), "briefing", "合并过 novice 之后 defaults 的 route 还是 briefing")
	var nobody: Dictionary = Bot.merged("nobody", {})
	ok(not nobody["errors"].is_empty(), "画像不存在要记错误")
	var unknown: Dictionary = Bot.merged("expert", {"nope": 1.0})
	ok(not unknown["errors"].is_empty(), "不认识的参数要记错误")
	var tweaked: Dictionary = Bot.merged("expert", {"decide_seconds": 2.0})
	near(float(tweaked["profile"]["decide_seconds"]), 2.0, 0.001, "调用方的 overrides 生效")


## 熟练画像：45 秒内清掉斥候营、升到 2 级、放过技能、英雄没倒
func test_expert_clears_first_camp() -> void:
	await frames(2)
	_open_level("tutorial")
	_attach_bot(_profile("expert", {}))
	if await _clear_scouts() == null:
		return
	eq(int(game.hero.level), 2, "英雄升到 2 级")
	ok(int(bot.counts["casts"]) >= 1, "放过技能（%s 次）" % str(bot.counts["casts"]))
	ok(not game.hero.dead, "英雄没倒")


## 新手画像：就近走（先去轻营地 tutorial_road，V4-03 换地图以后它离出生点最近；以前是 tutorial_shop）、不放技能、学技能要等 10 秒
func test_novice_goes_to_nearest_camp() -> void:
	await frames(2)
	_open_level("tutorial")
	_attach_bot(_profile("novice", {}))
	ok(not bot._route.is_empty(), "路线至少一座营")
	if bot._route.is_empty():
		return
	eq(String(bot._camp_id(bot._route[0])), "tutorial_road", "就近走先去离出生点最近的营地（tutorial_road，V4-03 换地图起）")
	await seconds(5)
	eq(int(bot.counts["casts"]), 0, "新手不放技能")
	eq(int(game.hero.skill_points), 1, "学技能还没开始（要等 10 秒）")


## 路线要覆盖每一关的全部营地；漏写的接在最后、写错的名字被忽略。
## 营地改过名以后（V3-03 换过一次），机器人不能再悄悄地什么都不打
func test_route_covers_every_camp() -> void:
	for level_key in ["tutorial", "standard", "boss"]:
		await frames(2)
		_open_level(level_key)
		_attach_bot(_profile("expert", {}))
		eq(bot._route.size(), World.camps.size(), "%s：默认路线写全了 %d 个营地" % [level_key, World.camps.size()])
		var ids: Array[String] = []
		for camp in bot._route:
			if not ids.has(String(bot._camp_id(camp))):
				ids.append(String(bot._camp_id(camp)))
		eq(ids.size(), bot._route.size(), "%s：路线里没有重复的营地" % level_key)
	await frames(2)
	_open_level("standard")
	_attach_bot(_profile("expert", {"routes": {"standard": ["std_shop", "no_such_camp"]}}))
	eq(bot._route.size(), 16, "只写了一个营地、还写错一个：路线上还是 16 个营地")
	eq(String(bot._camp_id(bot._route[0])), "std_shop", "写了的那个排第一")
	ok(String(bot._camp_id(bot._route[1])) != "std_shop", "漏写的营地接在后面")


## 清完营发呆：发呆时长 4 秒乘 0.5 到 1.5 的随机数，最短 2 秒；
## 每 0.5 秒看一次，不管随机数是多少都能看到 3 次以上
func test_daze_after_camp() -> void:
	await frames(2)
	_open_level("tutorial")
	_attach_bot(_profile("expert", {"daze_after_camp": 4.0}))
	if await _clear_scouts() == null:
		return
	var daze_count := 0
	var moving_in_daze := 0
	var saw_other := false
	for i in 16:
		await frames(30)
		if String(bot.state) == "daze":
			daze_count += 1
			if game.hero.is_moving():
				moving_in_daze += 1
		else:
			saw_other = true
	ok(daze_count >= 3, "至少 3 次在发呆（实际 %d）" % daze_count)
	eq(moving_in_daze, 0, "发呆时英雄都不在移动")
	ok(saw_other, "16 次里出现过不是 daze 的状态")


## 残血撤退、回血、回来接着打：看到撤退结束就停，不跑满固定秒数
## （回去接着打营地血量还会掉，会开始第二次撤退）。
## 阈值 0.6 必须小于回血出口 0.8：原来的 0.9 大于出口，血一回到 80% 撤退就结束、
## 下一想又低于阈值再撤，永远出不了撤退状态
func test_retreat_heal_and_return() -> void:
	await frames(2)
	_open_level("tutorial")
	_attach_bot(_profile("expert", {"retreat_hp_ratio": 0.6}))
	var hero = game.hero
	hero.hp = hero.max_hp() * 0.5
	var retreated := false
	for i in 10:
		await frames(60)
		if String(bot.state) == "retreat":
			retreated = true
			break
	ok(retreated, "10 秒内开始撤退（state=%s retreats=%s）" % [str(bot.state), str(bot.counts["retreats"])])
	if not retreated:
		return
	var final_state := ""
	var ratio_at_end := -1.0
	for i in 45:
		await frames(60)
		if String(bot.state) != "retreat":
			final_state = String(bot.state)
			ratio_at_end = float(hero.hp) / float(hero.max_hp())
			break
	ok(final_state != "", "45 秒内撤退结束（state=%s retreats=%s ratio=%.3f）"
		% [String(bot.state), str(bot.counts["retreats"]), float(hero.hp) / float(hero.max_hp())])
	eq(int(bot.counts["retreats"]), 1, "只撤退了一次（实际 %s）" % str(bot.counts["retreats"]))
	eq(final_state, "camp", "回完血回来接着打营地")
	ok(ratio_at_end >= 0.8, "撤退结束时血量比例 ≥ 0.8（实际 %.3f）" % ratio_at_end)


## 开打新营地之前先整备：血不到八成先回家领补给；召唤在冷却就原地等，转好了出发的那一下就召唤。
## 条件都由测试直接摆，不照实战写：血量要测试设（一场架挨多少打每次不一样）；
## "等召唤"要测试先放一次（野怪追到基地门口时英雄站着自动还手，一次撤退拖到 47 秒，
## 水元素的冷却早就转好了，撤退回来不会出现 wait）
func test_prepare_before_camp() -> void:
	await frames(2)
	# 1. 血量 75%：先回家，回到八成才再去打
	_open_level("tutorial")
	_attach_bot(_profile("expert", {}))
	await seconds(2)
	var hero = game.hero
	hero.hp = hero.max_hp() * 0.75
	bot.target_camp = null
	var saw_retreat := false
	var final_ratio := -1.0
	for i in 70:
		await frames(60)
		if String(bot.state) == "retreat":
			saw_retreat = true
		if saw_retreat and String(bot.state) == "camp":
			final_ratio = float(hero.hp) / float(hero.max_hp())
			break
	ok(saw_retreat, "血量不到八成，先回家")
	ok(final_ratio >= 0.8, "再去打营地的时候血量比例 >= 0.8（实际 %.3f）" % final_ratio)
	eq(int(bot.counts["casts"]), 2, "回家以后又召唤了一次水元素")
	# 2. 召唤在冷却：血是满的也不出发，站在原地等；转好了出发的那一下就召唤
	_open_level("tutorial")
	_attach_bot(_profile("expert", {}))
	await frames(2)
	hero = game.hero
	var skill := _summon_skill(hero)
	eq(hero.learn_skill(skill), true, "测试替机器人先学召唤技能")
	eq(hero.cast_skill(skill), true, "测试替机器人先放一次，让召唤进入冷却")
	var spawn: Vector2 = hero.global_position
	await seconds(2)
	eq(String(bot.state), "wait", "召唤没转好，先等着")
	near(hero.global_position.distance_to(spawn), 0.0, 10.0, "等着的时候站在原地")
	eq(int(bot.counts["casts"]), 0, "等着的时候不放技能")
	var waited := 0
	while String(bot.state) == "wait" and waited < 45:
		await seconds(1)
		waited += 1
	eq(String(bot.state), "camp", "召唤转好了就出发（等了 %d 秒）" % waited)
	eq(int(bot.counts["casts"]), 1, "出发的那一下就把水元素召唤出来")
	# 3. 不整备：带着 75% 的血直接去打
	_open_level("tutorial")
	_attach_bot(_profile("expert", {"prepare_before_camp": false}))
	await seconds(2)
	hero = game.hero
	hero.hp = hero.max_hp() * 0.75
	bot.target_camp = null
	await seconds(2)
	eq(String(bot.state), "camp", "不整备，带着 75% 的血直接去打")
	eq(int(bot.counts["casts"]), 1, "没有重新召唤")
	# 4. 不整备：召唤没转好也直接去打
	_open_level("tutorial")
	_attach_bot(_profile("expert", {"prepare_before_camp": false}))
	await frames(2)
	hero = game.hero
	skill = _summon_skill(hero)
	hero.learn_skill(skill)
	hero.cast_skill(skill)
	await seconds(2)
	eq(String(bot.state), "camp", "不整备，召唤没转好也直接去打")


## 熟练画像打巨魔哨营撤了以后人活着回来（原来的写法每次撤退都被追死）。
## "在巨魔哨营撤过"看轨迹里的那一行，不数撤退次数：02b 的"不被贴身"让英雄掉血变慢，
## 第 2 次撤退推迟到第 137 秒，120 秒里只数得到 1 次。
## 路线由这条用例自己给（斥候营 → 商店营，其余接在最后）：V4-03 换地图以后默认路线里商店营排到第五个，120 秒走不到
func test_expert_retreat_survives() -> void:
	await frames(2)
	_open_level("tutorial")
	_attach_bot(_profile("expert", {"routes": {"tutorial": ["tutorial_scouts", "tutorial_shop"]}}))
	var hero_deaths := [0]
	listen(World.unit_died, func(unit, _killer) -> void:
		if unit == game.hero:
			hero_deaths[0] += 1)
	var saw_retreat := false
	var saw_other := false
	for i in 120:
		await frames(60)
		if String(bot.state) == "retreat":
			saw_retreat = true
		else:
			saw_other = true
	eq(int(hero_deaths[0]), 0, "120 秒里英雄阵亡 0 次（实际 %d）" % int(hero_deaths[0]))
	ok(_trace_has_state("retreat", "tutorial_shop"), "在英雄商店营地撤过（轨迹里有 state=retreat、camp=tutorial_shop 的行）")
	ok(saw_retreat, "状态出现过 retreat")
	ok(saw_other, "状态出现过不是 retreat 的（撤退结束过，人活着回来了）")


## 同一个营地撤够 2 次就先放着；give_up_after_retreats 为 0 就永不放弃。
## "放着"看两头：放着之后不再去打它；轨迹里记了放着的是哪个营地。
## 不能看"之后状态有没有变回 camp"：撤退一结束机器人会去打路线上的下一个营地，那是对的。
## 专门试机制：把重营地食人魔山谷排到路线最前面（1 级的英雄打不动它），不靠中营地恰好打不动
func test_give_up_after_retreats() -> void:
	await frames(2)
	_open_level("tutorial")
	_attach_bot(_profile("expert", {"routes": {"tutorial": ["tutorial_ogres", "tutorial_scouts", "tutorial_shop"]}}))
	var waited := 0
	while not bot._deferred.has("tutorial_ogres") and waited < 200:
		await seconds(1)
		waited += 1
	ok(bot._deferred.has("tutorial_ogres"), "200 秒内 tutorial_ogres 被先放着（实测第 %d 秒）" % waited)
	var level_then := int(game.hero.level)
	var went_back := false
	for i in 30:
		await seconds(1)
		if int(game.hero.level) > level_then:
			break   # 升了级：放出来重打是对的，不接着看
		if _target_is("tutorial_ogres"):
			went_back = true
	eq(went_back, false, "放着之后的 30 秒里没有再去打食人魔山谷")
	var give_up_rows := 0
	for row in bot.trace():
		if row is Dictionary and String(row.get("kind", "")) == "give_up" \
				and String(row.get("camp", "")) == "tutorial_ogres":
			give_up_rows += 1
	eq(give_up_rows, 1, "轨迹里“食人魔山谷先放着”的行正好一条")
	# 第二局：永不放弃
	_open_level("tutorial")
	_attach_bot(_profile("expert", {"give_up_after_retreats": 0,
		"routes": {"tutorial": ["tutorial_ogres", "tutorial_scouts", "tutorial_shop"]}}))
	var deferred_seen_2 := false
	for i in 150:
		await seconds(1)
		if not bot._deferred.is_empty():
			deferred_seen_2 = true
			break
	eq(deferred_seen_2, false, "give_up_after_retreats 为 0 时 _deferred 一直是空的")


## 轨迹里有没有这样一行状态记录
func _trace_has_state(state: String, camp: String) -> bool:
	for row in bot.trace():
		if row is Dictionary and String(row.get("kind", "")) == "state" \
				and String(row.get("state", "")) == state and String(row.get("camp", "")) == camp:
			return true
	return false


## 机器人现在的目标营地是不是这个名字的营地
func _target_is(camp: String) -> bool:
	return is_instance_valid(bot.target_camp) and bot._camp_id(bot.target_camp) == camp


## 同一个种子两次 20 秒的轨迹一样
func test_same_seed_same_trace() -> void:
	await frames(2)
	var a: Dictionary = await _run_and_sample()
	var b: Dictionary = await _run_and_sample()
	ok(Vector2(b["pos_x"], b["pos_y"]).is_equal_approx(Vector2(a["pos_x"], a["pos_y"])),
		"两次英雄位置一样（%s 对 %s）" % [str(a["pos_x"]) + "," + str(a["pos_y"]), str(b["pos_x"]) + "," + str(b["pos_y"])])
	near(float(b["hp"]), float(a["hp"]), 0.001, "两次血量一样")
	near(float(b["xp"]), float(a["xp"]), 0.001, "两次经验一样")
	eq(int(b["gold"]), int(a["gold"]), "两次友军的金一样（%d 对 %d）" % [int(b["gold"]), int(a["gold"])])


## 开一局、挂熟练机器人、跑 20 秒，取英雄位置、血量、经验和友军的金
func _run_and_sample() -> Dictionary:
	_open_level("tutorial")
	_attach_bot(_profile("expert", {}))
	await frames(2)
	await seconds(20)
	var hero = game.hero
	var ally: Dictionary = game.side("ally")
	return {
		"pos_x": float(hero.global_position.x),
		"pos_y": float(hero.global_position.y),
		"hp": float(hero.hp),
		"xp": float(hero.xp),
		"gold": int(ally["player"].gold),
	}


## 路线打完之后：友军大脑还在集结就在等；不让跟团就闲着
func test_push_waits_for_army() -> void:
	await frames(2)
	_open_level("tutorial")
	_attach_bot(_profile("expert", {}))
	bot._route.clear()
	await seconds(3)
	var ally: Dictionary = game.side("ally")
	var brain = ally.get("army")
	ok(is_instance_valid(brain) and brain.state != brain.State.ATTACK, "第一局友军大脑还没进攻")
	eq(String(bot.state), "wait", "路线空了就在等队友集结")
	_open_level("tutorial")
	_attach_bot(_profile("expert", {"join_push": false}))
	bot._route.clear()
	await seconds(3)
	eq(String(bot.state), "idle", "不让跟团就闲着")


## 营地的名字把同 key 的几个营地分开（02c）：标准关有四个轻营地（V4-03 起）、key 相同。
## 有实例 id 时名字就是它（V3-03 起都有）；把实例 id 抹掉，名字退回“key@x,y”，靠位置分得开
func test_camp_names_tell_twins_apart() -> void:
	await frames(2)
	_open_level("standard")
	_attach_bot(_profile("expert", {}))
	var names: Array[String] = []
	var light_names: Array[String] = []
	for camp in World.camps:
		if not is_instance_valid(camp):
			continue
		var camp_name := String(bot._camp_id(camp))
		if String(camp.camp_instance_id) == "":
			var expected := "%s@%d,%d" % [String(camp.camp_key), int(camp.global_position.x), int(camp.global_position.y)]
			eq(camp_name, expected, "没有实例 id 的营地，名字是“key@x,y”")
		else:
			eq(camp_name, String(camp.camp_instance_id), "有实例 id 的营地，名字就是它")
		if not names.has(camp_name):
			names.append(camp_name)
		if String(camp.camp_key) == "camp_normal_light":
			light_names.append(camp_name)
	eq(names.size(), World.camps.size(), "16 个营地的名字各不相同")
	eq(light_names.size(), 4, "标准关有四个轻营地（V4-03 起）")
	ok(light_names.has("std_near") and light_names.has("std_west") and light_names.has("std_east") and light_names.has("std_south"),
		"四个轻营地的名字是 std_near、std_west、std_east、std_south（实际 %s）" % str(light_names))
	var stripped: Array[String] = []
	for camp in World.camps:
		if is_instance_valid(camp) and String(camp.camp_key) == "camp_normal_light":
			camp.camp_instance_id = ""
			stripped.append(String(bot._camp_id(camp)))
	eq(stripped.size(), 4, "抹掉实例 id 的还是这四个")
	var all_distinct := true
	for i in stripped.size():
		for j in range(i + 1, stripped.size()):
			if stripped[i] == stripped[j]:
				all_distinct = false
	ok(stripped.size() == 4 and all_distinct and stripped[0].begins_with("camp_normal_light@"),
		"没有实例 id 时名字是“key@x,y”，四个各不相同（实际 %s）" % str(stripped))


## 大招画像参数（02d）：默认开、新手关、--bot 能覆盖
func test_ult_use_profile_param() -> void:
	await frames(2)
	for key in ["expert", "average"]:
		var merged: Dictionary = Bot.merged(key, {})
		ok(merged["errors"].is_empty(), "画像 %s 合并没有错误（%s）" % [key, str(merged["errors"])])
		eq(bool(merged["profile"]["ult_use"]), true, "%s 的 ult_use 是真（用默认）" % key)
	var novice: Dictionary = Bot.merged("novice", {})
	ok(novice["errors"].is_empty(), "novice 合并没有错误")
	eq(bool(novice["profile"]["ult_use"]), false, "novice 的 ult_use 是假（新手不放技能）")
	var off: Dictionary = Bot.merged("expert", {"ult_use": false})
	ok(off["errors"].is_empty(), "--bot ult_use=false 不记错误")
	eq(bool(off["profile"]["ult_use"]), false, "--bot ult_use=false 能覆盖默认的真")


## 保命传送（02d）：血量掉到撤退线的一半以下、身边有敌人，大法师用群体传送
## 直接传回友军主基地。敌兵打不死英雄的办法选了“每帧把血量按住”：
## 不碰敌兵的内部状态，改动最小；血量被按住也不影响断言（看冷却和位置）
func test_ult_mass_teleport_saves_low_hero() -> void:
	await frames(2)
	_open_level("tutorial")
	_attach_bot(_profile("expert", {}))
	var hero = game.hero
	hero.gain_xp(2100.0)   # 直接练到 6 级，6 个技能点
	var ult := _find_skill_by_key(hero, "mass_teleport")
	ok(ult >= 0, "大法师有群体传送")
	if ult < 0:
		return
	eq(hero.learn_skill(ult), true, "测试替机器人先学群体传送")
	var ally: Dictionary = game.side("ally")
	var hall = ally.get("hall")
	ok(is_instance_valid(hall) and not hall.dead, "友军主基地在")
	if not is_instance_valid(hall) or hall.dead:
		return
	hero.hp = hero.max_hp() * 0.25   # 低于撤退线 0.6 的一半
	var enemy_player = World.player_of_team(World.TEAM_ENEMY)
	var spawned: Array = []
	for j in 2:
		spawned.append(World.spawn_unit("or_grunt", enemy_player,
			hero.global_position + Vector2(110.0, 0.0).rotated(TAU * float(j) / 2.0)))
	var cast_seen := false
	for i in 3 * 60:
		await frames(1)
		if not is_instance_valid(hero) or hero.dead:
			break
		hero.hp = hero.max_hp() * 0.25   # 每帧按住血量，别让两个敌兵把英雄打死
		if hero.cooldown_left(ult) > 0.0:   # 群体传送只有这一处会放，冷却在转就是放成了
			cast_seen = true
			break
	ok(cast_seen, "3 秒内放了保命传送")
	ok(hero.global_position.distance_to(hall.global_position) <= 300.0,
		"英雄传到了友军主基地旁（离主基地 %d 像素）" % int(hero.global_position.distance_to(hall.global_position)))
	ok(_trace_has_cast(ult), "轨迹里有放大招的 cast 记录")
	for unit in spawned:
		if is_instance_valid(unit):
			unit.free()


## 残血开大（02d）：山丘之王血量低于一半、身边 300 像素内有 3 个敌人，
## 直接开天神下凡（不在营地边上，_cast 的“只在重营放”管不着这一路）。
## 同样每帧按住血量：开大会回 500 血，按回去也不影响断言（断言只看冷却和轨迹）
func test_ult_avatar_at_low_hp() -> void:
	await frames(2)
	SaveData.heroes["hu_mountain_king"] = true   # main.gd 会把没解锁的英雄退回默认
	_open_level("standard", "hu_mountain_king")
	_attach_bot(_profile("expert", {}))
	var hero = game.hero
	eq(String(hero.stats.key), "hu_mountain_king", "这局的英雄是山丘之王")
	hero.gain_xp(2100.0)   # 直接练到 6 级，6 个技能点
	var ult := _find_skill_by_key(hero, "avatar")
	ok(ult >= 0, "山丘之王有天神下凡")
	if ult < 0:
		return
	eq(hero.learn_skill(ult), true, "测试替机器人先学天神下凡")
	hero.hp = hero.max_hp() * 0.45   # 低于一半
	var enemy_player = World.player_of_team(World.TEAM_ENEMY)
	var spawned: Array = []
	for j in 3:
		spawned.append(World.spawn_unit("or_grunt", enemy_player,
			hero.global_position + Vector2(110.0, 0.0).rotated(TAU * float(j) / 3.0)))
	var cast_seen := false
	for i in 3 * 60:
		await frames(1)
		if not is_instance_valid(hero) or hero.dead:
			break
		hero.hp = hero.max_hp() * 0.45   # 每帧按住血量，别让三个敌兵把英雄打死
		if hero.cooldown_left(ult) > 0.0:   # 天神下凡冷却 180 秒，在转就是放成了
			cast_seen = true
			break
	ok(cast_seen, "3 秒内开了天神下凡（冷却 %s）" % str(hero.cooldown_left(ult)))
	ok(_trace_has_cast(ult), "轨迹里有放大招的 cast 记录")
	for unit in spawned:
		if is_instance_valid(unit):
			unit.free()
