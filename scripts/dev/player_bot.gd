extends Node
## 代打机器人（PT-02）：替玩家操作英雄——按路线打营地、学技能、放技能、残血
## 撤退回血、用补给、选三选一、开打新营地之前先整备、打不动的营地先放着；
## 配合和走位（02b）：点名营地（5.4 的 d 步）、远程英雄不被贴身（5.4 的 b2 步、5.9）、
## 防守信号与回防（5.10）、轨迹（5.11）；
## 大招（02d）：任何状态都想一想放不放——群体传送保命 / 回防、残血开天神下凡。
## V3 的玩法（可选，2026-12-15 加，默认全关）：技能卡三选一（use_cards）、英雄商店买装备（use_shop）、
## 买升级书（use_books）、雇佣兵营地和地精实验室（use_mercenaries、use_lab）、开矿（use_expansion）；
## V4-06 加了买药水（use_potions）：血或蓝低于 potion_low、商店开着就买一瓶对应的药水当场喝。
## 每一项一个开关，用 --bot 键=true 打开；关着的时候机器人的一举一动和没加这些功能以前一样。
## 轨迹通过记录器的 extras 并进记录（03 的启动器来做）。
## 不进正式场景，由单局启动器（PT-03）挂到关卡场景上；测试里自己挂。
## 只走玩家的正式入口（PT 总览 3.4）：issue_move / issue_attack / issue_attack_move、
## learn_skill / cast_skill、blueprints.choose、hero_command.request_use_field_supply、
## hero_command._send_signal；V3 起的界面按钮调的那一批：ally_techs.choose、skill_upgrades.take、
## shops.buy / buy_book / buy_mercenaries / buy_tech、expansions.request_build；
## 不直接改英雄、守卫、营地的任何状态。随机数只用自己的 _rng（种子 = 本局种子 ^
## "bot:画像名" 的 hash），不碰 World.rng；计时一律 GameClock.now。
## 规格：docs/plans/pt/02_代打机器人.md（b93529b 修订版）

const PROFILE_PATH := "res://data/player_profiles.json"
const SHOP_BUY := {"hero_shop": "buy", "mercenary": "buy_mercenaries", "lab": "buy_tech"}   # 三家商店各自的买法（界面上的按钮调的就是它们）

var game: Node = null                # 关卡场景（main.gd）
var hero = null                      # 不标类型：关卡重开时它会变成已释放的对象
var profile: Dictionary = {}         # 合并后的参数
var state: String = "idle"           # 现在在干什么，见 5.1
var counts: Dictionary = {"orders": 0, "casts": 0, "signals": 0, "retreats": 0, "supplies": 0,
	"cards": 0, "buys": 0}     # cards：选走的技能卡；buys：买的东西（装备、书、雇佣兵、队友科技）
var target_camp = null               # 现在在打的营地；用之前先 is_instance_valid

var _rng := RandomNumberGenerator.new()
var _route: Array = []               # 打营地的顺序（营地节点），用时先 is_instance_valid
var _next_think: float = 0.0         # 下一次想的时间
var _daze_until: float = -INF        # 发呆到什么时候
var _was_dead: bool = false          # 上一次想的时候英雄是死的
var _camp_arrived_at: float = 0.0    # 开始打当前营地的时间
var _retreating: bool = false        # 在撤退
var _retreat_started_at: float = 0.0 # 这次撤退从什么时候开始
var _low_hp_since: float = -INF      # 第一次发现血量低于阈值的时间
var _learn_waiting: bool = false     # 已经在等学技能
var _learn_at: float = 0.0           # 到这个时间才学
var _offer_key: String = ""          # 正在等的三选一候选（营地 id | 槽位号）
var _offer_seen_at: float = 0.0      # 第一次看到这份候选的时间
var _camp_retreats: Dictionary = {}  # 营地 id -> 这一轮连续撤退了几次
var _director_connected := false    # 波次导演的信号连上了没有
var _director_retry := 0.0
var _warned_at := -INF              # 最近一次敌军预警的时间
var _active_waves: Dictionary = {}  # 出发了还没结束的波次 id
var _camp_effort: Dictionary = {}   # 营地 id -> 在它身上累计花的时间
var _last_signal_at := -INF
var _trace: Array = []              # 轨迹
var _last_state := ""
var _deferred: Dictionary = {}       # 营地 id -> {"level": 升到几级再来, "until": 到什么时候无论如何再试}
var _card_key: String = ""           # 正在等的技能卡待选（技能 | 三张卡的 key）
var _card_seen_at: float = 0.0       # 第一次看到这份待选的时间
var _next_spend_at: float = -INF     # 下一次逛街的时间
var _expansion_ready_at: float = -INF  # 第一次看到分矿可以下令的时间


## 读画像表。读不了返回空字典，并 print 一行原因（读不懂不要让引擎打 ERROR）
static func load_profiles() -> Dictionary:
	if not FileAccess.file_exists(PROFILE_PATH):
		print("PLAYER_BOT: 找不到画像文件 ", PROFILE_PATH)
		return {}
	var json := JSON.new()
	var err: int = json.parse(FileAccess.get_file_as_string(PROFILE_PATH))
	if err != OK:
		print("PLAYER_BOT: 画像文件读不了（行 %d：%s）" % [json.get_error_line(), json.get_error_message()])
		return {}
	var data = json.get_data()
	if not (data is Dictionary):
		print("PLAYER_BOT: 画像文件不是 JSON 对象")
		return {}
	return data


