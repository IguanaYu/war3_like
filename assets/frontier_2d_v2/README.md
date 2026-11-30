# 边境战场 · 2D 素材 V2

原创奇幻 RTS 素材，采用俯视斜角、夸张的低多边形块面和冷日光。友军用钴蓝和银白，敌军用深红与铁灰，野怪和地图物件以灰紫、翠绿和蓝灰石材为主。

| 目录 | 数量 | 内容 |
| --- | ---: | --- |
| `units/` | 10 | 两位英雄以及工人、步兵、远程和辅助兵种 |
| `buildings/` | 6 | 双方各一座主厅、兵营和哨塔 |
| `creeps/` | 5 | 荒原猎犬、荒原鬣卫、芦苇猎手、苔岩守卫、山林巨兽 |
| `props/` | 3 | 松树、岩石簇、金矿入口 |

`preview.png` 展示完整图册。`prompts.md` 记录四张源图集使用的提示词。

## 在 Godot 中试用

- 24 张贴图均为 512×512 的透明 RGBA PNG，角色为单帧待机图。文件名和画布对齐方式对应第一版，可使用游戏现有的底边居中、缩放和 `Sprite2D.flip_h` 逻辑。
- 单位与建筑通过 `data/wc3_units_buildings.json` 配置。提灯法师的示例路径为 `res://assets/frontier_2d_v2/units/hu_archmage.png`。
- 在 `data/camps.json` 中，把野怪的 `sprite` 指向 `res://assets/frontier_2d_v2/creeps/<key>.png`，并将相应的 `tint` 设为空字符串来显示贴图原色。`merc_troll` 可复用 `nt_troll.png`。
- 松树、岩石和金矿可在 `scripts/buildings/resource_node.gd` 对应资源节点上通过 `Sprite2D` 接入，沿用现有的碰撞和采集逻辑。

V2 以独立目录交付，可按角色和建筑逐个试用。

