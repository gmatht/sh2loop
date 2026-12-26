# Fil-C qtbase port audit

Read-only audit of `/home/john/src/qt-filc/qtbase` and
`/home/john/src/qt-filc/build`, 2026-12-25. No Qt source or build files were
changed. Fil-C root: `/home/john/filc-0.687-linux-x86_64`.

Current configure: static release build, QtCore plus Concurrent, Network, Sql,
Xml, Testlib. GUI, Widgets, D-Bus, OpenSSL, ICU, GLib, XCB, Wayland, zstd,
egl/opengl/vulkan are off. QtCore build reached 292/297 targets; the four
failures are `qfutex_linux_p.h` (`asm/unistd.h`), `qfilesystemengine_unix.cpp`
(`linux/fs.h`), and `qprocess_unix.cpp` (`vfork`). Those are assigned to
sibling agents. This audit covers the rest.

## Priority 0: real runtime capability losses missed by the scanner

### 1. `QRandomGenerator` reconstructs `AT_RANDOM` from an integer

`src/corelib/global/qrandom.cpp`:

- lines 248-250 (`fallback_fill`): `ulong auxvSeed = getauxval(AT_RANDOM);`
  then `memcpy(end, reinterpret_cast<void *>(auxvSeed), 16);`
- lines 1289-1291 (`qt_initial_random_value`):
  `auto at_random_ptr = reinterpret_cast<size_t *>(getauxval(AT_RANDOM));`
  then `qFromUnaligned(..., at_random_ptr)`.

Fil-C declares `unsigned long getauxval(unsigned long)` in
`pizfix/include/sys/auxv.h:11` and defines `AT_RANDOM = 25` in
`pizfix/include/elf.h:1032`. `FEATURE_getauxval:BOOL=ON` in the current
configure. So these branches are active: a pointer returned by the libc is
turned into `ulong` and back into a pointer, then read. That loses the Fil-C
capability and can panic during start-up or first random use.

Fix: under `__FILC__`, do not read `AT_RANDOM` this way. Either skip the
`AT_RANDOM` block in `fallback_fill()` and `qt_initial_random_value()` (the
normal system fill path uses `getrandom()`), or replace the 16 bytes with a
call to `getrandom()` (declared in Fil-C headers). The `AT_BASE` and
`AT_SYSINFO_EHDR` uses only fold integer address bits into a seed and do not
dereference the result; they are safe as long as they stay integer-only.

### 2. `QEventLoopLocker` stores a tagged pointer in `quintptr`

- `src/corelib/kernel/qeventloop.h:87-90`:
  `quintptr p;`, `Type type() const { return Type(p & TypeMask); }`,
  `void *pointer() const { return reinterpret_cast<void *>(p & ~TypeMask); }`.
- `src/corelib/kernel/qeventloop.cpp:431-435`:
  `QEventLoopLocker::QEventLoopLocker(void *ptr, Type t) noexcept :
  p{quintptr(ptr) | quintptr(t)}` and `visit()` dereferences `pointer()`.

This is the same pointer-plus-low-bit-tag pattern as the patched
`QPropertyBindingData`/`QReadWriteLock` code, but the scanner did not report
it. It is public API (used by applications, not internally in qtbase). Fix by
storing the pointer in a pointer-typed field (`void *p`) and using
`zorptr`/`zandptr` (or split into `void *ptr` and an `enum class Type` field)
so `visit()` gets a valid capability. The move constructor's
`std::exchange(other.p, 0)` must then use `nullptr`.

## Priority 1: current and next-batch compile blockers

### 3. Linux kernel headers (`<linux/*>`, `<asm/*>`)

Fil-C's musl include tree has no `linux/` or `asm/` directory. Full list in
`src` (excluding `3rdparty`), grouped by module and current build status:

**Core (current build):**

- `src/corelib/thread/qfutex_linux_p.h:23,26` — `<asm/unistd.h>`,
  `<linux/futex.h>`. Fails `qsemaphore.cpp`, `qmutex.cpp` and other futex
  users. `sys/syscall.h` already provides `SYS_futex`/`__NR_futex` in Fil-C
  (`bits/syscall.h:203,563`); only the `FUTEX_*` constants and
  `FUTEX_PRIVATE_FLAG`/`FUTEX_BITSET_MATCH_ANY` are missing. Guard these
  includes under `#ifndef __FILC__` and define the needed Linux UAPI constants
  locally, or use a UAPI include shim (below).
