extends "res://tests/support/test_case.gd"
## 调数值（Tuning）：可调目录能展开、每一类数值都能按路径读写、改动表的保存 / 读取 / 恢复默认。
## 这里的改动都写进内存里的数据，所以每个测试结束后重读一遍底表还原。
## 末尾两个测试还核对 docs/调数值手册.md 里的数字：改了可调目录忘了同步手册，测试会失败并写出两边的数字。

const TEST_FILE := "user://test_tuning_paths.json"
const BLIZZARD := "skills.skills.blizzard.levels[0].wave_damage"
const FOOTMAN_HP := "wc3_units_buildings.units.hu_footman.hp"

var _tuning
var _registry


func setup() -> void:
	World.reset()
	tree.paused = false
	_tuning = tree.root.get_node("Tuning")
	_registry = tree.root.get_node("DataRegistry")
	_tuning.file_path = TEST_FILE
	if FileAccess.file_exists(TEST_FILE):
		DirAccess.remove_absolute(TEST_FILE)


func teardown() -> void:
	super.teardown()
	_tuning.forget_saved()
	_tuning.file_path = Tuning.FILE_PATH
	# 改过的都是 DataRegistry 里正在用的对象，重读底表才是干净的
	_registry.reload_all()
	if FileAccess.file_exists(TEST_FILE):
		DirAccess.remove_absolute(TEST_FILE)


func test_catalog_expands_and_every_path_resolves() -> void:
	var entries: Array = _tuning.entries()
	var groups: Array = _tuning.state()["groups"]
	print("    可调目录展开成 %d 项，分 %d 组" % [entries.size(), groups.size()])
	ok(entries.size() > 400, "展开出来的数值够多（实际 %d）" % entries.size())
	eq(groups.map(func(g: Dictionary) -> String: return String(g["key"])),
		["hero", "skills", "cards", "units", "camps", "blueprints", "techs", "equipment", "levels", "rules", "wallet", "meta", "damage"], "十三个分组，顺序和目录一致")
	var seen := {}
	var numbers := 0
	for entry in entries:
		var path: String = entry["path"]
		ok(not seen.has(path), "路径不重复：%s" % path)
		seen[path] = true
		ok(_tuning.has_path(path), "登记过：%s" % path)
		ok(_tuning.default_value(path) is float or _tuning.default_value(path) is int, "底表里是数字：%s" % path)
		ok(entry["name"] != "" and entry["section"] != "" and String(entry["group_name"]) != "", "有名字、小节和分组：%s" % path)
		if entry.get("effect", "") == "restart":
			numbers += 1
	ok(numbers > 10, "标了“重开本局生效”的有一些（实际 %d）" % numbers)
	# 几种写法的代表都要在
	for path in [
		"heroes.heroes.hu_archmage.base_hp", "heroes.rules.hp_per_str", "heroes.rules.skill_min_hero_level[2]",
		"skills.skills.storm_bolt.levels[2].stun", "skills.autocast.heal.amount", "skills.summons.hu_water_elemental.hp",
		"wc3_units_buildings.units.or_grunt.hp", "wc3_units_buildings.buildings.hu_town_hall.gold",
		"wc3_units_buildings.buildings.or_watch_tower.tower_range_px", "pve_structures.buildings.or_v2_forward_post.hp",
		"camps.creeps.nt_ogre_lord.hp", "ally_blueprints.units.ally_kobold.hp",
		"camps.camps.camp_normal_heavy.xp", "camps.camps.camp_normal_heavy.elite_action.damage",
		"ally_blueprints.building_common.hp", "ally_blueprints.blueprints.kobold_barracks.effect.interval_seconds",
		"levels.levels.boss.sides.enemy.start_gold", "levels.levels.boss.sides.enemy.ai.target_workers",
		"levels.levels.boss.sides.enemy.ai.reserve_food",
		"levels.levels.standard.sides.ally.army.first_attack_after", "levels.levels.tutorial.reward.merit_win",
		"levels.levels.tutorial.enemy_layout.waves[id=w_1600].launch_at",
		"levels.levels.standard.enemy_layout.waves[id=w_1000].launch_at",
		"levels.levels.tutorial.enemy_layout.waves[id=w_1600].variants[0].units[or_shaman].count",
		"levels.levels.tutorial.enemy_layout.garrisons[structure_id=mid_post].refill_seconds",
		"constants.economy.gold_per_trip", "constants.upgrades.attack.levels[1].damage_bonus",
		"constants.unit.acquire_range_px", "constants.ai.target_workers", "constants.ai.reserve_food", "constants.ai.army.retreat_ratio",
		"constants.sustain.hero_cooldown", "constants.hero.xp_table[9]", "constants.hero.xp_bounty_by_level[8]",
		"meta.heroes[hu_mountain_king].cost", "meta.talents[might].costs[2]", "meta.talents[resilience].effect.respawn",
		"meta.items[ring].hp", "meta.items[amulet].stats[0]", "meta.equip_slots", "damage_table.table.spell.hero",
		"equipment.items[ring].hp", "equipment.items[summon_amulet].skill_mods.water_elemental.summon_hp_mult",
		"equipment.drop_chance_by_type.mine", "equipment.drop_weights.heavy.school",
		"skill_upgrades.cards.blizzard_widen.mods.blizzard.radius_mult", "skill_upgrades.odds[4].gold",
		"skill_upgrades.cards.blizzard_delegate.mods.blizzard.delegate_radius",
		"skill_upgrades.cards.water_empower.mods.water_elemental.haste_aura.radius",
		"skill_upgrades.cards.bolt_chain.mods.storm_bolt.bounce_radius",
	]:
		ok(_tuning.has_path(path), "目录里有：%s" % path)
	# 英雄的血量、护甲在单位表里只是摆设（实际由三围算出来），不该拿给人调
	ok(not _tuning.has_path("wc3_units_buildings.units.hu_archmage.hp"), "英雄的单位表血量没登记")
	ok(not _tuning.has_path("constants.economy.start_gold"), "没人读的 constants.economy.start_gold 没登记")
	ok(not _tuning.has_path("constants.unit.stuck_seconds"), "没人读的 constants.unit.stuck_seconds 没登记（卡住判断用的是代码里的常量）")
	ok(not _tuning.has_path("wc3_units_buildings.buildings.hu_farm.tower_damage_min"), "不是塔的建筑没有塔的数值")
	eq(_tuning.state()["stale"], [], "默认没有“底表已变”的提醒")


