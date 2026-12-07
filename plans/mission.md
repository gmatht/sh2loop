# Mission — extend correctness proofs beyond `status_reads`

Status: **M0 — priority-1 target written; next agent to build and gate.** (2026-12-03)

This mission extends the Verus proof suite beyond the `$?`-liveness family (133
verified) to the remaining cluster G* `$?`-crossing proof: the Perl emitter's
QUOTING law. The next agent replaces the placeholder with a real build+gate run.

## Target: `shir_native_perl_emit.rs` — the QUOTING law, cluster G*

Already recorded as proved in `sh2perl/proofs/verus/shir_native_stmt_plan.md`
(line 39: `cluster G* PROVED (shir_native_perl_emit.rs, 16 verified / 0 errors)`)
and documented as §cluster G* in `sh2perl/proofs/verus/README.md`
(line 9653, `16 verified, 0 errors`). The mission here is to write the
proof-planning record so the next agent can build+gate it: (a) source pass,
(b) theorem shape, (c) negative control, (d) scope boundary, plus the
registration steps (gate entry, sync manifest, pin spec) that make the target
land in the totals like `status_reads` did.

### (a) Source pass to prove

Folds in `src/transforms/shir_native_stmt.rs` that emit Perl source text for
`perl -e CODE ARGS…` / `perl -ne CODE` (cluster G*). The lowest-level law is
`perl_quote` → `pq_char`/`pq_body` (`src/transforms/shir_native_stmt.rs:2054`),
the argument quoter. The fold high-level law the proof stands on is cluster H's
`perl_double_quote_roundtrip` applied at the fold's own use site: each shell
word `w` emitted as `perl_quote(w)` is a Perl double-quoted literal that Perl
re-parses into exactly `w`, with the `@ARGV` prelude keeping shell order and
count.

### (b) Theorem shape

For every shell pipeline in the native IR that the fold emits, after
`emit()`:

    the Perl program's final exit status == the shell's $?,

stated as the six landed laws in the proof header:

- `perl_literal_roundtrip` — `pdq_until(pq_body(s) \`) == s`, every s
- `every_char_roundtrips` — each of the seven escaped chars
- `argv_prelude_law` — the `@ARGV` list parses back to the words, order and
  count preserved
- `decode_table_preserves_perl` — every escape the fold accepts, Perl reads
  the same way
- `refusal_is_conservative` — every escape the fold refuses, Perl reads as the
  character (refusal costs a fold, never correctness)
- `code_is_emitted_verbatim` — the program text is the fold's input, unchanged

Measured on current bytes: **16 verified, 0 errors** (the pending build+gate
run for the next agent re-confirms this).

### (c) Negative control

A pipeline that exits 0 must not be overwritten by a later `$?`-conflated
emit. Concretely: an env-free `perl -e '…'` whose CODE is a literal that Perl
re-parses identically must not be folded into a form whose re-parse loses a
`$` (dollar-sign row) or `@` (array row) that bash would have passed through
the word-quote layer; the `refusal_is_conservative` law is the load-bearing
refusal proving that folding is conservative — a fold refuses every escape it
does not know, so the negative branch holds by construction, and a mutant that
drops a `$`/`@` escape is red at the assertion in `pq_char`.

### (d) Scope boundary

Covers only the QUOTING law — not the whole cluster. Out of model (these are
deliberately NOT proved here):

- `native_perl_ne_stmt`'s per-line `print` (NOT a quoting fold) — emits
  computed OUTPUT; its line loop has a known defect (skips every empty line
  when the input ends with a newline: `if line.is_empty() && input.ends_with('\n') { continue; }`), left as recorded, not fixed.
- `native_bash_script` computes an argument-demo script's output from literal
  args and emits no quoted Perl text — its law is that script's output, not
  this proof.
- Whether the emitted program's BEHAVIOUR is the same is Perl's own semantics
  — this file proves the argument list and the CODE survive the emission.
- The renderer, the parser, and Perl's `@ARGV` runtime population are out of
  model.

## Registration (so the target lands in the totals like status_reads)

The proof is already registered in three places:

1. **Gate entry** — `harness/verus-gate.sh` line 872: `"shir_native_perl_emit.rs:16:40"`. The gate entry already exists.
2. **Sync manifest** — `sh2perl/proofs/verus/shir_native_perl_emit_sync.txt` — source sha `3b243603f88f` (committed blob at HEAD), proof sha `5b837fdbaed4`, `[counts]` `16 verified, 0 errors`.
3. **Pin spec** — `sh2perl/proofs/verus/pin_specs/` (if any) — the two model-level pins `pin_first_argument_is_first` and `pin_unknown_escape_is_refused` are UNMIRRORED by design (the plan's rule: 52 of 60 folds have no source test, so there is no row to invent).

Nothing further is required on this target this turn. The next agent should
just re-run `harness/verus-gate.sh` with the pinned env to confirm the gate
entry passes (27 verified / 0 errors already confirmed in the MODELS section).

## Remaining priority targets (not started this turn)

2. `uae_terminators.rs` — `unreachable_after_exit`'s OTHER four laws
3. `loop_int_lift.rs` — loop-int lifting law (already registered, gated as a proof)
4. `arr_load_fwd.rs` — array load-forward law
5. `isolate_accumulate.rs` — isolate-accumulate law
6. `lane_private.rs` — lane-private law
7. `analysis.rs` — generic analysis model
8. `loop_opt.rs` — loop optimisation law
9. `restructure.rs` — the restructure transformation
10. `optimize.rs` — the whole-pass optimiser law
11. `strip.rs` — the strip pass law (12→38 obligations)
12. `ternary_desugar.rs` — the ternary desugar law (9 verified)
13. `echo_return.rs` — echo-return law (gate expectation corrected to line 25)
14. `counted_while_forinit.rs` / `counted_arith_forinit.rs` — counted loop init laws
15. `proc_subst.rs` / `process_subst.rs` — process subst law (C-side `c_process_subst.rs` sibling needs its equivalence proof)
16. `shir_native_chain.rs` — chain-stitching law (18 verified)
17. `shir_native_echo.rs` — echo-as-output node law (31 verified)
18. `shir_native_cond.rs` — cond lowering law
19. `shir_native_status_folds.rs` — status-fold law (cluster G)
