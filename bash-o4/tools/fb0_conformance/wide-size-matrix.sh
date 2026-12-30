#!/bin/sh
# wide-size-matrix.sh — the world-xz tiling rule over a size matrix.
#
# The rule has ONE definition: sh2perl/runtime/fbdev.h, `#define FB_WIDE_X`
# (milli world units; a box is WIDE iff its x extent is STRICTLY greater, so
# the threshold itself is NARROW). Three consumers must agree with it at
# every size:
#
#   * the device   — fbdev.c `fb_wide_box`, compiled and CALLED here;
#   * the vertex   — the emitted `blocks` GLSL (`const float WIDE_X` +
#                    `abs(sc.x) > WIDE_X`), read out of `--emit-shader fb_blocks`;
#   * the painter  — the generated `rbc_is_wide()` in src/sh/cube_tables.sh,
#                    sourced and CALLED here.
#
# tools/fb_wide_pin.sh owns that evaluation (and also refuses a reintroduced
# copy of the number). This fixture is the corpus entry: it gives the pin the
# binary under test and passes its verbose per-size lines through, so run.sh
# can count every boundary size as a check. Exit 0 only when every size
# agrees and the definition is still the only copy.
#
# usage: wide-size-matrix.sh [BASH_O4_BIN]
#   BASH_O4_BIN (env) is honoured; cargo test passes its debug binary here.
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
BIN=${1:-${BASH_O4_BIN:-$ROOT/target/release/bash-O4}}
case $BIN in
    /*) ;;
    *) BIN=$(cd "$(dirname "$BIN")" && pwd)/$(basename "$BIN") ;;
esac
[ -x "$BIN" ] || {
    echo "wide-size-matrix: no bash-O4 at $BIN (build it: cargo build --release)" >&2
    exit 2
}

BASH_O4_BIN=$BIN exec sh "$ROOT/tools/fb_wide_pin.sh" -v
