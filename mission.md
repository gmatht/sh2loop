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
   - (d) Registration: gate entry shir_native_perl_emit.rs:35:40; sync manifest sh2perl/proofs/verus/shir_native_perl_emit_sync.txt with source sha shir_native_stmt=a83ae74d3e4c and proof sha 8e7aa717ad37; pin spec sh2perl/proofs/verus/pin_specs/shir_native_perl_emit.json for pin_first_argument_is_first, pin_unknown_escape_is_refused, pin_dollar_question_word_stays_literal, pin_ne_blank_lines_are_printed, pin_ne_non_chomp_keeps_newline, pin_ne_prefix_dollar_refused, pin_ne_bad_suffix_refused

2. **`proofs/verus/uae_terminators.rs`** — the OTHER four laws of unreachable_after_exit alongside status_reads.
   - (a) Source pass: the unreachable_after_exit fold's post-exit facts in src/transforms/unreachable_after_exit.rs — a die/exit cannot be reached after a terminating command.
   - (b) Theorem shape: each of the four laws states the exact status/value and $? lockstep.
   - (c) Why: it completes the post-exit reasoning that the native statement pass relies on.
   - (d) Registration: gate entry uae_terminators.rs:33:40; sync manifest sh2perl/proofs/verus/uae_terminators_sync.txt with source sha shir=49eba27daf49 transforms/unreachable_after_exit=d7eb47180cc6 and proof sha 58e376a31ad2; pin spec sh2perl/proofs/verus/pin_specs/uae_terminators.json for pin_trunc_shapes, pin_escapable_loop_keeps_the_tail, pin_case_break_escapes, pin_nested_break_does_not_escape, pin_break_call_escapes, pin_break_stops_the_list, pin_continue_stops_the_list, pin_conditional_exit_does_not_deaden, pin_case_exit_may_not_fire, pin_escapable_forinit_keeps_the_tail, pin_trunc_forinit, pin_top_level_return_keeps_the_tail

3. `proofs/verus/shir_native_status_folds.rs` — status-fold law (cluster G).
   - (a) Source pass: the status-fold transform in src/transforms/shir_native_stmt.rs folding $? through nested calls.
   - (b) Theorem shape: for every statement list, fold(status, calls) preserves the emitted status and the $? reading of the shell stage.
   - (c) Why: it removes the remaining status-fold ambiguity in the native status chain.
   - (d) Registration: gate entry shir_native_status_folds.rs:72:40; sync manifest sh2perl/proofs/verus/shir_native_status_folds_sync.txt with source sha shir_native_stmt=a83ae74d3e4c and proof sha 1c3748499e3a; pin spec sh2perl/proofs/verus/pin_specs/shir_native_status_folds.json for pin_bash_script_args, pin_declare_lower, pin_declare_upper, pin_declare_upper_then_lower_diverges, pin_echo_words_untouched, pin_let_const, pin_let_from_var_mul, pin_let_plus_eq, pin_let_zero_status_is_one_in_bash, pin_other_signals_are_a_noop, pin_perl_e_argv, pin_perl_ne_prefix, pin_rm_f_without_r_refused, pin_rm_r_missing_diverges, pin_rm_rf_directory, pin_subshell_false_diverges, pin_subshell_true, pin_trap_echo_handler, pin_trap_exit_is_dropped, pin_trap_unknown_part_refused, pin_typeset_join, pin_sort_ascending_and_reverse, pin_sort_drops_nothing

4. `proofs/verus/shir_native_chain.rs` — chain-stitching law (18 verified as a proof).
   - (a) Source pass: the chain transform in src/transforms/shir_native_stmt.rs for &&/|| pipelines.
   - (b) Theorem shape: for every command chain, the folded If-structure yields the same status and the same executed-command sequence as bash.
   - (c) Why: it stitches consecutive native chains so later passes see one unbroken chain.
   - (d) Registration: gate entry shir_native_chain.rs:21:40; sync manifest sh2perl/proofs/verus/shir_native_chain_sync.txt with source sha shir_native_stmt=a83ae74d3e4c and proof sha 35b255040520; no pin spec (pins: pin_cd_is_not_chain_native, pin_fallible_then_diverges, pin_mixed_and_or_refused, pin_no_else_keeps_condition_status, pin_pure_bool_lead_refused)