- `src/corelib/io/qfilesystemengine_unix.cpp:65` — `<linux/fs.h>` for
  `FICLONE` and block-device `BLKGETSIZE*`. `FICLONE` already has a fallback
  at lines 68-69; `BLKGETSIZE64`/`BLKGETSIZE` are optional via `#ifdef`. Guard
  the include (or define the constants) under `__FILC__`.
- `src/corelib/io/qfilesystemwatcher_inotify.cpp:32` — `<linux/types.h>` is
  inside `#if defined(QT_NO_INOTIFY)`, so it is not compiled now
  (`FEATURE_inotify=ON`). It would fail if inotify is disabled. Remove or
  guard it, or rely on `<sys/inotify.h>` types.
- `src/corelib/io/qstorageinfo_linux.cpp:23` — comment only; no include.

**Network (not active now):**

- `src/network/kernel/qnetworkinterface_linux.cpp:17-22` —
  `<asm/types.h>`, `<linux/if.h>`, `<linux/if_arp.h>`, `<linux/netlink.h>`,
  `<linux/rtnetlink.h>`, `<linux/wireless.h>`.
- `src/network/kernel/qnetworkinterface_unix_p.h:39` — `<linux/if.h>` only
  when `QT_CONFIG(linux_netlink)`.

`FEATURE_linux_netlink:BOOL=OFF` in this build, so
`qnetworkinterface_unix.cpp` (the `getifaddrs`/`net/if.h` path) is used
instead. Keep netlink off until a UAPI shim exists. `getifaddrs` and
`if_nametoindex` are present in Fil-C headers.

**Testlib (next batch, enabled now):**

- `src/testlib/3rdparty/linux/perf_event_p.h:18-20` includes `<linux/types.h>`,
  `<linux/ioctl.h>`, `<asm/byteorder.h>`.
- `src/testlib/qbenchmark_p.h:22-23` defines `QTESTLIB_USE_PERF_EVENTS` on all
  Linux builds, and `src/testlib/qbenchmarkperfevents.cpp:8,18-20` includes
  that header and is listed in `src/testlib/CMakeLists.txt:27` always. Testlib
  will therefore fail to compile unless this is fixed. For the first port,
  exclude perf events under `__FILC__` in `qbenchmark_p.h` (the whole
  `qbenchmarkperfevents.cpp` body is inside `#ifdef
  QTESTLIB_USE_PERF_EVENTS`), or add the Linux UAPI headers.

**GUI / platform plugins (not active now; next GUI batch):**

- `src/gui/opengl/platform/egl/qeglconvenience.cpp:10` — `<linux/fb.h>`.
- `src/platformsupport/devicediscovery/qdevicediscovery_static.cpp:17`,
  `qdevicediscovery_udev.cpp:16` — `<linux/input.h>`.
- `src/platformsupport/fbconvenience/qfbvthandler.cpp:18` — `<linux/kd.h>`.
- `src/platformsupport/input/evdevkeyboard/qevdevkeyboardhandler.cpp:23`,
  `evdevmouse/qevdevmousehandler.cpp:23-24`,
  `evdevtablet/qevdevtablethandler.cpp:16`,
  `evdevtouch/qevdevtouchhandler.cpp:25` — `<linux/input.h>`, `<linux/kd.h>`.
- `src/plugins/platforms/eglfs/api/qeglfsdeviceintegration.cpp:27`,
  `eglfs/deviceintegration/eglfs_mali/qeglfsmaliintegration.cpp:9` —
  `<linux/fb.h>`; `eglfs_kms_vsp2/qlinuxmediadevice.h:7` —
  `<linux/v4l2-mediabus.h>`.
- `src/plugins/platforms/linuxfb/qlinuxfbscreen.cpp:22,29` — `<linux/kd.h>`,
  `<linux/fb.h>`.

Recommendation: for the Linux-specific headers, either copy the needed
self-contained kernel UAPI headers (`linux/`, `asm/`, `asm-generic/`) from
`/usr/include` into a Fil-C-only include directory and add it with `-isystem`
(never add `/usr/include` itself: it would mix glibc headers with musl), or
define the few needed constants/structs under `__FILC__`. For the first GUI
smoke test, prefer the `offscreen` or `minimal` platform plugins, which have no
kernel-header includes; the current GUI-disabled config already matches that
plan.

