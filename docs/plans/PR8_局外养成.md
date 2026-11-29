# PR8 局外养成

> 状态：规格就绪，待执行。规模：中。前置：PR7 已完成并回写 `PROGRESS.md`。

## 1. 目标与边界

PR7 结算时发的功勋，这个 PR 给它一个花的地方。做完后：

- **天赋三系**（勇武、统御、坚韧），每系三级，用功勋升。效果跨关卡保留，开局自动生效。
- **装备六件**，用功勋买一次就永久拥有；每局最多带两件，开局就生效。
- **第二英雄**：山丘之王 300 功勋解锁，之后可以在养成画面里选他当下一局的英雄。
- **养成画面**：从标题和选关都能进。三列（英雄、天赋、装备），按钮上写着价钱，功勋不够是灰的。
- 存档升级到 2 版：PR7 的存档读进来不丢功勋和进度，养成部分从零开始。
- `tools\verify.bat`：73 个脚本，191 项测试，2187 次检查，6 个画面的界面检查全过；模拟结果和 PR7 一样（AI 对 AI 的局里没有玩家英雄，也不带养成）。

**没有的东西**：数值是自己定的（PR10 校准）；没有重置存档的按钮（测试里用 `SaveData.reset()`，想手动清就删 `user://war3_like_save.json`）；装备没有图标，只有文字。

## 2. 前置与必读

- `docs/decisions/D1_首版范围.md` 的 D4、D14、D16（局外养成、两个英雄）。
- `scripts/core/save_data.gd`（PR7 的 1 版存档）、`scripts/systems/main.gd` 的 `_ready()`（英雄在哪生成）、`scripts/ui/level_select_screen.gd`（选关画面是怎么建的，养成画面照它的路子写）。

## 3. 文件清单

新建：

- `data/meta.json`
- `scripts/ui/meta_screen.gd`
- `tests/cases/pr8/test_meta.gd`
- `tests/cases/pr8/test_meta_screen.gd`

修改（整文件替换）：

- `scripts/core/save_data.gd`
- `scripts/data/data_registry.gd`
- `scripts/systems/main.gd`
- `scripts/systems/shell.gd`
- `scripts/ui/level_select_screen.gd`
- `scripts/ui/title_screen.gd`
- `scripts/units/hero.gd`
- `tests/check_ui.gd`

## 4. 设计

### 4.1 数据：`data/meta.json`

三个列表（`DataRegistry` 启动时按各项的 `key` 整理成三张表：`talents`、`items`、`meta_heroes`）：

| 英雄 | 解锁价 | 介绍 |
|---|---|---|
| 大法师 `hu_archmage` | 0 | 远程法系 |
| 山丘之王 `hu_mountain_king` | 300 | 近战坦克 |

| 天赋 | 效果（每级） | 升到 1 / 2 / 3 级的功勋 |
|---|---|---|
| 勇武 `might` | 英雄的力量、敏捷、智力各 +2 | 80 / 160 / 280 |
| 统御 `logistics` | AI 队友的采集收入 +10% | 80 / 160 / 280 |
| 坚韧 `resilience` | 英雄的复活时间 −3 秒 | 60 / 120 / 200 |

效果写在数据里（`effect`），`main.gd` 按它加，代码里没有写死的 2、0.1、3。

| 装备 | 效果 | 价钱 |
|---|---|---|
| 力量护符 `amulet` | 力量 +6 | 60 |
| 智慧之书 `tome` | 智力 +6 | 60 |
| 敏捷之靴 `boots` | 敏捷 +6 | 60 |
| 生命戒指 `ring` | 血上限 +150 | 60 |
| 蓝宝石 `sapphire` | 法力上限 +150 | 60 |
| 淬毒之刃 `blade` | 攻击 +6 | 80 |

`equip_slots: 2`：每局最多带两件。

### 4.2 存档升到 2 版：`save_data.gd`

多了五个字段：`talents`（key → 等级）、`items`（拥有）、`equipped`（带着的）、`heroes`（解锁的）、`selected_hero`。

读档时：版本 1 的文件照读功勋、成绩、解锁的关卡，养成部分按新的算；版本号比现在还大的（将来存的）也当新存档，不乱读。两个兜底：默认英雄永远可用；带着的装备超过格子数时多的丢掉。

| 接口 | 返回 / 作用 |
|---|---|
| `talent_level(key)` | 当前等级 |
| `talent_cost(key)` | 下一级的功勋；满级 −1 |
| `buy_talent(key)` | 扣功勋、升一级、存盘；不够或满级返回 false、什么都不改 |
| `equip_slot_count()` | 几格 |
| `owns_item(key)`、`is_equipped(key)` | |
| `buy_item(key)` | 买一次买断 |
| `toggle_equip(key)` | 带上 / 取下；格子满了（要带上时）返回 false |
| `is_hero_unlocked(key)`、`can_unlock_hero(key)`、`unlock_hero(key)`、`select_hero(key)` | 没解锁的不能选 |

### 4.3 开局应用：`main.gd` 的 `apply_meta()`

生成英雄之后、给 HUD 之前调一次：

| 来源 | 加到哪 | 怎么加 |
|---|---|---|
| 勇武 | 英雄 | `hero.add_bonus_stats(2n, 2n, 2n)`（血量、法力上限跟着涨） |
| 统御 | AI 队友 | `ally_player().income_mult += 0.1n` |
| 坚韧 | 英雄 | `hero.respawn_bonus_seconds = -3n`，死亡时算进复活时间；新加的下限 `MIN_RESPAWN_SECONDS` 3 秒 |
| 装备的三围 | 英雄 | `add_bonus_stats` |
| 装备的血 / 法力 / 攻击 | 英雄 | `hero.modifiers.add_modifier("meta", 属性, 值, 1.0)` |

加完之后回满血和法力：装备是开局就戴着的。

用哪个英雄：`main.gd` 多了 `@export var hero_key`，空 = `SaveData.selected_hero`；存档里选了个没解锁的（存档改坏了）就退回大法师。

### 4.4 养成画面：`meta_screen.gd`

```
┌──────────────────────────────────────────────────────────────────────┐
│ 养成   功勋 280                                                  返回 │
│ ┌ 英雄 ──────────┐ ┌ 天赋 ──────────┐ ┌ 装备 ────────────────────┐ │
│ │ 大法师   已选择 │ │ 勇武     1 / 3 │ │ 每局最多带 2 件，已带 1 件 │ │
│ │ 介绍…           │ │ 介绍…           │ │ 力量护符  力量 +6   购买 60 │ │
│ │ [下一局就用他]  │ │ [升级（160）]   │ │ 生命戒指  血+150    卸下    │ │
│ │ 山丘之王 未解锁 │ │ 统御     0 / 3 │ │ …                        │ │
│ │ 介绍…           │ │ …               │ │                          │ │
│ │ [解锁（300）]   │ │ 坚韧     0 / 3 │ │                          │ │
│ └────────────────┘ └────────────────┘ └──────────────────────────┘ │
└──────────────────────────────────────────────────────────────────────┘
```

每个按钮的状态：

| 对象 | 状态 → 按钮 |
|---|---|
| 天赋 | 没满级、功勋够 → "升级（N 功勋）"；不够 → 灰的"功勋不够（要 N）"；满级 → 灰的"已满级" |
| 装备 | 没买 → "购买 N"（不够灰）；买了没带 → "带上"（格子满了 → 灰的"格子满了"）；带着 → "卸下" |
| 英雄 | 已选择 → 灰的"下一局就用他"；解锁没选 → "选择"；没解锁 → "解锁（300 功勋）"（不够灰） |

点任何按钮都是：改存档 → 发 `changed`（选关画面据此刷新功勋和英雄名）→ `refresh()` 重画三列。重画时旧控件用 `queue_free()`：它们多半是刚被点的按钮，正在发信号，当场释放会报错。

按钮的名字是 `Talent_<key>`、`Item_<key>`、`Hero_<key>`，测试靠这个名字找。

### 4.5 入口和返回

标题画面多了"养成"按钮（`meta_requested` 信号）；选关画面也有一个，并且顶上那一行从"功勋 N"变成"功勋 N　下一局的英雄：大法师"。`shell.show_meta(from)` 记住从哪来，返回时回哪。

## 5. 代码

#### 新建的文件

共 4 个，全部原样录入：

- `data/meta.json`
- `scripts/ui/meta_screen.gd`
- `tests/cases/pr8/test_meta.gd`
- `tests/cases/pr8/test_meta_screen.gd`


##### `data/meta.json`（新建，41 行）

