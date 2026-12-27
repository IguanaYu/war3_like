extends RefCounted
## 技能效果的实现。每个主动技能一个分支；hero.gd 在施放时按技能 key 调过来。
## 被动技能（辉煌光环、重击）不在这里，直接写在 hero.gd 的每帧逻辑和攻击流程里。
##
## 约定：法术伤害一律调 take_damage(伤害, 来源, "spell", true)——
## 吃"法术对护甲类型"的克制倍率（对英雄是 70%），但不吃护甲值的减免。
## 每个技能放的时候顺带调一次 Fx（PR9）：只是画面，不影响结算和测试。

const BuildingScript := preload("res://scripts/buildings/building.gd")
const Fx := preload("res://scripts/fx/fx.gd")
const SkillLinks := preload("res://scripts/skills/skill_links.gd")   # 联动卡（V5）：每一波、每一次命中、召唤物刚出来时通知它

## 施放一个技能。target_pos 是地面点，target 是选中的单位或建筑，用哪个看 data.target。
## damage_mult_extra 是英雄在施放那一刻给伤害另乘的倍率（"二次震击"的第二下）
static func apply(hero, data: SkillData, level: int, target_pos: Vector2, target, damage_mult_extra: float = 1.0) -> void:
	var p := data.params(level)
	match data.key:
		"blizzard":
			# 水元素代放（金卡）：英雄不站着引导，四波照常落在目标点；否则原地开始引导
			if hero.skill_flags(data.key).has("delegate_cast"):
				hero.start_delegated_blizzard(data, level, target_pos)
			else:
				hero.start_channel(data, level, target_pos)
		"water_elemental":
			_summon(hero, data, p)
		"storm_bolt":
			_storm_bolt(hero, data, p, target)
		"thunder_clap":
			_thunder_clap(hero, data, p, damage_mult_extra)
		"avatar":
			_avatar(hero, p)
		"mass_teleport":
			_mass_teleport(hero, data, target, target_pos)
		_:
			push_error("技能 %s 没有实现效果" % data.key)


## 暴风雪的一波：以 center 为中心的圆里的敌人各受一次法术伤害。由英雄的引导逻辑每波调一次。
## damage_mult_extra 是这一轮额外的伤害倍率（V5-01 起联动卡免费放的暴风雪用它），默认不变
## 这一波算"落下"：联动卡里按波算的（川流不息）在末尾触发；每打中一个敌人，按命中算的（寒冰淬体、奥术洪流）触发一次
static func blizzard_wave(hero, data: SkillData, level: int, center: Vector2, damage_mult_extra: float = 1.0) -> void:
	var p := data.params(level)
	# 伤害吃"加深冰雨"这类倍率；范围吃装备等加的倍率（冰霜法杖），查询、判断、特效都用同一个数
	var damage: float = float(p.get("wave_damage", 0.0)) * hero.skill_mod(data.key, "damage_mult") * damage_mult_extra
	var radius: float = hero.skill_radius(data)
	for u in UnitGrid.query(center, radius):
		if not _is_enemy_of(hero, u):
			continue
		if u.global_position.distance_to(center) > radius:
			continue
		u.take_damage(damage, hero, "spell", true)
		SkillLinks.on_blizzard_hit(hero, center)
		# 目标可能被这一波打死
		if is_instance_valid(u) and not u.dead:
			# "冰霜减速"卡：打中的敌人按卡上的参数减速
			var slow = hero.skill_value(data.key, "slow")
			if slow is Dictionary:
				u.apply_slow(float(slow.get("mult", 1.0)), float(slow.get("seconds", 0.0)))
			# "深度冰冻"卡：离中心不超过 半径 × ratio 的敌人冻住。
			# 冻过的名单记在英雄身上（引导 / 代放开始时清空），一次施法每个敌人只冻一次
			var freeze = hero.skill_value(data.key, "freeze")
			if freeze is Dictionary and u.global_position.distance_to(center) <= radius * float(freeze.get("ratio", 0.0)) \
					and not hero.note_freeze(u):
				u.apply_stun(float(freeze.get("seconds", 0.0)))
	# 一波冰雨：圈里炸开一圈蓝色的点
	Fx.burst(center, Fx.ICE, 16, 0.35, radius)
	Fx.ring(center, radius, Fx.ICE, 0.4)
	SkillLinks.on_blizzard_wave(hero)