5. `proofs/verus/shir_native_echo.rs` — echo-as-output node law (31 verified as a proof).
   - (a) Source pass: the echo fold in src/transforms/shir_native_stmt.rs that turns echo WORD... into IrStmt::Output.
   - (b) Theorem shape: for every echo of literal words, the folded Output node emits exactly the same bytes and the same exit status as bash.
   - (c) Why: it fixes the echo-as-output-node law that the native echo pass uses.
   - (d) Registration: gate entry shir_native_echo.rs:26:40; sync manifest sh2perl/proofs/verus/shir_native_echo_sync.txt with source sha shir_native_stmt=a83ae74d3e4c and proof sha 8e189ebe723f; pin spec sh2perl/proofs/verus/pin_specs/shir_native_echo.json for pin_n_clears_the_newline, pin_e_decodes_escapes, pin_upper_e_keeps_escapes_literal, pin_glob_word_refused, pin_unknown_flag_refused, pin_printf_has_no_implicit_newline, pin_printf_arg_count_exact, pin_printf_unknown_conversion_refused

6. `proofs/verus/shir_native_cond.rs` — cond lowering law.
   - (a) Source pass: the cond lower in src/transforms/shir_native_stmt.rs that rewrites cond to if/else.
   - (b) Theorem shape: for every cond, the folded if/else evaluates the same condition and yields the same status and branch outcome.
   - (c) Why: it proves the cond-lowering transformation preserves the native control-flow invariants.
   - (d) Registration: gate entry shir_native_cond.rs:10:40; sync manifest sh2perl/proofs/verus/shir_native_cond_sync.txt with source sha shir_native_stmt=a83ae74d3e4c and proof sha 44da0201ee1c; no pin spec (pins: pin_body_failure_wins, pin_missing_reset_diverges, pin_unknown_operator_refused, pin_while_reads_the_variable, pin_wrong_negation_diverges)

7. `proofs/verus/shir_native_redirect.rs` — redirect law.
   - (a) Source pass: the redirect fold in src/transforms/shir_native_stmt.rs for >/>> and pipe status flow.
   - (b) Theorem shape: for every redirect, the folded form preserves the same status and the same observable file/stdin/stdout effects.
   - (c) Why: it guarantees redirect placement preserves the pipeline's I/O contract.
   - (d) Registration: gate entry shir_native_redirect.rs:21:40; sync manifest sh2perl/proofs/verus/shir_native_redirect_sync.txt with source sha shir_native_stmt=a83ae74d3e4c and proof sha bc391c9b9405; pin spec sh2perl/proofs/verus/pin_specs/shir_native_redirect.json for pin_append_not_a_write_fold, pin_dynamic_target_refused, pin_fd_other_than_one_refused, pin_two_specs_refused, pin_non_write_command_refused, pin_n_clears_the_newline, pin_e_decodes_escapes, pin_printf_has_no_newline

8. `proofs/verus/shir_native_quoting.rs` — quoting law.
   - (a) Source pass: the plain-quoting fold in src/transforms/shir_native_stmt.rs for unquoted text.
   - (b) Theorem shape: for every unquoted word, the folded output reproduces the exact bytes the shell would pass.
   - (c) Why: it confirms quoting passes through native pipelines without corrupting word boundaries.
   - (d) Registration: gate entry shir_native_quoting.rs:19:40; sync manifest sh2perl/proofs/verus/shir_native_quoting_sync.txt with source sha shir_native_stmt=a83ae74d3e4c and proof sha 7ad6340fe7bb; no pin spec (pins: pin_perl_dollar_is_escaped, pin_perl_double_quote_is_escaped, pin_tr_newline_is_escaped, pin_echo_unknown_escape_refused, pin_capture_unknown_escape_refused, pin_bre_metacharacters_are_escaped, pin_plain_letters_pass_through)