## 合出一份参数：defaults 深拷贝，画像 overrides 合进去，再把调用方的 overrides 合上去；
## 不认识的键记一条错误但照合。defaults 本身不会被改到。
static func merged(profile_key: String, overrides: Dictionary) -> Dictionary:
	var errors: Array[String] = []
	var all: Dictionary = load_profiles()
	var params: Dictionary = {}
	if all.has("defaults") and all["defaults"] is Dictionary:
		params = all["defaults"].duplicate(true)
	else:
		errors.append("defaults 不存在")
	var profiles: Dictionary = all.get("profiles", {})
	if profiles.has(profile_key):
		var entry: Dictionary = profiles[profile_key]
		_merge_overrides(params, entry.get("overrides", {}), errors, profile_key)
	else:
		errors.append("画像 %s 不存在" % profile_key)
	_merge_overrides(params, overrides, errors, "调用方")
	params["name"] = profile_key
	return {"profile": params, "errors": errors}


static func _merge_overrides(params: Dictionary, overrides: Dictionary, errors: Array[String], source: String) -> void:
	for key in overrides:
		if String(key).begins_with("_"):
			continue
		if not params.has(key):
			errors.append("%s 的参数 %s 不认识，照合" % [source, key])
		params[key] = overrides[key]


## 关卡场景进场景树之后调用。profile_data 要是 merged() 的结果里的 "profile"（含 "name"）
func setup(game_node: Node, profile_data: Dictionary, run_seed: int) -> void:
	game = game_node
	hero = game.hero
	profile = profile_data
	_rng.seed = run_seed ^ ("bot:%s" % profile["name"]).hash()
	_build_route()
	_next_think = GameClock.now + _pf("decide_seconds")
	EventBus.camp_captured.connect(_on_camp_captured)
	_try_connect_director()


func _exit_tree() -> void:
	if EventBus.camp_captured.is_connected(_on_camp_captured):
		EventBus.camp_captured.disconnect(_on_camp_captured)
	if _director_connected and game != null and is_instance_valid(game):
		var director = game.enemy_wave_controller()
		if director != null and is_instance_valid(director) and director.wave_state_changed.is_connected(_on_wave_state):
			director.wave_state_changed.disconnect(_on_wave_state)


func _pf(key: String) -> float:
	return float(profile.get(key, 0.0))


func _pb(key: String) -> bool:
	return bool(profile.get(key, false))


func _ps(key: String) -> String:
	return String(profile.get(key, ""))


func _hp_ratio() -> float:
	return float(hero.hp) / float(hero.max_hp())


## 想（5.3）。没到下一次想的时间就什么都不做；到了先设下一次的时间再按顺序判断，
## 遇到 return 就等下一次。想完以后比较 state，变了就在轨迹里记一行（5.11）
func _physics_process(delta: float) -> void:
	if game == null or not is_instance_valid(game) or game.ended:
		return
	if not _director_connected:
		_director_retry += delta
		if _director_retry >= 1.0:
			_director_retry = 0.0
			_try_connect_director()
	_think()
	if state != _last_state:
		_last_state = state
		_trace.append({"t": GameClock.now, "kind": "state", "state": state,
			"camp": _camp_id(target_camp) if is_instance_valid(target_camp) else ""})


## 轨迹（5.11）：机器人做过什么的流水
func trace() -> Array:
	return _trace


func _think() -> void:
	if game == null or not is_instance_valid(game) or game.ended:
		return
	if hero == null or not is_instance_valid(hero):
		return
	var now := GameClock.now
	if now < _next_think:
		return
	_next_think = now + _pf("decide_seconds")
	# V3 的玩法不占这一想：选了卡、买了东西、下了开矿令，下面照常打仗。英雄倒着、发呆也不耽误
	_pick_card()
	_open_expansion()
	_spend_gold()
	if hero.dead:
		_was_dead = true
		state = "dead"
		return
	if _was_dead:
		_was_dead = false
		target_camp = null
		_daze(_pf("daze_after_respawn"))
	if now < _daze_until:
		state = "daze"
		return
	_pick_blueprint()
	_learn()
	if _try_ultimate():
		return
	if _retreating:
		_tick_retreat()
		return
	if _should_retreat():
		_retreating = true
		_retreat_started_at = now
		counts["retreats"] += 1
		state = "retreat"
		_note_retreat_from_camp()
		return
	if _tick_defend():
		return
	var camp = _current_camp()
	if camp == null:
		_push()
		return
	if target_camp != camp and not _ready_to_engage():
		return
	_fight(camp)


## 打营地的顺序（3.2）。route 可以是 briefing / nearest / random / 直接一个列表
func _build_route() -> void:
	target_camp = null
	_route = []
	var camps: Array = []
	for camp in World.camps:
		if is_instance_valid(camp):
			camps.append(camp)
	if camps.is_empty():
		return
	var spawn := Vector2.ZERO
	if hero != null and is_instance_valid(hero):
		spawn = hero.global_position
	var mode: Variant = profile.get("route", "nearest")
	if mode is Array:
		_route = _route_from_names(mode, camps, spawn)
		return
	var mode_text := String(mode)
	if mode_text == "briefing":
		var routes: Dictionary = profile.get("routes", {})
		var level_key := ""
		if game != null and is_instance_valid(game):
			level_key = String(game.level.get("key", ""))
		if routes.has(level_key):
			var names: Array = routes[level_key]
			_route = _route_from_names(names, camps, spawn)
			return
		mode_text = "nearest"
	if mode_text == "nearest":
		_route = _route_nearest(camps, spawn)
	elif mode_text == "random":
		_route = camps.duplicate()
		_shuffle(_route)


