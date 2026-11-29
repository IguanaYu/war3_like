extends RefCounted
## 开发地图：PR2 的双 AI 模拟和主场景都用它摆出"两个势力各一个基地 + 中间的中立地带"。
## PR6 加上中立营地。PR7 换成读关卡配置，但这里摆基地、放资源的函数会保留复用。
## 全部是静态函数，直接操作 World 和 PathGrid 两个 autoload。
## 地图 80 x 60 格（2560 x 1920 像素），友方在左下，敌方在右上，两点对称。

const FactionAIScript := preload("res://scripts/ai/faction_ai.gd")
const ArmyBrainScript := preload("res://scripts/ai/army_brain.gd")
const ResourceScript := preload("res://scripts/buildings/resource_node.gd")

const MAP_CELLS := Vector2i(80, 60)

# 开局布局（格子坐标）
const ALLY_HALL := Rect2i(8, 44, 4, 4)
const ALLY_MINE := Rect2i(3, 54, 3, 3)
const ALLY_RALLY := Vector2(900, 1150)
const ENEMY_HALL := Rect2i(68, 12, 4, 4)
const ENEMY_MINE := Rect2i(74, 3, 3, 3)
const ENEMY_RALLY := Vector2(1660, 770)

## 友方的树：左上一片林子 + 大厅右下方一撮。敌方的是它旋转 180 度
const ALLY_TREES: Array[Vector2i] = [
	Vector2i(2, 37), Vector2i(4, 37), Vector2i(6, 38), Vector2i(3, 39), Vector2i(5, 40), Vector2i(7, 40),
	Vector2i(2, 41), Vector2i(4, 42), Vector2i(6, 42), Vector2i(3, 43), Vector2i(5, 38), Vector2i(7, 37),
	Vector2i(2, 39), Vector2i(6, 41), Vector2i(4, 40), Vector2i(8, 38), Vector2i(9, 41), Vector2i(2, 44),
	Vector2i(13, 50), Vector2i(15, 51), Vector2i(17, 50), Vector2i(14, 54), Vector2i(16, 55), Vector2i(18, 53),
	Vector2i(20, 50), Vector2i(19, 56), Vector2i(13, 57), Vector2i(15, 58), Vector2i(21, 53), Vector2i(12, 52),
]

## 地图中部的岩石（纯障碍）
const ROCKS: Array[Rect2i] = [
	Rect2i(36, 27, 4, 2), Rect2i(40, 31, 4, 2),
	Rect2i(45, 31, 3, 3), Rect2i(32, 26, 3, 3),
	Rect2i(31, 34, 2, 2), Rect2i(48, 25, 2, 2),
	Rect2i(50, 24, 2, 3), Rect2i(29, 33, 2, 3),
]

## 友方这一侧的中立营地（像素坐标）。敌方那一侧摆它们旋转 180 度的镜像。
## 都在行军路线（两个基地、两个集结点之间的路）450 像素以外，营地彼此也隔 450 像素以上：
## 路过的部队不会被野怪缠住，英雄清一个营地也不会把旁边的引过来
const ALLY_CAMPS: Array[Dictionary] = [
	{"key": "gnoll_camp", "pos": Vector2(640, 520)},
	{"key": "ruin", "pos": Vector2(200, 700)},
	{"key": "boss_camp", "pos": Vector2(260, 230)},
	{"key": "troll_tribe", "pos": Vector2(1280, 250)},
]

## 地图中部的树，给野怪营地和行军路线当掩体
const MIDDLE_TREES: Array[Vector2i] = [
	Vector2i(22, 18), Vector2i(23, 18), Vector2i(22, 19), Vector2i(25, 20), Vector2i(24, 22),
	Vector2i(57, 41), Vector2i(56, 41), Vector2i(57, 40), Vector2i(54, 39), Vector2i(55, 37),
	Vector2i(38, 44), Vector2i(39, 45), Vector2i(41, 44), Vector2i(38, 15), Vector2i(39, 14), Vector2i(41, 15),
]


