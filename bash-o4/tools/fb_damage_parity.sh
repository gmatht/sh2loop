#!/bin/bash
# fb_damage_parity.sh — GPU frames at a KNOWN damage state, and who owns the
# surface when a written frame meets a pending world frame.
#
# WHY. Two claims were unearned in the same place:
#
#  1. The parity gate only ever compared the BASE scene, because the visible
#     damage (CRT, corruption, the flash layer, a block's crack level) comes
#     from the program's own state. `SH2_FB_DAMAGE` pins those inputs, so
#     this script can compare a CPU frame and a GPU frame at the same damage
#     state — and it compares frames 1, 2 and 4 in every state, because a
#     pipeline that loses a damage input after the first present agrees with
#     the painter at frame 1 and nowhere else (that was the crack level the
#     device never saw, and the x-mirrored corrupt hash).
#  2. A frame written while a `fb_blocks` payload is submitted was silently
#     erased by the GPU readback. The decision is WRITTEN FRAME WINS (the
#     frame write collects the pending world frame first — fbdev.c
#     `frame_bytes`), and the precedence case below asserts it, plus that no
#     world pixel survives.
#
# REFUSE > GUESS. When the box cannot dispatch a graphics frame (no Vulkan,
# no host, refuse), this script prints SKIP with the runtime's own reason and
# exits 0 — it never reports a comparison it did not make. A GPU run that
# reports active but diverges is a FAILURE, not a skip.
#
#   tools/fb_damage_parity.sh        all states
#   KEEP=1 tools/fb_damage_parity.sh keep the PPMs in /tmp/fb_parity-*
set -u

cd "$(dirname "$0")/.."
# The fixture links ../sh2perl/runtime and is run against the GPU host in
# target/release (dlopen'd), so neither the caller nor CI has to export this.
export LD_LIBRARY_PATH="${LD_LIBRARY_PATH:+$LD_LIBRARY_PATH:}$PWD/target/release"
CC="${CC:-cc}"
RT="../sh2perl/runtime"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/fb-parity.XXXXXX")"
cleanup() { [ "${KEEP:-0}" = "1" ] || rm -rf "$TMP"; }
trap cleanup EXIT

BIN="$TMP/fb_parity_fixture"
LOG="$TMP/build.log"
echo "== build the deterministic scene =="
if ! "$CC" -D_GNU_SOURCE -I "$RT" -O2 -o "$BIN" tools/fb_parity_fixture.c \
        "$RT/fbdev.c" "$RT/fbwin.c" "$RT/fb_gpu.c" -lm 2>"$LOG"; then
    sed 's/^/  /' "$LOG" >&2
    echo "FAIL: cannot build the fixture (see above)" >&2
    exit 1
fi

# Frames compared in EVERY damage state. Frame 1 alone would let a divergence
# that only appears once the pipeline has carried a frame through a present
# (the crack level the device never saw again, the rotated target's mirrored
# hash) hide behind a clean first frame, which is exactly what happened.
FRAMES="1 2 4"

# PPM comparison. The gate's verdict (SH2_FB_GPU_PROVE=compare) is the first
# half; this compares the two PRESENTED frames as a reader would, and the bar
# here is exact equality. The fixture's scene is one the two paths agree on
# byte for byte (0 differing pixels measured at every state), so a non-zero
# delta is a real difference and not a tolerance question — which is the
# whole reason the scene has no wide floor (see the fixture's header).
TOL_CH=0
ppm_diff() {
    # $1 $2 -> "max=<n> px=<n> size=<WxH>"; non-zero when the pair cannot be read
    python3 - "$1" "$2" <<'EOF'
import sys
def rd(p):
    d = open(p, 'rb').read()
    hdr = d.split(b'\n', 3)
    if hdr[0] != b'P6' or len(hdr) < 4:
        raise ValueError("not a binary PPM")
    w, h = (int(x) for x in hdr[1].split())
    return w, h, hdr[3]
try:
    w1, h1, a = rd(sys.argv[1])
    w2, h2, b = rd(sys.argv[2])
except Exception as e:
    print("max=? px=? size=?"); sys.exit(1)
if (w1, h1) != (w2, h2):
    print(f"max=? px=? size={w1}x{h1} vs {w2}x{h2}"); sys.exit(1)
mx = 0; n = 0
for i in range(0, min(len(a), len(b)), 3):
    d = max(abs(a[i]-b[i]), abs(a[i+1]-b[i+1]), abs(a[i+2]-b[i+2]))
    if d:
        n += 1
        if d > mx: mx = d
print(f"max={mx} px={n} size={w1}x{h1}")
EOF
}

