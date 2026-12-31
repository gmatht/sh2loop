#!/bin/sh
# play.sh — launch MIMEcroft_fb.sh interactively in a window.
#
# Builds the game (if needed), opens the fbview window, and runs the
# game against it: frames go through a temp BGRX file, keypresses in
# the window flow back through the key queue. Ctrl-C (or q / Escape in
# the window) stops both.
#
# The game runs under a 4 GiB address-space cap (GAME_MEM_MIB) as
# defense-in-depth: an allocation past the cap fails and the game exits,
# instead of climbing until the OOM killer takes the machine down. The
# per-export heap leak that used to trip this cap is fixed (sh2perl
# d6ea96f31 — the export table; verified flat below), so a 127 today
# means something new, not the old growth. Override with --mem MB, or
# --mem 0 to disable the cap.
#
# Usage: ./play.sh [--scale N] [--mem MB] [--size WxH] [--native|--no-viewer]
#                  [--fps[=N]] [--build] [--no-build] [--music] [-- <game args...>]
#   (no args)   launch the game interactively — the window is the default,
#               because "run play.sh" means "play". The fps measurement is
#               a separate, explicit --fps request.
#   --fps[=N]   run the actual transpiled game headless with forced animation
#               (N frames, default 900), timing its full render + readback +
#               present loop in wall-clock time; no window, then exit
#   --native    the game draws straight into its own fbwin X11 window:
#               no temp frame file, no python viewer, no key bridge. The
#               frame leaves the process as one XPutImage instead of
#               going through a file the viewer re-reads every 4 ms. This
#               is the DEFAULT when the draw mode is blocks (the viewer
#               cannot show a blocks-mode frame: the world never reaches
#               the frame file, so the window would stay blank).
#   --no-viewer run the normal temp-file path but do NOT start the python
#               viewer (isolates the game's file write from the viewer)
#   --scale N   window scale (default 2 => 640x480 at 320x240); viewer only
#   --gpu NAME  override the GPU device (intel | nvidia | amd |
#               <vendor:device> or a name substring); default is the
#               surface-aware choice
#   --mem MB    address-space cap for the game (default 4096; 0 = no cap)
#   --size WxH  framebuffer geometry (default 320x240) — sizes the temp
#               frame file, the viewer and the game ($FB0_GEOM), which is
#               the same geometry the game's DISPLAY ladder/--view resolve
#   --build     force a rebuild of the game binary first
#   --no-build  skip the build even if the binary is stale
#   -- ARGS     extra args forwarded to the game (e.g. -- --demo)
#
# Builds are content-addressed and release-first: the game is retranspiled
# only when the script bytes, the transpiler binary bytes, a linked runtime
# source, or a codegen env var changed (composite key in
# target/mimecroft-fb-play.key). The transpiler is target/release/bash-O4
# when that exists and is not older than the transpiler sources, else
# target/debug/bash-O4. Prepare the fast one with:
#     cargo build --release --offline --bin bash-O4
# PLAY_DRIVER=/path/to/bash-O4 overrides the choice.

set -u

# gcc/cc put their intermediate .s/.o files in $TMPDIR. /tmp on this box is a
# 32G tmpfs that is routinely ~90% full, and a full tmpfs makes the 31k-line
# generated C compile roughly twice as slow (measured: 139s -> ~65s with
# TMPDIR on disk). Prefer the disk-backed /var/tmp for builds; a caller's
# explicit TMPDIR (or PLAY_TMPDIR) still wins.
if [ "${PLAY_TMPDIR:-}" != "" ]; then
  TMPDIR=$PLAY_TMPDIR
elif [ "${TMPDIR:-}" = "" ] || [ "${TMPDIR:-}" = "/tmp" ]; then
  TMPDIR=/var/tmp
fi
export TMPDIR

# Build progress: while the game is retranspiled, play.sh prints a live
# status line (spinner, elapsed seconds, and the transpiler's latest
# --verbose stage) on stderr. PLAY_PROGRESS=0 turns it off; when stderr is
# not a terminal only the start and finish lines are printed.

HERE=$(cd "$(dirname "$0")" && pwd)
GAME_SRC="$HERE/MIMEcroft_fb.sh"
GAME_BIN="$HERE/target/mimecroft-fb-play"
VIEWER="$HERE/tools/fbview.py"
SCALE=2
BUILD_MODE=auto
GAME_MEM_MIB=4096
GEOM=""
CPU_ONLY=0
NATIVE=0
NO_VIEW=0
FPS_N=""
FPS_LIVE=0
REPORT_FPS=0
MUSIC_ENV=""
MAX_RENDER=""

