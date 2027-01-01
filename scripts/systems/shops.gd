extends Node
## 商店（V3-05 起 hero_shop；13 起三家都做了：雇佣兵营地买成套的兵，地精实验室指定买队友科技）。
## 清掉对应类型的据点就开门，买卖走抽屉（从右下指令区的商店按钮打开，V3-22）。开不开门每次都现数 World.camps，不抄状态：
## 有这种类型的据点被友军清掉就是开着，开着的据点里档位最高的决定货架。
## 现价 = 装备底表价钱 × game.shop_price_mult()（这一步恒 1.0，15 的天赋"商店便宜一成"会改它），
## 卖价 = 现价 × sell_ratio 向下取整到 10。买卖的战报自己发（item_bought / item_sold /
## mercenaries_bought；实验室买的科技由 ally_techs 发 tech_taken）；
## 解锁的信息不单独发卡，是清营卡里加一行（EventBus.camp_capture_rewards，钱包 / 掉落也是这么写的）。
## 所有计时用自己的成员变量；状态只存在自己的成员里，随关卡场景生灭。
## V4-06 起货架最前面一直挂着两种药水（消耗品不受档位限制，中档、重档都卖），
## 买了往已有的一格里叠；卖页不列药水（药水不回收）。

const UITheme := preload("res://scripts/ui/ui_theme.gd")

signal state_changed              # 开门状态或货架变了（抽屉开着时刷新用）

## 营地档位从低到高（best_tier 取最高的）
const TIER_ORDER := {"light": 0, "medium": 1, "heavy": 2}
## 装备档位的中文标签
const TIER_LABELS := {"transitional": "过渡", "functional": "功能", "school": "流派"}
## 营地档位的中文标签（雇佣兵行的档位标签）
const CAMP_TIER_LABELS := {"light": "轻型", "medium": "中型", "heavy": "重型"}

var game: Node = null
var _opened := {}                 # 商店类型 -> true：这一局已经报过"解锁"，只报一次
var _finished := false
var _buys := 0                    # 本局第几次购买（战报来源用，连买同名也不合并）
var _sells := 0                   # 本局第几次卖出
var _reported_level := 1          # 上次报过的中立建筑等级（V4-07；升级战报在第 2 块，先立着）
var _next_level_check_at: float = 0.0   # 下一次查升级的时间（每秒查一次，V4-07）
var _level_aligned := false       # 开局的第一次查先悄悄对齐一次（V4-07）：configure 跑在营地放回以前，那会儿算不出真等级


func configure(game_node: Node) -> void:
	game = game_node
	_reported_level = 1
	_level_aligned = false
	EventBus.camp_captured.connect(_on_camp_captured)
	EventBus.camp_capture_rewards.connect(_on_camp_capture_rewards)


## 至少有一个这种类型的据点被友军清掉了。每次都现数 World.camps，不抄状态
func is_open(shop_type: String) -> bool:
	return best_tier(shop_type) != ""


## 这种商店这一版游戏里做出来了吗：看 shops.json 里有没有这家（05 只有英雄商店，13 加另两家）。
## 查看卡上"清掉后能干什么"那一行靠它决定显不显示，免得功能还没做的商店提前报"可以用了"
func handles(shop_type: String) -> bool:
	return DataRegistry.shops.has(shop_type)


## 开着的这种商店里最高的档位（轻 < 中 < 重）；没开返回 ""
func best_tier(shop_type: String) -> String:
	var shop: Dictionary = DataRegistry.get_shop(shop_type)
	if shop.is_empty() or game == null:
		return ""
	var camp_type := String(shop.get("camp_type", ""))
	var best := ""
	var best_rank := -1
	for camp in World.camps:
		if not is_instance_valid(camp) or not camp.is_captured:
			continue
		if camp.captured_by != game.ally_player():
			continue
		if String(camp.camp_type) != camp_type:
			continue
		var rank := int(TIER_ORDER.get(String(camp.tier), -1))
		if rank > best_rank:
			best_rank = rank
			best = String(camp.tier)
	return best


# ---------------------------------------------------------------------------
# 中立建筑的等级（V4-07，“威名”）：三家共用的 1 到 3 级。
# 下面的数都是每次现算、不抄状态（和 best_tier() 一个做法）——
# 从营地归属和 GameClock.now 直接算，不进存档；调数值改了门槛立刻生效。
# 货架改读等级是第 2 块的事，这一块先只有计算。
# ---------------------------------------------------------------------------

## 威名经验：友军清掉的营地的清营经验（xp，哪种营地都算）之和，
## 加已过整分钟数 × constants.neutral_progress.per_minute。关卡没挂好时是 0
func neutral_xp() -> float:
	if game == null or not is_instance_valid(game):
		return 0.0
	var xp := 0.0
	for camp in World.camps:
		if is_instance_valid(camp) and camp.is_captured and camp.captured_by == game.ally_player():
			xp += float(camp.data.get("xp", 0))
	return xp + float(int(GameClock.now / 60.0) * int(DataRegistry.const_value("neutral_progress.per_minute", 20)))


