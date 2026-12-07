extends "res://tests/support/test_case.gd"
## V3-02 第一小块（钱包逻辑）：杀敌赏金（英雄和召唤物）、敌方英雄的赏金、赏金战报合并、
## 清据点给钱（camp_capture_rewards 追加金币行）、花钱和结算快照、finish_match 锁账、
## 改了数据行为跟着变、调数值目录登记。
## 界面（英雄面板的金币行）在第二小块里测。

const SkillEffects := preload("res://scripts/skills/skill_effects.gd")

const TEST_SAVE := "user://test_v3_02_save.json"
const MAP := Rect2(0, 0, 1600, 1600)
## 赏金表（constants.wallet.gold_bounty_by_level）的默认值，恢复默认后的核对用
const GRUNT_BOUNTY := 10

var game_inst = null
var _save_path: String
var _wallet_cards: Array = []      # 收到的 kind == "wallet_gain" 战报
var _captures: Array = []          # 收到的 kind == "camp_capture" 战报


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 97
	tree.paused = false
	# 无头模式下窗口默认不是 1280 x 720，界面按错的尺寸排版
	tree.root.size = Vector2i(1280, 720)
	_save_path = SaveData.file_path
	SaveData.file_path = TEST_SAVE
	SaveData.reset()
	_wallet_cards = []
	_captures = []
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void:
		var kind := String(payload.get("kind", ""))
		if kind == "wallet_gain":
			_wallet_cards.append(payload)
		elif kind == "camp_capture":
			_captures.append(payload))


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


func _last_capture() -> Dictionary:
	if _captures.is_empty():
		return {}
	return _captures[_captures.size() - 1]


## 一张战报里“英雄 · 金币”那一行的 delta；没有这一行返回 -1
func _hero_gold_delta(payload: Dictionary) -> int:
	for line in payload.get("lines", []):
		if String(line.get("audience", "")) == "hero" and String(line.get("label", "")) == "金币":
			return int(line.get("delta", -1))
	return -1


# ---------------------------------------------------------------------------
# 杀敌赏金
# ---------------------------------------------------------------------------

func test_hero_kill_bounty() -> void:
	var game = await _open_game()
	var wallet = game.wallet
	ok(wallet != null and is_instance_valid(wallet), "关卡建好了钱包")
	eq(int(wallet.gold), 0, "开局 0 金币（start_gold = 0）")
	var changes: Array = []
	listen(wallet.changed, func(g: int, d: int) -> void: changes.append([g, d]))
	var grunt = World.spawn_unit("or_grunt", game.side("enemy")["player"], Vector2(1000, 1000))
	await frames(2)
	grunt.take_damage(99999.0, game.hero, "spell", true)
	await frames(2)
	eq(int(wallet.gold), 10, "3 级兽人步兵的赏金是 10")
	eq(int(wallet.earned.get("bounty", 0)), 10, "earned 里记 bounty 10")
	eq(changes.size(), 1, "changed 只发了一次")
	if changes.size() == 1:
		eq(int(changes[0][0]), 10, "changed 参数 gold = 10")
		eq(int(changes[0][1]), 10, "changed 参数 delta = 10")


