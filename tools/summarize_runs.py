#!/usr/bin/env python3
"""汇总对局记录（PT-03b）：把一批记录变成五张 Markdown 表（总表、每波、每个营地、
技能、遭遇），外加"两份记录是否一致"的检查（--diff）。

记录由对局记录器（scripts/dev/run_recorder.gd）写出，字段见
docs/plans/pt/01_对局记录器.md 第 4 节。读不出来或不是记录的文件跳过并在标准错误上
提一句（扫目录时批量跑器的清单 manifest.json 直接跳过、不提）；缺字段的记录按
"没有这一项"处理，不抛异常。

只用 Python 自带库。在工程根目录用 -I 运行（不 import 旁边的文件）：

  python -I tools/summarize_runs.py F:/godot_game/pt_runs/round1
  python -I tools/summarize_runs.py F:/godot_game/pt_runs/round1 --by level,profile,variant --md F:/godot_game/pt_runs/round1/summary.md
  python -I tools/summarize_runs.py --diff F:/godot_game/pt_runs/a.json F:/godot_game/pt_runs/b.json

参数：
  目录或 JSON 文件…  一个或多个；目录只看它下面的 *.json（不进子目录）
  --by a,b,c         总表按哪些键分组，默认 level,profile,variant；还可用 hero。
                     变体取自文件名最后一段（standard__novice__s20261130__v2 → v2）
  --md 文件          把打出来的同样内容写进这个文件（UTF-8）
  --diff A B         两份记录去掉 wall_seconds 后比较：一样打"一致（除 wall_seconds）"
                     退出 0；不一样列出最前面 20 个不同的顶层字段，退出 1

时间一律写成 分:秒；百分数不带小数。退出码：0 正常 / 一致；1 --diff 不一致；
2 用法问题（--by 的键不认识、参数缺失、--diff 的文件读不出来）。
"""

import argparse
import json
import statistics
import sys
from pathlib import Path

sys.stdout.reconfigure(encoding="utf-8", errors="replace")
sys.stderr.reconfigure(encoding="utf-8", errors="replace")

GROUP_KEYS = ("level", "profile", "variant", "hero")
MANIFEST_NAME = "manifest.json"   # 批量跑器的清单，不是对局记录


def warn(msg):
    print(f"SUMMARY: {msg}", file=sys.stderr)


def variant_of(path):
    """记录的变体取自文件名最后一段；没有 __ 就用整个文件名。"""
    stem = Path(path).stem
    return stem.split("__")[-1]


def group_value(rec, path, key):
    run_meta = rec.get("run_meta") if isinstance(rec.get("run_meta"), dict) else {}
    if key == "level":
        return str(run_meta.get("level", ""))
    if key == "profile":
        return str(run_meta.get("profile", ""))
    if key == "hero":
        return str(run_meta.get("hero", ""))
    if key == "variant":
        return variant_of(path)
    return ""


def is_record(data):
    return (isinstance(data, dict)
            and isinstance(data.get("run_meta"), dict)
            and isinstance(data.get("outcome"), dict))


def load_json(path):
    try:
        return json.loads(Path(path).read_text(encoding="utf-8"))
    except Exception:
        return None


def load_records(inputs):
    """返回 [(路径, 记录)]；读不出来或不是记录的跳过并在标准错误上提一句。
    扫目录时 manifest.json 直接跳过、不提（每个批量输出目录里都有，不是记录）。"""
    records = []
    for item in inputs:
        p = Path(item)
        if p.is_dir():
            files = [f for f in sorted(p.glob("*.json")) if f.name != MANIFEST_NAME]
        else:
            files = [p]
        for f in files:
            if not f.is_file():
                warn(f"{f}：不是文件，跳过")
                continue
            data = load_json(f)
            if data is None:
                warn(f"{f}：读不出来，跳过")
                continue
            if not is_record(data):
                warn(f"{f}：不是对局记录，跳过")
                continue
            records.append((f, data))
    return records


def num(value, default=-1.0):
    """数字（不含布尔）转浮点；缺失按 default。"""
    if isinstance(value, (int, float)) and not isinstance(value, bool):
        return float(value)
    return default


def fmt_clock(sec):
    """787.4 → '13:07'；没有是 '-'。"""
    if sec is None or sec < 0:
        return "-"
    total = int(sec)
    return f"{total // 60}:{total % 60:02d}"


def fmt_pct(frac):
    return f"{round(frac * 100)}%"


def fmt_mean(nums, digits=1):
    if not nums:
        return "-"
    return f"{statistics.mean(nums):.{digits}f}"


