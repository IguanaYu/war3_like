extends CanvasLayer
## 关卡里的 HUD（PR7）。只读状态、不直接发游戏指令：
## 底栏从左到右是小地图、英雄操作和情报。任务正文与完整操作说明在暂停菜单。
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
## 完整的按键提示在暂停菜单里。
const HELP_TEXT := "右键移动 · A 攻击移动 · QWER 技能\nAlt+左键 进攻 · Alt+右键 防守\nEsc 菜单 · 空格 回到英雄"

var main: Node                       # 关卡场景（main.gd）
var level_label: Label
var objective_label: Label
var alert_label: Label
var _wave_warning: VBoxContainer
var _command_card: VBoxContainer
var _message_slot: Control
var _wave_focus := Vector2.INF
var _wave_title: Label
var _wave_detail: Label
var _next_wave_refresh_at := 0.0
var camp_label: Label                # 指令区信息行：营地进度，只写“营地 3 / 8”（V3-22）
var time_label: Label                # 指令区信息行：用时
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
var rail: RailPanel                       # 抽屉（V3-05）：商店、06 技能三选一、08 队友三选一；V3-22 起贴着底栏往上弹
var shop_buttons: Dictionary = {}        # 商店类型 -> 按钮（V3-05）
var _level_camp_types: Dictionary = {}   # 关卡里有的据点类型：setup 算一次，商店行按它决定显示哪几个按钮
var _rail_kind := ""                     # 抽屉现在开着哪种内容："shop" / "hero_cards" / "ally_techs"（choice_made 按它分给谁）
var _rail_shop := ""                     # 抽屉开着商店时是哪一家："hero_shop" / "mercenary" / "lab"（V3-13，action 按它分给谁）

var _alert_until: float = -1.0
var _alert_focus := Vector2.INF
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
	for i in item_slots.size():
		item_slots[i].bind(game, i)
	portrait.texture = _hero_portrait(hero.stats.sprite)
	minimap.setup(game.camera)
	minimap.set_ally_signal_source(game.hero_command)
	minimap.set_loot_source(game.item_loot)
	minimap.clicked.connect(func(world_pos: Vector2) -> void: game.camera.jump_to(world_pos))
	minimap.camp_clicked.connect(func(camp) -> void: game.hero_command.inspect_target(camp))
	battle_feedback.setup(game)
	if game.sustain != null and is_instance_valid(game.sustain):
		sustain_strip.setup(game.sustain, game.hero_command)
	inspect_panel.setup(game.hero_command, game)
	if is_instance_valid(game.shops):
		game.shops.state_changed.connect(_sync_shop_progress, CONNECT_DEFERRED)
	if game.expansions != null and is_instance_valid(game.expansions):
		game.expansions.state_changed.connect(_on_expansions_changed)
	game.hero_command.command_hint_changed.connect(_on_command_hint_changed)
	# 查看到一个对象时收起详情面板和抽屉（V3-22）：抽屉、查看卡、详情叠在同一列里，只留查看卡
	game.hero_command.inspected_changed.connect(_on_inspected_changed)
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
	pause_menu.briefing_label.text = briefing
	if briefing != "":
		show_alert(briefing, hero.global_position)
	refresh()


## 提示文字（和 EventBus.alert 的参数一致）。同一条连着来只刷新时间
func show_alert(message: String, world_pos: Vector2) -> void:
	var defense := message.begins_with("友军基地受到攻击") or message.begins_with("友军：基地遇袭")
	if not defense and _alert_focus.is_finite() and GameClock.now < _alert_until:
		return
	_alert_focus = world_pos if defense else Vector2.INF
	alert_label.text = ">> " + message
	alert_label["theme_override_colors/font_color"] = UITheme.COLOR_BAD if defense else UITheme.COLOR_ALERT
	alert_label.tooltip_text = message + ("\n点击定位" if defense else "")
	alert_label.mouse_filter = Control.MOUSE_FILTER_STOP
	alert_label.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if defense else Control.CURSOR_ARROW
	_alert_until = GameClock.now + ALERT_SECONDS