## 生效时机可以写在分组、小节、条目任何一级，条目 > 小节 > 分组。
## 写在小节上的曾经被漏掉：教学关的波次被页面说成“立刻生效”，其实要重开本局
func test_effect_is_inherited_from_section() -> void:
	var effects := {}
	for entry in _tuning.entries():
		effects[entry["path"]] = String(entry["effect"])
	for path in [
		"levels.levels.tutorial.enemy_layout.waves[id=w_1600].launch_at",
		"levels.levels.tutorial.enemy_layout.waves[id=w_1600].variants[0].units[or_shaman].count",
		"levels.levels.tutorial.enemy_layout.wave_rules.warn_seconds",
		"levels.levels.tutorial.enemy_layout.garrisons[structure_id=mid_post].refill_seconds",
	]:
		eq(effects.get(path), "restart", "小节上标了重开本局生效：%s" % path)
	for path in effects:
		if String(path).begins_with("levels.levels.tutorial.enemy_layout."):
			eq(effects[path], "restart", "教学关的敌军摆法整节都是重开本局：%s" % path)
	# 条目自己写的比小节优先；小节和条目都没写的，沿用分组的
	eq(effects.get("levels.levels.boss.sides.ally.start_gold"), "restart", "条目上标了重开本局")
	eq(effects.get("levels.levels.boss.sides.enemy.ai.target_workers"), "live", "同一节里没标的条目沿用分组")
	eq(effects.get("levels.levels.tutorial.reward.merit_win"), "live", "小节没标就是分组的")
	eq(effects.get("camps.camps.camp_normal_heavy.xp"), "live", "营地小节里没标的条目沿用分组")
	eq(effects.get("camps.camps.camp_normal_heavy.radius"), "restart", "营地半径开局就定了：条目自己标了重开本局")
	eq(effects.get("camps.camps.camp_normal_heavy.elite_action.damage"), "restart", "通配展开出来的每一项跟着条目走")
	# 开局时一次性算进去的：天赋和装备的效果、开局技能点、人口。对局中间改了场上的不会变
	for path in [
		"meta.talents[might].effect.stats", "meta.talents[logistics].effect.income", "meta.talents[resilience].effect.respawn",
		"meta.items[ring].hp", "meta.items[amulet].stats[0]", "heroes.rules.start_skill_points",
		"wc3_units_buildings.units.hu_footman.food", "wc3_units_buildings.buildings.hu_farm.provides_food",
	]:
		eq(effects.get(path), "restart", "开局时定下的要重开本局：%s" % path)
	# 价格、解锁价是养成画面里用到时才读的
	eq(effects.get("meta.items[amulet].cost"), "live", "装备价格在养成画面里马上生效")
	eq(effects.get("meta.talents[might].costs[1]"), "live", "天赋价格马上生效")
	eq(effects.get("meta.heroes[hu_archmage].cost"), "live", "英雄解锁价格马上生效")
	# 完工时一次性加上的三选一效果靠 refresh_from_data 重加，仍然是立刻生效
	eq(effects.get("ally_blueprints.blueprints.armory.effect.attack_flat"), "live", "三选一建筑的效果")
	eq(effects.get("constants.upgrades.attack.levels[0].damage_bonus"), "live", "攻防升级的加成重算时会重读")


