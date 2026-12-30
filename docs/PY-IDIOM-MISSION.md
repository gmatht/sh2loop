# PY-IDIOM-MISSION — idiomatic python output via shared shIR

Status: **M0, M1/M1b, M2/M2b, M3/M3b, M4, M5 (W5 text), M5b (preamble
gate), M5c (literal-glob lowering), M5d (emission spelling), M5e (static
gate), M5f (declared globals), M5g (latent-name arms), M5h (W6
containers), M5i (W0 census view), M5j (W5 3.12 floor), M5k (golden
shape pins), M6a (W7 herestrings), M6b (W7 file predicates), M6c-M6i
(W7 residue), M6j (census correction: the seam counters count call
sites) and the M6 verification baseline (2026-12-29; §6 M6 verification
log) landed; M7 open** (2026-12-07) —
`rcStores` 897 → 555 against a ≤150 target (helper-side 201 → 113, and the
rest is W7's register; the 509 of M5e was the store counter missing the
helper spelling, not 46 fewer stores — §2 census v6); `predecl` 777 →
**457** = 276 W7 scaffolding + 181
bindings (W3's whole reachable target; the last binding is a counter
artifact — the same `LIST = []` init the pattern now matches, §6 M5h);
`concatStr` 200 → **0** (M5j spent the 3.12 floor on the last 22, and the
brace/quote rule it dropped turned 197 more `+` chains into f-strings:
`f"` lines 715 → 912); body pattern call sites 62 → 25
and the 6-definition glob matcher is no longer emitted by 15 programs
(helper lines 15,202 → 13,405); `dupImports` 35 → **0** and `chrPrintable`
510 → **0** (M5d). M5e adds the one gate a behavioural corpus cannot be:
`harness/py-static.sh` reads every rendered program for undefined names and
unused imports, and its first run found four classes of latent defect that
the 546-passing corpus could not see (§6 M5e log). The one class it
baselined is fixed at the source in M5g: the baseline is **empty** and
`--strict` is green over all 556 renders. M5h then spends W6's shared
verdicts on the list idioms: `helperSites` 2,101 → 2,096 (the 4 native grows
retire 3 `__sh_arr_add` definitions), `whileLoops` 112 → 104 (body 34 → 26 —
eight `while read` scaffolds become `for`), lines 26,122 → 26,059, bytes
884,016 → 881,760. W6's ≤1,600 helper-site target is **not** reached and is
not a container count: the remaining sites are W7's process seams
(M6j re-based `helperSites` to call sites: 1,163 = 979 + 184 + 842,
so the corrected metric is met).
W2/W3/W5/W6 count what stands. The output
floor is **Python 3.12** (§2, PEP 701), which legalises 21 of those 22
`concatStr` lines; the gate change it permits is W5's next measured step.
M5i is instrumentation only: the census gains a per-program owner view
(`--top N` / `--by-program`) and a `preambleCost` line, and that pass found
545 renders end without a trailing newline, which had made every `lines`
figure read 545 low (census v7, §2). M5k turns the goldens' hand-read into a
gate: 20 must-contain / must-not-contain pins over the three exemplars, run
by `py-static.sh`, so a later change cannot undo their shape while every
counter stays flat (§2, §6). M6a then removes the herestring seam — a literal
argv with `<<<` is one `__sh_here` run, not a deparsed line handed to `bash
-c` — and M6b spells the six file predicates python had no arm for
(`-nt/-ot/-ef/-O/-G/-N`). Measured: `bashReentry` 116 → **109**, `__sh_bash_in`
call sites 16 → **11**, combined re-entry surface 85 → **74** call sites.
At the M6a/M6b checkpoint the stated ≤90 target was **not** reached, and the
reason is the counter: `bashReentry` matches `__sh_bash(` only, so the whole
`__sh_bash_in` class it was meant to measure was never in the number (§6 M6
log). M6c–M6i then cut the corrected statement-level `bashReentry` to **12**
and retired `__sh_bash_in` (call sites **0**), so the ≤90 target is met on
the corrected counter; the current verified baseline is in the §6 M6
verification log.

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
  binding**, unchanged as a split. Post-M5b: **455 = 275 scaffold + 180
  binding** — the preamble gate removes runtime globals only, so the W3
  target is still the 180 and W7's own slice shrank 484 → 275.
  Post-M5h: **457 = 276 scaffold + 181 binding** — the binding half moved by
  one as an artifact, not a new line: `LIST = LIST = list([])` never matched
  the predecl pattern and the same init as `LIST = []` does, so `predecl`
  (and `idiomDebt` 1,338 → 1,339) moved with it (§6 M5h).
- **Emission-spelling counters (census v5).** `chrCalls` counts occurrences,
  not lines: one `pre += … chr(36) … chr(39)` line carries six. `chrPrintable`
  is the residual printable `chr(N)` calls (target 0) and `dupImports` the
  programs where one module-level import line repeats. Both are decided in
  shared code — `shir_passes::char_lit` owns the spelling table,
  `Render::emit_import` the import set — so a second emitter inherits the
  record instead of re-deriving it.
- **Per-program ownership (census v7).** The flat totals answer "how much
  debt", not "whose". `--top N` / `--by-program` print one row per render —
  `own` (body `rcStores` + `predeclBinding`), its two columns, and the helper
  cost beside them (`hDefs`, `hLines`, `bLines`) — sorted by `own`, with a
  summed row that reconciles with `body.rcStores` and
  `body.predeclBinding` because it uses the tallies' own patterns.
  `preambleCost` (human line + `--json` object) prices the helper scope as a
  unit: defs, lines, share of the emission and lines/def, because a helper
  removal that moves no debt class is still a cost reduction (M5c retired
  1,826 helper lines with `idiomDebt` flat). The same pass found a counting
  bug: 545 of the 549 renders end without a trailing newline, so `cat |
  wc -l` joined each to the next file's first line and every `lines` figure
  — and `helper.lines`, derived from it — read 545 low. Lines are now
  records (`awk END{NR}`): `lines` 26,059 → 26,604, helper 13,383 → 13,928,
  `body.lines` 12,676 unchanged; bytes were always exact and every recorded
  delta keeps its meaning (§6 M5i).
- `harness/py-idiom-pins.txt` — the recorded baseline. Regenerate after a
deliberate change and read the diff.
- `harness/py-determinism.sh` — the render must be a pure function of the
  source: A != B (repeat) and A != C (`RAYON_NUM_THREADS=1`) are red. **It
  paid for itself immediately**: 7 examples rendered `global` lines in hash
  order (fixed; now A!=B 0, A!=C 0).
- **Re-entry counter coverage (M6 finding).** `bashReentry` is
  `grep -cE '__sh_bash\('`, so it counts **lines** (definitions included) of
  one spelling only: the herestring seam the mission set out to remove is
  emitted as `__sh_bash_in(`, which that pattern does not match. Measured on
  the same renders: `__sh_bash(` lines 116 → 109 (call sites 69 → 63, defs
  47 → 46) while `__sh_bash_in(` lines went 27 → 19 (call sites 16 → 11, defs
  11 → 8); both spellings together are 143 → 128 lines and 85 → 74 call
  sites. The counter is left as-is for trend continuity and the second
  spelling is reported beside it; folding both into one number is the next
  instrumentation decision, not a silent re-definition of a target.
- `harness/fail-py` — correctness. No new failures against the recorded base
  **546 pass / 3 fail / 7 skip of 556** (057_case, 063_04 and
  `063_hard_to_parse` are red at this base; they are not idiom work).
- `harness/py-static.sh` — the static gate. `fail-py` only sees the paths a
  fixture executes; this renders all 556 and asks a scope checker about every
  line: **undefined names** and **unused imports**. `python3 -m pyflakes`
  when installed (filtered to exactly those two classes), else the fallback
  this box needs — `py_compile` for the syntax layer plus
  `harness/py-static-check.py`, an AST checker for the same two classes that
  knows the generated dialect's dynamic channels (`globals()["x"] = …`
  defines x, `"x" in dir()` guards a probe, an import named only inside a
  spawned `exec` source string is a real use). Findings compare against
  `harness/py-static-known.txt` as `count<TAB>basename<TAB>message` — no line
  numbers, which would churn on any unrelated emission change: a NEW finding
  or a HIGHER count fails the gate, an improved/gone entry is reported for
  pruning, and `--strict` (no baseline) is what a zero-debt day runs. The
  baseline is **empty** since M5g (its one class, 9 findings, is fixed at
  the source), so `--strict` is the ordinary reading and any finding is a
  red (§6 M5e/M5g).
- `cargo test --lib` in `sh2perl` — 27/1 for `python_backend`
  (`factor_fl0_no_stub` is pre-existing), plus the shared passes' own tests
  (`dead_predecl` 7, `glob_match` 4 as of M5c).
- **Golden shape pins (census-independent, M5k).** A hand-read of three
  goldens was the only check on readability; it is mechanical now.
  `harness/py-golden-shapes.txt` holds
  `<program> TAB +|- TAB <extended regex>` pins for `010_substring_loop`,
  `055_factorize` and `063_09_complex_function_parameter_handling`, and
  `harness/py-static.sh` renders all 556 and fails on a `+` pattern the
  render no longer contains (`MISSING`) or a `-` pattern it contains again
  (`PRESENT`), even when every counter is flat. A `+` pin is an improvement
  that must survive (the `range` loop, a native `print`, the f-string
  fields, `fnmatch` for a literal glob); a `-` pin is a shape that must not
  come back (`__sh_atoi`/`__sh_scalar` where the home exists, `sys.exit`,
  `chr(34)`, `i = "0"`, `TODO(unsupported)`). 20 checks over the three
  renders; `--prefix` reports unrendered goldens as skipped (never as
  passed), a malformed pin is a setup error (exit 2), and `--update`
  (baseline rewrite) deliberately does not run them. `PY_SHAPES` overrides
  the file, which is how the self-test's negative controls were run.