FORWARD_ARGS=""
while [ $# -gt 0 ]; do
  case $1 in
    --scale) SCALE=$2; shift 2 ;;
    --scale=*) SCALE=${1#--scale=}; shift ;;
    --mem) GAME_MEM_MIB=$2; shift 2 ;;
    --mem=*) GAME_MEM_MIB=${1#--mem=}; shift ;;
    --size) GEOM=$2; shift 2 ;;
    --size=*) GEOM=${1#--size=}; shift ;;
    --view)
      # size the viewer/frame file for an exact --view WxH (the game also
      # accepts a ladder width, but only WxH gives an unambiguous size);
      # always forward to the game.
      case ${2:-} in
        *x*) GEOM=$2 ;;
      esac
      FORWARD_ARGS="$FORWARD_ARGS $1 $2"; shift 2 ;;
    --view=*)
      case ${1#--view=} in
        *x*) GEOM=${1#--view=} ;;
      esac
      FORWARD_ARGS="$FORWARD_ARGS $1"; shift ;;
    --build) BUILD_MODE=force; shift ;;
    --no-build) BUILD_MODE=skip; shift ;;
    --cpu-only) CPU_ONLY=1; shift ;;
    --gpu) GPU_OVERRIDE=$2; shift 2 ;;
    --gpu=*) GPU_OVERRIDE=${1#--gpu=}; shift ;;
    --max-render) MAX_RENDER=$2; shift 2 ;;
    --max-render=*) MAX_RENDER=${1#--max-render=}; shift ;;
    --fps) FPS_N=900; shift ;;
    --fps=*) FPS_N=${1#--fps=}; FPS_N=${FPS_N:-900}; shift ;;
    --fps-live) FPS_N=120; FPS_LIVE=1; shift ;;
    --fps-live=*) FPS_N=${1#--fps-live=}; FPS_N=${FPS_N:-120}; FPS_LIVE=1; shift ;;
    --native) NATIVE=1; shift ;;
    --native=*) NATIVE=1; shift ;;
    --no-viewer) NO_VIEW=1; shift ;;
    --report-fps) REPORT_FPS=1; shift ;;
    --report-fps=*) REPORT_FPS=1; shift ;;
    --music) MUSIC_ENV=1; FORWARD_ARGS="$FORWARD_ARGS --music"; shift ;;
    --no-music) MUSIC_ENV=0; FORWARD_ARGS="$FORWARD_ARGS --no-music"; shift ;;
    --) shift; break ;;
    -h|--help)
      echo "usage: $0 [--scale N] [--mem MB] [--size|--view WxH] [--native|--no-viewer] [--fps[=N]] [--fps-live[=N]] [--cpu-only] [--gpu NAME] [--max-render WxH] [--build|--no-build] [--music] [-- <game args...>]"
      exit 0 ;;
    *) break ;;
  esac
done
# re-attach forwarded play.sh-parsed args (e.g. --view) ahead of the rest
if [ "$FORWARD_ARGS" != "" ]; then
  # shellcheck disable=SC2086
  set -- $FORWARD_ARGS "$@"
fi
case $GAME_MEM_MIB in
  ''|*[!0-9]*) echo "play.sh: --mem wants a whole number of MiB" 1>&2; exit 2 ;;
esac

# --max-render WxH: the opt-in render-scale cap. It is exported into
# the game env as MIMECROFT_CANVAS_MAX; the game reads it (the shell
# game via ${MIMECROFT_CANVAS_MAX:-}) and caps the RENDER surface
# (S_w/S_h, the GPU runner extent, the WSI swapchain extent) at
# min(requested/window, cap), while the fbwin window request stays
# at the requested/window size (the runtime keeps the window and
# scales the smaller surface up on present).
case $MAX_RENDER in
  "") ;;
  *x*)
    case ${MAX_RENDER%x*} in ''|*[!0-9]*) echo "play.sh: --max-render wants WxH (e.g. 1920x1080)" 1>&2; exit 2 ;; esac
    case ${MAX_RENDER#*x} in ''|*[!0-9]*) echo "play.sh: --max-render wants WxH (e.g. 1920x1080)" 1>&2; exit 2 ;; esac
    ;;
  *) echo "play.sh: --max-render wants WxH (e.g. 1920x1080)" 1>&2; exit 2 ;;
esac
if [ -n "$MAX_RENDER" ]; then
  export MIMECROFT_CANVAS_MAX="$MAX_RENDER"
fi

if [ "$MUSIC_ENV" != "" ]; then export MIMECROFT_MUSIC="$MUSIC_ENV"; fi
# the surface geometry: the same ceiling the game/rasterizer enforce
if [ "$FPS_N" != "" ] && [ "$GEOM" = "" ]; then GEOM=1280x720; fi
FBW=320
FBH=240
case $GEOM in
  "") ;;
  *x*) FBW=${GEOM%x*}; FBH=${GEOM#*x}
       case $FBW in ''|*[!0-9]*) echo "play.sh: --size wants WxH (e.g. 800x600)" 1>&2; exit 2 ;; esac
       case $FBH in ''|*[!0-9]*) echo "play.sh: --size wants WxH (e.g. 800x600)" 1>&2; exit 2 ;; esac
       # the 1024-row ceiling is the bash rasterizer's row store, which
       # the MIMECROFT_DRAW=pixels backend builds; the blocks backend
       # (play.sh's default) draws into the C/Vulkan surface (no row cap).
       # A caller's SH2_FB_GPU_LIB may point at a library that no longer exists
# (a stale export, or a rebuilt/different tree). Ignore it rather than
# letting every frame refuse with "GPU host library not loadable" and drop
# to the CPU path.
if [ -n "${SH2_FB_GPU_LIB:-}" ] && [ ! -f "$SH2_FB_GPU_LIB" ]; then
  echo "play.sh: SH2_FB_GPU_LIB=$SH2_FB_GPU_LIB is not a file; ignoring it" 1>&2
  SH2_FB_GPU_LIB=""
fi
if [ "$FPS_N" != "" ]; then
         MAXH=8192
       else
         case ${MIMECROFT_DRAW:-blocks} in
           pixels) MAXH=1024 ;;
           *)      MAXH=8192 ;;
         esac
       fi
       if [ "$FBW" -gt 8192 ] || [ "$FBH" -gt "$MAXH" ]; then
         echo "play.sh: --size W<=8192 and H<=$MAXH (${MIMECROFT_DRAW:-blocks} path)" 1>&2; exit 2
       fi ;;
  *) echo "play.sh: --size wants WxH (e.g. 800x600)" 1>&2; exit 2 ;;
esac

if [ "$CPU_ONLY" = "1" ]; then
  export SH2_FB_CPU_ONLY=1
fi
# --gpu overrides the GPU device selection (see the device log in
# /tmp/sh2-fb-gpu.log). Accepted values: intel | nvidia | amd |
# <vendor:device> (e.g. 10de:1e91) | a name substring. An invalid
# override warns and falls back to the surface-aware choice.
if [ -n "${GPU_OVERRIDE:-}" ]; then
  export SH2_FB_GPU_DEVICE="$GPU_OVERRIDE"
fi

