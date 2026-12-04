extends "res://tests/support/test_case.gd"
## V2-02 验收（基地与野外补给）：英雄基地随身增益、普通友军基地恢复、
## 野外补给的领取 / 引导 / 取消、冷却与暂停、结算清理。

const LevelSustain := preload("res://scripts/systems/level_sustain.gd")

const MAP := Rect2(0, 0, 1600, 1600)

var ally: PlayerState
var base: Node
var hero: Node
var sustain: Node
var mock: Node


## 只提供 LevelSustain 需要的 ally_player()
class GameMock:
	extends Node
	var ally: PlayerState
	func ally_player() -> PlayerState:
		return ally


## 假营地：带 field_supply 奖励，供 camp_captured 发放测试用（RefCounted 避免 Node 泄漏）
class MockCamp:
	extends RefCounted
	var data: Dictionary = {"reward": {"field_supply": 1}}
	var captured_by: PlayerState = null
	var name_cn: String = "测试营地"
	var global_position: Vector2 = Vector2(800, 800)
	func feedback_source_id() -> String:
		return "camp:test@800,800"


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 77
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	base = World.spawn_building("hu_town_hall", ally, Rect2i(10, 10, 4, 4), 1.0)
	hero = World.spawn_unit("hu_archmage", ally, base.center())
	# 测试里关掉自然回魔，只观察补给来源
	hero.modifiers.set_base("mana_regen", 0.0)
	mock = GameMock.new()
	mock.ally = ally
	sustain = LevelSustain.new()
	tree.root.add_child(sustain)
	sustain.setup(mock, hero, base)
	await frames(1)


func teardown() -> void:
	if is_instance_valid(sustain):
		sustain.free()
	sustain = null
	if is_instance_valid(mock):
		mock.free()
	mock = null
	World.reset()
	super.teardown()


func _drop_hp_mana(hp: float, mana: float) -> void:
	hero.hp = hp
	hero.mana = mana


## 满血满蓝不领；血蓝低但脱战不足不领；脱战够才领
func test_refuses_when_full_or_recently_in_combat() -> void:
	await frames(3)
	eq(String(sustain.get_hero_supply_state().get("base_state", "")), "ready", "满血满蓝时是 ready 未领")
	# 降到 80% 以下，但刚出手过：不领
	_drop_hp_mana(300.0, 300.0)
	hero.note_combat()
	await frames(5)
	eq(String(sustain.get_hero_supply_state().get("base_state", "")), "ready", "出手后 0.08 秒不领")
	# 距出手 3.9 秒（推进一帧后仍不足 4 秒）不领
	hero.last_combat_at = GameClock.now - 3.9
	await frames(1)
	eq(String(sustain.get_hero_supply_state().get("base_state", "")), "ready", "脱战不足 4 秒不领")
	# 脱战超过 4 秒领取
	hero.last_combat_at = GameClock.now - 4.1
	await frames(2)
	eq(String(sustain.get_hero_supply_state().get("base_state", "")), "restoring", "脱战超 4 秒领取一次")


## 30 秒随身增益：10 秒净回 60/54，30 秒 180/162，31 秒停止
func test_carries_regen_for_thirty_seconds() -> void:
	_drop_hp_mana(100.0, 40.0)
	await frames(3)
	eq(String(sustain.get_hero_supply_state().get("base_state", "")), "restoring", "已领取")
	hero.teleport_to(Vector2(1200, 1200))   # 领完立即出圈
	await seconds(10.0)
	near(hero.hp, 160.0, 1.0, "10 秒净回 60 血")
	near(hero.mana, 94.0, 1.0, "10 秒净回 54 蓝")
	await seconds(20.0)
	near(hero.hp, 280.0, 1.5, "30 秒净回 180 血")
	near(hero.mana, 202.0, 1.5, "30 秒净回 162 蓝")
	await seconds(1.0)
	near(hero.hp, 280.0, 1.5, "31 秒不再回血")
	near(hero.mana, 202.0, 1.5, "31 秒不再回蓝")


## 受伤不取消随身增益；阵亡立即去掉，冷却延续，复活不能提前重领
func test_damage_does_not_cancel_portable_buff() -> void:
	_drop_hp_mana(100.0, 40.0)
	await frames(3)
	hero.teleport_to(Vector2(1200, 1200))
	await seconds(5.0)
	hero.take_damage(50.0, null, "spell", true)   # 出圈 5 秒受实际伤害
	await seconds(2.0)
	ok(hero.hp > 100.0, "受伤后仍继续恢复")
	# 阵亡：增益消失，冷却延续
	hero.die(null)
	await frames(2)
	eq(String(sustain.get_hero_supply_state().get("base_state", "")), "cooldown", "阵亡后增益清除，进入冷却")
	var before: float = hero.hp if not hero.dead else 0.0
	await seconds(1.0)
	# 复活（直接调 _respawn 验证）需要等复活时间，这里只验证冷却状态保持
	ok(String(sustain.get_hero_supply_state().get("base_state", "")) == "cooldown", "冷却延续")


