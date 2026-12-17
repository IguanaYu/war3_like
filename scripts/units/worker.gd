extends "res://scripts/units/unit.gd"
## 工人：采金、伐木、建造。不自动索敌。
## 势力 AI（faction_ai.gd）给它派活，之后它自己循环干到被叫走为止：
##   去资源点 -> 采集一段时间 -> 背着资源回主基地 -> 交付 -> 再去资源点
## 采集和建造必须真的走到点，所以不走"接近就算到"的规则（_path_to 的第二个参数传 false）。

const BuildingScript := preload("res://scripts/buildings/building.gd")

enum Job { NONE, TO_NODE, WORKING, TO_DEPOT, TO_SITE, CONSTRUCTING }

## 路径走完却没够着目标时，最多重新走这么多次，超过就停下等 AI 重新派活
const MAX_APPROACH_RETRIES := 6

var job: int = Job.NONE
var resource_type: String = ""     # "gold" / "lumber"，正在采什么
var resource_node: Node = null
var depot: BuildingScript = null    # 交付资源的主基地
var site: BuildingScript = null     # 正在建造的建筑
var carry_type: String = ""
var carry_amount: int = 0
var slot: int = 0                   # 采集站位槽位：同一个资源点上的工人用它错开

var _work_left: float = 0.0
var _approach_retries: int = 0
var _gold_per_trip: float = 10.0
var _lumber_per_trip: float = 10.0
var _mine_time: float = 2.0
var _chop_time: float = 4.0


func setup(stats_key: String, owner_player: PlayerState) -> void:
	super.setup(stats_key, owner_player)
	_load_economy()


func _load_economy() -> void:
	var eco: Dictionary = DataRegistry.constants.get("economy", {})
	_gold_per_trip = float(eco.get("gold_per_trip", 10))
	_lumber_per_trip = float(eco.get("lumber_per_trip", 10))
	_mine_time = float(eco.get("mine_time", 2.0))
	_chop_time = float(eco.get("chop_time", 4.0))


## 调数值页面改了采集参数之后跟上（见 unit.gd 的 refresh_from_data）
func refresh_from_data() -> void:
	super.refresh_from_data()
	_load_economy()


# ---------------------------------------------------------------------------
# 指令（势力 AI 调用）
# ---------------------------------------------------------------------------

## 去采某个资源点。depot 留空时自动找最近的主基地
func order_gather(node: Node, depot_node: BuildingScript = null, slot_index: int = -1) -> void:
	_leave_site()
	if not is_instance_valid(node) or node.is_depleted():
		_go_idle()
		return
	resource_node = node
	resource_type = node.resource_kind()
	if is_instance_valid(depot_node) and not depot_node.dead and depot_node.is_constructed:
		depot = depot_node
	elif _depot_gone():
		depot = World.nearest_depot(player, global_position)
	if depot == null:
		_go_idle()
		return
	if slot_index >= 0:
		slot = slot_index
	_approach_retries = 0
	state = State.MOVE
	if carry_amount > 0:
		_head_home()
	else:
		job = Job.TO_NODE
		_path_to(resource_node.harvest_point_near(global_position, slot), false)


## 去建某个建筑（已经放好的工地）
func order_construct(building: BuildingScript) -> void:
	if not is_instance_valid(building) or building.dead or building.is_constructed:
		return
	_leave_site()
	site = building
	site.register_builder(self)
	_approach_retries = 0
	job = Job.TO_SITE
	state = State.MOVE
	_path_to(site.approach_point(global_position, 22.0), false)


## 手上的活全放下，原地待命
func cancel_job() -> void:
	_leave_site()
	_go_idle()


func is_busy() -> bool:
	return job != Job.NONE


## 是否已经被派去工地，给经济脑分配工作时用。
func is_constructing() -> bool:
	return job == Job.TO_SITE or job == Job.CONSTRUCTING


## 是否正在敲，给建筑计算施工速度时用。
func is_actively_building() -> bool:
	return job == Job.CONSTRUCTING and not dead and not is_stunned()


func teleport_to(pos: Vector2) -> void:
	cancel_job()
	super.teleport_to(pos)


func _go_idle() -> void:
	job = Job.NONE
	_clear_path()
	_set_idle()


func _leave_site() -> void:
	if site != null and is_instance_valid(site):
		site.unregister_builder(self)
	site = null


# ---------------------------------------------------------------------------
# 每帧
# ---------------------------------------------------------------------------

func _tick_state(delta: float) -> void:
	match job:
		Job.TO_NODE:
			_tick_to_node(delta)
		Job.WORKING:
			_tick_working(delta)
		Job.TO_DEPOT:
			_tick_to_depot(delta)
		Job.TO_SITE:
			_tick_to_site(delta)
		Job.CONSTRUCTING:
			_tick_constructing(delta)
		_:
			super._tick_state(delta)