9. `proofs/verus/shir_native_herestring.rs` — herestring law.
   - (a) Source pass: the herestring fold in src/transforms/shir_native_stmt.rs for <<<.
   - (b) Theorem shape: for every <<<, the folded form passes exactly the same stdin content to the target command as bash.
   - (c) Why: it proves herestring expansion preserves the exact input fed to the target command.
   - (d) Registration: gate entry shir_native_herestring.rs:20:40; sync manifest sh2perl/proofs/verus/shir_native_herestring_sync.txt with source sha shir_native_stmt=a83ae74d3e4c and proof sha b4092c0ad51c; no pin spec (pins: pin_shapes, pin_refusals, pin_bash_shapes)

10. `proofs/verus/shir_native_files_invariant.rs` — files-invariant law.
   - (a) Source pass: the transform that records file writes and substitutes cat P with the recorded content.
   - (b) Theorem shape: files_sound_on_truncating_programs — the record map equals disk at every path, with trunc/append divergence load-bearing.
   - (c) Why: it locks the native file-expansion invariant against accidental grafting of unrelated files.
   - (d) Registration: gate entry shir_native_files_invariant.rs:38:40; sync manifest sh2perl/proofs/verus/shir_native_files_invariant_sync.txt with source sha shir_native_stmt=a83ae74d3e4c and proof sha 509205a08e05; pin spec sh2perl/proofs/verus/pin_specs/shir_native_files_invariant.json for pin_two_word_content, pin_one_word_content, pin_echo_two_words, pin_empty_echo_content, pin_one_write_is_sound, pin_other_paths_survive, pin_append_is_not_recorded, pin_refused_record_is_a_noop, pin_one_redirect_fd1_only

11. `proofs/verus/shir_native_test_render.rs` — test-render law.
   - (a) Source pass: the test-render fold in src/transforms/shir_native_stmt.rs for [[ ]] test commands.
   - (b) Theorem shape: for every [[ ]], the folded rendering preserves exit status and the same boolean outcome.
   - (c) Why: it proves the test-render pass does not reorder or drop the tests it is asked to render.
   - (d) Registration: gate entry shir_native_test_render.rs:15:40; sync manifest sh2perl/proofs/verus/shir_native_test_render_sync.txt with source sha shir_native_stmt=a83ae74d3e4c and proof sha 7ecf299a8bb5; no pin spec (pins: pin_bare_word_is_truthiness, pin_dash_f_is_a_file_test, pin_dash_a_is_existence, pin_z_and_n_are_length_tests, pin_numeric_numifies, pin_equality_is_string_equality, pin_unknown_unary_refused)

12. `proofs/verus/shir_native_while_multi.rs` — while-multi law.
   - (a) Source pass: the while-multi fold in src/transforms/shir_native_stmt.rs that restructures while { echo LIT; test COND } do BODY.
   - (b) Theorem shape: for every multi-cond while, the folded loop yields the same iteration sequence, final status, and break semantics as bash.
   - (c) Why: it handles multi-statement while loops in the native lowering, keeping each statement within its own block.
   - (d) Registration: gate entry shir_native_while_multi.rs:9:40; sync manifest sh2perl/proofs/verus/shir_native_while_multi_sync.txt with source sha shir_native_stmt=a83ae74d3e4c and proof sha a6fe35acbaf5; no pin spec (pins: pin_guard_failure_zeroes_status, pin_break_keeps_body_status, pin_dropped_reset_leaks_status, pin_echo_runs_before_the_test, pin_refuses_non_echo_prefix)

