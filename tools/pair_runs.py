# 按种子配对（pair_runs.py）：两个实验目录里“同一关、同一画像、同一种子”的局，一局对一局地比。
# 每次分析都临时写一个这样的脚本容易算错口径，所以做成正式工具。读记录、取变体的办法和 compare_targets.py 一样：
# 跳过 manifest.json；读不出来、或者不是记录（没有 outcome 和 run_meta）的跳过；变体取文件名最后一段（v2、base）。
# 在工程根目录运行（-I 模式不 import 旁边的文件）：
#   python -I tools/pair_runs.py <基线目录> <对照目录> [--md 输出文件]
# 配对的键是（关卡、画像、种子），都取自记录的 run_meta。基线只取变体 base 的局；对照按变体分开，一个变体一张表。
# 结局三种：victory（胜）、defeat（负）、timeout（超时）；“分出胜负”指胜或负，超时不算。
# 用时差 = 对照的秒数 − 基线的秒数（outcome.seconds），负数是对照更快；中位只算两次都分出胜负的对，用 statistics.median。
# 两边 run_meta.max_minutes 不一样时表头会写出来：“超时”在两边就不是同一个意思。
# 只读记录，不改任何文件（--md 指定的输出文件除外）；只用 Python 自带库。
import glob
import json
import os
import statistics
import sys

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

LEVELS = ["tutorial", "standard", "boss"]
PROFILES = ["expert", "average", "novice", "none"]
LEVEL_CN = {"tutorial": "教学", "standard": "标准", "boss": "Boss"}
PROFILE_CN = {"expert": "熟练", "average": "普通", "novice": "新手", "none": "没有玩家"}
RESULT_CN = {"victory": "胜", "defeat": "负", "timeout": "超时"}
# 九种组合（基线的结局 → 对照的结局）按这个顺序列，只写不为 0 的
COMBOS = [(a, b) for a in ("victory", "defeat", "timeout") for b in ("victory", "defeat", "timeout")]
MAX_LIST = 30  # 超时↔分出胜负的逐局清单最多列多少局，超出的写明还剩多少


def load(directory):
    """目录下每个 *.json（不进子目录）；manifest.json 和读不出来、不是记录的跳过。
    记录上补 _file（文件名）、_variant（变体）、_key（配对的键）"""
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
            data["_variant"] = variant_of(data["_file"])
            data["_key"] = key_of(data["run_meta"])
            records.append(data)
    return records


def variant_of(file_name):
    stem = os.path.basename(file_name)
    if stem.endswith(".json"):
        stem = stem[:-len(".json")]
    return stem.split("__")[-1] if "__" in stem else "base"


def key_of(meta):
    """配对的键：（关卡、画像、种子）。种子尽量转成 int，转不成原样留着"""
    seed = meta.get("seed")
    try:
        seed = int(seed)
    except (TypeError, ValueError):
        seed = str(seed)
    return (str(meta.get("level")), str(meta.get("profile")), seed)


def round_half_up(x):
    """四舍五入到整秒：正好 .5 时远离 0。不用 Python 自带的 round——它是“一半取偶数”，898.5 会变成 898"""
    return int(abs(x) + 0.5) * (1 if x >= 0 else -1)


