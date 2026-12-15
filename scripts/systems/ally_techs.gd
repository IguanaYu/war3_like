extends Node
## 队友科技（V3-08）：每个友军清掉的据点给一次三选一，玩家从抽屉里选一张；拿到的卡按类别生效。
##   投资型（蓝图、研究、强化、经济）：队友出钱，向势力 AI 登记攒钱预约，付清以前不出兵、不研究；
##   立刻生效（援军、补给）：不花钱，选走当场给。
## 抽什么由本局种子决定（总览 3.1）：子种子 = round_seed ^ "techs:<营地实例 ID>".hash()，
## 抽到什么在清营那一刻定住，以后打开界面看到的都一样。投资型拿过就算数（建筑被拆也不回池子）；
## 援军和补给可以重复拿。建筑本身的施工、完工效果归 ally_blueprints 管，这里只把请求发过去。
## 选走一张发 tech_taken 战报，来源 ID 用 tech:<科技 key>（总览 3.4）。

const UITheme := preload("res://scripts/ui/ui_theme.gd")

signal state_changed              # 待选列表或已拿列表变了

## 抽卡时的档位链：本档不够三张就往低一档补（中档补轻档；重档补中档、再补轻档）。永远不从高档补
const TIER_CHAIN := {"light": ["light"], "medium": ["medium", "light"], "heavy": ["heavy", "medium", "light"]}
## 投资型的四类：拿过就算数，生效前队友要先攒钱
const INVEST_CATEGORIES := ["blueprint", "research", "buff", "economy"]
## 六类卡在抽屉里的标签颜色（总览 3.3 规格里定死的）
const CATEGORY_COLORS := {
	"blueprint": Color(0.75, 0.5, 1.0),
	"research": Color(0.4, 0.85, 0.95),
	"buff": UITheme.COLOR_BAD,
	"economy": Color(0.95, 0.8, 0.25),
	"reinforce": UITheme.COLOR_ALLY,
	"supply": UITheme.COLOR_GOOD,
}

var game: Node = null
var ally_ai: Node = null
var round_seed: int = 0
var _pending: Array = []              # 待选列表，按清营先后排；每项 {"camp", "source_name", "options"}
var _owned: Array = []                # 本局拿到的科技 key，按拿到先后（援军、补给可以重复出现）
var _funding_ids: Dictionary = {}     # 科技 key -> 势力 AI 的攒钱预约号（付清后删掉）
var _talent_stats: Dictionary = {}    # 天赋按兵种的来源（V3-15）：source_id -> {"units", "mods"}，新兵和刷新时重套
var _finished := false


func configure(game_node: Node, ally_ai_node: Node, round_seed_value: int) -> void:
	game = game_node
	ally_ai = ally_ai_node
	round_seed = round_seed_value
	EventBus.camp_capture_rewards.connect(_on_camp_capture_rewards)
	World.unit_spawned.connect(_on_unit_spawned)


func pending() -> Array:
	return _pending.duplicate()


func pending_count() -> int:
	return _pending.size()


## 最早的一项待选；没有返回 {}
func first_pending() -> Dictionary:
	return _pending[0] if not _pending.is_empty() else {}


## 给抽屉的纯数据（只读，不改世界）
func request_for(entry: Dictionary) -> Dictionary:
	var cards: Array = []
	for key in entry.get("options", []):
		var tech: Dictionary = DataRegistry.get_ally_tech(String(key))
		if tech.is_empty():
			continue
		var category := String(tech.get("category", ""))
		cards.append({
			"id": String(key),
			"name": String(tech.get("name_cn", key)),
			"tag": String(DataRegistry.ally_tech_rules.get("category_names", {}).get(category, category)),
			"tag_color": CATEGORY_COLORS.get(category, UITheme.COLOR_TEXT),
			"desc": String(tech.get("desc", "")),
			"cost_text": cost_text(String(key)),
			"disabled": not is_available(String(key)),
			"disabled_reason": "",
		})
	return {
		"title": "选一项队友升级",
		"subtitle": String(entry.get("source_name", "")),
		"progress": "还剩 %d 次" % pending_count(),
		"later_text": "稍后再选",
		"later_enabled": true,
		"cards": cards,
	}


