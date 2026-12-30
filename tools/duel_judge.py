#!/usr/bin/env python3
"""按门槛判清营单挑的结果（数值平衡验证用，只读记录）。

用法：
  python -I tools/duel_judge.py <duel_batch.py 的输出目录或 duels.json> [--rules 文件]

门槛是 2026-12-17 和用户确认的那一套（tools/duel_scenarios/balance_v1.json 里的场景 id 对应）。
每条门槛写成“哪几个场景 + 条件”，条件用的是每个场景的汇总数（见 stat()）。
--rules 可以换一份门槛（JSON 数组，每一项 {"name", "ids", "died_min", "died_max", "cleared_min",
"cleared_max", "seconds_max", "hp_min", "hp_max", "hp_p20_min", "left_min", "focus_max", "all": true}）：
带 all 的每个场景都要满足，不带的取各场景里最好的一个。不给就用内置的。
退出码：0 全部达标；1 有未达标；2 读不到记录。
"""

import argparse
import json
import pathlib
import statistics
import sys

AM = "hu_archmage"


def percentile(values, q):
    ordered = sorted(values)
    pos = (len(ordered) - 1) * q
    lo = int(pos)
    hi = min(lo + 1, len(ordered) - 1)
    return ordered[lo] + (ordered[hi] - ordered[lo]) * (pos - lo)


def med(values):
    return statistics.median(values) if values else float("nan")


def stat(items):
    n = len(items)
    cleared = [d for d in items if d["outcome"] == "cleared"]
    died = [d for d in items if d["outcome"] == "died"]
    return {
        "n": n,
        "cleared": len(cleared) / n,
        "died": len(died) / n,
        "timeout": 1.0 - (len(cleared) + len(died)) / n,
        "seconds": med([d["seconds"] for d in cleared]),
        "hp": med([d["hp_end"] for d in items]),
        "hp_p20": percentile([d["hp_end"] for d in items], 0.2),
        "left": med([d["camp_left"] for d in died]),
        "focus": med([d["t_death"] - d["t_first_hit"] for d in died if d["t_first_hit"] >= 0]),
    }


def f(value):
    return "  -  " if value != value else "%5.2f" % value


def describe(s):
    text = "清 %2d%% 亡 %2d%% 超 %2d%% | 用时 %s 剩血 %s(P20 %s) | 倒时营地剩 %s 挨打到倒 %s" % (
        round(100 * s["cleared"]), round(100 * s["died"]), round(100 * s["timeout"]),
        f(s["seconds"]), f(s["hp"]), f(s["hp_p20"]), f(s["left"]), f(s["focus"]))
    return text


RULES = [
    {"name": "轻营 · 大法师 A 地板必死，倒下时清掉的不到一半", "ids": ["L1 大法师 A地板"],
     "died_min": 0.9, "left_min": 0.50},
    {"name": "轻营 · 山丘之王 A 地板不死，只剩一两成血", "ids": ["L1 山丘 A地板"],
     "died_max": 0.1, "hp_min": 0.08, "hp_max": 0.22},
    {"name": "轻营 · 大法师普通风筝（不放技能）：不死，剩血 ≥ 30%（用时另报）", "ids": ["L1 大法师 普通风筝"],
     "died_max": 0.1, "hp_p20_min": 0.30},
    {"name": "轻营 · 大法师普通风筝 + 暴风雪：≤ 40 秒，剩血 ≥ 60%", "ids": ["L1 大法师 普通风筝+暴风雪"],
     "cleared_min": 0.9, "seconds_max": 40.0, "hp_p20_min": 0.60},
    {"name": "轻营 · 山丘之王用技能（两种里较好的一种）：清掉，剩血 ≥ 20%", "ids": ["L1 山丘 雷霆一击", "L1 山丘 风暴之锤"],
     "cleared_min": 0.9, "hp_min": 0.20},
    {"name": "轻营 · 3 级会用技能：≤ 30 秒，剩血 ≥ 70%（两个英雄都要）",
     "ids": ["L3 大法师 水元素2+暴风雪 打轻营", "L3 山丘 锤子2+雷霆 打轻营"],
     "cleared_min": 0.9, "seconds_max": 30.0, "hp_p20_min": 0.70, "all": True},
    {"name": "中营 · 单挑硬打（不召唤不叫队友）：被围住 15 秒内倒下（四个场景都要）",
     "ids": ["L3 大法师 单挑硬打 商店营", "L3 大法师 单挑硬打 豺狼人营", "L3 山丘 单挑硬打 豺狼人营", "L3 山丘 单挑硬打 商店营"],
     "died_min": 0.8, "focus_max": 15.0, "all": True},
    {"name": "中营 · 单挑会走位（不召唤不叫队友）：3 分钟内清不掉（四个场景都要）",
     "ids": ["M2 大法师 单挑熟练风筝 商店营", "M2 大法师 单挑熟练风筝 豺狼人营", "M2 山丘 单挑会走位 豺狼人营", "M2 山丘 单挑会走位 商店营"],
     "cleared_max": 0.2, "all": True},
    {"name": "中营 · 带帮手：≤ 60 秒，剩血 ≥ 40%，不死（五个场景都要）",
     "ids": ["M3 大法师 带水元素 打商店营", "M3 大法师 带水元素 打豺狼人营", "M3 大法师 带2步兵不召唤 打商店营",
             "M3 山丘 带2步兵 打豺狼人营", "M3 山丘 带2步兵 打商店营"],
     "cleared_min": 0.9, "seconds_max": 60.0, "hp_p20_min": 0.40, "all": True},
    {"name": "重营 · 单挑带满召唤：3 分钟内清不掉", "ids": ["H1 L6 大法师 带满召唤 单挑重营"],
     "cleared_max": 0.2},
    {"name": "重营 · 带 4 个队友兵：能清掉、英雄不死（两个英雄都要）",
     "ids": ["H2 L6 大法师 带4个队友兵 打重营", "H2 L6 山丘 带4个队友兵 打重营"],
     "cleared_min": 0.8, "died_max": 0.1, "all": True},
]


