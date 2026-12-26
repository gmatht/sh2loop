#!/usr/bin/env bash
set -euo pipefail
# Repeatable in-repo parity check for the fixed tris scene.
# Renders the fixed dump. HUD/gun overlay pixels are masked via --mask (overlay-only PPM: nonzero=exclude). with jcmd vertex/fragment shader rules in JS
# (bash-o4/tools/check_js_gpu_parity.mjs) and compares to the GPU-rendered
# PPM for the same scene. Also reports GPU-vs-oracle diff count.
#
# Usage:
#   bash bash-o4/tools/check_js_gpu_parity.sh [W H]
# Env overrides: DUMP GPU ORACLE TEXDIR TEXSIZE OUTDIR

W=${1:-1280}
H=${2:-720}
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
# Fixed dumps live in the repo so the check is repeatable at both sizes.
DUMP=${DUMP:-$ROOT/bash-o4/tools/parity-fixtures/tris-${W}x${H}.bin}
GPU=${GPU:-/tmp/gpu-${W}x${H}.ppm}
ORACLE=${ORACLE:-$ROOT/bash-o4/tools/parity-fixtures/oracle-${W}x${H}.ppm}
TEXDIR=${TEXDIR:-$ROOT/bash-o4/tools/parity-fixtures/tex}
TEXSIZE=${TEXSIZE:-32}
OUTDIR=${OUTDIR:-/tmp}
MASK=${MASK:-$ROOT/bash-o4/tools/parity-fixtures/mask-${W}x${H}.ppm}
ALLOW=${ALLOW:-0}

if [ ! -f "$DUMP" ]; then echo "missing dump: $DUMP" >&2; exit 2; fi
if [ ! -f "$GPU" ]; then echo "missing gpu ppm: $GPU" >&2; exit 2; fi

MASKARG=""
if [ -f "$MASK" ]; then MASKARG="--mask $MASK"; else echo "warning: no overlay mask at $MASK (HUD/gun pixels counted)" >&2; fi
node "$ROOT/bash-o4/tools/check_js_gpu_parity.mjs" \
  --dump "$DUMP" --gpu "$GPU" --oracle "$ORACLE" \
  --texdir "$TEXDIR" --texsize "$TEXSIZE" --w "$W" --h "$H" \
  $MASKARG \
  --out "$OUTDIR/jsref-${W}x${H}.ppm"
# Gate: GPU-vs-oracle full-frame diff must be <= ALLOW (default 0)
python3 - "$GPU" "$ORACLE" "$ALLOW" "$W" "$H" <<'EOF2'
import sys
gpu,oracle,allow,w,h=sys.argv[1],sys.argv[2],int(sys.argv[3]),int(sys.argv[4]),int(sys.argv[5])
def load(p):
 r=open(p,'rb').read(); i=r.index(b'255\n')+4; return r[i:]
a,b=load(gpu),load(oracle)
n=sum(1 for i in range(0,len(a),3) if a[i:i+3]!=b[i:i+3])
print(f'gate GPU-vs-oracle: {n} differing pixels (allow {allow})')
sys.exit(0 if n<=allow else 3)
EOF2
