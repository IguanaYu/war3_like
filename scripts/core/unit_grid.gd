extends Node
## 单位空间哈希（autoload：UnitGrid）。每个物理帧按 World.units 重建一次。
## 邻域查询用它，不要在每帧的逻辑里 get_nodes_in_group。
## 注册顺序：autoload 的 _physics_process 用 -900 的优先级先跑，
## 保证单位在 _physics_process 里查到的是本帧的快照（GameClock 是 -1000，更早）。

const CELL := 64.0

var _cells: Dictionary = {}    # Vector2i -> Array[Unit]


func _ready() -> void:
	process_physics_priority = -900


func _physics_process(_delta: float) -> void:
	rebuild()


func rebuild() -> void:
	_cells.clear()
	for u in World.units:
		if is_instance_valid(u) and not u.dead:
			register(u)


func register(unit) -> void:
	var cell := Vector2i(int(floor(unit.global_position.x / CELL)), int(floor(unit.global_position.y / CELL)))
	if not _cells.has(cell):
		_cells[cell] = []
	_cells[cell].append(unit)


## 返回覆盖 pos、半径 radius 范围内所有格子里面的单位（格子级粗筛，
## 调用方需要自己再做精确距离判断和过滤）。
func query(pos: Vector2, radius: float) -> Array:
	var result: Array = []
	var min_c := Vector2i(int(floor((pos.x - radius) / CELL)), int(floor((pos.y - radius) / CELL)))
	var max_c := Vector2i(int(floor((pos.x + radius) / CELL)), int(floor((pos.y + radius) / CELL)))
	for x in range(min_c.x, max_c.x + 1):
		for y in range(min_c.y, max_c.y + 1):
			var bucket = _cells.get(Vector2i(x, y))
			if bucket != null:
				result.append_array(bucket)
	return result


func _world_to_cell(pos: Vector2) -> Vector2i:
	return Vector2i(int(floor(pos.x / CELL)), int(floor(pos.y / CELL)))
