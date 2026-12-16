extends SceneTree
## 界面越界 / 重叠检查（PR7 起，verify.bat 的第 4 步）。用 ui_safety 插件的校验器把每个画面扫一遍：
## 标题、选关、养成、关卡里的 HUD、暂停菜单、结算。在工程根目录运行：
##   godot --headless --path . --script res://tests/check_ui.gd
## 退出码：0 = 全部画面没有问题，1 = 有越界或重叠（详情看输出），2 = 校验器没加载上。
## 改了任何界面（HUD、菜单、按钮）之后都要跑。热键 F3 能在窗口里把所有控件的框画出来。

const TUTORIAL := "tutorial"


func _initialize() -> void:
	_run()


func _run() -> void:
	await process_frame
	# 无头模式下窗口默认不是工程的 1280 x 720，布局会按错的尺寸算
	root.size = Vector2i(1280, 720)
	await process_frame
	var validator: Node = root.get_node_or_null("UIBoundsValidator")
	if validator == null:
		print("[UI CHECK] ERROR: UIBoundsValidator autoload not found")
		quit(2)
		return
	var world: Node = root.get_node("World")
	var bus: Node = root.get_node("EventBus")
	var save: Node = root.get_node("SaveData")
	var real_save_path: String = save.file_path
	save.file_path = "user://ui_check_save.json"
	# 局内存档（V3-19B）：关卡一到存档点就往本地写文件，界面检查里指到别的目录，不写玩家的真目录
	var level_save_script: GDScript = load("res://scripts/systems/level_save.gd")
	level_save_script.dir = "user://ui_check_level_save/"
	for level_key in ["tutorial", "standard", "boss"]:
		level_save_script.erase(level_key)
	var shell: Node = (load("res://scenes/shell.tscn") as PackedScene).instantiate()
	root.add_child(shell)
	var problems := 0
	problems += await _check(validator, "title")
	shell._go_to_level_select()
	problems += await _check(validator, "level select")
	# 选关画面上的「继续」（V3-19B）：给两关各造一个存档（教学关是波前自动存的、标准关是玩家自己存的），
	# 第三关没有；没解锁的关卡不显示「继续」，所以先把标准关解锁。查完把档删掉
	save._unlocked["standard"] = true
	level_save_script.write("tutorial", {"time": 550.0, "level_key": "tutorial"}, "checkpoint", "w_1000")
	level_save_script.write("standard", {"time": 623.0, "level_key": "standard"}, "manual")
	shell.select_screen.refresh()
	await process_frame
	for viewport_size in [Vector2i(1280, 720), Vector2i(1024, 768)]:
		root.size = viewport_size
		await process_frame
		await process_frame
		problems += await _check(validator, "level select with continue %s" % viewport_size)
	root.size = Vector2i(1280, 720)
	for level_key in ["tutorial", "standard"]:
		level_save_script.erase(level_key)
	shell.select_screen.refresh()
	await process_frame
	# 养成画面（V3-15）：给够功勋，大法师页签和通用页签（多"开局带"一行）各查一遍
	save.merits = 2000
	shell.show_meta(shell.select_screen)
	await physics_frame
	problems += await _check(validator, "meta screen")
	var general_tab: Button = shell.meta_screen.find_child("Tab_general", true, false)
	if general_tab != null:
		general_tab.set_pressed(true)
		await physics_frame
		problems += await _check(validator, "meta screen general")
		shell.meta_screen.find_child("Tab_archmage", true, false).set_pressed(true)
		await physics_frame
	shell._back_from_meta()
	await physics_frame
	shell.start_level(TUTORIAL)
	problems += await _check(validator, "game hud")
	var first_camp = world.camps[0]
	shell.game.hero.teleport_to(first_camp.global_position)
	for guard in first_camp.guards.duplicate():
		guard.take_damage(10000.0, shell.game.hero, "spell", true)
	problems += await _check(validator, "ally pending button")
	# 右下指令区（V3-22）：一个待选入口亮着的时候；「友军」「英雄属性」详情各开一次。
	# 1280 x 720 和 1024 x 768 各查一遍（窗口变高时底栏整体下移，面板要跟着走）
	for viewport_size in [Vector2i(1280, 720), Vector2i(1024, 768)]:
		root.size = viewport_size
		await process_frame
		await process_frame
		problems += await _check(validator, "command card %s" % viewport_size)
		shell.game.hud.battle_feedback._open_detail("ally")
		problems += await _check(validator, "ally detail %s" % viewport_size)
		shell.game.hud.battle_feedback._open_detail("hero")
		problems += await _check(validator, "hero detail %s" % viewport_size)
		shell.game.hud.battle_feedback.close_detail()
	root.size = Vector2i(1280, 720)
	# 战报消息（V3-22 起是左上的几行字）：发一条，趁它在台上查一遍，再等它消失
	bus.battle_feedback.emit({
		"kind": "camp_capture",
		"title": "已占领豺狼人营地",
		"source_id": "camp:test:message",
		"world_pos": Vector2(640, 520),
		"lines": [
			{"audience": "hero", "label": "清营经验", "before": 0.0, "after": 120.0, "delta": 120.0, "unit": "点"},
			{"audience": "ally", "label": "采集收入", "before": 100.0, "after": 120.0, "delta": 20.0, "unit": "%"},
		],
	})
	problems += await _check(validator, "battle message")
	for i in 250:
		await physics_frame
	# 队友科技抽屉（V3-08）：清掉教学第一营以后开抽屉，1280 x 720 和 1024 x 768 各查一遍
	for viewport_size in [Vector2i(1280, 720), Vector2i(1024, 768)]:
		root.size = viewport_size
		shell.game.hud.open_rail("ally_techs")
		problems += await _check(validator, "ally techs drawer %s" % viewport_size)
		shell.game.hud.close_rail()
	root.size = Vector2i(1280, 720)
	# 抽屉（V3-05）：清掉英雄商店以后开买页，再切卖页；尺寸换 1024 x 768 再各查一遍
	var shop_camp: Node = null
	for camp2 in world.camps:
		if is_instance_valid(camp2) and camp2.camp_instance_id == "tutorial_shop":
			shop_camp = camp2
	if shop_camp != null:
		shell.game.hero.teleport_to(shop_camp.global_position)
		for guard in shop_camp.guards.duplicate():
			guard.take_damage(10000.0, shell.game.hero, "spell", true)
		for viewport_size in [Vector2i(1280, 720), Vector2i(1024, 768)]:
			root.size = viewport_size
			shell.game.hud.open_rail("shop")
			problems += await _check(validator, "hero shop drawer %s" % viewport_size)
			shell.game.hud.rail.get_node("Panel/Box/FooterRow/Tab_sell").pressed.emit()
			problems += await _check(validator, "hero shop sell %s" % viewport_size)
			shell.game.hud.close_rail()
		root.size = Vector2i(1280, 720)
		# 技能卡抽屉（V3-06）：让英雄学一次暴风雪，右下指令区亮出入口，抽屉开起来查两个尺寸
		shell.game.hero.skill_points += 1
		shell.game.hero.learn_skill(0)
		# 两个待选入口都亮着的时候（V3-22：都在右下指令区的待选行上）
		problems += await _check(validator, "command card with both pending")
		for viewport_size in [Vector2i(1280, 720), Vector2i(1024, 768)]:
			root.size = viewport_size
			shell.game.hud.open_rail("hero_cards")
			problems += await _check(validator, "hero cards drawer %s" % viewport_size)
			shell.game.hud.close_rail()
		root.size = Vector2i(1280, 720)
	var clock: Node = root.get_node("GameClock")
	clock.now = 160.0
	await physics_frame
	problems += await _check(validator, "enemy wave warning")
	root.size = Vector2i(1920, 720)
	problems += await _check(validator, "enemy wave warning ultrawide")
	root.size = Vector2i(1280, 720)
	shell.game.enemy_wave_controller().shutdown()
	shell.game.hud._refresh_enemy_wave()
	# 战报与详情面板（V2-01）：先发一条战报，再打开详情面板检查布局
	bus.battle_feedback.emit({
		"kind": "camp_capture",
		"title": "已占领豺狼人营地",
		"source_id": "camp:test",
		"world_pos": Vector2(640, 520),
		"lines": [
			{"audience": "hero", "label": "清营经验", "before": 0.0, "after": 120.0, "delta": 120.0, "unit": "点"},
			{"audience": "ally", "label": "采集收入", "before": 100.0, "after": 120.0, "delta": 20.0, "unit": "%"},
		],
	})
	await physics_frame
	shell.game.hud.battle_feedback._open_detail("report")
	problems += await _check(validator, "feedback detail")
	shell.game.hud.battle_feedback.close_detail()
	shell.game.hud.toggle_pause()
	problems += await _check(validator, "pause menu with save (1280, 720)")
	root.size = Vector2i(1024, 768)
	await process_frame
	await process_frame
	problems += await _check(validator, "pause menu with save (1024, 768)")
	root.size = Vector2i(1280, 720)
	await process_frame
	shell.game.hud.toggle_pause()
	await physics_frame
	bus.level_ended.emit("victory")
	for i in 150:      # 结算画面在主基地倒下两秒后出现
		await physics_frame
	problems += await _check(validator, "result")
	# 商店抽屉（V3-13）：标准关清掉雇佣兵营地和实验室以后各开一次，两个尺寸都查
	shell.start_level("standard")
	await physics_frame
	await physics_frame
	for camp_id in ["std_merc", "std_lab"]:
		var new_camp: Node = null
		for camp3 in world.camps:
			if is_instance_valid(camp3) and camp3.camp_instance_id == camp_id:
				new_camp = camp3
		if new_camp == null:
			print("  失败: 标准关没有据点 %s，商店抽屉查不了" % camp_id)
			problems += 1
			continue
		shell.game.hero.teleport_to(new_camp.global_position)
		await physics_frame
		for guard in new_camp.guards.duplicate():
			guard.take_damage(10000.0, shell.game.hero, "spell", true)
		await physics_frame
	for viewport_size in [Vector2i(1280, 720), Vector2i(1024, 768)]:
		root.size = viewport_size
		shell.game.hud.open_rail("mercenary")
		problems += await _check(validator, "mercenary shop drawer %s" % viewport_size)
		shell.game.hud.close_rail()
		shell.game.hud.open_rail("lab")
		problems += await _check(validator, "lab shop drawer %s" % viewport_size)
		shell.game.hud.close_rail()
	root.size = Vector2i(1280, 720)
	# 查看卡的动作按钮（V3-16）：选中清掉的分矿营地，1280 x 720 和 1024 x 768 各查一遍
	var mine_camp: Node = null
	for camp4 in world.camps:
		if is_instance_valid(camp4) and camp4.camp_instance_id == "std_mine":
			mine_camp = camp4
	if mine_camp != null:
		shell.game.hero.teleport_to(mine_camp.global_position)
		await physics_frame
		for guard in mine_camp.guards.duplicate():
			guard.take_damage(10000.0, shell.game.hero, "spell", true)
		await physics_frame
		shell.game.hero_command.inspect_target(mine_camp)
		for viewport_size in [Vector2i(1280, 720), Vector2i(1024, 768)]:
			root.size = viewport_size
			await physics_frame
			problems += await _check(validator, "expansion inspect %s" % viewport_size)
		root.size = Vector2i(1280, 720)
		# 敌军先打分矿的预警（V3-17）：把分矿开起来（工期直接补满），机会临时改成 1（只改内存），
		# 时钟拨到第一波预警——预警框第二行是红字“→ 友军分矿”，小地图的路线指向分矿；两个尺寸各查一遍
		if shell.game.expansions.request_build():
			shell.game.ally_player().gold = 5000
			shell.game.ally_player().lumber = 2000
			for i in 240:
				await physics_frame
				if String(shell.game.expansions.status()) == "building":
					break
			var hall: Node = shell.game.expansions.hall()
			if hall != null and is_instance_valid(hall):
				hall.add_build_progress(float(hall.stats.build_time))
				root.get_node("Tuning").set_value("constants.expansion.enemy_target_chance", 1.0, false)
				var controller: Node = shell.game.enemy_wave_controller()
				clock.now = float(controller.snapshot()["waves"]["w_0300"]["warn_at"])
				for viewport_size in [Vector2i(1280, 720), Vector2i(1024, 768)]:
					root.size = viewport_size
					await physics_frame
					await physics_frame
					problems += await _check(validator, "enemy wave to expansion %s" % viewport_size)
				root.get_node("Tuning").reset_all()
				root.size = Vector2i(1280, 720)
	# “这一波没守住”的面板（V3-19B）：标准关走到 9:10 的存档点，10:00 的大波在场时拆掉友军主基地
	clock.now = 550.0
	for i in 3:
		await physics_frame
	clock.now = 601.0
	for i in 3:
		await physics_frame
	clock.now = 620.0
	shell.game.side("ally")["hall"].take_damage(100000.0, null, "normal", true)
	var asked := false
	for i in 120:
		await physics_frame
		if paused and shell.game.hud.is_retry_showing():
			asked = true
			break
	if not asked:
		print("  失败: 10:00 那波在场时拆掉友军主基地，没有弹“这一波没守住”的面板")
		problems += 1
	for viewport_size in [Vector2i(1280, 720), Vector2i(1024, 768)]:
		root.size = viewport_size
		await process_frame
		await process_frame
		problems += await _check(validator, "wave retry %s" % viewport_size)
	root.size = Vector2i(1280, 720)
	# 收尾：别把暂停状态留给下一次运行
	paused = false
	for level_key in ["tutorial", "standard", "boss"]:
		level_save_script.erase(level_key)
	world.reset()
	shell.queue_free()
	await process_frame
	save.reset()
	save.file_path = real_save_path
	print("== 界面检查：%s ==" % ("全部画面没有越界和重叠" if problems == 0 else "%d 个画面有问题" % problems))
	quit(0 if problems == 0 else 1)


## 等几帧让容器排好版，再扫一遍。返回 0 或 1
func _check(validator: Node, label: String) -> int:
	for i in 6:
		await process_frame
	var issues: Array = validator.validate_all()
	if issues.is_empty():
		print("  通过: %s" % label)
		return 0
	print("  失败: %s（%d 个问题）" % [label, issues.size()])
	for i in issues:
		print("    " + validator.format_one_issue(i))
	return 1
