# PY-IDIOM-MISSION — idiomatic python output via shared shIR

Status: **M0, M1/M1b, M2/M2b, M3/M3b, M4, and W5 of M5 landed; M6–M7
open** (2026-12-03) — `rcStores` 897 → 540 against a ≤150 target
(helper-side 201 → 108, and the rest is W7's register); `predecl` 777 → 664
(484 of them W7 scaffolding, 180 bindings); `concatStr` 200 → **22**, which
is exactly the PEP 498 residue in capture expressions. §3 W2/W5 count what
stands.

The renderer's job is to print; the *decision* (is this name an int, is this
status dead, is this a list) belongs in `sh2perl/src/{shir_passes,transforms}`
where every backend inherits it and where a unit test can reach it. The
bash-re-entry rounds proved the other way round is expensive: bugs in
hand-emitted python (`\c`, `\x`, the pipe deadlock) were invisible to the
corpus until a human probed them.

## 1. Baseline (measured, `sh2perl` 8a35c8a4, 2026-12-02)

`harness/py-idiom-census.sh --json` over 549 rendered programs:

| class | count | meaning |
|---|---:|---|
| `predecl` | 804 | prologue `name = ""` / `name = 0` (python needs no declaration) |
| `strNumInit` | 10 | `i = "0"` — a number homed as text |
| `rcStores` | 897 | `__sh_rc = …` writes (476 zero, 421 real status) |
| `scalar` | 126 | `__sh_scalar(x)` |
| `atoi` | 192 | `__sh_atoi(x)` |
| `concatStr` | 200 | `x + str(y)` where an f-string/`join` belongs |
| `bashReentry` | 116 | `__sh_bash(...)` |
| **`idiomDebt`** | **2345** | the sum above (helpers are a cost, not debt) |
| helperDefs / sites | 1067 / 2539 | ~1.9 defs and ~4.6 calls per program |
| `while` / `range` | 195 / 63 | counted loops still written as `while` |
| `sys.exit(` | 578 | mostly a program-final `sys.exit(0)` |
| TODO | 67 in 43 programs | capability gaps, not idiom |

The rendered `010_substring_loop` was the exemplar: `i = "0"`,
`while (__sh_atoi(i) < 10)`, a `ch = ""` / `len_ = 0` prologue, an unused
`__sh_arith_operand`, and an unconditional `sys.exit(0)`.

## 2. Metrics

- `harness/py-idiom-census.sh` (extended): `--json`, `idiomDebt`, and the
  class counters above. It is a trend line: a change is judged by the class
  it removes, never by the line count (a lower helper can add lines).
- **Scope split (census v3).** Every counter is reported as a total plus
  `body` (top-level program code, shell-derived functions included) and
  `helper` (inside a `def __sh_` preamble helper); `--json` keeps the flat
  keys as totals and adds `body`/`helper` objects. The targets are body
  targets: a helper template is a cost, not debt. At v3 the mixture hid
  that 201 of the 686 `rcStores` and 153 of the 188 `while`s are helper
  code, which is why those targets read as unwinnable.
