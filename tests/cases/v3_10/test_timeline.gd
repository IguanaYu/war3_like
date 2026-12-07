extends "res://tests/support/test_case.gd"
## V3-10 第 1 小块（新时间轴的教学关布局）：五波的固定数据、搭建时的校验、
## 每波按本局种子抽一套兵种方案、平时也有下一波的预告、调数值目录的按关嵌套。
## 改道、守住大波的奖励和界面是下一小块，这里不测。

const LevelBuilder := preload("res://scripts/systems/level_builder.gd")

## w_1000 的三套方案（规格第 2 节），抽方案测试按编成签名对号
const W1000_VARIANTS := [
	"or_grunt:5、or_headhunter:3、or_shaman:2",
	"or_grunt:6、or_headhunter:4",
	"or_grunt:4、or_headhunter:4、or_shaman:3",
]

var bases: Dictionary
var enemy: Dictionary
var director: Node
var transitions: Array[String]


func setup() -> void:
	tree.paused = false
	World.reset()
	World.rng.seed = 20261128
	bases = LevelBuilder.build_level("tutorial")
	enemy = bases["enemy"]
	director = enemy["wave_controller"]
	director.set_physics_process(false)
	transitions = []
	listen(director.wave_state_changed, func(id: String, state: String, _when: float) -> void:
		transitions.append(id + ":" + state))


func teardown() -> void:
	# 抽方案的测试里重搭过关卡：旧导演已经随 World.reset() 释放，先从名单里摘掉，
	# 免得基类去 is_connected 一个空对象
	if not is_instance_valid(director):
		_connections = _connections.filter(func(connection: Array) -> bool:
			return is_instance_valid(connection[0].get_object()))
	super.teardown()
	tree.paused = false
	Tuning.reset_all()
	DataRegistry.reload_all()
	World.reset()


func _at(time: float) -> Dictionary:
	GameClock.now = time
	director._step(time)
	return director.snapshot()


## 一波编成的签名："兵种:数量、兵种:数量"
func _signature(wave: Dictionary) -> String:
	var parts := PackedStringArray()
	for group: Dictionary in wave["units"]:
		parts.append("%s:%d" % [group["key"], group["count"]])
	return "、".join(parts)


func _wave_signatures(seed_value: int) -> Array:
	var built: Dictionary = LevelBuilder.build_level("tutorial", seed_value)
	var result: Array = []
	for wave in built["enemy"]["wave_controller"]._waves:
		result.append(_signature(wave))
	return result


func test_tutorial_layout_builds() -> void:
	ok(not bases.has("error"), "教学关搭得起来，校验无错（%s）" % str(bases.get("error", "")))
	eq(World.buildings_of(enemy["player"]).size(), 8, "兽族八栋建筑（主堡旁边多了个地堡）")
	eq(World.alive_units_of(enemy["player"]).size(), 6, "六名开局守卫")
	eq(enemy["player"].food_used, 15, "驻军人口 15")
	eq(enemy["player"].food_cap, 41, "建筑人口 41（主堡 11 + 三个地堡 30）")
	eq(bases["round_seed"], 20261128, "本局种子原样带回")


func test_five_waves_schedule() -> void:
	var snapshot: Dictionary = director.snapshot()
	eq(snapshot["scheduled_count"], 5, "教学关预设五波")
	var times: Array[float] = []
	var ids: Array[String] = []
	for wave in director._waves:
		times.append(float(wave["launch_at"]))
		ids.append(String(wave["id"]))
	eq(ids, ["w_0300", "w_0530", "w_1000", "w_1300", "w_1600"], "五波的 ID")
	eq(times, [180.0, 330.0, 600.0, 780.0, 960.0], "出发时刻 3:00 / 5:30 / 10:00 / 13:00 / 16:00")
	var waves: Dictionary = snapshot["waves"]
	eq(bool(waves["w_1000"]["big"]), true, "10:00 是大波")
	eq(bool(waves["w_1600"]["big"]), true, "16:00 是大波")
	eq(bool(waves["w_0300"]["big"]), false, "3:00 不是大波")
	eq(bool(waves["w_1300"]["big"]), false, "13:00 不是大波")


func test_variant_draw_is_seed_determined() -> void:
	# 同一个种子搭两次：五波抽到的编成完全一样
	eq(_wave_signatures(20261128), _wave_signatures(20261128), "同一个种子搭两次，五波的方案完全一样")
	# 换 30 个种子：w_1000 三套都出现，每一套至少一次
	var counts := {}
	for i in 30:
		var signatures: Array = _wave_signatures(1000 + i)
		var big_wave: String = signatures[2]
		counts[big_wave] = int(counts.get(big_wave, 0)) + 1
	eq(counts.size(), 3, "30 个种子里 w_1000 三套方案都出现过")
	for variant: String in W1000_VARIANTS:
		ok(int(counts.get(variant, 0)) >= 1, "方案「%s」至少抽中一次（实际 %d 次）" % [variant, int(counts.get(variant, 0))])


func test_scheduled_forecast_in_peacetime() -> void:
	var forecast: Dictionary = director.snapshot()["forecast"]
	eq(String(forecast["wave_id"]), "w_0300", "开局预告最早的一波")
	eq(String(forecast["state"]), "scheduled", "平时是 scheduled")
	eq(float(forecast["launch_at"]), 180.0, "预告里带出发时刻")
	eq(String(forecast["source_id"]), "mid_post", "这一波从前哨出发")
	var drawn: Array = director._waves[0]["units"]
	eq(forecast["units"].size(), drawn.size(), "预告的兵种数和抽中的那套一致")
	for i in drawn.size():
		eq(String(forecast["units"][i]["key"]), String(drawn[i]["key"]), "预告第 %d 个兵种" % (i + 1))
		eq(String(forecast["units"][i]["name"]), DataRegistry.get_unit(drawn[i]["key"]).name_cn, "预告第 %d 个名称" % (i + 1))
		eq(int(forecast["units"][i]["count"]), int(drawn[i]["count"]), "预告第 %d 个数量" % (i + 1))
	# 到点前 0.05 秒还是 scheduled；160.00 整变 warned，同一转换只发一次
	eq(String(_at(159.95)["forecast"]["state"]), "scheduled", "159.95 还没预警")
	eq(transitions, [], "平时的预告不发状态信号")
	transitions.clear()
	eq(String(_at(160.0)["forecast"]["state"]), "warned", "160.00 变预警")
	eq(transitions, ["w_0300:warned"], "预警发一次 wave_state_changed")


func test_tuning_catalog_paths() -> void:
	var path := "levels.levels.tutorial.enemy_layout.waves[id=w_0300].launch_at"
	ok(Tuning.has_path(path), "出发时间在可调目录里：%s" % path)
	var entry := {}
	for candidate in Tuning.entries():
		if candidate["path"] == path:
			entry = candidate
			break
	eq(String(entry.get("section", "")), "敌军波次：什么时候来 · 初到边境 · 3:00 那波", "小节名按关嵌套")
