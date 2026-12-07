extends "res://tests/support/test_case.gd"
## PR10：施工、基地威胁、交战节奏、点名营地和资源枯竭。

const ArmyBrainScript := preload("res://scripts/ai/army_brain.gd")
const FactionAIScript := preload("res://scripts/ai/faction_ai.gd")
const ResourceScript := preload("res://scripts/buildings/resource_node.gd")
const WorkerScript := preload("res://scripts/units/worker.gd")

var ally: PlayerState
var enemy: PlayerState


func setup() -> void:
	World.reset()
	PathGrid.setup(Rect2(0, 0, 2400, 1600))
	World.rng.seed = 71
	ally = World.add_player(World.TEAM_ALLY, "human", 1000, 1000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 1000, 1000)


func test_construction_damaged_hp_is_not_healed_by_progress_or_completion() -> void:
	var site = World.spawn_building("hu_farm", ally, Rect2i(18, 26, 2, 2), 0.5)
	var initial_hp: float = site.hp
	site.take_damage(60.0, null, "siege", true)
	var loss: float = initial_hp - site.hp
	ok(loss > 0.0, "工地确实受到了伤害")
	site.add_build_progress(site.stats.build_time * 0.3)
	var intermediate_hp: float = site.stats.hp * (0.1 + 0.9 * site.progress)
	near(site.hp, intermediate_hp - loss, 0.001, "施工保留损伤")
	site.add_build_progress(site.stats.build_time)
	ok(site.is_constructed, "工地完工")
	near(site.hp, site.max_hp() - loss, 0.001, "完工不回血")


func test_only_workers_hammering_contribute_to_construction() -> void:
	var site = World.spawn_building("hu_farm", ally, Rect2i(18, 26, 2, 2), 0.0)
	var first: WorkerScript = World.spawn_worker("hu_peasant", ally, Vector2(535.0, 868.0))
	var second: WorkerScript = World.spawn_worker("hu_peasant", ally, Vector2(960.0, 900.0))
	first.order_construct(site)
	first.job = WorkerScript.Job.CONSTRUCTING
	second.order_construct(site)
	ok(second.is_constructing() and not second.is_actively_building(), "在路上仍然算派工")
	var per_second: float = 1.0 / site.stats.build_time
	site.add_build_progress(1.0)
	near(site.progress, per_second, 0.001, "第二个人仍在路上，不会拖慢施工")
	second.job = WorkerScript.Job.CONSTRUCTING
	site.add_build_progress(1.0)
	site.add_build_progress(1.0)
	near(site.progress, 2.6 * per_second, 0.001, "两个到场工人带来 1.6 倍增量")
	first.apply_stun(5.0)
	ok(not first.is_actively_building(), "眩晕的工人没有在敲")
	site.add_build_progress(1.0)
	near(site.progress, 3.6 * per_second, 0.001, "另一个人仍按一人施工效率继续")


func test_base_ignores_idle_worker_and_scout_but_reports_damage() -> void:
	var hall = World.spawn_building("hu_town_hall", ally, Rect2i(8, 20, 4, 4), 1.0)
	var brain := _army_brain(hall)
	World.spawn_unit("hu_footman", ally, brain.rally_point)
	World.spawn_worker("or_peon", enemy, hall.center() + Vector2(450, 100))
	var invader = World.spawn_unit("or_grunt", enemy, hall.center() + Vector2(450, 0))
	var alerts: Array[String] = []
	listen(EventBus.alert, func(message: String, _pos: Vector2) -> void: alerts.append(message))
	brain.think()
	eq(brain.state, ArmyBrainScript.State.GATHER, "路过的苦工和落单的待命敌兵不触发回防")
	hall.take_damage(20.0, invader)
	brain.think()
	eq(brain.state, ArmyBrainScript.State.DEFEND, "基地实际受到攻击后回防")
	eq(alerts.size(), 1, "向玩家提示一次基地遇袭")
	ok(not alerts.is_empty() and alerts.back().contains("基地遇袭"), "提示说明回防原因")


