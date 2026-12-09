extends Node
## 关卡内的补给系统（V2-02）：英雄基地随身增益、普通友军基地恢复、野外补给领取与引导。
## 每局一个节点，挂在 Main 下，随关卡生灭。所有计时用 GameClock.now（暂停自动冻结）。
## 数据不写 SaveData；模拟没有 Main 的英雄时不创建本节点。

const Fx := preload("res://scripts/fx/fx.gd")

var game: Node = null               # 关卡场景（main.gd）
var hero: Node = null               # 受控英雄
var base: Node = null               # 友军主基地（升二本用同一对象的 center()）

var _finished := false

# 英雄基地随身增益
var _buff_started_at: float = -INF
var _buff_ready_at: float = 0.0     # 冷却到什么时候可再领
var _buff_applied_elapsed: float = 0.0
var _buff_max_hp: float = 0.0       # 领取时最大生命快照
var _buff_max_mana: float = 0.0
var _buff_hp_total: float = 0.0     # 这次恢复实际累计
var _buff_mana_total: float = 0.0
var _shown_hp: float = 0.0
var _shown_mana: float = 0.0

# 野外补给
var _field_count: int = 0
var _field_sources: Dictionary = {} # source_id -> {"name", "pos", "claimed"}
var _field_channeling: bool = false
var _field_cast_started_at: float = -INF
var _field_cast_start_pos := Vector2.ZERO
var _field_cast_combat_at: float = -INF

# 普通友军基地恢复
var _army_scan_timer: float = 0.0
var _army_eligible: Dictionary = {} # unit -> 首次符合的时间
var _float_timer: float = 0.0

var _cfg: Dictionary = {}


func setup(game_node: Node, hero_node: Node, base_node: Node) -> void:
	process_physics_priority = 10 # 先结算这一帧的攻击与伤害，再判断引导是否完成。
	game = game_node
	hero = hero_node
	base = base_node
	_cfg = DataRegistry.const_value("sustain", {})
	_finished = false
	_buff_ready_at = 0.0
	_buff_started_at = -INF
	_field_count = 0
	_field_sources = {}
	_field_channeling = false
	_army_eligible = {}
	EventBus.camp_captured.connect(_on_camp_captured)


func _exit_tree() -> void:
	if EventBus.camp_captured.is_connected(_on_camp_captured):
		EventBus.camp_captured.disconnect(_on_camp_captured)


## 关卡结束：停止继续回复、发补给或更新冷却，清掉本局全部标记
func finish_match() -> void:
	_finished = true
	_buff_started_at = -INF
	_buff_applied_elapsed = 0.0
	_field_channeling = false
	_field_count = 0
	_field_sources.clear()
	_army_eligible.clear()


## 存档（V3-19B）：野外补给的库存、每个补给点的状态、基地增益还要多久能再触发。
## 正在喝的那一下不存（读档以后就是没有）；基地增益恢复到一半的也不存（单位身上的
## 临时效果，规格定的不存），只把冷却接上。普通友军基地恢复的资格表每 0.25 秒重建，不存
func snapshot() -> Dictionary:
	var sources := {}
	for sid in _field_sources:
		var src: Dictionary = _field_sources[sid]
		var pos: Vector2 = src["pos"]
		sources[String(sid)] = {"name": String(src.get("name", "")), "pos": [pos.x, pos.y],
			"claimed": bool(src.get("claimed", false))}
	return {"field_count": _field_count, "sources": sources,
		"buff_ready_in": _buff_ready_at - GameClock.now}


## 读档照着放回去。引导中的那一下读档以后就是取消了（_field_channeling 保持 false）
func restore(data: Dictionary) -> void:
	if data.is_empty():
		return
	_field_count = int(data.get("field_count", 0))
	_field_sources = {}
	for sid in data.get("sources", {}):
		var src: Dictionary = data["sources"][sid]
		var pos: Array = src["pos"]
		_field_sources[String(sid)] = {"name": String(src.get("name", "")),
			"pos": Vector2(float(pos[0]), float(pos[1])), "claimed": bool(src.get("claimed", false))}
	_buff_ready_at = GameClock.now + float(data.get("buff_ready_in", 0.0))
	_field_channeling = false


