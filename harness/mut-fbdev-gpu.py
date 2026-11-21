#!/usr/bin/env python3
"""Mutant sweep for proofs/verus/fbdev_gpu.rs.

Each mutant is an independent edit to one load-bearing rule of the model,
applied inside its named definition. A mutant is RED when Verus rejects the
file with a verification failure (not a Rust error, no E0xxx) and the failure
resolves to a named obligation/definition of the model.

Usage: python3 harness/mut-fbdev-gpu.py
"""
import os
import re
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "sh2perl", "proofs", "verus", "fbdev_gpu.rs")
VERUS = os.environ.get("VERUS_BIN", os.path.expanduser("~/verus-0.2026.10.18.7d82994/verus"))

MUTANTS = [
    ("line-drops-its-terminator", "wire",
     "    o.payload.push(nl())",
     "    o.payload"),
    ("line-doubles-its-terminator", "wire",
     "    o.payload.push(nl())",
     "    o.payload.push(nl()).push(nl())"),
    ("top-level-path-loses-its-slash", "path_of",
     "        o.device + seq![slash()] + o.verb\n",
     "        o.device + o.verb\n"),
    ("slotted-path-collapses-to-the-verb", "path_of",
     "        o.device + seq![slash()] + o.slot + seq![slash()] + o.verb",
     "        o.device + seq![slash()] + o.verb"),
    ("lift-adds-a-second-terminator", "lift",
     "        Stmt::Write(o) => Stmt::Lifted(o),",
     "        Stmt::Write(o) => Stmt::Lifted(Op { device: o.device, slot: o.slot, verb: o.verb, payload: o.payload.push(nl()) }),"),
    ("lift-forgets-the-verb", "lift",
     "        Stmt::Write(o) => Stmt::Lifted(o),",
     "        Stmt::Write(o) => Stmt::Lifted(Op { device: o.device, slot: o.slot, verb: seq![], payload: o.payload }),"),
    ("lift-forgets-the-slot", "lift",
     "        Stmt::Write(o) => Stmt::Lifted(o),",
     "        Stmt::Write(o) => Stmt::Lifted(Op { device: o.device, slot: seq![], verb: o.verb, payload: o.payload }),"),
    ("stream-reverses", "go",
     "        obs(xs[0]) + go(xs.skip(1))",
     "        go(xs.skip(1)) + obs(xs[0])"),
    ("stream-drops-the-first-statement", "go",
     "        obs(xs[0]) + go(xs.skip(1))",
     "        go(xs.skip(1))"),
    ("printf-is-read-as-an-echo", "wire_printf",
     "    o.payload",
     "    o.payload.push(nl())"),
    ("an-echo-option-is-read-as-a-payload", "wire_echo_option",
     "    seq![]",
     "    o.payload.push(nl())"),
    ("naive-slot-join-is-the-real-one", "path_naive",
     "    o.device + seq![slash()] + o.slot + seq![slash()] + o.verb",
     "    path_of(o)"),
]

SIG = re.compile(r"^(?:pub )?(?:open )?spec fn (\w+)\(|^proof fn (\w+)\(")


def def_spans(lines):
    spans = []
    for i, line in enumerate(lines):
        m = SIG.match(line)
        if m:
            spans.append((i, m.group(1) or m.group(2)))
    return spans


def enclosing(spans, line_no):
    best = None
    for start, name in spans:
        if start <= line_no - 1:
            best = name
        else:
            break
    return best


def mutate(original, fn_name, old, new):
    lines = original.splitlines(keepends=True)
    spans = def_spans(lines)
    starts = [s for s, n in spans if n == fn_name]
    if not starts:
        return None, f"no definition named {fn_name}"
    begin = starts[-1]
    end = len(lines)
    for s, n in spans:
        if s > begin:
            end = s
            break
    region = "".join(lines[begin:end])
    if region.count(old) != 1:
        return None, f"anchor in {fn_name}: {region.count(old)} hits"
    lines[begin:end] = [region.replace(old, new, 1)]
    return "".join(lines), None


def verus(path):
    return subprocess.run(
        [VERUS, "--triggers-mode", "silent", "--rlimit", "60", path],
        capture_output=True, text=True, timeout=900,
        env={**os.environ,
             "RUSTUP_HOME": os.path.expanduser("~/.rustup"),
             "CARGO_HOME": os.path.expanduser("~/.cargo")},
    )


def main():
    original = open(SRC).read()
    shutil.copy(SRC, "/tmp/fbg_model_backup.rs")
    red, bad = 0, []
    for name, fn_name, old, new in MUTANTS:
        mutated, err = mutate(original, fn_name, old, new)
        if mutated is None:
            bad.append(f"{name}: {err}")
            continue
        open(SRC, "w").write(mutated)
        try:
            res = verus(SRC)
        finally:
            open(SRC, "w").write(original)
        out = res.stdout + res.stderr
        spans = def_spans(mutated.splitlines())
        resolved = set()
        for m in re.finditer(r"--> [^:]+:(\d+):", out):
            n = enclosing(spans, int(m.group(1)))
            if n:
                resolved.add(n)
        verification = ("postcondition not satisfied" in out
                        or "assertion failed" in out
                        or "precondition not satisfied" in out
                        or "evaluates to false" in out
                        or "does not hold" in out)
        rust_error = "error[E0" in out
        if res.returncode != 0 and resolved and verification and not rust_error:
            red += 1
            print(f"RED  {name:42s} -> {', '.join(sorted(resolved)[:3])}")
        else:
            bad.append(f"{name}: rc={res.returncode} resolved={sorted(resolved)[:3]} "
                       f"verif={verification} E0xxx={rust_error}")
    print(f"\nMUTANTS red={red}/{len(MUTANTS)}")
    for b in bad:
        print("  BAD:", b)
    return 0 if red == len(MUTANTS) else 1


sys.exit(main())
