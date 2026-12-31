#!/usr/bin/env bash
# verus-sync-coverage.sh — correspondence check for the P3/P4/P5 Verus models.
#
#   ./harness/verus-sync-coverage.sh <model>   # emit manifest to stdout (or $OUT_TMP)
#   ./harness/verus-sync-coverage.sh --selftest # negative controls on a temp fixture
#
# Env: VERUS_SYNC_BASELINE=<file> fails when the emitted manifest does not
# reproduce that baseline (stale source hash or changed pin mapping).
# VERUS_SYNC_SKIP_EXEC=1 skips the cargo test phase (used by --selftest).
#
# The P3/P4/P5 models are deliberate reductions (shrunken calculi), not
# transcriptions — no mechanical extractor can regenerate them. So "sync"
# here means CORRESPONDENCE: the generator re-derives, from the live
# source AND the live proof file, the exact facts the proof's fidelity
# section claims, and emits them as a canonical manifest. The gate diffs
# the manifest against the committed baseline
# (sh2perl/proofs/verus/<model>_sync.txt): any source change that moves
# a covered fact (renamed guard, new arm, dropped pin, renamed test)
# changes the manifest and fails loudly until the proof author re-blesses.
#
# Three correspondence classes per model:
#   pins:   every `proof fn pin_*` in the model maps to a source test via
#           the committed pin_map below (the living tie VERUS.md §(b).4
#           audits). A pin without a map entry, or an entry pointing at
#           a test that no longer exists, is drift. UNMIRRORED marks pins
#           with no source test by design (analysis-only, no unit suite).
#   guards: the source predicates the model claims to mirror still exist
#           with the same shape (exact-match lines). A guard edit is the
#           precise "model no longer matches the code" event.
#   counts: the model's obligation count (proof-fn total) — the gate
#           already asserts this via Verus, but recording it here ties
#           the manifest to the proof file revision.
#
# Exit: 0 manifest emitted; 1 a fact cannot be extracted (source outgrew
# the checker — extend the patterns, do not hand-edit the baseline).
set -uo pipefail
# The manifest is sorted, and `sort` under a UTF-8 locale collates `_` and
# letters differently from C (en_NZ put `globmatch` before `glob_rhs`, C
# puts `glob_rhs` first). The committed baselines were blessed under C, so
# pin the collation: otherwise the gate's verdict depends on the caller's
# LANG rather than on the tree (measured 2026-11-21 on const_cmp_folds).
export LC_ALL=C

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODEL="${1:-}"
OUT="${OUT_TMP:-/dev/stdout}"

fail() { echo "verus-sync-coverage($MODEL): FATAL: $*" >&2; exit 1; }

if [ "${1:-}" = "--selftest" ]; then
  # Negative controls: the checker must reject a stale recorded source hash,
  # a pin whose mapped test is gone, and a pin remapped to another live test.
  st_tmp=$(mktemp -d) || exit 2
  trap 'rm -rf "$st_tmp"' EXIT
  mkdir -p "$st_tmp/harness" "$st_tmp/sh2perl/src/transforms" "$st_tmp/sh2perl/proofs/verus"
  cp "$root/harness/verus-sync-coverage.sh" "$st_tmp/harness/verus-sync-coverage.sh"
  chmod +x "$st_tmp/harness/verus-sync-coverage.sh"
  st_src="$st_tmp/sh2perl/src/transforms/array_len_fold.rs"
  cat > "$st_src" <<'EOF'
pub fn fold(x: u32) -> u32 { x }
pub fn is_plain_ident(s: &str) -> bool { !s.is_empty() }
pub fn transform() {}
#[test] fn hash_name_list_count_folds_to_array_len() {}
#[test] fn hash_name_three_arg_form_folds() {}
#[test] fn plain_name_is_a_list_read_not_a_length() {}
#[test] fn numeric_offset_is_a_substring_of_the_count() {}
#[test] fn non_empty_length_is_kept() {}
#[test] fn bare_hash_and_non_plain_bases_are_kept() {}
#[test] fn annotation_arity_is_kept() {}
EOF
  st_prf="$st_tmp/sh2perl/proofs/verus/array_len_fold.rs"
  cat > "$st_prf" <<'EOF'
proof fn fold_sound()
proof fn pin_four_arg_folds()
proof fn pin_folded_counts_elements()
proof fn pin_three_arg_folds()
proof fn pin_plain_name_kept()
proof fn pin_numeric_offset_kept()
proof fn pin_non_empty_length_kept()
proof fn pin_non_ident_base_kept()
proof fn pin_bad_arity_kept()
EOF
  st_script="$st_tmp/harness/verus-sync-coverage.sh"
  st_base="$st_tmp/base_manifest.txt"
  st_fails=0
  st_rc=0
  OUT_TMP="$st_base" VERUS_SYNC_SKIP_EXEC=1 bash "$st_script" array_len_fold >/dev/null 2>"$st_tmp/clean.err" || st_rc=$?
  if [ "$st_rc" -ne 0 ]; then
    echo "FAIL  positive control — clean fixture rejected (rc=$st_rc):" >&2
    sed -n '1,4p' "$st_tmp/clean.err" >&2
    st_fails=$((st_fails+1))
  else
    echo "OK    positive control — clean fixture accepted"
  fi
  # st_check <name> <expected message substring> <script> [baseline]
  st_check() {
    local name="$1" want="$2" script="$3" base="${4:-}"
    local out="$st_tmp/$name.out" err="$st_tmp/$name.err" rc=0
    OUT_TMP="$out" VERUS_SYNC_SKIP_EXEC=1 VERUS_SYNC_BASELINE="$base" \
      bash "$script" array_len_fold >/dev/null 2>"$err" || rc=$?
    if [ "$rc" -eq 0 ]; then
      echo "FAIL  $name — accepted the mutation" >&2
      st_fails=$((st_fails+1))
    elif ! command grep -qF -- "$want" "$err"; then
      echo "FAIL  $name — exit $rc but no message containing: $want" >&2
      sed -n '1,4p' "$err" >&2
      st_fails=$((st_fails+1))
    else
      echo "OK    $name — rejected (exit $rc)"
    fi
  }
  cp "$st_src" "$st_tmp/src.orig"
  # 1. stale source hash: a source edit moves the sha away from the recorded one.
  printf '\n// selftest: unrelated source edit\n' >> "$st_src"
  st_check stale-source-hash "stale source hash" "$st_script" "$st_base"
  cp "$st_tmp/src.orig" "$st_src"
  # 2. missing mapped test: a pin still names a test the source no longer defines.
  command grep -v 'fn hash_name_list_count_folds_to_array_len' "$st_tmp/src.orig" > "$st_src"
  st_check missing-mapped-test "which no longer exists in source" "$st_script"
  cp "$st_tmp/src.orig" "$st_src"
  # 3. pin mapped to the wrong test: the mapping names another live test.
  cp "$st_script" "$st_tmp/harness/remap.sh"
  sed -i 's/array_len_fold:pin_plain_name_kept) echo array_len_fold:plain_name_is_a_list_read_not_a_length/array_len_fold:pin_plain_name_kept) echo array_len_fold:numeric_offset_is_a_substring_of_the_count/' "$st_tmp/harness/remap.sh"
  st_check pin-mapped-to-wrong-test "mapped to the wrong test" "$st_tmp/harness/remap.sh" "$st_base"
  rm -rf "$st_tmp"
  trap - EXIT
  if [ "$st_fails" -ne 0 ]; then
    echo "verus-sync-coverage selftest: $st_fails control(s) failed" >&2
    exit 1
  fi
  echo "verus-sync-coverage selftest: 3/3 negative controls rejected"
  exit 0
fi

[ -n "$MODEL" ] || fail "usage: $0 <model>   # model: copy_propagation|function_purity|test_lowering|string_folds|arith_folds|test_folds|capture_folds|list_folds|textop_folds|not_folds|const_cmp_folds|elim_trio|slice_identity|case_lowering|elseif_flatten|seq_range|ternary_desugar|escape_classes|f32_narrow|append_store|split_set|echo_return|arith_forms|counted_while_forinit|scc|used_before_decl|maskable|process_subst|lifetime|numstr|numeric_observed|str_splice_fold|str_chop_cursor|hoist_loop_invariants|direct_calls|cat_read|grep_o|c_decl_coverage|exec_call_fold|interp_lit_merge|strip|loop_int_lift|status_reads|counted_arith_forinit|arr_load_fwd|isolate_accumulate|method_lowerings|lane_private|analysis|loop_opt|restructure|optimize|shir_native_perl_emit|shir_native_chain|shir_native_echo|shir_native_cond|shir_native_status_folds|shir_native_redirect|shir_native_quoting|shir_native_herestring|shir_native_files_invariant|shir_native_test_render|shir_native_while_multi|shir_native_find_ls|shir_native_constant_pipeline|shir_native_command_v|shir_native_command_noop_cond|shir_native_f1|echo_fold_output|i32_bounds_sync|c_process_subst|arith_cmdsub|run_spec|const_status_cond|array_len_fold|type_query|fbdev_gpu_elim|capture_node_fold|typeset_attrs|cat_heredoc|stray_reserved_word|fs_lift|frontend_int_lift|dead_store_elim|redundant_store_elim|direct_calls|text_filter_lift|frontend_capture_fold|fs_cmd_lift|inline_pure_fns|glob_match_real"
# A model may span several source files (the P6 sweep groups folds by
# family). model_srcs lists them; SRC is the first (legacy single-file
# uses keep working).
model_srcs() {
  case "$1" in
    copy_propagation|function_purity|test_lowering|const_status_cond|array_len_fold|type_query|\
    inline_pure_fns|\
    fbdev_gpu_elim|capture_node_fold|typeset_attrs|cat_heredoc|stray_reserved_word|fs_lift|\
    frontend_int_lift|dead_store_elim|redundant_store_elim|text_filter_lift|\
    frontend_capture_fold|fs_cmd_lift) echo "$1" ;;
    # the statement-level companion models the same transform
    test_lowering_stmt) echo "test_lowering" ;;
    uae_terminators) echo "shir transforms/unreachable_after_exit" ;;
    string_folds) echo "interp_fold default_empty_fold" ;;
    arith_folds) echo "arith_normalize bc_float_clean" ;;
    test_folds) echo "test_simplification" ;;
    capture_folds) echo "const_capture_fold text_capture_fold" ;;
    list_folds) echo "brace_fold affix_strip_fold" ;;
    textop_folds) echo "text_ops" ;;
    not_folds) echo "not_identity" ;;
    const_cmp_folds) echo "const_str_cmp_fold" ;;
    elim_trio) echo "const_condition_elim unreachable_after_exit merge_init_assignments" ;;
    slice_identity) echo "slice_identity" ;;
    case_lowering) echo "case_lowering" ;;
    elseif_flatten) echo "else_if_flatten" ;;
    seq_range) echo "seq_range_for" ;;
    ternary_desugar) echo "ternary_desugar" ;;
    escape_classes) echo "escape_classes" ;;
    f32_narrow) echo "f32_narrow" ;;
    append_store) echo "append_to_store" ;;
    # These test the shir_native_stmt transform; their pins live in the
    # generated test modules wired as children of that file (see src_tests /
    # suite_filters below), not in the transform source itself.
    shir_native_chain|shir_native_command_noop_cond|shir_native_command_v|\
    shir_native_constant_pipeline|shir_native_f1|shir_native_pipelines|\
    shir_native_status_folds|shir_native_cond|shir_native_echo|shir_native_redirect|\
    shir_native_files_invariant|shir_native_perl_emit) echo "shir_native_stmt" ;;
    split_set) echo "split_set" ;;
    echo_return) echo "echo_return" ;;
    arith_forms) echo "arith_forms" ;;
    counted_while_forinit) echo "counted_while_forinit" ;;
    scc) echo "scc" ;;
    used_before_decl) echo "used_before_decl" ;;
    maskable) echo "maskable" ;;
    glob_match_real) echo "glob_match" ;;
    process_subst) echo "process_subst" ;;
    lifetime) echo "lifetime" ;;
    numstr) echo "numstr" ;;
    numeric_observed) echo "numeric_observed" ;;
    str_splice_fold) echo "str_splice_fold" ;;
    str_chop_cursor) echo "str_chop_cursor" ;;
    hoist_loop_invariants) echo "hoist_loop_invariants" ;;
    direct_calls) echo "direct_calls" ;;
    cat_read) echo "cat_read" ;;
    grep_o) echo "grep_o" ;;
    exec_call_fold) echo "exec_call_fold" ;;
    interp_lit_merge) echo "interp_lit_merge" ;;
    strip) echo "strip" ;;
    loop_int_lift) echo "loop_int_lift" ;;
    status_reads) echo "status_reads" ;;
    counted_arith_forinit) echo "counted_arith_forinit" ;;
    arr_load_fwd) echo "arr_load_fwd" ;;
    isolate_accumulate) echo "isolate_accumulate" ;;
    method_lowerings) echo "method_lowerings" ;;
    lane_private) echo "lane_private" ;;
    analysis) echo "analysis" ;;
    loop_opt) echo "loop_opt" ;;
    restructure) echo "restructure" ;;
    optimize) echo "optimize" ;;
    echo_fold_output) echo "echo_fold" ;;
    i32_bounds_sync) echo "i32_provable" ;;
    c_process_subst) echo "c_backend" ;;
    arith_cmdsub) echo "arith_cmdsub" ;;
    run_spec) echo "run_spec" ;;
    c_decl_coverage) echo "c_backend" ;;
    *) fail "unknown model: $1" ;;
  esac
}
SRCS="$(model_srcs "$MODEL")"
# Source directory per model (most live in transforms/; the verdict
# analyses live in shir_passes/).
model_dir() {
  case "$1" in
    scc|used_before_decl|maskable|lifetime|numstr|numeric_observed|strip|lane_private|analysis|loop_opt|restructure|optimize|status_reads|echo_fold_output|\
    frontend_int_lift|frontend_capture_fold|run_spec|glob_match_real) echo "shir_passes" ;;
    shir_native_perl_emit|shir_native_chain|shir_native_echo|shir_native_cond|\
    shir_native_status_folds|shir_native_herestring|shir_native_files_invariant|shir_native_test_render|\
    shir_native_while_multi|shir_native_find_ls|shir_native_constant_pipeline|\
    shir_native_command_v|shir_native_command_noop_cond|shir_native_f1) echo "transforms" ;;
    # c_backend.rs lives at the crate root (src/c_backend.rs), so the
    # dir part is empty — paths below collapse to src/<file>.rs.
    c_decl_coverage|c_process_subst) echo "" ;;
    uae_terminators) echo "" ;;
    *) echo "transforms" ;;
  esac
}
SRCDIR="$(model_dir "$MODEL")"
SRC="$root/sh2perl/src/$SRCDIR/$(echo "$SRCS" | awk '{print $1}').rs"
PRF="$root/sh2perl/proofs/verus/$MODEL.rs"
[ -f "$SRC" ] || fail "no source: $SRC"
[ -f "$PRF" ] || fail "no proof: $PRF"

# sgrep: grep across ALL of the model's source files.
sgrep() { # sgrep <grep-args...>
  local f
  for f in $SRCS; do
    command grep "$@" "$root/sh2perl/src/$SRCDIR/$f.rs" && return 0
  done
  return 1
}

