# PR9 美术与反馈

> 状态：规格就绪，待执行。规模：中。前置：PR8 已完成并回写 `PROGRESS.md`。
> 这个 PR 有一类**不在文档里的文件**：贴图（照旧从参考资料复制）和音效（用脚本生成）。见第 6 节。

## 1. 目标与边界

到 PR8 为止，打起来只有血条在动。这个 PR 加上"看得见、听得着"的反馈，都是程序画的和脚本合成的，没有新美术资源。做完后：

- **特效**：技能放出来有样子——暴风雪的冰点、雷霆一击的圈、风暴之锤的光、群体传送的圈、升级和复活的光、清营的绿圈；牧师治疗飘绿字，减速和嗜血有颜色。
- **伤害飘字**：英雄打出去的白色，英雄挨的红色。
- **阵营色环**：每个单位脚下有蓝（友）、红（敌）、黄（野怪）的环；被减速变浅蓝、被嗜血变红、天神下凡变金。
- **程序动效**：走路时上下轻晃，出手时朝目标顿一下（贴图还是单帧的，用这个顶一下）。
- **贴图**：首领营地的首领换成深渊领主（`nt_pit_lord`），四个营地中间各有一张装饰图（帐篷、酒馆、实验室、泉水），水元素借幽灵的图染成蓝色。野怪（豺狼人、食人魔）没有现成的模型，还是染色顶替。
- **音效**：12 个用 Python 合成的占位音（打中、施法、升级、清营、胜负……），按 M 静音。
- `tools\verify.bat`：77 个脚本，202 项测试，2277 次检查；三个关卡的模拟统计和 PR7、PR8 一模一样（特效和声音不影响逻辑）。

**没有的东西**：单位没有走路和攻击动画（贴图是单帧的，等正式美术）；野怪没有自己的模型；音效是合成的占位音，不是正式素材；没有背景音乐。好看不好看、吵不吵，无头测试查不出来，要带窗口看和听。

## 2. 前置与必读

- `docs/decisions/D1_首版范围.md` 的 D9（美术占位）、D35（音效占位）。
- `scripts/skills/skill_effects.gd`（技能在哪生效）、`scripts/units/unit_overlay.gd`（脚下的圈和血条在哪画）、`tools/copy_assets.gd`（贴图是怎么复制进来的）。

## 3. 文件清单

新建：

- `scripts/core/audio.gd`
- `scripts/fx/effect.gd`
- `scripts/fx/fx.gd`
- `tools/make_sfx.py`
- `tests/cases/pr9/test_fx_audio.gd`

修改（整文件替换）：

- `project.godot`
- `data/camps.json`
- `data/skills.json`
- `scripts/skills/skill_effects.gd`
- `scripts/systems/camp.gd`
- `scripts/systems/main.gd`
- `scripts/ui/ui_theme.gd`
- `scripts/units/autocast.gd`
- `scripts/units/hero.gd`
- `scripts/units/unit.gd`
- `scripts/units/unit_overlay.gd`
- `tools/copy_assets.gd`

两类不在文档里的文件：

- `assets/sprites/units/` 里多了 6 张图（`nt_pit_lord.png`、`nt_mercenary_camp.png`、`nt_tavern.png`、`nt_goblin_laboratory.png`、`nt_fountain_of_health.png`、`un_shade.png`）：`tools/copy_assets.gd` 改过之后会自动从参考资料复制（第 6 节第 2 步）。
- `assets/sfx/*.wav`：12 个音效，由 `tools/make_sfx.py` 生成（第 6 节第 1 步）。

## 4. 设计

### 4.1 特效模块：`scripts/fx/`

一个节点 `effect.gd`，四种样子：

| 样子 | 画什么 | 怎么变 |
|---|---|---|
| `ring` | 一个圈 | 从 0 扩到给定半径，同时变淡 |
| `burst` | 若干小点 | 从中心飞散、变小、变淡 |
| `text` | 一行带描边的字 | 往上飘 44 像素，后 40% 的时间变淡 |
| `bolt` | 一个带尾巴的光点 | 从起点飞到终点，到了可以调一个回调 |

时间走完自己 `queue_free()`。逻辑在 `_process(delta)` 里走真实时间，场景树暂停时跟着停。

入口是 `fx.gd` 的四个静态函数，返回节点：

```gdscript
const Fx := preload("res://scripts/fx/fx.gd")
Fx.ring(位置, 半径, Fx.ICE, 0.5)
Fx.burst(位置, Fx.HEAL, 12, 0.5, 60.0)       # 点数、秒数、飞多远
Fx.text(位置, "-25", Fx.DAMAGE)
Fx.bolt(起点, 终点, Fx.HOLY, 0.15, 到点的回调)   # 回调可以不传
```

常用颜色也在 `fx.gd`：`ICE` 冰蓝、`HOLY` 金、`HEAL` 绿、`SLOW` 浅蓝、`BLOOD` 红、`TELEPORT` 紫、`DAMAGE` 白。节点加在 `World.unit_root` 里，`z_index`：圈和点 2，光点 3，字 4（单位是 0）。

### 4.2 什么地方出什么

| 事件 | 特效 | 在哪调 |
|---|---|---|
| 暴风雪的每一波 | 圈里 16 个冰点 + 一个冰蓝的圈 | `skill_effects.blizzard_wave()` |
| 召唤水元素 | 每个召唤物脚下紫点 + 英雄脚下紫圈 | `_summon()` |
| 风暴之锤 | 一道金光飞过去 + 目标脚下金点（伤害还是即时结算的） | `_storm_bolt()` |
| 雷霆一击 | 浅蓝的圈 + 一把点 | `_thunder_clap()` |
| 天神下凡 | 金圈 + "天神下凡"四个字 | `_avatar()` |
| 群体传送 | 出发地一个紫圈、目的地一个紫圈 | `_mass_teleport()` |
| 英雄升级 | 金圈 + "升级！" | `hero._level_up()` |
| 英雄倒下 / 复活 | 红点 / 金圈金点 | `hero.die()`、`hero._respawn()` |
| 清掉营地 | 绿圈 + 18 个绿点 | `camp._capture()` |
| 牧师治疗 | 目标头顶"+60"绿字 + 绿点 | `autocast._heal()` |
| 女巫减速、萨满嗜血 | 浅蓝点 / 红点 | `autocast._slow()`、`_bloodlust()` |
| 英雄打人 / 挨打 | 白字 / 红字 | `main._on_unit_damaged()` |

### 4.3 伤害飘字的规则

只显示和英雄有关的：英雄打的（他召唤的水元素打的也算）白色，英雄挨的红色。别的单位之间每秒几十下挨打，全飘字就看不清战场了。

### 4.4 阵营色环

`unit_overlay.gd` 的 `_draw()` 在影子外面画一圈：友方蓝、敌方红、野怪黄，2 像素粗。状态会改它的颜色和粗细：被减速 → 浅蓝 3 像素；被嗜血 → 红 3 像素；天神下凡 → 金 3.5 像素（后面的盖前面的）。英雄的绿色选中圈还在最外面。

### 4.5 走路和攻击的动效

`unit.gd` 的 `_tick_common()`：`velocity` 不为零时 `body_sprite.position.y` 在 0 到 −3 之间晃（相位按 `delta` 累加，不用全局帧号）；停住时归零。`_perform_attack()`：出手时朝目标的方向把 `body_sprite.position.x` 推 6 像素，闪白结束时归零。改的是 `position` 不是 `offset`，所以左右翻转贴图时不会被镜像。

### 4.6 贴图

| 什么 | 原来 | 现在 |
|---|---|---|
| 首领营地的首领（`nt_ogre_lord`） | 染色的兽人步兵 | `nt_pit_lord.png`，改名"深渊领主"，不染色。营地改名"首领营地" |
| 水元素（`hu_water_elemental`） | 没有贴图，阵营色圆点 | `un_shade.png` 染成 `#6cc4ff` |
| 营地中间的装饰（`camps.json` 每个营地的 `prop`） | 没有 | 豺狼人营地 → 帐篷 `nt_mercenary_camp`；巨魔部落 → 酒馆 `nt_tavern`；古老废墟 → 实验室 `nt_goblin_laboratory`；首领营地 → 泉水 `nt_fountain_of_health` |

装饰图是营地节点下的一个 `Sprite2D`（`camp._spawn_prop()`），缩到 0.2 倍，压在营地的圈上面、单位下面（`z_index = 1`，加上营地自己的 −5 就是 −4）。不占格子、不能被打、不参与寻路。营地的名字改写到圈的正上方（`-138`），不然被装饰图和守卫挡住。

`tools/copy_assets.gd` 原来只按 `wc3_units_buildings.json` 的 key 复制。野怪、援军、召唤物在 `camps.json` / `skills.json` 里，而且多半是借别的图染色，所以新加的一段按 **`sprite` 字段里的文件名**复制，营地的 `prop` 也一起。复制完 `assets\sprites` 下一共 34 张图（`units` 18 张、`buildings` 16 张）。

### 4.7 音效

**生成**：`tools/make_sfx.py` 只用 Python 标准库，用正弦波、扫频和白噪声合成 12 个 WAV（22050 赫兹、单声道、16 位），统一归一到同一个响度，头尾各有几毫秒的淡入淡出去掉咔哒声。随机种子固定，重复运行结果一样。

| 文件 | 什么时候响 |
|---|---|
| `click` | 点任何按钮 |
| `alert` | 任何一条提示（队友回应、学会技能、清掉营地……） |
| `signal` | 给队友发信号 |
| `hit` | 英雄打中、英雄挨打 |
| `cast` | 英雄放技能 |
| `level_up` | 英雄升级 |
| `hero_down` / `hero_up` | 英雄倒下 / 复活 |
| `camp` | 清掉营地 |
| `victory` / `defeat` | 关卡结束 |
| `level_start` | 开局 |

**播放**：`scripts/core/audio.gd`（autoload `Audio`）。8 个 `AudioStreamPlayer` 轮着用；同一个音有最短间隔（`hit` 0.12 秒、`alert` 0.3 秒、`cast` 0.1 秒），一场会战里几十下挨打不会变成噪音；8 个都在响就放弃这个音。哪个事件放哪个音全部写在 `audio.gd` 的 `_ready()` 里（监听 `EventBus` 和 `World` 的信号；英雄出生时接上它自己的 `skill_cast`、`respawned`），别的脚本不用管音效。按 **M** 静音 / 取消，提示会告诉你当前状态。

无头模式（测试、模拟）里音频驱动是空的：真去播放的话，播放对象永远不回收，退出时会报"resources still in use"。所以无头时只记账不真放，`is_playing_any()` 按记账的回答。

## 5. 代码

#### 新建的文件

共 5 个，全部原样录入：

- `scripts/core/audio.gd`
- `scripts/fx/effect.gd`
- `scripts/fx/fx.gd`
- `tools/make_sfx.py`
- `tests/cases/pr9/test_fx_audio.gd`


##### `scripts/core/audio.gd`（新建，152 行）

```gdscript
extends Node
## 音效（autoload：Audio，PR9）。两件事：
##   1. Audio.play("hit")：找一个空闲的播放器放 assets/sfx/hit.wav。同一个音有最短间隔，免得几十个单位
##      同时挨打时变成噪音。8 个播放器都忙的话就放弃这个音。
##   2. 监听游戏里的事件决定放什么：提示、升级、清营、信号、胜负、英雄打人和挨打、施法、倒下和复活。
##      都写在这里，别的脚本不用管音效。按 M 静音 / 取消静音。
## 音效文件是 tools/make_sfx.py 生成的占位音。无头测试里音频驱动是空的，play() 照样能调、不报错。

const SFX_DIR := "res://assets/sfx/"
const VOICES := 8
## 同一个音最短隔多少秒再放
const THROTTLE := {"hit": 0.12, "alert": 0.3, "cast": 0.1}

var muted: bool = false
var last_key: String = ""            # 最后一次真正放出来的音（测试用）
var history: Array = []              # 这一局放过的音，按顺序，最多留 50 个（测试用）
var _players: Array = []
var _streams: Dictionary = {}
var _last_played: Dictionary = {}
## 无头模式（测试、模拟）里音频驱动是空的：播放对象永远不会被回收，退出时会报"资源还在用"。
## 所以无头时只记账不真放，is_playing_any() 按记账的结束时间回答
var _headless: bool = DisplayServer.get_name() == "headless"
var _virtual_until: Dictionary = {}


func _ready() -> void:
	# 暂停菜单按按钮也要有声
	process_mode = Node.PROCESS_MODE_ALWAYS
	for i in VOICES:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_players.append(p)
	EventBus.alert.connect(func(_message: String, _pos: Vector2) -> void: play("alert"))
	EventBus.hero_leveled_up.connect(func(_hero, _level: int) -> void: play("level_up"))
	EventBus.camp_captured.connect(func(_camp) -> void: play("camp"))
	EventBus.ally_signal.connect(func(_kind: String, _pos: Vector2) -> void: play("signal"))
	EventBus.level_ended.connect(func(result: String) -> void: play("victory" if result == "victory" else "defeat"))
	World.unit_damaged.connect(_on_unit_damaged)
	World.unit_died.connect(_on_unit_died)
	World.unit_spawned.connect(_on_unit_spawned)


## 放一个音。返回 false = 被静音、节流、找不到文件或者没有空闲的播放器
func play(key: String) -> bool:
	if muted:
		return false
	var now := GameClock.now
	if _last_played.has(key) and now - float(_last_played[key]) < float(THROTTLE.get(key, 0.0)):
		return false
	var stream = _stream(key)
	if stream == null:
		return false
	_last_played[key] = now
	last_key = key
	history.append(key)
	if history.size() > 50:
		history.pop_front()
	if _headless:
		_virtual_until[key] = now + stream.get_length()
		return true
	for p in _players:
		if not p.playing:
			p.stream = stream
			p.play()
			return true
	return false


## 文件在第一次用到时才加载。没有这个文件就记一次，以后不再找
func _stream(key: String):
	if _streams.has(key):
		return _streams[key]
	var path: String = SFX_DIR + key + ".wav"
	var stream = load(path) if ResourceLoader.exists(path) else null
	if stream == null:
		push_warning("Audio: 找不到音效 %s" % path)
	_streams[key] = stream
	return stream


func set_muted(value: bool) -> void:
	muted = value
	if muted:
		_virtual_until.clear()
		for p in _players:
			p.stop()


func toggle_muted() -> bool:
	set_muted(not muted)
	EventBus.alert.emit("音效已关闭（按 M 打开）" if muted else "音效已打开", Vector2.ZERO)
	return muted


## 有没有正在响的（测试用）
func is_playing_any() -> bool:
	if _headless:
		var now := GameClock.now
		for key in _virtual_until:
			if now < float(_virtual_until[key]):
				return true
		return false
	for p in _players:
		if p.playing:
			return true
	return false


## 忘掉节流记录（测试用）
func reset_throttle() -> void:
	_last_played.clear()
	history.clear()


## 退出前把还在响的停掉、手里的音频资源放掉：否则退出时会报"resources still in use"
func _exit_tree() -> void:
	for p in _players:
		p.stop()
		p.stream = null
	_streams.clear()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_M:
		toggle_muted()
		get_viewport().set_input_as_handled()


## 只有和英雄有关的打斗才有声音：英雄打人、英雄挨打。全场都响太吵
func _on_unit_damaged(unit, amount: float, source) -> void:
	if amount < 1.0:
		return
	if _is_hero(unit) or _is_hero(source):
		play("hit")


func _on_unit_died(unit, _killer) -> void:
	if _is_hero(unit):
		play("hero_down")


## 英雄一出生就接上它自己的信号：施法、复活
func _on_unit_spawned(unit) -> void:
	if not _is_hero(unit):
		return
	unit.skill_cast.connect(func(_index: int) -> void: play("cast"))
	unit.respawned.connect(func(_hero) -> void: play("hero_up"))


func _is_hero(unit) -> bool:
	return unit != null and is_instance_valid(unit) and unit.get("stats") != null \
		and unit.stats is UnitStats and unit.stats.kind == "hero"
```


##### `scripts/fx/effect.gd`（新建，66 行）

```gdscript
extends Node2D
## 一次性特效节点（PR9）。四种：
##   ring   从 0 扩散到 radius 的圈，边扩散边变淡
##   burst  count 个小点从中心飞散、变小、变淡
##   text   一行字往上飘、变淡（伤害数字、"+60"、"升级！"）
##   bolt   一个光点从 from 飞到 to，带一条短尾巴
## 全是程序画的，没有贴图。时间走完自己释放，到点的回调（bolt 的 on_arrive）会被调用。
## 用 scripts/fx/fx.gd 的静态函数生成，不要直接 new。逻辑在 _process 里走真实 delta，
## 暂停时跟着场景树一起停；测试里 --fixed-fps 60 时和逻辑同速。

enum Kind { RING, BURST, TEXT, BOLT }

const FONT_SIZE := 16
const TEXT_RISE := 44.0

var kind: int = Kind.RING
var color := Color.WHITE
var radius: float = 60.0          # ring：最后的半径；burst：飞多远；text：不用
var lifetime: float = 0.5
var text := ""
var from := Vector2.ZERO          # bolt 的起点和终点（世界坐标）
var to := Vector2.ZERO
var on_arrive: Callable = Callable()   # bolt 到点时调用，可以不设
var dot_count: int = 12

var _age: float = 0.0
var _angles: Array[float] = []


func _process(delta: float) -> void:
	_age += delta
	if _age >= lifetime:
		if kind == Kind.BOLT and on_arrive.is_valid():
			on_arrive.call()
		queue_free()
		return
	queue_redraw()


func _draw() -> void:
	var t: float = clampf(_age / lifetime, 0.0, 1.0)
	match kind:
		Kind.RING:
			var eased := 1.0 - (1.0 - t) * (1.0 - t)
			draw_arc(Vector2.ZERO, maxf(radius * eased, 1.0), 0.0, TAU, 48, Color(color.r, color.g, color.b, 1.0 - t), 3.0)
		Kind.BURST:
			if _angles.is_empty():
				for i in dot_count:
					_angles.append(TAU * float(i) / float(dot_count) + float(i % 3) * 0.21)
			for a in _angles:
				var dir := Vector2.from_angle(a)
				var p := dir * radius * t * (1.0 - 0.4 * t)
				draw_circle(p, 3.5 * (1.0 - t) + 0.5, Color(color.r, color.g, color.b, 1.0 - t))
		Kind.TEXT:
			# draw_string 按给定的宽度居中，所以起点要往左挪半个宽度才是以自己为中心
			var p := Vector2(-100.0, -TEXT_RISE * t)
			var alpha := 1.0 if t < 0.6 else 1.0 - (t - 0.6) / 0.4
			# 描边：压在地图和单位上都看得清
			for off in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
				draw_string(ThemeDB.fallback_font, p + off, text, HORIZONTAL_ALIGNMENT_CENTER, 200.0, FONT_SIZE, Color(0, 0, 0, alpha * 0.9))
			draw_string(ThemeDB.fallback_font, p, text, HORIZONTAL_ALIGNMENT_CENTER, 200.0, FONT_SIZE, Color(color.r, color.g, color.b, alpha))
		Kind.BOLT:
			var head := from.lerp(to, t)
			var tail := from.lerp(to, maxf(t - 0.25, 0.0))
			draw_line(tail - global_position, head - global_position, Color(color.r, color.g, color.b, 0.7), 4.0)
			draw_circle(head - global_position, 6.0, color)
```


