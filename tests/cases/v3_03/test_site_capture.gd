extends "res://tests/support/test_case.gd"
## V3-03 第 4 小块（清营、查看卡、界面）：清据点只给经验和玩家的金币（击杀经验、守卫赏金、
## 升级带来的三围成长另算，都计入期望）、清营只结算一次、无归属清营不发奖、
## 查看卡的新格式（没有推荐打法、威胁顺序固定、奖励行按 3.3）、解锁提示按功能做没做来显示
## （V3-04 起掉落、V3-05 起英雄商店做出来了；雇佣兵和实验室跟着 main.shops 提前放开，
## 功能要到 13；分矿仍不显示）、改了清营经验的数据行为跟着变、HUD 的营地进度行。
## 数据和搭建的用例在 test_sites.gd，这里不重复。

const TEST_SAVE := "user://test_v3_03_capture_save.json"

## 8 种据点和各自的类型（解锁文案按类型核对）
const SITE_TYPES := {
	"camp_normal_light": "normal",
	"camp_normal_medium": "normal",
	"camp_normal_heavy": "normal",
	"camp_shop_medium": "hero_shop",
	"camp_shop_heavy": "hero_shop",
	"camp_mercenary_medium": "mercenary",
	"camp_lab_heavy": "lab",
	"camp_mine_medium": "mine",
}
## 5 种解锁文案（camp.gd 的 TYPE_INFO.unlock）：显示与否看功能做没做（inspect_panel._unlock_shown）
const UNLOCK_BY_TYPE := {
	"normal": "清掉后一定掉一件装备",
	"hero_shop": "清掉后这里可以随时买卖装备",
	"mercenary": "清掉后可以在这里给队友买兵",
	"lab": "清掉后可以在这里给队友买科技",
	"mine": "清掉后可以在这里开分矿",
}
## 造 8 种据点用的空地（field 地图东南角，避开了岩石、树、建筑和行军路线）
const SPAWN_SPOTS := {
	"camp_normal_light": Vector2(1856, 960),
	"camp_normal_medium": Vector2(2144, 832),
	"camp_normal_heavy": Vector2(2368, 1120),
	"camp_shop_medium": Vector2(1856, 1440),
	"camp_shop_heavy": Vector2(2144, 1520),
	"camp_mercenary_medium": Vector2(1824, 1680),
	"camp_lab_heavy": Vector2(2336, 1696),
	"camp_mine_medium": Vector2(2048, 1792),
}

var game_inst = null
var _save_path: String
var _captures: Array = []          # 收到的 kind == "camp_capture" 战报
var _captured_camps: Array = []    # camp_captured 信号带来的据点


func setup() -> void:
	World.reset()
	PathGrid.setup(Rect2(0, 0, 2560, 1920))
	World.rng.seed = 41
	tree.paused = false
	# 无头模式下窗口默认不是 1280 x 720，界面按错的尺寸排版
	tree.root.size = Vector2i(1280, 720)
	_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()
	_captures = []
	_captured_camps = []
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void:
		if String(payload.get("kind", "")) == "camp_capture":
			_captures.append(payload))
	listen(EventBus.camp_captured, func(camp: Node) -> void:
		_captured_camps.append(camp))


func teardown() -> void:
	super.teardown()
	tree.paused = false
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
	# 改过的调参数值恢复默认，再重读一遍底表
	tree.root.get_node("Tuning").reset_all()
	tree.root.get_node("DataRegistry").reload_all()
	World.reset()
	SaveData.file_path = _save_path
	SaveData.load_data()


func _open_game():
	game_inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game_inst.level_key = "tutorial"
	game_inst.round_seed_override = 1
	tree.root.add_child(game_inst)
	await frames(3)
	return game_inst


## 在关卡里按实例 ID 找据点
func _camp_of(instance_id: String):
	for camp in World.camps:
		if is_instance_valid(camp) and String(camp.camp_instance_id) == instance_id:
			return camp
	return null


func _last_capture() -> Dictionary:
	if _captures.is_empty():
		return {}
	return _captures[_captures.size() - 1]