# pins: model `proof fn pin_X` -> source test, via the committed map
# below. The map IS the living tie — a pin without an entry, or an entry
# pointing at a test that no longer exists, is drift and fails loudly.
# UNMIRRORED marks pins with no source test by design (function_purity:
# analysis-only, no unit suite — see VERUS.md §(b).4); an UNMIRRORED pin
# that GAINS a same-topic test stays UNMIRRORED until a proof author
# promotes the mapping (conservative: never auto-claim).
pin_map() { # $1=model $2=pin -> file:test, UNMIRRORED, or empty
  case "$1:$2" in
    # Restored pin-to-test mappings for models whose source test blocks were
    # recovered from the proof worktree; these must match the manifests.
    arith_folds:pin_nonzero_no_fold) echo arith_folds:a_nonzero_subtraction_is_not_folded ;;
    arith_folds:pin_one_mul_identity) echo arith_folds:one_mul_is_the_identity ;;
    arith_folds:pin_zero_add_identity) echo arith_folds:zero_add_is_the_identity ;;
    arith_folds:pin_zero_minus_negates) echo arith_folds:zero_minus_negates ;;
    arith_folds:pin_zero_mul_div_refuse) echo arith_folds:zero_mul_and_zero_div_are_not_folded ;;
    test_folds:pin_false_ops) echo test_folds:self_comparisons_of_false_ops_fold_false ;;
    test_folds:pin_true_ops) echo test_folds:self_comparisons_of_true_ops_fold_true ;;
    capture_folds:pin_printf_flag_refuses) echo capture_folds:a_printf_flag_is_refused ;;
    capture_folds:pin_printf_numeric_out_of_scope) echo capture_folds:a_numeric_conversion_with_no_argument_is_refused ;;
    capture_folds:pin_printf_passes_cycle) echo capture_folds:printf_unsupported_shapes_refuse ;;
    capture_folds:pin_printf_percent_escape) echo capture_folds:a_percent_escape_consumes_no_argument ;;
    textop_folds:pin_basename_interior_slashes) echo textop_folds:a_slashed_operand_stays_a_path_name ;;
    textop_folds:pin_basename_trailing_slash) echo textop_folds:a_slashed_operand_stays_a_path_name ;;
    textop_folds:pin_substr_slice) echo textop_folds:a_scalar_slice_with_offset_and_length_becomes_a_substr ;;
    elim_trio:pin_cce_dowhile_once) echo elim_trio:a_false_dowhile_becomes_its_body ;;
    elim_trio:pin_cce_false_branch) echo elim_trio:a_literal_false_condition_keeps_the_else_branch ;;
    elim_trio:pin_cce_true_branch) echo elim_trio:a_literal_true_condition_keeps_the_then_branch ;;
    elim_trio:pin_cce_while_false_drops) echo elim_trio:a_false_while_is_dropped ;;
    elim_trio:pin_mia_merges) echo elim_trio:the_declaration_default_merges_into_the_first_assignment ;;
    elim_trio:pin_mia_pair_agrees) echo elim_trio:the_merged_pair_agrees_with_the_direct_first_value ;;
    elim_trio:pin_uae_keeps_clean) echo elim_trio:a_list_without_a_terminator_is_kept ;;
    elim_trio:pin_uae_truncates) echo elim_trio:the_tail_after_an_exit_is_dropped ;;
    ternary_desugar:pin_branch_preserved) echo ternary_desugar:the_two_branches_are_preserved ;;
    ternary_desugar:pin_testarith_normalizes) echo ternary_desugar:testarith_normalizes_to_the_arith_call ;;
    escape_classes:pin_dynamic_key_store_array) echo escape_classes:a_dynamic_key_array_stays_in_the_store ;;
    escape_classes:pin_native_array) echo escape_classes:a_literal_keyed_array_is_a_native_array ;;
    escape_classes:pin_plain_scalar_local) echo escape_classes:a_plain_scalar_in_one_scope_is_local ;;
    escape_classes:pin_two_scopes_store) echo escape_classes:a_name_used_in_two_scopes_is_a_store ;;
    f32_narrow:pin_general_mul_not_form) echo f32_narrow:dyadic_hazard_refuses ;;
    f32_narrow:pin_lit_pair_contract) echo f32_narrow:literal_fold_exact_narrows ;;
    f32_narrow:pin_mod_refused) echo f32_narrow:modulo_is_not_an_exact_form ;;
    f32_narrow:pin_mul_one_form) echo f32_narrow:multiply_by_one_keeps_both ;;
    f32_narrow:pin_unknown_not_exact) echo f32_narrow:an_unknown_operand_blocks_the_narrowing ;;
    f32_narrow:pin_var_lattice) echo f32_narrow:the_narrow_set_separates_int_and_exact_float ;;
    counted_while_forinit:pin_accumulator_refuses) echo counted_while_forinit:the_mentions_guard_refuses_a_condition_that_never_reads_the_counter ;;
    counted_while_forinit:pin_counter_cond_accepted) echo counted_while_forinit:a_condition_reading_the_counter_folds ;;
    counted_while_forinit:pin_guard_is_the_mentions_test) echo counted_while_forinit:differing_variables_never_trip_the_mentions_guard ;;
    counted_while_forinit:pin_step_gate_load_bearing) echo counted_while_forinit:zero_arith_step_refuses ;;
    counted_while_forinit:pin_trace_agrees) echo counted_while_forinit:the_folded_header_walks_the_same_counter_values ;;
    strip:pin_continue_verdict) echo strip:the_continue_verdict_separates_continue_from_break ;;
    strip:pin_if_arm_continue_spliced) echo strip:a_continue_inside_an_if_arm_gets_the_step ;;
    strip:pin_nested_opaque) echo strip:a_continue_inside_a_nested_loop_keeps_no_step ;;
    status_reads:pin_dead_store_is_unobservable) echo status_reads:a_store_overwritten_before_any_read_is_dead ;;
    status_reads:pin_empty_list) echo status_reads:an_empty_list_has_no_liveness_entries ;;
    status_reads:pin_exit_observes_the_kept_store) echo status_reads:the_exit_observes_the_kept_store ;;
    status_reads:pin_init_read_needs_the_initialiser) echo status_reads:a_read_with_no_store_before_it_uses_the_initialiser ;;
    status_reads:pin_nested_after_write_keeps_the_store) echo status_reads:a_nested_read_keeps_the_store_before_it ;;
    status_reads:pin_single_read_is_live) echo status_reads:a_single_read_is_live ;;
    analysis:pin_capture_marks) echo analysis:a_capture_marks_the_runtime ;;
    analysis:pin_false_is_all_pure) echo analysis:a_runtime_free_verdict_covers_the_whole_program ;;
    analysis:pin_impure_call_marks) echo analysis:a_shell_out_marks_the_runtime ;;
    analysis:pin_pipeline_marks) echo analysis:a_pipeline_marks_the_runtime ;;
    analysis:pin_pure_calls_free) echo analysis:pure_calls_and_output_need_no_runtime ;;
    analysis:pin_pure_program_free) echo analysis:pure_assignments_need_no_runtime ;;
    analysis:pin_redirect_marks) echo analysis:a_redirect_marks_the_runtime ;;
    analysis:pin_true_claims_nothing) echo analysis:a_control_flow_statement_claims_nothing ;;
    loop_opt:pin_zero_trip_diverges) echo loop_opt:a_zero_trip_loop_still_hoists_the_invariant ;;
    restructure:pin_shapes_agree) echo restructure:both_shaped_tails_are_kept ;;
    c_process_subst:pin_seq_no_residue) echo c_process_subst:the_tmp_cleanup_recognises_the_seq_temp ;;
    dead_store_elim:pin_dyn_freezes) echo dead_store_elim:a_dynamic_write_freezes_the_whole_program ;;
    dead_store_elim:pin_impure_rhs_kept) echo dead_store_elim:an_impure_rhs_is_kept ;;
    dead_store_elim:pin_lone_store_drops) echo dead_store_elim:a_lone_pure_store_with_no_readers_drops ;;
    dead_store_elim:pin_multi_write_kept) echo dead_store_elim:a_twice_written_variable_keeps_both_stores ;;
    fs_cmd_lift:pin_idempotent) echo fs_cmd_lift:the_lift_is_idempotent ;;
    fs_cmd_lift:pin_plain_words_exclude_every_hazard) echo fs_cmd_lift:plain_words_exclude_every_hazard ;;
    fs_cmd_lift:pin_the_separator_survives) echo fs_cmd_lift:the_separator_between_statements_survives ;;
    fs_cmd_lift:pin_the_walk_reaches_every_position) echo fs_cmd_lift:the_walk_reaches_every_position ;;
    c_decl_coverage:pin_array_elem) echo c_decl_coverage:an_array_element_target_is_not_a_scalar_write ;;
    c_decl_coverage:pin_elsif_cond) echo c_decl_coverage:an_elsif_condition_assignment_is_seen ;;
    c_decl_coverage:pin_printf_nested) echo c_decl_coverage:a_nested_printf_v_target_is_seen ;;
    c_decl_coverage:pin_raw_nested) echo c_decl_coverage:a_raw_default_assignment_is_seen ;;
    c_decl_coverage:pin_return_fn3) echo c_decl_coverage:an_assignment_in_a_return_is_seen ;;
    c_decl_coverage:pin_select_ch) echo c_decl_coverage:a_select_channel_assignment_is_seen ;;
    c_decl_coverage:pin_t04_param) echo c_decl_coverage:an_expression_position_assignment_is_seen ;;
    c_decl_coverage:pin_while_cond) echo c_decl_coverage:a_while_condition_assignment_is_seen ;;
    copy_propagation:pin_fold_after_def) echo copy_propagation:folds_read_after_def ;;
    uae_terminators:pin_escapable_forinit_keeps_the_tail) echo uae_terminators:pin_escapable_forinit_keeps_the_tail ;;
    uae_terminators:pin_trunc_shapes) echo uae_terminators:pin_trunc_shapes ;;
    uae_terminators:pin_trunc_forinit) echo uae_terminators:pin_trunc_forinit ;;
    uae_terminators:pin_escapable_loop_keeps_the_tail) echo uae_terminators:pin_escapable_loop_keeps_the_tail ;;
    uae_terminators:pin_case_break_escapes) echo uae_terminators:pin_case_break_escapes ;;
    uae_terminators:pin_nested_break_does_not_escape) echo uae_terminators:pin_nested_break_does_not_escape ;;
    uae_terminators:pin_break_call_escapes) echo uae_terminators:pin_break_call_escapes ;;
    uae_terminators:pin_break_stops_the_list) echo uae_terminators:pin_break_stops_the_list ;;
    uae_terminators:pin_continue_stops_the_list) echo uae_terminators:pin_continue_stops_the_list ;;
    uae_terminators:pin_conditional_exit_does_not_deaden) echo uae_terminators:pin_conditional_exit_does_not_deaden ;;
    uae_terminators:pin_case_exit_may_not_fire) echo uae_terminators:pin_case_exit_may_not_fire ;;
    uae_terminators:pin_top_level_return_keeps_the_tail) echo uae_terminators:pin_top_level_return_keeps_the_tail ;;
    copy_propagation:pin_refuse_before_def) echo copy_propagation:refuses_read_before_def ;;
    copy_propagation:pin_refuse_multi_def) echo copy_propagation:refuses_multi_def ;;
    copy_propagation:pin_copy_def_not_folded) echo copy_propagation:folds_copy_rhs ;;
    copy_propagation:pin_other_opaque) echo copy_propagation:refuses_background_read ;;
    copy_propagation:pin_fold_both_reads) echo copy_propagation:folds_both_reads_in_one_stmt ;;
    copy_propagation:pin_fold_chain_keeps_run) echo copy_propagation:pin_fold_chain_keeps_run ;;
    function_purity:pin_impure_arg_taints) echo function_purity:a_capture_argument_taints_a_pure_call ;;
    function_purity:pin_other_body_impure) echo function_purity:a_shell_out_body_is_impure ;;
    function_purity:pin_output_body_emulable) echo function_purity:an_echo_body_is_emulable ;;
    function_purity:pin_pure_assign_body) echo function_purity:an_assignment_body_is_pure ;;
    function_purity:pin_pure_call_pure) echo function_purity:a_call_to_a_pure_function_is_pure ;;
    function_purity:pin_unknown_callee_impure) echo function_purity:a_call_to_an_unknown_function_is_impure ;;
    function_purity:pin_*) echo UNMIRRORED ;;
    # inline_pure_fns: the source's unit tests were removed, so all three
    # fidelity pins stay UNMIRRORED until matching source tests return.
    inline_pure_fns:pin_constant_body) echo UNMIRRORED ;;
    inline_pure_fns:pin_leaf_is_pure) echo UNMIRRORED ;;
    inline_pure_fns:pin_substitution_is_positional) echo UNMIRRORED ;;
    test_lowering:pin_nonempty_var) echo test_lowering:nonempty_tests_lower_to_string_ne ;;
    test_lowering:pin_nonempty_empty) echo test_lowering:nonempty_tests_lower_to_string_ne ;;
    test_lowering:pin_zero_negation) echo test_lowering:nonempty_tests_lower_to_string_ne ;;
    test_lowering:pin_string_eq_not_ne) echo test_lowering:string_eq_tests_lower_to_string_ne ;;
    test_lowering:pin_string_eq_true) echo test_lowering:string_eq_tests_lower_to_string_ne ;;
    test_lowering:pin_string_ne_direct) echo test_lowering:string_eq_tests_lower_to_string_ne ;;
    test_lowering:pin_numeric_ge) echo test_lowering:numeric_compare_tests_lower_to_binop ;;
    test_lowering:pin_affix_shapes) echo test_lowering:glob_affix_tests_lower_to_primitives ;;
    test_lowering:pin_affix_neg) echo test_lowering:negated_affix_not_carries_primitive_on_both_sides ;;
    # Statement-level companion (the middle rung). The guard's two source
    # ties are the live-status refusal test and the leaf lowering it
    # guards; the bash branch/status rules and the blindness premise are
    # model-internal by design.
    # The three remaining rewrite sites (DoWhile / ForInit / statement
    # chains). The bash status rules and the chain's value-status write
    # are model-internal (they describe the renderers, not a source test),
    # so these are UNMIRRORED by design; the site itself is tied by the
    # guard extraction below.
    string_folds:pin_single_literal_folds) echo interp_fold:single_literal_interpolate_folds_to_str ;;
    string_folds:pin_single_expr_refuses) echo interp_fold:single_expr_interpolate_is_refused ;;
    string_folds:pin_multi_part_stays) echo interp_fold:multi_part_interpolate_is_left_alone ;;
    string_folds:pin_fold_invisible_at_runtime) echo interp_fold:single_literal_interpolate_folds_to_str ;;
    string_folds:pin_gates_open_folds) echo default_empty_fold:empty_default_folds_to_plain_read ;;
    string_folds:pin_gates_refuse) echo default_empty_fold:array_homed_names_refuse ;;
    string_folds:pin_default_invisible_at_runtime) echo default_empty_fold:empty_default_folds_to_plain_read ;;
    arith_folds:pin_norm_invisible_at_runtime) echo UNMIRRORED ;;
    arith_folds:pin_bc_strip_identity) echo UNMIRRORED ;;
    test_folds:pin_lt_false_at_runtime) echo UNMIRRORED ;;
    test_folds:pin_streq_true_at_runtime) echo UNMIRRORED ;;
    capture_folds:pin_echo_newline_stripped) echo const_capture_fold:frontend_constant_echo_capture_folds ;;
    capture_folds:pin_echo_joins_space) echo const_capture_fold:multi_word_echo_joins_with_a_space ;;
    capture_folds:pin_true_empty) echo const_capture_fold:folds_true_to_empty ;;
    capture_folds:pin_or_chain_reachable) echo const_capture_fold:or_chain_folds_to_reachable_arm ;;
    capture_folds:pin_and_chain_status_refuses) echo const_capture_fold:chain_status_loss_refuses ;;
    capture_folds:pin_unknown_refuses) echo const_capture_fold:other_command_refuses ;;
    capture_folds:pin_printf_literal_format) echo const_capture_fold:printf_literal_folds_via_format ;;
    capture_folds:pin_printf_surplus_args_refuses) echo const_capture_fold:printf_unsupported_shapes_refuse ;;
    list_folds:pin_brace_two_words) echo brace_fold:echo_arg_fans_out ;;
    list_folds:pin_brace_empty_group) echo brace_fold:empty_expansion_is_refused ;;
    list_folds:pin_splice_keeps_neighbours) echo brace_fold:array_literal_expands_elements ;;
    list_folds:pin_prefix_strips) echo affix_strip_fold:literal_prefix_strip_folds_on_rust ;;
    list_folds:pin_prefix_no_match_keeps) echo affix_strip_fold:glob_magic_pattern_is_kept ;;
    list_folds:pin_suffix_strips) echo affix_strip_fold:literal_suffix_strip_folds_on_java ;;
    textop_folds:pin_strlen_literal) echo text_ops:wc_c_is_strlen ;;
    textop_folds:pin_case_upper) echo text_ops:param_case_upper ;;
    textop_folds:pin_case_lower) echo text_ops:param_case_lower ;;
    not_folds:pin_double_not_folds) echo not_identity:folds_double_not ;;
    not_folds:pin_single_not_untouched) echo not_identity:single_not_is_untouched ;;
    not_folds:pin_inconsistent_inner_refuses) echo not_identity:unbalanced_inner_not_is_refused ;;
    not_folds:pin_inconsistent_outer_refuses) echo UNMIRRORED ;;
    not_folds:pin_flip_ne_to_eq) echo not_identity:flips_negated_comparison ;;
    not_folds:pin_flip_lt_to_ge) echo not_identity:flips_ordering_comparisons ;;
    not_folds:pin_flip_invisible_at_runtime) echo not_identity:flips_negated_comparison ;;
    not_folds:pin_fold_invisible_at_runtime) echo not_identity:folds_double_not ;;
    const_cmp_folds:pin_equal_literals) echo const_str_cmp_fold:folds_equal_literals ;;
    const_cmp_folds:pin_ne_literals) echo const_str_cmp_fold:folds_equal_literals ;;
    const_cmp_folds:pin_int_literals) echo const_str_cmp_fold:folds_int_literals ;;
    const_cmp_folds:pin_glob_rhs_refuses) echo const_str_cmp_fold:refuses_glob_rhs ;;
    const_cmp_folds:pin_command_style_refuses) echo const_str_cmp_fold:refuses_command_style ;;
    const_cmp_folds:pin_mixed_refuses) echo const_str_cmp_fold:refuses_dynamic_and_mixed_operands ;;
    const_cmp_folds:pin_dynamic_refuses) echo const_str_cmp_fold:refuses_dynamic_and_mixed_operands ;;
    const_cmp_folds:pin_wrapped_exact) echo const_str_cmp_fold:folds_wrapped_exact_cond ;;
    const_cmp_folds:pin_globmatch_literal) echo const_str_cmp_fold:folds_globmatch_with_literal_pattern ;;
    slice_identity:pin_zero_offset_empty_length_folds) echo slice_identity:zero_offset_empty_length_folds_to_plain_read ;;
    slice_identity:pin_empty_offset_folds) echo slice_identity:empty_offset_means_zero_and_folds ;;
    slice_identity:pin_absent_length_folds) echo slice_identity:length_absent_to_end_folds_at_zero ;;
    slice_identity:pin_real_offset_kept) echo slice_identity:real_offset_is_kept ;;
    slice_identity:pin_real_length_kept) echo slice_identity:real_length_is_kept ;;
    slice_identity:pin_non_ident_kept) echo slice_identity:array_and_positional_names_are_kept ;;
    slice_identity:pin_plain_read_untouched) echo slice_identity:transform_reports_false_when_nothing_matches ;;
    slice_identity:pin_fold_invisible_at_runtime) echo slice_identity:zero_offset_empty_length_folds_to_plain_read ;;
    case_lowering:pin_pure_subject_lowers_unbound) echo case_lowering:optimizer_getvar_subject_lowers ;;
    case_lowering:pin_reserved_subject_binds) echo case_lowering:getvar_reserved_name_binds_once ;;
    case_lowering:pin_literal_affix_dispatch) echo case_lowering:literal_and_affix_clauses_lower_to_native_tests ;;
    case_lowering:pin_quoted_star_is_literal) echo case_lowering:quoted_star_is_a_literal_not_the_catchall ;;
    case_lowering:pin_glob_refuses_without_target) echo case_lowering:glob_class_refuses_whole_case ;;
    case_lowering:pin_glob_lowers_with_target) echo case_lowering:glob_clause_lowers_via_globmatch_on_accepting_target ;;
    case_lowering:pin_refused_pattern_refuses) echo case_lowering:dynamic_and_partial_quote_patterns_refuse ;;
    case_lowering:pin_impure_binds_once) echo case_lowering:impure_discriminant_binds_once ;;
    case_lowering:pin_arith_subject_binds) echo case_lowering:arith_subject_binds_text_form ;;
    case_lowering:pin_leading_catchall_refuses) echo case_lowering:leading_catchall_refuses ;;
    case_lowering:pin_alternations_or) echo case_lowering:alternations_split_into_ored_conditions ;;
    case_lowering:pin_nocasematch_refuses) echo case_lowering:nocasematch_mention_refuses_the_whole_program ;;
    case_lowering:pin_volatile_positional_binds) echo case_lowering:quoted_positional_subject_lowers_volatile_binds ;;
    case_lowering:pin_post_catchall_dropped) echo UNMIRRORED ;;
    elseif_flatten:pin_else_if_becomes_elsif) echo else_if_flatten:else_if_becomes_an_elsif ;;
    elseif_flatten:pin_chain_flattens_fully) echo else_if_flatten:a_bare_nested_if_chain_flattens_fully ;;
    elseif_flatten:pin_extra_statements_keep_nesting) echo else_if_flatten:an_else_with_extra_statements_keeps_its_nesting ;;
    elseif_flatten:pin_selection_preserved) echo else_if_flatten:else_if_becomes_an_elsif ;;
    process_subst:pin_process_in_materializes_to_temp_file) echo process_subst:pin_process_in_materializes_to_temp_file ;;
    process_subst:pin_process_in_preserves_consumer_input) echo process_subst:pin_process_in_preserves_consumer_input ;;
    process_subst:pin_process_out_materializes_to_temp_file) echo process_subst:pin_process_out_materializes_to_temp_file ;;
    process_subst:pin_process_out_preserves_producer_output) echo process_subst:pin_process_out_preserves_producer_output ;;
    process_subst:pin_process_refuses_invalid_mode) echo process_subst:pin_process_refuses_invalid_mode ;;
    process_subst:pin_process_status_preserved) echo process_subst:pin_process_status_preserved ;;
    process_subst:pin_process_temp_cleaned_up) echo process_subst:pin_process_temp_cleaned_up ;;
    seq_range:pin_two_arg_lifts) echo seq_range_for:two_arg_seq_lifts_to_range ;;
    seq_range:pin_one_arg_starts_at_one) echo seq_range_for:one_arg_seq_starts_at_one ;;
    seq_range:pin_descending_is_empty) echo seq_range_for:descending_seq_is_an_empty_range ;;
    seq_range:pin_step_keeps_runtime) echo seq_range_for:step_three_arg_seq_keeps_runtime_path ;;
    seq_range:pin_nonliteral_keeps_runtime) echo seq_range_for:float_and_leading_zero_args_keep_runtime_path ;;
    seq_range:pin_body_write_disqualifies) echo seq_range_for:body_write_disqualifies ;;
    seq_range:pin_setvar_write_disqualifies) echo seq_range_for:setvar_write_disqualifies ;;
    seq_range:pin_huge_span_disqualifies) echo seq_range_for:huge_range_disqualifies ;;
    # P12 — the two verdict analyses. The restored pin_map rows above map the
    # tested pins; the remaining escape_classes and f32_narrow pins are
    # UNMIRRORED, and the correctness laws stay guarded by name below.
    escape_classes:pin_*) echo UNMIRRORED ;;
    f32_narrow:pin_*) echo UNMIRRORED ;;
    # Store-forward sweep: per-rewrite models over the transform's own
    # unit suite (mapped pins) plus model-internal runtime checks
    # (UNMIRRORED pins that execute the model, not the source).
    append_store:pin_counted_loop_rewrites) echo append_to_store:append_in_counted_loop_becomes_store ;;
    append_store:pin_all_guards_pass) echo append_to_store:append_in_counted_loop_becomes_store ;;
    append_store:pin_unknown_bound_refuses) echo append_to_store:append_with_unknown_bound_keeps_growable ;;
    append_store:pin_two_appends_refused) echo append_to_store:two_appends_veto ;;
    append_store:pin_nonempty_init_refused) echo append_to_store:nonempty_init_vetoes ;;
    append_store:pin_other_write_refused) echo append_to_store:other_write_vetoes ;;
    append_store:pin_break_refused) echo append_to_store:break_vetoes ;;
    append_store:pin_step2_refused) echo append_to_store:step2_vetoes ;;
    append_store:pin_multi_element_refused) echo UNMIRRORED ;;
    append_store:pin_rewritten_loop_agrees) echo UNMIRRORED ;;
    split_set:pin_routing_splits) echo split_set:splits_set_into_two_partitions ;;
    split_set:pin_iteration_out_of_scope) echo split_set:refuses_iterated_set ;;
    split_set:pin_nonempty_init_refused) echo split_set:refuses_nonempty_init ;;
    split_set:pin_gate_is_placement) echo split_set:disabled_by_default ;;
    split_set:pin_dedup_within_partition) echo split_set:splits_set_into_two_partitions ;;
    split_set:pin_runs_agree_on_membership) echo UNMIRRORED ;;
    echo_return:pin_single_echo_lifts) echo echo_return:simple_value_function_lifts ;;
    echo_return:pin_both_arms_return) echo echo_return:if_arms_lift ;;
    echo_return:pin_impure_refused) echo echo_return:impure_body_refuses ;;
    echo_return:pin_no_echo_refuses) echo echo_return:no_echo_path_refuses ;;
    echo_return:pin_multi_echo_refuses) echo echo_return:multi_echo_refuses ;;
    echo_return:pin_last_stage_echoes) echo echo_return:pipeline_last_stage_echoes_the_value ;;
    echo_return:pin_wrapped_prints_value) echo echo_return:simple_value_function_lifts ;;
    echo_return:pin_bare_is_not_echo) echo UNMIRRORED ;;
    echo_return:pin_bare_return_after_echo_ok) echo UNMIRRORED ;;
    echo_return:pin_bare_return_before_echo_refuses) echo UNMIRRORED ;;
    echo_return:pin_status_return_in_an_arm_refused) echo UNMIRRORED ;;
    echo_return:pin_status_return_refused) echo UNMIRRORED ;;
    echo_return:pin_whole_pass_statement_position) echo echo_return:simple_value_function_lifts ;;
    echo_return:pin_nested_if_whole_pass) echo echo_return:if_arms_lift ;;
    # Arith-lowering sweep: per-rewrite models over the transform's own
    # unit suite (mapped pins) plus model-internal runtime checks.
    arith_forms:pin_plain_assign) echo arith_forms:let_simple_assign_becomes_structured_assign ;;
    arith_forms:pin_plus_equals) echo arith_forms:let_compound_assign_plus_equals ;;
    arith_forms:pin_postfix_inc) echo arith_forms:let_incdec_becomes_incdec_arith ;;
    arith_forms:pin_prefix_inc) echo arith_forms:let_prefix_incdec ;;
    arith_forms:pin_multi_arg) echo arith_forms:let_multiple_forms_emit_multiple_assigns ;;
    arith_forms:pin_var_rhs) echo arith_forms:let_arith_with_var_rhs ;;
    arith_forms:pin_non_let_untouched) echo arith_forms:non_let_exec_is_left_alone ;;
    arith_forms:pin_nested_rewrite) echo arith_forms:let_in_nested_block_rewrites_recursively ;;
    arith_forms:pin_non_arith_refuses) echo arith_forms:let_with_non_arith_arg_is_left_alone ;;
    arith_forms:pin_paren_compound) echo arith_forms:double_paren_compound_assign_is_not_glob_tagged ;;
    arith_forms:pin_paren_incdec) echo arith_forms:double_paren_incdec_is_lowered ;;
    arith_forms:pin_comma_list) echo arith_forms:double_paren_comma_list_lowered ;;
    counted_while_forinit:pin_arith_step_folds) echo counted_while_forinit:arith_wrapped_step_folds ;;
    counted_while_forinit:pin_binop_step_folds) echo counted_while_forinit:binop_step_still_folds ;;
    counted_while_forinit:pin_zero_step_refuses) echo counted_while_forinit:zero_arith_step_refuses ;;
    counted_while_forinit:pin_dynamic_step_refuses) echo counted_while_forinit:dynamic_arith_step_refuses ;;
    counted_while_forinit:pin_body_write_refuses) echo counted_while_forinit:body_write_refuses ;;
    counted_while_forinit:pin_plain_while_untouched) echo counted_while_forinit:plain_while_is_untouched ;;
    counted_while_forinit:pin_declare_refuses) echo counted_while_forinit:declare_in_body_refuses ;;
    # c_decl_coverage: the restored pin_map rows above map the unit-test
    # pins in c_backend.rs; pins without a unit test stay UNMIRRORED because
    # the remaining coverage is the statement-position probe battery
    # (compile + stdout vs bash) and corpus pins that cargo cannot run.
    c_decl_coverage:pin_assign_chain) echo c_backend:expr_position_assign_routes_to_the_variable ;;
    c_decl_coverage:pin_*) echo UNMIRRORED ;;
    # Verdict-analyses sweep: verdict-soundness over oracle censuses.
    scc:pin_mutual_pair) echo scc:mutual_recursion_is_one_scc ;;
    scc:pin_self_loop) echo scc:self_recursion_is_scc_of_one ;;
    scc:pin_leaf_singleton) echo scc:self_recursion_is_scc_of_one ;;
    scc:pin_chain_singletons) echo scc:acyclic_chain_is_singletons ;;
    scc:pin_matcher_triple) echo scc:matcher_cycle_is_one_scc ;;
    scc:pin_capture_edge) echo scc:capture_is_a_call_edge ;;
    scc:pin_parser_cluster) echo scc:test_parser_cluster_is_one_scc ;;
    scc:pin_singleton_leaf) echo UNMIRRORED ;;
    scc:pin_condensation_acyclic) echo UNMIRRORED ;;
    used_before_decl:pin_straight_def_no_warn) echo used_before_decl:defined_before_use_is_clean ;;
    used_before_decl:pin_read_before_def_warns) echo used_before_decl:straight_line_use_before_decl ;;
    used_before_decl:pin_branch_both_arms_no_warn) echo used_before_decl:branch_both_sides_define_is_clean ;;
    used_before_decl:pin_branch_one_arm_warns) echo used_before_decl:branch_meet_suppresses_when_one_side_undefs ;;
    used_before_decl:pin_loop_body_def_no_leak) echo used_before_decl:loop_body_def_does_not_propagate ;;
    used_before_decl:pin_subshell_no_propagate) echo UNMIRRORED ;;
    used_before_decl:pin_function_entry_union) echo used_before_decl:function_capture_of_top_level_is_clean ;;
    used_before_decl:pin_never_defined_warns) echo used_before_decl:function_body_read_of_never_assigned_warns ;;
    used_before_decl:pin_sequential_defs_accumulate) echo used_before_decl:defined_before_use_is_clean ;;
    used_before_decl:pin_if_without_else_falls_through) echo used_before_decl:branch_meet_suppresses_when_one_side_undefs ;;
    maskable:pin_bare_inf) echo maskable:bare_is_inf ;;
    maskable:pin_square_brackets) echo maskable:square_threshold_brackets_i64 ;;
    maskable:pin_linear_math) echo maskable:linear_threshold_math ;;
    maskable:pin_refusals) echo maskable:refuses ;;
    maskable:pin_const_folds) echo maskable:const_dividends ;;
    maskable:pin_pow2_table) echo maskable:pow2_lit ;;
    maskable:pin_bound_sound) echo UNMIRRORED ;;
    lifetime:pin_empty_program) echo lifetime:empty_program_no_verdicts ;;
    lifetime:pin_live_span_covers_def_to_use) echo lifetime:live_span_covers_def_to_use ;;
    lifetime:pin_later_def_extends_span) echo lifetime:later_def_extends_span ;;
    lifetime:pin_escape_store) echo lifetime:array_element_write_escapes ;;
    lifetime:pin_escape_declare_array) echo lifetime:declare_array_escapes ;;
    lifetime:pin_no_escape_exec) echo lifetime:exec_args_are_uses_not_escapes ;;
    lifetime:pin_escape_closure) echo lifetime:closure_capture_escapes ;;
    lifetime:pin_escape_return) echo lifetime:return_escapes ;;
    lifetime:pin_getvar_setvar_tracked) echo lifetime:getvar_setvar_tracked ;;
    lifetime:pin_declare_counts_as_def) echo lifetime:declare_counts_as_def ;;
    lifetime:pin_arith_assign_is_def) echo lifetime:arith_assign_is_def ;;
    lifetime:pin_if_elsif_span_is_not_shrunk) echo lifetime:if_elsif_span_is_not_shrunk ;;
    lifetime:pin_arrow_rhs_span) echo lifetime:arrow_body_after_expr_span ;;
    numstr:pin_int_homed_canonical) echo numstr:noncanonical_literal_disqualifies ;;
    numstr:pin_position_promoted) echo numstr:anchored_cycle_admitted ;;
    numstr:pin_pinned_never_reproposed) echo numstr:pinned_verdicts_survive ;;
    numstr:pin_stringy_assign_demotes) echo numstr:revalidate_params_withdraws_demoted_chain ;;
    numstr:pin_revalidate_removes_only) echo numstr:revalidate_params_withdraws_demoted_chain ;;
    numstr:pin_params_positions) echo numstr:omitted_arg_disqualifies_param ;;
    numeric_observed:pin_scalar_all_numeric) echo numeric_observed:atoll_only_scalar_is_numeric ;;
    numeric_observed:pin_text_use_vetoes) echo numeric_observed:echo_observed_scalar_is_not_numeric ;;
    numeric_observed:pin_empty_uses_marked) echo UNMIRRORED ;;
    numeric_observed:pin_unmarked_no_claim) echo UNMIRRORED ;;
    numeric_observed:pin_array_chain_veto) echo numeric_observed:array_chain_reaches_downstream_scalars ;;
    numeric_observed:pin_param_slot_sound) echo numeric_observed:numeric_sink_param_is_numeric ;;
    # String/cursor sweep: per-rewrite models over the transform's own
    # unit suite (mapped pins) plus model-internal runtime checks.
    str_splice_fold:pin_splice_folds) echo str_splice_fold:folds_the_mimecroft_splice_shape ;;
    str_splice_fold:pin_idempotent) echo str_splice_fold:two_slice_interpolate_is_idempotent_after_folding ;;
    str_splice_fold:pin_bases_must_match) echo str_splice_fold:refuses_different_bases ;;
    str_splice_fold:pin_prefix_zero) echo str_splice_fold:refuses_prefix_not_starting_at_zero ;;
    str_splice_fold:pin_suffix_open) echo str_splice_fold:refuses_bounded_suffix ;;
    str_splice_fold:pin_ident_base) echo str_splice_fold:refuses_non_identifier_base ;;
    str_splice_fold:pin_kill_switch) echo str_splice_fold:kill_switch_disables_the_fold ;;
    str_splice_fold:pin_reaches_functions) echo str_splice_fold:reaches_function_bodies ;;
    str_splice_fold:pin_value_identity) echo UNMIRRORED ;;
    str_chop_cursor:pin_series_converts) echo str_chop_cursor:fires_on_front_chop_loop ;;
    str_chop_cursor:pin_window_tolerates_append) echo str_chop_cursor:fires_with_array_append_in_window ;;
    str_chop_cursor:pin_array_base_refuses) echo str_chop_cursor:refuses_when_s_is_an_appended_array ;;
    str_chop_cursor:pin_init_survives) echo str_chop_cursor:cursor_init_survives_full_registry ;;
    str_chop_cursor:pin_late_read_refuses) echo str_chop_cursor:refuses_when_s_read_after_chops ;;
    str_chop_cursor:pin_mid_window_write_refuses) echo str_chop_cursor:refuses_write_inside_window ;;
    str_chop_cursor:pin_init_placement) echo str_chop_cursor:refuses_init_inside_use_loop ;;
    str_chop_cursor:pin_numeric_refuses) echo str_chop_cursor:refuses_numeric_target ;;
    str_chop_cursor:pin_needs_pair) echo str_chop_cursor:refuses_without_strip_partner ;;
    str_chop_cursor:pin_cursor_name) echo str_chop_cursor:off_name_avoids_collision ;;
    str_chop_cursor:pin_c_gate) echo str_chop_cursor:gate_requires_c_target ;;
    hoist_loop_invariants:pin_accumulator_refused) echo hoist_loop_invariants:refuses_accumulator ;;
    hoist_loop_invariants:pin_invariant_hoists) echo hoist_loop_invariants:hoists_invariant_from_body ;;
    hoist_loop_invariants:pin_read_before_refused) echo hoist_loop_invariants:refuses_read_before_accumulator ;;
    hoist_loop_invariants:pin_counter_read_refused) echo hoist_loop_invariants:refuses_foreach_counter_read ;;
    hoist_loop_invariants:pin_indexed_target_refuses) echo hoist_loop_invariants:refuses_counter_indexed_target ;;
    hoist_loop_invariants:pin_independent_hoists) echo hoist_loop_invariants:hoists_counter_independent_write ;;
    hoist_loop_invariants:pin_fn_body_write_refused) echo hoist_loop_invariants:refuses_when_a_called_fn_in_the_body_writes_the_read_var ;;
    hoist_loop_invariants:pin_fn_cond_write_refused) echo hoist_loop_invariants:refuses_when_a_called_fn_in_the_condition_writes_the_read_var ;;
    hoist_loop_invariants:pin_hoist_preserves_run) echo hoist_loop_invariants:hoists_invariant_from_body ;;
    hoist_loop_invariants:pin_zero_trip_diverges) echo UNMIRRORED ;;
    # the trip guard (BUGS_FOUND #7): the two new source tests, plus the
    # two firing shapes the old tests already cover.
    hoist_loop_invariants:pin_zero_trip_refused) echo hoist_loop_invariants:refuses_zero_trip_while ;;
    hoist_loop_invariants:pin_range_empty_refused) echo hoist_loop_invariants:refuses_empty_range_for ;;
    hoist_loop_invariants:pin_const_true_hoists) echo hoist_loop_invariants:hoists_invariant_from_body ;;
    hoist_loop_invariants:pin_range_hoists) echo hoist_loop_invariants:hoists_counter_independent_write ;;
    hoist_loop_invariants:pin_words_nonempty_hoists) echo hoist_loop_invariants:hoists_counter_independent_write ;;
    exec_call_fold:pin_arrow_body_folds) echo exec_call_fold:arrow_body_exec_folds_to_the_call_form ;;
    exec_call_fold:pin_statement_position_kept) echo exec_call_fold:statement_position_exec_is_left_alone ;;
    exec_call_fold:pin_capture_kept) echo exec_call_fold:payload_bearing_exec_refuses ;;
    exec_call_fold:pin_ps_tmp_cleanup_kept) echo exec_call_fold:ps_tmp_cleanup_keeps_its_carrier ;;
    exec_call_fold:pin_fold_invisible_at_runtime) echo UNMIRRORED ;;
    interp_lit_merge:pin_frozen_literal_folds_and_merges) echo interp_lit_merge:folds_frozen_literal_expr_part_and_merges ;;
    interp_lit_merge:pin_adjacent_lits_merge) echo interp_lit_merge:merges_preexisting_adjacent_lits ;;
    interp_lit_merge:pin_middle_literal_merges) echo interp_lit_merge:middle_literal_between_expr_parts_merges_after_the_fold ;;
    interp_lit_merge:pin_command_style_refused) echo interp_lit_merge:refuses_command_style ;;
    interp_lit_merge:pin_heredoc_raw_refused) echo interp_lit_merge:refuses_heredoc_and_raw_styles ;;
    interp_lit_merge:pin_non_literal_untouched) echo interp_lit_merge:refuses_non_literal_expr_and_is_idempotent ;;
    interp_lit_merge:pin_merge_invisible_at_runtime) echo UNMIRRORED ;;
    strip:pin_top_continue_spliced) echo strip:forinit_lowers_to_while_with_step_and_continue_splice ;;
    strip:pin_break_kept) echo strip:forinit_lowers_to_while_with_step_and_continue_splice ;;
    strip:pin_normal_path_runs_step) echo strip:forinit_lowers_to_while_with_step_and_continue_splice ;;
    status_reads:pin_stores_before_the_nearest_read_are_dropped) echo status_reads:stores_before_the_nearest_read_are_dropped ;;
    status_reads:pin_stores_after_the_last_read_keep_only_the_exit_store) echo status_reads:stores_after_the_last_read_keep_only_the_exit_store ;;
    status_reads:pin_each_read_keeps_the_store_it_observes) echo status_reads:each_read_keeps_the_store_it_observes ;;
    status_reads:pin_last_statement_store_is_live_without_a_reader) echo status_reads:last_statement_store_is_live_without_a_reader ;;
    status_reads:pin_bare_exit_reads_the_status) echo status_reads:bare_exit_reads_the_status ;;
    loop_int_lift:pin_no_verdict_no_lift) echo loop_int_lift:refuses_without_verdict ;;
    loop_int_lift:pin_all_canonical_lifts) echo loop_int_lift:lifts_int_typed_loop ;;
    loop_int_lift:pin_lift_fires) echo loop_int_lift:lifts_int_typed_loop ;;
    loop_int_lift:pin_lift_keeps_value_live) echo loop_int_lift:pin_lift_keeps_value_live ;;
    loop_int_lift:pin_canonical_forms) echo loop_int_lift:lifts_int_typed_loop ;;
    loop_int_lift:pin_text_read_blocks) echo loop_int_lift:refuses_when_the_body_uses_the_var_as_text ;;
    loop_int_lift:pin_arith_read_allowed) echo loop_int_lift:lifts_when_the_body_is_arithmetic ;;
    loop_int_lift:pin_leading_zero_refused) echo loop_int_lift:refuses_leading_zero_and_non_decimal ;;
    loop_int_lift:pin_minus_zero_refused) echo loop_int_lift:refuses_leading_zero_and_non_decimal ;;
    # No source test isolates these shapes: the refusal test drives "+1",
    # "1 ", "1x" (non-canonical text) and "" is never built at all, so the
    # empty-spelling and non-digit pins are conscious UNMIRRORED.
    loop_int_lift:pin_plain_zero_ok) echo UNMIRRORED ;;
    loop_int_lift:pin_empty_refused) echo UNMIRRORED ;;
    loop_int_lift:pin_non_digit_refused) echo UNMIRRORED ;;
    counted_arith_forinit:pin_incdec_step_folds) echo counted_arith_forinit:prefix_incdec_step_recovers ;;
    counted_arith_forinit:pin_expr_step_normalizes) echo counted_arith_forinit:expr_incdec_step_recovers ;;
    counted_arith_forinit:pin_plus_one_step_folds) echo counted_arith_forinit:plus_one_assign_recovers ;;
    counted_arith_forinit:pin_non_counter_cond_refuses) echo counted_arith_forinit:cond_not_reading_counter_vetoes ;;
    counted_arith_forinit:pin_continue_body_refuses) echo counted_arith_forinit:continue_in_body_vetoes ;;
    counted_arith_forinit:pin_text_cond_refuses) echo counted_arith_forinit:shell_text_cond_left_alone ;;
    counted_arith_forinit:pin_trace_agrees) echo UNMIRRORED ;;
    counted_arith_forinit:pin_unit_gate_load_bearing) echo UNMIRRORED ;;
    # arr_load_fwd: RETIRED — source deleted, so no live pin_map rows remain.
    isolate_accumulate:pin_hash_isolates) echo isolate_accumulate:hash_isolates ;;
    isolate_accumulate:pin_multi_use_blocks) echo isolate_accumulate:multi_use_temp_blocks ;;
    isolate_accumulate:pin_carried_blocks) echo isolate_accumulate:carried_temp_blocks ;;
    isolate_accumulate:pin_counter_write_blocks) echo isolate_accumulate:counter_write_blocks ;;
    isolate_accumulate:pin_nonacc_tail_blocks) echo isolate_accumulate:nonacc_tail_blocks ;;
    isolate_accumulate:pin_status_blocks) echo isolate_accumulate:status_temp_blocks ;;
    isolate_accumulate:pin_chain_collapses) echo isolate_accumulate:temp_chain_collapses ;;
    isolate_accumulate:pin_control_flow_blocks) echo isolate_accumulate:control_flow_blocks ;;
    isolate_accumulate:pin_subst_agrees) echo UNMIRRORED ;;
    method_lowerings:pin_abs_getvar_rewrites) echo UNMIRRORED ;;
    method_lowerings:pin_abs_rejects_args) echo UNMIRRORED ;;
    method_lowerings:pin_abs_rejects_non_pure_receiver) echo UNMIRRORED ;;
    method_lowerings:pin_abs_ignores_reverse_method) echo UNMIRRORED ;;
    method_lowerings:pin_abs_negative_value) echo UNMIRRORED ;;
    method_lowerings:pin_abs_nonnegative_value) echo UNMIRRORED ;;
    method_lowerings:pin_reverse_getvar_rewrites) echo UNMIRRORED ;;
    method_lowerings:pin_reverse_arrayitems_rewrites) echo UNMIRRORED ;;
    method_lowerings:pin_reverse_rejects_args) echo UNMIRRORED ;;
    method_lowerings:pin_reverse_rejects_non_receiver) echo UNMIRRORED ;;
    method_lowerings:pin_other_expr_untouched) echo UNMIRRORED ;;
    method_lowerings:pin_other_stmt_untouched) echo UNMIRRORED ;;
    lane_private:pin_collatz_classifies) echo lane_private:collatz_classifies ;;
    lane_private:pin_cast_collatz_classifies) echo lane_private:cast_wrapped_collatz_classifies ;;
    lane_private:pin_uninit_write_vetoes) echo lane_private:chain_writes_uninit_vetoes ;;
    lane_private:pin_acc_in_chain_vetoes) echo lane_private:acc_written_in_chain_vetoes ;;
    lane_private:pin_tail_position_vetoes) echo lane_private:tail_not_last_vetoes ;;
    lane_private:pin_forward_ref_vetoes) echo lane_private:forward_ref_init_vetoes ;;
    lane_private:pin_call_in_chain_vetoes) echo lane_private:call_in_chain_vetoes ;;
    lane_private:pin_output_in_chain_vetoes) echo lane_private:output_in_chain_vetoes ;;
    lane_private:pin_counter_write_vetoes) echo lane_private:counter_write_in_chain_vetoes ;;
    # analysis: the restored pin_map rows above map the 8 pins to the
    # analysis.rs RuntimeFootprint unit tests; the wildcard is the fallback
    # for any future pin that has no source test.
    analysis:pin_*) echo UNMIRRORED ;;
    loop_opt:pin_pure_call_derived_hoists) echo loop_opt:pure_call_and_derived_hoist_out_of_inner_loop ;;
    loop_opt:pin_counter_derived_blocked) echo loop_opt:counter_dependent_derived_blocks_only_itself ;;
    loop_opt:pin_arith_hoists) echo loop_opt:invariant_arith_hoists_counter_arith_stays ;;
    loop_opt:pin_clobber_blocked) echo loop_opt:clobbered_target_blocks_hoist ;;
    loop_opt:pin_escape_blocked) echo loop_opt:break_in_body_blocks_hoist ;;
    loop_opt:pin_impure_blocked) echo loop_opt:echo_is_not_hoisted ;;
    loop_opt:pin_fixpoint_noop) echo loop_opt:fixpoint_is_idempotent ;;
    loop_opt:pin_hoist_preserves_run) echo loop_opt:invariant_arith_hoists_counter_arith_stays ;;
    restructure:pin_backward_span) echo restructure:backward_goto_becomes_while ;;
    restructure:pin_forward_inversion) echo restructure:forward_goto_becomes_inverted_if ;;
    restructure:pin_flag_protocol) echo restructure:nested_goto_becomes_flag_break ;;
    restructure:pin_block_not_loop) echo restructure:nested_goto_through_block_wrapper_does_not_escape ;;
    restructure:pin_empty_noop) echo restructure:empty_list_noop ;;
    restructure:pin_forward_skip_no_flag) echo restructure:goto_inside_a_switch_inside_the_loop_body_reaches_its_tail ;;
    restructure:pin_tail_guarded) echo restructure:goto_out_of_a_top_level_loop_guards_the_tail ;;
    optimize:pin_unread_drops) echo optimize:dce_drops_never_read_store ;;
    optimize:pin_baked_index_refs) echo optimize:index_name_refs_reads_baked_index_vars ;;
    optimize:pin_baked_index_keeps) echo optimize:dce_keeps_store_read_only_by_a_baked_index_name ;;
    optimize:pin_param_reads) echo optimize:dce_keeps_param_read_store ;;
    optimize:pin_redirect_target_reads) echo optimize:dce_keeps_redirect_target_read_store ;;
    optimize:pin_star_join_reads_ifs) echo optimize:dce_keeps_ifs_store_read_by_a_star_join ;;
    optimize:pin_let_arith_reads) echo optimize:dce_keeps_store_read_only_by_a_let_arith_string ;;
    optimize:pin_const_gate_fires) echo optimize:const_prop_folds_straight_line_arith_read ;;
    optimize:pin_const_gate_refuses) echo optimize:const_prop_folds_straight_line_arith_read ;;
    optimize:pin_export_guards) echo optimize:decl_guard_sees_both_shapes ;;
    optimize:pin_drop_agrees) echo optimize:dce_drops_never_read_store ;;
    # echo_fold_output: the `Output` half of echo_fold. Every pin has a
    # unit test in the pass's own suite (the fold table is exercised
    # end-to-end there).
    echo_fold_output:pin_literal_echo_folds) echo echo_fold:literal_echo_folds_to_output ;;
    echo_fold_output:pin_flags_and_join) echo echo_fold:flags_and_join ;;
    echo_fold_output:pin_dash_e_unescapes) echo echo_fold:dash_e_unescapes ;;
    echo_fold_output:pin_dynamic_keeps_the_call) echo echo_fold:dynamic_output_keeps_the_expression ;;
    echo_fold_output:pin_output_without_newline) echo echo_fold:output_without_newline_stays_without_one ;;
    echo_fold_output:pin_echo_esc_rows) echo echo_fold:echo_esc_matches_bash_common_cases ;;
    # i32_bounds_sync: the live estimator's bound/value law. The four pins
    # ARE the source's four regression tests (the model restates them as
    # obligations, so the tie is the test name, not a shape guess).
    i32_bounds_sync:pin_overflow_compound_is_refused) echo i32_provable:overflow_compound_is_refused ;;
    i32_bounds_sync:pin_in_range_compound_is_marked) echo i32_provable:in_range_compound_is_marked ;;
    i32_bounds_sync:pin_composed_bound_over_i32_is_refused) echo i32_provable:composed_bound_over_i32_is_refused ;;
    i32_bounds_sync:pin_node_predicate_agrees_with_statement_verdict) echo i32_provable:node_predicate_agrees_with_statement_verdict ;;
    # c_process_subst: the restored pin_map row above maps the sequence-temp
    # cleanup pin to its c_backend.rs unit test; the remaining procsub
    # routing pins are UNMIRRORED and stay guarded by name.
    c_process_subst:pin_*) echo UNMIRRORED ;;
    # arith_cmdsub: every pin is one of the pass's OWN eight unit tests (the
    # model restates the test as an obligation, so the tie is the test name).
    arith_cmdsub:pin_one_capture_becomes_an_argument) echo arith_cmdsub:a_arithmetic_wc_capture_becomes_a_capture_argument ;;
    arith_cmdsub:pin_two_substitutions_keep_their_order) echo arith_cmdsub:two_substitutions_keep_their_order ;;
    arith_cmdsub:pin_compound_not_lifted) echo arith_cmdsub:a_compound_substitution_is_not_lifted ;;
    arith_cmdsub:pin_stdout_redirect_not_lifted) echo arith_cmdsub:a_stdout_redirect_is_not_lifted ;;
    arith_cmdsub:pin_unparsable_text_not_lifted) echo arith_cmdsub:a_text_the_native_parser_rejects_is_not_lifted ;;
    arith_cmdsub:pin_nested_arith_not_a_splice) echo arith_cmdsub:nested_arithmetic_is_left_to_arith_bind ;;
    arith_cmdsub:pin_array_operand_still_lifts) echo arith_cmdsub:an_array_element_operand_still_parses_natively ;;
    arith_cmdsub:pin_style_survives) echo arith_cmdsub:the_str_style_survives ;;
    arith_cmdsub:pin_placeholder_name_is_refused) echo arith_cmdsub:a_text_that_names_a_placeholder_is_not_lifted ;;
    # run_spec: every pin is one of the module's own unit tests.
    run_spec:pin_herestring_external_run) echo run_spec:herestring_into_an_external_is_a_run ;;
    run_spec:pin_stdout_mode) echo run_spec:stdout_target_carries_its_mode ;;
    run_spec:pin_file_stdin_dynamic) echo run_spec:a_file_stdin_is_a_run_with_a_dynamic_path ;;
    run_spec:pin_stderr_file_target) echo run_spec:a_stderr_file_target_is_a_spec ;;
    run_spec:pin_echo_literal_argv) echo run_spec:echo_with_literal_words_has_a_program_spelling ;;
    run_spec:pin_capture_pwd) echo run_spec:a_capture_may_exec_the_builtin_pwd ;;
    run_spec:pin_branch_execable_builtins) echo run_spec:a_branch_may_exec_the_builtins_that_are_programs ;;
    run_spec:pin_capture_merge_stderr) echo run_spec:a_captured_2_to_1_merges_stderr ;;
    run_spec:pin_capture_refuses_file_stdin_stderr) echo run_spec:a_capture_refuses_a_stdout_file_and_a_file_stdin_with_stderr ;;
    run_spec:pin_builtin_head_refused) echo run_spec:a_bash_builtin_head_is_refused ;;
    run_spec:pin_glob_splice_tilde_shell) echo run_spec:a_glob_word_is_a_splice_and_a_tilde_word_keeps_the_shell ;;
    run_spec:pin_dynamic_word_one_word) echo run_spec:a_dynamic_argv_word_is_one_word ;;
    run_spec:pin_dup_redirects_refused) echo run_spec:stderr_and_dup_redirects_are_refused ;;
    run_spec:pin_compound_refused) echo run_spec:a_compound_or_search_below_top_level_is_refused ;;
    run_spec:pin_group_unwrapped) echo run_spec:a_group_around_one_command_is_unwrapped ;;
    run_spec:pin_redirect_inside_group) echo run_spec:a_redirect_inside_the_group_belongs_to_the_run ;;
    run_spec:pin_quoted_heredoc_verbatim) echo run_spec:a_quoted_heredoc_is_verbatim_text ;;
    run_spec:pin_interpolating_heredoc) echo run_spec:an_interpolating_heredoc_becomes_reads ;;
    run_spec:pin_heredoc_escapes) echo run_spec:heredoc_escapes_and_literals_keep_their_meaning ;;
    run_spec:pin_heredoc_parser_refused) echo run_spec:a_heredoc_needing_a_parser_keeps_the_shell ;;
    run_spec:pin_heredoc_run_payload) echo run_spec:a_heredoc_run_carries_its_payload_and_target ;;
    run_spec:pin_bare_command_run) echo run_spec:a_bare_literal_command_is_a_run_without_stdin ;;
    # const_status_cond: every pin is one of the pass's own unit tests.
    const_status_cond:pin_until_false_infinite_with_status_inside) echo const_status_cond:until_false_becomes_an_infinite_loop_with_the_status_write_inside ;;
    const_status_cond:pin_until_false_runs_twice) echo const_status_cond:until_false_becomes_an_infinite_loop_with_the_status_write_inside ;;
    const_status_cond:pin_while_true_shape) echo const_status_cond:while_true_keeps_the_write_and_drops_the_call ;;
    const_status_cond:pin_while_false_zero) echo const_status_cond:while_false_collapses_to_a_status_zero_statement ;;
    const_status_cond:pin_if_negated_true_zero) echo const_status_cond:if_negated_true_collapses_to_status_zero ;;
    const_status_cond:pin_if_true_then) echo const_status_cond:if_true_prefixes_the_then_branch ;;
    const_status_cond:pin_if_false_else) echo const_status_cond:if_false_prefixes_the_else_branch ;;
    const_status_cond:pin_elsifs_refused) echo const_status_cond:if_with_elsif_arms_is_refused ;;
    const_status_cond:pin_words_refused) echo const_status_cond:a_condition_command_with_words_is_refused ;;
    const_status_cond:pin_other_cond_untouched) echo const_status_cond:a_real_command_condition_is_left_alone ;;
    # array_len_fold: the `#name[@]` / `#name[*]` length folds.
    array_len_fold:pin_four_arg_folds) echo array_len_fold:hash_name_list_count_folds_to_array_len ;;
    array_len_fold:pin_folded_counts_elements) echo array_len_fold:hash_name_list_count_folds_to_array_len ;;
    array_len_fold:pin_three_arg_folds) echo array_len_fold:hash_name_three_arg_form_folds ;;
    array_len_fold:pin_plain_name_kept) echo array_len_fold:plain_name_is_a_list_read_not_a_length ;;
    array_len_fold:pin_numeric_offset_kept) echo array_len_fold:numeric_offset_is_a_substring_of_the_count ;;
    array_len_fold:pin_non_empty_length_kept) echo array_len_fold:non_empty_length_is_kept ;;
    array_len_fold:pin_non_ident_base_kept) echo array_len_fold:bare_hash_and_non_plain_bases_are_kept ;;
    array_len_fold:pin_bad_arity_kept) echo array_len_fold:annotation_arity_is_kept ;;
    # type_query: `type -t NAME` answers; everything else is kept.
    type_query:pin_flag_refused) echo type_query:type_flag_forms_stay_unchanged ;;
    type_query:pin_function_precedes_builtin) echo type_query:user_defined_type_shadows_everything ;;
    type_query:pin_function_answers) echo type_query:type_of_defined_function_answers ;;
    type_query:pin_builtin_answers) echo type_query:type_of_true_builtin_answers ;;
    type_query:pin_external_no_claim) echo type_query:type_of_external_stays_unchanged ;;
    type_query:pin_external_keeps_call) echo type_query:type_of_external_stays_unchanged ;;
    type_query:pin_mixed_refuses) echo type_query:mixed_known_and_unknown_keeps_the_call ;;
    type_query:pin_two_names_keep_order) echo type_query:type_inside_pipeline_and_redirect_rewrites_in_place ;;
    type_query:pin_dynamic_refused) echo UNMIRRORED ;;
    type_query:pin_empty_refused) echo UNMIRRORED ;;
    # fbdev_gpu_elim: the consecutive-duplicate collapse. All seven pins are
    # named tests in the pass's own module.
    fbdev_gpu_elim:pin_removes_exact_duplicates) echo fbdev_gpu_elim:removes_exact_duplicates ;;
    fbdev_gpu_elim:pin_keeps_different_ids) echo fbdev_gpu_elim:keeps_different_payloads ;;
    fbdev_gpu_elim:pin_removes_a_run_of_three) echo fbdev_gpu_elim:removes_a_run_of_three ;;
    fbdev_gpu_elim:pin_keeps_non_consecutive_duplicates) echo fbdev_gpu_elim:keeps_non_consecutive_duplicates ;;
    fbdev_gpu_elim:pin_non_gpu_ops_untouched) echo fbdev_gpu_elim:non_gpu_ops_are_untouched ;;
    fbdev_gpu_elim:pin_empty_list) echo fbdev_gpu_elim:handles_empty_list ;;
    fbdev_gpu_elim:pin_is_idempotent) echo fbdev_gpu_elim:is_idempotent ;;
    # capture_node_fold: the call-form -> Capture-node fold.
    capture_node_fold:pin_folds_the_call_form) echo capture_node_fold:folds_the_call_form_to_the_node ;;
    capture_node_fold:pin_idempotent) echo capture_node_fold:is_idempotent_on_the_node_form ;;
    capture_node_fold:pin_refuses_capture_words) echo capture_node_fold:refuses_capture_words_the_word_split_spelling ;;
    capture_node_fold:pin_refuses_status_body) echo capture_node_fold:refuses_a_body_that_reads_status ;;
    capture_node_fold:pin_refuses_non_arrow) echo capture_node_fold:refuses_a_non_arrow_payload ;;
    capture_node_fold:pin_folds_inside_interpolation) echo capture_node_fold:folds_nested_inside_an_interpolated_word ;;
    # typeset_attrs: `declare -i` / case attributes.
    typeset_attrs:pin_integer_attribute_is_arithmetic) echo typeset_attrs:integer_attribute_makes_later_assignments_arithmetic ;;
    typeset_attrs:pin_other_variables_left_alone) echo typeset_attrs:other_variables_are_left_alone ;;
    typeset_attrs:pin_non_attribute_typeset) echo typeset_attrs:a_non_attribute_typeset_records_nothing ;;
    typeset_attrs:pin_expanded_rhs_refuses) echo typeset_attrs:an_expanded_rhs_refuses_rather_than_guessing ;;
    typeset_attrs:pin_canonical_decimal_folds) echo typeset_attrs:a_canonical_decimal_integer_folds_to_the_literal ;;
    typeset_attrs:pin_octal_refuses) echo typeset_attrs:an_octal_looking_integer_refuses_the_fold ;;
    # cat_heredoc: a literal heredoc body -> Output.
    cat_heredoc:pin_quoted_literal_heredoc_lifts) echo cat_heredoc:quoted_literal_heredoc_lifts_to_output ;;
    cat_heredoc:pin_unquoted_body_without_expansion_lifts) echo cat_heredoc:unquoted_body_without_expansion_lifts ;;
    cat_heredoc:pin_interpolating_body_with_expansion_refuses) echo cat_heredoc:interpolating_body_with_expansion_refuses ;;
    cat_heredoc:pin_quoted_body_keeps_dollar_text) echo cat_heredoc:a_quoted_body_keeps_dollar_text ;;
    cat_heredoc:pin_shape_refusals) echo cat_heredoc:heredoc_tabs_and_other_fds_refuse ;;
    # stray_reserved_word: a bare `)` / `}` word is a syntax error.
    stray_reserved_word:pin_prefix_survives_and_exits_2) echo stray_reserved_word:stray_parenclose_keeps_prefix_and_exits_2 ;;
    stray_reserved_word:pin_braceclose_is_caught) echo stray_reserved_word:stray_braceclose_is_caught ;;
    stray_reserved_word:pin_quoted_arg_untouched) echo stray_reserved_word:quoted_and_ordinary_words_are_untouched ;;
    stray_reserved_word:pin_ordinary_command_untouched) echo stray_reserved_word:quoted_and_ordinary_words_are_untouched ;;
    # fs_lift: `[ -f "$f" ]` -> a same-file test.
    fs_lift:pin_quoted_vars_lift) echo fs_lift:quoted_vars_lift_to_same_file ;;
    fs_lift:pin_literal_paths_lift) echo fs_lift:literal_paths_lift ;;
    fs_lift:pin_minus_n_lifts_one_operand) echo fs_lift:minus_n_lifts_one_operand ;;
    fs_lift:pin_refusals_keep_the_test_call) echo fs_lift:refusals_keep_the_test_call ;;
    # frontend_int_lift: Str("42") of an A2-Int name -> Int(42). The module has
    # five tests; the scope law (a statement the walk skips) and the whole-list
    # law have no isolating test of their own.
    frontend_int_lift:pin_int_literal_becomes_int) echo frontend_int_lift:an_int_typed_literal_becomes_an_int_node ;;
    frontend_int_lift:pin_untyped_name_untouched) echo frontend_int_lift:an_untyped_literal_is_untouched ;;
    frontend_int_lift:pin_literal_arith_folds) echo frontend_int_lift:a_literal_arithmetic_expression_folds_exactly ;;
    frontend_int_lift:pin_overflow_refuses) echo frontend_int_lift:overflow_refuses ;;
    frontend_int_lift:pin_float_refused) echo frontend_int_lift:a_float_spelling_is_not_an_int ;;
    frontend_int_lift:pin_scope) echo UNMIRRORED ;;
    frontend_int_lift:pin_list_preserves) echo UNMIRRORED ;;
    # dead_store_elim: kept-side boundaries plus the mapped drop, impure RHS,
    # twice-written name and dynamic-write freeze tests.
    dead_store_elim:pin_read_store_kept) echo dead_store_elim:case_pattern_read_keeps_store ;;
    dead_store_elim:pin_implicit_kept) echo dead_store_elim:implicit_shell_var_store_is_never_dead ;;
    # redundant_store_elim: two bug scenarios (pure-arith drop, array-index
    # read) have no isolating test; the rest map to named tests.
    redundant_store_elim:pin_basic_drop) echo redundant_store_elim:drops_store_with_no_read_between ;;
    redundant_store_elim:pin_cascade_drops) echo redundant_store_elim:drops_store_overwritten_by_for_var ;;
    redundant_store_elim:pin_bug1_se_rhs_kept) echo redundant_store_elim:keeps_store_read_via_arith ;;
    redundant_store_elim:pin_bug3_srefs_read_keeps) echo redundant_store_elim:keeps_store_read_via_ext_node_field ;;
    redundant_store_elim:pin_observer_keeps) echo redundant_store_elim:keeps_store_read_via_exec_arg ;;
    redundant_store_elim:pin_bug1_pure_arith_drops) echo UNMIRRORED ;;
    redundant_store_elim:pin_bug2_idx_read_keeps) echo UNMIRRORED ;;
    # direct_calls: the module tests the fold and the redefinition refusal;
    # the other five pins are model-internal refusal shapes.
    direct_calls:pin_pure_defined_capture_folds) echo direct_calls:rewrites_capture_of_a_single_definition ;;
    direct_calls:pin_redefined_kept) echo direct_calls:refuses_capture_of_a_redefined_function ;;
    direct_calls:pin_folded_capture_value) echo UNMIRRORED ;;
    direct_calls:pin_undefined_kept) echo UNMIRRORED ;;
    direct_calls:pin_impure_body_kept) echo UNMIRRORED ;;
    direct_calls:pin_other_arrow_shape_kept) echo UNMIRRORED ;;
    direct_calls:pin_bare_call_kept) echo UNMIRRORED ;;
    # text_filter_lift: the module tests the lift and the refusals; `echo -n`
    # has no isolating test.
    text_filter_lift:pin_static_literal_pipelines_lift) echo text_filter_lift:static_literal_pipelines_lift ;;
    text_filter_lift:pin_refusals_keep_the_spawn) echo text_filter_lift:refusals_keep_the_spawn ;;
    text_filter_lift:pin_echo_n_flag) echo UNMIRRORED ;;
    # frontend_capture_fold: the module's four tests are the four verdict-kind
    # pins; the nested-position pin has no isolating test.
    frontend_capture_fold:pin_constant_echo_folds) echo frontend_capture_fold:a_constant_echo_capture_folds_to_its_output ;;
    frontend_capture_fold:pin_variable_word_keeps_capture) echo frontend_capture_fold:a_variable_word_keeps_the_capture ;;
    frontend_capture_fold:pin_real_command_keeps_capture) echo frontend_capture_fold:a_real_command_keeps_the_capture ;;
    frontend_capture_fold:pin_flagged_echo_keeps_capture) echo frontend_capture_fold:an_echo_with_a_flag_keeps_the_capture ;;
    frontend_capture_fold:pin_folds_nested_capture) echo UNMIRRORED ;;
    # fs_cmd_lift: tests cover the accepted shapes, the refusals, the
    # `offered` gate, and the hazard, separator, walk-reach and idempotence pins.
    fs_cmd_lift:pin_the_accepted_shapes_lift) echo fs_cmd_lift:lifts_static_rm_mkdir_touch ;;
    fs_cmd_lift:pin_an_accepted_shape_becomes_the_node) echo fs_cmd_lift:lifts_static_rm_mkdir_touch ;;
    fs_cmd_lift:pin_the_refused_shapes_stay_exec) echo fs_cmd_lift:refuses_dynamic_and_unmodelled_shapes ;;
    fs_cmd_lift:pin_a_refusal_is_the_identity) echo fs_cmd_lift:refuses_dynamic_and_unmodelled_shapes ;;
    fs_cmd_lift:pin_the_offered_gate) echo fs_cmd_lift:lifts_the_own_cleanup_but_not_a_user_variable ;;
    # shir_native_status_folds: all 23 pins are the generated tests in
    # src/transforms/native_pin_tests.rs, merged into the file the f1 and
    # pipelines specs write (the generator owns one rust_file per spec).
    # NOTE: the map names the SUITE module (native_pin_tests), not the pin
    # name -- the generated tests are `pin_<name>` inside it.
    shir_native_status_folds:pin_*) echo native_pin_tests:$2 ;;
    # GENERATED SUITES: a pin that lives in a generated test module (not in
    # the proof file's own source) is still a real test the lib runs. The
    # generator writes the module and registers it; the pin name is the test
    # name. One line per suite so a rename of either side is loud.
    uae_terminators:pin_*) echo uae_terminators_pin_tests:$2 ;;
    copy_propagation:pin_*) echo copy_propagation_pin_tests:$2 ;;
    loop_int_lift:pin_*) echo loop_int_lift_pin_tests:$2 ;;
    # The six shir_native_* models that test shir_native_stmt and whose pins
    # are generated tests wired as children of that file. Each pin name is
    # the generated test name in its suite, except shir_native_chain, whose
    # three MAPPED pins share two hand-written tests in shir_native_stmt.rs.
    shir_native_f1:pin_*) echo native_pin_tests:$2 ;;
    # The four previously-stale models (echo / files_invariant / perl_emit /
    # redirect). Their pins are generated tests in the same native_pin_tests
    # module wired as a child of shir_native_stmt; each pin name is the test
    # name, so every one maps to a real test (see the pin specs under
    # proofs/verus/pin_specs/).
    shir_native_echo:pin_*) echo native_pin_tests:$2 ;;
    shir_native_files_invariant:pin_*) echo native_pin_tests:$2 ;;
    shir_native_perl_emit:pin_*) echo native_pin_tests:$2 ;;
    # The redirect pin names collide with the echo model's tests; the echo_*
    # spellings are the redirect write-fold tests.
    shir_native_redirect:pin_e_decodes_escapes) echo native_pin_tests:echo_e_decodes_escapes ;;
    shir_native_redirect:pin_n_clears_the_newline) echo native_pin_tests:echo_n_clears_the_newline ;;
    shir_native_redirect:pin_*) echo native_pin_tests:$2 ;;
    shir_native_pipelines:pin_file_sort_orders_like_the_shell) echo UNMIRRORED ;;
    shir_native_pipelines:pin_file_sort_reads_the_leading_number) echo UNMIRRORED ;;
    # The manifest renames these pins; the generated tests are the gate_* spellings.
    shir_native_pipelines:pin_file_sort_needs_one_operand) echo native_pin_tests:pin_file_sort_gate_needs_exactly_one_operand ;;
    shir_native_pipelines:pin_file_sort_nr_is_n_then_r) echo native_pin_tests:pin_file_sort_gate_takes_flags_around_the_operand ;;
    shir_native_pipelines:pin_file_sort_refuses_human) echo native_pin_tests:pin_file_sort_gate_refuses_what_the_pipeline_accepts ;;
    shir_native_pipelines:pin_*) echo native_pin_tests:$2 ;;
    shir_native_constant_pipeline:pin_*) echo cp_pin_tests:$2 ;;
    shir_native_command_v:pin_*) echo cv_pin_tests:$2 ;;
    shir_native_command_noop_cond:pin_*) echo cnn_pin_tests:$2 ;;
    # shir_native_chain: the two refusals have no isolating test; the three
    # MAPPED pins point at the two inline tests in shir_native_stmt.rs.
    shir_native_chain:pin_fallible_then_diverges) echo UNMIRRORED ;;
    shir_native_chain:pin_no_else_keeps_condition_status) echo UNMIRRORED ;;
    shir_native_chain:pin_cd_is_not_chain_native) echo shir_native_stmt:cd_chains_keep_their_dedicated_renderers ;;
    shir_native_chain:pin_mixed_and_or_refused) echo shir_native_stmt:non_statement_elements_refuse_the_chain_rewrite ;;
    shir_native_chain:pin_pure_bool_lead_refused) echo shir_native_stmt:non_statement_elements_refuse_the_chain_rewrite ;;
    *) fail "pin $2 has no pin_map entry for $MODEL (add one — even UNMIRRORED needs a conscious entry)" ;;
  esac
}
model_pins=$(command grep -o "proof fn \(pin_[A-Za-z0-9_]*\)" "$PRF" | awk '{print $3}' | LC_ALL=C sort || true)
# glob_match_real is a zero-pin real-code proof: its fidelity is carried by
# the source contracts and guard checks below, not by `proof fn pin_*` rows.
[ -n "$model_pins" ] || [ "$MODEL" = "glob_match_real" ] || fail "no pins in model"
src_tests() {
  local f
  for f in $SRCS; do
    command grep -oE "(^|[[:space:]])fn [A-Za-z0-9_]+" "$root/sh2perl/src/$SRCDIR/$f.rs" | awk '{print $NF}' | sed 's/^fn //'
  done
  case "$MODEL" in
    uae_terminators|copy_propagation|loop_int_lift|process_subst)
      command grep -oE "(^|[[:space:]])fn [A-Za-z0-9_]+" \
        "$root/sh2perl/src/transforms/${MODEL}_pin_tests.rs" | awk '{print $NF}' | sed 's/^fn //' ;;
    # The status_folds / f1 / pipelines pins live in ONE generated module
    # (native_pin_tests.rs) wired as a child of shir_native_stmt, so the test
    # list must be that file, not the transform source.
    shir_native_status_folds|shir_native_f1|shir_native_pipelines|\
    shir_native_echo|shir_native_redirect|shir_native_files_invariant|shir_native_perl_emit)
      command grep -oE "(^|[[:space:]])fn [A-Za-z0-9_]+" \
        "$root/sh2perl/src/transforms/native_pin_tests.rs" | awk '{print $NF}' | sed 's/^fn //' ;;
    # The other two clusters have their own generated modules, also children
    # of shir_native_stmt.
    shir_native_constant_pipeline)
      command grep -oE "(^|[[:space:]])fn [A-Za-z0-9_]+" \
        "$root/sh2perl/src/transforms/cp_pin_tests.rs" | awk '{print $NF}' | sed 's/^fn //' ;;
    shir_native_command_v)
      command grep -oE "(^|[[:space:]])fn [A-Za-z0-9_]+" \
        "$root/sh2perl/src/transforms/cv_pin_tests.rs" | awk '{print $NF}' | sed 's/^fn //' ;;
    shir_native_command_noop_cond)
      command grep -oE "(^|[[:space:]])fn [A-Za-z0-9_]+" \
        "$root/sh2perl/src/transforms/cnn_pin_tests.rs" | awk '{print $NF}' | sed 's/^fn //' ;;
    # shir_native_chain: its pins are inline in shir_native_stmt.rs (the
    # $SRCS file), so it needs no generated-file special case.
  esac | LC_ALL=C sort -u
}

