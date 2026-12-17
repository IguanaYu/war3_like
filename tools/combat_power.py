# 战斗力计算器（combat_power.py）：用 data/ 里的数据表给单位、营地、英雄算一个“战力”数，
# 两队对打再算得分、得分区间和预计胜负。公式（v0，见 docs/design/数值实验记录.md 3.3 节）：
#   护甲减伤 red(a) = armor_coef × a ÷ (1 + armor_coef × a)；有效血 = 血 ÷ (1 − red(护甲))；
#   每秒输出 = (最小攻击 + 最大攻击) ÷ 2 ÷ 攻击间隔；没有攻击的单位每秒输出记 0，缺字段当 0。
#   单个单位战力 = √(有效血 × 每秒输出)；一队 = √(全队有效血之和 × 全队每秒输出之和)。
#   两队对打再乘克制表（damage_table.json）和对面护甲：得分 = 对面的每秒输出 × 在对面面前的有效血，
#   得分高的赢；赢的一方预计剩几成 = 1 − √(输的得分 ÷ 赢的得分)；
#   获胜概率 = 1 ÷ (1 + (对方得分 ÷ 自己得分) ^ win_exponent)；得分区间 = 得分 × interval。
# 系数在 tools/combat_power.json：第一版都没有标定，输出只能看大小和方向，不能当结论。
# 英雄按 heroes.json 的公式按等级算（血、护甲、攻击成长；护甲只算成长，和 scripts/data/tuning.gd 一致）；
# 技能表里第一个带 summon 的技能是召唤技能，不指定数量时按代打机器人学技能的顺序自动带：
# 1–2 级 1 个、3–4 级 2 个、5 级起 3 个；等级上限取 constants.json 的 hero.max_level。
# 单位的查法：依次在 wc3_units_buildings.units、camps.creeps、camps.units、skills.summons 里按 key 找。
# 只读数据表和系数文件，不改任何文件（--md 指定的输出除外）；只用 Python 自带库。
# 在工程根目录运行（-I 模式不 import 旁边的文件）：
#   python -I tools/combat_power.py units
#   python -I tools/combat_power.py camps
#   python -I tools/combat_power.py hero <英雄 key>
#   python -I tools/combat_power.py hero-vs-camps <英雄 key>:<等级>[:summons=<n>]
#   python -I tools/combat_power.py fight "<A 队>" "<B 队>"
# 队伍写成 key*数量,key*数量（数量省略算 1）；英雄写 hero:<英雄 key>:<等级>[:summons=<n>]。
# 任何一条命令都可以加 --md <输出文件>（UTF-8，换行用 \n）。
import json
import math
import os
import sys

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DATA_FILES = ("wc3_units_buildings.json", "camps.json", "skills.json",
              "heroes.json", "damage_table.json", "constants.json")
COEF_FILE = os.path.join("tools", "combat_power.json")

USAGE = ("用法（在工程根目录）：\n"
         "  python -I tools/combat_power.py units\n"
         "  python -I tools/combat_power.py camps\n"
         "  python -I tools/combat_power.py hero <英雄 key>\n"
         "  python -I tools/combat_power.py hero-vs-camps <英雄 key>:<等级>[:summons=<n>]\n"
         "  python -I tools/combat_power.py fight \"<A 队>\" \"<B 队>\"\n"
         "  python -I tools/combat_power.py check <arena.json>\n"
         "队伍写成 key*数量,key*数量（数量省略算 1），英雄写 hero:<英雄 key>:<等级>[:summons=<n>]；\n"
         "任何一条命令都可以加 --md <输出文件>。")

GROWTH_BY_PRIMARY = {"str": "strength_growth", "agi": "agility_growth", "int": "intelligence_growth"}


class Bad(Exception):
    """用法或者输入不对：打一行说明、退出码 2"""


# ---- 读文件 ----

def load_json(path, what):
    try:
        with open(path, encoding="utf-8") as handle:
            return json.load(handle)
    except OSError as err:
        raise Bad("读不到%s（%s）：%s" % (what, path, err))
    except ValueError as err:
        raise Bad("%s（%s）不是合法的 JSON：%s" % (what, path, err))


