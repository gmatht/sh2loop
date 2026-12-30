# Scanner audit

Status: audit only, 2026-12-25. Read-only; no Qt source or scanner changed.

Baseline checked with the legacy Python scanner, which was removed after the
Go scanner parity corpus became the oracle. The old command used
`--root ../qt32/stock-qt --tsv`.

Result: 24 data rows, 4407 files scanned (excluding `src/3rdparty`).

Item scopes in `filc-plan.md`:

- **Item 2**: tagged pointer classes and property/observer/read-write-lock files.
- **Item 3**: tagged values in atomics (`qobject_p_p.h`, `qthread_p.h`).
- **Item 4**: `QModelIndex` pointer-or-id.
- **Item 5**: alignment round trips (`qmalloc.cpp`, `qcontiguouscache*`,
  `qarraydata.h`, `qpaintengine_raster.cpp`).

## Summary

- 21 of 24 rows are inside items 2-5.
- 3 rows are outside those scopes: `qproperty.h:854`, `qvariant.h:146`,
  and `qxcbnativeinterface.cpp:303`.
- One row is a definite false positive for the pointer→integer→pointer
  pattern: `qxcbnativeinterface.cpp:303`.
- Two outside-scope rows are real unsafe patterns and need an owner:
  `qvariant.h:146` (real tagged pointer field) and `qproperty.h:854` (real
  pointer/flag round trip, dereference unproven in qtbase).
- One clear site was missed: `qproperty_p.h:464-465`.

## Row-by-row audit

