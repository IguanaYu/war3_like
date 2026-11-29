# PR0 工程骨架

> 状态：规格就绪，待执行。规模：小。前置：无，`E:\godot\war3_like` 里目前只有文档。

## 1. 目标与边界

这个 PR 只做一件事：让 `E:\godot\war3_like` 变成一个**能运行、能验证**的 Godot 工程。

做完后：

- `tools\verify.bat` 输出 `ALL PASSED`：19 个脚本编译通过，9 项测试全过。
- 带窗口运行主场景，看到一块绿色地面和一张大法师的图（说明美术管线通了）。
- 两个数据文件是从参考资料导入的 12 个单位、16 栋建筑的数值，以及 War3 的克制表。

**不做任何玩法。** 没有可移动的单位、没有战斗。大法师只是一张静态图，PR1 会把他换成真正的单位。

| 部分 | 内容 |
|---|---|
| 工程配置 | `project.godot`：渲染、窗口、6 个全局单例、输入映射、碰撞层 |
| 全局单例 | 时钟、事件总线、世界登记表、空间哈希、寻路网格、数据注册表 |
| 数据类 | `UnitStats`、`BuildingStats`、属性叠加 `StatSet`、克制表 `DamageTable` |
| 数据导入 | `tools/import_wc3_data.py`：从调研资料生成首版数值 |
| 规则参数 | `data/constants.json`：手写的经济、战斗、AI 参数 |
| 占位美术 | `tools/copy_assets.gd`：从 `blender/warcraft3` 复制 28 张渲染图 |
| 测试框架 | 无头测试入口、脚本批量检查、一键验证脚本、PR0 的 9 项测试 |
| 主场景 | 地面 + 一张英雄图 |

## 2. 前置与必读

- 读完 `AGENTS.md` 和 `docs/plans/00_实施总纲.md` 的第 3、4、6、9、10 节。
- 确认两个目录存在（**只读，不要改**）：
  - `E:\godot\blender\warcraft3\research`：里面有 `entities.json` 和 `wiki_raw\` 文件夹
  - `E:\godot\blender\warcraft3\renders\singles`：里面有 `hu_footman.png` 等文件
- 装了 Python 3（脚本只用标准库，不需要装任何包）。

## 3. 文件清单

全部是新建：

- `project.godot`
- `.gitignore`
- `data/constants.json`
- `data/damage_table.json`
- `data/wc3_units_buildings.json`
- `scripts/core/event_bus.gd`
- `scripts/core/game_clock.gd`
- `scripts/core/path_grid.gd`
- `scripts/core/player_state.gd`
- `scripts/core/unit_grid.gd`
- `scripts/core/world.gd`
- `scripts/data/damage_table.gd`
- `scripts/data/data_registry.gd`
- `scripts/stats/building_stats.gd`
- `scripts/stats/stat_set.gd`
- `scripts/stats/unit_stats.gd`
- `scripts/systems/ground.gd`
- `scripts/systems/main.gd`
- `scenes/main.tscn`
- `tools/copy_assets.gd`
- `tools/import_wc3_data.py`
- `tools/verify.bat`
- `tests/cases/pr0/test_data_and_core.gd`
- `tests/check_scripts.gd`
- `tests/run_tests.gd`
- `tests/support/test_case.gd`
- `tests/support/test_runner.gd`

说明：

- `data/wc3_units_buildings.json` 和 `data/damage_table.json` 是**运行导入脚本生成的**，不用手抄。文档第 5 节仍然附了它们的完整内容，脚本跑不了时可以照着建。
- `assets/sprites/` 下的 28 张 PNG 由 `tools/copy_assets.gd` 复制得到，不手抄。
- 跑过导入之后会多出 `.godot\` 文件夹、一批 `*.import` 和 `*.uid` 文件。它们是 Godot 生成的：`.godot\` 已经被 `.gitignore` 忽略；`*.import` 和 `*.uid` 留在工程里，不要删。

## 4. 设计

### 4.1 目录

```
project.godot
.gitignore
data/
  constants.json
  damage_table.json
  wc3_units_buildings.json
scripts/
  core/
    event_bus.gd
    game_clock.gd
    path_grid.gd
    player_state.gd
    unit_grid.gd
    world.gd
  data/
    damage_table.gd
    data_registry.gd
  stats/
    building_stats.gd
    stat_set.gd
    unit_stats.gd
  systems/
    ground.gd
    main.gd
scenes/
  main.tscn
tools/
  copy_assets.gd
  import_wc3_data.py
  verify.bat
tests/
  check_scripts.gd
  run_tests.gd
  cases/
    pr0/
      test_data_and_core.gd
  support/
    test_case.gd
    test_runner.gd
```


### 4.2 数据从哪来、到哪去

```
blender\warcraft3\research\entities.json  ─┐
blender\warcraft3\research\wiki_raw\*.wikitext ─┤─ tools/import_wc3_data.py ─▶ data/wc3_units_buildings.json
                                             │                          └▶ data/damage_table.json
手写 ───────────────────────────────────────┴──────────────────────────▶ data/constants.json
                                                        │
                                              DataRegistry 启动时读取
                                                        │
                                         UnitStats / BuildingStats（静态数值）
```

导入脚本做四件事：

1. 按脚本里的名单（12 个单位、16 栋建筑）从 `entities.json` 取造价、人口、血量、伤害、攻击间隔、护甲、移速。
2. **修正护甲类型**。`entities.json` 里 21 个实体的护甲类型字段填的是材质（`Flesh` / `Metal`），真正的护甲类型在原始 wiki 文本的 `defensetype` 字段里。脚本会去读 `wiki_raw\{key}.wikitext`。这是参考资料里已知的数据坑。
3. 换算单位：War3 移速 × 0.65 = 像素/秒；攻击距离按角色定（近战 44、远程 230、防御塔 250 像素）；科技前置、占地大小、训练关系这些字段资料里没有，写在脚本的名单里。
4. 把官方克制表原样写成 `data/damage_table.json`。

导入之后想看某个单位导成了什么，直接读 `data/wc3_units_buildings.json`。每个单位都保留了 `_source_values`（资料原文），方便核对。

### 4.3 克制表与护甲

行是攻击类型，列是护甲类型，单位是百分比：

| | light | medium | heavy | unarmored | fortified | hero |
|---|---|---|---|---|---|---|
| normal | 100 | 150 | 100 | 100 | 70 | 100 |
| pierce | 200 | 75 | 100 | 150 | 35 | 50 |
| siege | 100 | 50 | 100 | 150 | 150 | 50 |
| magic | 125 | 75 | 200 | 100 | 35 | 50 |
| hero | 100 | 100 | 100 | 100 | 50 | 100 |
| chaos | 100 | 100 | 100 | 100 | 100 | 100 |
| spell | 100 | 100 | 100 | 100 | 100 | 70 |

护甲减免：`0.06 × 护甲 / (1 + 0.06 × 护甲)`；负护甲时受伤倍率是 `0.94 ^ |护甲|`。

**注意英雄那一列**：穿刺、攻城、魔法对英雄都是 50%。旧工程的分析文档把这一列写成了 100%，不要照抄。

### 4.4 属性叠加 `StatSet`

单位的运行时属性 = `(基础值 + Σ平加) × Π倍率`。每个修正带一个来源 id，同一个来源、同一个属性再次添加是**覆盖**而不是叠加。PR2 的升级、PR5 的光环和减速都用它。

### 4.5 测试框架怎么用

| 文件 | 作用 |
|---|---|
| `tests/run_tests.gd` | 入口。等一帧后把 `tests/cases/` 下所有 `test_*.gd` 跑一遍，退出码 0 表示全过 |
| `tests/support/test_case.gd` | 测试基类。提供 `ok`、`eq`、`near`、`fail` 四个断言，`frames(n)`、`seconds(s)`、`wait_until(条件, 最多几帧)` 三个等待，`listen(信号, 回调)` 监听信号 |
| `tests/support/test_runner.gd` | 运行器。每个 `test_` 开头的方法是一个测试，前后各调用一次 `setup()` 和 `teardown()` |
| `tests/check_scripts.gd` | 脚本批量检查 |
| `tests/cases/pr0/test_data_and_core.gd` | PR0 的 9 项测试 |

写新测试的套路（之后每个 PR 都这么写）：

```gdscript
extends "res://tests/support/test_case.gd"

func setup() -> void:
    World.reset()                       # 每个测试前清空世界
    PathGrid.setup(Rect2(0, 0, 1600, 1200))
    World.rng.seed = 7                  # 固定随机种子，结果可复现

func test_something() -> void:
    var unit = World.spawn_unit("hu_footman", ally, Vector2(300, 300))
    await frames(2)
    ok(unit != null, "单位生成了")
    var arrived: bool = await wait_until(func() -> bool: return unit.is_idle(), 600)
    ok(arrived, "600 帧内回到待命")
```

测试文件放在 `tests/cases/prN/`，文件名以 `test_` 开头。只跑某个 PR 的测试：`tools\verify.bat pr2`。

### 4.6 脚本检查的原理

`check_scripts.gd` 对 `scripts/`、`tests/`、`tools/` 下每个 `.gd` 文件新建一个临时 `GDScript`，把 `class_name` 那行注释掉，然后 `reload()`。语法错误和类型不匹配会让 `reload()` 返回非 0。

**不要**改成"直接重新加载工程里的脚本"：有实例的脚本会报 `Cannot reload script while instances exist`，带 `class_name` 的会报 `hides a global script class`，而且会卡死。这一条是实测出来的。

### 4.7 输入映射

`project.godot` 里已经登记了全部输入动作。PR0 只有镜头会用到一部分，其余给后面的 PR：

| 动作名 | 按键 | 用在哪 |
|---|---|---|
| `cmd_move` | 鼠标右键 | 英雄移动 / 攻击 |
| `cmd_attack_move` | A | 攻击移动 |
| `cmd_stop` / `cmd_hold` | S / H | 停止 / 驻守 |
| `select_click` | 鼠标左键 | 点选、确认攻击移动的目标点 |
| `hero_center` | 空格 / F1 | 镜头回到英雄 |
| `signal_attack` / `signal_defend` | Alt + 左键 / Alt + 右键 | 给 AI 队友发信号（PR4） |
| `camera_up` `camera_down` `camera_left` `camera_right` | 方向键 | 镜头平移 |
| `camera_drag` | 鼠标中键 | 拖拽镜头 |
| `zoom_in` / `zoom_out` | 滚轮 | 缩放 |
| `pause` | Esc | 暂停（PR7） |
| `debug_grid` | G | 开关网格 |
| `skill_1` … `skill_4` | Q W E R | 英雄技能（PR5） |

### 4.8 碰撞层

| 层 | 名字 | 谁在用 | 数值 |
|---|---|---|---|
| 1 | obstacle | 树、岩石、金矿（PR2） | 1 |
| 2 | unit | 所有单位 | 2 |
| 3 | building | 所有建筑（PR2） | 4 |

PR0 还没有单位，只是先把名字登记好。

## 5. 代码

#### 新建的文件

共 27 个，全部原样录入：

- `project.godot`
- `.gitignore`
- `data/constants.json`
- `data/damage_table.json`
- `data/wc3_units_buildings.json`
- `scripts/core/event_bus.gd`
- `scripts/core/game_clock.gd`
- `scripts/core/path_grid.gd`
- `scripts/core/player_state.gd`
- `scripts/core/unit_grid.gd`
- `scripts/core/world.gd`
- `scripts/data/damage_table.gd`
- `scripts/data/data_registry.gd`
- `scripts/stats/building_stats.gd`
- `scripts/stats/stat_set.gd`
- `scripts/stats/unit_stats.gd`
- `scripts/systems/ground.gd`
- `scripts/systems/main.gd`
- `scenes/main.tscn`
- `tools/copy_assets.gd`
- `tools/import_wc3_data.py`
- `tools/verify.bat`
- `tests/cases/pr0/test_data_and_core.gd`
- `tests/check_scripts.gd`
- `tests/run_tests.gd`
- `tests/support/test_case.gd`
- `tests/support/test_runner.gd`


##### `project.godot`（新建，146 行）

```ini
; War3 Like —— Godot 4.6 工程配置
; 碰撞层：1 = 障碍（树、岩石、金矿），2 = 单位，3 = 建筑

config_version=5

[application]

config/name="War3 Like"
run/main_scene="res://scenes/main.tscn"
config/features=PackedStringArray("4.6", "GL Compatibility")

[autoload]

GameClock="*res://scripts/core/game_clock.gd"
EventBus="*res://scripts/core/event_bus.gd"
DataRegistry="*res://scripts/data/data_registry.gd"
World="*res://scripts/core/world.gd"
UnitGrid="*res://scripts/core/unit_grid.gd"
PathGrid="*res://scripts/core/path_grid.gd"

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


##### `.gitignore`（新建，7 行）

```text
# Godot 的导入缓存和编辑器状态，不上传
.godot/

# 系统垃圾文件
Thumbs.db
Desktop.ini
*.tmp
```


##### `data/constants.json`（新建，52 行）

