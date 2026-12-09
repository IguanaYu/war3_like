extends "res://tests/support/test_case.gd"
## V3-19B 存档文件（第 1 小块的三条）：写和读、读不了、删。
## LevelSave.dir 指到别的目录，不碰玩家的真存档（war3_like_save.json）。

const LevelSaveScript := preload("res://scripts/systems/level_save.gd")

const TEST_DIR := "user://test_v3_19_save/"
const LEVEL := "standard"

var _old_dir: String = ""


func setup() -> void:
	_old_dir = LevelSaveScript.dir
	LevelSaveScript.dir = TEST_DIR
	DirAccess.make_dir_recursive_absolute(TEST_DIR)
	LevelSaveScript.erase(LEVEL)


func teardown() -> void:
	super.teardown()
	LevelSaveScript.erase(LEVEL)
	LevelSaveScript.dir = _old_dir


## 手写一份像样的 state（capture 攒出来的那几块各挑一项）。
## 数字一律写小数：JSON 读回来所有数字都是浮点，整数和浮点在字典的深比较里不相等
func _sample_state() -> Dictionary:
	return {
		"level_key": LEVEL, "round_seed": 7.0, "hero_key": "hu_archmage", "time": 100.5,
		"camera_center": [640.0, 360.0],
		"sides": {"ally": {"gold": 320.0, "lumber": 80.0, "tier": 1.0,
			"upgrades": {"attack": 0.0, "armor": 1.0}, "income_mult": 1.0, "income_sources": {},
			"ally_blueprint_training_rate": 1.0, "training_rate_by_unit": {"hu_footman": 0.8},
			"ally_blueprint_vs_building_mult": 1.0}},
		"resources": [{"cells": [10.0, 4.0, 3.0, 3.0], "kind": "gold", "amount": 11990.0}],
		"camps": [{"id": "std_mine", "captured": true, "by": "ally", "guards": []}],
		"buildings": [{"side": "ally", "key": "hu_town_hall", "cells": [4.0, 4.0, 4.0, 4.0], "hp": 1500.0,
			"progress": 1.0, "constructed": true, "queue": ["hu_footman"], "train_left": 3.5,
			"researching": "", "research_target": 0.0, "research_left": 0.0, "upgrading_to": "",
			"rally": [160.0, 96.0]}],
		"units": [{"side": "ally", "key": "hu_footman", "index": 4.0, "pos": [160.0, 96.0],
			"hp": 118.0, "mana": 0.0, "scripted": false}],
		"hero": {"key": "hu_archmage", "pos": [512.0, 384.0], "hp": 240.0, "mana": 180.0,
			"level": 2.0, "xp": 130.0, "skill_points": 1.0, "strength": 22.0, "agility": 15.0,
			"intelligence": 25.0, "growth": {"str": 0.0, "agi": 0.0, "int": 3.0},
			"bonus": {"str": 0.0, "agi": 0.0, "int": 0.0}, "respawn_bonus_seconds": 0.0,
			"skill_levels": [1.0, 0.0, 0.0, 0.0], "cooldowns": [0.0, 0.0, 0.0, 0.0],
			"items": ["", "", "", "", "", ""]},
	}


func _file_path() -> String:
	return TEST_DIR.path_join("war3_like_level_%s.json" % LEVEL)


## 绕过 write()，直接往文件里塞文本（造坏档用）
func _write_raw(text: String) -> void:
	var file := FileAccess.open(_file_path(), FileAccess.WRITE)
	file.store_string(text)
	file.close()


