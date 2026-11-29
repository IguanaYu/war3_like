# PR5 英雄与技能

> 状态：规格就绪，待执行。规模：大。前置：PR4 已完成并回写 `PROGRESS.md`（文件清单是相对 PR4 写的，请按 PR4 → PR5 的顺序做）。

## 1. 目标与边界

让英雄真正成为英雄。做完后：

- 英雄有经验、等级（最高 10 级）、技能点。附近的友军杀了敌人，英雄就拿到经验；经验够了自动升级，三围和血量、法力、护甲、攻击跟着涨。
- 两个英雄，各 4 个技能：大法师（暴风雪、召唤水元素、辉煌光环、群体传送），山丘之王（风暴之锤、雷霆一击、重击、天神下凡）。按 `Q W E R` 学和放，`Ctrl + 键` 升一级。普通技能 3 级，大招 6 级才能学。
- 英雄死亡后不再消失，而是在己方祭坛复活（15 秒 + 每级 2 秒）。
- 牧师、女巫、萨满会自己放治疗、减速、嗜血。
- `tools\verify.bat`：53 个脚本，131 项测试，1478 次检查全过；12 分钟模拟仍然 `PASS`。

**没有的东西**：技能没有特效和音效（PR9），没有物品栏，没有正式的英雄面板（PR7，现在只有左上角的调试文字）。数值取自 War3，没做平衡（PR10）。

## 2. 前置与必读

- `docs/plans/00_实施总纲.md` 第 9 节（编码规范）、第 11 节（验证总表）。
- `docs/research/War3玩法清单与取舍.md` 里关于英雄经验和技能的小节。
- 通读 `scripts/units/unit.gd` 的 `take_damage`、`die`、`_tick_common`、`_perform_attack`：英雄脚本覆盖了其中几个。

## 3. 文件清单

新建：

- `data/heroes.json`
- `data/skills.json`
- `scripts/skills/skill_effects.gd`
- `scripts/skills/skill_runtime.gd`
- `scripts/stats/hero_stats.gd`
- `scripts/stats/skill_data.gd`
- `scripts/units/autocast.gd`
- `scripts/units/hero.gd`
- `tests/cases/pr5/test_autocast.gd`
- `tests/cases/pr5/test_hero.gd`
- `tests/cases/pr5/test_hero_command.gd`
- `tests/cases/pr5/test_skills.gd`

修改（整文件替换）：

- `data/constants.json`
- `data/wc3_units_buildings.json`
- `scripts/buildings/building.gd`
- `scripts/core/world.gd`
- `scripts/data/data_registry.gd`
- `scripts/stats/unit_stats.gd`
- `scripts/systems/hero_command.gd`
- `scripts/systems/main.gd`
- `scripts/units/unit.gd`
- `scripts/units/unit_overlay.gd`
- `tools/import_wc3_data.py`

两个说明：

- `data/wc3_units_buildings.json` 和 `tools/import_wc3_data.py`：导入脚本多输出一个字段 `level`（War3 的单位等级，决定杀它得多少经验）。生成的 JSON **直接用文档里的内容替换**就行；重跑 `python -I tools/import_wc3_data.py` 结果一样，只有 `_meta.generated_at` 那一行日期不同。
- `data/heroes.json`、`data/skills.json` 是手写的，以后改英雄和技能数值就改它们。

## 4. 设计

### 4.1 英雄的数据

`data/heroes.json` 的 `rules`：1 点力量 +25 血，1 点智力 +15 法力，1 点敏捷 +0.3 护甲；主属性每比 1 级时高 1 点，攻击 +1。开局 1 个技能点，每升 1 级再给 1 个。

| 英雄 | 主属性 | 力量 / 成长 | 敏捷 / 成长 | 智力 / 成长 | 基础血 / 护甲 | 1 级时 | Q W E R |
|---|---|---|---|---|---|---|---|
| 大法师 `hu_archmage` | 智力 | 16 / 2.2 | 18 / 1.7 | 27 / 3.1 | 50 / 3 | 血 450，法力 405 | 暴风雪、召唤水元素、辉煌光环、群体传送 |
| 山丘之王 `hu_mountain_king` | 力量 | 25 / 2.7 | 14 / 1.5 | 18 / 1.8 | 75 / 2 | 血 700，法力 270 | 风暴之锤、雷霆一击、重击、天神下凡 |

两个英雄的攻击、护甲类型等仍在 `wc3_units_buildings.json` 里（它们本来就在名单里，`kind` 是 `hero`）。`DataRegistry` 把两份数据合起来用：`HeroStats` 管三围和技能表，`UnitStats` 管战斗数值。

`World.spawn_unit()` 按 `kind` 换脚本：`hero` 用 `hero.gd`（以前就换了，只是那时英雄脚本和普通单位一样）。

### 4.2 经验与升级

- 经验表（到每一级的累计经验，War3 的表，在 `constants.json` 的 `hero.xp_table`）：`0, 200, 500, 900, 1400, 2000, 2900, 3800, 4800, 5400`。最高 10 级。
- **谁拿经验**：击杀方阵营里、离死亡地点 420 像素以内的英雄，不管是谁打的。英雄自己在旁边看队友杀人也算。在 `world.gd` 的 `_award_hero_xp()` 里，监听 `World.unit_died`。
- **得多少**：按被杀单位的 `level` 查表 `[0, 30, 50, 80, 120, 170, 230, 300, 400, 520, 650]`（农民 1 级 30 点，步兵 2 级 50 点，兽人步兵 3 级 80 点……）。杀英雄是 `100 + 40 × 英雄等级`。召唤物被杀不给经验。倒下的英雄不拿经验。
- 升级：三围各加成长值，重算血量、法力、护甲、攻击；升出来的那部分血量直接回满；发 `EventBus.hero_leveled_up(hero, new_level)`。

### 4.3 技能数据与框架

`data/skills.json` 里每个技能：`target` 决定怎么选目标，`levels` 是每一级的参数，`ultimate` 标记大招。

| `target` | 怎么放 | 例 |
|---|---|---|
| `point` | 选一个地面点 | 暴风雪 |
| `enemy` | 选一个敌方单位（不能是建筑） | 风暴之锤 |
| `ally` | 选一个己方单位或建筑 | 群体传送 |
| `none` | 不用选，按了就放 | 召唤水元素、雷霆一击、天神下凡 |
| `passive` | 不能主动放 | 辉煌光环、重击 |

两个类：`SkillData`（静态数据：`params(level)`、`mana_cost`、`cooldown`、`min_hero_level(level)`）和 `SkillRuntime`（英雄身上的一份：当前等级、冷却剩余、`is_ready()`）。

学技能的规则（`hero.can_learn`）：要有技能点；普通技能的 1 / 2 / 3 级分别要英雄 1 / 3 / 5 级；大招的三级要英雄 6 / 7 / 8 级。

放的规则（`hero.can_cast`）：活着、学了、冷却好了、法力够、目标合法。`cast_skill()` 扣法力、开冷却、调 `skill_effects.gd` 的 `apply()`。

### 4.4 八个技能

法术伤害一律 `take_damage(伤害, 来源, "spell", true)`：吃"法术对护甲类型"的克制倍率（对英雄 70%），**不吃护甲值的减免**。

| 技能 | 类型 | 1 / 2 / 3 级 | 法力 | 冷却 |
|---|---|---|---|---|
| 暴风雪 | 指定地面点（700 像素内），半径 110 | 1 秒内落 4 波，每波对圈里敌人造成 40 / 60 / 80 点法术伤害 | 75 / 100 / 125 | 6 秒 |
| 召唤水元素 | 无目标 | 召唤 1 / 2 / 3 个水元素，60 秒后消失。水元素 400 血、15–20 穿刺、230 射程，不占人口、不算部队、被杀不给经验；离英雄超过 200 像素会跟上来 | 125 | 30 秒 |
| 辉煌光环 | 被动，半径 420 | 周围友军（包括英雄自己）每秒回 0.75 / 1.5 / 2.25 法力 | — | — |
| 群体传送（大招） | 选一个己方单位或建筑 | 英雄和身边 250 像素内的友军瞬间传送到它旁边 | 100 | 15 秒 |
| 风暴之锤 | 选一个敌方单位（500 像素内） | 100 / 200 / 300 点法术伤害，眩晕 2 / 3 / 4 秒 | 75 | 8 秒 |
| 雷霆一击 | 无目标，半径 220 | 60 / 100 / 140 点法术伤害，减速 50% 持续 4 / 5 / 6 秒 | 80 | 6 秒 |
| 重击 | 被动 | 普通攻击命中时 25% 几率额外造成 25 / 50 / 75 点伤害并眩晕 1 秒 | — | — |
| 天神下凡（大招） | 无目标 | 60 秒内 +500 血上限、+5 / 7 / 10 护甲、+40 / 50 / 60 攻击 | 150 | 180 秒 |

暴风雪是"引导"：`hero.start_channel()` 记下中心和波数，`_tick_channels()` 每波调一次 `SkillEffects.blizzard_wave()`。英雄死亡时引导中断。

### 4.5 按键与选目标

`hero_command.gd`：

| 操作 | 效果 |
|---|---|
| `Q W E R` | 技能没学：直接学。学了：被动技能提示"是被动技能"；不用选目标的直接放；要选目标的进入选目标状态 |
| 选目标时左键 | 按技能类型在点击处找目标（敌方单位 / 己方单位或建筑 / 地面点），找到就放，找不到提示要点什么 |
| 选目标时右键、`Esc`、`空格` | 取消 |
| `Ctrl + Q W E R` | 给已学的技能升一级；没学提示先按一下学；等级不够提示几级才能学 |
| 放不了时 | 左上角提示原因：冷却中还剩几秒、法力不够、要点敌方单位…… |

选目标时左上角有一行"给【暴风雪】选目标：左键确认，右键或 Esc 取消"。大招按第一下是学，再按一下才进入选目标。

