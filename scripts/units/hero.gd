extends "res://scripts/units/unit.gd"
## 英雄：在单位的基础上多了经验、升级、技能、复活。玩家只控制这一个单位。
##
## 升级：附近的友军杀死敌人，英雄就拿到经验（在 world.gd 里发）。经验够了自动升级：
##       血量上限、法力上限、护甲、攻击按成长涨，并得到 1 个技能点。
## 技能：每个英雄 4 个技能，顺序对应 Q W E R。用技能点学，普通技能最多 5 级，
##       大招 6 / 11 / 16 级才能学。学会之后按对应的键施放。效果在 scripts/skills/skill_effects.gd。
## 复活：死亡后等一会儿，在己方的祭坛（没有就在主基地）复活。不像普通单位那样消失。

signal xp_gained(amount: float, total: float)
signal skill_cast(index: int)
signal skill_learned(index: int)
signal respawned(hero: Node)

const SkillRuntimeScript := preload("res://scripts/skills/skill_runtime.gd")
const SkillEffectsScript := preload("res://scripts/skills/skill_effects.gd")
const SkillLinks := preload("res://scripts/skills/skill_links.gd")   # 联动卡（V5-01）：施放暴风雪时通知它
const HeroItemsScript := preload("res://scripts/units/hero_items.gd")
const Fx := preload("res://scripts/fx/fx.gd")
const BuildingScript := preload("res://scripts/buildings/building.gd")
const UnitScript := preload("res://scripts/units/unit.gd")

const FOLLOW_DISTANCE := 200.0      # 召唤物离英雄超过这么远就跟上来
const MIN_RESPAWN_SECONDS := 3.0    # 复活时间最短这么多（天赋减不到比它更短）
const MIRROR_STATS := ["max_hp", "armor", "attack_damage", "hp_regen", "move_speed"]   # 镜像卡：水元素继承英雄装备的这几项

var hero_stats: HeroStats
var level: int = 1
var xp: float = 0.0
var skill_points: int = 0
var strength: float = 0.0
var agility: float = 0.0
var intelligence: float = 0.0
var skills: Array = []              # 四个 SkillRuntime，顺序对应 Q W E R
var summons: Array = []             # 自己召唤出来、还活着的单位
var items: HeroItemsScript          # 6 格物品栏（V3-04），setup() 末尾建好
var respawn_seconds: float = 0.0    # 这次要等多久
var respawn_bonus_seconds: float = 0.0   # 局外天赋对复活时间的修正（负数 = 更快），main.gd 开局设置

var _respawn_left: float = -1.0
var _channel: Dictionary = {}       # 正在引导的技能（暴风雪的几波）
var _delegated: Array = []          # 不站着引导的暴风雪（水元素代放的金卡、联动卡免费放的）：英雄不用站着，波照常落；可以同时好几轮
var _recast: Dictionary = {}        # "再放一次"窗口（金卡"二次震击"）：{"index": 技能序号, "until": 到期时间}
var _freeze_frozen: Array = []      # 深度冰冻（金卡）：这次施法里冻过的敌人，引导 / 代放开始时清空
var _split_children: Array = []     # 分裂（金卡）生出来的小水元素，它们死了不再分裂
var link_warp_until: float = -1.0   # 时间扭曲（V5-04）：到这个游戏时间为止，暴风雪和召唤水元素不看冷却、放了也不进冷却
var _summon_timer: float = 0.0
var _spawn_pos := Vector2.ZERO
# 三围里有多少是升级长出来的（_growth）、多少是额外加的（_bonus：天赋、装备、营地奖励）。
# 平时只是跟着记；调数值页面改了英雄数据后 refresh_from_data() 靠它们重算，成长和加成都不会丢
var _growth := {"str": 0.0, "agi": 0.0, "int": 0.0}
var _bonus := {"str": 0.0, "agi": 0.0, "int": 0.0}
# 技能倍率表（V3-04）：{来源名: {技能 key: {项目: 倍率}}}。装备登记在 "items" 名下，06 的技能卡接着用
var _skill_mods: Dictionary = {}


# ---------------------------------------------------------------------------
# 生命周期
# ---------------------------------------------------------------------------

## 生成之后、加入场景树之前调用。stats_key 要是 data/heroes.json 里有的英雄
func setup(stats_key: String, owner_player: PlayerState) -> void:
	super.setup(stats_key, owner_player)
	if not DataRegistry.heroes.has(stats_key):
		push_error("data/heroes.json 里没有英雄: %s" % stats_key)
		return
	hero_stats = DataRegistry.heroes[stats_key]
	var rules: Dictionary = DataRegistry.hero_rules
	strength = hero_stats.strength
	agility = hero_stats.agility
	intelligence = hero_stats.intelligence
	skills = []
	for key in hero_stats.skills:
		var s: SkillRuntimeScript = SkillRuntimeScript.new(DataRegistry.get_skill(key))
		s.bind(self)   # 耗蓝、冷却按英雄身上的技能倍率表算（06 的技能卡会登记进去）
		skills.append(s)
	skill_points = int(rules.get("start_skill_points", 1))
	_refresh_bases()
	hp = max_hp()
	mana = max_mana()
	# 每秒回血是装备加出来的属性（恢复戒指），基础值 0；父类的属性表里只有 mana_regen
	modifiers.set_base("hp_regen", 0.0)
	items = HeroItemsScript.new()
	items.setup(self)


