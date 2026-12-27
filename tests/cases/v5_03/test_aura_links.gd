extends "res://tests/support/test_case.gd"
## V5-03：辉煌光环名下的两张联动卡。
##   紫罗兰之门（光环里的队友放法术时，身边冒一个小水元素）、法术回响（光环里的队友放完法术，免费再放一次）。
##   都在 2400×1600 的空图上做：真英雄、真的技能卡系统、假关卡（照 v5_02 的办法）。
##   英雄在 (500, 800)，牧师站在它东边 300 处（在光环里，半径 420；小水元素因此离英雄 300 左右，超过了
##   召唤物跟着英雄走的 200），靶子在牧师东边 100 处，打掉 300 血等牧师加。
##   治疗是 20 蓝、加 60、冷却 1 秒、每 0.5 秒找一次目标。
##   挪英雄、挪靶子都用 teleport_to()（直接改 global_position 的话它们会往原来的站岗点蹭）。

const SkillUpgradesScript := preload("res://scripts/systems/skill_upgrades.gd")
const EffectScript := preload("res://scripts/fx/effect.gd")

const MAP := Rect2(0, 0, 2400, 1600)
const TEST_SAVE := "user://test_v5_03_aura_links_save.json"
const BLIZZARD := 0                 # 大法师的技能序号：Q 暴风雪、W 召唤水元素、E 辉煌光环
const WATER := 1
const AURA := 2
const HERO_POS := Vector2(500, 800)
const PRIEST_POS := Vector2(800, 800)
const PATIENT_POS := Vector2(900, 800)
const GATE_SCALE := "skill_upgrades.cards.aura_gate.mods.brilliance_aura.ally_cast_summon.scale"
const GATE_SECONDS := "skill_upgrades.cards.aura_gate.mods.brilliance_aura.ally_cast_summon.seconds"
const GATE_COOLDOWN := "skill_upgrades.cards.aura_gate.mods.brilliance_aura.ally_cast_summon.cooldown"
const ECHO_COOLDOWN := "skill_upgrades.cards.aura_echo.mods.brilliance_aura.ally_cast_echo.cooldown"

var ally: PlayerState
var enemy: PlayerState
var _tuning
var _registry
var _save_path: String
var _card_nodes: Array = []        # 本测试建的技能卡系统和假 game，teardown 释放
var _casts: Array = []             # World.unit_spell_cast 发出来的 [单位, 法术 key]


## 技能卡系统把效果登记在 game.hero 上；不开整关时用一个只带 hero 的假 game
class FakeGame extends Node:
	var hero = null
	var talents: Array = []

	func has_talent(key: String) -> bool:
		return talents.has(key)


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 63
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	_tuning = tree.root.get_node("Tuning")
	_registry = tree.root.get_node("DataRegistry")
	_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()
	_casts = []
	World.unit_spell_cast.connect(_on_spell_cast)


func teardown() -> void:
	super.teardown()
	if World.unit_spell_cast.is_connected(_on_spell_cast):
		World.unit_spell_cast.disconnect(_on_spell_cast)
	for node in _card_nodes:
		if is_instance_valid(node):
			node.free()
	_card_nodes = []
	# 改过的调参数值恢复默认，再重读一遍底表才是干净的
	_tuning.reset_all()
	_registry.reload_all()
	World.reset()
	SaveData.file_path = _save_path
	SaveData.load_data()


func _on_spell_cast(unit, key) -> void:
	_casts.append([unit, key])


# ---------------------------------------------------------------------------
# 公用的造法
# ---------------------------------------------------------------------------

## 造一个大法师，等它进场，按顺序学几个技能（开局 1 个技能点，要多学就补上）
func _hero(learn: Array):
	var hero = World.spawn_unit("hu_archmage", ally, HERO_POS)
	await frames(2)
	hero.skill_points += maxi(0, learn.size() - 1)
	for index in learn:
		hero.learn_skill(index)
	return hero