def fmt_median(nums):
    if not nums:
        return "-"
    m = float(statistics.median(nums))
    if m.is_integer():
        return str(int(m))
    return f"{m:.1f}"


def outcome(rec):
    v = rec.get("outcome")
    return v if isinstance(v, dict) else {}


def time_budget(rec):
    v = rec.get("time_budget")
    return v if isinstance(v, dict) else {}


def as_list(rec, key):
    v = rec.get(key)
    return v if isinstance(v, list) else []


def group_records(records, by):
    """按 --by 的键分组，组按组名排序，组内保持读进来的顺序。"""
    groups = {}
    for path, rec in records:
        key = tuple(group_value(rec, path, k) for k in by)
        groups.setdefault(key, []).append((path, rec))
    return sorted(groups.items())


def group_label(by, key):
    return " ".join(f"{k}={v}" for k, v in zip(by, key))


def md_table(title, header, rows):
    lines = [f"## {title}", "", "| " + " | ".join(header) + " |",
             "|" + "|".join(["---"] * len(header)) + "|"]
    for row in rows:
        lines.append("| " + " | ".join(str(x) for x in row) + " |")
    lines.append("")
    return "\n".join(lines)


def summary_rows(by, groups):
    header = ["分组", "局数", "胜率", "超时率", "用时中位", "最快", "最慢", "英雄等级",
              "清营", "阵亡", "等复活", "操作占比", "卡住局数"]
    rows = []
    for key, entries in groups:
        label = group_label(by, key)
        results = [str(outcome(r).get("result", "")) for _, r in entries]
        victories = sum(1 for x in results if x == "victory")
        timeouts = sum(1 for x in results if x == "timeout")
        decided = [num(outcome(r).get("seconds"), -1.0) for _, r in entries
                   if str(outcome(r).get("result", "")) in ("victory", "defeat")
                   and num(outcome(r).get("seconds"), -1.0) >= 0]
        hero_levels = [num(outcome(r).get("hero_level"), -1.0) for _, r in entries
                       if num(outcome(r).get("hero_level"), -1.0) >= 0]
        camps = [num(outcome(r).get("camps_cleared"), -1.0) for _, r in entries
                 if num(outcome(r).get("camps_cleared"), -1.0) >= 0]
        deaths = [float(len(as_list(r, "deaths"))) for _, r in entries]
        dead = [num(time_budget(r).get("dead"), -1.0) for _, r in entries
                if num(time_budget(r).get("dead"), -1.0) >= 0]
        action = []
        for _, r in entries:
            tb = time_budget(r)
            samples = num(tb.get("samples"), 0.0)
            if samples > 0:
                action.append((num(tb.get("fight"), 0.0) + num(tb.get("move"), 0.0)) / samples)
        stuck_count = sum(1 for _, r in entries if len(as_list(r, "stuck")) > 0)
        rows.append([
            label,
            len(entries),
            fmt_pct(victories / len(entries)),
            fmt_pct(timeouts / len(entries)),
            fmt_clock(statistics.median(decided)) if decided else "-",
            fmt_clock(min(decided)) if decided else "-",
            fmt_clock(max(decided)) if decided else "-",
            fmt_median(hero_levels),
            fmt_mean(camps),
            fmt_mean(deaths),
            str(int(round(statistics.mean(dead)))) if dead else "-",
            fmt_pct(statistics.median(action)) if action else "-",
            stuck_count,
        ])
    return header, rows


def pick_by_id(items, id_field):
    """一份记录里同一个 id 可能出现多条（旧记录的 camp_instance_id 是空的，会回退成
    camp_key，同名营地就有两条）；"局数"按记录数算，所以每条记录每个 id 只取一条：
    优先取清掉过的那条（清掉的信息更有用），没有就用第一条。返回 [(id, 条目)]，按出现顺序。"""
    order = []
    chosen = {}
    for item in items:
        if not isinstance(item, dict):
            continue
        iid = str(item.get(id_field, ""))
        if iid not in chosen:
            chosen[iid] = item
            order.append(iid)
        elif num(item.get("t_cleared")) >= 0 and num(chosen[iid].get("t_cleared")) < 0:
            chosen[iid] = item
    return [(iid, chosen[iid]) for iid in order]