##### `scripts/fx/fx.gd`（新建，63 行）

```gdscript
extends RefCounted
## 特效的入口（PR9）。想要什么效果就调一个函数，它会造一个节点加进世界、到时间自己消失：
##   Fx.ring(位置, 半径, 颜色, 秒数)              扩散的圈
##   Fx.burst(位置, 颜色, 点数, 秒数, 飞多远)       飞散的小点
##   Fx.text(位置, 文字, 颜色)                      往上飘的字
##   Fx.bolt(起点, 终点, 颜色, 秒数, 到点回调)       飞过去的光点
## 几种常用的颜色也在这里。无头测试里节点照常生成和释放，只是不画。

const EffectScript := preload("res://scripts/fx/effect.gd")

const ICE := Color(0.6, 0.85, 1.0)
const HOLY := Color(1.0, 0.9, 0.5)
const HEAL := Color(0.45, 1.0, 0.55)
const SLOW := Color(0.5, 0.75, 1.0)
const BLOOD := Color(1.0, 0.35, 0.3)
const TELEPORT := Color(0.8, 0.6, 1.0)
const DAMAGE := Color(1.0, 1.0, 1.0)

static func ring(pos: Vector2, radius: float, color: Color, seconds: float = 0.5) -> Node2D:
	var e: Node2D = EffectScript.new()
	e.kind = EffectScript.Kind.RING
	e.radius = radius
	e.color = color
	e.lifetime = seconds
	return _add(e, pos, 2)


static func burst(pos: Vector2, color: Color, count: int = 12, seconds: float = 0.5, reach: float = 60.0) -> Node2D:
	var e: Node2D = EffectScript.new()
	e.kind = EffectScript.Kind.BURST
	e.color = color
	e.dot_count = count
	e.radius = reach
	e.lifetime = seconds
	return _add(e, pos, 2)


static func text(pos: Vector2, text: String, color: Color = DAMAGE) -> Node2D:
	var e: Node2D = EffectScript.new()
	e.kind = EffectScript.Kind.TEXT
	e.text = text
	e.color = color
	e.lifetime = 0.9
	return _add(e, pos, 4)


static func bolt(from: Vector2, to: Vector2, color: Color, seconds: float = 0.15, on_arrive: Callable = Callable()) -> Node2D:
	var e: Node2D = EffectScript.new()
	e.kind = EffectScript.Kind.BOLT
	e.from = from
	e.to = to
	e.color = color
	e.lifetime = seconds
	e.on_arrive = on_arrive
	return _add(e, Vector2.ZERO, 3)


## 加进世界的单位层里，z 越大越靠上：单位是 0
static func _add(effect: Node2D, pos: Vector2, z: int) -> Node2D:
	effect.global_position = pos
	effect.z_index = z
	World.add_effect(effect)
	return effect
```


##### `tools/make_sfx.py`（新建，125 行）

```python
#!/usr/bin/env python3
"""生成占位音效（PR9）：用正弦波、扫频和白噪声合成 13 个很短的 WAV，写到 assets/sfx/。

参考资料里没有任何音效文件，先用这些合成音顶替。以后换正式素材时保持文件名不变就行：
scripts/core/audio.gd 只按名字找 assets/sfx/<名字>.wav。

只用 Python 标准库。在工程根目录运行：
    python -I tools/make_sfx.py
生成之后要导入一次贴图 / 音效才能加载：
    godot --headless --path . --import --quit
重复运行会覆盖旧文件，内容一样（噪声的随机种子是固定的）。
"""

import math
import pathlib
import random
import struct
import wave

RATE = 22050
OUT = pathlib.Path(__file__).resolve().parent.parent / "assets" / "sfx"
TWO_PI = 2.0 * math.pi


def envelope(t, total, attack=0.004, release=0.03):
    """开头几毫秒淡入、结尾几毫秒淡出，去掉咔哒声。"""
    if t < attack:
        return t / attack
    if t > total - release:
        return max(0.0, (total - t) / release)
    return 1.0


def tone(start_hz, seconds, end_hz=None, volume=0.5, decay=5.0, vibrato=0.0):
    """一个音。end_hz 给了就从 start_hz 滑到 end_hz；decay 越大消得越快。"""
    end_hz = start_hz if end_hz is None else end_hz
    samples = []
    phase = 0.0
    for i in range(int(RATE * seconds)):
        t = i / RATE
        k = t / seconds
        freq = start_hz + (end_hz - start_hz) * k
        if vibrato:
            freq *= 1.0 + vibrato * math.sin(TWO_PI * 18.0 * t)
        phase += TWO_PI * freq / RATE
        samples.append(volume * math.exp(-decay * k) * envelope(t, seconds) * math.sin(phase))
    return samples


def noise(seconds, volume=0.4, decay=10.0, lowpass=0.2):
    """一阵噪声。lowpass 越小越闷（简单的一阶低通）。"""
    rng = random.Random(20261129)
    samples = []
    state = 0.0
    for i in range(int(RATE * seconds)):
        t = i / RATE
        state += lowpass * (rng.uniform(-1.0, 1.0) - state)
        samples.append(volume * math.exp(-decay * t / seconds) * envelope(t, seconds) * state)
    return samples


def mix(*layers):
    """几个声部叠在一起（取最长的长度）。"""
    length = max(len(layer) for layer in layers)
    return [sum(layer[i] for layer in layers if i < len(layer)) for i in range(length)]


def sequence(*parts, gap=0.02):
    """几个声部先后播放，中间留一点空。"""
    silence = [0.0] * int(RATE * gap)
    out = []
    for index, part in enumerate(parts):
        if index:
            out.extend(silence)
        out.extend(part)
    return out


def save(name, samples):
    peak = max(1e-6, max(abs(s) for s in samples))
    # 统一归一到 0.6 的峰值，免得有的响有的轻
    scale = 0.6 / peak
    data = b"".join(struct.pack("<h", int(max(-1.0, min(1.0, s * scale)) * 32767)) for s in samples)
    OUT.mkdir(parents=True, exist_ok=True)
    with wave.open(str(OUT / (name + ".wav")), "wb") as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(RATE)
        f.writeframes(data)
    return len(samples)


def main():
    sounds = {
        # 点按钮
        "click": tone(1200.0, 0.05, 900.0, decay=12.0),
        # 一条提示（队友回应、学会技能、清掉营地……）
        "alert": sequence(tone(880.0, 0.07, decay=6.0), tone(1320.0, 0.10, decay=6.0), gap=0.0),
        # 给队友发了信号
        "signal": tone(500.0, 0.16, 1100.0, decay=4.0),
        # 英雄打中一下
        "hit": mix(noise(0.07, 0.5, 14.0, 0.3), tone(180.0, 0.08, 120.0, 0.5, 10.0)),
        # 施法
        "cast": tone(400.0, 0.22, 1600.0, decay=3.0, vibrato=0.03),
        # 升级
        "level_up": sequence(tone(660.0, 0.09, decay=3.0), tone(880.0, 0.09, decay=3.0), tone(1320.0, 0.16, decay=3.0), gap=0.0),
        # 英雄倒下
        "hero_down": tone(420.0, 0.5, 140.0, decay=2.5),
        # 英雄复活
        "hero_up": tone(300.0, 0.3, 900.0, decay=2.5),
        # 清掉营地
        "camp": mix(tone(523.0, 0.3, decay=3.0), tone(659.0, 0.3, decay=3.0), tone(784.0, 0.3, decay=3.0)),
        # 胜利、失败
        "victory": sequence(tone(523.0, 0.16, decay=2.0), tone(659.0, 0.16, decay=2.0), tone(784.0, 0.16, decay=2.0), tone(1047.0, 0.36, decay=2.0)),
        "defeat": sequence(tone(392.0, 0.2, decay=2.0), tone(349.0, 0.2, decay=2.0), tone(311.0, 0.2, decay=2.0), tone(262.0, 0.4, decay=2.0)),
        # 开局
        "level_start": sequence(tone(392.0, 0.12, decay=3.0), tone(523.0, 0.2, decay=3.0), gap=0.0),
    }
    for name, samples in sounds.items():
        save(name, samples)
    print("OK generated %d sfx -> %s" % (len(sounds), OUT))


if __name__ == "__main__":
    main()
```


##### `tests/cases/pr9/test_fx_audio.gd`（新建，233 行）

```gdscript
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
	var camp = World.spawn_camp("gnoll_camp", Vector2(800, 800))
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(1200, 800))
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
	for camp_key in ["gnoll_camp", "troll_tribe", "ruin", "boss_camp"]:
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
```

#### 修改的文件

共 12 个，用下面的内容**整个替换**原文件（不要手工合并）：

- `project.godot`
- `data/camps.json`
- `data/skills.json`
- `scripts/skills/skill_effects.gd`
- `scripts/systems/camp.gd`
- `scripts/systems/main.gd`
- `scripts/ui/ui_theme.gd`
- `scripts/units/autocast.gd`
- `scripts/units/hero.gd`
- `scripts/units/unit.gd`
- `scripts/units/unit_overlay.gd`
- `tools/copy_assets.gd`


##### `project.godot`（修改，整文件替换，153 行）

```ini
; War3 Like —— Godot 4.6 工程配置
; 碰撞层：1 = 障碍（树、岩石、金矿），2 = 单位，3 = 建筑

config_version=5

[application]

config/name="War3 Like"
run/main_scene="res://scenes/shell.tscn"
config/features=PackedStringArray("4.6", "GL Compatibility")

[autoload]

GameClock="*res://scripts/core/game_clock.gd"
EventBus="*res://scripts/core/event_bus.gd"
DataRegistry="*res://scripts/data/data_registry.gd"
World="*res://scripts/core/world.gd"
UnitGrid="*res://scripts/core/unit_grid.gd"
PathGrid="*res://scripts/core/path_grid.gd"
SaveData="*res://scripts/core/save_data.gd"
UIBoundsValidator="*res://addons/ui_safety/runtime/ui_bounds_validator.gd"
Audio="*res://scripts/core/audio.gd"

[editor_plugins]

enabled=PackedStringArray("res://addons/ui_safety/plugin.cfg")

[display]

window/size/viewport_width=1280
window/size/viewport_height=720
window/stretch/mode="canvas_items"
window/stretch/aspect="expand"

[input]

cmd_move={
"deadzone": 0.5,
"events": [Object(InputEventMouseButton,"resource_local_to_scene":false,"resource_name":"","device":-1,"window_id":0,"alt_pressed":false,"shift_pressed":false,"ctrl_pressed":false,"meta_pressed":false,"button_mask":0,"position":Vector2(0, 0),"global_position":Vector2(0, 0),"factor":1.0,"button_index":2,"canceled":false,"pressed":true,"double_click":false,"script":null)
]
}
cmd_attack_move={
"deadzone": 0.5,
"events": [Object(InputEventKey,"resource_local_to_scene":false,"resource_name":"","device":-1,"window_id":0,"alt_pressed":false,"shift_pressed":false,"ctrl_pressed":false,"meta_pressed":false,"pressed":false,"keycode":0,"physical_keycode":65,"key_label":0,"unicode":0,"location":0,"echo":false,"script":null)
]
}
cmd_stop={
"deadzone": 0.5,
"events": [Object(InputEventKey,"resource_local_to_scene":false,"resource_name":"","device":-1,"window_id":0,"alt_pressed":false,"shift_pressed":false,"ctrl_pressed":false,"meta_pressed":false,"pressed":false,"keycode":0,"physical_keycode":83,"key_label":0,"unicode":0,"location":0,"echo":false,"script":null)
]
}
cmd_hold={
"deadzone": 0.5,
"events": [Object(InputEventKey,"resource_local_to_scene":false,"resource_name":"","device":-1,"window_id":0,"alt_pressed":false,"shift_pressed":false,"ctrl_pressed":false,"meta_pressed":false,"pressed":false,"keycode":0,"physical_keycode":72,"key_label":0,"unicode":0,"location":0,"echo":false,"script":null)
]
}
select_click={
"deadzone": 0.5,
"events": [Object(InputEventMouseButton,"resource_local_to_scene":false,"resource_name":"","device":-1,"window_id":0,"alt_pressed":false,"shift_pressed":false,"ctrl_pressed":false,"meta_pressed":false,"button_mask":0,"position":Vector2(0, 0),"global_position":Vector2(0, 0),"factor":1.0,"button_index":1,"canceled":false,"pressed":true,"double_click":false,"script":null)
]
}
hero_center={
"deadzone": 0.5,
"events": [Object(InputEventKey,"resource_local_to_scene":false,"resource_name":"","device":-1,"window_id":0,"alt_pressed":false,"shift_pressed":false,"ctrl_pressed":false,"meta_pressed":false,"pressed":false,"keycode":0,"physical_keycode":32,"key_label":0,"unicode":0,"location":0,"echo":false,"script":null)
, Object(InputEventKey,"resource_local_to_scene":false,"resource_name":"","device":-1,"window_id":0,"alt_pressed":false,"shift_pressed":false,"ctrl_pressed":false,"meta_pressed":false,"pressed":false,"keycode":0,"physical_keycode":4194332,"key_label":0,"unicode":0,"location":0,"echo":false,"script":null)
]
}
signal_attack={
"deadzone": 0.5,
"events": [Object(InputEventMouseButton,"resource_local_to_scene":false,"resource_name":"","device":-1,"window_id":0,"alt_pressed":true,"shift_pressed":false,"ctrl_pressed":false,"meta_pressed":false,"button_mask":0,"position":Vector2(0, 0),"global_position":Vector2(0, 0),"factor":1.0,"button_index":1,"canceled":false,"pressed":true,"double_click":false,"script":null)
]
}
signal_defend={
"deadzone": 0.5,
"events": [Object(InputEventMouseButton,"resource_local_to_scene":false,"resource_name":"","device":-1,"window_id":0,"alt_pressed":true,"shift_pressed":false,"ctrl_pressed":false,"meta_pressed":false,"button_mask":0,"position":Vector2(0, 0),"global_position":Vector2(0, 0),"factor":1.0,"button_index":2,"canceled":false,"pressed":true,"double_click":false,"script":null)
]
}
camera_up={
"deadzone": 0.5,
"events": [Object(InputEventKey,"resource_local_to_scene":false,"resource_name":"","device":-1,"window_id":0,"alt_pressed":false,"shift_pressed":false,"ctrl_pressed":false,"meta_pressed":false,"pressed":false,"keycode":0,"physical_keycode":4194320,"key_label":0,"unicode":0,"location":0,"echo":false,"script":null)
]
}
camera_down={
"deadzone": 0.5,
"events": [Object(InputEventKey,"resource_local_to_scene":false,"resource_name":"","device":-1,"window_id":0,"alt_pressed":false,"shift_pressed":false,"ctrl_pressed":false,"meta_pressed":false,"pressed":false,"keycode":0,"physical_keycode":4194322,"key_label":0,"unicode":0,"location":0,"echo":false,"script":null)
]
}
camera_left={
"deadzone": 0.5,
"events": [Object(InputEventKey,"resource_local_to_scene":false,"resource_name":"","device":-1,"window_id":0,"alt_pressed":false,"shift_pressed":false,"ctrl_pressed":false,"meta_pressed":false,"pressed":false,"keycode":0,"physical_keycode":4194319,"key_label":0,"unicode":0,"location":0,"echo":false,"script":null)
]
}
camera_right={
"deadzone": 0.5,
"events": [Object(InputEventKey,"resource_local_to_scene":false,"resource_name":"","device":-1,"window_id":0,"alt_pressed":false,"shift_pressed":false,"ctrl_pressed":false,"meta_pressed":false,"pressed":false,"keycode":0,"physical_keycode":4194321,"key_label":0,"unicode":0,"location":0,"echo":false,"script":null)
]
}
camera_drag={
"deadzone": 0.5,
"events": [Object(InputEventMouseButton,"resource_local_to_scene":false,"resource_name":"","device":-1,"window_id":0,"alt_pressed":false,"shift_pressed":false,"ctrl_pressed":false,"meta_pressed":false,"button_mask":0,"position":Vector2(0, 0),"global_position":Vector2(0, 0),"factor":1.0,"button_index":3,"canceled":false,"pressed":true,"double_click":false,"script":null)
]
}
zoom_in={
"deadzone": 0.5,
"events": [Object(InputEventMouseButton,"resource_local_to_scene":false,"resource_name":"","device":-1,"window_id":0,"alt_pressed":false,"shift_pressed":false,"ctrl_pressed":false,"meta_pressed":false,"button_mask":0,"position":Vector2(0, 0),"global_position":Vector2(0, 0),"factor":1.0,"button_index":4,"canceled":false,"pressed":true,"double_click":false,"script":null)
]
}
zoom_out={
"deadzone": 0.5,
"events": [Object(InputEventMouseButton,"resource_local_to_scene":false,"resource_name":"","device":-1,"window_id":0,"alt_pressed":false,"shift_pressed":false,"ctrl_pressed":false,"meta_pressed":false,"button_mask":0,"position":Vector2(0, 0),"global_position":Vector2(0, 0),"factor":1.0,"button_index":5,"canceled":false,"pressed":true,"double_click":false,"script":null)
]
}
pause={
"deadzone": 0.5,
"events": [Object(InputEventKey,"resource_local_to_scene":false,"resource_name":"","device":-1,"window_id":0,"alt_pressed":false,"shift_pressed":false,"ctrl_pressed":false,"meta_pressed":false,"pressed":false,"keycode":0,"physical_keycode":4194305,"key_label":0,"unicode":0,"location":0,"echo":false,"script":null)
]
}
debug_grid={
"deadzone": 0.5,
"events": [Object(InputEventKey,"resource_local_to_scene":false,"resource_name":"","device":-1,"window_id":0,"alt_pressed":false,"shift_pressed":false,"ctrl_pressed":false,"meta_pressed":false,"pressed":false,"keycode":0,"physical_keycode":71,"key_label":0,"unicode":0,"location":0,"echo":false,"script":null)
]
}
skill_1={
"deadzone": 0.5,
"events": [Object(InputEventKey,"resource_local_to_scene":false,"resource_name":"","device":-1,"window_id":0,"alt_pressed":false,"shift_pressed":false,"ctrl_pressed":false,"meta_pressed":false,"pressed":false,"keycode":0,"physical_keycode":81,"key_label":0,"unicode":0,"location":0,"echo":false,"script":null)
]
}
skill_2={
"deadzone": 0.5,
"events": [Object(InputEventKey,"resource_local_to_scene":false,"resource_name":"","device":-1,"window_id":0,"alt_pressed":false,"shift_pressed":false,"ctrl_pressed":false,"meta_pressed":false,"pressed":false,"keycode":0,"physical_keycode":87,"key_label":0,"unicode":0,"location":0,"echo":false,"script":null)
]
}
skill_3={
"deadzone": 0.5,
"events": [Object(InputEventKey,"resource_local_to_scene":false,"resource_name":"","device":-1,"window_id":0,"alt_pressed":false,"shift_pressed":false,"ctrl_pressed":false,"meta_pressed":false,"pressed":false,"keycode":0,"physical_keycode":69,"key_label":0,"unicode":0,"location":0,"echo":false,"script":null)
]
}
skill_4={
"deadzone": 0.5,
"events": [Object(InputEventKey,"resource_local_to_scene":false,"resource_name":"","device":-1,"window_id":0,"alt_pressed":false,"shift_pressed":false,"ctrl_pressed":false,"meta_pressed":false,"pressed":false,"keycode":0,"physical_keycode":82,"key_label":0,"unicode":0,"location":0,"echo":false,"script":null)
]
}

[layer_names]

2d_physics/layer_1="obstacle"
2d_physics/layer_2="unit"
2d_physics/layer_3="building"

[rendering]

renderer/rendering_method="gl_compatibility"
renderer/rendering_method.mobile="gl_compatibility"
```


