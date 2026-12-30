#!/usr/bin/env bash
# Reconfigure an existing static Fil-C Qt build with GUI font/image features.
#
# Usage:
#   harness/filc/config/configure-qt-gui.sh [qtbase-source] [build-dir] [-- extra cmake args]
#
# The build directory must already have a CMakeCache.txt from the base Fil-C Qt
# configure. The script enables FreeType, Fontconfig, HarfBuzz, PNG, JPEG, GIF,
# ICO and imageformatplugin. It passes QT_WAYLAND_EXTRA_LIBRARIES only when
# the configured wayland-client is a static archive that still needs libffi.
set -euo pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
root=${QT_FILC_ROOT:-/home/john/src/qt-filc}
qt_src=${1:-$root/qtbase}
qt_build=${2:-$root/build}
if [ "${3:-}" = "--" ]; then shift 3; else shift $(( $# < 2 ? $# : 2 )); fi
wl_prefix=${WL_PREFIX:-$root/wl-prefix}
cmake=${CMAKE:-/home/john/src/v32/.tools/cmake-3.31.6-linux-x86_64/bin/cmake}

if [ ! -f "$qt_build/CMakeCache.txt" ]; then
    echo "configure-qt-gui: $qt_build is not configured yet" >&2
    exit 1
fi

extra_libs=""
wayland_lib=$(sed -n 's/^Wayland_Client_LIBRARY:[^=]*=//p' "$qt_build/CMakeCache.txt" | head -n 1)
if [ -z "$wayland_lib" ] && [ -f "$wl_prefix/lib/libwayland-client.a" ]; then
    wayland_lib="$wl_prefix/lib/libwayland-client.a"
fi
if [[ "$wayland_lib" == *.a && -f "$wayland_lib" ]] && \
   nm -u "$wayland_lib" 2>/dev/null | command grep -F 'ffi_prep_cif' >/dev/null; then
    ffi_lib=$(PKG_CONFIG_PATH="$wl_prefix/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}" \
        pkg-config --variable=libdir libffi 2>/dev/null || true)
    if [ -n "$ffi_lib" ] && [ -f "$ffi_lib/libffi.a" ]; then
        extra_libs="$ffi_lib/libffi.a"
    else
        echo "configure-qt-gui: static wayland-client needs libffi, but libffi.a was not found" >&2
        exit 1
    fi
fi

args=(
    -DFEATURE_freetype=ON
    -DFEATURE_fontconfig=ON
    -DFEATURE_harfbuzz=ON
    -DFEATURE_png=ON
    -DFEATURE_jpeg=ON
    -DFEATURE_gif=ON
    -DFEATURE_ico=ON
    -DFEATURE_imageformatplugin=ON
    -DFEATURE_system_freetype=ON
    -DFREETYPE_INCLUDE_DIR_freetype2="$wl_prefix/include/freetype2"
    -DFREETYPE_INCLUDE_DIR_ft2build="$wl_prefix/include/freetype2"
    -DFREETYPE_LIBRARY_RELEASE="$wl_prefix/lib/libfreetype.a"
    -DFREETYPE_LIBRARY_DEBUG="$wl_prefix/lib/libfreetype.a"
    -DFontconfig_INCLUDE_DIR="$wl_prefix/include"
    -DFontconfig_LIBRARY="$wl_prefix/lib/libfontconfig.a"
    -DQT_WAYLAND_EXTRA_LIBRARIES="$extra_libs"
)
if [ -n "$extra_libs" ]; then
    echo "configure-qt-gui: linking static wayland-client with $extra_libs"
else
    echo "configure-qt-gui: no extra wayland-client libraries needed"
fi
"$cmake" -S "$qt_src" -B "$qt_build" -G Ninja "${args[@]}" "$@"