def check(s, rule):
    """一个场景满足这条门槛的条件吗；不满足时返回原因"""
    if s["n"] == 0:
        return "没有记录"
    problems = []
    if "cleared_min" in rule and s["cleared"] < rule["cleared_min"] - 1e-9:
        problems.append("清掉 %.0f%% < %.0f%%" % (100 * s["cleared"], 100 * rule["cleared_min"]))
    if "cleared_max" in rule and s["cleared"] > rule["cleared_max"] + 1e-9:
        problems.append("清掉 %.0f%% > %.0f%%" % (100 * s["cleared"], 100 * rule["cleared_max"]))
    if "died_min" in rule and s["died"] < rule["died_min"] - 1e-9:
        problems.append("阵亡 %.0f%% < %.0f%%" % (100 * s["died"], 100 * rule["died_min"]))
    if "died_max" in rule and s["died"] > rule["died_max"] + 1e-9:
        problems.append("阵亡 %.0f%% > %.0f%%" % (100 * s["died"], 100 * rule["died_max"]))
    if "seconds_max" in rule and not (s["seconds"] <= rule["seconds_max"]):
        problems.append("用时 %s > %.0f" % ("-" if s["seconds"] != s["seconds"] else "%.0f" % s["seconds"], rule["seconds_max"]))
    for key, label in (("hp", "剩血中位"), ("hp_p20", "剩血 P20")):
        lo, hi = rule.get(key + "_min"), rule.get(key + "_max")
        if lo is not None and not (s[key] >= lo):
            problems.append("%s %s < %.2f" % (label, f(s[key]).strip(), lo))
        if hi is not None and not (s[key] <= hi):
            problems.append("%s %s > %.2f" % (label, f(s[key]).strip(), hi))
    if "left_min" in rule and not (s["left"] >= rule["left_min"]):
        problems.append("倒下时营地剩 %s < %.2f" % (f(s["left"]).strip(), rule["left_min"]))
    if "focus_max" in rule and not (s["focus"] <= rule["focus_max"]):
        problems.append("挨打到倒下 %s > %.0f" % (f(s["focus"]).strip(), rule["focus_max"]))
    return "；".join(problems)


def main():
    parser = argparse.ArgumentParser(description="按门槛判清营单挑的结果")
    parser.add_argument("path")
    parser.add_argument("--rules")
    parser.add_argument("--only", default="", help="只判名字里带着这段字的门槛")
    args = parser.parse_args()
    path = pathlib.Path(args.path)
    if path.is_dir():
        path = path / "duels.json"
    if not path.is_file():
        print("DUEL JUDGE: 读不到记录：%s" % path)
        return 2
    duels = json.loads(path.read_text(encoding="utf-8"))["duels"]
    groups = {}
    for d in duels:
        groups.setdefault(d["id"], []).append(d)
    stats = {sid: stat(items) for sid, items in groups.items()}
    rules = RULES
    if args.rules:
        rules = json.loads(pathlib.Path(args.rules).read_text(encoding="utf-8-sig"))
    failed = 0
    judged = 0
    print("| 门槛 | 结果 | 每个场景的数（场数 %d 起） |" % min(s["n"] for s in stats.values()))
    print("|---|---|---|")
    for rule in rules:
        if args.only and args.only not in rule["name"]:
            continue
        judged += 1
        rows = []
        results = []
        for sid in rule["ids"]:
            s = stats.get(sid)
            if s is None:
                results.append(False)
                rows.append("%s：没有记录" % sid)
                continue
            problem = check(s, rule)
            results.append(problem == "")
            rows.append("%s：%s%s" % (sid, describe(s), "" if problem == "" else "  ← " + problem))
        ok = all(results) if rule.get("all") else any(results)
        if not ok:
            failed += 1
        print("| %s | %s | %s |" % (rule["name"], "**达标**" if ok else "**未达标**", "<br>".join(rows)))
    print("DUEL JUDGE: %d 条门槛，达标 %d，未达标 %d" % (judged, judged - failed, failed))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
