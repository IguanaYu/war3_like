extends Node
## 技能卡（V3-06）。英雄每花一点技能点，为那个技能抽一次三选一。抽到的三张当场定下来存住，
## 玩家什么时候想选都行（界面在后面的块接上）；不选也不会过期。
## 规则数据（概率表 odds、稀有度 rarities）和每张卡的 mods 都在 DataRegistry 里，用到的时候才读，
## 所以调数值页面改了概率，以后的抽卡立刻照新的抽。卡片的倍率是拿到时抄进英雄的倍率表的，
## refresh_from_data() 由 main._on_tuning_changed() 调用，改了卡的数值也立刻生效。
## 抽什么由本局种子决定（总览 3.1）：子种子 = round_seed ^ "cards:<技能 key>:<第几次抽>".hash()，
## 同一局同样的加点顺序抽到的永远一样。选走一张发 card_taken 战报，来源 ID 用 card:<卡 key>。

signal state_changed              # 待选列表变了（抽了一次、选走一张）

## 往下找的顺序：抽到的稀有度没卡了，金 → 蓝 → 白
const RARITY_FALLBACK := {"gold": ["gold", "blue", "white"], "blue": ["blue", "white"], "white": ["white"]}
const RARITY_KEYS := ["white", "blue", "gold"]

var game: Node = null
var round_seed: int = 0
var first_draw_guaranteed := false  # 天赋"首抽保底"（gen_4）：这一局第一次三选一保底有一张蓝卡或金卡
var _pending: Array = []           # 待选列表，按先后排；每项 {"skill", "cards", "source"}
var _owned: Array = []             # 本局拿到的卡的 key，按拿到先后
var _draw_counts: Dictionary = {}  # 技能 key -> 这个技能第几次抽（从 0 起，算子种子用）
var _book_count := 0               # 本局用过几本升级书（从 0 起，算子种子用）
var _rolls := 0                    # 本局第几次三选一（从 0 起；0 = 还没抽过，保底只看这个）
var _owed_books := 0               # 欠着的升级书（天赋"出门带书"）：英雄学技能时用掉
var _finished := false


func configure(game_node: Node, round_seed_value: int) -> void:
	game = game_node
	round_seed = round_seed_value
	if game.hero != null and is_instance_valid(game.hero):
		game.hero.skill_learned.connect(_on_skill_learned)


func pending() -> Array:
	return _pending.duplicate()


func pending_count() -> int:
	return _pending.size()


## 最早的一项待选；没有返回 {}
func first_pending() -> Dictionary:
	return _pending[0] if not _pending.is_empty() else {}


## 给抽屉的纯数据（只读，不改世界）
func request_for(entry: Dictionary) -> Dictionary:
	var skill_key := String(entry.get("skill", ""))
	var skill_name := skill_key
	var skill_data: SkillData = DataRegistry.skills.get(skill_key)
	if skill_data != null:
		skill_name = skill_data.name_cn
	var cards: Array = []
	for key in entry.get("cards", []):
		var card: Dictionary = DataRegistry.get_skill_upgrade(String(key))
		var rarity := String(card.get("rarity", "white"))
		var rarity_def: Dictionary = DataRegistry.skill_upgrade_rules.get("rarities", {}).get(rarity, {})
		# 已经拿过的卡灰掉、写明原因：同一个技能的两组待选是在选走之前抽的，可能都有这一张
		# （一张卡一局只能拿一次，按它 take 会返回 false）
		var owned := _owned.has(String(key))
		cards.append({
			"id": String(key),
			"name": String(card.get("name_cn", key)),
			"tag": String(rarity_def.get("name_cn", rarity)),
			"tag_color": Color(String(rarity_def.get("color", "#ffffff"))),
			"desc": String(card.get("desc", "")),
			"cost_text": "",
			"disabled": owned,
			"disabled_reason": "已拥有" if owned else "",
		})
	return {
		"title": "选一张卡",
		"subtitle": skill_name,
		"progress": "还剩 %d 次" % pending_count(),
		"later_text": "稍后再选",
		"later_enabled": true,
		"cards": cards,
	}


