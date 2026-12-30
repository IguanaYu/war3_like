# 对照靶子（PT-04）：读几批对局记录，按“目录、关卡、画像、变体”分组算数，基线逐项对照规格 04 第 2 节的靶子，
# 再把别的目录和基线并排比。只读记录，不改任何文件；只用 Python 自带库。
# 在工程根目录运行（-I 模式不 import 旁边的文件）：
#   python -I tools/compare_targets.py F:/godot_game/pt_runs/round1 F:/godot_game/pt_runs/round1_noplayer --md F:/godot_game/pt_runs/round1/targets.md
# 目录名叫 round1 的那一个当基线（对照靶子、并排比时排在最前）；别的目录当对照或者新实验，并排比。
# 没有 round1 也能用：只出第一张表和并排比（第一个目录排在最前），不对照靶子。
# 变体取自文件名最后一段（v2、base）。--sweep 跑出来的实验按变体分开算。
# 靶子是代定的、等用户确认：要改就改下面的 TARGETS，并同步 docs/plans/pt/04_首轮数据与靶子.md 第 2 节。
# 判断只有四种：达标、偏难、偏易、看不出。局数少的时候过关率误差大，脚本会打“线内但贴近，看不出”。
import glob
import json
import os
import statistics
import sys

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

BASELINE = "round1"
LEVELS = ["tutorial", "standard", "boss"]
PROFILES = ["expert", "average", "novice", "none"]
LEVEL_CN = {"tutorial": "教学", "standard": "标准", "boss": "Boss"}
PROFILE_CN = {"expert": "熟练", "average": "普通", "novice": "新手", "none": "没有玩家"}

# 规格 04 第 2.1 节：过关率下限、上限；用时下限、上限（分钟）；英雄阵亡上限；另外要看的那一条
TARGETS = {
    ("tutorial", "expert"): (0.95, None, 6, 10, 1, "清完三个营地时 5 级"),
    ("tutorial", "average"): (0.90, None, 8, 12, 3, "至少清两个营地"),
    ("tutorial", "novice"): (0.80, None, 10, 14, None, "可以一个营地都没清"),
    ("standard", "expert"): (0.80, None, 9, 12, 2, "友军主基地血量最低不低于 50%"),
    ("standard", "average"): (0.55, 0.70, 10, 13, 4, "输的局里多数“差一点”"),
    ("standard", "novice"): (0.20, 0.40, 11, 15, None, "输是预期内的"),
    ("boss", "expert"): (0.60, None, 11, 14, 3, ""),
    ("boss", "average"): (0.35, 0.55, 12, 15, None, ""),
    ("boss", "novice"): (None, 0.25, 12, 15, None, ""),
}


def load(directory):
    """目录下每个 *.json（不进子目录）；manifest.json 和读不出来、不是记录的跳过"""
    records = []
    for path in sorted(glob.glob(os.path.join(directory, "*.json"))):
        if os.path.basename(path) == "manifest.json":
            continue
        try:
            with open(path, encoding="utf-8") as handle:
                data = json.load(handle)
        except (OSError, ValueError):
            continue
        if isinstance(data, dict) and "outcome" in data and "run_meta" in data:
            data["_file"] = os.path.basename(path)
            records.append(data)
    return records


def variant_of(file_name):
    stem = os.path.basename(file_name)
    if stem.endswith(".json"):
        stem = stem[:-len(".json")]
    return stem.split("__")[-1] if "__" in stem else "base"


def round_half_up(x):
    """四舍五入到整秒：正好 .5 时远离 0。不用 Python 自带的 round——它是“一半取偶数”，898.5 会变成 898"""
    return int(abs(x) + 0.5) * (1 if x >= 0 else -1)


