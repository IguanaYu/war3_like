extends Node2D
## 美术样板：用游戏镜头检查前哨内外的地面、建筑轮廓和单位尺寸。

const TerrainShader := preload("res://scripts/dev/frontier_outpost_terrain.gdshader")
const SpriteRoot := "res://assets/frontier_2d/"
const ModelRoot := "res://assets/frontier_outpost/"
const UnitRoot := ModelRoot + "units/"
const MAP_SIZE := Vector2(2560, 1440)
const MODEL_SCALE := 0.4
const GATE := Vector2(1280, 663)
const TOWN_HALL := Vector2(881, 894)
const ORC_BARRACKS := Vector2(1639, 506)

const GROUND_TEXTURES := {
	"grass": "meadow_grass",
	"forest": "forest_floor",
	"earth": "packed_earth",
	"slate": "slate_ground",
}

@onready var _props: Node2D = $Props
var _foot_shadow: GradientTexture2D
var _patrol: Node2D
var _patrol_sprite: Sprite2D
var _bounds := {}
var _model_feet: Dictionary
var _wall_step: Vector2
var _road_dx_per_dy: float


func _ready() -> void:
	World.map_rect = Rect2(Vector2.ZERO, MAP_SIZE)
	var projection: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(ModelRoot + "layout.json"))
	_model_feet = projection["foot"]
	var step_pixels: Array = projection["wall_step"]
	_wall_step = Vector2(step_pixels[0], step_pixels[1]) * MODEL_SCALE
	_road_dx_per_dy = projection["road_dx_per_dy"]
	_build_ground()
	_foot_shadow = _make_shadow()
	_place_landscape()
	_place_outpost()
	_place_units()


func _build_ground() -> void:
	var ground: Sprite2D = $Ground
	var ground_material := ShaderMaterial.new()
	ground_material.shader = TerrainShader
	ground_material.set_shader_parameter("map_size", MAP_SIZE)
	ground_material.set_shader_parameter("gate", GATE)
	ground_material.set_shader_parameter("town_hall", TOWN_HALL)
	ground_material.set_shader_parameter("orc_barracks", ORC_BARRACKS)
	ground_material.set_shader_parameter("wall_slope", _wall_step.y / _wall_step.x)
	ground_material.set_shader_parameter("road_dx_per_dy", _road_dx_per_dy)
	for parameter in GROUND_TEXTURES:
		var tex: Texture2D = load("res://assets/frontier_terrain/textures/%s.png" % GROUND_TEXTURES[parameter])
		ground_material.set_shader_parameter(parameter, tex)
	# 底图只提供 UV。和贴图采样器分开，避免 Compatibility 下重复采样被底图的 clamp 覆盖。
	var canvas := Image.create_empty(1, 1, false, Image.FORMAT_RGBA8)
	canvas.fill(Color.WHITE)
	ground.texture = ImageTexture.create_from_image(canvas)
	ground.scale = MAP_SIZE
	ground.material = ground_material


func _make_shadow() -> GradientTexture2D:
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.44, 0.74, 1.0])
	gradient.colors = PackedColorArray([
		Color(0.065, 0.077, 0.067, 0.54), Color(0.069, 0.081, 0.067, 0.36),
		Color(0.069, 0.081, 0.067, 0.15), Color(0.069, 0.081, 0.067, 0.0),
	])
	var tex := GradientTexture2D.new()
	tex.gradient = gradient
	tex.width = 64
	tex.height = 64
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1, 0.5)
	return tex


func _place_landscape() -> void:
	var pine: Texture2D = load(SpriteRoot + "props/pine.png")
	var stone: Texture2D = load(SpriteRoot + "props/rock_cluster.png")
	var rng := RandomNumberGenerator.new()
	rng.seed = 1704
	var woodland := [
		Rect2(500, 180, 620, 380), Rect2(1020, 110, 760, 390),
		Rect2(1750, 230, 625, 590), Rect2(1480, 1010, 870, 410),
		Rect2(120, 750, 660, 470), Rect2(700, 1160, 540, 265),
	]
	for grove: Rect2 in woodland:
		for i in range(19):
			var pos := grove.position + grove.size * Vector2(rng.randf(), rng.randf())
			var bend := pos.y - GATE.y
			var road := GATE.x + _road_dx_per_dy * bend
			road += 28.0 * sin(bend / 125.0) * smoothstep(45.0, 180.0, absf(bend))
			if absf(pos.x - road) < 112.0:
				continue
			var height := rng.randf_range(68, 137)
			var weight := rng.randf_range(0.67, 0.93)
			if pos.distance_to(ORC_BARRACKS + Vector2(0, -35)) < 104.0:
				continue
			_place_sprite(pine, pos, height, Vector2(height * 0.62, height * 0.29),
					Color(weight * 0.91, weight, weight * 0.95))
	for point: Vector2 in [
		Vector2(906, 462), Vector2(1070, 556), Vector2(1168, 508), Vector2(1378, 489),
		Vector2(1605, 461), Vector2(1712, 584), Vector2(1767, 714), Vector2(1639, 979),
		GATE - _wall_step * 4.62, GATE - _wall_step * 4.40 + Vector2(0, 17),
		GATE + _wall_step * 4.62, GATE + _wall_step * 4.87 + Vector2(0, 15),
		Vector2(773, 961), Vector2(1007, 1075), Vector2(1154, 1030), Vector2(781, 772),
	]:
		var height := rng.randf_range(23, 49)
		_place_sprite(stone, point, height, Vector2(height * 1.75, height * 0.53), Color("a3a28b"))


