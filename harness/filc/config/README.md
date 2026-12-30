# Fil-C Qt/Kate config scripts

Helper scripts for the static Fil-C Qt/Kate desktop build. The source patches
are in `../patches/` (0009-0013 continue the qtbase series in the same
directory).

- `build-font-deps.sh` builds static Fil-C expat, FreeType and Fontconfig in
  `wl-prefix` when the library is missing (`--force` rebuilds).
- `install-fonts.sh` creates the flat `<Qt prefix>/lib/fonts` links used by
  `QFreeTypeFontDatabase`. Existing links are left alone.
- `configure-qt-gui.sh` reconfigures an existing Qt build with FreeType,
  Fontconfig, HarfBuzz and the PNG/JPEG/GIF/ICO image plugins on. It adds a
  static `libffi.a` only when the selected `wayland-client` archive needs it.
- `extract-kf6-qrc.sh` extracts KF6 qrc objects from static archives.
- `build-kiconengine-plugin.sh` builds the static `KIconEnginePlugin` objects
  only for a static Qt build (the shared build uses the `.so` plugin).
- `kate-prelude.cmake` is the `CMAKE_PROJECT_INCLUDE` hook for static Kate. It
  adds each static plugin, qrc object and extra library only if the file
  exists, so a normal build is not changed.
- `configure-kate.sh` runs the helper scripts and configures static Kate with
  `kate-prelude.cmake`.

The qtsvg `imageformats` change is not needed once Qt is configured with
`FEATURE_imageformatplugin=ON`; qtsvg's upstream `QT_FEATURE_imageformatplugin`
check builds the plugin.
