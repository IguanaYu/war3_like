extends Node2D
## 单位脚下的绘制：影子、选中圈、血条；没有贴图时画一个阵营色圆点占位。
## 挂在 Unit 的 Overlay 子节点上，由 Unit 定期调用 queue_redraw()。

const BAR_W := 30.0
const BAR_H := 4.0

## 三种阵营的占位颜色和选中圈颜色（PR9 换成正式阵营色配置）
const TEAM_COLORS := {
	0: Color(0.25, 0.55, 1.0),     # 友方：蓝
	1: Color(1.0, 0.25, 0.2),      # 敌方：红
	2: Color(0.85, 0.75, 0.3),     # 中立：黄
}

const UnitScript := preload("res://scripts/units/unit.gd")

var unit: UnitScript


func _ready() -> void:
	unit = get_parent() as UnitScript


func _draw() -> void:
	if unit == null or unit.stats == null:
		return
	var radius: float = unit.stats.radius
	# 影子（压扁的圆）
	draw_set_transform(Vector2.ZERO, 0.0, Vector2(1.0, 0.5))
	draw_circle(Vector2.ZERO, radius * 1.15, Color(0, 0, 0, 0.28))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	var color: Color = TEAM_COLORS.get(unit.player.team if unit.player != null else 2, Color.GRAY)
	# 阵营色环（PR9）：友方蓝、敌方红、野怪黄，一眼分清是谁的人。
	# 被减速时变浅蓝并加粗、被嗜血时变红、天神下凡时变金：脚下的环就是状态提示
	var ring_color := color
	var ring_width := 2.0
	if unit.is_slowed():
		ring_color = Color(0.55, 0.8, 1.0)
		ring_width = 3.0
	if unit.has_timed_modifier("bloodlust", "attack_cooldown"):
		ring_color = Color(1.0, 0.4, 0.3)
		ring_width = 3.0
	if unit.has_timed_modifier("avatar", "armor"):
		ring_color = Color(1.0, 0.85, 0.35)
		ring_width = 3.5
	draw_arc(Vector2(0, 2), radius + 3.0, 0.0, TAU, 32, Color(ring_color.r, ring_color.g, ring_color.b, 0.8), ring_width)
	# 没有贴图时用阵营色圆点占位
	if unit.body_sprite.texture == null:
		draw_circle(Vector2.ZERO, radius, color)
		draw_arc(Vector2.ZERO, radius, 0.0, TAU, 20, color.darkened(0.5), 1.5)
	# 选中圈
	if unit.is_selected:
		draw_arc(Vector2(0, 2), radius + 5.0, 0.0, TAU, 28, Color(0.3, 1.0, 0.45, 0.95), 1.6)
	# 工人背着资源：头顶画个小点（金 = 黄，木 = 棕）
	var carry = unit.get("carry_amount")
	if carry != null and carry > 0:
		var carry_color := Color("f2c230") if unit.get("carry_type") == "gold" else Color("8a5a2b")
		draw_circle(Vector2(0.0, -unit.sprite_height() - 15.0), 4.0, carry_color)
	# 血条：选中或受伤时显示
	var top: float = -unit.sprite_height() - 9.0
	if unit.hp < unit.max_hp() - 0.01 or unit.is_selected:
		var ratio: float = clampf(unit.hp / unit.max_hp(), 0.0, 1.0)
		draw_rect(Rect2(-BAR_W * 0.5, top, BAR_W, BAR_H), Color(0, 0, 0, 0.75))
		var fill := Color(0.2, 0.9, 0.25) if ratio > 0.35 else Color(0.95, 0.2, 0.15)
		draw_rect(Rect2(-BAR_W * 0.5 + 1.0, top + 1.0, (BAR_W - 2.0) * ratio, BAR_H - 2.0), fill)
	# 法力条：有法力的单位（英雄、法师）在血条下面再画一条蓝的
	if unit.max_mana() > 0.0 and (unit.hp < unit.max_hp() - 0.01 or unit.is_selected):
		var mana_ratio: float = clampf(unit.mana / unit.max_mana(), 0.0, 1.0)
		draw_rect(Rect2(-BAR_W * 0.5, top + BAR_H, BAR_W, BAR_H - 1.0), Color(0, 0, 0, 0.75))
		draw_rect(Rect2(-BAR_W * 0.5 + 1.0, top + BAR_H + 1.0, (BAR_W - 2.0) * mana_ratio, BAR_H - 3.0), Color(0.25, 0.55, 1.0))
