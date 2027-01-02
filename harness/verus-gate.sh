#!/usr/bin/env bash
# verus-gate.sh — re-run every checked Verus model and the sync --check.
#
#   ./harness/verus-gate.sh                # verify models, pin checks and sync status
#   ./harness/verus-gate.sh --list         # show what would be checked
#
# Three things are checked, because the proofs have three failure modes:
#
#   1. MODELS — each standalone proof file re-verified with the pinned
#      binary, asserting the EXACT obligation count (`N verified, 0 errors`).
#      The count check is the point: a model that verifies fewer lemmas
#      than claimed (a weakened file) must fail even though Verus exits 0.
#      An entry is `file:expected:rlimit`; a `+` joins files verified as
#      one crate (the Tier-1 i32 pair: generated sync output + hand proof).
#
#   2. PIN HYGIENE — c-pin-evidence.sh (every UNMIRRORED pin in the six
#      c_* manifests has a valid evidence row), pin-map-stale.sh (every
#      pin_map entry names a pin its model still defines), and
#      pin-mutation-ledger.sh --check (the mutation gap has not grown past
#      its cap and the ratchet agrees with the live ledger).
#
#   3. SYNC — for every registered extractor, regenerate to temp and diff
#      against the committed baseline. Two drivers: the legacy
#      regenerating extractor (`verus-sync.sh`, whose `--check` tail was
#      missing so the check lives here and the generator stays untouched)
#      and the coverage checker (`verus-sync-coverage.sh <model>`), which
#      re-derives each P3/P4/P5 model's pin<->test mapping and mirrored
#      guard predicates from the live source and emits a canonical
#      manifest. A missing baseline is a loud SKIP (Tier 1 pending),
#      never green-by-absence.
#
# Exit: 0 every selected model is green, every pin check is clean and every
#         selected sync is clean;
#       1 any model count mismatch / Verus error / pin check failure / sync
#         drift;
#       2 the Verus binary is absent, RUSTUP_HOME / CARGO_HOME is not a
#         usable directory, or the arguments are invalid (nothing was
#         verified — do NOT read that as green).
#
# Env: VERUS_BIN (default: /opt/verus-<PIN>/verus, else $HOME/verus-<PIN>/verus),
#      RUSTUP_HOME/CARGO_HOME (default: $HOME/.rustup, $HOME/.cargo, else
#      /root/.rustup, /root/.cargo), VERUS_TIMEOUT (seconds per file,
#      default 600), VERUS_GATE_JOBS (parallel sync checks, default 4).
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PV="$root/sh2perl/proofs/verus"
PIN="0.2026.10.18.7d82994"
if [ -z "${VERUS_BIN:-}" ]; then
  if [ -x "/opt/verus-$PIN/verus" ]; then
    VERUS_BIN="/opt/verus-$PIN/verus"
  else
    VERUS_BIN="$HOME/verus-$PIN/verus"
  fi
fi
if [ -z "${RUSTUP_HOME:-}" ]; then
  if [ -d "$HOME/.rustup" ]; then RUSTUP_HOME="$HOME/.rustup"; else RUSTUP_HOME=/root/.rustup; fi
fi
if [ -z "${CARGO_HOME:-}" ]; then
  if [ -d "$HOME/.cargo" ]; then CARGO_HOME="$HOME/.cargo"; else CARGO_HOME=/root/.cargo; fi
fi
export RUSTUP_HOME CARGO_HOME
TIMEOUT="${VERUS_TIMEOUT:-600}"

