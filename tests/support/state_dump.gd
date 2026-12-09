extends RefCounted
## 状态快照（V3-19B 验收的尺子）：把一局里所有该存的东西抄成分块的文字。
## 用例的套路固定：玩一段 → 抄一份（甲）→ 存 → 重开一局放回去 → 再抄一份（乙）→ 甲和乙逐块相同。
## 每一块的内容就是规格 19B 第 4.3 节"存什么"那一列；顺序全部固定（数组先排好序），
## 不能用字典的遍历顺序碰运气。单位这一块不写命令和路径：读档以后手上的活会重新安排。
## 块按小块逐个加上：第 1 小块做时钟、势力、资源、营地、建筑、单位、英雄；
## 钱包、技能卡、队友科技……在后面的小块里接着加。

const SIDES := ["ally", "enemy"]


## 分块的快照：块名 -> 文字。哪一块不一样，就是那个系统漏了东西
static func capture(game: Node) -> Dictionary:
	var dump := {}
	dump["clock"] = _clock()
	dump["sides"] = _sides(game)
	dump["resources"] = _resources()
	dump["camps"] = _camps(game)
	dump["buildings"] = _buildings(game)
	dump["units"] = _units(game)
	dump["hero"] = _hero(game)
	return dump


## 拼起来的一份（打印给人看）
static func text(game: Node) -> String:
	var dump := capture(game)
	var parts := PackedStringArray()
	for key in ["clock", "sides", "resources", "camps", "buildings", "units", "hero"]:
		parts.append("=== %s ===" % key)
		parts.append(String(dump.get(key, "")))
	return "\n".join(parts)


## 不一样的块名，按 capture 里的固定顺序排
static func diff(a: Dictionary, b: Dictionary) -> PackedStringArray:
	var differing := PackedStringArray()
	for key in ["clock", "sides", "resources", "camps", "buildings", "units", "hero"]:
		if String(a.get(key, "")) != String(b.get(key, "")):
			differing.append(key)
	for key in a:
		if not b.has(key):
			differing.append(key)
	for key in b:
		if not a.has(key):
			differing.append(key)
	return differing


static func _clock() -> String:
	return "%.3f" % GameClock.now


## 两个势力（PlayerState）的金、木、人口、科技等级、采集倍率和训练速度表
static func _sides(game: Node) -> String:
	var lines := PackedStringArray()
	for side_name in SIDES:
		var p: PlayerState = game.side(side_name)["player"]
		lines.append("%s gold=%d lumber=%d food_cap=%d food_used=%d tier=%d" % [
			side_name, p.gold, p.lumber, p.food_cap, p.food_used, p.tier])
		lines.append("%s attack=%d armor=%d income_mult=%.6f vs_building=%.6f train_all=%.6f" % [
			side_name, p.upgrade_level("attack"), p.upgrade_level("armor"),
			p.income_mult, p.ally_blueprint_vs_building_mult, p.ally_blueprint_training_rate])
		var source_ids: Array = p.income_sources.keys()
		source_ids.sort()
		for source_id in source_ids:
			var src: Dictionary = p.income_sources[source_id]
			lines.append("%s income %s=%.6f %s" % [side_name, source_id,
				float(src.get("addition", 0.0)), String(src.get("title", ""))])
		var rate_keys: Array = p.training_rate_by_unit.keys()
		rate_keys.sort()
		for key in rate_keys:
			lines.append("%s train %s=%.6f" % [side_name, key, float(p.training_rate_by_unit[key])])
	return "\n".join(lines)


## 金矿和树还剩多少（采空的树已经从登记表里摘掉了，所以这一块天然不会列出它）
static func _resources() -> String:
	var entries: Array = []
	for node in World.resource_nodes:
		if not is_instance_valid(node):
			continue
		entries.append([node.cells.position.x, node.cells.position.y, node.cells.size.x,
			node.cells.size.y, String(node.resource_kind()), node.amount_left])
	entries.sort_custom(func(a: Array, b: Array) -> bool:
		for i in 4:
			if a[i] != b[i]:
				return a[i] < b[i]
		return false)
	var lines := PackedStringArray()
	for e in entries:
		lines.append("%s %d,%d %dx%d %.3f" % [e[4], e[0], e[1], e[2], e[3], e[5]])
	return "\n".join(lines)