## 列表里的名字可以是营地的 id 或 key；同一类营地有多个时，离出生点近的排前面。
## 没对上任何营地的名字、没写进列表的营地，都打一行出来；漏掉的营地接在路线最后（离前一个营地近的排前面）。
## 不这样做的话，营地改了名机器人会悄悄地什么都不打（V3-03 换过一次营地的名字）
func _route_from_names(names: Array, camps: Array, spawn: Vector2) -> Array:
	var route: Array = []
	var missing: Array[String] = []
	for name_value in names:
		var wanted := String(name_value)
		var matches: Array = []
		for camp in camps:
			if String(camp.camp_instance_id) == wanted or String(camp.camp_key) == wanted:
				matches.append(camp)
		if matches.is_empty():
			missing.append(wanted)
		if matches.size() > 1:
			matches.sort_custom(func(a, b):
				return a.global_position.distance_to(spawn) < b.global_position.distance_to(spawn))
		route.append_array(matches)
	var left: Array = []
	var unlisted: Array[String] = []
	for camp in camps:
		if not route.has(camp):
			left.append(camp)
			unlisted.append(String(camp.camp_instance_id))
	var from := spawn
	if not route.is_empty():
		from = route[-1].global_position
	while not left.is_empty():
		var next = _nearest(left, from)
		if next == null:
			break
		route.append(next)
		left.erase(next)
		from = next.global_position
	if not missing.is_empty():
		print("PLAYER BOT: 路线里没有对上营地的名字（已忽略）：%s" % ", ".join(missing))
	if not unlisted.is_empty():
		print("PLAYER BOT: 没写进路线、接在最后的营地：%s" % ", ".join(unlisted))
	return route


## 从出生点出发，每次去最近的那个
func _route_nearest(camps: Array, spawn: Vector2) -> Array:
	var remaining: Array = camps.duplicate()
	var route: Array = []
	var from := spawn
	while not remaining.is_empty():
		var best = null
		var best_d := INF
		for camp in remaining:
			var d: float = camp.global_position.distance_to(from)
			if d < best_d:
				best_d = d
				best = camp
		if best == null:
			break
		route.append(best)
		remaining.erase(best)
		from = best.global_position
	return route


## 自己的随机数洗牌，不用全局 shuffle
func _shuffle(arr: Array) -> void:
	for i in range(arr.size() - 1, 0, -1):
		var j := _rng.randi_range(0, i)
		var tmp = arr[i]
		arr[i] = arr[j]
		arr[j] = tmp


## 路线上第一个有效、没被清掉、也没有被先放着的营地；都打完了返回 null
func _current_camp():
	for camp in _route:
		if is_instance_valid(camp) and not camp.is_captured and not _is_deferred(camp):
			return camp
	return null


func _nearest(arr: Array, pos: Vector2):
	var best = null
	var best_d := INF
	for item in arr:
		if not is_instance_valid(item):
			continue
		var d: float = item.global_position.distance_to(pos)
		if d < best_d:
			best_d = d
			best = item
	return best


## 打营地（5.4）。顺序：躲践踏 → 读条不打断 → 退开（b2）→ 放技能 → 点名营地（d）→ 攻击
func _fight(camp) -> void:
	if not is_instance_valid(camp):
		return
	var guards: Array = []
	for guard in camp.guards:
		if is_instance_valid(guard) and not guard.dead:
			guards.append(guard)
	if guards.is_empty():
		return
	if target_camp != camp:
		target_camp = camp
		_camp_arrived_at = GameClock.now
	state = "camp"
	if _pb("dodge_stomp") and _dodge_stomp(guards):
		counts["orders"] += 1
		return
	if hero.channel_count() > 0:
		return
	if _pb("keep_distance") and _back_off(camp, guards):
		counts["orders"] += 1
		return
	if _ps("cast_mode") != "never" and _cast(camp, guards):
		counts["casts"] += 1
	if _pb("signal_camp"):
		var camp_key := _camp_id(camp)
		_camp_effort[camp_key] = float(_camp_effort.get(camp_key, 0.0)) + _pf("decide_seconds")
		if float(_camp_effort[camp_key]) >= _pf("signal_after_seconds") \
				and GameClock.now - _last_signal_at >= _pf("signal_cooldown_seconds"):
			_signal("attack", camp.global_position)
	var target = _nearest(guards, hero.global_position)
	if hero.attack_target != target:
		hero.issue_attack(target)
		counts["orders"] += 1


## 看到踩地板的圈就走出去（5.4）。用了返回真
func _dodge_stomp(guards: Array) -> bool:
	for guard in guards:
		if not is_instance_valid(guard):
			continue
		var warning: Dictionary = guard.camp_stomp_warning()
		if warning.is_empty():
			continue
		var center: Vector2 = warning["center"]
		var radius: float = warning["radius"]
		var to_hero: Vector2 = hero.global_position - center
		if to_hero.length() <= radius - 12.0:
			var dir := Vector2.DOWN
			if to_hero.length() > 0.01:
				dir = to_hero.normalized()
			hero.issue_move(center + dir * (radius + 50.0))
			return true
	return false


