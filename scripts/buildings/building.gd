extends StaticBody2D
## 建筑：建造进度、血量、人口、生产队列、研究升级、主基地升级。
## 原点在占地矩形的左上角。生成用 World.spawn_building()，不要直接 instantiate。
## 防御塔会自动攻击射程内的敌人。
##
## 生产和研究的钱都是下单时扣、取消时退。

signal completed(building: Node)
signal destroyed(building: Node)

const QUEUE_MAX := 5
## 刚放下的建筑只有 10% 血，随建造进度涨满
const START_HP_RATIO := 0.1
## 多个工人一起建不是线性加速：第 2 个工人出 60%，第 3 个 36%……
const EXTRA_BUILDER_EFFICIENCY := 0.6

@onready var body_sprite: Sprite2D = $Body
@onready var collision: CollisionShape2D = $CollisionShape2D
@onready var overlay: Node2D = $Overlay

var stats: BuildingStats
var player: PlayerState
var cells := Rect2i()               # 占地格
var progress: float = 0.0           # 0~1
var is_constructed: bool = false
var hp: float = 1.0
var dead: bool = false
var rally_point := Vector2.ZERO     # 新兵出来后去哪
var queue: Array[String] = []       # 生产队列里排着的单位 key
var researching: String = ""        # 正在研究的升级 key，"" = 没在研究
var _research_target_level: int = 0  # 这次研究的目标等级（V2-01），开始时 = 当前等级 + 1
var upgrading_to: String = ""       # 主基地正在升级成哪个建筑
var builders: Array = []            # 领了建造任务的工人，包括在路上的

var _train_left: float = 0.0
var _train_total: float = 0.0
var _research_left: float = 0.0
var _research_total: float = 0.0
var _tower_target: Node = null       # 防御塔当前的目标
var _tower_cooldown: float = 0.0
var _acquire_timer: float = 0.0
var _projectile_speed: float = 600.0
var _overlay_frame: int = 0

const ProjectileScript := preload("res://scripts/units/projectile.gd")


# ---------------------------------------------------------------------------
# 生命周期
# ---------------------------------------------------------------------------

## 加入场景树之前调用。start_progress = 1 表示一上来就是建好的（开局的主基地）
func setup(stats_key: String, owner_player: PlayerState, cell_rect: Rect2i, start_progress: float = 0.0) -> void:
	stats = DataRegistry.get_building(stats_key)
	player = owner_player
	cells = cell_rect
	progress = clampf(start_progress, 0.0, 1.0)
	hp = _construction_hp_limit()
	_overlay_frame = posmod(cells.position.x + 3 * cells.position.y, 10)
	position = PathGrid.cells_to_rect(cell_rect).position
	var r := PathGrid.cells_to_rect(cell_rect)
	rally_point = r.get_center() + Vector2(0.0, r.size.y * 0.5 + 96.0)
	_projectile_speed = float(DataRegistry.const_value("unit.projectile_speed_px", 600.0))


func _ready() -> void:
	if stats.is_marker:
		# 标记建筑（营地旗帜，V5-04）：不占格子、不挂碰撞体、每帧不跑逻辑，也不发完工信号
		# （听完工信号的势力 AI、分矿、模拟都不用知道它）。外观靠别的东西（据点自己画的旗）
		is_constructed = true
		progress = 1.0
		overlay.visible = false
		set_physics_process(false)
		World.register_building(self)
		return
	var size := PathGrid.cells_to_rect(cells).size
	var shape := RectangleShape2D.new()
	shape.size = size
	collision.shape = shape
	collision.position = size * 0.5
	PathGrid.set_rect_solid(cells, true)
	_apply_sprite()
	World.register_building(self)
	if progress >= 1.0:
		_finish_construction()
	else:
		body_sprite.modulate.a = 0.55


func _physics_process(delta: float) -> void:
	if dead:
		return
	if not is_constructed:
		return
	_tick_production(delta)
	_tick_research(delta)
	_tick_tower(delta)
	_overlay_frame += 1
	if _overlay_frame >= 10:
		_overlay_frame = 0
		overlay.queue_redraw()


