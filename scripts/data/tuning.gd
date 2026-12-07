extends Node
## 调数值（autoload：Tuning）。调数值页面的读写入口；页面和本地小服务在 scripts/dev/tuning_server.gd。
##
## 数值分三层：
##   底表    data/ 下现有的 JSON，DataRegistry 启动时读入。页面不改它
##   改动表  data/tuning.json，只记在页面上"保存"过的改动，启动时叠在底表上
##   当前值  内存里的实际数值。页面上每改一下就写这里，立刻生效；不点保存就不落盘
##
## 用路径指认一个数值，格式是"文件名.文件里的位置"，例如
##   skills.skills.blizzard.levels[0].wave_damage     data/skills.json → skills → blizzard → levels 第 0 项
##   wc3_units_buildings.units.hu_footman.hp
##   meta.talents[might].costs[1]                     列表里按每一项的 key 找；[id=mid_03] 按别的字段找
## 哪些数值可以调由 data/tuning_catalog.json（可调目录）决定；没登记的路径 set_value 会拒绝。
##
## 默认值读 DataRegistry.raw_defaults（干净的底表副本）；当前值直接改 DataRegistry 正在用的那一份
## （就地改这一个数，不替换整个字典或对象），所以"用到时才查表"的代码马上就能看到新值。
## 开局时抄了一份参数的对象（场上的单位、势力 AI）由 main.gd 监听 EventBus.tuning_changed，
## 再调它们的 refresh_from_data() 跟上。
##
## 测试不要让 data/tuning.json 影响结果：tests/run_tests.gd 启动时调 forget_saved() 再重读底表。
## 要测保存和加载，把 file_path 指到别的文件（做法同 SaveData.file_path）。

const FILE_PATH := "res://data/tuning.json"
const CATALOG_PATH := "res://data/tuning_catalog.json"
const TUNING_NOTE := "调数值页面保存的改动，启动时叠在 data/ 其它表之上。删掉某一项 = 那一项恢复默认。手改这个文件后要重开游戏才生效。"
const EFFECT_NAMES := {"live": "立刻生效", "restart": "重开本局生效"}

## 改动表在哪。测试里指到别的文件，别写玩家真实的调参
var file_path: String = FILE_PATH
## 启动时是否叠加改动表。测试运行器把它设成 false
var apply_saved: bool = true
## 已保存的改动：路径 -> {"value": 值, "base": 保存当时的底表值}
var overrides: Dictionary = {}
## 保存之后底表又变过的路径（之后的规格整份替换了数据文件时会出现）。仍然生效，页面会提醒
var stale_paths: Array = []
## 这次运行里在页面上改过、还没保存的：路径 -> 值
var _edits: Dictionary = {}
## 改动表文件里现在写着的内容（深拷贝）。内存里的改动和它不一样就说明有东西要保存
var _on_disk: Dictionary = {}
var _entries: Array = []          # 可调目录展开后的每一项
var _by_path: Dictionary = {}     # 路径 -> 目录里的一项
var _groups: Array = []           # 页面左侧的分组


func _ready() -> void:
	_load_catalog()
	load_saved()
	if apply_saved:
		apply_saved_overrides()


# ---------------------------------------------------------------------------
# 查询（页面用）
# ---------------------------------------------------------------------------

## 可调目录展开后的每一项：path / name / group / group_name / section / variant / effect / unit / default，
## 可能还有 min / max / int / note。section 是哪一类（"英雄技能 · 暴风雪"），variant 是同类里的哪一种（"2 级"）
func entries() -> Array:
	return _entries


## 页面左侧的分组：每一项 {"key", "name", "count"}
func groups() -> Array:
	return _groups


func has_path(path: String) -> bool:
	return _by_path.has(path)


## 底表里的值（data/ 下的 JSON，不含任何调参改动）
func default_value(path: String) -> Variant:
	var segs := split_path(path)
	if segs.is_empty() or not DataRegistry.raw_defaults.has(segs[0]):
		return null
	var slot := _find_slot(DataRegistry.raw_defaults[segs[0]], segs.slice(1))
	if slot.is_empty():
		return null
	return _read_step(slot[0], slot[1])


## 现在用的值：这次运行里改过的 > 改动表里保存的 > 底表
func current_value(path: String) -> Variant:
	if _edits.has(path):
		return _edits[path]
	if overrides.has(path):
		return overrides[path]["value"]
	return default_value(path)


