extends CanvasLayer
## 关卡里的 HUD（PR7）。只读状态、不直接发游戏指令：
##   左上   关名、目标、提示（队友回应、学会技能、清掉营地……停 5 秒）
##   右上   友军的金木人口、队友的军队状态、营地进度、用时；商店行、待选行（V3-05）
##   底中   英雄面板：头像、名字等级、血 / 法力 / 经验条、Q W E R 四个技能按钮
##   左下   小地图
##   右下   按键提示
##   Esc    暂停菜单
## 技能按钮转给 hero_command，暂停菜单的"重新开始 / 返回"发 EventBus 信号，由 shell.gd 处理。
## 所有控件在 _ready 里用代码建，外观统一走 ui_theme.gd。

const UITheme := preload("res://scripts/ui/ui_theme.gd")
const StatBar := preload("res://scripts/ui/stat_bar.gd")
const SkillButton := preload("res://scripts/ui/skill_button.gd")
const ItemSlotScript := preload("res://scripts/ui/item_slot.gd")
const Minimap := preload("res://scripts/ui/minimap.gd")
const PauseMenu := preload("res://scripts/ui/pause_menu.gd")
const RetryPanel := preload("res://scripts/ui/retry_panel.gd")
const BattleFeedback := preload("res://scripts/ui/battle_feedback.gd")
const SustainStrip := preload("res://scripts/ui/sustain_strip.gd")
const InspectPanel := preload("res://scripts/ui/inspect_panel.gd")
const RailPanelScript := preload("res://scripts/ui/rail_panel.gd")

const ALERT_SECONDS := 5.0
const SKILL_KEYS := ["Q", "W", "E", "R"]
const ITEM_SLOT_COUNT := 6
const TYPE_NAMES := {"normal": "普通", "hero_shop": "商店", "mercenary": "雇佣兵", "lab": "实验室", "mine": "分矿"}
const RESOURCE_DELTA_SECONDS := 1.5

var main: Node                       # 关卡场景（main.gd）
var level_label: Label
var objective_label: Label
var alert_label: Label
var _wave_warning: VBoxContainer
var _wave_title: Label
var _wave_detail: Label
var _next_wave_refresh_at := 0.0
var resource_label: Label
var resource_delta_label: Label
var team_label: Label
var camp_label: Label
var time_label: Label
var hero_name_label: Label
var hero_status_label: Label
var portrait: TextureRect
var hp_bar: StatBar
var mana_bar: StatBar
var xp_bar: StatBar
var skill_buttons: Array = []        # 四个 SkillButton
var wallet_label: Label              # 英雄面板第二行的金币（V3-02）
var wallet_delta_label: Label        # 金币变化的"+N"提示
var item_slots: Array = []           # 英雄面板第二行的 6 个物品格（V3-04）
var minimap: Minimap
var pause_menu: PauseMenu
var retry_panel: RetryPanel = null      # “这一波没守住”的面板（V3-19B）：弹出来的时候才建，按钮按了它自己释放
var battle_feedback: BattleFeedback
var sustain_strip: SustainStrip
var inspect_panel: InspectPanel
var command_hint_label: Label
var ally_pending_button: Button       # 队友升级待选入口（V3-08），待选行的左半边
var hero_pending_button: Button       # 英雄技能待选入口（V3-06），待选行的右半边
var rail: RailPanel                       # 右上抽屉（V3-05）：商店、06 技能三选一、08 队友三选一
var shop_buttons: Dictionary = {}        # 商店类型 -> 按钮（V3-05）
var _level_camp_types: Dictionary = {}   # 关卡里有的据点类型：setup 算一次，商店行按它决定显示哪几个按钮
var _rail_kind := ""                     # 抽屉现在开着哪种内容："shop" / "hero_cards" / "ally_techs"（choice_made 按它分给谁）
var _rail_shop := ""                     # 抽屉开着商店时是哪一家："hero_shop" / "mercenary" / "lab"（V3-13，action 按它分给谁）

var _alert_until: float = -1.0
var _last_gold: int = -1
var _last_lumber: int = -1
var _gold_delta: int = 0
var _lumber_delta: int = 0
var _gold_delta_until: float = -1.0
var _lumber_delta_until: float = -1.0
var _wallet_last: int = -1
var _wallet_delta: int = 0
var _wallet_delta_until: float = -1.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()
	EventBus.alert.connect(show_alert)
	pause_menu.resumed.connect(func() -> void: pass)
	pause_menu.restart_requested.connect(func() -> void: EventBus.restart_requested.emit())
	pause_menu.quit_requested.connect(func() -> void: EventBus.return_to_menu_requested.emit())
	pause_menu.save_requested.connect(func() -> void: EventBus.save_and_quit_requested.emit())