static func _summon(hero, data: SkillData, p: Dictionary) -> void:
	# 数量：有"战潮"这类卡（count_set 取值）就按卡上的来，否则用数据里的 count；
	# "弱水三千"这类卡（count_add）再加几个
	var count_value = hero.skill_value(data.key, "count_set")
	var count := maxi(1, int(count_value)) if count_value != null else maxi(1, int(p.get("count", 1)))
	var count_add = hero.skill_value(data.key, "count_add")
	count += int(count_add) if count_add != null else 0
	var summon_level := int(p.get("summon_level", 1))
	# 存活时间吃"悠长"卡的倍率
	var duration: float = float(p.get("duration", 60.0)) * hero.skill_mod(data.key, "duration_mult")
	for i in count:
		var pos: Vector2 = hero.global_position + Vector2.from_angle(TAU * float(i) / float(count) + 0.5) * 80.0
		var unit = spawn_summon(hero, data.summon_key, summon_level, pos, duration)
		# "坚冰"卡改护甲类型：stats 是同一种召唤物共用的资源对象，拷一份再改这一个的
		var armor_type = hero.skill_value(data.key, "summon_armor_type")
		if armor_type != null:
			unit.stats = unit.stats.duplicate()
			unit.stats.armor_type = String(armor_type)
	Fx.ring(hero.global_position, 110.0, Fx.TELEPORT, 0.5)


## 造一个水元素（V3-15）：技能（上面的 _summon）和天赋"自带水元素"（main.apply_meta）共用，
## 联动卡召出来的（hero.spawn_link_summon）也走这里。summon_level 是召唤时的技能等级（1 级起）：
## 等级越高越强，装备（召唤护符）和卡（源泉）的倍率从英雄身上读。duration 是存活秒数
## （技能按数据和卡算，天赋的按默认 60 秒）。extra_scale 是这一个再乘的血量和攻击倍率（默认不变）
static func spawn_summon(hero, unit_key: String, summon_level: int, pos: Vector2, duration: float = 60.0,
		extra_scale: float = 1.0) -> Node:
	var hp_scale: float = (1.0 + 0.35 * float(summon_level - 1)) * hero.skill_mod("water_elemental", "summon_hp_mult") * extra_scale
	var damage_scale: float = (1.0 + 0.4 * float(summon_level - 1)) * hero.skill_mod("water_elemental", "summon_damage_mult") * extra_scale
	var unit = spawn_summon_unit(hero, unit_key, pos, hp_scale, damage_scale, duration)
	Fx.burst(pos, Fx.TELEPORT, 10, 0.5, 50.0)
	return unit


## 造一个召唤物：按倍率设好血量、攻击，套上存活时间，进英雄的召唤物名单，最后通知联动卡
## （冰冷血脉、镜像）。召唤（上面）和分裂（hero.gd 的 _split_dead_summon）两处共用
static func spawn_summon_unit(hero, summon_key: String, pos: Vector2, hp_scale: float, damage_scale: float, duration: float):
	var unit = World.spawn_unit(summon_key, hero.player, pos)
	# 记下放大的倍数：调数值页面重算基础值时（unit.refresh_from_data）要乘上
	unit.summon_hp_scale = hp_scale
	unit.summon_damage_scale = damage_scale
	unit.modifiers.set_base("max_hp", float(unit.stats.hp) * hp_scale)
	unit.hp = unit.max_hp()
	unit.modifiers.set_base("attack_damage", (unit.stats.damage_min + unit.stats.damage_max) * 0.5 * damage_scale)
	unit.apply_timed_life(duration)
	hero.summons.append(unit)
	SkillLinks.on_summon_spawned(hero, unit)
	return unit


