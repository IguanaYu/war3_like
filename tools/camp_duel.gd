extends SceneTree
## “清营单挑”（数值平衡验证用）：在关卡地图上一块没人的空地上摆一个真实的营地，
## 让英雄按一种写死的打法去打，记下清没清掉、用了几秒、剩多少血、什么时候倒的。
## 逻辑在 scripts/dev/duel_runner.gd（等一帧再 load()：入口脚本在编译时拿不到全局单例）。
## 用法（在工程根目录运行，"--" 后面是本启动器的参数）：
##   "GODOT" --headless --fixed-fps 60 --path . --script res://tools/camp_duel.gd -- --hero=hu_archmage --hero-level=1 --camp=camp_normal_light --tactic=amove --repeats=20
##   "GODOT" --headless --fixed-fps 60 --path . --script res://tools/camp_duel.gd -- --plan=清单.json --out=F:/.../duels.json
## 参数、清单写法和退出码见 duel_runner.gd 的文件头。一次跑很多组用 tools/duel_batch.py。

func _initialize() -> void:
	_run()


func _run() -> void:
	# 全局单例要等第一帧才就绪；入口脚本在编译时也不能加载用到单例的脚本，所以等一帧再 load()
	await process_frame
	var runner = load("res://scripts/dev/duel_runner.gd").new()
	root.add_child(runner)
	var code: int = await runner.run(OS.get_cmdline_user_args())
	runner.free()
	# 引擎的控制台包装进程偶尔会丢掉退出前最后一段输出：等一小会儿再退，让最后那一行来得及写出去
	for i in 15:
		await physics_frame
	quit(code)
