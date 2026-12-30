extends "res://tests/support/test_case.gd"
## 验证战场上可见的位置、落点、镜框和镜头边缘使用同一个范围。

const GameCamera := preload("res://scripts/systems/game_camera.gd")
const HeroCommand := preload("res://scripts/systems/hero_command.gd")

var camera: GameCamera
var original_size: Vector2i
var original_map: Rect2


func setup() -> void:
	original_size = tree.root.size
	original_map = World.map_rect
	tree.root.size = Vector2i(1280, 720)
	World.map_rect = Rect2(128, 64, 2560, 1920)
	camera = GameCamera.new()
	camera.bottom_ui_px = 128.0
	camera.enable_edge_scroll = false
	tree.root.add_child(camera)


func teardown() -> void:
	super.teardown()
	camera.free()
	tree.root.size = original_size
	World.map_rect = original_map


func test_projection_matches_battle_rect_at_each_zoom() -> void:
	eq(camera.view_rect(), Rect2(0, 0, 1280, 592), "底栏以上是完整战场")
	for factor in [0.5, 1.0, 2.0]:
		camera._set_zoom(factor)
		camera.jump_to(World.map_rect.get_center())
		var transform := tree.root.get_canvas_transform()
		var battle := camera.view_rect()
		var visible_world := camera.view_world_rect()
		near((transform * visible_world.get_center()).distance_to(battle.get_center()), 0.0, 0.1, "世界中心投影到战场中心")
		near((transform * visible_world.position).distance_to(battle.position), 0.0, 0.1, "镜框起点对应战场顶边")
		near((transform * visible_world.end).distance_to(battle.end), 0.0, 0.1, "镜框终点对应战场底边")
		camera.jump_to(World.map_rect.end)
		near(camera.view_world_rect().end.distance_to(World.map_rect.end), 0.0, 0.1, "可推到地图右下边缘")


func test_new_window_size_and_small_map_update_camera() -> void:
	tree.root.size = Vector2i(1024, 768)
	await frames(2)
	var battle := camera.view_rect()
	near(tree.root.get_visible_rect().end.y - battle.end.y, 128.0, 0.1, "窗口变高时仍留出 128 逻辑像素")
	ok(battle.size.y > 592.0, "变高后战场变高")
	World.map_rect = Rect2(250, 350, 500, 400)
	camera.jump_to(World.map_rect.end)
	eq(camera.view_world_rect().get_center(), World.map_rect.get_center(), "地图小于战场时在两个方向居中")
	var projected_center := tree.root.get_canvas_transform() * World.map_rect.get_center()
	near(projected_center.distance_to(battle.get_center()), 0.0, 0.1, "小地图也居中显示在战场里")


func test_bottom_controls_do_not_send_world_input() -> void:
	camera.jump_to(World.map_rect.get_center())
	var lower_edge := Vector2(640.0, camera.view_rect().end.y)
	eq(camera._edge_scroll_direction(lower_edge - Vector2(0, 1)), Vector2.DOWN, "战场底边内侧可以向下滚动")
	eq(camera._edge_scroll_direction(lower_edge), Vector2.ZERO, "底栏第一像素不滚动")
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	wheel.position = lower_edge
	camera._unhandled_input(wheel)
	eq(camera.zoom, Vector2.ONE, "底栏不缩放")
	wheel.position.y -= 1.0
	camera._unhandled_input(wheel)
	ok(camera.zoom.x > 1.0, "战场内仍然可以缩放")
	var drag := InputEventMouseButton.new()
	drag.button_index = MOUSE_BUTTON_MIDDLE
	drag.pressed = true
	drag.position = lower_edge
	camera._unhandled_input(drag)
	ok(not camera._dragging, "底栏不能开始拖拽")
	drag.position.y -= 1.0
	camera._unhandled_input(drag)
	ok(camera._dragging, "在战场可以开始拖拽")
	drag.position = lower_edge
	drag.pressed = false
	camera._input(drag)
	ok(not camera._dragging, "拖拽到 GUI 上松手也会结束")

	var command := HeroCommand.new()
	tree.root.add_child(command)
	var signals: Array[Vector2] = []
	command.setup_context(func() -> bool: return false,
		func(_kind: String, point: Vector2) -> Dictionary:
			signals.append(point)
			return {"status": "rejected"})
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.alt_pressed = true
	click.pressed = true
	click.position = lower_edge
	command._unhandled_input(click)
	ok(signals.is_empty(), "底栏鼠标输入不发送地图指令")
	click.position.y -= 1.0
	command._unhandled_input(click)
	eq(signals.size(), 1, "贴底战场仍可发送地图指令")
	if signals.size() == 1:
		var point := tree.root.get_canvas_transform() * signals[0]
		near(point.distance_to(click.position), 0.0, 0.1, "贴底点击换算为同一个可见世界位置")
	command.free()
