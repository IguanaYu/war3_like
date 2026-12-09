extends Node
## 掉落系统（V3-04）：普通据点清掉必掉一件装备，其它据点按数据里的机会掉。规则都在
## DataRegistry.equipment_rules 里，抽的时候才读（调数值页面改了立刻生效）。
## 非普通据点的随机掉落中了以后，有机会是一本升级书而不是装备（V3-14，equipment.json 的 rules）；
## 书不进物品栏，物品栏满了照样掉、捡到就用。
## 装备掉在地上（GroundItem），英雄走近就捡；物品栏满了或抽不到装备时换成金币（overflow_gold）。
## 抽签用本局种子加 "loot:营地实例 ID" 的子种子（总览 3.1）：同一种子同一营地抽到的永远一样。
## 掉落的信息不单独发战报，是清营卡里加一行（EventBus.camp_capture_rewards，钱包的注释也是这么写的）。
## 地上的东西不会消失，直到被捡或关卡结束（finish_match）。所有计时用自己的成员变量累计。

signal changed                          # 地上的东西增减了（小地图用）

const GroundItemScript := preload("res://scripts/systems/ground_item.gd")

## 装备三档，从高到低：抽到的档位候选空了按这个顺序往下找
const TIERS := ["school", "functional", "transitional"]
## 多久看一次英雄有没有走到地上的装备旁边
const CHECK_SECONDS := 0.2

var game: Node = null
var round_seed: int = 0
var _ground: Array = []                # 地上的 GroundItem 节点
var _finished := false
var _pickups := 0                      # 本局第几次拾取（战报来源用，连捡同名也不合并）
var _check_timer := CHECK_SECONDS


func configure(game_node: Node, seed_value: int) -> void:
	game = game_node
	round_seed = seed_value
	EventBus.camp_capture_rewards.connect(_on_camp_capture_rewards)


## 清营奖励发出来之前（camp.gd）。只许掉东西和往 lines 里加行，不许再发 battle_feedback
func _on_camp_capture_rewards(camp, lines: Array) -> void:
	if _finished or game == null:
		return
	if camp == null or not is_instance_valid(camp):
		return
	if camp.captured_by != game.ally_player():
		return
	var result := roll_for_camp(camp)
	if result == "":
		return
	if result == "gold":
		var amount := overflow_gold()
		game.wallet.add(amount, "item_overflow", true)
		lines.append({"audience": "hero", "label": "掉落", "text": "物品栏已满，换成 %d 金" % amount})
		return
	drop(result, camp.global_position)
	if result.begins_with("book_"):
		# 升级书（V3-14）：不进物品栏，名字在商店表的书架里
		lines.append({"audience": "hero", "label": "掉落", "text": "地上有一本：%s" % _book_name(result)})
		return
	var item: Dictionary = DataRegistry.get_equipment(result)
	lines.append({"audience": "hero", "label": "掉落", "text": "地上有一件：%s" % String(item.get("name_cn", result))})


## 抽一次这个营地掉什么。只读，不改世界，测试可以直接调：
## "" = 不掉；"gold" = 换成钱；否则是装备 key 或书 key（book_ 开头，V3-14）
func roll_for_camp(camp: Node) -> String:
	if game == null or game.hero == null or not is_instance_valid(game.hero):
		return ""
	var draw := RandomNumberGenerator.new()
	draw.seed = round_seed ^ String("loot:%s" % String(camp.camp_instance_id)).hash()
	# 普通营地一定掉装备（那件一定是装备，04 的规矩不变），其它类型按数据里的机会
	var camp_type := String(camp.camp_type)
	if camp_type != "normal":
		var chances: Dictionary = DataRegistry.equipment_rules.get("drop_chance_by_type", {})
		if draw.randf() >= float(chances.get(camp_type, 0.0)):
			return ""
		# 升级书（V3-14）：随机掉落中了以后先看是不是书。书不进物品栏，所以这一步排在
		# "物品栏满了换成钱"前面——物品栏满了照样能掉书、照样能捡
		var rules: Dictionary = DataRegistry.equipment_rules.get("rules", {})
		if draw.randf() < float(rules.get("book_drop_share", 0.0)):
			if draw.randf() < float(rules.get("book_random_share", 0.0)):
				return "book_random"
			return "book_point"
	# 物品栏已经满了：不掉东西，直接换钱
	if not game.hero.items.has_empty():
		return "gold"
	# 按营地档位的权重抽一个装备档；这一档候选空了往下找（流派 → 功能 → 过渡）
	var weights: Dictionary = DataRegistry.equipment_rules.get("drop_weights", {}).get(String(camp.tier), {})
	var rolled := _weighted_tier(weights, draw)
	var start := TIERS.find(rolled)
	if start < 0:
		start = 0
	for i in range(start, TIERS.size()):
		var key := _pick_from_tier(TIERS[i], draw)
		if key != "":
			return key
	return "gold"


