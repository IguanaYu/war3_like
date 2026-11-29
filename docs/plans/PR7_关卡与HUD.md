# PR7 关卡与 HUD

> 状态：规格就绪，待执行。规模：大。前置：PR6 已完成并回写 `PROGRESS.md`。
> 这个 PR 有一处**不在文档里的代码**：UI 安全校验插件 `addons/ui_safety/`，要从旧工程复制（第 6 节第 1 步）。

## 1. 目标与边界

到 PR6 为止，游戏只有一张写死的开发地图和左上角几行调试文字。这个 PR 把它变成一个"能从头玩到尾"的游戏。做完后：

- **三关**：`data/levels.json` 里定义教学、标准、Boss 三关。开发地图原样变成"标准关"，数值一个没动。
- **游戏流程**：启动场景换成 `scenes/shell.tscn`：标题 → 选关 → 关卡 → 结算 → 选关。关卡里 Esc 弹暂停菜单（继续 / 重新开始 / 返回关卡选择）。
- **胜负**：敌方主基地倒下算赢，友方主基地倒下算输。结算画面给功勋、记最好成绩、解锁下一关，存进 `user://war3_like_save.json`。
- **HUD**：关名、目标、提示；友军的金木人口、军队状态、营地进度、用时；英雄面板（头像、血 / 法力 / 经验条、Q W E R 四个技能按钮，能点）；左下角小地图，点一下镜头跳过去。
- **界面安全校验**：引入旧工程的 `ui_safety` 插件，`tools\verify.bat` 多了第 4 步，把每个画面扫一遍，越界、重叠、控件太小都算失败。
- **三条规则修复**（做关卡时模拟暴露出来的，见 4.10）：野怪和 AI 的部队互不主动开战，营地留给英雄；军队大脑不再把附近的野怪当成"基地威胁"；主基地被拆后工人不再访问已经释放的节点。
- `tools\verify.bat`：70 个脚本，172 项测试，2056 次检查，5 个画面的界面检查全过；三个关卡各跑一次 12 分钟模拟都 `PASS`。

**没有的东西**：英雄固定是大法师（选英雄是 PR8）；没有局外养成（PR8）；没有特效和音效（PR9）；关卡数值没有校准（PR10）。界面是能用的程度，美观留给你试玩后提。

## 2. 前置与必读

- `docs/plans/00_实施总纲.md` 第 13 节（UI 规则）：做界面之前必须读。
- `docs/decisions/D1_首版范围.md` 的 D12（胜负）、D15（敌方 AI）。
- 通读 `scripts/systems/level_builder.gd` 和 `scripts/systems/main.gd`：这个 PR 把这两个文件整个重写了，先知道它们原来干什么。
- `scripts/ai/army_brain.gd` 的 `_threat_point()`、`_enter_attack()`。

## 3. 文件清单

新建：

- `data/levels.json`
- `scripts/core/save_data.gd`
- `scripts/systems/shell.gd`
- `scripts/ui/hud.gd`
- `scripts/ui/level_select_screen.gd`
- `scripts/ui/minimap.gd`
- `scripts/ui/pause_menu.gd`
- `scripts/ui/result_screen.gd`
- `scripts/ui/skill_button.gd`
- `scripts/ui/stat_bar.gd`
- `scripts/ui/title_screen.gd`
- `scripts/ui/ui_theme.gd`
- `scenes/shell.tscn`
- `tests/cases/pr7/test_hud.gd`
- `tests/cases/pr7/test_levels.gd`
- `tests/cases/pr7/test_save_data.gd`
- `tests/check_ui.gd`

修改（整文件替换）：

- `project.godot`
- `scripts/ai/army_brain.gd`
- `scripts/ai/faction_ai.gd`
- `scripts/core/event_bus.gd`
- `scripts/data/data_registry.gd`
- `scripts/systems/camp.gd`
- `scripts/systems/hero_command.gd`
- `scripts/systems/level_builder.gd`
- `scripts/systems/main.gd`
- `scripts/systems/sim_ai_vs_ai.gd`
- `scripts/units/unit.gd`
- `scripts/units/worker.gd`
- `scenes/main.tscn`
- `tools/verify.bat`
- `tests/cases/pr5/test_hero_command.gd`
- `tests/cases/pr6/test_camps.gd`

三处说明：

- `addons/ui_safety/` 下的 5 个文件**不在第 5 节里**。它们是你自己的旧工程 `E:\godot\rts\godot-ui-safety`（MIT 许可）里的插件，原样复制过来，不要改。第 6 节第 1 步有命令。
- `tests/cases/pr5/test_hero_command.gd` 和 `tests/cases/pr6/test_camps.gd` 是旧测试：前者的"主场景显示英雄面板"从查调试文字改成查 HUD，后者的"守卫追击"改成用英雄引怪（AI 的步兵走近营地不会被打了）。这是这个 PR 改动旧测试的地方。
- `tools/verify.bat` 从三步变成四步。

## 4. 设计

### 4.1 关卡配置：`data/levels.json`

两个部分：`maps`（地图）和 `levels`（关卡）。

**地图**只写友方这一侧（左下），敌方那一侧是它绕地图中心转 180 度的镜像——和原来 `level_builder.gd` 的做法一样。字段：`cells`（格子数）、`ally_hall` / `ally_mine`（格子矩形 `x y w h`）、`ally_rally`（像素）、`hero_spawn`（像素）、`ally_trees`（格子列表）、`rocks`（格子矩形列表，中部的障碍）、`middle_trees`（格子列表）。岩石和中部的树照样"摆一份再摆镜像，先去重"。

两张地图：`field`（边境旷野，就是开发地图）和 `pass`（破碎隘口，基地一样，中部多了三块岩石把路收窄）。

**关卡**引用一张地图，加上营地、双方的开局资源和 AI 参数、奖励：

| 字段 | 含义 |
|---|---|
| `order` / `name_cn` / `tag` | 第几关、名字、标签 |
| `briefing` / `objective` | 开局显示在左上角的简介；一直显示的目标 |
| `map` | 用哪张地图 |
| `camps` | `[{"key": 营地, "pos": [x, y]}, ...]`，只写友方这一侧，敌方那侧自动镜像 |
| `sides.ally` / `sides.enemy` | `start_gold`、`start_lumber`、`income_mult`，以及 `ai`（势力 AI 的参数覆盖）和 `army`（军队大脑的参数覆盖） |
| `reward` | `merit_win` 通关功勋、`merit_per_camp` 每清一个营地的功勋 |
| `unlocks` | 通关后解锁哪些关 |

### 4.2 三关

| 关 | 地图 | 营地 | 敌方 | 奖励 |
|---|---|---|---|---|
| 1 初到边境（教学） | 旷野 | 豺狼人营地、古老废墟（各 2 个，共 4） | 收入八成；一本兵力上限 10；要 14 个兵才进攻；7 分钟才开始升二本 | 通关 100，每营地 10 |
| 2 边境拉锯（标准） | 旷野 | 四类各 2 个，共 8 | 和原来一样 | 通关 150，每营地 10 |
| 3 破碎隘口（Boss） | 隘口 | 四类各 2 个，共 8 | 开局 800 金、收入 1.35 倍、14 个农民、思考更快；5 个兵就出击、二本后 10 个；友方收入 1.1 倍、开局 600 金 | 通关 250，每营地 15 |

AI 对 AI 的模拟里：教学关友方 9 分半推掉敌方主基地；标准关和原来一样是拉锯；Boss 关双方各进攻一两次、12 分钟死了 72 个单位，是三关里打得最凶的。有玩家英雄在的局面会不一样，数值留给 PR10。

**营地的位置有两条硬要求**，测试会把三个关卡都查一遍：离六条行军路线（两个基地、两个集结点两两之间的路）至少 450 像素；彼此至少 450 像素。

### 4.3 关卡搭建：`level_builder.gd`

- `build_level(key)`：读配置 → `World.reset()` → `GameClock.reset()`（关卡从第 0 秒开始计时）→ 摆岩石、中部的树 → 摆两个基地 → 摆营地和镜像。返回 `{"ally", "enemy", "camps", "level", "hero_spawn"}`。
- `level_keys()`：按 `order` 排好的关卡 key。
- `build_dev_level()` 还在，只是 `build_level("standard")` 的别名，旧测试不用改。
- `place_base()` 多了三个参数：收入倍率、`ai` 覆盖、`army` 覆盖。

### 4.4 AI 参数覆盖

势力 AI 和军队大脑各加了 `apply_overrides(字典)`，在加进场景树**之后**调用（`_ready()` 先把 `constants.json` 的默认值填好）。能覆盖的参数按类型分列在两个脚本的 `INT_FIELDS` / `FLOAT_FIELDS` 里，写了不认识的参数会 `push_warning`。

势力 AI 把兵力上限拆成 `army_cap_t1` / `army_cap_t2` 两个常驻字段，升二本时用 `army_cap_t2`（以前是现查 `constants.json`，覆盖不了）。

### 4.5 游戏流程壳：`shell.gd`

`scenes/shell.tscn` 是启动场景（`project.godot` 的 `run/main_scene`）。根节点挂 `shell.gd`，下面两个子节点：`GameHost`（关卡场景挂在这下面）和 `Screens`（一个 CanvasLayer，layer 20，各画面画在这上面；关卡自己的 HUD 在 layer 10）。

| 画面 | 做什么 |
|---|---|
| 标题 `title_screen.gd` | 英雄图、标题、一句话介绍、开始、退出 |
| 选关 `level_select_screen.gd` | 每关一张卡片：关名、标签、通关情况、简介、奖励、开始按钮。没解锁的卡片变灰。每次显示前 `refresh()` |
| 关卡 `scenes/main.tscn` | PR2–PR6 的那个场景，加上 HUD |
| 结算 `result_screen.gd` | 胜利 / 失败、用时、英雄等级和击杀、清掉的营地、拿到的功勋；下一关 / 再来一次 / 返回关卡选择 |

流程靠 `EventBus` 串起来：

```
选关点"开始" → shell.start_level(key) → 生成关卡场景
main.gd 每 0.5 秒看一次主基地 → 哪边倒了 → EventBus.level_ended("victory" / "defeat")
shell 记功勋和解锁 → 等 2 秒（让玩家看基地倒下）→ 暂停整棵场景树 → 弹结算
  下一关 / 再来一次 → start_level(...)      返回关卡选择 → 释放关卡、World.reset()、解除暂停
关卡里 Esc → 暂停菜单：继续 / 重新开始（EventBus.restart_requested）/ 返回关卡选择（EventBus.return_to_menu_requested）
```

暂停用的是 `get_tree().paused = true`：单位和游戏时钟都停，菜单所在的节点设成 `PROCESS_MODE_ALWAYS` 照常响应。

### 4.6 关卡场景：`main.gd`

`@export var level_key`：空 = standard。所以直接运行 `main.tscn`、截图工具、旧测试都不用改。

| 接口 | 用途 |
|---|---|
| `ally_player()`、`side("ally" / "enemy")` | HUD 取状态 |
| `camps_cleared_by(势力)` | 某一方清了几个营地 |
| `ended` | 已经分出胜负 |
| `get_result_stats()` | 结算要的数字：用时、英雄名字和等级、英雄击杀、清掉的营地、营地总数 |

### 4.7 存档：`save_data.gd`（autoload `SaveData`）

文件 `user://war3_like_save.json`，JSON。这个版本（`version: 1`）记四样：功勋、每关最好成绩（最快用时、最多清营）、解锁的关卡。读不出来、不是 JSON、版本不对，都当新存档，不让坏文件卡死游戏。

`record_result(关卡, 是否胜利, 用时, 清营数)` 结算一次：

- 胜利：`merit_win + 清营数 × merit_per_camp`；记最好成绩；解锁 `unlocks` 里的关。**已经通关的关再赢一次只给三成**，免得刷教学关。
- 失败：只有营地那部分的一半，不解锁。
- 第一关永远是开的。

测试里把 `SaveData.file_path` 指到别的文件，别把玩家的真存档写了。

### 4.8 HUD：`hud.gd`

挂在 `scenes/main.tscn` 的 `Hud`（CanvasLayer，layer 10）上。所有控件在 `_ready()` 里用代码建，外观走 `ui_theme.gd`。

```
┌──────────────────────────────────────────────────────────────────┐
│ 第 2 关 · 边境拉锯                    金 500  木 150  人口 10 / 12 │
│ 目标：推掉右上角的兽族主基地…          队友  军队 集结0 人          │
│ >> 提示（队友回应、学会技能、清掉营地…） 营地 已清 0 / 8（还没清）   │
│                                        0:00                       │
│                                                                  │
│                              （战场）                             │
│                                                                  │
│ ┌──────────┐        ┌────────────────────────────────────┐       │
│ │ 小地图    │        │ 头像 大法师 Lv1 有 1 个技能点…  Q W E R │  右键移动 · A 攻击移动 · QWER 技能 │
│ │ 200 x 150 │        │      ████ 450/450  血               │  Alt+左键 进攻 · Alt+右键 防守     │
│ └──────────┘        │      ████ 405/405  法力               │  Esc 菜单 · 空格 回到英雄          │
│                     │      ▬▬▬▬ 经验                        │       │
│                     └────────────────────────────────────┘       │
└──────────────────────────────────────────────────────────────────┘
```

| 部件 | 文件 | 要点 |
|---|---|---|
| 外观 | `ui_theme.gd` | 字号只用 13 / 14 / 16 / 18 / 22，间距 4 的倍数。`build()` 出主题，`label()`、`button()`、`anchor()` 是常用控件 |
| 血条等 | `stat_bar.gd` | 自己画的条，`set_value(值, 上限)` |
| 技能按钮 | `skill_button.gd` | 三行字（按键、名字、等级），冷却时从下往上退一层暗色并显示剩余秒数，没学的变灰。左键 = 按一下技能键，右键 = 升一级 |
| 小地图 | `minimap.gd` | 每 0.2 秒重画：资源、建筑、单位（友蓝敌红野怪黄，英雄白点）、营地、镜头框。左键点一下发 `clicked(世界坐标)` |
| 暂停菜单 | `pause_menu.gd` | 半透明遮罩 + 居中面板，`open()` 时暂停场景树 |
| 提示 | `hud.show_alert()` | 接 `EventBus.alert`，停 5 秒 |

**Esc 的分工**：正在选技能目标（或攻击移动）时按 Esc 只取消这个，不弹菜单。做法是 `hero_command` 在 `_unhandled_input` 里判断自己在选目标就吞掉这一下；它排在场景树的最后（`Hud` 之后），会先收到。已经分出胜负的那两秒里 Esc 也不弹菜单。

### 4.9 界面安全校验

`addons/ui_safety/runtime/ui_bounds_validator.gd` 注册成 autoload `UIBoundsValidator`。`validate_all()` 遍历主视口里所有显示中的 `Control`，报三类问题：`OUT_OF_BOUNDS`（越出 1280×720）、`OVERLAP`（同级重叠）、`SIZE_TOO_SMALL`（比自己的最小尺寸还小）。

- `tests/check_ui.gd`：`verify.bat` 的第 4 步。打开壳，依次走到标题、选关、关卡、暂停、结算，每个画面扫一遍，有问题就退出码 1。
- 游戏里按 **F3** 把所有控件的框画出来（绿正常、红越界、黄重叠、蓝太小），F4 看鼠标下是哪个控件，F5 在控制台列出问题。
- 装饰性的叠放（背景上放内容）用"一个把另一个完全包住"的写法就不会报重叠。

### 4.10 三条规则修复

做关卡配置、把模拟跑在三关上时暴露出来的，都改在这个 PR 里：

1. **野怪和 AI 的部队互不主动开战。** 原来营地在行军路线 450 像素外也挡不住打红了眼的部队：一场会战打偏一点，就有单位和守卫缠上，营地被 AI 顺手清了。现在 `unit.gd` 的自动索敌加了一条规则：野怪只主动打英雄和召唤物，其余单位不主动打野怪（`_may_auto_acquire()`）；被打了照样还手（`take_damage()` 里补的）。**玩家把进攻信号点在营地上（320 像素内）就是"点名"**：军队大脑调 `camp.provoke()`，守卫被标记 `provoked`，之后和谁都打——所以"Alt+左键 让队友帮忙清营"仍然成立。
2. **军队大脑不把野怪当基地威胁。** Boss 关的敌方基地 550 像素内有一个营地，大脑一直处于"防守"状态去打营地。`_threat_point()` 现在跳过野怪阵营的单位。
3. **主基地被拆后工人访问已释放的节点。** `worker.gd` 的 `_head_home()`：采集途中主基地没了，`depot` 已释放，原来直接调它的 `approach_point()`，模拟里刷了报错。现在先 `_depot_gone()` 再换一个，一个都没有就带着资源原地等。

模拟的断言也跟着调了两处，让它能在三关上都成立：人口建筑被拆过的一方的"人口超上限"只打印不算失败；"没人管的工地"改成连续 30 秒没人管才算（打仗时建造者刚被打死、几秒后有人补上是正常的）。另外主基地被拆之后不再查"卡在赶路"——对局已经分出胜负了。

### 4.11 `project.godot` 的改动

启动场景改成 `res://scenes/shell.tscn`；autoload 多了 `SaveData` 和 `UIBoundsValidator`（排在 `PathGrid` 之后）；启用插件 `res://addons/ui_safety/plugin.cfg`。

## 5. 代码

#### 新建的文件

共 17 个，全部原样录入：

- `data/levels.json`
- `scripts/core/save_data.gd`
- `scripts/systems/shell.gd`
- `scripts/ui/hud.gd`
- `scripts/ui/level_select_screen.gd`
- `scripts/ui/minimap.gd`
- `scripts/ui/pause_menu.gd`
- `scripts/ui/result_screen.gd`
- `scripts/ui/skill_button.gd`
- `scripts/ui/stat_bar.gd`
- `scripts/ui/title_screen.gd`
- `scripts/ui/ui_theme.gd`
- `scenes/shell.tscn`
- `tests/cases/pr7/test_hud.gd`
- `tests/cases/pr7/test_levels.gd`
- `tests/cases/pr7/test_save_data.gd`
- `tests/check_ui.gd`


##### `data/levels.json`（新建，118 行）

```json
{
 "_note": "关卡配置。每个关卡 = 一张地图（maps 里的 key）+ 营地 + 双方的开局资源和 AI 参数 + 奖励。地图只写友方这一侧（左下），敌方那一侧是它绕地图中心旋转 180 度的镜像。格子坐标 32 像素一格。",
 "maps": {
  "field": {
   "name_cn": "边境旷野",
   "cells": [80, 60],
   "ally_hall": [8, 44, 4, 4],
   "ally_mine": [3, 54, 3, 3],
   "ally_rally": [900, 1150],
   "hero_spawn": [560, 1330],
   "ally_trees": [
    [2, 37], [4, 37], [6, 38], [3, 39], [5, 40], [7, 40],
    [2, 41], [4, 42], [6, 42], [3, 43], [5, 38], [7, 37],
    [2, 39], [6, 41], [4, 40], [8, 38], [9, 41], [2, 44],
    [13, 50], [15, 51], [17, 50], [14, 54], [16, 55], [18, 53],
    [20, 50], [19, 56], [13, 57], [15, 58], [21, 53], [12, 52]
   ],
   "rocks": [
    [36, 27, 4, 2], [40, 31, 4, 2],
    [45, 31, 3, 3], [32, 26, 3, 3],
    [31, 34, 2, 2], [48, 25, 2, 2],
    [50, 24, 2, 3], [29, 33, 2, 3]
   ],
   "middle_trees": [
    [22, 18], [23, 18], [22, 19], [25, 20], [24, 22],
    [57, 41], [56, 41], [57, 40], [54, 39], [55, 37],
    [38, 44], [39, 45], [41, 44], [38, 15], [39, 14], [41, 15]
   ]
  },
  "pass": {
   "name_cn": "破碎隘口",
   "cells": [80, 60],
   "ally_hall": [8, 44, 4, 4],
   "ally_mine": [3, 54, 3, 3],
   "ally_rally": [900, 1150],
   "hero_spawn": [560, 1330],
   "ally_trees": [
    [2, 37], [4, 37], [6, 38], [3, 39], [5, 40], [7, 40],
    [2, 41], [4, 42], [6, 42], [3, 43], [5, 38], [7, 37],
    [2, 39], [6, 41], [4, 40], [8, 38], [9, 41], [2, 44],
    [13, 50], [15, 51], [17, 50], [14, 54], [16, 55], [18, 53],
    [20, 50], [19, 56], [13, 57], [15, 58], [21, 53], [12, 52]
   ],
   "rocks": [
    [36, 27, 4, 2], [40, 31, 4, 2],
    [45, 31, 3, 3], [32, 26, 3, 3],
    [31, 34, 2, 2], [48, 25, 2, 2],
    [50, 24, 2, 3], [29, 33, 2, 3],
    [38, 21, 3, 3], [44, 19, 3, 2], [27, 31, 2, 3]
   ],
   "middle_trees": [
    [22, 18], [23, 18], [22, 19], [25, 20], [24, 22],
    [57, 41], [56, 41], [57, 40], [54, 39], [55, 37],
    [38, 44], [39, 45], [41, 44], [38, 15], [39, 14], [41, 15]
   ]
  }
 },
 "levels": {
  "_note": "sides.X.ai 是势力 AI 的参数覆盖（target_workers、gold_workers、tier2_minute、army_cap_t1、army_cap_t2、think_interval），sides.X.army 是军队大脑的参数覆盖（attack_size、attack_size_t2、retreat_ratio、defend_radius 等）。没写的用 data/constants.json 里的默认值",
  "tutorial": {
   "key": "tutorial", "order": 1, "name_cn": "初到边境", "tag": "教学", "map": "field",
   "briefing": "你只控制英雄。右键移动，Q W E R 学和放技能。友军会自己采集、造兵、出击；Alt+左键 让它进攻某处，Alt+右键 让它回防。先清掉附近的营地给队友换好处，再一起推掉右上角的兽族主基地。",
   "objective": "和友军一起推掉右上角的兽族主基地",
   "camps": [
    {"key": "gnoll_camp", "pos": [640, 520]},
    {"key": "ruin", "pos": [200, 700]}
   ],
   "sides": {
    "ally": {"start_gold": 500, "start_lumber": 150, "income_mult": 1.0},
    "enemy": {
     "start_gold": 500, "start_lumber": 150, "income_mult": 0.8,
     "ai": {"tier2_minute": 7.0, "army_cap_t1": 10},
     "army": {"attack_size": 14, "attack_size_t2": 16, "retreat_ratio": 0.5}
    }
   },
   "reward": {"merit_win": 100, "merit_per_camp": 10},
   "unlocks": ["standard"]
  },
  "standard": {
   "key": "standard", "order": 2, "name_cn": "边境拉锯", "tag": "标准", "map": "field",
   "briefing": "双方势均力敌。四类营地各有两个：经济、援军、科技、首领。清掉哪一半、什么时候清，决定了友军能不能先一步压过去。",
   "objective": "推掉右上角的兽族主基地，别让友军主基地（左下）被拆",
   "camps": [
    {"key": "gnoll_camp", "pos": [640, 520]},
    {"key": "ruin", "pos": [200, 700]},
    {"key": "boss_camp", "pos": [260, 230]},
    {"key": "troll_tribe", "pos": [1280, 250]}
   ],
   "sides": {
    "ally": {"start_gold": 500, "start_lumber": 150, "income_mult": 1.0},
    "enemy": {"start_gold": 500, "start_lumber": 150, "income_mult": 1.0}
   },
   "reward": {"merit_win": 150, "merit_per_camp": 10},
   "unlocks": ["boss"]
  },
  "boss": {
   "key": "boss", "order": 3, "name_cn": "破碎隘口", "tag": "Boss", "map": "pass",
   "briefing": "兽族主力守在隘口后面，钱多、兵多、出手更狠。靠清营地把友军喂强，守住左下的基地，再从隘口打过去。",
   "objective": "顶住兽族的攻势，推掉右上角的兽族主基地",
   "camps": [
    {"key": "gnoll_camp", "pos": [640, 520]},
    {"key": "ruin", "pos": [120, 960]},
    {"key": "boss_camp", "pos": [260, 230]},
    {"key": "troll_tribe", "pos": [1280, 250]}
   ],
   "sides": {
    "ally": {"start_gold": 600, "start_lumber": 200, "income_mult": 1.1},
    "enemy": {
     "start_gold": 800, "start_lumber": 200, "income_mult": 1.35,
     "ai": {"target_workers": 14, "gold_workers": 6, "tier2_minute": 4.0, "food_margin": 10, "army_cap_t1": 16, "army_cap_t2": 30, "think_interval": 1.6},
     "army": {"attack_size": 5, "attack_size_t2": 10, "retreat_ratio": 0.25, "defend_radius": 800}
    }
   },
   "reward": {"merit_win": 250, "merit_per_camp": 15},
   "unlocks": []
  }
 }
}
```