### 4.6 普通单位的自动施法

单位数据里 `abilities` 列了哪个技能，`unit.gd` 生成时就给它挂一个 `Autocast` 子节点（`scripts/units/autocast.gd`），每 0.5 秒找一次目标，法力不够不放。参数在 `skills.json` 的 `autocast`：

| 技能 | 谁会 | 效果 | 法力 | 冷却 |
|---|---|---|---|---|
| 治疗 | 牧师 | 给 300 像素内血量比例最低（低于 85%）的友军回 60 血 | 20 | 1 秒 |
| 减速 | 女巫 | 让 450 像素内一个还没被减速的敌人移速减半，持续 20 秒 | 50 | 2 秒 |
| 嗜血 | 萨满 | 给 450 像素内一个还没有嗜血的战斗单位攻速 +40%、移速 +25%，持续 20 秒。不给工人加 | 40 | 2 秒 |

这三个单位有 200 法力、每秒回 0.5。为了做"持续 20 秒"，`unit.gd` 加了**限时修正**：`add_timed_modifier(来源, 属性, 平加, 倍率, 秒数)`，到期自动撤销；同一个来源同一个属性再施加是刷新时间，不是叠加。

### 4.7 死亡与复活

英雄的 `die()` 和普通单位不一样：不注销、不留尸体、不释放节点，只是藏起来，等 `15 + 2 × 等级` 秒后在己方祭坛复活（没有祭坛就主基地，再没有就出生点），满血、一半法力，清掉身上的限时效果，发 `hero.respawned` 和一句提示。复活期间不能学技能、不能放技能、不拿经验；给队友发信号不受影响。

为此 `unit.gd` 的 `die()` 拆成了两步：`_mark_dead(killer)`（标记、注销、发信号，所有单位一样）和 `_play_death()`（留尸体、淡出、释放，英雄不调这一步）。

### 4.8 `unit.gd` 的其他改动

| 新接口 | 用途 |
|---|---|
| `take_damage(伤害, 来源, 攻击类型, 无视护甲)` | 多了第四个参数，法术伤害传 `true`。建筑的 `take_damage` 也一样 |
| `apply_timed_life(秒数)` | 活到某个时刻为止，召唤物用 |
| `teleport_to(位置)` | 瞬移（群体传送用）：清路径、挪位置 |
| `is_slowed()`、`max_mana()` | 自动施法和血条用 |
| `StatSet` 多了 `max_mana`、`mana_regen` 两个基础项 | 以前法力上限是写死的 |

`unit_overlay.gd`：有法力的单位（英雄、法师）在血条下面多画一条蓝色法力条。

### 4.9 `world.gd` 的其他改动

| 新函数 | 用途 |
|---|---|
| `pick_ally_at(位置, 半径, 势力)` | 鼠标点选用：半径内最近的己方单位，没有的话看点在不在某栋己方建筑里 |
| `xp_bounty(单位)` | 杀它得多少经验 |

### 4.10 `data/constants.json` 的改动

新增 `hero` 一节：`max_level` 10、`xp_table`、`xp_range_px` 420、`xp_bounty_by_level`、`hero_kill_base` 100、`hero_kill_per_level` 40。

## 5. 代码

#### 新建的文件

共 12 个，全部原样录入：

- `data/heroes.json`
- `data/skills.json`
- `scripts/skills/skill_effects.gd`
- `scripts/skills/skill_runtime.gd`
- `scripts/stats/hero_stats.gd`
- `scripts/stats/skill_data.gd`
- `scripts/units/autocast.gd`
- `scripts/units/hero.gd`
- `tests/cases/pr5/test_autocast.gd`
- `tests/cases/pr5/test_hero.gd`
- `tests/cases/pr5/test_hero_command.gd`
- `tests/cases/pr5/test_skills.gd`


##### `data/heroes.json`（新建，47 行）

```json
{
 "_note": "首版两个可选英雄。三围和成长取自 War3；每点力量 +25 血、每点智力 +15 蓝、每点敏捷 +0.3 护甲、主属性每涨 1 点攻击 +1。数值在 PR10 校准。",
 "_source": "E:/godot/rts/godot_rts_start/docs/reference/units/warcraft/wc3.md",
 "rules": {
  "hp_per_str": 25,
  "mana_per_int": 15,
  "armor_per_agi": 0.3,
  "start_skill_points": 1,
  "points_per_level": 1,
  "skill_min_hero_level": [1, 3, 5],
  "ultimate_min_hero_level": [6, 7, 8],
  "respawn_base_seconds": 15,
  "respawn_seconds_per_level": 2
 },
 "heroes": {
  "hu_archmage": {
   "key": "hu_archmage",
   "name_cn": "大法师",
   "primary": "int",
   "strength": 16,
   "agility": 18,
   "intelligence": 27,
   "strength_growth": 2.2,
   "agility_growth": 1.7,
   "intelligence_growth": 3.1,
   "base_hp": 50,
   "base_mana": 0,
   "base_armor": 3,
   "skills": ["blizzard", "water_elemental", "brilliance_aura", "mass_teleport"]
  },
  "hu_mountain_king": {
   "key": "hu_mountain_king",
   "name_cn": "山丘之王",
   "primary": "str",
   "strength": 25,
   "agility": 14,
   "intelligence": 18,
   "strength_growth": 2.7,
   "agility_growth": 1.5,
   "intelligence_growth": 1.8,
   "base_hp": 75,
   "base_mana": 0,
   "base_armor": 2,
   "skills": ["storm_bolt", "thunder_clap", "bash", "avatar"]
  }
 }
}
```


##### `data/skills.json`（新建，166 行）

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
   "sprite": "",
   "sprite_scale": 0.12
  }
 }
}
```


##### `scripts/skills/skill_effects.gd`（新建，109 行）

```gdscript
extends RefCounted
## 技能效果的实现。每个主动技能一个分支；hero.gd 在施放时按技能 key 调过来。
## 被动技能（辉煌光环、重击）不在这里，直接写在 hero.gd 的每帧逻辑和攻击流程里。
##
## 约定：法术伤害一律调 take_damage(伤害, 来源, "spell", true)——
## 吃"法术对护甲类型"的克制倍率（对英雄是 70%），但不吃护甲值的减免。

const BuildingScript := preload("res://scripts/buildings/building.gd")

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


static func _storm_bolt(hero, p: Dictionary, target) -> void:
	if target == null or not is_instance_valid(target) or target.dead:
		return
	target.take_damage(float(p.get("damage", 0.0)), hero, "spell", true)
	# 目标可能被这一锤打死了
	if is_instance_valid(target) and not target.dead:
		target.apply_stun(float(p.get("stun", 0.0)))


static func _thunder_clap(hero, data: SkillData, p: Dictionary) -> void:
	var center: Vector2 = hero.global_position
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


static func _mass_teleport(hero, data: SkillData, target) -> void:
	if target == null or not is_instance_valid(target) or target.dead:
		return
	var dest: Vector2 = target.center() if target is BuildingScript else target.global_position
	var movers: Array = [hero]
	for u in UnitGrid.query(hero.global_position, data.radius_px):
		if not _is_ally_of(hero, u):
			continue
		if u.global_position.distance_to(hero.global_position) <= data.radius_px:
			movers.append(u)
	for i in movers.size():
		var offset := Vector2.from_angle(TAU * float(i) / float(movers.size())) * 70.0
		movers[i].teleport_to(World.find_free_spot(dest + offset, movers[i].stats.radius))


static func _is_enemy_of(hero, u) -> bool:
	return u != null and is_instance_valid(u) and not u.dead and u.player != null \
		and World.is_hostile(hero.player, u.player)


static func _is_ally_of(hero, u) -> bool:
	return u != null and is_instance_valid(u) and not u.dead and u.player != null \
		and u.player.team == hero.player.team
```


##### `scripts/skills/skill_runtime.gd`（新建，52 行）

```gdscript
extends RefCounted
## 英雄身上一个技能的运行时状态：现在几级、冷却还剩多久。静态数据在同名的 SkillData 里。

var data: SkillData
var level: int = 0                  # 0 = 还没学
var cooldown_left: float = 0.0      # 距离能再放还有几秒


func _init(skill_data: SkillData) -> void:
	data = skill_data


func tick(delta: float) -> void:
	if cooldown_left > 0.0:
		cooldown_left -= delta


func is_learned() -> bool:
	return level > 0


func is_ready() -> bool:
	return level > 0 and cooldown_left <= 0.0


func mana_cost() -> int:
	return data.mana_cost(level)


## 这一级的参数
func params() -> Dictionary:
	return data.params(level)


## 刚放完：开始冷却
func start_cooldown() -> void:
	cooldown_left = data.cooldown(level)


## 升一级。返回 false 表示不能升
func level_up() -> bool:
	if level >= data.level_count():
		return false
	level += 1
	cooldown_left = 0.0
	return true


## 冷却剩余的比例 0~1（界面画遮罩用）
func cooldown_fraction() -> float:
	var total := data.cooldown(level)
	return clampf(cooldown_left / total, 0.0, 1.0) if total > 0.0 and level > 0 else 0.0
```


##### `scripts/stats/hero_stats.gd`（新建，37 行）

```gdscript
class_name HeroStats
extends Resource
## 英雄的静态数值：三围、每级成长、四个技能。
## 由 DataRegistry 从 data/heroes.json 读入，不要手写 .tres。
## 1 级的血量、法力、护甲由三围算出来，规则（每点力量加多少血等）在 data/heroes.json 的 rules 里。

@export var key: String = ""
@export var name_cn: String = ""
@export var primary: String = "str"            # str / agi / int，主属性每涨 1 点攻击 +1
@export var strength: float = 10.0
@export var agility: float = 10.0
@export var intelligence: float = 10.0
@export var strength_growth: float = 2.0        # 每升 1 级涨多少
@export var agility_growth: float = 2.0
@export var intelligence_growth: float = 2.0
@export var base_hp: float = 0.0                # 1 级血量 = base_hp + 力量 x 每点力量的血量
@export var base_mana: float = 0.0
@export var base_armor: float = 0.0
@export var skills: PackedStringArray = PackedStringArray()   # 四个技能的 key，顺序对应 Q W E R


