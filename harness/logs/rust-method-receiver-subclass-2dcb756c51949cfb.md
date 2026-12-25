# Rust method-receiver subclass rollup — 2dcb756c51949cfb

source: `harness/logs/rust-dogfood-2dcb756c51949cfb.log` (raw, 349 lines)
  src hash: `2dcb756c51949cfb` (292 .rs files)
  scoreboard: LOWERED 13 / 292 (4.5%), refused 279, timeout 0

## 1. method-receiver subclass family (already subclassed in the first-blocker histogram)

This turn's first-blocker histogram ALREADY splits `method on receiver` by receiver
type. The subclasses below are the exact refusal labels in the histogram — no new
diagnostic is required to read them; the request's goal (see which receiver type
dominates) is already satisfied by the current histogram.

| refusal label | files | receiver type (source of the label) |
|---|---|---|
| `method \`X\` on receiver (no proven JS-equivalent yet)` | 67 | Ty::Unknown — receiver type not yet proven |
| `method \`X\` on array receiver (no proven JS-equivalent yet)` | 23 | Ty::Arr |
| `method \`X\` on string receiver (no proven JS-equivalent yet)` | 2 | Ty::Str |
| `method \`X\` on option receiver (no proven JS-equivalent yet)` | 2 | Ty::Opt |
| `no method \`X\` on struct \`X\` (dropped: method \`X\` on receiver (no proven JS-equivalent yet))` | 1 | struct receiver — indirect: inherent method was dropped first |
| `no method \`X\` on struct \`X\` (dropped: assignment target (only plain variables are supported))` | 1 | struct receiver — indirect: dropped method; SECONDARY wall = assignment target |

family total: **95** first-blocker files (this turn)

note: the struct-receiver lines are **downstream-of-dropped-method diagnostic labels**,
not a first-class standalone struct-receiver refusal. This turn's standalone
struct-receiver first-blocker count is **0** — every struct-receiver site that
dies on a missing inherent method is counted first under whichever refusal dropped
that method (here: `method on receiver` once, `assignment target` once).

## 2. receiver-class rollup (what dominates, ready for targeting)

| receiver class | files | where to look first |
|---|---|---|
| unknown / not-yet-proven receiver (Ty::Unknown) | 67 | dominant — the generic `method \`X\` on receiver` class; the biggest single named subclass in the family |
| array receiver (Ty::Arr) | 23 | second — already named as its own class; concrete targets exist (push/len/is_empty/…) |
| string receiver (Ty::Str) | 2 | small this turn; string methods are largely already lowered through Ty::Str arms |
| option receiver (Ty::Opt) | 2 | small this turn; option idioms already have a dedicated lowering path |
| struct receiver (indirect only) | 2 | no first-class struct-receiver first-blocker this turn; only the dropped-method diagnostic walls |

## 3. what this means for the ranking (no code change this turn)

- The family is **95 first-blocker files** (this turn), and the dominant subclass is
  **unknown / not-yet-proven receiver (Ty::Unknown) at 67 files** — more than the
  next two concrete subclasses combined (array 23 + string 2 + option 2 = 27).
- That means targeting the receiver-type-provenness gap (proving Ty::Unknown
  receivers whose type can be inferred) would hit the largest single subclass in the
  family first — the same frontier the earlier re-ranking pointed at (#1 method-call
  family, 90-94 first-blockers depending on the snapshot).
- Array receiver (23) is the next concrete target and is already a named class, so it
  is a clean second if receiver-proof is deferred.
- String/option receiver counts are small this turn (2 each), consistent with how
  much of the string/option surface is already lowered through Ty::Str / Ty::Opt
  arms today.

## 4. what is NOT being started

- No change to `sh2perl/frontends/rust-frontend/src/main.rs`.
- No new refusal label, no new histogram column, no recomputation of the dogfood
  run. The existing histogram already carries the subclass split this request asked
  for; this note only reads it and names the dominant subclass.