##### `scripts/core/save_data.gd`（新建，110 行）

```gdscript
extends Node
## 存档（autoload：SaveData）。记三样：解锁了哪些关、每关的最好成绩、功勋。
## 文件是 user:// 下的一个 JSON。读不出来或版本不对就当新存档，不让坏文件卡死游戏。
## PR8 会往里加天赋、装备、英雄解锁。
## 测试里改 file_path 指到别的文件，免得把玩家的真存档写了。

const FILE_PATH := "user://war3_like_save.json"
const VERSION := 1
## 第一关永远是开的（关卡配置里 order 最小的那个）
const FIRST_LEVEL := "tutorial"
## 已经通关的关再打一遍，功勋只给这么多（三成），免得刷教学关就能买光养成
const REPLAY_MERIT_RATIO := 0.3

var file_path: String = FILE_PATH
var merits: int = 0
var best: Dictionary = {}          # 关卡 key -> {"time": 最快通关秒数, "camps": 最多清营数}
var _unlocked: Dictionary = {}     # 关卡 key -> true


func _ready() -> void:
	load_data()


## 从文件读。文件不存在、不是 JSON、版本不对：都从头开始
func load_data() -> void:
	merits = 0
	best = {}
	_unlocked.clear()
	_unlocked[FIRST_LEVEL] = true
	if not FileAccess.file_exists(file_path):
		return
	# 用 JSON.parse() 而不是 JSON.parse_string()：读不懂时它只返回错误码，不会往控制台打 ERROR。
	# 这里也不用 push_warning：测试会把它算成错误，而坏存档是允许出现的情况
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(file_path)) != OK:
		print("SaveData: 存档不是 JSON，按新存档处理：%s" % file_path)
		return
	var parsed = json.data
	if not (parsed is Dictionary) or int(parsed.get("version", 0)) != VERSION:
		print("SaveData: 存档格式不对，按新存档处理：%s" % file_path)
		return
	merits = int(parsed.get("merits", 0))
	best = parsed.get("best", {})
	for key in parsed.get("unlocked", []):
		_unlocked[String(key)] = true
	# 第一关永远是开的：配置改了也不会全锁上
	_unlocked[FIRST_LEVEL] = true


func save_data() -> void:
	var f := FileAccess.open(file_path, FileAccess.WRITE)
	if f == null:
		push_warning("SaveData: 存档写不进去：%s（错误 %d）" % [file_path, FileAccess.get_open_error()])
		return
	f.store_string(JSON.stringify({
		"version": VERSION, "merits": merits, "best": best, "unlocked": _unlocked.keys(),
	}, "\t"))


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


## 清空存档并删掉文件（测试、玩家想重开时用）
func reset() -> void:
	merits = 0
	best = {}
	_unlocked.clear()
	_unlocked[FIRST_LEVEL] = true
	if FileAccess.file_exists(file_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(file_path))
```


##### `scripts/systems/shell.gd`（新建，115 行）

```gdscript
extends Node
## 游戏流程壳（PR7）：标题 -> 选关 -> 关卡（scenes/main.tscn）-> 结算 -> 选关。
## 关卡场景挂在本节点的 GameHost 下面；各画面画在 Screens 这个 CanvasLayer 上（关卡里的 HUD 在更低的层）。
## 结算和暂停时暂停整棵场景树，所以 Screens 和它的子节点都是 ALWAYS 处理。
## 本场景是工程的启动场景（project.godot 的 run/main_scene）。

const TitleScreen := preload("res://scripts/ui/title_screen.gd")
const LevelSelectScreen := preload("res://scripts/ui/level_select_screen.gd")
const ResultScreen := preload("res://scripts/ui/result_screen.gd")
const LevelBuilder := preload("res://scripts/systems/level_builder.gd")

## 主基地倒下之后，让玩家看两秒再弹结算
const RESULT_DELAY := 2.0

var current_level_key := ""
var game = null
var title_screen
var select_screen
var result_screen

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
	for screen in [title_screen, select_screen, result_screen]:
		screens.add_child(screen)
	title_screen.start_requested.connect(_go_to_level_select)
	select_screen.level_chosen.connect(start_level)
	select_screen.back_requested.connect(_show.bind(title_screen))
	result_screen.retry_requested.connect(func() -> void: start_level(current_level_key))
	result_screen.next_requested.connect(_on_next_level)
	result_screen.quit_requested.connect(_quit_to_menu)
	EventBus.level_ended.connect(_on_level_ended)
	EventBus.restart_requested.connect(_restart)
	EventBus.return_to_menu_requested.connect(_quit_to_menu)
	_show(title_screen)


## 开始一关：清掉上一关，摆新的，生成英雄。之后的胜负由 main.gd 监视并发 EventBus.level_ended
func start_level(level_key: String) -> void:
	current_level_key = level_key
	_clear_game()
	get_tree().paused = false
	game = load("res://scenes/main.tscn").instantiate()
	game.level_key = level_key
	game_host.add_child(game)
	for screen in [title_screen, select_screen, result_screen]:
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
	for s in [title_screen, select_screen, result_screen]:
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


##### `scripts/ui/hud.gd`（新建，293 行）

```gdscript
extends CanvasLayer
## 关卡里的 HUD（PR7）。只读状态、不直接发游戏指令：
##   左上   关名、目标、提示（队友回应、学会技能、清掉营地……停 5 秒）
##   右上   友军的金木人口、队友的军队状态、营地进度、用时
##   底中   英雄面板：头像、名字等级、血 / 法力 / 经验条、Q W E R 四个技能按钮
##   左下   小地图
##   右下   按键提示
##   Esc    暂停菜单
## 技能按钮转给 hero_command，暂停菜单的"重新开始 / 返回"发 EventBus 信号，由 shell.gd 处理。
## 所有控件在 _ready 里用代码建，外观统一走 ui_theme.gd。

const UITheme := preload("res://scripts/ui/ui_theme.gd")
const StatBar := preload("res://scripts/ui/stat_bar.gd")
const SkillButton := preload("res://scripts/ui/skill_button.gd")
const Minimap := preload("res://scripts/ui/minimap.gd")
const PauseMenu := preload("res://scripts/ui/pause_menu.gd")

const ALERT_SECONDS := 5.0
const SKILL_KEYS := ["Q", "W", "E", "R"]
const KIND_NAMES := {"economy": "经济", "reinforce": "援军", "tech": "科技", "boss": "首领"}

var main: Node                       # 关卡场景（main.gd）
var level_label: Label
var objective_label: Label
var alert_label: Label
var resource_label: Label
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
var minimap: Minimap
var pause_menu: PauseMenu

var _alert_until: float = -1.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()
	EventBus.alert.connect(show_alert)
	pause_menu.resumed.connect(func() -> void: pass)
	pause_menu.restart_requested.connect(func() -> void: EventBus.restart_requested.emit())
	pause_menu.quit_requested.connect(func() -> void: EventBus.return_to_menu_requested.emit())


## 关卡场景生成英雄之后调用一次
func setup(game: Node) -> void:
	main = game
	var hero = game.hero
	for i in skill_buttons.size():
		skill_buttons[i].bind(hero, game.hero_command)
	var sprite: String = hero.stats.sprite
	portrait.texture = load(sprite) if ResourceLoader.exists(sprite) else null
	minimap.setup(game.camera)
	minimap.clicked.connect(func(world_pos: Vector2) -> void: game.camera.jump_to(world_pos))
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
	# 退出关卡时世界先被清空、关卡场景帧末才释放：这一帧里军队大脑已经没了
	var army = side.get("army")
	team_label.text = "队友  " + (String(army.status_line()) if army != null and is_instance_valid(army) else "")
	camp_label.text = "营地 已清 %d / %d（%s）" % [main.camps_cleared_by(ally), World.camps.size(), _camp_kinds_text(ally)]
	time_label.text = UITheme.clock(GameClock.now)
	_refresh_hero(hero)
	if _alert_until >= 0.0 and GameClock.now >= _alert_until:
		_alert_until = -1.0
		alert_label.text = ""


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


## 友方清掉的营地按类型汇总，没清返回"还没清"
func _camp_kinds_text(ally: PlayerState) -> String:
	var got := {}
	for camp in World.camps:
		if is_instance_valid(camp) and camp.is_captured and camp.captured_by == ally:
			got[camp.kind] = int(got.get(camp.kind, 0)) + 1
	if got.is_empty():
		return "还没清"
	var parts: Array[String] = []
	for kind in ["economy", "reinforce", "tech", "boss"]:
		if got.has(kind):
			parts.append("%s %d" % [KIND_NAMES.get(kind, kind), got[kind]])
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


## 选技能目标时按 Esc 是"取消"，不弹菜单。hero_command 排在场景树后面，会先收到这一下并吞掉。
## 已经分出胜负的两秒里也不弹：结算画面马上就来
func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("pause"):
		if main != null and is_instance_valid(main) and main.ended:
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
	alert_label.custom_minimum_size = Vector2(640.0, 76.0)
	alert_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	top_left.add_child(alert_label)

	# 右上：友军资源、军队、营地、时间
	var top_right := VBoxContainer.new()
	top_right.name = "TopRight"
	UITheme.anchor(top_right, 1.0, 0.0, Vector2(-8.0, 8.0))
	top_right.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	top_right.alignment = BoxContainer.ALIGNMENT_BEGIN
	root.add_child(top_right)
	resource_label = _right_label(top_right, UITheme.FONT_BODY)
	team_label = _right_label(top_right, UITheme.FONT_BODY)
	camp_label = _right_label(top_right, UITheme.FONT_BODY)
	time_label = _right_label(top_right, UITheme.FONT_SMALL, UITheme.COLOR_DIM)

	# 底中：英雄面板
	var panel := PanelContainer.new()
	panel.name = "HeroPanel"
	panel.anchor_left = 0.5
	panel.anchor_right = 0.5
	panel.anchor_top = 1.0
	panel.anchor_bottom = 1.0
	panel.offset_left = -300.0
	panel.offset_right = 300.0
	panel.offset_top = -100.0
	panel.offset_bottom = -8.0
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	root.add_child(panel)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	panel.add_child(row)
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

	# 暂停菜单
	pause_menu = PauseMenu.new()
	pause_menu.name = "PauseMenu"
	root.add_child(pause_menu)


func _right_label(parent: Control, font_size: int, color: Color = UITheme.COLOR_TEXT) -> Label:
	var l := UITheme.label("", font_size, color)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(l)
	return l
```


##### `scripts/ui/level_select_screen.gd`（新建，118 行）

```gdscript
extends Control
## 选择关卡（PR7）：每个关卡一张卡片——关名、标签、通关情况、简介、开始按钮。
## 没解锁的关卡卡片变灰、按钮不能点。数据来自 data/levels.json，解锁情况来自 SaveData。
## 每次显示之前调 refresh()，刚通关解锁的下一关才会亮起来。

const UITheme := preload("res://scripts/ui/ui_theme.gd")
const LevelBuilder := preload("res://scripts/systems/level_builder.gd")

signal level_chosen(level_key: String)
signal back_requested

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
	_merit_label.text = "功勋 %d" % SaveData.merits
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


##### `scripts/ui/minimap.gd`（新建，85 行）

```gdscript
extends Control
## 小地图（PR7）：整张地图缩成一块，画资源、建筑、单位、营地和镜头位置。左键点一下，镜头跳过去。
## 每 0.2 秒重画一次（放在 _process 里数时间，不依赖全局帧号）。

signal clicked(world_pos: Vector2)

const REDRAW_SECONDS := 0.2
const SIZE := Vector2(200.0, 150.0)
const TEAM_COLORS := {0: Color(0.3, 0.6, 1.0), 1: Color(1.0, 0.3, 0.25), 2: Color(0.85, 0.75, 0.3)}

var camera: Camera2D = null
var _timer: float = 0.0


func _init() -> void:
	custom_minimum_size = SIZE
	mouse_filter = Control.MOUSE_FILTER_STOP


## 关卡场景生成镜头之后调用
func setup(cam: Camera2D) -> void:
	camera = cam
	queue_redraw()


## 世界坐标 -> 小地图上的点
func _to_map(world_pos: Vector2) -> Vector2:
	var r: Rect2 = World.map_rect
	return (world_pos - r.position) / r.size * size


func _process(delta: float) -> void:
	_timer -= delta
	if _timer <= 0.0:
		_timer = REDRAW_SECONDS
		queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var r: Rect2 = World.map_rect
		clicked.emit(event.position / size * r.size + r.position)
		accept_event()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.07, 0.11, 0.06))
	var r: Rect2 = World.map_rect
	var scale := size / r.size
	for node in World.resource_nodes:
		if not is_instance_valid(node):
			continue
		var kind: String = node.resource_kind()
		var color := Color(0.12, 0.34, 0.12) if kind == "lumber" else (Color(0.95, 0.85, 0.3) if kind == "gold" else Color(0.42, 0.42, 0.42))
		var cells: Rect2 = PathGrid.cells_to_rect(node.cells)
		draw_rect(Rect2(_to_map(cells.position), cells.size * scale), color)
	for b in World.buildings:
		if not is_instance_valid(b) or b.dead:
			continue
		var rect: Rect2 = b.rect()
		var box := Rect2(_to_map(rect.position), rect.size * scale)
		var color: Color = TEAM_COLORS.get(b.player.team if b.player != null else 2, Color.GRAY)
		draw_rect(box, color)
		if b.stats.is_main_hall:
			draw_rect(box.grow(1.5), Color.WHITE, false, 1.0)
	for u in World.units:
		if not is_instance_valid(u) or u.dead:
			continue
		var p := _to_map(u.global_position)
		if u.stats.kind == "hero":
			draw_circle(p, 2.8, Color.WHITE)
			draw_circle(p, 1.6, Color(0.2, 0.4, 1.0))
		else:
			var color: Color = TEAM_COLORS.get(u.player.team if u.player != null else 2, Color.GRAY)
			draw_circle(p, 1.2, color)
	for camp in World.camps:
		if not is_instance_valid(camp):
			continue
		var color: Color = Color(0.35, 1.0, 0.5) if camp.is_captured else camp.KIND_COLORS.get(camp.kind, Color.WHITE)
		draw_circle(_to_map(camp.global_position), 4.0, Color(color.r, color.g, color.b, 0.9))
	if camera != null and is_instance_valid(camera):
		var half: Vector2 = camera.get_viewport().get_visible_rect().size * 0.5 / camera.zoom.x
		var center := _to_map(camera.global_position)
		draw_rect(Rect2(_to_map(camera.global_position - half), half * 2.0 * scale), Color(1, 1, 1, 0.7), false, 1.0)
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.5, 0.4, 0.22), false, 1.0)
```


##### `scripts/ui/pause_menu.gd`（新建，66 行）

```gdscript
extends Control
## 暂停菜单（PR7）：Esc 呼出。打开时暂停整棵场景树（逻辑和游戏时钟都停），菜单自己照常响应。
## 按钮只发信号：继续、重新开始、返回关卡选择。后两个由游戏流程壳（shell.gd）处理。

const UITheme := preload("res://scripts/ui/ui_theme.gd")

signal resumed
signal restart_requested
signal quit_requested

var is_open: bool = false


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false


func _ready() -> void:
	theme = UITheme.build()
	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)
	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(272.0, 0.0)
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)
	box.add_child(UITheme.label("暂停", UITheme.FONT_HUGE))
	var resume := UITheme.button("继续", UITheme.FONT_BODY, 256.0)
	resume.pressed.connect(close)
	box.add_child(resume)
	var restart := UITheme.button("重新开始", UITheme.FONT_BODY, 256.0)
	restart.pressed.connect(func() -> void: restart_requested.emit())
	box.add_child(restart)
	var quit := UITheme.button("返回关卡选择", UITheme.FONT_BODY, 256.0)
	quit.pressed.connect(func() -> void: quit_requested.emit())
	box.add_child(quit)


func open() -> void:
	if is_open:
		return
	is_open = true
	visible = true
	get_tree().paused = true


func close() -> void:
	if not is_open:
		return
	is_open = false
	visible = false
	get_tree().paused = false
	resumed.emit()
```


##### `scripts/ui/result_screen.gd`（新建，100 行）

```gdscript
extends Control
## 结算画面（PR7）：胜利或失败、这一关的数字、拿到的功勋，三个按钮：下一关 / 再来一次 / 返回关卡选择。
## 显示的时候整棵场景树是暂停的，所以本节点是 ALWAYS 处理，画面就压在停住的战场上。

const UITheme := preload("res://scripts/ui/ui_theme.gd")

signal next_requested
signal retry_requested
signal quit_requested

var _title: Label
var _lines: VBoxContainer
var _merit_label: Label
var _next_button: Button
var next_level_key := ""


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false


func _ready() -> void:
	theme = UITheme.build()
	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0, 0, 0, 0.55)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)
	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(480.0, 0.0)
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	panel.add_child(box)
	_title = UITheme.label("", UITheme.FONT_HUGE)
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_title)
	_lines = VBoxContainer.new()
	_lines.add_theme_constant_override("separation", 4)
	box.add_child(_lines)
	_merit_label = UITheme.label("", UITheme.FONT_TITLE, UITheme.COLOR_GOLD)
	_merit_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_merit_label)
	var buttons := HBoxContainer.new()
	buttons.name = "Buttons"
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	buttons.add_theme_constant_override("separation", 12)
	box.add_child(buttons)
	_next_button = UITheme.button("下一关", UITheme.FONT_BODY, 120.0)
	_next_button.name = "NextButton"
	_next_button.pressed.connect(func() -> void: next_requested.emit())
	buttons.add_child(_next_button)
	var retry := UITheme.button("再来一次", UITheme.FONT_BODY, 120.0)
	retry.name = "RetryButton"
	retry.pressed.connect(func() -> void: retry_requested.emit())
	buttons.add_child(retry)
	var quit := UITheme.button("返回关卡选择", UITheme.FONT_BODY, 152.0)
	quit.name = "QuitButton"
	quit.pressed.connect(func() -> void: quit_requested.emit())
	buttons.add_child(quit)


## 显示结算。stats 是 main.gd 的 get_result_stats()，merit_gain 是这次拿到的功勋，
## next_level_key 为空表示没有下一关（或下一关没解锁）
func show_result(result: String, stats: Dictionary, merit_gain: int, level: Dictionary, next_key: String) -> void:
	next_level_key = next_key
	var victory := result == "victory"
	_title.text = "胜 利" if victory else "失 败"
	_title["theme_override_colors/font_color"] = UITheme.COLOR_GOOD if victory else UITheme.COLOR_BAD
	for child in _lines.get_children():
		child.queue_free()
	_add_line("%s   用时 %s" % [String(level.get("name_cn", "")), UITheme.clock(float(stats.get("time", 0.0)))])
	_add_line("英雄 %s  Lv%d   击杀 %d" % [String(stats.get("hero_name", "")), int(stats.get("hero_level", 1)), int(stats.get("kills", 0))])
	_add_line("清掉的营地 %d / %d" % [int(stats.get("camps_cleared", 0)), int(stats.get("camps_total", 0))])
	_merit_label.text = "功勋 +%d" % merit_gain
	_next_button.visible = victory and next_key != ""
	visible = true


func _add_line(text: String) -> void:
	var l := UITheme.label(text, UITheme.FONT_BODY)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_lines.add_child(l)


func title_text() -> String:
	return _title.text


func merit_text() -> String:
	return _merit_label.text
```


##### `scripts/ui/skill_button.gd`（新建，122 行）

```gdscript
extends Button
## HUD 上的技能按钮（PR7）：三行字——按键、技能名、等级。冷却时盖一层从下往上退的暗色并显示剩余秒数，
## 没学的变灰。左键 = 按一下技能键，右键 = 升一级。逻辑都在 hero_command 里，这里只是转过去。

const COLOR_KEY := Color(0.98, 0.82, 0.3)
const COLOR_NAME := Color(0.93, 0.91, 0.84)
const COLOR_LEVEL := Color(0.75, 0.9, 1.0)
const COLOR_DIM := Color(0.55, 0.55, 0.55)

var index: int = 0
var key_text: String = ""

var _key_label: Label
var _name_label: Label
var _level_label: Label
var _hero = null
var _command: Node = null
var _cooldown_fraction: float = 0.0
var _cooldown_seconds: float = 0.0


func _init() -> void:
	custom_minimum_size = Vector2(64.0, 60.0)
	focus_mode = Control.FOCUS_NONE
	# 三行各占 18 像素（13 号字的最小行高），互不重叠：按键 3-21、名字 21-39、等级 39-57
	_key_label = _make_label(3.0, 21.0, COLOR_KEY)
	_name_label = _make_label(21.0, 39.0, COLOR_NAME)
	_level_label = _make_label(39.0, 57.0, COLOR_LEVEL)
	pressed.connect(_on_pressed)
	gui_input.connect(_on_gui_input)


func _make_label(top: float, bottom: float, color: Color) -> Label:
	var l := Label.new()
	l.set_anchors_preset(Control.PRESET_TOP_WIDE)
	l.offset_top = top
	l.offset_bottom = bottom
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", 13)
	l.add_theme_color_override("font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(l)
	return l


## 按键字母在左上角
func _ready() -> void:
	_key_label.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_key_label.offset_left = 4.0
	_key_label.offset_right = 20.0
	_key_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_key_label.text = key_text


func setup(skill_index: int, key: String) -> void:
	index = skill_index
	key_text = key


## 关卡场景生成英雄之后调用
func bind(hero, command) -> void:
	_hero = hero
	_command = command
	refresh()


func _on_pressed() -> void:
	if _command != null:
		_command._press_skill(index)


func _on_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
		if _command != null:
			_command._try_learn(index)
		accept_event()


## 每帧根据英雄的状态更新文字、灰度和冷却
func refresh() -> void:
	if _hero == null or not is_instance_valid(_hero):
		return
	var data = _hero.skill_data(index)
	var learned: int = _hero.skill_level(index)
	var full: bool = learned >= data.level_count()
	_name_label.text = data.name_cn
	if data.target == "passive":
		_level_label.text = "被动" if learned > 0 else "未学"
	elif full:
		_level_label.text = "满级"
	else:
		_level_label.text = "未学" if learned == 0 else "%d 级" % learned
	var cd: float = _hero.cooldown_left(index)
	var total: float = data.cooldown(learned) if learned > 0 else 0.0
	_cooldown_seconds = cd
	_cooldown_fraction = clampf(cd / total, 0.0, 1.0) if total > 0.0 else 0.0
	# 没学、或者死了：变灰
	modulate = Color(1, 1, 1) if learned > 0 and not _hero.dead else Color(0.6, 0.6, 0.6)
	queue_redraw()


## 给测试和截图用：按钮上的三行字
func name_text() -> String:
	return _name_label.text


func level_text() -> String:
	return _level_label.text


func cooldown_seconds() -> float:
	return _cooldown_seconds


func _draw() -> void:
	if _cooldown_fraction <= 0.0:
		return
	var h: float = size.y * _cooldown_fraction
	draw_rect(Rect2(Vector2(0.0, size.y - h), Vector2(size.x, h)), Color(0, 0, 0, 0.6))
	draw_string(ThemeDB.fallback_font, Vector2(0.0, size.y * 0.5 + 8.0), "%d" % ceili(_cooldown_seconds),
		HORIZONTAL_ALIGNMENT_CENTER, size.x, 16, Color.WHITE)
```