# ---------------------------------------------------------------------------
# 受伤与摧毁
# ---------------------------------------------------------------------------

## 受到伤害。amount 是对方掷出来的基础伤害，这里再乘克制倍率和护甲减免
func take_damage(amount: float, source: Node, attack_type: String = "normal", ignore_armor: bool = false) -> void:
	# 标记建筑不能被打（营地旗帜：敌人不打它，谁打都不掉血）
	if dead or stats.is_marker:
		return
	var dealt := DamageTable.compute(amount, attack_type, 0.0 if ignore_armor else stats.armor, stats.armor_type)
	hp -= dealt
	# 打建筑也算出手：更新来源的脱战时间（V2-02）
	if dealt > 0.0 and source != null and is_instance_valid(source) and source.has_method("note_combat"):
		source.note_combat()
	World.building_damaged.emit(self, dealt, source)
	overlay.queue_redraw()
	if hp <= 0.0:
		destroy(source)


## 别人打这栋建筑时瞄准的点：离攻击者最近的墙边位置
func hit_point(from: Vector2) -> Vector2:
	return from.clamp(rect().position, rect().end)


## 被摧毁：让出格子、扣回人口、从世界注销
func destroy(killer: Node) -> void:
	if dead:
		return
	dead = true
	release_cells()
	World.unregister_building(self)
	destroyed.emit(self)
	World.building_died.emit(self, killer)
	queue_free()


## 让出占的格子。标记建筑从来不占格子（它站的格子可能是别的实心东西，比如金矿），不让
func release_cells() -> void:
	if not stats.is_marker:
		PathGrid.set_rect_solid(cells, false)


# ---------------------------------------------------------------------------
# 防御塔
# ---------------------------------------------------------------------------

## 防御塔自动打射程内最近的敌人，每 0.3 秒重新找一次目标
func _tick_tower(delta: float) -> void:
	if not stats.is_tower:
		return
	if _tower_cooldown > 0.0:
		_tower_cooldown -= delta
	if not is_instance_valid(_tower_target) or _tower_target.dead or not _tower_predicate(_tower_target):
		_tower_target = null
	_acquire_timer -= delta
	if _tower_target == null and _acquire_timer <= 0.0:
		_acquire_timer = 0.3
		# 托管营地守卫：未与本塔所属一方交战的不主动盯（V2-05）
		_tower_target = World.nearest_hostile_unit(center(), stats.tower_range_px, player, _tower_predicate)
	if _tower_target == null or _tower_cooldown > 0.0:
		return
	if center().distance_to(_tower_target.global_position) > stats.tower_range_px + _tower_target.stats.radius:
		_tower_target = null
		return
	_tower_cooldown = stats.tower_cooldown
	var p: ProjectileScript = ProjectileScript.new()
	var dmg := World.rng.randf_range(stats.tower_damage_min, stats.tower_damage_max)
	p.setup(global_position + Vector2(rect().size.x * 0.5, -8.0), _tower_target, dmg, stats.tower_attack_type, self, _projectile_speed)
	World.add_effect(p)


## 塔的自动目标筛选：托管营地守卫未与本塔所属一方交战时不主动盯上（V2-05）
func _tower_predicate(u) -> bool:
	if is_instance_valid(u.camp_guard):
		return u.camp_guard.is_engaged_with(player.team) and u.camp_guard.can_damage_guard(u, self)
	return true


# ---------------------------------------------------------------------------
# 几何
# ---------------------------------------------------------------------------

## 占地的世界矩形
func rect() -> Rect2:
	return Rect2(global_position, PathGrid.cells_to_rect(cells).size)


func center() -> Vector2:
	return rect().get_center()


## 离 from 最近的、位于占地矩形边缘外侧 margin 像素的点。
## 工人交付资源、走向工地、新兵出营都用它。
func approach_point(from: Vector2, margin: float = 20.0) -> Vector2:
	return approach_rect(rect(), from, margin)


static func approach_rect(r: Rect2, from: Vector2, margin: float) -> Vector2:
	var nearest := from.clamp(r.position, r.end)
	var dir := from - nearest
	if dir.length_squared() < 0.01:
		# from 在矩形里面：朝下方出去
		dir = Vector2(0.0, 1.0)
		nearest = Vector2(from.x, r.end.y)
	return nearest + dir.normalized() * margin


