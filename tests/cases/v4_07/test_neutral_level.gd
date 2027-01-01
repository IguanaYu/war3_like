extends "res://tests/support/test_case.gd"
## V4-07 第一块验收：中立建筑的“威名”——数据和经验等级的计算。规格：docs/plans/v4/07_中立建筑升级.md 第 3、4 节。
##   数据：constants.json 的 neutral_progress 三个数、校验的三种坏数据、调数值路径（立刻生效）；
##   经验和等级：空图上自己造营、自己清——友军清营涨营地的 xp、拨表每分钟涨 20、敌方清的不算；
##   2 / 3 级的门槛、next_level_need、调数值改了门槛等级跟着变（每次现算、不抄状态）。
## 不开 main.tscn：假关卡（只有 ally_player）+ 真的 Shops 节点，照 v5_04 的 FakeGame 办法；
## 时间直接拨 GameClock.now（照 v3_19 的写法）。造营照 v5_04（World.spawn_camp）、清营照 v3_05（圈内步兵结算）。

const ShopsScript := preload("res://scripts/systems/shops.gd")

const MAP := Rect2(0, 0, 2400, 1600)
const TEST_SAVE := "user://test_v4_07_neutral_save.json"
## 四座普通轻营的位置（camp_normal_light，清营经验各 140，总和 560：2 级门槛 140、3 级 336）
const CAMP_SPOTS := [Vector2(600, 400), Vector2(1800, 400), Vector2(600, 1200), Vector2(1800, 1200)]

var ally: PlayerState = null
var enemy: PlayerState = null
var _tuning
var _registry
var _save_path: String = ""
var _fake: Node = null
var shops = null


## shops 需要的假关卡：只有队伍玩家这一个方法。后面几块要什么再补什么
class FakeGame extends Node:
	var ally: PlayerState = null

	func ally_player():
		return ally


func setup() -> void:
	World.reset()
	GameClock.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 47
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	_tuning = tree.root.get_node("Tuning")
	_registry = tree.root.get_node("DataRegistry")
	_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()


func teardown() -> void:
	super.teardown()
	tree.paused = false
	_close_shops()
	_tuning.reset_all()
	_registry.reload_all()
	World.reset()
	GameClock.reset()
	SaveData.file_path = _save_path
	SaveData.load_data()


func _close_shops() -> void:
	if shops != null and is_instance_valid(shops):
		shops.free()
	shops = null
	if _fake != null and is_instance_valid(_fake):
		_fake.free()
	_fake = null


## 重开一段：世界、时钟、路径网格都还原（后面一段另造营，别搅进前一段的总和里）
func _fresh_world() -> void:
	_close_shops()
	World.reset()
	GameClock.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 47


## 空图上挂假关卡和真的 Shops（照 v5_04 的 FakeGame 办法；configure 会连 EventBus 的信号）
func _open_shops() -> void:
	_close_shops()
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	_fake = FakeGame.new()
	_fake.ally = ally
	shops = ShopsScript.new()
	shops.configure(_fake)
	tree.root.add_child(_fake)
	tree.root.add_child(shops)


## 造 n 座普通轻营（照 v5_04 的 World.spawn_camp），返回营地清单
func _make_camps(n: int) -> Array:
	var camps: Array = []
	for i in n:
		camps.append(World.spawn_camp("camp_normal_light", CAMP_SPOTS[i]))
	await frames(2)   # 守卫进场
	return camps


## 用一方的一个步兵当击杀者清掉一个营地（照 v3_05 的写法：人站在营地圈里，圈外守卫挡伤害）
func _clear_camp(camp, player) -> void:
	var killer = World.spawn_unit("hu_footman", player, camp.global_position + Vector2(60, 0))
	await frames(2)
	for g in camp.guards.duplicate():
		if is_instance_valid(g):
			g.take_damage(99999.0, killer, "spell", true)
	await frames(2)
	ok(bool(camp.is_captured), "营地清掉了（%s 清的）" % ("友军" if player == ally else "敌方"))


func _has_line(problems, fragment: String) -> bool:
	for line in problems:
		if String(line).contains(fragment):
			return true
	return false


