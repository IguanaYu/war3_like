extends "res://tests/support/test_case.gd"
## PR7 验收（界面与流程）：HUD 显示英雄和友军的状态、技能按钮能学能放、提示会消失、暂停真的停了时钟、
## Esc 在选目标时只取消不弹菜单；壳的流程：标题 -> 选关 -> 关卡 -> 结算 -> 菜单；每个画面都没有越界和重叠。

const TUTORIAL := "tutorial"
## 结算画面在主基地倒下两秒后出现
const RESULT_FRAMES := 135

var real_path: String
var game_inst = null
var shell = null


func setup() -> void:
	World.reset()
	PathGrid.setup(Rect2(0, 0, 1600, 1600))
	World.rng.seed = 53
	tree.paused = false
	# 无头模式下窗口默认不是 1280 x 720，界面按错的尺寸排版
	tree.root.size = Vector2i(1280, 720)
	real_path = SaveData.file_path
	SaveData.file_path = "user://test_hud_save.json"
	SaveData.reset()


func teardown() -> void:
	super.teardown()
	tree.paused = false
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
	if shell != null and is_instance_valid(shell):
		shell.free()
	World.reset()
	SaveData.reset()
	SaveData.file_path = real_path
	SaveData.load_data()


func _open_game(level_key: String = "standard"):
	game_inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game_inst.level_key = level_key
	tree.root.add_child(game_inst)
	await frames(3)
	return game_inst


func _open_shell():
	shell = (load("res://scenes/shell.tscn") as PackedScene).instantiate()
	tree.root.add_child(shell)
	await frames(3)
	return shell


func _pause_event() -> InputEventAction:
	var ev := InputEventAction.new()
	ev.action = "pause"
	ev.pressed = true
	return ev


func test_hud_shows_level_hero_and_ally() -> void:
	var game = await _open_game()
	var hud = game.hud
	eq(hud.level_label.text, "第 2 关 · 边境拉锯", "左上角是关名")
	ok(hud.objective_label.text.contains("兽族主基地"), "左上角是目标：%s" % hud.objective_label.text)
	ok(hud.alert_label.text.begins_with(">> 双方势均力敌"), "开局显示这一关的简介")
	eq(hud.hero_name_label.text, "大法师  Lv1", "英雄面板：名字和等级")
	ok(hud.hero_status_label.text.contains("技能点"), "有技能点时提示去学技能")
	eq(hud.resource_label.text, "金 500    木 150    人口 10 / 12", "右上角是友军的资源")
	ok(hud.team_label.text.contains("集结0 人"), "右上角是队友的军队状态：%s" % hud.team_label.text)
	ok(hud.camp_label.text.begins_with("营地 已清 0 / 8"), "营地进度：%s" % hud.camp_label.text)
	eq(hud.time_label.text, "0:00", "用时")
	ok(hud.help_text().contains("Alt+左键") and hud.help_text().contains("Esc 菜单"), "右下角是按键提示")


func test_hud_tracks_hp_mana_xp_and_cooldowns() -> void:
	var game = await _open_game()
	var hud = game.hud
	game.hero.take_damage(200.0, null, "normal", true)   # 普通伤害不看护甲值：对英雄正好 200
	game.hero.gain_xp(100.0)
	game.hero_command._press_skill(0)                 # 学暴风雪
	game.hero_command._press_skill(0)                 # 选目标
	game.hero_command._confirm_aim(game.hero.global_position + Vector2(300, 0))
	await frames(2)
	near(hud.hp_bar.value, 250.0, 0.01, "血条跟着血量")
	near(hud.hp_bar.max_value, 450.0, 0.01, "血条上限")
	near(hud.mana_bar.value, 330.0, 1.0, "法力条：放完暴风雪剩 330")
	near(hud.xp_bar.value, 100.0, 1.0, "经验条：这一级已经拿到的经验")
	near(hud.xp_bar.max_value, 200.0, 0.01, "经验条上限：到下一级要多少")
	eq(hud.skill_buttons[0].name_text(), "暴风雪", "第一个按钮")
	ok(hud.skill_buttons[0].level_text().ends_with(" 秒"), "冷却时间使用等级文字的位置")
	ok(hud.skill_buttons[0].cooldown_seconds() > 4.0, "按钮显示冷却剩余：%d" % hud.skill_buttons[0].cooldown_seconds())
	eq(hud.skill_buttons[1].level_text(), "未学", "没学的技能")
	# 倒下了：面板上写复活时间，技能按钮变灰
	game.hero.take_damage(99999.0, null, "normal", true)
	await frames(2)
	ok(hud.hero_status_label.text.contains("秒后复活"), "倒下时的提示：%s" % hud.hero_status_label.text)
	ok(hud.skill_buttons[0].modulate.r < 0.7, "倒下了技能按钮变灰")


