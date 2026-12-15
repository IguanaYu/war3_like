extends Node
## 队友建筑的预留工地与建筑收益（V3-08 起只管这一件事：把蓝图建筑建出来、管它们的效果）。
## 抽签、待选、确认都归 ally_techs（队友科技）管；队友付清钱以后调 request_build() 请我们建。

signal state_changed

const ARMORY := "armory"
const HERO_WORKSHOP := "hero_workshop"
const RECRUITING_POST := "recruiting_post"
const FIELD_INFIRMARY := "field_infirmary"
const SIEGE_WORKSHOP := "siege_workshop"
const KOBOLD := "kobold_barracks"
const ARMORY_SOURCE := "blueprint_armory"
const CHARM_SOURCE := "blueprint_wayfarer_charm"
const INVALID_SLOT := Rect2i(-1, -1, 0, 0)

var game: Node
var ally_ai: Node
var slot_rects: Array = []

var _buildings: Dictionary = {}
var _destroyed: Dictionary = {}       # 建好又被拆的蓝图 key（status_of 的"已被摧毁"用）
var _charm_granted := false
var _next_worker_check := 0.0
var _kobolds: Array[Node] = []
var _kobold_next_spawn_at := INF


func configure(game_node: Node, ally_ai_node: Node, sites: Array) -> void:
	game = game_node
	ally_ai = ally_ai_node
	slot_rects = sites.duplicate()
	World.unit_spawned.connect(_on_unit_spawned)
	if is_instance_valid(ally_ai):
		ally_ai.set_blueprint_reserved_sites(slot_rects)


func finish_match() -> void:
	set_physics_process(false)
	state_changed.emit()


## 存档（V3-19B）：每张蓝图的阶段、地块、建筑（按占地格子记，读档照格子找回来）、
## 建好又被拆的记录、护符发过没有、狗头人援军在场的是哪几个（出生号）、下一批还剩几秒。
## 工地的建造者名单、狗头人的计时器不存
func snapshot() -> Dictionary:
	var entries := []
	for id in _buildings:
		var entry: Dictionary = _buildings[id]
		var data := {"id": String(id), "phase": String(entry["phase"]), "slot": _rect_list(entry["slot"])}
		var building = entry.get("building")
		if is_instance_valid(building):
			data["cells"] = _rect_list(building.cells)
		entries.append(data)
	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return String(a["id"]) < String(b["id"]))
	var destroyed := []
	for id in _destroyed:
		destroyed.append(String(id))
	destroyed.sort()
	var kobold_indices := []
	for unit in _kobolds:
		if is_instance_valid(unit) and not unit.dead:
			kobold_indices.append(int(unit.spawn_index))
	kobold_indices.sort()
	var kobold_next_in := -1.0
	if _kobold_next_spawn_at < INF:
		kobold_next_in = maxf(0.0, _kobold_next_spawn_at - GameClock.now)
	return {"entries": entries, "destroyed": destroyed, "charm_granted": bool(_charm_granted),
		"kobold_indices": kobold_indices, "kobold_next_in": kobold_next_in}


## 读档照着放回去。保留的工地照规格再告诉一遍势力 AI（configure 里已经设过，幂等）。
## 完工效果只补两类：军械工坊给现役单位再加一遍（同一来源覆盖），英雄工坊的护符再加一遍
## （不回血：血量就是存档里的数）；募兵所、攻城器械所的数在势力那一行里了，不补；
## 狗头人营房头一批援军是单位、照单位那一行回来了，这里只把在场的接上、下一批的时间接上
func restore(data: Dictionary) -> void:
	if data.is_empty() or game == null:
		return
	_buildings = {}
	_destroyed = {}
	for id in data.get("destroyed", []):
		_destroyed[String(id)] = true
	for entry in data.get("entries", []):
		var id := String(entry.get("id", ""))
		var phase := String(entry.get("phase", ""))
		var record := {"phase": phase, "slot": _saved_rect(entry.get("slot")), "building": null}
		if phase == "BUILDING" or phase == "ACTIVE":
			record["building"] = _building_at(_saved_rect(entry.get("cells")))
		_buildings[id] = record
	_charm_granted = bool(data.get("charm_granted", false))
	_kobolds = []
	for index in data.get("kobold_indices", []):
		var unit = World.unit_by_index(int(index))
		if unit != null:
			_kobolds.append(unit)
	var kobold_next_in := float(data.get("kobold_next_in", -1.0))
	_kobold_next_spawn_at = INF if kobold_next_in < 0.0 else GameClock.now + kobold_next_in
	if is_instance_valid(ally_ai) and ally_ai.has_method("set_blueprint_reserved_sites"):
		ally_ai.set_blueprint_reserved_sites(slot_rects)
	if _has_active(ARMORY):
		for unit in World.alive_units_of(game.ally_player()):
			_apply_armory(unit)
	if _charm_granted and is_instance_valid(game.hero):
		game.hero.modifiers.add_modifier(CHARM_SOURCE, "max_hp", float(_effect(HERO_WORKSHOP)["hp_flat"]))


