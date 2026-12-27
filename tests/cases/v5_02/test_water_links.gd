extends "res://tests/support/test_case.gd"
## V5-02：召唤水元素名下的六张联动卡。
##   惊涛骇浪（水元素定时嘲讽身边的敌人）、冰消雪崩（水元素没了在原地放一轮暴风雪）、弱水三千、
##   冰冷血脉、潮汐猎人、镜像。还有进池条件（冰消雪崩要学了暴风雪）。
##   都在 2400×1600 的空图上做：真英雄、真的技能卡系统、假关卡（照 v3_06 的办法）；
##   营地守卫两条照 v3_20/test_camp_return.gd 的办法在空图上放一个轻型营地。
##   嘲讽的靶子用敌方兽人步兵（近战）。英雄离靶子 240 像素以上，它不会自己去打；
##   水元素离英雄超过 200 像素又没在打人的话会被叫回来，所以要么让它在打人，要么把英雄也挪过去。

const SkillEffects := preload("res://scripts/skills/skill_effects.gd")
const SkillUpgradesScript := preload("res://scripts/systems/skill_upgrades.gd")
const EffectScript := preload("res://scripts/fx/effect.gd")

const MAP := Rect2(0, 0, 2400, 1600)
const TEST_SAVE := "user://test_v5_02_water_links_save.json"
const BLIZZARD := 0                 # 大法师的技能序号：Q 暴风雪、W 召唤水元素
const WATER := 1
const WAVE_DAMAGE := 40.0           # 1 级暴风雪每一波（农民护甲 0、中等甲，法术不减免）
const CAMP_POS := Vector2(800, 800)
const SPOT := Vector2(1400, 800)    # 把水元素挪到这儿做事
const PREY := SPOT + Vector2(200, 0)   # 给水元素打的靶子：在它的射程里，离英雄 364
const AVALANCHE_MULT := "skill_upgrades.cards.water_avalanche.mods.water_elemental.death_blizzard.damage_mult"
const BLOOD_SECONDS := "skill_upgrades.cards.water_blood.mods.water_elemental.summon_buff.seconds"
const BLOOD_HASTE := "skill_upgrades.cards.water_blood.mods.water_elemental.summon_buff.haste"
const BLOOD_REGEN := "skill_upgrades.cards.water_blood.mods.water_elemental.summon_buff.regen"
const NEW_CARDS := ["water_taunt", "water_avalanche", "water_many", "water_blood", "water_hunter", "water_mirror"]

var ally: PlayerState
var enemy: PlayerState
var _tuning
var _registry
var _save_path: String
var _card_nodes: Array = []        # 本测试建的技能卡系统和假 game，teardown 释放


## 技能卡系统把效果登记在 game.hero 上；不开整关时用一个只带 hero 的假 game。
## talents 里写着“买过”的天赋（分裂那张金卡要天赋才进池）
class FakeGame extends Node:
	var hero = null
	var talents: Array = []

	func has_talent(key: String) -> bool:
		return talents.has(key)


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 61
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	_tuning = tree.root.get_node("Tuning")
	_registry = tree.root.get_node("DataRegistry")
	_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()


func teardown() -> void:
	super.teardown()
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


# ---------------------------------------------------------------------------
# 公用的造法
# ---------------------------------------------------------------------------

## 造一个大法师，等它进场，按顺序学几个技能（开局 1 个技能点，要多学就补上）
func _hero(pos: Vector2, learn: Array = []):
	var hero = World.spawn_unit("hu_archmage", ally, pos)
	await frames(2)
	hero.skill_points += maxi(0, learn.size() - 1)
	for index in learn:
		hero.learn_skill(index)
	return hero


## 给英雄配一个技能卡系统（真的 grant 路径），返回它。talents 是这个假关卡“买过”的天赋
func _cards(hero, talents: Array = []):
	var fake := FakeGame.new()
	fake.hero = hero
	fake.talents = talents
	var upgrades = SkillUpgradesScript.new()
	upgrades.configure(fake, 61)
	tree.root.add_child(fake)
	tree.root.add_child(upgrades)
	_card_nodes.append(fake)
	_card_nodes.append(upgrades)
	return upgrades


## 冷却和蓝都清掉，可以再放一次
func _cast_again(hero) -> void:
	hero.skill_runtime(WATER).cooldown_left = 0.0
	hero.mana = hero.max_mana()


## 放一次召唤水元素（蓝先补满），返回那一个水元素。只在没有加数量的卡时用
func _summon_one(hero):
	_cast_again(hero)
	ok(hero.cast_skill(WATER), "放一次召唤水元素")
	await frames(2)
	var living := _living(hero)
	eq(living.size(), 1, "召出 1 个水元素")
	return living[0] if living.size() > 0 else null


## 再召一个（前面召的还活着），返回最新的那个
func _summon_another(hero):
	_cast_again(hero)
	ok(hero.cast_skill(WATER), "再放一次召唤水元素")
	await frames(2)
	var living := _living(hero)
	return living[living.size() - 1] if living.size() > 0 else null


func _living(hero) -> Array:
	var result: Array = []
	for s in hero.summons:
		if is_instance_valid(s) and not s.dead:
			result.append(s)
	return result


## 血厚到打不死
func _tough(unit) -> void:
	unit.modifiers.set_base("max_hp", 5000.0)
	unit.hp = 5000.0


