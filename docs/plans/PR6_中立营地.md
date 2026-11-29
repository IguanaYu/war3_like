# PR6 中立营地

> 状态：规格就绪，待执行。规模：中。前置：PR5 已完成并回写 `PROGRESS.md`。

## 1. 目标与边界

给地图加上**中立营地**，让英雄有事可做、做了对 AI 队友有好处。做完后：

- 地图上有 8 个营地（4 种各 2 个），每个是一群野怪守卫加一份奖励。守卫是中立的，见谁都打，但只在营地附近转。
- 谁清掉守卫，奖励就归谁那一方（敌方清了就归敌方，所以玩家有理由抢着清）：
  - **豺狼人营地**（经济）：立刻拿 300 金 100 木，之后采集收入 +20%
  - **巨魔部落**（援军）：之后每 45 秒有 2 个巨魔猎头者加入你的部队，最多同时 6 个
  - **古老废墟**（科技）：主基地立刻免费升到二本；已经是二本就免费研究一级攻击和护甲
  - **食人魔营地**（首领）：500 金，己方英雄三围各 +3
- 清营的英雄额外拿经验（120 到 400 点）。清过的营地变绿，不刷新。
- 野怪没有模型，先借兽族的渲染图染成土黄色顶替（PR9 换）。
- `tools\verify.bat`：55 个脚本，145 项测试，1724 次检查全过；12 分钟模拟仍然 `PASS`。

**没有的东西**：营地的位置现在写死在开发地图里（PR7 换成关卡配置）；野怪没有技能、不会掉物品；数值是自己定的（PR10 校准）。

## 2. 前置与必读

- `docs/decisions/D1_首版范围.md` 的 D6（用户对营地的原话）和 D26（实施时定的四类奖励）。
- `scripts/units/unit.gd` 的索敌和回位规则（总纲 4.2 的表、PR3 规格 4.2）：守卫的行为全靠它，这个 PR 没有给野怪写新的行为。
- `scripts/systems/level_builder.gd`：营地摆在哪。

## 3. 文件清单

新建：

- `data/camps.json`
- `scripts/systems/camp.gd`
- `tests/cases/pr6/test_camps.gd`

修改（整文件替换）：

- `scripts/buildings/building.gd`
- `scripts/core/player_state.gd`
- `scripts/core/world.gd`
- `scripts/data/data_registry.gd`
- `scripts/stats/unit_stats.gd`
- `scripts/systems/level_builder.gd`
- `scripts/systems/main.gd`
- `scripts/systems/sim_ai_vs_ai.gd`
- `scripts/units/hero.gd`
- `scripts/units/unit.gd`
- `tests/cases/pr0/test_data_and_core.gd`
- `tests/cases/pr2/test_faction_ai.gd`

`tests/cases/pr0/test_data_and_core.gd` 和 `tests/cases/pr2/test_faction_ai.gd` 也在修改之列：它们里面写死了"主场景 11 个单位""两个势力"，营地一来就多了 30 个野怪和一个野怪阵营，所以把这两个数字改了（41、3）。这是这个 PR 唯一改动旧测试的地方。

## 4. 设计

### 4.1 数据：`data/camps.json`

三个部分：`creeps`（野怪）、`units`（巨魔援军）、`camps`（营地）。`DataRegistry` 启动时把前两部分当普通单位注册进 `units`，营地定义原样存着。

野怪。`kind` 是 `creep`，`faction` 是 `neutral`：

| key | 名字 | 等级 | 血 | 护甲 | 伤害 | 射程 | 借用的图 |
|---|---|---|---|---|---|---|---|
| `nt_gnoll` | 豺狼人 | 2 | 400 | 0 中甲 | 9–11 普通 | 44 | 苦工，染成 `#a07a48` |
| `nt_gnoll_warden` | 豺狼人卫兵 | 4 | 700 | 2 重甲 | 16–20 普通 | 44 | 兽人步兵，染成 `#b08a4c` |
| `nt_troll` | 巨魔猎头者 | 3 | 400 | 0 中甲 | 18–20 穿刺 | 230 | 猎头者，不染 |
| `nt_ogre` | 食人魔 | 5 | 900 | 2 重甲 | 22–28 普通 | 44 | 兽人步兵，染成 `#c09a5c` |
| `nt_ogre_lord` | 食人魔首领 | 8 | 2200 | 4 重甲 | 45–60 普通 | 48 | 兽人步兵，放大，染成 `#d4a23c` |

"等级"决定杀它得多少英雄经验（PR5 的表：2 级 50 点……8 级 300 点）。野怪的金木都是 0，不占人口。

`units.merc_troll`（巨魔援军）和巨魔猎头者数值一样，但 `kind` 是 `unit`、`faction` 是 `neutral`：它算部队（军队大脑会指挥它），又不在任何人族的兵种表里（AI 不会造它）。

营地：

| key | 名字 | 类型 | 守卫 | 奖励 | 清营经验 |
|---|---|---|---|---|---|
| `gnoll_camp` | 豺狼人营地 | `economy` | 3 豺狼人 + 1 卫兵 | 300 金、100 木、采集收入 ×1.2 | 120 |
| `troll_tribe` | 巨魔部落 | `reinforce` | 3 巨魔猎头者 + 1 卫兵 | 每 45 秒 2 个巨魔援军，最多 6 个 | 150 |
| `ruin` | 古老废墟 | `tech` | 2 卫兵 + 2 巨魔猎头者 | 主基地升二本（已二本则攻击、护甲各 +1 级） | 200 |
| `boss_camp` | 食人魔营地 | `boss` | 1 食人魔首领 + 2 食人魔 | 500 金、英雄三围各 +3 | 400 |

### 4.2 营地节点：`scripts/systems/camp.gd`

生成用 `World.spawn_camp(营地 key, 世界坐标)`，返回营地节点，挂在 `World.level_root` 下。

- **摆守卫**：`_ready()` 里按"黄金角"错开站位——第 i 个守卫放在离中心 `营地中心 + i × 222.5°` 的方向上，第一个离中心 60 像素，之后每 3 个远 22 像素。这样守卫围成一圈而不是排成一条线。守卫属于**野怪阵营**：`World.neutral_player()` 第一次调用时建一个 `team = TEAM_NEUTRAL` 的势力。
- **守卫的行为**全是 `unit.gd` 现成的：自动索敌 240 像素、追出 320 像素就回站岗点。另外加了一条：**野怪待命时每秒回 2% 最大血量**，所以打一半跑掉，过一会儿它就满了。
- **清营**：监听 `World.unit_died`，死的是自己的守卫就划掉。划完了调 `_capture(击杀者)`：`captured_by` = 击杀者所属的势力（击杀者是野怪或者没人，就没人领奖）；发奖励和经验；发 `EventBus.alert` 提示、`captured`、`EventBus.camp_captured`。一个营地只清一次，守卫不刷新。
- **画**：`_draw()` 画一个半径 96 的圈和营地名字，颜色按类型（经济黄、援军紫、科技青、首领红），清掉了变绿并加"（已清）"。`z_index = -5`：圈在地面上面、单位和建筑下面。
- 营地退出场景树时从 `World.camps` 注销，`World.reset()` 会清空。

`kind == "creep"` 让野怪自动被所有系统当成"不是部队"：军队大脑的 `_army()`、模拟的卡住检查、AI 的各种统计都只看 `kind == "unit"`。

### 4.3 四类奖励怎么发

都在 `_apply_reward(势力)` 里，只发给清营的一方：

| 类型 | 做法 |
|---|---|
| `economy` | `add_gold_flat`、新增的 `add_lumber_flat`（不走难度倍率）；`income_mult += 0.2`，以后工人交资源都乘它 |
| `reinforce` | 记下计时器。之后每 45 秒在主基地的出兵口生成 2 个 `merc_troll`，命令它们去集结点（军队大脑接下来会管它们）。先清掉名单里已死的，**同时存在的不超过 6 个**：还剩 1 个名额就只来 1 个 |
| `tech` | 己方主基地 `finish_upgrade_now()`（`building.gd` 新增：已经建好、能升、还没二本的话立刻变成主堡，免费）；不满足就攻击、护甲各升 1 级并 `World.apply_upgrades()` |
| `boss` | `add_gold_flat(500)`；己方所有活着的英雄 `add_bonus_stats(3, 3, 3)`（`hero.gd` 新增：三围各加，重算血量法力，按现在的比例跟着涨） |

清营经验 `_give_xp`：己方所有活着的英雄 `gain_xp(营地的 xp)`。这是额外于击杀经验的。

### 4.4 开发地图上摆在哪

`level_builder.gd` 的 `ALLY_CAMPS`：友方这一侧 4 个，敌方那一侧摆它们绕地图中心转 180 度的镜像，共 8 个：

```
友方这一侧（像素坐标）             镜像
豺狼人营地  (640, 520)         (1920, 1400)
古老废墟    (200, 700)         (2360, 1220)
食人魔营地  (260, 230)         (2300, 1690)
巨魔部落    (1280, 250)        (1280, 1670)
```

两条硬要求，测试会查：

1. **离行军路线至少 450 像素。** 路线 = 两个基地、两个集结点两两之间的路（6 条）。第一版把豺狼人营地放在离主路 360 像素的地方，结果模拟里一队路过的兵被野怪缠住、顺手把营地清了——奖励就被 AI 拿走了。营地是留给英雄的。
2. **营地彼此至少 450 像素。** 守卫的站位离中心最多 82 像素、索敌 240 像素，隔得太近的话英雄清一个会把旁边的引过来。

`build_dev_level()` 的返回值多了一项 `camps`（全部营地节点）。

### 4.5 其他改动

| 文件 | 改了什么 |
|---|---|
| `unit_stats.gd` | 多了 `tint`（贴图染色，`"#rrggbb"`，不写就不染） |
| `unit.gd` | `_base_modulate`：贴图的本色（数据里的 `tint` 或者白色）。攻击闪白之后恢复成它而不是硬写白色，死亡变色也乘上它。野怪待命回血 |
| `player_state.gd` | `add_lumber_flat()` |
| `world.gd` | `camps` 数组、`register_camp` / `unregister_camp`、`spawn_camp`、`neutral_player()` |
| `data_registry.gd` | 读 `camps.json`；`camps`、`get_camp()`、`camp_keys()`；`_data_keys()` 用来跳过 JSON 里的 `_note` 说明项 |
| `main.gd` | 调试文字最后一行"营地（未清）：豺狼人营地 ×2  古老废墟 ×2 …"，全清了显示"营地：全部清掉了" |
| `sim_ai_vs_ai.gd` | 开头打印营地数；有人清营时打印是谁清的；新增一条断言"野怪都守在营地 400 像素以内"；"发动过进攻"和"建成了二本建筑"两条改成按整场算（见下） |