## 关卡场景生成英雄之后调用一次
func setup(game: Node) -> void:
	main = game
	# 关卡里有哪些据点类型，只在开局算一次（商店行按它决定哪几个按钮显示）
	_level_camp_types.clear()
	for camp in World.camps:
		if is_instance_valid(camp):
			_level_camp_types[String(camp.camp_type)] = true
	var hero = game.hero
	for i in skill_buttons.size():
		skill_buttons[i].bind(hero, game.hero_command)
	for slot in item_slots:
		slot.bind(game)
	var sprite: String = hero.stats.sprite
	portrait.texture = load(sprite) if ResourceLoader.exists(sprite) else null
	minimap.setup(game.camera)
	minimap.set_ally_signal_source(game.hero_command)
	minimap.set_loot_source(game.item_loot)
	minimap.clicked.connect(func(world_pos: Vector2) -> void: game.camera.jump_to(world_pos))
	minimap.camp_clicked.connect(func(camp) -> void: game.hero_command.inspect_target(camp))
	battle_feedback.setup(game)
	if game.sustain != null and is_instance_valid(game.sustain):
		sustain_strip.setup(game.sustain, game.hero_command)
	inspect_panel.setup(game.hero_command, game)
	if game.expansions != null and is_instance_valid(game.expansions):
		game.expansions.state_changed.connect(_on_expansions_changed)
	game.hero_command.command_hint_changed.connect(_on_command_hint_changed)
	if game.skill_upgrades != null and is_instance_valid(game.skill_upgrades):
		game.skill_upgrades.state_changed.connect(_refresh_hero_pending)
		_refresh_hero_pending()
	if game.ally_techs != null and is_instance_valid(game.ally_techs):
		game.ally_techs.state_changed.connect(_refresh_ally_pending)
		_refresh_ally_pending()
	var level: Dictionary = game.level
	level_label.text = "第 %d 关 · %s" % [int(level.get("order", 0)), String(level.get("name_cn", ""))]
	objective_label.text = "目标：%s" % String(level.get("objective", ""))
	var briefing: String = String(level.get("briefing", ""))
	if briefing != "":
		show_alert(briefing, hero.global_position)
		refresh()


## 提示文字（和 EventBus.alert 的参数一致）。同一条连着来只刷新时间
func show_alert(message: String, _world_pos: Vector2) -> void:
	alert_label.text = ">> " + message
	alert_label["theme_override_colors/font_color"] = UITheme.COLOR_ALERT
	_alert_until = GameClock.now + ALERT_SECONDS


func is_showing_alert() -> bool:
	return alert_label.text != ""


## 每帧把英雄、友军的状态抄到界面上
func refresh() -> void:
	if main == null or not is_instance_valid(main):
		return
	var hero = main.hero
	var ally: PlayerState = main.ally_player()
	var side: Dictionary = main.side("ally")
	resource_label.text = "金 %d    木 %d    人口 %d / %d" % [ally.gold, ally.lumber, ally.food_used, ally.food_cap]
	_refresh_resource_delta(ally)
	# 退出关卡时世界先被清空、关卡场景帧末才释放：这一帧里军队大脑已经没了
	var army = side.get("army")
	team_label.text = "队友  " + (String(army.status_line()) if army != null and is_instance_valid(army) else "")
	camp_label.text = "营地 已清 %d / %d（%s）" % [main.camps_cleared_by(ally), World.camps.size(), _camp_types_text(ally)]
	time_label.text = UITheme.clock(GameClock.now)
	if GameClock.now >= _next_wave_refresh_at:
		_next_wave_refresh_at = GameClock.now + 0.2
		_refresh_enemy_wave()
	_refresh_hero(hero)
	_refresh_wallet()
	_refresh_items(hero)
	_refresh_shop_row()
	_refresh_hero_pending()
	_refresh_ally_pending()
	_refresh_inspect_action()
	if _alert_until >= 0.0 and GameClock.now >= _alert_until:
		_alert_until = -1.0
		alert_label.text = ""
	# 分出胜负时收掉抽屉（main._end 也会关，这里兜一层）
	if main.ended and rail.is_open():
		close_rail()


func _refresh_enemy_wave() -> void:
	var controller = main.enemy_wave_controller()
	var state: Dictionary = controller.snapshot() if is_instance_valid(controller) else {}
	var forecast: Dictionary = state.get("forecast", {})
	# 平时只预告、不画路线（V3-10）：小地图预警了才画
	minimap.set_enemy_forecast({} if String(forecast.get("state", "")) == "scheduled" else forecast)
	_wave_warning.visible = not forecast.is_empty()
	if forecast.is_empty():
		return
	var source: String = forecast["source_name"]
	# 阵容里有敌方前线英雄（V3-18）：标题后面加红字"敌将出战"
	var hero_keys: Array = DataRegistry.const_value("wallet.hero_unit_keys", [])
	var enemy_hero := false
	for item: Dictionary in forecast["units"]:
		if hero_keys.has(String(item["key"])):
			enemy_hero = true
	match forecast["state"]:
		"warned":
			_wave_title.text = "%s · %d 秒后出击" % [source, ceili(forecast["seconds_left"])]
		"waiting":
			_wave_title.text = "%s · 出击延后" % source
		"scheduled":
			# 平时也在的预告（V3-10）：几点、从哪出发；大波在最前面标出来
			var big: bool = bool(state.get("waves", {}).get(String(forecast["wave_id"]), {}).get("big", false))
			_wave_title.text = ("大波 · " if big else "") + "下一波 %s · 从%s出发" % [UITheme.clock(float(forecast["launch_at"])), source]
		_:
			_wave_title.text = "兽族已出击 · %s" % source
	if enemy_hero:
		_wave_title.text += " · 敌将出战"
	# 平时的预告是灰的，预警、延后和已出击才是红的（有敌将出战时标题加了字，颜色规矩不变）
	_wave_title["theme_override_colors/font_color"] = UITheme.COLOR_BAD \
		if String(forecast["state"]) != "scheduled" else UITheme.COLOR_DIM
	var names: Array[String] = []
	for item: Dictionary in forecast["units"]:
		names.append("%s ×%d" % [item["name"], item["count"]])
	# 目标是分矿（V3-17）：这一行写"→ 友军分矿"并且整行红字；平时和打主基地时是原来的样子
	var to_expansion := String(forecast.get("target", "main")) == "expansion"
	_wave_detail.text = "、".join(names) + (" → 友军分矿" if to_expansion else " → 友军主基地")
	_wave_detail["theme_override_colors/font_color"] = UITheme.COLOR_BAD if to_expansion else UITheme.COLOR_TEXT


