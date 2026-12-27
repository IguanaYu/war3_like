extends Node
## 世界注册表（autoload：World）。所有势力，以及它们拥有的单位、建筑、资源点都登记在这里，
## 提供"谁和谁敌对""谁离谁最近"这类全局查询，也是所有生成函数的入口。
## 生成 / 训练完成 / 资源交付等信号从这里发出。
##
## 阵营：TEAM_ALLY = 友方（AI 队友 + 玩家英雄），TEAM_ENEMY = 敌方，TEAM_NEUTRAL = 野怪（见谁都打）。

signal unit_spawned(unit: Node)
signal unit_trained(building: Node, unit: Node)
signal unit_damaged(unit: Node, amount: float, source: Node)
signal unit_died(unit: Node, killer: Node)
signal unit_spell_cast(unit: Node, key: String)   # 普通单位的自动施法放成了一个法术（V5-03）
signal building_spawned(building: Node)
signal building_completed(building: Node)
signal building_damaged(building: Node, amount: float, source: Node)
signal building_died(building: Node, killer: Node)
signal resource_delivered(player: PlayerState, kind: String, amount: int)

const UnitScript := preload("res://scripts/units/unit.gd")
const WorkerScript := preload("res://scripts/units/worker.gd")
const HeroScript := preload("res://scripts/units/hero.gd")
const BuildingScript := preload("res://scripts/buildings/building.gd")
const ResourceScript := preload("res://scripts/buildings/resource_node.gd")
const CampScript := preload("res://scripts/systems/camp.gd")
const UNIT_SCENE := preload("res://scenes/units/unit.tscn")
const BUILDING_SCENE := preload("res://scenes/buildings/building.tscn")
const RESOURCE_SCENE := preload("res://scenes/resources/resource_node.tscn")
const CAMP_FLAG_KEY := "hu_camp_flag"   # 营地旗帜（V5-04）：己方清掉的据点中心的一座标记建筑，群体传送的落点
const MARKER_PICK_RADIUS := 72.0        # 点选标记建筑时，离它中心这么近以内都算点到了（旗子和帐篷都在据点中心上方）

const TEAM_ALLY := 0
const TEAM_ENEMY := 1
const TEAM_NEUTRAL := 2

var players: Array = []            # PlayerState
var units: Array = []              # 存活单位（含工人、英雄）
var buildings: Array = []          # 存活建筑（含建造中）
var resource_nodes: Array = []     # 金矿和树
var camps: Array = []              # 中立营地（Camp），PR6
var map_rect: Rect2 = Rect2(0, 0, 2560, 1920)
var unit_root: Node2D              # 所有单位挂在这下面（开了 y 排序，下面的挡住上面的）
var level_root: Node               # 这一关的 AI 节点等挂在下面，重开时整个释放
var rng := RandomNumberGenerator.new()
var next_unit_index: int = 0       # 下一个出生号（V3-19B）：register_unit() 里发号，读档放完以后接着它往后数
var _next_slot: int = 0            # 工人采集站位的轮转槽位


func _ready() -> void:
	# 固定种子：同样的操作得到同样的随机结果，无头模拟才可复现
	rng.seed = 20261128
	unit_root = Node2D.new()
	unit_root.name = "UnitRoot"
	unit_root.y_sort_enabled = true
	add_child(unit_root)
	level_root = Node.new()
	level_root.name = "LevelRoot"
	add_child(level_root)
	# 有单位死亡时给英雄发经验（PR5）
	unit_died.connect(_award_hero_xp)


