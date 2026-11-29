extends Control
## 一根带数字的条（血、法力、经验）。HUD 里直接画，不用 TextureProgressBar：
## 少一张贴图资源，长短颜色随便改。
##   bar.set_value(320, 420)；bar.show_text = false 就不画数字

var value: float = 1.0
var max_value: float = 1.0
var fill_color := Color(0.2, 0.9, 0.25)
var back_color := Color(0, 0, 0, 0.75)
var show_text: bool = true
var text_color := Color.WHITE


func _init(size: Vector2 = Vector2(200, 14)) -> void:
	custom_minimum_size = size
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func set_value(new_value: float, new_max: float) -> void:
	value = new_value
	max_value = new_max
	queue_redraw()


func ratio() -> float:
	return clampf(value / max_value, 0.0, 1.0) if max_value > 0.0 else 0.0


func _draw() -> void:
	var w := size.x
	var h := size.y
	draw_rect(Rect2(Vector2.ZERO, size), back_color)
	var r := ratio()
	if r > 0.0:
		draw_rect(Rect2(Vector2.ZERO, Vector2(maxf(w * r, 1.0), h)), fill_color)
	draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.9), false, 1.0)
	if show_text:
		var text := "%d / %d" % [ceili(value), int(max_value)]
		draw_string(ThemeDB.fallback_font, Vector2(0.0, h * 0.5 + 5.0), text, HORIZONTAL_ALIGNMENT_CENTER, w, 12, text_color)
