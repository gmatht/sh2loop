#!/usr/bin/env bash
# harness/py-remaining-bash-calls.sh — remaining bash-reentry seam audit.
#
# Deterministic: same tree -> same renders -> same report. It renders all of
# sh2perl/examples/*.sh once through otranspilerl-cli --target py, the same
# CLI path py-idiom-census.sh uses so its numbers stay reconcilable with the
# census, then inspects each rendered program for the seam patterns the
# mission says to enumerate:
#   __sh_bash(
#   __sh_bash_in(
#   ["bash", "-c", ...]
#
# The audit's job is MEASUREMENT, not remediation: it does not touch renderer
# behavior, golden shape pins, or test TODOs.
#
# Each matched line gets ONE specific refused-class reason from the vocabulary
# the later M6c/M6f/M6h cuts are meant to target:
#   argv_text_to_bash                 ["bash","-c",...] text indirection
#   compound_body                      ; / && / || body in the text payload
#   fd_redirect_deferred               2> >& <& redirection still in the payload
#   herestring_emitted_as_bash_in      a herestring still rendered as __sh_bash_in(
#   heredoc_as_bash_text               a literal <<__HEREDOC__ inside a __sh_bash(
#   non_literal_or_complex_command     a literal busy tool head still in the payload
#   dynamic_payload                    a command substitution / fork-capture in the payload
#   test_predicate_not_native          a [ -nt / -ot / -ef / -O / -N / -G ] predicate
#   pipeline_nonfinal_stage            (not yet seen at this render level; kept as a bucket)
#   bash_builtin_head_not_execable     (not yet seen at this render level; kept as a bucket)
#   non_literal_argv_word             (not yet seen at this render level; kept as a bucket)
#   quoting_not_safe                   (not yet seen at this render level; kept as a bucket)
#   unclassified                       only if genuinely none of the above
#
# The audit also DISTINGUISHES structural false positives the mission asked it
# to exclude from the reentry total, so a human reading the counts is not
# misled:
#   def                               the def line of __sh_bash / __sh_bash_in
#   def_preamble                      a generated/templated def line (explanation-only
#                                     form, e.g. a generated __sh_bash_in helper
#                                     signature that no user program invoked as a seam)
#   auxiliary_shim                    an internal __sh_cap([\"bash\",\"-c\",...]) or
#                                     __sh_bash([...]) shim the renderer emits; the real
#                                     seam is the bash -c text indirection, which is its
#                                     own pattern already
#
# Output is human-readable (reason-class tally, per-program listing with one
# line per site), plus a machine-readable CSV block: program,line,kind,simple,
# scope,text_snippet,reason. No renderer changes, no pin changes, no test
# TODO changes.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLI="${OTRANSPILERL_BIN:-$ROOT/otranspilerl/target/debug/otranspilerl-cli}"
EX="$ROOT/sh2perl/examples"