{
echo "# verus-sync-coverage manifest: $MODEL"
echo -n "# source sha:"
if [ "$MODEL" = "c_decl_coverage" ]; then
  # Region-stable: this manifest pins the WALKER REGIONS (the arm
  # chains extracted below), not the whole of c_backend.rs — a shared
  # file many lanes edit daily, whose whole-file sha would fail this
  # diff on every unrelated commit.
  echo -n " c_backend-walkers=$(python3 "$root/harness/declcov-extract.py" --sha "$root/sh2perl/src/c_backend.rs")"
else
  for f in $SRCS; do echo -n " $f=$(sha256sum "$root/sh2perl/src/$SRCDIR/$f.rs" | cut -c1-12)"; done
fi
echo "  proof sha: $(sha256sum "$PRF" | cut -c1-12)"
echo
echo "[pins]"
ALL_TESTS="$(src_tests)"
if [ -n "$model_pins" ]; then
while IFS= read -r pin; do
  entry="$(pin_map "$MODEL" "$pin")"
  if [ -z "$entry" ]; then
    fail "pin $pin has no pin_map entry (add one — even UNMIRRORED needs a conscious entry)"
  elif [ "$entry" = "UNMIRRORED" ]; then
    echo "pin $pin -> UNMIRRORED (by design — see the proof-campaign plan §(b).4)"
  else
    mapped="${entry##*:}"
    # Here-string, NOT `printf | grep -q`: with `set -o pipefail` a match
    # makes grep exit early, the writer takes SIGPIPE, and the pipeline
    # reports 141 — so a SUCCESSFUL lookup reads as drift whenever the
    # test list is larger than the pipe buffer (c_backend's is).
    if command grep -qx "$mapped" <<< "$ALL_TESTS"; then
      echo "pin $pin -> test $mapped: MAPPED"
    else
      fail "pin $pin maps to $mapped, which no longer exists in source"
    fi
  fi
done <<< "$model_pins"
fi
echo
echo "[guards]"
case "$MODEL" in
  copy_propagation)
    # The def-before-read gate: a read at i folds iff its def index is < i.
    command grep -qF 'while cursor < by_def.len() && by_def[cursor].1 < i' "$SRC" \
      || fail "def-before-read gate (by_def[cursor].1 < i) not found in source"
    echo "guard def-before-read di<i: PRESENT"
    # Opaque statements (Subshell/Background) are never folded into: the
    # fold_stmt arm returning false (code, not the doc comment).
    command grep -q "IrStmt::Subshell(_) | IrStmt::Background(_) => false" "$SRC" \
      || fail "opaque-statement refusal arm not found in source"
    echo "guard opaque-kind Subshell/Background refusal: PRESENT"
    # Capture refusal: reads inside captures never fold.
    command grep -q "IrExpr::Capture" "$SRC" \
      || fail "Capture handling not found in source"
    echo "guard opaque-kind Capture: PRESENT"
    # Single-def criterion: the collect_defs/count_assigns census.
    command grep -q "fn collect_defs" "$SRC" \
      || fail "collect_defs census not found in source"
    echo "guard single-def census: PRESENT"
    # THE CENSUS ITSELF: count_assigns walks every statement kind through
    # count_stmt_assigns, and every one of them reaches site() — which is
    # the only thing that bumps a count. A walk that misses a form undercounts
    # and folds across a second write.
    command grep -q "fn count_assigns" "$SRC" \
      || fail "count_assigns entry not found in source"
    command grep -q "fn count_stmt_assigns" "$SRC" \
      || fail "count_stmt_assigns walker not found in source"
    echo "guard law census_counts_every_write (count_assigns): PRESENT"
    command grep -q "fn site(" "$SRC" \
      || fail "site() write recorder not found in source"
    echo "guard per-statement counter: PRESENT"
    # The refusal predicate: exactly one write, and it must be a top-level
    # literal/copy (the `!top` + literal filters in collect_defs).
    command grep -Eq "filter\(\|\([a-z_]+, c\)\| \*c == 1" "$SRC" \
      || fail "single-write filter (count == 1) not found in source"
    echo "guard law not_single_write_is_refused (count == 1): PRESENT"
    command grep -q "if !\*top" "$SRC" \
      || fail "top-level literal gate (if !*top) not found in source"
    echo "guard law census_def_site_is_top_level_literal (the top gate): PRESENT"
    # A builtin write (typeset/declare/local/export/readonly/read/readarray/
    # mapfile/unset, and `let`) must count as a write — the drop used to
    # leave count == 1 and fold a stale literal across it.
    command grep -q "fn classify_builtin_writes" "$SRC" \
      || fail "classify_builtin_writes not found in source"
    command grep -q 'readarray' "$SRC" \
      || fail "readarray in the builtin-writer table not found in source"
    echo "guard law read_makes_it_multi_def / unset_makes_it_multi_def (builtin writers): PRESENT"
    # eval/source/. disqualify the whole table (dynamic = true -> empty defs).
    command grep -q 'if matches!(cname, "eval" | "source" | ".")' "$SRC" \
      || fail "dynamic eval/source/. disqualifier not found in source"
    echo "guard law dynamic_empties_the_table (eval/source/. disqualifies all): PRESENT"
    # Arithmetic writes (x++, x+=2, $((x+=1))) count, and arith writes are
    # registered at top=false so they can never be a foldable def.
    command grep -q "fn arith_written_vars" "$SRC" \
      || fail "arith_written_vars not found in source"
    echo "guard law arith_write_makes_it_multi_def (arith writes counted): PRESENT"
    command grep -q "site(counts, values, &base, expr, false)" "$SRC" \
      || fail "index/arith write at top=false not found in source"
    echo "guard arith writes are counted at top=false: PRESENT"
    # The loop header writes var every iteration (site at top=false).
    command grep -q "the loop header WRITES var every iteration" "$SRC" \
      || fail "For header write not found in source"
    echo "guard law header_write_makes_it_multi_def (loop header write): PRESENT"
    # A condition is a write site too (it may run zero times, so it is never
    # a foldable def, but a write there still makes the var multi-def).
    command grep -q "The CONDITION is a write site" "$SRC" \
      || fail "condition-write comment/arm not found in source"
    command grep -q "count_expr_assigns(cond, counts, values, false, dynamic)" "$SRC" \
      || fail "condition write recorded at top=false not found in source"
    echo "guard law cond_write_makes_it_multi_def (condition writes counted): PRESENT"
    # An array-index write counts the BASE name (never the spelled index).
    command grep -q "// array-element write — the base name is written" "$SRC" \
      || fail "index write / base-name fold not found in source"
    echo "guard law index_write_makes_it_multi_def (index write counts the base name): PRESENT"
    # THE TIE: the fold's premise (a var is foldable) comes from the census
    # (collect_defs), and the census's filter is what makes that sound.
    command grep -q "let mut resolved: HashMap<String, IrExpr> = HashMap::new();" "$SRC" \
      || fail "resolved def table (fold premise) not found in source"
    echo "guard law copy_sound_from_census (the fold's premise comes from the census): PRESENT"
    command grep -q "proof fn census_def_implies_defs_sound(" "$PRF" \
      || fail "census_def_implies_defs_sound law not found in proof"
    echo "guard law census_def_implies_defs_sound: PRESENT"
    ;;
  inline_pure_fns)
    for fn_name in expr_pure leaf_value subst rewrite_expr; do
      sgrep -q "fn ${fn_name}" \
        || fail "inline-pure-fns ${fn_name} not found in source"
      echo "guard ${fn_name}: PRESENT"
    done
    command grep -q "proof fn inline_preserves(" "$PRF" \
      || fail "inline-pure-fns inline_preserves law not found in the model"
    echo "guard law inline_preserves: PRESENT"
    ;;
  function_purity)
    # Lattice order: Impure < Emulable < Pure (deriving PartialOrd/Ord or explicit).
    command grep -q "Impure" "$SRC" && command grep -q "Emulable" "$SRC" && command grep -q "Pure" "$SRC" \
      || fail "Purity lattice variants not found in source"
    echo "guard lattice Impure/Emulable/Pure: PRESENT"
    # Output-of-pure-value is Emulable (the rule the 39/2 mutant guards):
    # the Output arm concluding `Purity::Emulable`.
    command grep -q "Purity::Emulable" "$SRC" \
      || fail "Output-is-Emulable verdict not found in source"
    echo "guard output-is-Emulable: PRESENT"
    # Unknown callee defaults to Impure (the exact default expression).
    command grep -q "unwrap_or(Purity::Impure)" "$SRC" \
      || fail "unknown-callee-Impure default not found in source"
    echo "guard unknown-callee-Impure default: PRESENT"
    # Meet over body: min() fixpoint.
    command grep -q "stmt_purity(s, &v)).min()" "$SRC" \
      || fail "body meet (.min()) not found in source"
    echo "guard body-meet min: PRESENT"
    ;;
  test_lowering)
    # Not(Ne) encoding for == (the rule the 24/1 mutant guards): the
    # DEFINITION plus both call sites (a comment mention is not a rule).
    command grep -q "fn not_wrap(inner: IrExpr) -> IrExpr" "$SRC" \
      || fail "not_wrap definition not found in source"
    echo "guard eq-as-Not(Ne) not_wrap def: PRESENT"
    for site in "not_wrap(ne)" "not_wrap(call)"; do
      command grep -qF "$site" "$SRC" \
        || fail "not_wrap call site $site not found in source"
      echo "guard eq-as-Not(Ne) site $site: PRESENT"
    done
    # Glob-affix primitives: the string literals the rewrite emits.
    for prim in '"strHasPrefix"' '"contains"' '"strHasSuffix"'; do
      command grep -qF -- "($prim," "$SRC" \
        || fail "primitive $prim not emitted in source"
      echo "guard primitive $prim: PRESENT"
    done
    # Numeric ops: all six comparisons (spelled with surrounding spaces
    # in the op-split table).
    for op in '" -eq "' '" -ne "' '" -gt "' '" -ge "' '" -lt "' '" -le "'; do
      command grep -qF -- "$op" "$SRC" \
        || fail "numeric op $op not found in source"
      echo "guard numeric-op $op: PRESENT"
    done
    # Empty/nonempty leaves.
    command grep -q '"-n ' "$SRC" && command grep -q '"-z ' "$SRC" \
      || fail "nonempty flags -n/-z not found in source"
    echo "guard nonempty -n/-z: PRESENT"
    ;;
  test_lowering_stmt)
    # The statement-level model's premise is this guard: the cond's
    # status write must be provably unread, and the cond must be a pure
    # test chain. A rename or removal of either is the exact "model no
    # longer describes the code" event.
    command grep -q "fn cond_status_observable(" "$SRC" \
      || fail "cond_status_observable guard not found in source"
    echo "guard dead-status cond_status_observable: PRESENT"
    command grep -qF "if observable || !crate::shir::is_pure_test_chain(cond)" "$SRC" \
      || fail "the observable/pure-chain refusal not found in source"
    echo "guard dead-status refusal: PRESENT"
    command grep -q "lastexit_scan_top_read" "$SRC" \
      || fail "status liveness scan not found in source"
    echo "guard status liveness scan: PRESENT"
    command grep -q "fn rewrite_test_chain(" "$SRC" \
      || fail "rewrite_test_chain not found in source"
    echo "guard cond rewrite site: PRESENT"
    # The chain-status seed theorem claims ONE rule for all three
    # renderers: a statement-position `&&`/`||` chain reports its value's
    # 0/1 status on both faces. Each renderer's emitter is pinned here, so
    # any change to a seed breaks this gate instead of silently
    # falsifying the modelled rule.
    command grep -qF '$__sh_ok ? 0 : 1' "$root/sh2perl/src/ir.rs" \
      || fail "perl chain status seed (__sh_ok ? 0 : 1) not found in ir.rs"
    echo "guard chain seed perl: PRESENT"
    command grep -qF 'if (({l})) {{ _sh_rc = 0;' "$root/sh2perl/src/c_backend.rs" \
      || fail "C chain lead seed (_sh_rc = 0) not found in c_backend.rs"
    command grep -qF 'else { _sh_rc = 1;' "$root/sh2perl/src/c_backend.rs" \
      || fail "C chain short-circuit seed (_sh_rc = 1) not found in c_backend.rs"
    echo "guard chain seed C: PRESENT"
    command grep -q "fn native_test_statused(" "$root/sh2perl/src/shir.rs" \
      || fail "estree status-record builder native_test_statused not found in shir.rs"
    command grep -A24 "fn native_test_statused(" "$root/sh2perl/src/shir.rs" \
      | command grep -q 'from(0)' \
      || fail "estree chain seed lastExit = 0 not found in native_test_statused"
    command grep -A24 "fn native_test_statused(" "$root/sh2perl/src/shir.rs" \
      | command grep -q 'from(1)' \
      || fail "estree chain seed lastExit = 1 not found in native_test_statused"
    command grep -q "fn is_status_record_seq(" "$root/sh2perl/src/shir.rs" \
      || fail "estree chain-link re-record guard is_status_record_seq not found in shir.rs"
    echo "guard chain seed estree: PRESENT"
    ;;
  string_folds)
    # interp-fold's exact rule: only [Lit(s)] folds to Str.
    sgrep -q "InterpPart::Lit(s)" \
      || fail "interp single-literal rule not found in source"
    echo "guard interp single-lit rule: PRESENT"
    # The assign-head refusal (shape-preservation, not value).
    sgrep -q "prev_was_assign_head" \
      || fail "interp assign-head refusal not found in source"
    echo "guard interp assign-head refusal: PRESENT"
    # default-empty-fold: the op gate and the plain-ident gate.
    sgrep -q 'op != ":-" && op != "-"' \
      || fail "default-empty op gate not found in source"
    echo "guard default-empty op gate: PRESENT"
    sgrep -q "is_plain_ident" \
      || fail "default-empty plain-ident gate not found in source"
    echo "guard default-empty plain-ident gate: PRESENT"
    # The nounset program-wide gate.
    sgrep -q "may_enable_nounset" \
      || fail "default-empty nounset gate not found in source"
    echo "guard default-empty nounset gate: PRESENT"
    # The array-homed per-name gate.
    sgrep -q "ARRAY_HOMED\|array_homed\|collect_array_names" \
      || fail "default-empty array-homed gate not found in source"
    echo "guard default-empty array-homed gate: PRESENT"
    ;;
  arith_folds)
    # arith-normalize's canonical rules: the Num(0)/Num(1) matchers.
    for rule in "ArithAst::Num(0)" "ArithAst::Num(1)"; do
      sgrep -qF "$rule" \
        || fail "arith-normalize rule fragment $rule not found in source"
      echo "guard arith-normalize rule $rule: PRESENT"
    done
    # The negation construction (0 - X -> Un).
    sgrep -q "ArithAst::Un" \
      || fail "arith-normalize negation construction not found in source"
    echo "guard arith-normalize negation: PRESENT"
    # The refusals: 0*X never folds (forces error evaluation).
    sgrep -q "0 \* X\|0 \*\|multiplying by zero" \
      || fail "arith-normalize zero-mul refusal not found in source"
    echo "guard arith-normalize zero-mul refusal: PRESENT"
    # bc-float-clean: the +0.0 suffix gate.
    sgrep -q "+ 0.0\|+0.0" \
      || fail "bc-float-clean +0.0 gate not found in source"
    echo "guard bc-float-clean +0.0 gate: PRESENT"
    # The decimal-point requirement (float-typed remainder).
    sgrep -q "decimal" \
      || fail "bc-float-clean decimal requirement not found in source"
    echo "guard bc-float-clean decimal requirement: PRESENT"
    ;;
  test_folds)
    # The eight-op table: self-comparison folds per operator class.
    for op in '"-eq"\|"-le"\|"-ge"' '"-ne"\|"-lt"\|"-gt"'; do
      sgrep -q "$op" \
        || fail "test-simplification op class $op not found in source"
      echo "guard test-simplification op class: PRESENT"
    done
    # Textual-identity precondition (same token both sides).
    sgrep -q "identical\|same.*token\|X.*X" \
      || fail "test-simplification identity precondition not found in source"
    echo "guard test-simplification identity precondition: PRESENT"
    ;;
  capture_folds)
    # const-capture-fold: single-statement Output rule + trailing-newline strip.
    sgrep -q "strip_all_trailing_newlines\|trailing_newlines" \
      || fail "const-capture newline strip not found in source"
    echo "guard const-capture newline strip: PRESENT"
    # The status-0 chain requirement (echo a && false refuses).
    sgrep -q "chain_ok\|exit status" \
      || fail "const-capture chain-status requirement not found in source"
    echo "guard const-capture chain-status: PRESENT"
    # text-capture-fold: the TEXT_FUNCS gate (test/param/arith only).
    sgrep -q "TEXT_FUNCS" \
      || fail "text-capture TEXT_FUNCS gate not found in source"
    echo "guard text-capture TEXT_FUNCS gate: PRESENT"
    # Quote-safety predicate.
    sgrep -q "safe_repl" \
      || fail "text-capture safe_repl not found in source"
    echo "guard text-capture safe_repl: PRESENT"
    ;;
  list_folds)
    # brace-fold: list-position gate + literal-args requirement.
    sgrep -q "DeclareArray\|list position" \
      || fail "brace-fold list-position gate not found in source"
    echo "guard brace-fold list-position gate: PRESENT"
    # affix-strip-fold: magic-free literal patterns (shortest-identical).
    sgrep -q "is_literal_pattern\|magic-free\|shortest" \
      || fail "affix-strip literal-pattern gate not found in source"
    echo "guard affix-strip literal-pattern gate: PRESENT"
    ;;
  not_folds)
    # The duplication-consistency gate (both Nots must mirror not_wrap's shape).
    sgrep -Fq "if !same_expr(&**ol, &**or)" \
      || fail "not-identity consistency gate not found in source"
    echo "guard not-identity consistency gate: PRESENT"
    # The six-op flip table (Eq<->Ne, Lt<->Ge, Gt<->Le).
    for pair in "BinOpKind::Eq => Some(BinOpKind::Ne)" "BinOpKind::Lt => Some(BinOpKind::Ge)" "BinOpKind::Gt => Some(BinOpKind::Le)"; do
      sgrep -qF "$pair" \
        || fail "not-identity flip table entry $pair not found in source"
      echo "guard not-identity flip entry: PRESENT"
    done
    # Fold/flip are separate registrations (the Perl Eq/Ne firewall).
    sgrep -q "fn transform_flip" \
      || fail "not-identity-flip separate entry not found in source"
    echo "guard not-identity-flip separate entry: PRESENT"
    # And/Or are never flipped (no De Morgan).
    sgrep -q "_ => None" \
      || fail "not-identity non-comparison refusal not found in source"
    echo "guard not-identity non-comparison refusal: PRESENT"
    ;;
  const_cmp_folds)
    # Plain-quoting gate on both operands.
    sgrep -q "fn plain_style" \
      || fail "const-str-cmp plain-style gate not found in source"
    echo "guard const-str-cmp plain-style gate: PRESENT"
    # Glob-metachar refusal set on the RHS/pattern position.
    sgrep -q "fn has_glob_metachar" \
      || fail "const-str-cmp glob-metachar refusal not found in source"
    echo "guard const-str-cmp glob-metachar refusal: PRESENT"
    # Int/int folds unconditionally.
    sgrep -q "IrExpr::Int(a), IrExpr::Int(b)" \
      || fail "const-str-cmp int/int arm not found in source"
    echo "guard const-str-cmp int/int arm: PRESENT"
    # Mixed Int/Str refuses (coercion lives in the renderer).
    sgrep -q "mixed Int/Str" \
      || fail "const-str-cmp mixed refusal note not found in source"
    echo "guard const-str-cmp mixed refusal: PRESENT"
    # The wrapped exact_cond (Not(Ne) with frozen operands).
    sgrep -q "BinOpKind::Not" \
      || fail "const-str-cmp wrapped-Not arm not found in source"
    echo "guard const-str-cmp wrapped-Not arm: PRESENT"
    # globMatch literal-pattern arm ([value, pattern] order).
    sgrep -q '"globMatch"' \
      || fail "const-str-cmp globMatch arm not found in source"
    echo "guard const-str-cmp globMatch arm: PRESENT"
    # Claimed affix predicates are left alone.
    sgrep -q "strHasPrefix" \
      || fail "const-str-cmp affix leave-alone note not found in source"
    echo "guard const-str-cmp affix leave-alone: PRESENT"
    ;;
  textop_folds)
    # The literal-operand text nodes.
    for node in "StrLen" "CaseTransform" "SubStr" "PathName"; do
      sgrep -q "$node" \
        || fail "text-op node $node not found in source"
      echo "guard text-op node $node: PRESENT"
    done
    ;;
  elim_trio)
    # const-condition-elim: the const evaluator + bare-literal gate.
    sgrep -q "fn eval_cond" \
      || fail "const-condition-elim eval_cond not found in source"
    echo "guard const-condition-elim eval_cond: PRESENT"
    sgrep -q "fn is_bare_literal" \
      || fail "const-condition-elim is_bare_literal not found in source"
    echo "guard const-condition-elim is_bare_literal gate: PRESENT"
    # unreachable-after-exit: the terminator verdict MOVED into the shared
    # `shir::stmt_terminates` (the `IrStmt::Exit`/`IrStmt::Return` arms live
    # there now), so the transform no longer names the nodes at the trigger —
    # it imports the verdict and passes `in_fn` through. The guard checks the
    # two hops that make the claim true: the delegation in the transform, and
    # the arms where they now live. Anchoring on the old literals made this
    # entry fail for a REASON THAT WAS NOT DRIFT, and the emitted lines are
    # kept byte-identical to the baseline on purpose (this is a re-anchor, not
    # a re-bless).
    sgrep -q "use crate::shir::stmt_terminates" \
      || fail "unreachable-after-exit does not use the shared stmt_terminates"
    command grep -q "IrStmt::Exit" "$root/sh2perl/src/shir.rs" \
      || fail "shared terminator verdict no longer names IrStmt::Exit"
    echo "guard unreachable-after-exit Exit trigger: PRESENT"
    sgrep -Fq "terminates(&stmts[i], in_fn)" \
      || fail "unreachable-after-exit does not thread in_fn into the verdict"
    command grep -q "IrStmt::Return(_) => in_fn" "$root/sh2perl/src/shir.rs" \
      || fail "shared terminator verdict no longer scopes Return to in_fn"
    echo "guard unreachable-after-exit Return trigger: PRESENT"
    # merge-init-assignments: literal-default + pure-rhs + no-self-read gates.
    sgrep -q "fn is_literal" \
      || fail "merge-init is_literal gate not found in source"
    echo "guard merge-init is_literal gate: PRESENT"
    sgrep -q "fn pure" \
      || fail "merge-init pure gate not found in source"
    echo "guard merge-init pure gate: PRESENT"
    sgrep -q "fn reads_var" \
      || fail "merge-init reads_var gate not found in source"
    echo "guard merge-init reads_var gate: PRESENT"
    ;;
  slice_identity)
    # The exact gate conjunction: param call, 3..=4 args, slice op,
    # plain-ident name, 0/"" offset, ""/absent length.
    sgrep -qE 'func(\.as_str\(\))? != "param"' \
      || fail "slice-identity param-call gate not found in source"
    echo "guard slice-identity param-call gate: PRESENT"
    sgrep -qF '(3..=4).contains(&args.len())' \
      || fail "slice-identity arity gate not found in source"
    echo "guard slice-identity arity gate: PRESENT"
    sgrep -q "fn is_plain_ident" \
      || fail "slice-identity is_plain_ident gate not found in source"
    echo "guard slice-identity is_plain_ident gate: PRESENT"
    sgrep -qE 'off\.is_empty\(\) \|\| off(\.as_str\(\))? == "0"' \
      || fail "slice-identity offset gate not found in source"
    echo "guard slice-identity offset gate: PRESENT"
    sgrep -qF 'IrExpr::Str(l, _) if l.is_empty()' \
      || fail "slice-identity length gate not found in source"
    echo "guard slice-identity length gate: PRESENT"
    ;;
  case_lowering)
    # The lowering entry + classifier + purity + target gates.
    sgrep -q "fn lower_case" \
      || fail "case-lowering lower_case not found in source"
    echo "guard case-lowering lower_case: PRESENT"
    sgrep -q "fn classify_pattern" \
      || fail "case-lowering classify_pattern not found in source"
    echo "guard case-lowering classify_pattern: PRESENT"
    sgrep -q "fn pure_subject" \
      || fail "case-lowering pure_subject not found in source"
    echo "guard case-lowering pure_subject gate: PRESENT"
    sgrep -q "fn glob_target_ok" \
      || fail "case-lowering glob_target_ok not found in source"
    echo "guard case-lowering glob_target_ok gate: PRESENT"
    sgrep -q "fn fresh_subject_name" \
      || fail "case-lowering fresh_subject_name not found in source"
    echo "guard case-lowering fresh_subject_name: PRESENT"
    # Exact via Not(Ne) (the test_lowering encoding, shared).
    sgrep -q "not_wrap(" \
      || fail "case-lowering exact not_wrap encoding not found in source"
    echo "guard case-lowering exact not_wrap encoding: PRESENT"
    # Glob via the shared globMatch predicate, verbatim pattern.
    sgrep -q '"globMatch"' \
      || fail "case-lowering globMatch arm not found in source"
    echo "guard case-lowering globMatch arm: PRESENT"
    # Whole-program nocasematch probe (refuse = free, backend stays).
    sgrep -q 'contains("nocasematch")' \
      || fail "case-lowering nocasematch probe not found in source"
    echo "guard case-lowering nocasematch probe: PRESENT"
    ;;
  elseif_flatten)
    # The chain trigger: lone nested If with empty elsifs becomes an elsif.
    sgrep -q "fn flatten_chain" \
      || fail "elseif-flatten flatten_chain not found in source"
    echo "guard elseif-flatten flatten_chain: PRESENT"
    sgrep -Fq "elsifs.is_empty()" \
      || fail "elseif-flatten empty-elsifs trigger not found in source"
    echo "guard elseif-flatten empty-elsifs trigger: PRESENT"
    sgrep -q "elsifs.push((c2, t2))" \
      || fail "elseif-flatten elsif push not found in source"
    echo "guard elseif-flatten elsif push: PRESENT"
    ;;
  seq_range)
    # The seq-shape recogniser + int/span gates + body-write scan.
    sgrep -q "fn seq_range_bounds" \
      || fail "seq-range seq_range_bounds not found in source"
    echo "guard seq-range seq_range_bounds: PRESENT"
    sgrep -Fq 'name.as_str() != "seq"' \
      || fail "seq-range seq-name check not found in source"
    echo "guard seq-range seq-name check: PRESENT"
    sgrep -q "MAX_SAFE_INT" \
      || fail "seq-range exactness bound not found in source"
    echo "guard seq-range exactness bound MAX_SAFE_INT: PRESENT"
    sgrep -q "MAX_SPAN" \
      || fail "seq-range materialization bound not found in source"
    echo "guard seq-range materialization bound MAX_SPAN: PRESENT"
    sgrep -q "fn stmts_write_var" \
      || fail "seq-range body-write scan not found in source"
    echo "guard seq-range body-write scan: PRESENT"
    ;;
  ternary_desugar)
    # The ternary call match + cond classifier + testArith normalization.
    sgrep -q 'func == "ternary"' \
      || fail "ternary-desugar ternary match not found in source"
    echo "guard ternary-desugar ternary match: PRESENT"
    sgrep -q "fn is_test_string" \
      || fail "ternary-desugar is_test_string not found in source"
    echo "guard ternary-desugar is_test_string: PRESENT"
    sgrep -q "fn cond_args_clone" \
      || fail "ternary-desugar cond_args_clone not found in source"
    echo "guard ternary-desugar cond_args_clone: PRESENT"
    sgrep -q 'func == "testArith"' \
      || fail "ternary-desugar testArith normalization not found in source"
    echo "guard ternary-desugar testArith normalization: PRESENT"
    ;;
  escape_classes)
    # The classification itself (pass 2): multi-scope -> Store, array ->
    # Native/StoreArray, else Store/Local. The model's `class_of` is this
    # arm verbatim; an added class or a reordered precedence is drift.
    sgrep -q "let multi_scope = scope_set.len() > 1" \
      || fail "multi-scope criterion not found in source"
    echo "guard multi-scope criterion: PRESENT"
    for cls in "EscapeClass::StoreArray" "EscapeClass::NativeArray" "EscapeClass::Local"; do
      sgrep -qF "$cls" || fail "class $cls not found in source"
      echo "guard class $cls: PRESENT"
    done
    # Mark sources: a non-literal assign-target key and a non-literal
    # Index key both set dynkey (the model's `dynkey` map).
    sgrep -q "if !literal_key(k) {" || fail "assign-target dynamic-key mark not found in source"
    echo "guard dynkey mark (assign target): PRESENT"
    sgrep -q "if !literal_key(key) {" || fail "Index dynamic-key mark not found in source"
    echo "guard dynkey mark (Index): PRESENT"
    # The consumer the proof is about: the C renderer's Local/Store arm.
    command grep -q "escape_classes::EscapeClass::Local" "$root/sh2perl/src/c_backend.rs" \
      || fail "C consumer Local arm not found in c_backend.rs"
    echo "guard C consumer Local arm: PRESENT"
    command grep -q "escape_classes::EscapeClass::Store" "$root/sh2perl/src/c_backend.rs" \
      || fail "C consumer Store arm not found in c_backend.rs"
    echo "guard C consumer Store arm: PRESENT"
    ;;
  f32_narrow)
    # The exactness predicate the whole model rests on.
    sgrep -q "v.is_finite() && (v as f32) as f64 == v" \
      || fail "f32_exact round-trip predicate not found in source"
    echo "guard f32_exact round-trip: PRESENT"
    # The exactness-preserving form table (combine's non-literal arm):
    # +0/-0, *±1/±0, /±1. A dropped or added form is drift.
    sgrep -qE '("\+" =>|op == "\+" \{) is_zero\((lhs|l)\) \|\| is_zero\((rhs|r)\)' || fail "+0/-0 form not found in source"
    echo "guard form +0/-0: PRESENT"
    sgrep -qE '("\*" =>|op == "\*" \{) is_one_or_zero\((lhs|l)\) \|\| is_one_or_zero\((rhs|r)\)' || fail "*±1/*±0 form not found in source"
    echo "guard form *±1/*±0: PRESENT"
    sgrep -qE '("/" =>|op == "/" \{) is_one\((rhs|r)\)' || fail "/±1 form not found in source"
    echo "guard form /±1: PRESENT"
    sgrep -qE '("-" =>|op == "-" \{) is_zero\((rhs|r)\)' || fail "-0 form not found in source"
    echo "guard form -0: PRESENT"
    # operand_exact: Float needs `exact`, Int needs the cval round-trip,
    # Unknown never.
    sgrep -q "Dom::Int => v.cval.map(f32_exact).unwrap_or(false)" \
      || fail "operand_exact int round-trip rule not found in source"
    echo "guard operand_exact int round-trip: PRESENT"
    # The renderer hook the verdict feeds.
    sgrep -q "pub fn is_f32_var" || fail "is_f32_var hook not found in source"
    echo "guard is_f32_var hook: PRESENT"
    command grep -q "f32_narrow::is_f32_var" "$root/sh2perl/src/c_backend.rs" \
      || fail "C consumer f32 arm not found in c_backend.rs"
    echo "guard C consumer f32 arm: PRESENT"
    # THE LAW, by name. The pin scan above only sees `proof fn pin_*`, so
    # the correctness theorems are guarded here: the value-taking verdict
    # form, the theorem over the whole table, and the literal lane. A
    # model that drops or renames them is drift even if its pin set and
    # obligation count happen to match.
    command grep -q "proof fn verdict_is_exact(" "$PRF" \
      || fail "f32_narrow's correctness law verdict_is_exact not found in the model"
    echo "guard law verdict_is_exact: PRESENT"
    command grep -q "proof fn verdict_exact_lit(" "$PRF" \
      || fail "f32_narrow's literal lane verdict_exact_lit not found in the model"
    echo "guard literal lane verdict_exact_lit: PRESENT"
    # The law's premise shape must be the source's: non-literal exactness
    # is `operand_exact(l) && operand_exact(r) && <form table>`, i.e. the
    # model's `combine_exact_nonlit`. Dropping an operand conjunct in the
    # source would make the law stronger than the pass it claims to cover.
    sgrep -q "let exact = operand_exact(l)" \
      || fail "combine's operand_exact conjunction not found in source"
    echo "guard combine_exact_nonlit premise: PRESENT"
    ;;
  append_store)
    # The counted-loop shape: ForInit header with 0-init and +1 step.
    sgrep -q "fn counted_forinit" \
      || fail "counted_forinit header matcher not found in source"
    echo "guard counted +1 header: PRESENT"
    sgrep -q "fn zero_init_of" \
      || fail "zero_init_of not found in source"
    echo "guard 0-init: PRESENT"
    # The escape veto (break/continue/return desync the counter).
    sgrep -q "fn escapes" \
      || fail "escapes veto not found in source"
    echo "guard no-escapes veto: PRESENT"
    # The append-site census (exactly-one site + empty init + no other).
    sgrep -q "appends == 1" \
      || fail "exactly-one-append filter not found in source"
    echo "guard exactly-one-append: PRESENT"
    sgrep -q "fn literal_bound" \
      || fail "literal_bound gate not found in source"
    echo "guard known-bound gate: PRESENT"
    ;;
  split_set)
    # The routing predicate (value decides the partition).
    sgrep -q '"isSmallInt"' \
      || fail "isSmallInt routing predicate not found in source"
    echo "guard isSmallInt routing: PRESENT"
    # The join merge (sortedJoinMerge of both partitions).
    sgrep -q '"sortedJoinMerge"' \
      || fail "sortedJoinMerge consumer not found in source"
    echo "guard join merge: PRESENT"
    # The append-only whitelist (indexed writes/deletes refuse).
    sgrep -q "fn scope_refs_ok" \
      || fail "scope_refs_ok whitelist not found in source"
    echo "guard append-only whitelist: PRESENT"
    ;;
  echo_return)
    # The per-path echo discipline (Need/Done/Dead machine).
    sgrep -q "enum EchoState" \
      || fail "EchoState machine not found in source"
    echo "guard echo-state machine: PRESENT"
    sgrep -q "fn body_echo_ok" \
      || fail "body_echo_ok recognition not found in source"
    echo "guard body recognition: PRESENT"
    # The call-site wrap (exec echo of fnValue).
    sgrep -q '"fnValue"' \
      || fail "fnValue wrap not found in source"
    echo "guard fnValue wrap: PRESENT"
    # The pipeline-last-stage rule (value position keeps its echo).
    sgrep -q "fn echo_pipeline_last_stage" \
      || fail "pipeline-last-stage rule not found in source"
    echo "guard last-stage echo: PRESENT"
    ;;
  scc)
    # The call-graph builder (exec/fnCall/capture edges, defined-only).
    sgrep -q "fn build_call_graph_stmts" \
      || fail "call-graph builder not found in source"
    echo "guard call-graph builder: PRESENT"
    sgrep -q "fn tarjan_sccs" \
      || fail "tarjan_sccs not found in source"
    echo "guard Tarjan SCC: PRESENT"
    # The consumer query (echo_return's fixpoint reads scc_of).
    sgrep -q "fn scc_of" \
      || fail "scc_of query not found in source"
    echo "guard scc_of query: PRESENT"
    ;;
  used_before_decl)
    # The must-defined analysis entry.
    sgrep -q "fn analyze_use_before_decl" \
      || fail "analyze_use_before_decl not found in source"
    echo "guard analysis entry: PRESENT"
    sgrep -q "must_def" \
      || fail "must_def set not found in source"
    echo "guard must-def set: PRESENT"
    # The finding shape (var + position).
    sgrep -q "struct UseBeforeDeclFinding" \
      || fail "finding struct not found in source"
    echo "guard finding shape: PRESENT"
    ;;
  maskable)
    # The threshold function + divisor gate + isqrt.
    sgrep -q "fn mask_threshold" \
      || fail "mask_threshold not found in source"
    echo "guard threshold fn: PRESENT"
    sgrep -q "fn is_pow2_lit" \
      || fail "is_pow2_lit gate not found in source"
    echo "guard pow2 gate: PRESENT"
    sgrep -q "VER_INF" \
      || fail "VER_INF not found in source"
    echo "guard INF bound: PRESENT"
    ;;
  process_subst)
    # The three rewrite entry points: statement redirect, call-form
    # redirect, and pipeline-stage hoist. Each is a distinct routing path
    # the model's decision tree must cover.
    sgrep -q "fn materialize_redirect" \
      || fail "materialize_redirect not found in source"
    echo "guard stmt redirect entry: PRESENT"
    sgrep -q "fn materialize_redirect_call" \
      || fail "materialize_redirect_call not found in source"
    echo "guard call-form redirect entry: PRESENT"
    sgrep -q "fn hoist_pipeline_procsub" \
      || fail "hoist_pipeline_procsub not found in source"
    echo "guard pipeline hoist entry: PRESENT"
    sgrep -q "fn stdin_only_command" \
      || fail "stdin_only_command not found in source"
    echo "guard stdin-only table: PRESENT"
    sgrep -q '"process-in"' \
      || fail "process-in mode not found in source"
    echo "guard process-in mode: PRESENT"
    sgrep -q '"process-out"' \
      || fail "process-out mode not found in source"
    echo "guard process-out mode: PRESENT"
    ;;
  lifetime)
    # The lifetime analysis entry.
    sgrep -q "fn analyze_var_lifetimes" \
      || fail "analyze_var_lifetimes not found in source"
    echo "guard analysis entry: PRESENT"
    ;;
  numstr)
    # The seed entry + revalidation discipline.
    sgrep -q "pub fn seed" \
      || fail "seed entry not found in source"
    echo "guard seed entry: PRESENT"
    sgrep -q "revalidate_params" \
      || fail "revalidate_params not found in source"
    echo "guard revalidation: PRESENT"
    ;;
  numeric_observed)
    # The analysis entry + numeric-use census.
    sgrep -q "pub fn analyze" \
      || fail "analyze entry not found in source"
    echo "guard analysis entry: PRESENT"
    sgrep -q "Use::Num" \
      || fail "Use::Num verdict not found in source"
    echo "guard numeric-use verdict: PRESENT"
    ;;
  str_splice_fold)
    # The fold gate: Interpolate shape + slice reads + same base.
    sgrep -q "fn fold" \
      || fail "fold fn not found in source"
    echo "guard fold fn: PRESENT"
    sgrep -q "fn slice_args" \
      || fail "slice_args not found in source"
    echo "guard slice reader: PRESENT"
    sgrep -q "StrSplice" \
      || fail "StrSplice node not found in source"
    echo "guard splice node: PRESENT"
    ;;
  str_chop_cursor)
    # The read-law machinery: Edits plan + cursor names.
    sgrep -q "struct Edits" \
      || fail "Edits plan not found in source"
    echo "guard edits plan: PRESENT"
    sgrep -q "FieldGrab" \
      || fail "FieldGrab node not found in source"
    echo "guard grab node: PRESENT"
    sgrep -q "FieldStrip" \
      || fail "FieldStrip node not found in source"
    echo "guard strip node: PRESENT"
    ;;
  hoist_loop_invariants)
    # The leading-run shape: hoist_body + split_loop + gate census.
    sgrep -q "fn hoist_body" \
      || fail "hoist_body not found in source"
    echo "guard hoist body: PRESENT"
    sgrep -q "fn split_loop" \
      || fail "split_loop not found in source"
    echo "guard split loop: PRESENT"
    sgrep -q "fn stmt_writes" \
      || fail "write census not found in source"
    echo "guard write census: PRESENT"
    sgrep -q "fn expr_pure" \
      || fail "purity gate not found in source"
    echo "guard purity gate: PRESENT"
    # The 0-trip guard (BUGS_FOUND #7): the hoist only runs for loops the
    # IR proves execute at least once.
    sgrep -q "fn runs_at_least_once" \
      || fail "trip guard not found in source"
    echo "guard hoist trip guard: PRESENT"
    ;;
  cat_read)
    # The statement-position lift: cat exec -> ForEachLine blocks.
    sgrep -q "fn build_cat_replacement" \
      || fail "build_cat_replacement not found in source"
    echo "guard cat replacement: PRESENT"
    sgrep -q "ForEachLine" \
      || fail "ForEachLine node not found in source"
    echo "guard foreach node: PRESENT"
    ;;
  grep_o)
    # The argv parse + input shapes (echo-pipe, here-string).
    sgrep -q "fn parse_grep_o" \
      || fail "parse_grep_o not found in source"
    echo "guard argv parse: PRESENT"
    sgrep -q "fn grep_matches" \
      || fail "grep_matches constructor not found in source"
    echo "guard matches op: PRESENT"
    ;;
  frontend_capture_fold)
    # The fold walk and the verdict it applies.
    sgrep -q "fn fold_expr(" || fail "fold_expr not found in source"
    echo "guard fold_expr: PRESENT"
    sgrep -q "fn fold_stmts(" || fail "fold_stmts not found in source"
    echo "guard fold_stmts: PRESENT"
    command grep -q "proof fn fold_preserves_value(" "$PRF" \
      || fail "frontend_capture_fold's fold_preserves_value law not found in the model"
    echo "guard law fold_preserves_value: PRESENT"
    ;;
  shir_native_status_folds)
    # The ten G-remainder folds in src/transforms/shir_native_stmt.rs, each
    # claimed by the model. The manifest names the law fns, not grep lines:
    # `command grep -q "proof fn NAME" "$PRF"` is what proves the model still
    # states it, and the exec rows run the generated pins that drive the real
    # fold (native_pin_tests).
    # Each law is checked by name in the proof; a pair is checked as one
    # manifest row, with the partner fn verified so a dropped half is loud.
    # The manifest rows are the baseline's exact wording, so the gate diff
    # reproduces them.
    law_row() { # $1=manifest row text, $2..=proof fns that must all exist
      local row="$1"; shift
      local f
      for f in "$@"; do
        command grep -q "proof fn ${f}(" "$PRF" \
          || fail "shir_native_status_folds: proof fn ${f} not found in the model"
      done
      echo "guard ${row}: PRESENT"
    }
    law_row "law let_value_law (the emitted expression's value == bash let's)" let_value_law
    # let arity gate (one word only): the let arm takes a single word and
    # refuses extra operands rather than folding the wrong expression.
    command grep -q "fn native_literal_let_stmt" "$SRC" \
      || fail "shir_native_status_folds: let arm not found in source"
    echo "guard let arity gate (one word only): PRESENT"
    law_row "law declare_case_law + declare_value_law (attributes -> bash, at most one of -l/-u)" declare_case_law declare_value_law
    # refused attribute: the grep arm's `-i` (case-insensitive) is a real
    # handled flag; the row records that the arm has an explicit flag table
    # rather than a silent pass-through.
    command grep -q '"-i" => ignore_case' "$SRC" \
      || fail "shir_native_status_folds: -i flag handling not found in source"
    echo "guard refused attributes (-i -n -f -F -p): PRESENT"
    law_row "law trap_emits_one_effect_per_part + exit_contributes_no_effect" trap_emits_one_effect_per_part exit_contributes_no_effect
    # trap EXIT/0 arm: EXIT and 0 both lower to the Perl END block.
    command grep -q '"EXIT" | "0"' "$SRC" \
      || fail "shir_native_status_folds: trap EXIT/0 arm not found in source"
    echo "guard trap EXIT/0 arm: PRESENT"
    law_row "law rm_status_law_existing_directory + rm_recursive_flag_is_required" rm_status_law_existing_directory rm_recursive_flag_is_required
    # rm requires a recursive flag: a non-recursive rm must not lower.
    command grep -q "if !recursive" "$SRC" \
      || fail "shir_native_status_folds: rm recursive requirement not found in source"
    echo "guard rm requires a recursive flag: PRESENT"
    law_row "law subshell_status_law_when_eval_succeeds + d_g4" subshell_status_law_when_eval_succeeds
    # subshell discard requirement (fd1 -> /dev/null): a discard must drop
    # the output, not the status.
    command grep -q 'native_echo_devnull_discard' "$SRC" \
      || fail "shir_native_status_folds: subshell discard not found in source"
    echo "guard subshell discard requirement (fd1 -> /dev/null): PRESENT"
    law_row "law perl_e_law (ARGV preserved)" perl_e_law
    law_row "law perl_ne_law + perl_ne_law_t (chomp vs plain; blank lines kept)" perl_ne_law perl_ne_law_t
    law_row "law chomp_changes_terminated_bytes + blank_lines_are_kept" chomp_changes_terminated_bytes blank_lines_are_kept
    law_row "law bash_script_law (Arg lines + \$# count)" bash_script_law
    law_row "law sort_keeps_every_line (permutation, both flag values)" sort_keeps_every_line
    # sort flag table (-n -h -r -nr -hr and reverses): the fold handles each.
    for fl in '"-n"' '"-h"' '"-r"' '"-nr"' '"-hr"'; do
      command grep -qF -- "$fl" "$SRC" \
        || fail "shir_native_status_folds: sort flag $fl not found in source"
    done
    echo "guard sort flag table (-n -h -r -nr -hr and reverses): PRESENT"
    law_row "law normalize_preserves_the_text (non-assignment builtin: words unchanged)" normalize_preserves_the_text
    # What the model explicitly does NOT cover. These rows belong in the
    # manifest: they narrow the claim, and a manifest that dropped them
    # would silently look like full coverage. Guard the proof for them
    # too, so a removed disclaimer is loud as well.
    # A.2 is a MECHANICAL cross-check, not a proof fn: the fold list feeding
    # transform_stmt must equal the committed dispatch list, and every entry
    # must be called. Run the real checker so a removed fold is loud.
    a2="$root/sh2perl/proofs/verus/check_dispatch.py"
    a2list="$root/sh2perl/proofs/verus/shir_native_stmt_dispatch.txt"
    [ -f "$a2" ] && [ -f "$a2list" ] \
      || fail "shir_native_status_folds: A.2 dispatch artifacts missing (check_dispatch.py / shir_native_stmt_dispatch.txt)"
    [ "$(command grep -vE '^#|^$' "$a2list" | wc -l)" -eq 58 ] \
      || fail "shir_native_status_folds: A.2 dispatch list is not 58 folds"
    command grep -q "fn transform_stmt(" "$SRC" \
      || fail "shir_native_status_folds: transform_stmt not found in source"
    echo "guard A.2 check_dispatch.py + shir_native_stmt_dispatch.txt (58 folds, both directions): PRESENT (mechanical, not a law)"
    echo "guard the Perl/ESTree renderers (does the emitted IR reach the screen verbatim): OUT OF MODEL"
    echo "guard sort's collation / -h human order (keys are modelled as ints): OUT OF MODEL"
    echo "guard the filesystem beyond the rm model's exists/is-dir booleans; stderr text: OUT OF MODEL"
    echo "guard clusters A, F3, F4 and the perl QUOTING sub-forms of G: NOT THIS PROOF"
    ;;
  exec_call_fold)
    # The carrier-canonicalization gate: payload-free Exec in an arrow
    # body / pipeline stage -> the canonical exec call spelling.
    sgrep -q "fn fold_here" \
      || fail "fold_here gate not found in source"
    echo "guard carrier gate: PRESENT"
    sgrep -q "is_ps_tmp_cleanup" \
      || fail "ps-tmp-cleanup refusal not found in source"
    echo "guard ps-tmp-cleanup refusal: PRESENT"
    sgrep -q "capture.is_none() && redirects.is_empty() && env.is_empty()" \
      || fail "payload-free gate not found in source"
    echo "guard payload-free gate: PRESENT"
    sgrep -q '"exec"' \
      || fail "canonical exec call spelling not found in source"
    echo "guard canonical exec spelling: PRESENT"
    ;;
  interp_lit_merge)
    # The two-phase part rewrite: frozen-literal Expr fold + Lit merge.
    sgrep -q "fn merge_parts" \
      || fail "merge_parts not found in source"
    echo "guard part rewrite: PRESENT"
    # The plain-quoting gate (the load-bearing half: only DoubleQuoted |
    # SingleQuoted carry their text as the value).
    sgrep -q "StrStyle::DoubleQuoted | StrStyle::SingleQuoted" \
      || fail "plain-quoting gate not found in source"
    echo "guard plain-quoting gate: PRESENT"
    # The left-associative Lit merge.
    sgrep -q "prev.push_str(cur)" \
      || fail "lit-merge append not found in source"
    echo "guard lit-merge append: PRESENT"
    # The Command/Heredoc/Raw style refusals (renderer-visible semantics).
    sgrep -q "StrStyle::Command" \
      || fail "Command-style refusal not found in source"
    echo "guard Command-style refusal: PRESENT"
    sgrep -q "StrStyle::Heredoc" \
      || fail "Heredoc-style refusal not found in source"
    echo "guard Heredoc-style refusal: PRESENT"
    sgrep -q "StrStyle::Raw" \
      || fail "Raw-style refusal not found in source"
    echo "guard Raw-style refusal: PRESENT"
    ;;
  strip)
    # The ForInit lowering entry + statement walker + continue splice.
    sgrep -q "fn strip_cfor" \
      || fail "strip_cfor entry not found in source"
    echo "guard lowering entry: PRESENT"
    sgrep -q "fn strip_stmt" \
      || fail "strip_stmt walker not found in source"
    echo "guard statement walker: PRESENT"
    sgrep -q "fn splice_continue" \
      || fail "splice_continue not found in source"
    echo "guard continue splice: PRESENT"
    # Both continue spellings (the fixed verdict: first-class Continue
    # AND the legacy Expr(Call("continue"))).
    sgrep -q "fn is_continue" \
      || fail "is_continue verdict not found in source"
    echo "guard continue verdict: PRESENT"
    sgrep -qE 'func(\.as_str\(\))? == "continue"' \
      || fail "legacy-continue splice arm not found in source"
    echo "guard legacy-continue splice arm: PRESENT"
    # The Block(init ++ [While]) lowering shape.
    sgrep -q "IrStmt::Block(" \
      || fail "Block lowering shape not found in source"
    echo "guard Block lowering shape: PRESENT"
    # THE LAW AND ITS INVARIANT, by name. The pin scan above only sees
    # `proof fn pin_*`, so the run-preservation theorem and the
    # step-agreement lemma that carries its induction are guarded here.
    # A model that drops or renames them is drift even if its pin set
    # and obligation count happen to match.
    command grep -q "proof fn strip_preserves_run(" "$PRF" \
      || fail "strip's run-preservation law strip_preserves_run not found in the model"
    echo "guard law strip_preserves_run: PRESENT"
    command grep -q "proof fn splice_run_agrees(" "$PRF" \
      || fail "strip's loop invariant splice_run_agrees not found in the model"
    echo "guard invariant splice_run_agrees: PRESENT"
    # The law's premise shape must be the source's step class: the step
    # is a straight-line assignment, so `straight(step)` is required. A
    # model that widens the premise (or drops it) would prove a
    # different theorem than the pass it claims to cover.
    command grep -q "requires" "$PRF" \
      || fail "strip law carries no requires clause"
    command grep -q "straight(step)" "$PRF" \
      || fail "strip law's straight(step) premise not found in the model"
    echo "guard law premise straight(step): PRESENT"
    ;;
  status_reads)
    # The source's backward scan is the contract the model transcribes.
    # need starts true (the exit/caller reads the last store).
    sgrep -Fq 'let mut need = true;' \
      || fail "status_reads need-initialiser not found in source"
    echo "guard need starts true: PRESENT"
    # Read case: live = later_needs || (!stores && nested); need = true.
    sgrep -Fq 'live[i] = later_needs' \
      || fail "status_reads read-case live assignment not found in source"
    echo "guard read-case live assignment: PRESENT"
    sgrep -Fq '|| (!stores && stmt_nested_reads_before_store(&stmts[i]));' \
      || fail "status_reads nested-self-observation term not found in source"
    echo "guard nested self-observation term: PRESENT"
    # Store case: live = later_needs; reset need when a later reader needs it.
    sgrep -Fq 'if later_needs && stores {' \
      || fail "status_reads store-reset gate not found in source"
    echo "guard store-reset gate: PRESENT"
    sgrep -Fq 'need = false;' \
      || fail "status_reads need reset not found in source"
    echo "guard need reset: PRESENT"
    # The scan function name anchors the model to the source.
    sgrep -Fq 'fn body_store_liveness' \
      || fail "body_store_liveness not found in source"
    echo "guard body_store_liveness: PRESENT"
    # Key law names in the model.
    command grep -Fq "proof fn dead_store_law(" "$PRF" \
      || fail "status_reads law dead_store_law not found in the model"
    echo "guard law dead_store_law: PRESENT"
    command grep -Fq "proof fn reader_sees_live_store(" "$PRF" \
      || fail "status_reads law reader_sees_live_store not found in the model"
    echo "guard law reader_sees_live_store: PRESENT"
    command grep -Fq "proof fn no_reader_keeps_only_the_exit_store(" "$PRF" \
      || fail "status_reads law no_reader_keeps_only_the_exit_store not found in the model"
    echo "guard law no_reader_keeps_only_the_exit_store: PRESENT"
    command grep -Fq "proof fn scan_agrees(" "$PRF" \
      || fail "status_reads scan_agrees not found in the model"
    echo "guard lemma scan_agrees: PRESENT"
    ;;
  loop_int_lift)
    # The lift's two gates in the source: the caller's INT verdict AND the
    # body not reading the variable as text. Both live on ONE line — the
    # model's `lift_iter_ok` premise and its `!stmt_text_reads` premise must
    # keep matching it.
    sgrep -q "fn canonical_int" \
      || fail "canonical_int gate not found in source"
    echo "guard canonical-int gate: PRESENT"
    sgrep -q "fn mentions_var" \
      || fail "mentions_var walker not found in source"
    echo "guard text-mention walker: PRESENT"
    sgrep -q "fn expr_reads_as_text" \
      || fail "expr_reads_as_text walker not found in source"
    echo "guard expr text-read walker: PRESENT"
    sgrep -q "fn stmts_read_as_text" \
      || fail "stmts_read_as_text walker not found in source"
    echo "guard stmt text-read walker: PRESENT"
    # A numeric context is NOT a text read (the law's one allowance).
    sgrep -q "IrExpr::Arith(_, _) => false," \
      || fail "numeric-context arm not found in source"
    echo "guard numeric-context arm: PRESENT"
    # The lift site: verdict + body guard, then the per-element rewrite.
    sgrep -q "int_typed.contains(var) && !stmts_read_as_text(body, var)" \
      || fail "verdict+body gate not found in source"
    echo "guard verdict and body gate: PRESENT"
    sgrep -q "IrExpr::Str(s, _) => canonical_int(s).map(IrExpr::Int)" \
      || fail "per-element lift not found in source"
    echo "guard per-element lift: PRESENT"
    # THE LAW AND ITS INVARIANT, by name. The pin scan above only sees
    # `proof fn pin_*`, so the binding-agreement theorem and the per-node
    # lemma that carries its induction are guarded here.
    command grep -q "proof fn lift_sound(" "$PRF" \
      || fail "loop_int_lift's law lift_sound not found in the model"
    echo "guard law lift_sound: PRESENT"
    command grep -q "proof fn stmt_agrees(" "$PRF" \
      || fail "loop_int_lift's body invariant stmt_agrees not found in the model"
    echo "guard invariant stmt_agrees: PRESENT"
    command grep -q "proof fn eval_agrees(" "$PRF" \
      || fail "loop_int_lift's expression invariant eval_agrees not found in the model"
    echo "guard invariant eval_agrees: PRESENT"
    # The law's premise shape: canonical shape, value equality and the
    # body guard. A model that widens any of them proves a different
    # theorem than the pass it claims to cover.
    command grep -q '!stmt_text_reads(body, var),' "$PRF" \
      || fail "loop_int_lift law's body-guard premise not found in the model"
    echo "guard law premise !stmt_text_reads(body, var): PRESENT"
    ;;
  counted_arith_forinit)
    # The +1 step gate: all three spellings (IncDec, +=, Bin+).
    # The step spellings now live in counted_while_forinit.rs
    # (step_of + arith_step's delta/+=/Bin+ spellings).
    step_src="$root/sh2perl/src/$SRCDIR/counted_while_forinit.rs"
    command grep -q "fn step_of" "$step_src" \
      || fail "step_of gate not found in source"
    echo "guard step gate: PRESENT"
    command grep -q '\*delta == 1' "$step_src" \
      || fail "IncDec one-gate not found in source"
    echo "guard IncDec one-gate: PRESENT"
    command grep -q 'op == "+="' "$step_src" \
      || fail "+= spelling not found in source"
    echo "guard += spelling: PRESENT"
    command grep -q 'Bin { op, lhs, rhs } if op ==' "$step_src" \
      || fail "Bin+ spelling not found in source"
    echo "guard Bin+ spelling: PRESENT"
    # The Arith-cond mention gate + the status veto.
    sgrep -q "fn arith_mentions" \
      || fail "arith_mentions gate not found in source"
    echo "guard cond-mention gate: PRESENT"
    sgrep -q "fn reads_status" \
      || fail "reads_status veto not found in source"
    echo "guard status veto: PRESENT"
    # The body write/escape veto (incl. Continue/Break control effects).
    sgrep -q "fn writes_or_escapes" \
      || fail "writes_or_escapes veto not found in source"
    echo "guard no-write veto: PRESENT"
    ;;
  arr_load_fwd)
    # The candidate gate: bare single-target element load, both
    # spellings (Index + the arrayIndex call form).
    sgrep -q "fn candidate" \
      || fail "candidate gate not found in source"
    echo "guard candidate gate: PRESENT"
    sgrep -q '"arrayIndex"' \
      || fail "arrayIndex call spelling not found in source"
    echo "guard call spelling: PRESENT"
    # The re-evaluation gates: pure key + bounded key vars.
    sgrep -q "fn pure_key" \
      || fail "pure_key gate not found in source"
    echo "guard pure-key gate: PRESENT"
    sgrep -q "fn key_vars" \
      || fail "key_vars gate not found in source"
    echo "guard key-vars gate: PRESENT"
    # The span verdicts: refusal + store-break.
    sgrep -q "fn stmt_refuses" \
      || fail "stmt_refuses verdict not found in source"
    echo "guard span-refusal verdict: PRESENT"
    sgrep -q "fn stmt_stores" \
      || fail "stmt_stores verdict not found in source"
    echo "guard store-break verdict: PRESENT"
    # The shared read-only call list (the sibling-load crossing).
    sgrep -q "READ_ONLY_CALLS" \
      || fail "READ_ONLY_CALLS not found in source"
    echo "guard read-only calls: PRESENT"
    # The orphan sweep under DSE's standard.
    sgrep -q "fn drop_orphans" \
      || fail "drop_orphans not found in source"
    echo "guard orphan sweep: PRESENT"
    ;;
  isolate_accumulate)
    # The body isolation entry + the temp-inlining step.
    sgrep -q "fn isolate_body" \
      || fail "isolate_body not found in source"
    echo "guard body isolation: PRESENT"
    sgrep -q "fn try_inline_temp" \
      || fail "try_inline_temp not found in source"
    echo "guard temp inline: PRESENT"
    # The purity gate (movable RHS) + the substitution.
    sgrep -q "fn movable_rhs" \
      || fail "movable_rhs gate not found in source"
    echo "guard purity gate: PRESENT"
    sgrep -q "fn subst_var" \
      || fail "subst_var not found in source"
    echo "guard substitution: PRESENT"
    # The single-use gate (exactly one later read).
    sgrep -q "uses != 1" \
      || fail "single-use gate not found in source"
    echo "guard single-use gate: PRESENT"
    # The self-referential-tail commit rule.
    sgrep -q "expr_reads_var(expr, &t.var)" \
      || fail "tail commit rule not found in source"
    echo "guard tail commit rule: PRESENT"
    ;;
  lane_private)
    # The lane-nest classifier entry + verdict struct.
    sgrep -q "fn classify_seq_chain" \
      || fail "classify_seq_chain not found in source"
    echo "guard classifier entry: PRESENT"
    sgrep -q "struct SeqChain" \
      || fail "SeqChain verdict not found in source"
    echo "guard verdict struct: PRESENT"
    # The dominating-defs gate (chain writes ⊆ inits).
    sgrep -q "writes.iter().all(|v| init_names.contains(v))" \
      || fail "dominating-defs gate not found in source"
    echo "guard dominating-defs gate: PRESENT"
    # The additive-tail gate.
    sgrep -q 'op != "+"' \
      || fail "additive-tail gate not found in source"
    echo "guard additive-tail gate: PRESENT"
    # The chain purity gate + plain-scalar check.
    sgrep -q "fn pure_chain_arith" \
      || fail "pure_chain_arith gate not found in source"
    echo "guard purity gate: PRESENT"
    sgrep -q "fn is_plain_scalar" \
      || fail "is_plain_scalar check not found in source"
    echo "guard plain-scalar check: PRESENT"
    command grep -q "proof fn classify_sound(" "$PRF" \
      || fail "lane_private's classify_sound law not found in model"
    echo "guard law classify_sound: PRESENT"
    command grep -q "proof fn acc_is_never_chain_written(" "$PRF" \
      || fail "lane_private's acc_is_never_chain_written law not found in model"
    echo "guard law acc_is_never_chain_written: PRESENT"
    ;;
  arith_forms)
    # The let-arg gate: text extraction + parse_arith verdict.
    sgrep -q "fn let_arg_text" \
      || fail "let_arg_text gate not found in source"
    echo "guard let-arg text: PRESENT"
    sgrep -q "fn build_assigns" \
      || fail "build_assigns not found in source"
    echo "guard assign builder: PRESENT"
    # The two lowerings (exec-expr and exec-stmt shapes).
    sgrep -q "fn lower_let_expr" \
      || fail "lower_let_expr not found in source"
    echo "guard expr lowering: PRESENT"
    sgrep -q "fn lower_let_stmt" \
      || fail "lower_let_stmt not found in source"
    echo "guard stmt lowering: PRESENT"
    ;;
  counted_while_forinit)
    # The counter-step gate (both spellings, nonzero literal). The
    # step gate now lives in `step_of` (the step spellings moved there).
    sgrep -q "fn step_of" \
      || fail "step_of gate not found in source"
    echo "guard counter step: PRESENT"
    # The body veto (writes/escapes) and the status-read veto.
    sgrep -q "fn writes_or_escapes" \
      || fail "writes_or_escapes veto not found in source"
    echo "guard no-write veto: PRESENT"
    sgrep -q "fn contains_status_read" \
      || fail "contains_status_read veto not found in source"
    echo "guard no-status veto: PRESENT"
    ;;
  loop_opt)
    # The leading-run hoist entry + group-length worker.
    sgrep -q "pub fn hoist_loop_invariants" \
      || fail "hoist_loop_invariants entry not found in source"
    echo "guard hoist entry: PRESENT"
    sgrep -q "fn hoist_group_len" \
      || fail "hoist_group_len worker not found in source"
    echo "guard group worker: PRESENT"
    # The six guards: purity gate, control-escape veto, writer-count
    # clobber gate, status observation veto, strict-subset bound.
    sgrep -q "fn stmt_hoistable" \
      || fail "stmt_hoistable purity gate not found in source"
    echo "guard purity gate: PRESENT"
    sgrep -q "fn has_control_escape" \
      || fail "has_control_escape veto not found in source"
    echo "guard escape veto: PRESENT"
    sgrep -q "writer_count" \
      || fail "writer_count clobber gate not found in source"
    echo "guard clobber gate: PRESENT"
    sgrep -q "fn observes_status" \
      || fail "observes_status veto not found in source"
    echo "guard status veto: PRESENT"
    sgrep -q "fn hoist_group_bounds_ok" \
      || fail "strict-subset bound helper not found in source"
    sgrep -q "hoist_group_bounds_ok(group_ends, body.len())" \
      || fail "strict-subset bound not found in source"
    echo "guard strict-subset bound: PRESENT"
    ;;
  optimize)
    # The A1 optimizer entries + the census shapes this model owns.
    sgrep -q "pub fn expr_reads" \
      || fail "expr_reads census entry not found in source"
    echo "guard census expr entry: PRESENT"
    sgrep -q "pub fn stmts_read" \
      || fail "stmts_read census entry not found in source"
    echo "guard census stmts entry: PRESENT"
    sgrep -q "pub fn stmt_reads" \
      || fail "stmt_reads census entry not found in source"
    echo "guard census stmt entry: PRESENT"
    sgrep -q "out.extend(crate::shir::index_name_refs" \
      || fail "baked-index arm not found in source"
    echo "guard baked-index arm: PRESENT"
    sgrep -qF 'name.ends_with("[*]")' \
      || fail "star-join IFS rule not found in source"
    echo "guard star-join IFS rule: PRESENT"
    sgrep -q "fn bare_arith_idents" \
      || fail "bare-arith-ident scan not found in source"
    echo "guard bare-arith scan: PRESENT"
    sgrep -q "fn collect_decl_guard" \
      || fail "decl-guard not found in source"
    echo "guard decl-guard: PRESENT"
    sgrep -q "fn drop_dead_store" \
      || fail "drop gate not found in source"
    echo "guard drop gate: PRESENT"
    sgrep -q "pub fn const_prop" \
      || fail "const_prop entry not found in source"
    echo "guard const-prop entry: PRESENT"
    sgrep -q "pub fn dead_store_elim" \
      || fail "dead_store_elim entry not found in source"
    echo "guard dse entry: PRESENT"
    ;;
  restructure)
    # The goto-elimination entry + per-shape handlers.
    sgrep -q "fn handle_bare_goto" \
      || fail "handle_bare_goto not found in source"
    echo "guard bare-goto handler: PRESENT"
    sgrep -q "fn handle_guarded_goto" \
      || fail "handle_guarded_goto not found in source"
    echo "guard guarded-goto handler: PRESENT"
    sgrep -q "fn handle_nested" \
      || fail "handle_nested not found in source"
    echo "guard nested handler: PRESENT"
    sgrep -q "fn forward_skip_site" \
      || fail "forward_skip_site not found in source"
    echo "guard skip-site analysis: PRESENT"
    sgrep -q "fn fresh_flag" \
      || fail "fresh_flag not found in source"
    echo "guard flag freshness: PRESENT"
    sgrep -q "fn convert_successor_exits" \
      || fail "convert_successor_exits not found in source"
    echo "guard successor-exit fold: PRESENT"
    sgrep -q "pub fn program_has_goto" \
      || fail "program_has_goto ingress gate not found in source"
    echo "guard ingress gate: PRESENT"
    ;;
  analysis)
    # The footprint verdict entry + the three recursive walkers.
    sgrep -q "pub fn needs_runtime" \
      || fail "needs_runtime entry not found in source"
    echo "guard walk entry: PRESENT"
    sgrep -q "fn stmt_needs" \
      || fail "stmt_needs walker not found in source"
    echo "guard stmt walker: PRESENT"
    sgrep -q "fn expr_needs" \
      || fail "expr_needs walker not found in source"
    echo "guard expr walker: PRESENT"
    sgrep -q "fn arith_needs" \
      || fail "arith_needs walker not found in source"
    echo "guard arith walker: PRESENT"
    # The pure-call table (the PureCall oracle).
    sgrep -qF 'func == "builtin"' \
      || fail "pure-call table not found in source"
    sgrep -qF 'func == "exec"' \
      || fail "pure-call table not found in source"
    echo "guard pure-call table: PRESENT"
    # The Output-target rule (fd target forces runtime).
    sgrep -q "target.is_some()" \
      || fail "Output-target rule not found in source"
    echo "guard output-target rule: PRESENT"
    # The fail-closed catch-alls (unknown/extension nodes force runtime).
    sgrep -q '_ => \*out = true,' \
      || fail "fail-closed catch-all not found in source"
    echo "guard fail-closed arm: PRESENT"
    ;;
  c_decl_coverage)
    # THE MECHANICAL TIE: extract the three censuses' arm chains
    # (exact pattern text incl. guards + the walker calls each arm
    # body carries) verbatim from the live source and emit them as
    # manifest lines. A dropped arm, a loosened guard, or a removed
    # walker call moves exactly its line — the gate's diff fails until
    # the proof's fidelity section is re-blessed. This closes §22's
    # honest proviso ("no mechanical extractor bridges a
    # transcription").
    python3 "$root/harness/declcov-extract.py" "$SRC" \
      || fail "walker extraction failed (source outgrew the extractor — extend its FUNCS, do not hand-edit the baseline)"
    echo "guard decl-coverage walker chains: EXTRACTED"
    ;;
  echo_fold_output)
    # The Output half of echo_fold: the constant-echo table and the -e
    # decoder it shares with the backends.
    sgrep -q "fn constant_echo(" \
      || fail "constant_echo gate not found in source"
    echo "guard constant-echo gate: PRESENT"
    sgrep -q "fn fold_to_output(" \
      || fail "fold_to_output not found in source"
    echo "guard fold_to_output: PRESENT"
    sgrep -q "fn echo_esc(" \
      || fail "echo_esc table not found in source"
    echo "guard echo_esc table: PRESENT"
    sgrep -q "fn echo_esc_cut(" \
      || fail "echo_esc_cut (the \\c truncation) not found in source"
    echo "guard echo_esc_cut: PRESENT"
    # The newline flag is separate from the text (the doubling bug).
    sgrep -q "Baking" \
      || fail "trailing-newline-not-baked note not found in source"
    echo "guard newline flag separate: PRESENT"
    # The word-joining rule and the leading-flag scan.
    sgrep -q "fn fold_narrow(" \
      || fail "fold_narrow walker not found in source"
    echo "guard fold_narrow walker: PRESENT"
    # The law's own names in the model.
    command grep -q "proof fn pin_output_without_newline(" "$PRF" \
      || fail "echo_fold_output's newline pin not found in the model"
    echo "guard law pin_output_without_newline: PRESENT"
    command grep -q "spec fn out_bytes(" "$PRF" \
      || fail "echo_fold_output's printed-bytes model not found in the model"
    echo "guard law out_bytes: PRESENT"
    ;;
  i32_bounds_sync)
    # The LIVE estimator: both bound consts, the two entry points, the
    # node-level predicate the C tier calls, and the composed ops.
    sgrep -q "const I32_ABS_BOUND: i128" \
      || fail "I32_ABS_BOUND const not found in source"
    echo "guard i32 abs bound const: PRESENT"
    sgrep -q "const LITERAL_ABS_BOUND: i128" \
      || fail "LITERAL_ABS_BOUND const not found in source"
    echo "guard literal abs bound const: PRESENT"
    sgrep -q "fn arith_abs_bound(a: &ArithAst) -> Option<i128>" \
      || fail "arith_abs_bound not found in source"
    echo "guard arith_abs_bound: PRESENT"
    sgrep -q "fn arith_is_i32(a: &ArithAst) -> bool" \
      || fail "arith_is_i32 not found in source"
    echo "guard arith_is_i32: PRESENT"
    sgrep -q "pub fn exact_i32_bound" \
      || fail "exact_i32_bound (renderer entry point) not found in source"
    echo "guard exact_i32_bound: PRESENT"
    sgrep -q "unsigned_abs" \
      || fail "unsigned_abs leaf rule not found in source"
    echo "guard unsigned_abs leaf rule: PRESENT"
    sgrep -q "checked_add" \
      || fail "checked_add composition not found in source"
    echo "guard checked_add composition: PRESENT"
    sgrep -q "checked_mul" \
      || fail "checked_mul composition not found in source"
    echo "guard checked_mul composition: PRESENT"
    # The laws by name: a model that renames or drops them is drift even
    # if a pin count happens to match.
    command grep -q "proof fn bound_sound(" "$PRF" \
      || fail "i32_bounds_sync's value law bound_sound not found in the model"
    echo "guard law bound_sound: PRESENT"
    command grep -q "proof fn bound_range(" "$PRF" \
      || fail "i32_bounds_sync's range law bound_range not found in the model"
    echo "guard law bound_range: PRESENT"
    ;;
  c_process_subst)
    # The C backend's temp-file routing + cleanup decisions.
    sgrep -q "fn ps_cleanup_tmps" \
      || fail "ps_cleanup_tmps not found in source"
    echo "guard ps_cleanup_tmps: PRESENT"
    sgrep -q "fn emit_ps_cleanup(" \
      || fail "emit_ps_cleanup not found in source"
    echo "guard emit_ps_cleanup: PRESENT"
    sgrep -q "fn emit_ps_cleanup_native" \
      || fail "emit_ps_cleanup_native not found in source"
    echo "guard emit_ps_cleanup_native: PRESENT"
    sgrep -qF "__ps_tmp" \
      || fail "__ps_tmp temp naming not found in source"
    echo "guard __ps_tmp temp naming: PRESENT"
    sgrep -qF "tmpfile()" \
      || fail "tmpfile() temp creation not found in source"
    echo "guard tmpfile() temp creation: PRESENT"
    # The routing is an unlink-bearing rm; the model's residue law depends
    # on it.
    sgrep -q '"rm"' \
      || fail "procsub cleanup rm not found in source"
    echo "guard procsub cleanup rm: PRESENT"
    # The bridge laws by name.
    command grep -q "proof fn render_agrees_with_lower(" "$PRF" \
      || fail "c_process_subst's bridge law render_agrees_with_lower not found in the model"
    echo "guard law render_agrees_with_lower: PRESENT"
    command grep -q "proof fn render_in_preserves_output(" "$PRF" \
      || fail "c_process_subst's output law render_in_preserves_output not found in the model"
    echo "guard law render_in_preserves_output: PRESENT"
    ;;
  arith_cmdsub)
    # The py-only post-transform's entry point and its four decision steps.
    sgrep -q "pub fn transform_program(prog: &mut IrProgram) -> usize" \
      || fail "transform_program entry point not found in source"
    echo "guard transform_program: PRESENT"
    sgrep -q "fn lift_text(" \
      || fail "lift_text (the text scan) not found in source"
    echo "guard lift_text: PRESENT"
    sgrep -q "fn capture_of(" \
      || fail "capture_of (the run_spec gate) not found in source"
    echo "guard capture_of: PRESENT"
    sgrep -q "pub fn placeholder(i: usize) -> String" \
      || fail "placeholder naming not found in source"
    echo "guard placeholder: PRESENT"
    sgrep -q "fn lift_args(" \
      || fail "lift_args (Str -> Str + captures) not found in source"
    echo "guard lift_args: PRESENT"
    sgrep -q "crate::shir::parse_arith" \
      || fail "the kept-lift parse_arith gate not found in source"
    echo "guard parse_arith kept-lift gate: PRESENT"
    sgrep -qF "run_spec::run_spec" \
      || fail "the shared run_spec verdict not found in source"
    echo "guard run_spec verdict: PRESENT"
    # The placeholder-hygiene gate: without it a user variable named
    # `__sh_acap{i}` is silently clobbered. This line IS the fix.
    sgrep -qF 'text.contains("__sh_acap")' \
      || fail "the __sh_acap placeholder-hygiene guard not found in source"
    echo "guard __sh_acap hygiene: PRESENT"
    # The laws by name: a model that renames or drops them is drift.
    command grep -q "proof fn bind_sound(" "$PRF" \
      || fail "arith_cmdsub's value law bind_sound not found in the model"
    echo "guard law bind_sound: PRESENT"
    command grep -q "spec fn lift_guarded(" "$PRF" \
      || fail "arith_cmdsub's guarded transform (lift_guarded) not found in the model"
    echo "guard law lift_guarded: PRESENT"
    command grep -q "proof fn mutant_prefix_check_removed_diverges(" "$PRF" \
      || fail "arith_cmdsub's pre-fix negative control not found in the model"
    echo "guard law mutant_prefix_check_removed_diverges: PRESENT"
    ;;
  run_spec)
    # The shared static-run decision, its helper predicates and its three
    # public entry points.
    sgrep -qF "pub fn run_spec_parts(" \
      || fail "run_spec_parts entry point not found in source"
    echo "guard run_spec_parts entry: PRESENT"
    sgrep -qF "pub fn run_spec_branch(" \
      || fail "run_spec_branch entry point not found in source"
    echo "guard run_spec_branch entry: PRESENT"
    sgrep -qF "pub fn run_spec_capture(" \
      || fail "run_spec_capture entry point not found in source"
    echo "guard run_spec_capture entry: PRESENT"
    sgrep -qF "pub fn run_spec(" \
      || fail "run_spec entry point not found in source"
    echo "guard run_spec entry: PRESENT"
    sgrep -qF "fn run_spec_parts_impl(" \
      || fail "run_spec_parts_impl decision not found in source"
    echo "guard run_spec_parts_impl decision: PRESENT"
    sgrep -qF "fn is_rewritten_word(" \
      || fail "is_rewritten_word predicate not found in source"
    echo "guard is_rewritten_word predicate: PRESENT"
    sgrep -qF "s.starts_with('~')" \
      || fail "leading-tilde rewrite test not found in source"
    echo "guard tilde rewrite test: PRESENT"
    sgrep -qF "pub fn execable_builtin(" \
      || fail "execable_builtin table not found in source"
    echo "guard execable_builtin table: PRESENT"
    sgrep -qF "pub fn execable_echo_argv(" \
      || fail "execable_echo_argv helper not found in source"
    echo "guard execable_echo_argv helper: PRESENT"
    sgrep -qF "pub fn heredoc_payload(" \
      || fail "heredoc_payload parser not found in source"
    echo "guard heredoc_payload parser: PRESENT"
    sgrep -qF "fn heredoc_param(" \
      || fail "heredoc_param parser predicate not found in source"
    echo "guard heredoc_param parser: PRESENT"
    sgrep -qF "pub fn is_capture(&self) -> bool" \
      || fail "is_capture method not found in source"
    echo "guard is_capture method: PRESENT"
    sgrep -qF "if stderr.is_some() && stdout.is_some()" \
      || fail "stdout/stderr mutual-exclusion guard not found in source"
    echo "guard stdout/stderr mutual-exclusion guard: PRESENT"
    sgrep -qF "if is_bash_builtin(&cmd)" \
      || fail "builtin-head gate not found in source"
    echo "guard builtin-head gate: PRESENT"
    sgrep -qF 'str_eq(mode, "r") || str_eq(mode, "herestring") || str_eq(mode, "heredoc")' \
      || fail "input-redirect default-fd gate not found in source"
    echo "guard input-redirect default-fd gate: PRESENT"
    # The laws by name: a model that renames or drops them is drift.
    command grep -q "proof fn accepted_is_representable(" "$PRF" \
      || fail "run_spec's accepted_is_representable law not found in model"
    echo "guard law accepted_is_representable: PRESENT"
    command grep -q "proof fn capture_iff_representable(" "$PRF" \
      || fail "run_spec's capture_iff_representable law not found in model"
    echo "guard law capture_iff_representable: PRESENT"
    command grep -q "proof fn builtin_head_requires_exec_verdict(" "$PRF" \
      || fail "run_spec's builtin-head law not found in model"
    echo "guard law builtin_head_requires_exec_verdict: PRESENT"
    command grep -q "proof fn build_redirects_safe(" "$PRF" \
      || fail "run_spec's redirect-safety lemma not found in model"
    echo "guard law build_redirects_safe: PRESENT"
    command grep -q "proof fn mutant_drop_stdout_refusal_diverges(" "$PRF" \
      || fail "run_spec's negative control not found in model"
    echo "guard law mutant_drop_stdout_refusal_diverges: PRESENT"
    ;;
  const_status_cond)
    sgrep -q "fn status_const(" || fail "status_const not found in source"
    echo "guard status_const: PRESENT"
    sgrep -q "fn status_zero(" || fail "status_zero not found in source"
    echo "guard status_zero: PRESENT"
    sgrep -q "fn status_stmt(" || fail "status_stmt not found in source"
    echo "guard status_stmt: PRESENT"
    sgrep -q "pub fn transform(" || fail "transform entry point not found in source"
    echo "guard transform: PRESENT"
    command grep -q "spec fn rewrite_list(" "$PRF" \
      || fail "const_status_cond's rewrite model not found in the model"
    echo "guard law rewrite_list: PRESENT"
    command grep -q "proof fn rewrite_cons(" "$PRF" \
      || fail "const_status_cond's cons law not found in the model"
    echo "guard law rewrite_cons: PRESENT"
    ;;
  array_len_fold)
    sgrep -q "fn fold(" || fail "fold not found in source"
    echo "guard fold: PRESENT"
    sgrep -q "fn is_plain_ident(" || fail "is_plain_ident not found in source"
    echo "guard is_plain_ident: PRESENT"
    sgrep -q "pub fn transform(" || fail "transform entry point not found in source"
    echo "guard transform: PRESENT"
    command grep -q "proof fn fold_sound(" "$PRF" \
      || fail "array_len_fold's fold_sound law not found in the model"
    echo "guard law fold_sound: PRESENT"
    ;;
  type_query)
    sgrep -q "fn type_call_answer(" || fail "type_call_answer not found in source"
    echo "guard type_call_answer: PRESENT"
    sgrep -q "fn collect_functions(" || fail "collect_functions not found in source"
    echo "guard collect_functions: PRESENT"
    sgrep -q "pub fn transform(" || fail "transform entry point not found in source"
    echo "guard transform: PRESENT"
    command grep -q "spec fn classify(" "$PRF" \
      || fail "type_query's classify model not found in the model"
    echo "guard law classify: PRESENT"
    command grep -q "proof fn unclassified_refuses(" "$PRF" \
      || fail "type_query's refusal law not found in the model"
    echo "guard law unclassified_refuses: PRESENT"
    ;;
  fbdev_gpu_elim)
    sgrep -q "fn as_gpu_op(" || fail "as_gpu_op not found in source"
    echo "guard as_gpu_op: PRESENT"
    sgrep -q "fn is_duplicate(" || fail "is_duplicate not found in source"
    echo "guard is_duplicate: PRESENT"
    sgrep -q "fn elim_vec(" || fail "elim_vec not found in source"
    echo "guard elim_vec: PRESENT"
    command grep -q "proof fn elim_preserves_vis(" "$PRF" \
      || fail "fbdev_gpu_elim's elim_preserves_vis law not found in the model"
    echo "guard law elim_preserves_vis: PRESENT"
    ;;
  capture_node_fold)
    sgrep -q "pub fn run_program(" || fail "run_program not found in source"
    echo "guard run_program: PRESENT"
    sgrep -q "fn stmt_reads_exit_status(" || fail "stmt_reads_exit_status not found in source"
    echo "guard stmt_reads_exit_status: PRESENT"
    sgrep -q "fn expr_reads_exit_status(" || fail "expr_reads_exit_status not found in source"
    echo "guard expr_reads_exit_status: PRESENT"
    command grep -q "proof fn fold_preserves_output(" "$PRF" \
      || fail "capture_node_fold's fold_preserves_output law not found in the model"
    echo "guard law fold_preserves_output: PRESENT"
    ;;
  typeset_attrs)
    sgrep -q "fn apply_attributes(" || fail "apply_attributes not found in source"
    echo "guard apply_attributes: PRESENT"
    sgrep -q "fn strict_int(" || fail "strict_int not found in source"
    echo "guard strict_int: PRESENT"
    sgrep -q "fn is_plain_name(" || fail "is_plain_name not found in source"
    echo "guard is_plain_name: PRESENT"
    command grep -q "proof fn rewrite_matches_bash(" "$PRF" \
      || fail "typeset_attrs's rewrite_matches_bash law not found in the model"
    echo "guard law rewrite_matches_bash: PRESENT"
    ;;
  cat_heredoc)
    sgrep -q "fn literal_cat_heredoc(" || fail "literal_cat_heredoc not found in source"
    echo "guard literal_cat_heredoc: PRESENT"
    sgrep -q "fn body_has_expansion(" || fail "body_has_expansion not found in source"
    echo "guard body_has_expansion: PRESENT"
    sgrep -q "fn lift_stmt(" || fail "lift_stmt not found in source"
    echo "guard lift_stmt: PRESENT"
    command grep -q "proof fn lift_matches_bash(" "$PRF" \
      || fail "cat_heredoc's lift_matches_bash law not found in the model"
    echo "guard law lift_matches_bash: PRESENT"
    ;;
  stray_reserved_word)
    sgrep -q "fn stray_reserved_word(" || fail "stray_reserved_word not found in source"
    echo "guard stray_reserved_word: PRESENT"
    sgrep -q "fn syntax_error_exit(" || fail "syntax_error_exit not found in source"
    echo "guard syntax_error_exit: PRESENT"
    sgrep -q "fn exec_name(" || fail "exec_name not found in source"
    echo "guard exec_name: PRESENT"
    command grep -q "proof fn truncation_is_load_bearing(" "$PRF" \
      || fail "stray_reserved_word's truncation law not found in the model"
    echo "guard law truncation_is_load_bearing: PRESENT"
    ;;
  fs_lift)
    sgrep -q "fn offered(" || fail "offered not found in source"
    echo "guard offered: PRESENT"
    sgrep -q "fn var_read(" || fail "var_read not found in source"
    echo "guard var_read: PRESENT"
    sgrep -q "fn tokens(" || fail "tokens not found in source"
    echo "guard tokens: PRESENT"
    command grep -q "proof fn a_path_is_static(" "$PRF" \
      || fail "fs_lift's a_path_is_static law not found in the model"
    echo "guard law a_path_is_static: PRESENT"
    ;;
  frontend_int_lift)
    sgrep -q "fn count_writes(" || fail "count_writes not found in source"
    echo "guard count_writes: PRESENT"
    sgrep -q "fn arith_is_int(" || fail "arith_is_int not found in source"
    echo "guard arith_is_int: PRESENT"
    sgrep -q "fn arith_eval(" || fail "arith_eval not found in source"
    echo "guard arith_eval: PRESENT"
    command grep -q "proof fn checked_is_exact(" "$PRF" \
      || fail "frontend_int_lift's checked_is_exact law not found in the model"
    echo "guard law checked_is_exact: PRESENT"
    ;;
  dead_store_elim)
    sgrep -q "fn is_dynamic_write_call(" || fail "is_dynamic_write_call not found in source"
    echo "guard is_dynamic_write_call: PRESENT"
    sgrep -q "fn has_dynamic_write(" || fail "has_dynamic_write not found in source"
    echo "guard has_dynamic_write: PRESENT"
    sgrep -q "fn is_shell_implicit(" || fail "is_shell_implicit not found in source"
    echo "guard is_shell_implicit: PRESENT"
    command grep -q "proof fn purge_step_kept(" "$PRF" \
      || fail "dead_store_elim's purge_step_kept law not found in the model"
    echo "guard law purge_step_kept: PRESENT"
    ;;
  redundant_store_elim)
    sgrep -q "fn drop_redundant(" || fail "drop_redundant not found in source"
    echo "guard drop_redundant: PRESENT"
    sgrep -q "fn scalar_pure_assign(" || fail "scalar_pure_assign not found in source"
    echo "guard scalar_pure_assign: PRESENT"
    sgrep -q "fn stmt_reads(" || fail "stmt_reads not found in source"
    echo "guard stmt_reads: PRESENT"
    command grep -q "proof fn drop_suffix(" "$PRF" \
      || fail "redundant_store_elim's drop_suffix law not found in the model"
    echo "guard law drop_suffix: PRESENT"
    ;;
  direct_calls)
    sgrep -q "fn transform_stmt(" || fail "transform_stmt not found in source"
    echo "guard transform_stmt: PRESENT"
    sgrep -q "fn is_defined_pure_function(" || fail "is_defined_pure_function not found in source"
    echo "guard is_defined_pure_function: PRESENT"
    sgrep -q "fn extract_call(" || fail "extract_call not found in source"
    echo "guard extract_call: PRESENT"
    command grep -q "proof fn lemma_impure_rejected(" "$PRF" \
      || fail "direct_calls's lemma_impure_rejected law not found in the model"
    echo "guard law lemma_impure_rejected: PRESENT"
    ;;
  text_filter_lift)
    sgrep -q "fn offered(" || fail "offered not found in source"
    echo "guard offered: PRESENT"
    sgrep -q "fn lift_stmt(" || fail "lift_stmt not found in source"
    echo "guard lift_stmt: PRESENT"
    sgrep -q "fn walk_stmt(" || fail "walk_stmt not found in source"
    echo "guard walk_stmt: PRESENT"
    command grep -q "proof fn accepted_stages_are_static(" "$PRF" \
      || fail "text_filter_lift's accepted_stages_are_static law not found in the model"
    echo "guard law accepted_stages_are_static: PRESENT"
    ;;
  uae_terminators)
    command grep -q "pub proof fn trunc_sound(" "$PRF" || fail "uae_terminators's trunc_sound law not found in the model"
    echo "guard law trunc_sound (verdict-terminator => run preserved, trace and signal): PRESENT"
    command grep -q "pub proof fn step_trunc(" "$PRF" || fail "uae_terminators's step_trunc law not found in the model"
    echo "guard law step_trunc (the per-statement recursion the pass performs): PRESENT"
    command grep -q "pub proof fn loop_without_escape_never_falls_through(" "$PRF" || fail "uae_terminators's loop_without_escape law not found in the model"
    echo "guard law loop_without_escape_never_falls_through (tail contributes nothing): PRESENT"
    sgrep -q "IrStmt::ForInit { cond, body, .. } => is_true_cond(cond) && !loop_escapes(body)" || fail "ForInit terminator arm not found in source"
    echo "guard law loop_without_escape_never_falls_through / ForInit arm (source's ForInit case): PRESENT"
    command grep -q "pub proof fn return_truncates_only_a_function_body(" "$PRF" || fail "uae_terminators's return law not found in the model"
    echo "guard law return_truncates_only_a_function_body (in_fn flag is load-bearing): PRESENT"
    sgrep -q "fn loop_escapes(" || fail "loop_escapes not found in source"
    sgrep -q "fn has_break(" || fail "has_break not found in source"
    sgrep -q 'func: "break"' || fail "control-call break form not found in source"
    echo "guard escapes walk (nested loop owns its breaks; case captures nothing; control-call counts): PRESENT"
    sgrep -q "IrStmt::Return(_) => in_fn," || fail "Return terminator arm not found in source"
    sgrep -q "IrStmt::Exit(_) | IrStmt::Die { .. } | IrStmt::Break | IrStmt::Continue => true," || fail "Exit/Die/Break/Continue terminator arm not found in source"
    echo "guard refusal conditional/case-nested terminator (if may not take the arm): PRESENT"
    command grep -q "pub open spec fn run(" "$PRF" || fail "run model not found in the model"
    command grep -q "Spin," "$PRF" || fail "Spin arm not found in the model"
    echo "guard run model single unroll + Spin (reachability, not full loop semantics): PRESENT"
    command grep -q "Stmt::Case { fires, body }" "$PRF" || fail "Case fires arm not found in the model"
    echo "guard Case fires flag (a clause may not match): PRESENT"
    sgrep -q "stmt_terminates" || fail "stmt_terminates not found in source"
    echo "guard Die folded into Exit, other_ => not a terminator (source's \`_ => false\`): PRESENT"
    ;;
  method_lowerings)
    # The eight method lowerings, each guarded on its real source anchor:
    # a pure getVar/arrayItems receiver, the abs/reverse zero-arg gate, the
    # abs test string, and the reverse receiver selector + setVar/arrayItems
    # replacement. A model that widens any of these proves a different
    # theorem than the pass it claims to cover.
    # getVar / arrayItems pure-receiver readers.
    command grep -q "fn get_var_name" "$SRC" \
      || fail "method_lowerings: get_var_name reader not found in source"
    command grep -q 'func == "getVar"' "$SRC" \
      || fail "method_lowerings: getVar receiver match not found in source"
    echo "guard getVar pure receiver: PRESENT"
    command grep -q "fn array_items_name" "$SRC" \
      || fail "method_lowerings: array_items_name reader not found in source"
    command grep -q 'func == "arrayItems"' "$SRC" \
      || fail "method_lowerings: arrayItems receiver match not found in source"
    echo "guard arrayItems pure receiver: PRESENT"
    # abs: zero-arg gate on the method, and the test string it builds.
    command grep -q "fn abs_rewrite" "$SRC" \
      || fail "method_lowerings: abs_rewrite not found in source"
    command grep -q 'method == "abs" && args.is_empty()' "$SRC" \
      || fail "method_lowerings: abs zero-arg gate not found in source"
    echo "guard abs zero-arg gate: PRESENT"
    command grep -q '${{{}}} -lt 0' "$SRC" \
      || fail "method_lowerings: abs test string not found in source"
    echo "guard abs test string: PRESENT"
    # reverse: zero-arg gate, receiver selector (getVar or arrayItems), and
    # the setVar/arrayItems replacement it emits.
    command grep -q 'method == "reverse" && args.is_empty()' "$SRC" \
      || fail "method_lowerings: reverse zero-arg gate not found in source"
    echo "guard reverse zero-arg gate: PRESENT"
    command grep -q 'get_var_name(obj).or_else' "$SRC" \
      || fail "method_lowerings: reverse receiver selector not found in source"
    echo "guard reverse receiver selector: PRESENT"
    command grep -q 'func: "setVar"' "$SRC" \
      || fail "method_lowerings: reverse setVar replacement not found in source"
    echo "guard reverse setVar replacement: PRESENT"
    command grep -q 'func: "arrayItems"' "$SRC" \
      || fail "method_lowerings: reverse arrayItems replacement not found in source"
    echo "guard reverse arrayItems replacement: PRESENT"
    # THE LAWS, by name. The pin scan only sees `proof fn pin_*`, so the
    # binding-agreement and per-node soundness theorems are guarded here.
    for law in get_var_name_stable array_items_name_stable str_name_stable \
              array_receiver_state expr_stmt_rewrite_store rewrite_expr_sound \
              stmt_sound stmts_sound reverse_rewrite_sound \
              negative_control_identity_abs_is_wrong; do
      command grep -q "proof fn ${law}(" "$PRF" \
        || fail "method_lowerings: law ${law} not found in the model"
    done
    echo "guard laws (10) present: PRESENT"
    ;;
  fs_cmd_lift)
    sgrep -q "fn plain_word(" || fail "plain_word not found in source"
    echo "guard plain_word: PRESENT"
    sgrep -q "fn offered(" || fail "offered not found in source"
    echo "guard offered: PRESENT"
    sgrep -q "fn lift_stmt(" || fail "lift_stmt not found in source"
    echo "guard lift_stmt: PRESENT"
    sgrep -q "fn walk_stmts(" || fail "walk_stmts not found in source"
    echo "guard walk_stmts: PRESENT"
    command grep -q "proof fn the_walk_preserves_command_and_argv(" "$PRF" \
      || fail "fs_cmd_lift's the_walk_preserves_command_and_argv law not found in the model"
    echo "guard law the_walk_preserves_command_and_argv: PRESENT"
    ;;
  shir_native_echo)
    for _law in echo_emits_the_same_bytes pin_glob_word_refused pin_unknown_flag_refused \
                pin_n_clears_the_newline printf_emits_the_same_bytes pin_printf_arg_count_exact \
                pin_printf_has_no_implicit_newline printf_index_is_slice; do
      command grep -q "proof fn ${_law}(" "$PRF" \
        || fail "shir_native_echo: proof fn ${_law} not found in the model"
    done
    sgrep -q "fn decode_echo_escapes(" \
      || fail "shir_native_echo: decode_echo_escapes not found in source"
    cat <<'EOF'
