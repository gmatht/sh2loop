#!/usr/bin/env bash
# Verify the Fil-C Qt patches from a fresh stock Qt 6.10.2 source tree.
#
# The script:
#   1. copies STOCK_QT to a fresh work directory,
#   2. applies patches 0001 through 0008,
#   3. configures a minimal static Qt build with Fil-C,
#   4. builds the libraries and plugins needed by the smokes,
#   5. runs `harness/filc/smoke.sh all`,
#   6. builds the corelib tests and runs them with ctest.
#
# Usage:
#   harness/filc/verify-stock.sh [work-dir]
#
# Environment overrides:
#   STOCK_QT    stock Qt source tree (default /home/john/src/qt32/stock-qt)
#   QT_HOST_PATH host Qt build with moc/rcc/qmake
#   FILC_ROOT   Fil-C installation root
#   CMAKE       CMake executable
#   NINJA       Ninja executable
#   JOBS        parallel build jobs (default 8)
#   KEEP_WORK   set to 1 to keep an automatically created work directory
set -euo pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
patches_dir="$here/patches"

stock_qt=${STOCK_QT:-/home/john/src/qt32/stock-qt}
host_qt=${QT_HOST_PATH:-/home/john/src/qt32/qtbase/build}
host_moc=${QT_HOST_MOC:-$host_qt/libexec/moc}
filc_root=${FILC_ROOT:-/home/john/filc-0.687-linux-x86_64}
filxx="$filc_root/build/bin/fil++"
cmake=${CMAKE:-/home/john/src/v32/.tools/cmake-3.31.6-linux-x86_64/bin/cmake}
ninja=${NINJA:-/home/john/src/v32/.tools/ninja}
ctest=${CTEST:-$(dirname -- "$cmake")/ctest}
jobs=${JOBS:-8}
corelib_test_timeout=${CORELIB_TEST_TIMEOUT:-180}

usage()
{
    echo "usage: $0 [work-dir]" >&2
    exit 2
}

die()
{
    echo "verify-stock: $*" >&2
    exit 1
}