```json
{
 "_note": "规则参数。改这个文件不用重跑导入脚本，重启游戏即可。数值在 PR10 用模拟校准。",
 "economy": {
  "start_gold": 500,
  "start_lumber": 150,
  "gold_per_trip": 10,
  "lumber_per_trip": 10,
  "mine_time": 1.0,
  "chop_time": 4.0,
  "tree_lumber": 40,
  "mine_gold": 6000
 },
 "upgrades": {
  "attack": {
   "name_cn": "攻击升级",
   "_source": "人族铁匠铺剑 / 火药升级的官方费用；兽族战争磨坊首版先用同一套，PR10 再分族",
   "levels": [
    {"gold": 100, "lumber": 50, "time": 60, "min_tier": 1, "damage_bonus": 1.5},
    {"gold": 150, "lumber": 175, "time": 60, "min_tier": 2, "damage_bonus": 3.0}
   ]
  },
  "armor": {
   "name_cn": "护甲升级",
   "_source": "人族铁匠铺护甲升级的官方费用",
   "levels": [
    {"gold": 100, "lumber": 50, "time": 60, "min_tier": 1, "armor_bonus": 2},
    {"gold": 125, "lumber": 75, "time": 60, "min_tier": 2, "armor_bonus": 4}
   ]
  }
 },
 "unit": {
  "acquire_range_px": 240,
  "guard_leash_px": 320,
  "acquire_interval": 0.3,
  "repath_interval": 0.8,
  "stuck_seconds": 0.8,
  "give_up_seconds": 3.0,
  "separation_radius": 44.0,
  "separation_weight": 1.2,
  "projectile_speed_px": 600.0,
  "corpse_seconds": 0.6
 },
 "ai": {
  "think_interval": 2.0,
  "target_workers": 12,
  "gold_workers": 5,
  "start_workers": 5,
  "tier2_minute": 3.0,
  "food_margin": 6,
  "army_cap_t1": 8
 }
}
```


##### `data/damage_table.json`（新建，72 行）

```json
{
 "_source": [
  "https://classic.battle.net/war3/basics/armorandweapontypes.shtml",
  "https://warcraft.wiki.gg/wiki/Warcraft_III_armor_and_attack_types"
 ],
 "armor_types": [
  "light",
  "medium",
  "heavy",
  "unarmored",
  "fortified",
  "hero"
 ],
 "table": {
  "normal": {
   "light": 100,
   "medium": 150,
   "heavy": 100,
   "unarmored": 100,
   "fortified": 70,
   "hero": 100
  },
  "pierce": {
   "light": 200,
   "medium": 75,
   "heavy": 100,
   "unarmored": 150,
   "fortified": 35,
   "hero": 50
  },
  "siege": {
   "light": 100,
   "medium": 50,
   "heavy": 100,
   "unarmored": 150,
   "fortified": 150,
   "hero": 50
  },
  "magic": {
   "light": 125,
   "medium": 75,
   "heavy": 200,
   "unarmored": 100,
   "fortified": 35,
   "hero": 50
  },
  "hero": {
   "light": 100,
   "medium": 100,
   "heavy": 100,
   "unarmored": 100,
   "fortified": 50,
   "hero": 100
  },
  "chaos": {
   "light": 100,
   "medium": 100,
   "heavy": 100,
   "unarmored": 100,
   "fortified": 100,
   "hero": 100
  },
  "spell": {
   "light": 100,
   "medium": 100,
   "heavy": 100,
   "unarmored": 100,
   "fortified": 100,
   "hero": 70
  }
 }
}
```


##### `data/wc3_units_buildings.json`（新建，964 行）