## 抽三张（只算，不存）：本档位能出的卡里等概率、不重复地抽，不够三张从低一档补。
## 抽到什么只由本局种子和营地实例 ID 决定，同一局同一个营地抽两次结果一样（测试用）
func roll_for_camp(camp: Node) -> Array:
	var draw := RandomNumberGenerator.new()
	draw.seed = round_seed ^ ("techs:%s" % String(camp.camp_instance_id)).hash()
	var chosen: Array = []
	for tier_name: String in TIER_CHAIN.get(String(camp.tier), ["light"]):
		var pool := _available_in_tier(tier_name)
		while chosen.size() < 3 and not pool.is_empty():
			var index := draw.randi() % pool.size()
			chosen.append(pool[index])
			pool.remove_at(index)
		if chosen.size() >= 3:
			break
	return chosen


## 从最早的一项里选走一张。这张卡要在 first_pending() 的 options 里；选走后这一项出队
func choose(tech_key: String) -> bool:
	if _finished or _pending.is_empty():
		return false
	if not (_pending[0]["options"] as Array).has(tech_key):
		return false
	if not grant(tech_key):
		return false
	_pending.remove_at(0)
	state_changed.emit()
	return true


## 直接算拿到（选卡、实验室、测试都走这里）。投资型拿过再拿返回 false；不发战报以外的副作用。
## paid_by_player 大于 0（V3-13 实验室买的）时，战报最前面加两行：玩家金币的 before / after / delta
## 和"你花了 N 金指定买这张"；原来的第一行"队友要花 …"照旧——玩家要看得见队友还要出建造费
func grant(tech_key: String, paid_by_player: int = 0) -> bool:
	if _finished or game == null:
		return false
	var tech: Dictionary = DataRegistry.get_ally_tech(tech_key)
	if tech.is_empty():
		return false
	if _invest_category(String(tech.get("category", ""))) and _owned.has(tech_key):
		return false
	_owned.append(tech_key)
	var lines := _apply_effect(tech)
	_emit_taken(tech, lines, paid_by_player)
	return true


## 本局拿到的科技 key（援军、补给重复拿的会出现多次）
func owned_techs() -> Array[String]:
	var result: Array[String] = []
	for key in _owned:
		result.append(String(key))
	return result


## 投资型里已经拿过的（拿过就不再出）。援军、补给拿过也记在这里，但它们还能再出
func is_invested(tech_key: String) -> bool:
	return _owned.has(tech_key)


## 现在能不能给：援军、补给恒为真；投资型是"没拿过、requires 里每一张都拿过、没有 talent
## 或天赋买了"。requires 和 talent 这一步的数据里没有，09 和 15 会用
func is_available(tech_key: String) -> bool:
	if _finished or game == null:
		return false
	var tech: Dictionary = DataRegistry.get_ally_tech(tech_key)
	if tech.is_empty():
		return false
	if not _invest_category(String(tech.get("category", ""))):
		return true
	if _owned.has(tech_key):
		return false
	for req in tech.get("requires", []):
		if not _owned.has(String(req)):
			return false
	var talent := String(tech.get("talent", ""))
	if talent != "" and not game.has_talent(talent):
		return false
	return true


## 一张卡现在的状态（"友军"详情和界面用）：
## 建筑卡看 ally_blueprints 里那一项的阶段；其它投资型"等队友攒钱"或"已生效"；援军、补给"已生效"
func status_of(tech_key: String) -> String:
	var tech: Dictionary = DataRegistry.get_ally_tech(tech_key)
	if tech.is_empty() or not _owned.has(tech_key):
		return ""
	if _invest_category(String(tech.get("category", ""))):
		if _funding_ids.has(tech_key):
			return "等队友攒钱"
		if String(tech.get("effect", {}).get("type", "")) == "building" and is_instance_valid(game.blueprints):
			match game.blueprints.phase_of(tech_key):
				"WAITING_WORKER":
					return "等空闲地块" if game.blueprints.waiting_for_slot(tech_key) else "等工人到场"
				"BUILDING":
					return "施工 %d%%" % int(game.blueprints.build_progress(tech_key) * 100.0)
				"ACTIVE":
					return "已完工"
				"DESTROYED":
					return "已被摧毁"
		return "已生效"
	return "已生效"


## 卡上的花费行："队友要花 120 金 20 木" / "不花钱，立刻生效"
func cost_text(tech_key: String) -> String:
	var tech: Dictionary = DataRegistry.get_ally_tech(tech_key)
	if tech.is_empty():
		return ""
	var cost: Dictionary = tech.get("ally_cost", {})
	var gold := int(cost.get("gold", 0))
	var lumber := int(cost.get("lumber", 0))
	if gold == 0 and lumber == 0:
		return "不花钱，立刻生效"
	if lumber == 0:
		return "队友要花 %d 金" % gold
	return "队友要花 %d 金 %d 木" % [gold, lumber]