## 数据：三个数读进来了；校验的三种坏数据都点名；正常数据查不出问题；调数值路径立刻生效
func test_neutral_progress_data_and_validation() -> void:
	near(float(DataRegistry.const_value("neutral_progress.level2_at", 0.0)), 0.25, 0.0001, "2 级门槛是全图的两成半")
	near(float(DataRegistry.const_value("neutral_progress.level3_at", 0.0)), 0.6, 0.0001, "3 级门槛是全图的六成")
	eq(int(DataRegistry.const_value("neutral_progress.per_minute", 0)), 20, "每分钟自动涨 20")
	# 校验：正常数据查不出问题；三种坏数据都被点名
	var doc: Dictionary = (DataRegistry.constants.get("neutral_progress", {}) as Dictionary).duplicate(true)
	eq(Array(DataRegistry.validate_neutral_progress(doc)), [], "正常数据查不出问题")
	var bad: Dictionary = doc.duplicate(true)
	bad["level2_at"] = 1.5
	var problems: Array = DataRegistry.validate_neutral_progress(bad)
	ok(problems.size() >= 1, "比例超过 1 查出来了")
	ok(_has_line(problems, "level2_at"), "点名 level2_at：%s" % str(problems))
	bad = doc.duplicate(true)
	bad["level3_at"] = 0.2
	problems = DataRegistry.validate_neutral_progress(bad)
	ok(problems.size() >= 1, "3 级的门槛不比 2 级大查出来了")
	ok(_has_line(problems, "level3_at"), "点名 level3_at：%s" % str(problems))
	bad = doc.duplicate(true)
	bad["per_minute"] = -5
	problems = DataRegistry.validate_neutral_progress(bad)
	ok(problems.size() >= 1, "per_minute 是负的查出来了")
	ok(_has_line(problems, "per_minute"), "点名 per_minute：%s" % str(problems))
	# 调数值页面能改到（立刻生效，落到数据表；改回默认）
	ok(_tuning.has_path("constants.neutral_progress.level2_at"), "目录里登记过 level2_at")
	ok(_tuning.has_path("constants.neutral_progress.level3_at"), "目录里登记过 level3_at")
	ok(_tuning.has_path("constants.neutral_progress.per_minute"), "目录里登记过 per_minute")
	ok(bool(_tuning.set_value("constants.neutral_progress.level3_at", 0.9, false)["ok"]), "改 level3_at")
	near(float(DataRegistry.const_value("neutral_progress.level3_at", 0.0)), 0.9, 0.0001, "落到数据表")
	_tuning.reset_value("constants.neutral_progress.level3_at", false)
	near(float(DataRegistry.const_value("neutral_progress.level3_at", 0.0)), 0.6, 0.0001, "恢复默认回到 0.6")


## 经验和等级：空图上 4 座轻营（总和 560：2 级 140、3 级 336）。
## 没清是 1 级、经验 0；拨到 61 秒是 20（每分钟 20）；友军清一座 +140 到 2 级、还差 196；
## 清到三座（420 + 20）到 3 级、还差 -1；调数值把 3 级门槛改到 0.9 以后回到 2 级（每次现算）
func test_xp_and_level_math() -> void:
	_fresh_world()
	_open_shops()
	var camps: Array = await _make_camps(4)
	# 没清、时间 0：1 级、0 经验
	eq(shops.neutral_level(), 1, "没清任何营地是 1 级")
	near(shops.neutral_xp(), 0.0, 0.001, "经验是 0")
	# 拨到 61 秒：过了一整个分钟，自动涨 20
	GameClock.now = 61.0
	near(shops.neutral_xp(), 20.0, 0.001, "61 秒时自动涨了 20")
	# 把表拨回去，账干净：友军清一座 +140，到 2 级，还差 196 到 3 级
	GameClock.now = 0.0
	await _clear_camp(camps[0], ally)
	near(shops.neutral_xp(), 140.0, 0.001, "友军清一座涨它的 140")
	eq(shops.neutral_level(), 2, "140 达到 2 级门槛（560 的两成半）")
	eq(String(shops.level_tier()), "medium", "2 级对应中档")
	eq(shops.next_level_need(), 196, "到 3 级还差 336 - 140 = 196")
	# 敌方清掉的不算（另造一座给敌方清，别搅进 560 里）：另开一段
	_fresh_world()
	_open_shops()
	camps = await _make_camps(2)
	await _clear_camp(camps[0], enemy)
	ok(camps[0].captured_by == enemy, "这座是敌方清掉的（前置）")
	await _clear_camp(camps[1], ally)
	near(shops.neutral_xp(), 140.0, 0.001, "敌方清的那座的 140 不算（两座里只有友军那座）")
	eq(shops.neutral_level(), 2, "两座总和 280 的两成半是 70，友军那座 140 够 2 级")
	# 回到主段：清到三座（420 + 20 的自动涨）到 3 级，还差 -1
	_fresh_world()
	_open_shops()
	camps = await _make_camps(4)
	GameClock.now = 61.0
	await _clear_camp(camps[0], ally)
	await _clear_camp(camps[1], ally)
	await _clear_camp(camps[2], ally)
	near(shops.neutral_xp(), 440.0, 0.001, "三座 420 + 每分钟 20 = 440")
	eq(shops.neutral_level(), 3, "440 过了 3 级门槛（560 的六成 336）")
	eq(String(shops.level_tier()), "heavy", "3 级对应重档")
	eq(shops.next_level_need(), -1, "已是最高级，返回 -1")
	# 调数值把 3 级门槛改成 0.9：440 不够 504，回到 2 级（每次现算，不抄状态）
	ok(bool(_tuning.set_value("constants.neutral_progress.level3_at", 0.9, false)["ok"]), "把 3 级门槛改成 0.9")
	eq(shops.neutral_level(), 2, "门槛改了等级跟着变：回到 2 级")
	_tuning.reset_value("constants.neutral_progress.level3_at", false)
	eq(shops.neutral_level(), 3, "恢复默认回到 3 级")