```json
{
 "_note": "局外养成（PR8）：用功勋买的天赋、装备，以及英雄解锁。数值是自己定的，PR10 校准。存在 user:// 的存档里，跨关卡保留",
 "heroes": [
  {
   "key": "hu_archmage", "cost": 0, "name_cn": "大法师",
   "desc": "远程法系：暴风雪、召唤水元素、辉煌光环、群体传送"
  },
  {
   "key": "hu_mountain_king", "cost": 300, "name_cn": "山丘之王",
   "desc": "近战坦克：风暴之锤、雷霆一击、重击、天神下凡"
  }
 ],
 "talents": [
  {
   "key": "might", "name_cn": "勇武", "max_level": 3, "costs": [80, 160, 280],
   "effect": {"stats": 2},
   "desc": "英雄的力量、敏捷、智力各 +2（每级）"
  },
  {
   "key": "logistics", "name_cn": "统御", "max_level": 3, "costs": [80, 160, 280],
   "effect": {"income": 0.1},
   "desc": "AI 队友的采集收入 +10%（每级）"
  },
  {
   "key": "resilience", "name_cn": "坚韧", "max_level": 3, "costs": [60, 120, 200],
   "effect": {"respawn": -3},
   "desc": "英雄的复活时间 -3 秒（每级）"
  }
 ],
 "_talent_note": "每系三级。costs 是升到第 1、2、3 级各要多少功勋；effect 是每一级的效果，main.gd 的 apply_meta 按它加到英雄或队友身上",
 "items": [
  {"key": "amulet", "name_cn": "力量护符", "cost": 60, "stats": [6, 0, 0], "desc": "力量 +6"},
  {"key": "tome", "name_cn": "智慧之书", "cost": 60, "stats": [0, 0, 6], "desc": "智力 +6"},
  {"key": "boots", "name_cn": "敏捷之靴", "cost": 60, "stats": [0, 6, 0], "desc": "敏捷 +6"},
  {"key": "ring", "name_cn": "生命戒指", "cost": 60, "hp": 150, "desc": "血上限 +150"},
  {"key": "sapphire", "name_cn": "蓝宝石", "cost": 60, "mana": 150, "desc": "法力上限 +150"},
  {"key": "blade", "name_cn": "淬毒之刃", "cost": 80, "damage": 6, "desc": "攻击 +6"}
 ],
 "equip_slots": 2,
 "_item_note": "装备用功勋买一次就永久拥有；每局最多带 equip_slots 件，开局就生效。stats 是 [力量, 敏捷, 智力]"
}
```


##### `scripts/ui/meta_screen.gd`（新建，250 行）

```gdscript
extends Control
## 养成画面（PR8）：花功勋买天赋、买装备并选两件带着、解锁和选择英雄。
## 三列：英雄、天赋、装备。数据在 data/meta.json，买了没有记在 SaveData。
## 每次显示之前和每点一下按钮之后都 refresh()，重画一遍，数字和按钮状态才对。

const UITheme := preload("res://scripts/ui/ui_theme.gd")

signal back_requested
signal changed              # 功勋或选择变了，别的画面上的数字要跟着改

var _merit_label: Label
var _hero_box: VBoxContainer
var _talent_box: VBoxContainer
var _item_box: VBoxContainer
var _slot_label: Label


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP


func _ready() -> void:
	theme = UITheme.build()
	var bg := ColorRect.new()
	bg.name = "Background"
	bg.color = Color(0.06, 0.09, 0.05)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var page := MarginContainer.new()
	page.name = "Page"
	page.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		page.add_theme_constant_override(side, 24)
	bg.add_child(page)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 16)
	page.add_child(column)
	# 顶上一行：标题、功勋、返回
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 16)
	column.add_child(header)
	header.add_child(UITheme.label("养成", UITheme.FONT_HUGE, UITheme.COLOR_GOLD))
	_merit_label = UITheme.label("", UITheme.FONT_TITLE, UITheme.COLOR_GOLD)
	_merit_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_merit_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header.add_child(_merit_label)
	var back := UITheme.button("返回", UITheme.FONT_BODY, 120.0)
	back.name = "BackButton"
	back.pressed.connect(func() -> void: back_requested.emit())
	header.add_child(back)
	# 三列
	var body := HBoxContainer.new()
	body.name = "Body"
	body.add_theme_constant_override("separation", 16)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(body)
	_hero_box = _column(body, "英雄", 380.0)
	_talent_box = _column(body, "天赋", 380.0)
	var item_column := _column(body, "装备", 380.0)
	_slot_label = UITheme.label("", UITheme.FONT_SMALL, UITheme.COLOR_DIM)
	item_column.add_child(_slot_label)
	_item_box = VBoxContainer.new()
	_item_box.name = "Items"
	_item_box.add_theme_constant_override("separation", 8)
	item_column.add_child(_item_box)


## 一列：一个面板，标题在上，内容区在下面。返回内容区
func _column(parent: Control, title: String, width: float) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(width, 0.0)
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)
	box.add_child(UITheme.label(title, UITheme.FONT_TITLE))
	return box


## 按存档重画三列
func refresh() -> void:
	_merit_label.text = "功勋 %d" % SaveData.merits
	_slot_label.text = "每局最多带 %d 件，已带 %d 件。买了就永久拥有" % [SaveData.equip_slot_count(), SaveData.equipped.size()]
	_rebuild(_hero_box, _hero_rows())
	_rebuild(_talent_box, _talent_rows())
	_rebuild(_item_box, _item_rows())


## 换掉一列的内容。旧控件用 queue_free：它们多半是刚被点的按钮，正在发信号，不能当场释放
func _rebuild(box: VBoxContainer, rows: Array) -> void:
	for child in box.get_children():
		box.remove_child(child)
		child.queue_free()
	for row in rows:
		box.add_child(row)


# ---------------------------------------------------------------------------
# 英雄
# ---------------------------------------------------------------------------

func _hero_rows() -> Array:
	var rows: Array = []
	for key in DataRegistry.meta_heroes:
		var data: Dictionary = DataRegistry.meta_heroes[key]
		var hero_name := String(data.get("name_cn", key))
		var row := VBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		var top := HBoxContainer.new()
		row.add_child(top)
		var unlocked := SaveData.is_hero_unlocked(key)
		var selected: bool = SaveData.selected_hero == key
		var name_label := UITheme.label(hero_name, UITheme.FONT_BODY, UITheme.COLOR_TEXT if unlocked else UITheme.COLOR_DIM)
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		top.add_child(name_label)
		top.add_child(UITheme.label("已选择" if selected else ("" if unlocked else "未解锁"), UITheme.FONT_SMALL,
			UITheme.COLOR_GOOD if selected else UITheme.COLOR_BAD))
		var desc := UITheme.label(String(data.get("desc", "")), UITheme.FONT_SMALL, UITheme.COLOR_DIM)
		desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		row.add_child(desc)
		var button := UITheme.button("", UITheme.FONT_SMALL)
		button.name = "Hero_" + key
		button.custom_minimum_size = Vector2(0.0, 28.0)
		if selected:
			button.text = "下一局就用他"
			button.disabled = true
		elif unlocked:
			button.text = "选择"
			button.pressed.connect(func() -> void:
				SaveData.select_hero(key)
				_after_change())
		else:
			var cost := int(data.get("cost", 0))
			button.text = "解锁（%d 功勋）" % cost
			button.disabled = SaveData.merits < cost
			button.pressed.connect(func() -> void:
				if SaveData.unlock_hero(key):
					_after_change())
		row.add_child(button)
		rows.append(row)
	return rows


# ---------------------------------------------------------------------------
# 天赋
# ---------------------------------------------------------------------------

func _talent_rows() -> Array:
	var rows: Array = []
	for key in DataRegistry.talents:
		var data: Dictionary = DataRegistry.talents[key]
		var level := SaveData.talent_level(key)
		var max_level := int(data.get("max_level", 0))
		var cost := SaveData.talent_cost(key)
		var row := VBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		var top := HBoxContainer.new()
		row.add_child(top)
		var name_label := UITheme.label(String(data.get("name_cn", key)), UITheme.FONT_BODY)
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		top.add_child(name_label)
		top.add_child(UITheme.label("%d / %d 级" % [level, max_level], UITheme.FONT_SMALL, UITheme.COLOR_DIM))
		var desc := UITheme.label(String(data.get("desc", "")), UITheme.FONT_SMALL, UITheme.COLOR_DIM)
		desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		row.add_child(desc)
		var button := UITheme.button("", UITheme.FONT_SMALL)
		button.name = "Talent_" + key
		button.custom_minimum_size = Vector2(0.0, 28.0)
		if cost < 0:
			button.text = "已满级"
			button.disabled = true
		else:
			button.text = ("升级（%d 功勋）" % cost) if SaveData.merits >= cost else ("功勋不够（要 %d）" % cost)
			button.disabled = SaveData.merits < cost
			button.pressed.connect(func() -> void:
				if SaveData.buy_talent(key):
					_after_change())
		row.add_child(button)
		rows.append(row)
	return rows


# ---------------------------------------------------------------------------
# 装备
# ---------------------------------------------------------------------------

func _item_rows() -> Array:
	var rows: Array = []
	for key in DataRegistry.items:
		var data: Dictionary = DataRegistry.items[key]
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var name_label := UITheme.label(String(data.get("name_cn", key)), UITheme.FONT_BODY)
		name_label.custom_minimum_size = Vector2(76.0, 0.0)
		row.add_child(name_label)
		var desc := UITheme.label(String(data.get("desc", "")), UITheme.FONT_SMALL, UITheme.COLOR_DIM)
		desc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		desc.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		row.add_child(desc)
		var button := UITheme.button("", UITheme.FONT_SMALL, 108.0)
		button.name = "Item_" + key
		button.custom_minimum_size = Vector2(108.0, 28.0)
		if not SaveData.owns_item(key):
			var cost := int(data.get("cost", 0))
			button.text = "购买 %d" % cost
			button.disabled = SaveData.merits < cost
			button.pressed.connect(func() -> void:
				if SaveData.buy_item(key):
					_after_change())
		elif SaveData.is_equipped(key):
			button.text = "卸下"
			button.pressed.connect(func() -> void:
				SaveData.toggle_equip(key)
				_after_change())
		else:
			var full := SaveData.equipped.size() >= SaveData.equip_slot_count()
			button.text = "格子满了" if full else "带上"
			button.disabled = full
			button.pressed.connect(func() -> void:
				SaveData.toggle_equip(key)
				_after_change())
		row.add_child(button)
		rows.append(row)
	return rows


## 买了东西之后：通知别人、重画
func _after_change() -> void:
	changed.emit()
	refresh()


## 测试和截图用
func merit_text() -> String:
	return _merit_label.text


func button_count(prefix: String) -> int:
	var n := 0
	for node in find_children(prefix + "*", "Button", true, false):
		n += 1
	return n


func find_button(button_name: String) -> Button:
	return find_child(button_name, true, false) as Button
```