## 挪英雄一律用 teleport_to()，不要直接改 global_position：那样站岗点还留在原地，英雄待命时每 6 帧往回蹭一点，
## 几秒以后离水元素超过 200 像素，水元素就被叫回英雄身边了（V5-02 的反向检查查出来的）
##
## 把水元素挪到 SPOT 打靶子：英雄挪到它旁边 180 像素处（不会被叫回来），靶子在它东边 200 处
## （在水元素的射程里，离英雄 364，英雄不会去打）。返回靶子的位置
func _duel_setup(hero, elemental) -> Vector2:
	elemental.teleport_to(SPOT)
	hero.teleport_to(SPOT + Vector2(-150, -100))
	return PREY


## 把水元素挪到 SPOT 站着不打人：关掉它的自动索敌，英雄挪到它旁边 197 像素处（不会被叫回来）、也不自己找目标。
## 用在只看暴风雪打了多少血的用例里，水元素自己的攻击不会掺进来
func _park(hero, elemental) -> void:
	elemental.teleport_to(SPOT)
	elemental.acquire_range = 0.0
	hero.teleport_to(SPOT + Vector2(-180, -80))
	hero.acquire_range = 0.0


## 造一个敌方兽人步兵（生成时会挪到最近的空位，摆完再放回精确位置）
func _grunt(pos: Vector2):
	var unit = World.spawn_unit("or_grunt", enemy, pos)
	unit.global_position = pos
	await frames(2)
	return unit


## 造一个血厚的敌方农民当靶子（放在 SPOT 东边 90：在暴风雪的圈里，离英雄 282）
func _tough_peasant(pos: Vector2):
	var target = World.spawn_unit("hu_peasant", enemy, pos)
	target.global_position = pos
	await frames(2)
	target.modifiers.set_base("max_hp", 1000.0)
	target.hp = 1000.0
	return target


## 造一个只有 1 点血的敌方农民，给水元素自己打死
func _weak_peasant(pos: Vector2):
	var target = World.spawn_unit("hu_peasant", enemy, pos)
	target.global_position = pos
	await frames(2)
	target.modifiers.set_base("max_hp", 1.0)
	target.hp = 1.0
	return target


## 一个友军步兵当靶子：血厚、不会动也不会还手
func _dummy(pos: Vector2):
	var unit = World.spawn_unit("hu_footman", ally, pos)
	unit.global_position = pos
	await frames(2)
	_tough(unit)
	unit.set_physics_process(false)
	return unit


## 两个兽人步兵去打靶子，等它们都打上了
func _two_grunts_on(dummy) -> Array:
	var grunts: Array = [await _grunt(SPOT + Vector2(-40, 60)), await _grunt(SPOT + Vector2(-40, -60))]
	for g in grunts:
		g.issue_attack(dummy)
	ok(await wait_until(func() -> bool: return _targeting(grunts, dummy), 120), "两个步兵都在打靶子")
	return grunts


func _targeting(units: Array, target) -> bool:
	for u in units:
		if u.attack_target != target:
			return false
	return true


## 世界上文字是 text 的飘字有几个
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


## 放一个轻型营地（营地圈 112、追击边界 272），只让第一个守卫动，别的挪到远处冻住。返回营和那个守卫
func _one_guard_camp() -> Dictionary:
	var camp = World.spawn_camp("camp_normal_light", CAMP_POS)
	var guard = camp.guards[0]
	_tough(guard)
	for g in camp.guards:
		if g != guard:
			g.global_position = CAMP_POS + Vector2(500, 500)
			g.set_physics_process(false)
	return {"camp": camp, "guard": guard}


# ---------------------------------------------------------------------------
# 数据和进池
# ---------------------------------------------------------------------------

## 六张卡的 key、名字、档、归属、进池条件照规格第 3 节；描述不超过 40 个字；名字不和别的卡重复；
## 一共 64 张：白 20、蓝 24、金 20（V5-03 的辉煌光环两张、V5-04 的群体传送三张都是金卡）
func test_card_data() -> void:
	var expect := {
		"water_taunt": ["惊涛骇浪", "gold", ""],
		"water_avalanche": ["冰消雪崩", "gold", "blizzard"],
		"water_many": ["弱水三千", "gold", ""],
		"water_blood": ["冰冷血脉", "blue", ""],
		"water_hunter": ["潮汐猎人", "blue", ""],
		"water_mirror": ["镜像", "gold", ""],
	}
	for key in expect:
		var card: Dictionary = DataRegistry.get_skill_upgrade(key)
		ok(not card.is_empty(), "数据表里有 %s" % key)
		if card.is_empty():
			continue
		eq(String(card.get("name_cn", "")), String(expect[key][0]), "%s 的名字" % key)
		eq(String(card.get("rarity", "")), String(expect[key][1]), "%s 的档" % key)
		eq(String(card.get("skill", "")), "water_elemental", "%s 归召唤水元素" % key)
		eq(String(card.get("requires", "")), String(expect[key][2]), "%s 的进池条件" % key)
		var desc := String(card.get("desc", ""))
		ok(not desc.is_empty() and desc.length() <= 40, "%s 的描述不超过 40 个字（现在 %d 个）" % [key, desc.length()])
		var same_name := 0
		for other in DataRegistry.skill_upgrades:
			if String(DataRegistry.skill_upgrades[other].get("name_cn", "")) == String(expect[key][0]):
				same_name += 1
		eq(same_name, 1, "'%s' 这个名字只有一张卡用" % String(expect[key][0]))
	eq(DataRegistry.skill_upgrades.size(), 64, "大法师名下 64 张卡")
	eq(_rarity_count("white"), 20, "白卡 20 张")
	eq(_rarity_count("blue"), 24, "蓝卡 24 张")
	eq(_rarity_count("gold"), 20, "金卡 20 张")
	eq(DataRegistry.load_errors.size(), 0, "底表装载没有错误")


