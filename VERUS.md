# Verus proofs of the transforms

Where the project stands on proving its shIR→shIR transforms correct with
[Verus](https://github.com/verus-lang/verus): what is proven, how much the
proofs are worth, what is not proven, and what to prove next.

The per-proof detail lives in `sh2perl/proofs/verus/README.md` (one section
per file: theorem, negative control, scope). This file is the overview: the
inventory, the rigor accounting, and the priority order. The sibling
framework is Isabelle (`sh2perl/proofs/README.md`, `proofs/ArithIdentity`,
`proofs/ForRecovery`, `sh2perl/docs/fm/`); §(c) marks Isabelle coverage so
the two are not double-counted. The tier language (Tier 1/2/3) comes from
`docs/transform-verification.md`.

Status snapshot (measured 2026-10-24; three C-generator rows added 2026-10-28; the write-arm and vbuf rows added 2026-10-29; on 2026-11-09 every model below was committed to the tree — the `local-only` badges meant "uncommitted working copy", so the gate could check none of them in a fresh checkout):

| proof file | target | obligations | status |
|---|---|---|---|
| `proofs/verus/interval.rs` | `transforms/i32_provable.rs` (`arith_bounds`) | 5 verified, 0 errors | **RETIRED** — target never landed, see P0(iv); gate-verified as a retired record, outside every total |
| `proofs/verus/i32_bounds_exec.rs` | same, exec-carrying full-enum form | 7 verified, 0 errors | **RETIRED** — target never landed, see P0(iv); gate-verified as a retired record, outside every total |
| `proofs/verus/arith_identity.rs` | `transforms/arith_identity.rs` — the registered identity table (`- 0`, `* 1`, `1 *`, `/ 1`, `0 / positive`, and `+ 0` only under the integer domain) | 19 verified, 0 errors | landed P19, gated — `the_registered_rewrite_is_sound`: for every store and tree the fold preserves value AND divide-by-zero (`Option` equality); gates pinned by refutation (`0/0`, `0/-5`, `x*0`, `x-x`, `x%1` stay; `+ 0` folds only when `full`) |
| `proofs/verus/div_mod_pow2.rs` | `transforms/div_mod_pow2.rs` — the SHIFTABLE verdict: non-negativity guard, divisor shape, and the shift/mask laws | 32 verified, 0 errors | landed P19, gated — `the_annotation_is_exact`: fire => `0 <= ev(dividend)`, the divisor is `2^k` with `1 <= k <= 30`, and for every `u64` operand `x / n == x >> k` and `x % n == x & (n - 1)`; the halving induction and bit laws are closed implications so `bit_vector` carries each premise; only the absent CONSUMER's emission is out of scope |
| `proofs/verus/for_recovery.rs` | `transforms/for_recovery.rs` — the counter-while -> `Range` For recovery | 22 verified, 0 errors | landed P20, gated — the accepted ASCENDING shapes preserve the counter trace and trip count (`while_run == for_run`) through the `fires` guard; the escape guard, the structural refusals and the `end` table are pinned; the three earlier divergences are CLOSED in the transform and pinned as refusals (`descending_is_refused`, `the_continue_guard_refuses_the_stalling_body`, `the_gt_corner_is_refused`/`the_lt_corner_is_refused`: descending loops refused, a body with `continue` refused by a statement scan, `Lt` uses `checked_sub(1)` at `i64::MIN`) |
| `proofs/verus/bigint_range.rs` | `shir_passes/bigint_range.rs` — the big-integer range analysis (`big_arith_range`, its consumer contract) | 48 verified, 0 errors | landed P21, gated — `range_sound` (THEOREM OF RECORD): if `st` respects every interval in `env`, the interval `range_of(a, env)` reports bounds `ev(a, st)` — the analysis's own tree, evaluated in Python semantics (`//`/`%` floor, `**`, comparisons, conditional, `bhull` join). Built from the floor-div/mod characterisation on a positive divisor (`x == b*q + r`, `0 <= r < b`, `fmod == x % b`), residue bounds for a negative divisor, dividend/divisor monotonicity (via the sign-directed form `fdiv(x,b) == -((-x-1)/b)-1`), the four-corner product bound, the `%` sign rules and the `//` corner table under its `r0 > 0` guard. Refusals pinned (`/`, bitwise, `x % 0`, straddling divisor, non-positive `//` divisor, `**` non-point/oversized/negative exponent) beside the accepted table. Four counterexample theorems record real divergences: a `//` corner table is unsound once the divisor interval reaches 0 (`-6 // -1 = 6` vs corner max `1`), a `%` corner table is unsound even for negative divisors (`-8 % -5 = -3`), the `//` guard is conservative in the negative half (exhaustive probe: no counterexample), and `%`'s sign rule is an over-approximation (`[0,8]` vs true max `3`). The Isabelle cross-check (`proofs/BigIntRange/BigIntRange.thy`) could not be rebuilt here and is NOT part of the bar; the `**` digit-length caps, `Index`/`sizeof`/float-cast node refusals (they only refuse more) and the whole-program widening fixpoint are named out of scope in the model header |
| `proofs/verus/escape_classes.rs` | **verdict analysis**: `transforms/escape_classes.rs` `class_of` over the C consumer (`c_backend.rs:9929`) | 14 verified, 0 errors | landed, gated — see P12 |
| `proofs/verus/f32_narrow.rs` | **verdict analysis**: `transforms/f32_narrow.rs` form table + `operand_exact` | 10 verified, 0 errors | landed, gated — `verdict_is_exact` (THEOREM OF RECORD): every form `combine` accepts preserves f32-exactness for EVERY operand pair, with the two IEEE facts it cannot derive in `real` carried as named hypotheses (`zero_is_exact`, `negation_is_exact`); `verdict_exact_lit` is the literal lane, the fold stays a stated contract (`combine_exact_lit`). Mutant: `form_ok`'s `+` arm widened to every add is red at 9 verified / 1 error on the assertion that extracts the accepted form's zero. See P12 |
| `proofs/verus/optimize_stmts.rs` | `src/ir.rs::optimize_stmts` Pass 1 | 8 verified, 0 errors | committed `84bb46cb7`, local-only |
| `proofs/verus/optimize_fold.rs` | **Pass 0.5**: `fold_stmt`/`fold_arith_ast` + the `fold_bin_op`/`fold_un_op`/`pow_wrapping` tables | 23 verified, 0 errors | landed 2026-11-20, gated — refusal table + `pow_sq == pow` (mod 2^64). In-domain value half; wrap arms not modelled. Sync: `harness/fold-table-extract.sh` |
| `proofs/verus/optimize_pass05.rs` | `src/ir.rs` Pass 0.5: `pow_wrapping`, `fold_bin_op` (value + refusal arms); the `fold_arith_ast` RECURSION moved to the generated row below | 23 verified, 0 errors | gated — pass-0.5 |
| `proofs/verus/fold_arith_ast_pure.rs` | `src/ir.rs` **GENERATED**: `enum ArithAst` + `fn fold_arith_ast` emitted verbatim by `harness/verus-sync-foldarith.sh`; theorems `fold_identity` (no literal pair ⇒ unchanged) and `fold_value` (literal tree keeps its value) over the full recursion | 10 verified, 0 errors | gated 2026-11-21 — generated, not transcribed: §(b).4 tie |
| `proofs/verus/dead_fn_elim.rs` | `transforms/dead_fn_elim.rs` Passes 1–4 | 25 verified, 0 errors | committed `46ec35566`, local-only |
| `proofs/verus/dead_store_elim.rs` | `transforms/dead_store_elim.rs` core | 45 verified, 0 errors | committed `dbd0a5562`, local-only |
| `proofs/verus/redundant_store_elim.rs` | `transforms/redundant_store_elim.rs` (fixed) | 54 verified, 0 errors | landed, gated — see P1 |
| `proofs/verus/copy_propagation.rs` | `transforms/copy_propagation.rs` (substitution core) | 27 verified, 0 errors | in-tree 2026-11-09, gated — see P3 |
| `proofs/verus/function_purity.rs` | `transforms/function_purity.rs` (verdict) | 41 verified, 0 errors | in-tree 2026-11-09, gated — see P4 |
| `proofs/verus/test_lowering.rs` | `transforms/test_lowering.rs` (Tier-1 leaves) | 25 verified, 0 errors | in-tree 2026-11-09, gated — see P5 |
| `proofs/verus/test_lowering_stmt.rs` | **statement level**: the `test_lowering` run (store+status+trace) under the leaf hypothesis | 18 verified, 0 errors | landed 2026-11-20, gated — the middle rung the leaf model could not state; `$?`-reading chains refused by `refusal_keeps_the_test` |
| `proofs/verus/test_lowering_stmt.rs` | `transforms/test_lowering.rs` **statement level**: EVERY rewrite site (If/elsif, While, DoWhile, ForInit, statement-position `&&`/`||` chains) preserves the run — status + trace — under the SHIPPED scan's hypotheses (the arm-head rule of `lastexit_scan_top_read`) | 63 verified, 0 errors | committed 2026-11-21; hypothesis strengthened to the shipped scan 2026-11-23, gated — see P5 |
| `proofs/verus/string_folds.rs` | `interp_fold` + `default_empty_fold` (string folds) | 11 verified, 0 errors | in-tree 2026-11-09, gated — see P6 |
| `proofs/verus/arith_folds.rs` | `arith_normalize` + `bc_float_clean` (arith identities) | 11 verified, 0 errors | in-tree 2026-11-09, gated — see P6 |
| `proofs/verus/test_folds.rs` | `test_simplification` (self-comparison table) | 7 verified, 0 errors | in-tree 2026-11-09, gated — see P6 |
| `proofs/verus/capture_folds.rs` | `const_capture_fold` + `text_capture_fold` | 15 verified, 0 errors | in-tree 2026-11-09, gated — see P6 |
| `proofs/verus/list_folds.rs` | `brace_fold` + `affix_strip_fold` (list/affix) | 12 verified, 0 errors | in-tree 2026-11-09, gated — see P6 |
| `proofs/verus/textop_folds.rs` | `text_ops` pure literal arms | 15 verified, 0 errors | in-tree 2026-11-09, gated — see P6 |
| `proofs/verus/fbdev_gpu_batch.rs` | `transforms/fbdev_gpu_batch.rs` — a run of same-verb `GpuOp` dispatches becomes one dispatch whose payload is the run's lines | 36 verified, 0 errors | landed 2026-11-21, gated — see P13 |
| `proofs/verus/fbdev_gpu.rs` | `transforms/fbdev_gpu.rs` — a device write (`echo PAYLOAD > /dev/fb0/VERB`) is lifted to a `GpuOp` carrying the same path and line | 17 verified, 0 errors | landed 2026-11-21, gated — see P14 |
| `proofs/verus/fbdev_gpu_calls.rs` | `transforms/fbdev_gpu_calls.rs` — a lifted `GpuOp` becomes the `fb_*` call the same program would make: same path, same line, and the redirect's status | 20 verified, 0 errors | landed 2026-11-21, gated — see P15 |
| `proofs/verus/shir_pipeline_native.rs` | `transforms/shir_pipeline_native.rs` — a statement-position `pipeline(…)` call becomes the structured `Pipeline` statement when every stage is natively emulable: same stages, same order, no shell runner | 25 verified, 0 errors | landed 2026-11-21, gated — see P16 |
| `proofs/verus/grep_pcre.rs` | `transforms/grep_pcre.rs` — `grep -P 'PCRE'` → `grep -E 'ERE'`: the argv rewrite (flag word, `--` separator, pattern slot, operands) and the syntax-directed token table over the accepted fragment, with the refusal set; the PCRE↔ERE *language* equivalences are out of model and measured by the anchor | 47 verified, 0 errors | landed 2026-11-21, gated — see P17. Repaired a real defect: the dropped `--` separator made `grep -P -- -x` a usage error |
| `proofs/verus/fs_lift.rs` | `transforms/fs_lift.rs` — `[ A -ef B ]` / `-nt` / `-ot` / `-N A` becomes the three `fs.*` predicate nodes: every accepted operand is a plain variable read or one of the three static literal forms (so the node carries bash's path bytes), the operands keep their order and the flag its direction, and the three GNU truth tables (existence, dev/ino, strict `-N`, the missing-side rule) are stated independently of the lift | 26 verified, 0 errors | landed 2026-11-22, gated — see PLAN pass 10. 24/24 mutants red; 19/19 anchored shapes (12 accepted, 7 refused), compiled and run against bash |
| `proofs/verus/fs_cmd_lift.rs` | `transforms/fs_cmd_lift.rs` — a statement-position `exec rm/mkdir/touch` with plain literal words becomes the shared `FsCommand` node: the walk is TAG-ONLY (same command and argv at every leaf), a plain word carries no glob/expansion/quote/space byte, and the flag tables (`rm` f/r/R/d, `mkdir` p/v, `touch` none) are the renderer's; the node's own rendering is the pre-existing `native_fs_stmt` contract, measured by the anchor | 31 verified, 0 errors | landed 2026-11-22, gated — see PLAN pass 12. 27/27 mutants red; the anchor asserts the Rust emission is byte-identical with and without the lift (19/19 shapes) |
| `proofs/verus/text_filter_lift.rs` | `transforms/text_filter_lift.rs` — a pipeline of a static producer (`echo`/`printf`/`seq`/`cat PATH`) and the small text filters (`wc`/`head`/`tail`/`uniq`/`cut -d/-f`) becomes one `TextFilter` node: every stage is one all-literal call, the producer/filter tables are acceptance predicates, the emitted op list has one entry per filter in stage order, and a `;` in a carried path or delimiter (or a zero/empty/range cut field) refuses, because the node joins its ops with `;` | 30 verified, 0 errors | landed 2026-11-22, gated — see P18. 28/28 mutants red; 24/24 anchored shapes (9 accepted, 15 refused), compiled and run against bash |
| `proofs/verus/not_folds.rs` | `not_identity` (double-negation + rust-gated flip) | 13 verified, 0 errors | in-tree 2026-11-09, gated — see P7 |
| `proofs/verus/const_cmp_folds.rs` | `const_str_cmp_fold` (literal Eq/Ne + Not-wrapped + globMatch) | 14 verified, 0 errors | in-tree 2026-11-09, gated — see P8 |
| `proofs/verus/array_len_fold.rs` | `transforms/array_len_fold.rs` (`fold`) | 10 verified, 0 errors | landed, gated — see P2 |
| `proofs/verus/const_status_cond.rs` | `transforms/const_status_cond.rs` (7-row table) | 35 verified, 0 errors | landed, gated — see P2 |
| `proofs/verus/background_decide.rs` | `transforms/background_decide.rs` (THREAD/FORK verdict for `cmd &`) | 27 verified, 0 errors | **conditional, NOT Tier 1** -- subshell-vs-thread equivalence under a stated model (`&` inherits reads, discards writes, shares stdout). THE VERDICT (2026-11-09): `walk_ok_implies_intended` bridges the SHIPPED walk (`walk_self_contained`) to the proved-sound ordered rule -- its post-set keeps straight-line binds only, which is the monotonicity the `Seq` arm needs; `classify_thread_sound` then gives THREAD ⇒ identical bytes end to end over that walk, and `route_thread_is_sound` the same over the SHIPPED predicate (`is_thread_body`, body-text table), given only the insertion rule itself (`table_sound`). Refusal direction: `unclassified_stays_fork` / `absent_table_routes_fork` (no table or no entry ⇒ FORK -- the verdict never guesses) and `side_effect_stays_fork` (a file write or control transfer is never accepted, so it cannot enter the table). The refutation is kept as the pre-fix record: `shipped_check_is_unsound` proves the OLD `collect` set-comparison accepts `if [ -n \"$x\" ]; then x=1; echo 7; fi`, which prints 7 in the subshell and nothing on a fresh runtime; `intended_implies_shipped` proves the ordered rule refuses nothing that check accepts. `is_thread_body` still has zero call sites outside its own file, so this is a sound verdict ready to consume, not a live constraint: nothing miscompiles today, and the wiring is the remaining work. Excluded from the Tier-1 totals. |
| `proofs/verus/process_subst.rs` | `transforms/process_subst.rs` (fd-carrying `<( )` / `>( )` shapes) | 32 verified, 0 errors | **conditional, NOT Tier 1** -- the routing decision tree (`Mode` × `Consumer` × `stdin_only` × `SpecKind`, dispatched by `lower(...)`) is the law's semantic tree: the four non-CallForm PIn routes and all POut routes have identical file-store/output/status programs, so they are one `lower_pin_seq` / `lower_pout_seq` shape each plus dispatch theorems, not four identical per-shape proofs. For every PIn routing the consumer sees the producer's bytes and the temp is removed, except CallForm-on-failure where `and` preserves exec failure status but leaves the temp (pinned as a tradeoff); for every POut routing the producer reads the consumer's bytes after the consumer and the temp is removed. Refusals pinned: `Plain` not materialized, process mode needs `ok`, `stdin_only_command` table exact (`mapfile`/`readarray` only). Divergences/counterexamples (source untouched): `rm -f` clobbers `$?` on plain-sequence lowerings; POut-before-consumer and PIn-after-consumer orderings yield empty reads; fd/mode inversion yields empty consumer input (negative control). Mutants (restored): PIn Read/Fill swap, POut ReadProd/WriteTmp swap, `Rm` keeps status on the per-shape model; Fill/Read and WriteTmp/ReadProd swaps on the collapsed `lower_pin_seq`/`lower_pout_seq` each red at 31 verified/1 error. Excluded from the Tier-1 totals. |
| `proofs/verus/elim_trio.rs` | `const_condition_elim` + `unreachable_after_exit` + `merge_init_assignments` | 22 verified, 0 errors | landed, gated — see P9 |
| `proofs/verus/stray_reserved_word.rs` | `transforms/stray_reserved_word.rs` (a command NAMED `)` / `}` is a bash parse error) | 14 verified, 0 errors | landed 2026-11-20, gated — **pass-level**: `lower_matches_bash` for every program and fuel (prefix trace, status 2, no tail) against bash's parse-error semantics, with `gap_witness` holding the PRE-FIX IR behaviour (status 127, tail still ran) so the model cannot be "the pass agrees with the pass"; `lower_cons`/`truncation_is_load_bearing` pin the one-element abort and its token. The mutant that keeps the tail is 12v/2e on the two truncation obligations and still execution-equivalent — recorded as a code-size claim, not overclaimed as a status one. 4 pins mirror the source's 3 tests (plus the `}` token) |
| `proofs/verus/merge_init_assignments.rs` | `transforms/merge_init_assignments.rs` — **pass-level upgrade** of `elim_trio`'s (c) | 15 verified, 0 errors | landed 2026-11-20, gated — `lower_sound`: every program, every store, with the guards as STRUCTURE of `lower` (`is_literal`, same name, `!reads`, adjacency) instead of parameters, which is what `elim_trio` had. Dropping `!reads` is 14v/1e and dropping the name check 13v/2e, so the shipped guards are load-bearing; the reads and adjacency witnesses stay as obligations (a non-adjacent pair is observable, hence refused). Scope in-file: the pair shape only (no indexed/`asm` assignment shapes) |
| `proofs/verus/definedor_hoist.rs` | `shir_passes/definedor_hoist.rs` — `x = ${a:-b}` subject temp-hoist | 9 verified, 0 errors | landed 2026-11-20, gated — `hoist_matches_bash`: the hoisted pair writes the same `x` and performs the same evaluation count as bash's one-shot `${a:-b}`, with the temp as the only extra binding (stated, not hidden); `naive_renderer_is_the_bug` keeps the double evaluation as an obligation (1 vs 2 evaluations). Mutant binding the temp to `0`: 7v/2e. Freshness of `__sh2_dor_<n>` is a HYPOTHESIS in-file — a user variable of that name could collide; recorded as a limitation |
| `proofs/verus/frontend_int_lift.rs` | `shir_passes/frontend_int_lift.rs` — a numeric spelling becomes the numeric node | 33 verified, 0 errors | landed 2026-11-20, gated — `fold_preserves_text` is the value law and `lift_preserves_text` adds the pass's scope (A2-`Int` name, exactly one write, only the two definition shapes; any other statement is not walked). Three pieces of content, each pinned red: the spelling must be CANONICAL (a permissive parser folding `"07"` changes the text: 31v/2e); arithmetic folds only when every intermediate fits i64, and `checked_is_exact` proves an accepted value IS the mathematical one (a wrapping evaluator writes a different integer for `i64::MAX+1`: 28v/5e); a runtime-valued tree cannot be folded (treating the name as 0: 31v/2e). Identity pass 27v/6e |
| `proofs/verus/split_fold.rs` | `shir_passes/split_fold.rs` — `split[e]` → `e` for a provably no-op word split | 41 verified, 0 errors | landed 2026-11-20, gated — `fold_preserves_fields`: the fold preserves the word list and the carried text, for every expression and environment. The content is the licence: a whitespace-free NON-EMPTY value splits to exactly one word, and both halves are pinned by going red — whitespace-freedom alone folds an EMPTY value, which bash reads as ZERO words (the measured 2026-11-05 bug: `z=""; set -- $z` was C 1 word / bash 0), and non-emptiness alone folds a spaced value. Mutants: no non-emptiness 36v/5e, no whitespace check 38v/3e, identity 33v/8e, either-half 34v/7e. The custom-IFS gate and the element-position carve-out are their own modelled gates with pins |
| `proofs/verus/frontend_capture_fold.rs` | `shir_passes/frontend_capture_fold.rs` — frontend `capture(echo WORD)` → literal | 18 verified, 0 errors | landed 2026-11-20, gated — `fold_preserves_value`: the fold never changes the bytes, for every expression and every environment. The two bash facts that make it true are pinned: command substitution STRIPS trailing newlines (`$(echo hello)` is `hello`, so the printed `hello\n` is a different value) and `echo -n` prints no newline (its verdict cannot be the plain-echo one); a runtime word must stay a capture (two environments disagree). Completeness + idempotence are separate obligations so an identity pass cannot satisfy the law. Mutants: identity 15v/3e, keep the newline 14v/4e, fold `-n` bodies 17v/1e, fold runtime words 15v/3e |
| `proofs/verus/echo_fold_output.rs` | `shir_passes/echo_fold.rs` — a constant `echo` becomes the native `Output` node | 31 verified, 0 errors | landed 2026-11-20, gated, **bash-faithful after the `\c` repair** — `fold_preserves_output`: for every all-literal word list and every environment, `out_bytes(fold(ws), env) == out_bytes(S::Echo(ws), env)`; the folded node prints exactly what `echo` prints, with NO hypothesis carved out for any `\c` case. The content is the three decisions — the flag scan (leading literal `-n`/`-e`/`-E`, `--` consumed and ending the scan), the one-space join, and the shared `echo_esc_cut` table (`\n \t \r \\` decode, an unknown escape keeps its backslash, `\c` truncates the text AND the newline) — each pinned by a witness and measured red: newline baked into the text 18v/13e; join without the space 29v/2e; `-e` ignored 25v/6e; `--` scanned past 29v/2e; a runtime word folded as the empty placeholder 28v/3e; `\c` not truncating 27v/4e; and the pre-repair shape that KEEPS the trailing newline after `\c` 27v/4e (trapped by `fold_preserves_output`, `escape_c_truncation_is_load_bearing`, `dash_c_shapes_match_bash` and `cut_newline_is_load_bearing` — named obligations, not a parse error). The four neighbouring shapes are pinned to bash's measured bytes: mid-text (`echo -e 'ab\ccd'` → `ab`), the last escape (`'ab\c'` → `ab`), after an already-truncated payload (`'a\cb\c'` → `a`) and `\c` as the only escape (`'\c'` → nothing), each with the no-`\c` control keeping its newline. Completeness (`fold_leaves_nothing`) and idempotence stay separate obligations, so an identity pass is red. The repair lives in the shared unescaper: `echo_esc_cut` returns `(text, cut)` and EVERY newline-deciding consumer honours it — `fold_to_output`, the Perl renderer's literal path (`ir.rs`), the Rust renderer's compile-time `const_echo_text`, and the emitted runtime `__sh_echo_esc` / `__sh_print_words` / `__sh_echo_line`. The redirect (`> file`) and `printf` halves of the pass are out of scope — separate laws over separate tables (`redirected_output_to_writefile`; `constant_printf`/`printf_s_fold`), not instances of this one |
| `proofs/verus/scoped_hoist.rs` | `shir_passes/scoped_hoist.rs` — a single-assignment main-scope name moves from the global cell to a `let` | 21 verified, 0 errors | landed 2026-11-20, gated — `hoist_preserves_output`: for EVERY event sequence, `go(evs, hoist(evs), bindable(evs), empty(), empty()) == go(evs, Home::Global, bindable(evs), empty(), empty())`, with `bindable` (whether the renderer emits the `let`) a PARAMETER of the theorem rather than an antecedent on the shape, so the word-text-only case no renderer binds is covered in the `bind=false` instantiation instead of being carved out. The census is the content and every arm is pinned by a witness whose two homes print different bytes, then measured red: another scope's read 19v/2e, an env read 19v/2e, a second write 19v/2e, a dynamic store 19v/2e, a read before the assignment 17v/4e, a self-referential RHS 18v/3e, a word-text-only condition read 16v/5e, identity 17v/4e — all `assertion failed` / `postcondition not satisfied`, never `E0xxx`, with `law_holds_at_every_witness` refuting a widened census through the law itself rather than only through the agreement lemma. Completeness (`a_conditional_reader_is_hoisted`, `eligible_implies_hoisted`, `a_plain_reader_is_not_hoisted`, `word_read_beside_ir_read_is_hoisted`) is stated separately, so an identity pass is red. The model forced a REPAIR: a word-text-only read (`test -n \"$s\"`) no longer satisfies `read_in_cond` (`word_text_read`), because no renderer's binding census sees a word text — before the repair the emitted Rust had no `let` (`E0425`) and the C shape double-declared `s`. 12/12 byte-anchored runs (real bash vs real generated Rust, `cmp`, `W` empty and `x`) agree; the boundary shape is recorded as a REFUSAL whose Rust fails with exactly `E0425`. The renderer-side census gap is out of this rung |
| `proofs/verus/string_accumulator.rs` | `transforms/string_accumulator.rs` — a `v="$v$seg"` loop becomes a chunk array + one post-loop join (estree), a length mirror in C | 22 verified, 0 errors | landed 2026-11-20, gated — `string_accumulator_preserves_output`: for EVERY statement trace, `go(evs, acc_ok(evs)) == go(evs, false)`, with `acc_ok` computed FROM the trace (`has_append`, no non-literal init, every append rewritable, no read while an append is outstanding). The chunked side defers the concatenation (`joined`) and materializes it once at the join; the eager side re-concatenates, and the reading events must see the same bytes. Mutants all red: identity 20v/2e, stale read 19v/3e, unrewritable append 19v/3e, non-literal init 19v/3e, no-has_append 21v/1e, flag-everything 16v/6e, no-seed 18v/4e, join-by-stale 17v/5e — named obligations, never `E0xxx`. Two defects the model forced, both repaired: `body_reads_var_nonleading` exempted a self-append whenever ANY target named the var while `lower` rewrites only a single scalar target, so a multi-target (and, separately, an INDEXED `v[i]=`) self-append was accepted but not rewritten and the post-loop join overwrote it. 11 end-to-end bash-vs-generated-C comparisons agree under `MALLOC_PERTURB_` (`_alen_` mirror active in 5), plus a reference-semantics test that the lowered chunks concatenate to the eager text |
| `proofs/verus/sync_ok_loops.rs` | `transforms/sync_ok_loops.rs` — the ESTree scheduling verdicts (`sync_ok` = one sync chunk, `batch_ok` = chunks of BATCH 1024 with a yield between) | 24 verified, 0 errors | landed 2026-11-21, gated — `chunked_emission_preserves_order`: for EVERY body, start index, iteration count and checkpoint factor `k >= 1`, `batch(b,i,n,k) == eager(b,i,n)` (k = 1 is the per-iteration await, k = BATCH the checkpointed form, k >= n one chunk — so all three strategies emit identical bytes). The census claims are separate obligations: `sync_ok_implies_finite`, `cheap_is_within_budget` + `sync_ok_implies_budget` (trip count x (body + per-iteration overhead) <= 200 ms), `batch_ok_implies_sync_executable`, `batch_factor_is_a_power_of_two` (`BATCH & (BATCH-1) == 0`). The one hypothesis is stated, not assumed: a data-dependent while terminates; a constant-true one is refused. Mutants red: identity 21v/3e, flag-everything 18v/6e, no finiteness 21v/3e, Spins-is-finite 22v/2e, no budget 19v/5e, budget x1000 20v/4e, no per-iteration overhead 21v/3e, batch without executability 21v/3e, BATCH 1024->1000 22v/2e — named obligations, never `E0xxx`. Three defects repaired: `const_true_like` did not recognize `(( 1 ))`/`[ 1 ]` (parsed as `exec "let"` / `test`), so an infinite output-free while was marked full-sync (no yield — the exact freeze the finiteness rule forbids); the async-region verdict set was POINTER-keyed while producer bodies are CLONED into arrows, so a loop inside `( … )` / `$( … )` kept the native (uncapped) form; and the budget priced only the body, making `n * 0` pass for any trip count. 9 bash-vs-generated-C comparisons under `MALLOC_PERTURB_` agree 8/9, the one divergence reproducing on the pre-change baseline (a pre-existing C capture bug); the ESTree consumer is anchored structurally, not executed (no JS engine on this host) |
| `proofs/verus/loop_return_lift.rs` | `transforms/loop_return_lift.rs` — `echo "$v"; return` inside a loop becomes `ret="$v"; flag=1; break` plus a post-loop `if (( flag == 1 )); then echo "$ret"; else <post>; fi` | 22 verified, 0 errors | landed 2026-11-21, gated — `the_lift_preserves_the_observable`: for EVERY iteration sequence, post-loop body, trailing body and placement, `go(in_function, it, post, tail, census(in_function, tail)) == go(…, false)`, with `census = in_function && tail.len() == 0` computed FROM the placement (a top-level or non-tail loop takes both sides unchanged). One obligation per load-bearing rule: `captures_the_matching_iteration` (the printed value is the FIRST matching iteration's, captured at the echo point — re-reading the loop variable after the break reads the NEXT element) and `stops_at_the_first_match` (the flag is set exactly when an iteration matched and the run stops there; `the_break_really_stops_the_loop` pins the iteration count). Mutants all red, named obligations, never `E0xxx`: identity/no-lift 20v/2e, drop `tail == 0` 17v/5e, drop `in_function` 19v/3e, accept everything 15v/7e, drop the flag/break stop rule 16v/6e, keep iterating with the first capture 20v/2e (the stop pin), capture the next element 17v/5e, drop the post arm 18v/4e. Three defects the model forced, all repaired: the echo value was re-evaluated AFTER the loop (`found 3` where bash prints `found 2`), the lift fired on a non-tail loop (an `echo unreachable` ran) and at the TOP LEVEL (`local` invalid; the C output failed to build with `redefinition of '__sh2_found'`). 6/6 bash-vs-generated-C byte comparisons agree under `MALLOC_PERTURB_` (lift fired in 3, correctly refused in 3, including the herestring `while read` wrapped in a redirect); the top-level `return` divergence reproduces with the pass a NO-OP there (0 `__sh2_found`), so it is the C renderer's own lowering, and the ESTree path is anchored structurally, not executed (no JS engine on this host) |
| `proofs/verus/fuse_fill_consume.rs` | `transforms/fuse_fill_consume.rs` — a `a[i]=F` fill loop followed by an `s+=a[i]` consumer loop collapses to the consumer evaluating `F` directly; the array disappears | 37 verified, 0 errors | landed 2026-11-21, gated — `the_fusion_preserves_the_observable`: for EVERY fill/consumer trace (any store/read key, conditionally executed stores, any scalar environment, any gap writes, any other array use), `go(t, census(t)) == go(t, false)`, with `census` computed FROM the trace — six conjuncts, one obligation each: `all_stored`, `affine_fill` (the store index IS the counter value), `affine_read`, `same_header`, `stable` (no gap write touches a free name of `F`) and `alone`. The rule obligations are `the_read_value_is_preserved`, `a_stored_value_is_the_expression_at_its_iteration` and `the_gap_does_not_change_the_expression`. Mutants all red, named obligations, never `E0xxx`: identity/no-fuse 1e, drop each census conjunct (4e/5e/4e/4e/4e/3e), accept-everything 6e, `arr_at` ignoring stores 1e, `apply` ignoring the gap 1e, forwarding at the fill-time counter 1e. One defect the model forced, repaired: arithmetic EFFECTS (`x=7` inside a consumer RHS or a gap statement) were not counted as writes, so a forward that read `x` produced `7 7` where bash prints `2 7`; evaluation-time effects now veto, pinned by five failing-first tests (plus a scratch-effect precision control). 14/14 bash-vs-generated-C runs agree under `MALLOC_PERTURB_` 170 and 85 — 4 lifted (array removed, exit statuses 0/4), 8 refused and 2 no-match fall-throughs — all byte-identical. |
| `proofs/verus/text_ops_planner.rs` | `transforms/text_ops_planner.rs` + the `wc -l` candidates in the shared planner module — `echo TEXT | wc -l` becomes the composition the backend manifest selects (`RegCount(TEXT)+1` on regex backends, `ArrayLen(Split(TEXT))` on C) | 11 verified, 0 errors | landed 2026-11-21, gated — `the_rewrite_preserves_the_count`: for EVERY text, recognizer verdict and manifest, the printed count equals bash's `newlines(TEXT) + 1`; the recognizer's verdict is an input to `go`, so a refused shape takes the unchanged-pipeline branch, with no shape antecedent. One obligation per composition (`regex_candidate_counts_the_line`, `split_candidate_counts_the_line`) plus the pre-fix pins (`the_pre_fix_regex_count_is_one_short`, `the_pre_fix_split_drops_the_empty_line`). Mutants all red, named obligations, never `E0xxx`: drop the terminator 3e, count it twice 3e, the pre-fix empty split 3e, `newlines+2` 3e, forget the field 3e, count byte 97 1e, spec reverted to the pre-fix meaning 5e, split reusing the regex composition 3e, the pre-fix pin loosened 1e. FOUR defects the model forced, all repaired: (1) `RegCount` counted the echo ARGUMENT, so `echo a \| wc -l` printed 0 where bash prints 1 — one short for every word; the planner adds the terminator. (2) The Perl RegCount node rendered a LIST assignment (`() = (…)`), so the `+1` made it print nothing; scalar context is now forced at the node. (3) The C split primitive said 0 fields for the empty word, so `echo "" \| wc -l` printed 0 (bash 1). (4) The C emitted for the rewritten program did not compile (`unknown type name '_sh_vbuf'`): the vbuf type lived only in the shell-runtime block, whose last user the planner removes. 12/12 bash-vs-generated-C-and-Perl runs agree under `MALLOC_PERTURB_` 170 and 85 — 4 lifted, 6 refused, 2 transform-disabled fall-throughs; the ESTree backend is proved but not executed (no JS engine on this host). |
| `proofs/verus/split_inplace.rs` | `shir_passes/split_inplace.rs` — the C renderer tokenizes the source var's OWN buffer instead of copying it | 29 verified, 0 errors | landed 2026-11-20, gated — `split_in_place_preserves_output`: for EVERY event sequence, `go(evs, inplace_ok(evs), …) == go(evs, false, …)`, with `inplace_ok` computed FROM the sequence (no antecedent on the shape; a refused program takes both sides with the flag `false`). The census is the content and every arm is pinned by a witness carrying its two concrete traces, then measured red: a body read 26v/3e, a body store 26v/3e, a later read 26v/3e, a later wild statement 26v/3e, an export 26v/3e, a function mention 26v/3e, a later store that outlives a word read 26v/3e, the buffer-ownership rule 28v/1e, identity 27v/2e and flag-everything 17v/12e — all `assertion failed` / `precondition` / `postcondition not satisfied`, never `E0xxx`, with `law_at_the_refusal_witnesses` refuting a widened census through the law itself. Two defects the model FORCED, both repaired: (1) the C for-in arm had no `Ext(Split)` case, so the rewrite emitted `/* TODO(unsupported): for item type */` and DELETED the loop (`for w in \"$1\"` printed nothing); the arm now splits the variable's own heap buffer when the flag is set and keeps the copying form otherwise; (2) the census allowed a store after the loop even when the loop variable was read later, which destroyed the words bash keeps — measured `last=\x05` instead of `c` — so a later store now requires no later read of the loop variable; and a source the program never stores is refused (its buffer is `getenv`/`argv` storage, not program memory). 35 end-to-end bash-vs-generated-C comparisons (`cmp`) agree, including the UAF shapes under `MALLOC_PERTURB_` |
| `proofs/verus/fbdev_gpu_elim.rs` | `transforms/fbdev_gpu_elim.rs` — drop consecutive exact-duplicate GpuOps | 21 verified, 0 errors | landed 2026-11-20, gated — `elim_preserves_visible`: the states the program OBSERVES (every `Read` plus the final state) are identical before and after the elimination, so dropping a write is allowed exactly because nothing observes it; `non_consecutive_duplicate_is_load_bearing` is the naive alternative going red (`Op(1); Op(2); Op(1)` read sees 1 under the pass, 2 under "drop every repeated write"); idempotence via `dedup_free`. Mutants: naive dedupe 13v/8e, ignore the op identity 19v/2e, identity pass 17v/4e. Observers = `Read` + final state, one flat list, reachability/corpus recorded as hypotheses |
| `proofs/verus/capture_node_fold.rs` | `transforms/capture_node_fold.rs` — `capture` call → first-class node | 20 verified, 0 errors | landed 2026-11-20, gated — `fold_preserves_output` (carrier law: same substitution bytes for every expression, conditional on the backends' two arms agreeing, stated in-file); `words_position_fold_would_glue` is the load-bearing refusal (bash splits a `$( )` result in WORD position, the node does not: 2 args vs 1 for `a b`); `status_read_blocks_the_fold` keeps a `$?` body on the call spelling; `fold_leaves_no_foldable_call` is completeness over every value position. Mutants: fold the word spelling 18v/2e, drop `$?` guard 18v/2e, drop Arrow guard 18v/2e, miss a `Cat` child 17v/3e |
| `proofs/verus/typeset_attrs.rs` | `transforms/typeset_attrs.rs` — live `-i`/`-l`/`-u` attributes | 29 verified, 0 errors | landed 2026-11-20, gated — `rewrite_matches_bash`: the emitted `int(arith(TEXT))`/`lc`/folded literal stores exactly what bash stores under the same attribute, for EVERY attribute and text; `-il` coerces to the integer before folding (`fold_sees_the_coerced_value`), `042` is octal 34 and the leading-zero refusal is load-bearing (`octal_fold_is_wrong`), ordering/`-lu`/`-r`/expanded-RHS refusals pinned (4 source tests mirrored). Mutants: order-ignoring `attrs_at` 28v/1e, IL folded the wrong way 28v/1e, no-attribute coercion 27v/2e; leading-zero acceptance rejected at simplification (`42 == 34`). `arith`/`lc`/`uc` agreeing with bash are stated runtime contracts |
| `proofs/verus/inline_pure_fns.rs` | `transforms/inline_pure_fns.rs` — `fnCall` of a single-expression pure leaf | 15 verified, 0 errors | landed 2026-11-20, gated — `inline_preserves`: value + effect count preserved under the pass's purity check PLUS the read-disjointness it does NOT check; `capture_witness` keeps that hazard as an obligation (a body writing a name the argument reads returns the new value where bash's call returns the old), `double_effect_witness` keeps the impure-argument double run. Mutants: off-by-one substitution 10v/5e, dropping purity 14v/1e. NOT registered in `transforms::all()` (parked offer) |
| `proofs/verus/cat_heredoc.rs` | `transforms/cat_heredoc.rs` — literal `cat <<EOF` → `Output` | 13 verified, 0 errors | landed 2026-11-20, gated — `lift_matches_bash`: emitted bytes equal bash's for every environment whenever the pass fires (including interpolating-but-expansion-free bodies); the guards are pinned (fd 0, one redirect, `heredoc` not `heredoc-tabs`, no operands) and the expansion refusal keeps its witness (`$x` printed raw where bash expands). Mutants: drop expansion guard 10v/3e, drop mode check 12v/1e. Pins mirror 4 of the source's 8 tests |
| `proofs/verus/builtin_lift.rs` | `transforms/builtin-lift.rs` — `exec` → `builtin` for the namespace table | 12 verified, 0 errors | landed 2026-11-20, gated — soundness (`lift_preserves`) holds exactly because only table names are lifted (off-table lifting red at 9v/3e), completeness (`lift_reaches_every_position`) covers the missed-recursion-arm class (forget `Nested`: 11v/1e), dynamic command names are never lifted. The runtime half — a table name's native op matches the external binary — is the namespace contract, an in-file model assumption |
| `proofs/verus/slice_identity.rs` | `transforms/slice_identity.rs` (zero-offset fold) | 10 verified, 0 errors | landed, gated — see P10 |
| `proofs/verus/case_lowering.rs` | `transforms/case_lowering.rs` (dispatch) | 29 verified, 0 errors | landed, gated — see P10 |
| `proofs/verus/elseif_flatten.rs` | `transforms/else_if_flatten.rs` (chain) | 22 verified, 0 errors | landed, gated — see P11 |
| `proofs/verus/seq_range.rs` | `transforms/seq_range_for.rs` (seq words) | 11 verified, 0 errors | landed, gated — see P11 |
| `proofs/verus/ternary_desugar.rs` | `transforms/ternary_desugar.rs` (cond normalize) | 9 verified, 0 errors | landed, gated — see P11 |
| `proofs/verus/escape_classes.rs` | **verdict analysis**: `transforms/escape_classes.rs` `class_of` over the C consumer (`c_backend.rs:9929`) | 14 verified, 0 errors | landed, gated — see P12 |
| `proofs/verus/f32_narrow.rs` | **verdict analysis**: `transforms/f32_narrow.rs` form table + `operand_exact` | 10 verified, 0 errors | landed, gated — `verdict_is_exact` (THEOREM OF RECORD): every form `combine` accepts preserves f32-exactness for EVERY operand pair, with the two IEEE facts it cannot derive in `real` carried as named hypotheses (`zero_is_exact`, `negation_is_exact`); `verdict_exact_lit` is the literal lane, the fold stays a stated contract (`combine_exact_lit`). Mutant: `form_ok`'s `+` arm widened to every add is red at 9 verified / 1 error on the assertion that extracts the accepted form's zero. See P12 |
| `proofs/verus/c_eqne_emit.rs` | **C generator**: `c_backend.rs` `expr()` Eq\|Ne arm (`str_cmp_valued` decision) | 11 verified, 0 errors | landed, gated — see `C_UB_PROOF.md` §14a |
| `proofs/verus/c_checked_arith.rs` | **C generator**: `c_backend.rs` checked i64 tier (`tiered_i64_expr` / `tiered_store_general` + spec arm) | 38 verified, 0 errors | landed, gated — see `C_UB_PROOF.md` §13 |
| `proofs/verus/c_arr_cap.rs` | **C generator**: `array_fixed_caps` / `array_cap()` sizing + the reset emitter's write guard | 13 verified, 0 errors | landed, gated — corpus scan `harness/c-arr-cap-scan.sh`: 555/563 examples rendered, 72 fixed tables, 0 bulk > cap, 0 at-cap above their bulk (see PLAN 2026-11-09) |
| `proofs/verus/i32_emit.rs` | **verdict → render decision**: `transforms/i32_provable.rs` `arith_abs_bound`/`exact_i32_bound` over the C tier's fast path (`c_backend.rs` `tiered_i64_expr` + `plain_i64_expr`) | 20 verified, 0 errors | landed, gated — **measured inert** (0/896 corpus files reach it; see PLAN 2026-11-09) |
| `proofs/verus/i32_bounds_sync.rs` | **the live i32 estimator**: `transforms/i32_provable.rs` `arith_abs_bound` / `arith_is_i32` / `exact_i32_bound` | 17 verified, 0 errors | landed 2026-12-09, gated — REPLACES the 2026-11-08 transcript, which kept `?`, the `cap` closure and `checked_*` verbatim and so never compiled. `bound_sound` (THEOREM OF RECORD): `bound(a) == Some(b) && ev(a) == Some(v)` implies `-b <= v <= b`, and `bound_range` gives `0 <= b < 2^31`, so an accepted subtree cannot overflow i32 at ANY intermediate node — the licence `i32_emit.rs`'s consumer relies on. Composition is load-bearing and pinned: three leaves under 2^30 multiply to 2^87 and are refused, two maximal literals add to `2^31-2` and are accepted, and `(2^30-1)*3` is refused by the `cap` (`mutant_cap_removed_breaks_range`). Negative controls: the cap-removed, op-swapped and identity mutants. Refused variants (`Var`/`Index`/`Assign`/`IncDec`/`Sizeof`/`Cast`) are outside the algebra by construction (every one answers `None`) |
| `proofs/verus/c_process_subst.rs` | **C renderer**: `c_backend.rs`'s `__ps_tmp` temp routing + `ps_cleanup_tmps` / `emit_ps_cleanup` unlink, as the rendering of `transforms/process_subst.rs` | 16 verified, 0 errors | landed 2026-12-09, gated — REPLACES a stub that was one physical line of literal `\n` with undefined types (`ShIrStmt`, `SpecKind`, `C::temp_file_count()`), so it never compiled. `render_in_preserves_output` / `render_out_preserves_input`: for every byte sequence the consumer sees exactly the producer's bytes (and the producer the consumer's), the temp is unlinked and the status is `rm`'s 0; `render_agrees_with_lower` is the bridge to the shIR lowering's observable, which the sibling `process_subst.rs` model does not state. Negative controls: binding fd 1 for the consumer (the swap) reads EMPTY, a missing `rm -f` leaves residue, a write before `dup2` is dropped, and a producer reading before the consumer writes gets empty bytes. Scope: the routing decision tree, not the emitter's text |
| `proofs/verus/arith_cmdsub.rs` | **py-only post-transform**: `transforms/arith_cmdsub.rs` `transform_program` / `lift_text` / `capture_of` / `lift_args` — `$(( … $(cmd) … ))` becomes an `arith` call with a `Capture` argument per substitution (called from `python_backend.rs:1304`) | 30 verified, 0 errors | landed 2026-12-09, strengthened the same day, gated — THEOREM OF RECORD `bind_sound`, with NO freshness premise: for every expression, variable environment and capture list covering its substitution sites, the transform either refuses (`lift_guarded == None`) or returns a rewrite with the same value, so the colliding input is inside the law in the refusal arm. The fix: `lift_text` refuses any arithmetic text containing `__sh_acap`, because the renderer binds `__sh_acap{i}` and a user variable of that name would be silently overwritten; the prefix test also covers names beyond the capture count. `guarded_implies_fresh` makes freshness a conclusion, not a premise; `arg_count_is_splices` ties the capture-argument count to the substitution count. Negative controls: swapped capture order (`2-3` becomes `3-2`), a forgotten counter that reuses placeholder 0 (`2+5` becomes `4`), a dropped operand, and the PRE-FIX control `mutant_prefix_check_removed_diverges` (user `__sh_acap0`: bash `100+3=103`, pre-fix lift `7+3=10`, fixed transform refuses). Pins: nine, all nine the pass's own unit tests, executed (9/9 PASS). Scope: the expression algebra and the three `capture_of` refusals; `run_spec`'s static-capturability law is proved in `run_spec.rs` (manifest `run_spec_sync.txt`), and `$(( … ))` nested arithmetic is not a substitution |
| `proofs/verus/run_spec.rs` | `shir_passes/run_spec.rs` — the shared static-run decision (`run_spec`, `run_spec_parts`, `run_spec_branch`, `run_spec_capture`) | 35 verified, 0 errors | landed 2026-12-17, gated — THEOREMS `accepted_is_representable` (one literal-head command, valid channels, never stdout beside stderr), `capture_iff_representable` (the four `is_capture` guards exactly) and `builtin_head_requires_exec_verdict` (builtin head needs `execable`, literal argv and the program-equivalence table); negative control drops the stdout refusal; 22 pins, all 22 mapped to the module's own tests |
| `proofs/verus/text_ops_field_spec.rs` | `transforms/text_ops.rs` — the real `parse_field_spec` decision for `cut -f LIST` (comma parts, first-dash split, u32 endpoints, open range needs count, zero/reversed/non-numeric refusals, dedup, sort, clamp) | 24 verified, 0 errors | landed 2026-12-24, gated — the source primitives (`str::split(',')` / `split_once('-')` / `u32::parse`) are unfolded into `Seq<char>` decisions with no unstated parser assumption; `range_seq_is_sorted_unique` is general, and the legal (`1-3`, `3,1`, `2,2-3`, `2-`, `1-5` clamped, empty selections) and refusal (`4-2`, `0`, `1,x`, `2-` without count, `""`, `1,,`) pins are computed. `gen_text_ops_field_spec.py` re-extracts the decision shapes and order from the source and fails if they drift |
| `proofs/verus/text_ops_decisions_spec.rs` | `transforms/text_ops.rs` — the five remaining real helper decisions: `decode_tr_escapes`, `tr_class_members`, `decode_echo_escapes`, `seq_text`, `head_count` | 17 verified, 0 errors | landed 2026-12-24, gated — `parse::<i64>` is unfolded over `Seq<char>` (ASCII sign + digits, exact i64 range) and the escape/octal/hex/class/arg-shape/range decisions are stated as `Seq` specs. Pins cover the owned `tr` escape table and unknown/trailing refusals, the three whole-set classes and mixed/unknown refusals, every fixed echo escape plus octal/hex/NUL/`\x`/`\c`/`\u`/`\U` cases, `seq` 1/2/3-operand and descending/reversed/step-0/overflow shapes, and `head` `-n`/`-c`/`-K`/malformed/skip cases; `seq_loop_step1_over_budget` proves the 4096-line refusal. Not modelled: IR shape extraction, `str::trim`, and rendered text bytes. `gen_text_ops_decisions_spec.py` re-extracts all five source anchor sets and order |
| `proofs/verus/parse_find_args_spec.rs` | `transforms/text_ops.rs` — the real `parse_find_args` decision for `find ARGS \| wc -l`: one path, `-type f\|d`, `-maxdepth N` parsed as `i64`, one `-name` glob | 8 verified, 0 errors | landed 2026-12-25, gated — accepted and refusal shapes are computed pins; `accepted_path_is_an_arg` is general (any accepted path is one of the arguments); `parse::<i64>` is unfolded over `Seq<char>`; `gen_parse_find_args_spec.py` re-extracts the decision shapes and order from the source |
| `proofs/verus/try_lower_sort_spec.rs` | `transforms/text_ops.rs` — the real `try_lower_sort` decision for `sort ARGS`: `-n`/`-r`/`-u`/`-f`, combined short flags, `-t X` one-char separator, `-kN` positive `u32` field with separator | 9 verified, 0 errors | landed 2026-12-25, gated — accepted and refusal shapes are computed pins; `accepted_args_are_literal` is general; `parse::<u32>` is unfolded over `Seq<char>`; a `-k` numeric overflow refuses in both the `| sort` and standalone `sort FILE` parsers, and the refusal is pinned; `gen_try_lower_sort_spec.py` re-extracts the decision shapes and order from the source |
| `proofs/verus/try_lower_uniq_spec.rs` | `transforms/text_ops.rs` — the real `try_lower_uniq` decision for `uniq ARGS`: `-c` count, `-s N` non-negative `i64` skip, literal args only | 7 verified, 0 errors | landed 2026-12-25, gated — accepted and refusal shapes are computed pins; `accepted_args_are_literal` is general; `parse::<i64>` is unfolded over `Seq<char>`; a leading `+` (`+3`) is accepted as Rust parses it, and a leading-dash operand (`-0`, `-3`) refuses as GNU getopt does; both are pinned; `gen_try_lower_uniq_spec.py` re-extracts the decision shapes and order from the source |
| `proofs/verus/try_lower_xargs_spec.rs` | `transforms/text_ops.rs` — the real `try_lower_xargs` decision for bare `xargs`: no args, literal word, offered `StringTrim`, trimmed text with no internal newline/tab/vertical tab/form feed/double space | 10 verified, 0 errors | landed 2026-12-25, gated — accepted and refusal shapes are pins; `accepted_means_ok`, `accepted_shape`, `clean_accepts` and `dirty_refuses` are general; the six POSIX isspace bytes (the `StringTrim` renderers' class, NBSP kept) are unfolded over `Seq<char>` (`is_ws`, `trim_start_from`, `trim_end_from`) and the forbidden-run check is a recursive range decision (`has_forbidden_range`); edge-trim cases (trailing newline/tab/vertical tab/form feed accepted), NBSP + newline refused, and an internal vertical tab or form feed refused are pinned; `gen_try_lower_xargs_spec.py` re-extracts the decision shapes and order from the source |
| `proofs/verus/try_lower_head_tail_spec.rs` | `transforms/text_ops.rs` — the real `try_lower_head_tail` argument decision for `head`/`tail ARGS`: `-n N`, `-c N`, attached `-5`/`-c5`, plain-digit counts, default 10, trailing flag with no operand, line-mode overflow as a string count | 8 verified, 0 errors | landed 2026-12-25, gated — accepted and refusal shapes are computed pins; `accepted_args_are_literal` is general; `parse_digits_from` unfolds the digit parse over `Seq<char>` with the exact `i64::MAX` bound and `all_digits_from` is recursive so the pins compute; quirks (trailing `-n`/`-c` keeps the count, line-mode overflow accepted) are pinned; `gen_try_lower_head_tail_spec.py` re-extracts the decision shapes and order from the source |
| `proofs/verus/try_lower_wc_spec.rs` | `transforms/text_ops.rs` — the real `try_lower_wc` flag decision for `wc ARGS`: literal `-`-leading words only, `-c`/`-m` chars, `-l` lines, `-w` words, unknown letters ignored, exactly one mode | 7 verified, 0 errors | landed 2026-12-25, gated — accepted and refusal shapes are computed pins; `accepted_args_are_literal` is general; mode selection is a three-boolean mask (`-cm` is one mode, `-lq` is line mode, `-cl` refuses); `gen_try_lower_wc_spec.py` re-extracts the decision shapes and order from the source |
| `proofs/verus/try_lower_grep_spec.rs` | `transforms/text_ops.rs` — the real `try_lower_grep` decision for `grep ARGS`: every argument literal (`IrExpr::Str` or single-literal interpolate), exactly `-q` plus one literal pattern, offered `StringContains`; any non-literal argument refuses | 8 verified, 0 errors | landed 2026-12-25, gated — accepted and refusal shapes are computed pins; `accepted_means_ok`, `accepted_shape`, `accepted_is_q_pair` and `non_literal_refuses` are general; `all_literal` is a recursive spec function over `Seq`; the old `filter_map` drop of non-literal arguments is fixed and pinned as a refusal; `gen_try_lower_grep_spec.py` re-extracts the decision shapes and order from the source |
| `proofs/verus/try_lower_cut_spec.rs` | `transforms/text_ops.rs` — the real `try_lower_cut` decision for `cut ARGS`: every argument literal, `-d`/`-f` attached or separate, `-s`, last `-o` output delimiter, and the `-c`/`-b`/`--` refusal | 13 verified, 0 errors | landed 2026-12-25, gated — accepted and refusal shapes are computed pins; `accepted_means_ok`, `accepted_args_are_literal`, `accepted_shape`, `non_literal_refuses` and `unsupported_refuses` are general; the literal filter `all_literal`/`lits_of`, the scan `cut_scan`, the unsupported-flag check `has_unsupported` and the `-o` loop `last_output_delim` are recursive spec functions over `Seq`; `parse_field_spec` and the field-count/empty-selection verdict is the `fields_accepted` boolean input (proved in `text_ops_field_spec.rs`); the bare `-d` consuming `-f1` quirk is pinned; `gen_try_lower_cut_spec.py` re-extracts the decision shapes and order from the source |
| `proofs/verus/try_lower_tr_spec.rs` | `transforms/text_ops.rs` — the real `try_lower_tr` decision for `tr ARGS`: literal and single-literal-interpolate arguments, `-d`/`-s` flags, the first two collected words fill from/to (an empty word is skipped), whole-set `[:lower:]`/`[:upper:]`/`[:digit:]` classes, the owned escape table, ranges `a-z`/`z-a` and literal dashes, and the newline fixed-point rule | 47 verified, 0 errors | landed 2026-12-26, gated — 2 general laws (`accepted_has_config`, `accepted_newline_is_fixed_point`) and 34 concrete pins; leaf decisions are computed and range pins unfold `inc_from`/`dec_from` explicitly so every pin is fast under rlimit 40; pins cover the empty-word and non-literal-drop quirks, the `a-c-e` trailing-dash quirk, literal dash/backslash, squeeze space, lower/upper/digit classes, newline fixed point, and every refusal (empty from, delete+squeeze, squeeze with a dash, newline map, delete/squeeze newline, unknown/trailing escapes, escaped set with a dash, non-ASCII endpoints, mixed/unknown classes); `gen_try_lower_tr_spec.py` re-extracts `try_lower_tr`, `expand_tr_set`, `tr_class_members` and `decode_tr_escapes` anchors and requires every spec, general law and pin name |
| `proofs/verus/try_lower_param_len_spec.rs` | `transforms/text_ops.rs` — the real `try_lower_param_len` decision for `param("length", var)` / `param("len", var)`: at least two arguments, the op word exactly `length` or `len`, a literal variable argument, and an offered `StrLen` | 6 verified, 0 errors | landed 2026-12-26, gated — accepted and refusal shapes are computed pins; `accepted_means_ok`, `accepted_shape` and `accepted_is_length_call` are general; arguments past the second are ignored (pinned quirk); `gen_try_lower_param_len_spec.py` re-extracts the arity guard, op match, variable read, `StrLen` node, offered filter and final `None` in order from the source |
| `proofs/verus/try_lower_getvar_len_spec.rs` | `transforms/text_ops.rs` — the real `try_lower_getvar_len` decision for `getVar("##name")`: exactly one literal argument, a name starting with `#` and longer than one character, and an offered `StrLen` | 6 verified, 0 errors | landed 2026-12-26, gated — accepted and refusal shapes are computed pins; `accepted_means_ok`, `accepted_shape` and `accepted_is_hash_name` are general; only the first `#` is stripped (`##x` reads `x`, `###x` reads `##x`, pinned quirk); `gen_try_lower_getvar_len_spec.py` re-extracts the single-`Str` arm, `#` and length check, `&name[1..]` slice, variable read, `StrLen` node, offered filter and refusal arms in order from the source |
| `proofs/verus/try_lower_printf_repeat_spec.rs` | `transforms/text_ops.rs` — the real `try_lower_printf_repeat` decision for `printf FORMAT ARGS...`: a literal format ending in `%.0s` with a `%`-free unit, per-argument contributions, a positive total, and an offered `RepeatStr` | 7 verified, 0 errors | landed 2026-12-26, gated — accepted and refusal shapes are computed pins; `accepted_means_ok` and `accepted_is_clean_sum` are general; the format is modelled by `ends_with_repeat_suffix`/`prefix_has_percent`/`printf_fmt_ok` and each argument's contribution is an explicit input (`Some(1)` for a literal word, `Some(e - s + 1)` or `Some(0)` for a brace range); the empty-unit quirk `printf '%.0s' a` is pinned; `gen_try_lower_printf_repeat_spec.py` re-extracts the format arms, `%.0s` suffix and `%` check, argument loop, brace/JSON range anchors, positive check, `RepeatStr` node and offered filter in order from the source |
| `proofs/verus/try_lower_yes_head_spec.rs` | `transforms/text_ops.rs` — the real `try_lower_yes_head` and `head_count` decision for `yes X \| head ARGS`: one `exec`/`builtin yes` call, literal or single-literal-interpolate first word (extra yes args ignored), `head_count` over literal head args (`-n`/`-c`, attached `-K`, non-`Str` skipped), and an offered `RepeatStr` | 15 verified, 0 errors | landed 2026-12-26, gated — general laws `accepted_requires_guards`, `accepted_requires_yes_arg`, `accepted_requires_head_count`, `accepted_shape`, `unoffered_refuses`, `bare_yes_refuses`, `extra_yes_args_ignored`, `non_literal_yes_arg_refuses`; pins `-c` as a line count, negative counts accepted and `-1x` skipped; `gen_try_lower_yes_head_spec.py` re-extracts the decision shapes and order |
| `proofs/verus/try_lower_find_stmt_spec.rs` | `transforms/text_ops.rs` — the real `try_lower_find_stmt` wrapper and its `parse_find_args` dependency for a statement-level `find ARGS`: accepts only when the parser accepts one path with optional `-type f|d`, `-maxdepth N` and one `-name GLOB`, then passes the fields into `WalkDir`; refuses on no path, missing/unknown flag, bad operand, second path/name or non-literal argument | 31 verified, 0 errors | landed 2026-12-26, gated — 6 general laws (`accepted_iff_parse_ok`, `accepted_result_is_parse`, `refusal_is_none`, `accepted_path_is_arg`, `scan_path_is_an_arg`, `path_from_args_mono`) and 22 concrete pins; negative control measured at 1 verification error (`refused_empty_pin`) when the wrapper accepts a parser refusal; `gen_try_lower_find_stmt_spec.py` re-extracts `try_lower_find_stmt` and `parse_find_args` anchors and requires every spec, general law and pin name |
| `proofs/verus/try_normalize_let_cond_spec.rs` | `transforms/text_ops.rs` — the real `try_normalize_let_cond` + `let_cond_from_text` decision for `let TEXT` in condition position: exactly `[Str("let"), Array([Str(TEXT)])]`, then the `parse_arith` verdict decides; the assignment-shaped guard is proved dead because `trim_start_matches` removes `=` before the leading-`=` test | 15 verified, 0 errors | landed 2026-12-26, gated — 10 general laws (`trim_nons_first_is_word`, `assignment_guard_is_dead`, `let_cond_ignores_assignment_guard`, `let_text_implies_shape`, `let_text_of_shape`, `accepted_means_shape`, `accepted_means_parse_ok`, `accepted_when_shape_and_parse`, `bad_shape_refuses`, `parse_refusal_blocks`) and 2 pin families (`core_pins`, `wrapper_pins`); negative control measured at 3 verification errors when `parse_ok` is ignored; `gen_try_normalize_let_cond_spec.py` re-extracts both functions and emits the registered sync manifest `try_normalize_let_cond_spec_sync.txt` |
| `proofs/verus/normalize_frontend_constructs_spec.rs` | `transforms/text_ops.rs` — the real `normalize_read`, `cond_let` and `wrap_unquoted_vars` helpers inside `normalize_frontend_constructs`: `read VAR` for an exec/builtin call with one non-dash literal word, `let TEXT` plus the parser verdict, and bare `getVar` -> `split(getVar)` wrapping with `changed` iff a bare `getVar` exists | 21 verified, 0 errors | landed 2026-12-26, gated — general shape laws for all three helpers, idempotence and length/index laws for wrapping, accepted and refusal pins; `gen_normalize_frontend_constructs_spec.py` re-extracts the walk and all three helpers plus required spec fragments |
| `proofs/verus/collect_array_names_spec.rs` | `transforms/text_ops.rs` — the real `collect_array_names` array-variable census: DeclareArray, indexed assigns, array RHS shared by all targets, setArray/setArrayAppend/readarray/mapfile first Str with leading `-` stripped, recursion into every nested body | 18 verified, 0 errors | landed 2026-12-26, gated — membership `census` with monotone fuel, general marker laws for each arm, parenthesis search, and strip-dashes/marker/recursion pins; `gen_collect_array_names_spec.py` re-extracts every statement arm, order and marker |
| `proofs/verus/collect_scalar_writes_spec.rs` | `transforms/text_ops.rs` — the real `collect_scalar_writes` + `collect_scalar_writes_expr` walker: plain scalar targets, For loop variable and `assign` Str name recorded; indexed/sigiled targets, dynamic stores, Arith Assign/IncDec, Capture, Function/Declare/DeclareArray and wildcard refused | 41 verified, 0 errors | landed 2026-12-26, gated — outcomes carry names appended before a later refusal; general composition and soundness laws (`targets_accept_plain_only`, `accepted_names_are_sources`) plus 15 local-fuel pin lemmas; `gen_collect_scalar_writes_spec.py` re-extracts both functions and required spec fragments |
| `proofs/verus/streaming_line_count_spec.rs` | `transforms/text_ops.rs` — the real `streaming_line_count` + `loop_var_read`: refuses unless `ForEachLine` is offered, otherwise a three-statement Block (`cnt = 0`, `ForEachLine` with fresh loop var and guarded/bare increment, `Output` counter + newline) | 7 verified, 0 errors | landed 2026-12-26, gated — accepted iff offered, exact block shape, guard-body law and plain-Var `loop_var_read`, with accepted/refusal pins; `gen_streaming_line_count_spec.py` re-extracts both functions and required spec fragments |
| `proofs/verus/literal_text_spec.rs` | `transforms/text_ops.rs` — the real `literal_text`: `Str` accepted with its bytes, non-empty all-Lit `Interpolate` accepted as concatenation; empty interpolation, any `Expr` part and other shapes refused | 13 verified, 0 errors | landed 2026-12-26, gated — `all_lit` is exactly "has no `Expr` part"; general acceptance/refusal laws, concatenation law and accepted/refused pins; `gen_literal_text_spec.py` re-extracts the decision arms, order and final fallback |
| `proofs/verus/append_trailing_newline_spec.rs` | `transforms/text_ops.rs` — the real `append_trailing_newline`: a `Str` gains one newline with its style kept, every other expression becomes `Interpolate [Expr(e), Lit("\n")]` | 9 verified, 0 errors | landed 2026-12-26, gated — general law: rendered output equals input text plus exactly one newline; style preservation and non-string wrap laws; empty/existing-newline/style/non-string pins; `gen_append_trailing_newline_spec.py` re-extracts the decision arms and order |
| `proofs/verus/param_var_spec.rs` | `transforms/text_ops.rs` — the real `param_var`: a `Str` name yields the `param("", name)` call and every other shape refuses; source function is `#[allow(dead_code)]` | 5 verified, 0 errors | landed 2026-12-26, gated — accepted iff `Str`, every accepted result is the two-argument `param` call, with accepted/refusal pins; `gen_param_var_spec.py` re-extracts the function, annotation and anchors |
| `proofs/verus/try_lower_param_op_spec.rs` | `transforms/text_ops.rs` — the real `try_lower_param_op` + `param_var_read` decision for scalar `param` ops: `${var,,}`/`${var^^}` with offered `CaseTransform`, `${var:N:M}` with non-array base, two non-negative `i64` operands and offered `SubStrExtract`; extra args ignored; `${var^}`/`${var,}` refuse | 23 verified, 0 errors | landed 2026-12-26, gated — accepted and refusal shapes are pins; `parse::<i64>` and the array-base check are modelled; `${var^}`/`${var,}` refusal pinned despite the stale doc comment; `gen_try_lower_param_op_spec.py` re-extracts the decision shapes and order |
| `proofs/verus/lower_text_cmd_spec.rs` | `transforms/text_ops.rs` — the real `lower_text_cmd` guard matrix: `cut`/`sed` need a single-line literal, `tr`/`head`/`tail` need a trailing newline, `grep` needs `!stmt_level`, `wc`/`xargs`/`sort`/`uniq` have no guard, `xargs` gets `is_literal`, unknown refuses | 10 verified, 0 errors | landed 2026-12-26, gated — guard implications are general laws; each guard edge and refusal is pinned; `gen_lower_text_cmd_spec.py` re-extracts the `single_line_literal` definition and every arm guard/name in order |
| `proofs/verus/try_lower_chain_spec.rs` | `transforms/text_ops.rs` — the real `try_lower_chain` + `stage_cmd` + `stage_keeps_text` + `sed_is_line_structured` decision: `<2` refuses, `2` delegates, `3+` keeps the intermediate allowlist (tr/sed/sort/uniq/head/tail/cut/xargs), `line_structured` from sort/uniq/sed, `stmt_level` only on the last stage, intermediate `is_literal` reset | 23 verified, 0 errors | landed 2026-12-26, gated — laws and accepted/refusal pins cover the allowlist, stage parse/helper refusal, `sed -n`/`s/a/b/p`, last-stage `stmt_level` and literal reset; `gen_try_lower_chain_spec.py` re-extracts the decision shapes and order |
| `proofs/verus/capture_trim_one_newline_spec.rs` | `transforms/text_ops.rs` — the real `capture_trim_one_newline` decision: a `RepeatStr` capture with literal unit ending in `\n` and non-negative `Int` count `k` folds to unit repeated `k-1` times plus unit without its final newline (empty for `k=0`) | 8 verified, 0 errors | landed 2026-12-26, gated — `k=0`/`k=1`/`k=3` and refusal pins (other tag, non-literal/newline-less unit, non-Int/negative count); length/concatenation law for `k>=1`; `gen_capture_trim_one_newline_spec.py` re-extracts the decision shapes and order |
| `proofs/verus/try_lower_cat_pipe_spec.rs` | `transforms/text_ops.rs` — the real `try_lower_cat_pipe` + `streaming_line_count` decision: `cat F \| wc -l` for one literal non-dash arg and offered `ForEachLine`, `cat F \| cut ...` via `try_lower_cut`; cut-branch offered-check asymmetry pinned | 9 verified, 0 errors | landed 2026-12-26, gated — accepted/refusal pins cover cat arity/dash/interpolate, wc flags and unoffered `ForEachLine`; `gen_try_lower_cat_pipe_spec.py` re-extracts the decision shapes and order |
| `proofs/verus/try_lower_sed_spec.rs` | `transforms/text_ops.rs` — the real `try_lower_sed` decision for `sed ARGS`: literal filter (non-literal arguments dropped, pinned quirk), ordered scan for the first qualifying `s/PAT/REP[/FLAGS]` word, `split('/')`, flags from `parts[2]` else empty (extra parts ignored, pinned quirk), only `g`/`i` accepted (empty tail accepted) | 13 verified, 0 errors | landed 2026-12-26, gated — `accepted_shape`, `accepted_has_substitute`, `bad_flag_refuses` and `refused_by_one_char` are general; `split('/')` is unfolded via `first_char`/`split_slash`; pins cover accepted flags, empty tail, empty pattern/replacement, skipped non-`s/` and short words, and forbidden flags `p`, `w`, `N`, digits, `G` and mixed tails; `gen_try_lower_sed_spec.py` re-extracts the literal filter, scan, `s/` prefix, split, two-part guard, pattern/replacement/flags tail, both flag refusals, `Substitute` node and final `None` in order from the source |
| `proofs/verus/c_dec_str.rs` | **C generator**: `_sh_ll2s` + the inline `size_t` itoa it emits | 26 verified, 0 errors | landed, gated — see `C_UB_PROOF.md` §14b |
| `proofs/verus/c_width_store.rs` | **C generator**: `Width` + `width_of_var`/`effective_widths` store condition | 20 verified, 0 errors | landed, gated — see `C_UB_PROOF.md` §15 |
| `proofs/verus/c_buf_copy.rs` | **C generator**: `buf_bound` + `emit_guarded_copy` store contract | 14 verified, 0 errors | landed, gated — see `C_UB_PROOF.md` §16 |
| `proofs/verus/c_arith_guard.rs` | **C generator**: arith `/%` guard + `num_temp`/`str_temp` + `num_spec` | 15 verified, 0 errors | landed, gated — see `C_UB_PROOF.md` §17 |
| `proofs/verus/c_int_helpers.rs` | **C generator**: `_sh_isint31` + `_sh_isqrt` + `_sh_i128_str` | 69 verified, 0 errors | landed, gated — see `C_UB_PROOF.md` §18 |
| `proofs/verus/c_op_promote.rs` | **C generator**: const-fold + LL widening + unsigned-gate premises | 15 verified, 0 errors | landed, gated — see `C_UB_PROOF.md` §19 |
| `proofs/verus/c_str_helpers.rs` | **C generator**: `_sh_*` string helpers (substr/replace/arr_slice/strip/argv/split), plus the bash-measured slice ground truth (offset out of range -> EMPTY; `len<0` -> expansion error), the **positional join's face** (`$*` on IFS[0], `"$@"` on a space, empty IFS concatenates) and the **positional SLICE's face** (`${*:o:l}`/`${@:o:l}` both on IFS[0]; they differ only on an empty IFS — `*` concatenates, `@` falls back to a space; the slice is *not* the `$@` rule), and **field splitting** (`_sh_split`): IFS-whitespace runs are one stripped delimiter, each IFS non-whitespace char delimits one field, an empty IFS disables splitting, with fuel saturation proved (exact, not approximate) and the retired space-only splitter kept as the `blank_runs` mutant, and the `$IFS` READ — the startup buffer is exactly space+tab+newline and holds nothing else, i.e. the value the splitter consumes is the value the variable face publishes (it answered from getenv before, with a different value), plus the EMPTY-word contract: an empty value splits to ZERO fields, which the C `for` lowering's one-element list provably is not (filed to the core — `StrStyle` cannot say "unquoted"), and the FALLBACK slice `_sh_arr_slice` as the inverse of its own join (sep-parameterised; empty fields kept), which is where a non-default IFS made the word count wrong | 103 verified, 0 errors | landed, gated — see `C_UB_PROOF.md` §20/§20b and §28; fixes the positional slice's hard-coded space (`_sh_argv_slice` gained a `sep`; `IFS=:; v="${*:2:2}"` was `q r`, is `q:r`; `IFS=""; v="${*:2:2}"` was `q r`, is `qr`), and field splitting is now IFS-driven (the decl also gained bash's real startup IFS `" \t\n"`, which the old hard-coded splitter was silently supplying). Round check: battery `harness/ifs-probe.sh` 53 PASS / 0 FAIL / 6 XFAIL / 0 XPASS |
| `proofs/verus/c_capture_wrap.rs` | **C generator**: capture/wrap quoting (injection-freedom + status mapping) | 16 verified, 0 errors | landed, gated — see `C_UB_PROOF.md` §21 |
| `proofs/verus/c_decl_coverage.rs` | **C generator**: the three decl-census walkers + const-lift veto (`collect_store_expr` / `collect_assigned_vars` / `hoist_vars` / `collect_param_write_targets`) | 54 verified, 0 errors | landed, gated — see `C_UB_PROOF.md` §22; **registered sync**: `declcov-extract.py` diffs the live walker arm chains vs `c_decl_coverage_sync.txt` (v20 — the sync caught the new expr-position `assign` arm before the model had it, which is what a transcription checker is for). v20 adds `pin_assign_chain`: `true && x=v || y=w` writes inside a chain EXPRESSION (no `IrStmt::Assign`), and without the arm the read routed to `_sh_env("x")` while the write hit the C variable — measured, the echo printed an empty value. `base_of` takes the base before `[` (element writes hoist the array), `is_ident` refuses a phantom name, and the pin is fidelity-both-ways (INVENTORY/VETO still do NOT see it). Its unit test `expr_position_assign_routes_to_the_variable` is a proven TRIPWIRE — disabling the guard makes it fail with the `_sh_env("x")` read in the output |
| `proofs/verus/c_str_lit.rs` | **C generator**: `cstr` — the string-literal escaper (finite-state C lexer + round-trip vs the shipped `\x` spelling) | 19 verified, 0 errors | landed, gated — see `C_UB_PROOF.md` §23 |
| `proofs/verus/perl_str_escape.rs` | **Perl generator**: `Render::perl_str` — the one funnel every literal `Str` passes through into a Perl DOUBLE-QUOTED context (`src/perl_backend.rs:319`). Perl interpolates `$` (scalars, `${x}`, `$#x`) and `@` (arrays), and treats `\` as an escape introducer, so a wrong arm silently emits a DIFFERENT string. Proves, for EVERY string, that Perl's double-quote parser — modelled as a one-character-per-step state machine (normal / after-backslash / expecting `{` / hex digits), so termination is structural rather than a length-arithmetic side condition — evaluates `perl_str(s)` back to exactly `s`; the per-character lemmas (`esc_char_step`, `hex_walk`) are the concatenation argument: each `esc_char(c)` is self-delimiting (a complete escape or one literal byte), so the parser resumes exactly on the next character's boundary, which is the property a stream-level round trip needs and a per-arm table alone does not give. Non-vacuous by four controls: `dollar_is_load_bearing` (drop the `$` arm and the dollar stays bare in the emitted text), `slash_is_load_bearing` (drop the `\\` arm and a literal backslash before `n` re-parses as a NEWLINE, the `printf '%s\n'` class), and `env_dependence_is_the_hazard` / `braced_substitution_is_the_same_hazard` (a bare `$x` / `${x}` makes the emitted text's value environment-dependent, i.e. no longer a literal — the `${x}` splice class in model form, with `splice_witness_round_trips` as the shipped-encoder witness). NOT MODELLED (stated in-file): heredocs, `\Q..\E`, `$#`/`$1`/`$x[0]` subscripts, the exact `$name`-vs-`${name}` key normalization (the substitution model keys on the reference's SOURCE text and only claims the value came from the environment), byte-vs-character UTF-8 semantics, and the non-`Str` templates (file modes, `require` names) | 17 verified, 0 errors | landed, gated at `perl_str_escape.rs:17:40` — **LAWS** `roundtrip` / `emitted_literal_round_trips`, `esc_char_step` / `hex_walk`, `splice_witness_round_trips`, `dollar_is_load_bearing` / `env_dependence_is_the_hazard` / `slash_is_load_bearing`; 3 pins (all UNMIRRORED); sync manifest `perl_str_escape_sync.txt` (source sha `perl_backend=50c064662f6c`, proof sha `e9c5178d6e84`) |
| `proofs/verus/word_boundary.rs` | **Parser**: the word-boundary rule behind the AST gate's `$$` distinguishability case — `echo x $$` must not parse like `echo x$$` (bash prints `x 1234` vs `x1234`, and the renderers have nothing to go on if both arrive as `[Literal("x"), Variable("$")]`). Reduced to the two mechanisms `src/parser/words.rs` actually uses: **G1** whitespace tokens are never consumed by the combine loop in `parse_word_inner` (~:530-620), and **G2** `merge_contiguous_quoted_fragments` (~:180) glues a `$`-expansion part only when the fragments are BYTE-ADJACENT (`next_start != prev_end` breaks out). `starts_word(s,i)` is the predicate those produce, `words(s)` the argument count `dump_ast` prints one `WORD:` line per. Proves the two sources give 1 vs 2 words (`glued_is_one_word` / `spaced_is_two_words` / `the_argument_vectors_differ`), each mechanism separately (`lemma_whitespace_ends_the_word`, `lemma_gap_ends_the_word`), and that the boundary is value-preserving on both sides (`the_word_keeps_its_text` — the word is `x` then the pid, nothing dropped; `the_split_keeps_the_pid`). Controls are proved FACTS about the mutant rules, so they fail if the rule is re-derived the other way: remove G1 (`starts_word_nows`) and BOTH sources yield one word; restore the old "always cut `$$` off the word" behaviour (`starts_word_bug`) and BOTH yield two — indistinguishable either way, which is exactly the miscompile the check tracks. NOT MODELLED (in-file): the real `Token` enum (only Ident / `$`-expansion / Space kinds occur), the rest of the combine loop's continuation set (test operators, keywords, escapes — none can be `$$`), quoting, `$var` vs `$$` key resolution, and the renderer | 14 verified, 0 errors | landed, gated at `word_boundary.rs:14:40` — the **AST gate's own falsifier had been dead**: `dump_ast`, the bin `harness/check_ast.pl` builds, was deleted with the debashc dump-bins layer in `4d5d2d2c6` and never restored, so every `ast_*` case (all 7, including this pair) could not run at all — the script died at its build step instead. Restored as `sh2perl/src/bin/dump_ast.rs` (parse + one `WORD:` line per arg, the contract the check greps); with it back all 22 cases pass, `0 known AST gaps`, exit 0. Tie to the source: the Rust test `parser::words::word_boundary_tests` (3 tests) pins the same counts on the live AST — `x $$` = 2 args ending in `Variable("$")`, `x$$` = 1 `StringInterpolation` part `["x", "$"]`, and `x$$/suffix`/`$`-in-a-redirect-target stay fused — so a regression is red in `cargo test` even if `dump_ast` goes missing again. Mutants measured on copies: drop G1 fails `spaced_is_two_words` (`1 == 2` at the claim), always-split fails `glued_is_one_word` (`2 == 1`). No `*_sync.txt` baseline |
| `proofs/verus/c_write_arm.rs` | **C generator**: `${name=word}` write arm + `param_write_target` census gate + `supplement_write_lengths` bounds | 17 verified, 0 errors | landed, gated — see `C_UB_PROOF.md` §24 |
| `proofs/verus/c_vbuf.rs` | **C generator**: the emitted growth-helper family (`_sh_grow` / `_sh_vgrow` / `_sh_grow_str` + zero-fill / `_sh_reserve_*` guard, plus the add/fa/snprintf-grow/vec-guard/fgets consumers) | 39 verified, 0 errors | landed, gated — see `C_UB_PROOF.md` §25; discharges §20/§21's "vbuf growth assumed" provisos |
| `proofs/verus/c_sparse_array.rs` | **C generator**: the sparse-array read faces over dense `char**` storage (`_sh_icount` count / `_sh_join_arr` separator / `_sh_join_ikind` keys / for-in hole-skip / free+NULL invariant / class-from-writes dispatch) | 45 verified, 0 errors | landed, gated — see `C_UB_PROOF.md` §26 (§26b/§26c: the `=`/`:=` faces write the word through `arr_set`, `assign_state`/`colon_assign_state`, +2 mutants) (and §26b, the no-colon SET-NESS faces on an element: `${a[i]-/+ /= / ?}` resolve through the store's presence answer, 4 mutants); fixes `${!arr[@]}`-on-indexed cc-red + the `${#arr[@]}`/`${arr[*]}`/for-in hole divergence |
| `proofs/verus/c_assoc_array.rs` | **C generator**: the associative-array faces — bash `declare -A` as a finite `Map<Str,Str>` over the parallel `m_k`/`m_v`/`m_n` storage under wf = equal length + pairwise-distinct keys; get/set/unset = lookup/insert/remove, count = keys.len(), key set = dom, the emitted fold = bash's space join, plus the int-attr arm and the homing veto; four measured probes + four mutants; §27b adds KEY PRESENCE (`_sh_assoc_has`, `has_is_dom`) for the same four set-ness faces, +3 mutants; §27c adds the `=`/`:=` INSERT (`assign_table`/`colon_assign_table`, `m13`) | 53 verified, 0 errors | landed, gated — see `C_UB_PROOF.md` §27; fixes the a3 for-iterator empty loop (split-`param` census + iter refs) and the a5 printf spread (quote-word arm extended to assoc storage) |
| `proofs/verus/c_join_ifs.rs` | **C generator**: the IFS joins — `${a[*]}` separator read (`_sh_join_arr_sep`), the store-based element slice `_sh_join_arr_rng` for both `[*]`/`[@]` faces, presence-order slice denotation (`rng_slice`: bounds of two DIFFERENT kinds — the OFFSET indexes SLOTS, negative counting slots back from last_index+1 and out-of-range being EMPTY, while the LENGTH counts PRESENT ELEMENTS scanned forward with holes skipped and unspent; `mw1`-`mw6` are the six measured rows where the retired `b + len` SLOT window disagrees, and `slot_window` keeps that retired window as an executable transcription), the `[@]` face's IFS-independence **for the whole expansion only** (an `[@]` SLICE joins on IFS[0] with a space fallback — `slice_at_sep`; under `IFS=:` `${a[@]}`=`x y z` but `${a[@]:1:2}`=`y:z`), and the `emit_var_decl` const-lift veto for IFS; **plus (2026-11-04) the DENSE-VALUE join** (`declare -ia`): the element list is the densified extent (value storage keeps no presence marker) while the separator discipline is the shared `join_sep` fold (d7), so the fix was a routing change, not a second join — with d4 pinning that the dense list and the presence list of the same array DIFFER, which is the value half of the type confusion that SIGSEGVed; **and (2026-11-04) the PRESENCE MARKER** (`{id}_set[]` for fixed dense int arrays): with it the dense element list IS `present(slots)`, so `dense_marked_face` is provably the char** face for both faces and any IFS (e4), plus `dense_count` = popcount (e2), `dense_get`/`dense_clear` (e5), `present_idx` keys `0 2` (e3), a real 0 being PRESENT (e6 — why presence cannot be derived from the value), the retired extent protocol provably disagreeing (e7); **plus (2026-11-04) the APPEND base**: `arr+=(…)` lands one past the last SET element (`last_set`/`append_base`), which is the extent for a dense array but NOT after an `unset` emptied the tail (f1), `_len` is provably not the base (f2 — the emptied case would leave a phantom slot), and the post-append count is popcount + k (f3); **plus (2026-11-04) the CHILD-SHELL reconstruction**: a child shell is a fresh shell, so the emitted literal `name=([i]=v …)` is a list of (index, value) PAIRS — `shell_pairs(slots, marker)` with `pair_idx`/`pair_vals`/`child_join`/`child_count` — and with the marker it IS the parent's view (`present`/`present_idx`) for every separator (g1), measured on the sparse array (g2), with the marker dropped as the mutant that invents an element (g3) and the hole-free case as the side condition that makes `pres == NULL` legitimate (g4a/g4); g5 is the sharp one: WITHOUT the marker parent and child AGREE (`7 0 9` on both sides) and both contradict bash (`7 9`), so consistency cannot be the obligation — the marker is owed to BASH; g6 pins the dispatch as a function of the STORAGE CLASS alone (`helper_for`: `char**` → `_sh_idx_init`, value → `_sh_idx_init_ll`) with the two reconstructions provably different on sparse storage; **and (2026-11-05) the ASSOC and KEY faces**, measured in a ONE-WORD context (an assignment — echo's own argument joining is what made the earlier readings look space-separated): the assoc VALUE `[*]` face is the shared fold (IFS[0], concatenating on an empty IFS) and `[@]` is a space join even under `IFS=:` (k2/k3, with `nl_join` keeping the retired hardcoded-newline join and the proof that 064_07 — `IFS=$'\n'` — passed for the reason the code was wrong); the KEY face reads IFS[0] for both faces and both storages, falling back to a space only for `[@]` under an EMPTY IFS (k1a); and an ASSOC slice's positive offset is ONE-BASED (`:0:1` and `:1:1` both take the first element, `:2:1` the second), out of range is EMPTY, a negative offset CLAMPS at 0, the length counts elements, and a negative length errors only in range (a1-a6); **plus the `!` FAMILY's COLLAPSE** (k1b/k1c/k1d): five spellings — `${!a[*]}`, `${!a[@]}`, both slice forms and `${!a[1]}` — lower to ONE node `param("slice", "!a", "@", "")`, so no renderer of it is exact (k1c) and k1d pins the exactness domain that still holds (the shipped rule is exact for `[@]` under every IFS and for `[*]` whenever IFS is non-empty; the empty-IFS `[*]` row is the erasure's only cost). The contract fix is filed as `core-requests/c-20261105-keys-face-collapse.md` | 104 verified, 0 errors | landed, gated — see `C_UB_PROOF.md` §28, §35 and §36; fixes 064_07 (`${config[*]}` IFS join → `sort` fed one line), the parser dropping `${a[*]:off:len}` (c10/c16 — the face now rides in the name, `a[*]`), and the `[@]` slice empty-lead/embedded-space divergences (c26/c27), and (2026-11-04) the `[@]`-**slice** join, whose face is IFS[0]-with-space-fallback rather than the whole form's fixed space (c17 revised, c33-c35, m7; ifs-probe case 21 was the xfail this retired). Round check: battery `harness/ifs-probe.sh` **87 PASS / 0 FAIL / 6 XFAIL / 0 XPASS** as re-measured 2026-11-05 (case 52, the empty-for-loop, RETIRED by the `split_fold` non-emptiness fix in `c_expand_order.rs` §7; case 10, `10_holes_slice` — a sparse `[*]:off:len` slice giving `[b c]` where bash gives `[b c z]` — RETIRED by the mixed-bounds window fix in `C_UB_PROOF.md` §35, which the `mw1`-`mw6` obligations above pin row by row; case 56, the `${!n[*]}` KEY face under `IFS=:` (`0:2`) — RETIRED by the key-separator fix in §36, which k1a-k1d state; a 136-row (off, len) probe over four sparse shapes × both faces is 136/136 and a 28-row assoc/key probe is 25/28 with the three remaining rows being the proved CORE erasure (two) and bash's `file: line N:` stderr prefix on the error rows). Retired xfails across the four 2026-11-04 rounds: 54 (the dense join SIGSEGV — 54b-54f added faces/extremes/fallback slice), 55 (dense sparse — the presence marker, §20e, with 55b-55e), 58 (dense append, §20f, with 58b-58d), 60 (an int array's printf-args ARGV face — one `idx_init_call` classifier for all three child-shell call sites plus `_sh_idx_init_ll`, §28c, with 60b-60d). Still pinned: 57 (a sparse `+=` routes the array to the growable VEC form, which `dense_presence` excludes), 58e (an EXPANDED append falls into a malformed `bash -c` emission, rc 2 — a CORE shape: `$((…))` inside an array literal already produces a stray `)` command). The arithmetic-subscript family (59/59b-59m) is FIXED — see `c_subscript.rs` §20g. Dense and append shapes ASAN+UBSAN clean. C corpus gate re-measured **PASS=625 FAIL=19 SKIP=7** on 2026-11-05 (the row's 613/31 was the 2026-11-04 subscript round; FAIL reasons unchanged), no corpus example using `declare -ia` — the probe battery, not the gate, is the instrument for that half of the family |
| `proofs/verus/c_subscript.rs` | **C generator**: the FLATTENED SUBSCRIPT — the core leaves an element write's subscript as TEXT inside the target name (`n[$((i*2))]=v` arrives with `indices` empty), so one text reached THREE consumers that disagreed in both directions. ONE classifier (`classify`: explicit-arith / numeral / bare `$var` / bare ident / operator text / word) now defines both the declaration census and the store arm, and `decl_and_store_agree` is the invariant (the retired pair had two independent predicates, proved divergent on `i` — census indexed, store assoc — and both-assoc on `i*2`). Pins k1-k16 are the measured bash truth table: the index an indexed array computes (`$((e))` → inner, `i*2` → itself, a bare ident → its value, `"1"` → 1), and the ASSOC key text where the EXPLICIT form is the arith VALUE and a bare operator text stays LITERAL (bash `2 [i*2 2]` from one script — no single-verdict implementation could produce it). Plus the LIVENESS half on the DSE side (`transforms/dead_store_elim.rs`): `subscript_read_names`/`arith_read_names` census the text as reads, `subscript_closure` is the closure obligation and `dead_needs_no_mention` the contrapositive the purge relies on, with `fix_was_necessary` showing the pre-fix read set is exactly `{n}` — which is why `i=3; n[$((i))]=9` dropped the store and the renderer named an undeclared var. Mutants m1-m3 are the retired behaviours; the one shape still divergent (`${i}`, the core keeps the braces) is proved as a divergence, not glossed | 37 verified, 0 errors | landed, gated — see `C_UB_PROOF.md` §20g; fixed 59 (arith subscript write → assoc storage, `n_k` undeclared), 59c-59f (bare text, `$i+1`, bare ident, quoted numeral), 59g/59h (paren/const arith), 59i (string array), 59j (the READ side evaluated `$((…))` as 0), 59k/59l (assoc explicit key was the empty-expansion `"0"`), 59m (the store the subscript names). Round check: battery **81 PASS / 0 FAIL / 9 XFAIL / 0 XPASS**, C corpus gate **PASS=613 FAIL=31 SKIP=7** — 7 examples fixed, zero new failures (063_09, 064_21, eq-string-num-var, func-after-or-assign, func-after-test-or, or-continue, param-expand-default-operator). New pin: 60 (an INT array's printf-args ARGV face passes `long long[]` to `_sh_idx_init`'s `char **`, SIGSEGV — pre-existing, found while probing) |
| `proofs/verus/c_expand_order.rs` | **C generator**: WORD-EXPANSION ORDER — a command's word list is a LIST OF FACES expanded LEFT TO RIGHT, each evaluated against the store as it stands at ITS position (`Read(i)` / `ColonStore(i,w)` / `AssignStore(i,w)`), so bash shows a `a[0]:=w` store to every LATER face and to no earlier one (`a=(''); echo "[${a[0]}] [${a[0]:=z}]"` is `[] [z]`, and the pre-fix `[z] [z]` is `m1_hoisted_store`); the store is a `Seq<Option<Str>>` because `by (compute)` over a `Map`-returning recursion diverges on this toolchain. Per-face theorems, the arity law (`words_len_is_faces_len`), the carrier walk (`narrow_walk_misses_output`/`_return` — `printf` folds to `IrStmt::Output` and a function's `echo` to `Return(Some(..))`, which is why two probes stayed red after the first fix), the `set --` SPLIT (`_sh_split` + a growable positional vector: `x='a b'` is TWO positionals, `x=' '` is ZERO, `IFS=:; x='a::b'` is THREE, `m3_one_rule_for_both` proving the whitespace rule is not a substitute). §5/§6 pin the two ERASURES: an unquoted `${a[i]}` arrives with no `split` marker, and — measured 2026-11-05 as byte-identical shIR — `set -- $z` and `set -- "$z"` (or `set -- $x a` and `set -- "" a`) collapse to the same word node while bash counts 0 and 1 (resp. 1 and 2), so `no_renderer_of_collapsed_words_is_exact` proves no word renderer can be exact and `kept_flag_makes_it_exact` proves a quotedness bit would suffice | 36 verified, 0 errors | landed, gated — see `C_UB_PROOF.md` §34; §7 records the FIX in the shared pass (`split_fold` now keeps the marker unless the word is provably NON-EMPTY): `marker_is_the_quotedness_bit` / `fix_is_exact_for_both_spellings` are the post-fix obligations, `fold_is_sound_iff_nonempty` the reason the second verdict is needed, `fold_retained_on_nonempty_constants` that the optimization survives on literals/Int reads/`${#x}`. Measured on the shipped binary: ordering battery **26 of 28** (the two misses are the pinned `arrayIndex` erasure and a pre-existing `$((i+1))` key CC failure), splitting battery **5 of 7** (the empty-expansion rows now pass: `x=""; set -- $x a` → 1, `x=""; set -- $x` → 0, `for w in $e` → 0 iterations; the two misses are the unquoted-`${a[i]}` erasure and the collapsed `${1-unset}` face), corpus gate **625 PASS / 19 FAIL / 7 SKIP** with a FAIL list byte-identical to the pre-round baseline. The quotedness residual is an AST/shIR word-node change — an OFFER across backends per PLAN §11, NOT a C-arm patch |
| `proofs/verus/c_eval_inline.rs` | **C generator**: STATIC-`eval` INLINING — a literal `eval '<text>'` denotes the statements of `<text>`, so `shir_to_c` splices them into the IR BEFORE every analysis (`static_eval_stmts` + `expand_static_evals`) instead of lowering the text at render time (that path stays for a dynamic argument or a text the core parser rejects). A program is modelled FLATTENED to the in-order leaf sequence the analyses fold over, each leaf tagged by how many literal-eval texts enclose it (`0` top level, `k` nested, `-1` opaque `eval "$x"`), so splicing is a per-leaf retag and every fold is a cursor recursion: `expansion_preserves_meaning`/`assigned_invariant` (the rewrite moves no effect and no store target), `census_is_exact` + `fixed_census_is_complete` — THE FIX, and the pre-fix census differs by exactly one clause; `opaque_never_over_declares` (the old census only ever MISSES, so it cannot hide a bug behind a false "declared"); `witness_063_12` + `route_var` (the measured before/after — and the read demotion `_sh_env("result")` is proved to come from the SAME fold, which is why a mid-body declaration could not have fixed it); `dyn_eval_not_covered` (the scope, proved rather than asserted); `expand_idempotent` (the depth bound is a valve, not a semantic) | 20 verified, 0 errors | landed, gated — see `C_UB_PROOF.md` §30; fixed 063_12 (`eval "result=$(( … ))"` emitted `_sh_sset(&result, …)` with `result` undeclared — gate `cc` → **PASS**, corpus gate **613/31/7 → 614/30/7**, the only moved entry). Proven non-invasive by `harness/render-all.sh` (a byte-diff of every corpus render through two builds): **649/651 identical**, both differing files are the aimed ones. New harness: `harness/render-all.sh` |
| `proofs/verus/c_unset_scalar.rs` | **C generator**: `unset` on a SCALAR — bash's variable is a PARTIAL map (`None` is `unset`, `Some("")` is `set-to-empty`, and bash tells them apart), while an INT decl can spell neither, so `unset x` emitted NOTHING and `x=5; unset x` kept answering 5 on every face. A scalar the program unsets is demoted to STRING storage (`demote_unset_scalars` + `unset_scalar_census`), where the state exists; the model calls the identification `quot` and proves exactly what it PRESERVES — `q_plain`/`q_len`/`q_arith`/`q_colon_default`/`q_colon_plus` (the emptiness-testing faces, i.e. the fix's whole target) — and what it CANNOT: `no_face_separates` shows no function of the quotient can separate `None` from `Some("")` while bash's `${x-w}` does, so the no-colon residual is an impossibility for string storage, not unfinished work (witness `dash_gap_is_the_set_to_empty_case`, measured `x=""; ${x-w}` → C `w` / bash empty, pre-existing). Plus the pre-fix divergence on the measured numbers (`pref_int_keeps_the_value`, `pref_int_arith`) and the census (`demote_is_a_kind_change`, `demote_hits_the_right_names` — the numeric-only-mutation exception is proved non-decorative, `element_and_flag_are_not_scalar_unsets`). §4 then models the census WALK, because the decision is only as good as its input: the face collector was a hand-written `match` over `IrStmt` whose `_ => {}` tail swallowed `Output`, and `printf '%s' "${x:-}"` IS an `Output` — so `r=$(echo hi) || { x=$?; }` plus `printf "%s=%s" x "${x:-}"` printed `x=0` where bash prints `x=` (measured 2026-11-05; `narrow_walk_misses_the_output_face` is the bug — the same word seen through `echo`, missed through `printf`, proved as an inequality — `full_walk_sees_it_through_every_carrier` the exhaustive `for_each_stmt_expr` that fixes it, `plain_read_is_not_a_face` why a `$x` read must not demote, `exhaustive_walk_is_what_makes_the_demotion_sound` the composition with §3; mutant — restoring the missing arm in the model gives 16v/3e). §5 is the OTHER distinction on the same storage: `-`/`+`/`=` test SET-NESS where `:-`/`:+` test NON-EMPTINESS (measured `x=""; ${x-w}` → C `w` / bash ``, `x=""; ${x+w}` → C `` / bash `w`, `unset x; ${x=w}` → C `` and no assignment / bash `w` then `w`). It proves the fix EXISTS (`presence_renderings_are_exact` — a heap scalar's NULL already is a presence bit, and the `-` arm already emits `(x ? x : w)`), that the shipped arm is wrong on exactly those inputs (`emptiness_render_fails_on_set_empty`, with `emptiness_is_right_on_the_unset_half` explaining why it looked right), and that NO C-side patch can finish it (`collapse_loses_the_colon` + `no_renderer_of_the_collapsed_ir_is_exact`: `${x-w}` and `${x:-w}` reach the renderer as the same `param(":-", …)`, so any renderer exact for one is wrong for the other on `Some("")`; `${x=w}` arrives as `param("", "x=w")`, a "variable" named `x=w`). The remaining work is therefore an AST/shIR operator spelling — an OFFER across backends per PLAN §11 — not a renderer edit; `collapse(Op::Plus) == Op::Plus` shows the `+` half is renderer-only. Mutant — `collapse(Op::Dash) → Op::Dash` gives 23v/2e). The spelling then LANDED: `ParameterExpansionOperator::{DefaultValueNoColon, AssignDefaultNoColon}` + a bare-`=` parser branch + distinct `-`/`=` shIR ops, the C `-`/`+`/`=` arms testing the raw heap pointer (and the missing `:+` store-var arm added — it fell through to a plain read: `x=v; ${x:+w}` printed `v`), and three storage vetoes so presence is representable (no fixed buffer, no `const` lift, no Int). `every_spelling_is_exact` is the result; all fifteen state × face combinations are byte-identical to bash, `${v=w}` stores its default, and the corpus gate is 625/19/7 with an identical FAIL list. The FOURTH member `?` is an ERROR face, so its denotation is a predicate: `${v?w}` errors only when v is UNSET whereas `${v:?w}` also errors on set-to-empty, and the fold turned a runnable program into an abort (`x=""; ${x?boom}` → bash `[]` rc 0, C rc 1). `question_keeps_the_colon` states the collapse + the one disagreeing state, `question_spelling_is_exact` that the NULL-pointer test IS bash's condition (plus a `getenv`-presence case for env-only names); all eight measured `?` cases match on stdout AND exit status | 27 verified, 0 errors | landed, gated — see `C_UB_PROOF.md` §31; fixed `t70_unset.sh` (`exec/diff` → **PASS**) plus `parse-dollar-paren-or.sh`/`-pipe.sh`. Blast radius MEASURED by instrumenting the pass (`SH2_DEBUG_DEMOTE`): the exhaustive walk fires on **34 of 651 corpus sources** (the narrow one fired on 3; 31 were silently mis-homed), and the corpus gate is **625/19/7** vs 623/21/7 — the two files above left the FAIL list and none joined it, so the extra demotions cost storage kind, not verdicts. Also fixed while proving it: `seq_write_str_var` aliased a STATIC snprintf buffer into a heap-owning `char*` (`let x=x+1` after an unset died at teardown with `free(): invalid pointer`) — now stored through `_sh_sset`. Still open, pinned: `printf -v x %d 9` is wrong on BOTH storages (measured: Int prints the old value, the string path truncates a pointer) |
| `proofs/verus/c_printf_v.rs` | **C generator**: `printf -v NAME fmt …` writes the FORMATTED OUTPUT — an arbitrary string, not a number. Three analyses disagreed and each produced its own measured divergence: the const census (no `-v` arm ⇒ `n=1; printf -v n '%d' 7; echo "$n"` emitted the CONSTANT `n=[1]`, bash `n=[7]`), the storage-kind verdict (Int/uint8 target received a `char*` — measured `176`, and a number cannot spell `"abc"` at all), and the length bound (`char n[2]` sized by `n=1` while `%s` can write 40 bytes). One classification fixes all three: a `-v` target is a partial-map, TEXT-valued name (the family `c_unset_scalar` demoted on ABSENCE). Model: `Str`/`atoll`/`canon`, storages `SStr`/`SInt`, `observed(k,t)`; proves string storage is faithful on the text face and inert on the arithmetic face, int storage is faithful EXACTLY on canonical spellings (`int_store_faithful_iff_canonical`, so no width helps), the formatted write has no static bound, and the census identity `sites_pre_fix + sites_true(filter -v) == sites_true` — with `pre_fix_fold_is_unsound` as the stale-value witness and `single_write_fold_is_sound` as the converse. Measured `176 ≠ 9` is pinned as a witness, NOT derived (no address space in the model) | 22 verified, 0 errors | landed, gated — see `C_UB_PROOF.md` §32. Fixes: the copy-propagation transform now counts the `-v` write (**a shared transform: this half is an OFFER to the other backends** — `./fail` 560/3 and `fail-estree` 562/1 unchanged), the C demotion census demotes the target, and its length bound is dropped (heap). Also fixed: the `strcpy(name, buf)` arm had no `;` (cc rejected the program the first time the arm became reachable). C gate 623/21/7 vs 622/22/7 before — `000__04h_complex_examples.sh` fixed, no file newly failing. Tripwire: `copy_propagation::tests::printf_v_is_a_write_site`, proven both ways |
| `proofs/verus/c_let_scope.rs` | **C generator**: `let` under a GLOB-MARKED word. The core prefixes any unquoted word that could pathname-expand with `\x01SH2GLOB\x01`, so `let u=u*2` reaches the renderer as `\x01…u=u*2` — not arithmetic — and both native paths declined it; the arm fell back to running `(( … ))` in a CHILD shell, which pushes the old value down, leaks the marker into the child's text, and has no write-back. Measured `u=7; let u=u*2; echo "[$u]"` → bash `[14]`, C `[7]`: silent data loss with rc 0. Model: a Store as a finite map, two Modes (`Native` writes the parent, `Child` writes a discarded fork), `after`/`visible`/`status`; proves `child_write_is_invisible` (the parent keeps its value whatever the child computed), `modes_disagree` (so a fallback across modes is a correctness choice, not a perf choice), `child_site_reports_success_without_effect` (why it was silent), `strip_recovers_the_text` + `marked_text_is_not_arithmetic` (the marker is a FLAG, not part of the value), `every_assignment_shape_is_native` (the licence for the fix) and `fallback_is_additive` (the native parse runs iff `let_render` declined, so no shape that rendered before changes) | 18 verified, 0 errors | landed, gated — see `C_UB_PROOF.md` §33. Fix: `strip_glob` before the arithmetic parse + the NATIVE-PARSE fallback for assignment text (`let u=u*2`, unspaced). **Plus the ERROR path (same round):** arithmetic is PARTIAL — `Outcome = Val/Err`, `ev_div` errors on a zero divisor while `rendered_div` is total (`(r == 0 ? 0 : l/r)`, C would SIGFPE), so the value 0 is a lie only the STORE can repair. `arith_static_zero_divisor` (a `/`/`%` whose divisor folds to constant zero) now suppresses the store at BOTH assignment sites — the `let` arith-assign arm and the statement hook before the speculative-shadow arm — measured `u=7; let u=u/0` → `[7] rc=1` (was `[0] rc=1`), `(( u=u/0 ))` likewise, `let u=u/2` control `[3]`. Proved: `semantics_errors_on_zero`, `render_is_total_where_semantics_errors`, `detection_is_sound`, `error_aborts_the_store` (both modes), `error_status_is_one` (Err and Val(0) agree on status 1), `detection_is_incomplete` (the honest limit), `both_sites_share_one_predicate`. C gate 623/21/7 — same totals as the previous round. **Plus the EXPANDED word (same round):** `let n=$x*2` arrives as `Interpolate([lit "n=", getVar(x), lit "*2"])`, not a `Str`, so the arm's `Str` pattern never matched and the builtin fell to the **no-op tail** — `x=4; x=5; let n=$x*2` → bash `[8]`, C `[0]` with rc 0 and no store emitted at all (measured; wider than the `${#a[@]}` case it was pinned for — the whole `let`-with-expansion family). Fix: `interp_let_text` reconstructs the arith text for the shapes with a faithful textual spelling (`getVar` → a BARE NAME, `${#a[@]}` → kept textual for `subst_array_counts`) and reuses the native route; a lookahead refuses `$x1` (a name followed by a name character is one word), and the route is gated on `store_read`'s own predicate (`store` / type-verdict membership) because the native store writes the C IDENT while a Str-homed var is READ through `_sh_env` — a different home (registering the var instead flipped reads onto a NULL decl and **aborted**, measured). Proved: `name_read_agrees_with_expansion` (the expansion's value and the bare-name arith read agree), `reconstruction_has_no_dollar` (the arith parser refuses `$` operands by design), `undelimited_name_is_refused` (the lookahead), `store_is_sound_when_homes_agree` / `native_store_requires_the_ident_home` (one predicate, so a store can never pick the other home) and `gate_is_conservative` (where it declines, the child site's write was already a parent no-op). Measured after: six-shape probe all matching (`${#a[@]}` → 3, `${#a[@]}+1` → 4, `$x` → 4, `$x*2` → 8, `${x}*2` → 8, `x-1` → 4). **Plus the multi-word LIST (same round):** `let` takes a list and reports the **last** word's truth; the arm rendered only `items.first()`, so the tail vanished and the status came from the wrong word — measured `let c=3 0` → bash `rc=1`, C `rc=0` (the `0` never evaluated) and `let d=0 4` → bash `rc=0`, C `rc=1`. (Pure-assignment lists like `let a=1 b=2` were already split by the core transform, which is why only the MIXED list was wrong.) Fix: the per-word renderer is factored into `let_word_c` and the multi-word call is rendered as a comma list, so each word's stores land in order and the LAST one leaves its verdict in `_sh_rc`; a word that needs the child site falls the whole call back to the single-word path (a site inside a comma list is a fork whose write never returns). Also closed: the `${#a[@]}` branch bypassed the HOME gate and emitted a store to an undeclared ident — a C COMPILE ERROR (`a=(1 2 3); let n=${#a[@]}` → `'n' undeclared`, measured); the gate now covers both branches, so that shape compiles and declines. Proved: `status_of_words` (the list's status is the last word's), `status_is_not_the_first_word` (a witness set where the first-word rule is wrong in BOTH directions), `status_is_the_last_word`, `words_compose_left_to_right` + `composed_store_reads_back` (`let e=5 e=e+1` → 6 requires the second word to see the first's write) and `empty_list_is_failure`. Measured after: `let a=1 b=2`, `let c=3 0`, `let d=0 4`, `let e=5 e=e+1`, `let f=1 g=7 h=9` all match bash. **Plus ARRAY names in arithmetic (same round):** bash's arith denotes ELEMENT 0 for an array name on BOTH sides; the generator wrote the C ident (`a = temp`, `error: assignment to expression with array type` — a COMPILE ERROR for int and word arrays alike) and read it as a decayed pointer (`a=(1 2 3); let b=a+1` → 1 where bash gives 3). Fix: the write goes to element 0 keeping the other elements and the length (`a=(1 2 3); let a=9` → `[9][3][3]`, `a=(); let a=5` → `[5][1]`), compound ops read element 0 first (`let a+=4` → 5), and the read is presence-guarded (`atoll` never sees a NULL word slot). The subtle part is OWNERSHIP: the statement path already has the documented subscript-0 rule, so the arith arm stores only under a `let_owns_store` flag and is otherwise value-only — emitting both double-evaluated the RHS and `let a+=4` printed `[9]` (measured). Proved: `name_ignores_every_other_element`, `read_is_the_element_not_the_array`, `store_writes_only_element_zero`, `double_store_compounds` (the `[9]` witness as arithmetic: `a0+2*rhs`), `one_owner_only`. The ASSOCIATIVE target is the same rule with the string key `"0"` (`declare -A m=([a]=1); let m=5` → `[1][5]`): value-only in the arith arm, since the statement path's element writer owns it and `m = …` on a k/v/n table is `'m' undeclared` (measured). STILL OPEN, pinned: an expanded `let` whose target is Str-homed still reaches the child site (`x=2; y=3; let n=$x+$y` → C `[]` where the var is env-homed); a divisor that is zero only at RUN time still stores 0 where bash aborts; `u=$(( u/0 ))` is FATALLY fatal in bash (the shell exits) which the total divider continues past; `${#a[@]}` in an unquoted `let` word (an Interpolate, not a `Str`) still reaches the child site |
| `proofs/verus/c_redirect.rs` | **C generator**: the redirect reorder + word quoting — fd-prefix parse round trip, the `'`-splice quoter (`run`/`esc` state machine), the dup/close raw arm's quote-freedom, `commute_here` + `reorder_safe` (emit_order preserves the fd table under `safe(rds)`) with `n1_fd0_conflict` proving the condition necessary, and the ps-flip monotonicity (`flip_safe_mono`); named mutants m1-m3 pin the escape/quoting/terminator claims | 46 verified, 0 errors | landed, gated — see `C_UB_PROOF.md` §29; measured 2026-11-01 `/tmp/redprobe` (bash FROM_FILE vs generated FROM_HEREDOC); model fix: `reads0` widened to `W|Wc|A|R|Rplus` to match `written`'s mode set (the frame rule was provably false) |
| `proofs/verus/append_store.rs` | `transforms/append_to_store.rs` (counted-loop append → indexed store, per-trip + whole-loop induction) | 20 verified, 0 errors | landed, gated — store-forward sweep |
| `proofs/verus/split_set.rs` | `transforms/split_set.rs` (isSmallInt routing partition soundness + merge agreement) | 14 verified, 0 errors | landed, gated — store-forward sweep |
| `proofs/verus/echo_return.rs` | `transforms/echo_return.rs` whole pass: body echo → Return + call-site echo(fnValue) over statement sequences/lists (nested if-arms, loops) | 65 verified, 0 errors | landed, gated at `echo_return.rs:65:40` — Item 13; whole-pass theorem `echo_return_sound`, negative controls `pin_whole_pass_statement_position` / `pin_nested_if_whole_pass`, mutant row re-measured red |
| `proofs/verus/arith_forms.rs` | `transforms/arith_forms.rs` (let-arg text → Assign/IncDec arith → Assign stmt) | 15 verified, 0 errors | landed, gated — arith-lowering sweep |
| `proofs/verus/counted_while_forinit.rs` | `transforms/counted_while_forinit.rs` (init + counter-while + step → ForInit) | 13 verified, 0 errors | landed, gated — arith-lowering sweep |
| `proofs/verus/scc.rs` | `shir_passes/scc.rs` (SCC contract + condensation acyclicity) | 21 verified, 0 errors | landed, gated — verdict-analyses sweep |
| `proofs/verus/used_before_decl.rs` | `shir_passes/used_before_decl.rs` (must-defined dataflow) | 15 verified, 0 errors | landed, gated — verdict-analyses sweep |
| `proofs/verus/maskable.rs` | `shir_passes/maskable.rs` (mask_threshold soundness) | 89 verified, 0 errors | landed P22, gated — stated on the analysis's own tree (`E`/`ev` with truncating `/`,`%`, `const_value`/`fold`, `counter_shape` as the `linear_parts` shape table, `nested_mods`/`nested_min`/`skel`/`mask_threshold`). Proved: fold preservation (`fold_ev`, `const_ev`); the fold-aware overflow guard (`no_overflow` = `const_value(fold e) = Some v ⇒ fits v` conjoined over children, because the fold recombines constants it never re-checks); the linear/square threshold arithmetic (`lin_bound`, `sq_bound`) and the per-shape steps (`lin_step`, `sq_step`); the nested-mod join (`jmin_left`/`jmin_right`, `mod_bounds`, `trunc_mod_bounds`); the 64-bit width law `is_pow2_lit d ⇒ d = 2^k, k ≤ 62` (`pow2_has_a_shift`) and, for that k, mask = `%` and shift = `//` (`mask_is_modulo`, `shift_is_division`, `the_mask_arithmetic_is_exact`) by `div_mod_pow2.rs`'s bit-vector technique — no width claim assumed. Refusals pinned beside accepted rows (non-positive divisor, `init_ge_zero` false, foreign var, negative coefficient, negative constant, nested `/`, cubic) plus `the_table_accepts_the_shapes_it_should`, so each refusal excludes only what it names. Three divergences recorded as counterexample theorems (non-pow2 divisor accepted by the shared table while masking is exact only for powers of two; a wrapping constant accepted as unconstrained — `i64::MAX*2` read as positive i128 while the machine value is `-2`; the fold-manufactured out-of-range literal `(5 % 8) + i64::MAX`). **CLOSED**: the arbitrary-tree consumer law is proved — `counter_shape_bounds` (case analysis over `E` mapping each accepted shape to `lin_step`/`sq_step`), `skel_bounds` (the `const_value`/`counter_shape` cases through `fold_ev`/`const_ev`) and `threshold_bounds` (nested-mod recursion through `jmin_some`): `mask_threshold(e, d, lo_ok, lt) == Some(t)` under the bound/range/`no_overflow`/literals hypotheses gives `0 <= ev(e, i) <= i64max` for every tree |
| `proofs/verus/lifetime.rs` | `shir_passes/lifetime.rs` (walk-level span coverage + escape conservatism; min/max touch fix) | 73 verified, 0 errors | landed 2026-12-18, gated — `lifetime_walk_sound` proves the shipped access/escape walk computes the spans and escape set it is used for (consumption as corollaries; pre-fix span-shrink witness in-file); 13 pins mirror 13 of the 14 unit tests; mutant `escape_or_to_and` red 69v/4e |
| `proofs/verus/numstr.rs` | `shir_passes/numstr.rs` (seed-table consistency) | 11 verified, 0 errors | landed, gated — verdict-analyses sweep |
| `proofs/verus/numeric_observed.rs` | `shir_passes/numeric_observed.rs` (marked ==> all-uses-numeric) | 10 verified, 0 errors | landed, gated — verdict-analyses sweep |
| `proofs/verus/str_splice_fold.rs` | `transforms/str_splice_fold.rs` (Interpolate → StrSplice denotation identity) | 11 verified, 0 errors | landed, gated — string/cursor sweep |
| `proofs/verus/str_chop_cursor.rs` | `transforms/str_chop_cursor.rs` (grab/strip cursor dynamics + read law) | 17 verified, 0 errors | landed, gated — string/cursor sweep |
| `proofs/verus/hoist_loop_invariants.rs` | `transforms/hoist_loop_invariants.rs` (leading invariant run → guarded prologue) | 25 verified, 0 errors | landed, gated — loop-hoist; 0-trip hole FIXED (BUGS_FOUND 7) |
| `proofs/verus/direct_calls.rs` | `transforms/direct_calls.rs` (capture-of-pure-function → direct call) | 19 verified, 0 errors | landed, gated — suites-then-proofs trio, **re-authored 2026-10-30** (the originals were lost with the sweep files; see §(b).1 note) |
| `proofs/verus/cat_read.rs` | `transforms/cat_read.rs` (statement cat → ForEachLine) | 18 verified, 0 errors | landed, gated — suites-then-proofs trio, re-authored 2026-10-30 |
| `proofs/verus/grep_o.rs` | `transforms/grep_o.rs` (grep -o shapes → grepMatches) | 19 verified, 0 errors | landed, gated — suites-then-proofs trio, re-authored 2026-10-30 |
| `proofs/verus/exec_call_fold.rs` | `transforms/exec_call_fold.rs` (payload-free Exec in carrier → canonical exec call) | 8 verified, 0 errors | landed, gated — carrier-canonicalization |
| `proofs/verus/interp_lit_merge.rs` | `transforms/interp_lit_merge.rs` (frozen-literal Expr part → Lit + adjacent-Lit merge) | 24 verified, 0 errors | landed, gated — part-canonicalization |
| `proofs/verus/strip.rs` | `shir_passes/strip.rs` (ForInit → Block(init + While) + continue splice; first-class `Continue` ONLY — the legacy `Expr(Call("continue"))` arm was deleted upstream in `9928671cd`, so the model no longer claims that fix) | 38 verified, 0 errors | landed, gated — forinit-lowering; **UNIVERSAL LAW** `strip_preserves_run` + invariant `splice_run_agrees` added 2026-11-24 (was pins-only), re-pinned 12 → 38 |
| `proofs/verus/loop_int_lift.rs` | `transforms/loop_int_lift.rs` (literal string list → `Int` elements, when the loop variable carries the caller's INT verdict and the body never reads it as text) | 23 verified, 0 errors | landed, gated at `loop_int_lift.rs:23:40` — text→int lift; **UNIVERSAL LAW** `lift_sound` (binding agreement: `eval(body, var := Text(s)) == eval(body, var := Int(k))` for every canonical element with no text-read of `var`) + invariants `stmt_agrees` / `eval_agrees`; 12 pins (9 MAPPED and executed incl. generated `pin_lift_keeps_value_live`, 3 UNMIRRORED by design); manifest `loop_int_lift_sync.txt` (source sha `66b474398935`, proof sha `6dd9270cbadf`) |
| `proofs/verus/status_reads.rs` | `shir_passes/status_reads.rs` (backward `$?`-liveness scan: which definite stores are observable by a later `$?` read or by the process exit) | 28 verified, 0 errors | landed, gated — analysis liveness/soundness; **LAWS** `dead_store_law` (dead store unobservable) + `reader_sees_live_store` / `no_reader_keeps_only_the_exit_store` (every read and the exit observe a kept store or init) + `scan_agrees`/`live_agrees` bridging scan→closed form; 11 pins (all 11 mapped to source tests, including the restored body-localization tests) |
| `proofs/verus/uae_terminators.rs` | `transforms/unreachable_after_exit.rs` + `shir.rs` `stmt_terminates`/`loop_escapes` (all other terminator arms: `Break`, `Continue`, `Return` in-function, and constant-true `While`/`ForInit` with no escaping break) | 33 verified, 0 errors | landed, gated at `uae_terminators.rs:33:40` — **LAWS** `trunc_sound` / `step_trunc`, `loop_without_escape_never_falls_through`, `return_truncates_only_a_function_body`, `break_truncates_its_own_list`, `continue_truncates_its_own_list`, `exit_truncates_its_own_list`; 12 pins all MAPPED to generated executed tests (`uae_terminators_pin_tests.rs`); `BreakCall` is not a direct terminator (source `_ => false`) but escapes loops; sync manifest regenerated with source shas `shir=49eba27daf49`, `transforms/unreachable_after_exit=d7eb47180cc6` and proof sha `58e376a31ad2` |
| `proofs/verus/shir_native_perl_emit.rs` | `transforms/shir_native_stmt.rs` cluster G*: Perl-source emission quoting law (`perl_quote`/`native_perl_e_stmt`, `@ARGV`) plus the `-ne` fold's line law (`native_perl_ne_stmt`, `perl_print_prefix`) | 35 verified, 0 errors | landed, gated at `shir_native_perl_emit.rs:35:40` — **LAWS** `perl_literal_roundtrip`, `every_char_roundtrips`, `dollar_question_crosses_literally`, `perl_quote_leaves_no_live_dollar`, `argv_prelude_law`, `decode_table_preserves_perl`, `refusal_is_conservative`, `code_is_emitted_verbatim`, `ne_prefix_scan_no_sigil`, `perl_ne_law` (blank lines kept, chomp vs plain, unterminated last record); 7 pins MAPPED/executed (4 new `-ne` pins); fixed three `native_perl_ne_stmt`/`perl_print_prefix` defects (blank-line skip, non-chomp newline, prefix interpolation/suffix); model mutant red (`34 verified, 1 error`) |
| `proofs/verus/shir_native_status_folds.rs` | `transforms/shir_native_stmt.rs` cluster G (part 4): status-only and identity folds (let/declare, normalize, trap, rm, subshell, perl -e, perl -ne, bash script, sort) | 72 verified, 0 errors | landed, gated at `shir_native_status_folds.rs:72:40` — **LAWS** include corrected `perl_ne_law`/`perl_ne_law_t` (chomp vs plain differ; blank lines kept), `chomp_changes_terminated_bytes`, `blank_lines_are_kept`, `the_prefix_is_kept`; 23 pins MAPPED/executed |
| `proofs/verus/shir_native_chain.rs` | `transforms/shir_native_stmt.rs` cluster D2: the chain folds (`test_and_to_if`, `test_chain_to_if`, `cmd_and_chain_to_if`) | 21 verified, 0 errors | landed, gated at `shir_native_chain.rs:21:40` — **LAWS** `test_and_to_if_law`, `test_chain_to_if_law`, `cmd_and_chain_to_if_law`, `chain_ok`, `chain_fold`, `chain_refusal_keeps_the_statement`, `the_chain_fold_fires`, `chain_fires_and_runs`; 5 pins (3 MAPPED, 2 UNMIRRORED); sync manifest `shir_native_chain_sync.txt` (source sha `shir_native_stmt=a83ae74d3e4c`, proof sha `35b255040520`) |
| `proofs/verus/shir_native_echo.rs` | `transforms/shir_native_stmt.rs` cluster E: echo/printf byte equivalence | 26 verified, 0 errors | landed, gated at `shir_native_echo.rs:26:40` — **LAWS** `echo_emits_the_same_bytes`, `printf_emits_the_same_bytes`, `printf_index_is_slice`; 8 pins all MAPPED/executed; sync manifest `shir_native_echo_sync.txt` (source sha `shir_native_stmt=a83ae74d3e4c`, proof sha `8e189ebe723f`) |
| `proofs/verus/shir_native_cond.rs` | `transforms/shir_native_stmt.rs` cluster D3: the if/while condition families | 10 verified, 0 errors | landed, gated at `shir_native_cond.rs:10:40` — **LAWS** `if_test_cond_law`, `test_exit_stmt_law`, `while_test_cond_law`; 5 pins (all UNMIRRORED); sync manifest `shir_native_cond_sync.txt` (source sha `shir_native_stmt=a83ae74d3e4c`, proof sha `44da0201ee1c`) |
| `proofs/verus/shir_native_redirect.rs` | `transforms/shir_native_stmt.rs` cluster B: the redirect write fold | 21 verified, 0 errors | landed, gated at `shir_native_redirect.rs:21:40` — **LAWS** `redirect_writes_the_same_bytes`, `append_mode_appends`, `parse_echo_agrees`, `parse_echo_with_content`; 8 pins all MAPPED/executed; sync manifest `shir_native_redirect_sync.txt` (source sha `shir_native_stmt=a83ae74d3e4c`, proof sha `bc391c9b9405`) |
| `proofs/verus/shir_native_quoting.rs` | `transforms/shir_native_stmt.rs` cluster H: the literal quoting/escaping round trips (perl_quote, tr_set_escape, decode_capture_escapes, decode_echo_escapes, regex_escape_literal) | 19 verified, 0 errors | landed, gated at `shir_native_quoting.rs:19:40` — **LAWS** `escape_roundtrip`, `perl_double_quote_roundtrip`, `tr_set_roundtrip`, `captures_escape_roundtrip`, `echo_escape_roundtrip`, `bre_escape_roundtrip`; 7 pins (all UNMIRRORED); sync manifest `shir_native_quoting_sync.txt` (source sha `shir_native_stmt=a83ae74d3e4c`, proof sha `7ad6340fe7bb`) |
| `proofs/verus/shir_native_herestring.rs` | `transforms/shir_native_stmt.rs` cluster H2: the herestring collapse (empty herestring, cat/tr/grep shapes) | 20 verified, 0 errors | landed, gated at `shir_native_herestring.rs:20:40` — **LAWS** `empty_herestring_emits_the_true_status`, `collapse`, the semantic bash and bridge lemmas; 3 pins (all UNMIRRORED); sync manifest `shir_native_herestring_sync.txt` (source sha `shir_native_stmt=a83ae74d3e4c`, proof sha `b4092c0ad51c`) |
| `proofs/verus/shir_native_files_invariant.rs` | `transforms/shir_native_stmt.rs` (item A.1): the file-record invariant (files == disk on truncating programs; cat P substitution) | 38 verified, 0 errors | landed, gated at `shir_native_files_invariant.rs:38:40` — **LAWS** `files_sound_step`, `second_redirect_is_refused`, `append_is_refused_by_the_pass`, `cat_reads_current_disk`, `files_sound_on_truncating_programs`, `record_keeps_every_other_key`, `truncate_then_append_diverges`, `echo_bytes_are_what_bash_writes`, `refused_write_drops_the_entry`, `absent_entry_is_not_stale`; 9 pins all MAPPED/executed; sync manifest `shir_native_files_invariant_sync.txt` (source sha `shir_native_stmt=a83ae74d3e4c`, proof sha `509205a08e05`) |
| `proofs/verus/shir_native_test_render.rs` | `transforms/shir_native_stmt.rs` cluster D: the test-render round trip ([[ ]] rendering) | 15 verified, 0 errors | landed, gated at `shir_native_test_render.rs:15:40` — **LAWS** `render_tokens_is_bash`, `test_renders_to_the_same_truth`; 7 pins (all UNMIRRORED); sync manifest `shir_native_test_render_sync.txt` (source sha `shir_native_stmt=a83ae74d3e4c`, proof sha `7ecf299a8bb5`) |
| `proofs/verus/shir_native_while_multi.rs` | `transforms/shir_native_stmt.rs` cluster D3: the multi-cond while fold (`native_while_multi_cond`) | 9 verified, 0 errors | landed, gated at `shir_native_while_multi.rs:9:40` — **LAWS** `multi_cond_loop_law`; 5 pins (all UNMIRRORED); sync manifest `shir_native_while_multi_sync.txt` (source sha `shir_native_stmt=a83ae74d3e4c`, proof sha `a6fe35acbaf5`) |
| `proofs/verus/shir_native_find_ls.rs` | `transforms/shir_native_stmt.rs` (F3): the find/ls fold (the `-name` matcher, the accept grammar, the head splice) | 18 verified, 0 errors | landed, gated at `shir_native_find_ls.rs:18:40` — **LAWS** `perl_substr_neg_is_the_suffix_glob`, `find_accepts_iff_shape`, `find_accepts_a_greedy_multi_pattern`, `head_take_is_the_first_n`; 4 pins (all UNMIRRORED); sync manifest `shir_native_find_ls_sync.txt` (source sha `shir_native_stmt=a83ae74d3e4c`, proof sha `ea39af338046`) |
| `proofs/verus/shir_native_constant_pipeline.rs` | `transforms/shir_native_stmt.rs` cluster G (part 1): the constant-pipeline fold (`native_constant_pipeline`) | 16 verified, 0 errors | landed, gated at `shir_native_constant_pipeline.rs:16:40` — **LAWS** `fold_is_sound`, `fold_status_is_sound`; 10 pins all MAPPED/executed; sync manifest `shir_native_constant_pipeline_sync.txt` (source sha `shir_native_stmt=a83ae74d3e4c`, proof sha `e73861d9b638`) |
| `proofs/verus/shir_native_command_v.rs` | `transforms/shir_native_stmt.rs` (command -v): the command -v fold (status and path agreement with bash) | 19 verified, 0 errors | landed, gated at `shir_native_command_v.rs:19:40` — **LAWS** `status_law`, `sink_law`; 11 pins all MAPPED/executed; sync manifest `shir_native_command_v_sync.txt` (source sha `shir_native_stmt=a83ae74d3e4c`, proof sha `29fa8993181d`) |
| `proofs/verus/shir_native_command_noop_cond.rs` | `transforms/shir_native_stmt.rs` (the ! command no-op cond fold) | 25 verified, 0 errors | landed, gated at `shir_native_command_noop_cond.rs:25:40` — **LAWS** `status_law`, `redirect_failure_dominates`, `no_specs_command_succeeds`, `worded_command_is_refused`, `other_name_is_refused`, `block_inner_is_refused`, `refusal_is_conservative`; 9 pins all MAPPED/executed; sync manifest `shir_native_command_noop_cond_sync.txt` (source sha `shir_native_stmt=a83ae74d3e4c`, proof sha `df9ec95b9b5d`) |
| `proofs/verus/shir_native_f1.rs` | `transforms/shir_native_stmt.rs` cluster F1: the f1 pass laws (tr join, tr line count, wc -l, head/tail -c byte windows, plain sort) | 74 verified, 0 errors | landed, gated at `shir_native_f1.rs:74:40` — **LAWS** `head_window_law`, `tail_window_law`, `tail_bytes_law`, `head_bytes_law`, `tr_join_law`, `tr_line_count_law`, `wc_l_law`, `plain_sort_law`; 11 pins all MAPPED/executed; sync manifest `shir_native_f1_sync.txt` (source sha `shir_native_stmt=a83ae74d3e4c`, proof sha `f5d25bd156b3`) |
| `proofs/verus/counted_arith_forinit.rs` | `transforms/counted_arith_forinit.rs` (structured-Arith counted-while → ForInit) | 12 verified, 0 errors | landed, gated — arith-recovery |
| `proofs/verus/arr_load_fwd.rs` | **RETIRED** — the `arr_load_fwd` transform was DELETED from the core (it imported helpers the crate had made private; §(d)(vii)); the model is a superseded-design record, outside every total | 37 verified, 0 errors | retired, gate-kept — element-forward |
| `proofs/verus/method_lowerings.rs` | `transforms/method_lowerings.rs` (shared method lowerings: `getVar(N).abs()` → ternary; statement `getVar/arrayItems(N).reverse()` → `setVar(N, arrayItems(N).reverse())`) | 29 verified, 0 errors | landed, gated — method-lowering; **LAWS** `rewrite_expr_sound` (value preserved), `reverse_rewrite_sound` / `stmt_sound` / `stmts_sound` (store and output preserved), negative control `negative_control_identity_abs_is_wrong`; 12 pins (all UNMIRRORED: no source unit suite) |
| `proofs/verus/isolate_accumulate.rs` | `transforms/isolate_accumulate.rs` (single-use pure temp → inlined use) | 29 verified, 0 errors | landed, gated — temp-isolation; **UNIVERSAL LAW** `isolate_sound` (inlining preserves every name except the temp when the suffix neither writes it nor races the RHS free vars) + negative control `unstable_rhs_breaks_the_law`; 9 pins (8 mapped, 1 UNMIRRORED) |
| `proofs/verus/lane_private.rs` | `shir_passes/lane_private.rs` (lane-nest classification verdict) | 62 verified, 0 errors | landed, gated at `lane_private.rs:62:40` — lane-verdict; **LAWS** `classify_sound`, `full_gate_rejects_undef_write` over the extended `classifiable_full` gate (full veto set + non-empty writes), plus the veto/monotonicity family; 9 pins all MAPPED and executed |
| `proofs/verus/analysis.rs` | `shir_passes/analysis.rs` (RuntimeFootprint verdict) | 54 verified, 0 errors | landed, gated at `analysis.rs:54:40` — re-stated 2026-12-26 against the full walker (no fuel): `footprint_complete` (walk == !fragment) and `footprint_sound` (`!walk ==> runtime-free fragment`) over an independent fragment predicate covering every live statement/expression/arithmetic arm, the 15-name pure-call table, the Output fd-target rule and the fail-closed arms; 8 pins all MAPPED and executed; mutant row 0v/2e |
| `proofs/verus/loop_opt.rs` | `shir_passes/loop_opt.rs` (leading-run hoist) | 21 verified, 0 errors | landed, gated — loop-hoist-shir |
| `proofs/verus/restructure.rs` | `shir_passes/restructure.rs` (goto-elimination shapes) | 20 verified, 0 errors | landed, gated — restructure-carveout |
| `proofs/verus/optimize.rs` | `shir_passes/optimize.rs` (census shapes + drop) | 17 verified, 0 errors | landed, gated — optimize-delta |
| `proofs/verus/type_query.rs` | `transforms/type_query.rs` (`type NAME...` -> `echo` of the answers) | 17 verified, 0 errors | landed, gated -- the unproven Tier-1 candidate: answers come from the program's functions and the true-builtin table (61 entries, measured), or the call is kept. Proves names+ORDER preserved (so `type f | head -1` reports f), every emitted line answered (`all_classified`), and a mixed known/unknown list refused WHOLE -- no partial answer swallowing bash's not-found line. Function beats builtin; an external is never answered. Table MEASURED Rust-side, since the model takes it as a parameter: `builtin_table_matches_compgen` asserts it equals `compgen -A builtin` on the bash that runs the suite (which is how `.`, `:`, `break` were found missing from a table that had been recited as 58), and `builtin_table_excludes_externals_and_has_no_copies` keeps `ls`/`head` out and the list duplicate-free |

**Obligation accounting for THIS checkout** (measured 2026-11-08 against
`harness/verus-gate.sh`'s `MODELS` list — the only authority for what the gate
actually verifies — split with `git -C sh2perl ls-files proofs/verus`, i.e. by
whether a fresh clone of the branch receives the file):

| | models | obligations |
|---|---|---|
| `c_*` (C generator), committed on the branch | 18 | 685 |
| `c_*`, untracked here — branch-only | 6 | 180 |
| transform/shIR, committed on the branch | 20 | 382 |
| transform/shIR, untracked here — branch-only | 33 | 558 |
| conditional trio, committed on the branch | 3 | 53 |
| **committed on the branch — what a clone verifies** | **41** | **1120** |
| **untracked here — verified by this checkout only** | **39** | **738** |
| gate total (every `MODELS` entry) | 80 | 1858 |
| retired i32 pair — verified, never counted (`RETIRED_MODELS`) | 2 | 12 |

Of the 1858 obligations the gate runs here, **738 across 39 models come
from files that are not on the branch**: they exist only as untracked files in
`sh2perl/proofs/verus/`. Quote **1120** as the number the branch proves, and quote
738 only as "present in this checkout, absent from the branch" — never as
verified by CI or by a clone, which fails those 39 entries. The
Tier-1-only view is **1067** in-tree against 738 branch-only: the conditional
trio's 53 obligations are committed but sit outside the Tier-1 totals (they
have their own paragraph below). Until 2026-11-08 the
gate reported them as `? verified, ? errors`: an absent file was handed to
Verus, so a missing model was indistinguishable from a failing proof in a log
skim. `check_model` now has an existence pre-check that names the missing file.

**Update 2026-11-09 (second): `word_boundary.rs` (14 verified) joins the gate**
— the parser half of the same session, and the first model of `src/parser/`. It
is committed on the branch, so "committed on the branch" becomes **43 models /
1151 obligations** and the gate total **1889** (the 41/1120 and 80/1858 rows
above remain the 2026-11-08 measurement; the branch-only column is unchanged).

**Update 2026-11-09: `perl_str_escape.rs` (17 verified) joins the gate**, the
first model of `src/perl_backend.rs` — the last backend with no coverage. It is
committed on the branch (`git -C sh2perl ls-files proofs/verus` lists it), so
it moves the "committed on the branch" column of the table above from 41
models / 1120 obligations to **42 / 1137** and the gate total from 1858 to
**1875**; the branch-only column is unchanged. The remaining numbers in that
table are the 2026-11-08 measurement and were not re-derived for this one row.

**Update 2026-11-20: the two gaps this file called out are closed, and two
defects the proofs found are fixed.** (a) `optimize_fold.rs` (23) models
Pass 0.5 — `fold_stmt`/`fold_arith_ast` with the bin/un/pow tables — for the
first time: the refusal table (zero divisor, `i64::MIN / -1`, negative
exponent, unknown op) and the shape-preservation of a refusal are theorems,
and `pow_wrapping`'s comment is now `pow_sq_eq_naive` plus
`pow_wrapping_residue` (repeated squaring `==` `vstd`'s `pow`, hence equal
mod 2^64). Two honest limits: division is modelled truncating (matching
Rust), and the `wrapping_*` arms are only modelled in the no-overflow
domain, because the wrapped i64 state has no Verus spec. (b)
`test_lowering_stmt.rs` (18) is the statement-level rung for the hottest
pass (42/563): `run_preserved` shows the rewrite leaves `(store, status,
trace)` unchanged at every fuel bound, given the leaf equivalence as a
store-polymorphic hypothesis over two separate oracles; the mutant that
drops the `$?` refusal fails. (c) `BUGS_FOUND.md` #7 is fixed
(`runs_at_least_once` in `split_loop`: a possibly-zero-trip loop is no
longer hoisted out of) and #11a's transform side is fixed
(`direct_calls` now drops every multiply-defined name, so the header's
redefinition refusal is real); the C-renderer half of #11a is also fixed —
`collect_fn_defs` now emits one body per name (the last, as bash replaces
the binding), so a program that redefines a function compiles and prints
bash's answer for every call after the redefinition. The remaining
limitation (a call made *between* two definitions) is measured and recorded
in BUGS_FOUND.md rather than guessed at. The hoist model grew 22 → 30 obligations (trip-guard
lemmas), `c_decl_coverage` 51 → 54, and the corpus A/B over the two fixed
passes shows no new failures (the three perl corpus failures — 064_01,
064_hard, unclosed-param-expansion — reproduce with HEAD's versions of
both passes; only 064_hard is in `failing_tests.txt`).

**Update 2026-11-21: `test_lowering_stmt.rs` (58 verified — 35 with If/While, +22 for DoWhile/ForInit/chains, +1 pinning the chain status seed on both faces) and
`fold_arith_ast_pure.rs` (10 verified) join the gate, both COMMITTED in the
`sh2perl` submodule** — the statement-level half of P5 above (`sh2.test`
call → typed boolean preserves the run under the dead-status guard), and
the first model whose implementation text is GENERATED from `src/ir.rs`
rather than transcribed (`fold_arith_ast_pure.rs` is emitted by
`harness/verus-sync-foldarith.sh`; see §(b).4). Both are tracked on the
branch, so the committed column moves 43 / 1151 → **45 / 1196** and the
branch-only column 40 / 773 → **39 / 738**; the gate total is **82 / 1932**
(the same 1924, +35 for the statement model, +10 for the generated module,
−2 because the hand one-node `fold_arith_ast` model it replaces was
deleted from `optimize_pass05.rs`, 25 → 23). Two mutants measured red on
copies of the statement model (34v/1e each, the convention of §(b).3).

**Update 2026-11-23: the statement model's hypothesis is now the SHIPPED guard.**
`test_lowering_stmt.rs` 58 → 63 verified (committed column 45 / **1201**, gate
total **1937**). The earlier premise was the strictly stronger "no `$?` read
anywhere in the arms", which made the theorem cover only a subset of the pass's
firings — exactly the "proviso the code does not guarantee" pattern §(b).5
forbids. It now states `lastexit_scan_top_read` itself: the backward scan
clears at each status writer, so in this calculus the verdict reduces to "the
arm's HEAD is not a `$?` read" (`head_ok` / `guarded_*` / `clean_*`), and a
read AFTER a writer is admitted exactly as the pass admits it
(`pin_read_after_writer_is_covered`), with the transform-side witness
`read_after_writer_in_the_arm_still_lowers` MAPPED and executed by the coverage
sync. Measured before rewriting: 0 of 555 example files sit in the old/new gap
(the shape is real — the witness fires — but the corpus does not exercise it),
and the source was reverted after measuring, so the corpus lowers unchanged.

**Update 2026-11-24: `f32_narrow.rs` 8 -> 10, and its row now names a law.**
The P12 verdict analysis was, with `strip.rs`, one of only two models whose
proof content was pins only -- every other model of record already carried a
stated theorem for its transform. `strip.rs`, the other one, got its law the
same day (next paragraph), so as of 2026-11-24 no model of record is
pins-only. Its correctness law `verdict_is_exact` is now proved
(10 verified, 0 errors, gate id `f32_narrow.rs:10:40`), so the two per-file
rows above read 10 and define the symbols the model actually carries. The
aggregate totals in this section (1858 / 1875 / 1889 and the 80-model row)
are the 2026-11-08/09 measurements of a smaller gate and are NOT re-derived
for this one row, per this file's convention; the gate's own run is the
authority, and it prints the per-file count for every entry.

**Update 2026-11-24 (second row): `strip.rs` 12 -> 38, the last pins-only
model.** `strip` is the one model with loop combinators, so its law needed a
step-agreement invariant strong enough to carry the induction, not a table.
The file now proves `strip_preserves_run`: for every store, cond id, step,
body and ITERATION budget, a straight-line step (`straight(step)` — the
source's step is `i = i + 1`) makes the ForInit combinator and the lowered
While combinator return the same store, with `strip_preserves_lowering`
lifting that to `Block(init ++ [While(cond, splice(body) ++ step)])`. The
per-iteration invariant is `splice_run_agrees` — a spliced body falls through
to the same store, a `continue` ends with the step run exactly once on top of
it, a `break` leaves with the step skipped — joined to `cat_runs` for the
appended trailing step. Statement runs became structural (cons-list blocks,
no fuel) because with a statement budget shared with the loop the equality is
measurably FALSE at small fuel (body `[Write(0,1), Continue]`, step
`[Write(1,2)]`, budget 4: ForInit `{0:1, 1:2}` vs lowered `{0:1}`); fuel
survives only as the loop's iteration count. 38 obligations, 0 errors,
gate id `strip.rs:38:40`. Mutants, all measured: the lowering drops the
splice (`cat(body, step)`) is red at 37 verified / 1 error with three
assertion failures INSIDE `strip_preserves_run` (Next, Cont and Brk paths —
the law, not a pin); splicing the step AFTER the `Continue` is red at 36/2 in
`splice_run_agrees`; deleting `requires straight(step)` from the law is red
at 37/1 on the law's own calls. The primary mutant was run on the real file,
restored byte-identically (sha256 `931e9f69…` identical before and after) and
re-verified clean. Sync: the model lists, the 6 pin_map entries (unchanged
names) and 3 new guards BY NAME (`strip_preserves_run`, `splice_run_agrees`,
the `straight(step)` premise) in `verus-sync-coverage.sh`, with
`proofs/verus/strip_sync.txt` regenerated (proof-fns 6 -> 30, new proof sha,
pins 6). The aggregate totals in this section (1858 / 1875 / 1889, the
80-model row) are the 2026-11-08/09 measurements of a smaller gate and are
NOT re-derived for this row either, per the same convention; the gate's own
run is the authority.

**Update 2026-11-24 (third row): `loop_int_lift.rs` — a NEW model, the
audit's transform-side unclassified entry.** `transforms/loop_int_lift.rs`
rewrites a `for` over a LITERAL list of canonical decimal strings to `Int`
elements, on two gates: the caller's verdict says the loop variable is
INT-typed, and the body never reads it as text. The law is not a syntactic
identity — it is a BINDING agreement, `lift_sound`: for every canonical
spelling `s`, every integer `k` equal to its value, and every body with no
text-read of `var`, `eval(body, var := Text(s)) == eval(body, var := Int(k))`.
The model carries BOTH views of a value (`num` and `txt`), which is what
keeps the guard load-bearing instead of decorative: under a text read the
`txt` view is the original spelling `s` on one side and
`render(canonical_value(s))` on the other, while bash's arithmetic coercion
(`coerce_text`) collapses the numeric view only for a canonical spelling. The
induction is `stmt_agrees` over `eval_agrees`, plus `num_view_agrees` for the
numeric projection (`Arith` is permitted to mention the variable — the
source's `expr_reads_as_text(Arith(_)) = false`). The list-level gate is
`lift_iter_ok` (verdict AND every element canonical — one leading-zero
element refuses the whole list) with `lift_iter_sound`. At the 2026-11-24
revision: 22 verified, 0 errors, gate id `loop_int_lift.rs:22:40`. Mutants,
measured 2026-11-24 on the
final file: dropping the body guard from the law (the pass lifts a body that
reads the variable as text) is red 21v/1e with the failure at the
`stmt_agrees` call INSIDE `lift_sound`; widening the guard DEFINITION so a
bare `Var` is no longer a text read is red 15v/3e (`eval_agrees`'s assertion
and `pin_text_read_blocks`); dropping `is_canonical` from the law is red
21v/1e on the law's own calls; accepting leading zeros is red 19v/3e but ONLY
through the fidelity pins — reported rather than papered over, because for a
body that reads the variable arithmetically "007" and 7 ARE indistinguishable
and the numeric law still holds; the refusal is defence against a use the
syntactic guard does not see. The primary mutant was run on the real file,
restored byte-identically (sha256 `982d9818…` identical before and after) and
re-verified clean. Sync: `loop_int_lift` in the model lists, 11 pin_map
entries (7 mapped onto the source's 5 unit tests, 4 conscious UNMIRRORED —
`"0"`, `""` and the non-digit spelling have no isolating test), 11 guards (7
source shapes: the four walkers, the `Arith` arm, the verdict+body gate line,
the per-element lift; plus the law, its two invariants and the law's
body-guard premise BY NAME), baseline `proofs/verus/loop_int_lift_sync.txt`
(proof-fns 17, pins 11). The aggregates (1858 / 1875 / 1889, the 80-model row) are
NOT re-derived for this row either — the gate's own run is the authority.
The §(b).3 sentence counting mutants (38 over 36 models) is likewise a frozen
aggregate and is NOT re-derived; this row contributes its own four measured
mutants, listed above.

**Update 2026-12-16: `loop_int_lift.rs` — re-pinned at 23 verified, 0 errors.**
The model gained the executed witness `pin_lift_keeps_value_live` (a
const-true `1 2 3` list with an arithmetic body) and its generated test in
`src/transforms/loop_int_lift_pin_tests.rs`; the source appends the `pin_tests`
module. Gate entry is `loop_int_lift.rs:23:40`; manifest
`loop_int_lift_sync.txt` regenerates byte-identically (source sha
`66b474398935`, proof sha `6dd9270cbadf`; proof-fns 18, pins 12: 9 MAPPED and
executed, 3 UNMIRRORED by design — `"0"`, `""`, abstract digit>9). Mutants
re-measured at baseline 23: guard dropped 22v/1e (`lift_sound`); guard widened
21v/2e (`eval_agrees`, `pin_text_read_blocks`); `is_canonical` dropped 22v/1e
(`lift_sound`); leading zeros accepted 20v/3e (three named pins). Source
fidelity scope now records that the `i64` parse range and the unmodelled AST
shapes are outside the model.

**Update 2026-11-26: `status_reads.rs` — closes the audit's `status_reads`
GAP.** `shir_passes/status_reads.rs` rewrites nothing; it is the backward
`$?`-liveness scan the Python backend uses to drop dead `__sh_rc = …` stores.
The model proves the two laws that make that drop sound, over a one-register
machine whose per-statement facts are exactly what the source computes:
`reads` = `stmt_reads_status_in(s,false)`, `stores` =
`stmt_definitely_stores_status(s)`, `nested` =
`stmt_nested_reads_before_store(s)`. `live` is the source's backward scan
(`scan`/`live_step`, `need` starts `true`), and `scan_agrees`/`live_agrees`
prove it equal to the closed form `observed_after`/`live_closed` — the bridge
is a theorem, not an assumption. `dead_store_law` proves an un-live definite
store is unobservable by any `$?` read and by the process exit;
`reader_sees_live_store` / `no_reader_keeps_only_the_exit_store` prove every
read and the exit observe a kept store or `init()`. 28 verified, 0 errors,
gate id `status_reads.rs:28:40`.

Mutants (final file, restored byte-identically, sha256 `4ce84f0547e07d6d…`):
(a) drop `dead_store_law` premise `!live(list)[i]` → 27 verified, 1 error;
(b) store no longer resets `need` → simplification failure on
`pin_stores_before_the_nearest_read_are_dropped` (`[true,true,true] ==
[false,true,true]`, no verified/error count); (c) drop `!st.stores &&
st.nested` self-observation → simplification failure on
`pin_nested_after_write_keeps_the_store` (`[true,false,true] ==
[true,true,true]`); (d) drop `observed_after` read anchor → 25 verified, 3
errors. The nested-self-observation case is load-bearing, not decorative.

Not modelled / owed: `stmt_reads_status_in`'s may-over-approximation over the
~30-variant IR (including the `$?`-in-Debug fallback) is a traversal-totality
obligation, not proved here; per-body localization and the `escaped`
caller-status case are sound by construction but not modelled as a
caller/body machine. The model header and this paragraph state that boundary
explicitly; the restored body-localization source tests are now MAPPED.
Sync: `status_reads` in model_srcs/model_dir/pin_map/guard, baseline
`proofs/verus/status_reads_sync.txt`; 11 pins (all 11 mapped to source
tests). The audit now reports `gap 0` and `unclassified 0`,
exit 0. Aggregates (model count, verified/total obligation counts, mutant
totals) are frozen and NOT re-derived; the gate's full run is the authority.

The retired i32 pair (`interval.rs` 5, `i32_bounds_exec.rs` 7 — target never
landed, §(d) P0(iv)) is 12 obligations that count toward no Tier-1 total — the gate still verifies
them (as `RETIRED_MODELS`), so they cannot rot silently, but a green count there
is evidence about a design that never shipped; the
postcondition on the retired exec form lives on its executable function
instead. Every active model has checked failing mutants (see §(b).3 — 40
mutants over 37 models).

The totals this section carried before 2026-11-08 (492 active, 504 with the
retired pair, 976 transform-side, 1841 gated) did not reproduce against either
the gate's `MODELS` list (which sums to 1858) or against the per-file table
(whose 84 rows sum to 1892: 12 from the retired i32 pair, which the gate no
longer runs, plus 22 from `escape_classes.rs` and `f32_narrow.rs` being listed
twice — netting to exactly 1858, the gate's own sum), so they are replaced by
the measured split above rather than re-derived. Every per-file count in the table
is the number the pinned binary reports for that file today, except `strip.rs`,
re-pinned 13 → 12 on 2026-11-08 when its target lost the legacy-continue splice
arm (see that model's SOURCE DRIFT note) and again 12 → 38 on 2026-11-24 when
it gained `strip_preserves_run`; 38 is what the pinned binary reports for the
law-bearing file.

The **conditional models** (`const_status_cond.rs`, `background_decide.rs`,
`process_subst.rs`) are gated but excluded from those totals: each mentions the
denotation of a statement, so none is a Tier-1 verdict theorem. See
`docs/transform-verification.md` §"The middle rung".
 Their proofs, and why Verus rather than
Isabelle fits them (the target is Rust that *produces* the C), are in
`C_UB_PROOF.md` §13–§14.
(NOTE, 2026-11-05: a concurrent worker rolled the tracked tree back to
`1445f283b` mid-session, which reverted `src/c_backend.rs` and five model files;
the pre-rollback snapshot survived as a dangling commit and all six files were
restored from it, so `c_sparse_array` (45), `c_assoc_array` (54) and
`c_join_ifs` (104) verify at the counts listed here again. Ten models named in
`harness/verus-gate.sh` were still absent from `proofs/verus/` (another worker's
rows: `strip.rs`, `analysis.rs`, `loop_opt.rs`, `restructure.rs`,
`optimize.rs`, `counted_arith_forinit.rs`, `arr_load_fwd.rs`,
`isolate_accumulate.rs`, `lane_private.rs`). That is no longer the state: as of
2026-11-08 all 80 model files the gate names are present and every entry
verifies, but most of them are UNTRACKED — see the in-tree / branch-only split
above, which is the distinction absence used to stand in for. `C_UB_PROOF.md`'s closing "Tree state" subsection
carries the detail.) The eight pre-existing counts — and
their seven mutants — were independently reproduced on 2026-10-24 with the
pinned binary (see §(b).3); the three new counts (27/41/25) and their three
mutants were checked the same day in the same session; the P9 trio count
(22) and its mutant (19v/3e) were checked 2026-10-26 in the landing session,
and the three branch counts (53/10/35) were re-verified on the landed files
the same day — no re-proof, byte-identical to the pushed branches.

Correction (2026-10-24), retired 2026-10-26 — see §(d) P0(iv): the two i32
models' target, `arith_bounds`, is absent from `src/` — and from every commit
in recorded history. The live estimator is `arith_abs_bound`/`arith_is_i32`,
proved in Isabelle (`I32Provable.thy`). The two Verus files still verify
(12 green obligations about a superseded design — re-checked after the
retirement banner, still 5/7), but their fidelity premise is void, not stale —
and the sync extractor has no target (its FATAL on the live tree was
verified live: correct behavior, wrong reason to celebrate). They are out of
the gate (`harness/verus-gate.sh` MODELS) and out of the active totals above.
All eight were run under Verus `0.2026.10.18.7d82994` with
rust toolchain `1.99.1` (`--triggers-mode silent --rlimit 40`, `--rlimit 60`
for the exec form and const-status-cond, `--rlimit 80` for redundant-store-elim). The pinned binary lives at
`/opt/verus-0.2026.10.18.7d82994/verus` (re-fetch
`release/0.2026.10.18.7d82994` x86-linux if it ever goes missing). Still no gate runs
these files — re-running one is a manual command from the README, and a
`harness/verus-gate.sh` now exists and is green (Tier 0, landed 2026-10-24):
it re-runs the eight models with exact-count assertions (exit 1 on count
mismatch or Verus error, exit 2 if the binary is absent — never read
"not installed" as green) plus the sync registry described in P0(v). As of
2026-11-09 the gate checks every model and every baseline it names — 123
passed, 0 failed, 4 extractors refusing rather than skipping — and the one
thing still open is pushing the branch, because a fresh clone of `origin`
sees none of it (§(d) P0(v)).

## (a) Which transforms have been proven correct with Verus

Strictly speaking, none — §(b) explains why "proven" needs scare quotes
here. What exists is five checked soundness **models**, one per target:

**1. `i32_provable` — `arith_bounds` interval soundness (`interval.rs`, 5).**
The obligation the renderers need: a marked node's value lies in its
computed interval, and the interval is inside i32's `[-2^31, 2^31-1]`.
Covers the constructors the analysis touches with the exact operator rules
(`+`/`-`/`*`/unary `-`/ternary hull). Carve-outs: it says nothing about the
emitted C (see `C_UB_PROOF.md`), and `i32_provable` currently has no
renderer consumer — the verdict changes no emitted byte. This is also the
proof Isabelle could *not* do: the Isabelle version of the product corner
bound stalled on unfolding `min`/`max`, while Verus's `nonlinear_arith`
discharges it once the four-corner disjunction is supplied.

**2. Same obligation, exec-carrying full-enum form (`i32_bounds_exec.rs`, 7).**
Duplicates `arith_bounds` over the real `ArithAst` shape (all ten
constructors, including `Assign`/`IncDec`/`Index`/`Other`) with the
postcondition ON the executable function — `(found, lo, hi)` triple instead
of `Option`, explicit guards instead of `?`. Two mechanical rewrites
separate it from the source (match-on-`&str` → if-chains,
`then_some` → explicit if); 30 recorded probes found the working shape
(tuple postconditions over self-built values prove nothing; `checked_*`
crosses into `as int` via vstd specs). Strongest artifact of the five, and
still a duplicate, not an annotation (see §(b).1).

**3. `optimize_stmts` Pass 1 — self-assign + unused-`Declare` elim
(`optimize_stmts.rs`, 8).** Note the target is *not* in `transforms/` but
`src/ir.rs:15768`: the `is_self_assignment` filter and the init-less
`Declare` filter with the `collect_referenced_vars` census. Theorem:
elimination preserves the final store from any closed start state (every
referenced name bound). The model pins the census subtlety empirically —
the real census counts a `Declare`'s *own* names as references, so a lone
`Declare[x]` is KEPT — and Pass 0.5 folding is out of scope (separate
constant-fold obligation).

**4. `dead_fn_elim` (`dead_fn_elim.rs`, 25).** Passes 1–4 over def/call/other
statements with interned names: a def survives iff its name occurs as a
literal anywhere. Theorem: elimination preserves the call trace (externals
included) at every fuel bound — hence for unbounded runs. Worklist dispatch
with first-def-wins lookup; the `KEEP_VARIABLES` hatch is a parameter.
Known gap, flagged not proved: the real `collect_expr_strs` skips
`InterpPart::Lit` fragments, so a function referenced *only* through a
concatenated literal is dropped by the real code but kept by the model —
the model is conservative (superset keep-set), and the proof covers every
drop the model makes.

**5. `dead_store_elim` core (`dead_store_elim.rs`, 45).** Read/write census,
purity gate, and purge over store + observable-trace semantics. Theorem:
purging dead stores preserves the event trace and every live variable's
final value from any closed start store. Induction invariant is
live-agreement plus trace equality. Deliberate reductions: the Const guard
is modelled as single-write; dynamic writes make the dead set empty
(uniform outcome, no special case); the escapes set is not modelled
(checked arm-by-arm to be redundant with reads); indexed targets,
case-pattern/`Str`-embedded/`[*]`-IFS/`Ext` reads, and nested-statement
recursion are out of scope — the model covers exactly the droppable scalar
class over flat sequences. **This proof already paid for itself:** modelling
it exposed the soundness bugs in the sibling `redundant_store_elim.rs`
that item 6's effort fixed and proved (plus a third found during that
effort).

**6. `redundant_store_elim` (`redundant_store_elim.rs`, 53).** A scalar
store `x=A` at `i` drops iff a later scalar store to `x` overwrites it
with a clean middle and a clean justifier. Theorem: purging is
observationally exact — same trace, same value for every variable.
Proof is a shadow argument (dropped-then-overwritten vars are
unobservable; chains end at kept stores). Covers the FIXED pass: three
soundness holes repaired in the same effort (arith side effects,
index reads, Str-embedded reads — each with failing-first regression
tests), and both fix-mutants go red. Out of scope, all flagged:
`Ext`-node reads (another worker's uncommitted arm at time of writing),
case-pattern text, env-dump builtins in captures, nested-statement
recursion (same scan per function body), multi-target assigns. Seven
fidelity pins, all mirrored (3 in-module bug tests, cascade + observer
+ index-read in `pin_mirrors.rs`). Branch `verus-rse`, on GitHub,
unmerged pending the `Ext`-WIP owner's rebase (overlapping `expr_reads`
hunk, both keep-direction).

**7. `array_len_fold` (`array_len_fold.rs`, 10).** The `fold()` node
rewrite with refuse-on-doubt guards. Theorem: folding preserves the
evaluated value (element count of the same array binding) from any
store. Both spellings evaluate against the same binding, so the fold
is a renaming with identical denotation; the guards only ensure the
slice spelling MEANS element count. Guard order mirrors the code.
Identifier-ness is an oracle; traversal is out of scope (per-node
theorem). Eight pins, all shape-mirrored 1:1 in-module (dead_fn_elim
precedent — no `pin_mirrors.rs` addition needed).

**8. `const_status_cond` (`const_status_cond.rs`, 35).** The 7-row
restructuring table with refusals. Theorem: rewriting preserves the
(status, print-trace) run from any start status at every fuel bound.
Execution threads the header's bash exit-status rules (body-never-ran
reports 0, taken-body reports last status, untaken-if reports 0);
(fuel, size)-lexicographic induction with two general loop lemmas
covering entry and tails uniformly. Eleven pins: all 7 rows as
shapes, words/elsifs/non-const refusals, plus a fuel-2 behavior run.
Two mutants go red (dropped prepend 31/3, wrong collapse status
33/1). `do…while` omitted (refused in code, nothing to refuse);
StatusZero is observably `([], 0)`. All shape pins mirrored 1:1
in-module (11 tests); the behavior pin is model-internal.

**9. `copy_propagation` (`copy_propagation.rs`, 27).** The substitution
core: single-def table (parameter, with a soundness precondition tying
each entry to the program's unique literal write), the def-before-read
gate, and the read-site fold. Theorem: folding preserves the run
(final store and event trace) from any closed start store. The
induction is single-store (both sides from the same store — full step
equality threads through, since pointwise store agreement cannot prove
`Map` `==`); the invariant is `prefix_ok` (every already-executed def
holds its literal value), and the two-write contradiction
(`count == 1` rules out the second writer) is the lemma that makes the
prefix survive a step. Six fidelity pins mirror the transform's own
tests (fold-after-def, refuse-before-def, multi-def count, copy-def
unfolded, opaque-statement refusal, both-reads fold). The gate-dropping
mutant goes red (25/2). Copy defs, arith/string-digit gates,
`param-const-fold`, `AffixStrip`, quoted-`Interpolate` defs: all out of
scope (the same core; the extensions reuse this gate).

**10. `function_purity` (`function_purity.rs`, 41).** The verdict
predicates and the call-graph fixpoint: purity as the meet over the
`Impure < Emulable < Pure` lattice, per-statement meets, calls as
callee-verdict meet arg-purities. Theorem: under a consistent table, a
Pure verdict means an empty event trace at every fuel and an Emulable
verdict means a capturable-only trace at every fuel. The fixpoint
iteration is not modelled; the theorem takes a consistent table as a
parameter (the real loop's limit satisfies it by construction), and
consistency has three load-bearing conjuncts (recomputation never
drops below the verdict, verdicts land in the lattice, keys are
defined names — dropping any one admits a concrete unsound table, all
found during the proof: the `v[f] = 5`-for-undefined-`f` class makes
`Call(f, [])` compute Pure yet dispatch a `RunCall`). Seven fidelity
pins mirror the verdict's behavior (pure-assign body, Output-is-Emulable,
Other-is-Impure, unknown-callee-Impure, pure-call, impure-arg taint,
pure-runs-silent). The Output-as-Pure mutant goes red (39/2). The
`inline_pure_fns` consumer is out of scope (Tier-3-flavored).

**11. `test_lowering` Tier-1 leaves (`test_lowering.rs`, 25).** The
per-leaf value preservation of the four lowering families — nonempty
(`-n`/`-z`), string equality (`==`/`=`/`!=` as `Not(Ne)`/`Ne`),
numeric comparison (six ops over i64-range ints), glob-affix
(`strHasPrefix`/`contains`/`strHasSuffix` + negations) — over
`Seq<char>` strings with var/literal operands. Theorem: each lowered
leaf evaluates to the same boolean as the source test text, from any
closed store (plus operand-level top lemmas). The full pass obligation
needs statement semantics; these leaves are the Tier-1 carve-out.
Eight fidelity pins mirror the transform's own tests. The
dropped-`Not` mutant goes red (24/1) — the perl-numeric-`==` bug the
`Not(Ne)` encoding exists to avoid. Status liveness, cond position,
nocasematch, compounds, self-recursion: all out of scope there.

**11b. `test_lowering` STATEMENT level (`test_lowering_stmt.rs`, 63) —
the middle rung.** The leaf model above says each lowered test evaluates
to the same boolean; it cannot see that the exchange also changes the
RUN, because a runtime `test` call is silent but WRITES status while a
typed boolean writes none. This model proves the whole condition
exchange sound: for any program whose `Test` conditions sit in a
dead-status position, `exec_list(rewrite_list p)` equals `exec_list p`
from any start status at every fuel — status and print trace together.
Bash's rules are the execution semantics: a taken branch reports its
body's last status, no branch taken reports 0 (not the condition's
status), a loop that never ran reports 0, and a `$?` read observes the
incoming status.

The pass's `cond_status_observable` guard is the premise, and it is
modelled as the SHIPPED scan, not a simplification of it:
`lastexit_scan_top_read` walks an arm backwards with each status writer
clearing the pending read, and since every command in this calculus
writes a status, the verdict reduces to "the arm's HEAD is not a `$?`
read" — stated as `head_ok` + `guarded_list` for arms and `guarded_stmt`
for whole statements, with `clean_*` the rewrite-site form. A read AFTER
a writer is therefore admitted exactly as the pass admits it
(`pin_read_after_writer_is_covered`), and the transform-side witness
`read_after_writer_in_the_arm_still_lowers` is MAPPED and executed by the
coverage sync — the pass really fires on that shape. Statement-position
`[[ … ]] && cmd` chains use the STRICT expression scan instead
(`ir_expr_reads_status`), so a chain's right-hand list must be read-free.
The one premise outside the scan is the grammar fact that no arm/loop
body is empty; `clean_list_blind` is what the guard buys (every command
but the excluded read writes status).

Twenty fidelity pins mirror the transform's table and its
`live_status_*_keeps_the_test` tests, including
`pin_guard_is_load_bearing`: a body that prints `$?` sees status 0 on
the source face and the entry status on the lowered face, so the
unguarded rewrite is refuted, not merely refused. Two mutants measured
on copies: drop the guard from the If arm (34v/1e) and make the runtime
test call stop writing status (34v/1e). Model boundary (not a code
gap): an assignment is not a command in this calculus, so assignment
status inheritance is outside the model — the corpus-grade claim for
that shape rests on the scan hypothesis over the real IR. The
`nocasematch`/self-recursion guards only shrink the firing set and are
left out.

**12. P9 ELIM trio (`elim_trio.rs`, 22).** Three per-pass soundness
obligations over store + observable-trace semantics, proved 2026-10-26 and
gate-registered (`elim_trio.rs:22:40`): (a) `const_condition_elim`
pruning (constant-`If` to the taken branch, `While(false)` drop,
`DoWhile(false)` to its body) preserves the run; (b)
`unreachable_after_exit` truncation after a direct `Exit` preserves the run
(the abort flag makes the tail unobservable; nested exits never deaden the
outer list); (c) `merge_init_assignments` adjacent-pair folding under the
literal-default + pure-RHS + no-self-read gates preserves the run (the
default store is overwritten before any read observes it). Eight fidelity
pins (all eight mapped to the restored const_condition_elim,
unreachable_after_exit and merge_init_assignments source tests); the
inverted-branch mutant goes red (19v/3e). `eval_cond` string parsing, the census gates as
parameters, and the `Exit`-producer firing gap (no shell-lowering producer
constructs `IrStmt::Exit`/`Return` today — same dead-path class as
`for_recovery`) are out of scope / flagged. Coverage sync registered
(`verus-sync-coverage.sh:elim_trio`).

**13. `slice_identity` (`slice_identity.rs`, 10).** The zero-offset fold:
`param("slice", NAME, OFF, LEN)` with a plain-identifier NAME, literal
`OFF` in `{"", "0"}` and absent/empty `LEN` folds to the plain read and
denotes the same string from any store. Eight fidelity pins mirror the
transform's own tests (three fold shapes, real-offset/length refusals
including the `"0"`-length-is-empty rule, non-identifier refusal,
no-change report); the dropped-identifier-gate mutant goes red (9v/1e)
while the value theorem holds — the pin, not the lemma, is load-bearing
(the array-len-fold offset-guard shape). Identifier-ness is an oracle;
traversal is per-node (array_len_fold precedent).

**14. `case_lowering` (`case_lowering.rs`, 29).** Per-pattern value
preservation (Exact as `Not(Ne)`, affixes as the shared primitives, Glob
via the shared-engine oracle called identically on both sides) plus the
dispatch theorem: the if/elif chain with catch-all-as-else and
dropped post-catch-all selects the same branch as the source case for
every subject. Fourteen fidelity pins mirror 13 of the transform's 16
unit tests (the dropped-tail shape is model-internal); the Prefix-lowered-
to-Suffix mutant goes red (27v/2e). Quote classification is parsing
(classified input, Refused = whole-case refusal); nocasematch is a
parameter; the impure-subject bind is identical-value substitution;
traversal is per-site. Firing: 38/563 on `--target rs` (0/563 on `--target
pl` by the `perl`-vs-`pl` gate naming — measured).

**15. `else_if_flatten` (`elseif_flatten.rs`, 22).** Collapsing
`else { if (no elsifs of its own) }` into the parent's `elsifs` —
repeatedly, so any depth lands in one vector — preserves the selected
body under every valuation. Conditions are opaque predicate ids (the
rule is structural; the source flattens through `BinOp(And)`
conditions). The chain loop is fuel-bounded (fuel = If count, strictly
dropping per firing step) with first-hit scan lemmas. Four fidelity
pins mirror the 4 unit tests; the dropped-else-body mutant goes red
(18v/4e). Status threading is out of scope (Tier-3).

**16. `seq_range_for` (`seq_range.rs`, 11).** Rewriting
`for v in $(seq …)` to bare `Range{start, end}` preserves the
iterated integer list (1-arg from 1, 2-arg as-is, descending = empty on
both sides). Eight fidelity pins mirror the 8 unit tests (two lift
shapes, descending-is-empty, step/float/leading-zero refusals,
body-write/setVar-write refusals, huge-span refusal); the accept-step-
forms mutant goes red (9v/2e). Literal parsing and the shape match are
inputs; the body-write scan is a parameter; backend Range consumption
is renderer contract.

**17. `ternary_desugar` (`ternary_desugar.rs`, 9).** Rewriting the C
frontend's `ternary(cond, a, b)` to `Ternary{cond, then, else}` with the
normalized `test`/`arith` condition — plus the standalone
`testArith(s)`-to-`arith(s)` normalization — preserves the selected
branch (the engines are shared-oracle calls, the case_lowering glob-arm
shape). Six fidelity pins map to the restored ternary_desugar.rs unit tests
(mapping table and branch). The
test-string-routed-to-arith mutant goes red (8v/1e). The `is_test_string`
split is parsing; the estree-path exemption is placement; traversal is
per-site. Ingress-only (fires on C-frontend input, 0/563 in-registry by
construction).

**18. `echo_return` (`echo_return.rs`, 65).** Whole-pass echo-return law:
for every accepted statement sequence/list and every source path from `Need`,
`echo_return_sound` proves the path emits one value `t[0]`, the rewritten
sequence (`rw_seq`: each echo becomes `Val(v)`, bare `return` dropped) has the
same path ending `Dead`, and the statement-position wrapper prints `t[0]` plus
newline with status 0 (`stmt_bytes`, `stmt_status`). The chain is
`outcome_sound` -> `walk_out_sound` -> `arms_outcomes_sound`, refined by
`outcome_phi` and `rw_outcome`. Nested if-arms are handled by `ok_arms` /
`arms_out`; loops are silent no-ops matching the classifier's loop rule;
termination follows explicit structural size measures (`size_seq`, `size_arms`,
`size`). The refinement images `echo_image` (Need→Done) and `val_image`
(Need→Dead) are closed over the outcome pairs (`phi_pairs` lemmas). Fourteen
fidelity pins: the 12 old pins plus whole-pass pins
`pin_whole_pass_statement_position` and `pin_nested_if_whole_pass` (mapped to
`simple_value_function_lifts` and `if_arms_lift`); 5 pins are UNMIRRORED by
design (bare/status returns). Pass 1 (SCC fixpoint) and pass 4 (case-pattern
capture hoisting) remain parameters; status threading, `$?` reads and
call-site capture/pipeline forms stay at the path-level model or out of
scope. The recorded mutant (`drop_negation`, 57v/6e, failing law
`pin_single_echo_lifts`) goes red at the gate rlimit.

**19. `uae_terminators` (`uae_terminators.rs`, 33).** The other four
post-exit terminator arms of `unreachable_after_exit`: `trunc_sound` /
`step_trunc` prove that truncating at a direct source verdict preserves
both trace and control signal (with `Return` gated by `in_fn`), and
`loop_without_escape_never_falls_through` proves a break-free constant-true
`While`/`ForInit` never falls through, alongside the Break/Continue/Exit
list laws. Twelve pins are MAPPED to generated tests in
`src/transforms/uae_terminators_pin_tests.rs` and executed; five source-side
mutation rows in `harness/pin-mutations.tsv` redden them. Source fidelity
(2026-12-16): `BreakCall` is not a direct terminator in `stmt_terminates`
(`_ => false`), only `loop_escapes` sees it; the model matches that split.
At the 33-obligation baseline the counted mutants are 32v/1e (`if`-nested
truncation), 31v/2e (top-level `Return`), 32v/1e (`case`-nested `Exit`);
the other four mutants are simplification-rejected at their named pins.
Sync manifest `uae_terminators_sync.txt` is generated byte-identically by
`harness/verus-sync-coverage.sh uae_terminators` (proof sha
`58e376a31ad2`, source shas `49eba27daf49` / `d7eb47180cc6`).

## (b) How rigorous this is, and how closely it matches the real code

**1. Every artifact is a hand-duplicated model, not a proof of the code.**
Verus cannot take a crate dependency on the 17k-line `sh2perl` crate, so
each file re-states the transform's logic (shrunk to a core calculus: three
statement shapes, interned names, structural purity) with the theorem on
top. Nothing in the toolchain ties the model to `src/` — the five files
and the five implementations can drift apart silently, which is exactly the
failure mode the exercise exists to catch.

**2. What ties exist are empirical or pending, not mechanical.**
Per file: *fidelity pins* — properties checked against the running code
before modelling (the `Declare`-keeps-itself census behavior, elim keep/drop
examples, six purge scenarios); see the `*_pins` lemmas. *Pending:*
`harness/verus-sync.sh` regenerated a SYNCED region from `i32_provable.rs` and
failed loudly when the source outgrew its extractor patterns. The contract was
a TRANSCRIPT, not paste-ready Verus: two mechanical rewrites (match-on-&str ->
if-chains, `(pred).then_some(e)` -> explicit if), everything else verbatim —
`?`, the `cap` closure and `checked_*` stayed as the source writes them. It
never compiled, so it could not be a `MODELS` entry.

**Converted 2026-12-09.** `proofs/verus/i32_bounds_sync.rs` is now a real
proved model (`bound_range` / `bound_sound`, 17 verified) and is registered the
same way as every other model: a coverage manifest
(`i32_bounds_sync_sync.txt`), a pin map onto the source's four regression
tests, guards on the two bound consts and the three entry points, and a
`MODELS` entry. The old 2-field `verus-sync.sh` gate entry is gone;
the script stays as the historical extractor and REFUSES to overwrite the model
(it checks for the GENERATED header). "The model matches the code" is now
mechanical through the guards and executed pins, not through the transcript.

**3. The obligations are not vacuous — every transform model has a checked mutant (38 mutants over 36 models), plus the C-generator mutants.**
Interval with a wrong product corner: 4 verified, 1 error. `Assign` writing
a constant: 7 verified, 1 error. Inverted keep rule: 23 verified, 2 errors.
Dropped purity gate: 43 verified, 2 errors. Restored `Arith(_) => true`
purity lie: 51 verified, 2 errors. Restored index-blind `stmt_reads`:
51 verified, 2 errors. Dropped `"@"`-offset guard: 9 verified, 1 error.
Dropped command prepend: 31 verified, 3 errors. Wrong collapse status:
33 verified, 1 error. Dropped def-before-read gate: 25 verified, 2 errors.
Output-as-Pure verdict: 39 verified, 2 errors. Dropped `Not` on Eq:
24 verified, 1 error. Multi-part interpolate first-lit fold: 9 verified, 2 errors.
Dropped 0+X canonicalization: 10 verified, 1 error. `-le` folds false:
4 verified, 3 errors. `And` needs one status-0 arm: 13 verified, 2 errors.
Dropped brace prefix: 11 verified, 1 error. Flipped case direction:
14 verified, 1 error. Wrong Lt complement (Lt->Le): 11 verified, 2 errors. Inverted Eq fold:
12 verified, 2 errors. Inverted taken-branch selection (prune `if true` to else):
19 verified, 3 errors. Dropped plain-ident gate (fold any name):
9 verified, 1 error. Prefix lowered to suffix: 27 verified, 2 errors.
Dropped else-body in the splice: 18 verified, 4 errors. Accepted step form:
9 verified, 2 errors. Test-string routed to arith: 8 verified, 1 error.
Dropped multi-scope arm (Local for a two-scope name): 11 verified, 2 errors.
Dropped `*` from the f32 form table (exact product): 7 verified, 1 error. Flipped width order
(narrow (0,100) as I8): 19 verified, 1 error. Dropped capture denial
(bounded capture receiver as Fixed): 13 verified, 1 error.
Unsigned-reduction-on-negative (shipped -3 shape as equal):
14 verified, 1 error. Dropped >10-digit refusal (accept long text):
68 verified, 1 error. Allow-Refuse-to-fold (compile-time abort):
14 verified, 1 error. Flipped-clamp (e<b allowed): 39 verified, 1 error.
Bare-quote splice (injection hole): 13 verified, 3 errors.
Folded ps-tmp cleanup (cleanup loses its carrier): 7 verified, 1 error.
Command-style part folds (unrendered substitution merged): 23 verified, 1 error.
Step spliced before Break (wrong control effect): 11 verified, 2 errors.
Accepting a +2 step (one-gate dropped): 9 verified, 3 errors.
Folding without the clean-span gate (store-break dropped): 33 verified, 4 errors.
Inlining a multi-use temp (single-use gate dropped): 17 verified, 1 error.
Admitting an uninit chain write (dominating-defs gate dropped): 10 verified, 2 errors.
Treating a redirect as pure (redirect arm dropped): 19 verified, 2 errors.
Counter-dependent derived hoisted (invariant_reads dropped): 20 verified, 1 error.
Spurious flag on the skip shape (forward-skip over-instruments): 19 verified, 1 error.
IFS dropped from the [*] marks ([@]-rule applied to [*]): 16 verified, 1 error.
C-generator mutants are
recorded per-model in `C_UB_PROOF.md` §13–§21 (unguarded commit ships
wrap, intended-UB pair is UB, four one-token decimal mutants, flipped
width order), all restored and re-checked green under the pinned
binary. Every mutant was restored and
re-checked green — and the pre-existing reproductions were
re-run independently on 2026-10-24 with the pinned binary, matching the
documented numbers exactly (4v/1e, 7v/1e, 23v/2e, 43v/2e, 51v/2e, 51v/2e, 9v/1e, 31v/3e, 33v/1e against clean
baselines of 5/8/25/45/53/53/10/35/35); the P3/P4/P5 mutants were checked
the same day against clean baselines of 27/41/25, plus the six P6 mutants
against clean baselines of 11/11/7/15/12/15 and the P7 mutant against a
clean baseline of 13 and the P8 mutant against a clean baseline of 14,
plus the P9 trio mutant against a clean baseline of 22 (checked 2026-10-26),
plus the P10/P11 mutants against clean baselines of 10/29/22/11/9 (all checked
2026-10-26: slice non-ident gate 9v/1e, case Prefix-to-Suffix 27v/2e, elseif
dropped-else 18v/4e, seq-range step-accept 9v/2e, ternary engine-swap 8v/1e),
plus sabotage-tested coverage
syncs for all ten synced models (guard renamed / pin renamed / unknown
model all FATAL loudly; executed-test sabotage names the broken fragment
via `exec <pin>: FAIL`).
Executed-test totals in the committed baselines: copy_propagation 6/6
PASS, test_lowering 9/9 PASS, string_folds 7/7 PASS, capture_folds 12/12
PASS, list_folds 6/6 PASS, textop_folds 6/6 PASS, slice_identity 8/8
PASS, case_lowering 13/13 PASS, elseif_flatten 4/4 PASS, seq_range 8/8
PASS; function_purity maps 6 of 7 pins (the silent-run pin stays
UNMIRRORED); restored tests map arith_folds 5 of 7, test_folds 2 of 4
(their runtime pins stay UNMIRRORED), elim_trio 8 of 8, and
ternary_desugar 6 of 6.
The retired file (`i32_bounds_exec.rs`) has no
recorded mutant; its anti-vacuity argument is structural instead — the postcondition
constrains the executable function's actual return triple over all ten
`ArithAst` constructors, a shape 30 failed probes showed is easy to get
vacuously wrong and hard to get right. There are no `admit()`s and no
`assume(...)`s in the three new files (the single trust axiom remains
`assume_specification[i128::checked_neg]` in the retired exec-form file — a stdlib
spec, standard vstd practice).

**4. The theorems are Tier-1 shaped, and the Tier-1 boundary is load-bearing.**
Each proof states verdict-soundness or trace/store-equality over IR-shaped
data with an explicit environment contract (`closed_for`, `env_sound`-style
premises) — no shell semantics anywhere, consistent with
`docs/transform-verification.md`'s Tier 1. None of them is Tier 3
(`⟦f(p)⟧ = ⟦p⟧` over real shell meaning); per that doc, Tier 3 is out of
reach until a statement semantics exists in-tree (Smoosh offers a reference
semantics and differential oracle, not a foundation — its 96
`target_rep`s are OCaml-only, so neither the Coq nor the Isabelle backend
emits anything). The 2026-10-24 pin audit scores the living tie per model
— pins are the empirical half of fidelity, real tests are what keeps them
honest after the modelling session ends:

| model | pins | mirrored in real tests? | cargo result |
|---|---|---|---|
| `optimize_stmts` | 4 scenarios (`declare_pins`) | **no** — one-time empirical check only | — |
| `dead_fn_elim` | 3 (`elim_pins`) | **yes, exactly** (`removes_uncalled_fn_keeps_called_and_indirect`) + ForInit extra | 3 green |
| `dead_store_elim` | 6 pins | **yes, all** — restored tests map the keep-side boundaries plus lone-drop, impure-RHS, multi-write and dyn-freeze | 6/6 PASS in committed sync baseline |
| `redundant_store_elim` | 7 pins | **yes, all** — 3 bug scenarios in-module (side-effecting arith, index read, Str-embedded `$x` + scanner units); cascade + observer + index-read in `pin_mirrors.rs` | 3 + 3 green |
| `array_len_fold` | 8 pins | **yes, all, in-module** — 4-arg, 3-arg, plain-name, numeric-offset, non-empty-length, non-ident-base, bad-arity, folded-counts (15 in-module tests incl. traversal) | 8 green |
| `const_status_cond` | 11 pins | **yes, all shapes, in-module** — all 7 rows + words/elsifs/non-const refusals (11 in-module tests); fuel-2 behavior pin is model-internal (the theorem at f=2) | 10 green |
| i32 ×2 | n/a | **RETIRED** — target absent; gate-verified as a retired record, never counted (P0(iv)) | n/a |
| `elim_trio` | 8 pins (cce×4 / uae×2 / mia×2) | **yes, all** — restored tests map all eight pins across const_condition_elim, unreachable_after_exit and merge_init_assignments | 8/8 PASS in committed sync baseline |
| `slice_identity` | 8 pins (3 folds / 4 refusals / runtime) | **yes, all** — each pin mirrors a named `slice_identity.rs` test (zero_offset…, empty_offset…, length_absent…, real_offset/length, array_and_positional, transform_reports_false) | 8/8 PASS in committed sync baseline |
| `case_lowering` | 14 pins (dispatch + bind + refusal shapes) | **yes, all-but-one** — 13 pins mirror named `case_lowering.rs` tests; post-catch-all-dropped is model-internal | 13/13 mapped PASS in committed sync baseline |
| `elseif_flatten` | 4 pins (flatten / chain / refusal / live value) | **yes, all** — each pin mirrors a named `else_if_flatten.rs` test | 4/4 PASS in committed sync baseline |
| `seq_range` | 8 pins (lift shapes + 5 refusals) | **yes, all** — each pin mirrors a named `seq_range_for.rs` test | 8/8 PASS in committed sync baseline |
| `ternary_desugar` | 6 pins (mapping table + branch) | **yes, all** — restored tests in `ternary_desugar.rs` map all six pins | 6/6 PASS in committed sync baseline |
| `copy_propagation` | 6 pins (fold/keep/drop/opaque/multi) | **yes, all, in-module-adjacent** — each pin mirrors a named `copy_propagation.rs` test (folds_read_after_def, refuses_read_before_def, refuses_multi_def, folds_copy_rhs, refuses_background_read, folds_both_reads_in_one_stmt) | named tests green (in-module suite) |
| `function_purity` | 7 pins (body verdicts, call/arg rules, silent run) | **partial** — 6 restored `function_purity.rs` tests map the body/call pins; the silent-run pin stays UNMIRRORED by design | 6/7 mapped PASS in committed sync baseline |
| `test_lowering` | 8 pins (leaf shapes + negation + numeric) | **yes, all, in-module-adjacent** — each pin mirrors a named `test_lowering.rs` test (nonempty/string-eq/numeric-glob-affix families) | named tests green (in-module suite) |
| `string_folds` | 7 pins (single-lit/single-expr/multi/gates) | **yes, all** — each pin mirrors a named `interp_fold.rs` / `default_empty_fold.rs` test (single_literal…, single_expr…, multi_part…, empty_default…, array_homed…, nounset_gate…) | 7/7 PASS in committed sync baseline |
| `arith_folds` | 7 pins (three rules + refusals + bc) | **partial** — 5 restored `arith_normalize.rs` tests map the rules and refusals; runtime-invisible and bc-strip pins stay UNMIRRORED by design | 5/7 mapped PASS in committed sync baseline |
| `test_folds` | 4 pins (true/false ops + runtime) | **partial** — 2 restored `test_simplification.rs` tests map the true/false folds; two runtime pins stay UNMIRRORED by design | 2/4 mapped PASS in committed sync baseline |
| `capture_folds` | 12 pins (strip/join/empty/chains + printf) | **yes, all** — each pin mirrors a named `const_capture_fold.rs` test (frontend_constant…, multi_word…, folds_true…, or_chain…, chain_status…, other_command…, plus restored printf tests) | 12/12 PASS in committed sync baseline |
| `list_folds` | 6 pins (expand/splice/strip) | **yes, all** — each pin mirrors a named `brace_fold.rs` / `affix_strip_fold.rs` test | 6/6 PASS in committed sync baseline |
| `textop_folds` | 6 pins (strlen/case/substr/basename) | **yes, all** — restored `text_ops.rs` tests map substr and basename alongside the existing strlen/case tests | 6/6 PASS in committed sync baseline |
| `not_folds` | 8 pins (double/single/consistency/flips/runtime) | **yes, all-but-one** — 7 pins mirror named `not_identity.rs` tests (folds_double_not, single_not_is_untouched, unbalanced_inner_not_is_refused, flips_negated_comparison, flips_ordering_comparisons); outer-inconsistency is model-internal | 7/7 mapped PASS in committed sync baseline |
| `const_cmp_folds` | 9 pins (equal/ne/int/glob/style/mixed/dynamic/wrapped/globmatch) | **yes, all** — each pin mirrors a named `const_str_cmp_fold.rs` test (folds_equal_literals, folds_int_literals, refuses_glob_rhs, refuses_dynamic_and_mixed_operands, refuses_command_style, folds_globmatch_with_literal_pattern, folds_wrapped_exact_cond) | 9/9 mapped PASS in committed sync baseline |

**The first model with no transcript to drift: `fold_arith_ast_pure.rs`.**
Every model above is a hand transcription, and its sync entry can only detect
drift after the fact. This one removes the class: `harness/verus-sync-foldarith.sh`
emits the shipped `enum ArithAst` and `fn fold_arith_ast` from `sh2perl/src/ir.rs`
(the complete mechanical rewrite list is in the file header: value parameter,
`Str`/`Ty` for the opaque payloads, `int` for `i64`, `*box` reads, no `.clone()`,
early `return` → arm tail) and writes `proofs/verus/fold_arith_ast_pure.rs`, which
is BOTH the verified model (MODELS) and the compared baseline (SYNCS). The hand
half lives in `fold_arith_ast_pure.in` and contains no copy of the driver — only
the op-table model and the theorems — so editing the recursion regenerates the
proved text on the next gate run, and an untranscribable source shape is a FATAL
in the extractor rather than a silent mistranslation. Its three pins
(`pin_three_plus_four`, `pin_div_zero_refuses`,
`pin_nested_literal_folds_and_shape_survives`) are shape checks on the
regenerated text; they need no pin_map because the generation diff is the
stronger tie. The models that remain transcriptions keep their existing sync
entries unchanged — the gate says which is which by which driver runs.

**Why `fold_arith_ast` is generated rather than dual-compiled (measured
2026-11-21).** The stronger form of the tie — a `verus!`-annotated module that
the ordinary `cargo build` also compiles and `optimize_stmts` calls — is not
available to this crate. `sh2perl/Cargo.toml` has no Verus dependency;
`vstd`/`builtin_macros` are not on crates.io and exist only as the release's
rustc-version-locked proc-macro dylibs under `/home/john/verus-0.2026.10.18.7d82994`;
and plain `rustc` rejects even a two-line `verus!`/`spec fn` file with
`error[E0433]: cannot find module or crate vstd`. Realising literal single
source therefore means adding the Verus toolchain (macros and verifier rustc)
to the normal build, or building this crate with `cargo verus` — a build-
architecture change, not a proof edit. Until that is chosen, the shipped
`fn fold_arith_ast` in `src/ir.rs` is the single definition, the proved text
is emitted from it by `harness/verus-sync-foldarith.sh` and byte-checked each
gate run, and the hand half (payload types and the `fold_bin_op`/`fold_un_op`
op-table model) stays a model: those i64 `wrapping_*` tables and
`pow_wrapping`'s `while` loop are not transcribable to spec text, so
`optimize_pass05.rs` proves them as hand models, not over the running code.

**2026-12-09 — three dormant models registered through coverage.**
`array_len_fold`, `const_status_cond` and `type_query` had a `MODELS`
count but no sync manifest, so only the obligation count tied them to the
live source. Each now has a `SYNCS` entry, a regenerated
`<model>_sync.txt`, source guards and every pin mapped to the pass's own
unit tests: `array_len_fold` 8/8 executed, `const_status_cond` 10/10,
`type_query` 8 executed + 2 UNMIRRORED by design (dynamic and empty
operands have no isolating test). Regeneration is byte-identical apart
from the `# source sha:` line the gate strips.

**2026-12-09, tranche 2 — six more dormant models registered.** The same
recipe, ranked by "pins that each have a named unit test": `fbdev_gpu_elim`
(21 verified, 7/7 pins executed), `capture_node_fold` (20, 6/6),
`typeset_attrs` (29, 6/6), `cat_heredoc` (13, 5/5),
`stray_reserved_word` (14, 4/4) and `fs_lift` (26, 4/4). Every one has a
`SYNCS` entry, a regenerated `<model>_sync.txt`, source guards on the
symbols the model claims, and a pin map whose targets are the pass's own
named tests. No pin is unmirrored in this tranche, so nothing is claimed
without a test. Regeneration is byte-identical apart from the
`# source sha:` line the gate strips.

**2026-12-09, tranche 3 — five more models, with unmirrored pins recorded.**
Where a unit suite does not cover a pin, the pin is marked UNMIRRORED in the
manifest with its reason — never mapped to an unrelated test.
`frontend_int_lift` (33 verified, 5 of 7 pins executed; the scope law and the
whole-list law have no isolating test), `dead_store_elim` (45 verified; the
restored tests now map all 6 pins, including the drop, impure-RHS,
multi-write and dynamic-freeze cases), `redundant_store_elim` (53, 5 of 7 —
the pure-arith drop and the array-index read have no isolating test),
`direct_calls` (19, 2 of 7 — only the fold and the redefinition refusal are
tested) and `text_filter_lift` (30, 2 of 3 — `echo -n` is untested). Same
registration as the earlier tranches: `SYNCS` entry, installed manifest,
source guards on the symbols the model claims, and byte-identical
regeneration apart from the `# source sha:` line.

**2026-12-09, tranche 4 — two more models, ranked by pins with a named test.**
`frontend_capture_fold` (18 verified, 4 of 5 pins executed; the nested-position
pin has no isolating test) and `fs_cmd_lift` (31 verified; all 9 pins are
mapped after the restored tests for the plain-word hazard law, separator,
walk reach and idempotence) are
now registered: `SYNCS` entry, installed manifest, source guards on
`fold_expr`/`fold_stmts` and `plain_word`/`offered`/`lift_stmt`/`walk_stmts`,
and a pin map that points only at tests in the pass's own module. Both
regenerate byte-identically apart from the `# source sha:` line. The remaining
candidate models with pins are left dormant on purpose: `cat_read` and `grep_o`
have no unit suite at all, so a manifest for them would execute zero pins and
read as green-by-absence, and `test_lowering_stmt` records its own pins as
unmirrored. Dormant count: 30 of 149 model files (119 manifests).

**2026-12-09, tranche 5 — the honestly-mappable set is exhausted.** The
remaining 30 dormant model files were checked one by one against the ranking
rule (a pin only counts when a named test in the pass's own module isolates
it). No further model qualifies, so nothing is registered and the counts stay
at 119 manifests and 30 dormant files. The skip list, with the reason for each
candidate:

- **Pin-bearing models with no isolating unit test (skipped: a manifest would
execute zero rows, i.e. green-by-absence):** `cat_read` (5 pins; the module has
no `#[test]`), `grep_o` (8 pins; no `#[test]`), `inline_pure_fns` (3 pins; no
`#[test]`). (`merge_init_assignments` now has restored unit tests and its two
`elim_trio` pins are mapped.)
- **Pin-bearing model whose source is gone:** `terminator_binop` (8 pins;
`src/transforms/terminator_binop.rs` does not exist — the transform is parked,
so no pin can execute).
- **Pin-bearing model that declares its own pins unmirrored:**
`test_lowering_stmt` (4 pins; its pin block says all four are UNMIRRORED in the
source's own suite, so registering it would invent evidence).
- **Pin-bearing model whose source is not a crate module and has no tests:**
`builtin_lift` (5 pins; `src/transforms/builtin-lift.rs` is referenced nowhere
in `src/transforms.rs`, so its tests would never compile, and it has none).
- **Retired records, never counted (skipped):** `arr_load_fwd` (11 pins; source
deleted 2026-11-09, verified only as a RETIRED entry), `interval` and
`i32_bounds_exec` (retired, counted outside every total).
- **Models with zero `pin_` obligations (skipped: the pin map has nothing to
key on; adding pins would be new proof authoring, not registration):**
`background_decide`, `bigint_range`, `dead_fn_elim`, `definedor_hoist`,
`div_mod_pow2`, `fbdev_gpu`, `fbdev_gpu_batch`, `fbdev_gpu_calls`,
`for_recovery`, `fuse_fill_consume`, `grep_pcre`, `i32_emit`,
`loop_return_lift`, `scoped_hoist`, `shir_pipeline_native`, `split_inplace`,
`string_accumulator`, `sync_ok_loops`, `text_ops_planner`, `word_boundary`.

No model is registered without at least one executed pin row. The gate and the
audit stay green on this state.

**2026-12-18, tranche 6 — mutation rows for uncovered shir_native pins.** The
anti-vacuity ledger had 709 MAPPED pins with no mutation row. This tranche
adds 5 rows, each chosen because the named test really isolates the guard it
names, and each swept red with `pin-mutation-sweep.sh`:

| row | guard broken | test that went red |
|---|---|---|
| `echo.n_fold_refuses_dyn` | `native_echo_stmt` reads its words as literals (`literal_text`) | `pin_n_clears_the_newline` |
| `echo.fold_single_word_only` | `native_echo_stmt` keeps only non-empty words (`retain`) | `pin_n_clears_the_newline` |
| `files.append_gate` | `record_file_write` accepts an append (`r.mode != "w"`) | `pin_append_is_not_recorded` |
| `run_spec.dup_stdout_refused` | `run_spec` accepts a descriptor dup (`&2` as a file) | `stderr_and_dup_redirects_are_refused` |
| `loop_int_lift.text_read_guard` | the text-read veto (`!stmts_read_as_text`) | `refuses_when_the_body_uses_the_var_as_text` |

Three things the tranche found, recorded so they are not re-litigated:

- **Two pins were vacuous against the guards first guessed for them.**
  `pin_printf_arg_count_exact` does not isolate the `used != values.len()`
  refusal (`native_printf_stmt` accepts more args than conversions and only
  refuses the short direction), and `pin_refused_record_is_a_noop` passes
  because it feeds an APPEND — which `record_file_write` refuses on its own
  line, so a `%` guard in `native_echo_write_file_stmt` would not change it.
  Both stay uncovered; they are named here rather than given a row that would
  go green.
- **Two stale rows were removed** (`shir_native_perl_emit.prefix_unknown_escape`,
  `files_inv.printf_format`): the guard text and the test name they name no
  longer exist in the tree.
- **The ratchet was already failing before this tranche**: it recorded
  `covered 129` while the ledger measured 78, and had no row for tranche 5.
  This tranche brings the ledger to 81. The ratchet rows are left for the next
  tranche, because a tranche must lower the cap by a full step and grow
  `covered`, and the stale 129 must be corrected first.

No model is registered without at least one executed pin row. The gate and the
audit stay green on this state.

**5. Compared with the Isabelle line, Verus is stronger per-lemma and weaker
as a gate.** Isabelle's mirrors are also hand-duplicates ("mirrored
VERBATIM"), but they are built by `harness/transform-proofs.sh` — 6
sessions green, sabotage-tested — while Verus, until 2026-10-24, had no
gate and no binary on the box (now: `harness/verus-gate.sh`, green on every
model in the tree as of 2026-11-09, and `/opt/verus-0.2026.10.18.7d82994`; still no
manifest `proof:` lines). The three branch-pending FAILs are landed in-tree
2026-10-26 (`redundant_store_elim`, `array_len_fold`, `const_status_cond`
re-verified at 53/10/35 on the landed files — no re-proof).
Conversely the retired Verus file `i32_bounds_exec.rs` carries
an executable function with a postcondition, and `interval.rs`
discharges nonlinear arithmetic the Isabelle automation needed hand-holding
for. The honest summary: 470 checked obligations over 23 active models whose
fidelity ranges from pinned-and-mirrored (`dead_fn_elim`,
`redundant_store_elim`, `array_len_fold`, `const_status_cond`,
`copy_propagation`, `test_lowering`, `string_folds`, `capture_folds`,
`list_folds`, `not_folds`, `const_cmp_folds`, `slice_identity`,
`case_lowering`, `elseif_flatten`, `seq_range`, plus `dead_store_elim`,
`fs_cmd_lift`, `textop_folds`, `elim_trio`, `ternary_desugar`, `analysis`)
through partially-pinned (`optimize_stmts`, `function_purity`, `arith_folds`,
`test_folds` — with `arith_folds` and `test_folds` keeping their runtime pins
UNMIRRORED by design) — see the audit table in point 4. The two `i32` models (12 obligations)
are retired, out of the gate and the totals.

**6. What "verified" does not mean.** It does not mean the target has no UB
(`C_UB_PROOF.md` is a separate, still-open obligation, P4 blocked on the
absent C-Parser/AutoCorres toolchain). It does not mean the renderer honors
the verdict (`i32_provable` has no consumer — zero references outside its
own file, verified 2026-10-24). It does not mean the pass
fires — see the `for-recovery` lesson in §(d). It does not mean the
model's target exists: the i32 models verify green over a function absent
from every recorded commit (see the §(a) correction). And re-running does
not check the statement — Verus proves the lemma as written; whether the
lemma means what the README claims is human-audit territory, which is why
the pin-to-test mapping in P0(iii) matters more than another green run.

## (c) Which transforms have not been proven correct

Tier 3 (semantic preservation over real shell meaning): **nothing**, by
design — see §(b).4. What follows is the Tier-1 inventory: every transform
and analysis with a verdict-shaped obligation, marked V (Verus model),
I (Isabelle session), T2 (property laws + differential only). The laws in
`tests/transform_laws.rs` (determinism, idempotence, forbidden-shape,
render-invariance) cover every registered transform structurally — that is
the baseline everything below also has.

**Measured coverage — AUDITED, not asserted (2026-11-20).** The numbers below
are the output of `harness/verus-audit.pl`, which cross-references the actual
file lists against this table: every `src/transforms/*.rs` and
`src/shir_passes/*.rs` file must be classified (modelled, Isabelle,
non-transform, non-law, gap), every row that names a `transforms/…rs` /
`shir_passes/…rs` path must name a file that exists, and a file the table
names must not also be classified away. It exits non-zero otherwise.

```
$ perl harness/verus-audit.pl
verus-audit: 140 files (93 transforms + 47 shIR, mod.rs excluded)
  modelled        99
  isabelle         0  ()
  non-transform   40  (affix_pin_tests bc_float_pin_tests cnn_pin_tests copy_propagation_pin_tests cp_pin_tests cv_pin_tests grep_pin_tests loop_int_lift_pin_tests native_pin_tests planner process_subst_pin_tests shir_native_oracle shir_native_pin_extra sub text_capture_pin_tests uae_terminators_pin_tests arith_text bad_substitution char_lit child_env context dead_predecl decl_defaults filc_handles filc_ints filc_specials filc_stubs fs_predicate glob_match interval loop_range metric param_default py_globals status_reads_liveness_pin_tests status_reads_pin_tests status_register status_site transform trap_exit)
  non-law          1  (frontend_types)
  gap              0  ()
  [transforms] modelled 77, gap 0, isabelle 0, non-transform 16, non-law 0
  [shir] modelled 22, gap 0, isabelle 0, non-transform 24, non-law 1
  classified (non-modelled), reasons audited above:
  classified, reasons audited above (non-modelled classes and renderer-local models):
    … one line per file, each with the source fact the class rests on …
  unexplained      0
  unclassified     0
  stale rows       0
  contradictions   0
OK: every file classified, every named file exists
```
So: **77 of the 93 transforms** and **22 of the 47 shIR passes** have a model
(99 of 140 files); the gap set is **empty**, with the 40 non-transform files
and the one non-law counted explicitly, and **no Isabelle theory counted as
coverage any more** (`isabelle 0`): `bigint_range`, the last one, is a gated
Verus model since P21.

Ledger: 746 MAPPED pin(s), 81 covered by a mutation row, 665 without one (cap 733).

**No transform is left without a Verus model (P20).** `for_recovery` was the
last one, carried by an Isabelle theory the audit could only name. It now has
`proofs/verus/for_recovery.rs` (22 obligations, gated at an exact count and
registered in the audit's coverage map), so `modelled` is derived from the
row rather than asserted beside it. The Isabelle development remains as
corroboration for the ascending half; it could not be rebuilt here.

`arith_identity`, `div_mod_pow2` and `for_recovery` are no longer in this
list: each carries a Verus model, gated at an exact obligation count and
registered in the audit's coverage map, so the audit derives `modelled` from
the row rather than from this paragraph.

Three are not transforms, and the audit verifies the source fact that makes
that true — not just a label: `planner` (manifest loader + candidate solver,
no `transform()` entry point and absent from `transforms::all()`), `sub`
(placeholder stub whose `transform()` is literally `return false`, and
absent from `transforms::all()`), and `shir_native_stmt` (a 61 KB
Perl-renderer-local statement canonicaliser: absent from `transforms::all()`,
and its only non-example call sites are the two inside `shir_to_perl` in
`src/ir.rs`). Their per-shape folds are the Perl renderer's A1 contract,
measured by the Perl corpus gate; they never enter the transform pipeline,
have no name and no manifest, and no backend can select or receive them.

Every one of those facts is re-measured on each audit run: if a
"non-transform" is registered in `transforms::all()`, if the `sub` stub grows
a body, if `shir_native_stmt` gains a caller outside `shir_to_perl`, or if a
named theory file is missing or declares another theory, the audit prints
`unexplained` and exits non-zero. Both failure directions were exercised as
negative controls (a temporary registry entry, and a temporarily removed
theory), then reverted; the audit returned to `unexplained 0`.

**The remaining gaps, each with the code fact that blocks a law** (the audit
prints the names; this is what each one needs):

- `string_accumulator` — `analyze()` marks `v="$v$seg"` accumulators for
  chunk-array lowering; needs loop iterations.
- `split_inplace` (shIR) — `push_dollar_refs`/`word_write` compute the
  read/write set licensing in-place tokenization; needs the C renderer's
  buffer-reuse contract.

**Easiest-first order for the remainder** (each step names the model that
would carry it):

1. ~~`definedor_hoist`~~ — DONE 2026-11-20 (`definedor_hoist.rs`, 9).
2. ~~`inline_pure_fns`~~ — DONE 2026-11-20 (`inline_pure_fns.rs`, 15), with
   the unguarded capture hazard recorded as an obligation.
3. ~~`builtin-lift`~~ — DONE 2026-11-20 (`builtin_lift.rs`, 12): soundness +
   completeness; the runtime equivalence stays a stated assumption.
4. ~~`cat_heredoc`~~ — DONE 2026-11-20 (`cat_heredoc.rs`, 13).
5. ~~`typeset_attrs`~~ — DONE 2026-11-20 (`typeset_attrs.rs`, 29): the
   rewrite law is discharged with `arith`/`lc`/`uc` as stated runtime
   contracts, not assumed inside the law; the octal refusal is load-bearing.
   ~~`capture_node_fold`~~ — DONE 2026-11-20 (`capture_node_fold.rs`, 20): the
   carrier law plus the word-position refusal (`$( )` splits on IFS, the node
   does not) and the `$?` guard; the backend-arm agreement is the stated
   contract.
6. `frontend_types` (70, shIR) — REFUSED as a non-law, with the sharp reason:
   `int_names` is `var_types.iter().filter(|t| matches!(t, Int)).collect()` —
   its only content is set membership in a field the A2 analysis filled, so a
   model restates `x ∈ S ⇔ x ∈ S`. `int_literal` is
   `text.trim().parse::<i64>()`, i.e. RUST's parser contract, and it
   deliberately DISAGREES with bash arithmetic (`"042"` → 42 here, 34 in
   bash), so it cannot be stated as a bash rewrite law at all. Proving either
   would prove the standard library or the A2 frontend (py-sh-go / c-sh-go),
   which lives outside this repo.
7. `planner` (710) — the shared manifest/reachability solver is dispatch:
   the honest statement for the remainder is a coverage/routing claim, not a
   transformation theorem. Its `wc -l` slice is proved (see
   `text_ops_planner.rs`).
8. ~~`sync_ok_loops` (724)~~ — DONE 2026-11-21 (`sync_ok_loops.rs`, 24): the
   verdicts only re-schedule the loop, so the law is the chunked run's emitted
   bytes (`batch == eager` for every k >= 1), with finiteness/budget/
   executability and the power-of-two checkpoint as separate obligations.
9. ~~`loop_return_lift` (607)~~ — DONE 2026-11-21 (`loop_return_lift.rs`, 22):
   the law is the emitted bytes with the census computed from the placement,
   and the capture point / stop rule / post arm are separate obligations.
   ~~`fuse_fill_consume` (2241)~~ — DONE 2026-11-21 (`fuse_fill_consume.rs`,
   37): the law is the emitted word sequence for every fill/consumer trace,
   with the census (every store executes, the store key and the read key are
   the counter, the two headers agree, the gap does not touch a free name of
   F, no other array use) computed from the trace and every conjunct a
   separate obligation.
   ~~`text_ops_planner` (218)~~ — DONE 2026-11-21 (`text_ops_planner.rs`, 11):
   `echo TEXT | wc -l` in both manifest compositions, exact for every word;
   four defects repaired (the missing echo terminator, the Perl list-context
   RegCount node, the empty-word split, the undeclared `_sh_vbuf`).
   ~~`grep_pcre` (1351)~~ — DONE 2026-11-21 (`grep_pcre.rs`, 47, P17): the
   argv rewrite + the token table + the refusal set are modelled; the
   PCRE↔ERE language equivalences are bounded out of model and measured by
   the anchor that runs real `grep -P`. `isolate_accumulate` fires 0/563.
10. ~~`fbdev_gpu_elim`~~ — DONE 2026-11-20 (`fbdev_gpu_elim.rs`, 21): the
    device-state law (`elim_preserves_visible`) with the naive "drop every
    repeated write" rule going red. ~~`fbdev_gpu_batch`~~ — DONE 2026-11-21
    (`fbdev_gpu_batch.rs`, 36, P13): the byte-stream fold law, 11/11 mutants
    red, 8/8 anchored shapes through `harness/fbdev-soft`. The other two are
    NOT dead code — a lift (`fbdev_gpu`) and a call emitter
    (`fbdev_gpu_calls`, C-target gated), each with a real `transform` and a
    test suite. ~~`fbdev_gpu`~~ — DONE 2026-11-21 (`fbdev_gpu.rs`, 17, P14):
    the lift's line law, 12/12 mutants red, 9/9 anchored shapes (including the
    empty payload and the two fallback verbs) through `harness/fbdev-soft`.
    ~~`fbdev_gpu_calls`~~ — DONE 2026-11-21 (`fbdev_gpu_calls.rs`, 20, P15):
    the call-emission law (same path, same line, the redirect's status),
    12/12 mutants red, 10/10 anchored shapes with the `call`/`swap` present
    EXECUTED against bash through `fb_present()`.
**Where this round stopped, and why.** `fbdev_gpu_elim` was the rung whose
gap was bookkeeping (a device-state law over one flat list) and it is green;
`fbdev_gpu_batch` followed it (P13) with the byte-stream fold law, and
`fbdev_gpu` (P14) proved the lift itself — path + `payload ++ "\n"` — anchored
on a harness software device once `/dev/fb0` was out of reach, and
`fbdev_gpu_calls` (P15) followed the lift to the call it emits — the shim grew
`fb_present()` so the present shape executes, not just compiles. The rest are
not: IFS semantics for the remaining text passes; and a
dispatch/coverage statement rather than a rewrite law for `planner`.
`shir_pipeline_native` (P16) proved the statement-shape rewrite — the stage
list survives and the C shell runner disappears — and `grep_pcre` (P17)
closed the last rewrite gap: its structural rewrite and refusal set are
proved, the PCRE↔ERE language equivalences are stated out of model and
measured by executing real `grep -P` against the emitted program. No
transform rung remains.

11. ~~`frontend_capture_fold`~~ — DONE 2026-11-20
    (`frontend_capture_fold.rs`, 18): `fold_preserves_value` plus the two
    bash facts (newline stripping, `echo -n`), completeness and idempotence;
    identity and newline-keeping mutants measured red.
    ~~`split_fold`~~ — DONE 2026-11-20 (`split_fold.rs`, 41):
    `fold_preserves_fields` plus the tokenizer obligation (a whitespace-free
    non-empty value is one word), with the two halves of the licence and the
    identity pass all measured red.
    ~~`frontend_int_lift`~~ — DONE 2026-11-20 (`frontend_int_lift.rs`, 33):
    the value law plus the scope law, with the canonical-spelling, exactness
    and runtime-leaf obligations all measured red.
    ~~`echo_fold`~~ — DONE 2026-11-20 (`echo_fold_output.rs`, 31): the
    print-law for the `Output` half (`out_bytes(fold(ws), env) ==
    out_bytes(Echo(ws), env)`), with the flag scan, the space join, the `-e`
    table and the runtime-word refusal each measured red; the redirect and
    `printf` halves are out of scope. Re-done the same day bash-faithfully
    for `\c`: the shared unescaper now reports the truncation
    (`echo_esc_cut`) and every newline-deciding consumer — the fold, the Perl
    and Rust literal paths, the emitted runtime printer — clears the newline,
    so no hypothesis is carved out; the four neighbouring `\c` shapes are
    pinned to bash's measured bytes and the keep-the-newline mutant is red.
    ~~`scoped_hoist`~~ — DONE 2026-11-20 (`scoped_hoist.rs`, 21): the
    storage-home law (`go(evs, hoist(evs), bindable(evs), …) ==
    go(evs, Global, bindable(evs), …)` for EVERY event sequence), with every
    census arm — another scope's read, an env read, a second write, a dynamic
    store, a read before the assignment, a self-referential RHS, a
    word-text-only condition read — pinned and measured red, and the identity
    pass caught by the separate completeness obligations. The model forced a
    repair: a word-text-only read no longer counts as a condition read,
    because no renderer's binding census sees one (the emitted Rust had no
    `let`: `E0425`, and the C shape double-declared the name).
    ~~`split_inplace`~~ — DONE 2026-11-20 (`split_inplace.rs`, 29): the
    buffer-reuse law over an event sequence, with every census arm (body read,
    body store, later read, later wild, export, function mention, a later
    store that outlives a word read, buffer ownership) pinned by a two-trace
    witness and measured red, identity and flag-everything red on the
    completeness obligations. The model forced two repairs: the C for-in arm
    had NO `Ext(Split)` case (the rewrite deleted the loop), and the census
    allowed a later store when the loop variable was read later (measured
    stale byte). NO shIR transform is unproved now; plus the 4
    non-transform files (`context`, `interval`, `metric`, `transform`) and
    the `frontend_types` non-law, which are not rungs at all.

| transform / analysis | class | status | note |
|---|---|---|---|
| `div_mod_pow2` | analysis (non-neg verdict) | **V** (32) | guard, divisor shape (`2^k`, `1<=k<=30`) and both shift/mask laws proved; only the absent consumer's emission is out of scope |
| `arith_identity` | value folds + error guards | **V** (19) | rule table preserves value AND divide-by-zero; `+0` gate proved load-bearing |
| `for_recovery` | loop recovery | **V** (22) | ascending shapes: trace + trip-count identity through the `fires` guard, escape/structural refusals pinned; **dormant on shell input** (parser wraps operands in `Arith`, so the guard never matches); descending loops, body `continue`, the `i64::MIN` bound corner and empty ranges are refused and pinned (see P20) |
| `i32_provable` | analysis (`abs_bound` + `arith_bounds`) | **I** (`abs_bound`/`is_i32`) + **V-retired** (`arith_bounds`, 2 files) | Verus pair retired P0(iv) — target never landed; Isabelle `abs_bound` stands |
| `dead_fn_elim` | elimination | **V** (Passes 1–4) | Lit-fragment census gap flagged, not proved |
| `dead_store_elim` | elimination | **V** (core) | droppable scalar class only; found 2 real bugs next door |
| `optimize_stmts` (`ir.rs`) | elimination (Pass 1) | **V** | Pass 0.5 folding now **V** too (`optimize_pass05.rs`, 23): pow/squaring and the refusal arms, plus the recursion over the GENERATED `fold_arith_ast_pure.rs` (10); it was previously listed as separate and unproved |
| `bigint_range` (`shir_passes`) | analysis | **V** (48) | `range_sound`: reported interval bounds every value, from the floor-div/mod characterisation, per-operator laws, pinned refusals and four recorded divergences; the Isabelle theory is an unbuildable cross-check, not coverage. The pre-fix twin is refuted in-file (`v0_not_sound`) |
| `interval` (`shir_passes`) | analysis (floor walk) | **I** | imports BigIntRange; release-wrap `*` arm fixed with proof |
| `text_ops` (wc part) | node lowering | **I** (`docs/fm/TextOps`) | `lowered_wc_sound`; pre-fix emission recorded refuted |
| `maskable` (`shir_passes`) | analysis | **V** (89) | `proofs/verus/maskable.rs`, landed P22 and gated at `maskable.rs:89:200`; the Isabelle theory this row used to name is retired (it never built) — the Verus model is the theorem of record, including the arbitrary-tree consumer law |
| `redundant_store_elim` | elimination | **V** (fixed pass, 53) | landed in-tree, gated; 3 soundness fixes landed with it (source-level Ext-WIP rebase still pending) |
| `copy_propagation` | propagation | **V** (substitution core, 27) | same census/purge shape as the proved elims |
| `function_purity` | analysis (verdict) | **V** (verdict soundness, 41) | verdict gates `inline_pure_fns` — wrong verdict = miscompile |
| `inline_pure_fns` | inlining | **V** (`inline_pure_fns`, 15) | value + effect count under purity PLUS read-disjointness; the unguarded capture hazard is an obligation (`capture_witness`). Parked (not in `transforms::all()`) |
| `cat_heredoc` | node lowering | **V** (`cat_heredoc`, 13) | emitted bytes == bash's for every environment; expansion refusal witnessed; 4 of 8 source pins mirrored |
| `builtin-lift` | carrier rename | **V** (`builtin_lift`, 12) | soundness iff the table check stays (off-table lift red), completeness over every position; runtime equivalence is the namespace contract (assumption) |
| `const_status_cond` | const fold | **V** (7-row table, 35) | landed in-tree, gated; all shape pins mirrored in-module |
| `array_len_fold` | const fold | **V** (`fold`, 10) | landed in-tree, gated; all pins mirrored in-module |
| `test_lowering` | lowering | **V** (Tier-1 leaves 25 + statement level 63, `test_lowering_stmt.rs`) | **fires most (42/563, re-measured 2026-10-30)**; statement level proved 2026-11-21 against the shipped guard (2026-11-23) |
| `const_condition_elim` | const fold | **V** (`elim_trio`, cce) + T2 (rest) | per-node pruning proved P9; `eval_cond` string parsing out of scope; 0/563 isolated, **3/563 in-pipeline** (measured 2026-10-26 — upstream passes mint the consts) |
| `counted_arith_forinit`, `counted_while_forinit` | loop recovery | T2 | `counted_arith` 0/563 (correct: shell conds are `test` calls); `counted_while` **9/563** since the 2026-10-26 `Arith`-wrap fix — no longer dead, still T2 (see the P12 row) |
| `slice_identity`, `affix_strip_fold` | folds | T2 (`affix` in **V** `list_folds`; `slice` below) | zeros verified as correct refusals, not bugs — see P10 |
| everything else in `src/transforms/` (36 files: `arith_forms`, `arith_normalize`, `background_decide`, `bc_float_clean`, `brace_fold`, `builtin*` (3), `capture_node_fold`, `const_capture_fold`, `default_empty_fold`, `echo_return`, `escape_classes`, `f32_narrow`, `fbdev_gpu*` (4), `interp_fold`, `loop_return_lift`, `process_subst`, `shir_native_stmt`, `split_set`, `str_chop_cursor`, `string_accumulator`, `sub`, `sync_ok_loops`, `test_simplification`, `text_capture_fold`, `type_query`, `typeset_attrs`, `append_to_store`) | mixed | T2 | laws + differential only; most never fire in isolation on the corpus |

**The 2026-10-30 census** (`docs/transform-verification.md` §"The
parked-transform census") adjudicates the eleven that had never been tiered
— `fuse_fill_consume`, `isolate_accumulate`, `string_accumulator`,
`sync_ok_loops`, `background_decide`, `inline_pure_fns`, `process_subst`,
`for_recovery`, `planner`, `sub`, `type_query` — by measurement, not by
intent: seven are Tier 3, `planner` is a mechanism and `sub` a placeholder
(neither is a transform), `type_query`'s Tier-1 fragment is a 58-entry table
(fires 1/563), `for_recovery` keeps its green-but-dead session, and
`string_accumulator`'s C consumer walks code where a `_ => {}` in
`read_walk` hides `Arith` reads — open bug 11 in `BUGS_FOUND.md`. No new
Isabelle session: proving a walker that misfires would certify the hole,
and the remaining obligations are Tier 3.
| `hoist_loop_invariants` | loop-hoist (leading invariant run → guarded prologue) | **V** (`hoist_loop_invariants`, 25) | 0-trip hole FIXED (prologue emitted under the loop's entry test; `run_hoisted` is guarded, `pin_zero_trip_diverges` refutes the pre-fix emission); 11 unit-test pins |
| `unreachable_after_exit` | elimination | **V** (`elim_trio`, uae) | per-node truncation proved P9; 0/563 both modes — only the BAT frontend constructs `Exit`/`Return` (shell `exit` lowers to a builtin call); starved by producer absence, not wiring |
| `exec_call_fold` | carrier canonicalization | **V** (`exec_call_fold`, 8) + T2 (rest) | per-site payload preservation; carrier flag as parameter, cleanup oracle + shir gate as placement; 4 unit-test pins |
| `merge_init_assignments` | elimination | **V** (`elim_trio`, mia) + **V** pass-level (`merge_init_assignments`, 15) | adjacent-pair merge proved P9 under literal/pure/no-self-read gates, then upgraded 2026-11-20 to `lower_sound` over every program with the guards as structure (dropping `!reads` 14v/1e, dropping the name check 13v/2e); 0/563 both modes — FIRES on synthetic `declare x=0` + `x=6` input (mechanics verified live) |
| `slice_identity` | fold | **V** (`slice_identity`, 10) | zero-offset fold proved P10; fires 0/563 shell (synthetic witnesses) |
| `case_lowering` | lowering | **V** (dispatch, 29) + T2 (rest) | dispatch proved P10; full obligation needs statement semantics |
| `else_if_flatten` | restructuring | **V** (chain, 22) | branch-selection proved P11; structural rule |
| `seq_range_for` | loop recovery | **V** (word list, 11) | seq-words identity proved P11; fires on `for-in-seq` shapes |
| `ternary_desugar` | lowering | **V** (cond normalize, 9) | branch-selection proved P11; ingress-only (C frontend) |
| `strip` | forinit lowering: Block(init ++ [While(cond, splice(body) ++ step)]) | **V** (`strip.rs`, 38) | run preservation is a THEOREM: `strip_preserves_run` for every step/body/iteration budget (straight step premise, the source's assignment step), carried by `splice_run_agrees` + `cat_runs`; 6 unit-test pins kept as fidelity witnesses; 1 unit test |
| `loop_int_lift` | text→int lift: `for` over a literal canonical-decimal list → `Int` elements (INT verdict + no text-read of the variable) | **V** (`loop_int_lift.rs`, 23) | binding agreement is a THEOREM: `lift_sound` — `eval(body, var := Text(s)) == eval(body, var := Int(k))` for every canonical element with no text-read of `var`, carried by `eval_agrees`/`stmt_agrees` + `num_view_agrees`; list gate `lift_iter_ok`/`lift_iter_sound`; 12 unit-test pins (9 mapped incl. generated `pin_lift_keeps_value_live`, 3 UNMIRRORED by design) |
| `shir_passes` analyses (`lifetime`, `loop_opt`, `numstr`, `numeric_observed`, `scc`, `used_before_decl`, …) | analyses/passes | T2 (mostly) | `lifetime` has a walk-level span/escape proof (`lifetime.rs`, 73 verified); the rest have no walk-level verdict-soundness theorems yet |

## (d) Priority order (importance × feasibility)

**P0 — land what is proven before proving anything new.** Status 2026-10-24:
`harness/verus-gate.sh` exists and is green (Tier 0: the five models
re-verified with exact-count checks, exit 0; sync registry empty by
design — see below). Landed 2026-10-24: (i) DONE — the three Verus
commits are on GitHub (pushed with `fm-wc-semantics2`, now at `b46a316e4`);
(iii) DONE — `sh2perl/tests/pin_mirrors.rs`, 9 regression tests mirroring
the previously-unmirrored pins (optimize 4 + DSE drop-side 5), all green,
committed and pushed in the same branch update. `dead_fn_elim`'s three
pins were already exactly mirrored and green. (ii) DONE — the
`.verus-rse` `redundant_store_elim` fix (now THREE soundness holes: the
two P1 named plus a `$name`-in-`Str` blind spot found during the work,
each with failing-first tests) with its proof (53 obligations, two
fix-mutants red) is committed on branch `verus-rse` (`7e317c61`, pushed),
merged with current main, registered in the gate (sixth entry,
`redundant_store_elim.rs:53:80`), and its 7 pins are all mirrored
(3 in-module + cascade/observer/index-read in `pin_mirrors.rs`, 12
green). LANDED 2026-10-26: the three proof files are copied in-tree
(`proofs/verus/redundant_store_elim.rs`, `array_len_fold.rs`,
`const_status_cond.rs`) and re-verified at 53/10/35 on the landed files —
no re-proof, byte-identical to branches `verus-rse` (`7e317c61`) and
`verus-p2` (`68d20941`); gate MODELS entries already present, now backed by
files. The main worktree holds another worker's uncommitted `IrExpr::Ext`
arm in the same `redundant_store_elim.rs` source file — overlapping
hunk, both keep-direction; the Ext owner rebases onto the gitlink bump
(source-level merge still pending, proof file unaffected).
(iv) DONE 2026-10-26 — the two i32 models are RETIRED: bannered in-file,
removed from `harness/verus-gate.sh` MODELS, excluded from the active totals
(still verify at 5/7 as superseded-design records, now as gate-verified
`RETIRED_MODELS`). `verus-sync.sh` was left unregistered here on the reasoning
"nothing to sync"; the reason this paragraph gave for staying out — a
permanently-red entry — turned out to BE the signal: the extractor's target had
already been deleted from the source. 2026-11-08 registered it, retargeted it at
the live `arith_abs_bound`, and committed the generated baseline, so it is
green and live instead of silent.

**(v) DONE 2026-11-09 — the gate now checks the tree that ships.** Thirty-eight
models were named in `harness/verus-gate.sh` and absent from the tree, so in a
clean checkout `check_model`'s existence pre-check answered for them: a pass
count of zero that reads exactly like a failed proof and is worth nothing
either way. All thirty-eight verify at exactly their asserted counts, so they
are committed rather than re-pinned. The twenty-one sync baselines whose
entries had been `SKIP`ping as "Tier 1 pending, NOT green-by-absence" are
generated from HEAD source (every pin mapped, every mapped test executed
PASS), and the `c_sparse_array` / `c_assoc_array` increments the gate was
already demanding (45 and 54) are landed. `c_decl_coverage` stays pinned at
HEAD's 51: its working copy's new pin maps to
`expr_position_assign_routes_to_the_variable`, a test that is also still
uncommitted, so the model and that test have to land together. Four
extractors still refuse instead of skipping — `arr_load_fwd`,
`exec_call_fold`, `interp_lit_merge` (every mapped test MISSING: the pin_map
names tests the suites no longer contain) and `strip`
(`pin_continue_verdict` has no pin_map entry) — and that needs the owner's
mapping, not a guessed one. Gate on the committed tree: **123 passed, 0
failed, 4 skipped, 2 retired records**. Unpushed, so a fresh clone of
`origin` still sees the old state.

**(vi) DONE 2026-11-09 — the last four skips.** `strip` generates now: its
`pin_continue_verdict` was the only pin without a pin_map entry, and because
`src/shir_passes/strip.rs` tests the splice that consumes the verdict rather
than the predicate, the entry is a conscious UNMIRRORED with that sentence
beside it instead of a guessed test name. The other three cannot execute at
all: `src/transforms/arr_load_fwd.rs`, `exec_call_fold.rs` and
`interp_lit_merge.rs` are tracked files that **no `mod` declaration reaches**
(`src/transforms.rs` declares 71 modules and none of them; `builtin_lift.rs`
is tracked and dead in the same way), so their `#[test]`s are never compiled.
That is why every pin reported `MISSING (renamed? filtered?)` — the tests ARE
in those files, and no filter can reach them because the module is not in the
crate. The extractor now says so in words ("is not a module of the crate"),
`check_sync_cov` runs it before consulting the baseline, and the gate counts
the entry as a SKIP that prints the reason instead of a red that hides behind
"generator errored". Gate after the pass: **124 passed, 0 failed, 3 skipped,
2 retired records**.

**(vii) DONE 2026-11-09 — ported two, retired two.** Declaring each module
settled it, and the split is not the one the SKIP suggested. Two were one
missing line, two were unsalvageable:

- `exec_call_fold` and `interp_lit_merge` compile against the current crate and
their suites pass (4 and 7 tests, all green). The `mod` line was the entire
gap — the 2026-10-29 commit that added the files claims the `transforms.rs`
wiring was "present but files absent"; it was neither, because that commit
does not touch `transforms.rs` at all. Both are modules now, every pin
executes, and their sync baselines are committed. **Neither is registered with
a backend**: a `mod` line proves the pass, it does not put it in the pipeline,
and registering stays the marketplace's call (PLAN §11).
- `arr_load_fwd` cannot be ported: it imports `super::READ_ONLY_CALLS` and
`string_accumulator::{callee_write_sets, Cw}`, none of which exist anywhere
outside that file, and calls four helpers the crate has since made private
(E0432/E0603). Its 1518 lines are deleted; the model keeps a banner and moves
to RETIRED_MODELS — verified as a superseded-design record, outside every
total, the treatment `interval.rs` got.
- `builtin_lift` is recorded WITHDRAWN in
`core-requests/transforms/rejected/builtin-lift/WITHDRAWN` ("superseded by the
landed builtin transform") and fails to compile when declared (E0631).
Deleted; it had no model.

Gate after this pass: **125 passed, 0 failed, 0 skipped, 3 retired records**,
exit 0 — the sync section now covers every entry the gate names.

**P1 — `redundant_store_elim`.** DONE — see P0(ii): the fixed version is
proved (shadow argument, observationally exact), with all three bug
scenarios as pins and both fix-mutants as negative controls. LANDED
2026-10-26 (file in-tree, gate green at 53). What remains
is the source-level mechanical merge once the Ext WIP lands, not another proof.

**P2 — `const_status_cond`, `array_len_fold`.** DONE — both proved on
branch `verus-p2` (`68d20941`, pushed): array-len-fold value
preservation (10 obligations, offset-guard mutant red at 9/1) and
const-status-cond restructuring preservation over fuel-bounded
trace/status (35 obligations, two mutants red at 31/3 and 33/1). All
shape pins mirrored 1:1 in-module (dead_fn_elim precedent — no
`pin_mirrors.rs` additions); both registered in the gate
(`array_len_fold.rs:10:40`, `const_status_cond.rs:35:60`). LANDED 2026-10-26
(files in-tree, re-verified at 10/35 — no conflicting WIP in either file).

**P2 — `const_status_cond`, `array_len_fold`.** They fire on the real corpus
(8 and 9 files of 562 — nearly the only ones that do), their obligations
are pure value-preservation over literals (no state, no census, no fuel),
and the proofs are small enough to be the first *new* gated Verus
proofs (the gate exists; it currently guards the five old models).
Feasibility is the point: bank two green,
gated proofs on live passes.

**P3 — `copy_propagation`.** DONE — proved 2026-10-24
(`copy_propagation.rs`, 27 obligations, gate-registered
`copy_propagation.rs:27:40`): substitution soundness over a
parameterized single-def table with the def-before-read gate, single-store
induction with `prefix_ok`, six fidelity pins mirroring the transform's
own tests, gate-dropping mutant red at 25/2. Coverage sync registered
(`verus-sync-coverage.sh:copy_propagation`, baseline
`copy_propagation_sync.txt`, sabotage-tested incl. executed tests:
inverting a mapped test's expectation yields `exec <pin>: FAIL` naming
the fragment). Copy defs, arith gates,
`param-const-fold`, `AffixStrip`, quoted-`Interpolate` defs out of scope
(same core; the extensions reuse this gate).

**P4 — `function_purity` verdict soundness.** DONE — proved 2026-10-24
(`function_purity.rs`, 41 obligations, gate-registered
`function_purity.rs:41:40`): Pure ⟹ empty trace, Emulable ⟹
capturable-only trace, at every fuel, under a consistent table (three
load-bearing conjuncts: recomputation floor, lattice bound, defined
keys — each guards a concrete unsound-table class found during the
proof). Seven fidelity pins; Output-as-Pure mutant red at 39/2. Coverage
sync registered (`verus-sync-coverage.sh:function_purity`, baseline
`function_purity_sync.txt`, sabotage-tested). Full
inline preservation stays out (Tier-3).

**P5 — Tier-1 sub-obligations out of `test_lowering`.** DONE — proved
2026-10-24 (`test_lowering.rs`, 25 obligations, gate-registered
`test_lowering.rs:25:40`): per-leaf value preservation for the four
lowering families (nonempty, string-eq as `Not(Ne)`/`Ne`, numeric six-op,
glob-affix + negations) over `Seq<char>` strings, from any closed store.
Eight fidelity pins; dropped-`Not` mutant red at 24/1 (the
perl-numeric-`==` bug). Coverage sync registered
(`verus-sync-coverage.sh:test_lowering`, baseline `test_lowering_sync.txt`,
sabotage-tested). Status liveness and cond position were **closed 2026-11-21**
by the statement model `test_lowering_stmt.rs` (63 verified, §11b): it proves
the run — status and trace — is preserved at every rewrite site under the
shipped `cond_status_observable` scan. `nocasematch`/self-recursion stay out
(they only shrink the firing set).

**P6 — VALUE-FOLD sweep.** DONE — six files proved 2026-10-25, all green
with checked mutants and gate-registered with exact counts:
`string_folds.rs` (interp-fold single-literal + default-empty-fold
empty-default identity, 11 obligations, multi-part mutant red at 9/2),
`arith_folds.rs` (arith-normalize three identities + bc-float-clean
finite strip, 11 obligations, dropped-canonicalization mutant red at
10/1), `test_folds.rs` (self-comparison eight-op table, 7 obligations,
wrong-collapse mutant red at 4/3), `capture_folds.rs` (newline strip +
echo join + status-0 chains + text spans, 15 obligations, loosened-And
mutant red at 13/2), `list_folds.rs` (brace splice + literal affix
strips, 12 obligations, dropped-prefix mutant red at 11/1),
`textop_folds.rs` (case map + substr + GNU basename, 15 obligations,
flipped-case mutant red at 14/1) — 71 new obligations (352 total).
Firing adjudicated per pass before proving: interp-fold 297/563,
brace-fold 25/563, const-capture-fold 13/563, default-empty-fold
28/563, text-capture-fold 2/563, text-ops 180/563 (C target) all fire;
test-simplification 0/562 but fires on synthetic self-comparison input
(mechanics verified live); arith-normalize runs at frontend ingress, not
the registry (0/562 is a probe artifact — rule + refusals proved);
bc-float-clean targets the mimecroft corpus (absent here — rule proved
for its documented target); affix-strip-fold 0/562 on shell (offered to
rs/java targets — target-gated); slice-identity zeros are correct
refusals (not proved); str-chop-cursor needs the cursor-window demo as
firing witness (deferred to P7/P8 scale); sub is a placeholder module.
Coverage syncs registered for all six (baselines committed, sabotage-
tested; restored tests map arith_folds 5/7 and test_folds 2/4, with their
remaining runtime pins UNMIRRORED).

**Explicitly deprioritized.** `counted_arith_forinit` (and
`counted_while_forinit`): prove nothing until its firing defect is fixed —
the repo's own lesson is that a green proof over an unreachable path is a
true theorem about a dead contract. `for_recovery` itself was taken on in
P20 anyway, with its dormancy *named in the model header* rather than
hidden, because its rewrite law is stateable and checking it is what found
the two real defects (descending reversal, `continue`). Backend emitters (`fbdev_gpu*`,
`shir_native_stmt`, …): no semantics to state preservation against, and
`text_ops`' provable fragment is already done. `process_subst` /
`background_decide`: process and exec semantics are Tier 3, no model will
make them Tier 1. New Isabelle-vs-Verus framework debates: the split is
settled empirically (nonlinear arithmetic → Verus; everything gated →
Isabelle); revisit only when a lemma resists both.

Rule for everything above, inherited from `docs/transform-verification.md`:
**check that a pass fires before proving it, ship the negative control with
the proof, and give every new model a sync story on day one.**

**P7 — `not_identity`.** DONE — proved 2026-10-25
(`not_folds.rs`, 13 obligations, gate-registered
`not_folds.rs:13:40`): double-negation fold (duplication-consistency
gated) + rust-gated six-op comparison flip under the exact-complement
hypothesis (the Perl Eq-numeric/Ne-string asymmetry is the documented
counterexample for why the flip needs scoping). Eight fidelity pins,
wrong-complement mutant red at 11/2. Coverage sync registered
(`verus-sync-coverage.sh:not_folds`, baseline committed, sabotage-
tested, 7/7 mapped tests PASS).

**P8 — `const_str_cmp_fold`.** DONE — proved 2026-10-25
(`const_cmp_folds.rs`, 14 obligations, gate-registered
`const_cmp_folds.rs:14:40`): literal `Eq`/`Ne` (plain styles,
glob-free RHS), unconditional int/int, the flip-free wrapped
`Not(Ne)` exact_cond (sound on every target — no operator renders),
and `globMatch` with a literal pattern, all folded to the denoting
`Bool`. Nine fidelity pins, inverted-Eq mutant red at 12/2. Coverage
sync registered (`verus-sync-coverage.sh:const_cmp_folds`, baseline
committed, sabotage-tested — a compiling-but-wrong glob check yields
3 named `exec FAIL`s — 9/9 mapped tests PASS).

**P9 — ELIM trio.** DONE — proved 2026-10-26 (`elim_trio.rs`, 22
obligations, gate-registered `elim_trio.rs:22:40`): `cce_sound` (taken-branch
pruning, while-false drop, dowhile-to-body), `uae_sound` (post-`Exit` tail
truncation under abort semantics), `mia_sound` (adjacent literal-default +
pure-RHS pair merge). Eight fidelity pins, all mapped to the restored
const_condition_elim, unreachable_after_exit and merge_init_assignments
source tests; inverted-branch mutant red at 19/3. Coverage sync registered (`verus-sync-coverage.sh:elim_trio`,
baseline committed). The file needed repair before registration (fourth
run_abort arg, stray `fuel` requires, misplaced `by` block, mutual-recursion
decreases) — fixed, re-verified 22/0, mutant re-checked.

**P10 — `slice_identity`, `case_lowering`.** DONE — proved 2026-10-26
(`slice_identity.rs`, 10 obligations, `case_lowering.rs`, 29
obligations; gate-registered `slice_identity.rs:10:40`,
`case_lowering.rs:29:40`): zero-offset fold denotation identity under
the exact gate conjunction (non-ident-gate mutant red at 9/1, pin-
load-bearing as in array_len_fold); case dispatch preservation
(per-pattern denotation + first-match-wins chain, Prefix-to-Suffix
mutant red at 27/2). Eight pins mirror the slice tests 1:1;
fourteen pins mirror 13 of the 16 case tests (dropped-tail shape is
model-internal). Coverage syncs registered for both (baselines
committed). Firing adjudicated before proving: slice 0/563 on shell
(synthetic unit witnesses only — the test_folds precedent);
case fires 38/563 on `--target rs` (measured sweep; 0/563 on `--target pl` by gating).

**P11 — `else_if_flatten`, `seq_range_for`, `ternary_desugar`.** DONE —
proved 2026-10-26 (`elseif_flatten.rs`, 22 obligations,
`seq_range.rs`, 11 obligations, `ternary_desugar.rs`, 9 obligations;
gate-registered `elseif_flatten.rs:22:40`, `seq_range.rs:11:40`,
`ternary_desugar.rs:9:40`): else-chain collapse preserves the selected
body under every valuation (fuel-bounded loop over the strictly
dropping If count, first-hit scan lemmas; dropped-else mutant red at
18/4); seq-to-Range preserves the iterated integer list (accept-step
mutant red at 9/2); ternary cond normalization preserves the selected
branch (engine-swap mutant red at 8/1). Four pins mirror the 4
else-if tests; eight pins mirror the 8 seq tests; all six ternary pins map
to the restored ternary_desugar.rs unit tests. Coverage syncs registered
for all three (baselines committed). Firing adjudicated before
proving (measured sweep; ternary is ingress-only by construction).

**P13 — `fbdev_gpu_batch`: the batch fold.** DONE — proved 2026-11-21
(`fbdev_gpu_batch.rs`, 36 obligations, gate-counted). The device's observable
is a byte stream: a dispatch contributes `payload ++ "\n"` on its verb, an
`Observe` contributes nothing. The pass replaces a maximal run of same-verb
dispatches with one dispatch whose payload is the run's payloads joined by a
single `\n`, and the run's bytes are exactly `payload_1 ++ "\n" ++ … ++
payload_k ++ "\n" = joined(payloads) ++ "\n"` — `go_bytes` is that fold-law
induction over the pass, `merged` and `flush` are its step and its identity.
`the_join_preserves_the_run_bytes` is the join law, `the_batch_preserves_the_
bytes` lifts it over the pass, and `a_merged_dispatch_keeps_the_runs_verb`
pins every byte to the run's verb (the join cannot send a payload to another
verb). Pre-fix/naive facts pinned: `a_naive_merge_of_a_call_verb_is_a_
different_argument` (merging across verbs is a different call),
`the_pass_refuses_a_call_verb` (`fbdev_gpu_calls`' verbs stay unmerged),
`an_empty_payload_still_contributes_its_line`, `a_run_of_one_is_left_alone`,
`the_wrong_separator_does_not_reproduce_the_stream`, plus the measured
witnesses (`law_at_the_witnesses`). Mutants: 11/11 RED, each naming an
obligation above, none an `E0xxx` — empty separator, doubled separator, skip
an empty payload, first-only, reversed, the merged op adds its own
terminator, the run key ignores the verb, `starts_run` ignores the joinable
set, `flush` drops a single op, the device dispatch has no terminator,
`flush` drops the pending run (`harness/mut-fbdev-batch.py`).
NOT claimed: a pass-level theorem that each `Observe` still sees the same
byte prefix. The pass moves no statement (it replaces a run in place and
emits every non-dispatch exactly where it was read), so the property is
structural; the model's `obs_*` pieces (a dispatch-only run contributes no
observation, and observation concatenates) verify, but the full pass-level
induction did not close under this Verus's automation — stated here instead
of asserted. Byte anchor: `harness/anchor-fbdev-batch.sh` — **8/8 shapes,
really executed**: bash (device root substituted to a FIFO-backed software
device dir) vs the compiled generated C on `harness/fbdev-soft` (a
deterministic software device writing payload+`\n` to a file or stdout — no
X, no root, no framebuffer), comparing device bytes, stdout and exit status.
3 lifted shapes (one `fb_*` call carrying the run's lines, markers checked),
3 refused shapes (break / different verb / single write keep their calls),
and 2 fall-throughs (no match, and `SH2_TRANSFORMS=dead-store-elim`) on BOTH
C and Perl. The same shim satisfies the `fbdev.h`/device dependency for
`fbdev_gpu` and `fbdev_gpu_calls`; their laws remain open.

**P14 — `fbdev_gpu`: the device-write lift.** DONE — proved 2026-11-21
(`fbdev_gpu.rs`, 17 obligations, gate-counted). A shell draws by writing text
to a device file; the bytes on the device are `payload ++ "\n"` at the path
`DEVICE/VERB` (or `DEVICE/SLOT/VERB`). The lift replaces the write with a
`GpuOp` carrying the same device/slot/verb/payload, so the law is that the
(path, bytes) pair is unchanged — `path_of`, `wire`, `obs` and the two folds
`go`/`go_lifted`, with `the_lift_preserves_the_device_stream` for EVERY
statement list, `the_lift_is_a_pointwise_image`, `the_line_keeps_its_
terminator`, `the_line_is_not_empty`, `a_top_level_verb_is_device_slash_verb`
and `a_slot_keeps_its_path`. Pre-fix/naive facts pinned: `the_naive_fallback_
loses_the_line` (the shipped `fputs(payload)` fallback, measured to emit `1`
where bash writes `1\n` for `depthmask`), `an_empty_write_is_still_a_line`,
`an_empty_write_is_not_the_naive_fallback`, `a_naive_slot_join_moves_the_write`,
`a_printf_write_is_not_an_echo_write` (`printf 'x' > dev` writes `x`, no
terminator) and `an_echo_option_is_not_a_payload` (`echo -n > dev` writes
nothing). Mutants: 12/12 RED, each naming an obligation, none an `E0xxx` —
the line loses/doubles its terminator, the top-level path loses its slash, the
slotted path collapses to the verb, the lift adds a terminator / forgets the
verb / forgets the slot, the stream reverses / drops the first statement,
printf is read as an echo, an echo option is read as a payload, the naive slot
join is the real one (`harness/mut-fbdev-gpu.py`). The model forced three
REPAIRS, each measured before and after: the C/Perl/Go/Zig GpuOp FALLBACK now
writes the echo terminator (it was dropping the last byte of every lifted line
whose verb has no `fb_*` primitive — measured on `depthmask` and `uniform`);
the lift refuses `printf` (both spellings were byte-DIFF); and it refuses a
lone echo option word, which it had been lifting as the payload `-n`. The
empty payload is now LIFTED (it is one `\n` line), which is what closes the
defect P13 measured. Byte anchor: `harness/anchor-fbdev-gpu.sh` — **9/9
shapes, really executed** against `harness/fbdev-soft`: 3 lifted through the C
call, 2 lifted through the fallback (`depthmask`, `uniform/1f/uCamYaw`), 3
refused (printf, `echo -n`, an interpolated device path) and 1
transform-disabled fall-through, each compared with bash (FIFO-backed device)
on device bytes, stdout and exit status, and on Perl too.

**P15 — `fbdev_gpu_calls`: the call-emission rewrite.** DONE — proved
2026-11-21 (`fbdev_gpu_calls.rs`, 20 obligations, gate-counted). A lifted
`GpuOp` is replaced by the in-process call the same program would have made
had it named the primitive: `fb_blocks(P)` / `fb_overlay(P)` /
`fb_overlay_flash(P)` for the three single-payload verbs, and `fb_present()`
for `echo swap > /dev/fb0/call`. The laws are the three things that call must
preserve — `a_single_payload_call_keeps_the_path` /
`a_present_keeps_the_path` (the primitive addresses the write's own path),
`a_single_payload_call_keeps_the_line` / `a_present_keeps_the_line` (the
device line is `payload ++ "\n"`; the present's is the fixed `"swap" ++ "\n"`),
and `the_emitted_call_is_the_redirect_status` (an emitted call leaves status 0,
from ANY previous status) — plus the driver fold
`the_stream_of_calls_keeps_the_device_stream`: for EVERY op list, the emitted
stream's lines equal the device-write stream's lines (`go` vs `go_calls`), over
the same closed table. The refusals are obligations, not comments:
`a_slotted_op_is_refused`, `a_foreign_device_is_refused`,
`an_unmapped_verb_is_refused`. Pinned naive/pre-fix rules and the plausible
wrong ones: `the_fallback_keeps_the_old_status` + `a_fallback_is_not_a_redirect_status`
(the pre-fix `_sh_rc` staleness: `false; echo x > /dev/fb0/blocks; echo $?`
printed 1 where bash prints 0 — measured), `the_pre_fix_present_polarity_is_not_the_redirect_status`
(`ret - 1` at the device's actual return 0 is -1), `a_call_payload_is_not_droppable`
(an argumentless `fb_present()` for `echo clear > …/call` would write the
present line instead of `clear\n`), `a_slotted_write_lands_on_another_path`,
`an_unmapped_verb_is_not_a_device_call`. Mutants: 12/12 RED
(`harness/mut-fbdev-gpu-calls.py`), each naming an obligation, none an
`E0xxx`: any call payload becomes a present, slotted ops/foreign devices/
unmapped verbs become calls, `blocks` unmapped, the present lands on the wrong
path, the wire call drops its terminator, the present writes nothing, either
call leaves the old status, the stream reverses, the pre-fix polarity returns.
The model forced one REPAIR, measured before and after: an emitted `void`
primitive left `_sh_rc` **stale** (the void call emits nothing), so the C
backend now stores the redirect's status —
`(_sh_rc = ({fb}, 0), _sh_rc == 0)` — and `fb_status("fb_present")` maps a
non-negative return to 0 instead of the pre-fix `ret - 1`. Byte anchor:
`harness/anchor-fbdev-gpu-calls.sh` — **10/10 shapes, really executed**
against `harness/fbdev-soft` (which now declares `fb_present()`, writing
`swap\n` to the sink): 3 wire-call shapes (`fb_blocks("x")`,
`fb_blocks($1)`, and the overlay pair via `fb_overlay`/`fb_overlay_flash`),
2 present shapes (`echo swap > …/call` → `fb_present()`, and the same after a
failing command with `echo "rc=$?"` → **0**, matching bash), 3 refused
(unmapped `call` payload `clear`, `depthmask`, the slotted `uniform/1f/uCamYaw`)
and 1 transform-disabled fall-through, each compared with bash (FIFO-backed
device) on device bytes, stdout and exit status, and on Perl (which never
lifts: C-target gated). NOT MODELLED, stated in-file: the device's parser, the
call's inability to fail on the success path, and the payload-expression
census (the model quantifies over bytes; the unit tests pin the shape
refusals). The FALLBACK's status stays stale — measured for a plain file
redirect too (`false; echo x > /tmp/f; echo $?` is 1 where bash is 0), so it is
a pre-existing C-backend gap, out of this transform's reach and reported, not
modelled.

**P16 — `shir_pipeline_native`: the pipeline statement-shape rewrite.** DONE —
proved 2026-11-21 (`shir_pipeline_native.rs`, 25 obligations, gate-counted).
Chosen over `grep_pcre` because its law is statable without any language
semantics: `grep_pcre` (1351 lines) claims PCRE↔ERE *language equivalences*
(`(?>X)`≡`(X)`, possessive `X*+`≡`X*`, `\w`≡`[[:alnum:]_]`, lookbehind
absorption under `-o`), which need a matcher model, while this pass (420 lines)
is a statement-shape rewrite with a closed 30-name command table. The law: a
statement-position `pipeline(…)` call whose every stage is one exec/builtin of
a table command becomes `IrStmt::Pipeline` carrying THE SAME stages —
`the_lowering_keeps_the_stages`, and per-index readings
`the_lowering_keeps_the_stage_count`, `the_lowering_keeps_a_stage_command`,
`the_lowering_keeps_the_order`, `the_lowering_keeps_the_producer` — and the
C form's shell runner is gone: `the_lowering_removes_the_shell_runner` (the
call form costs one `_sh_pipeline` runner, the statement form none) with
`the_call_form_costs_a_shell_runner` as the negative half. Refusals are
obligations: `an_empty_pipeline_is_refused`, `a_non_native_stage_is_refused`,
`a_multi_statement_stage_is_refused`, `a_refused_pipeline_keeps_the_shell_runner`,
and `the_lowering_is_the_identity_elsewhere` (non-pipeline statements untouched).
The stream law `the_stream_is_preserved` (every statement list) and
`the_runners_left_are_the_refused_ones` (no accepted pipeline keeps a runner)
close the fold. Pins: `a_non_native_name_is_not_native` (`sed` is outside the
table), `the_naive_every_pipeline_lowering_keeps_a_runner` (lowering a
pipeline with one non-native stage leaves the shell-out it needs),
`a_dropped_stage_is_a_lost_stage`, `reversed_stages_are_a_different_stream`,
plus the witness `law_at_the_witnesses`. Mutants: 13/13 RED
(`harness/mut-shir-pipeline-native.py`), each naming an obligation, none an
`E0xxx`: the table drops `grep` / admits everything, the stage-shape test is
ignored, empty pipelines are accepted, the last stage goes unchecked, the
lowering drops the first stage / reverses the stages / keeps the call form /
rewrites non-pipeline statements, the statement form keeps a runner, the call
form costs none, the lowered statement loses its stages, `drop_first` becomes
the identity. NO DEFECT was found: the anchor's ten shapes all match bash, and
the no-transform/transform emissions differ ONLY for accepted shapes (refused
shapes are byte-identical). Byte anchor: `harness/anchor-shir-pipeline-native.sh`
— **10/10 shapes, really executed** on the compiled C and the generated Perl
against bash (stdout and exit status), with the rewrite measured firing (the
no-transform C carries `_sh_pipeline`, the transform C does not: 3 → 0 for
every accepted shape) and the refused shapes' C byte-identical with the same
runner count. MEASURED, REPORTED, NOT MODELLED: the Perl renderer still
reconstructs the pipeline text (`__sh_pipe_run(q{…})`) for some accepted
shapes (`echo x | cat`, a loop body), so the runner reduction is a C-side
property — a Perl renderer gap, not a rule of this transform. NOT MODELLED,
stated in-file: the commands' own semantics (that grep's native emulation is
grep), which the byte anchor is what measures, and the source's redundant
producer re-check (the first-stage branch repeats the every-stage test and
refuses nothing extra).

**P17 — `grep_pcre`: the argv rewrite and the token table.** DONE — proved
2026-11-21 (`grep_pcre.rs`, 47 obligations, gate-counted). The transform
rewrites ONE call's argv (`grep -P 'PCRE'` → `grep -E 'ERE'`) and translates
the pattern by a syntax-directed token table, or refuses the pattern and
leaves the call alone. The model is split at that line:

- **Part 1, the argv (structural, no regex semantics).**
  `the_rewrite_keeps_the_operands` (operands after the pattern survive in
  order), `the_rewrite_keeps_every_pass_through_flag` (each pass-through flag
  present afterwards iff present before), `the_rewrite_makes_the_mode_extended`
  (the flag word starts `-E`, carries exactly one `E` and no `P`), and
  `the_rewrite_keeps_the_separator` (a source `--` is still there and one is
  not invented otherwise).
- **Part 2, the pattern (a fold `tr` over a per-token table `tr1`).**
  `a_literal_run_is_copied` (a run of literals emits exactly its characters,
  in order), six exact-output lemmas `the_table_rewrites_{digit,not_digit,
  space,not_space,word,not_word}_class`, `the_group_prefix_becomes_a_plain_
  group`, `the_quantifier_marker_is_all_a_possessive_loses`,
  `the_escaped_literal_keeps_its_backslash`, `the_copied_class_is_copied`,
  `the_interval_text_is_kept`, and the refusals: `has_bad` is an EXISTENTIAL
  over the token list, `a_lazy_quantifier_is_refused` and
  `a_refused_escape_is_refused` pin that a list carrying one is refused,
  `an_accepted_pattern_has_no_bad_token` is the converse by definition, and
  `the_lookbehind_absorption_keeps_the_prefix` states `(?<=X)Y` → `X` ++ Y.

Pins (each rejects a plausible wrong rule): `the_ten_pass_through_flags_are_
kept` (the set is exactly `o v c q l n s w x i`; `P`/`E`/`-` are not in it),
`a_dash_pattern_without_a_separator_is_an_option`, `a_dropped_flag_is_not_the_
same_call`, `a_dropped_operand_is_not_the_same_call`,
`the_naive_keep_the_pc_classes_is_not_the_written_table`,
`a_dropped_literal_breaks_the_pattern`,
`an_atomic_group_is_not_a_plain_group_without_the_marker`, plus the witness
`law_at_the_witnesses` (the measured `grep -Pn '\d+'` call and the repaired
`grep -P -- -x` call).

**A REAL DEFECT was found and repaired.** The rebuilt argv dropped the source's
`--` separator, so `grep -P -- -x` emitted `grep -E -x`, which grep reads as an
option: usage error, exit 2, no output — where bash prints `-x` and exits 0
(measured on the compiled C and the generated Perl). The fix keeps the
separator in front of the pattern; two unit tests
(`a_dash_pattern_keeps_the_separator`, `a_separator_is_not_invented`) and the
anchor's `dash_pattern` shape cover it, and the model's A4 plus
`a_dash_pattern_without_a_separator_is_an_option` are the proof.

Mutants: **25/25 RED** (`harness/mut-grep-pcre.py`), each naming an obligation,
none an `E0xxx` — the mode flag, the pass-through set (drop `i`, drop `x`,
admit `P`), the separator (dropped, invented), the operands, the pattern slot,
`pat_slot`, the option test, the fold dropping its first token, the class
tables, the possessive marker, the group prefix/close, a dropped literal, the
escaped literal's backslash, a dropped copied class, a dropped interval, the
two refusal arms, and the lookbehind prefix.

Byte anchor: `harness/anchor-grep-pcre.sh` — **17/17 shapes** plus 2 emission
checks, really executed on the compiled C and the generated Perl against bash
(stdout and exit status): 12 accepted (class escapes, `-o`, `\W`, possessive
`a*+`, atomic `(?>a)b`, `-c`, `-v`, `-i`, `-q`, `--`-separated dash pattern,
`$pat`, a non-matching pattern) and 5 refused (lookbehind under `-o` bare, a
lazy quantifier, a back-reference, `\b`, `-e` multi-pattern). For accepted
shapes the emission's grep flag word carries `E` and no `P`, the pattern slot
carries the translated text and the `--` shape keeps its separator; refused
shapes' C and Perl emissions are byte-identical to the no-transform ones.

**OUT OF MODEL, stated in-file and here:** the PCRE↔ERE *language*
equivalences the table relies on — `[0-9]` ≡ `\d`, `(X)` ≡ `(?>X)`, greedy ≡
possessive, `[[:alnum:]_]` ≡ `\w` under the C locale, and absorbing a fixed
lookbehind prefix changing only the bytes `-o` prints — are claims about a
MATCHER, not about the rewrite. They are bounded here and measured by the
anchor, which runs real `grep -P` and the emitted program on the same inputs.
Also not modelled: the SCANNER (where a class ends, which `(?` form a prefix
is, whether `{` is a quantifier), the constant-map resolution of `$VAR`
patterns, and the insertion point of the `sed` strip stage. Not executed: Go
and Zig (no toolchain on this machine: `go=none zig=none`).

**P12 — `shir_passes` + `counted_*`: obligations examined, firing
checked 2026-10-26.** Each pass below states its Tier-1 obligation as
examined (not proved): the `invariant:` one-liner a future model must
carry, plus the firing signal measured this session. Rule (unchanged):
no model until the invariant is written AND a firing witness exists.

| pass | Tier-1 obligation (examined) | firing signal |
|---|---|---|
| `lifetime` | live-span soundness: every read of `v` lies inside its computed span; the escape bit over-approximates retention (missed escape = aliased buffers) | **PROVED 2026-12-18** (`lifetime.rs`, 73): `lifetime_walk_sound` over the shipped walk, with min/max `touch` (the old insert-only `first` / overwrite `last` could shrink a span; fixed, witness `pre_fix_span_misses_the_elsif_read`); consumption (`use_live`/`escape_required`) and all 13 pins kept; 14 unit tests (new `if_elsif_span_is_not_shrunk`, `arrow_body_after_expr_span`); mutant `escape_or_to_and` red 69v/4e |
| `loop_opt` | hoist preservation: moving the leading maximal pure invariant run to the prologue preserves the iteration trace (leading-run, no-control-escape, invariance gates) | rewrite; 7 unit tests; corpus sweep: TBD (channel: shared A1 pipeline) |
| `numstr` | seeding soundness: the vars × params fixpoint marks exactly the numerically-seeded cells | analysis; 10 unit tests |
| `numeric_observed` | int-homing soundness: a numeric-observed cell is never text-observed (every read reaches output through numeric coercion) | analysis; 11 unit tests |
| `scc` | cluster soundness: the reported SCCs are exactly the call-graph cycles (eligibility fixpoint over mutual recursion) | analysis; 6 unit tests |
| `strip` | strip preservation: removing the stripped nodes preserves the run | rewrite; 1 unit test — **PROVED 2026-11-24** (`strip.rs`, 38): `strip_preserves_run` + `splice_run_agrees`, `strip.rs:38:40` |
| `used_before_decl` | uninit soundness: a flagged read is definitely uninitialized on every path (conservative dataflow) | analysis; 11 unit tests |
| `counted_arith_forinit` | recovery preservation: structured-Arith counted-`while` + trailing `v+=1`/`v++` denotes the same iteration as `ForInit` (`$?`-read veto, no counter write/escape) | rewrite; 6 unit tests; shell-corpus sweep 2026-10-26: 0/563 (frontend-shape CONFIRMED for shell input — shell `[ $i -lt N ]` conds are `test` calls, never `Arith` (only `while ((…))` qualifies; the 2 corpus files with those refuse on body/step gates, correctly); 0/563 isolated AND in-pipeline) |
| `counted_while_forinit` | same for shell `BinOp`/text conds | rewrite; 0/563 isolated AND in-pipeline pre-fix (Arith-wrap defect, witnessed live on 031) — FIXED 2026-10-26: `counter_step` now also accepts `Arith(Bin{Var,+/- ,Num≠0})`, the exact shell lowering of `i=$((i±1))`, mirroring the BinOp arm (same purity, same nonzero gate); 7 new unit tests (failing-first verified); **9/563 fire** (IR-level ForInit gain, all ./fail-green); C backend consumes the ForInit in its standard scoped form |

**P12 — the provable VERDICT analyses.** DONE — proved 2026-10-28
(`escape_classes.rs`, 14 obligations, `f32_narrow.rs`, 10 obligations;
gate-registered `escape_classes.rs:14:40`, `f32_narrow.rs:10:40`, both
with coverage syncs). Of the five "VERDICT analyses" proposed for the P4 treatment, two are
proved here and the other three are recorded as out of Tier 1 (`background_decide` is process/exec, the
standing Tier-3 rule; `sync_ok_loops` criterion 1 is a wall-clock
heuristic and its real obligation is run preservation; `type_query`
needs bash function state at the eval splice point).
`escape_classes`: `local_is_plain`/`local_sound` (Local ⇒ no dynamic-key
mark, no whole-array mark ⇒ a native binding cannot be defeated by an
indexed access), `marked_not_local` + `multi_scope_store` (the verdict
is not vacuous), `pin_acc_ok_matches_consumer` (the model's acceptance
IS `c_backend.rs`'s `Local || (store_ok && Store)`). Seven pins: four
map to the restored escape_classes.rs tests and three stay UNMIRRORED by
design; mutant (dropped multi-scope arm) red at 11/2. Firing measured with
`SH2_DBG_ACC=1` over `--target c` on the 563-file corpus: **1/563**
files (1 candidate line) — narrow by construction (arrays, `local`,
cross-scope names all refuse), so the proof's value is the decision
rule, not coverage.
`f32_narrow`: the exactness-preserving form table (`+0`/`-0`,
`*±1`/`*±0`, `/±1`) and `operand_exact`'s round-trip rule, with the
refusals pinned (`%` never; general `*` of two exact floats refused —
the `4097.0*4097.0` hazard; `16777217`-style int operands refused).
**As of 2026-11-24 the table is a LAW, not pins only** (10 verified;
the 2026-10-28 state was 8, pins alone): `verdict_is_exact` takes the
verdict to the value (`verdict_exact(fv, v)`, "dom = Float && exact ⇒
`f32_exact(v)`"), states the computed value as `bin_val` over `real`,
and closes every one of the four `form_ok` arms, so `combine`'s
`exact = operand_exact(l) && operand_exact(r) && <table>` is a proved
fact for arbitrary exact operands rather than a table nobody checked.
Two IEEE facts are CARRIED as named hypotheses, not smuggled in:
`zero_is_exact` and `negation_is_exact` (rounding commutes with `-`,
needed by `* -1` and `/ -1`); the literal lane is `verdict_exact_lit`
and the literal FOLD is the stated contract `combine_exact_lit`. The
6 of the 7 pins map to restored f32_narrow.rs tests; the round-trip pin
stays UNMIRRORED. The two law symbols are guarded BY NAME in the sync manifest
(`guard law verdict_is_exact`, `guard literal lane verdict_exact_lit`)
plus the premise guard `let exact = operand_exact(l)` in the source.
Mutant kept: dropping the `*` arm from `form_ok` is refuted by
`pin_general_mul_not_form`. New load-bearing mutant: widening
`form_ok`'s `+` arm to EVERY add (`(op == op_add())`) is red at
9 verified / 1 error, on the `assert(is_zero(r))` that extracts the
accepted form's zero — the law, not the pin, is what fails. Firing: the
verdict set is empty on shell input by construction (Python-frontend
consumer) — the proof is for Cython/estree float homing.
Coverage syncs registered for both (`verus-sync-coverage.sh:` model
lists and guard sections extended; baselines committed).

Explicitly not Tier-1 and not attempted: `process_subst` /
`background_decide` (process/exec semantics are Tier-3), `fbdev_gpu*` /
`shir_native_stmt` emitters (no semantics to state preservation
against), `inline_pure_fns` (needs call preservation — Tier-3, see
P4). Firing-channel caveat found during the P10/P11 sweeps: the CLI
passes target `"pl"` for `--target pl`, but the registry gates name
`"perl"` (case-lowering, text-ops-planner, capture-node-fold, …) —
so those gates refuse in the `./fail` perl pipeline and firing must be
measured per accepting target (`--target rs` for case-lowering). No code
changed for this (fleet-wide naming; filed as an observation, not a
fix in this effort).

**P18 — `text_filter_lift`: the static text pipeline.** DONE — proved
(Verus, 30 obligations, 0 errors). `transforms/text_filter_lift.rs` folds a
literal-producer pipeline into one `TextFilter` node. Modelled: the stage
shape (one call, all-literal argv); the producer table (`echo`'s leading
`-e/-n/-E` scan, with the newline flag and the four legal escapes,
`printf`'s single `%`-free format, `seq A B` with positive bounds and
`B >= A`, `cat PATH` with one non-empty, non-dash, `;`-free path); the
filter table (`wc -l|-w|-c` with no operand, `head/tail -N` and `-n N`
with a positive count and no `+`, bare `uniq`, and `cut -d D -f LIST` with
a one-character, non-`;` delimiter and a comma list of positive fields in
either flag order); the op-per-stage law (`filters_of_len` plus
`the_second_stage_is_a_filter`, so a dropped, duplicated or reordered op
is red); and the `;`-encoding guards (a `;` path, a `;` delimiter, an
empty or zero field, a range and a multi-character delimiter all refuse).
Refusals pinned: an interpreter stage, `tee`, multi-file `head`, `tail
-f`, `tail -n +M`, `head -c`, `cut -c`, `wc -L` and the operand form,
`uniq -c`, `cat` with no operand, a one-stage pipeline, a dynamic word and
a two-statement stage. Out of model, stated in-file and here: the node
renderer's A1 (the producer bytes, the filter outputs, `cat`'s read-error
text), the `format!` spelling of the op string, `parse::<i64>` overflow,
and the statement walk. Mutants: `harness/mut-text-filter-lift.py`,
**28/28 red**, each naming an obligation (`pin_*`,
`the_second_stage_is_a_filter`, `filters_of_len`), none `E0xxx`.
Anchored: `harness/anchor-text-filter-lift.sh`, **24/24** shapes (9
accepted, 15 refused), each compiled and run against bash in the same
fixture; accepted is measured as a CHANGED emission over the `text-ops`
baseline and refused as byte-identity. Go and Zig were not executed
(`go=none zig=none`).

**P19 — the first two verdict/value transforms move from Isabelle-only to
gated Verus models.** `arith_identity` and `div_mod_pow2` were the two
easiest of the six documented exceptions: both had Isabelle theories, but
the audit could only verify that the theory FILE existed and declared the
right session name, so neither was derived from a checked proof object of
its own semantics.

This environment has no Isabelle binary (and the distribution mirrors —
TUM and the three known mirrors — are unreachable from the host: TUM stalls
at zero bytes, the mirrors answer 404/timeout), so no new Isabelle text
could be machine-checked here. Rather than write uncheckable Isabelle or
relabel the exceptions, the two obligations were stated and discharged in
Verus, the prover this tree already gates:

- `arith_identity.rs` (19 obligations). The rule TABLE as registered —
  `x - 0`, `x * 1`, `1 * x`, `x / 1`, `0 / positive-literal`, plus
  `x + 0` / `0 + x` only under `int_domain()` — is modelled as
  `simplify`, and `the_registered_rewrite_is_sound` proves for every
  store and tree that evaluation is preserved as an `Option` (so a
  divide-by-zero stays a divide-by-zero). The refusal half is pinned by
  refutation, and the `+ 0` gate is proved load-bearing in both
  directions (`full = true` folds, `full = false` does not).
- `div_mod_pow2.rs` (32 obligations). The pass rewrites nothing, so its
  obligations are the verdict's: `firing_guard` (fire => non-negative
  dividend), `pow2_is_a_shift` (the bit test => `n == 2^k`, `1 <= k <= 30`,
  by halving induction) and the shift/mask laws for every `u64` operand,
  combined in `the_annotation_is_exact`. The refusals are pinned and the
  truncating-vs-flooring divergence recorded.

Registration is the audit's own derivation, not a note: both names left
`%ISABELLE`, both entered `%COVER` (so `modelled` comes from the model
file existing at the mapped path), both carry a `VERUS.md` row, and
`harness/verus-gate.sh` asserts the EXACT obligation counts 19 and 32, so a
weakened model fails the gate even when Verus exits 0. Negative control: removing
`proofs/verus/arith_identity.rs` makes the audit NAME the transform and
FAIL — `cover map: arith_identity -> proofs/verus/arith_identity.rs (no
such model)`, `stale rows 1`, exit 1 — and the gate fail on the missing
file; the audit returned to `unexplained 0, unclassified 0, stale rows 0,
contradictions 0` after restoring it. (The `%COVER` entry, not the row, is
what derives `modelled`, which is why deleting the row alone stays green:
the row is documentation, the cover map is the derivation.)

What is deliberately NOT claimed, and is written in each model's header:
the consumer's emission for `div_mod_pow2`. The module records that the
verdict has no consumer in this tree, so a law about a backend's printed
`>>`/`&` would be an obligation about code that is not here — out of scope,
named, and not faked. The arithmetic such a consumer would need is what
`the_annotation_is_exact` states and proves on the target word. The Isabelle
development `proofs/DivModPow2/DivModPow2.thy` still carries its own
bit-level treatment; it could not be rebuilt here (no Isabelle binary,
mirrors unreachable), so it is corroboration, not the proof of record.

Mutant sweep — every model change that weakens or
strengthens a proved claim goes RED: `arith_identity` (5/5: drop the
positive-divisor guard, ungate `+ 0`, add `x * 0`, add `x / 0 -> x`, make
`0 + x` return `x`; 1-4 by the refusal pins, the last by the soundness
theorem at 18/1) and `div_mod_pow2` (drop the halving step 31/1, remove
`n > 1` from the divisor test, and tighten the shift bound to `k <= 29`
31/1 — the last shows the proved `k <= 30` is tight). No
transform code was changed; a proof attempt found no bug.

**P20 — `for_recovery`: the last transform without a Verus model, and two
real defects found in it (closed in P23).** The pass rewrites `i = a; while
(i <op> b) { B; i = i + 1 }` into `For { var: i, iter: Range { start: a,
end: hi } }` with the ascending `end` table `Lt -> checked_sub(b, 1)`,
`Le -> b`, refusing every other comparison and an empty range.

- `for_recovery.rs` (22 obligations). The accepted ASCENDING shapes are
  proved to preserve the counter trace and the trip count
  (`lt_`/`le_recovery_preserves_the_trace`, and again through `fires`,
  which mirrors `try_convert_at`'s guard order: tail-is-increment, body
  scan, post-loop scan, the preceding `i = literal`, then the table). The
  escape guard is proved load-bearing in general (`while_final_lt`: the
  `while` leaves the counter AT the bound, the `For` at its last iterated
  value) rather than by example, and every structural refusal plus the
  whole `end` table is pinned (`the_structural_guards_refuse`,
  `the_table_refuses_what_it_cannot_express`).

The attempt FOUND four divergences. Three were defects in the pass; P23
closes them in `transforms/for_recovery.rs` and pins each as a refusal in
`proofs/verus/for_recovery.rs` (22 obligations still, 0 errors):

1. **Descending loops were reversed.** `(Gt, -1)` and `(Ge, -1)` were
   accepted and the bounds normalised to `lo <= hi`, so the `For` ran
   ascending while the `while` ran descending. The pass now accepts only
   ascending comparisons; `descending_is_refused` proves
   `decide(Gt, -1, a, b) == None` and `decide(Ge, -1, a, b) == None`
   (and the same through `fires`) for every `a`, `b`.
2. **`continue` was invisible to the guard.** The body scan walks
   expressions only, and `IrStmt::Continue` has none, so a body containing
   `continue` was accepted; in the `while` it skips the trailing increment
   (the counter stalls), in the `For` it advances. The pass now runs
   `stmt_has_continue` over the body and refuses the loop;
   `fires` consults `continue_in_body`, and
   `the_continue_guard_refuses_the_stalling_body` proves the refusal while
   keeping the stalling `while` trace to show what the guard prevents.
3. **Both `i64` corners of the `end` table wrapped.** The table computed
   `b ± 1` with no checked op, so an EMPTY `Gt`/`Lt` while became a huge
   range. The pass now refuses descending comparisons and computes `Lt`
   with `checked_sub(1)`; `the_gt_corner_is_refused` and
   `the_lt_corner_is_refused` prove `end_of`/`decide` return `None` at
   `i64_max`/`i64_min` and the while trace is empty.
4. The post-loop value divergence (why the escape scan exists) — guarded,
   so not a defect; proved generally rather than as an instance.

Out of scope, named: the RENDERERS that print `For`/`Range` (the laws are
about the IR and the trace a consumer must reproduce), and the fact that
the pass is DORMANT on shell input — the audit's own front-end note says
the parser wraps the lowered comparison operands in `Arith`, so
`loop_cond`'s `Var/Int` match never sees them. That is a reachability fact
about the parser, measured in this tree, not a law the model can state;
the laws hold for the IR shapes `fires` describes.

Mutant sweep, all RED: the `Lt` arm returning `b` instead of `b-1`
(expression simplifies to false), dropping the empty-range refusal, dropping
the post-loop scan from `fires`, and dropping the `continue` check. Negative control: removing
the model makes the audit print
`cover map: for_recovery -> proofs/verus/for_recovery.rs (no such model)`
under `unexplained 1` and exit 1; restoring it is green.

**P21 — `bigint_range`: the last Isabelle-only entry becomes a Verus model, and
two operator tables are pinned as unsound without their guards.** The pass does
not rewrite: it REFINES, reporting per-name intervals over the unbounded
integers that a consumer reads to pick a representation. So the law owed is
SOUNDNESS of the reported interval, and that is what `range_sound` states and
Verus discharges for the analysis's own tree (point, var, `+`, `-`, `*`, `%`,
`//`, `**`, unary `-`, comparison, conditional with the `bhull` join).

- `bigint_range.rs` (48 obligations). The bridge from the code's shape to the
  laws is the floor-division characterisation on a positive divisor:
  `tdiv`/`tmod` plus the sign adjustment of `floor_div`/`floor_mod` give
  exactly the mathematical floor quotient and residue (`x == b*q + r`,
  `0 <= r < b`, and the residue IS the Euclidean `x % b`), which is where
  Python's floor semantics and Verus's Euclidean `%` are reconciled. On top of
  that: `fdiv_mono_x` (monotone in the dividend), `fdiv_mono_b` (monotone in
  the divisor in the direction its sign dictates, via the sign-directed form
  `fdiv(x,b) == -((-x-1)/b)-1` for `b > 0`, `x <= 0`), `mul_sound` (the four
  corner products bound every product in the rectangle), the `%` sign rules
  (`[0, r1-1]` for a positive divisor, `[r0+1, 0]` for a negative one) and
  `div_corner_sound` (the `//` four-corner table is sound exactly under the
  guard `r0 > 0`). Refusals are pinned as `None` theorems (`/`, bitwise,
  `x % 0`, a divisor range straddling 0, a non-positive `//` divisor, `**`
  non-point/oversized/negative exponent) beside the accepted rows of the same
  table, so each refusal is shown to exclude only what it names.

What the attempt FOUND, recorded as counterexample theorems (not closed, not
weakened, the analysis untouched):

1. **A `//` corner table is unsound at the pole.** Over `x = -6`, `b` in
   `[-4, 1]` the corners give `max 1`, but `-6 // -1 = 6`. The `r0 > 0` guard is
   load-bearing, and `div_corner_sound` proves the guarded table sound.
2. **A `%` corner table is unsound even for negative divisors.** Over `x = -8`,
   `b` in `[-6, -4]` the corners give `[-2, 0]`, but `-8 % -5 = -3`. That is why
   the `%` arm uses sign rules, whose soundness is proved.
3. **The `//` guard is conservative in the negative half.** An exhaustive probe
   (`l0,l1` in `[-8,8]`, `r0,r1` in `[-6,6]`, wholly negative divisor
   intervals) finds NO corner counterexample, yet the analysis refuses every
   such range: precision loss, not unsoundness.
4. **`%`'s sign rule is an over-approximation.** `[-5,3] % [2,9]` is reported
   `[0,8]` while the largest reachable residue is `3`; a consumer must not read
   a reported interval as exact.

Out of scope, named in the model header: the Isabelle theory
(`proofs/BigIntRange/BigIntRange.thy` — no binary, mirrors unreachable; it is a
cross-check, NOT the theorem of record), the `**` digit-length caps and the
`Index`/`sizeof`/float-cast refusals (they only refuse more, so they cannot
falsify `range_sound`), the whole-program widening fixpoint (the model proves
the per-node table against a sound incoming environment, which is the
consumer-facing contract), and i64/u64 selection/rendering.

Mutants: the `%` positive-divisor rule tightened to `[0, r1-2]`, the `//` guard
widened to `r0 >= 0`, the `*` hull replaced by the two diagonal products, and
`mul_sound`'s corner bound narrowed to the `l0*r0`/`l1*r1` pair — each goes RED
on the operator it names. Negative control: removing
`proofs/verus/bigint_range.rs` makes the audit print
`cover map: bigint_range -> proofs/verus/bigint_range.rs (no such model)` under
`unexplained 1` and exit 1, naming the transform; restoring it is green.

**P22 — `maskable`: the threshold arithmetic becomes a model on the analysis's own
tree, and the widths are proved rather than assumed.** The pass asks one question —
"under this bound, is this dividend a nonneg i64, so masking/shifting is exact?" —
so the law owed is that question, stated over `E`/`ev` (the i128 reading with the
truncating `/`,`%` the analysis computes), `const_value`/`fold` and the
`linear_parts` shape table, not over a transcription of the walk.

- `maskable.rs` (89 obligations). The old model proved the four threshold formulas
  against oracle-classified shapes; this one keeps those obligations and adds the
  semantic layer they presuppose: `fold_ev` (folding preserves evaluation),
  `const_ev`, and — the piece the fold itself cannot give — `no_overflow`, which
  conjoins `const_value (fold e) = Some v ⇒ fits v` over every child, because the
  fold recombines constants it never re-checks. On top of that the linear/square
  steps (`lin_step`, `sq_step`), the nested-mod join (`jmin_left`,
  `jmin_right`, `mod_bounds`, `trunc_mod_bounds`) and the width law:
  `is_pow2_lit d ⇒ d = 2^k with k <= 62` (`pow2_has_a_shift`, a halving induction
  that `2^63 > i64::MAX` rules out) and, at that k, `x % 2^k == x & (2^k - 1)` and
  `x / 2^k == x >> k` for every `x` (`mask_is_modulo`, `shift_is_division`,
  `the_mask_arithmetic_is_exact`, `every_accepted_divisor_has_a_shift`) — the
  bit-vector technique already proved in `div_mod_pow2.rs`, so no width claim is
  assumed anywhere.
- Refusals are pinned as `None`/reject theorems beside the accepted rows of the
  same table (non-positive divisor, `init_ge_zero` false, foreign var, negative
  coefficient, negative constant, nested `/`, cubic, dynamic-divisor `%`), with
  `the_table_accepts_the_shapes_it_should` proving the accepted side, so each
  refusal is shown to exclude only what it names.
- Three divergences are counterexample theorems, source untouched: the shared
  threshold table accepts a **non-power-of-two** divisor (`3 & 2 = 2` where
  `3 % 3 = 0`), so the pow2 gate really is the caller's; a **wrapping constant**
  (`i64::MAX * 2`) is accepted as an unconstrained `INF` because `const_value` has
  no i64 range check, while its machine value is `-2`; and the **fold manufactures**
  an out-of-range literal (`(5 % 8) + i64::MAX` folds to `9223372036854775812`,
  above `i64::MAX`), which is exactly why `no_overflow` has to re-check the
  recombined parent.

The **arbitrary-tree consumer law** is CLOSED (P23): `counter_shape_bounds`
is the case analysis over `e`'s constructor (each accepted linear/square
shape maps to `lin_step`/`sq_step`; `Var` is bounded by `maxi <= i64max`),
`skel_bounds` discharges the `const_value`/`counter_shape` branches through
`fold_ev`/`const_ev`, and `threshold_bounds` recurses on the nested mod
dividend through `jmin_some`, proving
`mask_threshold(e, d, lo_ok, lt) == Some(t)` under the bound/range/
`no_overflow`/literals hypotheses gives `0 <= ev(e, i) <= i64max` for every
tree. The match-arm datatype equalities are asserted explicitly before each
recursive `ev` unfolding; no shape is assumed.

Out of scope, named in the model header: the accumulator rule, and the
caller-side pow2/i64 gates.

Mutants: `lin_t` accepting a negative coefficient (88 verified / 1 error — the
negative-coefficient refusal goes red), `jmin` taking the max instead of the min
(87/2), and the square arm's `lt` bracket collapsed onto the `le` one (87/2 — the
accepted-square row and the new square bound go red). Each restored, re-checked at 89/0. Negative
control: removing `proofs/verus/maskable.rs` makes the audit print
`cover map: maskable -> proofs/verus/maskable.rs (no such model)` under
`unexplained 1` and exit 1; restoring it is green.

**P23 — `process_subst`: the fd-routing decision tree becomes a model, with process-out and status divergences pinned.** The pass materializes `<(P)` / `>(P)` as temp files because POSIX targets have no `/dev/fd/N` process substitution; the law owed is that every consumer/producer sees the bytes the routing promises, the temp is removed, and the refusals/ordering are load-bearing. The existing model covered only PIn exec-arg (6 obligations); this extends it to the transform's own routing decision tree, still in the conditional (NOT Tier 1) file-store/status rung.

- `process_subst.rs` (32 obligations). The semantic tree is `Mode × Consumer × stdin_only × SpecKind` dispatched by `lower(...)` through `route(...)`: `PIn`/`POut` × `Arg`/`StdinOnly`/`Retarget`/`PipeStage`/`CallForm`. The four non-CallForm PIn routes have identical file-store/output/status programs, so they collapse into one `lower_pin_seq` shape plus `dispatch_pin_seq_routes`; all POut routes collapse into one `lower_pout_seq` shape plus `dispatch_pout_all_routes`. `CallForm` PIn remains genuinely distinct (`and(exec, rm)` preserves exec failure status). For every PIn routing the consumer receives exactly the producer's bytes and the temp is removed (`process_in_preserves_consumer_input`, `process_in_removes_temp`), with the CallForm exec-failure residue tradeoff pinned separately. For every POut routing the producer reads exactly the consumer's bytes after the consumer and the temp is removed (`process_out_preserves_producer_input`, `process_out_removes_temp`). `pin_seq_preserves_other`/`pout_seq_preserves_other` pin that unrelated temp paths are untouched.
- Refusals/guards are pinned as the decision predicates: `plain_mode_is_not_materialized`, `process_mode_needs_ok`, `only_process_modes_materialize`, and `stdin_only_table_is_exact` (`mapfile`/`readarray` only; `cat`/`tee`/`grep` refused). The dispatch table is pinned by `dispatch_pin_seq_routes`, `dispatch_pin_call`, and `dispatch_pout_all_routes`, including the POut+stdin_only fallthrough.
- Divergences/counterexamples (source untouched): `rm_clobbers_status_pin_seq`/`rm_clobbers_status_pout_seq` prove plain-sequence lowerings end in rm's status 0, so a failing exec status is lost — the header's accepted caveat, made a theorem. `and_preserves_failure_status` pins the intentional exception: the CallForm PIn-only `and(exec, rm)` preserves a failing exec status, at the cost of leaving the temp on failure (`pin_call_residue_on_failure`). `process_out_before_consumer_is_wrong` and `process_in_after_consumer_is_wrong` are ordering counterexamples (wrong order yields empty reads). `inverted_pair_is_empty` is the negative control for the fd/mode inversion the tests pin.
- Out of scope, named: real-time producer/consumer concurrency (the temp-file model is the fully-read-after-write approximation the pass assumes), path/word quoting and renderer emission, the parse-back of producer shell text beyond the refusal surface, and nested process substitution inside a producer (modelled as producer bytes; the recursive `materialize()` preserves the same contract). The model remains conditional/NOT Tier 1 because it states denotation through `prun`.

Mutants were run red then restored on the pre-collapse per-shape model (PIn Read/Fill swap, POut ReadProd/WriteTmp swap, `Rm` keeps status; each caught by the corresponding output/status theorem). The collapsed shapes were re-checked too: swapping `Fill`/`Read` in `lower_pin_seq` and `WriteTmp`/`ReadProd` in `lower_pout_seq` each go red at 31 verified/1 error on the matching output/producer-bytes postcondition, then restore to 32/0. Negative control: removing `proofs/verus/process_subst.rs` makes the audit report the COVER-map binding as unexplained / missing-model stale and exit 1; restoring it is green.