##### `tests/cases/pr8/test_meta.gd`（新建，224 行）

```gdscript
extends "res://tests/support/test_case.gd"
## PR8 验收（局外养成）：数据读入、天赋的价钱和等级、装备的购买 / 携带 / 格子、英雄的解锁和选择、
## 存档新旧版本、开局时天赋和装备真的加到了英雄和队友身上、选了哪个英雄就生成哪个。

const MAP := Rect2(0, 0, 1600, 1600)

var real_path: String
var game_inst = null


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 59
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	real_path = SaveData.file_path
	SaveData.file_path = "user://test_meta_save.json"
	SaveData.reset()


func teardown() -> void:
	super.teardown()
	tree.paused = false
	if game_inst != null and is_instance_valid(game_inst):
		game_inst.free()
	game_inst = null
	World.reset()
	SaveData.reset()
	SaveData.file_path = real_path
	SaveData.load_data()


func test_meta_data_loads() -> void:
	eq(DataRegistry.load_errors.size(), 0, "数据文件都存在且能解析")
	eq(DataRegistry.talents.size(), 3, "三系天赋")
	eq(DataRegistry.items.size(), 6, "六件装备")
	eq(DataRegistry.meta_heroes.size(), 2, "两个英雄")
	eq(int(DataRegistry.meta.get("equip_slots", 0)), 2, "两格装备")
	var costs: Array = DataRegistry.get_talent("might")["costs"]
	eq(costs.map(func(c) -> int: return int(c)), [80, 160, 280], "勇武的价钱按级排")
	eq(int(DataRegistry.get_hero_meta("hu_mountain_king")["cost"]), 300, "山丘之王 300 功勋解锁")
	eq(int(DataRegistry.get_hero_meta("hu_archmage")["cost"]), 0, "大法师免费")


func test_new_save_has_default_hero_and_nothing_bought() -> void:
	ok(SaveData.is_hero_unlocked("hu_archmage"), "开局就有大法师")
	ok(not SaveData.is_hero_unlocked("hu_mountain_king"), "山丘之王锁着")
	eq(SaveData.selected_hero, "hu_archmage", "默认用大法师")
	eq(SaveData.talent_level("might"), 0, "没买天赋")
	ok(not SaveData.owns_item("ring") and SaveData.equipped.is_empty(), "没买装备")


func test_buy_talent_costs_merit_and_caps_at_max_level() -> void:
	SaveData.merits = 1000
	eq(SaveData.talent_cost("might"), 80, "勇武第 1 级 80")
	ok(SaveData.buy_talent("might"), "买得起")
	eq(SaveData.merits, 920, "扣了 80")
	eq(SaveData.talent_level("might"), 1, "1 级")
	eq(SaveData.talent_cost("might"), 160, "第 2 级 160")
	SaveData.buy_talent("might")
	SaveData.buy_talent("might")
	eq(SaveData.talent_level("might"), 3, "3 级")
	eq(SaveData.merits, 480, "一共花了 80 + 160 + 280")
	eq(SaveData.talent_cost("might"), -1, "满级之后没有下一级")
	ok(not SaveData.buy_talent("might"), "满级不能再买")
	eq(SaveData.merits, 480, "没扣钱")
	ok(FileAccess.file_exists(SaveData.file_path), "买了就存盘")


func test_cannot_buy_without_enough_merit() -> void:
	SaveData.merits = 50
	ok(not SaveData.buy_talent("might"), "50 功勋买不起 80 的天赋")
	eq(SaveData.talent_level("might"), 0, "等级没变")
	eq(SaveData.merits, 50, "钱没动")
	ok(not SaveData.buy_item("ring"), "装备也买不起")


func test_items_are_bought_once_and_equipped_in_two_slots() -> void:
	SaveData.merits = 1000
	ok(SaveData.buy_item("ring"), "买生命戒指")
	ok(not SaveData.buy_item("ring"), "已经有了不能再买")
	eq(SaveData.merits, 940, "只扣一次 60")
	ok(not SaveData.is_equipped("ring"), "买了不等于带上")
	ok(SaveData.toggle_equip("ring"), "带上")
	ok(SaveData.is_equipped("ring"), "带上了")
	SaveData.buy_item("blade")
	SaveData.buy_item("amulet")
	ok(SaveData.toggle_equip("blade"), "第二件")
	ok(not SaveData.toggle_equip("amulet"), "两格都满了，第三件带不上")
	eq(SaveData.equipped.size(), 2, "还是两件")
	ok(SaveData.toggle_equip("ring"), "取下生命戒指")
	ok(not SaveData.is_equipped("ring"), "取下了")
	ok(SaveData.toggle_equip("amulet"), "空出格子就能带")
	ok(not SaveData.toggle_equip("tome"), "没买的不能带")


func test_hero_unlock_and_select() -> void:
	ok(not SaveData.select_hero("hu_mountain_king"), "没解锁的不能选")
	eq(SaveData.selected_hero, "hu_archmage", "还是大法师")
	SaveData.merits = 250
	ok(not SaveData.unlock_hero("hu_mountain_king"), "250 功勋不够 300")
	SaveData.merits = 320
	ok(SaveData.unlock_hero("hu_mountain_king"), "解锁")
	eq(SaveData.merits, 20, "扣了 300")
	ok(not SaveData.unlock_hero("hu_mountain_king"), "已解锁的不能再解锁")
	eq(SaveData.merits, 20, "没再扣")
	ok(SaveData.select_hero("hu_mountain_king"), "选山丘之王")
	eq(SaveData.selected_hero, "hu_mountain_king", "下一局用他")


func test_meta_survives_save_and_load() -> void:
	SaveData.merits = 1000
	SaveData.buy_talent("might")
	SaveData.buy_talent("resilience")
	SaveData.buy_item("ring")
	SaveData.toggle_equip("ring")
	SaveData.unlock_hero("hu_mountain_king")
	SaveData.select_hero("hu_mountain_king")
	SaveData.merits = 0
	SaveData.talents = {}
	SaveData.items = {}
	SaveData.equipped = []
	SaveData.heroes = {}
	SaveData.selected_hero = "hu_archmage"
	SaveData.load_data()
	eq(SaveData.talent_level("might"), 1, "天赋读回来")
	eq(SaveData.talent_level("resilience"), 1, "第二系也读回来")
	ok(SaveData.owns_item("ring") and SaveData.is_equipped("ring"), "装备和携带读回来")
	ok(SaveData.is_hero_unlocked("hu_mountain_king"), "英雄解锁读回来")
	eq(SaveData.selected_hero, "hu_mountain_king", "选择读回来")
	eq(SaveData.merits, 1000 - 80 - 60 - 60 - 300, "功勋读回来")


func test_version_one_save_is_upgraded() -> void:
	# PR7 的存档：只有版本号、功勋、成绩、解锁的关卡
	var f := FileAccess.open(SaveData.file_path, FileAccess.WRITE)
	f.store_string('{"version": 1, "merits": 77, "best": {"tutorial": {"time": 300, "camps": 1}}, "unlocked": ["tutorial", "standard"]}')
	f.close()
	SaveData.load_data()
	eq(SaveData.merits, 77, "功勋照读")
	ok(SaveData.is_level_unlocked("standard"), "关卡解锁照读")
	eq(SaveData.talent_level("might"), 0, "养成部分按新的算")
	ok(SaveData.equipped.is_empty(), "没带装备")
	ok(SaveData.is_hero_unlocked("hu_archmage") and not SaveData.is_hero_unlocked("hu_mountain_king"), "只有默认英雄")
	SaveData.save_data()
	SaveData.load_data()
	eq(SaveData.merits, 77, "再存再读也不丢")


func _open_game(level_key: String = "tutorial"):
	game_inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game_inst.level_key = level_key
	tree.root.add_child(game_inst)
	await frames(3)
	return game_inst


func test_talents_and_items_apply_at_level_start() -> void:
	SaveData.merits = 3000
	SaveData.buy_talent("might")
	SaveData.buy_talent("might")
	SaveData.buy_talent("logistics")
	SaveData.buy_talent("resilience")
	SaveData.buy_talent("resilience")
	SaveData.buy_item("ring")
	SaveData.buy_item("blade")
	SaveData.buy_item("tome")
	SaveData.toggle_equip("ring")
	SaveData.toggle_equip("blade")
	var game = await _open_game("tutorial")
	var hero = game.hero
	var hs = hero.hero_stats
	# 勇武 2 级：三围各 +4
	near(hero.strength, hs.strength + 4.0, 0.001, "勇武加了力量")
	near(hero.agility, hs.agility + 4.0, 0.001, "勇武加了敏捷")
	near(hero.intelligence, hs.intelligence + 4.0, 0.001, "勇武加了智力")
	# 生命戒指：血上限 +150（力量 +4 还带 100 血）
	near(hero.max_hp(), 450.0 + 100.0 + 150.0, 0.001, "血上限：450 + 勇武的 100 + 戒指的 150")
	# 淬毒之刃：攻击 +6（带了，没带的智慧之书不算）
	near(hero.modifiers.get_value("attack_damage"), 24.0 + 4.0 + 6.0, 0.001, "攻击：24 + 主属性 4 + 刃 6")
	near(hero.mana, hero.max_mana(), 0.001, "装备是开局戴着的：加完回满")
	# 统御 1 级：友军收入 +10%
	near(game.ally_player().income_mult, 1.1, 0.001, "统御加了友军的收入")
	# 坚韧 2 级：复活时间 -6 秒
	near(hero.respawn_bonus_seconds, -6.0, 0.001, "坚韧改了复活时间")
	hero.take_damage(99999.0, null, "normal", true)
	near(hero.respawn_seconds, 17.0 - 6.0, 0.001, "1 级英雄 17 秒复活，减 6 秒")


func test_respawn_talent_stacks_and_has_a_floor() -> void:
	SaveData.merits = 1000
	for i in 3:
		SaveData.buy_talent("resilience")
	var game = await _open_game()
	game.hero.take_damage(99999.0, null, "normal", true)
	near(game.hero.respawn_seconds, 17.0 - 9.0, 0.001, "坚韧 3 级：17 - 9 = 8 秒")
	# 减得再多也不会低于 3 秒
	game.hero._respawn()
	game.hero.respawn_bonus_seconds = -99.0
	game.hero.take_damage(99999.0, null, "normal", true)
	near(game.hero.respawn_seconds, 3.0, 0.001, "复活时间最少 3 秒")


func test_selected_hero_is_spawned() -> void:
	SaveData.merits = 400
	SaveData.unlock_hero("hu_mountain_king")
	SaveData.select_hero("hu_mountain_king")
	var game = await _open_game()
	eq(game.hero.stats.key, "hu_mountain_king", "生成了山丘之王")
	eq(game.hero.skill_data(0).key, "storm_bolt", "技能是山丘之王的")
	eq(game.hud.skill_buttons[0].name_text(), "风暴之锤", "HUD 的技能按钮跟着换")
	ok(game.hud.hero_name_label.text.contains("山丘之王"), "HUD 的名字跟着换")
	# 存档里选了个没解锁的（存档被改坏了）：退回默认英雄
	SaveData.heroes.erase("hu_mountain_king")
	var game2 = await _open_game("tutorial")
	eq(game2.hero.stats.key, "hu_archmage", "没解锁就用大法师")


func test_no_meta_means_no_change() -> void:
	var game = await _open_game()
	near(game.hero.strength, game.hero.hero_stats.strength, 0.001, "没买天赋三围不变")
	near(game.hero.max_hp(), 450.0, 0.001, "没带装备血上限不变")
	near(game.ally_player().income_mult, 1.0, 0.001, "友军收入不变")
```


