# Qt-wide cpp-sh-go emitter report

Status: read-only run on `/home/john/src/qt-filc/qtbase`,
2026-12-26. No Qt source or build files were changed. No preview patch was
written because neither run found a file the emitter transforms.

Note: this run used the emitter before it gained the local tagged-pointer and
tag-math rewrites. The counts below cover only the earlier local pointer
round-trip transform; a fresh driver run is needed to measure the new
rewrites.

## What was run

Toolchain:
- Qt tree: `/home/john/src/qt-filc/qtbase` (patches 0001-0008 applied).
- Build flags: `/home/john/src/qt-filc/build/build.ninja` (no
  `compile_commands.json` in this build).
- Emitter: `go build -o /tmp/cpp-sh-go-emit ./cmd/cpp-sh-go` from
  `sh2perl/frontends/cpp-sh-go` (the pre-existing `emit.go` local
  pointer round-trip transform).
- Preprocessor: fil++ at
  `/home/john/filc-0.687-linux-x86_64/build/bin/fil++`. The driver reads
  `DEFINES`, `INCLUDES`, `-D` and `-std=` from each `build.ninja` edge,
  drops clang PCH flags (`-Xclang`, `-Winvalid-pch`), runs `fil++ -E`,
  keeps only lines whose line marker names the main file, then runs
  `cpp-sh-go --emit-cpp` on that text and compares the output with the
  input.

Commands:

```sh
# built C++ sources under qtbase/src (797 files)
python3 harness/filc/qt-emit-driver.py \
  --root /home/john/src/qt-filc/qtbase \
  --build-dir /home/john/src/qt-filc/build \
  --emitter /tmp/cpp-sh-go-emit \
  --compiler /home/john/filc-0.687-linux-x86_64/build/bin/fil++ \
  --jobs 4 --timeout 30 --summary /tmp/qt-emit-summary.json

# headers with sibling-directory flags (opt-in)
python3 harness/filc/qt-emit-driver.py --headers-only \
  --root /home/john/src/qt-filc/qtbase \
  --build-dir /home/john/src/qt-filc/build \
  --emitter /tmp/cpp-sh-go-emit \
  --compiler /home/john/filc-0.687-linux-x86_64/build/bin/fil++ \
  --jobs 4 --timeout 20 --summary /tmp/qt-emit-summary-headers.json
```

The raw JSON evidence from this run is in
`/tmp/qt-emit-summary-sources.json` and
`/tmp/qt-emit-summary-headers.json`. The first full run also walked
`qtbase/tests/auto` (623 sources) because the initial path filter used
the Qt root instead of `qtbase/src`; the driver was fixed to use
`qtbase/src`, and the counts below are the `src/` rows only.

## Counts

### Built C++ sources (`qtbase/src`, no 3rdparty)

| Status | Files | Notes |
|---|---:|---|
| total | 797 | all unique C++ edges in `build.ninja` |
| unchanged | 620 | emitter output equals preprocessed input |
| transformed | 0 | no local pointer round trips found |
| parse/emit-failed | 135 | tree-sitter-cpp refused the preprocessed text |
| preprocess-failed | 42 | see causes below |

### Headers (`qtbase/src`, no 3rdparty)

| Status | Files | Notes |
|---|---:|---|
| headers found | 2161 | all `.h`/`.hh`/`.hpp`/`.hxx` under `src` |
| processed | 1349 | directory has a built `.cpp` sibling; flags reused from it |
| skipped, no flags | 812 | no `.cpp` in the same directory |
| unchanged | 813 | |
| transformed | 0 | |
| parse/emit-failed | 370 | |
| preprocess-failed | 166 | |

## Transformed files

None. No file in the patched tree was rewritten. Therefore
`harness/filc/qt-emit-preview.patch` does not exist, and there are no
changed lines whose validity could be checked. A synthetic check under
`/tmp/qt-emit-synth` verified that the driver detects transforms and
emits a readable diff:

```diff
-    uintptr_t addr = (uintptr_t)src;
+    void * addr = src;
```

The zero result is plausible: patches 0001-0008 already converted the
known Qt local pointer round trips. The emitter still does not rewrite
tagged integer fields, tag math, or function boundaries.

## Preprocess failures

Use fil++ for preprocessing. Plain `g++` cannot preprocess files whose
include chain reaches patched Qt headers, because those headers include
`<stdfil.h>` and that header has:

```c
#ifndef __PIZLONATOR_WAS_HERE__
#error "Cannot use <stdfil.h> from Yolo-C"
#endif
```

`-D__FILC__` does not help with `g++`; fil++ defines the required macro.
A small sample with `g++ -isystem .../pizfix/stdfil-include` failed with
that error on `assetdownloader.cpp`, `qprocess_unix.cpp`, and
`qguiapplication.cpp`. With fil++, all three preprocess.

### Sources (42)

- 18: empty preprocessed main-file text. These files have no active code
  under this configure (`#ifdef __cpp_lib_three_way_comparison` in
  `qcompare.cpp`, docs-only `qtconcurrentrun.cpp`, etc.). This is benign,
  not a preprocessing error.
- 17: PrintSupport generated headers are absent
  (`QtPrintSupport/private/qtprintsupportglobal_p.h`,
  `QtPrintSupport/qtprintsupport-config.h`, etc.).