## 这个数值现在和底表不一样（没保存的改动或改动表里的都算）
func is_changed(path: String) -> bool:
	return _edits.has(path) or overrides.has(path)


## 和底表不一样的路径，按目录里的顺序
func changed_paths() -> Array:
	var result: Array = []
	for entry in _entries:
		var path: String = entry["path"]
		if is_changed(path):
			result.append(path)
	return result


## 改了还没保存的有几项
func unsaved_count() -> int:
	return _edits.size()


## 内存里的改动和改动表文件不一样：新改过的、改回默认的、恢复默认去掉的都算。
## "恢复全部默认"之后也要能再点一次保存，否则下次启动旧的改动又回来
func needs_save() -> bool:
	if not _edits.is_empty():
		return true
	if overrides.size() != _on_disk.size():
		return true
	for path in overrides:
		if not _on_disk.has(path) or not _same(float(_on_disk[path]["value"]), float(overrides[path]["value"])):
			return true
	return false


## 页面一次要的全部状态。values 是每一项的当前值，顺序和 entries() 一致（不带路径名，轮询时省流量）
func state() -> Dictionary:
	var values: Array = []
	var changed := {}
	for entry in _entries:
		var path: String = entry["path"]
		values.append(current_value(path))
		if is_changed(path):
			changed[path] = true
	return {
		"groups": _groups,
		"entries": _entries,
		"values": values,
		"changed": changed,
		"unsaved_paths": _edits.keys(),
		"needs_save": needs_save(),
		"stale": stale_paths,
		"hero_preview": _hero_preview(),
	}


## 每个英雄按现在的数值算出来的 1 级和满级血量、法力、护甲。英雄血量是算出来的，
## 页面把结果摆出来，调的人才看得出该动哪个数
func _hero_preview() -> Array:
	var result: Array = []
	var rules: Dictionary = DataRegistry.hero_rules
	var hp_per_str := float(rules.get("hp_per_str", 25))
	var mana_per_int := float(rules.get("mana_per_int", 15))
	var armor_per_agi := float(rules.get("armor_per_agi", 0.3))
	var levels := maxi(1, int(DataRegistry.const_value("hero.max_level", 10)))
	for key in DataRegistry.heroes:
		var h: HeroStats = DataRegistry.heroes[key]
		result.append({
			"key": key,
			"name": h.name_cn,
			"lv1_hp": h.base_hp + h.strength * hp_per_str,
			"max_hp": h.base_hp + (h.strength + h.strength_growth * float(levels - 1)) * hp_per_str,
			"lv1_mana": h.base_mana + h.intelligence * mana_per_int,
			"max_mana": h.base_mana + (h.intelligence + h.intelligence_growth * float(levels - 1)) * mana_per_int,
			"lv1_armor": h.base_armor,
			"max_armor": h.base_armor + h.agility_growth * float(levels - 1) * armor_per_agi,
		})
	return result


# ---------------------------------------------------------------------------
# 改、恢复、保存
# ---------------------------------------------------------------------------

## 改一个数值：写进内存并立刻生效，同时记成"还没保存"。成功返回 {"ok": true}
func set_value(path: String, value, notify: bool = true) -> Dictionary:
	var entry: Dictionary = _by_path.get(path, {})
	if entry.is_empty():
		return {"ok": false, "error": "可调目录里没有这个数值：%s" % path}
	if not (value is float or value is int) or not is_finite(float(value)):
		return {"ok": false, "error": "不是数字：%s" % str(value)}
	var number := float(value)
	if bool(entry.get("int", false)):
		number = float(roundi(number))
	if entry.has("min") and number < float(entry["min"]) - 0.000001:
		return {"ok": false, "error": "不能小于 %s" % str(entry["min"])}
	if entry.has("max") and number > float(entry["max"]) + 0.000001:
		return {"ok": false, "error": "不能大于 %s" % str(entry["max"])}
	if _write_live(path, number) != OK:
		return {"ok": false, "error": "数据表里找不到这个位置（data/ 下的文件改过了）"}
	# 改回底表值就不算改动了：这次运行的记录和改动表里的旧记录一起去掉（下次保存时写进文件）
	if _same(number, default_value(path)):
		_edits.erase(path)
		overrides.erase(path)
		stale_paths.erase(path)
	else:
		_edits[path] = number
	if notify:
		EventBus.tuning_changed.emit(path)
	return {"ok": true}