func _ready() -> void:
	_spawn_pos = global_position
	World.unit_died.connect(_on_unit_died)
	World.unit_spell_cast.connect(_on_unit_spell_cast)
	super._ready()


## 死了以后不释放，每帧只更新召唤物和复活时间
func _physics_process(delta: float) -> void:
	if dead:
		_tick_summons(delta)
		if _respawn_left > 0.0:
			_respawn_left -= delta
			if _respawn_left <= 0.0:
				_respawn()
		return
	super._physics_process(delta)


func _tick_common(delta: float) -> void:
	# 每秒回血（恢复戒指）在父类里按帧结算，召唤物也一样有
	super._tick_common(delta)
	for s in skills:
		s.tick(delta)
	# "再放一次"的窗口到点没放第二下：从这一刻起进正常冷却
	if not _recast.is_empty() and GameClock.now >= float(_recast.get("until", 0.0)):
		var recast_index := int(_recast.get("index", -1))
		_recast.clear()
		if recast_index >= 0 and recast_index < skills.size():
			skills[recast_index].start_cooldown()
	_tick_channel()
	_tick_delegated()
	_tick_aura(delta)
	_tick_summons(delta)
	_tick_summon_links()


func _tick_state(delta: float) -> void:
	if _channel.is_empty():
		super._tick_state(delta)


# ---------------------------------------------------------------------------
# 指令与引导
# ---------------------------------------------------------------------------

func issue_move(dest: Vector2) -> void:
	_channel.clear()
	super.issue_move(dest)


func issue_attack_move(dest: Vector2) -> void:
	_channel.clear()
	super.issue_attack_move(dest)


func issue_attack(target: Node) -> void:
	if _target_valid(target):
		_channel.clear()
		super.issue_attack(target)


func stop() -> void:
	_channel.clear()
	super.stop()


func hold_position() -> void:
	_channel.clear()
	super.hold_position()


func teleport_to(pos: Vector2) -> void:
	_channel.clear()
	super.teleport_to(pos)


func apply_stun(duration: float) -> void:
	if duration > 0.0:
		_channel.clear()
	super.apply_stun(duration)


# ---------------------------------------------------------------------------
# 经验与升级
# ---------------------------------------------------------------------------

## 到第 l 级需要的累计经验（表在 constants.json 的 hero.xp_table）
func xp_for_level(l: int) -> float:
	var table: Array = DataRegistry.const_value("hero.xp_table", [0])
	return float(table[clampi(l - 1, 0, table.size() - 1)])


func max_level() -> int:
	return int(DataRegistry.const_value("hero.max_level", 20))


## 离下一级还差多少经验；已经满级返回 0
func xp_to_next_level() -> float:
	if level >= max_level():
		return 0.0
	return maxf(0.0, xp_for_level(level + 1) - xp)


func gain_xp(amount: float, suppress_level_feedback: bool = false) -> void:
	if dead or amount <= 0.0 or level >= max_level():
		return
	var level_before: int = level
	var skill_points_before: int = skill_points
	var max_hp_before: float = max_hp()
	var max_mana_before: float = max_mana()
	var attack_before: float = modifiers.get_value("attack_damage")
	var armor_before: float = get_armor()
	xp += amount
	xp_gained.emit(amount, xp)
	while level < max_level() and xp >= xp_for_level(level + 1):
		_level_up()
	# 清营引起的一次性经验由营地事务合并（suppress_level_feedback = true），这里不重复发
	if not suppress_level_feedback and level != level_before:
		var lines: Array = [
			{"audience": "hero", "label": "等级", "before": float(level_before), "after": float(level), "delta": float(level - level_before), "unit": "级"},
			{"audience": "hero", "label": "技能点", "before": float(skill_points_before), "after": float(skill_points), "delta": float(skill_points - skill_points_before), "unit": "点"},
		]
		var max_hp_now: float = max_hp()
		if absf(max_hp_now - max_hp_before) > 0.0001:
			lines.append({"audience": "hero", "label": "最大生命", "before": max_hp_before, "after": max_hp_now, "delta": max_hp_now - max_hp_before, "unit": ""})
		var max_mana_now: float = max_mana()
		if absf(max_mana_now - max_mana_before) > 0.0001:
			lines.append({"audience": "hero", "label": "最大法力", "before": max_mana_before, "after": max_mana_now, "delta": max_mana_now - max_mana_before, "unit": ""})
		var attack_now: float = modifiers.get_value("attack_damage")
		if absf(attack_now - attack_before) > 0.0001:
			lines.append({"audience": "hero", "label": "攻击", "before": attack_before, "after": attack_now, "delta": attack_now - attack_before, "unit": ""})
		var armor_now: float = get_armor()
		if absf(armor_now - armor_before) > 0.0001:
			lines.append({"audience": "hero", "label": "护甲", "before": armor_before, "after": armor_now, "delta": armor_now - armor_before, "unit": ""})
		EventBus.battle_feedback.emit({
			"kind": "hero_level",
			"title": "%s 升到 %d 级" % [stats.name_cn, level],
			"source_id": "hero:%s" % stats.key,
			"world_pos": global_position,
			"lines": lines,
		})


