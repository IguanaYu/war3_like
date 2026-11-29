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
