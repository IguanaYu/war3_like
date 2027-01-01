extends RefCounted
## 英雄的物品栏（V3-04）：6 格。装备的效果加在英雄的 modifiers 上，来源是 "item:<格号>"，取走就撤掉。
## 调数值页面改了装备的数，hero.refresh_from_data() 末尾会调 apply_all()，跟着变。
## V4-05 起同一件装备可以带多件，一件占一格：效果按格各算各的，所以数值平加、倍率相乘。
## V4-06 起支持叠放的消耗品（equipment.json 里 kind 写 consumable 的药水）：
## 同 key 叠一格、一格最多 stack 个，use_at() 用掉一个少一个；它没有装备效果，apply_all() 跳过。

const SLOT_COUNT := 6

var hero = null
var slots: Array[String] = []      # 每一格放的是哪件装备的 key，"" = 空
var counts: Array[int] = []        # 每一格叠了几个（V4-06）：装备格是 1，空格是 0


func setup(hero_node) -> void:
	hero = hero_node
	slots.clear()
	counts.clear()
	for i in SLOT_COUNT:
		slots.append("")
		counts.append(0)


func used() -> int:
	var count := 0
	for key in slots:
		if key != "":
			count += 1
	return count


func has_empty() -> bool:
	return first_empty() >= 0


func first_empty() -> int:
	for i in slots.size():
		if slots[i] == "":
			return i
	return -1


func has_item(key: String) -> bool:
	return slots.has(key)


## 物品栏里这件有几件（货架的“已有 N”和用例用，V4-05；V4-06 起消耗品把各格的数量加起来）
func count(key: String) -> int:
	var total := 0
	for i in slots.size():
		if slots[i] == key:
			total += maxi(counts[i], 1)
	return total


## 这件是消耗品吗（equipment.json 里 kind 写 consumable 的，V4-06）
func is_consumable(key: String) -> bool:
	return String(DataRegistry.get_equipment(key).get("kind", "")) == "consumable"


## 这一格放不放得进这一件：放得进返回格号（消耗品是同 key 没叠满的格，不然是第一个空格），
## 放不进 -1（V4-06）。can_add() 和 add_count() 共用，判断只写这一遍
func _find_slot_for(key: String) -> int:
	var item: Dictionary = DataRegistry.get_equipment(key)
	if item.is_empty():
		return -1
	var owner_key: String = String(item.get("hero", ""))
	if owner_key != "" and owner_key != hero.stats.key:
		return -1
	if is_consumable(key):
		var stack := int(item.get("stack", 1))
		for i in slots.size():
			if slots[i] == key and counts[i] < stack:
				return i
	return first_empty()


## 放不放得进（商店和机器人问，不改物品栏、不花钱，V4-06）：放得进返回 ""，放不进返回原因
func can_add(key: String) -> String:
	var item: Dictionary = DataRegistry.get_equipment(key)
	var owner_key: String = String(item.get("hero", ""))
	if owner_key != "" and owner_key != hero.stats.key:
		return "英雄不符"
	if _find_slot_for(key) < 0:
		return "物品栏满了"
	return ""


## 放进去几个（0 = 没放进去，商店按这个收钱，V4-06）。消耗品先找同 key 没叠满的格子 +1，
## 找不到再放空格（记 1 个）；装备照旧放一件占一格
func add_count(key: String) -> int:
	var slot := _find_slot_for(key)
	if slot < 0:
		return 0
	if is_consumable(key) and slots[slot] == key:
		counts[slot] += 1
	else:
		slots[slot] = key
		counts[slot] = 1
	apply_all()
	return 1


## 放进第一个空格。返回 false = 满了或英雄不符（V4-05 起已经在身上的也能再放一件）
func add(key: String) -> bool:
	return add_count(key) > 0


## 取走这一格，返回 key；空格返回 ""。消耗品格里还有就只减一个数（V4-06）
func remove_at(slot: int) -> String:
	if slot < 0 or slot >= slots.size() or slots[slot] == "":
		return ""
	var key: String = slots[slot]
	if is_consumable(key) and counts[slot] > 1:
		counts[slot] -= 1
		return key
	slots[slot] = ""
	counts[slot] = 0
	apply_all()
	return key


## 这一格的消耗品现在用不用得掉：能用返回 ""，不能返回原因（V4-06）
func can_use_at(slot: int) -> String:
	if slot < 0 or slot >= slots.size() or slots[slot] == "":
		return "空格"
	var key: String = slots[slot]
	if not is_consumable(key):
		return "这是装备"
	var use: Dictionary = DataRegistry.get_equipment(key).get("use", {})
	if use.has("hp") and hero.hp >= hero.max_hp():
		return "血是满的"
	if use.has("mana") and hero.mana >= hero.max_mana():
		return "蓝是满的"
	return ""


