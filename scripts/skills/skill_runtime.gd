extends RefCounted
## 英雄身上一个技能的运行时状态：现在几级、冷却还剩多久。静态数据在同名的 SkillData 里。
## 耗蓝和冷却可以乘英雄身上的倍率（技能卡、装备）：hero.setup() 里 bind(self)，
## 没绑英雄（测试里单独造的）就按数据里的值。

var data: SkillData
var level: int = 0                  # 0 = 还没学
var cooldown_left: float = 0.0      # 距离能再放还有几秒
var hero = null                     # 可选的英雄引用：读它的技能倍率表（skill_mod）


func _init(skill_data: SkillData) -> void:
	data = skill_data


## 绑定英雄（hero.setup() 里调用）。耗蓝和冷却从这以后乘倍率
func bind(hero_node) -> void:
	hero = hero_node


func tick(delta: float) -> void:
	if cooldown_left > 0.0:
		cooldown_left -= delta


func is_learned() -> bool:
	return level > 0


func is_ready() -> bool:
	return level > 0 and cooldown_left <= 0.0


func mana_cost() -> int:
	var base := data.mana_cost(level)
	if hero != null:
		return roundi(base * hero.skill_mod(data.key, "mana_mult"))
	return base


## 这一级的参数
func params() -> Dictionary:
	return data.params(level)


## 这一级的冷却总时长：数据里的冷却乘上冷却倍率
func cooldown_total() -> float:
	var total := float(data.cooldown(level))
	if hero != null:
		total *= hero.skill_mod(data.key, "cooldown_mult")
	return total


## 刚放完：开始冷却
func start_cooldown() -> void:
	cooldown_left = cooldown_total()


## 升一级。返回 false 表示不能升
func level_up() -> bool:
	if level >= data.level_count():
		return false
	level += 1
	return true


## 冷却剩余的比例 0~1（界面画遮罩用）
func cooldown_fraction() -> float:
	var total := cooldown_total()
	return clampf(cooldown_left / total, 0.0, 1.0) if total > 0.0 and level > 0 else 0.0
