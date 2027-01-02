extends RefCounted
## 局内存档（V3-19B）：把一局的状态抄成能存成 JSON 的纯数据，读档时重开一局照着放回去。
## 文件：user://war3_like_level_<关卡 key>.json，和功勋存档 war3_like_save.json 分开。
## 引用一律写稳定的东西：单位用出生号，建筑和资源点用占地格子，营地用 camp_instance_id；
## 时间一律写"还剩多少秒"，放回去时再加上当时的时钟（这里按 GameClock.now）。
## 第 1 小块：文件的读写和校验，加上清单上面一半（本局、势力、资源、营地、建筑、单位、英雄）。
## 钱包、技能卡、队友科技、队友建筑、分矿、掉落、补给、商店、主场景计数、两个势力 AI、
## 两个军队大脑、波次导演在后面的小块里接着加（capture/apply 里留了口子）。

const VERSION_KEY := "save.version"        # 在 data/constants.json 里，默认 1
const DIR_DEFAULT := "user://"
const FILE_PREFIX := "war3_like_level_"

static var dir: String = DIR_DEFAULT       # 测试指到别的目录，不碰玩家的真存档


# ---------------------------------------------------------------------------
# 文件这一半（都是静态的）
# ---------------------------------------------------------------------------

static func _path(level_key: String) -> String:
	return dir.path_join(FILE_PREFIX + level_key + ".json")


static func _version() -> int:
	return int(DataRegistry.const_value(VERSION_KEY, 1))


static func has_file(level_key: String) -> bool:
	return FileAccess.file_exists(_path(level_key))


## 给选关画面用：{"exists": bool, "time": float, "kind": String, "reason": String}。
## time 是存档那一刻的游戏时间（选关画面把它写成几分几秒）；读不了的时候 exists 是 false，reason 写原因
static func summary(level_key: String) -> Dictionary:
	var result := {"exists": false, "present": has_file(level_key), "time": -1.0, "kind": "", "reason": ""}
	if not has_file(level_key):
		result["reason"] = "没有存档"
		return result
	var data := read(level_key)
	if not bool(data["ok"]):
		result["reason"] = String(data["reason"])
		return result
	result["exists"] = true
	result["time"] = float(data["state"].get("time", -1.0))
	result["kind"] = String(data["kind"])
	return result


## 读一个档。文件不在、不是合法的 JSON、version 对不上、关卡对不上、state 里有数据表
## 不认识的 key：ok 是 false，reason 写原因
static func read(level_key: String) -> Dictionary:
	var result := {"ok": false, "reason": "", "kind": "", "wave_id": "", "saved_wall_time": "", "state": {}}
	var path := _path(level_key)
	if not FileAccess.file_exists(path):
		result["reason"] = "没有存档文件"
		return result
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK or not (json.data is Dictionary):
		result["reason"] = "文件不是合法的 JSON"
		return result
	var data: Dictionary = json.data
	var version := int(data.get("version", -1))
	if version != _version():
		result["reason"] = "存档版本不符（档 %d，游戏 %d）" % [version, _version()]
		return result
	var saved_key := String(data.get("level_key", ""))
	if saved_key != level_key:
		result["reason"] = "存档是关卡 %s 的，不是 %s 的" % [saved_key, level_key]
		return result
	var state: Dictionary = data.get("state", {})
	if not (state is Dictionary):
		result["reason"] = "state 不是字典"
		return result
	var unknown := unknown_keys(state)
	if not unknown.is_empty():
		result["reason"] = "数据表里没有这些 key：%s" % "、".join(unknown)
		return result
	var shop_problem := _mercenary_state_problem(level_key, state)
	if shop_problem != "":
		result["reason"] = shop_problem
		return result
	result["ok"] = true
	result["kind"] = String(data.get("kind", ""))
	result["wave_id"] = String(data.get("wave_id", ""))
	result["saved_wall_time"] = String(data.get("saved_wall_time", ""))
	result["state"] = state
	return result


## 写一个档：先写临时文件再改名，写一半断电不留坏文件。写成功返回 true
static func write(level_key: String, state: Dictionary, kind: String, wave_id: String = "") -> bool:
	var payload := {
		"version": _version(),
		"level_key": level_key,
		"kind": kind,
		"wave_id": wave_id,
		"saved_wall_time": Time.get_datetime_string_from_system(false),
		"state": state,
	}
	var path := _path(level_key)
	var tmp := path + ".tmp"
	# 目录不在就先建（dir 被指到别处的时候，比如测试用的子目录）
	if not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)
	var file := FileAccess.open(tmp, FileAccess.WRITE)
	if file == null:
		push_warning("level_save: 存档写不进去（%s）" % path)
		return false
	file.store_string(JSON.stringify(payload))
	file.close()
	if DirAccess.rename_absolute(tmp, path) != OK:
		DirAccess.remove_absolute(tmp)
		return false
	return true


static func erase(level_key: String) -> void:
	var path := _path(level_key)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