## 天赋"自带补给"（gen_6 / mk_8，V3-15）：开局直接给英雄几份野外补给。
## 超过上限（field_stock_cap）的部分给不了，发一条说明
func add_field_supply(count: int) -> void:
	if count <= 0 or hero == null or not is_instance_valid(hero):
		return
	var cap := int(_cfg.get("field_stock_cap", 1))
	var before := _field_count
	_field_count = mini(_field_count + count, cap)
	if _field_count == before:
		EventBus.alert.emit("补给已带满（上限 %d 份）" % cap, hero.global_position)
		return
	EventBus.battle_feedback.emit({
		"kind": "field_supply_picked",
		"title": "自带野外补给",
		"source_id": "field:start",
		"world_pos": hero.global_position,
		"lines": [{"audience": "hero", "label": "野外补给", "before": float(before),
			"after": float(_field_count), "delta": float(_field_count - before), "unit": "份"}],
	})
	if _field_count < before + count:
		EventBus.alert.emit("补给已带满（上限 %d 份）" % cap, hero.global_position)


func _physics_process(delta: float) -> void:
	if _finished:
		return
	if hero == null or not is_instance_valid(hero) or hero.is_queued_for_deletion():
		return
	_tick_field_channel()
	_tick_hero_buff()
	_tick_field_pickup()
	_tick_army_restore(delta)


# ---------------------------------------------------------------------------
# 英雄基地随身增益
# ---------------------------------------------------------------------------

func _tick_hero_buff() -> void:
	var now := GameClock.now
	if hero.dead:
		# 阵亡清除持续增益，冷却延续到复活后
		_buff_started_at = -INF
		_buff_applied_elapsed = 0.0
		_buff_hp_total = 0.0
		_buff_mana_total = 0.0
		return
	var duration := float(_cfg.get("hero_duration", 30.0))
	if _buff_started_at > -INF:
		var elapsed := clampf(now - _buff_started_at, 0.0, duration)
		var step := maxf(0.0, elapsed - _buff_applied_elapsed)
		if step > 0.0:
			var hp_amt: float = _buff_max_hp * float(_cfg.get("hero_hp_ratio", 0.4)) / duration * step
			var mana_amt: float = _buff_max_mana * float(_cfg.get("hero_mana_ratio", 0.4)) / duration * step
			var hp_before: float = hero.hp
			hero.heal(hp_amt)
			_buff_hp_total += hero.hp - hp_before
			var mana_before: float = hero.mana
			hero.mana = minf(hero.max_mana(), hero.mana + mana_amt)
			_buff_mana_total += hero.mana - mana_before
			_buff_applied_elapsed = elapsed
		if elapsed >= _float_timer or elapsed >= duration:
			_show_buff_gain()
			_float_timer = elapsed + float(_cfg.get("float_text_interval", 3.0))
		if elapsed >= duration:
			_emit_supply_ended()
			_buff_started_at = -INF
			_buff_applied_elapsed = 0.0
			_buff_hp_total = 0.0
			_buff_mana_total = 0.0
		return
	# 未在恢复：满足条件才领
	if now < _buff_ready_at:
		return
	if not _hero_eligible_for_buff():
		return
	_buff_max_hp = hero.max_hp()
	_buff_max_mana = hero.max_mana()
	_buff_started_at = now
	_buff_ready_at = now + float(_cfg.get("hero_cooldown", 60.0))
	_buff_applied_elapsed = 0.0
	_buff_hp_total = 0.0
	_buff_mana_total = 0.0
	_shown_hp = 0.0
	_shown_mana = 0.0
	_float_timer = float(_cfg.get("float_text_interval", 3.0))
	Fx.ring(hero.global_position, 48.0, Fx.HEAL, 0.8)
	Audio.play("click")
	EventBus.battle_feedback.emit({
		"kind": "supply_started",
		"title": "领取基地补给",
		"source_id": "sustain:base",
		"world_pos": hero.global_position,
		"lines": [{"audience": "hero", "label": "基地补给", "text": "30 秒内持续恢复生命与法力"}],
	})


func _hero_eligible_for_buff() -> bool:
	var circle := get_base_supply_circle()
	if not circle["valid"]:
		return false
	if hero.global_position.distance_to(circle["center"]) > float(circle["radius"]):
		return false
	if hero.is_stunned():
		return false
	if GameClock.now - hero.last_combat_at < float(_cfg.get("hero_out_of_combat", 4.0)):
		return false
	var ratio := float(_cfg.get("hero_trigger_ratio", 0.8))
	var hp_low: bool = hero.hp <= hero.max_hp() * ratio
	var mana_low: bool = hero.max_mana() > 0.0 and hero.mana <= hero.max_mana() * ratio
	return hp_low or mana_low