fails=0
skips=0
runs=0

# The damage states, one line each: label and the SH2_FB_DAMAGE value.
STATES='
base|
crt|crt
corrupt|corrupt
crack2|crack=2
crack40|crack=40
flash|flash
all|crt,corrupt,crack=40,flash
'

echo "== CPU/GPU parity per damage state, frames $FRAMES =="
while IFS='|' read -r label state; do
    [ -n "${label:-}" ] || continue
    cpu="$TMP/$label.cpu"
    gpu="$TMP/$label.gpu"
    glog="$TMP/$label.gpu.log"

    if ! env FBWIN=off SH2_FB_DAMAGE="$state" SH2_FB_CPU_ONLY=1 \
            "$BIN" scene "$cpu" >"$TMP/$label.cpu.out" 2>"$TMP/$label.cpu.err"; then
        echo "  FAIL $label: the CPU reference run failed"
        sed 's/^/    /' "$TMP/$label.cpu.err"
        fails=$((fails + 1)); continue
    fi

    # PROVE=compare keeps the CPU frame on a mismatch and logs the verdict for
    # EVERY frame; the log is the parity assertion, not a second rendering of
    # our own.
    env FBWIN=off SH2_FB_DAMAGE="$state" SH2_FB_GPU=1 \
        SH2_FB_GPU_PROVE=compare SH2_FB_GPU_LOG="$glog" \
        "$BIN" scene "$gpu" >"$TMP/$label.gpu.out" 2>"$TMP/$label.gpu.err"
    route=$(sed -n 's/^route=\([a-z]*\) .*/\1/p' "$TMP/$label.gpu.out")
    active=$(sed -n 's/.*gpu_active=\([01]\).*/\1/p' "$TMP/$label.gpu.out")
    nframes=$(sed -n 's/.*frames=\([0-9]*\).*/\1/p' "$TMP/$label.gpu.out")
    reason=$(sed -n 's/.*reason=\(.*\)$/\1/p' "$TMP/$label.gpu.out")

    if [ "$active" != "1" ]; then
        echo "  SKIP $label: no GPU frame on this box — ${reason:-no reason given}"
        skips=$((skips + 1)); continue
    fi

    # The gate verified every frame (PROVE=compare), so the log must carry one
    # "matches" line per frame and no "differs" line at all. A missing line is
    # as bad as a difference: it means a frame was never compared.
    matches=$(grep -c 'GPU frame matches the CPU firewall' "$glog")
    differs=$(grep -c 'GPU frame differs from the CPU frame' "$glog")
    if [ "$differs" -eq 0 ] && [ "$matches" -ge "${nframes:-1}" ]; then
        verdict=match
    else
        verdict=differ
    fi

    # The presented frames, compared the same way a reader would: how many
    # pixels moved and by how much. A match with a non-zero max means tint
    # rounding inside the gate's tolerance, and it says so.
    maxds=""; pxds=""; frames_ok=1
    for f in $FRAMES; do
        [ -f "$cpu-$f.ppm" ] && [ -f "$gpu-$f.ppm" ] || { frames_ok=0; maxds="$maxds ?"; pxds="$pxds ?"; continue; }
        diff=$(ppm_diff "$cpu-$f.ppm" "$gpu-$f.ppm") || diff="max=? px=?"
        maxd=$(echo "$diff" | sed 's/.*max=\([0-9]*\).*/\1/')
        pxd=$(echo "$diff" | sed 's/.*px=\([0-9]*\).*/\1/')
        maxds="$maxds ${maxd:-?}"
        pxds="$pxds ${pxd:-?}"
        # A non-numeric max means the pair could not be compared: fail it,
        # never let an unreadable frame pass as a match.
        case "${maxd:-x}" in
            *[!0-9]*) frames_ok=0 ;;
            *) [ "$maxd" -eq 0 ] || frames_ok=0 ;;
        esac
    done
    runs=$((runs + 1))

    # Every later frame has to be a different picture from frame 1, or "frame
    # 2 matches" could be a stale surface compared with itself.
    stale=""
    for f in $FRAMES; do
        [ "$f" = "1" ] && continue
        adv=$(ppm_diff "$cpu-1.ppm" "$cpu-$f.ppm" 2>/dev/null) || adv="px=?"
        advpx=$(echo "$adv" | sed 's/.*px=\([0-9]*\).*/\1/')
        [ "${advpx:-0}" -gt 0 ] 2>/dev/null || stale="$stale $f"
    done
    if [ -n "$stale" ]; then
        echo "  FAIL $label: frame(s)$stale identical to frame 1 — the fixture did not advance, so comparing later frames proves nothing"
        fails=$((fails + 1)); continue
    fi

    if [ "$verdict" = match ] && [ "$frames_ok" -eq 1 ]; then
        echo "  ok   $label: frames $(echo $FRAMES | tr ' ' '/') all match the CPU frame at tolerance $TOL_CH (${route}, ${matches}/${nframes:-?} gate verdicts, max_delta=$(echo $maxds | tr ' ' '/'), differing_px=$(echo $pxds | tr ' ' '/') of $((64 * 48)))"
    else
        echo "  FAIL $label: parity verdict=$verdict (${matches}/${nframes:-?} gate verdicts, ${differs} differed) max_delta=$(echo $maxds | tr ' ' '/') differing_px=$(echo $pxds | tr ' ' '/')${reason:+ — $reason}"
        fails=$((fails + 1))
    fi