## 清空整个世界。测试之间、重开关卡时调用。
## immediate = true 会立刻释放节点（只能在测试或关卡切换时用，不能在这些节点自己的回调里用）。
func reset(immediate: bool = true) -> void:
	# 先释放 AI 节点：它们手里还攥着建筑和单位的引用
	for child in level_root.get_children().duplicate():
		if is_instance_valid(child):
			if immediate:
				child.free()
			else:
				child.queue_free()
	for list in [units, buildings, resource_nodes]:
		for node in list:
			if is_instance_valid(node):
				if immediate:
					node.free()
				else:
					node.queue_free()
	units = []
	buildings = []
	resource_nodes = []
	camps = []
	players = []
	next_unit_index = 0
	_next_slot = 0
	# 清掉残留的单位节点（尸体等）
	for child in unit_root.get_children().duplicate():
		if is_instance_valid(child):
			if immediate:
				child.free()
			else:
				child.queue_free()


## 把一个属于"这一关"的节点（势力 AI 等）挂到世界下，重开时会被自动释放
func add_level_node(node: Node) -> Node:
	level_root.add_child(node)
	return node


func add_player(team: int, faction: String, start_gold: int = 0, start_lumber: int = 0) -> PlayerState:
	var p := PlayerState.new()
	p.id = players.size()
	p.team = team
	p.faction = faction
	p.gold = start_gold
	p.lumber = start_lumber
	players.append(p)
	return p


func get_player(player_id: int) -> PlayerState:
	return players[player_id] if player_id >= 0 and player_id < players.size() else null


## 某阵营的第一个势力
func player_of_team(team: int) -> PlayerState:
	for p in players:
		if p.team == team:
			return p
	return null


## 野怪阵营的势力。没有就建一个（野怪不采集不造东西，只是个阵营标记）
func neutral_player() -> PlayerState:
	var p := player_of_team(TEAM_NEUTRAL)
	if p == null:
		p = add_player(TEAM_NEUTRAL, "neutral")
	return p


## 两个势力是否敌对。不同阵营就敌对，所以野怪对双方都敌对
func is_hostile(a: PlayerState, b: PlayerState) -> bool:
	return a != null and b != null and a.team != b.team


# ---------------------------------------------------------------------------
# 生成
# ---------------------------------------------------------------------------

## 生成一个单位并登记。
## 工人和英雄会按数据的 kind 自动换成各自的脚本，所以一般不用传 script_override；
## 只有要做"把普通单位换成别的脚本"这种特殊事情时才传。
## pos 被别的单位占着或落在障碍里时，会挪到最近的空位。
func spawn_unit(stats_key: String, owner_player: PlayerState, pos: Vector2, script_override: GDScript = null) -> UnitScript:
	var unit: UnitScript = UNIT_SCENE.instantiate()
	var kind := DataRegistry.get_unit(stats_key).kind
	var script: GDScript = script_override
	if script == null and kind == "worker":
		script = WorkerScript
	if script == null and kind == "hero":
		script = HeroScript
	if script != null:
		unit.set_script(script)
	unit.setup(stats_key, owner_player)
	unit.global_position = find_free_spot(pos, unit.stats.radius)
	unit_root.add_child(unit)
	return unit


## 生成一个工人
func spawn_worker(stats_key: String, owner_player: PlayerState, pos: Vector2) -> WorkerScript:
	return spawn_unit(stats_key, owner_player, pos, WorkerScript)


## 生成一栋建筑。start_progress = 1 表示直接是建好的
func spawn_building(stats_key: String, owner_player: PlayerState, cell_rect: Rect2i, start_progress: float = 0.0) -> BuildingScript:
	var building: BuildingScript = BUILDING_SCENE.instantiate()
	building.setup(stats_key, owner_player, cell_rect, start_progress)
	level_root.add_child(building)
	return building


## 生成一个中立营地。守卫在营地的 _ready 里摆好。placement 是布局实例信息（V2-05）
func spawn_camp(camp_key: String, world_pos: Vector2, placement: Dictionary = {}) -> CampScript:
	var camp: CampScript = CampScript.new()
	camp.setup(DataRegistry.get_camp(camp_key), world_pos, placement)
	level_root.add_child(camp)
	return camp