## 卡上的效果说明就是数据表里的 desc
func preview_text(tech_key: String) -> String:
	return String(DataRegistry.get_ally_tech(tech_key).get("desc", ""))


## 已拿的科技各一行，给"友军"详情用（main.get_ally_bonus_rows() 并进去）
func effect_rows() -> Array:
	var rows: Array = []
	for key in _owned:
		var tech: Dictionary = DataRegistry.get_ally_tech(String(key))
		if tech.is_empty():
			continue
		rows.append({"audience": "ally", "label": String(tech.get("name_cn", String(key))),
			"text": preview_text(String(key)) + " · " + status_of(String(key)),
			"source_id": "tech:%s" % String(key)})
	return rows


## 开分矿的建造费倍率（V3-09，V3-16 改按效果类型走）：拿过、并且队友已经付清钱的、
## effect.type 是 expansion_discount 的卡全部乘起来（以后加减这一类卡不用改代码），没有是 1.0。
## 每次都读表（16 的分矿建造时才用），调数值不用专门重算
func expansion_cost_mult() -> float:
	var mult := 1.0
	for key in _owned:
		var tech_key := String(key)
		if _funding_ids.has(tech_key):
			continue
		var tech: Dictionary = DataRegistry.get_ally_tech(tech_key)
		if String(tech.get("effect", {}).get("type", "")) != "expansion_discount":
			continue
		mult *= float(tech.get("effect", {}).get("mult", 1.0))
	return mult


## 调数值页面改了数据以后按现在的数据重套一遍（main._on_tuning_changed 调）。
## unit_stat、autocast_mult 是付钱那刻抄进单位修正 / 倍率字典里的，同一个来源再设一次就是覆盖；
## 天赋按兵种的来源（talent: 开头，V3-15）也重套。还没付钱的等付了再套。
## expansion_cost_mult() 每次都读表，不用处理
func refresh_from_data() -> void:
	if _finished or game == null:
		return
	for key in _owned:
		var tech_key := String(key)
		if _funding_ids.has(tech_key):
			continue
		var tech: Dictionary = DataRegistry.get_ally_tech(tech_key)
		if tech.is_empty():
			continue
		match String(tech.get("effect", {}).get("type", "")):
			"unit_stat":
				_apply_unit_stat(tech_key)
			"autocast_mult":
				_apply_autocast_mult(tech_key)
	for source_id in _talent_stats:
		var entry: Dictionary = _talent_stats[source_id]
		apply_unit_stat(String(source_id), entry["units"], entry["mods"])


## 关卡结束：清空待选，把还没付的攒钱预约都撤掉，之后选卡、拿到都不再有结果
func finish_match() -> void:
	set_physics_process(false)
	_finished = true
	if ally_ai != null and is_instance_valid(ally_ai) and ally_ai.has_method("cancel_funding"):
		for key in _funding_ids:
			ally_ai.cancel_funding(int(_funding_ids[key]))
	_funding_ids.clear()
	_pending.clear()
	if EventBus.camp_capture_rewards.is_connected(_on_camp_capture_rewards):
		EventBus.camp_capture_rewards.disconnect(_on_camp_capture_rewards)
	state_changed.emit()


## 存档（V3-19B）：拿到的卡（按拿到先后，援军、补给重复拿的会出现多次）、哪些还没付清
## （在攒钱）、待选的卡、天赋按兵种的来源。预约号不存：读档重新预约，号是新的
func snapshot() -> Dictionary:
	var pending := []
	for entry in _pending:
		pending.append({"camp": String(entry["camp"]), "source_name": String(entry["source_name"]),
			"options": Array(entry["options"])})
	var unpaid := []
	for key in _funding_ids:
		unpaid.append(String(key))
	unpaid.sort()
	var talent_stats := {}
	for source_id in _talent_stats:
		var entry: Dictionary = _talent_stats[source_id]
		talent_stats[String(source_id)] = {"units": Array(entry["units"]), "mods": entry["mods"].duplicate()}
	return {"owned": Array(_owned), "pending": pending, "unpaid": unpaid, "talent_stats": talent_stats}


