class_name BuildingStats
extends Resource
## 建筑的静态数值。由 DataRegistry 从 data/wc3_units_buildings.json 读入。

@export var key: String = ""
@export var name_cn: String = ""
@export var faction: String = "human"
@export var hp: int = 500
@export var armor: float = 5.0
@export var armor_type: String = "fortified"   # 多数建筑是城甲，防御塔是重甲
@export var gold: int = 0
@export var lumber: int = 0
@export var build_time: float = 0.0            # 建造秒数
@export var size: Vector2i = Vector2i(2, 2)    # 占地格数（每格 32 像素）
@export var provides_food: int = 0             # 提供的人口
@export var is_depot: bool = false             # 是否能交付资源（主基地）
@export var trains: PackedStringArray = PackedStringArray()          # 能训练的单位 key
@export var researches: PackedStringArray = PackedStringArray()      # 能研究的升级 key
@export var upgrades_to: String = ""           # 主基地升级后的建筑 key
@export var provides_tier: int = 1             # 建成后势力达到的科技等级
@export var requires_tier: int = 1
@export var requires_buildings: PackedStringArray = PackedStringArray()
@export var is_tower: bool = false
@export var is_altar: bool = false             # 英雄复活点
@export var is_main_hall: bool = false         # 胜负判定用
@export var is_marker: bool = false            # 标记建筑（营地旗帜，V5-04）：不占格子、没有碰撞、不能被打、敌人不选它
@export var is_outpost: bool = false           # 敌方前哨（V4-04）：波次路线的起点，小地图上画菱形
@export var tower_damage_min: float = 0.0
@export var tower_damage_max: float = 0.0
@export var tower_attack_type: String = "pierce"
@export var tower_cooldown: float = 1.0
@export var tower_range_px: float = 250.0
@export var sprite: String = ""
@export var sprite_scale: float = 0.22


static func from_dict(d: Dictionary) -> BuildingStats:
	var s := BuildingStats.new()
	s.key = String(d.get("key", ""))
	s.name_cn = String(d.get("name_cn", s.key))
	s.faction = String(d.get("faction", "human"))
	s.hp = int(d.get("hp", 500))
	s.armor = float(d.get("armor", 0.0))
	s.armor_type = String(d.get("armor_type", "fortified"))
	s.gold = int(d.get("gold", 0))
	s.lumber = int(d.get("lumber", 0))
	s.build_time = float(d.get("build_time", 0.0))
	var size: Array = d.get("size", [2, 2])
	s.size = Vector2i(int(size[0]), int(size[1]))
	s.provides_food = int(d.get("provides_food", 0))
	s.is_depot = bool(d.get("is_depot", false))
	s.trains = PackedStringArray(d.get("trains", []))
	s.researches = PackedStringArray(d.get("researches", []))
	s.upgrades_to = String(d.get("upgrades_to", ""))
	s.provides_tier = int(d.get("provides_tier", 1))
	s.requires_tier = int(d.get("requires_tier", 1))
	s.requires_buildings = PackedStringArray(d.get("requires_buildings", []))
	s.is_tower = bool(d.get("is_tower", false))
	s.is_altar = bool(d.get("is_altar", false))
	s.is_main_hall = bool(d.get("is_main_hall", false))
	s.is_marker = bool(d.get("is_marker", false))
	s.is_outpost = bool(d.get("is_outpost", false))
	s.tower_damage_min = float(d.get("tower_damage_min", 0.0))
	s.tower_damage_max = float(d.get("tower_damage_max", 0.0))
	s.tower_attack_type = String(d.get("tower_attack_type", "pierce"))
	s.tower_cooldown = float(d.get("tower_cooldown", 1.0))
	s.tower_range_px = float(d.get("tower_range_px", 250.0))
	s.sprite = String(d.get("sprite", ""))
	s.sprite_scale = float(d.get("sprite_scale", 0.22))
	return s