## 给英雄配一个技能卡系统（真的 grant 路径），返回它
func _cards(hero):
	var fake := FakeGame.new()
	fake.hero = hero
	var upgrades = SkillUpgradesScript.new()
	upgrades.configure(fake, 63)
	tree.root.add_child(fake)
	tree.root.add_child(upgrades)
	_card_nodes.append(fake)
	_card_nodes.append(upgrades)
	return upgrades


## 一个友军牧师，会自己给受伤的队友加血
func _priest(pos: Vector2 = PRIEST_POS):
	var unit = World.spawn_unit("hu_priest", ally, pos)
	unit.teleport_to(pos)
	await frames(2)
	return unit


## 一个友军步兵当靶子，打掉 damage 点血（420 血）
func _patient(pos: Vector2 = PATIENT_POS, damage: float = 300.0):
	var unit = World.spawn_unit("hu_footman", ally, pos)
	unit.teleport_to(pos)
	await frames(2)
	unit.take_damage(damage, null, "spell", true)
	return unit


func _living(hero) -> Array:
	var result: Array = []
	for s in hero.summons:
		if is_instance_valid(s) and not s.dead:
			result.append(s)
	return result


func _cast_count(unit) -> int:
	var count := 0
	for c in _casts:
		if is_instance_valid(c[0]) and c[0] == unit:
			count += 1
	return count


func _text_count(text: String) -> int:
	var count := 0
	for n in World.unit_root.get_children():
		if n.get_script() == EffectScript and int(n.get("kind")) == EffectScript.Kind.TEXT and String(n.get("text")) == text:
			count += 1
	return count


func _rarity_count(rarity: String) -> int:
	var count := 0
	for key in DataRegistry.skill_upgrades:
		if String(DataRegistry.skill_upgrades[key].get("rarity", "")) == rarity:
			count += 1
	return count


## 改一个卡上的数。假关卡里 main 不会听调数值的变化，调完要自己调一次 refresh_from_data()
func _tune(upgrades, path: String, value: float) -> void:
	var result: Dictionary = _tuning.set_value(path, value, false)
	ok(bool(result.get("ok", false)), "调数值 %s" % path)
	upgrades.refresh_from_data()


## 等到英雄的召唤物变成 count 个（最多等 limit 帧）
func _wait_summons(hero, count: int, limit: int) -> bool:
	return await wait_until(func() -> bool: return _living(hero).size() == count, limit)


## 两个靶子，各打掉 300 血（一共 600 的伤，够牧师加十口）。牧师每口挑伤得最重的那个，不管加在谁身上，
## 两个的血量合计每一口涨 60（回响了涨 120）
func _two_patients():
	var first = await _patient(PATIENT_POS)
	var second = await _patient(PATIENT_POS + Vector2(100, 0))
	return [first, second]


func _total_hp(units: Array) -> float:
	var total := 0.0
	for u in units:
		if is_instance_valid(u) and not u.dead:
			total += u.hp
	return total


## 等 unit 再放 n 次法术，返回每一次之后所有靶子的血量合计各涨了多少（双份是 120，单份是 60）。
## 世界里只能有它一个会加血的单位，不然分不清是谁加的
func _heal_steps(units: Array, unit, n: int) -> Array:
	var steps: Array = []
	var last_total := _total_hp(units)
	var count := _cast_count(unit)
	for i in n:
		if not await wait_until(func() -> bool: return _cast_count(unit) > count, 240):
			return steps
		count = _cast_count(unit)
		var total := _total_hp(units)
		steps.append(total - last_total)
		last_total = total
	return steps


# ---------------------------------------------------------------------------
# 数据和进池
# ---------------------------------------------------------------------------

