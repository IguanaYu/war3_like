extends "res://tests/support/test_case.gd"
## PR9 验收（美术与反馈）：特效节点生成后到时间自己释放、技能和清营会出特效、伤害飘字、
## 走路晃动和攻击顿一下的幅度、阵营色环不报错、首领和营地装饰用了新贴图、音效文件齐全、
## Audio 的节流 / 静音 / 事件到声音的对应。画面本身（好不好看）无头测试查不出来，靠截图。

const Fx := preload("res://scripts/fx/fx.gd")
const EffectScript := preload("res://scripts/fx/effect.gd")

const MAP := Rect2(0, 0, 1600, 1600)
const SFX_KEYS := ["click", "alert", "signal", "hit", "cast", "level_up", "hero_down", "hero_up", "camp", "victory", "defeat", "level_start"]

var ally: PlayerState
var enemy: PlayerState
var game_inst = null


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 67
	tree.paused = false
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	Audio.reset_throttle()
	Audio.set_muted(false)


func teardown() -> void:
	super.teardown()
	tree.paused = false
	Audio.set_muted(false)
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
	game_inst = null
	World.reset()


## 世界里现在的特效节点
func _effects(kind: int = -1) -> Array:
	var result: Array = []
	for child in World.unit_root.get_children():
		if is_instance_valid(child) and child.get_script() == EffectScript and (kind < 0 or child.kind == kind):
			result.append(child)
	return result


func test_effects_free_themselves() -> void:
	var ring = Fx.ring(Vector2(800, 800), 60.0, Fx.ICE, 0.3)
	var burst = Fx.burst(Vector2(800, 800), Fx.HEAL, 8, 0.3, 40.0)
	var text = Fx.text(Vector2(800, 800), "-25", Fx.DAMAGE)
	eq(_effects().size(), 3, "三个特效都在世界里")
	eq(text.kind, EffectScript.Kind.TEXT, "是一个字")
	eq(text.text, "-25", "字的内容")
	eq(text.z_index, 4, "字压在最上面")
	eq(ring.z_index, 2, "圈在单位上面")
	await seconds(0.5)
	ok(not is_instance_valid(ring) and not is_instance_valid(burst), "0.3 秒的特效到时间就释放了")
	eq(_effects().size(), 1, "0.9 秒的字还在")
	await seconds(0.6)
	eq(_effects().size(), 0, "字也释放了")


func test_bolt_calls_back_on_arrival() -> void:
	var arrived: Array = []
	var bolt = Fx.bolt(Vector2(700, 800), Vector2(900, 800), Fx.HOLY, 0.2, func() -> void: arrived.append(true))
	eq(bolt.kind, EffectScript.Kind.BOLT, "是一个光点")
	eq(arrived.size(), 0, "还没到")
	await seconds(0.35)
	eq(arrived.size(), 1, "到点了回调一次")
	ok(not is_instance_valid(bolt), "然后释放")


func test_thunder_clap_and_level_up_make_effects() -> void:
	var hero = World.spawn_unit("hu_mountain_king", ally, Vector2(800, 800))
	await frames(2)
	hero.gain_xp(200.0)                     # 升到 2 级
	eq(_effects(EffectScript.Kind.TEXT).size(), 1, "升级时飘一行字")
	ok(_effects(EffectScript.Kind.TEXT)[0].text == "升级！", "写的是升级")
	await seconds(1.0)
	eq(_effects().size(), 0, "特效都散了")
	hero.gain_xp(300.0)                     # 3 级，够学雷霆一击
	hero.learn_skill(1)
	var before := _effects().size()
	hero.cast_skill(1)
	ok(_effects().size() >= before + 2, "雷霆一击：一个圈加一把点（实际 %d 个）" % (_effects().size() - before))
	ok(_effects(EffectScript.Kind.RING).size() >= 1, "有扩散的圈")


func test_camp_capture_and_hero_damage_make_effects() -> void:
	var camp = World.spawn_camp("camp_normal_medium", Vector2(800, 800))
	# 托管守卫要追击范围内的来源才掉血（V2-05）：英雄站在追击圈里
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(960, 800))
	await frames(2)
	for g in camp.guards.duplicate():
		g.take_damage(99999.0, hero, "spell", true)
	await frames(2)
	ok(_effects(EffectScript.Kind.RING).size() >= 1 and _effects(EffectScript.Kind.BURST).size() >= 1, "清营：绿圈和绿光")
	ok(camp.get_node_or_null("Prop") != null, "营地中间有装饰图")
	ok(camp.get_node("Prop") is Sprite2D and camp.get_node("Prop").texture != null, "装饰图的贴图加载了")
	eq(camp.get_node("Prop").z_index, 1, "装饰图压在圈上面（营地自己是 -5，加上 1 就是 -4）")


