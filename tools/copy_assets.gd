extends SceneTree
## 工具：把首版用到的单位 / 建筑渲染图从 blender/warcraft3 复制进工程。
## 只读源目录，不会改它。
##
## 用法（在工程根目录）：
##   godot --headless --path . --script res://tools/copy_assets.gd -- --src=E:/godot/blender/warcraft3/renders/singles
## 复制完必须导入一次，贴图才能在游戏里加载：
##   godot --headless --path . --import --quit
##
## 源目录里每个文件是 {key}.png（512x512 透明底）。要换美术时替换 assets/ 下同名文件即可。

const UNITS_DIR := "res://assets/sprites/units"
const BUILDINGS_DIR := "res://assets/sprites/buildings"
const DEFAULT_SRC := "E:/godot/blender/warcraft3/renders/singles"


func _initialize() -> void:
	var src_dir := DEFAULT_SRC
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--src="):
			src_dir = arg.trim_prefix("--src=")
	if not DirAccess.dir_exists_absolute(src_dir):
		print("找不到源目录: %s" % src_dir)
		quit(2)
		return

	var roster := _read_json("res://data/wc3_units_buildings.json")
	var missing: Array[String] = []
	var copied := 0
	for key in roster.get("units", {}):
		if _copy_one(src_dir, UNITS_DIR, String(key), missing):
			copied += 1
	for key in roster.get("buildings", {}):
		if _copy_one(src_dir, BUILDINGS_DIR, String(key), missing):
			copied += 1
	# 野怪、援军、召唤物（camps.json / skills.json）和营地中间的装饰图（camps.json 的 prop，PR9）。
	# 这些单位多半是借别的图染色的，所以要按 sprite 字段里的文件名去复制，不是按 key
	for doc_path in ["res://data/camps.json", "res://data/skills.json"]:
		var doc := _read_json(doc_path)
		for table in ["creeps", "units", "summons"]:
			for key in doc.get(table, {}):
				if String(key).begins_with("_"):
					continue
				var sprite: String = String(doc[table][key].get("sprite", ""))
				if sprite != "" and _copy_one(src_dir, UNITS_DIR, sprite.get_file().get_basename(), missing):
					copied += 1
		for key in doc.get("camps", {}):
			if String(key).begins_with("_"):
				continue
			var prop: String = String(doc["camps"][key].get("prop", ""))
			if prop != "" and _copy_one(src_dir, UNITS_DIR, prop.get_file().get_basename(), missing):
				copied += 1
	print("复制了 %d 张图；缺少 %d 张" % [copied, missing.size()])
	for key in missing:
		print("  缺少: %s.png" % key)
	quit(0 if missing.is_empty() else 1)


## 返回 true = 复制成功或已存在
func _copy_one(src_dir: String, dst_dir_res: String, key: String, missing: Array[String]) -> bool:
	var src := src_dir.path_join(key + ".png")
	if not FileAccess.file_exists(src):
		missing.append(key)
		return false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dst_dir_res))
	var dst := dst_dir_res.path_join(key + ".png")
	if FileAccess.file_exists(dst):
		return true
	var err := DirAccess.copy_absolute(src, ProjectSettings.globalize_path(dst))
	if err != OK:
		missing.append(key)
		print("  复制失败 %s: %s" % [key, error_string(err)])
		return false
	return true


func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		print("找不到 %s，先跑 tools/import_wc3_data.py" % path)
		quit(2)
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}
