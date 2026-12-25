#!/usr/bin/env python3
"""
Verify the reconciled pin file against the actual rendered output of the
three FsPredicate programs, using the real otranspilerl-cli --target py path.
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
    proc = subprocess.run(
        [str(CLI), "--target", "py", str(EX[name])],
        capture_output=True,
        text=True,
        check=True,
    )
    return proc.stdout


def load_pins(path: Path) -> dict[str, list[tuple[str, str]]]:
    pins: dict[str, list[tuple[str, str]]] = {}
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
    pins_path = ROOT / "harness/py-golden-shapes-reconciled-final3.txt"
    pins = load_pins(pins_path)

    check_progs = ["parse-samefile-operator", "samefile-operator", "test-operator-missing"]
    ok = True
    for prog in check_progs:
        text = render(prog)
        prog_pins = pins.get(prog, [])
        for kind, pat in prog_pins:
            try:
                found = re.search(pat, text) is not None
            except re.error as e:
                print(f"BADREG  {prog}\t{kind}\t{pat}\n         ({e})")
                ok = False
                continue
            if kind == "+" and not found:
                print(f"FAIL  {prog}\t+\t{pat}\n       (must-contain: pattern not found)")
                ok = False
            elif kind == "-" and found:
                print(f"FAIL  {prog}\t-\t{pat}\n       (must-not-contain: pattern found)")
                ok = False

    if not ok:
        print("\nOne or more pins do not match the rendered output.")
        return 1
    print("All reconciled pins match the rendered output for the three FsPredicate programs.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