## 恢复成一个数值的底表值（这次运行的改动和改动表里保存的都去掉）
func reset_value(path: String, notify: bool = true) -> void:
	if not _by_path.has(path):
		return
	var was_changed := is_changed(path)
	_edits.erase(path)
	overrides.erase(path)
	stale_paths.erase(path)
	_write_live(path, default_value(path))
	if notify and was_changed:
		EventBus.tuning_changed.emit(path)


## 全部恢复成底表值
func reset_all() -> void:
	for path in changed_paths():
		reset_value(path, false)
	stale_paths.clear()
	EventBus.tuning_changed.emit("")


## 把现在和底表不一样的数值写进改动表；已经和底表一样的从改动表里去掉
## （包括以前保存过、这次改回默认的）
func save() -> bool:
	var paths := overrides.keys()
	for path in _edits:
		if not paths.has(path):
			paths.append(path)
	for path in paths:
		if _same(current_value(path), default_value(path)):
			overrides.erase(path)
		else:
			overrides[path] = {"value": current_value(path), "base": default_value(path)}
	_edits.clear()
	stale_paths.clear()
	paths = overrides.keys()
	paths.sort()
	var values := {}
	for path in paths:
		values[path] = overrides[path]
	var payload := JSON.stringify({"_note": TUNING_NOTE, "values": values}, "\t") + "\n"
	if values.is_empty():
		# JSON.stringify 把空字典排成好几行，手写一个整齐的
		payload = "{\n\t\"_note\": \"%s\",\n\t\"values\": {}\n}\n" % TUNING_NOTE
	var temp := file_path + ".tmp"
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file == null:
		print("TUNING: 写不了 %s" % temp)
		return false
	var wrote := file.store_string(payload)
	file.close()
	if not wrote:
		DirAccess.remove_absolute(temp)
		return false
	# Windows 上 rename 会直接盖掉目标文件（save_data.gd 里试过）
	if DirAccess.rename_absolute(temp, file_path) != OK:
		print("TUNING: 没能把 %s 换成 %s" % [temp, file_path])
		DirAccess.remove_absolute(temp)
		return false
	_on_disk = overrides.duplicate(true)
	return true


## 读改动表。缺文件就当没有改动。目录里没有的路径会忽略并打印出来
func load_saved() -> void:
	overrides.clear()
	stale_paths.clear()
	_edits.clear()
	_on_disk.clear()
	if not FileAccess.file_exists(file_path):
		return
	var doc := _read_json_file(file_path)
	if doc.is_empty():
		return
	for path in doc.get("values", {}):
		var item = doc["values"][path]
		if not item is Dictionary or not (item.get("value") is float or item.get("value") is int):
			continue
		if not _by_path.has(path):
			print("TUNING: %s 里的 %s 不在可调目录里，忽略了" % [file_path, path])
			continue
		overrides[path] = {"value": float(item["value"]), "base": item.get("base")}
	_on_disk = overrides.duplicate(true)
	for path in overrides:
		var base = overrides[path]["base"]
		if (base is float or base is int) and not _same(float(base), default_value(path)):
			stale_paths.append(path)


## 把改动表里的值叠到内存里。只在启动时用：这时候场上还没有单位，不用通知谁
func apply_saved_overrides() -> void:
	var applied := 0
	for path in overrides:
		if _write_live(path, overrides[path]["value"]) == OK:
			applied += 1
	if applied > 0:
		print("TUNING: %s 有 %d 项调参生效（单元测试不受影响，模拟和对局会用到）" % [file_path, applied])


## 测试运行器用：忘掉改动表（包括已经叠上去的），之后由调用方重读底表
func forget_saved() -> void:
	apply_saved = false
	overrides.clear()
	stale_paths.clear()
	_edits.clear()
	_on_disk.clear()


# ---------------------------------------------------------------------------
# 可调目录的展开
# ---------------------------------------------------------------------------

