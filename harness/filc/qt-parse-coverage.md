# cpp-sh-go parse coverage over Qt qtbase

Status: measurement report, 2026-12-26. Read-only for Qt and cpp-sh-go.
Root measured: `/home/john/src/qt-filc/qtbase/src` (live Fil-C tree).
Build flags: `/home/john/src/qt-filc/build/build.ninja` (no `compile_commands.json`).
Compiler used for preprocessing: `/home/john/filc-0.687-linux-x86_64/build/bin/fil++`.

The emitter and any scanner built on `cpp-sh-go` depend on tree-sitter-cpp
parsing the full translation unit. This report measures where the frontend is
blind on Qt, using the existing `--parse` and `--parse --preprocess` modes.

## Commands

```sh
# Build a scratch CLI binary (does not touch the checked-in binary)
cd /home/john/src/sh2loop/sh2perl/frontends/cpp-sh-go
go build -o /tmp/cpp-sh-go-parse ./cmd/cpp-sh-go

# Run from the workspace root
python3 harness/filc/qt-parse-coverage.py \
  --cache /tmp/qt-parse-coverage-cache.jsonl \
  --jobs 4 --timeout 90 --inherited-sample 4 \
  --markdown --json-out /tmp/qt-parse-coverage.json
```

The script extracts per-file `DEFINES`, `INCLUDES` and `-std=` from
`build.ninja`, drops PCH and compile-only flags, and calls the frontend with
`--parse` and with `--parse --preprocess --compiler fil++ --cpp-flag=...`.
It caches each file result in JSONL so a restarted run resumes.

Run cost on the loaded box at `--jobs 4`: about 14 minutes total
(`--preprocess` spawns `fil++ -E` per file; raw parse is fast).

Coverage:

- 2113 `.cpp`/`.cc`/`.cxx` files under `src` (excluding `3rdparty`).
- 797 files have exact `build.ninja` flags (the current minimal static build).
- 167 uncovered files were sampled (every 4th uncovered file; 329 sampled, 162
  had no flags in their module and were skipped).
- 0 timeouts.

## Pass rates

| Module | Files | Raw passed | Preprocessed (exact flags) | Preprocessed (inherited sample) |
|---|---:|---:|---:|---:|
| assets | 8 | 0/8 | 6/8 | - |
| concurrent | 9 | 3/9 | 5/5 | 0/1 |
| corelib | 463 | 89/463 | 181/227 | 18/59 |
| dbus | 40 | 4/40 | - | - |
| entrypoint | 1 | 0/1 | - | - |
| gui | 408 | 95/408 | 176/221 | 17/46 |
| network | 141 | 22/141 | 68/81 | 9/15 |
| opengl | 58 | 2/58 | - | - |
| openglwidgets | 1 | 0/1 | - | - |
| platformsupport | 33 | 0/33 | 3/7 | 1/7 |
| plugins | 494 | 17/494 | 12/14 | - |
| printsupport | 29 | 3/29 | 0/17 | 0/3 |
| sql | 28 | 10/28 | 15/15 | 1/3 |
| testlib | 41 | 5/41 | 25/30 | 0/3 |
| tools | 64 | 27/64 | - | - |
| widgets | 290 | 85/290 | 144/169 | 21/30 |
| xml | 5 | 1/5 | 3/3 | - |

Totals:

- Raw `--parse`: **363/2113 passed (17.2%)**, 1750 failed, 0 timeouts.
- Preprocessed `--parse` (exact flags): **638/797 passed (80.1%)**, 159 failed.
- Preprocessed `--parse` (inherited sample): **67/167 passed (40.1%)**,
  100 failed.

The raw rate is misleading in the other direction too: 303 of the 363 raw
passes are `doc/snippets` code examples. Excluding `/doc/`, raw parse passes
only **60/1663 production sources (3.6%)**. Preprocessing is mandatory for
Qt sources.

## Raw `--parse` failure histogram

