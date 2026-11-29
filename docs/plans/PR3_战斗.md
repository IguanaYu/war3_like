# PR3 战斗

> 状态：规格就绪，待执行。规模：中。前置：PR2 已完成并回写 `PROGRESS.md`。

## 1. 目标与边界

让单位**会打架**。做完后：

- 伤害按 War3 的规则结算：克制倍率 × 护甲减免。
- 单位和建筑会受伤、会死。死掉的单位人口退还，建筑被拆后格子让出来。
- 单位自动索敌、追击、打完回站岗点；攻击移动沿途见敌就打；驻守只打射程内的。
- 远程单位和防御塔发射弹道。
- 主场景里右键点到敌人就是攻击它。
- `tools\verify.bat`：38 个脚本，73 项测试，1127 次检查全过；12 分钟模拟仍然 `PASS`。

**这个 PR 里 AI 的兵还是不会主动进攻**，它们待在集结点，敌人靠近了才打。让部队出征是 PR4。英雄在这里仍然是个普通单位：没有技能、不升级，死了就没了（PR5 做）。没有音效和特效（PR9）。

## 2. 前置与必读

- `docs/plans/00_实施总纲.md` 第 7 节（关键数值）、第 8 节（信号）、第 9 节（编码规范）。
- `docs/research/War3玩法清单与取舍.md` 的 3.1 到 3.3（克制表、护甲公式、节奏）。
- 通读 `scripts/units/unit.gd`：这个 PR 改的主要就是它的状态机。

## 3. 文件清单

新建：

- `scripts/units/projectile.gd`
- `tests/cases/pr3/test_combat.gd`
- `tests/cases/pr3/test_damage_flow.gd`

修改（整文件替换）：

- `data/constants.json`
- `scripts/buildings/building.gd`
- `scripts/core/world.gd`
- `scripts/systems/hero_command.gd`
- `scripts/units/unit.gd`
- `scripts/units/worker.gd`
- `tests/cases/pr2/test_building.gd`
- `tests/cases/pr2/test_resource_and_worker.gd`
- `tests/support/test_case.gd`
- `tests/support/test_runner.gd`

## 4. 设计

### 4.1 一次攻击是怎么结算的

```
攻击者冷却好了，调 _perform_attack()
  ├─ 近战（射程不超过 100 像素）：直接 调 目标.take_damage(基础伤害, 自己, 攻击类型)
  └─ 远程：生成一个 Projectile 飞过去，碰到目标再调 目标.take_damage(...)
                ↓
take_damage(基础伤害, 来源, 攻击类型)
  实际伤害 = 基础伤害 × 克制倍率[攻击类型][护甲类型] × (1 − 护甲减免)
  发 World.unit_damaged 或 World.building_damaged
  血量 ≤ 0 → 单位 die()，建筑 destroy()
```

- 基础伤害 = 数据里的最小值和最大值之间随机一个，再加上升级加成。
- `Unit.take_damage` 和 `Building.take_damage` 的参数一样，所以一个攻击者不需要管目标是单位还是建筑。两者也都提供 `hit_point(从哪里打)`：单位返回自己的位置，建筑返回离攻击者最近的墙边点。近战打建筑时是站在墙外打的。
- 防御塔只打单位，不打建筑。

**单位死亡**（`Unit.die`）：标记 `dead`、注销（人口退还）、发 `World.unit_died`、关闭碰撞、留一具尸体约 1 秒后淡出。之后再来伤害一律忽略，不会死两次。

**建筑被摧毁**（`Building.destroy`）：让出格子、扣回它提供的人口、注销、发 `World.building_died`、节点释放。正在建它的工人下一帧发现工地没了，会回去接着干原来的活。

### 4.2 单位的状态和索敌规则

照 War3：

| 状态 | 怎么进入 | 行为 |
|---|---|---|
| 待命 `IDLE` | 生成、到达目的地、`stop()` | 每 0.3 秒找一次索敌范围（240 像素）内的敌人。找到就追过去打。**自己或目标离站岗点超过 320 像素就放弃**，回到站岗点 |
| 移动 `MOVE` | `issue_move` | 只走路，不主动攻击 |
| 攻击移动 `ATTACK_MOVE` | `issue_attack_move` | 沿途找敌人，看到就停下打，**打完继续走向原目的地**。途中发现的目标不受 320 像素限制 |
| 攻击 `ATTACK` | `issue_attack(目标)`，或待命时发现敌人 | 一直追到目标死或自己死。明确下令的攻击没有距离限制，打完原地待命 |
| 返回 `RETURN` | 自动索敌的目标丢了，而自己离站岗点较远 | 走回站岗点 |
| 驻守 `HOLD` | `hold_position()` | 原地不动，只打射程内的敌人，够不着就放弃 |
| 死亡 `DEAD` | `die()` | 什么都不做 |

工人（`kind == "worker"`）不自动索敌。

追击时每 0.4 秒重算一次到目标的路径（目标会动，比赶路的 0.8 秒更勤）。

### 4.3 这套状态机里三个容易写错的地方

三处都在写这个 PR 时实际出过 bug，已经处理，改代码时不要改回去：

1. **驻守的单位发现敌人时不能进入攻击状态。** 否则状态变成攻击，下一步就追出去了。所以 `_begin_attack()` 在驻守和攻击移动时保留原来的状态，由各自的状态函数处理目标。
2. **攻击移动途中停下来打人，打完要回到原目的地。** 追击用的路径终点记在 `path_goal` 里，**不能写进 `move_dest`**，否则打完就忘了本来要去哪。
3. **眩晕不清空路径。** 否则醒来之后原地待命，之前的移动命令丢了。

### 4.4 弹道 `Projectile`

`scripts/units/projectile.gd`，不需要场景。远程单位和防御塔这样用：

```gdscript
var p: ProjectileScript = ProjectileScript.new()
p.setup(出手位置, 目标, 伤害, 攻击类型, 来源, 速度)
World.add_effect(p)
```

它每帧朝目标的 `hit_point()` 飞一段，够着了就结算伤害并消失。目标在半路死了也消失。来源单位先死了（比如塔被拆）伤害照样结算，只是信号里的来源是 `null`。

### 4.5 防御塔

建筑的数据里 `is_tower` 为真时，`_tick_tower` 每 0.3 秒找一次射程（250 像素）内最近的敌人，冷却好了就发射一发。塔的数据来自参考资料：人族防御塔 23–27 穿刺、0.9 秒一发；兽族了望塔 16–18 穿刺、0.6 秒一发。

### 4.6 世界的战斗查询

都加在 `scripts/core/world.gd`：

| 函数 | 用途 |
|---|---|
| `nearest_hostile_unit(位置, 半径, 势力)` | 半径内最近的敌方单位 |
| `nearest_hostile_building(位置, 半径, 势力)` | 半径内最近的敌方建筑（按墙边距离算） |
| `nearest_hostile(位置, 半径, 势力)` | 先找单位，没有再找建筑。自动索敌用这个 |
| `pick_hostile_at(位置, 半径, 势力)` | 鼠标点选用：半径内最近的敌方单位，没有的话看点在不在某栋敌方建筑里 |
| `add_effect(节点)` | 把弹道这类一次性节点加进世界 |

### 4.7 给 PR5 准备的接口

`Unit` 上已经有：

| 函数 | 作用 |
|---|---|
| `apply_stun(秒数)` | 眩晕：不能动、不能打，命令保留 |
| `apply_slow(倍率, 秒数)` | 减速，例如 `apply_slow(0.5, 3.0)` |
| `heal(数值)` | 治疗，不超过上限 |
| `attack_damage_roll()` | 这一击的基础伤害 |
| `get_armor()`、`max_hp()`、`hit_point(位置)` | 给技能和界面用 |

### 4.8 英雄的右键

`hero_command.gd`：右键时先用 `World.pick_hostile_at` 看点没点到敌人（容差 18 像素，再算上目标自己的半径）。点到了就 `hero.issue_attack(目标)`，没点到就移动。

### 4.9 `data/constants.json` 的改动

`unit` 里新增一项：`"chase_repath_interval": 0.4`，追击时多久重算一次路径。

## 5. 代码

#### 新建的文件

共 3 个，全部原样录入：

- `scripts/units/projectile.gd`
- `tests/cases/pr3/test_combat.gd`
- `tests/cases/pr3/test_damage_flow.gd`


##### `scripts/units/projectile.gd`（新建，41 行）

```gdscript
extends Node2D
## 弹道：远程单位和防御塔的攻击。追踪目标飞行，命中时结算伤害；目标死了就消失。
## 由 Unit / Building 创建：先 setup()，再用 World.add_effect() 加进场景。

var target: Node2D
var damage: float = 0.0
var attack_type: String = "normal"
var source: Node = null
var speed: float = 600.0


## from 是出手位置；target_node 要有 hit_point()、take_damage()、dead
func setup(from: Vector2, target_node: Node2D, dmg: float, atk_type: String, source_node: Node, speed_px: float) -> void:
	global_position = from
	target = target_node
	damage = dmg
	attack_type = atk_type
	source = source_node
	speed = speed_px


func _physics_process(delta: float) -> void:
	if target == null or not is_instance_valid(target) or target.dead:
		queue_free()
		return
	var tp: Vector2 = target.hit_point(global_position)
	var step := speed * delta
	if global_position.distance_to(tp) <= step + 4.0:
		# 出手的人可能已经死了（比如塔被拆了），伤害照样结算，只是没有来源
		var from_source: Node = source if is_instance_valid(source) else null
		target.take_damage(damage, from_source, attack_type)
		queue_free()
		return
	global_position += (tp - global_position).normalized() * step
	queue_redraw()


## 占位画法：一条短线加一个亮点（PR9 换成真正的箭矢 / 子弹贴图）
func _draw() -> void:
	draw_line(Vector2.ZERO, Vector2(-12, 0), Color(1.0, 0.95, 0.6, 0.8), 2.0)
	draw_circle(Vector2.ZERO, 3.0, Color(1.0, 0.9, 0.5))
```


##### `tests/cases/pr3/test_combat.gd`（新建，282 行）

