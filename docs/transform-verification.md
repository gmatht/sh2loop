# Verifying shIR→shIR transforms

Three tiers, by what is actually provable. Nothing here claims the transform
layer *preserves bash semantics* — see "Why not the full pipeline" below.

| Tier | Property | Needs shell semantics? | Status |
|---|---|---|---|
| 1 | analysis soundness: "verdict ⇒ fact" | no | **landed** for `div-mod-pow2` |
| 2 | structural/rendering laws over every transform | no | **landed**, `tests/transform_laws.rs` |
| 3 | semantic preservation `⟦f(p)⟧ = ⟦p⟧` | yes | out of reach; differential only |

## Tier 1 — `proof/` next to a manifest

A manifest's `invariant:` line is prose. For a transform whose obligation is
*purely arithmetic* — the analysis-only ones, which compute a verdict and
mutate nothing — that prose can be a theorem:

```
core-requests/transforms/<id>.rs/proof/
  ROOT            isabelle session, pure HOL, quick_and_dirty = false
  Invariant.thy   the analysis predicates, mirrored VERBATIM from the Rust,
                  + the soundness lemma
  README          `isabelle build -D . <session>`
```

Manifest line: `proof: proof/Invariant.thy#<theorem> (checked|stated)`;
`checked` means a build was run, `stated` means it was not. A false `checked`
claim is the thing to catch.

First artifact: `core-requests/transforms/done/div-mod-pow2.rs/proof/` proves
`div_mod_pow2_sound` (`non_negative e ⟹ 0 ≤ eval e`) plus `pow2_pos`,
`non_negative_bin_iff` and `shift_agrees`. Being analysis-only, that lemma is
the transform's *entire* obligation. It is `checked` with Isabelle2025-2, and
a negative control was run and failed — a session that only ever passes is
not evidence.

Rule for what belongs in `proof/`: the theorem statement may mention only
IR-shaped data (expressions, intervals, name sets). If it needs `⟦·⟧` of a
*statement*, it is Tier 3 and does not belong here.

## Tier 2 — `tests/transform_laws.rs` (the workhorse)

Property tests over every transform in `transforms::all()`, each run in
isolation (only that name in `SH2_TRANSFORMS`) on its own copy of a generated
program. No shell semantics, so a green run is a statement about shapes, not
about meaning.

Four laws:

1. **determinism** — `f(p)` is a function of `p`. Verdict statics are reset
   before every run (`transforms::reset_verdicts`); without that, run 2 sees
   run 1's verdict and the law is vacuously true. Transforms that allocate
   fresh names from a process-global counter (`text-ops`: `__sv<K>_<i>`) are
   compared after a canonical renaming.
2. **idempotence** — `f(f(p)) == f(p)`, except transforms declared
   `SINGLE_PASS` in the harness, each with a stated reason.
