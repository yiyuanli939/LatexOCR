"""Run LatexOCR once for all fixtures and score normalized LaTeX."""

import argparse
import json
import math
from pathlib import Path
import re
from statistics import median
import subprocess
from time import monotonic

ROOT = Path(__file__).resolve().parent
IGNORED = {r"\left", r"\right", r"\,", r"\!", r"\;", r"\:", r"\quad", r"\qquad"}
WRAPPERS = [(r"\[", r"\]"), (r"\(", r"\)"), ("$$", "$$"), ("$", "$")]


def normalized(latex):
    """Compare tokens to distinguish, for example, '\\sin x' and '\\sinx'."""
    latex = latex.strip()
    for left, right in WRAPPERS:
        if latex.startswith(left) and latex.endswith(right):
            latex = latex[len(left):-len(right)]
            break
    tokens = re.findall(r"\\[a-zA-Z]+|\\.|[^\s]", latex)
    result = []
    for token in tokens:
        if token in IGNORED:
            continue
        if token in {r"\dfrac", r"\tfrac"}:
            token = r"\frac"
        result.append(token)
        # Collapse x^{2} to x^2 without changing the scope of x^{12}.
        if (len(result) >= 4 and result[-4] in {"^", "_"}
                and result[-3] == "{" and token == "}"):
            result[-3:] = [result[-2]]
    return result


def recognize(app, cases, model=None):
    paths = {str(ROOT / "images" / f"{name}.png"): name for name in cases}
    options = ["--model", model] if model is not None else []
    started = monotonic()
    proc = subprocess.run([str(app.resolve()), *options, "--recognize", *paths],
                          text=True, stdout=subprocess.PIPE)
    elapsed = monotonic() - started
    records = {}
    for line in proc.stdout.splitlines():
        record = json.loads(line)
        if not isinstance(record, dict):
            raise ValueError(f"Expected a result object: {line}")
        name = paths.get(record.get("path"))
        if not name or name in records:
            raise ValueError(f"Unexpected or repeated image path: {line}")
        if not record.get("error"):
            record.pop("error", None)
            ms = record.get("milliseconds")
            if not isinstance(ms, (int, float)) or not math.isfinite(ms) or ms < 0:
                raise ValueError(f"Invalid duration for {name}: {line}")
            if not isinstance(record.get("latex"), str) or not record["latex"].strip():
                record["error"] = "Empty prediction"
        records[name] = record
    for name in cases.keys() - records.keys():
        records[name] = {"error": "No result from CLI"}
    return records, elapsed, proc.returncode


def report(cases, records, reference):
    warm = records["warmup"]
    if "error" in warm:
        print(f"Warmup failed: {warm['error']}")
    else:
        print(f"Warmup: {warm['milliseconds']:.0f} ms (excluded from scores)")

    hits = other_hits = 0
    times = []
    for name, case in cases.items():
        if name == "warmup":
            continue
        record = records[name]
        label = normalized(case["latex"])
        success = "error" not in record
        match = success and normalized(record["latex"]) == label
        hits += match
        timing = "  error" if not success else f"{record['milliseconds']:7.0f} ms"
        if success:
            times.append(record["milliseconds"])
        info = ""
        other_match = True
        if reference is not None:
            other_match = normalized(reference[name] or "") == label
            other_hits += other_match
            info = f"  comparison: {'match' if other_match else 'diff'}"
        print(f"{name:22} {timing:10}  {'match' if match else 'diff'}{info}")
        if not match or not other_match:
            print("  expected:  ", case["latex"])
            print("  recognized:", record.get("error", record.get("latex")))
            if reference is not None:
                print("  comparison:", reference[name])

    count = len(cases) - 1
    print(f"Normalized exact match: {hits}/{count} ({hits/count:.1%})")
    if reference is not None:
        print(f"Comparison exact match: {other_hits}/{count} ({other_hits/count:.1%})")
    if times:
        p95 = sorted(times)[math.ceil(0.95 * len(times)) - 1]
        print(f"Timed results: {len(times)}, median {median(times):.0f} ms, p95 {p95:.0f} ms")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path, help="Path to the LatexOCR executable")
    parser.add_argument("--model", metavar="SLUG", help="Model from LatexOCR --list-models")
    parser.add_argument("--compare", type=Path, help="Saved predictions by case ID")
    parser.add_argument("--save", type=Path, help="Write predictions by case ID")
    args = parser.parse_args()
    cases = json.loads((ROOT / "cases.json").read_text())
    reference = None
    if args.compare:
        try:
            reference = json.loads(args.compare.read_text())
        except (OSError, ValueError) as exc:
            parser.error(f"Could not read comparison file: {exc}")
        if not isinstance(reference, dict):
            parser.error(f"{args.compare}: expected a JSON object keyed by case ID")
        for name in cases.keys() - {"warmup"}:
            if name not in reference or not isinstance(reference[name], (str, type(None))):
                parser.error(f"{args.compare}: expected LaTeX string or null for {name}")
    try:
        records, elapsed, code = recognize(args.app, cases, args.model)
    except (OSError, ValueError) as exc:
        parser.exit(1, f"Could not run LatexOCR benchmark: {exc}\n")
    print("Model:", args.model or records["warmup"].get("model") or "app default")
    if reference and reference.get("_model"):
        print("Comparison model:", reference["_model"])
    report(cases, records, reference)
    print(f"Total CLI wall time: {elapsed:.2f} s")
    if args.save:
        predictions = {name: None if "error" in record else record["latex"]
                       for name, record in records.items() if name != "warmup"}
        if args.model is not None:
            predictions["_model"] = args.model
        args.save.write_text(json.dumps(predictions, ensure_ascii=False, indent=2) + "\n")
    if code or any("error" in r for r in records.values()):
        parser.exit(1, f"One or more recognitions failed (CLI exit {code}).\n")


if __name__ == "__main__":
    main()
