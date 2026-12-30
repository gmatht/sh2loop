M6 render-side emitter-arm census (pinned + corpus suite, single clean render).

Render health: 559 surviving renders from `sh2perl/examples/*.sh` via
`otranspilerl/target/debug/otranspilerl-cli --target py`. No emitter,
pass, harness file, or golden file was modified for this census.

Method: one clean render of every corpus program into a temp tree, then
fixed-string `grep -F` on the rendered `.py` trees for each of the four
named emitter patterns: `__sh_bash(`, `__sh_here(`, `__sh_re_bridge(`,
`__sh_run_todo_pure(`. Counts are `grep -c` sums across renders, not
estimates. Per-owner line counts are shown in parentheses.

Results:

1. `__sh_bash(` — raw bash rendering of operator/expression arms that did
   NOT get a shir pass
   - owner count: 18
   - line count: 36
   - owners (alphabetized, line counts in parens):
     - 000__04h_complex_examples (2)
     - 000__07_find_path_commands (2)
     - 015_grep_advanced (2)
     - 018_grep_params (2)
     - 062_12_complex_string_interpolation (2)
     - 062_hard_to_lex (2)
     - 064_23_complex_error_handling_traps (2)
     - 064_hard_to_generate (2)
     - 070_gnuisms_thorough (2)
     - arith-ambiguous-double-paren (2)
     - complex-command-substitution (2)
     - double-paren-subshell (2)
     - for-loop-dollar-at (2)
     - nested-subshell-paren (2)
     - parse-dollar-paren-pipe (2)
     - parse-eval-multiline (2)
     - parse-heredoc-redirect-chain (2)
     - typeset-cmdsub (2)

2. `__sh_here(` — perl-side herestring rendering (the helper present in the
   current renderer)
   - owner count: 10
   - line count: 20
   - owners (alphabetized, line counts in parens):
     - 045_shell_calling_perl (2)
     - 063_18_complex_here_string (2)
     - 063_18_redirect_here_string (2)
     - 063_hard_to_parse (2)
     - 070_gnuisms_thorough (2)
     - heredoc-binary-data (2)
     - parse-heredoc-paren (2)
     - parse-herestring (2)
     - parse-unterminated-heredoc (2)
     - test_redirect_here_string (2)

3. `__sh_re_bridge(` — separate sealed test processes
   - owner count: 0
   - line count: 0

4. `__sh_run_todo_pure(` — todo-only programs rendered as pure python
   - owner count: 0
   - line count: 0

Items unchanged from baseline (no changes made in this census):
- render health is the count of surviving renders from this single clean render
  run; it is not asserted against a pinned baseline number here.
- shape-pin counts were not touched; no renderer, pass, harness file, or golden
  file was modified.
