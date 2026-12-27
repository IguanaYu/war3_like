extends Node
## 普通单位的自动施法（挂在单位的 Autocast 子节点上，由 unit.gd 在单位生成时自动加）。
## 单位数据的 abilities 里列了哪个技能，它就会自己找目标放：
##   heal       牧师：给射程内血量比例最低的友军回血
##   slow       女巫：减速射程内一个还没被减速的敌人
##   bloodlust  萨满：给射程内一个还没有嗜血的战斗单位加嗜血
## 每 SCAN_INTERVAL 秒找一次目标；法力不够就不放。参数在 data/skills.json 的 autocast 里。
## 放成了发 World.unit_spell_cast（V5-03，英雄的联动卡听着）。force_cast() 是联动卡"法术回响"用的

const Fx := preload("res://scripts/fx/fx.gd")

const SCAN_INTERVAL := 0.5

var unit
var _timer: float = SCAN_INTERVAL
var _cooldowns: Dictionary = {}    # 技能 key -> 能再放的游戏时间


func _ready() -> void:
	unit = get_parent()
	# 错开扫描时间，别所有法师同一帧找目标
	_timer = World.rng.randf_range(0.0, SCAN_INTERVAL)


func _physics_process(delta: float) -> void:
	if unit.dead or unit.is_stunned():
		return
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = SCAN_INTERVAL
	for key in unit.stats.abilities:
		var data = DataRegistry.autocast.get(key)
		if data == null:
			continue
		if float(_cooldowns.get(key, 0.0)) > GameClock.now:
			continue
		if unit.mana < float(data.get("mana", 0)) * unit.mana_cost_multiplier():
			continue
		if _cast(key, data):
			unit.mana -= float(data.get("mana", 0)) * unit.mana_cost_multiplier()
			_cooldowns[key] = GameClock.now + float(data.get("cooldown", 1.0))
			World.unit_spell_cast.emit(unit, key)


## 放一个法术：找得到目标、放成了返回 true。上面自己找目标的循环和 force_cast() 共用
func _cast(key: String, data) -> bool:
	match key:
		"heal":
			return _heal(data)
		"slow":
			return _slow(data)
		"bloodlust":
			return _bloodlust(data)
	return false


## 立刻再放一次 key 这个法术，不花蓝、不等冷却（联动卡"法术回响"，V5-03）。
## 没找到目标返回 false。不发 unit_spell_cast：回响出来的这一下不算"队友放了一个法术"
func force_cast(key: String) -> bool:
	var data = DataRegistry.autocast.get(key)
	if data == null or unit.dead:
		return false
	return _cast(key, data)


## 射程内、和本单位同阵营、还活着的单位
func _allies_in_range(range_px: float, include_self: bool = false) -> Array:
	var result: Array = []
	for u in UnitGrid.query(unit.global_position, range_px):
		if (u == unit and not include_self) or u.dead or u.player == null or u.player.team != unit.player.team:
			continue
		if u.global_position.distance_to(unit.global_position) <= range_px:
			result.append(u)
	return result


## 射程内的敌人
func _enemies_in_range(range_px: float) -> Array:
	var result: Array = []
	for u in UnitGrid.query(unit.global_position, range_px):
		if u.dead or u.player == null or not World.is_hostile(unit.player, u.player):
			continue
		if u.global_position.distance_to(unit.global_position) <= range_px:
			result.append(u)
	return result


func _heal(data) -> bool:
	var range_px := float(data.get("range_px", 300.0))
	var best = null
	var best_ratio := float(data.get("hp_threshold", 0.85))
	for u in _allies_in_range(range_px, true):
		var ratio: float = u.hp / u.max_hp()
		if ratio < best_ratio:
			best_ratio = ratio
			best = u
	if best == null:
		return false
	# 队友科技"牧师专精"这类卡把倍率写在 unit.autocast_mult 里（V3-09），飘字显示实际回的数
	var amount: float = float(data.get("amount", 60.0)) * float(unit.autocast_mult.get("heal", 1.0))
	best.heal(amount)
	# 绿色的加号和几点绿光（PR9），只是画面
	Fx.text(best.global_position + Vector2(0.0, -46.0), "+%d" % int(amount), Fx.HEAL)
	Fx.burst(best.global_position, Fx.HEAL, 6, 0.4, 30.0)
	return true


func _slow(data) -> bool:
	var range_px := float(data.get("range_px", 450.0))
	for u in _enemies_in_range(range_px):
		if u.is_slowed():
			continue
		u.apply_slow(float(data.get("slow", 0.5)), float(data.get("duration", 20.0)))
		Fx.burst(u.global_position, Fx.SLOW, 8, 0.45, 36.0)
		return true
	return false


func _bloodlust(data) -> bool:
	var range_px := float(data.get("range_px", 450.0))
	var duration := float(data.get("duration", 20.0))
	for u in _allies_in_range(range_px):
		# 只给会打仗的加：战斗单位、英雄、召唤物。不给工人
		if u.stats.kind == "worker":
			continue
		if u.has_timed_modifier("bloodlust", "attack_cooldown"):
			continue
		u.add_timed_modifier("bloodlust", "attack_cooldown", 0.0, 1.0 / float(data.get("attack_speed", 1.4)), duration)
		u.add_timed_modifier("bloodlust", "move_speed", 0.0, float(data.get("move_speed", 1.25)), duration)
		Fx.burst(u.global_position, Fx.BLOOD, 8, 0.45, 36.0)
		return true
	return false