## 两张卡的 key、名字、档、归属、进池条件和规格第 3 节一样；描述不超过 40 个字；
## 一共 64 张：白 20、蓝 24、金 20（V5-04 的群体传送三张都是金卡）
func test_card_data() -> void:
	var expect := {
		"aura_gate": ["紫罗兰之门", "gold", "water_elemental"],
		"aura_echo": ["法术回响", "gold", ""],
	}
	for key in expect:
		var card: Dictionary = DataRegistry.get_skill_upgrade(key)
		ok(not card.is_empty(), "数据表里有 %s" % key)
		if card.is_empty():
			continue
		eq(String(card.get("name_cn", "")), String(expect[key][0]), "%s 的名字" % key)
		eq(String(card.get("rarity", "")), String(expect[key][1]), "%s 的档" % key)
		eq(String(card.get("skill", "")), "brilliance_aura", "%s 归辉煌光环" % key)
		eq(String(card.get("requires", "")), String(expect[key][2]), "%s 的进池条件" % key)
		var desc := String(card.get("desc", ""))
		ok(not desc.is_empty() and desc.length() <= 40, "%s 的描述不超过 40 个字（现在 %d 个）" % [key, desc.length()])
		var same_name := 0
		for other in DataRegistry.skill_upgrades:
			if String(DataRegistry.skill_upgrades[other].get("name_cn", "")) == String(expect[key][0]):
				same_name += 1
		eq(same_name, 1, "%s 的名字只有它一个用" % key)
	eq(DataRegistry.skill_upgrades.size(), 64, "大法师名下 64 张卡")
	eq(_rarity_count("white"), 20, "白卡 20 张")
	eq(_rarity_count("blue"), 24, "蓝卡 24 张")
	eq(_rarity_count("gold"), 20, "金卡 20 张")
	eq(DataRegistry.load_errors.size(), 0, "底表装载没有错误")


## 只学了辉煌光环：池子里有法术回响，没有紫罗兰之门（要学了召唤水元素）；学了召唤水元素以后进池
func test_requires_gates_pool() -> void:
	var hero = await _hero([AURA])
	var upgrades = _cards(hero)
	var pool: Array = upgrades._available_cards("brilliance_aura")
	ok(pool.has("aura_echo"), "只学了辉煌光环：池子里有法术回响")
	ok(not pool.has("aura_gate"), "只学了辉煌光环：池子里没有紫罗兰之门")
	hero.skill_points += 1
	ok(hero.learn_skill(WATER), "再学召唤水元素")
	pool = upgrades._available_cards("brilliance_aura")
	ok(pool.has("aura_gate"), "学了召唤水元素以后：紫罗兰之门进池")


## 牧师加一次血：World.unit_spell_cast 发出来一次，带着这个牧师和 "heal"
func test_spell_cast_signal() -> void:
	var hero = await _hero([AURA])
	_cards(hero)
	var priest = await _priest()
	await _patient()
	ok(await wait_until(func() -> bool: return _cast_count(priest) >= 1, 120), "牧师放了一次治疗")
	# 事件没发出来：上面那条已经红了，这里不再往下取（不然是越界报错，不是断言失败）
	if _casts.is_empty():
		return
	eq(_casts.size(), 1, "事件发了一次")
	eq(_casts[0][0], priest, "是这个牧师")
	eq(String(_casts[0][1]), "heal", '法术是 "heal"')
	eq(_living(hero).size(), 0, "没拿卡：不冒小水元素")


# ---------------------------------------------------------------------------
# 紫罗兰之门
# ---------------------------------------------------------------------------