def fmt_clock(seconds):
    if seconds is None:
        return "-"
    # 先四舍五入到整秒再拆分：899.5 秒是 15:00，不是 14:00（第一版先取整分再对秒取整，满 30 秒会进错位）
    total = round_half_up(seconds)
    return "%d:%02d" % (total // 60, total % 60)


def median_or(values, default=None):
    values = [v for v in values if v is not None]
    return statistics.median(values) if values else default


def level_at(record, at):
    """游戏时间 at 这一刻英雄几级：取升级时间不晚于 at 的最高一级，没升过是 1"""
    level = 1
    for item in record.get("levels", []):
        t = item.get("t")
        if t is not None and t <= at:
            level = max(level, int(item.get("level", 1)))
    return level


def enemy_hall_min(record):
    """敌方主基地血量最低点：时间线里 enemy.hall 的最小值（没有时间线是 None）"""
    values = [row.get("enemy", {}).get("hall") for row in record.get("timeline", [])]
    values = [v for v in values if isinstance(v, (int, float))]
    return min(values) if values else None


def stats(records):
    n = len(records)
    out = {"n": n}
    if n == 0:
        return out
    results = [str(r["outcome"].get("result")) for r in records]
    out["wins"] = results.count("victory")
    out["losses"] = results.count("defeat")
    out["timeouts"] = results.count("timeout")
    out["rate"] = out["wins"] / n
    decided = [float(r["outcome"]["seconds"]) for r in records
               if str(r["outcome"].get("result")) in ("victory", "defeat")]
    out["decided"] = len(decided)
    out["dur_med"] = median_or(decided)
    out["dur_min"] = min(decided) if decided else None
    out["dur_max"] = max(decided) if decided else None
    out["level_med"] = median_or([r["outcome"].get("hero_level") for r in records])
    out["camps_mean"] = statistics.mean([float(r["outcome"].get("camps_cleared", 0)) for r in records])
    out["camps_total_mean"] = statistics.mean([float(r["outcome"].get("camps_total", 0)) for r in records])
    out["deaths_mean"] = statistics.mean([len(r.get("deaths", [])) for r in records])
    out["stuck_games"] = sum(1 for r in records if r.get("stuck"))
    # 每一段各自算：单段最长（所有局里最长的那一段）；每局各段相加的中位（只算有卡住段的局）
    out["stuck_longest"] = max([float(s.get("seconds", 0)) for r in records for s in r.get("stuck", [])], default=0.0)
    out["stuck_total_med"] = median_or([sum(float(s.get("seconds", 0)) for s in r["stuck"])
                                        for r in records if r.get("stuck")])
    out["ally_hall_min"] = min([v for v in (r["outcome"].get("min_ally_hall_hp_ratio") for r in records)
                                if v is not None], default=None)
    out["enemy_hall_min"] = min([v for v in (enemy_hall_min(r) for r in records) if v is not None], default=None)
    # 熟练画像不该在同一个营地附近死 3 次以上
    out["dead3"] = [(r["_file"], c.get("id"), int(c.get("deaths_near", 0)))
                    for r in records for c in r.get("camps", []) if int(c.get("deaths_near", 0)) >= 3]
    # 清完全部营地那一刻的等级；没清完的局不算
    at_clear = []
    for r in records:
        cleared = [float(c["t_cleared"]) for c in r.get("camps", [])
                   if c.get("t_cleared") is not None and float(c["t_cleared"]) >= 0]
        if cleared and len(cleared) >= int(r["outcome"].get("camps_total", 0)):
            at_clear.append(level_at(r, max(cleared)))
    out["level_at_all_cleared"] = median_or(at_clear)
    out["cleared_all"] = len(at_clear)
    out["cleared_ge2"] = sum(1 for r in records if int(r["outcome"].get("camps_cleared", 0)) >= 2)
    # 这一组每局最长跑多少分钟游戏时间（记录里的 max_minutes；“没分出胜负”是相对它说的）
    out["cap"] = max([float(r["run_meta"].get("max_minutes") or 0) for r in records], default=0.0)
    return out


def rate_judgement(rate, lo, hi, n):
    """20 局左右的样本，过关率的误差大约 ±10 个百分点：离靶子线不到这个数就不下判断"""
    margin = min(0.20, 1.96 * ((rate * (1 - rate) / n) ** 0.5 + 1.0 / n)) if n else 0.2
    if lo is not None and rate < lo - margin:
        return "偏难"
    if hi is not None and rate > hi + margin:
        return "偏易"
    if (lo is not None and rate < lo) or (hi is not None and rate > hi):
        return "线内但贴近，看不出"
    return "达标"


def duration_judgement(seconds, lo, hi):
    if seconds is None:
        return "看不出（没有分出胜负的局）"
    minutes = seconds / 60.0
    if lo <= minutes <= hi:
        return "达标"
    return "偏易（比靶子快）" if minutes < lo else "偏难（比靶子慢）"


def pct(x):
    return "%d%%" % round(100 * x) if x is not None else "-"


def brief(s):
    if not s.get("n"):
        return "-"
    return "%s 胜（%d 局），%s，清营 %.1f，阵亡 %.1f" % (
        pct(s["rate"]), s["n"], fmt_clock(s["dur_med"]), s["camps_mean"], s["deaths_mean"])


def sort_key(key):
    name, level, profile, variant = key
    return (name != BASELINE, name,
            LEVELS.index(level) if level in LEVELS else 9,
            PROFILES.index(profile) if profile in PROFILES else 9, variant != "base", variant)


def main():
    argv = sys.argv[1:]
    md_path = None
    if "--md" in argv:
        md_index = argv.index("--md")
        md_path = argv[md_index + 1]
        argv = [a for i, a in enumerate(argv) if i not in (md_index, md_index + 1)]
    groups = {}
    for directory in argv:
        name = os.path.basename(os.path.normpath(directory)) or directory
        for r in load(directory):
            meta = r["run_meta"]
            key = (name, str(meta.get("level")), str(meta.get("profile")), variant_of(r["_file"]))
            groups.setdefault(key, []).append(r)
    if not groups:
        print("没有读到任何记录。用法：python -I tools/compare_targets.py <目录> [目录…] [--md 文件]", file=sys.stderr)
        return 2

    names = sorted({k[0] for k in groups}, key=lambda n: (n != BASELINE, n))
    first = BASELINE if BASELINE in names else names[0]
    keys = sorted(groups, key=sort_key)
    lines = []

    def say(text=""):
        print(text)
        lines.append(text)

    say("## 每一组的数")
    say()
    say("| 目录 | 关卡 | 画像 | 变体 | 局数 | 胜 | 负 | 超时 | 过关率 | 用时中位 | 最快 | 最慢 | 英雄等级 | 清营 | 阵亡 | 卡住局数 | 友军主基地最低 | 敌方主基地最低 | 清完全部营地时的等级 |")
    say("|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|")
    for key in keys:
        s = stats(groups[key])
        name, level, profile, variant = key
        say("| %s | %s | %s | %s | %d | %d | %d | %d | %s | %s | %s | %s | %s | %.1f/%.1f | %.1f | %d | %s | %s | %s（%d 局） |" % (
            name, LEVEL_CN.get(level, level), PROFILE_CN.get(profile, profile), variant, s["n"],
            s["wins"], s["losses"], s["timeouts"], pct(s["rate"]),
            fmt_clock(s["dur_med"]), fmt_clock(s["dur_min"]), fmt_clock(s["dur_max"]),
            "-" if s["level_med"] is None else "%g" % s["level_med"], s["camps_mean"], s["camps_total_mean"],
            s["deaths_mean"], s["stuck_games"], pct(s["ally_hall_min"]), pct(s["enemy_hall_min"]),
            "-" if s["level_at_all_cleared"] is None else "%g" % s["level_at_all_cleared"], s["cleared_all"]))
    say()

    if BASELINE in names:
        say("## 基线对照靶子（%s；规格 04 第 2.1 节。靶子是代定的，等用户确认）" % BASELINE)
        say()
        say("| 关卡 | 画像 | 过关率：靶子 / 实测 / 判断 | 用时：靶子 / 实测 / 判断 | 英雄阵亡：上限 / 实测 | 另外要看 |")
        say("|---|---|---|---|---|---|")
        for level in LEVELS:
            for profile in PROFILES[:3]:
                s = stats(groups.get((BASELINE, level, profile, "base"), []))
                lo, hi, dlo, dhi, dmax, extra = TARGETS[(level, profile)]
                if not s["n"]:
                    say("| %s | %s | （还没有数据） | | | %s |" % (LEVEL_CN[level], PROFILE_CN[profile], extra))
                    continue
                rate_text = "%s / %s（%d 局）/ %s" % (
                    ("≥ %d%%" % round(100 * lo)) if lo is not None else "≤ %d%%" % round(100 * hi),
                    pct(s["rate"]), s["n"], rate_judgement(s["rate"], lo, hi, s["n"]))
                dur_text = "%d–%d 分 / %s（%d 局分出胜负）/ %s" % (
                    dlo, dhi, fmt_clock(s["dur_med"]), s["decided"], duration_judgement(s["dur_med"], dlo, dhi))
                note = extra
                if (level, profile) == ("tutorial", "expert"):
                    note += "：实测清完全部营地时 %s 级（%d 局）" % (
                        "-" if s["level_at_all_cleared"] is None else "%g" % s["level_at_all_cleared"], s["cleared_all"])
                if (level, profile) == ("tutorial", "average"):
                    note += "：至少清两个营地的有 %d 局" % s["cleared_ge2"]
                if (level, profile) == ("standard", "expert"):
                    note += "：实测 %s" % pct(s["ally_hall_min"])
                say("| %s | %s | %s | %s | %s / %.1f | %s |" % (
                    LEVEL_CN[level], PROFILE_CN[profile], rate_text, dur_text,
                    ("≤ %d" % dmax) if dmax is not None else "不设", s["deaths_mean"], note))
        say()

    say("## 硬线（规格 04 第 2.2 节；只看目录 %s 里的熟练画像）" % first)
    say()
    for level in LEVELS:
        s = stats(groups.get((first, level, "expert", "base"), []))
        if s["n"]:
            say("- %s关、熟练画像：出现“连续 2 分钟没进展”的局 %d / %d；单段最长 %.0f 秒；有卡住段的局里，各段相加的中位 %.0f 秒；同一个营地附近死 3 次以上的局 %d。" % (
                LEVEL_CN[level], s["stuck_games"], s["n"], s["stuck_longest"], s["stuck_total_med"] or 0.0, len(s["dead3"])))
    for key in keys:
        if key[0] != first:
            continue
        s = stats(groups[key])
        if s["n"] and s["timeouts"] / s["n"] > 0.20:
            say("- %s关、%s画像、变体 %s：%s没分出胜负的局 %d / %d，超过 20%%。" % (
                LEVEL_CN.get(key[1], key[1]), PROFILE_CN.get(key[2], key[2]), key[3],
                ("%g 分钟" % s["cap"]) if s["cap"] > 0 else "到时间", s["timeouts"], s["n"]))
    say()

    say("## 并排看（过关率、用时中位、清营、阵亡；%s 排在最前）" % first)
    say()
    say("| 关卡 | 画像 | 变体 | " + " | ".join(names) + " |")
    say("|---|---|---|---|" + "---|" * len(names))
    seen = set()
    for key in keys:
        _, level, profile, variant = key
        if (level, profile, variant) in seen:
            continue
        seen.add((level, profile, variant))
        cells = [brief(stats(groups.get((name, level, profile, variant), []))) for name in names]
        say("| %s | %s | %s | %s |" % (LEVEL_CN.get(level, level), PROFILE_CN.get(profile, profile), variant,
                                        " | ".join(cells)))
    say()

    if md_path:
        with open(md_path, "w", encoding="utf-8", newline="\n") as handle:
            handle.write("\n".join(lines) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
