extends Node2D
## 据点（V3-03 起的叫法，旧称中立营地）：地图上一群守卫（野怪）。谁清掉守卫，奖励就归谁那一方。
## 生成用 World.spawn_camp(营地 key, 位置)。
##
## 每个据点有类型和档位（data/camps.json 的 type / tier）：类型决定清掉守卫以后这里能干什么，
##       档位决定守卫多强，营地圈和小地图的颜色都按档位画。
## 守卫：中立阵营，只主动打英雄和召唤物（AI 的部队不主动打野怪，野怪也不主动打它们，
##       被打了会还手），只在营地附近转。玩家把进攻信号点在营地上时守卫会被"点名"
##       （provoke），之后和谁都打。所有守卫都是托管守卫：目标出了追击边界就回巢，
##       回到站位不回血（V3-20），待命时也不回血。守卫的行为全在 unit.gd 里，这里只负责摆人和数人头。
## 清掉据点只给经验和玩家的金币（外加个别据点的野外补给、教学第一营的旧三选一），
##       各系统在 camp_capture_rewards 信号里发放（钱包在这里加钱、写战报行）。
## 不刷新。一个据点只能被清一次。清掉时发 EventBus.camp_captured。
## 据点中间有一张装饰图（camps.json 的 prop）：帐篷、泉水之类，不占格子、不能被打。

signal captured(camp: Node)

const Fx := preload("res://scripts/fx/fx.gd")

## 营地装饰图缩放到多大（原图 512 像素）
const PROP_SCALE := 0.2
const TIER_LABELS := {"light": "轻型", "medium": "中型", "heavy": "重型"}
const TIER_COLORS := {"light": Color(0.35, 1.0, 0.5), "medium": Color(1.0, 0.7, 0.25), "heavy": Color(1.0, 0.35, 0.25)}
const TYPE_INFO := {
	"normal": {"label": "普通营地", "unlock": "清掉后一定掉一件装备"},
	"hero_shop": {"label": "英雄商店", "unlock": "清掉后这里可以随时买卖装备"},
	"mercenary": {"label": "雇佣兵营地", "unlock": "清掉后可以在这里给队友买兵"},
	"lab": {"label": "地精实验室", "unlock": "清掉后可以在这里给队友买科技"},
	"mine": {"label": "分矿", "unlock": "清掉后可以在这里开分矿"},
}
const THREAT_LABELS := {"summon": "召唤", "aoe": "范围伤害", "self": "自身能打", "ranged": "远程"}
const CAPTURED_COLOR := Color(0.35, 1.0, 0.5)
const PROVOKE_SECONDS := 90.0
const STOMP_COLOR := Color(1.0, 0.54, 0.16, 0.95)

var data: Dictionary                 # camps.json 里的这一项
var camp_key := ""
var camp_type := ""                  # 数据里的 type
var tier := ""                       # 数据里的 tier
var name_cn := ""
var camp_instance_id := ""           # 每局唯一的实例 ID（V2-05 填，用于战报来源和抽签种子）
var arena_radius: float = 0.0        # 营地可见圈 / 索敌圈（数据表里每个据点都写了）
var leash_radius: float = 0.0        # 追击边界
var guards: Array = []               # 还活着的守卫
var is_captured: bool = false
var _flag: Node2D
var captured_by: PlayerState = null:
	set(value):
		captured_by = value
		# 清营和读档都会设置归属。旗帜独立绘制，压在屋顶上面、单位下面。
		if _flag == null and value != null:
			_flag = Node2D.new()
			_flag.name = "Flag"
			_flag.z_index = 2
			_flag.draw.connect(_draw_flag)
			add_child(_flag)
		if _flag != null:
			_flag.queue_redraw()

var _provoked_until := -INF
var _guard_notice_at := -INF
var _elite_guard: Node


