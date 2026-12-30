extends Node2D
## 关卡场景。PR7 起由游戏流程壳（shell.gd）在选关之后打开；直接运行本场景、测试、截图时加载 standard 关。
## 这里做四件事：按关卡配置摆出世界、生成英雄、监视胜负、给 HUD 提供状态。
## 镜头、英雄指令、HUD 各是自己的脚本。PR2–PR6 这里是开发地图 + 左上角的调试文字。

const HeroScript := preload("res://scripts/units/hero.gd")
const HeroCommandScript := preload("res://scripts/systems/hero_command.gd")
const LevelBuilder := preload("res://scripts/systems/level_builder.gd")
const LevelSustain := preload("res://scripts/systems/level_sustain.gd")
const SupplyOverlay := preload("res://scripts/systems/supply_overlay.gd")
const CommandOverlay := preload("res://scripts/systems/command_overlay.gd")
const AllyBlueprints := preload("res://scripts/systems/ally_blueprints.gd")
const AllyTechsScript := preload("res://scripts/systems/ally_techs.gd")
const ExpansionsScript := preload("res://scripts/systems/expansions.gd")
const WalletScript := preload("res://scripts/systems/player_wallet.gd")
const ItemLootScript := preload("res://scripts/systems/item_loot.gd")
const ShopsScript := preload("res://scripts/systems/shops.gd")
const SkillUpgradesScript := preload("res://scripts/systems/skill_upgrades.gd")
const SkillEffects := preload("res://scripts/skills/skill_effects.gd")
const LevelSaveScript := preload("res://scripts/systems/level_save.gd")
const Fx := preload("res://scripts/fx/fx.gd")

## 多久看一次双方的主基地还在不在
const END_CHECK_SECONDS := 0.5

## 据点类型的中文名：营地进度连类型时用（V3-22 从 hud.gd 挪过来）
const CAMP_TYPE_NAMES := {"normal": "普通", "hero_shop": "商店", "mercenary": "雇佣兵", "lab": "实验室", "mine": "分矿"}

## 状态放回去以后发一次（V3-19B）：壳用它拿掉"正在读档…"的遮罩
signal restored

## 要加载哪一关（data/levels.json 的 key）。空 = standard
@export var level_key := ""

## 用哪个英雄（data/heroes.json 的 key）。空 = 存档里选的英雄
@export var hero_key := ""

## 本局随机种子覆盖（总览 3.1，测试用）。非负时使用给定种子，否则随机取一个
@export var round_seed_override := -1

## 读档放回去的状态（V3-19B）。空 = 正常开新局；非空 = 重开一局照着放回去
var saved_state: Dictionary = {}
## 为什么读档（V3-19B）："continue"（选关画面上的「继续」）或 "rollback"（回到存档点重打），
## 决定放回去以后左上角提示哪一句
var restore_reason := "continue"
## 波前存档（V3-19B）：最近的一个存档点。内存里一份，本地文件也只有一个；每一波出发前
## seconds_before_wave 秒换一次。读档进来的那一局把它一起带回来
var checkpoint_state: Dictionary = {}
var checkpoint_wave_id := ""
## 正在等玩家选“回到存档点重打 / 放弃本局”（战场停着，这一局还没算输）
var awaiting_retry := false

var level: Dictionary
var ended := false                 # 这一关已经分出胜负，不再重复发信号
var round_seed := -1               # 本局随机种子（总览 3.1）；读档时用存档里带来的那个
var hero: HeroScript
var sustain: Node = null           # 补给系统（V2-02）
var blueprints: Node = null        # 队友建筑的预留工地与建筑收益（V2-03；V3-08 起只管建筑）
var ally_techs: Node = null        # 队友科技（V3-08）：每个据点清掉时给一次三选一
var expansions: Node = null        # 分矿（V3-16）：清掉分矿营地以后玩家决定开不开，队友出钱出人
var wallet: Node = null            # 玩家的钱包（V3-02）
var item_loot: Node = null         # 掉落系统（V3-04）
var shops: Node = null             # 商店（V3-05）
var skill_upgrades: Node = null    # 技能卡（V3-06）：每花一点技能点抽一次三选一
var run_recorder: Node = null        # 对局记录器（PT-01），带 --record 或 --out= 启动时才有
var load_error: String = ""        # 关卡数据加载失败原因（V2-05）
var _bases: Dictionary = {}
var _kills_by_hero := 0
var _end_timer: float = END_CHECK_SECONDS
var _hero_bonus_sources: Array = []   # 开局天赋 / 装备的来源记录（V2-01，供英雄属性详情）
var _wave_clear_owed := 0             # 守住大波时英雄倒着的欠账笔数（V3-10，复活时补发）
var _books_used := 0                  # 本局用过几本升级书（战报来源用，V3-14）
var _blademasters_fallen := 0         # 本局倒下的敌方剑圣数（V3-18，战报来源和掉落去重用）

@onready var ground: Node2D = $Ground
@onready var camera: Camera2D = $Camera2D
@onready var hud: CanvasLayer = $Hud
@onready var hero_command: HeroCommandScript = $HeroCommand