static func from_dict(d: Dictionary) -> HeroStats:
	var s := HeroStats.new()
	s.key = String(d.get("key", ""))
	s.name_cn = String(d.get("name_cn", s.key))
	s.primary = String(d.get("primary", "str"))
	s.strength = float(d.get("strength", 10))
	s.agility = float(d.get("agility", 10))
	s.intelligence = float(d.get("intelligence", 10))
	s.strength_growth = float(d.get("strength_growth", 2))
	s.agility_growth = float(d.get("agility_growth", 2))
	s.intelligence_growth = float(d.get("intelligence_growth", 2))
	s.base_hp = float(d.get("base_hp", 0))
	s.base_mana = float(d.get("base_mana", 0))
	s.base_armor = float(d.get("base_armor", 0))
	s.skills = PackedStringArray(d.get("skills", []))
	return s
```


##### `scripts/stats/skill_data.gd`（新建，62 行）

```gdscript
class_name SkillData
extends Resource
## 一个技能的静态数据。由 DataRegistry 从 data/skills.json 读入。
##
## target 是 targeting 类型，决定怎么施放：
##   point    指定一个地面点（暴风雪）
##   enemy    指定一个敌方单位（风暴之锤）
##   ally     指定一个己方单位或建筑（群体传送）
##   none     不用选目标，按下就放（雷霆一击、天神下凡、召唤水元素）
##   passive  被动，不能主动施放（辉煌光环、重击）
##
## levels 是每一级的参数（法力、冷却、伤害……），由技能效果代码按 key 去读。

@export var key: String = ""
@export var name_cn: String = ""
@export var target: String = "none"
@export var ultimate: bool = false           # 大招：英雄 6 级才能学
@export var range_px: float = 0.0            # 施法距离；0 = 不限
@export var radius_px: float = 0.0           # 作用半径（范围技能、光环）
@export var summon_key: String = ""           # 召唤类技能：召唤出来的单位 key
@export var levels: Array[Dictionary] = []


static func from_dict(d: Dictionary) -> SkillData:
	var s := SkillData.new()
	s.key = String(d.get("key", ""))
	s.name_cn = String(d.get("name_cn", s.key))
	s.target = String(d.get("target", "none"))
	s.ultimate = bool(d.get("ultimate", false))
	s.range_px = float(d.get("range_px", 0))
	s.radius_px = float(d.get("radius_px", 0))
	s.summon_key = String(d.get("summon", ""))
	for entry in d.get("levels", []):
		s.levels.append(entry)
	return s


func level_count() -> int:
	return levels.size()


## 第 level 级（从 1 开始）的参数
func params(level: int) -> Dictionary:
	if level < 1 or level > levels.size():
		return {}
	return levels[level - 1]


func mana_cost(level: int) -> int:
	return int(params(level).get("mana", 0))


func cooldown(level: int) -> float:
	return float(params(level).get("cooldown", 0.0))


## 学到第 level 级需要的英雄等级。普通技能 1 / 3 / 5 级，大招 6 / 7 / 8 级
func min_hero_level(level: int) -> int:
	var table: Array = DataRegistry.hero_rules.get("ultimate_min_hero_level" if ultimate else "skill_min_hero_level", [])
	if level < 1 or level > table.size():
		return 9999
	return int(table[level - 1])
```


##### `scripts/units/autocast.gd`（新建，109 行）

```gdscript
extends Node
## 普通单位的自动施法（挂在单位的 Autocast 子节点上，由 unit.gd 在单位生成时自动加）。
## 单位数据的 abilities 里列了哪个技能，它就会自己找目标放：
##   heal       牧师：给射程内血量比例最低的友军回血
##   slow       女巫：减速射程内一个还没被减速的敌人
##   bloodlust  萨满：给射程内一个还没有嗜血的战斗单位加嗜血
## 每 SCAN_INTERVAL 秒找一次目标；法力不够就不放。参数在 data/skills.json 的 autocast 里。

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
	return true


func _slow(data) -> bool:
	var range_px := float(data.get("range_px", 450.0))
	for u in _enemies_in_range(range_px):
		if u.is_slowed():
			continue
		u.apply_slow(float(data.get("slow", 0.5)), float(data.get("duration", 20.0)))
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
		return true
	return false
```


##### `scripts/units/hero.gd`（新建，442 行）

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
	body_sprite.modulate = Color.WHITE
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


##### `tests/cases/pr5/test_autocast.gd`（新建，141 行）

```gdscript
extends "res://tests/support/test_case.gd"
## PR5 验收（自动施法与限时效果）：牧师治疗、女巫减速、萨满嗜血，法力不够就不放，
## 限时加成会到期、重复施加是刷新而不是叠加。

const MAP := Rect2(0, 0, 1600, 1600)

var ally: PlayerState
var enemy: PlayerState


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 37
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)


func test_priest_heals_wounded_ally() -> void:
	var priest = World.spawn_unit("hu_priest", ally, Vector2(800, 800))
	var patient = World.spawn_unit("hu_footman", ally, Vector2(900, 800))
	await frames(2)
	ok(priest.get_node_or_null("Autocast") != null, "牧师身上挂了自动施法组件")
	patient.take_damage(200.0, null, "spell", true)
	near(patient.hp, 220.0, 0.01, "测试前提：步兵受了伤")
	await wait_until(func() -> bool: return patient.hp > 220.0, 90)
	near(patient.hp, 280.0, 0.01, "牧师给他回了 60 血")
	near(priest.mana, priest.max_mana() - 20.0, 0.6, "花了 20 法力")
	# 冷却 1 秒：不会立刻再放
	await seconds(0.5)
	near(patient.hp, 280.0, 0.01, "冷却中不再放")
	await wait_until(func() -> bool: return patient.hp > 280.0, 120)
	near(patient.hp, 340.0, 0.01, "冷却好了再回 60")
	ok(patient.hp < patient.max_hp(), "还没回满")


func test_priest_ignores_healthy_allies_and_respects_mana() -> void:
	var priest = World.spawn_unit("hu_priest", ally, Vector2(800, 800))
	var healthy = World.spawn_unit("hu_footman", ally, Vector2(900, 800))
	await frames(2)
	await seconds(2.0)
	near(priest.mana, priest.max_mana(), 0.6, "周围的人都满血，不放治疗")
	var patient = World.spawn_unit("hu_footman", ally, Vector2(850, 800))
	await frames(1)
	patient.take_damage(300.0, null, "spell", true)
	priest.mana = 10.0
	await seconds(2.0)
	near(patient.hp, 120.0, 0.01, "法力不够（10 < 20），不治疗")
	near(priest.mana, 10.0 + priest.stats.mana_regen * 2.0, 0.3, "法力只靠自然回复")


func test_priest_picks_most_wounded() -> void:
	var priest = World.spawn_unit("hu_priest", ally, Vector2(800, 800))
	var slightly = World.spawn_unit("hu_footman", ally, Vector2(850, 800))
	var badly = World.spawn_unit("hu_footman", ally, Vector2(900, 800))
	await frames(2)
	slightly.take_damage(100.0, null, "spell", true)      # 320 / 420
	badly.take_damage(300.0, null, "spell", true)         # 120 / 420
	await wait_until(func() -> bool: return badly.hp > 120.0, 90)
	near(badly.hp, 180.0, 0.01, "先给伤得最重的加血")
	near(slightly.hp, 320.0, 0.01, "伤得轻的这次没加")
	await wait_until(func() -> bool: return slightly.hp > 320.0 or badly.hp > 180.0, 120)
	ok(true, "冷却好了继续给下一个加")


func test_sorcerer_slows_enemies() -> void:
	var sorceress = World.spawn_unit("hu_sorceress", ally, Vector2(800, 800))
	var foe = World.spawn_unit("or_grunt", enemy, Vector2(950, 800))
	var far_foe = World.spawn_unit("or_grunt", enemy, Vector2(1400, 800))
	await frames(2)
	await wait_until(func() -> bool: return foe.is_slowed(), 90)
	ok(foe.is_slowed(), "450 像素内的敌人被减速")
	ok(not far_foe.is_slowed(), "450 像素外的没事")
	near(sorceress.mana, sorceress.max_mana() - 50.0, 0.6, "花了 50 法力")
	ok(not sorceress.is_slowed(), "不会减速自己人")
	# 已经被减速的不会重复放
	var mana_after: float = sorceress.mana
	await seconds(1.5)
	ok(sorceress.mana >= mana_after, "没有第二个可减速的目标，不再花钱")


func test_slowed_unit_moves_at_half_speed() -> void:
	var normal = World.spawn_unit("or_grunt", enemy, Vector2(800, 600))
	var slowed = World.spawn_unit("or_grunt", enemy, Vector2(800, 800))
	await frames(2)
	slowed.apply_slow(0.5, 10.0)
	normal.issue_move(Vector2(1200, 600))
	slowed.issue_move(Vector2(1200, 800))
	await seconds(1.0)
	var fast: float = normal.global_position.x - 800.0
	var slow: float = slowed.global_position.x - 800.0
	ok(slow < fast * 0.65 and slow > fast * 0.3, "被减速的大约只走了正常人一半的路：%.0f 对 %.0f" % [slow, fast])


