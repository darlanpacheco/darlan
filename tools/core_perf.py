#!/usr/bin/env python3
import argparse
import json
import os
import re
import signal
import subprocess
import sys
import time

ROOT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "frontend")
LINE = re.compile(r"profile: draws ([\d.]+)/s, core runs ([\d.]+)/s, run ([\d.]+) ms \(max ([\d.]+)\), get_frame ([\d.]+) ms, draw ([\d.]+) ms")
FIELDS = ("draws", "runs", "run_ms", "run_max_ms", "get_frame_ms", "draw_ms")


def measure(core, content, seconds, warmup, frontend, extra):
    path = core if os.sep in core else os.path.join(ROOT, "builds", "linux", "cores", core + ".so")
    if not os.path.exists(path):
        raise ValueError("no core library %s" % path)
    command = [frontend, "--core", path, content] + extra
    env = dict(os.environ, FRONTEND_PROFILE="1")
    process = subprocess.Popen(command, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True, start_new_session=True)
    samples = []
    start = time.time()
    try:
        for line in process.stderr:
            found = LINE.search(line)
            if found:
                samples.append([float(x) for x in found.groups()])
            if time.time() - start > seconds + warmup:
                break
    finally:
        try:
            os.killpg(process.pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
        process.wait(timeout=10)
    kept = samples[warmup:]
    if not kept:
        raise ValueError("the frontend printed no profile lines (%d samples, warm-up %d): is the game running?" % (len(samples), warmup))
    result = {"core": os.path.basename(path), "content": os.path.basename(content), "seconds": len(kept)}
    for index, field in enumerate(FIELDS):
        column = [sample[index] for sample in kept]
        result[field] = max(column) if field == "run_max_ms" else sum(column) / len(column)
        result[field + "_min"] = min(column)
    return result


def row(label, value, base, lower_is_better):
    if base is None or base == 0:
        return "%-14s %10.2f" % (label, value)
    change = (value - base) / base * 100.0
    good = change < 0 if lower_is_better else change > 0
    return "%-14s %10.2f %10.2f %+9.1f%%  %s" % (label, value, base, change, "better" if good else "worse" if abs(change) > 1 else "same")


def main(argv):
    parser = argparse.ArgumentParser(prog="core_perf.py", description="measures a core in the frontend and compares it with a baseline")
    parser.add_argument("-c", "--core", required=True, help="core name (builds/linux/cores/<name>.so) or a path to a .so")
    parser.add_argument("-i", "--input", required=True, help="the game file the frontend gives to the core")
    parser.add_argument("-t", "--time", type=int, default=30, help="seconds measured after the warm-up (default 30)")
    parser.add_argument("-w", "--warmup", type=int, default=10, help="seconds ignored at the start (default 10)")
    parser.add_argument("-o", "--output", help="write the result as JSON (a baseline for later runs)")
    parser.add_argument("-b", "--baseline", help="JSON of an earlier run to compare with")
    parser.add_argument("-r", "--reference", type=float, help="frame rate of the original emulator on the same game and machine, from its own counter")
    parser.add_argument("-f", "--frontend", default=os.path.join(ROOT, "builds", "linux", "frontend"), help="the frontend binary")
    parser.add_argument("extra", nargs="*", help="options for the frontend after --, like --vsync=off --fps=off")
    options = parser.parse_args(argv[1:])
    try:
        result = measure(options.core, options.input, options.time, options.warmup, options.frontend, options.extra)
        base = json.load(open(options.baseline)) if options.baseline else None
        print("core %s, game %s, %d s measured" % (result["core"], result["content"], result["seconds"]))
        print("%-14s %10s %10s %10s" % ("", "now", "baseline" if base else "", "change" if base else ""))
        print(row("draws/s", result["draws"], base and base["draws"], False))
        print(row("core runs/s", result["runs"], base and base["runs"], False))
        print(row("run ms", result["run_ms"], base and base["run_ms"], True))
        print(row("run max ms", result["run_max_ms"], base and base["run_max_ms"], True))
        print(row("get_frame ms", result["get_frame_ms"], base and base["get_frame_ms"], True))
        print(row("draw ms", result["draw_ms"], base and base["draw_ms"], True))
        if options.reference:
            percent = result["runs"] / options.reference * 100.0
            print("original emulator %.1f fps, the core runs at %.1f per second: %.0f%% of the original" % (options.reference, result["runs"], percent))
        if options.output:
            with open(options.output, "w") as out:
                json.dump(result, out, indent=1)
            print("saved " + options.output)
        return 0
    except (ValueError, OSError, subprocess.SubprocessError, json.JSONDecodeError, KeyError) as error:
        sys.stderr.write("error: %s\n" % error)
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