func _emit_supply_ended() -> void:
	var lines: Array = []
	if absf(_buff_hp_total) > 0.0001:
		lines.append({"audience": "hero", "label": "恢复生命", "before": 0.0, "after": _buff_hp_total, "delta": _buff_hp_total, "unit": ""})
	if absf(_buff_mana_total) > 0.0001:
		lines.append({"audience": "hero", "label": "恢复法力", "before": 0.0, "after": _buff_mana_total, "delta": _buff_mana_total, "unit": ""})
	if lines.is_empty():
		lines.append({"audience": "hero", "label": "基地补给", "text": "本次未消耗生命或法力缺口"})
	EventBus.battle_feedback.emit({
		"kind": "supply_ended",
		"title": "基地补给结束",
		"source_id": "sustain:base",
		"world_pos": hero.global_position,
		"lines": lines,
	})


# ---------------------------------------------------------------------------
# 普通友军基地恢复
# ---------------------------------------------------------------------------

func _tick_army_restore(delta: float) -> void:
	_army_scan_timer -= delta
	if _army_scan_timer > 0.0:
		return
	_army_scan_timer = float(_cfg.get("army_scan_interval", 0.25))
	var circle := get_base_supply_circle()
	if not circle["valid"]:
		_army_eligible.clear()
		return
	var center: Vector2 = circle["center"]
	var radius: float = circle["radius"]
	var now := GameClock.now
	var ally_team: int = game.ally_player().team if game != null and is_instance_valid(game) else -1
	var current := {}
	for u in UnitGrid.query(center, radius):
		if not is_instance_valid(u) or u.dead or u.stats == null:
			continue
		if u.stats.kind != "unit" or u.player == null or u.player.team != ally_team:
			continue
		if u.global_position.distance_to(center) > radius:
			continue
		if now - u.last_combat_at < float(_cfg.get("army_out_of_combat", 6.0)):
			continue
		current[u] = true
	# 清掉已经离圈 / 再交战的资格
	for u in _army_eligible.keys():
		if not current.has(u):
			_army_eligible.erase(u)
	# 结算恢复
	for u in current:
		if not _army_eligible.has(u):
			_army_eligible[u] = now
			continue
		var max_hp: float = u.max_hp()
		var hp_ceiling: float = max_hp * float(_cfg.get("army_restore_ceiling", 0.8))
		if u.hp < hp_ceiling:
			u.heal(minf(hp_ceiling - u.hp, max_hp * float(_cfg.get("army_hp_per_second", 0.02)) * _army_scan_timer))
		if u.max_mana() > 0.0:
			var mana_ceiling: float = u.max_mana() * float(_cfg.get("army_restore_ceiling", 0.8))
			if u.mana < mana_ceiling:
				u.mana = minf(u.max_mana(), u.mana + minf(mana_ceiling - u.mana, u.max_mana() * float(_cfg.get("army_mana_per_second", 0.02)) * _army_scan_timer))


# ---------------------------------------------------------------------------
# 野外补给
# ---------------------------------------------------------------------------

func _on_camp_captured(camp) -> void:
	if _finished or game == null or not is_instance_valid(game):
		return
	if not is_instance_valid(camp) or camp.captured_by == null or camp.captured_by != game.ally_player():
		return
	var supply := int(camp.data.get("reward", {}).get("field_supply", 0))
	if supply <= 0:
		return
	var sid: String = camp.feedback_source_id()
	if _field_sources.has(sid):
		return
	_field_sources[sid] = {"name": camp.name_cn, "pos": camp.global_position, "claimed": false}
	_try_pickup_once()
	if not _field_sources[sid]["claimed"]:
		EventBus.battle_feedback.emit({
			"kind": "field_supply_waiting",
			"title": "有补给待领取",
			"source_id": "field:%s" % sid,
			"world_pos": camp.global_position,
			"lines": [{"audience": "hero", "label": "野外补给", "text": "%s仍有一份补给" % camp.name_cn}],
			"focus_map": true,
		})


func _tick_field_pickup() -> void:
	if _field_count >= int(_cfg.get("field_stock_cap", 1)):
		return
	if hero.dead:
		return
	_try_pickup_once()


