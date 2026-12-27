extends RefCounted
## 技能联动卡（V5）：卡和卡之间自己触发的那些效果，设计在 docs/design/大法师技能联动卡设计.md。
## 每张卡只做一件事——一个"什么时候"接一个"发生什么"。"什么时候"到了的地方（hero.gd 的施放、
## skill_effects.gd 的每一波和每一次命中、单位没了（hero.gd 听 World.unit_died）、召唤物刚出来（skill_effects.gd
## 的 spawn_summon_unit）、水元素到了可以嘲讽的时刻（hero.gd 每帧查）、光环里的队友放了一个法术
## （hero.gd 听 World.unit_spell_cast）、群体传送落地（skill_effects.gd 的 _mass_teleport））调一下这里的函数。
## 拿没拿卡、卡上的数是多少，都从英雄的技能倍率表里读（skill_value / skill_mod），用到的时候才读，
## 所以调数值页面改了立刻生效。
##
## "施放"和"落下"分开（设计文档第 3 节）：施放 = 玩家放出去的那一次（扣蓝、进冷却，水元素代放也算）；
## 落下 = 任何一轮冰雨落下来（玩家放的、别的卡免费放出来的，都算）。
## 免费的暴风雪不走 cast_skill()，所以只触发"落下"的、不触发"施放"的，不会无限循环。
## 回响出来的那一下（autocast.force_cast()）也不发"放了一个法术"的事件，道理一样。
##
## 这里不 preload skill_effects.gd（它 preload 本脚本），要造召唤物、放暴风雪都通过 hero 的方法，
## 免得两个脚本互相引用。

const Fx := preload("res://scripts/fx/fx.gd")

const BLIZZARD := "blizzard"
const WATER_ELEMENTAL := "water_elemental"
const AURA := "brilliance_aura"
const TELEPORT := "mass_teleport"
## 时间扭曲的窗口里，这几个技能不看冷却、放了也不进冷却（hero.gd 的 warp_open() 查）
const WARP_SKILLS := ["blizzard", "water_elemental"]
const SUMMON_OFFSET_PX := 90.0   # 暴雪唤潮：多出来的水元素站在离落点这么远的地方（朝英雄那一侧）


## 这一轮暴风雪一共几波：数据里的波数加上"无尽风雪"的 waves_add，至少 1 波
static func blizzard_waves(hero, data: SkillData, skill_level: int) -> int:
	var p := data.params(skill_level)
	var add = hero.skill_value(data.key, "waves_add")
	return maxi(1, int(p.get("waves", 1)) + (int(add) if add != null else 0))


## 玩家施放暴风雪（hero.cast_skill 的末尾调）。暴雪唤潮：落点旁多召 1 个水元素，
## 血量和攻击乘卡上的 scale，等级和存活时间按召唤水元素现在的算
static func on_blizzard_cast(hero, center: Vector2) -> void:
	var summon = hero.skill_value(BLIZZARD, "cast_summon")
	if not (summon is Dictionary):
		return
	var pos: Vector2 = center + _toward_hero(hero, center) * SUMMON_OFFSET_PX
	var unit = hero.spawn_link_summon(pos, float((summon as Dictionary).get("scale", 0.5)))
	if unit != null and is_instance_valid(unit):
		Fx.text(unit.global_position + Vector2(0.0, -46.0), "唤潮", Fx.TELEPORT)


## 一波冰雨落下来（skill_effects.blizzard_wave 的末尾调）。川流不息：召唤水元素的冷却减卡上的秒数，
## 减到 0 为止；已经好了的不会变成负数存起来
static func on_blizzard_wave(hero) -> void:
	var cut = hero.skill_value(BLIZZARD, "wave_cooldown_cut")
	if cut == null:
		return
	var index: int = hero._skill_index(WATER_ELEMENTAL)
	if index < 0:
		return
	var water = hero.skill_runtime(index)
	water.cooldown_left = maxf(0.0, water.cooldown_left - float(cut))


