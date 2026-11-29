extends RefCounted
## 测试运行器：找出某目录下所有 test_*.gd，运行其中每个 test_ 开头的方法。
## filter 不为空时，只跑路径里包含该字符串的文件（例如 "pr2" 只跑 PR2 的测试）。

var tree: SceneTree
var ran: int = 0
var total_checks: int = 0
var total_failures: int = 0
var logger = null    # tests/support/error_logger.gd 的实例（可以不设）。设了之后，测试期间引擎报的错也算这个测试失败


func _init(t: SceneTree) -> void:
	tree = t


## 返回 true = 全部通过。一个测试都没运行也算失败（说明测试文件没加载上）
func run_dir(dir_path: String, filter: String = "") -> bool:
	var files: Array[String] = []
	_collect(dir_path, files)
	files.sort()
	var started_ms := Time.get_ticks_msec()
	for path in files:
		if filter != "" and not path.contains(filter):
			continue
		await _run_file(path)
	var elapsed := Time.get_ticks_msec() - started_ms
	print("== 测试结束：运行 %d 个，检查 %d 次，失败 %d 次，耗时 %.1f 秒 ==" % [ran, total_checks, total_failures, elapsed / 1000.0])
	return total_failures == 0 and ran > 0


func _run_file(path: String) -> void:
	var script: GDScript = load(path)
	# 有语法错误的脚本 load() 也能拿到对象，但一个测试方法都列不出来。所以两者都查
	if script == null or not script.can_instantiate():
		total_failures += 1
		print("加载失败（先用 tests/check_scripts.gd 看是哪一行）: %s" % path)
		return
	print(path.get_file())
	for method in script.get_script_method_list():
		var method_name := String(method["name"])
		if not method_name.begins_with("test_"):
			continue
		var case = script.new()
		case.tree = tree
		case.case_name = method_name
		case.setup()
		var errors_before: int = logger.errors.size() if logger != null else 0
		await case.call(method_name)
		case.teardown()
		ran += 1
		# 引擎报错不会让断言失败，这里手动把它算成失败，否则"带病"的代码也能全绿通过
		if logger != null and logger.errors.size() > errors_before:
			var new_errors: int = logger.errors.size() - errors_before
			case.failures.append("测试期间引擎报了 %d 个错，第一个：%s" % [new_errors, logger.errors[errors_before]])
		total_checks += case.checks
		total_failures += case.failures.size()
		if not case.failures.is_empty():
			for failure in case.failures:
				print("  失败 %s: %s" % [method_name, failure])


func _collect(dir_path: String, out: Array[String]) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		var full := dir_path.path_join(entry)
		if dir.current_is_dir():
			if not entry.begins_with("."):
				_collect(full, out)
		elif entry.begins_with("test_") and entry.ends_with(".gd"):
			out.append(full)
		entry = dir.get_next()
	dir.list_dir_end()
