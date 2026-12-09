extends Node
## 游戏级事件总线（autoload：EventBus）。只放信号，不放逻辑。
## HUD、音效、关卡管理这类"关心发生了什么但不参与逻辑"的模块监听这里，
## 单位和建筑的生成 / 受伤 / 死亡信号在 World 上。

## 一条需要给玩家看的提示（"友军基地遭受攻击"等）
signal alert(message: String, world_pos: Vector2)

## 收益或状态已实际发生（V2-01）：清营到账、英雄升级、装备属性、友军科技、援军出生等。
## payload 结构见 docs/plans/v2/01_收益与战报反馈.md 第 3 节
signal battle_feedback(payload: Dictionary)

## 玩家对 AI 队友发了信号。kind = "attack" / "defend"（PR4）
signal ally_signal(kind: String, world_pos: Vector2)

## 脚本敌军的一波被全歼（V3-10）。big 是这波是不是大波：守住了大波才发奖励。
## 撤退离场（解散）不算守住，不发这个信号
signal wave_cleared(wave_id: String, big: bool)

## 某势力升到新科技等级（PR2 起由建筑升级触发）
signal tier_changed(player_id: int, tier: int)

## 中立营地被清掉（PR6）
signal camp_captured(camp)

## 营地发清营奖励卡之前发一次。要在清营时给东西的系统，这时给，并往 lines 里追加自己的行（V3-02）
signal camp_capture_rewards(camp: Node, lines: Array)

## 英雄升级（PR5）
signal hero_leveled_up(hero, new_level: int)

## 关卡结束。result = "victory" / "defeat"（PR7）
signal level_ended(result: String)

## 玩家在暂停菜单里选了"重新开始"或"返回关卡选择"（PR7）。由 shell.gd 处理
signal restart_requested
signal return_to_menu_requested

## "这一波没守住"面板上点了「回到存档点重打」（V3-19B）。关卡把存档点状态交给壳，
## 壳用那个档重开一局（不结算功勋），照 restart_requested 的写法
signal rollback_requested(state: Dictionary)

## 玩家在暂停菜单里选了“保存并退出”（V3-19B）。由 shell.gd 处理：把这一局存到本地，回选关画面
signal save_and_quit_requested

## 调数值页面改了一个数值，path 是数据路径（格式见 scripts/data/tuning.gd 文件头）。
## 开局时抄了一份参数的对象（场上的单位、势力 AI）监听它，调 refresh_from_data() 跟上新值
signal tuning_changed(path: String)
