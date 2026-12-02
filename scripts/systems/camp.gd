extends Node2D
## 中立营地：地图上一群守卫（野怪）加一份奖励。谁清掉守卫，奖励就归谁那一方。
## 生成用 World.spawn_camp(营地 key, 位置)。
##
## 守卫：中立阵营，只主动打英雄和召唤物（AI 的部队不主动打野怪，野怪也不主动打它们，
##       被打了会还手），只在营地附近转（单位自带的索敌范围和追击距离），待命时回血。
##       玩家把进攻信号点在营地上时守卫会被"点名"（provoke），之后和谁都打。
##       守卫的行为全在 unit.gd 里，这里只负责摆人和数人头。
## 奖励类型（data/camps.json 里每个营地的 kind）：
##   economy   立刻给清营一方金和木，之后采集收入提高
##   reinforce 每隔一段时间派几个援军到清营一方的主基地
##   tech      清营一方的主基地立刻免费升二本（已二本则免费研究）
##   boss      大额金币 + 清营一方英雄三围提升
## 不刷新。一个营地只能被清一次。清掉时发 EventBus.camp_captured。
## 营地中间有一张装饰图（camps.json 的 prop，PR9）：帐篷、泉水之类，不占格子、不能被打。

signal captured(camp: Node)

const Fx := preload("res://scripts/fx/fx.gd")
const BuildingScript := preload("res://scripts/buildings/building.gd")

## 守卫站位的圈：第一个 60 像素，之后每多一个远 22 像素
const GUARD_RING_START := 60.0
const GUARD_RING_STEP := 22.0
## 营地装饰图缩放到多大（原图 512 像素）
const PROP_SCALE := 0.2
const KIND_COLORS := {
	"economy": Color(0.95, 0.8, 0.25),
	"reinforce": Color(0.75, 0.5, 1.0),
	"tech": Color(0.4, 0.85, 0.95),
	"boss": Color(1.0, 0.35, 0.25),
}
const CAPTURED_COLOR := Color(0.35, 1.0, 0.5)

var data: Dictionary                 # camps.json 里的这一项
var camp_key := ""
var kind := ""
var name_cn := ""
var camp_instance_id := ""           # 每局唯一的实例 ID（V2-05 填，用于战报来源和蓝图资格）
var blueprint_pool: Array[String] = []   # 蓝图候选池（V2-03 消费）
var arena_radius: float = 96.0      # 营地可见圈 / 索敌圈（V2-05，legacy 用 96 兜底）
var leash_radius: float = 320.0     # 追击边界（V2-05，legacy 用 320 兜底）
var guards: Array = []               # 还活着的守卫
var is_captured: bool = false
var captured_by: PlayerState = null   # 清营的一方
var reinforcements: Array = []        # 这个营地派出去、还活着的援军

var _reinforce_timer: float = 0.0


## 加入场景树之前调用。placement 是布局实例信息（id、blueprint_pool），缺省为 legacy
func setup(camp_data: Dictionary, world_pos: Vector2, placement: Dictionary = {}) -> void:
	data = camp_data
	camp_key = String(data.get("key", ""))
	kind = String(data.get("kind", ""))
	name_cn = String(data.get("name_cn", camp_key))
	camp_instance_id = String(placement.get("id", ""))
	blueprint_pool = []
	for pid in placement.get("blueprint_pool", []):
		blueprint_pool.append(String(pid))
	arena_radius = float(data.get("radius", 96.0))
	leash_radius = float(data.get("leash_radius", 320.0))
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


## 在营地周围的圈上摆守卫。新营地（有 guard_offsets）用固定槽位并托管；legacy 用黄金角
func _spawn_guards() -> void:
	var offsets: Array = data.get("guard_offsets", [])
	if offsets.is_empty():
		var index := 0
		for group in data.get("guards", []):
			for i in int(group.get("count", 0)):
				var angle := TAU * float(index) * 0.618          # 黄金角：错开站，不排成一条线
				var radius := GUARD_RING_START + GUARD_RING_STEP * float(index / 3)
				var pos := global_position + Vector2.from_angle(angle) * radius
				guards.append(World.spawn_unit(String(group.get("key", "")), World.neutral_player(), pos))
				index += 1
		return
	var offset_index := 0
	for group in data.get("guards", []):
		for i in int(group.get("count", 0)):
			var off: Array = offsets[offset_index] if offset_index < offsets.size() else [0, 0]
			var pos: Vector2 = global_position + Vector2(float(off[0]), float(off[1]))
			var guard = World.spawn_unit(String(group.get("key", "")), World.neutral_player(), pos)
			if guard.has_method("bind_camp_guard"):
				guard.bind_camp_guard(self, pos)
			guards.append(guard)
			offset_index += 1


