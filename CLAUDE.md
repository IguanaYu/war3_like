# war3_like：执行 AI 入口

War3 风格的 2D 单机游戏，Godot 4.6.1。这个文件夹里的游戏代码由执行 AI（你）按 `docs/plans/` 的规格逐步实现。每份规格里的代码和测试都在一个临时工程里实际跑通过，照着做就能得到同样的结果。

## 开工前按顺序读

1. 本文件。
2. `docs/plans/00_实施总纲.md`：架构、编码规范、工作流程、验证命令。**每条规范背后都有一次真实的报错**，不要跳过。
3. 你领到的那份 PR 规格，以及 `docs/plans/PROGRESS.md` 里上一个 PR 的回执。
4. 只有需要设计背景时才看：`docs/decisions/D1_首版范围.md`（范围是怎么定的）、`docs/research/War3玩法清单与取舍.md`（War3 的规则和数值）。

PR0 到 PR9 的规格都已就绪，请按顺序做（每份规格的"修改的文件"是相对上一个 PR 的整文件替换）。**PR4 开头的 4.0 是对 PR0 一个显示问题的修复（地面盖住了所有单位），做到 PR4 时务必先做。** PR7 起启动画面是标题（`scenes/shell.tscn`），关卡场景是 `scenes/main.tscn`。