| # | Scanner row | Verdict | Exact evidence and dereference | Item / scope |
|---|---|---|---|---|
| 1 | `qmalloc.cpp:55` | Confirmed | `qmalloc.cpp:53-54` converts `real` to `quintptr` and aligns it with integer math; line 55 casts to `void **`; line 66 dereferences `faked_ptr[-1] = real`; `qFreeAligned` reads `ptr2[-1]` at line 76. | Item 5 |
| 2 | `qabstractitemmodel.h:134` | Confirmed | `QModelIndex` stores `quintptr i` (line 170). The pointer constructor stores `quintptr(ptr)` at line 166; line 134 casts `i` to `void *`; line 168 also stores an integer id in the same field. Real dereference is outside the header: `qsortfilterproxymodel.cpp:268-271` gets `p = internalPointer()` and dereferences `static_cast<const Mapping*>(p)->source_parent`. Scanner `deref_at` line 210 is only a declaration, not a dereference. | Item 4 |
| 3 | `qabstractitemmodel.h:135` | Confirmed | Same `quintptr i` field and line 166 pointer store; line 135 casts `i` to `const void *`. Real dereference example: `qrangemodel_impl.h:1144-1145` passes `constInternalPointer()` to `childrenOf(parentRow)`; `qrangemodel_impl.h:2382-2383` also uses it. Scanner `deref_at` line 211 is only a declaration. | Item 4 |
| 4 | `qobject_p_p.h:49` | Confirmed | `TaggedSignalVector` stores `quintptr c` (line 40). Constructor at line 45 stores `quintptr(SignalVector*) | 1`; line 49 masks off bit 0 and casts back to `SignalVector *`. Dereference: `qobject.cpp:402-404` casts `o` to `SignalVector*`, reads `v->nextInOrphanList`, and frees `v`; lines 406-408 do the same for `Connection*`. | Item 3 |
| 5 | `qproperty.cpp:51` | Confirmed | `addObserver()` gets `auto &d = ptr->d_ref()` at line 49 (a reference to `QPropertyBindingData::d_ptr`, a `quintptr`); line 51 casts `d` to `QPropertyObserver*`; line 56 stores an observer pointer back as `quintptr`. The local is copied into `observer->next` at line 53 and used by later observer walks. Scanner’s `source_line=106`/`delayed` provenance is wrong for this call; line 49 is the real source. | Item 2 |
| 6 | `qproperty.cpp:109` | Confirmed | `addProperty()` stores a proxy pointer into `bindingData->d_ptr` as `quintptr` at lines 106-107; line 109 casts `delayed->d_ptr` to `QPropertyObserver*`; line 110 immediately writes `observer->prev` (dereference). | Item 2 |
| 7 | `qproperty.cpp:135` | Confirmed | `evaluateBindings()` restores `bindingData->d_ptr` from `delayed->d_ptr` at line 132; line 135 casts `bindingData->d_ptr` to `QPropertyObserver*`; line 136 dereferences `observer->prev`. | Item 2 |
| 8 | `qproperty.cpp:162` | Confirmed; scanner called it unproven | `notify()` masks `delayed->d_ptr` with `~DelayedNotificationBit` and casts to `QPropertyObserver*` at line 162. Line 165 tests the wrapper, and line 166 calls `observer.notify(...)`; `QPropertyObserverPointer::notify` dereferences its `ptr` at `qproperty_p.h:883-885`. So the dereference exists. | Item 2 |
| 9 | `qproperty.h:854` | Real round trip; dereference unproven in qtbase | `reinterpret_cast<void *>(quintptr(&result) | MetaTypeAccessorFlag)` takes the address of stack `QMetaType result`, converts it to an integer, ORs flag `0x1` (defined line 596), and converts back to `void *` for `iface->getter` (signature line 581). Lines 849-851 say this is the QML proxy-bindable special case. No getter in qtbase implements the flag check, so a dereference cannot be proven here; audit QtDeclarative/QML before treating it as a panic. File is owned by item 2, but the pattern is outside item 2’s stated scope. | **Outside items 2-5** |
| 10 | `qproperty_p.h:472` | Confirmed; scanner called it unproven | `firstObserver()` casts `ptr->d()` to `QPropertyObserver*` at line 472. `d()` returns `quintptr` from `d_ref()`/`d_ptr` (`qpropertyprivate.h:301-308`). Callers dereference it: `qproperty.cpp:527-530` calls `observer.nextObserver()` and `observer.unlink()` on the result; `QPropertyObserverPointer` holds a real `QPropertyObserver *ptr` (`qproperty_p.h:124`) and dereferences it. | Item 2 |
| 11 | `qpropertyprivate.h:267` | Confirmed | `binding()` reads `quintptr dd = d();` at line 265 and returns `reinterpret_cast<QPropertyBindingPrivate*>(dd - BindingBit)` at line 267. `d_ptr` is populated with `reinterpret_cast<quintptr>(newBinding.data()) | BindingBit` in `qproperty.cpp:565-566`. Caller dereferences: `qproperty.cpp:548-552` calls `existingBinding->isUpdating()`. Scanner’s `source_line=353`/`ptr` provenance is wrong; the actual source is `d_ptr`/`d()`. | Item 2 |
| 12 | `qpropertyprivate.h:312` | Confirmed | `proxyData()` masks `quintptr d_ptr` with `~(BindingBit|DelayedNotificationBit)` and casts to `QPropertyProxyBindingData*`. Direct dereference: `d_ref()` does `return proxyData()->d_ptr` at line 305; more uses at `qproperty.cpp:526,455-457`. | Item 2 |
| 13 | `qpropertyprivate.h:358` | Real tagged-pointer type-pun path; dereference unproven in qtbase | `QTagPreservingPointerToPointer` stores `quintptr *d` (line 366), aliasing a pointer-typed slot as integer. `setPointer()` writes `quintptr(ptr) | tag` through `*d` at line 353; `get()` casts `*d & pointerMask()` back to `T*` at line 358. Callers in qtbase use `setPointer()`, `operator bool`, and assignment (`qproperty.cpp:768,786`; `qproperty_p.h:183-184`), but no `get()` call appears in qtbase. Scanner `deref_at=qpropertyprivate.h:62` is the unrelated `QPropertyBindingPrivatePtr::get()` in another class; it is not evidence for this row. | Item 2 |
| 14 | `qvariant.h:146` | Confirmed | `QVariant::Private` stores `quintptr packedType` as a bitfield at line 132. Constructors write `quintptr(iface) >> 2` (`qvariant_p.h:78,94`; `qvariant.cpp:619,627`); `typeInterface()` reconstructs `packedType << 2` and casts to `const QMetaTypeInterface *` at line 146. Real dereference: `qvariant.cpp:59` reads `d->typeInterface()->size`. | **Outside items 2-5** |
| 15 | `qreadwritelock.cpp:214` | Real tagged state cast; scanner deref evidence wrong | `d` is loaded from `QAtomicPointer<QReadWriteLockPrivate>` at line 195. Line 212 detects state bit `StateLockedForRead`; line 214 adds `1U<<4` through `quintptr` and casts back to `QReadWriteLockPrivate*`; line 217 stores it back into the atomic pointer. This is a state/counter sentinel (values based on `StateLockedForRead=1`), not a normal object pointer when the tag is set. Scanner `deref_at` line 228 is a different `val` from `QReadWriteLockPrivate::allocate()` at line 227, so it is not a dereference of line 214. Still a tagged value in a pointer field and in item 2’s file scope. | Item 2 |
| 16 | `qreadwritelock.cpp:392` | Confirmed tagged state cast | `unlock()` checks the read-state bits at line 389; line 392 subtracts `1U<<4` through `quintptr` and casts to `QReadWriteLockPrivate*`; line 393 stores it back into `d_ptr`. No dereference of this tagged value; state values `<=2` are handled as sentinels at lines 383-386. Same Fil-C tagged-value issue as row 15. | Item 2 |
| 17 | `qreadwritelock.h:123` | Confirmed | `QReadLocker` stores `QReadWriteLock*` as `quintptr q_val` at line 131; `q_val` low bit is the lock-state tag; line 123 masks it and casts back to `QReadWriteLock*`. Direct dereference at line 107: `readWriteLock()->unlock()`; also line 116 `lockForRead()`. | Item 2 |
| 18 | `qreadwritelock.h:168` | Confirmed | Same design in `QWriteLocker`: stores pointer as `quintptr q_val` at line 177; line 168 masks and casts back; direct dereference at line 152 `readWriteLock()->unlock()` and line 161 `lockForWrite()`. | Item 2 |
| 19 | `qthread_p.h:137` | Confirmed | `BindingStatusOrList` stores `std::atomic<quintptr> data` at line 167. `encodeBindingStatus()` stores `quintptr(status)` at line 159; `bindingStatus()` loads it and casts back to `QBindingStatus*` at line 137. Dereference: destructor calls `delete status` at lines 114-115; stored `bindingStorage.bindingStatus` is dereferenced at `qproperty_p.h:538,563` and `qbindingstorage.h:60`. Scanner `deref_at` line 260 is only a declaration. | Item 3 |
| 20 | `qthread_p.h:152` | Confirmed | `encodeList()` stores `quintptr(list) | 1` at line 164 in the same `std::atomic<quintptr>` field; `decodeList()` masks bit 0 and returns `List*` at line 152. Dereference: `qthread.cpp:633-635` iterates `*pendingObjects` and deletes it; line 698 calls `objectList->push_back`; destructor deletes `list()` at line 179. | Item 3 |
| 21 | `qarraydata.h:169` | Confirmed | `dataStart()` converts `data` to `quintptr`, adds header size/alignment, masks, and casts to `void*` at lines 169-170; returns `T*` at line 171. Called from `qarraydata.cpp:182` (`allocateHelper`) and `qarraydatapointer.h:473`; the returned storage is used/dereferenced by container data access. Scanner calls it stored-pointer; the result is returned and used. | Item 5 |
| 22 | `qtaggedpointer.h:122` | Confirmed | Constructor at line 50 stores `quintptr(pointer) | quintptr(tag)` in `d` (field declared later in class); `data()` masks and casts back to `T*` at line 122. Direct dereference at line 62 `return *data()` in `operator*()`; also `operator->()` line 67 and many callers. | Item 2 |
| 23 | `qpaintengine_raster.cpp:3559` | Confirmed | `alignAddress()` at lines 3557-3560 converts `uchar *address` to `quintptr`, aligns with integer math, and casts back to `uchar *`. Result is passed as `rasterPoolBase` to `raster_reset` at line 3594 and used as the raster pool; the heap path does the same at line 3641. | Item 5 |
| 24 | `qxcbnativeinterface.cpp:303` | **Rejected as pointer→integer→pointer** | `getTimestamp()` is declared `xcb_timestamp_t QXcbConnection::getTimestamp()` (`qxcbconnection.h:156`) and returns a 32-bit X11 timestamp, not a pointer. Line 303 therefore converts integer `xcb_timestamp_t` to `void*` via `quintptr`; there is no pointer origin and no dereference. It is an integer-as-void* API convention, not this scanner pattern. Similar code is at lines 287, 295 and 135-145 of the same file. | **Outside items 2-5** |