## 右上资源差值：金 / 木的正增加保留 1.5 秒，短时间多个同类奖励合并（V2-01）
func _refresh_resource_delta(ally: PlayerState) -> void:
	var now := GameClock.now
	if _last_gold >= 0:
		if ally.gold > _last_gold:
			_gold_delta += ally.gold - _last_gold
			_gold_delta_until = now + RESOURCE_DELTA_SECONDS
		elif ally.gold < _last_gold:
			_gold_delta = maxi(0, _gold_delta - (_last_gold - ally.gold))
		if ally.lumber > _last_lumber:
			_lumber_delta += ally.lumber - _last_lumber
			_lumber_delta_until = now + RESOURCE_DELTA_SECONDS
		elif ally.lumber < _last_lumber:
			_lumber_delta = maxi(0, _lumber_delta - (_last_lumber - ally.lumber))
	_last_gold = ally.gold
	_last_lumber = ally.lumber
	var parts: Array[String] = []
	if _gold_delta_until >= now and _gold_delta > 0:
		parts.append("+金 %d" % _gold_delta)
	if _lumber_delta_until >= now and _lumber_delta > 0:
		parts.append("+木 %d" % _lumber_delta)
	if _gold_delta_until < now:
		_gold_delta = 0
	if _lumber_delta_until < now:
		_lumber_delta = 0
	resource_delta_label.visible = not parts.is_empty()
	resource_delta_label.text = "  ".join(parts)


## 英雄面板第二行的金币（V3-02）。变化提示照资源差值的做法：
## 增加累进 _wallet_delta 并保留 wallet.gain_text_seconds（可调，立刻生效），
## 减少只把累计减掉、最少到 0，到期归零。钱包不在时显示"金币 0"
func _refresh_wallet() -> void:
	var wallet = main.wallet
	var gold := int(wallet.gold) if wallet != null and is_instance_valid(wallet) else 0
	wallet_label.text = "金币 %d" % gold
	var now := GameClock.now
	if _wallet_last >= 0:
		if gold > _wallet_last:
			_wallet_delta += gold - _wallet_last
			_wallet_delta_until = now + float(DataRegistry.const_value("wallet.gain_text_seconds", 1.5))
		elif gold < _wallet_last:
			_wallet_delta = maxi(0, _wallet_delta - (_wallet_last - gold))
	if _wallet_delta_until < now:
		_wallet_delta = 0
	_wallet_last = gold
	wallet_delta_label.visible = _wallet_delta > 0
	wallet_delta_label.text = ("+%d" % _wallet_delta) if _wallet_delta > 0 else ""


## 物品栏 6 格（V3-04）。英雄没了或无效时 6 格都设成空；
## set_item 里 key 没变就直接返回，不会每帧重设文字
func _refresh_items(hero) -> void:
	for i in item_slots.size():
		var key := ""
		if hero != null and is_instance_valid(hero) and hero.items != null:
			key = String(hero.items.slots[i])
		item_slots[i].set_item(key)


## 关闭已打开的战报详情面板，供 04 的 Esc 优先级使用。有打开项时返回 true
func close_battle_feedback_panel() -> bool:
	return battle_feedback.close_detail()


## 商店行（V3-05）：关卡里没有这种据点的按钮隐藏；开着的能点，没开的灰。
## 三家都按 is_open 设灰态（13 起另外两家也能开门了）
func _refresh_shop_row() -> void:
	for shop_type in shop_buttons:
		var button: Button = shop_buttons[shop_type]
		button.visible = _level_camp_types.has(shop_type)
		if not button.visible or main.shops == null or not is_instance_valid(main.shops):
			continue
		var locked: bool = not main.shops.is_open(shop_type)
		button.disabled = locked
		if locked and shop_type == "hero_shop":
			button.tooltip_text = "清掉野外的英雄商店后开放"
		else:
			button.tooltip_text = ""