## 加入场景树之前调用。placement 是布局实例信息（id）
func setup(camp_data: Dictionary, world_pos: Vector2, placement: Dictionary = {}) -> void:
	data = camp_data
	camp_key = String(data.get("key", ""))
	camp_type = String(data.get("type", ""))
	tier = String(data.get("tier", ""))
	name_cn = String(data.get("name_cn", camp_key))
	camp_instance_id = String(placement.get("id", ""))
	arena_radius = float(data.get("radius", 0.0))
	leash_radius = float(data.get("leash_radius", 0.0))
	global_position = world_pos
	z_index = -5                  # 圈画在地面上面、单位和建筑下面



func _ready() -> void:
	_spawn_guards()
	_spawn_prop()
	World.unit_died.connect(_on_unit_died)
	World.register_camp(self)


## 营地中间的装饰图：压在圈上面、单位下面
func _spawn_prop() -> void:
	var path: String = String(data.get("prop", ""))
	if path == "" or not ResourceLoader.exists(path):
		return
	var prop := Sprite2D.new()
	prop.name = "Prop"
	prop.texture = load(path)
	prop.scale = Vector2(PROP_SCALE, PROP_SCALE)
	# 图的底边对齐营地中心，看起来营地的圈是围着它画的
	prop.offset = Vector2(0.0, -prop.texture.get_height() * 0.42)
	prop.z_index = 1
	prop.modulate = Color(1, 1, 1, 0.92)
	add_child(prop)


## 在营地数据的固定槽位上摆守卫，全部托管（bind_camp_guard：目标出界回巢、到位不回血）
func _spawn_guards() -> void:
	var offsets: Array = data.get("guard_offsets", [])
	var offset_index := 0
	var elite_action: Dictionary = data.get("elite_action", {})
	for group in data.get("guards", []):
		for i in int(group.get("count", 0)):
			var off: Array = offsets[offset_index] if offset_index < offsets.size() else [0, 0]
			var pos: Vector2 = global_position + Vector2(float(off[0]), float(off[1]))
			var guard = World.spawn_unit(String(group.get("key", "")), World.neutral_player(), pos)
			if not elite_action.is_empty() and guard.stats.key == elite_action.get("unit_key", ""):
				_elite_guard = guard
				guard.bind_camp_guard(self, guard.global_position, elite_action)
			else:
				guard.bind_camp_guard(self, guard.global_position)
			# 最初那一批里的序号（guard_offsets 的下标）：守卫死掉几个以后营地的 guards 数组
			# 会缺号，存档按它对号（V3-19B）
			guard.camp_guard_index = offset_index
			guards.append(guard)
			offset_index += 1


func _physics_process(_delta: float) -> void:
	if _provoked_until != -INF and GameClock.now >= _provoked_until:
		_provoked_until = -INF
		for guard in guards:
			if is_instance_valid(guard) and not guard.dead:
				guard.provoked = false


func _exit_tree() -> void:
	World.unregister_camp(self)


## 有单位死亡：是自己的守卫就划掉；划完了算清营，把奖励发给打死最后一个守卫的那一方
func _on_unit_died(unit: Node, killer: Node) -> void:
	if is_captured or not guards.has(unit):
		return
	guards.erase(unit)
	if guards.is_empty():
		_capture(killer)


func _capture(killer: Node) -> void:
	if is_captured:
		return
	is_captured = true
	var team: PlayerState = null
	if killer != null and is_instance_valid(killer) and killer.player != null:
		team = killer.player
		if team.team == World.TEAM_NEUTRAL:
			team = null       # 野怪自己人打死了最后一个，没人领奖
	captured_by = team
	queue_redraw()
	# 己方清掉的据点中心出现一面营地旗帜（V5-04）：标记建筑，群体传送可以落在它那儿。敌方清掉的不放
	if team != null and team.team == World.TEAM_ALLY:
		World.spawn_camp_flag(self)
	# 清营的反馈：绿圈扩散、绿光四散（PR9）
	Fx.ring(global_position, 120.0, CAPTURED_COLOR, 0.8)
	Fx.burst(global_position, CAPTURED_COLOR, 18, 0.7, 90.0)
	if team != null:
		_capture_with_reward(team)
	else:
		_publish_capture("已占领%s" % name_cn, "system", [{"audience": "system", "label": "状态", "text": "营地已占领，未结算奖励"}])
	captured.emit(self)
	EventBus.camp_captured.emit(self)