done <<<"$STATES"

echo "== frame-write vs pending world frame (SH2_FB_GPU=1) =="
# Both orders, because the rule is "the last write owns the surface": the
# written frame must survive a PENDING world frame (it collects first), and
# a world frame submitted AFTER a written one must land over it. One order
# alone cannot tell "collect first" from "the frame happened to be last".
# Run it twice: with the GPU enabled (the pending-frame case) and CPU-only (the
# same precedence with nothing pending, so the two numbers mean different
# things and neither is allowed to pass silently).
for arm in gpu cpu; do
    if [ "$arm" = gpu ]; then
        envs=(SH2_FB_GPU=1)
    else
        envs=(SH2_FB_CPU_ONLY=1)
    fi
    out="$TMP/prec.$arm.out"
    if ! env FBWIN=off "${envs[@]}" "$BIN" precedence "$TMP/prec.$arm.ppm" \
            >"$out" 2>"$TMP/prec.$arm.err"; then
        echo "  FAIL precedence/$arm: the written frame did not win"
        sed 's/^/    /' "$out" "$TMP/prec.$arm.err"
        fails=$((fails + 1)); continue
    fi
    pending=$(sed -n 's/^pending=\([01]\).*/\1/p' "$out")
    probe=$(sed -n 's/.*stray_px=\([0-9]*\).*/\1/p' "$out")
    resolved=$(sed -n 's/.*resolved=\([01]\).*/\1/p' "$out")
    rback=$(sed -n 's/.*readback=\([01]\).*/\1/p' "$out")
    # The named step must REPORT what it did, not only return it: the
    # fixture reads the accessors, the runtime prints the line. A report
    # where nothing was resolved is as wrong as a silent resolution.
    if command grep -qF "fb_precedence: resolved outstanding world work before the written frame" \
            "$TMP/prec.$arm.err"; then
        reported=1
    else
        reported=0
    fi
    if [ "$arm" = gpu ] && [ "$pending" != "1" ]; then
        echo "  SKIP precedence/gpu: nothing pending to erase (no GPU frame) — ${probe} stray px, written frame intact"
        skips=$((skips + 1))
    elif [ "$arm" = gpu ] && [ "$reported" != "1" ]; then
        echo "  FAIL precedence/gpu: the precedence step did not report resolving the pending world frame"
        sed 's/^/    /' "$out" "$TMP/prec.$arm.err"
        fails=$((fails + 1))
    elif [ "$arm" = gpu ] && { [ "$resolved" != "1" ] || [ "$rback" != "1" ]; }; then
        # A reported resolution that did not land through the read-back is
        # a CPU replay standing in: the order is still honoured, but the
        # arm would not be evidence about the device.
        echo "  FAIL precedence/gpu: resolved=$resolved readback=$rback — the world was not landed by the GPU read-back"
        sed 's/^/    /' "$out"
        fails=$((fails + 1))
    elif [ "$arm" = cpu ] && [ "$resolved" != "0" ]; then
        echo "  FAIL precedence/cpu: resolved=$resolved — there is no pending world frame on the CPU path, so the step claimed to resolve one"
        sed 's/^/    /' "$out"
        fails=$((fails + 1))
    elif [ "$arm" = cpu ] && [ "$reported" != "0" ]; then
        echo "  FAIL precedence/cpu: the step reported resolving world work with nothing outstanding"
        sed 's/^/    /' "$TMP/prec.$arm.err"
        fails=$((fails + 1))
    else
        echo "  ok   precedence/$arm: the written frame won, pending=$pending, stray_px=$probe, resolved=$resolved, readback=$rback, reported=$reported"
    fi