## 打开右上抽屉（V3-05 商店；06 加 "hero_cards"，08 加 "ally_techs"）。
## 商店的三家（V3-13）："hero_shop" 是英雄商店，"shop" 是它的旧写法，"mercenary"、"lab" 是另外两家。
## 不是弹窗：不暂停、不挡世界操作；抽屉自己的矩形会吃掉落在它上面的鼠标
func open_rail(kind: String) -> void:
	if main == null or not is_instance_valid(main) or main.ended or String(main.load_error) != "":
		return
	if kind == "shop" or kind == "hero_shop" or kind == "mercenary" or kind == "lab":
		if main.shops == null or not is_instance_valid(main.shops):
			return
		# 商店没开门就不开抽屉（按钮灰的时候按了不开）。再调一次就是换一家
		var shop_type := "hero_shop" if kind == "shop" else kind
		if not main.shops.is_open(shop_type):
			return
		_prepare_rail_open()
		_rail_kind = "shop"
		_rail_shop = shop_type
		match shop_type:
			"mercenary":
				rail.show_shop(main.shops.mercenary_request())
			"lab":
				rail.show_shop(main.shops.lab_request())
			_:
				rail.show_shop(main.shops.hero_shop_request())
	elif kind == "hero_cards":
		if main.skill_upgrades == null or not is_instance_valid(main.skill_upgrades):
			return
		# 没有待选的卡就不开（入口只在有待选时亮，这里再守一道）
		var entry: Dictionary = main.skill_upgrades.first_pending()
		if entry.is_empty():
			return
		_prepare_rail_open()
		# 抽屉开着时又抽到了卡不跟着换：下一次打开再看，这里每次都按最新一组重建
		_rail_kind = "hero_cards"
		_rail_shop = ""
		rail.show_choices(main.skill_upgrades.request_for(entry))
	elif kind == "ally_techs":
		if main.ally_techs == null or not is_instance_valid(main.ally_techs):
			return
		# 没有待选的科技就不开（入口只在有待选时亮，这里再守一道）
		var entry: Dictionary = main.ally_techs.first_pending()
		if entry.is_empty():
			return
		_prepare_rail_open()
		_rail_kind = "ally_techs"
		_rail_shop = ""
		rail.show_choices(main.ally_techs.request_for(entry))


## 打开抽屉前的统一动作：收掉待选的命令、查看和拖拽，让战报卡给抽屉让位
func _prepare_rail_open() -> void:
	main.hero_command.cancel_pending_targeting()
	main.hero_command.clear_inspection()
	main.camera.cancel_drag()
	battle_feedback.set_drawer_open(true)


## 关闭右上抽屉。「关闭」按钮和 Esc 都走这里。没开返回 false
func close_rail() -> bool:
	if rail == null or not is_instance_valid(rail) or not rail.is_open():
		return false
	_rail_kind = ""
	_rail_shop = ""
	rail.close()
	battle_feedback.set_drawer_open(false)
	return true


## 抽屉里按了一行商店货：按现在开的这家买卖（V3-13 起 _rail_shop 分流：
## 英雄商店照 05；雇佣兵买那一套；实验室买那一张），然后不管成败都重画这一页
## （金币、价钱、灰态跟着变）。没买成给一句提示
func _on_rail_action(tab: String, id: String) -> void:
	if main == null or not is_instance_valid(main) or main.ended:
		return
	if main.shops == null or not is_instance_valid(main.shops):
		return
	match _rail_shop:
		"mercenary":
			if not main.shops.buy_mercenaries(id):
				EventBus.alert.emit("没买成：金币不够，或者这张已经拿过了", _hero_pos_or_zero())
		"lab":
			if not main.shops.buy_tech(id):
				EventBus.alert.emit("没买成：金币不够，或者这张已经拿过了", _hero_pos_or_zero())
		_:
			if tab == "buy":
				if id.begins_with("book_"):
					# 升级书（V3-14）：买了当场用掉，不进物品栏
					if not main.shops.buy_book(id):
						EventBus.alert.emit("没买成：金币不够", _hero_pos_or_zero())
				elif not main.shops.buy(id):
					EventBus.alert.emit("没买成：金币不够或物品栏满了", _hero_pos_or_zero())
			elif tab == "sell":
				main.shops.sell(int(id))
	_refresh_open_shop()


## 英雄的位置；英雄没了（极少见）退回原点
func _hero_pos_or_zero() -> Vector2:
	return main.hero.global_position if main.hero != null and is_instance_valid(main.hero) else Vector2.ZERO


## 抽屉开着就按现在开的这家重画（买了以后金币、灰态跟着变）
func _refresh_open_shop() -> void:
	if not rail.is_open():
		return
	match _rail_shop:
		"mercenary":
			rail.show_shop(main.shops.mercenary_request())
		"lab":
			rail.show_shop(main.shops.lab_request())
		_:
			rail.show_shop(main.shops.hero_shop_request())


## 抽屉里选走一张卡：按抽屉现在开的是哪种分给队友科技（V3-08）或技能卡（V3-06）。
## 选完还有待选就接着显示下一组，没有了收抽屉。「稍后再选」直接收抽屉，待选还在
func _on_rail_choice(id: String) -> void:
	if main == null or not is_instance_valid(main) or main.ended:
		return
	if _rail_kind == "ally_techs":
		if main.ally_techs == null or not is_instance_valid(main.ally_techs):
			return
		if not main.ally_techs.choose(id):
			return
		if main.ally_techs.pending_count() > 0:
			_rail_kind = "ally_techs"
			rail.show_choices(main.ally_techs.request_for(main.ally_techs.first_pending()))
		else:
			close_rail()
		return
	if main.skill_upgrades == null or not is_instance_valid(main.skill_upgrades):
		return
	if not main.skill_upgrades.take(id):
		return
	if main.skill_upgrades.pending_count() > 0:
		_rail_kind = "hero_cards"
		rail.show_choices(main.skill_upgrades.request_for(main.skill_upgrades.first_pending()))
	else:
		close_rail()


## 命令提示文本变化时立即刷新（V2-04）
func _on_command_hint_changed(text: String) -> void:
	command_hint_label.text = text
	command_hint_label.visible = text != ""


## 世界输入是否被 HUD 门控（V2-04）：暂停、结算等待、关卡无效或正在退出。
## 抽屉不是弹窗，不在这里（V3-08 起门控里和界面有关的只剩暂停菜单）
func is_world_input_blocked() -> bool:
	if not is_instance_valid(main) or main.is_queued_for_deletion() or main.ended:
		return true
	return pause_menu.is_open