func _physics_process(delta: float) -> void:
	if is_captured:
		_tick_reinforce(delta)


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
	# 清营的反馈：绿圈扩散、绿光四散（PR9）
	Fx.ring(global_position, 120.0, CAPTURED_COLOR, 0.8)
	Fx.burst(global_position, CAPTURED_COLOR, 18, 0.7, 90.0)
	if team != null:
		_capture_with_reward(team)
	else:
		_publish_capture("已占领%s" % name_cn, "system", [{"audience": "system", "label": "状态", "text": "营地已占领，未结算奖励"}])
	captured.emit(self)
	EventBus.camp_captured.emit(self)


## 有归属方时的清营：先快照，再发奖，最后把实际到账的差值发成一条战报（V2-01）
func _capture_with_reward(team: PlayerState) -> void:
	var audience := "ally" if team.team == World.TEAM_ALLY else "enemy"
	var lines: Array = []
	var hero_snaps := _snapshot_heroes(team)
	_apply_reward(team, lines, audience)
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


## 把奖励发给清营的一方，并把实际到账的收益写进 lines（V2-01）
func _apply_reward(team: PlayerState, lines: Array, audience: String) -> void:
	var reward: Dictionary = data.get("reward", {})
	match kind:
		"economy":
			var gold := int(reward.get("gold", 0))
			var lumber := int(reward.get("lumber", 0))
			var income := float(reward.get("income_mult", 0.0))
			var income_before: float = team.income_mult
			team.add_gold_flat(gold)
			team.add_lumber_flat(lumber)
			team.set_income_bonus(feedback_source_id(), "采集收入", income)
			if gold != 0:
				lines.append({"audience": audience, "label": "金币", "before": float(team.gold - gold), "after": float(team.gold), "delta": float(gold), "unit": ""})
			if lumber != 0:
				lines.append({"audience": audience, "label": "木头", "before": float(team.lumber - lumber), "after": float(team.lumber), "delta": float(lumber), "unit": ""})
			if absf(income) > 0.000001:
				lines.append({"audience": audience, "label": "采集收入", "before": income_before * 100.0, "after": team.income_mult * 100.0, "delta": (team.income_mult - income_before) * 100.0, "unit": "%"})
		"reinforce":
			_reinforce_timer = float(reward.get("interval", 45.0))   # 先等一个周期，再派第一波
			lines.append({"audience": audience, "label": "援军计划", "text": "每 %d 秒 %d 个援军加入，最多同时 %d 个" % [
				int(reward.get("interval", 0)), int(reward.get("count", 1)), int(reward.get("max_alive", 6))]})
		"tech":
			_apply_tech_reward(team, lines, audience)
		"boss":
			var gold := int(reward.get("gold", 0))
			team.add_gold_flat(gold)
			if gold != 0:
				lines.append({"audience": audience, "label": "金币", "before": float(team.gold - gold), "after": float(team.gold), "delta": float(gold), "unit": ""})
			var bonus := float(reward.get("hero_stats", 0.0))
			for u in World.units:
				if is_instance_valid(u) and not u.dead and u.stats.kind == "hero" and u.player.team == team.team:
					u.add_bonus_stats(bonus, bonus, bonus)


## 科技营地的奖励：能免费升二本就升，否则对攻防两项分别检查并发放（V2-01）
func _apply_tech_reward(team: PlayerState, lines: Array, audience: String) -> void:
	var reward: Dictionary = data.get("reward", {})
	var target_tier := int(reward.get("tier", 2))
	var hall = _main_hall_of(team)
	if hall != null and team.tier < target_tier:
		if hall.can_upgrade_hall(true):
			var tier_before: int = team.tier
			hall.finish_upgrade_now(false)   # 由清营报告汇总，不单独发战报
			lines.append({"audience": audience, "label": "主基地", "before": float(tier_before), "after": float(team.tier), "delta": float(team.tier - tier_before), "unit": "本"})
		else:
			lines.append({"audience": audience, "label": "主基地", "text": "主厅升级仍在进行"})
			_apply_research_rewards(team, lines, audience)
	else:
		_apply_research_rewards(team, lines, audience)


