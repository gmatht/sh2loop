#!/usr/bin/env bash
# Configure static Fil-C Kate with the conditional static-plugin prelude.
#
# Usage:
#   harness/filc/config/configure-kate.sh [-- extra cmake args]
#
# The script runs only for a static Qt build. It prepares the helper objects
# that exist for this configuration and passes kate-prelude.cmake as
# CMAKE_PROJECT_INCLUDE. Build afterwards with:
#   ninja -C /home/john/src/qt-filc/build-kate/build
set -euo pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
root=${QT_FILC_ROOT:-/home/john/src/qt-filc}
qt_build=${QT_FILC_BUILD:-$root/build}
qtsvg_build=${QTSVG_BUILD:-$root/build-qtsvg}
kf6_prefix=${KF6_PREFIX:-$root/kf6-prefix}
kate_src=${KATE_SRC:-$root/kate-src}
kate_build=${KATE_BUILD_DIR:-$root/build-kate/build}
cmake=${CMAKE:-/home/john/src/v32/.tools/cmake-3.31.6-linux-x86_64/bin/cmake}
ninja=${NINJA:-/home/john/src/v32/.tools/ninja}
toolchain=${FILC_TOOLCHAIN:-$here/../filc-qt.cmake}
kde_build=${KDE_BUILD_PREFIX:-/home/john/src/kde-build/inst}
host_qt=${QT_HOST_PATH_OVERRIDE:-/home/john/src/kde-build/qt}
kate_helper_dir=${KATE_HELPER_DIR:-$root/build-kate/kf6-qrc}

if [ ! -f "$qt_build/lib/libQt6Core.a" ]; then
    echo "configure-kate: $qt_build is missing the static Qt archive" >&2
    exit 1
fi
extra=()
if [ "${1:-}" = "--" ]; then shift; fi

KATE_HELPER_DIR="$kate_helper_dir" KF6_PREFIX="$kf6_prefix" "$here/extract-kf6-qrc.sh"
KATE_HELPER_DIR="$kate_helper_dir" KF6_PREFIX="$kf6_prefix" QT_FILC_BUILD="$qt_build" "$here/build-kiconengine-plugin.sh"

"$cmake" -S "$kate_src" -B "$kate_build" -G Ninja \
    -DCMAKE_MAKE_PROGRAM="$ninja" \
    -DCMAKE_TOOLCHAIN_FILE="$toolchain" \
    -DCMAKE_PROJECT_INCLUDE="$here/kate-prelude.cmake" \
    -DFILC_QT_FILC_ROOT="$root" \
    -DFILC_QT_BUILD="$qt_build" \
    -DFILC_QTSVG_BUILD="$qtsvg_build" \
    -DFILC_KATE_HELPER_DIR="$kate_helper_dir" \
    -DECM_DIR="$kde_build/share/ECM/cmake" \
    -DQT_HOST_PATH="$host_qt" \
    -DQT_HOST_PATH_CMAKE_DIR="$host_qt/lib/cmake" \
    -DQt6CoreTools_DIR="$host_qt/lib/cmake/Qt6CoreTools" \
    -DQt6GuiTools_DIR="$host_qt/lib/cmake/Qt6GuiTools" \
    -DQt6WidgetsTools_DIR="$host_qt/lib/cmake/Qt6WidgetsTools" \
    -DCMAKE_PREFIX_PATH="$kf6_prefix;$qt_build;$root/build-qtdeclarative;$qtsvg_build;$kde_build" \
    -DCMAKE_INSTALL_PREFIX="${KATE_INSTALL_PREFIX:-$root/build-kate/prefix}" \
    -DBUILD_TESTING=OFF -DBUILD_SHARED_LIBS=OFF -DKF_SKIP_PO_PROCESSING=ON \
    -DGETTEXT_MSGFMT_EXECUTABLE=/bin/true -DGETTEXT_MSGMERGE_EXECUTABLE=/bin/true \
    -DCMAKE_DISABLE_FIND_PACKAGE_KF6DocTools=ON \
    -DINSTALL_ICONS=OFF -DQT_SKIP_AUTO_PLUGIN_INCLUSION=ON \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_FLAGS_RELEASE="-O0 -DNDEBUG" \
    -DCMAKE_CXX_FLAGS_RELEASE="-O0 -DNDEBUG" \
    "$@" 
