#!/bin/bash
# fb_pixels_parity.sh — make the BASH pixels path the frame reference and
# measure what the device renderer still differs by.
#
# WHY. `MIMECROFT_DRAW=pixels` computes projection, tiling, shading and
# painter order in the program itself; the C binary is just that program
# lowered by --emit-c. `MIMECROFT_DRAW=blocks` appends geometry records and
# lets fbdev.c's draw_cube render them. The long-term contract is that bash
# is the specification, so the pixels path is the oracle and the device is
# the implementation that must match it before it can be deleted. This
# script captures the oracle frames and reports the per-case diff; it does
# NOT decide that the paths are equal, and a non-zero diff is data, not a
# gate failure.
#
# The pixels path cannot be run by the bash interpreter itself: it calls the
# device texture primitives (fb_texture / fb_texture_rgba4, MIMEcroft_fb.sh
# :2375, :2433), which no pure-bash shim provides. The runnable form of
# the oracle is therefore the --emit-c program, which is what this script
# builds and runs for BOTH paths (same binary, MIMECROFT_DRAW selects).
#
# The existing knob matrix is the frame-1 determinism contract documented in
# MIMEcroft (`--first-frame`: same seed, no input, no menu) crossed with
#   * the surface ladder 320x240 / 480 / 600 / 720 / 1080 / 1440, and
#   * the full frame vs `--first-frame-3d` (the 3D layer without the HUD),
# because a renderer can agree on the combined picture and diverge on the
# 3D-only layer it draws first.
# CRT / corruption / minimap / labels are compile-time constants in the game
# (CRT_ON, CORRUPT_ON, MINIMAP_MODE, MIME_LABELS), not environment knobs, so
# they stay at their defaults here; the menu and sound are outside the pixel
# comparison. Do not claim coverage this script does not exercise.
#
# THE FRAME CARRIES A TEXTURE. `--first-frame` never called load_textures,
# so the device's T_tex was empty and draw_cube drew every face flat — the
# perspective uv, the tint chain and the background-plane rules were dead
# code in the captured frame. TEX (default `stone`) makes the program bind
# one block texture into its game slot before the first present
# (MIMECROFT_PARITY_TEX, MIMEcroft_fb.sh parity_bind_tex), on both paths,
# so a textured-frame number measures the renderer and not a flat fill.
# TEX="" reproduces the old flat frames.
#
# Usage:
#   tools/fb_pixels_parity.sh [SRC]        (default MIMEcroft_fb.sh)
#   TEX=grass ...                          which block texture to bind
#   KEEP=1 ...                             keep the PPMs (they are kept anyway)
#   GATE=1 ...                             exit 1 if any case differs
#   SIZES="320x240 720" ...                subset of the surface ladder
#   MODES="frame 3d" ...                   subset of the layer modes
#
# Outputs (under target/fb-pixels-parity/, which is build output):
#   mimecroft.c        the --emit-c text the binary was built from
#   mimecroft          the AOT binary (--emit-c pipeline + device link)
#   goldens/<case>.ppm the pixels-path frame (the reference)
#   blocks/<case>.ppm  the device renderer's frame
#   parity.tsv         one row per case, plus a header
set -u

cd "$(dirname "$0")/.."
ROOT=$PWD
BIN=${BASH_O4_BIN:-$ROOT/target/release/bash-O4}
SRC=${1:-$ROOT/MIMEcroft_fb.sh}
OUT=${OUT:-$ROOT/target/fb-pixels-parity}
DIFF=$ROOT/tools/fb_ppm_diff.py
SIZES=${SIZES:-"320x240 480 600 720 1080 1440"}
MODES=${MODES:-"frame 3d"}
TIMEOUT=${TIMEOUT:-300}

die() { echo "fb_pixels_parity: $*" >&2; exit 1; }

[ -x "$BIN" ] || die "no bash-O4 at $BIN (set BASH_O4_BIN)"
[ -f "$SRC" ] || die "no source at $SRC"
[ -x "$DIFF" ] || die "missing $DIFF"

mkdir -p "$OUT/goldens" "$OUT/blocks" || die "cannot create $OUT"

echo "== build: --emit-c + AOT =="
"$BIN" --emit-c "$SRC" >"$OUT/mimecroft.c" || die "--emit-c failed"
"$BIN" -o "$OUT/mimecroft" "$SRC" || die "AOT build failed"
echo "   $(wc -c <"$OUT/mimecroft.c") bytes of C; binary $OUT/mimecroft"
if [ -z "${TEX-stone}" ]; then
    echo "   first-frame texture: none (flat faces)"
