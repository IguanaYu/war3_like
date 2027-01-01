# tools/：工程里的工具（给人和 AI 看的总说明）

War3_like 的工具分两类。**第一类是测试工具（代号 PT）**：让机器人替玩家打游戏、把每一局记成数据、批量跑、分析、算战斗力。它们只用来测，**不改任何玩法**。第二类是日常用的小工具（验证、调数值、截图等），在最后一节。

做测试工具的起因和整体设计在 [`docs/plans/pt/00_总览.md`](../docs/plans/pt/00_总览.md)，一步一步照着做的说明在 [`docs/plans/pt/05_运行手册.md`](../docs/plans/pt/05_运行手册.md)。**只想知道“有什么能用、怎么敲命令”，看本文件就够。**

下面命令里的 `GODOT` 指引擎，本机是 `/e/godot/tools/godot461/Godot_v4.6.1-stable_win64_console.exe`（Git Bash 写法；也可以先设环境变量 `GODOT`，批量跑器先用它），在工程根目录运行。Python 脚本一律 `python -I`。

## 1. 最短上手

```bash
GODOT="/e/godot/tools/godot461/Godot_v4.6.1-stable_win64_console.exe"

# ① 让机器人打一局看看（教学关、熟练打法、种子 20261128、最长 3 分钟游戏时间），记录写到 F 盘
"$GODOT" --headless --fixed-fps 60 --path . --script res://tools/play_one.gd -- \
  --level=tutorial --profile=expert --seed=20261128 --minutes=3 --out=F:/godot_game/pt_runs/try/one.json

# ② 一次跑一批（放后台跑；先加 --dry-run 看一眼要跑多少局）
python -I tools/run_batch.py --out F:/godot_game/pt_runs/try_batch --levels tutorial --profiles expert --seeds 20261128-20261137 --dry-run
python -I tools/run_batch.py --out F:/godot_game/pt_runs/try_batch --levels tutorial --profiles expert --seeds 20261128-20261137 --summary

# ③ 分析：汇总表、对照目标、和基线并排比、按种子配对
python -I tools/summarize_runs.py  F:/godot_game/pt_runs/try_batch --md F:/godot_game/pt_runs/try_batch/summary.md
python -I tools/compare_targets.py F:/godot_game/pt_runs/round1 F:/godot_game/pt_runs/try_batch --md F:/godot_game/pt_runs/try_batch/targets.md
python -I tools/pair_runs.py       F:/godot_game/pt_runs/round1 F:/godot_game/pt_runs/try_batch

# ④ 算战斗力（公式第一版，没有标定）
python -I tools/combat_power.py camps
python -I tools/combat_power.py fight "hu_footman*6,hu_priest*2" "or_grunt*6,or_shaman*2"
```

去掉 `--headless --fixed-fps 60` 就是带窗口、真实速度，可以看着机器人打。

## 2. 测试工具一览

| 要做什么 | 用哪个 | 在哪 |
|---|---|---|
| 把一局记成数据（机器人打的、真人打的都行） | 对局记录器 | `scripts/dev/run_recorder.gd` |
| 让机器人替玩家操作英雄 | 代打机器人和三套画像 | `scripts/dev/player_bot.gd`、`data/player_profiles.json` |
| 命令行跑一局 | 单局启动器 | `tools/play_one.gd` + `scripts/dev/play_runner.gd` |
| 一次跑几十上百局 | 批量跑器 | `tools/run_batch.py` |
| 一批记录变成表 | 汇总 | `tools/summarize_runs.py` |
| 逐项对照目标（过关率、用时） | 对照靶子 | `tools/compare_targets.py` |
| 两批记录按种子一局对一局地比 | 配对 | `tools/pair_runs.py` |
| 算一队兵、一个英雄、一个营地的战力，预测两队谁赢 | 战斗力计算器 | `tools/combat_power.py`、系数 `tools/combat_power.json` |
| 让两队兵真打一架，验证公式 | 打一架 | `tools/arena.gd` + `scripts/dev/arena_runner.gd` |
| 让英雄单挑一个营地，量清营用时、剩血、倒不倒（数值平衡用） | 清营单挑 | `tools/camp_duel.gd` + `scripts/dev/duel_runner.gd`、`duel_pilot.gd`；批量、判门槛、扫参是 `tools/duel_batch.py`、`duel_judge.py`、`duel_sweep.py` |
| 改了代码以后的总检查 | 一键验证 | `tools/verify.bat` |

