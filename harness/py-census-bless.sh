#!/bin/bash
# harness/py-census-bless.sh — rewrite the pins from a census, and prove it.
#
# Every cut used to end with an ad-hoc `python3 - <<'PY'` that rewrote the
# numeric block of `harness/py-idiom-pins.txt`. It was unversioned, it was
# indentation-sensitive, and nothing verified it touched the right keys: a typo
# could rewrite four lines and exit 0, leaving the pins half-blessed.
#
# This does that job instead, and checks itself:
#   * the numeric block is located structurally (the trailing run of
#     `<dotted.key> <int>` lines), never by a line number;
#   * every pinned key must exist in the census — a missing one is exit 3, not
#     a silently dropped counter;
#   * only the value of a pinned line is replaced; comments, ordering, the
#     narrative blocks above and the presence/absence of a final newline are
#     preserved byte-for-byte;
#   * `--check` rebuilds the file in memory from a census and compares bytes, so
#     "bless from this census reproduces the committed pins" is a check anyone
#     can run (and `--selftest` shows it fail).
#
#   ./harness/py-census-bless.sh                 dry run: what would move
#   ./harness/py-census-bless.sh --check         exit 4 unless the pins are
#                                                exactly what this census blesses
#   ./harness/py-census-bless.sh --write         rewrite the pins (atomic)
#   ./harness/py-census-bless.sh --census F.json use a recorded census (no render)
#   ./harness/py-census-bless.sh --strict-new    also fail when the census has a
#                                                numeric counter the pins omit
#   ./harness/py-census-bless.sh --selftest      six states with known verdicts
#
# Exit: 0 ok, 2 malformed pins (structure), 3 key-set mismatch (the blessing
# would drop or invent a counter), 4 drift (--check only).
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PINS="$ROOT/harness/py-idiom-pins.txt"
census=""; mode="dry"; strict_new=0; selftest=0

while [ $# -gt 0 ]; do
  case "$1" in
    --census) shift; census="${1:-}" ;;
    --census=*) census="${1#--census=}" ;;
    --pins) shift; PINS="${1:-}" ;;
    --pins=*) PINS="${1#--pins=}" ;;
    --write) mode="write" ;;
    --check) mode="check" ;;
    --strict-new) strict_new=1 ;;
    --selftest) selftest=1 ;;
    -h|--help) sed -n '2,40p' "$0"; exit 0 ;;
    *) echo "py-census-bless: unknown argument $1" >&2; exit 2 ;;
  esac
  shift
done

if [ "$selftest" = 1 ]; then
  st=$(mktemp -d) || exit 2
  trap 'rm -rf "$st"' EXIT
  cp "$PINS" "$st/pins.txt" || exit 2
  if [ -n "$census" ]; then cp "$census" "$st/census.json"; else
    "$ROOT/harness/py-idiom-census.sh" --json > "$st/census.json" 2>/dev/null || exit 2
  fi
  python3 - "$st" <<'SELF'
import json, re, shutil, sys
st = sys.argv[1]
pins = open("%s/pins.txt" % st).read()
census = json.load(open("%s/census.json" % st))
flat = {}
def walk(node, prefix=""):
    if isinstance(node, dict):
        for k, v in node.items():
            walk(v, prefix + k + ".")
    elif isinstance(node, bool):
        pass
    elif isinstance(node, int):
        flat[prefix[:-1]] = node
walk(census)
keys = [l.split()[0] for l in pins.split("\n") if re.match(r"^[A-Za-z][A-Za-z0-9_.]* \d+$", l)]
def write_census(name, mutate):
    doc = json.loads(json.dumps(census))
    mutate(doc)
    json.dump(doc, open("%s/%s.json" % (st, name), "w"))
def bump(doc):
    # +1 on the first pinned numeric key, so the drift case is exactly one line
    path = keys[0].split(".")
    node = doc
    for part in path[:-1]:
        node = node[part]
    node[path[-1]] += 1
def drop(doc):
    path = keys[0].split(".")
    node = doc
    for part in path[:-1]:
        node = node[part]
    del node[path[-1]]