## 牧师加血：它身旁冒出一个小水元素——120 血、攻击 5.25、还剩 14 到 15 秒的命、站在冒出来的地方
func test_gate_summons_a_small_elemental_by_the_caster() -> void:
	var hero = await _hero([WATER, AURA])
	var upgrades = _cards(hero)
	ok(upgrades.grant("aura_gate"), "拿到'紫罗兰之门'")
	var priest = await _priest()
	await _patient()
	ok(await _wait_summons(hero, 1, 150), "牧师加血以后多了一个召唤物")
	if _living(hero).is_empty():
		return
	var small = _living(hero)[0]
	eq(String(small.stats.key), "hu_water_elemental", "是水元素")
	ok(small.player == ally, "是友军的")
	near(small.max_hp(), 120.0, 0.01, "400 × 0.3 = 120 血")
	near(small.modifiers.get_value("attack_damage"), 5.25, 0.001, "17.5 × 0.3 = 5.25 攻击")
	var left: float = small.timed_life_until - GameClock.now
	ok(left > 14.0 and left <= 15.0, "活 15 秒（现在还剩 %.1f 秒）" % left)
	ok(small.global_position.distance_to(priest.global_position) <= 90.0, "站在牧师身旁（离它 %.0f 像素）" % small.global_position.distance_to(priest.global_position))
	ok(small.summon_stays, "它不被叫回英雄身边")
	eq(_cast_count(priest), 1, "牧师放了一次")


## 小水元素站在冒出来的地方；对照：普通的水元素放到离英雄 250 的地方，1.5 秒内就被叫回去了
func test_gate_summon_stays_where_it_appeared() -> void:
	var hero = await _hero([WATER, AURA])
	var upgrades = _cards(hero)
	ok(upgrades.grant("aura_gate"), "拿到'紫罗兰之门'")
	var priest = await _priest()
	await _patient()
	ok(await _wait_summons(hero, 1, 150), "冒出了小水元素")
	if _living(hero).is_empty():
		return
	var small = _living(hero)[0]
	var appeared: Vector2 = small.global_position
	await frames(90)
	ok(not small.dead, "1.5 秒以后它还在")
	ok(small.global_position.distance_to(appeared) < 24.0, "它还站在冒出来的地方（挪了 %.1f 像素）" % small.global_position.distance_to(appeared))
	# 对照：英雄自己放出来的水元素，离英雄 250（超过了 200）又没在打人
	hero.skill_runtime(WATER).cooldown_left = 0.0
	hero.mana = hero.max_mana()
	ok(hero.cast_skill(WATER), "放一次召唤水元素")
	await frames(2)
	var normal = _living(hero)[_living(hero).size() - 1]
	ok(not normal.summon_stays, "普通的水元素没有这个标记")
	normal.acquire_range = 0.0
	normal.teleport_to(HERO_POS + Vector2(70, 240))
	await frames(90)
	ok(normal.global_position.distance_to(HERO_POS) < 200.0, "普通的水元素被叫回英雄身边（现在离它 %.0f 像素）" % normal.global_position.distance_to(HERO_POS))
	ok(small.global_position.distance_to(HERO_POS) > 200.0, "小水元素还离英雄 200 以外")


## 每个队友 15 秒最多触发一次：牧师接着加了三口，还是 1 个
func test_gate_once_per_caster() -> void:
	var hero = await _hero([WATER, AURA])
	var upgrades = _cards(hero)
	ok(upgrades.grant("aura_gate"), "拿到'紫罗兰之门'")
	var priest = await _priest()
	await _two_patients()
	ok(await _wait_summons(hero, 1, 150), "第一口冒了一个")
	ok(await wait_until(func() -> bool: return _cast_count(priest) >= 4, 420), "牧师接着又加了三口")
	eq(_living(hero).size(), 1, "15 秒以内还是 1 个")
	eq(_cast_count(priest), 4, "牧师放了四次")


## 把间隔调成 1.8 秒：牧师大约每 1 到 1.5 秒加一口。第一口冒一个；第二口（不到 1.8 秒）不冒；第三口（2 秒以后）又冒一个
func test_gate_cooldown_is_tunable() -> void:
	var hero = await _hero([WATER, AURA])
	var upgrades = _cards(hero)
	ok(upgrades.grant("aura_gate"), "拿到'紫罗兰之门'")
	_tune(upgrades, GATE_COOLDOWN, 1.8)
	var priest = await _priest()
	await _two_patients()
	ok(await _wait_summons(hero, 1, 150), "第一口冒了一个")
	ok(await wait_until(func() -> bool: return _cast_count(priest) >= 2, 240), "第二口")
	eq(_living(hero).size(), 1, "第二口离第一口不到 1.8 秒：不冒")
	ok(await _wait_summons(hero, 2, 240), "第三口（2 秒以后）又冒一个")
	eq(_cast_count(priest), 3, "这时牧师放了三次")