## 校验：state 里出现的单位、建筑、物品（英雄装备和地上的装备）、技能卡、队友科技、
## 英雄的 key 现在还在不在数据表里。返回不认识的（前缀标着是哪一类）
static func unknown_keys(state: Dictionary) -> PackedStringArray:
	var unknown := PackedStringArray()
	for entry in state.get("units", []):
		var key := String(entry.get("key", "")) if entry is Dictionary else ""
		if key != "" and not DataRegistry.units.has(key):
			unknown.append("units:" + key)
	for entry in state.get("buildings", []):
		var key := String(entry.get("key", "")) if entry is Dictionary else ""
		if key != "" and not DataRegistry.buildings.has(key):
			unknown.append("buildings:" + key)
	var hero: Dictionary = state.get("hero", {}) if state.get("hero", {}) is Dictionary else {}
	if not hero.is_empty():
		var key := String(hero.get("key", ""))
		if key != "" and not DataRegistry.heroes.has(key):
			unknown.append("hero:" + key)
		for slot in hero.get("items", []):
			# 每格是 {"key", "count"}（V4-06）；老格式（一格格的 key 字符串）也能认出来
			var item := String(slot.get("key", "")) if slot is Dictionary else String(slot)
			if item != "" and not DataRegistry.equipment.has(item):
				unknown.append("items:" + item)
	var cards: Dictionary = state.get("cards", {}) if state.get("cards", {}) is Dictionary else {}
	for key in cards.get("owned", []):
		var card := String(key)
		if card != "" and not DataRegistry.skill_upgrades.has(card):
			unknown.append("cards:" + card)
	for entry in cards.get("pending", []):
		if not (entry is Dictionary):
			continue
		for key in entry.get("cards", []):
			var card := String(key)
			if card != "" and not DataRegistry.skill_upgrades.has(card):
				unknown.append("cards:" + card)
	var techs: Dictionary = state.get("techs", {}) if state.get("techs", {}) is Dictionary else {}
	for key in techs.get("owned", []):
		var tech := String(key)
		if tech != "" and not DataRegistry.ally_techs.has(tech):
			unknown.append("techs:" + tech)
	for entry in techs.get("pending", []):
		if not (entry is Dictionary):
			continue
		for key in entry.get("options", []):
			var tech := String(key)
			if tech != "" and not DataRegistry.ally_techs.has(tech):
				unknown.append("techs:" + tech)
	var loot: Dictionary = state.get("loot", {}) if state.get("loot", {}) is Dictionary else {}
	for entry in loot.get("items", []):
		var item := String(entry.get("key", "")) if entry is Dictionary else ""
		# 地上的也可能是升级书（V3-14）：书不进装备表，按 key 前缀认
		if item != "" and not DataRegistry.equipment.has(item) and not item.begins_with("book_"):
			unknown.append("loot:" + item)
	# 雇佣兵当前批的商品（V4-08）：必须在池子里
	var shops: Dictionary = state.get("shops", {}) if state.get("shops", {}) is Dictionary else {}
	var merc: Dictionary = shops.get("mercenary", {}) if shops.get("mercenary", {}) is Dictionary else {}
	for row in merc.get("rows", []):
		var offer_key := String(row.get("key", "")) if row is Dictionary else ""
		if offer_key != "" and not _merc_pool_keys().has(offer_key):
			unknown.append("shops:" + offer_key)
	return unknown


## 雇佣兵池子里的全部商品 key
static func _merc_pool_keys() -> Array:
	var keys: Array = []
	for entry in DataRegistry.get_shop("mercenary").get("pool", []):
		if entry is Dictionary:
			keys.append(String(entry.get("key", "")))
	return keys


## 读盘时的雇佣兵库存校验（V4-08）：用关卡地图和存档里的营地归属判断开没开门。
## 没有雇佣兵营地的地图、以及没开门时允许没有库存；已开门却缺批次、商品不存在或重复、
## 数量越界、剩余时间非法都明确报错，不给坏档默默补满
static func _mercenary_state_problem(level_key: String, state: Dictionary) -> String:
	var shop: Dictionary = DataRegistry.get_shop("mercenary")
	if shop.is_empty():
		return ""
	var merc_camp := false
	var merc_open := false
	var camps_state: Array = state.get("camps", []) if state.get("camps", []) is Array else []
	var level: Dictionary = DataRegistry.levels.get(level_key, {})
	for camp in level.get("camps", []):
		if not (camp is Dictionary):
			continue
		var def: Dictionary = DataRegistry.camps.get(String(camp.get("key", "")), {})
		if String(def.get("type", "")) != "mercenary":
			continue
		merc_camp = true
		var camp_id := String(camp.get("id", ""))
		for saved in camps_state:
			if saved is Dictionary and String(saved.get("id", "")) == camp_id \
					and bool(saved.get("captured", false)) and String(saved.get("by", "")) == "ally":
				merc_open = true
				break
	if not merc_camp:
		return ""
	var shops = state.get("shops", null)
	if not merc_open:
		if shops is Dictionary:
			var closed_merc = shops.get("mercenary", null)
			if closed_merc is Dictionary and closed_merc.has("batch"):
				return "雇佣兵营地还没开门，存档里却有库存"
		return ""
	if not (shops is Dictionary):
		return "雇佣兵营地已经开门，存档里却没有商店那一段"
	var merc = shops.get("mercenary", null)
	if not (merc is Dictionary):
		return "雇佣兵营地已经开门，存档里却缺少库存"
	return _mercenary_section_problem(merc, shop)


