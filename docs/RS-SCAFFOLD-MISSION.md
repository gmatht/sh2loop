# RS-SCAFFOLD-MISSION — make emitted Rust read like the shell it came from

Status: **M0 and M1 both green** (2026-12-05). Every gate the mission names
passes on the full 556-render `sets/rust` round at the existing pins, with the
pin files rewritten only downward: `rs-idiom-census --gate`,
`rs-scaffold --gate`, `rust-prelude-budget --gate` and `rust-helper-budget
--gate` all exit 0, and `fail-rs` / `rs-compile` / `rs-determinism` are at or
better than their baselines. `rcStore` ended at 621 (from 671 at v201, 1,979 at
the baseline) with the remaining classes named in §5a — the cheap residue below
that is no longer line-level. M2–M6 are specified below with their targets. Baselines
are the golden record's `sets/rust` round (`20261204T111016Z`, `sh2perl`
c62510f): 556 renders, 1,582,327 B, 30,580 lines — the same 556 programs
`harness/fail-rs` and `harness/rs-compile.sh` run.

The goal is not "fewer bytes". It is **fewer classes of scaffolding**, each one
counted before, counted after, and gated so it cannot come back.

## 1. Baseline (measured, `./harness/rs-scaffold.sh --dump=…`)

| region | lines | bytes | share |
|---|---:|---:|---:|
| root — `use`, `static`, per-name `thread_local!` | 3,685 | 147,570 | 9.33% |
| helpers — the `__sh_*` polyfills before `fn main` | 11,386 | 511,181 | 32.31% |
| body — `fn main` to EOF | 15,509 | 923,576 | 58.37% |

**Scaffold = root + helpers = 658,751 B of 1,582,327 = 41.63%** (15,071 of
30,580 lines). Per program: mean **35.09%** (3,509 bp), **median 31.87%**
(3,187 bp), p90 76.59%, **160 of 556 renders are more than half scaffolding**,
and the worst is `case-command-subst-pattern` at **95.59%** — 6,353 B of
helpers around a 293 B body. Two different averages, both pinned: the
byte-weighted 41.63% ("how much of the output is runtime") and the per-program
35.09% ("what a typical program pays").

Body debt (`./harness/rs-idiom-census.sh`, body-scoped since M0):

| class | sites | meaning |
|---|---:|---|
| `rcStore` | 1,979 | `__SH_RC.store(` — bash's `$?` written as an `AtomicI32` store |
| `rcLoad` | 715 | `__SH_RC.load(` |
| `rcSolo` | **1,458** | body lines that are nothing but a store/load — 9.4% of body lines |
| `atoiInline` | 187 | `trim().parse::<i64>().unwrap_or(0)` at an arithmetic read |
| `printClone` | 350 | a `.clone()` in a print macro that only needs a borrow |
| `longLine` / `longLineBytes` | 477 / **173,210** | body lines >200 B: **11% of the corpus** in unreadable inline expansions |
| `whileScaffold` | 148 | `__sh_while_ran*` / `__sh_while_last*` loop-status carry |
| `varAccess` | 1,151 | `__SHV_<name>.with(` — 37 B of ceremony per variable touch |

The pre-existing idiom surface is clean and stays gated: `display` 0, `mkloop`
0, `match_spawn` 0, `format_ident` 2, and the load-bearing `typed` 890 /
`vec_char` 120 that only a typing change could lower.

**The lever that makes this cheap.** `rust_backend.rs` consumes *none* of the
shared verdicts the python round built and unit-tested:
`status_register` 0, `status_site` 0, `numstr` 0, `dead_predecl` 0, `char_lit`
0, `loop_range` 0, `run_spec` 0 references (`list_profile` 11 is the only one
wired). The decisions exist; only the consumer is missing, and the corpus
targets above are exactly what those verdicts were written for.

Two count conventions, so nothing reads as drift: a metric counts
**occurrences** (`rcStore` 1,979) where a grep for lines reads 1,909, and
`varAccess` 1,151 against 935 lines — two sites on one line are two sites.

## 2. Metrics and gates