## 放技能（5.4）。从 Q 到 R 扫一遍，学到过、冷却好就按技能的 target 处理，放成一个就返回真
func _cast(camp, guards: Array) -> bool:
	var tier := ""
	if is_instance_valid(camp):
		tier = String(camp.data.get("tier", ""))
	var nearest = _nearest(guards, hero.global_position)
	var nearest_pos := Vector2.ZERO
	if nearest != null and is_instance_valid(nearest):
		nearest_pos = nearest.global_position
	for i in hero.skill_count():
		if hero.skill_level(i) <= 0:
			continue
		# 只问“冷却好没有、蓝够不够”。can_cast(i) 不带目标时等于问“能不能对地图原点 (0,0) 放”，
		# 离原点超过射程就永远是假：2026-12-17 查出来，在这以前要选目标的技能（暴风雪、风暴之锤）
		# 只有英雄在地图左上角附近时才放得出来
		if not hero.cannot_cast_reason(i, null, null).is_empty():
			continue
		var data: SkillData = hero.skill_data(i)
		var kind: String = data.target
		if kind == "none":
			# 大招只在重营（档位是 heavy 或没有档位）放
			if data.ultimate and tier != "" and tier != "heavy":
				continue
			if data.radius_px > 0.0:
				if nearest == null or not is_instance_valid(nearest):
					continue
				if nearest_pos.distance_to(hero.global_position) > data.radius_px:
					continue
			if hero.cast_skill(i):
				_trace.append({"t": GameClock.now, "kind": "cast", "skill": i})
				return true
		elif kind == "enemy":
			if nearest == null or not is_instance_valid(nearest):
				continue
			if hero.can_cast(i, nearest_pos, nearest) and hero.cast_skill(i, nearest_pos, nearest):
				_trace.append({"t": GameClock.now, "kind": "cast", "skill": i})
				return true
		elif kind == "point":
			var point: Dictionary = _cast_point(guards, float(data.radius_px))
			if point.is_empty():
				continue
			var pos: Vector2 = point["pos"]
			if hero.can_cast(i, pos) and hero.cast_skill(i, pos):
				_trace.append({"t": GameClock.now, "kind": "cast", "skill": i})
				return true
		# passive、ally：不放
	return false


## 地面技能的落点（5.4）。smart：挑盖住活守卫最多的守卫位置，一样多时取离英雄近的；
## cooldown：最近的守卫的位置。两种都是转好就放，不要求至少盖住几个。
## 没有可用守卫返回空字典
func _cast_point(guards: Array, radius: float) -> Dictionary:
	var nearest = _nearest(guards, hero.global_position)
	if nearest == null or not is_instance_valid(nearest):
		return {}
	if _ps("cast_mode") != "smart":
		return {"pos": nearest.global_position}
	var best_pos: Vector2 = nearest.global_position
	var best_count := -1
	var best_d := INF
	for guard in guards:
		if not is_instance_valid(guard):
			continue
		var center: Vector2 = guard.global_position
		var count := 0
		for other in guards:
			if not is_instance_valid(other):
				continue
			var other_pos: Vector2 = other.global_position
			if other_pos.distance_to(center) <= radius:
				count += 1
		var d: float = center.distance_to(hero.global_position)
		if count > best_count or (count == best_count and d < best_d):
			best_count = count
			best_pos = center
			best_d = d
	if best_count < 0:
		return {}
	return {"pos": best_pos}


## 学技能（5.5）。有技能点就开始等，等够 learn_delay_seconds 才学；
## 还有技能点就重新等一次（下一想重新计时），否则清掉等待
func _learn() -> void:
	if hero.skill_points <= 0:
		_learn_waiting = false
		return
	if not _learn_waiting:
		_learn_waiting = true
		_learn_at = GameClock.now + _pf("learn_delay_seconds")
	if GameClock.now < _learn_at:
		return
	var best := -1
	var best_rank := 99
	for i in hero.skill_count():
		if not hero.can_learn(i):
			continue
		var data: SkillData = hero.skill_data(i)
		var rank := _skill_rank(data)
		if rank < best_rank:
			best_rank = rank
			best = i
	if best >= 0:
		hero.learn_skill(best)
	_learn_waiting = false


## 学哪个（5.5）：大招 > 召唤物 > 点 / 敌人目标 > 其余 none > passive > ally。
## 大招一能学（英雄 6 级）就先学（02d，主对话 2026-12-07 加）：以前它排在最后一个，6 级时的技能点
## 先被召唤物和点目标分光，要到 8 级才学得到，真实对局里一次都没放过
func _skill_rank(data: SkillData) -> int:
	if data.ultimate:
		return 0
	var t: String = data.target
	if t == "none" and data.summon_key != "":
		return 1
	if t == "point" or t == "enemy":
		return 2
	if t == "none":
		return 3
	if t == "passive":
		return 4
	if t == "ally":
		return 5
	return 6


## 大招（02d）：不管在打营地、撤退还是回防，学完技能先看一眼大招能不能放，
## 放成了返回真（这一想到此为止）。还是只走玩家的正式入口。
## ult_use 为假、英雄死了、没学过大招、冷却没好、蓝不够都不放。
## 群体传送（ally）两种情况放，目标都是友军主基地（要有效、没被打掉）：
## 保命（血量比例低于撤退线的一半、英雄周围 250 像素内至少 2 个敌人）和
## 回防（上一步的状态是 defend、人离回防的点超过 800 像素）。
## 天神下凡（none）：血量比例低于 0.5、英雄周围 300 像素内至少 3 个敌人时开；
## "只在重营放"的老规则还在 _cast() 里，不动。
func _try_ultimate() -> bool:
	if not _pb("ult_use") or hero.dead:
		return false
	var skill := -1
	for i in hero.skill_count():
		if hero.skill_level(i) > 0 and hero.skill_data(i).ultimate:
			skill = i
			break
	if skill < 0:
		return false
	var data: SkillData = hero.skill_data(skill)
	if data.target == "ally":
		var ally: Dictionary = game.side("ally")
		var hall = ally.get("hall")
		if not is_instance_valid(hall) or hall.dead:
			return false
		var save_self := _hp_ratio() < _pf("retreat_hp_ratio") * 0.5 \
			and _enemies_near(hero.global_position, float(data.radius_px)) >= 2
		var from_stand: float = hero.global_position.distance_to(_stand_point())
		var go_home := state == "defend" and from_stand > 800.0
		if not save_self and not go_home:
			return false
		if hero.can_cast(skill, hall.global_position, hall) \
				and hero.cast_skill(skill, hall.global_position, hall):
			_trace.append({"t": GameClock.now, "kind": "cast", "skill": skill})
			return true
		return false
	if data.target == "none":
		if _hp_ratio() >= 0.5 or _enemies_near(hero.global_position, 300.0) < 3:
			return false
		if hero.cast_skill(skill):
			_trace.append({"t": GameClock.now, "kind": "cast", "skill": skill})
			return true
	return false


