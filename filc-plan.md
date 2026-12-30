# Fil-C Qt/KDE port plan

Status: active, 2026-12-25.

Goal: make Qt 6.10.2, KF6, and Plasma run under Fil-C.
Base source: `../qt32/stock-qt` (Qt 6.10.2 qtbase, commit `000d6c62`), read-only.
Binding rule (`AGENTS.md`): do not lower C++ to C. Transform C++ source to
Fil-C-compatible C++, then compile with `fil++`.

Do not modify `../qt32`, `../v32`, or `../kde-p32l64`. Use clean copies or
read-only inspection. Do not start a full Qt build until the crash below is
understood and the first patches are reviewed.

## Current crash evidence (P32L64 gate)

The P32L64 desktop gate reports a real shell crash, not a gate-script error:

```text
./gates/start-kde32.sh
kde32: shell CRASHED [child stopped by signal 11 (Segmentation fault) at rip 0x64fafc0]
KCrash=1 restarts=1 exec-fail=0 exit=1
log: /home/john/src/kde-p32l64/build/kde32-run/shell.log
```

From `shell.log`:

```text
child stopped by signal 11 (Segmentation fault) at rip 0x64fafc0 rsp 0x41ffc4a0
fault address 0x38
```

`addr2line` maps `0x64fafc0` to
`QCoreApplication::notifyInternal2(QObject*, QEvent*)`. The instruction at
that address loads `0x38(%rax)`; it faults at `0x38`, so `rax` was zero. The
call just before it is `QtObjectArena::QObjectRef::privData()`. The immediate
fault is therefore a null result from the object-arena lookup, or a null
receiver. It is not directly one of the integer-tag sites in the scanner
report.

The shell gets far: panels, QML windows, and applets load before the crash.
The `Cannot load ... into a statically linked Qt library` plugin warnings are
a separate limitation and are not this crash. The second KCrash crash is
probably fallout from the first; confirm before treating it as a second bug.

## Scanner baseline (historical)

The original baseline came from a legacy Python scanner that was removed
after the Go scanner parity corpus became the oracle. Current scanner:
`sh2perl/frontends/cpp-sh-go --filc-scan` (see
`harness/filc/filc-scan-report.md` and
`sh2perl/frontends/cpp-sh-go/testdata_filc/`).

The legacy result was 24 site rows in 16 files. Patterns:

- `local-roundtrip`: `qmalloc.cpp:55`
- `pointer-or-id-field`: `qabstractitemmodel.h:134,135`
- `tagged-integer-field`: `qobject_p_p.h:49`, `qproperty.cpp:51,109,135,162`,
  `qpropertyprivate.h:267,312,358`, `qvariant.h:146`, `qreadwritelock.h:123,168`,
  `qtaggedpointer.h:122`
- `direct-expr-roundtrip`: `qproperty.h:854`, `qreadwritelock.cpp:214,392`,
  `qxcbnativeinterface.cpp:303`
- `function-boundary`: `qproperty_p.h:472`, `qthread_p.h:137,152`
- `alignment-roundtrip`: `qarraydata.h:169`, `qpaintengine_raster.cpp:3559`

The old scanner was heuristic. Use scanner rows to guide changes, not as
proof. Rows marked `unproven`, `returned-pointer`, or `passed-pointer` need
source confirmation.

## Can / should / when

### 1. Diagnose the `notifyInternal2` crash — yes, now

Can: yes. Should: yes, before a broad rewrite. The gate script works; the
blocker is the crash. Run with `--no-respawn --timeout 20`, catch `SIGSEGV`
in `gdb`, get the caller stack, and print `receiver`, `event`, and the
`QObjectRef`/arena entry. Decide whether `receiver` is null or the arena lost
the object entry. Check whether the KCrash restart crash is only fallout.
Do not edit Qt source for this until the stack proves the cause.

Owner: `crash-triage` (read-only). Output:
`harness/filc/crash-notifyinternal2.md`.

### 2. Tagged pointer classes — yes, after crash triage or in parallel

