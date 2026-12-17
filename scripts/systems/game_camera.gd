extends Camera2D
## 镜头：方向键平移、屏幕边缘滚动、中键拖拽、滚轮缩放、不跑出地图。
## 做法沿用旧工程 godot_rts_start 的 scripts/systems/game_camera.gd，
## 改成直接挂在 Camera2D 上、自己处理输入，不再依赖 main.gd 每帧调用。

@export var camera_speed: float = 700.0       # 每秒移动的像素（按 zoom = 1 算）
@export var edge_margin: float = 24.0         # 鼠标离屏幕边缘多少像素开始滚动
@export var enable_edge_scroll: bool = true
@export var zoom_step: float = 0.15
@export var min_zoom: float = 0.5
@export var max_zoom: float = 2.0
@export var bottom_ui_px: float = 0.0         # 视口中留给底栏的逻辑像素

var _dragging := false
var _drag_start_mouse := Vector2.ZERO
var _drag_start_cam := Vector2.ZERO
var _input_blocked_query = null


func _ready() -> void:
	make_current()
	var viewport := get_viewport()
	viewport.get_window().focus_exited.connect(cancel_drag)
	viewport.size_changed.connect(_update_view)
	_update_view()


## 世界输入被门控时（暂停、蓝图模态等）拦截移动并复位拖拽（V2-04）
func set_input_blocked_query(query: Callable) -> void:
	_input_blocked_query = query


## 复位拖拽状态（暂停前、打开蓝图模态、窗口失焦时主动调用）
func cancel_drag() -> void:
	_dragging = false
	_drag_start_mouse = Vector2.ZERO
	_drag_start_cam = Vector2.ZERO


func _process(delta: float) -> void:
	if _world_input_blocked():
		if _dragging:
			cancel_drag()
		return
	var dir := Vector2.ZERO
	if Input.is_action_pressed("camera_left"):
		dir.x -= 1.0
	if Input.is_action_pressed("camera_right"):
		dir.x += 1.0
	if Input.is_action_pressed("camera_up"):
		dir.y -= 1.0
	if Input.is_action_pressed("camera_down"):
		dir.y += 1.0
	var mouse := get_viewport().get_mouse_position()
	if enable_edge_scroll and not _dragging:
		dir += _edge_scroll_direction(mouse)
	if dir != Vector2.ZERO:
		global_position += dir.normalized() * camera_speed * delta / zoom.x
	if _dragging:
		if view_rect().has_point(mouse):
			global_position = _drag_start_cam - (mouse - _drag_start_mouse) / zoom
		else:
			cancel_drag()
	_update_view()


func _world_input_blocked() -> bool:
	return _input_blocked_query != null and _input_blocked_query.call()


func _edge_scroll_direction(mouse: Vector2) -> Vector2:
	var battle := view_rect()
	if not battle.has_point(mouse):
		return Vector2.ZERO
	var dir := Vector2.ZERO
	if mouse.x < battle.position.x + edge_margin:
		dir.x = -1.0
	elif mouse.x > battle.end.x - edge_margin:
		dir.x = 1.0
	if mouse.y < battle.position.y + edge_margin:
		dir.y = -1.0
	elif mouse.y > battle.end.y - edge_margin:
		dir.y = 1.0
	return dir


## 松开中键时，即使鼠标在底栏、事件被 GUI 消费，也要结束拖拽。
func _input(event: InputEvent) -> void:
	if _dragging and event.is_action_released("camera_drag"):
		cancel_drag()


func _unhandled_input(event: InputEvent) -> void:
	if _world_input_blocked():
		return
	if event is InputEventMouse and not view_rect().has_point(event.position):
		return
	if event.is_action_pressed("camera_drag"):
		_dragging = true
		_drag_start_mouse = get_viewport().get_mouse_position()
		_drag_start_cam = global_position
	elif event.is_action_pressed("zoom_in"):
		_set_zoom(zoom.x + zoom_step)
	elif event.is_action_pressed("zoom_out"):
		_set_zoom(zoom.x - zoom_step)


## 镜头直接跳到某点（空格回英雄、小地图点击）
func jump_to(world_pos: Vector2) -> void:
	global_position = world_pos
	_update_view()
	force_update_scroll()


func _set_zoom(value: float) -> void:
	var z := clampf(value, min_zoom, max_zoom)
	zoom = Vector2(z, z)
	_update_view()
	force_update_scroll()


## 根视口逻辑坐标中的战场范围。底栏不接收世界鼠标输入。
func view_rect() -> Rect2:
	var rect := get_viewport().get_visible_rect()
	rect.size.y = maxf(0.0, rect.size.y - bottom_ui_px)
	return rect


## 战场当前可见的世界矩形，供小地图使用。
func view_world_rect() -> Rect2:
	var extent := view_rect().size / zoom
	return Rect2(global_position - extent * 0.5, extent)


func _update_view() -> void:
	var battle := view_rect()
	# Camera2D 以整个视口为中心。把投影向上移，让节点位置落在战场中央。
	offset = (get_viewport().get_visible_rect().get_center() - battle.get_center()) / zoom
	# 地图比战场小时在该轴上居中。
	var bounds := World.map_rect
	var half := battle.size * 0.5 / zoom
	var min_pos := bounds.position + half
	var max_pos := bounds.end - half
	if min_pos.x > max_pos.x:
		min_pos.x = bounds.get_center().x
		max_pos.x = min_pos.x
	if min_pos.y > max_pos.y:
		min_pos.y = bounds.get_center().y
		max_pos.y = min_pos.y
	global_position = global_position.clamp(min_pos, max_pos)