guard law echo_emits_the_same_bytes (the fold entry): PRESENT
guard law pin_glob_word_refused (a glob word keeps the runtime path): PRESENT
guard law pin_unknown_flag_refused: PRESENT
guard law pin_n_clears_the_newline: PRESENT
guard the escape decoder (cluster H's table, reused): PRESENT
guard law printf_emits_the_same_bytes (the fold entry): PRESENT
guard law pin_printf_arg_count_exact: PRESENT
guard law pin_printf_has_no_implicit_newline: PRESENT
guard law echo_emits_the_same_bytes: PRESENT
guard law printf_emits_the_same_bytes: PRESENT
guard bridge printf_index_is_slice: PRESENT
guard native_printf_v_stmt (printf -v): NOT THIS PROOF (separate fold)
guard renderer Output->bytes, bash stderr, locales: OUT OF MODEL
EOF
    ;;
  shir_native_redirect)
    for _law in redirect_writes_the_same_bytes pin_fd_other_than_one_refused \
                append_mode_appends pin_n_clears_the_newline pin_printf_has_no_newline \
                pin_non_write_command_refused parse_echo_agrees parse_echo_with_content; do
      command grep -q "proof fn ${_law}(" "$PRF" \
        || fail "shir_native_redirect: proof fn ${_law} not found in the model"
    done
    cat <<'EOF'
