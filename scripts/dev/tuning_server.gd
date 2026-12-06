extends Node
## 调数值页面的本地小服务。浏览器打开 http://127.0.0.1:8765/ 就是页面（tools/tuning_page.html），
## 页面通过下面的接口读写 Tuning（scripts/data/tuning.gd）：
##   GET  /             页面本身
##   GET  /api/catalog  可调目录（每一项的名字、分组、默认值、生效时机），页面只取一次
##   GET  /api/state    每次轮询要的：每一项的当前值、哪些改过、有没有要保存、"底表已变"、英雄血量预览、当前关卡
##   POST /api/set      {"path": 路径, "value": 数值}          改一个数值（游戏运行中立刻生效）
##   POST /api/reset    {"path": 路径}；不带 path 就是全部恢复默认
##   POST /api/save     把改动写进 data/tuning.json
##   POST /api/restart  重开本局（只有游戏运行中、正在关卡里才有）
##
## 只监听本机回环地址，别的电脑连不上。POST 只收 application/json：别的网站想从浏览器里跨域发这种请求，
## 得先过预检（OPTIONS），这里不回应预检，所以别的网页没法偷偷改游戏数值。
##
## Godot 没有现成的 HTTP 服务，这里用 TCPServer 手写了一个最小的：不分线程，每帧轮询有没有数据到了。
## 页面和状态都只有几十 KB，够用。控制台和游戏窗口是同一台机器上的同一个进程，不存在并发。
##
## 什么时候启动：带窗口运行游戏时由 shell.gd 启动（无头的测试、模拟、截图脚本不启动，加 -- --tuning=off 也不启动）；
## 游戏没开时由 tools/tune_server.gd 启动。端口从 8765 开始，被占了就往后试，实际网址会打印出来。
## 在游戏里按 F8 用浏览器打开页面。

const HOST := "127.0.0.1"
const FIRST_PORT := 8765
const PORT_TRIES := 20
const PAGE_PATH := "res://tools/tuning_page.html"
const MAX_REQUEST_BYTES := 65536
## 请求头结束的空行（\r\n\r\n）
const HEADER_END: PackedByteArray = [13, 10, 13, 10]
## 回完之后最多再等这么多帧让对方把数据收完
const LINGER_FRAMES := 15
const REASONS := {200: "OK", 204: "No Content", 400: "Bad Request", 403: "Forbidden", 404: "Not Found",
	413: "Payload Too Large", 415: "Unsupported Media Type", 431: "Request Header Fields Too Large"}

## 当前对局的描述，由启动它的人提供：{"live": true, "in_level": 是否在关卡里, "level_key", "level_name", "time"}。
## 游戏没开时是空的，接口按"不在线"处理
var state_provider: Callable = Callable()
var port: int = 0
var _server := TCPServer.new()
var _page: String = ""
var _catalog_json: String = ""   # /api/catalog 的回应，第一次用到时生成
var _clients: Array = []      # 每项 {"peer": StreamPeerTCP, "buf": 收到的字节, "reply_left": 回完之后还留几帧}


func _ready() -> void:
	# 暂停菜单、结算画面里页面也要能用
	process_mode = Node.PROCESS_MODE_ALWAYS
	_page = FileAccess.get_file_as_string(PAGE_PATH)


func _exit_tree() -> void:
	stop()


## 现在该不该启动：带窗口的调试运行才开。无头的测试、模拟、截图脚本都算无头
static func should_start() -> bool:
	if not OS.is_debug_build() or DisplayServer.get_name() == "headless":
		return false
	for arg in OS.get_cmdline_user_args():
		if arg == "--tuning=off":
			return false
	return true


## 开始监听。first 是 0 就让系统随便挑一个空闲端口（测试用），否则从它开始往后找空闲的，
## 最多试 tries 个端口（游戏外的启动器只试 1 个：8765 被占着就说明页面已经开着了，不再开第二个）。
## 成功返回 OK，之后 url() 是实际网址
func start(first: int = FIRST_PORT, tries: int = PORT_TRIES) -> Error:
	for i in tries:
		var err := _server.listen(first + i, HOST)
		if err == OK:
			port = _server.get_local_port() if first == 0 else first + i
			return OK
		if err != ERR_ALREADY_IN_USE:
			return err
	return ERR_ALREADY_IN_USE


func stop() -> void:
	for client in _clients:
		if client["peer"] != null:
			client["peer"].disconnect_from_host()
	_clients.clear()
	if _server.is_listening():
		_server.stop()
	port = 0