## 一张战报里指定 label 那一行的 delta；没有这一行返回 NAN
func _line_delta(payload: Dictionary, label: String) -> float:
	for line in payload.get("lines", []):
		if String(line.get("label", "")) == label:
			return float(line.get("delta", NAN))
	return NAN


## 把据点的守卫逐个打死（击杀者要先站进追击边界，托管守卫挡边界外的伤害）。
## 返回击杀经验和击杀赏金的合计，供"经验只多出清营 + 击杀""金币只多出清营 + 赏金"的核对用
func _kill_guards(camp, killer) -> Dictionary:
	var bounty_table: Array = DataRegistry.const_value("wallet.gold_bounty_by_level", [])
	var kill_xp := 0.0
	var kill_bounty := 0
	for g in camp.guards.duplicate():
		kill_xp += World.xp_bounty(g)
		kill_bounty += int(bounty_table[clampi(int(g.stats.level), 0, bounty_table.size() - 1)])
		g.take_damage(99999.0, killer, "spell", true)
	await frames(2)
	return {"xp": kill_xp, "bounty": kill_bounty}


# ---------------------------------------------------------------------------
# 清据点只给经验和金币
# ---------------------------------------------------------------------------

## 英雄亲手清掉教学第一营和食人魔山谷：队友的金木、采集倍率、主基地等级、
## 英雄的额外属性都不动；清营经验按卡上的"清营经验"行核对，
## "三围不变"把升级带来的成长扣掉再比（击杀经验会让英雄升级，那是杀敌的规矩，不是据点给的）
func test_capture_gives_only_xp_and_player_gold() -> void:
	var game = await _open_game()
	var wallet = game.wallet
	var hero = game.hero
	var ally = game.ally_player()
	ok(wallet != null and is_instance_valid(wallet), "关卡建好了钱包")
	var str_growth: float = hero.hero_stats.strength_growth
	var agi_growth: float = hero.hero_stats.agility_growth
	var int_growth: float = hero.hero_stats.intelligence_growth

	# --- 教学第一营（轻型，tutorial_scouts）---
	var camp = _camp_of("tutorial_scouts")
	ok(camp != null, "教学关有 tutorial_scouts")
	if camp == null:
		return
	var ally_gold: int = ally.gold
	var ally_lumber: int = ally.lumber
	near(ally.income_mult, 1.0, 0.001, "测试前提：友军采集倍率是 1")
	var tier_before: int = ally.tier
	var level_before: int = hero.level
	var str_before: float = hero.strength
	var agi_before: float = hero.agility
	var int_before: float = hero.intelligence
	var xp_before: float = hero.xp
	var camp_gold_before: int = int(wallet.earned.get("camp", 0))
	var gold_before: int = int(wallet.gold)
	hero.teleport_to(camp.global_position + Vector2(60, 0))
	await frames(1)
	var account: Dictionary = await _kill_guards(camp, hero)
	ok(camp.is_captured, "第一营清掉了")
	var payload := _last_capture()
	eq(String(payload.get("source_id", "")), "camp:tutorial_scouts", "清营卡来自第一营")
	near(_line_delta(payload, "清营经验"), 140.0, 0.001, "第一营的清营经验是 140")
	near(_line_delta(payload, "金币"), 50.0, 0.001, "清营卡里英雄金币行的 delta 是 50")
	near(hero.xp - xp_before, float(account["xp"]) + 140.0, 0.001,
		"英雄经验只多了击杀经验 %s 加清营 140" % str(account["xp"]))
	var levels: int = hero.level - level_before
	near(hero.strength - str_before, str_growth * float(levels), 0.001, "力量只涨了升级的成长")
	near(hero.agility - agi_before, agi_growth * float(levels), 0.001, "敏捷只涨了升级的成长")
	near(hero.intelligence - int_before, int_growth * float(levels), 0.001, "智力只涨了升级的成长")
	eq(int(wallet.earned.get("camp", 0)), camp_gold_before + 50, "第一营给玩家的钱是 50")
	eq(int(wallet.gold), gold_before + 50 + int(account["bounty"]),
		"金币 = 清营 50 + 守卫赏金 %s" % str(account["bounty"]))
	eq(ally.gold, ally_gold, "队友的金币不变")
	eq(ally.lumber, ally_lumber, "队友的木头不变")
	near(ally.income_mult, 1.0, 0.001, "采集倍率没变")
	eq(ally.tier, tier_before, "友军主基地没有升级")

	# --- 食人魔山谷（重型，tutorial_ogres）---
	camp = _camp_of("tutorial_ogres")
	ok(camp != null, "教学关有 tutorial_ogres")
	if camp == null:
		return
	ally_gold = ally.gold
	ally_lumber = ally.lumber
	level_before = hero.level
	str_before = hero.strength
	agi_before = hero.agility
	int_before = hero.intelligence
	xp_before = hero.xp
	camp_gold_before = int(wallet.earned.get("camp", 0))
	gold_before = int(wallet.gold)
	hero.teleport_to(camp.global_position + Vector2(60, 0))
	await frames(1)
	account = await _kill_guards(camp, hero)
	ok(camp.is_captured, "食人魔山谷清掉了")
	near(_line_delta(_last_capture(), "清营经验"), 320.0, 0.001, "食人魔山谷的清营经验是 320")
	near(_line_delta(_last_capture(), "金币"), 200.0, 0.001, "清营卡里英雄金币行的 delta 是 200")
	near(hero.xp - xp_before, float(account["xp"]) + 320.0, 0.001,
		"英雄经验只多了击杀经验 %s 加清营 320" % str(account["xp"]))
	levels = hero.level - level_before
	near(hero.strength - str_before, str_growth * float(levels), 0.001, "力量只涨了升级的成长")
	near(hero.agility - agi_before, agi_growth * float(levels), 0.001, "敏捷只涨了升级的成长")
	near(hero.intelligence - int_before, int_growth * float(levels), 0.001, "智力只涨了升级的成长")
	eq(int(wallet.earned.get("camp", 0)), camp_gold_before + 200, "食人魔山谷给玩家的钱是 200")
	eq(int(wallet.gold), gold_before + 200 + int(account["bounty"]),
		"金币 = 清营 200 + 守卫赏金 %s" % str(account["bounty"]))
	eq(ally.gold, ally_gold, "队友的金币还是不变")
	eq(ally.lumber, ally_lumber, "队友的木头还是不变")
	near(ally.income_mult, 1.0, 0.001, "采集倍率还是 1")
	eq(ally.tier, tier_before, "友军主基地还是没有升级")


