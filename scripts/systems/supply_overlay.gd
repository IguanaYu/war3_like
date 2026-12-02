extends Node2D
## 补给显示层（V2-02）：画友军基地的实际补给范围圈，以及未拾取的野外补给袋标记。
## 挂在 Main 下，世界空间。纯显示，不拦截任何点击。

var sustain: Node = null


func _init() -> void:
	z_index = 3   # 画在单位上面、特效下面，线和十字不挡单位


func setup(sustain_node: Node) -> void:
	sustain = sustain_node


func _process(_delta: float) -> void:
	queue_redraw()


func _draw() -> void:
	if sustain == null or not is_instance_valid(sustain):
		return
	var circle: Dictionary = sustain.get_base_supply_circle()
	if circle["valid"]:
		var center: Vector2 = circle["center"] - global_position
		var radius: float = circle["radius"]
		var color := Color(0.35, 0.85, 0.85, 0.22)
		var hero = sustain.hero
		if hero != null and is_instance_valid(hero) and not hero.dead \
				and hero.global_position.distance_to(circle["center"]) <= radius:
			color.a = 0.5   # 入圈提高透明度
		draw_arc(center, radius, 0.0, TAU, 64, color, 2.0)
	for sid in sustain._field_sources:
		var src: Dictionary = sustain._field_sources[sid]
		if src.get("claimed", false):
			continue
		_draw_supply_bag(src["pos"] - global_position)


## 十字补给袋标记（不拦常规世界点击）
func _draw_supply_bag(pos: Vector2) -> void:
	var c := Color(0.95, 0.85, 0.3, 0.9)
	draw_line(pos + Vector2(-8.0, -8.0), pos + Vector2(8.0, 8.0), c, 3.0)
	draw_line(pos + Vector2(-8.0, 8.0), pos + Vector2(8.0, -8.0), c, 3.0)
	draw_circle(pos, 9.0, Color(0.0, 0.0, 0.0, 0.5), false, 1.0)