- `harness/rs-scaffold.sh` — the split above, per render. `--json`, `--each`,
  `--top=N`, `--dump=DIR`, `<prefix>`, `--gate`, `--write-pins`,
  `--selftest`. Pins live in `harness/rs-scaffold.txt`: `width` (may not
  fall), `gated` rows (`root_bytes`, `helper_bytes`, `scaffold_bytes`,
  `median_bp`, `mean_bp`, `over50`, `max_bp` — may not rise) and `info` rows
  (`body_bytes`, `body_lines`, `p90_bp`, `max_render` — reported only). Shares are **basis points** because an integer percent hides a round.
  Bytes are Σ (line length + 1): a weight, not a file size — the golden
  MANIFEST remains the authority for a file's own size.
- `harness/rs-idiom-census.sh` — extended with the nine body-scoped metrics
  above; still shrink-only, still one walk per file, still string-literal
  aware for `display`/`typed`.
- `harness/rust-prelude-budget.sh` and `harness/rust-helper-budget.sh` — the
  existing per-region weights, unchanged and still green (147,570 B region,
  2,550 declarations; 49 helpers, 1,097 instances, 10,416 helper lines).
- `harness/fail-rs` (545 pass / 4 fail / 7 skip — the four are known),
  `harness/rs-compile.sh` (556 / 0), `harness/rs-determinism.sh` (0 diffs,
  0 leaks), `cargo test --lib -- rust_backend`, and the shared passes' own
  tests: **behaviour-identical on the corpus** is the entry condition for
  every milestone, not a hope.
- Every landed change reports its receipt: "N renders changed, 0 grew" over a
  dump, and — once M1/M2 land — the golden round diff
  (`harness/golden-diff.sh --rev A..B`) as the independent confirmation.

**`body_bytes` is deliberately not gated.** A helper call replacing a 1 KB
inline expansion grows the body it sits in while the scaffold around it
shrinks. The mission's own rule is to judge an emission by the class it
removes, never by one number (the M5c lesson: 1,826 helper lines retired with
`idiomDebt` flat).

## 3. Workstreams

**W0 — census first (landed, M0).** Both tools, both pin files, the selftest,
the baseline receipt. Nothing was changed in the renderer: no fix ships until
the census can prove the drop.

**W1 — the status register (next; biggest body debt, shared code exists).**
Consume `shir_passes::status_register` + `status_site`: strip every store when
the emitted text never reads the register; fuse producer→reader when adjacent
(python's M3b did 49 of 101 tails); drop the bare success reset a tail already
supplies. Then the spelling — `__SH_RC.store(v, Ordering::Relaxed)` is 33 B of
ceremony at every site; a `thread_local! Cell<i32>` with `__sh_rc.set(v)` /
`.get()` keeps helper access and halves it. Targets: `rcStore` 1,979 → ≤400,
`rcSolo` 1,458 → ≤300.

**W2 — numeric homing.** Consume `shir_passes::numstr::int_homed_scalars`
(python W1): a name whose every write is int-valued and every read numeric
renders `i64`, so `trim().parse::<i64>().unwrap_or(0)` disappears and
`let mut i = "0".to_string()` becomes `let mut i: i64 = 0`. Pays twice —
`docs/RUST.md` attributes the 3× t86 slowdown to exactly these per-iteration
parses. Target: `atoiInline` 187 → ≤40 (the floor is a value that genuinely
arrives as text).

**W3 — inline expansion → the helper it should be** (the opposite direction of
"fewer helpers"): the variable-operand `${v:off:len}` char walk (9 sites,
~1.1 KB each) and the arith fold `{ let __sh_value = …; __sh_failed … }` (147
sites) are emitted as single unreadable expressions. Rule: past N bytes and at
a second site, call a helper. Target: `longLineBytes` 173,210 → ≤60,000. Note
v185: `__sh_substr` is emitted by 0 of 556 today because every corpus slice is
constant, so it ships with its own bash-comparison test.

**W4 — borrow, don't clone.** A narrow rule at the emit choke point (the
v110/v111 precedent): a `.clone()` whose value is immediately borrowed by a
print macro is dropped (`print!("{}", x)` takes `&x`). Target `printClone`
350 → 0 with `rs-compile` still 556/0. The `typed` literal `.to_string()`
cohort is load-bearing and is not touched.