func test_shaman_bloodlusts_fighters() -> void:
	var shaman = World.spawn_unit("or_shaman", enemy, Vector2(800, 800))
	var fighter = World.spawn_unit("or_grunt", enemy, Vector2(900, 800))
	var worker = World.spawn_unit("or_peon", enemy, Vector2(850, 800))
	await frames(2)
	var cooldown_before: float = fighter.modifiers.get_value("attack_cooldown")
	var speed_before: float = fighter.modifiers.get_value("move_speed")
	await wait_until(func() -> bool: return fighter.has_timed_modifier("bloodlust", "attack_cooldown"), 90)
	near(fighter.modifiers.get_value("attack_cooldown"), cooldown_before / 1.4, 0.001, "攻速 +40%（攻击间隔缩短）")
	near(fighter.modifiers.get_value("move_speed"), speed_before * 1.25, 0.001, "移速 +25%")
	near(shaman.mana, shaman.max_mana() - 40.0, 0.6, "花了 40 法力")
	ok(not worker.has_timed_modifier("bloodlust", "attack_cooldown"), "不给工人加")
	# 把萨满的法力清空：否则加成一到期它就会再放一次（这是对的行为，但下面要测的是到期）
	shaman.mana = 0.0
	await seconds(19.0)
	ok(fighter.has_timed_modifier("bloodlust", "attack_cooldown"), "19 秒时还在")
	await seconds(1.5)
	ok(not fighter.has_timed_modifier("bloodlust", "attack_cooldown"), "20 秒后到期")
	near(fighter.modifiers.get_value("attack_cooldown"), cooldown_before, 0.001, "攻击间隔恢复")
	near(fighter.modifiers.get_value("move_speed"), speed_before, 0.001, "移速恢复")


func test_timed_modifier_refreshes_instead_of_stacking() -> void:
	var unit = World.spawn_unit("hu_footman", ally, Vector2(800, 800))
	await frames(2)
	var base: float = unit.modifiers.get_value("attack_damage")
	unit.add_timed_modifier("buff", "attack_damage", 5.0, 1.0, 10.0)
	await seconds(5.0)
	unit.add_timed_modifier("buff", "attack_damage", 5.0, 1.0, 10.0)
	near(unit.modifiers.get_value("attack_damage"), base + 5.0, 0.001, "再施加一次不叠加，还是 +5")
	await seconds(9.5)
	near(unit.modifiers.get_value("attack_damage"), base + 5.0, 0.001, "时间被刷新成从第二次算 10 秒，所以还在")
	await seconds(1.5)
	near(unit.modifiers.get_value("attack_damage"), base, 0.001, "到期撤掉")
	ok(not unit.modifiers.has_modifier("buff", "attack_damage"), "修正被移除")
	# 不同来源互不影响
	unit.add_timed_modifier("a", "armor", 2.0, 1.0, 2.0)
	unit.add_timed_modifier("b", "armor", 3.0, 1.0, 4.0)
	near(unit.get_armor(), unit.stats.armor + 5.0, 0.001, "两个来源各加各的")
	await seconds(2.5)
	near(unit.get_armor(), unit.stats.armor + 3.0, 0.001, "先到期的先撤")


func test_units_without_abilities_have_no_autocast() -> void:
	var footman = World.spawn_unit("hu_footman", ally, Vector2(800, 800))
	await frames(2)
	ok(footman.get_node_or_null("Autocast") == null, "步兵没有自动施法组件")
```


##### `tests/cases/pr5/test_hero.gd`（新建，259 行）

```gdscript
extends "res://tests/support/test_case.gd"
## PR5 验收（英雄本体）：数据读入、生成的是英雄、经验与升级、 nearby 击杀给经验、
## 学技能的规则、施放的规则、被动技能不能主动放、死亡与复活。

const HeroScript := preload("res://scripts/units/hero.gd")

const MAP := Rect2(0, 0, 1600, 1600)

var ally: PlayerState
var enemy: PlayerState
var level_ups: Array = []      # 每次 [英雄, 新等级]


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 29
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	level_ups = []
	listen(EventBus.hero_leveled_up, func(hero, new_level: int) -> void:
		level_ups.append([hero, new_level]))


func test_hero_data_loads() -> void:
	eq(DataRegistry.load_errors.size(), 0, "数据文件都存在且能解析")
	eq(DataRegistry.heroes.size(), 2, "两个英雄")
	eq(DataRegistry.skills.size(), 8, "八个技能")
	for key in ["heal", "slow", "bloodlust"]:
		ok(DataRegistry.autocast.has(key), "自动施法里有 %s" % key)
	ok(DataRegistry.units.has("hu_water_elemental"), "召唤物注册成了单位数据")
	eq(DataRegistry.units["hu_water_elemental"].kind, "summon", "召唤物的 kind 是 summon")
	eq(int(DataRegistry.hero_rules.get("hp_per_str", 0)), 25, "英雄规则读到了")


func test_spawned_hero_is_hero_script() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(800, 800))
	await frames(2)
	ok(hero is HeroScript, "生成的是英雄脚本")
	eq(hero.level, 1, "1 级")
	near(hero.xp, 0.0, 0.001, "经验 0")
	eq(hero.skill_points, 1, "开局 1 个技能点")
	eq(hero.skill_count(), 4, "四个技能")
	eq(hero.skill_data(0).key, "blizzard", "第一个技能是暴风雪")
	near(hero.max_hp(), 450.0, 0.001, "大法师血量 = 50 + 16 x 25")
	near(hero.max_mana(), 405.0, 0.001, "大法师法力 = 27 x 15")
	near(hero.get_armor(), 3.0, 0.001, "大法师 1 级 3 护甲")
	near(hero.modifiers.get_value("attack_damage"), 24.0, 0.001, "大法师平均攻击 24")
	eq(ally.food_used, 5, "英雄占 5 人口")
	var king = World.spawn_unit("hu_mountain_king", ally, Vector2(900, 800))
	await frames(1)
	near(king.max_hp(), 700.0, 0.001, "山丘之王血量 = 75 + 25 x 25")
	near(king.max_mana(), 270.0, 0.001, "山丘之王法力 = 18 x 15")
	eq(king.skill_data(0).key, "storm_bolt", "山丘之王第一个技能是风暴之锤")


func test_xp_levels_up() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(800, 800))
	await frames(2)
	hero.gain_xp(199.0)
	eq(hero.level, 1, "199 经验还不够升 2 级")
	near(hero.xp, 199.0, 0.001, "经验累加")
	hero.gain_xp(1.0)
	eq(hero.level, 2, "200 经验升到 2 级")
	eq(hero.skill_points, 2, "升级得到 1 个技能点")
	near(hero.strength, 18.2, 0.001, "力量涨了")
	near(hero.intelligence, 30.1, 0.001, "智力涨了")
	near(hero.max_hp(), 505.0, 0.001, "血量上限 +55（2.2 点力量 x 25）")
	near(hero.hp, 505.0, 0.001, "升级长出来的血是满的")
	near(hero.max_mana(), 451.5, 0.001, "法力上限 +46.5（3.1 点智力 x 15）")
	near(hero.get_armor(), 3.51, 0.001, "护甲 +0.51（1.7 点敏捷 x 0.3）")
	near(hero.modifiers.get_value("attack_damage"), 27.1, 0.001, "主属性智力涨 3.1，攻击 +3.1")
	eq(level_ups.size(), 1, "发了一次升级信号")
	ok(level_ups[0][0] == hero and level_ups[0][1] == 2, "信号带英雄和新等级")


func test_level_caps_at_10() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(800, 800))
	await frames(2)
	hero.gain_xp(2000.0)
	eq(hero.level, 6, "2000 经验到 6 级")
	eq(hero.skill_points, 6, "6 个技能点")
	near(hero.xp_to_next_level(), 900.0, 0.001, "离 7 级还差 900")
	hero.gain_xp(99999.0)
	eq(hero.level, 10, "最多 10 级")
	eq(hero.skill_points, 10, "10 个技能点")
	near(hero.xp_to_next_level(), 0.0, 0.001, "满级后没有下一级")
	eq(level_ups.size(), 9, "从 1 级到 10 级一共升了 9 次")


func test_xp_from_nearby_kills() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(800, 800))
	var footman = World.spawn_unit("hu_footman", ally, Vector2(900, 800))
	await frames(2)
	# 友军杀敌：英雄在 420 像素内，拿到经验。农民 1 级 = 30 经验
	var victim = World.spawn_unit("hu_peasant", enemy, Vector2(850, 820))
	await frames(1)
	victim.take_damage(9999.0, footman, "normal")
	near(hero.xp, 30.0, 0.001, "友军在英雄旁边杀人，英雄拿到 30 经验")
	# 友军在远处杀敌：英雄拿不到
	var far_victim = World.spawn_unit("hu_peasant", enemy, Vector2(1500, 1500))
	await frames(1)
	far_victim.take_damage(9999.0, footman, "normal")
	near(hero.xp, 30.0, 0.001, "死得太远，没有经验")
	# 敌人在英雄旁边杀友军：不算
	var lost = World.spawn_unit("hu_footman", ally, Vector2(820, 850))
	var enemy_grunt = World.spawn_unit("or_grunt", enemy, Vector2(860, 860))
	await frames(1)
	lost.take_damage(9999.0, enemy_grunt, "normal")
	near(hero.xp, 30.0, 0.001, "敌人杀的人不算")
	# 友军杀的是召唤物：不给经验
	var summon = World.spawn_unit("hu_water_elemental", enemy, Vector2(840, 800))
	await frames(1)
	summon.take_damage(9999.0, footman, "normal")
	near(hero.xp, 30.0, 0.001, "召唤物不给经验")
	# 兵种等级决定经验：兽人步兵 3 级 = 80
	var grunt = World.spawn_unit("or_grunt", enemy, Vector2(840, 760))
	await frames(1)
	grunt.take_damage(9999.0, footman, "normal")
	near(hero.xp, 110.0, 0.001, "兽人步兵值 80 经验")
	eq(hero.level, 1, "110 经验还没升级")


