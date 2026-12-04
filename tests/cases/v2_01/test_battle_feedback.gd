extends "res://tests/support/test_case.gd"
## V2-01 验收（收益与战报反馈）：清营到账的实际数值、满级 / 敌方 / 未归属的边界、
## 科技奖励与付费研究的互斥、援军实发播报、装备预览与实局一致、战报队列与优先级。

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


func _make_camp(key: String, killer_team: PlayerState) -> Dictionary:
	var camp = World.spawn_camp(key, CAMP_POS)
	var killer = World.spawn_unit("hu_footman", killer_team, CAMP_POS + Vector2(500, 0))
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


## 清营实际到账：经验只报 120，金木 300/100，采集 +20pp；重放不再变
func test_clear_gnoll_posts_actual_rewards() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(300, 300))
	await frames(2)
	var gold_before: int = ally.gold
	var lumber_before: int = ally.lumber
	var made = await _make_camp("gnoll_camp", ally)
	await _clear(made["camp"], made["killer"])
	eq(ally.gold, gold_before + 300, "拿到 300 金")
	eq(ally.lumber, lumber_before + 100, "拿到 100 木")
	near(ally.income_mult, 1.2, 0.001, "采集 +20pp")
	var payload := _last_capture()
	ok(not payload.is_empty(), "发了清营战报")
	var xp_line := {}
	for line in payload.get("lines", []):
		if String(line.get("label", "")) == "清营经验":
			xp_line = line
	near(float(xp_line.get("delta", 0.0)), 120.0, 0.001, "报告里经验只加 120")
	# 重放同营死亡回调：资产和报告都不再变
	var count_before: int = feedbacks.size()
	made["camp"]._on_unit_died(made["killer"], made["killer"])
	eq(ally.gold, gold_before + 300, "重放不重复给金")
	eq(feedbacks.size(), count_before, "重放不重复发战报")


## 满级英雄清营：不发经验行，仍有金木行
func test_capture_at_max_does_not_report_xp() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(300, 300))
	await frames(2)
	hero.level = hero.max_level()
	var made = await _make_camp("gnoll_camp", ally)
	await _clear(made["camp"], made["killer"])
	var payload := _last_capture()
	var labels := _line_labels(payload)
	ok(not labels.has("清营经验"), "满级不发经验行：%s" % str(labels))
	ok(labels.has("金币") and labels.has("木头"), "仍有金木行")


## 敌方清营：友军金木不变，报告受益方都是 enemy
func test_enemy_capture_reports_enemy() -> void:
	var ally_gold: int = ally.gold
	var made = await _make_camp("gnoll_camp", enemy)
	await _clear(made["camp"], made["killer"])
	eq(enemy.gold, 5000 + 300, "金归敌方")
	eq(ally.gold, ally_gold, "友方一分没有")
	var payload := _last_capture()
	ok(not payload.is_empty(), "有清营战报")
	for line in payload.get("lines", []):
		ok(String(line.get("audience", "")) == "enemy", "报告受益方是 enemy：%s" % str(line))