### 2.1 对局记录器 `scripts/dev/run_recorder.gd`

挂在关卡场景上的一个节点。**只听信号、只读状态**，不改任何游戏状态；挂着它和没挂，对局结果必须一样。平时启动游戏、跑测试、跑模拟都不挂；启动参数里带 `--out=路径` 或 `--record` 才挂。对局结束（或者被启动器叫停）时写一份 JSON，字段见第 3 节。

**真人自己玩、同时记录**（这一条还没有真人试过）：

```bash
"$GODOT" --path . -- --out=F:/godot_game/pt_runs/human/play1.json      # 从标题画面进，选关，打完一局才写记录
"$GODOT" --path . -- --record                                           # 写到引擎自己的 user://runs/（在 C 盘），不想占 C 盘就用上一条
```

### 2.2 代打机器人 `scripts/dev/player_bot.gd`、画像 `data/player_profiles.json`

机器人**只走玩家的正式入口**（移动、攻击、学技能、放技能、发信号、用补给、清营三选一），和真人按的是同一套规则。`data/player_profiles.json` 里：

- `defaults`：会玩的打法（照着简报的顺序清营地、放技能、残血撤退、点名营地叫队友、回防、跟团）。清营的顺序在 `routes` 里按关卡写，2026-12-30 按 V4-03 的新地图重写（先南边一排、再北边一排，金矿营地排第二；漏写的营地接在最后）。
- `expert`（熟练）：不让手。`average`（普通）：让时间（想得慢、清完营发呆）、让操作（技能不看时机、该撤时撤得晚、打不动也死磕）。`novice`（新手）：让时间、操作、信息、配合（就近乱走、不放技能、不点名、不回防、不跟团）。
- `none`：不挂机器人，英雄站着不动（“没有玩家”的对照组）。

学技能的次序：大招一能学（6 级）就先学，然后是召唤物、点目标和敌方目标的技能，最后是被动的。大招会这么用（画像参数 `ult_use`，新手是关的）：大法师残血被围时群体传送回基地、需要回防时传送回来；山丘之王残血、身边敌人多时开天神下凡。

画像里的每个参数都能用 `--bot 键=值` 临时覆盖。改这个文件重启就生效，不用重新导入。

**V3 加的玩法是可选的（2026-12-15）。** 玩家在游戏里能做的这几件事机器人都会做，但默认关着，开关全关时机器人的一举一动和加这些功能以前一样。测数值时想让机器人像“会用这些玩法的玩家”，用 `--bot` 打开开关（每局用的参数记在记录的 `run_meta.bot` 里）：

| 开关 | 打开以后机器人做什么 | 怎么挑（都是画像参数，也能用 `--bot` 改） |
|---|---|---|
| `use_cards` | 学技能抽出来的技能卡三选一，选走一张（不打开就一直留着不选） | `card_pick`：`best` 金 → 蓝 → 白 / `first` 给出的次序 / `random`；`card_delay_seconds` 看多久才选（0） |
| `use_shop` | 英雄商店开了以后买装备（钱不够、物品栏满了、商店没开、英雄已经有这件的都不买——V4-05 起同一件能重复买，机器人还是每样一件，基线可比；药水不买，归 `use_potions` 管） | `shop_pick`：`expensive` 买得起的最贵的一件 / `cheap` 最便宜的 / `random` |
| `use_books` | 在英雄商店买升级书，买了当场用掉 | `book_pick`：`random` 随机升级书 / `point` 技能点书 |
| `use_mercenaries` | 雇佣兵营地清掉以后，花玩家的钱给队友买兵（货架上只有威名等级放开的那几套，V4-07） | 同 `shop_pick` |
| `use_lab` | 实验室清掉以后，花玩家的钱给队友买科技（货架上只有威名等级放开的那几档，V4-07） | 同 `shop_pick` |
| `use_expansion` | 分矿营地清掉以后下令开矿（花的是队友的金和木，不走玩家的钱包） | `expansion_delay_seconds` 能开以后等多久（0） |
| `use_potions` | 英雄商店开了以后，英雄血（蓝）低于 `potion_low`（装备表的规则，0.3）就买一瓶对应的药水，买了当场喝（V4-06，默认关；`use_shop` 开着也不买药水） | 和别的购买一样留够 `gold_reserve`，逛街的间隔（`spend_cooldown_seconds`）管着 |

