#!/usr/bin/env python3
"""Mutant sweep for proofs/verus/fs_lift.rs.

Usage: python3 harness/mut-fs-lift.py
"""
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "sh2perl", "proofs", "verus", "fs_lift.rs")
VERUS = os.environ.get("VERUS_BIN", os.path.expanduser("~/verus-0.2026.10.18.7d82994/verus"))

MUTANTS = [
    # ── the operand classifier ─────────────────────────────────────────────
    ("name-may-start-with-a-digit", "plain_name",
     "s.len() > 0 && is_name_start(s[0]) && all_name_chars(s.skip(1))",
     "s.len() > 0 && (is_name_start(s[0]) || is_digit(s[0])) && all_name_chars(s.skip(1))"),
    ("name-may-be-empty", "plain_name",
     "s.len() > 0 && is_name_start(s[0]) && all_name_chars(s.skip(1))",
     "s.len() >= 0 && is_name_start(s[0]) && all_name_chars(s.skip(1))"),
    ("name-tail-allows-anything", "all_name_chars",
     "is_name_char(w[0]) && all_name_chars(w.skip(1))",
     "all_name_chars(w.skip(1))"),
    ("hazard-drops-star", "is_hazard",
     "c == dollar() || c == backtick() || c == star() || c == question()",
     "c == dollar() || c == backtick() || c == question()"),
    ("hazard-drops-dollar", "is_hazard",
     "c == dollar() || c == backtick() || c == star() || c == question()",
     "c == backtick() || c == star() || c == question()"),
    ("hazard-drops-quote", "is_hazard",
     "        || c == squote() || c == dquote()",
     "        || c == dquote()"),
    ("dq-hazard-drops-dollar", "is_dq_hazard",
     "c == dollar() || c == backtick() || c == backslash() || c == dquote()",
     "c == backtick() || c == backslash() || c == dquote()"),
    ("dq-hazard-drops-backslash", "is_dq_hazard",
     "c == dollar() || c == backtick() || c == backslash() || c == dquote()",
     "c == dollar() || c == backtick() || c == dquote()"),
    ("unquoted-accepts-hazards", "classify",
     "    } else if any_hazard(tok) {\n        Class::No",
     "    } else if false {\n        Class::No"),
    ("double-quoted-accepts-expansion", "classify",
     "        } else if any_dq_hazard(inner) {\n            Class::No",
     "        } else if false {\n            Class::No"),
    ("single-quoted-accepts-a-quote", "classify",
     "            if any_byte(inner, squote()) { Class::No } else { Class::P(inner) }",
     "            Class::P(inner)"),
    ("empty-token-is-a-path", "classify",
     "    if tok.len() == 0 {\n        Class::No",
     "    if tok.len() < 0 {\n        Class::No"),
    # ── the shape ─────────────────────────────────────────────────────────
    ("ot-is-nt", "lift",
     "                toks[1] == w_nt(),",
     "                true,"),
    ("nt-is-ot", "lift",
     "                toks[1] == w_nt(),",
     "                false,"),
    ("operands-swapped", "lift",
     "                operand_of(toks[0]),\n                operand_of(toks[2]),",
     "                operand_of(toks[2]),\n                operand_of(toks[0]),"),
    ("minus-n-takes-two", "lift",
     "    if toks.len() == 2 && toks[0] == w_minus_n()",
     "    if toks.len() >= 2 && toks[0] == w_minus_n()"),
    ("four-token-shape-accepted", "lift",
     "    } else if toks.len() == 3 && is_op(toks[1])",
     "    } else if toks.len() >= 3 && is_op(toks[1])"),
    ("ef-gate-ignored", "lift",
     "        if toks[1] == w_ef() {\n            if gate_ef {",
     "        if toks[1] == w_ef() {\n            if true || gate_ef {"),
    ("nt-gate-ignored", "lift",
     "        } else if gate_nt {",
     "        } else if true || gate_nt {"),
    ("n-gate-ignored", "lift",
     "&& gate_n && is_operand(toks[1])",
     "&& is_operand(toks[1])"),
    # ── the predicate meanings ────────────────────────────────────────────
    ("same-file-drops-existence", "same_file",
     "f.ex_a && f.ex_b && f.dev_a == f.dev_b && f.ino_a == f.ino_b",
     "f.dev_a == f.dev_b && f.ino_a == f.ino_b"),
    ("newer-drops-existence", "newer_than",
     "f.ex_a && (!f.ex_b || f.mt_a > f.mt_b)",
     "(!f.ex_b || f.mt_a > f.mt_b)"),
    ("minus-n-is-non-strict", "modified_since_read",
     "f.ex_a && f.mt_a > f.at_a",
     "f.ex_a && f.mt_a >= f.at_a"),
    ("minus-n-drops-existence", "modified_since_read",
     "f.ex_a && f.mt_a > f.at_a",
     "f.mt_a > f.at_a"),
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
                        or "does not hold" in out
                        or "assert_by_compute_only failed" in out
                        or "expression simplifies to false" in out)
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