13. `proofs/verus/shir_native_find_ls.rs` — find-ls law.
   - (a) Source pass: the native pipeline fold for find/ls commands.
   - (b) Theorem shape: for every find/ls pipeline, the folded native pipeline emits the same output, status, and error behavior.
   - (c) Why: it proves the native find-ls emulation preserves the exact sorted output order the caller depends on.
   - (d) Registration: gate entry shir_native_find_ls.rs:18:40; sync manifest sh2perl/proofs/verus/shir_native_find_ls_sync.txt with source sha shir_native_stmt=a83ae74d3e4c and proof sha ea39af338046; no pin spec (pins: pin_a_dotted_glob_selects_the_suffix, pin_a_short_name_is_not_selected, pin_two_name_flags_keep_the_last, pin_head_two_of_four)

14. `proofs/verus/shir_native_constant_pipeline.rs` — constant-pipeline law.
   - (a) Source pass: the constant pipeline fold in src/transforms/shir_native_stmt.rs.
   - (b) Theorem shape: for every all-constant pipeline, the folded form is pure in-Perl and emits the same output, status, and error behavior.
   - (c) Why: it proves constant-folding of whole native pipelines does not weaken their runtime behaviour.
   - (d) Registration: gate entry shir_native_constant_pipeline.rs:16:40; sync manifest sh2perl/proofs/verus/shir_native_constant_pipeline_sync.txt with source sha shir_native_stmt=a83ae74d3e4c and proof sha e73861d9b638; pin spec sh2perl/proofs/verus/pin_specs/shir_native_constant_pipeline.json for pin_false_then_true_is_true, pin_true_then_false_is_false, pin_the_last_stage_decides_in_a_long_pipeline, pin_an_opaque_stage_keeps_the_shell_out, pin_a_worded_builtin_keeps_the_shell_out, pin_an_empty_pipeline_keeps_the_shell_out, pin_a_multi_statement_stage_keeps_the_shell_out, pin_a_non_call_stage_keeps_the_shell_out, pin_a_non_pipeline_keeps_the_shell_out, pin_pipefail_disagrees

15. `proofs/verus/shir_native_command_v.rs` — command-v law.
   - (a) Source pass: the command-v fold in src/transforms/shir_native_stmt.rs for command -v.
   - (b) Theorem shape: for every command -v, the folded form returns the same status and the same path string as bash.
   - (c) Why: it proves the command -v emulation returns the correct resolved path without side effects.
   - (d) Registration: gate entry shir_native_command_v.rs:19:40; sync manifest sh2perl/proofs/verus/shir_native_command_v_sync.txt with source sha shir_native_stmt=a83ae74d3e4c and proof sha 29fa8993181d; pin spec sh2perl/proofs/verus/pin_specs/shir_native_command_v.json for pin_a_known_command_is_status_zero, pin_the_missing_name_is_status_one, pin_the_two_copies_agree_on_the_modelled_shape, pin_an_unknown_name_keeps_the_shell_out, pin_a_file_redirect_keeps_the_shell_out, pin_a_condition_without_devnull_keeps_the_shell_out, pin_a_non_v_flag_keeps_the_shell_out, pin_bare_form_is_lossy, pin_the_fold_claims_every_listed_name, pin_an_absent_listed_name_diverges, pin_the_missing_name_is_absent

16. `proofs/verus/shir_native_command_noop_cond.rs` — command-noop-cond law.
   - (a) Source pass: the no-op condition fold in src/transforms/shir_native_stmt.rs for ! command conditions.
   - (b) Theorem shape: for every ! command condition, the folded form preserves the exact status and control flow.
   - (c) Why: it proves a no-op command inside a conditional keeps the original exit status while emitting no code.
   - (d) Registration: gate entry shir_native_command_noop_cond.rs:25:40; sync manifest sh2perl/proofs/verus/shir_native_command_noop_cond_sync.txt with source sha shir_native_stmt=a83ae74d3e4c and proof sha df9ec95b9b5d; pin spec sh2perl/proofs/verus/pin_specs/shir_native_command_noop_cond.json for pin_a_noop_command_with_an_empty_target_folds_to_false, pin_a_not_wrapped_noop_command_folds_to_true, pin_a_worded_command_is_refused, pin_a_command_without_a_redirect_is_refused, pin_a_non_command_inner_is_refused, pin_a_block_inner_is_refused, pin_the_fold_ignores_the_target, pin_a_dynamic_target_is_a_guess, pin_an_empty_target_really_fails

