# war3_like 文档索引

游戏代码按 `docs/plans/` 里的规格实现。下表写明每份文档"何时读它"。

| 文档 | 何时读 |
|---|---|
| [../AGENTS.md](../AGENTS.md) | 执行 AI 进来第一件事：项目事实、常用命令、硬规矩 |
| [plans/00_实施总纲.md](plans/00_实施总纲.md) | 接手任何 PR 之前通读；不确定规范、命令、架构时回来查 |
| [plans/PROGRESS.md](plans/PROGRESS.md) | 领 PR 之前看上一个 PR 的回执；做完 PR 之后在这里回写 |
| [plans/PR0_工程骨架.md](plans/PR0_工程骨架.md) | 执行 PR0 |
| [plans/PR1_地图与寻路.md](plans/PR1_地图与寻路.md) | 执行 PR1 |
| [plans/PR2_AI完整运营.md](plans/PR2_AI完整运营.md) | 执行 PR2 |
| [plans/PR3_战斗.md](plans/PR3_战斗.md) | 执行 PR3 |
| [plans/PR4_军队大脑与信号.md](plans/PR4_军队大脑与信号.md) | 执行 PR4。开头 4.0 是对 PR0 一个显示问题的修复，务必做 |
| [plans/PR5_英雄与技能.md](plans/PR5_英雄与技能.md) | 执行 PR5（在 PR4 之后） |
| [plans/PR6_中立营地.md](plans/PR6_中立营地.md) | 执行 PR6（在 PR5 之后） |
| [plans/PR7_关卡与HUD.md](plans/PR7_关卡与HUD.md) | 执行 PR7（在 PR6 之后）。先复制 UI 校验插件（规格第 6 节第 1 步），再录代码 |
| [plans/PR8_局外养成.md](plans/PR8_局外养成.md) | 执行 PR8（在 PR7 之后） |
| [plans/PR9_美术与反馈.md](plans/PR9_美术与反馈.md) | 执行 PR9（在 PR8 之后）。先生成音效、复制贴图（规格第 6 节），再录代码 |
| [plans/PR10_数值与节奏.md](plans/PR10_数值与节奏.md) | PR10 的节奏参数、行为变化和验证依据 |
| [decisions/D1_首版范围.md](decisions/D1_首版范围.md) | 想知道"为什么是这个范围""为什么不做 X" |
| [research/War3玩法清单与取舍.md](research/War3玩法清单与取舍.md) | 需要 War3 的规则、数值、克制表、英雄技能数据 |

PR 请按 0 到 9 的顺序做：每份规格里"修改的文件"都是相对上一个 PR 写的整文件替换。

## 文档约定

- 规格里的代码都带 `##### \`路径\`` 小标题，内容是文件的**全部**。标"修改，整文件替换"的，用文档内容覆盖整个文件，不要手工合并。
- 不在文档里、要另外弄进工程的文件有三类：贴图（`tools/copy_assets.gd` 从参考资料复制）、UI 校验插件（PR7 从旧工程复制 5 个文件）、音效（PR9 用 `tools/make_sfx.py` 生成）。规格的"操作步骤"会写。
- 命令默认在工程根目录 `E:\godot\war3_like` 执行。`GODOT` 指 `E:\godot\tools\godot461\Godot_v4.6.1-stable_win64_console.exe`。
- "预期输出"是实际跑出来的结果。耗时一类的数字会随机器不同而变，脚本数、测试数、检查次数和模拟的交战统计不会。
- 需要看画面的验证，用 `tools/screenshot.gd` 存截图（PR4 起）：`"GODOT" --path . --script res://tools/screenshot.gd -- --out=C:/temp/x.png --seconds=3`。不要加 `--headless`。