## 尝试拾取一个满足条件的补给点。返回是否拾取到
func _try_pickup_once() -> bool:
	if not is_instance_valid(hero) or hero.dead or _field_count >= int(_cfg.get("field_stock_cap", 1)):
		return false
	var radius := float(_cfg.get("field_pickup_radius", 96.0))
	var best_id := ""
	var best_dist := INF
	for sid in _field_sources:
		var src: Dictionary = _field_sources[sid]
		if src.get("claimed", false):
			continue
		var d: float = hero.global_position.distance_to(src["pos"])
		if d <= radius and (d < best_dist or (d == best_dist and String(sid) < best_id)):
			best_dist = d
			best_id = sid
	if best_id == "":
		return false
	var src: Dictionary = _field_sources[best_id]
	src["claimed"] = true
	_field_count += 1
	Audio.play("click")
	EventBus.battle_feedback.emit({
		"kind": "field_supply_picked",
		"title": "拾取野外补给",
		"source_id": "field:%s" % best_id,
		"world_pos": src["pos"],
		"lines": [{"audience": "hero", "label": "野外补给", "before": float(_field_count - 1), "after": float(_field_count), "delta": 1.0, "unit": "份"}],
	})
	return true


## 请求使用野外补给。返回是否开始引导。失败时发一条具体原因
func request_use_field_supply() -> bool:
	if _finished or hero == null or not is_instance_valid(hero):
		return false
	if _field_channeling:
		return false
	if _field_count <= 0:
		EventBus.alert.emit("没有野外补给", hero.global_position)
		return false
	if hero.dead:
		EventBus.alert.emit("英雄已倒下", hero.global_position)
		return false
	if hero.is_stunned():
		EventBus.alert.emit("正在眩晕", hero.global_position)
		return false
	if hero.is_moving() or hero.is_attacking():
		EventBus.alert.emit("请停下再用", hero.global_position)
		return false
	if GameClock.now - hero.last_combat_at < float(_cfg.get("hero_out_of_combat", 4.0)):
		EventBus.alert.emit("脱战后可用", hero.global_position)
		return false
	var has_gap: bool = hero.hp < hero.max_hp() or (hero.max_mana() > 0.0 and hero.mana < hero.max_mana())
	if not has_gap:
		EventBus.alert.emit("生命和法力已满", hero.global_position)
		return false
	_field_channeling = true
	_field_cast_started_at = GameClock.now
	_field_cast_start_pos = hero.global_position
	_field_cast_combat_at = hero.last_combat_at
	EventBus.battle_feedback.emit({
		"kind": "supply_started",
		"title": "使用野外补给",
		"source_id": "field:use",
		"world_pos": hero.global_position,
		"lines": [{"audience": "hero", "label": "野外补给", "text": "正在引导"}],
	})
	return true


## 主动取消使用（保留库存）
func cancel_field_supply_use(reason: String = "操作已取消") -> void:
	if not _field_channeling:
		return
	_field_channeling = false
	_field_cast_started_at = -INF
	if is_instance_valid(hero) and not hero.dead:
		EventBus.alert.emit(reason, hero.global_position)


func _tick_field_channel() -> void:
	if not _field_channeling:
		return
	if hero.dead or hero.is_stunned():
		cancel_field_supply_use("野外补给因眩晕中断")
		return
	if hero.last_combat_at != _field_cast_combat_at:
		cancel_field_supply_use("进入战斗，野外补给已中断")
		return
	if hero.is_moving() or hero.is_attacking() \
			or hero.global_position.distance_to(_field_cast_start_pos) > float(_cfg.get("field_cancel_distance", 8.0)):
		cancel_field_supply_use()
		return
	var elapsed := GameClock.now - _field_cast_started_at
	if elapsed >= float(_cfg.get("field_cast_time", 2.0)):
		_complete_field_channel()