func _ready() -> void:
	var key := level_key if level_key != "" else LevelBuilder.DEFAULT_LEVEL
	_blademasters_fallen = 0
	var restoring := not saved_state.is_empty()
	# 本局随机种子（总览 3.1）：全工程只有这里 randomize()。覆盖值非负就用它（测试用），
	# 否则随机取一个。这一局里所有"什么会变"的东西都由它决定。读档用存档里带来的种子
	var seed_rng := RandomNumberGenerator.new()
	seed_rng.randomize()
	round_seed = round_seed_override if round_seed_override >= 0 else seed_rng.randi()
	if restoring and saved_state.has("round_seed"):
		round_seed = int(saved_state["round_seed"])
	_bases = LevelBuilder.build_level(key, round_seed)
	if _bases.has("error"):
		load_error = String(_bases["error"])
		set_process(false)
		set_physics_process(false)
		return
	# 战斗里的随机也跟着本局种子走（要在 build_level 之后设：搭建会 World.reset()）
	World.rng.seed = round_seed
	# 读档：搭完关卡立刻把时钟设成存档的时刻，后面各个系统建立时的计时（"现在 + 多少秒"）
	# 才不会错（V3-19B）
	if restoring:
		GameClock.now = float(saved_state.get("time", 0.0))
	level = _bases["level"]
	var chosen_hero := hero_key if hero_key != "" else SaveData.selected_hero
	if restoring and saved_state.has("hero_key"):
		chosen_hero = String(saved_state["hero_key"])
	if not SaveData.is_hero_unlocked(chosen_hero):
		chosen_hero = SaveData.DEFAULT_HERO
	hero = World.spawn_unit(chosen_hero, ally_player(), _bases["hero_spawn"])
	apply_meta()
	sustain = LevelSustain.new()
	sustain.name = "Sustain"
	add_child(sustain)
	sustain.setup(self, hero, _bases["ally"]["hall"])
	hero_command.bind_sustain(sustain)
	var overlay: Node2D = SupplyOverlay.new()
	overlay.name = "SupplyOverlay"
	add_child(overlay)
	overlay.setup(sustain)
	var cmd_overlay: Node2D = CommandOverlay.new()
	cmd_overlay.name = "CommandOverlay"
	add_child(cmd_overlay)
	cmd_overlay.setup(hero_command)
	# 队友建筑的预留地（V2-03）：只用关卡里合法的预留地，不合法的在搭建关卡时已经丢掉
	var slot_rects: Array = _bases.get("ally_blueprint_slots", [])
	blueprints = AllyBlueprints.new()
	blueprints.name = "AllyBlueprints"
	add_child(blueprints)
	blueprints.configure(self, _bases["ally"]["ai"], slot_rects)
	# 队友科技（V3-08）：每个据点清掉时给一次三选一，抽签用本局种子（总览 3.1）
	ally_techs = AllyTechsScript.new()
	ally_techs.name = "AllyTechs"
	add_child(ally_techs)
	ally_techs.configure(self, _bases["ally"]["ai"], round_seed)
	# 分矿（V3-16）：清掉废弃金矿以后玩家点营地下令开矿，队友出钱、出人、出时间
	expansions = ExpansionsScript.new()
	expansions.name = "Expansions"
	add_child(expansions)
	expansions.configure(self, _bases["ally"]["ai"])
	# 敌军可能先打分矿（V3-17）：波次导演在每一波预警那一刻问一句"分矿大厅在哪"
	var wave_controller: Node = enemy_wave_controller()
	if wave_controller != null and wave_controller.has_method("set_target_query"):
		wave_controller.set_target_query(expansions.target_hall)
	hero_command.bind_hero(hero)
	# 读档：镜头先到存档里的位置，别闪一下出生点
	if restoring:
		camera.jump_to(LevelSaveScript._pos(saved_state.get("camera_center")))
	else:
		camera.jump_to(hero.global_position)
	ground.configure_terrain(World.map_rect, level)
	# 玩家的钱包（V3-02）：赏金、清营奖励、花销都记在这里
	wallet = WalletScript.new()
	wallet.name = "Wallet"
	add_child(wallet)
	wallet.configure(self)
	# 掉落系统（V3-04）：清营掉装备在地上，英雄走过去捡
	item_loot = ItemLootScript.new()
	item_loot.name = "ItemLoot"
	add_child(item_loot)
	item_loot.configure(self, round_seed)
	# 商店（V3-05）：清掉对应据点以后开门，买卖走抽屉（V3-22 起贴着底栏、从右下指令区打开）
	shops = ShopsScript.new()
	shops.name = "Shops"
	add_child(shops)
	shops.configure(self)
	# 技能卡（V3-06）：英雄每花一点技能点，为那个技能抽一次三选一
	skill_upgrades = SkillUpgradesScript.new()
	skill_upgrades.name = "SkillUpgrades"
	add_child(skill_upgrades)
	skill_upgrades.configure(self, round_seed)
	# 天赋里要等系统建好的那几样（V3-15：欠书、自带补给、开局的钱、按兵种的修正和
	# 训练速度、收入、首抽保底、开局多兵多塔）都在线了，补上；战报等 hud.setup 以后发。
	# 读档时整个跳过：这些的结果已经在存档里，再来一遍就重了（V3-19B）
	if not restoring:
		apply_meta_systems()
	# 守住大波的奖励（V3-10）：全歼大波给英雄经验；英雄倒着就记一笔，复活那一帧再给
	EventBus.wave_cleared.connect(_on_wave_cleared)
	hero.respawned.connect(_on_hero_respawned)
	hud.setup(self)
	# 注入世界输入门控和友军信号同步入口（V2-04）
	hero_command.setup_context(
		func() -> bool: return hud.is_world_input_blocked(),
		func(kind: String, point: Vector2) -> Dictionary:
			var army = side("ally").get("army")
			if army != null and is_instance_valid(army):
				return army.request_player_signal(kind, point)
			return {"status": "rejected", "reason": "no_army", "requested": point, "actual": point, "assigned": 0, "message": "没有友军大脑"}
	)
	camera.set_input_blocked_query(func() -> bool: return hud.is_world_input_blocked())
	# 对局记录（PT-01）：带 --record（真人试玩）或 --out=（代打机器人）启动才挂，平时不写任何文件
	var recorder_script = load("res://scripts/dev/run_recorder.gd")
	if recorder_script != null and recorder_script.wanted():
		run_recorder = recorder_script.new()
		run_recorder.name = "RunRecorder"
		add_child(run_recorder)
		run_recorder.setup(self)
	# 读档（V3-19B）：系统都建好了，把存档里的状态放回去；开局战报不发了，
	# 左上角提示一句，最后发 restored（壳用它拿掉"正在读档…"的遮罩）
	if restoring:
		LevelSaveScript.new().apply(self, saved_state)
		# 存档点跟着档一起回来（V3-19B）：读的就是波前的档，它自己就是当前的存档点；
		# 读的是玩家自己存的档，用它存档时带着的那个（那时还没有存档点就是没有）
		if String(saved_state.get("_kind", "")) == "checkpoint":
			checkpoint_state = saved_state
			checkpoint_wave_id = String(saved_state.get("_wave_id", ""))
		else:
			checkpoint_state = saved_state.get("checkpoint", {})
			checkpoint_wave_id = String(saved_state.get("checkpoint_wave_id", ""))
		# 左上角提示：回到存档点重打、和从「继续」读档，说的不是一句
		if restore_reason == "rollback":
			EventBus.alert.emit("上次这一波没守住，这次想怎么改", hero.global_position)
		else:
			EventBus.alert.emit("从存档继续（%s）" % GameClock.format(float(saved_state.get("time", 0.0))),
				hero.global_position)
		restored.emit()
	else:
		_publish_loadout_report()
	World.unit_died.connect(_on_unit_died)
	World.unit_damaged.connect(_on_unit_damaged)
	EventBus.tuning_changed.connect(_on_tuning_changed)
	Audio.play("level_start")


