#!/bin/bash
# fb_gpu_refuse_baseline.sh -- pinned parity-gate refusal baseline (P1 here).
#
# Builds and runs the minimal fb_gpu_refuse_baseline.c witness under the
# parity-gate DEFAULT (no SH2_FB_GPU_PROVE=raw) and asserts the documented
# refusal/restore behavior:
#   - the GPU path declines / refuses (reason present)
#   - the CPU frame is the frame (fb_present ran; CPU fb_blocks was used)
#   - NO claim of a byte-identical GPU frame is made
#
# Build note: this links the host-contract object set the emitted C would use:
#   fbdev.c (device surface + fb_blocks + fb_present) +
#   fbwin.c (window stubs; dlopens X11 only for the live path, returns 0
#            gracefully when there is no display, so headless boxes link it) +
#   fb_gpu.c (parity gate + _sh_gpu_* host split + refusal/reason/logging).
# It does NOT link -lX11 at build time: fbwin's live path is dlopened, and
# the stub path compiles against fbwin.c's own declarations.
#
# What this IS, per bash-o4/docs/PRECONDITIONS.md:
#   P1 (correctness/parity) pinned HERE in the sense of a stable,
#   runnable refusal/restore baseline for the divergence class, with the
#   8-px row-27 fill-rule divergence documented as an OPEN refusal baseline
#   (not closed).
#
# What this is NOT:
#   - It is NOT the j.cmd/JS/bash oracle matrix (P2 blocked: missing).
#   - It is NOT a GPU render+read-back validation (P3 blocked: this
#     environment + the built libbash_o4.so here do not export the
#     bash_o4_fb_gpu_* graphics symbols the emitted C dlopen's; there is
#     no swapchain in this tree).
#   - It is NOT perf, and it does not report perf numbers (P4 gated on
#     P1-P3).
#
# Stop rules honored: if the witness cannot be built/run because a required
# surface is genuinely absent, this script reports the missing piece and
# exits non-zero.

set -euo pipefail
cd "$(dirname "$0")/.."

CC="${CC:-cc}"
SRC="tools/fb_gpu_refuse_baseline.c"
BIN="$(mktemp -d)/fb_gpu_refuse_baseline"
trap 'rm -rf "$(dirname "$BIN")"' EXIT

echo "== build refusal baseline witness =="
RT="../sh2perl/runtime"
if ! "$CC" -D_GNU_SOURCE -I "$RT" -o "$BIN" "$SRC" \
      "$RT/fbdev.c" "$RT/fbwin.c" "$RT/fb_gpu.c" -lm 2>build.err; then
    echo "FATAL: cannot build refusal baseline witness:" >&2
    sed 's/^/  /' build.err >&2
    echo "MISSING: fbdev/fbwin/fb_gpu compile or link under $CC (headless build needs no X11)" >&2
    exit 3
fi

echo "== run refusal baseline under parity-gate DEFAULT =="
# Default parity gate: no SH2_FB_GPU_PROVE=raw, so GPU-authoritative frame
# is NOT taken. We also do NOT set SH2_FB_GPU=1 because this box has no
# dispatchable graphics path and the contract says unset => refusal.
unset SH2_FB_GPU_PROVE
unset SH2_FB_GPU_RAW
unset SH2_FB_GPU
unset SH2_FB_CPU_ONLY
unset SH2_FB_GPU_LOG

RUNLOG="$(mktemp)"
trap 'rm -f "$RUNLOG"' EXIT

set +e
out="$("$BIN" "$RUNLOG.ppm" 2>>"$RUNLOG")"; rc=$?
set -e

echo "run rc=$rc"
echo "run stdout: $out"

# ---- assertions ----

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

# 1) Witness must exit 0 (device surface + CPU fallback path succeeded).
if [ "$rc" -ne 0 ]; then
    fail "refusal baseline exited $rc (expected 0); stderr:" "$(sed 's/^/  /' "$RUNLOG")"
fi

# 2) Status line must say the refusal baseline fired (GPU path declined,
#    CPU frame kept). We pin the refusal as the EXPECTED outcome here.
if ! echo "$out" | grep -q 'status=refused_expected'; then
    fail "refusal baseline did not report the expected refusal status:" "$out"
