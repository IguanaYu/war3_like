extends Node2D
## 地形外观与可开关的寻路调试网格。

const FieldGroundMask := preload("res://scripts/systems/field_ground_mask.gd")
const FieldGroundShader := preload("res://scripts/systems/field_ground.gdshader")

const TERRAIN_TILE_SIZE := 160.0
const TERRAIN_TEXTURE_DIR := "res://assets/frontier_terrain/textures/"
const TERRAIN_TEXTURES := {
	"meadow": "meadow_grass",
	"light_grass": "light_grass",
	"forest": "forest_floor",
	"worn_grass": "worn_grass",
	"earth": "packed_earth",
	"slate": "slate_ground",
}


@export var map_rect: Rect2 = Rect2(0, 0, 2560, 1920)
@export var base_color: Color = Color("55893c")
@export var grid_color: Color = Color(0, 0, 0, 0.12)
@export var solid_color: Color = Color("6b5537")
@export var show_grid: bool = false
@export var show_solid: bool = false

var _terrain: Sprite2D


func _init() -> void:
	# 地面要垫在所有东西下面。World 是 autoload，比主场景先画，
	# z 相同的话主场景里的地面就会盖住全部单位和建筑（PR4 修复的 PR0 遗留问题）
	z_index = -10


## 主关卡选择旷野地表。其他地图和双 AI 调试场景仍使用底色。
func configure_terrain(rect: Rect2, level: Dictionary) -> void:
	map_rect = rect
	if is_instance_valid(_terrain):
		_terrain.queue_free()
		_terrain = null
	var map_key := String(level.get("map", ""))
	if map_key == "field":
		_add_field_terrain(DataRegistry.get_map(map_key), level)
	queue_redraw()


func _add_field_terrain(map: Dictionary, level: Dictionary) -> void:
	var mask: Image = FieldGroundMask.new().bake(map_rect.size, map, level)
	var field_material := ShaderMaterial.new()
	field_material.shader = FieldGroundShader
	field_material.set_shader_parameter("tile_count", map_rect.size / TERRAIN_TILE_SIZE)
	for parameter in TERRAIN_TEXTURES:
		var path := TERRAIN_TEXTURE_DIR.path_join(String(TERRAIN_TEXTURES[parameter]) + ".png")
		field_material.set_shader_parameter(parameter, load(path))

	_terrain = Sprite2D.new()
	_terrain.texture = ImageTexture.create_from_image(mask)
	_terrain.centered = false
	_terrain.position = map_rect.position
	_terrain.scale = map_rect.size / Vector2(mask.get_size())
	_terrain.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_terrain.show_behind_parent = true
	_terrain.material = field_material
	add_child(_terrain)


func _draw() -> void:
	if not is_instance_valid(_terrain):
		draw_rect(map_rect, base_color)
	if show_solid:
		for x in range(1, PathGrid.cols - 1):
			for y in range(1, PathGrid.rows - 1):
				if PathGrid.is_solid(Vector2i(x, y)):
					draw_rect(PathGrid.cells_to_rect(Rect2i(x, y, 1, 1)), solid_color)
	if not show_grid:
		return
	var cell := 32
	var x := cell
	while x < map_rect.size.x:
		draw_line(Vector2(x, 0), Vector2(x, map_rect.size.y), grid_color, 1.0)
		x += cell
	var y := cell
	while y < map_rect.size.y:
		draw_line(Vector2(0, y), Vector2(map_rect.size.x, y), grid_color, 1.0)
		y += cell


## 按 G 切换网格显示
func toggle_grid() -> void:
	show_grid = not show_grid
	queue_redraw()