##### `tests/cases/pr8/test_meta_screen.gd`（新建，162 行）

```gdscript
extends "res://tests/support/test_case.gd"
## PR8 验收（养成画面）：三列都画出来、按钮状态和功勋对得上、点按钮真的买东西、
## 从标题进和从选关进返回时回得对、选了英雄之后选关画面上的名字会变、画面没有越界和重叠。

var real_path: String
var shell = null


func setup() -> void:
	World.reset()
	PathGrid.setup(Rect2(0, 0, 1600, 1600))
	World.rng.seed = 61
	tree.paused = false
	tree.root.size = Vector2i(1280, 720)
	real_path = SaveData.file_path
	SaveData.file_path = "user://test_meta_screen_save.json"
	SaveData.reset()


func teardown() -> void:
	super.teardown()
	tree.paused = false
	if shell != null and is_instance_valid(shell):
		shell.free()
	shell = null
	World.reset()
	SaveData.reset()
	SaveData.file_path = real_path
	SaveData.load_data()


func _open_shell():
	shell = (load("res://scenes/shell.tscn") as PackedScene).instantiate()
	tree.root.add_child(shell)
	await frames(3)
	return shell


func _press(button_name: String) -> void:
	var b: Button = shell.meta_screen.find_button(button_name)
	ok(b != null, "找到按钮 %s" % button_name)
	if b != null:
		b.pressed.emit()
	await frames(2)


func test_meta_screen_lists_everything() -> void:
	SaveData.merits = 2000
	await _open_shell()
	shell.show_meta(shell.title_screen)
	await frames(2)
	var meta = shell.meta_screen
	ok(meta.visible and not shell.title_screen.visible, "养成画面显示出来，标题藏起来")
	eq(meta.merit_text(), "功勋 2000", "功勋数字")
	eq(meta.button_count("Hero_"), 2, "两个英雄")
	eq(meta.button_count("Talent_"), 3, "三个天赋")
	eq(meta.button_count("Item_"), 6, "六件装备")
	var king: Button = meta.find_button("Hero_hu_mountain_king")
	eq(king.text, "解锁（300 功勋）", "没解锁的英雄显示解锁价")
	ok(not king.disabled, "功勋够就能点")
	var might: Button = meta.find_button("Talent_might")
	eq(might.text, "升级（80 功勋）", "天赋按钮显示下一级的价钱")
	var ring: Button = meta.find_button("Item_ring")
	eq(ring.text, "购买 60", "没买的装备显示购买")


func test_buttons_are_disabled_when_merit_is_short() -> void:
	SaveData.merits = 10
	await _open_shell()
	shell.show_meta(shell.title_screen)
	await frames(2)
	ok(shell.meta_screen.find_button("Hero_hu_mountain_king").disabled, "功勋不够：英雄解锁按钮灰着")
	var might: Button = shell.meta_screen.find_button("Talent_might")
	ok(might.disabled and might.text.contains("功勋不够"), "天赋按钮灰着并说明原因：%s" % might.text)
	ok(shell.meta_screen.find_button("Item_ring").disabled, "装备购买灰着")


func test_pressing_buttons_buys_and_updates_the_screen() -> void:
	SaveData.merits = 500
	await _open_shell()
	shell.show_meta(shell.title_screen)
	await frames(2)
	var changes: Array = []
	listen(shell.meta_screen.changed, func() -> void: changes.append(true))
	await _press("Talent_might")
	eq(SaveData.talent_level("might"), 1, "点一下买了 1 级勇武")
	eq(SaveData.merits, 420, "扣了 80")
	eq(shell.meta_screen.merit_text(), "功勋 420", "画面上的功勋跟着变")
	eq(shell.meta_screen.find_button("Talent_might").text, "升级（160 功勋）", "按钮变成下一级的价钱")
	await _press("Item_ring")
	ok(SaveData.owns_item("ring"), "买了生命戒指")
	eq(shell.meta_screen.find_button("Item_ring").text, "带上", "按钮变成带上")
	await _press("Item_ring")
	ok(SaveData.is_equipped("ring"), "带上了")
	eq(shell.meta_screen.find_button("Item_ring").text, "卸下", "按钮变成卸下")
	ok(shell.meta_screen._slot_label.text.contains("已带 1 件"), "格子用量：%s" % shell.meta_screen._slot_label.text)
	await _press("Item_amulet")
	await _press("Item_amulet")
	ok(SaveData.is_equipped("amulet"), "第二件也带上")
	await _press("Item_boots")
	await _press("Item_boots")
	ok(SaveData.owns_item("boots") and not SaveData.is_equipped("boots"), "第三件买得到、带不上")
	ok(shell.meta_screen.find_button("Item_boots").disabled, "按钮显示格子满了")
	eq(changes.size(), 7, "每买一次 / 带一次都通知一声")
	eq(SaveData.merits, 500 - 80 - 60 - 60 - 60, "一共花的功勋")


func test_unlock_and_select_hero_from_the_screen() -> void:
	SaveData.merits = 700
	await _open_shell()
	shell.show_meta(shell.title_screen)
	await frames(2)
	await _press("Hero_hu_mountain_king")
	ok(SaveData.is_hero_unlocked("hu_mountain_king"), "解锁了")
	eq(shell.meta_screen.find_button("Hero_hu_mountain_king").text, "选择", "按钮变成选择")
	await _press("Hero_hu_mountain_king")
	eq(SaveData.selected_hero, "hu_mountain_king", "选了山丘之王")
	ok(shell.meta_screen.find_button("Hero_hu_mountain_king").disabled, "已选择的按钮灰着")
	var mage: Button = shell.meta_screen.find_button("Hero_hu_archmage")
	ok(not mage.disabled and mage.text == "选择", "大法师变成可选：%s" % mage.text)
	eq(SaveData.merits, 400, "只扣了解锁的 300")


func test_back_returns_to_where_you_came_from() -> void:
	await _open_shell()
	shell.show_meta(shell.title_screen)
	await frames(2)
	shell.meta_screen.back_requested.emit()
	await frames(2)
	ok(shell.title_screen.visible, "从标题进的，回标题")
	shell._go_to_level_select()
	await frames(2)
	shell.show_meta(shell.select_screen)
	await frames(2)
	shell.meta_screen.back_requested.emit()
	await frames(2)
	ok(shell.select_screen.visible and not shell.title_screen.visible, "从选关进的，回选关")


func test_level_select_shows_the_selected_hero_and_new_merits() -> void:
	SaveData.merits = 700
	await _open_shell()
	shell._go_to_level_select()
	await frames(2)
	ok(shell.select_screen._merit_label.text.contains("功勋 700") and shell.select_screen._merit_label.text.contains("大法师"),
		"选关画面上的功勋和英雄：%s" % shell.select_screen._merit_label.text)
	shell.show_meta(shell.select_screen)
	await frames(2)
	await _press("Talent_resilience")
	ok(shell.select_screen._merit_label.text.contains("功勋 640"), "养成里花了功勋，选关画面跟着变：%s" % shell.select_screen._merit_label.text)
	await _press("Hero_hu_mountain_king")
	await _press("Hero_hu_mountain_king")
	ok(shell.select_screen._merit_label.text.contains("山丘之王"), "选了英雄，选关画面上的名字跟着变")


func test_meta_screen_passes_the_bounds_check() -> void:
	SaveData.merits = 2000
	await _open_shell()
	shell.show_meta(shell.title_screen)
	await frames(3)
	var issues: Array = UIBoundsValidator.validate_all()
	ok(issues.is_empty(), "养成画面：%s" % UIBoundsValidator.format_issues(issues))
```

#### 修改的文件