func _level_up() -> void:
	var rules: Dictionary = DataRegistry.hero_rules
	level += 1
	skill_points += int(rules.get("points_per_level", 1))
	strength += hero_stats.strength_growth
	agility += hero_stats.agility_growth
	intelligence += hero_stats.intelligence_growth
	_growth["str"] += hero_stats.strength_growth
	_growth["agi"] += hero_stats.agility_growth
	_growth["int"] += hero_stats.intelligence_growth
	var hp_gain := hero_stats.strength_growth * float(rules.get("hp_per_str", 25))
	_refresh_bases()
	# 升级长出来的那部分血量直接回满
	hp = minf(max_hp(), hp + hp_gain)
	# 金圈扩散 + 一行"升级！"（PR9）
	Fx.ring(global_position, 72.0, Fx.HOLY, 0.6)
	Fx.text(global_position + Vector2(0.0, -64.0), "升级！", Fx.HOLY)
	EventBus.hero_leveled_up.emit(self, level)


## 按当前三围重算血量上限、法力上限、护甲、攻击。升级和生成时各调用一次
func _refresh_bases() -> void:
	var rules: Dictionary = DataRegistry.hero_rules
	var hp_per_str := float(rules.get("hp_per_str", 25))
	var mana_per_int := float(rules.get("mana_per_int", 15))
	var armor_per_agi := float(rules.get("armor_per_agi", 0.3))
	modifiers.set_base("max_hp", hero_stats.base_hp + strength * hp_per_str)
	modifiers.set_base("max_mana", hero_stats.base_mana + intelligence * mana_per_int)
	modifiers.set_base("armor", hero_stats.base_armor + (agility - hero_stats.agility) * armor_per_agi)
	# 主属性每比 1 级时高 1 点，攻击 +1
	var primary_now: float = _primary_value(strength, agility, intelligence)
	var primary_base: float = _primary_value(hero_stats.strength, hero_stats.agility, hero_stats.intelligence)
	var base_damage := (stats.damage_min + stats.damage_max) * 0.5
	modifiers.set_base("attack_damage", base_damage + primary_now - primary_base)


func _primary_value(s: float, a: float, i: float) -> float:
	match hero_stats.primary:
		"agi":
			return a
		"int":
			return i
		_:
			return s


## 额外的属性点（营地奖励用，以后的装备也走这里）。血量和法力按现在的比例跟着涨
func add_bonus_stats(s: float, a: float, i: float) -> void:
	if dead:
		return
	var hp_ratio := hp / max_hp()
	var mana_ratio := mana / max_mana()
	strength += s
	agility += a
	intelligence += i
	_bonus["str"] += s
	_bonus["agi"] += a
	_bonus["int"] += i
	_refresh_bases()
	hp = maxf(1.0, hp_ratio * max_hp())
	mana = mana_ratio * max_mana()
	overlay.queue_redraw()


## 调数值页面改了英雄的数据之后按新数值重算（见 unit.gd 的 refresh_from_data）。
## 三围 = 数据表里的初始值 + 升级长出来的 + 额外加的；血量、法力、护甲、攻击由三围算出来，跟着一起变。
## 死了的英雄不处理，复活时自然用新值
func refresh_from_data() -> void:
	if dead or hero_stats == null:
		return
	strength = hero_stats.strength + float(_growth["str"]) + float(_bonus["str"])
	agility = hero_stats.agility + float(_growth["agi"]) + float(_bonus["agi"])
	intelligence = hero_stats.intelligence + float(_growth["int"]) + float(_bonus["int"])
	super.refresh_from_data()
	# 父类按单位表重算了血量上限和护甲；英雄这两项要按三围算
	_refresh_bases()
	hp = minf(hp, max_hp())
	mana = minf(mana, max_mana())
	overlay.queue_redraw()
	# 装备的数值也按新底表重算（调数值页面改了装备的数，英雄身上立刻跟着变）
	if items != null:
		items.apply_all()


# ---------------------------------------------------------------------------
# 技能倍率与物品栏（V3-04）
# ---------------------------------------------------------------------------

## 登记一个来源对各个技能的倍率。mods 形如 {技能 key: {项目: 倍率}}。同名的再登记就是覆盖
func set_source_mods(source: String, mods: Dictionary) -> void:
	_skill_mods[source] = mods


## 某个技能某一项目的总倍率：把所有来源的乘起来。没人加过返回 1.0
func skill_mod(skill_key: String, stat: String) -> float:
	var result := 1.0
	for mods in _skill_mods.values():
		var stat_mods: Dictionary = mods.get(skill_key, {})
		if stat_mods.is_empty():
			continue
		result *= float(stat_mods.get(stat, 1.0))
	return result


## 技能现在的范围半径（数据里的 radius_px 乘上范围倍率）
func skill_radius(data: SkillData) -> float:
	return data.radius_px * skill_mod(data.key, "radius_mult")


## 不是倍率的项目（数量、护甲类型、引导时长、slow 这些参数）：先看来源 "cards"，
## 卡优先于别的来源；都没有登记过返回 null
func skill_value(skill_key: String, stat: String) -> Variant:
	var value = (_skill_mods.get("cards", {}) as Dictionary).get(skill_key, {}).get(stat)
	if value != null:
		return value
	for source in _skill_mods:
		if source == "cards":
			continue
		value = (_skill_mods[source] as Dictionary).get(skill_key, {}).get(stat)
		if value != null:
			return value
	return null


## 某个技能的开关：所有来源登记的 "flags" 并起来（去重，顺序按登记的先后）
func skill_flags(skill_key: String) -> Array:
	var result: Array = []
	for source in _skill_mods:
		var flags: Array = (_skill_mods[source] as Dictionary).get(skill_key, {}).get("flags", [])
		for flag in flags:
			if not result.has(flag):
				result.append(flag)
	return result


