#!/usr/bin/env bash
# Build and run Fil-C Qt smoke tests.
#
# Usage:
#   harness/filc/smoke.sh core
#   harness/filc/smoke.sh gui
#   harness/filc/smoke.sh widgets
#   harness/filc/smoke.sh kate
#   harness/filc/smoke.sh qprocess
#   harness/filc/smoke.sh signals
#   harness/filc/smoke.sh qreadwritelock
#   harness/filc/smoke.sh qsavefile
#   harness/filc/smoke.sh regex
#   harness/filc/smoke.sh concurrent
#   harness/filc/smoke.sh network
#   harness/filc/smoke.sh sql
#   harness/filc/smoke.sh xml
#   harness/filc/smoke.sh test
#   harness/filc/smoke.sh all
set -euo pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
qt_build=${QT_FILC_BUILD:-/home/john/src/qt-filc/build}
filc_root=${FILC_ROOT:-/home/john/filc-0.687-linux-x86_64}
filxx="$filc_root/build/bin/fil++"
host_moc=${QT_HOST_MOC:-/home/john/src/qt32/qtbase/build/libexec/moc}

usage()
{
    echo "usage: $0 <core|gui|widgets|kate|qprocess|signals|qreadwritelock|qsavefile|regex|concurrent|network|sql|xml|test|all>" >&2
    exit 2
}