Can: yes, in a separate patch. Should: yes, first transform batch. Start with
`QTaggedPointer` and `QPropertyObserver`, then `QReadLocker`/`QWriteLocker`.
Store the tagged pointer in a pointer-typed field (for example `void *`, not
`quintptr`). Replace integer tag math with `<stdfil.h>` helpers (`zmkptr`,
`zandptr`, `zorptr`, `zxorptr`, `zretagptr`). Keep classes and templates as
C++.

Owned Qt files: `qtaggedpointer.h`, `qproperty.cpp`, `qproperty.h`,
`qproperty_p.h`, `qpropertyprivate.h`, `qreadwritelock.cpp`,
`qreadwritelock.h`. Do not touch `qobject_p_p.h` or `qthread_p.h`; the
atomics owner owns them.

Owner: `tagged-pointers`. Output:
`harness/filc/patches/0001-tagged-pointers.patch` and
`harness/filc/tagged-pointers.md`.

### 3. Tagged values in atomics — yes, with or just after item 2

Can: yes, in a separate patch. Should: yes. The main concrete sites are
`TaggedSignalVector` and `std::atomic<quintptr> data` in
`BindingStatusOrList`. Use pointer-typed storage and pointer atomics while
keeping the tag in the pointer value. Do not convert tagged pointers through
named integer locals or integer fields.

Owned Qt files: `qobject_p_p.h`, `qthread_p.h`. Do not touch the property or
read-write-lock files owned by item 2.

Owner: `atomics`. Output: `harness/filc/patches/0002-atomics.patch` and
`harness/filc/atomics.md`.

### 4. `QModelIndex` pointer-or-id field — yes, later

Can: yes, design and draft patch now. Should: yes, after items 2 and 3.
`QModelIndex` holds either a pointer or an integer id. Handle the two cases
separately; do not pretend an integer id is a pointer at runtime.

Owned Qt files: `qabstractitemmodel.h`, `qabstractitemmodel.cpp`,
`qabstractitemmodel_p.h`. Confirm any additional caller files before
editing; list them in the report.

Owner: `qmodelindex`. Output:
`harness/filc/patches/0003-qmodelindex.patch` and
`harness/filc/qmodelindex.md`.

### 5. Alignment round trips — yes, in parallel or after item 2

Can: yes, in a separate patch. Should: yes, smaller and lower risk. Fix
pointer→integer→pointer alignment paths in `qmalloc.cpp` and
`qcontiguouscache.cpp` first. Also check the scanner sites in `qarraydata.h`
and `qpaintengine_raster.cpp`, since they use the same pattern. Confirm
whether `qcontiguouscache.cpp` has a real site before changing it; the
current scan did not report one.

Owned Qt files: `qmalloc.cpp`, `qcontiguouscache.h`, `qcontiguouscache.cpp`,
`qarraydata.h`, `qpaintengine_raster.cpp`.

Owner: `alignment`. Output:
`harness/filc/patches/0004-alignment.patch` and
`harness/filc/alignment.md`.

### 6. Full rewrite from the scanner report — no, not yet

Can: not now. Should: not until the crash is explained and items 2–5 are
reviewed one at a time. A full rewrite now would make the crash and patch
review harder. Instead, audit the 24 scanner rows, confirm or reject each,
and record exact evidence. Keep `qxcbnativeinterface.cpp:303` and
`qproperty.h:854` in the audit until proven or rejected.

Owner: `scan-verify` (read-only, no Qt edits). Output:
`harness/filc/scanner-audit.md`.

## Execution rules for all owners

1. Read `../qt32/stock-qt` only. Never edit it.
2. Write only your assigned output paths. Put temporary copies under
   `/tmp`, not in the project.
3. Produce unified diffs rooted at qtbase (`a/src/...`, `b/src/...`).
   Make each patch apply to clean stock source with `patch --dry-run -p1`.
4. Do not build all of Qt. Do not commit. Do not edit another owner's files.
5. Report changed files, checks run, what failed, and what remains unproven.
6. After all reports: review patches, apply one at a time to a clean Fil-C
   working copy, run the scanner after each, then build and run the smallest
   relevant smoke gate.

## Subagent results (2026-12-25)