## 按占地格子找建筑（同一局没有两栋建筑占同一块地）
func _building_at(cells: Rect2i) -> Node:
	for b in World.buildings:
		if is_instance_valid(b) and not b.dead and b.cells == cells:
			return b
	return null


func _rect_list(cells: Rect2i) -> Array:
	return [cells.position.x, cells.position.y, cells.size.x, cells.size.y]


func _saved_rect(cells) -> Rect2i:
	return Rect2i(int(cells[0]), int(cells[1]), int(cells[2]), int(cells[3]))


func _is_running() -> bool:
	return is_instance_valid(game) and not game.is_queued_for_deletion() and not game.ended


## 请友军建一座蓝图建筑（V3-08，队友科技付过钱以后调）。同一座只要一次。
## 返回 false = 已经有了（含在等工人 / 施工中）或 key 不认识
func request_build(blueprint_id: String) -> bool:
	if not _is_running() or _buildings.has(blueprint_id) or DataRegistry.get_blueprint(blueprint_id).is_empty():
		return false
	_buildings[blueprint_id] = {"phase": "WAITING_WORKER", "slot": _find_free_slot(), "building": null}
	state_changed.emit()
	return true


## 一张蓝图卡的阶段（V3-08 队友科技的状态行用）："WAITING_WORKER" / "BUILDING" / "ACTIVE" /
## "DESTROYED"；没建过返回 ""
func phase_of(blueprint_id: String) -> String:
	if _destroyed.has(blueprint_id):
		return "DESTROYED"
	var entry: Dictionary = _buildings.get(blueprint_id, {})
	return String(entry.get("phase", ""))


## 这张蓝图卡是不是在等空闲地块（预留地全被占着，等哪块空出来）
func waiting_for_slot(blueprint_id: String) -> bool:
	var entry: Dictionary = _buildings.get(blueprint_id, {})
	return String(entry.get("phase", "")) == "WAITING_WORKER" and entry.get("slot", INVALID_SLOT) == INVALID_SLOT


## 这张蓝图卡的施工进度（0 到 1）。没在施工返回 0
func build_progress(blueprint_id: String) -> float:
	var entry: Dictionary = _buildings.get(blueprint_id, {})
	if String(entry.get("phase", "")) == "BUILDING" and is_instance_valid(entry.get("building")):
		return float(entry["building"].progress)
	return 0.0


func _find_free_slot() -> Rect2i:
	for slot: Rect2i in slot_rects:
		if not PathGrid.is_rect_free(slot, 0):
			continue
		var occupied := false
		for entry: Dictionary in _buildings.values():
			var allocated: Rect2i = entry["slot"]
			if allocated.intersects(slot):
				occupied = true
				break
		if not occupied:
			return slot
	return INVALID_SLOT


func _physics_process(delta: float) -> void:
	if not _is_running():
		return
	if GameClock.now >= _next_worker_check:
		_next_worker_check = GameClock.now + 0.5
		_tick_waiting_workers()
	if GameClock.now >= _kobold_next_spawn_at and _has_active(KOBOLD):
		var building: Node = _buildings[KOBOLD]["building"]
		var lines := _spawn_kobold_batch(building)
		if not lines.is_empty():
			_publish("blueprint_reinforcements", "狗头人援军已加入", "blueprint:" + KOBOLD, building.center(), lines)
	if _has_active(FIELD_INFIRMARY):
		_tick_infirmary(delta)