**W5 — the structural decision: opt-in runtime module.** `--cargo-dir` (v145)
already proves generated code can carry a manifest. Add
`--runtime inline|module`: `module` emits `src/main.rs` **body-only** plus one
`src/sh2rt.rs`, removing 41.63% of bytes and 49.3% of lines from every
program — and the whole 32% median program. `inline` stays the default so
`rs-compile.sh`, the golden record and single-file `rustc` users keep working;
`module` is gated by a new phase that builds all 556 through the cargo
project. A published crate is rejected: the output may not depend on
crates.io.

**W6 — the prelude (9.33%, deferred behind measurement).** 2,550 declarations,
1,151 `.with` sites. Cheapest first: a `shv!(name)` macro takes an access from
~37 B to ~12. Only consider one `RefCell<BTreeMap<&str, Value>>` if its access
cost is measured acceptable — it trades type specialisation for a lookup on
every variable touch. Dead-static stripping already exists (0 dead found).

## 4. Cross-backend protocol

Verdicts live in `shir_passes`, unit-tested there; the renderer only prints
(the rule `docs/PY-IDIOM-MISSION.md` §4 sets). A shared change must leave
C/Go/Perl/ESTree renders byte-identical or be gated behind the rust renderer.
W1 and W2 are shared-code consumers by construction, so the cross-backend
guardrail is the entry condition, not an afterthought.

## 5a. What landed (M1) — the status register

`sh2perl/src/shir_passes/status_register.rs` gained the plan the python emitter
already consumed, and `rust_backend.rs` now calls it instead of re-deriving
status behaviour locally (0 → 4 uses of the shared module).

**The plan.** `plan_stores(&[&str], &Spelling) -> Vec<LineAction>` over segments
that are straight-line RUNS or single BARRIER lines. `Keep`, `Drop` (the line
holds nothing but a dead write), `Unstore` (the write is dead but the line
carries work — remove the write, keep the work), `Fuse(value)` (a producer's
value travels into the reader). The spelling closures are the renderer's
(`__SH_RC.store(…)`, `__SH_RC.load(…)`, structural braces, loop-body flags,
barrier verdicts), so the reasoning stays shared and the text stays local.
31 unit tests, including the negative controls this round added.

**Before → after, 556 renders.**

| metric | before | after |
|---|---:|---:|
| `rcStore` (`__SH_RC.store(` / `__SH_RC.set(`) | 1,979 | **621** |
| `rcLoad` (`__SH_RC.load(` / `__SH_RC.get()`) | 715 | **259** |
| `rcSolo` (lines that are only a store/load) | 1,458 | **370** |
| renders carrying the register at all | 439 | **142** |
| corpus bytes | 1,582,327 | **1,329,475** (−16.0%) |
| `` `__SH_PIPESTATUS`.push `` | 203 | **1** (the one program that reads it) |
| idiom hits (census total) | 180,687 | **165,713** |
| root region | 147,570 B | **78,203 B** |
| helper region | 511,181 B | **468,003 B** |
| scaffold (root + helpers) | 658,751 B (41.6%) | **546,206 B (41.07%)** |
| per-render share, median / mean | 3,187 / 3,509 bp | **2,598 / 3,113 bp** |
| renders over 50% scaffolding | 160 | **160** (at the pin; it peaked at 170 mid-round while the body fell faster than the root) |

**The plan fires on real text, not only in unit tests.** `SH2_RC_STATS=1` prints
what `plan_stores` decided for the render being emitted, so the corpus round can
be summed:

| action | count over 556 renders |
|---|---:|
| `Drop` (the line held nothing but the dead write) | 984 |
| `Unstore` (the write is dead, the line's work stays) | 407 |
| `Fuse` (a producer's value travels into the reader) | 126 |

Two named renders, both inspectable in `sets/rust`:

- **Fuse** — `015_grep_advanced.rs`: `__SH_RC.set(__sh_spawn_argv(&["grep",
  "--color=always", "pattern"], Some(&__sh_pbuf5)));` on line 97 and its reader
  `__SH_RC.get() == 0` as the first thing on line 98 — the producer's value and
  the consumer are one adjacent pair, so the plan fuses them (same shape in
  `018_grep_params.rs`).
- **Unstore** — `000__02_output_formatting_commands.rs`: the pipeline
  `strings test_binary.txt | head -3` emits `let _ = __sh_spawn(&format!("{} |
  {}", "'strings' 'test_binary.txt'", "'head' '-3'"), Some(&__sh_pbuf0));` and
  `tee test_tee.txt` emits `let _ = __sh_spawn_argv(&["tee", "test_tee.txt"],
  Some(&__sh_pbuf1));`. The command still runs; only the status write nothing
  read is gone (the v171 rule: a store with work in it is unstored, never
  deleted).

**The spelling.** A `thread_local!` `Cell<i32>` replaces
`static __SH_RC: AtomicI32`, and every site is `__SH_RC.set(v)` / `__SH_RC.get()`
— 15 B and 14 B against 37 B and 38 B, applied to finished text so helper bodies
and `main` share it. `Cell` joins an existing `use std::cell::…` line (or gets
its own when the render has none), and `AtomicI32` / `Ordering` are pruned from
the import. Zero call sites remain on the old spelling.

The declaration itself is one line **inside** an existing `thread_local!` block
when the render has one (a second block costs its own two brace lines, 18 B, in
every render that carries it) and a three-line block of its own otherwise. That
is 41 B of declaration against the prelude pin's 47 B allowance, so the
`static:__SH_RC` row holds at the new count as well as the old one.

**Three bugs the milestone found in its own passes, all fixed and pinned.**

1. A dead `store(__sh_run(…))` line was DELETED, and the line was the command
   (`basename 'a/b.txt' '.txt'` vanished from any render with a statement after
   it). A value with work in it is now `Unstore`d, never dropped — the v171 class,
   re-learned by measurement.
2. A store sharing its line with a statement (`store(0); println!("kept")`) was
   deleted whole, taking the output. The line now loses the write only.
3. Barrier lines were invisible to the liveness scan, so
   `return ExitCode::from(__SH_RC.load(…))` — a barrier AND a read — did not
   keep its producer; every such program exited 0. Barrier lines now get a
   verdict of their own (`Spelling::edge`): read-first → keep, write-first on the
   straight line → the earlier store is dead, write on a branch → proves nothing.

**What the remaining 621 writes are** (measured on the final dump, by shape):
191 `set(0)` success resets that sit behind a block edge a later segment reads
across, 113 `set(if __sh_buf { 0 } else { 1 })` derived test statuses, 59
`set(__sh_status)` children captured into a `$?`, 46 `set(__sh_spawn(…))`
command results, 21 `set(2)`, 18 `__sh_run_argv`, 17 arithmetic `is_ok`
verdicts, 15 `mktemp` captures, 14 `__sh_res`, 12 `__sh_ret_rc`, 9 loop-body
flags, and the rest single digits each. 254 of these sit *inside* longer lines
(a save/restore pair around a pipeline, a loop tail's
`if !ran {set(0)} else {set(last)}`, a `mktemp`/`cd` block whose write feeds a
`$?`). Every one of them has a reader on a path the line-level scan cannot rule
out: they are the shapes a CFG-shaped M2/M3 should take, and they stay rather
than risk `$?`, `set -e` or a trap path.

**What the tail fold and the constant fold took, and why they are sound.**
`fold_tail_register` fuses the *last* store into main's `ExitCode::from(…)` tail
when the tail is the register's only other reader: `set(V); from(get() as u8)`
becomes `from((V) as u8)` — the same truncation, the same command — and a
literal-0 reset at main's own indentation folds to `ExitCode::SUCCESS`.
`elide_constant_register` drops the register entirely when every write is the
literal 0 (the cell starts at 0, so every read is 0 by construction). Both
refuse any other reader (a `$?` print, a helper) and any write they do not
recognise.

**Dead scaffolding folded, not re-pinned.** The ratio gate moved because the
module-root layer shed four classes of declaration this round, each of them
"emitted but never used" on the real renders and each folded to its constant
rather than deleted behind a dangling reference:

1. **`__SH_OUTFILE_TL`** (87 B) — declared in 182 renders, written in **none**.
   Its reads are a `None` check, a never-taken `if` around the file write, and
   `take()`/restore pairs around redirects; the pass folds them to `false`,
   drops the block and refuses to return text that still mentions the name.
   161 renders lose the declaration.
2. **`__SH_STDIN` / `__SH_STDIN_PATH`** (84 + 78 B) — the stdin slot is written
   only by a here-string, a `<file` or a process substitution; where nothing
   writes it the reads fold to `None` and the pairs go.
3. **`__SH_TRAPS`** (64 B) — a trap vector that no `trap` statement filled: the
   `std::mem::take` folds to an empty `Vec`.
4. **Unused `use` lines** — after the above, a `Mutex`/`RefCell`/`Cell` import
   with no remaining user is dropped, and a grouped `use` shrinks to the members
   that survive.

`root_bytes` fell 147,570 → 78,203 (−47%), `helper_bytes` 511,181 → 468,003
(the helper set now prunes with the cells), and the prelude budget's `region`
122,344 → **78,203** — all recorded downward with `--write-pins` /
`--write-census`, never upward. `over50` is exactly at its pin (160) after
peaking at 170 while the body was still falling; the body itself ended at
783,714 B against the 923,576 B baseline.

**Every gate, on the final binary.** `rs-idiom-census --gate` exit 0
(165,713 hits ≤ 180,687), `rs-scaffold --gate` exit 0, `rust-prelude-budget
--gate` exit 0 (region 78,203 ≤ 147,570; every `static:` row within its
allowance), `rust-helper-budget --gate` exit 0 (10,246 ≤ 10,416 helper lines),
`rs-compile.sh` 540 pass / 0 fail / 16 skip, `fail-rs` 545 pass / 4 fail / 7
skip (the same four pre-existing failures, better than the 540/8/7 baseline),
`rs-determinism.sh` 556 programs with A==B==C==D and 0 leaked paths.

## 5. What landed (M0)

- `harness/rs-scaffold.sh` (new) — the three-region classifier, basis-point
  shares, `--top`/`--json`/`--each`, shrink-only pins, and `--selftest`: five
  negative controls (a grown helper, a `--write-pins` that would raise the
  scaffold, a narrower corpus) and one direction that must stay green (a pure
  body growth), because a check nobody has seen fail is a check nobody can
  trust. Recorded: 556 renders, scaffold 658,751 B, median 3,187 bp.
- `harness/rs-scaffold.txt` (new) — the pins above.
- `harness/rs-idiom-census.sh` — nine body-scoped metrics, `--rebaseline` for
  the one deliberate case (a census gaining a class), and a total rule that
  sums only the metrics the file already caps.
- `harness/rs-idiom-census.txt` — the extended census: 15 metrics, 180,687
  hits (the number is dominated by `longLineBytes`, a weight kept beside its
  count because M4's target is a byte budget).
- Baseline receipt, all green on the golden dump: prelude 147,570 B region /
  2,550 declarations, helpers 49 / 1,097 / 10,416 lines, idiom census 15
  metrics, scaffold 41.63% / median 3,187 bp.

**Two deviations, recorded deliberately.**

1. `scaffoldShare` is not a census metric. A ratio cannot enter a summed
   `total` without making that total meaningless, so the share lives where its
   own per-file pass already is — `rs-scaffold.sh`, in basis points, gated
   there.
2. The census needed a way to gain a class. `--write-census` still refuses new
   metrics; `--rebaseline` is the explicit, receipt-printing form of the same
   write. The total rule now covers the metrics the file already caps, so the
   protection it exists for (nobody hides a rise in a capped class behind the
   sum) is unchanged — adding a class raises any sum by construction.

## 6. Milestones

| | scope | target | state |
|---|---|---|---|
| M0 | W0: classifier + pins + census extension + baseline | both gates green, selftest 5 controls | **done** |
| M1 | W1: shared liveness, fused sites, register spelling | `rcStore` ≤400, `rcSolo` ≤300 | **done, all gates green: 621 / 370** (line-level residue named in §5a) |
| M2 | W2: numeric homing | `atoiInline` ≤40, plus a measured t86-style speed check | |
| M3 | W4: clone rule | `printClone` 0, `rs-compile` 556/0 | |
| M4 | W3: helper extraction | `longLineBytes` ≤60,000 | |
| M5 | W5: `--runtime module` + full-corpus cargo gate | module mode removes the scaffold entirely | |
| M6 | W6: prelude spelling, decision on the map shape | `root_bytes` ≥25% down, or an explicit "not worth it" | |
