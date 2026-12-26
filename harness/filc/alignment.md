# Item 5: alignment round trips

Status: patch written, not applied to Qt source, not built.

Owned files inspected:

- `src/corelib/global/qmalloc.cpp`
- `src/corelib/tools/qcontiguouscache.h`
- `src/corelib/tools/qcontiguouscache.cpp`
- `src/corelib/tools/qarraydata.h`
- `src/gui/painting/qpaintengine_raster.cpp`

Patch: `harness/filc/patches/0004-alignment.patch`

## Fil-C rule and header check

Inspected `/home/john/filc-0.687-linux-x86_64/pizfix/stdfil-include/stdfil.h`.
It provides `zmkptr`, `zandptr`, `zorptr`, `zxorptr`, and `zretagptr`.
These helpers keep a pointer's capability while changing its address.

For these path-alignment sites, the patch does not convert an integer back
to a pointer. It keeps the pointer in a pointer variable and uses an integer
only for the offset or misalignment calculation. The aligned pointer is
then formed by pointer arithmetic from the original pointer, so it keeps the
capability and bounds of the allocation. This is standard C++ and works with
both `fil++` and the normal Qt compiler.

## Sites and changes

### 1. `src/corelib/global/qmalloc.cpp:55` — `qReallocAligned` alignment path

Original code:

```cpp
quintptr faked = reinterpret_cast<quintptr>(real) + alignment;
faked &= ~(alignment - 1);
void **faked_ptr = reinterpret_cast<void **>(faked);
```

This turns the allocation pointer into an integer and back into a pointer.
The patch keeps `real` as `char *` and computes only the aligned offset:

```cpp
char *realBytes = static_cast<char *>(real);
const quintptr realAddress = reinterpret_cast<quintptr>(realBytes);
const quintptr alignedAddress =
        (realAddress + alignment) & ~(quintptr(alignment) - 1);
char *fakedBytes = realBytes + (alignedAddress - realAddress);
void **faked_ptr = reinterpret_cast<void **>(fakedBytes);
```

The aligned pointer is derived by pointer arithmetic from `realBytes`.
The saved allocation pointer at `faked_ptr[-1]` stays a pointer-typed field.
The `newoffset` calculation also uses `fakedBytes - realBytes` directly.
The alignment result is numerically the same as before.

### 2. `src/corelib/global/qmalloc.cpp:30` — fast path in `qReallocAligned`

The old fast path returned `oldptr` when `realloc` returned the same
allocation. Under Fil-C, `oldptr` can carry the capability of the old
allocation even after `realloc` resizes it. The patch always returns
`newptr + 1`, which is derived from the pointer returned by `realloc`.
The stored header is written again with the same value. The size and
alignment behavior is unchanged.

`qMallocAligned` and `qFreeAligned` need no change. `qFreeAligned` already
reads the saved allocation pointer from `ptr2[-1]` and passes that pointer
to `free`.

### 3. `src/corelib/tools/qarraydata.h:169` — `QTypedArrayData::dataStart`

Original code:

```cpp
void *start =  reinterpret_cast<void *>(
    (quintptr(data) + sizeof(QArrayData) + alignment - 1) & ~(alignment - 1));
return static_cast<T *>(start);
```

This converts the header pointer to an integer and back. The patch starts
from `char *base = reinterpret_cast<char *>(data)`, advances by
`sizeof(QArrayData)`, and advances again by the alignment correction:

```cpp
char *base = reinterpret_cast<char *>(data);
char *start = base + sizeof(QArrayData);
const quintptr alignmentMask = quintptr(alignment) - 1;
const quintptr misalignment = reinterpret_cast<quintptr>(start) & alignmentMask;
if (misalignment)
    start += quintptr(alignment) - misalignment;
return reinterpret_cast<T *>(start);
```

`start` stays a `char *` until the final cast to `T *`. The result is the
same aligned address inside the allocation.

### 4. `src/gui/painting/qpaintengine_raster.cpp:3559` — `alignAddress`

Original code:

```cpp
return (uchar *)(((quintptr)address + alignmentMask) & ~alignmentMask);
```

This converts the `uchar *` address to an integer and back. The patch keeps
`address` as `uchar *` and adds the alignment correction by pointer
arithmetic:

```cpp
const quintptr misalignment = reinterpret_cast<quintptr>(address) & alignmentMask;
if (misalignment)
    address += (alignmentMask + 1) - misalignment;
return address;
```

The only callers pass `0xf` as the mask, so the result is the same 16-byte
aligned address. The stack and heap raster pool buffers keep their Fil-C
capability.

### 5. `qcontiguouscache.h` and `qcontiguouscache.cpp` — no real site

No pointer-to-integer-to-pointer cast exists in these files. The current
scanner report did not list them, and the source confirms that:
`QContiguousCacheData::allocateData` passes `size` and `alignment` to
`qMallocAligned` and returns the placement-new pointer; `freeData` calls
`qFreeAligned`. They need no patch. They depend on the `qmalloc.cpp` fix.

## Uncertainty and limits

- I did not compile Qt. The patch was tested as an isolated Fil-C program
  that contains the same realloc, data-start, and address-alignment logic.
- `alignAddress` still assumes `alignmentMask` is `2^n - 1`, as the old
  formula did. Both current call sites pass `0xf`.
- `qarraydata.h` assumes the allocation has enough padding for the aligned
  start. Qt's `calculateHeaderSize` provides that padding; this patch does
  not change the size calculation.
- The fast path change writes `*newptr = newptr` on an in-place `realloc`.
  This is the same value that was already stored there and is not shared
  concurrently by the reallocation API contract.
- `qxcbnativeinterface.cpp:303` is not owned by this item and was not
  changed. The scanner audit owner should handle it.

## Checks run

1. `patch --dry-run -p1 < 0004-alignment.patch` on a clean temporary copy of
   the five owned files from `../qt32/stock-qt`: exit 0. It checked and
   applied cleanly to `qmalloc.cpp`, `qarraydata.h`, and
   `qpaintengine_raster.cpp`; the two `qcontiguouscache` files had no diff.
2. Compiled and ran the isolated Fil-C test with
   `/home/john/filc-0.687-linux-x86_64/build/bin/fil++ -std=c++17` at `-O0`
   and `-O2`. The test covered `qReallocAligned` with alignments 8, 16, 32,
   and 64; reallocation, content preservation, and `qFreeAligned`;
   `dataStart` with 64-bit elements; and `alignAddress` on a stack buffer.
   Result: `ok`, exit 0 at both optimization levels.
3. `cmp` confirmed the stock source files were not changed.
