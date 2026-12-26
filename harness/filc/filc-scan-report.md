# Fil-C C++ scanner report (cpp-sh-go --filc-scan)

Status: implemented and scanned, 2026-12-26. No Qt source was changed by
this work.

## What was added

`sh2perl/frontends/cpp-sh-go` now has a tree-sitter-cpp based Fil-C
unsafe-idiom scanner:

- `filc_scan.go` — `FilcScan(src)` / `FilcScanFile(path, src)`,
  `FilcScanFileTolerant`, `FilcScanPreprocessed`,
  `FilcScanPreprocessedTolerant`, `FilcScanPaths`, `FilcWriteTSV`.
- `cmd/cpp-sh-go/main.go` — `--filc-scan` (plus `--scan-tolerant`,
  `--scan-3rdparty`, and the existing `--preprocess`, `--compiler`,
  `--cpp-flag=...` flags). The positional arguments can be files or
  directories; directories are walked recursively for C/C++ extensions
  and `3rdparty` directories are skipped by default.
- `filc_scan_test.go` — unit tests for local round trips, tagged integer
  fields including atomics, clean code, syntax-error refusal, static-cast
  forms/origins, address-of and pointer-arithmetic origins, array fields,
  address-of filtering, mixed-use rejection, and stray-semicolon
  blanking.
- `testdata_filc/` — shared parity corpus: `cases/*.cc`, `expected.tsv`,
  and `refuse/bad_syntax.cc`; `TestFilcScanParityCorpus` checks it.
  `harness/filc/filc-scan-corpus.sh` runs that test.
- `Makefile` — `filc_scan.go` added to the CLI rebuild trigger so a stale
  `cpp-sh-go` binary is rebuilt.

Kinds reported:

| Kind | Meaning |
| --- | --- |
| `ptr-to-int` | Pointer (or uncertain expression) cast to a pointer-sized integer type (`uintptr_t`, `intptr_t`, `quintptr`, `qintptr`, `quint64`, `qint64`, `uint64_t`, `int64_t`, `size_t`, `ssize_t`, `qptrdiff`, `quintptr_t`). C-style, functional, `static_cast` and `reinterpret_cast` forms are recognized. |
| `int-to-ptr` | Integer/unknown expression cast to a pointer type. |
| `tagged-int-field` | Pointer-sized integer field in a class/struct/union body, including `std::atomic<...>`, `QAtomicInteger<...>` and `QBasicAtomicInteger<...>` forms. Array fields are excluded. |
| `local-roundtrip` | Local pointer-sized integer whose every use is a cast back to a pointer and whose write(s) are pointer-to-integer casts. |

Each TSV row is `file<TAB>line<TAB>kind<TAB>detail`. The detail carries
`form=`, `type=`, `expr=` (the cast operand), `context=`, `target=`,
`source_kind=` (`local` / `field` / `expression` / `unknown-name`),
`via=`, `origin=` (`pointer` / `integer` / `null` / `other` / `unknown`),
and `confidence=` (`certain` / `likely` / `uncertain`). Tagged-field rows
carry `type=`, `name=`, `atomic=` and `class=`. Uncertain sites are kept
with `confidence=uncertain` instead of being hidden.

## Checks run

```sh
cd sh2perl/frontends/cpp-sh-go
gofmt -l filc_scan.go filc_scan_test.go cmd/cpp-sh-go/main.go   # clean
go test .                                                      # pass
harness/filc/filc-scan-corpus.sh                               # pass
go build -o /tmp/cpp-sh-go-scan ./cmd/cpp-sh-go
/tmp/cpp-sh-go-scan --filc-scan testdata_cpp/t35_pointer_int_pointer.cc
```

`t35` output (expected three rows: the local round trip, its
pointer-to-integer cast, and the integer-to-pointer cast):

```text
testdata_cpp/t35_pointer_int_pointer.cc	11	local-roundtrip	var=addr init="(uintptr_t) p" reads=1 writes=1
testdata_cpp/t35_pointer_int_pointer.cc	11	ptr-to-int	form=c type=uintptr_t expr="p" context=local-init target=addr ...
testdata_cpp/t35_pointer_int_pointer.cc	12	int-to-ptr	form=c type=int* expr="addr" context=local-init target=q ...
```

