extends RefCounted
## 测试用例基类。测试文件用路径继承它：
##   extends "res://tests/support/test_case.gd"
## 每个以 test_ 开头的方法是一个测试，运行器会逐个调用；方法里可以 await frames(n) / seconds(s)。

var tree: SceneTree
var case_name: String = ""
var failures: Array[String] = []
var checks: int = 0
var _connections: Array = []       # 本测试用 listen() 连上的信号，测试结束时自动断开


## 每个测试开始前调用，可覆盖
func setup() -> void:
	pass


## 每个测试结束后调用（无论成功失败）。子类覆盖时必须先调用 super.teardown()
func teardown() -> void:
	for connection in _connections:
		var sig: Signal = connection[0]
		var callback: Callable = connection[1]
		if sig.is_connected(callback):
			sig.disconnect(callback)
	_connections = []


## 在测试里监听信号一律用这个，不要直接 sig.connect(...)：
## autoload 上的信号在整个进程里都活着，直接连上的匿名函数在测试结束后不会断开，
## 下一个测试再触发它时，回调里引用的节点可能已经被释放了，会报
## "Lambda capture at index 0 was freed"。
func listen(sig: Signal, callback: Callable) -> void:
	sig.connect(callback)
	_connections.append([sig, callback])


## 断言条件成立
func ok(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failures.append(message)
		print("    x %s" % message)


## 断言相等
func eq(actual, expected, message: String) -> void:
	ok(actual == expected, "%s（期望 %s，实际 %s）" % [message, str(expected), str(actual)])


## 断言两个浮数相近
func near(actual: float, expected: float, tolerance: float, message: String) -> void:
	ok(absf(actual - expected) <= tolerance, "%s（期望 %.4f，误差不超过 %.4f，实际 %.4f）" % [message, expected, tolerance, actual])


## 直接记一条失败
func fail(message: String) -> void:
	ok(false, message)


## 等待 n 个物理帧（60 帧 = 1 秒游戏时间）
func frames(n: int) -> void:
	for i in n:
		await tree.physics_frame


## 等待 n 秒游戏时间
func seconds(s: float) -> void:
	await frames(int(ceil(s * 60.0)))


## 等到 condition() 返回 true，或超过 max_frames 帧。返回是否等到了。
## condition 里引用的节点可能已被释放，调用方要自己判断 is_instance_valid
func wait_until(condition: Callable, max_frames: int) -> bool:
	for i in max_frames:
		if condition.call():
			return true
		await frames(1)
	return condition.call()