# ---------------------------------------------------------------------------
# 学技能
# ---------------------------------------------------------------------------

func skill_count() -> int:
	return skills.size()


func skill_level(index: int) -> int:
	return skills[index].level if index >= 0 and index < skills.size() else 0


func skill_data(index: int) -> SkillData:
	return skills[index].data


func skill_runtime(index: int) -> SkillRuntimeScript:
	return skills[index]


func _skill_index(key: String) -> int:
	for i in skills.size():
		if skills[i].data.key == key:
			return i
	return -1


## 能不能学（或升级）这个技能
func can_learn(index: int) -> bool:
	if dead or skill_points <= 0 or index < 0 or index >= skills.size():
		return false
	var s: SkillRuntimeScript = skills[index]
	if s.level >= s.data.level_count():
		return false
	return level >= s.data.min_hero_level(s.level + 1)


## 不能学的原因，给界面显示用
func cannot_learn_reason(index: int) -> String:
	if index < 0 or index >= skills.size():
		return "没有这个技能"
	var s: SkillRuntimeScript = skills[index]
	if s.level >= s.data.level_count():
		return "已经满级"
	if skill_points <= 0:
		return "没有技能点"
	if level < s.data.min_hero_level(s.level + 1):
		return "%d 级才能学" % s.data.min_hero_level(s.level + 1)
	return ""


## 学一级。成功返回 true
func learn_skill(index: int) -> bool:
	if not can_learn(index):
		return false
	skill_points -= 1
	skills[index].level_up()
	skill_learned.emit(index)   # 每花一点技能点，技能卡（main.skill_upgrades）就抽一次三选一
	return true


# ---------------------------------------------------------------------------
# 施放技能
# ---------------------------------------------------------------------------

## 目标被拒绝时的提示：地面点和敌人都受射程限制，群体传送可以选任意距离的己方单位或建筑
func _target_reason(data: SkillData, target_pos: Vector2, target) -> String:
	match data.target:
		"enemy":
			if typeof(target) != TYPE_OBJECT or not is_instance_valid(target) or not (target is UnitScript) \
					or target.dead or target.player == null or not World.is_hostile(player, target.player):
				return "要点一个敌方单位"
			target_pos = target.global_position
		"ally":
			# 天涯咫尺（V5-04）：群体传送可以落在地图上任意一点，没点中己方单位或建筑时看点的位置
			if skill_flags(data.key).has("free_landing") and target_pos.is_finite() \
					and (typeof(target) != TYPE_OBJECT or not is_instance_valid(target)):
				return "" if PathGrid.rect.has_point(target_pos) else "目标在地图外"
			if typeof(target) != TYPE_OBJECT or not is_instance_valid(target) \
					or not (target is UnitScript or target is BuildingScript) or target.dead or target.player != player:
				return "要点一个己方单位或建筑"
			return ""
		"none":
			return ""
		"point":
			pass
		_:
			return "目标无效"
	if not target_pos.is_finite():
		return "目标无效"
	# 水元素代放（金卡）：落点改看活着的水元素，不再看英雄自己的施法距离
	if skill_flags(data.key).has("delegate_cast"):
		var summon = _nearest_living_summon(target_pos)
		if summon == null:
			return "没有水元素，放不出来"
		var delegate_radius = skill_value(data.key, "delegate_radius")
		var limit: float = float(delegate_radius) if delegate_radius != null else 0.0
		return "落点要在水元素附近" if target_pos.distance_to(summon.global_position) > limit else ""
	# 施法距离吃"远掷"这类倍率
	return "距离不够" if data.range_px > 0.0 \
		and global_position.distance_to(target_pos) > data.range_px * skill_mod(data.key, "range_mult") else ""


func can_cast(index: int, target_pos: Vector2 = Vector2.ZERO, target = null) -> bool:
	return cannot_cast_reason(index, target_pos, target).is_empty()


## 不能放的原因，给界面显示用
func cannot_cast_reason(index: int, target_pos: Variant = null, target = null) -> String:
	if index < 0 or index >= skills.size():
		return "没有这个技能"
	if dead:
		return "英雄已倒下"
	if is_stunned():
		return "正在眩晕"
	var s: SkillRuntimeScript = skills[index]
	if not s.is_learned():
		return "还没学"
	# "再放一次"的窗口里，冷却那一条不算数（第一次放本来就没进冷却，这是双保险）。
	# 时间扭曲的窗口里也不算数（V5-04）
	if not s.is_ready() and not _recast_open(index) and not warp_open(s.data.key):
		return "冷却中 %.0f 秒" % s.cooldown_left
	if mana < s.mana_cost():
		return "法力不够"
	if s.data.target == "passive":
		return "被动技能"
	# 水元素代放（金卡）：没有活着的水元素就放不出来（落点限制在 _target_reason 里）
	if skill_flags(s.data.key).has("delegate_cast") and _nearest_living_summon(global_position) == null:
		return "没有水元素，放不出来"
	if target_pos == null and target == null:
		return ""
	return _target_reason(s.data, target_pos if target_pos is Vector2 else Vector2.INF, target)