## 队友升级待选入口（V3-08）：有待选的科技才显示，文字带数量。
## 抽屉开着时待选数变了这里也跟着变（抽屉里的内容不自动刷新）
func _refresh_ally_pending() -> void:
	if main == null or not is_instance_valid(main) or main.ally_techs == null or not is_instance_valid(main.ally_techs):
		ally_pending_button.visible = false
		return
	var count: int = main.ally_techs.pending_count()
	ally_pending_button.visible = count > 0
	ally_pending_button.text = "友军升级待选 ×%d" % count


## 英雄技能待选入口（V3-06）：有待选的卡才显示，文字带数量。
## 抽屉开着时待选数变了这里也跟着变（抽屉里的内容不自动刷新）
func _refresh_hero_pending() -> void:
	if main == null or not is_instance_valid(main) or main.skill_upgrades == null or not is_instance_valid(main.skill_upgrades):
		hero_pending_button.visible = false
		return
	var count: int = main.skill_upgrades.pending_count()
	hero_pending_button.visible = count > 0
	hero_pending_button.text = "英雄技能待选 ×%d" % count


func _refresh_hero(hero) -> void:
	if hero == null or not is_instance_valid(hero):
		return
	hero_name_label.text = "%s  Lv%d" % [hero.stats.name_cn, hero.level]
	if hero.dead:
		hero_status_label.text = "倒下了，%.0f 秒后复活" % hero.respawn_time_left()
		hero_status_label["theme_override_colors/font_color"] = UITheme.COLOR_BAD
	elif hero.skill_points > 0:
		hero_status_label.text = "有 %d 个技能点，按 Q W E R 学技能" % hero.skill_points
		hero_status_label["theme_override_colors/font_color"] = UITheme.COLOR_GOLD
	else:
		hero_status_label.text = "经验 %d" % int(hero.xp)
		hero_status_label["theme_override_colors/font_color"] = UITheme.COLOR_DIM
	hp_bar.set_value(hero.hp, hero.max_hp())
	mana_bar.set_value(hero.mana, hero.max_mana())
	if hero.level >= hero.max_level():
		xp_bar.set_value(1.0, 1.0)
	else:
		xp_bar.set_value(hero.xp - hero.xp_for_level(hero.level), hero.xp_for_level(hero.level + 1) - hero.xp_for_level(hero.level))
	for b in skill_buttons:
		b.refresh()


## 查看卡的动作按钮（V3-16）：选中的是分矿营地时按分矿系统的状态设；别的对象不显示。
## 每帧设一次（lost 的倒计时秒数要跟着走），文字由 expansions.status_text() 给
func _refresh_inspect_action() -> void:
	var expansions = main.expansions if is_instance_valid(main) else null
	var target = main.hero_command.get_inspected_target() if is_instance_valid(main.hero_command) else null
	if not is_instance_valid(expansions) or not is_instance_valid(target) \
			or target.get("camp_type") != "mine":
		inspect_panel.set_action("", true, "")
		return
	var status: String = expansions.status()
	if status in ["none", "locked"]:
		inspect_panel.set_action("", true, "")
		return
	var enabled: bool = status == "ready" and expansions.can_request()
	inspect_panel.set_action(expansions.status_text(), enabled,
		"队友出钱出人，在这里盖大厅采矿" if enabled else "")


## 按下了查看卡上的"开矿"：没开成（状态刚变）给一句提示
func _on_inspect_action() -> void:
	if main == null or not is_instance_valid(main) or main.ended:
		return
	var target = main.hero_command.get_inspected_target()
	if not main.expansions.request_build():
		EventBus.alert.emit("现在不能开矿", target.global_position if is_instance_valid(target) else _hero_pos_or_zero())


## 分矿的状态变了（清营解锁、下令、完工、被拆、可重开）：马上刷新这一张查看卡和按钮
func _on_expansions_changed() -> void:
	if not is_instance_valid(inspect_panel):
		return
	inspect_panel.refresh_now()
	_refresh_inspect_action()


## 友方清掉的据点按类型汇总，没清返回"还没清"
func _camp_types_text(ally: PlayerState) -> String:
	var got := {}
	for camp in World.camps:
		if is_instance_valid(camp) and camp.is_captured and camp.captured_by == ally:
			got[camp.camp_type] = int(got.get(camp.camp_type, 0)) + 1
	if got.is_empty():
		return "还没清"
	var parts: Array[String] = []
	for camp_type in ["normal", "hero_shop", "mercenary", "lab", "mine"]:
		if got.has(camp_type):
			parts.append("%s %d" % [TYPE_NAMES.get(camp_type, camp_type), got[camp_type]])
	return "、".join(parts)


func is_paused() -> bool:
	return pause_menu.is_open


## 右下角的按键提示；测试用
func help_text() -> String:
	return String((get_node("Root/Help") as Label).text)


func toggle_pause() -> void:
	if pause_menu.is_open:
		pause_menu.close()
	else:
		pause_menu.open()


