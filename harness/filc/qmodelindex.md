# QModelIndex pointer-or-id field (item 4)

Status: draft patch, 2026-12-25. No full Qt build was run.

Patch: `harness/filc/patches/0003-qmodelindex.patch`.

## Scanner sites

The scanner reported two sites in `src/corelib/itemmodels/qabstractitemmodel.h`:

- line 134: `QModelIndex::internalPointer()` cast the integer field `i` to
  `void *`;
- line 135: `QModelIndex::constInternalPointer()` cast the integer field `i`
  to `const void *`.

With the patch, the modified temp copy produces zero scanner rows for these
files. The scanner no longer sees a pointer cast in those functions.

## Design

`QModelIndex` holds either a pointer or an integer id, never both. The patch
keeps the two cases separate:

- `quintptr i` stays the legacy numeric value. For a pointer index it is the
  pointer address as an integer. For an id index it is the id.
- New `const void *p` field holds the capability-bearing pointer for a pointer
  index. For an id index it is `nullptr`.
- The pointer constructor sets both `i` (numeric value, for compatibility) and
  `p` (the real pointer). The id constructor sets `i` and leaves `p` null.
- `internalPointer()` returns `const_cast<void *>(p)`.
- `constInternalPointer()` returns `p`.
- `internalId()` still returns `i`, so its numeric result is unchanged for both
  cases.
- Equality, three-way comparison, `qHash`, and `qHashMulti` still use `i` and
  `m`, so their observable values stay the same as stock Qt.
- No `<stdfil.h>` helper is needed here. The pointer never goes through an
  integer local or integer field on its way to a dereference.

No separate boolean tag is needed. If `p` is non-null, the index holds a
pointer. If `p` is null, either the index holds an integer id or it is a
null-pointer index; in both cases the numeric value is zero for a null pointer,
so `internalId()` and equality behave as before.

### Row/column adjustment helper

`QModelIndex::withRowColumn(int, int)` is a private helper. It copies the index
and changes only `r` and `c`, preserving `i`, `m`, and `p`. The patch uses it
in `QAbstractItemModel::endMoveRows()` and `endMoveColumns()` instead of
rebuilding the index through `createIndex(..., internalPointer())`. That keeps
both pointer-based and id-based parent indexes intact.

## File changes

- `src/corelib/itemmodels/qabstractitemmodel.h`:
  - add `const void *p`;
  - set `p` in the default, pointer, and id constructors;
  - change `internalPointer()` and `constInternalPointer()` to return `p`;
  - add private `withRowColumn()`.
- `src/corelib/itemmodels/qabstractitemmodel.cpp`:
  - update four `endMoveRows()` / `endMoveColumns()` adjustments to use
    `withRowColumn()`;
  - update the `internalPointer()` documentation to say it returns `nullptr`
    for an id-based index.
- `src/corelib/itemmodels/qabstractproxymodel.h` / `.cpp`:
  - add `createSourceIndex(int row, int col, quintptr id) const`;
  - it calls `sourceModel()->createIndex(row, col, id)` so id-based source
    indexes stay id-based.
- `src/corelib/itemmodels/qidentityproxymodel.cpp`:
  - in `mapFromSource()` and `mapToSource()`, forward a non-null internal
    pointer with the pointer overload and a null internal pointer with
    `internalId()` and the id overload.
- `src/corelib/itemmodels/qtransposeproxymodel.cpp`:
  - in `uncheckedMapToSource()` and `uncheckedMapFromSource()`, forward a
    non-null internal pointer with the pointer overload and a null internal
    pointer with `internalId()` and the id overload.
- `src/corelib/itemmodels/qconcatenatetablesproxymodel.cpp`:
  - in `mapFromSource()`, forward a non-null internal pointer with the pointer
    overload and a null internal pointer with `internalId()` and the id
    overload.
- `src/corelib/kernel/qvariant.h` / `.cpp`:
  - change the `QVariant(const QModelIndex &)` noexcept expression from
    `8 + 2 * sizeof(quintptr)` to `8 + 3 * sizeof(quintptr)` so it matches
    the new 32-byte `QModelIndex` size and the `qvariant_p.h` static assert.
- `src/corelib/itemmodels/qabstractitemmodel_p.h`: inspected; no change needed.
  Its `createIndex(int, int, int)` overload still forwards to the public
  `quintptr` overload without storing the id in a pointer.

## Behavior change and compatibility

For a pointer-based index, `internalPointer()` and `constInternalPointer()`
return the original pointer with its Fil-C capability. For an id-based index,
they now return `nullptr` instead of a fabricated pointer built from the id.
That is the intended safety change: an integer id is never treated as a
dereferenceable pointer.

Callers that use `internalPointer()` as an opaque bit carrier and pass it back
to `createIndex()` must be updated to choose the pointer overload when
`internalPointer()` is non-null and the `quintptr` overload when it is null.
A null pointer index and a zero-id index both carry the same numeric value
`0`, so they need no distinction.

### Size / ABI effect

On LP64 the old layout is 24 bytes:

```text
int r; int c; quintptr i; wrapper m;
```

The new layout is 32 bytes because `p` is added after `m`. The old offsets of
`r`, `c`, `i`, and `m` are unchanged, and the class remains a trivially
relocatable literal type with the same public methods and signatures. The
class is still fully rebuilt inside the Fil-C Qt tree, so this is a source
compatibility change, not a mixed-ABI promise.

## Callers updated (coordinated follow-up)

`QVariant` now allocates `QModelIndex` on the heap because the 32-byte index
no longer fits in the 24-byte `MaxInternalSize` on LP64. The noexcept
expression was updated to match, so the `qvariant_p.h` static assert holds.

`QIdentityProxyModel`, `QTransposeProxyModel`, and
`QConcatenateTablesProxyModel` now test `constInternalPointer()`. A non-null
pointer is forwarded through the pointer overload. A null pointer is treated
as an id index and forwarded through `internalId()` and the id overload.
`QAbstractProxyModel::createSourceIndex()` gained a `quintptr` overload for
that id path.

Checked and not changed because these models use pointers only:
`qsortfilterproxymodel.cpp` (its own `Mapping *` pointer),
`qrangemodel_impl.h`, `qstandarditemmodel.cpp`, `qfilesystemmodel.cpp`,
`qtreewidget.cpp`, `qsqlquerymodel.cpp`, and `qsqltablemodel.cpp`.
`qandroidmodelindexproxy.cpp` already uses `internalId()` on the ID path.
`qtesttostring.h` and `QDebug` only print `internalPointer()`; they have no
dereference or forwarding path.

## Checks

- Generated the diff from clean copies of all nine changed files.
- `patch --dry-run -p1 -d ../qt32/stock-qt < harness/filc/patches/0003-qmodelindex.patch`
  passed for all nine files.
- Ran `harness/filc_pointer_roundtrip_scan.py --root /tmp/filc-qmodelindex2/edited --tsv`:
  zero rows for these files, compared with the two stock rows at
  `qabstractitemmodel.h:134,135`.
- No Qt compile, full build, or unit test was run.

## Uncertainty

- A small compile/smoke check should verify `sizeof(QModelIndex)` and confirm
  that pointer-based indexes still return a valid capability in
  `internalPointer()` and that id-based indexes return `nullptr` there while
  `internalId()` still returns the original id.
- A proxy smoke check should verify that an id-based source index keeps its
  id through `QIdentityProxyModel`, `QTransposeProxyModel`, and
  `QConcatenateTablesProxyModel` in both directions.
- `QVariant` now allocates `QModelIndex` on the heap on LP64 instead of using
  internal storage. This is a performance change, not a behavior change.
