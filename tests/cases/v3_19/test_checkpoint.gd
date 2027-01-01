extends "res://tests/support/test_case.gd"
## V3-19B 波前存档的玩法（规格 19B 6.3；面板和流程沿用规格 19 第 4 节）：教学关上——
## 存档点跟着波走（130 / 280 / 550 / 730 / 910 秒各一次，只留最近的，本地文件跟着变）；
## 第一波以前倒下直接结算；10:00 那波在场时倒下先问一句（不发 level_ended、树暂停、面板出来、功勋不动）；
## 「放弃本局」照旧结算、功勋入账、存档删掉；「回到存档点重打」重开一局回到 9:10、提示一句、功勋不动；
## 不限次数；存档提前量能调（重开本局生效）；赢了删存档。
## SaveData.file_path 和 LevelSave.dir 都指到别的目录，不碰玩家的真存档。

const StateDump := preload("res://tests/support/state_dump.gd")
const LevelSaveScript := preload("res://scripts/systems/level_save.gd")

const TEST_DIR := "user://test_v3_19_checkpoint/"
const LEVEL := "tutorial"
const RESULT_FRAMES := 200        # 主基地倒下以后 2 秒才弹结算（shell.RESULT_DELAY）
const CHECKPOINTS := [[130.0, "w_0300"], [280.0, "w_0530"], [550.0, "w_1000"], [730.0, "w_1300"], [910.0, "w_1600"]]

var shell = null
var _save_path: String = ""
var _old_dir: String = ""
var _ended: Array = []
var _rollbacks: Array = []


func setup() -> void:
	World.reset()
	PathGrid.setup(Rect2(0, 0, 2560, 1920))
	World.rng.seed = 73
	tree.paused = false
	# 无头模式下窗口默认不是 1280 x 720，界面按错的尺寸排版
	tree.root.size = Vector2i(1280, 720)
	_save_path = SaveData.file_path
	SaveData.file_path = "user://test_v3_19_checkpoint_meta.json"
	SaveData.reset()
	_old_dir = LevelSaveScript.dir
	LevelSaveScript.dir = TEST_DIR
	DirAccess.make_dir_recursive_absolute(TEST_DIR)
	LevelSaveScript.erase(LEVEL)
	_ended = []
	_rollbacks = []
	listen(EventBus.level_ended, func(result: String) -> void: _ended.append(result))
	listen(EventBus.rollback_requested, func(_state: Dictionary) -> void: _rollbacks.append(true))


func teardown() -> void:
	super.teardown()
	tree.paused = false
	_close_shell()
	tree.root.get_node("Tuning").reset_all()
	tree.root.get_node("DataRegistry").reload_all()
	SaveData.file_path = _save_path
	SaveData.load_data()
	LevelSaveScript.erase(LEVEL)
	LevelSaveScript.dir = _old_dir


func _close_shell() -> void:
	if shell != null and is_instance_valid(shell):
		shell.free()
	shell = null
	World.reset()


func _open_shell() -> void:
	_close_shell()
	tree.paused = false
	shell = (load("res://scenes/shell.tscn") as PackedScene).instantiate()
	tree.root.add_child(shell)
	await frames(3)


## 开一局教学关（从壳开，和玩家一样）
func _start() -> void:
	await _open_shell()
	shell.start_level(LEVEL)
	await frames(3)


## 把时钟拨到 t 秒，等几拍让各个系统跟上
func _jump(t: float) -> void:
	GameClock.now = t
	await frames(3)


## 走到“9:10 存了档，10:00 的大波在场”这一步（教学关）
func _to_wave_on_field() -> void:
	await _start()
	# 先让英雄有点进步：清掉基地旁第一座营地的守卫（升级、拿到清营的金币），带得走的几样才有东西可比
	var game: Node = shell.game
	for camp in World.camps:
		if is_instance_valid(camp) and not camp.is_captured and not camp.guards.is_empty():
			# 英雄要站在营地圈里：经验只给离得近的英雄
			game.hero.teleport_to(camp.global_position)
			await frames(1)
			for g in camp.guards.duplicate():
				if is_instance_valid(g) and not g.dead:
					g.take_damage(99999.0, game.hero, "spell", true)
			break
	await frames(30)
	await _jump(550.0)
	eq(String(shell.game.checkpoint_wave_id), "w_1000", "9:10 存了档（10:00 那波的存档点）")
	await _jump(601.0)
	var waves: Node = shell.game.enemy_wave_controller()
	ok(await wait_until(func() -> bool: return String(waves.snapshot()["waves"]["w_1000"]["state"]) == "active", 120),
		"10:00 的大波出发了")
	await _jump(620.0)