func test_summon_and_exclusions() -> void:
	var game = await _open_game()
	var wallet = game.wallet
	var hero = game.hero
	# 英雄的召唤物打死也算
	SkillEffects._summon(hero, DataRegistry.get_skill("water_elemental"), {"count": 1, "summon_level": 1, "duration": 60.0})
	var summon = hero.summons[0]
	await frames(2)
	var peasant = World.spawn_unit("hu_peasant", game.side("enemy")["player"], Vector2(1000, 1000))
	await frames(2)
	peasant.take_damage(99999.0, summon, "spell", true)
	await frames(2)
	eq(int(wallet.gold), 4, "水元素打死 1 级农民：赏金 4")
	# 友军步兵打死不算
	var footman = World.spawn_unit("hu_footman", game.ally_player(), Vector2(1200, 1100))
	var peasant2 = World.spawn_unit("hu_peasant", game.side("enemy")["player"], Vector2(1150, 1000))
	await frames(2)
	var before: int = wallet.gold
	peasant2.take_damage(99999.0, footman, "spell", true)
	await frames(2)
	eq(int(wallet.gold), before, "友军步兵打死的不给赏金")
	# 打死的是召唤物不算
	var enemy_summon = World.spawn_unit("hu_water_elemental", game.side("enemy")["player"], Vector2(900, 900))
	await frames(2)
	enemy_summon.take_damage(99999.0, hero, "spell", true)
	await frames(2)
	eq(int(wallet.gold), before, "打死对方的召唤物不给赏金")
	# 友军单位被打死不算
	var ally_peasant = World.spawn_unit("hu_peasant", game.ally_player(), Vector2(900, 1000))
	await frames(2)
	ally_peasant.take_damage(99999.0, hero, "spell", true)
	await frames(2)
	eq(int(wallet.gold), before, "友军被打死不给赏金")


func test_hero_victim_pays_45() -> void:
	var game = await _open_game()
	var wallet = game.wallet
	var foe = World.spawn_unit("hu_mountain_king", game.side("enemy")["player"], Vector2(1000, 1000))
	await frames(2)
	foe.take_damage(99999.0, game.hero, "spell", true)
	await frames(2)
	eq(int(wallet.gold), 45, "被打死的是英雄时给 45")


## 赏金不会一杀一张卡：钱立刻进钱包，战报攒 bounty_report_seconds 合并；结束时补报
func test_bounty_reports_merge() -> void:
	var game = await _open_game()
	var wallet = game.wallet
	# 两秒内杀三个（10 + 10 + 10 = 30）
	for i in 3:
		var grunt = World.spawn_unit("or_grunt", game.side("enemy")["player"], Vector2(1000 + 40 * i, 1000))
		grunt.take_damage(99999.0, game.hero, "spell", true)
		await frames(1)
	eq(int(wallet.gold), 30, "钱立刻都进了钱包")
	eq(_wallet_cards.size(), 0, "还没到时间，一张卡都没有")
	await seconds(3.4)
	eq(_wallet_cards.size(), 1, "到时间只发一张卡")
	var card: Dictionary = _wallet_cards[0]
	eq(String(card.get("source_id", "")), "wallet:bounty", "来源固定是 wallet:bounty")
	eq(String(card.get("title", "")), "赏金 +30", "标题是赏金 +30")
	eq(_hero_gold_delta(card), 30, "卡里金币行的 delta 是三笔的和")
	# 再杀一个：重新计时，3 秒后才有第二张
	var grunt = World.spawn_unit("or_grunt", game.side("enemy")["player"], Vector2(1000, 1000))
	grunt.take_damage(99999.0, game.hero, "spell", true)
	await frames(1)
	eq(_wallet_cards.size(), 1, "没有立刻出第二张")
	await seconds(3.4)
	eq(_wallet_cards.size(), 2, "隔了 3 秒以上才有第二张")
	eq(_hero_gold_delta(_wallet_cards[1]), 10, "第二张卡的 delta 是 10")
	# 关卡结束时池子里剩的补报
	grunt = World.spawn_unit("or_grunt", game.side("enemy")["player"], Vector2(1000, 1000))
	grunt.take_damage(99999.0, game.hero, "spell", true)
	await frames(1)
	eq(_wallet_cards.size(), 2, "补报前还是两张")
	wallet.finish_match()
	eq(_wallet_cards.size(), 3, "结束时池子里剩的立刻补报")
	eq(_hero_gold_delta(_wallet_cards[2]), 10, "补报的 delta 是 10")