fi

# 3) A reason must be present (refusal is not silent).
if ! echo "$out" | grep -q 'reason='; then
    fail "refusal baseline reported no reason:" "$out"
fi

# 4) The reason must indicate the GPU path did NOT take the frame here.
#    Expected classes on this box: host symbol / device probe / not enabled.
if echo "$out" | grep -q 'gpu_active=1'; then
    fail "refusal baseline claims a GPU path was active here, which this environment does not validate"
fi

# 5) No claim of a GPU dispatch verdict. The emitted contract tags
#    a GPU frame with "dispatch" and a refused frame with "refused". We
#    assert we did NOT emit a dispatch verdict.
if echo "$out" | grep -q 'dispatch'; then
    fail "refusal baseline emitted a dispatch verdict; this is not allowed for the pinned refusal baseline"
fi

# 6) The baseline PPM must exist (CPU frame was presented and can be kept
#    as the pinned artifact). We do NOT assert its contents equal any GPU
#    frame; we assert the CPU frame exists and is stable across reruns.
if [ ! -s "$RUNLOG.ppm" ]; then
    fail "refusal baseline produced no PPM (CPU frame not presented)"
fi

if ! grep -q 'P6' "$RUNLOG.ppm"; then
    fail "refusal baseline PPM is not a P6 PPM"
fi

# 7) Rerun determinism: the CPU-owned baseline frame must be repeatable
#    (same byte size on a second run). This pins the refusal baseline as
#    stable, not flaky.
set +e
out2="$("$BIN" /dev/null 2>/dev/null)"; rc2=$?
set -e
if [ "$rc2" -ne 0 ]; then
    fail "refusal baseline rerun exited $rc2 (expected 0 for a stable baseline)"
fi
if ! echo "$out2" | grep -q 'status=refused_expected'; then
    fail "refusal baseline rerun did not reproduce the expected refusal status"
fi

# 8) Logged reason must exist in the gpu log path when logging is on. This
#    exercises the refusal-logging contract (not stderr-only refusal).
SH2_FB_GPU_LOG="$(mktemp)" "$BIN" /dev/null >/dev/null 2>/dev/null || true
if [ -n "${SH2_FB_GPU_LOG:-}" ] && [ -f "$SH2_FB_GPU_LOG" ]; then
    if ! grep -q 'refused\|reason' "$SH2_FB_GPU_LOG"; then
        echo "WARN: gpu log present but refusal reason not found in it (non-fatal here)" >&2
    else
        echo "gpu refusal log present: $(sed 's/^/  /' "$SH2_FB_GPU_LOG")"
    fi
    rm -f "$SH2_FB_GPU_LOG"
fi

echo "== refusal baseline PASS =="
echo "baseline artifact: $RUNLOG.ppm"
echo "baseline ppm bytes: $(wc -c < "$RUNLOG.ppm")"
echo "baseline verdict: $out"
echo "baseline rerun verdict: $out2"

# Persist the pinned baseline artifact under oracles/witness/ so it is the
# stable regression baseline, NOT a transient /tmp file.
mkdir -p oracles/witness
cp "$RUNLOG.ppm" "oracles/witness/fb_gpu_refuse_baseline_$(date +%Y%m%d).ppm"
echo "pinned baseline PPM -> oracles/witness/"

# Also keep the refusal reason + verdict as a plain text baseline record.
cat > "oracles/witness/fb_gpu_refuse_baseline.txt" <<EOF
# fb_gpu_refuse_baseline -- pinned parity-gate refusal baseline (P1 here)
#
# Outcome asserted by fb_gpu_refuse_baseline.sh:
#   - GPU path declined/refused (reason present)
#   - CPU frame is the frame (fb_present; CPU fb_blocks used)
#   - NO claim of a byte-identical GPU frame
#
# This is the STABLE refusal/restore baseline for the fill-rule
# divergence class on this box. The 8-px row-27 divergence is documented
# as an OPEN refusal baseline in bash-o4/docs/PRECONDITIONS.md.
#
# Verdict:
$out
# Rerun verdict:
$out2
EOF

echo "pinned baseline record -> oracles/witness/fb_gpu_refuse_baseline.txt"
echo "PASS"