1. **Crash triage** — `harness/filc/crash-notifyinternal2.md`.
   The 22:27 crash log predates the current 22:35 `plasmashell`. The
   current tree already has patch 0036 with a null guard in
   `notifyInternal2`. The receiver was non-null (`0x17bf85d0`), but its
   `d_ptr` ref was zero; its first word was not a Qt vtable pointer. This
   points to a stale `QObject *` left in a `QTimerInfoList` timer entry.
   The second signal is KCrash re-raising the first fault. Next: verify the
   guard with a safe virtual run, then fix the missing timer unregistration
   at the owner. Do not treat the guard as the lifetime fix.

2. **Tagged pointers** — `harness/filc/patches/0001-tagged-pointers.patch`,
   `harness/filc/tagged-pointers.md`. Seven files changed. Tagged storage is
   pointer-typed; tag math uses `<stdfil.h>` helpers. Reported checks:
   Fil-C headers syntax-only pass, object compile at `-O0` pass, standalone
   Fil-C tag/lock tests pass, patch dry-run pass. The patch also covers the
   missed `qproperty_p.h:464-465` site. Follow-ups: `qproperty.h:854`
   consumer in QtDeclarative/QML and friend access to `QPropertyBindingData::d_ptr`.
   No full Qt build or runtime test.

3. **Atomics** — `harness/filc/patches/0002-atomics.patch`,
   `harness/filc/atomics.md`. `TaggedSignalVector` and
   `BindingStatusOrList` now use pointer storage and pointer atomics.
   Reported checks: patch dry-run, Fil-C syntax-only compile, scanner
   zero rows on the two files, standalone pointer-atomic probes at `-O0`.
   Follow-ups: `<stdfil.h>` include is unconditional; `operator uintptr_t()`
   stays for compatibility; no full Qt build or runtime test.

4. **`QModelIndex`** — `harness/filc/patches/0003-qmodelindex.patch`,
   `harness/filc/qmodelindex.md`. Adds `const void *p` and keeps `quintptr i`.
   Pointer indexes return `p`; id indexes return `nullptr` from
   `internalPointer()` and keep `internalId()`. The patch now includes the
   coordinated callers: `qvariant.h`/`qvariant.cpp` size/noexcept,
   `qidentityproxymodel.cpp`, `qabstractproxymodel.h`/`.cpp` id overload,
   `qtransposeproxymodel.cpp`, and `qconcatenatetablesproxymodel.cpp`. Nine
   files total. Reported checks: patch dry-run against stock,
   scanner zero rows for these files. `QModelIndex` grows from 24 to 32
   bytes on LP64, so `QVariant` allocates it on the heap. No full Qt build or test.

5. **Alignment** — `harness/filc/patches/0004-alignment.patch`,
   `harness/filc/alignment.md`. Changes `qmalloc.cpp`, `qarraydata.h`, and
   `qpaintengine_raster.cpp`. `qcontiguouscache.h/.cpp` have no real site.
   Reported checks: patch dry-run, isolated Fil-C test at `-O0` and `-O2`
   pass, stock source unchanged. No full Qt build.

6. **Scanner audit** — `harness/filc/scanner-audit.md`. 21 of 24 rows are
   inside items 2-5. `qxcbnativeinterface.cpp:303` is a false positive: a
   32-bit X11 timestamp converted to `void *`, with no pointer origin.
   `qvariant.h:146` is a real tagged-pointer gap with no owner yet.
   `qproperty.h:854` is a real pointer-plus-flag round trip, but its
   dereference is unproven in qtbase. The missed `qproperty_p.h:464-465`
   site is fixed by patch 0001. Several scanner dereference fields are weak
   or wrong; use the audit table.

## Fil-C x64 qtbase port (started 2026-12-25)

Working copy: `/home/john/src/qt-filc/qtbase` is a clean export of
`../qt32/stock-qt` HEAD (`v6.10.2`) with patches 0001-0007 applied. Build
tree: `/home/john/src/qt-filc/build`. Logs: `/home/john/src/qt-filc/logs`.
`../qt32` was not modified.