else
    echo "   first-frame texture: ${TEX-stone}"
fi

# run CASE SIZE MODE DEST — --first-frame[ -3d ] on a scripted, silent run.
run_case() {
    local case_name=$1 size=$2 mode=$3 dest=$4 draw=$5 flag
    [ "$mode" = "3d" ] && flag=--first-frame-3d || flag=--first-frame
    rm -f "$dest"
    # env -u DISPLAY: never open the X fallback; the RAM surface + PPM dump
    # is the headless contract. stdin closed so a key read cannot block.
    env -u DISPLAY MIMECROFT_DRAW="$draw" MIMECROFT_PARITY_TEX="${TEX-stone}" \
        MIMECROFT_EXAMPLES="$ROOT/examples" timeout "$TIMEOUT" \
        "$OUT/mimecroft" --view "$size" "$flag" "$dest" </dev/null \
        >"$OUT/$draw-$case_name.log" 2>&1
    local rc=$?
    if [ "$rc" -ne 0 ] || [ ! -s "$dest" ]; then
        echo "FAIL $case_name ($draw): rc=$rc; log follows" >&2
        tail -5 "$OUT/$draw-$case_name.log" >&2
        return 1
    fi
    return 0
}

tsv=$OUT/parity.tsv
printf 'case\tsize\tmode\tdiff_px\ttotal_px\tpct\tmax_abs\tmean_abs\tverdict\n' >"$tsv"
fails=0
diffs=0
cases=0

for size in $SIZES; do
    for mode in $MODES; do
        case_name=$(printf '%s-%s' "$size" "$mode" | tr -c 'A-Za-z0-9._-' '_')
        gold=$OUT/goldens/$case_name.ppm
        dev=$OUT/blocks/$case_name.ppm
        echo "== $case_name =="
        run_case "$case_name" "$size" "$mode" "$gold" pixels || { fails=$((fails + 1)); continue; }
        run_case "$case_name" "$size" "$mode" "$dev" blocks || { fails=$((fails + 1)); continue; }
        # The pixels path caps its row store at 1024 rows (play.sh MAXH), so
        # the tall ladder rungs render at a smaller geometry than the device.
        # That is a coverage limit of the reference, not a pixel result: record
        # it as not-comparable instead of pretending a diff was measured.
        pg=$("$DIFF" --info "$gold")
        dg=$("$DIFF" --info "$dev")
        # --info prints W<TAB>H; keep it inside one TSV field
        pg=${pg//$'\t'/x}
        dg=${dg//$'\t'/x}
        if [ "$pg" != "$dg" ]; then
            printf '%s\t%s/%s\t%s\t-\t-\t-\t-\tnot-comparable: pixels %s vs device %s (pixels row store caps at 1024 rows)\n' \
                "$case_name" "$pg" "$dg" "$mode" "$pg" "$dg" >>"$tsv"
            printf '   not comparable: pixels %s, device %s (1024-row cap)\n' "$pg" "$dg"
            continue
        fi
        row=$("$DIFF" "$gold" "$dev") || { fails=$((fails + 1)); continue; }
        IFS=$'\t' read -r w h diff total pct max_abs mean_abs <<<"$row"
        verdict=identical
        if [ "$diff" -ne 0 ]; then
            verdict=differs
            diffs=$((diffs + 1))
        fi
        cases=$((cases + 1))
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
            "$case_name" "${w}x${h}" "$mode" "$diff" "$total" "$pct" \
            "$max_abs" "$mean_abs" "$verdict" >>"$tsv"
        printf '   %sx%s  %s/%s px (%.2f%%)  max %s  mean %s\n' \
            "$w" "$h" "$diff" "$total" "$pct" "$max_abs" "$mean_abs"
    done
done

echo
echo "== summary =="
if [ "$cases" -eq 0 ]; then
    echo "no comparable cases (fails=$fails)"
    exit 1
fi
awk -F'\t' 'NR>1 {c++; if ($9=="identical") i++; else if ($9=="differs") d++; else n++}
     END {printf "cases=%d identical=%d differs=%d not-comparable=%d\n", c, i+0, d+0, n+0}' "$tsv"
echo "table: $tsv"
echo "goldens (bash pixels path, the reference): $OUT/goldens/"
echo "device frames: $OUT/blocks/"

[ "$fails" -eq 0 ] || { echo "FAIL: $fails case(s) could not be run" >&2; exit 1; }
if [ "${GATE:-0}" = "1" ] && [ "$diffs" -ne 0 ]; then
    echo "GATE: $diffs case(s) differ (Bash-vs-device parity not reached)" >&2
    exit 1
fi
exit 0
