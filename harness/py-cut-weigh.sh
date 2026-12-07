#!/bin/bash
# harness/py-cut-weigh.sh — does this cut pay for itself?
#
# The census prints twenty counters; every gate passes a cut that retires two
# seams and buys them with a hundred lines of preamble. M6h did exactly that
# (12 seams retired, +75 lines, idiomDebt 1,213 -> 1,228) and nothing objected,
# because "bashSeams went down" was the only number anyone read.
#
# This gate judges a PENDING cut against the last blessed one: it reads the
# pinned counters (by default `harness/py-idiom-pins.txt`, i.e. the last cut
# that was committed) and compares them with a fresh census. Run it BEFORE
# regenerating the pins — that is the moment a trade can still be refused.
#
#   ./harness/py-cut-weigh.sh                 weigh the working tree vs the pins
#   ./harness/py-cut-weigh.sh --json          machine-readable verdict
#   ./harness/py-cut-weigh.sh --since A.json --after B.json
#                                             weigh two recorded censuses (how
#                                             a past cut is audited after the
#                                             fact: M6h fails rule B)
#   ./harness/py-cut-weigh.sh --budget 4      lines allowed per seam retired
#                                             (default 5, SH2_CUT_LINES_PER_SEAM)
#   ./harness/py-cut-weigh.sh --selftest      six synthetic cuts with known
#                                             verdicts (3 pass, 3 fail), because
#                                             a tripwire nobody has seen fire is
#                                             a tripwire nobody can trust
#
# FAIL rules (exit 4) — a cut that cannot justify itself against the pins:
#   A  lines grew and NO seam was retired      (pure growth)
#   B  lines grew by more than `budget` per seam retired
#   C  idiomDebt grew and NO seam was retired
# WARN lines (still exit 0) — a real gain bought at a real cost, so the
# reviewer sees the price beside the win:
#   D  idiomDebt grew while seams were retired (a seam win bought with debt)
#   E  helper lines grew while seams were retired (the M6h shape: paid in
#      preamble, which is a cost, not debt — but it is still paid)
#
# `seam` = `bashSeams` (the call-site classes of all three patterns: the
# statement-level `bashReentry` + `bashReentryHelper` + `bashText` +
# `bashTextHelper`. Each pattern is also split into metric/helper/preamble
# classes that partition the pattern, but bashSeams is the call-site sum only
# (excluding the preamble classes), so a change inside a helper class can lower
# bashSeams (e.g. dropping a `__sh_bash(` inside a helper) while the demand for
# those halves goes up inside the helper).
#
# Exit: 0 pass (or WARN only), 4 FAIL, 2 cannot measure (no CLI, bad JSON).
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLI="${OTRANSPILERL_BIN:-$ROOT/otranspilerl/target/debug/otranspilerl-cli}"
PINS="$ROOT/harness/py-idiom-pins.txt"
BUDGET="${SH2_CUT_LINES_PER_SEAM:-5}"

json=0; before=""; after=""; prefix=""; selftest=0
while [ $# -gt 0 ]; do
  case "$1" in
    --json) json=1 ;;
    --selftest) selftest=1 ;;
    --since) shift; before="${1:-}" ;;
    --since=*) before="${1#--since=}" ;;
    --after) shift; after="${1:-}" ;;
    --after=*) after="${1#--after=}" ;;
    --budget) shift; BUDGET="${1:-}" ;;
    --budget=*) BUDGET="${1#--budget=}" ;;
    -*) echo "py-cut-weigh: unknown argument $1" >&2; exit 2 ;;
    *) prefix="$1" ;;
  esac
  shift
done
case "$BUDGET" in ''|*[!0-9.]*) echo "py-cut-weigh: --budget needs a number (got '$BUDGET')" >&2; exit 2 ;; esac


if [ "$selftest" = 1 ]; then
  st=$(mktemp -d) || exit 2
  trap 'rm -rf "$st"' EXIT
  python3 - "$st" <<'SELF'
import json, sys
d = sys.argv[1]
base = {"bashSeams": 100, "bashReentry": 70, "bashText": 30, "lines": 1000,
        "bytes": 30000, "preambleCost": {"helperLines": 500}, "helperDefs": 40,
        "idiomDebt": 100, "todo": 5}
def write(name, **delta):
    doc = json.loads(json.dumps(base))
    for key, value in delta.items():
        if key == "helperLines":
            doc["preambleCost"]["helperLines"] = value
        else:
            doc[key] = value
    json.dump(doc, open("%s/%s.json" % (d, name), "w"))
write("base")
write("clean")                                        # no change
write("overspend", bashSeams=88, lines=1075)         # 12 seams, +75 lines  -> B
write("growth", lines=1200)                          # +200 lines, no seam  -> A
write("debt", idiomDebt=110)                         # debt +10, no seam    -> C
write("good", bashSeams=88, lines=1010, idiomDebt=90)  # 12 seams, +10 lines -> pass
SELF
  pass=0; bad=0
  chk() {
    want_verdict=$1; want_rc=$2; case_name=$3
    out=$("$0" --since "$st/base.json" --after "$st/$case_name.json" --json 2>/dev/null)
    rc=$?
    got=$(printf '%s' "$out" | python3 -c 'import json,sys; print(json.load(sys.stdin)["verdict"])' 2>/dev/null)
    if [ "$got" = "$want_verdict" ] && [ "$rc" = "$want_rc" ]; then
      pass=$((pass + 1)); echo "ok   $case_name -> $got (rc $rc)"
    else
      bad=$((bad + 1)); echo "FAIL $case_name -> got '$got' rc $rc, want $want_verdict rc $want_rc"
    fi
  }
  chk PASS 0 base
  chk PASS 0 clean
  chk PASS 0 good
  chk FAIL 4 overspend
  chk FAIL 4 growth
  chk FAIL 4 debt
  if [ "$bad" = 0 ]; then
    echo "py-cut-weigh --selftest: $pass/$pass cases behaved"
    exit 0
  fi
  echo "py-cut-weigh --selftest: $bad case(s) wrong"
  exit 4