**Output floor: Python 3.12 (decided 2026-12-03).** The emitted output
targets **3.12**, not 3.10. 3.10 buys `match` only (0 emitted today); 3.12
buys PEP 701, which is what the 22 `concatStr` lines need. Measured on the
committed renders (`sh2perl` e0552aef), per line: **15** carry a backslash
in a `str(...)` field (`.rstrip("\n")` inside a capture), **6** carry a
field holding both quote kinds (`"bash", "-c", "'wc' '-c' 0<'x.py'"`), and
**1** is not an interpolation at all — `print(… + chr(34) + str(globals()…))`
is a hand-written `declare -ir` template at `python_backend.rs:9549`.
Compiling each field inside `f"…"` with the 3.14 interpreter here
(`f"{f"a{b}"}"`, `f"{'\n'}"`, `f"{d["a"] + 'y'}"` all accepted)
legalises **21 of the 22**: 15 by backslash-in-field and 6 by quote reuse,
neither of which a delimiter-based gate can accept before 3.12. The 22nd is
a template: drop the `chr(34)` concatenation for
`f'…{globals().get("x", "")}…'`, no floor involved.
The gate change this permits was W5's own measured step, **taken in M5j** —
and it is deliberately not *all* of the gate: `fstring` drops the `\`, `{`,
`}` rejections and the delimiter choice, always delimiting with `"` and
keeping `fstr_lit`'s escaping of the literal parts, while it keeps rejecting
`#` and a newline in a field (both legal at 3.12, but a `#` opens a comment
that needs a following newline and one statement is one emitted line).
Measured: `concatStr` 22 → **0**, not the predicted 1 — the `printf` pieces
that were expected to keep a `+ str(…)` chain were themselves fields the
brace/quote rule had refused (no `''.join(…) + str(…)` site exists), so
they became f-strings too. `f"` lines 715 → **912** (body 573 → 770): 21
capture-expression fields plus 176 printf/interpolation chains that used to
print as `+` concatenations. The f-string counter is the change's own
measurement and it moved 197, which is why the floor decision records the
class removed (`+ str(` 22 → 0) rather than the line count.
The decision alone moves no gate in this repo: `docs/PY_BENCH.md`
benchmarks on 3.12.3 and `harness/fail-py` runs the local `python3`
(3.14.4 here), and nothing emitted today needs more than 3.9's
`removeprefix`/`removesuffix`.
Cost accepted: emitted programs no longer run on 3.10/3.11. The floor is a
statement about the *output*, not the transpiler's own build. 3.10 reached
EOL in October 2026. Rejected 3.10 for what it leaves — 22 residue lines
and a delimiter rule that must be re-proved for every new field shape —
and because `match`, the only thing it buys, is legal at 3.12 too: the
`case`→`match` design needs no second floor decision.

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
  **M5b — the scaffolding half.** 209 of M4's 486 runtime globals were
  written and never read, because the `sh2.*` state block is emitted as soon
  as ANY `sh2.*` helper ships and the helper set is filtered only afterwards:
  `000__03`, whose only helper is `sh2_redirect`, shipped `__sh_store`,
  `__sh_mem`, `__sh_mem_seq` and `__sh_arrays` that no line touches. The new
  shared `shir_passes::dead_predecl` drops a column-0 zero-value global when
  no line of the FINAL text mentions the name as a whole identifier — a
  substring test would keep every dead `__sh_mem` alive forever, because it
  is a prefix of `__sh_mem_seq`. Like `status_register`, it is a verdict on
  the final text rather than on the IR: 209 lines in 79 programs
  (`__sh_mem` 47, `__sh_mem_seq` 47, `__sh_arrays` 43, `__sh_store` 36,
  `__sh_rc` 34 — the dead predecls `status_reads` had already proved
  unobservable — and `__sh_names` 2). `__ps*` is deliberately out of scope:
  `__sh_env`'s globals sweep exports `__ps_tmp*` to a `bash -c` child, so
  dropping a predecl there would change a child's environment. The 180
  program bindings are untouched — a textual "assigned, never read" verdict
  is not sound for a shell name (an `eval`, an array element and a child's
  environment all read one invisibly), which is exactly why W3 needs the
  dataflow. Measured: `predecl` 664 → **455** (scaffold 484 → 275, bindings
  180 unchanged), `rcStores` 540 → 506, `rcZero` 319 → 285, `idiomDebt`
  1,531 → **1,288**, lines 28,203 → 27,947, bytes 948,681 → 942,986.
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
  3.12 — per line, 15 carry a backslash field (`.rstrip("\n")` inside a
  nested capture) and 6 carry a field with both quote kinds — i.e. the
  capture/RunSpec expressions W7 rewrites, plus one hand-written `chr(34)`
  template. Taken as a 3.12 floor (§2), 21 of the 22 are legal f-strings
  already; none of them is legal at 3.10.
  The shared text folds were MEASURED, not assumed: `cat_heredoc` is now
  consumed (a literal-body heredoc becomes a native `Output`/`print`;
  079_heredoc_interpolation also loses its background preamble, register and
  `sys.exit`); `echo_fold` and `affix_strip_fold` change **zero** of the 549
  renders (python's echo arm already prints literal words, and its `param`
  arm already emits `removeprefix`/`removesuffix`), so subscribing to them
  would have been two dead traversals and they are deliberately not run.
  `numstr` is already W1's consumer (`int_homed_scalars`).
- **W5 emission hygiene** (landed, M5d) — a printable `chr(N)` prints as a
  string literal (`shir_passes::char_lit`, applied at the renderer's text sink
  and to the f-string pieces before the delimiter choice) and a module-level
  import is emitted once (`Render::emit_import`). Measured: `chrPrintable`
  510 → **0**, `chrCalls` 790 → 280 (the control codes, kept by decision),
  `dupImports` 35 → 0.