run_one()
{
    local test=$1
    local source
    local -a includes=("-I$qt_build/include")
    local -a libs=()
    local -a exe_args=()

    case "$test" in
        core)
            source="$here/qtcore-smoke.cpp"
            includes+=("-I$qt_build/include/QtCore")
            libs=("$qt_build/lib/libQt6Core.a")
            ;;
        gui)
            source="$here/qtgui-smoke.cpp"
            includes+=("-I$qt_build/include/QtGui" "-I$qt_build/include/QtCore")
            libs=("$qt_build/plugins/platforms/libqminimal.a"
                  "$qt_build/src/gui/CMakeFiles/Gui_resources_1.dir/.qt/rcc/qrc_qpdf_init.cpp.o"
                  "$qt_build/src/gui/CMakeFiles/Gui_resources_2.dir/.qt/rcc/qrc_gui_shaders_init.cpp.o"
                  "$qt_build/lib/libQt6Gui.a" "$qt_build/lib/libQt6Core.a")
            ;;
        widgets)
            source="$here/qtwidgets-smoke.cpp"
            includes+=("-I$qt_build/include/QtWidgets" "-I$qt_build/include/QtGui" "-I$qt_build/include/QtCore")
            libs=("$qt_build/lib/libQt6Widgets.a"
                  "$qt_build/plugins/platforms/libqminimal.a"
                  "$qt_build/src/gui/CMakeFiles/Gui_resources_1.dir/.qt/rcc/qrc_qpdf_init.cpp.o"
                  "$qt_build/src/gui/CMakeFiles/Gui_resources_2.dir/.qt/rcc/qrc_gui_shaders_init.cpp.o"
                  "$qt_build/lib/libQt6Gui.a" "$qt_build/lib/libQt6Core.a")
            ;;
        qprocess)
            source="$here/qprocess-smoke.cpp"
            includes+=("-I$qt_build/include/QtCore")
            libs=("$qt_build/lib/libQt6Core.a")
            ;;
        signals)
            source="$here/qobject-signals-smoke.cpp"
            [ -x "$host_moc" ] || { echo "moc not found: $host_moc" >&2; exit 1; }
            "$host_moc" -I "$qt_build/include" "$source" -o "$tmp/qobject-signals-smoke.moc"
            includes+=("-I$tmp" "-I$qt_build/include/QtCore")
            libs=("$qt_build/lib/libQt6Core.a")
            ;;
        qreadwritelock)
            source="$here/qreadwritelock-smoke.cpp"
            includes+=("-I$qt_build/include/QtCore")
            libs=("$qt_build/lib/libQt6Core.a")
            ;;
        qsavefile)
            source="$here/qsavefile-smoke.cpp"
            includes+=("-I$qt_build/include/QtCore")
            libs=("$qt_build/lib/libQt6Core.a")
            ;;
        regex)
            source="$here/qregex-nojit-smoke.cpp"
            includes+=("-I$qt_build/include/QtCore")
            libs=("$qt_build/lib/libQt6Core.a")
            ;;
        concurrent)
            source="$here/qtconcurrent-smoke.cpp"
            includes+=("-I$qt_build/include/QtConcurrent" "-I$qt_build/include/QtCore")
            libs=("$qt_build/lib/libQt6Concurrent.a" "$qt_build/lib/libQt6Core.a")
            ;;
        network)
            source="$here/qtnetwork-smoke.cpp"
            includes+=("-I$qt_build/include/QtNetwork" "-I$qt_build/include/QtCore")
            libs=("$qt_build/lib/libQt6Network.a" "$qt_build/lib/libQt6Core.a")
            ;;
        sql)
            source="$here/qtsql-smoke.cpp"
            includes+=("-I$qt_build/include/QtSql" "-I$qt_build/include/QtCore")
            libs=("$qt_build/plugins/sqldrivers/libqsqlite.a"
                  "$qt_build/lib/libQt6Sql.a" "$qt_build/lib/libQt6Core.a")
            ;;
        xml)
            source="$here/qtxml-smoke.cpp"
            includes+=("-I$qt_build/include/QtXml" "-I$qt_build/include/QtCore")
            libs=("$qt_build/lib/libQt6Xml.a" "$qt_build/lib/libQt6Core.a")
            ;;
        kate)
            source="$here/kate-smoke.cpp"
            includes+=("-I$qt_build/include/QtWidgets" "-I$qt_build/include/QtGui" "-I$qt_build/include/QtCore")
            libs=("$qt_build/lib/libQt6Widgets.a"
                  "$qt_build/plugins/platforms/libqminimal.a"
                  "$qt_build/src/gui/CMakeFiles/Gui_resources_1.dir/.qt/rcc/qrc_qpdf_init.cpp.o"
                  "$qt_build/src/gui/CMakeFiles/Gui_resources_2.dir/.qt/rcc/qrc_gui_shaders_init.cpp.o"
                  "$qt_build/lib/libQt6Gui.a" "$qt_build/lib/libQt6Core.a")
            exe_args=("--smoke")
            ;;
        test)
            source="$here/qttest-smoke.cpp"
            [ -x "$host_moc" ] || { echo "moc not found: $host_moc" >&2; exit 1; }
            "$host_moc" -I "$qt_build/include" "$source" -o "$tmp/qttest-smoke.moc"
            includes+=("-I$tmp" "-I$qt_build/include/QtTest" "-I$qt_build/include/QtCore")
            libs=("$qt_build/lib/libQt6Test.a" "$qt_build/lib/libQt6Core.a")
            ;;
        *)
            usage
            ;;
    esac

    libs+=("$qt_build/lib/libQt6BundledPcre2.a" "$qt_build/lib/libQt6BundledZLIB.a" -ldl -lm)

    local exe="$tmp/${test}-smoke"
    "$filxx" -std=c++20 -O1 "${includes[@]}" "$source" "${libs[@]}" -o "$exe"
    "$exe" "${exe_args[@]}"
}

[ $# -eq 1 ] || usage

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export TMPDIR="$tmp"
export QT_ENABLE_REGEXP_JIT=0
export QT_QPA_PLATFORM=minimal

case "$1" in
    all)
        for test in core gui widgets kate qprocess signals qreadwritelock qsavefile regex concurrent network sql xml test; do
            echo "== $test"
            run_one "$test"
        done
        ;;
    core|gui|widgets|kate|qprocess|signals|qreadwritelock|qsavefile|regex|concurrent|network|sql|xml|test)
        run_one "$1"
        ;;
    *)
        usage
        ;;
esac
