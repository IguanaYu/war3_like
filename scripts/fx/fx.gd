extends RefCounted
## 特效的入口（PR9）。想要什么效果就调一个函数，它会造一个节点加进世界、到时间自己消失：
##   Fx.ring(位置, 半径, 颜色, 秒数)              扩散的圈
##   Fx.burst(位置, 颜色, 点数, 秒数, 飞多远)       飞散的小点
##   Fx.text(位置, 文字, 颜色)                      往上飘的字
##   Fx.bolt(起点, 终点, 颜色, 秒数, 到点回调)       飞过去的光点
## 几种常用的颜色也在这里。无头测试里节点照常生成和释放，只是不画。

const EffectScript := preload("res://scripts/fx/effect.gd")

const ICE := Color(0.6, 0.85, 1.0)
const HOLY := Color(1.0, 0.9, 0.5)
const HEAL := Color(0.45, 1.0, 0.55)
const SLOW := Color(0.5, 0.75, 1.0)
const BLOOD := Color(1.0, 0.35, 0.3)
const TELEPORT := Color(0.8, 0.6, 1.0)
const DAMAGE := Color(1.0, 1.0, 1.0)

static func ring(pos: Vector2, radius: float, color: Color, seconds: float = 0.5) -> Node2D:
	var e: Node2D = EffectScript.new()
	e.kind = EffectScript.Kind.RING
	e.radius = radius
	e.color = color
	e.lifetime = seconds
	return _add(e, pos, 2)


static func burst(pos: Vector2, color: Color, count: int = 12, seconds: float = 0.5, reach: float = 60.0) -> Node2D:
	var e: Node2D = EffectScript.new()
	e.kind = EffectScript.Kind.BURST
	e.color = color
	e.dot_count = count
	e.radius = reach
	e.lifetime = seconds
	return _add(e, pos, 2)


static func text(pos: Vector2, text: String, color: Color = DAMAGE) -> Node2D:
	var e: Node2D = EffectScript.new()
	e.kind = EffectScript.Kind.TEXT
	e.text = text
	e.color = color
	e.lifetime = 0.9
	return _add(e, pos, 4)


static func bolt(from: Vector2, to: Vector2, color: Color, seconds: float = 0.15, on_arrive: Callable = Callable()) -> Node2D:
	var e: Node2D = EffectScript.new()
	e.kind = EffectScript.Kind.BOLT
	e.from = from
	e.to = to
	e.color = color
	e.lifetime = seconds
	e.on_arrive = on_arrive
	return _add(e, Vector2.ZERO, 3)


## 加进世界的单位层里，z 越大越靠上：单位是 0
static func _add(effect: Node2D, pos: Vector2, z: int) -> Node2D:
	effect.global_position = pos
	effect.z_index = z
	World.add_effect(effect)
	return effect