# ── game build: content-addressed skip, release-first transpiler ─────────
#
# Whether $GAME_BIN must be retranspiled is decided ONLY from the exact
# inputs, never from mtimes (a bare `touch` used to force a 5–8 minute
# retranspile) and never from CARGO_PKG_VERSION (debug and release dev
# builds share it). The key is a SHA-256 over a record containing:
#
#   1. the bytes of MIMEcroft_fb.sh                       (script content)
#   2. the bytes of the ACTUAL bash-O4 binary used        (transpiler
#      identity: this covers the renderer code, the embedded runtime
#      device sources via devices::content_digest, the compiled-in
#      PIPELINE_REV, the debug/release profile and the target triple)
#   3. the runtime sources cc links FROM THE SOURCE TREE at transpile
#      time — sh2perl/runtime/**/*.{c,h} and runtime/lib/*.so, incl.
#      uu_run.c and libcoreutils_ffi.so — which are NOT embedded in the
#      driver and can change without one
#   4. every codegen-affecting environment value (SH2_*, BASH_O4_*, CC,
#      CFLAGS, LDFLAGS, CPPFLAGS, RUSTFLAGS, CARGO_BUILD_TARGET,
#      PLAY_CCFAST; the whole SH2_* namespace is included as a
#      deliberate superset — an extra input only costs a miss, a
#      missing one can ship stale codegen) plus the content of any file
#      named by SH2_PROFILE{,_IN,_WIDE}, and the chosen cc binary
#
# The composite key is stored next to the binary as $GAME_BIN.key (its
# first line), so an old binary is never reused after the transpiler
# changed. The build then runs the transpiler, which has its own
# artifact/exe cache keyed on the same script+env, so a forced rebuild
# of unchanged input is a near-instant exe-cache copy, not a re-render.
#
# Transpiler choice: a release build is used whenever it exists and is
# not older than any transpiler source (it renders several times
# faster than the debug build under load); otherwise the debug build.
# Prepare one with:
#     cargo build --release --offline --bin bash-O4   # in bash-o4/
# or force a specific binary with PLAY_DRIVER=/path/to/bash-O4.
DRIVER=""
DRIVER_IS_RELEASE=0
NEED_CARGO=0
KEY_RECORD=""
GAME_KEY=""

# True when any transpiler source file is newer than the candidate binary.
_sources_newer_than() {
  [ -f "$1" ] || return 0
  _hit=$(find "$HERE/src" "$HERE/../otranspilerl/src" "$HERE/../sh2perl/src" \
              "$HERE/Cargo.toml" "$HERE/build.rs" "$HERE/../Cargo.toml" \
              -type f -newer "$1" -print -quit 2>/dev/null)
  [ -n "$_hit" ]
}

# Pick the transpiler: PLAY_DRIVER > fresh release > fresh debug >
# stale debug (with NEED_CARGO set so the caller rebuilds it).
resolve_driver() {
  if [ "${PLAY_DRIVER:-}" != "" ]; then
    DRIVER=$PLAY_DRIVER
    DRIVER_IS_RELEASE=0
    NEED_CARGO=0
    case $DRIVER in *release*) DRIVER_IS_RELEASE=1 ;; esac
    [ -x "$DRIVER" ] || { echo "play.sh: PLAY_DRIVER=$DRIVER is not executable" 1>&2; return 1; }
    return 0
  fi
  _rel="$HERE/target/release/bash-O4"
  _dbg="$HERE/target/debug/bash-O4"
  if [ -x "$_rel" ] && ! _sources_newer_than "$_rel"; then
    DRIVER=$_rel; DRIVER_IS_RELEASE=1; NEED_CARGO=0
  elif [ -x "$_dbg" ] && ! _sources_newer_than "$_dbg"; then
    DRIVER=$_dbg; DRIVER_IS_RELEASE=0; NEED_CARGO=0
  else
    DRIVER=$_dbg; DRIVER_IS_RELEASE=0; NEED_CARGO=1
  fi
}

_hash() { command sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }

# SHA-256 of the transpiler binary, with a memo sidecar keyed on
# (size, mtime, ctime). The IDENTITY is still the content hash — the memo
# only avoids re-reading a 146 MB debug binary on every launch (measured
# 16 s under IO pressure vs 1.5 s for the release build). `touch` changes
# the stat key and re-hashes, yielding the SAME hash, so it does not force
# a retranspile; any real rebuild changes the hash.
_driver_identity() {
  _dp=$1
  _st=$(stat -c '%s:%Y:%Z' "$_dp" 2>/dev/null || echo none)
  _side="$HERE/target/.bash-O4-identity"
  if [ -f "$_side" ]; then
    _cached=$(awk -F'\t' -v p="$_dp" -v s="$_st" \
                   '$1==p && $2==s {print $3; exit}' "$_side" 2>/dev/null)
    if [ "${_cached:-}" != "" ]; then
      echo "$_cached"
      return 0
    fi
  fi
  _sha=$(_hash "$_dp")
  _tmp="$_side.tmp.$$"
  { command grep -v -F "$_dp	" "$_side" 2>/dev/null
    printf '%s\t%s\t%s\n' "$_dp" "$_st" "$_sha"
  } > "$_tmp" 2>/dev/null && mv -f "$_tmp" "$_side"
  echo "$_sha"
}

# Codegen-affecting env, sorted for stability. The SH2_* namespace is
# taken wholesale on purpose (see the header comment).
_codegen_env() {
  env | LC_ALL=C sort | awk -F= '
    $1 ~ /^(SH2_|BASH_O4_)/ ||
    $1 ~ /^(CC|CFLAGS|CPPFLAGS|LDFLAGS|RUSTFLAGS|CARGO_BUILD_TARGET|PLAY_CCFAST)$/ { print }'
}