func is_showing_alert() -> bool:
	return alert_label.text != ""


## 每帧把英雄、友军的状态抄到界面上
func refresh() -> void:
	if main == null or not is_instance_valid(main):
		return
	var hero = main.hero
	var ally: PlayerState = main.ally_player()
	# 信息行（V3-22）：营地进度只写数字，类型明细在「友军」面板里（main.get_ally_bonus_rows()）
	camp_label.text = "营地 %d / %d" % [main.camps_cleared_by(ally), World.camps.size()]
	time_label.text = UITheme.clock(GameClock.now)
	if GameClock.now >= _next_wave_refresh_at:
		_next_wave_refresh_at = GameClock.now + 0.2
		_refresh_enemy_wave()
		_sync_shop_progress()
	_refresh_hero(hero)
	_refresh_wallet()
	_refresh_items(hero)
	_refresh_shop_row()
	_refresh_hero_pending()
	_refresh_ally_pending()
	_refresh_inspect_action()
	if _alert_until >= 0.0 and GameClock.now >= _alert_until:
		_alert_until = -1.0
		_alert_focus = Vector2.INF
		alert_label.text = ""
		alert_label.tooltip_text = ""
		alert_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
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
		_wave_focus = Vector2.INF
		return
	var source: String = forecast["source_name"]
	_wave_focus = forecast["source_pos"] if forecast["state"] == "scheduled" else forecast["target_pos"]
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
	_wave_warning.tooltip_text = "%s\n%s\n点击定位" % [_wave_title.text, _wave_detail.text]


## 英雄面板第二行的金币（V3-02）。变化提示：增加累进 _wallet_delta 并保留
## wallet.gain_text_seconds（可调，立刻生效），减少只把累计减掉、最少到 0，到期归零。钱包不在时显示"金币 0"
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
	wallet_delta_label.text = ("+%d" % _wallet_delta) if _wallet_delta > 0 else ""


## 物品栏 6 格（V3-04）。英雄没了或无效时 6 格都设成空；
## set_item 里 key 没变就直接返回，不会每帧重设文字
func _refresh_items(hero) -> void:
	for i in item_slots.size():
		var key := ""
		var count := 0
		if hero != null and is_instance_valid(hero) and hero.items != null:
			key = String(hero.items.slots[i])
			count = int(hero.items.counts[i]) if key != "" else 0
		item_slots[i].set_item(key, count)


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


## 打开右下的抽屉（贴着指令区往上弹；V3-05 商店；06 加 "hero_cards"，08 加 "ally_techs"）。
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


## 打开抽屉前的统一动作：收掉待选的命令、查看和拖拽；详情、战报卡让位
## （set_drawer_open 会关掉详情、把正在播的消息收起来。详情、查看卡、抽屉叠在同一列里，只留抽屉）
func _prepare_rail_open() -> void:
	main.hero_command.cancel_pending_targeting()
	main.hero_command.clear_inspection()
	main.camera.cancel_drag()
	battle_feedback.set_drawer_open(true)


## 关闭抽屉。「关闭」按钮和 Esc 都走这里。没开返回 false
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
				# V4-08：三种失败分开说（已经换批 / 本批售罄 / 金币不够）
				var why: String = main.shops.mercenary_failure_reason(id)
				if why == "":
					why = "现在买不了"
				EventBus.alert.emit("没买成：%s" % why, _hero_pos_or_zero())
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


## 升级通知到达时立即刷新。没有升级的清营、整分钟和临时调参也会改变剩余经验。
## 雇佣兵营地（V4-08）多查批号、余量、实际价格和灰态；只有倒计时秒数变了就只改页脚文字
func _sync_shop_progress() -> void:
	if _rail_kind != "shop" or rail.shop_level() == 0:
		return
	if _rail_shop == "mercenary":
		_sync_mercenary_shop()
		return
	if rail.shop_level() != main.shops.neutral_level() or rail.shop_gold() != main.wallet.gold:
		_refresh_open_shop()
	else:
		rail.set_level_tip(main.shops.level_tip())