## 己方清掉一个据点时，在据点中心那一格放一面营地旗帜（V5-04）：一座标记建筑，不占格子、不能被打，
## 群体传送可以落在它那儿。外观就是据点自己画的旗。归属用营地的 captured_by
func spawn_camp_flag(camp: Node) -> BuildingScript:
	var cell := PathGrid.to_cell(camp.global_position)
	return spawn_building(CAMP_FLAG_KEY, camp.captured_by, Rect2i(cell, Vector2i(1, 1)), 1.0)


## 读档以后补营地旗帜：己方清掉的据点还没有旗帜的（这一步以前存的档）补放一面。返回补了几面
func ensure_camp_flags() -> int:
	var made := 0
	for camp in camps:
		if not is_instance_valid(camp) or not camp.is_captured or camp.captured_by == null \
				or camp.captured_by.team != TEAM_ALLY:
			continue
		if _marker_at(Rect2i(PathGrid.to_cell(camp.global_position), Vector2i(1, 1))) == null:
			spawn_camp_flag(camp)
			made += 1
	return made


func _marker_at(cells: Rect2i) -> Node:
	for b in buildings:
		if is_instance_valid(b) and not b.dead and b.stats.is_marker and b.cells == cells:
			return b
	return null


## 生成一个资源点。kind 用 ResourceScript.Kind，amount 是总量（岩石可省略）
func spawn_resource(kind: int, cell_rect: Rect2i, amount: float = 0.0) -> ResourceScript:
	var node: ResourceScript = RESOURCE_SCENE.instantiate()
	node.setup(kind, cell_rect, amount)
	level_root.add_child(node)
	return node


## 工人采集站位的轮转槽位：0, 1, 2, 3, 0, 1 ...
func next_slot() -> int:
	var s := _next_slot % 4
	_next_slot += 1
	return s


## 从 pos 出发由近到远找一个空位：不在障碍里，也不压着别的单位。
## 同一帧里连续生成多个单位也能各自错开。找不到就原样返回 pos。
func find_free_spot(pos: Vector2, radius: float, max_radius: int = 10) -> Vector2:
	var start := PathGrid.nearest_free_cell(PathGrid.to_cell(pos))
	for r in range(0, max_radius + 1):
		for x in range(start.x - r, start.x + r + 1):
			for y in range(start.y - r, start.y + r + 1):
				# 只看当前这一圈
				if maxi(absi(x - start.x), absi(y - start.y)) != r:
					continue
				var cell := Vector2i(x, y)
				if PathGrid.is_solid(cell):
					continue
				var candidate := PathGrid.cell_center(cell)
				if _spot_is_clear(candidate, radius):
					return candidate
	return PathGrid.cell_center(start)


func _spot_is_clear(spot: Vector2, radius: float) -> bool:
	for u in UnitGrid.query(spot, radius * 3.0 + 4.0):
		if is_instance_valid(u) and not u.dead and u.global_position.distance_to(spot) < radius + u.stats.radius + 1.0:
			return false
	return true


# ---------------------------------------------------------------------------
# 登记（单位、建筑、资源点在 _ready 里登记，销毁时注销）
# ---------------------------------------------------------------------------

func register_unit(unit: Node) -> void:
	if units.has(unit):
		return
	# 出生号（V3-19B）：按生成的先后发。读档放回的单位在放回去以后会把号改成存档里的
	unit.spawn_index = next_unit_index
	next_unit_index += 1
	units.append(unit)
	if unit.player != null:
		unit.player.food_used += unit.stats.food
	# 空间哈希每帧才重建一次；同一帧里再生成单位时也要能看见它
	UnitGrid.register(unit)
	unit_spawned.emit(unit)


func unregister_unit(unit: Node) -> void:
	var idx := units.find(unit)
	if idx >= 0:
		units.remove_at(idx)
		if unit.player != null and unit.stats != null:
			unit.player.food_used = maxi(0, unit.player.food_used - unit.stats.food)


func register_building(building: Node) -> void:
	if buildings.has(building):
		return
	buildings.append(building)
	building_spawned.emit(building)