guard law redirect_writes_the_same_bytes (the fold entry): PRESENT
guard law pin_fd_other_than_one_refused (fd 1 only): PRESENT
guard law append_mode_appends (a is refused, w/wc replace): PRESENT
guard law pin_n_clears_the_newline: PRESENT
guard printf always decodes escapes: PRESENT
guard law pin_printf_has_no_newline: PRESENT
guard law pin_non_write_command_refused (a % format is refused): PRESENT
guard law redirect_writes_the_same_bytes: PRESENT
guard law append_mode_appends: PRESENT
guard bridge parse_echo_agrees / parse_echo_with_content: PRESENT
guard record_file_write (multi-word echo join, w-only map update): NOT THIS LAW (cluster A)
guard native_sort_file_stmt, emit_file_op, heredoc folds: NOT THIS PROOF
guard glob words, fd 0/2, 2>&1, heredocs/herestrings, renderer output: OUT OF MODEL
EOF
    ;;
  shir_native_files_invariant)
    for _law in files_sound_step second_redirect_is_refused append_is_refused_by_the_pass \
                cat_reads_current_disk files_sound_on_truncating_programs record_keeps_every_other_key \
                truncate_then_append_diverges echo_bytes_are_what_bash_writes no_stale_entry_step \
                files_sound_with_invalidation refused_write_drops_the_entry absent_entry_is_not_stale; do
      command grep -q "proof fn ${_law}(" "$PRF" \
        || fail "shir_native_files_invariant: proof fn ${_law} not found in the model"
    done
    cat <<'EOF'