func url() -> String:
	return "http://%s:%d/" % [HOST, port]


func _unhandled_input(event: InputEvent) -> void:
	if port != 0 and event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F8:
		# 打印一行：F8 管不管用，看控制台就知道
		print("TUNING PAGE: F8 -> %s" % url())
		var err := OS.shell_open(url())
		if err != OK:
			print("TUNING: 打开浏览器失败（错误码 %d），请手动打开 %s" % [err, url()])
		get_viewport().set_input_as_handled()


func _process(_delta: float) -> void:
	if not _server.is_listening():
		return
	while _server.is_connection_available():
		var peer := _server.take_connection()
		if peer != null:
			peer.set_no_delay(true)
			_clients.append({"peer": peer, "buf": PackedByteArray()})
	for i in range(_clients.size() - 1, -1, -1):
		if not _serve(_clients[i]):
			_clients[i]["peer"].disconnect_from_host()
			_clients.remove_at(i)


## 照顾一个连接。返回 false 表示可以扔掉它
func _serve(client: Dictionary) -> bool:
	var peer: StreamPeerTCP = client["peer"]
	if peer == null:
		return false
	peer.poll()
	if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return false
	# 已经回完了：等对方收完、关掉连接，或者等够了帧数
	if client.has("reply_left"):
		client["reply_left"] = int(client["reply_left"]) - 1
		return int(client["reply_left"]) > 0
	# 放在字典里的 PackedByteArray 是"改之前先复制一份"的：直接对 client["buf"] 追加，追加的是临时副本，
	# 字典里那份永远是空的（数据却被读走了，看起来就像一直没收到）。所以取出来改，再存回去
	var buf: PackedByteArray = client["buf"]
	var available := peer.get_available_bytes()
	while available > 0:
		# Godot 4.4 起 get_partial_data(字节数) 返回的是 [错误码, 读到的字节]，不是数据本身
		var result: Array = peer.get_partial_data(available)
		if result.size() < 2 or int(result[0]) != OK:
			break   # 这一帧没读到，下一帧再看
		var chunk: PackedByteArray = result[1]
		if chunk.is_empty():
			break
		buf.append_array(chunk)
		available = peer.get_available_bytes()
	client["buf"] = buf
	if buf.size() > MAX_REQUEST_BYTES:
		_reply(client, 413, '{"ok": false, "error": "请求太大"}')
		return true
	# 请求头以空行结束，后面可能还有请求体
	var head_end := _find_bytes(buf, HEADER_END)
	if head_end < 0:
		return true
	var lines := buf.slice(0, head_end).get_string_from_utf8().split("\r\n")
	var first: PackedStringArray = lines[0].split(" ")
	if first.size() < 2:
		_reply(client, 400, '{"ok": false, "error": "请求格式不对"}')
		return true
	var headers := {}
	for i in range(1, lines.size()):
		var colon := lines[i].find(":")
		if colon > 0:
			headers[lines[i].substr(0, colon).strip_edges().to_lower()] = lines[i].substr(colon + 1).strip_edges()
	# Host 必须是本机：挡住别的网站借着域名解析把本机地址当成自己的后端
	var host := String(headers.get("host", ""))
	if host != "%s:%d" % [HOST, port] and host != "localhost:%d" % port:
		_reply(client, 403, '{"ok": false, "error": "只接受本机访问"}')
		return true
	var body_start := head_end + 4
	var length := int(String(headers.get("content-length", "0")))
	if length < 0 or body_start + length > MAX_REQUEST_BYTES:
		_reply(client, 413, '{"ok": false, "error": "请求太大"}')
		return true
	if buf.size() - body_start < length:
		return true   # 请求体还没到齐
	var body := buf.slice(body_start, body_start + length).get_string_from_utf8()
	_handle(client, first[0], first[1], headers, body)
	return true


