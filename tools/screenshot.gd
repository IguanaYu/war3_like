extends SceneTree
## 开发工具：打开一个场景，等几秒，存一张截图，然后退出。
## 无头测试看不到画面。改了显示（贴图、颜色、图层、界面布局）之后用它存图，再打开图片看。
## 会弹一个窗口，不要加 --headless（无头模式没有画面，截出来是黑的）。在工程根目录运行：
##   "GODOT" --path . --script res://tools/screenshot.gd -- --out=C:/temp/main.png --scene=res://scenes/main.tscn --seconds=2 --at=1280,960 --zoom=0.6
## --out     存到哪（绝对路径）。不写就存到 user://screenshot.png，路径会打印出来
## --scene   打开哪个场景，默认主场景
## --seconds 等多少秒再截，默认 2
## --at      先把镜头移到哪个世界坐标（x,y）。不写就用场景自己的镜头
## --zoom    镜头缩放，默认 1
## 退出码：0 = 存好了，1 = 失败。图的大小是窗口大小（1280 x 720）。

func _initialize() -> void:
	_run()


func _run() -> void:
	var args := {}
	for arg in OS.get_cmdline_user_args():
		var i := arg.find("=")
		if arg.begins_with("--") and i > 0:
			args[arg.substr(2, i - 2)] = arg.substr(i + 1)
	var out: String = args.get("out", "")
	if out == "":
		out = OS.get_user_data_dir().path_join("screenshot.png")
	var scene_path: String = args.get("scene", "res://scenes/main.tscn")
	var seconds := float(args.get("seconds", "2"))
	var packed: PackedScene = load(scene_path)
	if packed == null:
		print("SCREENSHOT: 打不开场景 %s" % scene_path)
		quit(1)
		return
	# 本局种子定死（总览 3.1）：同一张截图每次截到一样的局面。不是关卡场景时这一行不起作用
	var inst: Node = packed.instantiate()
	inst.set("round_seed_override", 20261128)
	root.add_child(inst)
	await process_frame
	if args.has("at"):
		var parts: PackedStringArray = String(args["at"]).split(",")
		var camera: Camera2D = root.get_viewport().get_camera_2d()
		if camera != null:
			camera.position = Vector2(float(parts[0]), float(parts[1]))
			camera.zoom = Vector2.ONE * float(args.get("zoom", "1"))
		else:
			print("SCREENSHOT: 场景里没有镜头，--at 不起作用")
	for i in int(seconds * 60.0):
		await physics_frame
	var image: Image = root.get_viewport().get_texture().get_image()
	var err := image.save_png(out)
	print("SCREENSHOT: %s  %s" % ["已保存" if err == OK else "保存失败（错误 %d）" % err, out])
	quit(0 if err == OK else 1)