## 已开门的一份雇佣兵库存：批次、换批间隔、上限、两行商品和余量、剩余秒数
static func _mercenary_section_problem(merc: Dictionary, shop: Dictionary) -> String:
	var refresh := _int_value(merc.get("refresh_seconds", null))
	if refresh < 1:
		return "雇佣兵存档的换批间隔不对"
	var max_count := _int_value(merc.get("max_count", null))
	if max_count < 1:
		return "雇佣兵存档的每种最多几名不对"
	if not merc.has("batch"):
		return "雇佣兵存档缺少当前批次"
	var batch := _int_value(merc.get("batch", null))
	if batch < 1:
		return "雇佣兵存档的批次不对"
	var rows = merc.get("rows", null)
	if not (rows is Array):
		return "雇佣兵存档缺少当前批的商品"
	var kinds := maxi(int(shop.get("kinds_per_batch", 2)), 1)
	if rows.size() != kinds:
		return "雇佣兵存档当前批应有 %d 种商品，实际 %d 种" % [kinds, rows.size()]
	var pool := _merc_pool_keys()
	var seen := {}
	for row in rows:
		if not (row is Dictionary):
			return "雇佣兵存档的商品行格式不对"
		var offer_key := String(row.get("key", ""))
		if offer_key == "" or not pool.has(offer_key):
			return "雇佣兵存档里的商品不存在：%s" % offer_key
		if seen.has(offer_key):
			return "雇佣兵存档里的商品重复：%s" % offer_key
		seen[offer_key] = true
		var left := _int_value(row.get("left", null))
		if left < 0 or left > max_count:
			return "雇佣兵存档里 %s 的余量越界：%s" % [offer_key, str(row.get("left", null))]
	var remaining = merc.get("remaining", null)
	if not (remaining is int or remaining is float) or not is_finite(float(remaining)):
		return "雇佣兵存档的剩余时间不对"
	if float(remaining) < 0.0 or float(remaining) > float(refresh) + 0.01:
		return "雇佣兵存档的剩余时间越界：%s" % str(remaining)
	return ""


## JSON 里的整数读回来是浮点：取整数值，不是整数（含 null、字符串、小数）返回 -999999
static func _int_value(value) -> int:
	if value is int:
		return value
	if value is float and is_finite(value) and absf(value - roundf(value)) < 0.0001:
		return int(roundf(value))
	return -999999


# ---------------------------------------------------------------------------
# 抄和放（19B 4.3 的清单；放回去的顺序：势力 → 资源 → 营地 → 建筑 → 单位 → 英雄 → …）
# ---------------------------------------------------------------------------

## 把 state 攒齐。第 1 小块做了上半（本局、势力、资源、营地、建筑、单位、英雄），
## 第 2 小块加了中间一段（钱包、技能卡、队友科技、队友建筑、分矿、掉落、补给、商店、主场景计数）
func capture(game: Node) -> Dictionary:
	var state := {}
	# 本局：关卡、种子、英雄的 key、时钟、镜头中心。时钟和英雄在 main._ready 里就要用，
	# 所以 main 单独读这几项（搭完关卡立刻设时钟、按存档的 key 生成英雄）
	state["level_key"] = String(game.level.get("key", game.level_key))
	state["round_seed"] = int(game.round_seed)
	state["hero_key"] = String(game.hero.stats.key) if is_instance_valid(game.hero) else ""
	state["time"] = GameClock.now
	state["camera_center"] = _vec(game.camera.global_position)
	_capture_sides(game, state)
	_capture_resources(state)
	_capture_camps(game, state)
	_capture_buildings(game, state)
	_capture_units(game, state)
	_capture_hero(game, state)
	# 存档前把攒着的赏金、分成战报先发掉：这一局的收入都在账上了，读档以后不补发旧战报
	if is_instance_valid(game.wallet) and game.wallet.has_method("flush_pending_reports"):
		game.wallet.flush_pending_reports()
	state["wallet"] = game.wallet.snapshot() if is_instance_valid(game.wallet) else {}
	state["cards"] = game.skill_upgrades.snapshot() if is_instance_valid(game.skill_upgrades) else {}
	state["techs"] = game.ally_techs.snapshot() if is_instance_valid(game.ally_techs) else {}
	state["blueprints"] = game.blueprints.snapshot() if is_instance_valid(game.blueprints) else {}
	state["expansion"] = game.expansions.snapshot() if is_instance_valid(game.expansions) else {}
	state["loot"] = game.item_loot.snapshot() if is_instance_valid(game.item_loot) else {}
	state["sustain"] = game.sustain.snapshot() if is_instance_valid(game.sustain) else {}
	state["shops"] = game.shops.snapshot() if is_instance_valid(game.shops) else {}
	# 主场景自己的计数
	state["main"] = {"kills_by_hero": game._kills_by_hero, "wave_clear_owed": game._wave_clear_owed,
		"books_used": game._books_used, "blademasters_fallen": game._blademasters_fallen}
	# 存档点跟着档走（V3-19B）：玩家自己存的档里带上当时的存档点，读档以后主基地倒下还能回到那里。
	# 波前的档自己在 main._check_checkpoint() 里会把这一项擦掉（它自己就是存档点，不再往下套）
	var checkpoint = game.get("checkpoint_state")
	state["checkpoint_wave_id"] = String(game.get("checkpoint_wave_id"))
	state["checkpoint"] = (checkpoint as Dictionary).duplicate(true) if checkpoint is Dictionary else {}
	# 第 3 小块：电脑——两个势力 AI、两个军队大脑、波次导演（教学关的敌侧没有 AI 和大脑，跳过）
	var faction_ai := {}
	var army_brain := {}
	for side_name in ["ally", "enemy"]:
		var ai = game.side(side_name).get("ai")
		if is_instance_valid(ai) and ai.has_method("snapshot"):
			faction_ai[side_name] = ai.snapshot()
		var brain = game.side(side_name).get("army")
		if is_instance_valid(brain) and brain.has_method("snapshot"):
			army_brain[side_name] = brain.snapshot()
	state["faction_ai"] = faction_ai
	state["army_brain"] = army_brain
	var controller = game.enemy_wave_controller()
	state["waves"] = controller.save_state() if is_instance_valid(controller) \
		and controller.has_method("save_state") else {}
	return state


