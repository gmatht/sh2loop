# Foley generators (steps / slide)

Standalone, deterministic procedural foley for MIMEcroft. Dry mono PCM,
**22.05 kHz / 16-bit**, so they drop into the same world as `cavegen`
and can share its reverb sends later.

| file | what |
|---|---|
| `steps.sh` | footfalls: impact, damped mode bank, toe contact, scuff, gravel/metal crackle; L/R alternation, weight/cadence drift |
| `slide.sh` | drag/crawl: stick-slip friction, body rumble, cloth band, Poisson catches, metal squeals; optional crawl rhythm and seamless loop |
| `audition.sh` | generates and plays every surface (or one mode) |

## Quick test (the easy path)

```sh
cd bash-o4/examples/foley

./audition.sh              # play steps + slide for all 5 surfaces
./audition.sh steps        # only footsteps
./audition.sh slide        # only drags
./audition.sh variants     # SPLIT=1: one .wav per footfall (game variants)
./audition.sh all --no-play  # generate only, no audio
./audition.sh slide --crawl --loop   # crawling bed, seamless
```

Files go to `$FOLEY_DIR` (default `/tmp/opencode/foley`), printed as they play.
Playback uses the first available of `aplay`, `paplay`, `pw-play`, `ffplay`.

## Single sounds

```sh
./steps.sh 3 gravel 10          # 10 gravel steps  -> steps_3_gravel.wav
./steps.sh 12 wood 8            # 8 wooden steps   -> steps_12_wood.wav
SPLIT=1 CADENCE=2.1 ./steps.sh 12 wood 8   # variants steps_12_wood_01..08.wav

./slide.sh 9 concrete 6         # 6 s drag         -> slide_9_concrete.wav
LOOP=1 CRAWL=1 ./slide.sh 9 concrete 6     # seamless crawling bed
SPEED=1.6 ./slide.sh 9 metal 4             # faster drag, squealy metal
```

Surfaces: `wood concrete gravel metal grass`.
Env: `GAIN`, `CADENCE` (steps/s), `SPLIT` (steps), `SPEED`, `CRAWL`, `LOOP`.

Deterministic: same seed + surface + params => byte-identical WAV
(verified with `cmp`). Sync map for a step sequence is written next to
the mix as `<name>.times` (unless `SPLIT=1`).

## Integration hook (not wired yet)

The intended game path is trigger, not file playback: bake variants once
(`SPLIT=1`), pick one at random per footfall, and run a `LOOP=1` slide
bed while the crawl state is active. For in-world playback, the natural
addition is two spool commands (`step`, `slide on|off`) whose voices
reuse the existing per-voice reverb sends (steps ~0.4 wet, slides ~0.6).

## Note on the scripts

`awk -v` assignments are placed **before** the program text (the original
snippet had them after `"$RENDER"` / the slide program, which GNU awk
interprets as file operands); the audio content is otherwise unchanged.