func unregister_building(building: Node) -> void:
	var idx := buildings.find(building)
	if idx >= 0:
		buildings.remove_at(idx)
		if building.is_constructed and building.player != null:
			building.player.food_cap = maxi(0, building.player.food_cap - building.stats.provides_food)


func register_resource(node: Node) -> void:
	if not resource_nodes.has(node):
		resource_nodes.append(node)


func unregister_resource(node: Node) -> void:
	resource_nodes.erase(node)


func register_camp(camp: Node) -> void:
	if not camps.has(camp):
		camps.append(camp)


func unregister_camp(camp: Node) -> void:
	camps.erase(camp)


## 按出生号找单位（V3-19B 存档用）。找不到或已经释放返回 null
func unit_by_index(index: int) -> Node:
	for u in units:
		if is_instance_valid(u) and not u.dead and u.spawn_index == index:
			return u
	return null


## 有单位死亡时，把经验发给击杀方阵营里、离死亡地点不远的英雄（PR5）。
## 击杀者可能是单位、建筑（防御塔），也可能是 null（召唤物到期消失）。
## 经验只看"谁杀的"和"英雄离得多近"：英雄不用自己动手，队友在旁边杀人也算
func _award_hero_xp(victim: Node, killer: Node) -> void:
	if not is_instance_valid(victim) or victim.stats == null:
		return
	# 召唤物被杀不给经验
	if victim.stats.kind == "summon":
		return
	if killer == null or not is_instance_valid(killer) or killer.player == null:
		return
	var bounty := xp_bounty(victim)
	if bounty <= 0.0:
		return
	var range_px := float(DataRegistry.const_value("hero.xp_range_px", 420.0))
	for u in units:
		if u.stats.kind != "hero" or u.player.team != killer.player.team:
			continue
		if u.global_position.distance_to(victim.global_position) <= range_px:
			u.gain_xp(bounty)


## 杀掉这个单位能得多少经验：按单位的等级查表；英雄另算。表在 constants.json 的 hero 里
func xp_bounty(victim) -> float:
	if victim.stats.kind == "hero":
		return float(DataRegistry.const_value("hero.hero_kill_base", 100)) \
			+ float(DataRegistry.const_value("hero.hero_kill_per_level", 40)) * float(victim.level)
	var table: Array = DataRegistry.const_value("hero.xp_bounty_by_level", [])
	if table.is_empty():
		return 0.0
	return float(table[clampi(victim.stats.level, 0, table.size() - 1)])


## 升级研究完成后调用：让该势力所有已在场的单位重新取一遍升级加成
func apply_upgrades(player: PlayerState) -> void:
	for u in units:
		if is_instance_valid(u) and not u.dead and u.player == player:
			u.apply_upgrades()


# ---------------------------------------------------------------------------
# 查询
# ---------------------------------------------------------------------------

func alive_units_of(player: PlayerState) -> Array:
	var result: Array = []
	for u in units:
		if is_instance_valid(u) and not u.dead and u.player == player:
			result.append(u)
	return result


## player 是否有已建成的某 key 建筑
func has_building(player: PlayerState, key: String) -> bool:
	for b in buildings:
		if is_instance_valid(b) and not b.dead and b.player == player and b.stats.key == key and b.is_constructed:
			return true
	return false


## player 有几个某 key 的建筑。include_constructing = 是否算上还在建的
func count_buildings(player: PlayerState, key: String, include_constructing: bool = true) -> int:
	var n := 0
	for b in buildings:
		if not is_instance_valid(b) or b.dead or b.player != player or b.stats.key != key:
			continue
		if b.is_constructed or include_constructing:
			n += 1
	return n


## player 的建筑列表；key 不为空时只取该 key
func buildings_of(player: PlayerState, key: String = "") -> Array:
	var result: Array = []
	for b in buildings:
		if is_instance_valid(b) and not b.dead and b.player == player and (key == "" or b.stats.key == key):
			result.append(b)
	return result


