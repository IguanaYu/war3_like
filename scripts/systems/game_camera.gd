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
@export var bottom_ui_px: float = 0.0         # 底部 HUD 条高度（PR7 设成实际值），镜头要避开它

var _dragging := false
var _drag_start_mouse := Vector2.ZERO
var _drag_start_cam := Vector2.ZERO
var _input_blocked_query = null


func _ready() -> void:
	make_current()
	get_viewport().get_window().focus_exited.connect(cancel_drag)


## 世界输入被门控时（暂停、蓝图模态等）拦截移动并复位拖拽（V2-04）
func set_input_blocked_query(query: Callable) -> void:
	_input_blocked_query = query


## 复位拖拽状态（暂停前、打开蓝图模态、窗口失焦时主动调用）
func cancel_drag() -> void:
	_dragging = false
	_drag_start_mouse = Vector2.ZERO
	_drag_start_cam = Vector2.ZERO


func _process(delta: float) -> void:
	if _input_blocked_query != null and _input_blocked_query.call():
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
	# 边缘滚动：鼠标必须在窗口内才算
	if enable_edge_scroll and not _dragging:
		var mouse := get_viewport().get_mouse_position()
		var size := get_viewport().get_visible_rect().size
		if mouse.x >= 0.0 and mouse.y >= 0.0 and mouse.x <= size.x and mouse.y <= size.y:
			if mouse.x < edge_margin:
				dir.x -= 1.0
			elif mouse.x > size.x - edge_margin:
				dir.x += 1.0
			if mouse.y < edge_margin:
				dir.y -= 1.0
			elif mouse.y > size.y - edge_margin:
				dir.y += 1.0
	if dir != Vector2.ZERO:
		position += dir.normalized() * camera_speed * delta / zoom.x
	if _dragging:
		position = _drag_start_cam - (get_viewport().get_mouse_position() - _drag_start_mouse) / zoom.x
	_clamp_to_map()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("camera_drag"):
		_dragging = true
		_drag_start_mouse = get_viewport().get_mouse_position()
		_drag_start_cam = position
	elif event.is_action_released("camera_drag"):
		_dragging = false
	elif event.is_action_pressed("zoom_in"):
		_set_zoom(zoom.x + zoom_step)
	elif event.is_action_pressed("zoom_out"):
		_set_zoom(zoom.x - zoom_step)


## 镜头直接跳到某点（空格回英雄、小地图点击）
func jump_to(world_pos: Vector2) -> void:
	position = world_pos
	_clamp_to_map()


func _set_zoom(value: float) -> void:
	var z := clampf(value, min_zoom, max_zoom)
	zoom = Vector2(z, z)
	_clamp_to_map()


## 不让镜头跑出地图；地图比屏幕还小时居中。底部 HUD 条要算进去
func _clamp_to_map() -> void:
	var bounds := World.map_rect
	var half := get_viewport().get_visible_rect().size * 0.5 / zoom.x
	var min_pos := bounds.position + half
	var max_pos := bounds.end - half
	# 镜头往下多走 bottom_ui_px / zoom，地图底边才会抬到 HUD 条上方
	max_pos.y += bottom_ui_px / zoom.x
	if min_pos.x > max_pos.x:
		min_pos.x = bounds.get_center().x
		max_pos.x = min_pos.x
	if min_pos.y > max_pos.y:
		min_pos.y = bounds.get_center().y + bottom_ui_px / zoom.x * 0.5
		max_pos.y = min_pos.y
	position = position.clamp(min_pos, max_pos)