## 写进去再读出来，state 一模一样；文件名是 war3_like_level_<关卡>.json
func test_write_and_read() -> void:
	var state := _sample_state()
	ok(LevelSaveScript.write(LEVEL, state, "manual"), "写进去了")
	ok(LevelSaveScript.has_file(LEVEL), "has_file 是 true")
	ok(FileAccess.file_exists(_file_path()), "文件名是 war3_like_level_standard.json")
	var data := LevelSaveScript.read(LEVEL)
	ok(bool(data["ok"]), "读出来了（reason：%s）" % String(data["reason"]))
	eq(data["state"], state, "写进去再读出来，state 一模一样")
	eq(String(data["kind"]), "manual", "kind 原样带回")
	eq(String(data["wave_id"]), "", "wave_id 默认是空串")
	ok(String(data["saved_wall_time"]).contains("T"), "存的时间是本地时间（%s）" % String(data["saved_wall_time"]))
	var summary := LevelSaveScript.summary(LEVEL)
	eq(bool(summary["exists"]), true, "summary 说有档")
	near(float(summary["time"]), 100.5, 0.001, "summary 带着存档那一刻的游戏时间")
	eq(String(summary["kind"]), "manual", "summary 带着档的种类")


## 文件不是 JSON、version 对不上、关卡对不上、单位里有数据表不认识的 key：
## ok 是 false，reason 各不相同；summary() 的 exists 是 false
func test_unreadable_saves() -> void:
	# 文件不在
	var missing := LevelSaveScript.read(LEVEL)
	eq(bool(missing["ok"]), false, "没有文件读不了")
	eq(bool(LevelSaveScript.summary(LEVEL)["exists"]), false, "没有文件 summary 说没有")
	# 文件不是 JSON
	_write_raw("这不是 JSON {{{")
	var broken := LevelSaveScript.read(LEVEL)
	eq(bool(broken["ok"]), false, "坏 JSON 读不了")
	# version 对不上
	_write_raw(JSON.stringify({"version": 99, "level_key": LEVEL, "state": {}}))
	var old_version := LevelSaveScript.read(LEVEL)
	eq(bool(old_version["ok"]), false, "version 对不上读不了")
	# 关卡对不上
	_write_raw(JSON.stringify({"version": 1, "level_key": "tutorial", "state": {}}))
	var other_level := LevelSaveScript.read(LEVEL)
	eq(bool(other_level["ok"]), false, "关卡对不上读不了")
	# 单位里有数据表不认识的 key
	_write_raw(JSON.stringify({"version": 1, "level_key": LEVEL,
		"state": {"units": [{"key": "hu_no_such_unit"}]}}))
	var unknown := LevelSaveScript.read(LEVEL)
	eq(bool(unknown["ok"]), false, "不认识的 key 读不了")
	# 原因各不相同，而且不认识的 key 写进了原因
	var reasons: Array = [String(broken["reason"]), String(old_version["reason"]),
		String(other_level["reason"]), String(unknown["reason"])]
	ok(reasons[0] != reasons[1] and reasons[1] != reasons[2] and reasons[2] != reasons[3]
		and reasons[0] != reasons[2] and reasons[0] != reasons[3] and reasons[1] != reasons[3],
		"四个原因各不相同：%s" % " / ".join(reasons))
	ok(String(unknown["reason"]).contains("hu_no_such_unit"), "不认识的 key 写进了原因")
	# 读不了的档，summary 也说没有、带着原因
	_write_raw("还是坏的")
	eq(bool(LevelSaveScript.summary(LEVEL)["exists"]), false, "读不了的档 summary 说没有")
	ok(String(LevelSaveScript.summary(LEVEL)["reason"]) != "", "summary 带着原因")


## erase() 以后 has_file() 是 false；erase() 一个不存在的也不报错
func test_erase() -> void:
	ok(not LevelSaveScript.has_file(LEVEL), "删之前没有档")
	LevelSaveScript.erase(LEVEL)
	ok(not LevelSaveScript.has_file(LEVEL), "删一个不存在的也不报错、还是没有")
	ok(LevelSaveScript.write(LEVEL, {"time": 1.0}, "checkpoint"), "写了一个档")
	ok(LevelSaveScript.has_file(LEVEL), "有档了")
	LevelSaveScript.erase(LEVEL)
	ok(not LevelSaveScript.has_file(LEVEL), "erase() 以后 has_file() 是 false")
	eq(bool(LevelSaveScript.summary(LEVEL)["exists"]), false, "summary 也说没有")