static func _storm_bolt(hero, data: SkillData, p: Dictionary, target) -> void:
	if target == null or not is_instance_valid(target) or target.dead:
		return
	# 一道金光飞过去，到了再炸开。伤害是即时结算的，光只是给人看的
	Fx.bolt(hero.global_position + Vector2(0.0, -24.0), target.global_position, Fx.HOLY, 0.15)
	Fx.burst(target.global_position, Fx.HOLY, 8, 0.3, 40.0)
	# 伤害吃装备等加的倍率（雷霆护符），眩晕时间加卡上加的几秒（余震）
	var damage: float = float(p.get("damage", 0.0)) * hero.skill_mod(data.key, "damage_mult")
	target.take_damage(damage, hero, "spell", true)
	# 目标可能被这一锤打死了
	if is_instance_valid(target) and not target.dead:
		var stun_add = hero.skill_value(data.key, "stun_add")
		target.apply_stun(float(p.get("stun", 0.0)) + (float(stun_add) if stun_add != null else 0.0))
	_bounce_bolt(hero, data, damage, target)
	_quake_stun(hero, data, target)


## 连锁（蓝卡"连锁"）：锤子再弹给落点附近另一个敌人，伤害乘卡上的倍率，不眩晕。
## 候选只看活着的敌方单位（建筑不算，刚打过的那个也不算），取离落点最近的
static func _bounce_bolt(hero, data: SkillData, damage: float, target) -> void:
	if not hero.skill_flags(data.key).has("bounce"):
		return
	var radius_value = hero.skill_value(data.key, "bounce_radius")
	var bounce_radius: float = float(radius_value) if radius_value != null else 0.0
	if bounce_radius <= 0.0:
		return
	var bounce_mult = hero.skill_value(data.key, "bounce_mult")
	var mult: float = float(bounce_mult) if bounce_mult != null else 1.0
	var best = null
	var best_dist := INF
	for u in UnitGrid.query(target.global_position, bounce_radius):
		if u == target or not _is_enemy_of(hero, u):
			continue
		var d: float = u.global_position.distance_to(target.global_position)
		if d <= bounce_radius and d < best_dist:
			best_dist = d
			best = u
	if best == null:
		return
	Fx.bolt(target.global_position, best.global_position, Fx.HOLY, 0.15)
	best.take_damage(damage * mult, hero, "spell", true)


## 震地锤（金卡）：落点周围一圈的其他敌人也被震晕（第一个目标不算，它已经被锤晕了）
static func _quake_stun(hero, data: SkillData, target) -> void:
	var aoe = hero.skill_value(data.key, "aoe_stun")
	if not (aoe is Dictionary):
		return
	var aoe_dict: Dictionary = aoe
	var radius := float(aoe_dict.get("radius", 0.0))
	var seconds := float(aoe_dict.get("seconds", 0.0))
	if radius <= 0.0 or seconds <= 0.0:
		return
	for u in UnitGrid.query(target.global_position, radius):
		if u == target or not _is_enemy_of(hero, u):
			continue
		if u.global_position.distance_to(target.global_position) > radius:
			continue
		u.apply_stun(seconds)
	Fx.ring(target.global_position, radius, Fx.HOLY, 0.4)