## 施放。target_pos 是地面点，target 是选中的单位或建筑。成功返回 true（法力已扣，冷却已开始）
func cast_skill(index: int, target_pos: Vector2 = Vector2.ZERO, target = null) -> bool:
	if not can_cast(index, target_pos, target):
		return false
	_channel.clear()
	var s: SkillRuntimeScript = skills[index]
	mana -= s.mana_cost()
	# "再放一次"（金卡"二次震击"）：第一次放不进冷却，开一个窗口；
	# 窗口里再放是第二下，伤害乘卡上的倍率，放完进正常冷却
	var recast_mult := 1.0
	if skill_flags(s.data.key).has("recast"):
		if _recast_open(index):
			var mult = skill_value(s.data.key, "recast_mult")
			recast_mult = float(mult) if mult != null else 1.0
			_recast.clear()
			s.start_cooldown()
		else:
			var seconds = skill_value(s.data.key, "recast_seconds")
			_recast = {"index": index, "until": GameClock.now + (float(seconds) if seconds != null else 0.0)}
	# 时间扭曲的窗口里（V5-04）暴风雪和召唤水元素放了不进冷却，窗口过了也是好的
	elif not warp_open(s.data.key):
		s.start_cooldown()
	note_combat()   # 成功施法（含发起引导技能）刷新脱战时间（V2-02）
	SkillEffectsScript.apply(self, s.data, s.level, target_pos, target, recast_mult)
	# 联动卡认"施放"（设计文档第 3 节）：水元素代放也算，因为那一下还是玩家放的。
	# 联动卡免费放的暴风雪不走这里（hero.start_free_blizzard），不会自己触发自己
	if s.data.key == "blizzard":
		SkillLinks.on_blizzard_cast(self, target_pos)
	skill_cast.emit(index)
	return true


## "再放一次"的窗口现在是否有效：是这个技能的、还没过点（第二下放完窗口就清掉了）
func _recast_open(index: int) -> bool:
	return not _recast.is_empty() and int(_recast.get("index", -1)) == index \
		and GameClock.now < float(_recast.get("until", 0.0))


## 冷却还剩几秒。时间扭曲的窗口里（V5-04）暴风雪和召唤水元素算不冷却（技能按钮和 skill_text() 都用这个）
func cooldown_left(index: int) -> float:
	if index >= 0 and index < skills.size() and warp_open(skills[index].data.key):
		return 0.0
	return skills[index].cooldown_left if index >= 0 and index < skills.size() else 0.0


## 时间扭曲的窗口（V5-04）现在对这个技能是否有效：窗口还没过，而且是窗口管的那两个技能之一
func warp_open(skill_key: String) -> bool:
	return GameClock.now < link_warp_until and SkillLinks.WARP_SKILLS.has(skill_key)


## 原地开始引导：每 wave_interval 秒在 center 放一波，共 waves 波
func start_channel(data: SkillData, skill_level_value: int, center: Vector2) -> void:
	stop()
	_freeze_frozen.clear()   # 深度冰冻：一次施法每个敌人只冻一次，名单重新记
	_channel = {
		"data": data,
		"level": skill_level_value,
		"center": center,
		"left": blizzard_waves(data, skill_level_value),
		"next": GameClock.now,
	}


func channel_count() -> int:
	return 0 if _channel.is_empty() else 1


## 这一轮暴风雪一共几波：数据里的波数加上联动卡加的（"无尽风雪"），至少 1 波
func blizzard_waves(data: SkillData, skill_level_value: int) -> int:
	return SkillLinks.blizzard_waves(self, data, skill_level_value)


func _tick_channel() -> void:
	var now := GameClock.now
	if _channel.is_empty() or now < float(_channel["next"]):
		return
	var data: SkillData = _channel["data"]
	var skill_level: int = _channel["level"]
	var center: Vector2 = _channel["center"]
	_channel["left"] = int(_channel["left"]) - 1
	if int(_channel["left"]) <= 0:
		_channel.clear()
	else:
		# 下一波按"上一波原定的时刻 + 间隔"排，节拍不会一帧一帧往后漂；
		# 卡了一下已经过了点，就从现在起算（不连着补波）
		_channel["next"] = maxf(float(_channel["next"]) + _wave_interval(data, skill_level), now)
	SkillEffectsScript.blizzard_wave(self, data, skill_level, center)


## 还活着的水元素里离 pos 最近的那个；一个都没有返回 null
func _nearest_living_summon(pos: Vector2):
	var nearest = null
	var best := INF
	for s in summons:
		if not is_instance_valid(s) or s.dead:
			continue
		var d: float = s.global_position.distance_to(pos)
		if d < best:
			best = d
			nearest = s
	return nearest


## 暴风雪波与波的间隔：拿了"快速引导"卡（channel_seconds 取值）就按它除以（波数 − 1），
## 没有用数据里的 wave_interval
func _wave_interval(data: SkillData, skill_level_value: int) -> float:
	var p := data.params(skill_level_value)
	var channel_seconds = skill_value(data.key, "channel_seconds")
	if channel_seconds != null:
		var waves := maxi(1, int(p.get("waves", 1)))
		if waves > 1:
			return float(channel_seconds) / float(waves - 1)
	return float(p.get("wave_interval", 0.25))


## 水元素代放（金卡"水元素代放"）：英雄不站着引导，几波冰雨按同样的节奏落在目标点，
## 伤害来源仍是英雄。不被移动、攻击、眩晕清掉（那些清的是 _channel）
func start_delegated_blizzard(data: SkillData, skill_level_value: int, center: Vector2) -> void:
	_freeze_frozen.clear()   # 深度冰冻：代放也算一次施法，名单重新记
	_delegated.append(_new_blizzard_run(data, skill_level_value, center, 1.0))


