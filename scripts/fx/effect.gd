extends Node2D
## 一次性特效节点（PR9）。四种：
##   ring   从 0 扩散到 radius 的圈，边扩散边变淡
##   burst  count 个小点从中心飞散、变小、变淡
##   text   一行字往上飘、变淡（伤害数字、"+60"、"升级！"）
##   bolt   一个光点从 from 飞到 to，带一条短尾巴
## 全是程序画的，没有贴图。时间走完自己释放，到点的回调（bolt 的 on_arrive）会被调用。
## 用 scripts/fx/fx.gd 的静态函数生成，不要直接 new。逻辑在 _process 里走真实 delta，
## 暂停时跟着场景树一起停；测试里 --fixed-fps 60 时和逻辑同速。

enum Kind { RING, BURST, TEXT, BOLT }

const FONT_SIZE := 16
const TEXT_RISE := 44.0

var kind: int = Kind.RING
var color := Color.WHITE
var radius: float = 60.0          # ring：最后的半径；burst：飞多远；text：不用
var lifetime: float = 0.5
var text := ""
var from := Vector2.ZERO          # bolt 的起点和终点（世界坐标）
var to := Vector2.ZERO
var on_arrive: Callable = Callable()   # bolt 到点时调用，可以不设
var dot_count: int = 12

var _age: float = 0.0
var _angles: Array[float] = []


func _process(delta: float) -> void:
	_age += delta
	if _age >= lifetime:
		if kind == Kind.BOLT and on_arrive.is_valid():
			on_arrive.call()
		queue_free()
		return
	queue_redraw()


func _draw() -> void:
	var t: float = clampf(_age / lifetime, 0.0, 1.0)
	match kind:
		Kind.RING:
			var eased := 1.0 - (1.0 - t) * (1.0 - t)
			draw_arc(Vector2.ZERO, maxf(radius * eased, 1.0), 0.0, TAU, 48, Color(color.r, color.g, color.b, 1.0 - t), 3.0)
		Kind.BURST:
			if _angles.is_empty():
				for i in dot_count:
					_angles.append(TAU * float(i) / float(dot_count) + float(i % 3) * 0.21)
			for a in _angles:
				var dir := Vector2.from_angle(a)
				var p := dir * radius * t * (1.0 - 0.4 * t)
				draw_circle(p, 3.5 * (1.0 - t) + 0.5, Color(color.r, color.g, color.b, 1.0 - t))
		Kind.TEXT:
			# draw_string 按给定的宽度居中，所以起点要往左挪半个宽度才是以自己为中心
			var p := Vector2(-100.0, -TEXT_RISE * t)
			var alpha := 1.0 if t < 0.6 else 1.0 - (t - 0.6) / 0.4
			# 描边：压在地图和单位上都看得清
			for off in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
				draw_string(ThemeDB.fallback_font, p + off, text, HORIZONTAL_ALIGNMENT_CENTER, 200.0, FONT_SIZE, Color(0, 0, 0, alpha * 0.9))
			draw_string(ThemeDB.fallback_font, p, text, HORIZONTAL_ALIGNMENT_CENTER, 200.0, FONT_SIZE, Color(color.r, color.g, color.b, alpha))
		Kind.BOLT:
			var head := from.lerp(to, t)
			var tail := from.lerp(to, maxf(t - 0.25, 0.0))
			draw_line(tail - global_position, head - global_position, Color(color.r, color.g, color.b, 0.7), 4.0)
			draw_circle(head - global_position, 6.0, color)
