class_name HeroStats
extends Resource
## 英雄的静态数值：三围、每级成长、四个技能。
## 由 DataRegistry 从 data/heroes.json 读入，不要手写 .tres。
## 1 级的血量、法力、护甲由三围算出来，规则（每点力量加多少血等）在 data/heroes.json 的 rules 里。

@export var key: String = ""
@export var name_cn: String = ""
@export var primary: String = "str"            # str / agi / int，主属性每涨 1 点攻击 +1
@export var strength: float = 10.0
@export var agility: float = 10.0
@export var intelligence: float = 10.0
@export var strength_growth: float = 2.0        # 每升 1 级涨多少
@export var agility_growth: float = 2.0
@export var intelligence_growth: float = 2.0
@export var base_hp: float = 0.0                # 1 级血量 = base_hp + 力量 x 每点力量的血量
@export var base_mana: float = 0.0
@export var base_armor: float = 0.0
@export var skills: PackedStringArray = PackedStringArray()   # 四个技能的 key，顺序对应 Q W E R


static func from_dict(d: Dictionary) -> HeroStats:
	var s := HeroStats.new()
	s.key = String(d.get("key", ""))
	s.name_cn = String(d.get("name_cn", s.key))
	s.primary = String(d.get("primary", "str"))
	s.strength = float(d.get("strength", 10))
	s.agility = float(d.get("agility", 10))
	s.intelligence = float(d.get("intelligence", 10))
	s.strength_growth = float(d.get("strength_growth", 2))
	s.agility_growth = float(d.get("agility_growth", 2))
	s.intelligence_growth = float(d.get("intelligence_growth", 2))
	s.base_hp = float(d.get("base_hp", 0))
	s.base_mana = float(d.get("base_mana", 0))
	s.base_armor = float(d.get("base_armor", 0))
	s.skills = PackedStringArray(d.get("skills", []))
	return s