## 抽一次，存进待选列表的末尾，返回那一项。池子里一张能出的卡都没有时返回 {}、待选不变
func roll(skill_key: String, source: String = "learn") -> Dictionary:
	if _finished:
		return {}
	var pool := _available_cards(skill_key)
	if pool.is_empty():
		return {}
	var draw := RandomNumberGenerator.new()
	var times := int(_draw_counts.get(skill_key, 0))
	_draw_counts[skill_key] = times + 1
	draw.seed = round_seed ^ ("cards:%s:%d" % [skill_key, times]).hash()
	var level := _hero_level()
	var chosen: Array = []
	for i in 3:
		var card := _pick_card(pool, chosen, _draw_rarity(draw), draw)
		if card != "":
			chosen.append(card)
	_fill_cards(pool, chosen, level, draw)
	# 首抽保底（V3-15 gen_4）：只管这一局第一次三选一；三张全是白卡时把第一张换成
	# 池子里随机一张还没出现的蓝卡，池子里没有蓝卡就算了
	var first_draw := _rolls == 0
	_rolls += 1
	if first_draw and first_draw_guaranteed and not _has_blue_or_better(chosen):
		var blues: Array = []
		for key in pool:
			if not chosen.has(String(key)) and String(DataRegistry.get_skill_upgrade(String(key)).get("rarity", "")) == "blue":
				blues.append(String(key))
		if not blues.is_empty():
			chosen[0] = blues[draw.randi() % blues.size()]
	_shuffle_cards(draw, chosen)
	var entry := {"skill": skill_key, "cards": chosen, "source": source}
	_pending.append(entry)
	state_changed.emit()
	return entry


## 从最早的一项里选走一张。成功后另外两张作废（不算拿过，以后还能抽到）
func take(card_key: String) -> bool:
	if _finished or _pending.is_empty():
		return false
	var entry: Dictionary = _pending[0]
	var cards: Array = entry["cards"]
	if not cards.has(card_key):
		return false
	var card: Dictionary = DataRegistry.get_skill_upgrade(card_key)
	if card.is_empty() or _owned.has(card_key):
		return false
	_pending.remove_at(0)
	_grant_locked(card_key)
	_emit_taken(card)
	return true


## 不经三选一，直接算拿到（测试和 14 的升级书用）。不发战报、不动待选
func grant(card_key: String) -> bool:
	if _finished:
		return false
	return _grant_locked(card_key)


## 升级书（V3-14）：从英雄已学技能的卡里随机拿一张，直接算拿到。返回卡的 key；没有能拿的返回 ""
## 抽法和 roll() 同一套（按此刻英雄等级掷稀有度，这个稀有度没卡就金 → 蓝 → 白往下找），
## 只是池子是所有已学技能的卡、只抽一张，拿到就 grant 并发那张 card_taken。
## 子种子 = round_seed ^ "book:<本局第几本>".hash()（和 roll 的 "cards:<技能>:<第几次>" 同一个意思）
func grant_book() -> String:
	if _finished or game == null or game.hero == null or not is_instance_valid(game.hero):
		return ""
	var pool: Array = []
	for index in game.hero.skill_count():
		if game.hero.skill_level(index) > 0:
			pool.append_array(_available_cards(String(game.hero.skill_data(index).key)))
	var draw := RandomNumberGenerator.new()
	draw.seed = round_seed ^ ("book:%d" % _book_count).hash()
	_book_count += 1
	if pool.is_empty():
		return ""
	var card := _pick_card(pool, [], _draw_rarity(draw), draw)
	if card == "" or not grant(card):
		return ""
	_emit_taken(DataRegistry.get_skill_upgrade(card))
	return card


## 本局拿到的卡的 key
func owned_cards() -> Array:
	return _owned.duplicate()


func has_card(card_key: String) -> bool:
	return _owned.has(card_key)


## 所有拿到的卡的 mods 合并：同一个技能同一个项目出现几次，倍率相乘、flags 并起来，
## 其它取值后面的覆盖前面的（数据检查保证同一技能的取值项目只有一张卡写）
func card_mods() -> Dictionary:
	var result: Dictionary = {}
	for key in _owned:
		var card: Dictionary = DataRegistry.get_skill_upgrade(String(key))
		var mods: Dictionary = card.get("mods", {})
		for skill_key in mods:
			var target: Dictionary = result.get(skill_key, {})
			var stat_mods: Dictionary = mods[skill_key]
			for stat in stat_mods:
				var stat_name := String(stat)
				var value = stat_mods[stat]
				if stat_name == "flags":
					var merged: Array = target.get("flags", [])
					for flag in value:
						if not merged.has(flag):
							merged.append(flag)
					target["flags"] = merged
				elif DataRegistry.SKILL_CARD_MULTIPLIERS.has(stat_name) and target.has(stat):
					target[stat] = float(target[stat]) * float(value)
				else:
					target[stat] = value
			result[skill_key] = target
	return result