## 全图营地（不管清没清、谁清的）的清营经验总和，升级门槛按它算
func _camps_total_xp() -> float:
	var total := 0.0
	for camp in World.camps:
		if is_instance_valid(camp):
			total += float(camp.data.get("xp", 0))
	return total


## 现在的威名等级：1 到 3。门槛 = 全图营地 xp 总和 × constants 里的比例；图上没有营地时是 1 级
func neutral_level() -> int:
	if game == null or not is_instance_valid(game):
		return 1
	var total := _camps_total_xp()
	if total <= 0.0:
		return 1
	var xp := neutral_xp()
	if xp >= total * float(DataRegistry.const_value("neutral_progress.level3_at", 0.6)):
		return 3
	if xp >= total * float(DataRegistry.const_value("neutral_progress.level2_at", 0.25)):
		return 2
	return 1


## 现在等级对应的货架档位：1 轻档、2 中档、3 重档
func level_tier() -> String:
	if game == null or not is_instance_valid(game):
		return "light"
	match neutral_level():
		2:
			return "medium"
		3:
			return "heavy"
		_:
			return "light"


## 到下一级还差多少威名经验（向上取整）；已是 3 级返回 -1
func next_level_need() -> int:
	if game == null or not is_instance_valid(game):
		return -1
	var level := neutral_level()
	if level >= 3:
		return -1
	var key := "level2_at" if level == 1 else "level3_at"
	var need: float = _camps_total_xp() * float(DataRegistry.const_value("neutral_progress.%s" % key, 0.0)) - neutral_xp()
	return maxi(ceili(need), 0)


## 现在这一级卖什么的短句（查看卡和升级卡用）：英雄商店“过渡、功能装备”、
## 雇佣兵“两名步兵、两名火枪手”、实验室“轻、中档的科技”。关卡没挂好时是空串
func stock_summary(shop_type: String) -> String:
	if game == null or not is_instance_valid(game):
		return ""
	var shop: Dictionary = DataRegistry.get_shop(shop_type)
	if shop.is_empty():
		return ""
	var rank := int(TIER_ORDER.get(level_tier(), 2))
	match shop_type:
		"hero_shop":
			var keys: Array = TIER_LABELS.keys()   # 装备档位的从低到高（transitional < functional < school）
			var labels: Array[String] = []
			for equip_tier in keys:
				if keys.find(String(equip_tier)) <= rank:
					labels.append(String(TIER_LABELS[equip_tier]))
			return "、".join(labels) + "装备"
		"mercenary":
			var names: Array[String] = []
			for set_data in shop.get("sets", []):
				if set_data is Dictionary and int(TIER_ORDER.get(String(set_data.get("tier", "")), 0)) <= rank:
					names.append(String(set_data.get("name_cn", "")))
			return "、".join(names)
		"lab":
			var camp_labels: Array[String] = []
			for camp_tier in CAMP_TIER_LABELS:
				if int(TIER_ORDER.get(String(camp_tier), 0)) <= rank:
					camp_labels.append(String(CAMP_TIER_LABELS[camp_tier]).trim_suffix("型"))
			return "、".join(camp_labels) + "档的科技"
	return ""


## 抽屉标题的悬停提示（V4-07）：现在几级、还差多少升下一级；满级一句
func _level_tip() -> String:
	var level := neutral_level()
	if level >= 3:
		return "威名：现在 3 级，已是最高级"
	return "威名：清掉野怪得经验，每分钟也涨一点。现在 %d 级，再 %d 升 %d 级" % [level, next_level_need(), level + 1]


## 每帧想一想该不该报“威名升级”（V4-07）：照 hud.gd 的节流，每 1 秒查一次；
## 清掉营地的那一下（_on_camp_captured）也会立刻查。finish_match() 里停
func _physics_process(_delta: float) -> void:
	if _finished or game == null or not is_instance_valid(game):
		return
	if not _level_aligned:
		# 第一次查先悄悄对齐（不发卡）：读档时营地是这一帧以前才放回的，configure 那会儿算不出真等级；
		# 老档没有 shops 这一段时 restore() 也不会被调到，靠这里对齐
		_level_aligned = true
		_reported_level = neutral_level()
		return
	if GameClock.now < _next_level_check_at:
		return
	_next_level_check_at = GameClock.now + 1.0
	_check_level_up()


