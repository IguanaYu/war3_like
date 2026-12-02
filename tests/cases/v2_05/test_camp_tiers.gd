extends "res://tests/support/test_case.gd"
## V2-05 验收（营地分级与关卡布置）：三关营地数、explicit 布局与路径、配置校验、
## 轻营奖励、中营野战补给、查看字典、signal_radius、蓝图表与实例 ID。

const LevelBuilder := preload("res://scripts/systems/level_builder.gd")

const MAP := Rect2(0, 0, 1600, 1600)
const CAMP_POS := Vector2(800, 800)

var ally: PlayerState
var enemy: PlayerState


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 91
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)


func _make_camp(key: String, killer_team: PlayerState, placement: Dictionary = {}) -> Dictionary:
	var camp = World.spawn_camp(key, CAMP_POS, placement)
	var killer = World.spawn_unit("hu_footman", killer_team, CAMP_POS + Vector2(60, 0))
	await frames(2)
	return {"camp": camp, "killer": killer}


func _clear(camp, killer) -> void:
	for g in camp.guards.duplicate():
		g.take_damage(99999.0, killer, "spell", true)
	await frames(2)


## 三关营地数：教学 3、标准 8、Boss 8；教学是 explicit 三档
func test_build_level_camp_counts() -> void:
	var tut: Dictionary = LevelBuilder.build_level("tutorial")
	eq(tut["camps"].size(), 3, "教学 3 个营地")
	var ids := {}
	var tiers := {}
	for camp in World.camps:
		ids[camp.camp_instance_id] = true
		tiers[camp.data.get("tier", "")] = true
	eq(World.camps.size(), 3, "教学都登记了")
	ok(ids.has("tutorial_scouts") and ids.has("tutorial_trolls") and ids.has("tutorial_ogres"), "三个实例 ID 齐全")
	ok(tiers.has("light") and tiers.has("medium") and tiers.has("heavy"), "轻中重三档都有")
	var first = World.camps[0]
	near(first.global_position.x, 816.0, 0.01, "首营 x 坐标")
	near(first.global_position.y, 1552.0, 0.01, "首营 y 坐标")
	eq(first.blueprint_pool.size(), 6, "首营 6 个蓝图候选")
	World.reset()
	var std: Dictionary = LevelBuilder.build_level("standard")
	eq(std["camps"].size(), 8, "标准 8 个营地")
	World.reset()
	var boss: Dictionary = LevelBuilder.build_level("boss")
	eq(boss["camps"].size(), 8, "Boss 8 个营地")
	World.reset()


## explicit 布局的配置校验：重复 ID、蓝图池数量错误
func test_validate_camp_placements() -> void:
	var level := {
		"key": "t", "camp_layout": "explicit",
		"camps": [
			{"id": "a", "key": "v2_gnoll_scouts", "pos": [800, 800]},
			{"id": "a", "key": "v2_troll_watch", "pos": [500, 500]},
		],
	}
	var errors := LevelBuilder.validate_camp_placements(level)
	ok(not errors.is_empty(), "重复 ID 报错：%s" % str(errors))
	var level2 := {
		"key": "t", "camp_layout": "explicit",
		"camps": [{"id": "a", "key": "v2_gnoll_scouts", "pos": [800, 800], "blueprint_pool": ["x", "y"]}],
	}
	var errors2 := LevelBuilder.validate_camp_placements(level2)
	ok(not errors2.is_empty(), "蓝图池数量错误报错：%s" % str(errors2))


## 轻营友方最后击杀：+100/+40、采集 +0.05、英雄 +140 XP
func test_light_camp_capture_rewards() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(300, 300))
	await frames(2)
	var gold_before: int = ally.gold
	var lumber_before: int = ally.lumber
	var made = await _make_camp("v2_gnoll_scouts", ally)
	await _clear(made["camp"], made["killer"])
	eq(ally.gold, gold_before + 100, "+100 金")
	eq(ally.lumber, lumber_before + 40, "+40 木")
	near(ally.income_mult, 1.05, 0.001, "采集 +0.05")
	near(hero.xp, 140.0, 0.001, "英雄 +140 XP（远距离无击杀经验）")
	eq(made["camp"].guards.size(), 0, "两个斥候都死了")


## 中营奖励带 field_supply=1（02 通过 camp_captured 读取）
func test_medium_camp_field_supply() -> void:
	var made = await _make_camp("v2_troll_watch", ally)
	eq(int(made["camp"].data.get("reward", {}).get("field_supply", 0)), 1, "中营带野战补给")
	await _clear(made["camp"], made["killer"])
	ok(made["camp"].is_captured, "中营清掉了")


## 查看字典：实例 ID、分级、守卫、奖励行
func test_camp_inspect_details() -> void:
	var made = await _make_camp("v2_gnoll_scouts", ally, {"id": "tutorial_scouts", "blueprint_pool": ["kobold_barracks", "armory", "hero_workshop", "recruiting_post", "field_infirmary", "siege_workshop"]})
	var d: Dictionary = made["camp"].get_inspect_details()
	eq(String(d.get("id", "")), "tutorial_scouts", "实例 ID")
	eq(String(d.get("tier", "")), "light", "轻型")
	eq(String(d.get("tier_label", "")), "轻型", "分级名")
	eq(int(d.get("guard_count", 0)), 2, "两个守卫")
	ok(int(d.get("guard_total", 0)) == 2, "守卫总数 2")
	var lines: Array = d.get("reward_lines", [])
	var joined := "".join(lines)
	ok(joined.contains("+100 金"), "奖励行有金木：%s" % joined)
	ok(joined.contains("三选一"), "奖励行有蓝图：%s" % joined)


## signal_radius：新营地用可见圈，legacy 用 320
func test_signal_radius() -> void:
	var light = World.spawn_camp("v2_gnoll_scouts", CAMP_POS)
	await frames(1)
	eq(light.signal_radius(), 112.0, "轻型营地信号半径 = 可见圈")
	light.queue_free()
	var legacy = World.spawn_camp("gnoll_camp", CAMP_POS)
	await frames(1)
	eq(legacy.signal_radius(), 320.0, "legacy 营地信号半径 = 320")
	legacy.queue_free()
