# M6 bucket list (survey findings → implementation buckets)

## Found repo layout (exact paths)
- `./harness`
- `./reports`
- `./sh2perl`
- `./sh2perl/src/python_backend.rs`
- `./sh2perl/src/python_backend/w6_tests.rs`
- `./sh2perl/src/python_backend/w7_tests.rs` — exists
- `./sh2perl/src/shir_passes/run_spec.rs` — exists
- `./sh2perl/src/shir_passes/fs_predicate.rs` — exists
- `./harness/py-golden-shapes.txt` — exists
- `./harness/py-idiom-census.sh` — exists
- `./harness/py-idiom-census.json` — exists (committed snapshot)
- `./harness/py-static.sh` — exists
- `./harness/py-static-check.py` — exists
- `./harness/fail-py` — exists (inode, not `fail-py.sh`)
- `./harness/py-determinism.sh` — exists (determinism harness)
- missing as *exact* name: `harness/py-idiom-census.sh` exists; a separate `py-fail.sh` does not exist (closest is `fail-py`)

## Wire-in repo: what is real vs still open

### M6a — herestring seam
- Independent pass exists: `sh2perl/src/shir_passes/run_spec.rs` with `run_spec(',')` / `run_spec_parts(',')` / `run_spec_branch(',')` and a data layout. This is the shared backbone already present.
- Renderer herestring arm: `python_backend.rs` ~7430–7520 already has the `__sh_here([argv…], payload, __out=open(path,…"])` and `__sh_here([argv…], payload)` paths plus the `run_spec` try-first shape and the fallback to `__sh_bash_in(text, pos, env, ((data) + chr(10))).stdout.decode()` at line 13266.
- Loss-of-$? site: the existing dynamic-data herestring renders as `__sh_bash_in({}, {pos}, {env}, (({}) + chr(10))).stdout.decode()` (line 13266), and the `__sh_here` def exists at line 14793; the `__sh_bash_in` def exists at line 15021.
- The `__sh_bash_in` path today wraps `((data) + chr(10))` and calls `.stdout.decode()` — that discards the helper's exit status (loss of `$?`).
- `type_query::is_bash_builtin` is referenced in renderer around lines 2128, 13005.
- Witness file: `sh2perl/src/python_backend/w7_tests.rs` exists (tail read shows assertions that rendered programs contain no `__sh_bash_in(`).
- Shape pins: `harness/py-golden-shapes.txt` already has `063_18_redirect_here_string +\t__sh_here\(\["cat"\], .*__out=open\("/dev/null"` and `063_18_redirect_here_string -\t__sh_bash_in\(`, plus a block noting the third herestring witness is a `__sh_here(argv=["cat"], payload, __out=open("/dev/null","w"))`.
- Census snapshot currently shows `bashReentry 12`, `helperDefs 832`, `helperSites 960`, `idiomDebt 1078`, `todo 51`, `sh_bash_in_defs 0`.
- Plan baseline references (116 / 919 / 2,096 / 1,317 / 66) are the M6-plan snapshot; the current committed corpus snapshot differs and that is fine for planning — we re-measure after the change against the committed census.

### M6b — FsPredicate seam
- Shared pass exists: `sh2perl/src/shir_passes/fs_predicate.rs` has `FsPredicate` enum (`Newer`, `Older`, `SameFile`, `OwnedByUid`, `OwnedByGid`, `ModifiedSinceRead`), `parse(flag)`, `is_binary`, and the rules doc (`-nt` true when a exists and (b missing or mtime(a) > mtime(b)); `-ot` mirror; `-ef` same dev+inode; `-O`/`-G` effective uid/gid; `-N` mtime > atime).
- Renderer already extends the test arm: in `python_backend.rs` ~8690–9040 the native arms cover `-O`/`-G`/`-N` (unary) and `binary_fs_test` for `-nt`/`-ot`/`-ef` via `fs_predicate::parse` + guarded `os.path.exists` + `os.path.samefile` for `-ef`, and the two-operand flags that are not binary (`OwnedByUid`/`OwnedByGid`/`ModifiedSinceRead`) return `None`.
- Witness location: M6b witnesses belong in the same `w7_tests.rs` (or a new witness in that file). The existing `remaining-bash-body-seams.txt` and `py-golden-shapes.txt` show the exec-argv `test` programs (`parse-samefile-operator`, `samefile-operator`, `test-operator-missing`) still render `__sh_bash(... -nt ...)` / `-ot` / `-ef` / `-O` / `-N` / `-G` fall-through, i.e. the native arms are not covering the exec-argv `test` path yet (those programs are the M6b seam).