花钱的规矩：一次“逛街”每家最多买一样，先自己的装备、再书、再给队友买兵和科技；逛完过 `spend_cooldown_seconds`（3）再逛；钱包里留 `gold_reserve`（0）不花。随机升级书是从已学技能的卡里抽，英雄一个技能都没学时先不买。

打开开关以后三个画像的做法不一样：熟练照上表；普通拿卡拿给出的第一张、买装备捡便宜的、逛街和开矿都慢一拍；新手拿卡和买装备都乱拿、30 秒才逛一次街。

```bash
# 全打开
--bot use_cards=true --bot use_shop=true --bot use_books=true --bot use_mercenaries=true --bot use_lab=true --bot use_expansion=true --bot use_potions=true
# 例如：普通画像，会用技能卡和商店，但钱包里留着 100 金不花
--profile=average --bot use_cards=true --bot use_shop=true --bot gold_reserve=100
```

开关打开以后，轨迹（记录里的 `bot_trace`）多四种行：`card`（`id` 是卡的 key）、`buy`（`shop`、`id`、`price`）、`book`（`id`、`price`）、`expansion`。汇总脚本还没有按这四种行列的表，要看得直接读记录。

### 2.3 单局启动器 `tools/play_one.gd`

```bash
"$GODOT" --headless --fixed-fps 60 --path . --script res://tools/play_one.gd -- --level=standard --profile=average --seed=20261128
```

| 参数 | 意思（默认值） |
|---|---|
| `--level=KEY` | 哪一关：`tutorial` / `standard` / `boss`（standard） |
| `--seed=N` | 随机种子：世界随机、三选一抽签、机器人随机都用它（20261128）。同一个种子、同一套参数，两次的记录除 `wall_seconds` 外完全一样 |
| `--profile=KEY` | 机器人画像：`expert` / `average` / `novice`；`none` 不挂机器人 |
| `--out=路径` | 记录写到哪（不写） |
| `--minutes=N` | 最长跑多少分钟游戏时间，提前分出胜负就提前停（30） |
| `--hero=KEY` | 英雄，直接当作已解锁：`hu_archmage` 大法师（默认）、`hu_mountain_king` 山丘之王 |
| `--talent=KEY` | 买了的天赋格子，可写多次；V3-15 起天赋没有等级 |
| `--item=KEY` | 开局带的装备，最多一件（`amulet` `tome` `boots` `ring` `sapphire` `blade`）；游戏里要天赋 `gen_1` 才能带，没给 `--talent=gen_1` 就当作买了 |
| `--bot=键=值` | 覆盖画像里的一个参数，可写多次 |
| `--tune=路径=值` | 临时改一个可调数值，可写多次；`{level}` 换成本局关卡；**不保存、不动 `data/tuning.json`** |
| `--tag=文本` | 写进记录的标记 |

退出码：0 正常跑完；1 这一局里有引擎报错；2 参数错误（一局都不跑）。跑完打一行 `PLAY ONE: level=… result=… seconds=…`。启动器从头到尾不写玩家的真存档。

可调数值的路径写法和调数值页面一样，能调哪些见 `data/tuning_catalog.json`。**不是每个路径每一关都有**（比如教学关的敌方没有采集收入）。

### 2.4 批量跑器 `tools/run_batch.py`

```bash
python -I tools/run_batch.py --out F:/godot_game/pt_runs/<实验名> [参数…]
```