## 照着放回去。main._ready 在系统都建好以后调（hud.setup 之后）；
## 本局的时钟和英雄在 main._ready 里更早的时候已经按存档设好了
func apply(game: Node, state: Dictionary) -> void:
	_apply_sides(game, state)
	_apply_resources(game, state)
	_apply_camps(game, state)
	_apply_buildings(game, state)
	# 营地旗帜（V5-04）：这一步以前存的档里没有它，己方清掉的据点在这里补上
	World.ensure_camp_flags()
	_apply_units(game, state)
	_apply_hero(game, state)
	_recount_food(game)
	# 中间一段（顺序照规格 4.3 末尾：英雄之后、势力 AI 之前）
	_apply_wallet(game, state)
	_apply_cards(game, state)
	_apply_techs(game, state)
	_apply_blueprints(game, state)
	_apply_expansion(game, state)
	_apply_loot(game, state)
	_apply_sustain(game, state)
	_apply_shops(game, state)
	_apply_main(game, state)
	# 第 3 小块：电脑（顺序照规格 4.3 末尾：势力 AI → 军队大脑 → 波次导演 → 镜头）
	_apply_faction_ais(game, state)
	_apply_army_brains(game, state)
	_apply_waves(game, state)
	_apply_camera(game, state)


# ---------------------------------------------------------------------------
# 攒：势力
# ---------------------------------------------------------------------------

func _capture_sides(game: Node, state: Dictionary) -> void:
	var sides := {}
	for side_name in ["ally", "enemy"]:
		var p: PlayerState = game.side(side_name)["player"]
		var sources := {}
		for source_id in p.income_sources:
			sources[String(source_id)] = {"title": String(p.income_sources[source_id].get("title", "")),
				"addition": float(p.income_sources[source_id].get("addition", 0.0))}
		var rates := {}
		for key in p.training_rate_by_unit:
			rates[String(key)] = float(p.training_rate_by_unit[key])
		var side_data := {
			"gold": p.gold, "lumber": p.lumber, "tier": p.tier,
			"upgrades": {"attack": p.upgrade_level("attack"), "armor": p.upgrade_level("armor")},
			"income_mult": p.income_mult, "income_sources": sources,
			"ally_blueprint_training_rate": p.ally_blueprint_training_rate,
			"training_rate_by_unit": rates,
			"ally_blueprint_vs_building_mult": p.ally_blueprint_vs_building_mult,
		}
		# 这一侧的主基地（按占地记）：读档时搭关卡的原建筑被撤掉，main._bases 里的引用
		# 要换到放回来的新建筑上，不然胜负判定第一拍就会把它当"没了"判负
		var hall = game.side(side_name).get("hall")
		if is_instance_valid(hall):
			side_data["hall_cells"] = _cell_list(hall.cells)
		sides[side_name] = side_data
	state["sides"] = sides


# ---------------------------------------------------------------------------
# 攒：资源
# ---------------------------------------------------------------------------

func _capture_resources(state: Dictionary) -> void:
	var list := []
	for node in World.resource_nodes:
		if not is_instance_valid(node):
			continue
		list.append({"cells": _cell_list(node.cells), "kind": node.resource_kind(),
			"amount": node.amount_left})
	list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return _cell_key(a["cells"]) < _cell_key(b["cells"]))
	state["resources"] = list


# ---------------------------------------------------------------------------
# 攒：营地
# ---------------------------------------------------------------------------

func _capture_camps(game: Node, state: Dictionary) -> void:
	var list := []
	for camp in World.camps:
		if not is_instance_valid(camp):
			continue
		var by := "none"
		if camp.captured_by != null:
			by = _side_of_player(game, camp.captured_by)
		var guards := []
		for g in camp.guards:
			if not is_instance_valid(g) or g.dead:
				continue
			guards.append({"index": int(g.camp_guard_index), "key": String(g.stats.key),
				"hp": g.hp, "pos": _vec(g.global_position)})
		guards.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return int(a["index"]) < int(b["index"]))
		list.append({"id": String(camp.camp_instance_id), "captured": bool(camp.is_captured),
			"by": by, "guards": guards})
	list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return String(a["id"]) < String(b["id"]))
	state["camps"] = list


# ---------------------------------------------------------------------------
# 攒：建筑
# ---------------------------------------------------------------------------

func _capture_buildings(game: Node, state: Dictionary) -> void:
	var list := []
	for b in World.buildings:
		if not is_instance_valid(b) or b.dead:
			continue
		list.append({
			"side": _side_of_player(game, b.player), "key": b.stats.key, "cells": _cell_list(b.cells),
			"hp": b.hp, "progress": b.progress, "constructed": bool(b.is_constructed),
			"queue": Array(b.queue),
			"train_left": b._train_left if not b.queue.is_empty() else 0.0,
			"researching": b.researching, "research_target": int(b._research_target_level),
			"research_left": b._research_left if b.is_busy() else 0.0,
			"upgrading_to": b.upgrading_to, "rally": _vec(b.rally_point),
		})
	list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return _cell_key(a["cells"]) < _cell_key(b["cells"]))
	state["buildings"] = list


# ---------------------------------------------------------------------------
# 攒：单位（不含英雄、召唤物和营地守卫）
# ---------------------------------------------------------------------------

func _capture_units(game: Node, state: Dictionary) -> void:
	var list := []
	for u in World.units:
		if not is_instance_valid(u) or u.dead or u.stats == null:
			continue
		# 英雄单独一行；召唤物不存；营地守卫跟着营地那一行走
		if u.stats.kind in ["hero", "summon"]:
			continue
		if u.camp_guard != null and is_instance_valid(u.camp_guard):
			continue
		list.append({
			"side": _side_of_player(game, u.player), "key": String(u.stats.key),
			"index": int(u.spawn_index), "pos": _vec(u.global_position),
			"hp": u.hp, "mana": u.mana, "scripted": bool(u.scripted),
		})
	list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["index"]) < int(b["index"]))
	state["units"] = list