## 雇佣兵抽屉的刷新判断（V4-08）：批号、等级、余额或任一行（id / 余量 / 价格 / 灰态 / 按钮字）变了
## 才整页重画；只是换批倒计时走了几秒，只更新页脚那一句，不打断点击和滚动
func _sync_mercenary_shop() -> void:
	var request: Dictionary = main.shops.mercenary_request()
	var old: Dictionary = rail.shop_request()
	var changed: bool = int(request.get("batch", 0)) != int(old.get("batch", 0)) \
			or int(request.get("wallet", 0)) != int(old.get("wallet", 0)) \
			or int(request.get("level", 0)) != int(old.get("level", 0)) \
			or _merc_rows_signature(request) != _merc_rows_signature(old)
	if changed:
		rail.show_shop(request)
		return
	rail.set_footer_text(String(request.get("footer_text", "")))
	rail.set_level_tip(main.shops.level_tip())


## 雇佣兵每一行里会变的几项拼成一个字符串，比较用
func _merc_rows_signature(request: Dictionary) -> String:
	var parts: PackedStringArray = []
	for row in request.get("rows", {}).get("buy", []):
		if not (row is Dictionary):
			continue
		parts.append("%s:%d:%s:%s:%s" % [String(row.get("id", "")), int(row.get("left", 0)),
			String(row.get("price_text", "")), str(bool(row.get("disabled", false))),
			String(row.get("action_label", ""))])
	return "|".join(parts)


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
	_message_slot.visible = text == ""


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
		hero_status_label.text = "%.0f 秒后复活" % hero.respawn_time_left()
		hero_status_label["theme_override_colors/font_color"] = UITheme.COLOR_BAD
	elif hero.skill_points > 0:
		hero_status_label.text = "技能点 %d" % hero.skill_points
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


## 查看到一个对象时收起详情面板和抽屉（V3-22）：「友军 / 战报 / 英雄属性」详情、抽屉和查看卡
## 占同一块地方（贴着指令区上方），抽屉在最上层。反过来，开详情会清掉查看、关掉抽屉（battle_feedback），
## 开抽屉会清掉查看、关掉详情（_prepare_rail_open）
func _on_inspected_changed(target) -> void:
	if not is_instance_valid(target):
		return
	if is_instance_valid(battle_feedback) and battle_feedback.is_detail_open():
		battle_feedback.close_detail()
	close_rail()


func is_paused() -> bool:
	return pause_menu.is_open