##### `scripts/ui/stat_bar.gd`（新建，39 行）

```gdscript
extends Control
## 一根带数字的条（血、法力、经验）。HUD 里直接画，不用 TextureProgressBar：
## 少一张贴图资源，长短颜色随便改。
##   bar.set_value(320, 420)；bar.show_text = false 就不画数字

var value: float = 1.0
var max_value: float = 1.0
var fill_color := Color(0.2, 0.9, 0.25)
var back_color := Color(0, 0, 0, 0.75)
var show_text: bool = true
var text_color := Color.WHITE


func _init(size: Vector2 = Vector2(200, 14)) -> void:
	custom_minimum_size = size
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func set_value(new_value: float, new_max: float) -> void:
	value = new_value
	max_value = new_max
	queue_redraw()


func ratio() -> float:
	return clampf(value / max_value, 0.0, 1.0) if max_value > 0.0 else 0.0


func _draw() -> void:
	var w := size.x
	var h := size.y
	draw_rect(Rect2(Vector2.ZERO, size), back_color)
	var r := ratio()
	if r > 0.0:
		draw_rect(Rect2(Vector2.ZERO, Vector2(maxf(w * r, 1.0), h)), fill_color)
	draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.9), false, 1.0)
	if show_text:
		var text := "%d / %d" % [ceili(value), int(max_value)]
		draw_string(ThemeDB.fallback_font, Vector2(0.0, h * 0.5 + 5.0), text, HORIZONTAL_ALIGNMENT_CENTER, w, 12, text_color)
```


##### `scripts/ui/title_screen.gd`（新建，66 行）

```gdscript
extends Control
## 标题画面（PR7）：左边一张英雄图，右边标题、一句话介绍、开始 / 退出。
## PR8 会在这里加"养成"入口。

const UITheme := preload("res://scripts/ui/ui_theme.gd")

signal start_requested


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
	var quit := UITheme.button("退出", UITheme.FONT_BODY, 240.0)
	quit.name = "QuitButton"
	quit.pressed.connect(func() -> void: get_tree().quit())
	box.add_child(quit)
```


##### `scripts/ui/ui_theme.gd`（新建，103 行）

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


##### `scenes/shell.tscn`（新建，11 行）

```ini
[gd_scene load_steps=2 format=3]

[ext_resource type="Script" path="res://scripts/systems/shell.gd" id="1"]

[node name="Shell" type="Node"]
script = ExtResource("1")

[node name="GameHost" type="Node" parent="."]

[node name="Screens" type="CanvasLayer" parent="."]
layer = 20
```


##### `tests/cases/pr7/test_hud.gd`（新建，242 行）

```gdscript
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
	eq(hud.skill_buttons[0].level_text(), "1 级", "按钮上显示技能等级")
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
	eq(shell.select_screen.card_count(), 3, "三张卡片")
	shell.start_level(TUTORIAL)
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
	EventBus.restart_requested.emit()
	await frames(3)
	ok(not tree.paused, "重开时解除暂停")
	ok(shell.game != first and is_instance_valid(shell.game), "换了一个新的关卡场景")
	eq(World.camps.size(), 4, "营地重新摆过")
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
```


##### `tests/cases/pr7/test_levels.gd`（新建，253 行）

```gdscript
extends "res://tests/support/test_case.gd"
## PR7 验收（关卡）：配置读入、standard 关就是原来的开发地图、每关的 AI 参数覆盖生效、
## 三关的营地都不挡行军路线、主基地倒下分出胜负、野怪和 AI 部队互不主动开战、主基地被拆后工人不报错。

const LevelBuilder := preload("res://scripts/systems/level_builder.gd")
const ArmyBrainScript := preload("res://scripts/ai/army_brain.gd")

const MAP := Rect2(0, 0, 1600, 1600)
const ROUTE_MARGIN := 450.0

var ally: PlayerState
var enemy: PlayerState
var endings: Array = []        # 每次关卡结束记下结果


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 47
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	endings = []
	tree.paused = false
	listen(EventBus.level_ended, func(result: String) -> void:
		endings.append(result))


func teardown() -> void:
	super.teardown()
	tree.paused = false


func test_level_data_loads() -> void:
	eq(DataRegistry.load_errors.size(), 0, "数据文件都存在且能解析")
	eq(DataRegistry.level_keys(), ["tutorial", "standard", "boss"], "三关，按顺序")
	for key in ["tutorial", "standard", "boss"]:
		var level: Dictionary = DataRegistry.get_level(key)
		ok(level.has("map") and level.has("camps") and level.has("sides") and level.has("reward"), "%s 的字段齐全" % key)
		ok(not DataRegistry.get_map(String(level["map"])).is_empty(), "%s 的地图存在" % key)
	eq(DataRegistry.get_map("field")["cells"], [80.0, 60.0], "地图尺寸读到了")


func test_standard_level_is_the_old_dev_map() -> void:
	var bases: Dictionary = LevelBuilder.build_level("standard")
	await frames(2)
	eq(World.players.size(), 3, "两个势力 + 野怪阵营")
	eq(World.units.size(), 40, "双方各 5 个农民 + 30 个野怪守卫")
	eq(World.resource_nodes.size(), 92, "92 个资源点（12 块岩石、78 棵树、2 座金矿）")
	eq(World.camps.size(), 8, "8 个营地")
	near(GameClock.now, 0.0, 0.05, "关卡从第 0 秒开始计时")
	var ally_side: Dictionary = bases["ally"]
	var enemy_side: Dictionary = bases["enemy"]
	eq(ally_side["player"].gold, 500, "友方开局 500 金")
	eq(enemy_side["army"].rally_point, Vector2(1660, 770), "敌方集结点（镜像）")
	eq(ally_side["ai"].target_workers, 12, "没写覆盖就用默认值：12 个农民")
	eq(ally_side["army"].attack_size, 6, "默认进攻门槛 6")
	near(enemy_side["player"].income_mult, 1.0, 0.001, "默认收入倍率 1")
	eq(bases["hero_spawn"], Vector2(560, 1330), "英雄出生点")
	eq(bases["level"]["key"], "standard", "返回值里带着关卡定义")
	# 敌方基地是友方的镜像
	var a: Rect2 = ally_side["hall"].rect()
	var b: Rect2 = enemy_side["hall"].rect()
	near(a.position.x + b.end.x, 2560.0, 0.001, "两座主基地绕地图中心对称（横）")
	near(a.position.y + b.end.y, 1920.0, 0.001, "两座主基地绕地图中心对称（纵）")
	World.reset()


func test_level_overrides_apply_to_both_ais() -> void:
	var bases: Dictionary = LevelBuilder.build_level("tutorial")
	await frames(2)
	var enemy_ai = bases["enemy"]["ai"]
	var enemy_brain: ArmyBrainScript = bases["enemy"]["army"]
	near(enemy_ai.tier2_minute, 7.0, 0.001, "教学关：敌方 7 分钟才开始升二本")
	eq(enemy_ai.army_cap, 10, "教学关：敌方一本兵力上限 10")
	eq(enemy_brain.attack_size, 14, "教学关：敌方要 14 个兵才进攻")
	near(enemy_brain.retreat_ratio, 0.5, 0.001, "教学关：敌方打到一半就撤")
	near(bases["enemy"]["player"].income_mult, 0.8, 0.001, "教学关：敌方收入八成")
	World.reset()
	bases = LevelBuilder.build_level("boss")
	await frames(2)
	enemy_ai = bases["enemy"]["ai"]
	enemy_brain = bases["enemy"]["army"]
	eq(bases["enemy"]["player"].gold, 800, "Boss 关：敌方开局 800 金")
	near(bases["enemy"]["player"].income_mult, 1.35, 0.001, "Boss 关：敌方收入 1.35 倍")
	near(bases["ally"]["player"].income_mult, 1.1, 0.001, "Boss 关：友方收入 1.1 倍")
	eq(enemy_ai.target_workers, 14, "Boss 关：敌方养 14 个农民")
	near(enemy_ai.think_interval, 1.6, 0.001, "Boss 关：敌方想得更快")
	eq(enemy_brain.attack_size, 5, "Boss 关：敌方 5 个兵就出击")
	eq(enemy_brain.attack_size_t2, 10, "Boss 关：二本之后 10 个")
	# 升二本时用的也是覆盖后的上限
	eq(enemy_ai.army_cap, 16, "Boss 关：敌方一本上限 16")
	EventBus.tier_changed.emit(bases["enemy"]["player"].id, 2)
	eq(enemy_ai.army_cap, 30, "Boss 关：敌方二本上限 30")
	eq(enemy_brain.attack_size, 10, "Boss 关：敌方升二本后门槛 10（覆盖值）")
	eq(bases["ally"]["army"].attack_size, 6, "友方还是一本门槛")
	EventBus.tier_changed.emit(bases["ally"]["player"].id, 2)
	eq(bases["ally"]["army"].attack_size, 10, "友方升二本后门槛 10（默认值）")
	World.reset()


func test_camps_are_off_the_routes_in_every_level() -> void:
	for key in LevelBuilder.level_keys():
		var bases: Dictionary = LevelBuilder.build_level(key)
		var anchors := {
			"ally_rally": bases["ally"]["army"].rally_point, "enemy_rally": bases["enemy"]["army"].rally_point,
			"ally_hall": bases["ally"]["hall"].center(), "enemy_hall": bases["enemy"]["hall"].center(),
		}
		var names: Array = anchors.keys()
		var routes: Array = []
		for i in names.size():
			for j in range(i + 1, names.size()):
				var route: PackedVector2Array = PathGrid.find_path(anchors[names[i]], anchors[names[j]])
				ok(route.size() >= 2, "%s：%s 到 %s 有路" % [key, names[i], names[j]])
				routes.append(route)
		for camp in World.camps:
			var nearest := INF
			for route in routes:
				for i in route.size() - 1:
					nearest = minf(nearest, camp.global_position.distance_to(
						Geometry2D.get_closest_point_to_segment(camp.global_position, route[i], route[i + 1])))
			ok(nearest >= ROUTE_MARGIN, "%s：%s 离行军路线 %.0f 像素" % [key, camp.name_cn, nearest])
			for other in World.camps:
				if other != camp:
					ok(camp.global_position.distance_to(other.global_position) >= ROUTE_MARGIN, "%s：%s 和 %s 隔得够远" % [key, camp.name_cn, other.name_cn])
		World.reset()


func _open_game(level_key: String):
	var inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	inst.level_key = level_key
	tree.root.add_child(inst)
	await frames(2)
	return inst


func test_enemy_hall_falling_wins_the_level() -> void:
	var game = await _open_game("tutorial")
	ok(not game.ended, "刚开始没结束")
	eq(game.level["key"], "tutorial", "按指定的关卡加载")
	eq(World.camps.size(), 4, "教学关有 4 个营地")
	game.side("enemy")["hall"].destroy(game.hero)
	await wait_until(func() -> bool: return endings.size() > 0, 120)
	eq(endings, ["victory"], "敌方主基地被拆：胜利")
	ok(game.ended, "关卡标记为已结束")
	var stats: Dictionary = game.get_result_stats()
	eq(int(stats["camps_total"]), 4, "结算里的营地总数")
	eq(int(stats["hero_level"]), 1, "结算里的英雄等级")
	eq(String(stats["hero_name"]), "大法师", "结算里的英雄名字")
	await seconds(1.0)
	eq(endings.size(), 1, "只发一次 level_ended")
	game.free()
	World.reset()


func test_ally_hall_falling_loses_the_level() -> void:
	var game = await _open_game("standard")
	await seconds(1.5)
	eq(endings.size(), 0, "主基地都在：不会结束")
	game.side("ally")["hall"].destroy(null)
	await wait_until(func() -> bool: return endings.size() > 0, 120)
	eq(endings, ["defeat"], "友方主基地被拆：失败")
	game.free()
	World.reset()


func test_result_counts_hero_kills() -> void:
	var game = await _open_game("tutorial")
	var victim = World.spawn_unit("nt_gnoll", World.neutral_player(), game.hero.global_position + Vector2(60, 0))
	await frames(1)
	victim.take_damage(99999.0, game.hero, "spell", true)
	await frames(1)
	eq(int(game.get_result_stats()["kills"]), 1, "英雄杀的算进击杀")
	var other = World.spawn_unit("nt_gnoll", World.neutral_player(), game.hero.global_position + Vector2(80, 0))
	await frames(1)
	other.take_damage(99999.0, null, "spell", true)
	await frames(1)
	eq(int(game.get_result_stats()["kills"]), 1, "不是英雄杀的不算")
	eq(int(game.get_result_stats()["camps_total"]), 4, "营地总数")
	game.free()
	World.reset()


func test_army_and_creeps_ignore_each_other_until_provoked() -> void:
	var camp = World.spawn_camp("gnoll_camp", Vector2(800, 800))
	await frames(2)
	var soldier = World.spawn_unit("hu_footman", ally, Vector2(950, 800))
	await seconds(2.5)
	near(soldier.hp, soldier.max_hp(), 0.01, "AI 的兵走到守卫跟前，守卫不主动打")
	ok(soldier.attack_target == null, "AI 的兵也不主动打野怪")
	# 被打了会还手
	var guard = camp.guards[0]
	soldier.issue_attack(guard)
	await wait_until(func() -> bool: return is_instance_valid(guard) and guard.attack_target == soldier, 120)
	ok(is_instance_valid(guard) and guard.attack_target == soldier, "步兵打守卫，守卫还手")
	# 点名之后守卫见谁打谁
	var soldier2 = World.spawn_unit("hu_footman", ally, Vector2(680, 800))
	await frames(1)
	soldier2.hold_position()
	camp.provoke()
	ok(camp.guards.size() >= 1 and camp.guards[0].provoked, "点名后守卫被标记")
	await wait_until(func() -> bool: return is_instance_valid(soldier2) and soldier2.hp < soldier2.max_hp() - 0.5, 240)
	ok(is_instance_valid(soldier2) and soldier2.hp < soldier2.max_hp() - 0.5, "点名后守卫主动打 AI 的兵")


func test_brain_does_not_defend_against_a_nearby_camp() -> void:
	# 营地摆在基地 400 像素内：没点名的野怪不算威胁
	var hall = World.spawn_building("hu_town_hall", ally, Rect2i(20, 20, 4, 4), 1.0)
	var camp = World.spawn_camp("gnoll_camp", hall.center() + Vector2(300, 0))
	var brain: ArmyBrainScript = ArmyBrainScript.new()
	brain.configure(ally, hall, hall.center() + Vector2(200, 200))
	World.add_level_node(brain)
	_squad(ally, "hu_footman", 3, hall.center() + Vector2(0, 200))
	await seconds(2.5)
	eq(brain.state, ArmyBrainScript.State.GATHER, "附近的营地不会让部队去防守")
	ok(brain._threat_point() == null, "野怪不算基地威胁")
	eq(camp.alive_guard_count(), 4, "守卫一个没少")
	# 英雄走到基地附近才算威胁之外的事；敌人来了还是要防守
	var invader = World.spawn_unit("or_grunt", enemy, hall.center() + Vector2(250, 0))
	await wait_until(func() -> bool: return brain.state == ArmyBrainScript.State.DEFEND, 120)
	eq(brain.state, ArmyBrainScript.State.DEFEND, "真正的敌人来了照常防守")
	# 进攻信号点在营地上：点名
	invader.take_damage(99999.0, null, "spell", true)
	await seconds(7.0)
	_squad(ally, "hu_footman", 3, hall.center() + Vector2(0, 220))
	EventBus.ally_signal.emit("attack", camp.global_position)
	await frames(2)
	ok(camp.guards[0].provoked, "进攻信号点在营地上：守卫被点名")
	eq(brain.state, ArmyBrainScript.State.ATTACK, "部队进攻信号点")


func _squad(player: PlayerState, key: String, n: int, near: Vector2) -> void:
	for i in n:
		World.spawn_unit(key, player, near + Vector2((i % 4) * 40.0 - 60.0, (i / 4) * 40.0))


func test_workers_survive_losing_their_hall() -> void:
	var bases: Dictionary = LevelBuilder.build_level("standard")
	var hall = bases["ally"]["hall"]
	await seconds(4.0)
	var busy := 0
	for u in World.alive_units_of(bases["ally"]["player"]):
		if u.stats.kind == "worker" and u.is_busy():
			busy += 1
	ok(busy >= 4, "测试前提：农民在采集（%d 个）" % busy)
	hall.destroy(null)
	await seconds(3.0)
	# 引擎报错会被测试运行器算成失败：这里只需要跑过这几秒不报错
	var workers := 0
	for u in World.alive_units_of(bases["ally"]["player"]):
		if u.stats.kind == "worker":
			workers += 1
	eq(workers, 5, "主基地没了，农民还在")
	World.reset()
```


##### `tests/cases/pr7/test_save_data.gd`（新建，93 行）

```gdscript
extends "res://tests/support/test_case.gd"
## PR7 验收（存档）：新存档、结算加功勋和解锁、重复通关只给三成、失败给一半、读档、坏文件不当机。

const TEST_PATH := "user://test_save.json"

var tutorial: Dictionary
var standard: Dictionary
var real_path: String


func setup() -> void:
	World.reset()
	PathGrid.setup(Rect2(0, 0, 1600, 1600))
	real_path = SaveData.file_path
	SaveData.file_path = TEST_PATH
	SaveData.reset()
	tutorial = DataRegistry.get_level("tutorial")
	standard = DataRegistry.get_level("standard")


func teardown() -> void:
	super.teardown()
	SaveData.reset()
	SaveData.file_path = real_path
	SaveData.load_data()


func test_new_save_unlocks_only_the_first_level() -> void:
	eq(SaveData.merits, 0, "新存档没有功勋")
	ok(SaveData.is_level_unlocked("tutorial"), "第一关是开的")
	ok(not SaveData.is_level_unlocked("standard") and not SaveData.is_level_unlocked("boss"), "后两关锁着")
	ok(not SaveData.is_level_cleared("tutorial"), "没通关过")


func test_victory_adds_merit_and_unlocks_the_next_level() -> void:
	var gain: int = SaveData.record_result(tutorial, true, 500.0, 2)
	eq(gain, 120, "通关 100 + 两个营地 20")
	eq(SaveData.merits, 120, "功勋记在账上")
	ok(SaveData.is_level_unlocked("standard"), "第二关解锁了")
	ok(not SaveData.is_level_unlocked("boss"), "第三关还锁着")
	near(float(SaveData.best_result("tutorial")["time"]), 500.0, 0.001, "记下最快通关时间")
	eq(int(SaveData.best_result("tutorial")["camps"]), 2, "记下清营数")
	ok(FileAccess.file_exists(TEST_PATH), "存档写到了文件里")


func test_replaying_a_cleared_level_gives_thirty_percent() -> void:
	SaveData.record_result(tutorial, true, 500.0, 0)
	eq(SaveData.record_result(tutorial, true, 400.0, 0), 30, "再通关一次只给 30")
	near(float(SaveData.best_result("tutorial")["time"]), 400.0, 0.001, "但更快的时间会记下来")
	SaveData.record_result(tutorial, true, 600.0, 0)
	near(float(SaveData.best_result("tutorial")["time"]), 400.0, 0.001, "更慢的不覆盖")


func test_defeat_gives_half_camp_merit_and_unlocks_nothing() -> void:
	eq(SaveData.record_result(standard, false, 300.0, 2), 10, "失败：两个营地的一半，10")
	eq(SaveData.merits, 10, "只有这一点")
	ok(not SaveData.is_level_unlocked("boss"), "失败不解锁下一关")
	ok(not SaveData.is_level_cleared("standard"), "失败不算通关")


func test_load_restores_everything() -> void:
	SaveData.record_result(tutorial, true, 480.0, 3)
	SaveData.record_result(DataRegistry.get_level("standard"), true, 900.0, 4)
	var merits: int = SaveData.merits
	SaveData.merits = 0
	SaveData.load_data()
	eq(SaveData.merits, merits, "功勋读回来了")
	ok(SaveData.is_level_unlocked("boss"), "解锁状态读回来了")
	near(float(SaveData.best_result("standard")["time"]), 900.0, 0.001, "成绩读回来了")


func test_broken_file_is_treated_as_a_new_save() -> void:
	SaveData.record_result(tutorial, true, 500.0, 0)
	var f := FileAccess.open(TEST_PATH, FileAccess.WRITE)
	f.store_string("这不是 JSON")
	f.close()
	SaveData.load_data()
	eq(SaveData.merits, 0, "读不懂就从头开始")
	ok(SaveData.is_level_unlocked("tutorial") and not SaveData.is_level_unlocked("standard"), "只剩第一关")
	f = FileAccess.open(TEST_PATH, FileAccess.WRITE)
	f.store_string('{"version": 99, "merits": 5000}')
	f.close()
	SaveData.load_data()
	eq(SaveData.merits, 0, "版本不对也不认")


func test_first_level_stays_unlocked_even_if_the_file_says_otherwise() -> void:
	var f := FileAccess.open(TEST_PATH, FileAccess.WRITE)
	f.store_string('{"version": 1, "merits": 50, "best": {}, "unlocked": []}')
	f.close()
	SaveData.load_data()
	eq(SaveData.merits, 50, "其余字段照读")
	ok(SaveData.is_level_unlocked("tutorial"), "第一关永远是开的")
```


##### `tests/check_ui.gd`（新建，68 行）

```gdscript
extends SceneTree
## 界面越界 / 重叠检查（PR7 起，verify.bat 的第 4 步）。用 ui_safety 插件的校验器把每个画面扫一遍：
## 标题、选关、关卡里的 HUD、暂停菜单、结算。在工程根目录运行：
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

#### 修改的文件

共 16 个，用下面的内容**整个替换**原文件（不要手工合并）：

- `project.godot`
- `scripts/ai/army_brain.gd`
- `scripts/ai/faction_ai.gd`
- `scripts/core/event_bus.gd`
- `scripts/data/data_registry.gd`
- `scripts/systems/camp.gd`
- `scripts/systems/hero_command.gd`
- `scripts/systems/level_builder.gd`
- `scripts/systems/main.gd`
- `scripts/systems/sim_ai_vs_ai.gd`
- `scripts/units/unit.gd`
- `scripts/units/worker.gd`
- `scenes/main.tscn`
- `tools/verify.bat`
- `tests/cases/pr5/test_hero_command.gd`
- `tests/cases/pr6/test_camps.gd`


##### `project.godot`（修改，整文件替换，152 行）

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


##### `scripts/ai/army_brain.gd`（修改，整文件替换，430 行）

```gdscript
extends Node
## 势力 AI 的军队大脑：已经造出来的部队什么时候集结、防守、进攻、撤退。
## 经济（补农民、造建筑、出兵）在 faction_ai.gd；这里只管战斗单位。
## 友方和敌方各一个实例，每 think_interval 秒思考一次。
##
## 四个状态：
##   集结 GATHER   部队在集结点附近待命。兵够了下令进攻；基地附近出现敌人转防守
##   进攻 ATTACK   全军攻击移动到目标（敌方主基地，或玩家指定的点）。打到只剩出发时的一部分就撤退
##   防守 DEFEND   全军攻击移动到威胁点。威胁消失、又守够了一段时间，回集结
##   撤退 RETREAT  全军普通移动回集结点（路上不还手）。人到齐了回集结
##
## 玩家的信号（只有友方响应）：Alt + 左键"进攻此处"，Alt + 右键"防守此处"。
## 英雄跟着部队时算"玩家协助进攻"：进攻门槛降低，也更不容易撤退。