## 从中心朝 target 方向、位于边缘外侧的出兵点
func exit_point_toward(target: Vector2) -> Vector2:
	var c := center()
	var half := rect().size * 0.5
	var d := target - c
	if d.length_squared() < 1.0:
		return approach_point(c + Vector2(0.0, half.y + 40.0))
	var sx := half.x / absf(d.x) if absf(d.x) > 0.001 else INF
	var sy := half.y / absf(d.y) if absf(d.y) > 0.001 else INF
	return c + d * minf(sx, sy) + d.normalized() * 24.0


func max_hp() -> float:
	return float(stats.hp)


## 按数据表里现在的数值重算（调数值页面改了建筑数值时由 main.gd 调）。
## 同一种建筑共用一份数据，护甲、塔的射程和伤害、造价这些是用到时才读的，本来就跟着变；
## 这里只把当前血量压到新的上限之内（上限调低了才用得上），再让血条重画
func refresh_from_data() -> void:
	if dead or stats == null:
		return
	hp = minf(hp, _construction_hp_limit() if not is_constructed else max_hp())
	overlay.queue_redraw()


# ---------------------------------------------------------------------------
# 建造
# ---------------------------------------------------------------------------

func register_builder(worker: Node) -> void:
	if not builders.has(worker):
		builders.append(worker)


func unregister_builder(worker: Node) -> void:
	builders.erase(worker)


func _construction_hp_limit() -> float:
	return float(stats.hp) * (START_HP_RATIO + (1.0 - START_HP_RATIO) * progress)


## 到场的工人每帧调用。多个工人一起建会快一些，但收益递减。
func add_build_progress(delta: float) -> void:
	if is_constructed or dead:
		return
	var count := 0
	for worker in builders:
		if is_instance_valid(worker) and worker.is_actively_building():
			count += 1
	count = maxi(1, count)
	var rate := 0.0
	for i in count:
		rate += pow(EXTRA_BUILDER_EFFICIENCY, i)
	var prior_limit := _construction_hp_limit()
	progress = minf(1.0, progress + delta * rate / float(count) / maxf(1.0, stats.build_time))
	# 建造只增加新完工部分的血量，已有损伤保留到完工以后。
	hp += _construction_hp_limit() - prior_limit
	if progress >= 1.0:
		_finish_construction()
	overlay.queue_redraw()


func _finish_construction() -> void:
	if is_constructed:
		return
	is_constructed = true
	progress = 1.0
	player.food_cap += stats.provides_food
	if stats.provides_tier > player.tier:
		_set_tier(stats.provides_tier)
	body_sprite.modulate.a = 1.0
	overlay.queue_redraw()
	completed.emit(self)
	World.building_completed.emit(self)


func _set_tier(tier: int) -> void:
	if tier <= player.tier:
		return
	player.tier = tier
	EventBus.tier_changed.emit(player.id, tier)


# ---------------------------------------------------------------------------
# 生产
# ---------------------------------------------------------------------------

## 队列里的单位一共占多少人口（还没出营的也要算）
func queued_food() -> int:
	var total := 0
	for key in queue:
		total += DataRegistry.get_unit(key).food
	return total


## 能不能排这个单位。ignore_cost = 只查规则不查钱（界面置灰用）
func can_queue_unit(key: String, ignore_cost: bool = false) -> bool:
	if dead or not is_constructed or not stats.trains.has(key):
		return false
	if queue.size() >= QUEUE_MAX:
		return false
	var u := DataRegistry.get_unit(key)
	if player.tier < u.requires_tier:
		return false
	for b in u.requires_buildings:
		if not World.has_building(player, b):
			return false
	# 排队中的单位也算占人口，而且要算上该势力所有建筑的队列
	if player.food_used + World.queued_food(player) + u.food > player.food_cap:
		return false
	return ignore_cost or player.can_afford(u.gold, u.lumber)


