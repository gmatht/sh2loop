# M6 done checklist (observable, testable)

Current verified state from the M6 turn. The M6 files are committed locally (sh2perl commit, then workspace submodule bump); no push, PR, or merge was made.

## Output-arm `__sh_arith_dollar` guard (the last open correctness gap)

**Verification result: PASS**

- [x] `sh2perl/src/python_backend.rs` `IrStmt::Output` arm computes
      `guarded = v.contains("__sh_strict(") || v.contains("__sh_arith_dollar(")`
      and wraps the printed statement in
      `try:` / `except __ShExpandError:` / `__sh_rc = 1` — the same guard the
      `IrStmt::Assign` (which now also matches `__sh_arith_dollar(`) and `Expr`
      arms apply.
- [x] New witness example `sh2perl/examples/printf-positional-arithmetic.sh`
      (`printf "[%s]\n" "$(( $1 + 0 ))"`, `echo "rc=$?"`, `$1 * 2`, and a
      function call with `$1 + 3`).
- [x] New w7 test `output_statement_positional_arithmetic_is_guarded` PASS.
      It runs the shared `EchoFold` ingress pass before `shir_to_python`, which
      is what the real `--target py` path does and what actually lowers
      `printf %s` to `IrStmt::Output` (the bare `shir_to_python` path keeps it
      as an `Expr` call). `w7_tests.rs` now has 44 tests: **43 pass / 1 fail**;
      the one failure is the plan-excluded heredoc test below.
- [x] Witness behavior (fresh CLI render `/tmp/pp2.py`; test also runs both):
      bash and python3 both print `[0]`, `rc=0`, `rc=1`, `<7>`, `<3>` and both
      exit 0; the failed `$1 * 2` prints nothing and stores `__sh_rc = 1`
      instead of raising an uncaught `__ShExpandError`. Render contains
      `print(f"[{__sh_arith_dollar("$1 + 0", ...)}]\n", end="")`,
      `__sh_rc = 0` in the try branch, `except __ShExpandError:` and
      `__sh_rc = 1`.
- [x] Five shape pins added to `harness/py-golden-shapes.txt` for
      `printf-positional-arithmetic`: `+ __sh_arith_dollar\("$1 \+ 0"`,
      `+ __sh_arith_dollar\("$1 \* 2"`, `+ except __ShExpandError:`,
      `+ __sh_rc = 1`, `- __sh_bash_in\(`. All 150 shape checks pass.

## M6a — `__sh_bash_in` → `__sh_here` herestring seam

**Verification result: PASS**

- [x] Witnesses in `python_backend/w7_tests.rs` (render → bash and python3 →
      identical stdout/exit + shape check) all PASS:
      `herestring_into_an_external_runs_without_a_shell` (`tr … <<< "$(…)"`),
      `herestring_status_is_the_commands` (`grep -q hello <<< "hello world"`),
      `herestring_with_a_stdout_target_keeps_one_run` (`… >/dev/null <<< data`).
- [x] Fresh `--target py` renders of `063_18_complex_here_string` and
      `parse-herestring`: 2 `__sh_here(` occurrences each (definition + call),
      0 `__sh_bash_in(`, 0 `__sh_bash(`.
- [x] Census M6b helper-def block: `__sh_here defs 10` (body 0, helper 10),
      `__sh_bash_in defs 0`, `net M6a def movement +10`; overall
      `bashReentryIn 0`, `bashReentryInHelper 0`, `bashReentryInPreamble 0`,
      `bashSeamsIn 0`.
- [x] Plan expected `__sh_bash_in` call sites 26 → ~12; final is **0** because
      the later M6 cuts retired the remaining text path too.
- [x] Shape pins `+ __sh_here\(` / `- __sh_bash_in\(` for the three herestring
      programs pass (`py-static.sh --strict`).

## M6b — `FsPredicate` native `-nt / -ot / -ef / -O / -N / -G`

**Verification result: PASS**

- [x] `shir_passes/fs_predicate.rs`: `FsPredicate` enum + `parse(flag)` +
      `is_binary`; 3/3 unit tests PASS (`cargo test --lib
      shir_passes::fs_predicate`).
- [x] Exec-argv `test` path renders all six flags natively:
      `parse-samefile-operator` and `samefile-operator` use guarded
      `os.path.samefile`; `test-operator-missing` uses `-O` via
      `os.stat().st_uid == os.geteuid()`, `-G` via
      `os.stat().st_gid == os.getegid()`, `-N` via `st_mtime > st_atime`,
      `-nt/-ot` via `os.path.exists` + `os.path.getmtime` guards.