- **`predecl` split by kind (census v4).** The one counter held two things
  with different owners, so `--json` now also reports `predeclScaffold` (a
  name in the emitted runtime/compiler namespace — `__sh*`, `__ps*`,
  `__SH*`: W7's to remove, and a helper is a cost) and `predeclBinding`
  (any other name: a program variable a reader can reach before its write,
  which is what W3 can remove). Both are derived from `predecl`, which
  stays their sum, so the flat totals and `idiomDebt` keep their meaning.
  At M4: **666 = 486 scaffold + 180 binding** — the W3 target is the 180.
  Post-W5 (`cat_heredoc` saved one of each): **664 = 484 scaffold + 180
  binding**, unchanged as a split.
- `harness/py-idiom-pins.txt` — the recorded baseline. Regenerate after a
  deliberate change and read the diff.
- `harness/py-determinism.sh` — the render must be a pure function of the
  source: A != B (repeat) and A != C (`RAYON_NUM_THREADS=1`) are red. **It
  paid for itself immediately**: 7 examples rendered `global` lines in hash
  order (fixed; now A!=B 0, A!=C 0).
- `harness/fail-py` — correctness. No new failures against the recorded base
  **546 pass / 3 fail / 7 skip of 556** (057_case, 063_04 and
  `063_hard_to_parse` are red at this base; they are not idiom work).
- `cargo test --lib` in `sh2perl` — 21/1 for `python_backend`
  (`factor_fl0_no_stub` is pre-existing).
- A hand-read of three goldens (010_substring_loop, 055_factorize,
  063_09) before calling a workstream done: the counters cannot see
  readability.

## 3. Workstreams

Each is a shared technique first, then a renderer consumer.

- **W1 numeric homing** (landed, M1) — the soundness rule now lives in
  **one shared verdict**, `shir_passes::numstr::int_homed_scalars(prog)`
  (unit-tested there), which the python renderer calls directly; the
  renderer only filters names the frontend already typed Int. The verdict is
  a conjunction: `seed(...).ints` (every write int-valued) **and**
  `numeric_observed::analyze(...).scalar(n)` (every read numeric). A homed
  name renders as a python `int`: `i = 0`, `i < 10`, `i = (i + 1)`, and
  `__sh_atoi(i)` disappears from arithmetic reads and subscripts.
  Measured (M1): `scalar` 126 → **0**, `atoi` 192 → 185, helperDefs
  1067 → 1010, idiomDebt 2345 → 2212; `010_substring_loop` emits
  `i = 0` / `while (i < 10)`.
  Two shared-vocabulary gaps closed on the way:
  1. `numeric_observed` classified a `param("slice", …)` call's *offsets*
     as Text, so a counter read only as `${s:$i:1}` was text-observed and
     every use became `__sh_atoi(i)`. bash evaluates slice offsets
     arithmetically; the `slice`/`substr`/`substring` arm now marks the
     subject Text and the offsets Numeric (shared, so c/rust inherit it).
  2. The `__sh_scalar` family: no emitted-site references survived once
     interpolation used bare values, but the three param helpers each
     called the helper. They inline bash's array rule instead
     (`(v[0] if v else "") if isinstance(v, (list, tuple)) else v`), so
     `scalar` reaches 0 and the 31 dead defs go.
  Int-shape rule, moved to the write boundary: `seed` proves a value is
  int-*valued*, not that the bytes are parseable (`$1`, a capture). The
  renderer therefore coerces a non-int-shaped write to a homed name once
  (`x = __sh_atoi(...)`), which is exactly bash's numeric boundary
  (garbage → 0) and keeps every read bare. Skipping that coercion is what
  regressed `063_09` / `063_hard_to_parse` in the first attempt.
  **M1b — function-argument copies.** Two gaps made `local first_number=$1`
  unhomed even when every read is arithmetic:
  1. The A1 keeps a declaration as an opaque payload,
     `builtin("local", [Array["first_number=$1"]])`, not a `Declare` node,
     so `numstr` saw a read of `$1` but never a WRITE of the name — no
     assignment, no seed. `numstr::record_decl_local` now reads the
     `name=$N` / `name=<int>` payload out of the call (an unmodelled value
     blocks the name, like any other unmodelled write).
  2. `numeric_observed::walk_stmts` dropped `Return`/`Exit`/`Die`/`Warn`
     values, so the reads inside a `case`-lifted `echo $(( … ))` were
     invisible (a missing TEXT read is as unsound as a missing numeric one).
     They are walked as text now — an `Arith` value marks its operands
     numeric, which is what makes the copy homed; `local n=$1` then emits
     one `__sh_atoi` at the binding and bare reads after
     (`first_number + second_number`). Two shared tests pin the class
     (arith inside a case-lifted return is numeric; an interpolation there
     is text).
  **The `atoi` floor, measured.** 45 of the 549 programs need at least one
  text→number coercion, and the counter counts the helper's two lines
  (`def __sh_atoi(s)` + its `return`) in each: 90 of the 182. The other 92
  sites are 30 programs with exactly one coercion and 15 with several. The
  single sites are genuinely un-homable — an environment read
  (`__sh_atoi(os.environ.get("MAXWAIT"))`), a `$1` copy that is also
  compared as text, or an array element — so ≤40 would need ≤20 programs
  with any coercion at all, i.e. removing the boundary from 25 programs
  whose numbers arrive as text. That is a coverage change (typed env/argv),
  not an idiom one, and the mission keeps the boundary rather than emit code
  that can raise `TypeError` or silently change shell arithmetic.
- **W2 status** (M2 landed) — the epilogue no longer emits `sys.exit(0)`
  when the exit status is the literal 0 (python's implicit exit IS 0).
  M2 added the shared exit-code fact: `status_reads::stmts_status_provably_zero`
  answers "does this statement list leave status 0 on every path?"
  (`echo`/`printf`/`:`/`true` and `exec("echo", …)` tails, a native
  assignment, a print, recursively through `if`/`case`/loops). The python
  renderer's `last_stmt_is_quiet` is now a one-line call to it; its local
  copy had missed the `exec` spelling and the compound tails, which kept
  the per-statement register alive in 316 programs that can never read it.
  Measured (M2): `rcStores` 897 → **813**, `rcZero` 476 → 392, `sysExit`
  146 → 124, `predecl` 805 → 780 (a `__sh_rc = 0` line was also counted
  there), `idiomDebt` 2209 → 2100, lines 28,791 → 28,678.
  **What still stands, by class** (census `rcStores` 813):
  1. **175 stores in the 316 programs with no observer** — helper-internal
     only. The question is not `$?` but whether a helper READS the register
     back for its return value: `sh2_redirect` returns
     `__sh_rc == 0`, `__sh_ok`, `__sh_rm`, `__sh_touch`,
     `__sh_arith_operand` likewise, while `__sh_cap` only writes it. Trying
     to drop the writers when no `$?` exists regressed 6 examples
     (`000__03_file_manipulation_commands` and its siblings lost
     `or print("No test files found")`): `sh2_redirect(__sh_cap(…), …) or
     print(…)` tests the register the capture just wrote. Dropping the
     stores in *pure-writer* helpers only (`__sh_cap`) is what a follow-up
     needs, and it needs the read-set to be computed over the emitted
     preamble, not per block.
  2. **293 stores in the 90 TAIL-mode programs** — no `$?` reader, but the
     last statement is fallible (`grep -q …`, a pipeline), so its status IS
     the process exit code and is carried by the register.
  3. **345 stores in the 143 programs that read `$?`** — kept by
     `status_liveness`: exactly the stores a later read can observe before
     the next store. Collapsing these needs a different representation
     (recompute the status at the read point instead of storing after every
     command), which is W7's RunSpec direction, not a liveness tweak.
  **M2b — the dead-register strip.** When the emitted text never READS the
  register anywhere (`lazy_rc` plus no helper returning `__sh_rc == 0`, no
  `sys.exit(__sh_rc)`, no eval seam), every store in it is dead by
  construction and is dropped at emission (a store that is the only
  statement of a python block becomes `pass` rather than an
  IndentationError; a program with `__sh_eval` keeps its register because
  dynamic text can read `$?`). The decision itself is shared and tested —
  `shir_passes::status_register` holds the store/read spellings
  (`is_store_line`, `line_reads`), the eval seam (`has_eval_seam`), the
  consumer-verdict gate (`stores_are_dead`) and the strip (`strip_dead_stores`,
  `pass` for a store that would empty its block), with 11 unit tests; the
  renderer is one call. Its output is byte-identical to the earlier inline
  scan (549/549 renders), so the census did not move. That removes the helper-internal class for
  programs with no reader: 38 stores remain, all in eval-seam programs.
  Measured: `rcStores` 813 → **686** (`rcZero` 402 → 360), `idiomDebt`
  2100 → 1968, bytes 961,545 → 959,078. Splits for the 686: **345** in the
  143 programs that read `$?` (liveness-kept), **303** in the 90 TAIL-mode
  programs whose exit code is the register (each `sys.exit(__sh_rc)` is a
  real read), **38** helper leftovers behind an eval seam.
  - **W4 range loops** (same milestone) — `transforms::counted_while_forinit`
    and `counted_arith_forinit` now run for python, and the new shared
    `shir_passes::loop_range` supplies the two facts a native `for` needs:
    `range_of` (ascending `+1` induction, `c < stop` / `c <= stop`) and
    `sole_loop_counters` (the counter appears only inside its own loop, so
    the while/`for` difference in its final value is unobservable).
    `010_substring_loop` now emits `for i in range(0, 10):`. The
    counter-escape test is a whole-identifier count over the IR's debug form
    (any spelling counts, `i` is not found in `ix`; the only possible error
    is an extra hit, which declines the conversion), and the range arm
    reproduces the generic `ForInit` bookkeeping exactly. Measured:
    `while` 195 → 188, `range` 63 → 70, `atoi` 182 → 180. Range cannot
    overtake while in this corpus: the counted-while recovery finds only
    **10** `ForInit` nodes in all 549 programs (7 convert; the other 3 have a
    counter read after the loop), and the remaining 188 `while`s are not
    counted loops at all (`while read line`, `while true`, condition-driven
    loops). Overtaking would need W6/`while read` idioms, not more range
    recovery.
  **M3 — the preamble read-set.** The stores M2b could not reach are owned
  by helper *templates*, and one template serves every call site, so the
  decision has to be a read-set over the emitted preamble rather than per
  store. Two shared facts now settle it: `status_register::capture_keeps_register`
  takes the per-site verdict (the `status_store_liveness` the renderer
  already applies per statement) and keeps `global __sh_rc` plus the three
  `__sh_cap` stores iff at least one capture's status is observable, and
  `status_register::preamble_reads_register` adds the half the site verdict
  cannot see: a preamble helper that READS the register consumes the status
  of the command handed to it (`sh2_redirect`/`sh2_block` return
  `__sh_rc == 0` for the command they wrap). Without that second half the
  first attempt regressed exactly the six examples M2 had already named
  (`000__03`, `000__04e`, `042`, `083`, `double-bracket-and-chain`,
  `parse-ef-test-operator`): `sh2_redirect(__sh_cap(…), …) or print(…)`
  branches on the value the capture just wrote. The read-set is recorded by
  one hook in `emit` — every capture reaches the output as text, so no
  call-site spelling can be forgotten — and the template is chosen where it
  is emitted. `__sh_exit`'s store is dead for a different reason (after it
  the helper only raises, and the `__ShSubExit` handler assigns the same code
  from the exception, or it exits the process) and
  `status_register::strip_unread_stores` owns that verdict. The `__sh_rm` /
  `__sh_ok` / `__sh_touch` helpers already RETURN their status and never
  touched the register; the store at their call site is body liveness.
  Measured: `rcStores` 686 → **593**, helper-side 201 → **108** (31 programs
  register-free: 93 stores + 31 `global` lines, plus 25 dead `__sh_exit`
  store lines), `idiomDebt` 1968 → 1875, lines 28,682 → 28,383, bytes
  959,078 → 953,659; body-side unchanged at **485**. What stands is **108**
  capture stores in the 36 programs where a live site or a
  `sh2_redirect`/`sh2_block` read needs the register, plus `__sh_cap_fd` 1
  and `__sh_which` 1 — W7's RunSpec (status as a value, not a register) is
  the only way past those.
  **M3b — the program-side sites.** When the producer and its one reader are
  adjacent, the store is not merely dead, it can be *fused*: the reader
  evaluates the producer's own status expression. The new shared pass
  `shir_passes::status_site` answers exactly that binding — for each
  statement that stores a status, which later statement (or the process
  exit) reads it, and whether that read is `direct`: exactly one `$?` read,
  in the statement immediately after the producer, not through an f-string
  replacement field. `IrStmt::Exit` and compound readers are declined by
  construction; a branch or a loop between producer and reader keeps the
  register, because the value would be re-evaluated (or not evaluated at
  all) at the read. The pass deliberately does *not* decide whether the
  producer's emitted status is reusable as an expression — that is a fact
  about the renderer's own emission. So the renderer defers the store only
  when that statement emitted one lone `__sh_rc = <expr>` line at its own
  depth, substitutes `({expr})` at a numeric read and `str({expr})` at a
  text read, and **flushes** (re-emits the store) whenever the value was not
  consumed, so a deferral can never lose a side effect. Two exclusions are
  intentional: a success reset is never deferred (`0` needs no store at all,
  the fold already removes the line), and an f-string read is declined in
  the shared pass (`print(f"exit: {str(__sh_run([...]))}")` is unreadable,
  and before Python 3.12 unquotable). Measured (M3b): `rcStores` 593 → **542**
  (body **485 → 434**), `rcZero` 329 → 321, `rcOther` 272 → 229,
  `idiomDebt` 1875 → 1824, lines 28,383 → 28,332, bytes 953,659 → 952,743;
  `sysExit` 128, `predecl` 777, `whileLoops` 188, `rangeLoops` 70,
  `scalar` 0 unchanged (a fuse removes a store, never the exit line). 49 of
  the 101 `sys.exit(__sh_rc)` tails now carry their producer's expression
  (`sys.exit(__sh_rm([d], True, True))`), and 42 `__sh_rc = __sh_rm(...)`
  statement stores disappeared, across 50 of the 549 programs. What remains
  is the liveness-kept class: a producer whose status is read after a
  branch, a loop or a compound reader, or never read at all.
- **W3 prologue** — `first_touch_writes` already skips a var written before
  any read; the 804 that remain are read-before-write or inside a
  compound. **M4:** the binding decision now comes from the shared
  `shir_passes::decl_defaults` verdict (the `used_before_decl` dataflow plus
  its two missing edges: deferred bodies analyzed on their own, and reads
  encoded as TEXT in call arguments). `predecl` 777 → **666**, which the
  census splits into **486 scaffolding** (`__sh_names`, `__sh_store`,
  `__sh_mem*` … — runtime/compiler names that W7 removes, not program
  prologue) and **180 bindings**, every one a read that can precede its
  write on some path. That is the honest W3 target: `predecl 0` needs W7's
  486 as well, so W3 work alone stops at 180. `None` was tried and
  rejected — reads render bare, so `echo $x; x=5` printed `None` where
  bash prints an empty line.
- **W4 loop form** — `transforms::loop_int_lift` + `counted_arith_forinit`
  exist; wire the counted-while recovery and let the int homing of W1 make
  `for i in range(…)` provable. Target range > while.
- **W5 text** (landed, M5) — the renderer now prints an interpolation (and a
  native `printf`) as an **f-string** whenever every replacement field is
  legal before PEP 701: no backslash, newline or brace in the field, and a
  delimiter chosen from what the fields contain (`'` once a field carries a
  `"`, with literal text escaped for it, braces doubled, and a whole
  `str(...)` field wrapper unwrapped because the f-string stringifies
  already). A constant part is inlined as text. That one rule retires the
  concat: `print(("x=" + str(y)))` → `print(f"x={y}")`, and 058's
  `print(("  First word: " + str(lambda …)))` →
  `print(f'  First word: {(lambda …)(…)}')`. `concatStr` 200 → **22**,
  `fstrings` 706 → 714. The residue is precisely what PEP 498 forbids before
  3.12 — 18 fields carry a backslash (`.rstrip("\n")` inside a nested
  capture) and 3 carry both quote kinds — i.e. the capture/RunSpec
  expressions W7 rewrites; there is no remaining concat the renderer could
  legally f-string.
  The shared text folds were MEASURED, not assumed: `cat_heredoc` is now
  consumed (a literal-body heredoc becomes a native `Output`/`print`;
  079_heredoc_interpolation also loses its background preamble, register and
  `sys.exit`); `echo_fold` and `affix_strip_fold` change **zero** of the 549
  renders (python's echo arm already prints literal words, and its `param`
  arm already emits `removeprefix`/`removesuffix`), so subscribing to them
  would have been two dead traversals and they are deliberately not run.
  `numstr` is already W1's consumer (`int_homed_scalars`).
- **W6 containers** — `list_profile`, `transforms::append_to_store`,
  `split_fold`, `cat_read`: `a = []` + `append`/`extend`, comprehensions.
  Target helper sites ≤1600.
- **W7 process + predicate nodes** — one shared `RunSpec` (argv, fd0/1/2,
  capture) to replace the per-shape helpers and the 116 `__sh_bash` seams
  with a `subprocess.run([...])` idiom; one shared `FsPredicate` for
  `-f/-d/-r/-w/-x/-nt` (today `type_query` + a TODO). Both are new IR
  nodes with per-backend manifests (c/rust/estree accept or reject).
- **W8 naming/format** — shared rename verdicts (`MEANINGFUL_NAMES.md`) for
  `len_`-style collision names; PEP8 emission.

## 4. Cross-backend protocol

Shared code first, unit-tested in the shared crate; consumers call the
analysis directly (`c_backend` is the model: `numeric_observed::analyze`,
`numstr::seed`, `list_profile::verdicts`). Do **not** claim the trait
`Pipeline` — `shir_passes::mod` documents it as Stage-0 stubs, and no
backend runs it. A new IR node ships as a transform with manifest offers;
the guardrail is that every other backend's output stays byte-identical or
explicitly rejects the node.

## 5. What landed in M0/W1 (files)

- `harness/py-idiom-census.sh` — class counters, `idiomDebt`, `--json`.
- `harness/py-idiom-pins.txt` — the recorded baseline above.
- `harness/py-determinism.sh` — A/B/C render comparison (new).
- `sh2perl/src/python_backend.rs` — `Render::homed` (fed by the shared
  verdict), the `local i=0` int declaration, bare homed reads in
  `expr_as_num` / `interp_part`, the write-side `__sh_atoi` boundary
  (`int_shaped_expr`), the inlined array rule in the param helpers, the
  sorted `global` line (the determinism fix), and the dropped literal-0
  program exit.
- `sh2perl/src/shir_passes/numstr.rs` — `int_homed_scalars(prog)`: the
  shared homing verdict and its unit tests (homes an arith counter read as
  a slice offset; refuses a text read; refuses an unproven `$1` copy).
- `sh2perl/src/shir_passes/numeric_observed.rs` — the `slice`/`substr`
  offset leg (offsets are arithmetic, the subject is text).
**M5 (W5 text) — `sh2perl/src/python_backend.rs` only:** `FPart { Lit, Expr,
Raw }`, `fstring_or_concat`, `fstring`, `strip_str`, `fstr_lit`; `interp`
inlines `IrExpr::Str` parts as literal text; `printf_pieces` returns
`Vec<FPart>` and both printf call sites go through the builder; the shared
`transforms::cat_heredoc::transform` runs at the top of `shir_to_python` for
the program and each `sub`; the dead `fstring_safe`/`arith_safe` helpers are
gone; three unit tests at EOF (delimiter choice + concat fallback, `str(...)`
unwrapping + brace doubling, `strip_str`'s whole-wrapper rule).

## 6. Milestones

| | scope | state |
|---|---|---|
| M0 | census v2, pins, determinism, goldens | **done** (determinism found + fixed 7) |
| M1 | W1 → scalar 0, atoi ≤40 | **scalar 0 done**; atoi 192 → 182, floor 90 while 45 programs need a coercion (see §3 W1) |
| M2 | W2 + W4 → rcStores ≤150, range loops | **partial**: rcStores 897 → 686, sysExit 146 → 128, range 63 → 70 (counted recovery finds only 10 loops); 686 = 345 readers + 303 tails + 38 eval helpers (§3 W2) |
| M3 | W2 tail: preamble read-set | **done**: rcStores 686 → 593 (helper 201 → 108); 108 live capture stores need W7 |
| M3b | W2 sites: `status_site` producer→reader binding | **done**: rcStores 593 → 542 (body 485 → 434), 49 of 101 `sys.exit(__sh_rc)` tails fused; the rest are non-adjacent or unobservable |
| M4 | W3 + W8 → predecl 0 | **partial**: predecl 777 → 666 (111 dropped); the census split (v4) is 486 runtime/compiler scaffolding (W7) + 180 genuine read-before-write bindings, so W3's reachable target is 180; W8 open |
| M5 | W5 + W6 → concatStr 0, sites ≤1600 | **partial**: W5 landed (concatStr 200 → 22, the PEP 498 residue; `cat_heredoc` consumed); W6 open |
| M6 | W7 → reentry ≤90, test TODOs rendered | open |
| M7 | preamble template (`include_str!`), per-helper python unit tests; final table | open |

**M3 log (2026-12-03).** Preamble status register. New shared code in
`shir_passes::status_register`: `capture_keeps_register` (a capture template
keeps the register iff some site's status is observable),
`preamble_reads_register` (a helper that reads it consumes the status of the
command passed in) and `strip_unread_stores`/`no_reader_follows` (a store
whose every continuation terminates has no reader), with 6 new unit tests
(17 total). Census before → after: `rcStores` 686 → **593**, `rcZero` 360 →
329, `rcOther` 334 → 272, helper-side `rcStores` 201 → **108**, helper
lines 15,436 → 15,142, `idiomDebt` 1968 → 1875, lines 28,682 → 28,383,
bytes 959,078 → 953,659; `predecl` 777, `whileLoops` 188, `rangeLoops` 70,
`scalar` 0 unchanged. 31 programs lost the capture register entirely. Gates:
`fail-py` 546/3/7 (the same three reds), determinism A≠B 0 / A≠C 0,
`status_register` 17 pass, `status_reads` 41 pass, `python_backend` 21 pass /
1 pre-existing red (`factor_fl0_no_stub`); all 549 `--target c` renders
byte-identical to a snapshot taken before the change (py-only renderer plus
an additive shared verdict — no IR mutation). One unsound variant was
measured and fixed before landing: choosing the register-free template from
site liveness alone broke the six redirect examples, which is why
`preamble_reads_register` exists and is tested.

**M3b log (2026-12-03).** Program-side status sites. New shared module
`shir_passes::status_site`: `bindings(&IrProgram)` returns, per statement, the
producer whose status its `$?` read observes plus an `exit` site, and says
whether the read is `direct` (one read, next statement, no f-string payload);
`simple_read_count`/`expr_read_count` walk the expression forms and stop at
compound readers. 10 unit tests. The renderer consumes the verdict:
`bound_reader`/`defer_producers` are set up once per program, the store
helpers (`rc_effect`, `rc_bool`, `rc_set`) call `try_defer`, the read sites
(`test_value`/`getVar("?")`) call `take_bound_status`, and every non-producer
statement flushes a pending store it did not consume. Two bugs were found and
fixed before landing, both by measuring rather than by review: deferring the
success *reset* turned an already-absent line into an explicit `__sh_rc = 0`
(+18 sysExit, +18 predecl) and was removed; and a tail fused into
`sys.exit(__sh_rm(...))` dropped the `__sh_rm` definition, because the tail
line is emitted after the preamble's helper-usage scan — the tail expression
is now bound before that scan. Gates: `fail-py` 546/3/7 (the same three reds),
determinism A!=B 0 / A!=C 0, `status_site` 10, `status_reads` 41,
`status_register` 17, `python_backend` 21 / 1 pre-existing red
(`factor_fl0_no_stub`); all 549 `--target c` renders byte-identical (the
change is python-only plus an additive shared pass).

**M4 log (2026-12-03).** W3 prologue. New shared module
`shir_passes::decl_defaults`: `names(&IrProgram)` is the set a renderer must
bind a default for. It starts from the `used_before_decl` must-defined
verdict and adds the two read channels that dataflow cannot see: (1) deferred
bodies (function/arrow/lambda) are analyzed as programs of their own, because
the lint's documented globals-union (`x=5; f(){ echo $x; }` stays silent) is
a warning policy, not a binding proof — `f; x=1` calls `f` first; (2) reads
encoded as TEXT (`arith("$j+1")`, `param(OP, "v", …)`, the
read-modify-write name operand `setArrayAppend("z", …)`) are harvested from
every call's string arguments. 13 unit tests. The renderer keeps its existing
filters (unconditional first-touch write, non-plain names, store-resident
names, bash-defined env names) and skips any name outside the set.

Census before → after: `predecl` 777 → **666** (all body: helper scope 0
both sides), `idiomDebt` 1824 → **1712**, lines 28,332 → 28,216, bytes
952,743 → 951,466; `whileLoops` 188 → 187, `rangeLoops` 70 → 71,
`rcStores` 542 → 541, `rcZero` 321 → 320, `sysExit` 128 → 127, `scalar` 0
unchanged (those five come from the M4 loop/status work already in this
tree, not from W3). Of the 666, **486 are runtime-block globals**
(`__sh_names` 137, `__sh_rc` 119, `__sh_store`/`__sh_mem*`/`__sh_arrays` 188,
`__sh_bg` 17, `__ps_tmp*` …) — a helper is a cost, not debt, and W7 removes
  them; the remaining **180 are variable bindings**, each a read that can
  precede its write on some path (e.g. 058_advanced_bash_idioms' 12). The
  census now reports that split itself (`predeclScaffold` 486 +
  `predeclBinding` 180 = `predecl` 666), so the figure is reproducible
  rather than a hand tally.

An `= None` default was implemented and rejected on evidence: reads render as
bare identifiers, and its first red was `echo $x; x=5` printing `None` where
bash prints an empty line; `None` is also truthy where bash's `""` is false.
The bound value therefore stays the shell's empty integer/string, and a name
gets a line only when something can observe it — the part of the plan that
was sound. Gates: `fail-py` 546/3/7 (the same three reds), determinism
A≠B 0 / A≠C 0, `decl_defaults` 13 pass; `python_backend` 21 pass / 1
pre-existing red (`factor_fl0_no_stub`). Two bindings were lost in the first
cut and restored by the text-read scan, both caught by the gate:
`arithmetic-bracket-old-syntax` (`arith("$j+1")`) and `051_primes`
(`setArrayAppend("z", …)`). Python-only renderer plus an additive shared
pass, so no c/pl/estree output changes.

**M5 log (2026-12-03).** W5 text. `interp` used to accept an f-string only
when every field was a bare name or an arith node, so any call, any
quote-bearing field and any `str(...)`-rendered read fell back to
`("a" + str(b))` — 200 sites, every one a word bash would interpolate.
`fstring_or_concat` now renders each part once (`FPart::Lit/Expr/Raw`) and
builds `f"…"` when `fstring` accepts it: no backslash/newline/brace in a
field, a delimiter (`"` or `'`) that no field carries, literal text escaped
for that delimiter with braces doubled, and a whole `str(...)` wrapper
stripped. The same builder drives `printf`'s native pieces (a literal `%s`
arg is printed in place), so the `sys.stdout.write("…" + str(…))` class went
with it.

Census before → after: `concatStr` 200 → **22**, `fstrings` 706 → 714, lines
28,216 → 28,203, bytes 951,466 → 948,681, `idiomDebt` 1712 → **1531**. The 22
are the PEP 498 residue, counted by kind: 18 fields carry a backslash
(`.rstrip("\n")` inside a nested capture), 3 carry both quote kinds, 1 is a
`chr(34)` re-entry piece — the capture expressions W7's RunSpec replaces.

`cat_heredoc` is consumed in `shir_to_python` (before the `var_types`
analysis, so the status pass sees the `Output`): 079_heredoc_interpolation
drops its background-print preamble, `__sh_rc` and `sys.exit` for one
`print` — `predecl` 666 → 664, `rcStores` 541 → 540, `sysExit` 127 → 126,
`helperDefs` 1010 → 1009. `echo_fold` and `affix_strip_fold` were each wired
and measured: **zero** of the 549 renders change, so both calls were removed
rather than shipped dead. Gates: `fail-py` 546 pass / 3 fail / 7 skip (the
same three reds), determinism A≠B 0 / A≠C 0, `python_backend` 24 pass / 1
pre-existing red (`factor_fl0_no_stub`), including three new tests (delimiter
choice and the concat fallback; `str(...)` unwrapping plus brace doubling;
`strip_str`'s whole-wrapper rule). Measurements were taken against a
snapshot binary via `OTRANSPILERL_BIN`: a concurrent rebuild by another
workstream moved the byte count between two runs of the same tree.

**M2b log (2026-12-02).** Dead-register strip + W4 range loops. Census
before → after: `rcStores` 813 → **686**, `rcZero` 402 → 360, `whileLoops`
195 → 188, `rangeLoops` 63 → 70, `atoi` 182 → 180, `idiomDebt` 2100 → 1968,
bytes 961,545 → 959,078; `scalar` stays 0. Classes left, counted: 345
`$?`-reader stores (liveness-kept), 303 TAIL exit-code carriers, 38 helper
leftovers in eval-seam programs. Gates: `fail-py` 546/3/7 (same three
reds); determinism A≠B 0 / A≠C 0; `loop_range` 5 tests, `status_reads` 41,
`python_backend` 21 / 1 pre-existing red; all 549 `--target c` renders
byte-identical to the pre-milestone render (the new shared module is
additive and only python calls it). Two unsound variants were measured and
fixed before landing: removing the last statement of an `except` block (20
failures → `pass`), and stripping behind `__sh_eval` (2 failures → keep).

**M2 log (2026-12-02).** W2 status. New shared analysis:
`status_reads::stmts_status_provably_zero` (+4 unit tests: case/echo tails,
fallible tail, `exit`, assignment/print/if) and the renderer's
`last_stmt_is_quiet` reduced to a call. Census before → after: `rcStores`
897 → 813, `rcZero` 476 → 392, `rcOther` 429 (unchanged), `sysExit` 146 →
124, `predecl` 805 → 780, `idiomDebt` 2209 → 2100, lines 28,791 → 28,678,
bytes 963,104 → 961,545; `scalar` stays 0 and `atoi` 182. Gates:
`fail-py` 546/3/7 (the same three reds), determinism A≠B 0 / A≠C 0,
`cargo test --lib status_reads` 41 pass, `python_backend` 21 pass / 1
pre-existing red (`factor_fl0_no_stub`). Cross-backend: the new function is
additive (one caller, python) and all 549 `--target c` renders compared
against a build with this milestone's two files stashed are byte-identical.
Two attempted shortcuts were reverted after measurement, and the reason is
recorded in §3 W2: gating `__sh_cap`'s stores on "no `$?` reader" broke 6
examples because helpers read the register back for their return value.

**M1b log (2026-12-02).** Function-argument copies. New shared behaviour:
`numstr::record_decl_local` (an opaque `local name=$1` payload is an
assignment) and the `Return`/`Exit`/`Die`/`Warn` walk in
`numeric_observed` (their values are the caller's text, and an `Arith`
value inside one marks the operands numeric). `shir_to_python`'s
`render_local_call` coerces a homed local once. Census: `atoi` 185 → 182,
`helperSites` 2416 → 2413, `idiomDebt` 2212 → 2209, lines 28,791
(unchanged), bytes 963,182 → 963,104. Gates: `fail-py` 546/3/7 (same three
reds), determinism A≠B 0 / A≠C 0, `numstr` 14 tests and `numeric_observed`
12 tests green (2 new shared tests for the case-lifted return, 1 for the
local copy). `c_backend` consumes `numeric_observed`, so it inherits the `Return` walk;
verified byte-identical: all 549 `--target c` renders compared against a
build with this file stashed are equal (0 differing files).

**M1 log (2026-12-02).** Start: `scalar 126, atoi 192, strNumInit 10,
idiomDebt 2345` (`pins` baseline; 549 programs, 29,079 lines). End
(committed tree, `py-idiom-census.sh --json`): `scalar 0, atoi 185,
strNumInit 9, idiomDebt 2212`, 549 programs, 28,791 lines, 963,182 bytes,
helperDefs 1067 → 1010, helperSites 2539 → 2416. Gates on the same tree:
`fail-py` 546 pass / 3 fail / 7 skip with the same three reds (057_case,
063_04_complex_parameter_expansion, 063_hard_to_parse);
`py-determinism.sh` A!=B 0, A!=C 0; `cargo test --lib` green for the new
`shir_passes::numstr` tests (3) and the python renderer's 21. Cross-backend:
`int_homed_scalars` returns names, not an IR edit, so c/rust/estree inherit
it by calling it and no backend's output changed; the
`numeric_observed` slice leg is shared behavior that `c_backend` already
consumes. Pre-existing failure: `c_backend::tests::
int_homed_element_read_stringifies_zero` fails at HEAD too (verified by
stashing this milestone's three files).

## 7. Rules that came out of the work

- A homing claim needs BOTH an every-read-numeric fact and an
  every-write-int-valued fact. `numstr` alone admits `$1` copies
  (`063_09`), `numeric_observed` alone admits text reads. When the write is
  text (a copy or a capture), the *consumer* owes the coercion at that
  write — one boundary, not one per read.
- A new default must be visible: `local i=0` and `i=0` must agree, or the
  bare arithmetic read is a `TypeError` (the first attempt's bug).
- Determinism is a gate, not a style point: a `HashSet` iteration in the
  renderer moved `global` lines between identical runs, which would have
  made every census delta meaningless.
- Never bless a red example to move a counter.
