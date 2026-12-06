extends SceneTree
## 游戏没开时启动调数值页面。在工程根目录运行，或者直接双击 tools\tune.bat：
##   "GODOT" --headless --path . --script res://tools/tune_server.gd
## 启动后自动用浏览器打开 http://127.0.0.1:8765/ 。这时页面改的是"下次启动用的数值"：
## 没有哪一局在跑，所以谈不上立刻生效；点「保存」写进 data/tuning.json，下次开游戏、跑模拟时用到。
## 关掉这个控制台窗口就停。游戏正开着时端口已经被游戏占着，这里只是打开游戏的那个页面。
## 无头运行，没有游戏窗口。退出码：0 = 正常结束或转给游戏，1 = 没起来。
## 加 -- --no-open 就不自动打开浏览器（写自动化检查时用）。

func _initialize() -> void:
	_run()


func _run() -> void:
	# 全局单例在第一帧之后才就绪（Tuning 要等 DataRegistry 读完数据）；
	# --script 的主脚本也不能在编译时就去加载用到全局单例的脚本，所以等一帧以后再用 load()
	await process_frame
	var open_browser := not OS.get_cmdline_user_args().has("--no-open")
	var server_script = load("res://scripts/dev/tuning_server.gd")
	var server = server_script.new()
	root.add_child(server)
	# 只要 8765 这一个端口。它被占着就是游戏（或者另一个启动器）已经开着页面了：这时不能再开第二个，
	# 第二个页面改的是另一个引擎进程里的数值，开着的那个游戏根本不知道
	if server.start(server.FIRST_PORT, 1) != OK:
		print("TUNING: 游戏正开着，调数值页面在游戏那个进程里，直接打开它")
		if open_browser:
			OS.shell_open("http://127.0.0.1:%d/" % int(server.FIRST_PORT))
		quit(0)
		return
	print("TUNING PAGE (standalone): %s" % server.url())
	print("TUNING: 游戏没开，这里改的是下次启动用的数值。关掉这个窗口就停")
	if open_browser:
		OS.shell_open(server.url())
