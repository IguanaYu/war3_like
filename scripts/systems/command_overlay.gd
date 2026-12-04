extends Node2D
## 命令标记绘制（V2-04）：读 HeroCommand 的快照，画移动箭头、攻击移动准星 / 菱形、
## 攻击锁定括号、拒绝叉、部分可达叉、友军信号和查看对象高亮。只读，不拦截输入。

const COLOR_MOVE := Color("#52e6b3")
const COLOR_ATTACK_MOVE := Color("#ffc16b")
const COLOR_ATTACK := Color("#ff775f")
const COLOR_REJECT := Color("#ff6570")
const COLOR_ALLY := Color(0.25, 0.55, 1.0)
const COLOR_ENEMY := Color(1.0, 0.25, 0.2)
const COLOR_NEUTRAL := Color(0.85, 0.75, 0.3)

var command: Node = null


func _init() -> void:
	z_index = 6   # 高于地表圈，低于 HUD（CanvasLayer 10）


func setup(command_node: Node) -> void:
	command = command_node


func _process(_delta: float) -> void:
	queue_redraw()


func _draw() -> void:
	if command == null or not is_instance_valid(command):
		return
	_draw_targeting(command.targeting_snapshot())
	var marker: Dictionary = command.command_marker_snapshot()
	if not marker.is_empty():
		_draw_command_marker(marker)
	var ally: Dictionary = command.ally_signal_marker_snapshot()
	if not ally.is_empty():
		_draw_ally_signal(ally)
	var inspected = command.get_inspected_target()
	if inspected != null and is_instance_valid(inspected):
		_draw_inspected(inspected)


func _scale() -> float:
	var cam := get_viewport().get_camera_2d()
	return 1.0 / cam.zoom.x if cam != null else 1.0


func _draw_command_marker(marker: Dictionary) -> void:
	var kind: String = String(marker.get("kind", ""))
	var actual: Vector2 = marker.get("actual", Vector2.ZERO)
	var requested: Vector2 = marker.get("requested", Vector2.ZERO)
	var status: String = String(marker.get("status", "accepted"))
	var p: Vector2 = to_local(actual)
	var s := _scale()
	if status == "rejected":
		if actual.is_finite() and World.map_rect.has_point(actual):
			_draw_cross(p, COLOR_REJECT, 10.0 * s)
		return
	match kind:
		"move":
			_draw_arrow(p, COLOR_MOVE, 16.0 * s)
			draw_arc(p, 14.0 * s, 0.0, TAU, 24, Color(COLOR_MOVE.r, COLOR_MOVE.g, COLOR_MOVE.b, 0.8), 2.0 * s)
			if status == "partial":
				_draw_cross(to_local(requested), COLOR_REJECT, 9.0 * s)
		"attack_move":
			_draw_diamond(p, COLOR_ATTACK_MOVE, 13.0 * s)
			if status == "partial":
				_draw_cross(to_local(requested), COLOR_REJECT, 9.0 * s)
		"attack":
			if marker.has("rect"):
				var rect: Rect2 = marker["rect"]
				draw_rect(Rect2(to_local(rect.position), rect.size).grow(4.0 * s), COLOR_ATTACK, false, 2.0 * s)
			else:
				_draw_lock_brackets(p, COLOR_ATTACK, 16.0 * s)
		"stop":
			draw_rect(Rect2(p - Vector2.ONE * 7.0 * s, Vector2.ONE * 14.0 * s), COLOR_MOVE, false, 2.0 * s)
		"hold":
			_draw_shield(p, COLOR_ALLY, 12.0 * s)
		_:
			pass


func _draw_targeting(targeting: Dictionary) -> void:
	var s := _scale()
	if targeting.get("mode") == "attack_move":
		_draw_lock_brackets(to_local(get_global_mouse_position()), COLOR_ATTACK_MOVE, 12.0 * s)
		return
	if targeting.get("mode") != "skill":
		return
	var origin := to_local(targeting["origin"])
	var cursor := to_local(targeting["cursor"])
	var color := COLOR_MOVE if targeting["valid"] else COLOR_REJECT
	var cast_range: float = targeting["range"]
	var radius: float = targeting["radius"]
	if cast_range > 0.0:
		draw_arc(origin, cast_range, 0.0, TAU, 80, Color(color, 0.55), 2.0 * s, true)
	match targeting["target_kind"]:
		"point":
			draw_circle(cursor, radius, Color(color, 0.16))
			draw_arc(cursor, radius, 0.0, TAU, 48, color, 2.0 * s, true)
		"ally", "enemy":
			if targeting["target_kind"] == "ally" and radius > 0.0:
				draw_arc(origin, radius, 0.0, TAU, 64, Color(color, 0.55), 2.0 * s, true)
			var target = targeting["target"]
			if is_instance_valid(target):
				_draw_inspected(target, color)
			else:
				_draw_cross(cursor, COLOR_REJECT, 8.0 * s)