# Compute the composite key into $GAME_KEY; the full record is left in
# $KEY_RECORD so the caller can store it next to the binary. Always
# (re)derives from the current driver selection. Sets globals on purpose:
# `k=$(game_key)` would run it in a subshell and lose $KEY_RECORD.
game_key() {
  _cc=${BASH_O4_CC:-cc}
  _ccpath=$(command -v "$_cc" 2>/dev/null || true)
  KEY_RECORD=$(mktemp "${TMPDIR:-/tmp}/mimecroft-key.XXXXXX")
  {
    echo "play-build-key v1"
    echo "driver-size=$(stat -c %s "$DRIVER" 2>/dev/null || echo none)"
    echo "driver-sha=$(_driver_identity "$DRIVER")"
    echo "target=${CARGO_BUILD_TARGET:-host}"
    echo "play-ccfast=${PLAY_CCFAST:-1}"
    [ -n "$_ccpath" ] && echo "cc-sha=$(_hash "$_ccpath")"
    echo "src-sha=$(_hash "$GAME_SRC")"
    find "$HERE/../sh2perl/runtime" -maxdepth 2 -type f \
         \( -name '*.h' -o -name 'uu_run.c' -o -name 'libcoreutils_ffi.so' \) -print 2>/dev/null \
      | LC_ALL=C sort | while read -r f; do
          _rtrel=${f#*/sh2perl/runtime/}
          echo "rt=$_rtrel:$(_hash "$f")"
        done
    # GPU host library (libbash_o4.so) — its device selection code
    # changes without changing the transpiler binary.
    for _lb in "$HERE/target/debug/libbash_o4.so" "$HERE/target/release/libbash_o4.so"; do
      [ -f "$_lb" ] && echo "libbash_o4=$(_hash "$_lb")"
    done
    for _pv in "${SH2_PROFILE_IN:-}" "${SH2_PROFILE:-}" "${SH2_PROFILE_WIDE:-}"; do
      [ "$_pv" != "" ] && [ -f "$_pv" ] && echo "profile-sha=$(_hash "$_pv")"
    done
    if [ "${BASH_O4_FBDEV_DIR:-}" != "" ] && [ -d "${BASH_O4_FBDEV_DIR:-}" ]; then
      find "$BASH_O4_FBDEV_DIR" -maxdepth 1 -type f \
           \( -name '*.c' -o -name '*.h' \) -print 2>/dev/null \
        | LC_ALL=C sort | while read -r f; do
            echo "fbdev-override=$(_hash "$f")"
          done
    fi
    _codegen_env
  } > "$KEY_RECORD"
  GAME_KEY=$(_hash "$KEY_RECORD")
}

game_key_matches() {
  [ -x "$GAME_BIN" ] && [ -f "$GAME_BIN.key" ] || return 1
  game_key
  _have=$(sed -n '1p' "$GAME_BIN.key" 2>/dev/null)
  rm -f "$KEY_RECORD"
  [ "$GAME_KEY" = "$_have" ]
}

# Run one long build step with a live status line on stderr, so a
# multi-minute transpile does not look hung: a spinner, the elapsed
# seconds, and the transpiler's latest `--verbose` stage (e.g. "cache
# miss", "AOT via cc", "exe cache hit"). The full stderr is kept and
# replayed if the step fails. On a non-tty (or PLAY_PROGRESS=0) it only
# prints the start and finish lines, so logs stay clean.
_run_with_progress() {
  _label=$1
  shift
  _t0=$(date +%s)
  if [ "${PLAY_PROGRESS:-1}" = "0" ] || [ ! -t 2 ]; then
    echo "play.sh: $_label…" 1>&2
    "$@"
    _rc=$?
    _el=$(( $(date +%s) - _t0 ))
    if [ "$_rc" -eq 0 ]; then
      echo "play.sh: $_label: done in ${_el}s" 1>&2
    else
      echo "play.sh: $_label: failed after ${_el}s (exit $_rc)" 1>&2
    fi
    return "$_rc"
  fi
  _log=$(mktemp "${TMPDIR:-/tmp}/play-progress.XXXXXX") || {
    echo "play.sh: $_label…" 1>&2
    "$@"
    return $?
  }
  "$@" 2>"$_log" &
  _pid=$!
  _spin=0
  while kill -0 "$_pid" 2>/dev/null; do
    sleep 1
    _el=$(( $(date +%s) - _t0 ))
    _stage=$(tail -n 4 "$_log" 2>/dev/null | sed -n 's/^bash-O4: //p' | tail -n 1 | cut -c1-90)
    case $((_spin % 4)) in
      0) _mark='|' ;;
      1) _mark='/' ;;
      2) _mark='-' ;;
      3) _mark='\' ;;
    esac
    _spin=$((_spin + 1))
    if [ "$_stage" = "" ]; then
      printf '\rplay.sh: %s %s %ss\033[K' "$_label" "$_mark" "$_el" 1>&2
    else
      printf '\rplay.sh: %s %s %ss — %s\033[K' "$_label" "$_mark" "$_el" "$_stage" 1>&2
    fi
  done
  wait "$_pid"
  _rc=$?
  _el=$(( $(date +%s) - _t0 ))
  if [ "$_rc" -eq 0 ]; then
    printf '\rplay.sh: %s done in %ss\033[K\n' "$_label" "$_el" 1>&2
    rm -f "$_log"
  else
    printf '\rplay.sh: %s failed after %ss\033[K\n' "$_label" "$_el" 1>&2
    sed 's/^/play.sh:   /' "$_log" 1>&2
    rm -f "$_log"
  fi
  return "$_rc"
}

