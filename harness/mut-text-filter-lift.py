#!/usr/bin/env python3
"""Mutant sweep for proofs/verus/text_filter_lift.rs.

Every mutant must make Verus RED, and the failing obligation must be named
(no `E0xxx` Rust errors). Usage: python3 harness/mut-text-filter-lift.py
"""
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "sh2perl", "proofs", "verus", "text_filter_lift.rs")
VERUS = os.environ.get("VERUS_BIN", os.path.expanduser("~/verus-0.2026.10.18.7d82994/verus"))

MUTANTS = [
    # ── the stage shape ───────────────────────────────────────────────────
    ("stage-drops-one-call", "stage_ok",
     "st.one_call && st.all_literal", "st.all_literal"),
    ("stage-drops-literal-word", "stage_ok",
     "st.one_call && st.all_literal", "st.one_call"),
    # ── echo's flag scan ──────────────────────────────────────────────────
    ("echo-prefix-any-word", "echo_prefix",
     "} else if is_echo_flag(args[0]) {", "} else if true {"),
    ("prefix-has-ignores-flag", "prefix_has",
     "} else if args[0] == seq![dash(), flag] {\n        true",
     "} else if false {\n        true"),
    ("prefix-has-past-a-word", "prefix_has",
     "} else if !is_echo_flag(args[0]) {\n        false",
     "} else if false {\n        false"),
    # ── escapes ───────────────────────────────────────────────────────────
    ("escapes-accept-unknown", "escapes_ok",
     "} else if w[1] == 110 || w[1] == 116 || w[1] == 114 || w[1] == backslash() {\n        escapes_ok(w.skip(2))",
     "} else if true {\n        escapes_ok(w.skip(2))"),
    ("escapes-lone-backslash", "escapes_ok",
     "} else if w.len() < 2 {\n        false", "} else if w.len() < 2 {\n        true"),
    ("echo-ok-ignores-e", "echo_ok",
     "(!prefix_has(args, 101) || words_escapes_ok(args.skip(p)))", "true"),
    # ── printf ────────────────────────────────────────────────────────────
    ("printf-allows-percent", "producer",
     "!any_byte(st.args[0], percent())", "true"),
    ("printf-allows-operands", "producer",
     "st.args.len() == 1 && !any_byte", "st.args.len() >= 1 && !any_byte"),
    ("printf-skips-escapes", "producer",
     "&& escapes_ok(st.args[0]) {", "&& true {"),
    # ── seq ───────────────────────────────────────────────────────────────
    ("seq-allows-reverse", "producer",
     "&& value(st.args[1], 0) >= value(st.args[0], 0)", "&& true"),
    ("positive-int-allows-zero", "positive_int",
     "w.len() > 0 && all_digits(w) && value(w, 0) > 0",
     "w.len() > 0 && all_digits(w)"),
    # ── cat ───────────────────────────────────────────────────────────────
    ("cat-allows-semicolon", "producer",
     "&& !any_byte(st.args[0], semi())", "&& true"),
    ("cat-allows-dash-path", "producer",
     "&& st.args[0][0] != dash()", "&& true"),
    ("cat-allows-empty-path", "producer",
     "st.args[0].len() > 0", "st.args[0].len() >= 0"),
    # ── cut ───────────────────────────────────────────────────────────────
    ("cut-multibyte-delimiter", "cut_scan",
     "d.len() == 1 && !any_byte(d, semi())", "d.len() > 0 && !any_byte(d, semi())"),
    ("cut-semicolon-delimiter", "cut_scan",
     "&& !any_byte(d, semi()) && fields_positive(f)", "&& fields_positive(f)"),
    ("cut-skips-field-list", "cut_scan",
     "&& fields_positive(f)", "&& true"),
    ("fields-allow-zero", "fields_scan",
     "seen_nonzero || w[i] != zero()", "true"),
    ("fields-allow-empty", "fields_scan",
     "seen_nonzero && i + 1 < w.len() && fields_scan(w, i + 1, false)",
     "fields_scan(w, i + 1, false)"),
    # ── counts and flags ──────────────────────────────────────────────────
    ("count-ignores-dash", "count_arg",
     "args.len() == 1 && args[0].len() > 1 && args[0][0] == dash()",
     "args.len() == 1 && args[0].len() > 0"),
    ("wc-any-single-flag", "filter",
     "if one_arg(st, seq![dash(), 108]) {", "if st.args.len() == 1 {"),
    ("uniq-accepts-a-flag", "filter",
     "if st.args.len() == 0 { Option::Some(Op::Uniq) }",
     "if st.args.len() <= 1 { Option::Some(Op::Uniq) }"),
    # ── the walk ──────────────────────────────────────────────────────────
    ("filters-drop-an-op", "filters_of",
     "Option::Some(seq![o] + rest)", "Option::Some(rest)"),
    ("filters-accept-any-stage", "filters_of",
     "            (Option::Some(o), Option::Some(rest)) => Option::Some(seq![o] + rest),\n            _ => Option::None,",
     "            (Option::Some(o), Option::Some(rest)) => Option::Some(seq![o] + rest),\n            (_, _) => Option::Some(seq![]),"),
    ("one-stage-accepted", "finish",
     "if stages.len() < 2 {", "if stages.len() < 1 {"),
    ("finish-drops-the-cat-op", "finish",
     "ops: seq![Op::Cat(p)] + os,", "ops: os,"),
]

SIG = re.compile(r"^(?:pub )?(?:open )?(?:spec|proof) fn (\w+)\(")


def def_spans(lines):
    spans = []
    for i, line in enumerate(lines):
        m = SIG.match(line)
        if m:
            spans.append((i, m.group(1)))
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
                        or "does not hold" in out
                        or "assert_by_compute_only failed" in out
                        or "expression simplifies to false" in out)
        rust_error = "error[E0" in out
        if res.returncode != 0 and resolved and verification and not rust_error:
            red += 1
            print(f"RED  {name:34s} -> {', '.join(sorted(resolved)[:3])}", flush=True)
        else:
            bad.append(f"{name}: rc={res.returncode} resolved={sorted(resolved)[:3]} "
                       f"verif={verification} E0xxx={rust_error}")
            print(f"BAD  {name}", flush=True)
    print(f"\nMUTANTS red={red}/{len(MUTANTS)}")
    for b in bad:
        print("  BAD:", b)
    return 0 if red == len(MUTANTS) else 1


if __name__ == "__main__":
    sys.exit(main())