[ $# -le 1 ] || usage

auto_work=0
if [ $# -eq 1 ]; then
    work=$1
    mkdir -p "$work"
    [ -z "$(command ls -A "$work")" ] || die "work directory is not empty: $work"
else
    work=$(mktemp -d "${TMPDIR:-/tmp}/qt-filc-stock.XXXXXX")
    auto_work=1
fi

cleanup()
{
    if [ "$auto_work" -eq 1 ] && [ "${KEEP_WORK:-0}" != 1 ]; then
        rm -rf -- "$work"
    else
        echo "verify-stock: work directory: $work"
    fi
}
trap cleanup EXIT

for tool in "$cmake" "$ninja" "$ctest" "$filxx" "$host_moc"; do
    [ -x "$tool" ] || die "not executable: $tool"
done
[ -d "$stock_qt" ] || die "stock tree not found: $stock_qt"
[ -f "$here/filc-qt.cmake" ] || die "toolchain file not found: $here/filc-qt.cmake"
[ -f "$here/smoke.sh" ] || die "smoke script not found: $here/smoke.sh"

shopt -s nullglob
patches=("$patches_dir"/000[1-8]-*.patch)
[ "${#patches[@]}" -eq 8 ] || die "expected 8 patches 0001-0008, found ${#patches[@]}"

src="$work/qtbase"
build="$work/build"
mkdir -p "$src"
cp -a "$stock_qt"/. "$src"/
chmod -R u+w "$src"

echo "== apply patches 0001-0008"
for patch_file in "${patches[@]}"; do
    echo "-- $(basename "$patch_file")"
    patch -p1 --batch --fuzz=0 -d "$src" -i "$patch_file"
done
if command find "$src" -name '*.rej' -print -quit | command grep -q .; then
    die "patch rejects found"
fi

echo "== configure"
"$cmake" -S "$src" -B "$build" -G Ninja \
    -DCMAKE_MAKE_PROGRAM="$ninja" \
    -DCMAKE_TOOLCHAIN_FILE="$here/filc-qt.cmake" \
    -DFILC_ROOT="$filc_root" \
    -DQT_HOST_PATH="$host_qt" \
    -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_SHARED_LIBS=OFF \
    -DQT_BUILD_TESTS=ON \
    -DQT_NO_FEATURE_AUTO_RESET=OFF \
    -DFEATURE_shared=OFF \
    -DFEATURE_qtwaylandscanner=OFF \
    -DFEATURE_waylandscanner=OFF \
    -DFEATURE_gui=ON \
    -DFEATURE_widgets=ON \
    -DFEATURE_printsupport=OFF \
    -DFEATURE_vnc=OFF \
    -DINPUT_opengl=no \
    -DFEATURE_opengl=OFF \
    -DFEATURE_freetype=OFF \
    -DFEATURE_harfbuzz=OFF \
    -DFEATURE_fontconfig=OFF \
    -DFEATURE_png=OFF \
    -DFEATURE_jpeg=OFF \
    -DFEATURE_gif=OFF \
    -DFEATURE_ico=OFF \
    -DFEATURE_imageformatplugin=OFF \
    -DINPUT_libmd4c=qt \
    -DQT_QPA_PLATFORMS=minimal \
    -DQT_QPA_DEFAULT_PLATFORM=minimal \
    -DFEATURE_dbus=OFF \
    -DFEATURE_xcb=OFF \
    -DFEATURE_xcb_xlib=OFF \
    -DFEATURE_xkbcommon_x11=OFF \
    -DFEATURE_xlib=OFF \
    -DFEATURE_wayland=OFF \
    -DFEATURE_glib=OFF \
    -DFEATURE_gtk3=OFF \
    -DFEATURE_icu=OFF \
    -DFEATURE_openssl=OFF \
    -DFEATURE_ssl=OFF \
    -DFEATURE_dtls=OFF \
    -DFEATURE_ocsp=OFF \
    -DFEATURE_sctp=OFF \
    -DFEATURE_sspi=OFF \
    -DFEATURE_schannel=OFF \
    -DFEATURE_egl=OFF \
    -DFEATURE_eglfs=OFF \
    -DFEATURE_linuxfb=OFF \
    -DFEATURE_directfb=OFF \
    -DFEATURE_vulkan=OFF \
    -DFEATURE_xkbcommon=OFF \
    -DFEATURE_evdev=OFF \
    -DFEATURE_libinput=OFF \
    -DFEATURE_gssapi=OFF \
    -DFEATURE_libproxy=OFF \
    -DFEATURE_zstd=OFF \
    -DFEATURE_brotli=OFF \
    -DFEATURE_system_zlib=OFF \
    -DFEATURE_system_pcre2=OFF \
    -DFEATURE_system_doubleconversion=OFF \
    -DFEATURE_system_libb2=OFF \
    -DFEATURE_system_sqlite=OFF \
    -DFEATURE_system_textmarkdownreader=OFF \
    -DFEATURE_system_freetype=OFF \
    -DFEATURE_system_harfbuzz=OFF \
    -DFEATURE_system_jpeg=OFF \
    -DFEATURE_system_png=OFF \
    -DFEATURE_forkfd_pidfd=OFF \
    -DFEATURE_backtrace=OFF \
    -DFEATURE_libresolv=OFF \
    -DFEATURE_renameat2=OFF \
    -DFEATURE_pthread_clockjoin=OFF \
    -DFEATURE_linux_netlink=OFF \
    -DFEATURE_journald=OFF \
    -DFEATURE_syslog=OFF \
    -DFEATURE_slog2=OFF \
    -DFEATURE_ipc_posix=OFF \
    -DFEATURE_timezone_tzdb=OFF \
    -DFEATURE_cups=OFF \
    -DFEATURE_accessibility_atspi_bridge=OFF

echo "== build targets"
targets=(
    lib/libQt6BundledPcre2.a
    lib/libQt6BundledZLIB.a
    lib/libQt6Core.a
    lib/libQt6Gui.a
    lib/libQt6Widgets.a
    src/gui/CMakeFiles/Gui_resources_1.dir/.qt/rcc/qrc_qpdf_init.cpp.o
    src/gui/CMakeFiles/Gui_resources_2.dir/.qt/rcc/qrc_gui_shaders_init.cpp.o
    plugins/platforms/libqminimal.a
    lib/libQt6Concurrent.a
    lib/libQt6Network.a
    lib/libQt6Sql.a
    plugins/sqldrivers/libqsqlite.a
    lib/libQt6Xml.a
    lib/libQt6Test.a
)
"$ninja" -C "$build" -j "$jobs" "${targets[@]}"

echo "== run smokes"
QT_FILC_BUILD="$build" QT_HOST_MOC="$host_moc" bash "$here/smoke.sh" all

echo "== build corelib tests"
"$ninja" -C "$build" -j "$jobs" tests/auto/corelib/all

echo "== run corelib tests"
rc=0
QT_ENABLE_REGEXP_JIT=0 "$ctest" --test-dir "$build/tests/auto/corelib" \
    -j1 --timeout "$corelib_test_timeout" --output-on-failure || rc=$?
if [ "$rc" -ne 0 ]; then
    echo "verify-stock: corelib tests failed (ctest rc=$rc)" >&2
    exit "$rc"
fi
echo "verify-stock: passed"
