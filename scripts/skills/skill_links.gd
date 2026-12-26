extends RefCounted
## 技能联动卡（V5）：卡和卡之间自己触发的那些效果，设计在 docs/design/大法师技能联动卡设计.md。
## 每张卡只做一件事——一个"什么时候"接一个"发生什么"。"什么时候"到了的地方（hero.gd 的施放、
## skill_effects.gd 的每一波和每一次命中、以后召唤物出来和没了的时候）调一下这里的函数。
## 拿没拿卡、卡上的数是多少，都从英雄的技能倍率表里读（skill_value / skill_mod），用到的时候才读，
## 所以调数值页面改了立刻生效。
##
## "施放"和"落下"分开（设计文档第 3 节）：施放 = 玩家放出去的那一次（扣蓝、进冷却，水元素代放也算）；
## 落下 = 任何一轮冰雨落下来（玩家放的、别的卡免费放出来的，都算）。
## 免费的暴风雪不走 cast_skill()，所以只触发"落下"的、不触发"施放"的，不会无限循环。
##
## 这里不 preload skill_effects.gd（它 preload 本脚本），要造召唤物、放暴风雪都通过 hero 的方法，
## 免得两个脚本互相引用。

const Fx := preload("res://scripts/fx/fx.gd")

const BLIZZARD := "blizzard"
const WATER_ELEMENTAL := "water_elemental"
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
