extends RefCounted
## 状态快照（V3-19B 验收的尺子）：把一局里所有该存的东西抄成分块的文字。
## 用例的套路固定：玩一段 → 抄一份（甲）→ 存 → 重开一局放回去 → 再抄一份（乙）→ 甲和乙逐块相同。
## 每一块的内容就是规格 19B 第 4.3 节"存什么"那一列；顺序全部固定（数组先排好序），
## 不能用字典的遍历顺序碰运气。单位这一块不写命令和路径：读档以后手上的活会重新安排。
## 块按小块逐个加上：第 1 小块做时钟、势力、资源、营地、建筑、单位、英雄；
## 钱包、技能卡、队友科技……在后面的小块里接着加。

const SIDES := ["ally", "enemy"]


## 块的固定顺序（diff 和 text 都按这个排）
const BLOCKS := ["clock", "sides", "resources", "camps", "buildings", "units", "hero",
	"wallet", "cards", "techs", "blueprints", "expansion", "loot", "sustain", "shops", "main",
	"faction_ai", "army_brain", "waves"]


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
	dump["wallet"] = _wallet(game)
	dump["cards"] = _cards(game)
	dump["techs"] = _techs(game)
	dump["blueprints"] = _blueprints(game)
	dump["expansion"] = _expansion(game)
	dump["loot"] = _loot(game)
	dump["sustain"] = _sustain(game)
	dump["shops"] = _shops(game)
	dump["main"] = _main(game)
	dump["faction_ai"] = _faction_ai(game)
	dump["army_brain"] = _army_brain(game)
	dump["waves"] = _waves(game)
	return dump


## 拼起来的一份（打印给人看）
static func text(game: Node) -> String:
	var dump := capture(game)
	var parts := PackedStringArray()
	for key in BLOCKS:
		parts.append("=== %s ===" % key)
		parts.append(String(dump.get(key, "")))
	return "\n".join(parts)


## 不一样的块名，按 capture 里的固定顺序排
static func diff(a: Dictionary, b: Dictionary) -> PackedStringArray:
	var differing := PackedStringArray()
	for key in BLOCKS:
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


# ---------------------------------------------------------------------------
# 中间一段的块（第 2 小块）：直接读各系统自己的 snapshot()，按固定顺序排成文字
# ---------------------------------------------------------------------------

## 钱包：金币、按来源记的收入（按来源名排）、花给自己和队友的数
static func _wallet(game: Node) -> String:
	var data: Dictionary = game.wallet.snapshot() if is_instance_valid(game.wallet) else {}
	if data.is_empty():
		return ""
	var lines := PackedStringArray()
	lines.append("gold=%d self=%d ally=%d" % [int(data.get("gold", 0)),
		int(data.get("spent_on_self", 0)), int(data.get("spent_on_ally", 0))])
	var earned: Dictionary = data.get("earned", {})
	var keys: Array = earned.keys()
	keys.sort()
	for key in keys:
		lines.append("earned %s=%d" % [String(key), int(earned[key])])
	return "\n".join(lines)


## 技能卡：拿到的（按拿到先后）、待选的（按先后，选项按原顺序）、抽书和三选一的计数
static func _cards(game: Node) -> String:
	var data: Dictionary = game.skill_upgrades.snapshot() if is_instance_valid(game.skill_upgrades) else {}
	if data.is_empty():
		return ""
	var lines := PackedStringArray()
	lines.append("owned=%s" % "、".join(_string_array(data.get("owned", []))))
	var index := 0
	for entry in data.get("pending", []):
		lines.append("pending %d skill=%s cards=%s source=%s" % [index, String(entry.get("skill", "")),
			"、".join(_string_array(entry.get("cards", []))), String(entry.get("source", ""))])
		index += 1
	var counts: Dictionary = data.get("draw_counts", {})
	var keys: Array = counts.keys()
	keys.sort()
	for key in keys:
		lines.append("draw %s=%d" % [String(key), int(counts[key])])
	lines.append("book_count=%d rolls=%d owed=%d first_guaranteed=%s" % [
		int(data.get("book_count", 0)), int(data.get("rolls", 0)), int(data.get("owed_books", 0)),
		str(bool(data.get("first_draw_guaranteed", false)))])
	return "\n".join(lines)