## 营地：清没清、谁清的、活着的守卫（原始序号、key、血量、位置）
static func _camps(game: Node) -> String:
	var camps: Array = World.camps.filter(func(c) -> bool: return is_instance_valid(c))
	camps.sort_custom(func(a, b) -> bool: return String(a.camp_instance_id) < String(b.camp_instance_id))
	var lines := PackedStringArray()
	for camp in camps:
		var by := "none"
		if camp.captured_by != null:
			by = _side_of_player(game, camp.captured_by)
		lines.append("%s captured=%s by=%s" % [camp.camp_instance_id, str(camp.is_captured), by])
		var guards: Array = camp.guards.filter(func(g) -> bool: return is_instance_valid(g) and not g.dead)
		guards.sort_custom(func(a, b) -> bool: return int(a.camp_guard_index) < int(b.camp_guard_index))
		for g in guards:
			lines.append("  guard %d %s %.2f %.2f,%.2f" % [int(g.camp_guard_index), String(g.stats.key),
				g.hp, g.global_position.x, g.global_position.y])
	return "\n".join(lines)


## 建筑：哪一方、key、占地、血量、建造进度、建没建好、生产队列、在训和研究还剩多少、升到一半、集结点
static func _buildings(game: Node) -> String:
	var buildings: Array = World.buildings.filter(func(b) -> bool: return is_instance_valid(b) and not b.dead)
	buildings.sort_custom(func(a, b) -> bool:
		if a.cells.position.x != b.cells.position.x:
			return a.cells.position.x < b.cells.position.x
		if a.cells.position.y != b.cells.position.y:
			return a.cells.position.y < b.cells.position.y
		if a.cells.size.x != b.cells.size.x:
			return a.cells.size.x < b.cells.size.x
		return a.cells.size.y < b.cells.size.y)
	var lines := PackedStringArray()
	for b in buildings:
		var train_left: float = b._train_left if not b.queue.is_empty() else 0.0
		var research_left: float = b._research_left if b.is_busy() else 0.0
		lines.append("%s %s %d,%d %dx%d hp=%.2f progress=%.4f done=%s queue=%s train_left=%.3f" % [
			_side_of_player(game, b.player), b.stats.key, b.cells.position.x, b.cells.position.y,
			b.cells.size.x, b.cells.size.y, b.hp, b.progress, str(b.is_constructed), ",".join(b.queue),
			train_left])
		lines.append("  research=%s target=%d left=%.3f upgrading=%s rally=%.2f,%.2f" % [
			b.researching, int(b._research_target_level), research_left, b.upgrading_to,
			b.rally_point.x, b.rally_point.y])
	return "\n".join(lines)


## 单位（不含英雄、召唤物和营地守卫）：哪一方、key、出生号、位置、血量、蓝、最大血量、攻击力、
## 是不是波次的兵。最大血量和攻击力写在块里，用来查"队友科技的加成有没有套上"
static func _units(game: Node) -> String:
	var units: Array = World.units.filter(func(u) -> bool:
		if not is_instance_valid(u) or u.dead or u.stats == null:
			return false
		if u.stats.kind in ["hero", "summon"]:
			return false
		return not (u.camp_guard != null and is_instance_valid(u.camp_guard)))
	units.sort_custom(func(a, b) -> bool: return int(a.spawn_index) < int(b.spawn_index))
	var lines := PackedStringArray()
	for u in units:
		lines.append("%s %s #%d %.2f,%.2f hp=%.2f mana=%.2f max_hp=%.2f atk=%.2f scripted=%s" % [
			_side_of_player(game, u.player), u.stats.key, int(u.spawn_index),
			u.global_position.x, u.global_position.y, u.hp, u.mana, u.max_hp(),
			u.modifiers.get_value("attack_damage"), str(u.scripted)])
	return "\n".join(lines)


## 英雄：key、等级、经验、技能点、三围、各技能等级、物品栏、血、蓝、最大血量、最大蓝
static func _hero(game: Node) -> String:
	var hero = game.hero
	if hero == null or not is_instance_valid(hero):
		return ""
	var levels := PackedStringArray()
	var cooldowns := PackedStringArray()
	for s in hero.skills:
		levels.append(str(int(s.level)))
		cooldowns.append("%.3f" % float(s.cooldown_left))
	var items := PackedStringArray()
	for slot in hero.items.slots:
		items.append(String(slot))
	var lines := PackedStringArray()
	lines.append("%s level=%d xp=%.3f points=%d str=%.2f agi=%.2f int=%.2f" % [
		String(hero.stats.key), hero.level, hero.xp, hero.skill_points,
		hero.strength, hero.agility, hero.intelligence])
	lines.append("skills=%s cooldowns=%s items=%s" % ["、".join(levels), "、".join(cooldowns), ",".join(items)])
	lines.append("hp=%.2f mana=%.2f max_hp=%.2f max_mana=%.2f" % [
		hero.hp, hero.mana, hero.max_hp(), hero.max_mana()])
	return "\n".join(lines)


## 这股势力是哪一方：ally / enemy / other（野怪）
static func _side_of_player(game: Node, player: PlayerState) -> String:
	for side_name in SIDES:
		if game.side(side_name)["player"] == player:
			return side_name
	return "other"