## 小水元素也是水元素：冰冷血脉的回血在它身上；它没了，冰消雪崩在原地放一轮暴风雪
func test_small_elemental_is_a_water_elemental() -> void:
	var hero = await _hero([BLIZZARD, WATER, AURA])
	var upgrades = _cards(hero)
	ok(upgrades.grant("aura_gate"), "拿到'紫罗兰之门'")
	ok(upgrades.grant("water_blood"), "拿到'冰冷血脉'")
	ok(upgrades.grant("water_avalanche"), "拿到'冰消雪崩'")
	var priest = await _priest()
	await _patient()
	ok(await _wait_summons(hero, 1, 150), "冒出了小水元素")
	if _living(hero).is_empty():
		return
	var small = _living(hero)[0]
	ok(small.has_timed_modifier("link_blood", "hp_regen"), "身上有冰冷血脉的回血")
	near(small.modifiers.get_value("hp_regen"), 5.0, 0.001, "每秒回 5 点")
	small.apply_timed_life(0.1)
	ok(await wait_until(func() -> bool: return small.dead, 30), "到时间没了")
	eq(hero.delegated_count(), 1, "原地放了一轮不站着引导的暴风雪")
	eq(_text_count("碎冰"), 1, "冒了“碎冰”")


## 不该触发的三种：牧师站在光环外（520 像素）；敌方萨满在英雄身边放嗜血；英雄倒下以后
func test_gate_needs_aura_and_a_living_hero() -> void:
	var hero = await _hero([WATER, AURA])
	var upgrades = _cards(hero)
	ok(upgrades.grant("aura_gate"), "拿到'紫罗兰之门'")
	ok(upgrades.grant("aura_echo"), "拿到'法术回响'")
	# 光环外：离英雄 520（光环半径 420）
	var outside = await _priest(HERO_POS + Vector2(520, 0))
	await _patient(HERO_POS + Vector2(620, 0))
	ok(await wait_until(func() -> bool: return _cast_count(outside) >= 1, 150), "光环外的牧师放了一次治疗")
	await frames(3)
	eq(_living(hero).size(), 0, "光环外的队友放法术：不冒")
	# 敌方的施法者：萨满给一个步兵加嗜血（步兵关掉每帧逻辑，不会去打人）
	var grunt = World.spawn_unit("or_grunt", enemy, HERO_POS + Vector2(300, -300))
	grunt.teleport_to(HERO_POS + Vector2(300, -300))
	grunt.set_physics_process(false)
	var shaman = World.spawn_unit("or_shaman", enemy, HERO_POS + Vector2(200, -300))
	shaman.teleport_to(HERO_POS + Vector2(200, -300))
	ok(await wait_until(func() -> bool: return _cast_count(shaman) >= 1, 150), "萨满放了一次嗜血")
	await frames(3)
	eq(_living(hero).size(), 0, "敌方放法术：不冒")
	eq(_text_count("回响"), 0, "敌方放法术：不回响")
	# 英雄倒下以后
	hero.die(null)
	ok(hero.dead, "英雄倒下了")
	var priest = await _priest()
	await _patient()
	ok(await wait_until(func() -> bool: return _cast_count(priest) >= 1, 150), "牧师放了一次治疗")
	await frames(3)
	eq(_living(hero).size(), 0, "英雄倒下期间：不冒")
	eq(_text_count("回响"), 0, "英雄倒下期间：不回响")


# ---------------------------------------------------------------------------
# 法术回响
# ---------------------------------------------------------------------------