##### `data/camps.json`（修改，整文件替换，82 行）

```json
{
 "_note": "中立营地的守卫（野怪）、营地定义和奖励。数值是自己定的，参考 War3 的野怪强度。PR10 校准。",
 "creeps": {
  "_note": "野怪。kind 是 creep：军队大脑不管它们、待命时回血。被杀按 level 给英雄经验。没有模型，先用现有渲染图换色顶替（PR9 再换）",
  "nt_gnoll": {
   "key": "nt_gnoll", "name_cn": "豺狼人", "kind": "creep", "faction": "neutral", "level": 2,
   "hp": 400, "mana": 0, "mana_regen": 0, "armor": 0, "armor_type": "medium",
   "damage_min": 9, "damage_max": 11, "attack_type": "normal", "attack_cooldown": 1.5, "attack_range_px": 44,
   "move_speed_px": 176, "radius": 12, "gold": 0, "lumber": 0, "food": 0, "build_time": 0, "requires_tier": 1, "requires_buildings": [], "abilities": [],
   "sprite": "res://assets/sprites/units/or_peon.png", "sprite_scale": 0.12, "tint": "#a07a48"
  },
  "nt_gnoll_warden": {
   "key": "nt_gnoll_warden", "name_cn": "豺狼人卫兵", "kind": "creep", "faction": "neutral", "level": 4,
   "hp": 700, "mana": 0, "mana_regen": 0, "armor": 2, "armor_type": "heavy",
   "damage_min": 16, "damage_max": 20, "attack_type": "normal", "attack_cooldown": 1.6, "attack_range_px": 44,
   "move_speed_px": 176, "radius": 12, "gold": 0, "lumber": 0, "food": 0, "build_time": 0, "requires_tier": 1, "requires_buildings": [], "abilities": [],
   "sprite": "res://assets/sprites/units/or_grunt.png", "sprite_scale": 0.13, "tint": "#b08a4c"
  },
  "nt_troll": {
   "key": "nt_troll", "name_cn": "巨魔猎头者", "kind": "creep", "faction": "neutral", "level": 3,
   "hp": 400, "mana": 0, "mana_regen": 0, "armor": 0, "armor_type": "medium",
   "damage_min": 18, "damage_max": 20, "attack_type": "pierce", "attack_cooldown": 1.6, "attack_range_px": 230,
   "move_speed_px": 176, "radius": 12, "gold": 0, "lumber": 0, "food": 0, "build_time": 0, "requires_tier": 1, "requires_buildings": [], "abilities": [],
   "sprite": "res://assets/sprites/units/or_headhunter.png", "sprite_scale": 0.12, "tint": ""
  },
  "nt_ogre": {
   "key": "nt_ogre", "name_cn": "食人魔", "kind": "creep", "faction": "neutral", "level": 5,
   "hp": 900, "mana": 0, "mana_regen": 0, "armor": 2, "armor_type": "heavy",
   "damage_min": 22, "damage_max": 28, "attack_type": "normal", "attack_cooldown": 1.7, "attack_range_px": 44,
   "move_speed_px": 160, "radius": 14, "gold": 0, "lumber": 0, "food": 0, "build_time": 0, "requires_tier": 1, "requires_buildings": [], "abilities": [],
   "sprite": "res://assets/sprites/units/or_grunt.png", "sprite_scale": 0.17, "tint": "#c09a5c"
  },
  "nt_ogre_lord": {
   "key": "nt_ogre_lord", "name_cn": "深渊领主", "kind": "creep", "faction": "neutral", "level": 8,
   "hp": 2200, "mana": 0, "mana_regen": 0, "armor": 4, "armor_type": "heavy",
   "damage_min": 45, "damage_max": 60, "attack_type": "normal", "attack_cooldown": 1.8, "attack_range_px": 48,
   "move_speed_px": 160, "radius": 16, "gold": 0, "lumber": 0, "food": 0, "build_time": 0, "requires_tier": 1, "requires_buildings": [], "abilities": [],
   "sprite": "res://assets/sprites/units/nt_pit_lord.png", "sprite_scale": 0.26, "tint": ""
  }
 },
 "units": {
  "merc_troll": {
   "key": "merc_troll", "name_cn": "巨魔援军", "kind": "unit", "faction": "neutral", "level": 3,
   "hp": 400, "mana": 0, "mana_regen": 0, "armor": 0, "armor_type": "medium",
   "damage_min": 18, "damage_max": 20, "attack_type": "pierce", "attack_cooldown": 1.6, "attack_range_px": 230,
   "move_speed_px": 176, "radius": 12, "gold": 0, "lumber": 0, "food": 0, "build_time": 0, "requires_tier": 1, "requires_buildings": [], "abilities": [],
   "sprite": "res://assets/sprites/units/or_headhunter.png", "sprite_scale": 0.12, "tint": "",
   "_note": "清掉巨魔部落后周期性加入清营一方的援军。不占人口，算部队（军队大脑会指挥它）"
  }
 },
 "camps": {
  "_note": "kind 决定奖励类型：economy 经济 / reinforce 周期援军 / tech 解锁科技 / boss 大奖。xp 是清营时给清营一方英雄的额外经验。prop 是营地中间的装饰图（PR9），纯装饰",
  "gnoll_camp": {
   "key": "gnoll_camp", "name_cn": "豺狼人营地", "kind": "economy", "xp": 120,
   "prop": "res://assets/sprites/units/nt_mercenary_camp.png",
   "guards": [{"key": "nt_gnoll", "count": 3}, {"key": "nt_gnoll_warden", "count": 1}],
   "reward": {"gold": 300, "lumber": 100, "income_mult": 0.2},
   "_desc": "清掉后清营一方立刻拿到 300 金 100 木，之后采集收入 +20%"
  },
  "troll_tribe": {
   "key": "troll_tribe", "name_cn": "巨魔部落", "kind": "reinforce", "xp": 150,
   "prop": "res://assets/sprites/units/nt_tavern.png",
   "guards": [{"key": "nt_troll", "count": 3}, {"key": "nt_gnoll_warden", "count": 1}],
   "reward": {"interval": 45, "count": 2, "unit": "merc_troll", "max_alive": 6},
   "_desc": "清掉后每 45 秒有 2 个巨魔猎头者加入清营一方，最多同时存在 6 个"
  },
  "ruin": {
   "key": "ruin", "name_cn": "古老废墟", "kind": "tech", "xp": 200,
   "prop": "res://assets/sprites/units/nt_goblin_laboratory.png",
   "guards": [{"key": "nt_gnoll_warden", "count": 2}, {"key": "nt_troll", "count": 2}],
   "reward": {"tier": 2},
   "_desc": "清掉后清营一方的主基地立刻免费升到二本；已经是二本就免费研究一级攻击和护甲"
  },
  "boss_camp": {
   "key": "boss_camp", "name_cn": "首领营地", "kind": "boss", "xp": 400,
   "prop": "res://assets/sprites/units/nt_fountain_of_health.png",
   "guards": [{"key": "nt_ogre_lord", "count": 1}, {"key": "nt_ogre", "count": 2}],
   "reward": {"gold": 500, "hero_stats": 3},
   "_desc": "清掉后清营一方拿到 500 金，清营一方的英雄三围各 +3"
  }
 }
}
```


##### `data/skills.json`（修改，整文件替换，167 行）

```json
{
 "_note": "英雄技能、单位的自动施法、召唤物。数值取自 War3，一部分做了简化（见各项的 _desc）。PR10 校准。",
 "_source": "E:/godot/rts/godot_rts_start/docs/reference/units/warcraft/wc3.md",
 "skills": {
  "blizzard": {
   "key": "blizzard",
   "name_cn": "暴风雪",
   "target": "point",
   "range_px": 700,
   "radius_px": 110,
   "_desc": "指定一片区域，1 秒内落下 4 波冰雨，每波对范围内的敌人造成法术伤害",
   "levels": [
    {"mana": 75, "cooldown": 6, "waves": 4, "wave_damage": 40, "wave_interval": 0.25},
    {"mana": 100, "cooldown": 6, "waves": 4, "wave_damage": 60, "wave_interval": 0.25},
    {"mana": 125, "cooldown": 6, "waves": 4, "wave_damage": 80, "wave_interval": 0.25}
   ]
  },
  "water_elemental": {
   "key": "water_elemental",
   "name_cn": "召唤水元素",
   "target": "none",
   "summon": "hu_water_elemental",
   "_desc": "在身边召唤水元素替你打，60 秒后消失。水元素不占人口、不算部队、被杀不给经验",
   "levels": [
    {"mana": 125, "cooldown": 30, "count": 1, "duration": 60, "summon_level": 1},
    {"mana": 125, "cooldown": 30, "count": 2, "duration": 60, "summon_level": 2},
    {"mana": 125, "cooldown": 30, "count": 3, "duration": 60, "summon_level": 3}
   ]
  },
  "brilliance_aura": {
   "key": "brilliance_aura",
   "name_cn": "辉煌光环",
   "target": "passive",
   "radius_px": 420,
   "_desc": "被动：周围的友军持续回魔",
   "levels": [
    {"mana_regen": 0.75},
    {"mana_regen": 1.5},
    {"mana_regen": 2.25}
   ]
  },
  "mass_teleport": {
   "key": "mass_teleport",
   "name_cn": "群体传送",
   "target": "ally",
   "ultimate": true,
   "radius_px": 250,
   "_desc": "终极技能：把英雄和身边的友军瞬间传送到一个己方单位或建筑旁",
   "levels": [
    {"mana": 100, "cooldown": 15},
    {"mana": 100, "cooldown": 15},
    {"mana": 100, "cooldown": 15}
   ]
  },
  "storm_bolt": {
   "key": "storm_bolt",
   "name_cn": "风暴之锤",
   "target": "enemy",
   "range_px": 500,
   "_desc": "掷出一锤，对单个敌人造成法术伤害并眩晕",
   "levels": [
    {"mana": 75, "cooldown": 8, "damage": 100, "stun": 2},
    {"mana": 75, "cooldown": 8, "damage": 200, "stun": 3},
    {"mana": 75, "cooldown": 8, "damage": 300, "stun": 4}
   ]
  },
  "thunder_clap": {
   "key": "thunder_clap",
   "name_cn": "雷霆一击",
   "target": "none",
   "radius_px": 220,
   "_desc": "以自己为中心震击，范围内的敌人受法术伤害并被减速",
   "levels": [
    {"mana": 80, "cooldown": 6, "damage": 60, "slow": 0.5, "slow_seconds": 4},
    {"mana": 80, "cooldown": 6, "damage": 100, "slow": 0.5, "slow_seconds": 5},
    {"mana": 80, "cooldown": 6, "damage": 140, "slow": 0.5, "slow_seconds": 6}
   ]
  },
  "bash": {
   "key": "bash",
   "name_cn": "重击",
   "target": "passive",
   "_desc": "被动：攻击时有一定几率额外造成伤害并眩晕 1 秒",
   "levels": [
    {"chance": 0.25, "damage": 25, "stun": 1},
    {"chance": 0.25, "damage": 50, "stun": 1},
    {"chance": 0.25, "damage": 75, "stun": 1}
   ]
  },
  "avatar": {
   "key": "avatar",
   "name_cn": "天神下凡",
   "target": "none",
   "ultimate": true,
   "_desc": "终极技能：变大变强，持续 60 秒",
   "levels": [
    {"mana": 150, "cooldown": 180, "hp": 500, "armor": 5, "damage": 40, "duration": 60},
    {"mana": 150, "cooldown": 180, "hp": 500, "armor": 7, "damage": 50, "duration": 60},
    {"mana": 150, "cooldown": 180, "hp": 500, "armor": 10, "damage": 60, "duration": 60}
   ]
  }
 },
 "autocast": {
  "_note": "普通单位的自动施法。单位数据的 abilities 里列了哪个 key，它就会自动用哪个",
  "heal": {
   "key": "heal",
   "name_cn": "治疗",
   "mana": 20,
   "cooldown": 1.0,
   "range_px": 300,
   "amount": 60,
   "hp_threshold": 0.85,
   "_desc": " War3 里是持续回血，这里简化成一次性回 60 血"
  },
  "slow": {
   "key": "slow",
   "name_cn": "减速",
   "mana": 50,
   "cooldown": 2.0,
   "range_px": 450,
   "slow": 0.5,
   "duration": 20,
   "_desc": "让 450 像素内的一个敌人移速减半，持续 20 秒。War3 里是 60 秒"
  },
  "bloodlust": {
   "key": "bloodlust",
   "name_cn": "嗜血",
   "mana": 40,
   "cooldown": 2.0,
   "range_px": 450,
   "attack_speed": 1.4,
   "move_speed": 1.25,
   "duration": 20,
   "_desc": "让 450 像素内的一个友军攻速 +40%、移速 +25%，持续 20 秒"
  }
 },
 "summons": {
  "hu_water_elemental": {
   "key": "hu_water_elemental",
   "name_cn": "水元素",
   "kind": "summon",
   "faction": "human",
   "hp": 400,
   "mana": 0,
   "mana_regen": 0,
   "armor": 0,
   "armor_type": "medium",
   "damage_min": 15,
   "damage_max": 20,
   "attack_type": "pierce",
   "attack_cooldown": 1.5,
   "attack_range_px": 230,
   "move_speed_px": 176,
   "radius": 12,
   "gold": 0,
   "lumber": 0,
   "food": 0,
   "build_time": 0,
   "requires_tier": 1,
   "requires_buildings": [],
   "abilities": [],
   "sprite": "res://assets/sprites/units/un_shade.png",
   "sprite_scale": 0.14,
   "tint": "#6cc4ff"
  }
 }
}
```


##### `scripts/skills/skill_effects.gd`（修改，整文件替换，126 行）