def load_all():
    data = {}
    for name in DATA_FILES:
        data[name] = load_json(os.path.join(ROOT, "data", name), "数据表 data/" + name)
    coef = load_json(os.path.join(ROOT, COEF_FILE), "系数文件 " + COEF_FILE)
    for field in ("armor_coef", "interval", "win_exponent"):
        if field not in coef:
            raise Bad("%s 里缺 %s" % (COEF_FILE, field))
    if not isinstance(coef["interval"], (list, tuple)) or len(coef["interval"]) != 2:
        raise Bad("%s 里 interval 要是两个数（得分的下限、上限倍数）" % COEF_FILE)
    return data, coef


def build_lookup(data):
    """单位的查法：依次在四个来源里按 key 找（跳过 _note 这类不是字典的项），先找到的算数"""
    sources = (data["wc3_units_buildings.json"].get("units"),
               data["camps.json"].get("creeps"),
               data["camps.json"].get("units"),
               data["skills.json"].get("summons"))
    lookup = {}
    for source in sources:
        if not isinstance(source, dict):
            continue
        for key, value in source.items():
            if isinstance(value, dict) and key not in lookup:
                lookup[key] = value
    return lookup


# ---- 公式的零件 ----

def num(unit, field):
    """字段缺失或者不是数就当 0，不要崩"""
    value = unit.get(field, 0)
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return 0.0
    return float(value)


def red(armor, coef):
    a = float(coef["armor_coef"]) * armor
    return a / (1 + a)


def ehp_of(unit, coef):
    return num(unit, "hp") / (1 - red(num(unit, "armor"), coef))


def dps_of(unit):
    """没有攻击的单位（攻击间隔、最大攻击、攻击类型缺一个就算没有）每秒输出记 0"""
    if num(unit, "attack_cooldown") <= 0 or num(unit, "damage_max") <= 0 or not unit.get("attack_type"):
        return 0.0
    return (num(unit, "damage_min") + num(unit, "damage_max")) / 2 / num(unit, "attack_cooldown")


def mult(table, attack_type, armor_type):
    """克制倍率：表里没有这一对就按 1（不加不减），数据表不该发生，缺失时不崩"""
    row = table.get(attack_type) if isinstance(table, dict) else None
    if not isinstance(row, dict) or armor_type not in row:
        return 1.0
    return float(row[armor_type]) / 100.0


def group_ehp_dps(group, units, coef):
    """group 是 [(key, 数量)]；返回全队有效血之和、全队每秒输出之和"""
    ehp = 0.0
    dps = 0.0
    for key, count in group:
        unit = units[key]
        ehp += ehp_of(unit, coef) * count
        dps += dps_of(unit) * count
    return ehp, dps


def group_power(group, units, coef):
    ehp, dps = group_ehp_dps(group, units, coef)
    return math.sqrt(max(0.0, ehp * dps))


def side_score(x, y, units, coef, table):
    """x 队在 y 队面前的得分 = x 对 y 的每秒输出 × x 在 y 面前的有效血。
    两处的平均都按 y 的每秒输出加权；y 没有输出时有效血一项记 有效血 × 100。"""
    ty = 0.0
    for key, count in y:
        ty += dps_of(units[key]) * count
    d = 0.0
    for key, count in x:
        ux = units[key]
        if ty > 0 and dps_of(ux) > 0:
            avg = 0.0
            for ykey, ycount in y:
                uy = units[ykey]
                avg += (dps_of(uy) * ycount / ty
                        * mult(table, ux.get("attack_type"), uy.get("armor_type"))
                        * (1 - red(num(uy, "armor"), coef)))
            d += dps_of(ux) * count * avg
    e = 0.0
    for key, count in x:
        ux = units[key]
        base = ehp_of(ux, coef) * count
        if ty > 0:
            eff = 0.0
            for ykey, ycount in y:
                uy = units[ykey]
                eff += dps_of(uy) * ycount / ty * mult(table, uy.get("attack_type"), ux.get("armor_type"))
            e += base / eff if eff > 0 else base * 100.0
        else:
            e += base * 100.0
    return d * e


def fight_scores(a, b, units, coef, table):
    return side_score(a, b, units, coef, table), side_score(b, a, units, coef, table)


# ---- 英雄和召唤物 ----