func _exit_tree() -> void:
	if EventBus.tuning_changed.is_connected(_on_tuning_changed):
		EventBus.tuning_changed.disconnect(_on_tuning_changed)
	if EventBus.wave_cleared.is_connected(_on_wave_cleared):
		EventBus.wave_cleared.disconnect(_on_wave_cleared)


## 把局外养成应用到这一局（V3-15）：按买着的天赋格子逐个生效。
## 这里做只依赖英雄的三样（stat、attributes、自带水元素），加上技能点、复活时间和
## 开局带的那一件装备；要等系统建好的（book、supply、gold、unit_stat、train_rate、
## income、首抽保底、开局多兵多塔）在 apply_meta_systems() 里做。
## 卡池（card）、科技池（tech）、开矿折扣（expansion_discount）、商店折扣（shop_discount）
## 不在这里：那些系统自己看 has_talent()。英雄树的格子只对它 hero 那个英雄生效：
## 带着大法师进关，山丘之王树买了也不算（看场上英雄，测试用 hero_key 指定也成立）
func apply_meta() -> void:
	# 读档时只让"加英雄属性"的格子生效（stat、attributes、复活时间）：技能点、开局带的
	# 装备、召唤物的结果已经在存档里，再来一遍就重了（V3-19B）
	var restoring := not saved_state.is_empty()
	_hero_bonus_sources = []
	for key in SaveData.talents:
		var node: Dictionary = DataRegistry.get_talent_node(String(key))
		if node.is_empty():
			continue
		var effect: Dictionary = node.get("effect", {})
		match String(effect.get("type", "")):
			"stat":
				if not _talent_applies(node):
					continue
				var stat_name := String(effect.get("stat", ""))
				hero.modifiers.add_modifier("meta:%s" % String(key), stat_name, float(effect.get("add", 0.0)), 1.0)
				_note_hero_bonus(key, node)
			"attributes":
				if not _talent_applies(node):
					continue
				var add := float(effect.get("add", 0.0))
				hero.add_bonus_stats(add, add, add)
				_note_hero_bonus(key, node)
			"summon":
				if restoring or not _talent_applies(node):
					continue
				# 自带水元素：按 1 级在英雄出生点旁边生成一个（和技能共用一个入口）
				SkillEffects.spawn_summon(hero, String(effect.get("unit", "hu_water_elemental")), 1,
					hero.global_position + Vector2(64.0, 0.0))
			"skill_point":
				if restoring or not _talent_applies(node):
					continue
				hero.skill_points += 1
			"respawn":
				if not _talent_applies(node):
					continue
				hero.respawn_bonus_seconds = float(effect.get("add", 0.0))
				_note_hero_bonus(key, node)
	if restoring:
		return
	# 开局带的装备（gen_1 买了并选过）：它是真的进了物品栏，能卖（V3-15）。
	# 数值走物品栏自己的 apply_all（equipment.json 的那件），不再手抄一遍属性
	for key in SaveData.equipped:
		if not DataRegistry.items.has(key):
			continue
		hero.items.add(key)
	# 装备是开局就戴着的：加完之后回满
	hero.hp = hero.max_hp()
	hero.mana = hero.max_mana()