# ---------------------------------------------------------------------------
# 攒：英雄
# ---------------------------------------------------------------------------

func _capture_hero(game: Node, state: Dictionary) -> void:
	var hero = game.hero
	if hero == null or not is_instance_valid(hero):
		return
	var levels := []
	var cooldowns := []
	for s in hero.skills:
		levels.append(int(s.level))
		cooldowns.append(float(s.cooldown_left))
	# 物品栏 6 格都存：这一格的 key 和数量（V4-06 起药水叠格），装备格是 1、空格是 {"key": "", "count": 0}
	var items: Array = []
	for i in hero.items.slots.size():
		if String(hero.items.slots[i]) == "":
			items.append({"key": "", "count": 0})
		else:
			items.append({"key": String(hero.items.slots[i]), "count": maxi(int(hero.items.counts[i]), 1)})
	state["hero"] = {
		"key": String(hero.stats.key), "pos": _vec(hero.global_position),
		"hp": hero.hp, "mana": hero.mana, "dead": bool(hero.dead),
		"level": hero.level, "xp": hero.xp, "skill_points": hero.skill_points,
		"strength": hero.strength, "agility": hero.agility, "intelligence": hero.intelligence,
		# 三围的组成（升级长出来的 / 额外加的）：调数值页面重算三围的时候靠它们，不存就会丢加成
		"growth": {"str": float(hero._growth["str"]), "agi": float(hero._growth["agi"]), "int": float(hero._growth["int"])},
		"bonus": {"str": float(hero._bonus["str"]), "agi": float(hero._bonus["agi"]), "int": float(hero._bonus["int"])},
		"respawn_bonus_seconds": hero.respawn_bonus_seconds,
		"skill_levels": levels, "cooldowns": cooldowns,
		"items": items,
	}


# ---------------------------------------------------------------------------
# 放：势力（人口不直接放：建筑和单位放回去的时候各自加回来，放完要和存档一样）
# ---------------------------------------------------------------------------

func _apply_sides(game: Node, state: Dictionary) -> void:
	var sides: Dictionary = state.get("sides", {})
	for side_name in ["ally", "enemy"]:
		var saved: Dictionary = sides.get(side_name, {})
		if saved.is_empty():
			continue
		var p: PlayerState = game.side(side_name)["player"]
		p.gold = int(saved.get("gold", 0))
		p.lumber = int(saved.get("lumber", 0))
		p.tier = int(saved.get("tier", 1))
		p.upgrades = {}
		var ups: Dictionary = saved.get("upgrades", {})
		for key in ups:
			p.upgrades[String(key)] = int(ups[key])
		p.income_mult = float(saved.get("income_mult", 1.0))
		p.income_sources = {}
		for source_id in saved.get("income_sources", {}):
			var src: Dictionary = saved["income_sources"][source_id]
			p.income_sources[String(source_id)] = {"title": String(src.get("title", "")),
				"addition": float(src.get("addition", 0.0))}
		p.ally_blueprint_training_rate = float(saved.get("ally_blueprint_training_rate", 1.0))
		p.training_rate_by_unit = {}
		for key in saved.get("training_rate_by_unit", {}):
			p.training_rate_by_unit[String(key)] = float(saved["training_rate_by_unit"][key])
		p.ally_blueprint_vs_building_mult = float(saved.get("ally_blueprint_vs_building_mult", 1.0))


## 人口不直接放：建筑和单位放回去的时候各自加回来。这里再按场上实有的重算一遍——
## 英雄在 main._ready 里比这更早生成（人口已经记上了），全靠加加减减容易漏
func _recount_food(game: Node) -> void:
	for side_name in ["ally", "enemy"]:
		var p: PlayerState = game.side(side_name)["player"]
		var used := 0
		for u in World.units:
			if is_instance_valid(u) and not u.dead and u.player == p and u.stats != null:
				used += u.stats.food
		var cap := 0
		for b in World.buildings:
			if is_instance_valid(b) and not b.dead and b.is_constructed and b.player == p:
				cap += b.stats.provides_food
		p.food_used = used
		p.food_cap = cap


# ---------------------------------------------------------------------------
# 放：资源
# ---------------------------------------------------------------------------

func _apply_resources(_game: Node, state: Dictionary) -> void:
	var by_cells := {}
	for saved in state.get("resources", []):
		by_cells[_cell_key(saved["cells"])] = saved
	for node in World.resource_nodes.duplicate():
		if not is_instance_valid(node):
			continue
		var saved: Dictionary = by_cells.get(_cell_key(_cell_list(node.cells)), {})
		match node.resource_kind():
			"lumber":
				if saved.is_empty():
					# 树已经被砍掉（存档里没有它）：撤掉搭关卡时生成的那棵，让出格子。
					# 不走 take()：那会发信号，这里悄悄摘掉
					PathGrid.set_rect_solid(node.cells, false)
					World.unregister_resource(node)
					node.free()
				else:
					node.amount_left = float(saved.get("amount", node.amount_left))
			"gold":
				var amount := float(saved.get("amount", node.amount_left))
				node.amount_left = amount
				if amount <= 0.0 and not node.depleted:
					node.depleted = true
					node.queue_redraw()
			# 岩石没有余量，不用动


# ---------------------------------------------------------------------------
# 放：营地
# ---------------------------------------------------------------------------