def hero_info_of(data, key):
    heroes = data["heroes.json"].get("heroes")
    info = heroes.get(key) if isinstance(heroes, dict) else None
    if not isinstance(info, dict):
        known = "、".join(sorted(heroes)) if isinstance(heroes, dict) else "读不出来"
        raise Bad("heroes.json 里没有英雄 %s（有的：%s）" % (key, known))
    return info


def max_level_of(data):
    hero = data["constants.json"].get("hero")
    try:
        return int(hero.get("max_level")) if isinstance(hero, dict) else 10
    except (TypeError, ValueError):
        return 10


def hero_unit(info, base, level, rules):
    """L 级英雄本体当一个单位：血、护甲、攻击按成长公式算（护甲只算成长），
    攻击类型、甲型、攻击间隔抄单位表里的本体。攻击存成 min=max=平均值。"""
    steps = level - 1
    primary = str(info.get("primary") or "str")
    attack_growth = GROWTH_BY_PRIMARY.get(primary, "strength_growth")
    hp = num(info, "base_hp") + (num(info, "strength") + num(info, "strength_growth") * steps) * num(rules, "hp_per_str")
    armor = num(info, "base_armor") + num(info, "agility_growth") * steps * num(rules, "armor_per_agi")
    attack = (num(base, "damage_min") + num(base, "damage_max")) / 2 + num(info, attack_growth) * steps
    unit = dict(base)
    unit["hp"] = hp
    unit["armor"] = armor
    unit["damage_min"] = attack
    unit["damage_max"] = attack
    unit["name_cn"] = "%s%d级" % (str(info.get("name_cn") or base.get("name_cn") or info.get("key") or "英雄"), level)
    return unit


def summon_key_of(info, data):
    """英雄技能表里第一个带 summon 的技能就是召唤技能；没有返回 None"""
    skills = data["skills.json"].get("skills")
    for name in info.get("skills") or []:
        entry = skills.get(name) if isinstance(skills, dict) else None
        if isinstance(entry, dict) and entry.get("summon"):
            return str(entry["summon"])
    return None


def auto_summons(level):
    """代打机器人学技能的顺序：1–2 级 1 个、3–4 级 2 个、5 级起 3 个"""
    return 1 if level <= 2 else (2 if level <= 4 else 3)


def hero_team(data, units, coef, key, level, summons):
    """英雄（可带召唤物）编成一队。英雄本体按等级生成合成单位，登记进 units（key 形如 hero:hu_archmage:5）。
    summons=None 按等级自动带；summons=0 表示不带。"""
    info = hero_info_of(data, key)
    if key not in units:
        raise Bad("单位表里找不到英雄本体 %s" % key)
    max_level = max_level_of(data)
    if level < 1 or level > max_level:
        raise Bad("%s 的等级要在 1 到 %d 之间，现在是 %d" % (key, max_level, level))
    summon_key = summon_key_of(info, data)
    if summon_key and summon_key not in units:
        raise Bad("skills.json 的 summons 里找不到 %s（%s 的召唤物）" % (summon_key, key))
    hero_key = "hero:%s:%d" % (key, level)
    if hero_key not in units:
        units[hero_key] = hero_unit(info, units[key], level, data["heroes.json"].get("rules") or {})
    team = [(hero_key, 1)]
    if summons is None:
        count = auto_summons(level) if summon_key else 0
    else:
        count = summons
    if count < 0:
        raise Bad("召唤物数量不能是负数")
    if count > 0:
        if not summon_key:
            raise Bad("%s 没有召唤技能，不能带召唤物" % str(info.get("name_cn") or key))
        team.append((summon_key, count))
    return team


# ---- 营地 ----

def iter_camps(data):
    camps = data["camps.json"].get("camps")
    if not isinstance(camps, dict):
        raise Bad("camps.json 里没有 camps")
    for key, camp in camps.items():
        if isinstance(camp, dict):
            yield key, camp