Strict mode returns a non-zero exit on parse errors. `--scan-tolerant`
allows scanning a tree-sitter partial parse; it is needed for Qt sources
because some macro-expanded constructs (`[[deprecated]]` attributes in
Q_DECLARE_TYPEINFO expansions, for example) are grammar gaps in the
pinned tree-sitter-cpp. Tolerant parsing can misattribute context on
ERROR nodes, so rows from those files are marked uncertain where the
scanner cannot prove the type.

## Scan commands and coverage

### Targeted preprocessed scan (authoritative)

Target list: the 44 C/C++ source and header files touched by patches
`0001`-`0008` plus the extra scanner-audit files `qsemaphore.h`,
`qmutex.h`, `qmutex.cpp`, `qcontiguouscache.h`, `qcontiguouscache.cpp`,
and `qxcbnativeinterface.cpp` (50 files per tree). For each file, compile
flags (`DEFINES`, `INCLUDES`, `-std=`) came from the corresponding CXX
compile block in `/home/john/src/qt-filc/build/build.ninja`, dropping PCH
arguments (`-Xclang` pairs, `-Winvalid-pch`) and codegen/warning flags.
Stock files reused the live tree's matching target flags. Preprocessing
used the Fil-C compiler so the live tree's `<stdfil.h>` include resolves;
the per-file scan keeps only lines from the target file and pads with
blank lines so reported line numbers match the original source. Lines
containing only `;` are blanked for scanning (clang accepts these
namespace-scope empty declarations; tree-sitter-cpp reports an ERROR).

Example command shape:

```sh
/tmp/cpp-sh-go-scan --filc-scan --preprocess --scan-tolerant \
  --compiler /home/john/filc-0.687-linux-x86_64/build/bin/fil++ \
  --cpp-flag=<DEFINES/INCLUDES/-std tokens from build.ninja> \
  /home/john/src/qt-filc/qtbase/src/corelib/kernel/qobject.cpp
```

The targeted driver ran 3 workers. Results:

| Tree | Files | Rows | `ptr-to-int` | `int-to-ptr` | `tagged-int-field` | `local-roundtrip` |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `/home/john/src/qt32/stock-qt` (stock) | 50 | 108 | 56 | 31 | 21 | 0 |
| `/home/john/src/qt-filc/qtbase` (patched) | 50 | 77 | 52 | 16 | 9 | 0 |

Confidence on the live rows: 46 certain, 4 likely, 18 uncertain.
Preprocessing failed only for `qxcbnativeinterface.cpp` in both trees
because the minimal build does not enable the XCB platform plugin
(`qpa/qplatformnativeinterface.h` is not in the include path); stock also
failed on `qfilesystemengine_unix.cpp`, `qfutex_linux_p.h` and
`qmutex.cpp` because stock includes `<linux/fs.h>` / `<asm/unistd.h>`,
which Fil-C's headers do not provide (those files are fixed in the live
tree). Those files are covered by the raw tolerant scan below.

### Raw tolerant full-tree scan (overview)

```sh
/tmp/cpp-sh-go-scan --filc-scan --scan-tolerant \
  /home/john/src/qt32/stock-qt/src
/tmp/cpp-sh-go-scan --filc-scan --scan-tolerant \
  /home/john/src/qt-filc/qtbase/src
```

Run as 4 sharded workers per tree, excluding `3rdparty`:

| Tree | Files | Rows | `ptr-to-int` | `int-to-ptr` | `tagged-int-field` | `local-roundtrip` |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| stock | 4500 | 1317 | 402 | 690 | 225 | 0 |
| patched live | 4401 | 1110 | 401 | 492 | 217 | 0 |

The file counts differ because the stock tree contains checked-in
generated files (for example `src/corelib/Core_autogen/include/moc_*.cpp`)
that the live export does not. Raw tolerant numbers are therefore an
overview only; use the targeted preprocessed table for regressions.