def fmt_clock(seconds):
    if seconds is None:
        return "-"
    total = round_half_up(seconds)
    return "%d:%02d" % (total // 60, total % 60)


def fmt_seconds(values):
    """用时差中位，四舍五入到整秒；没有可算的对是 -"""
    if not values:
        return "-"
    return "%d 秒" % round_half_up(statistics.median(values))


def fmt_caps(caps):
    return "、".join("%g" % v for v in sorted(caps)) or "-"


def sort_key(key):
    level, profile, seed = key
    return (LEVELS.index(level) if level in LEVELS else 9,
            PROFILES.index(profile) if profile in PROFILES else 9, str(seed))


def combo_text(counts):
    """九格，按固定顺序只写不为 0 的"""
    items = [(a, b, counts[(a, b)]) for (a, b) in COMBOS if counts.get((a, b))]
    extra = sorted((a, b, c) for (a, b), c in counts.items() if (a, b) not in COMBOS and c)
    items += extra
    return "、".join("%s→%s %d" % (RESULT_CN.get(a, a), RESULT_CN.get(b, b), c) for a, b, c in items) or "（没有）"


def combos_text(keys):
    """一组键里每个（关卡、画像）有多少局，给人看的说明用"""
    counts = {}
    for level, profile, _seed in keys:
        counts[(level, profile)] = counts.get((level, profile), 0) + 1
    items = sorted(counts, key=lambda lp: (LEVELS.index(lp[0]) if lp[0] in LEVELS else 9,
                                           PROFILES.index(lp[1]) if lp[1] in PROFILES else 9))
    return "、".join("%s/%s %d 局" % (LEVEL_CN.get(l, l), PROFILE_CN.get(p, p), counts[(l, p)])
                     for l, p in items) or "（没有记录）"


def seeds_text(seeds):
    if not seeds:
        return "0 个"
    if len(seeds) == 1:
        return "1 个（%s）" % seeds[0]
    return "%d 个（%s–%s）" % (len(seeds), seeds[0], seeds[-1])


def timeout_lists(pairs):
    """超时和分出胜负错开的两种对：
    bt = 基线超时、对照分出胜负：(键, 对照的结局, 对照的秒)
    ct = 基线分出胜负、对照超时：(键, 基线的结局, 基线的秒)"""
    bt, ct = [], []
    for key, b, c in pairs:
        rb = str(b["outcome"].get("result"))
        rc = str(c["outcome"].get("result"))
        if rb == "timeout" and rc != "timeout":
            bt.append((key, rc, c["outcome"].get("seconds")))
        if rb != "timeout" and rc == "timeout":
            ct.append((key, rb, b["outcome"].get("seconds")))
    bt.sort(key=lambda item: sort_key(item[0]))
    ct.sort(key=lambda item: sort_key(item[0]))
    return bt, ct


def say_list(say, items, who):
    """逐局清单：键、结局、用时；超过 MAX_LIST 只列前 MAX_LIST，写明还剩多少"""
    say("%s：%d 局。" % (who, len(items)))
    for key, result, seconds in items[:MAX_LIST]:
        say("   - %s/%s %s：%s，用时 %s" % (
            LEVEL_CN.get(key[0], key[0]), PROFILE_CN.get(key[1], key[1]), key[2],
            RESULT_CN.get(result, result), fmt_clock(seconds)))
    if len(items) > MAX_LIST:
        say("   -（还有 %d 局没列）" % (len(items) - MAX_LIST))


def table(variant, base_by_key, ctrl_by_key, say):
    """一个变体一张表。say(文本) 同时打到控制台和留给 --md 的行列表"""
    pairs = [(key, base_by_key[key], ctrl_by_key[key]) for key in base_by_key if key in ctrl_by_key]
    pairs.sort(key=lambda item: sort_key(item[0]))
    base_only = sorted((key for key in base_by_key if key not in ctrl_by_key), key=sort_key)
    ctrl_only = sorted((key for key in ctrl_by_key if key not in base_by_key), key=sort_key)

    say()
    say("## 变体 %s：%d 对" % (variant, len(pairs)))
    say()
    caps_b = {float(b["run_meta"].get("max_minutes") or 0) for _, b, _ in pairs}
    caps_c = {float(c["run_meta"].get("max_minutes") or 0) for _, _, c in pairs}
    if caps_b and caps_c and caps_b != caps_c:
        say("注意：基线每局上限 %s 分钟，对照 %s 分钟——“超时”在两边不是同一个意思。" % (fmt_caps(caps_b), fmt_caps(caps_c)))
        say()

    say("1. 配上 %d 对；基线有、对照没有 %d 局；对照有、基线没有 %d 局。" % (len(pairs), len(base_only), len(ctrl_only)))

    counts = {}
    decided, faster, slower, equal, diffs = 0, 0, 0, 0, []
    for _, b, c in pairs:
        rb = str(b["outcome"].get("result"))
        rc = str(c["outcome"].get("result"))
        counts[(rb, rc)] = counts.get((rb, rc), 0) + 1
        if rb in ("victory", "defeat") and rc in ("victory", "defeat"):
            diff = float(c["outcome"]["seconds"]) - float(b["outcome"]["seconds"])
            decided += 1
            diffs.append(diff)
            if diff < 0:
                faster += 1
            elif diff > 0:
                slower += 1
            else:
                equal += 1
    say("2. 结局变化（基线 → 对照）：%s。" % combo_text(counts))
    groups = {key[:2] for key, _b, _c in pairs}
    median_text = ""
    if decided and len(groups) == 1:
        median_text = "；用时差中位 %s（负数是对照更快）" % fmt_seconds(diffs)
    elif decided:
        # 几个关卡或画像混在一起的中位没有意义（各关用时本来就差很多），只在小计表里给
        median_text = "；用时差中位见第 5 条的小计表（几关混在一起的中位没有意义）"
    say("3. 两次都分出胜负的 %d 对：对照更快 %d 对、更慢 %d 对、相等 %d 对%s。" % (
        decided, faster, slower, equal, median_text))

    bt, ct = timeout_lists(pairs)
    say_list(say, bt, "4. 基线超时、对照分出胜负")
    say_list(say, ct, "   基线分出胜负、对照超时")

    say("5. 按关卡 × 画像小计：")
    say()
    say("| 关卡 | 画像 | 配上 | 结局（基线→对照） | 分出胜负：更快/更慢/相等 | 用时差中位 |")
    say("|---|---|---|---|---|---|")
    sub = {}
    for key, b, c in pairs:
        sub.setdefault((key[0], key[1]), []).append((key, b, c))
    for level, profile in sorted(sub, key=lambda lp: sort_key((lp[0], lp[1], 0))):
        rows = sub[(level, profile)]
        counts_lp, diffs_lp, fs, sl, eq = {}, [], 0, 0, 0
        for _, b, c in rows:
            rb = str(b["outcome"].get("result"))
            rc = str(c["outcome"].get("result"))
            counts_lp[(rb, rc)] = counts_lp.get((rb, rc), 0) + 1
            if rb in ("victory", "defeat") and rc in ("victory", "defeat"):
                diff = float(c["outcome"]["seconds"]) - float(b["outcome"]["seconds"])
                diffs_lp.append(diff)
                if diff < 0:
                    fs += 1
                elif diff > 0:
                    sl += 1
                else:
                    eq += 1
        say("| %s | %s | %d | %s | %d/%d/%d | %s |" % (
            LEVEL_CN.get(level, level), PROFILE_CN.get(profile, profile), len(rows),
            combo_text(counts_lp), fs, sl, eq, fmt_seconds(diffs_lp)))


def main():
    argv = sys.argv[1:]
    md_path = None
    if "--md" in argv:
        md_index = argv.index("--md")
        if md_index + 1 >= len(argv):
            print("用法：python -I tools/pair_runs.py <基线目录> <对照目录> [--md 输出文件]", file=sys.stderr)
            return 2
        md_path = argv[md_index + 1]
        argv = [a for i, a in enumerate(argv) if i not in (md_index, md_index + 1)]
    if len(argv) != 2:
        print("用法：python -I tools/pair_runs.py <基线目录> <对照目录> [--md 输出文件]", file=sys.stderr)
        return 2
    base_dir, ctrl_dir = argv
    for d in (base_dir, ctrl_dir):
        if not os.path.isdir(d):
            print("目录不存在：%s" % d, file=sys.stderr)
            return 2
    base_name = os.path.basename(os.path.normpath(base_dir)) or base_dir
    ctrl_name = os.path.basename(os.path.normpath(ctrl_dir)) or ctrl_dir

    base_records = load(base_dir)
    skipped = [r for r in base_records if r["_variant"] != "base"]
    base_by_key = {}
    for r in base_records:
        if r["_variant"] == "base":
            base_by_key[r["_key"]] = r  # 同一键有多份时留最后一份（正常一批里不会发生）
    ctrl_records = load(ctrl_dir)
    ctrl_by_variant = {}
    for r in ctrl_records:
        ctrl_by_variant.setdefault(r["_variant"], {})[r["_key"]] = r
    variants = sorted(ctrl_by_variant, key=lambda v: (v != "base", v))

    lines = []

    def say(text=""):
        print(text)
        lines.append(text)

    say("# 按种子配对：%s（基线） vs %s" % (base_name, ctrl_name))
    say()
    say("- 基线：%s（变体 base 的记录 %d 份%s）" % (
        base_dir, len(base_by_key),
        ("；另有变体不是 base 的 %d 份，没参加配对" % len(skipped)) if skipped else ""))
    say("- 对照：%s（记录 %d 份，按变体：%s）" % (
        ctrl_dir, len(ctrl_records),
        "、".join("%s %d" % (v, len(ctrl_by_variant[v])) for v in variants) or "（没有读到的记录）"))

    total = sum(len([k for k in keys if k in base_by_key]) for keys in ctrl_by_variant.values())
    if total == 0:
        # 一对都没配上：说明哪一边缺什么，退出码 0，不打空表
        say()
        b_combos = {(k[0], k[1]) for k in base_by_key}
        c_combos = {(k[0], k[1]) for keys in ctrl_by_variant.values() for k in keys}
        common = b_combos & c_combos
        if not common:
            say("没有配上任何一对：两边的（关卡、画像）组合没有重合——基线（%s）有 %s；对照（%s）有 %s。" % (
                base_name, combos_text(base_by_key.keys()), ctrl_name,
                combos_text([k for keys in ctrl_by_variant.values() for k in keys])))
        else:
            b_seeds = sorted({str(k[2]) for k in base_by_key if (k[0], k[1]) in common})
            c_seeds = sorted({str(k[2]) for keys in ctrl_by_variant.values() for k in keys
                              if (k[0], k[1]) in common})
            say("没有配上任何一对：（关卡、画像）有重合的组合，但两边的种子里没有一对相同——"
                "基线 %s，对照 %s。" % (seeds_text(b_seeds), seeds_text(c_seeds)))
    else:
        for variant in variants:
            table(variant, base_by_key, ctrl_by_variant[variant], say)

    if md_path:
        with open(md_path, "w", encoding="utf-8", newline="\n") as handle:
            handle.write("\n".join(lines) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