## 弹“这一波没守住”的面板（V3-19B）：友军主基地倒下、有存档点、且那一波已经出发过的时候，
## 关卡（main._offer_retry）停住战场以后调。两个按钮分别交给关卡的 on_retry_rollback()、on_retry_give_up()
func show_retry_panel(wave_text: String, checkpoint_text: String) -> void:
	if is_retry_showing():
		return
	retry_panel = RetryPanel.new()
	retry_panel.name = "RetryPanel"
	# 挂在 Root 下（和暂停菜单同一个父节点）：界面越界检查要能如实查它
	get_node("Root").add_child(retry_panel)
	retry_panel.rollback_requested.connect(func() -> void: main.on_retry_rollback())
	retry_panel.give_up_requested.connect(func() -> void: main.on_retry_give_up())
	retry_panel.show_panel(wave_text, checkpoint_text)


## “这一波没守住”的面板现在开着没有（V3-19B）
func is_retry_showing() -> bool:
	return retry_panel != null and is_instance_valid(retry_panel) and retry_panel.visible


## 选技能目标时按 Esc 是"取消"，不弹菜单。hero_command 排在场景树后面，会先收到这一下并吞掉。
## 已经分出胜负的两秒里也不弹：结算画面马上就来。
## 剩下的按层关：抽屉 → 战报详情 → 暂停菜单
func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("pause"):
		# “这一波没守住”的面板开着的时候不弹暂停菜单（V3-19B）：先回答面板上的那一句
		if is_retry_showing():
			get_viewport().set_input_as_handled()
			return
		if main != null and is_instance_valid(main) and main.ended:
			return
		if rail != null and is_instance_valid(rail) and rail.is_open():
			close_rail()
			get_viewport().set_input_as_handled()
			return
		if battle_feedback.is_detail_open():
			battle_feedback.close_detail()
			get_viewport().set_input_as_handled()
			return
		toggle_pause()
		get_viewport().set_input_as_handled()


# ---------------------------------------------------------------------------
# 建界面
# ---------------------------------------------------------------------------