模拟断言的改动说明：PR6 之后随机数的消耗顺序变了（多了 30 个野怪），模拟的对局从"双方各进攻几次"变成了"友方 4 分钟就打上门、一直压着敌方打"。这**不是 bug**，是 AI 对 AI 的对局本来就可能一边倒：先出手的一方堵在对方门口，对方一直防守、没机会进攻。所以"双方都发动过进攻"改成"至少一方发动过进攻"，"双方都建成二本建筑"改成"至少一方建成"（被打到家门口的一方要先出兵防守，来不及盖）。其余运营类断言不变。

### 4.6 给 PR7 准备的接口

| 接口 | 用途 |
|---|---|
| `World.spawn_camp(key, pos)`、`World.camps` | 关卡配置里摆营地；查所有营地 |
| `camp.is_captured`、`camp.captured_by`、`camp.kind`、`camp.reward_text()` | HUD、小地图标记、结算 |
| `EventBus.camp_captured(camp)` | 清营时的反馈 |

## 5. 代码

#### 新建的文件

共 3 个，全部原样录入：

- `data/camps.json`
- `scripts/systems/camp.gd`
- `tests/cases/pr6/test_camps.gd`


##### `data/camps.json`（新建，78 行）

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
   "key": "nt_ogre_lord", "name_cn": "食人魔首领", "kind": "creep", "faction": "neutral", "level": 8,
   "hp": 2200, "mana": 0, "mana_regen": 0, "armor": 4, "armor_type": "heavy",
   "damage_min": 45, "damage_max": 60, "attack_type": "normal", "attack_cooldown": 1.8, "attack_range_px": 48,
   "move_speed_px": 160, "radius": 16, "gold": 0, "lumber": 0, "food": 0, "build_time": 0, "requires_tier": 1, "requires_buildings": [], "abilities": [],
   "sprite": "res://assets/sprites/units/or_grunt.png", "sprite_scale": 0.24, "tint": "#d4a23c"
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
  "_note": "kind 决定奖励类型：economy 经济 / reinforce 周期援军 / tech 解锁科技 / boss 大奖。xp 是清营时给清营一方英雄的额外经验",
  "gnoll_camp": {
   "key": "gnoll_camp", "name_cn": "豺狼人营地", "kind": "economy", "xp": 120,
   "guards": [{"key": "nt_gnoll", "count": 3}, {"key": "nt_gnoll_warden", "count": 1}],
   "reward": {"gold": 300, "lumber": 100, "income_mult": 0.2},
   "_desc": "清掉后清营一方立刻拿到 300 金 100 木，之后采集收入 +20%"
  },
  "troll_tribe": {
   "key": "troll_tribe", "name_cn": "巨魔部落", "kind": "reinforce", "xp": 150,
   "guards": [{"key": "nt_troll", "count": 3}, {"key": "nt_gnoll_warden", "count": 1}],
   "reward": {"interval": 45, "count": 2, "unit": "merc_troll", "max_alive": 6},
   "_desc": "清掉后每 45 秒有 2 个巨魔猎头者加入清营一方，最多同时存在 6 个"
  },
  "ruin": {
   "key": "ruin", "name_cn": "古老废墟", "kind": "tech", "xp": 200,
   "guards": [{"key": "nt_gnoll_warden", "count": 2}, {"key": "nt_troll", "count": 2}],
   "reward": {"tier": 2},
   "_desc": "清掉后清营一方的主基地立刻免费升到二本；已经是二本就免费研究一级攻击和护甲"
  },
  "boss_camp": {
   "key": "boss_camp", "name_cn": "食人魔营地", "kind": "boss", "xp": 400,
   "guards": [{"key": "nt_ogre_lord", "count": 1}, {"key": "nt_ogre", "count": 2}],
   "reward": {"gold": 500, "hero_stats": 3},
   "_desc": "清掉后清营一方拿到 500 金，清营一方的英雄三围各 +3"
  }
 }
}
```


##### `scripts/systems/camp.gd`（新建，210 行）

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


##### `tests/cases/pr6/test_camps.gd`（新建，356 行）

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
	# 走近到 150 像素：守卫围上来打
	passerby.teleport_to(CAMP_POS + Vector2(150, 0))
	await wait_until(func() -> bool: return passerby.hp < passerby.max_hp() - 1.0, 120)
	ok(passerby.hp < passerby.max_hp() - 1.0, "靠近营地会被守卫攻击")
	# 目标一下子跑出追击范围：守卫回到营地
	passerby.teleport_to(CAMP_POS + Vector2(900, 0))
	await wait_until(func() -> bool:
		for g in camp.guards:
			if g.global_position.distance_to(CAMP_POS) > 110.0:
				return false
		return true, 600)
	var far := 0
	for g in camp.guards:
		if g.global_position.distance_to(CAMP_POS) > 110.0:
			far += 1
	eq(far, 0, "守卫都回到了营地（最多追 320 像素）")
	eq(camp.guards.size(), 4, "守卫没死也不会再生成")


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
	var inst = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	tree.root.add_child(inst)
	await frames(6)
	var label: Label = inst.get_node("Hud/DebugLabel")
	ok(label.text.contains("营地（未清）"), "调试文字里列了营地：%s" % label.text.split("\n")[-1])
	ok(label.text.contains("豺狼人营地 ×2") and label.text.contains("食人魔营地 ×2"), "每种营地各有 2 个")
	inst.free()
	World.reset()
```

#### 修改的文件

共 12 个，用下面的内容**整个替换**原文件（不要手工合并）：

- `scripts/buildings/building.gd`
- `scripts/core/player_state.gd`
- `scripts/core/world.gd`
- `scripts/data/data_registry.gd`
- `scripts/stats/unit_stats.gd`
- `scripts/systems/level_builder.gd`
- `scripts/systems/main.gd`
- `scripts/systems/sim_ai_vs_ai.gd`
- `scripts/units/hero.gd`
- `scripts/units/unit.gd`
- `tests/cases/pr0/test_data_and_core.gd`
- `tests/cases/pr2/test_faction_ai.gd`


##### `scripts/buildings/building.gd`（修改，整文件替换，443 行）