# ---------------------------------------------------------------------------
# 只结算一次
# ---------------------------------------------------------------------------

## 清营以后把最后一个守卫的死亡信号重放一次：camp_captured 不再发，清营的钱不再进。
## 用友军步兵当击杀者：英雄当击杀者的话，重放会把守卫赏金再发一次，那是杀敌赏金自己的账，
## 和"清营只结算一次"混在一起就说不清了
func test_capture_settles_only_once() -> void:
	var game = await _open_game()
	var wallet = game.wallet
	var camp = _camp_of("tutorial_scouts")
	ok(camp != null, "教学关有 tutorial_scouts")
	if camp == null:
		return
	var killer = World.spawn_unit("hu_footman", game.ally_player(), camp.global_position + Vector2(60, 0))
	await frames(2)
	var guards_snapshot: Array = camp.guards.duplicate()
	var last_guard = guards_snapshot[guards_snapshot.size() - 1]
	var gold_before_kills: int = int(wallet.gold)
	await _kill_guards(camp, killer)
	ok(camp.is_captured, "清营完成了")
	eq(_captured_camps.size(), 1, "camp_captured 发了一次")
	eq(int(wallet.gold), gold_before_kills + 50, "步兵清营：钱包只进了清营的 50，没有守卫赏金")
	eq(int(wallet.earned.get("camp", 0)), 50, "清营的钱进了一次")
	var gold_after_capture: int = int(wallet.gold)
	# 重放死亡信号：节点还在（尸体过一会儿才释放），营地已清，不再结第二次账
	World.unit_died.emit(last_guard, killer)
	await frames(2)
	eq(_captured_camps.size(), 1, "重放后 camp_captured 还是只有一次")
	eq(int(wallet.gold), gold_after_capture, "钱包的钱没有再加")
	eq(int(wallet.earned.get("camp", 0)), 50, "清营的钱没有翻倍")
	ok(camp.is_captured and camp.captured_by == game.ally_player(), "据点还是友军占领")