### 4. PCRE2 JIT is enabled and tries to allocate executable memory

- `build/config.summary`: `PCRE2 ... yes`, bundled PCRE2.
- `src/3rdparty/pcre2/src/config.h:34-53` defines `SUPPORT_JIT` for x86_64
  unless `PCRE2_DISABLE_JIT` is defined.
- `build/build.ninja:1319` shows the `pcre2_jit_compile.c` compile line with
  `-DHAVE_CONFIG_H -DPCRE2_CODE_UNIT_WIDTH=16` and no `PCRE2_DISABLE_JIT`.
- JIT allocator code uses `mmap(..., PROT_READ | PROT_WRITE | PROT_EXEC, ...)`
  in `deps/sljit/sljit_src/allocator_src/sljitExecAllocatorPosix.c:33,50` (or
  the W^X allocator in `sljitWXExecAllocatorPosix.c`).
- `src/corelib/text/qregularexpression.cpp:1002-1011` calls
  `pcre2_jit_compile_16(...)` when `QT_ENABLE_REGEXP_JIT` is unset (default
  true in release); line 1068 calls `pcre2_jit_stack_create_16(...)`.

`pcre2_jit_compile()` probes the executable allocator and falls back if the
allocation fails (`pcre2_jit_compile.c:14179` onwards), and Qt ignores the
return value, so this may degrade rather than crash. Do not rely on that:
Fil-C `mmap` with `PROT_EXEC` returns `MAP_FAILED`.

Fix: disable JIT at compile time by defining `PCRE2_DISABLE_JIT` for
`BundledPcre2` in `src/3rdparty/pcre2/CMakeLists.txt` (for example
`qt_internal_extend_target(BundledPcre2 DEFINES PCRE2_DISABLE_JIT)`, or guard
it with a `FILC_QT` toolchain variable). With `SUPPORT_JIT` undefined,
`pcre2_jit_compile.c` compiles its stub path
(`#ifndef SUPPORT_JIT return PCRE2_ERROR_JIT_BADOPTION;` around line 14263).
Also set `QT_ENABLE_REGEXP_JIT=0` in smoke-test runs as a runtime safeguard.
There is no Qt configure feature for PCRE2 JIT; it is a compile definition.

### 5. `forkfd` compiles a raw `clone(CLONE_VFORK | CLONE_VM)` path

- `src/corelib/io/forkfd_qt.c` includes `../../3rdparty/forkfd/forkfd.c`,
  which includes `forkfd_linux.c` on Linux.
- Current configure has `FEATURE_forkfd_pidfd:BOOL=ON`.
- `src/3rdparty/forkfd/forkfd_linux.c:158-177` `system_vforkfd()` calls
  `clone(childFn, childStack + sizeof(childStack), CLONE_PIDFD | CLONE_VFORK |
  CLONE_VM | SIGCHLD, token, &pidfd, NULL, NULL)`.
- Fil-C does declare `clone` (`pizfix/include/sched.h:77`), so this compiles.
  Running a C++ child function on a separate stack under `CLONE_VM|CLONE_VFORK`
  is risky for Fil-C TLS/GC/thread state.

Mitigation: use the normal `fork()` path. `forkfd.c:814-827` skips
`system_vforkfd()` when `FFD_USE_FORK` is set, and `qprocess_unix.cpp:369`
sets `FFD_USE_FORK` when `isUsingVfork` is false. The sibling fix for
`qprocess_unix.cpp` should make `usingVfork()` return false under `__FILC__`.
In addition, configure `-DFEATURE_forkfd_pidfd=OFF` for initial bring-up (it
also avoids `sys_clone(CLONE_PIDFD)` in `system_forkfd()`), and verify no
`vforkfd()` call without `FFD_USE_FORK` remains. If any remains, guard
`forkfd_linux.c` to fall back to `forkfd_fork_fallback()` under `__FILC__`.

### 6. Libc/API gaps beyond `vfork`

Checked against `/home/john/filc-0.687-linux-x86_64/pizfix/include`:

- Missing declarations/functions: `vfork`, `statx`, `renameat2`,
  `res_ninit`/`res_n*`, `pthread_clockjoin`, `malloc_trim`, `mallopt`,
  `backtrace`, `getaddrinfo_a`.
- Present: `getifaddrs`, `if_nametoindex`, `getauxval`, `getentropy`,
  `copy_file_range`, `sendfile`, `pipe2`, `eventfd`, `memfd_create`, `dup3`,
  `accept4`, `prctl`, `syscall`, `clone`, `posix_spawn`, `pthread_timedjoin`,
  `pthread_getattr_np`, `pthread_setname_np`, `dladdr`, `dlopen`, `dlsym`,
  `dl_iterate_phdr`, `iconv_open`, `getmntent`, `qsort_r`, `clearenv`,
  `strcasestr`, `execvpe`.

How the missing items are handled today (no compile failure):

- `FEATURE_renameat2:BOOL=OFF`; `qfilesystemengine_unix.cpp:1769` is guarded by
  `#if defined(RENAME_NOREPLACE) && QT_CONFIG(renameat2)`.
- `FEATURE_libresolv:BOOL=OFF`; `qhostinfo_unix.cpp:19-21,104` uses the
  `/etc/resolv.conf` fallback and `qdnslookup_unix.cpp:17` has
  `QT_REQUIRE_CONFIG(libresolv)`, so it is excluded.
- `statx` is absent from Fil-C headers, so `STATX_ALL`/`STATX_BASIC_STATS` are
  undefined; `qfilesystemengine_unix.cpp:96` uses the dummy `struct statx`, and
  the `statx()` code at lines 361-414 is compiled out by
  `#ifdef STATX_BASIC_STATS`.
- `FEATURE_pthread_clockjoin:BOOL=OFF`; `pthread_timedjoin` is on.
- `FEATURE_backtrace:BOOL=OFF` (and `Qt Core: backtrace ... no` in
  `config.summary`), so `qlogging.cpp` does not call `::backtrace`.
- `getauxval` exists but returns `unsigned long`; see Priority 0 item 1 —
  do not cast its `AT_RANDOM` result back to a pointer.

## Priority 2: remaining pointer/tag patterns and scanner gaps

- **`QSemaphore` union holds a pointer and integer atomics** —
  `src/corelib/thread/qsemaphore.h:50-55` aliases `QSemaphorePrivate *d` with
  `QBasicAtomicInteger<quintptr> u`, `u32`, `u64`. On this Linux/Fil-C build
  `futexAvailable()` is `constexpr true` (`qfutex_linux_p.h:39`), so
  `qsemaphore.cpp` always uses `u` and never stores/loads `d`; the union is
  safe only for that reason. If futexes are ever disabled/fallback is used,
  the same union would carry a pointer through integer storage. Consider
  splitting the fields or making the futex path mandatory to keep this
  invariant explicit.
- **Small integer sentinel pointers** — `qmutex.cpp:25`
  (`quintptr(3)`), `qmutex.h:118` (`quintptr(1)`),
  `qreadwritelock.cpp:37-38` (`quintptr(1)/quintptr(2)`). They are compared
  against the state pointers and never dereferenced. Confirm at runtime that
  Fil-C permits creating and comparing these invalid pointers; if not, use
  addresses of static sentinel objects instead.
- **GUI pointer-as-tag/id uses (not reconstructed in qtbase)** —
  `src/gui/kernel/qplatformmenu.cpp:14,29` stores `this` as a `quintptr`
  tag (`qplatformmenu.h:68,117`); `QMenu`/`QMenuBar` pass `QAction *` as tags
  (`qmenu.cpp:268,1566,3589-3597`; `qmenubar.cpp:1180,1215`); platform
  implementations (`qdbusplatformmenu.cpp:252`, `qdbusmenubar.cpp:100`,
  `qwindowsmenu.cpp:601`) only compare tags or use them as map keys and return
  the separately stored item pointer. `qdockarealayout.cpp:217,1107`,
  `qtabbar.cpp:102` (Cocoa only), `qgraphicsscene.cpp:4885` (debug color hash)
  also store pointer bits as IDs without casting back. No pointer
  reconstruction found in qtbase; verify third-party platform plugins keep
  tags opaque.
