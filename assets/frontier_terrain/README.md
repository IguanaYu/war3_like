# 边境战场 · 地形贴图

为《边境战场》V2 单位和建筑配套的 6 张 512×512 RGB 地表贴图。用冷日光和低对比度的手绘块面，让画面上的阵营色和轮廓更清楚。

| 文件 | 地表 | 用途 |
| --- | --- | --- |
| `textures/meadow_grass.png` | 战场草地 | 主战场和基地外围 |
| `textures/forest_floor.png` | 林地苔草 | 树林边缘与营地 |
| `textures/packed_earth.png` | 夯土路面 | 行军路线与基地地坪 |
| `textures/slate_ground.png` | 板岩地表 | 山脚与岩地 |
| `textures/shallow_water.png` | 浅水 | 河岸与浅滩 |
| `textures/deep_water.png` | 深水 | 河道和湖面 |

`preview.png` 按 160 世界像素的间隔平铺，陆地样张叠放了 V2 单位与建筑。图中的地形和单位用于展示一起使用时的画面。`prompts.md` 记录六张贴图的生成提示词。

## Godot 铺设

目前工程里的 `Ground` 在 `scripts/systems/ground.gd`，位于单位和道具后方。地图为 2560×1920 世界像素，寻路格边长 32 像素。地表贴图可以按 **160×160 世界像素** 重复，正好覆盖 5×5 个寻路格，现有两张地图都能整铺。通行范围继续由关卡和寻路数据决定。

例如，在 `Ground._draw()` 的底色位置使用下面的绘制方式可以试铺主草地。试铺时可以关闭主场景 `Ground` 的 `show_solid`，让贴图完整显示。

```gdscript
var grass: Texture2D = preload("res://assets/frontier_terrain/textures/meadow_grass.png")
var tile_scale: float = 160.0 / grass.get_width()
draw_set_transform(map_rect.position, 0.0, Vector2.ONE * tile_scale)
draw_texture_rect(grass, Rect2(Vector2.ZERO, map_rect.size / tile_scale), true)
draw_set_transform(Vector2.ZERO)
```

草路与河岸可以用关卡区域遮罩铺出形状。六张 PNG 各自覆盖整块表面，适合区域内重复使用。

