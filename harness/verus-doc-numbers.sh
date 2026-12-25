#!/usr/bin/env bash
# verus-doc-numbers.sh — the numbers pasted into VERUS.md must equal the tools.
#
# A proof campaign's inventory is a trust surface: if the document says 129
# files while the audit sees 133, a reader cannot tell whether the gap is in the
# proof or in the prose. This check regenerates the audit and the ledger and
# compares every number the document prints in its audited block, its prose
# sentence and its ledger line.
#
#   harness/verus-doc-numbers.sh            # check; exit 1 on any drift
#   harness/verus-doc-numbers.sh --update   # rewrite the numbers from the tools
#
# The block is DELIBERATELY hand-kept: --update is a visible edit, and the gate
# fails until someone makes it.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DOC="${VERUS_DOC:-$ROOT/VERUS.md}"
mode=check
case "${1:-}" in
  --update) mode=update ;;
  ""|--check) mode=check ;;
  *) echo "usage: ${0##*/} [--check|--update]" >&2; exit 2 ;;
esac

audit=$(perl "$ROOT/harness/verus-audit.pl" 2>&1) || {
  echo "verus-doc-numbers: the audit itself failed:" >&2
  printf '%s\n' "$audit" | head -10 >&2
  exit 1
}
ledger_out=$(bash "$ROOT/harness/pin-mutation-ledger.sh" 2>&1) || {
  echo "verus-doc-numbers: the ledger failed" >&2
  exit 1
}
ledger=$(printf '%s\n' "$ledger_out" | head -1)

AUDIT_TEXT="$audit" LEDGER_LINE="$ledger" DOC="$DOC" MODE="$mode" python3 - <<'PY'
import os
import re
import sys

doc_path = os.environ["DOC"]
mode = os.environ["MODE"]
audit = os.environ["AUDIT_TEXT"].splitlines()
ledger_line = os.environ["LEDGER_LINE"]
doc = open(doc_path, encoding="utf-8").read()
lines = doc.splitlines()

def fail(msg):
    print(f"verus-doc-numbers: {msg}", file=sys.stderr)
    sys.exit(1)

# ---- live audit facts -----------------------------------------------------
m = re.match(r"verus-audit: (\d+) files \((\d+) transforms \+ (\d+) shIR", audit[0]) if audit else None
if not m:
    fail("cannot read the audit header")
live = {"files": int(m.group(1)), "transforms": int(m.group(2)), "shir": int(m.group(3))}
for ln in audit:
    mm = re.match(r"  (modelled|isabelle|non-transform|non-law|gap)\s+(\d+)", ln)
    if mm:
        live[mm.group(1)] = int(mm.group(2))
    mm = re.match(r"  \[transforms\] modelled (\d+), gap (\d+), isabelle (\d+), non-transform (\d+), non-law (\d+)", ln)
    if mm:
        live["t_modelled"], live["t_gap"], live["t_isabelle"], live["t_nontransform"], live["t_nonlaw"] = map(int, mm.groups())
    mm = re.match(r"  \[shir\] modelled (\d+), gap (\d+), isabelle (\d+), non-transform (\d+), non-law (\d+)", ln)
    if mm:
        live["s_modelled"], live["s_gap"], live["s_isabelle"], live["s_nontransform"], live["s_nonlaw"] = map(int, mm.groups())
    mm = re.match(r"  (unexplained|unclassified)\s+(\d+)", ln)
    if mm:
        live[mm.group(1)] = int(mm.group(2))

# ---- live ledger facts ----------------------------------------------------
lm = re.search(r"(\d+) MAPPED pin\(s\), (\d+) covered by a mutation row, (\d+) without one \(cap (\d+)\)", ledger_line)
if not lm:
    fail(f"cannot read the ledger line: {ledger_line}")
live["ledger"] = tuple(map(int, lm.groups()))