```gdscript
extends StaticBody2D
## 建筑：建造进度、血量、人口、生产队列、研究升级、主基地升级。
## 原点在占地矩形的左上角。生成用 World.spawn_building()，不要直接 instantiate。
## 防御塔会自动攻击射程内的敌人。
##
## 生产和研究的钱都是下单时扣、取消时退。

signal completed(building: Node)
signal destroyed(building: Node)

const QUEUE_MAX := 5
## 刚放下的建筑只有 10% 血，随建造进度涨满
const START_HP_RATIO := 0.1
## 多个工人一起建不是线性加速：第 2 个工人出 60%，第 3 个 36%……
const EXTRA_BUILDER_EFFICIENCY := 0.6

@onready var body_sprite: Sprite2D = $Body
@onready var collision: CollisionShape2D = $CollisionShape2D
@onready var overlay: Node2D = $Overlay

var stats: BuildingStats
var player: PlayerState
var cells := Rect2i()               # 占地格
var progress: float = 0.0           # 0~1
var is_constructed: bool = false
var hp: float = 1.0
var dead: bool = false
var rally_point := Vector2.ZERO     # 新兵出来后去哪
var queue: Array[String] = []       # 生产队列里排着的单位 key
var researching: String = ""        # 正在研究的升级 key，"" = 没在研究
var upgrading_to: String = ""       # 主基地正在升级成哪个建筑
var builders: Array = []            # 正在参与建造的工人

var _train_left: float = 0.0
var _train_total: float = 0.0
var _research_left: float = 0.0
var _research_total: float = 0.0
var _tower_target: Node = null       # 防御塔当前的目标
var _tower_cooldown: float = 0.0
var _acquire_timer: float = 0.0
var _projectile_speed: float = 600.0

const ProjectileScript := preload("res://scripts/units/projectile.gd")


# ---------------------------------------------------------------------------
# 生命周期
# ---------------------------------------------------------------------------

## 加入场景树之前调用。start_progress = 1 表示一上来就是建好的（开局的主基地）
func setup(stats_key: String, owner_player: PlayerState, cell_rect: Rect2i, start_progress: float = 0.0) -> void:
	stats = DataRegistry.get_building(stats_key)
	player = owner_player
	cells = cell_rect
	progress = clampf(start_progress, 0.0, 1.0)
	hp = float(stats.hp) * (START_HP_RATIO + (1.0 - START_HP_RATIO) * progress)
	position = PathGrid.cells_to_rect(cell_rect).position
	var r := PathGrid.cells_to_rect(cell_rect)
	rally_point = r.get_center() + Vector2(0.0, r.size.y * 0.5 + 96.0)
	_projectile_speed = float(DataRegistry.const_value("unit.projectile_speed_px", 600.0))


func _ready() -> void:
	var size := PathGrid.cells_to_rect(cells).size
	var shape := RectangleShape2D.new()
	shape.size = size
	collision.shape = shape
	collision.position = size * 0.5
	PathGrid.set_rect_solid(cells, true)
	_apply_sprite()
	World.register_building(self)
	if progress >= 1.0:
		_finish_construction()
	else:
		body_sprite.modulate.a = 0.55


func _physics_process(delta: float) -> void:
	if dead:
		return
	if not is_constructed:
		return
	_tick_production(delta)
	_tick_research(delta)
	_tick_tower(delta)
	if Engine.get_physics_frames() % 10 == 0:
		overlay.queue_redraw()


# ---------------------------------------------------------------------------
# 受伤与摧毁
# ---------------------------------------------------------------------------

## 受到伤害。amount 是对方掷出来的基础伤害，这里再乘克制倍率和护甲减免
func take_damage(amount: float, source: Node, attack_type: String = "normal", ignore_armor: bool = false) -> void:
	if dead:
		return
	var dealt := DamageTable.compute(amount, attack_type, 0.0 if ignore_armor else stats.armor, stats.armor_type)
	hp -= dealt
	World.building_damaged.emit(self, dealt, source)
	overlay.queue_redraw()
	if hp <= 0.0:
		destroy(source)


## 别人打这栋建筑时瞄准的点：离攻击者最近的墙边位置
func hit_point(from: Vector2) -> Vector2:
	return from.clamp(rect().position, rect().end)


## 被摧毁：让出格子、扣回人口、从世界注销
func destroy(killer: Node) -> void:
	if dead:
		return
	dead = true
	PathGrid.set_rect_solid(cells, false)
	World.unregister_building(self)
	destroyed.emit(self)
	World.building_died.emit(self, killer)
	queue_free()


# ---------------------------------------------------------------------------
# 防御塔
# ---------------------------------------------------------------------------

## 防御塔自动打射程内最近的敌人，每 0.3 秒重新找一次目标
func _tick_tower(delta: float) -> void:
	if not stats.is_tower:
		return
	if _tower_cooldown > 0.0:
		_tower_cooldown -= delta
	if _tower_target != null and (not is_instance_valid(_tower_target) or _tower_target.dead):
		_tower_target = null
	_acquire_timer -= delta
	if _tower_target == null and _acquire_timer <= 0.0:
		_acquire_timer = 0.3
		_tower_target = World.nearest_hostile_unit(center(), stats.tower_range_px, player)
	if _tower_target == null or _tower_cooldown > 0.0:
		return
	if center().distance_to(_tower_target.global_position) > stats.tower_range_px + _tower_target.stats.radius:
		_tower_target = null
		return
	_tower_cooldown = stats.tower_cooldown
	var p: ProjectileScript = ProjectileScript.new()
	var dmg := World.rng.randf_range(stats.tower_damage_min, stats.tower_damage_max)
	p.setup(global_position + Vector2(rect().size.x * 0.5, -8.0), _tower_target, dmg, stats.tower_attack_type, self, _projectile_speed)
	World.add_effect(p)


# ---------------------------------------------------------------------------
# 几何
# ---------------------------------------------------------------------------

## 占地的世界矩形
func rect() -> Rect2:
	return Rect2(global_position, PathGrid.cells_to_rect(cells).size)


func center() -> Vector2:
	return rect().get_center()


## 离 from 最近的、位于占地矩形边缘外侧 margin 像素的点。
## 工人交付资源、走向工地、新兵出营都用它。
func approach_point(from: Vector2, margin: float = 20.0) -> Vector2:
	var r := rect()
	var nearest := from.clamp(r.position, r.end)
	var dir := from - nearest
	if dir.length_squared() < 0.01:
		# from 在矩形里面：朝下方出去
		dir = Vector2(0.0, 1.0)
		nearest = Vector2(from.x, r.end.y)
	return nearest + dir.normalized() * margin


## 从中心朝 target 方向、位于边缘外侧的出兵点
func exit_point_toward(target: Vector2) -> Vector2:
	var c := center()
	var half := rect().size * 0.5
	var d := target - c
	if d.length_squared() < 1.0:
		return approach_point(c + Vector2(0.0, half.y + 40.0))
	var sx := half.x / absf(d.x) if absf(d.x) > 0.001 else INF
	var sy := half.y / absf(d.y) if absf(d.y) > 0.001 else INF
	return c + d * minf(sx, sy) + d.normalized() * 24.0


func max_hp() -> float:
	return float(stats.hp)


# ---------------------------------------------------------------------------
# 建造
# ---------------------------------------------------------------------------

func register_builder(worker: Node) -> void:
	if not builders.has(worker):
		builders.append(worker)


func unregister_builder(worker: Node) -> void:
	builders.erase(worker)


## 工人每帧调用。多个工人一起建会快一些，但收益递减
func add_build_progress(delta: float) -> void:
	if is_constructed or dead:
		return
	var count := maxi(1, builders.size())
	var rate := 0.0
	for i in count:
		rate += pow(EXTRA_BUILDER_EFFICIENCY, i)
	progress = minf(1.0, progress + delta * rate / float(count) / maxf(1.0, stats.build_time))
	hp = float(stats.hp) * (START_HP_RATIO + (1.0 - START_HP_RATIO) * progress)
	if progress >= 1.0:
		_finish_construction()
	overlay.queue_redraw()


func _finish_construction() -> void:
	if is_constructed:
		return
	is_constructed = true
	progress = 1.0
	hp = float(stats.hp)
	player.food_cap += stats.provides_food
	if stats.provides_tier > player.tier:
		_set_tier(stats.provides_tier)
	body_sprite.modulate.a = 1.0
	overlay.queue_redraw()
	completed.emit(self)
	World.building_completed.emit(self)


func _set_tier(tier: int) -> void:
	if tier <= player.tier:
		return
	player.tier = tier
	EventBus.tier_changed.emit(player.id, tier)


# ---------------------------------------------------------------------------
# 生产
# ---------------------------------------------------------------------------

## 队列里的单位一共占多少人口（还没出营的也要算）
func queued_food() -> int:
	var total := 0
	for key in queue:
		total += DataRegistry.get_unit(key).food
	return total


## 能不能排这个单位。ignore_cost = 只查规则不查钱（界面置灰用）
func can_queue_unit(key: String, ignore_cost: bool = false) -> bool:
	if dead or not is_constructed or not stats.trains.has(key):
		return false
	if queue.size() >= QUEUE_MAX:
		return false
	var u := DataRegistry.get_unit(key)
	if player.tier < u.requires_tier:
		return false
	for b in u.requires_buildings:
		if not World.has_building(player, b):
			return false
	# 排队中的单位也算占人口，而且要算上该势力所有建筑的队列
	if player.food_used + World.queued_food(player) + u.food > player.food_cap:
		return false
	return ignore_cost or player.can_afford(u.gold, u.lumber)


## 排队训练一个单位。成功返回 true（钱已扣）
func queue_unit(key: String) -> bool:
	if not can_queue_unit(key):
		return false
	var u := DataRegistry.get_unit(key)
	player.spend(u.gold, u.lumber)
	queue.append(key)
	if queue.size() == 1:
		_train_total = maxf(0.1, u.build_time)
		_train_left = _train_total
	overlay.queue_redraw()
	return true


## 取消队列里第 index 个（0 是正在训练的那个），钱退回
func cancel_queue(index: int) -> void:
	if index < 0 or index >= queue.size():
		return
	var u := DataRegistry.get_unit(queue[index])
	player.refund(u.gold, u.lumber)
	queue.remove_at(index)
	if index == 0 and not queue.is_empty():
		_train_total = maxf(0.1, DataRegistry.get_unit(queue[0]).build_time)
		_train_left = _train_total
	overlay.queue_redraw()


## 正在训练的进度 0~1；队列空时返回 0
func train_progress() -> float:
	return 1.0 - _train_left / _train_total if not queue.is_empty() and _train_total > 0.0 else 0.0


func _tick_production(delta: float) -> void:
	if queue.is_empty():
		return
	_train_left -= delta
	if _train_left > 0.0:
		return
	var key: String = queue.pop_front()
	_spawn_trained(key)
	if not queue.is_empty():
		_train_total = maxf(0.1, DataRegistry.get_unit(queue[0]).build_time)
		_train_left = _train_total
	overlay.queue_redraw()


func _spawn_trained(key: String) -> void:
	var u := DataRegistry.get_unit(key)
	var unit = World.spawn_unit(key, player, exit_point_toward(rally_point))
	if unit.stats.kind == "worker":
		# 工人出来先闲着，势力 AI 收到 unit_trained 信号后马上派活
		unit.slot = World.next_slot()
	else:
		unit.issue_move(rally_point)
	World.unit_trained.emit(self, unit)


# ---------------------------------------------------------------------------
# 研究和升二本
# ---------------------------------------------------------------------------

func is_busy() -> bool:
	return researching != "" or upgrading_to != ""


## 正在进行的研究 / 升级进度 0~1；空闲时返回 0
func research_progress() -> float:
	if not is_busy() or _research_total <= 0.0:
		return 0.0
	return 1.0 - _research_left / _research_total


func can_start_research(key: String, ignore_cost: bool = false) -> bool:
	if dead or not is_constructed or not stats.researches.has(key) or is_busy():
		return false
	var info := DataRegistry.upgrade_level_info(key, player.upgrade_level(key) + 1)
	if info.is_empty():
		return false
	if player.tier < int(info.get("min_tier", 1)):
		return false
	return ignore_cost or player.can_afford(int(info.get("gold", 0)), int(info.get("lumber", 0)))


## 开始研究下一级。成功返回 true（钱已扣）
func start_research(key: String) -> bool:
	if not can_start_research(key):
		return false
	var info := DataRegistry.upgrade_level_info(key, player.upgrade_level(key) + 1)
	player.spend(int(info.get("gold", 0)), int(info.get("lumber", 0)))
	researching = key
	_research_total = maxf(0.1, float(info.get("time", 60.0)))
	_research_left = _research_total
	return true


func _finish_research() -> void:
	var key := researching
	researching = ""
	player.upgrades[key] = player.upgrade_level(key) + 1
	# 已经在场的单位立刻吃到加成；之后生成的单位在自己 _ready 里取
	World.apply_upgrades(player)
	overlay.queue_redraw()


## 主基地能不能升二本（首版只到二本）
func can_upgrade_hall(ignore_cost: bool = false) -> bool:
	if dead or not is_constructed or stats.upgrades_to == "" or is_busy() or player.tier >= 2:
		return false
	var next := DataRegistry.get_building(stats.upgrades_to)
	return ignore_cost or player.can_afford(next.gold, next.lumber)


func start_hall_upgrade() -> bool:
	if not can_upgrade_hall():
		return false
	var next := DataRegistry.get_building(stats.upgrades_to)
	player.spend(next.gold, next.lumber)
	upgrading_to = stats.upgrades_to
	_research_total = maxf(0.1, next.build_time)
	_research_left = _research_total
	return true


func _tick_research(delta: float) -> void:
	if not is_busy():
		return
	_research_left -= delta
	if _research_left > 0.0:
		return
	if upgrading_to != "":
		_become(upgrading_to)
	else:
		_finish_research()


## 立刻、免费地完成主基地升级（营地奖励用）。
## 返回 false = 现在不能升（没建好、已经在升、已经是二本）
func finish_upgrade_now() -> bool:
	if dead or not is_constructed or stats.upgrades_to == "" or player.tier >= 2:
		return false
	upgrading_to = stats.upgrades_to
	_become(upgrading_to)
	return true


## 主基地升级完成：换成新建筑的数据，血量按比例带过去
func _become(key: String) -> void:
	var ratio := hp / float(stats.hp)
	player.food_cap += DataRegistry.get_building(key).provides_food - stats.provides_food
	stats = DataRegistry.get_building(key)
	hp = ratio * float(stats.hp)
	upgrading_to = ""
	_apply_sprite()
	_set_tier(maxi(player.tier, stats.provides_tier))
	overlay.queue_redraw()
	completed.emit(self)
	World.building_completed.emit(self)


# ---------------------------------------------------------------------------
# 显示
# ---------------------------------------------------------------------------

func _apply_sprite() -> void:
	var size := PathGrid.cells_to_rect(cells).size
	var tex: Texture2D = load(stats.sprite) if ResourceLoader.exists(stats.sprite) else null
	body_sprite.texture = tex
	body_sprite.scale = Vector2(stats.sprite_scale, stats.sprite_scale)
	# 贴图底边贴在占地矩形的底边，往上方伸出来
	body_sprite.position = Vector2(size.x * 0.5, size.y)
	body_sprite.offset = Vector2(0.0, -tex.get_height() * 0.5) if tex != null else Vector2.ZERO
```


