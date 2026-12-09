extends SceneTree
## 无头测试入口。在工程根目录运行：
##   godot --headless --fixed-fps 60 --path . --script res://tests/run_tests.gd
## 只跑某一步的测试（路径里含 pr2 的文件）：
##   godot --headless --fixed-fps 60 --path . --script res://tests/run_tests.gd -- pr2
## 退出码：0 = 全部通过，1 = 有失败。
## "失败"包括两种：断言没过，或者测试期间引擎报了错（SCRIPT ERROR / ERROR）。
## 引擎报错本身不会改变退出码，所以这里装了一个日志记录器把它抓出来。

const ErrorLogger := preload("res://tests/support/error_logger.gd")


func _initialize() -> void:
	_run()


func _run() -> void:
	# 物理世界在第一帧之后才建立，之前调用 move_and_slide 会报 "get_space() is null"
	await process_frame
	# 测试不吃 data/tuning.json 里保存的调参改动，基线永远是底表（见 scripts/data/tuning.gd 文件头）。
	# --script 里不能直接写全局单例名，要用 root.get_node()
	var tuning = root.get_node_or_null("Tuning")
	if tuning != null:
		tuning.forget_saved()
		root.get_node("DataRegistry").reload_all()
	# 局内存档（V3-19B）：关卡一到存档点就往本地写文件。测试统一指到别的目录，别写进玩家的真目录；
	# 跑完把目录里的档删掉（有的测试会拨时钟走过存档点）
	var level_save_script: GDScript = load("res://scripts/systems/level_save.gd")
	level_save_script.dir = "user://test_runs_level_save/"
	var filter := ""
	for arg in OS.get_cmdline_user_args():
		if not arg.begins_with("--"):
			filter = arg
	var logger := ErrorLogger.new()
	OS.add_logger(logger)
	var runner := preload("res://tests/support/test_runner.gd").new(self)
	runner.logger = logger
	var passed: bool = await runner.run_dir("res://tests/cases", filter)
	OS.remove_logger(logger)
	for level_key in ["tutorial", "standard", "boss"]:
		level_save_script.erase(level_key)
	quit(0 if passed else 1)