## 威名的等级比上次报过的高了：发战报卡（三家各一行）、发提示、通知界面，记下新等级。
## 降了（调数值把门槛改高）只悄悄改，不发东西；再涨回去时会照常报
func _check_level_up() -> void:
	var level := neutral_level()
	if level == _reported_level:
		return
	if level < _reported_level:
		_reported_level = level
		return
	for grown in range(_reported_level + 1, level + 1):
		EventBus.battle_feedback.emit({
			"kind": "neutral_level_up",
			"title": "威名升到 %d 级" % grown,
			"source_id": "neutral_level:%d" % grown,
			"world_pos": _hero_pos(),
			"lines": [
				{"audience": "hero", "label": "英雄商店", "text": _shop_level_line("hero_shop", grown)},
				{"audience": "hero", "label": "雇佣兵营地", "text": _shop_level_line("mercenary", grown)},
				{"audience": "hero", "label": "地精实验室", "text": _shop_level_line("lab", grown)},
			],
		})
	EventBus.alert.emit("威名升到 %d 级：中立建筑的货更全了（右下角）" % level, _hero_pos())
	state_changed.emit()
	_reported_level = level


## 升级卡里一家店的那行：开着门的写“货更全了：这一级新放开的”，没开门的写“开门以后卖：…”
func _shop_level_line(shop_type: String, level: int) -> String:
	var text := _new_unlock_text(shop_type, level)
	if is_open(shop_type):
		return "货更全了：%s" % text
	return "开门以后卖：%s" % text


## 这一级新放开的东西（V4-07）：英雄商店 2 级“功能装备”、3 级“流派装备”；
## 雇佣兵按套装的名字（2 级“两名火枪手”、3 级“一队混编”）；实验室 2 级“中档的科技”、3 级“重档的科技”
func _new_unlock_text(shop_type: String, level: int) -> String:
	var rank := level - 1
	match shop_type:
		"hero_shop":
			var keys: Array = TIER_LABELS.keys()   # 装备档位的从低到高（transitional < functional < school）
			var labels: Array[String] = []
			for equip_tier in keys:
				if keys.find(String(equip_tier)) == rank:
					labels.append(String(TIER_LABELS[equip_tier]))
			return "、".join(labels) + "装备"
		"mercenary":
			var names: Array[String] = []
			for set_data in DataRegistry.get_shop("mercenary").get("sets", []):
				if set_data is Dictionary and int(TIER_ORDER.get(String(set_data.get("tier", "")), 0)) == rank:
					names.append(String(set_data.get("name_cn", "")))
			return "、".join(names)
		"lab":
			for camp_tier in CAMP_TIER_LABELS:
				if int(TIER_ORDER.get(String(camp_tier), 0)) == rank:
					return "%s档的科技" % String(CAMP_TIER_LABELS[camp_tier]).trim_suffix("型")
	return ""


## 一件装备的现价：底表价钱 × 折扣，四舍五入成整数
func price_of(item_key: String) -> int:
	var item: Dictionary = DataRegistry.get_equipment(item_key)
	if item.is_empty():
		return 0
	var mult := 1.0
	if game != null and is_instance_valid(game):
		mult = game.shop_price_mult()
	return roundi(float(item.get("price", 0)) * mult)


## 一本升级书的现价：底表价钱 × 折扣，四舍五入成整数（和 price_of 同一个算法，V3-14）
func book_price(book_key: String) -> int:
	var book := _book_of(book_key)
	if book.is_empty():
		return 0
	var mult := 1.0
	if game != null and is_instance_valid(game):
		mult = game.shop_price_mult()
	return roundi(float(book.get("price", 0)) * mult)


## 卖出去能拿回多少：现价 × sell_ratio（用到的时候才读），向下取整到 10 的整数倍
func sell_price(item_key: String) -> int:
	var ratio := float(DataRegistry.equipment_rules.get("sell_ratio", 0.6))
	return floori(price_of(item_key) * ratio / 10.0) * 10