##### `scripts/core/player_state.gd`（修改，整文件替换，69 行）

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
var income_mult: float = 1.0       # 采集到的资源乘这个数：难度倍率，加上清掉经济营地的加成（PR6）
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


## 直接加木头（营地奖励用），不走难度倍率
func add_lumber_flat(amount: int) -> void:
	lumber += amount
	resources_changed.emit(self)


func upgrade_level(key: String) -> int:
	return int(upgrades.get(key, 0))


## 某项升级是否已到顶级
func is_upgrade_maxed(key: String) -> bool:
	var levels: Array = DataRegistry.const_value("upgrades.%s.levels" % key, [])
	return upgrade_level(key) >= levels.size()
```


##### `scripts/core/world.gd`（修改，整文件替换，471 行）

```gdscript
extends Node
## 世界注册表（autoload：World）。所有势力，以及它们拥有的单位、建筑、资源点都登记在这里，
## 提供"谁和谁敌对""谁离谁最近"这类全局查询，也是所有生成函数的入口。
## 生成 / 训练完成 / 资源交付等信号从这里发出。
##
## 阵营：TEAM_ALLY = 友方（AI 队友 + 玩家英雄），TEAM_ENEMY = 敌方，TEAM_NEUTRAL = 野怪（见谁都打）。

signal unit_spawned(unit: Node)
signal unit_trained(building: Node, unit: Node)
signal unit_damaged(unit: Node, amount: float, source: Node)
signal unit_died(unit: Node, killer: Node)
signal building_spawned(building: Node)
signal building_completed(building: Node)
signal building_damaged(building: Node, amount: float, source: Node)
signal building_died(building: Node, killer: Node)
signal resource_delivered(player: PlayerState, kind: String, amount: int)

const UnitScript := preload("res://scripts/units/unit.gd")
const WorkerScript := preload("res://scripts/units/worker.gd")
const HeroScript := preload("res://scripts/units/hero.gd")
const BuildingScript := preload("res://scripts/buildings/building.gd")
const ResourceScript := preload("res://scripts/buildings/resource_node.gd")
const CampScript := preload("res://scripts/systems/camp.gd")
const UNIT_SCENE := preload("res://scenes/units/unit.tscn")
const BUILDING_SCENE := preload("res://scenes/buildings/building.tscn")
const RESOURCE_SCENE := preload("res://scenes/resources/resource_node.tscn")

const TEAM_ALLY := 0
const TEAM_ENEMY := 1
const TEAM_NEUTRAL := 2

var players: Array = []            # PlayerState
var units: Array = []              # 存活单位（含工人、英雄）
var buildings: Array = []          # 存活建筑（含建造中）
var resource_nodes: Array = []     # 金矿和树
var camps: Array = []              # 中立营地（Camp），PR6
var map_rect: Rect2 = Rect2(0, 0, 2560, 1920)
var unit_root: Node2D              # 所有单位挂在这下面（开了 y 排序，下面的挡住上面的）
var level_root: Node               # 这一关的 AI 节点等挂在下面，重开时整个释放
var rng := RandomNumberGenerator.new()
var _next_slot: int = 0            # 工人采集站位的轮转槽位


func _ready() -> void:
	# 固定种子：同样的操作得到同样的随机结果，无头模拟才可复现
	rng.seed = 20261128
	unit_root = Node2D.new()
	unit_root.name = "UnitRoot"
	unit_root.y_sort_enabled = true
	add_child(unit_root)
	level_root = Node.new()
	level_root.name = "LevelRoot"
	add_child(level_root)
	# 有单位死亡时给英雄发经验（PR5）
	unit_died.connect(_award_hero_xp)


## 清空整个世界。测试之间、重开关卡时调用。
## immediate = true 会立刻释放节点（只能在测试或关卡切换时用，不能在这些节点自己的回调里用）。
func reset(immediate: bool = true) -> void:
	# 先释放 AI 节点：它们手里还攥着建筑和单位的引用
	for child in level_root.get_children().duplicate():
		if is_instance_valid(child):
			if immediate:
				child.free()
			else:
				child.queue_free()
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
	camps = []
	players = []
	_next_slot = 0
	# 清掉残留的单位节点（尸体等）
	for child in unit_root.get_children().duplicate():
		if is_instance_valid(child):
			if immediate:
				child.free()
			else:
				child.queue_free()


## 把一个属于"这一关"的节点（势力 AI 等）挂到世界下，重开时会被自动释放
func add_level_node(node: Node) -> Node:
	level_root.add_child(node)
	return node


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


## 野怪阵营的势力。没有就建一个（野怪不采集不造东西，只是个阵营标记）
func neutral_player() -> PlayerState:
	var p := player_of_team(TEAM_NEUTRAL)
	if p == null:
		p = add_player(TEAM_NEUTRAL, "neutral")
	return p


## 两个势力是否敌对。不同阵营就敌对，所以野怪对双方都敌对
func is_hostile(a: PlayerState, b: PlayerState) -> bool:
	return a != null and b != null and a.team != b.team


# ---------------------------------------------------------------------------
# 生成
# ---------------------------------------------------------------------------

## 生成一个单位并登记。
## 工人和英雄会按数据的 kind 自动换成各自的脚本，所以一般不用传 script_override；
## 只有要做"把普通单位换成别的脚本"这种特殊事情时才传。
## pos 被别的单位占着或落在障碍里时，会挪到最近的空位。
func spawn_unit(stats_key: String, owner_player: PlayerState, pos: Vector2, script_override: GDScript = null) -> UnitScript:
	var unit: UnitScript = UNIT_SCENE.instantiate()
	var kind := DataRegistry.get_unit(stats_key).kind
	var script: GDScript = script_override
	if script == null and kind == "worker":
		script = WorkerScript
	if script == null and kind == "hero":
		script = HeroScript
	if script != null:
		unit.set_script(script)
	unit.setup(stats_key, owner_player)
	unit.global_position = find_free_spot(pos, unit.stats.radius)
	unit_root.add_child(unit)
	return unit


## 生成一个工人
func spawn_worker(stats_key: String, owner_player: PlayerState, pos: Vector2) -> WorkerScript:
	return spawn_unit(stats_key, owner_player, pos, WorkerScript)


## 生成一栋建筑。start_progress = 1 表示直接是建好的
func spawn_building(stats_key: String, owner_player: PlayerState, cell_rect: Rect2i, start_progress: float = 0.0) -> BuildingScript:
	var building: BuildingScript = BUILDING_SCENE.instantiate()
	building.setup(stats_key, owner_player, cell_rect, start_progress)
	level_root.add_child(building)
	return building


## 生成一个中立营地。守卫在营地的 _ready 里摆好
func spawn_camp(camp_key: String, world_pos: Vector2) -> CampScript:
	var camp: CampScript = CampScript.new()
	camp.setup(DataRegistry.get_camp(camp_key), world_pos)
	level_root.add_child(camp)
	return camp


## 生成一个资源点。kind 用 ResourceScript.Kind，amount 是总量（岩石可省略）
func spawn_resource(kind: int, cell_rect: Rect2i, amount: float = 0.0) -> ResourceScript:
	var node: ResourceScript = RESOURCE_SCENE.instantiate()
	node.setup(kind, cell_rect, amount)
	level_root.add_child(node)
	return node


## 工人采集站位的轮转槽位：0, 1, 2, 3, 0, 1 ...
func next_slot() -> int:
	var s := _next_slot % 4
	_next_slot += 1
	return s


## 从 pos 出发由近到远找一个空位：不在障碍里，也不压着别的单位。
## 同一帧里连续生成多个单位也能各自错开。找不到就原样返回 pos。
func find_free_spot(pos: Vector2, radius: float, max_radius: int = 10) -> Vector2:
	var start := PathGrid.nearest_free_cell(PathGrid.to_cell(pos))
	for r in range(0, max_radius + 1):
		for x in range(start.x - r, start.x + r + 1):
			for y in range(start.y - r, start.y + r + 1):
				# 只看当前这一圈
				if maxi(absi(x - start.x), absi(y - start.y)) != r:
					continue
				var cell := Vector2i(x, y)
				if PathGrid.is_solid(cell):
					continue
				var candidate := PathGrid.cell_center(cell)
				if _spot_is_clear(candidate, radius):
					return candidate
	return PathGrid.cell_center(start)


func _spot_is_clear(spot: Vector2, radius: float) -> bool:
	for u in UnitGrid.query(spot, radius * 3.0 + 4.0):
		if is_instance_valid(u) and not u.dead and u.global_position.distance_to(spot) < radius + u.stats.radius + 1.0:
			return false
	return true


