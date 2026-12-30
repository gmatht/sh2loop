#!/usr/bin/env bash
# Build the static Fil-C font stack (expat, FreeType, Fontconfig) into wl-prefix.
#
# The libraries are needed by Qt when FreeType/Fontconfig support is enabled.
# An existing library is not rebuilt unless --force is given.
#
# Environment overrides:
#   QT_FILC_ROOT  qt-filc work tree (default /home/john/src/qt-filc)
#   WL_PREFIX     install prefix (default $QT_FILC_ROOT/wl-prefix)
#   FILC_ROOT     Fil-C installation root
#   CMAKE, NINJA  CMake and Ninja executables
set -euo pipefail

root=${QT_FILC_ROOT:-/home/john/src/qt-filc}
wl_prefix=${WL_PREFIX:-$root/wl-prefix}
filc_root=${FILC_ROOT:-/home/john/filc-0.687-linux-x86_64}
filcc="$filc_root/build/bin/filcc"
cmake=${CMAKE:-/home/john/src/v32/.tools/cmake-3.31.6-linux-x86_64/bin/cmake}
ninja=${NINJA:-/home/john/src/v32/.tools/ninja}
force=0
[ "${1:-}" = "--force" ] && force=1

py_meson() { PYTHONPATH="$root/.tools-meson${PYTHONPATH:+:$PYTHONPATH}" python3 -m mesonbuild.mesonmain "$@"; }
need_build() {
    local lib=$1
    if [ "$force" -eq 1 ] || [ ! -f "$wl_prefix/lib/$lib" ]; then
        return 0
    fi
    echo "font-deps: skip $lib (already present)"
    return 1
}

mkdir -p "$wl_prefix"

if need_build libexpat.a; then
    echo "font-deps: building expat"
    src="$root/3rdparty-src/expat-2.6.4"
    bdir="$root/build-expat"
    [ -d "$src" ] || { echo "font-deps: missing $src" >&2; exit 1; }
    [ "$force" -eq 1 ] && rm -rf "$bdir"
    "$cmake" -S "$src" -B "$bdir" -G Ninja \
        -DCMAKE_MAKE_PROGRAM="$ninja" \
        -DCMAKE_C_COMPILER="$filcc" \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$wl_prefix" \
        -DEXPAT_SHARED_LIBS=OFF \
        -DEXPAT_BUILD_DOCS=OFF \
        -DEXPAT_BUILD_EXAMPLES=OFF \
        -DEXPAT_BUILD_TESTS=OFF \
        -DEXPAT_BUILD_TOOLS=OFF \
        -DEXPAT_BUILD_PKGCONFIG=ON
    "$ninja" -C "$bdir"
    "$cmake" --install "$bdir"
fi

if need_build libfreetype.a; then
    echo "font-deps: building freetype"
    src="$root/3rdparty-src/freetype-VER-2-13-3"
    bdir="$root/build-freetype"
    [ -d "$src" ] || { echo "font-deps: missing $src" >&2; exit 1; }
    [ "$force" -eq 1 ] && rm -rf "$bdir"
    args=(setup)
    [ -f "$bdir/build.ninja" ] && args+=(--reconfigure)
    CC="$filcc" py_meson "${args[@]}" "$bdir" "$src" \
        --prefix="$wl_prefix" \
        --libdir=lib \
        --default-library=static \
        --buildtype=release \
        -Dbrotli=disabled -Dbzip2=disabled -Dharfbuzz=disabled \
        -Dpng=disabled -Dzlib=disabled -Dtests=disabled
    "$ninja" -C "$bdir" install
fi

if need_build libfontconfig.a; then
    echo "font-deps: building fontconfig"
    src="$root/3rdparty-src/fontconfig-2.16.0"
    bdir="$root/build-fontconfig"
    [ -d "$src" ] || { echo "font-deps: missing $src" >&2; exit 1; }
    [ "$force" -eq 1 ] && rm -rf "$bdir"
    args=(setup)
    [ -f "$bdir/build.ninja" ] && args+=(--reconfigure)
    PATH="$root/.tools-gperf/bin:$PATH" \
    PKG_CONFIG_PATH="$wl_prefix/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}" \
    CC="$filcc" py_meson "${args[@]}" "$bdir" "$src" \
        --prefix="$wl_prefix" \
        --libdir=lib \
        --default-library=static \
        --buildtype=release \
        -Ddoc=disabled -Dtests=disabled -Dtools=disabled -Dnls=disabled \
        -Dxml-backend=expat -Dcache-build=disabled
    "$ninja" -C "$bdir" install
fi