```gdscript
extends "res://tests/support/test_case.gd"
## PR3 验收（战斗行为）：近战对打、远程弹道、自动索敌与回位、追击距离上限、攻击移动、
## 驻守、普通移动不理敌人、防御塔、小规模会战。

const MAP := Rect2(0, 0, 1600, 1600)
const ProjectileScript := preload("res://scripts/units/projectile.gd")

var ally: PlayerState
var enemy: PlayerState


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 19
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)


func _has_projectile_in_flight() -> bool:
	for child in World.unit_root.get_children():
		if child is ProjectileScript:
			return true
	return false


func test_melee_duel() -> void:
	var footman = World.spawn_unit("hu_footman", ally, Vector2(700, 800))
	var grunt = World.spawn_unit("or_grunt", enemy, Vector2(740, 800))
	await frames(2)
	footman.issue_attack(grunt)
	grunt.issue_attack(footman)
	eq(footman.state, footman.State.ATTACK, "下令后是攻击状态")
	var start := GameClock.now
	await wait_until(func() -> bool: return footman.dead or grunt.dead, 80 * 60)
	var elapsed := GameClock.now - start
	# 兽人步兵（200 金 / 700 血）打步兵（135 金 / 420 血）：
	# 兽人步兵每 1.6 秒打 18~21，步兵约 39 秒死；步兵每 1.35 秒打 12~13，兽人步兵要 80 秒才死
	ok(footman.dead, "更贵更硬的兽人步兵赢了")
	ok(not grunt.dead, "兽人步兵活着")
	ok(elapsed > 30.0 and elapsed < 55.0, "击杀用时接近 War3 的慢节奏（预计 39 秒），实际 %.1f 秒" % elapsed)
	ok(grunt.hp > 250.0, "赢家还剩不少血（实际 %.0f / 700）" % grunt.hp)
	eq(World.alive_units_of(ally).size(), 0, "输的一方从世界注销")
	await frames(3)
	ok(grunt.is_idle() or grunt.state == grunt.State.RETURN, "打完后不再处于攻击状态")


func test_ranged_unit_uses_projectile() -> void:
	var rifleman = World.spawn_unit("hu_rifleman", ally, Vector2(500, 800))
	# 靶子用敌方农民：它不会反击，也不会走动
	var target = World.spawn_unit("hu_peasant", enemy, Vector2(700, 800))
	await frames(2)
	var spawn_pos: Vector2 = rifleman.global_position
	rifleman.issue_attack(target)
	await frames(3)
	ok(_has_projectile_in_flight(), "远程攻击发射弹道")
	near(target.hp, target.max_hp(), 0.001, "弹道还在飞，目标暂时没掉血")
	ok(rifleman.global_position.distance_to(spawn_pos) < 1.0, "目标在射程内，远程单位站着不动")
	await wait_until(func() -> bool: return target.hp < target.max_hp(), 60)
	var first_hit: float = target.max_hp() - target.hp
	# 穿刺打中甲（农民 0 护甲）是 75%：18~24 的伤害变成 13.5~18
	ok(first_hit >= 18.0 * 0.75 and first_hit <= 24.0 * 0.75, "第一发伤害在 18~24 再乘克制倍率，实际 %.1f" % first_hit)
	var start := GameClock.now
	await wait_until(func() -> bool: return target.dead, 60 * 60)
	var elapsed := GameClock.now - start
	ok(target.dead, "远程单位最终打死目标")
	# 火枪手每 1.4 秒 21 点上下 x 75%，DPS 约 11，240 血的农民约 20 秒
	ok(elapsed > 12.0 and elapsed < 35.0, "击杀用时符合预期，实际 %.1f 秒" % elapsed)
	await frames(30)
	ok(not _has_projectile_in_flight(), "目标死后弹道消失")


func test_ranged_unit_walks_into_range() -> void:
	var rifleman = World.spawn_unit("hu_rifleman", ally, Vector2(300, 800))
	var target = World.spawn_unit("hu_peasant", enemy, Vector2(900, 800))
	await frames(2)
	rifleman.issue_attack(target)
	await wait_until(func() -> bool: return target.hp < target.max_hp(), 180)
	var dist: float = rifleman.global_position.distance_to(target.global_position)
	ok(dist <= 230.0 + 6.0, "走进 230 像素射程才开火，实际距离 %.0f" % dist)
	ok(dist > 170.0, "不会贴到敌人脸上，实际距离 %.0f" % dist)


func test_idle_unit_auto_acquires_and_returns() -> void:
	var footman = World.spawn_unit("hu_footman", ally, Vector2(600, 800))
	# 敌方农民不会反击，当靶子
	var victim = World.spawn_unit("hu_peasant", enemy, Vector2(750, 800))
	await frames(2)
	var guard: Vector2 = footman.global_position
	ok(footman.global_position.distance_to(victim.global_position) < 240.0, "测试前提：靶子在索敌范围内")
	await wait_until(func() -> bool: return footman.is_attacking(), 60)
	ok(footman.is_attacking(), "待命单位自动发现了索敌范围内的敌人")
	ok(footman.attack_target == victim, "目标是那个敌人")
	await wait_until(func() -> bool: return victim.dead, 40 * 60)
	ok(victim.dead, "把目标打死")
	await wait_until(func() -> bool: return footman.is_idle(), 12 * 60)
	ok(footman.global_position.distance_to(guard) < 24.0, "打完后回到站岗点，离 %.0f 像素" % footman.global_position.distance_to(guard))


func test_no_auto_acquire_beyond_range() -> void:
	var footman = World.spawn_unit("hu_footman", ally, Vector2(600, 800))
	var far_enemy = World.spawn_unit("hu_peasant", enemy, Vector2(900, 800))
	await frames(2)
	await seconds(2.0)
	ok(footman.is_idle(), "300 像素外的敌人不会触发攻击（索敌范围 240）")
	ok(footman.attack_target == null, "没有目标")
	ok(not far_enemy.dead, "远处的敌人没事")


func test_leash_brings_unit_back() -> void:
	var footman = World.spawn_unit("hu_footman", ally, Vector2(600, 800))
	var bait = World.spawn_unit("or_grunt", enemy, Vector2(600, 620))
	await frames(2)
	var guard: Vector2 = footman.global_position
	await wait_until(func() -> bool: return footman.is_attacking(), 60)
	ok(footman.is_attacking(), "先发现了 180 像素内的敌人")
	# 目标瞬间跑远（超出追击范围 320 像素）
	bait.global_position = Vector2(600, 100)
	await frames(3)
	ok(not footman.is_attacking(), "目标跑出追击范围后放弃")
	# 刚发现目标就放弃了，人还没离开站岗点，所以直接待命；已经追出去的才会先进入返回状态
	ok(footman.state == footman.State.RETURN or footman.is_idle(), "不再追击（返回或待命）")
	await wait_until(func() -> bool: return footman.is_idle(), 12 * 60)
	ok(footman.global_position.distance_to(guard) < 24.0, "回到站岗点，离 %.0f 像素" % footman.global_position.distance_to(guard))


func test_explicit_attack_has_no_leash() -> void:
	var footman = World.spawn_unit("hu_footman", ally, Vector2(600, 800))
	var victim = World.spawn_unit("hu_peasant", enemy, Vector2(1200, 800))
	await frames(2)
	footman.issue_attack(victim)
	await wait_until(func() -> bool: return victim.dead, 60 * 60)
	ok(victim.dead, "明确下令攻击时追多远都追（600 像素）")
	ok(footman.global_position.x > 1000.0, "单位跟着追了过去")
	await frames(3)
	ok(footman.is_idle(), "打完后原地待命，不回原位")


func test_attack_move_engages_then_continues() -> void:
	var footman = World.spawn_unit("hu_footman", ally, Vector2(300, 800))
	var victim = World.spawn_unit("hu_peasant", enemy, Vector2(700, 800))
	await frames(2)
	footman.issue_attack_move(Vector2(1300, 800))
	await wait_until(func() -> bool: return footman.is_attacking(), 15 * 60)
	ok(footman.is_attacking(), "攻击移动途中发现敌人，停下来打")
	ok(footman.global_position.x < 780.0, "在敌人跟前停下")
	await wait_until(func() -> bool: return victim.dead, 40 * 60)
	await wait_until(func() -> bool: return footman.is_idle(), 30 * 60)
	ok(footman.global_position.distance_to(Vector2(1300, 800)) < 30.0,
		"打完后继续走向原目的地，离 %.0f 像素" % footman.global_position.distance_to(Vector2(1300, 800)))


func test_hold_position_never_moves() -> void:
	var footman = World.spawn_unit("hu_footman", ally, Vector2(600, 800))
	await frames(2)
	var guard: Vector2 = footman.global_position
	footman.hold_position()
	var close = World.spawn_unit("hu_peasant", enemy, guard + Vector2(32, 0))
	var faraway = World.spawn_unit("hu_peasant", enemy, guard + Vector2(0, -200))
	await seconds(2.5)
	ok(footman.global_position.distance_to(guard) < 2.0, "驻守时原地不动")
	ok(close.hp < close.max_hp(), "驻守时打射程内的敌人")
	ok(faraway.hp == faraway.max_hp(), "驻守时不打射程外的敌人")
	eq(footman.state, footman.State.HOLD, "仍然是驻守状态")


func test_plain_move_ignores_enemies() -> void:
	var footman = World.spawn_unit("hu_footman", ally, Vector2(300, 800))
	var bystander = World.spawn_unit("hu_peasant", enemy, Vector2(800, 800))
	await frames(2)
	footman.issue_move(Vector2(1300, 800))
	await frames(10)
	eq(footman.state, footman.State.MOVE, "是普通移动")
	await wait_until(func() -> bool: return footman.is_idle(), 12 * 60)
	ok(footman.attack_target == null, "普通移动途中不主动攻击")
	ok(footman.global_position.distance_to(Vector2(1300, 800)) < 30.0, "径直走到目的地")
	ok(not bystander.dead, "路过的敌人没事")


func test_stop_cancels_attack() -> void:
	# 靶子放在索敌范围（240）之外：否则停下之后马上又会自动攻击它
	var footman = World.spawn_unit("hu_footman", ally, Vector2(600, 800))
	var victim = World.spawn_unit("hu_peasant", enemy, Vector2(1100, 800))
	await frames(2)
	footman.issue_attack(victim)
	await seconds(1.0)
	ok(footman.is_attacking(), "正在追击")
	var stop_pos: Vector2 = footman.global_position
	footman.stop()
	ok(footman.attack_target == null, "停止后目标清空")
	eq(footman.state, footman.State.IDLE, "停止后待命")
	await seconds(2.0)
	ok(footman.global_position.distance_to(stop_pos) < 2.0, "停止后不再移动")
	eq(victim.hp, victim.max_hp(), "停止后不再出手")


func test_tower_shoots_enemies_in_range() -> void:
	# 防御塔在 (320..384, 384..448)，中心 (352, 416)，射程 250
	var tower = World.spawn_building("hu_guard_tower", ally, Rect2i(10, 12, 2, 2), 1.0)
	var near_enemy = World.spawn_unit("or_grunt", enemy, Vector2(520, 416))
	var far_enemy = World.spawn_unit("or_grunt", enemy, Vector2(900, 416))
	await frames(2)
	ok(tower.is_constructed and tower.stats.is_tower, "测试前提：塔建好了")
	await seconds(4.0)
	ok(near_enemy.hp < near_enemy.max_hp(), "塔在打射程内的敌人")
	ok(far_enemy.hp == far_enemy.max_hp(), "射程外的敌人不挨打")
	await wait_until(func() -> bool: return near_enemy.dead, 90 * 60)
	ok(near_enemy.dead, "塔把射程内的敌人打死了")
	ok(far_enemy.hp == far_enemy.max_hp(), "另一个始终没挨打")


func test_destroyed_tower_stops_shooting() -> void:
	var tower = World.spawn_building("hu_guard_tower", ally, Rect2i(10, 12, 2, 2), 1.0)
	var raider = World.spawn_unit("or_grunt", enemy, Vector2(520, 416))
	await frames(2)
	tower.take_damage(999999.0, raider, "siege")
	ok(tower.dead, "塔被拆了")
	var late_enemy = World.spawn_unit("or_grunt", enemy, Vector2(400, 416))
	await seconds(3.0)
	ok(late_enemy.hp == late_enemy.max_hp(), "塔没了就不会再打人")
	eq(World.buildings_of(ally).size(), 0, "塔从建筑列表移除")


func test_units_attack_building() -> void:
	var farm = World.spawn_building("hu_farm", ally, Rect2i(20, 20, 2, 2), 1.0)
	var grunts: Array = []
	for i in 3:
		grunts.append(World.spawn_unit("or_grunt", enemy, Vector2(560 + i * 30, 560)))
	await frames(2)
	ok(World.nearest_hostile(grunts[0].global_position, 300.0, enemy) == farm, "附近没有敌方单位时，兽人的索敌找到友方建筑")
	ok(World.pick_hostile_at(Vector2(672, 672), 10.0, enemy) == farm, "点选也能点到建筑")
	# 农场被拆后节点会被释放，所以不把 farm 本身放进等待条件里（lambda 捕获的对象被释放会报错），
	# 改成用一个标志位
	var farm_gone := [false]
	listen(World.building_died, func(building, _killer) -> void:
		if building == farm:
			farm_gone[0] = true)
	var start := GameClock.now
	for g in grunts:
		g.issue_attack(farm)
	await wait_until(func() -> bool: return farm_gone[0], 120 * 60)
	ok(farm_gone[0], "三个兽人步兵把农场拆了")
	# 农场 500 血、城甲 5：普通攻击只打 70% x 77% = 54%，三人大约 35 秒
	var elapsed := GameClock.now - start
	ok(elapsed > 20.0 and elapsed < 80.0, "拆建筑用时合理，实际 %.1f 秒" % elapsed)
	for g in grunts:
		ok(g.global_position.distance_to(Vector2(672, 672)) > 40.0, "站在墙外打，没有钻进建筑里")


func test_small_battle_ends() -> void:
	# 8 步兵 + 2 火枪手 对 8 兽人步兵 + 2 猎头者，双方攻击移动到同一点
	var side_a: Array = []
	var side_b: Array = []
	for i in 8:
		side_a.append(World.spawn_unit("hu_footman", ally, Vector2(500 + (i % 4) * 30, 680 + (i / 4) * 30)))
		side_b.append(World.spawn_unit("or_grunt", enemy, Vector2(1100 + (i % 4) * 30, 680 + (i / 4) * 30)))
	for i in 2:
		side_a.append(World.spawn_unit("hu_rifleman", ally, Vector2(500 + i * 30, 760)))
		side_b.append(World.spawn_unit("or_headhunter", enemy, Vector2(1100 + i * 30, 760)))
	await frames(2)
	var start := GameClock.now
	for u in side_a:
		u.issue_attack_move(Vector2(800, 720))
	for u in side_b:
		u.issue_attack_move(Vector2(800, 720))
	var ended: bool = await wait_until(func() -> bool:
		return World.alive_units_of(ally).is_empty() or World.alive_units_of(enemy).is_empty(), 180 * 60)
	var elapsed := GameClock.now - start
	var left_a := World.alive_units_of(ally).size()
	var left_b := World.alive_units_of(enemy).size()
	ok(ended, "两军相遇后 3 分钟内分出胜负")
	ok(left_a == 0 or left_b == 0, "有一方被全歼（友方剩 %d，敌方剩 %d）" % [left_a, left_b])
	print("      （会战：用时 %.0f 秒，友方剩 %d，敌方剩 %d）" % [elapsed, left_a, left_b])
	# 没人一直卡住：幸存者最终都待命，且都不在障碍里
	var settled: bool = await wait_until(func() -> bool:
		for u in World.units:
			if not u.is_idle():
				return false
		return true, 30 * 60)
	ok(settled, "战斗结束后幸存者都回到待命")
	for u in World.units:
		ok(not PathGrid.is_solid_at(u.global_position), "没有单位卡在障碍里")
```