### Legacy Python scanner baseline and parity

The legacy Python baseline (`harness/filc/scanner-audit.md`) had 24 rows in
16 files. The Python scanner was removed after the shared parity corpus
became the oracle. The Go scanner is canonical: add/sub plus mask is
`alignment-roundtrip`, and `function-boundary` reports both the return cast
and the cast-back call site. All baseline files are covered by the targeted scan
except `qxcbnativeinterface.cpp` (raw tolerant scan covers it: 15 rows in
stock, including the known `:303` timestamp `getTimestamp()` false
positive; line 303 is `reinterpret_cast<void *>(quintptr(timestamp))`,
an integer-as-pointer API convention with no pointer origin or
dereference).

Baseline rows removed or reduced in the live tree include:

- `qproperty.h:854` (pointer plus `MetaTypeAccessorFlag`): stock scan
  reports both `ptr-to-int` (`quintptr(&result)`) and `int-to-ptr`
  (`reinterpret_cast<void *>(... | flag)`); live has 0 rows.
- `qmalloc.cpp` stock `int-to-ptr` for `reinterpret_cast<void **>(faked)`
  is gone; only the read-only alignment cast `realBytes` at line 53
  remains.
- `qabstractitemmodel.h`: stock `int-to-ptr` 2 -> live 0 (the patch keeps
  `const void *p`; `quintptr i` legacy field and its pointer-to-integer
  constructor row remain, see below).
- `qobject_p_p.h`: `int-to-ptr` 2 -> 0; tagged fields 2 -> 1 (the
  remaining field is `quintptr allocated`, a count).
- `qproperty.cpp`: stock observer/binding `int-to-ptr` gone; live has 4
  read-only tag-bit checks (`ptr-to-int`).
- `qproperty_p.h`: `ptr-to-int` 2 -> 0.
- `qpropertyprivate.h`: `int-to-ptr` 1 -> 0; tagged field 1 -> 0; 3
  read-only tag checks remain.
- `qvariant.cpp`: `ptr-to-int` 2 -> 0; `qvariant.h`: tagged fields 4 -> 1
  (`qint64 n` in `CborValueStandIn`), `int-to-ptr` 2 -> 1 (an uncertain
  array-decay false positive at line 953), 3 tag-bit reads remain.
- `qbytearray.cpp`: `ptr-to-int` 2 -> 0.
- `qreadwritelock.cpp`: `int-to-ptr` 4 -> 2 (only the two state sentinel
  constants); `qreadwritelock.h`: `int-to-ptr` 2 -> 0, tagged fields 2 ->
  0, tag reads 2 -> 6 (pointer-typed `q_val` with tag checks).
- `qarraydata.h`, `qpaintengine_raster.cpp`: stock pointer-to-integer-to-
  pointer alignment casts have no `int-to-ptr` row in live; only the
  read-only alignment casts remain (patches `0004`).
- `qtaggedpointer.h`: `int-to-ptr` 1 -> 0, tagged field 1 -> 0, `ptr-to-
  int` 4 -> 2 (assert/tag reads on pointer-typed `d`).
- `qthread_p.h`: `int-to-ptr` 3 -> 2 (two are macro-generated `q_ptr`
  accessors, uncertain); tagged field 1 -> 0; `ptr-to-int` 2 -> 1
  (`isList` tag check).
- `qtestcrashhandler_unix.cpp`: `int-to-ptr` 3 -> 0, tagged fields 2 -> 0;
  one diagnostic `si_addr` hex cast remains.
- `qeventloop.cpp`/`.h`: stock field/round-trip rows gone; one tag-bit
  read remains in the header (`void *p` storage plus `zandptr` in
  `pointer()`).

## Remaining live-tree sites not covered by patches 0001-0008

### Real or design items to review