共 8 个，用下面的内容**整个替换**原文件（不要手工合并）：

- `scripts/core/save_data.gd`
- `scripts/data/data_registry.gd`
- `scripts/systems/main.gd`
- `scripts/systems/shell.gd`
- `scripts/ui/level_select_screen.gd`
- `scripts/ui/title_screen.gd`
- `scripts/units/hero.gd`
- `tests/check_ui.gd`


##### `scripts/core/save_data.gd`（修改，整文件替换，249 行）

```gdscript
extends Node
## 存档（autoload：SaveData）。记五样：解锁了哪些关和每关的最好成绩、功勋、天赋、装备、英雄。
## 文件是 user:// 下的一个 JSON。读不出来就当新存档；旧版本（PR7 的 1 版）自动补上新字段，不让坏文件卡死游戏。
## 天赋、装备、英雄的价钱和效果在 data/meta.json，这里只管"买了没有、带没带"。
## 测试里改 file_path 指到别的文件，免得把玩家的真存档写了。

const FILE_PATH := "user://war3_like_save.json"
const VERSION := 2
## 第一关永远是开的（关卡配置里 order 最小的那个）
const FIRST_LEVEL := "tutorial"
## 开局就有的英雄
const DEFAULT_HERO := "hu_archmage"
## 已经通关的关再打一遍，功勋只给这么多（三成），免得刷教学关就能买光养成
const REPLAY_MERIT_RATIO := 0.3

var file_path: String = FILE_PATH
var merits: int = 0
var best: Dictionary = {}          # 关卡 key -> {"time": 最快通关秒数, "camps": 最多清营数}
var talents: Dictionary = {}       # 天赋 key -> 等级
var items: Dictionary = {}         # 装备 key -> true（拥有）
var equipped: Array = []           # 开局携带的装备 key，最多 equip_slots 个
var heroes: Dictionary = {}        # 英雄 key -> true（已解锁）
var selected_hero: String = DEFAULT_HERO
var _unlocked: Dictionary = {}     # 关卡 key -> true


func _ready() -> void:
	load_data()


## 从文件读。文件不存在、不是 JSON、版本不认识：都从头开始。
## 版本 1（PR7）的存档只有关卡和功勋：照读，养成部分按新的算
func load_data() -> void:
	_reset_fields()
	if not FileAccess.file_exists(file_path):
		return
	# 用 JSON.parse() 而不是 JSON.parse_string()：读不懂时它只返回错误码，不会往控制台打 ERROR。
	# 这里也不用 push_warning：测试会把它算成错误，而坏存档是允许出现的情况
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(file_path)) != OK:
		print("SaveData: 存档不是 JSON，按新存档处理：%s" % file_path)
		return
	var parsed = json.data
	if not (parsed is Dictionary) or int(parsed.get("version", 0)) < 1 or int(parsed.get("version", 0)) > VERSION:
		print("SaveData: 存档格式不对，按新存档处理：%s" % file_path)
		return
	merits = int(parsed.get("merits", 0))
	best = parsed.get("best", {})
	for key in parsed.get("unlocked", []):
		_unlocked[String(key)] = true
	# 第一关永远是开的：配置改了也不会全锁上
	_unlocked[FIRST_LEVEL] = true
	# ---- PR8 起才有的部分 ----
	var saved_talents = parsed.get("talents", {})
	if saved_talents is Dictionary:
		talents = saved_talents
	for key in parsed.get("items", []):
		items[String(key)] = true
	for key in parsed.get("equipped", []):
		equipped.append(String(key))
	for key in parsed.get("heroes", []):
		heroes[String(key)] = true
	var hero: String = String(parsed.get("selected_hero", DEFAULT_HERO))
	selected_hero = hero if heroes.has(hero) else DEFAULT_HERO
	# 默认英雄永远可用；带的装备不能超过格子数
	heroes[DEFAULT_HERO] = true
	var slots := equip_slot_count()
	while equipped.size() > slots:
		equipped.remove_at(equipped.size() - 1)


func _reset_fields() -> void:
	merits = 0
	best = {}
	talents = {}
	items = {}
	equipped = []
	heroes = {DEFAULT_HERO: true}
	selected_hero = DEFAULT_HERO
	_unlocked = {FIRST_LEVEL: true}


func save_data() -> void:
	var f := FileAccess.open(file_path, FileAccess.WRITE)
	if f == null:
		push_warning("SaveData: 存档写不进去：%s（错误 %d）" % [file_path, FileAccess.get_open_error()])
		return
	f.store_string(JSON.stringify({
		"version": VERSION, "merits": merits, "best": best, "unlocked": _unlocked.keys(),
		"talents": talents, "items": items.keys(), "equipped": equipped,
		"heroes": heroes.keys(), "selected_hero": selected_hero,
	}, "\t"))


# ---------------------------------------------------------------------------
# 关卡
# ---------------------------------------------------------------------------

func is_level_unlocked(level_key: String) -> bool:
	return _unlocked.has(level_key)


## 某关的最好成绩；没通关过返回空字典
func best_result(level_key: String) -> Dictionary:
	var b = best.get(level_key, {})
	return b if b is Dictionary else {}


## 关卡是不是已经通关过
func is_level_cleared(level_key: String) -> bool:
	return not best_result(level_key).is_empty()


## 结算一次：加功勋、记最好成绩、解锁下一关。返回这次拿到的功勋。
## 胜利：通关奖励 + 每个清掉的营地一份；失败：只有营地那份的一半
func record_result(level: Dictionary, victory: bool, seconds: float, camps_cleared: int) -> int:
	var reward: Dictionary = level.get("reward", {})
	var per_camp := int(reward.get("merit_per_camp", 10))
	var gain := camps_cleared * per_camp
	if victory:
		gain += int(reward.get("merit_win", 100))
	var key := String(level.get("key", ""))
	if victory:
		var first_clear := not is_level_cleared(key)
		# 最快的时间、最多的清营数记下来（重复通关也会刷新）
		var record: Dictionary = best_result(key)
		record["time"] = float(record.get("time", INF)) if not first_clear else seconds
		record["time"] = minf(float(record["time"]), seconds)
		record["camps"] = maxi(int(record.get("camps", 0)), camps_cleared)
		best[key] = record
		if not first_clear:
			gain = int(float(gain) * REPLAY_MERIT_RATIO)
		for next_key in level.get("unlocks", []):
			_unlocked[String(next_key)] = true
	else:
		gain = int(float(gain) * 0.5)
	merits += gain
	save_data()
	return gain


# ---------------------------------------------------------------------------
# 天赋
# ---------------------------------------------------------------------------

func talent_level(talent_key: String) -> int:
	return int(talents.get(talent_key, 0))


## 把这一级的天赋升上去要多少功勋；已经满级返回 -1
func talent_cost(talent_key: String) -> int:
	var data: Dictionary = DataRegistry.get_talent(talent_key)
	var level := talent_level(talent_key)
	var costs: Array = data.get("costs", [])
	if level >= int(data.get("max_level", 0)) or level >= costs.size():
		return -1
	return int(costs[level])


## 花功勋升一级天赋。功勋不够或已满级返回 false、什么都不改
func buy_talent(talent_key: String) -> bool:
	var cost := talent_cost(talent_key)
	if cost < 0 or merits < cost:
		return false
	merits -= cost
	talents[talent_key] = talent_level(talent_key) + 1
	save_data()
	return true


# ---------------------------------------------------------------------------
# 装备
# ---------------------------------------------------------------------------

## 每局最多带几件装备
func equip_slot_count() -> int:
	return int(DataRegistry.meta.get("equip_slots", 2))


func owns_item(item_key: String) -> bool:
	return items.has(item_key)


func is_equipped(item_key: String) -> bool:
	return equipped.has(item_key)


## 买一件装备（一次买断，之后每局都可以带）
func buy_item(item_key: String) -> bool:
	if owns_item(item_key):
		return false
	var cost := int(DataRegistry.get_item(item_key).get("cost", 0))
	if merits < cost:
		return false
	merits -= cost
	items[item_key] = true
	save_data()
	return true


## 带上 / 取下一件装备。没买的、或者格子已经满了（要带上时）返回 false
func toggle_equip(item_key: String) -> bool:
	if not owns_item(item_key):
		return false
	if is_equipped(item_key):
		equipped.erase(item_key)
	else:
		if equipped.size() >= equip_slot_count():
			return false
		equipped.append(item_key)
	save_data()
	return true


# ---------------------------------------------------------------------------
# 英雄
# ---------------------------------------------------------------------------

func is_hero_unlocked(hero_key: String) -> bool:
	return heroes.has(hero_key)


func can_unlock_hero(hero_key: String) -> bool:
	return not is_hero_unlocked(hero_key) and merits >= int(DataRegistry.get_hero_meta(hero_key).get("cost", 0))


func unlock_hero(hero_key: String) -> bool:
	if not can_unlock_hero(hero_key):
		return false
	merits -= int(DataRegistry.get_hero_meta(hero_key).get("cost", 0))
	heroes[hero_key] = true
	save_data()
	return true


## 下一局用哪个英雄。没解锁的不能选
func select_hero(hero_key: String) -> bool:
	if not is_hero_unlocked(hero_key):
		return false
	selected_hero = hero_key
	save_data()
	return true


## 清空存档并删掉文件（测试、玩家想重开时用）
func reset() -> void:
	_reset_fields()
	if FileAccess.file_exists(file_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(file_path))
```


##### `scripts/data/data_registry.gd`（修改，整文件替换，235 行）

