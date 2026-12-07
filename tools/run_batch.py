#!/usr/bin/env python3
"""批量跑局（PT-03b）：枚举"关卡 × 画像 × 种子 × 变体"，同时开几个引擎各跑一局。

每局调单局启动器 tools/play_one.gd（PT-03，见 docs/plans/pt/03_单局启动器与批量跑器.md），
整局的控制台输出收进 <out>/logs/<局名>.log，对局记录写到 <out>/<局名>.json，
这一批的清单写进 <out>/manifest.json（开始跑时写一次，结束时重写一次）。
实验数据只增不删：输出目录里已经有记录、又没带 --resume（接着跑）或 --overwrite
（明确盖掉）时，一局都不跑，退出码 2。--resume 和 --overwrite 意思相反，不能同时给，
同时给也是退出码 2、什么都不写。

只用 Python 自带库。在工程根目录用 -I 运行（不 import 旁边的文件）：

  python -I tools/run_batch.py --out F:/godot_game/pt_runs/round1
  python -I tools/run_batch.py --out F:/godot_game/pt_runs/money --levels standard --sweep "levels.levels.{level}.sides.ally.income_mult=0.7,0.8,0.9,1.0"
  python -I tools/run_batch.py --out ... --dry-run     # 只打印计划，不跑、不建任何目录
  python -I tools/run_batch.py --out ... --resume      # 中断了接着跑；有旧清单时跳过的局沿用其 exit_code / 真实用时
  python -I tools/run_batch.py --out ... --summary     # 跑完接着打汇总表

参数（详见规格第 2.2 节）：
  --out 目录        必填。记录和日志放哪，目录不存在就建
  --levels a,b,c    关卡，默认 tutorial,standard,boss
  --profiles a,b,c  画像，默认 expert,average,novice
  --seeds A-B       种子，A-B 两头都算；或 a,b,c 逐个列。默认 20261128-20261147
  --minutes N       每局最长多少分钟游戏时间，默认 15
  --jobs N          同时开几个引擎，默认 min(6, 处理器数)
  --timeout 秒      每局最多跑多少真实秒，超了连引擎一起结束，默认 900
  --tune 路径=值    每局都改的可调数值，可写多次；路径里的 {level} 换成这一局的关卡
  --sweep 路径=v1,v2,…  把一个数值逐个换成这些值，每个值算一个变体 v1、v2…；只能给一次
  --bot 键=值       每局都覆盖的机器人参数，可写多次
  --hero KEY        传给每一局
  --tag 文本        传给每一局
  --dry-run         只打印要跑哪些局（局名 + --tune + --bot），不跑、不建目录

引擎先看环境变量 GODOT；没有就依次试 E:\\godot\\tools\\godot461\\Godot_v4.6.1-stable_win64_console.exe、
E:\\godot\\Godot_v4.6.1-stable_win64_console.exe（和 tools\\verify.bat 同一个顺序，
前一个不存在才试下一个）。
退出码：0 全部成功；1 有失败的局；2 用法或环境问题（参数写法不对、找不到引擎、
输出目录里已有记录又不让覆盖）。
"""

import argparse
import concurrent.futures
import json
import os
import subprocess
import sys
import time
from pathlib import Path

sys.stdout.reconfigure(encoding="utf-8", errors="replace")
sys.stderr.reconfigure(encoding="utf-8", errors="replace")

PROJECT_DIR = Path(__file__).resolve().parent.parent
# 和 tools\verify.bat 同一个顺序：先环境变量 GODOT，然后依次这两个固定路径
GODOT_CANDIDATES = [
    r"E:\godot\tools\godot461\Godot_v4.6.1-stable_win64_console.exe",
    r"E:\godot\Godot_v4.6.1-stable_win64_console.exe",
]
DEFAULT_LEVELS = "tutorial,standard,boss"
DEFAULT_PROFILES = "expert,average,novice"
DEFAULT_SEEDS = "20261128-20261147"
MANIFEST_NAME = "manifest.json"


def fail(msg):
    """用法 / 环境问题：打一行说明，退出码 2。"""
    print(f"RUN BATCH: {msg}")
    sys.exit(2)


def now_str():
    return time.strftime("%Y-%m-%d %H:%M:%S")


def find_engine():
    """先环境变量 GODOT，再依次试固定路径；只有前一个不存在才试下一个。"""
    candidates = []
    env = os.environ.get("GODOT")
    if env:
        candidates.append(env)
    candidates.extend(GODOT_CANDIDATES)
    for c in candidates:
        if c and Path(c).is_file():
            return c
    return None