## 读档照着放回去。付清了的卡里只有"给现役单位加属性 / 自动施法倍率"两类要补一遍
## ——单位是在这之前放回去的，出生信号已经错过；同一来源再设一次就是覆盖，不会重。
## 别的效果不补：采集加成、训练速度表、研究等级存在势力那一行里；多造的农民和援军是单位，
## 照单位那一行回来了；建筑归队友建筑那一行。还没付清的向势力 AI 重新预约（号和原来不一样）
func restore(data: Dictionary) -> void:
	if data.is_empty() or game == null:
		return
	_owned = []
	for key in data.get("owned", []):
		_owned.append(String(key))
	_pending = []
	for entry in data.get("pending", []):
		var options := []
		for key in entry.get("options", []):
			options.append(String(key))
		_pending.append({"camp": String(entry.get("camp", "")), "source_name": String(entry.get("source_name", "")),
			"options": options})
	_funding_ids = {}
	_talent_stats = {}
	for source_id in data.get("talent_stats", {}):
		var entry: Dictionary = data["talent_stats"][source_id]
		var units := []
		for unit_key in entry.get("units", []):
			units.append(String(unit_key))
		var mods := {}
		for stat in entry.get("mods", {}):
			mods[String(stat)] = entry["mods"][stat]
		_talent_stats[String(source_id)] = {"units": units, "mods": mods}
	for source_id in _talent_stats:
		var entry: Dictionary = _talent_stats[source_id]
		apply_unit_stat(String(source_id), entry["units"], entry["mods"])
	var unpaid: Array = data.get("unpaid", [])
	for key in _owned:
		var tech_key := String(key)
		var tech: Dictionary = DataRegistry.get_ally_tech(tech_key)
		if tech.is_empty():
			continue
		if unpaid.has(tech_key):
			_rearm_funding(tech_key, tech)
			continue
		match String(tech.get("effect", {}).get("type", "")):
			"unit_stat":
				_apply_unit_stat(tech_key)
			"autocast_mult":
				_apply_autocast_mult(tech_key)


## 读档：还没付清的卡重新向势力 AI 预约。回调照 grant() 当初的接法：
## 建筑卡付清请队友建筑开工，其余付清走 _apply_paid
func _rearm_funding(key: String, tech: Dictionary) -> void:
	if ally_ai == null or not is_instance_valid(ally_ai) or not ally_ai.has_method("request_funding"):
		return
	var on_funded := func() -> void: _apply_paid(key)
	if String(tech.get("effect", {}).get("type", "")) == "building":
		on_funded = func() -> void: _paid_building(key)
	_request_funding(key, tech, on_funded)


# ---------------------------------------------------------------------------
# 内部
# ---------------------------------------------------------------------------

## 清营奖励发出来之前（camp.gd）。友军清掉的据点：抽三张存进待选的末尾，往清营卡加一行。
## 一张能出的卡都没有（这种档位和比它低的都拿完了）就不进待选，也不加那一行
func _on_camp_capture_rewards(camp, lines: Array) -> void:
	if _finished or game == null or camp == null or not is_instance_valid(camp):
		return
	if camp.captured_by != game.ally_player():
		return
	var options := roll_for_camp(camp)
	if options.is_empty():
		return
	_pending.append({"camp": String(camp.camp_instance_id), "source_name": String(camp.name_cn),
		"options": options})
	lines.append({"audience": "ally", "label": "队友三选一", "text": "清掉后可以选一项队友升级（右上角）"})
	state_changed.emit()


## 友军单位生成时，把已付钱的按兵种卡（V3-09）和天赋按兵种的来源（V3-15）再套一遍
func _on_unit_spawned(unit: Node) -> void:
	if _finished or game == null or unit == null or not is_instance_valid(unit):
		return
	if unit.player != game.ally_player():
		return
	for key in _owned:
		var tech_key := String(key)
		if _funding_ids.has(tech_key):
			continue
		var tech: Dictionary = DataRegistry.get_ally_tech(tech_key)
		if tech.is_empty():
			continue
		var effect: Dictionary = tech.get("effect", {})
		match String(effect.get("type", "")):
			"unit_stat":
				_apply_unit_stat_to(unit, "tech:%s" % tech_key, effect.get("units", []), effect)
			"autocast_mult":
				_apply_autocast_mult_to(unit, tech_key, effect)
	for source_id in _talent_stats:
		var entry: Dictionary = _talent_stats[source_id]
		_apply_unit_stat_to(unit, String(source_id), entry["units"], entry["mods"])