done

for arm in gpu cpu; do
    if [ "$arm" = gpu ]; then
        envs=(SH2_FB_GPU=1)
    else
        envs=(SH2_FB_CPU_ONLY=1)
    fi
    out="$TMP/precwl.$arm.out"
    if ! env FBWIN=off "${envs[@]}" "$BIN" precedence-world-last "$TMP/precwl.$arm.ppm" \
            >"$out" 2>"$TMP/precwl.$arm.err"; then
        echo "  FAIL precedence-world-last/$arm: the world did not land over the written frame"
        sed 's/^/    /' "$out" "$TMP/precwl.$arm.err"
        fails=$((fails + 1)); continue
    fi
    npx=$((64 * 48))
    ga=$(sed -n 's/.*gpu_active=\([01]\).*/\1/p' "$out")
    probe=$(sed -n 's/.*written_px=\([0-9]*\).*/\1/p' "$out")
    rback=$(sed -n 's/.*readback=\([01]\).*/\1/p' "$out")
    if [ "$arm" = gpu ] && [ "$ga" != 1 ]; then
        echo "  SKIP precedence-world-last/gpu: no GPU frame (written frame unchanged at ${probe} px) — the CPU arm covers the order"
        skips=$((skips + 1))
    elif [ "$arm" = gpu ] && [ "$rback" != 1 ]; then
        # The written frame being replaced by a CPU replay is not evidence
        # that the READ-BACK lands a later world frame; the whole point of
        # the narrow composition is that the gate accepts it.
        echo "  FAIL precedence-world-last/gpu: readback=${rback:-?} — the later world frame did not land through the GPU read-back (CPU fallback)"
        sed 's/^/    /' "$out" "$TMP/precwl.gpu.err"
        fails=$((fails + 1))
    elif [ -z "$probe" ] || [ "$probe" -ne 0 ]; then
        echo "  FAIL precedence-world-last/$arm: ${probe:-?} of $npx written pixels survived — the later world frame did not own the surface"
        sed 's/^/    /' "$out"
        fails=$((fails + 1))
    else
        echo "  ok   precedence-world-last/$arm: the later world frame replaced the written one (written_px=0 of $npx, readback=$rback)"
    fi
done

if [ "$runs" -eq 0 ] && [ "$skips" -eq 0 ]; then
    echo "FAIL: no damage state was compared (the state list is empty)" >&2
    exit 1
fi

echo
echo "== damage parity: $runs states x frames $FRAMES compared, $skips skipped, $fails failed =="
[ "$fails" -eq 0 ] || exit 1
[ "$runs" -eq 0 ] && echo "   (no GPU frame was available: this run proves the CPU side only — say so, do not claim parity)"
exit 0