func _tick_to_node(delta: float) -> void:
	if _node_gone():
		if not _retarget_node():
			_go_idle()
			return
	if _follow_path(delta):
		if _in_reach(resource_node):
			job = Job.WORKING
			_work_left = _mine_time if resource_type == "gold" else _chop_time
		elif _retry_approach(resource_node.harvest_point_near(global_position, slot)):
			pass
		else:
			_go_idle()


func _tick_working(delta: float) -> void:
	velocity = Vector2.ZERO
	if _node_gone():
		# 还没采完资源就没了（树被别人砍倒）：直接回去
		_head_home()
		return
	_face_point(resource_node.center())
	_work_left -= delta
	if _work_left <= 0.0:
		var per_trip := _gold_per_trip if resource_type == "gold" else _lumber_per_trip
		carry_type = resource_type
		carry_amount = int(resource_node.take(per_trip))
		_head_home()


func _tick_to_depot(delta: float) -> void:
	if _depot_gone():
		depot = World.nearest_depot(player, global_position)
		if depot == null:
			_go_idle()
			return
		_approach_retries = 0
		_path_to(_drop_point(), false)
	if _follow_path(delta):
		if _in_reach(depot):
			_deposit()
			_back_to_node()
		elif _retry_approach(_drop_point()):
			pass
		else:
			_go_idle()


func _tick_to_site(delta: float) -> void:
	if _site_done():
		_resume_gather()
		return
	if _follow_path(delta):
		if _in_reach(site):
			job = Job.CONSTRUCTING
		elif _retry_approach(site.approach_point(global_position, 22.0)):
			pass
		else:
			_resume_gather()


func _tick_constructing(delta: float) -> void:
	if _site_done():
		_resume_gather()
		return
	velocity = Vector2.ZERO
	_face_point(site.center())
	site.add_build_progress(delta)


# ---------------------------------------------------------------------------
# 内部
# ---------------------------------------------------------------------------

func _node_gone() -> bool:
	return resource_node == null or not is_instance_valid(resource_node) or resource_node.is_depleted()


func _depot_gone() -> bool:
	return depot == null or not is_instance_valid(depot) or depot.dead or not depot.is_constructed


func _site_done() -> bool:
	return site == null or not is_instance_valid(site) or site.dead or site.is_constructed


## 站的地方够不够得着目标（资源的占地矩形，或建筑）
func _in_reach(node: Node) -> bool:
	var r: Rect2 = node.rect() if node is BuildingScript else Rect2(node.global_position, PathGrid.cells_to_rect(node.cells).size)
	var nearest := global_position.clamp(r.position, r.end)
	return global_position.distance_to(nearest) <= stats.radius + 30.0


## 走完路径却没够着：再走一次。返回 false = 重试太多次，放弃
func _retry_approach(target: Vector2) -> bool:
	_approach_retries += 1
	if _approach_retries > MAX_APPROACH_RETRIES:
		return false
	_path_to(target, false)
	return true


func _drop_point() -> Vector2:
	return depot.approach_point(global_position, 22.0)


func _head_home() -> void:
	_approach_retries = 0
	# 主基地可能在工人采集的路上被拆了（节点已经释放）：换一个；一个都没有就带着资源原地等
	if _depot_gone():
		depot = World.nearest_depot(player, global_position)
		if depot == null:
			_go_idle()
			return
	job = Job.TO_DEPOT
	_path_to(_drop_point(), false)


func _deposit() -> void:
	if carry_amount > 0:
		player.add_resource(carry_type, carry_amount)
		World.resource_delivered.emit(player, carry_type, carry_amount)
	carry_amount = 0
	carry_type = ""


func _back_to_node() -> void:
	if _node_gone() and not _retarget_node():
		_go_idle()
		return
	_approach_retries = 0
	job = Job.TO_NODE
	_path_to(resource_node.harvest_point_near(global_position, slot), false)


## 资源枯竭后找同类的最近一个：金矿只找自己大厅旁的（V4-02，野怪的矿不去），树找最近的。
## 返回 false = 附近没有了
func _retarget_node() -> bool:
	if resource_type == "":
		return false
	var node: Node = null
	if resource_type == "gold":
		node = World.find_owned_gold(player, global_position, 2400.0)
	else:
		node = World.find_resource(resource_type, global_position, 2400.0)
	if node == null:
		return false
	order_gather(node, null if _depot_gone() else depot, slot)
	return is_busy()


## 建造结束后回去接着采原来的资源
func _resume_gather() -> void:
	_leave_site()
	if not _retarget_node():
		_go_idle()


func _face_point(target: Vector2) -> void:
	if absf(target.x - global_position.x) > 4.0:
		body_sprite.flip_h = target.x < global_position.x


## 死亡时把自己从工地名单里去掉，势力 AI 会另派人来建
func _on_death() -> void:
	_leave_site()
	job = Job.NONE