fi

work=$(mktemp -d) || exit 2
trap 'rm -rf "$work"' EXIT

if [ -z "$before" ]; then
  before="$work/pins.json"
  python3 - "$PINS" "$before" <<'PINSPY' || exit 2
import json, re, sys
d = {}
for line in open(sys.argv[1]).read().split("\n"):
    m = re.match(r"^([A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z][A-Za-z0-9_]*)*) (\d+)$", line)
    if not m:
        continue
    node = d
    parts = m.group(1).split(".")
    for p in parts[:-1]:
        node = node.setdefault(p, {})
        if not isinstance(node, dict):
            break
    else:
        node[parts[-1]] = int(m.group(2))
json.dump(d, open(sys.argv[2], "w"))
PINSPY
fi
if [ -z "$after" ]; then
  after="$work/now.json"
  "$ROOT/harness/py-idiom-census.sh" --json ${prefix:+"$prefix"} > "$after" 2>/dev/null || exit 2
fi
for f in "$before" "$after"; do
  [ -s "$f" ] || { echo "py-cut-weigh: no census at $f" >&2; exit 2; }
done

python3 - "$before" "$after" "$BUDGET" "$json" <<'WEIGHPY'
import json, sys
before = json.load(open(sys.argv[1]))
after = json.load(open(sys.argv[2]))
budget = float(sys.argv[3])
as_json = sys.argv[4] == "1"

def get(d, path):
    node = d
    for part in path.split("."):
        if not isinstance(node, dict) or part not in node:
            return None
        node = node[part]
    return node if isinstance(node, int) else None

KEYS = [
    ("seams", "bashSeams"),
    ("reentry", "bashReentry"),
    ("text", "bashText"),
    ("lines", "lines"),
    ("bytes", "bytes"),
    ("helperLines", "preambleCost.helperLines"),
    ("helperDefs", "helperDefs"),
    ("debt", "idiomDebt"),
    ("todo", "todo"),
]
values = {}
missing = []
for name, path in KEYS:
    a, b = get(before, path), get(after, path)
    if a is None or b is None:
        missing.append(path)
        continue
    values[name] = (a, b, b - a)

retired = -values.get("seams", (0, 0, 0))[2]
lines = values.get("lines", (0, 0, 0))[2]
helper = values.get("helperLines", (0, 0, 0))[2]
debt = values.get("debt", (0, 0, 0))[2]
helper_defs = values.get("helperDefs", (0, 0, 0))[2]
todo = values.get("todo", (0, 0, 0))[2]

fail = []
warn = []
if lines > 0 and retired <= 0:
    fail.append(("A", "lines +%d with no seam retired" % lines))
if retired > 0 and lines > budget * retired:
    fail.append(("B", "%d new lines for %d seams retired (budget %.1f per seam)"
                 % (lines, retired, budget)))
if debt > 0 and retired <= 0:
    fail.append(("C", "idiomDebt +%d with no seam retired" % debt))
if debt > 0 and retired > 0:
    warn.append(("D", "idiomDebt +%d while %d seams retired" % (debt, retired)))
if helper > 0 and retired > 0:
    warn.append(("E", "preamble +%d lines while %d seams retired" % (helper, retired)))

per_seam = (lines / retired) if retired > 0 else None
verdict = "FAIL" if fail else ("WARN" if warn else "PASS")

if as_json:
    json.dump({
        "verdict": verdict,
        "budgetPerSeam": budget,
        "deltas": {k: v[2] for k, v in values.items()},
        "values": {k: {"before": v[0], "after": v[1]} for k, v in values.items()},
        "linesPerSeam": per_seam,
        "fails": [{"rule": r, "why": w} for r, w in fail],
        "warns": [{"rule": r, "why": w} for r, w in warn],
        "missingCounters": missing,
    }, sys.stdout, indent=1)
    print()
    sys.exit(4 if fail else 0)

def sign(n):
    return "%+d" % n

print("cut weigh: seams retired %d  lines %s  (%s lines/seam)  "
      "helperLines %s  helperDefs %s  debt %s  todo %s"
      % (retired, sign(lines), ("%.2f" % per_seam) if per_seam is not None else "n/a",
         sign(helper), sign(helper_defs), sign(debt), sign(todo)))
for k in ("reentry", "text"):
    if k in values:
        print("  %-8s %d -> %d (%s)" % (k, values[k][0], values[k][1], sign(values[k][2])))
for rule, why in fail:
    print("FAIL %s: %s" % (rule, why))
for rule, why in warn:
    print("WARN %s: %s" % (rule, why))
if missing:
    print("note: %d counter(s) absent from one side: %s" % (len(missing), ", ".join(missing)))
print("cut weigh: %s (budget %.1f lines per seam retired)"
      % (verdict, budget))
sys.exit(4 if fail else 0)
WEIGHPY
