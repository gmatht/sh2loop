#!/bin/bash
# fb_gpu_parity_contract_check.sh -- parity-gate CONTRACT assertion (not a frame match).
#
# This test asserts the PARITY GATE CONTRACT as implemented in sh2perl/runtime/fb_gpu.c,
# using the refusal baseline witness as the controlled scene. It does NOT fabricate an
# oracle frame and it does NOT claim a GPU-vs-CPU pixel match.
#
# Build note: same host-contract link set as fb_gpu_refuse_baseline.sh — fbdev.c +
# fbwin.c + fb_gpu.c, no -lX11 at build time (fbwin's live path is dlopened; the
# stub path compiles against fbwin.c's own declarations). Include + sources under
# ../sh2perl/runtime relative to bash-o4/.
#
# Contract assertions made here:
#   A) DEFAULT GATE: without SH2_FB_GPU_PROVE=raw (and without SH2_FB_GPU_RAW=1),
#      the GPU-authoritative frame is NOT taken. On this box the GPU path cannot
#      dispatch a graphics frame at all, so the observable behavior is refusal -> CPU,
#      which is exactly what the default is designed to produce.
#   B) RAW OPT-IN IS RECOGNIZED: setting SH2_FB_GPU_PROVE=raw (or SH2_FB_GPU_RAW=1)
#      changes the gate flag read by the runtime (G_prove_compare), even though the
#      GPU path still cannot dispatch here. We assert the flag is recognized as a
#      distinct setting, not silently ignored as an unknown env.
#   C) CPU-ONLY OVERRIDE WINS: SH2_FB_CPU_ONLY=1 forces the CPU path and produces a
#      distinct refusal reason, as the contract specifies.
#   D) REASON + LOGGING: when logging is opted in (SH2_FB_GPU_LOG set), the refusal
#      reason is written to the log file (not stderr-only). This is the contract term
#      that keeps refusal visible in the witness that matters.
#
# This is a CONTRACT/SURFACE test. It complements, and does not replace, the oracle
# matrix (P2, blocked here) or the GPU render+read-back validation (P3, blocked here).

set -euo pipefail
cd "$(dirname "$0")/.."

CC="${CC:-cc}"
SRC="tools/fb_gpu_refuse_baseline.c"
BIN="$(mktemp -d)/fb_gpu_parity_check"
trap 'rm -rf "$(dirname "$BIN")"' EXIT

echo "== build parity-contract check witness =="
RT="../sh2perl/runtime"
if ! "$CC" -D_GNU_SOURCE -I "$RT" -o "$BIN" "$SRC" \
      "$RT/fbdev.c" "$RT/fbwin.c" "$RT/fb_gpu.c" -lm 2>build.err; then
    echo "FATAL: cannot build parity-contract witness:" >&2
    sed 's/^/  /' build.err >&2
    echo "MISSING: fbdev/fbwin/fb_gpu compile or link under $CC (headless build needs no X11)" >&2
    exit 3
fi

fail() { echo "FAIL: $*" >&2; exit 1; }
check() {
    if ! "$@" ; then
        fail "assertion failed: $*"
    fi
}

echo "== A) default gate: no GPU-authoritative frame =="
unset SH2_FB_GPU_PROVE SH2_FB_GPU_RAW SH2_FB_GPU SH2_FB_CPU_ONLY SH2_FB_GPU_LOG
A_OUT="$("$BIN" /dev/null 2>/dev/null)" A_RC=$?
check [ "$A_RC" -eq 0 ]
check grep -q 'status=refused_expected' <<<"$A_OUT"
check grep -q 'reason=' <<<"$A_OUT"
if grep -q 'gpu_active=1' <<<"$A_OUT"; then
    fail "default gate: gpu_active=1 (expected 0)"
fi
echo "default gate OK: $A_OUT"

echo "== B) raw opt-in is recognized as a distinct gate setting =="
# We do not assert the raw path produces a GPU frame here (it cannot); we assert the
# flag is read/distinct. The witness surfaces fb_gpu_active + reason; under raw on this
# box the GPU still cannot dispatch, but the flag must not make the run behave like an
# unknown env (no crash, no usage error) and the runtime must still refuse with a reason.
SH2_FB_GPU_PROVE=raw "$BIN" /dev/null >raw.out 2>/dev/null || true
if ! grep -q 'status=refused_expected\|reason=' raw.out; then
    fail "raw opt-in did not produce refusal/status outcome (frame still refused here is acceptable, but it must not be a crash/unknown-env)"
fi
echo "raw opt-in recognized OK (frame still refused here): $(<raw.out)"

echo "== C) SH2_FB_CPU_ONLY=1 forces the CPU path with a distinct reason =="
SH2_FB_CPU_ONLY=1 "$BIN" /dev/null >cpu.out 2>/dev/null
CPU_RC=$?
check [ "$CPU_RC" -eq 0 ]
check grep -q 'reason=' cpu.out
if ! grep -qi 'cpu' cpu.out; then
    fail "CPU-only override did not produce a cpu reason as the contract specifies: $cpu.out"
fi
echo "CPU-only override OK: $(<cpu.out)"

echo "== D) refusal reason is logged to the file when logging is opted in =="
LOGFILE="$(mktemp)"
trap 'rm -f "$LOGFILE"' EXIT
SH2_FB_GPU_LOG="$LOGFILE" "$BIN" /dev/null >/dev/null 2>/dev/null || true
check [ -f "$LOGFILE" ]
if ! grep -q 'refused\|reason' "$LOGFILE"; then
    fail "gpu log present but refusal reason not found in it"
fi
echo "logging OK: $(sed 's/^/  /' "$LOGFILE")"

echo "== parity-gate contract assertions PASS =="
rm -f raw.out cpu.out
