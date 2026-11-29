class_name PlayerState
extends RefCounted
## 一个势力的资源、科技、人口和难度参数。
## 玩家英雄属于 team = World.TEAM_ALLY 的友方势力（基地归 AI 队友，但英雄和队友同阵营）。

signal resources_changed(player: PlayerState)

var id: int = 0
var team: int = 0                  # World.TEAM_ALLY / TEAM_ENEMY / TEAM_NEUTRAL
var faction: String = "human"      # human / orc / neutral
var gold: int = 0
var lumber: int = 0
var tier: int = 1                  # 科技等级：1 = 一本，2 = 二本
var upgrades: Dictionary = {}      # "attack" / "armor" -> 已研究等级
var income_mult: float = 1.0       # 采集到的资源乘这个数：难度倍率，加上清掉经济营地的加成（PR6）
var food_cap: int = 0              # 建筑提供的人口（建筑建成 / 被毁时增减）
var food_used: int = 0             # 单位占用的人口（单位生成 / 死亡时增减）


func can_afford(gold_cost: int, lumber_cost: int = 0) -> bool:
	return gold >= gold_cost and lumber >= lumber_cost


## 资源够就扣掉并返回 true；不够返回 false，什么都不动
func spend(gold_cost: int, lumber_cost: int = 0) -> bool:
	if not can_afford(gold_cost, lumber_cost):
		return false
	gold -= gold_cost
	lumber -= lumber_cost
	resources_changed.emit(self)
	return true


func refund(gold_cost: int, lumber_cost: int = 0) -> void:
	gold += gold_cost
	lumber += lumber_cost
	resources_changed.emit(self)


## 工人交付资源。kind = "gold" / "lumber"；会乘上难度倍率
func add_resource(kind: String, amount: float) -> void:
	var value := int(round(amount * income_mult))
	if kind == "gold":
		gold += value
	else:
		lumber += value
	resources_changed.emit(self)


## 通关奖励、野怪赏金等不走难度倍率的直接加钱
func add_gold_flat(amount: int) -> void:
	gold += amount
	resources_changed.emit(self)


## 直接加木头（营地奖励用），不走难度倍率
func add_lumber_flat(amount: int) -> void:
	lumber += amount
	resources_changed.emit(self)


func upgrade_level(key: String) -> int:
	return int(upgrades.get(key, 0))


## 某项升级是否已到顶级
func is_upgrade_maxed(key: String) -> bool:
	var levels: Array = DataRegistry.const_value("upgrades.%s.levels" % key, [])
	return upgrade_level(key) >= levels.size()