## 离 pos 最近的某类资源（"gold" / "lumber"）。找不到或超出 max_dist 返回 null
func find_resource(kind: String, pos: Vector2, max_dist: float = INF) -> Node:
	var best: Node = null
	var best_dist := max_dist
	for node in resource_nodes:
		if not is_instance_valid(node) or node.depleted or node.resource_kind() != kind:
			continue
		var d: float = pos.distance_to(node.center())
		if d < best_dist:
			best_dist = d
			best = node
	return best


## 大厅旁多远的金矿算自己的（像素）。用到的时候才读，调数值页面改了立刻生效
func owned_mine_px() -> float:
	return float(DataRegistry.const_value("expansion.mine_px", 480.0))


## 一座金矿是不是 player 自己的（V4-02）：在 player 的一座已建成大厅 owned_mine_px 像素内才算。
## 野怪占着的矿、没建大厅的废弃矿都不算——农民只去自己大厅旁的矿，分矿大厅建好了它旁边那座才算
func is_owned_gold(player: PlayerState, node: Node) -> bool:
	if not is_instance_valid(node) or node.depleted or node.resource_kind() != "gold":
		return false
	var radius := owned_mine_px()
	for b in buildings_of(player):
		if b.is_constructed and b.stats.is_main_hall and b.center().distance_to(node.center()) <= radius:
			return true
	return false


## 离 pos 最近的、player 自己的金矿（见 is_owned_gold）。找不到或超出 max_dist 返回 null
func find_owned_gold(player: PlayerState, pos: Vector2, max_dist: float = INF) -> Node:
	var best: Node = null
	var best_dist := max_dist
	for node in resource_nodes:
		if not is_owned_gold(player, node):
			continue
		var d: float = pos.distance_to(node.center())
		if d < best_dist:
			best_dist = d
			best = node
	return best


## 这座大厅旁自己的那座金矿（离大厅中心最近的、在大厅 owned_mine_px 像素内的）。
## 分矿的对账和分矿的农民都认它；大厅的矿采空了返回 null，不会错拿到别的大厅的矿
func hall_mine(hall: Node) -> Node:
	if not is_instance_valid(hall) or hall.dead or not hall.is_constructed:
		return null
	return find_owned_gold(hall.player, hall.center(), owned_mine_px())


## 该势力所有生产建筑的队列里排着的单位一共占多少人口。
## 判断"还能不能出兵"必须用这个，而不是单栋建筑自己的队列：
## 两三个建筑各排一个兵，各自看都没超上限，一起出营就超了。
func queued_food(player: PlayerState) -> int:
	var total := 0
	for b in buildings_of(player):
		total += b.queued_food()
	return total


## 离 pos 最近的、已建成的资源交付点（主基地）。没有返回 null
func nearest_depot(player: PlayerState, pos: Vector2) -> BuildingScript:
	var best: BuildingScript = null
	var best_dist := INF
	for b in buildings_of(player):
		if b.is_constructed and b.stats.is_depot:
			var d: float = pos.distance_to(b.center())
			if d < best_dist:
				best_dist = d
				best = b
	return best


# ---------------------------------------------------------------------------
# 战斗查询
# ---------------------------------------------------------------------------

## 离 pos 不超过 radius 的、与 player 敌对的最近单位。找不到返回 null。
## predicate 可选：返回 false 的单位被跳过（V2-05 塔筛选用）
func nearest_hostile_unit(pos: Vector2, radius: float, player: PlayerState, predicate: Callable = Callable()) -> Node:
	var best: Node = null
	var best_dist := radius
	for u in UnitGrid.query(pos, radius + 16.0):
		if u.dead or u.player == null or not is_hostile(player, u.player):
			continue
		if predicate.is_valid() and not predicate.call(u):
			continue
		var d: float = u.global_position.distance_to(pos)
		if d < best_dist:
			best_dist = d
			best = u
	return best