# Compile and install $GAME_BIN; $1 is the reason shown to the user.
build_game() {
  echo "play.sh: building the game ($1)…"
  resolve_driver || return 1
  if [ "$NEED_CARGO" = "1" ]; then
    echo "play.sh: rebuilding the transpiler (sources are newer than $DRIVER)…"
    (cd "$HERE" && cargo build --offline --bin bash-O4) || {
      echo "play.sh: driver build failed" 1>&2
      return 1
    }
    DRIVER="$HERE/target/debug/bash-O4"
    DRIVER_IS_RELEASE=0
  fi
  echo "play.sh: transpiler: $DRIVER$([ "$DRIVER_IS_RELEASE" = "1" ] && echo ' (release)')"
  # The PLAYER's build is one-shot, so it is worth a real compiler: tcc
  # leaves the rasterizer at -O0, where MIMEcroft burns 43 ms of CPU per
  # frame at 320x240; `cc -O2` costs ~16 s once and brings that to 31 ms
  # (~28%, measured interleaved on the same generated C). The DRIVER
  # above still builds with tcc, and the corpus path never sees these
  # variables, so one-shot cells keep paying milliseconds.
  # PLAY_CCFAST=0 (or setting BASH_O4_CC/BASH_O4_CFLAGS yourself) opts out.
  # `--verbose` gives the status line its stage names; it only writes
  # stderr and does not enter the build key.
  if [ "${PLAY_PROGRESS:-1}" != "0" ] && [ -t 2 ]; then
    set -- --verbose -o "$GAME_BIN" "$GAME_SRC"
  else
    set -- -o "$GAME_BIN" "$GAME_SRC"
  fi
  if [ "${PLAY_CCFAST:-1}" = "1" ] && [ "${BASH_O4_CC:-}" = "" ] && command -v cc >/dev/null 2>&1; then
    _run_with_progress "transpiling the game" \
      env BASH_O4_CC=cc BASH_O4_CFLAGS="${BASH_O4_CFLAGS:--O2 -fno-strict-aliasing -march=native}" \
          BASH_O4_SH2PERL="$HERE/../sh2perl" SH2_PROGRESS=1 \
      "$DRIVER" "$@" || {
      echo "play.sh: game build failed" 1>&2
      return 1
    }
  else
    _run_with_progress "transpiling the game" env SH2_PROGRESS=1 "$DRIVER" "$@" || {
      echo "play.sh: game build failed" 1>&2
      return 1
    }
  fi
  game_key
  _ktmp="$GAME_BIN.key.tmp.$$"
  { echo "$GAME_KEY"; command grep -v '^play-build-key v1$' "$KEY_RECORD"; } > "$_ktmp" \
    && mv -f "$_ktmp" "$GAME_BIN.key"
  rm -f "$KEY_RECORD"
}

# Honour $BUILD_MODE (auto = content-key skip, force = always rebuild,
# skip = never rebuild).
ensure_game_binary() {
  case $BUILD_MODE in
    skip)
      [ -x "$GAME_BIN" ] || {
        echo "play.sh: no game binary — run with --build" 1>&2
        return 1
      }
      ;;
    force)
      build_game forced || return 1
      ;;
    *)
      resolve_driver || return 1
      if [ "$NEED_CARGO" = "0" ] && game_key_matches; then
        :
      else
        build_game auto || return 1
      fi
      ;;
  esac
  [ -x "$GAME_BIN" ] || {
    echo "play.sh: no game binary — run with --build" 1>&2
    return 1
  }
}