| 参数 | 意义（默认值） |
|---|---|
| `--out 目录` | 必填。**每个实验用一个新的目录名** |
| `--levels a,b,c` | 关卡（三关） |
| `--profiles a,b,c` | 画像（`expert,average,novice`；可以写 `none`） |
| `--seeds A-B` 或 `a,b,c` | 种子，两头都算（`20261128-20261147`，20 个） |
| `--minutes N` | 每局最长多少分钟游戏时间（30） |
| `--jobs N` | 同时开几个引擎（6） |
| `--timeout 秒` | 每局最多多少真实秒，到了连引擎一起结束、这一局算失败（900） |
| `--tune 路径=值` | 每一局临时改一个可调数值，可写多次 |
| `--sweep 路径=v1,v2,…` | 把一个数值逐个换成这些值，每个值算一个变体（记录名最后一段是 `v1`、`v2`…）；只能给一次 |
| `--bot 键=值` | 覆盖机器人参数，可写多次 |
| `--hero KEY`、`--tag 文本` | 传给每一局 |
| `--dry-run` | 只打印计划，不跑、不建目录 |
| `--resume` | 接着跑：记录已经在的局跳过 |
| `--overwrite` | 明确允许盖掉同名旧记录。**数据只增不删，默认不要用** |
| `--summary` | 跑完接着打汇总表 |