## 买一件装备。任何一条不满足就返回 false（原因由界面从 hero_shop_request() 的行里读，
## 这里不报）：商店开着、它的档位在货架上、英雄用得了、物品栏有空格、钱够。
## V4-05 起同一件可以反复买（效果叠加），不再看“已经有没有这件”“局外带没带”
func buy(item_key: String) -> bool:
	if _finished or game == null or game.hero == null or not is_instance_valid(game.hero):
		return false
	if not is_open("hero_shop"):
		return false
	var item: Dictionary = DataRegistry.get_equipment(item_key)
	if item.is_empty():
		return false
	# 消耗品走另一条（V4-06）：商店开着（上面查过）、物品栏放得进、钱够就行——
	# 不看货架档位、不看英雄、不看局外（药水没有 tier 和 hero，用不着那几条）
	if String(item.get("kind", "")) == "consumable":
		if game.hero.items.can_add(item_key) != "":
			return false
		var potion_price := price_of(item_key)
		var potion_before: int = game.wallet.gold
		if not game.wallet.spend(potion_price, false, "shop:hero_shop"):
			return false
		if game.hero.items.add_count(item_key) == 0:
			# 到不了这里（前面查过放得进），防御一下：把钱退回去
			game.wallet.add(potion_price, "shop_refund", true)
			return false
		_buys += 1
		EventBus.battle_feedback.emit({
			"kind": "item_bought",
			"title": "买到 %s" % String(item.get("name_cn", item_key)),
			"source_id": "shop:hero_shop:buy:%s:%d" % [item_key, _buys],
			"world_pos": game.hero.global_position,
			"lines": [
				{"audience": "hero", "label": "金币", "before": potion_before, "after": game.wallet.gold, "delta": -potion_price, "unit": ""},
				{"audience": "hero", "label": "消耗品", "text": String(item.get("desc", ""))},
			],
		})
		state_changed.emit()
		return true
	# stock_tiers 的键是中立建筑的等级（V4-07，light/medium/heavy = 1/2/3 级），不是装备 key：
	# 这一件的档位不在现在的等级货架里就是没货
	var stock: Array = DataRegistry.get_shop("hero_shop").get("stock_tiers", {}).get(level_tier(), [])
	if not stock.has(String(item.get("tier", ""))):
		return false
	var owner := String(item.get("hero", ""))
	if owner != "" and owner != String(game.hero.stats.key):
		return false
	if not game.hero.items.has_empty():
		return false
	var price := price_of(item_key)
	var before: int = game.wallet.gold
	if not game.wallet.spend(price, false, "shop:hero_shop"):
		return false
	if not game.hero.items.add(item_key):
		# 到不了这里（前面查过空格、英雄），防御一下：把钱退回去
		game.wallet.add(price, "shop_refund", true)
		return false
	_buys += 1
	EventBus.battle_feedback.emit({
		"kind": "item_bought",
		"title": "买到 %s" % String(item.get("name_cn", item_key)),
		"source_id": "shop:hero_shop:buy:%s:%d" % [item_key, _buys],
		"world_pos": game.hero.global_position,
		"lines": [
			{"audience": "hero", "label": "金币", "before": before, "after": game.wallet.gold, "delta": -price, "unit": ""},
			{"audience": "hero", "label": "装备", "text": String(item.get("desc", ""))},
		],
	})
	state_changed.emit()
	return true


## 买一本升级书（V3-14）：买了当场用掉（use_book 自己发 book_used 战报），不进物品栏，
## 不受已拥有、物品栏这些限制：商店开着、书架上有这本、钱够就行。
## 发了 state_changed，返回 use_book 的结果
func buy_book(book_key: String) -> bool:
	if _finished or game == null or game.hero == null or not is_instance_valid(game.hero):
		return false
	if not is_open("hero_shop"):
		return false
	if _book_of(book_key).is_empty():
		return false
	var price := book_price(book_key)
	if not game.wallet.spend(price, false, "shop:hero_shop"):
		return false
	var used: bool = game.use_book(book_key)
	state_changed.emit()
	return used


## 卖掉物品栏的一格。格子是空的（或越界）返回 false
func sell(slot: int) -> bool:
	if _finished or game == null or game.hero == null or not is_instance_valid(game.hero):
		return false
	var key: String = game.hero.items.remove_at(slot)
	if key == "":
		return false
	var item: Dictionary = DataRegistry.get_equipment(key)
	var amount := sell_price(key)
	var before: int = game.wallet.gold
	game.wallet.add(amount, "sold", true)
	_sells += 1
	EventBus.battle_feedback.emit({
		"kind": "item_sold",
		"title": "卖掉 %s" % String(item.get("name_cn", key)),
		"source_id": "shop:hero_shop:sell:%s:%d" % [key, _sells],
		"world_pos": game.hero.global_position,
		"lines": [
			{"audience": "hero", "label": "金币", "before": before, "after": game.wallet.gold, "delta": amount, "unit": ""},
			{"audience": "hero", "label": "装备", "text": String(item.get("desc", ""))},
		],
	})
	state_changed.emit()
	return true


