#!/usr/bin/env python3
"""清营单挑的批量跑器（数值平衡验证用）：把一批场景按英雄配置分组，同时开几个引擎挨个打，
最后合成一份结果、打一张汇总表。只新增文件，不改游戏代码、不动 data/tuning.json。

用法（在工程根目录运行）：
  python -I tools/duel_batch.py --scenarios 清单.json --out F:/godot_game/balance_runs/duels/<实验名> [参数…]

场景清单是一个 JSON 数组，每一项的键和 tools/camp_duel.gd 的 --plan 一样：
  hero, hero_level, build, camp, tactic, help（都必填；build / help 可以是空串），
  repeats（这一组打几场，省略用 --repeats）、cap（每场最多多少秒）、think（“玩家”多久操作一次）、
  fumble（每一次操作点空了的概率，0 到 1）、id（省略自动起名）

参数：
  --scenarios 路径   场景清单（必填）
  --out 目录         必填。plans\\ raw\\ logs\\ 和合成后的 duels.json、summary.md 都放在这里
  --repeats N        清单里没写 repeats 的场景打几场（20）
  --jobs N           同时开几个引擎（6）
  --level KEY        在哪一关的地图上打（tutorial）
  --seed N           第一个种子的基数；每一场的种子由它和场序号算出来（20261128）
  --tune 路径=值     临时改一个可调数值，可以写多次（传给每一组）
  --timeout 秒       每个引擎进程最多跑多少真实秒（3600）
  --appdata 目录     引擎的 APPDATA 指到这里，user:// 就不落到 C 盘、也不和别的副本抢
  --dry-run          只打印计划
  --split            每个场景一个引擎进程（默认同一种英雄配置的场景由同一个进程接着打）

同一种英雄配置（hero、hero_level、build）的场景分在同一组、由同一个引擎进程接着打（换配置要重载关卡）。
退出码：0 所有引擎都是 0；1 有引擎报错或参数错误；2 参数错误（一组都不跑）。
"""

import argparse
import json
import os
import pathlib
import statistics
import subprocess
import sys
import time

HERE = pathlib.Path(__file__).resolve().parent
PROJECT = HERE.parent
ENTRY = "res://tools/camp_duel.gd"
DEFAULT_GODOT = r"E:\godot\tools\godot461\Godot_v4.6.1-stable_win64_console.exe"
DEFAULT_APPDATA = r"F:\godot_game\balance_runs\_userdata"
SCENARIO_KEYS = ("hero", "hero_level", "build", "camp", "tactic", "help")


def godot_path():
    return os.environ.get("GODOT") or DEFAULT_GODOT


def read_scenarios(path):
    text = pathlib.Path(path).read_text(encoding="utf-8-sig")
    data = json.loads(text)
    if not isinstance(data, list) or not data:
        raise ValueError("场景清单要是一个非空的 JSON 数组")
    return data


def normalise(raw, default_repeats):
    out = []
    for i, entry in enumerate(raw):
        for key in SCENARIO_KEYS:
            if key not in entry:
                raise ValueError("第 %d 个场景缺 %s" % (i + 1, key))
        sc = {key: entry[key] for key in SCENARIO_KEYS}
        sc["hero_level"] = int(sc["hero_level"])
        sc["build"] = str(sc["build"] or "")
        sc["help"] = str(sc["help"] or "")
        sc["repeats"] = int(entry.get("repeats", default_repeats))
        if entry.get("cap") is not None:
            sc["cap"] = float(entry["cap"])
        if entry.get("think") is not None:
            sc["think"] = float(entry["think"])
        if entry.get("fumble") is not None:
            sc["fumble"] = float(entry["fumble"])
        sc["id"] = str(entry.get("id") or "%s_L%d|%s|%s|%s|%s" % (
            sc["hero"].replace("hu_", "", 1), sc["hero_level"], sc["build"] or "noskill",
            sc["camp"], sc["tactic"], sc["help"] or "nohelp"))
        out.append(sc)
    return out