func _tick_waiting_workers() -> void:
	if not is_instance_valid(ally_ai):
		return
	for id: String in _buildings.keys():
		var entry: Dictionary = _buildings[id]
		if entry["phase"] != "WAITING_WORKER":
			continue
		# 登记时找不到空闲地块的先再找一遍，找到了记下来（V3-08）
		if entry["slot"] == INVALID_SLOT:
			entry["slot"] = _find_free_slot()
			if entry["slot"] == INVALID_SLOT:
				continue
		var definition := DataRegistry.get_blueprint(id)
		var building: Node = ally_ai.try_start_blueprint_building(definition["building_key"], entry["slot"])
		if not is_instance_valid(building):
			continue
		entry["building"] = building
		entry["phase"] = "BUILDING"
		building.completed.connect(_on_building_completed.bind(id))
		building.destroyed.connect(_on_building_destroyed.bind(id))
		state_changed.emit()
		_publish("blueprint_started", "友军派工施工", "blueprint:" + id, building.center(), [_line("建筑", _name_of(id))])


func _on_building_completed(building: Node, id: String) -> void:
	if not _is_running():
		return
	var entry: Dictionary = _buildings.get(id, {})
	if entry.get("building") != building or entry.get("phase") != "BUILDING":
		return
	entry["phase"] = "ACTIVE"
	var lines: Array[Dictionary] = []
	match id:
		KOBOLD:
			lines = _spawn_kobold_batch(building)
		ARMORY:
			var affected := 0
			for unit in World.alive_units_of(game.ally_player()):
				if _apply_armory(unit):
					affected += 1
			lines.append(_line("现役部队", "%d 名单位受益，后续步兵、火枪手也生效" % affected))
		HERO_WORKSHOP:
			var hero = game.hero
			if not _charm_granted and is_instance_valid(hero):
				var effect := _effect(id)
				var before: float = hero.max_hp()
				hero.modifiers.add_modifier(CHARM_SOURCE, "max_hp", float(effect["hp_flat"]))
				if not hero.dead:
					hero.heal(hero.max_hp() - before)
				_charm_granted = true
				lines.append(_quantity("最大生命", before, hero.max_hp(), "", "hero"))
		RECRUITING_POST:
			game.ally_player().ally_blueprint_training_rate = float(_effect(id)["training_rate"])
		SIEGE_WORKSHOP:
			game.ally_player().ally_blueprint_vs_building_mult = float(_effect(id)["attack_vs_building_mult"])
	if lines.is_empty() or id == ARMORY:
		lines.append(_line("效果", preview_text(id)))
	state_changed.emit()
	_publish("blueprint_completed", "%s已完工" % _name_of(id), "blueprint:" + id, building.center(), lines)


## 按数据表里现在的数值重算（调数值页面改了三选一建筑的效果时由 main.gd 调）。
## 军械工坊、英雄工坊、募兵所、攻城器械所的效果是完工那一下加上的；同一个来源再加一次会覆盖旧值
## （StatSet 的规矩），所以对已经生效的几样照完工时的做法再加一遍。狗头人营房和战地医馆每次干活都重新读表，不用管
func refresh_from_data() -> void:
	if not _is_running():
		return
	if _has_active(ARMORY):
		for unit in World.alive_units_of(game.ally_player()):
			_apply_armory(unit)
	if _charm_granted and is_instance_valid(game.hero):
		var hero = game.hero
		var before: float = hero.max_hp()
		hero.modifiers.add_modifier(CHARM_SOURCE, "max_hp", float(_effect(HERO_WORKSHOP)["hp_flat"]))
		if not hero.dead:
			hero.heal(maxf(0.0, hero.max_hp() - before))
			hero.hp = minf(hero.hp, hero.max_hp())
	if _has_active(RECRUITING_POST):
		game.ally_player().ally_blueprint_training_rate = float(_effect(RECRUITING_POST)["training_rate"])
	if _has_active(SIEGE_WORKSHOP):
		game.ally_player().ally_blueprint_vs_building_mult = float(_effect(SIEGE_WORKSHOP)["attack_vs_building_mult"])


func _on_building_destroyed(building: Node, id: String) -> void:
	var entry: Dictionary = _buildings.get(id, {})
	if entry.get("building") != building:
		return
	_buildings.erase(id)
	_destroyed[id] = true
	if not _is_running():
		return
	var text := "施工未完成，已释放地块"
	if entry["phase"] == "ACTIVE":
		text = "建筑效果已停止"
		match id:
			KOBOLD:
				_kobold_next_spawn_at = INF
				text = "后续援军停止，已出场援军继续作战"
			ARMORY:
				for unit in World.alive_units_of(game.ally_player()):
					unit.modifiers.remove_source(ARMORY_SOURCE)
			HERO_WORKSHOP:
				text = "已发放的护符保留到本局结束"
			RECRUITING_POST:
				game.ally_player().ally_blueprint_training_rate = 1.0
			SIEGE_WORKSHOP:
				game.ally_player().ally_blueprint_vs_building_mult = 1.0
	state_changed.emit()
	_publish("blueprint_destroyed", "%s被毁" % _name_of(id), "blueprint:" + id, building.center(),
		[_line("状态", text)])