## 联动卡免费放一轮完整的暴风雪（V5-01）：按暴风雪现在的等级和英雄身上的卡算，不耗蓝、不进冷却、
## 不用站着引导。它算"落下"不算"施放"：不走 cast_skill()，所以认施放的卡（暴雪唤潮）不会被它触发，
## 卡和卡之间不会无限循环。damage_mult 是这一轮额外的伤害倍率。暴风雪没学返回 false
func start_free_blizzard(center: Vector2, damage_mult: float = 1.0) -> bool:
	var index := _skill_index("blizzard")
	if index < 0 or skills[index].level <= 0:
		return false
	_delegated.append(_new_blizzard_run(skills[index].data, skills[index].level, center, damage_mult))
	return true


func _new_blizzard_run(data: SkillData, skill_level_value: int, center: Vector2, damage_mult: float) -> Dictionary:
	return {
		"data": data,
		"level": skill_level_value,
		"center": center,
		"left": blizzard_waves(data, skill_level_value),
		"next": GameClock.now,
		"mult": damage_mult,
	}


## 正在进行的、不站着引导的暴风雪有几轮
func delegated_count() -> int:
	return _delegated.size()


func _tick_delegated() -> void:
	var now := GameClock.now
	# 这一帧到点的几轮：先从名单里摘出来再放。放的中间名单变了（英雄倒下清空、别的卡又加一轮）也不乱
	var due: Array = []
	for i in range(_delegated.size() - 1, -1, -1):
		if now >= float(_delegated[i]["next"]):
			due.append(_delegated[i])
			_delegated.remove_at(i)
	for run in due:
		var data: SkillData = run["data"]
		var skill_level: int = run["level"]
		if int(run["left"]) > 1:
			# 还没放完：下一波按"上一波原定的时刻 + 间隔"排，节拍不会一帧一帧往后漂；
			# 卡了一下已经过了点，就从现在起算（不连着补波）
			run["next"] = maxf(float(run["next"]) + _wave_interval(data, skill_level), now)
			run["left"] = int(run["left"]) - 1
			_delegated.append(run)
		# 水元素中途死了，剩下的波照样落
		SkillEffectsScript.blizzard_wave(self, data, skill_level, run["center"], float(run["mult"]))


## 联动卡召出来的水元素（V5-01）：按召唤水元素现在的等级和数据算，血量和攻击再乘 scale
## （暴雪唤潮是减半）。存活时间默认和普通的一样（技能的数据乘"悠长"的倍率），seconds 大于 0 就用它的。
## 站的位置找空位放（会对齐到格子中心）。没学召唤水元素返回 null
func spawn_link_summon(pos: Vector2, scale: float, seconds: float = -1.0):
	var index := _skill_index("water_elemental")
	if index < 0 or skills[index].level <= 0:
		return null
	var water: SkillRuntimeScript = skills[index]
	var p := water.data.params(water.level)
	var duration: float = seconds if seconds > 0.0 else float(p.get("duration", 60.0)) * skill_mod(water.data.key, "duration_mult")
	var radius: float = float(DataRegistry.get_unit(water.data.summon_key).radius)
	return SkillEffectsScript.spawn_summon(self, water.data.summon_key, int(p.get("summon_level", 1)),
		World.find_free_spot(pos, radius), duration, scale)


## 深度冰冻（金卡）：记下 u 这次施法已经冻过。返回 true = 之前已经冻过（不要再冻）。
## 名单在引导开始 / 代放开始时清空，所以一次施法里同一个敌人只冻一次
func note_freeze(u) -> bool:
	if not is_instance_valid(u) or _freeze_frozen.has(u):
		return true
	_freeze_frozen.append(u)
	return false


# ---------------------------------------------------------------------------
# 被动技能
# ---------------------------------------------------------------------------

## 辉煌光环：周围的友军（包括英雄自己）回魔。每帧结算。
## 卡：光环增效乘回蓝倍率，秒表给英雄自己再乘一层，扩大范围 / 聚力乘范围，
## 法力潮汐给圈里会自动施法的友军一成耗蓝折扣（限时修正每帧续一次）
func _tick_aura(delta: float) -> void:
	var index := _skill_index("brilliance_aura")
	if index < 0 or skills[index].level == 0:
		return
	var data: SkillData = skills[index].data
	var radius := skill_radius(data)
	var rate := float(skills[index].params().get("mana_regen", 0.0)) * skill_mod(data.key, "mana_regen_mult")
	var self_rate := rate * skill_mod(data.key, "self_regen_mult")
	var tide_mult = skill_value(data.key, "ally_mana_mult")
	for u in UnitGrid.query(global_position, radius):
		if u.dead or u.player == null or u.player.team != player.team:
			continue
		if u.global_position.distance_to(global_position) > radius:
			continue
		if tide_mult != null and u != self and not u.stats.abilities.is_empty():
			u.add_timed_modifier("mana_tide", "mana_cost_mult", 0.0, float(tide_mult), 0.3)
		if u.max_mana() > 0.0 and u.mana < u.max_mana():
			u.mana = minf(u.max_mana(), u.mana + (self_rate if u == self else rate) * delta)