## 只学了召唤水元素：池子里有五张，没有冰消雪崩（要学了暴风雪）；学了暴风雪以后六张都在
func test_requires_gates_pool() -> void:
	var hero = await _hero(Vector2(500, 800), [WATER])
	var upgrades = _cards(hero)
	var pool: Array = upgrades._available_cards("water_elemental")
	for key in ["water_taunt", "water_many", "water_blood", "water_hunter", "water_mirror"]:
		ok(pool.has(key), "只学了召唤水元素：池子里有 %s" % key)
	ok(not pool.has("water_avalanche"), "只学了召唤水元素：池子里没有冰消雪崩")
	hero.skill_points += 1
	ok(hero.learn_skill(BLIZZARD), "再学暴风雪")
	pool = upgrades._available_cards("water_elemental")
	for key in NEW_CARDS:
		ok(pool.has(key), "学了暴风雪以后：%s 进池" % key)


# ---------------------------------------------------------------------------
# 惊涛骇浪：嘲讽
# ---------------------------------------------------------------------------

## 水元素身边 250 以内一个正在赶路的步兵：被嘲讽，自己走过来打水元素（水元素没有先动手），追的时候一帧只走一步；
## 3 秒以后接着走向原来的目的地
func test_taunt_pulls_a_marching_enemy() -> void:
	var hero = await _hero(Vector2(500, 800), [WATER])
	var upgrades = _cards(hero)
	ok(upgrades.grant("water_taunt"), "拿到'惊涛骇浪'")
	var elemental = await _summon_one(hero)
	_tough(elemental)
	elemental.teleport_to(SPOT)
	# 水元素不自己找目标：步兵来打它只能是因为被嘲讽，不是因为挨了它的打才还手
	elemental.acquire_range = 0.0
	hero.teleport_to(SPOT + Vector2(-150, -100))
	# 步兵从水元素东边 400 处出发，往西走，路过水元素跟前
	var grunt = await _grunt(SPOT + Vector2(400, 0))
	var dest := SPOT + Vector2(-350, 0)
	grunt.issue_move(dest)
	ok(await wait_until(func() -> bool: return grunt._taunter == elemental, 180), "步兵走到水元素身边，被嘲讽了")
	ok(grunt.global_position.distance_to(SPOT) <= 250.0, "嘲讽的距离是 250 以内（实际 %.0f）" % grunt.global_position.distance_to(SPOT))
	var taunted_at: float = GameClock.now
	eq(grunt.attack_target, elemental, "被嘲讽：目标换成水元素")
	eq(grunt.state, grunt.State.ATTACK, "被嘲讽：改成攻击状态")
	eq(_text_count("嘲讽"), 1, "冒了“嘲讽”")
	near(elemental.link_taunt_ready_at - GameClock.now, 8.0, 0.2, "下一次是 8 秒以后")
	# 追过来的时候一帧只走一步（走路的逻辑每帧只跑一次，不会加倍速冲过来）
	var before: Vector2 = grunt.global_position
	await frames(1)
	var step: float = grunt.global_position.distance_to(before)
	ok(step > 1.0 and step <= float(grunt.modifiers.get_value("move_speed")) / 60.0 + 0.5, "一帧只走一步（实际 %.2f）" % step)
	ok(await wait_until(func() -> bool: return elemental.hp < elemental.max_hp(), 150), "被嘲讽的步兵自己走过来打水元素")
	ok(await wait_until(func() -> bool: return grunt._taunter == null, 240), "嘲讽结束")
	near(GameClock.now - taunted_at, 3.0, 0.15, "嘲讽持续 3 秒")
	eq(grunt.state, grunt.State.MOVE, "嘲讽结束：接着赶路")
	eq(grunt.move_dest, dest, "目的地还是原来的")
	eq(grunt.attack_target, null, "手里没有目标了")


## 两个步兵在打一个友军靶子：都被拉去打水元素；3 秒以后都回去打靶子
func test_taunt_restores_the_previous_target() -> void:
	var hero = await _hero(Vector2(500, 800), [WATER])
	var upgrades = _cards(hero)
	ok(upgrades.grant("water_taunt"), "拿到'惊涛骇浪'")
	var elemental = await _summon_one(hero)
	_tough(elemental)
	var dummy = await _dummy(SPOT + Vector2(-120, 0))
	var grunts := await _two_grunts_on(dummy)
	elemental.teleport_to(SPOT)
	hero.teleport_to(SPOT + Vector2(-150, -100))
	ok(await wait_until(func() -> bool: return _targeting(grunts, elemental), 10), "都被嘲讽，改成打水元素")
	var ready_at: float = elemental.link_taunt_ready_at
	ok(await wait_until(func() -> bool: return _targeting(grunts, dummy), 240), "嘲讽结束，都回去打靶子")
	for g in grunts:
		eq(g.state, g.State.ATTACK, "还是攻击状态")
	eq(elemental.link_taunt_ready_at, ready_at, "这段时间里只嘲讽了一次")


## 嘲讽期间水元素先死了：不到 3 秒就恢复去打靶子
func test_taunt_ends_when_the_elemental_dies() -> void:
	var hero = await _hero(Vector2(500, 800), [WATER])
	var upgrades = _cards(hero)
	ok(upgrades.grant("water_taunt"), "拿到'惊涛骇浪'")
	var elemental = await _summon_one(hero)
	_tough(elemental)
	var dummy = await _dummy(SPOT + Vector2(-120, 0))
	var grunts := await _two_grunts_on(dummy)
	elemental.teleport_to(SPOT)
	hero.teleport_to(SPOT + Vector2(-150, -100))
	ok(await wait_until(func() -> bool: return _targeting(grunts, elemental), 10), "都被嘲讽")
	elemental.die(null)
	var died_at: float = GameClock.now
	ok(await wait_until(func() -> bool: return _targeting(grunts, dummy), 30), "水元素一死，两个步兵就回去打靶子")
	ok(GameClock.now - died_at < 1.0, "没有等到 3 秒（实际 %.2f 秒）" % (GameClock.now - died_at))