func _complete_field_channel() -> void:
	_field_channeling = false
	_field_count -= 1
	var hp_amt: float = hero.max_hp() * float(_cfg.get("field_hp_ratio", 0.25))
	var mana_amt: float = hero.max_mana() * float(_cfg.get("field_mana_ratio", 0.25))
	var hp_before: float = hero.hp
	hero.heal(hp_amt)
	var mana_before: float = hero.mana
	hero.mana = minf(hero.max_mana(), hero.mana + mana_amt)
	Audio.play("click")
	EventBus.battle_feedback.emit({
		"kind": "field_supply_used",
		"title": "野外补给生效",
		"source_id": "field:use",
		"world_pos": hero.global_position,
		"lines": [
			{"audience": "hero", "label": "生命", "before": hp_before, "after": hero.hp, "delta": hero.hp - hp_before, "unit": ""},
			{"audience": "hero", "label": "法力", "before": mana_before, "after": hero.mana, "delta": hero.mana - mana_before, "unit": ""},
		],
	})


# ---------------------------------------------------------------------------
# 飘字（每 3 秒合并一次英雄基地增益的实际回复）
# ---------------------------------------------------------------------------

func _show_buff_gain() -> void:
	var hp := roundi(_buff_hp_total) - roundi(_shown_hp)
	var mana := roundi(_buff_mana_total) - roundi(_shown_mana)
	var parts: Array[String] = []
	if hp > 0:
		parts.append("+%d 生命" % hp)
	if mana > 0:
		parts.append("+%d 法力" % mana)
	_shown_hp = _buff_hp_total
	_shown_mana = _buff_mana_total
	if not parts.is_empty():
		Fx.text(hero.global_position + Vector2(0.0, -hero.sprite_height() - 26.0), "  ".join(parts), Fx.HOLY)


# ---------------------------------------------------------------------------
# 状态查询（HUD 和测试用）
# ---------------------------------------------------------------------------

func get_hero_supply_state() -> Dictionary:
	if _finished:
		return {"base_state": "unavailable", "remaining": 0.0, "next_ready_in": 0.0, "in_range": false,
			"field_count": 0, "field_state": "empty", "field_remaining": 0.0, "field_reason": ""}
	var now := GameClock.now
	var circle := get_base_supply_circle()
	var in_range := false
	if circle["valid"] and hero != null and is_instance_valid(hero) and not hero.dead:
		in_range = hero.global_position.distance_to(circle["center"]) <= float(circle["radius"])
	var duration := float(_cfg.get("hero_duration", 30.0))
	var base_state := "unavailable"
	var remaining := 0.0
	var next_ready_in := maxf(0.0, _buff_ready_at - now)
	if _buff_started_at > -INF and is_instance_valid(hero) and not hero.dead:
		var elapsed := now - _buff_started_at
		if elapsed < duration:
			base_state = "restoring"
			remaining = duration - elapsed
	elif now < _buff_ready_at:
		base_state = "cooldown"
	elif circle["valid"]:
		base_state = "ready"
	var field_state := "empty"
	var field_remaining := 0.0
	var field_reason := ""
	if _field_channeling:
		field_state = "channeling"
		field_remaining = float(_cfg.get("field_cast_time", 2.0)) - (now - _field_cast_started_at)
	elif _field_count > 0:
		field_state = "ready"
		field_reason = _field_blocked_reason()
		if field_reason != "":
			field_state = "blocked"
	return {
		"base_state": base_state, "remaining": remaining, "next_ready_in": next_ready_in, "in_range": in_range,
		"field_count": _field_count, "field_state": field_state, "field_remaining": field_remaining, "field_reason": field_reason,
	}


func _field_blocked_reason() -> String:
	if hero == null or not is_instance_valid(hero) or hero.dead:
		return "英雄已倒下"
	if hero.is_stunned():
		return "正在眩晕"
	if hero.is_moving() or hero.is_attacking():
		return "请停下再用"
	if GameClock.now - hero.last_combat_at < float(_cfg.get("hero_out_of_combat", 4.0)):
		return "脱战后可用"
	var has_gap: bool = hero.hp < hero.max_hp() or (hero.max_mana() > 0.0 and hero.mana < hero.max_mana())
	if not has_gap:
		return "生命和法力已满"
	return ""


func get_base_supply_circle() -> Dictionary:
	if _finished or not is_instance_valid(base) or base.dead or not base.is_constructed:
		return {"valid": false, "center": Vector2.ZERO, "radius": 0.0}
	return {"valid": true, "center": base.center(), "radius": float(_cfg.get("base_radius", 192.0))}


func get_field_pickup_state(source_id: String) -> String:
	if not _field_sources.has(source_id):
		return "none"
	return "claimed" if _field_sources[source_id].get("claimed", false) else "pending"


## 测试用：当前库存
func field_count() -> int:
	return _field_count