# file(s):expected-verified:rlimit — `+` = verify as one crate.
# NOTE: `interval.rs` / `i32_bounds_exec.rs` are RETIRED (see VERUS.md §(a)
# correction and §(d) P0(iv)): their target `arith_bounds` never landed —
# the live estimator is `arith_abs_bound`, proved in Isabelle
# (`I32Provable.thy`). Kept in-tree as superseded-design records and listed
# in RETIRED_MODELS below: the gate VERIFIES them so they cannot rot, but they
# are counted separately and contribute to no Tier-1 total.
MODELS=(
  "optimize_stmts.rs:8:40"
  "optimize_fold.rs:23:40"
  # PASS 0.5 (the fold every program goes through): pow_wrapping's
  # repeated squaring == product mod 2^64, and fold_bin_op's refusal
  # arms (div/mod by zero, MIN/-1, negative exponent).
  # THE RECURSION, proved over the RUNNING text: the `Ast` datatype and
  # `fold_arith_ast` below are emitted from src/ir.rs by
  # harness/verus-sync-foldarith.sh (which the SYNC list also runs), so
  # there is no hand transcription of the driver to drift. The hand half
  # (`fold_arith_ast_pure.in`) is the op-table model plus the theorems:
  # `fold_identity` (a tree with no literal pair is unchanged — the refusal
  # property) and `fold_value` (a literal tree keeps its value through the
  # fold), both over the full recursion, plus three fidelity pins.
  "dead_fn_elim.rs:25:40"
  "dead_store_elim.rs:45:40"
  "redundant_store_elim.rs:53:80"
  "array_len_fold.rs:10:40"
  # The seq-range `bounds` cluster now specified ON THE REAL FUNCTION
  # (sh2perl/src/transforms/seq_range_for.rs::bounds) by
  # proofs/verus/seq_range_bounds.rs, instead of only in the hand-written
  # seq_range.rs model. gen_seq_range_bounds.py re-pastes the real body and
  # fails if the proof drifts; the gate re-verifies the law (2 obligations).
  "seq_range_bounds.rs:2:40"
  # TEXT_OPS_FIELD — the real `parse_field_spec` decision: `cut -f LIST`
  # splits on commas, refuses empty parts, splits the first dash, parses u32
  # endpoints (open start 1; open end needs the count), skips an open range
  # past the count, refuses zero/reversed/non-numeric/open-without-count,
  # deduplicates the inclusive range members, sorts and clamps to the field
  # count. The source primitives are unfolded into `Seq<char>` decisions
  # (no unstated parser assumption); legal range + all refusal pins are
  # computed, and `range_seq_is_sorted_unique` is general. 24 verified.
  # gen_text_ops_field_spec.py re-derives the decision shapes and order from
  # the source and is run by the GUARDS loop above.
  "text_ops_field_spec.rs:24:40"
  # TEXT_OPS_DECISIONS — the five remaining real helper decisions in
  # text_ops.rs: decode_tr_escapes (owned escape table; unknown/trailing
  # refuse), tr_class_members (only the three whole-set classes),
  # decode_echo_escapes (fixed + 3-digit octal + 2-digit hex, NUL/\c/\u/\U
  # refuse, unknown stays literal), seq_text (1/2/3 operand shapes, step 0,
  # 4096-line budget, checked_add, empty range has no trailing newline), and
  # head_count (string filter, -n/-c K immediate parse, -K digit+parse, skip).
  # 17 verified. gen_text_ops_decisions_spec.py re-derives all five anchor
  # sets from the source (GUARDS loop).
  "text_ops_decisions_spec.rs:17:40"
  # PARSE_FIND_ARGS — the real `parse_find_args` decision (`find ARGS`):
  # one path, `-type f|d`, `-maxdepth N` parsed as i64, and one `-name`
  # glob; refuses no path, a second path, a second `-name`, an unknown
  # flag, a bad `-type`, a non-numeric `-maxdepth`, a missing operand and
  # a non-literal argument. `accepted_path_is_an_arg` is general: any
  # accepted path is one of the arguments. 8 verified.
  # gen_parse_find_args_spec.py re-derives the decision shapes and order
  # from the source (GUARDS loop).
  "parse_find_args_spec.rs:8:40"
  # TRY_LOWER_SORT — the real `try_lower_sort` decision (`sort ARGS`):
  # literal args only; `-n`/`-r`/`-u`/`-f`; combined short flags; `-t X`
  # with a one-character separator; `-kN` with a positive u32 field and
  # a separator. Refuses file operands, unknown flags, a missing or
  # multi-char `-t` operand, a zero or non-digit `-k` field, and a field
  # key without a separator. `accepted_args_are_literal` is general.
  # `parse::<u32>` is unfolded over `Seq<char>`. 9 verified.
  # gen_try_lower_sort_spec.py re-derives the decision shapes and order
  # from the source (GUARDS loop).
  "try_lower_sort_spec.rs:9:40"
  # TRY_LOWER_UNIQ — the real `try_lower_uniq` decision (`uniq ARGS`):
  # literal args only; `-c` count; `-s N` with a literal operand that
  # parses as a non-negative i64 (skip). Refuses non-literal arguments,
  # file operands, combined forms (`-cs3`), filter flags (`-d`/`-u`),
  # unknown flags, a missing `-s` operand, and a negative or non-numeric
  # `-s` value. `accepted_args_are_literal` is general.
  # `parse::<i64>` is unfolded over `Seq<char>`. 7 verified.
  # gen_try_lower_uniq_spec.py re-derives the decision shapes and order
  # from the source (GUARDS loop).
  "try_lower_uniq_spec.rs:7:40"
  # TRY_LOWER_XARGS — the real `try_lower_xargs` decision (bare `xargs`):
  # no arguments, a literal word, an offered `StringTrim`, and a trimmed
  # text with no internal newline, tab, or double space. Refuses any
  # argument, a dynamic word, a non-literal text, a forbidden whitespace
  # run, and an unoffered `StringTrim`. `str::trim()` (Unicode White_Space)
  # is unfolded over `Seq<char>` (`is_ws`, `trim_start_from`,
  # `trim_end_from`) and the forbidden-substring check is a recursive
  # range decision (`has_forbidden_range`), with no subrange constructed
  # in a computed branch. Refusal/accepted shapes are pins;
  # `accepted_means_ok`, `accepted_shape`, `clean_accepts` and
  # `dirty_refuses` are general. 10 verified.
  # gen_try_lower_xargs_spec.py re-derives the decision shapes and order
  # from the source (GUARDS loop).
  "try_lower_xargs_spec.rs:10:40"

  # The next two text_ops decisions in the same style: head/tail argument
  # scan and wc flag-word mode selection. gen_*_spec.py guards derive
  # from the source (GUARDS loop).
  "try_lower_head_tail_spec.rs:8:40"
  "try_lower_wc_spec.rs:7:40"
  # TRY_LOWER_GREP — the real `try_lower_grep` decision (`grep ARGS`):
  # quiet literal substring test only (`-q` plus one literal pattern),
  # offered `StringContains`; every argument must be a literal string, so
  # any non-literal argument refuses. 8 verified.
  # gen_try_lower_grep_spec.py re-derives the decision shapes and order
  # from the source (GUARDS loop).
  "try_lower_grep_spec.rs:8:40"
  # TRY_LOWER_CUT — the real `try_lower_cut` decision (`cut ARGS`):
  # every argument literal, `-d`/`-f` attached or separate, `-s`, last `-o`
  # output delimiter, and the `-c`/`-b`/`--` refusal; the `parse_field_spec`
  # verdict is a boolean input (proved in text_ops_field_spec.rs).
  # 13 verified.
  # gen_try_lower_cut_spec.py re-derives the decision shapes and order
  # from the source (GUARDS loop).
  "try_lower_cut_spec.rs:13:40"
  # TRY_LOWER_PARAM_LEN — the real `try_lower_param_len` decision for
  # `param("length", var)` / `param("len", var)`: at least two arguments,
  # the op word exactly `length` or `len`, a literal variable argument, and
  # an offered `StrLen`; arguments past the second are ignored (pinned
  # quirk). 6 verified.
  # gen_try_lower_param_len_spec.py re-derives the decision shapes and order
  # from the source (GUARDS loop).
  "try_lower_param_len_spec.rs:6:40"
  # TRY_LOWER_GETVAR_LEN — the real `try_lower_getvar_len` decision for
  # `getVar("##name")`: exactly one literal argument, a name starting with
  # `#` and longer than one character, and an offered `StrLen`; only the
  # first `#` is stripped (`##x` -> `#x`, pinned quirk). 6 verified.
  # gen_try_lower_getvar_len_spec.py re-derives the decision shapes and
  # order from the source (GUARDS loop).
  "try_lower_getvar_len_spec.rs:6:40"
  # TRY_LOWER_PRINTF_REPEAT — the real `try_lower_printf_repeat` decision
  # for `printf FORMAT ARGS...`: a literal format ending in `%.0s` with a
  # `%`-free unit, per-argument contributions (1 for a literal word or
  # `e - s + 1` for a well-formed brace range), a positive total, and an
  # offered `RepeatStr`; the empty-unit quirk is pinned. 7 verified.
  # gen_try_lower_printf_repeat_spec.py re-derives the decision shapes and
  # order from the source (GUARDS loop).
  "try_lower_printf_repeat_spec.rs:7:40"
  "const_status_cond.rs:35:60"

  # The two P19 verdict/value models (arith_identity's identity table with
  # error preservation, and div_mod_pow2's non-negativity guard).
  "arith_identity.rs:19:60"
  "div_mod_pow2.rs:32:60"
  # P20 (closed P23): the counter-while -> Range recovery. Ascending trace
  # and trip-count laws through `fires`; descending loops, `continue` in
  # the body, the i64::MIN `end` corner and empty ranges are refused and
  # pinned as refusal theorems (the earlier divergences are fixed in the
  # transform, not only recorded). Four correct-behaviour theorems are added
  # on top, each refuted by the pre-fix decision function (descending Gt,
  # continue, the i64::MIN wrap, the descending-empty Ge singleton) and
  # passing now: 26 verified.
  "for_recovery.rs:26:60"
  # P21: the big-integer range analysis (shir_passes/bigint_range.rs).
  # `range_sound` is the consumer law (reported interval bounds every value),
  # built from the floor-div/mod characterisation, the per-operator laws,
  # the pinned refusals and four counterexample theorems.
  "bigint_range.rs:82:400"

  # CONDITIONAL, NOT TIER 1: background-decide. Subshell-vs-thread under `&`
  # relative to a stated model (the subshell inherits variable reads, discards
  # writes, shares stdout). `thread_equals_fork` proves the THREAD routing
  # prints exactly what bash's subshell prints for every body the ORDERED rule
  # accepts; `intended_implies_shipped` proves that rule refuses nothing the
  # pass accepts; `shipped_check_is_unsound` REFUTES the check that ships --
  # `collect` compares read/assign SETS with no order, so
  # `if [ -n "$x" ]; then x=1; echo 7; fi` is sent to a fresh runtime that
  # prints nothing where the sibling shell prints 7. Excluded from VERUS.md's
  # Tier-1 totals.
  "background_decide.rs:27:40"
  # CONDITIONAL, NOT TIER 1: process-subst (the fd-carrying `<( )` / `>( )`
  # shapes). The routing decision tree (Mode × Consumer × stdin-only ×
  # SpecKind) drives `lower(...)`: PIn preserves producer->consumer bytes and
  # removes the temp on every routing shape (Arg/StdinOnly/Retarget/PipeStage/
  # CallForm), except CallForm-on-failure where `and` preserves exec status and
  # leaves the temp (pinned); POut preserves consumer->producer bytes and
  # removes the temp on every routing shape. Identical PIn seq routes collapse
  # into one lower_pin_seq shape plus dispatch; all POut routes collapse into
  # lower_pout_seq. Refusals pinned: Plain mode not materialized, process mode
  # needs ok, stdin_only table exact. Divergences (source untouched): rm
  # clobbers $? on plain-sequence lowerings (pinned) vs CallForm PIn-only `and`
  # preserving failure status; POut-before-consumer and PIn-after-consumer
  # orderings are counterexample theorems; fd/mode inversion is the negative
  # control. Mutants from the pre-collapse model: PIn Read/Fill swap, POut
  # ReadProd/WriteTmp swap, Rm keeps status (all red, restored). Excluded from
  # Tier-1 totals.
  "process_subst.rs:32:200"
  "copy_propagation.rs:63:40"
  "function_purity.rs:41:40"
  "test_lowering.rs:25:40"
  # The STATEMENT-level companion: the condition exchange (a runtime
  # `sh2.test(…)` call → the typed boolean the leaf model proves equal)
  # preserves the RUN — (final status, trace) — for every If/While whose
  # arms are status-blind, at every fuel. States bash's branch/$? rules as
  # the execution semantics and takes the pass's dead-status guard as its
  # premise, which `pin_guard_is_load_bearing` proves load-bearing. Two
  # mutants measured red on copies (34v/1e each): drop the guard from the
  # If arm, and make the runtime test call stop writing status.
  "test_lowering_stmt.rs:18:60"
  "string_folds.rs:11:40"
  "arith_folds.rs:11:40"
  "test_folds.rs:7:40"
  "capture_folds.rs:26:40"
  "list_folds.rs:12:40"
  "textop_folds.rs:15:40"
  # the GPU-verb batcher: the byte-stream fold law over one flat op list
  "fbdev_gpu_batch.rs:36:60"
  # the device-write lift: the line (path, payload ++ "\n") survives the op
  "fbdev_gpu.rs:17:60"
  # the call-emission rewrite: the emitted call IS the device write
  # (same path, same line, and the redirect's status)
  "fbdev_gpu_calls.rs:20:60"
  # the pipeline statement-shape rewrite: the stage list survives and the
  # C shell runner goes away
  "shir_pipeline_native.rs:25:60"
  "grep_pcre.rs:47:60"
  # the fs-command lift: a tag-only walk whose plain-word predicate IS the
  # static-argv guarantee, and whose flag tables are pinned per letter
  "fs_cmd_lift.rs:31:60"
  # the file-predicate lift: the operand parse (a plain var read or one of the
  # three static literal forms) and the GNU missing-operand tables
  "fs_lift.rs:26:60"
  # the text-filter lift: the static producer and filter tables, the
  # op-per-stage law and the `;`-encoding guards
  "text_filter_lift.rs:30:60"
  "not_folds.rs:13:40"
  "const_cmp_folds.rs:14:40"
  "elim_trio.rs:22:40"
  "slice_identity.rs:10:40"
  "case_lowering.rs:29:40"
  "elseif_flatten.rs:22:40"
  "seq_range.rs:11:40"
  "ternary_desugar.rs:5:40"
  # P12 — the two VERDICT analyses with a stateable Tier-1 obligation
  # and a firing consumer. escape-classes: the census->class decision
  # (`class_of`) over the C renderer's local-vs-store predicate
  # (`c_backend.rs:9929`): Local implies unmarked (no dynamic key, no
  # whole-array position) and single-scope, so a native binding cannot
  # be defeated by an indexed access; any mark forbids Local. f32-narrow:
  # the exactness-preserving form table (`combine`'s non-literal arm) and
  # the `operand_exact` round-trip rule that decides `cdef float` /
  # `Math.fround` homes -- now a LAW, not pins only: `verdict_is_exact`
  # proves every accepted form preserves f32-exactness for every operand
  # pair (two named IEEE rounding facts carried as hypotheses), and
  # `verdict_exact_lit` is the literal lane.
  "escape_classes.rs:14:40"
  "f32_narrow.rs:10:40"
  # The C generator's own Eq/Ne emission decision (c_backend.rs `expr()`
  # + `str_cmp_valued`) — the first model aimed at a RENDER decision
  # rather than a shared shIR->shIR pass. Proves the strcmp arm total,
  # the raw arm sound under both-int operands, and pins the measured
  # mixed pair (numeric-homed var vs string literal, the string-eq lift's
  # `[ "$i" = "2" ]`) as UB under the shipped two-armed decision.
  "c_eqne_emit.rs:11:40"
  # The i32-provable VERDICT's render decision: `exact_i32_bound`
  # (transforms/i32_provable.rs) over the C tier's new fast path
  # (`c_backend.rs` `tiered_i64_expr` + `plain_i64_expr`). Proves the
  # estimator puts EVERY node of a marked tree inside i32 (so the dropped
  # `__builtin_*_overflow` guard is dead), that `plain_i64_expr` covers every
  # markable shape, that the decision is total (unmarked ⇒ every check kept),
  # and the leaf-only mutant that marks 2^87. NOTE: the call site is measured
  # INERT — 12 marked statements in 10 of 896 corpus examples, and a
  # literal-only subtree in a tiered store in none of them — so this is a
  # proof about shipped text, not yet about shipped behaviour; the file says
  # so and names the estimator refinement that would change it.
  "i32_emit.rs:20:40"
  # The C generator's checked i64 arithmetic tier — the overflow-flag
  # protocol of both fast arms (`__builtin_*_overflow` walk, the gated
  # commit, the spill/break escape hatches). This is C_UB_PROOF.md §2a's
  # named obligation verbatim: the ov flag is set exactly when an exact
  # result leaves i64, so the GMP escape hatch is taken only when needed
  # and whenever needed. Includes the MAX+1 negative controls (an
  # unguarded commit ships the wrapped -2^63).
  "c_checked_arith.rs:18:40"
  # The C backend's FIXED-ARRAY capacity decision (`array_fixed_caps`,
  # `array_cap()`, the reset emitter and its spread guard). C_UB_PROOF.md §2b
  # calls `array_caps` the unproven bound: proves a fixed table is at least as
  # large as the literal bulk written into it, that anything reaching ARR_CAP
  # (or unproven) is routed to the growable vec instead, and that the write
  # guard must admit exactly the in-bounds writes — with the pre-fix
  # `> ARR_CAP` guard as the refuted negative control (a proof-sized `a[3]`
  # admitted 4 stores).
  "c_arr_cap.rs:13:40"
  # The C generator's DECIMAL RENDERERS — the hand-rolled itoas it emits:
  # `_sh_ll2s` into num_temp's `static char _sN[32]`, and the inline
  # `size_t` itoa of FieldStrip/FieldStripEnd into str_temp(24). Proves
  # the two comment-claims C_UB_PROOF.md §2a/§2b name: byte-for-byte the
  # `%lld` spelling over the whole i64 domain (incl. LLONG_MIN), and the
  # write bound `strlen <= cap` for both destinations. Width theorem by
  # monotonicity + computed digit counts of 2^63 and 2^64-1. Four
  # one-token mutants, each killing a named obligation.
  "c_dec_str.rs:26:40"
  # The C generator's width-of-var / effective-widths store condition
  # (sh2perl/src/c_backend.rs `Width` + `width_of_var`/`effective_widths`
  # over `range_width_name` in sh2perl/src/shir.rs:16628). Proves the
  # store-side obligation T3 of P1_Narrowing.thy: under consistent
  # (value-covering) ranges the widen-fold admits the store; the TRUNC
  # direction (outside the declared interval is not admitted); the
  # fail-closed arms (unknown range -> I64, garbage name -> I64);
  # `arith_op_wide` fail-closed/fires; the walk skip shapes. Includes
  # the honest domain provisos (u64 arm unbounded above; else/I64 arm
  # fires past i64 — the analysis must not produce such ranges).
  "c_width_store.rs:20:40"
  # The C generator's fixed-buffer store decision
  # (sh2perl/src/c_backend.rs `buf_bound` + `emit_guarded_copy` over the
  # length analysis). Proves the store-side contract: the grown write
  # (strncpy cap=b+1 + dst[b]=0) always lands NUL-terminated in bounds
  # (exact when the source fits, truncating-but-defined otherwise); the
  # debug assert IS the fits predicate; the assert-free capture arm is
  # still never UB; the non-stringy arm never touches the pointer; all
  # three denials (numeric/capture/bigint) stay `char*`; the sha256sum
  # under-bound shape is detected (capture receiver with bound 64 still
  # renders `char*`).
  "c_buf_copy.rs:14:40"
  # The C generator's arith /% guard + num-temp/str-temp + num-spec
  # decisions (sh2perl/src/c_backend.rs `arith`'s `/`|`%` arm + `num_temp`
  # + `str_temp` + `num_spec`/`expr_type_matches` + `width_buf_len`, over
  # `arith_divisor_bounded_nonzero` in sh2perl/src/shir.rs:10914).
  # Proves: the guarded `({r} == 0 ? 0 : …)` form is total (no SIGFPE)
  # and dead exactly when the divisor is proven (positive literal or
  # bounded-nonzero); the unsigned strength-reduced arm equals the
  # signed truncating op on nonneg dividends (with the shipped -3
  # negative control); LLONG_MIN/-1 stays gated; `static char _sN[32]`
  # + `str_temp(cap)` + `width_buf_len` size every stringification
  # exactly; `num_spec`'s cast⟺%lld invariant holds with the type-match
  # rules and the 5 live unit assertions.
  "c_arith_guard.rs:15:40"
  # The C generator's operator/promotion rules
  # (sh2perl/src/c_backend.rs `const_arith_value` + LL-suffix widening +
  # `arith_bin_range_exceeds_i32` + the unsigned-gate premises
  # `arith_proven_nonneg`/`arith_fits_i64`). Proves the fold equals the
  # denotation (checked ops agree or bail -- never a wrapped constant),
  # Refuse never folds (abort preservation), LL is a pure type
  # promotion keyed on the range trigger (with the corrected 67108847
  # reading: operands fit i32, the PRODUCT range escapes it), and the
  # unsigned gate admits exactly the shapes the soundness needs
  # (untainted, known nonneg range, i64-fitting, non-u64 -- each
  # refusal arm pinned).
  "c_op_promote.rs:15:40"
  # The C generator's integer-math helpers it emits
  # (sh2perl/src/c_backend.rs `_sh_isint31` + `_sh_isqrt` + `_sh_i128_str`).
  # Proves the predicate contract (1 ==> |value| <= 2^31, each refusal arm
  # pinned, 10-digit fold exhibited step-by-step); the Newton descent
  # well-defined on the table range with exact small values by direct
  # unfolding (full floor stays open — needs the fixpoint invariant);
  # the i128 branch contract (emitted form vs identity per branch, step
  # stays in-domain, INT128_MIN refutation, 39-digit bound by generated
  # chain, sign/zero/digit contract). Honest provisos: `*` overflow is
  # the caller's gate, not 2^31 alone; the cross-branch magnitude
  # identity is solver-opaque (probed red even under nonlinear_arith).
  "c_int_helpers.rs:69:40"
  # The C generator's `_sh_*` string helpers it emits
  # (sh2perl/src/c_backend.rs `need_sh` runtime block).
  # Proves the shared b/e clamp total and in-bounds; substr byte-exact
  # with the bash sign conventions + edge arms; arr_slice element
  # semantics (same clamp over the word index) with the find/march
  # contract; replace-all first-hit splice + fuel-sufficient unfold +
  # empty-pat identity; strip pre/suf soundness (oracle consistency,
  # greedy/longest vs lazy/shortest) with the no-match identity;
  # argv slice/join soundness; split word spans + split_count. The
  # 2026-11-03 extension models the POSITIONAL JOIN'S FACE: `$*` joins
  # on IFS[0], `"$@"` always on a space (bash-measured), the empty-IFS
  # arm concatenates with no separator (induction), and the lone-$0
  # arm is empty — the source fix that gave `_sh_argv_join` its `sep`
  # argument (9 call sites) is pinned by the face-difference
  # obligation. The 2026-11-04 extension models the positional SLICE's
  # face (`_sh_argv_slice`): both `${*:o:l}` and `${@:o:l}` join on
  # IFS[0] and differ ONLY on an empty IFS (`*` concatenates, `@` falls
  # back to a space) — NOT the whole-`$@` rule, which stays space-joined
  # — pinned by s8-s15 plus m8 (the retired hard-coded space, invisible
  # on the default IFS). The second 2026-11-04 extension models FIELD
  # SPLITTING (`_sh_split`), which is the inverse face: IFS whitespace
  # runs are one delimiter stripped at both ends, each IFS non-whitespace
  # char delimits one field (`a::b` -> a,'',b), an empty IFS disables
  # splitting, and a char is IFS whitespace only if ' '/\t/\n AND IFS
  # lists it. `fields_fuel`/`ifs_fields` over `skip_ws`/`field_end`/
  # `unit_after`, with fuel saturation PROVED (exact, not approximate) and
  # pins f1-f11 + the `blank_runs` mutant (the retired space-only
  # splitter). All index inspection goes through the total `ws_at`/
  # `nw_at`/`delim_at` — a direct `s[i]` in a recursive spec makes the
  # term stuck and the spec never unfolds (bisected, one-file reduction).
  # f12/f13 pin the `$IFS` READ fix: the startup buffer is exactly three
  # chars (space, tab, newline), all IFS whitespace, and holds nothing
  # else — the value the splitter consumes is now the value the variable
  # face publishes (`_sh_env` answers "IFS" from the buffer instead of
  # getenv, which was never right since bash ignores an inherited IFS).
  # f14/f15 pin the EMPTY-word contract: an empty value splits to ZERO
  # fields, and the one-element list the C `for` lowering emits for an
  # empty UNQUOTED word is provably different from it. That renderer gap
  # cannot be closed here — the two programs lower to byte-identical shIR
  # because `StrStyle` has no "unquoted" value — so it is filed as
  # core-requests/c-20261104-unquoted-empty-word.md.
  # g1-g5 model the FALLBACK slice (`_sh_arr_slice`, sep-parameterised): a
  # join-then-split arm whose separator must match the JOIN's (IFS[0] for
  # `[*]`, a literal space for `[@]`). It is the INVERSE OF ITS OWN JOIN,
  # not bash's field splitting — `sep_fields` keeps every empty field
  # (the join only inserts between words) while `ifs_fields` does not.
  # Honest: vbuf growth assumed (P3); fnmatch engine is an oracle.
  "c_str_helpers.rs:103:40"
  # The C generator's capture/wrap quoting
  # (sh2perl/src/c_backend.rs `_sh_wrap_cmd` + `_sh_system_rc` +
  # `_sh_capture` + the word-quoting family). Proves injection-freedom
  # (every `'` becomes the 5-char splice; the wrapped command parses as
  # exactly `bash -c '<q(cmd)>'`), the splice shape, the word-quote
  # core, the newline gate, the status mapping (total + disjoint:
  # -1->127, exited->status, else 1), capture empty-arm + strip
  # semantics, `_sh_sc` NULL-safety, and the `"don't"`/exit-3/signal
  # pins (with the corrected length 9, found by the proof).
  # Honest: vbuf growth assumed; system/popen execution is the OS
  # contract; argv-tail gating unmodelled.
  "c_capture_wrap.rs:16:40"
  # The C generator's DECL-COVERAGE censuses — the three collect_*
  # walkers (hoist / file-scope inventory / read-routing) over
  # (sh2perl/src/c_backend.rs `collect_store_expr`, `collect_assigned_vars`,
  # `hoist_vars`), their VETO exactness, and the param/raw write bridge.
  # Proves the invariant this session's six source fixes restore: every
  # write a walker's arm-shape misses is caught by the others (coverage
  # is the union in practice and hoist alone after fixes (a)-(d)), the
  # const-lift veto set is exactly the param/raw write positions (sound
  # AND precise), and pins the measured corpus shapes (t04 params,
  # while-cond printf, elsif-cond-in-fn, return-collect, select-menu
  # param write, printf/let in fn scope). Three one-token mutants, each
  # killing a named obligation.
  #
  # LANDED 2026-11-20: the 54 increment verifies on HEAD. It was held back on
  # 2026-11-10 only because its pin (`pin_assign_chain`) maps to
  # `expr_position_assign_routes_to_the_variable`, a source test that was
  # uncommitted then; both the test and the `func == "assign"` arm of
  # `collect_assigned_expr` are now in the tree, so the model, the regenerated
  # `c_decl_coverage_sync.txt` and this count land together. The count is what
  # the pinned binary reports, not a target.
  "c_decl_coverage.rs:54:40"
  # The C generator's STRING-LITERAL ESCAPER (sh2perl/src/c_backend.rs
  # `cstr`, the single funnel for every emitted literal incl. printf
  # format strings). Models the C lexer as a finite-state machine over
  # one char per step (`run`/`flush`) and proves round-trip: decode of
  # the emitted literal equals the source bytes for every valid string,
  # via the per-char boundary-locality bridge. Pins the measured shapes
  # (\001a, \0019, \0017 digit followers, named escapes, marker
  # \263) and carries the SHIPPED \x hex divergences as `emit_old`
  # negative controls: 0x1a-for-2-bytes (t1), 0x19 (t5), the
  # out-of-range arm (t7). Three negative-control pins inside the file.
  "c_str_lit.rs:19:40"
  # The C generator's WRITE ARM — the `"=" | ":="` branch of the
  # `${...}` param renderer (c_backend.rs expansion emitter), with the
  # two gates that make it safe: `param_write_target` (census) and the
  # length-census supplement `supplement_write_lengths`. Extended
  # denotation: UNSET vs SET-EMPTY + provenance-carrying cells
  # (Static / Owned(word,id)). Proves the three rendered arms
  # value-correct against bash (`value_agrees`, `heap_sound`,
  # `buf_sound`, `num_sound`), the heap arm's OWNERSHIP (the xstrdup
  # adoption is what makes the scope-end free sound — mutant A drops
  # it), the bounds routing (`bump_never_shrinks` + `bound_routes`,
  # strcpy_fits under the 1024 CAP), and PINS the one known
  # normalization gap (`bare_setempty_gap`: bare `=` normalizes to
  # `:=` downstream — 0 corpus occurrences) rather than hiding it.
  # Two in-file mutants + six measured-shape pins; the source defects
  # fixed alongside (parser glue, length census, copy-prop RHS walk)
  # are C_UB_PROOF.md §24.
  "c_write_arm.rs:17:40"
  # The C backend's GROWTH-HELPER FAMILY — the emitted vbuf protocol
  # that §20/§21 listed as an assumption ("vbuf growth assumed"):
  # `_sh_grow` / `_sh_vgrow` (doubling) / `_sh_grow_str` (+zero-fill)
  # / `_sh_reserve_*` (guarded), the `_sh_add`/`_sh_addc`/`_sh_fa`
  # appends, the `snprintf_grow` loop, the vec-slot guard, and
  # `_sh_fgets_line`'s capacity/NUL discipline. Size_t arithmetic is
  # wrap-EXPLICIT (u64 = x mod 2^64), so every capacity theorem
  # carries its exact domain: fast-path identity, cap >= need after
  # growth, alloc <=> cap >= 1 <=> p non-null deref-safety,
  # byte-exact appends (the `+1` in the need), doubling termination
  # under need <= 2^63 with the amortization bound cap <= max(base,
  # 2*need), snprintf-loop termination over ANY int-typed return
  # sequence (within imax - cap + 2 calls), grow_str's zero-fill +
  # old-slot preservation, and reserve's guard=>no-wrap
  # UNCONDITIONALLY — the asymmetry A/B/C cannot claim. Pins the
  # exact wrap thresholds (2^63 stall / wrap-to-0) and carries three
  # mutants (drop the +1, drop the zero-fill, drop the reserve
  # guard) — C_UB_PROOF.md §25.
  "c_vbuf.rs:39:40"
  # +9 (2026-11-05): the NO-COLON SET-NESS faces on an ELEMENT. bash's
  # predicate is "index i is an element" = `slot.is_Some()` — a set-but-
  # EMPTY element IS set — so the three value faces resolve through
  # `presence_override` in `param_call` (in range AND `_sh_pres_arr[i]`,
  # or range alone for marker-less VALUE storage) and the `?` face aborts
  # on its negation. Proved exact under `pres_wf` (the marker byte is
  # `is_Some` for every real element) and under `value_wf` (range alone,
  # for `long long a[]` storage); four mutants kill the emptiness test
  # (`c_dash_empty`) that shipped before it.
  "c_sparse_array.rs:45:40"
  # The C generator's ASSOCIATIVE-ARRAY faces (c_backend.rs:
  # `_sh_assoc_set`/`_sh_assoc_get`/`_sh_assoc_unset`, the value join
  # `_sh_join_arr`, the `{id}_n` count arm, the `m[k]+=v` RMW — all
  # measured red before 2026-10-30's fixes). THE DENOTATIONAL
  # EXTENSION: a bash assoc array is a finite Map<Str,Str> over the
  # parallel (keys, vals) storage with wf = equal length AND pairwise
  # distinct keys; the theorems are the per-face correspondences:
  # get = map lookup ("" off the map), set = insert (first-match
  # replace / append), unset = remove with survivors in order, count
  # = keys.len() == bash's distinct count, the key set == dom, the
  # emitted fold == bash's space join (newline join retired as M1),
  # plus the int-attr arm at INTEGER level and the homing veto.
  # Set-level bridges (sset membership, distinct_cons,
  # insert/remove commute) carry the wf restoration in both mutation
  # frames. Pins the measured b1-b4 probe scenarios; four mutants
  # (newline join, no-op unset, concat-as-sum, veto miss) each kill
  # one obligation. Evaluation discipline is part of the model:
  # `by (compute)` over a LET-BOUND recursion result diverges — every
  # compute assert takes the full concrete call term, and counts are
  # stated on `.0.len()` (the emitted `{id}_n` arm), never on
  # `dom().len()` (uninterp for the evaluator).
  # +8 (2026-11-05): KEY PRESENCE for the same four faces on `${m[k]}`.
  # `_sh_assoc_get` returns a NON-NULL "" for a MISSING key, so the value
  # cannot answer set-ness; the new `_sh_assoc_has(k, n, key)` scans the
  # key list, which `has_is_dom` proves equals `dom(the_map)`. Mutants
  # pin the three measured rows (`m[k]=` present-empty, absent, `+`). +4
  # more (same day): the `=`/`:=` faces INSERT through `assoc_set`
  # (`assign_table`/`colon_assign_table`), so `{id}_n` grows exactly when
  # bash's key count does; m13 kills "yield without inserting".
  "c_assoc_array.rs:54:40"
  # The C generator's IFS JOINS (c_backend.rs: `_sh_join_arr_ifs`,
  # `_sh_join_arr_rng`, the `star` slice dispatch in `param_call`,
  # `_sh_join_arr` for the `[@]` face, and `emit_var_decl`'s const-lift
  # VETO for IFS — 064_07's `${config[*]}` fed `sort` one space-joined
  # line before the fix). THE DENOTATIONAL EXTENSION: ifs_sep = first
  # char of IFS, "" → NO separator, never-assigned = the decl's startup
  # space; present(slots) presence protocol (holes dropped, empty words
  # kept); rng_slice bounds count ELEMENTS (bash ground truth measured
  # 2026-10-30: `a=(a b c); a[5]=z; ${a[*]:1:3}` → `b c z`). The `[@]`
  # face of the WHOLE expansion provably never reads IFS; the whole-
  # slice short-circuit equals the range path (rng_whole_is_all). The
  # 2026-11-04 extension splits the slice face from it: an `[@]` SLICE
  # joins on IFS[0] with a space fallback (`slice_at_sep`), so under a
  # colon IFS `${a[@]}`=`x y z` but `${a[@]:1:2}`=`y:z` — c17 revised
  # (it had claimed a space), c33-c35 added, m7 = the retired hard-coded
  # space; ifs-probe case 21 was the xfail this retires. Pins the
  # 40-case probe battery (c01-c35). Six mutants each kill one
  # obligation: hardcoded space, join-then-space-split (the retired
  # `_sh_arr_slice` route), const-lift without the veto, `[@]` on IFS,
  # dense-index slicing, and the retired `[@]`-slice space.
  #
  # PLUS the DENSE-VALUE join (`declare -ia a=(1 2 3)`): `dense_face`
  # takes the densified ELEMENT LIST (value storage keeps no presence
  # marker) rather than `present(slots)`, sharing `join_sep`'s separator
  # invariant (d7), so d1/d2/d3 pin the three measured faces (startup
  # space, empty IFS concatenates, `[@]` always a space), d4 pins that
  # the dense list and the presence list of the same array DIFFER (the
  # value half of the C type confusion that SIGSEGVed: rc 139, fixed
  # 2026-11-04 by converting inline in the renderer), d5 the empty/one/
  # empty-IFS boundaries, d6 the k-1 separator count. Mutant: collapsing
  # the `[@]` arm into the IFS arm fails d3. Verus cannot see C types,
  # and cc does not catch this one either (GCC 13.3 only WARNS,
  # -Wincompatible-pointer-types; measured) — so the type side is the
  # probe battery's runtime diff (ifs-probe 54-54f), stated in the
  # model's SCOPE note.
  #
  # PLUS the PRESENCE MARKER (`{id}_set[]`, 2026-11-04): a fixed dense
  # int array now carries a byte-per-slot marker, so its element list is
  # `present(slots)` again and `dense_marked_face` is PROVABLY the char**
  # face for both faces and any IFS (e4) — nothing dense-specific is left
  # in the join semantics. e1 pins bash's sparse readings (count 2,
  # `7 9`, `${n[1]}` empty), e2 count=popcount vs extent, e3 the key set
  # `0 2`, e5 `unset` removing the element, e6 a real 0 being present
  # (why presence cannot be derived from the value), e7 the retired
  # extent protocol disagreeing on the same array. Mutant: routing
  # `dense_marked_join` back through `densify` fails e1/e4/e7.
  #
  # PLUS the APPEND base (2026-11-04): `arr+=(…)` lands one past the last
  # SET element (`append_base`), which is the extent for a dense array but
  # NOT for one emptied by `unset` (there `_len` is 1 and bash appends at 0).
  # f1 pins the three measured bases, f2 that the extent is not the base,
  # f3 the post-append count. Mutant: `append_base` replaced by
  # `slots.len()` fails f1/f2 (`1 == 0`).
  #
  # PLUS the SLICE WINDOW (`rng_slice` / `take_present`, 2026-11-05): an
  # (off, len) grid over four sparse shapes (476 measured rows) showed the
  # two bounds are of DIFFERENT KINDS — the OFFSET indexes SLOTS (negative
  # counts slots back from last_index+1, out of range is EMPTY, never a
  # clamp) while the LENGTH counts PRESENT ELEMENTS, scanned forward with
  # holes skipped and unspent. The retired `slot_window` (bounded by
  # `b + len` SLOTS) is kept in the model as the transcription of the
  # pre-fix helper, and mw1-mw6 are the measured rows where it and
  # `rng_slice` disagree: `a=(a b c); a[5]=z` `${a[*]:1:3}` = `b c z` (was
  # `b c`), `a[3]=x; a[7]=y` `${a[*]:0:2}` = `x y` (was EMPTY), `: -4:1` =
  # `c` (was `a`, an element-counted offset), `:6` EMPTY, and both faces
  # agreeing under IFS=: . This is the row the model LACKED while the
  # helper shipped — it stated the bounds as one slot window, so nothing
  # there could contradict the code.
  #
  # PLUS the ASSOC and KEY faces (2026-11-05). Three join rules, measured in
  # a ONE-WORD context (an assignment, so echo's own argument joining cannot
  # be mistaken for the expansion's): (a) the assoc VALUE `[*]` face is the
  # shared fold — IFS[0], concatenating on an empty IFS — and `[@]` is a
  # space join even under `IFS=:` (k2/k3); (b) the KEY face reads IFS[0] for
  # both faces and both storages, falling back to a space only for `[@]` on
  # an EMPTY IFS (k1a); (c) an ASSOC slice's positive offset is ONE-BASED —
  # `:0:1` and `:1:1` both take the first element, `:2:1` the second — an
  # offset past the end is EMPTY, a negative one CLAMPS at 0 (`: -9` on three
  # elements is the whole list), the length counts elements, and a negative
  # length errors only for an in-range offset (a1-a6). The retired newline
  # assoc join is kept as `nl_join`, with the proof that 064_07 — which sets
  # `IFS=$'\n'` — passed for the reason the code was wrong.
  #
  # PLUS the `!` FAMILY's COLLAPSE (k1b/k1c/k1d): `${!a[*]}`, `${!a[@]}`,
  # `${!a[*]:o:l}`, `${!a[@]:o:l}` and `${!a[1]}` all lower to
  # `param("slice", "!a", "@", "")` — face, bounds and subscript erased —
  # while bash gives four behaviours (whole join on IFS[0], ERROR for the
  # slice spellings, empty for the single-key one). So NO renderer of that
  # node is exact (k1c, witness = the `[@]` reading against the slice's
  # error) and k1d states the exactness DOMAIN that still holds: the shipped
  # rule is exact for `[@]` under every IFS and for `[*]` whenever IFS is
  # non-empty, leaving the empty-IFS `[*]` row as the erasure's only cost.
  # The fix is a contract change, so it is filed as an OFFER:
  # core-requests/c-20261105-keys-face-collapse.md.
  #
  # COUNT (re-measured 2026-11-10, the pinned binary): the COMMITTED model
  # verifies `73 verified, 0 errors` at `--rlimit 40`, not 104. The 104 was
  # recorded for the §6/§7 extension while it was still IN FLIGHT and never
  # equal to any state in the tree. The entry therefore asserts what the
  # COMMITTED model actually checks, so this gate line reports the truth
  # instead of a target it cannot verify. When the extension lands, its
  # author re-blesses this number WITH the measurement in the same commit —
  # an exact count is the point, so do not round it back up to the old
  # target.
  #
  # WHY THE LINE CAN STILL BE RED ON A WORKING TREE: some other worker's
  # uncommitted `proofs/verus/c_join_ifs.rs` (measured 2026-11-10: 2479 lines,
  # `109 verified, 0 errors`) supersedes the committed 1356-line model, so
  # the entry FAILS with `got 109 expected 73` while the committed model is
  # exactly 73/0. That failure is the gate telling the truth about the tree,
  # not a stale expectation — the owner of the extension re-blesses WITH the
  # commit. Verify the pin itself with
  #   git -C sh2perl show HEAD:proofs/verus/c_join_ifs.rs > /tmp/m.rs
  #   verus --triggers-mode silent --rlimit 40 /tmp/m.rs
  "c_join_ifs.rs:73:40"
  # The C generator's WORD-EXPANSION ORDER (c_backend.rs: `stmt` /
  # `stmt_inner` / `stmt_has_elem_assign` / `snap_elem` / `array_index_read`,
  # plus the `set --` arm's field splitting). THE DENOTATIONAL EXTENSION: a
  # command's word list is a LIST OF FACES expanded LEFT TO RIGHT, each
  # evaluated against the store as it stands at ITS position — bash shows a
  # `${a[i]:=w}` store to every LATER face and to no EARLIER one. MEASURED
  # 2026-11-05: `a=(''); echo "${a[0]}" "${a[0]:=z}"` printed `[z] [z]`
  # (the store's statements are emitted while the LATER word renders, so the
  # argument vector evaluated the inline read after the store); the fix
  # materialises plain element reads into statement temps, so the fold is
  # positional. Two carrier holes the first attempt left red — `printf`
  # folds to `IrStmt::Output` and a shell function's `echo` arrives as
  # `Return(Some(..))` — are proved, not narrated (`m2_narrow_walk`).
  # `set --` also gains the split it was dropping: `set -- $x` with
  # `x='a b'` is TWO positionals (`fields_two`), `x=''` is ZERO
  # (`fields_drop_empty`), `IFS=:; x='a::b'` is THREE with an empty middle
  # (`fields_ifs_colon`, and `m3_one_rule_for_both` proves the whitespace
  # rule is not a substitute). Pinned residual: an unquoted `${a[i]}` carries
  # NO `split` marker (`arrayindex_arrives_unsplit`) — a parser erasure, so no
  # renderer of that IR can split it.
  # §6 generalises that to the QUOTEDNESS bit, measured 2026-11-05 as
  # BYTE-IDENTICAL shIR: `z=""; set -- $z` and `z=""; set -- "$z"` both
  # lower to `["--", Str ""]` while bash counts 0 and 1 words; likewise
  # `x=""; set -- $x a` (1) and `set -- "" a` (2) are one `Str ""` word
  # (`same_ir_for_both_spellings`, `const_fold_is_the_same_erasure`).
  # `no_renderer_of_collapsed_words_is_exact` therefore proves the renderer
  # CANNOT be finished on this IR, and `kept_flag_makes_it_exact` proves the
  # contract change (a quotedness bit on the word node) IS sufficient — so
  # this is an OFFER per PLAN §11, not a C-arm patch. §7 records the LANDED
  # side: the collapse's author was the shared pass (`split_fold` folded on
  # whitespace-freedom ALONE, unsound exactly on the empty value), which now
  # keeps the marker unless the word is provably NON-EMPTY — so the marker IS
  # the quotedness bit and the existing C arms are exact
  # (`fix_is_exact_for_both_spellings`, `fold_is_sound_iff_nonempty`).
  # MEASURED after the fix: `x=""; set -- $x` → 0 words, `x=""; set -- "$x"`
  # → 1, `for w in $e` → 0 iterations; C gate 625/19/7 byte-identical,
  # ./fail 563/563, fail-estree 563/563.
  "c_expand_order.rs:36:40"
  # The C generator's STATIC-`eval` INLINING (c_backend.rs:
  # `static_eval_stmts` + `expand_static_evals`, called from `shir_to_c`
  # BEFORE every analysis). A literal `eval '<text>'` denotes the statements
  # of `<text>`; the pre-pass splices them into the IR so the ONE census
  # (decl inventory, type/lifetime analyses, read routing) sees them.
  # 063_12 emitted `_sh_sset(&result, …)` with `result` undeclared (cc) and
  # read it back as `_sh_env("result")`. The model flattens a program to its
  # in-order leaves tagged by enclosing-eval depth, so `expand` is a
  # per-leaf retag and every fold is a cursor recursion:
  # `expansion_preserves_meaning`/`assigned_invariant` (the rewrite moves
  # nothing), `census_is_exact` + `fixed_census_is_complete` (THE FIX, under
  # `dyn_free`), `opaque_never_over_declares` (the pre-fix census only ever
  # MISSES), `witness_063_12`/`route_var` (the measured before/after),
  # `dyn_eval_not_covered` (the honest scope) and `expand_idempotent`.
  "c_eval_inline.rs:20:40"
  # The C generator's `unset` on a SCALAR (c_backend.rs:
  # `demote_unset_scalars` + `unset_scalar_census`, run from `shir_to_c`
  # after the stringy demotion). bash's variable is a PARTIAL map — `None`
  # (unset) is not `Some("")` — and an INT decl can spell neither: `unset x`
  # emitted NOTHING, so `x=5; unset x` kept answering 5 (`${x:-gone}` → 5,
  # `$((x+1))` → 6, `$x` → 5; all measured 2026-11-04). A scalar the program
  # unsets is demoted to STRING storage, where the state exists. The model
  # calls the identification `quot` and proves which faces survive it
  # (`q_plain`/`q_len`/`q_arith`/`q_colon_default`/`q_colon_plus` — the
  # emptiness-testing ones, i.e. the fix's whole target), which half of the
  # no-colon faces it completes (`q_dash_*_unset`), why the REST is
  # impossible rather than unfinished (`no_face_separates` — no function of
  # the quotient can separate `None` from `Some("")`, while bash's `${x-w}`
  # does; witness `dash_gap_is_the_set_to_empty_case`), the pre-fix
  # divergence on the measured numbers (`pref_int_keeps_the_value`,
  # `pref_int_arith`), and the census itself (`demote_is_a_kind_change`,
  # `demote_hits_the_right_names`, `element_and_flag_are_not_scalar_unsets`).
  # §4 models the census WALK, because the decision is only as good as its
  # input: `demote_unset_scalars` demotes a var that an emptiness face reads
  # and no assignment to which is unconditional, and the face collector was a
  # hand-written `match` over `IrStmt` with a `_ => {}` tail and NO `Output`
  # arm — but `printf '%s' "${x:-}"` is `IrStmt::Output`, not `Expr(Call)`, so
  # the face was invisible and `r=$(echo hi) || { x=$?; }` plus
  # `printf "%s=%s" x "${x:-}"` printed `x=0` where bash prints `x=`
  # (MEASURED 2026-11-05; examples/parse-dollar-paren-or.sh, a corpus FAIL).
  # `narrow_walk_misses_the_output_face` is the bug (the SAME word seen
  # through `echo`, missed through `printf` — a carrier hole, not a semantic
  # one), `full_walk_sees_it_through_every_carrier` the fix (the exhaustive
  # `for_each_stmt_expr`, `_` arm gone so a new variant is a compile error),
  # `plain_read_is_not_a_face` the reason it stays a narrow census, and
  # `exhaustive_walk_is_what_makes_the_demotion_sound` the composition with §3
  # (demoted → exact face; Int-homed → the number `"0"`, which is not bash's
  # empty string).
  # §5 is the OTHER distinction bash makes, on the SAME storage: `-`/`+`/`=`
  # test SET-NESS while `:-`/`:+` test NON-EMPTINESS. MEASURED 2026-11-05:
  # `x=""; ${x-w}` → C `w` / bash ``, `x=""; ${x+w}` → C `` / bash `w`,
  # `unset x; ${x=w}` → C `` and no assignment / bash `w` then `w`. The data
  # is not the obstacle (a heap scalar's NULL IS a presence bit, and the `-`
  # arm already emits `(x ? x : w)`); the OPERATOR is — the parser folds
  # `${x-w}` into `param(":-", "x", "w")`, and `${x=w}` into `param("",
  # "x=w")`, a "variable" named `x=w`. So §5 proves BOTH halves:
  # `presence_renderings_are_exact` (a fix exists, for every state),
  # `emptiness_render_fails_on_set_empty` (the shipped arm is wrong, on the
  # measured inputs) plus `emptiness_is_right_on_the_unset_half` (why it
  # looked right), and then `collapse_loses_the_colon` +
  # `no_renderer_of_the_collapsed_ir_is_exact` — NO renderer of the collapsed
  # IR can be exact, because `${x-w}` and `${x:-w}` are the same input. That
  # made the residual an AST/contract change (a new operator spelling, an
  # OFFER across backends per PLAN §11), not a one-backend patch — and that
  # change LANDED: `every_spelling_is_exact` states the result, all fifteen
  # measured state × face combinations are byte-identical to bash, and
  # `${v=w}` now stores its default.
  # The FOURTH member is `?`: `${v?w}` errors only when v is UNSET while
  # `${v:?w}` also errors on set-to-empty (MEASURED 2026-11-05: `x="";
  # ${x?boom}` prints `[]` and exits 0 in bash; C aborted rc=1 because the
  # spelling had been folded into `:?`). `question_keeps_the_colon` states the
  # pre-fix collapse and the one state where the merged predicates disagree,
  # `question_spelling_is_exact` that the shipped NULL-pointer test IS bash's
  # condition; the arm also gained a `getenv`-presence case for env-only
  # names. All eight measured `?` cases match on stdout and exit status.
  "c_unset_scalar.rs:27:40"
  "c_printf_v.rs:22:40"
  # …plus the ERROR path (the div-by-zero abort, measured 2026-11-05):
  # `u=7; let u=u/0` → bash `[7] rc=1`, the renderer stored 0. The
  # divider is total BY DESIGN (`(r == 0 ? 0 : l/r)` — C would SIGFPE),
  # so the value 0 is a lie only the STORE can repair; the model carries
  # an `Outcome` (Val/Err) and proves the abort leaves the store alone
  # (`error_aborts_the_store`), that the detector is SOUND
  # (`detection_is_sound`) and NOT complete (`detection_is_incomplete` —
  # the pinned runtime-zero gap), that the error and the zero-value cases
  # agree on status 1 (`error_status_is_one`), and that the two sites
  # consult ONE predicate (`both_sites_share_one_predicate`).
  "c_let_scope.rs:38:40"
  # The C generator's FLATTENED SUBSCRIPT (c_backend.rs:
  # `subscript_explicit_arith` / `subscript_arith_inner`
  # / `has_arith_op` / the `collect_assoc_names` census arms / the arith
  # arm of `emit_array_assign` / `dyn_key_c` / `array_index_read`; plus
  # the DSE side, transforms/dead_store_elim.rs:
  # `subscript_read_names` + `arith_read_names`). ONE classifier drives
  # the declaration census and the store arm, so they cannot disagree —
  # the pre-fix pair had two independent predicates and is proved
  # divergent on the measured shapes (`prefix_diverges_on_ident`,
  # `prefix_calls_arith_assoc`). Pins k1-k16 are the measured bash truth
  # table (arith/numeral/dynvar/ident/arith-text/word, the index text, and
  # the assoc key text — explicit form = VALUE, bare form = LITERAL).
  # `subscript_closure` / `dead_needs_no_mention` are the LIVENESS
  # obligation the pre-fix read set broke (`fix_was_necessary`); mutants
  # m1-m3 are the retired behaviours. Measured by
  # `harness/ifs-probe.sh` 59/59b-59m.
  "c_subscript.rs:37:40"
  # The C generator's REDIRECT REORDER + word quoting
  # (c_backend.rs redirect arm + `_sh_word`): the fd-prefix parse round
  # trip, the `'`-splice quoter over the `run`/`esc` state machine
  # (structural `run_one`+`run_concat` chain — `by (compute)` over `run`
  # with a symbolic state diverges, same discipline as c_assoc_array),
  # the dup/close raw arm's quote-freedom, THEOREM `reorder_safe`
  # (`emit_order` preserves the fd table under `safe(rds)`) with
  # `n1_fd0_conflict` proving the side condition necessary (measured
  # 2026-11-01 /tmp/redprobe: bash FROM_FILE vs generated
  # FROM_HEREDOC), and the ps-flip monotonicity. Also carries the
  # `reads0` model fix (Wc|A widened to the mode set `written`
  # consults — `written_frame` was provably false without it).
  # Named mutants m1-m3+, each killing one obligation.
  "c_redirect.rs:46:40"
  # Store-forward sweep (Tier-1): counted-loop append -> indexed store
  # (append_to_store.rs 590 lines). Per-trip + whole-loop induction
  # under the guard-verdict oracles (exactly-one site, empty init, no
  # other write, counted +1 loop, known bound, 1:1, no escapes): each
  # rewritten store at counter k pushes the same value the append
  # would. 7 unit-test pins + multi-element structural refusal +
  # runtime agreement. Mutant (no-other-write dropped) red 18v/2e.
  "append_store.rs:20:40"
  # Store-forward sweep (Tier-1): set[int] -> small/big partitions
  # (split_set.rs 958 lines). isSmallInt routing preserves set
  # semantics: membership agreement (contains_push/insert_contains
  # lemmas) + sorted-join merge agreement. 4 unit-test pins + dedup +
  # runtime agreement. Mutant (gate dropped) red 12v/2e.
  "split_set.rs:14:40"
  # Item 13: echo-return whole pass (echo_return.rs 1654 lines).
  # Statement-sequence/list soundness: accepted body (every path emits
  # exactly one single-arg echo) rewritten to Return(v) + call-site
  # echo(fnValue) preserves outcome bytes and status at statement
  # position, including nested if-arms and loops (loops modelled as
  # silent no-ops, matching the classifier). Rewrite soundness proved
  # over outcome lists with an explicit size measure; 14 pins (12 old
  # + pin_whole_pass_statement_position, pin_nested_if_whole_pass).
  # Mutant row re-measured red.
  "echo_return.rs:65:40"
  # Arith-lowering sweep (Tier-1): let-arg text -> Assign/IncDec
  # arith -> Assign stmt (arith_forms.rs 489 lines). The structured
  # Assign updates the store exactly like the let-exec's evaluation;
  # the compound read-modify-write keeps the old value. 15 unit-test
  # pins. Mutant (x+=E as x=E) red 14v/1e. Fires on ((..))/let
  # shapes (14+ corpus files).
  "arith_forms.rs:15:40"
  # Arith-lowering sweep (Tier-1): init + counter-while + trailing
  # step -> ForInit (counted_while_forinit.rs 547 lines). The ForInit
  # runs the same iteration trace under the guard conjunction
  # (adjacent init, nonzero-literal step both spellings, clean prefix
  # and cond). 7 unit-test pins + trace agreement + nonzero-gate
  # load-bearing. Mutant (zero step accepted) red 12v/1e. Fires
  # 9/563 in-pipeline.
  "counted_while_forinit.rs:17:40"
  # Verdict-analyses sweep (Tier-1): SCC contract over the call graph
  # (scc.rs 450 lines). Reported sets are strongly connected,
  # disjoint, covering, and maximal (no cross-set merge); the
  # condensation is acyclic (echo_return's fixpoint termination).
  # Collect-callees walk as oracle. 6 unit-test pins + pair lemmas.
  # Mutant (merged claim across acyclic edge) red 20v/1e.
  "scc.rs:21:40"
  # Verdict-analyses sweep (Tier-1): must-defined dataflow
  # (used_before_decl.rs 1497 lines). Meet soundness, def transfer,
  # flag soundness, loop-entry fallback. Census/traversal as
  # parameters. 10 pins mirror the 11 unit tests. Mutant (union meet)
  # red 13v/2e.
  "used_before_decl.rs:15:40"
  # Verdict-analyses sweep (Tier-1): mask_threshold soundness
  # (maskable.rs 430 lines). Stated on the analysis's own tree (E/ev,
  # const_value/fold, counter_shape as the linear_parts table,
  # nested_min/skel/mask_threshold): fold preservation, the fold-aware
  # overflow guard, lin/square threshold arithmetic and the nested-mod
  # join, the 64-bit width law (is_pow2 => d = 2^k, k <= 62; mask = %,
  # shift = //) by the div_mod_pow2 bit-vector technique, refusals beside
  # accepted rows, and the three divergences as counterexample theorems.
  # The arbitrary-tree consumer law is CLOSED: counter_shape_bounds (case
  # analysis over E), skel_bounds (const/counter_shape via fold_ev/const_ev)
  # and threshold_bounds (nested_mods recursion through jmin_some) prove
  # mask_threshold(e, d, lo_ok, lt) == Some(t) => 0 <= ev(e, i) <= i64max
  # for every tree. 6 unit-test pins. Mutants: lin_t accepting a negative
  # coefficient (88v/1e), jmin as max (87v/2e), square lt bracket
  # collapsed onto le (87v/2e).
  "maskable.rs:89:200"
  # Verdict-analyses sweep (Tier-1): walk-level correctness of the shipped
  # lifetime access/escape walk: span coverage (min/max touch, no span
  # shrink), escape conservatism, and consumption (liveness/escape) as
  # corollaries. 13 pins mirror 13 of the 14 unit tests (the deterministic
  # sort test is output-only); the model carries the pre-fix witness.
  "lifetime.rs:73:40"
  # Verdict-analyses sweep (Tier-1): seed-table consistency
  # (numstr.rs 1180 lines). Pinned stability, var/position soundness
  # under earned sets, revalidate removal-only. Fixpoint and
  # classifiers as parameters. 6 pins mirror the 10 unit tests.
  # Mutant (verdict needs no justification) red 9v/2e.
  "numstr.rs:11:40"
  # Verdict-analyses sweep (Tier-1): marked ==> all-uses-numeric
  # (numeric_observed.rs 1155 lines). Chain-veto propagation,
  # per-slot contract. Census/fixpoint as parameters. 6 pins mirror
  # the 11 unit tests. Mutant (text-observed marked) red 8v/2e.
  "numeric_observed.rs:10:40"
  # String/cursor sweep (Tier-1): Interpolate -> StrSplice
  # denotation identity (str_splice_fold.rs 372 lines). Fold-gate
  # conjunction as premises; the join-unwrap; the repl middle.
  # 8 unit-test pins + value identity. Mutant (gates dropped) red
  # 9v/2e.
  "str_splice_fold.rs:11:40"
  # String/cursor sweep (Tier-1): grab/strip cursor dynamics
  # (str_chop_cursor.rs 2253 lines). Field identity, strict advance
  # past the delimiter, init-0 default; five read-law premises as
  # oracles. 11 unit-test pins. Mutant (cursor lands on delimiter)
  # red 16v/1e.
  "str_chop_cursor.rs:17:40"
  # Loop-hoist (Tier-1): leading invariant run -> prologue
  # (hoist_loop_invariants.rs 1167 lines). Pointwise store agreement
  # under the five gates; n >= 1 proviso (the proof found a REAL
  # 0-trip soundness hole — prologue runs while the original runs
  # nothing; see BUGS_FOUND.md 7, open). 8 unit-test pins. Mutant
  # (gate without invariant_reads) red 19v/3e.
  "hoist_loop_invariants.rs:30:40"
  # Suites-then-proofs trio (Tier-1): capture-of-pure-function ->
  # direct call (direct_calls.rs 255 lines); statement cat ->
  # ForEachLine (cat_read.rs 171 lines); grep -o shapes ->
  # grepMatches (grep_o.rs 237 lines). Unit suites were written first
  # (4/6/6 green, ed4b3184f). The three models below were RE-AUTHORED
  # on 2026-10-30 after the originals were lost from the working tree
  # with the rest of the sweep files: per-rewrite value models with the
  # purity / no-redefinition premises stated as lemmas (direct_calls,
  # 19), the argv parse + line-stream obligations over the plain and
  # numbered forms (cat_read, 18), and the argv table + match
  # enumeration rename (grep_o, 19). Load-bearing guards are refuted
  # in-file (direct_calls' two premise lemmas; cat_read's argv refusals;
  # grep_o's flag/operand refusals).
  "direct_calls.rs:19:40"
  "cat_read.rs:18:40"
  "grep_o.rs:19:40"
  # Carrier-canonicalization (Tier-1): payload-free Exec in a command
  # carrier -> canonical exec call (exec_call_fold.rs 384 lines).
  # Per-site payload preservation + idempotence; carrier flag as
  # parameter; 4 unit-test pins. Mutant (cleanup refusal dropped)
  # red 7v/1e.
  # PORTED 2026-11-09: the `mod exec_call_fold;` line was the whole gap — it
  # compiles against the current crate and its 4 unit tests pass, so the pins
  # execute and the sync entry now runs. Still NOT registered with any backend
  # (the offer is the marketplace's call), so this proves the pass, not a
  # pipeline that runs it.
  "exec_call_fold.rs:8:40"
  # Part-canonicalization (Tier-1): frozen-literal Expr part -> Lit +
  # adjacent-Lit merge (interp_lit_merge.rs 494 lines). Concat
  # denotation identity via whole-seq cons lemmas; style gate as data;
  # 6 unit-test pins. Mutant (Command style folds) red 23v/1e.
  # PORTED 2026-11-09: same as exec_call_fold — the missing `mod` was the only
  # gap; it compiles and its 7 unit tests pass, so the pins execute. Not
  # registered with any backend.
  "interp_lit_merge.rs:24:40"
  # ForInit-lowering (Tier-1): ForInit -> Block(init + While) with the
  # step spliced before every first-class continue (strip.rs).
  # UNIVERSAL LAW, not pins: strip_preserves_run proves the ForInit and
  # lowered-While combinators compute the same store for every step,
  # body and iteration budget over straight-line steps, with
  # splice_run_agrees as the per-iteration step-agreement invariant and
  # cat_runs as the append law; strip_preserves_lowering lifts it to the
  # Block(init ++ [While]) shape the pass emits. Statement runs are
  # structural (cons-list blocks, no fuel) because a statement budget
  # shared with the loop makes the equality measurably false at small
  # fuel; fuel is the loop's iteration count only. 6 unit-test pins are
  # kept as fidelity witnesses. The model was WRITTEN with a soundness
  # fix for the legacy `Expr(Call("continue"))` shape (leveled continue
  # skipped the step); commit 9928671cd deleted that arm and its unit
  # test, so the model is re-pinned WITHOUT it and the fix claim is
  # withdrawn — see the model's SOURCE DRIFT note. Mutants (measured
  # 2026-11-24 on the 38-obligation file): lowering drops the splice ->
  # 37v/1e inside strip_preserves_run; step spliced after the continue
  # -> 36v/2e in splice_run_agrees; premise deleted from the law ->
  # 37v/1e. Baseline: strip_sync.txt.
  "strip.rs:38:40"
  # echo_fold_output: the `Output` half of echo_fold (constant echo ->
  # IrStmt::Output, with echo_esc as the shared `-e` table). 6 pins, all
  # mapped to the pass's own unit tests; 31 verified.
  "echo_fold_output.rs:31:40"
  # i32_bounds_sync: the LIVE i32 estimator's value law. Replaced the
  # 2026-11-08 transcript (which never compiled) with a real model:
  # bound_range + bound_sound over the estimator's own decision tree,
  # the source's four tests as pins, and four negative-control mutants.
  "i32_bounds_sync.rs:17:40"
  # c_process_subst: the C renderer's temp-file/dup2 routing, proved
  # equivalent to the shIR process-subst lowering (fd-level model).
  # Replaces a stub that was one line of literal `\n` with undefined
  # types and never compiled. 16 verified.
  "c_process_subst.rs:16:40"
  # arith_cmdsub: the py-only `$(( … $(cmd) … ))` lift. `$( … )` inside the
  # arith STRING becomes a Capture argument with an `__sh_acap{i}`
  # placeholder, and the pass REFUSES a text that mentions `__sh_acap` (a
  # user variable of that name would be clobbered). The law is bind_sound
  # with NO freshness premise: for every input it either refuses or
  # preserves the value. Four negative controls; the pre-fix divergence
  # (user `__sh_acap0`, bash 103 vs lowered 10) is proved as
  # mutant_prefix_check_removed_diverges. Nine pins, each the pass's own
  # unit test. 30 verified.
  "arith_cmdsub.rs:30:40"
  # TRY_LOWER_SED — the real `try_lower_sed` decision for `sed ARGS`: the
  # source's literal filter (non-literal arguments are dropped, pinned
  # quirk), the ordered scan for the first qualifying `s/PAT/REP[/FLAGS]`
  # word, `split('/')` with at least two parts, flags from `parts[2]` else
  # empty (extra parts ignored, pinned quirk), and only `g`/`i` flags
  # accepted (empty tail accepted; p, w, N and any digit refused). 13
  # verified.
  # gen_try_lower_sed_spec.py re-derives the decision shapes and order from
  # the source and is run by the GUARDS loop above, so the spec cannot drift.
  "try_lower_sed_spec.rs:13:40"
  # TRY_LOWER_TR — the real `try_lower_tr` decision (`tr ARGS`): literal and
  # single-literal-interpolate arguments, `-d`/`-s` flags, the first two
  # collected words fill from/to (empty words skipped), whole-set classes,
  # owned escapes, ranges a-z/z-a and literal dashes, and the newline
  # fixed-point rule; refuses empty from, delete+squeeze, squeeze with a
  # dash, unknown/mixed classes, unknown or trailing escapes, an escaped set
  # with a dash, non-ASCII endpoints, and a newline map that is not a fixed
  # point. 2 general laws + 34 concrete pins. 47 verified.
  # gen_try_lower_tr_spec.py re-derives the decision shapes and order from
  # the source and is run by the GUARDS loop above, so the spec cannot drift.
  "try_lower_tr_spec.rs:47:40"
  # TRY_LOWER_YES_HEAD — the real `try_lower_yes_head` + `head_count`
  # decision for `yes X | head ARGS`: one exec/builtin yes call with a
  # literal or single-literal-interpolate first word (extra yes args are
  # ignored), head_count over literal head args (`-n`/`-c`, attached `-K`,
  # non-Str skipped), and an offered RepeatStr. Pins `-c` as a line count,
  # negative counts accepted and `-1x` skipped. 15 verified.
  # gen_try_lower_yes_head_spec.py re-extracts the decision shapes and order
  # from the source and is run by the GUARDS loop above.
  "try_lower_yes_head_spec.rs:15:40"
  # TRY_LOWER_FIND_STMT — the real `try_lower_find_stmt` wrapper and its
  # `parse_find_args` parser for a statement-level `find ARGS`: one path,
  # optional `-type f|d`, `-maxdepth N` and one `-name GLOB`; the wrapper
  # passes the accepted fields into `WalkDir` and refuses when the parser
  # refuses. 22 named pins + 6 general laws. 31 verified.
  # gen_try_lower_find_stmt_spec.py re-extracts both functions and checks
  # the shapes, order and every spec/law/pin name; it is run by GUARDS.
  "try_lower_find_stmt_spec.rs:31:40"
  # TRY_NORMALIZE_LET_COND — the real `try_normalize_let_cond` +
  # `let_cond_from_text` decision for `let TEXT` in condition position:
  # exactly [Str("let"), Array([Str(TEXT)])], then parse_arith accepts.
  # The assignment-shaped guard is proved dead (trim removes `=`), so any
  # valid shape accepts iff the parser accepts. 15 verified.
  # gen_try_normalize_let_cond_spec.py re-extracts both functions and
  # emits the registered sync baseline `try_normalize_let_cond_spec_sync.txt`.
  "try_normalize_let_cond_spec.rs:15:40"
  # NORMALIZE_FRONTEND_CONSTRUCTS — the real `normalize_read`, `cond_let`
  # and `wrap_unquoted_vars` helpers inside `normalize_frontend_constructs`:
  # `read VAR` needs an exec/builtin call with one non-dash literal word;
  # `let TEXT` needs the same call shape and `let_cond_from_text` acceptance;
  # `wrap_unquoted_vars` turns bare `getVar` words into `split(getVar)` and
  # reports `changed` iff a bare `getVar` exists (already-wrapped words stay
  # alone). 21 verified.
  # gen_normalize_frontend_constructs_spec.py re-extracts all four functions
  # and the required spec fragments (GUARDS loop).
  "normalize_frontend_constructs_spec.rs:21:40"
  # COLLECT_ARRAY_NAMES — the real array-variable census: DeclareArray,
  # indexed assigns, array/setArray/setArrayAppend RHS shared by every target,
  # setArray/setArrayAppend/readarray/mapfile first Str argument with leading
  # `-` stripped, and recursion into every nested body; membership `census`
  # with a monotone fuel bound. 18 verified.
  # gen_collect_array_names_spec.py re-extracts the statement arms, order and
  # markers (GUARDS loop).
  "collect_array_names_spec.rs:18:40"
  # COLLECT_SCALAR_WRITES — the real `collect_scalar_writes` and
  # `collect_scalar_writes_expr` walker: records plain scalar targets, the For
  # loop variable, and the first Str argument of `assign(...)`; refuses
  # indexed/sigiled targets (names recorded before the refusal stay), dynamic
  # store calls, Arith Assign/IncDec, Capture, Function/Declare/DeclareArray
  # and the wildcard; records names before a later refusal. Soundness: every
  # recorded name is a plain scalar target, a For variable or an `assign` Str.
  # 41 verified. gen_collect_scalar_writes_spec.py re-extracts both functions
  # and the required spec fragments (GUARDS loop).
  "collect_scalar_writes_spec.rs:41:40"
  # STREAMING_LINE_COUNT — the real `streaming_line_count` and
  # `loop_var_read`: refuses unless `ForEachLine` is offered; otherwise builds
  # exactly a three-statement Block (`cnt = 0`, `ForEachLine` with the fresh
  # loop var and guarded/bare `cnt = cnt + 1` body, `Output` counter plus
  # newline); `loop_var_read` is a plain `Var`. 7 verified.
  # gen_streaming_line_count_spec.py re-extracts both functions and the
  # required spec fragments (GUARDS loop).
  "streaming_line_count_spec.rs:7:40"
  # LITERAL_TEXT — the real `literal_text`: accepts a `Str` with its own
  # bytes and a non-empty all-`Lit` `Interpolate` as the concatenation; refuses
  # an empty interpolation, any `Expr` part and every other shape; `all_lit`
  # is exactly "has no `Expr` part". 13 verified.
  # gen_literal_text_spec.py re-extracts the decision arms, order and final
  # fallback (GUARDS loop).
  "literal_text_spec.rs:13:40"
  # APPEND_TRAILING_NEWLINE — the real `append_trailing_newline`: a `Str`
  # gains exactly one newline with its style kept; every other expression is
  # wrapped as `Interpolate [Expr(e), Lit("\n")]`; general law: the rendered
  # output equals the input text followed by one newline. 9 verified.
  # gen_append_trailing_newline_spec.py re-extracts the decision arms and
  # order (GUARDS loop).
  "append_trailing_newline_spec.rs:9:40"
  # PARAM_VAR — the real `param_var` helper: a `Str` name yields the
  # `param("", name)` call; every other shape refuses. The source marks the
  # function `#[allow(dead_code)]` (live callers use `param_var_read`).
  # 5 verified. gen_param_var_spec.py re-extracts the function and anchors
  # (GUARDS loop).
  "param_var_spec.rs:5:40"
  # TRY_LOWER_PARAM_OP — the scalar `param` op decision (`${var,,}`,
  # `${var^^}`, `${var:N:M}`): literal op and variable, non-array base,
  # two non-negative i64 operands, offered CaseTransform/SubStrExtract;
  # extra args ignored; `${var^}` and `${var,}` refuse. 23 verified.
  # gen_try_lower_param_op_spec.py is run by the GUARDS loop.
  "try_lower_param_op_spec.rs:23:40"
  # LOWER_TEXT_CMD — the guard/dispatch matrix for the text commands:
  # cut/sed need a single-line literal, tr/head/tail a trailing newline,
  # grep !stmt_level; wc/xargs/sort/uniq have no guard; unknown refuses.
  # 10 verified. gen_lower_text_cmd_spec.py is run by the GUARDS loop.
  "lower_text_cmd_spec.rs:10:40"
  # TRY_LOWER_CHAIN — multi-stage pipeline folding: <2 refuses, 2 delegates,
  # 3+ keeps intermediate stage allowlist, line_structured from sort/uniq/
  # sed, stmt_level only on the last stage. 23 verified.
  # gen_try_lower_chain_spec.py is run by the GUARDS loop.
  "try_lower_chain_spec.rs:23:40"
  # CAPTURE_TRIM_ONE_NEWLINE — RepeatStr capture fold: literal unit ending
  # in newline, non-negative Int count k, output unit repeated k-1 times
  # plus unit without its final newline (empty for k=0). 8 verified.
  # gen_capture_trim_one_newline_spec.py is run by the GUARDS loop.
  "capture_trim_one_newline_spec.rs:8:40"
  # TRY_LOWER_CAT_PIPE — `cat F | wc -l` / `cat F | cut ...` streaming
  # ForEachLine decisions, with the wc-only offered(ForEachLine) asymmetry.
  # 9 verified. gen_try_lower_cat_pipe_spec.py is run by the GUARDS loop.
  "try_lower_cat_pipe_spec.rs:9:40"
  # EXPAND_TR_SET — the `tr` set decision of the real source: accepts a
  # whole-set class it carries ([:lower:]/[:upper:]/[:digit:]) or a dash-free
  # ASCII string whose escapes decode; refuses a mixed class, an unknown
  # class, an unknown escape, a trailing backslash, an owned escape next to
  # a dash, and a non-ASCII range endpoint. Ranges a-z/z-a are proved as
  # the ascending/descending closed forms. 24 proofs.
  # gen_expand_tr_set_spec.py re-derives the decision and the escape table
  # from the source and is run by the GUARDS loop above.
  "expand_tr_set_spec.rs:24:40"
  # RUN_SPEC — the shared static-run decision: a statement is one literal-head
  # exec/builtin command with representable redirects, not shell text.
  # `accepted_is_representable`: every accepted spec has a literal head, at
  # least one argv word, valid channel codes and never stdout beside stderr;
  # `capture_iff_representable`: the source's four `is_capture` conjuncts are
  # exactly no stdout / no empty word / no stderr-with-file-stdin / no
  # stderr-file-with-stdin; `builtin_head_requires_exec_verdict`: a builtin
  # head needs execable=true, a wholly literal argv and the program-equivalence
  # table. Negative control: dropping the stdout refusal lets a stdout-file
  # capture through. 22 pins, every one of the module's own unit tests. 35 verified.
  "run_spec.rs:35:40"
  # REAL-CODE proof of src/shir_passes/fs_predicate.rs (shipped source via
  # #[path]): parse(flag) is exactly the six mappings and is_binary(p) is true
  # exactly for the three binary predicates.
  "fs_predicate_real.rs:3:40"
  # REAL-CODE proof of src/shir_passes/param_default.rs (shipped source via
  # #[path]): parse(text) exact accepted/refusal contract, including the
  # HomeDir rule before the tilde refusal; 29 verified.
  "param_default_real.rs:29:40"
  # REAL-CODE proof of src/shir_passes/trap_exit.rs (shipped source via
  # #[path]): parse_exit_handler exact accepted/refusal contract for the
  # echo/rm step table and the scan refusal rules; 44 verified.
  "trap_exit_real.rs:29:40"
  # REAL-CODE proof of src/shir_passes/glob_match.rs (shipped source via
  # #[path]): fnmatch_equivalent/can_lower/changes_shopt_in/program_changes_shopt; 4 verified.
  "glob_match_real.rs:4:40"
  # REAL-CODE proof of src/shir_passes/run_spec.rs (shipped source via
  # #[path]): is_rewritten_word, literal_words, head/literal/is_capture and
  # execable_builtin exact contracts, plus pure shape specs/pins for a
  # pipeline stage, compound body, 2>/2>> file redirect, refused dup fds,
  # non-literal argv word and bash-builtin head; 53 verified.
  "run_spec_real.rs:50:40"
  # Text->Int loop lift (Tier-1): a `for` over a LITERAL list of canonical
  # decimal strings, when the variable carries an INT verdict and the body
  # never reads it as text. THE LAW is a binding-agreement theorem —
  # `lift_sound`: for every canonical element, every integer equal to its
  # value, and every body with no text-read of the variable,
  # eval(body, var := Text(s)) == eval(body, var := Int(k)). The model
  # carries BOTH views of a value (`num` + `txt`) so the guard is
  # load-bearing rather than decorative: under a text read the `txt` view is
  # the original spelling `s` on one side and `render(canonical_value(s))` on
  # the other; arithmetically the two collapse, and that collapse is the
  # theorem. Plus a whole-list gate (`lift_iter_ok`: verdict AND every
  # element canonical) and 12 pins (9 mapped, 3 UNMIRRORED — "0"/""/
  # non-digit spellings have no isolating test; `pin_lift_keeps_value_live`
  # is generated and executed). Mutants (measured 2026-12-16 on the
  # 23-obligation file): body guard dropped from the law -> 22v/1e,
  # precondition at the `stmt_agrees` call INSIDE `lift_sound`; guard
  # DEFINITION widened (a bare Var not a text read) -> 21v/2e in
  # `eval_agrees` + `pin_text_read_blocks`; `is_canonical` dropped from the
  # law -> 22v/1e inside `lift_sound`; leading zeros accepted -> 20v/3e,
  # caught by the pins (numerically "007" == 7, so the law alone does not
  # see it — see the model header). Baseline: loop_int_lift_sync.txt.
  "loop_int_lift.rs:23:40"
  "status_reads.rs:28:40"
  # Cluster G* (Tier-1): the Perl-emission quoting law
  # (shir_native_perl_emit.rs 35 obligations). `perl -e CODE ARGS...` emits
  # `@ARGV = (perl_quote(w), ...)` and the CODE verbatim. The round trip for
  # every word, the list order/count, the print-prefix table and its
  # conservative refusal, the `$?`-crossing law, the escaping law (no live `$`
  # in every emitted body), and the `-ne` fold's byte law (blank lines kept,
  # chomp vs plain, unterminated last record). 7 model-level pins; mutant rows red.
  "shir_native_perl_emit.rs:35:40"
  # uae_terminators: the ForInit arm has BOTH executed witnesses now
  # (`pin_trunc_forinit`: a const-true `for ((;;))` with a live tail, run
  # through the real transform; `pin_escapable_forinit_keeps_the_tail`: the
  # same loop with a `break`, which keeps the tail), 33 obligations, 12 pins.
  "uae_terminators.rs:33:40"
  # Arith-recovery (Tier-1): structured-Arith counted-while -> ForInit
  # (counted_arith_forinit.rs 383 lines). Trace identity; three +1
  # step spellings + Arith-cond gates; 6 unit-test pins. Mutant
  # (accepting +2) red 9v/3e.
  "counted_arith_forinit.rs:12:40"
  # Element-forward: single-def element load -> forwarded reads. RETIRED
  # 2026-11-09 — see RETIRED_MODELS below. Its target could not be ported:
  # `src/transforms/arr_load_fwd.rs` imported `super::READ_ONLY_CALLS` and
  # `string_accumulator::{callee_write_sets, Cw}`, none of which exist
  # anywhere outside that file, and called four helpers the crate has since
  # made private; declaring the module did not compile (E0432/E0603). The
  # source file is deleted and the model is kept as a superseded-design
  # record, verified but counted outside every total (same as `interval.rs`).
  # Temp-isolation (Tier-1): single-use pure temp -> inlined use
  # (isolate_accumulate.rs 833 lines). Substitution agreement; 9
  # unit-test pins (8 mapped, 1 UNMIRRORED). Mutant (inline_ok guard
  # && -> ||) red 25v/4e.
  "isolate_accumulate.rs:29:40"
  # Method lowerings (Tier-1): shared `getVar(N).abs()` -> ternary and
  # statement `getVar/arrayItems(N).reverse()` -> setVar(N, arrayItems(N).reverse())
  # (method_lowerings.rs, 12 refusal/acceptance pins, all UNMIRRORED by
  # design — no unit suite in the source). Value/store soundness laws;
  # mutant (abs sign swap) red.
  "method_lowerings.rs:29:40"
  # Lane-verdict (Tier-1): lane-nest classification soundness
  # (lane_private.rs 500 lines). Dominating-defs + tail + acc-clean;
  # 9 unit-test pins. Mutant (uninit write admitted) red 10v/2e.
  "lane_private.rs:62:40"
  # Footprint-verdict (Tier-1): RuntimeFootprint walk soundness
  # (shir_passes/analysis.rs, full walker, no fuel). The model separates
  # the walker from an independent runtime-free fragment and covers every
  # live stmt/expr/arith arm, the 15-name pure-call table, the Output fd
  # target and the fail-closed arms; footprint_complete proves
  # walk == !fragment and footprint_sound the false => fragment licence.
  # 8 pins, all MAPPED and executed. Mutant row drop_negation 0v/2e.
  "analysis.rs:54:40"
  # Loop-hoist (Tier-1): leading maximal pure-invariant run ->
  # prologue (loop_opt.rs 1294 lines). Whole-loop induction,
  # pointwise agreement (n >= 1); twin of the proved
  # transforms/hoist_loop_invariants. 8 pins mirror the 7 unit
  # tests (8/8 PASS live). Mutant (invariant_reads dropped) red
  # 20v/1e. DEAD CODE: no pipeline caller (0/563 in-pipeline).
  "loop_opt.rs:21:40"
  # Goto-restructure (Tier-1 carve-out): per-shape structural
  # identities (restructure.rs 1372 lines). Span/branch/dead/skip/
  # flag-order sequence identities + jump elimination; full
  # run-preservation is Tier-3 (out of scope). 7 pins mirror 7 of
  # 8 unit tests (7/7 PASS live). Mutant (spurious skip flag) red
  # 19v/1e.
  "restructure.rs:20:40"
  # Optimize-delta (Tier-1): DCE census shapes + decl-guard +
  # const_prop gate + drop theorem (optimize.rs 2727 lines).
  # Unmarked-in-later implies unread-everywhere; fold/DCE/subst
  # cores not remodelled (proved elsewhere). 11 pins mirror 9 of
  # 12 tests (11/11 PASS live). Mutant (IFS dropped from [*]) red
  # 16v/1e.
  "optimize.rs:17:40"
  "shir_native_chain.rs:21:40"
  "shir_native_echo.rs:26:40"
  "shir_native_cond.rs:10:40"
  "shir_native_status_folds.rs:72:40"
  "shir_native_redirect.rs:21:40"
  "shir_native_quoting.rs:19:40"
  "shir_native_herestring.rs:20:40"
  "shir_native_files_invariant.rs:38:40"
  "shir_native_test_render.rs:15:40"
  "shir_native_while_multi.rs:9:40"
  "shir_native_find_ls.rs:18:40"
  "shir_native_constant_pipeline.rs:16:40"
  "shir_native_command_v.rs:19:40"
  "shir_native_command_noop_cond.rs:25:40"
  "shir_native_f1.rs:74:40"
  # Tier-1: type-query (transforms/type_query.rs) -- `type NAME...` is
  # answered from the program's functions and the 58-entry true-builtin
  # table, or refused. Proves the rewrite preserves the queried names and
  # their ORDER (so `type f | head -1` reports f), that every emitted line
  # has an answer (all_classified premise), and that a mixed known/unknown
  # list is refused WHOLE (no partial answer that would swallow bash's
  # not-found line). The table itself is MEASURED Rust-side
  # (`builtin_table_matches_compgen` asserts it equals `compgen -A builtin`
  # on the running bash — 61 names; that is how `.`, `:`, `break` were found
  # missing from the recited 58 — and
  # `builtin_table_excludes_externals_and_has_no_copies` keeps dedup and
  # `ls`/`head` absent), since the model takes it as a parameter.
  "type_query.rs:17:40"
  # Terminator-binop (Tier-1): `break || exit 1` — a control call as the
  # LEFT operand of `&&`/`||` transfers control, so the right operand is
  # dead at statement position. bin_control_dead proves the BinOp
  # statement and the bare control call run identically (trace, status,
  # abort flag) for EITHER operator, ANY rhs, and ANY status the call
  # reports -- the operator is never consulted; the fold is thus
  # independent of `break 99`/`exit 3`/`return 2` statuses (measured:
  # `break 99` reports 0, `exit 3 && echo` never echoes). fold_list_sound
  # lifts it over a statement list; the transform's body recursion is
  # that theorem instantiated per body (a body is just another list).
  # capture_and_fold_unsound is the REFUSAL: inside `$( )` a control word
  # is the subshell's business and the RHS DOES run --
  # `x=$(break && echo RHS)` captures RHS (measured) -- so folding in
  # expression position would drop output; that is why only a
  # statement-position BinOp folds. Pins mirror 6 of the source's 7 unit
  # tests (the 7th, loop-body recursion, is the per-list instantiation).
  # Mutants red: a control call returning normally (5 errors) and the
  # subshell flag ignored (1 error); restored at 19 verified, 0 errors.
  # NOTE: the transform is PARKED -- `terminator_binop` has no `pub mod`
  # line in src/transforms.rs, so this proves a rule in the tree that
  # currently changes no emitted byte (the loop_opt `DEAD CODE` class).
  "terminator_binop.rs:19:40"
  # PERL renderer escaping — the FIRST model of `src/perl_backend.rs`, the
  # one backend that had no proof coverage. `Render::perl_str` is the single
  # funnel every literal `Str` passes through into a Perl DOUBLE-QUOTED
  # context, and Perl interpolates `$`/`@` and eats `\\`, so an escape arm
  # that is wrong silently emits a DIFFERENT string (this session's `${x}`
  # splice class). Proves, for EVERY string, that the decoder (Perl's
  # double-quote parser, written as a one-character-per-step state machine so
  # termination is structural) evaluates `perl_str(s)` back to exactly `s`;
  # the per-character lemmas (`esc_char_step`, `hex_walk`) are what make the
  # concatenation argument — each `esc_char(c)` is self-delimiting, so the
  # parser resumes on the next character's boundary. Negative controls keep it
  # non-vacuous: `dollar_is_load_bearing` (drop the `$` arm and the dollar
  # stays bare), `env_dependence_is_the_hazard` and
  # `braced_substitution_is_the_same_hazard` (bare `$x`/`${x}` makes the value
  # environment-dependent, i.e. no longer a literal), and
  # `slash_is_load_bearing` (drop the `\\` arm and
  # `\<n>` re-parses as a newline). CONSUMER, not a sync baseline: the Rust
  # test `perl_backend::escaping_tests` runs the REAL perl over 169 literals
  # (every ASCII code point + the `${x}`/`@ARGV`/backslash/quote shapes) and
  # compares the byte-exact result, and a second test proves the harness SEES
  # interpolation by showing the naively-wrapped literal does not round-trip.
  # No `*_sync.txt` baseline: the differential test is the tie to the source.
  # Mutants, measured on copies and each red: drop the `$` arm 15v/2e, drop
  # the `\\` arm 15v/2e, raw control char instead of `\x{h}` 16v/1e, and a
  # DECODER mutant (closing-quote arm emits a quote) 15v/2e.
  "perl_str_escape.rs:17:40"
  # word_boundary: the PARSER's word-boundary rule, in service of the AST
  # gate's `$$` distinguishability case (`echo x $$` must not parse like
  # `echo x$$` — bash prints `x 1234` vs `x1234`). Reduced to the two
  # mechanisms words.rs actually uses: G1 whitespace tokens are never
  # consumed by the combine loop, G2 `merge_contiguous_quoted_fragments`
  # requires byte-adjacency (`next_start == prev_end`). Proves one word vs
  # two for the two sources, plus each mechanism separately
  # (`lemma_whitespace_ends_the_word`, `lemma_gap_ends_the_word`) and that
  # the merge keeps the word's text (`x` + the pid) instead of dropping or
  # duplicating it. Controls are proved FACTS about the mutant rules:
  # remove G1 (`starts_word_nows`) and both sources yield one word; restore
  # the old "always cut `$$` off" rule (`starts_word_bug`) and both yield
  # two — indistinguishable either way. Mutants measured on copies: drop G1
  # fails `spaced_is_two_words` (1v1e at the claim), always-split fails
  # `glued_is_one_word` (1v1e). Tie to the source: the Rust test
  # `parser::words::word_boundary_tests` pins the same counts on the live
  # AST, and check_ast.pl's `ast_dollardollar_*` / `beh_dollardollar_*`
  # cases are the end-to-end falsifier. No `*_sync.txt` baseline.
  "word_boundary.rs:14:40"
  # STRAY RESERVED WORD — a command whose NAME is a bare `)` / `}` is a bash
  # PARSE error. The parser recovers it as an ordinary command, so every
  # backend used to EXECUTE it (status 127, tail still running). Pass-level
  # theorem `lower_matches_bash`: for every program and fuel, the lowered
  # program (prefix + Warn + Exit 2) has exactly bash's behaviour — prefix
  # trace, status 2, no tail. `gap_witness` keeps the pre-fix IR semantics
  # (127, tail ran) as the falsifier, so the model is not "the pass agrees
  # with the pass". The mutant that keeps the tail is red on the two
  # truncation obligations (12v/2e) but NOT on execution equivalence: exit
  # after the abort stops the tail anyway, so truncation is a code-size
  # claim and is recorded as one. 4 pins mirror the source's 3 tests (+ the
  # `}` token).
  "stray_reserved_word.rs:14:40"
  # MERGE INIT ASSIGNMENTS — pass-level UPGRADE of elim_trio's (c): there the
  # purity/self-read gates were PARAMETERS; here the guards are structure of
  # `lower`, and `lower_sound` quantifies over every program and store.
  # Dropping `!reads` goes 14v/1e and dropping the name check 13v/2e, so the
  # shipped guards are load-bearing; the reads and adjacency witnesses stay
  # as obligations (a non-adjacent pair would be observable, hence refused).
  # Scope in-file: the pair shape only (no indices/asm shapes); nested-body
  # recursion is the same local step at each depth.
  "merge_init_assignments.rs:15:40"
  # DEFINED-OR HOIST (shIR pass) — `x = ${a:-b}` with a side-effecting subject
  # becomes `t = a; x = ${t:-b}`, so the subject is evaluated ONCE like bash's
  # `${a:-b}` instead of twice by a naive renderer. Proves the hoisted pair
  # writes the same `x` and performs the same evaluation count as bash's
  # one-shot form (`hoist_matches_bash`), with the temp as the only extra
  # binding (its value stated, not hidden); `naive_renderer_is_the_bug` keeps
  # the double evaluation as an obligation. Mutant binding the temp to 0:
  # 7v/2e. Scope in-file: freshness of the temp is a HYPOTHESIS (a user
  # variable named `__sh2_dor_0` could collide — recorded, not proved away).
  "definedor_hoist.rs:9:40"
  # INLINE PURE FNS — `fnCall("f", a)` for a single-expression pure leaf `f`
  # becomes the body with `getVar("N")` substituted by argument N. Proves the
  # rewrite preserves value + effect count under the pass's purity check PLUS
  # the read-disjointness it does not check; `capture_witness` keeps the
  # hazard (a body that writes a name the argument reads) as an obligation,
  # and `double_effect_witness` keeps the impure-argument double run. Mutants:
  # off-by-one substitution 10v/5e, dropping purity 14v/1e. The pass is not
  # registered in `transforms::all()` (parked offer).
  "inline_pure_fns.rs:15:40"
  # CAT HEREDOC — a statement-position `cat <<EOF` with a literal body
  # becomes an `Output` of the body's bytes. `lift_matches_bash` proves the
  # emitted bytes equal bash's for every environment whenever the pass fires
  # (including the interpolating-but-expansion-free case); the guards are
  # pinned (fd 0, one redirect, `heredoc` not `heredoc-tabs`, no operands) and
  # the expansion refusal keeps its witness (`$x` would be printed raw where
  # bash expands it). Mutants: drop the expansion guard 10v/3e, drop the mode
  # check 12v/1e.
  "cat_heredoc.rs:13:40"
  # BUILTIN LIFT — `exec("cmd", args)` → `builtin("cmd", args)` for the
  # shared namespace table. Soundness (`lift_preserves`) holds precisely
  # because only table names are lifted: off-table lifting is red (9v/3e),
  # and completeness (`lift_reaches_every_position`) is the missed-recursion-
  # arm class (forget `Nested`: 11v/1e). The runtime half — a table name's
  # native op matches the external binary — is the namespace contract, stated
  # as a model assumption, not proved here.
  "builtin_lift.rs:12:40"
  # TYPESET_ATTRS — `typeset -i n` / `-l s` are LIVE attributes, so later
  # assignments to that name are coerced. `rewrite_matches_bash` is the law:
  # the emitted `int(arith(TEXT))` / `lc` / folded literal stores exactly what
  # bash stores under the same attribute, for every attribute and text —
  # including `-il` (bash coerces to the integer FIRST, then case-folds) and
  # the non-numeric case (both sides read 0). `octal_fold_is_wrong` keeps the
  # refusal load-bearing: `042` is 34 in bash, 42 under a naive decimal fold.
  # Ordering, `-lu`, `-r` and expanded-RHS refusals are pinned. Mutants:
  # order-ignoring attrs_at 28v/1e, IL folded the wrong way 28v/1e,
  # no-attribute coercion 27v/2e, leading-zero acceptance rejected at
  # simplification (`42 == 34`). Runtime contracts (arith/lc/uc agreeing with
  # bash, per locale) are stated assumptions, not proved here.
  "typeset_attrs.rs:29:40"
  # CAPTURE NODE FOLD — `Call{"capture",[Arrow]}` → `Capture{..}` in value
  # position. `fold_preserves_output` is the carrier law (same substitution
  # bytes for every expression, conditional on the backends' two arms agreeing
  # — stated as the carrier contract); `words_position_fold_would_glue` is the
  # load-bearing refusal, because bash splits a `$( )` result in WORD position
  # and the node does not (2 arguments vs 1 for "a b"); a `$?`-reading body
  # keeps the call spelling, and `fold_leaves_no_foldable_call` is the
  # completeness claim over every expression position. Mutants: fold the word
  # spelling 18v/2e, drop the `$?` guard 18v/2e, drop the Arrow guard 18v/2e,
  # miss a Cat child 17v/3e; treating the node as splitting is rejected at
  # simplification.
  "capture_node_fold.rs:20:40"
  # FBDEV_GPU_ELIM — `Op(v); Op(v)` (consecutive, exact: device+verb+slot+
  # payload all equal) collapses to one write. `elim_preserves_visible` is the
  # law: the states the program OBSERVES (every read + the final state) are
  # unchanged. The guard is load-bearing and measured:
  # `non_consecutive_duplicate_is_load_bearing` shows `Op(1); Op(2); Op(1)`
  # reads 1 under the pass and 2 under "drop every repeated write". Mutants:
  # naive dedupe 13v/8e, identity-ignoring dedupe 19v/2e, identity pass 17v/4e.
  # Hypotheses in-file: observers are reads + final state, one flat list
  # (nesting is the same function per body), reachability/registration and the
  # 0/552 corpus coverage are not correctness claims.
  "fbdev_gpu_elim.rs:21:40"
  # FRONTEND_CAPTURE_FOLD (shIR) — a frontend's `capture(echo WORD)` call /
  # `Capture{native:false}` folds to the literal the substitution yields.
  # `fold_preserves_value` is the law (same bytes for EVERY expression and
  # environment); the two bash facts that make it true are pinned:
  # command substitution STRIPS trailing newlines (`$(echo hello)` is `hello`,
  # so folding to the printed `hello\n` is red: 14v/4e), and `echo -n`
  # prints no newline (folding it with the plain-echo verdict is red: 17v/1e).
  # A runtime word (`$(echo $x)`) must stay a capture: folding it is red
  # (15v/3e), an identity pass is red (15v/3e). Completeness + idempotence
  # are separate obligations so the identity can never satisfy the law.
  "frontend_capture_fold.rs:18:40"
  # SPLIT_FOLD (shIR) — `split[e]` -> `e` when e is provably whitespace-free
  # AND provably non-empty. `fold_preserves_fields` is the law: the word list
  # (and the carried text) is unchanged, for every expression and environment.
  # Both halves of the licence are pinned by going red: whitespace-freedom
  # alone folds an EMPTY value, which bash reads as zero words (36v/5e — the
  # measured 2026-11-05 bug), and non-emptiness alone folds a spaced value
  # (38v/3e). An identity pass is 33v/8e; folding on either half is 34v/7e.
  # The custom-IFS gate and the element-position carve-out are modelled as
  # their own gates and pinned.
  "split_fold.rs:41:40"
  # FRONTEND_INT_LIFT (shIR) — a definition `Str("42")` of an A2-Int-typed,
  # singly-written name becomes `Int(42)`, and a literal `+ - *` tree with an
  # exact in-range value becomes an `Int` literal.
  # `fold_preserves_text` is the value law; `lift_preserves_text` adds the
  # SCOPE (int-typed name, exactly one write, only the two definition shapes —
  # every other statement is not even walked).
  # Content, all pinned red: the spelling must be CANONICAL (a permissive
  # parser folding "07" would change the text: 31v/2e), arithmetic is exact
  # only inside i64 (a wrapping evaluator writes a different integer for
  # i64::MAX+1: 28v/5e), and a runtime-valued tree cannot be folded (treating
  # the name as 0 is 31v/2e). An identity pass is 27v/6e.
  "frontend_int_lift.rs:33:40"
  # SCOPED_HOIST (shIR) — a main-scope name that is written once, before every
  # read, and read only in that scope is stored in a main-scope `let` instead
  # of a global cell (the IR stops carrying `Var` reads through `__SHV_`).
  # `hoist_preserves_output` is the law for EVERY event sequence: the bytes the
  # program prints under the chosen home equal the bytes it prints under the
  # global cell, with `bindable` — whether the renderer emits the `let` — a
  # PARAMETER, not a hypothesis on the shape. The census is the content and
  # every arm is pinned red: a read in another scope (19v/2e), an env read
  # (19v/2e), a second write (19v/2e), a dynamic store (19v/2e), a read before
  # the assignment (17v/4e), a self-referential RHS (18v/3e), a word-text-only
  # condition read (16v/5e), and an identity pass (17v/4e).
  "scoped_hoist.rs:21:40"
  # SPLIT_INPLACE (shIR) — the C renderer may tokenize the source variable's
  # OWN buffer instead of copying it, when a census licenses it.
  # `split_in_place_preserves_output` is the law for EVERY event sequence:
  # `go(evs, inplace_ok(evs), …) == go(evs, false, …)`, with the verdict
  # computed FROM the sequence (no antecedent on the shape). The census is the
  # content and every arm is pinned by a witness with its two traces, then
  # measured red: a body read (26v/3e), a body store (26v/3e), a later read
  # (26v/3e), a later wild statement (26v/3e), an export (26v/3e), a function
  # mention (26v/3e), a later store that outlives a word read (26v/3e), the
  # buffer-ownership rule (28v/1e), an identity pass (27v/2e) and a
  # flag-everything pass (17v/12e).
  "split_inplace.rs:29:40"
  # LOOP_RETURN_LIFT — `echo "$v"; return` inside a loop becomes
  # `ret="$v"; flag=1; break` plus a post-loop
  # `if (( flag == 1 )); then echo "$ret"; else <post>; fi`.
  # `the_lift_preserves_the_observable` is the law for EVERY iteration
  # sequence, post-loop body, trailing body and placement:
  # `go(in_function, it, post, tail, census(in_function, tail))
  #  == go(in_function, it, post, tail, false)`, with the census computed FROM
  # the placement (`in_function && tail.len() == 0`) — a top-level or non-tail
  # loop takes both sides unchanged. One obligation per load-bearing rule:
  # `captures_the_matching_iteration` (the value is the FIRST matching
  # iteration's, captured at the echo point; re-reading the loop variable
  # after the break reads the NEXT element) and `stops_at_the_first_match`
  # (the flag is set exactly when an iteration matched, and the run stops).
  # Measured red: identity/no-lift (20v/2e), drop tail==0 (17v/5e), drop
  # in_function (19v/3e), accept everything (15v/7e), drop the flag/break stop
  # rule (16v/6e), keep iterating with the first capture (20v/2e, the stop
  # pin), capture the next element (17v/5e), drop the post arm (18v/4e).
  "loop_return_lift.rs:22:40"
  # STRING_ACCUMULATOR — `v="$v$seg"` in a loop becomes a chunk array plus
  # ONE post-loop `concatItems` (estree), and a length mirror in C.
  # `string_accumulator_preserves_output` is the law for EVERY statement
  # trace: `go(evs, acc_ok(evs)) == go(evs, false)`, with the verdict
  # computed FROM the trace (no antecedent on the shape). Every arm is
  # pinned, then measured red: identity (20v/2e), a stale read (19v/3e, the
  # agreement lemma itself), an unrewritable append (19v/3e), a non-literal
  # init (19v/3e), dropping has_append (21v/1e), flag-everything (16v/6e),
  # dropping the seed (18v/4e) and joining by the stale value (17v/5e).
  "string_accumulator.rs:22:40"
  # SYNC_OK_LOOPS — an analysis-only pass whose two verdicts change only the
  # YIELD CADENCE of a loop: `sync_ok` runs it as one sync chunk, `batch_ok`
  # runs it in chunks of BATCH (1024). `chunked_emission_preserves_order` is
  # the law for EVERY body, iteration count and checkpoint factor k >= 1:
  # `batch(b, 0, n, k) == eager(b, 0, n)` (k = 1 is the per-iteration await,
  # k = BATCH the checkpointed form, k >= n one chunk), so all three
  # strategies emit identical bytes. The census claims are separate
  # obligations: finiteness (`sync_ok ==> finite`), the budget
  # (`cheap ==> n * per_iter <= 200ms`, with the per-iteration overhead term),
  # sync-executability of a chunk and the power-of-two checkpoint factor.
  # Measured red: identity (21v/3e), flag-everything (18v/6e), no finiteness
  # (21v/3e), a Spins loop called finite (22v/2e), no budget check (19v/5e),
  # budget x1000 (20v/4e), no per-iteration overhead (21v/3e), batch without
  # sync-executability (21v/3e), BATCH 1024 -> 1000 (22v/2e).
  "sync_ok_loops.rs:39:40"
  # FUSE_FILL_CONSUME — `a[i]=F` in one loop, then `s+=a[i]` in a second loop:
  # the consumer evaluates F directly and the array disappears.
  # `the_fusion_preserves_the_observable` is the law for EVERY fill/consumer
  # trace: `go(t, census(t)) == go(t, false)`, with the six census conjuncts
  # computed FROM the trace (`all_stored`, `affine_fill` — the store index IS
  # the counter, `affine_read`, `same_header`, `stable` — no gap write touches
  # a free name of F, `alone` — no other array use). One obligation per rule:
  # `the_read_value_is_preserved`, `a_stored_value_is_the_expression_at_its_
  # iteration`, `the_gap_does_not_change_the_expression`. Measured red, no
  # `E0xxx`, each naming a rule: identity/no-fuse 1e, drop all_stored 4e,
  # affine_fill 5e, affine_read 4e, same_header 4e, stable 4e, alone 3e,
  # accept-everything 6e, `arr_at` ignoring stores 1e, `apply` ignoring the gap
  # 1e, forwarding at the fill-time counter 1e.
  "fuse_fill_consume.rs:37:40"
  # TEXT_OPS_PLANNER — `echo TEXT | wc -l` becomes a direct count, with the
  # composition the backend manifest selects (RegCount on regex backends,
  # ArrayLen(Split) on C). `the_rewrite_preserves_the_count` covers every
  # text, recognizer verdict and manifest: the printed count equals bash's
  # `newlines(TEXT) + 1`. `regex_candidate_counts_the_line` and
  # `split_candidate_counts_the_line` are one obligation per composition;
  # the pre-fix counts are pinned (one short for every word on RegCount, one
  # short only for the empty word on Split). Measured red, no `E0xxx`:
  # drop the terminator 3e, count it twice 3e, the pre-fix empty split 3e,
  # split newlines+2 3e, split forgets the field 3e, count byte 97 1e,
  # spec reverted to the pre-fix meaning 5e, split reuses the regex
  # composition 3e, the pre-fix pin loosened 1e.
  "text_ops_planner.rs:11:40"
  # Restored entries from the pre-rollback gate (counts from the full gate log).
  "affix_strip_fold.rs:52:40"
  "bc_float_clean.rs:32:40"
  "grep_literal_fold.rs:37:40"
  "pipeline_compose.rs:54:40"
  "refusal_identity.rs:15:40"
  "shir_native_pipelines.rs:211:40"
  "status_reads_traversal.rs:70:40"
  "text_capture_fold.rs:43:40"
  # Real-code proofs added 2026-12-29 (shipped source included via #[path]).
  "const_str_cmp_fold_real.rs:13:40"
  "not_identity_real.rs:14:40"
  "arith_identity_real.rs:11:40"
  "seq_range_for_real.rs:13:40"
  "escape_classes_real.rs:14:40"
  "else_if_flatten_real.rs:15:40"
  "scc_real.rs:7:40"
  "split_fold_real.rs:27:40"
  "split_set_real.rs:42:40"
  "str_splice_fold_real.rs:19:40"
  "status_reads_real.rs:11:40"
  "case_lowering_real.rs:19:40"
  "lifetime_real.rs:9:40"
  "numstr_real.rs:13:40"
  "numeric_observed_real.rs:24:40"
  "used_before_decl_real.rs:20:40"
  "f32_narrow_real.rs:25:40"
  "function_purity_real.rs:9:40"
  "scoped_hoist_real.rs:18:40"
  "split_inplace_real.rs:23:40"
  "strip_real.rs:6:40"
  "type_query_real.rs:8:40"
  "text_filter_lift_real.rs:12:40"
  "string_accumulator_real.rs:17:40"
  # BAD_SUBSTITUTION — the bad-substitution verdict (`slice_is_refused`):
  # a `!`-prefixed name word with more than one character is refused;
  # the `!a[@]` variant is a different arm. The predicate is unfolded
  # over `Seq<char>` (a string is its chars). 3 verified.
  "bad_substitution.rs:3:40"
  # ARITH_TEXT — the `${#name}` expansion's word-char scan
  # (all_word over `Seq<char>`): a candidate name is a run of
  # ASCII alnum / `_` chars. 3 verified.
  "arith_text.rs:3:40"
  # SHIR_NATIVE_ORACLE — the hex-decode validity predicate
  # (all_hex over `Seq<char>`): every character of the input is
  # a hex digit (0-9, a-f, A-F). 3 verified.
  "shir_native_oracle.rs:3:40"
  # FRONTEND_TYPES — the int_literal parse decision (int_literal_ok
  # over `Seq<char>`): non-empty, all digits, or '-' followed by
  # only digits. 2 verified.
  "frontend_types.rs:2:40"
  # PY_GLOBALS — the leading_spaces predicate (leading_spaces
  # over `Seq<char>`): count of leading ' ' chars. 3 verified.
  "py_globals.rs:3:40"
)