const BuildingScript := preload("res://scripts/buildings/building.gd")

signal report(message: String)
signal state_changed(new_state: int, old_state: int)

enum State { GATHER, DEFEND, ATTACK, RETREAT }

const STATE_NAMES := {
	State.GATHER: "集结",
	State.DEFEND: "防守",
	State.ATTACK: "进攻",
	State.RETREAT: "撤退",
}

var player: PlayerState
var hall: BuildingScript                 # 我方主基地，防守的中心
var rally_point := Vector2.ZERO          # 集结点
var think_interval: float = 1.0
var attack_size: int = 6                 # 集结到几个兵就自行进攻
var attack_size_t2: int = 10             # 二本之后
var min_signal_force: int = 4             # 玩家发进攻信号时，至少几个兵才执行
var hero_assist_bonus: int = 2            # 英雄跟着部队时，进攻门槛降低多少
var defend_radius: float = 700.0          # 敌人离基地多近算"基地被攻击"
var retreat_ratio: float = 0.35           # 进攻部队打到只剩出发时的这个比例就撤退
var retreat_ratio_with_hero: float = 0.22
var regroup_seconds: float = 12.0         # 撤退或回防之后，至少集结多久才会再自行进攻
var signal_hold_seconds: float = 20.0     # 防守信号：在信号点守多久
var signal_cooldown: float = 4.0          # 两次响应信号之间至少隔几秒

var state: int = State.GATHER
var attack_count: int = 0                 # 发动过几次进攻（模拟断言用）
var defend_point := Vector2.ZERO          # 当前防守的点（给界面画旗用）

var _timer: float = 0.5
var _attack_origin: int = 0               # 出发时的兵力
var _attack_point := Vector2.ZERO
var _attack_point_is_signal: bool = false
var _signal_reached_at: float = -1.0
var _defend_until: float = -1.0
var _no_attack_before: float = -1.0
var _retreat_started_at: float = -1.0
var _last_signal_at: float = -100.0


## 加入场景树之前调用
func configure(owner_player: PlayerState, home: BuildingScript, rally: Vector2) -> void:
	player = owner_player
	hall = home
	rally_point = rally


func _ready() -> void:
	var c: Dictionary = DataRegistry.constants.get("ai", {}).get("army", {})
	think_interval = float(c.get("think_interval", 1.0))
	attack_size = int(c.get("attack_size", 6))
	attack_size_t2 = int(c.get("attack_size_t2", 10))
	min_signal_force = int(c.get("min_signal_force", 4))
	hero_assist_bonus = int(c.get("hero_assist_bonus", 2))
	defend_radius = float(c.get("defend_radius", 700.0))
	retreat_ratio = float(c.get("retreat_ratio", 0.35))
	retreat_ratio_with_hero = float(c.get("retreat_ratio_with_hero", 0.22))
	regroup_seconds = float(c.get("regroup_seconds", 12.0))
	signal_hold_seconds = float(c.get("signal_hold_seconds", 20.0))
	signal_cooldown = float(c.get("signal_cooldown", 4.0))
	if player.tier >= 2:
		attack_size = attack_size_t2
	EventBus.ally_signal.connect(_on_ally_signal)
	EventBus.tier_changed.connect(_on_tier_changed)


## 关卡配置（data/levels.json 的 sides.X.army）可以覆盖的参数，按类型分开，覆盖时好转换
const INT_FIELDS := ["attack_size", "attack_size_t2", "min_signal_force", "hero_assist_bonus"]
const FLOAT_FIELDS := ["think_interval", "defend_radius", "retreat_ratio", "retreat_ratio_with_hero",
	"regroup_seconds", "signal_hold_seconds", "signal_cooldown"]


## 用关卡配置覆盖参数。加进场景树之后调用（_ready 已经把默认值填好了）
func apply_overrides(values: Dictionary) -> void:
	for key in INT_FIELDS:
		if values.has(key):
			set(key, int(values[key]))
	for key in FLOAT_FIELDS:
		if values.has(key):
			set(key, float(values[key]))
	for key in values:
		if not (INT_FIELDS.has(key) or FLOAT_FIELDS.has(key)):
			push_warning("army_brain: 不认识的参数 %s，忽略了" % key)
	if player.tier >= 2:
		attack_size = attack_size_t2


func _physics_process(delta: float) -> void:
	_timer -= delta
	if _timer <= 0.0:
		_timer = think_interval
		think()


func state_name() -> String:
	return STATE_NAMES.get(state, "?")


# ---------------------------------------------------------------------------
# 思考
# ---------------------------------------------------------------------------

func think() -> void:
	var army := _army()
	if army.is_empty():
		_set_state(State.GATHER, "没有部队")
		return
	var threat = _threat_point()
	match state:
		State.GATHER:
			_think_gather(army, threat)
		State.DEFEND:
			_think_defend(army, threat)
		State.ATTACK:
			_think_attack(army, threat)
		State.RETREAT:
			_think_retreat(army, threat)


func _think_gather(army: Array, threat) -> void:
	if threat != null:
		_enter_defend(threat, 6.0, "基地附近发现敌人")
		return
	if GameClock.now >= _no_attack_before and army.size() >= _attack_threshold(army):
		var target = _enemy_base_point()
		if target != null:
			_enter_attack(target, false)
			return
	_keep_gathering(army)


func _think_defend(army: Array, threat) -> void:
	if threat != null:
		# 威胁还在：跟着它走，并把"再守一会儿"的时间往后推
		defend_point = threat
		_defend_until = maxf(_defend_until, GameClock.now + 6.0)
	elif GameClock.now >= _defend_until:
		_enter_gather("威胁解除")
		return
	for u in army:
		var d: float = u.global_position.distance_to(defend_point)
		# 已经在威胁点附近的不打扰（它们会自己打）；还在路上的、或者站着不动的，攻过去
		if d > 260.0 or (u.is_idle() and not u.is_attacking()):
			u.issue_attack_move(defend_point)


func _think_attack(army: Array, threat) -> void:
	if threat != null and _far_from_home(army):
		# 老家被打了而部队正在外面：回防。回防之后先集结一阵再说
		_enter_defend(threat, 6.0, "回防")
		return
	var ratio := retreat_ratio_with_hero if _hero_assisting(army) else retreat_ratio
	if army.size() <= maxi(1, int(float(_attack_origin) * ratio)):
		_enter_retreat("损失过大")
		return
	# 打的是玩家指定的点，到了、附近也清干净了：过几秒转向敌方基地，扩大战果
	if _attack_point_is_signal:
		var cleared := true
		for u in army:
			if u.global_position.distance_to(_attack_point) > 320.0:
				cleared = false
				break
		if not cleared:
			_signal_reached_at = -1.0
		elif _signal_reached_at < 0.0:
			_signal_reached_at = GameClock.now
		elif GameClock.now - _signal_reached_at >= 6.0:
			var base = _enemy_base_point()
			if base != null:
				_attack_point = base
				_attack_point_is_signal = false
				_report("信号点已清空，转向敌方基地")
	for u in army:
		# 站着没事干的继续往前压；正在打的、还在走的不打扰
		if u.is_idle() and not u.is_attacking():
			u.issue_attack_move(_attack_point)


func _think_retreat(army: Array, threat) -> void:
	if threat != null and _far_from_home(army):
		# 撤退路上老家被打：接着撤，回去就是回防
		defend_point = threat
	var home := 0
	for u in army:
		if u.global_position.distance_to(rally_point) < 220.0:
			home += 1
		elif not u.is_attacking() and not u.is_moving():
			u.issue_move(rally_point)
	if home >= army.size() or GameClock.now - _retreat_started_at > 30.0:
		_enter_gather("撤回来了")


# ---------------------------------------------------------------------------
# 状态切换
# ---------------------------------------------------------------------------

func _set_state(new_state: int, reason: String) -> void:
	if new_state == state:
		return
	var old := state
	state = new_state
	state_changed.emit(new_state, old)
	_report("%s -> %s（%s）" % [STATE_NAMES.get(old, "?"), STATE_NAMES.get(new_state, "?"), reason])


func _enter_gather(reason: String) -> void:
	defend_point = Vector2.ZERO
	_signal_reached_at = -1.0
	_attack_point_is_signal = false
	_set_state(State.GATHER, reason)


func _enter_attack(point: Vector2, is_signal: bool) -> void:
	_attack_origin = _army().size()
	_attack_point = point
	_attack_point_is_signal = is_signal
	_signal_reached_at = -1.0
	attack_count += 1
	_set_state(State.ATTACK, "响应进攻信号" if is_signal else "%d 个兵" % _attack_origin)
	if is_signal:
		_provoke_camp_at(point)
	for u in _army():
		u.issue_attack_move(point)


## 进攻信号点在营地附近（320 像素内）：点名那个营地，让部队和守卫可以互相打。
## 不点名的话，AI 的部队不主动打野怪、野怪也不主动打 AI 的部队，帮不上英雄清营
func _provoke_camp_at(point: Vector2) -> void:
	for camp in World.camps:
		if is_instance_valid(camp) and not camp.is_captured and camp.global_position.distance_to(point) <= 320.0:
			camp.provoke()
			_report("点名了 %s" % camp.name_cn)
			EventBus.alert.emit("友军：一起打%s" % camp.name_cn, camp.global_position)


func _enter_defend(point: Vector2, hold_seconds: float, reason: String) -> void:
	defend_point = point
	_defend_until = GameClock.now + hold_seconds
	_signal_reached_at = -1.0
	_attack_point_is_signal = false
	_no_attack_before = GameClock.now + regroup_seconds
	_set_state(State.DEFEND, reason)
	for u in _army():
		if u.global_position.distance_to(point) > 260.0:
			u.issue_attack_move(point)


func _enter_retreat(reason: String) -> void:
	_retreat_started_at = GameClock.now
	_no_attack_before = GameClock.now + regroup_seconds
	_signal_reached_at = -1.0
	_attack_point_is_signal = false
	_set_state(State.RETREAT, reason)
	for u in _army():
		# 普通移动：路上不理敌人
		u.issue_move(rally_point)


# ---------------------------------------------------------------------------
# 玩家的信号
# ---------------------------------------------------------------------------

func _on_ally_signal(kind: String, pos: Vector2) -> void:
	if player == null or player.team != World.TEAM_ALLY:
		return
	if GameClock.now - _last_signal_at < signal_cooldown:
		return
	_last_signal_at = GameClock.now
	var army := _army()
	if kind == "attack":
		if army.size() >= min_signal_force:
			_enter_attack(pos, true)
			EventBus.alert.emit("友军：收到，%d 个兵赶往进攻点" % army.size(), pos)
		else:
			if state == State.RETREAT:
				_enter_gather("响应集结")
			_keep_gathering(army)
			EventBus.alert.emit("友军：兵力不足（%d 个），先集结" % army.size(), pos)
	elif kind == "defend":
		_enter_defend(pos, signal_hold_seconds, "响应防守信号")
		EventBus.alert.emit("友军：马上回防", pos)


# ---------------------------------------------------------------------------
# 查询与指令
# ---------------------------------------------------------------------------

## 该势力全部战斗单位（不含工人、不含英雄）
func _army() -> Array:
	var result: Array = []
	if player == null:
		return result
	for u in World.alive_units_of(player):
		if u.stats.kind == "unit":
			result.append(u)
	return result


## 进攻门槛：英雄跟着部队时降低
func _attack_threshold(army: Array) -> int:
	return attack_size - hero_assist_bonus if _hero_assisting(army) else attack_size


## 玩家英雄是否在部队附近（算作协助进攻）
func _hero_assisting(army: Array) -> bool:
	var hero = _ally_hero()
	if hero == null or army.is_empty():
		return false
	return hero.global_position.distance_to(_centroid(army)) <= 360.0


func _ally_hero() -> Node:
	for u in World.units:
		if is_instance_valid(u) and not u.dead and u.stats.kind == "hero" and u.player != null \
				and u.player.team == player.team:
			return u
	return null


func _centroid(army: Array) -> Vector2:
	var sum := Vector2.ZERO
	for u in army:
		sum += u.global_position
	return sum / float(army.size())


func _base_center() -> Vector2:
	if hall != null and is_instance_valid(hall) and not hall.dead:
		return hall.center()
	for b in World.buildings_of(player):
		return b.center()
	return rally_point


## 基地附近（defend_radius 内）有没有敌方的单位。有就返回它的位置，没有返回 null。
## 野怪不算：守卫只会待在营地附近，把它们当威胁会让部队跑去清营，奖励就被 AI 拿走了（PR7 修复）
func _threat_point():
	var center := _base_center()
	var best = null
	var best_dist := defend_radius
	for u in UnitGrid.query(center, defend_radius + 16.0):
		if u.dead or u.player == null or u.player.team == World.TEAM_NEUTRAL \
				or not World.is_hostile(player, u.player):
			continue
		var d: float = u.global_position.distance_to(center)
		if d < best_dist:
			best_dist = d
			best = u
	return best.global_position if best != null else null


## 部队是否离基地很远（回防判断用）
func _far_from_home(army: Array) -> bool:
	return _centroid(army).distance_to(_base_center()) > defend_radius * 0.8


## 敌方主基地的位置；主基地没了就打最近的一栋敌方建筑；敌方没有建筑了返回 null
func _enemy_base_point():
	var main: BuildingScript = null
	var nearest: BuildingScript = null
	var nearest_dist := INF
	var from := _base_center()
	for b in World.buildings:
		if not is_instance_valid(b) or b.dead or b.player == null or not World.is_hostile(player, b.player):
			continue
		if b.stats.is_main_hall and b.is_constructed:
			main = b
			break
		var d: float = b.center().distance_to(from)
		if d < nearest_dist:
			nearest_dist = d
			nearest = b
	if main != null:
		return main.center()
	return nearest.center() if nearest != null else null


## 集结：离集结点太远、又闲着的兵回集结点附近各自的位置
func _keep_gathering(army: Array) -> void:
	for i in army.size():
		var u = army[i]
		if u.is_idle() and not u.is_attacking() and u.global_position.distance_to(rally_point) > 150.0:
			u.issue_move(_slot_point(i))


## 集结点周围的一圈站位：第 i 个兵站第 i / 8 圈、第 i % 8 个方位
func _slot_point(i: int) -> Vector2:
	var ring := i / 8
	var angle := TAU * float(i % 8) / 8.0 + float(ring) * 0.39
	return rally_point + Vector2.from_angle(angle) * (48.0 + 36.0 * float(ring))


func _on_tier_changed(player_id: int, tier: int) -> void:
	if player_id == player.id and tier >= 2:
		attack_size = attack_size_t2


func _report(message: String) -> void:
	report.emit("%s 军队 %s" % [player.faction, message])


## 调试和模拟日志用
func status_line() -> String:
	var extra := ""
	match state:
		State.ATTACK:
			extra = " -> (%.0f, %.0f)" % [_attack_point.x, _attack_point.y]
		State.DEFEND:
			extra = " @ (%.0f, %.0f)" % [defend_point.x, defend_point.y]
		_:
			extra = ""
	return "军队 %s%d 人%s" % [state_name(), _army().size(), extra]
```


##### `scripts/ai/faction_ai.gd`（修改，整文件替换，435 行）

```gdscript
extends Node
## 势力 AI 的经济脑：补农民、分配采集、按建造规则表造建筑、生产、研究、升二本。
## 友方和敌方各一个实例，每 think_interval 秒思考一次。
## 军队什么时候进攻、什么时候回防是 PR4 的 ArmyBrain；这里只管把经济和科技跑起来。
## 用 World.add_level_node() 挂到世界下，重开关卡时自动释放。
##
## 思考顺序（每项都会花钱，排在前面的优先）：
##   1. 补农民、给闲着的工人派活、给没人建的工地派人
##   2. 建造规则表：人口不够先造房子，然后兵营 -> 升二本 -> 铁匠铺 / 战争磨坊 -> 祭坛 -> 法师建筑 -> 塔
##      钱不够就"攒钱"（_saving_for），攒钱期间生产和研究暂停，房子照造
##   3. 研究、生产

const WorkerScript := preload("res://scripts/units/worker.gd")
const BuildingScript := preload("res://scripts/buildings/building.gd")

## 模拟和调试用的日志，例如 "human 开始建造 兵营"
signal report(message: String)

## 两个势力各用哪套建筑和兵种。army 是按科技等级分的出兵权重表
const FACTIONS := {
	"human": {
		"worker": "hu_peasant", "hall": "hu_town_hall", "house": "hu_farm", "barracks": "hu_barracks",
		"smith": "hu_blacksmith", "caster_house": "hu_arcane_sanctum", "tower": "hu_guard_tower",
		"altar": "hu_altar_of_kings",
		"army": {
			1: [["hu_footman", 3], ["hu_rifleman", 2]],
			2: [["hu_footman", 2], ["hu_rifleman", 2], ["hu_priest", 1], ["hu_sorceress", 1]],
		},
	},
	"orc": {
		"worker": "or_peon", "hall": "or_great_hall", "house": "or_orc_burrow", "barracks": "or_barracks",
		"smith": "or_war_mill", "caster_house": "or_spirit_lodge", "tower": "or_watch_tower",
		"altar": "or_altar_of_storms",
		"army": {
			1: [["or_grunt", 3], ["or_headhunter", 2]],
			2: [["or_grunt", 2], ["or_headhunter", 2], ["or_shaman", 1]],
		},
	},
}

## 攒钱买某样东西时，手里还要留这么多金子周转（补农民、造房子）
const SAVING_BUFFER := 60
## 建筑选址的外扩格数。每栋建筑周围 2 格内不能有别的障碍，所以任意两栋建筑之间、
## 建筑和树之间至少留 64 像素。留 1 格（32 像素）时，派去施工的工人会被来往的采集工人
## 堵在缝里走不动（模拟实测卡了 50 秒）
const SITE_MARGIN := 2

var player: PlayerState
var hall: BuildingScript               # 主基地
var rally_point := Vector2.ZERO        # 新兵集合点，由关卡设置
var faction: String = "human"
var think_interval: float = 2.0
var target_workers: int = 12           # 农民养到多少个为止
var gold_workers: int = 5              # 其中几个采金，其余伐木
var tier2_minute: float = 3.0          # 开局第几分钟开始攒钱升二本
var food_margin: int = 6               # 剩余人口少于这个数就造房子
var army_cap: int = 12                 # 没有进攻任务时最多养这么多兵；PR4 的军队大脑会放开
var army_cap_t1: int = 12              # 一本时的兵力上限（关卡配置可以覆盖）
var army_cap_t2: int = 24              # 二本时的

## 关卡配置（data/levels.json 的 sides.X.ai）可以覆盖的参数，按类型分开，覆盖时好转换
const INT_FIELDS := ["target_workers", "gold_workers", "food_margin", "army_cap_t1", "army_cap_t2"]
const FLOAT_FIELDS := ["think_interval", "tier2_minute"]

var _cfg: Dictionary = {}
var _rules: Array = []                 # 建造规则表
var _timer: float = 1.0
var _saving_for: String = ""           # 正在攒钱要买的东西（建筑 key 或 "tier2"）


## 加入场景树之前调用
func configure(faction_name: String) -> void:
	faction = faction_name
	_cfg = FACTIONS[faction_name]
	_build_rules()


func _ready() -> void:
	var c: Dictionary = DataRegistry.constants.get("ai", {})
	think_interval = float(c.get("think_interval", 2.0))
	target_workers = int(c.get("target_workers", 12))
	gold_workers = int(c.get("gold_workers", 5))
	tier2_minute = float(c.get("tier2_minute", 3.0))
	food_margin = int(c.get("food_margin", 6))
	army_cap_t1 = int(c.get("army_cap_t1", 12))
	army_cap_t2 = int(c.get("army_cap_t2", 24))
	army_cap = army_cap_t1
	World.unit_trained.connect(_on_unit_trained)
	EventBus.tier_changed.connect(_on_tier_changed)


## 用关卡配置覆盖参数。加进场景树之后调用（_ready 已经把默认值填好了）
func apply_overrides(values: Dictionary) -> void:
	for key in INT_FIELDS:
		if values.has(key):
			set(key, int(values[key]))
	for key in FLOAT_FIELDS:
		if values.has(key):
			set(key, float(values[key]))
	for key in values:
		if not (INT_FIELDS.has(key) or FLOAT_FIELDS.has(key)):
			push_warning("faction_ai: 不认识的参数 %s，忽略了" % key)
	army_cap = army_cap_t2 if player.tier >= 2 else army_cap_t1


func _physics_process(delta: float) -> void:
	_timer -= delta
	if _timer <= 0.0:
		_timer = think_interval
		think()


## 难度：采集倍率和思考频率。敌方用；友方保持 1.0
func set_difficulty(income_mult: float, interval: float) -> void:
	player.income_mult = income_mult
	think_interval = interval


# ---------------------------------------------------------------------------
# 思考
# ---------------------------------------------------------------------------

func think() -> void:
	if hall == null or not is_instance_valid(hall) or hall.dead:
		hall = _find_hall()
		if hall == null:
			return
	_tick_workers()
	_tick_construction()
	_tick_research()
	_tick_production()


## 补农民、分配采集、给没人建的工地派人
func _tick_workers() -> void:
	var workers := _workers()
	# 补农民：队列里已经排着就不重复排
	if workers.size() < target_workers and hall.is_constructed and not hall.queue.has(_cfg["worker"]):
		var w := DataRegistry.get_unit(_cfg["worker"])
		if player.food_used + World.queued_food(player) + w.food <= player.food_cap and player.can_afford(w.gold, w.lumber):
			hall.queue_unit(_cfg["worker"])
	# 分配采集：编号靠前的采金，其余伐木。已经在干该干的活的不打扰
	var has_gold := World.find_resource("gold", hall.center(), 1600.0) != null
	for i in workers.size():
		var w = workers[i]
		if w.is_constructing() or w.job == WorkerScript.Job.TO_DEPOT:
			continue
		var want := "gold" if (has_gold and i < gold_workers) else "lumber"
		if w.is_busy() and w.resource_type == want:
			continue
		_assign_gather(w, want, i)
	# 建到一半没人管的建筑（建造者死了或被叫走）：再派一个
	for b in World.buildings_of(player):
		if not b.is_constructed and b.builders.is_empty():
			var builder = _pick_builder(workers, b.center())
			if builder != null:
				builder.order_construct(b)


## 按规则表从上往下找第一件该做且还没做的事
func _tick_construction() -> void:
	_saving_for = ""
	for rule in _rules:
		if not rule["when"].call():
			continue
		var key: String = rule["key"]
		var done := player.tier >= 2 if key == "tier2" else World.count_buildings(player, key, true) >= int(rule["max"])
		if done:
			continue
		if key != "tier2" and not _requirements_met(key):
			continue
		if key == "tier2" and hall.is_busy():
			continue
		var gold_cost := 0
		var lumber_cost := 0
		if key == "tier2":
			var next := DataRegistry.get_building(hall.stats.upgrades_to)
			gold_cost = next.gold
			lumber_cost = next.lumber
		else:
			var b := DataRegistry.get_building(key)
			gold_cost = b.gold
			lumber_cost = b.lumber
		if not player.can_afford(gold_cost + SAVING_BUFFER, lumber_cost):
			# 钱不够：开始攒钱。规则表里靠后的东西、生产和研究都先让路
			if not rule.get("urgent", false):
				_saving_for = key
				return
			continue
		if key == "tier2":
			if hall.start_hall_upgrade():
				report.emit("%s 开始升二本" % faction)
			return
		if _start_building(key):
			return


func _tick_research() -> void:
	if _saving_for != "":
		return
	for b in World.buildings_of(player):
		if not b.is_constructed or b.stats.researches.is_empty() or b.is_busy():
			continue
		for key in b.stats.researches:
			if b.can_start_research(key) and player.gold >= _research_cost(key) + SAVING_BUFFER:
				b.start_research(key)
				report.emit("%s 开始研究 %s %d 级" % [faction, _upgrade_name(key), player.upgrade_level(key) + 1])
				return