def retype(doc):
    path = keys[0].split(".")
    node = doc
    for part in path[:-1]:
        node = node[part]
    node[path[-1]] = "many"
write_census("drift", bump)
write_census("missing", drop)
write_census("string", retype)
# a pins file with a comment spliced into the numeric block
lines = pins.split("\n")
start = next(i for i, l in enumerate(lines) if l == "programs 549")
lines.insert(start + 3, "# not a counter")
open("%s/pins-broken.txt" % st, "w").write("\n".join(lines))
# a pins file with the same key twice
lines2 = pins.split("\n")
lines2.insert(start + 3, lines2[start])
open("%s/pins-dupe.txt" % st, "w").write("\n".join(lines2))
SELF
  pass=0; bad=0
  run() { # want_rc want_word label args...
    local want_rc=$1 want_word=$2 label=$3; shift 3
    local out rc word
    out=$("$0" "$@" 2>&1); rc=$?
    word=$(printf '%s' "$out" | head -1 | cut -d: -f1 | cut -d' ' -f1)
    if [ "$rc" = "$want_rc" ] && { [ -z "$want_word" ] || [ "$word" = "$want_word" ]; }; then
      pass=$((pass+1)); echo "ok   $label -> rc $rc"
    else
      bad=$((bad+1)); echo "FAIL $label -> rc $rc (want $want_rc), first line: $(printf '%s' "$out" | head -1)"
    fi
  }
  run 0 py-census-bless "clean pins reproduce byte-for-byte" \
      --pins "$st/pins.txt" --census "$st/census.json" --check
  run 4 py-census-bless "one-value drift is caught" \
      --pins "$st/pins.txt" --census "$st/drift.json" --check
  run 3 py-census-bless "a pinned key missing from the census" \
      --pins "$st/pins.txt" --census "$st/missing.json" --check
  run 3 py-census-bless "a pinned key that is no longer an int" \
      --pins "$st/pins.txt" --census "$st/string.json" --check
  run 2 py-census-bless "a comment inside the numeric block" \
      --pins "$st/pins-broken.txt" --census "$st/census.json" --check
  run 2 py-census-bless "a duplicated counter line" \
      --pins "$st/pins-dupe.txt" --census "$st/census.json" --check
  cp "$st/pins.txt" "$st/round.txt"
  "$0" --pins "$st/round.txt" --census "$st/drift.json" --write >/dev/null 2>&1
  run 0 py-census-bless "write then check round-trips" \
      --pins "$st/round.txt" --census "$st/drift.json" --check
  if cmp -s "$st/pins.txt" "$st/round.txt"; then
    bad=$((bad+1)); echo "FAIL write actually changed the drifted pins"
  else
    pass=$((pass+1)); echo "ok   write changed exactly the drifted value"
  fi
  if [ "$bad" = 0 ]; then
    echo "py-census-bless --selftest: $pass/$pass cases behaved"
    exit 0
  fi
  echo "py-census-bless --selftest: $bad case(s) wrong"
  exit 4
fi

if [ -z "$census" ]; then
  census=$(mktemp) || exit 2
  trap 'rm -f "$census"' EXIT
  "$ROOT/harness/py-idiom-census.sh" --json > "$census" 2>/dev/null || exit 2
fi
[ -s "$census" ] || { echo "py-census-bless: no census at $census" >&2; exit 2; }
[ -f "$PINS" ] || { echo "py-census-bless: no pins at $PINS" >&2; exit 2; }

python3 - "$PINS" "$census" "$mode" "$strict_new" <<'BLESSPY'
import json, os, re, sys, tempfile
pins_path, census_path, mode, strict_new = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4] == "1"
raw = open(pins_path, encoding="utf-8").read()
lines = raw.split("\n")
num = re.compile(r"^([A-Za-z][A-Za-z0-9_.]*) (\d+)$")

# The numeric block is the tail of the file starting at the FIRST counter line.
# Scanning forward (not backward from EOF) is deliberate: a comment spliced into
# the block must be a structure error, not something that quietly shrinks the
# block to the lines below it — that is how a "blessing" would drop counters.
first = None
for i, line in enumerate(lines):
    if num.match(line):
        first = i
        break
