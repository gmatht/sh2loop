# Item 2 report: tagged pointer classes

Status: patch prepared and checked locally, not committed, not built as Qt.
Owner: `tagged-pointers`.
Base: read-only `../qt32/stock-qt` (Qt 6.10.2 qtbase, `000d6c62`).
Patch: `harness/filc/patches/0001-tagged-pointers.patch`.

All changes keep C++ classes and templates. Tagged pointers are stored in
pointer-typed fields. Integer bit reads use `reinterpret_cast<quintptr>` only
to inspect bits; pointer reconstruction uses `<stdfil.h>` helpers.

## Files changed

1. `src/corelib/tools/qtaggedpointer.h`
   - Scanner site: `qtaggedpointer.h:122` (`tagged-integer-field`).
   - Field `d` changed from `quintptr` to `void *`.
   - Constructor uses `zorptr(pointer, tag)`.
   - Pointer assignment uses `zretagptr(newptr, d, pointerMask())`; null
     assignment keeps the low tag bits through `zretagptr(nullptr, d, ...)`.
   - `setTag` clears/sets bits with `zandptr` and `zorptr`.
   - `data()` uses `zandptr(d, pointerMask())`.
   - `tag()` reads low bits with `reinterpret_cast<quintptr>`.
   - `QTypeInfo` merger uses `void *` instead of `quintptr`.
   - Adds `#include <stdfil.h>`.

2. `src/corelib/kernel/qpropertyprivate.h`
   - Scanner sites: `qpropertyprivate.h:267,312,358`
     (`tagged-integer-field`), plus `QPropertyBindingData::d_ptr` and
     `QPropertyObserver::prev` storage.
   - `QPropertyProxyBindingData::d_ptr` and
     `QPropertyBindingData::d_ptr` changed from `quintptr` to `void *`.
   - `hasBinding` / `isNotificationDelayed` read tag bits with
     `reinterpret_cast<quintptr>`.
   - `binding()` and `proxyData()` rebuild pointers with `zandptr`.
   - `d_ref()` now returns `void *&`; `d()` returns `void *`.
   - `QTagPreservingPointerToPointer` stores `void **d`. It accepts
     `T **`, `void **`, and `QTaggedPointer<T, Tag> *` slots. `setPointer`
     uses `zretagptr` to preserve tag bits; `get` uses `zandptr`.
   - Adds `#include <stdfil.h>`.

3. `src/corelib/kernel/qproperty.h`
   - Scanner site: `qproperty.h:854` (`direct-expr-roundtrip`).
   - `QUntypedBindable::metaType` now passes
     `zorptr(&result, MetaTypeAccessorFlag)` instead of integer-OR pointer.
   - Adds `#include <stdfil.h>`.

4. `src/corelib/kernel/qproperty_p.h`
   - Scanner site: `qproperty_p.h:472` (`function-boundary`).
   - `setObservers` and `setFirstObserver` store observer pointers directly
     in `void *` `d_ptr`; `prev` uses the new `void **` slot form.
   - `fixupAfterMove` tests the binding bit by value read only, casts `d`
     with `static_cast`, and points `prev` to `&d`.
   - `firstObserver` casts `d()` with `static_cast<QPropertyObserver *>`.

5. `src/corelib/kernel/qproperty.cpp`
   - Scanner sites: `qproperty.cpp:51,109,135,162`
     (`tagged-integer-field`) and all related `d_ptr` use.
   - `addObserver` sets/gets the observer pointer through `void *`.
   - `addProperty` uses `zorptr(delayed, DelayedNotificationBit | bindingBit)`
     and points `prev` at `&delayed->d_ptr`.
   - `evaluateBindings` copies the pointer field directly, checks the delayed
     bit by value read only, and points `prev` at `&bindingData->d_ptr`.
   - `notify` reads tag bits by value read only and clears the delayed bit
     with `zandptr` before making `QPropertyObserverPointer`.
   - `setBinding` stores the binding pointer with `zorptr(newBindingRaw,
     BindingBit)`.
   - Zero assignments to the pointer field use `nullptr`.
   - Adds `#include <stdfil.h>`.

6. `src/corelib/thread/qreadwritelock.h`
   - Scanner sites: `qreadwritelock.h:123,168` (`tagged-integer-field`).
   - `QReadLocker::q_val` and `QWriteLocker::q_val` changed from `quintptr`
     to `void *`.
   - Constructor stores the lock pointer in `void *`.
   - `relock` sets low bit with `zorptr`; `unlock` clears it with `zandptr`.
   - `readWriteLock()` rebuilds the lock pointer with `zandptr`.
   - Low-bit tests and misalignment assertions read bits with
     `reinterpret_cast<quintptr>` only.
   - Adds `#include <stdfil.h>`.

7. `src/corelib/thread/qreadwritelock.cpp`
   - Scanner sites: `qreadwritelock.cpp:214,392`
     (`direct-expr-roundtrip`).
   - Read-count increments/decrements now use
     `zmkptr(d, reinterpret_cast<quintptr>(d) +/- (1U<<4))`, preserving the
     capability from `d` instead of round-tripping through integer.
   - Other `quintptr(d)` uses in this file only inspect bits or counts; they
     do not reconstruct a pointer.
   - Adds `#include <stdfil.h>`.

## Unproven or follow-up items

- `qproperty.h:854` passes the tagged `&result` pointer to a getter. The
  consumer may be outside qtbase (for example a QML proxy bindable getter in
  qtdeclarative). If that consumer masks the flag by integer
  pointer→integer→pointer, it needs a matching `zandptr`/`zmkptr` change. Not
  checked here.
- `QPropertyBindingData` is a friend of `QQmlPropertyBinding` (forward
  declared here, implemented outside qtbase). If that class accesses
  `d_ptr` directly as `quintptr`, it needs a follow-up. Not checked here.
- `qreadwritelock.cpp` still creates the sentinel `dummyLockedForRead` and
  `dummyLockedForWrite` pointers from integer constants 1 and 2. They are
  never dereferenced and the scanner did not flag them. Left unchanged.
- `QAtomicPointer` internals under Fil-C were not linked or tested here.
  This patch only changes the tag storage in the owned files.
- Layout sizes of the touched fields stay pointer-sized, but this is a source
  transform, not binary compatibility with stock Qt.
- No full Qt build, Fil-C link, or runtime Qt test was run. The patch must be
  applied to a clean Fil-C working copy and tested later.

## Checks run

All checks used `/home/john/filc-0.687-linux-x86_64/build/bin/fil++` and the
real Fil-C 0.687 `stdfil.h`.

- Header syntax check: a test TU including modified `qtaggedpointer.h`,
  `qreadwritelock.h`, `qproperty.h`, and `qproperty_p.h` passed
  `fil++ -std=c++20 -fsyntax-only` with exit 0.
- Object compile:
  - modified `qproperty.cpp` passed `fil++ -std=c++20 -O0 -c`, exit 0.
  - modified `qreadwritelock.cpp` passed `fil++ -std=c++20 -O0 -c`, exit 0.
- Small standalone Fil-C tests for `QTaggedPointer` tag/retag/null
  operations, `QTagPreservingPointerToPointer` on plain, `void *`, and
  `QTaggedPointer` slots, `QReadLocker` lock/unlock/null behavior, and
  `zmkptr`/`zandptr` on sentinel and null values all exited 0.
- `patch --dry-run -p1` against clean copies of all seven files exited 0.

## Not touched

- `../qt32/stock-qt` and all other read-only trees.
- `qobject_p_p.h` and `qthread_p.h` (owned by the atomics task).
- No commits were made.