## 英雄周围半径内的活敌人数：World.units 里活着、和英雄敌对的单位
func _enemies_near(pos: Vector2, radius: float) -> int:
	var count := 0
	for unit in World.units:
		if not is_instance_valid(unit) or unit.dead or unit.player == null:
			continue
		if not World.is_hostile(hero.player, unit.player):
			continue
		if unit.global_position.distance_to(pos) <= radius:
			count += 1
	return count


## 三选一（5.6）。第一次看到这份候选记下时间，等够才选
## V3-08 起清掉据点给的是“队友科技”的三选一（ally_techs），不再是建筑蓝图。
## 临时改接 ally_techs；画像参数名和轨迹里的 kind 沿用 blueprint 的，正式更新时再定
func _pick_blueprint() -> void:
	if game.ally_techs == null or not is_instance_valid(game.ally_techs):
		return
	var offer: Dictionary = game.ally_techs.first_pending()
	if offer.is_empty():
		_offer_key = ""
		return
	var key := String(offer.get("source_name", "")) + "|" + str(offer.get("options", []))
	if key != _offer_key:
		_offer_key = key
		_offer_seen_at = GameClock.now
	if GameClock.now - _offer_seen_at < _pf("blueprint_delay_seconds"):
		return
	var options: Array = offer.get("options", [])
	if options.is_empty():
		return
	var pick := _ps("blueprint_pick")
	var choice := String(options[0])
	if pick == "random":
		choice = String(options[_rng.randi_range(0, options.size() - 1)])
	elif pick != "first" and options.has(pick):
		choice = pick
	if game.ally_techs.choose(choice):
		_offer_key = ""
		_trace.append({"t": GameClock.now, "kind": "blueprint", "id": choice})


## 技能卡三选一（V3-06）。use_cards 为假时什么都不做，待选一直留着（游戏里可以"稍后再选"）。
## 第一次看到这份待选记下时间，等够 card_delay_seconds 才选；按 _card_order() 的次序试，
## take 成功一张就停（另外两张作废是游戏自己的规则）
func _pick_card() -> void:
	if not _pb("use_cards"):
		_card_key = ""
		return
	if game.skill_upgrades == null or not is_instance_valid(game.skill_upgrades):
		return
	var entry: Dictionary = game.skill_upgrades.first_pending()
	if entry.is_empty():
		_card_key = ""
		return
	var key := String(entry.get("skill", "")) + "|" + str(entry.get("cards", []))
	if key != _card_key:
		_card_key = key
		_card_seen_at = GameClock.now
	if GameClock.now - _card_seen_at < _pf("card_delay_seconds"):
		return
	for card_key in _card_order(entry):
		if game.skill_upgrades.take(String(card_key)):
			_card_key = ""
			counts["cards"] += 1
			_trace.append({"t": GameClock.now, "kind": "card", "id": String(card_key)})
			return


## 这份待选里先试哪张。best：金卡 → 蓝卡 → 白卡，同一种稀有度按给出的次序；random：用自己的随机数
## 洗一次；其余（first）：给出的次序。已经拿过的卡（界面上灰的）take 会返回 false，自然跳过去
func _card_order(entry: Dictionary) -> Array:
	var cards: Array = []
	for card_key in entry.get("cards", []):
		cards.append(String(card_key))
	var pick := _ps("card_pick")
	if pick == "random":
		_shuffle(cards)
		return cards
	if pick != "best":
		return cards
	var ordered: Array = []
	for rarity in ["gold", "blue", "white"]:
		for card_key in cards:
			var card: Dictionary = DataRegistry.get_skill_upgrade(String(card_key))
			if String(card.get("rarity", "white")) == rarity:
				ordered.append(card_key)
	for card_key in cards:
		if not ordered.has(card_key):
			ordered.append(card_key)   # 表里写了别的稀有度：排在最后，不漏
	return ordered


