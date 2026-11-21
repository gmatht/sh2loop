#!/usr/bin/env python3
"""Mutant sweep for proofs/verus/grep_pcre.rs.

Each mutant is an independent edit to one load-bearing rule of the model,
applied inside its named definition. A mutant is RED when Verus rejects the
file with a verification failure (not a Rust error, no E0xxx) and the failure
resolves to a named obligation/definition of the model.

Usage: python3 harness/mut-grep-pcre.py
"""
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "sh2perl", "proofs", "verus", "grep_pcre.rs")
VERUS = os.environ.get("VERUS_BIN", os.path.expanduser("~/verus-0.2026.10.18.7d82994/verus"))

MUTANTS = [
    # ── the argv rewrite ───────────────────────────────────────────────────
    ("mode-not-extended", "new_flags",
     "ch(e_c()) + pass_flags(av.flags)",
     "ch(p_c()) + pass_flags(av.flags)"),
    ("mode-word-keeps-p", "new_flags",
     "ch(dash_c()) + (ch(e_c()) + pass_flags(av.flags))",
     "ch(dash_c()) + (ch(e_c()) + (ch(p_c()) + pass_flags(av.flags)))"),
    ("pass-through-flag-dropped", "new_flags",
     "ch(dash_c()) + (ch(e_c()) + pass_flags(av.flags))",
     "ch(dash_c()) + (ch(e_c()) + seq![])"),
    ("pass-through-set-drops-i", "passthrough",
     "|| c == 120 || c == 105",
     "|| c == 120"),
    ("pass-through-set-drops-x", "passthrough",
     "|| c == 120 || c == 105",
     "|| c == 105"),
    ("pass-through-set-admits-p", "passthrough",
     "        || c == 115 || c == 119 || c == 120 || c == 105",
     "        || c == 115 || c == 119 || c == 120 || c == 105 || c == 80"),
    ("separator-dropped", "rebuild",
     "(if av.dd { seq![sep()] } else { seq![] })",
     "seq![]"),
    ("separator-invented", "rebuild",
     "(if av.dd { seq![sep()] } else { seq![] })",
     "seq![sep()]"),
    ("operands-dropped", "rebuild",
     "        + av.ops",
     ""),
    ("pattern-slot-lost", "rebuild",
     "        + seq![av.pat]",
     "        + seq![]"),
    ("pattern-slot-off-by-one", "pat_slot",
     "if av.dd { 2 } else { 1 }",
     "if av.dd { 1 } else { 1 }"),
    ("option-detection-ignores-separator", "parsed_as_option",
     "av.pat.len() > 0 && av.pat[0] == dash_c() && !av.dd",
     "av.pat.len() > 0 && av.pat[0] == dash_c()"),
    # ── the token table ────────────────────────────────────────────────────
    ("fold-drops-first-token", "tr",
     "if toks.len() == 0 { seq![] } else { tr1(toks[0]) + tr(toks.skip(1)) }",
     "if toks.len() == 0 { seq![] } else { tr(toks.skip(1)) }"),
    ("digit-kept-as-pc-escape", "tr1",
     "Tok::Digit => seq![91, 48, 45, 57, 93],",
     "Tok::Digit => seq![92, 100],"),
    ("word-table-is-alpha", "tr1",
     "Tok::Word => seq![91, 91, 58, 97, 108, 110, 117, 109, 93, 95, 93],",
     "Tok::Word => seq![91, 91, 58, 97, 108, 112, 104, 97, 58, 93, 93],"),
    ("possessive-marker-kept", "tr1",
     "Tok::Quant(q, _) => ch(q),",
     "Tok::Quant(q, _) => ch(q) + ch(qmark()),"),
    ("group-prefix-kept", "tr1",
     "Tok::GroupOpen => ch(lparen()),",
     "Tok::GroupOpen => seq![40, 63, 58],"),
    ("group-close-dropped", "tr1",
     "Tok::GroupClose => ch(rparen()),",
     "Tok::GroupClose => seq![],"),
    ("literal-dropped", "tr1",
     "Tok::Lit(c) => ch(c),",
     "Tok::Lit(c) => seq![],"),
    ("escaped-literal-loses-backslash", "tr1",
     "Tok::EscLit(c) => seq![92, c],",
     "Tok::EscLit(c) => ch(c),"),
    ("copied-class-dropped", "tr1",
     "Tok::Cls(cls) => cls,",
     "Tok::Cls(cls) => seq![],"),
    ("interval-text-dropped", "tr1",
     "Tok::Interval(text, _) => text,",
     "Tok::Interval(text, _) => seq![],"),
    # ── the refusal set ────────────────────────────────────────────────────
    ("lazy-accepted", "is_bad",
     "        Tok::Lazy => true,",
     "        Tok::Lazy => false,"),
    ("refused-escape-accepted", "is_bad",
     "        Tok::RefusedEscape => true,",
     "        Tok::RefusedEscape => false,"),
    # ── the lookbehind absorption ──────────────────────────────────────────
    ("lookbehind-prefix-dropped", "absorb",
     "    prefix + tr(body)",
     "    tr(body)"),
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