## 抽屉要的纯数据（只读，不改世界）。商店没开时"买"的行是空的。
## 卖哪几档装备看中立建筑的等级（V4-07），清掉商店营只管开门
func hero_shop_request() -> Dictionary:
	var request := {
		"title": "英雄商店",
		"wallet": 0,
		"level": neutral_level(),
		"level_tip": _level_tip(),
		"tabs": [{"id": "buy", "label": "买装备"}, {"id": "sell", "label": "卖装备"}],
		"rows": {"buy": [], "sell": []},
		"footer_text": _footer_text(),
	}
	if game == null or game.wallet == null or game.hero == null or not is_instance_valid(game.hero):
		return request
	request["wallet"] = game.wallet.gold
	if not is_open("hero_shop"):
		return request
	# 消耗品（V4-06）：不受货架档位限制，商店一开门就有；按现价从便宜到贵。
	# 排在货架最前面：V3-23 的抽屉一屏只看得到两行，最常买的要第一眼就看到。灰的原因只有"金币不够""物品栏满了"（放不进，含叠满）
	var potions: Array = []
	for key in DataRegistry.equipment:
		if String((DataRegistry.equipment[key] as Dictionary).get("kind", "")) == "consumable":
			potions.append(DataRegistry.equipment[key])
	potions.sort_custom(func(a, b): return price_of(String(a["key"])) < price_of(String(b["key"])))
	for item in potions:
		var key := String(item["key"])
		var disabled := false
		var reason := ""
		if game.wallet.gold < price_of(key):
			disabled = true
			reason = "金币不够"
		elif game.hero.items.can_add(key) != "":
			disabled = true
			reason = "物品栏满了"
		request["rows"]["buy"].append({
			"id": key,
			"name": String(item.get("name_cn", key)),
			# 英雄带着几个（照装备的 owned，界面把它放在第二行说明的前面）
			"owned": game.hero.items.count(key),
			"desc": String(item.get("desc", "")),
			"tag": "消耗品",
			"tag_color": UITheme.COLOR_NEUTRAL,
			"price_text": "%d 金" % price_of(key),
			"action_label": "买",
			"disabled": disabled,
			"disabled_reason": reason,
		})
	# "买"：这一级货架上的装备（stock_tiers 的键是中立建筑的等级，V4-07），去掉英雄用不了的（hero 不符）；
	# 按现价从便宜到贵，排在药水后面。V4-05 起同一件可以反复买：已经有了的不灰，第二行说明的前面写“已有 N”
	var stock: Array = DataRegistry.get_shop("hero_shop").get("stock_tiers", {}).get(level_tier(), [])
	var candidates: Array = []
	for key in DataRegistry.equipment:
		var item: Dictionary = DataRegistry.equipment[key]
		if not stock.has(String(item.get("tier", ""))):
			continue
		var owner := String(item.get("hero", ""))
		if owner != "" and owner != String(game.hero.stats.key):
			continue
		candidates.append(item)
	candidates.sort_custom(func(a, b): return price_of(String(a["key"])) < price_of(String(b["key"])))
	var full: bool = not game.hero.items.has_empty()
	for item in candidates:
		var key := String(item["key"])
		var disabled := false
		var reason := ""
		if game.wallet.gold < price_of(key):
			disabled = true
			reason = "金币不够"
		elif full:
			disabled = true
			reason = "物品栏满了"
		var owned: int = game.hero.items.count(key)
		request["rows"]["buy"].append({
			"id": key,
			"name": String(item.get("name_cn", key)),
			# 英雄带着几件（V4-05）：界面把它放在第二行说明的前面（标题行放不下这个后缀）
			"owned": owned,
			"desc": String(item.get("desc", "")),
			"tag": String(TIER_LABELS.get(String(item.get("tier", "")), "")),
			"tag_color": _tier_color(String(item.get("tier", ""))),
			"price_text": "%d 金" % price_of(key),
			"action_label": "买",
			"disabled": disabled,
			"disabled_reason": reason,
		})
	# "买"页最后：两本升级书（V3-14）。不受已拥有、物品栏的限制，只有钱不够才灰
	for book in DataRegistry.get_shop("hero_shop").get("books", []):
		if not book is Dictionary:
			continue
		var book_key := String(book.get("key", ""))
		var book_disabled: bool = game.wallet.gold < book_price(book_key)
		request["rows"]["buy"].append({
			"id": book_key,
			# 显示名去掉"升级书："前缀（标签已经是"升级书"了，再带一遍抽屉里放不下；V3-13 修）。
			# 只改显示，data/shops.json 里书的名字不动
			"name": String(book.get("name_cn", book_key)).trim_prefix("升级书："),
			"desc": String(book.get("desc", "")),
			"tag": "升级书",
			"tag_color": UITheme.COLOR_ALLY,
			"price_text": "%d 金" % book_price(book_key),
			"action_label": "买",
			"disabled": book_disabled,
			"disabled_reason": "金币不够" if book_disabled else "",
		})
	# "卖"：物品栏里每一格一件，从 0 号格开始（消耗品不回收，V4-06 起不列药水格）
	for i in game.hero.items.slots.size():
		var key: String = game.hero.items.slots[i]
		if key == "" or game.hero.items.is_consumable(key):
			continue
		var item: Dictionary = DataRegistry.get_equipment(key)
		request["rows"]["sell"].append({
			"id": str(i),
			"name": String(item.get("name_cn", key)),
			"desc": String(item.get("desc", "")),
			"price_text": "+%d 金" % sell_price(key),
			"action_label": "卖",
			"disabled": false,
			"disabled_reason": "",
		})
	return request


