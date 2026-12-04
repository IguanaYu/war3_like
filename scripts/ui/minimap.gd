extends Control
## 小地图（PR7）：整张地图缩成一块，画资源、建筑、单位、营地和镜头位置。左键点一下，镜头跳过去。
## 每 0.2 秒重画一次（放在 _process 里数时间，不依赖全局帧号）。

signal clicked(world_pos: Vector2)
signal camp_clicked(camp)

const REDRAW_SECONDS := 0.2
const SIZE := Vector2(200.0, 150.0)
const TEAM_COLORS := {0: Color(0.3, 0.6, 1.0), 1: Color(1.0, 0.3, 0.25), 2: Color(0.85, 0.75, 0.3)}

var camera: Camera2D = null
var _signal_command: Node
var _timer: float = 0.0
var _enemy_forecast: Dictionary = {}


func _init() -> void:
	custom_minimum_size = SIZE
	mouse_filter = Control.MOUSE_FILTER_STOP


## 关卡场景生成镜头之后调用
func setup(cam: Camera2D) -> void:
	camera = cam
	queue_redraw()


func set_ally_signal_source(command: Node) -> void:
	_signal_command = command


func set_enemy_forecast(forecast: Dictionary) -> void:
	_enemy_forecast = forecast
	queue_redraw()


## 世界坐标 -> 小地图上的点
func _to_map(world_pos: Vector2) -> Vector2:
	var r: Rect2 = World.map_rect
	return (world_pos - r.position) / r.size * size


func _process(delta: float) -> void:
	_timer -= delta
	if _timer <= 0.0:
		_timer = REDRAW_SECONDS
		queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var r: Rect2 = World.map_rect
		var world: Vector2 = event.position / size * r.size + r.position
		var camp = _pick_camp(event.position)
		if camp != null:
			camp_clicked.emit(camp)
			clicked.emit(camp.global_position)
		else:
			clicked.emit(world)
		accept_event()


## 营地标记命中：7 逻辑像素内最近的营地（V2-04，点营地图标打开查看卡）
func _pick_camp(pos: Vector2) -> Node:
	var nearest: Node = null
	var best := 7.0
	for camp in World.camps:
		if not is_instance_valid(camp):
			continue
		var d: float = _to_map(camp.global_position).distance_to(pos)
		if d <= best:
			best = d
			nearest = camp
	return nearest


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.07, 0.11, 0.06))
	var r: Rect2 = World.map_rect
	var scale := size / r.size
	for node in World.resource_nodes:
		if not is_instance_valid(node):
			continue
		var kind: String = node.resource_kind()
		var color := Color(0.12, 0.34, 0.12) if kind == "lumber" else (Color(0.95, 0.85, 0.3) if kind == "gold" else Color(0.42, 0.42, 0.42))
		var cells: Rect2 = PathGrid.cells_to_rect(node.cells)
		draw_rect(Rect2(_to_map(cells.position), cells.size * scale), color)
	for b in World.buildings:
		if not is_instance_valid(b) or b.dead:
			continue
		var rect: Rect2 = b.rect()
		var box := Rect2(_to_map(rect.position), rect.size * scale)
		var color: Color = TEAM_COLORS.get(b.player.team if b.player != null else 2, Color.GRAY)
		draw_rect(box, color)
		if b.stats.key == "or_v2_forward_post":
			_draw_enemy_diamond(box.get_center(), 4.2, color.lightened(0.25))
		if b.stats.is_main_hall:
			draw_rect(box.grow(1.5), Color.WHITE, false, 1.0)
	for u in World.units:
		if not is_instance_valid(u) or u.dead:
			continue
		var p := _to_map(u.global_position)
		if u.stats.kind == "hero":
			draw_circle(p, 2.8, Color.WHITE)
			draw_circle(p, 1.6, Color(0.2, 0.4, 1.0))
		else:
			var color: Color = TEAM_COLORS.get(u.player.team if u.player != null else 2, Color.GRAY)
			draw_circle(p, 1.2, color)
	for camp in World.camps:
		if not is_instance_valid(camp):
			continue
		var tier := String(camp.data.get("tier", ""))
		var color: Color = camp.KIND_COLORS.get(camp.kind, Color.WHITE)
		var dot := 4.0
		match tier:
			"light":
				color = Color(0.35, 1.0, 0.5)
				dot = 4.0
			"medium":
				color = Color(1.0, 0.7, 0.25)
				dot = 5.0
			"heavy":
				color = Color(1.0, 0.35, 0.25)
				dot = 6.0
		if camp.is_captured:
			if camp.captured_by != null:
				color = TEAM_COLORS.get(camp.captured_by.team, Color(0.85, 0.75, 0.3))
			else:
				color = Color(0.6, 0.6, 0.6)
		_draw_camp_marker(_to_map(camp.global_position), dot, color, tier, camp.is_captured)
	_draw_ally_signal_marker()
	_draw_enemy_forecast()
	if camera != null and is_instance_valid(camera):
		var half: Vector2 = camera.get_viewport().get_visible_rect().size * 0.5 / camera.zoom.x
		var camera_box := Rect2(_to_map(camera.global_position - half), half * 2.0 * scale)
		var visible_box := camera_box.intersection(Rect2(Vector2.ZERO, size))
		if visible_box.has_area():
			draw_rect(visible_box, Color(1, 1, 1, 0.7), false, 1.0)
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.5, 0.4, 0.22), false, 1.0)