Toolchain: `harness/filc/filc-qt.cmake` uses
`/home/john/filc-0.687-linux-x86_64/build/bin/filcc/fil++`. CMake and Ninja
are from `/home/john/src/v32/.tools`. Host tools (moc/rcc/qmake) come from
`-DQT_HOST_PATH=/home/john/src/qt32/qtbase/build` because the toolchain sets
`CMAKE_SYSTEM_NAME=Linux` (cross-style detection). Configure uses a static,
minimal build (Core first; Concurrent, Network, Sql, Xml, and Testlib
configured; GUI/widgets/DBus/OpenSSL/ICU/GLib/XCB/Wayland/zstd off;
`-DFEATURE_forkfd_pidfd=OFF`).

Result: all configured targets (`Core`, `Concurrent`, `Network`, `Sql`,
`Xml`, and `Test` / `libQt6Test.a`) now build clean with `fil++`; the last
full build (`logs/all-targets-rebuild-2.log`) returned rc=0. The QtCore
smoke test `harness/filc/qtcore-smoke.cpp` compiles, links and runs with
exit 0:

```text
hello 42 hello bytes=5 random=... indexValid=0 variantIndex=QModelIndex
```

Checked-in smoke tests live under `harness/filc/` (`qtcore-smoke.cpp`,
`qtconcurrent-smoke.cpp`, `qtnetwork-smoke.cpp`, `qtsql-smoke.cpp`,
`qtxml-smoke.cpp`, `qttest-smoke.cpp`). Build and run each with
`harness/filc/smoke.sh <name>` (`core`, `concurrent`, `network`, `sql`,
`xml`, `test`, or `all`); all six pass with exit 0. The SQL smoke imports the
static `QSQLiteDriverPlugin` and runs an in-memory create/insert/select query;
`QSQLITE` is present and returns `7 / "filc"`.

SQLite driver plugin: configure has `FEATURE_sql_sqlite=ON` and
`FEATURE_system_sqlite=OFF`; targets `QSQLiteDriverPlugin` and
`QSQLiteDriverPlugin_init` build clean with bundled `sqlite3.c` under Fil-C
(`logs/sqlite-build-2.log`, rc=0), producing
`build/plugins/sqldrivers/libqsqlite.a`. No plugin source change was needed.
The big `sqlite3.c` compile is slow under Fil-C.

Patch 0005 (`harness/filc/patches/0005-qtcore-filc-bringup.patch`, 15
files) holds the bring-up fixes. It applies with `patch --dry-run -p1` on
top of patches 0001-0004. Grouped by owner:

- `qvariant-tagged` (`qvariant.h/.cpp`, `qvariant_p.h`): replaced the
  `quintptr` packed `is_shared`/`is_null`/`packedType` bitfields with a
  pointer-typed tagged field using `zorptr`/`zandptr`/`zretagptr`. Scanner
  no longer reports `qvariant.h`; `sizeof(QVariant)` stays 32.
- `qfutex-fix` (`qfutex_linux_p.h`): guarded missing `<asm/unistd.h>` and
  `<linux/futex.h>` with `__has_include` and local FUTEX UAPI constants.
- `qfilesystem-fix` (`qfilesystemengine_unix.cpp`): guarded `<linux/fs.h>`
  and added fallback `FICLONE`/`BLKGETSIZE64` ioctl constants.
- `qprocess-vfork` (`qprocess_unix.cpp`): under `__FILC__`, disabled vfork
  and the weak `__interceptor_vfork` reference; `QProcess` uses `fork()`.
- `qrandom-atrandom` (`qrandom.cpp`): skipped `getauxval(AT_RANDOM)`
  pointer reconstruction under `__FILC__`; uses the system entropy fill.
- `qeventloop-locker` (`qeventloop.h/.cpp`): stored `QEventLoopLocker::p`
  as `void *` with tag bits via `zorptr`/`zandptr`.
- `qsimd-cpuid`, `qsimd-xgetbv`, `qsimd-valgrind` (`qsimd.cpp`): under
  `__FILC__`, used direct `cpuid`/`xgetbv` output constraints and disabled
  the Valgrind client-request inline asm.