1. **`QDateTime` short-data pointer-or-id (`qdatetime.cpp:3410,3418`,
   `qdatetime.h:303,306`; tag check at `qdatetime.cpp:3499`).**
   `QDateTime::Data` stores either `QDateTimePrivate *d` or packed
   `ShortData` bits in the same object. The constructors do
   `d = reinterpret_cast<QDateTimePrivate *>(value)` where `value` is an
   integer; `isShort()` tests `quintptr(d) & ShortData`. Patch `0008`
   added a `__FILC__` branch to `Data::swap` so pointer capabilities are
   not exchanged through integer bits, and the short form is never
   dereferenced, but the storage remains pointer-or-id. This is the same
   class as the `QModelIndex` issue and is only partially handled.
   Follow-up: consider separate pointer/`ShortData` fields or
   capability-preserving tag helpers, and test `QDateTime` under Fil-C.
2. **`QSemaphore` union holds a pointer and atomic integers
   (`qsemaphore.h:52,54`).** `QSemaphorePrivate *d` aliases
   `QBasicAtomicInteger<quintptr> u` and `QBasicAtomicInteger<quint64>
   u64`. On Linux/Fil-C the futex path always uses `u`/`u64` and never
   stores `d`, but if futex support is ever disabled the union becomes a
   pointer-through-integer path. Latent hazard; already noted in
   `harness/filc/qtbase-filc-audit.md`.
3. **Small sentinel pointers from integers (`qmutex.cpp:25`,
   `qmutex.h:118`, `qreadwritelock.cpp:37,38`).**
   `reinterpret_cast<QMutexPrivate *>(quintptr(3))`/`quintptr(1)` and
   `dummyLockedForRead/Write` from `StateLockedForRead/Write`. They are
   compared as state values and never dereferenced. The read/write-lock
   smoke passes under Fil-C, but the mutex sentinels and any future code
   path that dereferences them should be checked.
4. **`QAbstractItemModel` legacy numeric id (`qabstractitemmodel.h:166,
   177`).** Patch `0003` added `const void *p` for capability-bearing
   pointer indexes, but the pointer constructor still stores
   `i(reinterpret_cast<quintptr>(ptr))` and the declaration keeps
   `quintptr i`. Inside qtbase pointer return paths use `p`; external code
   that calls `internalId()` and casts the result back to a pointer will
   still lose the capability. This is an intentional compatibility/API
   caveat of patch `0003`, not an internal capability loss.
5. **`qtHookData` metadata stored as `void *` (`qhooks.cpp:11,12,13,35`).**
   Patch `0008` changed the exported table to `void *qtHookData[]` under
   `__FILC__` to keep hook function pointers pointer-typed. The metadata
   slots (version 3, `LastHookIndex`, `QT_VERSION`, 22) are integers cast
   to `void *`; no internal cast back or dereference was found. External
   readers must treat those slots as opaque metadata, not pointers.
6. **Futex wake-op integer-as-pointer argument
   (`qfutex_linux_p.h:120`).** `wake2` (an integer wake value) is passed
   as `reinterpret_cast<const void *>(static_cast<quintptr>(wake2))` in
   the `FUTEX_WAKE_OP` syscall argument slot. It is not dereferenced and
   is the syscall ABI convention, like the XCB timestamp case. Confirm
   only if the wake-op path is used under Fil-C.

### Intentional, capability-safe pointer-to-integer reads

These rows are pointer-to-integer casts whose pointer value stays in
pointer-typed storage and whose tag updates use `<stdfil.h>` helpers
(`zorptr`, `zandptr`, `zretagptr`, `zmkptr`). They are not capability
losses and should not be rewritten as local round trips:

- Tag/flag checks on pointer-typed tagged fields:
  `qeventloop.h:105`; `qobject_p_p.h:47,52,60`;
  `qproperty.cpp:106,110,136,160`;
  `qpropertyprivate.h:257,259,269`;
  `qvariant.h:153,156,160`;
  `qreadwritelock.h:106,116,137,154,164,186`;
  `qreadwritelock.cpp:40,213,216,341,385,391,392,395`;
  `qthread_p.h:131`; `qtaggedpointer.h:56,123`; `qdatetime.cpp:3499`
  (short-data tag check on `d`).
