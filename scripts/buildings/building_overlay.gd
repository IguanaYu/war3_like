extends Node2D
## 建筑头顶的建造进度条、研究进度条、血条和队列数；没有贴图时画出占地框。
## 挂在 Building 的 Overlay 子节点上，由 Building 调用 queue_redraw()。

const BuildingScript := preload("res://scripts/buildings/building.gd")

const TEAM_COLORS := {
	0: Color(0.25, 0.55, 1.0),     # 友方：蓝
	1: Color(1.0, 0.25, 0.2),      # 敌方：红
	2: Color(0.85, 0.75, 0.3),     # 中立：黄
}

var building: BuildingScript


func _ready() -> void:
	building = get_parent() as BuildingScript


func _draw() -> void:
	if building == null or building.stats == null:
		return
	var size := building.rect().size
	var team: int = building.player.team if building.player != null else 2
	var color: Color = TEAM_COLORS.get(team, Color.GRAY)
	if building.body_sprite.texture == null:
		draw_rect(Rect2(Vector2.ZERO, size), color, false, 2.0)
		draw_rect(Rect2(Vector2(5, 5), size - Vector2(10, 10)), color.darkened(0.45))
		draw_string(ThemeDB.fallback_font, Vector2(6, size.y * 0.5 + 5), building.stats.name_cn,
			HORIZONTAL_ALIGNMENT_LEFT, size.x - 12, 12, Color.WHITE)
	var y := -10.0
	if not building.is_constructed:
		_bar(y, size.x, building.progress, Color(1.0, 0.8, 0.2), "建造 %d%%" % roundi(building.progress * 100.0))
		y -= 8.0
	elif building.is_busy():
		var label: String = "升级二本" if building.upgrading_to != "" else "研究中"
		_bar(y, size.x, building.research_progress(), Color(0.45, 0.8, 1.0), label)
		y -= 8.0
	if building.hp < building.max_hp() - 0.5:
		var ratio: float = building.hp / building.max_hp()
		_bar(y, size.x, ratio, Color(0.2, 0.9, 0.25) if ratio > 0.35 else Color(0.95, 0.2, 0.15), "")
		y -= 8.0
	if building.queue.size() > 0:
		var text := "%d" % building.queue.size()
		draw_string(ThemeDB.fallback_font, Vector2(size.x * 0.5 - 6, y), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color.WHITE)
	if building.queue.size() > 0 and building.is_constructed:
		_bar(-6.0, size.x * 0.5, building.train_progress(), Color(0.9, 0.9, 0.9), "")


func _bar(y: float, width: float, ratio: float, color: Color, label: String) -> void:
	var x := 0.0
	draw_rect(Rect2(x - 1.0, y - 1.0, width + 2.0, 6.0), Color(0, 0, 0, 0.75))
	draw_rect(Rect2(x, y, width * clampf(ratio, 0.0, 1.0), 4.0), color)
	if label != "":
		draw_string(ThemeDB.fallback_font, Vector2(x, y - 3.0), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color.WHITE)