def camp_guards(camp, units, camp_key):
    """营地的守卫名单展开成 [(key, 数量)]，同一个 key 合并；数量缺省算 1"""
    counts = {}
    order = []
    for item in camp.get("guards") or []:
        if not isinstance(item, dict):
            continue
        key = str(item.get("key") or "")
        if not key:
            continue
        if key not in units:
            raise Bad("营地 %s 的守卫 %s 在单位表里找不到" % (camp_key, key))
        count = item.get("count", 1)
        if isinstance(count, bool) or not isinstance(count, int):
            try:
                count = int(count)
            except (TypeError, ValueError):
                raise Bad("营地 %s 的守卫 %s 数量读不出来：%r" % (camp_key, key, count))
        if count <= 0:
            continue
        if key not in counts:
            order.append(key)
        counts[key] = counts.get(key, 0) + count
    return [(key, counts[key]) for key in order]


# ---- 命令行解析 ----

def parse_int(text, what):
    try:
        return int(str(text).strip())
    except (TypeError, ValueError):
        raise Bad("%s 要是整数，现在是 %r" % (what, text))


def parse_summons(piece, which):
    if not piece.startswith("summons="):
        raise Bad("%s：召唤物数量要写成 summons=<数量>，现在是 %r" % (which, piece))
    return parse_int(piece[len("summons="):], "%s 的召唤物数量" % which)


def parse_hero_spec(text, data, units, coef, which):
    """“<英雄 key>:<等级>[:summons=<n>]”"""
    pieces = str(text).split(":")
    if len(pieces) not in (2, 3):
        raise Bad("%s：英雄要写成 <英雄 key>:<等级>[:summons=<n>]，现在是 %r" % (which, str(text)))
    key = pieces[0].strip()
    level = parse_int(pieces[1], "%s：英雄等级" % which)
    summons = parse_summons(pieces[2].strip(), which) if len(pieces) == 3 else None
    team = hero_team(data, units, coef, key, level, summons)
    return key, level, team


def parse_team(text, data, units, coef, which):
    """“key*数量,hero:key:等级[:summons=n]”解析成一队；同一个 key 合并数量；空队报错"""
    counts = {}
    order = []
    for part in str(text).split(","):
        part = part.strip()
        if not part:
            continue
        if part.startswith("hero:"):
            pieces = part.split(":")
            if len(pieces) not in (3, 4):
                raise Bad("%s：队伍里的英雄要写成 hero:<英雄 key>:<等级>[:summons=<n>]，现在是 %r" % (which, part))
            summons = parse_summons(pieces[3].strip(), which) if len(pieces) == 4 else None
            group = hero_team(data, units, coef, pieces[1].strip(),
                              parse_int(pieces[2], "%s：英雄等级" % which), summons)
        else:
            if "*" in part:
                ukey, count_text = part.split("*", 1)
                count = parse_int(count_text.strip(), "%s：数量" % which)
                if count <= 0:
                    raise Bad("%s：数量要大于 0，现在是 %r" % (which, part))
            else:
                ukey, count = part, 1
            ukey = ukey.strip()
            if ukey not in units:
                raise Bad("%s：不认识的单位 key %r（跑 units 命令可以看到全部 key）" % (which, ukey))
            group = [(ukey, count)]
        for key, count in group:
            if key not in counts:
                order.append(key)
            counts[key] = counts.get(key, 0) + count
    if not order:
        raise Bad("%s：队伍是空的" % which)
    return [(key, counts[key]) for key in order]


# ---- 输出 ----

def round_half_up(x):
    """四舍五入：正好 .5 时远离 0。不用 Python 自带的 round——它是“一半取偶数”"""
    return int(abs(x) + 0.5) * (1 if x >= 0 else -1)


def fmt_int(x):
    return str(round_half_up(x))


def fmt_pct(x):
    return "%d%%" % round_half_up(100.0 * x)


def describe(team, units):
    return "、".join("%s×%d" % (str(units[key].get("name_cn") or key), count) for key, count in team)


def cmd_units(data, coef, units):
    lines = ["# 单位战力（公式 v0，系数未标定，只能看大小和方向）", "",
             "| key | 名字 | 血量 | 有效血 | 每秒输出 | 战力 |",
             "|---|---|---|---|---|---|"]
    for key, unit in units.items():
        lines.append("| %s | %s | %s | %s | %.1f | %s |" % (
            key, str(unit.get("name_cn") or "-"), fmt_int(num(unit, "hp")),
            fmt_int(ehp_of(unit, coef)), dps_of(unit),
            fmt_int(group_power([(key, 1)], units, coef))))
    lines += ["", "战力 = √(有效血 × 每秒输出)，通用值，不算克制；对打时的得分见 fight 命令。"]
    return lines