## 赏金卡上的 before / after 只算赏金：攒卡的几秒里进的别的钱（清营的 50）不混进这张卡
func test_bounty_card_excludes_other_income() -> void:
	var game = await _open_game()
	var wallet = game.wallet
	var grunt = World.spawn_unit("or_grunt", game.side("enemy")["player"], Vector2(1000, 1000))
	await frames(2)
	grunt.take_damage(99999.0, game.hero, "spell", true)
	wallet.add(50, "camp", true)
	await frames(2)
	eq(int(wallet.gold), 60, "赏金 10 + 清营 50 都在钱包里")
	await seconds(3.4)
	eq(_wallet_cards.size(), 1, "赏金卡只发一张")
	var line := {}
	for entry in _wallet_cards[0].get("lines", []):
		if String(entry.get("label", "")) == "金币":
			line = entry
	eq(int(line.get("before", -1)), 0, "before 是赏金窗开始前的 0")
	eq(int(line.get("after", -1)), 10, "after 是赏金自己的 10")
	eq(_hero_gold_delta(_wallet_cards[0]), 10, "delta 是赏金 10")


# ---------------------------------------------------------------------------
# 清据点给钱
# ---------------------------------------------------------------------------

func test_camp_capture_gold() -> void:
	var game = await _open_game()
	var wallet = game.wallet
	var hero = game.hero
	var camp = null
	for c in World.camps:
		if is_instance_valid(c) and String(c.data.get("tier", "")) == "light":
			camp = c
			break
	ok(camp != null, "教学关有轻档营地")
	if camp == null:
		return
	# 英雄亲手清营。注意：守卫（1 级斥候）的赏金也会进钱包，和清营的 50 分开算
	var bounty_table: Array = DataRegistry.const_value("wallet.gold_bounty_by_level", [])
	var guard_bounty := 0
	for g in camp.guards:
		guard_bounty += int(bounty_table[clampi(int(g.stats.level), 0, bounty_table.size() - 1)])
	hero.teleport_to(camp.global_position + Vector2(60, 0))
	await frames(1)
	var gold_before: int = wallet.gold
	for g in camp.guards.duplicate():
		g.take_damage(99999.0, hero, "spell", true)
	await frames(2)
	ok(camp.is_captured, "轻档营地清掉了")
	eq(int(wallet.earned.get("camp", 0)), 50, "清营给玩家的钱是 50")
	eq(int(wallet.gold), gold_before + 50 + guard_bounty, "金币 = 清营 50 + 守卫赏金 %d" % guard_bounty)
	var payload := _last_capture()
	ok(not payload.is_empty(), "发了清营战报")
	eq(_hero_gold_delta(payload), 50, "清营卡里英雄金币行的 delta 是 50")
	# 敌方清掉的据点不给玩家钱、卡里也没有这一行
	var enemy_camp = World.spawn_camp("camp_normal_light", Vector2(800, 800))
	var foe_killer = World.spawn_unit("hu_footman", game.side("enemy")["player"], Vector2(860, 800))
	await frames(2)
	gold_before = wallet.gold
	for g in enemy_camp.guards.duplicate():
		g.take_damage(99999.0, foe_killer, "spell", true)
	await frames(2)
	eq(int(wallet.gold), gold_before, "敌方清营：玩家的钱不变")
	eq(_hero_gold_delta(_last_capture()), -1, "敌方清营的卡里没有英雄金币行")


# ---------------------------------------------------------------------------
# 花钱与结算
# ---------------------------------------------------------------------------