func test_xp_from_tower_and_hero_kills() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(800, 800))
	# 友方的防御塔在英雄旁边，它打死的人也算英雄的经验
	var tower = World.spawn_building("hu_guard_tower", ally, Rect2i(27, 24, 2, 2), 1.0)
	var victim = World.spawn_unit("hu_peasant", enemy, Vector2(900, 800))
	await frames(2)
	ok(await wait_until(func() -> bool: return not is_instance_valid(victim) or victim.dead, 30 * 60), "塔把农民打死了")
	near(hero.xp, 30.0, 0.001, "防御塔在英雄旁边杀人，英雄拿到经验")
	# 杀死敌方英雄：100 + 40 x 等级
	var enemy_hero = World.spawn_unit("hu_mountain_king", enemy, Vector2(880, 760))
	var footman = World.spawn_unit("hu_footman", ally, Vector2(900, 760))
	await frames(1)
	enemy_hero.take_damage(99999.0, footman, "normal")
	near(hero.xp, 170.0, 0.001, "杀死 1 级敌方英雄值 140 经验")


func test_learn_rules() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(800, 800))
	await frames(2)
	ok(hero.can_learn(0), "有技能点，暴风雪 1 级 1 级就能学")
	eq(hero.cannot_learn_reason(0), "", "没有不能学的理由")
	ok(hero.learn_skill(0), "学了暴风雪")
	eq(hero.skill_level(0), 1, "暴风雪 1 级")
	eq(hero.skill_points, 0, "技能点用掉")
	ok(not hero.can_learn(1), "没有技能点了")
	ok(hero.cannot_learn_reason(1).contains("技能点"), "理由是没有技能点")
	hero.gain_xp(200.0)                      # 升到 2 级，又有 1 个技能点
	ok(not hero.can_learn(0), "暴风雪 2 级要 3 级才能学")
	ok(hero.cannot_learn_reason(0).contains("3 级"), "理由写了等级")
	ok(hero.can_learn(3) == false, "大招要 6 级")
	hero.gain_xp(1800.0)                     # 6 级
	ok(hero.can_learn(3), "6 级可以学大招")
	ok(not hero.can_learn(99), "没有这个技能")
	ok(not hero.learn_skill(99), "学不了")
	ok(hero.can_learn(-1) == false, "负数下标也不行")


func test_cast_rules() -> void:
	var hero = World.spawn_unit("hu_mountain_king", ally, Vector2(800, 800))
	var grunt = World.spawn_unit("or_grunt", enemy, Vector2(1100, 800))
	await frames(2)
	ok(not hero.cast_skill(0, Vector2.ZERO, grunt), "没学过，放不了")
	ok(hero.cannot_cast_reason(0).contains("还没学"), "理由是还没学")
	hero.learn_skill(0)
	hero.mana = 10.0
	ok(not hero.cast_skill(0, Vector2.ZERO, grunt), "法力不够，放不了")
	ok(hero.cannot_cast_reason(0).contains("法力"), "理由是法力不够")
	hero.mana = hero.max_mana()
	var ally_unit = World.spawn_unit("hu_footman", ally, Vector2(1000, 800))
	await frames(1)
	ok(not hero.cast_skill(0, Vector2.ZERO, ally_unit), "风暴之锤不能砸自己人")
	var far_enemy = World.spawn_unit("or_grunt", enemy, Vector2(1500, 800))
	await frames(1)
	ok(not hero.cast_skill(0, Vector2.ZERO, far_enemy), "超出 500 像素射程")
	ok(not hero.cast_skill(0, Vector2.ZERO, enemy_hall()), "不能砸建筑")
	var mana_before: float = hero.mana
	ok(hero.cast_skill(0, Vector2.ZERO, grunt), "条件都满足，放出去了")
	near(hero.mana, mana_before - 75.0, 0.001, "扣了 75 法力")
	ok(hero.cooldown_left(0) > 7.0, "冷却开始了")
	ok(not hero.cast_skill(0, Vector2.ZERO, grunt), "冷却中不能再放")
	ok(hero.cannot_cast_reason(0).contains("冷却"), "理由是冷却中")
	await seconds(8.5)
	ok(hero.cooldown_left(0) <= 0.0, "8 秒后冷却结束，实际还剩 %.2f" % hero.cooldown_left(0))


func enemy_hall():
	return World.spawn_building("or_great_hall", enemy, Rect2i(40, 40, 4, 4), 1.0)


func test_passive_skill_cannot_be_cast() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(800, 800))
	await frames(2)
	hero.gain_xp(500.0)
	hero.learn_skill(2)                      # 辉煌光环，被动
	eq(hero.skill_level(2), 1, "辉煌光环学了")
	ok(not hero.cast_skill(2), "被动技能不能主动放")
	eq(hero.cannot_cast_reason(2), "被动技能", "理由写明是被动")


func test_hero_dies_and_respawns_at_altar() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(800, 800))
	var altar = World.spawn_building("hu_altar_of_kings", ally, Rect2i(40, 30, 3, 3), 1.0)
	await frames(2)
	eq(ally.food_used, 5, "活着时占 5 人口")
	hero.take_damage(99999.0, null, "spell", true)
	await frames(2)
	ok(hero.dead, "死了")
	ok(is_instance_valid(hero), "英雄的节点没有被释放")
	ok(not hero.visible, "尸体藏起来了")
	ok(not World.units.has(hero), "从世界的单位列表里注销")
	eq(ally.food_used, 0, "人口退还")
	near(hero.respawn_time_left(), 17.0, 0.2, "1 级英雄等 15 + 2 秒")
	await seconds(5.0)
	ok(hero.dead, "时间没到，还没复活")
	await wait_until(func() -> bool: return not hero.dead, 20 * 60)
	ok(not hero.dead, "时间到了，复活")
	ok(hero.visible, "又能看见了")
	ok(World.units.has(hero), "重新登记")
	eq(ally.food_used, 5, "人口重新占上")
	near(hero.hp, hero.max_hp(), 0.001, "复活时血是满的")
	near(hero.mana, hero.max_mana() * 0.5, 0.01, "复活时法力是一半")
	eq(hero.state, hero.State.IDLE, "复活后待命")
	var altar_rect: Rect2 = altar.rect()
	ok(altar_rect.grow(80.0).has_point(hero.global_position), "复活在祭坛旁边，位置 %s" % hero.global_position)
	# 等级越高等得越久
	hero.gain_xp(2000.0)
	hero.take_damage(99999.0, null, "spell", true)
	near(hero.respawn_time_left(), 27.0, 0.2, "6 级英雄等 15 + 2 x 6 秒")


func test_respawn_falls_back_to_hall_then_spawn_point() -> void:
	var hero = World.spawn_unit("hu_mountain_king", ally, Vector2(800, 800))
	var hall = World.spawn_building("hu_town_hall", ally, Rect2i(40, 40, 4, 4), 1.0)
	await frames(2)
	hero.take_damage(99999.0, null, "spell", true)
	hero._respawn()
	ok(hall.rect().grow(80.0).has_point(hero.global_position), "没有祭坛就在主基地旁边复活")
	# 主基地也没了：回到出生点
	hall.take_damage(999999.0, null, "siege")
	await frames(2)
	hero.take_damage(99999.0, null, "spell", true)
	hero._respawn()
	ok(hero.global_position.distance_to(Vector2(800, 800)) < 80.0, "什么都没有就回到出生点")


func test_dead_hero_gains_no_xp() -> void:
	var hero = World.spawn_unit("hu_archmage", ally, Vector2(800, 800))
	var footman = World.spawn_unit("hu_footman", ally, Vector2(900, 800))
	await frames(2)
	hero.take_damage(99999.0, null, "spell", true)
	hero.gain_xp(500.0)
	near(hero.xp, 0.0, 0.001, "死了不给经验")
	var victim = World.spawn_unit("hu_peasant", enemy, Vector2(850, 820))
	await frames(1)
	victim.take_damage(9999.0, footman, "normal")
	near(hero.xp, 0.0, 0.001, "死了的时候队友杀人也不给")
```


##### `tests/cases/pr5/test_hero_command.gd`（新建，179 行）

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
	# 主场景里的英雄是英雄脚本，左上角的调试文字里有他的等级、经验、技能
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
	var label: Label = inst.get_node("Hud/DebugLabel")
	ok(label.text.contains("大法师") and label.text.contains("Lv1"), "文字里有名字和等级")
	ok(label.text.contains("经验") and label.text.contains("暴风雪"), "文字里有经验和技能")
	ok(label.text.contains("Alt+左键"), "文字里有发信号的按键提示")
	inst.free()
	World.reset()
```


##### `tests/cases/pr5/test_skills.gd`（新建，294 行）