func _load_catalog() -> void:
	_entries.clear()
	_by_path.clear()
	_groups.clear()
	var doc := _read_json_file(CATALOG_PATH)
	if doc.is_empty():
		push_error("Tuning: 读不到可调目录 %s，调数值页面会是空的" % CATALOG_PATH)
		return
	var sets: Dictionary = doc.get("item_sets", {})
	for group in doc.get("groups", []):
		if not group is Dictionary:
			continue
		var before := _entries.size()
		for section in group.get("sections", []):
			if section is Dictionary:
				_expand_section(group, section, sets)
		_groups.append({
			"key": String(group.get("key", "")),
			"name": String(group.get("name_cn", "")),
			"count": _entries.size() - before,
		})


func _expand_section(group: Dictionary, section: Dictionary, sets: Dictionary) -> void:
	var title := String(section.get("name_cn", ""))
	if section.has("each"):
		_expand_each(group, section, sets, 0, PackedStringArray(), title)
		return
	for item in _section_items(section, sets):
		_expand_item(group, title, PackedStringArray(), item)


## 一节里要展开的条目。{"items_from": 名字, "at": 前缀} 把一组常用条目接在前缀下面，
## 省得每种单位、每一关重写一遍。小节里写的 index_label、note、effect 是这一节条目的默认值
## （条目自己写了的以条目为准）
func _section_items(section: Dictionary, sets: Dictionary) -> Array:
	var result: Array = []
	for entry in section.get("items", []):
		if not entry is Dictionary:
			continue
		var templates: Array = []
		if entry.has("items_from"):
			var prefix := String(entry.get("at", ""))
			for item in sets.get(String(entry["items_from"]), []):
				if item is Dictionary:
					templates.append([prefix, item])
		else:
			templates.append(["", entry])
		for template in templates:
			var copy: Dictionary = (template[1] as Dictionary).duplicate()
			if template[0] != "":
				copy["path"] = String(template[0]) + "." + String(copy.get("path", ""))
			for extra in ["index_label", "note", "effect"]:
				if not copy.has(extra) and section.has(extra):
					copy[extra] = section[extra]
			result.append(copy)
	return result


## 带 each 的一节：对数据里的每一个（每个技能、每个兵种、每一关……）各展开一遍条目。
## each 写成数组就是层层嵌套，例如先每一关、再每一方
func _expand_each(group: Dictionary, section: Dictionary, sets: Dictionary, depth: int,
		base: PackedStringArray, label: String) -> void:
	var each = section.get("each")
	var step = each[depth] if each is Array else each
	var path_text: String = step if step is String else String(step.get("path", ""))
	var names: Dictionary = step.get("names", {}) if step is Dictionary else {}
	var name_field: String = String(step.get("name_field", "key")) if step is Dictionary else "key"
	var index_label: String = String(step.get("label", "")) if step is Dictionary else ""
	var segs := PackedStringArray(base)
	segs.append_array(split_path(path_text))
	var node = _walk_raw(segs)
	var prefix := (label + " · ") if label != "" else ""
	if node is Dictionary:
		var keys: Array = node.keys()
		keys.sort()
		for key in keys:
			if node[key] is Dictionary and _matches(node[key], section.get("where")):
				var next := PackedStringArray(segs)
				next.append(String(key))
				var shown = String(names.get(key, node[key].get("name_cn", key)))
				_expand_instance(group, section, sets, depth, next, prefix + shown)
	elif node is Array:
		for i in node.size():
			var item = node[i]
			if not item is Dictionary or not _matches(item, section.get("where")):
				continue
			var next := PackedStringArray(segs)
			# 列表里优先用字段值定位（[key=xx]），以后插入一项也不会错位
			if item.has(name_field):
				next.append("#" + name_field + "=" + String(item[name_field]))
			else:
				next.append("#" + str(i))
			_expand_instance(group, section, sets, depth, next,
				prefix + _instance_name(item, names, name_field, index_label, i))


func _expand_instance(group: Dictionary, section: Dictionary, sets: Dictionary, depth: int,
		segs: PackedStringArray, label: String) -> void:
	var each = section.get("each")
	if each is Array and depth + 1 < each.size():
		_expand_each(group, section, sets, depth + 1, segs, label)
		return
	for item in _section_items(section, sets):
		_expand_item(group, label, segs, item)


## where 里的每个字段都要相等；值写成数组就是"在其中之一"
func _matches(item: Dictionary, where) -> bool:
	if not where is Dictionary:
		return true
	for field in where:
		var actual = item.get(field)
		var expected = where[field]
		if expected is Array:
			if not expected.has(actual):
				return false
		elif actual != expected:
			return false
	return true