## 牧师加血：立刻免费再放一次——靶子一口回 120，牧师只花 20 蓝，闪白光、冒“回响”
func test_echo_casts_again_for_free() -> void:
	var hero = await _hero([AURA])
	var upgrades = _cards(hero)
	ok(upgrades.grant("aura_echo"), "拿到'法术回响'")
	var priest = await _priest()
	var patient = await _patient()
	ok(await wait_until(func() -> bool: return patient.hp > 120.0, 150), "牧师加了血")
	near(patient.hp, 240.0, 0.01, "60 + 60 = 240（免费又加了一口）")
	eq(_cast_count(priest), 1, "牧师只“放”了一次")
	ok(priest.mana > 175.0 and priest.mana < 181.0, "只花了 20 蓝（现在 %.1f）" % priest.mana)
	eq(_text_count("回响"), 1, "冒了“回响”")
	ok(priest._attack_flash_time > 0.0, "牧师在闪白光")
	near(priest.link_echo_ready_at - GameClock.now, 15.0, 0.2, "下一次是 15 秒以后")


## 每个队友 15 秒最多一次：第一口双份（120），后面三口都是单份（60），也没有再冒“回响”
func test_echo_once_per_caster() -> void:
	var hero = await _hero([AURA])
	var upgrades = _cards(hero)
	ok(upgrades.grant("aura_echo"), "拿到'法术回响'")
	var priest = await _priest()
	var patients: Array = await _two_patients()
	var steps: Array = await _heal_steps(patients, priest, 4)
	eq(steps.size(), 4, "牧师放了四口")
	var expect: Array = [120.0, 60.0, 60.0, 60.0]
	for i in range(mini(4, steps.size())):
		near(float(steps[i]), float(expect[i]), 0.01, "第 %d 口加了多少血" % (i + 1))
	eq(_text_count("回响"), 0, "最后一口没有冒“回响”（第一口的早过了 0.9 秒）")


## 把间隔调成 1.8 秒：第一口双份，第二口（1 到 1.5 秒以后）单份，第三口（2 秒以后）又是双份
func test_echo_cooldown_is_tunable() -> void:
	var hero = await _hero([AURA])
	var upgrades = _cards(hero)
	ok(upgrades.grant("aura_echo"), "拿到'法术回响'")
	_tune(upgrades, ECHO_COOLDOWN, 1.8)
	var priest = await _priest()
	var patients: Array = await _two_patients()
	var steps: Array = await _heal_steps(patients, priest, 3)
	eq(steps.size(), 3, "牧师放了三口")
	var expect: Array = [120.0, 60.0, 120.0]
	for i in range(mini(3, steps.size())):
		near(float(steps[i]), float(expect[i]), 0.01, "第 %d 口加了多少血" % (i + 1))
	eq(_text_count("回响"), 1, "第三口冒了“回响”")


## 再放的那一下没找到目标（靶子加一口就过了线）：不回响、不消耗这一次
func test_echo_skips_when_the_repeat_finds_nothing() -> void:
	var hero = await _hero([AURA])
	var upgrades = _cards(hero)
	ok(upgrades.grant("aura_echo"), "拿到'法术回响'")
	var priest = await _priest()
	var first = await _patient(PATIENT_POS, 100.0)   # 320 / 420 = 0.76；加一口到 380 就过了线（0.85）
	ok(await wait_until(func() -> bool: return first.hp > 320.0, 150), "牧师加了一口")
	near(first.hp, 380.0, 0.01, "只加了 60：周围的人都满了血，再放的那一下没找到目标")
	eq(_text_count("回响"), 0, "没有冒“回响”")
	eq(priest.link_echo_ready_at, -1.0, "没找到目标不消耗这一次")
	var second = await _patient(HERO_POS + Vector2(350, 0), 300.0)
	ok(await wait_until(func() -> bool: return second.hp > 120.0, 240), "下一个靶子加了血")
	near(second.hp, 240.0, 0.01, "这一口是双份")
	eq(_text_count("回响"), 1, "冒了“回响”")