## 200 以内的敌人被嘲讽，262 的没有，跟前的工人也没有；8 秒以后（误差 0.2 秒）又被嘲讽一次。
## 靶子都不会动（关了它们的每帧逻辑），只看嘲讽有没有落到它们身上
func test_taunt_range_and_interval() -> void:
	var hero = await _hero(SPOT + Vector2(-180, -80), [WATER])
	var upgrades = _cards(hero)
	ok(upgrades.grant("water_taunt"), "拿到'惊涛骇浪'")
	var elemental = await _summon_one(hero)
	var near_enemy = await _grunt(SPOT + Vector2(200, 0))
	near_enemy.set_physics_process(false)
	# 远的那个站在离水元素 262 的地方：粗筛的格子够得着，嘲讽的 250 够不着
	var far_enemy = await _grunt(SPOT + Vector2(200, 170))
	far_enemy.set_physics_process(false)
	# 农民是工人，站在水元素跟前也不吃嘲讽
	var worker = World.spawn_unit("hu_peasant", enemy, SPOT + Vector2(60, 0))
	worker.global_position = SPOT + Vector2(60, 0)
	worker.set_physics_process(false)
	elemental.teleport_to(SPOT)
	ok(await wait_until(func() -> bool: return near_enemy.attack_target == elemental, 10), "200 以内的被嘲讽")
	eq(far_enemy.attack_target, null, "262 的没有被嘲讽")
	eq(far_enemy._taunt_until, -1.0, "262 的从来没被嘲讽过")
	eq(worker.attack_target, null, "工人不吃嘲讽")
	var first_until: float = near_enemy._taunt_until
	ok(await wait_until(func() -> bool: return near_enemy._taunt_until > first_until, 600), "8 秒以后又被嘲讽了一次")
	near(near_enemy._taunt_until - first_until, 8.0, 0.2, "两次嘲讽隔 8 秒")
	eq(far_enemy.attack_target, null, "262 的还是没有")
	eq(worker.attack_target, null, "工人还是没有被嘲讽")


## 水元素独自待 5 秒：没有嘲讽、也不消耗这一次（随时可以放）；赶路的步兵一进 250，两帧内就被嘲讽
func test_no_taunt_without_enemies() -> void:
	var hero = await _hero(SPOT + Vector2(-150, 0), [WATER])
	var upgrades = _cards(hero)
	ok(upgrades.grant("water_taunt"), "拿到'惊涛骇浪'")
	var elemental = await _summon_one(hero)
	await seconds(5.0)
	eq(elemental.link_taunt_ready_at, -1.0, "身边没有敌人：一直是“随时可以放”")
	eq(_text_count("嘲讽"), 0, "没有冒过“嘲讽”")
	# 步兵从东往西走，从水元素南边 60 像素处路过
	var grunt = await _grunt(SPOT + Vector2(400, 100))
	grunt.issue_move(SPOT + Vector2(-400, 100))
	ok(await wait_until(func() -> bool: return grunt.global_position.distance_to(elemental.global_position) <= 240.0, 180), "步兵走到了水元素 240 以内")
	await frames(2)
	eq(grunt.attack_target, elemental, "两帧内就被嘲讽")
	eq(_text_count("嘲讽"), 1, "这时才冒“嘲讽”")


## 营地守卫正在回巢：水元素就站在它回巢的路上，它一路走回站岗点，始终没有目标，水元素也没嘲讽成功
func test_returning_camp_guard_ignores_taunt() -> void:
	var hero = await _hero(CAMP_POS + Vector2(-200, -210), [WATER])
	var upgrades = _cards(hero)
	ok(upgrades.grant("water_taunt"), "拿到'惊涛骇浪'")
	var elemental = await _summon_one(hero)
	_tough(elemental)
	elemental.acquire_range = 0.0
	# 水元素刚出来时离营地不远，先压住它的嘲讽（时刻记成“还没到”），摆好了再放开
	elemental.link_taunt_ready_at = INF
	var camp_setup := await _one_guard_camp()
	var guard = camp_setup["guard"]
	# 把守卫挪到营地圈外（150 > 营地圈 112）、追击边界内（< 272），它自己会往回走
	guard.global_position = CAMP_POS + Vector2(-150, 0)
	ok(await wait_until(func() -> bool: return guard.camp_guard_returning, 30), "守卫开始回巢")
	# 水元素站在它回巢的路上：离营地中心 163（追击边界内），放开嘲讽
	elemental.teleport_to(CAMP_POS + Vector2(-110, -120))
	elemental.link_taunt_ready_at = -1.0
	var had_target := false
	for i in 300:
		await frames(1)
		if not is_instance_valid(guard) or not guard.camp_guard_returning:
			break
		if guard.attack_target != null:
			had_target = true
	ok(not is_instance_valid(guard) or not guard.camp_guard_returning, "守卫一路走回了站岗点")
	ok(not had_target, "回巢的路上始终没有目标，不理水元素")
	eq(elemental.link_taunt_ready_at, -1.0, "水元素没有嘲讽成功，不记下一次")


