# 边境战场 · 地形贴图

为《边境战场》V2 单位和建筑配套的 8 张 512×512 RGB 地表贴图。用冷日光和低对比度的手绘块面，让画面上的阵营色和轮廓更清楚。

| 文件 | 地表 | 用途 |
| --- | --- | --- |
| `textures/meadow_grass.png` | 战场草地 | 主战场和基地外围 |
| `textures/light_grass.png` | 浅草 | 开阔地与集结点 |
| `textures/forest_floor.png` | 林地苔草 | 树林边缘与营地 |
| `textures/worn_grass.png` | 磨损草 | 裸土路肩和营地外缘 |
| `textures/packed_earth.png` | 夯土路面 | 行军路线与基地地坪 |
| `textures/slate_ground.png` | 板岩地表 | 山脚与岩地 |
| `textures/shallow_water.png` | 浅水 | 河岸与浅滩 |
| `textures/deep_water.png` | 深水 | 河道和湖面 |

`preview.png` 按 160 世界像素的间隔平铺，陆地样张叠放了 V2 单位与建筑。`prompts.md` 记录八张贴图的生成提示词。

## Godot 铺设

教学和标准关的《边境旷野》已使用深浅草地、磨损草、夯土与板岩。地表由 `scripts/systems/ground.gd` 绘制，分区由 `field_ground_mask.gd` 根据现有树木、岩群、基地和营地坐标生成。

地图为 2560×1920 世界像素，寻路格边长 32 像素。地表贴图按 **160×160 世界像素** 重复，正好覆盖 5×5 个寻路格。通行范围由关卡和寻路数据决定。

其他地图如果需要先试铺单种材质，可以在 `Ground._draw()` 的底色位置使用下方的绘制方式。试铺时可以关闭 `Ground` 的 `show_solid`，让贴图完整显示。

```gdscript
var grass: Texture2D = preload("res://assets/frontier_terrain/textures/meadow_grass.png")
var tile_scale: float = 160.0 / grass.get_width()
draw_set_transform(map_rect.position, 0.0, Vector2.ONE * tile_scale)
draw_texture_rect(grass, Rect2(Vector2.ZERO, map_rect.size / tile_scale), true)
draw_set_transform(Vector2.ZERO)
```

河岸可用区域遮罩混合浅水与深水，再由关卡单独配置通行范围。

