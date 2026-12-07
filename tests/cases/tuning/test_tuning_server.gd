extends "res://tests/support/test_case.gd"
## 调数值页面的本地小服务（scripts/dev/tuning_server.gd）：用真实的连接把页面的请求走一遍。
## 端口交给系统随机分配，不会和正在运行的游戏抢 8765。

const TuningServerScript := preload("res://scripts/dev/tuning_server.gd")

const TEST_FILE := "user://test_tuning_server.json"
const BLIZZARD := "skills.skills.blizzard.levels[0].wave_damage"

var _tuning
var _registry
var _server
var _restarts: int = 0


func setup() -> void:
	World.reset()
	tree.paused = false
	_tuning = tree.root.get_node("Tuning")
	_registry = tree.root.get_node("DataRegistry")
	_tuning.file_path = TEST_FILE
	_restarts = 0
	listen(EventBus.restart_requested, func() -> void:
		_restarts += 1)
	_server = TuningServerScript.new()
	tree.root.add_child(_server)
	eq(_server.start(0), OK, "服务在随机端口上启动")


func teardown() -> void:
	super.teardown()
	_server.stop()
	_server.queue_free()
	_tuning.reset_all()
	_registry.reload_all()
	_tuning.forget_saved()
	_tuning.file_path = Tuning.FILE_PATH
	if FileAccess.file_exists(TEST_FILE):
		DirAccess.remove_absolute(TEST_FILE)


func test_page_is_served() -> void:
	var response: Array = await _request("GET", "/")
	eq(response[0], 200, "首页返回 200")
	ok(String(response[1]).begins_with("<!DOCTYPE html>"), "是页面文件")
	ok(String(response[1]).find("数值调整") >= 0, "页面里有标题")
	response = await _request("GET", "/favicon.ico")
	eq(response[0], 204, "图标请求不给内容也不报错")


func test_state_lists_everything() -> void:
	var response: Array = await _request("GET", "/api/catalog")
	eq(response[0], 200, "可调目录接口返回 200")
	var catalog: Dictionary = _body(response)
	eq((catalog["entries"] as Array).size(), _tuning.entries().size(), "每一项可调数值都在")
	eq((catalog["groups"] as Array).size(), 11, "十一个分组")
	ok(String(response[2]).find("Content-Type: application/json") >= 0, "按 JSON 返回")
	response = await _request("GET", "/api/state")
	eq(response[0], 200, "状态接口返回 200")
	var data: Dictionary = _body(response)
	ok(not data.has("entries"), "轮询的状态里不带目录（目录有 200 KB，只取一次）")
	eq((data["values"] as Array).size(), _tuning.entries().size(), "每一项的当前值都在，顺序和目录一致")
	near(float(_value(data, BLIZZARD)), 40.0, 0.0001, "暴风雪每波伤害当前是 40")
	eq(data["live"], false, "没接游戏时不谎称在线")
	eq(data["in_level"], false, "不在关卡里")
	eq((data["hero_preview"] as Array).size(), 2, "带英雄血量预览")
	print("    轮询一次的状态有 %d 字节" % String(response[1]).to_utf8_buffer().size())


func test_set_and_reset_over_http() -> void:
	var response: Array = await _request("POST", "/api/set", JSON.stringify({"path": BLIZZARD, "value": 80.0}))
	eq(_ok(response), true, "改暴风雪每波伤害")
	eq(DataRegistry.get_skill("blizzard").params(1).get("wave_damage"), 80.0, "数据真的变了")
	response = await _request("GET", "/api/state")
	var data: Dictionary = _body(response)
	eq(float(_value(data, BLIZZARD)), 80.0, "状态里是新值")
	eq(data["changed"][BLIZZARD], true, "标成改过")
	eq(data["needs_save"], true, "提示要保存")
	response = await _request("POST", "/api/set", JSON.stringify({"path": BLIZZARD, "value": -5.0}))
	eq(_ok(response), false, "低于下限被拒，原因返回给页面：%s" % str(_body(response).get("error", "")))
	response = await _request("POST", "/api/set", JSON.stringify({"path": "skills.skills.nosuch.mana", "value": 1.0}))
	eq(_ok(response), false, "目录里没有的路径被拒")
	eq(DataRegistry.get_skill("blizzard").params(1).get("wave_damage"), 80.0, "被拒的请求没碰数据")
	response = await _request("POST", "/api/reset", JSON.stringify({"path": BLIZZARD}))
	eq(_ok(response), true, "单项恢复默认")
	eq(DataRegistry.get_skill("blizzard").params(1).get("wave_damage"), 40.0, "回到 40")
	_tuning.set_value(BLIZZARD, 90.0)
	_tuning.set_value("wc3_units_buildings.units.hu_footman.hp", 500.0)
	response = await _request("POST", "/api/reset", "{}")
	eq(_ok(response), true, "不带 path 就是全部恢复")
	eq(_tuning.changed_paths(), [], "全部回到默认")