## 有归属方时的清营：先快照英雄，再让各系统发东西（钱包在这里给钱、加行），然后给经验，
## 最后把英雄经验 / 升级的变化写进战报一起发出去（V2-01 / V3-02 / V3-03）
func _capture_with_reward(team: PlayerState) -> void:
	var audience := "ally" if team.team == World.TEAM_ALLY else "enemy"
	var lines: Array = []
	var hero_snaps := _snapshot_heroes(team)
	EventBus.camp_capture_rewards.emit(self, lines)
	_give_xp(team)
	_hero_delta_lines(hero_snaps, lines)
	_publish_capture("已占领%s" % name_cn, audience, lines)


## 战报来源标识：优先用关卡给的实例 ID，没有就用营地 key + 位置（同类型营地也区分开）
func feedback_source_id() -> String:
	if camp_instance_id != "":
		return "camp:%s" % camp_instance_id
	return "camp:%s@%d,%d" % [camp_key, int(global_position.x), int(global_position.y)]


## 记录清营一方所有有效英雄的当前经验、等级、属性和三围（清营奖励可能升级或改三围）
func _snapshot_heroes(team: PlayerState) -> Array:
	var snaps: Array = []
	for u in World.units:
		if is_instance_valid(u) and not u.dead and u.stats.kind == "hero" and u.player.team == team.team:
			snaps.append({
				"hero": u,
				"xp": u.xp,
				"level": u.level,
				"skill_points": u.skill_points,
				"max_hp": u.max_hp(),
				"max_mana": u.max_mana(),
				"attack": u.modifiers.get_value("attack_damage"),
				"armor": u.get_armor(),
				"strength": u.strength,
				"agility": u.agility,
				"intelligence": u.intelligence,
			})
	return snaps


## 把清营引起的英雄经验、升级和三围变化写进战报行
func _hero_delta_lines(snaps: Array, lines: Array) -> void:
	for snap in snaps:
		var hero = snap["hero"]
		if not is_instance_valid(hero) or hero.dead:
			continue
		var xp_delta: float = hero.xp - float(snap["xp"])
		if absf(xp_delta) > 0.0001:
			lines.append({"audience": "hero", "label": "清营经验", "before": float(snap["xp"]), "after": float(hero.xp), "delta": xp_delta, "unit": "点"})
		if hero.level != int(snap["level"]):
			lines.append({"audience": "hero", "label": "等级", "before": float(snap["level"]), "after": float(hero.level), "delta": float(hero.level - int(snap["level"])), "unit": "级"})
			lines.append({"audience": "hero", "label": "技能点", "before": float(snap["skill_points"]), "after": float(hero.skill_points), "delta": float(hero.skill_points - int(snap["skill_points"])), "unit": "点"})
		if absf(hero.strength - float(snap["strength"])) > 0.0001:
			lines.append({"audience": "hero", "label": "力量", "before": float(snap["strength"]), "after": hero.strength, "delta": hero.strength - float(snap["strength"]), "unit": ""})
		if absf(hero.agility - float(snap["agility"])) > 0.0001:
			lines.append({"audience": "hero", "label": "敏捷", "before": float(snap["agility"]), "after": hero.agility, "delta": hero.agility - float(snap["agility"]), "unit": ""})
		if absf(hero.intelligence - float(snap["intelligence"])) > 0.0001:
			lines.append({"audience": "hero", "label": "智力", "before": float(snap["intelligence"]), "after": hero.intelligence, "delta": hero.intelligence - float(snap["intelligence"]), "unit": ""})
		var max_hp_now: float = hero.max_hp()
		if absf(max_hp_now - float(snap["max_hp"])) > 0.0001:
			lines.append({"audience": "hero", "label": "最大生命", "before": float(snap["max_hp"]), "after": max_hp_now, "delta": max_hp_now - float(snap["max_hp"]), "unit": ""})
		var max_mana_now: float = hero.max_mana()
		if absf(max_mana_now - float(snap["max_mana"])) > 0.0001:
			lines.append({"audience": "hero", "label": "最大法力", "before": float(snap["max_mana"]), "after": max_mana_now, "delta": max_mana_now - float(snap["max_mana"]), "unit": ""})
		var attack_now: float = hero.modifiers.get_value("attack_damage")
		if absf(attack_now - float(snap["attack"])) > 0.0001:
			lines.append({"audience": "hero", "label": "攻击", "before": float(snap["attack"]), "after": attack_now, "delta": attack_now - float(snap["attack"]), "unit": ""})
		var armor_now: float = hero.get_armor()
		if absf(armor_now - float(snap["armor"])) > 0.0001:
			lines.append({"audience": "hero", "label": "护甲", "before": float(snap["armor"]), "after": armor_now, "delta": armor_now - float(snap["armor"]), "unit": ""})