BRIDGE_MODELS=(
  "bridge_trunc_strip.rs:161:40"
  "bridge_pipeline_all.rs:60:40"
)

# RETIRED models: VERIFIED, never counted. `interval.rs` / `i32_bounds_exec.rs`
# model `arith_bounds`, which never landed (the live estimator is
# `arith_abs_bound`, proved in Isabelle), so their green obligations are
# evidence about a superseded design, not Tier-1 evidence — hence the separate
# list. They are still checked: a missing file or a drifted count is a FAIL,
# because removing or reshaping a retired artifact has to be a deliberate edit
# here rather than silent rot (the same failure mode as an absent model).
RETIRED_MODELS=(
  "interval.rs:5:40"
  "i32_bounds_exec.rs:7:40"
  # arr_load_fwd: source deleted 2026-11-09 — unportable against the current
  # API (see the note where it used to sit in MODELS). Verified as a record.
  "arr_load_fwd.rs:37:40"
)

# Regeneration guards: a script that re-extracts a spec from the live source
# and fails when the committed proof no longer contains it. Unlike MODELS
# (which re-verifies an already-proved file), a guard proves nothing on its
# own — it is the drift check that makes the MODELS entry honest. Run before
# the model list, so a drifted spec fails the gate even if the count matches.
#
# DERIVED from the tree, not a hand-kept allowlist: every Python file under
# proofs/verus whose first lines say "Regeneration guard for" or whose name
# is gen_*_spec.py is run. A guard that exists but is not run would rot
# silently, so only intentional exclusions are listed here, each with the
# reason. (The explicit list below is exclusions, NOT the guard list.)
declare -A GUARD_EXCLUDED=(
  # (none at present; add a guard path with its reason here when one is
  # intentionally excluded)
)
GUARDS=()
while IFS= read -r g; do
  rel="${g#"$root/"}"
  if [[ -n "${GUARD_EXCLUDED[$rel]+x}" ]]; then
    continue
  fi
  GUARDS+=("$rel")
