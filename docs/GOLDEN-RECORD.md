# The golden render record (`sh2golden`)

The behaviour gates compare what a transpiled program *prints*, so a lowering
can change every render it touches and still pass — and "which `sh2perl` made
this render?" has no answer once the worktree has moved on. This is the record
that answers both: the rendered text of the corpus, per backend, stamped with
the exact renderer identity that produced it.

It is **not needed to compile or run anything**. No gate, build or CI job
depends on it: a gate must never need a second clone.

## Shape: a standalone repo, not a submodule

- A submodule exists so a consumer can check out a pinned commit and *build
  against it*. Nothing builds against rendered text; the workflow is
  regenerate → `git diff` → review → commit. A gitlink would only add a
  pointer bump per render — and this superproject already has three
  `.gitmodules`-less gitlinks (`s2p.c`, `s2p.rust`, `s2p_go`) that make
  `git submodule status` fail outright.
- `sh2perl` must never reference this record (PLAN §1.1), and `examples/`
  lives inside the `sh2perl` submodule, so nesting is ruled out as well.
- Where it lives: **`github.com/gmatht/sh2examples`** (published 2026-11-13),
  cloned as a sibling; `$SH2_GOLDEN_REPO` points at it, defaulting to the
  ignored `.golden-inbox/` in the workspace for ad-hoc runs.
- **The sets themselves are tracked files, at a STABLE path.** A backend's set
  is `sets/<backend>/`, which every round **overwrites in place** and commits
  with its `INDEX.tsv` row. So a round's commit *is* that round's render diff
  (`git diff HEAD~1 -- sets/rust`), the checkout holds one render per backend
  instead of one per night, and the text stays browsable, diffable and
  cloneable next to the index that names it. Identity is not lost with the
  overwrite: the round writes it into `STAMP.tsv` inside the set, and the
  generated `INDEX.tsv` row carries the same round id, so
  `git show <old-rev>:sets/rust/STAMP.tsv` still answers "which sh2perl made
  that render". This replaced the release-asset design
  (`sets-<round>.tar.gz`): nothing consumed the tarballs, they were opaque to
  `git diff`, and every round that could not upload left an `INDEX.tsv` row
  naming a set nobody could retrieve.
- **What that costs, measured.** A full-corpus rust set is 3.3–3.7 MB across
  556 renders (~6 KB average, largest single render 17 KB); a full 16-backend
  round is ~5–10 MB of text. Git is content-addressed, so an unchanged render
  costs nothing and a quiet round's commit touches only the files that actually
  changed — but a stable path also means the **checkout does not grow at all**,
  since it holds one set per backend (a few MB each) whatever the number of
  rounds. Records made before the stable layout still hold one directory per
  round; retire them deliberately (`golden-nightly.sh --prune-superseded`, or
  `git rm -r sets/<old>` in a normal commit) — history keeps the text either
  way. The per-file 1 MiB cap in `golden-render.sh` (larger renders become
  `oversize`) is what keeps any single blob far from GitHub's 100 MB limit —
  the failure `docs/CLEAN_GIT.md` records at 4.7 GB → 19 MB.
- If a comparison later needs a fixed point, pin it by commit SHA in CI — the
  `sh2runtime` pattern (AGENTS.md:14-15, PLAN §1.2).

## What a set is

One directory per backend: `sets/<backend>/`, overwritten by each round.