func _tick_production() -> void:
	if _saving_for != "":
		return
	var army := _army_count()
	if army >= army_cap:
		return
	for b in World.buildings_of(player):
		# 主基地只出农民；队列里排 2 个就够了，钱留着干别的
		if not b.is_constructed or b.stats.trains.is_empty() or b.stats.is_depot or b.queue.size() >= 2:
			continue
		var key := _pick_unit(b)
		if key != "" and b.queue_unit(key):
			army += 1
		if army >= army_cap:
			return


# ---------------------------------------------------------------------------
# 内部
# ---------------------------------------------------------------------------

func _build_rules() -> void:
	var barracks: String = _cfg["barracks"]
	var house: String = _cfg["house"]
	_rules = [
		# 人口快满了：最急，攒钱期间也照造。但同一时间只造一个，
		# 否则上一个还没建完、人口还是不够，AI 会一单接一单地下单
		{"key": house, "max": 99, "urgent": true,
			"when": func() -> bool:
				return player.food_cap - player.food_used < food_margin and not _has_one_under_construction(house)},
		{"key": barracks, "max": 1, "when": func() -> bool: return true},
		{"key": "tier2", "max": 1,
			"when": func() -> bool: return GameClock.now >= tier2_minute * 60.0 and World.has_building(player, barracks)},
		{"key": _cfg["smith"], "max": 1, "when": func() -> bool: return World.has_building(player, barracks)},
		# 祭坛只有友方需要（英雄复活点）
		{"key": _cfg["altar"], "max": 1,
			"when": func() -> bool: return player.team == World.TEAM_ALLY and World.has_building(player, barracks)},
		{"key": _cfg["caster_house"], "max": 1, "when": func() -> bool: return player.tier >= 2},
		{"key": _cfg["tower"], "max": 2, "when": func() -> bool: return player.tier >= 2},
		{"key": barracks, "max": 2, "when": func() -> bool: return player.tier >= 2},
	]


## 这栋建筑的科技前置（科技等级、前置建筑）是否满足
func _requirements_met(key: String) -> bool:
	var b := DataRegistry.get_building(key)
	if player.tier < b.requires_tier:
		return false
	for req in b.requires_buildings:
		if not World.has_building(player, req):
			return false
	return true


## 是否有某 key 的建筑正在建（工地已经放下、还没建好）
func _has_one_under_construction(key: String) -> bool:
	return World.count_buildings(player, key, true) > World.count_buildings(player, key, false)


func _workers() -> Array:
	var result: Array = []
	for u in World.alive_units_of(player):
		if u.stats.kind == "worker":
			result.append(u)
	return result


func _army_count() -> int:
	var n := 0
	for u in World.alive_units_of(player):
		if u.stats.kind == "unit":
			n += 1
	return n


func _find_hall() -> BuildingScript:
	for b in World.buildings_of(player):
		if b.is_constructed and b.stats.is_main_hall:
			return b
	return null


## 给工人派采集任务。kind = "gold" / "lumber"
func _assign_gather(w, kind: String, index: int) -> void:
	var node = World.find_resource(kind, w.global_position, 2400.0)
	if node != null:
		w.order_gather(node, hall, index % 4)


## 挑一个工人去干活：优先找伐木的、离 near 最近的，手里背着资源的不叫
func _pick_builder(workers: Array, near: Vector2) -> Node:
	for round_index in range(2):
		var best: Node = null
		var best_dist := INF
		for w in workers:
			if w.is_constructing() or w.job == WorkerScript.Job.TO_DEPOT:
				continue
			# 第一轮只找伐木的（采金的最好别动，保证金币收入），第二轮随便
			if round_index == 0 and w.resource_type != "lumber":
				continue
			var d: float = w.global_position.distance_to(near)
			if d < best_dist:
				best_dist = d
				best = w
		if best != null:
			return best
	return null


## 按权重随机挑一个这栋建筑能训练的单位；都训练不了返回 ""
func _pick_unit(b: BuildingScript) -> String:
	var table: Array = _cfg["army"].get(player.tier, _cfg["army"][1])
	var options: Array = []
	var total := 0
	for entry in table:
		if b.can_queue_unit(entry[0]):
			options.append(entry)
			total += int(entry[1])
	if options.is_empty():
		return ""
	var roll := World.rng.randi_range(1, maxi(1, total))
	for entry in options:
		roll -= int(entry[1])
		if roll <= 0:
			return entry[0]
	return options[0][0]


## 花钱、找地、派人，放下一栋建筑的工地。返回 false = 没成功（钱没扣）
func _start_building(key: String) -> bool:
	var cost := DataRegistry.get_building(key)
	var workers := _workers()
	var builder = _pick_builder(workers, hall.center())
	if builder == null:
		return false
	var site := _find_site(cost.size)
	if site == Rect2i():
		report.emit("%s 找不到地方建 %s" % [faction, cost.name_cn])
		return false
	if not player.spend(cost.gold, cost.lumber):
		return false
	var building := World.spawn_building(key, player, site, 0.0)
	builder.order_construct(building)
	_saving_for = ""
	report.emit("%s 开始建造 %s" % [faction, cost.name_cn])
	return true


## 在主基地周围找一块空地：外扩 SITE_MARGIN 格都要空、离主基地 520 像素内、和主基地之间走得通。
## 建筑会朝着集结点那一侧长。找不到返回空的 Rect2i
func _find_site(size: Vector2i) -> Rect2i:
	var toward := (rally_point - hall.center()).normalized()
	var anchor := PathGrid.to_cell(hall.center() + toward * 176.0)
	var from := hall.approach_point(rally_point, 24.0)
	for r in range(0, 18):
		for cell in _ring(anchor, r):
			var site := Rect2i(cell, size)
			if _site_ok(site, from):
				return site
	return Rect2i()


func _site_ok(site: Rect2i, from: Vector2) -> bool:
	if not PathGrid.is_rect_free(site, SITE_MARGIN):
		return false
	var c := PathGrid.cells_to_rect(site).get_center()
	if c.distance_to(hall.center()) > 520.0:
		return false
	# 放下去之前先确认主基地到它门口有路（放下去它自己就是障碍了）
	var entry := c + (hall.center() - c).normalized() * (maxf(site.size.x, site.size.y) * 16.0 + 24.0)
	return PathGrid.has_path(from, entry)


## 离 center 切比雪夫距离正好为 r 的所有格子（中心附近、由近到远搜索用）
func _ring(center: Vector2i, r: int) -> Array:
	var result: Array = []
	if r == 0:
		result.append(center)
		return result
	for x in range(center.x - r, center.x + r + 1):
		result.append(Vector2i(x, center.y - r))
		result.append(Vector2i(x, center.y + r))
	for y in range(center.y - r + 1, center.y + r):
		result.append(Vector2i(center.x - r, y))
		result.append(Vector2i(center.x + r, y))
	return result


func _research_cost(key: String) -> int:
	return int(DataRegistry.upgrade_level_info(key, player.upgrade_level(key) + 1).get("gold", 0))


func _upgrade_name(key: String) -> String:
	return String(DataRegistry.const_value("upgrades.%s.name_cn" % key, key))


# ---------------------------------------------------------------------------
# 信号处理
# ---------------------------------------------------------------------------

## 新单位出营。工人马上派活，不用等下一个思考周期
func _on_unit_trained(_building: Node, unit: Node) -> void:
	if unit.player != player or unit.stats.kind != "worker":
		return
	var gold_count := 0
	for w in _workers():
		if w.resource_type == "gold" and w.job != WorkerScript.Job.NONE:
			gold_count += 1
	var want := "gold" if gold_count < gold_workers else "lumber"
	if World.find_resource("gold", hall.center(), 1600.0) == null:
		want = "lumber"
	_assign_gather(unit, want, World.next_slot())


func _on_tier_changed(player_id: int, tier: int) -> void:
	if player_id == player.id and tier >= 2:
		army_cap = army_cap_t2
		report.emit("%s 升到二本（%s）" % [faction, GameClock.format(GameClock.now)])


## 调试和模拟日志用：一行状态
func status_line() -> String:
	return "%s 金%d 木%d 人口%d/%d 农%d 兵%d T%d%s" % [faction, player.gold, player.lumber,
		player.food_used, player.food_cap, _workers().size(), _army_count(), player.tier,
		" 攒钱中:" + _saving_for if _saving_for != "" else ""]
```


##### `scripts/core/event_bus.gd`（修改，整文件替换，26 行）

```gdscript
extends Node
## 游戏级事件总线（autoload：EventBus）。只放信号，不放逻辑。
## HUD、音效、关卡管理这类"关心发生了什么但不参与逻辑"的模块监听这里，
## 单位和建筑的生成 / 受伤 / 死亡信号在 World 上。

## 一条需要给玩家看的提示（"友军基地遭受攻击"等）
signal alert(message: String, world_pos: Vector2)

## 玩家对 AI 队友发了信号。kind = "attack" / "defend"（PR4）
signal ally_signal(kind: String, world_pos: Vector2)

## 某势力升到新科技等级（PR2 起由建筑升级触发）
signal tier_changed(player_id: int, tier: int)

## 中立营地被清掉（PR6）
signal camp_captured(camp)

## 英雄升级（PR5）
signal hero_leveled_up(hero, new_level: int)

## 关卡结束。result = "victory" / "defeat"（PR7）
signal level_ended(result: String)

## 玩家在暂停菜单里选了"重新开始"或"返回关卡选择"（PR7）。由 shell.gd 处理
signal restart_requested
signal return_to_menu_requested
```


##### `scripts/data/data_registry.gd`（修改，整文件替换，179 行）

```gdscript
extends Node
## 数据注册表（autoload：DataRegistry）。启动时把 data/ 下的 JSON 读成内存对象。
## 改数值的流程：改 tools/import_wc3_data.py 里的名单（兵种 / 建筑数值），
## 或 data/constants.json（规则参数）、data/heroes.json 和 data/skills.json（英雄与技能）、
## data/camps.json（中立营地）、data/levels.json（关卡），然后重跑导入脚本（只有兵种建筑数值需要）、重启游戏。

var units: Dictionary = {}        # key -> UnitStats（含召唤物）
var buildings: Dictionary = {}    # key -> BuildingStats
var heroes: Dictionary = {}       # key -> HeroStats
var skills: Dictionary = {}       # key -> SkillData
var autocast: Dictionary = {}     # key -> 普通单位自动施法的参数
var hero_rules: Dictionary = {}   # heroes.json 里的 rules
var camps: Dictionary = {}        # key -> camps.json 里的营地定义（原始字典）
var maps: Dictionary = {}         # key -> levels.json 里的地图（原始字典）
var levels: Dictionary = {}       # key -> levels.json 里的关卡（原始字典）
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


##### `scripts/systems/camp.gd`（修改，整文件替换，218 行）

```gdscript
extends Node2D
## 中立营地：地图上一群守卫（野怪）加一份奖励。谁清掉守卫，奖励就归谁那一方。
## 生成用 World.spawn_camp(营地 key, 位置)。
##
## 守卫：中立阵营，见谁都打，但只在营地附近转（单位自带的索敌范围和追击距离），
##       待命时回血。守卫的行为全在 unit.gd 里，这里只负责摆人和数人头。
## 奖励类型（data/camps.json 里每个营地的 kind）：
##   economy   立刻给清营一方金和木，之后采集收入提高
##   reinforce 每隔一段时间派几个援军到清营一方的主基地
##   tech      清营一方的主基地立刻免费升二本（已二本则免费研究）
##   boss      大额金币 + 清营一方英雄三围提升
## 不刷新。一个营地只能被清一次。清掉时发 EventBus.camp_captured。

signal captured(camp: Node)

## 守卫站位的圈：第一个 60 像素，之后每多一个远 22 像素
const GUARD_RING_START := 60.0
const GUARD_RING_STEP := 22.0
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
	World.unit_died.connect(_on_unit_died)
	World.register_camp(self)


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
	draw_string(ThemeDB.fallback_font, Vector2(-70.0, -108.0), text, HORIZONTAL_ALIGNMENT_LEFT, 160, 13, color)
```


##### `scripts/systems/hero_command.gd`（修改，整文件替换，195 行）

```gdscript
extends Node
## 英雄指令：把鼠标和快捷键翻译成英雄的命令。玩家只控英雄，所以不需要框选和编队。
##   右键          = 移动；点到敌人身上 = 攻击它
##   A 再左键      = 攻击移动（再按一次 A 取消）
##   S / H         = 停止 / 驻守
##   空格 / F1     = 镜头回到英雄
##   Q W E R       = 放对应位置的技能。还没学的：直接学（PR5）
##   Ctrl + Q W E R = 给已经学会的技能升一级（PR5）
##   左键          = 正在选技能目标时，确认目标点 / 目标单位（PR5）
##   Alt + 左键    = 让 AI 队友进攻此处（PR4）
##   Alt + 右键    = 让 AI 队友防守此处（PR4）
## 选目标时按右键或 Esc 取消。

const HeroScript := preload("res://scripts/units/hero.gd")
const SignalMarkerScript := preload("res://scripts/systems/signal_marker.gd")
const BuildingScript := preload("res://scripts/buildings/building.gd")

const SKILL_ACTIONS := ["skill_1", "skill_2", "skill_3", "skill_4"]
const SKILL_KEYS := ["Q", "W", "E", "R"]

var hero: HeroScript
var _pending_attack_move := false
var _aiming := -1                  # 正在给第几个技能选目标（-1 = 没有）


## 关卡生成英雄后调用。英雄始终处于选中状态
func bind_hero(unit: HeroScript) -> void:
	hero = unit
	hero.is_selected = true


func _unhandled_input(event: InputEvent) -> void:
	# 给队友发信号不依赖英雄（英雄死了也能发）
	if event.is_action_pressed("signal_attack"):
		_send_signal("attack")
		return
	if event.is_action_pressed("signal_defend"):
		_send_signal("defend")
		return
	if event.is_action_pressed("pause"):
		# 正在选技能目标或攻击移动：Esc 只取消这个，并且吞掉这一下，不让 HUD 的暂停菜单弹出来。
		# 本节点在场景树里排在 HUD 后面，会先收到未处理的输入
		if _aiming >= 0 or _pending_attack_move:
			_cancel_aim()
			get_viewport().set_input_as_handled()
		return
	if hero == null or not is_instance_valid(hero):
		return
	for i in SKILL_ACTIONS.size():
		if event.is_action_pressed(SKILL_ACTIONS[i]):
			if Input.is_key_pressed(KEY_CTRL):
				_try_learn(i)
			else:
				_press_skill(i)
			return
	# 正在选技能目标：左键确认，右键取消。别的指令先不响应
	if _aiming >= 0:
		if event.is_action_pressed("select_click"):
			_confirm_aim(hero.get_global_mouse_position())
		elif event.is_action_pressed("cmd_move"):
			_cancel_aim()
		return
	if hero.dead:
		return
	if event.is_action_pressed("cmd_move"):
		# 点到敌人身上 = 攻击它，点空地 = 移动
		var click := hero.get_global_mouse_position()
		var target = World.pick_hostile_at(click, 18.0, hero.player)
		if target != null:
			hero.issue_attack(target)
		else:
			hero.issue_move(click)
	elif event.is_action_pressed("cmd_attack_move"):
		_pending_attack_move = not _pending_attack_move
	elif event.is_action_pressed("select_click") and _pending_attack_move:
		_pending_attack_move = false
		hero.issue_attack_move(hero.get_global_mouse_position())
	elif event.is_action_pressed("cmd_stop"):
		hero.stop()
	elif event.is_action_pressed("cmd_hold"):
		hero.hold_position()
	elif event.is_action_pressed("hero_center"):
		var cam := get_viewport().get_camera_2d()
		if cam != null and cam.has_method("jump_to"):
			cam.jump_to(hero.global_position)


# ---------------------------------------------------------------------------
# 技能
# ---------------------------------------------------------------------------

## 按了一下技能键。还没学：学它。学了：按技能的类型，要么直接放，要么进入选目标
func _press_skill(index: int) -> void:
	if hero.dead:
		return
	var data: SkillData = hero.skill_data(index)
	if hero.skill_level(index) == 0:
		if hero.can_learn(index):
			_learn(index)
		else:
			_say("%s：%s" % [data.name_cn, hero.cannot_learn_reason(index)])
		return
	match data.target:
		"passive":
			_say("%s 是被动技能" % data.name_cn)
		"none":
			_cast_or_say(index, Vector2.ZERO, null)
		_:
			_aiming = index


## Ctrl + 技能键：升一级
func _try_learn(index: int) -> void:
	if hero.dead:
		return
	if hero.skill_level(index) == 0:
		_say("%s 还没学，直接按 %s 学会它" % [hero.skill_data(index).name_cn, SKILL_KEYS[index]])
		return
	if hero.can_learn(index):
		_learn(index)
	else:
		_say("%s：%s" % [hero.skill_data(index).name_cn, hero.cannot_learn_reason(index)])


func _learn(index: int) -> void:
	var name := hero.skill_data(index).name_cn
	hero.learn_skill(index)
	_say("学会了 %s %d 级" % [name, hero.skill_level(index)])


func _cast_or_say(index: int, target_pos: Vector2, target) -> void:
	if hero.cast_skill(index, target_pos, target):
		return
	_say("%s：%s" % [hero.skill_data(index).name_cn, hero.cannot_cast_reason(index)])


## 选目标时点了左键：按技能类型在点击处找目标
func _confirm_aim(click: Vector2) -> void:
	var index := _aiming
	_aiming = -1
	var data: SkillData = hero.skill_data(index)
	var target = null
	match data.target:
		"enemy":
			target = World.pick_hostile_at(click, 20.0, hero.player)
			if target == null or target is BuildingScript:
				_say("%s：要点一个敌方单位" % data.name_cn)
				return
		"ally":
			target = World.pick_ally_at(click, 20.0, hero.player)
			if target == null:
				_say("%s：要点一个己方单位或建筑" % data.name_cn)
				return
	_cast_or_say(index, click, target)


func _cancel_aim() -> void:
	_aiming = -1
	_pending_attack_move = false


## 正在选目标时给玩家看的提示；没在选返回空串
func aiming_text() -> String:
	if _aiming < 0 or hero == null or not is_instance_valid(hero):
		return ""
	return "给【%s】选目标：左键确认，右键或 Esc 取消" % hero.skill_data(_aiming).name_cn


func is_aiming() -> bool:
	return _aiming >= 0


## 是否正等着玩家点一个攻击移动的目标点（镜头 / 鼠标样式会用到）
func is_aiming_attack_move() -> bool:
	return _pending_attack_move


## 提示文字发到 EventBus.alert，主场景负责显示
func _say(message: String) -> void:
	var pos: Vector2 = hero.global_position if hero != null and is_instance_valid(hero) else Vector2.ZERO
	EventBus.alert.emit(message, pos)


# ---------------------------------------------------------------------------
# 信号
# ---------------------------------------------------------------------------

## 给 AI 队友发信号，并在地上画个标记
func _send_signal(kind: String) -> void:
	var cam := get_viewport().get_camera_2d()
	var pos: Vector2 = cam.get_global_mouse_position() if cam != null else Vector2.ZERO
	EventBus.ally_signal.emit(kind, pos)
	var marker: SignalMarkerScript = SignalMarkerScript.new()
	marker.setup(pos, kind)
	World.add_effect(marker)
```


##### `scripts/systems/level_builder.gd`（修改，整文件替换，147 行）

```gdscript
extends RefCounted
## 关卡搭建：读 data/levels.json，把地图、两个基地、中立营地摆出来。
## PR2–PR6 这里是写死的开发地图；PR7 起开发地图就是 "standard" 这一关，数值一点没变，
## 所以双 AI 模拟的时间线不变。全部是静态函数，直接操作 World 和 PathGrid 两个 autoload。
## 地图只写友方这一侧（左下），敌方那一侧（右上）是它绕地图中心旋转 180 度的镜像。

const FactionAIScript := preload("res://scripts/ai/faction_ai.gd")
const ArmyBrainScript := preload("res://scripts/ai/army_brain.gd")
const ResourceScript := preload("res://scripts/buildings/resource_node.gd")

const DEFAULT_LEVEL := "standard"
const SIDE_FACTIONS := {"ally": "human", "enemy": "orc"}
const SIDE_TEAMS := {"ally": 0, "enemy": 1}      # World.TEAM_ALLY / World.TEAM_ENEMY


## 按 order 排好的关卡 key
static func level_keys() -> Array:
	return DataRegistry.level_keys()


## 摆出一关。返回 {"ally": {...}, "enemy": {...}, "camps": [...], "level": 关卡定义, "hero_spawn": 英雄出生点}，
## 每个势力是 {"player": 势力, "hall": 主基地, "ai": 势力 AI, "army": 军队大脑}
static func build_level(level_key: String) -> Dictionary:
	var level: Dictionary = DataRegistry.get_level(level_key)
	var map: Dictionary = DataRegistry.get_map(String(level.get("map", "")))
	var cells := Vector2i(int(map["cells"][0]), int(map["cells"][1]))
	var rect := Rect2(Vector2.ZERO, Vector2(cells.x, cells.y) * 32.0)
	World.reset()
	World.map_rect = rect
	# 关卡从第 0 秒开始计时：冷却、buff 的到期时间都是按 GameClock.now 算的
	GameClock.reset()
	PathGrid.setup(rect)
	var tree_lumber := float(DataRegistry.const_value("economy.tree_lumber", 40))
	# 中部的岩石和树：摆一份，再摆它旋转 180 度的镜像，保证双方对称。
	# 有的岩石互为镜像，转完会和自己重合，所以先去重再生成
	var rock_cells := {}
	for r in _rects(map.get("rocks", [])):
		rock_cells[r] = true
		rock_cells[_rotate_rect(r, cells)] = true
	for r in rock_cells:
		World.spawn_resource(ResourceScript.Kind.ROCK, r)
	var tree_cells := {}
	for c in _cells(map.get("middle_trees", [])):
		tree_cells[c] = true
		tree_cells[_rotate_cell(c, cells)] = true
	for c in tree_cells:
		World.spawn_resource(ResourceScript.Kind.LUMBER, Rect2i(c, Vector2i(1, 1)), tree_lumber)
	# 两个基地：友方照配置摆，敌方摆友方的镜像
	var ally_trees: Array[Vector2i] = _cells(map.get("ally_trees", []))
	var sides := {}
	for side in ["ally", "enemy"]:
		var hall_cells := _rect(map["ally_hall"])
		var mine_cells := _rect(map["ally_mine"])
		var rally := _vec2(map["ally_rally"])
		var trees: Array[Vector2i] = ally_trees
		if side == "enemy":
			trees = []
			for c in ally_trees:
				trees.append(_rotate_cell(c, cells))
			hall_cells = _rotate_rect(hall_cells, cells)
			mine_cells = _rotate_rect(mine_cells, cells)
			rally = Vector2(rect.size.x, rect.size.y) - rally
		var options: Dictionary = level.get("sides", {}).get(side, {})
		sides[side] = place_base(SIDE_FACTIONS[side], SIDE_TEAMS[side], hall_cells, mine_cells, trees, rally,
			int(options.get("start_gold", 500)), int(options.get("start_lumber", 150)),
			float(options.get("income_mult", 1.0)), options.get("ai", {}), options.get("army", {}))
	# 中立营地：友方这一侧摆一份，再摆旋转 180 度的镜像
	var camps: Array = []
	for c in level.get("camps", []):
		var pos := _vec2(c["pos"])
		camps.append(World.spawn_camp(String(c["key"]), pos))
		camps.append(World.spawn_camp(String(c["key"]), Vector2(rect.size.x, rect.size.y) - pos))
	return {"ally": sides["ally"], "enemy": sides["enemy"], "camps": camps, "level": level,
		"hero_spawn": _vec2(map.get("hero_spawn", [0, 0]))}


## 兼容旧测试的名字：开发地图就是 standard 这一关
static func build_dev_level() -> Dictionary:
	return build_level(DEFAULT_LEVEL)


## 摆一个基地：势力、主基地、金矿、树、开局的农民、势力 AI、军队大脑。
## ai_options / army_options 是关卡配置里的参数覆盖，加进场景树之后生效
static func place_base(faction: String, team: int, hall_cells: Rect2i, mine_cells: Rect2i, trees: Array,
		rally: Vector2, start_gold: int, start_lumber: int, income_mult: float,
		ai_options: Dictionary, army_options: Dictionary) -> Dictionary:
	var player := World.add_player(team, faction, start_gold, start_lumber)
	player.income_mult = income_mult
	var eco: Dictionary = DataRegistry.constants.get("economy", {})
	var hall := World.spawn_building(FactionAIScript.FACTIONS[faction]["hall"], player, hall_cells, 1.0)
	hall.rally_point = rally
	World.spawn_resource(ResourceScript.Kind.GOLD, mine_cells, float(eco.get("mine_gold", 6000)))
	for c in trees:
		World.spawn_resource(ResourceScript.Kind.LUMBER, Rect2i(c, Vector2i(1, 1)), float(eco.get("tree_lumber", 40)))
	# 开局的农民站在大厅朝金矿那一侧
	var mine_center := PathGrid.cells_to_rect(mine_cells).get_center()
	var born := hall.approach_point(mine_center, 30.0)
	var count := int(DataRegistry.const_value("ai.start_workers", 5))
	for i in count:
		World.spawn_worker(FactionAIScript.FACTIONS[faction]["worker"], player,
			born + Vector2((i - count / 2) * 28.0, (i % 2) * 28.0))
	var ai: FactionAIScript = FactionAIScript.new()
	ai.configure(faction)
	ai.player = player
	ai.hall = hall
	ai.rally_point = rally
	World.add_level_node(ai)
	ai.apply_overrides(ai_options)
	# 军队大脑：管已经造出来的部队（PR4）
	var brain: ArmyBrainScript = ArmyBrainScript.new()
	brain.configure(player, hall, rally)
	World.add_level_node(brain)
	brain.apply_overrides(army_options)
	return {"player": player, "hall": hall, "ai": ai, "army": brain}


## [[x, y], ...] -> [Vector2i, ...]
static func _cells(list) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for c in list:
		result.append(Vector2i(int(c[0]), int(c[1])))
	return result


## [[x, y, w, h], ...] -> [Rect2i, ...]
static func _rects(list) -> Array[Rect2i]:
	var result: Array[Rect2i] = []
	for r in list:
		result.append(_rect(r))
	return result


static func _rect(r) -> Rect2i:
	return Rect2i(int(r[0]), int(r[1]), int(r[2]), int(r[3]))


static func _vec2(v) -> Vector2:
	return Vector2(float(v[0]), float(v[1]))


## 格子坐标绕地图中心旋转 180 度
static func _rotate_cell(c: Vector2i, cells: Vector2i) -> Vector2i:
	return Vector2i(cells.x - 1 - c.x, cells.y - 1 - c.y)


static func _rotate_rect(r: Rect2i, cells: Vector2i) -> Rect2i:
	return Rect2i(Vector2i(cells.x - r.end.x, cells.y - r.end.y), r.size)
```