## Bucket list

### B1 — M6a herestring arm: `run_spec` try-first, `__sh_here` emit, `rc_effect`, fallback preserved
- pattern + location: `python_backend.rs` ~7430–7520 herestring arm + ~13266 dynamic-data path; shared pass `shir_passes/run_spec.rs` already has `run_spec(',')` (try it first).
- target idiomatic form: on a literal-argv herestring with optional fd-1 out target, emit `__sh_here([argv…], (data) + chr(10))` or `…, __out=open(p,"w")`, wrap it in `rc_effect()` so the command’s returncode becomes `$?`, and only fall back to the `__sh_bash_in(text, pos, env, ((data) + chr(10))).stdout.decode()` text path when `run_spec` refuses.
- blast radius / dependencies: touches the herestring emission path only; keeps the `__sh_bash_in` text path as fallback; relies on `run_spec` shape and `rc_effect`. No change to emitters/passes/harness/goldens beyond the listed additions.
- sequencing flags: depends on the shared pass already existing (it does). This is the core M6a implementation bucket.
- doneWhen: rendered herestring witnesses (`parse-herestring`, `063_18_complex_here_string`, `063_18_redirect_here_string`) contain `__sh_here(` and no `__sh_bash_in(` and no `"bash", "-c"`; the loss-of-$? path no longer wins for these shapes; no new `todo(unsupported)` for supported shapes.

### B2 — M6a witnesses + shape pins (`w7_tests.rs` + `py-golden-shapes.txt`)
- pattern + location: `sh2perl/src/python_backend/w7_tests.rs` (exists) for the render → bash AND python3 → equal stdout/exit + no `__sh_bash_in(` / no `bash -c` assertions; shape pins in `harness/py-golden-shapes.txt`.
- target idiomatic form: three herestring witnesses (`063_18_complex_here_string` `tr … <<< "$(…)"`, `parse-herestring` `grep -q hello <<< "hello world"`, and a `… >/dev/null <<< data` case), plus `+ __sh_here\(` / `- __sh_bash_in\(` shape pins for the named programs.
- blast radius / dependencies: reads rendered output and runs the rendered `.py` plus a bash run; pins are text additions to `py-golden-shapes.txt`.
- sequencing flags: depends on B1 (the arm must emit `__sh_here` for these shapes). Shape-pin block already exists for `063_18_redirect_here_string`; extend/affirm the pin block for the other two witnesses.
- doneWhen: each named witness renders with `__sh_here(`, no `__sh_bash_in(`, no `"bash","-c"`; running the rendered `.py` under `python3` and the equivalent bash yields identical stdout and exit code; the two programs’ `+ __sh_here\(` / `- __sh_bash_in\(` pins are present and passing.