##### `tests/cases/pr3/test_damage_flow.gd`（新建，201 行）

```gdscript
extends "res://tests/support/test_case.gd"
## PR3 验收（伤害结算）：克制表和护甲公式确实接到了实际伤害上、单位死亡与人口退还、
## 治疗上限、眩晕和减速、建筑受伤与摧毁、鼠标点选敌人。

const MAP := Rect2(0, 0, 1600, 1600)

var ally: PlayerState
var enemy: PlayerState
var hits: Array = []         # 每次受伤记录 [受击者, 实际伤害, 来源]


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 17
	ally = World.add_player(World.TEAM_ALLY, "human", 5000, 5000)
	enemy = World.add_player(World.TEAM_ENEMY, "orc", 5000, 5000)
	hits = []
	listen(World.unit_damaged, func(unit, amount: float, source) -> void:
		hits.append([unit, amount, source]))
	listen(World.building_damaged, func(building, amount: float, source) -> void:
		hits.append([building, amount, source]))


func test_damage_uses_armor_table() -> void:
	var grunt = World.spawn_unit("or_grunt", enemy, Vector2(900, 800))          # 重甲，1 点护甲
	var footman = World.spawn_unit("hu_footman", ally, Vector2(500, 800))       # 重甲，2 点护甲
	var priest = World.spawn_unit("hu_priest", ally, Vector2(500, 900))         # 无甲
	var archmage = World.spawn_unit("hu_archmage", ally, Vector2(500, 1000))    # 英雄甲，3 点护甲
	await frames(2)
	grunt.take_damage(100.0, footman, "normal")
	near(hits[0][1], 94.34, 0.05, "普通攻击打 1 点护甲的重甲：100 x 100% x (1 - 5.66%)")
	grunt.take_damage(100.0, footman, "pierce")
	near(hits[1][1], 94.34, 0.05, "穿刺打重甲是 100%")
	grunt.take_damage(100.0, footman, "magic")
	near(hits[2][1], 188.68, 0.05, "魔法打重甲是 200%")
	priest.take_damage(100.0, grunt, "pierce")
	near(hits[3][1], 150.0, 0.01, "穿刺打无甲是 150%")
	priest.take_damage(100.0, grunt, "normal")
	near(hits[4][1], 100.0, 0.01, "普通攻击打无甲是 100%")
	archmage.take_damage(100.0, grunt, "pierce")
	near(hits[5][1], 50.0 * (1.0 - 0.1525), 0.05, "穿刺打英雄甲减半，再算 3 点护甲")
	archmage.take_damage(100.0, grunt, "spell")
	near(hits[6][1], 70.0 * (1.0 - 0.1525), 0.05, "法术打英雄甲是 70%")
	eq(hits.size(), 7, "一共 7 次受伤")
	ok(hits[0][2] == footman, "记录了伤害来源")
	near(grunt.hp, 700.0 - hits[0][1] - hits[1][1] - hits[2][1], 0.001, "血量相应减少")


func test_upgrade_raise_damage() -> void:
	var footman = World.spawn_unit("hu_footman", ally, Vector2(500, 800))
	var grunt = World.spawn_unit("or_grunt", enemy, Vector2(540, 800))
	await frames(2)
	near(footman.modifiers.get_value("attack_damage"), 12.5, 0.001, "升级前平均伤害 12.5")
	ally.upgrades["attack"] = 2
	ally.upgrades["armor"] = 1
	footman.apply_upgrades()
	near(footman.modifiers.get_value("attack_damage"), 15.5, 0.001, "攻击升到 2 级后平均伤害 +3")
	near(footman.get_armor(), 4.0, 0.001, "护甲升级 1 级后 +2")
	footman.issue_attack(grunt)
	await wait_until(func() -> bool: return hits.size() >= 3, 120)
	ok(hits.size() >= 3, "近战攻击每 1.35 秒结算一次")
	for h in hits:
		# 升级后每击 13 + 1 ~ 14 + 3，再乘护甲减免 94.34%
		ok(h[1] >= 14.0 * 0.94 and h[1] <= 17.0 * 0.95, "每击伤害落在升级后的范围内，实际 %.2f" % h[1])


func test_unit_dies_once() -> void:
	var grunt = World.spawn_unit("or_grunt", enemy, Vector2(900, 800))
	var footman = World.spawn_unit("hu_footman", ally, Vector2(500, 800))
	await frames(2)
	var deaths: Array = []
	listen(World.unit_died, func(unit, killer) -> void: deaths.append([unit, killer]))
	eq(enemy.food_used, 3, "活着时占 3 人口")
	grunt.take_damage(10000.0, footman, "normal")
	ok(grunt.dead, "受到致命伤害后死亡")
	eq(deaths.size(), 1, "发了死亡信号")
	ok(deaths[0][0] == grunt and deaths[0][1] == footman, "死亡信号带单位和击杀者")
	eq(grunt.state, grunt.State.DEAD, "状态是死亡")
	ok(not World.units.has(grunt), "从世界注销")
	eq(enemy.food_used, 0, "死亡后人口退还")
	hits.clear()
	grunt.take_damage(100.0, footman, "normal")
	eq(deaths.size(), 1, "不会死两次")
	eq(hits.size(), 0, "尸体不再受伤")
	await seconds(1.5)
	ok(not is_instance_valid(grunt), "尸体留一小会儿后消失")


func test_heal_is_capped() -> void:
	var grunt = World.spawn_unit("or_grunt", enemy, Vector2(900, 800))
	await frames(2)
	grunt.take_damage(300.0, null, "normal")
	near(grunt.hp, 700.0 - 300.0 * 0.9434, 0.05, "先打掉一些血")
	grunt.heal(100.0)
	ok(grunt.hp > 500.0, "治疗回血（417 -> 517）")
	grunt.heal(99999.0)
	near(grunt.hp, 700.0, 0.001, "治疗不会超过上限")


func test_stun_and_slow() -> void:
	var stunned = World.spawn_unit("hu_footman", ally, Vector2(300, 800))
	var slowed = World.spawn_unit("hu_footman", ally, Vector2(300, 1100))
	await frames(2)
	stunned.issue_move(Vector2(1300, 800))
	await seconds(1.0)
	var pos_before: Vector2 = stunned.global_position
	stunned.apply_stun(2.0)
	await seconds(1.5)
	ok(stunned.global_position.distance_to(pos_before) < 1.0, "眩晕期间不能动")
	ok(stunned.is_moving(), "眩晕不会取消命令")
	await seconds(2.0)
	ok(stunned.global_position.distance_to(pos_before) > 80.0, "眩晕结束后继续走")

	slowed.issue_move(Vector2(1300, 1100))
	await seconds(0.5)
	slowed.apply_slow(0.5, 3.0)
	var slow_before: Vector2 = slowed.global_position
	await seconds(1.0)
	var traveled: float = slowed.global_position.distance_to(slow_before)
	ok(traveled > 70.0 and traveled < 105.0, "减速一半后 1 秒走约 88 像素，实际 %.0f" % traveled)
	await seconds(3.0)
	var normal_before: Vector2 = slowed.global_position
	await seconds(1.0)
	ok(slowed.global_position.distance_to(normal_before) > 150.0, "减速到期后恢复速度")


func test_building_damage_and_destroy() -> void:
	var grunt = World.spawn_unit("or_grunt", enemy, Vector2(900, 800))
	var farm = World.spawn_building("hu_farm", ally, Rect2i(10, 10, 2, 2), 1.0)
	await frames(1)
	eq(ally.food_cap, 6, "农场提供 6 人口")
	ok(PathGrid.is_solid(Vector2i(10, 10)), "农场占着格子")
	farm.take_damage(100.0, grunt, "normal")
	near(hits[0][1], 100.0 * 0.7 * (1.0 - 0.2308), 0.05, "普通攻击打城甲是 70%，再算 5 点护甲")
	farm.take_damage(100.0, grunt, "siege")
	near(hits[1][1], 100.0 * 1.5 * (1.0 - 0.2308), 0.05, "攻城打城甲是 150%")
	farm.take_damage(100.0, grunt, "pierce")
	near(hits[2][1], 100.0 * 0.35 * (1.0 - 0.2308), 0.05, "穿刺打城甲只有 35%")
	eq(farm.hit_point(Vector2(500, 400)), Vector2(384, 384), "从右下方打，瞄准右下角")
	eq(farm.hit_point(Vector2(400, 200)), Vector2(384, 320), "从右上方打，瞄准右边")
	var gone: Array = []
	listen(World.building_died, func(building, killer) -> void: gone.append([building, killer]))
	farm.take_damage(100000.0, grunt, "normal")
	ok(farm.dead, "血扣完就摧毁")
	eq(gone.size(), 1, "发了摧毁信号")
	ok(gone[0][0] == farm and gone[0][1] == grunt, "摧毁信号带建筑和击杀者")
	ok(not World.buildings.has(farm), "从世界注销")
	eq(ally.food_cap, 0, "建筑没了，人口上限降回去")
	ok(not PathGrid.is_solid(Vector2i(10, 10)), "格子让出来了")
	await frames(2)
	ok(not is_instance_valid(farm), "建筑节点被释放")


func test_under_construction_building_can_be_destroyed() -> void:
	var grunt = World.spawn_unit("or_grunt", enemy, Vector2(900, 800))
	var site = World.spawn_building("hu_farm", ally, Rect2i(10, 10, 2, 2), 0.0)
	await frames(1)
	ok(site.hp < site.max_hp() * 0.2, "工地的血只有一成")
	eq(ally.food_cap, 0, "没建好不提供人口")
	site.take_damage(60.0, grunt, "normal")
	ok(not site.dead, "第一下没拆掉（城甲减伤很多）")
	site.take_damage(60.0, grunt, "normal")
	ok(site.dead, "工地很脆，两下就拆了")
	eq(ally.food_cap, 0, "拆掉时不该把人口扣成负数")


func test_worker_death_leaves_site() -> void:
	var grunt = World.spawn_unit("or_grunt", enemy, Vector2(900, 800))
	var site = World.spawn_building("hu_farm", ally, Rect2i(10, 10, 2, 2), 0.0)
	var w = World.spawn_worker("hu_peasant", ally, Vector2(450, 450))
	await frames(2)
	w.order_construct(site)
	ok(site.builders.has(w), "工人在工地名单里")
	w.take_damage(9999.0, grunt, "normal")
	ok(w.dead, "工人死了")
	ok(site.builders.is_empty(), "从工地名单移除，AI 会另派人")


func test_pick_hostile_at() -> void:
	var grunt = World.spawn_unit("or_grunt", enemy, Vector2(900, 800))
	var footman = World.spawn_unit("hu_footman", ally, Vector2(500, 800))
	var farm = World.spawn_building("hu_farm", enemy, Rect2i(20, 20, 2, 2), 1.0)
	await frames(2)
	ok(World.pick_hostile_at(grunt.global_position, 18.0, ally) == grunt, "点在敌人身上选中它")
	ok(World.pick_hostile_at(grunt.global_position + Vector2(25, 0), 18.0, ally) == grunt, "点在敌人身体边缘也算")
	ok(World.pick_hostile_at(footman.global_position, 18.0, ally) == null, "点在自己人身上不会选成攻击目标")
	ok(World.pick_hostile_at(Vector2(200, 1300), 18.0, ally) == null, "点空地没有目标")
	ok(World.pick_hostile_at(Vector2(672, 672), 18.0, ally) == farm, "点在敌方建筑里选中建筑")
	ok(World.nearest_hostile(footman.global_position, 500.0, ally) == grunt, "索敌先找单位")
	ok(World.nearest_hostile(footman.global_position, 100.0, ally) == null, "索敌范围外没有目标")


func test_nearest_hostile_ignores_allies() -> void:
	var a = World.spawn_unit("hu_footman", ally, Vector2(500, 800))
	World.spawn_unit("hu_footman", ally, Vector2(530, 800))
	var e = World.spawn_unit("or_grunt", enemy, Vector2(700, 800))
	await frames(2)
	ok(World.nearest_hostile_unit(a.global_position, 300.0, ally) == e, "只找敌人的单位")
	ok(World.nearest_hostile_unit(a.global_position, 300.0, enemy) == a, "换一方看，敌人是另一方")
	ok(World.is_hostile(ally, enemy) and not World.is_hostile(ally, ally), "敌对关系")
```