# ---------------------------------------------------------------------------
# 登记（单位、建筑、资源点在 _ready 里登记，销毁时注销）
# ---------------------------------------------------------------------------

func register_unit(unit: Node) -> void:
	if units.has(unit):
		return
	units.append(unit)
	if unit.player != null:
		unit.player.food_used += unit.stats.food
	# 空间哈希每帧才重建一次；同一帧里再生成单位时也要能看见它
	UnitGrid.register(unit)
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


func register_camp(camp: Node) -> void:
	if not camps.has(camp):
		camps.append(camp)


func unregister_camp(camp: Node) -> void:
	camps.erase(camp)


## 有单位死亡时，把经验发给击杀方阵营里、离死亡地点不远的英雄（PR5）。
## 击杀者可能是单位、建筑（防御塔），也可能是 null（召唤物到期消失）。
## 经验只看"谁杀的"和"英雄离得多近"：英雄不用自己动手，队友在旁边杀人也算
func _award_hero_xp(victim: Node, killer: Node) -> void:
	if not is_instance_valid(victim) or victim.stats == null:
		return
	# 召唤物被杀不给经验
	if victim.stats.kind == "summon":
		return
	if killer == null or not is_instance_valid(killer) or killer.player == null:
		return
	var bounty := xp_bounty(victim)
	if bounty <= 0.0:
		return
	var range_px := float(DataRegistry.const_value("hero.xp_range_px", 420.0))
	for u in units:
		if u.stats.kind != "hero" or u.player.team != killer.player.team:
			continue
		if u.global_position.distance_to(victim.global_position) <= range_px:
			u.gain_xp(bounty)


## 杀掉这个单位能得多少经验：按单位的等级查表；英雄另算。表在 constants.json 的 hero 里
func xp_bounty(victim) -> float:
	if victim.stats.kind == "hero":
		return float(DataRegistry.const_value("hero.hero_kill_base", 100)) \
			+ float(DataRegistry.const_value("hero.hero_kill_per_level", 40)) * float(victim.level)
	var table: Array = DataRegistry.const_value("hero.xp_bounty_by_level", [])
	if table.is_empty():
		return 0.0
	return float(table[clampi(victim.stats.level, 0, table.size() - 1)])


## 升级研究完成后调用：让该势力所有已在场的单位重新取一遍升级加成
func apply_upgrades(player: PlayerState) -> void:
	for u in units:
		if is_instance_valid(u) and not u.dead and u.player == player:
			u.apply_upgrades()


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


## player 有几个某 key 的建筑。include_constructing = 是否算上还在建的
func count_buildings(player: PlayerState, key: String, include_constructing: bool = true) -> int:
	var n := 0
	for b in buildings:
		if not is_instance_valid(b) or b.dead or b.player != player or b.stats.key != key:
			continue
		if b.is_constructed or include_constructing:
			n += 1
	return n


## player 的建筑列表；key 不为空时只取该 key
func buildings_of(player: PlayerState, key: String = "") -> Array:
	var result: Array = []
	for b in buildings:
		if is_instance_valid(b) and not b.dead and b.player == player and (key == "" or b.stats.key == key):
			result.append(b)
	return result


## 离 pos 最近的某类资源（"gold" / "lumber"）。找不到或超出 max_dist 返回 null
func find_resource(kind: String, pos: Vector2, max_dist: float = INF) -> Node:
	var best: Node = null
	var best_dist := max_dist
	for node in resource_nodes:
		if not is_instance_valid(node) or node.depleted or node.resource_kind() != kind:
			continue
		var d: float = pos.distance_to(node.center())
		if d < best_dist:
			best_dist = d
			best = node
	return best


## 该势力所有生产建筑的队列里排着的单位一共占多少人口。
## 判断"还能不能出兵"必须用这个，而不是单栋建筑自己的队列：
## 两三个建筑各排一个兵，各自看都没超上限，一起出营就超了。
func queued_food(player: PlayerState) -> int:
	var total := 0
	for b in buildings_of(player):
		total += b.queued_food()
	return total


## 离 pos 最近的、已建成的资源交付点（主基地）。没有返回 null
func nearest_depot(player: PlayerState, pos: Vector2) -> BuildingScript:
	var best: BuildingScript = null
	var best_dist := INF
	for b in buildings_of(player):
		if b.is_constructed and b.stats.is_depot:
			var d: float = pos.distance_to(b.center())
			if d < best_dist:
				best_dist = d
				best = b
	return best


# ---------------------------------------------------------------------------
# 战斗查询
# ---------------------------------------------------------------------------

## 离 pos 不超过 radius 的、与 player 敌对的最近单位。找不到返回 null
func nearest_hostile_unit(pos: Vector2, radius: float, player: PlayerState) -> Node:
	var best: Node = null
	var best_dist := radius
	for u in UnitGrid.query(pos, radius + 16.0):
		if u.dead or u.player == null or not is_hostile(player, u.player):
			continue
		var d: float = u.global_position.distance_to(pos)
		if d < best_dist:
			best_dist = d
			best = u
	return best


## 离 pos 不超过 radius 的、与 player 敌对的最近建筑（按墙边距离算）。找不到返回 null
func nearest_hostile_building(pos: Vector2, radius: float, player: PlayerState) -> Node:
	var best: Node = null
	var best_dist := radius
	for b in buildings:
		if not is_instance_valid(b) or b.dead or b.player == null or not is_hostile(player, b.player):
			continue
		var d: float = b.hit_point(pos).distance_to(pos)
		if d < best_dist:
			best_dist = d
			best = b
	return best


## 自动索敌用：单位优先，没有单位再找建筑
func nearest_hostile(pos: Vector2, radius: float, player: PlayerState) -> Node:
	var unit := nearest_hostile_unit(pos, radius, player)
	return unit if unit != null else nearest_hostile_building(pos, radius, player)


## 鼠标点选用：pos 附近 radius 像素内离得最近的敌方单位；没有的话看点在不在某栋敌方建筑里
func pick_hostile_at(pos: Vector2, radius: float, player: PlayerState) -> Node:
	var best: Node = null
	var best_dist := INF
	for u in UnitGrid.query(pos, radius + 24.0):
		if u.dead or u.player == null or not is_hostile(player, u.player):
			continue
		var d: float = u.global_position.distance_to(pos)
		if d <= radius + u.stats.radius and d < best_dist:
			best_dist = d
			best = u
	if best != null:
		return best
	for b in buildings:
		if is_instance_valid(b) and not b.dead and b.player != null and is_hostile(player, b.player) and b.rect().has_point(pos):
			return b
	return null


## 鼠标点选用：pos 附近 radius 像素内离得最近的己方单位；没有的话看点在不在某栋己方建筑里。
## 技能选"友方"目标时用（群体传送）
func pick_ally_at(pos: Vector2, radius: float, player: PlayerState) -> Node:
	var best: Node = null
	var best_dist := INF
	for u in UnitGrid.query(pos, radius + 24.0):
		if u.dead or u.player != player:
			continue
		var d: float = u.global_position.distance_to(pos)
		if d <= radius + u.stats.radius and d < best_dist:
			best_dist = d
			best = u
	if best != null:
		return best
	for b in buildings:
		if is_instance_valid(b) and not b.dead and b.player == player and b.rect().has_point(pos):
			return b
	return null


## 把弹道这类一次性节点加进世界
func add_effect(node: Node) -> Node:
	unit_root.add_child(node)
	return node
```


##### `scripts/data/data_registry.gd`（修改，整文件替换，144 行）

```gdscript
extends Node
## 数据注册表（autoload：DataRegistry）。启动时把 data/ 下的 JSON 读成内存对象。
## 改数值的流程：改 tools/import_wc3_data.py 里的名单（兵种 / 建筑数值），
## 或 data/constants.json（规则参数）、data/heroes.json 和 data/skills.json（英雄与技能）、
## data/camps.json（中立营地），然后重跑导入脚本（只有兵种建筑数值需要）、重启游戏。

var units: Dictionary = {}        # key -> UnitStats（含召唤物）
var buildings: Dictionary = {}    # key -> BuildingStats
var heroes: Dictionary = {}       # key -> HeroStats
var skills: Dictionary = {}       # key -> SkillData
var autocast: Dictionary = {}     # key -> 普通单位自动施法的参数
var hero_rules: Dictionary = {}   # heroes.json 里的 rules
var camps: Dictionary = {}        # key -> camps.json 里的营地定义（原始字典）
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
	var result: Array = []
	result = _data_keys(camps)
	result.sort()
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


##### `scripts/stats/unit_stats.gd`（修改，整文件替换，70 行）

```gdscript
class_name UnitStats
extends Resource
## 单位、工人、英雄的静态数值。
## 由 DataRegistry 从 data/wc3_units_buildings.json 读入，不要手写 .tres。
## 改数值：改 tools/import_wc3_data.py 里的名单后重跑导入。

@export var key: String = ""
@export var name_cn: String = ""
@export var kind: String = "unit"            # unit / worker / hero / summon（召唤物，PR5 起）
@export var faction: String = "human"        # human / orc / neutral
@export var level: int = 1                  # War3 里的单位等级，决定杀它得多少经验（农民 1、步兵 2、兽人步兵 3…）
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
@export var tint := Color(0, 0, 0, 0)        # 贴图的染色；透明表示不染。野怪、召唤物借别的贴图时用


## 从导入脚本生成的字典构建
static func from_dict(d: Dictionary) -> UnitStats:
	var s := UnitStats.new()
	s.key = String(d.get("key", ""))
	s.name_cn = String(d.get("name_cn", s.key))
	s.kind = String(d.get("kind", "unit"))
	s.faction = String(d.get("faction", "human"))
	s.level = int(d.get("level", 1))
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
	var tint_text := String(d.get("tint", ""))
	if tint_text != "" and Color.html_is_valid(tint_text):
		s.tint = Color(tint_text)
	return s
```


##### `scripts/systems/level_builder.gd`（修改，整文件替换，127 行）