## 守卫待命，水元素站在营地圈外、追击边界内（平时守卫不会主动打它）：守卫被嘲讽，离开站岗点来打；
## 3 秒后放下目标、回巢
func test_camp_guard_within_leash_is_taunted() -> void:
	var hero = await _hero(CAMP_POS + Vector2(-265, 140), [WATER])
	var upgrades = _cards(hero)
	ok(upgrades.grant("water_taunt"), "拿到'惊涛骇浪'")
	var elemental = await _summon_one(hero)
	_tough(elemental)
	elemental.acquire_range = 0.0
	# 水元素刚出来时离营地不远，先压住它的嘲讽（时刻记成“还没到”），摆好了再放开
	elemental.link_taunt_ready_at = INF
	var camp_setup := await _one_guard_camp()
	var guard = camp_setup["guard"]
	# 离营地中心 200：营地圈 112 以外（守卫不会主动来），追击边界 272 以内（嘲讽得到）
	elemental.teleport_to(CAMP_POS + Vector2(-200, 0))
	await frames(3)
	eq(guard.attack_target, null, "水元素还没嘲讽：守卫不会主动来打营地圈外的它")
	elemental.link_taunt_ready_at = -1.0
	ok(await wait_until(func() -> bool: return guard.attack_target == elemental, 10), "守卫被嘲讽，目标换成水元素")
	ok(await wait_until(func() -> bool: return guard.global_position.distance_to(guard.guard_pos) > 60.0, 120), "守卫离开站岗点来打")
	ok(guard.camp_guard_combat, "记成交战中")
	ok(await wait_until(func() -> bool: return guard.camp_guard_returning, 240), "嘲讽结束，守卫回巢")
	eq(guard.attack_target, null, "手里没有目标了")
	ok(await wait_until(func() -> bool: return not guard.camp_guard_returning, 240), "走回了站岗点")


## 守卫被挪到营地边上冻住；水元素站在离它 240 的地方（嘲讽的 250 以内），但那里已经出了营地的追击边界：
## 嘲讽不到它
func test_camp_guard_outside_leash_is_not_taunted() -> void:
	var hero = await _hero(CAMP_POS + Vector2(-300, -300), [WATER])
	var upgrades = _cards(hero)
	ok(upgrades.grant("water_taunt"), "拿到'惊涛骇浪'")
	var elemental = await _summon_one(hero)
	_tough(elemental)
	elemental.acquire_range = 0.0
	elemental.link_taunt_ready_at = INF
	var camp_setup := await _one_guard_camp()
	var guard = camp_setup["guard"]
	# 守卫挪到 (-150, 0) 冻住；水元素站在 (-150, -240)：离守卫 240，离营地中心 283（追击边界 272 以外）
	guard.global_position = CAMP_POS + Vector2(-150, 0)
	guard.set_physics_process(false)
	elemental.teleport_to(CAMP_POS + Vector2(-150, -240))
	hero.teleport_to(CAMP_POS + Vector2(-260, -340))
	await frames(3)
	elemental.link_taunt_ready_at = -1.0
	await frames(5)
	eq(guard.attack_target, null, "出了追击边界：守卫不被嘲讽")
	eq(elemental.link_taunt_ready_at, -1.0, "水元素没有嘲讽成功，不记下一次")


# ---------------------------------------------------------------------------
# 冰消雪崩
# ---------------------------------------------------------------------------

## 学了暴风雪和召唤水元素、拿了卡：水元素被打死时当场免费放一轮暴风雪（4 波共 160），冒“碎冰”；
## 英雄的蓝和暴风雪的冷却都没动，也不用站着引导
func test_avalanche_on_death() -> void:
	var hero = await _hero(Vector2(600, 800), [BLIZZARD, WATER])
	var upgrades = _cards(hero)
	ok(upgrades.grant("water_avalanche"), "拿到'冰消雪崩'")
	var elemental = await _summon_one(hero)
	_park(hero, elemental)
	var target = await _tough_peasant(SPOT + Vector2(90, 0))
	# 别的单位没了不放：先打死一个敌方农民
	var other = await _weak_peasant(SPOT + Vector2(-90, 0))
	other.die(null)
	eq(hero.delegated_count(), 0, "别的单位没了不放暴风雪")
	var hp0: float = target.hp
	var mana_before: float = hero.mana
	elemental.die(null)
	eq(hero.delegated_count(), 1, "当场多一轮不站着引导的暴风雪")
	eq(_text_count("碎冰"), 1, "冒了“碎冰”")
	ok(await wait_until(func() -> bool: return hero.delegated_count() == 0, 60), "四波落完")
	near(hp0 - target.hp, 4.0 * WAVE_DAMAGE, 0.01, "靶子挨满四波共 160")
	near(hero.cooldown_left(BLIZZARD), 0.0, 0.001, "暴风雪没有进冷却")
	ok(hero.mana >= mana_before - 0.001, "不耗蓝")
	eq(hero.channel_count(), 0, "英雄不用站着引导")


## 到时间自己消失也算：存活时间改成 0.1 秒，消失时也放一轮
func test_avalanche_on_expiry() -> void:
	var hero = await _hero(Vector2(600, 800), [BLIZZARD, WATER])
	var upgrades = _cards(hero)
	ok(upgrades.grant("water_avalanche"), "拿到'冰消雪崩'")
	var elemental = await _summon_one(hero)
	_park(hero, elemental)
	var target = await _tough_peasant(SPOT + Vector2(90, 0))
	var hp0: float = target.hp
	elemental.apply_timed_life(0.1)
	ok(await wait_until(func() -> bool: return hero.delegated_count() == 1, 20), "到期消失时放了一轮")
	eq(_text_count("碎冰"), 1, "冒了“碎冰”")
	ok(await wait_until(func() -> bool: return hero.delegated_count() == 0, 60), "四波落完")
	near(hp0 - target.hp, 4.0 * WAVE_DAMAGE, 0.01, "靶子挨满四波")