## 两张卡一起拿：同一次施法既回响、又冒一个小水元素（回响出来的那一下不再冒）
func test_both_cards_on_one_cast() -> void:
	var hero = await _hero([WATER, AURA])
	var upgrades = _cards(hero)
	ok(upgrades.grant("aura_gate"), "拿到'紫罗兰之门'")
	ok(upgrades.grant("aura_echo"), "拿到'法术回响'")
	var priest = await _priest()
	var patient = await _patient()
	ok(await wait_until(func() -> bool: return patient.hp > 120.0, 150), "牧师加了血")
	await frames(2)
	near(patient.hp, 240.0, 0.01, "双份")
	eq(_cast_count(priest), 1, "牧师放了一次")
	eq(_living(hero).size(), 1, "小水元素只有 1 个")
	eq(_text_count("回响"), 1, "冒了一个“回响”")


## 女巫的减速也会回响：两个敌人都被减速，女巫只花了 50 蓝
func test_echo_slows_two_enemies() -> void:
	var hero = await _hero([AURA])
	var upgrades = _cards(hero)
	ok(upgrades.grant("aura_echo"), "拿到'法术回响'")
	var sorceress = World.spawn_unit("hu_sorceress", ally, PRIEST_POS)
	sorceress.teleport_to(PRIEST_POS)
	sorceress.acquire_range = 0.0
	await frames(2)
	var foes: Array = []
	for offset in [Vector2(200, 0), Vector2(400, 0)]:
		var foe = World.spawn_unit("or_grunt", enemy, PRIEST_POS + offset)
		foe.teleport_to(PRIEST_POS + offset)
		foe.set_physics_process(false)
		foes.append(foe)
	ok(await wait_until(func() -> bool: return foes[0].is_slowed() and foes[1].is_slowed(), 150), "两个敌人都被减速了")
	eq(_cast_count(sorceress), 1, "女巫只“放”了一次")
	near(sorceress.mana, 150.0, 0.6, "只花了 50 蓝")
	eq(_text_count("回响"), 1, "冒了“回响”")


# ---------------------------------------------------------------------------
# 能调、没拿卡时
# ---------------------------------------------------------------------------

## 把倍率改成 0.5、存活改成 5 秒：小水元素 200 血、还剩 4 到 5 秒的命
func test_tunable() -> void:
	var hero = await _hero([WATER, AURA])
	var upgrades = _cards(hero)
	ok(upgrades.grant("aura_gate"), "拿到'紫罗兰之门'")
	_tune(upgrades, GATE_SCALE, 0.5)
	_tune(upgrades, GATE_SECONDS, 5.0)
	var priest = await _priest()
	await _patient()
	ok(await _wait_summons(hero, 1, 150), "冒出了小水元素")
	if _living(hero).is_empty():
		return
	var small = _living(hero)[0]
	near(small.max_hp(), 200.0, 0.01, "400 × 0.5 = 200 血")
	near(small.modifiers.get_value("attack_damage"), 8.75, 0.001, "17.5 × 0.5 = 8.75 攻击")
	var left: float = small.timed_life_until - GameClock.now
	ok(left > 4.0 and left <= 5.0, "活 5 秒（现在还剩 %.1f 秒）" % left)


## 没拿卡时和原来一样：牧师一口只加 60，不冒小水元素，没有“回响”
func test_no_card_unchanged() -> void:
	var hero = await _hero([WATER, AURA])
	_cards(hero)
	var priest = await _priest()
	var patient = await _patient()
	ok(await wait_until(func() -> bool: return patient.hp > 120.0, 150), "牧师加了血")
	await frames(3)
	near(patient.hp, 180.0, 0.01, "一口只加 60")
	eq(_living(hero).size(), 0, "没有小水元素")
	eq(_text_count("回响"), 0, "没有“回响”")
	eq(priest.link_gate_ready_at, -1.0, "紫罗兰之门没有触发过")
	eq(priest.link_echo_ready_at, -1.0, "法术回响没有触发过")