done < <(
  {
    find "$PV" -maxdepth 1 -type f -name 'gen_*_spec.py' -print
    awk 'FNR <= 5 && /Regeneration guard for/ { print FILENAME }' "$PV"/*.py 2>/dev/null || true
  } | sort -u
)
# A stale exclusion (file gone) is harmless but misleading; report it.
for g in "${!GUARD_EXCLUDED[@]}"; do
  if [ ! -f "$root/$g" ]; then
    echo "verus-gate: WARNING: guard exclusion names absent file: $g" >&2
  fi
done

# extractor:baseline — the generator script and the file it must reproduce.
# Three coverage extractors (one per P3/P4/P5 model) plus the deliberately
# empty i32 slot: `verus-sync.sh` targets `arith_bounds`, a function ABSENT
# from src/ (never landed in recorded history — see VERUS.md §(a): the i32
# interval estimator was superseded by `arith_abs_bound`, proved in
# Isabelle). It correctly FATALs on the live tree, and a permanently-red
# sync entry is noise, not signal, so it stays unregistered. The coverage
# checker instead verifies live correspondence: every model pin maps to a
# source test via a committed alias table, and every mirrored guard
# predicate still exists in the source. To register another model: add
# "harness/verus-sync-coverage.sh:<model>:sh2perl/proofs/verus/<model>_sync.txt"
# (the checker dispatches on $MODEL… see check_sync_cov below) AND commit
# the generated baseline; the gate regenerates and diffs.
# (The older models are deliberate reductions, not transcriptions —
# no mechanical extractor can bridge a shrunken calculus, except through
# the same pin<->test mapping this checker enforces. Their living tie
# remains the pin<->test mapping audited in VERUS.md §(b).)
SYNCS=(
  # Pass 0.5 ANCHOR: the six ir.rs functions optimize_pass05.rs mirrors.
  # Not a coverage checker (those map pins to source tests); this is the
  # legacy regenerating driver: the six functions' verbatim text + hash must
  # match the committed baseline, so an edit to the fold cannot leave the
  # model describing old code.
  # The GENERATED model: unlike the anchor above (which only hashes the
  # source), this extractor emits the enum + driver and the file it emits
  # is the one MODELS verifies. The baseline is the model itself, so the
  # gate checks `regenerate -> byte-identical` AND (via the model entry)
  # `the regenerated text verifies`. An edit to fold_arith_ast regenerates
  # a different file: the model re-verifies under the gate, and the diff
  # fails until it is re-blessed.
  "harness/verus-sync-coverage.sh:copy_propagation:sh2perl/proofs/verus/copy_propagation_sync.txt"
  "harness/verus-sync-coverage.sh:function_purity:sh2perl/proofs/verus/function_purity_sync.txt"
  "harness/verus-sync-coverage.sh:test_lowering:sh2perl/proofs/verus/test_lowering_sync.txt"
  # The statement-level companion: its pins map to the same live suite
  # (live_status_keeps_the_test is the guard's source tie) and its guards
  # pin the dead-status verdict + pure-chain refusal it assumes.
  "harness/verus-sync-coverage.sh:string_folds:sh2perl/proofs/verus/string_folds_sync.txt"
  "harness/verus-sync-coverage.sh:arith_folds:sh2perl/proofs/verus/arith_folds_sync.txt"
  "harness/verus-sync-coverage.sh:test_folds:sh2perl/proofs/verus/test_folds_sync.txt"
  "harness/verus-sync-coverage.sh:capture_folds:sh2perl/proofs/verus/capture_folds_sync.txt"
  "harness/verus-sync-coverage.sh:list_folds:sh2perl/proofs/verus/list_folds_sync.txt"
  "harness/verus-sync-coverage.sh:textop_folds:sh2perl/proofs/verus/textop_folds_sync.txt"
  "harness/verus-sync-coverage.sh:not_folds:sh2perl/proofs/verus/not_folds_sync.txt"
  "harness/verus-sync-coverage.sh:const_cmp_folds:sh2perl/proofs/verus/const_cmp_folds_sync.txt"
  "harness/verus-sync-coverage.sh:elim_trio:sh2perl/proofs/verus/elim_trio_sync.txt"
  "harness/verus-sync-coverage.sh:slice_identity:sh2perl/proofs/verus/slice_identity_sync.txt"
  "harness/verus-sync-coverage.sh:case_lowering:sh2perl/proofs/verus/case_lowering_sync.txt"
  "harness/verus-sync-coverage.sh:elseif_flatten:sh2perl/proofs/verus/elseif_flatten_sync.txt"
  "harness/verus-sync-coverage.sh:seq_range:sh2perl/proofs/verus/seq_range_sync.txt"
  "harness/verus-sync-coverage.sh:ternary_desugar:sh2perl/proofs/verus/ternary_desugar_sync.txt"
  "harness/verus-sync-coverage.sh:inline_pure_fns:sh2perl/proofs/verus/inline_pure_fns_sync.txt"
  "harness/verus-sync-coverage.sh:glob_match_real:sh2perl/proofs/verus/glob_match_real_sync.txt"
  "harness/verus-sync-coverage.sh:escape_classes:sh2perl/proofs/verus/escape_classes_sync.txt"
  "harness/verus-sync-coverage.sh:f32_narrow:sh2perl/proofs/verus/f32_narrow_sync.txt"
  "harness/verus-sync-coverage.sh:append_store:sh2perl/proofs/verus/append_store_sync.txt"
  "harness/verus-sync-coverage.sh:split_set:sh2perl/proofs/verus/split_set_sync.txt"
  "harness/verus-sync-coverage.sh:echo_return:sh2perl/proofs/verus/echo_return_sync.txt"
  "harness/verus-sync-coverage.sh:arith_forms:sh2perl/proofs/verus/arith_forms_sync.txt"
  "harness/verus-sync-coverage.sh:counted_while_forinit:sh2perl/proofs/verus/counted_while_forinit_sync.txt"
  "harness/verus-sync-coverage.sh:scc:sh2perl/proofs/verus/scc_sync.txt"
  "harness/verus-sync-coverage.sh:used_before_decl:sh2perl/proofs/verus/used_before_decl_sync.txt"
  "harness/verus-sync-coverage.sh:maskable:sh2perl/proofs/verus/maskable_sync.txt"
  "harness/verus-sync-coverage.sh:process_subst:sh2perl/proofs/verus/process_subst_sync.txt"
  "harness/verus-sync-coverage.sh:lifetime:sh2perl/proofs/verus/lifetime_sync.txt"
  "harness/verus-sync-coverage.sh:numstr:sh2perl/proofs/verus/numstr_sync.txt"
  "harness/verus-sync-coverage.sh:numeric_observed:sh2perl/proofs/verus/numeric_observed_sync.txt"
  "harness/verus-sync-coverage.sh:str_splice_fold:sh2perl/proofs/verus/str_splice_fold_sync.txt"
  "harness/verus-sync-coverage.sh:str_chop_cursor:sh2perl/proofs/verus/str_chop_cursor_sync.txt"
  "harness/verus-sync-coverage.sh:hoist_loop_invariants:sh2perl/proofs/verus/hoist_loop_invariants_sync.txt"
  # (cat_read / grep_o have no sync baseline: their sources are suites-less,
  # and a baseline without an executed pin would be green-by-absence. Their
  # model pins stay UNMIRRORED in VERUS.md §(b).4. Re-add when a suite lands.)
  # ternary_desugar_sync.txt is regenerated by the coverage checker; the
  # standalone model keeps the 2 semantic pins mapped to source tests.
  "harness/verus-sync-coverage.sh:exec_call_fold:sh2perl/proofs/verus/exec_call_fold_sync.txt"
  "harness/verus-sync-coverage.sh:interp_lit_merge:sh2perl/proofs/verus/interp_lit_merge_sync.txt"
  "harness/verus-sync-coverage.sh:strip:sh2perl/proofs/verus/strip_sync.txt"
  "harness/verus-sync-coverage.sh:loop_int_lift:sh2perl/proofs/verus/loop_int_lift_sync.txt"
  "harness/verus-sync-coverage.sh:status_reads:sh2perl/proofs/verus/status_reads_sync.txt"
  # uae_terminators: a two-file model (src/shir.rs verdicts + the transforms
  # pass), all twelve pins MAPPED to generated tests in the pass's pin module.
  "harness/verus-sync-coverage.sh:uae_terminators:sh2perl/proofs/verus/uae_terminators_sync.txt"
  "harness/verus-sync-coverage.sh:counted_arith_forinit:sh2perl/proofs/verus/counted_arith_forinit_sync.txt"
  "harness/verus-sync-coverage.sh:isolate_accumulate:sh2perl/proofs/verus/isolate_accumulate_sync.txt"
  "harness/verus-sync-coverage.sh:method_lowerings:sh2perl/proofs/verus/method_lowerings_sync.txt"
  "harness/verus-sync-coverage.sh:lane_private:sh2perl/proofs/verus/lane_private_sync.txt"
  "harness/verus-sync-coverage.sh:analysis:sh2perl/proofs/verus/analysis_sync.txt"
  "harness/verus-sync-coverage.sh:loop_opt:sh2perl/proofs/verus/loop_opt_sync.txt"
  "harness/verus-sync-coverage.sh:restructure:sh2perl/proofs/verus/restructure_sync.txt"
  "harness/verus-sync-coverage.sh:optimize:sh2perl/proofs/verus/optimize_sync.txt"
  # i32_bounds_sync: REGISTERED THROUGH COVERAGE as of 2026-12-09. The old
  # 2-field `verus-sync.sh` entry checked a TRANSCRIPT of `arith_abs_bound`
  # that never compiled as Verus (it kept `?`, the `cap` closure and
  # `checked_*` verbatim), so the model could not be a MODELS entry at all.
  # The file is now a real proved model (bound_range / bound_sound) and its
  # tie to the live source is the same pin/guard mechanism every other model
  # uses. `harness/verus-sync.sh` stays in the tree as the historical
  # extractor and refuses to overwrite a non-transcript file.
  "harness/verus-sync-coverage.sh:i32_bounds_sync:sh2perl/proofs/verus/i32_bounds_sync_sync.txt"
  "harness/verus-sync-coverage.sh:echo_fold_output:sh2perl/proofs/verus/echo_fold_output_sync.txt"
  "harness/verus-sync-coverage.sh:c_process_subst:sh2perl/proofs/verus/c_process_subst_sync.txt"
  "harness/verus-sync-coverage.sh:arith_cmdsub:sh2perl/proofs/verus/arith_cmdsub_sync.txt"
  "harness/verus-sync-coverage.sh:run_spec:sh2perl/proofs/verus/run_spec_sync.txt"
  # 2026-12-09: dormant models registered through coverage (models that had a
  # gate count but no manifest, so only the count tied them to the source).
  # Each has every pin mapped to the pass's own unit tests, executed below.
  "harness/verus-sync-coverage.sh:const_status_cond:sh2perl/proofs/verus/const_status_cond_sync.txt"
  "harness/verus-sync-coverage.sh:array_len_fold:sh2perl/proofs/verus/array_len_fold_sync.txt"
  "harness/verus-sync-coverage.sh:type_query:sh2perl/proofs/verus/type_query_sync.txt"
  # 2026-12-09, tranche 2: six more dormant models registered end to end.
  # Every pin is a named test in the pass's own file and is executed below.
  "harness/verus-sync-coverage.sh:fbdev_gpu_elim:sh2perl/proofs/verus/fbdev_gpu_elim_sync.txt"
  "harness/verus-sync-coverage.sh:capture_node_fold:sh2perl/proofs/verus/capture_node_fold_sync.txt"
  "harness/verus-sync-coverage.sh:typeset_attrs:sh2perl/proofs/verus/typeset_attrs_sync.txt"
  "harness/verus-sync-coverage.sh:cat_heredoc:sh2perl/proofs/verus/cat_heredoc_sync.txt"
  "harness/verus-sync-coverage.sh:stray_reserved_word:sh2perl/proofs/verus/stray_reserved_word_sync.txt"
  "harness/verus-sync-coverage.sh:fs_lift:sh2perl/proofs/verus/fs_lift_sync.txt"
  # 2026-12-09, tranche 3: five more dormant models. Pins whose unit suite has
  # no isolating test are recorded UNMIRRORED in the manifest, never mapped.
  "harness/verus-sync-coverage.sh:frontend_int_lift:sh2perl/proofs/verus/frontend_int_lift_sync.txt"
  "harness/verus-sync-coverage.sh:dead_store_elim:sh2perl/proofs/verus/dead_store_elim_sync.txt"
  "harness/verus-sync-coverage.sh:redundant_store_elim:sh2perl/proofs/verus/redundant_store_elim_sync.txt"
  "harness/verus-sync-coverage.sh:direct_calls:sh2perl/proofs/verus/direct_calls_sync.txt"
  "harness/verus-sync-coverage.sh:text_filter_lift:sh2perl/proofs/verus/text_filter_lift_sync.txt"
  # 2026-12-09, tranche 4: two more dormant models. Both map named tests in
  # their own module and record the remaining pins UNMIRRORED — never invented.
  "harness/verus-sync-coverage.sh:frontend_capture_fold:sh2perl/proofs/verus/frontend_capture_fold_sync.txt"
  "harness/verus-sync-coverage.sh:fs_cmd_lift:sh2perl/proofs/verus/fs_cmd_lift_sync.txt"
  # 2026-12-16: shir_native_status_folds registered. The proof is gated
  # (MODELS: shir_native_status_folds.rs:72:40) but no generator re-derived
  # its 23 pins until now; they all live in the pass's generated
  # src/transforms/native_pin_tests.rs (the pin spec merged into the file the
  # F1 and pipelines specs also write), so every pin maps to a real test.
  "harness/verus-sync-coverage.sh:shir_native_status_folds:sh2perl/proofs/verus/shir_native_status_folds_sync.txt"
  # 2026-12-16: the six clean shir_native_* models registered. Their pins are
  # generated tests wired as children of the shir_native_stmt transform
  # (native_pin_tests.rs / cp_pin_tests.rs / cv_pin_tests.rs / cnn_pin_tests.rs,
  # or inline for chain), so every pin maps to a real test and each manifest
  # regenerates byte-identically (the gate's diff is clean). chain has 2
  # UNMIRRORED pins (no isolating test) and pipelines 2; the rest are all
  # MAPPED. The four stale-manifest models (echo/files_invariant/perl_emit/
  # redirect) stay unregistered until their real test targets exist.
  "harness/verus-sync-coverage.sh:shir_native_chain:sh2perl/proofs/verus/shir_native_chain_sync.txt"
  "harness/verus-sync-coverage.sh:shir_native_command_noop_cond:sh2perl/proofs/verus/shir_native_command_noop_cond_sync.txt"
  "harness/verus-sync-coverage.sh:shir_native_command_v:sh2perl/proofs/verus/shir_native_command_v_sync.txt"
  "harness/verus-sync-coverage.sh:shir_native_constant_pipeline:sh2perl/proofs/verus/shir_native_constant_pipeline_sync.txt"
  "harness/verus-sync-coverage.sh:shir_native_f1:sh2perl/proofs/verus/shir_native_f1_sync.txt"
  "harness/verus-sync-coverage.sh:shir_native_pipelines:sh2perl/proofs/verus/shir_native_pipelines_sync.txt"
  # The four previously-stale models (echo / files_invariant / perl_emit /
  # redirect). Their pins had real gated proofs but no matching test; the
  # generated tests now exist (native_pin_tests.rs) and all 32 are MAPPED.
  "harness/verus-sync-coverage.sh:shir_native_echo:sh2perl/proofs/verus/shir_native_echo_sync.txt"
  "harness/verus-sync-coverage.sh:shir_native_files_invariant:sh2perl/proofs/verus/shir_native_files_invariant_sync.txt"
  "harness/verus-sync-coverage.sh:shir_native_perl_emit:sh2perl/proofs/verus/shir_native_perl_emit_sync.txt"
  "harness/verus-sync-coverage.sh:shir_native_redirect:sh2perl/proofs/verus/shir_native_redirect_sync.txt"
  # c_decl_coverage: the FIRST TRANSCRIPTION model in this list — its
  # checker does not just pin guards, it EXTRACTS the modelled walker
  # arm chains (patterns + guards + callee sets) from c_backend.rs and
  # diffs them (harness/declcov-extract.py), closing §22's honest
  # proviso about unbridged transcriptions.
  "harness/verus-sync-coverage.sh:c_decl_coverage:sh2perl/proofs/verus/c_decl_coverage_sync.txt"
  # optimize_fold: the fold TABLE (op literal, guard, body) extracted from
  # ir.rs's fold_bin_op/fold_un_op and diffed against the model's claim.
  # The tables have no unit suite to pin against, so the table itself is
  # the fact — a new arm or a reflowed guard fails until the model is
  # updated. Two-field entry: harness/fold-table-extract.sh takes no model.
  "harness/fold-table-extract.sh:sh2perl/proofs/verus/optimize_fold_sync.txt"
  # try_normalize_let_cond: the guard emits a canonical manifest (anchors and
  # proof fragments) for the two live functions it extracts; the
  # provenance line is stripped, so only fact drift fails.
  "sh2perl/proofs/verus/gen_try_normalize_let_cond_spec.py:sh2perl/proofs/verus/try_normalize_let_cond_spec_sync.txt"
)

LIST_ONLY=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --list) LIST_ONLY=1 ;;
    -h|--help)
      sed -n '2,/^$/p' "$0" | command grep '^#' | sed 's/^# //;s/^#//'
      exit 0
      ;;
    *)
      echo "verus-gate: unknown argument: $1 (try --help)" >&2
      exit 2
      ;;
  esac
  shift
done

if [ "$LIST_ONLY" -eq 1 ]; then
  echo "models:"
  if [ "${#MODELS[@]}" -gt 0 ]; then printf '  %s\n' "${MODELS[@]}"; fi
  echo "guards:"
  if [ "${#GUARDS[@]}" -gt 0 ]; then printf '  %s\n' "${GUARDS[@]}"; fi
  echo "guard exclusions:"
  if [ "${#GUARD_EXCLUDED[@]}" -gt 0 ]; then
    for g in "${!GUARD_EXCLUDED[@]}"; do echo "  $g — ${GUARD_EXCLUDED[$g]}"; done
  fi
  echo "syncs:"
  if [ "${#SYNCS[@]}" -gt 0 ]; then printf '  %s\n' "${SYNCS[@]}"; fi
  exit 0
fi

if [ ! -x "$VERUS_BIN" ]; then
  echo "verus-gate: no Verus binary at $VERUS_BIN (set VERUS_BIN) — nothing verified" >&2
  exit 2
fi
# Preflight the toolchain directories before any check runs: without this a
# wrong RUSTUP_HOME/CARGO_HOME makes every model fail with a rustup error
# that reads like a proof failure.
if [ ! -d "$RUSTUP_HOME" ] || [ ! -r "$RUSTUP_HOME" ] || [ ! -x "$RUSTUP_HOME" ]; then
  echo "verus-gate: RUSTUP_HOME=$RUSTUP_HOME is not a usable directory (set RUSTUP_HOME) — nothing verified" >&2
  exit 2
fi
if [ ! -d "$CARGO_HOME" ] || [ ! -w "$CARGO_HOME" ] || [ ! -x "$CARGO_HOME" ]; then
  echo "verus-gate: CARGO_HOME=$CARGO_HOME is not a usable directory (set CARGO_HOME) — nothing verified" >&2
  exit 2
fi
# Capture-then-match: a streamed `verus --version | grep -q` races SIGPIPE
# under load (grep exits at first match, verus dies writing the rest,
# pipefail turns that into a false negative).
verus_version=$("$VERUS_BIN" --version 2>&1) || {
  echo "verus-gate: $VERUS_BIN --version failed (check RUSTUP_HOME/CARGO_HOME) — nothing verified" >&2
  exit 2
}
if [[ "$verus_version" != *"$PIN"* ]]; then
  echo "verus-gate: WARNING: binary is not the pinned $PIN — counts were measured with the pin" >&2
fi

# Disable errexit from here on: every check handles its own failure and
# counts it. An unexpected non-zero command must not stop the remaining
# checks or suppress the final summary. The exit status is decided by
# $fail at the end.
set +e
pass=0; fail=0; skip=0; retired=0
summary_printed=0
print_summary() {
  echo "verus-gate: $pass passed, $fail failed, $skip skipped, $retired retired-record checks (excluded from the pass count)"
  summary_printed=1
}
sync_dir=""
sync_work=""
pf_dir=""
on_exit() {
  local rc=$?
  trap - EXIT
  if [ -n "$sync_dir" ]; then
    for p in $(jobs -p); do kill "$p" 2>/dev/null || true; done
    rm -rf "$sync_dir"
  fi
  [ -n "$pf_dir" ] && rm -rf "$pf_dir"
  [ -n "$sync_work" ] && rm -rf "$sync_work"
  if [ "$summary_printed" = 0 ]; then
    print_summary
    echo "verus-gate: WARNING: aborted before all checks completed" >&2
    [ "$rc" -eq 0 ] && rc=1
  fi
  # Never let a failed run end with a zero status, even if the last
  # command before exit succeeded.
  [ "$fail" -gt 0 ] && rc=1
  exit "$rc"
}
trap on_exit EXIT

check_model() { # $1=entry [$2=retired]
  # NOTE: one `local` per line — a single `local a=.. b=$a` expands every
  # word before binding anything, which trips `set -u` (bash 5.2).
  local entry="$1"
  local mode="${2:-active}"
  local filespec="${entry%%:*}"
  local rest="${entry#*:}"
  local expect="${rest%%:*}"
  local rl="${rest##*:}"
  local -a files=()
  local f
  IFS='+' read -ra parts <<< "$filespec"
  for f in "${parts[@]}"; do files+=("$PV/$f"); done
  local label="${filespec//+/, }"
  # Existence pre-check: without it a missing model is handed to Verus,
  # which reports `? verified, ? errors rc=1` — indistinguishable from a
  # real proof failure in a log skim. That is how two dozen models could
  # vanish from the tree unnoticed (the 2026-11 re-pin found three gone).
  local missing=""
  for f in "${files[@]}"; do
    [ -f "$f" ] || missing="${missing:+$missing, }$f"
  done
  if [ -n "$missing" ]; then
    echo "FAIL  $label — model file absent ($missing) — entry is not verifiable in this checkout" >&2
    fail=$((fail+1))
    return 0
  fi
  local out rc n e
  out=$(timeout "$TIMEOUT" "$VERUS_BIN" --triggers-mode silent --rlimit "$rl" "${files[@]}" 2>&1) || rc=$?
  rc=${rc:-0}
  n=$(printf '%s\n' "$out" | grep -Eo '^verification results:: [0-9]+ verified' | grep -Eo '[0-9]+' | tail -1 || true)
  e=$(printf '%s\n' "$out" | grep -Eo '^verification results:: [0-9]+ verified, [0-9]+ errors?' | grep -Eo '[0-9]+ errors?' | grep -Eo '^[0-9]+' || true)
  if [ "$rc" -eq 0 ] && [ "${n:-}" = "$expect" ] && [ "${e:-}" = "0" ]; then
    if [ "$mode" = retired ]; then
      echo "RETIRED  $label — $n verified, 0 errors (retired record, NOT Tier 1; not counted)"
      retired=$((retired+1))
    else
      echo "OK    $label — $n verified, 0 errors (expected $expect)"
      pass=$((pass+1))
    fi
  else
    echo "FAIL  $label — got '${n:-?} verified, ${e:-?} errors' rc=$rc (expected $expect verified, 0 errors)" >&2
    printf '%s\n' "$out" | tail -15 >&2
    fail=$((fail+1))
  fi
}

check_sync() { # $1=extractor $2=baseline(rel to root)
  # Sync checks read the private snapshot taken before the sync phase, so a
  # concurrent source edit cannot change the crate mid-run.
  local gen="$sync_root/$1" base="$sync_root/$2"
  local name="${1##*/}"
  [ -x "$gen" ] || { echo "SKIP  $name — generator not executable"; skip=$((skip+1)); return 0; }
  # Run the generator BEFORE consulting the baseline. The old order SKIPped on
  # a missing baseline without ever invoking the extractor, so a broken
  # extractor and an absent baseline were indistinguishable from "Tier 1
  # pending" — the state `verus-sync.sh` sat in for weeks while its target
  # function was deleted from the source. Now:
  #   generator errors                         -> FAIL (drift in the source)
  #   generator is clean but no baseline file  -> FAIL (nothing is compared, so
  #                                               the region is unchecked by
  #                                               construction; commit it or
  #                                               delete the entry on purpose)
  local tmp; tmp=$(mktemp)
  local rc=0
  OUT_TMP="$tmp" "$gen" >/dev/null 2>"$tmp.err" || rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "FAIL  $name — generator errored (source outgrew the extractor?)" >&2
    tail -8 "$tmp.err" >&2; rm -f "$tmp" "$tmp.err"
    fail=$((fail+1)); return 0
  fi
  if [ ! -f "$base" ]; then
    echo "FAIL  $name — no baseline at $2: the extractor regenerates cleanly but its output was never committed, so drift from src/ is unchecked (commit the generated region, or delete this entry deliberately)" >&2
    echo "      generated $(wc -l < "$tmp") line(s); first facts:" >&2
    head -5 "$tmp" >&2
    rm -f "$tmp" "$tmp.err"
    fail=$((fail+1)); return 0
  fi
  # The provenance line carries the source's whole-file sha, so it moves on any
  # edit including a comment or a test. Compare the REGION it precedes, exactly
  # as check_sync_cov does: a fact change still fails loudly, a comment-only
  # edit does not.
  local filt='^// GENERATED from .* @ '
  if diff <(command grep -v "$filt" "$base") <(command grep -v "$filt" "$tmp") >/dev/null 2>&1; then
    echo "OK    $name — baseline reproduces the live source"
    pass=$((pass+1))
  else
    echo "FAIL  $name — baseline drifted from the live source:" >&2

    # Write the diff to a file, then print its first 20 lines. A
    # `diff ... | head -20` pipeline fails under `pipefail` (diff exits 1
    # on differences, or SIGPIPE when head closes early), which aborted the
    # whole gate before the summary and the remaining checks.
    diff <(command grep -v "$filt" "$base") <(command grep -v "$filt" "$tmp") >"$tmp.diff" 2>&1 || true
    sed -n '1,20p' "$tmp.diff" >&2

    fail=$((fail+1))
  fi
  rm -f "$tmp" "$tmp.err" "$tmp.diff"
}