def wave_rows(by, groups):
    """每波：只有带 waves 的组才有；按"组 + 波次 id"一行，波次按出现顺序。"""
    header = ["分组", "波次", "局数", "出发率", "结束率", "英雄阵亡率", "友军损失",
              "波前等级", "时长中位"]
    rows = []
    for key, entries in groups:
        label = group_label(by, key)
        order = []
        by_id = {}
        for _, r in entries:
            for wid, w in pick_by_id(as_list(r, "waves"), "id"):
                if wid not in by_id:
                    by_id[wid] = []
                    order.append(wid)
                by_id[wid].append(w)
        for wid in order:
            ws = by_id[wid]
            started = [w for w in ws if num(w.get("t_started")) >= 0]
            ended = [w for w in ws if num(w.get("t_ended")) >= 0]
            died = sum(1 for w in ws if w.get("hero_died") is True)
            durations = [num(w.get("t_ended")) - num(w.get("t_started"))
                         for w in ws
                         if num(w.get("t_ended")) >= 0 and num(w.get("t_started")) >= 0]
            rows.append([
                label,
                wid,
                len(ws),
                fmt_pct(len(started) / len(ws)),
                fmt_pct(len(ended) / len(ws)),
                fmt_pct(died / len(ws)),
                fmt_mean([num(w.get("ally_units_lost"), 0.0) for w in ws]),
                fmt_median([num(w.get("hero_level_at_start"), -1.0) for w in ws
                            if num(w.get("hero_level_at_start"), -1.0) >= 0]),
                fmt_clock(statistics.median(durations)) if durations else "-",
            ])
    return header, rows


def camp_rows(by, groups):
    """每个营地：按"组 + 营地 id"一行，营地按出现顺序；局数按记录数算。"""
    header = ["分组", "营地", "局数", "清掉率", "首次交手", "首次靠近", "清掉用时", "清掉时等级",
              "附近阵亡"]
    rows = []
    for key, entries in groups:
        label = group_label(by, key)
        order = []
        by_id = {}
        for _, r in entries:
            for cid, c in pick_by_id(as_list(r, "camps"), "id"):
                if cid not in by_id:
                    by_id[cid] = []
                    order.append(cid)
                by_id[cid].append(c)
        for cid in order:
            cs = by_id[cid]
            cleared = [c for c in cs if num(c.get("t_cleared")) >= 0]
            # 首次交手（01d 起）：旧记录没有这个字段，按"没有"处理，写 -
            fought = [num(c.get("first_fight_at"), -1.0) for c in cs
                      if num(c.get("first_fight_at"), -1.0) >= 0]
            entered = [num(c.get("first_enter_at"), -1.0) for c in cs
                       if num(c.get("first_enter_at"), -1.0) >= 0]
            rows.append([
                label,
                cid,
                len(cs),
                fmt_pct(len(cleared) / len(cs)),
                fmt_clock(statistics.median(fought)) if fought else "-",
                fmt_clock(statistics.median(entered)) if entered else "-",
                fmt_clock(statistics.median([num(c.get("t_cleared")) for c in cleared]))
                if cleared else "-",
                fmt_median([num(c.get("hero_level_at_clear"), -1.0) for c in cleared
                            if num(c.get("hero_level_at_clear"), -1.0) >= 0]),
                fmt_mean([num(c.get("deaths_near"), 0.0) for c in cs]),
            ])
    return header, rows


def skill_rows(by, groups):
    """技能表（记录版本 4 起）：按"组 + 技能 key"一行，技能按出现顺序。
    次数是这一组里放的总次数；每局几次只按带 skill_casts 的局算（旧记录没有这个字段）；
    "6秒输出中位""敌人死亡中位"是每次放之后 6 秒窗口里 dmg_dealt / enemy_deaths 的中位；
    低血量放 = 放技能那一刻 hero_hp < 0.3 的次数。整组都没有这个字段的写 -。"""
    header = ["分组", "技能", "次数", "每局几次", "6秒输出中位", "敌人死亡中位", "低血量放"]
    rows = []
    for key, entries in groups:
        label = group_label(by, key)
        casts = []
        per_run = []
        for _, r in entries:
            v = r.get("skill_casts")
            if isinstance(v, list):
                casts.extend(item for item in v if isinstance(item, dict))
                per_run.append(len(v))
        if not casts:
            rows.append([label, "-", "-", "-", "-", "-", "-"])
            continue
        by_skill = {}
        order = []
        for item in casts:
            name = str(item.get("skill", ""))
            if name not in by_skill:
                by_skill[name] = []
                order.append(name)
            by_skill[name].append(item)
        for name in order:
            cs = by_skill[name]
            rows.append([
                label,
                name,
                len(cs),
                fmt_mean([float(n) for n in per_run]) if per_run else "-",
                fmt_median([num(item.get("dmg_dealt"), 0.0) for item in cs]),
                fmt_median([num(item.get("enemy_deaths"), 0.0) for item in cs]),
                sum(1 for item in cs if num(item.get("hero_hp"), 1.0) < 0.3),
            ])
    return header, rows


