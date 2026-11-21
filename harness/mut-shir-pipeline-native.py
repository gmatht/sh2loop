#!/usr/bin/env python3
"""Mutant sweep for proofs/verus/shir_pipeline_native.rs.

Each mutant is an independent edit to one load-bearing rule of the model,
applied inside its named definition. A mutant is RED when Verus rejects the
file with a verification failure (not a Rust error, no E0xxx) and the failure
resolves to a named obligation/definition of the model.

Usage: python3 harness/mut-shir-pipeline-native.py
"""
import os
import re
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "sh2perl", "proofs", "verus", "shir_pipeline_native.rs")
VERUS = os.environ.get("VERUS_BIN", os.path.expanduser("~/verus-0.2026.10.18.7d82994/verus"))

MUTANTS = [
    ("native-table-drops-grep", "native",
     "c == 23 || c == 24 || c == 25 || c == 26",
     "c == 23 || c == 24 || c == 26"),
    ("native-table-admits-everything", "native",
     "        || c == 30\n}",
     "        || c == 30 || c == NON_NATIVE()\n}"),
    ("any-stage-shape-is-native", "stage_ok",
     "    s.single_stmt && native(s.cmd)",
     "    native(s.cmd)"),
    ("empty-pipeline-accepted", "accepted",
     "    sts.len() > 0 && forall|i: int| 0 <= i < sts.len() ==> stage_ok(sts[i])",
     "    forall|i: int| 0 <= i < sts.len() ==> stage_ok(sts[i])"),
    ("last-stage-unchecked", "accepted",
     "forall|i: int| 0 <= i < sts.len() ==> stage_ok(sts[i])",
     "forall|i: int| 0 <= i < sts.len() - 1 ==> stage_ok(sts[i])"),
    ("lower-drops-the-first-stage", "lower",
     "St::Pipe(sts) => if accepted(sts) { St::PipeStmt(sts) } else { St::Pipe(sts) },",
     "St::Pipe(sts) => if accepted(sts) { St::PipeStmt(sts.skip(1)) } else { St::Pipe(sts) },"),
    ("lower-reverses-the-stages", "lower",
     "St::Pipe(sts) => if accepted(sts) { St::PipeStmt(sts) } else { St::Pipe(sts) },",
     "St::Pipe(sts) => if accepted(sts) { St::PipeStmt(reverse(sts)) } else { St::Pipe(sts) },"),
    ("lower-keeps-the-call-form", "lower",
     "St::Pipe(sts) => if accepted(sts) { St::PipeStmt(sts) } else { St::Pipe(sts) },",
     "St::Pipe(sts) => St::Pipe(sts),"),
    ("lower-rewrites-other-statements", "lower",
     "        St::Other => St::Other,",
     "        St::Other => St::PipeStmt(seq![]),"),
    ("statement-form-keeps-a-runner", "shell_outs",
     "        St::PipeStmt(_) => 0,",
     "        St::PipeStmt(_) => 1,"),
    ("call-form-costs-nothing", "shell_outs",
     "        St::Pipe(_) => 1,",
     "        St::Pipe(_) => 0,"),
    ("lowered-statement-loses-its-stages", "stages_of",
     "        St::PipeStmt(sts) => sts,",
     "        St::PipeStmt(_) => seq![],"),
    ("drop-first-is-identity", "drop_first",
     "    if sts.len() == 0 { sts } else { sts.skip(1) }",
     "    sts"),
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
            print(f"RED  {name:40s} -> {', '.join(sorted(resolved)[:3])}")
        else:
            bad.append(f"{name}: rc={res.returncode} resolved={sorted(resolved)[:3]} "
                       f"verif={verification} E0xxx={rust_error}")
    print(f"\nMUTANTS red={red}/{len(MUTANTS)}")
    for b in bad:
        print("  BAD:", b)
    return 0 if red == len(MUTANTS) else 1


if __name__ == "__main__":
    sys.exit(main())