# ---------------------------------------------------------------------------
# 没人领奖
# ---------------------------------------------------------------------------

## 最后一个守卫死于没有归属的来源（die(null)）：经验和钱都不给，据点照样算清掉
func test_unowned_capture_gives_no_reward() -> void:
	var game = await _open_game()
	var wallet = game.wallet
	var hero = game.hero
	var camp = _camp_of("tutorial_scouts")
	ok(camp != null, "教学关有 tutorial_scouts")
	if camp == null:
		return
	var xp_before: float = hero.xp
	var gold_before: int = int(wallet.gold)
	hero.teleport_to(camp.global_position + Vector2(60, 0))
	await frames(1)
	var guards_snapshot: Array = camp.guards.duplicate()
	var first_xp: float = World.xp_bounty(guards_snapshot[0])
	var bounty_table: Array = DataRegistry.const_value("wallet.gold_bounty_by_level", [])
	var first_bounty: int = int(bounty_table[clampi(int(guards_snapshot[0].stats.level), 0, bounty_table.size() - 1)])
	# 第一个守卫由英雄打死（英雄在营地边上有击杀经验）；最后一个无归属地死
	guards_snapshot[0].take_damage(99999.0, hero, "spell", true)
	guards_snapshot[1].die(null)
	await frames(2)
	ok(camp.is_captured, "据点算被清掉")
	ok(camp.captured_by == null, "但没有归属")
	eq(String(camp.get_inspect_details()["status"]), "empty", "查看卡的状态是已清理")
	eq(_captured_camps.size(), 1, "camp_captured 照样发（界面要更新）")
	near(hero.xp - xp_before, first_xp, 0.001, "英雄只有第一个守卫的击杀经验，清营经验没给")
	eq(int(wallet.gold), gold_before + first_bounty, "钱包只进了第一个守卫的赏金，没有清营的 50")
	eq(int(wallet.earned.get("camp", 0)), 0, "earned 里没有 camp 这一项")
	var payload := _last_capture()
	eq(String(payload.get("kind", "")), "camp_capture", "发了清营战报")
	var status_text := ""
	for line in payload.get("lines", []):
		if String(line.get("label", "")) == "状态":
			status_text = String(line.get("text", ""))
	ok(status_text.contains("未结算"), "无归属的清营卡写明未结算：%s" % status_text)


# ---------------------------------------------------------------------------
# 查看卡
# ---------------------------------------------------------------------------

## 查看卡：没有 recommendation 这个键；威胁是中文名、顺序固定；奖励行按 3.3；
## 面板文字以"重型 · 食人魔山谷 · 守卫 5 / 5"开头，有据点介绍，没有"建议"和"推荐"
func test_inspect_card_format_and_no_recommendation() -> void:
	var game = await _open_game()
	var heavy = _camp_of("tutorial_ogres")
	var light = _camp_of("tutorial_scouts")
	var shop = _camp_of("tutorial_shop")
	ok(heavy != null and light != null and shop != null, "教学关三个据点都在")
	if heavy == null or light == null or shop == null:
		return
	var d: Dictionary = heavy.get_inspect_details()
	ok(not d.has("recommendation"), "没有推荐打法这个键")
	eq(d.get("threats", []), ["范围伤害", "自身能打", "远程"], "威胁是中文名、顺序固定")
	# V3-08 起"队友：清掉后三选一一次"每个据点都有（原"友军：解锁一次三选一建设"只在教学首营）
	eq(d.get("reward_lines", []), ["英雄：+320 占领经验，击杀经验另计", "你的金币 +200", "队友：清掉后三选一一次"],
		"重档的奖励行按 3.3")
	eq(light.get_inspect_details().get("reward_lines", []),
		["英雄：+140 占领经验，击杀经验另计", "你的金币 +50", "队友：清掉后三选一一次"],
		"轻营的奖励行带三选一")
	eq(shop.get_inspect_details().get("reward_lines", []),
		["英雄：+140 占领经验，击杀经验另计", "你的金币 +110", "队友：清掉后三选一一次", "英雄：野外补给 ×1"],
		"商店营的奖励行带野外补给")
	# 打开面板看文字（规格 3.5：第一行用据点名称，不是类型名）
	game.hero_command.inspect_target(heavy)
	var panel = game.hud.inspect_panel
	ok(panel.is_visible_panel(), "查看卡面板打开了")
	var text := String(panel._body.text)
	ok(text.begins_with("重型 · 食人魔山谷 · 守卫 5 / 5"), "第一行是档位、名称、守卫数：%s" % text.split("\n")[0])
	ok(text.contains(String(heavy.data.get("intro", ""))), "卡上有据点介绍")
	ok(text.contains("状态：未清"), "未清状态照常显示")
	ok(text.contains("威胁：范围伤害、自身能打、远程"), "威胁一行也在面板上")
	ok(not text.contains("建议"), "没有'建议'")
	ok(not text.contains("推荐"), "没有'推荐'")