def cmd_camps(data, coef, units):
    lines = ["# 营地战力（守卫按名单数量展开；公式 v0，系数未标定）", "",
             "| key | 名字 | 守卫组成 | 战力 |",
             "|---|---|---|---|"]
    for key, camp in iter_camps(data):
        guards = camp_guards(camp, units, key)
        lines.append("| %s | %s | %s | %s |" % (
            key, str(camp.get("name_cn") or "-"), describe(guards, units),
            fmt_int(group_power(guards, units, coef))))
    return lines


def cmd_hero(data, coef, units, key):
    info = hero_info_of(data, key)
    if key not in units:
        raise Bad("单位表里找不到英雄本体 %s" % key)
    max_level = max_level_of(data)
    summon_key = summon_key_of(info, data)
    if summon_key and summon_key not in units:
        raise Bad("skills.json 的 summons 里找不到 %s（%s 的召唤物）" % (summon_key, key))
    summon_name = str(units[summon_key].get("name_cn") or summon_key) if summon_key else None
    rules = data["heroes.json"].get("rules") or {}
    name = str(info.get("name_cn") or key)
    lines = ["# %s（%s）：1 到 %d 级（公式 v0，系数未标定）" % (name, key, max_level), ""]
    if summon_name:
        lines.append("召唤物是%s，不指定数量时按代打机器人学技能的顺序自动带：1–2 级 1 个、3–4 级 2 个、5 级起 3 个。" % summon_name)
    else:
        lines.append("这个英雄没有召唤技能（召唤物数记 0）。")
    lines += ["", "| 等级 | 血量 | 护甲 | 本体战力 | 自动带召唤物 | 带召唤物的战力 |",
              "|---|---|---|---|---|---|"]
    for level in range(1, max_level + 1):
        hero_key = "hero:%s:%d" % (key, level)
        units[hero_key] = hero_unit(info, units[key], level, rules)
        count = auto_summons(level) if summon_key else 0
        team = [(hero_key, 1)] + ([(summon_key, count)] if count else [])
        lines.append("| %d | %s | %g | %s | %s | %s |" % (
            level, fmt_int(units[hero_key]["hp"]), units[hero_key]["armor"],
            fmt_int(group_power([(hero_key, 1)], units, coef)),
            ("%s×%d" % (summon_name, count)) if count else "无",
            fmt_int(group_power(team, units, coef)) if count else "-"))
    return lines


def cmd_hero_vs_camps(data, coef, units, table, spec):
    key, level, team = parse_hero_spec(spec, data, units, coef, "hero-vs-camps")
    info = hero_info_of(data, key)
    name = str(info.get("name_cn") or key)
    hero_power = group_power(team, units, coef)
    summon_count = sum(count for unit_key, count in team if not unit_key.startswith("hero:"))
    lines = ["# %s %d 级（%s，共 %d 个召唤物）单挑各营地（公式 v0，系数未标定）" % (name, level, describe(team, units), summon_count), "",
             "营地战力和英雄队战力是通用值；得分算了克制。预计是赢的一方（按得分）剩下几成。", "",
             "| 营地 | 营地战力 | 英雄队战力 | 得分高的一方 | 预计 |",
             "|---|---|---|---|---|"]
    for camp_key, camp in iter_camps(data):
        guards = camp_guards(camp, units, camp_key)
        score_hero, score_camp = fight_scores(team, guards, units, coef, table)
        if score_hero > score_camp:
            expect = "英雄赢，剩下约 %s" % fmt_pct(1 - math.sqrt(score_camp / score_hero))
            winner = "英雄"
        elif score_camp > score_hero:
            expect = "打不赢"
            winner = "营地"
        else:
            expect = "得分一样"
            winner = "一样"
        lines.append("| %s %s | %s | %s | %s | %s |" % (
            camp_key, str(camp.get("name_cn") or "-"), fmt_int(group_power(guards, units, coef)),
            fmt_int(hero_power), winner, expect))
    return lines