func _apply_camps(game: Node, state: Dictionary) -> void:
	for saved in state.get("camps", []):
		var camp = _camp_by_id(String(saved.get("id", "")))
		if camp == null:
			continue
		if bool(saved.get("captured", false)):
			# 清掉的营地：把还活着的守卫悄悄撤掉，再写上归属。清营的钱、经验、战报和
			# 队友三选一不在这里发——那些是钱包、队友科技（后面的小块）的事
			for g in camp.guards.duplicate():
				if is_instance_valid(g):
					_remove_unit_quietly(g)
			camp.guards.clear()
			camp.is_captured = true
			camp.captured_by = _player_of_side(game, String(saved.get("by", "none")))
			camp.queue_redraw()
		else:
			# 没清的营地：按最初那一批里的序号对号。守卫死掉几个以后 camp.guards 会缺号，
			# 不能按数组下标对；同一局同一个种子搭出来的守卫顺序是一样的
			var keep := {}
			for g in saved.get("guards", []):
				keep[int(g.get("index", -1))] = g
			for g in camp.guards.duplicate():
				if not is_instance_valid(g):
					continue
				var entry: Dictionary = keep.get(int(g.camp_guard_index), {})
				if entry.is_empty():
					_remove_unit_quietly(g)
					continue
				g.hp = float(entry.get("hp", g.max_hp()))
				g.global_position = _pos(entry.get("pos"))
				g.guard_pos = g.global_position
				g.overlay.queue_redraw()


# ---------------------------------------------------------------------------
# 放：建筑
# ---------------------------------------------------------------------------

func _apply_buildings(game: Node, state: Dictionary) -> void:
	# 先把搭关卡时生成的建筑全撤掉：不发"被拆"的信号、不进胜负判定。
	# 然后照存档重新生成（spawn_building 的 progress >= 1 时 _ready 里自己走完工那一步）
	for b in World.buildings.duplicate():
		if is_instance_valid(b):
			_remove_building_quietly(b)
	for saved in state.get("buildings", []):
		var player := _player_of_side(game, String(saved.get("side", "")))
		if player == null:
			continue
		var b = World.spawn_building(String(saved.get("key", "")), player,
			_saved_rect(saved.get("cells")), float(saved.get("progress", 1.0)))
		# 血量按存档放（建到一半的血、被打过的血都是存下来的数）
		b.hp = maxf(1.0, float(saved.get("hp", b.max_hp())))
		b.rally_point = _pos(saved.get("rally"))
		var queue: Array = saved.get("queue", [])
		b.queue.clear()
		for key in queue:
			b.queue.append(String(key))
		if not b.queue.is_empty():
			b._train_total = maxf(0.1, DataRegistry.get_unit(b.queue[0]).build_time)
			b._train_left = maxf(0.0, float(saved.get("train_left", b._train_total)))
		b.researching = String(saved.get("researching", ""))
		b._research_target_level = int(saved.get("research_target", 0))
		b.upgrading_to = String(saved.get("upgrading_to", ""))
		if b.is_busy():
			var info: Dictionary = {}
			if b.researching != "":
				info = DataRegistry.upgrade_level_info(b.researching, b._research_target_level)
			elif b.upgrading_to != "":
				info = {"time": DataRegistry.get_building(b.upgrading_to).build_time}
			b._research_total = maxf(0.1, float(info.get("time", 60.0)))
			b._research_left = maxf(0.0, float(saved.get("research_left", b._research_total)))
		b.overlay.queue_redraw()
	# main._bases 和补给系统手里的主基地引用换成放回来的新建筑：搭关卡时的原建筑已经撤掉了。
	# 胜负判定每半秒看这个引用还在不在，不换的话读档以后第一拍就会判负
	var sides_state: Dictionary = state.get("sides", {})
	for side_name in ["ally", "enemy"]:
		var saved_side: Dictionary = sides_state.get(side_name, {})
		if saved_side.has("hall_cells"):
			game.side(side_name)["hall"] = _building_at(_saved_rect(saved_side["hall_cells"]))
	if is_instance_valid(game.sustain) and is_instance_valid(game.side("ally")["hall"]):
		game.sustain.base = game.side("ally")["hall"]


# ---------------------------------------------------------------------------
# 放：单位（不含英雄：英雄在 main._ready 里已经按存档的 key 生成好了）
# ---------------------------------------------------------------------------

func _apply_units(game: Node, state: Dictionary) -> void:
	# 先把搭关卡时生成的单位全撤掉（不发"死亡"的信号）。营地守卫不撤：它们跟着营地那一
	# 行走（没清的营地留在原地，只把血量和位置改回存档里的）；波次导演的驻军、势力 AI
	# 手里的引用会变成空引用：它们自己都用 is_instance_valid 查过，下一小块把导演的账重新挂上
	for u in World.units.duplicate():
		if not is_instance_valid(u) or u.dead:
			continue
		if u.stats != null and u.stats.kind == "hero":
			continue
		if u.camp_guard != null and is_instance_valid(u.camp_guard):
			continue
		_remove_unit_quietly(u)
	# 放回单位要走平时出生的同一条路（World.spawn_unit）：队友科技的加成会自己套上
	var max_index := -1
	for saved in state.get("units", []):
		var player := _player_of_side(game, String(saved.get("side", "")))
		if player == null:
			continue
		var pos := _pos(saved.get("pos"))
		var u = World.spawn_unit(String(saved.get("key", "")), player, pos)
		# 存档里的位置原样放回去（spawn 时为了避开别的单位挪过的位置在这里改回来）
		u.global_position = pos
		u.guard_pos = pos
		u.move_dest = pos
		u.hp = float(saved.get("hp", u.max_hp()))
		u.mana = float(saved.get("mana", u.mana))
		u.scripted = bool(saved.get("scripted", false))
		var index := int(saved.get("index", -1))
		if index >= 0:
			u.spawn_index = index
			max_index = maxi(max_index, index)
		u.overlay.queue_redraw()
	# 出生号放完以后，next_unit_index 要比最大的大 1：后面新出生的单位接着往后发号
	if max_index >= 0:
		World.next_unit_index = maxi(World.next_unit_index, max_index + 1)


