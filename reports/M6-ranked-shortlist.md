## Runtime reachability census (render-side, fixed-string)

Method: render every corpus program with the working `--target py` CLI, keep only surviving renders, then `grep -F` each of the four named emitted shapes once per render. Owners are programs whose render contains the shape; counts are `grep -c` sums across renders, not estimates.

### Census inputs
- Sources: `sh2perl/examples/*.sh`
- Renderer: `otranspilerl/target/debug/otranspilerl-cli`
- Patterns (exact emitted text):
  - `2096`: `__sh_pipe_status(`
  - `7087/13266`: `__sh_bash_in(`
  - `5286/8319/13106`: `__sh_bash(`

### 1. `2096` — `__sh_pipe_status(`

Owners (5 programs, 10 lines total):
- `typeset-cmdsub`
- `for-loop-dollar-at`
- `018_grep_params`
- `015_grep_advanced`
- `000__07_find_path_commands`

Count: `__sh_pipe_status(` appears 10 times across rendered programs.

### 2. `7087` + `13266` — `__sh_bash_in(`

Owners: none in the current corpus renders.

Count: `__sh_bash_in(` appears 0 times across rendered programs.

### 3. `5286` + `8319` + `13106` — `__sh_bash(`

Owners (any `__sh_bash(` line in the render), 18 programs, 36 lines total:
- `typeset-cmdsub`
- `parse-heredoc-redirect-chain`
- `parse-eval-multiline`
- `parse-dollar-paren-pipe`
- `nested-subshell-paren`
- `for-loop-dollar-at`
- `double-paren-subshell`
- `complex-command-substitution`
- `arith-ambiguous-double-paren`
- `070_gnuisms_thorough`
- `064_hard_to_generate`
- `064_23_complex_error_handling_traps`
- `062_hard_to_lex`
- `062_12_complex_string_interpolation`
- `018_grep_params`
- `015_grep_advanced`
- `000__07_find_path_commands`
- `000__04h_complex_examples`

Count: `__sh_bash(` appears 36 times across rendered programs.

### 4. `5286` + `8319` + `13106` — `__sh_bash(` call sites (def line + `r = __sh_bash(text, pos, env)` pass-through excluded)

Owners (13 programs, 1 call-site line each in the current renders):
- `000__04h_complex_examples`
- `062_12_complex_string_interpolation`
- `062_hard_to_lex`
- `064_23_complex_error_handling_traps`
- `064_hard_to_generate`
- `070_gnuisms_thorough`
- `arith-ambiguous-double-paren`
- `complex-command-substitution`
- `double-paren-subshell`
- `nested-subshell-paren`
- `parse-dollar-paren-pipe`
- `parse-eval-multiline`
- `parse-heredoc-redirect-chain`

Count: 13 `__sh_bash(` call-site lines after excluding the helper definition and the `r = __sh_bash(text, pos, env)` pass-through shape.

Notes:
- The 5 programs in the `2096` census also appear in the `__sh_bash(` census, so they own both a `__sh_pipe_status` site and a `__sh_bash(` site in the same render.
- The `__sh_bash_in(` census is zero in the rendered corpus today; that is a render result, not a claim that the emitter line is unreachable in every possible program.
- These are render-side reachability results for the corpus, from `grep` on rendered python. They are not a proof that no future program can hit these arms.
