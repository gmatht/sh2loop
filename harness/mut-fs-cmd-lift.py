#!/usr/bin/env python3
"""Mutant sweep for proofs/verus/fs_cmd_lift.rs.

Each mutant is an independent edit to one load-bearing rule of the model,
applied inside its named definition. A mutant is RED when Verus rejects the
file with a verification failure (not a Rust error, no E0xxx) and the failure
resolves to a named obligation/definition of the model.

Usage: python3 harness/mut-fs-cmd-lift.py
"""
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "sh2perl", "proofs", "verus", "fs_cmd_lift.rs")
VERUS = os.environ.get("VERUS_BIN", os.path.expanduser("~/verus-0.2026.10.18.7d82994/verus"))

MUTANTS = [
    # ── the plain-word character set ───────────────────────────────────────
    ("plain-allows-star", "is_plain_punct",
     "c == 47 || c == 46 || c == 95 || c == 45 || c == 43",
     "c == 42 || c == 47 || c == 46 || c == 95 || c == 45 || c == 43"),
    ("plain-allows-space", "is_plain_punct",
     "c == 47 || c == 46 || c == 95 || c == 45 || c == 43",
     "c == 32 || c == 47 || c == 46 || c == 95 || c == 45 || c == 43"),
    ("plain-drops-dash", "is_plain_punct",
     "c == 95 || c == 45 || c == 43",
     "c == 95 || c == 43"),
    ("all-plain-skips-the-check", "all_plain",
     "is_plain_char(w[0]) && all_plain(w.skip(1))",
     "all_plain(w.skip(1))"),
    ("plain-word-allows-empty", "plain_word",
     "w.len() > 0 && w != seq![dash()] && all_plain(w)",
     "w.len() >= 0 && w != seq![dash()] && all_plain(w)"),
    ("plain-word-allows-lone-dash", "plain_word",
     "w.len() > 0 && w != seq![dash()] && all_plain(w)",
     "w.len() > 0 && all_plain(w)"),
    # ── the command table ──────────────────────────────────────────────────
    ("cmd-admits-sleep", "cmd_static",
     "cmd == w_rm() || cmd == w_mkdir() || cmd == w_touch()",
     "cmd == w_rm() || cmd == w_mkdir() || cmd == w_touch() || cmd == w_sleep()"),
    ("cmd-admits-mktemp", "cmd_static",
     "cmd == w_rm() || cmd == w_mkdir() || cmd == w_touch()",
     "cmd == w_rm() || cmd == w_mkdir() || cmd == w_touch() || cmd == w_mktemp()"),
    ("cmd-drops-touch", "cmd_static",
     "cmd == w_rm() || cmd == w_mkdir() || cmd == w_touch()",
     "cmd == w_rm() || cmd == w_mkdir()"),
    # ── the flag table ─────────────────────────────────────────────────────
    ("rm-drops-f", "allowed",
     "(c == 102 || c == 114 || c == 82 || c == 100)",
     "(c == 114 || c == 82 || c == 100)"),
    ("rm-admits-i", "allowed",
     "(c == 102 || c == 114 || c == 82 || c == 100)",
     "(c == 102 || c == 114 || c == 82 || c == 100 || c == 105)"),
    ("mkdir-drops-v", "allowed",
     "(cmd == w_mkdir() && (c == 112 || c == 118))",
     "(cmd == w_mkdir() && (c == 112))"),
    ("flag-letters-unchecked", "letters_ok",
     "allowed(cmd, w[i]) && letters_ok(cmd, w, i + 1)",
     "letters_ok(cmd, w, i + 1)"),
    ("long-flag-accepted", "flag_ok",
     "} else if w[1] == dash() {\n            false\n        }",
     "} else if w[1] == dash() {\n            true\n        }"),
    ("separator-refused", "flag_ok",
     "if w == seq![dash(), dash()] {\n        true\n    }",
     "if w == seq![dash(), dash()] {\n        false\n    }"),
    # ── the acceptance predicate ───────────────────────────────────────────
    ("lift-without-a-word", "liftable",
     "cmd_static(cmd) && ws.len() > 0 && words_plain(ws) && flags_ok(cmd, ws)",
     "cmd_static(cmd) && words_plain(ws) && flags_ok(cmd, ws)"),
    ("lift-without-plain", "liftable",
     "cmd_static(cmd) && ws.len() > 0 && words_plain(ws) && flags_ok(cmd, ws)",
     "cmd_static(cmd) && ws.len() > 0 && flags_ok(cmd, ws)"),
    ("lift-without-flags", "liftable",
     "cmd_static(cmd) && ws.len() > 0 && words_plain(ws) && flags_ok(cmd, ws)",
     "cmd_static(cmd) && ws.len() > 0 && words_plain(ws)"),
    # ── the walk ──────────────────────────────────────────────────────────
    ("walk-lifts-refused-shapes", "walk",
     "if liftable(cmd, ws) { Stmt::Node(cmd, ws) } else { Stmt::Exec(cmd, ws) }",
     "Stmt::Node(cmd, ws)"),
    ("walk-reverts-a-node", "walk",
     "Stmt::Node(cmd, ws) => Stmt::Node(cmd, ws),",
     "Stmt::Node(cmd, ws) => Stmt::Exec(cmd, ws),"),
    ("walk-misses-block", "walk",
     "Stmt::Block(a) => Stmt::Block(Box::new(walk(*a))),",
     "Stmt::Block(a) => Stmt::Block(a),"),
    ("walk-misses-while", "walk",
     "Stmt::While(a) => Stmt::While(Box::new(walk(*a))),",
     "Stmt::While(a) => Stmt::While(a),"),
    ("walk-misses-function", "walk",
     "Stmt::Fn(a) => Stmt::Fn(Box::new(walk(*a))),",
     "Stmt::Fn(a) => Stmt::Fn(a),"),
    ("walk-misses-else", "walk",
     "Stmt::If(c, t, e) => Stmt::If(Box::new(walk(*c)), Box::new(walk(*t)), Box::new(walk(*e))),",
     "Stmt::If(c, t, e) => Stmt::If(Box::new(walk(*c)), Box::new(walk(*t)), Box::new(*e)),"),
    ("walk-drops-the-second-statement", "walk",
     "Stmt::Seq(a, b) => Stmt::Seq(Box::new(walk(*a)), Box::new(walk(*b))),",
     "Stmt::Seq(a, b) => Stmt::Seq(Box::new(walk(*a)), Box::new(*b)),"),
    # ── the offered gate ───────────────────────────────────────────────────
    ("gate-ignored", "transform",
     "if offered { walk(st) } else { st }",
     "walk(st)"),
    ("gate-always-off", "transform",
     "if offered { walk(st) } else { st }",
     "st"),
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