func test_save_writes_the_file() -> void:
	await _request("POST", "/api/set", JSON.stringify({"path": BLIZZARD, "value": 80.0}))
	var response: Array = await _request("POST", "/api/save", "{}")
	eq(_ok(response), true, "保存")
	ok(FileAccess.file_exists(TEST_FILE), "改动表写出来了")
	var json := JSON.new()
	json.parse(FileAccess.get_file_as_string(TEST_FILE))
	eq(float(json.data["values"][BLIZZARD]["value"]), 80.0, "文件里是新值")
	response = await _request("GET", "/api/state")
	eq(_body(response)["needs_save"], false, "保存后不用再保存")
	eq(json.data["_note"].find("调数值页面") >= 0, true, "文件开头有一句说明")


func test_rejects_requests_from_other_sites() -> void:
	# 跨站的网页发不了 application/json 之外的……能发的是表单这类简单请求，一律不收
	var response: Array = await _request("POST", "/api/set", JSON.stringify({"path": BLIZZARD, "value": 80.0}), "text/plain")
	eq(response[0], 415, "不是 JSON 的请求被拒")
	eq(DataRegistry.get_skill("blizzard").params(1).get("wave_damage"), 40.0, "数据没被动")
	response = await _request("OPTIONS", "/api/set", "")
	eq(response[0], 404, "跨域预检得不到许可")
	ok(String(response[2]).find("Access-Control") < 0, "回应里没有跨域许可头")
	# Host 不是本机：别的网站把本机地址解析成自己的域名时会出现
	response = await _request("GET", "/api/state", "", "application/json", "evil.example:8765")
	eq(response[0], 403, "Host 不对就被拒")
	response = await _request("POST", "/api/set", "{ 不是 json")
	eq(response[0], 400, "请求体不是 JSON 对象")
	response = await _request("GET", "/api/nothing")
	eq(response[0], 404, "没有的地址")
	response = await _request("POST", "/api/nothing", "{}")
	eq(_ok(response), false, "没有的接口")


func test_restart_only_inside_a_level() -> void:
	var response: Array = await _request("POST", "/api/restart", "{}")
	eq(_ok(response), false, "没接游戏时不能重开")
	_server.state_provider = func() -> Dictionary:
		return {"live": true, "in_level": false, "level_key": "", "level_name": "", "time": 0.0}
	response = await _request("POST", "/api/restart", "{}")
	eq(_ok(response), false, "在标题画面不能重开")
	_server.state_provider = func() -> Dictionary:
		return {"live": true, "in_level": true, "level_key": "boss", "level_name": "破碎隘口", "time": 12.5}
	response = await _request("GET", "/api/state")
	var data: Dictionary = _body(response)
	eq(data["live"], true, "状态里说游戏在运行")
	eq(data["level_name"], "破碎隘口", "带上关卡名")
	near(float(data["time"]), 12.5, 0.001, "带上对局时间")
	# 直接调处理函数（不走网络，所以是同一帧）：重开会释放关卡场景，不能在处理请求的当帧做
	var result: Dictionary = _server._post("/api/restart", {})
	eq(result["ok"], true, "在关卡里可以重开")
	eq(_restarts, 0, "不当场重开")
	await frames(2)
	eq(_restarts, 1, "下一帧才发重开的请求")
	response = await _request("POST", "/api/restart", "{}")
	eq(_ok(response), true, "走网络也一样可以")
	await frames(2)
	eq(_restarts, 2, "网络请求也只触发一次重开")