func _build() -> void:
	var root := Control.new()
	root.name = "Root"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.theme = UITheme.build()
	add_child(root)

	# 左上：关名、目标、提示
	var top_left := VBoxContainer.new()
	top_left.name = "TopLeft"
	UITheme.anchor(top_left, 0.0, 0.0, Vector2(8.0, 8.0))
	top_left.custom_minimum_size = Vector2(640.0, 0.0)
	top_left.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(top_left)
	level_label = UITheme.label("", UITheme.FONT_HUGE, UITheme.COLOR_GOLD)
	top_left.add_child(level_label)
	objective_label = UITheme.label("", UITheme.FONT_BODY)
	top_left.add_child(objective_label)
	alert_label = UITheme.label("", UITheme.FONT_BODY, UITheme.COLOR_ALERT)
	alert_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# 预留 3 行（20 一行）就够；再高的话左上整块会压到 y 148 起的预警框（界面检查报过 3 像素重叠）
	alert_label.custom_minimum_size = Vector2(640.0, 72.0)
	alert_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	top_left.add_child(alert_label)
	_wave_warning = VBoxContainer.new()
	_wave_warning.name = "EnemyWaveWarning"
	_wave_warning.position = Vector2(8.0, 148.0)
	_wave_warning.custom_minimum_size.x = 304.0
	_wave_warning.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_wave_warning.add_theme_constant_override("separation", 4)
	_wave_title = UITheme.label("", UITheme.FONT_BODY, UITheme.COLOR_BAD)
	_wave_detail = UITheme.label("", UITheme.FONT_SMALL)
	_wave_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_wave_warning.add_child(_wave_title)
	_wave_warning.add_child(_wave_detail)
	_wave_warning.hide()
	root.add_child(_wave_warning)

	# 右上：友军资源、军队、营地、时间
	var top_right := VBoxContainer.new()
	top_right.name = "TopRight"
	UITheme.anchor(top_right, 1.0, 0.0, Vector2(-8.0, 8.0))
	top_right.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	top_right.alignment = BoxContainer.ALIGNMENT_BEGIN
	root.add_child(top_right)
	resource_label = _right_label(top_right, UITheme.FONT_BODY)
	resource_delta_label = _right_label(top_right, UITheme.FONT_SMALL, UITheme.COLOR_GOOD)
	resource_delta_label.visible = false
	team_label = _right_label(top_right, UITheme.FONT_BODY)
	camp_label = _right_label(top_right, UITheme.FONT_BODY)
	time_label = _right_label(top_right, UITheme.FONT_SMALL, UITheme.COLOR_DIM)

	# 底中：英雄面板（V3-02 起两行，y 572–712，底边距 -8 不变）
	var panel := PanelContainer.new()
	panel.name = "HeroPanel"
	panel.anchor_left = 0.5
	panel.anchor_right = 0.5
	panel.anchor_top = 1.0
	panel.anchor_bottom = 1.0
	panel.offset_left = -300.0
	panel.offset_right = 300.0
	panel.offset_top = -148.0
	panel.offset_bottom = -8.0
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	root.add_child(panel)
	# 第一行头像 / 名字 / 条 / 技能，第二行金币和物品栏 6 格（04）
	var rows := VBoxContainer.new()
	rows.name = "Rows"
	rows.add_theme_constant_override("separation", 8)
	panel.add_child(rows)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	rows.add_child(row)
	portrait = TextureRect.new()
	portrait.name = "Portrait"
	portrait.custom_minimum_size = Vector2(72.0, 72.0)
	portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	portrait.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(portrait)
	var bars := VBoxContainer.new()
	bars.add_theme_constant_override("separation", 4)
	bars.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bars.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(bars)
	var name_row := HBoxContainer.new()
	name_row.add_theme_constant_override("separation", 12)
	name_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bars.add_child(name_row)
	hero_name_label = UITheme.label("", UITheme.FONT_BODY)
	name_row.add_child(hero_name_label)
	hero_status_label = UITheme.label("", UITheme.FONT_SMALL, UITheme.COLOR_DIM)
	name_row.add_child(hero_status_label)
	hp_bar = StatBar.new(Vector2(188.0, 14.0))
	hp_bar.fill_color = Color(0.2, 0.9, 0.25)
	bars.add_child(hp_bar)
	mana_bar = StatBar.new(Vector2(188.0, 12.0))
	mana_bar.fill_color = Color(0.25, 0.55, 1.0)
	bars.add_child(mana_bar)
	xp_bar = StatBar.new(Vector2(188.0, 8.0))
	xp_bar.fill_color = Color(0.85, 0.7, 1.0)
	xp_bar.show_text = false
	bars.add_child(xp_bar)
	var skills := HBoxContainer.new()
	skills.name = "Skills"
	skills.add_theme_constant_override("separation", 4)
	row.add_child(skills)
	for i in SKILL_KEYS.size():
		var b: SkillButton = SkillButton.new()
		b.setup(i, SKILL_KEYS[i])
		skills.add_child(b)
		skill_buttons.append(b)
	# 第二行：金币（V3-02）和物品栏 6 格（V3-04）。整行 414 左右，比第一行（最宽 641）窄，
	# 面板的宽度由第一行决定，不会被这行撑大
	var item_row := HBoxContainer.new()
	item_row.name = "ItemRow"
	item_row.add_theme_constant_override("separation", 4)
	item_row.custom_minimum_size = Vector2(0.0, 40.0)
	item_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rows.add_child(item_row)
	wallet_label = UITheme.label("", UITheme.FONT_BODY, UITheme.COLOR_GOLD)
	wallet_label.name = "WalletLabel"
	wallet_label.custom_minimum_size = Vector2(150.0, 40.0)
	wallet_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	wallet_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	wallet_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	item_row.add_child(wallet_label)
	wallet_delta_label = UITheme.label("", UITheme.FONT_SMALL, UITheme.COLOR_GOOD)
	wallet_delta_label.name = "WalletDeltaLabel"
	wallet_delta_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	wallet_delta_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wallet_delta_label.visible = false
	item_row.add_child(wallet_delta_label)
	# 物品栏 6 格：节点名带格号，方便测试和界面检查点名
	for i in ITEM_SLOT_COUNT:
		var slot := ItemSlotScript.new()
		slot.name = "ItemSlot_%d" % i
		item_row.add_child(slot)
		item_slots.append(slot)

	# 左下：小地图
	var map_frame := PanelContainer.new()
	map_frame.name = "MapFrame"
	UITheme.anchor(map_frame, 0.0, 1.0, Vector2(8.0, -8.0))
	map_frame.grow_vertical = Control.GROW_DIRECTION_BEGIN
	root.add_child(map_frame)
	minimap = Minimap.new()
	map_frame.add_child(minimap)

	# 右下：按键提示
	var help := UITheme.label("右键移动 · A 攻击移动 · QWER 技能\nAlt+左键 进攻 · Alt+右键 防守\nEsc 菜单 · 空格 回到英雄", UITheme.FONT_SMALL, UITheme.COLOR_DIM)
	help.name = "Help"
	help.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	UITheme.anchor(help, 1.0, 1.0, Vector2(-8.0, -8.0))
	help.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	help.grow_vertical = Control.GROW_DIRECTION_BEGIN
	root.add_child(help)

	# 战报与反馈（V2-01）：右上工具栏区域
	battle_feedback = BattleFeedback.new()
	battle_feedback.name = "BattleFeedback"
	root.add_child(battle_feedback)

	# 商店行（V3-05）：右上 x=920–1272、y=160–192。关卡里没有对应据点的按钮隐藏，
	# 清掉守卫以前是灰的；按下去开右上抽屉（各自的店，V3-13）
	var shop_row := HBoxContainer.new()
	shop_row.name = "ShopRow"
	shop_row.add_theme_constant_override("separation", 4)
	_pin_rail(shop_row, UITheme.RAIL.shop_top, UITheme.RAIL.row_height)
	shop_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(shop_row)
	for entry in [["hero_shop", "英雄商店"], ["mercenary", "雇佣兵"], ["lab", "实验室"]]:
		var shop_button := UITheme.button(String(entry[1]), UITheme.FONT_BODY)
		shop_button.name = "ShopButton_%s" % entry[0]
		shop_button.custom_minimum_size = Vector2(0.0, UITheme.RAIL.row_height)
		shop_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for style_name in ["normal", "hover", "pressed", "disabled"]:
			var box: StyleBox = UITheme.build().get_stylebox(style_name, "Button").duplicate()
			box.content_margin_top = 4.0
			box.content_margin_bottom = 4.0
			shop_button.add_theme_stylebox_override(style_name, box)
		shop_button.disabled = true
		shop_button.pressed.connect(open_rail.bind(String(entry[0])))
		shop_row.add_child(shop_button)
		shop_buttons[String(entry[0])] = shop_button

	# 待选行（V3-05）：右上 y=196–228。左半边是队友升级待选入口（V3-08，原蓝图弹窗的入口改的），
	# 右半边 06 放英雄技能待选
	var pending_row := HBoxContainer.new()
	pending_row.name = "PendingRow"
	pending_row.add_theme_constant_override("separation", 4)
	_pin_rail(pending_row, UITheme.RAIL.pending_top, UITheme.RAIL.row_height)
	pending_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(pending_row)
	var half_width := (UITheme.RAIL.width - 4.0) / 2.0
	ally_pending_button = UITheme.button("友军升级待选", UITheme.FONT_BODY)
	ally_pending_button.name = "AllyPendingButton"
	ally_pending_button.custom_minimum_size = Vector2(half_width, 32.0)
	for style_name in ["normal", "hover", "pressed", "disabled"]:
		var box: StyleBox = UITheme.build().get_stylebox(style_name, "Button").duplicate()
		box.content_margin_top = 4.0
		box.content_margin_bottom = 4.0
		ally_pending_button.add_theme_stylebox_override(style_name, box)
	ally_pending_button.visible = false
	ally_pending_button.pressed.connect(open_rail.bind("ally_techs"))
	pending_row.add_child(ally_pending_button)
	# 右半边（V3-06）：不放进 HBox，钉死在待选行的右半（x 1098–1272）——
	# 左半边的待选按钮藏起来时 HBox 会把唯一可见的子控件挪到最左，规格要的是固定半宽的右半
	hero_pending_button = UITheme.button("英雄技能待选", UITheme.FONT_BODY)
	hero_pending_button.name = "HeroPendingButton"
	hero_pending_button.custom_minimum_size = Vector2(half_width, UITheme.RAIL.row_height)
	# 和左半边的队友待选按钮同一套样式：内边距压到 4，按钮才装得进 32 高的行（默认内边距最小高 36）
	for style_name in ["normal", "hover", "pressed", "disabled"]:
		var hero_box: StyleBox = UITheme.build().get_stylebox(style_name, "Button").duplicate()
		hero_box.content_margin_top = 4.0
		hero_box.content_margin_bottom = 4.0
		hero_pending_button.add_theme_stylebox_override(style_name, hero_box)
	hero_pending_button.anchor_left = 1.0
	hero_pending_button.anchor_right = 1.0
	hero_pending_button.offset_left = -half_width - UITheme.RAIL.right
	hero_pending_button.offset_right = -UITheme.RAIL.right
	hero_pending_button.offset_top = UITheme.RAIL.pending_top
	hero_pending_button.offset_bottom = UITheme.RAIL.pending_top + UITheme.RAIL.row_height
	hero_pending_button.visible = false    # 有待选的卡才显示（refresh / state_changed 里更新）
	hero_pending_button.pressed.connect(open_rail.bind("hero_cards"))
	root.add_child(hero_pending_button)

	# 补给条（V2-02）：底中
	sustain_strip = SustainStrip.new()
	sustain_strip.name = "SustainStrip"
	root.add_child(sustain_strip)

	# 命令提示（V2-04）：底中，补给条上方（V3-02 起面板加高一行，这块整体上移）
	command_hint_label = UITheme.label("", UITheme.FONT_BODY, UITheme.COLOR_ALERT)
	command_hint_label.name = "CommandHint"
	command_hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	command_hint_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	command_hint_label.anchor_left = 0.5
	command_hint_label.anchor_right = 0.5
	command_hint_label.anchor_top = 1.0
	command_hint_label.anchor_bottom = 1.0
	command_hint_label.offset_left = -300.0
	command_hint_label.offset_right = 300.0
	command_hint_label.offset_top = -224.0
	command_hint_label.offset_bottom = -192.0
	command_hint_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	command_hint_label.grow_vertical = Control.GROW_DIRECTION_BEGIN
	command_hint_label.visible = false
	root.add_child(command_hint_label)

	# 查看卡（V2-04）：右下
	inspect_panel = InspectPanel.new()
	inspect_panel.name = "InspectPanel"
	root.add_child(inspect_panel)
	# 查看卡最下面的动作按钮（V3-16）：分矿营地的"开矿"，按下转给分矿系统
	inspect_panel.action_pressed.connect(_on_inspect_action)

	# 右上抽屉（V3-05）：打开时盖住战报卡和查看卡的位置，暂停菜单还在它上面。
	# 直接挂在 Root 下：界面越界检查要能如实查它和别的控件重不重叠（宽 328，不压英雄面板）
	rail = RailPanelScript.new()
	rail.name = "RailPanel"
	root.add_child(rail)
	rail.closed.connect(func() -> void: battle_feedback.set_drawer_open(false))
	rail.action_requested.connect(_on_rail_action)
	rail.choice_made.connect(_on_rail_choice)
	rail.later_requested.connect(close_rail)

	# 暂停菜单
	pause_menu = PauseMenu.new()
	pause_menu.name = "PauseMenu"
	root.add_child(pause_menu)


## 把一个控件钉在父控件的右上角：宽和右边距读 UITheme.RAIL，顶部 top、高 height（V3-05）
func _pin_rail(control: Control, top: float, height: float) -> void:
	control.set_anchors_preset(Control.PRESET_TOP_LEFT)
	control.anchor_left = 1.0
	control.anchor_right = 1.0
	control.anchor_top = 0.0
	control.anchor_bottom = 0.0
	control.offset_left = -UITheme.RAIL.width - UITheme.RAIL.right
	control.offset_right = -UITheme.RAIL.right
	control.offset_top = top
	control.offset_bottom = top + height


func _right_label(parent: Control, font_size: int, color: Color = UITheme.COLOR_TEXT) -> Label:
	var l := UITheme.label("", font_size, color)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(l)
	return l