## 买一套雇佣兵（V3-13）：花玩家的钱，成套的兵立刻加进队友的军队，不占人口，可以反复买。
## 商店开着、有这一套、这一套的档位不高于中立建筑的等级（V4-07）、钱够就行。
## 钱不够 / 没开门返回 false（原因由界面从 mercenary_request() 的行里读）
func buy_mercenaries(set_key: String) -> bool:
	if _finished or game == null:
		return false
	if not is_open("mercenary"):
		return false
	var set_data := _mercenary_set(set_key)
	if set_data.is_empty():
		return false
	if int(TIER_ORDER.get(String(set_data.get("tier", "")), 0)) > int(TIER_ORDER.get(level_tier(), 2)):
		return false
	var price := _mult_price(float(set_data.get("price", 0)))
	var before: int = game.wallet.gold
	if not game.wallet.spend(price, true, "shop:mercenary"):
		return false
	game.ally_techs.spawn_reinforcements(set_data.get("units", []))
	_buys += 1
	EventBus.battle_feedback.emit({
		"kind": "mercenaries_bought",
		"title": "雇佣兵：%s" % String(set_data.get("name_cn", set_key)),
		"source_id": "shop:mercenary:buy:%s:%d" % [set_key, _buys],
		"world_pos": _hero_pos(),
		"lines": [
			{"audience": "hero", "label": "金币", "before": before, "after": game.wallet.gold, "delta": -price, "unit": ""},
			{"audience": "ally", "label": "援军", "text": "队友得到了 %s" % _strip_period(String(set_data.get("desc", "")))},
		],
	})
	state_changed.emit()
	return true


## 在实验室指定买一张队友科技（V3-13）：花玩家的钱，队友照样出建造费（07 的攒钱流程照走）。
## 依次检查：商店开着、类别在货单里、档位不高于实验室、这张能拿（拿过的、前置没满足的、
## 天赋没买的不行）、钱够。买下交给 ally_techs.grant 发战报；万一没发成，钱原路退回
func buy_tech(tech_key: String) -> bool:
	if _finished or game == null:
		return false
	if not is_open("lab"):
		return false
	var tech: Dictionary = DataRegistry.get_ally_tech(tech_key)
	if tech.is_empty():
		return false
	if not DataRegistry.get_shop("lab").get("sells_categories", []).has(String(tech.get("category", ""))):
		return false
	var tier_rank := int(TIER_ORDER.get(String(tech.get("tier", "")), -1))
	if tier_rank < 0 or tier_rank > int(TIER_ORDER.get(level_tier(), -1)):
		return false
	if not game.ally_techs.is_available(tech_key):
		return false
	var price := _mult_price(float(tech.get("lab_price", 0)))
	if not game.wallet.spend(price, true, "shop:lab"):
		return false
	if not game.ally_techs.grant(tech_key, price):
		# 到不了这里（前面查过能不能拿），防御一下：把钱原路退回
		game.wallet.add(price, "refund", true)
		return false
	state_changed.emit()
	return true


## 抽屉要的纯数据：雇佣兵营地（V3-13，只读，不改世界）。没开门时"买兵"的行是空的；
## 开着时档位不高于中立建筑等级的那几套（V4-07）按现价从便宜到贵排，钱不够的那套灰着
func mercenary_request() -> Dictionary:
	var request := {
		"title": "雇佣兵营地",
		"wallet": 0,
		"level": neutral_level(),
		"level_tip": _level_tip(),
		"tabs": [{"id": "buy", "label": "买兵"}],
		"rows": {"buy": []},
		"footer_text": "买了立刻到，不占人口",
	}
	if game == null or game.wallet == null or not is_instance_valid(game.wallet):
		return request
	request["wallet"] = game.wallet.gold
	if not is_open("mercenary"):
		return request
	var level_rank := int(TIER_ORDER.get(level_tier(), 2))
	var sets: Array = []
	for entry in DataRegistry.get_shop("mercenary").get("sets", []):
		if entry is Dictionary and int(TIER_ORDER.get(String(entry.get("tier", "")), 0)) <= level_rank:
			sets.append(entry)
	sets.sort_custom(func(a, b): return _mult_price(float(a.get("price", 0))) < _mult_price(float(b.get("price", 0))))
	for set_data in sets:
		var set_key := String(set_data.get("key", ""))
		var price := _mult_price(float(set_data.get("price", 0)))
		var poor: bool = game.wallet.gold < price
		request["rows"]["buy"].append({
			"id": set_key,
			"name": String(set_data.get("name_cn", set_key)),
			"desc": String(set_data.get("desc", "")),
			"tag": String(CAMP_TIER_LABELS.get(String(set_data.get("tier", "")), "")),
			"tag_color": _camp_tier_color(String(set_data.get("tier", ""))),
			"price_text": "%d 金" % price,
			"action_label": "买",
			"disabled": poor,
			"disabled_reason": "金币不够" if poor else "",
		})
	return request