## 要等系统建好的那几样（V3-15）：在 _ready() 里 item_loot 等都建好以后、hud.setup 以前调。
## 战报在这里不发（HUD 还没接上信号），买的格子由 _publish_loadout_report() 统一列
func apply_meta_systems() -> void:
	for key in SaveData.talents:
		var node: Dictionary = DataRegistry.get_talent_node(String(key))
		if node.is_empty():
			continue
		var effect: Dictionary = node.get("effect", {})
		match String(effect.get("type", "")):
			"book":
				if not _talent_applies(node):
					continue
				skill_upgrades.owe_book()
			"supply":
				if not _talent_applies(node):
					continue
				if sustain != null and is_instance_valid(sustain):
					sustain.add_field_supply(1)
			"gold":
				var add := int(effect.get("add", 0))
				if add != 0:
					wallet.add(add, "talent", true)
			"train_rate":
				ally_player().training_rate_by_unit[String(effect.get("unit", ""))] = float(effect.get("mult", 1.0))
			"unit_stat":
				ally_techs.apply_unit_stat("talent:%s" % String(key), [String(effect.get("unit", ""))],
					{"hp_mult": float(effect.get("hp_mult", 1.0))})
			"income":
				ally_player().set_income_bonus("talent:%s" % String(key),
					"天赋：%s" % String(node.get("name_cn", key)), float(effect.get("addition", 0.0)))
			"first_draw_blue":
				skill_upgrades.first_draw_guaranteed = true
			"start_units":
				_spawn_talent_units(effect)
			"start_building":
				_spawn_talent_building(String(effect.get("building", "")))


## 英雄树的格子对场上这个英雄生不生效：没有 hero 的树（队友、通用）恒真；
## 有 hero 的树要看它是不是场上英雄
func _talent_applies(node: Dictionary) -> bool:
	var tree_key := String(node.get("tree", ""))
	for tree in DataRegistry.talent_trees.get("trees", []):
		if tree is Dictionary and String(tree.get("key", "")) == tree_key:
			var hero_key := String(tree.get("hero", ""))
			return hero_key == "" or hero_key == String(hero.stats.key)
	return true


## 记一笔英雄属性的加成来源（"英雄属性"详情和开局提示用）
func _note_hero_bonus(key: String, node: Dictionary) -> void:
	_hero_bonus_sources.append({"source_id": "meta:%s" % key,
		"title": "天赋：%s" % String(node.get("name_cn", key)), "text": String(node.get("desc", ""))})


## 开局多几个兵（army_5 / eco_5）：战斗单位走队友科技的出兵入口（主基地朝集结点那一侧，
## 不花队友的钱）；农民逐个走 spawn_worker 并发一次 unit_trained，势力 AI 收到就派活（08 的做法）
func _spawn_talent_units(effect: Dictionary) -> void:
	var hall: Node = side("ally")["hall"]
	var combat: Array = []
	for entry in effect.get("units", []):
		if not entry is Dictionary:
			continue
		var unit_key := String(entry.get("key", ""))
		if not DataRegistry.units.has(unit_key):
			continue
		if DataRegistry.units[unit_key].kind == "worker":
			var count := int(entry.get("count", 0))
			for i in count:
				var worker = World.spawn_worker(unit_key, ally_player(), _ally_spawn_spot() + Vector2(i * 32.0, 0.0))
				if is_instance_valid(worker):
					World.unit_trained.emit(hall, worker)
		else:
			combat.append(entry)
	if not combat.is_empty() and ally_techs != null and is_instance_valid(ally_techs):
		ally_techs.spawn_reinforcements(combat)


## 主基地朝集结点那一侧的出兵点。没有势力 AI（测试兜底）就用主基地右边一点
func _ally_spawn_spot() -> Vector2:
	var hall: Node = side("ally")["hall"]
	if hall == null or not is_instance_valid(hall):
		return Vector2.ZERO
	var ai = side("ally").get("ai")
	var rally: Vector2 = ai.rally_point if ai != null and is_instance_valid(ai) else hall.center() + Vector2(160.0, 0.0)
	return hall.exit_point_toward(rally)


## 开局多一座建好的建筑（army_6）：用队友势力 AI 的选址找一块地，直接建成、不花钱。
## 没有势力 AI 或找不到地方就什么都不做，不报错
func _spawn_talent_building(building_key: String) -> void:
	if not DataRegistry.buildings.has(building_key):
		return
	var ai = side("ally").get("ai")
	if ai == null or not is_instance_valid(ai):
		return
	var site: Rect2i = ai._find_site(DataRegistry.buildings[building_key].size)
	if site.size == Vector2i.ZERO:
		return
	World.spawn_building(building_key, ally_player(), site, 1.0)


## 开局养成已生效后发布一条战报（V2-01，必须在 hud.setup 之后，好让控件已接上信号）。
## V3-15 起列出买了的、并且对这一局的英雄生效的每个天赋格子（一行名字、一行说明），
## 再加开局带的那一件装备。“英雄属性”详情里的加成来源（_hero_bonus_sources）另算，不在这里重复列
## （第一版两边各列了一遍，同一个天赋在卡上出现两次，合并时从截图上发现的）
func _publish_loadout_report() -> void:
	var lines: Array = []
	for key in SaveData.talents:
		var node: Dictionary = DataRegistry.get_talent_node(String(key))
		# 英雄树里不属于这个英雄的格子不生效，也不列
		if node.is_empty() or not _talent_applies(node):
			continue
		lines.append({"audience": "hero", "label": "天赋：%s" % String(node.get("name_cn", String(key))),
			"text": String(node.get("desc", ""))})
	for key in SaveData.equipped:
		if not DataRegistry.items.has(key):
			continue
		var item: Dictionary = DataRegistry.get_item(key)
		lines.append({"audience": "hero", "label": String(item.get("name_cn", String(key))),
			"text": String(item.get("desc", ""))})
	if lines.is_empty():
		return
	EventBus.battle_feedback.emit({
		"kind": "loadout",
		"title": "本局装备与天赋",
		"source_id": "meta:loadout",
		"world_pos": hero.global_position if hero != null and is_instance_valid(hero) else Vector2.ZERO,
		"lines": lines,
	})