## 返回暂停菜单的完整按键提示。
func help_text() -> String:
	return HELP_TEXT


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
		if pause_menu.is_open:
			toggle_pause()
			get_viewport().set_input_as_handled()
			return
		if rail != null and is_instance_valid(rail) and rail.is_open():
			close_rail()
			get_viewport().set_input_as_handled()
			return
		if battle_feedback.is_detail_open():
			battle_feedback.close_detail()
			get_viewport().set_input_as_handled()
			return
		if inspect_panel.visible and is_instance_valid(main):
			main.hero_command.clear_inspection()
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

	var bottom := ColorRect.new()
	bottom.name = "BottomBar"
	bottom.color = Color("#171b20")
	bottom.mouse_filter = Control.MOUSE_FILTER_STOP
	bottom.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bottom.offset_top = -UITheme.HUD_HEIGHT
	bottom.offset_bottom = 0.0
	root.add_child(bottom)

	# 细边框标明战场的操作边界，底栏的空白位置接收鼠标，不传给地面。
	var divider := ColorRect.new()
	divider.color = Color("#8c784d")
	divider.mouse_filter = Control.MOUSE_FILTER_IGNORE
	divider.set_anchors_preset(Control.PRESET_TOP_WIDE)
	divider.offset_bottom = 1.0
	bottom.add_child(divider)

	_build_minimap(root)
	_message_slot = _place(root, Control.new(), "BattleMessageSlot", Rect2(420, -120, 328, 20))
	alert_label = UITheme.label("", UITheme.FONT_SMALL, UITheme.COLOR_ALERT)
	alert_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_place(root, alert_label, "AlertLabel", Rect2(168, -120, 244, 20))
	alert_label.gui_input.connect(func(event: InputEvent) -> void: _focus_on_click(event, _alert_focus))
	command_hint_label = UITheme.label("", UITheme.FONT_SMALL, UITheme.COLOR_GOLD)
	command_hint_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	command_hint_label.hide()
	# 占满短消息这一行：V5-04 的两条选目标提示有 561 和 449 像素宽，原来只留 328 会被截成省略号（2026-12-30 合并时查出来的）。
	# 显示时盖住同一行的警报和战报摘要，取消选点以后它们接着显示
	_place(root, command_hint_label, "CommandHint", Rect2(168, -120, 580, 20))
	_build_hero(root)

	var console := _place(root, Control.new(), "ConsoleRight", Rect2(-520, -120, 512, 112), 1.0)
	var info_row := _build_console(console)
	var context_slot := _place(root, Control.new(), "ContextSlot", Rect2(-520, -92, 512, 84), 1.0)

	battle_feedback = BattleFeedback.new()
	battle_feedback.name = "BattleFeedback"
	battle_feedback.toolbar_parent = info_row
	battle_feedback.context_parent = context_slot
	battle_feedback.message_parent = _message_slot
	root.add_child(battle_feedback)
	context_slot.get_node("FeedbackDetail").visibility_changed.connect(_refresh_context_slot)

	inspect_panel = InspectPanel.new()
	inspect_panel.name = "InspectPanel"
	context_slot.add_child(inspect_panel)
	inspect_panel.action_pressed.connect(_on_inspect_action)
	inspect_panel.visibility_changed.connect(_refresh_context_slot)

	rail = RailPanelScript.new()
	rail.name = "RailPanel"
	context_slot.add_child(rail)
	rail.visibility_changed.connect(_refresh_context_slot)
	rail.closed.connect(func() -> void: battle_feedback.set_drawer_open(false))
	rail.action_requested.connect(_on_rail_action)
	rail.choice_made.connect(_on_rail_choice)
	rail.later_requested.connect(close_rail)

	pause_menu = PauseMenu.new()
	pause_menu.name = "PauseMenu"
	pause_menu.set_help_text(HELP_TEXT)
	root.add_child(pause_menu)
	level_label = pause_menu.level_label
	objective_label = pause_menu.objective_label


func _place(parent: Control, control: Control, node_name: String, rect: Rect2, anchor_x := 0.0, anchor_y := 1.0) -> Control:
	control.name = node_name
	control.mouse_filter = Control.MOUSE_FILTER_IGNORE
	UITheme.anchor(control, anchor_x, anchor_y, rect.position)
	control.offset_right += rect.size.x
	control.offset_bottom += rect.size.y
	parent.add_child(control)
	return control


func _hero_portrait(path: String) -> Texture2D:
	if not ResourceLoader.exists(path):
		return null
	var sprite := load(path) as Texture2D
	if sprite == null:
		return null
	var pixels := sprite.get_image()
	if pixels == null:
		return sprite
	var occupied := pixels.get_used_rect()
	if not occupied.has_area():
		return sprite
	var cropped := AtlasTexture.new()
	cropped.atlas = sprite
	cropped.region = Rect2(occupied)
	return cropped


func _build_minimap(root: Control) -> void:
	var map_frame := PanelContainer.new()
	var style := UITheme.panel_box(Color("#10161b"), Color("#5f6b72"), 2)
	style.set_content_margin_all(2.0)
	map_frame.add_theme_stylebox_override("panel", style)
	_place(root, map_frame, "MapFrame", Rect2(8, -120, 148, 112))
	minimap = Minimap.new()
	map_frame.add_child(minimap)


