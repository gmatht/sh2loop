# Fil-C Qt/Kate patches

Patches for the Fil-C build of Qt and Kate. Apply them from the source tree root
with `patch -p1`.

0001-0011 patch qtbase. 0012-0013 patch Kate 25.12.0. The helper scripts that
configure these trees are in `../config/`.

## qtbase: corelib

- [0001-tagged-pointers.patch](0001-tagged-pointers.patch): keep tagged pointers
  in pointer-typed fields so Fil-C keeps the capabilities.
- [0002-atomics.patch](0002-atomics.patch): add `stdfil.h` and change atomic
  storage for Fil-C.
- [0003-qmodelindex.patch](0003-qmodelindex.patch): store the model index
  private pointer in a pointer field instead of an integer.
- [0004-alignment.patch](0004-alignment.patch): fix allocator and array data
  alignment handling.
- [0005-qtcore-filc-bringup.patch](0005-qtcore-filc-bringup.patch): corelib
  bring-up fixes. For example, disable the raw `clone` forkfd path and the
  PCRE2 JIT under Fil-C.
- [0006-remaining-targets-filc.patch](0006-remaining-targets-filc.patch):
  thread and test crash handler fixes for the remaining targets.
- [0007-tst-qvariant-filc.patch](0007-tst-qvariant-filc.patch): fix the
  qvariant test to use the current internal API.
- [0008-corelib-test-fixes.patch](0008-corelib-test-fixes.patch): keep hook
  pointers in pointer storage and fix corelib test failures.

## qtbase: GUI and Wayland

- [0009-qtgui-avx2-fallback.patch](0009-qtgui-avx2-fallback.patch): check
  `_mm256_lddqu_si256` at configure time and use an unaligned load if it fails
  at run time. Replace the AVX2 gather intrinsic with scalar loads under
  `#ifdef __FILC__`.
- [0010-qtwayland-extra-link-libraries.patch](0010-qtwayland-extra-link-libraries.patch):
  replace the hard-coded Wayland `libffi.a` with
  `${QT_WAYLAND_EXTRA_LIBRARIES}`. `configure-qt-gui.sh` sets it only when the
  static `wayland-client` archive needs libffi.
- [0011-qtgui-freetype-font-database.patch](0011-qtgui-freetype-font-database.patch):
  prefer the FreeType font database under `defined(__FILC__)` or when
  fontconfig is off, because fontconfig crashes under Fil-C.

## Kate

- [0012-kate-static-kateprivate.patch](0012-kate-static-kateprivate.patch):
  build `kateprivate` as a static library when `BUILD_SHARED_LIBS` is off.
- [0013-kate-smoke-hook.patch](0013-kate-smoke-hook.patch): add the
  `KATE_SMOKE` environment hook for a short Wayland smoke test.