## 拆掉友军主基地，等面板出来
func _fall_hall() -> void:
	var old = shell.game
	shell.game.side("ally")["hall"].take_damage(100000.0, null, "normal", true)
	ok(await wait_until(func() -> bool: return tree.paused and is_instance_valid(old) and old.hud.is_retry_showing(), 120),
		"战场停住、“这一波没守住”的面板出来了")


func _panel_text() -> String:
	var panel = shell.game.hud.retry_panel
	var text: String = String((panel.get_node("Center/Panel/Box/Title") as Label).text)
	text += "\n" + String((panel.get_node("Center/Panel/Box/WaveLine") as Label).text)
	text += "\n" + String((panel.get_node("Center/Panel/Box/AskLine") as Label).text)
	return text


func _press(name: String) -> void:
	(shell.game.hud.retry_panel.get_node("Center/Panel/Box/Buttons/" + name) as Button).pressed.emit()


## 存档点里玩家带得走的几样（和读档以后对照用）
func _kept(state: Dictionary) -> Dictionary:
	var buildings: Array = []
	for b in state.get("buildings", []):
		if String(b.get("side", "")) == "ally":
			buildings.append("%s@%s" % [String(b.get("key", "")), str(b.get("cells", []))])
	buildings.sort()
	return {"hero_level": int(state.get("hero", {}).get("level", 1)),
		"hero_xp": float(state.get("hero", {}).get("xp", 0.0)),
		"skill_points": int(state.get("hero", {}).get("skill_points", 0)),
		"items": str(state.get("hero", {}).get("items", [])),
		"gold": int(state.get("wallet", {}).get("gold", 0)),
		"cards": str(state.get("cards", {}).get("owned", [])),
		"buildings": buildings}


## 现在这一局里同样的几样
func _kept_now(game: Node) -> Dictionary:
	var buildings: Array = []
	for b in World.buildings:
		if is_instance_valid(b) and not b.dead and b.player == game.ally_player():
			buildings.append("%s@%s" % [String(b.stats.key), str(LevelSaveScript._cell_list(b.cells))])
	buildings.sort()
	# 物品栏照存档里的形状抄（V4-06 起每格是 {"key", "count"}）
	var items: Array = []
	for i in game.hero.items.slots.size():
		items.append({"key": String(game.hero.items.slots[i]), "count": int(game.hero.items.counts[i])})
	return {"hero_level": int(game.hero.level), "hero_xp": float(game.hero.xp),
		"skill_points": int(game.hero.skill_points), "items": str(items),
		"gold": int(game.wallet.gold), "cards": str(Array(game.skill_upgrades._owned)),
		"buildings": buildings}


# ---------------------------------------------------------------------------
# 存档点
# ---------------------------------------------------------------------------

## 存档点：教学关 130、280、550、730、910 秒各存一次；永远只留最近的一个；本地文件跟着变
func test_checkpoints_follow_waves() -> void:
	await _start()
	var game: Node = shell.game
	eq(game.checkpoint_wave_id, "", "开局没有存档点")
	ok(not LevelSaveScript.has_file(LEVEL), "开局没有存档文件")
	for entry in CHECKPOINTS:
		var t: float = entry[0]
		var wave_id: String = entry[1]
		GameClock.now = t - 1.0
		await frames(3)
		var before := String(game.checkpoint_wave_id)
		ok(String(LevelSaveScript.read(LEVEL).get("wave_id", "")) != wave_id, "%.0f 秒的前一秒还没到 %s 的存档点" % [t, wave_id])
		GameClock.now = t
		await frames(3)
		eq(String(game.checkpoint_wave_id), wave_id, "%.0f 秒：存档点换成 %s" % [t, wave_id])
		var file: Dictionary = LevelSaveScript.read(LEVEL)
		ok(bool(file.get("ok", false)), "本地文件读得出来")
		eq(String(file.get("kind", "")), "checkpoint", "是波前自动存的")
		eq(String(file.get("wave_id", "")), wave_id, "文件里记着是哪一波的存档点")
		ok(absf(float(file.get("state", {}).get("time", -1.0)) - t) < 2.0, "存档的时刻是 %.0f 秒左右" % t)
		ok(before != wave_id, "换成了新的一波")
	ok(game.checkpoint_state.get("checkpoint", {}).is_empty(), "波前的档里不再套着上一个存档点")
	_close_shell()


