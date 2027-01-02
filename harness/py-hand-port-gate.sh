#!/bin/bash
# harness/py-hand-port-gate.sh — compare rendered Python with the hand ports.
#
# For each hand-ported example in sh2perl/ideom/python/, render the shell source
# with otranspilerl-cli --target py, run the rendered program and the hand port
# in private scratch directories, and compare stdout and exit status. Then check
# harness/py-hand-port-shapes.txt for the idiomatic shapes the hand ports use.
#
# Usage:
#   harness/py-hand-port-gate.sh --report   print gaps, exit 0
#   harness/py-hand-port-gate.sh --check    exit 1 on any gap or mismatch
#
# Env: OTRANSPILERL_BIN=... (override the CLI path)
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
exec python3 - "$ROOT" "$@" <<'PY'
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile

root = pathlib.Path(sys.argv[1])
args = sys.argv[2:]
mode = "report"
for arg in args:
    if arg in ("--report", "--check"):
        mode = arg[2:]
    else:
        print(f"py-hand-port-gate: unknown argument {arg}", file=sys.stderr)
        print("usage: harness/py-hand-port-gate.sh [--report|--check]", file=sys.stderr)
        raise SystemExit(2)

cli = pathlib.Path(os.environ.get("OTRANSPILERL_BIN", str(root / "otranspilerl/target/debug/otranspilerl-cli")))
examples_dir = root / "sh2perl/examples"
ports_dir = root / "sh2perl/ideom/python"
shapes_path = root / "harness/py-hand-port-shapes.txt"

if not cli.is_file() or not os.access(cli, os.X_OK):
    print(f"py-hand-port-gate: CLI missing or not executable: {cli}", file=sys.stderr)
    raise SystemExit(2)
if not examples_dir.is_dir() or not ports_dir.is_dir():
    print("py-hand-port-gate: examples or hand-ports directory missing", file=sys.stderr)
    raise SystemExit(2)
if not shapes_path.is_file():
    print(f"py-hand-port-gate: missing shape pin file: {shapes_path}", file=sys.stderr)
    raise SystemExit(2)

names = []
for path in sorted(ports_dir.glob("*.py")):
    name = path.stem
    if (examples_dir / f"{name}.sh").is_file():
        names.append(name)

if not names:
    print("py-hand-port-gate: no hand-ported examples found", file=sys.stderr)
    raise SystemExit(2)

# Parse shape pins: <name> TAB <+|-> TAB <regex>. Lines starting with # are
# comments; malformed lines are a setup error (exit 2).
pins = []
for lineno, line in enumerate(shapes_path.read_text(encoding="utf-8").splitlines(), 1):
    if not line.strip() or line.lstrip().startswith("#"):
        continue
    parts = line.split("\t", 2)
    if len(parts) != 3 or parts[1] not in ("+", "-"):
        print(f"py-hand-port-gate: malformed shape pin {shapes_path}:{lineno}: {line}", file=sys.stderr)
        raise SystemExit(2)
    name, sign, pattern = parts
    if name not in names:
        print(f"py-hand-port-gate: shape pin {shapes_path}:{lineno} names unknown example {name}", file=sys.stderr)
        raise SystemExit(2)
    try:
        regex = re.compile(pattern, re.M)
    except re.error as exc:
        print(f"py-hand-port-gate: bad regex {shapes_path}:{lineno}: {exc}", file=sys.stderr)
        raise SystemExit(2)
    pins.append((name, sign, pattern, regex))

pins_by_name = {name: [] for name in names}
for pin in pins:
    pins_by_name[pin[0]].append(pin)

gaps = []
rendered_count = 0
run_ok = 0
shape_ok = 0
shape_total = 0

def run_program(path, scratch):
    try:
        proc = subprocess.run(
            ["python3", str(path)],
            cwd=str(scratch),
            input=b"",
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=15,
        )
        return proc.returncode, proc.stdout, proc.stderr
    except subprocess.TimeoutExpired:
        return None, b"", b"timeout after 15s"

for name in names:
    source = examples_dir / f"{name}.sh"
    port = ports_dir / f"{name}.py"
    render = subprocess.run(
        [str(cli), "--target", "py", str(source)],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        timeout=30,
    )
    py_text = render.stdout.decode("utf-8", errors="replace")
    if render.returncode != 0 or not py_text.strip():
        detail = render.stderr.decode("utf-8", errors="replace").strip()
        gaps.append((name, f"render failed (rc={render.returncode}): {detail}"))
        continue
    rendered_count += 1

    # Run both sides in separate private scratch dirs so neither sees the other's
    # files and both start from the same empty working directory.
    with tempfile.TemporaryDirectory(prefix=f"hand-port-{name}-") as tmp:
        tmp_path = pathlib.Path(tmp)
        rendered_path = tmp_path / "rendered.py"
        rendered_path.write_text(py_text, encoding="utf-8")
        scratch_render = tmp_path / "render_cwd"
        scratch_port = tmp_path / "port_cwd"
        scratch_render.mkdir()
        scratch_port.mkdir()
        r_rc, r_out, r_err = run_program(rendered_path, scratch_render)
        p_rc, p_out, p_err = run_program(port, scratch_port)

    if r_rc is None:
        gaps.append((name, f"rendered run failed: {r_err.decode(errors='replace').strip()}"))
    elif p_rc is None:
        gaps.append((name, f"hand port run failed: {p_err.decode(errors='replace').strip()}"))
    elif r_rc != p_rc or r_out != p_out:
        detail = f"output mismatch: rendered rc={r_rc}, hand-port rc={p_rc}"
        if r_out != p_out:
            r_text = r_out.decode("utf-8", errors="replace")
            p_text = p_out.decode("utf-8", errors="replace")
            detail += f"; rendered stdout={r_text!r}, hand-port stdout={p_text!r}"
        gaps.append((name, detail))
    else:
        run_ok += 1

    for _, sign, pattern, regex in pins_by_name[name]:
        shape_total += 1
        present = regex.search(py_text) is not None
        if sign == "+" and not present:
            gaps.append((name, f"shape missing (+ /{pattern}/)"))
        elif sign == "-" and present:
            gaps.append((name, f"shape present (- /{pattern}/)"))
        else:
            shape_ok += 1

print(f"py-hand-port-gate: {len(names)} examples, rendered={rendered_count}/{len(names)}, "
      f"run-compare={run_ok}/{len(names)}, shapes={shape_ok}/{shape_total}")
if gaps:
    for name, detail in gaps:
        print(f"GAP {name}: {detail}")

if mode == "check" and gaps:
    raise SystemExit(1)
PY
