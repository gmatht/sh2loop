#!/usr/bin/env bash
# verus-doc-numbers-selftest.sh — prove the checker can SEE doc rot.
#
# The check is only worth its gate row if a stale number makes it fail. Each
# hostile copy below is a real drift shape: a wrong file count, a wrong ledger
# count, a deleted ledger line, a deleted pasted block, and the pasted block
# present but one class count changed.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp=$(mktemp -d) ; trap 'rm -rf "$tmp"' EXIT
ok=0; bad=0

expect_red() { # name, sed-program
  local name="$1" prog="$2" f="$tmp/doc.md"
  cp "$ROOT/VERUS.md" "$f"
  sed -i "$prog" "$f"
  if VERUS_DOC="$f" bash "$ROOT/harness/verus-doc-numbers.sh" >/dev/null 2>&1; then
    echo "FAIL  $name — accepted a stale document" >&2; bad=$((bad+1))
  else
    echo "ok    $name — rejected"; ok=$((ok+1))
  fi
}

# 1. the audit file count drifts (129 -> 130)
expect_red "audit file count" 's/^verus-audit: [0-9]* files/verus-audit: 130 files/'
# 2. a class count drifts (non-transform 35 -> 36)
expect_red "non-transform count" '0,/^  non-transform   [0-9]*/s//  non-transform   36/'
# 3. the ledger numbers drift (723 without one -> 724)
expect_red "ledger gap" 's/723 without one (cap 733)/724 without one (cap 733)/'
# 4. the ledger line disappears
expect_red "ledger line deleted" '/^Ledger: [0-9]* MAPPED pin/d'
# 5. the pasted block disappears
expect_red "block deleted" '/^\$ perl harness\/verus-audit\.pl$/d'
# 6. the prose sentence drifts (91 -> 92)
expect_red "prose transforms" 's/of the 91 transforms/of the 92 transforms/'

# the untouched copy must be green
cp "$ROOT/VERUS.md" "$tmp/doc.md"
if VERUS_DOC="$tmp/doc.md" bash "$ROOT/harness/verus-doc-numbers.sh" >/dev/null 2>&1; then
  echo "ok    untouched copy accepted"; ok=$((ok+1))
else
  echo "FAIL  untouched copy rejected" >&2; bad=$((bad+1))
fi

echo "verus-doc-numbers-selftest: $ok passed, $bad failed"
[ "$bad" -eq 0 ]