func test_split_and_join_path() -> void:
	var segs := Tuning.split_path("skills.skills.blizzard.levels[0].wave_damage")
	eq(Array(segs), ["skills", "skills", "blizzard", "levels", "#0", "wave_damage"], "拆段：下标")
	eq(Tuning.join_path(segs), "skills.skills.blizzard.levels[0].wave_damage", "拼回去")
	segs = Tuning.split_path("meta.talents[might].costs[1]")
	eq(Array(segs), ["meta", "talents", "#might", "costs", "#1"], "拆段：按 key 找")
	segs = Tuning.split_path("levels.levels.tutorial.enemy_layout.waves[id=mid_03].units[].count")
	eq(Array(segs), ["levels", "levels", "tutorial", "enemy_layout", "waves", "#id=mid_03", "units", "#", "count"], "拆段：按字段找、通配")
	eq(Tuning.join_path(segs), "levels.levels.tutorial.enemy_layout.waves[id=mid_03].units[].count", "拼回去")
	eq(Array(Tuning.split_path("camps.camps.camp_normal_heavy.elite_action.*")), ["camps", "camps", "camp_normal_heavy", "elite_action", "*"], "拆段：字典通配")
	eq(Array(Tuning.split_path("meta.equip_slots")), ["meta", "equip_slots"], "拆段：没有方括号")