```json
{
 "_meta": {
  "generated_at": "2026-11-28",
  "source": "E:\\godot\\blender\\warcraft3\\research",
  "note": "由 tools/import_wc3_data.py 生成，不要手改；要改数值请改脚本里的名单或 data/constants.json。"
 },
 "units": {
  "hu_peasant": {
   "key": "hu_peasant",
   "name_cn": "农民",
   "kind": "worker",
   "faction": "human",
   "hp": 240,
   "mana": 0,
   "mana_regen": 0.5,
   "armor": 0,
   "armor_type": "medium",
   "damage_min": 5.0,
   "damage_max": 6.0,
   "attack_type": "normal",
   "attack_cooldown": 2.0,
   "attack_range_px": 44.0,
   "move_speed_px": 123.5,
   "radius": 12.0,
   "gold": 75,
   "lumber": 0,
   "food": 1,
   "build_time": 15,
   "requires_tier": 1,
   "requires_buildings": [],
   "abilities": [],
   "sprite": "res://assets/sprites/units/hu_peasant.png",
   "sprite_scale": 0.11,
   "_source_values": {
    "attack1": "5-6 (5.5 avg)",
    "cooldown": "2",
    "speed": "Slow (190)"
   }
  },
  "hu_footman": {
   "key": "hu_footman",
   "name_cn": "步兵",
   "kind": "unit",
   "faction": "human",
   "hp": 420,
   "mana": 0,
   "mana_regen": 0.5,
   "armor": 2,
   "armor_type": "heavy",
   "damage_min": 12.0,
   "damage_max": 13.0,
   "attack_type": "normal",
   "attack_cooldown": 1.35,
   "attack_range_px": 44.0,
   "move_speed_px": 175.5,
   "radius": 12.0,
   "gold": 135,
   "lumber": 0,
   "food": 2,
   "build_time": 20,
   "requires_tier": 1,
   "requires_buildings": [],
   "abilities": [],
   "sprite": "res://assets/sprites/units/hu_footman.png",
   "sprite_scale": 0.12,
   "_source_values": {
    "attack1": "12-13 (12.5 avg)",
    "cooldown": "1.35",
    "speed": "270"
   }
  },
  "hu_rifleman": {
   "key": "hu_rifleman",
   "name_cn": "火枪手",
   "kind": "unit",
   "faction": "human",
   "hp": 535,
   "mana": 0,
   "mana_regen": 0.5,
   "armor": 0,
   "armor_type": "medium",
   "damage_min": 18.0,
   "damage_max": 24.0,
   "attack_type": "pierce",
   "attack_cooldown": 1.4,
   "attack_range_px": 230.0,
   "move_speed_px": 175.5,
   "radius": 12.0,
   "gold": 205,
   "lumber": 30,
   "food": 3,
   "build_time": 26,
   "requires_tier": 1,
   "requires_buildings": [
    "hu_blacksmith"
   ],
   "abilities": [],
   "sprite": "res://assets/sprites/units/hu_rifleman.png",
   "sprite_scale": 0.12,
   "_source_values": {
    "attack1": "18-24 (21 avg)",
    "cooldown": "1.4",
    "speed": "Average (270)"
   }
  },
  "hu_priest": {
   "key": "hu_priest",
   "name_cn": "牧师",
   "kind": "unit",
   "faction": "human",
   "hp": 290,
   "mana": 200,
   "mana_regen": 0.5,
   "armor": 0,
   "armor_type": "unarmored",
   "damage_min": 8.0,
   "damage_max": 9.0,
   "attack_type": "magic",
   "attack_cooldown": 2.0,
   "attack_range_px": 230.0,
   "move_speed_px": 175.5,
   "radius": 12.0,
   "gold": 135,
   "lumber": 10,
   "food": 2,
   "build_time": 28,
   "requires_tier": 2,
   "requires_buildings": [],
   "abilities": [
    "heal"
   ],
   "sprite": "res://assets/sprites/units/hu_priest.png",
   "sprite_scale": 0.12,
   "_source_values": {
    "attack1": "8-9 (8.5 avg)",
    "cooldown": "2.00",
    "speed": "Average (270)"
   }
  },
  "hu_sorceress": {
   "key": "hu_sorceress",
   "name_cn": "女巫",
   "kind": "unit",
   "faction": "human",
   "hp": 325,
   "mana": 200,
   "mana_regen": 0.5,
   "armor": 0,
   "armor_type": "unarmored",
   "damage_min": 10.0,
   "damage_max": 12.0,
   "attack_type": "magic",
   "attack_cooldown": 1.75,
   "attack_range_px": 230.0,
   "move_speed_px": 175.5,
   "radius": 12.0,
   "gold": 155,
   "lumber": 20,
   "food": 2,
   "build_time": 30,
   "requires_tier": 2,
   "requires_buildings": [],
   "abilities": [
    "slow"
   ],
   "sprite": "res://assets/sprites/units/hu_sorceress.png",
   "sprite_scale": 0.12,
   "_source_values": {
    "attack1": "10-12 (11 avg)",
    "cooldown": "1.75",
    "speed": "Average (270)"
   }
  },
  "hu_archmage": {
   "key": "hu_archmage",
   "name_cn": "大法师",
   "kind": "hero",
   "faction": "human",
   "hp": 450,
   "mana": 285,
   "mana_regen": 1.0,
   "armor": 3,
   "armor_type": "hero",
   "damage_min": 21.0,
   "damage_max": 27.0,
   "attack_type": "hero",
   "attack_cooldown": 1.59,
   "attack_range_px": 230.0,
   "move_speed_px": 208.0,
   "radius": 12.0,
   "gold": 400,
   "lumber": 135,
   "food": 5,
   "build_time": 55,
   "requires_tier": 1,
   "requires_buildings": [],
   "abilities": [],
   "sprite": "res://assets/sprites/units/hu_archmage.png",
   "sprite_scale": 0.15,
   "_source_values": {
    "attack1": "21-27 (24 avg)",
    "cooldown": "1.59 (Basic 2.13)",
    "speed": "Fast (320)"
   }
  },
  "hu_mountain_king": {
   "key": "hu_mountain_king",
   "name_cn": "山丘之王",
   "kind": "hero",
   "faction": "human",
   "hp": 700,
   "mana": 225,
   "mana_regen": 1.0,
   "armor": 2,
   "armor_type": "hero",
   "damage_min": 26.0,
   "damage_max": 36.0,
   "attack_type": "hero",
   "attack_cooldown": 1.82,
   "attack_range_px": 44.0,
   "move_speed_px": 188.5,
   "radius": 12.0,
   "gold": 400,
   "lumber": 135,
   "food": 5,
   "build_time": 55,
   "requires_tier": 1,
   "requires_buildings": [],
   "abilities": [],
   "sprite": "res://assets/sprites/units/hu_mountain_king.png",
   "sprite_scale": 0.15,
   "_source_values": {
    "attack1": "26-36 (31 avg)",
    "cooldown": "1.82 (Basic 2.22)",
    "speed": "Average (290)"
   }
  },
  "or_peon": {
   "key": "or_peon",
   "name_cn": "苦工",
   "kind": "worker",
   "faction": "orc",
   "hp": 250,
   "mana": 0,
   "mana_regen": 0.5,
   "armor": 0,
   "armor_type": "medium",
   "damage_min": 7.0,
   "damage_max": 8.0,
   "attack_type": "normal",
   "attack_cooldown": 3.0,
   "attack_range_px": 44.0,
   "move_speed_px": 123.5,
   "radius": 12.0,
   "gold": 75,
   "lumber": 0,
   "food": 1,
   "build_time": 15,
   "requires_tier": 1,
   "requires_buildings": [],
   "abilities": [],
   "sprite": "res://assets/sprites/units/or_peon.png",
   "sprite_scale": 0.11,
   "_source_values": {
    "attack1": "7-8 (7.5 avg)",
    "cooldown": "3",
    "speed": "Slow (190)"
   }
  },
  "or_grunt": {
   "key": "or_grunt",
   "name_cn": "兽族步兵",
   "kind": "unit",
   "faction": "orc",
   "hp": 700,
   "mana": 0,
   "mana_regen": 0.5,
   "armor": 1,
   "armor_type": "heavy",
   "damage_min": 18.0,
   "damage_max": 21.0,
   "attack_type": "normal",
   "attack_cooldown": 1.6,
   "attack_range_px": 44.0,
   "move_speed_px": 175.5,
   "radius": 12.0,
   "gold": 200,
   "lumber": 0,
   "food": 3,
   "build_time": 30,
   "requires_tier": 1,
   "requires_buildings": [],
   "abilities": [],
   "sprite": "res://assets/sprites/units/or_grunt.png",
   "sprite_scale": 0.12,
   "_source_values": {
    "attack1": "18-21 (19.5 avg)",
    "cooldown": "1.60",
    "speed": "Average (270)"
   }
  },
  "or_headhunter": {
   "key": "or_headhunter",
   "name_cn": "猎头者",
   "kind": "unit",
   "faction": "orc",
   "hp": 375,
   "mana": 0,
   "mana_regen": 0.5,
   "armor": 0,
   "armor_type": "medium",
   "damage_min": 23.0,
   "damage_max": 27.0,
   "attack_type": "pierce",
   "attack_cooldown": 2.31,
   "attack_range_px": 230.0,
   "move_speed_px": 175.5,
   "radius": 12.0,
   "gold": 140,
   "lumber": 20,
   "food": 2,
   "build_time": 22,
   "requires_tier": 1,
   "requires_buildings": [
    "or_war_mill"
   ],
   "abilities": [],
   "sprite": "res://assets/sprites/units/or_headhunter.png",
   "sprite_scale": 0.12,
   "_source_values": {
    "attack1": "23-27 (25 avg)",
    "cooldown": "2.31",
    "speed": "Average (270)"
   }
  },
  "or_shaman": {
   "key": "or_shaman",
   "name_cn": "萨满祭司",
   "kind": "unit",
   "faction": "orc",
   "hp": 350,
   "mana": 200,
   "mana_regen": 0.5,
   "armor": 0,
   "armor_type": "unarmored",
   "damage_min": 10.0,
   "damage_max": 11.0,
   "attack_type": "magic",
   "attack_cooldown": 2.1,
   "attack_range_px": 230.0,
   "move_speed_px": 175.5,
   "radius": 12.0,
   "gold": 130,
   "lumber": 20,
   "food": 2,
   "build_time": 30,
   "requires_tier": 2,
   "requires_buildings": [],
   "abilities": [
    "bloodlust"
   ],
   "sprite": "res://assets/sprites/units/or_shaman.png",
   "sprite_scale": 0.12,
   "_source_values": {
    "attack1": "10-11 (10.5 avg)",
    "cooldown": "2.10",
    "speed": "Average (270)"
   }
  },
  "or_blademaster": {
   "key": "or_blademaster",
   "name_cn": "剑圣",
   "kind": "hero",
   "faction": "orc",
   "hp": 550,
   "mana": 240,
   "mana_regen": 1.0,
   "armor": 5,
   "armor_type": "hero",
   "damage_min": 24.0,
   "damage_max": 46.0,
   "attack_type": "hero",
   "attack_cooldown": 1.23,
   "attack_range_px": 44.0,
   "move_speed_px": 208.0,
   "radius": 12.0,
   "gold": 400,
   "lumber": 135,
   "food": 5,
   "build_time": 55,
   "requires_tier": 1,
   "requires_buildings": [],
   "abilities": [],
   "sprite": "res://assets/sprites/units/or_blademaster.png",
   "sprite_scale": 0.15,
   "_source_values": {
    "attack1": "24-46 (35 avg)",
    "cooldown": "1.23 (Basic 1.77)",
    "speed": "Fast (320)"
   }
  }
 },
 "buildings": {
  "hu_town_hall": {
   "key": "hu_town_hall",
   "name_cn": "城镇大厅",
   "faction": "human",
   "hp": 1500,
   "armor": 5,
   "armor_type": "fortified",
   "gold": 385,
   "lumber": 205,
   "build_time": 180,
   "size": [
    4,
    4
   ],
   "provides_food": 12,
   "is_depot": true,
   "trains": [
    "hu_peasant"
   ],
   "researches": [],
   "upgrades_to": "hu_keep",
   "requires_tier": 1,
   "provides_tier": 1,
   "requires_buildings": [],
   "is_tower": false,
   "is_altar": false,
   "is_main_hall": true,
   "tower_damage_min": 0.0,
   "tower_damage_max": 0.0,
   "tower_attack_type": "",
   "tower_cooldown": 0.0,
   "tower_range_px": 0.0,
   "sprite": "res://assets/sprites/buildings/hu_town_hall.png",
   "sprite_scale": 0.22
  },
  "hu_keep": {
   "key": "hu_keep",
   "name_cn": "主城堡",
   "faction": "human",
   "hp": 2000,
   "armor": 5,
   "armor_type": "fortified",
   "gold": 320,
   "lumber": 210,
   "build_time": 140,
   "size": [
    4,
    4
   ],
   "provides_food": 14,
   "is_depot": true,
   "trains": [
    "hu_peasant"
   ],
   "researches": [],
   "upgrades_to": "",
   "requires_tier": 1,
   "provides_tier": 2,
   "requires_buildings": [],
   "is_tower": false,
   "is_altar": false,
   "is_main_hall": true,
   "tower_damage_min": 0.0,
   "tower_damage_max": 0.0,
   "tower_attack_type": "",
   "tower_cooldown": 0.0,
   "tower_range_px": 0.0,
   "sprite": "res://assets/sprites/buildings/hu_keep.png",
   "sprite_scale": 0.22
  },
  "hu_farm": {
   "key": "hu_farm",
   "name_cn": "农场",
   "faction": "human",
   "hp": 500,
   "armor": 5,
   "armor_type": "fortified",
   "gold": 80,
   "lumber": 20,
   "build_time": 35,
   "size": [
    2,
    2
   ],
   "provides_food": 6,
   "is_depot": false,
   "trains": [],
   "researches": [],
   "upgrades_to": "",
   "requires_tier": 1,
   "provides_tier": 1,
   "requires_buildings": [],
   "is_tower": false,
   "is_altar": false,
   "is_main_hall": false,
   "tower_damage_min": 0.0,
   "tower_damage_max": 0.0,
   "tower_attack_type": "",
   "tower_cooldown": 0.0,
   "tower_range_px": 0.0,
   "sprite": "res://assets/sprites/buildings/hu_farm.png",
   "sprite_scale": 0.22
  },
  "hu_barracks": {
   "key": "hu_barracks",
   "name_cn": "兵营",
   "faction": "human",
   "hp": 1500,
   "armor": 5,
   "armor_type": "fortified",
   "gold": 160,
   "lumber": 60,
   "build_time": 60,
   "size": [
    3,
    3
   ],
   "provides_food": 0,
   "is_depot": false,
   "trains": [
    "hu_footman",
    "hu_rifleman"
   ],
   "researches": [],
   "upgrades_to": "",
   "requires_tier": 1,
   "provides_tier": 1,
   "requires_buildings": [],
   "is_tower": false,
   "is_altar": false,
   "is_main_hall": false,
   "tower_damage_min": 0.0,
   "tower_damage_max": 0.0,
   "tower_attack_type": "",
   "tower_cooldown": 0.0,
   "tower_range_px": 0.0,
   "sprite": "res://assets/sprites/buildings/hu_barracks.png",
   "sprite_scale": 0.22
  },
  "hu_blacksmith": {
   "key": "hu_blacksmith",
   "name_cn": "铁匠铺",
   "faction": "human",
   "hp": 1200,
   "armor": 5,
   "armor_type": "fortified",
   "gold": 140,
   "lumber": 40,
   "build_time": 70,
   "size": [
    3,
    3
   ],
   "provides_food": 0,
   "is_depot": false,
   "trains": [],
   "researches": [
    "attack",
    "armor"
   ],
   "upgrades_to": "",
   "requires_tier": 1,
   "provides_tier": 1,
   "requires_buildings": [
    "hu_barracks"
   ],
   "is_tower": false,
   "is_altar": false,
   "is_main_hall": false,
   "tower_damage_min": 0.0,
   "tower_damage_max": 0.0,
   "tower_attack_type": "",
   "tower_cooldown": 0.0,
   "tower_range_px": 0.0,
   "sprite": "res://assets/sprites/buildings/hu_blacksmith.png",
   "sprite_scale": 0.22
  },
  "hu_arcane_sanctum": {
   "key": "hu_arcane_sanctum",
   "name_cn": "神秘圣地",
   "faction": "human",
   "hp": 1050,
   "armor": 5,
   "armor_type": "fortified",
   "gold": 150,
   "lumber": 140,
   "build_time": 70,
   "size": [
    3,
    3
   ],
   "provides_food": 0,
   "is_depot": false,
   "trains": [
    "hu_priest",
    "hu_sorceress"
   ],
   "researches": [],
   "upgrades_to": "",
   "requires_tier": 2,
   "provides_tier": 1,
   "requires_buildings": [],
   "is_tower": false,
   "is_altar": false,
   "is_main_hall": false,
   "tower_damage_min": 0.0,
   "tower_damage_max": 0.0,
   "tower_attack_type": "",
   "tower_cooldown": 0.0,
   "tower_range_px": 0.0,
   "sprite": "res://assets/sprites/buildings/hu_arcane_sanctum.png",
   "sprite_scale": 0.22
  },
  "hu_guard_tower": {
   "key": "hu_guard_tower",
   "name_cn": "防御塔",
   "faction": "human",
   "hp": 500,
   "armor": 5,
   "armor_type": "heavy",
   "gold": 70,
   "lumber": 50,
   "build_time": 50,
   "size": [
    2,
    2
   ],
   "provides_food": 0,
   "is_depot": false,
   "trains": [],
   "researches": [],
   "upgrades_to": "",
   "requires_tier": 1,
   "provides_tier": 1,
   "requires_buildings": [],
   "is_tower": true,
   "is_altar": false,
   "is_main_hall": false,
   "tower_damage_min": 23.0,
   "tower_damage_max": 27.0,
   "tower_attack_type": "pierce",
   "tower_cooldown": 0.9,
   "tower_range_px": 250.0,
   "sprite": "res://assets/sprites/buildings/hu_guard_tower.png",
   "sprite_scale": 0.22
  },
  "hu_altar_of_kings": {
   "key": "hu_altar_of_kings",
   "name_cn": "国王祭坛",
   "faction": "human",
   "hp": 900,
   "armor": 5,
   "armor_type": "fortified",
   "gold": 180,
   "lumber": 50,
   "build_time": 60,
   "size": [
    3,
    3
   ],
   "provides_food": 0,
   "is_depot": false,
   "trains": [],
   "researches": [],
   "upgrades_to": "",
   "requires_tier": 1,
   "provides_tier": 1,
   "requires_buildings": [
    "hu_barracks"
   ],
   "is_tower": false,
   "is_altar": true,
   "is_main_hall": false,
   "tower_damage_min": 0.0,
   "tower_damage_max": 0.0,
   "tower_attack_type": "",
   "tower_cooldown": 0.0,
   "tower_range_px": 0.0,
   "sprite": "res://assets/sprites/buildings/hu_altar_of_kings.png",
   "sprite_scale": 0.22
  },
  "or_great_hall": {
   "key": "or_great_hall",
   "name_cn": "大厅",
   "faction": "orc",
   "hp": 1500,
   "armor": 5,
   "armor_type": "fortified",
   "gold": 385,
   "lumber": 185,
   "build_time": 135,
   "size": [
    4,
    4
   ],
   "provides_food": 11,
   "is_depot": true,
   "trains": [
    "or_peon"
   ],
   "researches": [],
   "upgrades_to": "or_stronghold",
   "requires_tier": 1,
   "provides_tier": 1,
   "requires_buildings": [],
   "is_tower": false,
   "is_altar": false,
   "is_main_hall": true,
   "tower_damage_min": 0.0,
   "tower_damage_max": 0.0,
   "tower_attack_type": "",
   "tower_cooldown": 0.0,
   "tower_range_px": 0.0,
   "sprite": "res://assets/sprites/buildings/or_great_hall.png",
   "sprite_scale": 0.22
  },
  "or_stronghold": {
   "key": "or_stronghold",
   "name_cn": "要塞",
   "faction": "orc",
   "hp": 2000,
   "armor": 5,
   "armor_type": "fortified",
   "gold": 315,
   "lumber": 190,
   "build_time": 140,
   "size": [
    4,
    4
   ],
   "provides_food": 11,
   "is_depot": true,
   "trains": [
    "or_peon"
   ],
   "researches": [],
   "upgrades_to": "",
   "requires_tier": 1,
   "provides_tier": 2,
   "requires_buildings": [],
   "is_tower": false,
   "is_altar": false,
   "is_main_hall": true,
   "tower_damage_min": 0.0,
   "tower_damage_max": 0.0,
   "tower_attack_type": "",
   "tower_cooldown": 0.0,
   "tower_range_px": 0.0,
   "sprite": "res://assets/sprites/buildings/or_stronghold.png",
   "sprite_scale": 0.22
  },
  "or_orc_burrow": {
   "key": "or_orc_burrow",
   "name_cn": "兽人地堡",
   "faction": "orc",
   "hp": 600,
   "armor": 5,
   "armor_type": "heavy",
   "gold": 160,
   "lumber": 40,
   "build_time": 50,
   "size": [
    2,
    2
   ],
   "provides_food": 10,
   "is_depot": false,
   "trains": [],
   "researches": [],
   "upgrades_to": "",
   "requires_tier": 1,
   "provides_tier": 1,
   "requires_buildings": [],
   "is_tower": false,
   "is_altar": false,
   "is_main_hall": false,
   "tower_damage_min": 0.0,
   "tower_damage_max": 0.0,
   "tower_attack_type": "",
   "tower_cooldown": 0.0,
   "tower_range_px": 0.0,
   "sprite": "res://assets/sprites/buildings/or_orc_burrow.png",
   "sprite_scale": 0.22
  },
  "or_barracks": {
   "key": "or_barracks",
   "name_cn": "兵营",
   "faction": "orc",
   "hp": 1200,
   "armor": 5,
   "armor_type": "fortified",
   "gold": 180,
   "lumber": 50,
   "build_time": 60,
   "size": [
    3,
    3
   ],
   "provides_food": 0,
   "is_depot": false,
   "trains": [
    "or_grunt",
    "or_headhunter"
   ],
   "researches": [],
   "upgrades_to": "",
   "requires_tier": 1,
   "provides_tier": 1,
   "requires_buildings": [],
   "is_tower": false,
   "is_altar": false,
   "is_main_hall": false,
   "tower_damage_min": 0.0,
   "tower_damage_max": 0.0,
   "tower_attack_type": "",
   "tower_cooldown": 0.0,
   "tower_range_px": 0.0,
   "sprite": "res://assets/sprites/buildings/or_barracks.png",
   "sprite_scale": 0.22
  },
  "or_war_mill": {
   "key": "or_war_mill",
   "name_cn": "战争磨坊",
   "faction": "orc",
   "hp": 1000,
   "armor": 5,
   "armor_type": "fortified",
   "gold": 205,
   "lumber": 0,
   "build_time": 70,
   "size": [
    3,
    3
   ],
   "provides_food": 0,
   "is_depot": false,
   "trains": [],
   "researches": [
    "attack",
    "armor"
   ],
   "upgrades_to": "",
   "requires_tier": 1,
   "provides_tier": 1,
   "requires_buildings": [],
   "is_tower": false,
   "is_altar": false,
   "is_main_hall": false,
   "tower_damage_min": 0.0,
   "tower_damage_max": 0.0,
   "tower_attack_type": "",
   "tower_cooldown": 0.0,
   "tower_range_px": 0.0,
   "sprite": "res://assets/sprites/buildings/or_war_mill.png",
   "sprite_scale": 0.22
  },
  "or_spirit_lodge": {
   "key": "or_spirit_lodge",
   "name_cn": "灵魂归宿",
   "faction": "orc",
   "hp": 800,
   "armor": 5,
   "armor_type": "fortified",
   "gold": 150,
   "lumber": 135,
   "build_time": 70,
   "size": [
    3,
    3
   ],
   "provides_food": 0,
   "is_depot": false,
   "trains": [
    "or_shaman"
   ],
   "researches": [],
   "upgrades_to": "",
   "requires_tier": 2,
   "provides_tier": 1,
   "requires_buildings": [],
   "is_tower": false,
   "is_altar": false,
   "is_main_hall": false,
   "tower_damage_min": 0.0,
   "tower_damage_max": 0.0,
   "tower_attack_type": "",
   "tower_cooldown": 0.0,
   "tower_range_px": 0.0,
   "sprite": "res://assets/sprites/buildings/or_spirit_lodge.png",
   "sprite_scale": 0.22
  },
  "or_watch_tower": {
   "key": "or_watch_tower",
   "name_cn": "了望塔",
   "faction": "orc",
   "hp": 500,
   "armor": 3,
   "armor_type": "heavy",
   "gold": 110,
   "lumber": 80,
   "build_time": 60,
   "size": [
    2,
    2
   ],
   "provides_food": 0,
   "is_depot": false,
   "trains": [],
   "researches": [],
   "upgrades_to": "",
   "requires_tier": 1,
   "provides_tier": 1,
   "requires_buildings": [],
   "is_tower": true,
   "is_altar": false,
   "is_main_hall": false,
   "tower_damage_min": 16.0,
   "tower_damage_max": 18.0,
   "tower_attack_type": "pierce",
   "tower_cooldown": 0.6,
   "tower_range_px": 250.0,
   "sprite": "res://assets/sprites/buildings/or_watch_tower.png",
   "sprite_scale": 0.22
  },
  "or_altar_of_storms": {
   "key": "or_altar_of_storms",
   "name_cn": "风暴祭坛",
   "faction": "orc",
   "hp": 900,
   "armor": 5,
   "armor_type": "fortified",
   "gold": 180,
   "lumber": 50,
   "build_time": 60,
   "size": [
    3,
    3
   ],
   "provides_food": 0,
   "is_depot": false,
   "trains": [],
   "researches": [],
   "upgrades_to": "",
   "requires_tier": 1,
   "provides_tier": 1,
   "requires_buildings": [
    "or_barracks"
   ],
   "is_tower": false,
   "is_altar": true,
   "is_main_hall": false,
   "tower_damage_min": 0.0,
   "tower_damage_max": 0.0,
   "tower_attack_type": "",
   "tower_cooldown": 0.0,
   "tower_range_px": 0.0,
   "sprite": "res://assets/sprites/buildings/or_altar_of_storms.png",
   "sprite_scale": 0.22
  }
 }
}
```