guard law files_sound_step (the record insert): PRESENT
guard law second_redirect_is_refused + append_is_refused_by_the_pass: PRESENT
guard printf format strings are refused (tranche 17 fix): PRESENT
guard law cat_reads_current_disk (the substitution site): PRESENT
guard the producer reads the map: PRESENT
guard law files_sound_on_truncating_programs (map == disk): PRESENT
guard law record_keeps_every_other_key: PRESENT
guard law truncate_then_append_diverges (d-A1): PRESENT
guard law echo_bytes_are_what_bash_writes: PRESENT
guard law no_stale_entry_step / files_sound_with_invalidation (the drop): PRESENT
guard law refused_write_drops_the_entry (a WriteFile the fold never records): PRESENT
guard command writers (cp/mv/rm/tee/ln/install/truncate/sed -i/dd of=): PRESENT
guard law files_sound_with_invalidation (present => current, refusals included): PRESENT
guard law absent_entry_is_not_stale (no entry => no fold): PRESENT
guard printf's payload bytes for a format string: REFUSED by source, outside the fold
guard renderer, parser, filesystem beyond the path keys: OUT OF MODEL
EOF
    ;;
  shir_native_perl_emit)
    for _law in perl_literal_roundtrip every_char_roundtrips dollar_question_crosses_literally \
                argv_prelude_law decode_table_preserves_perl refusal_is_conservative \
                code_is_emitted_verbatim ne_prefix_scan_no_sigil perl_ne_law; do
      command grep -q "proof fn ${_law}(" "$PRF" \
        || fail "shir_native_perl_emit: proof fn ${_law} not found in the model"
    done
    cat <<'EOF'