## 重击：普通攻击命中时有一定几率额外伤害并眩晕。覆盖了单位的攻击流程。
## 卡：加重 / 破甲乘伤害倍率（04 接的），延长乘眩晕倍率，重碾在几率上加一截
func _perform_attack() -> void:
	super._perform_attack()
	var index := _skill_index("bash")
	if index < 0 or skills[index].level == 0:
		return
	var target = attack_target
	if not _target_valid(target) or target is BuildingScript:
		return
	var p: Dictionary = skills[index].params()
	if World.rng.randf() >= _bash_chance(p):
		return
	target.take_damage(float(p.get("damage", 0.0)) * skill_mod("bash", "damage_mult"), self, "spell", true)
	if is_instance_valid(target) and not target.dead:
		target.apply_stun(float(p.get("stun", 1.0)) * skill_mod("bash", "stun_mult"))


## 重击这一击的触发几率：数据里的 chance 加上卡（重碾）的 chance_add，最大 1.0
func _bash_chance(p: Dictionary) -> float:
	var add = skill_value("bash", "chance_add")
	return minf(float(p.get("chance", 0.0)) + (float(add) if add != null else 0.0), 1.0)


## 召唤物离得太远就叫回来。每 0.5 秒看一次
func _tick_summons(delta: float) -> void:
	_summon_timer -= delta
	if _summon_timer > 0.0:
		return
	_summon_timer = 0.5
	for i in range(summons.size() - 1, -1, -1):
		var s = summons[i]
		if not is_instance_valid(s) or s.dead:
			_split_dead_summon(s)
			summons.remove_at(i)
			continue
		if s.is_attacking() or dead:
			continue
		# 紫罗兰之门在队友身旁冒出来的小水元素站在原地，不叫回来（V5-03）
		if s.summon_stays:
			continue
		if s.global_position.distance_to(global_position) > FOLLOW_DISTANCE:
			s.issue_move(global_position + Vector2.from_angle(TAU * float(i % 3) / 3.0) * 60.0)
	# 授能光环（金卡"授能"）：活着的水元素给身边的同阵营普通单位和工人加移速（不含英雄自己），
	# 每 0.5 秒续一次，走出范围 0.8 秒后自动失效
	if not skill_flags("water_elemental").has("summon_haste_aura"):
		return
	var aura = skill_value("water_elemental", "haste_aura")
	if not (aura is Dictionary):
		return
	var radius := float(aura.get("radius", 250.0))
	var mult := float(aura.get("move_speed_mult", 1.0))
	for s in summons:
		if not is_instance_valid(s) or s.dead:
			continue
		for u in UnitGrid.query(s.global_position, radius):
			if u == self or u.dead or u.player == null or u.player.team != player.team:
				continue
			if u.global_position.distance_to(s.global_position) > radius:
				continue
			u.add_timed_modifier("haste:%d" % s.get_instance_id(), "move_speed", 0.0, mult, 0.8)


## 分裂（金卡"分裂"）：水元素刚死、又不是分裂出来的小的，就在原地生出几个小的，
## 血量、攻击各乘卡上的倍率，剩下的存活时间照旧。小的记进 _split_children，死了不再分裂
func _split_dead_summon(dead_summon) -> void:
	if dead_summon == null or not is_instance_valid(dead_summon):
		return
	if not skill_flags("water_elemental").has("split_on_death") or _is_split_child(dead_summon):
		return
	var split = skill_value("water_elemental", "split")
	if not (split is Dictionary):
		return
	var split_dict: Dictionary = split
	var count := maxi(1, int(split_dict.get("count", 2)))
	# 剩下的存活时间照旧：抄死掉那个的。到了时间自己消失的不算“死亡”，不分裂
	# （它的 timed_life_until 已经清成 -1，分出来的小的一生下来就到点，只剩两声白响）
	var left: float = maxf(0.0, dead_summon.timed_life_until - GameClock.now) \
		if dead_summon.timed_life_until > 0.0 else 0.0
	if left <= 0.0:
		return
	for j in count:
		var unit = SkillEffectsScript.spawn_summon_unit(self, dead_summon.stats.key, dead_summon.global_position,
			dead_summon.summon_hp_scale * float(split_dict.get("hp_mult", 1.0)),
			dead_summon.summon_damage_scale * float(split_dict.get("damage_mult", 1.0)), left)
		_split_children.append(unit)
		Fx.burst(dead_summon.global_position, Fx.ICE, 8, 0.4, 40.0)


## 这个召唤物是不是分裂出来的小的
func _is_split_child(u) -> bool:
	for s in _split_children:
		if s == u:
			return true
	return false


## 有单位没了：联动卡里"水元素没了""水元素打死了人"从这里进（V5-02）
func _on_unit_died(unit, killer) -> void:
	SkillLinks.on_unit_died(self, unit, killer)


## 有单位放成了一个法术（自动施法发的 World.unit_spell_cast）：联动卡里"光环里的队友放了一个法术"
## 从这里进（V5-03，紫罗兰之门、法术回响）
func _on_unit_spell_cast(unit, key) -> void:
	SkillLinks.on_ally_spell_cast(self, unit, key)


## unit 现在在不在辉煌光环里（V5-03）：光环学了、英雄没倒下、unit 活着、和英雄同阵营、
## 不是英雄自己、离英雄不超过光环现在的半径。_tick_aura() 回蓝的那一圈就是它
func aura_covers(unit) -> bool:
	var index := _skill_index("brilliance_aura")
	if dead or index < 0 or skills[index].level == 0:
		return false
	if unit == null or not is_instance_valid(unit) or unit == self or unit.dead:
		return false
	if unit.player == null or player == null or unit.player.team != player.team:
		return false
	return unit.global_position.distance_to(global_position) <= skill_radius(skills[index].data)


