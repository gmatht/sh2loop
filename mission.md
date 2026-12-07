# Mission — prove the remaining sh2perl correctness beyond the 29 scoped/vetted targets

## End state
Return a single ranked, mission-formatted prompt (not a numbered steps list, not a status report) whose end state is: a ranked top tier of sh2perl correctness-prove targets beyond the 29 scoped/vetted ones, each item carrying:
(a) the source pass to prove,
(b) the theorem shape,
(c) a one-line "why it is worth doing",
(d) how it registers (gate entry in harness/verus-gate.sh, `<file>_sync.txt` manifest, `sh2perl/proofs/verus/pin_specs/<file>.json`) so a gated run adds its verified count / 0 errors to the MODELS totals exactly as status_reads and shir_native_perl_emit did.

## First obstacle
Cluster G* in proofs/verus/shir_native_perl_emit.rs is proven and gated as a proof, but its gate entry, sync manifest, and pin spec are not yet registered in the pass totals, so it would come out of the audited inventory as a hole. It must be registered first. The natural next $?-crossing proof is the Perl emitter: for every native shell pipeline, after emit(), the Perl program's final exit status equals the shell's $?; six laws shape it — perl_literal_roundtrip, every_char_roundtrips, argv_prelude_law, decode_table_preserves_perl, refusal_is_conservative, code_is_emitted_verbatim.

## Ranked targets (order matters; dependency order after cluster G*)
1. **`proofs/verus/shir_native_perl_emit.rs` — cluster G*** (QUOTING law). The natural next $?-crossing proof: for every native shell pipeline, after emit(), the Perl program's final exit status equals the shell's $?.
   - (a) Source pass: the two-sided emit/parse fold of src/transforms/shir_native_stmt.rs — perl_quote -> pq_char/pq_body, the @ARGV prelude, and fold_dec print-prefix table, parsed by pdq_until/perl_dec (an undefined escape is the character itself).
   - (b) Theorem shape: six laws — perl_literal_roundtrip, every_char_roundtrips, argv_prelude_law, decode_table_preserves_perl, refusal_is_conservative, code_is_emitted_verbatim.
   - (c) Why: it is the missing post-exit fact on the native Perl emitter path, and closing it makes the native pipeline's status contract whole.
   - (d) Registration: gate entry shir_native_perl_emit.rs:16:40 (already at harness/verus-gate.sh line 872); sync manifest sh2perl/proofs/verus/shir_native_perl_emit_sync.txt with source sha 3b243603f88f and proof sha 5b837fdbaed4; pin specs sh2perl/proofs/verus/pin_specs/shir_native_perl_emit.json for pin_first_argument_is_first and pin_unknown_escape_is_refused.

2. **`proofs/verus/uae_terminators.rs`** — the OTHER four laws of unreachable_after_exit alongside status_reads.
   - (a) Source pass: the unreachable_after_exit fold's post-exit facts in src/transforms/unreachable_after_exit.rs — a die/exit cannot be reached after a terminating command.
   - (b) Theorem shape: each of the four laws states the exact status/value and $? lockstep.
   - (c) Why: it completes the post-exit reasoning that the native statement pass relies on.
   - (d) Registration: gate entry uae_terminators.rs:31:40, sync manifest uae_terminators_sync.txt, pin spec for the unit-test pins.

3. `proofs/verus/shir_native_status_folds.rs` — status-fold law (cluster G).
   - (a) Source pass: the status-fold transform in src/transforms/shir_native_stmt.rs folding $? through nested calls.
   - (b) Theorem shape: for every statement list, fold(status, calls) preserves the emitted status and the $? reading of the shell stage.
   - (c) Why: it removes the remaining status-fold ambiguity in the native status chain.
   - (d) Registration: gate entry shir_native_status_folds.rs:<expected>, sync manifest shir_native_status_folds_sync.txt, pin spec sh2perl/proofs/verus/pin_specs/shir_native_status_folds.json.

4. `proofs/verus/shir_native_chain.rs` — chain-stitching law (18 verified as a proof).
   - (a) Source pass: the chain transform in src/transforms/shir_native_stmt.rs for &&/|| pipelines.
   - (b) Theorem shape: for every command chain, the folded If-structure yields the same status and the same executed-command sequence as bash.
   - (c) Why: it stitches consecutive native chains so later passes see one unbroken chain.
   - (d) Registration: gate entry shir_native_chain.rs:18:40, sync manifest shir_native_chain_sync.txt, pin spec for the chain pins.