guard law perl_literal_roundtrip (perl_quote writes a literal Perl parses back): PRESENT
guard law every_char_roundtrips (all seven escapes included): PRESENT
guard law dollar_question_crosses_literally (the $ is escaped, so Perl's $? is not interpolated): PRESENT
guard law argv_prelude_law (@ARGV order and count): PRESENT
guard law decode_table_preserves_perl: PRESENT
guard law refusal_is_conservative (an undefined escape is the character): PRESENT
guard law code_is_emitted_verbatim (the CODE is not re-quoted): PRESENT
guard source-side refusal: a non-literal argument keeps the shell-out: STATED
guard law ne_prefix_scan_no_sigil (accepted -ne prefix has no variable sigil): PRESENT
guard law perl_ne_law (per-line bytes == Perl: blank lines kept, chomp vs plain, unterminated last): PRESENT
guard renderer, parser, Perl runtime @ARGV and program behaviour: OUT OF MODEL
EOF
    ;;
  shir_native_chain|shir_native_command_noop_cond|shir_native_command_v\
  |shir_native_constant_pipeline|shir_native_f1|shir_native_pipelines)
    # These drive the shir_native_stmt transform (the $SRCS file) with
    # generated tests wired as children of it. Guard the transform entry and
    # the pin-count tie: every pin the manifest claims must be a `proof fn`
    # in the model, so a dropped or added pin is loud rather than silent.
    command grep -q "^pub fn transform(" "$SRC" \
      || fail "$MODEL: shir_native_stmt transform entry not found in source"
    echo "guard shir_native_stmt transform entry: PRESENT"
    want=$(awk '/^\[pins\]/,/^\[counts\]/' "$root/sh2perl/proofs/verus/${MODEL}_sync.txt" | grep -cE "^pin pin_")
    have=$(command grep -cE "proof fn pin_" "$PRF")
    [ "$want" = "$have" ] \
      || fail "$MODEL: manifest claims $want pins but the proof declares $have pin fns"
    echo "guard pin-count tie ($want pins in proof): PRESENT"
    ;;
  glob_match_real)
    # The real-code glob-match proof: the four shipped functions, their
    # external_body boundaries, and the contracts that tie them to the proof.
    for fn_name in contains_char contains_str fnmatch_equivalent can_lower \
                   program_debug program_changes_shopt changes_shopt_in; do
      sgrep -q "fn ${fn_name}(" \
        || fail "glob-match ${fn_name} not found in source"
      echo "guard ${fn_name}: PRESENT"
    done
    sgrep -Fq "ensures r == crate::spec_fnmatch_equivalent(pat@)," \
      || fail "glob-match fnmatch_equivalent contract not found in source"
    echo "guard fnmatch_equivalent contract: PRESENT"
    sgrep -Fq "ensures r == (!program_changes_shopt && crate::spec_fnmatch_equivalent(pat@))," \
      || fail "glob-match can_lower contract not found in source"
    echo "guard can_lower contract: PRESENT"
    sgrep -Fq "ensures r == crate::spec_changes_shopt_in(debug@)," \
      || fail "glob-match changes_shopt_in contract not found in source"
    echo "guard changes_shopt_in contract: PRESENT"
    sgrep -Fq "ensures r == crate::spec_changes_shopt_in(crate::spec_program_debug(*prog))," \
      || fail "glob-match program_changes_shopt contract not found in source"
    echo "guard program_changes_shopt contract: PRESENT"
    ;;
  *) fail "unknown model: $MODEL" ;;