func _instance_name(item: Dictionary, names: Dictionary, name_field: String, index_label: String, index: int) -> String:
	if item.has(name_field) and names.has(String(item[name_field])):
		return String(names[String(item[name_field])])
	if item.has("name_cn"):
		return String(item["name_cn"])
	if index_label != "":
		return index_label % (index + 1)
	if item.has(name_field):
		return String(item[name_field])
	return "第 %d 项" % (index + 1)


func _expand_item(group: Dictionary, label: String, base: PackedStringArray, item: Dictionary) -> void:
	var segs := PackedStringArray(base)
	segs.append_array(split_path(String(item.get("path", ""))))
	_expand_wildcards(group, label, segs, item, "")


## 条目路径里的 [] 展开成整个列表（每一级技能、每一波），* 展开成一个字典里的全部数字字段，
## 值还是字典的也跟着往下走（V3-04：equipment 的 skill_mods.*.* 和 drop_weights.*.*）。
## 数据里没有这个字段的条目自动跳过（比如只有风暴之锤有 stun）。
## variant 是同一条目在各次展开之间的区别（"1 级"、"第 2 波"），页面按它排成几列
func _expand_wildcards(group: Dictionary, label: String, segs: PackedStringArray, item: Dictionary,
		variant: String) -> void:
	for i in segs.size():
		var seg := segs[i]
		if seg != "#" and seg != "*":
			continue
		var node = _walk_raw(segs.slice(0, i))
		if node is Array:
			for index in node.size():
				var next := PackedStringArray(segs)
				# 元素有 key 就按 key 定位（[or_shaman]），以后调换顺序也不会错位
				var element = node[index]
				if item.has("index_name") and element is Dictionary and element.has("key"):
					next[i] = "#key=" + String(element["key"])
				else:
					next[i] = "#" + str(index)
				var part := _index_name(item, element, index)
				_expand_wildcards(group, label, next, item, part if variant == "" else variant + " · " + part)
		elif node is Dictionary:
			for field in node:
				# 数字字段直接落条目；字典字段继续往下展开，最后不是数字的候选 _add_entry 会淘汰
				if node[field] is float or node[field] is int or node[field] is Dictionary:
					var next := PackedStringArray(segs)
					next[i] = String(field)
					# 字典通配展开出来的每一项，名字就是那个字段的中文名
					var named: Dictionary = item.duplicate()
					named["name_cn"] = _field_name(item, String(field))
					_expand_wildcards(group, label, next, named, variant)
		return
	_add_entry(group, label, variant, segs, item)


## 列表第 index 项在页面上的名字：index_names 逐个指定 > index_name 查那张表的 name_cn > index_label > 序号
func _index_name(item: Dictionary, element, index: int) -> String:
	if item.has("index_names") and index < (item["index_names"] as Array).size():
		return String(item["index_names"][index])
	if item.has("index_name") and element is Dictionary and element.has("key"):
		var segs := split_path(String(item["index_name"]))
		segs.append("#" + String(element["key"]))
		var target = _walk_raw(segs)
		if target is Dictionary:
			return String(target.get("name_cn", element["key"]))
	if item.has("index_label"):
		var number := index if bool(item.get("index_from_zero", false)) else index + 1
		return String(item["index_label"]) % number
	return str(index + 1)


func _field_name(item: Dictionary, field: String) -> String:
	var names: Dictionary = item.get("names", {})
	return String(names.get(field, field))


func _add_entry(group: Dictionary, label: String, variant: String, segs: PackedStringArray, item: Dictionary) -> void:
	var path := join_path(segs)
	if _by_path.has(path):
		return
	var slot := _find_slot(DataRegistry.raw_defaults.get(segs[0]), segs.slice(1))
	if slot.is_empty():
		return
	var value = _read_step(slot[0], slot[1])
	if not (value is float or value is int):
		return
	var entry := {
		"path": path,
		"name": String(item.get("name_cn", segs[segs.size() - 1])),
		"group": String(group.get("key", "")),
		"group_name": String(group.get("name_cn", "")),
		"section": label,
		"variant": variant,
		"effect": String(item.get("effect", group.get("effect", "live"))),
		"unit": String(item.get("unit", "")),
		"default": value,
	}
	for extra in ["min", "max", "int", "note"]:
		if item.has(extra):
			entry[extra] = item[extra]
	_entries.append(entry)
	_by_path[path] = entry


