#!/usr/bin/env bash
# Build a static KIconEnginePlugin for a static Qt/KF6 build.
#
# KIconThemes sets the Qt icon theme name to "KIconEngine". Qt's icon loader
# asks the plugin system for that icon engine. A shared build loads
# KIconEnginePlugin.so; a static build must register the plugin with
# Q_IMPORT_PLUGIN(KIconEnginePlugin) instead. This script prepares the two
# objects used by kate-prelude.cmake, and does nothing when Qt is shared.
#
# Environment overrides:
#   QT_FILC_ROOT       qt-filc work tree (default /home/john/src/qt-filc)
#   QT_FILC_BUILD      static Qt build tree (default $QT_FILC_ROOT/build)
#   KF6_ICONTHEMES_BUILD  KIconThemes build tree (default $QT_FILC_ROOT/build-kf6/kiconthemes)
#   KATE_HELPER_DIR    output directory (default $QT_FILC_ROOT/build-kate/kf6-qrc)
#   FORCE=1            rebuild even when the objects are up to date
set -euo pipefail

root=${QT_FILC_ROOT:-/home/john/src/qt-filc}
qt_build=${QT_FILC_BUILD:-$root/build}
kf6_prefix=${KF6_PREFIX:-$root/kf6-prefix}
kt_build=${KF6_ICONTHEMES_BUILD:-$root/build-kf6/kiconthemes}
out_dir=${KATE_HELPER_DIR:-$root/build-kate/kf6-qrc}
src="$root/kf6-src/kiconthemes/src/kiconengineplugin.cpp"
out="$out_dir/kiconengineplugin_static.o"
init_src="$out_dir/KIconEnginePlugin_init.cpp"
init_obj="$out_dir/KIconEnginePlugin_init.o"
ninja=${NINJA:-/home/john/src/v32/.tools/ninja}
filxx=${FILXX:-/home/john/filc-0.687-linux-x86_64/build/bin/fil++}

if [ ! -f "$qt_build/lib/libQt6Core.a" ]; then
    echo "kiconengine-plugin: Qt is not static, using the shared plugin"
    exit 0
fi
if [ ! -f "$kf6_prefix/lib/libKF6IconThemes.a" ]; then
    echo "kiconengine-plugin: no static KF6IconThemes archive"
    exit 0
fi
if [ ! -f "$src" ]; then
    echo "kiconengine-plugin: missing $src" >&2
    exit 1
fi

if [ "${FORCE:-0}" != 1 ] && [ -f "$out" ] && [ -f "$init_obj" ] && \
   [ "$out" -nt "$src" ] && [ "$init_obj" -nt "$src" ]; then
    echo "kiconengine-plugin: objects already present in $out_dir"
    exit 0
fi

mkdir -p "$out_dir"
if [ ! -f "$kt_build/src/KIconEnginePlugin_autogen/include/kiconengineplugin.moc" ]; then
    echo "kiconengine-plugin: missing generated moc in $kt_build; build KIconEnginePlugin first" >&2
    exit 1
fi

# Reuse KIconThemes' compile flags and include paths, then add QT_STATICPLUGIN.
cmd=$("$ninja" -C "$kt_build" -t commands src/CMakeFiles/KIconEnginePlugin.dir/kiconengineplugin.cpp.o \
    | command grep -F ' -c ' | command grep -F 'kiconengineplugin.cpp' | tail -n 1)
[ -n "$cmd" ] || { echo "kiconengine-plugin: cannot find compile command" >&2; exit 1; }

python3 - "$cmd" "$kt_build" "$src" "$out" "$init_src" "$init_obj" <<'PY'
import os, shlex, subprocess, sys
cmd, cwd, src, out, init_src, init_obj = sys.argv[1:7]
args = shlex.split(cmd)

def compile_one(target_out, target_src=None):
    res = []
    i = 0
    while i < len(args):
        a = args[i]
        if a in ('-MD', '-MT', '-MF'):
            i += 1 if a == '-MD' else 2
            continue
        if a == '-o':
            res.extend(['-o', target_out])
            i += 2
            continue
        if target_src is not None and a.endswith('kiconengineplugin.cpp') and os.path.sep in a:
            res.append(target_src)
            i += 1
            continue
        res.append(a)
        i += 1
    res.insert(1, '-DQT_STATICPLUGIN')
    subprocess.run(res, cwd=cwd, check=True)

compile_one(out)
with open(init_src, 'w') as f:
    f.write('#include <QtPlugin>\nQ_IMPORT_PLUGIN(KIconEnginePlugin)\n')
compile_one(init_obj, init_src)
PY
echo "kiconengine-plugin: built $out and $init_obj"