## 发布一条清营战报。lines 至少一条；没有行时用状态行兜底
func _publish_capture(title: String, audience: String, lines: Array) -> void:
	if lines.is_empty():
		lines = [{"audience": audience, "label": "状态", "text": "营地已占领"}]
	EventBus.battle_feedback.emit({
		"kind": "camp_capture",
		"title": title,
		"source_id": feedback_source_id(),
		"world_pos": global_position,
		"lines": lines,
		"focus_map": true,
	})


## 清营的额外经验，给清营一方的所有英雄。升级反馈由清营战报合并，这里抑制单独发送
func _give_xp(team: PlayerState) -> void:
	var amount := float(data.get("xp", 0.0))
	if amount <= 0.0:
		return
	for u in World.units:
		if is_instance_valid(u) and not u.dead and u.stats.kind == "hero" and u.player.team == team.team:
			u.gain_xp(amount, true)


func alive_guard_count() -> int:
	return guards.size()


## 玩家把进攻信号点在了这个营地上：守卫被"点名"，之后和谁都打（包括 AI 的部队）。
## 平时守卫只主动打英雄和召唤物，AI 的部队也不主动打野怪，路过的部队不会把营地清掉
func provoke() -> void:
	if is_captured:
		return
	_provoked_until = GameClock.now + PROVOKE_SECONDS
	for g in guards:
		if is_instance_valid(g) and not g.dead:
			g.provoked = true


## 地上画一个圈：颜色只看档位（轻绿 / 中橙 / 重红）；清掉后画归属旗（V2-05 / V3-03）
func _draw() -> void:
	var color: Color = TIER_COLORS.get(tier, Color.WHITE)
	var text := "%s · %s" % [String(TIER_LABELS.get(tier, "中立")), name_cn]
	if is_captured:
		text += "（已清）"
	if not is_captured:
		draw_arc(Vector2.ZERO, arena_radius, 0.0, TAU, 64, Color(color.r, color.g, color.b, 0.35), 2.0, true)
		_draw_tier_marker(tier, color)
	if not is_captured and _any_guard_in_combat():
		for i in 40:
			var start_angle := TAU * float(i) / 40.0
			draw_arc(Vector2.ZERO, leash_radius, start_angle, start_angle + TAU / 64.0, 3,
				Color(color.r, color.g, color.b, 0.45), 2.0, true)
	# 名字写在圈的上方、居中：营地里有了装饰图（PR9）之后，写在圈里会被图和守卫挡住
	draw_string(ThemeDB.fallback_font, Vector2(-80.0, -arena_radius - 42.0), text, HORIZONTAL_ALIGNMENT_CENTER, 160, 13, color)
	if not is_captured and is_instance_valid(_elite_guard):
		var warning: Dictionary = _elite_guard.camp_stomp_warning()
		if not warning.is_empty():
			var center := to_local(warning["center"])
			var radius: float = warning["radius"]
			draw_circle(center, radius * float(warning["progress"]), Color(STOMP_COLOR, 0.3))
			draw_arc(center, radius, 0.0, TAU, 64, STOMP_COLOR, 3.0, true)


func _draw_tier_marker(tier: String, color: Color) -> void:
	if tier == "light":
		draw_arc(Vector2.ZERO, 20.0, 0.0, TAU, 24, color, 2.0, true)
		return
	var start := Vector2(0.0, -20.0) if tier == "medium" else Vector2(-5.0, -15.0)
	var end := Vector2(0.0, -20.0) if tier == "medium" else Vector2(5.0, -15.0)
	draw_polyline(PackedVector2Array([start, Vector2(-20.0, 0.0), Vector2(0.0, 20.0),
		Vector2(20.0, 0.0), end]), color, 2.0, true)