## 英雄倒下以后水元素没了不放；暴风雪没学时拿到这张卡也不放
func test_no_avalanche_when_hero_down_or_blizzard_unlearned() -> void:
	var hero = await _hero(Vector2(600, 800), [BLIZZARD, WATER])
	var upgrades = _cards(hero)
	ok(upgrades.grant("water_avalanche"), "拿到'冰消雪崩'")
	var elemental = await _summon_one(hero)
	hero.die(null)
	elemental.die(null)
	eq(hero.delegated_count(), 0, "英雄倒下：不放")
	eq(_text_count("碎冰"), 0, "没有冒“碎冰”")

	var plain = await _hero(Vector2(600, 1200), [WATER])
	var plain_cards = _cards(plain)
	ok(plain_cards.grant("water_avalanche"), "暴风雪没学也把卡给它（直接授予不看进池条件）")
	var plain_summon = await _summon_one(plain)
	plain_summon.die(null)
	eq(plain.delegated_count(), 0, "暴风雪没学：放不出来")
	eq(_text_count("碎冰"), 0, "没有冒“碎冰”")


## 分裂出来的小的也算：大的死了当场放一轮；两个小的被打死，各放一轮（两轮同时进行）
func test_avalanche_for_split_children() -> void:
	var hero = await _hero(Vector2(600, 800), [BLIZZARD, WATER])
	var upgrades = _cards(hero, ["am_5"])
	ok(upgrades.grant("water_split"), "买了天赋：拿到'分裂'")
	ok(upgrades.grant("water_avalanche"), "拿到'冰消雪崩'")
	var elemental = await _summon_one(hero)
	elemental.die(null)
	eq(hero.delegated_count(), 1, "大的当场放一轮")
	ok(await wait_until(func() -> bool: return _living(hero).size() == 2, 60), "分裂出两个小的")
	ok(await wait_until(func() -> bool: return hero.delegated_count() == 0, 60), "大的那一轮落完")
	var children := _living(hero)
	for s in children:
		s.die(null)
	eq(hero.delegated_count(), 2, "两个小的各放一轮")


## 冰消雪崩的伤害倍率能调、立刻生效：改成 0.5，靶子只挨 80
func test_avalanche_mult_is_tunable() -> void:
	var hero = await _hero(Vector2(600, 800), [BLIZZARD, WATER])
	var upgrades = _cards(hero)
	ok(upgrades.grant("water_avalanche"), "拿到'冰消雪崩'")
	var elemental = await _summon_one(hero)
	_park(hero, elemental)
	var target = await _tough_peasant(SPOT + Vector2(90, 0))
	# 游戏里是 main 监听调数值的变化、调 skill_upgrades.refresh_from_data()；假关卡里自己调一次
	var result: Dictionary = _tuning.set_value(AVALANCHE_MULT, 0.5, false)
	ok(bool(result.get("ok", false)), "页面能改这一项：%s" % str(result.get("error", "")))
	upgrades.refresh_from_data()
	var hp0: float = target.hp
	elemental.die(null)
	ok(await wait_until(func() -> bool: return hero.delegated_count() == 0, 60), "四波落完")
	near(hp0 - target.hp, 2.0 * WAVE_DAMAGE, 0.01, "伤害减半：一共 80")


# ---------------------------------------------------------------------------
# 弱水三千
# ---------------------------------------------------------------------------

## 每次多召 2 个，每个 280 血（400 × 0.7）；再拿战潮（每次 1 个）还是 3 个；
## 再拿源泉（×1.2）新召的是 336 血
func test_many() -> void:
	var hero = await _hero(Vector2(500, 800), [WATER])
	var upgrades = _cards(hero)
	ok(upgrades.grant("water_many"), "拿到'弱水三千'")
	_cast_again(hero)
	ok(hero.cast_skill(WATER), "召唤")
	await frames(2)
	var living := _living(hero)
	eq(living.size(), 3, "1 + 2 = 3 个")
	for s in living:
		near(s.max_hp(), 280.0, 0.01, "每个 280 血")
	ok(upgrades.grant("water_tide"), "再拿'战潮'")
	_cast_again(hero)
	ok(hero.cast_skill(WATER), "再召唤")
	await frames(2)
	eq(_living(hero).size(), 6, "战潮的 1 个 + 弱水三千的 2 个，还是 3 个")
	ok(upgrades.grant("water_source"), "再拿'源泉'")
	_cast_again(hero)
	ok(hero.cast_skill(WATER), "再召唤")
	await frames(2)
	living = _living(hero)
	eq(living.size(), 9, "又是 3 个")
	# 数量不对时上面那条已经红了，这里不再往下取（不然是越界报错，不是断言失败）
	for i in range(6, living.size()):
		near(living[i].max_hp(), 336.0, 0.01, "新召的每个 400 × 0.7 × 1.2 = 336 血")


## 暴雪唤潮多召的那一个不算“每次召唤”：拿了弱水三千，放暴风雪只多 1 个
func test_extra_summon_from_blizzard_is_not_a_cast() -> void:
	var hero = await _hero(Vector2(500, 800), [BLIZZARD, WATER])
	var upgrades = _cards(hero)
	ok(upgrades.grant("water_many"), "拿到'弱水三千'")
	ok(upgrades.grant("blizzard_calltide"), "拿到'暴雪唤潮'")
	hero.mana = hero.max_mana()
	ok(hero.cast_skill(BLIZZARD, hero.global_position + Vector2(300, 0)), "放一次暴风雪")
	await frames(2)
	eq(_living(hero).size(), 1, "只多 1 个水元素")