## 用掉这一格的一个消耗品：回血 / 回蓝、数量减一，减到 0 这格变空。返回用没用成（V4-06）
func use_at(slot: int) -> bool:
	if can_use_at(slot) != "":
		return false
	var use: Dictionary = DataRegistry.get_equipment(slots[slot]).get("use", {})
	if use.has("hp"):
		hero.heal(float(use["hp"]))
	if use.has("mana"):
		hero.mana = minf(hero.max_mana(), hero.mana + float(use["mana"]))
	return remove_at(slot) != ""


## 按现在的格子重新加一遍效果
func apply_all() -> void:
	var old_max_hp: float = hero.max_hp()
	var old_max_mana: float = hero.max_mana()
	for i in SLOT_COUNT:
		hero.modifiers.remove_source("item:%d" % i)
	var skill_mods: Dictionary = {}
	for i in slots.size():
		var key: String = slots[i]
		if key == "" or is_consumable(key):
			continue
		var item: Dictionary = DataRegistry.get_equipment(key)
		_apply_stats(item, "item:%d" % i)
		_merge_skill_mods(item.get("skill_mods", {}), skill_mods)
	hero.set_source_mods("items", skill_mods)
	# 上限涨了多少，当前值就加多少；降了就压回上限以内
	hero.hp = minf(hero.max_hp(), hero.hp + maxf(0.0, hero.max_hp() - old_max_hp))
	hero.mana = minf(hero.max_mana(), hero.mana + maxf(0.0, hero.max_mana() - old_max_mana))
	hero.overlay.queue_redraw()
	# 镜像卡（V5-02）：活着的水元素继承装备加成的一半，换了装备跟着变
	hero.refresh_summon_mirror()


## 一件装备的数值效果，换算成英雄的修正（规格 3.2 那张表）
func _apply_stats(item: Dictionary, source: String) -> void:
	var rules: Dictionary = DataRegistry.hero_rules
	var flats := {}
	# stats 是 [力, 敏, 智]：不直接改三围（那是给一次性奖励用的，撤不回来），换算成修正
	var stats: Array = item.get("stats", [])
	if stats.size() == 3:
		var s := float(stats[0])
		var a := float(stats[1])
		var i := float(stats[2])
		flats["max_hp"] = s * float(rules.get("hp_per_str", 25))
		flats["max_mana"] = i * float(rules.get("mana_per_int", 15))
		flats["armor"] = a * float(rules.get("armor_per_agi", 0.3))
		# 主属性那一个加攻击（大法师是智力、山丘之王是力量）
		var primary := s
		match hero.hero_stats.primary:
			"agi":
				primary = a
			"int":
				primary = i
		flats["attack_damage"] = primary
	# 其余字段同名平加：hp→max_hp、mana→max_mana、damage→attack_damage，其余同名
	for field in ["hp", "mana", "damage", "armor", "hp_regen", "mana_regen"]:
		if item.has(field):
			var stat: String = field
			match field:
				"hp":
					stat = "max_hp"
				"mana":
					stat = "max_mana"
				"damage":
					stat = "attack_damage"
			flats[stat] = float(flats.get(stat, 0.0)) + float(item[field])
	for stat in flats:
		if flats[stat] != 0.0:
			hero.modifiers.add_modifier(source, stat, flats[stat])
	# 移动速度是倍率，不是平加
	var speed_mult: float = float(item.get("move_speed_mult", 1.0))
	if speed_mult != 1.0:
		hero.modifiers.add_modifier(source, "move_speed", 0.0, speed_mult)


## 把一件装备的 skill_mods 并进总的字典；两件改同一个项目时相乘
func _merge_skill_mods(mods: Dictionary, merged: Dictionary) -> void:
	for skill_key in mods:
		var stat_mods: Dictionary = mods[skill_key]
		if not merged.has(skill_key):
			merged[skill_key] = {}
		for stat in stat_mods:
			var existing: float = float(merged[skill_key].get(stat, 1.0))
			merged[skill_key][stat] = existing * float(stat_mods[stat])


## 每格一件的清单，给"英雄属性"详情用
func rows() -> Array:
	var result: Array = []
	for i in slots.size():
		if slots[i] == "":
			continue
		var item: Dictionary = DataRegistry.get_equipment(slots[i])
		result.append({
			"slot": i,
			"key": slots[i],
			"name_cn": String(item.get("name_cn", slots[i])),
			"desc": String(item.get("desc", "")),
			"count": maxi(counts[i], 1),
			"source_id": "item:%d" % i,
		})
	return result
