#!/usr/bin/env bash
# pin-map-stale.sh — fail when a pin_map entry names a pin that its model no
# longer defines.
#
# The pin_map in harness/verus-sync-coverage.sh ties every model pin to a
# source test (or to a conscious UNMIRRORED row). A model can be edited so a
# pin disappears, and the pin_map keeps a row for a pin nobody can list any
# more. The sync generator never sees such a row (it walks the model's pins,
# not the map), so the row sits there silently forever. This check walks the
# MAP instead and demands every named pin exist in `proof fn <pin>` form in
# `sh2perl/proofs/verus/<model>.rs`.
#
# Wildcard rows (`model:pin_*)`) and empty rows are skipped: they are the
# family default, not a claim about one pin.
#
# Exit 0 clean, 1 with the stale rows listed, 2 when the inputs are missing.
#
#   harness/pin-map-stale.sh            # check
#   harness/pin-map-stale.sh --list     # print every map row it checked
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MAP="$ROOT/harness/verus-sync-coverage.sh"
PROOFS="$ROOT/sh2perl/proofs/verus"
LIST=0
[ "${1:-}" = "--list" ] && LIST=1

[ -f "$MAP" ] || { echo "pin-map-stale: missing $MAP" >&2; exit 2; }
[ -d "$PROOFS" ] || { echo "pin-map-stale: missing $PROOFS" >&2; exit 2; }

# Every `<model>:pin_<name>)` row of the pin_map case statement.
python3 - "$MAP" "$PROOFS" "$LIST" <<'PY'
import os, re, sys

mapfile, proofs, list_mode = sys.argv[1], sys.argv[2], sys.argv[3] == "1"
pat = re.compile(r"^\s+([a-z0-9_]+):(pin_[A-Za-z0-9_]+)\)")
rows = []
for line in open(mapfile):
    m = pat.match(line)
    if m:
        rows.append((m.group(1), m.group(2)))

if not rows:
    print("pin-map-stale: no pin_map rows found — the map moved; fix this check")
    sys.exit(2)

stale, seen = [], 0
for model, pin in rows:
    path = os.path.join(proofs, model + ".rs")
    if not os.path.exists(path):
        stale.append((model, pin, "model file missing: " + path))
        continue
    text = open(path).read()
    if re.search(r"proof fn\s+" + re.escape(pin) + r"\b", text):
        seen += 1
        if list_mode:
            print("ok   %s:%s" % (model, pin))
    else:
        stale.append((model, pin, "no `proof fn %s` in %s.rs" % (pin, model)))

if stale:
    for model, pin, why in stale:
        print("STALE %s:%s — %s" % (model, pin, why))
    print("pin-map-stale: %d stale row(s) of %d checked" % (len(stale), len(rows)))
    sys.exit(1)

print("pin-map-stale: %d row(s) checked, 0 stale" % len(rows))
PY