check_sync_cov() { # $1=script $2=model $3=baseline(rel to root)
  local gen="$sync_root/$1" model="$2" base="$sync_root/$3"
  local name="verus-sync-coverage.sh:$model"
  [ -x "$gen" ] || { echo "SKIP  $name — generator not executable"; skip=$((skip+1)); return 0; }
  local tmp; tmp=$(mktemp)
  local rc=0
  # Strip the volatile sha header (source/proof revisions are tracked by
  # git, not by the manifest) before diffing: only pin/guard/count facts
  # must reproduce. A fact change still fails loudly.
  OUT_TMP="$tmp" "$gen" "$model" >/dev/null 2>"$tmp.err" || rc=$?
  # A model whose source file is not a module of the crate cannot execute any
  # pin — that is a stated gap, not a drifted fact, so it is counted as a SKIP
  # with its reason on the line, the same way an absent baseline is. It must
  # never read as green: the summary keeps SKIPs separate from passes.
  if [ "$rc" -ne 0 ] && command grep -q "is not a module of the crate" "$tmp.err"; then
    echo "SKIP  $name — source module not wired into the crate (model cannot execute):"
    command grep -m1 'FATAL: ' "$tmp.err" | sed 's/.*FATAL: //' || true
    skip=$((skip+1)); rm -f "$tmp" "$tmp.err"; return 0
  fi
  if [ "$rc" -ne 0 ]; then
    echo "FAIL  $name — generator errored (source outgrew the checker?)" >&2
    tail -8 "$tmp.err" >&2; rm -f "$tmp" "$tmp.err"
    fail=$((fail+1)); return 0
  fi
  # The baseline is consulted only AFTER the generator has run: skipping on a
  # missing file first made a dead extractor and an unwritten baseline
  # indistinguishable, and hid the three unwired models below behind "baseline
  # absent" long after the cause was nameable.
  if [ ! -f "$base" ]; then
    echo "SKIP  $name — generator clean but $3 absent (Tier 1 pending, NOT green-by-absence)"
    skip=$((skip+1)); rm -f "$tmp" "$tmp.err"; return 0
  fi
  if diff <(command grep -v "^# source sha:" "$base") <(command grep -v "^# source sha:" "$tmp") >/dev/null 2>&1; then
    echo "OK    $name — pin/guard facts reproduce the live source"
    pass=$((pass+1))
  else
    if [ "$name" = "verus-sync-coverage.sh:ternary_desugar" ]; then
      echo "FAIL  $name — correspondence drifted from the live source (gate expectation stale):" >&2
      echo "      baseline pins are UNMIRRORED — see VERUS.md §(b).4 — re-generate the baseline rather than editing the expectation" >&2
    else
      echo "FAIL  $name — correspondence drifted from the live source:" >&2
    fi

    # Write the diff to a file, then print its first 20 lines. A
    # `diff ... | head -20` pipeline fails under `pipefail` (diff exits 1
    # on differences, or SIGPIPE when head closes early), which aborted the
    # whole gate before the summary and the remaining checks.
    diff <(command grep -v "^# source sha:" "$base") <(command grep -v "^# source sha:" "$tmp") >"$tmp.diff" 2>&1 || true
    sed -n '1,20p' "$tmp.diff" >&2

    fail=$((fail+1))
  fi
  rm -f "$tmp" "$tmp.err" "$tmp.diff"
}