**V5：大法师技能联动卡（2026-12-27 起，当天 01 到 04 四步都做完了）。** 设计在 `docs/design/大法师技能联动卡设计.md`（2026-12-25 和用户聊了四轮定的：给大法师加 16 张“联动卡”，每张只做一件小事、卡和卡之间自己触发组合；卡归“触发方”的技能；己方占领的据点变成一座建筑当群体传送的落点）。用户 2026-12-26 让重起了卡名、给每张卡加了选择时给玩家看的描述，2026-12-27 说“然后先把这些功能做进去吧”，所以 V4-03 起暂停，做完 V5 再回去。V5 的规格在 `docs/plans/v5/`：先读 `00_总览.md`，01 到 04（规则与暴风雪五张、水元素六张、光环两张、据点建筑与传送三张）都已做完，回执 66 到 69；以后改联动卡先读这四份规格。规矩和 V4 一样：**不附整文件代码**，实现按总纲第 9 节的编码规范写；测试放 `tests/cases/v5_NN/`，只跑这一步用 `tools\verify.bat v5_NN`；每一步的收尾是全部验证、三关模拟、反向检查、泄漏检查、截图（改了显示才要）、回执、提交、打标签 `v5-NN`、推送，**每做完一步向用户报告一次**。V5 是在独立的 worktree `F:\godot_game\rts_war3-v5`（分支 `v5`）上做的，四步 2026-12-27 做完、都在主线里；那个 worktree 2026-12-30 清理时删了，分支 `v5` 留着。`F:\godot_game\rts_war3-v4`（分支 `v4`）里 2026-12-27 查到 25 个文件没提交（另一个会话 12-18 把 V4-03 做到一半留下的），就是 V4-03 的那一份，已经原样搬到了 `v4b` 上做完；那个 worktree 2026-12-30 清理时删了（删以前那 25 个文件的 diff 备份在 `F:\godot_game\backups\rts_war3-v4_uncommitted_2026-12-30\`），分支 `v4` 留着。派活时写明工作目录，因为速查索引里默认写的是主目录。

**V4（2026-12-17 起；01 到 08 八步都做完了，2027-01-02 收尾）。** PR0 到 PR10、V2 的六份、调数值页面、V3 的 23 步都已完成。V4 是用户 2026-12-17 试玩后提的八件事（敌人驻军被打要还手、敌人要塞、地图放大、队友的矿和农民、装备重复买、消耗品、中立建筑升级、雇佣兵刷新），规格在 `docs/plans/v4/`：先读 `00_总览.md`，再按编号做 01 到 08，每份末尾有“派活顺序和验证”。规格是做到哪一步写到哪一步的。和 V3 一样**不附整文件代码**（给的是固定数据、函数签名、行为规则和验收用例），实现按总纲第 9 节的编码规范写。测试放 `tests/cases/v4_NN/`，只跑这一步用 `tools\verify.bat v4_NN`。每一步的收尾和 PR 一样：全部验证、三关模拟、反向检查、泄漏检查、截图（改了显示才要）、回执、提交、打标签 `v4-NN`、推送，**每做完一步向用户报告一次**。**V4 在独立的 worktree 里做**（用户 2026-12-06 要求）：V4-02 的目录是 `F:\godot_game\rts_war3-v4`（分支 `v4`，worktree 2026-12-30 已删）；**V4-03 起在 `F:\godot_game\rts_war3-v4b`（分支 `v4b`）**（V4-04 到 V4-08 也是在这里做的），主目录的 `main` 跟着 `v4b` 走。换目录的原因：`rts_war3-v4` 里另一个会话 2026-12-18 把 V4-03 做到一半留下了 25 个没提交的文件，2026-12-27 用户决定接着用——从 `main` 开新分支，把它们原样拷过去（两边的 `git diff` 逐字节相同）再做完。V4-01 是在 `F:\godot_game\rts_war3-v3`（分支 `v3`）上做的；那里另一个会话 2026-12-17 晚上接着做了界面改版 **V3-23 战场视区与紧凑底栏**（整个界面收进 128 高的底栏：小地图、英雄、指令和商店按钮都在底栏里，商店、三选一、查看卡、详情开在底栏右半边、不盖战场，左上角空着，镜头和小地图按战场矩形算；它推翻了 V3-22 的布局。规格 `docs/plans/v3/23_战场视区.md`，用例 `tests/cases/battle_view/`，底栏高度在 `scripts/ui/ui_theme.gd` 的 `HUD_HEIGHT`，战场矩形在 `scripts/systems/game_camera.gd` 的 `view_rect()`），2026-12-30 用户定了先合并，已经合进主线（回执 71）。**现在界面以 V3-23 为准**，V3-22 规格里的坐标表和常驻清单只留作记录。用户 2026-12-30 还定了留给后面的几件：V4-04 做要塞时一起把“挨打还手”推广到敌方的战斗兵（已做，波次里的兵和电脑养的兵都会了，友军的兵没动）；V4-07 做中立建筑升级时给营地旗帜做样子和查看卡，不加别的效果（已做，回执 77）；V4-08 做雇佣兵随机刷新和有限库存（已做，回执 78）；营地翻倍以后的奖励先不动；山丘之王的金卡先不照联动卡的思路重做，以后再聊。派活时写明工作目录，因为本文件和速查索引里默认写的是主目录。截图和验证日志放 F 盘（C 盘快满了）。做到哪一步了看 `docs/plans/PROGRESS.md` 文末。V3 的规格还在 `docs/plans/v3/`，做 V4 时要查 V3 的规则去那里找。


## 速查（用户问玩法、内容、数值，或者“某个东西在哪”时）

先读这三份，不用从头翻规格和代码：

1. `docs/速查索引.md`：想查什么 → 哪份文档、哪个数据表、哪段代码、哪个测试。本机实际可用的路径和命令也以它为准。
2. `docs/design/玩法与内容清单.md`：当前全部玩法内容和数值，按提交号标注版本。
3. `docs/调数值手册.md`：怎么用调数值页面、能调什么、新功能怎么加可调数值、改了之后要更新哪里。

## 项目事实

| 项 | 内容 |
|---|---|
| 引擎 | `E:\godot\tools\godot461\Godot_v4.6.1-stable_win64_console.exe`（4.6.1 stable，带控制台输出，可以无头运行） |
| 画面 | 纯 2D，`gl_compatibility`，1280×720，`canvas_items` 拉伸，逻辑每秒 60 个物理帧 |
| 玩法 | 单机 PVE 关卡。玩家只控一个英雄；基地、经济、造兵归 AI 队友（人族）；敌方是兽族 AI |
| 数值来源 | War3 官方数值，从 `E:\godot\blender\warcraft3\research` 导入（只读，不要改） |
| 美术来源 | `E:\godot\blender\warcraft3\renders\singles` 里 512×512 的透明渲染图，首版当占位（只读，不要改） |
| 旧工程 | `E:\godot\rts\godot_rts_start`：以前做的 RTS，只用来借鉴思路，不复制代码 |
| 界面校验插件 | `E:\godot\rts\godot-ui-safety`（MIT）：PR7 把它的 5 个文件复制进 `addons\ui_safety\`，原样用，不要改 |
| 存档 | `user://war3_like_save.json`（功勋、进度、养成）。测试里把它指到别的文件，别写玩家的真存档。局内存档（V3-19）是 `user://war3_like_level_<关卡 key>.json`，每一关一个：测试入口和界面检查已经把它的目录统一指到测试目录，仓库外的截图脚本要把 `LevelSave.dir` 指到别处 |
| 调数值 | 网页：游戏里按 F8，游戏没开时双击 `tools\tune.bat`。改动存 `data/tuning.json`，能调哪些在 `data/tuning_catalog.json`。怎么用、怎么维护见 `docs/调数值手册.md`；设计见 `docs/design/数值调整方案.md` |