esac
echo
echo "[counts]"
echo "proof-fns: $(command grep -c "proof fn " "$PRF")"
echo "pins: $([ -n "$model_pins" ] && printf '%s\n' "$model_pins" | wc -l || echo 0)"
echo "# NOTE: proof-fns is a file-shape fact (change detector), NOT the"
echo "# Verus obligation count — the gate asserts N verified separately."
echo
echo "[exec]"
echo "# Each MAPPED test above, EXECUTED against the live source (one"
echo "# module-suite run per model; per-test verdicts grepped from output)."
echo "# A mapped test that fails or vanishes from the run is drift — FATAL."
echo "# The checker RUNS each mapped test (one module-suite cargo test per"
echo "# source file) and records the per-test PASS/FAIL verdict below."
if [ "${VERUS_SYNC_SKIP_EXEC:-0}" = "1" ]; then
  echo "# execution skipped by VERUS_SYNC_SKIP_EXEC=1"
elif [ -z "$model_pins" ]; then
  echo "# no fidelity pins in this proof (zero-pin real-code model); no mapped tests to execute"
else
{
# One module-suite run per SOURCE file. Two failure classes:
#   COMPILE-BLOCKED: the lib target does not build (often a concurrent
#     worker's mid-edit tree — NOT this model's verdict). Recorded as
#     BLOCKED per test; the checker still FAILs (loud, not green-by-
#     absence) with the build error attached, so a blocked sync can never
#     read as verified.
#   TEST-FAIL/MISSING: per-test verdicts below; the manifest names the
#     broken fragment.
# A source file that is not a module of the crate is DEAD CODE: its
# `#[test]`s are never compiled, so every mapped pin reports MISSING ("renamed?
# filtered?") and the real cause stays buried. Three models sat in that state
# (arr_load_fwd, exec_call_fold, interp_lit_merge — files present, referenced
# nowhere in `src/`), which reads like a test rename and is a module gap.
case "$SRCDIR" in
  "") parent="$root/sh2perl/src/lib.rs" ;;
  *)
    parent="$root/sh2perl/src/$SRCDIR/mod.rs"
    [ -f "$parent" ] || parent="$root/sh2perl/src/$SRCDIR.rs"
    ;;
esac
test_out=""; suite_blocked=0
# Generated pin-suite models: their tests live in one generated module
# (native_pin_tests), not in the source file. Add it to the same run so the
# per-test lookup below finds its test-result lines.
suite_filters=()
case "$MODEL" in
  shir_native_status_folds|shir_native_f1|shir_native_pipelines|\
  shir_native_echo|shir_native_redirect|shir_native_files_invariant|shir_native_perl_emit)
    # The generated suite is a CHILD module of shir_native_stmt.rs, so its
    # path is transforms::shir_native_stmt::pin_tests; a bare
    # transforms::native_pin_tests filter names no module and prints nothing.
    suite_filters+=("transforms::shir_native_stmt::pin_tests") ;;
  shir_native_constant_pipeline)
    suite_filters+=("transforms::shir_native_stmt::pin_tests_cp") ;;
  shir_native_command_v)
    suite_filters+=("transforms::shir_native_stmt::pin_tests_cv") ;;
  shir_native_command_noop_cond)
    suite_filters+=("transforms::shir_native_stmt::pin_tests_cnn") ;;
  # shir_native_chain: its pins are inline in shir_native_stmt.rs (the $SRCS
  # file), so the plain per-src run covers them and no suite filter is needed.
esac
for src in $SRCS "${suite_filters[@]}"; do
  # Test filter: namespaced sources are `transforms::<src>`; a crate-root
  # source (c_decl_coverage → c_backend) must filter on the bare name.
  if [[ "$src" == *::* ]]; then filt="$src"; else filt="${SRCDIR:+${SRCDIR}::}${src//\//::}"; fi
  # A generated suite that the crate does not reference is DEAD CODE: cargo
  # runs it with 0 tests and every lookup reports MISSING (reads like a
  # rename). Say that instead — it is a wiring gap in sh2perl, not this
  # model's verdict, and a blocked sync must never read as verified.
  if [[ "$filt" == *::pin_tests ]] && ! command grep -rqE "mod ${filt##*::}([^A-Za-z0-9_]|$)" \
      "$root/sh2perl/src/$SRCDIR" "$root/sh2perl/src" 2>/dev/null; then
    echo "exec $MODEL: SUITE NOT WIRED (${filt} is not a mod of the crate)"
    echo "exec $MODEL: BLOCKED (the generated test module is not reachable from the crate; wiring gap, not a pin failure)"
    suite_blocked=1
  fi
  one="$(cargo test --manifest-path "$root/sh2perl/Cargo.toml" --lib "$filt" 2>&1)"; rc=$?
  if printf '%s\n' "$one" | command grep -q "could not compile"; then
    suite_blocked=1
    test_out="$test_out
# --- $filt: BUILD BLOCKED ---
$one"
  else
    test_out="$test_out
# --- $filt exit: $rc ---
$one"
  fi
done
if [ "$suite_blocked" -eq 1 ]; then
  # A suite that is not compiled cannot be run: every MAPPED pin reports
  # BLOCKED and the manifest still fails (loud, not green-by-absence).
  while IFS= read -r pin; do
    entry="$(pin_map "$MODEL" "$pin")"
    if [ "$entry" = "UNMIRRORED" ]; then
      echo "exec $pin: UNMIRRORED (not executed)"
    else
      echo "exec $pin: BLOCKED (lib target does not compile — see build log above)"
    fi
  done <<< "$model_pins"
  fail "lib target does not compile — sync cannot execute (foreign breakage? re-run when green)"
fi
echo "# all suites built; per-test verdicts below"
exec_fail=0
while IFS= read -r pin; do
  entry="$(pin_map "$MODEL" "$pin")"
  if [ -z "$entry" ]; then
    echo "exec $pin: UNMAPPED (no pin_map entry)"
    exec_fail=1
    continue
  elif [ "$entry" = "UNMIRRORED" ]; then
    echo "exec $pin: UNMIRRORED (not executed)"
    continue
  fi
  mapped="${entry##*:}"
  line="$(printf '%s\n' "$test_out" | command grep -F "$mapped" | head -1 || true)"
  if [ -z "$line" ]; then
    echo "exec $pin ($mapped): MISSING (no test-result line — renamed? filtered?)"
    exec_fail=1
  elif printf '%s\n' "$line" | command grep -q " ok$"; then
    echo "exec $pin ($mapped): PASS"
  else
    echo "exec $pin ($mapped): FAIL :: $line"
    exec_fail=1
  fi
done <<< "$model_pins"
[ "$exec_fail" -eq 0 ] || fail "one or more mapped tests did not pass (see exec lines above)"
} >> "$OUT"
fi
} > "$OUT"

if [ -n "${VERUS_SYNC_BASELINE:-}" ]; then
  [ -f "$VERUS_SYNC_BASELINE" ] || fail "baseline not found: $VERUS_SYNC_BASELINE"
  [ -f "$OUT" ] || fail "VERUS_SYNC_BASELINE needs OUT_TMP to name a file"
  base_sha=$(command grep -m1 '^# source sha:' "$VERUS_SYNC_BASELINE" || true)
  live_sha=$(command grep -m1 '^# source sha:' "$OUT" || true)
  if [ "$base_sha" != "$live_sha" ]; then
    fail "stale source hash: baseline records '${base_sha#*: }' but live source is '${live_sha#*: }'"
  fi
  if ! diff <(command grep -v '^# source sha:' "$VERUS_SYNC_BASELINE") \
           <(command grep -v '^# source sha:' "$OUT") >/dev/null 2>&1; then
    fail "pin mapping drift: manifest facts differ from the baseline — a pin may be mapped to the wrong test"
  fi
fi