| file | meaning |
|---|---|
| `STAMP.tsv` | the round in plain `key<TAB>value` lines: `set_id` (`<utc-stamp>-<sha7>-<backend>`), `backend`, `sh2perl_sha`, **`sh2perl_base_sha` + `commits`** (the range the round's diff spans), `renderer_kind`/`renderer_sha256`, `corpus_sha256`, the four counts, `unstable`, **`render_fingerprint`**, `created_utc`. Nothing derivable is repeated: the sha7 is already inside `set_id`, and the machine-specific paths (`corpus_dir`, the renderer path, `target`) stay in `render.json`. `backend` does repeat the directory name, but it is the field a reader greps, so it earns its line. Greppable without a JSON parser, and `git log -p sets/rust/STAMP.tsv` is the set's round history |
| `render.json` | the stamp (below) |
| `MANIFEST.tsv` | `name <TAB> sha256 <TAB> bytes <TAB> status` |
| `renders/<example>.<ext>` | status `rendered` |
| `renders/<example>.<ext>.refused` | status `refused`; the first diagnostic line |
| `renders/<example>.<ext>.error` | status `error`; the first stderr line |
| `patches/tracked.patch` | only when the renderer's worktree had tracked changes |
| `determinism.diff` | only when two renders of the same input disagreed |
| `INDEX.tsv` (record root) | **generated** by `golden-index.sh`, one row per backend per round: `set_id`, backend, `sh2perl_sha`, `sh2perl_base_sha`, `commits`, `corpus_sha`, counts, `changed`, `unchanged`, `bytes`, `render_fingerprint`, `commit`, `date` |

The `set_id` is a round id, not a path: the path is stable, so the row is what
keeps the sha history of `sets/<backend>/`. It matches that set's `STAMP.tsv`.

**The index is a view, not a log.** Every row is recomputed from a round's
`STAMP.tsv` + `MANIFEST.tsv` — committed rounds through `git log`, the round
still in the working tree directly — so it cannot drift from the stamps and a
hand render cannot invent a row. (It used to be appended to by each round,
which meant nobody could check it and nobody read it: no changed count, no byte
total, no commit.) The current round's row is written with `commit` `-`,
because the index is committed *with* the round it describes and cannot know
that commit's sha yet; the next regeneration fills it in. `changed` counts
every example whose manifest row moved (text, status, added or removed) and
`unchanged` the rest, so a heartbeat row reads `changed=0`.

The in-tree file is bounded (`--days`, default 90); git keeps the full history,
and `golden-index.sh --days 0` regenerates all of it.

`render.json` records, because the version string cannot (`CARGO_PKG_VERSION`
is a hard-coded `0.1.0` in both crates):

- `renderer` — `kind` (`shir_render` or `cli`), `path`, `sha256` of the
  binary, its mtime;
- the workspace's `sha`/`branch`/`dirty`, and the same for the backend
  worktree (`sh2perl_worktree_*`), plus `ahead`/`behind` against `main` —
  worktrees are routinely hundreds of commits behind, and each carries its own
  `examples/` snapshot;
- `corpus` — directory, the sha256 of every input actually read (so a render
  made from an edited example is detected), and the `HEAD:examples` tree hash;
- `counts` and `unstable`.

A worktree with tracked changes is the normal case mid-fix: the patch beside
the stamp makes the render reproducible from `sh2perl@<sha> + tracked.patch`
after the worktree moves on. (`dirty` counts tracked changes only — untracked
scratch, pid files and caches do not change what the compiler emits, and
counting them would mark every worktree dirty forever.)

## Tools

```
harness/golden-render.sh --backend rust              # one set
harness/golden-render.sh --all --jobs 8              # every backend with a renderer
harness/golden-render.sh --backend c --limit 20      # smoke run
harness/golden-index.sh                              # regenerate INDEX.tsv from the record
harness/golden-verify.sh                             # prove every stable set (no render)
harness/golden-verify.sh rust --strict               # one backend; warnings count too
harness/golden-diff.sh <setA> <setB>                 # summary (rc 1 if any differ)
harness/golden-diff.sh <setA> <setB> --list|--stat   # per-example detail
harness/golden-diff.sh <setA> --grep 'sh2\.bigint'   # which examples contain it
harness/golden-diff.sh rust                          # the set's own stamp + counts
harness/golden-diff.sh rust --rev HEAD~1             # last round's change, per file
harness/golden-diff.sh rust --rev A..B               # round A → round B
harness/golden-diff.sh rust --since round/20261201T142327Z   # since a tagged round
harness/golden-diff.sh rust --since 2026-12-01       # as of a date
harness/golden-diff.sh rust --rounds 3               # 3 rounds back (not commits)
harness/golden-diff.sh rust --history 051_primes     # one render, round by round
harness/golden-diff.sh rust --rev HEAD --json        # machine-readable summary
```

`golden-diff.sh` refuses to pretend: it prints both worktrees' distance from
`main` and warns when the two sides are not like-for-like or were rendered
from different `sh2perl` commits, and it flags an `unstable` set. `--rounds N`
walks N commits back through that backend's stamp history, so it counts rounds
rather than commits (`HEAD~15` means nothing at fifteen commits a night);
`--history` walks one render through every round that touched it.

`golden-verify.sh` is the only check that runs without re-rendering, and it is
what turns the record from a claim into evidence: per set it recomputes each
render's sha256 and size from `MANIFEST.tsv`, flags unlisted files in
`renders/` (a round killed halfway leaves those), checks `STAMP.tsv`'s counts,
set_id and `render_fingerprint`, re-hashes the corpus the round names (a
mismatch is a warning — the corpus legitimately moves on — or a failure under
`--strict`), and confirms the `INDEX.tsv` row agrees on sha, corpus, counts and
bytes. Exit 1 on any failure; it never writes the record.

## Renderer choice

Per backend, `backends/<lang>/target/debug/shir_render --target=<lang>` when
that bin exists (what the gates use), else `otranspilerl-cli <example>
--target <lang>`; the stamp records which, because the two are not guaranteed
to agree and several worktrees still lack `shir_render`.

## Determinism and hygiene

- Every render is done twice; non-identical outputs are a transpiler bug (an
  embedded tmp path, a timestamp) and mark the set `unstable`.
- Re-rendering with an unchanged binary must leave every render
  byte-identical: `git diff -- sets/<backend>/renders` is empty. Only
  `STAMP.tsv` and `render.json` change, because they name the new round. That
  render diff is the acceptance test; anything else is a determinism bug.
- `STAMP.tsv`'s `render_fingerprint` is the cheap form of that test: it hashes
  the manifest's name/sha/status columns, so a round whose fingerprint matches
  the previous round is a heartbeat (the nightly's commit body says so and the
  index row shows `changed=0`) rather than fifteen "renderer moved" commits
  nobody reads.
- Per-file cap 1 MiB (larger renders become `oversize`, not committed) and
  `golden-render.sh` never stages: text only, one commit per backend per
  round, and the record gets its own pre-commit guard.

## Publishing a round (gmatht/sh2examples)

```
harness/golden-render.sh --backend rust --jobs 8     # writes a set under the record root
harness/golden-index.sh                              # regenerate INDEX.tsv (derived)
harness/golden-verify.sh rust                        # prove the set before publishing
harness/golden-diff.sh rust --rev HEAD              # that round's change, per file
harness/golden-diff.sh rust                         # the set's own stamp and counts
cd $SH2_GOLDEN_REPO                                  # the clone of gmatht/sh2examples
git add -A sets INDEX.tsv
git commit -m "sets: $(date -u +%F) round"
git push origin main
```

`INDEX.tsv` is the correlation table (backend, sh2perl sha, corpus sha,
counts); `sets/` is the corpus itself. A set directory and its `INDEX.tsv` row
land in the **same** commit — a row without its files is a broken reference,
which is what the old release-asset design produced whenever the upload failed.

## The nightly round (cron, 03:14)

`harness/golden-nightly.sh` is installed as

```
14 3 * * * HOME=/home/john /home/john/src/sh2loop/harness/golden-nightly.sh >>/home/john/src/sh2loop/loop-golden.log 2>&1
```

(install idempotently with `harness/golden-nightly.sh --install-cron`; every
path in the line is derived from the script itself, so it is machine state,
not in git — re-run it if the tree moves, the same rule as
`reap-orphan-examples.sh`.)

The round needs nothing but `git`: it **commits the sets and `INDEX.tsv` and
pushes**, which is the whole publication. There is no tarball and no release
asset, so no `gh` and no second upload that can fail after the index landed.

It takes `.golden-nightly.lock` (no two rounds, and no round racing a
hand-run `golden-render.sh`), fast-forwards its clone of `gmatht/sh2examples`
(refusing to publish over local commits someone made by hand), renders every
backend `--jobs 2` (this box wedges on IO when several compiles overlap) under
**one round id** (`--round`, the night's own timestamp, so all fifteen set_ids
share a key), regenerates `INDEX.tsv`, and commits the round with a body that
says what happened per backend:

```
backend    range                        bytes  change
rust       f54b268..c62510f (2 commits) 1,581,842  439 changed / 117 unchanged
           changed: 001_hello, 012_arith, ... (+434 more)
python     c62510f..c62510f (0 commits)   975,408  heartbeat: renders unchanged
```

The `range` is `sh2perl_base_sha..sh2perl_sha` and its commit count — the thing
a stable set would otherwise lose (the tree only shows the tip, so nothing said
whether 439 changed renders were one lowering or three rounds' worth).
"heartbeat" means `render_fingerprint` equals the previous round's: the record
advanced, the text did not, and the index row still proves the box was alive.
The round is also tagged `round/<utc>`, so `--rev round/<utc>` names a state
instead of HEAD~N arithmetic.

Trial runs: `harness/golden-nightly.sh --dry-run --backends fish --limit 3`
(renders, publishes nothing, and restores the record clone — nothing staged
and no set left behind, so a trial cannot feed a row for an unpublished set
into the next real round).