func test_set_writes_live_data_of_each_kind() -> void:
	var cases := [
		["skills.skills.blizzard.levels[0].wave_damage", 123.0, func() -> float: return float(DataRegistry.get_skill("blizzard").params(1).get("wave_damage"))],
		["skills.skills.blizzard.range_px", 800.0, func() -> float: return DataRegistry.get_skill("blizzard").range_px],
		["skills.autocast.heal.amount", 99.0, func() -> float: return float(DataRegistry.autocast["heal"]["amount"])],
		["skills.summons.hu_water_elemental.hp", 500.0, func() -> float: return float(DataRegistry.get_unit("hu_water_elemental").hp)],
		["wc3_units_buildings.units.hu_footman.hp", 555.0, func() -> float: return float(DataRegistry.get_unit("hu_footman").hp)],
		["camps.creeps.nt_gnoll.hp", 333.0, func() -> float: return float(DataRegistry.get_unit("nt_gnoll").hp)],
		["ally_blueprints.units.ally_kobold.hp", 250.0, func() -> float: return float(DataRegistry.get_unit("ally_kobold").hp)],
		["wc3_units_buildings.buildings.hu_town_hall.hp", 2222.0, func() -> float: return float(DataRegistry.get_building("hu_town_hall").hp)],
		["wc3_units_buildings.buildings.hu_guard_tower.tower_damage_min", 30.0, func() -> float: return DataRegistry.get_building("hu_guard_tower").tower_damage_min],
		["pve_structures.buildings.or_v2_forward_post.hp", 1000.0, func() -> float: return float(DataRegistry.get_building("or_v2_forward_post").hp)],
		["heroes.heroes.hu_archmage.base_hp", 300.0, func() -> float: return DataRegistry.heroes["hu_archmage"].base_hp],
		["heroes.rules.hp_per_str", 30.0, func() -> float: return float(DataRegistry.hero_rules["hp_per_str"])],
		["camps.camps.camp_normal_heavy.xp", 777.0, func() -> float: return float(DataRegistry.camps["camp_normal_heavy"]["xp"])],
		["camps.camps.camp_normal_heavy.xp", 450.0, func() -> float: return float(DataRegistry.camps["camp_normal_heavy"]["xp"])],
		["ally_blueprints.blueprints.armory.effect.attack_flat", 9.0, func() -> float: return float(DataRegistry.blueprints["armory"]["effect"]["attack_flat"])],
		["levels.levels.boss.sides.enemy.start_gold", 1234.0, func() -> float: return float(DataRegistry.levels["boss"]["sides"]["enemy"]["start_gold"])],
		["levels.levels.tutorial.enemy_layout.waves[id=w_0530].launch_at", 333.0, func() -> float: return float(DataRegistry.levels["tutorial"]["enemy_layout"]["waves"][1]["launch_at"])],
		["meta.talents[might].costs[0]", 55.0, func() -> float: return float(DataRegistry.talents["might"]["costs"][0])],
		["meta.items[ring].hp", 250.0, func() -> float: return float(DataRegistry.items["ring"]["hp"])],
		["meta.heroes[hu_mountain_king].cost", 400.0, func() -> float: return float(DataRegistry.meta_heroes["hu_mountain_king"]["cost"])],
		["meta.equip_slots", 3.0, func() -> float: return float(DataRegistry.meta["equip_slots"])],
		["equipment.items[ring].hp", 300.0, func() -> float: return float(DataRegistry.equipment["ring"]["hp"])],
		["equipment.drop_weights.heavy.school", 0.5, func() -> float: return float(DataRegistry.equipment_rules["drop_weights"]["heavy"]["school"])],
		["constants.economy.gold_per_trip", 77.0, func() -> float: return float(DataRegistry.constants["economy"]["gold_per_trip"])],
		["constants.ai.army.attack_size", 20.0, func() -> float: return float(DataRegistry.constants["ai"]["army"]["attack_size"])],
		["constants.hero.xp_table[3]", 9999.0, func() -> float: return float(DataRegistry.const_value("hero.xp_table", [])[3])],
		["constants.sustain.hero_cooldown", 5.0, func() -> float: return float(DataRegistry.const_value("sustain.hero_cooldown", 0.0))],
	]
	for item in cases:
		var path: String = item[0]
		var result: Dictionary = _tuning.set_value(path, item[1], false)
		ok(bool(result.get("ok", false)), "改 %s：%s" % [path, result.get("error", "")])
		near(float((item[2] as Callable).call()), float(item[1]), 0.0001, "游戏正在用的那份跟着变了：%s" % path)
		near(float(_tuning.current_value(path)), float(item[1]), 0.0001, "页面读到的当前值：%s" % path)
		ok(_tuning.is_changed(path), "算作改过：%s" % path)
	# 原来是整数的字段保持整数（UnitStats.hp 是 int）
	eq(typeof(DataRegistry.get_unit("hu_footman").hp), TYPE_INT, "单位血量还是整数")
	eq(typeof(DataRegistry.get_building("hu_town_hall").hp), TYPE_INT, "建筑血量还是整数")
	# 天赋表和整份 meta 指的是同一份字典
	near(float(DataRegistry.meta["talents"][0]["costs"][0]), 55.0, 0.0001, "meta.json 整份里的也变了")
	# 三选一的共用属性落到每一种三选一建筑上
	ok(bool(_tuning.set_value("ally_blueprints.building_common.hp", 800.0, false)["ok"]), "改三选一共用血量")
	for id in DataRegistry.blueprints:
		var key := String(DataRegistry.blueprints[id]["building_key"])
		eq(DataRegistry.get_building(key).hp, 800, "%s 的血量跟着变" % key)
	# 默认值不受影响
	eq(_tuning.default_value(BLIZZARD), 40.0, "底表里的暴风雪每波伤害还是 40")
	eq(_tuning.default_value(FOOTMAN_HP), 420.0, "底表里的步兵血量还是 420")
	ok(not _tuning.is_changed("skills.skills.storm_bolt.levels[0].damage"), "没动的数值不算改过")