## 英雄本局加成来源（开局装备 / 天赋 + 后续持续加成），供「英雄属性」详情（V2-01）
func get_hero_bonus_rows() -> Array:
	var rows: Array = []
	for src in _hero_bonus_sources:
		rows.append({"audience": "hero", "label": String(src.get("title", "")), "text": String(src.get("text", "")), "source_id": String(src.get("source_id", ""))})
	if is_instance_valid(blueprints):
		rows.append_array(blueprints.get_unit_effects(hero))
	# 局内装备（V3-04）：每格一行，label 是装备名、text 是说明
	if hero != null and is_instance_valid(hero):
		for row in hero.items.rows():
			rows.append({"audience": "hero", "label": String(row.get("name_cn", "")),
				"text": String(row.get("desc", "")), "source_id": String(row.get("source_id", ""))})
	return rows


## 友军当前状态，供「友军」详情（V2-01）。头三行是概况（V3-22：队友的资源、军队、营地，
## 以前常驻在右上的文字）；后面是采集来源、攻防档、三选一建筑的效果、拿到的队友科技
func get_ally_bonus_rows() -> Array:
	var rows: Array = []
	var ally := ally_player()
	rows.append({"audience": "ally", "label": "资源",
		"text": "金 %d · 木 %d · 人口 %d / %d" % [ally.gold, ally.lumber, ally.food_used, ally.food_cap]})
	# 退出关卡时世界先被清空、关卡场景帧末才释放：这一帧里军队大脑已经没了
	var army = side("ally").get("army")
	rows.append({"audience": "ally", "label": "军队",
		"text": String(army.status_summary()) if army != null and is_instance_valid(army) else "—"})
	rows.append({"audience": "ally", "label": "营地", "text": camp_progress_text()})
	var sources := ally.income_bonus_rows()
	rows.append({"audience": "ally", "label": "采集收入", "text": "当前 %.0f%%" % (ally.income_mult * 100.0)})
	for row in sources:
		rows.append({"audience": "ally", "label": String(row.get("title", "")),
			"text": "%+.0f 个百分点" % (float(row.get("addition", 0.0)) * 100.0), "source_id": String(row.get("source_id", ""))})
	rows.append({"audience": "ally", "label": "攻击升级", "text": "%d 级" % ally.upgrade_level("attack")})
	rows.append({"audience": "ally", "label": "护甲升级", "text": "%d 级" % ally.upgrade_level("armor")})
	if is_instance_valid(blueprints):
		for job: Dictionary in blueprints.active_effects():
			for line: Dictionary in job["lines"]:
				rows.append({"audience": "ally", "label": job["title"], "text": line["text"]})
	# 队友科技（V3-08）：拿到的每张卡一行
	if ally_techs != null and is_instance_valid(ally_techs):
		rows.append_array(ally_techs.effect_rows())
	return rows


func _process(_delta: float) -> void:
	if is_queued_for_deletion():
		return
	hud.refresh()


func _physics_process(delta: float) -> void:
	if ended or awaiting_retry or is_queued_for_deletion():
		return
	_end_timer -= delta
	if _end_timer <= 0.0:
		_end_timer = END_CHECK_SECONDS
		_check_end()
	_check_checkpoint()


## 营地进度连类型（V3-22 起给「友军」面板用；常驻在指令区的 camp_label 只写数字）。
## 友方清掉的据点按类型汇总，没清返回"还没清"
func camp_progress_text() -> String:
	var ally := ally_player()
	var got := {}
	for camp in World.camps:
		if is_instance_valid(camp) and camp.is_captured and camp.captured_by == ally:
			got[camp.camp_type] = int(got.get(camp.camp_type, 0)) + 1
	if got.is_empty():
		return "已清 0 / %d（还没清）" % World.camps.size()
	var parts: Array[String] = []
	for camp_type in ["normal", "hero_shop", "mercenary", "lab", "mine"]:
		if got.has(camp_type):
			parts.append("%s %d" % [CAMP_TYPE_NAMES.get(camp_type, camp_type), got[camp_type]])
	return "已清 %d / %d（%s）" % [camps_cleared_by(ally), World.camps.size(), "、".join(parts)]


func ally_player() -> PlayerState:
	return _bases["ally"]["player"]


## 某一方的 {"player", "hall", "ai", "army"}，side 是 "ally" 或 "enemy"
func side(side_name: String) -> Dictionary:
	return _bases[side_name]


func enemy_wave_controller() -> Node:
	var enemy: Dictionary = _bases.get("enemy", {})
	var controller = enemy.get("wave_controller")
	return controller if is_instance_valid(controller) else null


## 某一方清掉了几个营地
func camps_cleared_by(team: PlayerState) -> int:
	var n := 0
	for camp in World.camps:
		if is_instance_valid(camp) and camp.is_captured and camp.captured_by == team:
			n += 1
	return n


# ---------------------------------------------------------------------------
# 胜负
# ---------------------------------------------------------------------------

## 敌方主基地没了算赢，友军主基地没了算输。两边同一帧都没了算输（守好自己的基地优先）。
## 友军主基地倒下时先问一句（V3-19B）：有存档点、且那一波已经出发过，就不算输，弹面板
func _check_end() -> void:
	if _hall_gone("ally"):
		if _offer_retry():
			return
		_end("defeat")
	elif _hall_gone("enemy"):
		_end("victory")