- [x] Fresh renders of all three programs: **0 `__sh_bash(`** calls.
- [x] w7 predicate witnesses PASS:
      `file_predicates_spell_all_six_flags`,
      `file_predicates_are_native_and_follow_bash`,
      `exec_argv_file_predicates_are_native_and_follow_bash` (each compares
      bash vs python3 stdout and exit on tmp old/new/missing/same-inode files).
- [x] Shape pins for the three programs pass; `test_predicate_not_native = 0`
      in `py-remaining-bash-calls.report.txt`.

## M6c — W7 residue: capture-side `run_spec`, pipeline-stage fds, grouped-herestring captures

**Verification result: PASS**

- [x] `shir_passes/run_spec.rs` unit tests: **22/22 PASS**
      (`cargo test --lib shir_passes::run_spec`), including the M6c additions:
      `a_file_stdin_is_a_run_with_a_dynamic_path`,
      `a_stderr_file_target_is_a_spec`, `a_captured_2_to_1_merges_stderr`,
      `a_branch_may_exec_the_builtins_that_are_programs`,
      `a_capture_refuses_a_stdout_file_and_a_file_stdin_with_stderr`, plus
      heredoc/herestring/argv/refusal cases.
- [x] M6c capture-side witnesses in `w7_tests.rs` PASS:
      `a_file_stdin_capture_carries_a_stderr_file`,
      `a_file_stdin_capture_merges_stderr`,
      `a_capture_appends_stderr_with_double_gt`, plus
      `a_file_stdin_capture_runs_without_a_shell` and
      `a_herestring_capture_feeds_its_payload`.
- [x] M6c (`2>>` append support in `run_spec` and
      `__sh_cap_fd`/`__sh_cap_file`'s `__err_append`, plus file-stdin + stderr
      file/merge capture shapes) is recorded in the census pins; the M6c
      re-pin note records `bashReentry` staying 12 because no remaining body
      site moved.
