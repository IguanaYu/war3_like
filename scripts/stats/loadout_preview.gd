extends RefCounted
## 只读投影（V2-01）：给定英雄、天赋、装备组合，算出 1 级时的实际属性。
## 只由养成页使用，不创建单位、不写存档。算法与 hero.gd 的 _refresh_bases 一致。

## 投影某位英雄带上这些装备、点这么多勇武之后的属性。英雄定义缺失时返回空字典。
static func project(hero_key: String, item_keys: Array, might_level: int) -> Dictionary:
	if not DataRegistry.heroes.has(hero_key):
		return {}
	var hero_stats: HeroStats = DataRegistry.heroes[hero_key]
	var rules: Dictionary = DataRegistry.hero_rules
	var unit: UnitStats = DataRegistry.get_unit(hero_key)
	var hp_per_str := float(rules.get("hp_per_str", 25))
	var mana_per_int := float(rules.get("mana_per_int", 15))
	var armor_per_agi := float(rules.get("armor_per_agi", 0.3))
	# 勇武天赋：每级三围各 +2
	var might_stats := float(DataRegistry.get_talent("might").get("effect", {}).get("stats", 0)) * float(might_level)
	var strength := hero_stats.strength + might_stats
	var agility := hero_stats.agility + might_stats
	var intelligence := hero_stats.intelligence + might_stats
	# 装备的平加：三围走 stats，血蓝攻走独立的 hp / mana / damage
	var hp_flat := 0.0
	var mana_flat := 0.0
	var damage_flat := 0.0
	for key in item_keys:
		if not DataRegistry.items.has(key):
			continue
		var item: Dictionary = DataRegistry.items[key]
		var stats: Array = item.get("stats", [0, 0, 0])
		strength += float(stats[0])
		agility += float(stats[1])
		intelligence += float(stats[2])
		hp_flat += float(item.get("hp", 0))
		mana_flat += float(item.get("mana", 0))
		damage_flat += float(item.get("damage", 0))
	# 按 _refresh_bases 的算法
	var max_hp := hero_stats.base_hp + strength * hp_per_str + hp_flat
	var max_mana := hero_stats.base_mana + intelligence * mana_per_int + mana_flat
	var armor := hero_stats.base_armor + (agility - hero_stats.agility) * armor_per_agi
	var base_damage := (unit.damage_min + unit.damage_max) * 0.5
	var attack_damage := base_damage + _primary_value(hero_stats, strength, agility, intelligence) \
		- _primary_value(hero_stats, hero_stats.strength, hero_stats.agility, hero_stats.intelligence) + damage_flat
	return {
		"max_hp": max_hp,
		"max_mana": max_mana,
		"armor": armor,
		"attack_damage": attack_damage,
		"strength": strength,
		"agility": agility,
		"intelligence": intelligence,
	}


static func _primary_value(hero_stats: HeroStats, s: float, a: float, i: float) -> float:
	match hero_stats.primary:
		"agi":
			return a
		"int":
			return i
		_:
			return s
