extends SceneTree
## 无头测试入口。在工程根目录运行：
##   godot --headless --fixed-fps 60 --path . --script res://tests/run_tests.gd
## 只跑某一步的测试（路径里含 pr2 的文件）：
##   godot --headless --fixed-fps 60 --path . --script res://tests/run_tests.gd -- pr2
## 退出码：0 = 全部通过，1 = 有失败。CI 和执行 AI 都以退出码为准。


func _initialize() -> void:
	_run()


func _run() -> void:
	# 物理世界在第一帧之后才建立，之前调用 move_and_slide 会报 "get_space() is null"
	await process_frame
	var filter := ""
	for arg in OS.get_cmdline_user_args():
		if not arg.begins_with("--"):
			filter = arg
	var runner := preload("res://tests/support/test_runner.gd").new(self)
	var passed: bool = await runner.run_dir("res://tests/cases", filter)
	quit(0 if passed else 1)
