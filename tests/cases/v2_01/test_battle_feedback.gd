extends "res://tests/support/test_case.gd"
## V2-01 验收（收益与战报反馈）：清营到账的实际数值、满级 / 敌方 / 未归属的边界、
## 装备预览与实局一致、战报队列与优先级。V3-03 起清营只给经验和玩家的金币。

const LevelBuilder := preload("res://scripts/systems/level_builder.gd")
const BattleFeedback := preload("res://scripts/ui/battle_feedback.gd")
const LoadoutPreview := preload("res://scripts/stats/loadout_preview.gd")

const MAP := Rect2(0, 0, 1600, 1600)
const CAMP_POS := Vector2(800, 800)

var ally: PlayerState
var enemy: PlayerState
var feedbacks: Array = []


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 43
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	feedbacks = []
	listen(EventBus.battle_feedback, func(payload: Dictionary) -> void:
		feedbacks.append(payload))


## 造一个营地，再造一个属于 killer_team 的步兵站在追击边界内（60 像素）当击杀者。
## 托管守卫挡圈外伤害，击杀者必须进圈（V2-05）
func _make_camp(key: String, killer_team: PlayerState) -> Dictionary:
	var camp = World.spawn_camp(key, CAMP_POS)
	var killer = World.spawn_unit("hu_footman", killer_team, CAMP_POS + Vector2(60, 0))
	await frames(2)
	return {"camp": camp, "killer": killer}


func _clear(camp, killer) -> void:
	for g in camp.guards.duplicate():
		g.take_damage(99999.0, killer, "spell", true)
	await frames(2)


func _last_capture() -> Dictionary:
	for i in range(feedbacks.size() - 1, -1, -1):
		if String(feedbacks[i].get("kind", "")) == "camp_capture":
			return feedbacks[i]
	return {}


func _line_labels(payload: Dictionary) -> Array:
	var labels: Array = []
	for line in payload.get("lines", []):
		labels.append(String(line.get("label", "")))
	return labels


## 清营实际到账：经验只报 140，队友的金木和采集不变；重放不再变
func test_clear_gnoll_posts_actual_rewards() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(300, 300))
	await frames(2)
	var gold_before: int = ally.gold
	var lumber_before: int = ally.lumber
	var made = await _make_camp("camp_normal_medium", ally)
	await _clear(made["camp"], made["killer"])
	eq(ally.gold, gold_before, "队友的金币不变")
	eq(ally.lumber, lumber_before, "队友的木头不变")
	near(ally.income_mult, 1.0, 0.001, "采集没有加成")
	near(hero.xp, 140.0, 0.001, "英雄 +140 经验")
	var payload := _last_capture()
	ok(not payload.is_empty(), "发了清营战报")
	var labels := _line_labels(payload)
	eq(labels, ["清营经验"], "清营卡只有经验一行（金币行由钱包加，测试里没有钱包）：%s" % str(labels))
	near(float(payload["lines"][0].get("delta", 0.0)), 140.0, 0.001, "报告里经验只加 140")
	# 重放同营死亡回调：资产和报告都不再变
	var count_before: int = feedbacks.size()
	made["camp"]._on_unit_died(made["killer"], made["killer"])
	eq(ally.gold, gold_before, "重放不重复给金")
	eq(feedbacks.size(), count_before, "重放不重复发战报")


## 满级英雄清营：不发经验行，也没有任何收益行（兜底状态行）
func test_capture_at_max_does_not_report_xp() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(300, 300))
	await frames(2)
	hero.level = hero.max_level()
	var made = await _make_camp("camp_normal_medium", ally)
	await _clear(made["camp"], made["killer"])
	var payload := _last_capture()
	var labels := _line_labels(payload)
	ok(not labels.has("清营经验"), "满级不发经验行：%s" % str(labels))
	eq(labels, ["状态"], "没有其它收益行，用状态行兜底：%s" % str(labels))


## 敌方清营：友军一分没有，报告里没有给友军的行，英雄的行只有经验（没有金币行）
func test_enemy_capture_reports_enemy() -> void:
	var foe_hero = World.spawn_unit("hu_mountain_king", enemy, Vector2(300, 1300))
	await frames(2)
	var ally_gold: int = ally.gold
	var made = await _make_camp("camp_normal_medium", enemy)
	await _clear(made["camp"], made["killer"])
	eq(ally.gold, ally_gold, "友方一分没有")
	eq(enemy.gold, 5000, "队友的 PlayerState 金币也不变（玩家的金币走钱包）")
	near(foe_hero.xp, 140.0, 0.001, "经验给了敌方的英雄")
	var payload := _last_capture()
	ok(not payload.is_empty(), "有清营战报")
	for line in payload.get("lines", []):
		var audience := String(line.get("audience", ""))
		ok(audience != "ally", "报告里没有给友军的行：%s" % str(line))
		if audience == "hero":
			eq(String(line.get("label", "")), "清营经验", "英雄的行只有经验，没有金币等收益：%s" % str(line))