def git_commit():
    try:
        r = subprocess.run(["git", "rev-parse", "--short", "HEAD"],
                           cwd=str(PROJECT_DIR), capture_output=True,
                           text=True, encoding="utf-8", errors="replace", timeout=15)
        if r.returncode == 0:
            return r.stdout.strip()
    except Exception:
        pass
    return ""


def split_list(text):
    return [x.strip() for x in text.split(",") if x.strip()]


def parse_seeds(text):
    """'A-B' 两头都算；'a,b,c' 逐个列。"""
    text = text.strip()
    try:
        if "-" in text:
            a, b = text.split("-", 1)
            seeds = list(range(int(a), int(b) + 1))
        else:
            seeds = [int(x) for x in text.split(",")]
    except ValueError:
        fail(f"--seeds 写法不对：{text!r}（要 A-B 或 a,b,c）")
        return []
    if not seeds:
        fail("--seeds 是空的")
    return seeds


def parse_key_values(raw_items, flag):
    """每项 '键=值'，返回 [(键, 原始值串)]。"""
    out = []
    for item in raw_items:
        if "=" not in item:
            fail(f"{flag} 写法不对：{item!r}（要 键=值）")
        key, value = item.split("=", 1)
        out.append((key.strip(), value.strip()))
    return out


def parse_tune(raw_items):
    """--tune 路径=值，值按浮点；{level} 由每一局自己替换。"""
    out = []
    for path, value in parse_key_values(raw_items, "--tune"):
        try:
            out.append((path, float(value)))
        except ValueError:
            fail(f"--tune 的值不是数字：{path}={value}")
    return out


def parse_sweep(raw):
    """--sweep 路径=v1,v2,…；每个值算一个变体。"""
    if "=" not in raw:
        fail(f"--sweep 写法不对：{raw!r}（要 路径=值1,值2,…）")
    path, values = raw.split("=", 1)
    nums = []
    for v in values.split(","):
        v = v.strip()
        if not v:
            continue
        try:
            nums.append(float(v))
        except ValueError:
            fail(f"--sweep 的值不是数字：{v!r}")
    if not nums:
        fail("--sweep 至少要一个值")
    return path.strip(), nums


def bot_value(text):
    """和单局启动器同一个读法：true/false 布尔；数字按浮点；带逗号拆列表；其余字符串。"""
    if text == "true":
        return True
    if text == "false":
        return False
    if "," in text:
        return [bot_value(x) for x in text.split(",") if x != ""]
    try:
        return float(text)
    except ValueError:
        return text


def fmt_num(x):
    """15.0 → '15'，0.8 → '0.8'。"""
    if isinstance(x, float) and x.is_integer():
        return str(int(x))
    return str(x)


def fmt_clock(sec):
    """787.4 → '13:07'；没有是 '-'。"""
    if sec is None or sec < 0:
        return "-"
    total = int(sec)
    return f"{total // 60}:{total % 60:02d}"


def build_plan(args):
    """枚举 关卡 × 画像 × 种子 × 变体。返回 (plan, levels, profiles, seeds, variants)。"""
    levels = split_list(args.levels)
    profiles = split_list(args.profiles)
    if not levels:
        fail("--levels 是空的")
    if not profiles:
        fail("--profiles 是空的")
    seeds = parse_seeds(args.seeds)
    tune = parse_tune(args.tune)
    sweep_path = None
    sweep_values = []
    if args.sweep is not None:
        sweep_path, sweep_values = parse_sweep(args.sweep)
    bots = parse_key_values(args.bot, "--bot")
    if sweep_path is None:
        variants = [("base", tune)]
    else:
        variants = [(f"v{i}", tune + [(sweep_path, v)]) for i, v in enumerate(sweep_values, 1)]
    plan = []
    seen = set()
    for level in levels:
        for profile in profiles:
            for seed in seeds:
                for variant, tune_items in variants:
                    name = f"{level}__{profile}__s{seed}__{variant}"
                    if name in seen:
                        continue  # 种子或画像重复列了：同一局只跑一次
                    seen.add(name)
                    items = [(p.replace("{level}", level), v) for p, v in tune_items]
                    plan.append({
                        "name": name,
                        "level": level,
                        "profile": profile,
                        "seed": seed,
                        "variant": variant,
                        "tune": dict(items),
                        "bot": {k: bot_value(v) for k, v in bots},
                        "tune_items": items,
                        "bot_items": bots,
                    })
    return plan, levels, profiles, seeds, variants


