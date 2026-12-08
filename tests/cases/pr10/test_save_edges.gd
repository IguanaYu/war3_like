extends "res://tests/support/test_case.gd"

const TEST_PATH := "user://pr10_save_edges.json"
const RESULT_FRAMES := 156
var original_path: String
var shell = null


func setup() -> void:
	original_path = SaveData.file_path
	SaveData.file_path = TEST_PATH
	SaveData.reset()
	World.reset()
	World.rng.seed = 59
	tree.root.size = Vector2i(1280, 720)
	tree.paused = false


func teardown() -> void:
	super.teardown()
	if shell != null:
		shell._clear_game()
		# queue_free 要等下一帧才释放，下一个用例的 setup 已经开始了；当场释放
		shell.free()
	World.reset()
	tree.paused = false
	if FileAccess.file_exists(TEST_PATH) and OS.get_name() == "Windows":
		FileAccess.set_read_only_attribute(TEST_PATH, false)
	if DirAccess.dir_exists_absolute(TEST_PATH + ".tmp"):
		DirAccess.remove_absolute(TEST_PATH + ".tmp")
	SaveData.reset()
	SaveData.file_path = original_path
	SaveData.load_data()


func _write_fixture(path: String, content: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	ok(file != null, "写入测试用存档")
	if file != null:
		file.store_string(content)
		file.close()


func _open_shell() -> void:
	shell = (load("res://scenes/shell.tscn") as PackedScene).instantiate()
	tree.root.add_child(shell)
	await frames(3)


func _block_write() -> void:
	if OS.get_name() == "Windows":
		eq(FileAccess.set_read_only_attribute(TEST_PATH, true), OK, "设置 Windows 存档文件只读属性")
	else:
		eq(DirAccess.make_dir_absolute(TEST_PATH + ".tmp"), OK, "用同名目录阻止临时文件创建")


func _restore_write_access() -> void:
	if OS.get_name() == "Windows":
		eq(FileAccess.set_read_only_attribute(TEST_PATH, false), OK, "解除存档只读属性")
	else:
		eq(DirAccess.remove_absolute(TEST_PATH + ".tmp"), OK, "恢复临时文件路径")


func test_partially_malformed_v1_keeps_valid_merit_and_unlock() -> void:
	_write_fixture(TEST_PATH, '{"version":1,"merits":77,"best":[],"unlocked":["tutorial","standard",null]}')
	SaveData.load_data()
	eq(SaveData.merits, 77, "坏成绩列表不影响功勋")
	ok(SaveData.is_level_unlocked("tutorial") and SaveData.is_level_unlocked("standard"), "保留有效关卡")
	eq(SaveData.best_result("tutorial"), {}, "无有效成绩")
	eq(SaveData.selected_hero, "hu_archmage", "1 版仍使用默认英雄")


func test_v2_fields_validate_independently_and_limit_catalog_choices() -> void:
	_write_fixture(TEST_PATH, '{"version":2,"merits":320,"best":{"tutorial":{"time":"broken","camps":2}},"unlocked":["standard"],"items":null,"talents":{"might":9,"logistics":-4,"resilience":null},"heroes":["hu_archmage","hu_mountain_king"],"selected_hero":"hu_mountain_king"}')
	SaveData.load_data()
	eq(SaveData.merits, 1040, "保留合法功勋，旧天赋退款（勇武 9 缩到 3 级退 520）加山丘之王多付的 200")
	eq(SaveData.best_result("tutorial"), {"camps":2}, "保留清营记录，不补造用时")
	ok(SaveData.talents.is_empty(), "旧天赋清空，玩家在新树里重新买（V3-15 迁移）")
	ok(SaveData.is_level_unlocked("standard"), "有效关卡保留")
	eq(SaveData.selected_hero, "hu_mountain_king", "坏装备字段不影响后续英雄数据")


func test_retired_heroes_and_invalid_equipment_cannot_affect_play() -> void:
	_write_fixture(TEST_PATH, '{"version":2,"items":["ring","blade"],"equipped":["retired_item","tome","ring","ring","blade"],"heroes":["retired_hero"],"selected_hero":"retired_hero"}')
	SaveData.load_data()
	eq(SaveData.merits, 140, "旧装备退款（生命戒指 60 + 淬毒之刃 80，V3-15 迁移）")
	ok(SaveData.equipped.is_empty(), "装备清空：开局带的东西改由通用树 gen_1 给")
	eq(SaveData.selected_hero, "hu_archmage", "退役英雄回到默认英雄")
	ok(not SaveData.is_hero_unlocked("retired_hero"), "退役英雄从解锁列表去除")
	await _open_shell()
	shell.start_level("tutorial")
	await frames(3)
	eq(shell.game.hero.stats.key, "hu_archmage", "仍然可以开局并控制英雄")


func test_failed_purchase_preserves_memory_and_disk_and_can_retry() -> void:
	SaveData.merits = 100
	ok(SaveData.save_data(), "先保存正常存档")
	var original := FileAccess.get_file_as_string(TEST_PATH)
	_block_write()
	ok(not SaveData.buy_talent("am_1"), "写入失败直接返回失败")
	eq(SaveData.merits, 100, "失败不扣功勋")
	ok(not SaveData.has_talent("am_1"), "失败不发天赋")
	eq(FileAccess.get_file_as_string(TEST_PATH), original, "旧存档逐字保留")
	_restore_write_access()
	ok(SaveData.buy_talent("am_1"), "解除后可以重试")
	SaveData.load_data()
	eq(SaveData.merits, 80, "重试只扣一次")
	ok(SaveData.has_talent("am_1"), "重试发一次天赋")


func test_failed_purchase_shows_an_error_without_broadcasting_change() -> void:
	SaveData.merits = 100
	ok(SaveData.save_data(), "先保存正常存档")
	await _open_shell()
	shell.show_meta(shell.title_screen)
	await frames(3)
	var changes: Array = []
	listen(shell.meta_screen.changed, func() -> void: changes.append(true))
	_block_write()
	# V3-15 的界面：大法师树第一格（Cell_am_1），价钱 20
	var button: Button = shell.meta_screen.find_button("Cell_am_1")
	ok(button != null and not button.disabled, "买得起的格子亮着")
	button.pressed.emit()
	await frames(3)
	ok(shell.meta_screen.merit_text().contains("100") and shell.meta_screen.merit_text().contains("保存失败"), "保留功勋，显示保存失败")
	eq(changes.size(), 0, "失败没有发出变更通知")
	_restore_write_access()
	button.pressed.emit()
	await frames(3)
	eq(shell.meta_screen.merit_text(), "功勋 80", "重试成功后更新功勋并去掉失败提示")
	eq(changes.size(), 1, "成功只发一次变更通知")


func test_backup_recovers_progress_when_main_save_becomes_unreadable() -> void:
	SaveData.merits = 200
	ok(SaveData.save_data(), "先保存正常存档")
	ok(SaveData.buy_talent("am_1"), "存档原地更新，保留上一版")
	var previous := FileAccess.get_file_as_string(TEST_PATH + ".bak")
	_write_fixture(TEST_PATH, '{"version":3,')
	SaveData.load_data()
	eq(SaveData.merits, 200, "截断的主档回退到最后的有效备份")
	ok(SaveData.buy_talent("am_2"), "从备份恢复后可以继续保存")
	eq(FileAccess.get_file_as_string(TEST_PATH + ".bak"), previous, "坏档没有覆盖好备份")
	SaveData.load_data()
	ok(SaveData.has_talent("am_2") and SaveData.merits == 180, "新主档可正常读取")


func test_future_save_is_protected_from_overwrite() -> void:
	var future := '{"version":4,"merits":400,"future_field":{"data":18}}'
	_write_fixture(TEST_PATH, future)
	_write_fixture(TEST_PATH + ".bak", '{"version":2,"merits":500}')
	SaveData.load_data()
	eq(SaveData.merits, 0, "未来版本按新档进入，不误读为旧备份")
	var level: Dictionary = DataRegistry.get_level("tutorial")
	eq(SaveData.record_result(level, true, 300.0, 1), -1, "不能在旧程序里覆盖未来版本存档")
	eq(FileAccess.get_file_as_string(TEST_PATH), future, "逐字保留新版存档")


func test_result_retry_only_pays_once_and_navigation_remains_available() -> void:
	ok(SaveData.save_data(), "先保存正常存档")
	await _open_shell()
	shell.start_level("tutorial")
	await frames(3)
	_block_write()
	EventBus.level_ended.emit("victory")
	EventBus.level_ended.emit("victory")
	await frames(RESULT_FRAMES)
	eq(SaveData.merits, 0, "两次通知且存档失败，功勋未入账")
	ok(shell.result_screen.visible and shell.result_screen.merit_text().contains("保存失败"), "展示失败提示")
	ok(not shell.result_screen._next_button.visible, "未解锁的下一关不能直接进")
	var leave: Button = shell.result_screen.find_child("QuitButton", true, false)
	ok(leave != null and not leave.disabled, "可以放弃未保存的结算")
	eq(UIBoundsValidator.validate_all().size(), 0, "失败提示和重试按钮没有越界")
	_restore_write_access()
	shell.result_screen.save_requested.emit()
	shell.result_screen.save_requested.emit()
	SaveData.load_data()
	eq(SaveData.merits, 150, "重试成功只结算一次（首通 100 + 额外的 50，V3-12）")
	ok(SaveData.is_level_unlocked("standard") and shell.result_screen._next_button.visible, "保存成功解锁下一关")


func test_old_result_timer_cannot_pause_the_new_game() -> void:
	await _open_shell()
	shell.start_level("tutorial")
	await frames(3)
	EventBus.level_ended.emit("victory")
	EventBus.level_ended.emit("victory")
	await frames(5)
	shell.start_level("standard")
	await frames(RESULT_FRAMES)
	eq(SaveData.merits, 150, "旧关卡的重复通知只入账一次（首通 100 + 额外的 50，V3-12）")
	ok(not shell.result_screen.visible and not tree.paused, "旧计时器没有打开结算或暂停新关卡")
	eq(shell.game.level_key, "standard", "保留新关卡")


func test_destroying_both_main_halls_is_defeat() -> void:
	await _open_shell()
	shell.start_level("tutorial")
	await frames(3)
	var game = shell.game
	game.side("enemy")["hall"].take_damage(100000.0, game.hero, "normal", true)
	game.side("ally")["hall"].take_damage(100000.0, null, "normal", true)
	var shown := await wait_until(func() -> bool: return shell.result_screen.visible, RESULT_FRAMES + 40)
	ok(shown, "显示双基地摧毁后的结算")
	eq(shell.result_screen.title_text(), "失 败", "同一次检测中友方摧毁优先")
	ok(not SaveData.is_level_unlocked("standard"), "同归于尽不开下一关")


func test_meta_layout_stays_in_bounds_when_reopened() -> void:
	await _open_shell()
	shell._go_to_level_select()
	for i in 3:
		shell.show_meta(shell.select_screen)
		await frames(5)
		eq(UIBoundsValidator.validate_all().size(), 0, "第 %d 次打开养成均在窗口内" % (i + 1))
		shell._back_from_meta()
		await frames(3)