#### 修改的文件

共 10 个，用下面的内容**整个替换**原文件（不要手工合并）：

- `data/constants.json`
- `scripts/buildings/building.gd`
- `scripts/core/world.gd`
- `scripts/systems/hero_command.gd`
- `scripts/units/unit.gd`
- `scripts/units/worker.gd`
- `tests/cases/pr2/test_building.gd`
- `tests/cases/pr2/test_resource_and_worker.gd`
- `tests/support/test_case.gd`
- `tests/support/test_runner.gd`


##### `data/constants.json`（修改，整文件替换，54 行）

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
  "army_cap_t2": 24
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
func take_damage(amount: float, source: Node, attack_type: String = "normal") -> void:
	if dead:
		return
	var dealt := DamageTable.compute(amount, attack_type, stats.armor, stats.armor_type)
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


##### `scripts/core/world.gd`（修改，整文件替换，385 行）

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
## 工人会自动换成工人脚本（PR5 起英雄同理），所以一般不用传 script_override；
## 只有要做"把普通单位换成别的脚本"这种特殊事情时才传。
## pos 被别的单位占着或落在障碍里时，会挪到最近的空位。
func spawn_unit(stats_key: String, owner_player: PlayerState, pos: Vector2, script_override: GDScript = null) -> UnitScript:
	var unit: UnitScript = UNIT_SCENE.instantiate()
	var kind := DataRegistry.get_unit(stats_key).kind
	var script: GDScript = script_override
	if script == null and kind == "worker":
		script = WorkerScript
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


## 把弹道这类一次性节点加进世界
func add_effect(node: Node) -> Node:
	unit_root.add_child(node)
	return node
