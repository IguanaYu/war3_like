extends Node
## 玩家的钱包（V3-02）。玩家的钱和队友的金木各归各的：这里只有金币。
## 收入两处：英雄（和他的召唤物）杀敌的赏金、清掉据点按档位给的一笔（EventBus.camp_capture_rewards，
## 金币行追加进营地自己的清营卡，这里不另发战报）。花销接口 spend 给商店（05、13）用；
## 分矿（16）不花玩家的钱，走队友的 request_funding。
## 赏金的钱立刻进钱包，战报攒 bounty_report_seconds 合并成一张（_bounty_pool）。
## 分矿分成（V3-17）同样钱先进钱包，战报攒 share_report_seconds 合并成一张（_share_pool），
## 由分矿系统对账后调 add_expansion_share() 送进来。
## 所有计时用 GameClock.now；状态只存在自己的成员里，随关卡场景生灭。

signal changed(gold: int, delta: int)

var game: Node = null
var gold: int = 0
var earned: Dictionary = {}         # 来源 -> 本局累计收入，只增不减
var spent_on_self: int = 0          # 花在自己身上的总数
var spent_on_ally: int = 0          # 花在队友身上的总数

var _finished := false              # finish_match 之后不再进钱、不再花钱
var _bounty_pool: int = 0           # 还没发战报的赏金累计
var _bounty_kills: int = 0          # 还没发战报的击杀数
var _bounty_before: int = 0         # 这一窗赏金开始前的金币（卡上 before 用它，中间进的别的钱不算混进来）
var _bounty_next_report: float = -1.0   # 下一次发赏金战报的时间；-1 = 池子是空的
var _share_pool: int = 0            # 还没发战报的分矿分成累计（V3-17）
var _share_before: int = 0          # 这一窗分成开始前的金币（卡上 before 用它）
var _share_pos: Vector2 = Vector2.ZERO  # 发卡的世界坐标：分矿大厅的位置
var _share_next_report: float = -1.0    # 下一次发分成战报的时间；-1 = 池子是空的


func configure(game_node: Node) -> void:
	game = game_node
	gold = int(DataRegistry.const_value("wallet.start_gold", 0))
	if gold > 0:
		earned["start"] = gold
	World.unit_died.connect(_on_unit_died)
	EventBus.camp_capture_rewards.connect(_on_camp_capture_rewards)


func add(amount: int, source: String, quiet: bool = false) -> bool:
	if _finished or amount <= 0:
		return false
	var before := gold
	gold += amount
	earned[source] = int(earned.get(source, 0)) + amount
	changed.emit(gold, amount)
	if not quiet:
		EventBus.battle_feedback.emit({
			"kind": "wallet_gain",
			"title": "金币 +%d" % amount,
			"source_id": "wallet:" + source,
			"world_pos": _hero_pos(),
			"lines": [{"audience": "hero", "label": "金币", "before": before, "after": gold, "delta": amount, "unit": ""}],
		})
	return true


func can_afford(amount: int) -> bool:
	return amount >= 0 and gold >= amount


func spend(amount: int, on_ally: bool, reason: String) -> bool:
	if _finished or amount < 0 or not can_afford(amount):
		return false
	gold -= amount
	if on_ally:
		spent_on_ally += amount
	else:
		spent_on_self += amount
	changed.emit(gold, -amount)
	# 调试打印：买东西的战报由商店自己发，这里只记账（--verbose 模拟时可见）
	if OS.is_stdout_verbose():
		print("WALLET: -%d（%s）剩 %d" % [amount, reason, gold])
	return true


## 退回一笔刚刚花掉的钱（V4-08 雇佣兵派兵失败时用）：余额和对应的支出改回去，
## 不计进 earned（不能用普通收入抵消支出）。发 changed 让界面同步
func refund_spend(amount: int, on_ally: bool) -> void:
	if amount <= 0:
		return
	gold += amount
	if on_ally:
		spent_on_ally = maxi(spent_on_ally - amount, 0)
	else:
		spent_on_self = maxi(spent_on_self - amount, 0)
	changed.emit(gold, amount)