```gdscript
extends RefCounted
## 技能效果的实现。每个主动技能一个分支；hero.gd 在施放时按技能 key 调过来。
## 被动技能（辉煌光环、重击）不在这里，直接写在 hero.gd 的每帧逻辑和攻击流程里。
##
## 约定：法术伤害一律调 take_damage(伤害, 来源, "spell", true)——
## 吃"法术对护甲类型"的克制倍率（对英雄是 70%），但不吃护甲值的减免。
## 每个技能放的时候顺带调一次 Fx（PR9）：只是画面，不影响结算和测试。

const BuildingScript := preload("res://scripts/buildings/building.gd")
const Fx := preload("res://scripts/fx/fx.gd")

## 施放一个技能。target_pos 是地面点，target 是选中的单位或建筑，用哪个看 data.target
static func apply(hero, data: SkillData, level: int, target_pos: Vector2, target) -> void:
	var p := data.params(level)
	match data.key:
		"blizzard":
			hero.start_channel(data, level, target_pos)
		"water_elemental":
			_summon(hero, data, p)
		"storm_bolt":
			_storm_bolt(hero, p, target)
		"thunder_clap":
			_thunder_clap(hero, data, p)
		"avatar":
			_avatar(hero, p)
		"mass_teleport":
			_mass_teleport(hero, data, target)
		_:
			push_error("技能 %s 没有实现效果" % data.key)


## 暴风雪的一波：以 center 为中心的圆里的敌人各受一次法术伤害。由英雄的引导逻辑每波调一次
static func blizzard_wave(hero, data: SkillData, level: int, center: Vector2) -> void:
	var p := data.params(level)
	var damage := float(p.get("wave_damage", 0.0))
	for u in UnitGrid.query(center, data.radius_px):
		if not _is_enemy_of(hero, u):
			continue
		if u.global_position.distance_to(center) > data.radius_px:
			continue
		u.take_damage(damage, hero, "spell", true)
	# 一波冰雨：圈里炸开一圈蓝色的点
	Fx.burst(center, Fx.ICE, 16, 0.35, data.radius_px)
	Fx.ring(center, data.radius_px, Fx.ICE, 0.4)


static func _summon(hero, data: SkillData, p: Dictionary) -> void:
	var count := maxi(1, int(p.get("count", 1)))
	var summon_level := int(p.get("summon_level", 1))
	# 技能等级越高，召唤物越强
	var hp_scale := 1.0 + 0.35 * float(summon_level - 1)
	var damage_scale := 1.0 + 0.4 * float(summon_level - 1)
	for i in count:
		var pos: Vector2 = hero.global_position + Vector2.from_angle(TAU * float(i) / float(count) + 0.5) * 80.0
		var unit = World.spawn_unit(data.summon_key, hero.player, pos)
		unit.modifiers.set_base("max_hp", float(unit.stats.hp) * hp_scale)
		unit.hp = unit.max_hp()
		unit.modifiers.set_base("attack_damage", (unit.stats.damage_min + unit.stats.damage_max) * 0.5 * damage_scale)
		unit.apply_timed_life(float(p.get("duration", 60.0)))
		hero.summons.append(unit)
		Fx.burst(pos, Fx.TELEPORT, 10, 0.5, 50.0)
	Fx.ring(hero.global_position, 110.0, Fx.TELEPORT, 0.5)


static func _storm_bolt(hero, p: Dictionary, target) -> void:
	if target == null or not is_instance_valid(target) or target.dead:
		return
	# 一道金光飞过去，到了再炸开。伤害是即时结算的，光只是给人看的
	Fx.bolt(hero.global_position + Vector2(0.0, -24.0), target.global_position, Fx.HOLY, 0.15)
	Fx.burst(target.global_position, Fx.HOLY, 8, 0.3, 40.0)
	target.take_damage(float(p.get("damage", 0.0)), hero, "spell", true)
	# 目标可能被这一锤打死了
	if is_instance_valid(target) and not target.dead:
		target.apply_stun(float(p.get("stun", 0.0)))


static func _thunder_clap(hero, data: SkillData, p: Dictionary) -> void:
	var center: Vector2 = hero.global_position
	Fx.ring(center, data.radius_px, Fx.SLOW, 0.45)
	Fx.burst(center, Fx.SLOW, 14, 0.4, data.radius_px * 0.8)
	for u in UnitGrid.query(center, data.radius_px):
		if not _is_enemy_of(hero, u):
			continue
		if u.global_position.distance_to(center) > data.radius_px:
			continue
		u.take_damage(float(p.get("damage", 0.0)), hero, "spell", true)
		if is_instance_valid(u) and not u.dead:
			u.apply_slow(float(p.get("slow", 0.5)), float(p.get("slow_seconds", 4.0)))


static func _avatar(hero, p: Dictionary) -> void:
	var duration := float(p.get("duration", 60.0))
	hero.add_timed_modifier("avatar", "max_hp", float(p.get("hp", 0.0)), 1.0, duration)
	hero.add_timed_modifier("avatar", "armor", float(p.get("armor", 0.0)), 1.0, duration)
	hero.add_timed_modifier("avatar", "attack_damage", float(p.get("damage", 0.0)), 1.0, duration)
	hero.heal(float(p.get("hp", 0.0)))
	Fx.ring(hero.global_position, 90.0, Fx.HOLY, 0.6)
	Fx.text(hero.global_position + Vector2(0.0, -70.0), "天神下凡", Fx.HOLY)


static func _mass_teleport(hero, data: SkillData, target) -> void:
	if target == null or not is_instance_valid(target) or target.dead:
		return
	var dest: Vector2 = target.center() if target is BuildingScript else target.global_position
	var source: Vector2 = hero.global_position
	Fx.ring(source, data.radius_px, Fx.TELEPORT, 0.5)
	var movers: Array = [hero]
	for u in UnitGrid.query(hero.global_position, data.radius_px):
		if not _is_ally_of(hero, u):
			continue
		if u.global_position.distance_to(hero.global_position) <= data.radius_px:
			movers.append(u)
	for i in movers.size():
		var offset := Vector2.from_angle(TAU * float(i) / float(movers.size())) * 70.0
		movers[i].teleport_to(World.find_free_spot(dest + offset, movers[i].stats.radius))
	Fx.ring(dest, 100.0, Fx.TELEPORT, 0.5)


static func _is_enemy_of(hero, u) -> bool:
	return u != null and is_instance_valid(u) and not u.dead and u.player != null \
		and World.is_hostile(hero.player, u.player)


static func _is_ally_of(hero, u) -> bool:
	return u != null and is_instance_valid(u) and not u.dead and u.player != null \
		and u.player.team == hero.player.team
```


##### `scripts/systems/camp.gd`（修改，整文件替换，246 行）

```gdscript
extends Node2D
## 中立营地：地图上一群守卫（野怪）加一份奖励。谁清掉守卫，奖励就归谁那一方。
## 生成用 World.spawn_camp(营地 key, 位置)。
##
## 守卫：中立阵营，只主动打英雄和召唤物（AI 的部队不主动打野怪，野怪也不主动打它们，
##       被打了会还手），只在营地附近转（单位自带的索敌范围和追击距离），待命时回血。
##       玩家把进攻信号点在营地上时守卫会被"点名"（provoke），之后和谁都打。
##       守卫的行为全在 unit.gd 里，这里只负责摆人和数人头。
## 奖励类型（data/camps.json 里每个营地的 kind）：
##   economy   立刻给清营一方金和木，之后采集收入提高
##   reinforce 每隔一段时间派几个援军到清营一方的主基地
##   tech      清营一方的主基地立刻免费升二本（已二本则免费研究）
##   boss      大额金币 + 清营一方英雄三围提升
## 不刷新。一个营地只能被清一次。清掉时发 EventBus.camp_captured。
## 营地中间有一张装饰图（camps.json 的 prop，PR9）：帐篷、泉水之类，不占格子、不能被打。

signal captured(camp: Node)

const Fx := preload("res://scripts/fx/fx.gd")

## 守卫站位的圈：第一个 60 像素，之后每多一个远 22 像素
const GUARD_RING_START := 60.0
const GUARD_RING_STEP := 22.0
## 营地装饰图缩放到多大（原图 512 像素）
const PROP_SCALE := 0.2
const KIND_COLORS := {
	"economy": Color(0.95, 0.8, 0.25),
	"reinforce": Color(0.75, 0.5, 1.0),
	"tech": Color(0.4, 0.85, 0.95),
	"boss": Color(1.0, 0.35, 0.25),
}
const CAPTURED_COLOR := Color(0.35, 1.0, 0.5)

var data: Dictionary                 # camps.json 里的这一项
var camp_key := ""
var kind := ""
var name_cn := ""
var guards: Array = []               # 还活着的守卫
var is_captured: bool = false
var captured_by: PlayerState = null   # 清营的一方
var reinforcements: Array = []        # 这个营地派出去、还活着的援军

var _reinforce_timer: float = 0.0


## 加入场景树之前调用
func setup(camp_data: Dictionary, world_pos: Vector2) -> void:
	data = camp_data
	camp_key = String(data.get("key", ""))
	kind = String(data.get("kind", ""))
	name_cn = String(data.get("name_cn", camp_key))
	global_position = world_pos
	z_index = -5                  # 圈画在地面上面、单位和建筑下面



func _ready() -> void:
	_spawn_guards()
	_spawn_prop()
	World.unit_died.connect(_on_unit_died)
	World.register_camp(self)


## 营地中间的装饰图：压在圈上面、单位下面
func _spawn_prop() -> void:
	var path: String = String(data.get("prop", ""))
	if path == "" or not ResourceLoader.exists(path):
		return
	var prop := Sprite2D.new()
	prop.name = "Prop"
	prop.texture = load(path)
	prop.scale = Vector2(PROP_SCALE, PROP_SCALE)
	# 图的底边对齐营地中心，看起来营地的圈是围着它画的
	prop.offset = Vector2(0.0, -prop.texture.get_height() * 0.42)
	prop.z_index = 1
	prop.modulate = Color(1, 1, 1, 0.92)
	add_child(prop)


## 在营地周围的圈上摆守卫
func _spawn_guards() -> void:
	var index := 0
	for group in data.get("guards", []):
		for i in int(group.get("count", 0)):
			var angle := TAU * float(index) * 0.618          # 黄金角：错开站，不排成一条线
			var radius := GUARD_RING_START + GUARD_RING_STEP * float(index / 3)
			var pos := global_position + Vector2.from_angle(angle) * radius
			guards.append(World.spawn_unit(String(group.get("key", "")), World.neutral_player(), pos))
			index += 1


func _physics_process(delta: float) -> void:
	if is_captured:
		_tick_reinforce(delta)


func _exit_tree() -> void:
	World.unregister_camp(self)


## 有单位死亡：是自己的守卫就划掉；划完了算清营，把奖励发给打死最后一个守卫的那一方
func _on_unit_died(unit: Node, killer: Node) -> void:
	if is_captured or not guards.has(unit):
		return
	guards.erase(unit)
	if guards.is_empty():
		_capture(killer)


func _capture(killer: Node) -> void:
	is_captured = true
	var team: PlayerState = null
	if killer != null and is_instance_valid(killer) and killer.player != null:
		team = killer.player
		if team.team == World.TEAM_NEUTRAL:
			team = null       # 野怪自己人打死了最后一个，没人领奖
	captured_by = team
	queue_redraw()
	# 清营的反馈：绿圈扩散、绿光四散（PR9）
	Fx.ring(global_position, 120.0, CAPTURED_COLOR, 0.8)
	Fx.burst(global_position, CAPTURED_COLOR, 18, 0.7, 90.0)
	if team != null:
		_apply_reward(team)
		_give_xp(team)
		EventBus.alert.emit("清掉了%s！%s" % [name_cn, reward_text()], global_position)
	captured.emit(self)
	EventBus.camp_captured.emit(self)


## 把奖励发给清营的一方
func _apply_reward(team: PlayerState) -> void:
	var reward: Dictionary = data.get("reward", {})
	match kind:
		"economy":
			team.add_gold_flat(int(reward.get("gold", 0)))
			team.add_lumber_flat(int(reward.get("lumber", 0)))
			team.income_mult += float(reward.get("income_mult", 0.0))
		"reinforce":
			_reinforce_timer = float(reward.get("interval", 45.0))   # 先等一个周期，再派第一波
		"tech":
			var hall = _main_hall_of(team)
			if hall != null and team.tier < int(reward.get("tier", 2)):
				hall.finish_upgrade_now()
			else:
				for key in ["attack", "armor"]:
					if not team.is_upgrade_maxed(key):
						team.upgrades[key] = team.upgrade_level(key) + 1
				World.apply_upgrades(team)
		"boss":
			team.add_gold_flat(int(reward.get("gold", 0)))
			var bonus := float(reward.get("hero_stats", 0.0))
			for u in World.units:
				if is_instance_valid(u) and not u.dead and u.stats.kind == "hero" and u.player.team == team.team:
					u.add_bonus_stats(bonus, bonus, bonus)


## 清营的额外经验，给清营一方的所有英雄
func _give_xp(team: PlayerState) -> void:
	var amount := float(data.get("xp", 0.0))
	if amount <= 0.0:
		return
	for u in World.units:
		if is_instance_valid(u) and not u.dead and u.stats.kind == "hero" and u.player.team == team.team:
			u.gain_xp(amount)


## 援军型营地：每隔 interval 秒派 count 个单位到清营一方的主基地，同时存在的援军不超过 max_alive
func _tick_reinforce(delta: float) -> void:
	var reward: Dictionary = data.get("reward", {})
	if not reward.has("interval") or captured_by == null:
		return
	_reinforce_timer -= delta
	if _reinforce_timer > 0.0:
		return
	_reinforce_timer = float(reward.get("interval", 45.0))
	_prune_reinforcements()
	var room := int(reward.get("max_alive", 6)) - reinforcements.size()
	if room <= 0:
		return
	var hall = _main_hall_of(captured_by)
	if hall == null:
		return
	for i in mini(int(reward.get("count", 1)), room):
		var pos: Vector2 = hall.exit_point_toward(hall.rally_point) + Vector2(float(i) * 36.0, 0.0)
		var unit = World.spawn_unit(String(reward.get("unit", "")), captured_by, pos)
		# 援军出生后会去集结点，交给军队大脑管
		unit.issue_move(hall.rally_point)
		reinforcements.append(unit)


func _prune_reinforcements() -> void:
	for i in range(reinforcements.size() - 1, -1, -1):
		var u = reinforcements[i]
		if not is_instance_valid(u) or u.dead:
			reinforcements.remove_at(i)


func _main_hall_of(team: PlayerState) -> Node:
	for b in World.buildings_of(team):
		if b.is_constructed and b.stats.is_main_hall:
			return b
	return null


## 奖励的一句话说明（给提示文字用）
func reward_text() -> String:
	var reward: Dictionary = data.get("reward", {})
	match kind:
		"economy":
			return "%s 获得 %d 金 %d 木，采集收入 +%d%%" % [
				"友军" if captured_by != null and captured_by.team == World.TEAM_ALLY else "敌方",
				int(reward.get("gold", 0)), int(reward.get("lumber", 0)), roundi(float(reward.get("income_mult", 0.0)) * 100.0)]
		"reinforce":
			return "巨魔每 %d 秒加入 %s 的部队" % [int(reward.get("interval", 0)),
				"友军" if captured_by != null and captured_by.team == World.TEAM_ALLY else "敌方"]
		"tech":
			return "%s 的主基地升到二本" % ("友军" if captured_by != null and captured_by.team == World.TEAM_ALLY else "敌方")
		"boss":
			return "%s 获得 %d 金，英雄三围提升" % [
				"友军" if captured_by != null and captured_by.team == World.TEAM_ALLY else "敌方", int(reward.get("gold", 0))]
	return ""


func alive_guard_count() -> int:
	return guards.size()


## 玩家把进攻信号点在了这个营地上：守卫被"点名"，之后和谁都打（包括 AI 的部队）。
## 平时守卫只主动打英雄和召唤物，AI 的部队也不主动打野怪，路过的部队不会把营地清掉
func provoke() -> void:
	for g in guards:
		if is_instance_valid(g) and not g.dead:
			g.provoked = true


## 地上画一个圈：没清时是营地类型的颜色，清了变绿
func _draw() -> void:
	var color: Color = KIND_COLORS.get(kind, Color.WHITE)
	var text := name_cn
	if is_captured:
		color = CAPTURED_COLOR
		text += "（已清）"
	draw_arc(Vector2.ZERO, 96.0, 0.0, TAU, 64, Color(color.r, color.g, color.b, 0.35), 3.0)
	draw_arc(Vector2.ZERO, 20.0, 0.0, TAU, 24, Color(color.r, color.g, color.b, 0.5), 2.0)
	# 名字写在圈的上方、居中：营地里有了装饰图（PR9）之后，写在圈里会被图和守卫挡住
	draw_string(ThemeDB.fallback_font, Vector2(-80.0, -138.0), text, HORIZONTAL_ALIGNMENT_CENTER, 160, 13, color)
```


##### `scripts/systems/main.gd`（修改，整文件替换，175 行）