# The fps measurement runs the ACTUAL TRANSPILED GAME binary (the C program
# compiled from MIMEcroft_fb.sh), not a separate proof scene. It is resolved
# HERE — before the native-window switch and the DISPLAY checks — because it
# is entirely offscreen: no window, no $DISPLAY. Every frame is forced to
# render (MIMECROFT_FORCE_ANIM=1) and the game reports its wall-clock loop
# time after the render + GPU readback/present chain for that frame.
if [ "$FPS_N" != "" ]; then
  case $FPS_N in
    ''|*[!0-9]*) echo "play.sh: --fps wants a positive whole frame count" 1>&2; exit 2 ;;
  esac
  if [ "$FPS_N" -le 0 ]; then
    echo "play.sh: --fps wants a positive whole frame count" 1>&2; exit 2
  fi
  # Build/prepare the transpiled game binary exactly as the normal path does.
  ensure_game_binary || exit 1
  # Prefer the GPU host library, exactly like the interactive path: pick the
  # newer of release/debug so a freshly rebuilt lib (with WSI symbols) wins
  # over a stale one.
  FPS_GPU_LIB=""
  _rel="$HERE/target/release/libbash_o4.so"
  _dbg="$HERE/target/debug/libbash_o4.so"
  if [ -f "$_rel" ]; then FPS_GPU_LIB="$_rel"
  elif [ -f "$_dbg" ]; then FPS_GPU_LIB="$_dbg"
  fi
  FPS_KEYS=$(mktemp /tmp/mimecroft-fps-keys.XXXXXX)
  : > "$FPS_KEYS"
  FPS_LOG=$(mktemp /tmp/mimecroft-fps-log.XXXXXX)
  if [ "$FPS_LIVE" = "1" ]; then
    echo "play.sh: transpiled game fps measurement (${FPS_N} frames, ${FBW}x${FBH}, windowed/native, DISPLAY=${DISPLAY:-<none>})" 1>&2
    env \
      FB0_DEV=/dev/null \
      FB0_GEOM="${FBW}x${FBH}" \
      MIMECROFT_DRAW=blocks \
      MIMECROFT_NATIVE=1 \
      MIMECROFT_KEYS="$FPS_KEYS" \
      MIMECROFT_FORCE_ANIM=1 \
      MIMECROFT_REPORT_FPS=1 \
      MIMECROFT_DEMO_FRAMES="$FPS_N" \
      MIMECROFT_EXAMPLES="$HERE/examples" \
      SH2_FB_GPU=1 \
      SH2_FB_GPU_LIB="${SH2_FB_GPU_LIB:-$FPS_GPU_LIB}" \
      SH2_FB_WSI="${SH2_FB_WSI:-1}" \
      MIMECROFT_MUSIC=0 \
      "$GAME_BIN" --demo --view "${FBW}x${FBH}" >"$FPS_LOG" 2>&1
  else
    echo "play.sh: transpiled game fps measurement (${FPS_N} frames, ${FBW}x${FBH}, offscreen)" 1>&2
    env -u DISPLAY \
      FB0_DEV=/dev/null \
      MIMECROFT_DRAW=blocks \
      MIMECROFT_NATIVE=0 \
      MIMECROFT_KEYS="$FPS_KEYS" \
      MIMECROFT_FORCE_ANIM=1 \
      MIMECROFT_REPORT_FPS=1 \
      MIMECROFT_DEMO_FRAMES="$FPS_N" \
      SH2_FB_GPU=1 \
      SH2_FB_GPU_LIB="${SH2_FB_GPU_LIB:-$FPS_GPU_LIB}" \
      MIMECROFT_MUSIC=0 \
      "$GAME_BIN" --demo --view "${FBW}x${FBH}" >"$FPS_LOG" 2>&1
  fi
  FP_EXIT=$?
  cat "$FPS_LOG" >&2
  if [ "$FP_EXIT" -ne 0 ]; then
    echo "play.sh: game fps run failed (exit $FP_EXIT)" 1>&2
    rm -f "$FPS_KEYS" "$FPS_LOG"
    exit "$FP_EXIT"
  fi
  FPS_REPORT=$(awk '
    /^#stats: frames=/ {
      for (i = 1; i <= NF; i++) {
        if ($i ~ /^frames=/)    { split($i, a, "="); fr = a[2] + 0 }
        if ($i ~ /^presented=/) { split($i, a, "="); pr = a[2] + 0 }
        if ($i ~ /^time=/)      { split($i, a, "="); tm = a[2] + 0 }
      }
    }
    END {
      if (pr > 0 && tm > 0) printf "%.1f %d %d %d\n", pr * 1000.0 / tm, fr, pr, tm
      else if (fr > 0 && tm > 0) printf "%.1f %d %d %d\n", fr * 1000.0 / tm, fr, pr, tm
      else exit 1
    }' "$FPS_LOG")
  if [ "$?" -ne 0 ] || [ "$FPS_REPORT" = "" ]; then
    echo "play.sh: could not read the game's #stats line" 1>&2
    rm -f "$FPS_KEYS" "$FPS_LOG"
    exit 1
  fi
  set -- $FPS_REPORT
  INGAME_FPS=$(sed -n 's/^INGAME_FPS=//p' "$FPS_LOG" | tail -1)
  if [ "${INGAME_FPS:-}" != "" ]; then
    echo "fps: $1 @ ${FBW}x${FBH} ($3 presented frames, $4 ms wall-clock, in-game fps: $INGAME_FPS, transpiled $GAME_SRC -> $GAME_BIN)"
  else
    echo "fps: $1 @ ${FBW}x${FBH} ($3 presented frames, $4 ms wall-clock, transpiled $GAME_SRC -> $GAME_BIN)"
  fi
  rm -f "$FPS_KEYS" "$FPS_LOG"
  exit 0
fi

# THE VIEWER CANNOT SHOW A BLOCKS-MODE FRAME, so do not open one. In blocks
# mode the 3D world is rasterized into the C surface and never written to the
# frame file (see the long note where the viewer used to start), so
# `./play.sh --size 1280x720` used to open a scale-2 2560x1440 window that was
# black for the whole run — a blank window larger than the screen, reported as
# "huge and blank". The native fbwin window is the display that works, so make
# it the default for blocks mode; --no-viewer (headless) and
# Default the interactive player to the blocks/GPU device path:
# the pixels row-string path is the reference renderer but is too
# slow for a live play run (full per-pixel bash rasterizer). An
# explicit MIMECROFT_DRAW=pixels is still honoured.
if [ "${MIMECROFT_DRAW+x}" = "x" ]; then :; else export MIMECROFT_DRAW=blocks; fi

# MIMECROFT_DRAW=pixels (the row-string path that DOES write the file) keep
# their behaviour, and --native says it explicitly.
if [ "$NATIVE" -eq 0 ] && [ "$NO_VIEW" -eq 0 ] && \
   [ "${MIMECROFT_DRAW:-pixels}" != "pixels" ] && [ "${DISPLAY:-}" != "" ]; then
  NATIVE=1
  echo "play.sh: blocks mode: using the native window (the viewer is the pixels-mode fallback)" 1>&2
  echo "play.sh: (pass --no-viewer for a headless run, or MIMECROFT_DRAW=pixels for the viewer)" 1>&2
fi

# python viewer deps (fail fast with a useful message, not a traceback).
# --native and --no-viewer never start the viewer, so they never need PIL
# or python-xlib — and demanding them would be a lie about what runs.
if [ "$NATIVE" -eq 0 ] && [ "$NO_VIEW" -eq 0 ] && ! python3 -c "import Xlib, PIL" 2>/dev/null; then
  echo "play.sh: need python3 with python3-xlib + pillow:" 1>&2
  echo "  apt install python3-xlib python3-pil   (or pip install pillow python-xlib)" 1>&2
  exit 2
fi
if [ "${DISPLAY:-}" = "" ]; then
  echo "play.sh: no X display (\$DISPLAY is empty) — the window needs one" 1>&2
  exit 2
fi

# Build the game binary unless skipped. The decision is content-addressed
# (see ensure_game_binary near the top): the script's bytes + the
# transpiler binary's bytes + the linked runtime sources + every
# codegen env go into $GAME_BIN.key, so `touch` or an unrelated tree
# edit no longer forces a multi-minute retranspile, while a rebuilt
# transpiler always does.
ensure_game_binary || exit 1