func _handle(client: Dictionary, method: String, target: String, headers: Dictionary, body: String) -> void:
	if method == "GET" and (target == "/" or target == "/index.html"):
		# 一次页面加载打一行（轮询的是 /api/state，不会刷屏）：浏览器到底打开没打开，看控制台
		print("TUNING PAGE: 页面已加载 %s" % url())
		_reply(client, 200, _page, "text/html; charset=utf-8")
	elif method == "GET" and target == "/api/catalog":
		# 可调目录一局之内不会变，约 200 KB：页面只取一次。转成 JSON 的结果缓存起来，不用每次重算
		if _catalog_json == "":
			_catalog_json = JSON.stringify({"groups": Tuning.groups(), "entries": Tuning.entries()})
		_reply(client, 200, _catalog_json, "application/json; charset=utf-8")
	elif method == "GET" and target == "/api/state":
		_reply_json(client, 200, _state())
	elif method == "GET" and target == "/favicon.ico":
		_reply(client, 204, "")
	elif method == "POST" and target.begins_with("/api/"):
		if String(headers.get("content-type", "")).find("application/json") < 0:
			_reply_json(client, 415, {"ok": false, "error": "只接受 application/json"})
			return
		var json := JSON.new()
		if json.parse(body) != OK or not (json.data is Dictionary):
			_reply_json(client, 400, {"ok": false, "error": "请求体不是合法的 JSON 对象"})
			return
		_reply_json(client, 200, _post(target, json.data))
	else:
		# 预检（OPTIONS）也走到这里：不给跨域许可
		_reply_json(client, 404, {"ok": false, "error": "没有这个地址：%s" % target})


## 每次轮询要的状态：当前值、哪些改过、要不要保存、底表已变的提醒、英雄血量预览、当前关卡。
## 可调目录不在这里（在 /api/catalog），这样页面每 1.5 秒轮询一次只有 4 KB 多，游戏不会卡
func _state() -> Dictionary:
	var state: Dictionary = Tuning.state()
	state.erase("groups")
	state.erase("entries")
	var extra := {}
	if state_provider.is_valid():
		var provided = state_provider.call()
		if provided is Dictionary:
			extra = provided
	state["live"] = bool(extra.get("live", false))
	state["in_level"] = bool(extra.get("in_level", false))
	state["level_key"] = String(extra.get("level_key", ""))
	state["level_name"] = String(extra.get("level_name", ""))
	state["time"] = float(extra.get("time", 0.0))
	state["paused"] = bool(extra.get("paused", false))
	return state


func _post(target: String, data: Dictionary) -> Dictionary:
	match target:
		"/api/set":
			return Tuning.set_value(String(data.get("path", "")), data.get("value"))
		"/api/reset":
			var path := String(data.get("path", ""))
			if path == "":
				Tuning.reset_all()
			else:
				Tuning.reset_value(path)
			return {"ok": true}
		"/api/save":
			var saved := Tuning.save()
			return {"ok": saved, "error": "" if saved else "改动表写不进去，看控制台的 TUNING 提示"}
		"/api/restart":
			return _restart()
	return {"ok": false, "error": "没有这个地址：%s" % target}


func _restart() -> Dictionary:
	if not state_provider.is_valid():
		return {"ok": false, "error": "游戏没在运行，不需要重开"}
	var provided = state_provider.call()
	if not (provided is Dictionary) or not bool(provided.get("in_level", false)):
		return {"ok": false, "error": "现在不在关卡里"}
	# 重开会释放关卡场景，不能在处理网络数据的这一帧做
	(func() -> void: EventBus.restart_requested.emit()).call_deferred()
	return {"ok": true}


func _reply_json(client: Dictionary, code: int, data: Dictionary) -> void:
	_reply(client, code, JSON.stringify(data), "application/json; charset=utf-8")


func _reply(client: Dictionary, code: int, body: String, type: String = "text/plain; charset=utf-8") -> void:
	var bytes := body.to_utf8_buffer()
	var head := "HTTP/1.1 %d %s\r\nContent-Type: %s\r\nContent-Length: %d\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n" \
		% [code, String(REASONS.get(code, "OK")), type, bytes.size()]
	(client["peer"] as StreamPeerTCP).put_data(head.to_utf8_buffer())
	(client["peer"] as StreamPeerTCP).put_data(bytes)
	client["reply_left"] = LINGER_FRAMES


## 在字节数组里找一串字节，返回起始位置；找不到返回 -1。
## PackedByteArray.find 只能找单个字节，所以自己写一个（请求最大 64 KB，够快）
static func _find_bytes(buf: PackedByteArray, pattern: PackedByteArray, from: int = 0) -> int:
	if pattern.is_empty() or buf.size() < pattern.size():
		return -1
	for i in range(maxi(from, 0), buf.size() - pattern.size() + 1):
		var matched := true
		for j in pattern.size():
			if buf[i + j] != pattern[j]:
				matched = false
				break
		if matched:
			return i
	return -1