## 花钱（V3-02 的钱包，05 / 13 / 14 的商店）。每样东西各有一个开关，默认全关：use_shop 买装备、
## use_books 买升级书、use_mercenaries 雇佣兵、use_lab 实验室里的队友科技、use_potions 买药水（V4-06）。
## 一次"逛街"每家最多买一样（先自己的装备、再书、再给队友买兵和科技，最后药水），逛完过
## spend_cooldown_seconds 再逛；钱包里要留 gold_reserve 不花。买不到（没开门、钱不够）就等下一回
func _spend_gold() -> void:
	if not (_pb("use_shop") or _pb("use_books") or _pb("use_mercenaries") or _pb("use_lab") or _pb("use_potions")):
		return
	var shops = game.shops
	if shops == null or not is_instance_valid(shops) or game.wallet == null or not is_instance_valid(game.wallet):
		return
	if GameClock.now < _next_spend_at:
		return
	_next_spend_at = GameClock.now + _pf("spend_cooldown_seconds")
	if _pb("use_shop"):
		# 货架上的升级书归 use_books 管；药水归 use_potions 管（V4-06）。英雄已有的装备不买
		# （V4-05 起能重复买了，机器人还是每样一件，保持它以前的打法，实验数据可比）
		_buy_row(shops, "hero_shop", func(row: Dictionary) -> bool:
			return not DataRegistry.get_equipment(String(row["id"])).is_empty() \
				and not game.hero.items.is_consumable(String(row["id"])) \
				and not game.hero.items.has_item(String(row["id"])))
	if _pb("use_books"):
		_buy_book(shops)
	if _pb("use_mercenaries"):
		_buy_row(shops, "mercenary", Callable())
	if _pb("use_lab"):
		_buy_row(shops, "lab", Callable())
	if _pb("use_potions"):
		_buy_potions(shops)


## 一家商店里买一样：货架上不灰的行（留过备用金还买得起、keep 也认）按 shop_pick 挑一样。
## expensive：最贵的；cheap：最便宜的；random：随机一样；写了别的当 expensive。
## keep 用来把英雄商店货架上的升级书挑出去（归 use_books 管）。买成了记轨迹
func _buy_row(shops, shop_type: String, keep: Callable) -> void:
	if not shops.is_open(shop_type):
		return
	var budget: int = int(game.wallet.gold) - int(_pf("gold_reserve"))
	var rows: Array = []
	for row in shops.call("%s_request" % shop_type).get("rows", {}).get("buy", []):
		if bool(row.get("disabled", true)) or not row.has("id"):
			continue
		var price := _row_price(row)
		if price < 0 or price > budget:
			continue
		if keep.is_valid() and not keep.call(row):
			continue
		rows.append(row)
	if rows.is_empty():
		return
	var pick := _ps("shop_pick")
	var row: Dictionary = rows[_rng.randi_range(0, rows.size() - 1)] if pick == "random" else _priciest(rows, pick == "cheap")
	var before: int = game.wallet.gold
	if shops.call(String(SHOP_BUY[shop_type]), String(row["id"])):
		counts["buys"] += 1
		_trace.append({"t": GameClock.now, "kind": "buy", "shop": shop_type,
			"id": String(row["id"]), "price": before - int(game.wallet.gold)})


## 几行里最贵（或最便宜）的那一行，一样价钱取排在前面的。价钱读不出的行不参选，都读不出返回空字典
func _priciest(rows: Array, cheapest: bool) -> Dictionary:
	var best: Dictionary = {}
	var best_price := -1
	for row in rows:
		var price := _row_price(row)
		if price < 0:
			continue
		if not best.is_empty():
			if cheapest and price >= best_price:
				continue
			if not cheapest and price <= best_price:
				continue
		best = row
		best_price = price
	return best


## 货架一行的价钱：price_text 写的是"120 金"，取前面那个数。读不出返回 -1
func _row_price(row: Dictionary) -> int:
	var head := String(row.get("price_text", "")).split(" ")[0]
	return head.to_int() if head.is_valid_int() else -1


## 买一本升级书（V3-14）：book_pick 写 point 买技能点书，别的（random）买随机升级书。
## 随机书是从已学技能的卡里抽一张，英雄一个技能都没学时买了只会换成一点技能点，那就先不买。
## 英雄商店没开、钱不够（算上备用金）不买
func _buy_book(shops) -> void:
	if not shops.is_open("hero_shop"):
		return
	var random := _ps("book_pick") != "point"
	if random and _learned_skill_count() == 0:
		return
	var book_key := "book_random" if random else "book_point"
	if shops.book_price(book_key) > int(game.wallet.gold) - int(_pf("gold_reserve")):
		return
	var before: int = game.wallet.gold
	shops.buy_book(book_key)
	# buy_book 先扣钱、再用书：按钱包记，钱少了才算买了一本
	var price: int = before - int(game.wallet.gold)
	if price > 0:
		counts["buys"] += 1
		_trace.append({"t": GameClock.now, "kind": "book", "id": book_key, "price": price})


## 买药水（V4-06）：use_potions 开着、英雄商店开着才往下。血（蓝）的比例低于 potion_low 就买一瓶
## use 里带对应键的药水（先血后蓝，各买一瓶），买了当场喝。药水不写死 key：从货架的行里挑
## kind 是消耗品、行不灰（钱够、放得进）、预算留够 gold_reserve 的
func _buy_potions(shops) -> void:
	if not _pb("use_potions") or not shops.is_open("hero_shop"):
		return
	if hero == null or not is_instance_valid(hero):
		return
	var low := float(DataRegistry.equipment_rules.get("potion_low", 0.3))
	var wants: Array = []
	if _hp_ratio() < low:
		wants.append("hp")
	if float(hero.mana) / float(hero.max_mana()) < low:
		wants.append("mana")
	for want in wants:
		var key := _potion_key(shops, String(want))
		if key == "":
			continue
		var before: int = game.wallet.gold
		if not shops.buy(key):
			continue
		counts["buys"] += 1
		_trace.append({"t": GameClock.now, "kind": "buy", "shop": "hero_shop",
			"id": key, "price": before - int(game.wallet.gold)})
		# 买了当场喝：刚进的瓶在哪个格都找得到（叠进已有的格或新开的一格）
		var slot: int = game.hero.items.slots.find(key)
		if slot >= 0:
			game.hero.items.use_at(slot)


