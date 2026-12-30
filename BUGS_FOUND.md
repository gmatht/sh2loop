# Bugs found by the Verus and Isabelle proofs

Every entry below is a defect in shipped-or-staged IR code that a proof
effort exposed, with the file that machine-checks it and the fix status.
Mutants and negative controls (deliberately broken copies that must go
red) are the anti-vacuity story, not bugs — they are listed in VERUS.md
§(b).3 and omitted here. So are *near-finds*: model-level unsound tables
the source already guarded against (P4's `v[f]=5`-for-undefined-`f`
class), harness-pattern tightenings, and concurrent workers' transient
breakage. This file is only about defects in the product.

## Confirmed product bugs (open)

_None open._ (Both entries in the fixed list below were still marked
UNFIXED when this header said "none"; #7 and #11a were repaired on
2026-11-20, each with a failing-first regression test. The header is now
consistent with the entries.)

One open item, and it is latent: it is a *review finding about the
proof model*, not a defect reachable in any shipped program today
(no shell lowering or transform constructs the shape that would
expose it).

The mission-critical product bug the proofs were asked to find — the
0-trip hoist (entry 7, the `n >= 1` proviso class) — was found, and
it is **fixed and proved**. Not open.

**Checked 2026-11-23, the `test_lowering` statement-level proof: no defect
found in the pass.** The mission's "proviso the code does not guarantee"
class (entry 7's `n >= 1`) was the thing to look for, and the defect was in
the PROOF, not the pass: `test_lowering_stmt.rs` had stated the guard as the
strictly stronger "no `$?` read anywhere in the arms", so its theorem covered
only a subset of the pass's real firings. The pass was left alone; the model
now states the shipped `lastexit_scan_top_read` (arm-head rule) and the new
arm is witnessed in-module (`read_after_writer_in_the_arm_still_lowers`, MAPPED
and executed by the coverage sync). Measured before rewriting: 0 of 555
example files sit in the old/new gap, and the corpus lowers unchanged.

**Review finding (latent — cannot enter a program today):
`ir_stmt_reads_status(DoWhile)` inspects only `cond`, never `body`.**
A do-while runs its body BEFORE the test, so `do { echo "$?"; } while …`
observes the enclosing condition's status — but the liveness scan reports
"no read", so `test_lowering` would lower the ENCLOSING condition and change
what the body prints. Failing case, IR level:

```
If { cond: Test(true),
     then_b: [ DoWhile { body: [ Run(ReadQ) ], cond: … } ] }   // els_b empty
```

source arm prints `0` (the `test` call's status), lowered arm prints the
entry status. **Why it is not a shipped-path bug:** no shell lowering and no
transform in `src/` CONSTRUCTS `IrStmt::DoWhile` — every reference in
`src/parser/` and `src/transforms/` (and the backends) is a match arm — so
the shape is unreachable until a producer lands. Recorded rather than patched
so this pass stays behaviour-neutral; the fix when one is wanted is
`reads_stmt(DoWhile) => reads(cond) || reads(body)` plus the model arm, and
the `until` path (test first) must NOT be mapped onto this node.

Two residuals are recorded here rather than closed:

- **Entry 12's definition-scoped dispatch** — a call placed BETWEEN two
  definitions of the same name still dispatches to the last definition. It
  is a precision loss on a shape the corpus does not contain, and the
  transform already refuses the capture form; the fix and its scope are in
  the entry below.
- **The MIMEcroft GPU site** — `bash-O4 --check bash-o4/MIMEcroft_fb.sh`
  reports `GPU_SITES=0` (evidence in `docs/GENERAL-GPU-LIFT.md` §5). The
  general lift is delivered on the contract witnesses; MIMEcroft's own
  draw path is the route still to take, not a done item.

## Confirmed product bugs (fixed)

### 14. `return N` printed the status as text when the call is not captured
**Found by:** unblocking `tests/c_fn_multi_call.rs`. Its link line was
`-lm` only, so four cases died at LINK time (`undefined reference to
__gmpz_init_set_str`) and never compared stdout. With `-lgmp` added, two
of them compare — and fail:

```text
script: setg() { G=42; return 0; }
        use() { echo "[$G]"; }
        f() { setg; use; setg; use; }
        f
bash: "[42]\n[42]\n"
C:    "0\n[42]\n0\n[42]\n"
```

**Defect:** the C renderer emits the function's `return 0` as a trailing
value ECHO, so a discarded call writes the status to stdout:

```c
static inline void setg(void) {
    G = 42;
    char *_rv0 = ("0");
    { _sh_rc = (int)atoll(_rv0); if (!_sh_noecho) printf("%s\n", (char*)(_rv0)); }
    return;
}
```

bash's `return 0` sets `$?` and prints NOTHING; the value-echo convention
is only legitimate for a captured value. The IR did not distinguish the
two: `transforms/echo_return.rs` turns a trailing `echo V` into
`Return(Some(V))` (estree has the same shape via `shir.rs:40889`), while a
status-only `return N` arrives as the same node, so the renderer could not
tell them apart.

**Fix (2026-11-22) — the producer names its own value tails.**
`echo_return::transform` records every function whose body it rewrote
(`VALUE_TAIL_FNS`: that `Return(Some(v))` IS the original `echo V`, so a
`$(f)` capture must be able to read it on stdout) and the C renderer
consumes the record once per program (`c_backend.rs` `value_tail_fns`,
taken in `shir_to_c`). `IrStmt::Return(Some(v))` in a function now renders:

- **recorded value tail** — unchanged: `char *_rvN = (v);` then
  `_sh_rc = (int)atoll(_rvN); if (!_sh_noecho) printf("%s\n", ...);`
  (a capture reads the value; a statement/condition caller stays silent);
- **any other `return N`** (bash's status return) —
  `_sh_rc = (int)(N);` and **no stdout**.

The record is an `Option`: `None` means this program never ran the
transform (a pre-transformed JSON ingress), where the historical reading is
kept rather than guessed. Measured after the fix:

```text
setg() { G=42; return 0; }; use() { echo "[$G]"; }; f() { setg; use; setg; use; }
bash: "[42]\n[42]\n"   C: "[42]\n[42]\n"        (was C: "0\n[42]\n0\n[42]\n")
f() { echo 42; }; echo "[$(f)]"; f
bash: "[42]\n42"       C: "[42]\n42"           (value tail still echoes)
```

**Status:** FIXED. `tests/c_fn_multi_call.rs` 17 passed / 0 failed (the two
cases that encoded the defect stay, unrenamed), `tests/c_fn_redefinition.rs`
4/4, `harness/c-gate-run.sh` 483 PASS / 555 with unchanged buckets
(57 compile, 7 skip, 4 stdout, 3 stub, 1 rc).

### 13. `fold_bin_op`: the `/` arm lost its `i64::MIN / -1` refusal
**Found by:** the proof pipeline's own tie to the source —
`harness/verus-sync-foldarith.sh --check` refused to regenerate the model
("shipped `fold_bin_op` lost its div arm (zero divisor AND MIN / -1
refusal): expected `/" if b != 0 && !(a == i64::MIN && b == -1)` … the
proved refusal arms no longer match the running table"), and the pinned
unit test `ir::tests::literal_binop_error_shapes_are_not_folded` panicked
at `a / b` ("attempt to divide with overflow") rather than refusing.
**Defect:** an uncommitted edit in the working tree had simplified the
`/` arm to `if b != 0` while the `%` arm kept
`!(a == i64::MIN && b == -1)`. `i64::MIN / -1` overflows, so a literal
match would PANIC the transpiler where the proved behaviour is to keep
the shape and let the runtime report bash's error — the exact
`REFUSE > GUESS` contract the model states.
**Fix:** FIXED (restored to the proved shape, 2026-11-22). Both guards
are back and both checks are green: `verus-sync-foldarith.sh --check`
`clean (442 lines)`, `verus-sync-pass05.sh --check` `clean (213 lines)`,
and the unit test above passes. No model or test was weakened to reach
this: the extractor's expected line is the proof's claim, and the test
predates the drift.

### 12. `direct_calls` entry 11a's OTHER owner: the C renderer emitted one
function per definition
**Found by:** the same modelling session as 11a.
**Defect:** `emit_function` (`c_backend.rs:19828`) emitted one
`static void NAME(void)` per `IrStmt::Function`, and `_sh_call_fn(NAME, …)`
addresses the name, so a program that redefines a function did not compile
(`gcc`: `redefinition of 'sq'`) although bash runs it. The transform half of
11a is now fixed (a redefined capture is refused), which means such a capture
keeps the subprocess `Capture` form in the C path — but a *plain* call to a
redefined function still reached the renderer and still failed to build.
**Fix:** FIXED (C renderer, 2026-11-22). bash's live definition is the most
recent one, so `shir_to_c` now emits the LAST definition under the plain
name and marks the superseded bodies `#if 0`-inert. The entry's own probe
(`sq() { echo 3; }; sq() { echo 4; }; v=$(sq); echo "v=$v"`) now builds and
prints `v=4`, byte-identical to bash, instead of the recorded
`redefinition of 'sq'` build failure. INERT rather than skipped is the point:
the superseded bodies still run their codegen (site/capture helpers, runtime
flags), and the new branch only fires for `count > 1`, so the emitted C of
any one-definition program is unchanged — which is also why no before/after
frame compare is owed here. Regression test `tests/c_fn_redefinition.rs`
(4 cases, differential against bash: capture, plain call, three definitions
with a parameter, and a single-definition control).
**Residual, stated:** a call BETWEEN two definitions still reaches the final
body where bash reaches the earlier one; definition-scoped dispatch (unique
symbols plus a per-statement binding) is the remaining work and would want
its own before/after frame compare.

### 1. `redundant_store_elim`: `expr_pure` claims `Arith(_) => true`
**Found by:** modelling `dead_store_elim` in Verus (`dead_store_elim.rs`,
45 obligations) — its `arith_pure` correctly rejects `Assign`/`IncDec`
while the sibling pass's `expr_pure` did not.
**Defect:** an arithmetic RHS with side effects (`x=5; y=$((x=1)); …`)
was judged pure, so the store could be purged across a write.
**Fix:** corrected the predicate; failing-first regression test added;
proved in the same effort (`redundant_store_elim.rs`, 53 obligations,
fix-mutant red). Branch `verus-rse`, on GitHub, unmerged pending the
`Ext`-WIP rebase.

### 2. `redundant_store_elim`: `stmt_reads` ignores target indices on `Assign`
**Found by:** same Verus modelling session as (1).
**Defect:** `x=5; arr[x]=1; x=6` dropped the live store `x=5` — the read
of `x` through the index was invisible to the census.
**Fix:** same as (1) — corrected, regression-tested, proved.

### 3. `redundant_store_elim`: `$name`-in-`Str` blind spot
**Found by:** the same effort, third hole discovered during the work.
**Defect:** a `$name` reference inside a `Str` node was not counted as a
read, so a store feeding only a string-embedded expansion could be purged.
**Fix:** same as (1) — corrected, regression-tested, proved.

### 4. `i32_provable`: leaf-only bound accepted `2^29 * 2^29 * 2^29` as I32
**Found by:** Isabelle (`proofs/I32Provable/I32Provable.thy`) — the first
proof attempt failed on the false positive and the failure is recorded,
not papered over.
**Defect:** the estimator checked literals (`|n| < 2^30`) and operators
(`+ - *` only) but never composed the bound, marking a value-2^87
compound as I32. The manifest's invariant line had claimed "the estimate
is monotone, so a false positive is impossible by construction" — no
estimate existed to be monotone.
**Fix:** `arith_abs_bound` now composes a per-node bound and refuses as
soon as it would leave i32; the 2^87 counterexample stays in the theory
file next to the soundness theorem. (The deprecated interval estimator
`arith_bounds` that the two Verus i32 models cover never landed in `src/`
— superseded, not fixed.)

### 5. BigInt-range analysis: three soundness gaps in the pre-fix pass
**Found by:** Isabelle (`proofs/BigIntRange/BigIntRange.thy` — `v0_range`
reproduces the pre-fix arms verbatim, `v0_not_sound` is the
machine-checked counterexample set).
**Defects:** (1) `%` took min/max of the four interval corners — false
for floor-mod, whose value set the corners miss; (2) `//` took corner
min/max without refusing divisor ranges straddling 0, where floor-div
jumps at the pole; (3) `Cast` ignored float-typed casts, whose value
the pipeline cannot read as an integer.
**Fix:** corner loops replaced/refusals added; `bigint_range_sound` is
the fixed pass's obligation, checked green.

### 6. `text_ops` wc lowering: `length + 1` counted lines
**Found by:** Isabelle (`sh2perl/docs/fm/TextOps/ShIR_TextOps_Base.thy`).
**Defect:** the pre-fix emission counted `length(text) + 1` where bash
counts newlines (`strlen_plus_one_is_not_line_count`, with the general
`line_count_is_not_length_plus_one` behind it).
**Fix:** the line arm is the newline count; `lowered_wc_sound` is the
checked obligation, the pre-fix emission stays in-file as a refuted
statement.

### 7. `hoist_loop_invariants`: 0-trip loops hoist unconditionally
**Found by:** modelling `hoist_loop_invariants` in Verus
(`hoist_loop_invariants.rs`, 22 obligations) — the whole-loop
induction failed at n = 0, and the failure is real, not a model
artifact.
**Defect:** the transform hoists the leading invariant run before the
loop with no trip-count guard, but at 0 trips the original runs
nothing while the hoisted prologue runs: `while false; do y = 5;
done` leaves `y` unbound under bash and assigns `y = 5` after the
transform (verified live against the transform: it reports changed
and emits the hoisted Assign plus an empty loop). Any live-after read
of the hoisted var diverges on a 0-trip loop.
**Fix — LANDED 2026-11-20.** `split_loop` now calls a new
`runs_at_least_once` gate and refuses every loop whose trip count is not
statically >= 1: a `while` with a constant truthy condition, a `for` over
an inclusive `Range` with `start <= end`, or a `for` over a non-empty
literal word list. Everything else keeps its old shape (no prologue). New
tests `refuses_zero_trip_while` and `refuses_empty_range_for` fail before
the fix and pass after it; `hoists_invariant_from_body` now uses `while 1`
(the guard's accepted shape). The model was extended in the same effort:
`LoopKind`/`trips`/`runs_at_least_once` mirror the gate,
`guard_gives_a_trip` proves the guard implies `n >= 1`, and
`hoist_sound_gated` is the theorem for the shipped rule; the old
`pin_zero_trip_diverges` stays as the refutation of the UNGUARDED rule
(the reason a guard, rather than a stronger claim, is the fix). 30
obligations, gate-registered.

**Fix (incoming branch's account — the guarded-prologue form):** FIXED
(transform `hoist_loop_invariants`). The prologue is now
emitted under the loop's own entry test — `if <cond>; then <run>; fi`
before the loop — so it runs exactly when the body runs. Duplicating a
condition is only faithful when it cannot do anything but read, so a
`While` hoists only under a side-effect-free cond (`guard_cond_pure`:
`test`/`arith`/reads/literals; a call or command refuses the hoist), and
a `For` hoists only over a statically non-empty `Range` (`start < end`),
refusing any other iterable (it may be empty and has no re-evaluable
test). Model updated: `run_hoisted` is the guarded emission and the
whole-loop theorem carries no n >= 1 proviso; `hoist_sound_all` proves
the two runs agree at EVERY trip count; `run_hoisted_unguarded` +
`pin_zero_trip_diverges` keep the pre-fix emission as the negative
control, and `pin_guarded_zero_trip_agrees` is its positive twin
(25 verified). Failing-first unit tests added:
`zero_trip_loop_never_runs_the_prologue`,
`refuses_to_duplicate_an_effectful_loop_condition`,
`refuses_empty_foreach_range`.

### 11. `string_accumulator`: `expr_read_walk`/`read_walk` miss `Arith` (and other) reads
**Found by:** Tier-1 adjudication of the 11 parked transforms (2026-10-29) —
in-process probe via `ast_to_ir_raw` + direct transform call, no new
Isabelle session (deprioritized with measurements; the load-bearing
claims here are Tier-3).
**Defect:** the verdict's read-side walkers end in `_ => {}` catch-alls
with no `IrExpr::Arith` arm (`ArithAst::Var` reads invisible), and
`read_walk` has no `Redirect`/`Block`/`Pipeline`/`DeclareArray`/
`Function`/etc. arms. Witness (live, measured):
`tsv=""; i=0; while [ $i -lt 3 ]; do tsv="$tsv$x"; n=$(( tsv + 0 ));
i=$(( i + 1 )); done; echo "$tsv"` still yields
`Accumulator { var: "tsv", … }` from both `acc_vars_tree` and the cached
`accumulators()` verdict; the D-control (same program minus the arith
read) also fires, so the arith read is proven invisible to the walk.
**Contained at the time (why the fix waited for the transform owner):**
(a) the js/estree `lower()` never runs end-to-end on the shell-source
CLI path — the CLI renders estree from target-unset cached A1 via
`shell_to_shir`, and `ingress_normalize` never calls
`string_accumulator::lower` (measured: ESTREE DIFF on the D-control via
the direct render path only; the arith witness shows none, and on
`bash-o4/MIMEcroft_fb.sh` `--target estree` is byte-identical with the
pass on and off, 0 `__acc_` marks);
(b) for the witness, the C consumer refuses via independent gates
(`escape_classes` Store/Local + 10 further vetoes; `SH2_DBG_ACC`
measured 0 tracked).
**Reach is larger than the corpus count suggests** (measured 2026-10-30):
the C consumer does NOT use the top-level `accumulators()` verdict — it
calls `acc_vars_tree` on `prog.stmts` and every `sub.body`
(`c_backend.rs:9837`), a *tree* walk, and on `MIMEcroft_fb.sh` that
tracks four accumulators (`tup_bp`, `tup_gp`, `blk_p`, `tup_rp`, 15
`_alen_` mirror sites), zero of which the top-level verdict reports. So
the walker this bug is in is on a live, non-corpus code path; corpus
`examples/` impact is 1/563 (`tsv-string-accumulate-loop.sh`), whose
body has no mid-loop exotic reads, and MIMEcroft escapes only because
its four accumulators have no `$(( ))` self-read (`tup_n=$((tup_n+1))`
is a different var; `lt_payload="$lt_payload …"` is refused by
`self_append_vars`, not proved safe).
**Fix — LANDED on main (2026-11-09).** Re-landed by hand from branch `pir-acc-walk`
on `12b304ddf` (the analysis version the bug reproduces in; main's later
work adds `acc_vars_tree`/`lower` on top and could not be replayed around
because it is uncommitted): `arith_read_walk` + the missing `IrExpr` arms +
a carrier-complete `read_walk` (no wildcard) + a recursive
`self_append_vars` that treats `continue` as a non-write surface. 11 module
tests green on the re-landed tree; failing-first re-verified by restoring
`IrExpr::Arith(_) => {}` (`an_arith_read_of_the_accumulator_refuses_the_
verdict` and
`refuses_mid_loop_read` red (9 passed, 2 failed) while the no-arith
control stays green). The offer, with the re-land
recipe, is filed at
`core-requests/done/string-accumulator-walk-20261030-120000.md`.
**Extended on re-land:** the tree had grown carriers the patch left open, so
`read_walk` also walks `Try`'s `excepts`/`else_body`/`finally_body` (each
`match_expr` included) and every `Select` clause's `ch`/`value`/`body`.
**Proof:** `proofs/StringAccumulator` (18 lemmas, checked) — the walk, the
pre-fix twin, and `the_fix_is_load_bearing`; the manifest's own claim
(`proof/Claim.thy`) re-checks the core of it from source and is gate-green
in `harness/transform-proofs.sh` (7 checked-and-built).

### 11a. `direct_calls`: the header's "refuse on redefinition" rule was absent (and the C renderer could not emit redefinitions at all)
**Found by:** modelling `direct_calls` in Verus (`direct_calls.rs`, 19
obligations) — the obligation needed a "no later definition of this
name" premise, and reading `transform()` to justify it showed the rule
the header claims is not implemented.
**Defect (a), core:** the module doc says the lift fires only when "the
function is never redefined after this capture site (a second
`Function { name }` definition later = refuse)". The code builds
`fns` from every `Function` statement in order and resolves with
`fns.iter().find(|(n, _)| n == func)` — FIRST definition wins, with no
count and no scope. Measured on `sq() { echo 3; }; sq() { echo 4; };
v=$(sq); echo "v=$v"`: bash prints `v=4` (a later definition replaces
an earlier one), and `--target perl` renders `$v = sq();` against
`sub sq { … 3 … } sub sq { … 4 … }`, which perl resolves to the LAST
`sub` — so perl agrees with bash by accident, not because the
transform kept the exec. Fidelity for `Capture`-of-a-redefined-function
is held by the perl renderer, not by the pass.
**Defect (b), C renderer:** the C lowering of the same input is not
merely mis-ordered — it does not compile. `emit_function`
(`c_backend.rs:17742`) emits `static void sq(void) { … }` once per
`Function` statement, and `_sh_call_fn(sq, …)` addresses the name, so a
redefinition is `error: redefinition of 'sq'` (measured:
`cc` on the three-definition probe `/tmp/fndef3.sh` fails with exactly
that, while bash prints `3`). `collect_eval_fn_defs`'s
"already-defined names win" (`c_backend.rs:40848`) covers only the
eval-hoist path — the `Function` statement path has no such gate. The
same shape makes the `Capture { expr: Call }` arm `direct_calls`
produces (`_sh_call_fn(sq, …)`) name-resolved rather than
definition-resolved, so `v=$(sq)` after a redefinition captures
whichever definition the C name ends up bound to.
**Fix — transform side LANDED 2026-11-20.** `transform()` counts the
`Function` statements per name and drops every name defined more than
once from the lookup table, so a capture of a redefined function keeps
its subprocess spelling (the model's `no_later_def`/count conjunct is
now the implementation). Tests `rewrites_capture_of_a_single_definition`
(green before and after) and `refuses_capture_of_a_redefined_function`
(fails before the fix) pin both directions; the model's
`pin_redefined_kept` is now backed by an executed source test.

**Fix — C renderer side LANDED 2026-11-20.** `collect_fn_defs` now keeps
ONE definition per name, carrying the LAST body: bash replaces the
binding when a function is redefined, so `sq(){echo 3;}; sq(){echo 4;};
v=$(sq)` prints 4, and the renderer now emits a single
`static void sq(void)` with body 4 instead of two bodies `cc` refuses
(`error: redefinition of 'sq'`). A call made BEFORE the redefinition
resolves to the final body — the same limitation the perl renderer has
(`sub sq` twice: perl installs the last one), and keeping both is not an
option in C. Regression test
`a_redefined_function_is_emitted_once_with_its_last_body`
(c_backend.rs) pins one definition, the last body, and that unrelated
functions are untouched; it failed before the fix (two definitions).
With the transform-side refusal above, a `$(sq)` capture of a redefined
name also stays on the runtime path, so the two halves now agree.


**Fix (incoming branch's original finding, kept for the record):** (a)
FIXED (transform). `is_defined_pure_function` now counts
every `Function` statement with the name and refuses when there is more
than one, which is the model's `no_later_def` conjunct and an order-free
superset of the header's "never redefined after this capture site".
Failing-first test `refuses_a_redefined_function` (and
`resolves_a_single_definition` for the unchanged single-definition
lift). (b) OPEN — tracked as its own entry, 12, because it is a
renderer defect that outlives the transform fix.

## Proof coverage vs testing (not a defect list — the honesty note)

**Proved.** `test_lowering` at statement level (`proofs/verus/test_lowering_stmt.rs`,
58 verified, gated): for every rewrite site the pass has — `If`/`elsif`,
`While`, `DoWhile`, `ForInit`, and statement-position `[[ … ]] && cmd` /
`|| cmd` chains — exchanging the runtime `test` call for the typed boolean
preserves BOTH the exit status and the print trace, from any entry status, at
every fuel bound, under these stated `$?`/branch hypotheses: a `test` call is
silent and writes 0/1; the lowered boolean is silent and writes nothing; an
`if` reports the taken branch's last status (0 when none is taken); a
`while`/`do-while`/`for` reports the last BODY status (0 when the body never
runs); a statement chain reports its VALUE's status (1 for a short-circuited
`&&`, 0 for a satisfied `||`) on both faces — and that seed is what all three
emitters actually generate: perl `control_chain_to_perl` writes
`$main_exit_code = $CHILD_ERROR = $__sh_ok ? 0 : 1`; C's statement-position
And/Or arm emits `{ if ((l)) { _sh_rc = 0; … } else { _sh_rc = 1; } }` (Or
swaps which arm runs the rhs); estree records
`(sh2._g = t, sh2.lastExit = sh2._g ? 0 : 1, sh2._g)` in `native_test_statused`
and the chain links only re-record that same value (`is_status_record_seq`).
`harness/verus-sync-coverage.sh` pins each emitter's seed text, so a renderer
change fails the gate rather than quietly falsifying the rule; and a `$?` read
observes the incoming status. The transform's own guards supply the premises: the
condition's status must be provably unread (modelled as the stronger "no `$?`
read anywhere in the arms") and no operand in a statement chain may read `$?`.
The unguarded rewrite is REFUTED in the same file (`pin_guard_is_load_bearing`).

**Still only tested, not proved.** Guard 2 (self-recursion): the pass refuses
when the enclosing function is the target primitive; that refusal is exercised
by the unit suite and is conservative (refusing only shrinks the firing set),
but no theorem states it. Guard 3 (`nocasematch`): the whole-program probe that
keeps the string-shape arms on the runtime test path is unit-tested only.
`For`/`ForIn` carry no test condition, so there is nothing to exchange; the
`until` flag is an orthogonal negation applied identically to both faces. The
map from test TEXT to boolean (the leaf table: glob affixes, `-n`/`-z`,
numeric compares, string `==`) is the separate per-leaf model
(`test_lowering.rs`, 25 verified), not this one. Pass 0.5 is proved over a GATE-REGENERATED TRANSCRIPTION, not over the running
text: `fold_arith_ast` is emitted from `src/ir.rs` by
`harness/verus-sync-foldarith.sh` and byte-checked every gate run, while
`fold_bin_op`, `fold_un_op` and `pow_wrapping` remain hand models in
`optimize_pass05.rs` (their `wrapping_*` i64 tables and `pow_wrapping`'s
`while` loop are not transcribable to spec). A `verus!` module compiled by the
normal build is unavailable here — measured: no Verus dependency in
`Cargo.toml`, and plain `rustc` rejects `verus!`/`vstd`; see VERUS.md §(b).4.
The verifier's own model of
"dead status" is conservative: it assumes no `$?` read in the arms, while the
shipped scan also admits a read after an arm's own status writer.
### 12. `lifetime`: access walk shrank spans when positions were visited out of order
**Found by:** the walk-level Verus model of the shipped span/escape walk
(`proofs/verus/lifetime.rs`, 73 obligations) — the span-coverage invariant
failed for a program whose later-walked nested expression carried a lower
position, and the failure was real.
**Defect:** `access` recorded `first` with `entry(..).or_insert(pos)` (so a
later touch could not lower it) and overwrote `last = pos` (so a later
touch with a smaller position shrank the end), while the walk does not visit
positions in increasing order (elsif conditions, `ForInit` conditions,
redirect targets, and an `Arrow` body before its enclosing operand).
Witness: the CLI on `v=$1; if [ -n "$v" ]; then echo "$v"; elif [ -n "$v" ];
then echo y; fi` reported `v` span `[1, 2]` although statement position 3
reads `v`. A span that misses a read lets the C fixed-buffer transform size
or bound a buffer too small.
**Fix:** `access` now takes min/max at every touch; the
`first.entry(...).or_insert(0)` side effect was removed from
`mark_vars_escape`/`mark_stmt_vars_escape`/`mark_arith_vars_escape`. Two
regression tests added: `if_elsif_span_is_not_shrunk` and
`arrow_body_after_expr_span` (14 unit tests pass). The walk-level proof
`lifetime_walk_sound` establishes every access is covered by its span and
every escaping/retained variable is marked; `pre_fix_span_misses_the_elsif_read`
keeps the old overwrite as a refuted witness. Gate-registered
(`lifetime.rs:73:40`), sync manifest regenerated, mutant `escape_or_to_and`
measured red 69v/4e.


## Guard-load-bearing refutations (the code was already right; the proofs
show exactly which guard carries the soundness)

### 8. `arith_identity`: `x - x → 0` needs `no_err x`
**File:** `proofs/ArithIdentity/ArithIdentity.thy` (`no_err_guard_needed_for_sub_self`).
With an error-raising `x` (`(1/0) - (1/0)`) the original is `None` and
the rewritten `0` is `Some 0` — the fold would swallow the error. The
guard is what makes the shipped rewrite sound.

### 9. `arith_identity`: `x * 0 → 0` needs `no_err x`
**File:** same (`no_err_guard_needed_for_mul_zero`). `(1/0) * 0` is
`None`; the fold would give `Some 0`. Module's own example.

### 10. `arith_identity`: `0 / x` needs `n > 0`
**File:** same (`positive_divisor_guard_needed`). `0 / 0` is `None` —
the regression the module header records as FIXED.

## Non-bugs recorded for honesty

- **11a(b) residual, measured: a call BEFORE a redefinition.** The C
  renderer now emits one body per name (the last), which is what bash
  uses for every call after the redefinition. A call made *between* the
  two definitions still resolves to the final body, because a hoisted
  file-scope function has no program position. Measured:
  `sq(){ echo 1; }; sq; sq(){ echo 2; }; sq` prints `1` then `2` in
  bash and `2` then `2` in C — the same limitation the perl renderer has
  (`sub sq` twice installs the last body for every call). Not a new
  defect: before the fix the program did not compile at all. Fixing it
  needs per-definition mangling plus call-site resolution (and dynamic
  `$f` calls defeat any static answer), so it is recorded, not guessed
  at. No corpus example defines a function twice (checked over
  `sh2perl/examples/*.sh`), so the corpus gate is unaffected.
- **`for_recovery` + `counted_arith_forinit` + `counted_while_forinit`:**
  green Isabelle proof over a path unreachable for shell input (the
  parser wraps operands in `Arith`). True theorem, dead contract —
  deliberately listed as deprioritized, not as bugs.
- **`slice_identity` / `affix_strip_fold` zeros:** verified as correct
  refusals (non-identity shapes, target-gated offers), not defects.
- **`str_chop_cursor`:** proved (`str_chop_cursor.rs`, 17 obligations)
  this session — the non-bug line above is superseded; the firing
  witness (MIMEcroft per-pixel rasterizer, measured 28% self-time)
  is in the transform header.
- **P4 consistency conjuncts / P6 mutants / coverage-checker patterns:**
  proof-design and harness findings, sources already safe.

## Parked-transform firing census (the denominator for "is proving it worth it")

Measured 2026-10-30 over `sh2perl/examples/*.sh` (563 files) — in-process
`ast_to_ir_raw` + one transform at a time, and re-run on the fully
optimised IR — plus `bash-o4/MIMEcroft_fb.sh` (293 commands → 279 stmts)
where the corpus number under-sells the pass. Full-pipeline `apply()` counts
are included because several passes only see post-optimisation shapes.

| transform | corpus fires | MIMEcroft (raw / post-pipeline) | tier |
|---|---|---|---|
| `fuse-fill-consume` | 0/563 | no / no | Tier 3 (loop-fusion trace) |
| `isolate-accumulate` | 0/563 | no / no | Tier 3 (inlining value) |
| `string-accumulator` | 1/563 top-level verdict; **C tree walk (`acc_vars_tree`) tracks 4 vars on MIMEcroft** | no / no (top-level) | Tier 1 fragment = the walker in bug 11; lowering Tier 3 |
| `sync-ok-loops` | 43 files / 52 verdicts | **19 sync + 1 batch verdicts**, 0 emitted-byte change | criterion 2 Tier 1 (conservative-by-construction); criteria 1/3 Tier 3 |
| `background-decide` | 0 (10 `Background` nodes over 7 files, none classified) | no / no | Tier 3 (fork/thread semantics) |
| `inline-pure-fns` | 0/563 over 59 Function-def files | no / no | Tier 3-flavored (needs `function_purity` + call preservation) |
| `process-subst` | 16/563 (pipeline only, never raw) | **yes / —** (pipeline) | Tier 3 (filesystem/path-arg) |
| `for-recovery` | 0/563 | no / no | Tier 1 DONE (`proofs/ForRecovery`, dead contract) |
| `type-query` | 1/563 (`parse-eval-multiline.sh`) | no / no | Tier 1-trivial (58-entry builtin table) |
| `planner` | not registered in `transforms::all()` | — | mechanism, not a transform |
| `sub` | returns `false` unconditionally | — | placeholder |

Consequences recorded, not acted on: (1) the `string-accumulator`
read-walker hole (bug 11) sits on a live C path and is the only one of the
eleven whose fix a Tier-1 Isabelle session should certify; (2) nothing in
this list is a Verus target — the two-loop fusion and whole-program shape
analyses need loop traces, which the C generator rows already show Verus is
for, but their obligations are Tier 3; (3) `sync-ok-loops` computes 20
MIMEcroft verdicts that change no emitted byte, so a proof of its walker
would guard an inert gate until the renderer hooks land.

## A branch's `src/ir.rs` commit carries whole FILES, and they are not the ones it needs

Measured 2026-10-30 on `fix/perl-status-idiom` (commit 2ad1c5979).

The commit's real intent was ~30 lines of `src/ir.rs`. Its diff is
**+3,138 / -401**, and the extra is not noise: it added call sites for
**five `shir` symbols that `main` does not define at all** —

| symbol | on `main` | in `49e1b8e81` |
|---|---|---|
| `is_pure_bool` | absent | present |
| `clear_unread_status_writes` | absent | present |
| `install_unread_status_writes_exit_live_stmts` | absent | present |
| `status_write_is_unread_key` | absent | present |
| `transforms::type_query` | absent (module + `src/transforms/type_query.rs`) | present |

plus a third: `transforms::type_query`. `49e1b8e81` ("core: the working-tree
state the shipped otranspilerl.wasm is built from") is **not an ancestor of
`main`** — it is reachable only from `backend-c-int-reader-upgrade`. So the
branch was authored against a core that was never published, and it builds
only there.

Three consequences worth keeping:

1. **The cherry-pick reports success and then does not build.** All four of
   the branch's commits replay onto `main` with zero conflicts, `git status`
   is clean, and the next `cargo build` fails on five missing symbols. A
   conflict-free cherry-pick is not evidence the branch is portable when the
   branch's own base was not `main`.
2. **`git log -S` reports "no branch contains this" for a symbol that is on
   disk in the shared worktree.** `is_pure_bool` greps as present at
   `src/shir.rs:3953` while `git show main:src/shir.rs | grep -c is_pure_bool`
   is 0: the shared worktree is checked out on ANOTHER worker's branch
   (`backend-c-int-reader-upgrade`) with uncommitted edits, so a plain
   `grep src/` measures that branch, not `main`. Ask `git show main:<path>`,
   never the worktree, when the question is "can this land on main".
3. **Two distinct prerequisites hide behind one symptom.** Dropping just the
   two calls that `transforms`/`shir` name directly leaves three more
   (`install_unread_status_writes_exit_live_stmts`, `status_write_is_unread_key`,
   and `is_pure_bool` ×3 in `ir.rs`) still unresolved — enumerate every
   `crate::shir::` symbol the diff ADDS, then check each against `main`,
   rather than fixing the ones the compiler reports first.

Resolution needs a decision, not more porting: either port the five symbols
into `main`'s `shir.rs` (a core change, so it belongs to the core owner —
the shared file is single-owner during the lowering phase), or rebase the
four commits onto `49e1b8e81`, which drags in the pre-split
`src/fish_backend.rs`, `src/zsh_backend.rs` and the
`pipeline_native/capabilities/{awk,cut,mktemp}.rs` that `main` has since
removed (54 files differ between the snapshot and `main`).