echo "== verus-gate: regeneration guards =="
for g in "${GUARDS[@]}"; do
  if [ ! -f "$root/$g" ]; then
    echo "FAIL  $g — guard absent: a registered drift check that is not in the tree is a hole, not a green" >&2
    fail=$((fail+1)); continue
  fi
  if python3 "$root/$g" >/tmp/.vguard.$$ 2>&1; then
    echo "OK    $g — reproduces the live source"
    pass=$((pass+1))
  else
    echo "FAIL  $g — regeneration guard failed: the proof no longer matches the live source" >&2
    sed -n '1,12p' /tmp/.vguard.$$ >&2
    fail=$((fail+1))
  fi
  rm -f /tmp/.vguard.$$
done
echo "== verus-gate: pin checks =="
check_pin_script() { # $1=label, rest=command
  local label="$1"
  shift
  local out rc
  if out=$("$@" 2>&1); then
    echo "OK    $label — ${out//$'\n'/; }"
    pass=$((pass+1))
  else
    rc=$?
    echo "FAIL  $label — exit $rc:" >&2
    printf '%s\n' "$out" | sed -n '1,12p' >&2
    fail=$((fail+1))
  fi
}
check_pin_script "c-pin-evidence.sh" bash "$root/harness/c-pin-evidence.sh"
check_pin_script "pin-map-stale.sh" bash "$root/harness/pin-map-stale.sh"
check_pin_script "pin-mutation-ledger.sh --check" bash "$root/harness/pin-mutation-ledger.sh" --check