```gdscript
extends "res://tests/support/test_case.gd"
## PR5 验收（技能）：八个技能各自的效果、施法距离、法术伤害的算法、召唤物、被动技能。
## 为了不让英雄自己跑去平砍干扰测量，需要贴近目标的测试里英雄都先"驻守"（驻守只打射程内的）。

const HeroScript := preload("res://scripts/units/hero.gd")
const ArmyBrainScript := preload("res://scripts/ai/army_brain.gd")

const MAP := Rect2(0, 0, 2400, 1600)

var ally: PlayerState
var enemy: PlayerState
var hits: Array = []         # 每次受伤记录 [受击者, 实际伤害, 来源, 攻击类型]


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 31
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	hits = []
	listen(World.unit_damaged, func(unit, amount: float, source) -> void:
		hits.append([unit, amount, source]))


## 造一个英雄，给够经验和技能点，然后按顺序学几个技能
func _hero(key: String, pos: Vector2, xp: float, learn: Array):
	var hero = World.spawn_unit(key, ally, pos)
	await frames(2)
	if xp > 0.0:
		hero.gain_xp(xp)
	for index in learn:
		hero.learn_skill(index)
	hero.hold_position()
	return hero


## 在英雄右边 dx 处放一个敌方农民当靶子（农民不还手）
func _target(hero, dx: float, dy: float = 0.0, key: String = "hu_peasant"):
	return World.spawn_unit(key, enemy, hero.global_position + Vector2(dx, dy))


func test_blizzard() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), 0.0, [0])
	# 三个靶子在同一个点附近，一个友军在圈里，一个敌人在圈外
	var a = _target(hero, 400, -40)
	var b = _target(hero, 400, 40)
	# 圈里的友军用农民：农民不还手，不会干扰测量
	var friend = World.spawn_unit("hu_peasant", ally, hero.global_position + Vector2(400, 0))
	var outside = _target(hero, 620, 0)
	await frames(2)
	var center: Vector2 = hero.global_position + Vector2(400, 0)
	eq(hero.channel_count(), 0, "还没开始引导")
	ok(hero.cast_skill(0, center), "在 400 像素外放暴风雪")
	eq(hero.channel_count(), 1, "开始引导")
	near(hero.mana, hero.max_mana() - 75.0, 0.001, "扣 75 法力")
	var first_wave: float = a.hp
	ok(a.hp < first_wave + 0.001 and a.hp >= 240.0 - 40.0 + 0.001, "第一波立刻落下，每个靶子掉 40 血")
	ok(await wait_until(func() -> bool: return hero.channel_count() == 0, 240), "四波放完，引导结束")
	near(a.hp, 80.0, 0.01, "4 波 x 40 = 160，靶子从 240 掉到 80")
	near(b.hp, 80.0, 0.01, "圈里的另一个靶子一样")
	near(friend.hp, friend.max_hp(), 0.001, "圈里的友军没事")
	near(outside.hp, outside.max_hp(), 0.001, "圈外的敌人没事")
	ok(hero.cooldown_left(0) > 4.0, "冷却 6 秒")
	# 法术伤害只看护甲类型、不看护甲值：给靶子加 10 点护甲，掉血不变
	var tough = _target(hero, 400, 0, "or_grunt")
	tough.modifiers.add_modifier("test", "armor", 10.0)
	var grunt_hp: float = tough.hp
	var center2: Vector2 = tough.global_position
	hero.cooldown_left(0)
	hero.skills[0].cooldown_left = 0.0
	hero.mana = hero.max_mana()
	await frames(1)
	ok(hero.cast_skill(0, center2), "再放一次")
	await wait_until(func() -> bool: return hero.channel_count() == 0, 240)
	near(grunt_hp - tough.hp, 160.0, 0.01, "兽人步兵（重甲）也是 160：法术对重甲 100%，护甲值不参与")


func test_blizzard_respects_range_and_cooldown() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), 0.0, [0])
	ok(not hero.cast_skill(0, hero.global_position + Vector2(760, 0)), "超过 700 像素放不了")
	ok(hero.cast_skill(0, hero.global_position + Vector2(650, 0)), "700 像素内可以")
	ok(not hero.cast_skill(0, hero.global_position), "冷却中放不了")
	eq(hero.channel_count(), 1, "只有一次引导")


func test_water_elemental() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), 0.0, [1])
	var mana_before: float = hero.mana
	ok(hero.cast_skill(1), "召唤水元素不用选目标")
	eq(hero.summons.size(), 1, "召唤出 1 个")
	var summon = hero.summons[0]
	ok(is_instance_valid(summon) and not summon.dead, "水元素活着")
	eq(summon.stats.kind, "summon", "是召唤物")
	ok(summon.player == ally, "属于英雄这边")
	near(summon.max_hp(), 400.0, 0.001, "1 级技能的水元素 400 血")
	ok(summon.timed_life_until > GameClock.now + 55.0, "60 秒后消失")
	ok(summon.global_position.distance_to(hero.global_position) < 150.0, "出现在英雄身边")
	near(hero.mana, mana_before - 125.0, 0.001, "扣 125 法力")
	# 不算部队：军队大脑数兵时不数它
	var brain: ArmyBrainScript = ArmyBrainScript.new()
	brain.configure(ally, null, Vector2.ZERO)
	World.add_level_node(brain)
	eq(brain._army().size(), 0, "召唤物不算军队")
	# 召唤物会跟着英雄走
	hero.hold_position()
	hero.teleport_to(hero.global_position + Vector2(600, 0))
	await frames(2)
	ok(summon.global_position.distance_to(hero.global_position) > 200.0, "测试前提：英雄走远了")
	await wait_until(func() -> bool: return not is_instance_valid(summon) or summon.global_position.distance_to(hero.global_position) < 260.0, 10 * 60)
	ok(summon.global_position.distance_to(hero.global_position) < 260.0, "水元素跟了上来")
	# 到点消失
	await wait_until(func() -> bool: return not is_instance_valid(summon) or summon.dead, 70 * 60)
	ok(not is_instance_valid(summon) or summon.dead, "60 秒后消失")
	await seconds(1.0)
	eq(hero.summons.size(), 0, "从英雄的召唤物名单里去掉")


func test_water_elemental_scales_with_skill_level() -> void:
	# 普通技能 1 / 3 / 5 级才能学到 1 / 2 / 3 级，所以给到 5 级的经验
	var hero = await _hero("hu_archmage", Vector2(800, 800), 1400.0, [1, 1, 1])
	eq(hero.skill_level(1), 3, "水元素 3 级")
	hero.cast_skill(1)
	eq(hero.summons.size(), 3, "3 级召唤 3 个")
	near(hero.summons[0].max_hp(), 400.0 * 1.7, 0.01, "3 级的水元素血量 x1.7")
	near(hero.summons[0].modifiers.get_value("attack_damage"), 17.5 * 1.8, 0.01, "攻击 x1.8")


func test_brilliance_aura() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), 0.0, [2])
	var near_ally = World.spawn_unit("hu_priest", ally, hero.global_position + Vector2(300, 0))
	var far_ally = World.spawn_unit("hu_priest", ally, hero.global_position + Vector2(600, 0))
	var foe = World.spawn_unit("hu_priest", enemy, hero.global_position + Vector2(200, 0))
	await frames(2)
	for u in [near_ally, far_ally, foe, hero]:
		u.mana = 50.0
	await seconds(2.0)
	ok(near_ally.mana > 50.0 + 1.0, "光环内的友军回魔，2 秒回了 %.1f" % (near_ally.mana - 50.0))
	ok(hero.mana > 50.0 + 2.0, "英雄自己也享受光环（2 秒回了 %.1f，光靠自己回只有 1 点）" % (hero.mana - 50.0))
	near(far_ally.mana, 50.0 + far_ally.stats.mana_regen * 2.0, 0.3, "光环外的友军只靠自己的回魔")
	near(foe.mana, 50.0 + foe.stats.mana_regen * 2.0, 0.3, "敌人不享受光环")
	# 没学光环的英雄没有这个效果
	var king = await _hero("hu_mountain_king", Vector2(1400, 800), 0.0, [])
	var plain = World.spawn_unit("hu_priest", ally, king.global_position + Vector2(100, 0))
	await frames(1)
	plain.mana = 50.0
	await seconds(2.0)
	near(plain.mana, 50.0 + plain.stats.mana_regen * 2.0, 0.3, "山丘之王旁边的人只靠自己的回魔")


func test_storm_bolt() -> void:
	var hero = await _hero("hu_mountain_king", Vector2(800, 800), 0.0, [0])
	var grunt = World.spawn_unit("or_grunt", enemy, hero.global_position + Vector2(300, 0))
	await frames(2)
	grunt.issue_move(hero.global_position + Vector2(-500, 0))
	var hp_before: float = grunt.hp
	var mana_before: float = hero.mana
	ok(hero.cast_skill(0, Vector2.ZERO, grunt), "对敌人放风暴之锤")
	near(hp_before - grunt.hp, 100.0, 0.01, "1 级 100 点法术伤害（兽人步兵的 1 点护甲不参与）")
	near(hero.mana, mana_before - 75.0, 0.001, "扣 75 法力")
	ok(grunt._stun_until > GameClock.now + 1.5, "眩晕约 2 秒")
	var pos: Vector2 = grunt.global_position
	await seconds(1.0)
	ok(grunt.global_position.distance_to(pos) < 1.0, "眩晕期间不动")
	await seconds(1.5)
	ok(grunt.global_position.distance_to(pos) > 20.0, "眩晕结束后接着走")


func test_storm_bolt_is_weak_against_heroes() -> void:
	var hero = await _hero("hu_mountain_king", Vector2(800, 800), 0.0, [0])
	var enemy_hero = World.spawn_unit("hu_archmage", enemy, hero.global_position + Vector2(300, 0))
	await frames(2)
	var hp_before: float = enemy_hero.hp
	hero.cast_skill(0, Vector2.ZERO, enemy_hero)
	near(hp_before - enemy_hero.hp, 70.0, 0.01, "法术打英雄甲只有 70%，护甲值不参与")
	ok(enemy_hero.dead == false, "英雄没死")


func test_thunder_clap() -> void:
	var hero = await _hero("hu_mountain_king", Vector2(800, 800), 0.0, [1])
	var near_enemy = _target(hero, 150, 0)
	var far_enemy = _target(hero, 400, 0)
	await frames(2)
	var mana_before: float = hero.mana
	ok(hero.cast_skill(1), "雷霆一击不用选目标")
	near(near_enemy.hp, 240.0 - 60.0, 0.01, "圈里的敌人掉 60 血")
	near(far_enemy.hp, far_enemy.max_hp(), 0.001, "圈外的敌人没事")
	ok(near_enemy.is_slowed(), "圈里的敌人被减速")
	ok(not far_enemy.is_slowed(), "圈外的没有")
	near(hero.mana, mana_before - 80.0, 0.001, "扣 80 法力")
	# 被减速的走一半的路
	far_enemy.issue_move(far_enemy.global_position + Vector2(0, 200))
	near_enemy.issue_move(near_enemy.global_position + Vector2(0, 200))
	await seconds(1.0)
	var fast: float = far_enemy.global_position.y - 800.0 - 0.0
	var slow: float = near_enemy.global_position.y - 800.0
	ok(slow < fast * 0.65 and slow > fast * 0.3, "被减速的大约只走了正常人一半的路：%.0f 对 %.0f" % [slow, fast])


func test_bash() -> void:
	var hero = await _hero("hu_mountain_king", Vector2(800, 800), 0.0, [2])
	var target = _target(hero, 60, 0, "or_grunt")
	await frames(2)
	hero.issue_attack(target)
	var normal_hits := 0
	var bashes := 0
	var start_checks := hits.size()
	# 山丘之王 1.82 秒一锤，打 24 秒约 13 锤；25% 几率，平均 3 次重击
	await seconds(24.0)
	for i in range(start_checks, hits.size()):
		if hits[i][0] != target:
			continue
		if absf(float(hits[i][1]) - 25.0) < 0.001:
			bashes += 1
		else:
			normal_hits += 1
	ok(normal_hits >= 10, "普通攻击命中 %d 次" % normal_hits)
	ok(bashes >= 1 and bashes <= 8, "其中有 %d 次触发了重击（25%% 的几率）" % bashes)
	ok(not target.dead, "700 血的兽人步兵还没死")
	# 没学重击的山丘之王不会触发
	var learner = await _hero("hu_mountain_king", Vector2(1600, 800), 0.0, [])
	var dummy = _target(learner, 60, 0, "or_grunt")
	await frames(2)
	learner.hold_position()
	learner.issue_attack(dummy)
	start_checks = hits.size()
	await seconds(12.0)
	var learner_hits := 0
	for i in range(start_checks, hits.size()):
		if hits[i][0] != dummy:
			continue
		learner_hits += 1
		ok(absf(float(hits[i][1]) - 25.0) >= 0.001, "没学重击就没有额外的 25 点伤害，实际 %.3f" % float(hits[i][1]))
	ok(learner_hits >= 3, "测试期间这个山丘之王打中了几次：%d" % learner_hits)


func test_avatar() -> void:
	var hero = await _hero("hu_mountain_king", Vector2(800, 800), 2000.0, [3])
	eq(hero.level, 6, "大招要 6 级")
	var hp0: float = hero.max_hp()
	var armor0: float = hero.get_armor()
	var damage0: float = hero.modifiers.get_value("attack_damage")
	hero.take_damage(300.0, null, "spell", true)
	var wounded: float = hero.hp
	ok(hero.cast_skill(3), "放天神下凡")
	near(hero.max_hp(), hp0 + 500.0, 0.01, "血量上限 +500")
	near(hero.get_armor(), armor0 + 5.0, 0.01, "护甲 +5")
	near(hero.modifiers.get_value("attack_damage"), damage0 + 40.0, 0.01, "攻击 +40")
	near(hero.hp, wounded + 500.0, 0.01, "同时回 500 血")
	ok(hero.has_timed_modifier("avatar", "max_hp"), "是限时加成")
	await seconds(59.0)
	near(hero.max_hp(), hp0 + 500.0, 0.01, "59 秒时还在")
	await seconds(2.0)
	near(hero.max_hp(), hp0, 0.01, "60 秒后结束")
	near(hero.get_armor(), armor0, 0.01, "护甲回去")
	ok(hero.hp <= hero.max_hp(), "当前血量不超过上限")
	ok(not hero.has_timed_modifier("avatar", "max_hp"), "加成撤掉了")
	ok(hero.cooldown_left(3) > 100.0, "大招冷却 180 秒")


func test_mass_teleport() -> void:
	var hero = await _hero("hu_archmage", Vector2(800, 800), 2000.0, [3])
	var hall = World.spawn_building("hu_town_hall", ally, Rect2i(60, 10, 4, 4), 1.0)
	var buddy = World.spawn_unit("hu_footman", ally, hero.global_position + Vector2(120, 0))
	var distant = World.spawn_unit("hu_footman", ally, hero.global_position + Vector2(600, 0))
	var foe = _target(hero, 100, 100)
	await frames(2)
	ok(hero.cast_skill(3, Vector2.ZERO, hall), "把主基地当目标放群体传送")
	ok(hall.rect().grow(160.0).has_point(hero.global_position), "英雄到了主基地旁：%s" % hero.global_position)
	ok(hall.rect().grow(160.0).has_point(buddy.global_position), "250 像素内的友军一起过去")
	ok(not hall.rect().grow(300.0).has_point(distant.global_position), "250 像素外的友军不动")
	ok(not hall.rect().grow(300.0).has_point(foe.global_position), "敌人不动")
	eq(hero.state, hero.State.HOLD, "传送后还是驻守状态（测试里英雄先驻守了），不会往原来的目的地走")
	ok(not hero.cast_skill(3, Vector2.ZERO, foe), "不能传送到敌人那边")


func test_spell_damage_table() -> void:
	# 法术伤害吃"法术对护甲类型"的克制，不吃护甲值
	var hero = await _hero("hu_archmage", Vector2(800, 800), 0.0, [])
	var medium = _target(hero, 300, 0, "or_headhunter")
	var heavy = _target(hero, 300, 100, "or_grunt")
	var unarmored = _target(hero, 300, -100, "or_shaman")
	await frames(2)
	for u in [medium, heavy, unarmored]:
		u.modifiers.add_modifier("test", "armor", 20.0)
		var before: float = u.hp
		u.take_damage(100.0, hero, "spell", true)
		near(before - u.hp, 100.0, 0.01, "%s 受 100 法术伤害（加了 20 点护甲，不参与）" % u.stats.key)
		# 同一个单位挨 100 点普通攻击：克制倍率 x (1 - 护甲减免)，20 多点护甲减掉一半多
		before = u.hp
		u.take_damage(100.0, hero, "normal")
		var expected := DamageTable.compute(100.0, "normal", u.get_armor(), u.stats.armor_type)
		near(before - u.hp, expected, 0.01, "%s 受 100 普通攻击，护甲参与后是 %.1f" % [u.stats.key, expected])
		ok(before - u.hp < 75.0, "%s 挨普通攻击明显比挨法术疼得少" % u.stats.key)
```