# ---- the pasted audit block ----------------------------------------------
start = None
for i, ln in enumerate(lines):
    if ln.strip() == "$ perl harness/verus-audit.pl":
        start = i
        break
if start is None:
    fail("VERUS.md has no pasted audit block ($ perl harness/verus-audit.pl)")
end = None
for j in range(start + 1, len(lines)):
    if lines[j].strip() == "```":
        end = j
        break
if end is None:
    fail("the pasted audit block is not closed with a fence")

block = lines[start + 1:end]
problems = []

def want(ln_no, label, got, exp):
    if got != exp:
        problems.append((ln_no, label, got, exp))

bm = None
for k, ln in enumerate(block):
    mm = re.match(r"verus-audit: (\d+) files \((\d+) transforms \+ (\d+) shIR", ln)
    if mm:
        bm = (start + 2 + k, tuple(map(int, mm.groups())))
if not bm:
    problems.append((start + 2, "audit header", None, live["files"]))
else:
    want(bm[0], "files/transforms/shIR", bm[1], (live["files"], live["transforms"], live["shir"]))

for k, ln in enumerate(block):
    ln_no = start + 2 + k
    mm = re.match(r"  (modelled|isabelle|non-transform|non-law|gap)\s+(\d+)", ln)
    if mm:
        want(ln_no, mm.group(1), int(mm.group(2)), live[mm.group(1)])
    mm = re.match(r"  \[transforms\] modelled (\d+), gap (\d+), isabelle (\d+), non-transform (\d+), non-law (\d+)", ln)
    if mm:
        want(ln_no, "[transforms]", tuple(map(int, mm.groups())),
             (live["t_modelled"], live["t_gap"], live["t_isabelle"], live["t_nontransform"], live["t_nonlaw"]))
    mm = re.match(r"  \[shir\] modelled (\d+), gap (\d+), isabelle (\d+), non-transform (\d+), non-law (\d+)", ln)
    if mm:
        want(ln_no, "[shir]", tuple(map(int, mm.groups())),
             (live["s_modelled"], live["s_gap"], live["s_isabelle"], live["s_nontransform"], live["s_nonlaw"]))
    mm = re.match(r"  (unexplained|unclassified)\s+(\d+)", ln)
    if mm:
        want(ln_no, mm.group(1), int(mm.group(2)), live[mm.group(1)])

# ---- the prose sentence and the ledger line -------------------------------
prose = None
mm = re.search(r"\*\*(\d+) of the (\d+) transforms\*\* and \*\*(\d+) of the (\d+) shIR passes\*\* have a model\s*\((\d+) of (\d+) files\)", doc)
if mm:
    prose = (doc[:mm.start()].count("\n") + 1, tuple(map(int, mm.groups())))
if not prose:
    problems.append((0, "prose sentence", None,
                     (live["t_modelled"], live["transforms"], live["s_modelled"], live["shir"],
                      live["modelled"], live["files"])))
else:
    want(prose[0], "prose counts", prose[1],
         (live["t_modelled"], live["transforms"], live["s_modelled"], live["shir"],
          live["modelled"], live["files"]))

nt = None
for i, ln in enumerate(lines):
    mm = re.search(r"with the (\d+) non-transform files", ln)
    if mm:
        nt = (i + 1, int(mm.group(1)))
        break
if nt:
    want(nt[0], "prose non-transform", nt[1], live["non-transform"])

led = None
for i, ln in enumerate(lines):
    if re.match(r"Ledger: \d+ MAPPED pin", ln):
        led = i + 1
        break
if not led:
    problems.append((0, "ledger line", None, live["ledger"]))
else:
    text = lines[led - 1]
    mm = re.search(r"(\d+) MAPPED pin\(s\), (\d+) covered by a mutation row, (\d+) without one \(cap (\d+)\)", text)
    want(led, "ledger numbers", tuple(map(int, mm.groups())) if mm else None, live["ledger"])

