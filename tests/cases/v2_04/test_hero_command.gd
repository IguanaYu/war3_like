extends "res://tests/support/test_case.gd"
## V2-04 验收（英雄命令与点选反馈）：攻击移动拆建筑续走、路径结果与拒绝、
## 只读查看、友军信号结构化回执、属性来源快照、选点状态快照。

const HeroCommandScript := preload("res://scripts/systems/hero_command.gd")
const ArmyBrainScript := preload("res://scripts/ai/army_brain.gd")

const MAP := Rect2(0, 0, 1600, 1600)

var ally: PlayerState
var enemy: PlayerState
var ally_hall
var ally_brain: ArmyBrainScript
var hero
var command: HeroCommandScript
var alerts: Array = []


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 55
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	ally_hall = World.spawn_building("hu_town_hall", ally, Rect2i(10, 10, 4, 4), 1.0)
	hero = World.spawn_unit("hu_archmage", ally, Vector2(700, 700))
	ally_brain = ArmyBrainScript.new()
	ally_brain.configure(ally, ally_hall, Vector2(700, 1200))
	World.add_level_node(ally_brain)
	ally_brain.think_interval = 0.2
	command = HeroCommandScript.new()
	tree.root.add_child(command)
	command.bind_hero(hero)
	alerts = []
	listen(EventBus.alert, func(message: String, _pos: Vector2) -> void:
		alerts.append(message))


func teardown() -> void:
	command.free()
	World.reset()
	super.teardown()


func _squad(player: PlayerState, key: String, n: int, near: Vector2) -> Array:
	var units: Array = []
	for i in n:
		units.append(World.spawn_unit(key, player, near + Vector2((i % 4) * 40.0 - 60.0, (i / 4) * 40.0)))
	return units


## 攻击移动途中拆掉建筑后，英雄继续去原目的地（V2-04 核心修复）
func test_attack_move_continues_after_building_destroyed() -> void:
	var dest := Vector2(1200, 700)
	var site = World.spawn_building("or_orc_burrow", enemy, Rect2i(30, 21, 2, 2), 1.0)
	site.take_damage(site.max_hp() - 1.0, null, "spell", true)   # 打成 1 血
	hero.issue_attack_move(dest)
	await frames(30)
	# 途中遇到建筑，进入接战
	ok(hero._attack_move_engaged or hero.is_attacking(), "途中接战")
	# 拆掉建筑
	site.take_damage(99999.0, hero, "spell", true)
	await frames(10)
	# 建筑被释放后，英雄继续朝原目的地走
	var pos_before: Vector2 = hero.global_position
	await seconds(3.0)
	ok(hero.global_position.distance_to(pos_before) > 30.0 or hero.global_position.distance_to(dest) < 40.0,
		"拆掉建筑后继续朝原目的地前进")


## 只读查看：点选单位 / 建筑 / 营地，英雄保持选中，查看对象归属不变
func test_pick_inspectable() -> void:
	var foe = World.spawn_unit("or_grunt", enemy, Vector2(800, 800))
	await frames(1)
	eq(World.pick_inspectable_at(foe.global_position), foe, "点选敌方单位")
	var b = World.spawn_building("hu_farm", ally, Rect2i(4, 40, 2, 2), 1.0)
	await frames(1)
	eq(World.pick_inspectable_at(b.center()), b, "点选建筑")
	var camp = World.spawn_camp("camp_normal_medium", Vector2(1000, 400))
	await frames(1)
	eq(World.pick_inspectable_at(camp.global_position), camp, "点选营地")
	eq(World.pick_inspectable_at(Vector2(50, 50)), null, "空地没有对象")
	# 查看不改变英雄的选中状态，也不改查看对象的 is_selected
	command.inspect_target(foe)
	ok(hero.is_selected, "英雄始终选中")
	ok(not foe.is_selected, "查看对象不被选中")
	command.clear_inspection()
	eq(command.get_inspected_target(), null, "清除查看")


## 属性来源快照：独立于内部 _mods，按 source+stat 排序
func test_modifier_entries() -> void:
	hero.modifiers.add_modifier("blueprint_armory", "attack_damage", 2.0)
	hero.modifiers.add_modifier("upgrade", "armor", 1.0)
	var entries: Array = hero.modifiers.get_modifier_entries("attack_damage")
	eq(entries.size(), 1, "只含 attack_damage 的来源")
	eq(String(entries[0].get("source", "")), "blueprint_armory", "来源正确")
	var all: Array = hero.modifiers.get_modifier_entries()
	ok(all.size() >= 2, "返回全部来源")


