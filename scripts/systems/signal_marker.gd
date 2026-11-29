extends Node2D
## 信号标记：玩家给 AI 队友发"进攻此处 / 防守此处"时，在地上画一个扩散后消失的圈。
## 用 SignalMarkerScript.new() 创建，setup() 之后用 World.add_effect() 加进世界。

const LIFETIME := 1.4

var _color := Color.GREEN
var _age: float = 0.0


## kind = "attack"（绿）/ "defend"（红）
func setup(world_pos: Vector2, kind: String) -> void:
	global_position = world_pos
	_color = Color(0.3, 1.0, 0.45) if kind == "attack" else Color(1.0, 0.35, 0.25)


func _process(delta: float) -> void:
	_age += delta
	if _age >= LIFETIME:
		queue_free()
		return
	queue_redraw()


func _draw() -> void:
	var t := _age / LIFETIME
	var alpha: float = 1.0 - t
	# 外圈扩散，内圈固定
	draw_arc(Vector2.ZERO, 30.0 + 70.0 * t, 0.0, TAU, 40, Color(_color.r, _color.g, _color.b, alpha * 0.9), 3.0)
	draw_arc(Vector2.ZERO, 22.0, 0.0, TAU, 32, Color(_color.r, _color.g, _color.b, alpha), 2.0)
	draw_line(Vector2(-30, 0), Vector2(30, 0), Color(_color.r, _color.g, _color.b, alpha), 2.0)
	draw_line(Vector2(0, -30), Vector2(0, 30), Color(_color.r, _color.g, _color.b, alpha), 2.0)