# The game's blocks mode (now the default draw mode) hands its world to the
# GPU host in libbash_o4.so — the library this script just built next to the
# driver. Point the runtime at it so the window gets the device path; with
# no library or no Vulkan device the game refuses once and draws on the CPU.
#
# PREFER THE OPTIMIZED HOST. The per-frame work on this side is not just
# Vulkan calls: the readback converts the whole surface (mirror + channel
# swap) every frame, and in an unoptimized build that pass alone measured
# 5.7 ms/frame at 720p against 0.5-0.6 ms optimized (same code, `cargo
# build --release --lib`). A release library is therefore preferred when
# one has been built; the debug one still works and is the zero-setup
# default.
# Keep an explicit SH2_FB_GPU_LIB (caller override); otherwise prefer
# the release lib when one exists (the debug one only if not).
if [ "${SH2_FB_GPU_LIB:-}" = "" ]; then
  _rel="$HERE/target/release/libbash_o4.so"
  _dbg="$HERE/target/debug/libbash_o4.so"
  if [ -f "$_rel" ]; then SH2_FB_GPU_LIB="$_rel"
  elif [ -f "$_dbg" ]; then SH2_FB_GPU_LIB="$_dbg"
  fi
fi
if [ "${SH2_FB_GPU_LIB:-}" != "" ]; then
  export SH2_FB_GPU_LIB
  # The runtime decides whether to open the device from the environment at
  # init, so the request has to come from here (the transpiled program's
  # `export` assigns its own variable store, not the process environment).
  # --cpu-only or SH2_FB_GPU=0 in the caller's environment still wins.
  if [ "${SH2_FB_GPU:-}" = "" ] && [ "${SH2_FB_CPU_ONLY:-}" = "" ]; then
    SH2_FB_GPU=1
    export SH2_FB_GPU
  fi
fi

# FAST MODE IS THE DEFAULT for an interactive run: GPU-HUD records + WSI
# swapchain present (validated byte-identical to the CPU HUD, conformance
# 230/230). Override with SH2_FB_GPU_HUD=0 / SH2_FB_WSI=0 for the old path.
# Music is on by default too; --no-music / MIMECROFT_MUSIC=0 disables it.
# Benchmarks (--fps / --fps-live) never start the music engine.
if [ "${FPS_N:-}" = "" ]; then
  if [ "${SH2_FB_GPU_HUD:-}" = "" ]; then SH2_FB_GPU_HUD=1; export SH2_FB_GPU_HUD; fi
  if [ "${SH2_FB_WSI:-}" = "" ]; then SH2_FB_WSI=1; export SH2_FB_WSI; fi
  if [ "${MIMECROFT_MUSIC:-}" = "" ]; then MIMECROFT_MUSIC=1; export MIMECROFT_MUSIC; fi
fi

# The frame sink. Native mode has NO frame file at all: the surface stays
# in RAM and fbwin blits it. FB0_DEV=/dev/null is the explicit "no device
# node" marker — fb_try_dev opens it, the FBIOGET ioctl fails, and fb_open
# falls back to the RAM surface. It has to be set: leaving FB0_DEV unset
# makes fb_open adopt the REAL /dev/fb0 when the box has one (this one
# does), which would draw to the console and give the window nothing.
# The key file exists in every mode: it is the queue the window's keys are
# routed through, and an empty one costs nothing per frame.
FB=$(mktemp /tmp/mimecroft-play-fb0.XXXXXX.bin)
# A caller that set MIMECROFT_KEYS owns that queue and drives it (the bench
# harness feeds movement through it); otherwise this run mints its own and
# removes it on exit. Either way the game sees one queue file.
KEYS_OWN=0
if [ "${MIMECROFT_KEYS:-}" != "" ]; then
  KEYS=$MIMECROFT_KEYS
else
  KEYS=$(mktemp /tmp/mimecroft-play-keys.XXXXXX)
  KEYS_OWN=1
fi
VIEW_LOG=$(mktemp /tmp/mimecroft-play-view.XXXXXX.log)
[ -s "$VIEW_LOG" ] || :
if [ "$NATIVE" -eq 0 ]; then
  python3 -c "open('$FB','wb').write(bytes($FBW*$FBH*4))"
  GAME_FB="$FB"
else
  GAME_FB=/dev/null
fi

cleanup() {
  echo ""
  echo "play.sh: stopping…"
  [ "${VIEW_PID:-}" != "" ] && kill "$VIEW_PID" 2>/dev/null
  [ "${GAME_PID:-}" != "" ] && kill "$GAME_PID" 2>/dev/null
  wait 2>/dev/null
  # never rm the device marker: /dev/null is not ours to delete
  if [ "$NATIVE" -eq 0 ]; then rm -f "$FB"; fi
  if [ "$KEYS_OWN" -eq 1 ]; then rm -f "$KEYS"; fi
  rm -f "$VIEW_LOG"
  echo "play.sh: done."
}
trap cleanup INT TERM EXIT