# ---------------------------------------------------------------------------
# 先问再结算
# ---------------------------------------------------------------------------

## 第一波以前（100 秒）拆友军主堡：直接失败，出结算画面（12 的规矩），没有存档文件
func test_defeat_before_first_wave() -> void:
	await _start()
	await _jump(100.0)
	var merits_before: int = SaveData.merits
	shell.game.side("ally")["hall"].take_damage(100000.0, null, "normal", true)
	ok(await wait_until(func() -> bool: return shell.result_screen.visible, RESULT_FRAMES), "直接出结算画面")
	eq(_ended, ["defeat"], "发了 level_ended（defeat）")
	eq(SaveData.merits, merits_before + 20, "功勋按 12 的规矩：没有清营，补 20")
	ok(not shell.game.hud.is_retry_showing(), "没有弹“这一波没守住”的面板")
	ok(not LevelSaveScript.has_file(LEVEL), "没有存档文件")


## 620 秒（10:00 那波在场）拆友军主基地：没有 level_ended，树暂停，面板出来，标题和两句都对；功勋没变
func test_hall_falls_during_wave_asks_first() -> void:
	await _to_wave_on_field()
	var merits_before: int = SaveData.merits
	ok(LevelSaveScript.has_file(LEVEL), "9:10 的存档在本地")
	await _fall_hall()
	eq(_ended, [], "没有发 level_ended")
	ok(tree.paused, "战场停着")
	ok(bool(shell.game.awaiting_retry), "关卡在等玩家选")
	var text := _panel_text()
	print("    面板上的字：%s" % text.replace("\n", " / "))
	ok(text.contains("这一波没守住"), "标题：%s" % text)
	ok(text.contains("友军主基地被拆了（10:00 的大波）"), "第一句写没守住的是哪一波：%s" % text)
	ok(text.contains("回到存档点（9:10）重打，还是放弃这一局？"), "第二句写存档点的时刻：%s" % text)
	eq(SaveData.merits, merits_before, "功勋没动（还没结算）")
	ok(LevelSaveScript.has_file(LEVEL), "存档文件还在（还能回去）")


## 点「放弃本局」：面板关了，level_ended("defeat")，功勋按 12 的规矩入账，存档文件删了
func test_give_up_settles_and_deletes_save() -> void:
	await _to_wave_on_field()
	await _fall_hall()
	var merits_before: int = SaveData.merits
	var camps: int = shell.game.camps_cleared_by(shell.game.ally_player())
	_press("GiveUpButton")
	ok(await wait_until(func() -> bool: return shell.result_screen.visible, RESULT_FRAMES), "结算画面出来了")
	eq(_ended, ["defeat"], "放弃本局才算输")
	ok(camps > 0, "这一局清过营地（功勋的账才有东西可查）")
	eq(SaveData.merits, merits_before + camps * 10 + 20, "功勋按 12 的规矩入账：清营每个 10，再补 20")
	ok(not LevelSaveScript.has_file(LEVEL), "存档文件删了")
	ok(_rollbacks.is_empty(), "没有回到存档点")


## 点「回到存档点重打」：场景重建，回到 9:10，带得走的几样和存档时一样，提示“上次这一波没守住”，功勋没变
func test_rollback_restores_checkpoint() -> void:
	await _to_wave_on_field()
	var old = shell.game
	var saved: Dictionary = old.checkpoint_state.duplicate(true)
	var kept: Dictionary = _kept(saved)
	var merits_before: int = SaveData.merits
	await _fall_hall()
	# 旧场景马上要被释放：等待的条件里只记它的实例 ID，不把它捕获进 lambda（捕获的对象被释放会报错）
	var old_id: int = old.get_instance_id()
	_press("RetryButton")
	ok(await wait_until(func() -> bool: return is_instance_valid(shell.game) and shell.game.get_instance_id() != old_id, 240), "重开了一局")
	await frames(3)
	var game: Node = shell.game
	eq(_rollbacks.size(), 1, "关卡把存档点交给了壳")
	eq(_ended, [], "没有结算（重打不算输）")
	ok(not tree.paused, "战场恢复")
	ok(not shell._loading_mask.visible, "“回到存档点…”的遮罩拿掉了")
	ok(absf(GameClock.now - 550.0) < 1.0, "回到 9:10（现在 %.1f 秒）" % GameClock.now)
	ok(String(game.hud.alert_label.text).contains("上次这一波没守住，这次想怎么改"), "左上角的提示：%s" % game.hud.alert_label.text)
	eq(String(game.checkpoint_wave_id), "w_1000", "存档点还是 9:10 那一个")
	var now_kept: Dictionary = _kept_now(game)
	for key in ["hero_level", "hero_xp", "skill_points", "items", "gold", "cards", "buildings"]:
		if key == "buildings":
			eq(str(now_kept[key]), str(kept[key]), "队友的建筑和存档时一样")
		else:
			eq(now_kept[key], kept[key], "%s 和存档时一样" % key)
	print("    回到存档点：%d 级、%.0f 经验、金币 %d、技能卡 %s、友军建筑 %d 栋" % [
		now_kept["hero_level"], now_kept["hero_xp"], now_kept["gold"], now_kept["cards"], (now_kept["buildings"] as Array).size()])
	eq(SaveData.merits, merits_before, "功勋没动")
	# 回去以后那一波还没出发：预警框照常显示 10:00 的大波
	await _jump(560.0)
	eq(String(game.enemy_wave_controller().snapshot()["waves"]["w_1000"]["state"]), "scheduled", "回去以后 10:00 那波还没出发")
	ok(String(game.hud._wave_title.text).contains("大波"), "平时就预告着大波：%s" % game.hud._wave_title.text)
	var file: Dictionary = LevelSaveScript.read(LEVEL)
	ok(bool(file.get("ok", false)) and String(file.get("wave_id", "")) == "w_1000", "本地文件还是 9:10 那个存档点")