## 波前存档（V3-19B）：最早的一波还没出发的，到“出发前 seconds_before_wave 秒”第一次成立时存一个档
## （抄一份状态），同时写到本地。只留最近的一个：下一波的存档点到了就换掉。
## 读档进来的那一局带着存档点，同一波的同一个时刻不会再存一遍
func _check_checkpoint() -> void:
	var waves := enemy_wave_controller()
	if waves == null or not is_instance_valid(waves) or level.is_empty():
		return
	var all_waves: Dictionary = waves.snapshot().get("waves", {})
	var earliest_id := ""
	var earliest: Dictionary = {}
	for id in all_waves:
		var wave: Dictionary = all_waves[id]
		if String(wave.get("state", "")) in ["active", "retreating", "resolved", "canceled"] \
				or float(wave.get("departed_at", -1.0)) >= 0.0:
			continue
		if earliest.is_empty() or float(wave["launch_at"]) < float(earliest["launch_at"]):
			earliest = wave
			earliest_id = String(id)
	if earliest.is_empty() or earliest_id == checkpoint_wave_id:
		return
	var seconds_before := float(DataRegistry.const_value("retry.seconds_before_wave", 50.0))
	if GameClock.now < float(earliest["launch_at"]) - seconds_before:
		return
	checkpoint_wave_id = earliest_id
	checkpoint_state = LevelSaveScript.new().capture(self)
	# 波前的档自己就是当前的存档点：它里面带着的“上一个存档点”不再往下套
	checkpoint_state.erase("checkpoint")
	LevelSaveScript.write(String(level.get("key", "")), checkpoint_state, "checkpoint", earliest_id)


## 友军主基地倒下时先问一句（V3-19B）：有存档点、并且存档点对应的那一波已经出发过（状态是
## active / retreating），就不发 level_ended，停住战场、弹“这一波没守住”的面板，返回 true。
## 没有存档点（第一波出发以前就倒了）、或者倒下和那一波无关（那一波已经打完），返回 false，照旧结算
func _offer_retry() -> bool:
	if checkpoint_state.is_empty() or checkpoint_wave_id.is_empty():
		return false
	var waves := enemy_wave_controller()
	if waves == null or not is_instance_valid(waves):
		return false
	var wave: Dictionary = waves.snapshot()["waves"].get(checkpoint_wave_id, {})
	if String(wave.get("state", "")) not in ["active", "retreating"]:
		return false
	awaiting_retry = true
	hud.close_rail()
	get_tree().paused = true
	hud.show_retry_panel("友军主基地被拆了（%s%s）" % [GameClock.format(float(wave["launch_at"])),
		" 的大波" if bool(wave.get("big", false)) else " 那一波"],
		GameClock.format(float(checkpoint_state.get("time", 0.0))))
	return true


## 面板上点了「放弃本局」（V3-19B）：面板收掉、解除暂停，走原来的失败结算（功勋照 12 的规矩入账，存档删掉）
func on_retry_give_up() -> void:
	if not awaiting_retry:
		return
	awaiting_retry = false
	get_tree().paused = false
	_end("defeat")


## 面板上点了「回到存档点重打」（V3-19B）：把存档点交给壳，壳用它重开一局；不结算功勋。
## 解除暂停、清掉旧场景都是壳的事
func on_retry_rollback() -> void:
	if not awaiting_retry or checkpoint_state.is_empty():
		return
	awaiting_retry = false
	# 这一局马上要被壳清掉了：从现在起不再看胜负、不再存档（免得清掉之前的那几拍又把自己判成输）
	ended = true
	EventBus.rollback_requested.emit(checkpoint_state.duplicate(true))


func _hall_gone(side_name: String) -> bool:
	var hall = _bases[side_name]["hall"]
	return not is_instance_valid(hall) or hall.dead


func _end(result: String) -> void:
	ended = true
	# 这一关结束了（赢了、放弃本局、或者没有存档点的失败）：删掉这一关的存档（V3-19B）
	LevelSaveScript.erase(String(level.get("key", "")))
	var waves := enemy_wave_controller()
	if waves != null:
		waves.shutdown()
	if sustain != null and is_instance_valid(sustain):
		sustain.finish_match()
	if is_instance_valid(blueprints):
		blueprints.finish_match()
	if wallet != null and is_instance_valid(wallet):
		wallet.finish_match()
	if item_loot != null and is_instance_valid(item_loot):
		item_loot.finish_match()
	if shops != null and is_instance_valid(shops):
		shops.finish_match()
	if skill_upgrades != null and is_instance_valid(skill_upgrades):
		skill_upgrades.finish_match()
	if ally_techs != null and is_instance_valid(ally_techs):
		ally_techs.finish_match()
	if expansions != null and is_instance_valid(expansions):
		expansions.finish_match()
	hud.close_rail()
	EventBus.level_ended.emit(result)


## 商品现价的倍率（V3-05，shops.price_of 用它）。V3-15 起读通用树的"商店便宜一成"（gen_3）：
## 买了就是表里的倍率，退了马上回原价，每次都读表
func shop_price_mult() -> float:
	if has_talent("gen_3"):
		return float(DataRegistry.talent_nodes.get("gen_3", {}).get("effect", {}).get("mult", 1.0))
	return 1.0


## 天赋树的一格买没买（V3-15）。V3-06 的卡池用它过滤带 talent 字段的卡，
## 08、09 的队友科技和 13 的雇佣兵也一样
func has_talent(key: String) -> bool:
	return SaveData.has_talent(key)


## 用一本升级书（V3-14）：买了和捡到都走这里。book_point 得一点技能点；
## book_random 从已学技能的卡里随机得一张（grant_book 自己发那张 card_taken），
## 池子空了退而给一点技能点。已经分出胜负、英雄没了或 skill_upgrades 无效返回 false
func use_book(book_key: String) -> bool:
	if ended or hero == null or not is_instance_valid(hero):
		return false
	if skill_upgrades == null or not is_instance_valid(skill_upgrades):
		return false
	var lines: Array = []
	if book_key == "book_random":
		var card_key: String = skill_upgrades.grant_book()
		if card_key != "":
			var card: Dictionary = DataRegistry.get_skill_upgrade(card_key)
			lines.append({"audience": "hero", "label": "随机升级", "text": "得到：%s" % String(card.get("name_cn", card_key))})
		else:
			lines.append({"audience": "hero", "label": "随机升级", "text": "能拿的卡都有了，改成技能点 +1"})
			lines.append_array(_book_point_lines())
	elif book_key == "book_point":
		lines.append_array(_book_point_lines())
	else:
		return false
	_books_used += 1
	EventBus.battle_feedback.emit({
		"kind": "book_used",
		"title": "用了升级书",
		"source_id": "book:%s:%d" % [book_key, _books_used],
		"world_pos": hero.global_position,
		"lines": lines,
	})
	return true