## 联动卡里按时间走的（V5-02）：每个活着的水元素到了可以嘲讽的时刻就看一眼身边。英雄倒下期间不看
func _tick_summon_links() -> void:
	var now := GameClock.now
	for s in summons:
		if is_instance_valid(s) and not s.dead and now >= s.link_taunt_ready_at:
			SkillLinks.on_summon_taunt_ready(self, s)


## 镜像（联动卡，V5-02）：活着的水元素继承英雄装备加成的 share（MIRROR_STATS 这几项，法力不算）。
## 先把它们身上的全撤掉再按现在的装备重算，所以拿到卡、换装备、调数值以后都调它
func refresh_summon_mirror() -> void:
	var inherit = skill_value("water_elemental", "inherit_items")
	var share: float = float((inherit as Dictionary).get("share", 0.5)) if inherit is Dictionary else 0.0
	var totals := {}
	for stat in MIRROR_STATS:
		var flat := 0.0
		var mult := 1.0
		for entry in modifiers.get_modifier_entries(stat):
			if String(entry["source"]).begins_with("item:"):
				flat += float(entry["flat"])
				mult *= float(entry["mult"])
		# 倍率只算超出 1 的那一部分的 share（装备 +10%，一半就是 +5%）
		totals[stat] = [flat * share, 1.0 + (mult - 1.0) * share]
	for s in summons:
		if not is_instance_valid(s) or s.dead:
			continue
		s.modifiers.remove_source("link_mirror")
		var old_max: float = s.max_hp()
		for stat in totals:
			if float(totals[stat][0]) != 0.0 or float(totals[stat][1]) != 1.0:
				s.modifiers.add_modifier("link_mirror", stat, float(totals[stat][0]), float(totals[stat][1]))
		# 血量上限涨了多少当前血量就加多少，降了压回上限以内（和英雄换装备一样）
		s.hp = minf(s.max_hp(), s.hp + maxf(0.0, s.max_hp() - old_max))
		s.overlay.queue_redraw()


# ---------------------------------------------------------------------------
# 死亡与复活
# ---------------------------------------------------------------------------

## 英雄死亡：不像普通单位那样留尸体然后释放，而是藏起来等复活
func die(killer) -> void:
	if dead:
		return
	_channel.clear()
	_delegated.clear()
	_mark_dead(killer)
	visible = false
	Fx.burst(global_position, Fx.BLOOD, 12, 0.6, 70.0)
	var rules: Dictionary = DataRegistry.hero_rules
	respawn_seconds = float(rules.get("respawn_base_seconds", 15)) \
		+ float(rules.get("respawn_seconds_per_level", 2)) * float(level) + respawn_bonus_seconds
	# 天赋最多把复活时间减到 3 秒
	respawn_seconds = maxf(MIN_RESPAWN_SECONDS, respawn_seconds)
	_respawn_left = respawn_seconds
	EventBus.alert.emit("%s 倒下了，%.0f 秒后复活" % [stats.name_cn, respawn_seconds], global_position)


## 还要等多久复活；活着返回 0
func respawn_time_left() -> float:
	return _respawn_left if dead else 0.0


func _respawn() -> void:
	dead = false
	state = State.IDLE
	_drop_target()
	_stun_until = -1.0
	_slow_until = -1.0
	last_combat_at = GameClock.now   # 复活当帧脱战起算时间重置（V2-02）
	for m in _timed_modifiers:
		modifiers.remove_modifier(m["source"], m["stat"])
	_timed_modifiers.clear()
	hp = max_hp()
	mana = max_mana() * 0.5
	visible = true
	overlay.visible = true
	body_sprite.modulate = _base_modulate
	collision.set_deferred("disabled", false)
	teleport_to(World.find_free_spot(_respawn_point(), stats.radius))
	_respawn_left = -1.0
	# 英雄按时复活，即使死亡期间别的单位已经占满人口。
	World.register_unit(self)
	Fx.ring(global_position, 70.0, Fx.HOLY, 0.6)
	Fx.burst(global_position, Fx.HOLY, 12, 0.5, 60.0)
	respawned.emit(self)
	EventBus.alert.emit("%s 复活了" % stats.name_cn, global_position)


## 在哪复活：己方的祭坛，没有就主基地，再没有就出生点
func _respawn_point() -> Vector2:
	var hall = null
	for b in World.buildings_of(player):
		if not b.is_constructed:
			continue
		if b.stats.is_altar:
			return b.approach_point(global_position, 30.0)
		if hall == null and b.stats.is_main_hall:
			hall = b
	return hall.approach_point(global_position, 30.0) if hall != null else _spawn_pos


# ---------------------------------------------------------------------------
# 给界面用的文字
# ---------------------------------------------------------------------------

## 一个技能的简短状态，例如 "暴风雪 Lv2" / "水元素 未学" / "风暴之锤 冷却 3s"
func skill_text(index: int) -> String:
	if index < 0 or index >= skills.size():
		return ""
	var s: SkillRuntimeScript = skills[index]
	if not s.is_learned():
		return "%s 未学" % s.data.name_cn
	if cooldown_left(index) > 0.0:
		return "%s Lv%d 冷却 %.0fs" % [s.data.name_cn, s.level, cooldown_left(index)]
	return "%s Lv%d" % [s.data.name_cn, s.level]