## 离 pos 不超过 radius 的、与 player 敌对的最近建筑（按墙边距离算）。找不到返回 null。
## 标记建筑（营地旗帜）不算：敌人不打它
func nearest_hostile_building(pos: Vector2, radius: float, player: PlayerState) -> Node:
	var best: Node = null
	var best_dist := radius
	for b in buildings:
		if not is_instance_valid(b) or b.dead or b.player == null or b.stats.is_marker \
				or not is_hostile(player, b.player):
			continue
		var d: float = b.hit_point(pos).distance_to(pos)
		if d < best_dist:
			best_dist = d
			best = b
	return best


## 自动索敌用：单位优先，没有单位再找建筑
func nearest_hostile(pos: Vector2, radius: float, player: PlayerState) -> Node:
	var unit := nearest_hostile_unit(pos, radius, player)
	return unit if unit != null else nearest_hostile_building(pos, radius, player)


## 鼠标点选用：pos 附近 radius 像素内离得最近的敌方单位；没有的话看点在不在某栋敌方建筑里
func pick_hostile_at(pos: Vector2, radius: float, player: PlayerState) -> Node:
	var best: Node = null
	var best_dist := INF
	for u in UnitGrid.query(pos, radius + 24.0):
		if u.dead or u.player == null or not is_hostile(player, u.player):
			continue
		var d: float = u.global_position.distance_to(pos)
		if d <= radius + u.stats.radius and d < best_dist:
			best_dist = d
			best = u
	if best != null:
		return best
	for b in buildings:
		if is_instance_valid(b) and not b.dead and b.player != null and not b.stats.is_marker \
				and is_hostile(player, b.player) and b.rect().has_point(pos):
			return b
	return null


## 鼠标点选用：pos 附近 radius 像素内离得最近的己方单位；没有的话看点在不在某栋己方建筑里。
## 技能选"友方"目标时用（群体传送）。标记建筑（营地旗帜）宽一点：没点中格子时，离它中心
## MARKER_PICK_RADIUS 以内也算点到了
func pick_ally_at(pos: Vector2, radius: float, player: PlayerState) -> Node:
	var best: Node = null
	var best_dist := INF
	for u in UnitGrid.query(pos, radius + 24.0):
		if u.dead or u.player != player:
			continue
		var d: float = u.global_position.distance_to(pos)
		if d <= radius + u.stats.radius and d < best_dist:
			best_dist = d
			best = u
	if best != null:
		return best
	for b in buildings:
		if is_instance_valid(b) and not b.dead and b.player == player and b.rect().has_point(pos):
			return b
	best_dist = MARKER_PICK_RADIUS
	for b in buildings:
		if is_instance_valid(b) and not b.dead and b.player == player and b.stats.is_marker:
			var d: float = b.center().distance_to(pos)
			if d <= best_dist:
				best_dist = d
				best = b
	return best


## 只读查看用点选（V2-04）：单位优先、再建筑、最后营地。命中任意阵营，不给英雄指令。
## 标记建筑（营地旗帜）跳过：它站在营地中心，不跳过的话清掉的据点点不开
func pick_inspectable_at(point: Vector2) -> Node:
	var best: Node = null
	var best_dist := INF
	for u in UnitGrid.query(point, 40.0):
		if u.dead:
			continue
		var d: float = u.global_position.distance_to(point)
		if d <= u.stats.radius + 14.0 and d < best_dist:
			best_dist = d
			best = u
	if best != null:
		return best
	for b in buildings:
		if is_instance_valid(b) and not b.dead and not b.stats.is_marker and b.rect().has_point(point):
			return b
	for camp in camps:
		if not is_instance_valid(camp):
			continue
		var radius := 96.0
		if camp.has_method("inspect_radius"):
			radius = float(camp.inspect_radius())
		if camp.global_position.distance_to(point) <= radius:
			return camp
	return null


## 把弹道这类一次性节点加进世界
func add_effect(node: Node) -> Node:
	unit_root.add_child(node)
	return node