5. `proofs/verus/shir_native_echo.rs` — echo-as-output node law (31 verified as a proof).
   - (a) Source pass: the echo fold in src/transforms/shir_native_stmt.rs that turns echo WORD... into IrStmt::Output.
   - (b) Theorem shape: for every echo of literal words, the folded Output node emits exactly the same bytes and the same exit status as bash.
   - (c) Why: it fixes the echo-as-output-node law that the native echo pass uses.
   - (d) Registration: gate entry shir_native_echo.rs:26:40, sync manifest shir_native_echo_sync.txt, pin spec for the echo pins.

6. `proofs/verus/shir_native_cond.rs` — cond lowering law.
   - (a) Source pass: the cond lower in src/transforms/shir_native_stmt.rs that rewrites cond to if/else.
   - (b) Theorem shape: for every cond, the folded if/else evaluates the same condition and yields the same status and branch outcome.
   - (c) Why: it proves the cond-lowering transformation preserves the native control-flow invariants.
   - (d) Registration: gate entry shir_native_cond.rs:10:40, sync manifest shir_native_cond_sync.txt, pin spec for the cond pins.

7. `proofs/verus/shir_native_redirect.rs` — redirect law.
   - (a) Source pass: the redirect fold in src/transforms/shir_native_stmt.rs for >/>> and pipe status flow.
   - (b) Theorem shape: for every redirect, the folded form preserves the same status and the same observable file/stdin/stdout effects.
   - (c) Why: it guarantees redirect placement preserves the pipeline's I/O contract.
   - (d) Registration: gate entry shir_native_redirect.rs:21:40, sync manifest shir_native_redirect_sync.txt, pin spec for the redirect pins.

8. `proofs/verus/shir_native_quoting.rs` — quoting law.
   - (a) Source pass: the plain-quoting fold in src/transforms/shir_native_stmt.rs for unquoted text.
   - (b) Theorem shape: for every unquoted word, the folded output reproduces the exact bytes the shell would pass.
   - (c) Why: it confirms quoting passes through native pipelines without corrupting word boundaries.
   - (d) Registration: gate entry shir_native_quoting.rs:19:40, sync manifest shir_native_quoting_sync.txt, pin spec for the quoting pins.

9. `proofs/verus/shir_native_herestring.rs` — herestring law.
   - (a) Source pass: the herestring fold in src/transforms/shir_native_stmt.rs for <<<.
   - (b) Theorem shape: for every <<<, the folded form passes exactly the same stdin content to the target command as bash.
   - (c) Why: it proves herestring expansion preserves the exact input fed to the target command.
   - (d) Registration: gate entry shir_native_herestring.rs:20:40, sync manifest shir_native_herestring_sync.txt, pin spec for the herestring pins.

10. `proofs/verus/shir_native_files_invariant.rs` — files-invariant law.
   - (a) Source pass: the transform that records file writes and substitutes cat P with the recorded content.
   - (b) Theorem shape: files_sound_on_truncating_programs — the record map equals disk at every path, with trunc/append divergence load-bearing.
   - (c) Why: it locks the native file-expansion invariant against accidental grafting of unrelated files.
   - (d) Registration: gate entry shir_native_files_invariant.rs:28:40, sync manifest shir_native_files_invariant_sync.txt, pin spec for the files pins.

11. `proofs/verus/shir_native_test_render.rs` — test-render law.
   - (a) Source pass: the test-render fold in src/transforms/shir_native_stmt.rs for [[ ]] test commands.
   - (b) Theorem shape: for every [[ ]], the folded rendering preserves exit status and the same boolean outcome.
   - (c) Why: it proves the test-render pass does not reorder or drop the tests it is asked to render.
   - (d) Registration: gate entry shir_native_test_render.rs:15:40, sync manifest shir_native_test_render_sync.txt, pin spec for the test-render pins.

12. `proofs/verus/shir_native_while_multi.rs` — while-multi law.
   - (a) Source pass: the while-multi fold in src/transforms/shir_native_stmt.rs that restructures while { echo LIT; test COND } do BODY.
   - (b) Theorem shape: for every multi-cond while, the folded loop yields the same iteration sequence, final status, and break semantics as bash.
   - (c) Why: it handles multi-statement while loops in the native lowering, keeping each statement within its own block.
   - (d) Registration: gate entry shir_native_while_multi.rs:9:40, sync manifest shir_native_while_multi_sync.txt, pin spec for the while pins.

13. `proofs/verus/shir_native_find_ls.rs` — find-ls law.
   - (a) Source pass: the native pipeline fold for find/ls commands.
   - (b) Theorem shape: for every find/ls pipeline, the folded native pipeline emits the same output, status, and error behavior.
   - (c) Why: it proves the native find-ls emulation preserves the exact sorted output order the caller depends on.
   - (d) Registration: gate entry shir_native_find_ls.rs:18:40, sync manifest shir_native_find_ls_sync.txt, pin spec for the pipeline pins.

