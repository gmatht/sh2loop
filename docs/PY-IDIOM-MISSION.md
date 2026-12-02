# PY-IDIOM-MISSION — idiomatic python output via shared shIR

Status: **M0 landed, W1 first increment landed, W2 first slice landed**
(2026-12-02). Milestones M2–M6 are open; see §6.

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

- **W1 numeric homing** (landed, first increment) —
  `shir_passes::numstr::seed` proves every assignment of a name is
  int-valued; the renderer now adds those names to its local type map (an
  Int verdict is render-local, the shared IR is untouched), renders
  arithmetic reads bare and `local i=0` as `i = 0`. Guarded by
  `numeric_observed::scalar` (every read numeric) **and** an int-shaped
  assignment rule (literal decimal / `Int` / `Arith` only): the looser rule
  regressed `063_09` and `063_hard_to_parse` by homing a `$1` copy, which is
  why the shape filter is part of the contract.
  Measured: `atoi` 215 → 192; `010_substring_loop` now emits `i = 0`,
  `while (i < 10)`, `i = (i + 1)`.
  Remaining: subscript/slice operands still emit `__sh_atoi(i)`
  (`s[__sh_atoi(i):…]`, the `__sh_substr` path), and `__sh_scalar(` 126 is
  a separate interpolation class.
- **W2 status** (first slice landed) — the epilogue no longer emits
  `sys.exit(0)` when the exit status is the literal 0 (python's implicit
exit IS 0): `sysExit` 578 → 146, 432 lines. Open: drop the `__sh_rc` stores
  the liveness vector marks dead on every path. Entry points: `rc_set` /
  `rc_reset` and the `rc_live_stmt` vector. Target ≤150 stores.
- **W3 prologue** — `first_touch_writes` already skips a var written before
  any read; the 804 that remain are read-before-write or inside a
  compound. Extend it (Declare-with-init, functions read as a unit) and,
  where a default is still owed, emit `None` only when something can
  observe it. Target predecl 0.
- **W4 loop form** — `transforms::loop_int_lift` + `counted_arith_forinit`
  exist; wire the counted-while recovery and let the int homing of W1 make
  `for i in range(…)` provable. Target range > while.
- **W5 text** — `echo_fold`, `affix_strip_fold`, `cat_heredoc`,
  `numstr::shape`; emit `print(...)`, `" ".join(...)`, f-strings. Target
  `concatStr` 0.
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
- `sh2perl/src/python_backend.rs` — render-local numeric homing
  (`Render::homed`), the `local i=0` int declaration, the sorted `global`
  line (the determinism fix), and the dropped literal-0 program exit.

## 6. Milestones

| | scope | state |
|---|---|---|
| M0 | census v2, pins, determinism, goldens | **done** (determinism found + fixed 7) |
| M1 | W1 → scalar 0, atoi ≤40 | **partial**: atoi 192; scalar/slice pending |
| M2 | W2 + W4 → rcStores ≤150, range loops | **partial**: sysExit 578 → 146; rcStores 897 and range loops open |
| M3 | W3 + W8 → predecl 0 | open |
| M4 | W5 + W6 → concatStr 0, sites ≤1600 | open |
| M5 | W7 → reentry ≤90, test TODOs rendered | open |
| M6 | preamble template (`include_str!`), per-helper python unit tests; final table | open |

## 7. Rules that came out of the work

- A homing claim needs BOTH an every-read-numeric fact and an
  every-write-int-shaped fact. `numstr` alone admits `$1` copies
  (`063_09`), `numeric_observed` alone admits text reads.
- A new default must be visible: `local i=0` and `i=0` must agree, or the
  bare arithmetic read is a `TypeError` (the first attempt's bug).
- Determinism is a gate, not a style point: a `HashSet` iteration in the
  renderer moved `global` lines between identical runs, which would have
  made every census delta meaningless.
- Never bless a red example to move a counter.