func test_damage_table_change_takes_effect() -> void:
	near(DamageTable.multiplier("spell", "hero"), 0.7, 0.0001, "法术对英雄默认 70%")
	_tuning.set_value("damage_table.table.spell.hero", 50.0, false)
	near(DamageTable.multiplier("spell", "hero"), 0.5, 0.0001, "改完立刻是 50%")


func test_set_back_to_default_is_not_a_change() -> void:
	_tuning.set_value(BLIZZARD, 80.0, false)
	ok(_tuning.is_changed(BLIZZARD), "改成 80 算改过")
	_tuning.set_value(BLIZZARD, 40.0, false)
	ok(not _tuning.is_changed(BLIZZARD), "改回 40 就不算改过")
	eq(_tuning.unsaved_count(), 0, "没有待保存的改动")


func test_validation_rejects_bad_input() -> void:
	eq(_tuning.set_value("skills.skills.nosuch.levels[0].mana", 1.0, false)["ok"], false, "目录里没有的路径被拒")
	eq(_tuning.set_value("data/nothing.json.hp", 1.0, false)["ok"], false, "不存在的文件被拒")
	eq(_tuning.set_value(BLIZZARD, "abc", false)["ok"], false, "不是数字被拒")
	eq(_tuning.set_value(BLIZZARD, null, false)["ok"], false, "空值被拒")
	eq(_tuning.set_value(BLIZZARD, NAN, false)["ok"], false, "NaN 被拒")
	eq(_tuning.set_value("wc3_units_buildings.units.hu_footman.hp", 0.0, false)["ok"], false, "低于下限被拒（血量最少 1）")
	eq(_tuning.set_value("damage_table.table.spell.hero", 1.5, false)["ok"], true, "克制表没有上限")
	eq(_tuning.set_value("constants.hero.max_level", 21.0, false)["ok"], false, "高于上限被拒（最高 20 级）")
	eq(_tuning.set_value("constants.hero.max_level", 12.0, false)["ok"], true, "最高等级设成 12 能通过（上限现在是 20）")
	eq(_tuning.set_value("wc3_units_buildings.units.hu_footman.hp", 500.6, false)["ok"], true, "整数项接受小数输入")
	eq(DataRegistry.get_unit("hu_footman").hp, 501, "整数项四舍五入")
	eq(_tuning.set_value("meta.equip_slots", 2.0, false)["ok"], true, "装备格可以改成 2")
	eq(_tuning.default_value(BLIZZARD), 40.0, "被拒的修改没有碰到底表")
	eq(_tuning.unsaved_count(), 3, "成功的里面只有三项真的变了（装备格本来就是 2，不算）")


func test_reset_restores_defaults() -> void:
	_tuning.set_value(BLIZZARD, 80.0, false)
	_tuning.set_value(FOOTMAN_HP, 500.0, false)
	_tuning.reset_value(BLIZZARD)
	eq(DataRegistry.get_skill("blizzard").params(1).get("wave_damage"), 40.0, "单项恢复：暴风雪回到 40")
	eq(DataRegistry.get_unit("hu_footman").hp, 500, "单项恢复不影响别的")
	eq(_tuning.changed_paths(), [FOOTMAN_HP], "只剩步兵血量是改过的")
	_tuning.reset_all()
	eq(DataRegistry.get_unit("hu_footman").hp, 420, "全部恢复：步兵回到 420")
	eq(_tuning.changed_paths(), [], "没有改过的了")


