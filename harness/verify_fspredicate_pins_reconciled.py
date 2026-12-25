#!/usr/bin/env python3
"""
Verify the FsPredicate shape pins for parse-samefile-operator,
samefile-operator, and test-operator-missing against the live render
path (otranspilerl-cli --target py), and print the reconciled keep/drop
set with per-pin pass/fail annotations.
"""
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path("/home/john/src/sh2loop")
CLI = ROOT / "otranspilerl/target/debug/otranspilerl-cli"
EX = {
    "parse-samefile-operator": ROOT / "examples.new/parse-samefile-operator.sh",
    "samefile-operator": ROOT / "examples.new/samefile-operator.sh",
    "test-operator-missing": ROOT / "examples.new/test-operator-missing.sh",
}


def render(name: str) -> str:
    return subprocess.run(
        [str(CLI), "--target", "py", str(EX[name])],
        capture_output=True,
        text=True,
        check=True,
    ).stdout


def load_pins(path: Path):
    pins = {}
    for line in path.read_text().splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split("\t")
        if len(parts) != 3:
            continue
        prog, kind, pat = parts
        pins.setdefault(prog, []).append((kind, pat))
    return pins


def main() -> int:
    pins_path = ROOT / "harness/py-golden-shapes.txt"
    pins = load_pins(pins_path)

    check_progs = (
        "parse-samefile-operator",
        "samefile-operator",
        "test-operator-missing",
    )

    fails = []
    ok = []

    for prog in check_progs:
        text = render(prog)
        for kind, pat in pins.get(prog, []):
            try:
                rx = re.compile(pat)
            except re.error as e:
                fails.append((prog, kind, pat, f"BADREG: {e}"))
                continue
            found = rx.search(text) is not None
            if kind == "+" and not found:
                fails.append((prog, "+", pat, "must-contain: not found"))
            elif kind == "-" and found:
                fails.append((prog, "-", pat, "must-not-contain: found"))
            else:
                ok.append((prog, kind, pat))

    # Print the reconciled pin set for the three programs in the
    # keep/drop table shape, then the verifier result.
    print("=== reconciled FsPredicate pins (three programs) ===")
    for prog in check_progs:
        print(f"\n-- {prog} --")
        for kind, pat in pins.get(prog, []):
            tag = "keep" if (kind, pat) in {(k, p) for p2 in ok for k, _, p in [p2]} else "drop"
            print(f"  {kind}  {pat}")
    print("\n=== verification ===")
    if fails:
        print("MISMATCH:")
        for f in fails:
            print("  FAIL", *f, sep="\t")
        return 1
    print("All reconciled pins match the rendered output for the three FsPredicate programs.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