func _build_hero(root: Control) -> void:
	var panel := _place(root, Control.new(), "HeroPanel", Rect2(168, -100, 580, 96))
	var rows := VBoxContainer.new()
	rows.name = "Rows"
	rows.set_anchors_preset(Control.PRESET_FULL_RECT)
	rows.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rows.add_theme_constant_override("separation", 4)
	panel.add_child(rows)

	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.custom_minimum_size.y = 60.0
	rows.add_child(row)
	portrait = TextureRect.new()
	portrait.name = "Portrait"
	portrait.custom_minimum_size = Vector2(48.0, 48.0)
	portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	portrait.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(portrait)

	var bars := VBoxContainer.new()
	bars.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bars.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bars.add_theme_constant_override("separation", 3)
	row.add_child(bars)
	var name_row := HBoxContainer.new()
	name_row.add_theme_constant_override("separation", 8)
	name_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bars.add_child(name_row)
	hero_name_label = UITheme.label("", UITheme.FONT_BODY)
	name_row.add_child(hero_name_label)
	hero_status_label = UITheme.label("", UITheme.FONT_SMALL, UITheme.COLOR_DIM)
	name_row.add_child(hero_status_label)
	hp_bar = StatBar.new(Vector2(148.0, 14.0))
	hp_bar.fill_color = Color(0.2, 0.9, 0.25)
	bars.add_child(hp_bar)
	mana_bar = StatBar.new(Vector2(148.0, 12.0))
	mana_bar.fill_color = Color(0.25, 0.55, 1.0)
	bars.add_child(mana_bar)
	xp_bar = StatBar.new(Vector2(148.0, 6.0))
	xp_bar.fill_color = Color(0.85, 0.7, 1.0)
	xp_bar.show_text = false
	bars.add_child(xp_bar)

	var skills := HBoxContainer.new()
	skills.name = "Skills"
	skills.mouse_filter = Control.MOUSE_FILTER_IGNORE
	skills.add_theme_constant_override("separation", 4)
	row.add_child(skills)
	for i in SKILL_KEYS.size():
		var skill := SkillButton.new()
		skill.setup(i, SKILL_KEYS[i])
		skills.add_child(skill)
		skill_buttons.append(skill)

	var item_row := HBoxContainer.new()
	item_row.name = "ItemRow"
	item_row.add_theme_constant_override("separation", 4)
	item_row.custom_minimum_size.y = 28.0
	item_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rows.add_child(item_row)
	wallet_label = UITheme.label("", UITheme.FONT_SMALL, UITheme.COLOR_GOLD)
	wallet_label.name = "WalletLabel"
	wallet_label.custom_minimum_size.x = 80.0
	item_row.add_child(wallet_label)
	wallet_delta_label = UITheme.label("", UITheme.FONT_SMALL, UITheme.COLOR_GOOD)
	wallet_delta_label.name = "WalletDeltaLabel"
	wallet_delta_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	wallet_delta_label.custom_minimum_size.x = 40.0
	item_row.add_child(wallet_delta_label)
	for i in ITEM_SLOT_COUNT:
		var slot := ItemSlotScript.new()
		slot.name = "ItemSlot_%d" % i
		UITheme.set_button_height(slot, 28.0)
		item_row.add_child(slot)
		item_slots.append(slot)
	sustain_strip = SustainStrip.new()
	sustain_strip.name = "SustainStrip"
	sustain_strip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	item_row.add_child(sustain_strip)