```gdscript
extends Node2D
## 关卡场景。PR7 起由游戏流程壳（shell.gd）在选关之后打开；直接运行本场景、测试、截图时加载 standard 关。
## 这里做四件事：按关卡配置摆出世界、生成英雄、监视胜负、给 HUD 提供状态。
## 镜头、英雄指令、HUD 各是自己的脚本。PR2–PR6 这里是开发地图 + 左上角的调试文字。

const HeroScript := preload("res://scripts/units/hero.gd")
const HeroCommandScript := preload("res://scripts/systems/hero_command.gd")
const LevelBuilder := preload("res://scripts/systems/level_builder.gd")
const Fx := preload("res://scripts/fx/fx.gd")

## 多久看一次双方的主基地还在不在
const END_CHECK_SECONDS := 0.5

## 要加载哪一关（data/levels.json 的 key）。空 = standard
@export var level_key := ""

## 用哪个英雄（data/heroes.json 的 key）。空 = 存档里选的英雄
@export var hero_key := ""

var level: Dictionary
var ended := false                 # 这一关已经分出胜负，不再重复发信号
var hero: HeroScript
var _bases: Dictionary = {}
var _kills_by_hero := 0
var _end_timer: float = END_CHECK_SECONDS

@onready var ground: Node2D = $Ground
@onready var camera: Camera2D = $Camera2D
@onready var hud: CanvasLayer = $Hud
@onready var hero_command: HeroCommandScript = $HeroCommand


func _ready() -> void:
	var key := level_key if level_key != "" else LevelBuilder.DEFAULT_LEVEL
	_bases = LevelBuilder.build_level(key)
	level = _bases["level"]
	var chosen_hero := hero_key if hero_key != "" else SaveData.selected_hero
	if not SaveData.is_hero_unlocked(chosen_hero):
		chosen_hero = SaveData.DEFAULT_HERO
	hero = World.spawn_unit(chosen_hero, ally_player(), _bases["hero_spawn"])
	apply_meta()
	hero_command.bind_hero(hero)
	camera.jump_to(hero.global_position)
	ground.map_rect = World.map_rect
	ground.queue_redraw()
	hud.setup(self)
	World.unit_died.connect(_on_unit_died)
	World.unit_damaged.connect(_on_unit_damaged)
	Audio.play("level_start")


## 把局外养成应用到这一局：天赋加到英雄或队友身上，带着的装备开局就生效。
## 每一样都按 meta.json 里的 effect / 数值算，这里不写死数字
func apply_meta() -> void:
	var might := SaveData.talent_level("might")
	if might > 0:
		var per_level := float(DataRegistry.get_talent("might").get("effect", {}).get("stats", 0))
		hero.add_bonus_stats(per_level * might, per_level * might, per_level * might)
	var logistics := SaveData.talent_level("logistics")
	if logistics > 0:
		ally_player().income_mult += float(DataRegistry.get_talent("logistics").get("effect", {}).get("income", 0.0)) * logistics
	hero.respawn_bonus_seconds = float(DataRegistry.get_talent("resilience").get("effect", {}).get("respawn", 0.0)) \
		* SaveData.talent_level("resilience")
	for key in SaveData.equipped:
		var item: Dictionary = DataRegistry.get_item(String(key))
		var stats: Array = item.get("stats", [0, 0, 0])
		hero.add_bonus_stats(float(stats[0]), float(stats[1]), float(stats[2]))
		if float(item.get("hp", 0)) != 0.0:
			hero.modifiers.add_modifier("meta", "max_hp", float(item["hp"]), 1.0)
		if float(item.get("mana", 0)) != 0.0:
			hero.modifiers.add_modifier("meta", "max_mana", float(item["mana"]), 1.0)
		if float(item.get("damage", 0)) != 0.0:
			hero.modifiers.add_modifier("meta", "attack_damage", float(item["damage"]), 1.0)
	# 装备是开局就戴着的：加完之后回满
	hero.hp = hero.max_hp()
	hero.mana = hero.max_mana()


func _process(_delta: float) -> void:
	if is_queued_for_deletion():
		return
	hud.refresh()


func _physics_process(delta: float) -> void:
	if ended:
		return
	_end_timer -= delta
	if _end_timer <= 0.0:
		_end_timer = END_CHECK_SECONDS
		_check_end()


func ally_player() -> PlayerState:
	return _bases["ally"]["player"]


## 某一方的 {"player", "hall", "ai", "army"}，side 是 "ally" 或 "enemy"
func side(side_name: String) -> Dictionary:
	return _bases[side_name]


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

## 敌方主基地没了算赢，友方主基地没了算输。两边同一帧都没了算输（守好自己的基地优先）
func _check_end() -> void:
	if _hall_gone("enemy"):
		_end("victory")
	elif _hall_gone("ally"):
		_end("defeat")


func _hall_gone(side_name: String) -> bool:
	var hall = _bases[side_name]["hall"]
	return not is_instance_valid(hall) or hall.dead


func _end(result: String) -> void:
	ended = true
	EventBus.level_ended.emit(result)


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
	}


func _on_unit_died(_unit, killer) -> void:
	if killer == hero:
		_kills_by_hero += 1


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


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("debug_grid"):
		ground.toggle_grid()
```


##### `scripts/ui/ui_theme.gd`（修改，整文件替换，105 行）

```gdscript
extends RefCounted
## 界面的统一外观（PR7）。所有界面用它建主题和常用控件，保证风格一致：
## 字号只用 13 / 14 / 16 / 18 / 22，间距是 4 的倍数（见总纲第 13 节）。
## 用法：const UITheme := preload("res://scripts/ui/ui_theme.gd")，然后 UITheme.build() / UITheme.button("开始")

const FONT_SMALL := 13
const FONT_BODY := 14
const FONT_TITLE := 18
const FONT_HUGE := 22
const COLOR_TEXT := Color(0.93, 0.91, 0.84)
const COLOR_DIM := Color(0.7, 0.68, 0.62)
const COLOR_GOLD := Color(0.98, 0.82, 0.3)
const COLOR_ALERT := Color(1.0, 0.9, 0.45)
const COLOR_GOOD := Color(0.45, 1.0, 0.55)
const COLOR_BAD := Color(1.0, 0.4, 0.35)
const COLOR_ALLY := Color(0.25, 0.55, 1.0)
const COLOR_ENEMY := Color(1.0, 0.25, 0.2)
const COLOR_NEUTRAL := Color(0.85, 0.75, 0.3)

static var _theme: Theme = null


## 整套界面的主题（只建一次）
static func build() -> Theme:
	if _theme != null:
		return _theme
	var t := Theme.new()
	t.default_font_size = FONT_BODY
	t.set_color("font_color", "Label", COLOR_TEXT)
	t.set_stylebox("panel", "PanelContainer", panel_box(Color(0.07, 0.08, 0.1, 0.88), Color(0.5, 0.4, 0.22)))
	t.set_stylebox("panel", "Panel", panel_box(Color(0.07, 0.08, 0.1, 0.88), Color(0.5, 0.4, 0.22)))
	var normal := panel_box(Color(0.16, 0.18, 0.22), Color(0.55, 0.46, 0.28))
	var hover := panel_box(Color(0.26, 0.3, 0.36), Color(0.95, 0.8, 0.4))
	var pressed := panel_box(Color(0.1, 0.11, 0.14), Color(0.95, 0.8, 0.4))
	var disabled := panel_box(Color(0.11, 0.11, 0.12), Color(0.3, 0.3, 0.3))
	for kind in ["Button"]:
		t.set_stylebox("normal", kind, normal)
		t.set_stylebox("hover", kind, hover)
		t.set_stylebox("pressed", kind, pressed)
		t.set_stylebox("disabled", kind, disabled)
		t.set_stylebox("focus", kind, StyleBoxEmpty.new())
		t.set_color("font_color", kind, COLOR_TEXT)
		t.set_color("font_hover_color", kind, Color.WHITE)
		t.set_color("font_pressed_color", kind, COLOR_GOLD)
		t.set_color("font_disabled_color", kind, Color(0.5, 0.5, 0.5))
	t.set_constant("separation", "HBoxContainer", 8)
	t.set_constant("separation", "VBoxContainer", 8)
	_theme = t
	return t


## 带边框的深色底板
static func panel_box(bg: Color, border: Color, radius: int = 4, border_width: int = 1) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = bg
	box.border_color = border
	box.set_border_width_all(border_width)
	box.set_corner_radius_all(radius)
	box.set_content_margin_all(8)
	return box


static func label(text: String, font_size: int = FONT_BODY, color: Color = COLOR_TEXT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# 文字描边：压在地图上也看得清
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	l.add_theme_constant_override("outline_size", 4)
	return l


static func button(text: String, font_size: int = FONT_BODY, min_width: float = 0.0) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", font_size)
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	if min_width > 0.0:
		b.custom_minimum_size = Vector2(min_width, 36.0)
	else:
		b.custom_minimum_size = Vector2(0.0, 36.0)
	# 所有用这里建的按钮点下去都有声（PR9）。静音时 Audio.play 自己会拦住
	b.pressed.connect(func() -> void: Audio.play("click"))
	return b


## 把一个控件钉在父控件的某个角上：anchor 是 0 到 1，offset 是离那个角的像素
static func anchor(control: Control, anchor_x: float, anchor_y: float, offset: Vector2) -> void:
	control.set_anchors_preset(Control.PRESET_TOP_LEFT)
	control.anchor_left = anchor_x
	control.anchor_right = anchor_x
	control.anchor_top = anchor_y
	control.anchor_bottom = anchor_y
	control.offset_left = offset.x
	control.offset_top = offset.y
	control.offset_right = offset.x
	control.offset_bottom = offset.y


## 秒数 -> m:ss
static func clock(seconds: float) -> String:
	var total := int(seconds)
	return "%d:%02d" % [total / 60, total % 60]
```


##### `scripts/units/autocast.gd`（修改，整文件替换，116 行）

```gdscript
extends Node
## 普通单位的自动施法（挂在单位的 Autocast 子节点上，由 unit.gd 在单位生成时自动加）。
## 单位数据的 abilities 里列了哪个技能，它就会自己找目标放：
##   heal       牧师：给射程内血量比例最低的友军回血
##   slow       女巫：减速射程内一个还没被减速的敌人
##   bloodlust  萨满：给射程内一个还没有嗜血的战斗单位加嗜血
## 每 SCAN_INTERVAL 秒找一次目标；法力不够就不放。参数在 data/skills.json 的 autocast 里。

const Fx := preload("res://scripts/fx/fx.gd")

const SCAN_INTERVAL := 0.5

var unit
var _timer: float = SCAN_INTERVAL
var _cooldowns: Dictionary = {}    # 技能 key -> 能再放的游戏时间


func _ready() -> void:
	unit = get_parent()
	# 错开扫描时间，别所有法师同一帧找目标
	_timer = World.rng.randf_range(0.0, SCAN_INTERVAL)


func _physics_process(delta: float) -> void:
	if unit.dead:
		return
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = SCAN_INTERVAL
	for key in unit.stats.abilities:
		var data = DataRegistry.autocast.get(key)
		if data == null:
			continue
		if float(_cooldowns.get(key, 0.0)) > GameClock.now:
			continue
		if unit.mana < float(data.get("mana", 0)):
			continue
		var cast := false
		match key:
			"heal":
				cast = _heal(data)
			"slow":
				cast = _slow(data)
			"bloodlust":
				cast = _bloodlust(data)
		if cast:
			unit.mana -= float(data.get("mana", 0))
			_cooldowns[key] = GameClock.now + float(data.get("cooldown", 1.0))


## 射程内、和本单位同阵营、还活着的单位
func _allies_in_range(range_px: float) -> Array:
	var result: Array = []
	for u in UnitGrid.query(unit.global_position, range_px):
		if u == unit or u.dead or u.player == null or u.player.team != unit.player.team:
			continue
		if u.global_position.distance_to(unit.global_position) <= range_px:
			result.append(u)
	return result


## 射程内的敌人
func _enemies_in_range(range_px: float) -> Array:
	var result: Array = []
	for u in UnitGrid.query(unit.global_position, range_px):
		if u.dead or u.player == null or not World.is_hostile(unit.player, u.player):
			continue
		if u.global_position.distance_to(unit.global_position) <= range_px:
			result.append(u)
	return result


func _heal(data) -> bool:
	var range_px := float(data.get("range_px", 300.0))
	var best = null
	var best_ratio := float(data.get("hp_threshold", 0.85))
	for u in _allies_in_range(range_px):
		var ratio: float = u.hp / u.max_hp()
		if ratio < best_ratio:
			best_ratio = ratio
			best = u
	if best == null:
		return false
	best.heal(float(data.get("amount", 60.0)))
	# 绿色的加号和几点绿光（PR9），只是画面
	Fx.text(best.global_position + Vector2(0.0, -46.0), "+%d" % int(float(data.get("amount", 60.0))), Fx.HEAL)
	Fx.burst(best.global_position, Fx.HEAL, 6, 0.4, 30.0)
	return true


func _slow(data) -> bool:
	var range_px := float(data.get("range_px", 450.0))
	for u in _enemies_in_range(range_px):
		if u.is_slowed():
			continue
		u.apply_slow(float(data.get("slow", 0.5)), float(data.get("duration", 20.0)))
		Fx.burst(u.global_position, Fx.SLOW, 8, 0.45, 36.0)
		return true
	return false


func _bloodlust(data) -> bool:
	var range_px := float(data.get("range_px", 450.0))
	var duration := float(data.get("duration", 20.0))
	for u in _allies_in_range(range_px):
		# 只给会打仗的加：战斗单位、英雄、召唤物。不给工人
		if u.stats.kind == "worker":
			continue
		if u.has_timed_modifier("bloodlust", "attack_cooldown"):
			continue
		u.add_timed_modifier("bloodlust", "attack_cooldown", 0.0, 1.0 / float(data.get("attack_speed", 1.4)), duration)
		u.add_timed_modifier("bloodlust", "move_speed", 0.0, float(data.get("move_speed", 1.25)), duration)
		Fx.burst(u.global_position, Fx.BLOOD, 8, 0.45, 36.0)
		return true
	return false
```


##### `scripts/units/hero.gd`（修改，整文件替换，468 行）

```gdscript
extends "res://scripts/units/unit.gd"
## 英雄：在单位的基础上多了经验、升级、技能、复活。玩家只控制这一个单位。
##
## 升级：附近的友军杀死敌人，英雄就拿到经验（在 world.gd 里发）。经验够了自动升级：
##       血量上限、法力上限、护甲、攻击按成长涨，并得到 1 个技能点。
## 技能：每个英雄 4 个技能，顺序对应 Q W E R。用技能点学，普通技能最多 3 级，
##       大招要 6 级才能学。学会之后按对应的键施放。效果在 scripts/skills/skill_effects.gd。
## 复活：死亡后等一会儿，在己方的祭坛（没有就在主基地）复活。不像普通单位那样消失。

signal xp_gained(amount: float, total: float)
signal skill_cast(index: int)
signal respawned(hero: Node)

const SkillRuntimeScript := preload("res://scripts/skills/skill_runtime.gd")
const SkillEffectsScript := preload("res://scripts/skills/skill_effects.gd")
const Fx := preload("res://scripts/fx/fx.gd")
const BuildingScript := preload("res://scripts/buildings/building.gd")

const FOLLOW_DISTANCE := 200.0      # 召唤物离英雄超过这么远就跟上来
const MIN_RESPAWN_SECONDS := 3.0    # 复活时间最短这么多（天赋减不到比它更短）

var hero_stats: HeroStats
var level: int = 1
var xp: float = 0.0
var skill_points: int = 0
var strength: float = 0.0
var agility: float = 0.0
var intelligence: float = 0.0
var skills: Array = []              # 四个 SkillRuntime，顺序对应 Q W E R
var summons: Array = []             # 自己召唤出来、还活着的单位
var respawn_seconds: float = 0.0    # 这次要等多久
var respawn_bonus_seconds: float = 0.0   # 局外天赋对复活时间的修正（负数 = 更快），main.gd 开局设置

var _respawn_left: float = -1.0
var _channels: Array = []           # 正在引导的技能（暴风雪的几波）
var _summon_timer: float = 0.0
var _spawn_pos := Vector2.ZERO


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
		skills.append(SkillRuntimeScript.new(DataRegistry.get_skill(key)))
	skill_points = int(rules.get("start_skill_points", 1))
	_refresh_bases()
	hp = max_hp()
	mana = max_mana()


func _ready() -> void:
	_spawn_pos = global_position
	super._ready()


## 死了以后不释放，每帧只做三件事：清掉引导中的技能、让召唤物跟着、数复活时间
func _physics_process(delta: float) -> void:
	if dead:
		_channels.clear()
		_tick_summons(delta)
		if _respawn_left > 0.0:
			_respawn_left -= delta
			if _respawn_left <= 0.0:
				_respawn()
		return
	super._physics_process(delta)


func _tick_common(delta: float) -> void:
	super._tick_common(delta)
	for s in skills:
		s.tick(delta)
	_tick_channels()
	_tick_aura(delta)
	_tick_summons(delta)


# ---------------------------------------------------------------------------
# 经验与升级
# ---------------------------------------------------------------------------

## 到第 l 级需要的累计经验（表在 constants.json 的 hero.xp_table）
func xp_for_level(l: int) -> float:
	var table: Array = DataRegistry.const_value("hero.xp_table", [0])
	return float(table[clampi(l - 1, 0, table.size() - 1)])


func max_level() -> int:
	return int(DataRegistry.const_value("hero.max_level", 10))


## 离下一级还差多少经验；已经满级返回 0
func xp_to_next_level() -> float:
	if level >= max_level():
		return 0.0
	return maxf(0.0, xp_for_level(level + 1) - xp)


func gain_xp(amount: float) -> void:
	if dead or amount <= 0.0 or level >= max_level():
		return
	xp += amount
	xp_gained.emit(amount, xp)
	while level < max_level() and xp >= xp_for_level(level + 1):
		_level_up()


func _level_up() -> void:
	var rules: Dictionary = DataRegistry.hero_rules
	level += 1
	skill_points += int(rules.get("points_per_level", 1))
	strength += hero_stats.strength_growth
	agility += hero_stats.agility_growth
	intelligence += hero_stats.intelligence_growth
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
	_refresh_bases()
	hp = maxf(1.0, hp_ratio * max_hp())
	mana = mana_ratio * max_mana()
	overlay.queue_redraw()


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
	return true


# ---------------------------------------------------------------------------
# 施放技能
# ---------------------------------------------------------------------------

## 目标合不合法（只看技能的类型要求）
func _target_ok(data: SkillData, target_pos: Vector2, target) -> bool:
	match data.target:
		"enemy":
			if target == null or not is_instance_valid(target) or target.dead or target is BuildingScript:
				return false
			if target.player == null or not World.is_hostile(player, target.player):
				return false
			return data.range_px <= 0.0 or global_position.distance_to(target.global_position) <= data.range_px
		"ally":
			if target == null or not is_instance_valid(target) or target.dead or target.player != player:
				return false
			return true
		"point":
			return data.range_px <= 0.0 or global_position.distance_to(target_pos) <= data.range_px
		"none":
			return true
		_:
			return false


func can_cast(index: int, target_pos: Vector2 = Vector2.ZERO, target = null) -> bool:
	if dead or index < 0 or index >= skills.size():
		return false
	var s: SkillRuntimeScript = skills[index]
	if not s.is_ready() or mana < s.mana_cost():
		return false
	return _target_ok(s.data, target_pos, target)


## 不能放的原因，给界面显示用
func cannot_cast_reason(index: int) -> String:
	if index < 0 or index >= skills.size():
		return "没有这个技能"
	var s: SkillRuntimeScript = skills[index]
	if not s.is_learned():
		return "还没学"
	if s.cooldown_left > 0.0:
		return "冷却中 %.0f 秒" % s.cooldown_left
	if mana < s.mana_cost():
		return "法力不够"
	if s.data.target == "passive":
		return "被动技能"
	return ""


## 施放。target_pos 是地面点，target 是选中的单位或建筑。成功返回 true（法力已扣，冷却已开始）
func cast_skill(index: int, target_pos: Vector2 = Vector2.ZERO, target = null) -> bool:
	if not can_cast(index, target_pos, target):
		return false
	var s: SkillRuntimeScript = skills[index]
	mana -= s.mana_cost()
	s.start_cooldown()
	SkillEffectsScript.apply(self, s.data, s.level, target_pos, target)
	skill_cast.emit(index)
	return true


## 冷却还剩几秒
func cooldown_left(index: int) -> float:
	return skills[index].cooldown_left if index >= 0 and index < skills.size() else 0.0


## 开始引导一个技能：每 wave_interval 秒在 center 放一波，共 waves 波。
## 英雄死了引导就中断（见 _physics_process）
func start_channel(data: SkillData, skill_level_value: int, center: Vector2) -> void:
	var p := data.params(skill_level_value)
	_channels.append({
		"data": data,
		"level": skill_level_value,
		"center": center,
		"left": int(p.get("waves", 1)),
		"next": GameClock.now,
	})


func channel_count() -> int:
	return _channels.size()


func _tick_channels() -> void:
	var now := GameClock.now
	for i in range(_channels.size() - 1, -1, -1):
		var c: Dictionary = _channels[i]
		if now < float(c["next"]):
			continue
		var data: SkillData = c["data"]
		SkillEffectsScript.blizzard_wave(self, data, int(c["level"]), c["center"])
		c["left"] = int(c["left"]) - 1
		var p := data.params(int(c["level"]))
		c["next"] = now + float(p.get("wave_interval", 0.25))
		if int(c["left"]) <= 0:
			_channels.remove_at(i)


# ---------------------------------------------------------------------------
# 被动技能
# ---------------------------------------------------------------------------

## 辉煌光环：周围的友军（包括英雄自己）回魔。每帧结算
func _tick_aura(delta: float) -> void:
	var index := _skill_index("brilliance_aura")
	if index < 0 or skills[index].level == 0:
		return
	var data: SkillData = skills[index].data
	var rate := float(skills[index].params().get("mana_regen", 0.0))
	for u in UnitGrid.query(global_position, data.radius_px):
		if u.dead or u.player == null or u.player.team != player.team:
			continue
		if u.global_position.distance_to(global_position) > data.radius_px:
			continue
		if u.max_mana() > 0.0 and u.mana < u.max_mana():
			u.mana = minf(u.max_mana(), u.mana + rate * delta)


## 重击：普通攻击命中时有一定几率额外伤害并眩晕。覆盖了单位的攻击流程
func _perform_attack() -> void:
	super._perform_attack()
	var index := _skill_index("bash")
	if index < 0 or skills[index].level == 0:
		return
	var target = attack_target
	if not _target_valid(target) or target is BuildingScript:
		return
	var p: Dictionary = skills[index].params()
	if World.rng.randf() >= float(p.get("chance", 0.0)):
		return
	target.take_damage(float(p.get("damage", 0.0)), self, "spell", true)
	if is_instance_valid(target) and not target.dead:
		target.apply_stun(float(p.get("stun", 1.0)))


## 召唤物离得太远就叫回来。每 0.5 秒看一次
func _tick_summons(delta: float) -> void:
	_summon_timer -= delta
	if _summon_timer > 0.0:
		return
	_summon_timer = 0.5
	for i in range(summons.size() - 1, -1, -1):
		var s = summons[i]
		if not is_instance_valid(s) or s.dead:
			summons.remove_at(i)
			continue
		if s.is_attacking() or dead:
			continue
		if s.global_position.distance_to(global_position) > FOLLOW_DISTANCE:
			s.issue_move(global_position + Vector2.from_angle(TAU * float(i % 3) / 3.0) * 60.0)


# ---------------------------------------------------------------------------
# 死亡与复活
# ---------------------------------------------------------------------------

## 英雄死亡：不像普通单位那样留尸体然后释放，而是藏起来等复活
func die(killer) -> void:
	if dead:
		return
	_channels.clear()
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
	if s.cooldown_left > 0.0:
		return "%s Lv%d 冷却 %.0fs" % [s.data.name_cn, s.level, s.cooldown_left]
	return "%s Lv%d" % [s.data.name_cn, s.level]
```


