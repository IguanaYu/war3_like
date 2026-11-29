class_name UnitStats
extends Resource
## 单位、工人、英雄的静态数值。
## 由 DataRegistry 从 data/wc3_units_buildings.json 读入，不要手写 .tres。
## 改数值：改 tools/import_wc3_data.py 里的名单后重跑导入。

@export var key: String = ""
@export var name_cn: String = ""
@export var kind: String = "unit"            # unit / worker / hero / summon（召唤物，PR5 起）
@export var faction: String = "human"        # human / orc / neutral
@export var level: int = 1                  # War3 里的单位等级，决定杀它得多少经验（农民 1、步兵 2、兽人步兵 3…）
@export var hp: int = 100
@export var mana: int = 0
@export var mana_regen: float = 0.0          # 每秒回魔
@export var armor: float = 0.0
@export var armor_type: String = "medium"    # light / medium / heavy / unarmored / hero
@export var damage_min: float = 0.0
@export var damage_max: float = 0.0
@export var attack_type: String = "normal"   # normal / pierce / siege / magic / hero / chaos / spell
@export var attack_cooldown: float = 1.0     # 两次攻击之间的秒数
@export var attack_range_px: float = 44.0    # 近战 44，远程 230
@export var move_speed_px: float = 176.0     # 每秒像素
@export var radius: float = 12.0             # 碰撞半径
@export var gold: int = 0
@export var lumber: int = 0
@export var food: int = 0                    # 占用人口
@export var build_time: float = 0.0          # 训练秒数
@export var requires_tier: int = 1           # 需要的科技等级
@export var requires_buildings: PackedStringArray = PackedStringArray()
@export var abilities: PackedStringArray = PackedStringArray()   # 技能 key（PR5 用）
@export var sprite: String = ""
@export var sprite_scale: float = 0.12
@export var can_fight: bool = true           # false = 不自动索敌（工人）
@export var tint := Color(0, 0, 0, 0)        # 贴图的染色；透明表示不染。野怪、召唤物借别的贴图时用


## 从导入脚本生成的字典构建
static func from_dict(d: Dictionary) -> UnitStats:
	var s := UnitStats.new()
	s.key = String(d.get("key", ""))
	s.name_cn = String(d.get("name_cn", s.key))
	s.kind = String(d.get("kind", "unit"))
	s.faction = String(d.get("faction", "human"))
	s.level = int(d.get("level", 1))
	s.hp = int(d.get("hp", 100))
	s.mana = int(d.get("mana", 0))
	s.mana_regen = float(d.get("mana_regen", 0.0))
	s.armor = float(d.get("armor", 0.0))
	s.armor_type = String(d.get("armor_type", "medium"))
	s.damage_min = float(d.get("damage_min", 0.0))
	s.damage_max = float(d.get("damage_max", 0.0))
	s.attack_type = String(d.get("attack_type", "normal"))
	s.attack_cooldown = float(d.get("attack_cooldown", 1.0))
	s.attack_range_px = float(d.get("attack_range_px", 44.0))
	s.move_speed_px = float(d.get("move_speed_px", 176.0))
	s.radius = float(d.get("radius", 12.0))
	s.gold = int(d.get("gold", 0))
	s.lumber = int(d.get("lumber", 0))
	s.food = int(d.get("food", 0))
	s.build_time = float(d.get("build_time", 0.0))
	s.requires_tier = int(d.get("requires_tier", 1))
	s.requires_buildings = PackedStringArray(d.get("requires_buildings", []))
	s.abilities = PackedStringArray(d.get("abilities", []))
	s.sprite = String(d.get("sprite", ""))
	s.sprite_scale = float(d.get("sprite_scale", 0.12))
	s.can_fight = s.kind != "worker"
	var tint_text := String(d.get("tint", ""))
	if tint_text != "" and Color.html_is_valid(tint_text):
		s.tint = Color(tint_text)
	return s