## 某个档位现在能出的卡：tier 相同、is_available（投资型拿过的不在，援军补给一直在）
func _available_in_tier(tier_name: String) -> Array:
	var pool: Array = []
	for key in DataRegistry.ally_techs:
		var tech: Dictionary = DataRegistry.ally_techs[key]
		if tech is Dictionary and String(tech.get("tier", "")) == tier_name and is_available(String(key)):
			pool.append(String(key))
	pool.sort()
	return pool


func _invest_category(category: String) -> bool:
	return INVEST_CATEGORIES.has(category)


## 拿到一张卡：按类别生效，返回这次真实发生的效果行（攒钱没付清时为空或只有说明）
func _apply_effect(tech: Dictionary) -> Array:
	var key := String(tech["key"])
	var effect: Dictionary = tech.get("effect", {})
	match String(effect.get("type", "")):
		"building":
			# 钱要队友出：登记攒钱预约，付清后开工；钱是 0 或没有势力 AI（测试里）就直接建
			if _need_funding(tech):
				_request_funding(key, tech, func() -> void: _paid_building(key))
			else:
				_start_building(key)
			return [_ally_line("效果", String(tech.get("desc", "")))]
		"upgrade_levels":
			if _need_funding(tech):
				_request_funding(key, tech, func() -> void: _apply_paid(key))
				return []
			return _apply_upgrade_levels(key)
		"income":
			if _need_funding(tech):
				_request_funding(key, tech, func() -> void: _apply_paid(key))
				return []
			return _apply_income(key)
		"workers":
			if _need_funding(tech):
				_request_funding(key, tech, func() -> void: _apply_paid(key))
				return []
			return _apply_workers(key)
		"unit_stat":
			if _need_funding(tech):
				_request_funding(key, tech, func() -> void: _apply_paid(key))
				return []
			return _apply_unit_stat(key)
		"autocast_mult":
			if _need_funding(tech):
				_request_funding(key, tech, func() -> void: _apply_paid(key))
				return []
			return _apply_autocast_mult(key)
		"expansion_discount":
			if _need_funding(tech):
				_request_funding(key, tech, func() -> void: _apply_paid(key))
				return []
			return _apply_expansion_discount(key)
		"reinforce":
			return [_spawn_reinforce(effect)]
		"supply":
			return _give_supply(effect)
	return []


## 这张投资卡要不要走攒钱：ally_cost 大于 0 且有有效的势力 AI
func _need_funding(tech: Dictionary) -> bool:
	if ally_ai == null or not is_instance_valid(ally_ai):
		return false
	var cost: Dictionary = tech.get("ally_cost", {})
	return int(cost.get("gold", 0)) > 0 or int(cost.get("lumber", 0)) > 0


## 向势力 AI 登记一笔攒钱预约（数目在登记这一刻抄走）。付清后 AI 调回调
func _request_funding(key: String, tech: Dictionary, on_funded: Callable) -> void:
	var cost: Dictionary = tech.get("ally_cost", {})
	_funding_ids[key] = ally_ai.request_funding({"gold": int(cost.get("gold", 0)),
		"lumber": int(cost.get("lumber", 0))}, String(tech.get("name_cn", key)), on_funded)


## 攒的钱付清了：删掉预约记录，把效果真做出来，再发一张带实际数值的战报
## （建筑不在这里发：开工、完工的战报归 ally_blueprints）
func _apply_paid(key: String) -> void:
	_funding_ids.erase(key)
	var tech: Dictionary = DataRegistry.get_ally_tech(key)
	if tech.is_empty():
		return
	var lines: Array = []
	match String(tech.get("effect", {}).get("type", "")):
		"upgrade_levels":
			lines = _apply_upgrade_levels(key)
		"income":
			lines = _apply_income(key)
		"workers":
			lines = _apply_workers(key)
		"unit_stat":
			lines = _apply_unit_stat(key)
		"autocast_mult":
			lines = _apply_autocast_mult(key)
		"expansion_discount":
			lines = _apply_expansion_discount(key)
	if not lines.is_empty():
		_publish(key, "队友升级：%s已生效" % String(tech.get("name_cn", key)), lines)
	state_changed.emit()