##### `scripts/units/unit.gd`（修改，整文件替换，901 行）

```gdscript
extends CharacterBody2D
## 单位基类：移动、寻路跟随、局部避让、指令状态机、战斗。
## 工人（worker.gd）和英雄（hero.gd，PR5）继承本类。
## 场景是 scenes/units/unit.tscn。生成单位用 World.spawn_unit()，不要直接 instantiate。
##
## 移动分四层：
##   1. PathGrid 用 A* 算出绕开静态障碍的路径（只看建筑、树、岩石，不看别的单位）
##   2. _steer() 做单位之间的分离和"迎面错车靠右"
##   3. 物理碰撞兜底，单位之间不会重叠
##   4. 卡住处理：1 秒内几乎没动算卡住 -> 重算路径 + 随机侧移 + 短暂穿过别的单位；
##      离目的地很近只是被人挡着，算作到达；拖太久先等一会儿再重试，实在不行才放弃
##
## 战斗规则（照 War3）：
##   待命      自动攻击索敌范围（acquire_range）内的敌人，追出去超过 leash 就放弃并回到站岗点
##   移动      不主动攻击，途中不理敌人
##   攻击移动  沿途看到敌人就打，打完继续走向目的地
##   攻击目标  一直追到目标死或自己死，没有距离限制
##   驻守      原地不动，只打射程内的敌人
##   工人      不自动索敌

signal died(unit: Node)

enum State { IDLE, MOVE, ATTACK_MOVE, ATTACK, RETURN, HOLD, DEAD }

## 攻击距离不超过这个值的算近战，直接结算伤害；超过的发射弹道
const MELEE_RANGE_MAX := 100.0
## 卡住判定：1 秒内位移不到 STUCK_MOVE_PX 就算没进展。
## 每 PROBE_WINDOW 秒采样一次，保留最近 PROBE_SAMPLES 个采样点
const PROBE_WINDOW := 0.5
const PROBE_SAMPLES := 3
const STUCK_MOVE_PX := 12.0
## 离目的地这么近、又被挡住时，算作到达（工人采集不走这条规则，它们必须走到点）。
## 不要调大：调大了群体移动时会有一半人停在离目标很远的地方
const RELAXED_ARRIVE_PX := 28.0
## 被人群挡住时不会立刻放弃：先等 RETRY_DELAY 秒再试，最多重试 MAX_RETRIES 次
const MAX_RETRIES := 4
const RETRY_DELAY := 1.0

const ProjectileScript := preload("res://scripts/units/projectile.gd")
## 野怪（kind = creep）待命时每秒回最大血量的多少
const CREEP_REGEN_PER_SECOND := 0.02
const AutocastScript := preload("res://scripts/units/autocast.gd")

@onready var body_sprite: Sprite2D = $Body
@onready var collision: CollisionShape2D = $CollisionShape2D
@onready var overlay: Node2D = $Overlay

var stats: UnitStats
var player: PlayerState
var modifiers: StatSet             # 运行时属性：升级、buff、减速都加在这上面
var state: int = State.IDLE
var hp: float = 1.0
var mana: float = 0.0
var dead: bool = false
var is_selected: bool = false      # 只有玩家英雄会选中

var move_path := PackedVector2Array()
var move_dest := Vector2.ZERO      # 当前移动命令的最终目的地（攻击移动途中打完人要回到这里）
var path_goal := Vector2.ZERO      # 当前这条路径的终点：赶路时 = move_dest，追击时 = 目标的位置
var guard_pos := Vector2.ZERO      # 站岗点：自动索敌追出去超过 leash 就回到这里
var attack_target: Node = null     # 正在攻击的单位或建筑
var provoked: bool = false         # 野怪被玩家"点名"了（进攻信号点在营地上）：此后和谁都打（PR7）

# 规则常量，setup() 时从 data/constants.json 读一次，避免热路径里查字典
var acquire_range: float = 240.0
var guard_leash: float = 320.0
var acquire_interval: float = 0.3
var repath_interval: float = 0.8
var chase_repath_interval: float = 0.4
var give_up_seconds: float = 3.0
var separation_radius: float = 44.0
var separation_weight: float = 1.2
var projectile_speed: float = 600.0
var corpse_seconds: float = 0.6

var _repath_timer: float = 0.0
var _stuck_time: float = 0.0        # 连续"没进展"的秒数
var _probe_history: Array[Vector2] = []   # 最近几次卡住采样的位置
var _probe_timer: float = 0.0
var _jitter_dir := Vector2.ZERO
var _jitter_time: float = 0.0
var _pass_through_time: float = 0.0  # > 0 期间不和其他单位碰撞
var _passing_through: bool = false
var _relax_arrive: bool = true      # 这次的移动是否允许"接近就算到"
var _retries: int = 0               # 这次移动已经重试了几次
var _wait_timer: float = 0.0        # > 0 表示正在"等一会儿再重试"
var _tick_count: int = 0            # 单位自己的物理帧计数
var _overlay_phase: int = 0         # 低频检查的错峰相位（0~5）

# 战斗
var _cooldown_left: float = 0.0     # 距离下一次能攻击还有几秒
var _acquire_timer: float = 0.0     # 距离下一次自动索敌还有几秒
var _auto_acquired: bool = false    # 当前目标是不是自动索敌得来的（是的话受追击距离限制）
var _stun_until: float = -1.0       # 眩晕到什么时候（游戏时间）
var _slow_until: float = -1.0       # 减速到什么时候
var _slow_value: float = 1.0        # 当前减速的倍率
var _slow_mult: float = 1.0
var _attack_flash_time: float = 0.0
var _walk_phase: float = 0.0         # 走路晃动的相位
var _base_modulate := Color.WHITE    # 贴图的本色（数据里的 tint），攻击闪白之后要恢复成它
# 限时效果（PR5）：到点自动消失的属性加成、召唤物的存活时间
var _timed_modifiers: Array = []    # 每项 {"source": 来源, "stat": 属性, "until": 到期时间}
var timed_life_until: float = -1.0  # > 0 表示活到这个游戏时间为止（召唤物用）


# ---------------------------------------------------------------------------
# 生命周期
# ---------------------------------------------------------------------------

## 生成之后、加入场景树之前调用
func setup(stats_key: String, owner_player: PlayerState) -> void:
	stats = DataRegistry.get_unit(stats_key)
	player = owner_player
	modifiers = StatSet.new({
		"max_hp": float(stats.hp),
		"move_speed": stats.move_speed_px,
		"armor": stats.armor,
		"attack_damage": (stats.damage_min + stats.damage_max) * 0.5,
		"attack_cooldown": stats.attack_cooldown,
		"max_mana": float(stats.mana),
		"mana_regen": stats.mana_regen,
	})
	hp = float(stats.hp)
	mana = float(stats.mana)
	var unit_cfg: Dictionary = DataRegistry.constants.get("unit", {})
	acquire_range = float(unit_cfg.get("acquire_range_px", 240.0))
	guard_leash = float(unit_cfg.get("guard_leash_px", 320.0))
	acquire_interval = float(unit_cfg.get("acquire_interval", 0.3))
	repath_interval = float(unit_cfg.get("repath_interval", 0.8))
	chase_repath_interval = float(unit_cfg.get("chase_repath_interval", 0.4))
	give_up_seconds = float(unit_cfg.get("give_up_seconds", 3.0))
	separation_radius = float(unit_cfg.get("separation_radius", 44.0))
	separation_weight = float(unit_cfg.get("separation_weight", 1.2))
	projectile_speed = float(unit_cfg.get("projectile_speed_px", 600.0))
	corpse_seconds = float(unit_cfg.get("corpse_seconds", 0.6))
	_overlay_phase = World.rng.randi_range(0, 5)


func _ready() -> void:
	guard_pos = global_position
	move_dest = global_position
	_probe_history = [global_position]
	_acquire_timer = World.rng.randf_range(0.0, acquire_interval)
	# 碰撞形状每个单位一份（场景里的形状资源是共享的，不能直接改半径）
	var shape := CircleShape2D.new()
	shape.radius = stats.radius
	collision.shape = shape
	_apply_sprite()
	apply_upgrades()
	# 数据的 abilities 里列了自动施法的技能（牧师治疗、女巫减速、萨满嗜血），挂一个自动施法组件
	if not stats.abilities.is_empty():
		var autocast: Node = AutocastScript.new()
		autocast.name = "Autocast"
		add_child(autocast)
	World.register_unit(self)


func _physics_process(delta: float) -> void:
	if dead:
		return
	_tick_count += 1
	_tick_common(delta)
	if GameClock.now < _stun_until:
		velocity = Vector2.ZERO
		return
	_tick_state(delta)
	# 血条不用每帧重画，按单位错开，每 6 个物理帧轮到一次。
	# 用单位自己的帧计数而不是全局帧号：这样测试结果不随"之前跑过多少帧"变化，可以复现
	if _tick_count % 6 == _overlay_phase:
		overlay.queue_redraw()


## 每帧都要做的计时和回复
func _tick_common(delta: float) -> void:
	_repath_timer -= delta
	if _jitter_time > 0.0:
		_jitter_time -= delta
	if _cooldown_left > 0.0:
		_cooldown_left -= delta
	if _acquire_timer > 0.0:
		_acquire_timer -= delta
	if _attack_flash_time > 0.0:
		_attack_flash_time -= delta
		if _attack_flash_time <= 0.0:
			body_sprite.modulate = _base_modulate
			body_sprite.position.x = 0.0
	# 走路时上下轻晃（PR9 的程序动效，没有走路动画就用这个顶一下）
	if velocity.length_squared() > 1.0:
		_walk_phase += delta * 14.0
		body_sprite.position.y = -absf(sin(_walk_phase)) * 3.0
	else:
		_walk_phase = 0.0
		body_sprite.position.y = 0.0
	_slow_mult = _slow_value if GameClock.now < _slow_until else 1.0
	if max_mana() > 0.0 and mana < max_mana():
		mana = minf(max_mana(), mana + modifiers.get_value("mana_regen") * delta)
	_tick_timed_effects()


## 按状态推进。工人覆盖了它来接管行为；英雄（PR5）在 super 之前处理技能
func _tick_state(delta: float) -> void:
	match state:
		State.MOVE, State.RETURN:
			if _follow_path(delta):
				_finish_move()
		State.ATTACK_MOVE:
			_tick_attack_move(delta)
		State.ATTACK:
			_tick_attack(delta)
		State.HOLD:
			_tick_hold(delta)
		State.IDLE:
			_tick_idle(delta)


func _tick_attack_move(delta: float) -> void:
	if _target_valid(attack_target):
		_engage(delta, true)
		return
	if attack_target != null:
		attack_target = null
		# 目标死了：重新寻路，回到攻击移动的原目的地上
		_after_target_lost()
		return
	if _acquire_timer <= 0.0 and stats.can_fight:
		_acquire_timer = acquire_interval
		if _try_acquire(acquire_range):
			return
	if _follow_path(delta):
		_finish_move()


func _tick_attack(delta: float) -> void:
	if not _target_valid(attack_target):
		attack_target = null
		_after_target_lost()
		return
	# 自动索敌来的目标：追出站岗点太远就放弃，回去
	if _auto_acquired and _beyond_leash():
		attack_target = null
		_after_target_lost()
		return
	_engage(delta, true)


func _tick_hold(delta: float) -> void:
	velocity = Vector2.ZERO
	if _target_valid(attack_target):
		# 驻守不追：目标走出射程就放弃
		_engage(delta, false)
	elif stats.can_fight and _acquire_timer <= 0.0:
		_acquire_timer = acquire_interval
		_try_acquire(_attack_range() + 12.0)


func _tick_idle(delta: float) -> void:
	velocity = Vector2.ZERO
	if _target_valid(attack_target):
		if not _beyond_leash():
			_engage(delta, true)
			return
		attack_target = null
		_after_target_lost()
		return
	# 野怪待命时回血：被打掉一半血后又没人打了，过一会儿就回满
	if stats.kind == "creep" and hp < max_hp():
		hp = minf(max_hp(), hp + max_hp() * CREEP_REGEN_PER_SECOND * delta)
		overlay.queue_redraw()
	if stats.can_fight and _acquire_timer <= 0.0:
		_acquire_timer = acquire_interval
		if _try_acquire(acquire_range):
			return
	# 和别的单位叠在一起时自己让开（每 6 帧查一次）
	if _tick_count % 6 == _overlay_phase:
		_separate_if_overlapping()


# ---------------------------------------------------------------------------
# 指令
# ---------------------------------------------------------------------------

## 移动到某点，途中不理敌人
func issue_move(dest: Vector2) -> void:
	state = State.MOVE
	_retries = 0
	_drop_target()
	_path_to(dest)


## 攻击移动：沿途遇到敌人就打，打完继续走
func issue_attack_move(dest: Vector2) -> void:
	state = State.ATTACK_MOVE
	_retries = 0
	_drop_target()
	_path_to(dest)


## 攻击某个单位或建筑，一直追到它死（没有距离限制）
func issue_attack(target: Node) -> void:
	if not _target_valid(target):
		return
	_clear_path()
	_drop_target()
	state = State.ATTACK
	_begin_attack(target, false)


## 停下：原地待命，这里成为新的站岗点
func stop() -> void:
	_drop_target()
	_clear_path()
	_set_idle()


## 驻守：原地不动，只打射程内的敌人
func hold_position() -> void:
	_drop_target()
	_clear_path()
	state = State.HOLD
	guard_pos = global_position


func _begin_attack(target: Node, auto_acquired: bool) -> void:
	attack_target = target
	_auto_acquired = auto_acquired
	# 驻守、攻击移动保持原来的状态（否则驻守的单位会变成追击）；
	# 待命时自动索敌到的目标进入攻击状态，受追击距离限制
	if state != State.HOLD and state != State.ATTACK_MOVE:
		state = State.ATTACK
	move_path = PackedVector2Array()
	_repath_timer = 0.0
	_stuck_time = 0.0


func _drop_target() -> void:
	attack_target = null
	_auto_acquired = false


## 这次移动结束了（到达或放弃）：清掉路径，原地待命
func _finish_move() -> void:
	_clear_path()
	_set_idle()


func _set_idle() -> void:
	state = State.IDLE
	velocity = Vector2.ZERO
	_set_passing_through(false)
	guard_pos = global_position


func _clear_path() -> void:
	move_path = PackedVector2Array()
	_stuck_time = 0.0


## relax_arrive = false 时必须走到点（工人采矿、送资源用）
func _path_to(dest: Vector2, relax_arrive: bool = true) -> void:
	move_dest = dest
	path_goal = dest
	move_path = PathGrid.find_path(global_position, dest)
	_repath_timer = repath_interval
	_stuck_time = 0.0
	_probe_history = [global_position]
	_probe_timer = PROBE_WINDOW
	_relax_arrive = relax_arrive


# ---------------------------------------------------------------------------
# 移动
# ---------------------------------------------------------------------------

## 按当前的 path_goal 重新算一条路（卡住重试、定期重算都用它）
func _repath() -> void:
	move_path = PathGrid.find_path(global_position, path_goal)
	_repath_timer = repath_interval
	_stuck_time = 0.0
	_probe_history = [global_position]
	_probe_timer = PROBE_WINDOW


## 沿路径走一帧。返回 true = 已到达（或放弃），调用方据此切回待命
func _follow_path(delta: float) -> bool:
	# 站在障碍格里（比如建筑刚好建在身上）：先直走到最近的空闲格
	if _escape_if_buried():
		return false
	# 重试前的等待期：先停一下，让挡路的人散开，时间一到重新寻路
	if _wait_timer > 0.0:
		_wait_timer -= delta
		velocity = Vector2.ZERO
		if _wait_timer <= 0.0:
			_repath()
		return false
	if move_path.is_empty():
		velocity = Vector2.ZERO
		return true
	# 路上定期重算，适应新出现的建筑
	if _repath_timer <= 0.0 and move_path.size() > 1:
		var fresh := PathGrid.find_path(global_position, path_goal)
		if not fresh.is_empty():
			move_path = fresh
		_repath_timer = repath_interval
	var wp := move_path[0]
	while move_path.size() > 1 and global_position.distance_to(wp) < 10.0:
		move_path.remove_at(0)
		wp = move_path[0]
	if move_path.size() == 1 and global_position.distance_to(wp) < 8.0:
		_clear_path()
		velocity = Vector2.ZERO
		return true
	var dir := (wp - global_position).normalized()
	dir = _steer(dir)
	velocity = dir * modifiers.get_value("move_speed") * _speed_mult()
	if _pass_through_time > 0.0:
		_pass_through_time -= delta
	_set_passing_through(_pass_through_time > 0.0)
	move_and_slide()
	_update_facing()
	return _check_stuck(delta, dir)


## 卡住判定：每 PROBE_WINDOW 秒采样一次位置，和两个采样点之前（即 1 秒前）比。
## 只和半秒前比会被"原地来回摆动"骗过：每半秒都动了，净位移却是 0。
## 没进展就重算路径、侧移、短暂穿过别的单位。
## 返回 true = 这次移动可以结束了（接近目的地算到达，或者拖太久放弃）
func _check_stuck(delta: float, dir: Vector2) -> bool:
	_probe_timer -= delta
	if _probe_timer > 0.0:
		return false
	_probe_timer = PROBE_WINDOW
	_probe_history.append(global_position)
	if _probe_history.size() <= PROBE_SAMPLES:
		return false
	_probe_history.remove_at(0)
	if _probe_history[0].distance_to(global_position) >= STUCK_MOVE_PX:
		_stuck_time = 0.0
		return false
	_stuck_time += PROBE_WINDOW
	# 已经到目的地附近，只是挤不进去：算到了
	if _relax_arrive and global_position.distance_to(path_goal) < RELAXED_ARRIVE_PX:
		return true
	_repath_timer = 0.0
	if _jitter_time <= 0.0:
		var side := 1.0 if World.rng.randf() < 0.5 else -1.0
		_jitter_dir = dir.rotated(World.rng.randf_range(0.9, 2.0) * side)
		_jitter_time = 0.45
		_pass_through_time = 0.3
	if _stuck_time < give_up_seconds:
		return false
	# 拖太久了。先别放弃：原地等一会儿，让挡路的人先散开，再重试
	_stuck_time = 0.0
	_retries += 1
	if _retries > MAX_RETRIES:
		return true
	_wait_timer = RETRY_DELAY
	return false


## 单位之间的分离力 + 迎面错车靠右。返回调整后的方向（单位向量）
func _steer(dir: Vector2) -> Vector2:
	var sep := Vector2.ZERO
	var pos := global_position
	for u in UnitGrid.query(pos, separation_radius):
		if u == self or u.dead:
			continue
		# u 来自无类型数组，下面的局部变量要显式标类型
		var off: Vector2 = pos - u.global_position
		var dist: float = off.length()
		if dist < 0.01:
			# 完全重叠时按自己的固定方向分开，避免两边随机到同一边
			sep += _unique_dir() * 1.0
			continue
		if dist >= separation_radius:
			continue
		sep += off / dist * (1.0 - dist / separation_radius)
		# 对方朝我走来：双方都往自己的右手边偏，自然错开
		if dist < 40.0 and u.velocity.length() > 5.0 and dir.dot(u.velocity) < 0.0:
			sep += dir.rotated(-PI * 0.5) * 0.6
	var out := dir + sep * separation_weight
	if _jitter_time > 0.0:
		out += _jitter_dir * 1.5
	return out.normalized() if out.length_squared() > 0.0001 else dir


## 每个单位一个固定方向（0~360 度），完全重叠时用它分开
func _unique_dir() -> Vector2:
	return Vector2.RIGHT.rotated(TAU * float(get_instance_id() % 360) / 360.0)


## 待命时的位置微调（每 6 帧一次）：
##   1. 和别人叠在一起 -> 挪开
##   2. 有人朝我走来 -> 侧身让路（往对方前进方向的左侧，因为对方自己会往右手边偏）
##   3. 都没有，但偏离了站岗点 -> 走回去。
## 没有第 3 步的话，到达目标的单位会被路过的队友一点点推出 50~100 像素。
func _separate_if_overlapping() -> void:
	var push := Vector2.ZERO
	for u in UnitGrid.query(global_position, stats.radius * 3.0):
		if u == self or u.dead:
			continue
		var off: Vector2 = global_position - u.global_position
		var dist: float = off.length()
		var min_dist: float = stats.radius + u.stats.radius
		if dist < 0.01:
			push += _unique_dir() * min_dist
		elif dist < min_dist:
			push += off / dist * (min_dist - dist)
		elif dist < min_dist * 1.6 and u.is_moving() and u.velocity.length() > 5.0 and u.velocity.dot(off) > 0.0:
			push += u.velocity.rotated(PI * 0.5).normalized() * (min_dist * 1.6 - dist) * 0.6
	if push.length_squared() > 1.0:
		velocity = push.normalized() * modifiers.get_value("move_speed") * 0.35
	elif global_position.distance_to(guard_pos) > 6.0:
		var back := guard_pos - global_position
		velocity = back.normalized() * modifiers.get_value("move_speed") * minf(0.5, back.length() / 24.0)
	else:
		return
	move_and_slide()
	velocity = Vector2.ZERO


## 穿过其他单位期间关闭"单位"这一层的碰撞
func _set_passing_through(active: bool) -> void:
	if active == _passing_through:
		return
	_passing_through = active
	# 第 2 层是单位
	set_collision_mask_value(2, not active)


## 当前所在格是障碍时走向最近空闲格。返回 true = 正在脱困
func _escape_if_buried() -> bool:
	var cell := PathGrid.to_cell(global_position)
	if not PathGrid.is_solid(cell):
		return false
	var target := PathGrid.cell_center(PathGrid.nearest_free_cell(cell))
	velocity = (target - global_position).normalized() * modifiers.get_value("move_speed")
	move_and_slide()
	return true


func _update_facing() -> void:
	if absf(velocity.x) > 5.0:
		body_sprite.flip_h = velocity.x < 0.0


func _face_point(target: Vector2) -> void:
	if absf(target.x - global_position.x) > 4.0:
		body_sprite.flip_h = target.x < global_position.x


# ---------------------------------------------------------------------------
# 战斗
# ---------------------------------------------------------------------------

## 自动索敌的目标是否已经超出追击范围：自己跑得太远，或者目标离站岗点太远
func _beyond_leash() -> bool:
	if not _auto_acquired:
		return false
	if global_position.distance_to(guard_pos) > guard_leash:
		return true
	return _target_valid(attack_target) and attack_target.hit_point(guard_pos).distance_to(guard_pos) > guard_leash


## 目标是否还能打：活着、存在、和自己是敌对关系。
## 参数故意不标类型：建筑被拆后节点就释放了，攻击者手里的引用还在。
## 标成 Node 的话，把一个已释放的对象传进来引擎会直接报错，连函数体都进不去
func _target_valid(target) -> bool:
	return target != null and is_instance_valid(target) and not target.dead \
		and (target.player == null or World.is_hostile(player, target.player))


## 找 radius 内最近的敌人（单位优先，其次建筑）并开始攻击。返回是否找到了
func _try_acquire(radius: float) -> bool:
	var target = _nearest_auto_target(radius)
	if target == null:
		return false
	_begin_attack(target, state != State.ATTACK_MOVE)
	return true


## 自动索敌的目标：radius 里最近的、可以主动打的敌人单位；没有的话找敌人建筑
func _nearest_auto_target(radius: float):
	var best = null
	var best_dist := radius
	for u in UnitGrid.query(global_position, radius + 16.0):
		if u.dead or u.player == null or not World.is_hostile(player, u.player):
			continue
		if not _may_auto_acquire(u):
			continue
		var d: float = u.global_position.distance_to(global_position)
		if d < best_dist:
			best_dist = d
			best = u
	return best if best != null else World.nearest_hostile_building(global_position, radius, player)


## 自动索敌时要不要主动打这个单位。营地是留给英雄清的，所以野怪和 AI 的部队互不主动找对方：
## 野怪只主动打英雄和召唤物，英雄和召唤物之外的单位不主动打野怪。
## 两头都限制，路过的部队才不会和营地守卫缠在一起把营地清掉。被打会还手（见 take_damage），
## 玩家把进攻信号点在营地上时守卫会被"点名"（provoked），之后谁都可以打
func _may_auto_acquire(target) -> bool:
	# 不是单位（比如防御塔）的，不归这条规则管
	if target == null or target.get("stats") == null or not (target.stats is UnitStats):
		return true
	if provoked or target.get("provoked") == true:
		return true
	var mine_is_creep: bool = player != null and player.team == World.TEAM_NEUTRAL
	var theirs_is_creep: bool = target.player != null and target.player.team == World.TEAM_NEUTRAL
	if not mine_is_creep and not theirs_is_creep:
		return true
	var kind: String = target.stats.kind if mine_is_creep else stats.kind
	return kind == "hero" or kind == "summon"


## 朝目标打一帧。allow_chase = false 时原地打（驻守），够不着就放弃目标
func _engage(delta: float, allow_chase: bool) -> void:
	var reach := _attack_range()
	if global_position.distance_to(attack_target.hit_point(global_position)) <= reach:
		velocity = Vector2.ZERO
		move_path = PackedVector2Array()
		_face_point(attack_target.hit_point(global_position))
		if _cooldown_left <= 0.0:
			_perform_attack()
		return
	if not allow_chase:
		attack_target = null
		return
	# 追击：目标会动，所以比赶路时更频繁地重算路径
	if _repath_timer <= 0.0 or move_path.is_empty():
		path_goal = attack_target.hit_point(global_position)
		move_path = PathGrid.find_path(global_position, path_goal)
		_repath_timer = chase_repath_interval
		_relax_arrive = false
	if _follow_path(delta):
		# 追丢了（走完路径还够不着，或者放弃）：下一帧重新算
		move_path = PackedVector2Array()
		_repath_timer = 0.0


## 目标没了（死了 / 太远）：按之前的状态决定下一步
func _after_target_lost() -> void:
	var was_auto := _auto_acquired
	_drop_target()
	if state == State.ATTACK_MOVE:
		# 接着走向原目的地
		_path_to(move_dest)
	elif state == State.HOLD:
		# 驻守的留在原地
		velocity = Vector2.ZERO
	elif was_auto and global_position.distance_to(guard_pos) > 24.0:
		# 自动索敌时追出去过：回站岗点
		state = State.RETURN
		_path_to(guard_pos)
	else:
		_set_idle()


func _attack_range() -> float:
	return stats.attack_range_px


## 这一击的伤害：在最小值和最大值之间随机，再加上升级等加成
func attack_damage_roll() -> float:
	var base_avg := (stats.damage_min + stats.damage_max) * 0.5
	var bonus := modifiers.get_value("attack_damage") - base_avg
	return World.rng.randf_range(stats.damage_min, stats.damage_max) + bonus


func _perform_attack() -> void:
	_cooldown_left = modifiers.get_value("attack_cooldown")
	var dmg := attack_damage_roll()
	var target := attack_target
	# 出手时闪一下白、朝目标顿一下，表示在攻击
	body_sprite.modulate = Color(_base_modulate.r * 1.6, _base_modulate.g * 1.6, _base_modulate.b * 1.6)
	_attack_flash_time = 0.12
	if target != null and is_instance_valid(target):
		body_sprite.position.x = signf(target.hit_point(global_position).x - global_position.x) * 6.0
	if stats.attack_range_px > MELEE_RANGE_MAX:
		var p: ProjectileScript = ProjectileScript.new()
		p.setup(global_position + Vector2(0, -14), target, dmg, stats.attack_type, self, projectile_speed)
		World.add_effect(p)
	elif target != null and is_instance_valid(target):
		target.take_damage(dmg, self, stats.attack_type)


## 受到伤害。amount 是对方掷出来的基础伤害，这里再乘克制倍率和护甲减免。
## ignore_armor = true 时不算护甲值（法术伤害：只吃"法术对护甲类型"的克制倍率）
func take_damage(amount: float, source: Node, attack_type: String = "normal", ignore_armor: bool = false) -> void:
	if dead:
		return
	var dealt := DamageTable.compute(amount, attack_type, 0.0 if ignore_armor else get_armor(), stats.armor_type)
	hp -= dealt
	World.unit_damaged.emit(self, dealt, source)
	overlay.queue_redraw()
	if hp <= 0.0:
		die(source)
		return
	# 平时不主动打对方的两方（野怪对 AI 的部队），被打了也要还手。
	# 正在赶路的单位例外：和原来一样，走路时不理会攻击
	if stats.can_fight and state != State.MOVE and is_instance_valid(source) \
			and source.get("stats") != null and _target_valid(source) and not _may_auto_acquire(source):
		_begin_attack(source, stats.kind == "creep")


func heal(amount: float) -> void:
	if dead:
		return
	hp = minf(max_hp(), hp + amount)


func die(killer: Node) -> void:
	if dead:
		return
	_mark_dead(killer)
	_play_death()


## 死亡的公共部分：标记、清状态、注销、发信号。普通单位和英雄都用，
## 区别只在之后：普通单位留一具尸体然后释放，英雄等一会儿复活
func _mark_dead(killer: Node) -> void:
	dead = true
	state = State.DEAD
	_drop_target()
	move_path = PackedVector2Array()
	velocity = Vector2.ZERO
	_set_passing_through(false)
	collision.set_deferred("disabled", true)
	_on_death()
	World.unregister_unit(self)
	died.emit(self)
	World.unit_died.emit(self, killer)


## 尸体留一小会儿再淡出，然后释放节点（PR9 换成死亡动画）
func _play_death() -> void:
	set_physics_process(false)
	overlay.visible = false
	body_sprite.modulate = Color(0.7, 0.45, 0.45, 0.85) * _base_modulate
	var tween := create_tween()
	tween.tween_interval(corpse_seconds)
	tween.tween_property(body_sprite, "modulate:a", 0.0, 0.4)
	tween.tween_callback(queue_free)


## 死亡时的钩子，子类覆盖（工人用它把自己从工地名单里去掉）
func _on_death() -> void:
	pass


# ---------------------------------------------------------------------------
# 限时效果（PR5）：嗜血、天神下凡这类到点消失的加成；召唤物的存活时间
# ---------------------------------------------------------------------------

## 加一个到点自动消失的属性修正。同一个来源、同一个属性再次施加 = 刷新时间（不叠加）
func add_timed_modifier(source: String, stat: String, flat: float, mult: float, seconds: float) -> void:
	modifiers.add_modifier(source, stat, flat, mult)
	for m in _timed_modifiers:
		if m["source"] == source and m["stat"] == stat:
			m["until"] = GameClock.now + seconds
			return
	_timed_modifiers.append({"source": source, "stat": stat, "until": GameClock.now + seconds})


## 是不是正被某个来源的限时加成影响着
func has_timed_modifier(source: String, stat: String) -> bool:
	return modifiers.has_modifier(source, stat) and _find_timed(source, stat) != null


func _find_timed(source: String, stat: String):
	for m in _timed_modifiers:
		if m["source"] == source and m["stat"] == stat:
			return m
	return null


## 到期的限时加成撤掉；召唤物到点消失
func _tick_timed_effects() -> void:
	var now := GameClock.now
	for i in range(_timed_modifiers.size() - 1, -1, -1):
		var m: Dictionary = _timed_modifiers[i]
		if now >= float(m["until"]):
			modifiers.remove_modifier(m["source"], m["stat"])
			_timed_modifiers.remove_at(i)
	# 加成到期后血量上限可能降了（天神下凡结束），当前血量不能超过上限
	hp = minf(hp, max_hp())
	if hp <= 0.0:
		die(null)
	if timed_life_until > 0.0 and now >= timed_life_until:
		timed_life_until = -1.0
		die(null)


## 召唤物：活 seconds 秒
func apply_timed_life(seconds: float) -> void:
	timed_life_until = GameClock.now + seconds


## 瞬间移动到 pos（群体传送用）。走路的进度全部作废，到了之后重新站岗
func teleport_to(pos: Vector2) -> void:
	move_path = PackedVector2Array()
	move_dest = pos
	path_goal = pos
	guard_pos = pos
	_stuck_time = 0.0
	_wait_timer = 0.0
	_retries = 0
	_probe_history = [pos]
	velocity = Vector2.ZERO
	global_position = pos


func is_slowed() -> bool:
	return GameClock.now < _slow_until


func max_mana() -> float:
	return modifiers.get_value("max_mana")


## 眩晕 duration 秒：不能移动、不能攻击。命令和路径都保留，醒过来接着执行
func apply_stun(duration: float) -> void:
	_stun_until = maxf(_stun_until, GameClock.now + duration)
	velocity = Vector2.ZERO


## 减速：持续期间移速乘 mult（0.5 = 减半）。多次施加取最慢的，时间取最长的
func apply_slow(mult: float, duration: float) -> void:
	_slow_value = minf(_slow_value, mult) if GameClock.now < _slow_until else mult
	_slow_until = maxf(_slow_until, GameClock.now + duration)


func _speed_mult() -> float:
	return _slow_mult


func get_armor() -> float:
	return modifiers.get_value("armor")


## 别人打我时瞄准的点。建筑会覆盖成"离攻击者最近的墙边点"
func hit_point(from: Vector2) -> Vector2:
	return global_position


## 读取本势力的攻击 / 护甲升级等级，刷新自己的加成。
## 生成时和研究完成时（World.apply_upgrades）各调用一次
func apply_upgrades() -> void:
	if player == null:
		return
	var attack_level := player.upgrade_level("attack")
	if attack_level > 0:
		var info := DataRegistry.upgrade_level_info("attack", attack_level)
		modifiers.add_modifier("upgrade", "attack_damage", float(info.get("damage_bonus", 0.0)))
	else:
		modifiers.remove_modifier("upgrade", "attack_damage")
	var armor_level := player.upgrade_level("armor")
	if armor_level > 0:
		var info := DataRegistry.upgrade_level_info("armor", armor_level)
		modifiers.add_modifier("upgrade", "armor", float(info.get("armor_bonus", 0.0)))
	else:
		modifiers.remove_modifier("upgrade", "armor")


# ---------------------------------------------------------------------------
# 给外部用的查询
# ---------------------------------------------------------------------------

func max_hp() -> float:
	return modifiers.get_value("max_hp")


## 贴图在屏幕上的高度（像素），血条位置用。没有贴图时按碰撞半径估
func sprite_height() -> float:
	if body_sprite.texture != null:
		return body_sprite.texture.get_height() * body_sprite.scale.y
	return stats.radius * 2.0


func is_idle() -> bool:
	return state == State.IDLE


func is_moving() -> bool:
	return state == State.MOVE or state == State.ATTACK_MOVE or state == State.RETURN or state == State.ATTACK


## 手里有没有正在打的目标（攻击、攻击移动、驻守时都可能有）
func is_attacking() -> bool:
	return attack_target != null and is_instance_valid(attack_target) and not attack_target.dead


func _apply_sprite() -> void:
	var tex: Texture2D = load(stats.sprite) if ResourceLoader.exists(stats.sprite) else null
	# 数据里的 tint 给换色的占位图用（野怪、召唤物）：没写就是白色
	_base_modulate = stats.tint if stats.tint.a > 0.0 else Color.WHITE
	body_sprite.modulate = _base_modulate
	body_sprite.texture = tex
	body_sprite.scale = Vector2(stats.sprite_scale, stats.sprite_scale)
	if tex != null:
		# 贴图底边对齐原点（原点在脚底）
		body_sprite.offset = Vector2(0.0, -tex.get_height() * 0.5)
```