##### `scripts/systems/main.gd`（修改，整文件替换，121 行）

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
	hero = World.spawn_unit("hu_archmage", ally_player(), _bases["hero_spawn"])
	hero_command.bind_hero(hero)
	camera.jump_to(hero.global_position)
	ground.map_rect = World.map_rect
	ground.queue_redraw()
	hud.setup(self)
	World.unit_died.connect(_on_unit_died)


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


##### `scripts/systems/sim_ai_vs_ai.gd`（修改，整文件替换，339 行）

```gdscript
extends Node2D
## 双 AI 对战模拟：没有玩家，两个势力各自运营并交战若干分钟，打印时间线并做断言。
## 每个 PR 跑完都要重跑一遍，确认没有把已经做好的东西弄坏。
##
## 用法（在工程根目录）：
##   加速跑（无头，半分钟左右）：godot --headless --fixed-fps 60 --path . res://scenes/dev/sim_ai_vs_ai.tscn -- --minutes=12
##   带窗口观看（真实速度）：    godot --path . res://scenes/dev/sim_ai_vs_ai.tscn -- --minutes=12
##   参数：--minutes=N 模拟几分钟（默认 12）；--verbose 把每个势力的决策日志都打出来；
##         --level=KEY 跑哪一关（默认 standard，PR7 起）
## 退出码：0 = 断言全过，1 = 有失败。
## 注意：引擎报错（SCRIPT ERROR / ERROR）不会改变退出码，跑完要自己搜一下输出里有没有。
##      这个脚本自己有解析错误时，场景就没有脚本、不会自己退出，表现为一直不结束：
##      先跑 tests/check_scripts.gd，或者给命令加超时。
##
## PR4 起双方会真正交战，断言分两类：
##   战斗类（总是检查）：发动过进攻、确实打死了人、没有单位长时间卡在赶路状态、人口不超上限
##           对局可能是一边倒的（先手的一方堵在对方家门口，对方一直防守），所以"发动过进攻"按整场算
##   运营类：升二本、训练出过二本兵、农民有活干……只在"这一方的主基地还在"时检查。
##           主基地被拆算这一方战败，运营类检查跳过并打印战况。
##           打仗会死人，所以"出过二本兵""养过 12 个农民"按累计算，不按最后一刻还活着的算
##   "建成了二本建筑"按整场检查（至少一方建成）：被打到家门口的一方要先出兵防守，来不及盖

const LevelBuilder := preload("res://scripts/systems/level_builder.gd")

## 一个战斗单位连续"在赶路、从没停下来打过人"超过这么多秒，算卡住
const STUCK_SECONDS := 90.0
## 这么多秒之内死了这么多单位，算一场"大交战"
const FIGHT_WINDOW := 20.0
const FIGHT_MIN_DEATHS := 6
## 野怪守卫离营地中心超过这么多像素算被带跑了（PR6）
const CAMP_LEASH := 400.0
## 工地连续这么久没有建造者才算"没人管"：打仗时建造者刚被打死、过几秒才有人补上是正常的（PR7）
const ORPHAN_SECONDS := 30.0
const SIDES := ["ally", "enemy"]
const SIDE_NAMES := {"ally": "友方", "enemy": "敌方"}

@onready var ground: Node2D = $Ground

var minutes: float = 12.0
var verbose: bool = false
var level_key: String = LevelBuilder.DEFAULT_LEVEL

var _bases: Dictionary = {}
var _tier2_time: Dictionary = {}       # player_id -> 升到二本的游戏时间
var _delivered: Dictionary = {}        # player_id -> {"gold": 累计, "lumber": 累计}
var _food_violation: Dictionary = {}   # side -> 第一次超出人口上限的描述
var _houses_lost: Dictionary = {}      # side -> 被拆掉的提供人口的建筑数（房子被拆后人口短时超上限是正常的）
var _hall_fallen: Dictionary = {}      # side -> 主基地被拆的游戏时间
var _t2_trained: Dictionary = {}       # side -> 累计训练出的二本兵
var _max_workers: Dictionary = {}      # side -> 农民数量的峰值
var _death_times: Array[float] = []    # 每个单位死亡的游戏时间
var _moving_since: Dictionary = {}     # instance_id -> 开始"一直在赶路"的时间
var _orphan_since: Dictionary = {}     # 工地 instance_id -> 第一次发现没人建的游戏时间
var _stuck_violations: Array[String] = []
var _failures: Array[String] = []
var _start_ms: int = 0
var _last_stuck_check: float = 0.0


func _ready() -> void:
	_parse_args()
	_start_ms = Time.get_ticks_msec()
	_bases = LevelBuilder.build_level(level_key)
	for side in SIDES:
		var ai = _bases[side]["ai"]
		var brain = _bases[side]["army"]
		ai.report.connect(_on_report)
		brain.report.connect(_on_report)
		_delivered[_bases[side]["player"].id] = {"gold": 0, "lumber": 0}
		_t2_trained[side] = 0
		_max_workers[side] = 0
	EventBus.tier_changed.connect(_on_tier_changed)
	EventBus.camp_captured.connect(func(camp) -> void:
		var who := "没人"
		if camp.captured_by != null:
			who = "友方" if camp.captured_by.team == World.TEAM_ALLY else "敌方"
		print("[SIM %s] %s(%.0f,%.0f) 被 %s 清掉了" % [GameClock.format(GameClock.now), camp.name_cn,
			camp.global_position.x, camp.global_position.y, who]))
	World.unit_trained.connect(_on_unit_trained)
	World.resource_delivered.connect(_on_delivered)
	World.unit_died.connect(func(_unit, _killer) -> void:
		_death_times.append(GameClock.now))
	World.building_died.connect(_on_building_died)
	ground.map_rect = World.map_rect
	ground.queue_redraw()
	var gold_total := 0.0
	var lumber_total := 0.0
	var tree_count := 0
	for node in World.resource_nodes:
		if node.resource_kind() == "gold":
			gold_total += node.amount_left
		elif node.resource_kind() == "lumber":
			lumber_total += node.amount_left
			tree_count += 1
	print("[SIM] 开始：%s 分钟游戏时间；关卡 %s；友方左下（human），敌方右上（orc）" % [minutes, level_key])
	print("[SIM] 地图资源：金 %.0f，木 %.0f（%d 棵树）" % [gold_total, lumber_total, tree_count])
	print("[SIM] 中立营地：%d 个" % World.camps.size())
	_run()


func _run() -> void:
	var end := minutes * 60.0
	var next_status := 60.0
	while GameClock.now < end:
		await get_tree().physics_frame
		for side in SIDES:
			var p: PlayerState = _bases[side]["player"]
			# 全程盯着人口：已用人口任何时候都不能超过上限（多栋建筑同时排队时容易漏算）
			if p.food_used > p.food_cap and not _food_violation.has(side):
				_food_violation[side] = "%s 已用人口 %d 超过上限 %d（%s）" % [side, p.food_used, p.food_cap, GameClock.format(GameClock.now)]
			# 主基地被拆：记下时间，之后不再查这一方的运营
			var hall = _bases[side]["hall"]
			if not _hall_fallen.has(side) and (not is_instance_valid(hall) or hall.dead):
				_hall_fallen[side] = GameClock.now
				print("[SIM %s] %s的主基地被拆了" % [GameClock.format(GameClock.now), SIDE_NAMES[side]])
		if GameClock.now - _last_stuck_check >= 1.0:
			_last_stuck_check = GameClock.now
		_check_stuck()
		_track_orphan_sites()
		for side in SIDES:
			_max_workers[side] = maxi(_max_workers[side], _count_kind(_bases[side]["player"], "worker"))
		if GameClock.now >= next_status and GameClock.now < end - 0.5:
			_print_status()
			next_status += 60.0
	_finish()


# ---------------------------------------------------------------------------
# 断言
# ---------------------------------------------------------------------------

func _finish() -> void:
	_print_status()
	for side in SIDES:
		var player: PlayerState = _bases[side]["player"]
		var hall = _bases[side]["hall"]
		var ai = _bases[side]["ai"]
		var brain = _bases[side]["army"]
		var who: String = SIDE_NAMES[side]
		var fallen: float = _hall_fallen.get(side, -1.0)
		# ---- 战斗类：总是检查 ----
		if _food_violation.has(side) and int(_houses_lost.get(side, 0)) > 0:
			print("  战况: %s 的人口建筑被拆过，人口短时超过上限是正常的（%s）" % [who, _food_violation[side]])
		else:
			_check(not _food_violation.has(side), "%s全程没有超出人口上限（%s）" % [who, _food_violation.get(side, "")])
		# ---- 运营类：主基地还在才检查 ----
		if fallen >= 0.0:
			print("  战况: %s的主基地在 %s 被拆，运营类检查跳过" % [who, GameClock.format(fallen)])
			continue
		var t2_text := "%.1f 分钟" % (_tier2_time[player.id] / 60.0) if _tier2_time.has(player.id) else "没有"
		_check(player.tier >= 2, "%s在 %s 分钟内升到二本（实际：%s）" % [who, minutes, t2_text])
		var idle_workers := 0
		for u in World.alive_units_of(player):
			if u.stats.kind == "worker" and not u.is_busy():
				idle_workers += 1
		_check(_t2_trained[side] >= 1, "%s训练出过二本兵（累计 %d 个）" % [who, _t2_trained[side]])
		_check(_max_workers[side] >= ai.target_workers, "%s农民养到过 %d 个（峰值 %d 个）" % [who, ai.target_workers, _max_workers[side]])
		_check(idle_workers == 0, "%s没有闲着的农民（实际闲着 %d 个）" % [who, idle_workers])
		_check(_delivered[player.id]["gold"] >= 1000, "%s累计采金不少于 1000（实际 %d）" % [who, _delivered[player.id]["gold"]])
		_check(_delivered[player.id]["lumber"] >= 500, "%s累计采木不少于 500（实际 %d）" % [who, _delivered[player.id]["lumber"]])
		var orphan := _longest_orphan(player)
		_check(orphan < ORPHAN_SECONDS, "%s没有建到一半超过 %d 秒没人管的工地（最长没人管 %.0f 秒）" % [who, ORPHAN_SECONDS, orphan])
		_check(is_instance_valid(hall) and not hall.dead, "%s主基地还在" % who)
	# ---- 全局 ----
	var attacks: int = _bases["ally"]["army"].attack_count + _bases["enemy"]["army"].attack_count
	_check(attacks >= 1, "发动过进攻（友方 %d 次、敌方 %d 次）" % [_bases["ally"]["army"].attack_count, _bases["enemy"]["army"].attack_count])
	var t2_builders: Array[String] = []
	for side in SIDES:
		var player: PlayerState = _bases[side]["player"]
		for key in ["hu_arcane_sanctum", "or_spirit_lodge"]:
			if World.has_building(player, key):
				t2_builders.append(SIDE_NAMES[side])
				break
	_check(not t2_builders.is_empty(), "至少一方建成了二本建筑（实际：%s）" % ("、".join(t2_builders) if not t2_builders.is_empty() else "没有"))
	var biggest := _biggest_fight()
	_check(_death_times.size() >= FIGHT_MIN_DEATHS, "确实发生了战斗：死亡单位 %d 个（不少于 %d）" % [_death_times.size(), FIGHT_MIN_DEATHS])
	_check(biggest >= FIGHT_MIN_DEATHS, "至少发生过一场大交战：%d 秒内最多死亡 %d 个（不少于 %d）" % [FIGHT_WINDOW, biggest, FIGHT_MIN_DEATHS])
	_check(_stuck_violations.is_empty(), "没有战斗单位连续 %d 秒卡在赶路状态（实际 %d 个）" % [STUCK_SECONDS, _stuck_violations.size()])
	for violation in _stuck_violations:
		print("    %s" % violation)
	# ---- 营地（PR6）：野怪守在自己的营地附近，没有被路过的部队带跑 ----
	var strayed := 0
	var captured := 0
	for camp in World.camps:
		if camp.is_captured:
			captured += 1
		for g in camp.guards:
			if is_instance_valid(g) and not g.dead and g.global_position.distance_to(camp.global_position) > CAMP_LEASH:
				strayed += 1
	_check(strayed == 0, "野怪都守在营地 %d 像素以内（跑远 %d 个）" % [CAMP_LEASH, strayed])
	print("  营地：%d 个，被清掉 %d 个" % [World.camps.size(), captured])
	var real_seconds := (Time.get_ticks_msec() - _start_ms) / 1000.0
	print("== 模拟结束：%s 分钟游戏时间，实际用时 %.1f 秒 ==" % [minutes, real_seconds])
	print("  交战统计：友方进攻 %d 次、敌方进攻 %d 次；共死亡 %d 个单位；最大一场交战 %d 个单位死亡" % [
		_bases["ally"]["army"].attack_count, _bases["enemy"]["army"].attack_count, _death_times.size(), biggest])
	for failure in _failures:
		print("  失败: %s" % failure)
	print("SIM RESULT: %s" % ("PASS" if _failures.is_empty() else "FAIL"))
	World.reset()
	get_tree().quit(0 if _failures.is_empty() else 1)


func _check(condition: bool, message: String) -> void:
	if condition:
		print("  通过: %s" % message)
	else:
		_failures.append(message)


func _count_kind(player: PlayerState, kind: String) -> int:
	var n := 0
	for u in World.alive_units_of(player):
		if u.stats.kind == kind:
			n += 1
	return n


## 任意 FIGHT_WINDOW 秒内死亡单位数的最大值（衡量交战规模）
func _biggest_fight() -> int:
	if _death_times.is_empty():
		return 0
	var times := _death_times.duplicate()
	times.sort()
	var best := 0
	var start := 0
	for i in times.size():
		while times[i] - times[start] > FIGHT_WINDOW:
			start += 1
		best = maxi(best, i - start + 1)
	return best


## 每秒记一次哪些工地没有建造者。建成、被拆或者有人去建了就从名单里去掉，下次再没人管重新计时
func _track_orphan_sites() -> void:
	var seen := {}
	for side in SIDES:
		for b in World.buildings_of(_bases[side]["player"]):
			if not is_instance_valid(b) or b.is_constructed or not b.builders.is_empty():
				continue
			var id: int = b.get_instance_id()
			seen[id] = true
			if not _orphan_since.has(id):
				_orphan_since[id] = GameClock.now
	for id in _orphan_since.keys():
		if not seen.has(id):
			_orphan_since.erase(id)


## 某一方现在有没有人管的工地里，连续没人管最久的是多少秒
func _longest_orphan(player: PlayerState) -> float:
	var longest := 0.0
	for b in World.buildings_of(player):
		if is_instance_valid(b) and not b.is_constructed and b.builders.is_empty() and _orphan_since.has(b.get_instance_id()):
			longest = maxf(longest, GameClock.now - float(_orphan_since[b.get_instance_id()]))
	return longest


## 战斗单位如果一直处于"赶路"状态、从没停下来打过人，说明它卡住了。
## 工人在采集路上永远是移动状态，所以不看工人
func _check_stuck() -> void:
	# 有一方的主基地被拆，对局就已经分出胜负了：之后部队会朝已经不存在的目标反复下令，不算卡住
	if not _hall_fallen.is_empty():
		_moving_since.clear()
		return
	var now := GameClock.now
	var moving := {}
	for u in World.units:
		if u.stats.kind != "unit":
			continue
		if u.is_moving() and not u.is_attacking():
			moving[u.get_instance_id()] = u
	for id in moving:
		if not _moving_since.has(id):
			_moving_since[id] = now
		elif now - _moving_since[id] > STUCK_SECONDS:
			var u = moving[id]
			_stuck_violations.append("%s 的 %s 在 (%.0f, %.0f) 已经连续赶路 %.0f 秒（状态 %d）" % [
				"ally" if u.player.team == World.TEAM_ALLY else "enemy", u.stats.key,
				u.global_position.x, u.global_position.y, now - _moving_since[id], u.state])
			_moving_since[id] = INF
	for id in _moving_since.keys():
		if not moving.has(id):
			_moving_since.erase(id)


# ---------------------------------------------------------------------------
# 输出
# ---------------------------------------------------------------------------

func _print_status() -> void:
	for side in SIDES:
		var ai = _bases[side]["ai"]
		var brain = _bases[side]["army"]
		print("[SIM %s] %s   %s" % [GameClock.format(GameClock.now), ai.status_line(), brain.status_line()])


func _on_report(message: String) -> void:
	if verbose:
		print("[SIM %s] %s" % [GameClock.format(GameClock.now), message])


func _on_tier_changed(player_id: int, tier: int) -> void:
	if tier >= 2 and not _tier2_time.has(player_id):
		_tier2_time[player_id] = GameClock.now


## 提供人口的建筑被拆：记一笔。之后的"人口超上限"不算 AI 的错
func _on_building_died(building, _killer) -> void:
	if building.player == null or building.stats == null or building.stats.provides_food <= 0:
		return
	for side in SIDES:
		if building.player == _bases[side]["player"]:
			_houses_lost[side] = int(_houses_lost.get(side, 0)) + 1
			return


## 哪一方训练出了二本兵，记一笔（按累计算：打仗会死人，不能只看最后一刻还活着几个）
func _on_unit_trained(_building: Node, unit: Node) -> void:
	if unit.stats.kind != "unit" or unit.stats.requires_tier < 2:
		return
	for side in SIDES:
		if unit.player == _bases[side]["player"]:
			_t2_trained[side] += 1
			return


func _on_delivered(player: PlayerState, kind: String, amount: int) -> void:
	if _delivered.has(player.id) and _delivered[player.id].has(kind):
		_delivered[player.id][kind] += amount


func _parse_args() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--minutes="):
			minutes = float(arg.trim_prefix("--minutes="))
		elif arg == "--verbose":
			verbose = true
		elif arg.begins_with("--level="):
			level_key = arg.trim_prefix("--level=")
```


##### `scripts/units/unit.gd`（修改，整文件替换，890 行）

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
	# 出手时闪一下白，表示在攻击（PR9 换成攻击动画）
	body_sprite.modulate = Color(_base_modulate.r * 1.6, _base_modulate.g * 1.6, _base_modulate.b * 1.6)
	_attack_flash_time = 0.12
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


##### `scripts/units/worker.gd`（修改，整文件替换，288 行）

