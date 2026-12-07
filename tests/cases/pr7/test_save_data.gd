extends "res://tests/support/test_case.gd"
## PR7 验收（存档）：新存档、结算加功勋和解锁、读档、坏文件不当机。
## 功勋规则按 V3-12 改：第一次通关额外给 50，重复通关只有基础的，失败清营照给再补 20。

const TEST_PATH := "user://test_save.json"

var tutorial: Dictionary
var standard: Dictionary
var real_path: String


func setup() -> void:
	World.reset()
	PathGrid.setup(Rect2(0, 0, 1600, 1600))
	real_path = SaveData.file_path
	SaveData.file_path = TEST_PATH
	SaveData.reset()
	tutorial = DataRegistry.get_level("tutorial")
	standard = DataRegistry.get_level("standard")


func teardown() -> void:
	super.teardown()
	SaveData.reset()
	SaveData.file_path = real_path
	SaveData.load_data()


func test_new_save_unlocks_only_the_first_level() -> void:
	eq(SaveData.merits, 0, "新存档没有功勋")
	ok(SaveData.is_level_unlocked("tutorial"), "第一关是开的")
	ok(not SaveData.is_level_unlocked("standard") and not SaveData.is_level_unlocked("boss"), "后两关锁着")
	ok(not SaveData.is_level_cleared("tutorial"), "没通关过")


func test_victory_adds_merit_and_unlocks_the_next_level() -> void:
	var gain: int = SaveData.record_result(tutorial, true, 500.0, 2)
	eq(gain, 170, "首通：100 + 两个营地 20 + 首通的 50")
	eq(SaveData.merits, 170, "功勋记在账上")
	ok(SaveData.is_level_unlocked("standard"), "第二关解锁了")
	ok(not SaveData.is_level_unlocked("boss"), "第三关还锁着")
	near(float(SaveData.best_result("tutorial")["time"]), 500.0, 0.001, "记下最快通关时间")
	eq(int(SaveData.best_result("tutorial")["camps"]), 2, "记下清营数")
	ok(FileAccess.file_exists(TEST_PATH), "存档写到了文件里")


func test_replaying_a_cleared_level_gives_the_base_merit() -> void:
	SaveData.record_result(tutorial, true, 500.0, 0)
	eq(SaveData.record_result(tutorial, true, 400.0, 0), 100, "再通关一次给基础的 100")
	near(float(SaveData.best_result("tutorial")["time"]), 400.0, 0.001, "但更快的时间会记下来")
	SaveData.record_result(tutorial, true, 600.0, 0)
	near(float(SaveData.best_result("tutorial")["time"]), 400.0, 0.001, "更慢的不覆盖")


func test_defeat_gives_full_camp_merit_plus_consolation_and_unlocks_nothing() -> void:
	eq(SaveData.record_result(standard, false, 300.0, 2), 40, "失败：两个营地照给，再补 20")
	eq(SaveData.merits, 40, "只有这一点")
	ok(not SaveData.is_level_unlocked("boss"), "失败不解锁下一关")
	ok(not SaveData.is_level_cleared("standard"), "失败不算通关")


func test_load_restores_everything() -> void:
	SaveData.record_result(tutorial, true, 480.0, 3)
	SaveData.record_result(DataRegistry.get_level("standard"), true, 900.0, 4)
	var merits: int = SaveData.merits
	SaveData.merits = 0
	SaveData.load_data()
	eq(SaveData.merits, merits, "功勋读回来了")
	ok(SaveData.is_level_unlocked("boss"), "解锁状态读回来了")
	near(float(SaveData.best_result("standard")["time"]), 900.0, 0.001, "成绩读回来了")


func test_broken_file_is_treated_as_a_new_save() -> void:
	SaveData.record_result(tutorial, true, 500.0, 0)
	var f := FileAccess.open(TEST_PATH, FileAccess.WRITE)
	f.store_string("这不是 JSON")
	f.close()
	SaveData.load_data()
	eq(SaveData.merits, 0, "读不懂就从头开始")
	ok(SaveData.is_level_unlocked("tutorial") and not SaveData.is_level_unlocked("standard"), "只剩第一关")
	f = FileAccess.open(TEST_PATH, FileAccess.WRITE)
	f.store_string('{"version": 99, "merits": 5000}')
	f.close()
	SaveData.load_data()
	eq(SaveData.merits, 0, "版本不对也不认")


func test_first_level_stays_unlocked_even_if_the_file_says_otherwise() -> void:
	var f := FileAccess.open(TEST_PATH, FileAccess.WRITE)
	f.store_string('{"version": 1, "merits": 50, "best": {}, "unlocked": []}')
	f.close()
	SaveData.load_data()
	eq(SaveData.merits, 50, "其余字段照读")
	ok(SaveData.is_level_unlocked("tutorial"), "第一关永远是开的")