##### `scripts/units/unit_overlay.gd`（修改，整文件替换，70 行）

```gdscript
extends Node2D
## 单位脚下的绘制：影子、选中圈、血条；没有贴图时画一个阵营色圆点占位。
## 挂在 Unit 的 Overlay 子节点上，由 Unit 定期调用 queue_redraw()。

const BAR_W := 30.0
const BAR_H := 4.0

## 三种阵营的占位颜色和选中圈颜色（PR9 换成正式阵营色配置）
const TEAM_COLORS := {
	0: Color(0.25, 0.55, 1.0),     # 友方：蓝
	1: Color(1.0, 0.25, 0.2),      # 敌方：红
	2: Color(0.85, 0.75, 0.3),     # 中立：黄
}

const UnitScript := preload("res://scripts/units/unit.gd")

var unit: UnitScript


func _ready() -> void:
	unit = get_parent() as UnitScript


func _draw() -> void:
	if unit == null or unit.stats == null:
		return
	var radius: float = unit.stats.radius
	# 影子（压扁的圆）
	draw_set_transform(Vector2.ZERO, 0.0, Vector2(1.0, 0.5))
	draw_circle(Vector2.ZERO, radius * 1.15, Color(0, 0, 0, 0.28))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	var color: Color = TEAM_COLORS.get(unit.player.team if unit.player != null else 2, Color.GRAY)
	# 阵营色环（PR9）：友方蓝、敌方红、野怪黄，一眼分清是谁的人。
	# 被减速时变浅蓝并加粗、被嗜血时变红、天神下凡时变金：脚下的环就是状态提示
	var ring_color := color
	var ring_width := 2.0
	if unit.is_slowed():
		ring_color = Color(0.55, 0.8, 1.0)
		ring_width = 3.0
	if unit.has_timed_modifier("bloodlust", "attack_cooldown"):
		ring_color = Color(1.0, 0.4, 0.3)
		ring_width = 3.0
	if unit.has_timed_modifier("avatar", "armor"):
		ring_color = Color(1.0, 0.85, 0.35)
		ring_width = 3.5
	draw_arc(Vector2(0, 2), radius + 3.0, 0.0, TAU, 32, Color(ring_color.r, ring_color.g, ring_color.b, 0.8), ring_width)
	# 没有贴图时用阵营色圆点占位
	if unit.body_sprite.texture == null:
		draw_circle(Vector2.ZERO, radius, color)
		draw_arc(Vector2.ZERO, radius, 0.0, TAU, 20, color.darkened(0.5), 1.5)
	# 选中圈
	if unit.is_selected:
		draw_arc(Vector2(0, 2), radius + 5.0, 0.0, TAU, 28, Color(0.3, 1.0, 0.45, 0.95), 1.6)
	# 工人背着资源：头顶画个小点（金 = 黄，木 = 棕）
	var carry = unit.get("carry_amount")
	if carry != null and carry > 0:
		var carry_color := Color("f2c230") if unit.get("carry_type") == "gold" else Color("8a5a2b")
		draw_circle(Vector2(0.0, -unit.sprite_height() - 15.0), 4.0, carry_color)
	# 血条：选中或受伤时显示
	var top: float = -unit.sprite_height() - 9.0
	if unit.hp < unit.max_hp() - 0.01 or unit.is_selected:
		var ratio: float = clampf(unit.hp / unit.max_hp(), 0.0, 1.0)
		draw_rect(Rect2(-BAR_W * 0.5, top, BAR_W, BAR_H), Color(0, 0, 0, 0.75))
		var fill := Color(0.2, 0.9, 0.25) if ratio > 0.35 else Color(0.95, 0.2, 0.15)
		draw_rect(Rect2(-BAR_W * 0.5 + 1.0, top + 1.0, (BAR_W - 2.0) * ratio, BAR_H - 2.0), fill)
	# 法力条：有法力的单位（英雄、法师）在血条下面再画一条蓝的
	if unit.max_mana() > 0.0 and (unit.hp < unit.max_hp() - 0.01 or unit.is_selected):
		var mana_ratio: float = clampf(unit.mana / unit.max_mana(), 0.0, 1.0)
		draw_rect(Rect2(-BAR_W * 0.5, top + BAR_H, BAR_W, BAR_H - 1.0), Color(0, 0, 0, 0.75))
		draw_rect(Rect2(-BAR_W * 0.5 + 1.0, top + BAR_H + 1.0, (BAR_W - 2.0) * mana_ratio, BAR_H - 3.0), Color(0.25, 0.55, 1.0))
```