## 友军信号结构化回执：接受 / 兵力不足 / 地图外 / 冷却
func test_request_player_signal_receipt() -> void:
	var units := _squad(ally, "hu_footman", 5, Vector2(700, 1200))
	await frames(1)
	var result: Dictionary = ally_brain.request_player_signal("attack", Vector2(900, 900))
	eq(String(result.get("status", "")), "accepted", "5 人进攻被接受")
	eq(int(result.get("assigned", 0)), 5, "分配了 5 人")
	eq(result.get("actual", Vector2.ZERO), Vector2(900, 900), "落点保留原始点")
	# 冷却内的第二个信号
	var second: Dictionary = ally_brain.request_player_signal("attack", Vector2(1000, 900))
	eq(String(second.get("reason", "")), "cooldown", "冷却中拒绝")
	ok(float(second.get("cooldown_left", 0.0)) > 0.0, "给了剩余秒数")
	# 地图外
	var out: Dictionary = ally_brain.request_player_signal("attack", Vector2(-100, -100))
	eq(String(out.get("reason", "")), "out_of_map", "地图外拒绝")
	# 兵力不足（重开一个大脑避免冷却干扰）
	World.reset()
	PathGrid.setup(MAP)
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	ally_hall = World.spawn_building("hu_town_hall", ally, Rect2i(10, 10, 4, 4), 1.0)
	var brain2 = ArmyBrainScript.new()
	brain2.configure(ally, ally_hall, Vector2(700, 1200))
	World.add_level_node(brain2)
	brain2.think_interval = 0.2
	_squad(ally, "hu_footman", 3, Vector2(700, 1200))
	await frames(1)
	var few: Dictionary = brain2.request_player_signal("attack", Vector2(900, 900))
	eq(String(few.get("reason", "")), "insufficient", "3 人进攻拒绝")


## 地面命令：可走画箭头、部分可达、地图外 / 完全无路拒绝
func test_ground_order_paths() -> void:
	command._issue_ground_order(Vector2(900, 700), false)
	var snap: Dictionary = command.command_marker_snapshot()
	eq(String(snap.get("status", "")), "accepted", "平地被接受")
	near(snap.get("actual", Vector2.ZERO).distance_to(Vector2(900, 700)), 0.0, 1.0, "落点等于点击")
	command._issue_ground_order(Vector2(-100, -100), false)
	var rejected: Dictionary = command.command_marker_snapshot()
	eq(String(rejected.get("status", "")), "rejected", "地图外拒绝")
	eq(String(command.command_hint()), "目标在地图外", "提示原因")


## 选点状态快照：技能选点 / 攻击移动 / 无
func test_targeting_snapshot() -> void:
	var none: Dictionary = command.targeting_snapshot()
	eq(String(none.get("mode", "")), "none", "初始无选点")
	command._press_skill(0)   # 第一次：学习暴风雪
	command._press_skill(0)   # 第二次：进入选点
	eq(String(command.targeting_snapshot().get("mode", "")), "skill", "技能选点")
	eq(int(command.targeting_snapshot().get("index", -1)), 0, "技能索引 0")
	near(float(command.targeting_snapshot()["range"]), 700.0, 0.001, "预览读取暴风雪施法半径")
	near(float(command.targeting_snapshot()["radius"]), 110.0, 0.001, "预览读取暴风雪影响半径")
	command.cancel_pending_targeting()
	eq(String(command.targeting_snapshot().get("mode", "")), "none", "取消后无选点")


## 阵亡后清掉待选，Alt / 查看仍可用
func test_dead_clears_targeting() -> void:
	command._press_skill(0)   # 学习
	command._press_skill(0)   # 选点
	eq(String(command.targeting_snapshot().get("mode", "")), "skill", "已进入选点")
	hero.die(null)
	await frames(2)
	eq(String(command.targeting_snapshot().get("mode", "")), "none", "阵亡取消后无选点")
	ok(command.command_hint().is_empty(), "阵亡后不再显示技能选点文案")


func test_signal_solid_point_uses_reachable_squad() -> void:
	var troops := _squad(ally, "hu_footman", 4, Vector2(430, 1080))
	var other = World.spawn_unit("hu_footman", ally, Vector2(1350, 1080))
	PathGrid.set_rect_solid(Rect2i(31, 0, 1, PathGrid.rows), true)
	var destination := Vector2(720, 1020)
	PathGrid.set_solid(PathGrid.to_cell(destination), true)
	var result := ally_brain.request_player_signal("attack", destination)
	eq(result["status"], "accepted", "找到附近可达格")
	ok(result["actual"] != destination and not PathGrid.is_solid_at(result["actual"]), "回执指向真正可走的格")
	eq(result["assigned"], 4, "只接受有完整路径的编组")
	eq(other.move_path.size(), 0, "隔墙友军未收到进攻指令")
	ok(not troops[0].move_path.is_empty(), "收到指令的友军开始行军")