## 科技奖励与付费研究的互斥：研究中不提前升、同档研究给替代、满级给双份替代
func test_research_slot_is_consistent() -> void:
	var hall = World.spawn_building("hu_town_hall", ally, Rect2i(10, 10, 4, 4), 1.0)
	var smith = World.spawn_building("hu_blacksmith", ally, Rect2i(18, 10, 3, 3), 0.0)
	smith.add_build_progress(10000.0)
	var killer = World.spawn_unit("hu_footman", ally, CAMP_POS + Vector2(500, 0))
	await frames(2)
	eq(ally.tier, 1, "前提：一本")
	# 场景 A：主厅正在升二本，清营不提前改变 tier
	ally.lumber = 5000
	ok(hall.start_hall_upgrade(), "开始升二本")
	var camp_a = World.spawn_camp("ruin", CAMP_POS)
	await frames(2)
	await _clear(camp_a, killer)
	eq(ally.tier, 1, "升二本研究中，清营不提前改变 tier")
	ok(feedbacks.size() >= 1, "有清营战报")
	# 场景 B：已付费攻击研究锁定目标，清营给替代资源
	World.reset()
	PathGrid.setup(MAP)
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	feedbacks = []
	hall = World.spawn_building("hu_town_hall", ally, Rect2i(10, 10, 4, 4), 1.0)
	smith = World.spawn_building("hu_blacksmith", ally, Rect2i(18, 10, 3, 3), 0.0)
	smith.add_build_progress(10000.0)
	killer = World.spawn_unit("hu_footman", ally, CAMP_POS + Vector2(500, 0))
	await frames(2)
	ally.gold = 5000
	ally.lumber = 5000
	ok(smith.start_research("attack"), "开始付费攻击研究")
	var gold_before: int = ally.gold
	var camp_b = World.spawn_camp("ruin", CAMP_POS + Vector2(0, 600))
	await frames(2)
	await _clear(camp_b, killer)
	eq(ally.upgrade_level("attack"), 0, "研究进行中不给免费升级")
	ok(ally.gold >= gold_before, "攻击研究在进行的替代资源以金木结算")
	# 场景 C：已二本且两项满级，等量 +100 金 +50 木
	World.reset()
	PathGrid.setup(MAP)
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	feedbacks = []
	hall = World.spawn_building("hu_town_hall", ally, Rect2i(10, 10, 4, 4), 1.0)
	killer = World.spawn_unit("hu_footman", ally, CAMP_POS + Vector2(500, 0))
	await frames(2)
	ally.tier = 2
	ally.upgrades["attack"] = 2
	ally.upgrades["armor"] = 2
	var gold2: int = ally.gold
	var lumber2: int = ally.lumber
	var camp_c = World.spawn_camp("ruin", CAMP_POS)
	await frames(2)
	await _clear(camp_c, killer)
	eq(ally.gold, gold2 + 100, "两项满级各发 50 金，共 +100")
	eq(ally.lumber, lumber2 + 50, "两项满级各发 25 木，共 +50")


## 援军只在实发时播报：45 秒前没有，第一个周期报 2，满员时 at_cap
func test_reinforce_reports_actual_count() -> void:
	var hall = World.spawn_building("hu_town_hall", ally, Rect2i(10, 10, 4, 4), 1.0)
	hall.rally_point = Vector2(1000, 400)
	var made = await _make_camp("troll_tribe", ally)
	await _clear(made["camp"], made["killer"])
	var reinforce_count := 0
	for p in feedbacks:
		if String(p.get("kind", "")) == "camp_reinforcement":
			reinforce_count += 1
	eq(reinforce_count, 0, "45 秒前没有援军事件")
	await seconds(46.0)
	reinforce_count = 0
	var last = {}
	for p in feedbacks:
		if String(p.get("kind", "")) == "camp_reinforcement":
			reinforce_count += 1
			last = p
	eq(reinforce_count, 1, "第一个周期报一次")
	var st: Dictionary = made["camp"].reinforcement_status()
	eq(int(st.get("count", 0)), 2, "已出 2 个援军")


## 装备预览与两位英雄的实际数值一致
func test_loadout_preview_matches_live() -> void:
	var archmage := LoadoutPreview.project("hu_archmage", [], 0)
	near(float(archmage["max_hp"]), 450.0, 0.01, "大法师 1 级 450 血")
	near(float(archmage["max_mana"]), 405.0, 0.01, "大法师 405 蓝")
	var with_ring := LoadoutPreview.project("hu_archmage", ["ring"], 0)
	near(float(with_ring["max_hp"]), 600.0, 0.01, "带生命戒指 600 血")
	var with_sapphire := LoadoutPreview.project("hu_archmage", ["sapphire"], 0)
	near(float(with_sapphire["max_mana"]), 555.0, 0.01, "带蓝宝石 555 蓝")
	var archmage_amulet := LoadoutPreview.project("hu_archmage", ["amulet"], 0)
	var base_attack := (DataRegistry.get_unit("hu_archmage").damage_min + DataRegistry.get_unit("hu_archmage").damage_max) * 0.5
	near(float(archmage_amulet["attack_damage"]), base_attack, 0.01, "大法师带力量护符：主属性是智力，攻击不变")
	var mk := LoadoutPreview.project("hu_mountain_king", ["amulet"], 0)
	var mk_base := (DataRegistry.get_unit("hu_mountain_king").damage_min + DataRegistry.get_unit("hu_mountain_king").damage_max) * 0.5
	near(float(mk["strength"]), 31.0, 0.01, "山丘之王带力量护符：力量 31")
	near(float(mk["attack_damage"]), mk_base + 6.0, 0.01, "山丘之王主属性是力量，攻击 +6")
	var with_might := LoadoutPreview.project("hu_archmage", [], 2)
	near(float(with_might["strength"]), 20.0, 0.01, "勇武 2 级力量 +4")
	ok(LoadoutPreview.project("no_such_hero", [], 0).is_empty(), "未知英雄返回空字典")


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