- **Already covered by patches 0001-0004** — `qproperty.h:854`,
  `qpropertyprivate.h`, `qproperty*.cpp`, `qtaggedpointer.h`,
  `qreadwritelock.*`, `qobject_p_p.h`, `qthread_p.h`, `QModelIndex` and its
  callers, alignment paths. The scanner still reports:
  - `src/corelib/kernel/qvariant.h:146` — real tagged-pointer gap in
    `QVariant::Private::packedType` (being fixed by a sibling; note it was
    missed by the initial item list).
  - `src/corelib/thread/qreadwritelock.cpp:215,394` — intentional `zmkptr()`
    helper calls preserving the capability; not a regression.
  - `src/plugins/platforms/xcb/qxcbnativeinterface.cpp:303` — false positive
    (32-bit X11 timestamp converted to `void *`, no pointer origin/deref).
- **`QThread::currentThreadId()`** — the inline TLS assembly is guarded by
  `defined(__GLIBC__)` (`qthread.h:170-176`). Fil-C does not define
  `__GLIBC__` (checked via `fil++ -dM`), so it takes the safe fallback
  `currentThreadIdImpl()` -> `pthread_self()` (`qthread_unix.cpp:536`). No
  change needed.
- **Other inline asm** — `qsimd.cpp:228` (LoongArch CPUCFG) is not compiled on
  x86_64; x86 CPUID code operates on integer registers only. GUI
  NEON/LASX helpers are architecture-specific and not compiled on x86_64.
- **`qversiontagging.h`** — `QVersionTag::version` is an integer version
  number, not a pointer; static builds define `QT_NO_VERSION_TAGGING` via
  `defined(QT_STATIC)` in that header. No issue.

## Priority 3: static build and plugin/dynamic loading

- Current build is static (`BUILD_SHARED_LIBS=OFF`), and Qt notes that static
  linking disables dynamically loaded plugins. QLibrary/QPluginLoader source
  still compiles `dlopen`/`dlsym` (`qlibrary_unix.cpp:210,238,281`), and
  Fil-C headers declare those APIs. Under Fil-C, loading stock x64 or
  non-Fil-C shared objects is not valid; only Fil-C-compiled DSOs could be
  considered, and that needs a separate test. Keep the first port static.
- For a GUI smoke test, either import the chosen static platform plugin
  explicitly (for example `offscreen`/`minimal`) or build a single test with
  the plugin object linked in. Do not expect runtime plugin discovery to work
  with the current static configuration.
- When enabling GUI later, external C libraries (XCB, EGL/GL, Wayland, font
  stack, etc.) are currently disabled and would need Fil-C-compatible builds
  or a C shim; the current configure already disables `xcb`, `wayland`,
  `glib`, `icu`, `openssl`, `dbus`, `gl`/`egl`/`vulkan`. Start with
  `offscreen`/`minimal` and bundled font/image libraries before attempting
  XCB/Wayland.

## Recommended next configure/patches

1. Keep the current minimal static configure for the first QtCore smoke test.
2. Add `PCRE2_DISABLE_JIT` to the bundled PCRE2 target (and set
   `QT_ENABLE_REGEXP_JIT=0` in tests).
3. Set `-DFEATURE_forkfd_pidfd=OFF` for initial runs, and make
   `QProcess` use the fork path under `__FILC__`.
4. Fix the two Priority 0 patterns in `qrandom.cpp` and
   `qeventloop.h/.cpp`.
5. Fix the three current Core compile blockers (`qfutex_linux_p.h`,
   `qfilesystemengine_unix.cpp`, `qprocess_unix.cpp`) and the known
   `qvariant.h` `packedType` gap.
6. Before building Testlib, guard `QTESTLIB_USE_PERF_EVENTS` under `__FILC__`
   or add a UAPI include shim; before enabling netlink/evdev/fb/linuxfb/eglfs,
   add the same shim or per-file `__FILC__` fallbacks.

## Update (runtime smokes)