14. `proofs/verus/shir_native_constant_pipeline.rs` — constant-pipeline law.
   - (a) Source pass: the constant pipeline fold in src/transforms/shir_native_stmt.rs.
   - (b) Theorem shape: for every all-constant pipeline, the folded form is pure in-Perl and emits the same output, status, and error behavior.
   - (c) Why: it proves constant-folding of whole native pipelines does not weaken their runtime behaviour.
   - (d) Registration: gate entry shir_native_constant_pipeline.rs:16:40, sync manifest shir_native_constant_pipeline_sync.txt, pin spec for the pipeline pins.

15. `proofs/verus/shir_native_command_v.rs` — command-v law.
   - (a) Source pass: the command-v fold in src/transforms/shir_native_stmt.rs for command -v.
   - (b) Theorem shape: for every command -v, the folded form returns the same status and the same path string as bash.
   - (c) Why: it proves the command -v emulation returns the correct resolved path without side effects.
   - (d) Registration: gate entry shir_native_command_v.rs:19:40, sync manifest shir_native_command_v_sync.txt, pin spec for the command-v pins.

16. `proofs/verus/shir_native_command_noop_cond.rs` — command-noop-cond law.
   - (a) Source pass: the no-op condition fold in src/transforms/shir_native_stmt.rs for ! command conditions.
   - (b) Theorem shape: for every ! command condition, the folded form preserves the exact status and control flow.
   - (c) Why: it proves a no-op command inside a conditional keeps the original exit status while emitting no code.
   - (d) Registration: gate entry shir_native_command_noop_cond.rs:25:40, sync manifest shir_native_command_noop_cond_sync.txt, pin spec for the noop-cond pins.

17. `proofs/verus/shir_native_f1.rs` — f1 law.
   - (a) Source pass: the f1 cluster analysis in src/shir_passes/f1.rs and its render consumer.
   - (b) Theorem shape: for every statement the f1 verdict marks pure/readable, the native renderer emits the same status and the same behavior as bash.
   - (c) Why: it proves the f1 emulation remains faithful to the real f1 argument handling.
   - (d) Registration: gate entry shir_native_f1.rs:74:40, sync manifest shir_native_f1_sync.txt, pin spec for the f1 pins.

18. `proofs/verus/perl_str_escape.rs` — perl-str-escape law.
   - (a) Source pass: Render::perl_str in src/perl_backend.rs, the one funnel every literal Str passes into a Perl double-quoted context.
   - (b) Theorem shape: for every string, perl_str is injection-free and its double-quote round trip reproduces the exact input.
   - (c) Why: it proves Perl string escaping inside the emitter is conservative and never mangles shell metacharacters.
   - (d) Registration: gate entry perl_str_escape.rs:17:40, sync manifest perl_str_escape_sync.txt, pin spec for the escaper pins.

19. `proofs/verus/word_boundary.rs` — word-boundary law.
   - (a) Source pass: the parser words in src/parser/words.rs — starts_word, merge_contiguous_quoted_fragments, the combine loop.
   - (b) Theorem shape: for every command, the parser yields the same word count and byte value as bash: glued_is_one_word, spaced_is_two_words, the_argument_vectors_differ.
   - (c) Why: it proves the final word-boundary law closes the last spacing ambiguity in the native output.
   - (d) Registration: gate entry word_boundary.rs:14:40, sync manifest word_boundary_sync.txt, pin spec for the boundary pins.

## doneWhen (observable end state)
A single ranked mission-formatted prompt is returned that states:
(1) the end state above — ranked top tier, each target carrying (a) source pass, (b) theorem shape, (c) one-line "why", (d) gate entry + `<file>_sync.txt` + `pin_specs/<file>.json`;
(2) the first obstacle — cluster G* in proofs/verus/shir_native_perl_emit.rs is proven, gated, and regless/unreglisted; it is the next $?-crossing proof, with its six-law theorem shape and registration (gate entry shir_native_perl_emit.rs:16:40, source sha 3b243603f88f, proof sha 5b837fdbaed4, pin specs pin_first_argument_is_first and pin_unknown_escape_is_refused);
(3) the 17 remaining targets in dependency order, each carrying (a)-(d) as specified;
(4) an observable doneWhen — a single ranked, mission-formatted prompt with all 17 targets carrying (a)-(d), cluster G* first.

This prompt is the one deliverable. No target is started, no file edits beyond the prompt, no builds, no terminal input, no background processes in this pass.