func test_wave_regroups_after_extended_stall() -> void:
	var hall = World.spawn_building("hu_town_hall", ally, Rect2i(8, 20, 4, 4), 1.0)
	var enemy_hall = World.spawn_building("or_great_hall", enemy, Rect2i(62, 10, 4, 4), 1.0)
	var farm = World.spawn_building("or_orc_burrow", enemy, Rect2i(56, 10, 2, 2), 1.0)
	var brain := _army_brain(hall)
	var fighter = World.spawn_unit("hu_footman", ally, brain.rally_point)
	World.spawn_unit("hu_footman", ally, brain.rally_point + Vector2(32, 32))
	brain._enter_attack(enemy_hall.center(), false)
	brain._attack_deadline = GameClock.now
	farm.take_damage(100000.0, fighter, "siege", true)
	ok(brain._attack_deadline > GameClock.now, "取得攻城成果后继续推进")
	brain._attack_deadline = GameClock.now
	brain.think()
	eq(brain.state, ArmyBrainScript.State.RETREAT, "无成果的进攻超时会撤退")
	brain.think()
	eq(brain.state, ArmyBrainScript.State.GATHER, "回到阵地后重新集结")
	ok(brain._no_attack_before > GameClock.now, "回到阵地后仍有完整的集结窗口")
	brain._enter_attack(enemy_hall.center(), false)
	brain._attack_hard_stop = GameClock.now
	brain.think()
	eq(brain.state, ArmyBrainScript.State.RETREAT, "即使还有空档，也不能超过整波上限")


func test_camp_acknowledgement_is_not_overwritten() -> void:
	var hall = World.spawn_building("hu_town_hall", ally, Rect2i(8, 20, 4, 4), 1.0)
	var brain := _army_brain(hall)
	for i in 4:
		World.spawn_unit("hu_footman", ally, brain.rally_point + Vector2(32 * i, 0))
	brain.first_attack_after = GameClock.now + 300.0
	var camp = World.spawn_camp("camp_normal_medium", Vector2(1400, 950))
	var alerts: Array[String] = []
	listen(EventBus.alert, func(message: String, _pos: Vector2) -> void: alerts.append(message))
	EventBus.ally_signal.emit("attack", camp.global_position + Vector2(28, 0))
	eq(alerts.size(), 1, "点名营地只给一条回执")
	ok(not alerts.is_empty() and alerts.back().contains(camp.name_cn), "回执包含营地名称")
	eq(brain._attack_point, camp.global_position, "正好进攻营地中心")
	ok(camp.guards[0].provoked, "允许友军与营地交战")


func test_workers_switch_to_remaining_resources_and_skip_unfundable_builds() -> void:
	var hall = World.spawn_building("hu_town_hall", ally, Rect2i(8, 20, 4, 4), 1.0)
	var worker: WorkerScript = World.spawn_worker("hu_peasant", ally, Vector2(440.0, 700.0))
	var mine = World.spawn_resource(ResourceScript.Kind.GOLD, Rect2i(16, 20, 3, 3), 50.0)
	var ai: FactionAIScript = FactionAIScript.new()
	ai.configure("human")
	ai.player = ally
	ai.hall = hall
	ai.rally_point = hall.center() + Vector2(315, 0)
	World.add_level_node(ai)
	ai.gold_workers = 0
	ai._tick_workers()
	eq(worker.resource_node, mine, "木头采空以后，伐木工转而采金")
	ally.lumber = 0
	ai._tick_construction()
	eq(ai._saving_for, "", "没有木材收入时，不会为买不起的建筑无限等待")


func _army_brain(hall: Node) -> ArmyBrainScript:
	var brain: ArmyBrainScript = ArmyBrainScript.new()
	brain.configure(ally, hall, hall.center() + Vector2(170, 0))
	World.add_level_node(brain)
	return brain
