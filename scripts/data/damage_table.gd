class_name DamageTable
extends RefCounted
## 攻击类型 × 护甲类型的克制倍率，以及护甲减伤公式。
## 克制表由 DataRegistry 在启动时从 data/damage_table.json 载入（官方现行数值）。

const ARMOR_COEF := 0.06

static var _table: Dictionary = {}


## DataRegistry 启动时调用一次
static func load_table(json: Dictionary) -> void:
	_table = json.get("table", {})


## 克制表本体（攻击类型 -> 护甲类型 -> 百分比）。调数值页面就地改它，改动立刻生效
static func table() -> Dictionary:
	return _table


## 克制倍率。未知类型按 1.0 处理
static func multiplier(attack_type: String, armor_type: String) -> float:
	var row: Dictionary = _table.get(attack_type, {})
	return float(row.get(armor_type, 100)) / 100.0


## 护甲对伤害的减免比例。正护甲递减减免，如 5 点护甲减 23.08%。
## 负护甲返回负数，表示受伤增加：-1 点护甲时受伤是 0.94^1 = 1.06 倍（War3 规则）
static func armor_reduction(armor: float) -> float:
	if armor >= 0.0:
		return ARMOR_COEF * armor / (1.0 + ARMOR_COEF * armor)
	return pow(0.94, -armor) - 1.0


## 实际伤害 = 基础伤害 × 克制倍率 × (1 - 护甲减免)
static func compute(base: float, attack_type: String, armor: float, armor_type: String) -> float:
	return base * multiplier(attack_type, armor_type) * (1.0 - armor_reduction(armor))