## 技能点书（和随机书的兜底）给一点技能点，前后值照 hero.gd 升级那张卡的写法取
func _book_point_lines() -> Array:
	var points_before: int = hero.skill_points
	hero.skill_points += 1
	return [{"audience": "hero", "label": "技能点", "before": float(points_before), "after": float(hero.skill_points),
		"delta": float(hero.skill_points - points_before), "unit": "点"}]


## 结算画面要的数字
func get_result_stats() -> Dictionary:
	var hero_level := 0
	var hero_name := ""
	if hero != null and is_instance_valid(hero):
		hero_level = hero.level
		hero_name = hero.stats.name_cn
	return {
		"time": GameClock.now,
		"hero_name": hero_name,
		"hero_level": hero_level,
		"kills": _kills_by_hero,
		"camps_cleared": camps_cleared_by(ally_player()),
		"camps_total": World.camps.size(),
		"wallet": wallet.snapshot() if wallet != null and is_instance_valid(wallet) else {},
		"cells_moved": hero.distance_moved / float(DataRegistry.meta.get("rules", {}).get("move_cell_px", 32)) if hero != null and is_instance_valid(hero) else 0.0,
		"next_key_level": _next_key_level(),
		"xp_to_key_level": _xp_to_next_key_level(),
		"lost_wave": _lost_wave_text(),
		"spent_self": int(wallet.snapshot().get("spent_on_self", 0)),
		"spent_ally": int(wallet.snapshot().get("spent_on_ally", 0)),
	}


## 下一个能学大招的等级；都到了返回 0
func _next_key_level() -> int:
	if hero == null or not is_instance_valid(hero):
		return 0
	for l in DataRegistry.hero_rules.get("ultimate_min_hero_level", []):
		if int(l) > hero.level:
			return int(l)
	return 0


func _xp_to_next_key_level() -> float:
	var next := _next_key_level()
	return maxf(0.0, hero.xp_for_level(next) - hero.xp) if next > 0 else -1.0


## 没守住的是哪一波（结算时还在场的那一波）。没有在场的就是空串
func _lost_wave_text() -> String:
	var waves = enemy_wave_controller()
	if waves == null:
		return ""
	var state: Dictionary = waves.snapshot()
	for id: String in state["waves"]:
		var wave: Dictionary = state["waves"][id]
		if wave["state"] in ["active", "retreating"]:
			return "%s 的大波" % GameClock.format(float(wave["launch_at"])) if bool(wave.get("big", false)) \
				else "%s 那波" % GameClock.format(float(wave["launch_at"]))
	return ""


func _on_unit_died(unit, killer) -> void:
	if killer == hero:
		_kills_by_hero += 1
	# 敌方前线英雄（V3-18）：掉一件流派装备，英雄（或他的召唤物）打死的另给经验。
	# 赏金不在这里给：钱包自己听 World.unit_died，wallet.hero_unit_keys 的判断管到
	if unit.stats != null and String(unit.stats.key) == "or_blademaster":
		var trophy: String = item_loot.roll_hero_trophy("blademaster:%d" % _blademasters_fallen)
		_blademasters_fallen += 1
		var lines: Array = []
		if trophy == "gold":
			wallet.add(int(DataRegistry.equipment_rules.get("overflow_gold", 40)), "item_overflow", true)
			lines.append({"audience": "hero", "label": "掉落", "text": "没有能用的装备，换成 %d 金" % int(DataRegistry.equipment_rules.get("overflow_gold", 40))})
		else:
			item_loot.drop(trophy, unit.global_position)
			lines.append({"audience": "hero", "label": "掉落", "text": "地上有一件：%s" % String(DataRegistry.get_equipment(trophy).get("name_cn", trophy))})
		if _is_hero_side(killer):
			var before := hero.xp
			hero.gain_xp(float(DataRegistry.const_value("wallet.hero_kill_xp", 300.0)))
			# 数字行要带 "unit"（哪怕是空串）：界面的 _valid_line 会把不带的整行悄悄丢掉（V3-18 收尾时从截图上发现的）
			lines.append({"audience": "hero", "label": "经验", "before": before, "after": hero.xp, "delta": hero.xp - before, "unit": ""})
		EventBus.battle_feedback.emit({"kind": "enemy_hero_down", "title": "剑圣倒下了", "source_id": "enemy_hero:" + str(_blademasters_fallen),
			"world_pos": unit.global_position, "priority": 2, "focus_map": true, "lines": lines})


## 击杀者是不是英雄这边（V3-18）：英雄本人，或者英雄的召唤物（和 _on_unit_damaged 里的判断一样）
func _is_hero_side(killer) -> bool:
	if killer == null or not is_instance_valid(killer):
		return false
	if killer == hero:
		return true
	return killer.get("stats") != null and killer.stats is UnitStats \
		and killer.stats.kind == "summon" and killer.player == ally_player()