func total_earned() -> int:
	var total := 0
	for key in earned:
		total += int(earned[key])
	return total


func snapshot() -> Dictionary:
	return {
		"gold": gold,
		"earned": earned.duplicate(),
		"spent_on_self": spent_on_self,
		"spent_on_ally": spent_on_ally,
		"total_earned": total_earned(),
	}


## 读档（V3-19B）照着放回去：金币、按来源记的收入、花给自己和队友的数。
## 攒着的赏金、分成战报由 level_save 在存档前先发掉（读档以后不会补发一张旧的）。
## 不发 changed：界面每一帧自己会来读
func restore(data: Dictionary) -> void:
	if data.is_empty():
		return
	gold = int(data.get("gold", 0))
	earned = {}
	var saved_earned: Dictionary = data.get("earned", {})
	for key in saved_earned:
		earned[String(key)] = int(saved_earned[key])
	spent_on_self = int(data.get("spent_on_self", 0))
	spent_on_ally = int(data.get("spent_on_ally", 0))


## 把攒着的赏金、分成战报马上发成卡（存档前调：这一局的收入记录都在了，别把旧战报留到读档以后）
func flush_pending_reports() -> void:
	_flush_bounty_report()
	_flush_share_report()


## 关卡结束：停止处理；还有攒着的赏金、分成战报就立刻补发；之后 add / spend 都不再进钱花钱
func finish_match() -> void:
	set_physics_process(false)
	_flush_bounty_report()
	_flush_share_report()
	_finished = true


func _physics_process(_delta: float) -> void:
	if _share_pool > 0 and GameClock.now >= _share_next_report:
		_flush_share_report()
	if _bounty_pool > 0 and GameClock.now >= _bounty_next_report:
		_flush_bounty_report()


# ---------------------------------------------------------------------------
# 赏金（英雄或他的召唤物杀敌）
# ---------------------------------------------------------------------------

func _on_unit_died(victim, killer) -> void:
	if _finished or game == null:
		return
	var amount := _bounty_amount(victim, killer)
	if amount <= 0:
		return
	# 钱立刻进钱包，战报攒进池子按时间合并
	var first := _bounty_next_report < 0.0
	if first:
		_bounty_before = gold      # 这一窗赏金开始前的金币，加这一笔之前记
	add(amount, "bounty", true)
	_bounty_pool += amount
	_bounty_kills += 1
	if first:
		_bounty_next_report = GameClock.now + float(DataRegistry.const_value("wallet.bounty_report_seconds", 3.0))


## 这一次击杀的赏金；不符合条件返回 0。victim / killer 可能是 null 或已释放，先验再碰
func _bounty_amount(victim, killer) -> int:
	if victim == null or not is_instance_valid(victim):
		return 0
	if victim.get("stats") == null or not (victim.stats is UnitStats):
		return 0
	if victim.stats.kind == "summon":
		return 0
	if killer == null or not is_instance_valid(killer):
		return 0
	if killer != game.hero and not _is_hero_side_summon(killer):
		return 0
	if victim.player == null or victim.player.team == World.TEAM_ALLY:
		return 0
	if victim.stats.kind == "hero" or _is_enemy_hero_unit(victim):
		return int(DataRegistry.const_value("wallet.hero_kill_gold", 45))
	return _bounty_for_level(victim.stats.level)


## 英雄召唤物打的也算英雄打的：和 main.gd 伤害数字那条规矩一致
func _is_hero_side_summon(attacker) -> bool:
	if attacker.get("stats") == null or not (attacker.stats is UnitStats):
		return false
	return attacker.stats.kind == "summon" and attacker.player == game.ally_player()


## 按被杀单位的等级查赏金表；超出表长按最后一项
func _bounty_for_level(level: int) -> int:
	var table: Array = DataRegistry.const_value("wallet.gold_bounty_by_level", [])
	if table.is_empty():
		return 0
	return int(table[clampi(level, 0, table.size() - 1)])