def cmd_fight(data, coef, units, table, text_a, text_b):
    team_a = parse_team(text_a, data, units, coef, "A 队")
    team_b = parse_team(text_b, data, units, coef, "B 队")
    score_a, score_b = fight_scores(team_a, team_b, units, coef, table)
    low, high = float(coef["interval"][0]), float(coef["interval"][1])
    exponent = float(coef["win_exponent"])
    lines = ["# 两队对打（公式 v0，系数未标定，只能看大小和方向，不能当结论）", "",
             "| 队伍 | 组成 | 通用战力 | 对面面前的得分 | 得分区间 |",
             "|---|---|---|---|---|",
             "| A = %s | %s | %s | %s | %s–%s |" % (str(text_a).strip(), describe(team_a, units),
                                                    fmt_int(group_power(team_a, units, coef)),
                                                    fmt_int(score_a), fmt_int(score_a * low), fmt_int(score_a * high)),
             "| B = %s | %s | %s | %s | %s–%s |" % (str(text_b).strip(), describe(team_b, units),
                                                    fmt_int(group_power(team_b, units, coef)),
                                                    fmt_int(score_b), fmt_int(score_b * low), fmt_int(score_b * high)),
             ""]
    if score_a * low > score_b * high:
        judge = "A 稳赢（得分区间不重叠）"
    elif score_b * low > score_a * high:
        judge = "B 稳赢（得分区间不重叠）"
    elif score_a > score_b:
        judge = "区间重叠，看操作（偏向 A）"
    elif score_b > score_a:
        judge = "区间重叠，看操作（偏向 B）"
    else:
        judge = "区间重叠，看操作（两边得分一样）"
    # “剩下几成”是按得分算的“如果它赢了会剩多少”，和“获胜概率”是两回事，措辞要分开
    if score_a > score_b:
        expect = "如果 A 赢，约剩下 %s" % fmt_pct(1 - math.sqrt(score_b / score_a))
    elif score_b > score_a:
        expect = "如果 B 赢，约剩下 %s" % fmt_pct(1 - math.sqrt(score_a / score_b))
    else:
        expect = "两边得分一样，没有预计"
    if score_a > 0:
        prob_text = "A 的获胜概率约 %s（未标定）" % fmt_pct(1.0 / (1.0 + (score_b / score_a) ** exponent))
    elif score_b > 0:
        prob_text = "A 的获胜概率约 0%（未标定；A 的得分是 0）"
    else:
        prob_text = "两边得分都是 0，获胜概率算不出来"
    lines.append("判断：%s。" % judge)
    lines.append("预计：%s；%s。" % (expect, prob_text))
    return lines