## 常用命令

命令都在工程根目录 `E:\godot\war3_like` 下执行。下表的 `GODOT` 指 `E:\godot\tools\godot461\Godot_v4.6.1-stable_win64_console.exe`。`tools\verify.bat` 和 `tools\tune.bat` 会先用环境变量 `GODOT`；没设就用这个路径；这个路径不存在时，再用 `E:\godot\Godot_v4.6.1-stable_win64_console.exe`。

| 做什么 | PowerShell / cmd | Git Bash |
|---|---|---|
| 一键验证：导入、脚本检查、全部测试、界面越界检查（PR7 起四步） | `tools\verify.bat` | `cmd //c "tools\verify.bat"` |
| 只跑某个 PR 的测试（调数值相关的用 `tuning`） | `tools\verify.bat pr2` | `cmd //c "tools\verify.bat pr2"` |
| 打开调数值页面（游戏没开时；改的是下次启动用的数值） | `tools\tune.bat` | `cmd //c "tools\tune.bat"` |
| 带窗口运行游戏（PR7 起从标题画面开始；调数值页面同时在后台启动，按 F8 打开） | `"GODOT" --path .` | `"/e/godot/tools/godot461/Godot_v4.6.1-stable_win64_console.exe" --path .` |
| 12 分钟双 AI 模拟，加速跑（PR2 起） | `"GODOT" --headless --fixed-fps 60 --path . res://scenes/dev/sim_ai_vs_ai.tscn -- --minutes=12` | 同左，路径换成 Git Bash 写法 |
| 指定关卡的模拟（PR7 起：`tutorial` / `standard` / `boss`） | 同上加 `--level=boss` | 同左 |
| 带窗口观看模拟，真实速度 | `"GODOT" --path . res://scenes/dev/sim_ai_vs_ai.tscn -- --minutes=12` | 同上 |
| 存一张截图（PR4 起；看画面用，不要加 `--headless`） | `"GODOT" --path . --script res://tools/screenshot.gd -- --out=C:/temp/x.png --seconds=3` | 同左 |
| 复制贴图（PR0 起，每次新增贴图之后） | `"GODOT" --headless --path . --script res://tools/copy_assets.gd` | 同左 |
| 生成占位音效（PR9 起） | `python -I tools\make_sfx.py` | `python -I tools/make_sfx.py` |
| 只做导入 | `"GODOT" --headless --path . --import --quit` | 同上 |
| 提交之后推送到 GitHub（规矩 6） | `git -c "url.git@github.com:.insteadOf=https://github.com/" push origin main --tags` | 同左 |