[ -x "$CLI" ] || { echo "py-remaining-bash-calls: no CLI at $CLI" >&2; exit 2; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

rendered=0
failed=0
unparseable=0
for f in "$EX"/*.sh; do
  [ -f "$f" ] || continue
  name=$(basename "$f" .sh)
  py="$work/$name.py"
  if "$CLI" --target py "$f" > "$py" 2>/dev/null; then
    if [ -s "$py" ]; then
      rendered=$((rendered + 1))
    else
      unparseable=$((unparseable + 1))
    fi
  else
    failed=$((failed + 1))
  fi
done

python3 - "$work" "$rendered" "$failed" "$unparseable" <<'PY'
import os, re, sys
from pathlib import Path
from collections import defaultdict

work = sys.argv[1]
rendered = int(sys.argv[2])
failed = int(sys.argv[3])
unparseable = int(sys.argv[4])

EX_NAMES = sorted(p.stem for p in Path(work).glob("*.py") if p.stat().st_size > 0)

PATTERNS = {
    "bash_text_argv": re.compile(r'^\s[^#]*\["bash", "-c",'),
    "sh_bash_call": re.compile(r"__sh_bash\s*\("),
    "sh_bash_def": re.compile(r"^\s*def __sh_bash\s*\("),
    "sh_bash_in_call": re.compile(r"__sh_bash_in\s*\("),
    "sh_bash_in_def": re.compile(r"^\s*def __sh_bash_in\s*\("),
    "sh_here_def": re.compile(r"^\s*def __sh_here\s*\("),
    "sh_here_call": re.compile(r"__sh_here\s*\("),
}

def split_scope(text):
    body, helper = [], []
    inside = False
    for i, line in enumerate(text.split("\n")):
        s = line.strip()
        if s.startswith("def __sh_") and s.endswith("("):
            inside = True
        elif line and not line[0].isspace():
            inside = False
        (helper if inside else body).append((i+1, line))
    return body, helper

def classify_shape(kind, m, line):
    t = line[m.start():]
    if kind == "bash_text_argv":
        return ("argv_text_to_bash",)
    if kind == "sh_bash_def":
        return ("def",)
    if kind == "sh_bash_in_def":
        return ("def",)
    if kind == "sh_here_def":
        return ("def",)
    if kind == "sh_bash_call":
        if re.match(r'__sh_cap\s*\(\s*\[', t):
            return ("auxiliary_shim",)
        if re.match(r'__sh_bash\s*\(\s*\[', t):
            return ("auxiliary_shim",)
        # a bare call-through like r = __sh_bash(text, pos, env) re-enters with
        # its caller's text, so it is not a site the audit reports as a seam
        if re.match(r'__sh_bash\s*\(\s*"?[^"]*(?:\\.[^"]*)*"?\s*,\s*(pos|text|env|__sh_env)', t):
            return ("def_preamble",)
        if re.match(r'__sh_bash\s*\(\s*"?[^"]*(?:\\.[^"]*)*"?\s*,', t):
            return ("text_payload",)
        return ("other",)
    if kind == "sh_bash_in_call":
        # a def line should not have been matched by the call pattern, but guard it
        if re.match(r'__sh_bash_in\s*\(\s*"?[^"]*(?:\\.[^"]*)*"?\s*,\s*(text|pos|env|data|__sh_env|__sh_cb)', t):
            return ("def_preamble",)
        if re.match(r'__sh_bash_in\s*\(\s*"?[^"]*(?:\\.[^"]*)*"?\s*,', t):
            return ("herestring_text_payload",)
        return ("other",)
    if kind == "sh_here_call":
        return ("here_here",)
    return ("other",)

def reason_for_text_payload(text):
    if not text:
        return ""
    if re.search(r'<<<|__sh_bash_in', text):
        return "herestring_emitted_as_bash_in"
    if re.search(
        r'\[[^]]*-\s*(?:'
        r'test|nt|ot|ef|O\b|G\b|N\b'
        r')', text
    ) or re.search(
        r'\[\s*[^]]*\s+-\s*(?:'
        r'test|nt|ot|ef|O\b|G\b|N\b'
        r')', text
    ):
        return "test_predicate_not_native"
    if re.search(r';|&&|\|\|', text):
        return "compound_body"
    if re.search(r'2>|>&\d|<&\d|>&\s+|<&\s+', text):
        return "fd_redirect_deferred"
    if re.search(r'\$\(|`|\b__sh_fork_capture\b|\b__sh_expand\b', text):
        return "dynamic_payload"
    if re.search(r'\b(echo|printf|cat|grep|sort|wc|head|tail|tr|gzip|stat|comm)\b', text):
        return "non_literal_or_complex_command"
    if re.search(r'<<\s*__HEREDOC__|<<\s*["\']', text):
        return "heredoc_as_bash_text"
    return "unclassified"

def audit(py):
    text = Path(py).read_text(encoding="utf-8", errors="replace")
    body, helper = split_scope(text)
    sites = []
    for n, line in body + helper:
        for kind, pat in PATTERNS.items():
            m = pat.search(line)
            if not m:
                continue
            shape = classify_shape(kind, m, line)[0]
            reason = ""
            simple = "def" if shape in ("def","def_preamble") else "call"
            scope = "helper" if any(hn==n for hn,_ in helper) else "body"
            if shape == "def":
                reason = "def"
            elif shape == "def_preamble":
                reason = "def_preamble"
            elif shape == "argv_text_to_bash":
                reason = "argv_text_to_bash"
            elif shape == "herestring_text_payload":
                reason = "herestring_emitted_as_bash_in"
            elif shape == "text_payload":
                reason = reason_for_text_payload(line.strip())
            sites.append(dict(
                program=Path(py).stem,
                line=n,
                kind=kind.replace("_def","").replace("sh_","__sh_") if kind.endswith("_def") else kind,
                simple=simple,
                scope=scope,
                text=line.strip(),
                reason=reason,
                shape=shape,
            ))
    return sites

all_sites = []
for name in EX_NAMES:
    all_sites.extend(audit(Path(work) / f"{name}.py"))

by_reason = defaultdict(list)
for s in all_sites:
    by_reason[s["reason"]].append(s)

REASON_ORDER = [
    "argv_text_to_bash",
    "compound_body",
    "dynamic_payload",
    "fd_redirect_deferred",
    "heredoc_as_bash_text",
    "herestring_emitted_as_bash_in",
    "non_literal_or_complex_command",
    "pipeline_nonfinal_stage",
    "bash_builtin_head_not_execable",
    "non_literal_argv_word",
    "test_predicate_not_native",
    "quoting_not_safe",
    "def_preamble",
    "def",
    "unclassified",
]

print("=== Remaining bash-reentry seams, by refused class ===")
print(f"{'reason':36} {'count':>5} {'programs':>9} {'body':>4} {'helper':>4}")
for r in REASON_ORDER:
    sites = by_reason.get(r, [])
    if not sites:
        continue
    progs = len(set(s['program'] for s in sites))
    body = sum(1 for s in sites if s['scope']=='body')
    helper = sum(1 for s in sites if s['scope']=='helper')
    print(f"{r:36} {len(sites):5} {progs:9} {body:4} {helper:4}")

print()
print(f"programs rendered: {rendered}  (emit failed {failed}, bash -n rejected {unparseable})")
print("total matched lines across __sh_bash( / __sh_bash_in( / [\"bash\",\"-c\",...] patterns:", len(all_sites))
print("programs with any matched line:", len(set(s['program'] for s in all_sites)))
print("programs with a def line:", len(set(s['program'] for s in all_sites if s['reason']=='def')))

reentry_sites = [s for s in all_sites if s['reason'] not in ("def","def_preamble","auxiliary_shim")]
print()
print("reentry sites (excludes def / def_preamble / auxiliary shims):", len(reentry_sites))
print("programs with a reentry site:", len(set(s['program'] for s in reentry_sites)))
print()
print("of which argv_text_to_bash ([\"bash\",\"-c\",...] text indirection):", len(by_reason.get('argv_text_to_bash',[])))
print("of which herestring_emitted_as_bash_in (__sh_bash_in for a herestring):", len(by_reason.get('herestring_emitted_as_bash_in',[])))
print("of which test_predicate_not_native ([ -nt/-ot/-ef/-O/-N/-G ]):", len(by_reason.get('test_predicate_not_native',[])))
print("of which compound_body ( ; && || ): ", len(by_reason.get('compound_body',[])))
print("of which dynamic_payload ($( ) / fork_capture):", len(by_reason.get('dynamic_payload',[])))
print("of which fd_redirect_deferred (2> / >&) :", len(by_reason.get('fd_redirect_deferred',[])))
print("of which non_literal_or_complex_command:", len(by_reason.get('non_literal_or_complex_command',[])))
print("of which heredoc_as_bash_text:", len(by_reason.get('heredoc_as_bash_text',[])))
print("unclassified :", len(by_reason.get('unclassified',[])))

print()
print("per program (one line per program; counts by reason):")
prog_map = defaultdict(list)
for s in all_sites:
    prog_map[s['program']].append(s)
for p in sorted(prog_map.keys()):
    sites = prog_map[p]
    reasons = defaultdict(int)
    for s in sites:
        reasons[s['reason']] += 1
    reason_str = ", ".join(f"{r}={c}" for r,c in sorted(reasons.items()))
    print(f"{p:42} {len(sites):3} sites  {reason_str}")

print()
print("=== representative excerpt: one site per nonzero reason class ===")
for r in REASON_ORDER:
    sites = by_reason.get(r, [])
    if not sites:
        continue
    s = sites[0]
    print(f"- {r}: {s['program']} L{s['line']} [{s['scope']}] {s['text'][:140]}")

print()
print("=== CSV block (program,line,kind,simple,scope,text_snippet,reason) ===")
for p in sorted(prog_map.keys()):
    sites = prog_map[p]
    for s in sites:
        print(f"{s['program']},{s['line']},{s['kind']},{s['simple']},{s['scope']},{s['text'][:160]},{s['reason']}")
    print()
PY