func test_alert_disappears_after_five_seconds() -> void:
	var game = await _open_game()
	ok(game.hud.is_showing_alert(), "开局的简介算一条提示")
	game.hud.show_alert("测试提示", Vector2.ZERO)
	ok(game.hud.alert_label.text.contains("测试提示"), "新提示替换旧的")
	await seconds(5.5)
	ok(not game.hud.is_showing_alert(), "五秒后消失")


func test_skill_buttons_learn_and_upgrade() -> void:
	var game = await _open_game()
	var hud = game.hud
	hud.skill_buttons[0]._on_pressed()               # 左键 = 按一下技能键
	await frames(2)
	eq(game.hero.skill_level(0), 1, "没学的技能点一下就学")
	eq(hud.skill_buttons[0].level_text(), "1 级", "按钮上变成 1 级")
	game.hero.gain_xp(500.0)                          # 3 级，一共 3 个技能点，用了 1 个
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_RIGHT
	click.pressed = true
	hud.skill_buttons[0]._on_gui_input(click)         # 右键 = 升一级
	await frames(2)
	eq(game.hero.skill_level(0), 2, "右键把暴风雪升到 2 级")
	eq(hud.skill_buttons[0].level_text(), "2 级", "按钮上跟着变")


func test_pause_stops_the_clock() -> void:
	var game = await _open_game()
	game.hud.toggle_pause()
	await frames(1)
	ok(tree.paused, "场景树暂停了")
	ok(game.hud.is_paused(), "菜单记着自己的状态")
	var t0: float = GameClock.now
	var x0: float = game.hero.global_position.x
	await frames(30)
	near(GameClock.now, t0, 0.0001, "游戏时钟停了")
	near(game.hero.global_position.x, x0, 0.0001, "英雄不动了")
	game.hud.toggle_pause()
	await frames(2)
	ok(not tree.paused, "再按一次继续")
	await frames(30)
	ok(GameClock.now > t0, "时钟又走了")


func test_esc_cancels_aiming_instead_of_pausing() -> void:
	var game = await _open_game()
	game.hero_command._press_skill(0)
	game.hero_command._press_skill(0)
	ok(game.hero_command.is_aiming(), "在选目标")
	game.hero_command._unhandled_input(_pause_event())
	ok(not game.hero_command.is_aiming(), "Esc 取消选目标")
	ok(not game.hud.is_paused(), "这时候不弹暂停菜单")
	game.hud._unhandled_input(_pause_event())
	ok(game.hud.is_paused(), "没在选目标时 Esc 弹菜单")
	game.hud._unhandled_input(_pause_event())
	ok(not game.hud.is_paused(), "再按一次关掉")


func test_shell_runs_title_level_result_and_menu() -> void:
	await _open_shell()
	ok(shell.title_screen.visible and not shell.select_screen.visible, "启动时是标题")
	shell._go_to_level_select()
	await frames(3)
	ok(shell.select_screen.visible, "选关")
	eq(shell.select_screen.card_count(), 3, "三条关卡")
	var first_choice = shell.select_screen.find_child("Level_tutorial", true, false)
	var second_choice = shell.select_screen.find_child("Level_standard", true, false)
	var enter = shell.select_screen.find_child("EnterLevelButton", true, false)
	ok(first_choice.button_pressed and not enter.disabled, "新档默认选中教学关")
	shell.select_screen._select_level("standard")
	ok(second_choice.button_pressed and not first_choice.button_pressed, "列表只有一个选中项")
	ok(enter.disabled, "未解锁的关卡可以预览")
	shell.select_screen._select_level(TUTORIAL)
	enter.pressed.emit()
	await frames(3)
	ok(shell.game != null and is_instance_valid(shell.game), "关卡场景生成了")
	eq(shell.game.level_key, TUTORIAL, "是选的那一关")
	ok(not shell.title_screen.visible and not shell.select_screen.visible and not shell.result_screen.visible, "菜单都藏起来了")
	EventBus.level_ended.emit("defeat")
	await frames(RESULT_FRAMES)
	ok(tree.paused, "结算时战场停住")
	ok(shell.result_screen.visible, "结算画面出现")
	eq(shell.result_screen.title_text(), "失 败", "失败")
	ok(shell.result_screen.merit_text().begins_with("功勋 +"), "显示拿到的功勋")
	shell._quit_to_menu()
	await frames(3)
	ok(not tree.paused, "回到菜单时解除暂停")
	ok(shell.select_screen.visible and not shell.result_screen.visible, "回到选关")
	ok(shell.game == null, "关卡场景释放了")
	eq(World.units.size(), 0, "世界清空了")