func _spawn_kobold_batch(building: Node) -> Array[Dictionary]:
	var effect := _effect(KOBOLD)
	_kobold_next_spawn_at = GameClock.now + float(effect["interval_seconds"])
	_kobolds = _kobolds.filter(func(unit) -> bool: return is_instance_valid(unit) and not unit.dead)
	var before := _kobolds.size()
	var count := mini(int(effect["batch_count"]), int(effect["max_alive"]) - before)
	if count <= 0 or not is_instance_valid(ally_ai):
		return []
	var rally: Vector2 = ally_ai.rally_point
	var from: Vector2 = building.exit_point_toward(rally)
	var perpendicular: Vector2 = (rally - building.center()).normalized().orthogonal()
	for i in count:
		var unit := World.spawn_unit(effect["unit_key"], game.ally_player(), from + perpendicular * (i * 32.0))
		if is_instance_valid(unit):
			unit.issue_move(rally)
			_kobolds.append(unit)
	if _kobolds.size() == before:
		return []
	return [_quantity("狗头人援军", before, _kobolds.size(), "名")]


func _on_unit_spawned(unit: Node) -> void:
	if _is_running() and _has_active(ARMORY) and unit.player == game.ally_player():
		_apply_armory(unit)


func _apply_armory(unit: Node) -> bool:
	var effect := _effect(ARMORY)
	if not DataRegistry.unit_matches(unit.stats.key, effect["units"]):
		return false
	unit.modifiers.add_modifier(ARMORY_SOURCE, "attack_damage", float(effect["attack_flat"]))
	unit.modifiers.add_modifier(ARMORY_SOURCE, "armor", float(effect["armor_flat"]))
	return true


func _tick_infirmary(delta: float) -> void:
	var effect := _effect(FIELD_INFIRMARY)
	for unit in World.alive_units_of(game.ally_player()):
		if not _infirmary_eligible(unit, effect):
			continue
		var cap: float = unit.max_hp() * float(effect["regen_ceiling"])
		var amount: float = minf(unit.max_hp() * float(effect["regen_per_second"]) * delta, cap - unit.hp)
		if amount > 0.0:
			unit.heal(amount)


func _infirmary_eligible(unit: Node, effect: Dictionary) -> bool:
	return unit.stats.kind == "unit" and unit.stats.can_fight \
		and GameClock.now - unit.last_combat_at >= float(effect["out_of_combat_seconds"])


func _has_active(id: String) -> bool:
	var entry: Dictionary = _buildings.get(id, {})
	var building = entry.get("building")
	return entry.get("phase") == "ACTIVE" and is_instance_valid(building) and not building.dead


func active_effects() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for id: String in _buildings:
		result.append(_building_detail(id, _buildings[id]))
	return result


func get_building_detail(building: Node) -> Dictionary:
	for id: String in _buildings:
		var entry: Dictionary = _buildings[id]
		if entry["building"] == building:
			return _building_detail(id, entry)
	return {}


func _building_detail(id: String, entry: Dictionary) -> Dictionary:
	var phase: String = entry["phase"]
	var building = entry["building"]
	var progress := 0.0
	var lines: Array[Dictionary] = []
	match phase:
		"WAITING_WORKER":
			var site: Rect2i = entry["slot"]
			var text := "等待空闲地块"
			if site != INVALID_SLOT:
				text = "等待工人到场" if PathGrid.is_rect_free(site, 0) else "等待施工地块清空"
			lines.append(_line("状态", text))
		"BUILDING":
			progress = building.progress
			var text := "施工 %d%%" % int(progress * 100.0)
			if building.builders.is_empty():
				text += " · 等待工人补位"
			lines.append(_line("状态", text))
		"ACTIVE":
			progress = 1.0
			lines.append(_line("效果", preview_text(id)))
	var detail := {"blueprint_id": id, "title": _name_of(id), "phase": phase, "progress": progress, "lines": lines}
	if phase == "ACTIVE" and id == KOBOLD:
		var live := 0
		for unit in _kobolds:
			if is_instance_valid(unit) and not unit.dead:
				live += 1
		var cap := int(_effect(id)["max_alive"])
		var remaining := maxf(0.0, _kobold_next_spawn_at - GameClock.now)
		detail["reinforcement_alive"] = live
		detail["reinforcement_cap"] = cap
		detail["reinforcement_remaining"] = remaining
		lines.append(_line("援军", "存活 %d/%d · 下一批 %s" % [live, cap, GameClock.format(ceilf(remaining))]))
	return detail