# ---------------------------------------------------------------------------
# 冰冷血脉
# ---------------------------------------------------------------------------

## 出来以后的 20 秒：攻击间隔 1.0（1.5 ÷ 1.5），每秒回 5 点血
func test_blood() -> void:
	var hero = await _hero(Vector2(500, 800), [WATER])
	var upgrades = _cards(hero)
	ok(upgrades.grant("water_blood"), "拿到'冰冷血脉'")
	var elemental = await _summon_one(hero)
	near(elemental.modifiers.get_value("attack_cooldown"), 1.0, 0.001, "攻击间隔 1.5 ÷ 1.5 = 1.0")
	near(elemental.modifiers.get_value("hp_regen"), 5.0, 0.001, "每秒回 5 点血")
	ok(elemental.has_timed_modifier("link_blood", "attack_cooldown"), "攻速是限时加成")
	ok(elemental.has_timed_modifier("link_blood", "hp_regen"), "回血是限时加成")
	elemental.hp -= 100.0
	var hurt: float = elemental.hp
	await seconds(1.0)
	near(elemental.hp - hurt, 5.0, 0.6, "一秒回了 5 点左右")


## 三个数都能调：2 秒、攻速 2 倍、每秒回 10 点；2 秒以后加成没了，间隔回到 1.5
func test_blood_tunable_and_expires() -> void:
	var hero = await _hero(Vector2(500, 800), [WATER])
	var upgrades = _cards(hero)
	ok(upgrades.grant("water_blood"), "拿到'冰冷血脉'")
	# 游戏里是 main 监听调数值的变化、调 skill_upgrades.refresh_from_data()；假关卡里自己调一次
	for values in [[BLOOD_SECONDS, 2.0], [BLOOD_HASTE, 2.0], [BLOOD_REGEN, 10.0]]:
		var result: Dictionary = _tuning.set_value(String(values[0]), values[1], false)
		ok(bool(result.get("ok", false)), "页面能改 %s：%s" % [values[0], str(result.get("error", ""))])
	upgrades.refresh_from_data()
	var elemental = await _summon_one(hero)
	near(elemental.modifiers.get_value("attack_cooldown"), 0.75, 0.001, "攻击间隔 1.5 ÷ 2 = 0.75")
	near(elemental.modifiers.get_value("hp_regen"), 10.0, 0.001, "每秒回 10 点")
	await seconds(2.4)
	ok(not elemental.has_timed_modifier("link_blood", "attack_cooldown"), "2 秒以后攻速加成没了")
	ok(not elemental.has_timed_modifier("link_blood", "hp_regen"), "回血加成也没了")
	near(elemental.modifiers.get_value("attack_cooldown"), 1.5, 0.001, "间隔回到 1.5")
	near(elemental.modifiers.get_value("hp_regen"), 0.0, 0.001, "不回血了")


# ---------------------------------------------------------------------------
# 潮汐猎人
# ---------------------------------------------------------------------------

## 水元素自己打死两个敌人，攻击 +2 再 +2；暴风雪打死的那个不算；它死了以后新召的是 0
func test_hunter() -> void:
	var hero = await _hero(Vector2(500, 800), [WATER])
	var upgrades = _cards(hero)
	ok(upgrades.grant("water_hunter"), "拿到'潮汐猎人'")
	var elemental = await _summon_one(hero)
	var prey_pos: Vector2 = _duel_setup(hero, elemental)
	var base: float = elemental.modifiers.get_value("attack_damage")
	await _weak_peasant(prey_pos)
	await _weak_peasant(prey_pos + Vector2(0, 30))
	ok(await wait_until(func() -> bool: return elemental.link_kill_stacks == 2, 300), "自己打死了两个")
	near(elemental.modifiers.get_value("attack_damage"), base + 4.0, 0.001, "攻击 +2 再 +2")
	# 第三个靶子也在水元素的射程里；它刚出手完还要 1.5 秒才能再打，趁这时候先用暴风雪打死
	var third = await _weak_peasant(prey_pos + Vector2(0, -30))
	SkillEffects.blizzard_wave(hero, hero.skill_data(BLIZZARD), 1, third.global_position)
	eq(elemental.link_kill_stacks, 2, "暴风雪打死的不算")
	# 它死了就清零：新召的从 0 开始
	elemental.die(null)
	var next = await _summon_one(hero)
	eq(next.link_kill_stacks, 0, "新召的层数是 0")
	near(next.modifiers.get_value("attack_damage"), base, 0.001, "攻击是原来的")


## 分裂出来的小的不继承：大的打死过一个敌人，分出来的小的没有这层加成
func test_split_children_do_not_inherit_hunter() -> void:
	var hero = await _hero(Vector2(500, 800), [WATER])
	var upgrades = _cards(hero, ["am_5"])
	ok(upgrades.grant("water_split"), "买了天赋：拿到'分裂'")
	ok(upgrades.grant("water_hunter"), "拿到'潮汐猎人'")
	var elemental = await _summon_one(hero)
	var prey_pos: Vector2 = _duel_setup(hero, elemental)
	await _weak_peasant(prey_pos)
	ok(await wait_until(func() -> bool: return elemental.link_kill_stacks == 1, 300), "大的自己打死了一个")
	elemental.die(null)
	ok(await wait_until(func() -> bool: return _living(hero).size() == 2, 60), "分裂出两个小的")
	for s in _living(hero):
		eq(s.link_kill_stacks, 0, "小的层数是 0")
		near(s.modifiers.get_value("attack_damage"), 17.5 * 0.4, 0.001, "小的攻击只有分裂的 0.4 倍，没有潮汐猎人的")