## 关卡结束：停物理处理（没有每帧逻辑，只是标记结束），之后 roll / take / grant 都不再有结果
func finish_match() -> void:
	set_physics_process(false)
	_finished = true


## 存档（V3-19B）：拿到的卡、待选的卡、每个技能抽过几次、用过的书数、第几次三选一、
## 欠几本书、首抽保底还在不在。全是 key 和数字，没有节点引用。
## 卡本身没有等级（一局一张）；英雄的技能等级在英雄那一行里存
func snapshot() -> Dictionary:
	var counts := {}
	for key in _draw_counts:
		counts[String(key)] = int(_draw_counts[key])
	var pending := []
	for entry in _pending:
		pending.append({"skill": String(entry["skill"]), "cards": Array(entry["cards"]),
			"source": String(entry["source"])})
	return {"owned": Array(_owned), "pending": pending, "draw_counts": counts,
		"book_count": _book_count, "rolls": _rolls, "owed_books": _owed_books,
		"first_draw_guaranteed": bool(first_draw_guaranteed)}


## 读档照着放回去。不走 take() / grant()（那会发信号、动待选），直接写状态，
## 最后把拿到的卡的倍率整表登记进英雄（同一个来源 "cards" 覆盖着写，同一张卡只生效一次）
func restore(data: Dictionary) -> void:
	if data.is_empty():
		return
	_owned = []
	for key in data.get("owned", []):
		_owned.append(String(key))
	_pending = []
	for entry in data.get("pending", []):
		var cards := []
		for key in entry.get("cards", []):
			cards.append(String(key))
		_pending.append({"skill": String(entry.get("skill", "")), "cards": cards,
			"source": String(entry.get("source", "learn"))})
	_draw_counts = {}
	for key in data.get("draw_counts", {}):
		_draw_counts[String(key)] = int(data["draw_counts"][key])
	_book_count = int(data.get("book_count", 0))
	_rolls = int(data.get("rolls", 0))
	_owed_books = int(data.get("owed_books", 0))
	first_draw_guaranteed = bool(data.get("first_draw_guaranteed", false))
	_apply_mods()


## 调数值页面改了卡的数值：重新登记一遍（倍率是拿到时抄进英雄倍率表的）
func refresh_from_data() -> void:
	_apply_mods()


# ---------------------------------------------------------------------------
# 内部
# ---------------------------------------------------------------------------

## 三张里有没有蓝卡或金卡（首抽保底用）
func _has_blue_or_better(cards: Array) -> bool:
	for key in cards:
		if String(DataRegistry.get_skill_upgrade(String(key)).get("rarity", "")) != "white":
			return true
	return false


## 天赋"出门带书"（am_7，V3-15）：记一笔欠的书。开局英雄还没学技能，随机书没东西可抽，
## 所以不马上用；英雄第一次学技能时在 _on_skill_learned 里用掉（战报由 main.use_book 发）
func owe_book() -> void:
	_owed_books += 1


func _on_skill_learned(index: int) -> void:
	if _finished or game == null or game.hero == null or not is_instance_valid(game.hero):
		return
	roll(String(game.hero.skill_data(index).key))
	if _owed_books > 0:
		_owed_books -= 1
		game.use_book("book_random")


func _hero_level() -> int:
	if game != null and game.hero != null and is_instance_valid(game.hero):
		return game.hero.level
	return 1


## 这个技能现在能出现的卡：是它的、还没拿过、带 talent 字段的卡要等天赋买了才进池；
## 带 requires 的联动卡（V5-01）要那个技能学了才进池——效果用到另一个技能，没学时抽到就是一张没用的卡。
## requires 写了几个的（V5-04），学会任意一个就进池
func _available_cards(skill_key: String) -> Array:
	var pool: Array = []
	for key in DataRegistry.skill_upgrades:
		var card: Dictionary = DataRegistry.skill_upgrades[key]
		if String(card.get("skill", "")) != skill_key:
			continue
		if _owned.has(String(key)):
			continue
		var talent := String(card.get("talent", ""))
		if talent != "" and (game == null or not game.has_talent(talent)):
			continue
		var required := DataRegistry.card_requires(card)
		if not required.is_empty() and not _any_skill_learned(required):
			continue
		pool.append(String(key))
	return pool


## 这几个技能里有没有学会了的（requires 写了几个时用）
func _any_skill_learned(skill_keys: PackedStringArray) -> bool:
	for skill_key in skill_keys:
		if _skill_learned(skill_key):
			return true
	return false