# ---------------------------------------------------------------------------
# 解锁提示
# ---------------------------------------------------------------------------

## 解锁提示按功能做没做来显示（V3-03 的门控在 inspect_panel._unlock_shown）：
## 普通营地（V3-04 掉落）和英雄商店（V3-05 买卖）做出来了，查看卡显示各自这一行；
## 雇佣兵营地和实验室虽然也归商店系统管，但 shops.json 里还没有这两家（13 才加），所以不显示；
## 分矿也不显示。普通营地和英雄商店清掉以后（友军占领）仍然显示
func test_unlock_line_shown_only_for_finished_features() -> void:
	var game = await _open_game()
	var panel = game.hud.inspect_panel
	var camps: Array = []   # [key, 据点] 成对放，8 种各一个
	for key in SITE_TYPES:
		camps.append([key, World.spawn_camp(key, SPAWN_SPOTS[key])])
	await frames(2)
	var shown := 0
	for entry in camps:
		var camp_key := String(entry[0])
		var camp = entry[1]
		var camp_type := String(camp.camp_type)
		eq(camp_type, String(SITE_TYPES[camp_key]), "%s 的类型" % camp_key)
		var d: Dictionary = camp.get_inspect_details()
		eq(String(d.get("unlock_text", "")), String(UNLOCK_BY_TYPE[camp_type]),
			"%s 的字典里有 unlock_text（显示与否由面板决定）" % camp_key)
		game.hero_command.inspect_target(camp)
		ok(panel.is_visible_panel(), "%s 的查看卡打开了" % camp_key)
		var text := String(panel._body.text)
		if camp_type == "normal" or camp_type == "hero_shop":
			ok(text.contains(String(UNLOCK_BY_TYPE[camp_type])),
				"%s 的查看卡显示解锁行：%s" % [camp_key, UNLOCK_BY_TYPE[camp_type]])
			shown += 1
		else:
			# 雇佣兵营地、实验室、分矿：功能还没做，哪一句解锁提示都不显示
			for unlock in UNLOCK_BY_TYPE.values():
				ok(not text.contains(unlock), "%s 的查看卡没有解锁行：%s" % [camp_key, unlock])
	eq(shown, 5, "五个据点显示了各自的解锁行（三家普通营地、两家英雄商店），雇佣兵营地、实验室、分矿没有")
	# 清掉以后（友军占领）：普通营地和商店营都仍然显示
	var light = camps[0][1]
	var shop = camps[3][1]
	var killer = World.spawn_unit("hu_footman", game.ally_player(), light.global_position + Vector2(60, 0))
	await frames(2)
	await _kill_guards(light, killer)
	var killer2 = World.spawn_unit("hu_footman", game.ally_player(), shop.global_position + Vector2(60, 0))
	await frames(2)
	await _kill_guards(shop, killer2)
	ok(light.is_captured and light.captured_by == game.ally_player(), "友军清掉了轻型据点")
	ok(shop.is_captured, "友军清掉了商店营")
	game.hero_command.inspect_target(light)
	var text := String(panel._body.text)
	ok(text.contains("状态：友军已占领"), "已占领状态照常显示")
	ok(text.contains(String(UNLOCK_BY_TYPE["normal"])), "清掉以后普通营地还是显示掉落解锁行")
	game.hero_command.inspect_target(shop)
	text = String(panel._body.text)
	ok(text.contains(String(UNLOCK_BY_TYPE["hero_shop"])), "清掉以后商店营还是显示买卖解锁行")