```gdscript
extends Node
## 数据注册表（autoload：DataRegistry）。启动时把 data/ 下的 JSON 读成内存对象。
## 改数值的流程：改 tools/import_wc3_data.py 里的名单（兵种 / 建筑数值），
## 或 data/constants.json（规则参数）、data/heroes.json 和 data/skills.json（英雄与技能）、
## data/camps.json（中立营地）、data/levels.json（关卡）、data/meta.json（局外养成），
## 然后重跑导入脚本（只有兵种建筑数值需要）、重启游戏。

var units: Dictionary = {}        # key -> UnitStats（含召唤物）
var buildings: Dictionary = {}    # key -> BuildingStats
var heroes: Dictionary = {}       # key -> HeroStats
var skills: Dictionary = {}       # key -> SkillData
var autocast: Dictionary = {}     # key -> 普通单位自动施法的参数
var hero_rules: Dictionary = {}   # heroes.json 里的 rules
var camps: Dictionary = {}        # key -> camps.json 里的营地定义（原始字典）
var maps: Dictionary = {}         # key -> levels.json 里的地图（原始字典）
var levels: Dictionary = {}       # key -> levels.json 里的关卡（原始字典）
var meta: Dictionary = {}         # meta.json 整份
var talents: Dictionary = {}      # key -> 天赋定义
var items: Dictionary = {}        # key -> 装备定义
var meta_heroes: Dictionary = {}  # key -> 英雄在养成里的定义（价钱、介绍）
var constants: Dictionary = {}
var load_errors: PackedStringArray = PackedStringArray()


func _ready() -> void:
	reload_all()


## 读（或重读）全部数据文件。load_errors 非空说明有文件缺失或格式错误
func reload_all() -> void:
	units.clear()
	buildings.clear()
	heroes.clear()
	skills.clear()
	camps.clear()
	maps.clear()
	levels.clear()
	meta.clear()
	talents.clear()
	items.clear()
	meta_heroes.clear()
	load_errors = PackedStringArray()
	constants = _read_json("constants.json")
	DamageTable.load_table(_read_json("damage_table.json"))
	var roster := _read_json("wc3_units_buildings.json")
	for key in roster.get("units", {}):
		units[key] = UnitStats.from_dict(roster["units"][key])
	for key in roster.get("buildings", {}):
		buildings[key] = BuildingStats.from_dict(roster["buildings"][key])
	var hero_doc := _read_json("heroes.json")
	hero_rules = hero_doc.get("rules", {})
	for key in hero_doc.get("heroes", {}):
		heroes[key] = HeroStats.from_dict(hero_doc["heroes"][key])
	var skill_doc := _read_json("skills.json")
	for key in skill_doc.get("skills", {}):
		skills[key] = SkillData.from_dict(skill_doc["skills"][key])
	autocast = skill_doc.get("autocast", {})
	# 召唤物（水元素等）当普通单位数据注册进 units，走同一套生成流程
	for key in skill_doc.get("summons", {}):
		units[key] = UnitStats.from_dict(skill_doc["summons"][key])
	# 中立营地：野怪和援军当普通单位数据注册，营地定义原样存着（跳过 _note 这类说明项）
	var camp_doc := _read_json("camps.json")
	for key in _data_keys(camp_doc.get("creeps", {})):
		units[key] = UnitStats.from_dict(camp_doc["creeps"][key])
	for key in _data_keys(camp_doc.get("units", {})):
		units[key] = UnitStats.from_dict(camp_doc["units"][key])
	camps = camp_doc.get("camps", {})
	# 关卡和地图（PR7）
	var level_doc := _read_json("levels.json")
	maps = level_doc.get("maps", {})
	levels = level_doc.get("levels", {})
	# 局外养成（PR8）：整份原样存着，再整理成三张表
	meta = _read_json("meta.json")
	_index_meta()


func get_unit(key: String) -> UnitStats:
	var stats: UnitStats = units.get(key)
	if stats == null:
		push_error("DataRegistry: 未知的单位 key: %s" % key)
	return stats


func get_building(key: String) -> BuildingStats:
	var stats: BuildingStats = buildings.get(key)
	if stats == null:
		push_error("DataRegistry: 未知的建筑 key: %s" % key)
	return stats


func get_skill(key: String) -> SkillData:
	var data: SkillData = skills.get(key)
	if data == null:
		push_error("DataRegistry: 未知的技能 key: %s" % key)
	return data


## 营地定义（camps.json 里的一项）。key 不存在时记错误并返回 {}
func get_camp(key: String) -> Dictionary:
	var data: Dictionary = camps.get(key, {})
	if data.is_empty():
		push_error("DataRegistry: 未知的营地 key: %s" % key)
	return data


## 全部营地的 key，按 key 排序
func camp_keys() -> Array:
	var result: Array = _data_keys(camps)
	result.sort()
	return result


## 一关的定义（levels.json 里的一项）。key 不存在时记错误并返回 {}
func get_level(key: String) -> Dictionary:
	var data: Dictionary = levels.get(key, {})
	if data.is_empty():
		push_error("DataRegistry: 未知的关卡 key: %s" % key)
	return data


## 一张地图的定义。key 不存在时记错误并返回 {}
func get_map(key: String) -> Dictionary:
	var data: Dictionary = maps.get(key, {})
	if data.is_empty():
		push_error("DataRegistry: 未知的地图 key: %s" % key)
	return data


## 全部关卡的 key，按 order 排
func level_keys() -> Array:
	var ordered: Array = []
	for key in _data_keys(levels):
		ordered.append([int(levels[key].get("order", 0)), key])
	ordered.sort()
	var keys: Array = []
	for item in ordered:
		keys.append(item[1])
	return keys


# ---------------------------------------------------------------------------
# 局外养成（meta.json）
# ---------------------------------------------------------------------------

## 一条天赋的定义。key 不存在返回 {}
func get_talent(talent_key: String) -> Dictionary:
	var data: Dictionary = talents.get(talent_key, {})
	if data.is_empty():
		push_error("DataRegistry: 未知的天赋 key: %s" % talent_key)
	return data


## 一件装备的定义。key 不存在返回 {}
func get_item(item_key: String) -> Dictionary:
	var data: Dictionary = items.get(item_key, {})
	if data.is_empty():
		push_error("DataRegistry: 未知的装备 key: %s" % item_key)
	return data


## 一个英雄在养成里的定义（价钱、介绍）。key 不存在返回 {}
func get_hero_meta(hero_key: String) -> Dictionary:
	var data: Dictionary = meta_heroes.get(hero_key, {})
	if data.is_empty():
		push_error("DataRegistry: 未知的英雄 key: %s" % hero_key)
	return data


## 把 meta.json 的三个列表整理成 key -> 定义
func _index_meta() -> void:
	talents = _index_by_key(meta.get("talents", []))
	items = _index_by_key(meta.get("items", []))
	meta_heroes = _index_by_key(meta.get("heroes", []))


## [{"key": ..., ...}, ...] -> {key: 那一项, ...}，没有 key 的项跳过
static func _index_by_key(list) -> Dictionary:
	var result: Dictionary = {}
	for entry in list:
		if entry is Dictionary and entry.has("key"):
			result[String(entry["key"])] = entry
	return result


## 某势力的战斗单位 key（不含工人、英雄、召唤物），按 key 排序
func fighter_keys(faction: String) -> Array:
	var result: Array = []
	for key in units:
		var s: UnitStats = units[key]
		if s.faction == faction and s.kind == "unit":
			result.append(key)
	result.sort()
	return result


## 读常量，路径用点分隔，例如 const_value("economy.mine_time", 1.0)
func const_value(path: String, default_value = null):
	var node = constants
	for part in path.split("."):
		if node is Dictionary and node.has(part):
			node = node[part]
		else:
			return default_value
	return node


## 某项升级升到 next_level 级（从 1 开始）的花费和耗时。返回 {} 表示没有这一级
func upgrade_level_info(key: String, next_level: int) -> Dictionary:
	var levels: Array = const_value("upgrades.%s.levels" % key, [])
	if next_level < 1 or next_level > levels.size():
		return {}
	return levels[next_level - 1]


## 字典里真正是数据的 key（去掉 _note 这类以下划线开头的说明项）
static func _data_keys(table: Dictionary) -> Array:
	var result: Array = []
	for key in table:
		if not String(key).begins_with("_"):
			result.append(key)
	return result


## 读 data/ 下的一个 JSON 文件。缺失或格式错误时记进 load_errors 并返回 {}
func _read_json(file_name: String) -> Dictionary:
	var path := "res://data/%s" % file_name
	if not FileAccess.file_exists(path):
		load_errors.append("缺少数据文件: %s" % path)
		return {}
	var text := FileAccess.get_file_as_string(path)
	var parsed = JSON.parse_string(text)
	if parsed == null or not (parsed is Dictionary):
		load_errors.append("JSON 解析失败: %s" % path)
		return {}
	return parsed
```


##### `scripts/systems/main.gd`（修改，整文件替换，155 行）

```gdscript
extends Node2D
## 关卡场景。PR7 起由游戏流程壳（shell.gd）在选关之后打开；直接运行本场景、测试、截图时加载 standard 关。
## 这里做四件事：按关卡配置摆出世界、生成英雄、监视胜负、给 HUD 提供状态。
## 镜头、英雄指令、HUD 各是自己的脚本。PR2–PR6 这里是开发地图 + 左上角的调试文字。

const HeroScript := preload("res://scripts/units/hero.gd")
const HeroCommandScript := preload("res://scripts/systems/hero_command.gd")
const LevelBuilder := preload("res://scripts/systems/level_builder.gd")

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


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("debug_grid"):
		ground.toggle_grid()
```


##### `scripts/systems/shell.gd`（修改，整文件替换，144 行）