def group(scenarios, split=False):
    """同一种英雄配置的分在一组；split=True 时每个场景一组（换配置重载关卡只要几秒，
    场景少而每场又长的时候这样并行得更满）"""
    groups = []
    index = {}
    for sc in scenarios:
        key = sc["id"] if split else (sc["hero"], sc["hero_level"], sc["build"])
        if key not in index:
            index[key] = len(groups)
            groups.append([])
        groups[index[key]].append(sc)
    return groups


def percentile(values, q):
    if not values:
        return float("nan")
    ordered = sorted(values)
    pos = (len(ordered) - 1) * q
    lo = int(pos)
    hi = min(lo + 1, len(ordered) - 1)
    return ordered[lo] + (ordered[hi] - ordered[lo]) * (pos - lo)


def summarise(duels):
    """每个场景一行。阵亡的场次 hp_end 记 0（它就是“剩下多少血”），用时只统计清掉的场次"""
    rows = {}
    for d in duels:
        rows.setdefault(d["id"], []).append(d)
    table = []
    for sid, items in rows.items():
        n = len(items)
        cleared = [d for d in items if d["outcome"] == "cleared"]
        died = [d for d in items if d["outcome"] == "died"]
        timeout = [d for d in items if d["outcome"] == "timeout"]
        seconds = [d["seconds"] for d in cleared]
        hp_end = [d["hp_end"] for d in items]
        hp_clear = [d["hp_at_clear"] for d in cleared]
        left_at_death = [d["camp_left"] for d in died]
        focus = [d["t_death"] - d["t_first_hit"] for d in died if d["t_first_hit"] >= 0]
        first = items[0]
        table.append({
            "id": sid, "n": n, "cleared": len(cleared), "died": len(died), "timeout": len(timeout),
            "seconds_med": statistics.median(seconds) if seconds else float("nan"),
            "seconds_max": max(seconds) if seconds else float("nan"),
            "hp_end_med": statistics.median(hp_end) if hp_end else float("nan"),
            "hp_end_p20": percentile(hp_end, 0.2),
            "hp_end_min": min(hp_end) if hp_end else float("nan"),
            "hp_clear_med": statistics.median(hp_clear) if hp_clear else float("nan"),
            "left_at_death_med": statistics.median(left_at_death) if left_at_death else float("nan"),
            "focus_med": statistics.median(focus) if focus else float("nan"),
            "camp_total_hp": first.get("camp_total_hp", 0.0),
            "hp_max": first.get("hp_max", 0.0),
            "casts_med": statistics.median([d["casts"] for d in items]),
        })
    order = {}
    for i, d in enumerate(duels):
        order.setdefault(d["id"], i)
    table.sort(key=lambda r: order[r["id"]])
    return table


def fmt(value, spec=".2f"):
    return "-" if value != value else format(value, spec)