```


##### `scripts/systems/hero_command.gd`（修改，整文件替换，49 行）

```gdscript
extends Node
## 英雄指令：把鼠标和快捷键翻译成英雄的命令。
## 玩家只控英雄，所以不需要框选和编队。
##   右键        = 移动；点到敌人身上 = 攻击它
##   A 再左键    = 攻击移动（再按一次 A 取消）
##   S / H       = 停止 / 驻守
##   空格 / F1   = 镜头回到英雄

const UnitScript := preload("res://scripts/units/unit.gd")

var hero: UnitScript
var _pending_attack_move := false


## 关卡生成英雄后调用。英雄始终处于选中状态
func bind_hero(unit: UnitScript) -> void:
	hero = unit
	hero.is_selected = true


func _unhandled_input(event: InputEvent) -> void:
	if hero == null or not is_instance_valid(hero) or hero.dead:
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


## 是否正等着玩家点一个攻击移动的目标点（镜头 / 鼠标样式会用到）
func is_aiming_attack_move() -> bool:
	return _pending_attack_move
```


##### `scripts/units/unit.gd`（修改，整文件替换，744 行）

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
	if stats.mana > 0 and mana < stats.mana:
		mana = minf(stats.mana, mana + stats.mana_regen * delta)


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


## 目标是否还能打：活着、存在、和自己是敌对关系
func _target_valid(target: Node) -> bool:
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


## 受到伤害。amount 是对方掷出来的基础伤害，这里再乘克制倍率和护甲减免
func take_damage(amount: float, source: Node, attack_type: String = "normal") -> void:
	if dead:
		return
	var dealt := DamageTable.compute(amount, attack_type, get_armor(), stats.armor_type)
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
	# 尸体留一小会儿再淡出（PR9 换成死亡动画）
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


##### `scripts/units/worker.gd`（修改，整文件替换，282 行）

```gdscript
extends "res://scripts/units/unit.gd"
## 工人：采金、伐木、建造。不自动索敌。
## 势力 AI（faction_ai.gd）给它派活，之后它自己循环干到被叫走为止：
##   去资源点 -> 采集一段时间 -> 背着资源回主基地 -> 交付 -> 再去资源点
## 采集和建造必须真的走到点，所以不走"接近就算到"的规则（_path_to 的第二个参数传 false）。

const BuildingScript := preload("res://scripts/buildings/building.gd")

enum Job { NONE, TO_NODE, WORKING, TO_DEPOT, TO_SITE, CONSTRUCTING }

## 路径走完却没够着目标时，最多重新走这么多次，超过就停下等 AI 重新派活
const MAX_APPROACH_RETRIES := 6

var job: int = Job.NONE
var resource_type: String = ""     # "gold" / "lumber"，正在采什么
var resource_node: Node = null
var depot: BuildingScript = null    # 交付资源的主基地
var site: BuildingScript = null     # 正在建造的建筑
var carry_type: String = ""
var carry_amount: int = 0
var slot: int = 0                   # 采集站位槽位：同一个资源点上的工人用它错开

var _work_left: float = 0.0
var _approach_retries: int = 0
var _gold_per_trip: float = 10.0
var _lumber_per_trip: float = 10.0
var _mine_time: float = 2.0
var _chop_time: float = 4.0


func setup(stats_key: String, owner_player: PlayerState) -> void:
	super.setup(stats_key, owner_player)
	var eco: Dictionary = DataRegistry.constants.get("economy", {})
	_gold_per_trip = float(eco.get("gold_per_trip", 10))
	_lumber_per_trip = float(eco.get("lumber_per_trip", 10))
	_mine_time = float(eco.get("mine_time", 2.0))
	_chop_time = float(eco.get("chop_time", 4.0))


# ---------------------------------------------------------------------------
# 指令（势力 AI 调用）
# ---------------------------------------------------------------------------

## 去采某个资源点。depot 留空时自动找最近的主基地
func order_gather(node: Node, depot_node: BuildingScript = null, slot_index: int = -1) -> void:
	if node == null or not is_instance_valid(node) or node.is_depleted():
		_go_idle()
		return
	_leave_site()
	resource_node = node
	resource_type = node.resource_kind()
	if depot_node != null:
		depot = depot_node
	elif depot == null or not is_instance_valid(depot):
		depot = World.nearest_depot(player, global_position)
	if depot == null:
		_go_idle()
		return
	if slot_index >= 0:
		slot = slot_index
	_approach_retries = 0
	job = Job.TO_NODE
	state = State.MOVE
	_path_to(resource_node.harvest_point_near(global_position, slot), false)


## 去建某个建筑（已经放好的工地）
func order_construct(building: BuildingScript) -> void:
	if building == null or not is_instance_valid(building) or building.is_constructed:
		return
	_leave_site()
	site = building
	site.register_builder(self)
	_approach_retries = 0
	job = Job.TO_SITE
	state = State.MOVE
	_path_to(site.approach_point(global_position, 22.0), false)


## 手上的活全放下，原地待命
func cancel_job() -> void:
	_leave_site()
	_go_idle()


func is_busy() -> bool:
	return job != Job.NONE


## 采集、送资源、建造时返回 true（正在工地路上也算）
func is_constructing() -> bool:
	return job == Job.TO_SITE or job == Job.CONSTRUCTING


func _go_idle() -> void:
	job = Job.NONE
	_clear_path()
	_set_idle()


func _leave_site() -> void:
	if site != null and is_instance_valid(site):
		site.unregister_builder(self)
	site = null


# ---------------------------------------------------------------------------
# 每帧
# ---------------------------------------------------------------------------

func _tick_state(delta: float) -> void:
	match job:
		Job.TO_NODE:
			_tick_to_node(delta)
		Job.WORKING:
			_tick_working(delta)
		Job.TO_DEPOT:
			_tick_to_depot(delta)
		Job.TO_SITE:
			_tick_to_site(delta)
		Job.CONSTRUCTING:
			_tick_constructing(delta)
		_:
			super._tick_state(delta)


func _tick_to_node(delta: float) -> void:
	if _node_gone():
		if not _retarget_node():
			_go_idle()
			return
	if _follow_path(delta):
		if _in_reach(resource_node):
			job = Job.WORKING
			_work_left = _mine_time if resource_type == "gold" else _chop_time
		elif _retry_approach(resource_node.harvest_point_near(global_position, slot)):
			pass
		else:
			_go_idle()


func _tick_working(delta: float) -> void:
	velocity = Vector2.ZERO
	if _node_gone():
		# 还没采完资源就没了（树被别人砍倒）：直接回去
		_head_home()
		return
	_face_point(resource_node.center())
	_work_left -= delta
	if _work_left <= 0.0:
		var per_trip := _gold_per_trip if resource_type == "gold" else _lumber_per_trip
		carry_type = resource_type
		carry_amount = int(resource_node.take(per_trip))
		_head_home()


func _tick_to_depot(delta: float) -> void:
	if _depot_gone():
		depot = World.nearest_depot(player, global_position)
		if depot == null:
			_go_idle()
			return
		_approach_retries = 0
		_path_to(_drop_point(), false)
	if _follow_path(delta):
		if _in_reach(depot):
			_deposit()
			_back_to_node()
		elif _retry_approach(_drop_point()):
			pass
		else:
			_go_idle()


func _tick_to_site(delta: float) -> void:
	if _site_done():
		_resume_gather()
		return
	if _follow_path(delta):
		if _in_reach(site):
			job = Job.CONSTRUCTING
		elif _retry_approach(site.approach_point(global_position, 22.0)):
			pass
		else:
			_resume_gather()


func _tick_constructing(delta: float) -> void:
	if _site_done():
		_resume_gather()
		return
	velocity = Vector2.ZERO
	_face_point(site.center())
	site.add_build_progress(delta)


# ---------------------------------------------------------------------------
# 内部
# ---------------------------------------------------------------------------

func _node_gone() -> bool:
	return resource_node == null or not is_instance_valid(resource_node) or resource_node.is_depleted()


func _depot_gone() -> bool:
	return depot == null or not is_instance_valid(depot) or depot.dead or not depot.is_constructed


func _site_done() -> bool:
	return site == null or not is_instance_valid(site) or site.dead or site.is_constructed


## 站的地方够不够得着目标（资源的占地矩形，或建筑）
func _in_reach(node: Node) -> bool:
	var r: Rect2 = node.rect() if node is BuildingScript else Rect2(node.global_position, PathGrid.cells_to_rect(node.cells).size)
	var nearest := global_position.clamp(r.position, r.end)
	return global_position.distance_to(nearest) <= stats.radius + 30.0


## 走完路径却没够着：再走一次。返回 false = 重试太多次，放弃
func _retry_approach(target: Vector2) -> bool:
	_approach_retries += 1
	if _approach_retries > MAX_APPROACH_RETRIES:
		return false
	_path_to(target, false)
	return true


func _drop_point() -> Vector2:
	return depot.approach_point(global_position, 22.0)


func _head_home() -> void:
	_approach_retries = 0
	job = Job.TO_DEPOT
	_path_to(_drop_point(), false)


func _deposit() -> void:
	if carry_amount > 0:
		player.add_resource(carry_type, carry_amount)
		World.resource_delivered.emit(player, carry_type, carry_amount)
	carry_amount = 0
	carry_type = ""


func _back_to_node() -> void:
	if _node_gone() and not _retarget_node():
		_go_idle()
		return
	_approach_retries = 0
	job = Job.TO_NODE
	_path_to(resource_node.harvest_point_near(global_position, slot), false)


## 资源枯竭后找同类的最近一个。返回 false = 附近没有了
func _retarget_node() -> bool:
	if resource_type == "":
		return false
	var node = World.find_resource(resource_type, global_position, 2400.0)
	if node == null:
		return false
	order_gather(node, depot, slot)
	return true


## 建造结束后回去接着采原来的资源
func _resume_gather() -> void:
	_leave_site()
	if not _retarget_node():
		_go_idle()


func _face_point(target: Vector2) -> void:
	if absf(target.x - global_position.x) > 4.0:
		body_sprite.flip_h = target.x < global_position.x


## 死亡时把自己从工地名单里去掉，势力 AI 会另派人来建
func _on_death() -> void:
	_leave_site()
	job = Job.NONE