## 装备和天赋格子预览与两位英雄的实际数值一致
func test_loadout_preview_matches_live() -> void:
	var archmage := LoadoutPreview.project("hu_archmage")
	near(float(archmage["max_hp"]), 450.0, 0.01, "大法师 1 级 450 血")
	near(float(archmage["max_mana"]), 405.0, 0.01, "大法师 405 蓝")
	var with_ring := LoadoutPreview.project("hu_archmage", ["ring"])
	near(float(with_ring["max_hp"]), 600.0, 0.01, "带生命戒指 600 血")
	var with_sapphire := LoadoutPreview.project("hu_archmage", ["sapphire"])
	near(float(with_sapphire["max_mana"]), 555.0, 0.01, "带蓝宝石 555 蓝")
	var archmage_amulet := LoadoutPreview.project("hu_archmage", ["amulet"])
	var base_attack := (DataRegistry.get_unit("hu_archmage").damage_min + DataRegistry.get_unit("hu_archmage").damage_max) * 0.5
	near(float(archmage_amulet["attack_damage"]), base_attack, 0.01, "大法师带力量护符：主属性是智力，攻击不变")
	var mk := LoadoutPreview.project("hu_mountain_king", ["amulet"])
	var mk_base := (DataRegistry.get_unit("hu_mountain_king").damage_min + DataRegistry.get_unit("hu_mountain_king").damage_max) * 0.5
	near(float(mk["strength"]), 31.0, 0.01, "山丘之王带力量护符：力量 31")
	near(float(mk["attack_damage"]), mk_base + 6.0, 0.01, "山丘之王主属性是力量，攻击 +6")
	# V3-15：按买着的格子算。大法师树 am_1（法力 +60）、am_2（血 +100）、am_3（三维 +2，
	# 三维又推高血蓝：血 = 50 + 18×25 + 100 = 600，蓝 = 29×15 + 60 = 495）；
	# 山丘之王树的格子对大法师不算（mk_1 血 +150 不出现）
	var with_talents := LoadoutPreview.project("hu_archmage", [], ["am_1", "am_2", "am_3", "mk_1"])
	near(float(with_talents["max_mana"]), 495.0, 0.01, "am_1 + am_3：预览法力 495")
	near(float(with_talents["max_hp"]), 600.0, 0.01, "am_2 + am_3：预览血 600，mk_1 不算")
	near(float(with_talents["strength"]), 18.0, 0.01, "am_3：力量 +2")
	near(float(with_talents["intelligence"]), 29.0, 0.01, "am_3：智力 +2")
	ok(LoadoutPreview.project("no_such_hero").is_empty(), "未知英雄返回空字典")


## 战报队列与优先级：历史上限、队列上限、高优先级抢占、通知卡不拦鼠标
func test_card_priority_and_history() -> void:
	var bf: Control = BattleFeedback.new()
	tree.root.add_child(bf)
	await frames(1)
	for i in 40:
		EventBus.battle_feedback.emit({
			"kind": "test", "title": "普通 %d" % i, "source_id": "s", "world_pos": Vector2.ZERO,
			"lines": [{"audience": "system", "label": "L", "text": "x"}],
		})
	ok(bf.history_count() <= 30, "历史上限 30 条，实际 %d" % bf.history_count())
	ok(bf.queue_count() <= 6, "待播队列上限 6 张，实际 %d" % bf.queue_count())
	# 高优先级抢占：当前卡还没播完时，高优先级事件立即上屏
	bf.queue_free()
	bf = BattleFeedback.new()
	tree.root.add_child(bf)
	await frames(1)
	EventBus.battle_feedback.emit({
		"kind": "test", "title": "普通", "source_id": "s", "world_pos": Vector2.ZERO,
		"lines": [{"audience": "system", "label": "L", "text": "x"}],
	})
	await frames(1)
	EventBus.battle_feedback.emit({
		"kind": "enemy_wave", "title": "敌军出击", "source_id": "s", "world_pos": Vector2.ZERO, "priority": 2,
		"lines": [{"audience": "enemy", "label": "波次", "text": "兽族军队出击"}],
	})
	await frames(1)
	var card_title: String = bf._card_title.text
	ok(card_title.contains("敌军出击"), "高优先级抢占通知卡：%s" % card_title)
	ok((bf.get_node("FeedbackCard") as Control).mouse_filter == Control.MOUSE_FILTER_IGNORE, "通知卡不拦鼠标穿透")
	bf._open_detail("report")
	var remaining: float = bf._card_remaining
	await seconds(3.8)
	near(bf._card_remaining, remaining, 0.02, "打开详情不扣通知剩余时间")
	ok(not bf._card_panel.visible, "详情打开时通知卡隐藏")
	bf.close_detail()
	ok(bf._card_panel.visible, "关闭详情恢复原通知")
	await seconds(remaining + 0.1)
	eq(bf._card_title.text, "普通", "被抢占的通知返回并继续播放")
	EventBus.battle_feedback.disconnect(bf._on_battle_feedback)
	bf.queue_free()
	await frames(1)