def game_cmd(engine, game, args, record_path):
    cmd = [engine, "--headless", "--fixed-fps", "60", "--path", str(PROJECT_DIR),
           "--script", "res://tools/play_one.gd", "--",
           f"--level={game['level']}", f"--seed={game['seed']}",
           f"--profile={game['profile']}", f"--minutes={fmt_num(args.minutes)}",
           f"--out={record_path}"]
    if args.hero:
        cmd.append(f"--hero={args.hero}")
    if args.tag:
        cmd.append(f"--tag={args.tag}")
    for path, value in game["tune_items"]:
        cmd.append(f"--tune={path}={fmt_num(value)}")
    for key, raw in game["bot_items"]:
        cmd.append(f"--bot={key}={raw}")
    return cmd


def kill_tree(proc):
    """超时连引擎一起结束：只杀包装进程会留下真正的引擎进程。"""
    if os.name == "nt":
        subprocess.run(["taskkill", "/F", "/T", "/PID", str(proc.pid)],
                       capture_output=True, check=False)
    try:
        proc.kill()
    except OSError:
        pass  # taskkill 已经把它结束了


def read_record(record_path):
    if not record_path.is_file():
        return None
    try:
        data = json.loads(record_path.read_text(encoding="utf-8"))
    except Exception:
        return None
    return data if isinstance(data, dict) else None


def run_game(engine, game, args, out_dir):
    """跑一局，返回这一局在清单里该填的字段。"""
    record_path = out_dir / f"{game['name']}.json"
    log_path = out_dir / "logs" / f"{game['name']}.log"
    cmd = game_cmd(engine, game, args, record_path.as_posix())
    started = time.time()
    proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            text=True, encoding="utf-8", errors="replace",
                            cwd=str(PROJECT_DIR))
    timed_out = False
    output = ""
    try:
        output, _ = proc.communicate(timeout=args.timeout)
    except subprocess.TimeoutExpired:
        timed_out = True
        kill_tree(proc)
        try:
            output, _ = proc.communicate(timeout=30)
        except (subprocess.TimeoutExpired, ValueError):
            output = output or ""
    wall = time.time() - started

    log_path.parent.mkdir(parents=True, exist_ok=True)
    log_path.write_text(output or "", encoding="utf-8", errors="replace")

    record = read_record(record_path)
    exit_code = proc.returncode if proc.returncode is not None else -1
    ok = (exit_code == 0) and (record is not None)
    error = ""
    if timed_out:
        error = f"timeout（超过 {fmt_num(args.timeout)}s，已连引擎一起结束）"
    elif exit_code != 0:
        error = f"引擎退出码 {exit_code}"
    elif record is None:
        error = "记录缺失或读不出来"
    result = ""
    outcome_seconds = -1.0
    if record is not None:
        outcome = record.get("outcome")
        if isinstance(outcome, dict):
            result = str(outcome.get("result", ""))
            sec = outcome.get("seconds")
            if isinstance(sec, (int, float)) and not isinstance(sec, bool):
                outcome_seconds = float(sec)
    return {
        "exit_code": exit_code,
        "wall_seconds": round(wall, 2),
        "result": result,
        "outcome_seconds": outcome_seconds,
        "ok": ok,
        "error": error,
    }


def make_manifest(args, plan, engine):
    profiles_data = {}
    try:
        profiles_data = json.loads(
            (PROJECT_DIR / "data" / "player_profiles.json").read_text(encoding="utf-8"))
    except Exception:
        profiles_data = {}  # 复盘时知道当时机器人是怎么配的；读不到就空着
    games = []
    for g in plan:
        games.append({
            "name": g["name"], "level": g["level"], "profile": g["profile"],
            "seed": g["seed"], "variant": g["variant"],
            "tune": g["tune"], "bot": g["bot"],
            "exit_code": None, "wall_seconds": 0.0,
            "result": "", "outcome_seconds": -1.0,
            "ok": False, "error": "",
        })
    sweep = {"path": None, "values": []}
    if args.sweep is not None:
        path, values = parse_sweep(args.sweep)
        sweep = {"path": path, "values": values}
    return {
        "command": subprocess.list2cmdline(sys.argv),
        "args": {
            "out": args.out,
            "levels": split_list(args.levels),
            "profiles": split_list(args.profiles),
            "seeds": parse_seeds(args.seeds),
            "minutes": args.minutes,
            "jobs": args.jobs,
            "timeout": args.timeout,
            "tune": [{"path": p, "value": v} for p, v in parse_tune(args.tune)],
            "sweep": sweep,
            "bot": {k: bot_value(v) for k, v in parse_key_values(args.bot, "--bot")},
            "hero": args.hero,
            "tag": args.tag,
            "resume": args.resume,
            "overwrite": args.overwrite,
            "summary": args.summary,
        },
        "build": {
            "git_commit": git_commit(),
            "project_dir": str(PROJECT_DIR),
            "godot": engine,
            "profiles": profiles_data,
        },
        "started_at": now_str(),
        "ended_at": "",
        "wall_seconds": 0,
        "status": "running",
        "ok": 0,
        "failed": 0,
        "skipped": 0,
        "total": len(plan),
        "games": games,
    }