func test_damage_numbers_follow_the_hero() -> void:
	game_inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game_inst.level_key = "tutorial"
	game_inst.round_seed_override = 67   # 本局种子定死（V3-03，总览 3.1）
	tree.root.add_child(game_inst)
	await frames(3)
	var hero = game_inst.hero
	var target = World.spawn_unit("hu_peasant", enemy, hero.global_position + Vector2(60, 0))
	var friend = World.spawn_unit("hu_footman", ally, hero.global_position + Vector2(0, 80))
	var stranger = World.spawn_unit("or_grunt", enemy, hero.global_position + Vector2(300, 300))
	await frames(1)
	target.take_damage(25.0, hero, "spell", true)
	await frames(1)
	var texts: Array = _effects(EffectScript.Kind.TEXT)
	eq(texts.size(), 1, "英雄打了一下：飘一个数字")
	ok(texts[0].text == "-25" and texts[0].color == Fx.DAMAGE, "白色的 -25")
	friend.take_damage(30.0, stranger, "normal", true)
	await frames(1)
	eq(_effects(EffectScript.Kind.TEXT).size(), 1, "别人打别人：不飘字")
	hero.take_damage(40.0, stranger, "normal", true)
	await frames(1)
	texts = _effects(EffectScript.Kind.TEXT)
	eq(texts.size(), 2, "英雄挨打：飘一个红字")
	ok(texts[1].text == "-40" and texts[1].color == Fx.BLOOD, "红色的 -40")


func test_units_bob_when_walking_and_lunge_when_attacking() -> void:
	var unit = World.spawn_unit("hu_footman", ally, Vector2(800, 800))
	await frames(2)
	near(unit.body_sprite.position.y, 0.0, 0.001, "站着不动时不晃")
	unit.issue_move(Vector2(1100, 800))
	var lowest := 0.0
	for i in 30:
		await frames(1)
		lowest = minf(lowest, unit.body_sprite.position.y)
	ok(lowest < -1.5 and lowest >= -3.0, "走路时上下轻晃（最高 %.1f 像素）" % lowest)
	near(unit.body_sprite.position.x, 0.0, 0.001, "走路时左右不偏")
	# 攻击时朝目标顿一下，闪完回到原位。目标放在单位右边（它刚才走到了 1100 附近）
	var target = World.spawn_unit("hu_peasant", enemy, unit.global_position + Vector2(44, 0))
	await frames(1)
	unit.issue_attack(target)
	await wait_until(func() -> bool: return absf(unit.body_sprite.position.x) > 1.0, 180)
	ok(unit.body_sprite.position.x > 1.0, "出手时朝右（目标在右边）顿了一下：%.1f" % unit.body_sprite.position.x)
	target.take_damage(99999.0, null, "spell", true)
	await frames(20)
	near(unit.body_sprite.position.x, 0.0, 0.001, "闪完回到原位")


func test_status_queries_used_by_the_team_ring() -> void:
	# 脚下的环按这些查询换颜色。无头模式下 _draw 不会被调用，这里只确认查询本身不报错
	var unit = World.spawn_unit("hu_footman", ally, Vector2(800, 800))
	unit.hold_position()
	await frames(2)
	ok(not unit.is_slowed() and not unit.has_timed_modifier("bloodlust", "attack_cooldown"), "一开始没有状态")
	unit.apply_slow(0.5, 5.0)
	unit.add_timed_modifier("bloodlust", "attack_cooldown", 0.0, 0.7, 5.0)
	unit.add_timed_modifier("avatar", "armor", 5.0, 1.0, 5.0)
	ok(unit.is_slowed() and unit.has_timed_modifier("bloodlust", "attack_cooldown") and unit.has_timed_modifier("avatar", "armor"), "三种效果都查得到")
	unit.overlay.queue_redraw()
	ok(unit.overlay.unit == unit, "血条组件挂在这个单位上")