# ---------------------------------------------------------------------------
# 改了数据行为跟着变
# ---------------------------------------------------------------------------

## 清营经验是清营时才读的：改成 99 清第一营就给 99，reset_value 恢复以后是 140。
## 写法照 tests/cases/tuning/test_tuning_live.gd；击杀者用友军步兵、英雄挪远，
## 英雄经验里就只有清营经验，账最干净
func test_camp_xp_follows_tuning() -> void:
	var game = await _open_game()
	var hero = game.hero
	var tuning = tree.root.get_node("Tuning")
	var camp = _camp_of("tutorial_scouts")
	ok(camp != null, "教学关有 tutorial_scouts")
	if camp == null:
		return
	hero.teleport_to(Vector2(450, 1250))   # 离两个营地都超过 420（击杀经验的范围）
	var killer = World.spawn_unit("hu_footman", game.ally_player(), camp.global_position + Vector2(60, 0))
	await frames(2)
	ok(bool(tuning.set_value("camps.camps.camp_normal_light.xp", 99.0, false)["ok"]),
		"把第一营的清营经验改成 99")
	var xp_before: float = hero.xp
	var account: Dictionary = await _kill_guards(camp, killer)
	ok(camp.is_captured, "第一营清掉了")
	near(hero.xp - xp_before, 99.0, 0.001, "清营经验按改过的 99 给（步兵动手，没有击杀经验）")
	near(_line_delta(_last_capture(), "清营经验"), 99.0, 0.001, "清营卡上的经验行也是 99")
	# 恢复默认以后回到表里的 140（再造一个同 key 的据点清一遍）
	tuning.reset_value("camps.camps.camp_normal_light.xp")
	var second = World.spawn_camp("camp_normal_light", SPAWN_SPOTS["camp_normal_light"])
	var killer2 = World.spawn_unit("hu_footman", game.ally_player(), second.global_position + Vector2(60, 0))
	await frames(2)
	xp_before = hero.xp
	account = await _kill_guards(second, killer2)
	ok(second.is_captured, "第二个据点也清掉了")
	near(hero.xp - xp_before, 140.0, 0.001, "恢复默认后是 140")


# ---------------------------------------------------------------------------
# 界面
# ---------------------------------------------------------------------------

## HUD 右上角的营地进度行：按类型统计清掉的据点。
## 标签是 main 的 _process 帧刷新的，清营之后要等它真正变过来再核对
func test_hud_camp_label_counts_types() -> void:
	var game = await _open_game()
	var hero = game.hero
	eq(String(game.hud.camp_label.text), "营地 已清 0 / 3（还没清）", "开局一个都没清")
	var camp = _camp_of("tutorial_scouts")
	ok(camp != null, "教学关有 tutorial_scouts")
	if camp == null:
		return
	hero.teleport_to(camp.global_position + Vector2(60, 0))
	await frames(1)
	await _kill_guards(camp, hero)
	ok(await wait_until(func() -> bool:
		return String(game.hud.camp_label.text) == "营地 已清 1 / 3（普通 1）", 60),
		"清掉第一营后：%s" % game.hud.camp_label.text)
	camp = _camp_of("tutorial_shop")
	ok(camp != null, "教学关有英雄商店")
	if camp == null:
		return
	hero.teleport_to(camp.global_position + Vector2(60, 0))
	await frames(1)
	await _kill_guards(camp, hero)
	ok(await wait_until(func() -> bool:
		return String(game.hud.camp_label.text) == "营地 已清 2 / 3（普通 1、商店 1）", 60),
		"清掉英雄商店后：%s" % game.hud.camp_label.text)
