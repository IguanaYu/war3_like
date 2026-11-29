extends SceneTree
## 脚本批量检查：把 scripts/ tests/ tools/ 下所有 .gd 各编译一遍。
## 语法错误、类型不匹配、漏写函数都会让编译返回非 0。在工程根目录运行：
##   godot --headless --path . --script res://tests/check_scripts.gd
## 退出码：0 = 全部通过，1 = 有文件编译失败（失败原因看上面的 SCRIPT ERROR 输出）。
## 改完代码先跑这个，再跑 run_tests.gd。
##
## 实现说明：对每个文件新建一个临时 GDScript、把 class_name 行注释掉再编译。
## 不能直接 reload 工程里的脚本：有实例的脚本会报 "Cannot reload script while instances exist"，
## 带 class_name 的会报 "hides a global script class"，而且可能卡死。
## 注释掉的 class_name 不影响检查：脚本里引用这些类型时仍然能从全局类表里找到。

const DIRS := ["res://scripts", "res://tests", "res://tools"]


func _initialize() -> void:
	var bad: Array[String] = []
	var count := 0
	for dir_path in DIRS:
		var files: Array[String] = []
		_collect(dir_path, files)
		files.sort()
		for path in files:
			count += 1
			if _check(path) != OK:
				bad.append(path)
	for path in bad:
		print("  编译失败: %s" % path)
	print("== 脚本检查：%d 个文件，%d 个失败 ==" % [count, bad.size()])
	quit(1 if not bad.is_empty() else 0)


func _check(path: String) -> Error:
	var script := GDScript.new()
	script.source_code = _strip_class_name(FileAccess.get_file_as_string(path))
	return script.reload()


## 把 "class_name X" 行换成注释
func _strip_class_name(source: String) -> String:
	var out: PackedStringArray = PackedStringArray()
	for line in source.split("\n"):
		out.append("# " + line if line.begins_with("class_name ") else line)
	return "\n".join(out)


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
		elif entry.ends_with(".gd"):
			out.append(full)
		entry = dir.get_next()
	dir.list_dir_end()