验证以**退出码**为准：0 是通过，非 0 是失败。PR4 起 `verify.bat` 的退出码已经包含"测试期间的引擎报错"，PR7 起还包含界面越界检查；12 分钟模拟不抓报错，跑完要搜一下输出里有没有 `SCRIPT ERROR` 或 `ERROR:` 开头的行。模拟命令最好加超时：场景脚本有解析错误时它不会自己退出（`timeout` 只杀包装进程，引擎进程会留下来，要按命令行认出来手动结束）。

**推送**（规矩 6）：远程地址是 HTTPS，本机没存它的登录凭据，直接 `git push` 会卡住或者要求登录。上表最后那条命令让这一次推送改走 SSH（本机的密钥已经登记在 GitHub 上），不改任何配置；`--tags` 把新打的标签一起推上去，没有新标签时它不起作用。只推自己验证过、写了回执的提交：不强推，不改写历史；工作区里不是自己改的文件不要加进提交。到 GitHub 的网络偶尔会卡住，等一会儿再试一次。

## 测试工具（PT）：让 AI 替玩家打游戏、把对局记成数据

**要过关率、用时、每个营地的表现这类数据，或者要算战斗力时，先读 [`tools/README.md`](tools/README.md)**：每个工具干什么、命令怎么敲、记录里每个字段的含义、数据放在哪、要守什么规矩，都在那一个文件里。最常用的三条（都在工程根目录）：

| 做什么 | 命令 |
|---|---|
| 让机器人打一局并存记录 | `"GODOT" --headless --fixed-fps 60 --path . --script res://tools/play_one.gd -- --level=tutorial --profile=expert --seed=20261128 --out=F:/.../one.json` |
| 一次跑一批 | `python -I tools/run_batch.py --out F:/godot_game/pt_runs/<实验名> [参数]`（先加 `--dry-run` 看计划） |
| 分析 | `tools/summarize_runs.py` 汇总表、`tools/compare_targets.py` 对照靶子、`tools/pair_runs.py` 按种子配对、`tools/combat_power.py` 战斗力、`tools/arena.gd` 让两队兵真打一架 |