##### `scripts/core/event_bus.gd`（新建，22 行）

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
```


##### `scripts/core/game_clock.gd`（新建，33 行）

```gdscript
extends Node
## 游戏时钟（autoload：GameClock）。
## 所有冷却、计时都用 GameClock.now（单位：秒），不要用 Time.get_ticks_msec()，
## 这样暂停和倍速才是正确的。无头测试里配合 --fixed-fps 60 可以全速快进。

var now: float = 0.0
var running: bool = true


func _ready() -> void:
	# 比所有单位先跑，单位在同一帧里读到的是本帧开始后的时间
	process_physics_priority = -1000


func _physics_process(delta: float) -> void:
	if running:
		now += delta


## 测试用：清零
func reset() -> void:
	now = 0.0


## 距离时间点 t 过去了多久
func since(t: float) -> float:
	return now - t


## 把秒数格式化成 m:ss，日志用
static func format(t: float) -> String:
	var total := int(t)
	return "%d:%02d" % [total / 60, total % 60]
```


##### `scripts/core/path_grid.gd`（新建，149 行）

```gdscript
extends Node
## 寻路网格（autoload：PathGrid）。AStarGrid2D 的薄封装：32 像素一格，只记静态障碍
## （建筑、树、岩石、金矿、地图边框）。单位之间不进网格，靠碰撞体和局部避让解决。

const CELL := 32

var _astar := AStarGrid2D.new()
var cols := 0
var rows := 0
var rect := Rect2()            # 地图像素范围，原点固定 (0, 0)


func _ready() -> void:
	_astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	_astar.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	_astar.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE


## 建立空网格并封一圈 1 格宽的边框。关卡开始时调用一次
func setup(map_rect: Rect2) -> void:
	rect = Rect2(Vector2.ZERO, map_rect.size)
	cols = int(ceil(rect.size.x / CELL))
	rows = int(ceil(rect.size.y / CELL))
	_astar.region = Rect2i(0, 0, cols, rows)
	_astar.cell_size = Vector2(CELL, CELL)
	_astar.update()
	set_rect_solid(Rect2i(0, 0, cols, 1), true)
	set_rect_solid(Rect2i(0, rows - 1, cols, 1), true)
	set_rect_solid(Rect2i(0, 0, 1, rows), true)
	set_rect_solid(Rect2i(cols - 1, 0, 1, rows), true)


## 世界坐标 -> 格子
func to_cell(p: Vector2) -> Vector2i:
	return Vector2i(int(floor(p.x / CELL)), int(floor(p.y / CELL)))


## 格子 -> 该格中心的世界坐标
func cell_center(c: Vector2i) -> Vector2:
	return Vector2(c.x * CELL + CELL * 0.5, c.y * CELL + CELL * 0.5)


## 格子矩形 -> 世界矩形
func cells_to_rect(r: Rect2i) -> Rect2:
	return Rect2(r.position.x * CELL, r.position.y * CELL, r.size.x * CELL, r.size.y * CELL)


func in_bounds(c: Vector2i) -> bool:
	return c.x >= 0 and c.y >= 0 and c.x < cols and c.y < rows


func set_solid(c: Vector2i, solid: bool) -> void:
	if in_bounds(c):
		_astar.set_point_solid(c, solid)


func set_rect_solid(r: Rect2i, solid: bool) -> void:
	for x in range(r.position.x, r.end.x):
		for y in range(r.position.y, r.end.y):
			set_solid(Vector2i(x, y), solid)


func is_solid(c: Vector2i) -> bool:
	return not in_bounds(c) or _astar.is_point_solid(c)


func is_solid_at(p: Vector2) -> bool:
	return is_solid(to_cell(p))


## 一块格子矩形（可带外扩 margin 格）是否全部空闲。选址用
func is_rect_free(r: Rect2i, margin: int = 0) -> bool:
	var grown := r.grow(margin)
	for x in range(grown.position.x, grown.end.x):
		for y in range(grown.position.y, grown.end.y):
			if is_solid(Vector2i(x, y)):
				return false
	return true


## 离 c 最近的空闲格（由近到远一圈圈找）。找不到时原样返回 c
func nearest_free_cell(c: Vector2i, max_radius: int = 16) -> Vector2i:
	if not is_solid(c):
		return c
	for r in range(1, max_radius + 1):
		for x in range(c.x - r, c.x + r + 1):
			for y in [c.y - r, c.y + r]:
				if not is_solid(Vector2i(x, y)):
					return Vector2i(x, y)
		for y in range(c.y - r + 1, c.y + r):
			for x in [c.x - r, c.x + r]:
				if not is_solid(Vector2i(x, y)):
					return Vector2i(x, y)
	return c


## 求一条从 from 到 to 的世界坐标路径（不含起点）。
## 起点或终点落在障碍里时，会先挪到最近的空闲格。
## 两点之间不连通时返回空数组，调用方要自己兜底。
func find_path(from: Vector2, to: Vector2) -> PackedVector2Array:
	var from_cell := to_cell(from)
	var to_cell := to_cell(to)
	if is_solid(from_cell):
		from_cell = nearest_free_cell(from_cell)
	if is_solid(to_cell):
		to_cell = nearest_free_cell(to_cell)
	var ids := _astar.get_id_path(from_cell, to_cell)
	var points := PackedVector2Array()
	for id in ids:
		points.append(cell_center(id))
	if points.is_empty():
		return points
	# 终点所在格空闲时，把最后一个点换成真实目标，走位更自然
	if not is_solid(to_cell(to)):
		points[points.size() - 1] = to
	return _smooth(from, points)


func has_path(from: Vector2, to: Vector2) -> bool:
	return not find_path(from, to).is_empty()


