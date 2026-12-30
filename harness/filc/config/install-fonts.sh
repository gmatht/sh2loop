#!/usr/bin/env bash
# Populate the flat font directory scanned by QFreeTypeFontDatabase.
#
# Qt's FreeType database scans one directory: $QT_QPA_FONTDIR, or
# <Qt prefix>/lib/fonts. This script links the system font files there without
# copying them. Links that already point at the right file are left unchanged.
#
# Environment overrides:
#   QT_PREFIX  Qt install prefix (default /home/john/src/qt-filc/install)
#   FONT_DIRS  space-separated source directories
set -euo pipefail

qt_prefix=${QT_PREFIX:-/home/john/src/qt-filc/install}
read -r -a font_dirs <<< "${FONT_DIRS:-/usr/share/fonts /usr/local/share/fonts}"
target="$qt_prefix/lib/fonts"

sources=()
for dir in "${font_dirs[@]}"; do
    [ -d "$dir" ] || continue
    while IFS= read -r -d '' f; do
        sources+=("$f")
    done < <(find "$dir" -type f \( -iname '*.ttf' -o -iname '*.otf' -o -iname '*.pfa' -o -iname '*.pfb' \) -print0)
done

mkdir -p "$target"
changed=0
for src in "${sources[@]}"; do
    link="$target/$(basename "$src")"
    if [ "$(readlink "$link" 2>/dev/null || true)" = "$src" ]; then
        continue
    fi
    ln -sfn "$src" "$link"
    changed=$((changed + 1))
done

if [ "$changed" -eq 0 ]; then
    echo "fonts: $target already has ${#sources[@]} links"
else
    echo "fonts: updated $changed link(s) in $target (${#sources[@]} fonts)"
fi
