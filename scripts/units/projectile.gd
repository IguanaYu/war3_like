extends Node2D
## 弹道：远程单位和防御塔的攻击。追踪目标飞行，命中时结算伤害；目标死了就消失。
## 由 Unit / Building 创建：先 setup()，再用 World.add_effect() 加进场景。

var target: Node2D
var damage: float = 0.0
var attack_type: String = "normal"
var source: Node = null
var speed: float = 600.0


## from 是出手位置；target_node 要有 hit_point()、take_damage()、dead
func setup(from: Vector2, target_node: Node2D, dmg: float, atk_type: String, source_node: Node, speed_px: float) -> void:
	global_position = from
	target = target_node
	damage = dmg
	attack_type = atk_type
	source = source_node
	speed = speed_px


func _physics_process(delta: float) -> void:
	if target == null or not is_instance_valid(target) or target.dead:
		queue_free()
		return
	var tp: Vector2 = target.hit_point(global_position)
	var step := speed * delta
	if global_position.distance_to(tp) <= step + 4.0:
		# 出手的人可能已经死了（比如塔被拆了），伤害照样结算，只是没有来源
		var from_source: Node = source if is_instance_valid(source) else null
		target.take_damage(damage, from_source, attack_type)
		queue_free()
		return
	global_position += (tp - global_position).normalized() * step
	queue_redraw()


## 占位画法：一条短线加一个亮点（PR9 换成真正的箭矢 / 子弹贴图）
func _draw() -> void:
	draw_line(Vector2.ZERO, Vector2(-12, 0), Color(1.0, 0.95, 0.6, 0.8), 2.0)
	draw_circle(Vector2.ZERO, 3.0, Color(1.0, 0.9, 0.5))