func _draw_arrow(center: Vector2, color: Color, r: float) -> void:
	draw_line(center - Vector2(r, 0.0), center + Vector2(r, 0.0), color, 2.0)
	draw_line(center + Vector2(r, 0.0), center + Vector2(r * 0.4, -r * 0.5), color, 2.0)
	draw_line(center + Vector2(r, 0.0), center + Vector2(r * 0.4, r * 0.5), color, 2.0)
	draw_arc(center, r * 0.9, 0.0, TAU, 24, Color(color.r, color.g, color.b, 0.7), 1.5)


func _draw_diamond(center: Vector2, color: Color, r: float) -> void:
	var top := center + Vector2(0.0, -r)
	var right := center + Vector2(r, 0.0)
	var bottom := center + Vector2(0.0, r)
	var left := center + Vector2(-r, 0.0)
	draw_line(top, right, color, 2.0)
	draw_line(right, bottom, color, 2.0)
	draw_line(bottom, left, color, 2.0)
	draw_line(left, top, color, 2.0)
	# 中间的剑
	draw_line(center, center + Vector2(0.0, -r * 0.9), color, 1.5)


func _draw_lock_brackets(center: Vector2, color: Color, r: float) -> void:
	draw_line(center + Vector2(-r, -r), center + Vector2(-r * 0.4, -r), color, 2.0)
	draw_line(center + Vector2(-r, -r), center + Vector2(-r, -r * 0.4), color, 2.0)
	draw_line(center + Vector2(r, -r), center + Vector2(r * 0.4, -r), color, 2.0)
	draw_line(center + Vector2(r, -r), center + Vector2(r, -r * 0.4), color, 2.0)
	draw_line(center + Vector2(-r, r), center + Vector2(-r * 0.4, r), color, 2.0)
	draw_line(center + Vector2(-r, r), center + Vector2(-r, r * 0.4), color, 2.0)
	draw_line(center + Vector2(r, r), center + Vector2(r * 0.4, r), color, 2.0)
	draw_line(center + Vector2(r, r), center + Vector2(r, r * 0.4), color, 2.0)


func _draw_cross(center: Vector2, color: Color, r: float) -> void:
	draw_line(center - Vector2(r, r), center + Vector2(r, r), color, 2.0)
	draw_line(center - Vector2(r, -r), center + Vector2(r, -r), color, 2.0)


func _draw_ally_signal(ally: Dictionary) -> void:
	var kind: String = String(ally.get("kind", ""))
	var status: String = String(ally.get("status", ""))
	var actual: Vector2 = ally.get("actual", ally.get("requested", Vector2.ZERO))
	var p: Vector2 = to_local(actual)
	var s := _scale()
	if status == "rejected":
		if actual.is_finite() and World.map_rect.has_point(actual):
			_draw_cross(p, COLOR_REJECT, 11.0 * s)
		return
	var color: Color = COLOR_ATTACK if kind == "attack" else COLOR_ALLY
	if kind == "attack":
		_draw_sword(p, color, 14.0 * s)
	else:
		_draw_shield(p, color, 12.0 * s)


func _draw_sword(center: Vector2, color: Color, r: float) -> void:
	draw_line(center + Vector2(0.0, -r), center + Vector2(0.0, r), color, 2.5)
	draw_line(center + Vector2(-r * 0.5, r * 0.4), center + Vector2(r * 0.5, r * 0.4), color, 2.5)


func _draw_shield(center: Vector2, color: Color, r: float) -> void:
	var pts := PackedVector2Array([
		center + Vector2(0.0, -r), center + Vector2(r, -r * 0.5), center + Vector2(r * 0.6, r),
		center + Vector2(0.0, r * 0.8), center + Vector2(-r * 0.6, r), center + Vector2(-r, -r * 0.5),
	])
	draw_colored_polygon(pts, Color(color.r, color.g, color.b, 0.35))
	draw_polyline(pts, color, 2.0)


func _draw_inspected(target, override_color: Color = Color.TRANSPARENT) -> void:
	var color := override_color if override_color.a > 0.0 else COLOR_NEUTRAL
	if override_color.a == 0.0 and target.get("player") != null:
		if target.player.team == 0:
			color = COLOR_ALLY
		elif target.player.team == 1:
			color = COLOR_ENEMY
	var s := _scale()
	if target is Node2D and target.get("stats") != null and target.stats is UnitStats:
		var p: Vector2 = to_local(target.global_position)
		draw_arc(p, target.stats.radius + 6.0 * s, 0.0, TAU, 32, color, 2.0 * s)
	elif target.has_method("rect"):
		var r: Rect2 = target.rect()
		var box := Rect2(to_local(r.position), r.size)
		draw_rect(box.grow(2.0 * s), color, false, 2.0)
	elif target.has_method("global_position") or "global_position" in target:
		var p: Vector2 = to_local(target.global_position)
		draw_arc(p, 14.0 * s, 0.0, TAU, 32, color, 2.0)