def write_manifest(out_dir, manifest):
    (out_dir / MANIFEST_NAME).write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8")


def dry_run(plan, args, levels, profiles, seeds, variants):
    """只打印计划，不跑、不建任何目录。"""
    head = (f"计划：{len(levels)} 关 × {len(profiles)} 画像 × {len(seeds)} 种子 "
            f"× {len(variants)} 变体 = {len(plan)} 局（--dry-run，不跑、不建目录）")
    if args.hero:
        head += f"（--hero={args.hero}）"
    if args.tag:
        head += f"（--tag={args.tag}）"
    print(head)
    for i, game in enumerate(plan, 1):
        extra = ""
        if game["tune_items"]:
            extra += "  " + " ".join(f"--tune={p}={fmt_num(v)}" for p, v in game["tune_items"])
        if game["bot_items"]:
            extra += "  " + " ".join(f"--bot={k}={raw}" for k, raw in game["bot_items"])
        print(f"  {i:>3}. {game['name']}{extra}")
    return 0


def main():
    args = build_arg_parser().parse_args()
    # --resume 和 --overwrite 意思相反（一个"别盖"、一个"可以盖"），不能同时给：
    # 一开始就拦下，什么都不写、不建输出目录；带 --dry-run 也一样退出码 2
    if args.resume and args.overwrite:
        fail("--resume 和 --overwrite 不能同时给：接着跑只用 --resume，明确盖掉只用 --overwrite")
    plan, levels, profiles, seeds, variants = build_plan(args)
    if args.dry_run:
        return dry_run(plan, args, levels, profiles, seeds, variants)

    out_dir = Path(args.out)
    # 实验数据只增不删：已有记录又不让接着跑 / 明确盖掉时，一局都不跑、什么都不写
    # （这条守卫放在找引擎之前：不该跑的批次不依赖引擎在不在）
    existing = []
    if out_dir.is_dir():
        existing = [p for p in out_dir.glob("*.json") if p.name != MANIFEST_NAME]
    if existing and not args.resume and not args.overwrite:
        print(f"输出目录 {args.out} 里已有 {len(existing)} 份记录，一局都不跑：")
        print("  接着跑加 --resume；确定要盖掉加 --overwrite（实验数据只增不删，默认不覆盖）")
        return 2

    engine = find_engine()
    if engine is None:
        fail(f"找不到 Godot 引擎：环境变量 GODOT 和 "
             f"{GODOT_CANDIDATES[0]}、{GODOT_CANDIDATES[1]} 都不存在")
    if args.jobs < 1:
        fail("--jobs 至少要 1")
    if args.timeout <= 0:
        fail("--timeout 要大于 0")
    out_dir.mkdir(parents=True, exist_ok=True)

    manifest = make_manifest(args, plan, engine)
    # --resume：记录已在而且读得出的局跳过，计入 skipped；读不出来的重跑。
    # 输出目录里有读得出来的旧清单（dict、有 games 列表）时，跳过的局沿用它记下的
    # exit_code 和真实用时——中断的那一批里已经跑完的局，数据不丢。--overwrite 不沿用。
    old_games = {}
    if args.resume and not args.overwrite:
        old_manifest = read_record(out_dir / MANIFEST_NAME)
        if isinstance(old_manifest, dict) and isinstance(old_manifest.get("games"), list):
            for g in old_manifest["games"]:
                if isinstance(g, dict) and isinstance(g.get("name"), str):
                    old_games[g["name"]] = g
    todo = []
    for g, entry in zip(plan, manifest["games"]):
        if args.resume:
            old = read_record(out_dir / f"{g['name']}.json")
            if old is not None:
                outcome = old.get("outcome")
                if isinstance(outcome, dict):
                    entry["result"] = str(outcome.get("result", ""))
                    sec = outcome.get("seconds")
                    if isinstance(sec, (int, float)) and not isinstance(sec, bool):
                        entry["outcome_seconds"] = float(sec)
                entry["ok"] = True
                prev = old_games.get(g["name"])
                if prev is not None:
                    if isinstance(prev.get("exit_code"), int):
                        entry["exit_code"] = prev["exit_code"]
                    prev_wall = prev.get("wall_seconds")
                    if isinstance(prev_wall, (int, float)) and not isinstance(prev_wall, bool):
                        entry["wall_seconds"] = float(prev_wall)
                manifest["skipped"] += 1
                continue
        todo.append(g)
    write_manifest(out_dir, manifest)

    batch_started = time.time()
    ok_count = 0  # ok 只数真正跑过且成功的局；跳过的是 skipped，四类加起来是 total
    failed = []
    entries_by_name = {g["name"]: entry for g, entry in zip(plan, manifest["games"])}
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as pool:
        futures = {pool.submit(run_game, engine, g, args, out_dir): g for g in todo}
        for fut in concurrent.futures.as_completed(futures):
            g = futures[fut]
            try:
                res = fut.result()
            except Exception as exc:  # 兜底：批量跑器自己出的错也算这一局失败
                res = {"exit_code": -1, "wall_seconds": 0.0, "result": "",
                       "outcome_seconds": -1.0, "ok": False,
                       "error": f"批量跑器异常：{exc}"}
            entry = entries_by_name[g["name"]]
            entry.update(res)
            if res["ok"]:
                ok_count += 1
                print(f"[ok] {g['name']} {res['result'] or '-'} "
                      f"{fmt_clock(res['outcome_seconds'])} ({int(res['wall_seconds'])}s)")
            else:
                failed.append(entry)
                print(f"[fail] {g['name']} {res['error']} ({int(res['wall_seconds'])}s)")

    manifest["ok"] = ok_count
    manifest["failed"] = len(failed)
    manifest["ended_at"] = now_str()
    manifest["wall_seconds"] = int(time.time() - batch_started)
    manifest["status"] = "ok" if not failed else "failed"
    write_manifest(out_dir, manifest)

    print(f"BATCH RESULT: ok={ok_count} failed={len(failed)} skipped={manifest['skipped']} "
          f"total={len(plan)} wall={manifest['wall_seconds']}s out={args.out}")
    if failed:
        print("失败的局：")
        for entry in failed[:50]:
            print(f"  {entry['name']}  {entry['error']}")
        if len(failed) > 50:
            print(f"  …还有 {len(failed) - 50} 个，全部见 {args.out}/{MANIFEST_NAME}")

    if args.summary:
        sum_py = Path(__file__).resolve().parent / "summarize_runs.py"
        subprocess.run([sys.executable, "-I", str(sum_py), args.out])
    return 0 if not failed else 1