## 冰雨打中一个敌人（每打中一个调一次，打死了也算）。寒冰淬体：落点附近活着的水元素生命上限 +hp、
## 回 hp 点血；奥术洪流：英雄回 N 点蓝
static func on_blizzard_hit(hero, center: Vector2) -> void:
	var temper = hero.skill_value(BLIZZARD, "hit_temper")
	if temper is Dictionary:
		var temper_dict: Dictionary = temper
		var radius: float = float(temper_dict.get("radius", 300.0))
		var hp: float = float(temper_dict.get("hp", 1.0))
		for s in hero.summons:
			if not is_instance_valid(s) or s.dead or s.global_position.distance_to(center) > radius:
				continue
			s.link_temper_stacks += 1
			s.modifiers.add_modifier("link_temper", "max_hp", s.link_temper_stacks * hp)
			s.heal(hp)
			s.overlay.queue_redraw()
	var mana_back = hero.skill_value(BLIZZARD, "hit_mana")
	if mana_back != null and not hero.dead:
		hero.mana = minf(hero.max_mana(), hero.mana + float(mana_back))


## 从落点指向英雄的单位向量；英雄就站在落点上时朝右
static func _toward_hero(hero, center: Vector2) -> Vector2:
	var offset: Vector2 = hero.global_position - center
	return offset.normalized() if offset.length() > 1.0 else Vector2.RIGHT


## 有单位没了（hero.gd 听着 World.unit_died；英雄倒下以后召唤物没了也会调到这里）。
## 潮汐猎人：没了的敌人是这个英雄的水元素打死的，那个水元素攻击加一层。
## 冰消雪崩：没了的是这个英雄的水元素，在它站的地方免费放一轮暴风雪（算"落下"，和玩家放的无关）；
## 英雄倒下时不放。暴风雪没学时 start_free_blizzard() 放不出来，这里就不用再查
static func on_unit_died(hero, unit, killer) -> void:
	if _is_summon(hero, killer):
		var attack = hero.skill_value(WATER_ELEMENTAL, "kill_attack")
		if attack != null:
			killer.link_kill_stacks += 1
			killer.modifiers.add_modifier("link_hunter", "attack_damage", killer.link_kill_stacks * float(attack))
	if hero.dead or not _is_summon(hero, unit):
		return
	var death = hero.skill_value(WATER_ELEMENTAL, "death_blizzard")
	if not (death is Dictionary):
		return
	var center: Vector2 = unit.global_position
	if hero.start_free_blizzard(center, float((death as Dictionary).get("damage_mult", 1.0))):
		Fx.text(center - Vector2(0.0, 46.0), "碎冰", Fx.ICE)


## 一个水元素到了可以嘲讽的时候（hero.gd 每帧查，没拿卡时什么都不做）。惊涛骇浪：身边 radius 里的敌人
## 被嘲讽 seconds 秒；至少嘲讽到一个才记下一次的时刻、画一圈、冒"嘲讽"。身边一个能嘲讽的都没有就不放，
## 也不记（随时可以放，敌人一来马上放）
static func on_summon_taunt_ready(hero, unit) -> void:
	var taunt = hero.skill_value(WATER_ELEMENTAL, "taunt")
	if not (taunt is Dictionary):
		return
	var taunt_dict: Dictionary = taunt
	var radius: float = float(taunt_dict.get("radius", 250.0))
	var seconds: float = float(taunt_dict.get("seconds", 3.0))
	var taunted := false
	for u in _enemies_within(hero, unit.global_position, radius):
		if u.apply_taunt(unit, seconds):
			taunted = true
	if not taunted:
		return
	unit.link_taunt_ready_at = GameClock.now + float(taunt_dict.get("interval", 8.0))
	Fx.ring(unit.global_position, radius, Fx.TELEPORT, 0.4)
	Fx.text(unit.global_position - Vector2(0.0, unit.sprite_height()), "嘲讽", Fx.TELEPORT)


## 一个召唤物刚出来（skill_effects.spawn_summon_unit 的末尾调，这时它已经进了英雄的召唤物名单）。
## 冰冷血脉：出来以后的几秒里攻速加快、每秒回血。镜像：按英雄现在的装备算一遍，活着的都在名单里
static func on_summon_spawned(hero, unit) -> void:
	var buff = hero.skill_value(WATER_ELEMENTAL, "summon_buff")
	if buff is Dictionary:
		var buff_dict: Dictionary = buff
		var seconds: float = float(buff_dict.get("seconds", 20.0))
		unit.add_timed_modifier("link_blood", "attack_cooldown", 0.0, 1.0 / float(buff_dict.get("haste", 1.5)), seconds)
		unit.add_timed_modifier("link_blood", "hp_regen", float(buff_dict.get("regen", 5.0)), 1.0, seconds)
	hero.refresh_summon_mirror()


