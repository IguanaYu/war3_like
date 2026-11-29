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
var guards: Array = []               # 还活着的守卫
var is_captured: bool = false
var captured_by: PlayerState = null   # 清营的一方
var reinforcements: Array = []        # 这个营地派出去、还活着的援军

var _reinforce_timer: float = 0.0


## 加入场景树之前调用
func setup(camp_data: Dictionary, world_pos: Vector2) -> void:
	data = camp_data
	camp_key = String(data.get("key", ""))
	kind = String(data.get("kind", ""))
	name_cn = String(data.get("name_cn", camp_key))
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


## 在营地周围的圈上摆守卫
func _spawn_guards() -> void:
	var index := 0
	for group in data.get("guards", []):
		for i in int(group.get("count", 0)):
			var angle := TAU * float(index) * 0.618          # 黄金角：错开站，不排成一条线
			var radius := GUARD_RING_START + GUARD_RING_STEP * float(index / 3)
			var pos := global_position + Vector2.from_angle(angle) * radius
			guards.append(World.spawn_unit(String(group.get("key", "")), World.neutral_player(), pos))
			index += 1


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
		_apply_reward(team)
		_give_xp(team)
		EventBus.alert.emit("清掉了%s！%s" % [name_cn, reward_text()], global_position)
	captured.emit(self)
	EventBus.camp_captured.emit(self)


## 把奖励发给清营的一方
func _apply_reward(team: PlayerState) -> void:
	var reward: Dictionary = data.get("reward", {})
	match kind:
		"economy":
			team.add_gold_flat(int(reward.get("gold", 0)))
			team.add_lumber_flat(int(reward.get("lumber", 0)))
			team.income_mult += float(reward.get("income_mult", 0.0))
		"reinforce":
			_reinforce_timer = float(reward.get("interval", 45.0))   # 先等一个周期，再派第一波
		"tech":
			var hall = _main_hall_of(team)
			if hall != null and team.tier < int(reward.get("tier", 2)):
				hall.finish_upgrade_now()
			else:
				for key in ["attack", "armor"]:
					if not team.is_upgrade_maxed(key):
						team.upgrades[key] = team.upgrade_level(key) + 1
				World.apply_upgrades(team)
		"boss":
			team.add_gold_flat(int(reward.get("gold", 0)))
			var bonus := float(reward.get("hero_stats", 0.0))
			for u in World.units:
				if is_instance_valid(u) and not u.dead and u.stats.kind == "hero" and u.player.team == team.team:
					u.add_bonus_stats(bonus, bonus, bonus)


## 清营的额外经验，给清营一方的所有英雄
func _give_xp(team: PlayerState) -> void:
	var amount := float(data.get("xp", 0.0))
	if amount <= 0.0:
		return
	for u in World.units:
		if is_instance_valid(u) and not u.dead and u.stats.kind == "hero" and u.player.team == team.team:
			u.gain_xp(amount)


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
	for i in mini(int(reward.get("count", 1)), room):
		var pos: Vector2 = hall.exit_point_toward(hall.rally_point) + Vector2(float(i) * 36.0, 0.0)
		var unit = World.spawn_unit(String(reward.get("unit", "")), captured_by, pos)
		# 援军出生后会去集结点，交给军队大脑管
		unit.issue_move(hall.rally_point)
		reinforcements.append(unit)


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


## 地上画一个圈：没清时是营地类型的颜色，清了变绿
func _draw() -> void:
	var color: Color = KIND_COLORS.get(kind, Color.WHITE)
	var text := name_cn
	if is_captured:
		color = CAPTURED_COLOR
		text += "（已清）"
	draw_arc(Vector2.ZERO, 96.0, 0.0, TAU, 64, Color(color.r, color.g, color.b, 0.35), 3.0)
	draw_arc(Vector2.ZERO, 20.0, 0.0, TAU, 24, Color(color.r, color.g, color.b, 0.5), 2.0)
	# 名字写在圈的上方、居中：营地里有了装饰图（PR9）之后，写在圈里会被图和守卫挡住
	draw_string(ThemeDB.fallback_font, Vector2(-80.0, -138.0), text, HORIZONTAL_ALIGNMENT_CENTER, 160, 13, color)