```gdscript
extends "res://scripts/units/unit.gd"
## 工人：采金、伐木、建造。不自动索敌。
## 势力 AI（faction_ai.gd）给它派活，之后它自己循环干到被叫走为止：
##   去资源点 -> 采集一段时间 -> 背着资源回主基地 -> 交付 -> 再去资源点
## 采集和建造必须真的走到点，所以不走"接近就算到"的规则（_path_to 的第二个参数传 false）。

const BuildingScript := preload("res://scripts/buildings/building.gd")

enum Job { NONE, TO_NODE, WORKING, TO_DEPOT, TO_SITE, CONSTRUCTING }

## 路径走完却没够着目标时，最多重新走这么多次，超过就停下等 AI 重新派活
const MAX_APPROACH_RETRIES := 6

var job: int = Job.NONE
var resource_type: String = ""     # "gold" / "lumber"，正在采什么
var resource_node: Node = null
var depot: BuildingScript = null    # 交付资源的主基地
var site: BuildingScript = null     # 正在建造的建筑
var carry_type: String = ""
var carry_amount: int = 0
var slot: int = 0                   # 采集站位槽位：同一个资源点上的工人用它错开

var _work_left: float = 0.0
var _approach_retries: int = 0
var _gold_per_trip: float = 10.0
var _lumber_per_trip: float = 10.0
var _mine_time: float = 2.0
var _chop_time: float = 4.0


func setup(stats_key: String, owner_player: PlayerState) -> void:
	super.setup(stats_key, owner_player)
	var eco: Dictionary = DataRegistry.constants.get("economy", {})
	_gold_per_trip = float(eco.get("gold_per_trip", 10))
	_lumber_per_trip = float(eco.get("lumber_per_trip", 10))
	_mine_time = float(eco.get("mine_time", 2.0))
	_chop_time = float(eco.get("chop_time", 4.0))


# ---------------------------------------------------------------------------
# 指令（势力 AI 调用）
# ---------------------------------------------------------------------------

## 去采某个资源点。depot 留空时自动找最近的主基地
func order_gather(node: Node, depot_node: BuildingScript = null, slot_index: int = -1) -> void:
	if node == null or not is_instance_valid(node) or node.is_depleted():
		_go_idle()
		return
	_leave_site()
	resource_node = node
	resource_type = node.resource_kind()
	if depot_node != null:
		depot = depot_node
	elif depot == null or not is_instance_valid(depot):
		depot = World.nearest_depot(player, global_position)
	if depot == null:
		_go_idle()
		return
	if slot_index >= 0:
		slot = slot_index
	_approach_retries = 0
	job = Job.TO_NODE
	state = State.MOVE
	_path_to(resource_node.harvest_point_near(global_position, slot), false)


## 去建某个建筑（已经放好的工地）
func order_construct(building: BuildingScript) -> void:
	if building == null or not is_instance_valid(building) or building.is_constructed:
		return
	_leave_site()
	site = building
	site.register_builder(self)
	_approach_retries = 0
	job = Job.TO_SITE
	state = State.MOVE
	_path_to(site.approach_point(global_position, 22.0), false)


## 手上的活全放下，原地待命
func cancel_job() -> void:
	_leave_site()
	_go_idle()


func is_busy() -> bool:
	return job != Job.NONE


## 采集、送资源、建造时返回 true（正在工地路上也算）
func is_constructing() -> bool:
	return job == Job.TO_SITE or job == Job.CONSTRUCTING


func _go_idle() -> void:
	job = Job.NONE
	_clear_path()
	_set_idle()


func _leave_site() -> void:
	if site != null and is_instance_valid(site):
		site.unregister_builder(self)
	site = null


# ---------------------------------------------------------------------------
# 每帧
# ---------------------------------------------------------------------------

func _tick_state(delta: float) -> void:
	match job:
		Job.TO_NODE:
			_tick_to_node(delta)
		Job.WORKING:
			_tick_working(delta)
		Job.TO_DEPOT:
			_tick_to_depot(delta)
		Job.TO_SITE:
			_tick_to_site(delta)
		Job.CONSTRUCTING:
			_tick_constructing(delta)
		_:
			super._tick_state(delta)


func _tick_to_node(delta: float) -> void:
	if _node_gone():
		if not _retarget_node():
			_go_idle()
			return
	if _follow_path(delta):
		if _in_reach(resource_node):
			job = Job.WORKING
			_work_left = _mine_time if resource_type == "gold" else _chop_time
		elif _retry_approach(resource_node.harvest_point_near(global_position, slot)):
			pass
		else:
			_go_idle()


func _tick_working(delta: float) -> void:
	velocity = Vector2.ZERO
	if _node_gone():
		# 还没采完资源就没了（树被别人砍倒）：直接回去
		_head_home()
		return
	_face_point(resource_node.center())
	_work_left -= delta
	if _work_left <= 0.0:
		var per_trip := _gold_per_trip if resource_type == "gold" else _lumber_per_trip
		carry_type = resource_type
		carry_amount = int(resource_node.take(per_trip))
		_head_home()


func _tick_to_depot(delta: float) -> void:
	if _depot_gone():
		depot = World.nearest_depot(player, global_position)
		if depot == null:
			_go_idle()
			return
		_approach_retries = 0
		_path_to(_drop_point(), false)
	if _follow_path(delta):
		if _in_reach(depot):
			_deposit()
			_back_to_node()
		elif _retry_approach(_drop_point()):
			pass
		else:
			_go_idle()


func _tick_to_site(delta: float) -> void:
	if _site_done():
		_resume_gather()
		return
	if _follow_path(delta):
		if _in_reach(site):
			job = Job.CONSTRUCTING
		elif _retry_approach(site.approach_point(global_position, 22.0)):
			pass
		else:
			_resume_gather()


func _tick_constructing(delta: float) -> void:
	if _site_done():
		_resume_gather()
		return
	velocity = Vector2.ZERO
	_face_point(site.center())
	site.add_build_progress(delta)


# ---------------------------------------------------------------------------
# 内部
# ---------------------------------------------------------------------------

func _node_gone() -> bool:
	return resource_node == null or not is_instance_valid(resource_node) or resource_node.is_depleted()


func _depot_gone() -> bool:
	return depot == null or not is_instance_valid(depot) or depot.dead or not depot.is_constructed


func _site_done() -> bool:
	return site == null or not is_instance_valid(site) or site.dead or site.is_constructed


## 站的地方够不够得着目标（资源的占地矩形，或建筑）
func _in_reach(node: Node) -> bool:
	var r: Rect2 = node.rect() if node is BuildingScript else Rect2(node.global_position, PathGrid.cells_to_rect(node.cells).size)
	var nearest := global_position.clamp(r.position, r.end)
	return global_position.distance_to(nearest) <= stats.radius + 30.0


## 走完路径却没够着：再走一次。返回 false = 重试太多次，放弃
func _retry_approach(target: Vector2) -> bool:
	_approach_retries += 1
	if _approach_retries > MAX_APPROACH_RETRIES:
		return false
	_path_to(target, false)
	return true


func _drop_point() -> Vector2:
	return depot.approach_point(global_position, 22.0)


func _head_home() -> void:
	_approach_retries = 0
	# 主基地可能在工人采集的路上被拆了（节点已经释放）：换一个；一个都没有就带着资源原地等
	if _depot_gone():
		depot = World.nearest_depot(player, global_position)
		if depot == null:
			_go_idle()
			return
	job = Job.TO_DEPOT
	_path_to(_drop_point(), false)


func _deposit() -> void:
	if carry_amount > 0:
		player.add_resource(carry_type, carry_amount)
		World.resource_delivered.emit(player, carry_type, carry_amount)
	carry_amount = 0
	carry_type = ""


func _back_to_node() -> void:
	if _node_gone() and not _retarget_node():
		_go_idle()
		return
	_approach_retries = 0
	job = Job.TO_NODE
	_path_to(resource_node.harvest_point_near(global_position, slot), false)


## 资源枯竭后找同类的最近一个。返回 false = 附近没有了
func _retarget_node() -> bool:
	if resource_type == "":
		return false
	var node = World.find_resource(resource_type, global_position, 2400.0)
	if node == null:
		return false
	order_gather(node, depot, slot)
	return true


## 建造结束后回去接着采原来的资源
func _resume_gather() -> void:
	_leave_site()
	if not _retarget_node():
		_go_idle()


func _face_point(target: Vector2) -> void:
	if absf(target.x - global_position.x) > 4.0:
		body_sprite.flip_h = target.x < global_position.x


## 死亡时把自己从工地名单里去掉，势力 AI 会另派人来建
func _on_death() -> void:
	_leave_site()
	job = Job.NONE
```


##### `scenes/main.tscn`（修改，整文件替换，25 行）

```ini
[gd_scene load_steps=6 format=3]

[ext_resource type="Script" path="res://scripts/systems/main.gd" id="1"]
[ext_resource type="Script" path="res://scripts/systems/ground.gd" id="2"]
[ext_resource type="Script" path="res://scripts/systems/hero_command.gd" id="3"]
[ext_resource type="Script" path="res://scripts/systems/game_camera.gd" id="4"]
[ext_resource type="Script" path="res://scripts/ui/hud.gd" id="5"]

[node name="Main" type="Node2D"]
script = ExtResource("1")

[node name="Ground" type="Node2D" parent="."]
script = ExtResource("2")
show_solid = true

[node name="Camera2D" type="Camera2D" parent="."]
position = Vector2(560, 1330)
script = ExtResource("4")

[node name="Hud" type="CanvasLayer" parent="."]
layer = 10
script = ExtResource("5")

[node name="HeroCommand" type="Node" parent="."]
script = ExtResource("3")
```


##### `tools/verify.bat`（修改，整文件替换，46 行）

```bat
@echo off
rem verify.bat - one-shot verification: import -> script check -> all tests -> UI bounds check.
rem Stops at the first failure and exits with a non-zero code.
rem
rem Usage (from any directory):
rem     tools\verify.bat            in PowerShell / cmd
rem     cmd //c tools\verify.bat    in Git Bash
rem Optional argument: a filter word. Only test files whose path contains it
rem are run, e.g.  tools\verify.bat pr2
rem
rem This does NOT run the AI-vs-AI simulation. From PR2 on, also run
rem scenes/dev/sim_ai_vs_ai.tscn at the end of every PR (see the PR spec).
rem
rem Keep this file ASCII only: cmd.exe parses .bat files in the console code
rem page (GBK on Chinese Windows) and UTF-8 Chinese comments break it.
setlocal
set GODOT=E:\godot\tools\godot461\Godot_v4.6.1-stable_win64_console.exe
cd /d "%~dp0.."

if not exist "%GODOT%" (
    echo [verify] Godot not found: %GODOT%
    exit /b 2
)

echo [verify] 1/4 import
"%GODOT%" --headless --path . --import --quit
if errorlevel 1 goto :fail

echo [verify] 2/4 script check
"%GODOT%" --headless --path . --script res://tests/check_scripts.gd
if errorlevel 1 goto :fail

echo [verify] 3/4 tests
"%GODOT%" --headless --fixed-fps 60 --path . --script res://tests/run_tests.gd -- %1
if errorlevel 1 goto :fail

echo [verify] 4/4 UI bounds check
"%GODOT%" --headless --path . --script res://tests/check_ui.gd
if errorlevel 1 goto :fail

echo [verify] ALL PASSED
exit /b 0

:fail
echo [verify] FAILED - fix the topmost SCRIPT ERROR first; later ones are usually side effects.
exit /b 1
```


##### `tests/cases/pr5/test_hero_command.gd`（修改，整文件替换，182 行）

```gdscript
extends "res://tests/support/test_case.gd"
## PR5 验收（英雄指令的决策逻辑）：按技能键时是"学"还是"放"、选目标的流程、
## 放不了时的提示、取消选目标。这里直接调用指令脚本的函数；真实的按键要带窗口试。

const HeroScript := preload("res://scripts/units/hero.gd")
const HeroCommandScript := preload("res://scripts/systems/hero_command.gd")

const MAP := Rect2(0, 0, 1600, 1600)

var ally: PlayerState
var enemy: PlayerState
var alerts: Array[String] = []


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 41
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	alerts = []
	listen(EventBus.alert, func(message: String, _pos: Vector2) -> void:
		alerts.append(message))


## 造英雄和指令节点
func _make(key: String) -> Dictionary:
	var hero = World.spawn_unit(key, ally, Vector2(800, 800))
	var command: HeroCommandScript = HeroCommandScript.new()
	tree.root.add_child(command)
	command.bind_hero(hero)
	await frames(2)
	return {"hero": hero, "command": command}


func test_unlearned_skill_key_learns_it() -> void:
	var made := await _make("hu_archmage")
	var hero = made["hero"]
	var command = made["command"]
	command._press_skill(0)
	eq(hero.skill_level(0), 1, "没学的技能按一下就学")
	eq(hero.skill_points, 0, "用掉技能点")
	ok(alerts.size() == 1 and alerts[0].contains("暴风雪"), "提示学会了什么：%s" % str(alerts))
	ok(not command.is_aiming(), "这一下只是学，没有进入选目标")


func test_point_skill_asks_for_target_then_casts() -> void:
	var made := await _make("hu_archmage")
	var hero = made["hero"]
	var command = made["command"]
	command._press_skill(0)                     # 学
	command._press_skill(0)                     # 已经学了：暴风雪要选点
	ok(command.is_aiming(), "进入选目标")
	ok(command.aiming_text().contains("暴风雪"), "提示里写了技能名")
	near(hero.mana, hero.max_mana(), 0.001, "还没放，法力没扣")
	command._confirm_aim(hero.global_position + Vector2(400, 0))
	ok(not command.is_aiming(), "选完退出选目标")
	eq(hero.channel_count(), 1, "开始引导暴风雪")
	near(hero.mana, hero.max_mana() - 75.0, 0.001, "扣了法力")


func test_right_click_or_escape_cancels_aiming() -> void:
	var made := await _make("hu_archmage")
	var hero = made["hero"]
	var command = made["command"]
	command._press_skill(0)
	command._press_skill(0)
	ok(command.is_aiming(), "在选目标")
	command._cancel_aim()
	ok(not command.is_aiming(), "取消")
	eq(hero.channel_count(), 0, "没有放")
	eq(command.aiming_text(), "", "没有提示")


func test_enemy_target_skill_rejects_allies_and_buildings() -> void:
	var made := await _make("hu_mountain_king")
	var hero = made["hero"]
	var command = made["command"]
	var friend = World.spawn_unit("hu_footman", ally, Vector2(900, 800))
	var foe = World.spawn_unit("or_grunt", enemy, Vector2(1000, 800))
	var hall = World.spawn_building("hu_town_hall", ally, Rect2i(30, 30, 4, 4), 1.0)
	await frames(2)
	command._press_skill(0)                     # 学风暴之锤
	command._press_skill(0)                     # 选目标
	ok(command.is_aiming(), "风暴之锤要选一个敌方单位")
	command._confirm_aim(friend.global_position)
	ok(alerts.size() >= 1 and alerts[alerts.size() - 1].contains("敌方单位"), "点到自己人：提示要点敌方单位：%s" % str(alerts[alerts.size() - 1]))
	near(hero.mana, hero.max_mana(), 0.001, "没放，法力没扣")
	command._press_skill(0)
	command._confirm_aim(hall.center())
	near(hero.mana, hero.max_mana(), 0.001, "点到建筑也不放")
	command._press_skill(0)
	command._confirm_aim(foe.global_position)
	near(hero.mana, hero.max_mana() - 75.0, 0.001, "点到敌人：放出去了")
	ok(foe._stun_until > GameClock.now, "敌人被眩晕")


func test_no_target_skill_casts_immediately() -> void:
	var made := await _make("hu_mountain_king")
	var hero = made["hero"]
	var command = made["command"]
	command._press_skill(1)                     # 学雷霆一击
	command._press_skill(1)                     # 不用选目标
	ok(not command.is_aiming(), "雷霆一击不用选目标")
	ok(hero.cooldown_left(1) > 5.0, "直接放了")


func test_passive_key_explains() -> void:
	var made := await _make("hu_mountain_king")
	var hero = made["hero"]
	var command = made["command"]
	command._press_skill(2)                     # 学重击（被动）
	command._press_skill(2)
	near(hero.cooldown_left(2), 0.0, 0.001, "被动技能没有冷却")
	ok(alerts.size() >= 1 and alerts[alerts.size() - 1].contains("被动"), "提示是被动技能")


func test_ctrl_key_upgrades_and_explains_why_not() -> void:
	var made := await _make("hu_archmage")
	var hero = made["hero"]
	var command = made["command"]
	command._try_learn(0)
	ok(alerts.size() == 1 and alerts[0].contains("还没学"), "还没学的时候 Ctrl+键：提示先按一下学")
	command._press_skill(0)                     # 学 1 级
	hero.gain_xp(200.0)                         # 2 级，1 个技能点
	command._try_learn(0)
	eq(hero.skill_level(0), 1, "2 级还不能学暴风雪 2 级")
	ok(alerts[alerts.size() - 1].contains("3 级"), "提示要 3 级：%s" % alerts[alerts.size() - 1])
	hero.gain_xp(300.0)                         # 3 级
	command._try_learn(0)
	eq(hero.skill_level(0), 2, "3 级升到暴风雪 2 级")


func test_ultimate_needs_level_6() -> void:
	var made := await _make("hu_archmage")
	var hero = made["hero"]
	var command = made["command"]
	command._press_skill(3)
	eq(hero.skill_level(3), 0, "1 级学不了大招")
	ok(alerts[alerts.size() - 1].contains("6 级"), "提示要 6 级：%s" % alerts[alerts.size() - 1])
	hero.gain_xp(2000.0)
	command._press_skill(3)
	eq(hero.skill_level(3), 1, "6 级学了大招")
	ok(not command.is_aiming(), "这一下只是学")
	command._press_skill(3)
	ok(command.is_aiming(), "再按一次才进入选目标：群体传送要选一个己方单位或建筑")


func test_hero_lines_when_dead() -> void:
	var made := await _make("hu_archmage")
	var hero = made["hero"]
	var command = made["command"]
	hero.take_damage(99999.0, null, "spell", true)
	command._press_skill(0)
	eq(hero.skill_level(0), 0, "死了不能学技能")
	ok(alerts.size() >= 1 and alerts[alerts.size() - 1].contains("倒下了"), "死亡时发提示：%s" % alerts[alerts.size() - 1])
	near(hero.respawn_time_left(), 17.0, 0.5, "在等复活")


func test_main_scene_shows_hero_panel() -> void:
	# 主场景里的英雄是英雄脚本，HUD 的英雄面板里有他的名字、等级、技能点提示和四个技能按钮（PR7 换成了 HUD）
	var inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	tree.root.add_child(inst)
	await frames(6)
	var hero = null
	for u in World.units:
		if u.stats.kind == "hero":
			hero = u
	ok(hero != null, "主场景里有一个英雄")
	if hero != null:
		ok(hero is HeroScript, "是英雄脚本")
		eq(hero.skill_count(), 4, "四个技能")
		eq(hero.skill_points, 1, "开局 1 个技能点")
	var hud = inst.get_node("Hud")
	ok(hud.hero_name_label.text.contains("大法师") and hud.hero_name_label.text.contains("Lv1"), "面板里有名字和等级：%s" % hud.hero_name_label.text)
	ok(hud.hero_status_label.text.contains("技能点"), "有技能点时提示去学技能：%s" % hud.hero_status_label.text)
	eq(hud.skill_buttons.size(), 4, "四个技能按钮")
	ok(hud.skill_buttons[0].name_text() == "暴风雪" and hud.skill_buttons[0].level_text() == "未学", "第一个按钮是没学的暴风雪")
	ok(hud.skill_buttons[3].name_text() == "群体传送", "第四个按钮是大招")
	ok(hud.help_text().contains("Alt+左键"), "按键提示里有发信号的按键")
	inst.free()
	World.reset()
```


##### `tests/cases/pr6/test_camps.gd`（修改，整文件替换，365 行）