| Count | Kind | Signature | Example |
|---:|---|---|---|
| 1332 | parse | `ERROR` | `assets/downloader/tasking/tcpsocket.cpp:9` |
| 320 | parse | `missing ;` | `assets/downloader/tasking/qprocesstask.cpp:15` |
| 44 | parse | `missing identifier` | `concurrent/doc/snippets/code/src_concurrent_qtconcurrentmap.cpp:15` |
| 35 | parse | `missing ::` | `corelib/global/qoperatingsystemversion_win.cpp:13` |
| 9 | parse | `missing ...` | `corelib/doc/snippets/code/doc_src_qset.cpp:17` |
| 5 | parse | `missing }` | `corelib/doc/snippets/code/src_corelib_thread_qwaitcondition_unix.cpp:6` |
| 2 | parse | `missing )` | `corelib/doc/snippets/qstring/main.cpp:354` |
| 2 | parse | `missing type_identifier` | `plugins/platforms/direct2d/qwindowsdirect2dpaintengine.cpp:51` |
| 1 | parse | `missing #endif` | `corelib/time/qtimezone.cpp:1770` |

Most raw failures are Qt macros with no semicolon (`QT_BEGIN_NAMESPACE`,
`Q_OBJECT`, `Q_PROPERTY`, `Q_DECLARE_TYPEINFO`), and statement/macro-looking
constructs that tree-sitter cannot parse without expansion.

## Preprocessed failures with exact flags (159)

Of the 159 failures, **135 are tree-sitter parse failures** and **24 are
preprocessing/flag failures**. The table groups the 135 parse failures by the
construct in the error context.

| Count | Failure group | Example | Minimal repro / note |
|---:|---|---|---|
| 34 | Trailing `;` after a function or macro definition (`};`) | `qfloat16.cpp:41`, `qwidget.cpp:42`, `qaccessible.cpp:12`, `qevent.cpp:61`, `qtimerinfo_unix.cpp:43`, `qdrawhelper.cpp:6204`, `qcbordiagnostic.cpp:207` | `Q_LOGGING_CATEGORY` / `Q_STATIC_LOGGING_CATEGORY` expands to a function body followed by the source `;`; `Q_CONSTRUCTOR_FUNCTION` expands to a namespace block followed by `;`. `int f() { return 1; };` fails, `void f() {}` passes. |
| 25 | `QTypeInfo` enumerator `[[deprecated(...)]]` attribute (reported as `missing }`) | `qresource.cpp:122`, `qsettings.cpp:27`, `qkeysequence.cpp:492`, `qwizard.cpp:124` | `template<> class QTypeInfo<T> { enum { isPointer [[deprecated("...")]] = ... }; };` fails. Every `Q_DECLARE_TYPEINFO` expansion with the Qt 6.10 deprecated enumerators hits this. |
| 18 | Stray top-level `;` or `;;` at namespace scope | `qlogging.cpp:18`, `qobject.cpp:15`, `qcoreevent.cpp:12`, `qimage.cpp:22`, `qfileselector.cpp:19`, `qdnslookup.cpp:22` | Disabled `Q_TRACE_POINT(...)` expands to a lone `;`; `Q_GLOBAL_STATIC(...)` followed by source `;` produces `;;`. A lone `;` at file scope fails except in a few contexts. |
| 12 | Explicit operator call syntax | `qassociativeiterable.cpp:88` (`operator*()`), `qbytearraymatcher.cpp:87` (`operator=(other)`), `qhttpnetworkrequest.cpp:285` (`d->operator==(...)`), `qwindowsstyle.cpp:1305` (`buttonOpt.QStyleOption::operator=opt`) | `return V(operator*());`, `operator=(other);`, `o.QStyleOption::operator=(x);`, `d->operator==(x);` all fail. |
| 9 | Builtin functional cast in expression/condition | `qglobal.cpp:43`, `qcborvalue.cpp:755`, `qframe.cpp:142`, `qbenchmarkmetric.cpp:54` | `if (unsigned(x) < 0x100)` fails; `if ((unsigned)x < 0x100)` and `int y = unsigned(x);` pass. `short(w)` in `if (short(w) == ...)` fails. |
| 6 | Default argument `= {}` | `qdiriterator.cpp:19`, `qxpmhandler.cpp:1018`, `qeffects.cpp:26` | `S(int a, QStringList b = {});` fails with `missing type_identifier`. |
| 6 | Parenthesized comma expression with assignment | `qabstracteventdispatcher.cpp:242`, `qcryptographichash.cpp:56`, `qhttpnetworkconnectionchannel.cpp:511` | `(x = y, z)` fails; `(x, y)` passes. Used in Qt constructor mem-initializers and conditions. |
| 5 | Pointer-to-member type/call | `tasktree.cpp:533`, `qmimemagicrule.cpp:300`, `qscroller.cpp:703`, `qsignalmapper.cpp:20`, `qgridlayout.cpp:162` | `typedef void S::*Ptr;`, `(this->*p)(x)`, `(q->*signal)(*it)`, unnamed pointer-to-member parameter all fail. |
| 5 | `new T *[N]` | `qprocess_unix.cpp:336`, `qimagescale.cpp:34`, `qtestdata.cpp:26`, `qgraphicsscene.cpp:1444`, `qgraphicsview.cpp:1504` | `new char *[count + 1]`, `new const unsigned int* [dh+1]`, `new QGraphicsItem *[n]` fail. |
| 4 | Extra semicolon in class body | `qcalendar.cpp:32`, `qjsondocument.cpp:7`, `qconcatenatetablesproxymodel.cpp:10`, `qdialogbuttonbox.cpp:11` | `Q_DISABLE_COPY_MOVE` expansion ends `= delete;;`; tree-sitter fails on `;;` inside a class and on `EventFilter(...) : d(d) {};`. |
| 2 | Label before a declaration | `qurlrecode.cpp:340`, `qpainter.cpp:4385` | `non_trivial: char16_t decoded;`, `L: bool hasMoreLengthVariants = false;` fail. |
| 2 | `= delete` function declaration | `qxmlstream.cpp:34`, `qstring.cpp:37` | `template <typename T> void f(T) = delete;` and `void f(int) = delete;` at namespace scope fail with `missing identifier`. |
| 1 | GNU attribute before `using`-directive | `qmimeprovider.cpp:25` | `__attribute__((section(".x"), aligned(4096)))` followed by `using namespace Foo;` fails; `aligned(4096)` alone on a declaration works. |
| 1 | Contextual keyword `final` as class name | `qfunctionaltools_impl.cpp:13` | `void f(){ struct final final {}; }` fails. |
| 1 | `__builtin_va_arg(ap, int)` | `qpolygon.cpp:110` | Second argument is a type keyword; `x = __builtin_va_arg(ap,int);` fails. |
| 1 | Reference parenthesized initializer | `qrhinull.cpp:425` | `const QImage &x(expr);` fails; `const QImage &x = expr;` passes. |
| 1 | User-defined literal in member initializer | `qnetworkrequest.cpp:92` | `std::chrono::milliseconds t = 0ms;` in a class fails; the same form in a function body parses. |
| 1 | `typename T::value_type()` functional cast | `qbenchmark.cpp:211` | `typename T::value_type acc = typename T::value_type();` fails. |
| 1 | `>=` inside template argument | `qtestcrashhandler_unix.cpp:375` | `std::enable_if_t<sizeof(T) >= 1>` fails inside the template argument list. |

