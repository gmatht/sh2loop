#!/usr/bin/env bash
# gpu_tris_parity.sh — verify GPU tris path parity at 320x240 and 1280x720.
# Uses the transpiled game binary. GPU path via SH2_FB_GPU=1.
#
# Reproduce: cd bash-o4 && bash tools/gpu_tris_parity.sh

set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
BIN="$HERE/target/release/bash-O4"
MIME_SCRIPT="$HERE/MIMEcroft_fb.sh"
RT="$HERE/../sh2perl/runtime"

[ -x "$BIN" ] || { echo "No bash-O4 at $BIN"; exit 2; }
[ -f "$MIME_SCRIPT" ] || { echo "No MIMEcroft_fb.sh at $MIME_SCRIPT"; exit 2; }

OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT

run_frame() {
    local W=$1 H=$2 DRAW=$3 GPU=$4 OUT_PPM=$5
    local extra_env=""
    [ -n "$GPU" ] && extra_env="SH2_FB_GPU=1 FB_TRIS_DEBUG=1"
    env -u DISPLAY FB0_DEV=/dev/null \
        MIMECROFT_KEYS=/tmp/emptykeys \
        MIMECROFT_DRAW="$DRAW" \
        $extra_env \
        timeout -k 5 120 "$BIN" \
        "$MIME_SCRIPT" \
        --view ${W}x${H} \
        --first-frame-3d "$OUT_PPM" \
        < /dev/null 2>&1 | grep -E "trace|verif|diff|GPU|CPU|off|TRIS" || true
}

compare_pps() {
    local cpu_ppm=$1 gpu_ppm=$2 label=$3
    python3 - "$cpu_ppm" "$gpu_ppm" "$label" <<'PY'
import sys
def read_ppm(path):
    with open(path, 'rb') as f:
        header = b''
        while True:
            line = f.readline()
            header += line
            if line.startswith(b'255'):
                break
        pixels = f.read()
        return header, pixels

cpu_ppm, gpu_ppm, label = sys.argv[1], sys.argv[2], sys.argv[3]
h1, p1 = read_ppm(cpu_ppm)
h2, p2 = read_ppm(gpu_ppm)
print(f"[{label}] CPU header: {h1!r}")
print(f"[{label}] GPU header: {h2!r}")
print(f"[{label}] CPU pixels: {len(p1)} bytes")
print(f"[{label}] GPU pixels: {len(p2)} bytes")
if p1 == p2:
    print(f"[{label}] IDENTICAL — GPU frame matches CPU frame")
else:
    diffs = sum(1 for a, b in zip(p1, p2) if a != b)
    print(f"[{label}] DIFFER: {diffs} bytes differ")
    for i, (a, b) in enumerate(zip(p1, p2)):
        if a != b:
            print(f"[{label}]   First diff at byte {i}: CPU {a:02x} GPU {b:02x} ({i//4}px)")
            break
PY
}

echo "========================================="
echo "GPU tris parity check"
echo "========================================="
echo ""

# 320x240
echo "=== 320x240 ==="
run_frame 320 240 pixels "" "$OUT/cpu320.ppm"
run_frame 320 240 pixels 1 "$OUT/gpu320.ppm"
compare_pps "$OUT/cpu320.ppm" "$OUT/gpu320.ppm" "320x240"
echo ""

# 1280x720
echo "=== 1280x720 ==="
run_frame 1280 720 pixels "" "$OUT/cpu720.ppm"
run_frame 1280 720 pixels 1 "$OUT/gpu720.ppm"
compare_pps "$OUT/cpu720.ppm" "$OUT/gpu720.ppm" "1280x720"
echo ""

echo "Done."