# ---- update mode ----------------------------------------------------------
if mode == "update":
    tail_start = next((k for k, ln in enumerate(audit) if re.match(r"  unexplained", ln)), None)
    if tail_start is None:
        fail("the audit has no 'unexplained' line")
    # keep the header/class lines, the explanatory placeholder, and the tail
    head = audit[:next(k for k, ln in enumerate(audit) if re.match(r"  classified, reasons", ln))] \
        if any(re.match(r"  classified, reasons", ln) for ln in audit) else audit[:9]
    new_block = head + [
        "  classified, reasons audited above (non-modelled classes and renderer-local models):",
        "    … one line per file, each with the source fact the class rests on …",
    ] + audit[tail_start:]
    new_doc = doc
    new_doc = "\n".join(lines[:start + 1]) + "\n" + "\n".join(new_block) + "\n" + "\n".join(lines[end:])
    new_doc = re.sub(r"\*\*(\d+) of the (\d+) transforms\*\* and \*\*(\d+) of the (\d+) shIR passes\*\*( have a model\s*)\((\d+) of (\d+) files\)",
                     lambda m: (f"**{live['t_modelled']} of the {live['transforms']} transforms** and "
                                f"**{live['s_modelled']} of the {live['shir']} shIR passes**" + m.group(5) +
                                f"({live['modelled']} of {live['files']} files)"), new_doc)
    new_doc = re.sub(r"with the \d+ non-transform files",
                     f"with the {live['non-transform']} non-transform files", new_doc)
    new_doc = re.sub(r"Ledger: \d+ MAPPED pin\(s\), \d+ covered by a mutation row, \d+ without one \(cap \d+\)\.",
                     f"Ledger: {live['ledger'][0]} MAPPED pin(s), {live['ledger'][1]} covered by a mutation row, "
                     f"{live['ledger'][2]} without one (cap {live['ledger'][3]}).", new_doc)
    nl = new_doc.splitlines()
    if not any(re.match(r"Ledger: \d+ MAPPED pin", ln) for ln in nl):
        # place it right after the measured-result paragraph of §(b).6
        for i, ln in enumerate(nl):
            if ln.startswith("3. **Measured result.**"):
                j = i
                while j < len(nl) and nl[j].strip():
                    j += 1
                nl.insert(j + 1, f"Ledger: {live['ledger'][0]} MAPPED pin(s), {live['ledger'][1]} covered by a mutation row, "
                                 f"{live['ledger'][2]} without one (cap {live['ledger'][3]}).")
                nl.insert(j + 2, "")
                break
    open(doc_path, "w", encoding="utf-8").write("\n".join(nl) + "\n")
    print(f"verus-doc-numbers: updated — {live['files']} files, "
          f"{live['t_modelled']}/{live['transforms']} transforms, "
          f"{live['s_modelled']}/{live['shir']} shIR, ledger {live['ledger']}")
    sys.exit(0)

if problems:
    for ln_no, label, got, exp in problems:
        where = f"VERUS.md:{ln_no}" if ln_no else "VERUS.md"
        print(f"verus-doc-numbers: {where} {label}: doc says {got}, tools say {exp}", file=sys.stderr)
    print(f"verus-doc-numbers: {len(problems)} stale number(s); run --update after reviewing the change",
          file=sys.stderr)
    sys.exit(1)

checked = 3 + 5 + 2 + 2 + 2 + 1 + 1 + 1  # header, class counts, subject lines, tails, prose, ledger
print(f"verus-doc-numbers: {checked} pasted number(s) match — "
      f"{live['files']} files ({live['transforms']} transforms + {live['shir']} shIR), "
      f"modelled {live['modelled']}, non-transform {live['non-transform']}; "
      f"ledger {live['ledger'][0]} MAPPED / {live['ledger'][1]} covered / "
      f"{live['ledger'][2]} gap (cap {live['ledger'][3]})")
PY