def cmd_check(data, coef, units, table, path):
    """check 命令：读“打一架”工具（tools/arena.gd --out=…）写的结果，按（a, b）分组，
    和公式的预测对一下。“猜对”只算实打出了胜负的（result 是 a 或 b）；
    同归于尽（draw）、没打完（timeout）不算对也不算错。"""
    raw = load_json(path, "arena 结果文件")
    if not isinstance(raw, dict):
        raise Bad("%s 不是 arena 的结果文件（要是一个 JSON 对象，里面带 fights 数组）" % path)
    fights = raw.get("fights")
    if not isinstance(fights, list):
        raise Bad("%s 不是 arena 的结果文件（里面没有 fights 数组）" % path)
    groups = {}   # (a 写法, b 写法) -> [result, …]，按第一次出现的顺序排
    order = []
    for i, entry in enumerate(fights):
        if not isinstance(entry, dict) or not all(k in entry for k in ("a", "b", "result")):
            raise Bad("fights[%d] 缺 a、b 或 result 字段" % i)
        result = str(entry["result"])
        if result not in ("a", "b", "draw", "timeout"):
            raise Bad("fights[%d] 的 result 是 %r，要是 a / b / draw / timeout 之一" % (i, entry["result"]))
        pair = (str(entry["a"]), str(entry["b"]))
        if pair not in groups:
            groups[pair] = []
            order.append(pair)
        groups[pair].append(result)
    lines = ["# 打一架的结果和公式对照（公式 v0，系数未标定）", "",
             "来源：%s（level=%s，seed=%s，共 %d 架）。“猜对”只算分出胜负的架。" % (
                 path, raw.get("level", "?"), raw.get("seed", "?"), len(fights)), "",
             "| a | b | 公式说谁赢 | 实打几次 | a 赢 | b 赢 | 同归于尽 | 没打完 | 猜对几次 |",
             "|---|---|---|---|---|---|---|---|---|"]
    total_decided = 0
    total_correct = 0
    for a_text, b_text in order:
        results = groups[(a_text, b_text)]
        team_a = parse_team(a_text, data, units, coef, "A 队")
        team_b = parse_team(b_text, data, units, coef, "B 队")
        score_a, score_b = fight_scores(team_a, team_b, units, coef, table)
        if score_a > score_b:
            predict = "a"
        elif score_b > score_a:
            predict = "b"
        else:
            predict = "平"
        n_a = results.count("a")
        n_b = results.count("b")
        n_draw = results.count("draw")
        n_timeout = results.count("timeout")
        correct = n_a if predict == "a" else (n_b if predict == "b" else 0)
        total_decided += n_a + n_b
        total_correct += correct
        lines.append("| %s | %s | %s | %d | %d | %d | %d | %d | %d |" % (
            a_text, b_text, predict, len(results), n_a, n_b, n_draw, n_timeout, correct))
    lines.append("")
    if total_decided > 0:
        lines.append("公式猜对 %d / %d（%s）；%d 是分出胜负的架数。" % (
            total_correct, total_decided, fmt_pct(total_correct / total_decided), total_decided))
    else:
        lines.append("公式猜对 0 / 0；没有分出胜负的架数（全是同归于尽或者到时间没打完）。")
    return lines


def run(argv):
    if not argv:
        raise Bad("缺命令")
    cmd, rest = argv[0], argv[1:]
    data, coef = load_all()
    units = build_lookup(data)
    table = data["damage_table.json"].get("table")
    if not isinstance(table, dict):
        raise Bad("damage_table.json 里没有 table")
    if cmd == "units":
        if rest:
            raise Bad("units 不接参数")
        return cmd_units(data, coef, units)
    if cmd == "camps":
        if rest:
            raise Bad("camps 不接参数")
        return cmd_camps(data, coef, units)
    if cmd == "hero":
        if len(rest) != 1:
            raise Bad("hero 要一个参数：英雄 key")
        return cmd_hero(data, coef, units, rest[0])
    if cmd == "hero-vs-camps":
        if len(rest) != 1:
            raise Bad("hero-vs-camps 要一个参数：<英雄 key>:<等级>[:summons=<n>]")
        return cmd_hero_vs_camps(data, coef, units, table, rest[0])
    if cmd == "fight":
        if len(rest) != 2:
            raise Bad("fight 要两个参数：两支队伍")
        return cmd_fight(data, coef, units, table, rest[0], rest[1])
    if cmd == "check":
        if len(rest) != 1:
            raise Bad("check 要一个参数：arena 结果 JSON 的路径")
        return cmd_check(data, coef, units, table, rest[0])
    raise Bad("不认识的命令 %r" % cmd)


def emit(lines, md_path):
    text = "\n".join(lines)
    print(text)
    if md_path:
        try:
            with open(md_path, "w", encoding="utf-8", newline="\n") as handle:
                handle.write(text + "\n")
        except OSError as err:
            raise Bad("写不进 %s：%s" % (md_path, err))


def main(argv=None):
    argv = list(sys.argv[1:] if argv is None else argv)
    md_path = None
    if "--md" in argv:
        index = argv.index("--md")
        if index + 1 >= len(argv):
            print("错误：--md 后面要跟输出文件名。", file=sys.stderr)
            print(USAGE, file=sys.stderr)
            return 2
        md_path = argv[index + 1]
        argv = argv[:index] + argv[index + 2:]
    try:
        emit(run(argv), md_path)
    except Bad as err:
        print("错误：%s" % err, file=sys.stderr)
        print(USAGE, file=sys.stderr)
        return 2
    except Exception as err:  # 意外错误也一行说完，不甩 traceback
        print("错误：意外中断 %s: %s" % (type(err).__name__, err), file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
