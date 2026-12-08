extends RefCounted
## 只读投影（V2-01）：给定英雄、带的装备、买着的天赋格子，算出 1 级时的实际属性。
## 只由养成页使用，不创建单位、不写存档。算法与 hero.gd 的 _refresh_bases 一致。
## V3-15 起天赋没有等级了：传入买着的格子 key，只算属于这个英雄的树
## （带着大法师，山丘之王树买了也不算）；stat 和 attributes 在这里生效，
## 其它效果（卡池、科技、钱、补给……）不进三围，不在这里算。

## 投影某位英雄带上这些装备、这些天赋格子之后的属性。英雄定义缺失时返回空字典。
## talent_keys 是买着的格子（SaveData.talents.keys()），item_keys 是带的装备
static func project(hero_key: String, item_keys: Array = [], talent_keys: Array = []) -> Dictionary:
	if not DataRegistry.heroes.has(hero_key):
		return {}
	var hero_stats: HeroStats = DataRegistry.heroes[hero_key]
	var rules: Dictionary = DataRegistry.hero_rules
	var unit: UnitStats = DataRegistry.get_unit(hero_key)
	var hp_per_str := float(rules.get("hp_per_str", 25))
	var mana_per_int := float(rules.get("mana_per_int", 15))
	var armor_per_agi := float(rules.get("armor_per_agi", 0.3))
	var strength := float(hero_stats.strength)
	var agility := float(hero_stats.agility)
	var intelligence := float(hero_stats.intelligence)
	# 天赋树：stat（血 / 蓝 / 护甲的平加）和 attributes（三维各加）
	var hp_flat := 0.0
	var mana_flat := 0.0
	var armor_flat := 0.0
	for key in talent_keys:
		var node: Dictionary = DataRegistry.talent_nodes.get(String(key), {})
		if node.is_empty() or not _tree_matches_hero(String(node.get("tree", "")), hero_key):
			continue
		var effect: Dictionary = node.get("effect", {})
		match String(effect.get("type", "")):
			"stat":
				match String(effect.get("stat", "")):
					"max_hp":
						hp_flat += float(effect.get("add", 0.0))
					"max_mana":
						mana_flat += float(effect.get("add", 0.0))
					"armor":
						armor_flat += float(effect.get("add", 0.0))
			"attributes":
				var add := float(effect.get("add", 0.0))
				strength += add
				agility += add
				intelligence += add
	# 装备的平加：三围走 stats，血蓝攻走独立的 hp / mana / damage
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
	var armor := hero_stats.base_armor + (agility - hero_stats.agility) * armor_per_agi + armor_flat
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


## 一棵树是不是这个英雄的（没有 hero 的树对所有英雄生效，但那两棵没有 stat / attributes 格子）
static func _tree_matches_hero(tree_key: String, hero_key: String) -> bool:
	for tree in DataRegistry.talent_trees.get("trees", []):
		if tree is Dictionary and String(tree.get("key", "")) == tree_key:
			var tree_hero := String(tree.get("hero", ""))
			return tree_hero == "" or tree_hero == hero_key
	return false


static func _primary_value(hero_stats: HeroStats, s: float, a: float, i: float) -> float:
	match hero_stats.primary:
		"agi":
			return a
		"int":
			return i
		_:
			return s