## 货架"买"页里挑一瓶药水：kind 是消耗品、use 带这个键、行不灰、买得起（留够备用金）。没有返回 ""
func _potion_key(shops, want: String) -> String:
	for row in shops.hero_shop_request().get("rows", {}).get("buy", []):
		if bool(row.get("disabled", true)) or not row.has("id"):
			continue
		var price := _row_price(row)
		if price < 0 or price > int(game.wallet.gold) - int(_pf("gold_reserve")):
			continue
		var item: Dictionary = DataRegistry.get_equipment(String(row["id"]))
		if String(item.get("kind", "")) != "consumable":
			continue
		if (item.get("use", {}) as Dictionary).has(want):
			return String(row["id"])
	return ""


## 学过的技能有几个
func _learned_skill_count() -> int:
	var count := 0
	for i in hero.skill_count():
		if hero.skill_level(i) > 0:
			count += 1
	return count


## 开矿（V3-17）：分矿营地清掉以后（can_request 为真）过 expansion_delay_seconds 就下令。
## 花的是队友的金和木，和钱包无关；下令以后状态离开 ready，不会重复下
func _open_expansion() -> void:
	if not _pb("use_expansion"):
		_expansion_ready_at = -INF
		return
	var expansions = game.expansions
	if expansions == null or not is_instance_valid(expansions) or not expansions.can_request():
		_expansion_ready_at = -INF
		return
	if _expansion_ready_at == -INF:
		_expansion_ready_at = GameClock.now
	if GameClock.now - _expansion_ready_at < _pf("expansion_delay_seconds"):
		return
	if expansions.request_build():
		_trace.append({"t": GameClock.now, "kind": "expansion"})


## 该不该撤退（5.7）。低于阈值第一次发现记下时间，过了 reaction_seconds 才返回真
func _should_retreat() -> bool:
	var threshold := _pf("retreat_hp_ratio")
	if threshold <= 0.0:
		return false
	var ratio := _hp_ratio()
	if ratio >= threshold:
		_low_hp_since = -INF
		return false
	if _low_hp_since == -INF:
		_low_hp_since = GameClock.now
	return GameClock.now - _low_hp_since >= _pf("reaction_seconds")


## 撤退中的一想（5.7）。回家指令每一次想都下，不管英雄是不是在动：
## 赶路状态的单位被打了不理会（unit.gd 的 take_damage），下了移动令才走得出
func _tick_retreat() -> void:
	var ratio := _hp_ratio()
	if ratio >= _pf("heal_exit_ratio") or GameClock.now - _retreat_started_at >= _pf("retreat_max_seconds"):
		_retreating = false
		target_camp = null   # 回来算是重新开打，要重新过一遍整备
		return
	if game.sustain == null or not is_instance_valid(game.sustain):
		return
	var supply: Dictionary = game.sustain.get_hero_supply_state()
	var field_state := String(supply.get("field_state", "empty"))
	if field_state == "channeling":
		return
	if _pb("field_supply") and field_state == "ready":
		if game.hero_command.request_use_field_supply():
			counts["supplies"] += 1
			_trace.append({"t": GameClock.now, "kind": "supply"})
		return
	if not _pb("heal_use"):
		return
	var stand: Vector2 = _stand_point()
	if stand == Vector2.INF:
		return
	if hero.global_position.distance_to(stand) > 40.0:
		hero.issue_move(stand)
		counts["orders"] += 1
	# 到了那个点附近：什么都不做，等回血。基地补给是自动领的


## 回家的点：友军主基地边缘外 60 像素。主基地没了返回 Vector2.INF
func _stand_point() -> Vector2:
	var ally: Dictionary = game.side("ally")
	var hall = ally.get("hall")
	if not is_instance_valid(hall) or hall.dead:
		return Vector2.INF
	var edge: Vector2 = hall.hit_point(hero.global_position)
	var outward: Vector2 = edge - hall.global_position
	if outward.length() < 0.01:
		outward = Vector2.DOWN
	return edge + outward.normalized() * 60.0


## 远程英雄不被贴身（5.9）：守卫进了 120 像素就往营地外侧退 200 像素。退了返回真
func _back_off(camp, guards: Array) -> bool:
	if float(hero.stats.attack_range_px) <= 100.0:
		return false
	if _hp_ratio() >= _pf("keep_distance_hp_ratio"):
		return false
	if guards.size() < int(_pf("keep_distance_min_guards")):
		return false
	var close := 0
	for guard in guards:
		if is_instance_valid(guard) and hero.global_position.distance_to(guard.global_position) <= 120.0:
			close += 1
	if close == 0:
		return false
	var away: Vector2 = hero.global_position - camp.global_position
	if away.length() < 1.0:
		away = Vector2.DOWN
	hero.issue_move(hero.global_position + away.normalized() * 200.0)
	return true


## 开打一个新营地之前先整备（5.7）。返回假之前已经把该做的做了（回家、原地等）
func _ready_to_engage() -> bool:
	if _pb("prepare_before_camp"):
		if _hp_ratio() < _pf("heal_exit_ratio") and _pf("retreat_hp_ratio") > 0.0 and _pb("heal_use"):
			_retreating = true
			_retreat_started_at = GameClock.now
			_low_hp_since = -INF
			counts["retreats"] += 1
			state = "retreat"
			return false
		var skill := _engage_skill()
		# 只等冷却，不等法力：法力不够也照常去打，蓝够了 _fight 会再召唤
		if skill >= 0 and hero.cooldown_left(skill) > 0.0:
			state = "wait"
			if hero.channel_count() <= 0:
				hero.stop()
			return false
	return true