func test_spend_and_snapshot() -> void:
	var game = await _open_game()
	var wallet = game.wallet
	ok(wallet.add(50, "test", true), "先进 50（quiet，不发战报）")
	eq(int(wallet.gold), 50, "钱包里 50")
	ok(wallet.spend(30, true, "test"), "花 30 给队友")
	eq(int(wallet.spent_on_ally), 30, "spent_on_ally 记 30")
	eq(int(wallet.spent_on_self), 0, "spent_on_self 还是 0")
	eq(int(wallet.gold), 20, "剩 20")
	ok(not wallet.can_afford(21), "21 花不起")
	ok(wallet.can_afford(20) and wallet.can_afford(0), "20 和 0 花得起")
	ok(not wallet.spend(1000, false, "test"), "超过余额：spend 返回 false")
	eq(int(wallet.gold), 20, "失败的 spend 不动钱")
	ok(not wallet.add(0, "x"), "add 0 返回 false")
	ok(not wallet.add(-5, "x"), "add 负数返回 false")
	eq(int(wallet.total_earned()), 50, "total_earned 是 50")
	var snap: Dictionary = wallet.snapshot()
	eq(int(snap["gold"]), 20, "snapshot 的 gold")
	eq(int(snap["spent_on_self"]), 0, "snapshot 的 spent_on_self")
	eq(int(snap["spent_on_ally"]), 30, "snapshot 的 spent_on_ally")
	eq(int(snap["total_earned"]), 50, "snapshot 的 total_earned")
	eq(int(snap["earned"].get("test", 0)), 50, "snapshot 的 earned 里有 test 50")
	snap["gold"] = 999
	eq(int(wallet.gold), 20, "snapshot 是拷贝，改它不影响钱包")
	ok(wallet.spend(5, false, "test_self"), "花 5 给自己")
	eq(int(wallet.spent_on_self), 5, "spent_on_self 记 5")


func test_finish_match_locks_wallet() -> void:
	var game = await _open_game()
	var wallet = game.wallet
	ok(wallet.add(30, "test", true), "结束前进钱成功")
	wallet.finish_match()
	ok(not wallet.is_physics_processing(), "结束后停了物理处理")
	ok(not wallet.add(10, "test", true), "结束后 add 返回 false")
	ok(not wallet.spend(1, false, "test"), "结束后 spend 返回 false")
	eq(int(wallet.gold), 30, "结束后钱不再变")
	eq(int(wallet.total_earned()), 30, "earned 也不再变")


# ---------------------------------------------------------------------------
# 改了数据，行为跟着变
# ---------------------------------------------------------------------------

func test_data_change_takes_effect() -> void:
	var game = await _open_game()
	var wallet = game.wallet
	var tuning = tree.root.get_node("Tuning")
	# 轻档营地的钱改成 77：用的是新值（用到时才读，不用刷新）
	ok(bool(tuning.set_value("constants.wallet.camp_gold_by_tier.light", 77.0, false)["ok"]), "把轻档营地的钱改成 77")
	var camp = World.spawn_camp("camp_normal_light", Vector2(800, 800))
	var killer = World.spawn_unit("hu_footman", game.ally_player(), Vector2(860, 800))
	await frames(2)
	var gold_before: int = wallet.gold
	for g in camp.guards.duplicate():
		g.take_damage(99999.0, killer, "spell", true)
	await frames(2)
	eq(int(wallet.gold), gold_before + 77, "清轻档营地加了 77")
	eq(_hero_gold_delta(_last_capture()), 77, "清营卡里的金币行也是 77")
	# 3 级单位的赏金改成 99
	ok(bool(tuning.set_value("constants.wallet.gold_bounty_by_level[3]", 99.0, false)["ok"]), "把 3 级赏金改成 99")
	var grunt = World.spawn_unit("or_grunt", game.side("enemy")["player"], Vector2(1000, 1000))
	await frames(2)
	gold_before = wallet.gold
	grunt.take_damage(99999.0, game.hero, "spell", true)
	await frames(2)
	eq(int(wallet.gold), gold_before + 99, "杀 3 级单位给 99")
	# 恢复默认之后回到表里的值
	tuning.reset_value("constants.wallet.camp_gold_by_tier.light")
	tuning.reset_value("constants.wallet.gold_bounty_by_level[3]")
	grunt = World.spawn_unit("or_grunt", game.side("enemy")["player"], Vector2(1000, 1000))
	await frames(2)
	gold_before = wallet.gold
	grunt.take_damage(99999.0, game.hero, "spell", true)
	await frames(2)
	eq(int(wallet.gold), gold_before + GRUNT_BOUNTY, "恢复默认后杀 3 级单位回到 10")