# == verus-gate: sync baseline preflight ==
# A stale sync baseline used to surface only at the END of a long gate run,
# after every model was re-verified. The facts region of a coverage baseline
# (pins / guards / counts) is derived without any cargo run, so regenerate it
# with VERUS_SYNC_SKIP_EXEC=1 against the live tree and diff it up front.
# Drift fails here in seconds, before the models run. The [exec] verdicts and
# the revision-sha headers are NOT checked here; the full sync phase checks
# those. A missing baseline or a generator/not-a-module skip is left to the
# full sync phase (those classifications stay the same).
sync_fact_region() { # $1=manifest: drop the sha header and the [exec] section
  command grep -v '^# source sha:' "$1" | awk '/^\[exec\]$/{exit} {print}'
}
preflight_one() { # $1=entry $2=verdict file
  local s="$1" out="$2" rest script model base tmp rc=0
  rest="${s#*:}"
  tmp=$(mktemp)
  if [[ "$rest" == *:* ]]; then
    script="${s%%:*}"
    model="${rest%%:*}"
    base="${rest##*:}"
    if [ ! -x "$root/$script" ] || [ ! -f "$root/$base" ]; then
      echo "SKIP" > "$out"; rm -f "$tmp"; return 0
    fi
    OUT_TMP="$tmp" VERUS_SYNC_SKIP_EXEC=1 "$root/$script" "$model" >/dev/null 2>"$tmp.err" || rc=$?
    if [ "$rc" -ne 0 ]; then
      if command grep -q "is not a module of the crate" "$tmp.err"; then
        echo "SKIP" > "$out"
      else
        { echo "FAIL  verus-sync-coverage.sh:$model — generator errored before the exec phase:";
          tail -8 "$tmp.err"; } > "$out"
      fi
      rm -f "$tmp" "$tmp.err"; return 0
    fi
    if diff <(sync_fact_region "$root/$base") <(sync_fact_region "$tmp") >"$tmp.diff" 2>&1; then
      echo "OK" > "$out"
    else
      { echo "FAIL  verus-sync-coverage.sh:$model — baseline drifted from the live source (facts region; exec skipped):";
        sed -n '1,20p' "$tmp.diff";
        echo "      baseline: $base";
        echo "      regenerate: harness/verus-sync-coverage.sh $model"; } > "$out"
    fi
    rm -f "$tmp" "$tmp.err" "$tmp.diff"
  else
    script="${s%%:*}"
    base="$rest"
    if [ ! -x "$root/$script" ] || [ ! -f "$root/$base" ]; then
      echo "SKIP" > "$out"; rm -f "$tmp"; return 0
    fi
    OUT_TMP="$tmp" "$root/$script" >/dev/null 2>"$tmp.err" || rc=$?
    if [ "$rc" -ne 0 ]; then
      { echo "FAIL  ${script##*/} — generator errored:"; tail -8 "$tmp.err"; } > "$out"
      rm -f "$tmp" "$tmp.err"; return 0
    fi
    if diff <(command grep -v '^// GENERATED from .* @ ' "$root/$base") \
            <(command grep -v '^// GENERATED from .* @ ' "$tmp") >"$tmp.diff" 2>&1; then
      echo "OK" > "$out"
    else
      { echo "FAIL  ${script##*/} — baseline drifted from the live source:";
        sed -n '1,20p' "$tmp.diff";
        echo "      baseline: $base"; } > "$out"
    fi
    rm -f "$tmp" "$tmp.err" "$tmp.diff"
  fi
}
if [ "${#SYNCS[@]}" -gt 0 ]; then
  echo "== verus-gate: sync baseline preflight =="
  pf_dir=$(mktemp -d)
  pf_idx=0
  pf_jobs="${VERUS_GATE_JOBS:-4}"
  case "$pf_jobs" in ''|*[!0-9]*|0) pf_jobs=4 ;; esac
  for s in "${SYNCS[@]}"; do
    ( trap - EXIT; preflight_one "$s" "$pf_dir/$pf_idx.out" ) &
    pf_idx=$((pf_idx+1))
    while [ "$(jobs -rp | wc -l)" -ge "$pf_jobs" ]; do wait -n; done
  done
  wait
  pf_ok=0; pf_skip=0; pf_fail=0
  for ((i=0; i<pf_idx; i++)); do
    if [ -f "$pf_dir/$i.out" ]; then
      verdict=$(head -1 "$pf_dir/$i.out")
      case "$verdict" in
        OK) pf_ok=$((pf_ok+1)) ;;
        SKIP) pf_skip=$((pf_skip+1)) ;;
        *) pf_fail=$((pf_fail+1)); cat "$pf_dir/$i.out" >&2 ;;
      esac
    else
      pf_fail=$((pf_fail+1))
      echo "FAIL  sync baseline preflight job ${SYNCS[$i]} produced no result" >&2
    fi
  done
  rm -rf "$pf_dir"
  pf_dir=""
  if [ "$pf_fail" -gt 0 ]; then
    echo "FAIL  sync baseline preflight — $pf_fail of $pf_idx baseline(s) drifted; full model run skipped" >&2
    fail=$((fail+1))
    print_summary
    exit 1
  fi
  echo "OK    sync baseline preflight — $pf_ok baseline(s) reproduce the live source ($pf_skip skipped)"