## 科技营地在无法升二本时，对攻击 / 护甲分别发放免费研究或替代资源（V2-01）
func _apply_research_rewards(team: PlayerState, lines: Array, audience: String) -> void:
	var changed := false
	for key in ["attack", "armor"]:
		var next_level := team.upgrade_level(key) + 1
		var info := DataRegistry.upgrade_level_info(key, next_level)
		var name := _research_name(key)
		if info.is_empty():
			team.add_gold_flat(50)
			team.add_lumber_flat(25)
			lines.append({"audience": audience, "label": name, "text": "%s已满级，改发 50 金、25 木" % name})
			continue
		if team.tier < int(info.get("min_tier", 1)):
			team.add_gold_flat(50)
			team.add_lumber_flat(25)
			lines.append({"audience": audience, "label": name, "text": "%s需要%d本，改发 50 金、25 木" % [name, int(info.get("min_tier", 1))]})
			continue
		if _is_researching_level(team, key, next_level):
			team.add_gold_flat(50)
			team.add_lumber_flat(25)
			lines.append({"audience": audience, "label": name, "text": "%s研究进行中，改发 50 金、25 木" % name})
			continue
		team.upgrades[key] = next_level
		changed = true
		lines.append({"audience": audience, "label": name, "before": float(next_level - 1), "after": float(next_level), "delta": 1.0, "unit": "级"})
	if changed:
		World.apply_upgrades(team)


## 是否有同档付费研究正在进行（用于科技奖励的互斥检查）
func _is_researching_level(team: PlayerState, key: String, target_level: int) -> bool:
	for b in World.buildings_of(team):
		if b.is_constructed and b.is_researching_level(key, target_level):
			return true
	return false


func _research_name(key: String) -> String:
	return String(DataRegistry.const_value("upgrades.%s.name_cn" % key, key))


## 清营的额外经验，给清营一方的所有英雄。升级反馈由清营战报合并，这里抑制单独发送
func _give_xp(team: PlayerState) -> void:
	var amount := float(data.get("xp", 0.0))
	if amount <= 0.0:
		return
	for u in World.units:
		if is_instance_valid(u) and not u.dead and u.stats.kind == "hero" and u.player.team == team.team:
			u.gain_xp(amount, true)


## 援军型营地：每隔 interval 秒派 count 个单位到清营一方的主基地，同时存在的援军不超过 max_alive
func _tick_reinforce(delta: float) -> void:
	var reward: Dictionary = data.get("reward", {})
	if not reward.has("interval") or captured_by == null:
		return
	_reinforce_timer -= delta
	if _reinforce_timer > 0.0:
		return
	_reinforce_timer = float(reward.get("interval", 45.0))
	_prune_reinforcements()
	var room := int(reward.get("max_alive", 6)) - reinforcements.size()
	if room <= 0:
		return
	var hall = _main_hall_of(captured_by)
	if hall == null:
		return
	var count_before := reinforcements.size()
	for i in mini(int(reward.get("count", 1)), room):
		var pos: Vector2 = hall.exit_point_toward(hall.rally_point) + Vector2(float(i) * 36.0, 0.0)
		var unit = World.spawn_unit(String(reward.get("unit", "")), captured_by, pos)
		# 援军出生后会去集结点，交给军队大脑管
		unit.issue_move(hall.rally_point)
		reinforcements.append(unit)
	# 只为实际出生的一批发一次战报，不被上限挡住时静默（V2-01）
	var actual := reinforcements.size() - count_before
	if actual > 0:
		var audience := "ally" if captured_by.team == World.TEAM_ALLY else "enemy"
		EventBus.battle_feedback.emit({
			"kind": "camp_reinforcement",
			"title": "援军已加入",
			"source_id": feedback_source_id(),
			"world_pos": global_position,
			"lines": [{"audience": audience, "label": "援军", "before": float(count_before), "after": float(reinforcements.size()), "delta": float(actual), "unit": "名"}],
		})


## 援军的当前状态（详情和战报用）：remaining 剩余秒数、count 存活数、cap 上限、state 状态
func reinforcement_status() -> Dictionary:
	if kind != "reinforce":
		return {"remaining": 0.0, "count": 0, "cap": 0, "state": "none"}
	_prune_reinforcements()
	var reward: Dictionary = data.get("reward", {})
	var cap := int(reward.get("max_alive", 6))
	var count := reinforcements.size()
	if captured_by == null:
		return {"remaining": _reinforce_timer, "count": count, "cap": cap, "state": "none"}
	if count >= cap:
		return {"remaining": _reinforce_timer, "count": count, "cap": cap, "state": "at_cap"}
	if _main_hall_of(captured_by) == null:
		return {"remaining": _reinforce_timer, "count": count, "cap": cap, "state": "no_base"}
	return {"remaining": _reinforce_timer, "count": count, "cap": cap, "state": "scheduled"}