def table_text(table):
    head = ["场景", "场", "清", "亡", "超", "用时中位", "用时最长", "剩血中位", "剩血P20", "剩血最低",
            "清时血中位", "倒时营地剩", "挨打到倒", "放技能"]
    lines = ["| " + " | ".join(head) + " |", "|" + "---|" * len(head)]
    for r in table:
        lines.append("| %s | %d | %d | %d | %d | %s | %s | %s | %s | %s | %s | %s | %s | %s |" % (
            r["id"], r["n"], r["cleared"], r["died"], r["timeout"],
            fmt(r["seconds_med"], ".0f"), fmt(r["seconds_max"], ".0f"),
            fmt(r["hp_end_med"]), fmt(r["hp_end_p20"]), fmt(r["hp_end_min"]), fmt(r["hp_clear_med"]),
            fmt(r["left_at_death_med"]), fmt(r["focus_med"], ".1f"), fmt(r["casts_med"], ".0f")))
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description="清营单挑的批量跑器")
    parser.add_argument("--scenarios", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--repeats", type=int, default=20)
    parser.add_argument("--jobs", type=int, default=6)
    parser.add_argument("--level", default="tutorial")
    parser.add_argument("--seed", type=int, default=20261128)
    parser.add_argument("--tune", action="append", default=[])
    parser.add_argument("--timeout", type=float, default=3600.0)
    parser.add_argument("--appdata", default=DEFAULT_APPDATA)
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--split", action="store_true", help="每个场景一个引擎进程（默认按英雄配置分组）")
    args = parser.parse_args()

    try:
        scenarios = normalise(read_scenarios(args.scenarios), args.repeats)
    except (OSError, ValueError) as problem:
        print("DUEL BATCH: 参数错误：%s" % problem)
        return 2
    if args.jobs < 1 or args.repeats < 1:
        print("DUEL BATCH: 参数错误：--jobs 和 --repeats 要大于 0")
        return 2
    godot = godot_path()
    if not pathlib.Path(godot).is_file():
        print("DUEL BATCH: 参数错误：找不到引擎 %s（用环境变量 GODOT 指定）" % godot)
        return 2
    groups = group(scenarios, args.split)
    total = sum(sc["repeats"] for g in groups for sc in g)
    print("DUEL BATCH: %d 个场景、%d 组（引擎进程）、一共 %d 场；同时开 %d 个" % (
        len(scenarios), len(groups), total, args.jobs))
    if args.dry_run:
        for i, g in enumerate(groups):
            print("  组 %d: %s  %d 场" % (i, [sc["id"] for sc in g], sum(sc["repeats"] for sc in g)))
        return 0

    out = pathlib.Path(args.out)
    plans_dir, raw_dir, logs_dir = out / "plans", out / "raw", out / "logs"
    for folder in (plans_dir, raw_dir, logs_dir):
        folder.mkdir(parents=True, exist_ok=True)
    if any(raw_dir.glob("*.json")):
        print("DUEL BATCH: 参数错误：%s 里已经有结果（数据只增不删），换一个目录名" % raw_dir)
        return 2

    env = dict(os.environ)
    env["APPDATA"] = args.appdata
    plan_paths = []
    for i, g in enumerate(groups):
        plan = plans_dir / ("g%02d.json" % i)
        plan.write_text(json.dumps(g, ensure_ascii=False, indent=1), encoding="utf-8")
        plan_paths.append(plan)

    running = []
    queue = list(range(len(groups)))
    failed = 0
    started = time.time()
    while queue or running:
        while queue and len(running) < args.jobs:
            i = queue.pop(0)
            cmd = [godot, "--headless", "--fixed-fps", "60", "--path", ".", "--script", ENTRY, "--",
                   "--plan=%s" % plan_paths[i].as_posix(), "--out=%s" % (raw_dir / ("g%02d.json" % i)).as_posix(),
                   "--level=%s" % args.level, "--seed=%d" % args.seed]
            cmd += ["--tune=%s" % t for t in args.tune]
            log = open(logs_dir / ("g%02d.log" % i), "w", encoding="utf-8", errors="replace")
            proc = subprocess.Popen(cmd, cwd=str(PROJECT), env=env, stdout=log, stderr=subprocess.STDOUT)
            running.append((i, proc, log))
        time.sleep(1.0)
        still = []
        for i, proc, log in running:
            code = proc.poll()
            if code is None:
                if time.time() - started > args.timeout:
                    proc.kill()
                    code = -9
                else:
                    still.append((i, proc, log))
                    continue
            log.close()
            if code != 0:
                failed += 1
                print("DUEL BATCH: 组 %d 的引擎退出码 %d（日志 %s）" % (i, code, logs_dir / ("g%02d.log" % i)))
        running = still

    duels = []
    for i in range(len(groups)):
        path = raw_dir / ("g%02d.json" % i)
        if path.is_file():
            duels.extend(json.loads(path.read_text(encoding="utf-8"))["duels"])
    (out / "duels.json").write_text(json.dumps({
        "scenarios": args.scenarios, "tuning": args.tune, "level": args.level, "seed": args.seed,
        "repeats": args.repeats, "duels": duels}, ensure_ascii=False, indent=1), encoding="utf-8")
    table = summarise(duels)
    text = table_text(table)
    (out / "summary.md").write_text("# 清营单挑 %s\n\n调参：%s\n\n%s\n" % (
        out.name, "，".join(args.tune) if args.tune else "无（底表）", text), encoding="utf-8")
    print(text)
    print("DUEL BATCH RESULT: duels=%d groups=%d failed_groups=%d seconds=%.0f out=%s" % (
        len(duels), len(groups), failed, time.time() - started, out))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
