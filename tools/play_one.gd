extends SceneTree
## 跑一局（PT-03）：加载一关，按需要挂代打机器人和对局记录器，跑到分出胜负或到时间，退出。
## 用法（在工程根目录运行，"--" 后面是本启动器的参数）：
##   "GODOT" --headless --fixed-fps 60 --path . --script res://tools/play_one.gd -- --level=tutorial --profile=expert --seed=20261128
## 去掉 --headless --fixed-fps 60 就是带窗口、真实速度，可以看着机器人打。
## 参数（都可以不带，默认见括号）：
##   --level=KEY      哪一关（standard）
##   --seed=N         本局种子：世界随机、三选一抽签、机器人随机都用它（20261128）
##   --profile=KEY    机器人画像：expert / average / novice；none 是不挂机器人（none）
##   --out=路径       对局记录写到哪（不写）
##   --minutes=N      最长跑多少分钟游戏时间，提前分出胜负就提前停（30）
##   --hero=KEY       英雄，直接当作已解锁（hu_archmage）
##   --talent=KEY     买了的天赋格子，可以写多次（不带）。V3-15 起天赋没有等级
##   --item=KEY       开局带的装备，最多一件（不带）；游戏里要天赋 gen_1 才能带，没给就当作买了
##   --bot=键=值      覆盖画像里的一个参数，可以写多次（不覆盖）
##   --tune=路径=值   临时改一个可调数值，路径写法和调数值页面一样，{level} 会换成
##                    本局关卡 key；可以写多次（不改）
##   --tag=文本       写进记录的标记（空）
## 退出码：0 正常跑完；1 这局里有引擎报错；2 参数错误（一局都不跑）。
## 完整规格：docs/plans/pt/03_单局启动器与批量跑器.md 第 2.1 节

func _initialize() -> void:
	_run()


func _run() -> void:
	# 全局单例要等第一帧才就绪；入口脚本在编译时也不能加载用到单例的脚本，所以等一帧再 load()
	await process_frame
	var runner = load("res://scripts/dev/play_runner.gd").new()
	root.add_child(runner)
	var options: Dictionary = runner.parse_args(OS.get_cmdline_user_args())
	var summary: Dictionary = await runner.run(options)
	runner.free()
	# 引擎的控制台包装进程偶尔会丢掉退出前最后一段输出：等一小会儿再退，让最后那一行来得及写出去
	for i in 15:
		await physics_frame
	quit(int(summary.get("exit_code", 1)))