# ---------------------------------------------------------------------------
# 放：英雄（等级、经验、技能点、技能等级、物品先放，再放三围和血 / 蓝）
# ---------------------------------------------------------------------------

func _apply_hero(game: Node, state: Dictionary) -> void:
	var saved: Dictionary = state.get("hero", {})
	var hero = game.hero
	if saved.is_empty() or hero == null or not is_instance_valid(hero):
		return
	# 时间扭曲的窗口（V5-04）不存进存档：读档以后清零
	hero.link_warp_until = -1.0
	hero.level = int(saved.get("level", 1))
	hero.xp = float(saved.get("xp", 0.0))
	hero.skill_points = int(saved.get("skill_points", 0))
	# 技能等级直接写（不走 learn_skill：那会发信号，技能卡要重抽一遍就重了）
	var levels: Array = saved.get("skill_levels", [])
	for i in mini(levels.size(), hero.skills.size()):
		hero.skills[i].level = int(levels[i])
	var cooldowns: Array = saved.get("cooldowns", [])
	for i in mini(cooldowns.size(), hero.skills.size()):
		hero.skills[i].cooldown_left = float(cooldowns[i])
	# 物品栏放回去要重新生效一遍（装备的加成走 apply_all，同一个来源只登记一次）。
	# 每格是 {"key", "count"}（V4-06）；老格式（一格格的 key 字符串）当一件一件的装备处理，
	# 理论上版本不符在读档开头就被挡了，走不到这里，防御一下
	var slots: Array = saved.get("items", [])
	for i in mini(slots.size(), hero.items.slots.size()):
		var entry: Dictionary = slots[i] if slots[i] is Dictionary else {"key": String(slots[i]), "count": 1}
		var slot_key := String(entry.get("key", ""))
		hero.items.slots[i] = slot_key
		hero.items.counts[i] = maxi(int(entry.get("count", 0)), 1) if slot_key != "" else 0
	hero.items.apply_all()
	# 三围最后放：天赋 / 装备的加成在上面都已经生效完了，这里用存档里的总数盖回去
	hero.strength = float(saved.get("strength", hero.strength))
	hero.agility = float(saved.get("agility", hero.agility))
	hero.intelligence = float(saved.get("intelligence", hero.intelligence))
	var growth: Dictionary = saved.get("growth", {})
	hero._growth = {"str": float(growth.get("str", 0.0)), "agi": float(growth.get("agi", 0.0)),
		"int": float(growth.get("int", 0.0))}
	var bonus: Dictionary = saved.get("bonus", {})
	hero._bonus = {"str": float(bonus.get("str", 0.0)), "agi": float(bonus.get("agi", 0.0)),
		"int": float(bonus.get("int", 0.0))}
	hero.respawn_bonus_seconds = float(saved.get("respawn_bonus_seconds", 0.0))
	hero._refresh_bases()
	if bool(saved.get("dead", false)):
		# 英雄倒着时存的档（19B 规格定的简化）：读出来满血站在祭坛（没有祭坛就主基地），
		# 法力照复活的路数回一半。位置、血量、蓝不用存档里的
		hero.teleport_to(_respawn_point_for(hero))
		hero.hp = hero.max_hp()
		hero.mana = hero.max_mana() * 0.5
	else:
		hero.teleport_to(_pos(saved.get("pos")))
		hero.hp = float(saved.get("hp", hero.max_hp()))
		hero.mana = float(saved.get("mana", hero.mana))
	hero.overlay.queue_redraw()


## 英雄在哪复活（照 hero.gd 的 _respawn_point 同一个规矩）：己方祭坛，没有就主基地，
## 再没有就原地（main 刚把他生在出生点）
func _respawn_point_for(hero) -> Vector2:
	var hall = null
	for b in World.buildings_of(hero.player):
		if not b.is_constructed:
			continue
		if b.stats.is_altar:
			return b.approach_point(hero.global_position, 30.0)
		if hall == null and b.stats.is_main_hall:
			hall = b
	return hall.approach_point(hero.global_position, 30.0) if hall != null else hero.global_position


# ---------------------------------------------------------------------------
# 放：镜头
# ---------------------------------------------------------------------------

func _apply_camera(game: Node, state: Dictionary) -> void:
	game.camera.jump_to(_pos(state.get("camera_center")))


# ---------------------------------------------------------------------------
# 放：中间一段（钱包、技能卡、队友科技、队友建筑、分矿、掉落、补给、商店、主场景计数）。
# 每个系统自己的 snapshot()/restore() 管细节，这里只负责接上和兜底（系统不在就不放）
# ---------------------------------------------------------------------------

func _apply_wallet(game: Node, state: Dictionary) -> void:
	var saved: Dictionary = state.get("wallet", {})
	if saved.is_empty() or not (is_instance_valid(game.wallet) and game.wallet.has_method("restore")):
		return
	game.wallet.restore(saved)


func _apply_cards(game: Node, state: Dictionary) -> void:
	var saved: Dictionary = state.get("cards", {})
	if saved.is_empty() or not (is_instance_valid(game.skill_upgrades) and game.skill_upgrades.has_method("restore")):
		return
	game.skill_upgrades.restore(saved)


func _apply_techs(game: Node, state: Dictionary) -> void:
	var saved: Dictionary = state.get("techs", {})
	if saved.is_empty() or not (is_instance_valid(game.ally_techs) and game.ally_techs.has_method("restore")):
		return
	game.ally_techs.restore(saved)