func _any_guard_in_combat() -> bool:
	for g in guards:
		if is_instance_valid(g) and not g.dead and g.get("camp_guard_combat") == true:
			return true
	return false


## 有归属的营地画一面常驻旗标（V4-07 重画）：石座、旗杆、杆顶金球、带白菱形的旗面。
## 颜色用阵营色（友军蓝、敌方红），以营地中心为原点
func _draw_flag() -> void:
	if not is_captured or captured_by == null:
		return
	var flag_color := _team_flag_color(captured_by.team)
	# 石座：中心 (0, -30) 的 12 × 5 深灰椭圆
	_flag.draw_set_transform(Vector2(0.0, -30.0), 0.0, Vector2(1.0, 5.0 / 12.0))
	_flag.draw_circle(Vector2.ZERO, 6.0, Color(0.3, 0.3, 0.32))
	_flag.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	# 旗杆：(0, -32) 到 (0, -64)，3 像素宽的深棕
	_flag.draw_line(Vector2(0.0, -32.0), Vector2(0.0, -64.0), Color(0.35, 0.25, 0.15), 3.0)
	# 杆顶：(0, -66)、半径 2.5 的金色小圆
	_flag.draw_circle(Vector2(0.0, -66.0), 2.5, Color(0.95, 0.8, 0.3))
	# 旗面：左上角 (1, -63) 的 22 × 14 阵营色矩形，一圈浅色的边，正中一个 6 × 6 的白色小菱形
	var flag_rect := Rect2(Vector2(1.0, -63.0), Vector2(22.0, 14.0))
	_flag.draw_rect(flag_rect, flag_color)
	_flag.draw_rect(flag_rect, flag_color.lightened(0.35), false, 1.0)
	var center := flag_rect.get_center()
	var diamond: PackedVector2Array = PackedVector2Array([
		center + Vector2(0.0, -3.0), center + Vector2(3.0, 0.0),
		center + Vector2(0.0, 3.0), center + Vector2(-3.0, 0.0),
	])
	_flag.draw_colored_polygon(diamond, Color.WHITE)


func _team_flag_color(team: int) -> Color:
	if team == World.TEAM_ALLY:
		return Color(0.25, 0.55, 1.0)
	if team == World.TEAM_ENEMY:
		return Color(1.0, 0.25, 0.2)
	return Color(0.85, 0.75, 0.3)


## 点名的信号半径：就是可见圈（04 的 _find_signal_camp 用）
func signal_radius() -> float:
	return arena_radius


## 点选命中半径：也是可见圈（04 的 pick_inspectable_at 用）
func inspect_radius() -> float:
	return arena_radius


## 该目标是否在营地追击边界内、敌对，且（主动索敌时）是英雄 / 召唤物 / 点名后
func is_guard_target_allowed(target, for_acquire: bool) -> bool:
	if is_captured or not is_instance_valid(target) or target.dead:
		return false
	if target.player == null or not World.is_hostile(World.neutral_player(), target.player):
		return false
	var radius: float = arena_radius if for_acquire else leash_radius
	if target.hit_point(global_position).distance_squared_to(global_position) > radius * radius:
		return false
	return not for_acquire or can_keep_guard_target(target)


func can_keep_guard_target(target) -> bool:
	if target.stats is UnitStats:
		if target.stats.kind in ["hero", "summon"]:
			return true
		if target.stats.kind == "unit" and GameClock.now < _provoked_until:
			return true
	return _has_retaliation_for(target.player.team)


func _has_retaliation_for(team: int) -> bool:
	for guard in guards:
		if is_instance_valid(guard) and not guard.dead and not guard.camp_guard_returning:
			var attacker = guard.camp_guard_attacker
			if is_guard_target_allowed(attacker, false) and attacker.player.team == team:
				return true
	return false


