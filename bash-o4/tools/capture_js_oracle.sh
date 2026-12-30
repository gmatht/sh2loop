#!/usr/bin/env bash
# Regenerate the jcmd JS-oracle first frame from a PINNED commit.
#
#   bash tools/capture_js_oracle.sh [JCMD_COMMIT] [OUT.ppm]
#
# Defaults: JCMD_COMMIT=54200bf (the newest jcmd commit whose JS oracle runs
# unmodified in a browser), OUT=oracles/jcmd-<sha>/f1-320x240.ppm.
# Env: JCMD (jcmd checkout, default /home/john/src/jcmd), VIEW_W (default 320),
#      BRAVE (browser binary), PW_CORE (playwright-core module).
#
# The tree is exported with `git archive` (never the working tree), served by
# jcmd's own www/serve.py, captured by tools/capture_js_oracle.mjs in Brave +
# SwiftShader, then the server and export are removed. Prints the SHA and the
# PPM's md5 so a run can be compared with the pin recorded in PLAN.md.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)
JCMD=${JCMD:-/home/john/src/jcmd}
COMMIT=${1:-54200bf}
OUT=${2:-}
VIEW_W=${VIEW_W:-320}

[ -d "$JCMD/.git" ] || { echo "capture_js_oracle: no jcmd checkout at $JCMD (set JCMD=)" >&2; exit 2; }
SHA=$(git -C "$JCMD" rev-parse --verify "$COMMIT^{commit}")
if [ -z "$OUT" ]; then
    OUT=$ROOT/oracles/jcmd-${SHA:0:7}/f1-${VIEW_W}x$((VIEW_W * 3 / 4)).ppm
fi
mkdir -p "$(dirname "$OUT")"

TMP=$(mktemp -d "${TMPDIR:-/tmp}/jsoracle.XXXXXX")
PORT=$(python3 -c 'import socket; s=socket.socket(); s.bind(("",0)); print(s.getsockname()[1]); s.close()')
cleanup() {
    [ -n "${SRV_PID:-}" ] && kill "$SRV_PID" 2>/dev/null || true
    rm -rf "$TMP"
}
trap cleanup EXIT

git -C "$JCMD" archive "$SHA" | tar -x -C "$TMP"
( cd "$TMP" && exec python3 www/serve.py "$PORT" ) >"$TMP/serve.log" 2>&1 &
SRV_PID=$!
for _ in $(seq 1 50); do
    if curl -sf -o /dev/null "http://127.0.0.1:$PORT/www/index.html"; then break; fi
    sleep 0.2
done
curl -sf -o /dev/null "http://127.0.0.1:$PORT/www/index.html" || {
    echo "capture_js_oracle: the jcmd server did not come up on $PORT" >&2
    sed 's/^/  /' "$TMP/serve.log" >&2
    exit 2
}

JCMD_URL="http://127.0.0.1:$PORT/www/" VIEW_W="$VIEW_W" \
    PW_CORE="${PW_CORE:-$JCMD/node_modules/playwright-core}" \
    node "$HERE/capture_js_oracle.mjs" "$OUT"

echo "jcmd commit: $SHA"
echo "oracle:      $OUT"
echo "md5:         $(md5sum "$OUT" | cut -d' ' -f1)"