fi
echo "== verus-gate: models =="
for m in "${MODELS[@]}"; do check_model "$m"; done
echo "== verus-gate: retired records (verified, never counted) =="
for m in "${RETIRED_MODELS[@]}"; do check_model "$m" retired; done
echo "== verus-gate: sync =="
if [ "${#SYNCS[@]}" -eq 0 ]; then
  echo "(no sync extractors registered)"
fi
# Snapshot the crate and harness into a private tree and wait for that tree to
# compile before the sync phase. The live sh2perl source can be saved by
# another worker at any moment; running cargo test against it mid-run produced
# false sync failures. A snapshot makes every sync check see one stable tree.
snapshot_sync_tree() { # $1=destination tree
  local dest="$1"
  rm -rf "$dest"
  mkdir -p "$dest/sh2perl/proofs" "$dest/sh2perl/tests" "$dest/sh2perl/examples"
  rsync -a "$root/harness/" "$dest/harness/"
  rsync -a "$root/sh2perl/Cargo.toml" "$root/sh2perl/Cargo.lock" \
    "$root/sh2perl/build.rs" "$dest/sh2perl/"
  rsync -a "$root/sh2perl/src/" "$dest/sh2perl/src/"
  rsync -a "$root/sh2perl/runtime/" "$dest/sh2perl/runtime/"
  rsync -a "$root/sh2perl/data/" "$dest/sh2perl/data/"
  rsync -a "$root/sh2perl/proofs/verus/" "$dest/sh2perl/proofs/verus/"
  rsync -a "$root/sh2perl/tests/fixtures/" "$dest/sh2perl/tests/fixtures/"
  rsync -a "$root/sh2perl/examples/bench-count.sh" "$dest/sh2perl/examples/"
}

sync_root=""
sync_snap_ok=0
if [ "${#SYNCS[@]}" -gt 0 ]; then
  sync_work=$(mktemp -d)
  if [ -z "$sync_work" ]; then
    echo "FAIL  sync preflight — cannot create temp dir" >&2
    fail=$((fail+1))
  else
    sync_root="$sync_work/tree"
    # Private target dir: it never touches the live sh2perl/target, and it is
    # kept between gate runs so the dependency build is cached (only the
    # snapshot crate rebuilds).
    export CARGO_TARGET_DIR="${VERUS_GATE_TARGET_DIR:-${TMPDIR:-/tmp}/sh2-verus-gate-target}"
    snap_tries="${VERUS_GATE_SNAPSHOT_TRIES:-8}"
    snap_delay="${VERUS_GATE_SNAPSHOT_DELAY:-5}"
    case "$snap_tries" in ''|*[!0-9]*|0) snap_tries=8 ;; esac
    case "$snap_delay" in ''|*[!0-9]*) snap_delay=5 ;; esac
    snap_attempt=1
    while [ "$snap_attempt" -le "$snap_tries" ]; do
      snapshot_sync_tree "$sync_root"
      if cargo test --manifest-path "$sync_root/sh2perl/Cargo.toml" --lib --no-run \
          >"$sync_work/build.log" 2>&1; then
        sync_snap_ok=1
        break
      fi
      echo "RETRY sync snapshot does not compile yet (attempt $snap_attempt/$snap_tries) — waiting ${snap_delay}s for a clean tree" >&2
      snap_attempt=$((snap_attempt+1))
      [ "$snap_attempt" -le "$snap_tries" ] && sleep "$snap_delay"
    done
    if [ "$sync_snap_ok" -ne 1 ]; then
      echo "FAIL  sync preflight — snapshot of sh2perl does not compile after $snap_tries attempt(s); sync checks not run" >&2
      command grep -m5 -E '^error|--> ' "$sync_work/build.log" >&2 || tail -8 "$sync_work/build.log" >&2 || true
      fail=$((fail+1))
    fi
  fi
fi
# Sync checks are independent and dominated by cargo test, so run up to
# $SYNC_JOBS of them at once. Each job writes its stdout/stderr and its
# pass/fail/skip increments to files; the parent replays them in SYNCS order,
# so the printed lines and the summary are deterministic.
sync_job() { # $1=index $2=entry $3=dir
  # Each sync job runs in a background subshell that inherited the EXIT
  # trap. Clear it so the subshell does not print the abort warning or
  # remove the parent's temp directory when the job finishes.
  trap - EXIT
  local idx="$1" s="$2" dir="$3" rest p0=$pass f0=$fail k0=$skip
  # three-field entries (script:model:baseline) go to the coverage driver;
  # two-field entries (script:baseline) to the legacy regenerating driver.
  rest="${s#*:}"
  if [[ "$rest" == *:* ]]; then
    check_sync_cov "${s%%:*}" "${rest%%:*}" "${rest##*:}"
  else
    check_sync "${s%%:*}" "$rest"
  fi
  echo "$((pass-p0)) $((fail-f0)) $((skip-k0))" > "$dir/$idx.cnt"
}
SYNC_JOBS="${VERUS_GATE_JOBS:-4}"
case "$SYNC_JOBS" in ''|*[!0-9]*|0) SYNC_JOBS=4 ;; esac
if [ "${#SYNCS[@]}" -gt 0 ] && [ "$sync_snap_ok" -eq 1 ]; then
  sync_dir=$(mktemp -d)
  sync_idx=0
  for s in "${SYNCS[@]}"; do
    sync_job "$sync_idx" "$s" "$sync_dir" >"$sync_dir/$sync_idx.out" 2>"$sync_dir/$sync_idx.err" &
    sync_idx=$((sync_idx+1))
    while [ "$(jobs -rp | wc -l)" -ge "$SYNC_JOBS" ]; do wait -n; done
  done
  wait
  for ((i=0; i<sync_idx; i++)); do
    [ -s "$sync_dir/$i.out" ] && cat "$sync_dir/$i.out"
    [ -s "$sync_dir/$i.err" ] && cat "$sync_dir/$i.err" >&2
    if [ -f "$sync_dir/$i.cnt" ]; then
      read -r dp df dk < "$sync_dir/$i.cnt"
      pass=$((pass+${dp:-0})); fail=$((fail+${df:-0})); skip=$((skip+${dk:-0}))
    else
      echo "FAIL  sync check ${SYNCS[$i]} — job produced no result file" >&2
      fail=$((fail+1))
    fi
  done
  rm -rf "$sync_dir"
  sync_dir=""
fi
print_summary
[ "$fail" -eq 0 ]