func test_port_taken() -> void:
	# 游戏外的启动器只试一个端口：被占着（游戏开着）就报失败，不往后挪到别的端口再开一个
	var other = TuningServerScript.new()
	eq(other.start(_server.port, 1), ERR_ALREADY_IN_USE, "同一个端口被占着时报失败")
	eq(other.port, 0, "没有偷偷挪到下一个端口")
	eq(other.start(0, 1), OK, "让系统随便挑就成功")
	ok(other.port != 0 and other.port != _server.port, "挑到了别的端口")
	other.stop()
	other.free()   # 没进场景树，得自己放掉，不然退出时报 "resources still in use"


func test_service_survives_pause() -> void:
	tree.paused = true
	var response: Array = await _request("GET", "/api/state")
	eq(response[0], 200, "暂停时页面照样能用")
	tree.paused = false


func _ok(response: Array) -> bool:
	return bool(_body(response).get("ok", false))


## 轮询状态里某一项的当前值（values 按目录顺序排，不带路径名）
func _value(data: Dictionary, path: String):
	var entries: Array = _tuning.entries()
	for i in entries.size():
		if String(entries[i]["path"]) == path:
			return data["values"][i]
	return null


func _body(response: Array) -> Dictionary:
	var json := JSON.new()
	if json.parse(String(response[1])) != OK or not (json.data is Dictionary):
		return {}
	return json.data


## 发一个请求，返回 [状态码, 响应体, 完整回应]
func _request(method: String, target: String, body: String = "", content_type: String = "application/json",
		host: String = "") -> Array:
	if host == "":
		host = "127.0.0.1:%d" % _server.port
	var peer := StreamPeerTCP.new()
	peer.connect_to_host("127.0.0.1", _server.port)
	var connected := false
	for i in 240:
		peer.poll()   # 连接状态不会自己更新，每帧问一次
		if peer.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			connected = true
			break
		await tree.process_frame
	if not connected:
		peer.disconnect_from_host()
		return [0, "连不上服务", ""]
	var text := "%s %s HTTP/1.1\r\nHost: %s\r\nConnection: close\r\n" % [method, target, host]
	if method == "POST":
		text += "Content-Type: %s\r\nContent-Length: %d\r\n" % [content_type, body.to_utf8_buffer().size()]
	text += "\r\n" + body
	peer.put_data(text.to_utf8_buffer())
	var raw := PackedByteArray()
	for i in 480:
		peer.poll()
		var available := peer.get_available_bytes()
		if available > 0:
			# get_partial_data 返回 [错误码, 读到的字节]
			var result: Array = peer.get_partial_data(available)
			raw.append_array(result[1])
			if _complete(raw):
				break
		elif raw.size() > 0 and peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			break
		await tree.process_frame
	peer.disconnect_from_host()
	var whole := raw.get_string_from_utf8()
	var head_end := whole.find("\r\n\r\n")
	if head_end < 0:
		return [0, "回应不完整", whole]
	var status_line: PackedStringArray = whole.left(head_end).split("\r\n")[0].split(" ")
	return [int(status_line[1]) if status_line.size() > 1 else 0, whole.substr(head_end + 4), whole]


## 回应的头到了、而且请求体收全了
func _complete(raw: PackedByteArray) -> bool:
	var head_end := _find(raw, "\r\n\r\n")
	if head_end < 0:
		return false
	for line in raw.slice(0, head_end).get_string_from_utf8().split("\r\n"):
		if line.to_lower().begins_with("content-length:"):
			return raw.size() >= head_end + 4 + int(line.get_slice(":", 1).strip_edges())
	return true


static func _find(raw: PackedByteArray, needle: String) -> int:
	var text := raw.get_string_from_utf8()
	# 请求头全是 ASCII，字符串里的位置就是字节位置
	return text.find(needle)