## 队友科技：拿到的（按拿到先后，标付清没付清）、待选的、天赋按兵种的来源
static func _techs(game: Node) -> String:
	var data: Dictionary = game.ally_techs.snapshot() if is_instance_valid(game.ally_techs) else {}
	if data.is_empty():
		return ""
	var unpaid: Array = _string_array(data.get("unpaid", []))
	var lines := PackedStringArray()
	for key in _string_array(data.get("owned", [])):
		lines.append("owned %s paid=%s" % [key, "no" if unpaid.has(key) else "yes"])
	var index := 0
	for entry in data.get("pending", []):
		lines.append("pending %d camp=%s options=%s" % [index, String(entry.get("camp", "")),
			"、".join(_string_array(entry.get("options", [])))])
		index += 1
	var talent: Dictionary = data.get("talent_stats", {})
	var sources: Array = talent.keys()
	sources.sort()
	for source_id in sources:
		var entry: Dictionary = talent[source_id]
		lines.append("talent %s units=%s mods=%s" % [String(source_id),
			"、".join(_string_array(entry.get("units", []))), JSON.stringify(entry.get("mods", {}))])
	return "\n".join(lines)


## 队友建筑：每张蓝图的阶段、地块、建筑（按占地）、护符、狗头人援军
static func _blueprints(game: Node) -> String:
	var data: Dictionary = game.blueprints.snapshot() if is_instance_valid(game.blueprints) else {}
	if data.is_empty():
		return ""
	var lines := PackedStringArray()
	for entry in data.get("entries", []):
		var cells := "（无）"
		if entry.has("cells"):
			cells = _rect_text(entry["cells"])
		lines.append("%s phase=%s slot=%s cells=%s" % [String(entry.get("id", "")),
			String(entry.get("phase", "")), _rect_text(entry.get("slot")), cells])
	for id in _string_array(data.get("destroyed", [])):
		lines.append("%s destroyed" % id)
	lines.append("charm=%s" % str(bool(data.get("charm_granted", false))))
	var kobold_parts := PackedStringArray()
	for index in data.get("kobold_indices", []):
		kobold_parts.append("#%d" % int(index))
	lines.append("kobolds=%s next_in=%.6f" % ["、".join(kobold_parts), float(data.get("kobold_next_in", -1.0))])
	return "\n".join(lines)


## 分矿：状态、大厅（按占地）、重开 / 对账还剩几秒、农民数、对账的基准
static func _expansion(game: Node) -> String:
	var data: Dictionary = game.expansions.snapshot() if is_instance_valid(game.expansions) else {}
	if data.is_empty():
		return ""
	var lines := PackedStringArray()
	lines.append("status=%s hall=%s" % [String(data.get("status", "")),
		_rect_text(data["hall_cells"]) if data.has("hall_cells") else "（无）"])
	lines.append("workers_before=%d workers_used=%d mine_amount=%s" % [
		int(data.get("workers_before", 0)), int(data.get("workers_used", 0)),
		"%.6f" % float(data.get("mine_amount", -1.0))])
	if data.has("reopen_in"):
		lines.append("reopen_in=%.6f" % float(data["reopen_in"]))
	if data.has("account_in"):
		lines.append("account_in=%.6f" % float(data["account_in"]))
	if data.has("funding_cost"):
		var cost: Dictionary = data["funding_cost"]
		lines.append("funding_cost=%d,%d" % [int(cost.get("gold", 0)), int(cost.get("lumber", 0))])
	return "\n".join(lines)


## 掉落：地上还躺着的（按 key、位置排）、拾取计数
static func _loot(game: Node) -> String:
	var data: Dictionary = game.item_loot.snapshot() if is_instance_valid(game.item_loot) else {}
	if data.is_empty():
		return ""
	var lines := PackedStringArray()
	for entry in data.get("items", []):
		var pos: Array = entry["pos"]
		lines.append("ground %s %.2f,%.2f" % [String(entry.get("key", "")), float(pos[0]), float(pos[1])])
	lines.append("pickups=%d" % int(data.get("pickups", 0)))
	return "\n".join(lines)