### B3 — M6b `FsPredicate` native coverage for `-nt/-ot/-ef/-O/-N/-G` on the exec-argv `test` path (existing shared pass + renderer handoff)
- pattern + location: shared pass `shir_passes/fs_predicate.rs` already has `FsPredicate` + `parse`; renderer `python_backend.rs` ~8690–9040 already spells `-O/-G/-N` and has `binary_fs_test` for `-nt/-ot/-ef`; the remaining gap is that the exec-argv `test` programs (`parse-samefile-operator`, `samefile-operator`, `test-operator-missing`) still fall through to `__sh_bash(... -nt ...)` etc.
- target idiomatic form: the exec-argv `test` path should use the same `binary_fs_test` / unary arms (guarded `os.path.exists`, `os.path.samefile`, `os.stat().st_uid/st_gid`, `st_mtime > st_atime`) so `-nt/-ot/-ef/-O/-N/-G` render native with no bash re-entry.
- blast radius / dependencies: touches the `test` argv rendering path; reuses the shared pass and the already-written renderer arms; no new pass needed here (the pass already exists), only ensuring the exec-argv form actually routes through it.
- sequencing flags: independent of B1; same `w7_tests.rs` witness methodology.
- doneWhen: the three exec-argv `test` programs render with no `__sh_bash(` containing `-nt/-ot/-ef/-O/-N/-G`, and a tmp-dir witness (old/new/missing file) runs bash == python3 with identical stdout/exit and no bash re-entry.

### B4 — `bash -c` / remaining `__sh_bash(` outside M6 scope — report only
- pattern + location: per `remaining-bash-body-seams.txt`, non-M6 sites remain (heredoc body text-path, pipeline/text-to-bash, etc.). There is no fixed `"bash", "-c"` string hit inside `python_backend.rs` in the scan; the remaining bash fall-throughs are the non-herestring seams.
- target idiomatic form: out of M6 scope (M6a/M6b only). Not to redefine/skip/bless.
- blast radius / dependencies: none for M6; these remain as-is.
- sequencing flags: no M6 action; just track so the M6 cut is bounded.
- doneWhen: for M6, “not our problem” — confirm these were not touched and the two out-of-scope failures (`python_backend::w7_tests::an_interpolating_heredoc_is_a_value_not_shell_text`, `fish_backend::tests::interpolated_heredoc_body_rewrites_fish_hostile_expansions`) stay un-blessed.

### B5 — health re-measurement after the change (census, determinism, py-static, shape pins, fail-py)
- pattern + location: `harness/py-idiom-census.sh --json`, `harness/py-determinism.sh`, `harness/py-static.sh --strict` (uses `py-static-check.py`), shape pins in `harness/py-golden-shapes.txt`, fail-py via `harness/fail-py`.
- target idiomatic form: post-change counters reported vs the committed snapshot; the M6 plan’s reported deltas (bashReentry 116→~102, `__sh_bash_in` call sites 26→~12, helperDefs moves by `__sh_bash_in` defs retired minus `__sh_here` defs added) should be confirmed against real census output, not assumed.
- blast radius / dependencies: runs the census harness after the B1/B2/B3 change; no code change in the harness itself.
- sequencing flags: after B1/B2/B3, before any commit/push/PR/merge (which the plan does not authorize for M6).
- doneWhen: census JSON re-run shows real `bashReentry`, `__sh_bash_in` call sites, `helperDefs`, `helperSites`, `idiomDebt`, `todo`; determinism A≠B 0 / A≠C 0; `py-static.sh --strict` 0 findings / 0 syntax; shape pins unchanged except the intended `+ __sh_here\(` / `- __sh_bash_in\(` additions; `fail-py` still 546 pass / 3 fail / 7 skip with the same three skip names; and the two out-of-scope failures are untouched.

## Not found / explicitly absent
- no exact `harness/py-fail.sh` exists (closest is `harness/fail-py` inode).
- no fixed `"bash", "-c"` literal inside `python_backend.rs` (scan returned no fixed hit).
- no `sys.stdout.write(__sh_bash_in(…).stdout)` fixed-string hit inside `python_backend.rs` in scan; the loss-of-$? path instead is the `__sh_bash_in(text, pos, env, ((data) + chr(10))).stdout.decode()` herestring path.
- a separate `python_backend/m6_verifier.rs` (repo root-style) is not present under `sh2perl/src`; the M6 verifier shape lives in `sh2perl/src/python_backend/w7_tests.rs` and a `sh2perl/backends/go/src/python_backend/m6_verifier.rs` artifact seen in snapshots.

If you want, I can turn this bucket list into the concrete edits (B1–B3) next and then re-run the census/determinism/py-static/shape-pin checks.