```


##### `tests/cases/pr2/test_building.gd`（修改，整文件替换，220 行）

```gdscript
extends "res://tests/support/test_case.gd"
## PR2 验收（建筑）：建成登记与人口、接近点、生产队列规则、按时出兵、取消退款、
## 主基地训练出的是工人、研究升级、主基地升二本。

const WorkerScript := preload("res://scripts/units/worker.gd")

const MAP := Rect2(0, 0, 1600, 1600)

var player: PlayerState
var hall
var trained: Array = []          # 每次出兵记录 [建筑, 单位]


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 13
	player = World.add_player(World.TEAM_ALLY, "human", 500, 150)
	hall = World.spawn_building("hu_town_hall", player, Rect2i(8, 8, 4, 4), 1.0)
	trained = []
	listen(World.unit_trained, func(b, u) -> void: trained.append([b, u]))


## 直接把一栋建筑建好，省得测试里等
func _finish(building) -> void:
	building.add_build_progress(10000.0)


func test_completed_building_registers() -> void:
	await frames(1)
	eq(player.food_cap, 12, "城镇大厅提供 12 人口")
	ok(World.buildings.has(hall), "登记到世界")
	eq(hall.rect(), Rect2(256, 256, 128, 128), "占地矩形")
	eq(hall.center(), Vector2(320, 320), "中心")
	ok(PathGrid.is_solid(Vector2i(8, 8)) and PathGrid.is_solid(Vector2i(11, 11)), "占地格是障碍")
	ok(not PathGrid.is_solid(Vector2i(12, 8)), "旁边一格不是障碍")
	ok(hall.stats.is_depot, "是资源交付点")
	ok(hall.is_constructed, "开局的主基地是建好的")
	var p: Vector2 = hall.approach_point(Vector2(600, 320))
	ok(not hall.rect().has_point(p), "接近点在建筑外面")
	var on_wall: Vector2 = p.clamp(hall.rect().position, hall.rect().end)
	ok(p.distance_to(on_wall) >= 19.0, "接近点离墙约 20 像素（工人的半径之外）")
	var inside: Vector2 = hall.approach_point(Vector2(320, 320))
	ok(not hall.rect().has_point(inside), "从建筑内部问接近点，也给一个外面的点")
	var exit_point: Vector2 = hall.exit_point_toward(Vector2(900, 900))
	ok(not hall.rect().has_point(exit_point), "出兵点在建筑外面")
	ok(exit_point.y > hall.rect().position.y, "出兵点朝目标方向")


func test_construction_progress() -> void:
	var site = World.spawn_building("hu_farm", player, Rect2i(14, 6, 2, 2), 0.0)
	var completed_count := [0]
	site.completed.connect(func(_b) -> void: completed_count[0] += 1)
	var hp_before: float = site.hp
	for i in 350:
		site.add_build_progress(0.1)
		ok(site.hp >= hp_before, "建造中血量只涨不跌")
		hp_before = site.hp
		if site.is_constructed:
			break
	ok(site.is_constructed, "35 秒建完农场")
	eq(completed_count[0], 1, "建成时发一次 completed 信号")
	eq(player.food_cap, 12 + 6, "建成后提供人口")


func test_queue_rules() -> void:
	var barracks = World.spawn_building("hu_barracks", player, Rect2i(14, 8, 3, 3), 0.0)
	ok(not barracks.can_queue_unit("hu_footman"), "没建好不能训练")
	_finish(barracks)
	ok(barracks.can_queue_unit("hu_footman"), "建好后能训练步兵")
	ok(not barracks.can_queue_unit("hu_peasant"), "兵营不能训练农民")
	ok(not barracks.can_queue_unit("hu_priest"), "兵营不能训练牧师（要在神秘圣地）")
	ok(not barracks.can_queue_unit("hu_rifleman"), "没有铁匠铺不能训练火枪手")
	var cap := player.food_cap
	player.food_cap = player.food_used
	ok(not barracks.can_queue_unit("hu_footman"), "人口不够不能训练")
	player.food_cap = cap
	player.gold = 10
	ok(not barracks.can_queue_unit("hu_footman"), "钱不够不能训练")
	ok(not barracks.queue_unit("hu_footman"), "排队失败")
	player.gold = 500
	ok(barracks.queue_unit("hu_footman"), "排队成功")
	eq(player.gold, 500 - 135, "下单时扣钱")
	eq(barracks.queue.size(), 1, "队列里有 1 个")
	# 人口：已在场的 + 队列里排着的，不能超过上限
	player.food_cap = player.food_used + 2
	ok(not barracks.can_queue_unit("hu_footman"), "队列里排着的单位也占人口")
	player.gold = 100000
	player.food_cap = 100
	for i in 4:
		barracks.queue_unit("hu_footman")
	eq(barracks.queue.size(), 5, "队列最多 5 个")
	ok(not barracks.queue_unit("hu_footman"), "满了不能再排")
	eq(barracks.queued_food(), 10, "队列里的单位一共占 10 人口")


func test_food_is_reserved_across_buildings() -> void:
	# 修复前的 bug：每栋建筑只算自己队列里的人口，几栋建筑同时排队会超出人口上限
	var barracks_a = World.spawn_building("hu_barracks", player, Rect2i(14, 8, 3, 3), 0.0)
	var barracks_b = World.spawn_building("hu_barracks", player, Rect2i(14, 14, 3, 3), 0.0)
	_finish(barracks_a)
	_finish(barracks_b)
	player.gold = 5000
	player.food_cap = player.food_used + 5        # 只够出 2 个步兵（各 2 人口）多 1
	ok(barracks_a.queue_unit("hu_footman"), "第一个兵营排一个步兵")
	ok(barracks_b.queue_unit("hu_footman"), "第二个兵营排一个步兵")
	ok(not barracks_a.queue_unit("hu_footman"), "第三个会被人口上限挡住，哪怕它排在另一栋建筑里")
	ok(not barracks_b.queue_unit("hu_footman"), "另一栋也排不进")
	eq(World.queued_food(player), 4, "队列里一共占 4 人口")
	await seconds(22.0)
	eq(trained.size(), 2, "只出了两个")
	eq(player.food_used, 4, "占 4 人口，没有超上限")


func test_trains_unit_in_time() -> void:
	var barracks = World.spawn_building("hu_barracks", player, Rect2i(14, 8, 3, 3), 0.0)
	_finish(barracks)
	barracks.rally_point = Vector2(900, 320)
	barracks.queue_unit("hu_footman")
	await seconds(10.0)
	eq(trained.size(), 0, "步兵要训练 20 秒，10 秒时还没出来")
	eq(barracks.queue.size(), 1, "还在队列里")
	await seconds(12.0)
	eq(trained.size(), 1, "22 秒后训练出 1 个")
	eq(barracks.queue.size(), 0, "出营后从队列移除")
	var unit = trained[0][1]
	ok(is_instance_valid(unit), "新兵存在")
	if not is_instance_valid(unit):
		return
	eq(unit.stats.key, "hu_footman", "训练的是步兵")
	ok(trained[0][0] == barracks, "信号里带的是出它的建筑")
	ok(World.alive_units_of(player).has(unit), "新兵登记到世界")
	eq(player.food_used, 2, "新兵占 2 人口")
	ok(unit.global_position.distance_to(barracks.center()) > 60.0, "新兵出生在兵营外面")
	await seconds(3.0)
	ok(unit.global_position.x > 600.0, "新兵朝集结点走")


func test_cancel_queue_refunds() -> void:
	var barracks = World.spawn_building("hu_barracks", player, Rect2i(14, 8, 3, 3), 0.0)
	_finish(barracks)
	player.food_cap = 100
	barracks.queue_unit("hu_footman")
	barracks.queue_unit("hu_footman")
	eq(player.gold, 500 - 135 * 2, "两个都扣了钱")
	barracks.cancel_queue(1)
	eq(player.gold, 500 - 135, "取消后退款")
	eq(barracks.queue, ["hu_footman"] as Array[String], "队列里剩一个步兵")
	await seconds(22.0)
	eq(trained.size(), 1, "只出了没取消的那个")
	eq(player.gold, 500 - 135, "出兵时不会再扣一次钱")


func test_hall_trains_worker() -> void:
	hall.queue_unit("hu_peasant")
	eq(player.gold, 500 - 75, "农民 75 金")
	await seconds(17.0)
	eq(trained.size(), 1, "15 秒训练出农民")
	var unit = trained[0][1]
	ok(unit is WorkerScript, "主基地训练出的农民是工人脚本")
	ok(not unit.is_busy(), "没有 AI 派活时，新农民先待命")


func test_research() -> void:
	var smith = World.spawn_building("hu_blacksmith", player, Rect2i(14, 14, 3, 3), 0.0)
	_finish(smith)
	var footman = World.spawn_unit("hu_footman", player, Vector2(700, 700))
	await frames(2)
	near(footman.modifiers.get_value("attack_damage"), 12.5, 0.001, "升级前步兵平均伤害 12.5")
	near(footman.modifiers.get_value("armor"), 2.0, 0.001, "升级前步兵 2 护甲")
	ok(not smith.can_start_research("armor_bogus"), "不认识的升级不能研究")
	player.gold = 10
	ok(not smith.can_start_research("attack"), "没钱不能研究")
	player.gold = 500
	ok(smith.start_research("attack"), "开始研究攻击")
	eq(player.gold, 400, "研究扣 100 金")
	eq(player.lumber, 100, "研究扣 50 木")
	ok(smith.is_busy(), "研究中")
	ok(not smith.start_research("attack"), "同一时间只能研究一项")
	ok(not smith.start_research("armor"), "研究中不能再排别的")
	await seconds(62.0)
	eq(player.upgrade_level("attack"), 1, "60 秒后攻击升到 1 级")
	ok(not smith.is_busy(), "研究完成后空闲")
	near(footman.modifiers.get_value("attack_damage"), 14.0, 0.001, "已经在场的步兵攻击 +1.5")
	near(footman.modifiers.get_value("armor"), 2.0, 0.001, "护甲升级没研究，护甲不变")
	var later = World.spawn_unit("hu_footman", player, Vector2(720, 700))
	await frames(1)
	near(later.modifiers.get_value("attack_damage"), 14.0, 0.001, "之后生成的步兵也带加成")
	player.gold = 5000
	player.lumber = 5000
	ok(not smith.can_start_research("attack"), "2 级攻击要二本才能研究")
	ok(smith.start_research("armor"), "可以研究护甲")
	await seconds(62.0)
	eq(player.upgrade_level("armor"), 1, "护甲升到 1 级")
	near(footman.modifiers.get_value("armor"), 4.0, 0.001, "步兵护甲 +2")
	player.tier = 2
	ok(smith.can_start_research("attack"), "二本后可以研究 2 级攻击")
	player.upgrades["attack"] = 2
	ok(not smith.can_start_research("attack"), "升满后不能再研究")