- [x] Real census measures for the M6c row:
      statement-level `bashReentry` **12** (plan target 12; helper 5 and
      preamble 27 due to the new witness example's `__sh_bash` helper);
      raw `bashText` **43** (10 body + 11 helper + 22 preamble, matching the
      plan's 43); `bashSeams` **38** (the re-based counter — the plan's 59 was
      the old metric that counted definitions; pins record the re-basing
      12 + 4 + 10 + 12 = 38); `__sh_bash_in(` call sites **0** (plan ~1;
      text path fully retired); `bashReentryIn` **0**.
- [x] `idiomDebt` **1,090** (body 834 + helper 256) vs the plan's 1,220
      snapshot: the pins record later hygiene/seam cuts down to the committed
      pin 1,084, plus +6 body debt from the new Output-arm witness example.

## Shared passes / w7 test suite

- [x] `cargo test --lib shir_passes::run_spec`: **22 passed; 0 failed**.
- [x] `cargo test --lib shir_passes::fs_predicate`: **3 passed; 0 failed**.
- [x] `cargo test --lib python_backend::w7_tests`: at the M6 baseline
      checkpoint **43 passed; 1 failed** (44 tests; the failure was the
      pre-existing heredoc test below). In the follow-up that test was updated
      to its honest native print shape and the suite is now **44 passed;
      0 failed** (45 tests were briefly tried with a later-reverted seam
      experiment; the kept tree has 44). Logs: `/tmp/runspec_final3.log`,
      `/tmp/fspred_final3.log`, `/tmp/w7_final3.log`, `/tmp/w7_followup.log`.

## Corpus delta from the plan pin (556 examples → 560) and the three formerly-red programs

**Nothing silently added or moved. Every difference has a named origin.**

Counts verified from git (`git -C sh2perl ls-tree -r --name-only <c> examples |
grep '\.sh$' | wc -l`): `38c74d67^` = **556**, `38c74d67` = **557**,
`93d2924f^` = **557**, `93d2924f` = **559**; on disk now
`ls sh2perl/examples/*.sh | wc -l` = **560**.

The +3 external corpus programs:

1. `n_walrus.sh` — sh2perl commit **`38c74d67`** (2026-12-16, "test:
   n_walrus.sh — `[ -N FILE ]` regression (mtime > atime, sub-second)").
   This is the M6b `-N` regression program.
2. `063_18_redirect_here_string.sh` — sh2perl commit **`93d2924f`**
   (2026-12-18, "Add M6 staging files: w7_tests.rs, w7 probe,
   redirect_here_string examples"). M6a/M6c staging.
3. `test_redirect_here_string.sh` — same commit **`93d2924f`** (the redirect
   manifest's generated test).

The +1 program added by this turn is the deliberate Output-arm witness:
`printf-positional-arithmetic.sh` (untracked new example); 556 + 3 + 1 = **560**.

The three programs that were red in the plan pin now pass for genuine
in-scope reasons:

- `063_04_complex_parameter_expansion` and `063_hard_to_parse` — fixed by
  sh2perl commit **`7c3b8ddd`** (2026-12-05, "python: a sliced `!`-name is
  bash's bad substitution, not an empty word"; adds shared
  `shir_passes/bad_substitution.rs`, 4 files, 117 insertions). The pins file
  records the exact failure and fix: the two programs emitted a stray third
  line / bash_rc=1 py_rc=0 when ending on `${!p*[@]:0:3}`; now the word renders
  nothing, stores real status 1, and `lazy_rc = false` makes the tail exit 1.
  Isolated fresh `harness/fail-py` runs PASS both programs.
- `057_case` — fixed on the **harness** side by workspace commit
  **`09698727d`** (2026-12-05, "fail-py hands the python side bash's `$0`:
  549/0/7"). `harness/fail-py:76` runs the python side with
  `SH2_ARGV0=prog.sh`; the renderer reads
  `os.environ.get("SH2_ARGV0", sys.argv[0])`, so the only difference (`Usage:
  prog.sh …` vs `prog.py`) is gone. Isolated fresh `harness/fail-py 057_case`
  PASS.

Isolated fresh results: `057_case` PASS, `063_04` PASS,
`063_hard_to_parse` PASS (all resumed=0, FAIL=0).

## Stale shape pin `parse-heredoc-eof-unexpected` (proved stale, not made green)

- Old pin expected
  `__sh_here\(\["cat"\], f"{VAR} more {VAR2} text`.
- On the pre-M6a tree `1775443f` (verified in the earlier pre-M6a worktree run,
  log `/tmp/pre_m6_test.log`, lines 748–755) the same program already rendered
  `print("hello more world text\n", end="")` — because `${VAR}` / `${VAR2}`
  expand before `cat_heredoc` lifts the heredoc to a native print. The pin was
  stale, not the test.
- `harness/py-golden-shapes.txt` now pins
  `+ print\("hello more world text\\n", end=""\)`, `- __HEREDOC__`,
  `- __sh_here\(`. This does not bless the plan-excluded heredoc test: that
  test still fails its old `__sh_here(["cat"], ` assertion unchanged.

## Census: real numbers and why each differs from the plan pins

Plan pins (556 renders): `bashReentry` **116** (body 60), helperDefs 919,
helperSites 2,096, idiomDebt 1,317, `todo` 66 in 45 programs.

Fresh current (`harness/py-idiom-census.sh --json`, log
`/tmp/census_final3.log`, exit 0; rendered set **553 programs + 7 bashRejected
= 560 examples**, `emitFailed: false`):

| Counter | Plan pin | Current | Why it differs |
|---|---:|---:|---|
| rendered examples | 556 | 553 rendered + 7 rejected = 560 | +3 corpus commits + 1 new witness example; 7 examples are `bash -n` rejects |
| `bashReentry` (body) | 116 | **12** | Plan 116 was the uncorrected raw count before the M6a–M6i cuts; pins record the corrected metric 60 → 12. Current raw total is 44 = body 12 + helper 5 + preamble 27. |
| `bashReentryIn` | — | **0** | All `__sh_bash_in(` call sites retired (`sh_bash_in_defs` 0). |
| `bashSeams` | — | **38** | Re-based metric (12+5+10+11 = 38); plan-era 59 counted definitions. |
| `helperDefs` | 919 | **848** | Helper retirements through the M6 cuts (committed pin 842); +2 from the `dollar-positional-arithmetic` fix (`__sh_arith_dollar`/`__sh_bash` defs) and +4 from the new witness example (`__sh_bash`, `__sh_arith_dollar`, `__sh_num`, `__sh_strict`). |
| `helperSites` (body) | 2,096 | **983** | Plan 2,096 was the old mixed counter (calls + definitions); pins record the re-based split. Current 983 body + 185 helper + 848 defs = 2,016 raw; committed pin was 981/184/842, then −1 body site from the dollar fix and +3 body sites / +1 helper site from the new witness example. |
| `idiomDebt` | 1,317 | **1,090** | Later hygiene/seam cuts down to committed pin 1,084; +6 body debt from the new witness example. |
| `todo` | 66 / 45 | **56 / 40** | Pins record 66→65 (M6c retired `064_07`'s `sort <<<` stub) and later cuts to 56/40; matches the committed pin. |

Other current counters: `lines` 25,785, `bytes` 845,525, `rcStores` 610,
`helperLines` 13,233, `bashText` 10 body / 11 helper / 22 preamble = 43,
`helper.bashSeams` 16, `unusedHelpers` 3.

`harness/py-idiom-census.sh --check` now exits **0**: the pins were
regenerated deliberately (2026-12-29) from a fresh census with
`harness/py-census-bless.sh --write`; `py-census-bless.sh --check` also exits
0 ("pins reproduce from this census (151 counters)"), and the full `--check`
prints "pins match (151 counters)". Log: `/tmp/m6_repin_check.log`.

The new M6 verification re-pin note records the 34 counters that moved from
the previous M6c block: the +1 witness program (`programs` 552→553, `lines`
+112, `bytes` +2,904, `helperDefs` 842→848, `helperSites` 981→983,
helper/preamble `bashReentry` +1 each, `bashSeams` 37→38, `idiomDebt`
1,084→1,090, etc.), on top of the now-committed `dollar-positional-arithmetic`
fix. The pre-re-pin exit-4 log was `/tmp/census_check_final3.log`.

## `dollar-positional-arithmetic` fix (pre-existing fail-py failure)

- Cause: empty `$1` in `$(( $1 + 0 ))` is valid bash arithmetic (`+ 0` → 0,
  rc=0), but the python mathfunc-arith positional path used `__sh_strict` and
  raised `ValueError("empty arith operand")` → rc=1.
- Fix in `sh2perl/src/python_backend.rs` (uncommitted): the mathfunc-arith
  positional path routes through `__sh_arith_dollar`; the `IrStmt::Assign`
  guard covers `__sh_arith_dollar(`; the `IrStmt::Output` arm is now guarded
  the same way (see first section).
- Verified: `harness/fail-py dollar-positional-arithmetic` PASS and the full
  fresh fail-py run below PASSES.

## Fail-py full corpus (fresh run, current binary)

`PY_GATE_OUT=/tmp/fail_py_final3 harness/fail-py` (fresh output dir, **resumed=0**):
**PASS=553 FAIL=0 SKIP=7 (of 560)**, exit 0. Log: `/tmp/fp_final3b.log`,
verdicts `/tmp/fail_py_final3/verdicts.log`.
- 7 SKIPs are all `bash -n` parse errors: `parse-double-semicolon`,
  `parse-error-doublesemicolon`, `parse-parameter-expansion-eof`,
  `parse-paren-after-do`, `parse-unexpected-braceclose`,
  `parse-unexpected-end-of-input`, `parse-unexpected-parenclose`.
- New `printf-positional-arithmetic` example: **PASS**.
- Difference from plan pin (546 pass / 3 fail / 7 skip over 556): corpus grew
  to 560 examples (+3 external, +1 witness) and the plan's three failing
  programs now PASS (isolated runs and full run above). No new failure.

## py-static --strict (fresh run)

`harness/py-static.sh --strict`: **rendered=560, emit-failed=0,
syntax-errors=0, findings=0, new=0, more=0, improved=0, gone=0**, shape checks
**150 / 0 failed / 0 skipped**, exit 0. Log: `/tmp/static_final3.log`.
- Plan baseline shape pins 20/0: the pin file has grown to 150 checks; all
  150 pass. 5 of them are the new `printf-positional-arithmetic` pins.

## Determinism (fresh run)

`harness/py-determinism.sh`: programs **553**, **A≠B (repeat run) 0**,
**A≠C (single-threaded) 0**, exit 0. Log: `/tmp/det_final3.log`.

## Formerly excluded heredoc test (fixed in follow-up)

At the M6 baseline checkpoint the result was **43 passed / 1 failed**; the only
failure was:

`python_backend::w7_tests::an_interpolating_heredoc_is_a_value_not_shell_text`
at `src/python_backend/w7_tests.rs:656`:
`assert!(py.contains("__sh_here([\"cat\"], "))` failed because the render is
`print("hello more world text\n", end="")`.

Concrete evidence that this predates M6a (commit `8c58b28f`, 2026-12-28):

1. The test was added in sh2perl commit `1a5aa9cc` (2026-12-06, "Resolve
   `command -v` without a shell, and carry heredocs as payload"), before M6a.
2. The exact pre-M6a tree — `1775443f` ("frontends: bump for Fil-C round-trip
   patterns and +/- tag math"), parent of M6a commit `8c58b28f` — was built in
   a temporary worktree (`/tmp/sh2perl_pre_m6`) with none of this workspace
   tree's changes, and
   `CARGO_TARGET_DIR=/home/john/src/sh2loop/sh2perl/target cargo test --lib
   python_backend::w7_tests::an_interpolating_heredoc_is_a_value_not_shell_text`
   gave **FAILED (0 passed; 1 failed)** with the identical panic and identical
   render `print("hello more world text\n", end="")` (log
   `/tmp/pre_m6_test.log`).
3. `render_and_compare` (bash vs python3 stdout and exit) passes; only the
   stale internal-shape assertion fails. `${VAR}`/`${VAR2}` expand to literal
   text before rendering and the shared `cat_heredoc` transform lifts the
   literal heredoc to a native `Output` print. Same root cause as the stale
   `parse-heredoc-eof-unexpected` shape pin corrected above.
4. At the checkpoint this test was on the plan's explicit out-of-scope list;
   it was not changed, skipped, or blessed there. In the follow-up it was
   updated honestly to pin the native `Output` print shape, while keeping the
   `render_and_compare` bash-vs-python3 stdout/exit check and the
   no-`__HEREDOC__` / no-`__sh_bash(` assertions. It was not skipped or
   deleted. Fresh `cargo test --lib python_backend::w7_tests` now gives
   **44 passed / 0 failed**.

## Post-commit follow-ups (2026-12-29)

- [x] Census pins regenerated deliberately with `py-census-bless.sh --write`
      from a fresh census; `py-idiom-census.sh --check` exits **0**
      (`pins match (151 counters)`), log `/tmp/m6_repin_check.log`.
- [x] The stale heredoc test updated as described above;
      `python_backend::w7_tests` **44 passed / 0 failed**.
- [x] `docs/PY-IDIOM-MISSION.md` updated with the verified M6 baseline.
- [x] Tried and **rejected**: a native pipeline cut for
      `echo … 2>/dev/null | head -1` passed fail-py 553/0/7 and w7 45/0, but
      `harness/py-cut-weigh.sh` returned **FAIL B** (1 seam retired, +31 lines,
      31.00 lines/seam against budget 5; helper lines +32). The experiment was
      reverted; the committed baseline numbers stand.

## Summary table

| Gate | Result | Notes |
|---|---|---|
| run_spec unit tests | PASS | 22 passed; 0 failed |
| fs_predicate unit tests | PASS | 3 passed; 0 failed |
| M6a herestring witnesses | PASS | `__sh_here(` present, 0 `__sh_bash_in(`, bash==python3 |
| M6b predicate witnesses | PASS | all six flags native, 0 `__sh_bash(` |
| M6c capture-side witnesses | PASS | stderr file / merge / `2>>` append / file-stdin native |
| Output-arm witness | PASS | `output_statement_positional_arithmetic_is_guarded`; bash==python3 |
| w7_tests | 44 pass / 0 fail | checkpoint was 43/1; the stale heredoc assertion was fixed honestly in follow-up, evidence above |
| py-static --strict | PASS | 0 findings, 0 syntax, shape pins 150/0/0 |
| full fail-py (fresh, resumed=0) | PASS | 553 pass / 0 fail / 7 skip (of 560) |
| determinism | PASS | 553 programs, A≠B 0, A≠C 0 |
| census `bashReentry` | 12 | matches pin; `bashReentryIn` 0; explanation above |
| census `--check` | PASS | exit 0, 151 counters match; 34 moved counters deliberately re-pinned in the M6 verification re-pin note |
| formerly excluded heredoc test | FIXED in follow-up | stale shape assertion updated to native print; bash==python3 check retained; not skipped |
| attempted seam cut | REJECTED | `py-cut-weigh.sh` FAIL B (+31 lines for 1 seam, budget 5); reverted |
| commit/push/PR/merge | COMMITTED locally only | M6 baseline commits plus follow-up local commits; no push, PR, or merge |