每个实验目录里：每一局的记录 `*.json`、每局的控制台输出 `logs\`、清单 `manifest.json`（完整命令、提交号、每局的退出码、结局、真实用时）。结束打一行 `BATCH RESULT: ok=N failed=N skipped=N total=N`。输出目录里已经有记录、又没带 `--resume` 或 `--overwrite`，一局都不跑（退出码 2）；两个同时给也是退出码 2。输出的重定向到文件时是攒着写的，**整批跑完以前日志是空的**，看进度数记录文件。

实测速度（这台机器 8 线程、同时开 6 个引擎，2026-12-15 量的）：每局 30 分钟游戏时间要 8 到 10 分钟真实时间，打满 30 分钟的一局最长 590 秒；九局（三关 × 三画像）一批 11 到 14 分钟。`--timeout` 默认的 900 秒够用，单位更重的实验可以调大。

### 2.5 汇总 `tools/summarize_runs.py`

```bash
python -I tools/summarize_runs.py <目录或 JSON…> [--by level,profile,variant] [--md 文件]   # 五张表：总表、每波、每个营地、技能、遭遇
python -I tools/summarize_runs.py --diff A.json B.json                                        # 两份记录是不是一样
```

“技能”表按技能列出放了多少次、每次放之后 6 秒里英雄的输出和周围的击杀；“遭遇”表数每组的遭遇有几场、谁赢。版本 3 及以前的旧记录没有这两项，表里写 `-`。

### 2.6 对照靶子 `tools/compare_targets.py`

```bash
python -I tools/compare_targets.py <目录1> [目录2 …] [--md 文件]
```

读几批记录，按“目录 × 关卡 × 画像 × 变体”分组算数（局数、胜率、超时、用时、等级、清营、阵亡、卡住局数……）。**目录名叫 `round1` 的那一个当基线**，逐项对照 [`docs/plans/pt/04_首轮数据与靶子.md`](../docs/plans/pt/04_首轮数据与靶子.md) 第 2 节的靶子，判断只有四种：达标、偏难、偏易、看不出；别的目录和它并排比。20 局左右的过关率误差大约 ±10 个百分点。只读记录，不改任何文件。

### 2.7 按种子配对 `tools/pair_runs.py`

```bash
python -I tools/pair_runs.py <基线目录> <对照目录> [--md 文件]
```

同一关、同一画像、同一种子的两局一对一对地比：结局怎么变的（胜→负、超时→胜……）、两次都分出胜负的对里哪边快、快多少；“基线超时、这次分出胜负”的局逐局列出。**几关混在一起的用时差中位没有意义**，看小计表里按关卡的那一行。两边每局的时间上限不一样时表头会提醒。

### 2.8 战斗力计算器 `tools/combat_power.py`

```bash
python -I tools/combat_power.py units                              # 每个单位的战力
python -I tools/combat_power.py camps                              # 每个营地的战力
python -I tools/combat_power.py hero hu_archmage                   # 大法师 1 到 10 级，带不带召唤物
python -I tools/combat_power.py hero-vs-camps hu_archmage:5        # 这个等级的英雄单挑每个营地
python -I tools/combat_power.py fight "hu_footman*6,hu_priest*2" "or_grunt*6,or_shaman*2"
python -I tools/combat_power.py hero-vs-camps hu_archmage:6:summons=0
```

队伍写成 `key*数量,key*数量`，英雄写 `hero:<英雄 key>:<等级>[:summons=<n>]`。公式（第一版）：一个兵的战力 = √（有效血量 × 每秒输出），有效血量 = 血量 ×（1 + 0.06 × 护甲）；一队 = √（全队有效血量 × 全队每秒输出）；对打再乘克制表和对面护甲，得分高的赢。公式的来由和拿真实对局试的结果在 [`docs/design/数值实验记录.md`](../docs/design/数值实验记录.md) 3.3 节。

**这是没有标定的第一版：只能看大小和方向，不能当结论。** 拿真实对局试过，大的方向对（小营地打得动、两个大营地英雄单挑打不动），中间一档有的估得太悲观、有的略乐观。系数在 `tools/combat_power.json`，标定以后改那里。

### 2.9 打一架 `tools/arena.gd`

```bash
"$GODOT" --headless --fixed-fps 60 --path . --script res://tools/arena.gd -- --a="hu_footman*3" --b="or_grunt*2" --repeats=5
"$GODOT" --headless --fixed-fps 60 --path . --script res://tools/arena.gd -- --fights=清单.json --out=F:/godot_game/pt_runs/arena/out.json
python -I tools/combat_power.py check F:/godot_game/pt_runs/arena/out.json      # 结果和公式对一下
```

加载一关的地图，把两边的电脑和军队大脑停掉，在离所有东西最远的空地上摆两队兵真打，记下谁赢、剩几个、用了几秒、各挨了多少伤害。**每一次重复换一个布阵**（随机平移、换朝向），所以同一个对阵要打几次才有意义：五五开的局输赢都正常。每架最多 240 秒游戏时间（兵的血厚、打得慢，60 秒常常打不完）。一次进程只加载一关，然后挨个打。

清单是一个 JSON 数组：`[{"a": "hu_footman*3", "b": "or_grunt*2", "repeats": 5}, {"a": "hu_rifleman*2", "b": "or_headhunter*2"}]`（`repeats` 可省略）。队伍写法和计算器一样；**现在只支持普通兵和野怪，不支持英雄**。`--level=` 用哪一关的地图（standard）、`--seed=`、`--seconds=` 每架上限。退出码：0 正常；2 参数错误（一架都不打）；1 引擎报错。每架打一行 `ARENA RESULT: …`，最后一行 `ARENA DONE: n=…`；`--out` 写 JSON。

`check` 按（a, b）分组，列出公式说谁赢、实打几次各赢几次，最后一行是“公式猜对 X / Y”，只算分出胜负的架。实打过的几组（6 架）方向全对：火枪手赢猎头者、5 个步兵赢 1 个食人魔、6 兽族步兵加 2 萨满赢 6 步兵加 2 牧师。**没有做过成规模的标定**（要几百架），公式的系数还是第一版。

### 2.10 清营单挑 `tools/camp_duel.gd`（数值平衡验证用）

2026-12-17 起在试验分支上做的，2026-12-30 随代打工具一起合进主线。**没有规格、没有测试**，这一节是照代码和提交说明写的。它回答的是“某个等级、某套技能的英雄，带着或不带队友的兵，按某种打法能不能清掉某一档的营地”。

```bash
"$GODOT" --headless --fixed-fps 60 --path . --script res://tools/camp_duel.gd -- --hero=hu_archmage --hero-level=1 --camp=camp_normal_light --tactic=amove --repeats=20
python -I tools/duel_batch.py --scenarios tools/duel_scenarios/light_only.json --out F:/godot_game/balance_runs/duels/<实验名> --dry-run   # 去掉 --dry-run 才真跑
python -I tools/duel_judge.py F:/godot_game/balance_runs/duels/<实验名>
python -I tools/duel_sweep.py --scenarios 清单.json --sets 调参组.json --out F:/godot_game/balance_runs/duels/<实验名>
```

加载一关的地图（默认教学关），停掉两边的电脑和军队大脑，在离所有东西最远的一块空地上摆一个真实的营地，英雄按写死的打法（`scripts/dev/duel_pilot.gd`：`amove` 只 A 地板、`amove_skills`、`kite` 风筝、`kite_skills`）去打。每一场从满血满蓝开始、经验冻结、换一个种子和出发方向；每一场打一行 `DUEL RESULT: …`。参数、清单的写法和退出码在 `scripts/dev/duel_runner.gd` 的文件头；`--help=兵种*数量` 给英雄配队友的兵，`--tune 路径=值` 临时改数值、不落盘。

`duel_batch.py` 按英雄配置分组、同时开几个引擎跑一份场景清单（`tools/duel_scenarios/` 里有 `balance_v1.json` 26 个验收场景、`light_only.json`、`medium_only.json`），输出 `duels.json` 和 `summary.md`；`duel_judge.py` 按 2026-12-17 和用户确认的 11 条门槛判达标 / 未达标；`duel_sweep.py` 一组组调参挨个跑、打“哪一组过了哪几条”的对照表。输出放 `F:\godot_game\balance_runs\duels\`。

要注意的：2026-12-17 的基线（306 场，11 条门槛达标 4 条）和“加血加攻”的四档都是 V4-03 换地图以前量的。摆营地的位置是按地图现找的空地，守卫和英雄的数值没变；换地图以后合并时只跑过一场冒烟，基线没有重跑。用户 2026-12-30 说数值先不动、他再想办法。

## 3. 一局记录（JSON）里有什么

对局记录器写的，机器人和真人用同一种格式。缺字段的旧记录按“没有这一项”处理。

- `version`：记录格式版本（现在是 5）。
- `run_meta`：哪一关、种子、画像、英雄、天赋、装备、这一局临时改过的可调数值（`tuning`）、机器人的参数（`bot`）、哪一版代码（`build`，是提交号）、每局上限（`max_minutes`）、标记（`tag`）、谁打的（`source`：bot / human / none）。
- `outcome`：胜负（`result`：victory / defeat / timeout）、用时（`seconds`）、清营数和营地总数、英雄等级、英雄的人头、英雄和友军主基地的血量最低点。
- `camps`：每个营地一条——`id`、位置、第一次靠近的时间（`first_enter_at`）、第一次和守卫交手的时间（`first_fight_at`）、清掉的时间（`t_cleared`）、清掉时英雄的等级和血量、附近阵亡次数。没发生的是 -1。
- `waves`：每一波的预警、出发、撤退、结束时间，波前等级，这段时间的损失。**只有教学关有**：另外两关的敌方是普通电脑，没有固定的波次。
- `levels`（每次升级的时间和等级）、`deaths`（每次阵亡：时间、被谁杀、位置、等多久复活）、`signals`（队友每次接令）、`army`（友军大脑每次切换状态）、`feedback`（战报）。
- `skill_casts`（版本 4 起）：英雄每放一次技能一条。什么时候放的、哪个技能、几级、施法点、放完那一刻英雄的血和蓝；`before` 是放之前英雄周围 350 像素内的敌人、友军、召唤物各几个、血量多少（用的是最多旧 0.25 秒的快照）；之后 6 秒里英雄这边打了多少伤害（`dmg_dealt`，不限于 350 像素内）、英雄挨了多少（`dmg_taken`）、周围敌我各死了几个、英雄有没有阵亡；`after` 是 6 秒后再拍一次的快照。真人放的也记。
- `encounters`（版本 4 起）：两队的普通兵每打一场一条。什么时候开始、打了几秒、哪两边（`ally` / `enemy` / `neutral`，小的叫 a）、参加过的兵力（`start_a`、`start_b`，按兵种数；**中途加入的援军也算在里面**）、结束时各还剩几个（`left_a`、`left_b`）、结果、交火次数。结果 `a` 或 `b` 是一边全灭、另一边有活的；`draw` 是都灭了；`both` 是两边都有活的——**是分开了或者停火了，不是打平**。英雄、召唤物、工人、建筑、野怪都不算。
- `economy`（版本 5 起）：玩家的钱包每变一次一条——什么时候、变了多少（`delta`）、变完有多少（`gold`）。
- `systems`（版本 5 起）：终局时各系统的状态，都是系统自己的快照——`wallet`（钱、收入按来源、花在自己和队友身上各多少）、`inventory`（物品栏 6 格里各是什么）、`loot`（地上的装备、捡过几件）、`shops`（开了哪几家、买了几次卖了几次）、`cards`（拿了哪些技能卡、抽了几次、书）、`techs`（拿了哪些队友科技、还有几份没选）、`expansion`（分矿的状态、投了多少）。
- `checkpoints`（版本 5 起）：每个存档点——什么时候存的、对应哪一波、存的是几分钟时的状态（每一波出发前换一次）。
- `enemy_hero`（版本 5 起）：敌方剑圣第一次出现在场上是什么时候（`first_seen_at`）、每次倒下（`down`：时间、被谁打死的）。倒下的战报也在 `feedback` 里。
- `not_held`（只在这一局出现过“这一波没守住”的面板时才有）：那一刻的情况——哪一波、存档点在几分钟、英雄几级多少血、清营数、钱、卡、科技、装备、双方还有多少兵。机器人现在按「放弃本局」收场，这一局记成败局。
- `time_budget`：英雄打架、赶路、发呆、等复活、回血各多少秒。
- `per_minute`：每分钟英雄的输出、挨打、阵亡、友军损失。
- `damage_taken_by`：英雄被哪种单位打掉多少血。
- `timeline`：每 10 秒一行——英雄的位置、血量、法力、等级、经验，双方的金、木、兵、工人、主基地血量。版本 5 起还有玩家的钱（`gold`）、技能卡数（`cards`）、队友科技数（`techs`）、物品栏里的件数（`items`）、分矿状态（`expansion`）、场上的敌方剑圣（`enemy_hero`：几个、最高血量）。可以画曲线。
- `bot_trace`：机器人每一步在干什么（状态变化、放技能、发信号、放弃营地、三选一；打开了 V3 玩法的开关以后还有选卡、买东西、开矿，见 2.2）。
- `stuck`：连续 120 秒没进展（没清营、没升级）的时段。
- `wall_seconds`：真实用时，**唯一和机器快慢有关的数**，比对两局时忽略。

时间都是游戏内的秒数。同一个种子、同一套参数，两次运行的记录除 `wall_seconds` 和 `run_meta.build` 外完全一样。

## 4. 数据放在哪

| 位置 | 放什么 |
|---|---|
| `F:\godot_game\pt_runs\<实验名>\` | **完整版**：每一局的记录、每局的控制台输出、清单、汇总表。**一份记录、一份日志都不删。**（这是本机的约定；换机器就换成别的非 C 盘路径，工具不认路径，只认目录） |
| `docs/experiments/<实验名>\` | 进版本库的副本（记录、清单、汇总表；不带控制台输出；目录里有一个空的 `.gdignore`，不然引擎会把几百个 JSON 当资源导入） |
| `F:\godot_game\pt_runs\README.md` | 数据的总索引（在仓库外） |
| [`docs/design/数值实验记录.md`](../docs/design/数值实验记录.md) | 每一轮实验的结论：跑法、总表、对照靶子、值得追的线索、不下结论的；用户提的要靠数据回答的问题也记在这里 |

已有的数据：

| 目录 | 是什么 | 局数 | 哪一版代码 | 每局上限 |
|---|---|---|---|
| `round1` | 基线：3 关 × 3 画像 × 20 个种子 | 180 | `0710a3c` | 15 分钟 |
| `round1_noplayer` | 没有玩家（英雄站着不动） | 15 | `0710a3c` | 15 分钟 |
| `round1_nosignal` | 熟练画像但不点名营地 | 60 | `0710a3c` | 15 分钟 |
| `m20` | 和基线同一批种子，上限放到 20 分钟 | 180 | `aaca7c3` | 20 分钟 |

每个目录里有：记录、`manifest.json`、`summary.md`；`round1` 和 `m20` 还有 `targets.md`（对照靶子、并排比），`m20` 有 `pairs.md`（和基线按种子配对）。

读这批数据时要知道的四件事：

- `round1` 三组的标准关和 Boss 关**没有** `first_fight_at`（当时记录器的毛病，已修），这两关只能用清掉用时；`m20` 起三关都有。
- 靶子表是代定的，等用户确认。
- 15 分钟的上限会截掉一些“再打一会儿就能赢”的局：同一批种子放到 20 分钟，标准关普通画像从 40% 胜变成 90%。读 `round1` 的过关率时要记得这一点。
- 这四批数据是 **V3 之前的游戏**（V3 的玩法 2026-12-15 合进来，营地的名字和布局、英雄等级、时间轴都变了），只能当历史参考；`compare_targets.py` 里写死的基线目录名 `round1` 指的是它们，新基线跑出来以后要改。
- V4-03（2026-12-27）把地图放大一倍、营地翻倍以后，2026-12-15 那十八局（在 F 盘 `pt_runs\_status\20261215\`）也是旧地图上的了。合并时只把机器人的路线和用例改成新地图，没有重跑基线。

## 5. 规矩（AI 也要守）

1. **不改玩法。** 测试工具只新增文件；游戏代码里唯一改到的现有文件是 `scripts/systems/main.gd`（挂记录器的 8 行）。不动 `data/tuning.json`，不往 `data/tuning_catalog.json` 里登记机器人的参数。要长期保留某个数值，由人在调数值页面里填、点保存。
2. **不写 C 盘。** 输出、日志、临时文件都放 F 盘。引擎自己的 `user://` 目录在 C 盘，那是引擎的固定行为，工具不往那里写大文件。
3. **数据只增不删。** 实验目录里已有的记录不覆盖（批量跑器会挡）；要接着跑用 `--resume`。
4. **不写玩家的真存档。** 启动器会把存档路径指到别的文件，测试也一样。局内存档（每一波出发前游戏会往 `user://` 写一份）也一样：启动器、打一架、测试都把它的目录指到自己的测试目录。
5. **跑批量的期间不改工程代码、不提交。** 每一局记录里的 `build` 是开跑那一刻的提交号，中途改代码会让同一批的记录对不上。
6. **计时一律用 `GameClock.now`**；工具自己用 `RandomNumberGenerator.new()`，不碰 `World.rng`。
7. **改了三关共用的工具（记录器、机器人、启动器），至少在教学关和标准关各验一遍。** 两关的敌人是两种（教学关是脚本化的波次，另外两关是普通电脑加按时间出兵），各代表一半情况。营地以前也是两种（新式、老式），V3-03 起三关一样。
8. **改了代码就跑 `tools/verify.bat`**，最后一行必须是 `[verify] ALL PASSED`；再三关各跑一次 12 分钟模拟，日志里要有 `SIM RESULT: PASS`（只看退出码不够）。具体命令见 `AGENTS.md`。
9. 这批工具 2026-12-30 已经合进主线（用户定的，[回执 73](../docs/plans/PROGRESS.md)），以前一直在分支上。`docs/experiments/` 里的四批数据是 V3 以前的游戏跑的，2026-12-15 的十八局是 V4-03 换地图以前跑的，都只能当历史参考；换地图以后的基线还没有跑。
10. 报告里的每个数都要能指到哪张表、哪几局；百分比和“段内”这类口径要写明是怎么算的。

