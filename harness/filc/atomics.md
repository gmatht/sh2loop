# Item 3: tagged values in atomics

Owner: atomics. Source base: `../qt32/stock-qt` (read-only).
Owned files only: `src/corelib/kernel/qobject_p_p.h`,
`src/corelib/thread/qthread_p.h`.
Patch: `harness/filc/patches/0002-atomics.patch`.
No other Qt files were changed. No full Qt build was run.

## Sites

1. `QObjectPrivate::TaggedSignalVector` and
   `QObjectPrivate::ConnectionData::orphaned` in `qobject_p_p.h`.
   The old code stored a pointer in `quintptr c` and used
   `std::atomic<TaggedSignalVector>`. Under Fil-C this drops the pointer
   capability and has an integer-tagged atomic.

2. `QtPrivate::BindingStatusOrList` in `qthread_p.h`.
   The old code stored either a `QBindingStatus *` or a low-bit-tagged
   `std::vector<QObject *> *` in `std::atomic<quintptr> data`.

## Changes

### `qobject_p_p.h`

- Include `<stdfil.h>`.
- `TaggedSignalVector::c` is now `void *`, not `quintptr`.
- A `Connection *` is stored directly as a pointer. A `SignalVector *` is
  stored as `zorptr(v, 1u)` so the capability stays in the pointer value.
- Decoding `SignalVector *` tests the low address bit and clears it with
  `zandptr(c, ~quintptr(1u))`. `Connection *` is returned by a checked cast
  from the stored pointer.
- Added `explicit operator bool()` for the existing truth tests, and kept
  `operator uintptr_t()` for API compatibility; it returns the address bits
  only and performs no pointer round trip.
- Added nested `ConnectionData::TaggedSignalVectorAtomic`, backed by
  `std::atomic<void *>`. It keeps the existing `.load()`, `.exchange()`, and
  `.compare_exchange_strong()` calls in `qobject.cpp` unchanged.
- `ConnectionData::orphaned` now uses `TaggedSignalVectorAtomic` instead of
  `std::atomic<TaggedSignalVector>`.

### `qthread_p.h`

- Include `<stdfil.h>`.
- `BindingStatusOrList::data` is now `std::atomic<void *>`.
- A binding status is stored as its ordinary pointer. A list is stored as
  `zorptr(list, 1u)`. Decoding a list clears the tag with
  `zandptr(ptr, ~quintptr(1u))`.
- `isList`, `isNull`, `isBindingStatus`, and `decodeList` now take or return
  pointers instead of `quintptr`. Low-bit tests cast the pointer address to
  `quintptr` only for the test; they do not reconstruct a pointer from an
  integer.
- Existing `qthread.cpp` code that calls `.store()` still matches: the
  encoded values are now `void *` and the atomic is a pointer atomic.

## Checks

- `patch --dry-run -p1` on a clean temporary copy of both files: exit 0.
- Fil-C 0.687 syntax check of both modified headers:
  `fil++ -std=c++20 -fsyntax-only` with the stock Qt include paths: exit 0.
- The scanner on the two modified files: exit 0, no site rows.
- Standalone Fil-C 0.687 probes under `/tmp`:
  - `std::atomic<void *>` exchange and compare-exchange with
    `zorptr`/`zandptr` tagged pointers: pass.
  - `std::atomic<TaggedSignalVector>`-equivalent model using pointer storage
    and pointer atomics: pass at `-O0`.
  - Clearing the tag and passing the result to `free` / `delete[]`: pass.
- No full Qt compile, link, or runtime test was run.

## Uncertainty / follow-up

- The patch includes `<stdfil.h>` unconditionally. That matches the Fil-C
  build target. If the patched tree must also compile with a stock compiler,
  a `__FILC__` guard would be needed.
- `operator uintptr_t()` remains on `TaggedSignalVector` for compatibility.
  Confirm no external private-header user relies on it for pointer
  reconstruction.
- The patch was not compiled in a full Qt build and was not tested through
  `QObject` signal/slot or `QThread` runtime paths.
- `qobject.cpp` and `qthread.cpp` were inspected but not changed. The new
  wrapper keeps their call sites source-compatible.