## 敌方英雄的掉落（V3-18）：从流派装备开始往下找（流派 → 功能 → 过渡），都不行返回 "gold"。
## 只算，不改世界，测试可以直接调；候选的过滤和 _pick_from_tier 一样。
## dedupe_key 用这一波里他是第几个（main.gd 给 "blademaster:第几个"），不用节点的实例 ID（总览 3.1）
func roll_hero_trophy(dedupe_key: String) -> String:
	if game == null or game.hero == null or not is_instance_valid(game.hero):
		return "gold"
	var draw := RandomNumberGenerator.new()
	draw.seed = round_seed ^ ("trophy:" + dedupe_key).hash()
	for tier_name: String in TIERS:
		var key := _pick_from_tier(tier_name, draw)
		if key != "":
			return key
	return "gold"


## 按权重抽一个装备档；权重加起来是 0 时返回 ""
func _weighted_tier(weights: Dictionary, draw: RandomNumberGenerator) -> String:
	var total := 0.0
	for tier in TIERS:
		total += maxf(0.0, float(weights.get(tier, 0.0)))
	if total <= 0.0:
		return ""
	var roll := draw.randf() * total
	for tier in TIERS:
		roll -= maxf(0.0, float(weights.get(tier, 0.0)))
		if roll < 0.0:
			return tier
	return String(TIERS[TIERS.size() - 1])


## 这一档里还能掉的装备中抽一件；没有候选返回 ""。
## 去掉：英雄已经有的、英雄不符的、局外已装备的（SaveData.equipped）、地上已经躺着的
func _pick_from_tier(tier_name: String, draw: RandomNumberGenerator) -> String:
	var candidates: Array = []
	for key in DataRegistry.equipment:
		var item: Dictionary = DataRegistry.equipment[key]
		if String(item.get("tier", "")) != tier_name:
			continue
		if game.hero.items.has_item(key):
			continue
		var owner_key := String(item.get("hero", ""))
		if owner_key != "" and owner_key != String(game.hero.stats.key):
			continue
		if SaveData.equipped.has(key):
			continue
		if _on_ground(key):
			continue
		candidates.append(String(key))
	if candidates.is_empty():
		return ""
	return candidates[draw.randi() % candidates.size()]


func _on_ground(key: String) -> bool:
	for node in _ground:
		if is_instance_valid(node) and String(node.item_key) == key:
			return true
	return false


## 把一件装备掉在地上（掉在营地中心；测试 / 截图也可以指定位置）
func drop(item_key: String, pos: Vector2) -> Node:
	var node := GroundItemScript.new()
	node.setup(item_key, pos)
	game.add_child(node)
	_ground.append(node)
	changed.emit()
	return node


## 地上还躺着的装备（纯数值：key 和坐标），给小地图和测试用
func ground_items() -> Array:
	var result: Array = []
	for node in _ground:
		if is_instance_valid(node):
			result.append({"key": String(node.item_key), "pos": node.global_position})
	return result


## 关卡结束：停掉捡拾，地上的东西全部清掉，之后不再改世界
func finish_match() -> void:
	set_physics_process(false)
	_finished = true
	for node in _ground:
		if is_instance_valid(node):
			node.queue_free()
	_ground.clear()
	changed.emit()