def encounter_rows(by, groups):
    """遭遇表（记录版本 4 起）：按组一行，一场遭遇一行数据合出来的计数。
    result 的取值见 docs/plans/pt/01_对局记录器.md 的 01g 一节；最后一列只数
    teams 恰好是 ["ally", "enemy"] 的场次。整组都没有这个字段的写 -。"""
    header = ["分组", "场数", "a胜", "b胜", "both", "draw", "友军对敌军"]
    rows = []
    for key, entries in groups:
        label = group_label(by, key)
        encs = []
        for _, r in entries:
            v = r.get("encounters")
            if isinstance(v, list):
                encs.extend(item for item in v if isinstance(item, dict))
        if not encs:
            rows.append([label, "-", "-", "-", "-", "-", "-"])
            continue
        results = [str(item.get("result", "")) for item in encs]
        rows.append([
            label,
            len(encs),
            results.count("a"),
            results.count("b"),
            results.count("both"),
            results.count("draw"),
            sum(1 for item in encs if item.get("teams") == ["ally", "enemy"]),
        ])
    return header, rows


def render(records, by):
    groups = group_records(records, by)
    parts = []
    header, rows = summary_rows(by, groups)
    parts.append(md_table("总表", header, rows))
    whdr, wrows = wave_rows(by, groups)
    if wrows:
        parts.append(md_table("每波", whdr, wrows))
    chdr, crows = camp_rows(by, groups)
    if crows:
        parts.append(md_table("每个营地", chdr, crows))
    parts.append(md_table("技能", *skill_rows(by, groups)))
    parts.append(md_table("遭遇", *encounter_rows(by, groups)))
    return "\n".join(parts)


def short(value, limit=80):
    try:
        text = json.dumps(value, ensure_ascii=False, sort_keys=True)
    except Exception:
        text = repr(value)
    if len(text) > limit:
        text = text[:limit] + "…"
    return text


def do_diff(file_a, file_b):
    a = load_json(file_a)
    b = load_json(file_b)
    if not isinstance(a, dict):
        warn(f"{file_a}：读不出来或不是记录")
        return 2
    if not isinstance(b, dict):
        warn(f"{file_b}：读不出来或不是记录")
        return 2
    a.pop("wall_seconds", None)
    b.pop("wall_seconds", None)
    if a == b:
        print("一致（除 wall_seconds）")
        return 0
    diffs = []
    keys = list(a.keys()) + [k for k in b.keys() if k not in a]
    for k in keys:
        if k not in a:
            diffs.append(f"{k}: 只在 B（{short(b[k])}）")
        elif k not in b:
            diffs.append(f"{k}: 只在 A（{short(a[k])}）")
        elif a[k] != b[k]:
            diffs.append(f"{k}: {short(a[k])} != {short(b[k])}")
    print("不一样的顶层字段：")
    for line in diffs[:20]:
        print(f"  {line}")
    if len(diffs) > 20:
        print(f"  …还有 {len(diffs) - 20} 个")
    return 1


def main():
    ap = argparse.ArgumentParser(
        prog="summarize_runs.py",
        description="汇总对局记录（PT-03b）：总表、每波、每个营地、技能、遭遇五张 Markdown 表 + --diff。",
        formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("paths", nargs="*", metavar="目录或JSON",
                    help="一个或多个目录 / 记录文件（--diff 时不用）")
    ap.add_argument("--by", default="level,profile,variant",
                    help="总表分组键，逗号分隔，默认 level,profile,variant")
    ap.add_argument("--md", default=None, metavar="文件", help="把同样内容写进这个文件")
    ap.add_argument("--diff", nargs=2, metavar=("A", "B"),
                    help="比较两份记录（去掉 wall_seconds）")
    args = ap.parse_args()

    if args.diff:
        if args.md:
            warn("--md 在 --diff 模式下用不上，忽略了")
        return do_diff(args.diff[0], args.diff[1])

    if not args.paths:
        print("SUMMARY: 要给至少一个目录或记录文件（--diff 除外）", file=sys.stderr)
        return 2
    by = [x.strip() for x in args.by.split(",") if x.strip()]
    bad = [k for k in by if k not in GROUP_KEYS]
    if bad:
        print(f"SUMMARY: --by 里不认识的键：{'、'.join(bad)}"
              f"（可用：{'、'.join(GROUP_KEYS)}）", file=sys.stderr)
        return 2

    records = load_records(args.paths)
    text = render(records, by)
    print(text)
    if args.md:
        Path(args.md).parent.mkdir(parents=True, exist_ok=True)
        Path(args.md).write_text(text + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