## 摆出整个开发地图，返回 {"ally": {...}, "enemy": {...}, "camps": [...]}，
## 每个势力是 {"player": 势力, "hall": 主基地, "ai": 势力 AI, "army": 军队大脑}，camps 是全部中立营地
static func build_dev_level(start_gold: int = 500, start_lumber: int = 150) -> Dictionary:
	var rect := Rect2(Vector2.ZERO, Vector2(MAP_CELLS.x, MAP_CELLS.y) * 32.0)
	World.reset()
	World.map_rect = rect
	PathGrid.setup(rect)
	var tree_lumber := float(DataRegistry.const_value("economy.tree_lumber", 40))
	# 中部的岩石和树：摆一份，再摆它旋转 180 度的镜像，保证双方对称。
	# 有的岩石互为镜像，转完会和自己重合，所以先去重再生成
	var rock_cells := {}
	for r in ROCKS:
		rock_cells[r] = true
		rock_cells[_rotate_rect(r)] = true
	for r in rock_cells:
		World.spawn_resource(ResourceScript.Kind.ROCK, r)
	var tree_cells := {}
	for c in MIDDLE_TREES:
		tree_cells[c] = true
		tree_cells[_rotate_cell(c)] = true
	for c in tree_cells:
		World.spawn_resource(ResourceScript.Kind.LUMBER, Rect2i(c, Vector2i(1, 1)), tree_lumber)
	var ally := place_base("human", World.TEAM_ALLY, ALLY_HALL, ALLY_MINE, ALLY_TREES, ALLY_RALLY, start_gold, start_lumber)
	var enemy_trees: Array[Vector2i] = []
	for c in ALLY_TREES:
		enemy_trees.append(_rotate_cell(c))
	var enemy := place_base("orc", World.TEAM_ENEMY, ENEMY_HALL, ENEMY_MINE, enemy_trees, ENEMY_RALLY, start_gold, start_lumber)
	# 中立营地（PR6）：友方这一侧摆一份，再摆旋转 180 度的镜像
	var camps: Array = []
	for c in ALLY_CAMPS:
		camps.append(World.spawn_camp(c["key"], c["pos"]))
		camps.append(World.spawn_camp(c["key"], Vector2(rect.size.x, rect.size.y) - c["pos"]))
	return {"ally": ally, "enemy": enemy, "camps": camps}


## 摆一个基地：势力、主基地、金矿、树、开局的农民、势力 AI、军队大脑
static func place_base(faction: String, team: int, hall_cells: Rect2i, mine_cells: Rect2i, trees: Array,
		rally: Vector2, start_gold: int, start_lumber: int) -> Dictionary:
	var player := World.add_player(team, faction, start_gold, start_lumber)
	var eco: Dictionary = DataRegistry.constants.get("economy", {})
	var hall := World.spawn_building(FactionAIScript.FACTIONS[faction]["hall"], player, hall_cells, 1.0)
	hall.rally_point = rally
	World.spawn_resource(ResourceScript.Kind.GOLD, mine_cells, float(eco.get("mine_gold", 6000)))
	for c in trees:
		World.spawn_resource(ResourceScript.Kind.LUMBER, Rect2i(c, Vector2i(1, 1)), float(eco.get("tree_lumber", 40)))
	# 开局的农民站在大厅朝金矿那一侧
	var mine_center := PathGrid.cells_to_rect(mine_cells).get_center()
	var born := hall.approach_point(mine_center, 30.0)
	var count := int(DataRegistry.const_value("ai.start_workers", 5))
	for i in count:
		World.spawn_worker(FactionAIScript.FACTIONS[faction]["worker"], player,
			born + Vector2((i - count / 2) * 28.0, (i % 2) * 28.0))
	var ai: FactionAIScript = FactionAIScript.new()
	ai.configure(faction)
	ai.player = player
	ai.hall = hall
	ai.rally_point = rally
	World.add_level_node(ai)
	# 军队大脑：管已经造出来的部队（PR4）
	var brain: ArmyBrainScript = ArmyBrainScript.new()
	brain.configure(player, hall, rally)
	World.add_level_node(brain)
	return {"player": player, "hall": hall, "ai": ai, "army": brain}


## 格子坐标绕地图中心旋转 180 度（敌方布局 = 友方布局转半圈）
static func _rotate_cell(c: Vector2i) -> Vector2i:
	return Vector2i(MAP_CELLS.x - 1 - c.x, MAP_CELLS.y - 1 - c.y)


static func _rotate_rect(r: Rect2i) -> Rect2i:
	return Rect2i(Vector2i(MAP_CELLS.x - r.end.x, MAP_CELLS.y - r.end.y), r.size)