func _prune_reinforcements() -> void:
	for i in range(reinforcements.size() - 1, -1, -1):
		var u = reinforcements[i]
		if not is_instance_valid(u) or u.dead:
			reinforcements.remove_at(i)


func _main_hall_of(team: PlayerState) -> Node:
	for b in World.buildings_of(team):
		if b.is_constructed and b.stats.is_main_hall:
			return b
	return null


## 奖励的一句话说明（给提示文字用）
func reward_text() -> String:
	var reward: Dictionary = data.get("reward", {})
	match kind:
		"economy":
			return "%s 获得 %d 金 %d 木，采集收入 +%d%%" % [
				"友军" if captured_by != null and captured_by.team == World.TEAM_ALLY else "敌方",
				int(reward.get("gold", 0)), int(reward.get("lumber", 0)), roundi(float(reward.get("income_mult", 0.0)) * 100.0)]
		"reinforce":
			return "巨魔每 %d 秒加入 %s 的部队" % [int(reward.get("interval", 0)),
				"友军" if captured_by != null and captured_by.team == World.TEAM_ALLY else "敌方"]
		"tech":
			return "%s 的主基地升到二本" % ("友军" if captured_by != null and captured_by.team == World.TEAM_ALLY else "敌方")
		"boss":
			return "%s 获得 %d 金，英雄三围提升" % [
				"友军" if captured_by != null and captured_by.team == World.TEAM_ALLY else "敌方", int(reward.get("gold", 0))]
	return ""


func alive_guard_count() -> int:
	return guards.size()


## 玩家把进攻信号点在了这个营地上：守卫被"点名"，之后和谁都打（包括 AI 的部队）。
## 平时守卫只主动打英雄和召唤物，AI 的部队也不主动打野怪，路过的部队不会把营地清掉
func provoke() -> void:
	for g in guards:
		if is_instance_valid(g) and not g.dead:
			g.provoked = true


## 地上画一个圈：没清时按分级绿/橙/红，清了变绿；有归属时再画一面阵营旗（V2-05）
func _draw() -> void:
	var tier := String(data.get("tier", ""))
	var color: Color = KIND_COLORS.get(kind, Color.WHITE)
	match tier:
		"light":
			color = Color(0.35, 1.0, 0.5)
		"medium":
			color = Color(1.0, 0.7, 0.25)
		"heavy":
			color = Color(1.0, 0.35, 0.25)
	var text := name_cn
	if tier != "":
		var tier_label: String = {"light": "轻型", "medium": "中型", "heavy": "大型"}.get(tier, "中立")
		text = "%s · %s" % [tier_label, name_cn]
	if is_captured:
		color = CAPTURED_COLOR
		text += "（已清）"
	var r: float = arena_radius if tier != "" else 96.0
	draw_arc(Vector2.ZERO, r, 0.0, TAU, 64, Color(color.r, color.g, color.b, 0.35), 3.0)
	draw_arc(Vector2.ZERO, 20.0, 0.0, TAU, 24, Color(color.r, color.g, color.b, 0.5), 2.0)
	# 交战时额外画外追击虚线（V2-05）
	if not is_captured and _any_guard_in_combat():
		draw_arc(Vector2.ZERO, leash_radius, 0.0, TAU, 64, Color(color.r, color.g, color.b, 0.22), 1.0)
	# 名字写在圈的上方、居中：营地里有了装饰图（PR9）之后，写在圈里会被图和守卫挡住
	draw_string(ThemeDB.fallback_font, Vector2(-80.0, -r - 42.0), text, HORIZONTAL_ALIGNMENT_CENTER, 160, 13, color)
	if is_captured and captured_by != null:
		_draw_flag(_team_flag_color(captured_by.team))


func _any_guard_in_combat() -> bool:
	for g in guards:
		if is_instance_valid(g) and not g.dead and g.get("camp_guard_combat") == true:
			return true
	return false


## 有归属的营地画一面常驻旗标：旗杆 24 px、旗面约 16×10 px，颜色用阵营色加轮廓
func _draw_flag(flag_color: Color) -> void:
	draw_line(Vector2(0.0, -36.0), Vector2(0.0, -60.0), flag_color, 2.0)
	draw_rect(Rect2(Vector2(0.0, -60.0), Vector2(16.0, 10.0)), flag_color)
	draw_rect(Rect2(Vector2(0.0, -60.0), Vector2(16.0, 10.0)), Color(0.0, 0.0, 0.0, 0.6), false, 1.0)


func _team_flag_color(team: int) -> Color:
	if team == World.TEAM_ALLY:
		return Color(0.25, 0.55, 1.0)
	if team == World.TEAM_ENEMY:
		return Color(1.0, 0.25, 0.2)
	return Color(0.85, 0.75, 0.3)


