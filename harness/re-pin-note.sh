#!/usr/bin/env bash
# re-pin-note.sh — refuse a hand-added provenance note in a generated manifest.
#
# A `proofs/verus/<model>_sync.txt` file is DERIVED OUTPUT: the sync generator
# rewrites it from the source, the proof file and the pin map. A hand-added
# `# RE-PINNED …` / `# RE-AUDITED …` block therefore disappears at the next
# regeneration (measured on the six c_* manifests, 2026-12-11).
#
# The history belongs in proofs/verus/re-pins.txt, which no generator writes.
# This check makes a note in a gated baseline fail loudly, so it is moved
# instead of silently lost.
#
# Usage: harness/re-pin-note.sh <manifest> [...]
# Exit: 0 no note found; 1 a note is present (name it on stderr).
set -u

rc=0
for f in "$@"; do
  [ -f "$f" ] || continue
  if command grep -qE '^#[[:space:]]*(RE-PINNED|RE-AUDITED)' "$f"; then
    echo "re-pin-note: $f carries a hand-added provenance note:" >&2
    command grep -nE '^#[[:space:]]*(RE-PINNED|RE-AUDITED)' "$f" | head -3 >&2
    echo "re-pin-note: move it to sh2perl/proofs/verus/re-pins.txt — the manifest is generated output" >&2
    rc=1
  fi
done
exit "$rc"