## Likely false positives and weak scanner evidence

- **False positive:** `qxcbnativeinterface.cpp:303` (row 24). This is
  integer→pointer from `xcb_timestamp_t`, not pointer→integer→pointer.
- **False dereference attribution:** `qpropertyprivate.h:358` (row 13)
  points at `get()` at line 62, but line 62 belongs to
  `QPropertyBindingPrivatePtr`, not `QTagPreservingPointerToPointer`.
  The latter’s `get()` is unused in qtbase.
- **False dereference attribution:** `qreadwritelock.cpp:214` (row 15)
  points at line 228 `val->writerCount`, but that `val` comes from
  `allocate()` at line 227; the line 214 value is only stored into `d_ptr`.
- **Declaration is not a dereference:** `qabstractitemmodel.h:210-211`
  (rows 2-3) and `qthread_p.h:260` (row 19) are declarations. Real
  dereferences were found elsewhere and are listed in the table.
- **Wrong provenance fields:** `qproperty.cpp:51` (row 5) reports
  `source_line=106`/`delayed`; the actual source is `ptr->d_ref()` at line
  49. `qpropertyprivate.h:267` (row 11) reports `source_line=353`/`ptr`;
  the actual source is `d_ptr` through `d()`.
- **Under-called dereferences:** `qproperty.cpp:162` (row 8) and
  `qproperty_p.h:472` (row 10) are marked `unproven`, but callers dereference
  the resulting observer pointer.
