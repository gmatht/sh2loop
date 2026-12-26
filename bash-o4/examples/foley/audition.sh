#!/usr/bin/env bash
# audition.sh — generate and play every surface for the foley generators.
#
#   ./audition.sh [steps|slide|variants|all] [--no-play] [--crawl] [--loop]
#
#   steps     one 4-step walk per surface (wood concrete gravel metal grass)
#   slide     one 2 s drag per surface
#   variants  SPLIT=1 footsteps: one .wav per step (game random-variant use)
#   all       steps + slide
#
# Files land in $FOLEY_DIR (default /tmp/opencode/foley). Playback uses the
# first available of aplay/paplay/pw-play/ffplay; --no-play only generates.
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
WHAT=${1:-all}
shift $(( $# > 0 ? 1 : 0 )) || true
PLAY=1; CRAWL=0; LOOP=0
for a in "$@"; do
  case $a in
    --no-play) PLAY=0 ;;
    --crawl)   CRAWL=1 ;;
    --loop)    LOOP=1 ;;
    *) echo "unknown option: $a" >&2; exit 2 ;;
  esac
done

OUTDIR=${FOLEY_DIR:-/tmp/opencode/foley}
mkdir -p "$OUTDIR" || exit 2
SEED=${FOLEY_SEED:-666}
SURFACES="wood concrete gravel metal grass"

player() {
  # Prefer the session mixer (respects the user's default sink); aplay talks
  # raw ALSA and can pick the wrong device (e.g. HDMI) on a PipeWire box.
  for p in pw-play paplay aplay; do
    command -v "$p" >/dev/null 2>&1 && { echo "$p"; return; }
  done
  command -v ffplay >/dev/null 2>&1 && { echo ffplay; return; }
  echo ""
}
PLAYER=$(player)

play_file() {
  [ "$PLAY" = "1" ] || return 0
  [ -n "$PLAYER" ] || { echo "   (no audio player found; file: $1)"; return 0; }
  case $PLAYER in
    aplay)   aplay -q "$1" ;;
    paplay)  paplay "$1" ;;
    pw-play) pw-play "$1" ;;
    ffplay)  ffplay -nodisp -autoexit -loglevel quiet "$1" ;;
  esac
}

run_steps() {
  local surf=$1 out="$OUTDIR/steps_${SEED}_${1}.wav"
  OUT="$out" "$HERE/steps.sh" "$SEED" "$surf" 4 >/dev/null || return 1
  printf '%-10s %s\n' "$surf" "$out"
  play_file "$out"
}

run_slide() {
  local surf=$1 out="$OUTDIR/slide_${SEED}_${1}.wav"
  CRAWL=$CRAWL LOOP=$LOOP OUT="$out" "$HERE/slide.sh" "$SEED" "$surf" 2 >/dev/null || return 1
  printf '%-10s %s\n' "$surf" "$out"
  play_file "$out"
}

run_variants() {
  local out="$OUTDIR/steps_variants_${SEED}.wav"
  SPLIT=1 OUT="$out" "$HERE/steps.sh" "$SEED" wood 4 >/dev/null || return 1
  echo "variants: ${out%.wav}_NN.wav"
  local f
  for f in "${out%.wav}"_*.wav; do
    printf '  %s\n' "$f"
    play_file "$f"
  done
}

case $WHAT in
  steps)    for s in $SURFACES; do run_steps "$s"; done ;;
  slide)    for s in $SURFACES; do run_slide "$s"; done ;;
  variants) run_variants ;;
  all)      for s in $SURFACES; do run_steps "$s"; done
            for s in $SURFACES; do run_slide "$s"; done ;;
  *) echo "usage: $0 [steps|slide|variants|all] [--no-play] [--crawl] [--loop]" >&2; exit 2 ;;
esac

echo
echo "files in $OUTDIR  (seed=$SEED, player=${PLAYER:-none})"
