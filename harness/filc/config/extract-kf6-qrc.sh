#!/usr/bin/env bash
# Extract KF6 qrc objects from the static archives for force-linking into Kate.
#
# A static archive does not pull in a qrc object unless some other symbol
# references it. These objects are listed by kate-prelude.cmake only if they
# exist here. The script does nothing when the source archives are missing
# (for example in a shared-library build).
#
# Environment overrides:
#   QT_FILC_ROOT       qt-filc work tree (default /home/john/src/qt-filc)
#   KF6_PREFIX         KF6 install prefix (default $QT_FILC_ROOT/kf6-prefix)
#   KATE_HELPER_DIR    output directory (default $QT_FILC_ROOT/build-kate/kf6-qrc)
set -euo pipefail

root=${QT_FILC_ROOT:-/home/john/src/qt-filc}
kf6_prefix=${KF6_PREFIX:-$root/kf6-prefix}
out_dir=${KATE_HELPER_DIR:-$root/build-kate/kf6-qrc}
mkdir -p "$out_dir"

# archive:member pairs
pairs=(
    "libKF6TextEditor.a:qrc_ktexteditor.cpp.o"
    "libKF6TextEditor.a:qrc_script.cpp.o"
    "libKF6XmlGui.a:qrc_kxmlgui.cpp.o"
    "libKF6IconThemes.a:qrc_hicolor.cpp.o"
    "libKF6WidgetsAddons.a:qrc_icons.cpp.o"
    "libKF6CoreAddons.a:qrc_licenses.cpp.o"
    "libKF6SyntaxHighlighting.a:qrc_syntax-data.cpp.o"
    "libKF6SyntaxHighlighting.a:qrc_theme-data.cpp.o"
)

updated=0
for pair in "${pairs[@]}"; do
    lib="$kf6_prefix/lib/${pair%%:*}"
    member="${pair##*:}"
    dest="$out_dir/$member"
    if [ ! -f "$lib" ]; then
        continue
    fi
    ar t "$lib" 2>/dev/null | command grep -qxF "$member" || continue
    if [ -f "$dest" ] && [ "$dest" -nt "$lib" ]; then
        continue
    fi
    tmp="$dest.tmp.$$"
    ar p "$lib" "$member" > "$tmp"
    mv -f "$tmp" "$dest"
    updated=$((updated + 1))
done

if [ "$updated" -eq 0 ]; then
    echo "kf6-qrc: nothing to update in $out_dir"
else
    echo "kf6-qrc: extracted $updated object(s) into $out_dir"
fi