# ---------------------------------------------------------------------------
# 调数值目录
# ---------------------------------------------------------------------------

func test_catalog_paths_registered() -> void:
	var tuning = tree.root.get_node("Tuning")
	for path in [
		"constants.wallet.start_gold",
		"constants.wallet.gold_bounty_by_level[0]",
		"constants.wallet.gold_bounty_by_level[10]",
		"constants.wallet.hero_kill_gold",
		"constants.wallet.camp_gold_by_tier.light",
		"constants.wallet.camp_gold_by_tier.medium",
		"constants.wallet.camp_gold_by_tier.heavy",
		"constants.wallet.bounty_report_seconds",
		"constants.wallet.gain_text_seconds",
	]:
		ok(tuning.has_path(path), "可调目录里有 %s" % path)
	# 开局金币是开局抄进钱包的：标的是重开本局生效
	var found := false
	for entry in tuning.entries():
		if String(entry["path"]) == "constants.wallet.start_gold":
			found = true
			eq(String(entry["effect"]), "restart", "开局金币标的是重开本局生效")
	ok(found, "目录里能找到开局金币这一条")


# ---------------------------------------------------------------------------
# 界面：英雄面板第二行、底部三块的布局
# ---------------------------------------------------------------------------

func test_bottom_layout_and_wallet_label() -> void:
	var game = await _open_game()
	var hud = game.hud
	var root: Control = hud.get_node("Root")
	await frames(5)      # 布局要过几帧才稳定
	var panel: Control = root.get_node("HeroPanel")
	var strip: Control = root.get_node("SustainStrip")
	var hint: Control = root.get_node("CommandHint")
	var panel_rect: Rect2 = panel.get_global_rect()
	var strip_rect: Rect2 = strip.get_global_rect()
	var hint_rect: Rect2 = hint.get_global_rect()
	near(panel_rect.position.y, 572.0, 0.5, "英雄面板顶在 572")
	near(panel_rect.end.y, 712.0, 0.5, "英雄面板底在 712")
	near(strip_rect.position.y, 532.0, 0.5, "补给条顶在 532")
	near(strip_rect.end.y, 568.0, 0.5, "补给条底在 568")
	near(hint_rect.position.y, 496.0, 0.5, "命令提示顶在 496")
	near(hint_rect.end.y, 528.0, 0.5, "命令提示底在 528")
	ok(strip_rect.end.y <= panel_rect.position.y, "补给条在面板上方，不相交")
	ok(hint_rect.end.y <= strip_rect.position.y, "命令提示在补给条上方，不相交")
	# 小地图不被面板压住：两者不重叠
	var map_rect: Rect2 = (root.get_node("MapFrame") as Control).get_global_rect()
	ok(not map_rect.intersects(panel_rect), "小地图和英雄面板不重叠（地图 %s，面板 %s）" % [map_rect, panel_rect])
	# 金币行
	var wallet_label: Label = panel.get_node("Rows/ItemRow/WalletLabel")
	ok(wallet_label.text.begins_with("金币 0"), "开局显示金币 0：%s" % wallet_label.text)
	var delta_label: Label = panel.get_node("Rows/ItemRow/WalletDeltaLabel")
	game.wallet.add(50, "test", true)
	await frames(2)
	ok(delta_label.visible and delta_label.text == "+50", "两帧内出现 +50：%s" % delta_label.text)
	eq(String(wallet_label.text), "金币 50", "金币数字跟着变")
	await seconds(1.7)
	ok(not delta_label.visible, "1.5 秒后提示消失")
	eq(String(wallet_label.text), "金币 50", "金币数字还在")