- 6: generated moc files are absent (`qprocesstask.moc`, `main.moc`,
  `moc_qfbcursor_p.cpp`, `moc_qfbscreen_p.cpp`, `moc_qfbvthandler_p.cpp`,
  `moc_qtuiohandler_p.cpp`).
- 1: `platformsupport/kmsconvenience/qkmsdevice.cpp` reaches glibc
  `/usr/include/features-time64.h` and misses `bits/wordsize.h`
  (include-path/system-header conflict).

### Headers (166)

- 87: empty preprocessed main-file text (include-guard-only or
  configure-disabled headers).
- 25: missing PrintSupport generated headers.
- 14: platform headers not present for this Linux build
  (`qt_windows.h`, `dxgi*.h`, `d3dn*.h`, `windows.h`).
- 40: other missing optional headers or deliberate include errors, e.g.
  `dispatch/dispatch.h`, `CoreFoundation/CoreFoundation.h`,
  `QtCore/private/qcore_mac_p.h`, `jni.h`, `sys/umtx.h`, `xcb/xcb.h`,
  `xkbcommon/xkbcommon.h`, `openssl/ocsp.h`, `libudev.h`, `hb.h`,
  `emscripten.h`, `objc/objc.h`, "Do not include q*_impl.h directly"
  guards, `QT_CONFIG` macro not expanded, and two preprocessor
  division-by-zero errors.

## Parse/emit failures

All are `cpp-sh-go --emit-cpp` refusing preprocessed text with a
tree-sitter-cpp syntax error. Counts by error message:

### Sources (135)

- 96 `ERROR`
- 25 `missing }`
- 7 `missing type_identifier`
- 5 `missing identifier`
- 2 `missing )`

### Headers (370)

- 176 `missing }`
- 76 `missing identifier`
- 67 `ERROR`
- 47 `missing type_identifier`
- 2 `missing ;`
- 1 `missing ::`
- 1 `missing field_identifier`

Representative causes (confirmed by snippets from the preprocessed
files and small emitter probes):

1. **`[[deprecated(...)]]` inside the macro-expanded
   `Q_DECLARE_TYPEINFO` enum.** The expansion of
   `Q_DECLARE_TYPEINFO(CborEncoder, Q_PRIMITIVE_TYPE)` contains
   `isPointer [[deprecated("Use std::is_pointer instead")]] = ...`
   inside `template<> class QTypeInfo<...> { ... }`. Tree-sitter-cpp
   reports `missing }` (25 source files; 176 headers). This matches the
   attribute-in-template grammar gap already noted in `FRONTEND.md`.
2. **Default argument `= {}` in a parameter declaration.**
   `QDirIteratorPrivate(const QString &, const QStringList &nameFilters = {}, ...)`
   reports `missing type_identifier`; also
   `xpm_color_name(..., CharBuffer<5> && returnable = {})` and header
   `tasktree.h: Loop(int count, const ValueGetter &valueGetter = {})`.
   Files: 7 sources and 47 headers in this class.
3. **Pointer-to-member types.** `typedef StorageBase::StorageHandler
   StorageHandler::*HandlerPtr;` and an unnamed `int QLayoutStruct::*`
   parameter in `qgridlayout.cpp` report `ERROR` /
   `missing type_identifier`.
4. **Bare `;` lines produced by macro expansion** report `ERROR`
   (`qobject.cpp` preprocessed lines 15-18 are only `;`), and a
   namespace-level double semicolon from `Q_GLOBAL_STATIC` expansion
   (`qdnslookup.cpp`) also reports `ERROR`.
5. **Other grammar gaps seen in headers/samples:** `operator new` inside
   a member function (`qvariant_p.h`, `missing ::`), `typename
   QIntegerForSizeof<T>::Unsigned(...)` in a call (`qendian.h`),
   `operator*`/`operator->` declarations (`qstringtokenizer.h`,
   `missing field_identifier`), `__attribute((__weak__))`
   (`qfutex_mac_p.h`, `missing ;`), and an
   `[[maybe_unused]] constexpr` `operator|` with `noexcept`
   (`qtconcurrentreducekernel.h`, `missing identifier`).
6. `char16_t` after a label (`qurlrecode.cpp`) and a vector-intrinsic
   block (`qfloat16.cpp`) also report `ERROR`; the emitter alone parses
   both `char16_t` and `__attribute__((__target__()))` in isolation, so
   the surrounding construct needs a closer grammar check.

Overall the emitter parses 620/797 (77.8%) of the built Qt C++ sources
and 813/1349 (60.3%) of the headers that have sibling flags today. Its
remaining blind spots are tree-sitter-cpp grammar gaps, not Qt semantics;
the absence of transforms is because the local pointer round-trip pattern
is already gone from this patched tree.

## Driver notes

`harness/filc/qt-emit-driver.py` parses `build.ninja` edge bindings
directly, uses `shlex` for flag quoting, never writes under the Qt root,
and caps each compiler/emitter call with `--timeout`. It classifies
results as `unchanged`, `transformed`, `preprocess-failed`,
`parse/emit-failed`, or `timeout`, groups failures by normalized error,
maps changed preprocessed lines back to original file lines, and can
write a combined unified diff with `--patch` only when a transform is
found.