## 敌方前线英雄（V3-18）：数据名单 hero_unit_keys 里的单位（剑圣），赏金按英雄算
func _is_enemy_hero_unit(victim) -> bool:
	var keys: Array = DataRegistry.const_value("wallet.hero_unit_keys", [])
	return keys.has(String(victim.stats.key))


## 把攒着的赏金发成一张战报；池子是空的就不发。
## before / after 只算这一窗的赏金（_bounty_before → _bounty_before + 池子）：
## 中间进的钱（比如清营的 50）已经写在别的卡里，不能算进这张卡
func _flush_bounty_report() -> void:
	if _bounty_pool <= 0:
		return
	var before := _bounty_before
	var after := _bounty_before + _bounty_pool
	EventBus.battle_feedback.emit({
		"kind": "wallet_gain",
		"title": "赏金 +%d" % _bounty_pool,
		"source_id": "wallet:bounty",
		"world_pos": _hero_pos(),
		"lines": [{"audience": "hero", "label": "金币", "before": before, "after": after, "delta": _bounty_pool, "unit": ""}],
	})
	_bounty_pool = 0
	_bounty_kills = 0
	_bounty_next_report = -1.0


# ---------------------------------------------------------------------------
# 分矿分成（V3-17，分矿系统每 account_seconds 对一次账后调）
# ---------------------------------------------------------------------------

## 分矿采到的金子分玩家一份：钱立刻进钱包（来源记 expansion），战报攒进池子
## 按 share_report_seconds 合并成一张"分矿分成 +N"。照赏金的做法
func add_expansion_share(amount: int, world_pos: Vector2) -> bool:
	if _finished or amount <= 0:
		return false
	var first := _share_next_report < 0.0
	if first:
		_share_before = gold      # 这一窗分成开始前的金币，加这一笔之前记
	add(amount, "expansion", true)
	_share_pool += amount
	_share_pos = world_pos
	if first:
		_share_next_report = GameClock.now + float(DataRegistry.const_value("wallet.share_report_seconds", 10.0))
	return true


## 把攒着的分成发成一张战报；池子是空的就不发。
## before / after 只算这一窗的分成（_share_before → _share_before + 池子）：
## 中间进的钱（赏金、清营）已经写在别的卡里，不能算进这张卡
func _flush_share_report() -> void:
	if _share_pool <= 0:
		return
	var before := _share_before
	var after := _share_before + _share_pool
	EventBus.battle_feedback.emit({
		"kind": "wallet_gain",
		"title": "分矿分成 +%d" % _share_pool,
		"source_id": "wallet:expansion",
		"world_pos": _share_pos,
		"lines": [{"audience": "hero", "label": "金币", "before": before, "after": after, "delta": _share_pool, "unit": ""}],
	})
	_share_pool = 0
	_share_next_report = -1.0


# ---------------------------------------------------------------------------
# 清据点给的钱
# ---------------------------------------------------------------------------

## 清营奖励卡发出来之前（camp.gd）。只许给东西和往 lines 里加行，不许再发 battle_feedback
func _on_camp_capture_rewards(camp, lines) -> void:
	if _finished or game == null:
		return
	if camp == null or not is_instance_valid(camp):
		return
	if camp.captured_by != game.ally_player():
		return
	var tier := String(camp.data.get("tier", ""))
	if tier == "":
		return
	var amount := int(camp_gold_table().get(tier, 0))
	if amount <= 0:
		return
	var before := gold
	add(amount, "camp", true)
	lines.append({"audience": "hero", "label": "金币", "before": before, "after": gold, "delta": amount, "unit": ""})


func camp_gold_table() -> Dictionary:
	var table = DataRegistry.const_value("wallet.camp_gold_by_tier", {})
	return table if table is Dictionary else {}


func _hero_pos() -> Vector2:
	if game != null and is_instance_valid(game):
		var hero = game.hero
		if hero != null and is_instance_valid(hero):
			return hero.global_position
	return Vector2.ZERO