if first is None:
    print("py-census-bless: no numeric block found in", pins_path, file=sys.stderr)
    sys.exit(2)
block = lines[first:]
if block and block[-1] == "":
    block = block[:-1]
keys = []
values = {}
for line in block:
    m = num.match(line)
    if not m:
        print("py-census-bless: malformed line in the numeric block: %r" % line, file=sys.stderr)
        print("  the block must be a trailing run of `<dotted.key> <int>` lines", file=sys.stderr)
        sys.exit(2)
    key, value = m.group(1), int(m.group(2))
    if key in values:
        print("py-census-bless: counter %r appears twice in the pins" % key, file=sys.stderr)
        sys.exit(2)
    keys.append(key)
    values[key] = value

census = json.load(open(census_path))
flat = {}
def walk(node, prefix=""):
    if isinstance(node, dict):
        for k, v in node.items():
            walk(v, prefix + k + ".")
    elif isinstance(node, bool):
        pass
    elif isinstance(node, int):
        flat[prefix[:-1]] = node
walk(census)

missing = [k for k in keys if k not in flat]
if missing:
    print("py-census-bless: %d pinned counter(s) absent from the census — "
          "refusing to bless, this would silently drop them:" % len(missing), file=sys.stderr)
    for k in missing:
        print("  %s (pinned %d)" % (k, values[k]), file=sys.stderr)
    sys.exit(3)
unpinned = sorted(set(flat) - set(keys))
if unpinned:
    note = "py-census-bless: %d census counter(s) are not pinned: %s" % (
        len(unpinned), ", ".join(unpinned))
    if strict_new:
        print(note, file=sys.stderr)
        print("py-census-bless: --strict-new: pin them or the census is ahead of the pins",
              file=sys.stderr)
        sys.exit(3)
    note_line = note

moved = [(k, values[k], flat[k]) for k in keys if values[k] != flat[k]]

new_lines = ["%s %d" % (k, flat[k]) for k in keys]
trailing = "\n" if raw.endswith("\n") else ""
new_raw = "\n".join(lines[:first] + new_lines) + trailing

if mode == "check":
    if new_raw == raw:
        print("py-census-bless --check: pins reproduce from this census (%d counters)" % len(keys))
        if unpinned:
            print(note_line, file=sys.stderr)
        sys.exit(0)
    print("py-census-bless --check: %d counter(s) moved — bless deliberately:" % len(moved))
    for k, was, now in moved:
        print("  %-28s pinned %-8d now %-8d %s" % (k, was, now, "GROWTH" if now > was else "down"))
    if unpinned:
        print(note_line, file=sys.stderr)
    sys.exit(4)

if mode == "write":
    if new_raw == raw:
        print("py-census-bless: pins already match this census (%d counters, 0 moved)" % len(keys))
        if unpinned:
            print(note_line, file=sys.stderr)
        sys.exit(0)
    d = os.path.dirname(os.path.abspath(pins_path))
    fd, tmp = tempfile.mkstemp(dir=d, prefix=".pins.")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(new_raw)
        os.replace(tmp, pins_path)
    except BaseException:
        os.unlink(tmp)
        raise
    print("py-census-bless: blessed %d counters (%d moved, %d unchanged)" % (
        len(keys), len(moved), len(keys) - len(moved)))
    for k, was, now in moved:
        print("  %-28s %d -> %d" % (k, was, now))
    if unpinned:
        print(note_line, file=sys.stderr)
    sys.exit(0)

# dry run: report, change nothing
print("py-census-bless: dry run — %d counter(s) would move (%d pinned, %d census ints)" % (
    len(moved), len(keys), len(flat)))
for k, was, now in moved:
    print("  %-28s pinned %-8d now %-8d" % (k, was, now))
if unpinned:
    print(note_line, file=sys.stderr)
print("py-census-bless: this census %s the pins byte-for-byte" % (
    "reproduces" if not moved else "does NOT reproduce"))
sys.exit(0 if not moved else 4)
BLESSPY