## 铁匠铺升级：攻击、护甲各加指定的级数（不超过表里的最大级数；正有人在研究同一级就不动它，
## 免得研究完和这里重复加），然后让场上的兵按新等级重算。战报里每项从几级到几级
func _apply_upgrade_levels(key: String) -> Array:
	var effect: Dictionary = DataRegistry.get_ally_tech(key).get("effect", {})
	var ally: PlayerState = game.ally_player()
	var lines: Array = []
	for field in ["attack", "armor"]:
		var amount := int(effect.get(field, 0))
		if amount <= 0:
			continue
		var levels: Array = DataRegistry.const_value("upgrades.%s.levels" % field, [])
		var current: int = ally.upgrade_level(field)
		var target := mini(current + amount, levels.size())
		var name_cn := String(DataRegistry.const_value("upgrades.%s.name_cn" % field, field))
		if target == current:
			lines.append(_ally_line(name_cn, "已经是最高级，不再升"))
			continue
		if _researching_level(ally, field, current + 1):
			lines.append(_ally_line(name_cn, "正在研究这一级，这次不重复升"))
			continue
		ally.upgrades[field] = target
		lines.append({"audience": "ally", "label": name_cn, "before": float(current),
			"after": float(target), "delta": float(target - current), "unit": "级"})
	World.apply_upgrades(ally)
	return lines


## 是否有建筑正在研究 key 的 current + 1 级
func _researching_level(ally: PlayerState, key: String, target_level: int) -> bool:
	for b in World.buildings_of(ally):
		if not b.dead and b.is_busy() and b.is_researching_level(key, target_level):
			return true
	return false


## 采集 +10%：给友军收入加一个来源（同一个来源再设 = 覆盖）
func _apply_income(key: String) -> Array:
	var tech: Dictionary = DataRegistry.get_ally_tech(key)
	var addition := float(tech.get("effect", {}).get("addition", 0.0))
	game.ally_player().set_income_bonus("tech:%s" % key, String(tech.get("name_cn", key)), addition)
	return [_ally_line("采集收入", "+%d%%" % roundi(addition * 100.0))]


## 多造农民：养兵目标 +2，当场在主基地朝集结点那一侧生成，发一次 unit_trained
## 让势力 AI 马上派它们去采集（和兵营出农民同一个入口）
func _apply_workers(key: String) -> Array:
	var count := int(DataRegistry.get_ally_tech(key).get("effect", {}).get("count", 0))
	if count <= 0 or ally_ai == null or not is_instance_valid(ally_ai):
		return []
	ally_ai.target_workers += count
	var ally: PlayerState = game.ally_player()
	var hall: Node = ally_ai.hall
	if hall == null or not is_instance_valid(hall) or hall.dead:
		return []
	var worker_key := String(ally_ai.FACTIONS[String(ally_ai.faction)].get("worker", "hu_peasant"))
	var from: Vector2 = _spawn_line(hall, _rally_point())
	for i in count:
		var worker = World.spawn_worker(worker_key, ally, from + Vector2(i * 32.0, 0))
		if is_instance_valid(worker):
			World.unit_trained.emit(hall, worker)
	return [_ally_line("农民", "多派 %d 个农民去采集" % count)]


## 按兵种加属性（V3-09）：对场上所有符合条件的友军单位加修正（同一来源再设 = 覆盖），
## 以后生成的单位由 unit_spawned 再套一遍。来源是 tech:<卡的 key>
func _apply_unit_stat(key: String) -> Array:
	var effect: Dictionary = DataRegistry.get_ally_tech(key).get("effect", {})
	var affected := apply_unit_stat("tech:%s" % key, effect.get("units", []), effect)
	var names: Array[String] = []
	for unit_key in effect.get("units", []):
		if DataRegistry.units.has(String(unit_key)):
			names.append(String(DataRegistry.units[String(unit_key)].name_cn))
	return [_ally_line("现役部队", "%d 名单位受益，后续%s也生效" % [affected, "、".join(names)])]


## 按兵种给友军单位加属性修正的公开入口（V3-15 天赋树的 army_2 也走这里，source_id 用
## talent:<格子 key>）。units 是兵种 key 的名单（援军版本也算，unit_matches 认）；
## mods 认 attack_mult / attack_flat / armor_flat / hp_mult（最大生命的倍率）。
## talent: 开头的来源记进 _talent_stats，新兵出生和调数值刷新时重套。返回受益的单位个数
func apply_unit_stat(source_id: String, units: Array, mods: Dictionary) -> int:
	var affected := 0
	for unit in World.alive_units_of(game.ally_player()):
		if _apply_unit_stat_to(unit, source_id, units, mods):
			affected += 1
	if String(source_id).begins_with("talent:"):
		_talent_stats[source_id] = {"units": units, "mods": mods.duplicate()}
	return affected