## 排队训练一个单位。成功返回 true（钱已扣）
func queue_unit(key: String) -> bool:
	if not can_queue_unit(key):
		return false
	var u := DataRegistry.get_unit(key)
	player.spend(u.gold, u.lumber)
	queue.append(key)
	if queue.size() == 1:
		_train_total = maxf(0.1, u.build_time)
		_train_left = _train_total
	overlay.queue_redraw()
	return true


## 取消队列里第 index 个（0 是正在训练的那个），钱退回
func cancel_queue(index: int) -> void:
	if index < 0 or index >= queue.size():
		return
	var u := DataRegistry.get_unit(queue[index])
	player.refund(u.gold, u.lumber)
	queue.remove_at(index)
	if index == 0 and not queue.is_empty():
		_train_total = maxf(0.1, DataRegistry.get_unit(queue[0]).build_time)
		_train_left = _train_total
	overlay.queue_redraw()


## 正在训练的进度 0~1；队列空时返回 0
func train_progress() -> float:
	return 1.0 - _train_left / _train_total if not queue.is_empty() and _train_total > 0.0 else 0.0


func _tick_production(delta: float) -> void:
	if queue.is_empty():
		return
	# 募兵所（V2-03）：兵营 / 神秘圣地训练战斗单位时乘倍率
	var rate := 1.0
	var head: UnitStats = DataRegistry.get_unit(queue[0])
	if head.kind == "unit" and (stats.key == "hu_barracks" or stats.key == "hu_arcane_sanctum"):
		rate = player.ally_blueprint_training_rate
	# 天赋按兵种的训练速度（V3-15：步兵操练、民兵制度）
	rate *= float(player.training_rate_by_unit.get(head.key, 1.0))
	_train_left -= delta * rate
	if _train_left > 0.0:
		return
	var key: String = queue.pop_front()
	_spawn_trained(key)
	if not queue.is_empty():
		_train_total = maxf(0.1, DataRegistry.get_unit(queue[0]).build_time)
		_train_left = _train_total
	overlay.queue_redraw()


func _spawn_trained(key: String) -> void:
	var u := DataRegistry.get_unit(key)
	var unit = World.spawn_unit(key, player, exit_point_toward(rally_point))
	if unit.stats.kind == "worker":
		# 工人出来先闲着，势力 AI 收到 unit_trained 信号后马上派活
		unit.slot = World.next_slot()
	else:
		unit.issue_move(rally_point)
	World.unit_trained.emit(self, unit)


# ---------------------------------------------------------------------------
# 研究和升二本
# ---------------------------------------------------------------------------

func is_busy() -> bool:
	return researching != "" or upgrading_to != ""


## 正在进行的研究 / 升级进度 0~1；空闲时返回 0
func research_progress() -> float:
	if not is_busy() or _research_total <= 0.0:
		return 0.0
	return 1.0 - _research_left / _research_total


func can_start_research(key: String, ignore_cost: bool = false) -> bool:
	if dead or not is_constructed or not stats.researches.has(key) or is_busy():
		return false
	var info := DataRegistry.upgrade_level_info(key, player.upgrade_level(key) + 1)
	if info.is_empty():
		return false
	if player.tier < int(info.get("min_tier", 1)):
		return false
	return ignore_cost or player.can_afford(int(info.get("gold", 0)), int(info.get("lumber", 0)))


## 开始研究下一级。成功返回 true（钱已扣）
func start_research(key: String) -> bool:
	if not can_start_research(key):
		return false
	var info := DataRegistry.upgrade_level_info(key, player.upgrade_level(key) + 1)
	player.spend(int(info.get("gold", 0)), int(info.get("lumber", 0)))
	researching = key
	_research_target_level = player.upgrade_level(key) + 1
	_research_total = maxf(0.1, float(info.get("time", 60.0)))
	_research_left = _research_total
	return true


## 是否有某个目标等级的同档付费研究正在进行（V2-01，营地科技奖励的互斥检查用）
func is_researching_level(key: String, target_level: int) -> bool:
	return researching == key and _research_target_level == target_level