func _draw_camp_marker(p: Vector2, radius: float, color: Color, tier: String, captured: bool) -> void:
	if captured:
		draw_line(p + Vector2(-2, -5), p + Vector2(-2, 5), color, 1.4)
		draw_colored_polygon(PackedVector2Array([p + Vector2(-2, -5), p + Vector2(5, -3), p + Vector2(-2, 0)]), color)
	elif tier == "medium" or tier == "heavy":
		var diamond := PackedVector2Array([
			p + Vector2(0, -radius), p + Vector2(radius, 0), p + Vector2(0, radius),
			p - Vector2(radius, 0), p + Vector2(0, -radius),
		])
		if tier == "heavy":
			draw_polyline(diamond, color, 1.4, true)
			draw_line(p + Vector2(0, -2), p + Vector2(0, 2), color, 1.0)
		else:
			draw_colored_polygon(diamond.slice(0, 4), color)
	else:
		draw_circle(p, radius, Color(color, 0.9))


func _draw_ally_signal_marker() -> void:
	if not is_instance_valid(_signal_command):
		return
	var signal_data: Dictionary = _signal_command.ally_signal_minimap_snapshot()
	if signal_data.is_empty():
		return
	var p := _to_map(signal_data["actual"])
	if signal_data["kind"] == "attack":
		var color := Color("#ff775f")
		draw_line(p - Vector2(0, 5), p + Vector2(0, 6), color, 1.8)
		draw_line(p + Vector2(-3, 2), p + Vector2(3, 2), color, 1.8)
	else:
		draw_colored_polygon(PackedVector2Array([
			p + Vector2(-4, -3), p + Vector2(4, -3), p + Vector2(3, 2),
			p + Vector2(0, 5), p + Vector2(-3, 2),
		]), Color("#68a9ff"))


func _draw_enemy_forecast() -> void:
	if _enemy_forecast.is_empty():
		return
	var points: PackedVector2Array = _enemy_forecast["route_points"]
	var color := Color(1.0, 0.4, 0.24, 0.9)
	for i in range(1, points.size()):
		draw_dashed_line(_to_map(points[i - 1]), _to_map(points[i]), color, 1.4, 3.5)
	_draw_enemy_diamond(_to_map(_enemy_forecast["source_pos"]), 5.0, color)
	draw_arc(_to_map(_enemy_forecast["target_pos"]), 7.0, 0.0, TAU, 20, color, 1.4)


func _draw_enemy_diamond(point: Vector2, radius: float, color: Color) -> void:
	draw_polyline(PackedVector2Array([point + Vector2(0.0, -radius), point + Vector2(radius, 0.0),
		point + Vector2(0.0, radius), point + Vector2(-radius, 0.0), point + Vector2(0.0, -radius)]), color, 1.2)
