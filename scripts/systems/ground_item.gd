extends Node2D
## 地上的一件装备或一本升级书（V3-04；书是 V3-14）：据点清掉后掉出来的小包，英雄走过去就捡
## （捡的规矩在 item_loot.gd）。只是一段会轻轻起伏的显示：没有碰撞体、不进寻路网格，
## 鼠标点不到、不占格子。

const UITheme := preload("res://scripts/ui/ui_theme.gd")

## 菱形小包的边线和字的颜色按装备档位：过渡灰白、功能蓝、流派金
const TIER_COLORS := {
	"transitional": Color(0.86, 0.86, 0.82),
	"functional": Color(0.45, 0.7, 1.0),
	"school": Color(1.0, 0.82, 0.3),
}

var item_key := ""

var _time := 0.0                   # 自己累计的时间：每秒轻轻起伏一下，不用全局帧号


## 掉下来时调用（item_loot.drop）。加入场景树之前调用
func setup(key: String, pos: Vector2) -> void:
	item_key = key
	global_position = pos
	z_index = 2                        # 特效层：营地圈和装饰图上面，单位和建筑下面


## 小包边线和字的颜色：升级书（key 以 book_ 开头，V3-14）友军蓝，中间写"书"；
## 装备按档位，中间写 short 那个字（无头测试也能查这个颜色）
func pack_color() -> Color:
	if item_key.begins_with("book_"):
		return UITheme.COLOR_ALLY
	var item: Dictionary = DataRegistry.get_equipment(item_key)
	return TIER_COLORS.get(String(item.get("tier", "")), Color.WHITE)


## 小包中间的那个字
func pack_text() -> String:
	if item_key.begins_with("book_"):
		return "书"
	return String(DataRegistry.get_equipment(item_key).get("short", "?"))


func _physics_process(delta: float) -> void:
	_time += delta
	queue_redraw()


func _draw() -> void:
	var color := pack_color()
	var bob := sin(_time * TAU) * 2.0    # 上下 2 像素、每秒一个来回
	var center := Vector2(0.0, -bob)
	# 淡淡的光圈
	draw_circle(center, 14.0, Color(color.r, color.g, color.b, 0.14))
	# 18 像素的菱形小包
	var half := 9.0
	var points := PackedVector2Array([
		center + Vector2(0.0, -half),
		center + Vector2(half, 0.0),
		center + Vector2(0.0, half),
		center + Vector2(-half, 0.0),
	])
	draw_colored_polygon(points, Color(color.r, color.g, color.b, 0.4))
	draw_polyline(PackedVector2Array([points[0], points[1], points[2], points[3], points[0]]), color, 1.5, true)
	# 中间写 short / "书"（居中的取法同 camp.gd 的名字标注）
	draw_string(ThemeDB.fallback_font, Vector2(-half, 4.0 - bob), pack_text(),
		HORIZONTAL_ALIGNMENT_CENTER, half * 2.0, 10, color)