## 该伤害来源能否对守卫造成伤害（圈外射入、回巢中的伤害不扣血）
func can_damage_guard(guard, source) -> bool:
	return not guard.camp_guard_returning and is_guard_target_allowed(source, false)


func show_guard_damage_block(guard, source) -> void:
	if GameClock.now < _guard_notice_at or not is_instance_valid(source) or source.player == null:
		return
	if source.player.team != World.TEAM_ALLY or not source.stats is UnitStats \
			or source.stats.kind not in ["hero", "summon"]:
		return
	_guard_notice_at = GameClock.now + 2.0
	EventBus.alert.emit("守卫正在返回" if guard.camp_guard_returning else "进入追击范围才可攻击", guard.global_position)


## 守卫成功受击：共享实际攻击对象，包括可追击的防御塔。
func note_guard_damage(_guard, source) -> void:
	for g in guards:
		if is_instance_valid(g) and not g.dead and not g.camp_guard_returning:
			g.note_camp_attacker(source)


## 该营地是否已与某阵营交战（V2-05，塔目标筛选用）
func is_engaged_with(team: int) -> bool:
	for g in guards:
		if is_instance_valid(g) and not g.dead and g.has_method("camp_engaged_team"):
			if int(g.camp_engaged_team()) == team:
				return true
	return false


## 只读查看详情（V2-05，04 的检查卡用）。不更新游戏状态
func get_inspect_details() -> Dictionary:
	var info: Dictionary = TYPE_INFO.get(camp_type, {})
	var status := "neutral"
	if is_captured:
		if captured_by == null:
			status = "empty"
		elif captured_by.team == World.TEAM_ALLY:
			status = "ally"
		else:
			status = "enemy"
	else:
		for guard in guards:
			if is_instance_valid(guard) and guard.camp_guard_returning:
				status = "resetting"
				break
	var guard_list: Array = []
	var order: Array = []
	for group in data.get("guards", []):
		order.append(String(group.get("key", "")))
	for key in order:
		var alive := 0
		var total := 0
		for g in guards:
			if is_instance_valid(g) and not g.dead and g.stats.key == key:
				alive += 1
		for group in data.get("guards", []):
			if String(group.get("key", "")) == key:
				total = int(group.get("count", 0))
		guard_list.append({"key": key, "name": DataRegistry.get_unit(key).name_cn, "alive": alive, "total": total})
	var data_threats: Array = data.get("threats", [])
	var threats: Array[String] = []
	for t in ["summon", "aoe", "self", "ranged"]:
		if data_threats.has(t):
			threats.append(String(THREAT_LABELS.get(t, t)))
	var reward_lines: Array = _inspect_reward_lines()
	return {
		"id": camp_instance_id, "name": name_cn,
		"type": camp_type, "type_label": String(info.get("label", camp_type)),
		"tier": tier, "tier_label": String(TIER_LABELS.get(tier, tier)),
		"intro": String(data.get("intro", "")),
		"threats": threats,
		"guard_count": alive_guard_count(), "guard_total": guards_total(),
		"guards": guard_list, "radius": arena_radius, "leash_radius": leash_radius,
		"status": status, "unlock_text": String(info.get("unlock", "")),
		"reward_lines": reward_lines,
	}


func guards_total() -> int:
	var total := 0
	for group in data.get("guards", []):
		total += int(group.get("count", 0))
	return total


## 查看卡上的奖励行（只读）：占领经验、玩家的金币、队友三选一、野外补给，按这个顺序
func _inspect_reward_lines() -> Array:
	var lines: Array = []
	var xp := float(data.get("xp", 0.0))
	if xp > 0.0:
		lines.append("英雄：+%d 占领经验，击杀经验另计" % int(xp))
	var gold_table: Dictionary = DataRegistry.const_value("wallet.camp_gold_by_tier", {})
	var gold := int(gold_table.get(tier, 0))
	if gold != 0:
		lines.append("你的金币 +%d" % gold)
	lines.append("队友：清掉后三选一一次")
	var reward: Dictionary = data.get("reward", {})
	if int(reward.get("field_supply", 0)) == 1:
		lines.append("英雄：野外补给 ×1")
	return lines
