"""Measure local OCR latency and unified memory, one process per installed model."""

import argparse
import json
import math
from pathlib import Path
import platform
from statistics import median
import subprocess
import sys

ROOT = Path(__file__).resolve().parent
MIB = 1024 * 1024
COUNTERS = ("footprint", "footprintPeak", "mlxActive", "mlxCache", "mlxPeak")


def samples(app, slug, names, timeout):
    paths = [str(ROOT / "images" / f"{name}.png") for name in names]
    proc = subprocess.run([app, "--model", slug, "--profile", *paths],
                          text=True, stdout=subprocess.PIPE, check=True, timeout=timeout)
    rows = [json.loads(line) for line in proc.stdout.splitlines()]
    phases = ["cold", *(["warm"] * (len(paths) - 1)), "released"]
    if len(rows) != len(phases):
        raise ValueError("Incomplete profile from CLI")
    for i, (row, phase) in enumerate(zip(rows, phases)):
        if not isinstance(row, dict) or row.get("model") != slug or row.get("phase") != phase:
            raise ValueError(f"Unexpected profile record #{i + 1}")
        if row.get("error"):
            raise ValueError(f"Sample #{i + 1} failed: {row['error']}")
        memory = row.get("memory")
        if not isinstance(memory, dict):
            raise ValueError("Missing memory data")
        for key in COUNTERS:
            if type(memory.get(key)) is not int or memory[key] < 0:
                raise ValueError(f"Missing or invalid {key} in sample #{i + 1}")
        if phase != "released":
            if type(row.get("milliseconds")) is not int or row["milliseconds"] < 0:
                raise ValueError(f"Invalid latency in sample #{i + 1}")
            row["fixture"] = names[i]
    return rows


def summarize(slug, rows):
    warm = sorted(row["milliseconds"] for row in rows[1:-1])
    p95 = warm[math.ceil(0.95 * len(warm)) - 1]
    last = rows[-2]["memory"]
    change = last["footprint"] - rows[1]["memory"]["footprint"]
    released = rows[-1]["memory"]
    print(f"{slug:12} {rows[0]['milliseconds']:6} {median(warm):7.1f} {p95:6} "
          f"{last['footprint']/MIB:6.0f} {last['footprintPeak']/MIB:6.0f} {change/MIB:+6.1f} "
          f"{last['mlxActive']/MIB:6.0f} {last['mlxCache']/MIB:6.0f} {last['mlxPeak']/MIB:6.0f} "
          f"{released['footprint']/MIB:7.0f} {released['mlxActive']/MIB:7.0f}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path, help="Path to the LatexOCR executable")
    parser.add_argument("--model", action="append", help="Model slug, repeatable. Defaults to all installed models")
    parser.add_argument("--case", choices=json.loads((ROOT / "cases.json").read_text()),
                        action="append", help="Fixture to cycle through, repeatable. Defaults to integral")
    parser.add_argument("--runs", type=int, default=6, help="Total reads per model, including the cold read")
    parser.add_argument("--timeout", type=int, default=300, help="Seconds per model")
    parser.add_argument("--save", type=Path, help="Save raw byte counters and timings as JSON")
    args = parser.parse_args()
    if args.runs < 2 or args.timeout < 1:
        parser.error("Use at least two reads and a positive timeout")
    app = str(args.app.resolve())
    try:
        inventory = subprocess.check_output([app, "--list-models"], timeout=30, text=True)
    except (OSError, subprocess.SubprocessError) as exc:
        parser.error(f"Could not list models: {exc}")
    installed = [line.split("\t", 1)[0] for line in inventory.splitlines() if line.endswith("\tinstalled")]
    models = list(dict.fromkeys(args.model or installed))
    if not models or set(models) - set(installed):
        parser.error("Select installed models only. Check LatexOCR --list-models.")
    cases = args.case or ["integral"]
    names = [cases[i % len(cases)] for i in range(args.runs)]
    report = {"macOS": platform.mac_ver()[0], "arch": platform.machine(), "models": {}}
    print("Latency in ms. Process footprint and MLX in MiB overlap on Apple silicon.")
    print("Model          Cold  Warm50 Warm95   Foot   Peak  Delta Active  Cache MLXmax RelFoot  RelMLX")
    for slug in models:
        try:
            rows = samples(app, slug, names, args.timeout)
            summarize(slug, rows)
            report["models"][slug] = rows
        except subprocess.TimeoutExpired:
            print(f"{slug} timed out after {args.timeout} seconds", file=sys.stderr)
        except subprocess.CalledProcessError as exc:
            print(f"{slug} exited with code {exc.returncode}", file=sys.stderr)
        except (OSError, ValueError) as exc:
            print(f"{slug} could not be profiled: {exc}", file=sys.stderr)
    if args.save:
        args.save.write_text(json.dumps(report, indent=2) + "\n")
    if len(report["models"]) != len(models):
        sys.exit(1)


if __name__ == "__main__":
    main()