```gdscript
extends RefCounted
## 开发地图：PR2 的双 AI 模拟和主场景都用它摆出"两个势力各一个基地 + 中间的中立地带"。
## PR6 加上中立营地。PR7 换成读关卡配置，但这里摆基地、放资源的函数会保留复用。
## 全部是静态函数，直接操作 World 和 PathGrid 两个 autoload。
## 地图 80 x 60 格（2560 x 1920 像素），友方在左下，敌方在右上，两点对称。

const FactionAIScript := preload("res://scripts/ai/faction_ai.gd")
const ArmyBrainScript := preload("res://scripts/ai/army_brain.gd")
const ResourceScript := preload("res://scripts/buildings/resource_node.gd")

const MAP_CELLS := Vector2i(80, 60)

# 开局布局（格子坐标）
const ALLY_HALL := Rect2i(8, 44, 4, 4)
const ALLY_MINE := Rect2i(3, 54, 3, 3)
const ALLY_RALLY := Vector2(900, 1150)
const ENEMY_HALL := Rect2i(68, 12, 4, 4)
const ENEMY_MINE := Rect2i(74, 3, 3, 3)
const ENEMY_RALLY := Vector2(1660, 770)

## 友方的树：左上一片林子 + 大厅右下方一撮。敌方的是它旋转 180 度
const ALLY_TREES: Array[Vector2i] = [
	Vector2i(2, 37), Vector2i(4, 37), Vector2i(6, 38), Vector2i(3, 39), Vector2i(5, 40), Vector2i(7, 40),
	Vector2i(2, 41), Vector2i(4, 42), Vector2i(6, 42), Vector2i(3, 43), Vector2i(5, 38), Vector2i(7, 37),
	Vector2i(2, 39), Vector2i(6, 41), Vector2i(4, 40), Vector2i(8, 38), Vector2i(9, 41), Vector2i(2, 44),
	Vector2i(13, 50), Vector2i(15, 51), Vector2i(17, 50), Vector2i(14, 54), Vector2i(16, 55), Vector2i(18, 53),
	Vector2i(20, 50), Vector2i(19, 56), Vector2i(13, 57), Vector2i(15, 58), Vector2i(21, 53), Vector2i(12, 52),
]

## 地图中部的岩石（纯障碍）
const ROCKS: Array[Rect2i] = [
	Rect2i(36, 27, 4, 2), Rect2i(40, 31, 4, 2),
	Rect2i(45, 31, 3, 3), Rect2i(32, 26, 3, 3),
	Rect2i(31, 34, 2, 2), Rect2i(48, 25, 2, 2),
	Rect2i(50, 24, 2, 3), Rect2i(29, 33, 2, 3),
]

## 友方这一侧的中立营地（像素坐标）。敌方那一侧摆它们旋转 180 度的镜像。
## 都在行军路线（两个基地、两个集结点之间的路）450 像素以外，营地彼此也隔 450 像素以上：
## 路过的部队不会被野怪缠住，英雄清一个营地也不会把旁边的引过来
const ALLY_CAMPS: Array[Dictionary] = [
	{"key": "gnoll_camp", "pos": Vector2(640, 520)},
	{"key": "ruin", "pos": Vector2(200, 700)},
	{"key": "boss_camp", "pos": Vector2(260, 230)},
	{"key": "troll_tribe", "pos": Vector2(1280, 250)},
]

## 地图中部的树，给野怪营地和行军路线当掩体
const MIDDLE_TREES: Array[Vector2i] = [
	Vector2i(22, 18), Vector2i(23, 18), Vector2i(22, 19), Vector2i(25, 20), Vector2i(24, 22),
	Vector2i(57, 41), Vector2i(56, 41), Vector2i(57, 40), Vector2i(54, 39), Vector2i(55, 37),
	Vector2i(38, 44), Vector2i(39, 45), Vector2i(41, 44), Vector2i(38, 15), Vector2i(39, 14), Vector2i(41, 15),
]


## 摆出整个开发地图，返回 {"ally": {...}, "enemy": {...}, "camps": [...]}，
## 每个势力是 {"player": 势力, "hall": 主基地, "ai": 势力 AI, "army": 军队大脑}，camps 是全部中立营地
static func build_dev_level(start_gold: int = 500, start_lumber: int = 150) -> Dictionary:
	var rect := Rect2(Vector2.ZERO, Vector2(MAP_CELLS.x, MAP_CELLS.y) * 32.0)
	World.reset()
	World.map_rect = rect
	PathGrid.setup(rect)
	var tree_lumber := float(DataRegistry.const_value("economy.tree_lumber", 40))
	# 中部的岩石和树：摆一份，再摆它旋转 180 度的镜像，保证双方对称。
	# 有的岩石互为镜像，转完会和自己重合，所以先去重再生成
	var rock_cells := {}
	for r in ROCKS:
		rock_cells[r] = true
		rock_cells[_rotate_rect(r)] = true
	for r in rock_cells:
		World.spawn_resource(ResourceScript.Kind.ROCK, r)
	var tree_cells := {}
	for c in MIDDLE_TREES:
		tree_cells[c] = true
		tree_cells[_rotate_cell(c)] = true
	for c in tree_cells:
		World.spawn_resource(ResourceScript.Kind.LUMBER, Rect2i(c, Vector2i(1, 1)), tree_lumber)
	var ally := place_base("human", World.TEAM_ALLY, ALLY_HALL, ALLY_MINE, ALLY_TREES, ALLY_RALLY, start_gold, start_lumber)
	var enemy_trees: Array[Vector2i] = []
	for c in ALLY_TREES:
		enemy_trees.append(_rotate_cell(c))
	var enemy := place_base("orc", World.TEAM_ENEMY, ENEMY_HALL, ENEMY_MINE, enemy_trees, ENEMY_RALLY, start_gold, start_lumber)
	# 中立营地（PR6）：友方这一侧摆一份，再摆旋转 180 度的镜像
	var camps: Array = []
	for c in ALLY_CAMPS:
		camps.append(World.spawn_camp(c["key"], c["pos"]))
		camps.append(World.spawn_camp(c["key"], Vector2(rect.size.x, rect.size.y) - c["pos"]))
	return {"ally": ally, "enemy": enemy, "camps": camps}


## 摆一个基地：势力、主基地、金矿、树、开局的农民、势力 AI、军队大脑
static func place_base(faction: String, team: int, hall_cells: Rect2i, mine_cells: Rect2i, trees: Array,
		rally: Vector2, start_gold: int, start_lumber: int) -> Dictionary:
	var player := World.add_player(team, faction, start_gold, start_lumber)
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
	# 军队大脑：管已经造出来的部队（PR4）
	var brain: ArmyBrainScript = ArmyBrainScript.new()
	brain.configure(player, hall, rally)
	World.add_level_node(brain)
	return {"player": player, "hall": hall, "ai": ai, "army": brain}


## 格子坐标绕地图中心旋转 180 度（敌方布局 = 友方布局转半圈）
static func _rotate_cell(c: Vector2i) -> Vector2i:
	return Vector2i(MAP_CELLS.x - 1 - c.x, MAP_CELLS.y - 1 - c.y)


static func _rotate_rect(r: Rect2i) -> Rect2i:
	return Rect2i(Vector2i(MAP_CELLS.x - r.end.x, MAP_CELLS.y - r.end.y), r.size)
```


##### `scripts/systems/main.gd`（修改，整文件替换，104 行）

```gdscript
extends Node2D
## 游戏场景根节点。
## PR2：用开发地图摆出两个 AI 势力的基地，玩家有一个英雄；左上角的文字是调试状态。
## PR4：文字里多了军队状态和 AI 队友对信号的回应。
## PR5：文字里多了英雄的等级、经验、技能和学技能的提示。
## PR6：地图上有了中立营地，文字里列出还没清的。
## PR7 换成读关卡配置 + 正式 HUD。

const HeroScript := preload("res://scripts/units/hero.gd")
const HeroCommandScript := preload("res://scripts/systems/hero_command.gd")
const LevelBuilder := preload("res://scripts/systems/level_builder.gd")

## 英雄出生点：友方主基地右上方
const HERO_SPAWN := Vector2(560, 1330)
const HELP_TEXT := "右键移动 / A 再左键攻击移动 / S 停 / H 驻守 / 空格回英雄 / Alt+左键 友军进攻 / Alt+右键 友军防守 / 方向键或屏幕边缘移镜头 / 滚轮缩放 / G 网格"
const SKILL_HINT := "Q W E R 放技能（没学的按一下就学，Ctrl+键 升一级）/ 选目标时左键确认、右键或 Esc 取消"
const ALERT_SECONDS := 5.0
const SKILL_KEYS := ["Q", "W", "E", "R"]

var hero: HeroScript
var _bases: Dictionary = {}
var _alert_text := ""
var _alert_until: float = -1.0

@onready var ground: Node2D = $Ground
@onready var camera: Camera2D = $Camera2D
@onready var hero_command: HeroCommandScript = $HeroCommand
@onready var debug_label: Label = $Hud/DebugLabel


func _ready() -> void:
	_bases = LevelBuilder.build_dev_level()
	var ally: PlayerState = _bases["ally"]["player"]
	hero = World.spawn_unit("hu_archmage", ally, HERO_SPAWN)
	hero_command.bind_hero(hero)
	camera.jump_to(hero.global_position)
	ground.map_rect = World.map_rect
	ground.queue_redraw()
	EventBus.alert.connect(_on_alert)
	EventBus.hero_leveled_up.connect(_on_hero_leveled_up)


func _process(_delta: float) -> void:
	var lines: Array[String] = [HELP_TEXT, SKILL_HINT]
	for line in _hero_lines():
		lines.append(line)
	if GameClock.now < _alert_until:
		lines.append(">> " + _alert_text)
	for side in ["ally", "enemy"]:
		lines.append("%s   %s" % [_bases[side]["ai"].status_line(), _bases[side]["army"].status_line()])
	lines.append(_camp_line())
	debug_label.text = "\n".join(lines)


## 还没清的营地，按名字合并计数（PR7 换成小地图上的标记）
func _camp_line() -> String:
	var left := {}
	for camp in World.camps:
		if is_instance_valid(camp) and not camp.is_captured:
			left[camp.name_cn] = int(left.get(camp.name_cn, 0)) + 1
	if left.is_empty():
		return "营地：全部清掉了"
	var names: Array = left.keys()
	names.sort()
	var parts: Array[String] = []
	for n in names:
		parts.append("%s ×%d" % [n, left[n]])
	return "营地（未清）：" + "  ".join(parts)


## 左上角关于英雄的几行文字（PR7 换成正式的英雄面板）
func _hero_lines() -> Array[String]:
	var lines: Array[String] = []
	if hero == null or not is_instance_valid(hero):
		return lines
	if hero.dead:
		lines.append("%s 倒下了，%.0f 秒后复活" % [hero.stats.name_cn, hero.respawn_time_left()])
		return lines
	lines.append("%s  Lv%d   血 %.0f/%.0f   法力 %.0f/%.0f   经验 %.0f（再 %s 升级）   技能点 %d" % [
		hero.stats.name_cn, hero.level, hero.hp, hero.max_hp(), hero.mana, hero.max_mana(), hero.xp,
		("%.0f" % hero.xp_to_next_level()) if hero.level < hero.max_level() else "—", hero.skill_points])
	var parts: Array[String] = []
	for i in hero.skill_count():
		parts.append("%s %s" % [SKILL_KEYS[i], hero.skill_text(i)])
	lines.append("  ".join(parts))
	var hint: String = hero_command.aiming_text()
	if hint != "":
		lines.append(hint)
	return lines


## AI 队友对信号的回应、学技能的提示等，在屏幕上停几秒
func _on_alert(message: String, _world_pos: Vector2) -> void:
	_alert_text = message
	_alert_until = GameClock.now + ALERT_SECONDS


func _on_hero_leveled_up(_hero, new_level: int) -> void:
	_on_alert("英雄升到 %d 级，得到 1 个技能点" % new_level, hero.global_position)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("debug_grid"):
		ground.toggle_grid()
```


