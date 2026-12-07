extends SceneTree
## “打一架”（PT 第 2 轮工具）：在关卡地图上一块没人的空地摆两队兵让它们真打，
## 记下谁赢、剩几个，给 tools/combat_power.py 的公式做验证和标定用。
## 逻辑在 scripts/dev/arena_runner.gd（等一帧再 load()：入口脚本在编译时拿不到全局单例）。
## 用法（在工程根目录运行，"--" 后面是本启动器的参数）：
##   "GODOT" --headless --fixed-fps 60 --path . --script res://tools/arena.gd -- --a="hu_footman*3" --b="or_grunt*2" [--repeats=5]
##   "GODOT" --headless --fixed-fps 60 --path . --script res://tools/arena.gd -- --fights=清单.json
## 参数、清单写法和退出码见 arena_runner.gd 的文件头。
## 结果和公式对一下：python -I tools/combat_power.py check <arena.json>

func _initialize() -> void:
	_run()


func _run() -> void:
	# 全局单例要等第一帧才就绪；入口脚本在编译时也不能加载用到单例的脚本，所以等一帧再 load()
	await process_frame
	var runner = load("res://scripts/dev/arena_runner.gd").new()
	root.add_child(runner)
	var code: int = await runner.run(OS.get_cmdline_user_args())
	runner.free()
	# 引擎的控制台包装进程偶尔会丢掉退出前最后一段输出：等一小会儿再退，让最后那一行来得及写出去
	for i in 15:
		await physics_frame
	quit(code)
