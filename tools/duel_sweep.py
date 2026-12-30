#!/usr/bin/env python3
"""给清营单挑扫数值（数值平衡验证用）：一组一组的临时调参（--tune）挨个跑同一份场景清单，
每一组跑完按门槛判一次，最后打一张“哪一组过了哪几条”的对照表。只读数据表，不写 data/。

用法（在工程根目录运行）：
  python -I tools/duel_sweep.py --scenarios 清单.json --sets 调参组.json --out F:/godot_game/balance_runs/duels/<实验名> [参数…]

调参组是一个 JSON 数组，每一项 {"name": "组名", "tune": ["路径=值", …]}；tune 可以省略（就是底表）。
其它参数同 tools/duel_batch.py（--repeats、--jobs、--level、--seed、--timeout、--appdata）。
可选 --judge-out 路径：把每一组的门槛判定表追加写进这个文件（Markdown）。
每一组的结果在 <out>/<组名>/ 里（duels.json、summary.md、logs\\），数据只增不删：组名目录已经存在就跳过这一组。
退出码：0 每一组都正常跑完（不管过没过门槛）；1 有引擎报错或参数错误；2 参数错误（一组都不跑）。
"""

import argparse
import json
import pathlib
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent


def run(cmd):
    proc = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace")
    return proc.returncode, proc.stdout + proc.stderr


def main():
    parser = argparse.ArgumentParser(description="给清营单挑扫数值")
    parser.add_argument("--scenarios", required=True)
    parser.add_argument("--sets", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--repeats", type=int, default=12)
    parser.add_argument("--jobs", type=int, default=6)
    parser.add_argument("--level", default="tutorial")
    parser.add_argument("--seed", type=int, default=20261128)
    parser.add_argument("--timeout", type=float, default=3600.0)
    parser.add_argument("--appdata", default=None)
    parser.add_argument("--judge-out", default="")
    parser.add_argument("--judge-args", default="", help="传给 duel_judge.py 的额外参数，例如 --only=轻营")
    parser.add_argument("--split", action="store_true", help="传给 duel_batch.py：每个场景一个引擎进程")
    args = parser.parse_args()

    try:
        sets = json.loads(pathlib.Path(args.sets).read_text(encoding="utf-8-sig"))
    except (OSError, ValueError) as problem:
        print("DUEL SWEEP: 参数错误：%s" % problem)
        return 2
    if not isinstance(sets, list) or not sets:
        print("DUEL SWEEP: 参数错误：调参组要是一个非空的 JSON 数组")
        return 2
    names = [str(entry.get("name") or "") for entry in sets]
    if any(name == "" for name in names) or len(set(names)) != len(names):
        print("DUEL SWEEP: 参数错误：每一组要有不重复的 name")
        return 2
    out = pathlib.Path(args.out)
    lines = []
    bad = 0
    for entry in sets:
        name = str(entry["name"])
        target = out / name
        if target.exists():
            print("DUEL SWEEP: 跳过 %s（%s 已经有了）" % (name, target))
        else:
            cmd = [sys.executable, "-I", "-X", "utf8", str(HERE / "duel_batch.py"), "--scenarios", args.scenarios, "--out", str(target),
                   "--repeats", str(args.repeats), "--jobs", str(args.jobs), "--level", args.level,
                   "--seed", str(args.seed), "--timeout", str(args.timeout)]
            for tune in entry.get("tune", []):
                cmd += ["--tune", str(tune)]
            if args.appdata:
                cmd += ["--appdata", args.appdata]
            if args.split:
                cmd += ["--split"]
            code, text = run(cmd)
            print(text[-1500:])
            if code != 0:
                bad += 1
                print("DUEL SWEEP: 组 %s 的批量跑器退出码 %d" % (name, code))
        code, text = run([sys.executable, "-I", "-X", "utf8", str(HERE / "duel_judge.py"), str(target)] + args.judge_args.split())
        summary = [line for line in text.splitlines() if line.startswith("DUEL JUDGE:")]
        verdict = summary[-1] if summary else "（没有判定结果）"
        lines.append("## %s\n\n调参：%s\n\n%s\n" % (name, "，".join(entry.get("tune", [])) or "无（底表）", text.strip()))
        print("SWEEP RESULT: %s | %s" % (name, verdict))
    table = ["| 组 | 门槛判定 |", "|---|---|"]
    for name in names:
        target = out / name
        if not (target / "duels.json").is_file():
            table.append("| %s | 没跑成 |" % name)
            continue
        code, text = run([sys.executable, "-I", "-X", "utf8", str(HERE / "duel_judge.py"), str(target)] + args.judge_args.split())
        passed = [line.split("|")[1].strip() for line in text.splitlines()
                  if line.startswith("| ") and "**达标**" in line]
        failed = [line.split("|")[1].strip() for line in text.splitlines()
                  if line.startswith("| ") and "**未达标**" in line]
        table.append("| %s | 达标 %d：%s<br>未达标 %d：%s |" % (
            name, len(passed), "；".join(passed) or "-", len(failed), "；".join(failed) or "-"))
    report = "\n".join(table)
    print(report)
    if args.judge_out:
        with open(args.judge_out, "a", encoding="utf-8") as handle:
            handle.write("# 扫数值 %s\n\n%s\n\n%s\n\n" % (out.name, report, "\n".join(lines)))
    print("DUEL SWEEP: %d 组，%d 组没跑成" % (len(sets), bad))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