func get_unit_effects(unit: Node) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if not is_instance_valid(unit) or not is_instance_valid(game) or unit.player != game.ally_player():
		return result
	if unit == game.hero and _charm_granted:
		result.append({"audience": "hero", "label": _effect(HERO_WORKSHOP)["item_name_cn"],
			"text": "最大生命 +%.0f" % float(_effect(HERO_WORKSHOP)["hp_flat"]), "source_id": CHARM_SOURCE})
	if unit.stats.kind != "unit":
		return result
	if _has_active(ARMORY) and DataRegistry.unit_matches(unit.stats.key, _effect(ARMORY)["units"]):
		var effect := _effect(ARMORY)
		result.append({"audience": "ally", "label": _name_of(ARMORY), "source_id": ARMORY_SOURCE,
			"text": "攻击 +%.0f · 护甲 +%.0f" % [float(effect["attack_flat"]), float(effect["armor_flat"])]})
	if _has_active(SIEGE_WORKSHOP):
		result.append(_line(_name_of(SIEGE_WORKSHOP), preview_text(SIEGE_WORKSHOP)))
	if _has_active(FIELD_INFIRMARY) and unit.stats.can_fight:
		var effect := _effect(FIELD_INFIRMARY)
		var status := "恢复中" if _infirmary_eligible(unit, effect) and unit.hp < unit.max_hp() * float(effect["regen_ceiling"]) else "等待脱战或已达到恢复上限"
		result.append(_line(_name_of(FIELD_INFIRMARY), status))
	return result


func preview_text(id: String, compare_hero: bool = false) -> String:
	var effect := _effect(id)
	match id:
		KOBOLD:
			return "完工派出 %d 个援军，每 %.0f 秒再补 %d 个，最多同时 %d 个" % [
				int(effect["batch_count"]), float(effect["interval_seconds"]), int(effect["batch_count"]), int(effect["max_alive"])]
		ARMORY:
			return "友军步兵、火枪手 · 攻击 +%.0f · 护甲 +%.0f" % [float(effect["attack_flat"]), float(effect["armor_flat"])]
		HERO_WORKSHOP:
			var bonus := float(effect["hp_flat"])
			var value := "获得%s · 最大生命 +%.0f" % [effect["item_name_cn"], bonus]
			if compare_hero and is_instance_valid(game) and is_instance_valid(game.hero):
				value += "\n%.0f → %.0f" % [game.hero.max_hp(), game.hero.max_hp() + bonus]
			return value
		RECRUITING_POST:
			return "兵营和神秘圣地的战斗单位训练速度 +%.0f%%" % ((float(effect["training_rate"]) - 1.0) * 100.0)
		FIELD_INFIRMARY:
			return "普通友军脱战 %.0f 秒后每秒回 %.0f%% 最大生命，最多回到 %.0f%%" % [
				float(effect["out_of_combat_seconds"]), float(effect["regen_per_second"]) * 100.0, float(effect["regen_ceiling"]) * 100.0]
		SIEGE_WORKSHOP:
			return "友军战斗单位普攻建筑伤害 +%.0f%%" % ((float(effect["attack_vs_building_mult"]) - 1.0) * 100.0)
	return ""


func _effect(id: String) -> Dictionary:
	return DataRegistry.get_blueprint(id).get("effect", {})


func _name_of(id: String) -> String:
	return String(DataRegistry.get_blueprint(id).get("name_cn", id))


func _line(label: String, detail: String) -> Dictionary:
	return {"audience": "ally", "label": label, "text": detail}


func _quantity(label: String, before: float, after: float, unit: String, audience: String = "ally") -> Dictionary:
	return {"audience": audience, "label": label, "before": before, "after": after, "delta": after - before, "unit": unit}


func _publish(kind: String, title: String, source: String, location: Vector2, lines: Array[Dictionary]) -> void:
	EventBus.battle_feedback.emit({"kind": kind, "title": title, "source_id": source, "world_pos": location,
		"lines": lines, "focus_map": true})