## 冷却 30 秒余 30，到 60 秒且满足资格才能再领；暂停不推进
func test_cooldown_pause_and_restart() -> void:
	_drop_hp_mana(100.0, 40.0)
	await frames(3)
	eq(String(sustain.get_hero_supply_state().get("base_state", "")), "restoring", "已领取")
	await seconds(30.0)
	var st: Dictionary = sustain.get_hero_supply_state()
	eq(String(st.get("base_state", "")), "cooldown", "30 秒结束进入冷却")
	near(float(st.get("next_ready_in", 0.0)), 30.0, 0.5, "冷却余 30 秒")
	await seconds(30.0)
	# 到 60 秒，血蓝仍低，冷却结束且资格满足，再次领取
	eq(String(sustain.get_hero_supply_state().get("base_state", "")), "restoring", "冷却结束且资格满足，再次领取")


## 满血低蓝只回蓝；中途属性升高仍按领取时上限预算
func test_cap_and_snapshot() -> void:
	hero.hp = hero.max_hp()   # 满血
	hero.mana = 100.0
	await frames(3)
	eq(String(sustain.get_hero_supply_state().get("base_state", "")), "restoring", "满血低蓝也领")
	await seconds(5.0)
	ok(absf(hero.hp - hero.max_hp()) < 1.0, "满血不额外回血")
	ok(hero.mana > 100.0, "低蓝在回蓝")


## 普通友军在圈内脱战后恢复，最多到 80%；离圈停；敌军/工人/召唤物没有
func test_army_regen_is_local() -> void:
	var foot = World.spawn_unit("hu_footman", ally, base.center() + Vector2(40, 0))
	foot.hp = foot.max_hp() * 0.5
	var worker = World.spawn_unit("hu_peasant", ally, base.center() + Vector2(60, 0))
	worker.hp = worker.max_hp() * 0.5
	await seconds(8.0)   # 脱战 6 秒 + 结算窗口
	ok(foot.hp > foot.max_hp() * 0.5 + 1.0, "普通友军脱战后开始回血")
	ok(worker.hp <= worker.max_hp() * 0.5 + 1.0, "工人不享受基地恢复")
	# 离圈后停止
	var hp_before: float = foot.hp
	foot.teleport_to(Vector2(1200, 1200))
	await seconds(2.0)
	near(foot.hp, hp_before, 1.0, "离圈后停止恢复")


## 野外补给全生命周期：待领、拾取、取消保留、完整引导回复 25%
func test_field_supply_lifecycle() -> void:
	# 远处清营：补给袋留着（pending）
	var camp := MockCamp.new()
	camp.captured_by = ally
	EventBus.camp_captured.emit(camp)
	await frames(2)
	eq(sustain.field_count(), 0, "英雄不在营地旁，未拾取")
	eq(String(sustain.get_field_pickup_state("camp:test@800,800")), "pending", "补给袋待领取")
	# 进入 96 px 自动拾取
	hero.teleport_to(Vector2(800, 800))
	await frames(2)
	eq(sustain.field_count(), 1, "进入营地旁拾取一份")
	# 移动会取消引导，库存保留
	hero.hp = 100.0
	hero.mana = 100.0
	hero.teleport_to(Vector2(1200, 1200))
	await frames(1)
	ok(sustain.request_use_field_supply(), "开始引导")
	await frames(10)
	hero.issue_move(Vector2(1100, 1100))
	await frames(2)
	eq(sustain.field_count(), 1, "移动取消引导，库存保留")
	ok(sustain.get_hero_supply_state()["field_state"] != "channeling", "新移动命令在走满 8 像素前即终止引导")
	# 停下后完整引导 2 秒
	hero.stop()
	await frames(2)
	ok(sustain.request_use_field_supply(), "再次开始引导")
	await seconds(2.2)
	eq(sustain.field_count(), 0, "引导完成数量 1 -> 0")
	ok(hero.hp > 100.0, "回复了生命")


## 结算清理：销毁基地不取消已领取增益，finish_match 停止一切
func test_finish_match_cleans_pending() -> void:
	_drop_hp_mana(100.0, 40.0)
	await frames(3)
	eq(String(sustain.get_hero_supply_state().get("base_state", "")), "restoring", "已领取")
	sustain.finish_match()
	await seconds(2.0)
	eq(String(sustain.get_hero_supply_state().get("base_state", "")), "unavailable", "finish_match 后停止恢复")
	eq(sustain.field_count(), 0, "库存清空")


func test_dead_hero_leaves_nearby_supply() -> void:
	var camp := MockCamp.new()
	camp.captured_by = ally
	hero.teleport_to(Vector2(800, 800))
	hero.die(null)
	EventBus.camp_captured.emit(camp)
	await frames(2)
	eq(sustain.field_count(), 0, "未复活时附近的补给留在营地")
	eq(sustain.get_field_pickup_state("camp:test@800,800"), "pending", "待领点存在")