func _walk_raw(segs: PackedStringArray) -> Variant:
	if segs.is_empty() or not DataRegistry.raw_defaults.has(segs[0]):
		return null
	return _walk(DataRegistry.raw_defaults[segs[0]], segs.slice(1))


# ---------------------------------------------------------------------------
# 把路径落到内存里正在用的那一份数据上
# ---------------------------------------------------------------------------

## 把一个数写进内存里所有对应的位置。返回 OK 或 ERR_DOES_NOT_EXIST
func _write_live(path: String, number: float) -> Error:
	var slots := live_slots(split_path(path))
	if slots.is_empty():
		return ERR_DOES_NOT_EXIST
	for slot in slots:
		_write_slot(slot, number)
	return OK


## 一个路径在内存里的落点，每项是 [容器, 最后一段]。通常只有一个；
## 三选一的共用属性（building_common）会落到每一种三选一建筑上
func live_slots(segs: PackedStringArray) -> Array:
	var result: Array = []
	if segs.is_empty():
		return result
	var file := segs[0]
	var rest := segs.slice(1)
	if rest.is_empty():
		return result
	var first := rest[0]
	match file:
		"constants":
			_add_slot(result, DataRegistry.constants, rest)
		"damage_table":
			_add_slot(result, DamageTable.table(), rest.slice(1))
		"levels":
			_add_slot(result, DataRegistry.levels, rest.slice(1))
		"meta":
			_add_slot(result, DataRegistry.meta, rest)
		"heroes":
			if first == "rules":
				_add_slot(result, DataRegistry.hero_rules, rest.slice(1))
			else:
				_add_slot(result, DataRegistry.heroes.get(_plain(rest[1])), rest.slice(2))
		"skills":
			if first == "autocast":
				_add_slot(result, DataRegistry.autocast, rest.slice(1))
			else:
				# skills.<key> 是 SkillData；summons.<key> 是召唤物的 UnitStats
				var table: Dictionary = DataRegistry.units if first == "summons" else DataRegistry.skills
				_add_slot(result, table.get(_plain(rest[1])), rest.slice(2))
		"wc3_units_buildings", "pve_structures", "camps", "ally_blueprints":
			match first:
				"units", "creeps":
					_add_slot(result, DataRegistry.units.get(_plain(rest[1])), rest.slice(2))
				"buildings":
					_add_slot(result, DataRegistry.buildings.get(_plain(rest[1])), rest.slice(2))
				"camps":
					_add_slot(result, DataRegistry.camps, rest.slice(1))
				"blueprints":
					_add_slot(result, DataRegistry.blueprints, rest.slice(1))
				"building_common":
					for id in DataRegistry.blueprints:
						var building_key := String(DataRegistry.blueprints[id].get("building_key", ""))
						_add_slot(result, DataRegistry.buildings.get(building_key), rest.slice(1))
		"equipment":
			if first == "items":
				_add_slot(result, DataRegistry.equipment.get(_plain(rest[1])), rest.slice(2))
			else:
				_add_slot(result, DataRegistry.equipment_rules, rest)
		"skill_upgrades":
			# 技能卡表（V3-06）：cards 是字典、key 是卡的 key（skill_upgrades.cards.<卡 key>.mods.…）；
			# odds 是列表（skill_upgrades.odds[4].gold），和 equipment 的写法一样
			if first == "cards":
				_add_slot(result, DataRegistry.skill_upgrades.get(_plain(rest[1])), rest.slice(2))
			else:
				_add_slot(result, DataRegistry.skill_upgrade_rules, rest)
		"shops":
			# 商店表（V3-05）：文件顶层就是各家商店（key 是商店类型），和 heroes 的 heroes.、
			# equipment 的 items. 不一样，没有中间那层容器。这一步还没有数字，分支先占好位置
			# （13 加的雇佣兵和实验室也在这里）
			_add_slot(result, DataRegistry.shops.get(_plain(first)), rest.slice(1))
		"ally_techs":
			# 队友科技表（V3-08）：ally_techs.techs.<卡 key>.… 落到那张卡上；其余（categories 等）落规则
			if first == "techs":
				_add_slot(result, DataRegistry.ally_techs.get(_plain(rest[1])), rest.slice(2))
			else:
				_add_slot(result, DataRegistry.ally_tech_rules, rest)
	return result