Combined, the two Qt-macro patterns account for 81 of 135 preprocessed parse
failures (60%): trailing/stray/double semicolons (34 + 18 + 4 = 56) and the
`QTypeInfo` enumerator attribute (25). Tree-sitter-cpp is not accepting
otherwise valid C++ that Qt's preprocessed translation units contain.

### Preprocessing failures (24)

These are not parser gaps; the frontend never got a translation unit to parse.

| Count | Cause | Files |
|---:|---|---|
| 17 | Missing generated `QtPrintSupport` forwarding headers: `build/include/QtPrintSupport` only contains `QtPrintSupportDepends/` and `qtprintsupportexports.h`, not `qprintengine.h`, `qprinter.h`, `qtprintsupportglobal.h`, etc. | all 17 `src/printsupport` files in the exact set (13 report `include chain error`, 4 report the missing header directly) |
| 6 | Missing generated `.moc` files | `assets/downloader/tasking/qprocesstask.cpp` (`qprocesstask.moc`), `plugins/generic/tuiotouch/main.cpp` (`main.moc`), `plugins/generic/tuiotouch/qtuiohandler.cpp` (`moc_qtuiohandler_p.cpp`), `platformsupport/fbconvenience/qfbcursor.cpp`, `qfbscreen.cpp`, `qfbvthandler.cpp` (`moc_qfb*_p.cpp`) |
| 1 | `-isystem /usr/include` in the file's `INCLUDES` mixes glibc headers into the Fil-C/musl include stack | `platformsupport/kmsconvenience/qkmsdevice.cpp` (`/usr/include/features-time64.h:20: fatal error: 'bits/wordsize.h' file not found`; the KmsSupport compile line has `-isystem /usr/include -isystem /usr/include/libdrm -isystem /usr/include/drm`) |