## 补给：野外补给的库存、每个补给点的状态（按来源 ID 排）、基地增益的冷却
static func _sustain(game: Node) -> String:
	var data: Dictionary = game.sustain.snapshot() if is_instance_valid(game.sustain) else {}
	if data.is_empty():
		return ""
	var lines := PackedStringArray()
	lines.append("field_count=%d" % int(data.get("field_count", 0)))
	var sources: Dictionary = data.get("sources", {})
	var sids: Array = sources.keys()
	sids.sort()
	for sid in sids:
		var src: Dictionary = sources[sid]
		var pos: Array = src["pos"]
		lines.append("source %s name=%s pos=%.2f,%.2f claimed=%s" % [String(sid), String(src.get("name", "")),
			float(pos[0]), float(pos[1]), str(bool(src.get("claimed", false)))])
	lines.append("buff_ready_in=%.6f" % float(data.get("buff_ready_in", 0.0)))
	return "\n".join(lines)


## 商店：开过门的（排序）、买卖次数
static func _shops(game: Node) -> String:
	var data: Dictionary = game.shops.snapshot() if is_instance_valid(game.shops) else {}
	if data.is_empty():
		return ""
	return "opened=%s buys=%d sells=%d" % ["、".join(_string_array(data.get("opened", []))),
		int(data.get("buys", 0)), int(data.get("sells", 0))]


## 主场景自己的计数
static func _main(game: Node) -> String:
	return "kills=%d wave_owed=%d books=%d blademasters=%d" % [int(game._kills_by_hero),
		int(game._wave_clear_owed), int(game._books_used), int(game._blademasters_fallen)]


static func _string_array(value) -> Array:
	var result := []
	for entry in value:
		result.append(String(entry))
	return result


static func _rect_text(cells) -> String:
	return "%d,%d %dx%d" % [int(cells[0]), int(cells[1]), int(cells[2]), int(cells[3])]


# ---------------------------------------------------------------------------
# 最后一段的块（第 3 小块）：电脑——势力 AI、军队大脑、波次导演
# ---------------------------------------------------------------------------

## 势力 AI：要养几个农民、采金采木的分工数、它自己攒钱要买什么、攒钱队列（号 / 花费 / 名字）、
## 分矿大厅（按占地）和归它的农民数。教学关的敌侧没有势力 AI
static func _faction_ai(game: Node) -> String:
	var lines := PackedStringArray()
	for side_name in ["ally", "enemy"]:
		var ai = game.side(side_name).get("ai")
		if not is_instance_valid(ai) or not ai.has_method("snapshot"):
			lines.append("%s （无势力 AI）" % side_name)
			continue
		var data: Dictionary = ai.snapshot()
		lines.append("%s target=%d gold=%d saving=%s" % [side_name, int(data.get("target_workers", 0)),
			int(data.get("gold_workers", 0)), String(data.get("saving_for", ""))])
		for entry in ai.funding_queue():
			var cost: Dictionary = entry["cost"]
			# 预约号不写进快照：读档时由队友科技和分矿重新预约，号本来就会不一样
			lines.append("%s funding %d,%d %s" % [side_name,
				int(cost.get("gold", 0)), int(cost.get("lumber", 0)), String(entry["label"])])
		var hall = ai.expansion_hall
		var hall_text := "（无）"
		if is_instance_valid(hall):
			hall_text = "%d,%d %dx%d" % [hall.cells.position.x, hall.cells.position.y,
				hall.cells.size.x, hall.cells.size.y]
		lines.append("%s expansion_hall=%s workers=%d" % [side_name, hall_text,
			int(ai.expansion_workers)])
	return "
".join(lines)