if [ "$NATIVE" -eq 0 ] && [ "$NO_VIEW" -eq 0 ]; then
  echo "play.sh: viewer log: $VIEW_LOG"
  # Viewer path (pixels mode, or blocks/tris when no DISPLAY was set):
  # rb_present now writes the composited C surface to RFB_PATH with
  # fb_capture in every mode (MIMEcroft_fb.sh rb_present), so the frame
  # file the viewer watches carries the world AND the HUD. Before that
  # change the pixels path wrote world-only RFB_ROWS and blocks mode
  # wrote nothing, so the viewer showed no HUD.
  if [ "${MIMECROFT_DRAW:-pixels}" != "pixels" ]; then
    echo "play.sh: note: blocks mode writes the composited frame file" 1>&2
    echo "play.sh:       (fb_capture in rb_present); the viewer shows the HUD." 1>&2
    echo "play.sh:       (native is the blocks-mode default only when DISPLAY is set)" 1>&2
  fi
  FB0_DEV="$FB" MIMECROFT_KEYS="$KEYS" \
    python3 -u "$VIEWER" --fb "$FB" --keys "$KEYS" --scale "$SCALE" \
    --size "${FBW}x${FBH}" >"$VIEW_LOG" 2>&1 &
  VIEW_PID=$!

  # wait for the window to appear (fail fast if the viewer died).
  # xdotool is a nicety, not a requirement: without it, wait on the
  # viewer's "keys ->" ready line instead.
  i=0
  while [ "$i" -lt 100 ]; do
    if ! kill -0 "$VIEW_PID" 2>/dev/null; then
      echo "play.sh: viewer died — see $VIEW_LOG:" 1>&2
      tail -n 10 "$VIEW_LOG" 1>&2
      exit 1
    fi
    if command -v xdotool >/dev/null 2>&1; then
      if xdotool search --name "MIMEcroft (fb0 viewer)" >/dev/null 2>&1; then
        break
      fi
    elif command grep -q "keys ->" "$VIEW_LOG" 2>/dev/null; then
      break
    fi
    sleep 0.1
    i=$((i + 1))
  done
  tail -n 2 "$VIEW_LOG"

  # Keys only reach the game when its window has X focus — typing in the
  # terminal never forwards (the viewer only sees KeyPress events on its
  # own window). Raise + focus the window now so the first keypress lands;
  # if focus is lost later, click the window (the viewer logs every key it
  # forwards as `fbview: key [x]`, so the log tells focus apart from a
  # stuck game).
  if command -v xdotool >/dev/null 2>&1; then
    WIN_ID=""
    for w in $(xdotool search --name "." 2>/dev/null); do
      n=$(xdotool getwindowname "$w" 2>/dev/null)
      if [ "$n" = "MIMEcroft (fb0 viewer)" ]; then
        WIN_ID="$w"
        break
      fi
    done
    if [ -n "$WIN_ID" ]; then
      # windowactivate only sends a synthetic _NET_ACTIVE_WINDOW
      # message, which jwm3 does not service; windowfocus is a direct
      # XSetInputFocus and works regardless of the WM.
      xdotool windowfocus "$WIN_ID" 2>/dev/null || true
    fi
  fi
fi

echo "play.sh: starting the game — CLICK THE GAME WINDOW first, then keys go to the game."
echo "play.sh: menu keys: arrows/WASD change settings · SPACE (not Enter) starts · q quits."
if [ "$GAME_MEM_MIB" -gt 0 ]; then
  echo "play.sh: game memory capped at ${GAME_MEM_MIB} MiB (--mem 0 disables)."
  # ulimit -v is a per-process address-space cap, applied in a subshell
  # so it cannot affect this script or the viewer. The cap makes any
  # future runaway allocation fail loudly (the game's checked allocation
  # helpers exit) instead of growing until the box wedges.
  (
    ulimit -v $((GAME_MEM_MIB * 1024)) 2>/dev/null || {
      echo "play.sh: warning: ulimit -v unavailable; running uncapped" 1>&2
    }
    if [ "$REPORT_FPS" = "1" ]; then export MIMECROFT_REPORT_FPS=1; fi
  exec env FB0_DEV="$GAME_FB" MIMECROFT_NATIVE="$NATIVE" MIMECROFT_KEYS="$KEYS" FB0_GEOM="$GEOM" MIMECROFT_EXAMPLES="$HERE/examples" "$GAME_BIN" "$@"
  ) &
else
  if [ "$REPORT_FPS" = "1" ]; then export MIMECROFT_REPORT_FPS=1; fi
  FB0_DEV="$GAME_FB" MIMECROFT_NATIVE="$NATIVE" MIMECROFT_KEYS="$KEYS" FB0_GEOM="$GEOM" MIMECROFT_EXAMPLES="$HERE/examples" "$GAME_BIN" "$@" &
fi
GAME_PID=$!

# Native mode: the window belongs to the GAME (title "MIMEcroft (fb0)"), and
# it exists only once setup_webgl has run — a few seconds in. Wait for it
# and focus it, or the first keypress goes nowhere.
if [ "$NATIVE" -eq 1 ] && command -v xdotool >/dev/null 2>&1; then
  i=0
  while [ "$i" -lt 200 ]; do
    WIN_ID=""
    for w in $(xdotool search --name "." 2>/dev/null); do
      n=$(xdotool getwindowname "$w" 2>/dev/null)
      if [ "$n" = "MIMEcroft (fb0)" ]; then
        WIN_ID="$w"
        break
      fi
    done
    if [ -n "$WIN_ID" ]; then
      # windowactivate only sends a synthetic _NET_ACTIVE_WINDOW
      # message, which jwm3 does not service. windowfocus is a direct
      # XSetInputFocus and works regardless of the WM.
      xdotool windowfocus "$WIN_ID" 2>/dev/null || true
      break
    fi
    if ! kill -0 "$GAME_PID" 2>/dev/null; then break; fi
    sleep 0.1
    i=$((i + 1))
  done
  if [ "${WIN_ID:-}" = "" ]; then
    echo "play.sh: no native window appeared (is DISPLAY reachable?)" 1>&2
  else
    echo "play.sh: native window $WIN_ID focused — type in the game window."
  fi
fi

# stay until the game exits (quit from the window/terminal); the viewer
# follows via the trap. Forward nothing — Ctrl-C hits the trap too.
wait "$GAME_PID"
GAME_RC=$?
if [ "$GAME_RC" -eq 127 ] && [ "$GAME_MEM_MIB" -gt 0 ]; then
  echo "play.sh: game exited 127 after hitting its ${GAME_MEM_MIB} MiB cap." 1>&2
  echo "play.sh: the per-export heap leak that used to trip this cap is fixed" 1>&2
  echo "play.sh: (sh2perl d6ea96f31, verified flat) — so this is something new." 1>&2
  echo "play.sh: Re-launch with a larger --mem (or --mem 0 to run uncapped)" 1>&2
  echo "play.sh: to confirm, and file the growth shape." 1>&2
else
  echo "play.sh: game exited ($GAME_RC)."
fi
trap - INT TERM EXIT
cleanup