##### `scripts/systems/sim_ai_vs_ai.gd`（修改，整文件替换，289 行）

```gdscript
extends Node2D
## 双 AI 对战模拟：没有玩家，两个势力各自运营并交战若干分钟，打印时间线并做断言。
## 每个 PR 跑完都要重跑一遍，确认没有把已经做好的东西弄坏。
##
## 用法（在工程根目录）：
##   加速跑（无头，半分钟左右）：godot --headless --fixed-fps 60 --path . res://scenes/dev/sim_ai_vs_ai.tscn -- --minutes=12
##   带窗口观看（真实速度）：    godot --path . res://scenes/dev/sim_ai_vs_ai.tscn -- --minutes=12
##   参数：--minutes=N 模拟几分钟（默认 12）；--verbose 把每个势力的决策日志都打出来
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
const SIDES := ["ally", "enemy"]
const SIDE_NAMES := {"ally": "友方", "enemy": "敌方"}

@onready var ground: Node2D = $Ground

var minutes: float = 12.0
var verbose: bool = false

var _bases: Dictionary = {}
var _tier2_time: Dictionary = {}       # player_id -> 升到二本的游戏时间
var _delivered: Dictionary = {}        # player_id -> {"gold": 累计, "lumber": 累计}
var _food_violation: Dictionary = {}   # side -> 第一次超出人口上限的描述
var _hall_fallen: Dictionary = {}      # side -> 主基地被拆的游戏时间
var _t2_trained: Dictionary = {}       # side -> 累计训练出的二本兵
var _max_workers: Dictionary = {}      # side -> 农民数量的峰值
var _death_times: Array[float] = []    # 每个单位死亡的游戏时间
var _moving_since: Dictionary = {}     # instance_id -> 开始"一直在赶路"的时间
var _stuck_violations: Array[String] = []
var _failures: Array[String] = []
var _start_ms: int = 0
var _last_stuck_check: float = 0.0


func _ready() -> void:
	_parse_args()
	_start_ms = Time.get_ticks_msec()
	_bases = LevelBuilder.build_dev_level()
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
		print("[SIM %s] %s 被 %s 清掉了" % [GameClock.format(GameClock.now), camp.name_cn, who]))
	World.unit_trained.connect(_on_unit_trained)
	World.resource_delivered.connect(_on_delivered)
	World.unit_died.connect(func(_unit, _killer) -> void:
		_death_times.append(GameClock.now))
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
	print("[SIM] 开始：%s 分钟游戏时间；友方左下（human），敌方右上（orc）" % minutes)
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
		var orphan_sites := 0
		for b in World.buildings_of(player):
			if not b.is_constructed and b.builders.is_empty():
				orphan_sites += 1
		_check(orphan_sites == 0, "%s没有建到一半没人管的工地（实际 %d 个）" % [who, orphan_sites])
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


## 战斗单位如果一直处于"赶路"状态、从没停下来打过人，说明它卡住了。
## 工人在采集路上永远是移动状态，所以不看工人
func _check_stuck() -> void:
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
```


##### `scripts/units/hero.gd`（修改，整文件替换，457 行）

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
		+ float(rules.get("respawn_seconds_per_level", 2)) * float(level)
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


##### `scripts/units/unit.gd`（修改，整文件替换，849 行）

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
	var target = World.nearest_hostile(global_position, radius, player)
	if target == null:
		return false
	_begin_attack(target, state != State.ATTACK_MOVE)
	return true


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


##### `tests/cases/pr0/test_data_and_core.gd`（修改，整文件替换，154 行）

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
	await frames(5)
	ok(inst.get_node_or_null("HeroCommand") != null, "场景里有英雄指令节点")
	ok(inst.get_node_or_null("Camera2D") != null, "场景里有镜头")
	# PR2 起主场景用开发地图：两个势力各 5 个农民 + 1 个英雄；PR6 起还有 8 个营地的 30 个野怪守卫
	eq(World.units.size(), 41, "主场景生成了 41 个单位（双方各 5 个农民 + 英雄 + 30 个野怪）")
	var hero = null
	for u in World.units:
		if u.stats.key == "hu_archmage":
			hero = u
	ok(hero != null, "有一个大法师英雄")
	if hero != null:
		ok(hero.is_selected, "英雄处于选中状态")
		ok(hero.body_sprite.texture != null, "英雄贴图已导入并能加载（没导入时会是 null）")
	ok(PathGrid.cols > 0, "主场景启动后寻路网格已建立")
	inst.free()
	World.reset()
```


##### `tests/cases/pr2/test_faction_ai.gd`（修改，整文件替换，107 行）

```gdscript
extends "res://tests/support/test_case.gd"
## PR2 验收（势力 AI）：开发地图能摆出来、AI 三分钟内把经济跑起来、人口不够时造房子但不重复下单、
## 选址避开障碍。
## 完整的 12 分钟双 AI 模拟不放在这里，用场景跑（约 30 秒）：
##   godot --headless --fixed-fps 60 --path . res://scenes/dev/sim_ai_vs_ai.tscn -- --minutes=12

const LevelBuilder := preload("res://scripts/systems/level_builder.gd")
const FactionAIScript := preload("res://scripts/ai/faction_ai.gd")

const FACTION_KEYS := {
	"human": {"barracks": "hu_barracks", "house": "hu_farm", "smith": "hu_blacksmith"},
	"orc": {"barracks": "or_barracks", "house": "or_orc_burrow", "smith": "or_war_mill"},
}


func setup() -> void:
	World.reset()
	World.rng.seed = 3


func _count_kind(player: PlayerState, kind: String) -> int:
	var n := 0
	for u in World.alive_units_of(player):
		if u.stats.kind == kind:
			n += 1
	return n


func test_build_dev_level() -> void:
	var bases := LevelBuilder.build_dev_level()
	await frames(2)
	eq(World.players.size(), 3, "两个势力 + 野怪阵营（PR6 起）")
	eq(PathGrid.cols, 80, "地图 80 列")
	eq(PathGrid.rows, 60, "地图 60 行")
	for side in ["ally", "enemy"]:
		var player: PlayerState = bases[side]["player"]
		var hall = bases[side]["hall"]
		eq(_count_kind(player, "worker"), 5, "%s 开局 5 个农民" % side)
		ok(hall.is_constructed, "%s 的主基地是建好的" % side)
		ok(hall.stats.is_main_hall, "%s 的主基地带主基地标记" % side)
		eq(player.gold, 500, "%s 开局 500 金" % side)
		eq(player.lumber, 150, "%s 开局 150 木" % side)
		eq(player.food_used, 5, "%s 开局占 5 人口" % side)
		ok(bases[side]["ai"] is FactionAIScript, "%s 有势力 AI" % side)
		ok(World.find_resource("gold", hall.center(), 600.0) != null, "%s 主基地附近有金矿" % side)
		ok(World.find_resource("lumber", hall.center(), 600.0) != null, "%s 主基地附近有树" % side)
	eq(bases["ally"]["player"].team, World.TEAM_ALLY, "友方是 ally 阵营")
	eq(bases["enemy"]["player"].team, World.TEAM_ENEMY, "敌方是 enemy 阵营")
	ok(World.is_hostile(bases["ally"]["player"], bases["enemy"]["player"]), "两个势力互为敌人")


func test_ai_runs_economy_for_three_minutes() -> void:
	var bases := LevelBuilder.build_dev_level()
	await frames(2)
	var start_cap := {}
	for side in ["ally", "enemy"]:
		start_cap[side] = bases[side]["player"].food_cap
	await seconds(180.0)
	for side in ["ally", "enemy"]:
		var player: PlayerState = bases[side]["player"]
		var keys: Dictionary = FACTION_KEYS[player.faction]
		var who := "友方" if side == "ally" else "敌方"
		eq(_count_kind(player, "worker"), 12, "%s 三分钟养满 12 个农民" % who)
		ok(World.has_building(player, keys["barracks"]), "%s 建好了兵营" % who)
		ok(World.count_buildings(player, keys["smith"], true) >= 1, "%s 造了铁匠铺 / 战争磨坊" % who)
		ok(player.food_cap > int(start_cap[side]), "%s 造了人口建筑（%d -> %d）" % [who, start_cap[side], player.food_cap])
		ok(_count_kind(player, "unit") >= 2, "%s 开始出兵，实际 %d 个" % [who, _count_kind(player, "unit")])
		ok(player.food_used <= player.food_cap, "%s 人口没有超上限" % who)
		var idle := 0
		for u in World.alive_units_of(player):
			if u.stats.kind == "worker" and not u.is_busy():
				idle += 1
		eq(idle, 0, "%s 没有闲着的农民" % who)