- Read-only alignment math (no pointer reconstructed from the integer):
  `qmalloc.cpp:53`, `qarraydata.h:172`, `qpaintengine_raster.cpp:3559`,
  `qvariant_p.h:46` (2 rows, `computeOffset`), `qstring.cpp:395`.
- Display/diagnostic conversions: `qstring.cpp:7680` (`%p` formatting),
  `qtestcrashhandler_unix.cpp:525` (`si_addr` hex printing).

### False positives and uncertain rows

- Tagged-field false positives (pointer-sized integers that are not
  pointers): `qobject_p_p.h:129` (`quintptr allocated` capacity count),
  `qvariant.h:93` (`CborValueStandIn::n`), `qhash.cpp:79`
  (`requestedSeed` hash seed; the `seeds` array is now skipped),
  `qdatetime.h:201` (`QDate::jd`), `qabstractitemmodel.h:177` (legacy
  numeric index id).
- `qvariant.h:953`: `reinterpret_cast<T *>(v.d.data.data)` is a pointer
  into the inline array storage; the per-file preprocessed scan lacks the
  union field type from headers and reports it as uncertain `int-to-ptr`.
- Macro-generated `q_ptr` accessors: `qthread_p.h:187` (2 rows) and
  `qconcatenatetablesproxymodel.cpp:15` (2 rows) are `static_cast<Q... *
  >(q_ptr)` from `Q_DECLARE_PRIVATE`/`Q_DECLARE_PUBLIC` expansions; the
  declaration is not visible in the per-file table, so they remain
  uncertain.
- Numeric functional casts to `qintptr`/`quintptr` from integer fields:
  `qdatetime.cpp:3442,3477,4595` (time fields), `qdatetime.cpp:3191`
  (offset subtraction), `qstring.cpp:9224,9226` (`size()`), `qrandom.cpp:
  1261` (`begin[1]`), `qprocess_unix.cpp:458` (`pointers[i]`).
- `qreadwritelock.cpp:37,38` each also emit an uncertain `ptr-to-int`
  row for the enum-to-`quintptr` cast inside the sentinel construction;
  they duplicate the `int-to-ptr` rows above.
- `qhooks.cpp:12` also emits an uncertain `ptr-to-int` row for the
  `quintptr(QHooks::LastHookIndex)` inside the metadata cast.

## Scanner limits

- The tree-sitter-cpp grammar version pinned by the frontend reports
  errors on some macro-expanded Qt constructs. Use `--scan-tolerant` for
  Qt/KDE trees; error recovery can distort the `context=`/`target=` of a
  row near an ERROR node.
- Per-file `--preprocess` keeps only the target file's lines, so
  declarations and types from included headers are not in the identifier
  table. This is why header fields such as `d`, `q_ptr`, and
  `v.d.data.data` are reported with `confidence=uncertain`. A translation-
  unit-wide type pass would reduce these, at the cost of much larger
  parses and line-mapping work.
- Type classification uses textual type names and a focused pointer-sized
  integer set; it does not run a full C++ type system. Integer IDs stored
  in pointer-sized fields and integer-as-pointer ABI conventions appear
  as candidates.
- The scanner does not rewrite code. `local-roundtrip` found no Qt sites
  in either tree (the only pinned example is
  `testdata_cpp/t35_pointer_int_pointer.cc`); Qt's remaining patterns are
  tagged fields, tag/alignment reads, and pointer-or-id fields.
- Raw full-tree scans exclude `3rdparty` by default; pass
  `--scan-3rdparty` to include it. `--preprocess` on directories uses one
  global flag set, so per-file flags need a driver like the targeted run
  above.

## Raw TSV

`harness/filc/filc-scan-report.tsv` contains the targeted preprocessed
scans: the first 77 rows are the patched live tree
(`/home/john/src/qt-filc/qtbase/...`) and the next 108 rows are the stock
tree (`/home/john/src/qt32/stock-qt/...`). Rows are raw
`--filc-scan --preprocess --scan-tolerant` output in sorted file order.