func _apply_unit_stat_to(unit: Node, source_id: String, units: Array, mods: Dictionary) -> bool:
	if not DataRegistry.unit_matches(unit.stats.key, units):
		return false
	if mods.has("attack_mult"):
		unit.modifiers.add_modifier(source_id, "attack_damage", 0.0, float(mods["attack_mult"]))
	if mods.has("attack_flat"):
		unit.modifiers.add_modifier(source_id, "attack_damage", float(mods["attack_flat"]))
	if mods.has("armor_flat"):
		unit.modifiers.add_modifier(source_id, "armor", float(mods["armor_flat"]))
	if mods.has("hp_mult"):
		# 最大生命的倍率（V3-15）：同一个来源再设一次就是覆盖
		unit.modifiers.add_modifier(source_id, "max_hp", 0.0, float(mods["hp_mult"]))
	return true


## 自动施法倍率（V3-09）：给符合条件的友军单位的倍率字典设一项（unit.autocast_mult），
## 自动施法自己读它；以后生成的单位由 unit_spawned 再套一遍
func _apply_autocast_mult(key: String) -> Array:
	var effect: Dictionary = DataRegistry.get_ally_tech(key).get("effect", {})
	var affected := 0
	for unit in World.alive_units_of(game.ally_player()):
		if _apply_autocast_mult_to(unit, key, effect):
			affected += 1
	var cast_key := String(effect.get("autocast", ""))
	var cast_name := String(DataRegistry.autocast.get(cast_key, {}).get("name_cn", cast_key))
	return [_ally_line("现役部队", "%d 名单位的%s效果加强，后续同兵种也生效" % [affected, cast_name])]


func _apply_autocast_mult_to(unit: Node, key: String, effect: Dictionary) -> bool:
	if not DataRegistry.unit_matches(unit.stats.key, effect.get("units", [])):
		return false
	unit.autocast_mult[String(effect.get("autocast", ""))] = float(effect.get("mult", 1.0))
	return true


## 开矿更便宜（V3-09）：付了就记下"已拿"，当场没有可见的效果；真正少花钱要等 16 的分矿
## 调 expansion_cost_mult()（每次都读表）
func _apply_expansion_discount(key: String) -> Array:
	var mult := float(DataRegistry.get_ally_tech(key).get("effect", {}).get("mult", 1.0))
	return [_ally_line("效果", "以后开分矿的建造费降为原来的 %.0f%%" % roundi(mult * 100.0))]


## 在主基地朝集结点那一侧按顺序生成这些兵，各自走向集结点。返回生成的单位。
## 兵种是不占人口的援军版（数据表 units 里登记的），food_used 不变。
## 援军卡（08）和雇佣兵营地（13）共用这一个入口
func spawn_reinforcements(units: Array) -> Array:
	var ally: PlayerState = game.ally_player()
	var rally := _rally_point()
	var hall: Node = _ally_hall()
	var from: Vector2 = _spawn_line(hall, rally)
	var perpendicular: Vector2 = (rally - (hall.center() if is_instance_valid(hall) else from)).normalized().orthogonal()
	var spawned: Array = []
	var index := 0
	for entry in units:
		if not entry is Dictionary:
			continue
		var unit_key := String(entry.get("key", ""))
		if not DataRegistry.units.has(unit_key):
			continue
		var count := int(entry.get("count", 0))
		for i in count:
			var unit = World.spawn_unit(unit_key, ally, from + perpendicular * (index * 32.0))
			if is_instance_valid(unit):
				unit.issue_move(rally)
				spawned.append(unit)
				index += 1
	return spawned


## 援军：不花钱，立刻生成，战报里写清给了哪些兵
func _spawn_reinforce(effect: Dictionary) -> Dictionary:
	var names: Array[String] = []
	for entry in effect.get("units", []):
		if not entry is Dictionary:
			continue
		var unit_key := String(entry.get("key", ""))
		if not DataRegistry.units.has(unit_key):
			continue
		names.append("%s ×%d" % [String(DataRegistry.units[unit_key].name_cn), int(entry.get("count", 0))])
	spawn_reinforcements(effect.get("units", []))
	return _ally_line("援军", "、".join(names) + " 已从主堡出发")