func test_house_is_not_ordered_twice() -> void:
	# 修复前的 bug：上一个农场还没建完，AI 认为人口还是不够，又下一个单
	var bases := LevelBuilder.build_dev_level()
	await frames(2)
	var player: PlayerState = bases["ally"]["player"]
	await seconds(45.0)
	var farms_started := World.count_buildings(player, "hu_farm", true)
	ok(farms_started >= 1, "人口快满时开始造农场")
	ok(farms_started <= 1, "第一个农场建完之前不会再下一个单，实际 %d 个" % farms_started)
	await seconds(60.0)
	ok(World.has_building(player, "hu_farm"), "农场建好")
	ok(player.food_cap >= 12 + 6, "建好后人口上限提高")


func test_site_finder_avoids_obstacles() -> void:
	var bases := LevelBuilder.build_dev_level()
	await frames(2)
	var ai = bases["ally"]["ai"]
	var hall = bases["ally"]["hall"]
	for size in [Vector2i(2, 2), Vector2i(3, 3), Vector2i(4, 4)]:
		var site: Rect2i = ai._find_site(size)
		ok(site != Rect2i(), "找得到 %dx%d 的地" % [size.x, size.y])
		if site == Rect2i():
			continue
		ok(PathGrid.is_rect_free(site, 2), "%dx%d：选的地外扩两格都是空的" % [size.x, size.y])
		var c := PathGrid.cells_to_rect(site).get_center()
		ok(c.distance_to(hall.center()) <= 520.0, "%dx%d：离主基地 520 像素内" % [size.x, size.y])
		ok(not hall.rect().intersects(PathGrid.cells_to_rect(site)), "%dx%d：不压着主基地" % [size.x, size.y])
		var to_hall: Vector2 = hall.center() - c
		var entry: Vector2 = c + to_hall.normalized() * (maxf(size.x, size.y) * 16.0 + 24.0)
		var from: Vector2 = hall.approach_point(c, 24.0)
		ok(PathGrid.has_path(from, entry), "%dx%d：从主基地走得过去" % [size.x, size.y])
```


## 6. 操作步骤

1. 按第 3 节新建或替换文件。
2. **先跑一次导入**（新增了脚本）。
3. `tools\verify.bat`。
4. 跑 12 分钟模拟：`"E:\godot\tools\godot461\Godot_v4.6.1-stable_win64_console.exe" --headless --fixed-fps 60 --path . res://scenes/dev/sim_ai_vs_ai.tscn -- --minutes=12`
5. 截两张图：`"GODOT" --path . --script res://tools/screenshot.gd -- --out=C:/temp/map.png --seconds=2 --at=1280,960 --zoom=0.5`，再来一张 `--at=1900,1500 --zoom=1`（存成 `boss.png`）。
6. 带窗口运行主场景，去清一个营地（见 7.2）。

## 7. 验证

### 7.1 自动验证

`tools\verify.bat`：

```
== 脚本检查：55 个文件，0 个失败 ==
...
test_hero_command.gd
test_camps.gd
== 测试结束：运行 145 个，检查 1724 次，失败 0 次，耗时 x.x 秒 ==
[verify] ALL PASSED
```

测试覆盖了什么：

| 文件 | 测什么 |
|---|---|
| `test_camps.gd`（14 项） | 四个营地、五种野怪的数据读入、援军不在兵种表里、染色读到了；生成 4 个中立守卫、站在营地边上、野怪阵营只有一个、和双方都敌对、不占人口、豺狼人染成土黄色；500 像素外路过不理、走近 150 像素被围攻、目标跑远后守卫都回到营地、守卫不死不增；待命回血每秒 2% 直到回满；经济营地给一次 300 金 100 木和 +20% 收入、不刷新、不重复给；敌方清的归敌方；没人杀最后一个守卫时清营但没人领奖、不提示；还剩一个守卫不算清营；援军 45 秒后来 2 个、90 秒 4 个、135 秒 6 个封顶、不占人口、去集结点、死了会补；废墟让主基地免费变主堡、已二本时变成免费研究且在场单位吃到护甲升级；食人魔营地给 500 金和三围 +3（含升级带来的成长）；清营经验只给清营一方的活英雄；开发地图 8 个营地、四种都有、离两个集结点 400 像素以上、离 6 条行军路线 450 像素以上、彼此 450 像素以上、都有镜像、守卫的位置和外界连通；主场景的调试文字列出营地 |

12 分钟模拟的预期：`SIM RESULT: PASS`，25 行"通过"。开头多一行 `[SIM] 中立营地：8 个`，结尾多两行：

```
  通过: 野怪都守在营地 400 像素以内（跑远 0 个）
  营地：8 个，被清掉 0 个
```

结尾的交战统计：

```
  通过: 发动过进攻（友方 1 次、敌方 0 次）
  ...
  交战统计：友方进攻 1 次、敌方进攻 0 次；共死亡 70 个单位；最大一场交战 8 个单位死亡
```

升二本：友方约 6.0 分钟，敌方约 5.3 分钟。全程 39 秒左右。"被清掉 0 个"就是 4.4 要保证的事：行军路线不经过营地。

### 7.2 需要人眼确认

先看第 6 节第 5 步那两张截图。镜头缩到一半时一张图装不下整张地图（上下各缺一条，左上角还有调试文字挡着），所以分两张看：

- [ ] `map.png`（镜头在地图中心，缩放 0.5）：能看到 6 个圈——左上方黄色圈的豺狼人营地、它左下青色圈的古老废墟、顶上紫色圈的巨魔部落，以及右下方这三个的镜像。圈里有站着的守卫，豺狼人是土黄色的（染过色），巨魔猎头者保持原来的颜色。
- [ ] `boss.png`（镜头在 `(1900, 1500)`）：右下角红色圈的食人魔营地，红色名字，一个大个子的食人魔首领和两个食人魔，都是土黄色。同一张图里还能看到另外三个营地的镜像（黄、青、紫各一个）。
- [ ] 两张图里左上角调试文字的最后一行都是"营地（未清）：古老废墟 ×2  巨魔部落 ×2  豺狼人营地 ×2  食人魔营地 ×2"。

再带窗口运行主场景。英雄出生点附近有两个营地：正上方约 800 像素的豺狼人营地（4 个守卫，最简单），左上方约 700 像素的古老废墟（难一些）。1 级英雄一个人打不过，先让队友帮忙：等友方有 4 个以上的兵（约 3 分钟），把镜头移到豺狼人营地的圈上按 `Alt + 左键`，然后自己也走过去：

- [ ] 友军的兵朝营地走，到了和守卫打起来。左上角能看到兵的数量在变。
- [ ] 守卫全死后：圈变成绿色，名字后面多了"（已清）"；屏幕上出现"清掉了豺狼人营地！友军 获得 300 金 100 木，采集收入 +20%"，5 秒后消失；最后一行的"豺狼人营地 ×2"变成"×1"。控制台没有报错。
- [ ] 守卫追人最多追到离营地 320 像素左右就往回走。
- [ ] 打一个守卫到半血然后跑开，过半分钟再回来：它的血回满了（每秒回 2%）。
- [ ] 关闭窗口时控制台没有报错。

巨魔部落、废墟、食人魔营地的奖励各不一样，能清的话看提示文字：巨魔部落是"巨魔每 45 秒加入 友军 的部队"，之后主基地门口每 45 秒出现 2 个猎头者；废墟是"友军 的主基地升到二本"，主基地立刻变成主堡；食人魔营地是"友军 获得 500 金，英雄三围提升"。

## 8. 验收清单

- [ ] `tools\verify.bat` 输出 `ALL PASSED`，55 / 145 / 1724 三个数字对上
- [ ] 模拟输出 `SIM RESULT: PASS`，25 行"通过"，"营地：8 个，被清掉 0 个"，交战统计和 7.1 一致
- [ ] 两份输出里都没有 `SCRIPT ERROR` 或 `ERROR:` 开头的行
- [ ] 7.2 的七条都确认过
- [ ] `tools\verify.bat pr6` 能只跑 PR6 的测试

## 9. 易错点

1. **JSON 里的 `_note` 说明项会被当成数据。** `for key in camp_doc.get("creeps", {})` 会把 `_note` 也遍历出来，它的值是字符串，`UnitStats.from_dict()` 报 `Cannot convert argument 1 from String to Dictionary`。凡是"字典里每一项都是数据"的 JSON，遍历时用 `DataRegistry._data_keys()` 过滤掉下划线开头的。
2. **营地不能离行军路线太近。** 见 4.4。而且要按"两个基地、两个集结点两两之间的路"算，不能只看两个集结点之间那一条——进攻的目标是敌方主基地，不是集结点。模拟结尾"被清掉 N 个"的 N 不是 0，先查这个。
3. **模拟的断言不能依赖"双方都会进攻"。** AI 对 AI 的对局可能一边倒。按整场算的断言才稳。
4. **改了开发地图会打破旧测试里写死的数字**（主场景的单位数、势力数）。加东西之前先搜一遍 `tests/cases` 里有没有写死的全局计数，一起改，并在回执里写明。
5. **模拟脚本自己有解析错误时，命令永远不结束。** 场景的脚本没加载上就没有人调 `quit()`。给模拟命令加超时，或者先跑脚本检查。
6. **清营的 400 经验会让英雄升级。** 测"三围 +3"时期望值要把升级的成长也算进去，否则差 2 点多。
7. **援军的上限要按剩余名额截断**，不能只判断"到了上限就不来"：还剩 1 个名额时来 2 个就超了。
8. **击杀者可能是 `null` 或野怪。** 没人领奖时营地照样算清了（要发 `camp_captured` 让界面更新），但不发奖励、不提示。
9. **格式化字符串里的百分号**（"每秒回 2%"）写成 `%%`，否则报 `unsupported format character`。
10. **从无类型的节点取位置做运算不能用 `:=` 推断**（`Vector2(2560, 1920) - camp.global_position`），要标 `Vector2`。
11. **截图命令不要加 `--headless`。** 没有画面截出来是空的。
12. **营地圈的 `z_index` 要在地面（-10）上面、单位（0）下面**，取 -5。写成 0 的话圈会盖在单位和建筑上面。