func _finish_research() -> void:
	var key := researching
	var target_level := _research_target_level
	researching = ""
	_research_target_level = 0
	# 目标不存在（研究过程中被营地奖励抢先升过了）或已到目标，不重复发
	if target_level <= player.upgrade_level(key):
		return
	if DataRegistry.upgrade_level_info(key, target_level).is_empty():
		return
	var before: int = player.upgrade_level(key)
	player.upgrades[key] = target_level
	# 已经在场的单位立刻吃到加成；之后生成的单位在自己 _ready 里取
	World.apply_upgrades(player)
	overlay.queue_redraw()
	EventBus.battle_feedback.emit({
		"kind": "ally_tech",
		"title": "友军完成%s研究" % _research_label(key),
		"source_id": "ally_tech:%s" % key,
		"world_pos": center(),
		"lines": [{"audience": "ally", "label": _research_label(key), "before": float(before), "after": float(target_level), "delta": float(target_level - before), "unit": "级"}],
	})


## 攻防升级的中文名（战报用）
func _research_label(key: String) -> String:
	return String(DataRegistry.const_value("upgrades.%s.name_cn" % key, key))


## 主基地能不能升二本（首版只到二本）
func can_upgrade_hall(ignore_cost: bool = false) -> bool:
	if dead or not is_constructed or stats.upgrades_to == "" or is_busy() or player.tier >= 2:
		return false
	var next := DataRegistry.get_building(stats.upgrades_to)
	return ignore_cost or player.can_afford(next.gold, next.lumber)


func start_hall_upgrade() -> bool:
	if not can_upgrade_hall():
		return false
	var next := DataRegistry.get_building(stats.upgrades_to)
	player.spend(next.gold, next.lumber)
	upgrading_to = stats.upgrades_to
	_research_total = maxf(0.1, next.build_time)
	_research_left = _research_total
	return true


func _tick_research(delta: float) -> void:
	if not is_busy():
		return
	_research_left -= delta
	if _research_left > 0.0:
		return
	if upgrading_to != "":
		_become(upgrading_to)
	else:
		_finish_research()


## 立刻、免费地完成主基地升级（营地奖励用）。
## emit_feedback = false 表示由营地报告汇总，这里不单独发战报。
## 返回 false = 现在不能升（没建好、已经在升、已经是二本）
func finish_upgrade_now(emit_feedback: bool = true) -> bool:
	if dead or not is_constructed or stats.upgrades_to == "" or player.tier >= 2:
		return false
	upgrading_to = stats.upgrades_to
	_become(upgrading_to, emit_feedback)
	return true


## 主基地升级完成：换成新建筑的数据，血量按比例带过去
func _become(key: String, emit_feedback: bool = true) -> void:
	var tier_before: int = player.tier
	var ratio := hp / float(stats.hp)
	player.food_cap += DataRegistry.get_building(key).provides_food - stats.provides_food
	stats = DataRegistry.get_building(key)
	hp = ratio * float(stats.hp)
	upgrading_to = ""
	_apply_sprite()
	_set_tier(maxi(player.tier, stats.provides_tier))
	overlay.queue_redraw()
	completed.emit(self)
	World.building_completed.emit(self)
	if emit_feedback and player.tier > tier_before:
		EventBus.battle_feedback.emit({
			"kind": "ally_tech",
			"title": "友军主基地升到%d本" % player.tier,
			"source_id": "ally_tech:hall",
			"world_pos": center(),
			"lines": [{"audience": "ally", "label": "科技等级", "before": float(tier_before), "after": float(player.tier), "delta": float(player.tier - tier_before), "unit": "本"}],
		})


# ---------------------------------------------------------------------------
# 显示
# ---------------------------------------------------------------------------

func _apply_sprite() -> void:
	var size := PathGrid.cells_to_rect(cells).size
	var tex: Texture2D = load(stats.sprite) if ResourceLoader.exists(stats.sprite) else null
	body_sprite.texture = tex
	body_sprite.scale = Vector2(stats.sprite_scale, stats.sprite_scale)
	# 贴图底边贴在占地矩形的底边，往上方伸出来
	body_sprite.position = Vector2(size.x * 0.5, size.y)
	body_sprite.offset = Vector2(0.0, -tex.get_height() * 0.5) if tex != null else Vector2.ZERO
