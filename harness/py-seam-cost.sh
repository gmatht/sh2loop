#!/bin/bash
# harness/py-seam-cost.sh — what is left of the W7 seams, priced.
#
# The mission's remaining classes were listed in prose ("; sequences in captures
# (5 sites), heredoc-in-capture with an expanding body (3), ..."), never priced
# against each other, so the only selection rule in force was "it retires a
# seam". Item 4 measured that the preamble is already 51.6% of every emitted
# line; item 5 built a gate that refuses a cut spending more than 5 lines per
# seam retired. This script classifies every remaining `__sh_bash(` CALL SITE in
# the rendered corpus (the `def __sh_bash` and its internal call are preamble,
# not seams), prices the rendering each class would need, and runs every class
# through `harness/py-cut-weigh.sh` — the same gate, not a copy of its rules.
#
#   ./harness/py-seam-cost.sh                 classify, price, gate every class
#   ./harness/py-seam-cost.sh --json          machine-readable
#   ./harness/py-seam-cost.sh --quiet         one line per class
#   ./harness/py-seam-cost.sh --renders DIR   reuse a rendered corpus
#   ./harness/py-seam-cost.sh --check        compare the classifier table
#                                             against harness/py-seam-cost-golden.txt
#   ./harness/py-seam-cost.sh --selftest    negative controls per class
#   ./harness/py-seam-cost.sh --golden F   compare against F instead
#                                             (env PY_SEAM_COST_GOLDEN also sets it)
#
# The site counts are measured. The helper line counts are ESTIMATES, written
# down in the CLASS table below so they can be argued with: a class is priced as
# (helper lines - 2 preamble lines the retired def saves) x the programs that
# would emit it, because a helper is emitted per program, which is exactly what
# makes the preamble so expensive.
#
# A call is bucketed by ITS OWN shell text — the string argument of the
# `__sh_bash(` call, unescaped — not by scanning the emitted Python line, which
# also holds the surrounding `sys.stdout.write(…)`/f-string/`__sh_fork_capture`
# text. Markers are read in ONE precedence order (below), so a `( … ; … )` group
# is a group and not a sequence. Two classes are helper-INTERNAL calls whose
# text is assembled at run time; only those read the emitted line, because they
# have no single literal to read.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLI="${OTRANSPILERL_BIN:-$ROOT/otranspilerl/target/debug/otranspilerl-cli}"
EX="$ROOT/sh2perl/examples"
json=0; quiet=0; renders=""; check=0; selftest=0
golden="${PY_SEAM_COST_GOLDEN:-$ROOT/harness/py-seam-cost-golden.txt}"

while [ $# -gt 0 ]; do
  case "$1" in
    --json) json=1 ;;
    --quiet) quiet=1 ;;
    --renders) shift; renders="${1:-}" ;;
    --renders=*) renders="${1#--renders=}" ;;
    --check) check=1 ;;
    --selftest) selftest=1 ;;
    --golden) shift; golden="${1:-}" ;;
    --golden=*) golden="${1#*=}" ;;
    -h|--help) sed -n '2,45p' "$0"; exit 0 ;;
    *) echo "py-seam-cost: unknown argument $1" >&2; exit 2 ;;
  esac
  shift
done

if [ "$check" = 1 ] || [ "$selftest" = 1 ]; then json=1; fi
if [ "$check" = 1 ] || [ "$selftest" = 1 ]; then
  [ -f "$golden" ] || { echo "py-seam-cost: no golden at $golden" >&2; exit 2; }
fi

work=$(mktemp -d) || exit 2
trap 'rm -rf "$work"' EXIT