## 光环里的队友放了一个法术（hero.gd 听着 World.unit_spell_cast；不在光环里的、英雄倒下了的，hero.aura_covers() 已经拦掉）。
## 先紫罗兰之门、后法术回响，两张卡各算各的时间。紫罗兰之门：在这个队友身旁冒一个小水元素，血量和攻击乘 scale，
## 活 seconds 秒，站在冒出来的地方；每个队友 cooldown 秒最多一次，造出来了才记（没学召唤水元素时造不出来）。
## 法术回响：不花蓝、不等冷却再放一次同一个法术，放成了才记 cooldown，并且让它闪一下白、冒"回响"；
## 没找到目标不记，下一次有目标还能回响。回响出来的那一下 force_cast() 不发事件，不会再到这里
static func on_ally_spell_cast(hero, unit, key) -> void:
	if not hero.aura_covers(unit):
		return
	var now := GameClock.now
	var gate = hero.skill_value(AURA, "ally_cast_summon")
	if gate is Dictionary and now >= unit.link_gate_ready_at:
		var gate_dict: Dictionary = gate
		var small = hero.spawn_link_summon(unit.global_position + Vector2(0.0, 44.0),
			float(gate_dict.get("scale", 0.3)), float(gate_dict.get("seconds", 15.0)))
		if small != null:
			small.summon_stays = true
			unit.link_gate_ready_at = now + float(gate_dict.get("cooldown", 15.0))
	var echo = hero.skill_value(AURA, "ally_cast_echo")
	if not (echo is Dictionary) or now < unit.link_echo_ready_at or unit.autocast == null:
		return
	var echo_dict: Dictionary = echo
	if unit.autocast.force_cast(String(key)):
		unit.link_echo_ready_at = now + float(echo_dict.get("cooldown", 15.0))
		unit.flash()
		Fx.text(unit.global_position - Vector2(0.0, unit.sprite_height()), "回响", Fx.HOLY)


## 群体传送落地（V5-04，skill_effects._mass_teleport 的末尾调）。风雪随行：在落点免费放一轮完整的暴风雪，
## 伤害乘卡上的 damage_mult——它算"落下"不算"施放"（hero.start_free_blizzard 不走 cast_skill），放成了冒"风雪"。
## 时间扭曲：之后 seconds 秒里暴风雪和召唤水元素不看冷却（记在 hero.link_warp_until），冒"时间扭曲"。
## 两个词都从落点往上排（英雄多半站在落点旁 70 像素处，跟着英雄走会压到据点的名字上）
static func on_teleport(hero, dest: Vector2) -> void:
	var landing = hero.skill_value(TELEPORT, "landing_blizzard")
	if landing is Dictionary and hero.start_free_blizzard(dest, float((landing as Dictionary).get("damage_mult", 1.0))):
		Fx.text(dest - Vector2(0.0, 60.0), "风雪", Fx.ICE)
	var warp = hero.skill_value(TELEPORT, "warp_window")
	if warp is Dictionary:
		hero.link_warp_until = GameClock.now + float((warp as Dictionary).get("seconds", 4.0))
		Fx.text(dest - Vector2(0.0, 88.0), "时间扭曲", Fx.TELEPORT)


## 这个单位是这个英雄的召唤物（可能已经死了、还没被清出名单）
static func _is_summon(hero, unit) -> bool:
	return unit != null and is_instance_valid(unit) and hero.summons.has(unit)


## 离 pos 不超过 radius 的敌方单位（和英雄敌对的；工人、建筑嘲讽不到，由 apply_taunt 自己拦）
static func _enemies_within(hero, pos: Vector2, radius: float) -> Array:
	var result: Array = []
	for u in UnitGrid.query(pos, radius + 16.0):
		if u.dead or u.player == null or not World.is_hostile(hero.player, u.player):
			continue
		if u.global_position.distance_to(pos) > radius:
			continue
		result.append(u)
	return result