# ---------------------------------------------------------------------------
# 镜像
# ---------------------------------------------------------------------------

## 水元素继承英雄装备加成的一半：血上限 +75、攻击 +3、护甲 +1、移速 ×1.05、每秒回 0.5 点血。
## 先带装备、后拿卡：拿到卡的时候已经活着的水元素也有；以后召出来的也有
func test_mirror() -> void:
	var hero = await _hero(Vector2(500, 800), [WATER])
	var upgrades = _cards(hero)
	var first = await _summon_one(hero)
	for key in ["ring", "blade", "guard_ring", "speed_boots", "regen_ring"]:
		ok(hero.items.add(key), "带上 %s" % key)
	near(first.max_hp(), 400.0, 0.01, "没拿镜像卡：装备不传给水元素")
	ok(upgrades.grant("water_mirror"), "拿到'镜像'")
	near(first.max_hp(), 475.0, 0.01, "拿到卡：活着的水元素跟着变。生命戒指 150 的一半：血上限 +75")
	near(first.hp, 475.0, 0.01, "当前血量跟着涨")
	near(first.modifiers.get_value("attack_damage"), 17.5 + 3.0, 0.001, "淬毒之刃 6 的一半：攻击 +3")
	near(first.modifiers.get_value("armor"), 1.0, 0.001, "守护指环 2 的一半：护甲 +1")
	near(first.modifiers.get_value("move_speed"), 176.0 * 1.05, 0.001, "速度之靴 +10% 的一半：移速 ×1.05")
	near(first.modifiers.get_value("hp_regen"), 0.5, 0.001, "恢复戒指每秒 1 的一半：每秒回 0.5")
	var second = await _summon_another(hero)
	near(second.max_hp(), 475.0, 0.01, "换了装备以后召出来的也有")
	near(second.modifiers.get_value("attack_damage"), 17.5 + 3.0, 0.001, "新召的攻击也 +3")


## 法力不算；英雄取走一件装备，活着的水元素跟着变，新召的带着剩下的加成
func test_mirror_skips_mana_and_follows_item_changes() -> void:
	var hero = await _hero(Vector2(500, 800), [WATER])
	var upgrades = _cards(hero)
	ok(upgrades.grant("water_mirror"), "拿到'镜像'")
	for key in ["sapphire", "robe", "ring", "blade"]:
		ok(hero.items.add(key), "带上 %s" % key)
	# 不是装备的加成（升级、天赋）不传给水元素
	hero.modifiers.add_modifier("test_talent", "max_hp", 100.0)
	var first = await _summon_one(hero)
	near(first.max_hp(), 475.0, 0.01, "血上限 +75（英雄别的来源的 +100 血上限不算）")
	near(first.modifiers.get_value("attack_damage"), 17.5 + 3.0, 0.001, "攻击 +3")
	near(first.modifiers.get_value("max_mana"), 0.0, 0.001, "蓝宝石 150 的法力不算")
	near(first.modifiers.get_value("mana_regen"), 0.0, 0.001, "法师长袍的回蓝不算")
	var removed: String = hero.items.remove_at(hero.items.slots.find("ring"))
	eq(removed, "ring", "取走生命戒指")
	near(first.max_hp(), 400.0, 0.01, "活着的水元素：血上限的加成没了")
	near(first.modifiers.get_value("attack_damage"), 17.5 + 3.0, 0.001, "淬毒之刃还在，攻击的加成也在")
	var second = await _summon_another(hero)
	near(second.max_hp(), 400.0, 0.01, "新召的：血上限没有加成")
	near(second.modifiers.get_value("attack_damage"), 17.5 + 3.0, 0.001, "新召的带着剩下的：攻击 +3")


# ---------------------------------------------------------------------------
# 没拿卡时
# ---------------------------------------------------------------------------

## 没拿卡时和原来一样：1 个 400 血，攻击间隔 1.5，不回血；赶路的步兵不被嘲讽；水元素死了不放暴风雪
func test_no_card_unchanged() -> void:
	var hero = await _hero(Vector2(500, 800), [BLIZZARD, WATER])
	_cards(hero)
	var elemental = await _summon_one(hero)
	eq(_living(hero).size(), 1, "1 个水元素")
	near(elemental.max_hp(), 400.0, 0.01, "400 血")
	near(elemental.modifiers.get_value("attack_cooldown"), 1.5, 0.001, "攻击间隔 1.5")
	near(elemental.modifiers.get_value("hp_regen"), 0.0, 0.001, "不回血")
	_park(hero, elemental)
	var grunt = await _grunt(SPOT + Vector2(400, 0))
	var dest := SPOT + Vector2(-350, 0)
	grunt.issue_move(dest)
	ok(await wait_until(func() -> bool: return grunt.global_position.distance_to(SPOT) <= 200.0, 180), "步兵走到了水元素跟前")
	ok(elemental.global_position.distance_to(SPOT) < 1.0, "水元素一直站在原地，步兵是从它身边走过的")
	eq(grunt.attack_target, null, "赶路的步兵没有被嘲讽")
	eq(grunt.state, grunt.State.MOVE, "还在赶路")
	eq(elemental.link_taunt_ready_at, -1.0, "没有嘲讽过")
	elemental.die(null)
	eq(hero.delegated_count(), 0, "死了不放暴风雪")
	await frames(3)