测试工具不改玩法；输出放 F 盘的 `F:\godot_game\pt_runs\`，数据只增不删；跑批量的期间不改代码、不提交。规格在 `docs/plans/pt/`（先读 `00_总览.md`），已有的数据和结论在 `docs/experiments/` 和 `docs/design/数值实验记录.md`。清营单挑（`tools/camp_duel.gd`，数值平衡验证用）的用法在 README 的 2.10。这套工具 2026-12-30 从分支合进主线（回执 73）；已有的数据都是换地图以前跑的，换地图以后的基线还没有跑。

## 硬规矩

1. **每个 PR 结束时必须同时满足**：`tools\verify.bat` 全过；PR2 起还要跑一次 12 分钟模拟并得到 `SIM RESULT: PASS`（PR7 起三个关卡各跑一次）；控制台里没有 `SCRIPT ERROR` 或 `ERROR:` 开头的行。
2. **代码原样录入**。规格里的代码是验证过的。Tab 缩进、空行、标点都照抄。想改要有理由，并记进 `PROGRESS.md` 的"偏离"栏。
3. **新增、删除、重命名脚本、贴图、场景之后，先跑一次导入**，再跑别的。否则 `class_name` 的类型找不到、贴图加载不了。**主目录 `pull` 或者快进以后、开游戏之前也先跑一次导入**（2026-12-30 用户定的）：导入缓存不在 git 里，主目录 2026-12-12 拉进 86 笔提交以后没人导入，12-15 用户试玩时整个界面没了、ESC 没反应（`hud.gd` 解析失败），跑一次导入就好。
4. **计时一律用 `GameClock.now`**，不要用 `Time.get_ticks_msec()` 或全局帧号。
5. **测试要能复现**：`setup()` 里固定 `World.rng.seed`；低频逻辑用节点自己的帧计数，不用 `Engine.get_physics_frames()`。
6. 不要动两个参考资料文件夹；提交信息不加 Co-Authored-By。工程根目录已按用户要求初始化 git（2026-11-29）：**每个 PR 验收通过、回执写完后，提交一次并打 `prN` 标签**（如 `pr1`）；做大的中间改动也可以先提交 WIP；不要重写历史。规格文档（`docs\`、`AGENTS.md`）偶尔会被计划作者更新，提交时一并带上就行。**提交之后要推送到 GitHub：改了就推，不要等用户来催**（2026-12-06 用户要求）。怎么推见常用命令表下面"推送"那一段。
7. 做界面之前先读总纲第 13 节的 UI 规则。
8. 规格没写到的地方，选最简单的做法，并记进 `PROGRESS.md` 的"偏离与待定"，不要停下来等。
9. **改了显示（贴图、颜色、图层、界面）必须存截图看**。无头测试对"东西被盖住了""跑到屏幕外了"一无所知。
10. **不要改 `PROGRESS.md` 里别人写的回执**，只在文末追加自己的。
11. **新功能的玩法数值写进 `data/` 的数据表，不要写死在脚本里；要给人调的在 `data/tuning_catalog.json` 登记**（名字、分组、单位、范围、什么时候生效）。登记前想清楚这个数是"用到时才去读"还是"开局 / 生成时抄了一份"：后者要么写 `refresh_from_data()`，要么标 `restart`，不能标错。`data/tuning.json` 是用页面存下来的调参结果：规格没写就不要动它，也不要拿它当默认值去改。怎么判断、检查清单见 `docs/design/数值调整方案.md` 第 4、7 节。**改了能调的数值（新增、删除、改名、换分组、生效时机变了），要同步更新 `docs/调数值手册.md`**：手册开头的数字和"能调什么"的表有测试把关，不更新的话 `tools\verify.bat` 会失败，并写出正确的数字。

## 完成一个 PR

1. 读规格和上一个 PR 的回执。
2. 按"文件清单"建文件或整文件替换。
3. 按规格"操作步骤"和"验证"两节跑命令，对照预期输出。
4. 做规格里"需要人眼确认"的部分：带窗口运行；看不了窗口就用截图工具存图，把图片路径报给用户。
5. 逐条核对"验收清单"。
6. 在 `docs/plans/PROGRESS.md` 追加回执：做了什么、验证输出、偏离、留给后面的问题。

## 执行计划时的分工（2026-12-06 起，用户要求）

主对话（GLM-5.4）负责**拆任务、追踪进度、代码审查、写回执、提交**；具体开发派给子智能体 **`plan-dev`**（固定用 GLM-5.3-Flash，定义在 `.zcode/agents/plan-dev.md`，工程级；`.zcode/` 不进版本库，是本机配置）。**用户 2027-01-01 重新要求这样分工**，当天用用量记录验证过：子会话的 `agent` 是 `zcode-plan-dev`、`model_id` 是 `GLM-5.3-Flash`。V4-06 起开发派给它。

1. **一次派一小块。** 派活时写明：工作目录（`F:\godot_game\rts_war3-v4b`——子智能体的 cwd 跟着会话，是主目录 `E:\godot\war3_like`，不写明它会在主目录里改）、规格文件和章节、要改的文件范围、要跑的验证命令、什么算完成。一个 PR 或一个 V2 条目分几次派，不要一次派一整份大规格。
2. **派出去期间，主对话不要同时改同一批文件。**
3. **它的报告只当线索，要自己核对。** 看 `git status --short` 和 `git diff`，逐条核对报告里的命令、退出码、关键输出；提交前自己把四步验证重跑一遍。本机直接跑 `tools\verify.bat` 就行（它找不到旧机器的引擎路径时，会自动改用本机的）；四条单独的命令见 `docs/速查索引.md` 第 6 节。
4. **它不提交、不写回执。** 审查通过后，主对话在 `PROGRESS.md` 追加回执，再做提交和打标签。
5. **它报告卡住时，主对话接手诊断**，不要原样再派一次。拆任务、审查、需要判断力的决定留在主对话。

## 出问题时

- 有 `SCRIPT ERROR`：先修**最上面**那个，后面的多半是它连带的。
- 控制台每秒刷几十条 `Invalid type in function '…' … (previously freed)`，单位呆住不还手：带类型的参数收到了已经释放的对象，函数体进不去，清理代码永远跑不到（总纲 9.7 第 22 条）。PR3 状态下单位自己拆掉建筑后必现，`scripts/units/unit.gd` 按 PR4 规格替换后就没了。
- 测试时过时不过：多半是随机性，检查种子和帧计数（硬规矩 5）。
- 单位挤成一团不动：看 `scripts/units/unit.gd` 开头关于"卡住处理"的说明。
- 模拟跑得极慢：几乎都是因为控制台在刷报错，先修报错。
- 模拟一直不结束：`sim_ai_vs_ai.gd` 多半有解析错误，场景没了脚本就不会退出。先跑脚本检查，再把留下的引擎进程结束掉。
- 界面检查报越界或重叠：游戏里按 F3 把所有控件的框画出来（红越界、黄重叠、蓝太小），对照输出里的节点路径找。
- 界面在测试里排得乱七八糟：无头模式的窗口不是 1280×720，要先设 `root.size`（PR7 易错点 1）。
- 退出时报"resources still in use"：多半是测试里覆盖了 `teardown()` 却没调 `super.teardown()`，或者把场景树暂停了没解除。
- 想看 AI 在干什么：模拟命令加 `--verbose`，会打印每次建造、研究、升级和军队的状态切换。
- 看不到单位、或者东西被盖住了：存一张截图，先查 `z_index`（地面 -10、营地 -5、营地装饰 -4、旗帜 -3、单位 0、特效 2 到 4）。
- 战场被界面盖住：V3-23 起战斗 HUD 保持在底栏。先看 `game_camera.gd` 的战场矩形与 `hud.gd` 的底栏位置是否一致，再查上下文区域的开合和裁剪。规格见 [V3-23](docs/plans/v3/23_战场视区.md)。
- 敌人的驻军被打了不还手、追得太远或太近：驻军只在两种情况下动——兽族的建筑挨打（援护半径 `garrison.call_px`，V3-21）、驻军自己挨打（追击半径 `garrison.chase_px`，V4-01），两个数都在 `data/constants.json`，调数值页面“规则参数 → 守军援护”能改、立刻生效。平时的索敌范围很小（前哨 128），没被打到就不动。规则在 `scripts/ai/enemy_wave_controller.gd`，跑 `tools\verify.bat v4_01`。
- 波次里的兵、电脑养的兽族兵被下了暴风雪不还手，或者撤退中的兵回头了：V4-04 起兽族的战斗兵挨打也还手——圈心是它挨打时站的地方，援护圈（420）里的普通兵和驻军都去打攻击者，追击半径还是 `garrison.chase_px`（800），没有新的可调项；正在赶路的（普通移动：撤退中的波次、回营的部队）和苦工不叫，**友军的兵挨打不还手是已知的**。放弃以后普通兵停在原地、划掉记录，波次导演下一拍让它接着走路线。都在 `scripts/ai/enemy_wave_controller.gd` 的 `_on_unit_damaged()`、`_call_fighters()`、`_is_fighter()`、`_update_defenses()`，跑 `tools\verify.bat v4_04`。
- 敌方基地的样子、三座前哨在哪、哪一波从哪座前哨出发、拆了以后改走哪条路：都在 `data/levels.json` 各关的 `enemy_layout`（`structures`、`garrisons`、`routes`、`waves`），三关一样；三座前哨的建筑数据在 `data/pve_structures.json`（都标 `is_outpost`，小地图上按它画菱形）。规矩在 `tests/cases/v4_04/`（三道防线、驻军的账、人口够最大的一波、四条路线的长度和可达、营地圈不压路、拆了改道、小地图上三座都画菱形），跑 `tools\verify.bat v4_04`。要挪建筑先搭一关看搭不搭得起来（`LevelBuilder.build_level` 的校验：占地不重叠、入口和路点通、主堡撤退点空、人口够），再跑用例；规格 [V4-04](docs/plans/v4/04_要塞和前哨.md)。
- 敌方电脑的 `--verbose` 日志里隔 30 秒一行“找不到地方建 兽人地堡”：要塞把大厅周围 520 像素塞满了，它的兵养到上限以后造房规则每次思考都触发，找不到工地。预期行为（兵数够上限、模拟照样 PASS），报告已经是 30 秒一次；要让它继续补地堡得放宽 `faction_ai.gd` 的 `_find_site()` 的范围或者在要塞周围留空地，V4-04 没动。
- 联动卡抽不到，或者效果没触发：效果用到另一个技能的卡，那个技能学了才进池（卡上的 `requires`；V5-04 起可以写几个，学会任意一个就进池）；玩家放出去的暴风雪才触发暴雪唤潮，别的卡免费放出来的不触发。效果都在 `scripts/skills/skill_links.gd`，钩子在 `scripts/units/hero.gd` 的 `cast_skill()` 末尾、`_on_unit_died()`、`_tick_summon_links()`、`_on_unit_spell_cast()` 和 `scripts/skills/skill_effects.gd` 的 `blizzard_wave()`、`spawn_summon_unit()`、`_mass_teleport()` 末尾（传送落地）。规格 [V5 总览](docs/plans/v5/00_总览.md)，跑 `tools\verify.bat v5_01`。
- 水元素不嘲讽、敌人突然转头去打水元素、水元素没了没放暴风雪：嘲讽在 `scripts/skills/skill_links.gd` 的 `on_summon_taunt_ready()` 和 `scripts/units/unit.gd` 的 `apply_taunt()`、`_tick_taunt()`（身边 250 像素内没有敌人不放；正在回巢的营地守卫不吃嘲讽）；冰消雪崩在 `on_unit_died()`（英雄听着 `World.unit_died`，英雄倒下、暴风雪没学时不放）。规格 [V5-02](docs/plans/v5/02_水元素六张.md)，跑 `tools\verify.bat v5_02`。
- 牧师加血时身边没冒小水元素、队友的法术没有免费再放一次（紫罗兰之门、法术回响）：先看那个队友在不在光环里（`scripts/units/hero.gd` 的 `aura_covers()`：要学了辉煌光环、英雄没倒下、同阵营、在光环现在的半径里），再看是不是还在 15 秒的间隔里（单位身上的 `link_gate_ready_at`、`link_echo_ready_at`）。事件在 `scripts/units/autocast.gd`（自动施法放成了发 `World.unit_spell_cast`），效果在 `scripts/skills/skill_links.gd` 的 `on_ally_spell_cast()`，回响用的 `force_cast()` 不花蓝、不发事件。紫罗兰之门要学了召唤水元素才进池。规格 [V5-03](docs/plans/v5/03_光环两张.md)，跑 `tools\verify.bat v5_03`。
- 传送落地没放暴风雪、传送以后技能还要等冷却、不能落在任意位置（风雪随行、时间扭曲、天涯咫尺）：钩子在 `scripts/skills/skill_effects.gd` 的 `_mass_teleport()` 末尾，效果在 `scripts/skills/skill_links.gd` 的 `on_teleport()`；时间扭曲的窗口看 `scripts/units/hero.gd` 的 `warp_open()`（读档以后清零）；天涯咫尺是开关 `free_landing`，落点在 `hero.gd` 的 `_target_reason()`、`scripts/systems/hero_command.gd` 的 `_confirm_aim()`。清掉的据点传不过去：己方清掉的据点中心有一面营地旗帜（标记建筑，`scripts/core/world.gd` 的 `spawn_camp_flag()`、`ensure_camp_flags()`；点中心 72 像素以内都算），敌方清掉的不出。旗子是营地自己画的，样子在 `scripts/systems/camp.gd` 的 `_draw_flag()`（V4-07 重画）。规格 [V5-04](docs/plans/v5/04_据点建筑与传送三张.md)，跑 `tools\verify.bat v5_04`。
- 营地压到敌军路线、伸到右半边、分档乱了，或者挪了营地以后哪条用例红了：营地、路线、预留地的位置都在 `data/levels.json`（地图 5120×3840，V4-03 起），规矩在 `tests/cases/v4_03/`（圈不出左半边、两两至少 400 像素、圈边离路线至少 48 像素、由近到远越来越重），跑 `tools\verify.bat v4_03`；规格 [V4-03](docs/plans/v4/03_地图放大.md)。V4-04 起营地圈的检查连四条路线一起查（`north_road`、`south_road` 从前哨出来往中路前哨汇），挪前哨或者路点以后跑 `tools\verify.bat v4_04`。
- 选关画面写着“存档读不了：存档版本不符（档 4，游戏 5）”：V4-08 给商店加了雇佣兵营地的随机库存（以前 V4-06 给物品栏的每一格加药水数量是“档 3，游戏 4”、V4-04 换敌方布局是“档 2，游戏 3”、V4-03 换地图是“档 1，游戏 2”），老格式的局内存档不作数，预期行为，从头开始就行。以后再改地图、敌方的建筑或者存档里存的格式，记得把 `data/constants.json` 的 `save.version` 加 1。
- 货架上没有药水、买不了药水、点了格子没反应、满了喝不下去：药水在 `data/equipment.json` 里（`kind` 是 `consumable`），和装备抢物品栏的 6 个格子，同一种叠一格、一格 5 个。货架那一行不看威名等级（V4-07），只看钱和放不放得进（`hero.items.can_add()`）；点格子用掉一个，满了提示“血是满的 / 蓝是满的”、数量不少（`can_use_at()`）。都在 `scripts/units/hero_items.gd` 和 `scripts/systems/shops.gd`，跑 `tools\verify.bat v4_06`。
- 货架上没有功能 / 流派装备、某套雇佣兵、某档的科技，或者威名不涨、不升级：三家商店的货架从 V4-07 起看“威名”的等级（1 轻档、2 中档、3 重档），清掉商店营只管开门。威名 = 友军清掉的营地的清营经验之和 + 已过整分钟数 × 每分钟的数（`data/constants.json` 的 `neutral_progress`，调数值页面“野怪与营地 → 中立建筑等级”），达到全图营地经验的 25% / 60% 升 2 / 3 级，每次现算。都在 `scripts/systems/shops.gd` 的 `neutral_xp()`、`neutral_level()`、`level_tier()`，跑 `tools\verify.bat v4_07`。清了营没升级多半是还没到门槛：抽屉标题悬停能看到还差多少。若抽屉开着时没刷新，检查 `hud.gd` 的 `_sync_shop_progress()`。左键点选己方商店营可查看等级和传送说明。
- 用例里按英雄的位置挑屏幕上的落点，挑不到：镜头不自动跟英雄，英雄被 `teleport_to()` 挪走以后镜头还在原地。按镜头算落点（`get_screen_center_position()`），自己再核一遍在不在屏内、在不在面板上（`v3_08` 的 `test_drawer_does_not_block_world_click`）。
- 调数值页面打不开：带窗口运行时看控制台有没有 `TUNING PAGE:` 这一行。没有就是无头运行、导出版，或者加了 `--tuning=off`；端口被占会往后挪，网址以打印出来的为准。
- 页面改了数值，游戏里没变：先看那一项标的是不是"重开本局生效"。标着"立刻生效"却没变，多半是那个系统开局时抄了一份、又没有 `refresh_from_data()`，按 `docs/design/数值调整方案.md` 第 4 节处理。
- 规格把数据文件整份替换之后，控制台出现 `TUNING: … 不在可调目录里，忽略了`，或者页面提示"底表已变"：是玩家以前用页面保存过的旧路径，预期行为，不用修。
- 测试报手册里的数字过期（`test_manual_numbers_are_current`）：改了可调目录却没改 `docs/调数值手册.md`。测试会把正确的数字打出来，照着填，"最后核对"的日期一起改。
- 想知道更多调试手段：总纲第 12 节。