func test_hall_upgrade_to_tier2() -> void:
	await frames(1)
	player.lumber = 300
	ok(hall.can_upgrade_hall(), "可以升二本")
	ok(hall.start_hall_upgrade(), "开始升级")
	eq(player.gold, 500 - 320, "升级扣 320 金")
	eq(player.lumber, 300 - 210, "升级扣 210 木")
	ok(hall.is_busy(), "升级中")
	ok(not hall.start_research("attack"), "升级中不能做别的")
	await seconds(80.0)
	eq(player.tier, 1, "80 秒时还没升完")
	await seconds(62.0)
	eq(player.tier, 2, "140 秒后进入二本")
	eq(hall.stats.key, "hu_keep", "主基地变成主城堡")
	eq(player.food_cap, 14, "二本主基地提供 14 人口")
	ok(hall.is_constructed, "仍然是建好的状态")
	ok(not hall.is_busy(), "升级完成后空闲")
	ok(not hall.can_upgrade_hall(), "首版只到二本，不能继续升")
	eq(World.buildings_of(player).size(), 1, "升级是原地替换，不会多出一栋建筑")
```


##### `tests/cases/pr2/test_resource_and_worker.gd`（修改，整文件替换，172 行）

```gdscript
extends "res://tests/support/test_case.gd"
## PR2 验收（资源与工人）：资源点占格与采集点、工人采金循环、伐木循环、
## 资源枯竭后换目标、工人建造、建完后回去接着采、多个工人一起建更快。

const ResourceScript := preload("res://scripts/buildings/resource_node.gd")
const WorkerScript := preload("res://scripts/units/worker.gd")

const MAP := Rect2(0, 0, 1600, 1600)

var player: PlayerState
var hall
var deliveries: Array = []       # 每次交付记录 [资源种类, 数量]


func setup() -> void:
	World.reset()
	PathGrid.setup(MAP)
	World.rng.seed = 11
	player = World.add_player(World.TEAM_ALLY, "human", 500, 150)
	hall = World.spawn_building("hu_town_hall", player, Rect2i(8, 8, 4, 4), 1.0)
	deliveries = []
	listen(World.resource_delivered, func(_p, kind: String, amount: int) -> void:
		deliveries.append([kind, amount]))


## 主基地在格子 (8..11, 8..11)，也就是像素 (256..384, 256..384)
func test_gold_mine_setup() -> void:
	var mine = World.spawn_resource(ResourceScript.Kind.GOLD, Rect2i(6, 16, 3, 3), 2500.0)
	await frames(1)
	eq(mine.resource_kind(), "gold", "种类是金矿")
	ok(PathGrid.is_solid(Vector2i(7, 17)), "金矿占的格子是障碍")
	ok(not PathGrid.is_solid(Vector2i(5, 17)), "金矿旁边的格子能走")
	ok(World.resource_nodes.has(mine), "登记到世界的资源列表")
	var point: Vector2 = mine.harvest_point_near(Vector2(320, 400))
	ok(not PathGrid.is_solid_at(point), "采集点不在障碍里")
	ok(not Rect2(192, 512, 96, 96).has_point(point), "采集点在金矿外面")
	var other: Vector2 = mine.harvest_point_near(Vector2(320, 400), 1)
	ok(point != other, "站位槽位不同，采集点错开")
	near(mine.take(10.0), 10.0, 0.001, "取走 10 金")
	near(mine.amount_left, 2490.0, 0.001, "剩 2490")
	mine.amount_left = 5.0
	near(mine.take(10.0), 5.0, 0.001, "只剩 5 时最多取 5")
	ok(mine.is_depleted(), "取完就枯竭")
	near(mine.take(10.0), 0.0, 0.001, "枯竭后取不到")
	ok(PathGrid.is_solid(Vector2i(7, 17)), "枯竭的金矿仍然是障碍")


func test_tree_depleted_frees_cell() -> void:
	var tree = World.spawn_resource(ResourceScript.Kind.LUMBER, Rect2i(20, 20, 1, 1), 40.0)
	await frames(1)
	ok(PathGrid.is_solid(Vector2i(20, 20)), "树占的格子是障碍")
	tree.take(40.0)
	ok(tree.is_depleted(), "砍完的树枯竭")
	ok(not World.resource_nodes.has(tree), "枯竭的树从资源列表移除")
	ok(not PathGrid.is_solid(Vector2i(20, 20)), "树倒了，格子能走了")
	await frames(2)
	ok(not is_instance_valid(tree), "树节点被释放")


func test_spawned_worker_is_worker() -> void:
	var w = World.spawn_worker("hu_peasant", player, Vector2(430, 320))
	await frames(1)
	ok(w is WorkerScript, "spawn_worker 生成的是工人脚本")
	ok(not w.stats.can_fight, "工人不自动索敌")
	ok(not w.is_busy(), "刚出生没有活")
	eq(player.food_used, 1, "工人占 1 人口")


func test_gold_cycle() -> void:
	var mine = World.spawn_resource(ResourceScript.Kind.GOLD, Rect2i(6, 16, 3, 3), 5000.0)
	var w = World.spawn_worker("hu_peasant", player, Vector2(340, 420))
	await frames(2)
	w.order_gather(mine, hall, 0)
	eq(w.job, WorkerScript.Job.TO_NODE, "下令后去资源点")
	eq(w.resource_type, "gold", "采的是金")
	# 一趟：走到矿边 -> 采 1 秒 -> 走回主基地 -> 交付。这段距离很近，一趟两秒多
	await seconds(30.0)
	var trips := deliveries.size()
	ok(trips >= 6, "30 秒内至少交付 6 趟金子，实际 %d" % trips)
	# 一趟至少要走过去、采 1 秒、走回来，30 秒不该超过 15 趟；超过说明资源凭空产生
	ok(trips <= 15, "30 秒内不该超过 15 趟，实际 %d" % trips)
	eq(player.gold, 500 + 10 * trips, "每趟 10 金")
	ok(w.is_busy(), "工人一直在循环干活")
	for d in deliveries:
		eq(d[0], "gold", "交付的是金子")
		eq(d[1], 10, "每趟数量是 10")


func test_lumber_cycle() -> void:
	var tree = World.spawn_resource(ResourceScript.Kind.LUMBER, Rect2i(13, 9, 1, 1), 100.0)
	var w = World.spawn_worker("hu_peasant", player, Vector2(430, 310))
	await frames(2)
	w.order_gather(tree, hall, 0)
	eq(w.resource_type, "lumber", "采的是木")
	await seconds(25.0)
	var trips := deliveries.size()
	ok(trips >= 3, "25 秒内至少交付 3 趟木头，实际 %d" % trips)
	eq(player.lumber, 150 + 10 * trips, "每趟 10 木")
	near(tree.amount_left, 100.0 - 10.0 * trips, 0.001, "树的木材相应减少")


func test_worker_retargets_when_depleted() -> void:
	# 第一棵树只够采一趟，采完工人要自己换到第二棵
	var tree_a = World.spawn_resource(ResourceScript.Kind.LUMBER, Rect2i(13, 9, 1, 1), 10.0)
	var tree_b = World.spawn_resource(ResourceScript.Kind.LUMBER, Rect2i(13, 12, 1, 1), 100.0)
	var w = World.spawn_worker("hu_peasant", player, Vector2(430, 310))
	await frames(2)
	w.order_gather(tree_a, hall, 0)
	await seconds(20.0)
	ok(not is_instance_valid(tree_a), "第一棵树被砍倒")
	ok(w.is_busy(), "工人没有闲下来")
	if is_instance_valid(w.resource_node):
		eq(w.resource_node, tree_b, "换到了第二棵树")
	ok(player.lumber >= 150 + 20, "两棵树都采到了，实际多了 %d 木" % (player.lumber - 150))


func test_worker_constructs() -> void:
	var site = World.spawn_building("hu_farm", player, Rect2i(14, 6, 2, 2), 0.0)
	await frames(1)
	ok(not site.is_constructed, "刚放下的建筑没建好")
	near(site.progress, 0.0, 0.001, "进度是 0")
	ok(site.hp < site.max_hp() * 0.2, "刚放下的建筑只有一成血")
	ok(PathGrid.is_solid(Vector2i(14, 6)), "工地已经占了格子")
	var w = World.spawn_worker("hu_peasant", player, Vector2(520, 260))
	await frames(2)
	var food_before := player.food_cap
	w.order_construct(site)
	ok(site.builders.has(w), "工人登记为建造者")
	ok(w.is_constructing(), "工人在建造")
	var built: bool = await wait_until(func() -> bool: return not is_instance_valid(site) or site.is_constructed, 60 * 60)
	ok(built, "一分钟内建完农场（建造时间 35 秒，加上走路）")
	ok(site.is_constructed, "农场建成")
	eq(player.food_cap, food_before + 6, "建成后提供 6 人口")
	near(site.hp, site.max_hp(), 0.001, "建成后血量回满")
	await frames(5)
	ok(not site.builders.has(w), "建完后工人不再登记为建造者")
	ok(not w.is_busy(), "没安排后续采集的工人，建完后待命")


