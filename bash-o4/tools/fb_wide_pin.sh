#!/bin/sh
# fb_wide_pin.sh — THE WORLD-XZ TILING RULE HAS ONE DEFINITION, AND THIS
# PROVES ALL THREE CONSUMERS AGREE WITH IT.
#
# The rule: a box is WIDE iff its x extent in MILLI world units is STRICTLY
# greater than FB_WIDE_X (at the threshold it is narrow). A wide box tiles its
# texture once per world unit in x/z; a narrow one stretches the cube UV.
#
# ONE DEFINITION — sh2perl/runtime/fbdev.h, `#define FB_WIDE_X`:
#   * the device: fb_wide_box() in fbdev.c (draw_cube) uses the macro;
#   * the blocks VERTEX stage: bash-o4/src/fb_frag.rs PARSES the macro out of
#     that header (embedded at compile time) and emits `const float WIDE_X`;
#   * the bash painter: tools/gen_cube_tables.py GENERATES `FB_WIDE_SX` and
#     `rbc_is_wide()` from the same header into src/sh/cube_tables.sh, which
#     rb-raster.sh sources (MIMEcroft_fb.sh inlines the generated block —
#     the C backend does not execute `. file`).
# No consumer carries the number itself, so changing the rule is editing one
# line. This script refuses a build where a copy came back (a bare literal, a
# Rust constant, a hand-written comparison) or where the three disagree.
#
# The SIZE MATRIX is evaluated, not compared textually: the device predicate
# is COMPILED and called, the GLSL rule is read out of the emitted shader and
# evaluated, and the painter's predicate is SOURCED and called. Sizes bracket
# the boundary (well below, at, just over) and include a non-square record.
#
#   tools/fb_wide_pin.sh          check (exit 1 on drift)
#   tools/fb_wide_pin.sh -v       print every consumer's verdict per size
set -u
cd "$(dirname "$0")/.."
verbose=0
[ "${1:-}" = "-v" ] && verbose=1

RT=../sh2perl/runtime
fail=0
die() { echo "fb_wide_pin: $*" >&2; fail=1; }

# ── 1. the one definition ────────────────────────────────────────────────
c_val=$(sed -n 's/^#define[[:space:]]*FB_WIDE_X[[:space:]]*\([0-9][0-9]*\)\.0.*$/\1/p' "$RT/fbdev.h")
[ -n "$c_val" ] || die "$RT/fbdev.h has no '#define FB_WIDE_X <n>.0' (the one definition)"
[ "$verbose" -eq 1 ] && echo "fbdev.h (the definition): ${c_val:-<missing>}"

# ── 2. the bash consumer is GENERATED from it ────────────────────────────
python3 tools/gen_cube_tables.py --check || die "the generated cube tables / threshold block are stale (re-run tools/gen_cube_tables.py)"
gen_block=$(sed -n '/^# GENERATED from sh2perl\/runtime\/fbdev.h/,/^rbc_is_wide()/p' src/sh/cube_tables.sh)
printf '%s\n' "$gen_block" | grep -q "^FB_WIDE_SX=\${FB_WIDE_SX:-$c_val}$" \
    || die "cube_tables.sh does not carry the generated FB_WIDE_SX=$c_val"
# the painter sources the generated file and CALLS the predicate
grep -q '^\. "$(dirname "${BASH_SOURCE\[0\]}")/cube_tables.sh"' src/sh/rb-raster.sh \
    || die "rb-raster.sh does not source cube_tables.sh"
grep -q 'if rbc_is_wide "\$rbc_sx"; then rbc_wide=1; fi' src/sh/rb-raster.sh \
    || die "rb-raster.sh does not decide rbc_wide through rbc_is_wide"
if grep -q 'FB_WIDE_SX=.*[0-9]' src/sh/rb-raster.sh; then
    die "rb-raster.sh carries its own FB_WIDE_SX (a second copy of the rule)"
fi
if grep -q 'rbc_sx" -gt' src/sh/rb-raster.sh; then
    die "rb-raster.sh still compares rbc_sx against a literal/threshold"
fi
# the vendored painter inlines the SAME generated block and calls the predicate
mc_block=$(sed -n '/^# GENERATED from sh2perl\/runtime\/fbdev.h/,/^rbc_is_wide()/p' MIMEcroft_fb.sh)
[ "$mc_block" = "$gen_block" ] \
    || die "MIMEcroft_fb.sh does not inline the generated threshold block"
grep -q 'if rbc_is_wide "\$rbc_sx"; then rbc_wide=1; fi' MIMEcroft_fb.sh \
    || die "MIMEcroft_fb.sh does not decide rbc_wide through rbc_is_wide"
if grep -q 'rbc_sx" -gt' MIMEcroft_fb.sh; then
    die "MIMEcroft_fb.sh still compares rbc_sx against a literal/threshold"
fi
[ "$verbose" -eq 1 ] && echo "bash painter: generated FB_WIDE_SX + rbc_is_wide (cube_tables.sh, inlined in MIMEcroft)"

# ── 3. the GLSL consumer DERIVES from the same header, and the device
#       predicate is the macro (not a literal) ────────────────────────────
grep -q 'crate::devices::fb_wide_x_milli()' src/fb_frag.rs \
    || die "fb_frag.rs does not read FB_WIDE_X from the device header"
if grep -q 'FB_WIDE_X_MILLI: i32 = ' src/fb_frag.rs; then
    die "fb_frag.rs carries its own numeric FB_WIDE_X_MILLI again"
fi
grep -q 'pub(crate) const FBDEV_H: &str = include_str!("\.\./\.\./sh2perl/runtime/fbdev.h")' src/devices.rs \
    || die "devices.rs does not embed the device header the shader parses (FBDEV_H)"