if [ -z "$renders" ]; then
  renders="$work/py"; mkdir -p "$renders"
  for f in "$EX"/*.sh; do
    [ -f "$f" ] || continue
    name=$(basename "$f" .sh)
    "$CLI" --target py "$f" > "$renders/$name.py" 2>/dev/null || rm -f "$renders/$name.py"
  done
fi
[ -d "$renders" ] || { echo "py-seam-cost: no renders at $renders" >&2; exit 2; }

"$ROOT/harness/py-idiom-census.sh" --json > "$work/census.json" 2>/dev/null || exit 2
[ -s "$work/census.json" ] || { echo "py-seam-cost: census failed" >&2; exit 2; }

budget="${SH2_CUT_LINES_PER_SEAM:-5}"
pyout="$work/py-seam-cost.out"
if [ "$check" = 1 ] || [ "$selftest" = 1 ]; then
  python3 - "$renders" "$work/census.json" "$ROOT/harness/py-cut-weigh.sh" "$json" "$quiet" "$work" "$budget" > "$pyout" <<'COSTPY'

import collections, glob, json, os, subprocess, sys

renders, census_path, weigh, as_json, quiet, work, budget = sys.argv[1:8]
as_json = as_json == "1"
quiet = quiet == "1"

# ── the price table ───────────────────────────────────────────────────────
# class -> (helper, ESTIMATED helper lines, what the class needs, priced)
#
# helper:  the Python helper a native rendering needs ("" = none: an existing
#          helper or plain renderer work already covers it)
# lines:   helper lines, paid once per program that uses the class
# priced:  False when the real cost is a FEATURE (a PIPESTATUS capture) that no
#          helper-line estimate can express — reported "unpriced", never PASS
PREAMBLE_LINES_SAVED = 2
CLASS = {
    "capture-sequence":  ("__sh_seq_capture",      12, "; sequence inside one capture — needs a sequencing helper", True),
    "subshell-group":    ("__sh_subshell_capture", 14, "( … ) group — needs a subshell helper", True),
    "subshell-pipeline": ("__sh_subshell_capture", 14, "( … ) | cmd — subshell plus pipe plumbing", True),
    "pipeline":          ("__sh_pipe_capture",      8, "capture of a pipeline with a redirect", True),
    "heredoc-expanding": ("__sh_heredoc_expand",    9, "heredoc whose body expands — needs expansion into text", True),
    "heredoc-literal":   ("",                       0, "heredoc with a quoted delimiter — __sh_here already fits", True),
    "arith-printf":      ("__sh_arith",            30, "printf %s \"$(( … ))\" over dynamic text — an arith evaluator", True),
    "simple-redirect":   ("",                       0, "simple run with 2> — __sh_cap already fits (M6c)", True),
    "builtin-redirect":  ("",                       0, "bash builtin head (wait, unset -n) — renderer builtin arm", True),
    "expansion-text":    ("",                       0, "echo $(echo ~) — tilde expansion inside a nested substitution", True),
    "pipestatus":        ("",                       0, "printf '%s' \"${PIPESTATUS[@]}\" — needs pipe-status capture", False),
    "other":             ("",                       0, "not catalogued — add it to CLASS before pricing it", False),
}
# a builtin head + a fd-2 redirect is a builtin job, not a program run
BUILTIN_HEADS = ("wait", "unset", "readarray", "mapfile", "declare", "typeset",
                 "local", "export")

# ── classification ────────────────────────────────────────────────────────
def is_preamble(line):
    """The `def __sh_bash` itself and its one internal call are preamble."""
    s = line.strip()
    return s.startswith("def __sh_bash(") or s.startswith("r = __sh_bash(text, pos, env")

def shell_text(line):
    """The call's shell text: its string argument, UNESCAPED.

    The argument may be a literal (`__sh_bash("echo hi", …)`) or a call nested
    in an emitted string (`__sh_fork_capture("… __sh_bash(\"( cmd ) | cat\")")`),
    whose quote arrives escaped — hence one leading backslash is dropped before
    the quote is read. Returns "" when the argument is not one literal: the
    arith/PIPESTATUS helpers assemble theirs by concatenation.
    """
    tail = line.split("__sh_bash(", 1)[1].lstrip("\\")
    quote = tail[:1]
    if quote not in ("'", '"'):
        return ""
    out = []
    i = 1
    while i < len(tail):
        c = tail[i]
        if c == "\\" and i + 1 < len(tail):
            out.append(tail[i + 1])
            i += 2
            continue
        if c == quote:
            return "".join(out)
        out.append(c)
        i += 1
    return ""

def head_word(text):
    """The command word that starts the shell text, quotes stripped."""
    w = text.lstrip()
    if w[:1] in ("'", '"'):
        return w[1:].split(w[:1], 1)[0]
    return w.split(None, 1)[0] if w else ""

def classify(line):
    """Bucket one `__sh_bash(` call by the capability its shell text needs.

    The FIRST marker that matches decides, in this order: a subshell group that
    holds a `;` is a group, a sequence that ends in a pipeline is a sequence.
    """
    # the two helper-INTERNAL calls: their text is built at run time, so the
    # marker can only be read from the emitted line
    if "PIPESTATUS" in line:
        return "pipestatus"
    if "$(( " in line:
        return "arith-printf"
    text = shell_text(line)
    if "<<" in text:
        # a quoted delimiter makes the body literal text; an unquoted one expands
        after = text.split("<<", 1)[1].lstrip("-").lstrip()
        return "heredoc-literal" if after[:1] in ("'", '"') else "heredoc-expanding"
    if text.lstrip().startswith("("):
        return "subshell-pipeline" if "|" in text else "subshell-group"
    if "|" in text:
        return "pipeline"
    if ";" in text:
        return "capture-sequence"
    if " 2>" in text:
        return "builtin-redirect" if head_word(text) in BUILTIN_HEADS else "simple-redirect"
    if "$(" in text:
        return "expansion-text"
    return "other"

sites = collections.defaultdict(list)      # class -> [(program, lineno)]
for f in sorted(glob.glob(os.path.join(renders, "*.py"))):
    prog = os.path.basename(f)[:-3]
    with open(f, encoding="utf-8", errors="replace") as fh:
        for lineno, line in enumerate(fh.read().split("\n"), 1):
            if "__sh_bash(" in line and not is_preamble(line):
                sites[classify(line)].append((prog, lineno))

unknown = set(sites) - set(CLASS)
if unknown:
    sys.exit("py-seam-cost: unclassified seam class(es): %s" % ", ".join(sorted(unknown)))

census = json.load(open(census_path))

def counters():
    """The counters the gate weighs, from the fresh census."""
    return {
        "bashSeams": census.get("bashSeams", 0),
        "bashReentry": census.get("bashReentry", 0),
        "bashText": census.get("bashText", 0),
        "lines": census.get("lines", 0),
        "bytes": census.get("bytes", 0),
        "preambleCost": {"helperLines": census.get("preambleCost", {}).get("helperLines", 0)},
        "helperDefs": census.get("helperDefs", 0),
        "idiomDebt": census.get("idiomDebt", 0),
        "todo": census.get("todo", 0),
    }

def weigh_cut(freed_sites, programs_freed, delta_lines, helper_lines=0):
    """Project the cut onto the counters and ask the item-5 gate."""
    before, after = counters(), counters()
    after["bashSeams"] = before["bashSeams"] - freed_sites
    after["bashReentry"] = before["bashReentry"] - freed_sites
    after["lines"] = before["lines"] + delta_lines
    after["preambleCost"]["helperLines"] = (
        before["preambleCost"]["helperLines"] + helper_lines * programs_freed)
    after["helperDefs"] = before["helperDefs"] + (programs_freed if helper_lines else 0)
    b = os.path.join(work, "b.json")
    a = os.path.join(work, "a.json")
    json.dump(before, open(b, "w"))
    json.dump(after, open(a, "w"))
    out = subprocess.run([weigh, "--since", b, "--after", a, "--json"],
                         capture_output=True, text=True)
    try:
        verdict = json.loads(out.stdout)
    except Exception:
        return {"verdict": "ERROR", "fails": [], "warns": [], "lines": delta_lines}
    verdict["lines"] = delta_lines
    return verdict

rows = []
all_sites = sum(len(v) for v in sites.values())
all_programs = len({p for v in sites.values() for p, _ in v})
totals = collections.Counter()
passing = collections.Counter()
for cls, (helper, helper_lines, note, priced) in CLASS.items():
    v = sites.get(cls)
    if not v:
        continue
    programs = {p for p, _ in v}
    if priced:
        delta = (helper_lines - PREAMBLE_LINES_SAVED) * len(programs)
        verdict = weigh_cut(len(v), len(programs), delta, helper_lines)
        gate = verdict.get("verdict", "ERROR")
        why = "; ".join(f["rule"] for f in verdict.get("fails", []))
    else:
        gate, why = "UNPRICED", "feature, not a helper"
        verdict = {"lines": 0}
    lines = verdict.get("lines", 0)
    rows.append({
        "class": cls, "sites": len(v), "programs": len(programs),
        "helper": helper, "helperLines": helper_lines,
        "lines": lines, "gate": gate, "rule": why, "note": note,
        "where": ["%s:%d" % w for w in v[:4]],
    })
    totals["sites"] += len(v)
    totals["lines"] += lines
    totals["programs"] += len(programs)
    if priced and gate == "PASS":
        passing["sites"] += len(v)
        passing["lines"] += lines
        passing["programs"] += len(programs)

# the whole remaining surface, and the subset the gate would accept
whole = weigh_cut(all_sites, totals["programs"], totals["lines"]) if all_sites else {}
subset = weigh_cut(passing["sites"], passing["programs"], passing["lines"]) if passing["sites"] else {}
whole_gate = whole.get("verdict", "-")
subset_gate = subset.get("verdict", "-")

if as_json:
    json.dump({
        "callSites": all_sites,
        "programs": all_programs,
        "classes": rows,
        "all": {"sites": all_sites, "lines": totals["lines"], "gate": whole_gate},
        "passingSubset": {"sites": passing["sites"], "lines": passing["lines"], "gate": subset_gate},
    }, sys.stdout, indent=1)
    print()
    sys.exit(0)

if quiet:
    for r in rows:
        print("%-20s %2d sites %2d progs  %+4d lines  %-6s %s" % (
            r["class"], r["sites"], r["programs"], r["lines"], r["gate"], ("(" + r["rule"] + ")") if r["rule"] else ""))
    print("all remaining: %d sites, %+d lines -> %s" % (all_sites, totals["lines"], whole_gate))
    print("gate-passing subset: %d sites, %+d lines -> %s" % (passing["sites"], passing["lines"], subset_gate))
    sys.exit(0)

print("py-seam-cost: %d real __sh_bash() call sites in %d programs" % (all_sites, all_programs))
print("  (the `def __sh_bash` and its internal call are preamble, not seams)")
print()
print("%-20s %5s %5s  %-22s %7s %9s  %s" % (
    "class", "sites", "progs", "helper (est lines)", "lines", "per seam", "gate"))
for r in rows:
    per = ("%.2f" % (r["lines"] / r["sites"])) if r["sites"] else "-"
    helper = r["helper"] or "(none)"
    if r["helperLines"]:
        helper = "%s (%d)" % (helper, r["helperLines"])
    gate = r["gate"] + ((" " + r["rule"]) if r["rule"] else "")
    print("%-20s %5d %5d  %-22s %+7d %9s  %s" % (
        r["class"], r["sites"], r["programs"], helper, r["lines"], per, gate))
print()
print("all remaining:  %d seams -> %+d lines (%s)" % (all_sites, totals["lines"], whole_gate))
print("gate-passing:   %d seams -> %+d lines (%s)" % (passing["sites"], passing["lines"], subset_gate))
print()
print("what each class needs:")
for r in rows:
    print("  %-20s %s" % (r["class"], r["note"]))
    print("  %-20s %s" % ("", ", ".join(r["where"])))
print()
print("py-seam-cost: priced against the item-5 budget (%s lines per seam retired);"
      " helper line counts are estimates, site counts are measured" % budget)
sys.exit(0)
COSTPY
else
  python3 - "$renders" "$work/census.json" "$ROOT/harness/py-cut-weigh.sh" "$json" "$quiet" "$work" "$budget" <<'COSTPY'

import collections, glob, json, os, subprocess, sys

renders, census_path, weigh, as_json, quiet, work, budget = sys.argv[1:8]
as_json = as_json == "1"
quiet = quiet == "1"

# ── the price table ───────────────────────────────────────────────────────
# class -> (helper, ESTIMATED helper lines, what the class needs, priced)
#
# helper:  the Python helper a native rendering needs ("" = none: an existing
#          helper or plain renderer work already covers it)
# lines:   helper lines, paid once per program that uses the class
# priced:  False when the real cost is a FEATURE (a PIPESTATUS capture) that no
#          helper-line estimate can express — reported "unpriced", never PASS
PREAMBLE_LINES_SAVED = 2
CLASS = {
    "capture-sequence":  ("__sh_seq_capture",      12, "; sequence inside one capture — needs a sequencing helper", True),
    "subshell-group":    ("__sh_subshell_capture", 14, "( … ) group — needs a subshell helper", True),
    "subshell-pipeline": ("__sh_subshell_capture", 14, "( … ) | cmd — subshell plus pipe plumbing", True),
    "pipeline":          ("__sh_pipe_capture",      8, "capture of a pipeline with a redirect", True),
    "heredoc-expanding": ("__sh_heredoc_expand",    9, "heredoc whose body expands — needs expansion into text", True),
    "heredoc-literal":   ("",                       0, "heredoc with a quoted delimiter — __sh_here already fits", True),
    "arith-printf":      ("__sh_arith",            30, "printf %s \"$(( … ))\" over dynamic text — an arith evaluator", True),
    "simple-redirect":   ("",                       0, "simple run with 2> — __sh_cap already fits (M6c)", True),
    "builtin-redirect":  ("",                       0, "bash builtin head (wait, unset -n) — renderer builtin arm", True),
    "expansion-text":    ("",                       0, "echo $(echo ~) — tilde expansion inside a nested substitution", True),
    "pipestatus":        ("",                       0, "printf '%s' \"${PIPESTATUS[@]}\" — needs pipe-status capture", False),
    "other":             ("",                       0, "not catalogued — add it to CLASS before pricing it", False),
}
# a builtin head + a fd-2 redirect is a builtin job, not a program run
BUILTIN_HEADS = ("wait", "unset", "readarray", "mapfile", "declare", "typeset",
                 "local", "export")

# ── classification ────────────────────────────────────────────────────────
def is_preamble(line):
    """The `def __sh_bash` itself and its one internal call are preamble."""
    s = line.strip()
    return s.startswith("def __sh_bash(") or s.startswith("r = __sh_bash(text, pos, env")

def shell_text(line):
    """The call's shell text: its string argument, UNESCAPED.

    The argument may be a literal (`__sh_bash("echo hi", …)`) or a call nested
    in an emitted string (`__sh_fork_capture("… __sh_bash(\"( cmd ) | cat\")")`),
    whose quote arrives escaped — hence one leading backslash is dropped before
    the quote is read. Returns "" when the argument is not one literal: the
    arith/PIPESTATUS helpers assemble theirs by concatenation.
    """
    tail = line.split("__sh_bash(", 1)[1].lstrip("\\")
    quote = tail[:1]
    if quote not in ("'", '"'):
        return ""
    out = []
    i = 1
    while i < len(tail):
        c = tail[i]
        if c == "\\" and i + 1 < len(tail):
            out.append(tail[i + 1])
            i += 2
            continue
        if c == quote:
            return "".join(out)
        out.append(c)
        i += 1
    return ""

def head_word(text):
    """The command word that starts the shell text, quotes stripped."""
    w = text.lstrip()
    if w[:1] in ("'", '"'):
        return w[1:].split(w[:1], 1)[0]
    return w.split(None, 1)[0] if w else ""

def classify(line):
    """Bucket one `__sh_bash(` call by the capability its shell text needs.

    The FIRST marker that matches decides, in this order: a subshell group that
    holds a `;` is a group, a sequence that ends in a pipeline is a sequence.
    """
    # the two helper-INTERNAL calls: their text is built at run time, so the
    # marker can only be read from the emitted line
    if "PIPESTATUS" in line:
        return "pipestatus"
    if "$(( " in line:
        return "arith-printf"
    text = shell_text(line)
    if "<<" in text:
        # a quoted delimiter makes the body literal text; an unquoted one expands
        after = text.split("<<", 1)[1].lstrip("-").lstrip()
        return "heredoc-literal" if after[:1] in ("'", '"') else "heredoc-expanding"
    if text.lstrip().startswith("("):
        return "subshell-pipeline" if "|" in text else "subshell-group"
    if "|" in text:
        return "pipeline"
    if ";" in text:
        return "capture-sequence"
    if " 2>" in text:
        return "builtin-redirect" if head_word(text) in BUILTIN_HEADS else "simple-redirect"
    if "$(" in text:
        return "expansion-text"
    return "other"

sites = collections.defaultdict(list)      # class -> [(program, lineno)]
for f in sorted(glob.glob(os.path.join(renders, "*.py"))):
    prog = os.path.basename(f)[:-3]
    with open(f, encoding="utf-8", errors="replace") as fh:
        for lineno, line in enumerate(fh.read().split("\n"), 1):
            if "__sh_bash(" in line and not is_preamble(line):
                sites[classify(line)].append((prog, lineno))

unknown = set(sites) - set(CLASS)
if unknown:
    sys.exit("py-seam-cost: unclassified seam class(es): %s" % ", ".join(sorted(unknown)))

census = json.load(open(census_path))

def counters():
    """The counters the gate weighs, from the fresh census."""
    return {
        "bashSeams": census.get("bashSeams", 0),
        "bashReentry": census.get("bashReentry", 0),
        "bashText": census.get("bashText", 0),
        "lines": census.get("lines", 0),
        "bytes": census.get("bytes", 0),
        "preambleCost": {"helperLines": census.get("preambleCost", {}).get("helperLines", 0)},
        "helperDefs": census.get("helperDefs", 0),
        "idiomDebt": census.get("idiomDebt", 0),
        "todo": census.get("todo", 0),
    }

def weigh_cut(freed_sites, programs_freed, delta_lines, helper_lines=0):
    """Project the cut onto the counters and ask the item-5 gate."""
    before, after = counters(), counters()
    after["bashSeams"] = before["bashSeams"] - freed_sites
    after["bashReentry"] = before["bashReentry"] - freed_sites
    after["lines"] = before["lines"] + delta_lines
    after["preambleCost"]["helperLines"] = (
        before["preambleCost"]["helperLines"] + helper_lines * programs_freed)
    after["helperDefs"] = before["helperDefs"] + (programs_freed if helper_lines else 0)
    b = os.path.join(work, "b.json")
    a = os.path.join(work, "a.json")
    json.dump(before, open(b, "w"))
    json.dump(after, open(a, "w"))
    out = subprocess.run([weigh, "--since", b, "--after", a, "--json"],
                         capture_output=True, text=True)
    try:
        verdict = json.loads(out.stdout)
    except Exception:
        return {"verdict": "ERROR", "fails": [], "warns": [], "lines": delta_lines}
    verdict["lines"] = delta_lines
    return verdict

rows = []
all_sites = sum(len(v) for v in sites.values())
all_programs = len({p for v in sites.values() for p, _ in v})
totals = collections.Counter()
passing = collections.Counter()
for cls, (helper, helper_lines, note, priced) in CLASS.items():
    v = sites.get(cls)
    if not v:
        continue
    programs = {p for p, _ in v}
    if priced:
        delta = (helper_lines - PREAMBLE_LINES_SAVED) * len(programs)
        verdict = weigh_cut(len(v), len(programs), delta, helper_lines)
        gate = verdict.get("verdict", "ERROR")
        why = "; ".join(f["rule"] for f in verdict.get("fails", []))
    else:
        gate, why = "UNPRICED", "feature, not a helper"
        verdict = {"lines": 0}
    lines = verdict.get("lines", 0)
    rows.append({
        "class": cls, "sites": len(v), "programs": len(programs),
        "helper": helper, "helperLines": helper_lines,
        "lines": lines, "gate": gate, "rule": why, "note": note,
        "where": ["%s:%d" % w for w in v[:4]],
    })
    totals["sites"] += len(v)
    totals["lines"] += lines
    totals["programs"] += len(programs)
    if priced and gate == "PASS":
        passing["sites"] += len(v)
        passing["lines"] += lines
        passing["programs"] += len(programs)

# the whole remaining surface, and the subset the gate would accept
whole = weigh_cut(all_sites, totals["programs"], totals["lines"]) if all_sites else {}
subset = weigh_cut(passing["sites"], passing["programs"], passing["lines"]) if passing["sites"] else {}
whole_gate = whole.get("verdict", "-")
subset_gate = subset.get("verdict", "-")

if as_json:
    json.dump({
        "callSites": all_sites,
        "programs": all_programs,
        "classes": rows,
        "all": {"sites": all_sites, "lines": totals["lines"], "gate": whole_gate},
        "passingSubset": {"sites": passing["sites"], "lines": passing["lines"], "gate": subset_gate},
    }, sys.stdout, indent=1)
    print()
    sys.exit(0)

if quiet:
    for r in rows:
        print("%-20s %2d sites %2d progs  %+4d lines  %-6s %s" % (
            r["class"], r["sites"], r["programs"], r["lines"], r["gate"], ("(" + r["rule"] + ")") if r["rule"] else ""))
    print("all remaining: %d sites, %+d lines -> %s" % (all_sites, totals["lines"], whole_gate))
    print("gate-passing subset: %d sites, %+d lines -> %s" % (passing["sites"], passing["lines"], subset_gate))
    sys.exit(0)

print("py-seam-cost: %d real __sh_bash() call sites in %d programs" % (all_sites, all_programs))
print("  (the `def __sh_bash` and its internal call are preamble, not seams)")
print()
print("%-20s %5s %5s  %-22s %7s %9s  %s" % (
    "class", "sites", "progs", "helper (est lines)", "lines", "per seam", "gate"))
for r in rows:
    per = ("%.2f" % (r["lines"] / r["sites"])) if r["sites"] else "-"
    helper = r["helper"] or "(none)"
    if r["helperLines"]:
        helper = "%s (%d)" % (helper, r["helperLines"])
    gate = r["gate"] + ((" " + r["rule"]) if r["rule"] else "")
    print("%-20s %5d %5d  %-22s %+7d %9s  %s" % (
        r["class"], r["sites"], r["programs"], helper, r["lines"], per, gate))
print()
print("all remaining:  %d seams -> %+d lines (%s)" % (all_sites, totals["lines"], whole_gate))
print("gate-passing:   %d seams -> %+d lines (%s)" % (passing["sites"], passing["lines"], subset_gate))
print()
print("what each class needs:")
for r in rows:
    print("  %-20s %s" % (r["class"], r["note"]))
    print("  %-20s %s" % ("", ", ".join(r["where"])))
print()
print("py-seam-cost: priced against the item-5 budget (%s lines per seam retired);"
      " helper line counts are estimates, site counts are measured" % budget)
sys.exit(0)
COSTPY
fi

if [ "$check" = 1 ] || [ "$selftest" = 1 ]; then
  if [ "$check" = 1 ]; then
    python3 - "$golden" "$pyout" <<'CMPPY'
import json, re, sys
golden_path, json_path = sys.argv[1], sys.argv[2]
pins = {}
malformed = None
for ln in open(golden_path, encoding="utf-8").read().split("\n"):
    if not ln.strip() or ln.startswith("#"):
        continue
    m = re.match(r"^(\S+)\t(\d+)\t(\d+)$", ln)
    if not m:
        malformed = ln
        break
    pins[m.group(1)] = (int(m.group(2)), int(m.group(3)))
if malformed is not None:
    print("py-seam-cost: malformed golden line: %r" % malformed)
    sys.exit(2)
data = json.load(open(json_path))
live = {}
for r in data.get("classes", []):
    live[r["class"]] = (r["sites"], r["programs"])
bad = False
for cls in sorted(set(pins) | set(live)):
    if cls not in live:
        print("MISMATCH %s: golden %s vs classifier (missing)" % (cls, pins[cls]))
        bad = True
    elif cls not in pins:
        print("MISMATCH %s: golden (missing) vs classifier %s" % (cls, live[cls]))
        bad = True
    elif pins[cls] != live[cls]:
        print("MISMATCH %s: golden %s vs classifier %s" % (cls, pins[cls], live[cls]))
        bad = True
if bad:
    sys.exit(1)
print("py-seam-cost: golden check passed (%d classes)" % len(pins))
sys.exit(0)
CMPPY
  else
    python3 - "$golden" "$pyout" <<'SELFTESTPY'
import json, re, sys
golden_path, json_path = sys.argv[1], sys.argv[2]

def parse(text):
    pins = {}
    for ln in text.split("\n"):
        if not ln.strip() or ln.startswith("#"):
            continue
        m = re.match(r"^(\S+)\t(\d+)\t(\d+)$", ln)
        if not m:
            return None
        pins[m.group(1)] = (int(m.group(2)), int(m.group(3)))
    return pins

golden_text = open(golden_path, encoding="utf-8").read()
pins = parse(golden_text)
if pins is None:
    print("py-seam-cost: selftest: golden is malformed")
    sys.exit(1)
data = json.load(open(json_path))
live = {}
for r in data.get("classes", []):
    live[r["class"]] = (r["sites"], r["programs"])

def matches(p, l):
    return set(p) == set(l) and all(p[c] == l[c] for c in p)

if not matches(pins, live):
    print("py-seam-cost: selftest: clean golden does not match the classifier")
    sys.exit(1)
n = 0
for cls in pins:
    mut = dict(pins)
    s, pr = mut[cls]
    mut[cls] = (s + 1, pr)
    if matches(mut, live):
        print("py-seam-cost: selftest: mutated control for %s did not fail" % cls)
        sys.exit(1)
    n += 1
if parse("bogus line") is not None:
    print("py-seam-cost: selftest: malformed line accepted")
    sys.exit(1)
print("py-seam-cost: selftest: %d/%d negative controls behaved" % (n, n))
sys.exit(0)
SELFTESTPY
  fi
fi
