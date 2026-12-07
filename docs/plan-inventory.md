# Plan inventory — 8-class Rust idiom plan

Source of truth: the approved plan in this thread (8 classes of non-idiomatic
Rust still emitted), cross-checked against `PLAN.md` revision history
(v145–v158) and the live tree at HEAD.

Baseline captured before this inventory: `baseline-failures.txt` (66 failures).

## Deliverables

### Done (committed)
| Deliverable | Commit(s) | Notes |
|---|---|---|
| Manifest expansion (25 renderable nodes) | f13ea25f3 | Rust manifest declares all text/fs nodes |
| Subshell isolation (no write propagation) | c81efa90b | collect_scalar_writes_expr snapshots assign writes |
| `local` dynamic scoping restore | f2d360e0a | RefCell<Option<T>> slot, restore via .take() |
| fs-lift: FsSameFile, FsNewerThan, FsModifiedSinceRead, FsCommand | (in tree) | declared + rendered |
| text-filter-lift: TextFilter | (in tree) | declared + rendered |
| All 14 text nodes rendered for Rust (Split, ArrayLen, WordCount, CharTranslate, PathName, SubStrExtract, TakeLines, RegCount, StringTrim, StringAffix, CutsetTrim, RepeatStr, AffixStrip, NewlineStrip, CaseTransform, FieldExtract, StrLen, StringContains) | (in tree) | manifest↔renderer agreement test passes |
| SortLines / UniqLines rendered | (in tree) | |
| Standalone `sort FILE` lowering | fd12802c4 + b4c639d6 | file `source` field; byte-identical to bash |
| Standalone `uniq FILE` lowering | 1b05361a0 + 464e1e49 | file `source` field; byte-identical to bash |
| SortLines `-u` numeric dedup fix | fd12802c4 | compares by numeric key when -n set |

### Refused (by design, documented in planner.rs)
| Deliverable | Reason |
|---|---|
| RegSub | `std` has no regex engine (POSIX BRE/ERE with backrefs) |
| RegexpFind | same as RegSub |
| tee | error text environment-dependent |
| ReadLine | drops `$?`; rendered inline natively instead |
| CutAt | not a manifest node on any backend; measured regression |

### Deferred (not implemented)
| Deliverable | Scope | Blocker |
|---|---|---|
| fs.* node family for remaining commands (mktemp, sleep, and uncovered stat predicates: freg, fdir, dirname_args, fsym, fowner, fgroup, mtime, fnewer, uid, gid, hostname, basename_args) | new node specs + transforms + manifests + render arms across 9 backends | large; needs dedicated slice |
| argv-spawn (replace `bash -c` string shells with argv where first word statically visible) | Exec node / `__sh_spawn` helper changes across backends | touches helper body + IR node; ~78 programs |
| Class-8 structural cleanup (per-variable `thread_local!` → single map; `__SH_RC` removal; de-golf names) | deep emitter refactor | high regression risk |
| Standalone `wc FILE`, `tail FILE`, `cat FILE` | lower_stmt arms + node source fields | not yet attempted |

## Acceptance-criteria cross-check
- cargo build --lib clean: **PASS**
- cargo test no NEW failures vs baseline (66): **PASS** (0 new; 1963 pass)
- harness/node-spec-check.py 0 errors: **PASS** (48/0/0)
- idiom census spawn/helper reduction: **PARTIAL** (151 spawns unchanged; slices target rare standalone-file shapes)
- end-to-end compile+run byte-identical to bash: **PASS** (sort, uniq verified)

## Baseline
- `baseline-failures.txt`: 66 failures (pre-existing).
- No source edits made during this inventory pass.
