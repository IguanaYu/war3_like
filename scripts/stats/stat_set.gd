class_name StatSet
extends RefCounted
## 运行时属性计算：最终值 = (基础值 + Σ平加) × Π倍率。
## 每个修正都带来源 id（升级、光环、buff、减速……），同一来源同一属性再次添加会覆盖而不是叠加。

var _base: Dictionary = {}
var _mods: Dictionary = {}    # "来源id|属性名" -> {"flat": 平加, "mult": 倍率}


func _init(base: Dictionary = {}) -> void:
	_base = base.duplicate()


func set_base(stat: String, value: float) -> void:
	_base[stat] = value


func get_base(stat: String) -> float:
	return float(_base.get(stat, 0.0))


## 添加修正。同 source_id + 同 stat 再调用会覆盖旧值。
func add_modifier(source_id: String, stat: String, flat: float = 0.0, mult: float = 1.0) -> void:
	_mods[source_id + "|" + stat] = {"flat": flat, "mult": mult}


## 去掉某一项修正
func remove_modifier(source_id: String, stat: String) -> void:
	_mods.erase(source_id + "|" + stat)


## 去掉某个来源的全部修正（buff 到期、走出光环范围）
func remove_source(source_id: String) -> void:
	var prefix := source_id + "|"
	for key in _mods.keys():
		if String(key).begins_with(prefix):
			_mods.erase(key)


## 某来源是否正在影响某属性
func has_modifier(source_id: String, stat: String) -> bool:
	return _mods.has(source_id + "|" + stat)


func get_value(stat: String) -> float:
	var value: float = get_base(stat)
	var mult: float = 1.0
	var suffix := "|" + stat
	for key in _mods:
		if String(key).ends_with(suffix):
			value += float(_mods[key]["flat"])
			mult *= float(_mods[key]["mult"])
	return value * mult


## 修正来源的只读快照（V2-04 查看卡用）。stat 为空返回全部，否则只含指定属性。
## 返回的字典完全独立于内部 _mods，不修改计算和缓存。
func get_modifier_entries(stat: String = "") -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	for key in _mods:
		var parts := String(key).split("|")
		if parts.size() != 2:
			continue
		var entry_stat: String = parts[1]
		if stat != "" and entry_stat != stat:
			continue
		var m: Dictionary = _mods[key]
		entries.append({"source": parts[0], "stat": entry_stat, "flat": float(m.get("flat", 0.0)), "mult": float(m.get("mult", 1.0))})
	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ka: String = a["source"] + "|" + a["stat"]
		var kb: String = b["source"] + "|" + b["stat"]
		return ka < kb)
	return entries