func test_save_then_load_round_trip() -> void:
	_tuning.set_value(BLIZZARD, 123.0)
	_tuning.set_value(FOOTMAN_HP, 55.0)
	ok(_tuning.save(), "保存成功")
	ok(FileAccess.file_exists(TEST_FILE), "改动表写出来了")
	var json := JSON.new()
	eq(json.parse(FileAccess.get_file_as_string(TEST_FILE)), OK, "改动表是合法 JSON")
	var values: Dictionary = json.data["values"]
	eq(values.size(), 2, "两项改动")
	eq(float(values[BLIZZARD]["value"]), 123.0, "记下新值")
	eq(float(values[BLIZZARD]["base"]), 40.0, "记下保存当时的底表值")
	eq(float(values[FOOTMAN_HP]["value"]), 55.0, "整数项也按数字记")
	eq(_tuning.unsaved_count(), 0, "保存后没有待保存的改动")
	ok(not bool(_tuning.state()["needs_save"]), "保存后内存和文件一致")
	# 改回默认再保存：这一项从改动表里去掉
	_tuning.set_value(BLIZZARD, 40.0)
	ok(bool(_tuning.state()["needs_save"]), "改回默认之后又要保存了")
	ok(_tuning.save(), "再保存一次")
	json = JSON.new()
	json.parse(FileAccess.get_file_as_string(TEST_FILE))
	values = json.data["values"]
	eq(values.size(), 1, "改回默认的那项不在改动表里了")
	eq(float(values[FOOTMAN_HP]["value"]), 55.0, "另一项还在")
	# 恢复默认后，按改动表重新加载能回到保存时的状态
	_tuning.reset_all()
	eq(DataRegistry.get_unit("hu_footman").hp, 420, "恢复默认")
	_tuning.load_saved()
	eq(_tuning.changed_paths(), [FOOTMAN_HP], "改动表里只有步兵血量")
	_tuning.apply_saved_overrides()
	eq(DataRegistry.get_unit("hu_footman").hp, 55, "重新加载后叠上去")
	ok(not bool(_tuning.state()["needs_save"]), "刚读出来的改动表和文件一致")
	# 恢复全部默认之后还得能再保存一次，否则下次启动旧的改动又回来
	_tuning.reset_all()
	ok(bool(_tuning.state()["needs_save"]), "恢复默认之后要保存")
	ok(_tuning.save(), "把恢复默认写进文件")
	json = JSON.new()
	json.parse(FileAccess.get_file_as_string(TEST_FILE))
	eq((json.data["values"] as Dictionary).size(), 0, "文件里的改动清空了")
	ok(not bool(_tuning.state()["needs_save"]), "写完就一致了")
	eq(FileAccess.get_file_as_string(TEST_FILE), "{\n\t\"_note\": \"%s\",\n\t\"values\": {}\n}\n" % Tuning.TUNING_NOTE, "空的改动表写得整齐")


func test_saved_overrides_apply_on_load_and_report_stale() -> void:
	var text := JSON.stringify({"values": {
		BLIZZARD: {"value": 99.0, "base": 41.0},
		FOOTMAN_HP: {"value": 600.0, "base": 420.0},
		"skills.skills.nosuch.mana": {"value": 1.0, "base": 0.0},
	}})
	var file := FileAccess.open(TEST_FILE, FileAccess.WRITE)
	file.store_string(text)
	file.close()
	_tuning.load_saved()
	eq(_tuning.overrides.size(), 2, "目录里没有的路径被忽略")
	eq(_tuning.stale_paths, [BLIZZARD], "保存之后底表变过的会被标出来")
	_tuning.apply_saved_overrides()
	eq(DataRegistry.get_skill("blizzard").params(1).get("wave_damage"), 99.0, "标出来的仍然生效")
	eq(DataRegistry.get_unit("hu_footman").hp, 600, "没标出来的照常生效")
	# 文件坏了就当没有改动，不报错
	file = FileAccess.open(TEST_FILE, FileAccess.WRITE)
	file.store_string("{ 坏掉的 json")
	file.close()
	_tuning.load_saved()
	eq(_tuning.overrides.size(), 0, "坏文件当作空的")
	# 文件不存在也一样
	DirAccess.remove_absolute(TEST_FILE)
	_tuning.load_saved()
	eq(_tuning.overrides.size(), 0, "缺文件当作空的")


func test_repo_tuning_file_only_has_catalog_paths() -> void:
	eq(DataRegistry.load_errors.size(), 0, "数据文件都能读")
	if not FileAccess.file_exists(Tuning.FILE_PATH):
		return
	_tuning.file_path = Tuning.FILE_PATH
	_tuning.load_saved()
	for path in _tuning.overrides:
		ok(_tuning.has_path(path), "仓库里的改动表每一项都在可调目录里：%s" % path)
	eq(_tuning.stale_paths, [], "仓库里的改动表没有过期项")
	eq(_tuning.changed_paths().size(), _tuning.overrides.size(), "改动表里的项数对得上")


func test_change_emits_signal() -> void:
	var seen: Array = []
	listen(EventBus.tuning_changed, func(path: String) -> void:
		seen.append(path))
	_tuning.set_value(BLIZZARD, 80.0)
	eq(seen, [BLIZZARD], "改一个数值发一次信号，带着路径")
	_tuning.reset_value(BLIZZARD)
	eq(seen, [BLIZZARD, BLIZZARD], "恢复默认也发")
	seen.clear()
	_tuning.reset_value(BLIZZARD)
	eq(seen, [], "本来就没改过的不发")