## 重打以后再倒一次：还能再回；这次选放弃
func test_unlimited_rollbacks() -> void:
	await _to_wave_on_field()
	await _fall_hall()
	var merits_before: int = SaveData.merits
	var first_id: int = shell.game.get_instance_id()
	_press("RetryButton")
	ok(await wait_until(func() -> bool: return is_instance_valid(shell.game) and shell.game.get_instance_id() != first_id, 240), "第一次重打")
	await frames(3)
	await _jump(601.0)
	var waves: Node = shell.game.enemy_wave_controller()
	ok(await wait_until(func() -> bool: return String(waves.snapshot()["waves"]["w_1000"]["state"]) == "active", 120), "10:00 的大波又来了")
	await _jump(620.0)
	await _fall_hall()
	eq(_rollbacks.size(), 1, "第二次倒下又在问")
	eq(_ended, [], "还是没有结算")
	eq(SaveData.merits, merits_before, "功勋没动")
	var second_id: int = shell.game.get_instance_id()
	_press("RetryButton")
	ok(await wait_until(func() -> bool: return is_instance_valid(shell.game) and shell.game.get_instance_id() != second_id, 240),
		"第二次重打也回去了")
	await frames(3)
	eq(String(shell.game.checkpoint_wave_id), "w_1000", "存档点还在")
	eq(_rollbacks.size(), 2, "两次都回到存档点")
	ok(absf(GameClock.now - 550.0) < 1.0, "还是回到 9:10")


# ---------------------------------------------------------------------------
# 改了数据行为跟着变；赢了
# ---------------------------------------------------------------------------

## 存档提前量改成 40 秒：下一局 560 秒（10:00 那波的 40 秒前）就存档，550 秒还没有（重开本局生效）
func test_tuning_shifts_checkpoint() -> void:
	var tuning = tree.root.get_node("Tuning")
	ok(bool(tuning.set_value("constants.retry.seconds_before_wave", 40.0, false)["ok"]), "提前量改成 40 秒")
	await _start()
	await _jump(559.0)
	ok(String(shell.game.checkpoint_wave_id) != "w_1000", "559 秒还没到 10:00 那波的存档点")
	await _jump(560.0)
	eq(String(shell.game.checkpoint_wave_id), "w_1000", "560 秒存了档")
	tuning.reset_all()
	tree.root.get_node("DataRegistry").reload_all()


## 赢了（拆掉敌方主堡）：存档文件删了
func test_victory_deletes_save() -> void:
	await _start()
	await _jump(550.0)
	ok(LevelSaveScript.has_file(LEVEL), "9:10 的存档在本地")
	var merits_before: int = SaveData.merits
	shell.game.side("enemy")["hall"].take_damage(100000.0, null, "normal", true)
	ok(await wait_until(func() -> bool: return shell.result_screen.visible, RESULT_FRAMES), "赢了的结算画面出来了")
	eq(_ended, ["victory"], "赢了")
	ok(not LevelSaveScript.has_file(LEVEL), "存档文件删了")
	ok(SaveData.merits > merits_before, "赢了有功勋")