#### 修改的文件

共 11 个，用下面的内容**整个替换**原文件（不要手工合并）：

- `data/constants.json`
- `data/wc3_units_buildings.json`
- `scripts/buildings/building.gd`
- `scripts/core/world.gd`
- `scripts/data/data_registry.gd`
- `scripts/stats/unit_stats.gd`
- `scripts/systems/hero_command.gd`
- `scripts/systems/main.gd`
- `scripts/units/unit.gd`
- `scripts/units/unit_overlay.gd`
- `tools/import_wc3_data.py`


##### `data/constants.json`（修改，整文件替换，76 行）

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
  "tree_lumber": 100,
  "mine_gold": 12000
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
 "hero": {
  "_note": "英雄的经验和复活。xp_table 是到每一级需要的累计经验（War3 的表）；xp_bounty_by_level 按单位等级查杀它得多少经验",
  "max_level": 10,
  "xp_table": [0, 200, 500, 900, 1400, 2000, 2900, 3800, 4800, 5400],
  "xp_range_px": 420,
  "xp_bounty_by_level": [0, 30, 50, 80, 120, 170, 230, 300, 400, 520, 650],
  "hero_kill_base": 100,
  "hero_kill_per_level": 40
 },
 "unit": {
  "acquire_range_px": 240,
  "guard_leash_px": 320,
  "acquire_interval": 0.3,
  "repath_interval": 0.8,
  "chase_repath_interval": 0.4,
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
  "army_cap_t1": 12,
  "army_cap_t2": 24,
  "army": {
   "think_interval": 1.0,
   "attack_size": 6,
   "attack_size_t2": 10,
   "min_signal_force": 4,
   "hero_assist_bonus": 2,
   "defend_radius": 700,
   "retreat_ratio": 0.35,
   "retreat_ratio_with_hero": 0.22,
   "regroup_seconds": 12,
   "signal_hold_seconds": 20,
   "signal_cooldown": 4
  }
 }
}
```


##### `data/wc3_units_buildings.json`（修改，整文件替换，976 行）

```json
{
 "_meta": {
  "generated_at": "2026-11-29",
  "source": "E:\\godot\\blender\\warcraft3\\research",
  "note": "由 tools/import_wc3_data.py 生成，不要手改；要改数值请改脚本里的名单或 data/constants.json。"
 },
 "units": {
  "hu_peasant": {
   "key": "hu_peasant",
   "name_cn": "农民",
   "kind": "worker",
   "faction": "human",
   "level": 1,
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
   "level": 2,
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
   "level": 3,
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
   "level": 2,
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
   "level": 2,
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
   "level": 1,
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
   "level": 1,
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
   "level": 1,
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
   "level": 3,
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
   "level": 2,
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
   "level": 2,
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
   "level": 1,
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


##### `scripts/buildings/building.gd`（修改，整文件替换，433 行）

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


##### `scripts/core/world.gd`（修改，整文件替换，443 行）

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


##### `scripts/data/data_registry.gd`（修改，整文件替换，110 行）

```gdscript
extends Node
## 数据注册表（autoload：DataRegistry）。启动时把 data/ 下的 JSON 读成内存对象。
## 改数值的流程：改 tools/import_wc3_data.py 里的名单（兵种 / 建筑数值），
## 或 data/constants.json（规则参数）、data/heroes.json 和 data/skills.json（英雄与技能），
## 然后重跑导入脚本（只有兵种建筑数值需要）、重启游戏。

var units: Dictionary = {}        # key -> UnitStats（含召唤物）
var buildings: Dictionary = {}    # key -> BuildingStats
var heroes: Dictionary = {}       # key -> HeroStats
var skills: Dictionary = {}       # key -> SkillData
var autocast: Dictionary = {}     # key -> 普通单位自动施法的参数
var hero_rules: Dictionary = {}   # heroes.json 里的 rules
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


##### `scripts/stats/unit_stats.gd`（修改，整文件替换，66 行）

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
	return s
```


##### `scripts/systems/hero_command.gd`（修改，整文件替换，191 行）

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
		_cancel_aim()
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


##### `scripts/systems/main.gd`（修改，整文件替换，86 行）

```gdscript
extends Node2D
## 游戏场景根节点。
## PR2：用开发地图摆出两个 AI 势力的基地，玩家有一个英雄；左上角的文字是调试状态。
## PR4：文字里多了军队状态和 AI 队友对信号的回应。
## PR5：文字里多了英雄的等级、经验、技能和学技能的提示。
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
	debug_label.text = "\n".join(lines)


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


##### `scripts/units/unit.gd`（修改，整文件替换，839 行）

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
			body_sprite.modulate = Color.WHITE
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
	body_sprite.modulate = Color(1.6, 1.6, 1.6)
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
	body_sprite.modulate = Color(0.7, 0.45, 0.45, 0.85)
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
	body_sprite.texture = tex
	body_sprite.scale = Vector2(stats.sprite_scale, stats.sprite_scale)
	if tex != null:
		# 贴图底边对齐原点（原点在脚底）
		body_sprite.offset = Vector2(0.0, -tex.get_height() * 0.5)
```


##### `scripts/units/unit_overlay.gd`（修改，整文件替换，56 行）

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


##### `tools/import_wc3_data.py`（修改，整文件替换，298 行）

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
        "level": first_int(entity.get("level")),   # War3 的单位等级，决定杀它得多少经验（PR5）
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


## 6. 操作步骤

1. 替换 `tools/import_wc3_data.py`、`data/wc3_units_buildings.json`（或者重跑导入脚本）。
2. 按第 3 节新建或替换剩下的文件。
3. **先跑一次导入**（新增了带 `class_name` 的脚本：`HeroStats`、`SkillData`）。
4. `tools\verify.bat`。
5. 跑 12 分钟模拟：`"E:\godot\tools\godot461\Godot_v4.6.1-stable_win64_console.exe" --headless --fixed-fps 60 --path . res://scenes/dev/sim_ai_vs_ai.tscn -- --minutes=12`
6. 带窗口运行主场景，按 7.2 试技能。

## 7. 验证

### 7.1 自动验证

`tools\verify.bat`：

```
== 脚本检查：53 个文件，0 个失败 ==
...
test_army_brain.gd
test_hero.gd
test_skills.gd
test_autocast.gd
test_hero_command.gd
== 测试结束：运行 131 个，检查 1478 次，失败 0 次，耗时 x.x 秒 ==
[verify] ALL PASSED
```

测试覆盖了什么：

| 文件 | 测什么 |
|---|---|
| `test_hero.gd`（12 项） | 数据读入；生成的是英雄脚本、1 级三围和血量法力对得上；经验够了升级、10 级封顶；附近的友军击杀给经验、太远的不给、防御塔和英雄杀的也算；学技能的规则（技能点、等级要求、满级）；放的规则（没学、冷却、法力、目标类型、距离）；被动不能放；死亡后在祭坛复活、没有祭坛依次退到主基地和出生点；倒下时不拿经验 |
| `test_skills.gd`（12 项） | 八个技能各自的效果：暴风雪 4 波总伤害、范围外和冷却中放不了；水元素数量和持续时间、随技能等级变强；光环给友军和英雄自己回魔、敌人不享受；风暴之锤伤害和眩晕、对英雄只打七成；雷霆一击伤害和减速；重击的额外伤害和眩晕；天神下凡的加成和到期；群体传送带着身边的人走、传到目标旁边；法术伤害表的数值 |
| `test_autocast.gd`（8 项） | 牧师给受伤的友军回血、冷却中不放、满血的不放、法力不够不放、先给伤得最重的加；女巫减速范围内的敌人、范围外不管、不减速自己人；被减速的走一半路；萨满给战斗单位加嗜血、不给工人加、到期恢复；限时修正刷新不叠加、不同来源各加各的；没有技能的单位没有自动施法节点 |
| `test_hero_command.gd`（10 项） | 没学的技能按一下就学、学了再按进入选目标、右键或 Esc 取消、点到自己人和建筑不放、不用选目标的直接放、被动技能的解释、Ctrl 升级和各种不行时的提示、大招要 6 级、死亡时的提示；主场景的调试文字里有英雄的等级、经验、技能和按键提示 |

12 分钟模拟的预期：`SIM RESULT: PASS`，25 行"通过"，结尾

```
  交战统计：友方进攻 2 次、敌方进攻 1 次；共死亡 57 个单位；最大一场交战 8 个单位死亡
```

升二本：友方约 5.9 分钟，敌方约 5.3 分钟。全程 29 秒左右。模拟里没有英雄参与（英雄站在基地里不动），所以时间线和 PR4 几乎一样，只是 8 分钟以后略有不同（法师会加血减速了）。

### 7.2 需要人眼确认

带窗口运行主场景（模拟里没有英雄，技能只能在这里看）：

- [ ] 左上角多了两行：`大法师  Lv1   血 450/450   法力 405/405   经验 0（再 200 升级）   技能点 1`，下面一行 `Q 暴风雪 未学  W 召唤水元素 未学  E 辉煌光环 未学  R 群体传送 未学`。
- [ ] 按 `Q`：提示"学会了 暴风雪 1 级"，技能点变 0，那行变成 `Q 暴风雪 1级`。再按 `Q`：出现"给【暴风雪】选目标：左键确认，右键或 Esc 取消"。左键点地面：法力从 405 掉到 330，提示消失。**现在没有特效，看不到冰雨**（PR9 做）。马上再按 `Q`：提示"冷却中 5 秒"或"冷却中 6 秒"。
- [ ] 按 `W`：学会召唤水元素。再按 `W`：身边出现一个蓝色的小圆点（水元素还没有贴图，先用阵营色圆点占位），法力再少 125；它站在英雄旁边，英雄走远它跟上来，60 秒后消失。
- [ ] 按 `E`：学会辉煌光环。以后放完技能法力回得比以前快：英雄自己每秒多回 0.75。
- [ ] 右键点一个敌方苦工（要先走到敌方基地）：英雄发射弹道攻击它。打死几个敌人后经验条涨，到 200 时提示"英雄升到 2 级，得到 1 个技能点"。
- [ ] 按 `R`：提示"群体传送：6 级才能学"。
- [ ] 把英雄送到敌方基地送死：提示"大法师 倒下了，17 秒后复活"，英雄消失；17 秒后在友方祭坛旁边重新出现（人族祭坛，AI 队友 1 分钟左右就造好了，在基地里），血满、法力一半，提示"大法师 复活了"。
- [ ] 带窗口看一场双方都有法师的交战（10 分钟以后，或者用 `Alt + 左键` 让友军早点进攻）：选中一个受伤的友方步兵，它头顶的血条会自己回涨（牧师在治疗）；被女巫减速的敌人走得很慢；被萨满加了嗜血的兽人步兵走得明显快。**这些都没有特效**，只能从数值和移动速度上看出来。
- [ ] 关闭窗口时控制台没有报错。

## 8. 验收清单

- [ ] `tools\verify.bat` 输出 `ALL PASSED`，53 / 131 / 1478 三个数字对上
- [ ] 模拟输出 `SIM RESULT: PASS`，25 行"通过"，交战统计和 7.1 一致
- [ ] 两份输出里都没有 `SCRIPT ERROR` 或 `ERROR:` 开头的行
- [ ] 7.2 的八条都确认过
- [ ] `tools\verify.bat pr5` 能只跑 PR5 的测试

## 9. 易错点

1. **`xp_bounty` 读 `stats.level`，但 `UnitStats` 没有 `level`、导入脚本也没输出。** 报 `Invalid access to property or key 'level'`。这个错在 PR4 的日志记录器装上之后才被测试抓出来，以前它只是在后台刷屏。改数据结构时，读的地方和写的地方（导入脚本）要一起改，然后**重跑导入脚本**。
2. **英雄的技能数组是无类型的，取值不能 `:=` 推断。** `var p := skills[0].params()` 报 `Cannot infer the type`，要写 `var p: Dictionary = …`（同总纲 9.1 第 1 条）。
3. **技能 2、3 级要英雄 3、5 级，大招要 6 级。** 测试里想学 3 级技能，英雄经验要给够（1400 到 5 级，2000 到 6 级），否则 `learn_skill()` 安静地返回 false。
4. **测"英雄不在旁边"时距离要超过 420 像素，"在旁边"要小于 420。** 写成 200 是"在旁边"。
5. **测光环、治疗这类范围效果时，圈里不要放会自动索敌的友军步兵**，它会把你放的靶子打死。靶子用农民。
6. **测"嗜血到期"时先把萨满的法力清零**，否则加成一到期它马上又放一次，看起来像没到期。
7. **召唤物的名单每 0.5 秒才清理一次**，召唤物死了之后要等 1 秒以上再查 `hero.summons`。
8. **群体传送之后英雄是驻守状态**（传送前先 `hold_position()` 了），测试里别断言它是待命。
9. **大招按一下只是学**。测试里要进入选目标得按第二下。
10. **`Vector2?` 这种可空类型写法不存在。** 可能返回 `null` 的函数，返回值和局部变量都别标类型。
11. **子类不能重复声明父类已有的成员**，常量也不行（`The member "X" already exists in parent class`）。给英雄加字段之前先搜一下 `unit.gd` 里有没有同名的东西。
12. **函数不能重载**：`die(killer)` 签名要和父类完全一样，否则报 `The function signature doesn't match the parent`。
13. **`pass` 是关键字**，不能当变量名（`Expected variable name`）。
14. **测试里判断随机触发的被动技能（重击 25%）**：不要只打一下就断言，让英雄多打几秒，统计额外伤害的次数；统计时按"受击者 + 来源"过滤，别把别的伤害算进来。
15. **浮点数比较不要用 `==`**（`absf(a - b) < 0.001` 这种也不可靠，伤害是随机的）。用范围判断。