## 抽屉要的纯数据：地精实验室（V3-13）。能卖的科技（类别在货单里、档位不高于中立建筑的等级，V4-07）
## 按现价从便宜到贵排；说明后面带一句花费（队友照样要出建造费）；
## 拿过的、前置没满足的、天赋没买的、钱不够的灰着，原因写明
func lab_request() -> Dictionary:
	var request := {
		"title": "地精实验室",
		"wallet": 0,
		"level": neutral_level(),
		"level_tip": _level_tip(),
		"tabs": [{"id": "buy", "label": "买科技"}],
		"rows": {"buy": []},
		"footer_text": "买下的科技队友照样要出建造费",
	}
	if game == null or game.wallet == null or not is_instance_valid(game.wallet) \
			or game.ally_techs == null or not is_instance_valid(game.ally_techs):
		return request
	request["wallet"] = game.wallet.gold
	if not is_open("lab"):
		return request
	var sells: Array = DataRegistry.get_shop("lab").get("sells_categories", [])
	var tier_rank := int(TIER_ORDER.get(level_tier(), -1))
	var candidates: Array = []
	for key in DataRegistry.ally_techs:
		var tech: Dictionary = DataRegistry.ally_techs[key]
		if not tech is Dictionary:
			continue
		if not sells.has(String(tech.get("category", ""))):
			continue
		if int(TIER_ORDER.get(String(tech.get("tier", "")), -1)) > tier_rank:
			continue
		candidates.append(tech)
	candidates.sort_custom(func(a, b): return _mult_price(float(a.get("lab_price", 0))) < _mult_price(float(b.get("lab_price", 0))))
	for tech in candidates:
		var key := String(tech["key"])
		var price := _mult_price(float(tech.get("lab_price", 0)))
		var reason := _lab_disabled_reason(tech, price)
		var category := String(tech.get("category", ""))
		request["rows"]["buy"].append({
			"id": key,
			"name": String(tech.get("name_cn", key)),
			"desc": "%s %s" % [String(tech.get("desc", "")), game.ally_techs.cost_text(key)],
			"tag": String(DataRegistry.ally_tech_rules.get("category_names", {}).get(category, category)),
			"tag_color": _category_color(category),
			"price_text": "%d 金" % price,
			"action_label": "买",
			"disabled": reason != "",
			"disabled_reason": reason,
		})
	return request


## 关卡结束：断开信号、停每帧的升级检查，之后不再买卖
func finish_match() -> void:
	set_physics_process(false)
	_finished = true
	if EventBus.camp_captured.is_connected(_on_camp_captured):
		EventBus.camp_captured.disconnect(_on_camp_captured)
	if EventBus.camp_capture_rewards.is_connected(_on_camp_capture_rewards):
		EventBus.camp_capture_rewards.disconnect(_on_camp_capture_rewards)


## 存档（V3-19B）：这一局已经开过门的是哪几家、买到卖到第几次（战报来源连号用）。
## 开不开门本身每次都现数 World.camps，不用存。雇佣兵"每套买过几次"现在的代码里没有
## 这本账（只有总次数），存不了——真要按套限量的时候再补
func snapshot() -> Dictionary:
	var opened := []
	for shop_type in _opened:
		opened.append(String(shop_type))
	opened.sort()
	return {"opened": opened, "buys": _buys, "sells": _sells}


## 读档照着放回去。末尾把上次报过的等级设成现在算出来的（营地归属和时间在读档时都已恢复，
## V4-07）：读档不发“升级”卡；V4-06 及以前的档没有这一段（data 是空的），等级一样现算
func restore(data: Dictionary) -> void:
	if data.is_empty():
		_reported_level = neutral_level()
		return
	_opened = {}
	for shop_type in data.get("opened", []):
		_opened[String(shop_type)] = true
	_buys = int(data.get("buys", 0))
	_sells = int(data.get("sells", 0))
	_reported_level = neutral_level()


# ---------------------------------------------------------------------------
# 内部
# ---------------------------------------------------------------------------

## 这个营地类型对应哪家商店？有就返回商店类型（shops.json 的 key），没有返回 ""
func _shop_of(camp_type: String) -> String:
	for shop_type in DataRegistry.shops:
		var shop = DataRegistry.shops[shop_type]
		if shop is Dictionary and String(shop.get("camp_type", "")) == camp_type:
			return String(shop_type)
	return ""


## 书架上的一本（shops.json 的 hero_shop.books 按 key 找，V3-14）。没有返回 {}
func _book_of(book_key: String) -> Dictionary:
	for book in DataRegistry.get_shop("hero_shop").get("books", []):
		if book is Dictionary and String(book.get("key", "")) == book_key:
			return book
	return {}


## 有据点被清掉（谁清的都算）。和商店同类型的据点变了，开门状态就可能变，
## 通知界面刷新（指令区的商店按钮每帧也会查 is_open，这里主要给开着的抽屉用）。
## 真正报"解锁"在 camp_capture_rewards 里做，那时还能往清营卡里加行
func _on_camp_captured(camp) -> void:
	if _finished or camp == null or not is_instance_valid(camp):
		return
	_check_level_up()   # 哪种营地清掉了都可能升级（V4-07），不用等下一次每秒的查
	if _shop_of(String(camp.camp_type)) == "":
		return
	state_changed.emit()