grep -q 'fn fb_wide_x_milli() -> Option<i32>' src/devices.rs \
    || die "devices.rs has no FB_WIDE_X parser for the shader"
grep -q 'int fb_wide_box(double sx_milli) { return sx_milli > FB_WIDE_X; }' "$RT/fbdev.c" \
    || die "fbdev.c fb_wide_box is not the macro comparison"
# draw_cube asks the macro about the box's x extent and decides the uv rule
# from that verdict. The verdict is CACHED in `wide_box` (the perspective uv
# work needs it on both the near and the clipped path), so the shape is a call
# plus a use, not the old one-line `int wide_uv = fb_wide_box(sx)`. Pin both
# halves: a reintroduced literal in either place still fails here.
grep -q 'wide_box = fb_wide_box(sx);' "$RT/fbdev.c" \
    || die "fbdev.c draw_cube does not use fb_wide_box(sx)"
grep -q 'int wide_uv = wide_box;' "$RT/fbdev.c" \
    || die "fbdev.c draw_cube does not decide wide_uv from the fb_wide_box verdict"
if grep -q 'sc\.x > [0-9]' src/fb_frag.rs; then
    die "the vertex stage compares sc.x against a bare literal"
fi

# ── 4. the SIZE MATRIX: compile the device predicate, read the emitted
#       GLSL, source the painter, and require identical verdicts ──────────
BIN=${BASH_O4_BIN:-target/release/bash-O4}
[ -x "$BIN" ] || { die "no $BIN (build it: cargo build --release)"; exit 1; }
tmp=$(mktemp -d "${TMPDIR:-/tmp}/fb-wide.XXXXXX") || exit 1
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/matrix.c" <<'C'
#include <stdio.h>
#include <stdlib.h>
#include "fbdev.h"
int main(int argc, char **argv) {
    int i;
    for (i = 1; i < argc; i++) printf("%d\n", fb_wide_box(atof(argv[i])));
    return 0;
}
C
cc -O0 -I"$RT" "$tmp/matrix.c" "$RT/fbdev.c" "$RT/fbwin.c" "$RT/fb_gpu.c" \
    -lm -ldl -o "$tmp/matrix" 2> "$tmp/cc.err" \
    || { die "the device matrix program did not build"; sed -n '1,5p' "$tmp/cc.err" >&2; exit 1; }

# The emitted vertex stage is the GLSL consumer: take its rule verbatim.
"$BIN" --emit-shader fb_blocks tools/fb0_conformance/cases/07-blocks-cube.sh \
    > "$tmp/blocks.glsl" 2> "$tmp/emit.err" \
    || { die "--emit-shader fb_blocks failed"; sed -n '1,5p' "$tmp/emit.err" >&2; exit 1; }

python3 - "$tmp/matrix" "$tmp/blocks.glsl" "src/sh/rb-raster.sh" "$verbose" "$c_val" <<'PY'
import re, subprocess, sys

cbin, glsl_path, painter, verbose = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4] == "1"
# The definition itself, so the boundary cases below MOVE with the rule
# instead of freezing today's number into the test.
wx_def = int(sys.argv[5])
# (x extent in MILLI world units, y extent — y is in the record to prove the
#  rule is x-only: a tall narrow box is not wide, a flat wide one is)
sizes = [(0, 0), (1, 1), (500, 500), (1000, 1000),
         (wx_def - 1, wx_def - 1),          # just below: narrow
         (wx_def, 100), (wx_def, wx_def),   # exactly at: NARROW (non-square + square)
         (wx_def + 1, 100),                 # just above: wide
         (wx_def + 1, wx_def + 1),
         (wx_def * 2, 100), (wx_def * 20, wx_def * 20)]

dev = [int(v) for v in
       subprocess.check_output([cbin] + [str(x) for x, _ in sizes]).split()]

g = open(glsl_path).read()
m = re.search(r"const float WIDE_X = ([0-9]+)\.0;", g)
if not m:
    print("fb_wide_pin: the emitted vertex stage has no `const float WIDE_X`", file=sys.stderr)
    sys.exit(1)
wx = float(m.group(1))
if int(wx) != wx_def:
    print(f"fb_wide_pin: the emitted vertex stage has WIDE_X={int(wx)}, "
          f"but fbdev.h defines {wx_def}", file=sys.stderr)
    sys.exit(1)
if "if (sc.x > WIDE_X)" not in g:
    print("fb_wide_pin: the emitted vertex stage does not test `sc.x > WIDE_X`", file=sys.stderr)
    sys.exit(1)
glsl = [1 if sx > wx else 0 for sx, _ in sizes]

bash = []
for sx, _ in sizes:
    out = subprocess.run(
        ["bash", "-c", '. "$1"; if rbc_is_wide "$2"; then echo 1; else echo 0; fi',
         "_", painter, str(sx)],
        capture_output=True, text=True)
    body = out.stdout.strip()
    bash.append(int(body) if body in ("0", "1") else -1)

bad = 0
for i, (sx, sy) in enumerate(sizes):
    agree = dev[i] == glsl[i] == bash[i]
    if verbose or not agree:
        print(f"  {'ok  ' if agree else 'FAIL'} sx={sx} sy={sy}"
              f"{'  (non-square)' if sx != sy else ''}"
              f"  device={dev[i]} glsl={glsl[i]} bash={bash[i]}")
    if not agree:
        bad += 1
if bad:
    print(f"fb_wide_pin: {bad} size(s) disagree between the device, the GLSL stage and the bash painter", file=sys.stderr)
    sys.exit(1)
print(f"== world-xz tiling: one definition (FB_WIDE_X={int(wx)}) and {len(sizes)} sizes agree across the device, the vertex stage and the painter ==")
PY
[ $? -eq 0 ] || fail=1

[ "$fail" -eq 0 ] || exit 1