func _build_console(console: Control) -> HBoxContainer:
	var info_line := HBoxContainer.new()
	info_line.add_theme_constant_override("separation", 8)
	_place(console, info_line, "InfoLine", Rect2(0, 0, 512, 24), 0.0, 0.0)

	time_label = UITheme.label("", UITheme.FONT_SMALL, UITheme.COLOR_DIM)
	time_label.name = "TimeLabel"
	time_label.custom_minimum_size.x = 52.0
	info_line.add_child(time_label)
	camp_label = UITheme.label("", UITheme.FONT_SMALL)
	camp_label.name = "CampLabel"
	camp_label.custom_minimum_size.x = 88.0
	info_line.add_child(camp_label)
	_wave_warning = VBoxContainer.new()
	_wave_warning.name = "EnemyWaveWarning"
	_wave_warning.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_wave_warning.mouse_filter = Control.MOUSE_FILTER_STOP
	_wave_warning.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_wave_warning.gui_input.connect(func(event: InputEvent) -> void: _focus_on_click(event, _wave_focus))
	info_line.add_child(_wave_warning)
	_wave_title = UITheme.label("", UITheme.FONT_SMALL, UITheme.COLOR_DIM)
	_wave_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_wave_title.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_wave_warning.add_child(_wave_title)
	_wave_detail = UITheme.label("", UITheme.FONT_SMALL)
	_wave_detail.hide()
	_wave_warning.add_child(_wave_detail)
	var menu := UITheme.compact_button("菜单", UITheme.FONT_SMALL, 24.0)
	menu.name = "PauseMenuButton"
	menu.tooltip_text = "关卡目标和操作说明 · Esc"
	menu.pressed.connect(toggle_pause)
	info_line.add_child(menu)

	var console_panel := _place(console, Control.new(), "ConsolePanel", Rect2(0, 28, 512, 84), 0.0, 0.0)
	var console_body := Control.new()
	console_body.name = "ConsoleBody"
	console_body.set_anchors_preset(Control.PRESET_FULL_RECT)
	console_body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	console_panel.add_child(console_body)
	_command_card = VBoxContainer.new()
	_command_card.name = "CommandCard"
	_command_card.set_anchors_preset(Control.PRESET_FULL_RECT)
	_command_card.add_theme_constant_override("separation", 2)
	_command_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	console_body.add_child(_command_card)

	var shop_row := _add_console_row("ShopRow")
	for entry in [["hero_shop", "英雄商店"], ["mercenary", "雇佣兵"], ["lab", "实验室"]]:
		var shop_button := UITheme.compact_button(String(entry[1]), UITheme.FONT_SMALL, 26.0)
		shop_button.name = "ShopButton_%s" % entry[0]
		shop_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		shop_button.disabled = true
		shop_button.pressed.connect(open_rail.bind(String(entry[0])))
		shop_row.add_child(shop_button)
		shop_buttons[String(entry[0])] = shop_button
	var details := _add_console_row("InfoRow")
	var pending_row := _add_console_row("PendingRow")
	ally_pending_button = _add_pending_button(pending_row, "AllyPendingButton", "ally_techs")
	hero_pending_button = _add_pending_button(pending_row, "HeroPendingButton", "hero_cards")
	return details


func _add_console_row(node_name: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = node_name
	row.add_theme_constant_override("separation", 4)
	row.custom_minimum_size.y = 26.0
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_command_card.add_child(row)
	return row


func _add_pending_button(row: HBoxContainer, node_name: String, kind: String) -> Button:
	var holder := Control.new()
	holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(holder)
	var button := UITheme.compact_button("", UITheme.FONT_SMALL, 26.0)
	button.name = node_name
	button.set_anchors_preset(Control.PRESET_FULL_RECT)
	button.hide()
	button.pressed.connect(open_rail.bind(kind))
	holder.add_child(button)
	return button


func _refresh_context_slot() -> void:
	if not is_instance_valid(rail) or not is_instance_valid(inspect_panel):
		return
	_command_card.visible = not (rail.visible or inspect_panel.visible or battle_feedback.is_detail_open())


func _focus_on_click(event: InputEvent, world_pos: Vector2) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed \
			and world_pos.is_finite() and not is_world_input_blocked():
		main.camera.jump_to(world_pos)