## 英雄学没学这个技能（等级大于 0）。没有英雄一律算没学
func _skill_learned(skill_key: String) -> bool:
	if game == null or game.hero == null or not is_instance_valid(game.hero):
		return false
	for i in game.hero.skill_count():
		if String(game.hero.skill_data(i).key) == skill_key:
			return game.hero.skill_level(i) > 0
	return false


## 按英雄等级查概率表：取 min_hero_level 不大于等级的最后一行
func _odds_row(level: int) -> Dictionary:
	var row: Dictionary = {}
	for candidate in DataRegistry.skill_upgrade_rules.get("odds", []):
		if candidate is Dictionary and int(candidate.get("min_hero_level", 0)) <= level:
			row = candidate
	return row


## 掷一次稀有度：按此刻英雄等级查概率表，白 → 蓝 → 金累积（加起来是 1，数据检查把关）。
## roll()（三选一）和 grant_book()（升级书）共用
func _draw_rarity(draw: RandomNumberGenerator) -> String:
	var row := _odds_row(_hero_level())
	var dice := draw.randf()
	var acc := 0.0
	for rarity in RARITY_KEYS:
		acc += float(row.get(rarity, 0.0))
		if dice < acc:
			return rarity
	return "gold"


## 从一个稀有度还没被这三张占用的卡里等概率拿一张；这个稀有度没卡了往下一档找，白也没有返回 ""
func _pick_card(pool: Array, chosen: Array, rarity: String, draw: RandomNumberGenerator) -> String:
	for step in RARITY_FALLBACK.get(rarity, RARITY_KEYS):
		var candidates: Array = []
		for key in pool:
			if chosen.has(key):
				continue
			if String(DataRegistry.get_skill_upgrade(String(key)).get("rarity", "")) == step:
				candidates.append(String(key))
		if not candidates.is_empty():
			return String(candidates[draw.randi() % candidates.size()])
	return ""


## 补齐：还有空位、池子里还有没出现的卡，就在剩下的卡里等概率补，补到三张或没卡为止。
## 补齐时候选只限当前等级概率表里机会大于 0 的稀有度（1、2 级不补金卡）
func _fill_cards(pool: Array, chosen: Array, level: int, draw: RandomNumberGenerator) -> void:
	var row := _odds_row(level)
	while chosen.size() < 3:
		var candidates: Array = []
		for key in pool:
			if chosen.has(key):
				continue
			var rarity := String(DataRegistry.get_skill_upgrade(String(key)).get("rarity", ""))
			if float(row.get(rarity, 0.0)) <= 0.0:
				continue
			candidates.append(String(key))
		if candidates.is_empty():
			return
		chosen.append(String(candidates[draw.randi() % candidates.size()]))


## 打乱三张的先后顺序（同一个随机源）
func _shuffle_cards(draw: RandomNumberGenerator, cards: Array) -> void:
	for i in range(cards.size() - 1, 0, -1):
		var j := draw.randi() % (i + 1)
		var swap = cards[i]
		cards[i] = cards[j]
		cards[j] = swap


## 记进已拿、把所有已拿卡的 mods 合并登记进英雄倍率表
func _grant_locked(card_key: String) -> bool:
	var card: Dictionary = DataRegistry.get_skill_upgrade(card_key)
	if card.is_empty() or _owned.has(card_key):
		return false
	_owned.append(card_key)
	_apply_mods()
	return true


func _apply_mods() -> void:
	if game != null and game.hero != null and is_instance_valid(game.hero):
		game.hero.set_source_mods("cards", card_mods())
		# 镜像卡（V5-02）是拿到以后对活着的水元素重算一遍的，拿到时、调数值以后都要跟一遍
		game.hero.refresh_summon_mirror()


## 选走一张的战报（总览 3.4：来源 ID 用 card:<卡 key>，两行是稀有度和效果）
func _emit_taken(card: Dictionary) -> void:
	var rarity := String(card.get("rarity", "white"))
	var rarity_def: Dictionary = DataRegistry.skill_upgrade_rules.get("rarities", {}).get(rarity, {})
	var name_cn := String(card.get("name_cn", ""))
	EventBus.battle_feedback.emit({
		"kind": "card_taken",
		"title": "获得卡：%s" % name_cn,
		"source_id": "card:%s" % String(card.get("key", "")),
		"world_pos": game.hero.global_position,
		"lines": [
			{"audience": "hero", "label": String(rarity_def.get("name_cn", rarity)), "text": name_cn},
			{"audience": "hero", "label": "效果", "text": String(card.get("desc", ""))},
		],
	})
	state_changed.emit()