```gdscript
extends "res://tests/support/test_case.gd"
## PR6 验收（中立营地）：数据和染色、守卫的中立阵营和活动范围、野怪回血、
## 清营只算一次、四类奖励、奖励归清营一方、援军的周期和上限、开发地图上的营地不挡主路。

const LevelBuilder := preload("res://scripts/systems/level_builder.gd")

const MAP := Rect2(0, 0, 1600, 1600)
const CAMP_POS := Vector2(800, 800)
const TROLL_KIND := "merc_troll"

var ally: PlayerState
var enemy: PlayerState
var alerts: Array[String] = []
var captured_camps: Array = []     # 每次清营时记下营地


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 43
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	alerts = []
	captured_camps = []
	listen(EventBus.alert, func(message: String, _pos: Vector2) -> void:
		alerts.append(message))
	listen(EventBus.camp_captured, func(camp: Node) -> void:
		captured_camps.append(camp))


## 造一个营地，再造一个属于 killer_team 的步兵站在 500 像素外，杀守卫时当击杀者
func _make_camp(key: String, killer_team: PlayerState) -> Dictionary:
	var camp = World.spawn_camp(key, CAMP_POS)
	var killer = World.spawn_unit("hu_footman", killer_team, CAMP_POS + Vector2(500, 0))
	await frames(2)
	return {"camp": camp, "killer": killer}


## 把营地的守卫全部杀掉
func _clear(camp, killer) -> void:
	for g in camp.guards.duplicate():
		g.take_damage(99999.0, killer, "spell", true)
	await frames(2)


func _count_trolls() -> int:
	var n := 0
	for u in World.alive_units_of(ally):
		if u.stats.key == TROLL_KIND:
			n += 1
	return n


func _first_troll():
	for u in World.alive_units_of(ally):
		if u.stats.key == TROLL_KIND:
			return u
	return null


## 点到折线的最近距离
func _distance_to_route(pos: Vector2, route: PackedVector2Array) -> float:
	var best := INF
	for i in route.size() - 1:
		var closest := Geometry2D.get_closest_point_to_segment(pos, route[i], route[i + 1])
		best = minf(best, pos.distance_to(closest))
	return best


func test_camp_data_loads() -> void:
	eq(DataRegistry.load_errors.size(), 0, "数据文件都存在且能解析")
	eq(DataRegistry.camp_keys(), ["boss_camp", "gnoll_camp", "ruin", "troll_tribe"], "四个营地")
	for key in ["nt_gnoll", "nt_gnoll_warden", "nt_troll", "nt_ogre", "nt_ogre_lord"]:
		eq(DataRegistry.get_unit(key).kind, "creep", "%s 是野怪" % key)
	eq(DataRegistry.get_unit(TROLL_KIND).kind, "unit", "巨魔援军算部队")
	ok(not DataRegistry.fighter_keys("human").has(TROLL_KIND) and not DataRegistry.fighter_keys("orc").has(TROLL_KIND),
		"援军不在任何势力的兵种表里（AI 不会去造它）")
	near(DataRegistry.get_unit("nt_gnoll").tint.r, Color("#a07a48").r, 0.001, "豺狼人的染色读到了")
	near(DataRegistry.get_unit("nt_troll").tint.a, 0.0, 0.001, "没写染色的是透明的（不染）")
	eq(DataRegistry.get_camp("gnoll_camp").get("kind", ""), "economy", "豺狼人营地是经济型")
	eq(DataRegistry.get_camp("troll_tribe").get("kind", ""), "reinforce", "巨魔部落是援军型")
	eq(DataRegistry.get_camp("ruin").get("kind", ""), "tech", "废墟是科技型")
	eq(DataRegistry.get_camp("boss_camp").get("kind", ""), "boss", "食人魔营地是首领型")


func test_camp_spawns_neutral_guards() -> void:
	ok(World.player_of_team(World.TEAM_NEUTRAL) == null, "没有营地时没有野怪阵营")
	eq(World.camps.size(), 0, "一开始没有营地")
	var camp = World.spawn_camp("gnoll_camp", CAMP_POS)
	await frames(2)
	eq(World.camps.size(), 1, "营地登记在 World 里")
	eq(camp.guards.size(), 4, "3 个豺狼人 + 1 个卫兵")
	eq(camp.alive_guard_count(), 4, "四个守卫都活着")
	ok(not camp.is_captured, "还没被清")
	var neutral := World.neutral_player()
	ok(neutral != null and neutral.team == World.TEAM_NEUTRAL, "有了野怪阵营")
	ok(World.neutral_player() == neutral, "野怪阵营只有一个")
	var tinted := 0
	for g in camp.guards:
		ok(g.player == neutral, "守卫属于野怪阵营")
		ok(World.is_hostile(g.player, ally) and World.is_hostile(g.player, enemy), "野怪和双方都敌对")
		ok(g.global_position.distance_to(CAMP_POS) < 120.0, "守卫站在营地边上")
		if g.stats.key == "nt_gnoll":
			tinted += 1
			near(g.body_sprite.modulate.r, Color("#a07a48").r, 0.001, "豺狼人的贴图被染成土黄色")
			near(g.body_sprite.modulate.a, 1.0, 0.001, "染色是不透明的")
	eq(tinted, 3, "三个染色的豺狼人")
	eq(ally.food_used, 0, "野怪不占友方人口")


func test_guards_hold_their_ground_and_chase_only_so_far() -> void:
	var camp = World.spawn_camp("gnoll_camp", CAMP_POS)
	await frames(2)
	var passerby = World.spawn_unit("hu_footman", ally, CAMP_POS + Vector2(500, 0))
	await seconds(1.5)
	near(passerby.hp, passerby.max_hp(), 0.01, "从 500 像素外路过不会被打")
	for g in camp.guards:
		ok(g.global_position.distance_to(CAMP_POS) < 120.0, "守卫没有追出去")
	# AI 的部队走到跟前也不会被打：营地是留给英雄清的，野怪不主动打 AI 的部队（PR7）
	passerby.teleport_to(CAMP_POS + Vector2(150, 0))
	await seconds(2.0)
	near(passerby.hp, passerby.max_hp(), 0.01, "AI 的部队走到 150 像素内，守卫也不主动打")
	eq(camp.guards.size(), 4, "步兵也没有主动去打野怪")
	# 英雄走近到 150 像素：守卫围上来打
	var hero = World.spawn_unit("hu_archmage", ally, CAMP_POS + Vector2(600, 0))
	await frames(1)
	hero.teleport_to(CAMP_POS + Vector2(150, 0))
	await wait_until(func() -> bool: return hero.hp < hero.max_hp() - 1.0, 120)
	ok(hero.hp < hero.max_hp() - 1.0, "英雄靠近营地会被守卫攻击")
	# 目标一下子跑出追击范围：守卫回到营地
	hero.teleport_to(CAMP_POS + Vector2(900, 0))
	passerby.teleport_to(CAMP_POS + Vector2(900, 200))
	await wait_until(func() -> bool:
		for g in camp.guards:
			if is_instance_valid(g) and g.global_position.distance_to(CAMP_POS) > 110.0:
				return false
		return true, 600)
	var far := 0
	for g in camp.guards:
		if is_instance_valid(g) and g.global_position.distance_to(CAMP_POS) > 110.0:
			far += 1
	eq(far, 0, "守卫都回到了营地（最多追 320 像素）")
	eq(camp.alive_guard_count(), 4, "守卫没死也不会再生成")


func test_idle_creeps_regenerate() -> void:
	var camp = World.spawn_camp("gnoll_camp", CAMP_POS)
	await frames(2)
	var guard = camp.guards[0]
	near(guard.max_hp(), 400.0, 0.001, "测试前提：豺狼人 400 血")
	guard.take_damage(300.0, null, "spell", true)
	near(guard.hp, 100.0, 0.01, "测试前提：打掉 300 血")
	await seconds(3.0)
	ok(guard.hp > 115.0 and guard.hp < 135.0, "待命时每秒回 2%% 最大血量（3 秒约 24 点）：%.0f" % guard.hp)
	await wait_until(func() -> bool: return guard.hp >= guard.max_hp() - 0.01, 2400)
	near(guard.hp, guard.max_hp(), 0.01, "过一会儿回满")


func test_economy_camp_pays_once() -> void:
	var made = await _make_camp("gnoll_camp", ally)
	var camp = made["camp"]
	var gold_before: int = ally.gold
	var lumber_before: int = ally.lumber
	near(ally.income_mult, 1.0, 0.001, "测试前提：收入倍率是 1")
	await _clear(camp, made["killer"])
	ok(camp.is_captured, "守卫全灭就算清营")
	ok(camp.captured_by == ally, "清营的是友方")
	eq(ally.gold, gold_before + 300, "拿到 300 金")
	eq(ally.lumber, lumber_before + 100, "拿到 100 木")
	near(ally.income_mult, 1.2, 0.001, "采集收入 +20%")
	eq(captured_camps.size(), 1, "发了一次 camp_captured")
	ok(alerts.size() >= 1 and alerts[alerts.size() - 1].contains("豺狼人营地"), "有提示：%s" % str(alerts))
	await seconds(5.0)
	eq(camp.guards.size(), 0, "营地不刷新守卫")
	# 没有守卫之后再报死亡，不会重复给奖励
	camp._on_unit_died(made["killer"], made["killer"])
	eq(ally.gold, gold_before + 300, "不会重复给奖励")
	eq(captured_camps.size(), 1, "camp_captured 只发一次")


func test_reward_goes_to_the_side_that_cleared_it() -> void:
	var made = await _make_camp("gnoll_camp", enemy)
	var ally_gold: int = ally.gold
	await _clear(made["camp"], made["killer"])
	ok(made["camp"].captured_by == enemy, "敌方清的营")
	eq(enemy.gold, 5000 + 300, "金归敌方")
	eq(ally.gold, ally_gold, "友方一分没有")
	ok(alerts.size() >= 1 and alerts[alerts.size() - 1].contains("敌方"), "提示里写的是敌方：%s" % str(alerts))


func test_no_reward_when_nobody_killed_the_last_guard() -> void:
	var camp = World.spawn_camp("gnoll_camp", CAMP_POS)
	await frames(2)
	for g in camp.guards.duplicate():
		g.take_damage(99999.0, null, "spell", true)
	await frames(2)
	ok(camp.is_captured, "也算清营")
	ok(camp.captured_by == null, "但没有人领奖")
	eq(ally.gold, 5000, "友方没有奖励")
	eq(enemy.gold, 5000, "敌方也没有")
	eq(captured_camps.size(), 1, "camp_captured 照样发（界面要更新）")
	eq(alerts.size(), 0, "没有人领奖就不提示")


func test_camp_falls_only_when_every_guard_is_dead() -> void:
	var made = await _make_camp("gnoll_camp", ally)
	var camp = made["camp"]
	var guards: Array = camp.guards.duplicate()
	for i in 3:
		guards[i].take_damage(99999.0, made["killer"], "spell", true)
	await frames(2)
	ok(not camp.is_captured, "还剩一个守卫：不算清营")
	eq(camp.alive_guard_count(), 1, "还活着一个")
	eq(captured_camps.size(), 0, "没有发 camp_captured")
	eq(ally.gold, 5000, "没有奖励")
	guards[3].take_damage(99999.0, made["killer"], "spell", true)
	await frames(2)
	ok(camp.is_captured, "最后一个也死了：清营")
	eq(captured_camps.size(), 1, "发了 camp_captured")
	eq(ally.gold, 5300, "这时才给奖励")


func test_reinforce_camp_sends_trolls_on_a_timer() -> void:
	var hall = World.spawn_building("hu_town_hall", ally, Rect2i(10, 10, 4, 4), 1.0)
	hall.rally_point = Vector2(1000, 400)
	var made = await _make_camp("troll_tribe", ally)
	var camp = made["camp"]
	await _clear(camp, made["killer"])
	ok(camp.is_captured, "巨魔部落清掉了")
	eq(_count_trolls(), 0, "先等一个周期才有援军")
	var food_before: int = ally.food_used
	await seconds(46.0)
	eq(_count_trolls(), 2, "45 秒后来了 2 个巨魔")
	ok(ally.food_used == food_before, "援军不占人口")
	var troll = _first_troll()
	ok(troll.player == ally and troll.stats.kind == "unit", "巨魔援军是友方的部队")
	await seconds(3.0)
	ok(_first_troll().global_position.distance_to(Vector2(1000, 400)) < 140.0, "援军到主基地后会去集结点")
	await seconds(42.0)
	eq(_count_trolls(), 4, "90 秒后 4 个")
	await seconds(46.0)
	eq(_count_trolls(), 6, "135 秒后 6 个（上限）")
	await seconds(46.0)
	eq(_count_trolls(), 6, "到了上限就不再来")
	# 死了几个，下一波会补
	_first_troll().take_damage(99999.0, null, "spell", true)
	_first_troll().take_damage(99999.0, null, "spell", true)
	await seconds(46.0)
	eq(_count_trolls(), 6, "补回到上限")


func test_tech_camp_upgrades_the_hall_or_researches() -> void:
	var hall = World.spawn_building("hu_town_hall", ally, Rect2i(10, 10, 4, 4), 1.0)
	var killer = World.spawn_unit("hu_footman", ally, CAMP_POS + Vector2(500, 0))
	await frames(2)
	eq(ally.tier, 1, "测试前提：友方是一本")
	var first = World.spawn_camp("ruin", CAMP_POS)
	await frames(2)
	await _clear(first, killer)
	eq(ally.tier, 2, "清掉废墟：立刻升到二本")
	eq(hall.stats.key, "hu_keep", "主基地变成了主堡")
	eq(ally.gold, 5000, "免费")
	eq(ally.lumber, 5000, "没花木头")
	# 已经是二本：再清一个废墟就变成免费研究
	var second = World.spawn_camp("ruin", CAMP_POS + Vector2(0, 600))
	await frames(2)
	await _clear(second, killer)
	eq(ally.upgrade_level("attack"), 1, "攻击升级 +1 级")
	eq(ally.upgrade_level("armor"), 1, "护甲升级 +1 级")
	eq(ally.gold, 5000, "还是没花钱")
	near(killer.get_armor(), killer.stats.armor + 2.0, 0.001, "已经在场上的单位也吃到护甲升级")


func test_boss_camp_pays_gold_and_hero_stats() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(300, 300))
	await frames(2)
	var stats: HeroStats = hero.hero_stats
	var strength_before: float = hero.strength
	var hp_before: float = hero.max_hp()
	var mana_before: float = hero.max_mana()
	var made = await _make_camp("boss_camp", ally)
	await _clear(made["camp"], made["killer"])
	eq(ally.gold, 5000 + 500, "拿到 500 金")
	# 清营的 400 经验刚好够升到 2 级，所以三围里还带着升级的成长
	eq(hero.level, 2, "测试前提：英雄升到了 2 级")
	near(hero.strength, strength_before + stats.strength_growth + 3.0, 0.001, "力量 +3（另加升级的成长）")
	near(hero.agility, stats.agility + stats.agility_growth + 3.0, 0.001, "敏捷 +3（另加升级的成长）")
	near(hero.intelligence, stats.intelligence + stats.intelligence_growth + 3.0, 0.001, "智力 +3（另加升级的成长）")
	near(hero.max_hp(), hp_before + stats.strength_growth * 25.0 + 75.0, 0.001, "血上限 +75（另加升级的成长）")
	near(hero.max_mana(), mana_before + stats.intelligence_growth * 15.0 + 45.0, 0.001, "法上限 +45（另加升级的成长）")
	near(hero.hp, hero.max_hp(), 0.01, "满血的时候加属性还是满血")


func test_camp_xp_goes_to_the_capturing_sides_heroes() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(300, 300))
	var foe_hero = World.spawn_unit("hu_mountain_king", enemy, Vector2(300, 1300))
	await frames(2)
	var made = await _make_camp("gnoll_camp", ally)
	await frames(1)
	var xp_before: float = hero.xp
	await _clear(made["camp"], made["killer"])
	near(hero.xp, xp_before + 120.0, 0.001, "清营的 120 经验给了友方英雄（他离得很远，击杀经验不算）")
	near(foe_hero.xp, 0.0, 0.001, "敌方英雄没有")
	# 倒下的英雄拿不到
	hero.take_damage(99999.0, null, "spell", true)
	var second = World.spawn_camp("gnoll_camp", CAMP_POS + Vector2(0, 600))
	await frames(2)
	await _clear(second, made["killer"])
	near(hero.xp, xp_before + 120.0, 0.001, "倒下时清营，经验不给")


func test_dev_map_places_camps_off_the_army_route() -> void:
	var bases: Dictionary = LevelBuilder.build_dev_level()
	eq(bases["camps"].size(), 8, "开发地图上有 8 个营地（4 种各 2 个）")
	eq(World.camps.size(), 8, "都登记了")
	var kinds := {}
	var by_key := {}
	var anchors := {
		"ally_rally": bases["ally"]["army"].rally_point, "enemy_rally": bases["enemy"]["army"].rally_point,
		"ally_hall": bases["ally"]["hall"].center(), "enemy_hall": bases["enemy"]["hall"].center(),
	}
	# 两个基地、两个集结点两两之间的路都算行军路线
	var names: Array = anchors.keys()
	var routes: Array = []
	for i in names.size():
		for j in range(i + 1, names.size()):
			var route: PackedVector2Array = PathGrid.find_path(anchors[names[i]], anchors[names[j]])
			ok(route.size() >= 2, "%s 到 %s 有路" % [names[i], names[j]])
			routes.append(route)
	for camp in World.camps:
		kinds[camp.kind] = true
		by_key[camp.camp_key] = int(by_key.get(camp.camp_key, 0)) + 1
		for rally in [anchors["ally_rally"], anchors["enemy_rally"]]:
			ok(camp.global_position.distance_to(rally) >= 400.0, "%s 离集结点够远" % camp.name_cn)
		var nearest := INF
		for route in routes:
			nearest = minf(nearest, _distance_to_route(camp.global_position, route))
		ok(nearest >= 450.0, "%s 不在行军路线上（最近 %.0f 像素）" % [camp.name_cn, nearest])
		var mirrored: Vector2 = Vector2(2560.0, 1920.0) - camp.global_position
		var has_mirror := false
		for other in World.camps:
			if other == camp:
				continue
			ok(camp.global_position.distance_to(other.global_position) >= 450.0, "%s 和 %s 隔得够远" % [camp.name_cn, other.name_cn])
			if other.camp_key == camp.camp_key and other.global_position.distance_to(mirrored) < 1.0:
				has_mirror = true
		ok(has_mirror, "%s 在敌方那一侧有一个镜像" % camp.name_cn)
		for g in camp.guards:
			ok(PathGrid.has_path(g.global_position, anchors["ally_rally"]), "%s 的守卫所在的位置和外界连通" % camp.name_cn)
	eq(kinds.size(), 4, "四种营地都有")
	for key in ["gnoll_camp", "ruin", "boss_camp", "troll_tribe"]:
		eq(by_key.get(key, 0), 2, "%s 有 2 个" % key)
	World.reset()


func test_main_scene_lists_camps() -> void:
	# PR7 起调试文字换成了 HUD：营地进度在右上角那一行
	var inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	tree.root.add_child(inst)
	await frames(6)
	var hud = inst.get_node("Hud")
	ok(hud.camp_label.text.contains("营地 已清 0 / 8"), "HUD 上的营地进度：%s" % hud.camp_label.text)
	ok(hud.camp_label.text.contains("还没清"), "还没清任何营地")
	inst.free()
	World.reset()
```


## 6. 操作步骤

1. **复制 UI 校验插件**（5 个文件，在工程根目录的 cmd 或 PowerShell 里）：
   ```
   mkdir addons\ui_safety\runtime
   copy "E:\godot\rts\godot-ui-safety\plugin.cfg" addons\ui_safety\
   copy "E:\godot\rts\godot-ui-safety\ui_safety_plugin.gd" addons\ui_safety\
   copy "E:\godot\rts\godot-ui-safety\LICENSE" addons\ui_safety\
   copy "E:\godot\rts\godot-ui-safety\runtime\ui_bounds_validator.gd" addons\ui_safety\runtime\
   copy "E:\godot\rts\godot-ui-safety\runtime\run_bounds_check_cli.gd" addons\ui_safety\runtime\
   ```
   只复制这 5 个，插件目录里别的（截图回归、模板）不要。复制完 `dir /s /b addons` 应该正好是这 5 个文件。
2. 按第 3 节新建或替换文件。`project.godot` 也是整文件替换。
3. **先跑一次导入**（新增了脚本、场景、插件）。
4. `tools\verify.bat`：四步全过。
5. 三个关卡各跑一次 12 分钟模拟（命令见 7.1），都应该是 `SIM RESULT: PASS`。
6. 带窗口运行游戏（现在启动就是标题画面），从头玩一遍，按 7.2 核对。

## 7. 验证

### 7.1 自动验证

`tools\verify.bat`：

```
[verify] 1/4 import
[verify] 2/4 script check
== 脚本检查：70 个文件，0 个失败 ==
[verify] 3/4 tests
...
test_camps.gd
test_levels.gd
test_save_data.gd
test_hud.gd
== 测试结束：运行 172 个，检查 2056 次，失败 0 次，耗时 x.x 秒 ==
[verify] 4/4 UI bounds check
  通过: title
  通过: level select
  通过: game hud
  通过: pause menu
  通过: result
== 界面检查：全部画面没有越界和重叠 ==
[verify] ALL PASSED
```

测试覆盖了什么：

| 文件 | 测什么 |
|---|---|
| `test_levels.gd`（10 项） | 三关的数据读入；standard 关和原开发地图完全一样（势力、单位、资源点、营地的数量，集结点、出生点、镜像对称）；教学关和 Boss 关的 AI 参数覆盖真的生效、升二本用覆盖后的上限；三关的营地都离行军路线 450 像素以上、彼此也是；敌方主基地倒下发 `victory`、友方的发 `defeat`、只发一次、结算数字对；英雄击杀计数；AI 的兵走到守卫跟前互不主动打、被打了会还手、点名之后互打；基地旁的营地不会让军队去防守、敌人来了照常防守、进攻信号点在营地上会点名；主基地被拆后工人不报错、还在 |
| `test_save_data.gd`（7 项） | 新存档只开第一关；胜利加功勋、解锁、记成绩、写文件；重复通关三成且刷新最快时间；失败给一半且不解锁；读档；坏文件、版本不对都当新存档；第一关永远开着 |
| `test_hud.gd`（10 项） | HUD 上的关名、目标、简介、英雄名字等级、资源、军队、营地、时间、按键提示；血 / 法力 / 经验条和冷却跟着变、倒下了显示复活时间；提示五秒后消失；技能按钮左键学、右键升级；暂停真的停了时钟和英雄；选目标时 Esc 只取消；壳的流程：标题 → 选关 → 关卡 → 失败结算 → 菜单；胜利解锁并进入下一关；暂停菜单里重开；每个画面都没有越界和重叠 |

三个关卡的 12 分钟模拟（加 `--level=`）：

```
"GODOT" --headless --fixed-fps 60 --path . res://scenes/dev/sim_ai_vs_ai.tscn -- --minutes=12
"GODOT" --headless --fixed-fps 60 --path . res://scenes/dev/sim_ai_vs_ai.tscn -- --minutes=12 --level=tutorial
"GODOT" --headless --fixed-fps 60 --path . res://scenes/dev/sim_ai_vs_ai.tscn -- --minutes=12 --level=boss
```

| 关卡 | 预期 | 通过行数 | 结尾的统计 | 用时 |
|---|---|---|---|---|
| standard（默认） | `SIM RESULT: PASS`，`营地：8 个，被清掉 0 个` | 24 | 友方进攻 1 次、敌方进攻 0 次；共死亡 63 个单位；最大一场交战 7 个单位死亡 | 43 秒左右 |
| tutorial | `PASS`，9:36 打出"敌方的主基地被拆了"，`营地：4 个，被清掉 0 个` | 16 | 友方进攻 1 次、敌方进攻 0 次；共死亡 45 个单位；最大一场交战 7 个 | 36 秒左右 |
| boss | `PASS`，`营地：8 个，被清掉 0 个`，有一行"敌方的人口建筑被拆过…"的战况 | 23 | 友方进攻 1 次、敌方进攻 1 次；共死亡 72 个单位；最大一场交战 8 个 | 48 秒左右 |

standard 的时间线和 PR6 略有不同（规则修复 2 让敌方不再分心去"防守"营地）：友方 4 分钟起一直压在敌方基地门口，敌方全程防守。

```
[SIM 4:00] human ... 兵5 T1   军队 进攻5 人 -> (2240, 448)
[SIM 4:00] orc ... 兵4 T1   军队 防守4 人 @ (1735, 839)
[SIM 6:00] human ... T2 攒钱中:hu_arcane_sanctum   军队 进攻6 人 -> (2240, 448)
[SIM 9:00] orc ... 兵2 T2   军队 防守2 人 @ (1815, 842)
[SIM 12:00] human ... 兵3 T2   军队 撤退3 人
[SIM 12:00] orc ... 兵5 T2   军队 防守5 人 @ (1793, 908)
```

升二本：友方约 6.0 分钟，敌方约 5.3 分钟。

### 7.2 需要人眼确认

先存一张标题画面的截图打开看：

```
"GODOT" --path . --script res://tools/screenshot.gd -- --out=C:/temp/title.png --scene=res://scenes/shell.tscn --seconds=2
```

- [ ] 左边是大法师的立绘，右边从上到下：金色的"War3 Like"、一行介绍、**开始**、**退出**两个按钮。没有东西跑出屏幕。

再带窗口运行游戏，从头走一遍（`"GODOT" --path .`）：

- [ ] 点"开始"：选关画面。三张卡片，第一张"第 1 关 · 初到边境 … 可挑战"带亮着的"开始"，后两张变灰、写着"未解锁"、按钮不能点。
- [ ] 开始第 1 关：左上角关名、目标、黄色的简介；右上角金木人口、"队友 军队 集结0 人"、"营地 已清 0 / 4（还没清）"、用时；底部中间英雄面板，四个技能按钮都是灰的写着"未学"；左下小地图上能看到基地、树、金矿、营地和白色的镜头框；右下三行按键提示。
- [ ] 点一下 Q 按钮（或按 Q）：按钮亮了，写"1 级"；英雄头顶不再有"有 1 个技能点"的提示。右键点它一次：提示"3 级才能学"。
- [ ] 放一个暴风雪：Q 再按一下进入选目标，左键点地面，按钮上盖着一层暗色、中间一个倒数的秒数，几秒后退干净。
- [ ] 按 Esc：画面暗下来，中间"暂停 / 继续 / 重新开始 / 返回关卡选择"。此时农民不走、时间不走。再按 Esc 或点"继续"恢复。
- [ ] 点小地图右上角：镜头跳到敌方基地附近。
- [ ] 点"重新开始"：营地和单位重新摆过，用时回到 0:00。
- [ ] 用 `Alt + 左键` 点一个营地：提示"友军：一起打豺狼人营地"，友军的兵朝那里走，和守卫打起来（兵够 4 个才会去）。
- [ ] 等友军推掉敌方主基地（教学关 AI 自己 9 分半能推掉，你可以去帮忙）：基地倒下后约两秒，画面停住，中间弹出"胜 利"、用时、英雄、清掉的营地、"功勋 +100"。点"下一关"直接进第 2 关；点"返回关卡选择"看到第 2 关已经解锁。
- [ ] 按 **F3**：所有控件被描上绿框，没有一个红框或黄框。再按 F3 两圈回到关闭。
- [ ] 关闭窗口时控制台没有报错。

## 8. 验收清单

- [ ] `addons\ui_safety` 下正好是那 5 个文件
- [ ] `tools\verify.bat` 输出 `ALL PASSED`，70 / 172 / 2056 三个数字对上，界面检查 5 个画面全过
- [ ] 三个关卡的模拟都是 `SIM RESULT: PASS`，"被清掉 0 个"，统计和 7.1 的表一致
- [ ] 三份输出里都没有 `SCRIPT ERROR` 或 `ERROR:` 开头的行
- [ ] 7.2 的十一条都确认过
- [ ] `tools\verify.bat pr7` 能只跑 PR7 的测试

## 9. 易错点

1. **无头模式下窗口默认不是 1280×720。** 界面按错误的尺寸排版，越界检查的结果不对。`tests/check_ui.gd` 和 HUD 的测试都先把 `root.size` 设成 1280×720。
2. **Label 的最小行高是 18 像素（13 号字）。** 一个按钮里叠三行字，每行要留够 18 像素，写 15 像素没用——会被撑回去，然后界面检查报"重叠"。
3. **钉在右上角、右下角的容器要设 `grow_horizontal = GROW_DIRECTION_BEGIN`**，否则往屏幕外面长。
4. **测试里覆盖 `teardown()` 必须先调 `super.teardown()`。** 基类在里面断开 `listen()` 连的信号；忘了的话退出时报"resources still in use"、对象泄漏。
5. **测试把场景树暂停了，结束前一定要解除**，否则后面所有测试都不动。
6. **`_unhandled_input` 的顺序是场景树里越靠后的节点越先收到。** `hero_command` 要排在 `Hud` 后面，Esc"取消选目标"才能在暂停菜单之前把这一下吞掉。
7. **`main.ally_player` 少写一对括号**不会报编译错误，运行时报 `Trying to assign a non-object value to a variable of type 'player_state.gd'`（赋进去的是个 Callable）。
8. **JSON 里的数字读出来是浮点。** `[80, 160, 280]` 和读出来的数组直接比较会不相等，先 `int()`。
9. **退出关卡时世界先清空、关卡场景到帧末才释放。** 这一帧里 HUD 还会刷新：取军队大脑要先判断 `is_instance_valid`；`main._process()` 在 `is_queued_for_deletion()` 时直接返回。
10. **模拟脚本有解析错误时命令永远不结束**（见 PR4 易错点 9）。`timeout` 杀掉的是带控制台的那个包装进程，真正的引擎进程会留下来占着 CPU；按命令行里有没有你的工程路径认，只杀自己的。所以先跑脚本检查再跑模拟。
11. **抄写开发地图的常量到 JSON 时逐项核对。** 中部的树原来有 16 项，第一版只抄了 5 项，模拟的时间线就变了——对照 `git show pr6:scripts/systems/level_builder.gd` 一项一项数。
12. **`verify.bat` 的步骤编号变了**（1/4 到 4/4），对照输出时别数错。