func test_victory_unlocks_and_offers_the_next_level() -> void:
	await _open_shell()
	shell.start_level(TUTORIAL)
	await frames(3)
	var merits_before: int = SaveData.merits
	EventBus.level_ended.emit("victory")
	await frames(RESULT_FRAMES)
	eq(shell.result_screen.title_text(), "胜 利", "胜利")
	ok(shell.result_screen.next_level_key == "standard", "下一关是第二关")
	ok(shell.result_screen._next_button.visible, "有下一关按钮")
	eq(SaveData.merits - merits_before, 100, "通关功勋记进存档")
	ok(SaveData.is_level_unlocked("standard"), "第二关解锁了")
	shell._on_next_level()
	await frames(3)
	ok(not tree.paused, "进入下一关时解除暂停")
	eq(shell.game.level_key, "standard", "开始第二关")
	eq(World.camps.size(), 8, "第二关的营地摆出来了")


func test_restart_from_pause_menu_rebuilds_the_level() -> void:
	await _open_shell()
	shell.start_level(TUTORIAL)
	await frames(3)
	var first = shell.game
	shell.game.hud.toggle_pause()
	await frames(1)
	ok(tree.paused, "暂停中")
	var menu = shell.game.hud.pause_menu
	var restart = menu.find_child("RestartButton", true, false)
	var cancel = menu.find_child("CancelButton", true, false)
	var confirm = menu.find_child("ConfirmButton", true, false)
	restart.pressed.emit()
	ok(tree.paused and shell.game == first, "点击重开先显示确认")
	eq(tree.root.gui_get_focus_owner(), cancel, "确认面板默认聚焦取消")
	shell.game.hud.toggle_pause()
	ok(tree.paused and restart.has_focus(), "Esc 回到暂停菜单并恢复焦点")
	restart.pressed.emit()
	confirm.pressed.emit()
	await frames(3)
	ok(not tree.paused, "重开时解除暂停")
	ok(shell.game != first and is_instance_valid(shell.game), "换了一个新的关卡场景")
	eq(World.camps.size(), 3, "营地重新摆过")
	eq(shell.current_level_key, TUTORIAL, "还是同一关")


func test_every_screen_passes_the_bounds_check() -> void:
	var issues: Array = UIBoundsValidator.validate_all()
	ok(issues.is_empty(), "没有打开任何界面时没有问题：%s" % str(issues))
	await _open_shell()
	issues = UIBoundsValidator.validate_all()
	ok(issues.is_empty(), "标题画面：%s" % UIBoundsValidator.format_issues(issues))
	shell._go_to_level_select()
	await frames(3)
	issues = UIBoundsValidator.validate_all()
	ok(issues.is_empty(), "选关画面：%s" % UIBoundsValidator.format_issues(issues))
	shell.start_level(TUTORIAL)
	await frames(3)
	issues = UIBoundsValidator.validate_all()
	ok(issues.is_empty(), "关卡里的 HUD：%s" % UIBoundsValidator.format_issues(issues))
	shell.game.hud.toggle_pause()
	await frames(2)
	issues = UIBoundsValidator.validate_all()
	ok(issues.is_empty(), "暂停菜单：%s" % UIBoundsValidator.format_issues(issues))
	shell.game.hud.toggle_pause()
	EventBus.level_ended.emit("victory")
	await frames(RESULT_FRAMES)
	issues = UIBoundsValidator.validate_all()
	ok(issues.is_empty(), "结算画面：%s" % UIBoundsValidator.format_issues(issues))