func test_builder_resumes_gathering() -> void:
	var mine = World.spawn_resource(ResourceScript.Kind.GOLD, Rect2i(6, 16, 3, 3), 5000.0)
	var w = World.spawn_worker("hu_peasant", player, Vector2(340, 420))
	await frames(2)
	w.order_gather(mine, hall, 0)
	await seconds(3.0)
	var site = World.spawn_building("hu_farm", player, Rect2i(14, 6, 2, 2), 0.0)
	w.order_construct(site)
	ok(w.is_constructing(), "被叫去建造")
	await wait_until(func() -> bool: return not is_instance_valid(site) or site.is_constructed, 60 * 60)
	await frames(10)
	ok(w.is_busy() and w.resource_type == "gold", "建完后回去接着采金（job=%d，type=%s）" % [w.job, w.resource_type])


func test_two_builders_are_faster() -> void:
	var solo = World.spawn_building("hu_barracks", player, Rect2i(14, 8, 3, 3), 0.0)
	var w1 = World.spawn_worker("hu_peasant", player, Vector2(520, 300))
	w1.order_construct(solo)
	await frames(2)
	for i in 300:
		solo.add_build_progress(0.1)
	near(solo.progress, 30.0 / 60.0, 0.05, "一个工人建 30 秒，进度一半")
	var duo = World.spawn_building("hu_barracks", player, Rect2i(14, 14, 3, 3), 0.0)
	var w2 = World.spawn_worker("hu_peasant", player, Vector2(520, 500))
	var w3 = World.spawn_worker("hu_peasant", player, Vector2(560, 500))
	duo.register_builder(w2)
	duo.register_builder(w3)
	for i in 300:
		duo.add_build_progress(0.1)
		duo.add_build_progress(0.1)
	# 两个工人效率是 1.6 倍：30 秒建了 48 秒的量
	near(duo.progress, 48.0 / 60.0, 0.05, "两个工人建 30 秒，进度八成")
	ok(duo.progress > solo.progress, "两个工人比一个快")
```


##### `tests/support/test_case.gd`（修改，整文件替换，78 行）

```gdscript
extends RefCounted
## 测试用例基类。测试文件用路径继承它：
##   extends "res://tests/support/test_case.gd"
## 每个以 test_ 开头的方法是一个测试，运行器会逐个调用；方法里可以 await frames(n) / seconds(s)。

var tree: SceneTree
var case_name: String = ""
var failures: Array[String] = []
var checks: int = 0
var _connections: Array = []       # 本测试用 listen() 连上的信号，测试结束时自动断开


## 每个测试开始前调用，可覆盖
func setup() -> void:
	pass


## 每个测试结束后调用（无论成功失败）。子类覆盖时必须先调用 super.teardown()
func teardown() -> void:
	for connection in _connections:
		var sig: Signal = connection[0]
		var callback: Callable = connection[1]
		if sig.is_connected(callback):
			sig.disconnect(callback)
	_connections = []


## 在测试里监听信号一律用这个，不要直接 sig.connect(...)：
## autoload 上的信号在整个进程里都活着，直接连上的匿名函数在测试结束后不会断开，
## 下一个测试再触发它时，回调里引用的节点可能已经被释放了，会报
## "Lambda capture at index 0 was freed"。
func listen(sig: Signal, callback: Callable) -> void:
	sig.connect(callback)
	_connections.append([sig, callback])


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


## 等到 condition() 返回 true，或超过 max_frames 帧。返回是否等到了。
## condition 里引用的节点可能已被释放，调用方要自己判断 is_instance_valid
func wait_until(condition: Callable, max_frames: int) -> bool:
	for i in max_frames:
		if condition.call():
			return true
		await frames(1)
	return condition.call()
```


##### `tests/support/test_runner.gd`（修改，整文件替换，70 行）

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


## 返回 true = 全部通过。一个测试都没运行也算失败（说明测试文件没加载上）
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
	return total_failures == 0 and ran > 0


func _run_file(path: String) -> void:
	var script: GDScript = load(path)
	# 有语法错误的脚本 load() 也能拿到对象，但一个测试方法都列不出来。所以两者都查
	if script == null or not script.can_instantiate():
		total_failures += 1
		print("加载失败（先用 tests/check_scripts.gd 看是哪一行）: %s" % path)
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

1. 按第 3 节新建或替换文件。
2. `tools\verify.bat`。
3. 跑 12 分钟模拟，确认运营没有被战斗系统弄坏：`"E:\godot\tools\godot461\Godot_v4.6.1-stable_win64_console.exe" --headless --fixed-fps 60 --path . res://scenes/dev/sim_ai_vs_ai.tscn -- --minutes=12`
4. 带窗口运行主场景：`"E:\godot\tools\godot461\Godot_v4.6.1-stable_win64_console.exe" --path .`

## 7. 验证

### 7.1 自动验证

`tools\verify.bat`：

```
== 脚本检查：38 个文件，0 个失败 ==
...
test_combat.gd
      （会战：用时 xx 秒，友方剩 x，敌方剩 x）
test_damage_flow.gd
== 测试结束：运行 73 个，检查 1127 次，失败 0 次，耗时 x.x 秒 ==
[verify] ALL PASSED
```

测试覆盖了什么：

| 文件 | 测什么 |
|---|---|
| `test_damage_flow.gd` | 克制表和护甲公式确实接到了实际伤害上（7 种攻击类型 × 几种护甲）、升级后伤害变高、死亡只发生一次且人口退还、治疗不超上限、眩晕和减速、建筑受伤（城甲减免）与摧毁、工地能被拆、工人死后从工地名单移除、鼠标点选敌人、索敌不看自己人 |
| `test_combat.gd` | 近战对打（兽人步兵约 39 秒打死步兵，和 War3 的慢节奏一致）、远程弹道（飞行中不掉血、走进射程才开火）、待命自动索敌并回站岗点、索敌范围外不理、追出 320 像素放弃、明确攻击没有距离限制、攻击移动打完继续走、驻守不动、普通移动不理敌人、停止取消攻击、防御塔只打射程内的、塔被拆后停火、三个兽人步兵拆农场、**10 对 10 的小会战能分出胜负且没人卡住** |

会战测试用混合部队（8 近战 + 2 远程对 8 近战 + 2 远程），双方攻击移动到同一点。括号里那行是参考信息，谁赢不重要，重要的是 3 分钟内有一方被全歼、幸存者最后都待命。

12 分钟模拟的预期：`SIM RESULT: PASS`，20 行"通过"。PR3 之后单位的行为变了（会自动索敌），时间线会和 PR2 略有不同：

```
[SIM 12:00] human 金770 木2310 人口62/68 农12 兵24 T2
[SIM 12:00] orc 金490 木1905 人口71/71 农12 兵26 T2
```

升二本：友方约 5.7 分钟，敌方约 5.3 分钟。全程 32 到 36 秒。

### 7.2 需要人眼确认

带窗口运行主场景。敌方基地在地图右上角，离英雄很远，先用镜头滚轮缩小、方向键把镜头移过去看，再把英雄派过去。

- [ ] 镜头缩到最小时能看到地图大部分。右上角的兽族基地里，农民在干活，兵站在集结点附近。
- [ ] 把英雄派到敌方基地附近。敌方士兵看到他（240 像素内）会冲过来打；英雄往回跑出一段距离后，士兵不再追，走回原位。
- [ ] 右键点一个敌方苦工：英雄停下，朝他发射一个黄色的小弹道；苦工掉血，头顶出现红色血条；苦工**不会**还手（工人不自动索敌）。打死他后，英雄原地待命，苦工的尸体变暗，一秒后消失。
- [ ] 右键点敌方的兽人地堡：英雄走到墙外打它。建筑头顶出现血条。血扣完后建筑消失。
- [ ] 走进敌方了望塔的射程：塔朝英雄发射弹道，英雄掉血。
- [ ] 按 A 再左键点敌方基地方向：效果和右键点空地一样是走过去，但**路上**遇到敌人会停下来打，打完继续走。
- [ ] 英雄血量见底后死亡、消失。这是预期的，PR3 里英雄还不会复活。
- [ ] 关闭窗口时控制台没有报错。

## 8. 验收清单

- [ ] `tools\verify.bat` 输出 `ALL PASSED`，38 / 73 / 1127 三个数字对上
- [ ] 模拟输出 `SIM RESULT: PASS`，含两行"全程没有超出人口上限"
- [ ] 两份输出里都没有 `SCRIPT ERROR` 或 `ERROR:` 开头的行
- [ ] 7.2 的八条都确认过
- [ ] `tools\verify.bat pr3` 能只跑 PR3 的测试

## 9. 易错点

1. **驻守的单位变成追击。** 见 4.3 第 1 条。症状是"驻守"的测试里单位跑出去了，状态变成了攻击。
2. **攻击移动打完就停在原地。** 见 4.3 第 2 条。
3. **眩晕之后命令丢了。** 见 4.3 第 3 条。测试里"眩晕结束后继续走"那条就是为此加的。
4. **`is_attacking()` 的定义。** 攻击移动途中打人时状态还是攻击移动，不是攻击。判断"手里有没有目标"要看 `attack_target`，不要只看状态。
5. **测试里用会反击的单位当靶子。** 想测"远程单位站着输出"，靶子却放了个兽族步兵：它自己会走过来把远程单位打死。靶子用敌方农民。
6. **单位死亡的那一帧就去查击杀者的状态。** 击杀者要到下一帧才会从攻击状态切回待命。先 `await frames(3)`。
7. **测试"停止"时靶子放在索敌范围里。** 停下之后单位马上又会自动攻击它，看起来像"停止没生效"。靶子要放在 240 像素以外。
8. **等待条件里写了会被释放的节点**（建筑被拆后节点就没了）。报 `Lambda capture at index 0 was freed`。用标志数组。
9. **测试里直接 `connect` 了全局单例的信号。** 用 `listen()`。这个 PR 给测试基类加了 `listen()` 和自动断开，之前 PR2 的两个测试文件也改成了用它。
10. **`_slow_value` 写成了 `_slow_value()`。** 把变量当函数调，报 `Member "_slow_value" is not a function`。
11. **测试里把农场建给了"进攻方"。** 兽人步兵去拆一栋兽族自己的农场，`issue_attack` 当然不接受。拆建筑测试里建筑要归另一方。
12. **用 `--script` 启动的诊断脚本里直接引用全局单例。** 见 PR0 易错点 2。