## 清营奖励发出来之前（camp.gd）。只许往 lines 里加行，不许再发 battle_feedback。
## 友军清掉的和某家商店同类型的据点：这一种商店第一次开门时，往清营卡加一行
## "解锁"，发一条 alert（同一句话），发 state_changed；之后再清同类型的不报
func _on_camp_capture_rewards(camp, lines: Array) -> void:
	if _finished or game == null:
		return
	if camp == null or not is_instance_valid(camp):
		return
	if camp.captured_by != game.ally_player():
		return
	var shop_type := _shop_of(String(camp.camp_type))
	if shop_type == "" or _opened.has(shop_type):
		return
	var shop: Dictionary = DataRegistry.get_shop(shop_type)
	var text := "%s可以用了（右下角）" % String(shop.get("name_cn", shop_type))
	_opened[shop_type] = true
	lines.append({"audience": "hero", "label": "解锁", "text": text})
	EventBus.alert.emit(text, camp.global_position)
	state_changed.emit()


## 一件装备档位的标签颜色：过渡灰白、功能友军蓝、流派金（界面的统一色，只读）
func _tier_color(tier_name: String) -> Color:
	match tier_name:
		"functional":
			return UITheme.COLOR_ALLY
		"school":
			return UITheme.COLOR_GOLD
	return Color(0.8, 0.8, 0.78)


## 底表价钱 × 折扣，四舍五入成整数（雇佣兵套装和实验室科技共用，price_of 同一个算法）
func _mult_price(base: float) -> int:
	var mult := 1.0
	if game != null and is_instance_valid(game):
		mult = game.shop_price_mult()
	return roundi(base * mult)


## 一套雇佣兵（shops.json 的 mercenary.sets 按 key 找，V3-13）。没有返回 {}
func _mercenary_set(set_key: String) -> Dictionary:
	for entry in DataRegistry.get_shop("mercenary").get("sets", []):
		if entry is Dictionary and String(entry.get("key", "")) == set_key:
			return entry
	return {}


## 雇佣兵档位的标签颜色：轻型灰白、中型友军蓝、重型金（界面的统一色，只读）
func _camp_tier_color(tier_name: String) -> Color:
	match tier_name:
		"medium":
			return UITheme.COLOR_ALLY
		"heavy":
			return UITheme.COLOR_GOLD
	return Color(0.8, 0.8, 0.78)


## 队友科技类别的标签颜色（V3-13）：蓝图友军蓝、研究中立、强化金、经济绿、补给正文色（只读）
func _category_color(category: String) -> Color:
	match category:
		"blueprint":
			return UITheme.COLOR_ALLY
		"research":
			return UITheme.COLOR_NEUTRAL
		"buff":
			return UITheme.COLOR_GOLD
		"economy":
			return UITheme.COLOR_GOOD
	return UITheme.COLOR_TEXT


## 实验室一行现在的灰态原因（V3-13，和 buy_tech 的检查一个次序）；能买返回 ""。
## 投资型拿过就灰（补给可以反复买，拿过不灰）；要天赋的 V3-15 以前买不了
func _lab_disabled_reason(tech: Dictionary, price: int) -> String:
	var key := String(tech["key"])
	if game.ally_techs.INVEST_CATEGORIES.has(String(tech.get("category", ""))):
		if game.ally_techs.is_invested(key):
			return "已拿过"
		for req in tech.get("requires", []):
			if not game.ally_techs.is_invested(String(req)):
				return "前置没满足"
		var talent := String(tech.get("talent", ""))
		if talent != "" and not game.has_talent(talent):
			return "天赋没买"
	if game.wallet.gold < price:
		return "金币不够"
	return ""


## 去掉句尾的句号（战报里引用数据说明时用，V3-13）
func _strip_period(text: String) -> String:
	return text.trim_suffix("。")


## 英雄的位置（战报定位用）。英雄没了返回原点
func _hero_pos() -> Vector2:
	if game != null and is_instance_valid(game) and game.hero != null and is_instance_valid(game.hero):
		return game.hero.global_position
	return Vector2.ZERO


## 页脚那句话跟着卖价比率走：0.1 的整数倍写成"几成"（0.6 → 六成、1.0 → 十成），
## 不是整数倍写成百分数（0.55 → 55%）
func _footer_text() -> String:
	var ratio := float(DataRegistry.equipment_rules.get("sell_ratio", 0.6))
	var steps := roundi(ratio * 10.0)
	if absf(ratio * 10.0 - float(steps)) < 0.001 and steps >= 1 and steps <= 10:
		var names := ["一", "二", "三", "四", "五", "六", "七", "八", "九", "十"]
		return "卖装备拿回%s成" % names[steps - 1]
	return "卖装备拿回 %d%%" % roundi(ratio * 100.0)