```gdscript
extends Node
## 游戏流程壳（PR7）：标题 -> 选关 -> 关卡（scenes/main.tscn）-> 结算 -> 选关。
## 关卡场景挂在本节点的 GameHost 下面；各画面画在 Screens 这个 CanvasLayer 上（关卡里的 HUD 在更低的层）。
## 结算和暂停时暂停整棵场景树，所以 Screens 和它的子节点都是 ALWAYS 处理。
## 本场景是工程的启动场景（project.godot 的 run/main_scene）。
## PR8：标题和选关都能进养成画面（meta_screen.gd），养成里选的英雄是下一局用的英雄。

const TitleScreen := preload("res://scripts/ui/title_screen.gd")
const LevelSelectScreen := preload("res://scripts/ui/level_select_screen.gd")
const ResultScreen := preload("res://scripts/ui/result_screen.gd")
const MetaScreen := preload("res://scripts/ui/meta_screen.gd")
const LevelBuilder := preload("res://scripts/systems/level_builder.gd")

## 主基地倒下之后，让玩家看两秒再弹结算
const RESULT_DELAY := 2.0

var current_level_key := ""
var game = null
var title_screen
var select_screen
var result_screen
var meta_screen
var _screen_before_meta = null     # 从哪个画面进的养成，返回时就回哪

@onready var game_host: Node = $GameHost
@onready var screens: CanvasLayer = $Screens


func _ready() -> void:
	screens.process_mode = Node.PROCESS_MODE_ALWAYS
	title_screen = TitleScreen.new()
	title_screen.name = "TitleScreen"
	select_screen = LevelSelectScreen.new()
	select_screen.name = "LevelSelectScreen"
	result_screen = ResultScreen.new()
	result_screen.name = "ResultScreen"
	meta_screen = MetaScreen.new()
	meta_screen.name = "MetaScreen"
	for screen in _all_screens():
		screens.add_child(screen)
	title_screen.start_requested.connect(_go_to_level_select)
	title_screen.meta_requested.connect(show_meta.bind(title_screen))
	select_screen.level_chosen.connect(start_level)
	select_screen.back_requested.connect(_show.bind(title_screen))
	select_screen.meta_requested.connect(show_meta.bind(select_screen))
	result_screen.retry_requested.connect(func() -> void: start_level(current_level_key))
	result_screen.next_requested.connect(_on_next_level)
	result_screen.quit_requested.connect(_quit_to_menu)
	meta_screen.back_requested.connect(_back_from_meta)
	# 养成里买了东西：选关画面上的功勋和英雄名要跟着变
	meta_screen.changed.connect(func() -> void: select_screen.refresh())
	EventBus.level_ended.connect(_on_level_ended)
	EventBus.restart_requested.connect(_restart)
	EventBus.return_to_menu_requested.connect(_quit_to_menu)
	_show(title_screen)


func _all_screens() -> Array:
	return [title_screen, select_screen, result_screen, meta_screen]


## 打开养成画面。from 是进来之前的画面，返回时回到它
func show_meta(from) -> void:
	_screen_before_meta = from
	meta_screen.refresh()
	_show(meta_screen)


func _back_from_meta() -> void:
	var target = _screen_before_meta if _screen_before_meta != null else title_screen
	if target == select_screen:
		select_screen.refresh()
	_show(target)


## 开始一关：清掉上一关，摆新的，生成英雄。之后的胜负由 main.gd 监视并发 EventBus.level_ended
func start_level(level_key: String) -> void:
	current_level_key = level_key
	_clear_game()
	get_tree().paused = false
	game = load("res://scenes/main.tscn").instantiate()
	game.level_key = level_key
	game_host.add_child(game)
	for screen in _all_screens():
		screen.visible = false


## 关卡结束了：记功勋和解锁，等两秒，停住战场，弹结算
func _on_level_ended(result: String) -> void:
	if game == null or not is_instance_valid(game):
		return
	var stats: Dictionary = game.get_result_stats()
	var level: Dictionary = game.level
	var gain: int = SaveData.record_result(level, result == "victory", float(stats.get("time", 0.0)), int(stats.get("camps_cleared", 0)))
	var next_key := _next_level_key(level)
	await get_tree().create_timer(RESULT_DELAY, true, false, true).timeout
	# 等待的这两秒里玩家可能已经退回了菜单
	if game == null or not is_instance_valid(game):
		return
	get_tree().paused = true
	result_screen.show_result(result, stats, gain, level, next_key)
	result_screen.visible = true


func _restart() -> void:
	start_level(current_level_key)


func _on_next_level() -> void:
	start_level(result_screen.next_level_key)


func _quit_to_menu() -> void:
	_clear_game()
	get_tree().paused = false
	select_screen.refresh()
	_show(select_screen)


func _go_to_level_select() -> void:
	select_screen.refresh()
	_show(select_screen)


func _show(screen) -> void:
	for s in _all_screens():
		s.visible = s == screen


func _clear_game() -> void:
	if game != null and is_instance_valid(game):
		game.queue_free()
	game = null
	World.reset()


## 下一关的 key：没有下一关、或者下一关没解锁，返回空串
func _next_level_key(level: Dictionary) -> String:
	var keys: Array = LevelBuilder.level_keys()
	var index := keys.find(String(level.get("key", "")))
	if index < 0 or index + 1 >= keys.size():
		return ""
	var next_key: String = keys[index + 1]
	return next_key if SaveData.is_level_unlocked(next_key) else ""
```


##### `scripts/ui/level_select_screen.gd`（修改，整文件替换，124 行）

```gdscript
extends Control
## 选择关卡（PR7）：每个关卡一张卡片——关名、标签、通关情况、简介、开始按钮。
## 没解锁的关卡卡片变灰、按钮不能点。数据来自 data/levels.json，解锁情况来自 SaveData。
## 每次显示之前调 refresh()，刚通关解锁的下一关才会亮起来。

const UITheme := preload("res://scripts/ui/ui_theme.gd")
const LevelBuilder := preload("res://scripts/systems/level_builder.gd")

signal level_chosen(level_key: String)
signal back_requested
signal meta_requested         # PR8：去养成画面

const CARD_WIDTH := 360.0
const LOCKED := "未解锁"

var _cards: HBoxContainer
var _merit_label: Label


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP


func _ready() -> void:
	theme = UITheme.build()
	var bg := ColorRect.new()
	bg.name = "Background"
	bg.color = Color(0.06, 0.09, 0.05)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var page := MarginContainer.new()
	page.name = "Page"
	page.set_anchors_preset(Control.PRESET_FULL_RECT)
	page.add_theme_constant_override("margin_left", 24)
	page.add_theme_constant_override("margin_right", 24)
	page.add_theme_constant_override("margin_top", 16)
	page.add_theme_constant_override("margin_bottom", 16)
	bg.add_child(page)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 16)
	page.add_child(column)
	# 顶上一行：标题、功勋、返回
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 16)
	column.add_child(header)
	header.add_child(UITheme.label("选择关卡", UITheme.FONT_HUGE, UITheme.COLOR_GOLD))
	_merit_label = UITheme.label("", UITheme.FONT_BODY, UITheme.COLOR_GOLD)
	_merit_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_merit_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header.add_child(_merit_label)
	var meta := UITheme.button("养成", UITheme.FONT_BODY, 80.0)
	meta.name = "MetaButton"
	meta.pressed.connect(func() -> void: meta_requested.emit())
	header.add_child(meta)
	var back := UITheme.button("返回标题", UITheme.FONT_BODY, 120.0)
	back.name = "BackButton"
	back.pressed.connect(func() -> void: back_requested.emit())
	header.add_child(back)
	# 关卡卡片横着排，整排竖直居中
	var cards_center := CenterContainer.new()
	cards_center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	cards_center.mouse_filter = Control.MOUSE_FILTER_PASS
	column.add_child(cards_center)
	_cards = HBoxContainer.new()
	_cards.name = "Cards"
	_cards.add_theme_constant_override("separation", 16)
	cards_center.add_child(_cards)


## 按照 data/levels.json 和存档重画卡片
func refresh() -> void:
	var hero_name := String(DataRegistry.get_hero_meta(SaveData.selected_hero).get("name_cn", SaveData.selected_hero))
	_merit_label.text = "功勋 %d      下一局的英雄：%s" % [SaveData.merits, hero_name]
	for child in _cards.get_children():
		child.queue_free()
	for key in LevelBuilder.level_keys():
		_cards.add_child(_make_card(DataRegistry.get_level(key)))


func _make_card(level: Dictionary) -> Control:
	var key := String(level.get("key", ""))
	var unlocked := SaveData.is_level_unlocked(key)
	var record: Dictionary = SaveData.best_result(key)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(CARD_WIDTH, 380.0)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)
	var title := UITheme.label("第 %d 关 · %s" % [int(level.get("order", 0)), String(level.get("name_cn", ""))], UITheme.FONT_TITLE)
	box.add_child(title)
	var tag := "%s关" % String(level.get("tag", ""))
	if not unlocked:
		tag += "   " + LOCKED
	elif not record.is_empty():
		tag += "   已通关 · 最快 %s" % UITheme.clock(float(record.get("time", 0.0)))
	else:
		tag += "   可挑战"
	box.add_child(UITheme.label(tag, UITheme.FONT_SMALL, UITheme.COLOR_DIM if unlocked else UITheme.COLOR_BAD))
	var desc := UITheme.label(String(level.get("briefing", "")), UITheme.FONT_BODY)
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	desc.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	box.add_child(desc)
	box.add_child(UITheme.label("奖励：通关 %d 功勋，每清一个营地 %d 功勋" % [
		int(level.get("reward", {}).get("merit_win", 0)), int(level.get("reward", {}).get("merit_per_camp", 0))],
		UITheme.FONT_SMALL, UITheme.COLOR_DIM))
	var start := UITheme.button("开始" if unlocked else LOCKED, UITheme.FONT_BODY, 0.0)
	start.disabled = not unlocked
	start.pressed.connect(func() -> void: level_chosen.emit(key))
	box.add_child(start)
	if not unlocked:
		panel.modulate = Color(0.6, 0.6, 0.6)
	return panel


## 某一关卡片的"开始"按钮；测试和截图用
func card_count() -> int:
	var n := 0
	for child in _cards.get_children():
		if not child.is_queued_for_deletion():
			n += 1
	return n
```