func _place_outpost() -> void:
	_place_model("town_hall", TOWN_HALL, Vector2(193, 94))
	_place_model("orc_barracks", ORC_BARRACKS, Vector2(191, 84))
	_place_model("watchtower", GATE + Vector2(-86, -15), Vector2(82, 53))
	_place_model("watchtower", Vector2(1509, 776), Vector2(82, 53))
	_place_model("barracks", Vector2(1020, 756), Vector2(169, 70))
	_place_model("supplies", Vector2(1095, 819), Vector2(72, 39))
	_place_model("supplies", Vector2(1549, 850), Vector2(72, 39))
	for direction: float in [-1.0, 1.0]:
		for i in range(4):
			var step := direction * (1.17 + float(i) * 0.985)
			_place_model("palisade", GATE + _wall_step * step, Vector2(83, 35))


func _place_units() -> void:
	var feet: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(UnitRoot + "feet.json"))
	_place_unit("footman", feet, Vector2(1227, 712), 42.0, Vector2(35, 16))
	var sentry := _place_unit("footman", feet, Vector2(1335, 704), 42.0, Vector2(35, 16))
	sentry.scale.x *= -1.0
	_place_unit("peasant", feet, Vector2(1149, 836), 35.0, Vector2(27, 12))
	_place_unit("peasant", feet, TOWN_HALL + Vector2(30, 50), 35.0, Vector2(27, 12))
	_place_unit("mountain_king", feet, Vector2(1250, 810), 50.0, Vector2(44, 19))
	_place_unit("rifleman", feet, Vector2(1355, 784), 42.0, Vector2(33, 15))

	var axe_guard := _place_unit("grunt", feet, Vector2(1467, 530), 48.0, Vector2(43, 19))
	axe_guard.scale.x *= -1.0
	var front_scout := _place_unit("headhunter", feet, Vector2(1542, 520), 40.0, Vector2(33, 14))
	front_scout.scale.x *= -1.0
	var rear_scout := _place_unit("headhunter", feet, Vector2(1610, 550), 38.0, Vector2(31, 14))
	rear_scout.scale.x *= -1.0

	_patrol_sprite = _place_unit("footman", feet, Vector2(1385, 804), 42.0, Vector2(37, 16))
	_patrol = _patrol_sprite.get_parent()


func _process(_delta: float) -> void:
	if not is_instance_valid(_patrol):
		return
	var phase := GameClock.now * 0.65
	_patrol.position = Vector2(1395.0 + 47.0 * sin(phase), 828.0 + 21.0 * sin(phase * 2.0))
	_patrol_sprite.scale.x = absf(_patrol_sprite.scale.x) * (-1.0 if cos(phase) < 0.0 else 1.0)


func _place_unit(key: String, feet: Dictionary, pos: Vector2, height: float, shadow_size: Vector2) -> Sprite2D:
	var tex: Texture2D = load(UnitRoot + key + ".png")
	var sprite := _place_sprite(tex, pos, height, shadow_size)
	var foot: Array = feet[key]
	sprite.offset = -Vector2(foot[0], foot[1])
	sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	return sprite


func _place_model(key: String, pos: Vector2, shadow_size: Vector2) -> void:
	var holder := _make_holder(pos, shadow_size)
	var sprite := Sprite2D.new()
	var foot: Array = _model_feet[key]
	sprite.centered = false
	sprite.texture = load(ModelRoot + key + ".png")
	sprite.scale = Vector2.ONE * MODEL_SCALE
	sprite.offset = -Vector2(foot[0], foot[1])
	holder.add_child(sprite)


func _place_sprite(tex: Texture2D, pos: Vector2, height: float, shadow_size: Vector2,
		tint: Color = Color.WHITE) -> Sprite2D:
	var holder := _make_holder(pos, shadow_size)
	var sprite := Sprite2D.new()
	sprite.centered = false
	sprite.texture = tex
	if not _bounds.has(tex):
		_bounds[tex] = tex.get_image().get_used_rect()
	var used: Rect2 = _bounds[tex]
	sprite.scale = Vector2.ONE * height / used.size.y
	sprite.offset = -Vector2(used.get_center().x, used.end.y)
	sprite.modulate = tint
	holder.add_child(sprite)
	return sprite


func _make_holder(pos: Vector2, shadow_size: Vector2) -> Node2D:
	var holder := Node2D.new()
	holder.position = pos
	_props.add_child(holder)
	var shadow := Sprite2D.new()
	shadow.texture = _foot_shadow
	shadow.scale = shadow_size / _foot_shadow.get_size()
	shadow.position = Vector2(3, 1)
	shadow.z_index = -1
	holder.add_child(shadow)
	return holder