## 补给：直接给友军加金加木，战报里记前后和差值
func _give_supply(effect: Dictionary) -> Array:
	var ally: PlayerState = game.ally_player()
	var before_gold: int = ally.gold
	var before_lumber: int = ally.lumber
	var gold := int(effect.get("gold", 0))
	var lumber := int(effect.get("lumber", 0))
	if gold > 0:
		ally.add_gold_flat(gold)
	if lumber > 0:
		ally.add_lumber_flat(lumber)
	return [
		{"audience": "ally", "label": "金", "before": float(before_gold), "after": float(ally.gold),
			"delta": float(ally.gold - before_gold), "unit": ""},
		{"audience": "ally", "label": "木", "before": float(before_lumber), "after": float(ally.lumber),
			"delta": float(ally.lumber - before_lumber), "unit": ""},
	]


## 蓝图卡的攒钱付清了：删掉预约记录，请 ally_blueprints 开工
func _paid_building(key: String) -> void:
	_funding_ids.erase(key)
	_start_building(key)


## 把蓝图建筑的开工请求发给 ally_blueprints（V3-08 起它只管建筑，不管抽签）
func _start_building(key: String) -> void:
	if game != null and is_instance_valid(game.blueprints):
		game.blueprints.request_build(key)


## 友军主基地：优先用势力 AI 的；没有 AI 时退回关卡场景的 side("ally").hall。
## 找不到返回 null（调用方各自兜底）
func _ally_hall() -> Node:
	if ally_ai != null and is_instance_valid(ally_ai) and is_instance_valid(ally_ai.hall) and not ally_ai.hall.dead:
		return ally_ai.hall
	if game != null and game.has_method("side"):
		var hall = game.side("ally").get("hall")
		return hall if is_instance_valid(hall) else null
	return null


## 集结点：有势力 AI 用它的；没有就从主基地往右一点（测试兜底）
func _rally_point() -> Vector2:
	if ally_ai != null and is_instance_valid(ally_ai):
		return ally_ai.rally_point
	var hall := _ally_hall()
	return hall.center() + Vector2(160.0, 0.0) if is_instance_valid(hall) else Vector2.ZERO


## 出兵点的起点：主基地朝集结点那一侧的门口
func _spawn_line(hall: Node, rally: Vector2) -> Vector2:
	if hall == null or not is_instance_valid(hall):
		return Vector2.ZERO
	return hall.exit_point_toward(rally)


func _ally_line(label: String, text: String) -> Dictionary:
	return {"audience": "ally", "label": label, "text": text}


## 拿到一张卡的战报（总览 3.4：来源 ID 用 tech:<科技 key>）。
## 第一行按生效方式：援军、补给"不花钱，立刻生效"；投资型还没付钱时"等队友攒钱"，
## 没走攒钱（钱是 0 或测试里没有势力 AI）写花费。后面是这次真实发生的效果行。
## 实验室指定买的（paid_by_player > 0）在最前面加两行：玩家金币的前后和差值、
## "你花了 N 金指定买这张"（V3-13）
func _emit_taken(tech: Dictionary, effect_lines: Array, paid_by_player: int = 0) -> void:
	var key := String(tech["key"])
	var first := cost_text(key)
	if _need_funding(tech) and paid_by_player <= 0:
		# 清营三选一写的还是"等队友攒钱"；实验室买的（paid_by_player > 0）要写实际花费，
		# 玩家要看得见"我花了钱，队友还要出建造费"（V3-13）
		first = "等队友攒钱"
	var lines: Array = [_ally_line("花费", first)]
	if paid_by_player > 0:
		var after: int = game.wallet.gold if game.wallet != null and is_instance_valid(game.wallet) else 0
		lines.push_front({"audience": "hero", "label": "花费", "text": "你花了 %d 金指定买这张" % paid_by_player})
		lines.push_front({"audience": "hero", "label": "金币", "before": float(after + paid_by_player),
			"after": float(after), "delta": float(-paid_by_player), "unit": ""})
	lines.append_array(effect_lines)
	_publish(key, "队友升级：%s" % String(tech.get("name_cn", key)), lines)


func _publish(key: String, title: String, lines: Array) -> void:
	var pos := Vector2.ZERO
	var hall := _ally_hall()
	if is_instance_valid(hall):
		pos = hall.center()
	EventBus.battle_feedback.emit({"kind": "tech_taken", "title": title,
		"source_id": "tech:%s" % key, "world_pos": pos, "lines": lines, "focus_map": true})