## 点名的信号半径：新营地用可见圈，legacy 用 320（V2-05，04 的 _find_signal_camp 用）
func signal_radius() -> float:
	return arena_radius if String(data.get("tier", "")) != "" else 320.0


## 点选命中半径：新营地用可见圈，legacy 用 96（V2-05，04 的 pick_inspectable_at 用）
func inspect_radius() -> float:
	return arena_radius if String(data.get("tier", "")) != "" else 96.0


## 该目标是否在营地追击边界内、敌对，且（主动索敌时）是英雄 / 召唤物 / 点名后
func is_guard_target_allowed(target, for_acquire: bool) -> bool:
	if target == null or not is_instance_valid(target) or target.dead:
		return false
	if target.player == null or not World.is_hostile(World.neutral_player(), target.player):
		return false
	var pos: Vector2 = target.global_position
	if target is BuildingScript:
		pos = target.hit_point(global_position)
	if pos.distance_to(global_position) > leash_radius:
		return false
	if for_acquire:
		var kind := ""
		if target.get("stats") != null and target.stats is UnitStats:
			kind = String(target.stats.kind)
		if kind != "hero" and kind != "summon" and target.get("provoked") != true:
			return false
	return true


## 该伤害来源能否对守卫造成伤害（圈外射入、回巢中的伤害不扣血）
func can_damage_guard(guard, source) -> bool:
	if source == null or not is_instance_valid(source) or source.dead:
		return false
	if source.player == null or not World.is_hostile(World.neutral_player(), source.player):
		return false
	var pos: Vector2 = source.global_position
	if source is BuildingScript:
		pos = source.hit_point(global_position)
	return pos.distance_to(global_position) <= leash_radius


## 守卫成功受击：通知营地，让附近守卫共享最近攻击者位置
func note_guard_damage(guard, source) -> void:
	if source == null or not is_instance_valid(source):
		return
	for g in guards:
		if is_instance_valid(g) and not g.dead and g.has_method("note_camp_attacker"):
			g.note_camp_attacker(source.global_position)


## 该营地是否已与某阵营交战（V2-05，塔目标筛选用）
func is_engaged_with(team: int) -> bool:
	for g in guards:
		if is_instance_valid(g) and not g.dead and g.has_method("camp_engaged_team"):
			if int(g.camp_engaged_team()) == team:
				return true
	return false


## 只读查看详情（V2-05，04 的检查卡用）。不更新游戏状态
func get_inspect_details() -> Dictionary:
	var tier := String(data.get("tier", ""))
	var tier_label := "中立营地"
	match tier:
		"light":
			tier_label = "轻型"
		"medium":
			tier_label = "中型"
		"heavy":
			tier_label = "大型"
	var status := "neutral"
	if is_captured:
		if captured_by == null:
			status = "empty"
		elif captured_by.team == World.TEAM_ALLY:
			status = "ally"
		else:
			status = "enemy"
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
	var reward_lines: Array = _inspect_reward_lines()
	return {
		"id": camp_instance_id, "name": name_cn, "tier": tier if tier != "" else "legacy", "tier_label": tier_label,
		"recommendation": String(data.get("recommendation", "")),
		"guard_count": alive_guard_count(), "guard_total": guards_total(),
		"guards": guard_list, "radius": arena_radius, "leash_radius": leash_radius,
		"status": status, "reward_lines": reward_lines,
	}


func guards_total() -> int:
	var total := 0
	for group in data.get("guards", []):
		total += int(group.get("count", 0))
	return total


func _inspect_reward_lines() -> Array:
	var lines: Array = []
	var reward: Dictionary = data.get("reward", {})
	if kind == "economy":
		var income := float(reward.get("income_mult", 0.0))
		lines.append("友军：+%d 金、+%d 木，采集倍率 +%d 个百分点" % [int(reward.get("gold", 0)), int(reward.get("lumber", 0)), roundi(income * 100.0)])
	elif kind == "boss":
		lines.append("友军：+%d 金" % int(reward.get("gold", 0)))
		lines.append("英雄：三围各 +%d" % int(reward.get("hero_stats", 0)))
	if int(reward.get("field_supply", 0)) > 0:
		lines.append("英雄：野战补给 ×1")
	var xp := float(data.get("xp", 0.0))
	if xp > 0.0:
		lines.append("英雄：+%d 占领经验，击杀经验另计" % int(xp))
	if not blueprint_pool.is_empty():
		lines.append("友军：解锁一次三选一建设")
	return lines