static func _thunder_clap(hero, data: SkillData, p: Dictionary, damage_mult_extra: float = 1.0) -> void:
	var center: Vector2 = hero.global_position
	# 范围和伤害都吃装备等加的倍率（雷霆护符、扩震），再乘"二次震击"第二下的倍率
	var radius: float = hero.skill_radius(data)
	var damage: float = float(p.get("damage", 0.0)) * hero.skill_mod(data.key, "damage_mult") * damage_mult_extra
	# 减速时间加卡上加的几秒（长震）
	var slow_add = hero.skill_value(data.key, "slow_seconds_add")
	var slow_seconds := float(p.get("slow_seconds", 4.0)) + (float(slow_add) if slow_add != null else 0.0)
	Fx.ring(center, radius, Fx.SLOW, 0.45)
	Fx.burst(center, Fx.SLOW, 14, 0.4, radius * 0.8)
	for u in UnitGrid.query(center, radius):
		if not _is_enemy_of(hero, u):
			continue
		if u.global_position.distance_to(center) > radius:
			continue
		u.take_damage(damage, hero, "spell", true)
		if is_instance_valid(u) and not u.dead:
			u.apply_slow(float(p.get("slow", 0.5)), slow_seconds)


static func _avatar(hero, p: Dictionary) -> void:
	# 持续时间、三项加成各吃卡的倍率（持久、强化）
	var duration: float = float(p.get("duration", 60.0)) * hero.skill_mod("avatar", "duration_mult")
	var bonus: float = hero.skill_mod("avatar", "bonus_mult")
	hero.add_timed_modifier("avatar", "max_hp", float(p.get("hp", 0.0)) * bonus, 1.0, duration)
	hero.add_timed_modifier("avatar", "armor", float(p.get("armor", 0.0)) * bonus, 1.0, duration)
	hero.add_timed_modifier("avatar", "attack_damage", float(p.get("damage", 0.0)) * bonus, 1.0, duration)
	# 疾行：期间移动速度再乘一截
	var speed_mult = hero.skill_value("avatar", "avatar_speed_mult")
	if hero.skill_flags("avatar").has("avatar_haste") and speed_mult != null:
		hero.add_timed_modifier("avatar", "move_speed", 0.0, float(speed_mult), duration)
	hero.heal(float(p.get("hp", 0.0)) * bonus)
	Fx.ring(hero.global_position, 90.0, Fx.HOLY, 0.6)
	Fx.text(hero.global_position + Vector2(0.0, -70.0), "天神下凡", Fx.HOLY)


## 群体传送：把英雄和身边 radius 里的友军搬到目标（己方单位、建筑、营地旗帜）旁。拿了天涯咫尺（V5-04）
## 以后没有目标也行，落在 target_pos。搬完通知联动卡（风雪随行、时间扭曲）
static func _mass_teleport(hero, data: SkillData, target, target_pos: Vector2 = Vector2.ZERO) -> void:
	var dest: Vector2
	if target != null and is_instance_valid(target) and not target.dead:
		dest = target.center() if target is BuildingScript else target.global_position
	elif hero.skill_flags(data.key).has("free_landing") and target_pos.is_finite():
		dest = target_pos
	else:
		return
	var source: Vector2 = hero.global_position
	# 能带走的范围吃卡的倍率（远行）
	var radius: float = hero.skill_radius(data)
	Fx.ring(source, radius, Fx.TELEPORT, 0.5)
	var movers: Array = [hero]
	for u in UnitGrid.query(hero.global_position, radius):
		if not _is_ally_of(hero, u):
			continue
		if u.global_position.distance_to(hero.global_position) <= radius:
			movers.append(u)
	for i in movers.size():
		var offset := Vector2.from_angle(TAU * float(i) / float(movers.size())) * 70.0
		movers[i].teleport_to(World.find_free_spot(dest + offset, movers[i].stats.radius))
	Fx.ring(dest, 100.0, Fx.TELEPORT, 0.5)
	SkillLinks.on_teleport(hero, dest)


static func _is_enemy_of(hero, u) -> bool:
	return u != null and is_instance_valid(u) and not u.dead and u.player != null \
		and World.is_hostile(hero.player, u.player)


static func _is_ally_of(hero, u) -> bool:
	return u != null and is_instance_valid(u) and not u.dead and u.player != null \
		and u.player.team == hero.player.team