## 存档（V3-19B）：地上还躺着的装备 / 书（key、位置）、本局第几次拾取（战报来源连号用）。
## "哪些掉落处理过"没有单独的账：掉了的要么在地上、要么已经进物品栏 / 用掉，都不用再记
func snapshot() -> Dictionary:
	var items := []
	for node in _ground:
		if is_instance_valid(node):
			items.append({"key": String(node.item_key),
				"pos": [node.global_position.x, node.global_position.y]})
	items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if String(a["key"]) != String(b["key"]):
			return String(a["key"]) < String(b["key"])
		var pa: Array = a["pos"]
		var pb: Array = b["pos"]
		if float(pa[0]) != float(pb[0]):
			return float(pa[0]) < float(pb[0])
		return float(pa[1]) < float(pb[1]))
	return {"items": items, "pickups": _pickups}


## 读档照着放回去：地上的东西一件一件重新掉下去（走 drop，不发战报），拾取计数接上
func restore(data: Dictionary) -> void:
	if data.is_empty() or game == null:
		return
	_pickups = int(data.get("pickups", 0))
	for entry in data.get("items", []):
		var pos: Array = entry["pos"]
		drop(String(entry.get("key", "")), Vector2(float(pos[0]), float(pos[1])))


func _physics_process(delta: float) -> void:
	if _finished or game == null:
		return
	_check_timer -= delta
	if _check_timer > 0.0:
		return
	_check_timer = CHECK_SECONDS
	_try_pickup()


## 英雄活着、走到装备的 pickup_radius 以内就捡；英雄死了不捡（节点还在，只是 dead）
func _try_pickup() -> void:
	var hero = game.hero
	if hero == null or not is_instance_valid(hero) or hero.dead:
		return
	var radius := pickup_radius()
	for node in _ground.duplicate():
		if not is_instance_valid(node):
			_ground.erase(node)
			continue
		if hero.global_position.distance_to(node.global_position) > radius:
			continue
		_pickup(node, hero)


func _pickup(node, hero) -> void:
	var key := String(node.item_key)
	_remove_ground(node)
	if key.begins_with("book_"):
		# 升级书（V3-14）：不进物品栏，捡到就用（用了的效果由 use_book 发 book_used 战报）
		game.use_book(key)
		changed.emit()
		return
	if hero.items.add(key):
		_pickups += 1
		var item: Dictionary = DataRegistry.get_equipment(key)
		EventBus.battle_feedback.emit({
			"kind": "item_pickup",
			"title": "拾取 %s" % String(item.get("name_cn", key)),
			"source_id": "item_pickup:%s:%d" % [key, _pickups],
			"world_pos": hero.global_position,
			"lines": [{"audience": "hero", "label": "装备", "text": String(item.get("desc", ""))}],
		})
	else:
		# 捡不进（这一步只会因为物品栏满了）：这时候没有清营卡可以加行，自己发一张说换成了多少金
		var amount := overflow_gold()
		game.wallet.add(amount, "item_overflow", true)
		_pickups += 1
		EventBus.battle_feedback.emit({
			"kind": "item_pickup",
			"title": "物品栏已满，换成 %d 金" % amount,
			"source_id": "item_pickup:%s:%d" % [key, _pickups],
			"world_pos": hero.global_position,
			"lines": [{"audience": "hero", "label": "装备",
				"text": "%s 放不下，换成了 %d 金" % [String(DataRegistry.get_equipment(key).get("name_cn", key)), amount]}],
		})
	changed.emit()


func _remove_ground(node) -> void:
	_ground.erase(node)
	if is_instance_valid(node):
		node.queue_free()


func overflow_gold() -> int:
	return int(DataRegistry.equipment_rules.get("overflow_gold", 40))


func pickup_radius() -> float:
	return float(DataRegistry.equipment_rules.get("pickup_radius", 56.0))


## 一本升级书的中文名（shops.json 的 hero_shop.books 按 key 找，V3-14）。找不到就用 key
func _book_name(book_key: String) -> String:
	for book in DataRegistry.get_shop("hero_shop").get("books", []):
		if book is Dictionary and String(book.get("key", "")) == book_key:
			return String(book.get("name_cn", book_key))
	return book_key