## 6. 其它工具（不属于测试工具）

| 文件 | 干什么 |
|---|---|
| `verify.bat` | 一键验证：导入、脚本检查、全部测试、界面越界检查。退出码 0 是通过 |
| `tune.bat`、`tune_server.gd`、`tuning_page.html` | 调数值页面。怎么用见 `docs/调数值手册.md` |
| `copy_assets.gd` | 复制贴图。新增贴图以后跑一次 |
| `make_sfx.py` | 生成占位音效 |
| `screenshot.gd` | 存一张截图（改了显示必须存图看） |
| `import_wc3_data.py` | 从 War3 的资料导入数值表 |

这些都写在 `AGENTS.md` 的“常用命令”里，以它为准。

## 7. 容易踩的坑

- **判断模拟过没过，看日志里有没有 `SIM RESULT: PASS` 这一行，不能只看退出码。** 引擎的控制台包装进程偶尔会丢掉退出前最后一段输出；退出码不受影响。自己写的入口脚本退出前多等 15 帧。
- 带解析错误的入口脚本不会自己退出，要用超时，并按命令行认出自己开的引擎进程手动结束。**不是自己开的 Godot 进程不要动。**
- 用 `--script` 启动的入口脚本，编译时拿不到全局单例和全局类名：入口只负责等一帧再 `load()` 逻辑，逻辑放另一个文件。
- 汇总里被取消的波，波前等级记 0；那是“这波没打起来”，不是数据坏了。
- 靶子里“看不出”的格子是局数不够（20 局误差约 ±10 个百分点），要加种子或做扫描才能下结论。
- 更多见 [`docs/plans/pt/05_运行手册.md`](../docs/plans/pt/05_运行手册.md) 第 7 节和 [`docs/plans/pt/00_总览.md`](../docs/plans/pt/00_总览.md) 3.1。
