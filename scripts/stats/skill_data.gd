class_name SkillData
extends Resource
## 一个技能的静态数据。由 DataRegistry 从 data/skills.json 读入。
##
## target 是 targeting 类型，决定怎么施放：
##   point    指定一个地面点（暴风雪）
##   enemy    指定一个敌方单位（风暴之锤）
##   ally     指定一个己方单位或建筑（群体传送）
##   none     不用选目标，按下就放（雷霆一击、天神下凡、召唤水元素）
##   passive  被动，不能主动施放（辉煌光环、重击）
##
## levels 是每一级的参数（法力、冷却、伤害……），由技能效果代码按 key 去读。

@export var key: String = ""
@export var name_cn: String = ""
@export var target: String = "none"
@export var ultimate: bool = false           # 大招：英雄 6 级才能学
@export var range_px: float = 0.0            # 施法距离；0 = 不限
@export var radius_px: float = 0.0           # 作用半径（范围技能、光环）
@export var summon_key: String = ""           # 召唤类技能：召唤出来的单位 key
@export var levels: Array[Dictionary] = []


static func from_dict(d: Dictionary) -> SkillData:
	var s := SkillData.new()
	s.key = String(d.get("key", ""))
	s.name_cn = String(d.get("name_cn", s.key))
	s.target = String(d.get("target", "none"))
	s.ultimate = bool(d.get("ultimate", false))
	s.range_px = float(d.get("range_px", 0))
	s.radius_px = float(d.get("radius_px", 0))
	s.summon_key = String(d.get("summon", ""))
	for entry in d.get("levels", []):
		s.levels.append(entry)
	return s


func level_count() -> int:
	return levels.size()


## 第 level 级（从 1 开始）的参数
func params(level: int) -> Dictionary:
	if level < 1 or level > levels.size():
		return {}
	return levels[level - 1]


func mana_cost(level: int) -> int:
	return int(params(level).get("mana", 0))


func cooldown(level: int) -> float:
	return float(params(level).get("cooldown", 0.0))


## 学到第 level 级需要的英雄等级。普通技能 1 / 3 / 5 / 7 / 9 级，大招 6 / 11 / 16 级
func min_hero_level(level: int) -> int:
	var table: Array = DataRegistry.hero_rules.get("ultimate_min_hero_level" if ultimate else "skill_min_hero_level", [])
	if level < 1 or level > table.size():
		return 9999
	return int(table[level - 1])