func _apply_blueprints(game: Node, state: Dictionary) -> void:
	var saved: Dictionary = state.get("blueprints", {})
	if saved.is_empty() or not (is_instance_valid(game.blueprints) and game.blueprints.has_method("restore")):
		return
	game.blueprints.restore(saved)


func _apply_expansion(game: Node, state: Dictionary) -> void:
	var saved: Dictionary = state.get("expansion", {})
	if saved.is_empty() or not (is_instance_valid(game.expansions) and game.expansions.has_method("restore")):
		return
	game.expansions.restore(saved)


func _apply_loot(game: Node, state: Dictionary) -> void:
	var saved: Dictionary = state.get("loot", {})
	if saved.is_empty() or not (is_instance_valid(game.item_loot) and game.item_loot.has_method("restore")):
		return
	game.item_loot.restore(saved)


func _apply_sustain(game: Node, state: Dictionary) -> void:
	var saved: Dictionary = state.get("sustain", {})
	if saved.is_empty() or not (is_instance_valid(game.sustain) and game.sustain.has_method("restore")):
		return
	game.sustain.restore(saved)


func _apply_shops(game: Node, state: Dictionary) -> void:
	var saved: Dictionary = state.get("shops", {})
	if saved.is_empty() or not (is_instance_valid(game.shops) and game.shops.has_method("restore")):
		return
	game.shops.restore(saved)


## 主场景自己的计数：英雄击杀数、欠着的"守住大波"经验、用过的升级书数、倒下的剑圣数
func _apply_main(game: Node, state: Dictionary) -> void:
	var saved: Dictionary = state.get("main", {})
	if saved.is_empty():
		return
	game._kills_by_hero = int(saved.get("kills_by_hero", 0))
	game._wave_clear_owed = int(saved.get("wave_clear_owed", 0))
	game._books_used = int(saved.get("books_used", 0))
	game._blademasters_fallen = int(saved.get("blademasters_fallen", 0))


# ---------------------------------------------------------------------------
# 放：电脑（势力 AI、军队大脑、波次导演）
# ---------------------------------------------------------------------------

func _apply_faction_ais(game: Node, state: Dictionary) -> void:
	var saved: Dictionary = state.get("faction_ai", {})
	for side_name in ["ally", "enemy"]:
		var ai = game.side(side_name).get("ai")
		if is_instance_valid(ai) and saved.has(side_name) and ai.has_method("restore"):
			ai.restore(saved[side_name])


func _apply_army_brains(game: Node, state: Dictionary) -> void:
	var saved: Dictionary = state.get("army_brain", {})
	for side_name in ["ally", "enemy"]:
		var brain = game.side(side_name).get("army")
		if is_instance_valid(brain) and saved.has(side_name) and brain.has_method("restore"):
			brain.restore(saved[side_name])


func _apply_waves(game: Node, state: Dictionary) -> void:
	var saved: Dictionary = state.get("waves", {})
	var controller = game.enemy_wave_controller()
	if saved.is_empty() or not is_instance_valid(controller) or not controller.has_method("restore"):
		return
	controller.restore(saved)


# ---------------------------------------------------------------------------
# 悄悄撤掉：不触发"死亡 / 被拆"那一串（信号、清营、胜负、战报、功勋都不动）
# ---------------------------------------------------------------------------

## 撤一个单位：先从营地的守卫名单里摘掉（清营是靠守卫的死亡信号判定的，摘掉就进不去），
## 再从世界的登记表里注销（人口在注销时自动扣回），最后释放节点
func _remove_unit_quietly(u: Node) -> void:
	if u.camp_guard != null and is_instance_valid(u.camp_guard):
		u.camp_guard.guards.erase(u)
	World.unregister_unit(u)
	u.free()


## 撤一栋建筑：让出格子、从登记表里注销（人口在注销时自动扣回），不 destroyed、不 building_died
func _remove_building_quietly(b: Node) -> void:
	b.release_cells()   # 标记建筑（营地旗帜）不占格子，release_cells() 自己知道不让
	World.unregister_building(b)
	b.free()


# ---------------------------------------------------------------------------
# 小工具
# ---------------------------------------------------------------------------

func _camp_by_id(instance_id: String) -> Node:
	for camp in World.camps:
		if is_instance_valid(camp) and String(camp.camp_instance_id) == instance_id:
			return camp
	return null


## 按占地格子找建筑（同一局没有两栋建筑占同一块地）
func _building_at(cells: Rect2i) -> Node:
	for b in World.buildings:
		if is_instance_valid(b) and not b.dead and b.cells == cells:
			return b
	return null


func _side_of_player(game: Node, player: PlayerState) -> String:
	for side_name in ["ally", "enemy"]:
		if game.side(side_name)["player"] == player:
			return side_name
	return "other"


func _player_of_side(game: Node, side_name: String) -> PlayerState:
	match side_name:
		"ally":
			return game.side("ally")["player"]
		"enemy":
			return game.side("enemy")["player"]
	return null


static func _cell_list(cells: Rect2i) -> Array:
	return [cells.position.x, cells.position.y, cells.size.x, cells.size.y]


## 占地格子的排序键："x,y,w,h"；字典的键和排序都用它
static func _cell_key(cells: Array) -> String:
	return "%d,%d,%d,%d" % [int(cells[0]), int(cells[1]), int(cells[2]), int(cells[3])]


static func _saved_rect(cells) -> Rect2i:
	return Rect2i(int(cells[0]), int(cells[1]), int(cells[2]), int(cells[3]))


static func _vec(v: Vector2) -> Array:
	return [v.x, v.y]


static func _pos(v) -> Vector2:
	return Vector2(float(v[0]), float(v[1]))
