# Rust grab-bag subclass diagnostic — 2dcb756c51949cfb

source: `harness/logs/rust-dogfood-2dcb756c51949cfb.log` (raw, 349 lines)
  src hash: `2dcb756c51949cfb` (292 .rs files)
  scoreboard: LOWERED 13 / 292 (4.5%), refused 279, timeout 0
  histogram total: 279

## 1. the two grab-bag classes (first-blocker histogram)

| class | files |
|---|---|
| `call to unknown function \`X\`` | 77 |
| `expression kind \`X\`` | 7 |

## 2. what survives before any normalization

The request asked for a one-time pass that collects the raw (non-X-normalized)
refusal details from all affected files and categorizes them by kind, so we can see
which sub-class dominates before treating either grab-bag class.

Two independent scans agree:

- Histogram log scan: every `unsupported Rust: call to unknown function \`...\`` and
  `unsupported Rust: expression kind \`...\`` line in the histogram log. Result: **0**
  lines name a specific callee or expression variant — every one uses `\`X\``.
- Snapshot source scan: for each of the 206 real snapshot files (top-level `.rs` and
  one subdir level, excluding the nested harness copy), the FIRST `unsupported Rust:`
  line. Result: **0** files even contain an `unsupported Rust:` line, so **0** files
  name a specific callee or expression variant in their first refusal line.

## 3. specific callee / expression-variant labels found

| label | files |
|---|---|
| (none) | 0 |

## 4. implication

This turn's histogram already collapses both grab-bag classes to `\`X\``. No specific
callee name or expression variant survives into the histogram or into any snapshot
first-blocker line. So a pre-treatment diagnostic pass would not reveal a dominant
sub-class for either class this turn — the corpus already writes the refusal as the
generic `\`X\`` form at the refusal site.

## 5. what is NOT being started

- No change to `sh2perl/frontends/rust-frontend/src/main.rs`.
- No re-run of the dogfood harness.
- No fix for `call to unknown function` or `expression kind`.

This artifact only measures whether a sub-classification pass would be informative;
this turn it is not, because there is no raw detail to recover.