17. `proofs/verus/shir_native_f1.rs` — f1 law.
   - (a) Source pass: the f1 cluster analysis in src/shir_passes/f1.rs and its render consumer.
   - (b) Theorem shape: for every statement the f1 verdict marks pure/readable, the native renderer emits the same status and the same behavior as bash.
   - (c) Why: it proves the f1 emulation remains faithful to the real f1 argument handling.
   - (d) Registration: gate entry shir_native_f1.rs:74:40; sync manifest sh2perl/proofs/verus/shir_native_f1_sync.txt with source sha shir_native_stmt=a83ae74d3e4c and proof sha f5d25bd156b3; no pin spec (pins: pin_head_beyond_the_last_line_adds_a_newline, pin_head_one_line, pin_head_zero_is_empty, pin_numeric_order_differs_from_plain_order, pin_plain_sort_is_byte_order, pin_tail_clamps, pin_tail_lines_add_a_newline_bash_does_not, pin_tail_lines_selects_the_trailing_empty_segment, pin_tr_only_maps_the_set, pin_unknown_sort_flags_keep_the_shell_out, pin_wc_needs_a_newline_per_line)

18. `proofs/verus/perl_str_escape.rs` — perl-str-escape law.
   - (a) Source pass: Render::perl_str in src/perl_backend.rs, the one funnel every literal Str passes into a Perl double-quoted context.
   - (b) Theorem shape: for every string, perl_str is injection-free and its double-quote round trip reproduces the exact input.
   - (c) Why: it proves Perl string escaping inside the emitter is conservative and never mangles shell metacharacters.
   - (d) Registration: gate entry perl_str_escape.rs:17:40; sync manifest sh2perl/proofs/verus/perl_str_escape_sync.txt with source sha perl_backend=50c064662f6c and proof sha e9c5178d6e84; no pin spec (pins: hex_digit_is_hex, skip_add, hex_walk)

19. `proofs/verus/word_boundary.rs` — word-boundary law.
   - (a) Source pass: the parser words in src/parser/words.rs — starts_word, merge_contiguous_quoted_fragments, the combine loop.
   - (b) Theorem shape: for every command, the parser yields the same word count and byte value as bash: glued_is_one_word, spaced_is_two_words, the_argument_vectors_differ.
   - (c) Why: it proves the final word-boundary law closes the last spacing ambiguity in the native output.
   - (d) Registration: gate entry word_boundary.rs:14:40; no sync manifest; no pin spec (pins: none)

## doneWhen (observable end state)
A single ranked mission-formatted prompt is returned that states:
(1) the end state above — ranked top tier, each target carrying (a) source pass, (b) theorem shape, (c) one-line "why", (d) gate entry + `<file>_sync.txt` + `pin_specs/<file>.json`;
(2) the first obstacle — cluster G* in proofs/verus/shir_native_perl_emit.rs is proven, gated, and regless/unreglisted; it is the next $?-crossing proof, with its six-law theorem shape and registration (gate entry shir_native_perl_emit.rs:35:40, source sha shir_native_stmt=a83ae74d3e4c, proof sha 8e7aa717ad37, pin spec sh2perl/proofs/verus/pin_specs/shir_native_perl_emit.json for pin_first_argument_is_first, pin_unknown_escape_is_refused, pin_dollar_question_word_stays_literal, pin_ne_blank_lines_are_printed, pin_ne_non_chomp_keeps_newline, pin_ne_prefix_dollar_refused, pin_ne_bad_suffix_refused);
(3) the 17 remaining targets in dependency order, each carrying (a)-(d) as specified;
(4) an observable doneWhen — a single ranked, mission-formatted prompt with all 17 targets carrying (a)-(d), cluster G* first.

This prompt is the one deliverable. No target is started, no file edits beyond the prompt, no builds, no terminal input, no background processes in this pass.