func test_new_sprites_are_used() -> void:
	eq(DataRegistry.get_unit("nt_ogre_lord").sprite, "res://assets/sprites/units/nt_pit_lord.png", "首领用深渊领主的图")
	eq(DataRegistry.get_unit("nt_ogre_lord").name_cn, "深渊领主", "名字跟着改")
	near(DataRegistry.get_unit("nt_ogre_lord").tint.a, 0.0, 0.001, "深渊领主不染色")
	ok(ResourceLoader.exists("res://assets/sprites/units/nt_pit_lord.png"), "深渊领主的图复制进来了")
	for camp_key in ["camp_normal_medium", "camp_mercenary_medium", "camp_shop_medium", "camp_normal_heavy"]:
		var prop: String = String(DataRegistry.get_camp(camp_key).get("prop", ""))
		ok(prop != "" and ResourceLoader.exists(prop), "%s 有装饰图且文件存在：%s" % [camp_key, prop])
	var elemental: UnitStats = DataRegistry.get_unit("hu_water_elemental")
	ok(elemental.sprite.ends_with("un_shade.png") and elemental.tint.a > 0.0, "水元素借幽灵的图染成蓝色")
	ok(ResourceLoader.exists(elemental.sprite), "水元素的图复制进来了")
	var boss = World.spawn_unit("nt_ogre_lord", World.neutral_player(), Vector2(800, 800))
	await frames(1)
	ok(boss.body_sprite.texture != null and boss.body_sprite.modulate == Color.WHITE, "首领的贴图能加载、不染色")


func test_all_sfx_files_exist_and_load() -> void:
	for key in SFX_KEYS:
		ok(ResourceLoader.exists("res://assets/sfx/%s.wav" % key), "有 %s.wav" % key)
		ok(load("res://assets/sfx/%s.wav" % key) is AudioStream, "%s.wav 能加载成音频" % key)


func test_audio_play_throttles_and_mutes() -> void:
	ok(Audio.play("hit"), "第一次能放")
	ok(Audio.is_playing_any(), "有播放器在响")
	eq(Audio.last_key, "hit", "记下放的是哪个")
	ok(not Audio.play("hit"), "0.12 秒内同一个音不放第二遍")
	await seconds(0.2)
	ok(Audio.play("hit"), "过了间隔又能放")
	Audio.set_muted(true)
	ok(not Audio.play("camp"), "静音时什么都不放")
	ok(not Audio.is_playing_any(), "正在响的也停了")
	ok(not Audio.toggle_muted(), "按一下 M：从静音变成有声")
	ok(not Audio.muted, "现在不静音")
	ok(Audio.toggle_muted(), "再按一下：静音")
	ok(Audio.muted, "现在是静音")
	ok(not Audio.play("no_such_sound"), "不存在的音返回 false")
	Audio.reset_throttle()


func test_events_pick_the_right_sound() -> void:
	var alert_count: Array = []
	listen(EventBus.alert, func(_m: String, _p: Vector2) -> void: alert_count.append(true))
	EventBus.ally_signal.emit("attack", Vector2.ZERO)
	eq(Audio.last_key, "signal", "信号")
	EventBus.hero_leveled_up.emit(null, 2)
	eq(Audio.last_key, "level_up", "升级")
	EventBus.level_ended.emit("victory")
	eq(Audio.last_key, "victory", "胜利")
	EventBus.level_ended.emit("defeat")
	eq(Audio.last_key, "defeat", "失败")
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(800, 800))
	await frames(2)
	Audio.reset_throttle()
	var target = World.spawn_unit("hu_peasant", enemy, Vector2(860, 800))
	await frames(1)
	target.take_damage(10.0, hero, "spell", true)
	eq(Audio.last_key, "hit", "英雄打人：打中一下")
	var other = World.spawn_unit("hu_footman", ally, Vector2(900, 900))
	Audio.reset_throttle()
	Audio.last_key = ""
	other.take_damage(10.0, target, "normal", true)
	eq(Audio.last_key, "", "别人打别人：不响")
	Audio.reset_throttle()
	hero.skill_cast.emit(0)
	eq(Audio.last_key, "cast", "施法")
	Audio.reset_throttle()
	hero.take_damage(99999.0, null, "normal", true)
	# 倒下的提示紧跟着一起来，所以最后一个音是 alert；倒下音在它前面
	ok(Audio.history.has("hero_down") and Audio.last_key == "alert", "英雄倒下：先放倒下音，再放提示音：%s" % str(Audio.history))
	ok(alert_count.size() >= 1, "提示响了（升级、施法、倒下都有提示）")
