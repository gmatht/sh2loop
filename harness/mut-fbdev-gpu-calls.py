#!/usr/bin/env python3
"""Mutant sweep for proofs/verus/fbdev_gpu_calls.rs.

Each mutant is an independent edit to one load-bearing rule of the model,
applied inside its named definition. A mutant is RED when Verus rejects the
file with a verification failure (not a Rust error, no E0xxx) and the failure
resolves to a named obligation/definition of the model.

Usage: python3 harness/mut-fbdev-gpu-calls.py
"""
import os
import re
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "sh2perl", "proofs", "verus", "fbdev_gpu_calls.rs")
VERUS = os.environ.get("VERUS_BIN", os.path.expanduser("~/verus-0.2026.10.18.7d82994/verus"))

MUTANTS = [
    ("any-call-payload-is-a-present", "emit",
     "    } else if o.verb == v_call() && o.payload == swap_line() {",
     "    } else if o.verb == v_call() {"),
    ("slotted-ops-are-called", "emit",
     "    } else if o.slot.len() != 0 {",
     "    } else if false {"),
    ("foreign-devices-are-called", "emit",
     "    if !device_ok(o) {",
     "    if false {"),
    ("unmapped-verbs-become-wire-calls", "emit",
     "    } else {\n        Emit::Fallback\n    }\n}\n\n/// The device path the emitted call addresses.",
     "    } else {\n        Emit::Wire(o.payload)\n    }\n}\n\n/// The device path the emitted call addresses."),
    ("blocks-is-not-mapped", "emit",
     "o.verb == v_blocks() || o.verb == v_overlay()",
     "o.verb == v_overlay()"),
    ("present-lands-on-the-wrong-path", "call_path",
     "        Emit::Present => o.device + seq![slash()] + v_call(),",
     "        Emit::Present => o.device + seq![slash()] + v_blocks(),"),
    ("wire-call-drops-its-terminator", "call_bytes",
     "        Emit::Wire(p) => p.push(nl()),",
     "        Emit::Wire(p) => p,"),
    ("present-call-writes-nothing", "call_bytes",
     "        Emit::Present => swap_line().push(nl()),",
     "        Emit::Present => seq![],"),
    ("wire-call-leaves-the-old-status", "status_after",
     "        Emit::Wire(_) => 0,",
     "        Emit::Wire(_) => prev,"),
    ("present-call-leaves-the-old-status", "status_after",
     "        Emit::Present => 0,",
     "        Emit::Present => prev,"),
    ("stream-reverses", "go_calls",
     "        seq![call_bytes(ops[0], emit(ops[0]))] + go_calls(ops.skip(1))",
     "        go_calls(ops.skip(1)) + seq![call_bytes(ops[0], emit(ops[0]))]"),
    ("pre-fix-present-polarity-is-the-status", "pre_fix_present_status",
     "    ret - 1",
     "    ret"),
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
    shutil.copy(SRC, "/tmp/fbgc_model_backup.rs")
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