## 拉绳：从锚点能直线看到的最远点之前的中间点都删掉。
## 每次最多向后看 12 个点，避免长路径上做 O(n²) 的视线检查。
func _smooth(from: Vector2, points: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	var anchor := from
	var i := 0
	while i < points.size():
		var far := i
		var last := mini(points.size() - 1, i + 12)
		for j in range(last, i - 1, -1):
			if _line_clear(anchor, points[j]):
				far = j
				break
		out.append(points[far])
		anchor = points[far]
		i = far + 1
	return out


## a 到 b 的直线是否不穿过障碍格（每半个格子采样一次）
func _line_clear(a: Vector2, b: Vector2) -> bool:
	var dist := a.distance_to(b)
	var steps := int(ceil(dist / (CELL * 0.5))) + 1
	for i in range(steps + 1):
		if is_solid_at(a.lerp(b, float(i) / float(steps))):
			return false
	return true
```


##### `scripts/core/player_state.gd`（新建，63 行）

```gdscript
class_name PlayerState
extends RefCounted
## 一个势力的资源、科技、人口和难度参数。
## 玩家英雄属于 team = World.TEAM_ALLY 的友方势力（基地归 AI 队友，但英雄和队友同阵营）。

signal resources_changed(player: PlayerState)

var id: int = 0
var team: int = 0                  # World.TEAM_ALLY / TEAM_ENEMY / TEAM_NEUTRAL
var faction: String = "human"      # human / orc / neutral
var gold: int = 0
var lumber: int = 0
var tier: int = 1                  # 科技等级：1 = 一本，2 = 二本
var upgrades: Dictionary = {}      # "attack" / "armor" -> 已研究等级
var income_mult: float = 1.0       # 难度：采集到的资源乘这个数
var food_cap: int = 0              # 建筑提供的人口（建筑建成 / 被毁时增减）
var food_used: int = 0             # 单位占用的人口（单位生成 / 死亡时增减）


func can_afford(gold_cost: int, lumber_cost: int = 0) -> bool:
	return gold >= gold_cost and lumber >= lumber_cost


## 资源够就扣掉并返回 true；不够返回 false，什么都不动
func spend(gold_cost: int, lumber_cost: int = 0) -> bool:
	if not can_afford(gold_cost, lumber_cost):
		return false
	gold -= gold_cost
	lumber -= lumber_cost
	resources_changed.emit(self)
	return true


func refund(gold_cost: int, lumber_cost: int = 0) -> void:
	gold += gold_cost
	lumber += lumber_cost
	resources_changed.emit(self)


## 工人交付资源。kind = "gold" / "lumber"；会乘上难度倍率
func add_resource(kind: String, amount: float) -> void:
	var value := int(round(amount * income_mult))
	if kind == "gold":
		gold += value
	else:
		lumber += value
	resources_changed.emit(self)


## 通关奖励、野怪赏金等不走难度倍率的直接加钱
func add_gold_flat(amount: int) -> void:
	gold += amount
	resources_changed.emit(self)


func upgrade_level(key: String) -> int:
	return int(upgrades.get(key, 0))


## 某项升级是否已到顶级
func is_upgrade_maxed(key: String) -> bool:
	var levels: Array = DataRegistry.const_value("upgrades.%s.levels" % key, [])
	return upgrade_level(key) >= levels.size()
```


##### `scripts/core/unit_grid.gd`（新建，49 行）

```gdscript
extends Node
## 单位空间哈希（autoload：UnitGrid）。每个物理帧按 World.units 重建一次。
## 邻域查询用它，不要在每帧的逻辑里 get_nodes_in_group。
## 注册顺序：autoload 的 _physics_process 用 -900 的优先级先跑，
## 保证单位在 _physics_process 里查到的是本帧的快照（GameClock 是 -1000，更早）。

const CELL := 64.0

var _cells: Dictionary = {}    # Vector2i -> Array[Unit]


func _ready() -> void:
	process_physics_priority = -900


func _physics_process(_delta: float) -> void:
	rebuild()


func rebuild() -> void:
	_cells.clear()
	for u in World.units:
		if is_instance_valid(u) and not u.dead:
			register(u)


func register(unit) -> void:
	var cell := Vector2i(int(floor(unit.global_position.x / CELL)), int(floor(unit.global_position.y / CELL)))
	if not _cells.has(cell):
		_cells[cell] = []
	_cells[cell].append(unit)


## 返回覆盖 pos、半径 radius 范围内所有格子里面的单位（格子级粗筛，
## 调用方需要自己再做精确距离判断和过滤）。
func query(pos: Vector2, radius: float) -> Array:
	var result: Array = []
	var min_c := Vector2i(int(floor((pos.x - radius) / CELL)), int(floor((pos.y - radius) / CELL)))
	var max_c := Vector2i(int(floor((pos.x + radius) / CELL)), int(floor((pos.y + radius) / CELL)))
	for x in range(min_c.x, max_c.x + 1):
		for y in range(min_c.y, max_c.y + 1):
			var bucket = _cells.get(Vector2i(x, y))
			if bucket != null:
				result.append_array(bucket)
	return result


func _world_to_cell(pos: Vector2) -> Vector2i:
	return Vector2i(int(floor(pos.x / CELL)), int(floor(pos.y / CELL)))
```


##### `scripts/core/world.gd`（新建，156 行）

```gdscript
extends Node
## 世界注册表（autoload：World）。所有势力，以及它们拥有的单位、建筑、资源点都登记在这里，
## 提供"谁和谁敌对""谁离谁最近"这类全局查询。生成 / 受伤 / 死亡的信号也从这里发出。
##
## 阵营：TEAM_ALLY = 友方（AI 队友 + 玩家英雄），TEAM_ENEMY = 敌方，TEAM_NEUTRAL = 野怪（见谁都打）。

signal unit_spawned(unit: Node)
signal unit_damaged(unit: Node, amount: float, source: Node)
signal unit_died(unit: Node, killer: Node)
signal building_spawned(building: Node)
signal building_completed(building: Node)
signal building_damaged(building: Node, amount: float, source: Node)
signal building_died(building: Node, killer: Node)

const TEAM_ALLY := 0
const TEAM_ENEMY := 1
const TEAM_NEUTRAL := 2

var players: Array = []            # PlayerState
var units: Array = []              # 存活单位（含工人、英雄）
var buildings: Array = []          # 存活建筑（含建造中）
var resource_nodes: Array = []     # 金矿和树
var map_rect: Rect2 = Rect2(0, 0, 2560, 1920)
var rng := RandomNumberGenerator.new()


func _ready() -> void:
	# 固定种子：同样的操作得到同样的随机结果，无头模拟才可复现
	rng.seed = 20261128


## 清空整个世界。测试之间、重开关卡时调用。
## immediate = true 会立刻释放节点（只能在测试或关卡切换时用，不能在这些节点自己的回调里用）。
func reset(immediate: bool = true) -> void:
	for list in [units, buildings, resource_nodes]:
		for node in list:
			if is_instance_valid(node):
				if immediate:
					node.free()
				else:
					node.queue_free()
	units = []
	buildings = []
	resource_nodes = []
	players = []


func add_player(team: int, faction: String, start_gold: int = 0, start_lumber: int = 0) -> PlayerState:
	var p := PlayerState.new()
	p.id = players.size()
	p.team = team
	p.faction = faction
	p.gold = start_gold
	p.lumber = start_lumber
	players.append(p)
	return p


func get_player(player_id: int) -> PlayerState:
	return players[player_id] if player_id >= 0 and player_id < players.size() else null


## 某阵营的第一个势力
func player_of_team(team: int) -> PlayerState:
	for p in players:
		if p.team == team:
			return p
	return null


## 两个势力是否敌对。不同阵营就敌对，所以野怪对双方都敌对
func is_hostile(a: PlayerState, b: PlayerState) -> bool:
	return a != null and b != null and a.team != b.team


# ---------------------------------------------------------------------------
# 登记（单位、建筑、资源点在 _ready 里调用登记，销毁时调用注销）
# ---------------------------------------------------------------------------

func register_unit(unit: Node) -> void:
	if units.has(unit):
		return
	units.append(unit)
	if unit.player != null:
		unit.player.food_used += unit.stats.food
	unit_spawned.emit(unit)


func unregister_unit(unit: Node) -> void:
	var idx := units.find(unit)
	if idx >= 0:
		units.remove_at(idx)
		if unit.player != null and unit.stats != null:
			unit.player.food_used = maxi(0, unit.player.food_used - unit.stats.food)


func register_building(building: Node) -> void:
	if buildings.has(building):
		return
	buildings.append(building)
	building_spawned.emit(building)


func unregister_building(building: Node) -> void:
	var idx := buildings.find(building)
	if idx >= 0:
		buildings.remove_at(idx)
		if building.is_constructed and building.player != null:
			building.player.food_cap = maxi(0, building.player.food_cap - building.stats.provides_food)


func register_resource(node: Node) -> void:
	if not resource_nodes.has(node):
		resource_nodes.append(node)


func unregister_resource(node: Node) -> void:
	resource_nodes.erase(node)


# ---------------------------------------------------------------------------
# 查询
# ---------------------------------------------------------------------------

func alive_units_of(player: PlayerState) -> Array:
	var result: Array = []
	for u in units:
		if is_instance_valid(u) and not u.dead and u.player == player:
			result.append(u)
	return result


## player 是否有已建成的某 key 建筑
func has_building(player: PlayerState, key: String) -> bool:
	for b in buildings:
		if is_instance_valid(b) and not b.dead and b.player == player and b.stats.key == key and b.is_constructed:
			return true
	return false


func count_buildings(player: PlayerState, key: String, include_constructing: bool = true) -> int:
	var n := 0
	for b in buildings:
		if not is_instance_valid(b) or b.dead or b.player != player or b.stats.key != key:
			continue
		if b.is_constructed or include_constructing:
			n += 1
	return n


func buildings_of(player: PlayerState, key: String = "") -> Array:
	var result: Array = []
	for b in buildings:
		if is_instance_valid(b) and not b.dead and b.player == player and (key == "" or b.stats.key == key):
			result.append(b)
	return result
```


##### `scripts/data/damage_table.gd`（新建，32 行）

```gdscript
class_name DamageTable
extends RefCounted
## 攻击类型 × 护甲类型的克制倍率，以及护甲减伤公式。
## 克制表由 DataRegistry 在启动时从 data/damage_table.json 载入（官方现行数值）。

const ARMOR_COEF := 0.06

static var _table: Dictionary = {}


## DataRegistry 启动时调用一次
static func load_table(json: Dictionary) -> void:
	_table = json.get("table", {})


## 克制倍率。未知类型按 1.0 处理
static func multiplier(attack_type: String, armor_type: String) -> float:
	var row: Dictionary = _table.get(attack_type, {})
	return float(row.get(armor_type, 100)) / 100.0


## 护甲对伤害的减免比例。正护甲递减减免，如 5 点护甲减 23.08%。
## 负护甲返回负数，表示受伤增加：-1 点护甲时受伤是 0.94^1 = 1.06 倍（War3 规则）
static func armor_reduction(armor: float) -> float:
	if armor >= 0.0:
		return ARMOR_COEF * armor / (1.0 + ARMOR_COEF * armor)
	return pow(0.94, -armor) - 1.0


## 实际伤害 = 基础伤害 × 克制倍率 × (1 - 护甲减免)
static func compute(base: float, attack_type: String, armor: float, armor_type: String) -> float:
	return base * multiplier(attack_type, armor_type) * (1.0 - armor_reduction(armor))
```


##### `scripts/data/data_registry.gd`（新建，85 行）

```gdscript
extends Node
## 数据注册表（autoload：DataRegistry）。启动时把 data/ 下的 JSON 读成内存对象。
## 改数值的流程：改 tools/import_wc3_data.py 里的名单（兵种 / 建筑数值）
## 或 data/constants.json（规则参数），然后重跑导入脚本、重启游戏。

var units: Dictionary = {}        # key -> UnitStats
var buildings: Dictionary = {}    # key -> BuildingStats
var constants: Dictionary = {}
var load_errors: PackedStringArray = PackedStringArray()


func _ready() -> void:
	reload_all()


## 读（或重读）全部数据文件。load_errors 非空说明有文件缺失或格式错误
func reload_all() -> void:
	units.clear()
	buildings.clear()
	load_errors = PackedStringArray()
	constants = _read_json("constants.json")
	DamageTable.load_table(_read_json("damage_table.json"))
	var roster := _read_json("wc3_units_buildings.json")
	for key in roster.get("units", {}):
		units[key] = UnitStats.from_dict(roster["units"][key])
	for key in roster.get("buildings", {}):
		buildings[key] = BuildingStats.from_dict(roster["buildings"][key])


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


## 某势力的战斗单位 key（不含工人和英雄），按 key 排序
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


##### `scripts/stats/building_stats.gd`（新建，66 行）

```gdscript
class_name BuildingStats
extends Resource
## 建筑的静态数值。由 DataRegistry 从 data/wc3_units_buildings.json 读入。

@export var key: String = ""
@export var name_cn: String = ""
@export var faction: String = "human"
@export var hp: int = 500
@export var armor: float = 5.0
@export var armor_type: String = "fortified"   # 多数建筑是城甲，防御塔是重甲
@export var gold: int = 0
@export var lumber: int = 0
@export var build_time: float = 0.0            # 建造秒数
@export var size: Vector2i = Vector2i(2, 2)    # 占地格数（每格 32 像素）
@export var provides_food: int = 0             # 提供的人口
@export var is_depot: bool = false             # 是否能交付资源（主基地）
@export var trains: PackedStringArray = PackedStringArray()          # 能训练的单位 key
@export var researches: PackedStringArray = PackedStringArray()      # 能研究的升级 key
@export var upgrades_to: String = ""           # 主基地升级后的建筑 key
@export var provides_tier: int = 1             # 建成后势力达到的科技等级
@export var requires_tier: int = 1
@export var requires_buildings: PackedStringArray = PackedStringArray()
@export var is_tower: bool = false
@export var is_altar: bool = false             # 英雄复活点
@export var is_main_hall: bool = false         # 胜负判定用
@export var tower_damage_min: float = 0.0
@export var tower_damage_max: float = 0.0
@export var tower_attack_type: String = "pierce"
@export var tower_cooldown: float = 1.0
@export var tower_range_px: float = 250.0
@export var sprite: String = ""
@export var sprite_scale: float = 0.22


static func from_dict(d: Dictionary) -> BuildingStats:
	var s := BuildingStats.new()
	s.key = String(d.get("key", ""))
	s.name_cn = String(d.get("name_cn", s.key))
	s.faction = String(d.get("faction", "human"))
	s.hp = int(d.get("hp", 500))
	s.armor = float(d.get("armor", 0.0))
	s.armor_type = String(d.get("armor_type", "fortified"))
	s.gold = int(d.get("gold", 0))
	s.lumber = int(d.get("lumber", 0))
	s.build_time = float(d.get("build_time", 0.0))
	var size: Array = d.get("size", [2, 2])
	s.size = Vector2i(int(size[0]), int(size[1]))
	s.provides_food = int(d.get("provides_food", 0))
	s.is_depot = bool(d.get("is_depot", false))
	s.trains = PackedStringArray(d.get("trains", []))
	s.researches = PackedStringArray(d.get("researches", []))
	s.upgrades_to = String(d.get("upgrades_to", ""))
	s.provides_tier = int(d.get("provides_tier", 1))
	s.requires_tier = int(d.get("requires_tier", 1))
	s.requires_buildings = PackedStringArray(d.get("requires_buildings", []))
	s.is_tower = bool(d.get("is_tower", false))
	s.is_altar = bool(d.get("is_altar", false))
	s.is_main_hall = bool(d.get("is_main_hall", false))
	s.tower_damage_min = float(d.get("tower_damage_min", 0.0))
	s.tower_damage_max = float(d.get("tower_damage_max", 0.0))
	s.tower_attack_type = String(d.get("tower_attack_type", "pierce"))
	s.tower_cooldown = float(d.get("tower_cooldown", 1.0))
	s.tower_range_px = float(d.get("tower_range_px", 250.0))
	s.sprite = String(d.get("sprite", ""))
	s.sprite_scale = float(d.get("sprite_scale", 0.22))
	return s
```


##### `scripts/stats/stat_set.gd`（新建，53 行）

```gdscript
class_name StatSet
extends RefCounted
## 运行时属性计算：最终值 = (基础值 + Σ平加) × Π倍率。
## 每个修正都带来源 id（升级、光环、buff、减速……），同一来源同一属性再次添加会覆盖而不是叠加。

var _base: Dictionary = {}
var _mods: Dictionary = {}    # "来源id|属性名" -> {"flat": 平加, "mult": 倍率}


func _init(base: Dictionary = {}) -> void:
	_base = base.duplicate()


func set_base(stat: String, value: float) -> void:
	_base[stat] = value


func get_base(stat: String) -> float:
	return float(_base.get(stat, 0.0))


## 添加修正。同 source_id + 同 stat 再调用会覆盖旧值。
func add_modifier(source_id: String, stat: String, flat: float = 0.0, mult: float = 1.0) -> void:
	_mods[source_id + "|" + stat] = {"flat": flat, "mult": mult}


## 去掉某一项修正
func remove_modifier(source_id: String, stat: String) -> void:
	_mods.erase(source_id + "|" + stat)


## 去掉某个来源的全部修正（buff 到期、走出光环范围）
func remove_source(source_id: String) -> void:
	var prefix := source_id + "|"
	for key in _mods.keys():
		if String(key).begins_with(prefix):
			_mods.erase(key)


## 某来源是否正在影响某属性
func has_modifier(source_id: String, stat: String) -> bool:
	return _mods.has(source_id + "|" + stat)


func get_value(stat: String) -> float:
	var value: float = get_base(stat)
	var mult: float = 1.0
	var suffix := "|" + stat
	for key in _mods:
		if String(key).ends_with(suffix):
			value += float(_mods[key]["flat"])
			mult *= float(_mods[key]["mult"])
	return value * mult
```


##### `scripts/stats/unit_stats.gd`（新建，64 行）

```gdscript
class_name UnitStats
extends Resource
## 单位、工人、英雄的静态数值。
## 由 DataRegistry 从 data/wc3_units_buildings.json 读入，不要手写 .tres。
## 改数值：改 tools/import_wc3_data.py 里的名单后重跑导入。

@export var key: String = ""
@export var name_cn: String = ""
@export var kind: String = "unit"            # unit / worker / hero
@export var faction: String = "human"        # human / orc / neutral
@export var hp: int = 100
@export var mana: int = 0
@export var mana_regen: float = 0.0          # 每秒回魔
@export var armor: float = 0.0
@export var armor_type: String = "medium"    # light / medium / heavy / unarmored / hero
@export var damage_min: float = 0.0
@export var damage_max: float = 0.0
@export var attack_type: String = "normal"   # normal / pierce / siege / magic / hero / chaos / spell
@export var attack_cooldown: float = 1.0     # 两次攻击之间的秒数
@export var attack_range_px: float = 44.0    # 近战 44，远程 230
@export var move_speed_px: float = 176.0     # 每秒像素
@export var radius: float = 12.0             # 碰撞半径
@export var gold: int = 0
@export var lumber: int = 0
@export var food: int = 0                    # 占用人口
@export var build_time: float = 0.0          # 训练秒数
@export var requires_tier: int = 1           # 需要的科技等级
@export var requires_buildings: PackedStringArray = PackedStringArray()
@export var abilities: PackedStringArray = PackedStringArray()   # 技能 key（PR5 用）
@export var sprite: String = ""
@export var sprite_scale: float = 0.12
@export var can_fight: bool = true           # false = 不自动索敌（工人）


## 从导入脚本生成的字典构建
static func from_dict(d: Dictionary) -> UnitStats:
	var s := UnitStats.new()
	s.key = String(d.get("key", ""))
	s.name_cn = String(d.get("name_cn", s.key))
	s.kind = String(d.get("kind", "unit"))
	s.faction = String(d.get("faction", "human"))
	s.hp = int(d.get("hp", 100))
	s.mana = int(d.get("mana", 0))
	s.mana_regen = float(d.get("mana_regen", 0.0))
	s.armor = float(d.get("armor", 0.0))
	s.armor_type = String(d.get("armor_type", "medium"))
	s.damage_min = float(d.get("damage_min", 0.0))
	s.damage_max = float(d.get("damage_max", 0.0))
	s.attack_type = String(d.get("attack_type", "normal"))
	s.attack_cooldown = float(d.get("attack_cooldown", 1.0))
	s.attack_range_px = float(d.get("attack_range_px", 44.0))
	s.move_speed_px = float(d.get("move_speed_px", 176.0))
	s.radius = float(d.get("radius", 12.0))
	s.gold = int(d.get("gold", 0))
	s.lumber = int(d.get("lumber", 0))
	s.food = int(d.get("food", 0))
	s.build_time = float(d.get("build_time", 0.0))
	s.requires_tier = int(d.get("requires_tier", 1))
	s.requires_buildings = PackedStringArray(d.get("requires_buildings", []))
	s.abilities = PackedStringArray(d.get("abilities", []))
	s.sprite = String(d.get("sprite", ""))
	s.sprite_scale = float(d.get("sprite_scale", 0.12))
	s.can_fight = s.kind != "worker"
	return s
```


##### `scripts/systems/ground.gd`（新建，27 行）

```gdscript
extends Node2D
## 地面底色。PR9 会换成真正的地形贴图，现在只画一块底色和可开关的网格（调寻路时用）。

@export var map_rect: Rect2 = Rect2(0, 0, 2560, 1920)
@export var base_color: Color = Color("55893c")
@export var grid_color: Color = Color(0, 0, 0, 0.12)
@export var show_grid: bool = false


func _draw() -> void:
	draw_rect(map_rect, base_color)
	if not show_grid:
		return
	var cell := 32
	var x := cell
	while x < map_rect.size.x:
		draw_line(Vector2(x, 0), Vector2(x, map_rect.size.y), grid_color, 1.0)
		x += cell
	var y := cell
	while y < map_rect.size.y:
		draw_line(Vector2(0, y), Vector2(map_rect.size.x, y), grid_color, 1.0)
		y += cell


func toggle_grid() -> void:
	show_grid = not show_grid
	queue_redraw()
```


##### `scripts/systems/main.gd`（新建，13 行）

```gdscript
extends Node2D
## 游戏场景根节点。
## PR0：只把世界和地面摆好，放一张英雄贴图确认美术管线通。
## PR1 起在这里生成可移动的英雄；PR2 起生成两个 AI 势力的基地；PR7 换成读关卡配置。

@onready var ground: Node2D = $Ground


func _ready() -> void:
	World.reset()
	PathGrid.setup(World.map_rect)
	ground.map_rect = World.map_rect
	ground.queue_redraw()
```


##### `scenes/main.tscn`（新建，19 行）

```ini
[gd_scene load_steps=4 format=3]

[ext_resource type="Script" path="res://scripts/systems/main.gd" id="1"]
[ext_resource type="Script" path="res://scripts/systems/ground.gd" id="2"]
[ext_resource type="Texture2D" path="res://assets/sprites/units/hu_archmage.png" id="3"]

[node name="Main" type="Node2D"]
script = ExtResource("1")

[node name="Ground" type="Node2D" parent="."]
script = ExtResource("2")

[node name="HeroPreview" type="Sprite2D" parent="."]
position = Vector2(640, 400)
scale = Vector2(0.6, 0.6)
texture = ExtResource("3")

[node name="Camera2D" type="Camera2D" parent="."]
position = Vector2(640, 360)
```


##### `tools/copy_assets.gd`（新建，66 行）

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


##### `tools/import_wc3_data.py`（新建，297 行）

```python
#!/usr/bin/env python3
"""从 War3 调研数据导入首版兵种与建筑数值。

输出（写到 --out 目录）：
  wc3_units_buildings.json  首版人族 / 兽族的单位、英雄、建筑数值
  damage_table.json         官方攻击类型 x 护甲类型克制表

只用 Python 标准库。默认读取 E:/godot/blender/warcraft3/research 下的
entities.json（解析后的 wiki 数值）和 wiki_raw/*.wikitext（原始文本）。

已知坑（本脚本已处理）：
  entities.json 里 21 个实体的 armortype 是 Flesh / Metal（材质，不是护甲类型），
  真正的护甲类型在原始 wikitext 的 |defensetype= 或 |armortype= 字段里。

用法：
  python tools/import_wc3_data.py
  python tools/import_wc3_data.py --research E:/godot/blender/warcraft3/research --out data
"""
import argparse
import datetime
import json
import pathlib
import re
import sys

# ---------------------------------------------------------------------------
# 首版名单。base = 从 entities.json 自动取的数值之外，需要手工指定的字段。
# range_kind 决定攻击距离：melee / ranged / tower / none
# ---------------------------------------------------------------------------
RANGE_PX = {"melee": 44.0, "ranged": 230.0, "tower": 250.0, "none": 0.0}

UNITS = {
    # 人族（友方 AI 队友 + 玩家英雄）
    "hu_peasant":       dict(kind="worker", range_kind="melee",  sprite_scale=0.11),
    "hu_footman":       dict(kind="unit",   range_kind="melee"),
    "hu_rifleman":      dict(kind="unit",   range_kind="ranged", requires_buildings=["hu_blacksmith"]),
    "hu_priest":        dict(kind="unit",   range_kind="ranged", requires_tier=2, abilities=["heal"]),
    "hu_sorceress":     dict(kind="unit",   range_kind="ranged", requires_tier=2, abilities=["slow"]),
    "hu_archmage":      dict(kind="hero",   range_kind="ranged", sprite_scale=0.15),
    "hu_mountain_king": dict(kind="hero",   range_kind="melee",  sprite_scale=0.15),
    # 兽族（敌方 AI）
    "or_peon":          dict(kind="worker", range_kind="melee",  sprite_scale=0.11),
    "or_grunt":         dict(kind="unit",   range_kind="melee"),
    "or_headhunter":    dict(kind="unit",   range_kind="ranged", requires_buildings=["or_war_mill"]),
    "or_shaman":        dict(kind="unit",   range_kind="ranged", requires_tier=2, abilities=["bloodlust"]),
    # 剑圣在 entities.json 里攻击类型为空，按 War3 规则英雄攻击都是 hero
    "or_blademaster":   dict(kind="hero",   range_kind="melee",  sprite_scale=0.15, attack_type="hero"),
}

BUILDINGS = {
    # 人族。size = 占地格数 (x, y)，每格 32 像素
    "hu_town_hall":      dict(size=(4, 4), depot=True, trains=["hu_peasant"], upgrades_to="hu_keep", main_hall=True),
    "hu_keep":           dict(size=(4, 4), depot=True, trains=["hu_peasant"], tier=2, main_hall=True),
    "hu_farm":           dict(size=(2, 2)),
    "hu_barracks":       dict(size=(3, 3), trains=["hu_footman", "hu_rifleman"]),
    "hu_blacksmith":     dict(size=(3, 3), researches=["attack", "armor"], requires_buildings=["hu_barracks"]),
    "hu_arcane_sanctum": dict(size=(3, 3), trains=["hu_priest", "hu_sorceress"], requires_tier=2),
    "hu_guard_tower":    dict(size=(2, 2), tower=True),
    "hu_altar_of_kings": dict(size=(3, 3), altar=True, requires_buildings=["hu_barracks"]),
    # 兽族
    "or_great_hall":     dict(size=(4, 4), depot=True, trains=["or_peon"], upgrades_to="or_stronghold", main_hall=True),
    "or_stronghold":     dict(size=(4, 4), depot=True, trains=["or_peon"], tier=2, main_hall=True),
    "or_orc_burrow":     dict(size=(2, 2)),
    "or_barracks":       dict(size=(3, 3), trains=["or_grunt", "or_headhunter"]),
    "or_war_mill":       dict(size=(3, 3), researches=["attack", "armor"]),
    "or_spirit_lodge":   dict(size=(3, 3), trains=["or_shaman"], requires_tier=2),
    "or_watch_tower":    dict(size=(2, 2), tower=True),
    "or_altar_of_storms": dict(size=(3, 3), altar=True, requires_buildings=["or_barracks"]),
}

UNIT_DEFAULT_SPRITE_SCALE = 0.12
BUILDING_DEFAULT_SPRITE_SCALE = 0.22
PX_PER_WAR3_SPEED = 0.65          # War3 移速 270 -> 175.5 像素/秒
UNIT_RADIUS = 12.0
MANA_REGEN_UNIT = 0.5             # 带魔法单位的回魔（点/秒），PR10 可调
MANA_REGEN_HERO = 1.0

ARMOR_TYPES = {"light", "medium", "heavy", "unarmored", "fortified", "hero"}
ATTACK_TYPE_MAP = {
    "normal": "normal", "pierce": "pierce", "piercing": "pierce",
    "siege": "siege", "magic": "magic", "hero": "hero", "chaos": "chaos",
}

# 官方现行克制表（The Frozen Throne）。来源：
#   https://classic.battle.net/war3/basics/armorandweapontypes.shtml
#   https://warcraft.wiki.gg/wiki/Warcraft_III_armor_and_attack_types
# 数值是百分比。注意旧工程《魔兽争霸3数值逆向工程分析》里英雄一列有误，不要照抄。
DAMAGE_TABLE = {
    "_source": [
        "https://classic.battle.net/war3/basics/armorandweapontypes.shtml",
        "https://warcraft.wiki.gg/wiki/Warcraft_III_armor_and_attack_types",
    ],
    "armor_types": ["light", "medium", "heavy", "unarmored", "fortified", "hero"],
    "table": {
        "normal": {"light": 100, "medium": 150, "heavy": 100, "unarmored": 100, "fortified": 70, "hero": 100},
        "pierce": {"light": 200, "medium": 75,  "heavy": 100, "unarmored": 150, "fortified": 35, "hero": 50},
        "siege":  {"light": 100, "medium": 50,  "heavy": 100, "unarmored": 150, "fortified": 150, "hero": 50},
        "magic":  {"light": 125, "medium": 75,  "heavy": 200, "unarmored": 100, "fortified": 35, "hero": 50},
        "hero":   {"light": 100, "medium": 100, "heavy": 100, "unarmored": 100, "fortified": 50, "hero": 100},
        "chaos":  {"light": 100, "medium": 100, "heavy": 100, "unarmored": 100, "fortified": 100, "hero": 100},
        "spell":  {"light": 100, "medium": 100, "heavy": 100, "unarmored": 100, "fortified": 100, "hero": 70},
    },
}


def first_int(value):
    """从 '400 (0, If hired first)' 这类字符串里取第一个整数，取不到按 0。"""
    if value is None:
        return 0
    match = re.match(r"-?\d+", str(value).strip())
    return int(match.group()) if match else 0


def first_float(value):
    """取字符串开头的数字（可带小数），如 '1.59 (Basic 2.13)' -> 1.59；取不到按 0。"""
    if value is None:
        return 0.0
    match = re.match(r"-?\d+(?:\.\d+)?", str(value).strip())
    return float(match.group()) if match else 0.0


def parse_damage(value):
    """'12-13 (12.5 avg)' -> (12.0, 13.0)；解析不了返回 (0.0, 0.0)。"""
    match = re.match(r"\s*(\d+)\s*-\s*(\d+)", str(value or ""))
    return (float(match.group(1)), float(match.group(2))) if match else (0.0, 0.0)


def parse_speed(value):
    """'Average (270)' / '270' -> 270。"""
    match = re.search(r"\((\d+)\)", str(value or ""))
    if match:
        return int(match.group(1))
    return first_int(value)


def parse_food_provided(value):
    """'Produces 12' -> 12；空 -> 0。"""
    match = re.search(r"(\d+)", str(value or ""))
    return int(match.group(1)) if match else 0


def field_from_wikitext(text, name):
    """取 wikitext 里 |name=value 一行的值（不处理模板嵌套）。"""
    match = re.search(r"^\|\s*%s\s*=\s*(.*)$" % re.escape(name), text, re.MULTILINE)
    return match.group(1).strip() if match else ""


def resolve_armor_type(key, entity, wiki_dir):
    """护甲类型：entities.json 不可信，以 wikitext 的 defensetype / armortype 为准。"""
    candidates = []
    wiki_path = wiki_dir / ("%s.wikitext" % key)
    if wiki_path.exists():
        text = wiki_path.read_text(encoding="utf-8")
        candidates.append(field_from_wikitext(text, "defensetype"))
        candidates.append(field_from_wikitext(text, "armortype"))
    candidates.append(entity.get("armortype", ""))
    for raw in candidates:
        low = re.sub(r"\s*\(.*\)", "", raw.split(",")[0]).strip().lower()
        if low in ARMOR_TYPES:
            return low
    raise SystemExit("护甲类型无法确定: %s (候选 %r)" % (key, candidates))


def convert_attack_type(raw):
    low = str(raw or "").strip().lower().replace("missile", "magic")
    if low not in ATTACK_TYPE_MAP:
        return ""
    return ATTACK_TYPE_MAP[low]


def build_unit(key, entity, override):
    dmg_min, dmg_max = parse_damage(entity.get("attack1"))
    out = {
        "key": key,
        "name_cn": entity.get("cn", key),
        "kind": override["kind"],
        "faction": "human" if key.startswith("hu_") else "orc",
        "hp": first_int(entity.get("hp")),
        "mana": first_int(entity.get("mana")),
        "mana_regen": MANA_REGEN_HERO if override["kind"] == "hero" else MANA_REGEN_UNIT,
        "armor": first_int(entity.get("armor")),
        "armor_type": None,  # 稍后填
        "damage_min": dmg_min,
        "damage_max": dmg_max,
        "attack_type": override.get("attack_type") or convert_attack_type(entity.get("attacktype")),
        "attack_cooldown": first_float(entity.get("cooldown")),  # 资料里是小数，如 '1.35'
        "attack_range_px": RANGE_PX[override["range_kind"]],
        "move_speed_px": round(parse_speed(entity.get("speed")) * PX_PER_WAR3_SPEED, 1),
        "radius": UNIT_RADIUS,
        "gold": first_int(entity.get("gold")),
        "lumber": first_int(entity.get("lumber")),
        "food": first_int(entity.get("food")),
        "build_time": first_int(entity.get("buildtime")),
        "requires_tier": override.get("requires_tier", 1),
        "requires_buildings": override.get("requires_buildings", []),
        "abilities": override.get("abilities", []),
        "sprite": "res://assets/sprites/units/%s.png" % key,
        "sprite_scale": override.get("sprite_scale", UNIT_DEFAULT_SPRITE_SCALE),
        # 资料原文，留作核对用，运行时不读
        "_source_values": {
            "attack1": entity.get("attack1", ""),
            "cooldown": entity.get("cooldown", ""),
            "speed": entity.get("speed", ""),
        },
    }
    return out


def build_building(key, entity, override):
    size_x, size_y = override["size"]
    out = {
        "key": key,
        "name_cn": entity.get("cn", key),
        "faction": "human" if key.startswith("hu_") else "orc",
        "hp": first_int(entity.get("hp")),
        "armor": first_int(entity.get("armor")),
        "armor_type": None,  # 稍后填
        "gold": first_int(entity.get("gold")),
        "lumber": first_int(entity.get("lumber")),
        "build_time": first_int(entity.get("buildtime")),
        "size": [size_x, size_y],
        "provides_food": parse_food_provided(entity.get("food")),
        "is_depot": bool(override.get("depot", False)),
        "trains": override.get("trains", []),
        "researches": override.get("researches", []),
        "upgrades_to": override.get("upgrades_to", ""),
        "requires_tier": override.get("requires_tier", 1),
        "provides_tier": override.get("tier", 1),  # 二本主基地建成 / 升完后势力进入二本
        "requires_buildings": override.get("requires_buildings", []),
        "is_tower": bool(override.get("tower", False)),
        "is_altar": bool(override.get("altar", False)),
        "is_main_hall": bool(override.get("main_hall", False)),
        "tower_damage_min": 0.0,
        "tower_damage_max": 0.0,
        "tower_attack_type": "",
        "tower_cooldown": 0.0,
        "tower_range_px": 0.0,
        "sprite": "res://assets/sprites/buildings/%s.png" % key,
        "sprite_scale": BUILDING_DEFAULT_SPRITE_SCALE,
    }
    if out["is_tower"]:
        out["tower_damage_min"], out["tower_damage_max"] = parse_damage(entity.get("attack1"))
        out["tower_attack_type"] = convert_attack_type(entity.get("attacktype"))
        out["tower_cooldown"] = first_float(entity.get("cooldown"))
        out["tower_range_px"] = RANGE_PX["tower"]
    return out


def main():
    default_research = r"E:/godot/blender/warcraft3/research"
    parser = argparse.ArgumentParser(description="导入 War3 首版数值")
    parser.add_argument("--research", default=default_research, help="调研数据目录（含 entities.json 和 wiki_raw/）")
    parser.add_argument("--out", default=str(pathlib.Path(__file__).resolve().parent.parent / "data"), help="输出目录")
    args = parser.parse_args()

    research = pathlib.Path(args.research)
    wiki_dir = research / "wiki_raw"
    entities = json.loads((research / "entities.json").read_text(encoding="utf-8"))

    units = {}
    for key, override in UNITS.items():
        if key not in entities:
            raise SystemExit("entities.json 里没有: %s" % key)
        unit = build_unit(key, entities[key], override)
        unit["armor_type"] = resolve_armor_type(key, entities[key], wiki_dir)
        units[key] = unit

    buildings = {}
    for key, override in BUILDINGS.items():
        if key not in entities:
            raise SystemExit("entities.json 里没有: %s" % key)
        building = build_building(key, entities[key], override)
        building["armor_type"] = resolve_armor_type(key, entities[key], wiki_dir)
        buildings[key] = building

    out_dir = pathlib.Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)
    payload = {
        "_meta": {
            "generated_at": datetime.date.today().isoformat(),
            "source": str(research),
            "note": "由 tools/import_wc3_data.py 生成，不要手改；要改数值请改脚本里的名单或 data/constants.json。",
        },
        "units": units,
        "buildings": buildings,
    }
    (out_dir / "wc3_units_buildings.json").write_text(json.dumps(payload, ensure_ascii=False, indent=1), encoding="utf-8")
    (out_dir / "damage_table.json").write_text(json.dumps(DAMAGE_TABLE, ensure_ascii=False, indent=1), encoding="utf-8")
    print("OK 单位 %d 个，建筑 %d 个 -> %s" % (len(units), len(buildings), out_dir))
    for key, unit in units.items():
        print("  %-18s %-8s hp=%-4d dmg=%.0f-%.0f %-7s cd=%.2f armor=%d %-9s speed=%.0f" % (
            key, unit["name_cn"], unit["hp"], unit["damage_min"], unit["damage_max"],
            unit["attack_type"], unit["attack_cooldown"], unit["armor"], unit["armor_type"], unit["move_speed_px"]))


if __name__ == "__main__":
    sys.exit(main())
```


##### `tools/verify.bat`（新建，42 行）

```bat
@echo off
rem verify.bat - one-shot verification: import -> script check -> all tests.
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

echo [verify] 1/3 import
"%GODOT%" --headless --path . --import --quit
if errorlevel 1 goto :fail

echo [verify] 2/3 script check
"%GODOT%" --headless --path . --script res://tests/check_scripts.gd
if errorlevel 1 goto :fail

echo [verify] 3/3 tests
"%GODOT%" --headless --fixed-fps 60 --path . --script res://tests/run_tests.gd -- %1
if errorlevel 1 goto :fail

echo [verify] ALL PASSED
exit /b 0

:fail
echo [verify] FAILED - fix the topmost SCRIPT ERROR first; later ones are usually side effects.
exit /b 1
```


##### `tests/cases/pr0/test_data_and_core.gd`（新建，145 行）

```gdscript
extends "res://tests/support/test_case.gd"
## PR0 验收：数据导入正确、克制表和护甲公式、属性叠加、势力资源、输入动作、主场景能加载。


func test_data_files_load() -> void:
	eq(DataRegistry.load_errors.size(), 0, "数据文件都存在且能解析")
	ok(DataRegistry.units.size() >= 12, "至少导入 12 个单位，实际 %d" % DataRegistry.units.size())
	ok(DataRegistry.buildings.size() >= 16, "至少导入 16 个建筑，实际 %d" % DataRegistry.buildings.size())
	ok(DataRegistry.const_value("economy.start_gold", 0) == 500, "能读到常量 economy.start_gold")


func test_armor_types_are_fixed() -> void:
	# 调研数据里这些实体的护甲类型字段是材质（Flesh / Metal），导入脚本必须修正
	eq(DataRegistry.get_unit("hu_footman").armor_type, "heavy", "步兵是重甲")
	eq(DataRegistry.get_unit("hu_rifleman").armor_type, "medium", "火枪手是中甲")
	eq(DataRegistry.get_unit("hu_priest").armor_type, "unarmored", "牧师是无甲")
	eq(DataRegistry.get_unit("hu_archmage").armor_type, "hero", "大法师是英雄甲")
	eq(DataRegistry.get_unit("or_peon").armor_type, "medium", "苦工是中甲")
	eq(DataRegistry.get_unit("or_grunt").armor_type, "heavy", "兽人步兵是重甲")
	eq(DataRegistry.get_building("hu_farm").armor_type, "fortified", "农场是城甲")
	eq(DataRegistry.get_building("hu_guard_tower").armor_type, "heavy", "防御塔是重甲")


func test_imported_numbers() -> void:
	var footman := DataRegistry.get_unit("hu_footman")
	eq(footman.name_cn, "步兵", "步兵中文名")
	eq(footman.gold, 135, "步兵造价 135 金")
	eq(footman.food, 2, "步兵占 2 人口")
	eq(footman.hp, 420, "步兵 420 血")
	near(footman.damage_min, 12.0, 0.001, "步兵最小伤害")
	near(footman.damage_max, 13.0, 0.001, "步兵最大伤害")
	near(footman.attack_cooldown, 1.35, 0.001, "步兵攻击间隔 1.35 秒（小数不能被截断）")
	eq(footman.attack_type, "normal", "步兵普通攻击")
	near(footman.armor, 2.0, 0.001, "步兵 2 点护甲")
	near(footman.move_speed_px, 175.5, 0.1, "步兵移速 = War3 的 270 x 0.65")
	eq(footman.attack_range_px, 44.0, "近战射程 44 像素")
	ok(footman.can_fight, "步兵会自动索敌")

	var rifleman := DataRegistry.get_unit("hu_rifleman")
	eq(rifleman.attack_type, "pierce", "火枪手穿刺攻击")
	eq(rifleman.attack_range_px, 230.0, "远程射程 230 像素")
	eq(rifleman.requires_buildings, PackedStringArray(["hu_blacksmith"]), "火枪手需要铁匠铺")

	var peasant := DataRegistry.get_unit("hu_peasant")
	ok(not peasant.can_fight, "工人不自动索敌")
	near(peasant.move_speed_px, 123.5, 0.1, "农民移速 = 190 x 0.65")

	eq(DataRegistry.get_unit("or_blademaster").attack_type, "hero", "剑圣是英雄攻击（原始数据里为空，靠名单补上）")

	var hall := DataRegistry.get_building("hu_town_hall")
	eq(hall.provides_food, 12, "城镇大厅提供 12 人口")
	eq(hall.size, Vector2i(4, 4), "城镇大厅占地 4x4 格")
	ok(hall.is_depot, "城镇大厅是资源交付点")
	eq(hall.upgrades_to, "hu_keep", "城镇大厅升级成主城堡")
	eq(DataRegistry.get_building("hu_keep").provides_tier, 2, "主城堡把势力带到二本")
	ok(DataRegistry.get_building("hu_guard_tower").is_tower, "防御塔会攻击")


func test_damage_table() -> void:
	near(DamageTable.multiplier("normal", "medium"), 1.5, 0.0001, "普通攻击打中甲 150%")
	near(DamageTable.multiplier("pierce", "light"), 2.0, 0.0001, "穿刺打轻甲 200%")
	near(DamageTable.multiplier("pierce", "hero"), 0.5, 0.0001, "穿刺打英雄 50%（旧分析文档写错了这一格）")
	near(DamageTable.multiplier("siege", "fortified"), 1.5, 0.0001, "攻城打城甲 150%")
	near(DamageTable.multiplier("magic", "heavy"), 2.0, 0.0001, "魔法打重甲 200%")
	near(DamageTable.multiplier("hero", "fortified"), 0.5, 0.0001, "英雄攻击打城甲 50%")
	near(DamageTable.multiplier("spell", "hero"), 0.7, 0.0001, "法术打英雄 70%")
	near(DamageTable.multiplier("chaos", "hero"), 1.0, 0.0001, "混乱攻击对英雄 100%")
	near(DamageTable.multiplier("normal", "unknown_type"), 1.0, 0.0001, "未知护甲类型按 100%")


func test_armor_formula() -> void:
	near(DamageTable.armor_reduction(0.0), 0.0, 0.0001, "0 护甲不减伤")
	near(DamageTable.armor_reduction(1.0), 0.0566, 0.0005, "1 护甲减伤 5.66%")
	near(DamageTable.armor_reduction(5.0), 0.2308, 0.0005, "5 护甲减伤 23.08%")
	near(DamageTable.armor_reduction(20.0), 0.5455, 0.0005, "20 护甲减伤 54.55%")
	near(DamageTable.compute(200.0, "normal", 0.0, "heavy"), 200.0, 0.001, "0 护甲全额伤害")
	near(DamageTable.compute(100.0, "pierce", 0.0, "light"), 200.0, 0.001, "克制倍率生效")
	near(DamageTable.compute(100.0, "normal", 5.0, "heavy"), 76.92, 0.05, "护甲减免生效")
	# 负护甲是加伤：-1 点护甲时受伤 2 - 0.94^1 = 1.06 倍
	near(DamageTable.compute(100.0, "normal", -1.0, "heavy"), 106.0, 0.01, "负护甲加伤")


func test_stat_set() -> void:
	var stats := StatSet.new({"attack_damage": 12.0, "move_speed": 100.0})
	near(stats.get_value("attack_damage"), 12.0, 0.0001, "基础值")
	stats.add_modifier("upgrade_attack", "attack_damage", 1.5)
	near(stats.get_value("attack_damage"), 13.5, 0.0001, "升级后 +1.5")
	stats.add_modifier("upgrade_attack", "attack_damage", 3.0)
	near(stats.get_value("attack_damage"), 15.0, 0.0001, "同一来源再添加是覆盖而不是叠加")
	stats.add_modifier("bloodlust", "attack_damage", 0.0, 1.4)
	near(stats.get_value("attack_damage"), 21.0, 0.0001, "先加后乘：(12 + 3) x 1.4")
	stats.remove_source("upgrade_attack")
	near(stats.get_value("attack_damage"), 16.8, 0.0001, "移除来源后 (12) x 1.4")
	near(stats.get_value("move_speed"), 100.0, 0.0001, "别的属性不受影响")
	ok(not stats.has_modifier("upgrade_attack", "attack_damage"), "has_modifier 能查到来源已被移除")


func test_player_state() -> void:
	var p := PlayerState.new()
	p.gold = 100
	p.lumber = 50
	ok(p.can_afford(100, 50), "刚好买得起")
	ok(p.spend(100, 50), "花费成功")
	ok(not p.can_afford(1, 0), "花完就买不起")
	ok(not p.spend(10, 0), "买不起时花费返回 false")
	eq(p.gold, 0, "失败的花费不扣钱")
	p.refund(30, 5)
	eq(p.gold, 30, "退款加回金币")
	p.income_mult = 1.5
	p.add_resource("gold", 10.0)
	eq(p.gold, 45, "采集收入乘难度倍率")
	p.add_resource("lumber", 10.0)
	eq(p.lumber, 20, "木材也乘倍率（退款剩的 5 + 10 x 1.5）")
	eq(p.upgrade_level("attack"), 0, "初始没有升级")
	ok(not p.is_upgrade_maxed("attack"), "攻击升级未满")
	p.upgrades["attack"] = 2
	ok(p.is_upgrade_maxed("attack"), "两级后攻击升满")
	eq(p.food_cap, 0, "初始人口上限为 0（由建筑提供）")


func test_input_actions_exist() -> void:
	var actions := ["cmd_move", "cmd_attack_move", "cmd_stop", "cmd_hold", "select_click",
		"hero_center", "signal_attack", "signal_defend", "camera_up", "camera_down",
		"camera_left", "camera_right", "camera_drag", "zoom_in", "zoom_out", "pause",
		"debug_grid", "skill_1", "skill_2", "skill_3", "skill_4"]
	for action in actions:
		ok(InputMap.has_action(action), "输入动作存在: %s" % action)
		if InputMap.has_action(action):
			ok(InputMap.action_get_events(action).size() > 0, "输入动作绑定了按键: %s" % action)


func test_main_scene_loads() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")
	ok(packed != null, "main.tscn 能加载")
	if packed == null:
		return
	var inst := packed.instantiate()
	tree.root.add_child(inst)
	await frames(3)
	var preview: Sprite2D = inst.get_node_or_null("HeroPreview")
	ok(preview != null, "场景里有 HeroPreview 贴图节点")
	if preview != null:
		ok(preview.texture != null, "英雄贴图已导入并能加载（没导入时会是 null）")
	ok(PathGrid.cols > 0, "主场景启动后寻路网格已建立")
	inst.free()
```


##### `tests/check_scripts.gd`（新建，61 行）

```gdscript
extends SceneTree
## 脚本批量检查：把 scripts/ tests/ tools/ 下所有 .gd 各编译一遍。
## 语法错误、类型不匹配、漏写函数都会让编译返回非 0。在工程根目录运行：
##   godot --headless --path . --script res://tests/check_scripts.gd
## 退出码：0 = 全部通过，1 = 有文件编译失败（失败原因看上面的 SCRIPT ERROR 输出）。
## 改完代码先跑这个，再跑 run_tests.gd。
##
## 实现说明：对每个文件新建一个临时 GDScript、把 class_name 行注释掉再编译。
## 不能直接 reload 工程里的脚本：有实例的脚本会报 "Cannot reload script while instances exist"，
## 带 class_name 的会报 "hides a global script class"，而且可能卡死。
## 注释掉的 class_name 不影响检查：脚本里引用这些类型时仍然能从全局类表里找到。

const DIRS := ["res://scripts", "res://tests", "res://tools"]


func _initialize() -> void:
	var bad: Array[String] = []
	var count := 0
	for dir_path in DIRS:
		var files: Array[String] = []
		_collect(dir_path, files)
		files.sort()
		for path in files:
			count += 1
			if _check(path) != OK:
				bad.append(path)
	for path in bad:
		print("  编译失败: %s" % path)
	print("== 脚本检查：%d 个文件，%d 个失败 ==" % [count, bad.size()])
	quit(1 if not bad.is_empty() else 0)


func _check(path: String) -> Error:
	var script := GDScript.new()
	script.source_code = _strip_class_name(FileAccess.get_file_as_string(path))
	return script.reload()


## 把 "class_name X" 行换成注释
func _strip_class_name(source: String) -> String:
	var out: PackedStringArray = PackedStringArray()
	for line in source.split("\n"):
		out.append("# " + line if line.begins_with("class_name ") else line)
	return "\n".join(out)


func _collect(dir_path: String, out: Array[String]) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		var full := dir_path.path_join(entry)
		if dir.current_is_dir():
			if not entry.begins_with("."):
				_collect(full, out)
		elif entry.ends_with(".gd"):
			out.append(full)
		entry = dir.get_next()
	dir.list_dir_end()
```


##### `tests/run_tests.gd`（新建，22 行）

```gdscript
extends SceneTree
## 无头测试入口。在工程根目录运行：
##   godot --headless --fixed-fps 60 --path . --script res://tests/run_tests.gd
## 只跑某一步的测试（路径里含 pr2 的文件）：
##   godot --headless --fixed-fps 60 --path . --script res://tests/run_tests.gd -- pr2
## 退出码：0 = 全部通过，1 = 有失败。CI 和执行 AI 都以退出码为准。


func _initialize() -> void:
	_run()


func _run() -> void:
	# 物理世界在第一帧之后才建立，之前调用 move_and_slide 会报 "get_space() is null"
	await process_frame
	var filter := ""
	for arg in OS.get_cmdline_user_args():
		if not arg.begins_with("--"):
			filter = arg
	var runner := preload("res://tests/support/test_runner.gd").new(self)
	var passed: bool = await runner.run_dir("res://tests/cases", filter)
	quit(0 if passed else 1)
```


##### `tests/support/test_case.gd`（新建，53 行）

```gdscript
extends RefCounted
## 测试用例基类。测试文件用路径继承它：
##   extends "res://tests/support/test_case.gd"
## 每个以 test_ 开头的方法是一个测试，运行器会逐个调用；方法里可以 await frames(n) / seconds(s)。

var tree: SceneTree
var case_name: String = ""
var failures: Array[String] = []
var checks: int = 0


## 每个测试开始前调用，可覆盖
func setup() -> void:
	pass


## 每个测试结束后调用（无论成功失败），可覆盖
func teardown() -> void:
	pass


## 断言条件成立
func ok(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failures.append(message)
		print("    x %s" % message)


## 断言相等
func eq(actual, expected, message: String) -> void:
	ok(actual == expected, "%s（期望 %s，实际 %s）" % [message, str(expected), str(actual)])


## 断言两个浮数相近
func near(actual: float, expected: float, tolerance: float, message: String) -> void:
	ok(absf(actual - expected) <= tolerance, "%s（期望 %.4f，误差不超过 %.4f，实际 %.4f）" % [message, expected, tolerance, actual])


## 直接记一条失败
func fail(message: String) -> void:
	ok(false, message)


## 等待 n 个物理帧（60 帧 = 1 秒游戏时间）
func frames(n: int) -> void:
	for i in n:
		await tree.physics_frame


## 等待 n 秒游戏时间
func seconds(s: float) -> void:
	await frames(int(ceil(s * 60.0)))
```


##### `tests/support/test_runner.gd`（新建，69 行）

```gdscript
extends RefCounted
## 测试运行器：找出某目录下所有 test_*.gd，运行其中每个 test_ 开头的方法。
## filter 不为空时，只跑路径里包含该字符串的文件（例如 "pr2" 只跑 PR2 的测试）。

var tree: SceneTree
var ran: int = 0
var total_checks: int = 0
var total_failures: int = 0


func _init(t: SceneTree) -> void:
	tree = t


## 返回 true = 全部通过
func run_dir(dir_path: String, filter: String = "") -> bool:
	var files: Array[String] = []
	_collect(dir_path, files)
	files.sort()
	var started_ms := Time.get_ticks_msec()
	for path in files:
		if filter != "" and not path.contains(filter):
			continue
		await _run_file(path)
	var elapsed := Time.get_ticks_msec() - started_ms
	print("== 测试结束：运行 %d 个，检查 %d 次，失败 %d 次，耗时 %.1f 秒 ==" % [ran, total_checks, total_failures, elapsed / 1000.0])
	return total_failures == 0


func _run_file(path: String) -> void:
	var script: GDScript = load(path)
	if script == null:
		total_failures += 1
		print("加载失败: %s" % path)
		return
	print(path.get_file())
	for method in script.get_script_method_list():
		var method_name := String(method["name"])
		if not method_name.begins_with("test_"):
			continue
		var case = script.new()
		case.tree = tree
		case.case_name = method_name
		case.setup()
		await case.call(method_name)
		case.teardown()
		ran += 1
		total_checks += case.checks
		total_failures += case.failures.size()
		if not case.failures.is_empty():
			for failure in case.failures:
				print("  失败 %s: %s" % [method_name, failure])


func _collect(dir_path: String, out: Array[String]) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		var full := dir_path.path_join(entry)
		if dir.current_is_dir():
			if not entry.begins_with("."):
				_collect(full, out)
		elif entry.begins_with("test_") and entry.ends_with(".gd"):
			out.append(full)
		entry = dir.get_next()
	dir.list_dir_end()
```


## 6. 操作步骤

在 `E:\godot\war3_like` 下按顺序执行。

1. **建文件。** 按第 3 节的清单建目录和文件，代码从第 5 节原样复制。注意三点：GDScript 用 Tab 缩进；JSON 不能有注释和多余的逗号；`.tscn` 一个字符都不能错。

2. **生成数据。**

   ```
   python tools/import_wc3_data.py
   ```

   预期输出的第一行是 `OK 单位 12 个，建筑 16 个 -> ...\data`，后面跟着 12 行单位摘要。

3. **第一次导入**（建立类缓存，必须先做）。

   ```
   "E:\godot\tools\godot461\Godot_v4.6.1-stable_win64_console.exe" --headless --path . --import --quit
   ```

   会刷一屏导入进度（一百多行），没有 `ERROR` 就是正常。

4. **复制渲染图。**

   ```
   "E:\godot\tools\godot461\Godot_v4.6.1-stable_win64_console.exe" --headless --path . --script res://tools/copy_assets.gd
   ```

   预期输出：`复制了 28 张图；缺少 0 张`。

5. **一键验证**（会再导入一次，把 28 张图导进来）。

   ```
   tools\verify.bat
   ```

6. **带窗口运行。**

   ```
   "E:\godot\tools\godot461\Godot_v4.6.1-stable_win64_console.exe" --path .
   ```

## 7. 验证

### 7.1 自动验证

第 5 步的预期输出，逐行对照：

```
[verify] 1/3 import
（导入进度，略）
[verify] 2/3 script check
== 脚本检查：19 个文件，0 个失败 ==
[verify] 3/3 tests
test_data_and_core.gd
== 测试结束：运行 9 个，检查 118 次，失败 0 次，耗时 0.x 秒 ==
[verify] ALL PASSED
```

整个输出里不能有 `SCRIPT ERROR`，也不能有以 `ERROR:` 开头的行。

### 7.2 需要人眼确认

带窗口运行主场景（第 6 步），确认：

- 窗口 1280×720，里面是一整块绿色地面，铺满窗口。
- 画面中央偏下有一张大法师的图（骑白马的法师），底部对齐在画面中间的高度。
- 关闭窗口时控制台没有报错。

## 8. 验收清单

- [ ] `tools\verify.bat` 输出 `ALL PASSED`，脚本数 19、测试数 9、检查数 118 全部对上
- [ ] 输出里没有任何 `SCRIPT ERROR` 或 `ERROR:`
- [ ] `data/` 下有三个 JSON：`constants.json`、`damage_table.json`、`wc3_units_buildings.json`
- [ ] `assets/sprites/units/` 有 12 张 PNG，`assets/sprites/buildings/` 有 16 张 PNG
- [ ] 带窗口运行：绿色地面 + 大法师图，关闭时无报错
- [ ] `tools\verify.bat pr0` 能只跑 PR0 的测试

## 9. 易错点

1. **没有先导入就跑脚本。** 新工程里 `class_name` 的类型 Godot 还不认识，报 `Could not find type "UnitStats" in the current scope`。所以第 3 步必须排在复制渲染图之前；`verify.bat` 每次也都会先导入。
2. **用 `--script` 启动的入口脚本里直接写了 `World`。** 入口脚本编译时全局单例还不存在，报 `Identifier not found: World`。入口脚本里要用单例，写成 `root.get_node("World")`，或者先 `await process_frame` 再 `load()` 真正的逻辑。测试框架就是这样分的。
3. **入口脚本的 `_initialize()` 里调用了物理相关的东西。** 这时物理世界还没建立，报 `Parameter "body->get_space()" is null`。先 `await process_frame`。
4. **从无类型的数组、字典、节点变量里取值做运算时用了 `:=`。** 报 `Cannot infer the type of "x" variable because the value doesn't have a set type`。写成 `var x: Vector2 = ...`。
5. **把 `check_scripts.gd` 改成直接 `reload()` 工程里的脚本。** 见 4.6。
6. **`.bat` 文件里写了中文。** cmd 按 GBK 解析批处理，UTF-8 中文会把命令拆断，报 `'AI' is not recognized as an internal or external command`。`verify.bat` 必须保持纯 ASCII。
7. **格式化字符串里的 `%` 没有写成 `%%`。** 报 `String formatting error: unsupported format character`。
8. **GDScript 不支持同名函数重载**，参数不同也不行；`pass`、`class`、`break` 这类关键字不能当变量名；子类不能声明和父类同名的成员，常量也不行。
9. **手写的 `.tscn`**：每个非根节点都要写 `parent="."` 或父节点路径；`ext_resource` 可以只写 `path` 不写 `uid`。
10. **JSON 文件被编辑器自动加了 BOM 或换行符变化。** `DataRegistry.load_errors` 非空时会在测试里报出来，按提示修。