def build_arg_parser():
    ap = argparse.ArgumentParser(
        prog="run_batch.py",
        description="批量跑局（PT-03b）：枚举关卡 × 画像 × 种子 × 变体，开多个引擎各跑一局。",
        formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--out", required=True, metavar="目录", help="记录和日志放哪（必填）")
    ap.add_argument("--levels", default=DEFAULT_LEVELS, help="关卡，逗号分隔")
    ap.add_argument("--profiles", default=DEFAULT_PROFILES, help="画像，逗号分隔")
    ap.add_argument("--seeds", default=DEFAULT_SEEDS, help="A-B 两头都算，或 a,b,c")
    ap.add_argument("--minutes", type=float, default=15.0, help="每局最长多少分钟游戏时间")
    ap.add_argument("--jobs", type=int, default=min(6, os.cpu_count() or 1),
                    help="同时开几个引擎")
    ap.add_argument("--timeout", type=float, default=900.0,
                    help="每局最多多少真实秒，超了连引擎一起结束")
    ap.add_argument("--tune", action="append", default=[], metavar="路径=值",
                    help="每局都改的可调数值，可写多次；{level} 换成关卡")
    ap.add_argument("--sweep", metavar="路径=值1,值2,…",
                    help="把一个数值逐个换成这些值，每个值一个变体；只能给一次")
    ap.add_argument("--bot", action="append", default=[], metavar="键=值",
                    help="每局都覆盖的机器人参数，可写多次")
    ap.add_argument("--hero", default="", help="传给每一局的英雄")
    ap.add_argument("--tag", default="", help="传给每一局的标记")
    ap.add_argument("--resume", action="store_true",
                    help="记录已在的局跳过，接着跑（不能和 --overwrite 同给）")
    ap.add_argument("--overwrite", action="store_true",
                    help="明确允许盖掉同名旧记录（不能和 --resume 同给）")
    ap.add_argument("--dry-run", action="store_true", help="只打印计划，不跑、不建目录")
    ap.add_argument("--summary", action="store_true", help="跑完接着打汇总表")
    return ap


if __name__ == "__main__":
    sys.exit(main())