- Rows marked `stored-pointer` or `returned-pointer`
  (`qproperty.cpp:51`, `qobject_p_p.h:49`, `qarraydata.h:169`,
  `qpaintengine_raster.cpp:3559`, `qthread_p.h:152`) do have downstream
  uses/dereferences; the scanner simply did not follow every path.

## Missed site (clear from source)

- **`qproperty_p.h:464-465`** in `QPropertyBindingDataPointer::fixupAfterMove`:
  `auto &d = ptr->d_ref()` at line 453 gets a `quintptr` reference;
  line 464 casts `d` to `QPropertyObserver*`; line 465 immediately
  dereferences `observer->prev`. This is the same `d_ptr` observer-pointer
  round trip as rows 5-8 and should belong to item 2. The scanner did not
  report it, likely because `d` comes through `d_ref()` and a reference.

Related type-pun hazards for item 2 review (not separate pointer→integer→
pointer value rows):

- `qproperty.cpp:52,110,136`, `qproperty_p.h:80,363,465` cast
  `&d`/`&delayed->d_ptr` to `QPropertyObserver**`.
- `qpropertyprivate.h:330-343` stores `quintptr *` aliases of pointer-typed
  slots in `QTagPreservingPointerToPointer`.
- `qreadwritelock.cpp:36-37` creates small sentinel pointers from
  `quintptr(StateLockedForRead)`/`StateLockedForWrite`. These are
  integer-to-pointer sentinels, not pointer-origin round trips.

## Scope gaps for the plan

1. **`qvariant.h:146`** is a real tagged pointer field (`packedType`) and is
   not assigned to items 2-5. Recommend adding it to item 2 or giving it a
   named owner. It is used on the common `QVariant` path and is dereferenced
   at `qvariant.cpp:59`.
2. **`qproperty.h:854`** is a real pointer-plus-flag round trip. Item 2 owns
   the file, but its brief does not cover the `QBindableInterface` flag.
   Assign a follow-up to check QtDeclarative/QML getter implementations for
   the flag and for a dereference.
3. **`qxcbnativeinterface.cpp:303`** is outside items 2-5 and is not a
   pointer round trip. If Fil-C rejects the `void*` timestamp convention,
   handle it in a separate XCB/native-interface audit; do not count it as a
   scanner hit.

## Not changed

Only `harness/filc/scanner-audit.md` was written. No scanner code or Qt
source was modified.