func _add_slot(result: Array, root: Variant, segs: PackedStringArray) -> void:
	var slot := _find_slot(root, segs)
	if not slot.is_empty():
		result.append(slot)


# ---------------------------------------------------------------------------
# 路径工具（都是静态的，测试和别处也能用）
# ---------------------------------------------------------------------------

## 把路径拆成段。普通段是名字；"#" 开头的是方括号里的内容：
## 纯数字是数组下标，"字段=值"按那个字段找，其余按 key 字段找；只有 "#" 表示通配
static func split_path(path: String) -> PackedStringArray:
	var segs := PackedStringArray()
	var buffer := ""
	var bracket := false
	for i in path.length():
		var ch := path[i]
		if ch == "[" or ch == "]" or (ch == "." and not bracket):
			if not buffer.is_empty():
				segs.append(("#" if bracket else "") + buffer)
			elif ch == "]" and bracket:
				segs.append("#")   # 空的 [] 是通配
			buffer = ""
			bracket = ch == "["
		else:
			buffer += ch
	if not buffer.is_empty():
		segs.append(("#" if bracket else "") + buffer)
	return segs


static func join_path(segs: PackedStringArray) -> String:
	var text := ""
	for seg in segs:
		if not seg.begins_with("#"):
			text += ("." if text != "" else "") + seg
		elif seg.begins_with("#key="):
			# 按 key 找的简写：[might]
			text += "[" + seg.substr(5) + "]"
		else:
			text += "[" + seg.substr(1) + "]"
	return text


static func _plain(seg: String) -> String:
	return seg.substr(1) if seg.begins_with("#") else seg


## 从 node 里往下走一段
static func _read_step(node: Variant, seg: String) -> Variant:
	if node == null:
		return null
	if not seg.begins_with("#"):
		if node is Object:
			return node.get(seg)
		if node is Dictionary and node.has(seg):
			return node[seg]
		return null
	var body := seg.substr(1)
	if node is Array:
		if body.is_valid_int():
			var index := int(body)
			return node[index] if index >= 0 and index < node.size() else null
		var field := "key"
		var wanted := body
		if body.contains("="):
			field = body.get_slice("=", 0)
			wanted = body.get_slice("=", 1)
		for item in node:
			if item is Dictionary and item.has(field) and String(item[field]) == wanted:
				return item
		return null
	if node is Dictionary and node.has(body):
		return node[body]
	return null


static func _walk(root: Variant, segs: PackedStringArray) -> Variant:
	var node = root
	for seg in segs:
		node = _read_step(node, seg)
		if node == null:
			return null
	return node


## 找到 segs 指向的位置，返回 [所在的容器, 最后一段]；找不到返回 []
static func _find_slot(root: Variant, segs: PackedStringArray) -> Array:
	if segs.is_empty() or root == null:
		return []
	var node = _walk(root, segs.slice(0, segs.size() - 1))
	if node == null:
		return []
	var last := segs[segs.size() - 1]
	if node is Object:
		return [node, last] if node.get(last) != null else []
	if node is Dictionary:
		return [node, last] if node.has(_plain(last)) else []
	if node is Array:
		return [node, last] if _read_step(node, last) != null else []
	return []


static func _write_slot(slot: Array, value: Variant) -> void:
	var holder = slot[0]
	var plain := _plain(slot[1])
	# 原来是整数（资源上的 int 字段）就保持整数
	var current = _read_step(holder, slot[1])
	if current != null and typeof(current) == TYPE_INT:
		value = int(value)
	if holder is Object:
		holder.set(plain, value)
	elif holder is Array:
		holder[int(plain)] = value
	else:
		holder[plain] = value


static func _same(a: float, b: Variant) -> bool:
	if not (b is float or b is int):
		return false
	return absf(a - float(b)) <= 0.000001 * maxf(1.0, absf(float(b)))


static func _read_json_file(path: String) -> Dictionary:
	# 这两种情况用 print 不用 push_warning：文件坏了是提醒人看，不算引擎报错（测试和模拟把警告当报错）
	if not FileAccess.file_exists(path):
		print("TUNING: 找不到文件 %s" % path)
		return {}
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK or not (json.data is Dictionary):
		print("TUNING: %s 不是合法的 JSON（第 %d 行：%s），当作空的" % [path, json.get_error_line(), json.get_error_message()])
		return {}
	return json.data