func test_hero_preview_follows_tuning() -> void:
	var preview: Array = _tuning.state()["hero_preview"]
	eq(preview.size(), 2, "两个英雄")
	near(float(preview[0]["lv1_hp"]), 450.0, 0.001, "大法师 1 级血量 = 50 + 16 × 25")
	near(float(preview[0]["max_hp"]), 1495.0, 0.001, "大法师 20 级血量 = 50 + (16 + 2.2 × 19) × 25")
	near(float(preview[1]["lv1_hp"]), 700.0, 0.001, "山丘之王 1 级血量 = 75 + 25 × 25")
	_tuning.set_value("heroes.rules.hp_per_str", 30.0, false)
	near(float(_tuning.state()["hero_preview"][0]["lv1_hp"]), 530.0, 0.001, "每点力量 30 血之后跟着变")


## 手册 docs/调数值手册.md 里的数字和程序里实际展开出来的对一遍：开头“现在的数据”那一行，加“能调什么”表。
## 全对得上返回空数组；对不上的返回问题说明，每条都写着手册里写的和实际的各是多少。
func _manual_number_problems(text: String) -> Array:
	var problems: Array = []
	var entries: Array = _tuning.entries()
	var groups: Array = _tuning.groups()
	var restart := 0
	for entry in entries:
		if entry.get("effect", "") == "restart":
			restart += 1
	var actual := [entries.size(), groups.size(), entries.size() - restart, restart]
	# 第一处：开头“现在的数据”那一行里的四个数字
	var regex := RegEx.new()
	regex.compile("能调 \\*\\*(\\d+)\\*\\* 项，分 \\*\\*(\\d+)\\*\\* 组；其中 \\*\\*(\\d+)\\*\\* 项立刻生效，\\*\\*(\\d+)\\*\\* 项要重开本局")
	var found := regex.search(text)
	var written: Array = []
	if found != null:
		for i in 4:
			written.append(int(found.get_string(i + 1)))
	if found == null or written.size() != 4:
		problems.append("手册里找不到“现在的数据”那一行（“能调 **N** 项，分 **N** 组；其中 **N** 项立刻生效，**N** 项要重开本局”的格式）")
	else:
		if int(written[0]) != int(actual[0]):
			problems.append("手册开头写能调 %d 项，实际是 %d 项" % [int(written[0]), int(actual[0])])
		if int(written[1]) != int(actual[1]):
			problems.append("手册开头写分 %d 组，实际是 %d 组" % [int(written[1]), int(actual[1])])
		if int(written[2]) != int(actual[2]):
			problems.append("手册开头写 %d 项立刻生效，实际是 %d 项" % [int(written[2]), int(actual[2])])
		if int(written[3]) != int(actual[3]):
			problems.append("手册开头写 %d 项要重开本局，实际是 %d 项" % [int(written[3]), int(actual[3])])
	# 第二处：“能调什么”表：数据行的行数、每行的分组名和项数
	var lines: PackedStringArray = []
	for raw_line in text.split("\n"):
		lines.append(raw_line.strip_edges())
	var header := "| 分组 | 能调什么 | 要重开本局的 | 项数 |"
	var header_index := -1
	for i in lines.size():
		if lines[i] == header:
			header_index = i
			break
	if header_index < 0:
		problems.append("手册里找不到“能调什么”表（表头 | 分组 | 能调什么 | 要重开本局的 | 项数 |）")
	else:
		var rows: Array = []
		var row_index := header_index + 2
		while row_index < lines.size() and lines[row_index].begins_with("|"):
			rows.append(lines[row_index])
			row_index += 1
		if rows.size() != groups.size():
			problems.append("“能调什么”表有 %d 行数据，实际分 %d 组" % [rows.size(), groups.size()])
		for g in groups.size():
			if g >= rows.size():
				break
			var cells: PackedStringArray = String(rows[g]).split("|")
			if cells.size() < 3:
				problems.append("“能调什么”表第 %d 行：按 | 切出来的格子不够，格式不对（%s）" % [g + 1, rows[g]])
				continue
			var written_name := cells[1].strip_edges()
			var written_count := cells[cells.size() - 2].strip_edges()
			if written_name != String(groups[g]["name"]):
				problems.append("“能调什么”表第 %d 行：写的分组是“%s”，实际是“%s”" % [g + 1, written_name, groups[g]["name"]])
			if written_count != str(groups[g]["count"]):
				problems.append("“能调什么”表第 %d 行：写的项数是 %s，实际是 %d" % [g + 1, written_count, groups[g]["count"]])
	return problems