- **W6 containers** — `list_profile`, `transforms::append_to_store`,
  `split_fold`, `cat_read`: `a = []` + `append`/`extend`, comprehensions.
  Target helper sites ≤1600.
  **M5c — literal globs (the first W6 cut).** The anchored matcher is not one
  function but a dispatcher: it decodes `$'…'`, strips NUL, rewrites bash's
  `[^` to fnmatch's `[!`, spells a backslash-quoted character as a
  one-element bracket, folds case under `nocasematch`, and takes the
  backtracking extglob arm only when `extglob` is on — otherwise it ENDS in
  `fnmatch.fnmatchcase`. So a literal pattern that needs none of those
  normalisations, in a program that never runs `shopt` (both flags then
  provably sit at the preamble's `False`), can only ever reach that last
  line: the new `shir_passes::glob_match` proves both facts, and both pattern
  sites emit `fnmatch.fnmatchcase(v, "pat")` directly, so the
  6-definition matcher is not emitted at all. The verdict is program-wide,
  not per-site, because a flag is read at the match site. Measured: body
  pattern sites 62 → **25** (37 lowered, exactly the new `fnmatch` sites),
  helper defs 1,009 → **919** (15 programs), helper call sites 2,410 → 2,099,
  helper lines 15,202 → **13,376** (−1,826 = the matcher bodies and their
  `while`/`range` loops: helper `while` 153 → 78, `range` 53 → 23), lines
  27,947 → **26,149**, bytes 942,986 → **885,744**. `idiomDebt` does not move
  — a helper is a cost, not debt, which is the whole point of judging by
  class. 15 programs lost the matcher outright and the 9 that still need it
  emit 24 inline call sites: the four `shopt` users (010, 037,
  064_hard_to_generate, at-in-test — `extglob` / `nocasematch`) and the ones
  with backslash, `[^`, POSIX-class or variable patterns
  (`parse-param-pattern-match` 4, `063_11` 3, `063_hard_to_parse` 3,
  `parse-case-quoted-pattern` 1, `realpath-cmdsub` 1).
  **M5h — containers and line loops (the second W6 cut).** Four shared
  facts, one consumer each, no renderer-side guess:
  1. **`list_profile::list_only_names(prog)`** (new, in
     `shir_passes::list_profile::list_only`, 5 unit tests) — the whole-program
     verdict "every write of this name is a list write". Every write form is
     classified (array literal / `setArray` / `setArrayAppend` / `declare -a`
     are list writes; a plain assign, a `Declare`, a `for` binding, an arith
     store, a capture, a `read`/`setVar`/`assign` target are not), because
     MISSING a scalar write is the unsound direction. This is the fact that
     separates `primes+=(x)` (native) from 051_primes' `z+=(a b); z+=2`
     (helper), which two `grep`s would not.
  2. `setArray` in an Assign **statement** is a list LITERAL: `a = [...]`,
     not `a = a = list([...])` (the expression path already returned a full
     statement, which the wrapper then prefixed with the target again) and
     not `list([...])` around a fresh template. `list(...)` survives only for
     a non-literal operand (`_sh_args`, `sys.argv[1:]`), where it is bash's
     by-value array copy; a one-element `Splice` stays a splice — rebuilding
     the literal item by item turned `[*words]` into `[words]` and cost two
     examples before the splice arm was added.
  3. `setArrayAppend` on a name that is (a) in that verdict and (b) already
     bound by this render is `a.append(v)` / `a.extend([...])`. Every other
     shape keeps `__sh_arr_add`: it is the form that copes with an unset
     name (bash starts from `""`), a scalar RHS that must stay ONE word, and
     an expansion bash splits.
  4. **The loop form.** `while read … done < F` was emitted as a manual
     iterator (`__sh_stdin_iter = iter(…)` + `while True:` + `next()` +
     `except StopIteration: break`); it is a `for __sh_line in …` now. The
     source expression is unchanged, and `break`/`continue`/the `&&`-chain
     guard bind the same way in both forms. The shared `cat_read` lowering
     emits the `ForEachLine` node, which this renderer had NO arm for: it
     fell through to `# TODO(unsupported): stmt …` and **dropped the whole
     statement, `cat`'s output included** (`070_gnuisms_thorough`). It now
     streams as `for __cat_line1 in __sh_read_lines(path)`, with the limit
     counted by `enumerate` (a body `continue` cannot desynchronise it).
  Measured: `__sh_arr_add` call sites 5 → 1 and its definition 4 programs →
  **1** (051's `z`); `= list([` and `X = X = ` are 0 in all 556 renders;
  `for __sh_line in` in 8 programs; `helperDefs` 921 → 919 (3 retired, 1
  `__sh_read_lines` added by the newly-rendered `cat`), `helperSites` 2,101
  → 2,096, `whileLoops` 112 → 104, `todo` 67 → 66 (a dropped statement is
  not a TODO), lines 26,122 → 26,059, bytes 884,016 → 881,760. `rcStores`
  555 is flat: the per-iteration `__sh_rc = 0` a read loop carried is W2's
  register, not the loop form. `predecl` 456 → 457 is the counter, not a
  binding: `LIST = LIST = list([])` never matched the predecl pattern and
  the same init as `LIST = []` does.
- **W7 process + predicate nodes** — one shared `RunSpec` (argv, fd0/1/2,
  capture) to replace the per-shape helpers and the `__sh_bash*` seams with a
  `subprocess.run([...])` idiom; one shared `FsPredicate` for the file tests.
  **M6 landed the first two cuts, as shared ANALYSES over the existing
  `IrStmt::Redirect`/`Call` nodes rather than new IR nodes** (a deliberate
  deviation: no other backend needs a node to stay byte-identical, so the
  cross-backend guardrail is trivially satisfied — see the M6 log).
  1. `shir_passes::run_spec` — a literal argv (no splice/expansion, head not
     a bash builtin) plus one `<<<` payload and/or one fd-1 `w`/`a` target is
     a run. The herestring arm prints `__sh_here(argv, data + chr(10))`, so
     the seam is a real `subprocess.run(input=…)` and the command's status
     is recorded (the text path printed the capture and lost `$?`).
     Rejected on purpose: fd 2 and fds >2, a heredoc, a compound body, a
     builtin head (`readarray` is not a program). Measured: `__sh_bash_in`
     call sites 16 → 11.
  2. `shir_passes::fs_predicate` — `-nt/-ot/-ef/-O/-G/-N` decided in one
     place (bash's missing-file rules are NOT `stat`'s: `a -nt b` is true
     when a exists and b does not), spelled by the renderer as guarded
     `os.path`/`os.stat` expressions. Measured: the six `__sh_bash("[ a -nt
     b ]")` seams are gone; two new pins hold the shape.
  The M6a/M6b checkpoint class list below is kept for history; **the M6
  verification baseline (2026-12-29, §6) supersedes its numbers:**
  `__sh_bash_in` call sites are **0**, body `bashReentry` is **12** (helper
  5, preamble 27), `bashSeams` 38, and `__sh_bash(` call sites are 16 (12
  statements + 4 inside helpers).
  What stood at the M6a/M6b checkpoint (measured, §6 M6 log): 11
  `__sh_bash_in` call sites, all pipeline-stage redirects (`sort | tail
  1>file`, `gzip 1>"$d"/f`) except one refused builtin (`readarray`); a
  `__sh_pipe_in` stage can carry no fd target, so that class needs the
  per-stage `RunSpec`; the capture path still shells a grouped herestring
  (`( grep … ) <<<'test'`, 4 sites) and `$(echo …)`-inside-`${var:-…}` (7);
  `wc -l < file` (6) rides an `arith` STRING, not a capture, so no
  node-level fix reaches it. `FsPredicate` is complete for the six flags
  the corpus uses.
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

## 5. What landed (files, by milestone)

- `harness/py-idiom-census.sh` — class counters, `idiomDebt`, `--json`,
  the scope split, the per-program owner view (`--top N` / `--by-program`)
  and `preambleCost` (census v7).
- `harness/py-idiom-pins.txt` — the recorded baseline above.
- `harness/py-determinism.sh` — A/B/C render comparison (new).
- `harness/py-idiom-census.sh --check` — the pinned counters compared with a
  fresh census; exit 4 names every move (`GROWTH` first), so a cut that spends
  the preamble must regenerate the block deliberately.
- `harness/py-cut-weigh.sh` — weighs a *pending* cut: seams retired against
  lines, helper lines and `idiomDebt` added (rules A–C fail, D–E warn, budget
  5 lines/seam). Audited on M6h: FAIL B at 6.25 lines/seam. `--selftest` runs
  six synthetic cuts with known verdicts.
- `harness/py-seam-cost.sh` — the remaining W7 classes, measured and priced:
  classifies every real `__sh_bash()` call site (21 in 20 programs, not the 50
  lines that include the helper's own definition) by the shell text of the call
  itself rather than the emitted Python around it, prices each class's helper
  per program, and runs the projection through `py-cut-weigh.sh`. When the
  table was first taken: 21 seams, +171 lines, FAIL B, with the 7 sites in the
  four helper-free classes retiring for −14 lines. Three of those four classes
  have since been rendered natively (simple `2>` runs, `wait`/`unset -n`, the
  literal heredoc — uncommitted in `sh2perl`), so the same script now
  classifies 16 sites and only `expansion-text` (2 seams, −4 lines) passes.
- `harness/py-census-bless.sh` — regenerates the pins' numeric block from a
  census: structural block detection, key-set verification (exit 3), value-only
  rewrite (narrative/order/final-newline preserved), `--check` for byte-level
  reproduction, `--strict-new` for unpinned counters, `--selftest` 8 states.
  Wired into `py-idiom-census.sh --check`, which now reuses the census it has
  already rendered.
- `harness/submodule-reach.sh` — the `sh2perl` gitlink against the submodule's
  `origin/<branch>`: `pushed` / `ahead` / `diverged` / `unknown`, with
  `--fetch` for the live ref and `--selftest` over four scratch-repo states.
  The stale-`origin/main` + unpushed-pin breakage that needed a merge commit
  this thread is exactly what it reports.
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

**M5b (W3 scaffolding) — shared pass + one call:**
`sh2perl/src/shir_passes/dead_predecl.rs` (`zero_init_name`, `line_mentions`,
`strip_unread`, 7 unit tests) and its call in `shir_to_python`, next to the
`status_register` strip. Nothing in the renderer decides it.

**M5c (W6 first cut) — shared pass + two call sites:**
`sh2perl/src/shir_passes/glob_match.rs` (`fnmatch_equivalent`, `can_lower`,
`program_changes_shopt`, `changes_shopt_in`, 4 unit tests), the renderer's
`shopt_default` field (filled once from the program) and `pattern_text` /
`lower_literal_glob` at the two pattern sites (`has_glob` / the `[[ … == ]]`
arm), which emit `fnmatch.fnmatchcase` instead of the inline matcher call.

**M5d (emission spelling) — shared rule + renderer sinks:**
`sh2perl/src/shir_passes/char_lit.rs` (`py_char_literal`, `respell_chr`,
`respell_chr_lines`, 8 unit tests) and, in `python_backend.rs`, its two
applications (`Render::emit`, `fstring_or_concat`) plus
`Render::emit_import` / the `top_imports` set.

**M5f (declared globals) — one shared pass + its call site:**
`sh2perl/src/shir_passes/py_globals.rs` (`declare_globals`, 12 unit tests:
the `global` insertion, module-level stores needing none, the
parameter/local/`for`/`as`/`import` refusals, an existing `global` line not
repeated, a string literal left alone, an emit chunk with embedded newlines
split first) and, in `python_backend.rs`, its single call at the program
assembly point (after `dead_predecl`, before the join). The census's store
counter gained both spellings (census v6).

**M5g (latent-name arms) — two renderer readers + two tests:**
in `python_backend.rs`, the `ArithAst::Var` `__sh_len_` arm folds a name the
program never writes to `len(globals().get("name", []))` (a written or typed
binding keeps `len(name)`), and `num_operand` — the `let`-condition reader
behind `(( … ))` inside `[[ … ]]` and `&&` chains — folds a never-written
name to `__sh_atoi(os.environ.get(…))` instead of emitting a bare
identifier. Two unit tests next to `arith_index_reads_element`.
`harness/py-static-known.txt` is emptied: only its rule header remains.

**M5h (W6 containers) — one shared analysis, three renderer shapes, one
missing Ext arm:** `sh2perl/src/shir_passes/list_profile/list_only.rs`
(`list_only_names`, 5 unit tests) exported from `list_profile/mod.rs`; in
`python_backend.rs`, the `list_only` / `list_init` fields (the verdict, and
the names this render has already bound to a list), the `setArray`
statement arm (list literal, dict for `declare -A m=()`, the splice rule),
the `setArrayAppend` arm (`.append`/`.extend` vs the helper),
`array_init_expr` (`list()` only for a non-literal operand), the line loop
(`for __sh_line in …`), and the `ForEachLine` Ext arm. New
`sh2perl/src/python_backend/w6_tests.rs` (`mod w6_tests;` at EOF): three
tests that render through `shir_to_python`, run bash AND python3, and
require identical stdout/exit, then assert the shape (literal + append +
extend, the helper kept for the scalar-vetoed name, the `for` line loop,
the `cat` stream).

**M5k (golden shape pins) — one data file + one gate phase:**
`harness/py-golden-shapes.txt` (20 `+`/`-` extended-regex pins over
`010_substring_loop`, `055_factorize` and `063_09`) and, in
`harness/py-static.sh`, the shape phase that checks them against the rendered
text, reports `shapeChecks`/`shapeFailed`/`shapeSkipped` in every output mode,
and exits 1 on any moved pin (exit 2 on a malformed one). `PY_SHAPES`
overrides the pin file for the negative controls.

**M5j (W5 3.12 floor) — one renderer rule, one template:** in
`python_backend.rs`, `fstring`'s admission rule and delimiter choice (reject
only a newline or `#` in a field; always delimit with `"`, `fstr_lit`
escaping the literal parts), and the `typeset -p` emitter, whose `chr(34)`
concatenation is now `print(f'declare -ir x="{globals().get("x", "")}"')`.
The W5 unit test is renamed and extended
(`interpolation_is_an_fstring_under_pep701`): quote reuse, a backslash field
and both quote kinds in one field are f-strings now, while `#` and a newline
keep the concat.

**M5e (static gate) — three harness files, two renderer fixes:**
`harness/py-static.sh` (mode line, prefix and
`--quiet`/`--json`/`--strict`/`--update`/`--keep`, exit 2 on a setup
problem), `harness/py-static-check.py` (AST undefined-name/unused-import
checker for the generated dialect; the three dynamic channels it silences are
its module docstring) and `harness/py-static-known.txt` (the recorded 3, with
the reason). In `python_backend.rs`: the `need_io` block stops emitting the
dead `import io`, and the subprocess-helper group is gated on
`!used.is_empty()` rather than `need_subprocess && !used.is_empty()`.

**M6a/M6b (W7 process seams) — two shared analyses, two renderer arms:**
`sh2perl/src/shir_passes/run_spec.rs` (`RunSpec`, `literal_argv`,
`run_spec_parts`, `run_spec`; 8 unit tests: literal argv + herestring, the
stdout mode, a builtin head, a dynamic word, fd 2 and `>&` dups, a compound
body, the one-command group) and `sh2perl/src/shir_passes/fs_predicate.rs`
(`FsPredicate`, `parse`, `is_binary`; 3 unit tests); both exported from
`shir_passes/mod.rs`. In `python_backend.rs`: the herestring arm tries
`run_spec` first and emits `__sh_here([argv…], (data) + chr(10)[, __out=open(…)])
through `rc_effect`, with the old `__sh_bash_in` text path as the fallback;
the `[a op b]` test arm gains a `fs_predicate::parse` early return and the
unary arm gains `-O/-G/-N`. New `sh2perl/src/python_backend/w7_tests.rs`
(4 witnesses: `tr … <<< "$(…)"`, `grep -q … <<<`, `… >/dev/null <<<`, and a
file-predicate tmpdir with old/new/missing files and a same-inode case; each
renders, runs bash AND python3, compares stdout/exit, then asserts the shape).
`harness/py-golden-shapes.txt` gains 9 pins (3 programs).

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
| M5b† | W3 scaffolding: unread runtime globals | **done**: predecl 664 → 455 (scaffold 484 → 275; bindings 180 unchanged), rcStores 540 → 506, idiomDebt 1531 → 1288; the 180 bindings remain W3's (§3 W3) |
| M5c† | W6 first cut: literal globs → `fnmatch` | **done**: body pattern sites 62 → 25, 15 programs stop emitting the 6-definition matcher (the 9 that keep it call it inline 24 times), helper lines −1,826, lines 27,947 → 26,149, bytes 942,986 → 885,744; `idiomDebt` unchanged (a helper is a cost, not a debt) |
| M5d† | W5 hygiene: duplicate imports, `chr(N)` spelling | **done**: `dupImports` 35 → 0 (53 lines), `chrPrintable` 510 → 0, `chrCalls` 790 → 280, lines 26,149 → 26,096, bytes 885,744 → 883,201; `concatStr` 22 and `fstrings` 714 unchanged |
| M5e† | W0 gate: a static checker over every render | **done**: `harness/py-static.sh` (pyflakes when present; else `py_compile` + `py-static-check.py`); first run 25 findings in 4 classes — 2 classes fixed in the renderer (13 dead `import io`, 10 `__sh_env`), 1 baselined with its reason (9 never-written names read bare), the gate itself negative-controlled; lines 26,096 → 26,116, helperDefs 919 → 921, idiomDebt 1,288 → 1,292 |
| M5f | W5 spelling: declared globals, no `globals()["x"] = v` | **done**: 48 subscript sites → plain names (26 in helpers with 6 new `global` lines, 22 at module level with none); `globals()` mentions 775 → 727; every other byte identical (34 files, each hunk an inserted `global` line or the same line with the subscript folded); lines 26,116 → 26,122, `rcStores` 509 → 555 = counter correction (census v6), `idiomDebt` 1,292 → 1,338 |
| M5g | W3/W4 latent-name arms: `${#a[@]}` + `let` operands | **done**: the static gate's one class (9 findings in 3 programs) fixed at the source; `--strict` green with an **empty** baseline; 3 files changed, lines 26,122 unchanged, bytes 883,803 → 884,016 (body only, +213), every census counter unchanged |
| M5h | W6 containers: list literals, `append`/`extend`, `while read` → `for` | **done**: `list_only_names` shared verdict + 3 renderer shapes; `__sh_arr_add` call sites 5 → 1 (4 programs → 1), `= list([` 0, `while` line scaffolds 8 → `for`, the `cat`/`ForEachLine` statement rendered instead of dropped; helperSites 2,101 → 2,096, helperDefs 921 → 919, whileLoops 112 → 104 (body 34 → 26), todo 67 → 66, lines 26,122 → 26,059, bytes 884,016 → 881,760; rcStores 555 flat; `predecl` +1 is a counter artifact (`LIST = []` now matches the pattern) |
| M5i | W0 view: per-program owners + `preambleCost` | **done**: `--top N` / `--by-program` rows (`own` = body rcStores + predeclBinding, summed row reconciles with the body totals) and a `preambleCost` line/JSON object — 919 helper defs, 13,928 helper lines = 52.4% of 26,604 emitted lines, 15.2 lines/def; the same pass corrected line counting (545 renders end without a newline) `lines` 26,059 → 26,604 and helper 13,383 → 13,928, `body.lines` 12,676 unchanged; instrumentation only — no renderer change and every class counter identical |
| M5j | W5: spend the 3.12 floor (PEP 701 fields) | **done**: a backslash, a brace and quote reuse inside a field admitted (delimiter fixed at `"`); only newline/`#` still keep the concat, and the one hand-written `chr(34)` template folded; `concatStr` 22 → **0** (the predicted 1 was a brace-refused printf field, not a `+ str(` chain of its own), `f"` lines 715 → 912, bytes 881,760 → 881,465, `idiomDebt` 1,339 → 1,317; lines and every other class unchanged; fail-py 546/3/7, py-static `--strict` 0 findings / 0 syntax errors, determinism 0/0 |
| M5k | W0 gate: the goldens' hand-read, made mechanical | **done**: `harness/py-golden-shapes.txt` (20 `+`/`-` pins over 010_substring_loop, 055_factorize, 063_09) checked by `py-static.sh` against every render; a moved pin is a red (`MISSING`/`PRESENT`, exit 1) even with all counters flat, a malformed pin exits 2, and `--prefix` counts unrendered goldens as skipped; negative-controlled with `PY_SHAPES`; no renderer change and no counter moved |
| M6a | W7: a herestring into a literal argv is one `__sh_here` run | **done**: `run_spec` shared verdict + herestring arm; `__sh_bash_in` call sites 16 → **11**, helperDefs 919 → 917, helperSites 2,096 → 2,088, lines 26,604 → 26,537, bytes 881,465 → 877,574; the command's status is now recorded (`rcStores` 555 → 557); 4 witnesses (render + bash-vs-python3 + shape) |
| M6b | W7: `-nt/-ot/-ef/-O/-G/-N` natively | **done**: `fs_predicate` shared verdict + guarded `os.path`/`os.stat` spellings; the six `__sh_bash("[ a -nt b ]")` seams are gone, `bashReentry` 116 → **109**, idiomDebt 1,317 → 1,310; 4 new shape pins, one bash-vs-python witness (missing file, same inode, mtime order) |
| M6c | W7 residue: pipeline-stage fds, grouped-herestring captures | **done** (with M6d–M6i): the `||` status branch, a pipeline stage reading fd 0 from a file, `${VAR:-$(cmd)}` defaults, `echo … > file` operands, `$(pwd)`/`$(basename …)` captures and a value argv are runs now — statement-level `bashReentry` 27 → **12**, `bashText` 57 → 43, `bashSeams` 123 → **59**, `__sh_bash(` call sites 21 → **16** (12 statements + 4 inside helpers), `__sh_bash_in(` call sites 26 → **1**, `idiomDebt` 1,223 → 1,220; the ≤90 target is met on either reading (the totals the M6 logs quote, 66 → 42, also counted the helper's own definition and pass-through — see the census correction in the pins), and the counter it was said to miss now sees the one remaining text site |
| M6i | W7: the last three helper-free seam classes | **done**: `echo … 2>file` as an Output statement, `wait`/`unset -n` with a single `2>/dev/null` through their builtin arms (`unset -n NAME` unsets the nameref target), and a heredoc whose head word is a value on `__sh_here`; `run_spec` gained the builtin-head verdict that prints the same bytes for a literal argv and lost the duplicate `branch` flag. `bashReentry` 17 → **12** statement-level call sites (42 on the pre-correction counter, which also counted the definition and the pass-through), helperDefs 846 → 842, helperLines −64, lines −66, idiomDebt 1,228 → 1,220, three programs stop emitting `__sh_bash`; `expansion-text` stays blocked because the IR erases bare-vs-quoted tilde (needs a frontend marker, not a renderer fold) |
| M6j | W7 census correction: the seam counters count call sites | **done** (2026-12-07, same re-basing as the M6i one): `helperSites` 2,005 → 1,163 call sites (preamble 842 = `helperDefs`); now three classes that still partition it: `helperSites` 979 (body scope, the metric) + `helperSitesHelper` 184 + `helperSitesPreamble` 842 = 2,005; `bashText` 43 → 22 call sites (preamble 21 = the `def __sh_bash` implementation line); now three classes that still partition it: `bashText` 10 (body scope, the metric) + `bashTextHelper` 12 + `bashTextPreamble` 21 = 43; `bashSeams` 59 → **38** (12 + 4 + 10 + 12); the three reentry classes and the three class partitions each still partition their old pattern (12+4+26 = 42, 979+184+842 = 2,005, 10+12+21 = 43) and the census asserts each partition (exit 5), so no render changed |
| M6 verify | M6 verification: Output-arm guard, fresh full gates, census re-pin | **done** (2026-12-29): `IrStmt::Output` guards `__sh_arith_dollar` like Assign/Expr, with witness `printf-positional-arithmetic.sh` + w7 test and 5 shape pins (150 shape checks total); fresh fail-py on 560 examples **553 / 0 / 7** (resumed=0; 3 old reds pass — `063_04`/`063_hard_to_parse` via bad-substitution fix, `057_case` via `SH2_ARGV0`; +3 external corpus programs +1 witness example); py-static `--strict` rendered=560, 0 findings / 0 syntax / 150-0-0; determinism 553 programs, A≠B 0 / A≠C 0; run_spec 22, fs_predicate 3, w7 43/1 originally then 44/0 after the stale heredoc test was updated to the native print shape (follow-up, uncommitted at time of writing); census 553 rendered + 7 bashRejected = 560, body `bashReentry` **12** (helper 5, preamble 27), `bashSeams` **38**, helperDefs **848**, body helperSites **983**, idiomDebt **1,090**, todo 56/40, helperLines 13,233, `__sh_bash_in` call sites **0**; pins re-pinned deliberately (`py-census-bless.sh --write`), `py-idiom-census.sh --check` exits 0 (151 counters); committed locally only (sh2perl `e34b725c`, workspace `3a4f56721`), no push/PR/merge |
| M7 | preamble template (`include_str!`), per-helper python unit tests; final table | open |

† `rcStores` in the M5b–M5e rows is pre-census-v6: the counter matched only `__sh_rc = ` and so misses the 46 helper stores written `globals()["__sh_rc"] = …`; add 46 to compare with M5f's 555 (M5b's 506 reads 552, M5e's 509 reads 555).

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
are the PEP 498 residue. Re-counted per line (the first cut counted
occurrences and over-split them): 15 lines carry a backslash field
(`.rstrip("\n")` inside a nested capture), 6 carry a field with both quote
kinds, 1 is a hand-written `chr(34)` template
(`python_backend.rs:9549`) — the capture expressions W7's RunSpec replaces,
plus that one template. §2's floor note measures how many a 3.12 floor
legalises.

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

**M5b log (2026-12-03).** Preamble gate. The `sh2.*` state block is emitted
before the body and the filtered helper set exist, so "declared" and
"needed" had never been compared. New shared module
`shir_passes::dead_predecl`: `zero_init_name` (a COLUMN-0 `name = ""` /
`name = 0` / `[]` / `{}`, so an indented assignment — a real write — is
never a candidate), `line_mentions` (whole-identifier match; `__sh_mem` is a
prefix of `__sh_mem_seq`) and `strip_unread`, with 7 unit tests (prefix
case, indented write, real use, brace/bracket forms, docstring line). Census
before → after: `predecl` 664 → **455**, `predeclScaffold` 484 → **275**,
`predeclBinding` 180 unchanged, `rcStores` 540 → 506, `rcZero` 319 → 285,
`idiomDebt` 1,531 → **1,288**, lines 28,203 → 27,947, bytes 948,681 →
942,986; `whileLoops` 112, `rangeLoops` 41, `atoi` 180, `scalar` 0,
`concatStr` 22 unchanged (only preamble lines moved). 209 lines went in 79
programs. Gates: `fail-py` 546 pass / 3 fail / 7 skip (the same three
reds), determinism A≠B 0 / A≠C 0, `dead_predecl` 7 pass, `python_backend`
25 pass / 1 pre-existing red (`factor_fl0_no_stub`). `__ps*` is excluded by
design (`__sh_env`'s globals sweep exports `__ps_tmp*` to a `bash -c` child)
and so are program names (visible to `eval`/arrays/children); both are
recorded in §3 W3 rather than left as silent omissions.

**M5c log (2026-12-03).** Literal globs. The matcher is emitted as six
definitions per glob program; for a literal pattern in a program that never
runs `shopt` it can only ever end in `fnmatch.fnmatchcase`. New shared module
`shir_passes::glob_match`: `fnmatch_equivalent` (literal only — no `*`, `?`,
`[`, `]`, `\`, `$`, `` ` ``, `~`, brace or `$'…'`; and no NUL), `can_lower`
(the per-pattern verdict), `program_changes_shopt` / `changes_shopt_in` (any
`shopt` text at all clears the premise, since `extglob`/`nocasematch` are
read at the match site), 4 unit tests. The renderer paints the pattern
through `pattern_text` and, when the verdict holds, emits
`fnmatch.fnmatchcase` at both sites. Census before → after: body pattern
call sites 62 → **25** (37 lowered), `helperDefs` 1,009 → **919** (15
programs), `helperSites` 2,410 → **2,099**, helper lines 15,202 → **13,376**, lines 27,947 → **26,149**,
bytes 942,986 → **885,744**, helper `while` 153 → 78, helper `range` 53 →
23; `predecl` 455, `rcStores` 506, `concatStr` 22, `atoi` 180, `scalar` 0,
`idiomDebt` 1,288 all unchanged — this removes a helper cost, not a debt
class, and by the §2 rule that is not progress on the debt line. What stands
is 24 inline call sites in the 9 programs that keep the matcher; the other
15 emit none of it and call `fnmatch.fnmatchcase` directly. Gates: `fail-py`
546/3/7 (the same three reds), determinism A≠B 0 / A≠C 0, `glob_match` 4
pass, `python_backend` 25 pass / 1 pre-existing red. Readability/validity
check rather than a counter: all 556 renders pass `python3 -m py_compile`,
and every program that calls `fnmatch.fnmatchcase` imports it — at top level
when the call is in body code, and inside the `def` that uses it in the nine
programs that still emit the matcher.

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

**M5d log (2026-12-03).** Emission spelling. Two classes of line a python
reader never writes. (1) *Duplicate imports.* The preamble and each helper
block compute their import demand independently — `need_os` for the stderr
hardening, `os.pipe` for `__sh_fork_capture`, `re.sub` for the param helper —
so 35 of the 549 renders carried a module-level import twice (53 lines:
`import re` 20, `import sys` 18, `import os` 13, `import io as _io,
contextlib as _ctl` 2). `Render::emit_import` keeps the set of column-0
import lines and drops the repeat; an indented (function-local) import is
scoped to its function and stays, and `import os as _sh_os` is a different
binding, not a repeat. (2) *`chr(N)` spelling.* The bash-string templates
were authored with `chr(34)`/`chr(39)`/`chr(92)` so the Rust source needed no
nested-quote escaping, and those calls survived into the output
(`'IFS=' + chr(36) + chr(39) + chr(92) + …`). The rule now lives in
`shir_passes::char_lit` (`py_char_literal`, `respell_chr`,
`respell_chr_lines`, 8 unit tests): a PRINTABLE code becomes a literal —
`chr(34)` → `'"'`, `chr(39)` → `"'"`, `chr(92)` → `'\\'`, `chr(36)` → `'$'`
— applied at the renderer's text sink AND to the f-string pieces before the
delimiter is chosen, because the spelling changes what a FIELD contains.
Control codes keep `chr(N)` by decision: `chr(10)` spelled `"\n"` is a
backslash inside a replacement field, which would resurrect concat the gate
had already declined, and `chr(0)`/`chr(27)` are not clearer as escapes. The
scan is string-literal aware — a script that PRINTS the text `chr(34)` is
program DATA and is not rewritten — and a `chr(` that is not a constant
decimal (`chr(c)`, `chr(0x22)`, `__sh_chr(34)`) is left alone.

Census before → after: `dupImports` 35 → **0**, `chrPrintable` 510 → **0**,
`chrCalls` 790 → **280** (all control: `chr(10)` 192, `chr(9)` 24, `chr(0)`
16, 13/7/8/12/11 8 each, 27 8), lines 26,149 → 26,096, bytes 885,744 →
883,201. `concatStr` 22 and `fstrings` 714 do not move — no printable `chr()`
reached a replacement field, so every delimiter choice is unchanged — and
`idiomDebt` stays 1,288: a spelling rule is not a debt class, it is the
renderer printing what a reader writes. All 556 renders compile, `fail-py`
546 pass / 3 fail / 7 skip (the same three reds), determinism A≠B 0 / A≠C 0,
`python_backend` 25 pass / 1 pre-existing red (`factor_fl0_no_stub`),
`char_lit` 8 pass.

**M5e log (2026-12-03).** The static gate. `fail-py` compares stdout on the
paths a fixture takes, so a name the renderer never declares on an
unexecuted branch is invisible to it — which is why three of the four
classes below had never been reported. `harness/py-static.sh` renders all
556 examples and asks about every line, and prints which checker decided:
`python3 -m pyflakes` when installed (filtered to `undefined name` and
`imported but unused`); this box has neither pyflakes nor pip, so the
fallback is `python3 -m py_compile` (a program that does not compile is a
red, not a finding) plus `py-static-check.py`. That checker is not a
re-implementation of pyflakes' rule set: it decides the two classes for the
generated dialect, which means knowing the three channels a plain scope walk
calls undefined — `globals()["x"] = …` defines `x` (how the runtime
implements `typeset -g`), a read guarded by `"x" in dir() or "x" in
globals()` is a deliberate maybe-set probe, and an import named only inside a
spawned `exec` source string (`time.sleep` in a `__sh_ps_spawn` child) is a
real use. Without those silences the first run reported five false positives
(`time`, `counter`, `global_var`, …) and the gate would have been noise; they
are documented in the script, not in a reviewer's head.

First run: 25 findings, four classes.
1. **13 × `import io` with no `io.` use.** The `need_io` block's buffer is a
   plain list and its flush goes through `sys.stdout`; the import was left
   from an `io.StringIO` form. Removed at the source.
2. **10 × `undefined name '__sh_env'` in one program**
   (`parse-error-block-in-pipeline`), every one inside a `class __sh_arrow`
   method. The subprocess-helper group was gated on `need_subprocess &&
   !used.is_empty()`; the arrow lambda's capture puts `__sh_env` in `used`
   through its RUNTIME body without ever setting the flag, so the call was
   emitted and the def skipped. `used` is the authoritative demand; the group
   is now gated on it alone.
3. **9 × a never-written name read bare** — `var` (`063_07`), `array` ×6
   (`063_20`), `max_lines` ×2 (`063_hard_to_parse`). Not the arith fold in
   general: a one-line `while (( counter < max_lines ))` folds BOTH operands
   to `os.environ.get`, and the same expression already renders `array`'s
   element read as `__sh_elem(globals().get("array", []), …)`. The bare
   spellings come from three arms — `len(array)` (the `${#a[@]}` length
   path), the arith leg of a `[[ … =~ … && (( … )) ]]` compound, and the
   `[ -n "$line" ] && (( … ))` compound condition. Each is a latent
   NameError on a branch no example executes, and each needs a semantics
   decision first (an unset array's `${#a[@]}` is 0 but an env scalar's is
   1; the fold and the store read must agree), so they are baselined as ONE
   class with the reason and the owner (W3/W4 read paths) in
   `py-static-known.txt`, where the count can only shrink.
4. **The gate itself, negative-controlled.** `OTRANSPILERL_BIN` pointed at a
   wrapper that appends `print(undefined_xyz)` to every render turns it red
   (1112 NEW); `--strict` is red on the baseline's own 3. A gate never seen
   to fail is not a gate.

Census before → after: lines 26,096 → **26,116**, bytes 883,201 → 884,296,
`helperDefs` 919 → **921**, `helperSites` 2,099 → **2,101**, helper lines
13,376 → 13,405, `predecl` 455 → 456 (scaffold +1), `rcStores` 506 → 509
(helper 108 → 111), `fstrings` 714 → 715, `idiomDebt` 1,288 → **1,292**.
Every delta is one program: emitting `__sh_env`'s body (and the `__sh_names`
it needs) in `parse-error-block-in-pipeline` is exactly the fix for class 2,
and its cost is the honest price of not shipping a NameError; the 13 removed
`import io` lines offset part of it. `concatStr` 22 and `chrPrintable` 0 are
unchanged. Gates: 556/556 compile, `py-static` 3 known / 0 new / `--strict`
red, `fail-py` 546 pass / 3 fail / 7 skip (the same three reds), determinism
A≠B 0 / A≠C 0, `python_backend` 25 pass / 1 pre-existing red.

**M5f log (2026-12-03).** Declared globals. A helper that stores module
state through `globals()["name"] = value` is solving a python scoping
problem in a shell-interpreter accent: the reader's spelling is one
`global name` line at the top of the function and a plain assignment. The
renderer cannot decide this at an emit site (the enclosing `def` is only
knowable over the finished lines), so the rule is a shared text pass,
`shir_passes::py_globals::declare_globals`, applied once between
`dead_predecl` and the join — the `char_lit` shape: the renderer prints, the
shared pass decides.

The corpus had **48** `globals()["NAME"]` sites (the 771 `globals()`
mentions include 142 computed-name writes in `__sh_store`, 91
`globals().get(…)` maybe-unset reads, 170 existence probes and 284
`globals().items()` export sweeps — none of which can become a plain name
without changing behaviour; they are the dynamic channel and stay). 26 of
the 48 sit in functions: 20 in `def __sh_*` helpers and 6 in
`class __sh_arrow` methods, which take the declaration at their own indent.
The other 22 are module-level stores, where a plain assignment already
writes the module namespace — no declaration needed.

The refusals are the safety of the rule, and each has a test: a name that
is a parameter of the function (declaring it would be a `SyntaxError`), a
name the body binds locally (`for name in`, `as name`, `import name`,
`del name`, a plain `name = …`, an augmented assignment) — there the dict
form *was* the way to reach the global and unifying the two would move
data — and a `global name` the template already emits (then the plain form
needs no new line and none is added). Matching is on the code view of a
line: a `globals()["x"]` inside a spawned `exec` source string is text, not
code, and is left alone.

Measured: 48 sites → 0, `globals()` mentions 775 → 727, six `global` lines
added (five in helper bodies, one grouped with its rewrite by the diff),
lines 26,116 → 26,122, bytes 884,296 → 883,803, helper lines 13,405 →
13,407 and body lines 12,711 → 12,715 (four of the six insertions are
inside `class __sh_arrow` methods, which the census's `def __sh_` split
counts as body). Byte-identity was checked mechanically: 34 files changed
and every hunk is either an inserted `global …` line or a line identical
after mapping `globals()["n"]` to `n` — nothing else moved. Gates:
556/556 compile, `fail-py` 546 pass / 3 fail / 7 skip (same three reds),
`py-static` 3 known / 0 new, determinism A≠B 0 / A≠C 0, `py_globals` 12
tests, `python_backend` 25 pass / 1 pre-existing red.

One counter had to be corrected to keep the trend line honest: `rcStores`
matched only `^ *__sh_rc = `, so a helper store written through the dict
was invisible. Census v6 matches both spellings, which moves the class 509
→ **555** (and `idiomDebt` 1,292 → **1,338**) *without* any change in the
programs: measured with the corrected pattern, the pre-change and
post-change trees both read the same stores (557 by grep, 444 body + 113
helper; the census's split reads 555 in both). A spelling change that moves
a counter through invisibility is a measurement bug, not progress, and it
belongs in the same commit as the fix.

**M5g log (2026-12-04).** The static gate's one baselined class. All 9
findings were the same missing decision: an arithmetic reader that folds a
never-written name to the environment on the paths it was built for, but
emits the bare python name on a neighbouring arm. The gate had recorded them
as one class with the reason and left them to W3/W4; they are fixed here
because each is a two-line rule, not a dataflow project.

Three arms, three spellings:
1. `${#array[@]}` → `len(array)` (`063_20`). The shared `${#…}` rewrite makes
the length an identifier (`__sh_len_array`), and the Arith walker printed
`len(py_ident)`. Bash's unset array has length 0, so an unwritten name now
reads `len(globals().get("array", []))` — the same empty store its sibling
`${array[i]}` read already uses in that loop. A name the program writes or
types keeps `len(name)`: the binding exists, so every other `${#…}` site is
byte-identical.
2. `[[ $var =~ … && (( var > 0 )) ]]` → `__sh_atoi(var)` (`063_07`). The
regex leg already folded. The arith leg of a compound condition does not go
through the Arith walker: it arrives as a `let` text and goes through
`render_let_cond` → `num_operand`, which emitted `__sh_atoi(py_ident)` for
every plain name. It now mirrors the walker's binding test:
`written`/`store_written` keep the binding, anything else folds to
`__sh_atoi(os.environ.get("var", ""))` (so a value inherited from the
environment is still visible, which a `0` literal would lose).
3. `[ -n "$line" ] && (( counter < max_lines ))` → `__sh_atoi(max_lines)`
(`063_hard_to_parse`). Same reader; `counter` was already right because the
program writes it. This is the shape the M5e log called out as "the
compound condition", not the plain `while (( … ))`, which was folding both
operands already.

Nothing else moved: the three affected renders differ only in those
expressions (`fail-py`'s `063_hard_to_parse` verdict is the same pre-existing
blank-line delta, not a new one), and the census is flat — lines 26,122 and
every counter unchanged, bytes 883,803 → 884,016 = +213 of longer names,
all in body text (helper bytes identical). Gates: 556/556 compile and
`py-static --strict` findings 0, new 0, syntax 0; `fail-py` 546 pass / 3
fail / 7 skip (same three reds); determinism A≠B 0 / A≠C 0;
`python_backend` 27 pass / 1 pre-existing red (`factor_fl0_no_stub`), the
two new tests included.

**M5h log (2026-12-04).** W6's containers, wired to the four shared verdicts
the plan named (`list_profile`, `append_to_store`'s shape, `split_fold`,
`cat_read`). What the investigation found first: python consumed **none** of
them (`grep` over `python_backend.rs`: no `list_profile`, no `cat_read`, no
`ForEachLine` arm at all), and `split_fold` already runs in the shared
pipeline (`shir.rs` `fold_trivial_splits`), so its contribution is inherited,
not newly wired. `append_to_store` rewrites the counted-loop append to an
indexed store, which python already printed; the shape python actually met
was the `setArrayAppend` CALL, and that is what the new verdict gates.

Five shapes, five decisions:
1. `a = a = list([...])` — the expression path spelled `setArray` as a full
   statement, the Assign wrapper prefixed the target again. 25 renders
   carried the double store and the redundant `list()`.
2. `a = [...]` — the same bulk define as a literal. `declare -A m=()` stays
   `{}`, and a one-element `Splice` stays `[*words]` (the first build spliced
   item by item and nested a list: `000__04h_complex_examples` and
   `064_07_complex_array_operations` went red in `fail-py`, which is why the
   splice arm exists).
3. `a.append(v)` / `a.extend([...])` — only for a name
   `list_only_names` covers AND this render already bound. The verdict is
   what keeps 051_primes' `z` (also a string: `z+=(a b); z+=2`) on the
   helper, and the `list_init` half is what keeps `a+=(x)` before any
   `a=(…)` from becoming a `NameError`.
4. `for __sh_line in __sh_read_lines(F):` — the `while read` scaffolding
   (8 programs). `while True` still appears 23 times for other reasons;
   `whileLoops` fell by exactly the 8 read loops.
5. `for __cat_line1 in __sh_read_lines(path):` — `IrStmt::Ext(ForEachLine)`
   had no arm, so `070_gnuisms_thorough` emitted `# TODO(unsupported): stmt
   Ext(ForEachLine …)` and lost the `cat` (invisible to `fail-py`: that
   example redirects STDERR into the file, so `cat` printed nothing). Its
   `# 3 construct(s)` trailer is `# 2` now, and the census `todo` count is
   66 (it was 67).

Gates: `fail-py` **546 pass / 3 fail / 7 skip of 556** (the same three
pre-existing reds; the first run's 544/5/7 was the splice bug above, fixed
and re-run from an empty verdict log), determinism A≠B 0 / A≠C 0,
`py-static.sh --strict` findings 0 / new 0 / syntax 0 over 556 renders,
`python_backend` 30 pass / 1 pre-existing red (`factor_fl0_no_stub`),
`list_profile::list_only` 5 pass. The 556 renders are 30 files different
from M5g's and every hunk is one of the five shapes; `--target c` is
untouched by construction (no transform or pass changed — the only shared
addition is a new analysis function nothing else calls).

What W6 still owns: `helperSites` 2,096 against the ≤1,600 target. The
remaining body sites (994) are dominated by process seams (`__sh_bash`,
`__sh_pipe_in`, `__sh_cap*`) and the glob/param helpers — W7's RunSpec, not a
container fold (2026-12-07 re-basing: the same tree's `helperSites` 2,096 was 1,177 call sites + 919 `def __sh_` lines; M6j re-based the counter to call sites, 1,163 + 842 = 2,005 (the metric is now 979, with 184 call sites in the helper class). Comprehensions were not attempted: the corpus has no
`for`-loop that only appends (`append_to_store` already rewrote those to
indexed stores), so a comprehension emitter would have had no witness.

**M5i log (2026-12-04).** W0 view: totals say how much debt is left, not who
owns it, and a helper removal that moves no debt class was invisible. Two
additions and one correction, all in `harness/py-idiom-census.sh`:

1. `--top N` / `--by-program` run one pass per render reproducing the scope
   boundary and print `own` (body `rcStores` + `predeclBinding`), `bodyRc`,
   `bDecl`, `hDefs`, `hLines`, `bLines`, sorted by `own` with a summed row.
   The summed row reconciles exactly with the body tallies (442 rcStores,
   181 bindings, 919 defs) — that is the check that the new pass agrees with
   the old counters. The helper columns are never added into `own`: a helper
   is a cost, not debt.
2. `preambleCost`, a human line and a `--json` object: 919 helper defs,
   13,928 helper lines = 52.4% of the emission, 15.2 lines/def. This is the
   number that moves when a helper is retired even if `idiomDebt` does not.
3. **The line counter was wrong.** 545 of the 549 renders end without a
   trailing newline; `cat` therefore joins each final line to the next
   file's first, and `wc -l` under-counted by exactly 545. `helper.lines` was
   derived (`lines - lines_body`), so it inherited the whole error. Lines are
   now records per file (`awk END{NR}`): 26,059 → **26,604**, helper 13,383 →
   **13,928**, `body.lines` 12,676 unchanged. Byte counts were always exact,
   so no byte figure or recorded delta changes meaning; the trend line's
   `lines` values all shift by the same constant, recorded in the pins.

What the view says about the remaining work: 623 body debt across 120
programs with `own >= 2`. `063_hard_to_parse` alone owns 78 (56 `rcStores` +
22 bindings — 12.5% of the total), and the top eight own 166:
070_gnuisms_thorough 19, 070_cmp_basic 17, 058_advanced_bash_idioms 12,
063_11_complex_while_loop 11, 063_20_final_complex_construct 10,
parse-error-block-in-pipeline 10, 064_20_nested_subshells 9. The biggest
preambles are 063_hard_to_parse 380, 064_hard_to_generate 362,
realpath-cmdsub 250, 063_11 249 and 070_gnuisms_thorough 204 helper lines —
so a W6/W7 helper retirement should show up on named programs, not only in
the total. No renderer file changed; `fail-py` is untouched by construction
and was last green at M5h (546/3/7).

**M5j log (2026-12-04).** W5's floor step, exactly the shape §2 designed and
with one measured correction to its own prediction. `fstring` now admits
what PEP 701 legalises: a backslash, a brace or the delimiter's own quote
inside a field, with the delimiter always `"` (quote reuse is a token rule
now, not a delimiter choice). What stays refused is what one line cannot
carry — a newline, and `#`, which opens a comment that needs the next line.
The `typeset -p` template at the `declare -ir`/`-p` arm was the last
hand-written `chr(34)` chain and is now
`print(f'declare -ir x="{globals().get("x", "")}"')` (a `'`-delimited
f-string so the quotes bash prints stay literal text).

Measured: `concatStr` 22 → **0**. The floor decision expected 1 to survive
as a `printf` `Raw` piece; measured, those pieces were fields the brace/quote
rule refused, not `+ str(…)` chains, so they converted too. The visible
consequence is `f"` lines 715 → **912** — the 21 capture fields plus 176
printf/interpolation lines that had been `+` concatenations, all body (573 →
770; helper 142 unchanged). bytes 881,760 → 881,465, `idiomDebt` 1,339 →
1,317 (body 1,068 → 1,046). `lines`, `rcStores`, `predecl`, `sysExit`,
`whileLoops`, `helperDefs` and every helper counter are unchanged: this
class is a spelling, not a structure.

Gates: `fail-py` **546 pass / 3 fail / 7 skip of 556** (057_case,
063_04_complex_parameter_expansion, 063_hard_to_parse — the same three),
`py-static.sh --strict` 0 findings / 0 new / 0 syntax errors over 556
(the syntax layer is what matters here: every new field shape compiles),
`py-determinism.sh` A≠B 0 / A≠C 0, `python_backend` 30 pass / 1 pre-existing
red (`factor_fl0_no_stub`). The `--target c` renders are untouched by
construction (python renderer only).

**M5k log (2026-12-04).** The mission's last human check, made mechanical:
the three goldens a reader was supposed to read before calling a workstream
done are now asserted. `harness/py-golden-shapes.txt` holds 20 pins in
`<program> TAB +|- TAB <extended regex>` form — 8 must-contain (the shapes
the milestones bought: `for i in range(0, 10):`, a native `print(…, end="")`,
the `f"Factors of {n}: "` and `f"{factors} * {divisor}"` fields, the
`*_sh_args` signatures, `fnmatch.fnmatchcase` for a literal glob, the `Processed …` f-string return) and 12 must-not-contain (the shapes that must
not come back: `__sh_atoi`/`__sh_scalar` in 010, `^i = "0"`, a top-level
`while`, `sys.exit`, `chr(34)`, `+ str(`, `TODO(unsupported)`).
`harness/py-static.sh` already renders all 556 for the static checks, so the
phase adds no render pass: each pin is one `command grep -qE` against the
rendered file, failures print `MISSING`/`PRESENT` with the program and the
regex, and the counts ride every output mode (`shapeChecks` in `--json`,
one extra field in `--quiet` and the full report).

Why a gate and not a test: every counter in the census is an aggregate, and
an aggregate cannot see a swap — one program losing its `for` while another
gains one leaves `whileLoops` flat, and a rewrite that keeps the same
characters can move a class without moving `bytes`. The pins name the
program and the line shape, which is the part the counters were never able
to see.

Controls, all run: `--strict` 20 checks / 0 failed; a temporary pin file
with a bogus must-contain and a must-not that matches produced `MISSING` and
`PRESENT` and exit 1; a malformed kind exited 2; `--prefix 010` reported
7 checks / 13 skipped. No renderer file changed, so the census and pins
(`harness/py-idiom-pins.txt`) are byte-identical to M5j; fail-py is
untouched by construction.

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
- A renderer may print a native container/loop idiom only when a SHARED
  whole-program verdict says the shape is safe, and the verdict must carry
  the veto as carefully as the licence: `list_only_names` earns `.append` by
  proving every write of the name is a list write, so 051_primes' `z`
  (an array that later becomes a string) keeps the runtime helper. A local
  "it was assigned an array above" test would have printed
  `z.append("2")` and raised `AttributeError` — and a render-time order test
  alone would print `.append` on a name bash has not initialised yet. The
  two halves (the verdict, and this render's own `list_init`) are separate
  facts; keep them separate.
- A lowered shared node must be rendered, not defaulted. `cat_read`'s
  `ForEachLine` had no python arm, so the fallback `mark_todo` DROPPED a
  whole statement — and `fail-py` still passed 546, because in the one
  example that reaches it the file is EMPTY (`echo "both" 2>file` redirects
  stderr, not stdout), so the dropped statement printed nothing and no
  reference byte could disagree. A backend that does not know a node should refuse
  loudly or be absent from that node's manifest; a silent `# TODO` line is
  the one option that removes code while claiming to describe it.
- A counter that only matches one spelling of a class will move when the
  spelling changes and be silent about the stores it never saw. Teach the
  counter every spelling the renderer can emit *before* the change lands,
  and re-measure the old tree with the new pattern: if the two trees agree,
  the delta you see is a correction; if they do not, it is progress.
- A behavioural gate sees only the paths its fixtures execute. On its first
  run the static gate found a NameError and a missing helper on branches no
  example reaches, which is the whole argument for it existing next to
  `fail-py`. A static checker for a *generated* dialect must also be told
  that dialect's dynamic channels (`globals()` writes, `dir()` probes,
  spawned source strings): that knowledge belongs in the checker's docstring,
  and a finding it cannot decide belongs in a baseline with a written reason,
  never in a silence. Empty that baseline by fixing the class: all three
  entries here traced to one folding decision missing from a neighbouring
  arm, and `--update` would have hidden exactly that.

**M6 log (2026-12-04).** W7's first two cuts, and one measurement that
changes what the target means. Two shared analyses, no new IR nodes: the
mission's §3 wording ("both are new IR nodes with per-backend manifests") was
not followed literally, because the decisions are expressible over the
existing `IrStmt::Redirect`/`Call` nodes and no other backend needs a node to
stay byte-identical — which is what the manifest guardrail exists to protect.
That deviation is recorded here rather than hidden.

1. **`run_spec` (herestring).** `cmd <<< value` arrives as
   `Redirect{inner:[Expr(Call)], redirects:[herestring]}`; for a literal argv
   whose head is not a bash builtin, the payload is fd 0 and the whole
   statement is `__sh_here(argv, data + chr(10))`. The old path deparsed the
   command into shell text and ran `bash -c`, and — worse — printed the
   capture with `sys.stdout.write(…)`, so the command's status was LOST. The
   new path records it (`rc_effect`), which is why `rcStores` moves 555 → 557
   — a correctness store the text path was missing, not a new register
   artifact. `063_18_complex_here_string` now emits
   `__sh_rc = __sh_here(["tr", "[:upper:]", "[:lower:]"], ((__sh_cap(…)) + chr(10)))`.
   Refusal is the interesting half: a builtin head (`readarray -t files`) is
   not a program and keeps the shell path; a dynamic argv word, fd 2, `>&`
   dups and a compound body are all refused by the shared verdict, with tests.
2. **`fs_predicate`.** The six flags python had no arm for are decided
   once, and spelled by the renderer: `-nt/-ot` with explicit existence
   guards (bash says "true when a exists and b does not"; bare `getmtime`
   would raise), `-ef` via guarded `samefile`, `-O/-G` via `st_uid`/`st_gid`
   against `geteuid`/`getegid`, `-N` via `st_mtime > st_atime`.
   `test-operator-missing` loses all six `__sh_bash("[ a -nt b ]")` seams.
3. **Measured.** `bashReentry` 116 → **109**; the six predicate call sites
   plus one `def __sh_bash` a program no longer needs (call sites 69 → 63,
   defs 47 → 46). `__sh_bash_in` call sites 16 → **11**, defs 11 → 8, lines
   27 → 19. helperDefs 919 → 917, helperSites 2,096 → 2,088, lines 26,604 →
   26,537, bytes 881,465 → 877,574, idiomDebt 1,317 → 1,310, predecl 457 →
   455, todoFiles 45 → 43, fstrings 912 → 909. `rcStores` 555 → 557 (see 1).
4. **The target.** M6 was "reentry ≤90". It is not reached (109), and the
   resulting analysis is more useful than the number: **`bashReentry` never
   matched the class this milestone removed.** Its pattern is
   `__sh_bash\(`, so the herestring seam (`__sh_bash_in(`) was invisible to
   it from the day it was added — the "116" was 116 lines of one spelling,
   not the re-entry surface. Counted together the surface is 143 → 128 lines
   and 85 → 74 call sites, and 85 was the real starting point, not 116. The
   counter is not redefined mid-milestone (a target silently re-based on the
   day it is measured is not a target); the second spelling is reported
   beside it in the pins, and folding both into `bashReentry` is the next
   instrumentation decision, with the old tree re-measured under the new
   pattern so the delta is a correction rather than progress.
5. **What stands, by class.** 11 `__sh_bash_in` call sites: eight programs,
   all pipeline-stage redirects (`sort | tail 1>file`, `gzip 1>"${d}"/f1`)
   except `readarray`, which the verdict correctly refuses. `__sh_pipe_in`
   takes argv lists with no fd targets, so that class needs the per-stage
   RunSpec (M6c). In `__sh_bash` proper: the grouped-herestring *captures*
   (`( 'grep' -c '.*' ) <<<'test'`, 4 sites — `run_spec` now unwraps a
   one-command group, but these reach the capture fallback, not the
   statement arm, so the unwrap moved **0** sites and is unit-tested only);
   `$(echo …)` inside `${var:-…}` (7); `wc -l < file` (6) which rides an
   `arith` STRING, not a capture node, so no node-level fix reaches it; the
   `__sh_arith_dollar` template (3, helper-side); and compound `;`/`&&`
   chains the verdict refuses by construction.
6. **TODOs, checked not assumed.** `todo` is 66 (flat) in 43 programs, down
   from 45: the 66 are annotations over WORKING runtime shims (`sh2_shopt`,
   `sh2_int`, `sh2_getVar`, `sh2_redirect`) plus two parse-error `Warn`
   statements, not dropped statements. Rendering them is not an idiom cut,
   and the milestone records that instead of reducing the number by deleting
   the markers.
7. **Gates.** `fail-py` **546/3/7** (the same three reds), determinism A≠B 0
   / A≠C 0, `py-static.sh --strict` 0 findings / 0 syntax errors, shape pins
   **29** checks / 0 failed (20 + the 9 M6 pins), `run_spec` 8 tests and
   `fs_predicate` 3, `w7_tests` 4, `python_backend` unchanged elsewhere. No
   shared transform or IR node changed, so `--target c`/`rs` output is
   untouched by construction.

**M6 verification log (2026-12-29).** The M6 verification turn closed the last
open correctness gap and re-ran every M6 gate fresh. Its work is committed
locally in sh2perl `e34b725c` and workspace `3a4f56721`; no push, PR, or merge
was made. `m6-done-checklist.md` holds the detailed evidence.

1. **Output-arm `__sh_arith_dollar` guard.** `IrStmt::Output` now applies the
   same `guarded = … __sh_strict( … || __sh_arith_dollar( …` try/`except
   __ShExpandError:`/`__sh_rc = 1` wrapper as the `Assign` and `Expr` arms
   (`Assign` now matches `__sh_arith_dollar(` too). The `dollar-positional-
   arithmetic` mathfunc positional-arith path routes through
   `__sh_arith_dollar`. New witness example
   `printf-positional-arithmetic.sh` and w7 test
   `output_statement_positional_arithmetic_is_guarded` PASS; bash and python3
   both print `[0]`, `rc=0`, `rc=1`, `<7>`, `<3>` and exit 0. Five shape pins
   were added for the witness; shape checks total **150 / 0 failed / 0
   skipped**.
2. **Corpus and formerly-red programs.** The corpus is **560 examples**
   (553 rendered + 7 `bash -n` rejects): the old 556 plus three external
   examples (`n_walrus.sh` from `38c74d67`, `063_18_redirect_here_string.sh`
   and `test_redirect_here_string.sh` from `93d2924f`) and the new witness
   example. Fresh `harness/fail-py` (fresh output dir, **resumed=0**):
   **PASS=553 FAIL=0 SKIP=7**, exit 0. The plan's three reds now PASS for
   in-scope reasons: `063_04_complex_parameter_expansion` and
   `063_hard_to_parse` via the `bad_substitution` fix (`7c3b8ddd`, rc=1 and
   `lazy_rc` cleared), and `057_case` via `SH2_ARGV0=prog.sh` in
   `harness/fail-py` (`09698727d`).
3. **Fresh gates.** `harness/py-static.sh --strict`: rendered=560,
   emit-failed=0, syntax-errors=0, findings=0, shape checks 150/0/0, exit 0.
   `harness/py-determinism.sh`: 553 programs, A≠B 0, A≠C 0, exit 0.
   `cargo test --lib`: `shir_passes::run_spec` 22 passed,
   `shir_passes::fs_predicate` 3 passed, `python_backend::w7_tests` 43 passed
   / 1 failed at the checkpoint. The one failure,
   `an_interpolating_heredoc_is_a_value_not_shell_text`, predates M6a (proved
   on pre-M6a tree `1775443f`): the render is
   `print("hello more world text\n", end="")` because literal heredocs fold
   to a native `Output` print, while the test still expected the obsolete
   `__sh_here(["cat"],` shape. The stale shape pin
   `parse-heredoc-eof-unexpected` was corrected for the same reason. In a
   follow-up commit the test was updated to pin the honest native print shape
   while keeping its bash-vs-python3 compare; `python_backend::w7_tests` is
   now **44 passed / 0 failed**.
4. **Census and pins.** Current census: 553 rendered + 7 `bashRejected` =
   560 examples; body `bashReentry` **12** (helper 5, preamble 27), raw
   total 44; `bashSeams` **38**; `helperDefs` **848**; body `helperSites`
   **983** (helper 185, preamble 848); `idiomDebt` **1,090** (body 834,
   helper 256); `todo` 56 in 40 files; `helperLines` 13,233; `lines` 25,785;
   `bytes` 845,525; `rcStores` 610; `__sh_bash_in` call sites **0**;
   `bashReentryIn` 0. The +6 `helperDefs`, −1/+3 `helperSites`, +6
   `idiomDebt`, +1 helper/preamble `bashReentry` each and 37→38 `bashSeams`
   come from the `dollar-positional-arithmetic` fix and the witness example.
   The pins were regenerated deliberately with `py-census-bless.sh --write`
   from a fresh census (new M6 verification re-pin note, 2026-12-29), and
   both `py-census-bless.sh --check` and `harness/py-idiom-census.sh --check`
   exit 0 (`pins match (151 counters)`).