The frontend's `preprocess.go` truncates stderr to 400 characters. For
`include chain error` cases that cuts off the final `fatal error:` line; the
script had to rerun `fil++ -E` to classify them.

## Inherited-flags sample (167 files)

67/167 passed (40.1%), 100 failed: 71 preprocessing and 29 parse failures.
Uncovered files include doc snippets, other-OS/other-platform sources, and
files disabled in this minimal configure; borrowed module flags often include
missing headers (e.g. `QtPrintSupport/*`, `moc_*.cpp`, `glib.h`, `linux/kd.h`,
`asm/types.h`). Treat this sample as an indicator only, not a parse-rate
estimate. It does show that parsing files outside the current configure needs
per-target flags, not module-wide inheritance.

## Recommendations

1. **Always preprocess with `fil++`, with the file's real flags.** Raw
   `--parse` passes only 3.6% of production sources. Use the build.ninja
   flags, keep `-D*`/`-I*`/`-std=`, and strip PCH flags
   (`-Winvalid-pch -Xclang -include-pch ... -Xclang -include ...`). `g++`
   cannot preprocess the live tree because Fil-C patches include
   `<stdfil.h>` unconditionally.
2. **Fix flag hygiene before measuring more files.** Exclude
   `/usr/include` and `/usr/include/libdrm`/`/usr/include/drm` from `-isystem`
   for Fil-C preprocess/parse; they pull glibc headers into musl. Generate
   the missing `QtPrintSupport` forwarding headers and `.moc` outputs for
   targets that need coverage, or exclude those translation units and record
   them as "not preprocessable".
3. **Close the tree-sitter grammar gaps in frequency order.** Best value:
   - accept stray `;`/`;;` at namespace scope and trailing `;` after function
     definitions (`Q_LOGGING_CATEGORY`, `Q_TRACE_POINT`, `Q_CONSTRUCTOR_FUNCTION`,
     `Q_GLOBAL_STATIC`, `Q_DISABLE_COPY_MOVE`) — 56 of 135 failures;
   - support `[[attribute]]` after an enum enumerator identifier (`QTypeInfo`
     `[[deprecated]]` enumerators) — 25 failures;
   - then: explicit operator calls (`operator=()`, `operator*()`,
     `->operator==`), builtin functional casts inside `if` conditions,
     default arguments `= {}`, parenthesized comma expressions with
     assignment, `::*`/`->*` pointer-to-member, and `new T *[N]`.
4. **Keep `--parse` and `--emit-cpp` in step.** `EmitCpp` refuses any
   syntax-error node; while these gaps remain, about 20% of preprocessed
   exact-flag Qt files (159/797) cannot be emitted at all, even if their
   source has no pointer round-trip to rewrite. Prefer fixing the grammar (or
   adding a preprocessing normalization step with byte-offset preservation)
   rather than special-casing the emitter.
5. **Improve frontend preprocess diagnostics.** Carry the final `fatal error:`
   line (or the last N characters of stderr) in `preprocess failed (...)` so
   missing headers are distinguishable from grammar gaps without rerunning
   the preprocessor by hand.
6. **Use this script as the emitter-driver coverage gate.** The exact-flag
   set (797 files, 80.1% preprocessed pass) is the realistic Qt coverage
   target for `--emit-cpp`; track parse failures by the groups above as
   grammar fixes land.

## Not covered

- Standalone headers (`.h`) were not parsed as their own translation units;
  headers are seen only through the preprocessed `.cpp` files.
- `src/3rdparty` and Qt tests/auto were excluded.
- The stock tree `/home/john/src/qt32/stock-qt` was not scanned separately;
  the live tree was measured (stock has the same generator macros, but a
  fresh scan would be a separate run).
- 162 sampled uncovered files in modules with no `build.ninja` flags
  (opengl, tools, dbus, most plugins) were skipped for preprocessed mode;
  their raw parse results are included in the raw totals.