## 手册里的数字过期了要能查出来：核对结果必须是空数组
func test_manual_numbers_are_current() -> void:
	var manual_path := "res://docs/调数值手册.md"
	if not FileAccess.file_exists(manual_path):
		fail("找不到手册 %s，没法核对手册里的数字" % manual_path)
		return
	var problems: Array = _manual_number_problems(FileAccess.get_file_as_string(manual_path))
	for problem in problems:
		print("    手册数字过期：%s" % problem)
	if not problems.is_empty():
		problems.append("改了 data/tuning_catalog.json 就要同步改 docs/调数值手册.md（AGENTS.md 硬规矩 11）")
	eq(problems, [], "手册里的数字和程序里的实际数字一致")


## 证明上面的检查真的能发现过期：把手册改坏几种，每一种都得查出问题来
func test_manual_number_check_detects_stale_numbers() -> void:
	var manual_path := "res://docs/调数值手册.md"
	if not FileAccess.file_exists(manual_path):
		fail("找不到手册 %s，改坏的副本做不出来" % manual_path)
		return
	# 下面拿整行做“完全相等”的比较：git 检出时换行符可能是 CRLF（本机 core.autocrlf=true，重新克隆或新建 worktree 都是这样），
	# 行尾多一个 \r 就对不上。先统一成 LF，换行符是什么样的都能查
	var text := FileAccess.get_file_as_string(manual_path).replace("\r\n", "\n")
	eq(_manual_number_problems(text), [], "没改坏的原文查不出问题")
	# 开头那一行：取到四个数字才做得出改坏开头的副本
	var regex := RegEx.new()
	regex.compile("能调 \\*\\*(\\d+)\\*\\* 项，分 \\*\\*(\\d+)\\*\\* 组；其中 \\*\\*(\\d+)\\*\\* 项立刻生效，\\*\\*(\\d+)\\*\\* 项要重开本局")
	var found := regex.search(text)
	if found == null:
		fail("手册里找不到“现在的数据”那一行，改坏开头的副本做不出来")
		return
	var numbers: Array = []
	for i in 4:
		numbers.append(int(found.get_string(i + 1)))
	# 表里第一行数据：取到才做得出改坏表的副本
	var lines := text.split("\n")
	var header_index := -1
	for i in lines.size():
		if lines[i] == "| 分组 | 能调什么 | 要重开本局的 | 项数 |":
			header_index = i
			break
	if header_index < 0 or header_index + 2 >= lines.size() or not lines[header_index + 2].begins_with("|"):
		fail("手册里找不到“能调什么”表的数据行，改坏表的副本做不出来")
		return
	var first_row := lines[header_index + 2]
	var cells := first_row.split("|")
	if cells.size() < 6:
		fail("“能调什么”表第一行格子不够，改坏表的副本做不出来（%s）" % first_row)
		return
	var name_cell := cells[1].strip_edges()
	var count_cell := cells[cells.size() - 2].strip_edges()
	var stale_cases := [
		["总项数加 1", text.replace("能调 **%d** 项" % numbers[0], "能调 **%d** 项" % (int(numbers[0]) + 1))],
		["要重开本局的项数加 1", text.replace("**%d** 项要重开本局" % numbers[3], "**%d** 项要重开本局" % (int(numbers[3]) + 1))],
		["第一个分组的项数加 1", text.replace(first_row, first_row.replace("| %s |" % count_cell, "| %s |" % str(int(count_cell) + 1)))],
		["删掉表里第一行的分组", text.replace(first_row + "\n", "")],
		["第一个分组的名字改掉一个字", text.replace(first_row, first_row.replace("| %s |" % name_cell, "| %s |" % ("X" + name_cell.substr(1))))],
	]
	for case in stale_cases:
		var problems: Array = _manual_number_problems(case[1])
		ok(not problems.is_empty(), "改坏了能查出来（%s）" % case[0])