## 学过的召唤技能里排在前面的那个；没有返回 -1
func _engage_skill() -> int:
	for i in hero.skill_count():
		if hero.skill_level(i) <= 0:
			continue
		var data: SkillData = hero.skill_data(i)
		if data.target == "none" and data.summon_key != "":
			return i
	return -1


## 打不动先放着（5.9）：同一个营地撤够 give_up_after_retreats 次，等升一级或过了
## retry_seconds 无论如何再试。撤退结束时 target_camp 还没清空，正好在这记一笔
func _note_retreat_from_camp() -> void:
	if not is_instance_valid(target_camp):
		return
	var give_up := int(_pf("give_up_after_retreats"))
	if give_up <= 0:
		return
	var id := _camp_id(target_camp)
	_camp_retreats[id] = int(_camp_retreats.get(id, 0)) + 1
	if int(_camp_retreats[id]) >= give_up:
		_camp_retreats[id] = 0
		_deferred[id] = {"level": hero.level + 1, "until": GameClock.now + _pf("retry_seconds")}
		target_camp = null
		_trace.append({"t": GameClock.now, "kind": "give_up", "camp": id})


## 营地的名字：有 camp_instance_id 就用它；没有就用"营地 key@x,y"。标准和 Boss 关
## 同一种营地有两个、都没有实例 id，只带 key 的话两个分不开
func _camp_id(camp) -> String:
	var id := String(camp.camp_instance_id)
	if id != "":
		return id
	return "%s@%d,%d" % [String(camp.camp_key), int(camp.global_position.x), int(camp.global_position.y)]


## 这个营地是不是被先放着了。升到要求等级、或者过了期限，就放出来再试
func _is_deferred(camp) -> bool:
	var id := _camp_id(camp)
	if not _deferred.has(id):
		return false
	var info: Dictionary = _deferred[id]
	if hero.level >= int(info["level"]) or GameClock.now >= float(info["until"]):
		_deferred.erase(id)
		return false
	return true


func _try_connect_director() -> void:
	if _director_connected or game == null or not is_instance_valid(game):
		return
	var director = game.enemy_wave_controller()
	if director == null or not is_instance_valid(director):
		return
	director.wave_state_changed.connect(_on_wave_state)
	_director_connected = true


func _on_wave_state(id, wave_state, at) -> void:
	match String(wave_state):
		"warned":
			_warned_at = float(at)
		"active":
			_active_waves[String(id)] = true
		"resolved", "canceled":
			_active_waves.erase(String(id))


## 回防的一想（5.10）。用了这一想返回真
func _tick_defend() -> bool:
	if not _pb("defend"):
		return false
	if _warned_at > -INF and GameClock.now >= _warned_at + _pf("reaction_seconds"):
		var point: Vector2 = _stand_point()
		if point != Vector2.INF:
			_signal("defend", point)
		_warned_at = -INF
	if _active_waves.is_empty():
		return false
	state = "defend"
	var enemy = null
	var best_d := 400.0
	var enemy_player = game.side("enemy").get("player")
	for unit in World.units:
		if not is_instance_valid(unit) or unit.dead or unit.player != enemy_player:
			continue
		if unit.stats == null or unit.stats.kind != "unit":
			continue
		var d: float = unit.global_position.distance_to(hero.global_position)
		if d < best_d:
			best_d = d
			enemy = unit
	if enemy != null:
		if hero.attack_target != enemy:
			hero.issue_attack(enemy)
			counts["orders"] += 1
		return true
	var home: Vector2 = _stand_point()
	if home != Vector2.INF and hero.global_position.distance_to(home) > 40.0:
		hero.issue_move(home)   # 纯移动：不被身后的野怪缠住；附近有敌人上一步已经处理了
		counts["orders"] += 1
	return true


func _signal(kind: String, pos: Vector2) -> void:
	game.hero_command._send_signal(kind, pos)
	_last_signal_at = GameClock.now
	counts["signals"] += 1
	_trace.append({"t": GameClock.now, "kind": "signal", "signal": kind})


## 清完营地（5.8）。这个营地正是自己在打的：清空目标、发呆
func _on_camp_captured(captured_camp) -> void:
	if captured_camp == target_camp:
		target_camp = null
		_daze(_pf("daze_after_camp"))


## 发呆（5.8）。秒数 ≤ 0 什么都不做；时长乘 0.5 到 1.5 的随机数
func _daze(seconds: float) -> void:
	if seconds <= 0.0:
		return
	_daze_until = GameClock.now + seconds * _rng.randf_range(0.5, 1.5)
	if hero.channel_count() <= 0:
		hero.stop()


## 路线打完之后（5.9）：跟团，或者等队友集结
func _push() -> void:
	if not _pb("join_push"):
		state = "idle"
		return
	var ally: Dictionary = game.side("ally")
	var brain = ally.get("army")
	if not is_instance_valid(brain) or brain.state != brain.State.ATTACK:
		state = "wait"
		return
	state = "push"
	var enemy: Dictionary = game.side("enemy")
	var hall = enemy.get("hall")
	if not is_instance_valid(hall) or hall.dead:
		return
	var has_target := false
	if hero.attack_target != null and is_instance_valid(hero.attack_target):
		has_target = true
	if not has_target and not hero.is_moving():
		hero.issue_attack_move(hall.hit_point(hero.global_position))
		counts["orders"] += 1
