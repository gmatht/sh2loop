#!/usr/bin/env python3
"""Mutant sweep for proofs/verus/fbdev_gpu_batch.rs.

Each mutant is an independent edit to one load-bearing rule of the model,
applied inside its named definition. A mutant is RED when Verus rejects the
file with a verification failure (not a Rust error, no E0xxx) and the failure
resolves to a named obligation/definition of the model.

Usage: python3 harness/mut-fbdev-batch.py
"""
import os
import re
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "sh2perl", "proofs", "verus", "fbdev_gpu_batch.rs")
VERUS = os.environ.get("VERUS_BIN", os.path.expanduser("~/verus-0.2026.10.18.7d82994/verus"))

MUTANTS = [
    ("join-separator-is-empty", "joined",
     "        ps[0].push(nl()) + joined(ps.skip(1))",
     "        ps[0] + joined(ps.skip(1))"),
    ("join-separator-is-doubled", "joined",
     "        ps[0].push(nl()) + joined(ps.skip(1))",
     "        ps[0].push(nl()).push(nl()) + joined(ps.skip(1))"),
    ("join-skips-an-empty-payload", "joined",
     "        ps[0].push(nl()) + joined(ps.skip(1))",
     "        (if ps[0].len() == 0 { seq![] } else { ps[0].push(nl()) }) + joined(ps.skip(1))"),
    ("join-keeps-only-the-first-payload", "joined",
     "        ps[0].push(nl()) + joined(ps.skip(1))",
     "        ps[0]"),
    ("join-reverses-the-run", "joined",
     "        ps[0].push(nl()) + joined(ps.skip(1))",
     "        joined(ps.skip(1)) + ps[0].push(nl())"),
    ("merged-op-adds-its-own-terminator", "merged",
     "payload: joined(payloads(run))",
     "payload: joined(payloads(run)).push(nl())"),
    ("run-key-ignores-the-verb", "go",
     "verb_of(run[0]) == verb_of(o)",
     "true"),
    ("starts_run-ignores-the-joinable-set", "starts_run",
     "is_dispatch(o) && joinable(verb_of(o))",
     "is_dispatch(o)"),
    ("flush-drops-a-single-op", "flush",
     "    } else if run.len() == 1 {\n        run\n    } else {",
     "    } else if run.len() == 1 {\n        seq![]\n    } else {"),
    ("device-dispatch-has-no-terminator", "wire_of",
     "payload_of(o).push(nl())",
     "payload_of(o)"),
    ("flush-drops-the-pending-run", "go",
     "        out + flush(run)\n    } else {",
     "        out\n    } else {"),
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
    shutil.copy(SRC, "/tmp/fbb_model_backup.rs")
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
            print(f"RED  {name:38s} -> {', '.join(sorted(resolved)[:3])}")
        else:
            bad.append(f"{name}: rc={res.returncode} resolved={sorted(resolved)[:3]} "
                       f"verif={verification} E0xxx={rust_error}")
    print(f"\nMUTANTS red={red}/{len(MUTANTS)}")
    for b in bad:
        print("  BAD:", b)
    return 0 if red == len(MUTANTS) else 1


sys.exit(main())