##### `tools/copy_assets.gd`（修改，整文件替换，83 行）

```gdscript
extends SceneTree
## 工具：把首版用到的单位 / 建筑渲染图从 blender/warcraft3 复制进工程。
## 只读源目录，不会改它。
##
## 用法（在工程根目录）：
##   godot --headless --path . --script res://tools/copy_assets.gd -- --src=E:/godot/blender/warcraft3/renders/singles
## 复制完必须导入一次，贴图才能在游戏里加载：
##   godot --headless --path . --import --quit
##
## 源目录里每个文件是 {key}.png（512x512 透明底）。要换美术时替换 assets/ 下同名文件即可。

const UNITS_DIR := "res://assets/sprites/units"
const BUILDINGS_DIR := "res://assets/sprites/buildings"
const DEFAULT_SRC := "E:/godot/blender/warcraft3/renders/singles"


func _initialize() -> void:
	var src_dir := DEFAULT_SRC
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--src="):
			src_dir = arg.trim_prefix("--src=")
	if not DirAccess.dir_exists_absolute(src_dir):
		print("找不到源目录: %s" % src_dir)
		quit(2)
		return

	var roster := _read_json("res://data/wc3_units_buildings.json")
	var missing: Array[String] = []
	var copied := 0
	for key in roster.get("units", {}):
		if _copy_one(src_dir, UNITS_DIR, String(key), missing):
			copied += 1
	for key in roster.get("buildings", {}):
		if _copy_one(src_dir, BUILDINGS_DIR, String(key), missing):
			copied += 1
	# 野怪、援军、召唤物（camps.json / skills.json）和营地中间的装饰图（camps.json 的 prop，PR9）。
	# 这些单位多半是借别的图染色的，所以要按 sprite 字段里的文件名去复制，不是按 key
	for doc_path in ["res://data/camps.json", "res://data/skills.json"]:
		var doc := _read_json(doc_path)
		for table in ["creeps", "units", "summons"]:
			for key in doc.get(table, {}):
				if String(key).begins_with("_"):
					continue
				var sprite: String = String(doc[table][key].get("sprite", ""))
				if sprite != "" and _copy_one(src_dir, UNITS_DIR, sprite.get_file().get_basename(), missing):
					copied += 1
		for key in doc.get("camps", {}):
			if String(key).begins_with("_"):
				continue
			var prop: String = String(doc["camps"][key].get("prop", ""))
			if prop != "" and _copy_one(src_dir, UNITS_DIR, prop.get_file().get_basename(), missing):
				copied += 1
	print("复制了 %d 张图；缺少 %d 张" % [copied, missing.size()])
	for key in missing:
		print("  缺少: %s.png" % key)
	quit(0 if missing.is_empty() else 1)


## 返回 true = 复制成功或已存在
func _copy_one(src_dir: String, dst_dir_res: String, key: String, missing: Array[String]) -> bool:
	var src := src_dir.path_join(key + ".png")
	if not FileAccess.file_exists(src):
		missing.append(key)
		return false
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dst_dir_res))
	var dst := dst_dir_res.path_join(key + ".png")
	if FileAccess.file_exists(dst):
		return true
	var err := DirAccess.copy_absolute(src, ProjectSettings.globalize_path(dst))
	if err != OK:
		missing.append(key)
		print("  复制失败 %s: %s" % [key, error_string(err)])
		return false
	return true


func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		print("找不到 %s，先跑 tools/import_wc3_data.py" % path)
		quit(2)
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}
```


## 6. 操作步骤

1. **生成音效**（工程根目录）：`python -I tools/make_sfx.py`，应该打出 `OK generated 12 sfx -> ...assets\sfx`。
2. **复制贴图**：`"GODOT" --headless --path . --script res://tools/copy_assets.gd`，应该打出 `复制了 39 张图；缺少 0 张`（几个单位共用一张图会各算一次，`assets\sprites` 下实际是 34 个 PNG）。
3. 按第 3 节新建或替换文件。
4. **先跑一次导入**（新增了脚本、贴图、音效）。
5. `tools\verify.bat`：四步全过。
6. 三个关卡各跑一次 12 分钟模拟，统计和 PR7 一样。
7. 带窗口运行游戏，按 7.2 看和听。

## 7. 验证

### 7.1 自动验证

`tools\verify.bat`：

```
== 脚本检查：77 个文件，0 个失败 ==
...
test_fx_audio.gd
== 测试结束：运行 202 个，检查 2277 次，失败 0 次，耗时 x.x 秒 ==
[verify] 4/4 UI bounds check
...
[verify] ALL PASSED
```

测试覆盖了什么（`test_fx_audio.gd`，11 项）：特效节点进了世界、到时间自己释放、字的层级最高；光点到点了回调一次然后释放；升级飘"升级！"、雷霆一击出一个圈一把点；清营出绿圈绿点、营地有装饰图且贴图加载了、装饰图的层级对；伤害飘字只跟英雄走（英雄打的白色、别人打别人不飘、英雄挨的红色）；站着不晃、走路时上下晃 3 像素以内且左右不偏、出手时朝目标顿 6 像素、闪完归位；色环用的状态查询不报错；首领用深渊领主的图不染色、四个营地都有装饰图、水元素借幽灵的图染色、贴图都在；12 个音效文件都在且能加载；Audio 的节流、静音、M 键、不存在的音；事件到声音的对应（信号、升级、胜负、英雄打人、别人打人不响、施法、倒下）。

三个关卡的模拟和 PR7 完全一样（standard：友方进攻 1 次、敌方 0 次，死亡 63，最大一场交战 7）。

### 7.2 需要人眼确认（还要用耳朵）

带窗口运行游戏，选第 2 关（营地多）：

- [ ] 每个单位脚下有一圈细线：友军的兵和农民蓝、敌人和敌方农民红、野怪黄。英雄外面还有绿色的选中圈。
- [ ] 镜头跟着一队走路的农民：他们走路时身子一上一下地轻晃，停下就不晃。远程兵出手时朝目标顿一下。
- [ ] 镜头移到地图左上角的红色圈（首领营地，坐标 (260, 230) 附近）：中间一座泉水，一个大个子的紫色恶魔（深渊领主）和两个土黄色的食人魔，名字"首领营地"写在圈的上方。豺狼人营地中间是两顶帐篷。
- [ ] 按 Q 学暴风雪再放一次：落点有一个冰蓝的圈和一把蓝色的点，每 0.25 秒一波，一共四波；圈里的敌人头顶飘白色的"-40"。英雄挨打时英雄头顶飘红字。
- [ ] 升到 2 级后按 W 学召唤水元素，再按 W 放：英雄脚下紫光一闪，旁边出现一个蓝色的幽灵状的水元素。
- [ ] 有声音：开局一声、放技能"咻"、打中"噗"、升级三连音。按 M：提示"音效已关闭"，之后没声；再按 M 恢复。
- [ ] 让友军去清一个营地（`Alt + 左键` 点营地）：守卫全灭时营地中间扩出一个绿圈、绿光四散，"营地 已清"的数字加一，响一声。
- [ ] 选山丘之王开一局（PR8 解锁的）：雷霆一击是一个浅蓝的圈，风暴之锤是一道金光飞过去。
- [ ] 关闭窗口时控制台没有报错。

## 8. 验收清单

- [ ] `assets\sfx` 下有 12 个 WAV；`assets\sprites\units` 下有 18 个 PNG（含深渊领主、4 张营地装饰和幽灵）、`assets\sprites\buildings` 下 16 个
- [ ] `tools\verify.bat` 输出 `ALL PASSED`，77 / 202 / 2277 三个数字对上
- [ ] 三个关卡的模拟 `SIM RESULT: PASS`，统计和 PR7 一样
- [ ] 两份输出里都没有 `SCRIPT ERROR` 或 `ERROR:` 开头的行
- [ ] 7.2 的八条都确认过
- [ ] `tools\verify.bat pr9` 能只跑 PR9 的测试

## 9. 易错点

1. **无头测试里不能直接调 `_draw()`。** 报 `Drawing is only allowed inside this node's _draw()`。画面逻辑只能靠截图看；测试只测状态查询。
2. **音频在无头模式下不要真播放。** 退出时报 `resources still in use`、一堆 `AudioStreamPlaybackWAV` 泄漏。
3. **复制贴图要按 `sprite` 字段的文件名，不是按 key。** 野怪的 key（`nt_gnoll`）在源目录里没有文件，按 key 复制会报"缺少 7 张"。
4. **`_draw()` 之外改不了画的内容；`queue_redraw()` 在无头模式下是空的。** 别指望测试能发现"环画错了颜色"。
5. **动效改 `position` 不改 `offset`。** `offset` 是贴图自己的坐标，左右翻转时会跟着镜像，朝右顿一下会变成朝左。
6. **`main._on_unit_damaged()` 里来源可能是防御塔**（`BuildingStats` 没有 `kind`）。取 `stats.kind` 之前先确认是 `UnitStats`。
7. **JSON 里的数字读出来是浮点**（PR7 易错点 8）：`effect` 里的 2、0.1、−3 用 `float()` 接。
8. **Python 脚本写完先跑一次。** 少一个右括号这类错误，要到彩排时才发现。
