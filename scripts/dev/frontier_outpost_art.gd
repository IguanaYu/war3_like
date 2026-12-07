extends Node2D
## 美术样板：用游戏镜头检查前哨内外的地面、建筑轮廓和单位尺寸。

const TerrainShader := preload("res://scripts/dev/frontier_outpost_terrain.gdshader")
const SpriteRoot := "res://assets/frontier_2d/"
const ModelRoot := "res://assets/frontier_outpost/"
const MAP_SIZE := Vector2(2560, 1440)
const MODEL_SCALE := 0.4
const GATE := Vector2(1280, 663)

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


func _ready() -> void:
	World.map_rect = Rect2(Vector2.ZERO, MAP_SIZE)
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
			var road := GATE.x - 0.69 * bend + 28.0 * sin(bend / 100.0)
			if absf(pos.x - road) < 112.0:
				continue
			var height := rng.randf_range(68, 137)
			var weight := rng.randf_range(0.67, 0.93)
			_place_sprite(pine, pos, height, Vector2(height * 0.62, height * 0.29),
					Color(weight * 0.91, weight, weight * 0.95))
	for point: Vector2 in [
		Vector2(906, 462), Vector2(1070, 556), Vector2(1168, 508), Vector2(1378, 489),
		Vector2(1605, 461), Vector2(1712, 584), Vector2(1767, 714), Vector2(1639, 979),
		Vector2(908, 543), Vector2(930, 570), Vector2(1650, 789), Vector2(1674, 804),
		Vector2(941, 927), Vector2(1007, 1075), Vector2(1154, 1030), Vector2(781, 772),
	]:
		var height := rng.randf_range(23, 49)
		_place_sprite(stone, point, height, Vector2(height * 1.75, height * 0.53), Color("a3a28b"))


func _place_outpost() -> void:
	var gatehouse: Texture2D = load(ModelRoot + "gatehouse.png")
	var watchtower: Texture2D = load(ModelRoot + "watchtower.png")
	var supplies: Texture2D = load(ModelRoot + "supplies.png")
	var palisade: Texture2D = load(ModelRoot + "palisade.png")
	_place_model(gatehouse, GATE, Vector2(223, 356), Vector2(150, 68))
	_place_model(watchtower, Vector2(1509, 788), Vector2(133, 350), Vector2(82, 53))
	_place_model(supplies, Vector2(1095, 800), Vector2(90, 114), Vector2(72, 39))
	_place_model(supplies, Vector2(1549, 850), Vector2(90, 114), Vector2(72, 39))
	for direction: float in [-1.0, 1.0]:
		for i in range(4):
			var step := direction * (99.0 + 83.0 * i)
			_place_model(palisade, GATE + Vector2(step, step * 0.34),
					Vector2(118, 122), Vector2(83, 35))

	var barracks: Texture2D = load(SpriteRoot + "buildings/hu_barracks.png")
	_place_sprite(barracks, Vector2(1020, 756), 126.0, Vector2(169, 70), Color("e4d9bc"))


func _place_units() -> void:
	var guard: Texture2D = load(SpriteRoot + "units/hu_footman.png")
	var engineer: Texture2D = load(SpriteRoot + "units/hu_peasant.png")
	var hero: Texture2D = load(SpriteRoot + "units/hu_mountain_king.png")
	var enemy: Texture2D = load(SpriteRoot + "units/or_headhunter.png")
	_place_sprite(guard, Vector2(1209, 745), 42.0, Vector2(35, 16))
	_place_sprite(guard, Vector2(1335, 704), 42.0, Vector2(35, 16)).flip_h = true
	_place_sprite(engineer, Vector2(1117, 818), 35.0, Vector2(27, 12))
	_place_sprite(hero, Vector2(1250, 810), 50.0, Vector2(44, 19))

	_place_sprite(enemy, Vector2(1542, 520), 38.0, Vector2(33, 14), Color("c6bca5")).flip_h = true
	_place_sprite(enemy, Vector2(1575, 490), 36.0, Vector2(31, 14), Color("b9b399")).flip_h = true

	_patrol_sprite = _place_sprite(guard, Vector2(1385, 804), 42.0, Vector2(37, 16))
	_patrol = _patrol_sprite.get_parent()


func _process(_delta: float) -> void:
	if not is_instance_valid(_patrol):
		return
	var phase := GameClock.now * 0.65
	_patrol.position = Vector2(1395.0 + 47.0 * sin(phase), 828.0 + 21.0 * sin(phase * 2.0))
	_patrol_sprite.flip_h = cos(phase) < 0.0


func _place_model(tex: Texture2D, pos: Vector2, foot: Vector2, shadow_size: Vector2) -> void:
	var holder := _make_holder(pos, shadow_size)
	var sprite := Sprite2D.new()
	sprite.centered = false
	sprite.texture = tex
	sprite.scale = Vector2.ONE * MODEL_SCALE
	sprite.offset = -foot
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