All configured targets now build. Runtime smokes found two more Fil-C issues,
fixed by `harness/filc/patches/0006-remaining-targets-filc.patch`:
`QThreadPrivate::start` passed `(unsigned long)name` to variadic
`prctl(PR_SET_NAME)`, dropping the capability (pass `name` directly), and
QtTest's `FatalSignalHandler` called `sigaltstack()`, which Fil-C rejects
(syscall 131; skip alternate signal stack under `__FILC__`). These checks are
kept as `harness/filc/*-smoke.cpp` and run with `harness/filc/smoke.sh all`.
The bundled SQLite driver plugin (`QSQLiteDriverPlugin`, `libqsqlite.a`) also
builds clean with Fil-C and the SQL smoke runs a prepared in-memory query
successfully with the `QSQLITE` driver.

## Update (minimal QtGui build and smoke)

QtGui now builds with Fil-C in the main static build:

- `Qt Gui ................................ yes`
- `Qt Widgets ............................ no`
- `FreeType`, `HarfBuzz`, `PNG`, `JPEG` ... no
- `QT_QPA_PLATFORMS=minimal` and
  `QT_QPA_DEFAULT_PLATFORM=minimal`
- `plugins/platforms/libqminimal.a` builds and supplies the static
  `QMinimalIntegrationPlugin`

The configure command used these key overrides on the existing build:
`-DFEATURE_gui=ON -DFEATURE_widgets=OFF -DFEATURE_printsupport=OFF
-DINPUT_opengl=no -DFEATURE_freetype=OFF -DFEATURE_harfbuzz=OFF
-DFEATURE_png=OFF -DFEATURE_jpeg=OFF -DFEATURE_gif=OFF
-FEATURE_imageformatplugin=OFF -DINPUT_libmd4c=qt
-DQT_QPA_PLATFORMS=minimal`. The Qt configure report still prints its
upstream Linux warning `No QPA platform plugin enabled!` because that check
only knows xcb/eglfs/directfb/linuxfb; the minimal plugin is enabled and
selected as the default QPA plugin.

Linking QtGui exposed one Core issue from the QDateTime union fix:
`QDateTime::Data::isShort()` was defined `inline` in `qdatetime.cpp` but is
called from the new inline `Data::swap` in `qdatetime.h`, so other Core objects
referenced an absent symbol. Making the `qdatetime.cpp` definition non-inline
fixed the link.

The new smoke test is `harness/filc/qtgui-smoke.cpp`. It imports
`QMinimalIntegrationPlugin`, checks the platform name and primary screen,
paints four quadrants on a `QImage`, round-trips a `QPixmap`, and paints and
flushes a `QBackingStore` for a `QWindow`. Run it with:

```sh
harness/filc/smoke.sh gui
```

It prints `platform=minimal screen=240x320 depth=32` and
`qtgui smoke passed`.

## Update (focused Core smokes)

Five focused Core smokes were added and run with Fil-C:

- `harness/filc/smoke.sh qprocess`: starts `/bin/echo` and `/bin/sh`,
  checks output, stderr, exit status, and exit code 7.
- `harness/filc/smoke.sh signals`: uses host `moc` for a custom `QObject`,
  checks lambdas, multiple connections, disconnection, and the `destroyed`
  signal.
- `harness/filc/smoke.sh qreadwritelock`: checks read/write locks, recursive
  locks, and two `QThread` workers using `QReadLocker` and `QWriteLocker`.
- `harness/filc/smoke.sh qsavefile`: checks new file commit, overwrite commit,
  `cancelWriting()`, content, and cleanup of temporary files.
- `harness/filc/smoke.sh regex`: sets `QT_ENABLE_REGEXP_JIT=0`, checks match
  captures, global matches, lookahead, backreferences, invalid patterns, and
  replacement.

All five targets pass. They are also included in `harness/filc/smoke.sh all`.

## Update (fresh-stock verification script)

`harness/filc/verify-stock.sh` verifies the patch series from a fresh stock
tree. It copies `/home/john/src/qt32/stock-qt` to a temporary work directory,
applies patches `0001` through `0007`, configures the minimal static Fil-C
build, builds the libraries and plugins needed by the smokes, and runs
`harness/filc/smoke.sh all`. It passed from a fresh copy: 743 build steps
succeeded and all 12 smoke targets passed.

Run it with:

```sh
harness/filc/verify-stock.sh
```

It accepts an optional empty work directory argument. Set `KEEP_WORK=1` to
keep an automatically created work directory, or set `JOBS`, `STOCK_QT`,
`QT_HOST_PATH`, `FILC_ROOT`, `CMAKE`, or `NINJA` to override defaults.
