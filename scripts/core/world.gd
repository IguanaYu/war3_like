extends Node
## 世界注册表（autoload：World）。所有势力，以及它们拥有的单位、建筑、资源点都登记在这里，
## 提供"谁和谁敌对""谁离谁最近"这类全局查询。生成 / 受伤 / 死亡的信号也从这里发出。
##
## 阵营：TEAM_ALLY = 友方（AI 队友 + 玩家英雄），TEAM_ENEMY = 敌方，TEAM_NEUTRAL = 野怪（见谁都打）。

signal unit_spawned(unit: Node)
signal unit_damaged(unit: Node, amount: float, source: Node)
signal unit_died(unit: Node, killer: Node)
signal building_spawned(building: Node)
signal building_completed(building: Node)
signal building_damaged(building: Node, amount: float, source: Node)
signal building_died(building: Node, killer: Node)

const UnitScript := preload("res://scripts/units/unit.gd")
const UNIT_SCENE := preload("res://scenes/units/unit.tscn")

const TEAM_ALLY := 0
const TEAM_ENEMY := 1
const TEAM_NEUTRAL := 2

var players: Array = []            # PlayerState
var units: Array = []              # 存活单位（含工人、英雄）
var buildings: Array = []          # 存活建筑（含建造中）
var resource_nodes: Array = []     # 金矿和树
var map_rect: Rect2 = Rect2(0, 0, 2560, 1920)
var unit_root: Node2D              # 所有单位挂在这下面（开了 y 排序，下面的挡住上面的）
var rng := RandomNumberGenerator.new()


func _ready() -> void:
	# 固定种子：同样的操作得到同样的随机结果，无头模拟才可复现
	rng.seed = 20261128
	unit_root = Node2D.new()
	unit_root.name = "UnitRoot"
	unit_root.y_sort_enabled = true
	add_child(unit_root)


## 清空整个世界。测试之间、重开关卡时调用。
## immediate = true 会立刻释放节点（只能在测试或关卡切换时用，不能在这些节点自己的回调里用）。
func reset(immediate: bool = true) -> void:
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
	players = []
	# 清掉残留的节点（尸体等）
	for child in unit_root.get_children().duplicate():
		if is_instance_valid(child):
			if immediate:
				child.free()
			else:
				child.queue_free()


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


## 两个势力是否敌对。不同阵营就敌对，所以野怪对双方都敌对
func is_hostile(a: PlayerState, b: PlayerState) -> bool:
	return a != null and b != null and a.team != b.team


# ---------------------------------------------------------------------------
# 生成
# ---------------------------------------------------------------------------

## 生成一个单位并登记。script_override 用来把基类换成工人 / 英雄脚本。
## pos 被别的单位占着或落在障碍里时，会挪到最近的空位。
func spawn_unit(stats_key: String, owner_player: PlayerState, pos: Vector2, script_override: GDScript = null) -> UnitScript:
	var unit: UnitScript = UNIT_SCENE.instantiate()
	if script_override != null:
		unit.set_script(script_override)
	unit.setup(stats_key, owner_player)
	unit.global_position = find_free_spot(pos, unit.stats.radius)
	unit_root.add_child(unit)
	return unit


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
# 登记（单位在 _ready 里登记，销毁时注销）
# ---------------------------------------------------------------------------

func register_unit(unit: Node) -> void:
	if units.has(unit):
		return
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