##### `scripts/ui/title_screen.gd`（修改，整文件替换，71 行）

```gdscript
extends Control
## 标题画面（PR7）：左边一张英雄图，右边标题、一句话介绍、开始 / 养成 / 退出。
## 养成入口是 PR8 加的。

const UITheme := preload("res://scripts/ui/ui_theme.gd")

signal start_requested
signal meta_requested         # PR8：去养成画面


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP


func _ready() -> void:
	theme = UITheme.build()
	var bg := ColorRect.new()
	bg.name = "Background"
	bg.color = Color(0.06, 0.09, 0.05)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(bg)
	var row := HBoxContainer.new()
	row.name = "Row"
	row.set_anchors_preset(Control.PRESET_FULL_RECT)
	row.offset_left = 80.0
	row.offset_right = -80.0
	row.offset_top = 40.0
	row.offset_bottom = -40.0
	row.add_theme_constant_override("separation", 64)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.add_child(row)
	var picture := TextureRect.new()
	picture.name = "Picture"
	picture.custom_minimum_size = Vector2(420.0, 0.0)
	picture.size_flags_vertical = Control.SIZE_EXPAND_FILL
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	picture.texture = load("res://assets/sprites/units/hu_archmage.png")
	picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(picture)
	var box := VBoxContainer.new()
	box.name = "Menu"
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 12)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(box)
	box.add_child(UITheme.label("War3 Like", UITheme.FONT_HUGE, UITheme.COLOR_GOLD))
	var intro := UITheme.label("只控制一个英雄的 War3 风格小 RTS：打野清营地喂强队友，帮 AI 队友推掉兽族主基地。", UITheme.FONT_BODY, UITheme.COLOR_DIM)
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(intro)
	var start := UITheme.button("开始", UITheme.FONT_TITLE, 240.0)
	start.name = "StartButton"
	start.pressed.connect(func() -> void: start_requested.emit())
	var spacer1 := Control.new()
	spacer1.custom_minimum_size = Vector2(0.0, 16.0)
	spacer1.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(spacer1)
	box.add_child(start)
	var meta := UITheme.button("养成", UITheme.FONT_BODY, 240.0)
	meta.name = "MetaButton"
	meta.pressed.connect(func() -> void: meta_requested.emit())
	box.add_child(meta)
	var quit := UITheme.button("退出", UITheme.FONT_BODY, 240.0)
	quit.name = "QuitButton"
	quit.pressed.connect(func() -> void: get_tree().quit())
	box.add_child(quit)
```


##### `scripts/units/hero.gd`（修改，整文件替换，461 行）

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


##### `tests/check_ui.gd`（修改，整文件替换，75 行）

```gdscript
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
	var shell: Node = (load("res://scenes/shell.tscn") as PackedScene).instantiate()
	root.add_child(shell)
	var problems := 0
	problems += await _check(validator, "title")
	shell._go_to_level_select()
	problems += await _check(validator, "level select")
	# 养成画面：先给够功勋并把第二英雄、几件装备买上，让三种按钮状态都出现
	save.merits = 2000
	shell.show_meta(shell.select_screen)
	await physics_frame
	problems += await _check(validator, "meta screen")
	shell._back_from_meta()
	await physics_frame
	shell.start_level(TUTORIAL)
	problems += await _check(validator, "game hud")
	shell.game.hud.toggle_pause()
	problems += await _check(validator, "pause menu")
	shell.game.hud.toggle_pause()
	await physics_frame
	bus.level_ended.emit("victory")
	for i in 150:      # 结算画面在主基地倒下两秒后出现
		await physics_frame
	problems += await _check(validator, "result")
	# 收尾：别把暂停状态留给下一次运行
	paused = false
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
```


## 6. 操作步骤

1. 按第 3 节新建或替换文件。
2. **先跑一次导入**（新增了脚本）。
3. `tools\verify.bat`：四步全过，界面检查多了一个"meta screen"。
4. 跑一次 12 分钟模拟，确认没变（AI 对 AI 的局里没有玩家英雄，也不带养成）。
5. 带窗口运行游戏，按 7.2 走一遍养成。

## 7. 验证

### 7.1 自动验证

`tools\verify.bat`：

```
== 脚本检查：73 个文件，0 个失败 ==
...
test_meta.gd
test_meta_screen.gd
== 测试结束：运行 191 个，检查 2187 次，失败 0 次，耗时 x.x 秒 ==
[verify] 4/4 UI bounds check
  通过: title
  通过: level select
  通过: meta screen
  通过: game hud
  通过: pause menu
  通过: result
== 界面检查：全部画面没有越界和重叠 ==
[verify] ALL PASSED
```

测试覆盖了什么：

| 文件 | 测什么 |
|---|---|
| `test_meta.gd`（12 项） | 数据读入；新存档只有大法师、什么都没买；天赋按级扣功勋、满级不能再买、买了就存盘；功勋不够买不了；装备买一次买断、带上 / 取下、两格满了第三件带不上、没买的不能带；英雄解锁（不够不行、够了扣 300、不能重复）、选择（没解锁不行）；养成存了再读回来；PR7 的 1 版存档升级；开局应用：勇武 2 级三围各 +4、生命戒指 +150 血、淬毒之刃 +6 攻击、没带的智慧之书不算、开局回满、统御 1 级友军收入 1.1、坚韧 2 级复活 −6 秒；坚韧 3 级 8 秒、再低也不会低于 3 秒；选了山丘之王就生成山丘之王（技能、HUD 跟着换）、选了没解锁的退回大法师；什么都没买时什么都不变 |
| `test_meta_screen.gd`（7 项） | 两个英雄、三个天赋、六件装备都画出来、按钮文字对；功勋不够时按钮灰着并说明；点按钮真的买、画面上的功勋和按钮跟着变、每点一次发一次 `changed`、花的功勋对得上；从画面上解锁和选择英雄；从标题进回标题、从选关进回选关；选关画面上的功勋和英雄名跟着变；画面没有越界和重叠 |

12 分钟模拟和 PR7 完全一样（standard：友方进攻 1 次、敌方 0 次，死亡 63，最大一场交战 7）。

### 7.2 需要人眼确认

带窗口运行游戏：

- [ ] 标题画面多了"养成"按钮，在"开始"和"退出"之间。
- [ ] 点"养成"：三列，顶上"功勋 0"。山丘之王写着"未解锁"、按钮"解锁（300 功勋）"是灰的；三个天赋的"升级"按钮都是灰的；六件装备的"购买"都是灰的。点"返回"回到标题。
- [ ] 先去打一关（教学关 AI 自己 9 分半能赢，跟着走就行），结算拿到 100 以上的功勋，再进养成：现在能点"升级（80 功勋）"了。点一下勇武：功勋少了 80，勇武变成"1 / 3"，按钮变成"升级（160 功勋）"。
- [ ] 买一件"生命戒指"（60）：按钮变成"带上"。点"带上"变"卸下"，顶上那行变成"已带 1 件"。
- [ ] 点"返回"（这次是从选关进的）：选关画面顶上写着新的功勋和"下一局的英雄：大法师"。
- [ ] 开始一关：英雄面板上血条是 650 / 650（450 + 勇武 1 级的 50 + 戒指的 150），不是 450。
- [ ] 功勋够 300 以后回养成解锁山丘之王，点"选择"：按钮变成灰的"下一局就用他"，大法师那边变成"选择"。再开一局：英雄是山丘之王，技能按钮是风暴之锤、雷霆一击、重击、天神下凡。
- [ ] 关掉游戏再打开，进养成：买的都还在。
- [ ] 关闭窗口时控制台没有报错。

## 8. 验收清单

- [ ] `tools\verify.bat` 输出 `ALL PASSED`，73 / 191 / 2187 三个数字对上，界面检查 6 个画面全过
- [ ] 12 分钟模拟 `SIM RESULT: PASS`，统计和 PR7 一样
- [ ] 两份输出里都没有 `SCRIPT ERROR` 或 `ERROR:` 开头的行
- [ ] 7.2 的八条都确认过
- [ ] `tools\verify.bat pr8` 能只跑 PR8 的测试

## 9. 易错点

1. **按钮被点之后不能在它的信号处理里当场释放它。** 报 `Object ... was freed or unreferenced while a signal is being emitted from it`。重画界面时旧控件用 `queue_free()`。
2. **`meta.json` 里的天赋、装备是列表不是字典。** 按各项的 `key` 建索引，别用 `_data_keys()`（它只认字典）。
3. **`Array` 的 `append` 写成 `add_child`** 不会当场报错，编译时才报 `Cannot find member "add_child" in base "Array"`。
4. **从无类型的字典里循环出来的 key 做比较不能 `:=` 推断**（`var selected := SaveData.selected_hero == key`），要标 `bool`。同总纲 9.1 第 1 条。
5. **无类型变量上调用函数要带括号。** `main.ally_player` 是个 Callable。
6. **测试里比较从 JSON 读出来的数组要先转成整数。** `[80.0, 160.0, 280.0]` 和 `[80, 160, 280]` 不相等。
7. **存档被手改过的情况也要能读**：选了没解锁的英雄、带的装备超过格子数——都退回安全值，不要崩。
