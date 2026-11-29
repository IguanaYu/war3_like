extends RefCounted
## 英雄身上一个技能的运行时状态：现在几级、冷却还剩多久。静态数据在同名的 SkillData 里。

var data: SkillData
var level: int = 0                  # 0 = 还没学
var cooldown_left: float = 0.0      # 距离能再放还有几秒


func _init(skill_data: SkillData) -> void:
	data = skill_data


func tick(delta: float) -> void:
	if cooldown_left > 0.0:
		cooldown_left -= delta


func is_learned() -> bool:
	return level > 0


func is_ready() -> bool:
	return level > 0 and cooldown_left <= 0.0


func mana_cost() -> int:
	return data.mana_cost(level)


## 这一级的参数
func params() -> Dictionary:
	return data.params(level)


## 刚放完：开始冷却
func start_cooldown() -> void:
	cooldown_left = data.cooldown(level)


## 升一级。返回 false 表示不能升
func level_up() -> bool:
	if level >= data.level_count():
		return false
	level += 1
	cooldown_left = 0.0
	return true


## 冷却剩余的比例 0~1（界面画遮罩用）
func cooldown_fraction() -> float:
	var total := data.cooldown(level)
	return clampf(cooldown_left / total, 0.0, 1.0) if total > 0.0 and level > 0 else 0.0