## 伤害数字（PR9）：只显示和英雄有关的——英雄打出去的白色，英雄挨的红色。
## 全场都飘字太乱，而且一场会战几十个单位每秒都挨打
func _on_unit_damaged(unit, amount: float, source) -> void:
	if not is_instance_valid(unit) or amount < 1.0:
		return
	var hero_dealt: bool = source == hero
	# 英雄召唤的水元素打的也算英雄打的
	if not hero_dealt and source != null and is_instance_valid(source) \
			and source.get("stats") != null and source.stats is UnitStats \
			and source.stats.kind == "summon" and source.player == ally_player():
		hero_dealt = true
	if unit == hero:
		Fx.text(unit.global_position + Vector2(0.0, -unit.sprite_height() - 26.0), "-%d" % int(amount), Fx.BLOOD)
	elif hero_dealt:
		Fx.text(unit.global_position + Vector2(0.0, -unit.sprite_height() - 22.0), "-%d" % int(amount), Fx.DAMAGE)


## 守住大波的奖励（V3-10）：全歼一波大波，英雄不到保底等级直接补到那一级，
## 已经到了的给固定的一笔。小波全灭没有奖励也不发卡；英雄这时倒下的记一笔欠着
func _on_wave_cleared(wave_id: String, big: bool) -> void:
	if ended or not big:
		return
	if hero == null or not is_instance_valid(hero):
		return
	if hero.dead:
		_wave_clear_owed += 1
		return
	_grant_wave_clear(wave_id)


## 欠账的奖励等英雄复活（hero.respawned）再发
func _on_hero_respawned(_hero: Node) -> void:
	while _wave_clear_owed > 0:
		_wave_clear_owed -= 1
		_grant_wave_clear("")


## 发奖励：补经验、庆祝（金色圈 + 守住了！+ 音效）、发一张 wave_cleared 战报
func _grant_wave_clear(wave_id: String) -> void:
	var controller = enemy_wave_controller()
	var rules: Dictionary = controller.snapshot().get("clear_reward", {}) if controller != null else {}
	var floor_level := int(rules.get("floor_level", 6))
	var flat_xp := float(rules.get("flat_xp", 0.0))
	# 不到保底等级的：直接补到那一级；已经到了的：给固定的一笔
	var amount: float = maxf(0.0, hero.xp_for_level(floor_level) - hero.xp) if hero.level < floor_level else flat_xp
	var level_before: int = hero.level
	var xp_before: float = hero.xp
	var points_before: int = hero.skill_points
	hero.gain_xp(amount)
	var ally_hall = side("ally")["hall"]
	if is_instance_valid(ally_hall):
		Fx.ring(ally_hall.center(), 120.0, Fx.HOLY, 0.9)
	Fx.text(hero.global_position + Vector2(0.0, -hero.sprite_height() - 40.0), "守住了！", Fx.HOLY)
	Audio.play("camp")
	# 战报的行照清营卡那套（camp.gd 的 _hero_delta_lines）：先给经验再比
	var lines: Array = []
	if absf(hero.xp - xp_before) > 0.0001:
		lines.append({"audience": "hero", "label": "经验", "before": xp_before, "after": hero.xp,
			"delta": hero.xp - xp_before, "unit": "点"})
	if hero.level != level_before:
		lines.append({"audience": "hero", "label": "等级", "before": float(level_before), "after": float(hero.level),
			"delta": float(hero.level - level_before), "unit": "级"})
		lines.append({"audience": "hero", "label": "技能点", "before": float(points_before), "after": float(hero.skill_points),
			"delta": float(hero.skill_points - points_before), "unit": "点"})
	# 到了保底等级（大招的门槛）的那一下，提一句
	if level_before < floor_level and hero.level >= floor_level:
		lines.append({"audience": "hero", "label": "大招", "text": "可以学大招了"})
	EventBus.battle_feedback.emit({
		"kind": "wave_cleared",
		"title": "守住了 %s 的大波！" % GameClock.format(GameClock.now),
		"source_id": "wave_cleared:" + wave_id if wave_id != "" else "wave_cleared:owed",
		"world_pos": hero.global_position,
		"priority": 2,
		"lines": lines,
	})


## 调数值页面改了一个数值（EventBus.tuning_changed）。场上的单位、工人、英雄和两个 AI 在开局时
## 把参数抄了一份，这里让它们按新数据重算；关卡配置里写了的 AI 参数仍然优先。
## 建筑只把血量压到新上限内（别的用到时才读）；三选一建筑里完工时一次性加上的效果重新加一遍。
## path 是空串表示"全部恢复默认了"，处理方式一样
func _on_tuning_changed(_path: String) -> void:
	if ended or level.is_empty():
		return
	for u in World.units:
		if is_instance_valid(u):
			u.refresh_from_data()
	for b in World.buildings:
		if is_instance_valid(b):
			b.refresh_from_data()
	if blueprints != null and is_instance_valid(blueprints):
		blueprints.refresh_from_data()
	# 按兵种的队友科技（V3-09）是付钱那刻抄进单位修正里的，重套一遍才是"立刻生效"
	if ally_techs != null and is_instance_valid(ally_techs):
		ally_techs.refresh_from_data()
	# 技能卡的倍率是拿到时抄进英雄倍率表的，重新登记一遍才是"立刻生效"
	if skill_upgrades != null and is_instance_valid(skill_upgrades):
		skill_upgrades.refresh_from_data()
	var sides = level.get("sides", {})
	for side_name in ["ally", "enemy"]:
		var side_cfg: Dictionary = sides.get(side_name, {}) if sides is Dictionary else {}
		var side_base: Dictionary = side(side_name)
		for part in ["ai", "army"]:
			var brain = side_base.get(part)
			var values = side_cfg.get(part, {})
			if brain != null and is_instance_valid(brain) and values is Dictionary:
				brain.refresh_from_data()
				brain.apply_overrides(values)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("debug_grid"):
		ground.toggle_grid()