- `pcre2-forkfd` (`pcre2/CMakeLists.txt`, `forkfd_linux.c`): disabled
  bundled PCRE2 JIT (`PCRE2_DISABLE_JIT`, no `mmap(PROT_EXEC)`) and made
  `system_forkfd_availability()` return -1 under `__FILC__` so QProcess uses
  the fork path instead of raw `clone(CLONE_VFORK|CLONE_VM)`.
- `testlib-perf` (`testlib/qbenchmark_p.h`): disabled
  `QTESTLIB_USE_PERF_EVENTS` under `__FILC__` to avoid missing `<linux/*>`
  headers.
- `simd-overread` (`qbytearray.cpp`, `qstring.cpp`): disabled the
  unguarded 16-byte SSE4.1 load in `qstricmp` and the aligned SSE2
  `qustrlen` path under `__FILC__` to avoid Fil-C bounds panics on short
  strings.

Scanner after patch 0005: only `qreadwritelock.cpp:215,394` (intentional
`zmkptr` tag updates) and the `qxcbnativeinterface.cpp:303` false positive
remain. Audit: `harness/filc/qtbase-filc-audit.md` lists remaining blockers
(Testlib Valgrind client requests, Network netlink and GUI kernel headers,
`qeventloop.h`/`qrandom.cpp` are now fixed, and tests that access private
`QVariant::Private` fields directly).

Fresh-eyes simplification pass on patches 0001-0005 removed:
- the duplicate `__FILC__` early return in `system_vforkfd()`;
- the dead `BLKGETSIZE` fallback constant;
- the unused 4-argument `TaggedSignalVectorAtomic::compare_exchange_strong`
  overload;
- the unused `FILC_QT` CMake clause (compiler-name match remains);
- the extra `!defined(__FILC__)` condition in `qsimd.cpp` (`RUNNING_ON_VALGRIND`
  is already absent under Fil-C);
- the ambiguous `createSourceIndex(..., quintptr)` overload, renamed to
  `createSourceIndexFromId`;
- repeated QVariant flag updates, factored into one `Private::setFlag`.
The updated series 0001-0007 applies with `patch --fuzz=0 -p1` from stock
and reproduces the live tree exactly (`diff -rq` clean). A second fresh-eyes
pass on 0001-0006 removed the redundant `TaggedSignalVector` explicit
`operator bool()` and the extra `QTaggedPointer::d` default member
initializer; patch 0006 was already minimal and stayed unchanged.

Patch 0006 (`harness/filc/patches/0006-remaining-targets-filc.patch`, 3
files) holds the runtime fixes found while smoking the remaining targets:
- `qthread_unix.cpp`: under `__FILC__`, pass the thread name as a pointer to
  variadic `prctl(PR_SET_NAME, ...)` instead of casting it to `unsigned long`,
  which drops the Fil-C pointer capability.
- `qtestcrashhandler_unix.cpp/.h`: under `__FILC__`, skip `sigaltstack()`
  (Fil-C rejects syscall 131) and guard the alternate-stack helper and field
  to avoid unused warnings.

Patch 0007 (`harness/filc/patches/0007-tst-qvariant-filc.patch`, 1 file)
updates `tests/auto/corelib/kernel/qvariant/tst_qvariant.cpp` to call
`isShared()` instead of reading the removed `.is_shared` field directly.

## Order

1. Fil-C qtbase remaining targets (Concurrent, Xml, Sql, Network, Testlib)
   build clean and the checked-in smokes under `harness/filc/` pass; keep
   GUI/widgets/plugins off
   until the UAPI header shim or per-file `__FILC__` fallbacks are in place.
2. Before building tests, fix Testlib Valgrind inline asm if reached.
   `tests/auto/corelib/kernel/qvariant/tst_qvariant.cpp` now uses the new
   QVariant flag methods (patch 0007); note it also needs QtGui, which the
   current minimal configure does not build.
3. P32L64 line: `crash-triage` still owns the stale timer root cause.
   Decide the QML follow-up for `qproperty.h:854`.
4. Scan-verify: no full rewrite until all reviews finish.