3. **forbidden-shape** — the transform's declared invariant in executable
   form ("no foldable `${v:0}` survives", "no foldable `${#NAME[@]}`
   survives", "no literal-pattern `case` survives", …). Only transforms with
   a *real* predicate get a row: one that returns `None` passes on every
   input without testing anything.
4. **perl-invariance** — `shir_to_perl(f(p)) == shir_to_perl(p)` for
   transforms declared `RENDER_EQUIV` — **value**-preserving folds whose
   rendering is unchanged. A fold whose *node shape* changes
   (`param("slice", …)` → `param("")`) is deliberately not listed.

### Coverage is part of the verdict

The harness prints how many transforms actually *rewrote* a generated
program, and names the idle ones.

**Measured against the real corpus too, not only the generator (2026-10-24).**
The generator's "idle" set is about generated shapes; this is the same
question asked of the 562 shell examples, one transform at a time via
`SH2_TRANSFORMS=<name>` and a shIR hash comparison:

| pass | files changed (of 562) |
|---|---|
| `test-lowering` | 43 |
| `array-len-fold` | 9 |
| `const-status-cond` | 8 |
| `const-condition-elim` | **0** |
| `slice-identity` | **0** |
| `affix-strip-fold` | **0** |
| `for-recovery` | **0** |
| `counted-arith-forinit` | **0** |
| `counted-while-forinit` | **0** |

Re-measured 2026-10-30 over the current 563-file corpus (the table's header
says 562; the corpus grew) — every row reproduced except the ones named:

| pass | files changed (of 563) |
|---|---|
| `test-lowering` | 42 |
| `array-len-fold` | 9 |
| `const-status-cond` | 8 |
| `const-condition-elim` | 0 |
| `slice-identity` | 0 |
| `affix-strip-fold` | 0 |
| `for-recovery` | 0 |
| `counted-arith-forinit` | 0 |
| `counted-while-forinit` | **9** — the 2026-10-26 `Arith`-wrap fix, see the bullet below |

**A zero is only a defect when the pass *should* fire** — and per-pass
counts cannot tell "dead" from "correctly refusing" or "fires only in
sequence". Checked each one against its own guards and against its
neighbours in the pipeline:

* **the native-loop recovery passes** — one of the three is still a GENUINE
  DEFECT, the other now fires. (`for-recovery`, `counted-arith-forinit`,
  `counted-while-forinit`). Re-measured 2026-10-30 (563 files, in-process
  `ast_to_ir_raw`, one pass at a time — the same method as the table above):
  `for-recovery` 0/563, `counted-arith-forinit` 0/563, but
  **`counted-while-forinit` 9/563** since the 2026-10-26 `Arith`-wrap fix
  (`counter_step` accepts `Arith(Bin{Var,+/- ,Num≠0})`), and the
  corpus-wide `For`/`ForInit` total moves **44 (transforms off, raw) → 51
  (full `ast_to_ir`)** — the recovery now *adds* seven loops to the two
  the frontend-emitted `For` nodes the older count showed being removed
  (that 49 → 47 figure is superseded: it predates the fix). `for-recovery`
  is still starved: `loop_cond`'s lowered-comparison arm expects
  `IrExpr::Var`/`IrExpr::Int` operands while the shell path emits them
  `Arith`-wrapped, and no producer builds the bare shape (recorded, with
  the fix, in `proofs/ForRecovery/README`). `counted-arith-forinit` is
  starved for a *different* and correct reason — shell `[ $i -lt N ]`
  conditions are `test` calls, never `Arith`.
* **`const-condition-elim`** — NOT dead, and a first draft of this table
  called it dead by reading its isolated count as 2 when it was 1. On a
  two-line `if true; …; if false; …` probe it folds one `If` and
  `const-status-cond` folds the other; together, in the pipeline order their
  registration enforces (`transforms.rs:316`), both go. The corpus leaves it
  nothing to do because `const-status-cond` runs first.
* **`slice-identity`** — zero because its guards reject the corpus's shapes:
  the live instances are `param("slice","#files","@","")`,
  `param("slice","s","$i","1")` and `param("slice","arr","@","")`, where the
  NAME is not a plain identifier or the offset is not a literal `0`/`""`.
  Those are *not* identities (`${#arr[@]}` is a length, `${arr[@]}` is
  array-vs-string), and `${v:0}` is folded by the parser before the pass
  runs. Correct refusal, not a bug.
* **`affix-strip-fold`** — zero on this corpus; its manifest offers it to
  rs/java targets and the corpus is shell-source, so this is expected —
  though nothing currently distinguishes "rightly zero here" from "broken",
  which is why each entry above needed checking by hand.

The lesson for **proofs** is the same one as for the laws: a Tier-1 lemma
about a pass that never fires is a true theorem about a dead contract. The
`for-recovery` proof in `proofs/ForRecovery/` is exactly that — it is
committed, green, and its README now leads with "the proved path is
unreachable for shell input". Check that a pass fires **before** proving
it, the same way `div-mod-pow2`'s header had to record "no consumer in this
tree". A law that never fires proves nothing, so
"8/48 rewrote something" (cases=128; the count moves a little with the
seed) is reported next to "4 laws passed", not omitted. The idle set is the
roadmap: it needs richer generated shapes (capture `env`, redirects,
`Pipeline`, `Ext`), and the list is printed, not hidden.

Known exclusions from the generator: `Ext` (boxed trait object),
`Json(serde_json::Value)`, `RawText`, `Asm`, `Select`, `Try`, `Shaderize`.
The generator is depth-bounded (`MAX_DEPTH`) because the IR types have no
`Drop` glue: an `IrExpr` chain ~1500 deep overflows a 64 MiB stack **while
being dropped**, before any law is checked.

Two shapes are **guaranteed** in every generated program — a foldable
`${v:0}` and a foldable `${#NAME[@]}` — because proptest's shrinking prefers
short, leaf-heavy programs and would otherwise let the forbidden-shape law
pass without ever having an instance to fold (measured: with random draws
only, that law passed while the suppressed fold went unnoticed).

### Proof that the gate can fail

The forbidden-shape law was probed by making `run_one` restore the input after
the call (i.e. pretend the fold did nothing) for `array-len-fold` and, in a
separate run, for `slice-identity`:

```
LAW forbidden-shape FAILED: `array-len-fold`: a foldable `${#NAME[@]}` param("slice") call survived
LAW forbidden-shape FAILED: `slice-identity`: a foldable zero-offset/empty-length param("slice") call survived
```

Reproducible in 3/3 runs for each. A law that cannot fail is not evidence.

### Found by the harness

- **`text-ops` / nested subshells.** A `Subshell` inside a `Subshell` was
  copied into the outer snapshot/restore block verbatim, so the second run
  wrapped the inner one again with a fresh counter index and a different
  variable ordering: the inner save no longer read the outer save's restored
  value. `lower_stmt` now lowers the body in the same call. (Fixed in
  `src/transforms/text_ops.rs`.)
- `copy-propagation` skipped reads carried in flat `test`/`arith` text,
  leaving declare+assign+never-read variables in the Perl output (fixed on
  `main`, 506 → 511 text-identical).
- Two render-equivalence claims were **false**: `interp-fold` (the rewritten
  `DoubleQuoted` style tag is load-bearing, so the Perl text differs) and
  `slice-identity` (equal value, different rendering).

## Tier 3 — why not prove the pipeline

`transforms::apply()` is not a function to state a theorem about, for three
separable reasons — and only the first two are fundamental:

1. **State the pipeline hides.** Eight transforms keep verdicts in
   `static Mutex` read back by *renderers*; one allocates fresh names from a
   process-global counter. A theorem about `apply()` would have to quantify
   over that state.
2. **The IR erases what the meaning needs.** `Call { func: "setVar" |
   "param" | … }` is a string-keyed runtime seam, and `RawExpr`/`RawText`
   are escape hatches. `${v:0}` means different things on a scalar and on an
   array, and that distinction is a *string* at this layer, not a type. No
   proof assistant recovers erased information.
3. **There is no shell semantics *in this tree* — and the off-the-shelf
   candidate does not transfer.** Earlier revisions of this section said
   "there is no formal semantics of that to quantify over", then that
   **Smoosh** (POPL 2020) supplied one "in Coq/Rocq". Both versions were
   wrong; the second was checked against the artefact (2026-10-24) and is
   corrected here.

   **What Smoosh is.** `github.com/mgree/smoosh`: the POSIX shell semantics
   written in **14 `.lem` files** (`semantics.lem` 1,678 lines,
   `command.lem` 2,815, `smoosh_prelude.lem` 2,364, `arith.lem` 656 — 12,007
   lines total), extracted to OCaml via Lem and built into an *executable*
   shell; validated against seven shells and judged the most conformant of
   them. There are **zero `.v` files**: no Coq proofs, no Isabelle
   theories, no theorems of any kind. "Mechanized" in the paper means
   encoded in Lem, not proved in a proof assistant.

   **Why it still does not give us a foundation.** Lem *does* have Coq,
   HOL4 and Isabelle/HOL backends, so the obvious route was "generate the
   theories". Run on Smoosh's own modules, in dependency order:

   ```
   $ lem -coq -outdir /tmp/out version.lem smoosh_num.lem signal.lem …
   File "smoosh_num.lem", line 171: unbound variable for targets {coq}: system_int_size
   ```

   Smoosh is written for OCaml extraction only: **96 `declare ocaml
   target_rep` declarations and zero for any proof assistant**. The
   machinery it is built on — `Sys.int_size`, `dash_string` as
   `Ctypes.ptr`, `Unix.getppid`, `Dash.stackmark` — has no Coq or Isabelle
   meaning, so Lem stops at the second module and `arith.lem` /
   `semantics.lem` are never reached. `-isa` fails at exactly the same
   point for exactly the same reason; the choice between Coq and Isabelle
   is moot because neither backend produces output.

   (The Isabelle route has a second, independent obstacle: Lem's generated
   Isabelle theories require AFP `Word_Lib`, which is *not* in our
   Isabelle 2025-2, and Lem targets Isabelle 2022. And earlier still we
   noted that Isabelle ships no `C-Parser`/`AutoCorres`, which is why the
   C-backend renderer embedding is blocked too.)

   So what Smoosh offers us is a **reference semantics and a differential
   oracle**, not a foundation to state theorems against. Reaching the
   theorems below means writing the semantics into a proof assistant by
   hand, with Smoosh as the specification of what to encode.

So the boundary is a boundary of *our* model, not of the problem. What it
costs today: the passes that actually fire on the corpus —
`test-lowering` (42/563, re-measured 2026-10-30), `array-len-fold` (9),
`const-status-cond` (8), `counted-while-forinit` (9) — are all blocked
behind statement semantics, while the arithmetic
passes that are provable are mostly idle. `proofs/ForRecovery` shows the
shape of the compromise: it proves the ITERATION TRACE (a list identity)
rather than `⟦while⟧ = ⟦For⟧`, because only the former is expressible without
a statement semantics.

Until that gap is closed the honest cheap oracle for this tier is
differential: `shir_to_perl(f(p)) == shir_to_perl(p)` (law 4) and
`harness/transform-diff.sh` over the corpus. Closing it means either a
minimal in-tree state model (env, positional params, exit status, IFS +
meanings for the ~22 statement / 17 expression kinds the live passes touch)
or adopting Smoosh; both are multi-session jobs, neither has been started.

## The parked-transform census (2026-10-30)

Eleven transforms in `src/transforms/` had never been adjudicated against the
tier rules. They were measured, not assumed: every corpus example (563) run
through `ast_to_ir_raw` with ONE transform applied, plus the same pass re-run
on the fully optimised IR, plus `bash-o4/MIMEcroft_fb.sh` (293 commands →
279 statements) where a corpus count under-sells the pass.

| transform | corpus | MIMEcroft (raw / post-pipeline) | tier |
|---|---|---|---|
| `fuse-fill-consume` (2150 lines) | 0/563 | no / no | 3 — two-loop fusion needs a loop-trace identity |
| `isolate-accumulate` | 0/563 | no / no | 3 — inlining needs per-iteration value equality |
| `string-accumulator` | 1/563 verdict; **C's tree walk tracks 4 vars on MIMEcroft** | no / no (top-level) | 1 for the walker (bug 11), 3 for the push/join lowering |
| `sync-ok-loops` | 43 files / 52 verdicts | **19 sync + 1 batch**, 0 emitted-byte change | 1 only for criterion 2 (conservative by construction); 1/3 are 3 |
| `background-decide` | 0 (10 `Background` nodes over 7 files, none classified) | no / no | 3 — fork/thread semantics |
| `inline-pure-fns` | 0/563 over 59 function-defining files | no / no | 3-flavoured (needs `function_purity` + call preservation) |
| `process-subst` | 16/563, pipeline only | **yes** (pipeline) | 3 — filesystem + path-argument statement semantics |
| `for-recovery` | 0/563 | no / no | 1 **done** (`proofs/ForRecovery`), dead contract |
| `type-query` | 1/563 (`parse-eval-multiline.sh`) | no / no | 1-trivial — a 58-entry builtin table; `-t`/PATH answers are 3 |
| `planner` | not in `transforms::all()` | — | not a transform (manifest + solver) |
| `sub` | returns `false` unconditionally | — | placeholder |

Three consequences, each measured rather than argued:

* **A firing verdict is not a live gate.** `sync-ok-loops` computes 20
  MIMEcroft verdicts and the estree output is byte-identical with the pass on
  and off. A proof of its walker today would guard an inert gate; the
  load-bearing claim (that emitting a loop synchronously preserves
  interleaving) is statement/event-loop semantics, i.e. Tier 3.
* **A pass's corpus count is not its reach.** `string-accumulator` fires on
  1/563, but its C consumer does not read the top-level `Accumulator` verdict
  at all — `c_backend.rs:9837` re-walks the tree with `acc_vars_tree` over
  `prog.stmts` *and* every `sub.body`, and on MIMEcroft that tracks four
  accumulators (`blk_p`, `tup_rp`, `tup_gp`, `tup_bp`; 15 `_alen_` mirror
  sites) against zero from the top-level verdict. That walk is where the
  `read_walk` hole in `BUGS_FOUND.md` #11 lives, so the census is what
  promoted it from a corpus curiosity to a live-path defect.
* **"Proved" and "reachable" stay separate.** `for-recovery` is green and
  its proved comparison arm is unreachable for shell input, exactly as its
  proof README says. Nothing here changes that: a Tier-1 session for any of
  these wants the firing witness first, which is what this table supplies.

Verus is the wrong tool for every row: the C-generator models in
`proofs/verus/` are decision-rule proofs over IR-shaped data, and the two-loop
fusion and whole-program shape analyses need loop traces and statement
effects — the same Tier-3 wall.

## Running it

```
cargo test --test transform_laws                      # the laws themselves
PROPTEST_CASES=256 cargo test --test transform_laws   # more cases
harness/transform-laws.sh                             # gate form, per-law report
harness/transform-laws.sh --cases 256 --json
harness/transform-diff.sh                             # corpus differential
```

`transform-laws.sh` builds into `$WT/target-transform-laws` unless
`SH2_TARGET_DIR` says otherwise: the shared target on this box has been
stale/racy, and a gate that silently tests an old binary is worse than no
gate.

## Formal node specifications (beyond the laws)

The laws above prove *structural* properties. A separate line of work writes
down what individual shIR nodes **mean** — denotational specs plus proofs
that the lowering emits exactly that meaning. It lives in two places:

| Where | What | Scope |
|---|---|---|
| `proofs/` (`DivModPow2`, `I32Provable`) | analysis-verdict soundness | arithmetic obligations of `div-mod-pow2`, `i32-provable` |
| `sh2perl/docs/fm/TextOps/` | node semantics for `StrLen`, `WordCount`, `RegCount` + `lowered_wc_sound` | the `wc` lowering in `text_ops.rs` |

They are different kinds of claim: `proofs/` proves that a verdict is
**conservative** (marking ⟹ the fact holds); `TextOps` proves that a node's
lowering **denotes the right value** (`wc_count`, with
`strlen_plus_one_is_not_line_count` recording the pre-fix emission as
refuted). Both are Tier 1 — no shell state.

`harness/transform-proofs.sh` builds all of them plus the per-manifest
`proof:` claims — **6 sessions, all green, measured 2026-10-23**:

```
OK      proofs                     (DivModPow2, I32Provable, BigIntRange, IntervalFloor)
OK      proofs/ArithIdentity
OK      sh2perl/docs/fm/TextOps
OK      verif                      (MemorySafety)
OK      …/done/arith-identity.rs/manifest
OK      …/done/div-mod-pow2.rs/manifest
transform-proofs: 6 checked-and-built, 0 stated-only, 0 failed
```

Sabotaging `Invariant.thy` makes it exit 1 on that manifest, and restoring it
(md5 verified) returns to 0 — the gate can fail.

Two things learned building the gate, both of which had produced a PASS over
nothing:

- **Discovery by walking the tree does not work here.** `find` is a shell
  function forwarding to `rg --files` (it ignores `-prune`), the scratch tree
  `sh2loop/` is a 97 GB self-referencing copy of the workspace, and every
  shell-filtered variant of the ROOT list returned zero or everything. The
  gate now names its session directories in `SESSION_DIRS`; a new session is
  added there *and* given a `quick_and_dirty = false` ROOT.
- **Two Isabelle builds must not share `~/.isabelle`.** They corrupt each
  other's source DB (`SQLITE_READONLY_DBMOVED`, then
  `SQLITE_CONSTRAINT_PRIMARYKEY` on the next run), which reads as a proof
  failure. Each build gets a per-run `USER_HOME`; `-c` is not used (it moves
  the shared heap under a concurrent build, and it is the missing `sorry`
  check that matters — `quick_and_dirty = false` is what rejects `sorry`).

## The middle rung: conditional semantic preservation

Tier 3 needs `⟦·⟧` for bash, which this tree does not have. There is a
cheaper artifact between the tiers, and `const-status-cond` has one:
`sh2perl/proofs/verus/const_status_cond.rs` (35 obligations, gated in
`harness/verus-gate.sh` at rlimit 60). Its obligation is `rewrite_sound` — the
rewrite preserves the (status, print-trace) run from any start status, at
every fuel bound.

The shape of that artifact is worth naming, because it generalises: **write the
environment model down, state it as the hypothesis, prove the rewrite preserves
the observables under it.** For `const-status-cond` the only observable state is
the exit status, because the pass rewrites only conditions that are a BARE
`true`/`:`/`false` with no words — no variable is read, so env vars, IFS and `$@`
cannot matter and are deliberately absent from the model. What remains is the two
bash rules the pass encodes:

* **R1** a compound's `$?` is the status of the last command run in the body, or
  0 if no body command ran;
* **R2** the condition command itself runs, so its status is what the first body
  command reads through `$?` (`until false; do echo "$?"; done` prints 1).

This is **not** Tier 1 — it mentions `⟦·⟧` of a statement, so it must not be
counted in the Tier-1 totals — and it is not Tier 3 either: the bash rules are
stated, not proved, so the trusted base is "bash obeys R1/R2". What it buys is
that the pass is checked against a semantics rather than against intuition.
Two of the fd-carrying passes now have one. `proofs/verus/background_decide.rs`
(12 obligations) states the subshell model — a `cmd &` body inherits variable
reads, discards its writes and shares stdout — and proves that the THREAD
routing prints exactly what the subshell prints for every body the ordered
"assigned before read" rule accepts. It also **refutes the check the pass
actually ships**: `collect` gathers reads and assigns into two HashSets and
compares them as sets, never as an order, so
`if [ -n "$x" ]; then x=1; echo 7; fi` is classified self-contained and sent to
a fresh runtime that prints nothing, where the subshell prints 7. That is a bug in
the verdict — latent rather than live, since `is_thread` has no call site yet,
so no backend mis-routes anything today (the fix is the ordered walk named in
the model: `defined_after`), and the same model proves the ordered rule refuses nothing
the pass accepts today, so adopting it loses no Thread verdicts.
`proofs/verus/process_subst.rs` (6 obligations) is the materialization lemma
for the temp-file lowering: the consumer's input is exactly the producer's
output, the temp path is unlinked, other temps are untouched — with a negative
control showing the fd/mode inversion the pass's own tests pin yields an empty
consumer input.

`proofs/verus/test_lowering_stmt.rs` (63 obligations) carries the recipe to the
pass that fires on 42/563 examples. Its per-leaf companion answers "same
boolean?"; this one answers "same run?" for every condition exchange the pass
performs (If/elsif, While, DoWhile, ForInit, and statement-position `&&`/`||`
chains; the `$?` seed its chain rule assumes is quoted from all three emitters
(perl, C, estree) and held by gate guards), with R1/R2
above plus a third rule — a `$?` read observes the status the previous command
left — and the pass's dead-status guard as the hypothesis
(`cond_status_observable`, modelled as the SHIPPED `lastexit_scan_top_read`:
its backward scan clears at each status writer, so the premise is "the arm's
head is not a `$?` read" and a read after a writer is covered, not excluded —
witnessed in-module by `read_after_writer_in_the_arm_still_lowers`, which the
coverage sync maps to `pin_read_after_writer_is_covered` and executes). It also **refutes the unguarded rewrite**: with a body that prints
`$?`, the source condition (the runtime `test` call, which writes 0/1) and its
lowered typed boolean (which writes no status) produce different traces, so the
guard is load-bearing, not decoration. The same shape covers `elif` (a nested
`If` in the else position). Statement-position `[[ … ]] && cmd` chains are the
second rewrite site — they use the strict expression scan, so the right-hand
list must be read-free — and `DoWhile`/`ForInit` are the same exchange with a
tail test / init-and-step wrapper; all three are inside the model, so no
statement-level site is left at the per-leaf-only claim.

`proofs/verus/fold_arith_ast_pure.rs` (10 obligations) is the Pass 0.5 recursion,
and it is the first model whose implementation is not a transcription at all:
`harness/verus-sync-foldarith.sh` emits the shipped `enum ArithAst` and
`fn fold_arith_ast` out of `src/ir.rs` into the file Verus verifies, so the text
that runs and the text that is proved are one artifact and the copy-drift class
is gone rather than detected afterwards. The op table it calls stays proved in
`optimize_pass05.rs`; the hand template holds only the model of that table and
the two theorems — `fold_value` (a literal tree keeps its value through the fold)
and `fold_identity` (a tree with no literal pair is unchanged, i.e. the refusal
arm invents nothing) — both over the full recursion instead of one node.

Which passes have such a model is a question for `VERUS.md` and the gate's
list, not for memory: several models are untracked work-in-progress at any
given time. Still out of reach for this recipe: signals, PATH resolution, and
exit codes that a cleanup step clobbers (the `rm -f` status caveat).