## 军队大脑：状态、进攻次数、出发兵力、各个截止时刻、进攻点 / 防守点 / 集结点、
## 信号小队（出生号）、点名的营地。教学关的敌侧没有军队大脑
static func _army_brain(game: Node) -> String:
	var lines := PackedStringArray()
	for side_name in ["ally", "enemy"]:
		var brain = game.side(side_name).get("army")
		if not is_instance_valid(brain) or not brain.has_method("snapshot"):
			lines.append("%s （无军队大脑）" % side_name)
			continue
		var data: Dictionary = brain.snapshot()
		lines.append("%s state=%s attacks=%d origin=%d signal_point=%s" % [side_name,
			brain.state_name(), int(data.get("attack_count", 0)), int(data.get("attack_origin", 0)),
			str(bool(data.get("attack_point_is_signal", false)))])
		var attack_point: Array = data.get("attack_point", [0, 0])
		var defend_point: Array = data.get("defend_point", [0, 0])
		var rally: Array = data.get("rally_point", [0, 0])
		lines.append("%s attack_point=%.3f,%.3f defend_point=%.3f,%.3f rally=%.3f,%.3f" % [side_name,
			float(attack_point[0]), float(attack_point[1]), float(defend_point[0]), float(defend_point[1]),
			float(rally[0]), float(rally[1])])
		lines.append("%s deadlines attack=%s hard=%s defend_until=%s signal_expires=%s no_attack=%s reached=%s retreat=%s last_signal=%s last_hit=%s" % [
			side_name, _fmt_time(data.get("attack_deadline")), _fmt_time(data.get("attack_hard_stop")),
			_fmt_time(data.get("defend_until")), _fmt_time(data.get("signal_expires_at")),
			_fmt_time(data.get("no_attack_before")), _fmt_time(data.get("signal_reached_at")),
			_fmt_time(data.get("retreat_started_at")), _fmt_time(data.get("last_signal_at")),
			_fmt_time(data.get("last_base_hit_at"))])
		var squad := PackedStringArray()
		for index in data.get("signal_squad", []):
			squad.append("#%d" % int(index))
		lines.append("%s squad=%s" % [side_name, "、".join(squad) if not squad.is_empty() else "（无）"])
		var last_hit: Array = data.get("last_base_hit_pos", [0, 0])
		lines.append("%s camp=%s last_hit_pos=%.2f,%.2f" % [side_name,
			String(data.get("signal_camp", "")) if String(data.get("signal_camp", "")) != "" else "（无）",
			float(last_hit[0]), float(last_hit[1])])
	return "
".join(lines)


## 波次导演：每一波的状态 / 出发时刻 / 路线 / 目标 / 活着的成员数，丢了哪些来源，
## 每个来源驻军活着的数目，最大同时数
static func _waves(game: Node) -> String:
	var controller = game.enemy_wave_controller()
	if not is_instance_valid(controller) or not controller.has_method("save_state"):
		return "（无波次导演）"
	var data: Dictionary = controller.save_state()
	var lines := PackedStringArray()
	for wave: Dictionary in data.get("waves", []):
		lines.append("%s state=%s launch=%.3f route=%s target=%s members=%d" % [
			String(wave.get("id", "")), String(wave.get("state", "")), float(wave.get("launch_at", 0.0)),
			String(wave.get("route_id", "")), String(wave.get("target", "")),
			(wave.get("members", []) as Array).size()])
	var lost: Dictionary = data.get("lost_sources", {})
	var lost_ids: Array = lost.keys()
	lost_ids.sort()
	for source_id in lost_ids:
		lines.append("lost %s=%.3f" % [String(source_id), float(lost[source_id])])
	for source: Dictionary in data.get("garrisons", []):
		var alive := 0
		for slot in source.get("slots", []):
			if int(slot.get("index", -1)) >= 0:
				alive += 1
		lines.append("garrison %s alive=%d" % [String(source.get("source_id", "")), alive])
	lines.append("peak=%d closed=%s" % [int(data.get("peak_active", 0)), str(bool(data.get("closed", false)))])
	return "
".join(lines)


## 截止时刻：-1e30 的哨兵值写成 -INF
static func _fmt_time(value) -> String:
	var v := float(value)
	return "-INF" if v <= -1.0e29 else "%.3f" % v
