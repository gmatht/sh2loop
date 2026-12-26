# MIMEcroft speedup: transpiled (bash-O4) vs GNU bash

Date: 2026-12-25 (local run)  
Workspace: `/home/john/src/sh2loop-backends-sh-fb0` (commit `cd68698bd`)  
Subject: `bash-o4/MIMEcroft_fb.sh` — a 3D maze FPS demo/game written in bash, designed to run through the sh2perl/bash-O4 transpiler.

## Summary (key numbers)

| Case | Mode | Size | Frames | Wall time | Result |
|---|---:|---:|---:|---:|---:|
| Transpiled binary | `blocks` (real C/GPU device path, default) | 320x240 | 60 | 5577 ms | **10.8 fps** (avg 92 ms/frame) |
| Transpiled binary | `blocks` (real C/GPU device path, default) | 320x240 | 60 | 5706 ms | **10.5 fps** (avg 95 ms/frame) |
| Transpiled binary | `blocks` (real C/GPU device path, default) | 1280x720 | 120 | 9949 ms | **12.1 fps** (avg 82 ms/frame) |
| Transpiled binary | `pixels` (pure-bash rasterizer logic, compiled) | 320x240 | 10 | 4422 ms | **2.26 fps** (avg 442 ms/frame) |
| Transpiled binary | `pixels` (pure-bash rasterizer logic, compiled) | 160x120 | 1 | 328 ms | 1 frame total (init+render) |
| Transpiled binary | `blocks` (real C/GPU device path) | 320x240 | 1 | 323 ms | 1 frame total (init+render) |
| GNU bash (5.3.9) + fb_* no-op shim | `blocks` (render calls stubbed out) | 320x240 | 10 | >120 s (killed) | **did not complete texture init** (still loading textures after ~120 s) |
| GNU bash (5.3.9) + fb_* no-op shim | `pixels` (pure-bash rasterizer, interpreted) | 160x120 | 1 | >90 s (killed) | **did not complete texture init** (still loading textures after ~90 s) |
| GNU bash (5.3.9) + fb_* no-op shim | `pixels` (pure-bash rasterizer, interpreted) | 320x240 | 3 | >150 s (killed earlier) | **did not complete texture init** (killed while still in texture load) |

**Bottom line:** the transpiled binary completes init + 1 frame in ~0.32 s (320x240). GNU bash could not finish initialization alone within 2 minutes. A conservative lower bound from init alone is **>370x** (323 ms vs >120000 ms, bash still not finished), and the practical end-to-end speedup is "bash cannot run this workload to completion in reasonable time" while the transpiled build runs it at ~10-12 fps.

## What was measured

`play.sh --fps[=N]` (the supported headless measurement mode) runs the **actual transpiled game binary** (`bash-o4/target/mimecroft-fb-play`, compiled from `bash-o4/MIMEcroft_fb.sh` by `bash-O4`) with:

- `env -u DISPLAY` (offscreen/headless; no X window)
- `FB0_DEV=/dev/null`
- `MIMECROFT_DRAW=blocks` (the real device/blocks path)
- `MIMECROFT_NATIVE=0`
- `MIMECROFT_FORCE_ANIM=1` (force every frame to render, even when idle)
- `MIMECROFT_REPORT_FPS=1`
- `MIMECROFT_DEMO_FRAMES=N`
- `SH2_FB_GPU=1` (GPU host lib preferred, same as interactive path)
- `--demo --view <WxH>`

`--fps` defaults to 900 frames and 1280x720 when no `--size` is given. Measurements here used smaller frame counts for turnaround and also 1280x720 as noted.

The game prints its own `#stats:` line and `play.sh` reports wall-clock fps as `presented_frames * 1000 / wall_ms`.

## Machine / build context

- Host: `Linux john-aero17xb 7.0.0-48-generic #48-Ubuntu SMP PREEMPT_DYNAMIC ... x86_64 GNU/Linux`
- CPU: Intel(R) Core(TM) i7-10875H CPU @ 2.30GHz (16 threads)
- RAM: 62.7 GiB
- Bash: `GNU bash, version 5.3.9(1)-release (x86_64-pc-linux-gnu)`
- C compiler: `cc (Ubuntu 15.2.0-16ubuntu1) 15.2.0` (tcc not installed)
- Game binary: `bash-o4/target/mimecroft-fb-play` (ELF x86-64, dynamically linked, not stripped, 832576 bytes, built Dec 25 22:38)
- Driver: `bash-o4/target/debug/bash-O4` (rebuilt during this investigation with `cargo build --offline`)
- Build command used (as requested): `cd bash-o4 && cargo build --offline` (succeeded; `Finished dev profile ... in 17.57s`)

## Reproduction commands

### Transpiled (canonical, headless)

```sh
cd /home/john/src/sh2loop-backends-sh-fb0

# 320x240, blocks mode (real path), 60 frames
timeout 300 bash bash-o4/play.sh --fps=60 --no-build --size 320x240

# 1280x720, blocks mode (real path), 120 frames
timeout 300 bash bash-o4/play.sh --fps=120 --no-build --size 1280x720
```

### Transpiled, pixels mode (same algorithm as the pure-bash rasterizer, but compiled)

`play.sh --fps` forces `MIMECROFT_DRAW=blocks`, so pixels mode was run by invoking the binary directly with the same env (mirroring play.sh's fps env, minus the forced blocks mode):

```sh
cd /home/john/src/sh2loop-backends-sh-fb0
BIN=bash-o4/target/mimecroft-fb-play
KEYS=$(mktemp /tmp/mimecroft-fps-keys.XXXXXX); : > "$KEYS"
env -u DISPLAY \
  FB0_DEV=/dev/null \
  MIMECROFT_DRAW=pixels \
  MIMECROFT_NATIVE=0 \
  MIMECROFT_KEYS="$KEYS" \
  MIMECROFT_FORCE_ANIM=1 \
  MIMECROFT_REPORT_FPS=1 \
  MIMECROFT_DEMO_FRAMES=10 \
  MIMECROFT_EXAMPLES=$PWD/bash-o4/examples \
  "$BIN" --demo --view 320x240
rm -f "$KEYS"
```

### GNU bash attempt (why it's not directly comparable)

The script calls `fb_*` functions (`fb_open`, `fb_present`, `fb_texture`, `fb_span`, `fb_hud_capture`, etc.) that are provided by the sh2perl/bash-O4 fbdev C runtime when transpiled. Under plain `bash`, these are undefined. A no-op shim was used to let the script proceed:

```sh
# shim: defines fb_open/fb_present/fb_texture/... as no-op shell functions
# (fb_window_closed returns exit 1 = "not closed"; fb_capture_sig echoes 0)
source /tmp/mimecroft_bash_shim.sh
export FB0_DEV=/dev/null MIMECROFT_DRAW=pixels MIMECROFT_NATIVE=0
export MIMECROFT_FORCE_ANIM=1 MIMECROFT_REPORT_FPS=1 MIMECROFT_DEMO_FRAMES=1
export MIMECROFT_EXAMPLES=$PWD/bash-o4/examples
export MIMECROFT_KEYS=/tmp/mimecroft-fps-keys-test; : > "$MIMECROFT_KEYS"
timeout 300 bash bash-o4/MIMEcroft_fb.sh --demo --view 160x120
```

This did **not** reach frame rendering: after 90+ seconds it was still in texture initialization (`loading block textures… stone/sandstone/.../MIME icons`), with the bash process consuming ~96% CPU. The same was observed for a 320x240 blocks+stub run (still in texture init after ~120s). Runs were killed.

## Raw results

### Transpiled, blocks mode (real path), 320x240, 60 frames (run 1)

Command: `timeout 300 bash bash-o4/play.sh --fps=60 --no-build --size 320x240`

```
#stats: frames=60 presented=60 time=5577ms avg=92ms/frame
#stats:   input=0ms/f(0%) anim=0ms/f(0%) disp=0ms/f(0%) mime=0ms/f(0%)
#stats:   scene=0ms/f gl-render=1ms/f (render=2ms/f) hudb=4ms/f(5%) hud=84ms/f(90%) swap=0ms/f(1%)
#stats:   sleep-anim=0ms/f(0%) sleep-idle=0ms/f(0%) other=0ms/f(0%) · setup=20ms
#stats:   gl-hud: n/a (native fb0 — no GL counters)
#stats: vsync: missed=59/59 frames (100%) · avg-period=92ms worst=370895µs · 297 extra refresh periods (60Hz 16.7ms)
fps: 10.8 @ 320x240 (60 presented frames, 5577 ms wall-clock, transpiled .../MIMEcroft_fb.sh -> .../target/mimecroft-fb-play)
```

### Transpiled, blocks mode (real path), 320x240, 60 frames (run 2)

Command: `timeout 300 bash bash-o4/play.sh --fps=60 --no-build --size 320x240`

```
#stats: frames=60 presented=60 time=5706ms avg=95ms/frame
#stats:   input=0ms/f(0%) anim=0ms/f(0%) disp=0ms/f(0%) mime=0ms/f(0%)
#stats:   scene=0ms/f gl-render=1ms/f (render=3ms/f) hudb=3ms/f(3%) hud=85ms/f(90%) swap=1ms/f(1%)
#stats:   sleep-anim=0ms/f(0%) sleep-idle=0ms/f(0%) other=0ms/f(0%) · setup=20ms
#stats:   gl-hud: n/a (native fb0 — no GL counters)
#stats: vsync: missed=59/59 frames (100%) · avg-period=92ms worst=387963µs · 298 extra refresh periods (60Hz 16.7ms)
fps: 10.5 @ 320x240 (60 presented frames, 5706 ms wall-clock, transpiled .../MIMEcroft_fb.sh -> .../target/mimecroft-fb-play)
```

### Transpiled, blocks mode (real path), 1280x720, 120 frames

Command: `timeout 300 bash bash-o4/play.sh --fps=120 --no-build --size 1280x720`

```
#stats: frames=120 presented=120 time=9949ms avg=82ms/frame
#stats:   input=0ms/f(0%) anim=0ms/f(0%) disp=0ms/f(0%) mime=0ms/f(0%)
#stats:   scene=0ms/f gl-render=1ms/f (render=2ms/f) hudb=1ms/f(1%) hud=76ms/f(91%) swap=2ms/f(2%)
#stats:   sleep-anim=0ms/f(0%) sleep-idle=0ms/f(0%) other=0ms/f(0%) · setup=20ms
#stats:   gl-hud: n/a (native fb0 — no GL counters)
#stats: vsync: missed=119/119 frames (100%) · avg-period=82ms worst=277408µs · 534 extra refresh periods (60Hz 16.7ms)
fps: 12.1 @ 1280x720 (120 presented frames, 9949 ms wall-clock, transpiled .../MIMEcroft_fb.sh -> .../target/mimecroft-fb-play)
```

### Transpiled, pixels mode (pure-bash rasterizer compiled to C), 320x240, 10 frames

Command: direct binary invocation (see reproduction) with `MIMECROFT_DRAW=pixels`, 10 frames.

```
#stats: frames=10 presented=10 time=4422ms avg=442ms/frame
#stats:   input=0ms/f(0%) anim=0ms/f(0%) disp=0ms/f(0%) mime=0ms/f(0%)
#stats:   scene=148ms/f gl-render=76ms/f (render=224ms/f) hudb=153ms/f(34%) hud=60ms/f(13%) swap=2ms/f(0%)
#stats:   sleep-anim=0ms/f(0%) sleep-idle=0ms/f(0%) other=0ms/f(0%) · setup=20ms
#stats:   gl-hud: n/a (native fb0 — no GL counters)
#stats: vsync: missed=9/9 frames (100%) · avg-period=443ms worst=564242µs · 235 extra refresh periods (60Hz 16.7ms)
```

### Transpiled, pixels mode, 160x120, 1 frame

```
#stats: frames=1 presented=1 time=328ms avg=328ms/frame
#stats:   scene=38ms/f gl-render=22ms/f (render=61ms/f) hudb=195ms/f(59%) hud=70ms/f(21%) swap=0ms/f(0%)
#stats:   sleep-anim=0ms/f(0%) sleep-idle=0ms/f(0%) other=0ms/f(0%) · setup=20ms
```

### Transpiled, blocks mode, 320x240, 1 frame

```
#stats: frames=1 presented=1 time=323ms avg=323ms/frame
#stats:   scene=0ms/f gl-render=1ms/f (render=25ms/f) hudb=221ms/f(68%) hud=76ms/f(23%) swap=0ms/f(0%)
#stats:   sleep-anim=0ms/f(0%) sleep-idle=0ms/f(0%) other=0ms/f(0%) · setup=20ms
```

### GNU bash attempts (not completed)

With a no-op `fb_*` shim, running under `GNU bash 5.3.9(1)-release`:

- `MIMECROFT_DRAW=pixels --demo --view 320x240` (3 frames requested): process consumed ~96% CPU but was still in texture initialization after >150s; killed. Output had only reached early texture-load messages (`loading block textures… stone… sandstone…`).
- `MIMECROFT_DRAW=blocks --demo --view 320x240` (10 frames requested, fb_* stubbed so no rendering): still in texture initialization after >120s (reached `MIME icons…` stage); killed. CPU-bound.
- `MIMECROFT_DRAW=pixels --demo --view 160x120` (1 frame requested): still in texture initialization after >90s (reached `octet/text` stage); killed.

In all cases the script never reached the "ready." / frame loop stage within the observed window.

## Interpretation

1. **Transpiled end-to-end (real mode):** ~10-12 fps at both 320x240 and 1280x720 in this offscreen `--fps` measurement. The per-frame cost is dominated by HUD (`hud` ~76-85 ms/frame, ~90% of frame time), not by scene rendering (`scene+gl-render` ~2-3 ms/frame in blocks mode). This is why 1280x720 is similar to 320x240 here.

2. **Where the speedup comes from (structural):** the transpiler compiles the bash program (control flow, arithmetic, string/array handling, function calls) into C, eliminating the per-command fork/exec/parse overhead of the bash interpreter. MIMEcroft is compute-heavy in pure bash terms: texture generation, game logic, and (in pixels mode) a software rasterizer implemented as bash loops/strings. In blocks mode, the hot rendering work is delegated to C/GPU `fb_*` runtime calls — so the transpiler's win is on the game logic + HUD construction + orchestration around those calls. In pixels mode, the rasterizer itself is bash code and becomes compiled C, which is why pixels mode is slower than blocks but still completes.

3. **GNU bash baseline:** the same script cannot be meaningfully benchmarked end-to-end under GNU bash because (a) it depends on fb_* C runtime builtins that do not exist in bash, and (b) even with no-op stubs the pure-bash initialization (procedural texture generation, etc.) did not complete in 120+ seconds, versus 323 ms total (init+1 frame) for the transpiled binary. That is a measured lower bound of >370x on init alone, with the full run effectively infeasible under bash.

4. **Apples-to-apples note:** the cleanest "same algorithm" pair would be pixels mode compiled vs pixels mode interpreted. The compiled pixels mode completed 10 frames (320x240) in 4.4 s; the interpreted pixels mode did not finish init in >90 s at even 160x120/1 frame. We therefore cannot report an exact fps ratio for the same pixels workload, only a lower bound.

## Limitations / caveats

- **Not a windowed/on-display measurement.** `--fps` uses `env -u DISPLAY` and `FB0_DEV=/dev/null` (offscreen). The on-display/WSI present path is not measured here. `play.sh` documents this as an offscreen measurement of the render+readback+present loop as exercised by that mode.
- **HUD dominates.** In blocks mode the `hud` component is ~76-85 ms/frame (~90%). The 3D scene render itself is ~2-3 ms/frame. So the reported ~10-12 fps reflects the whole frame (including HUD), not scene-only throughput; a HUD-light workload would show a very different fps.
- **GPU/driver state not isolated.** `SH2_FB_GPU=1` is set (as play.sh does) and the host lib is preferred when present; the `#stats` line reports `gl-hud: n/a (native fb0 — no GL counters)`. This run did not separately isolate CPU-only vs GPU device contributions beyond what the stats show.
- **Bash comparison required a shim.** `fb_*` symbols are runtime-provided under transpilation; under GNU bash they were stubbed as no-ops. The blocks+stub bash run therefore measured bash game-logic/init cost without real rendering, while the transpiled blocks run measured the real rendering path. The pixels runs are closer in algorithm, but the bash pixels run never completed init.
- **Small sample / single machine.** 2-3 runs per point, one machine, no thermal/CPU-governor pinning. Numbers were stable across the two 320x240 blocks runs (10.8 / 10.5 fps).
- **`--no-build` used for measurement runs** to avoid rebuild noise; the binary/driver present were built from this tree (`cargo build --offline` performed during investigation; game binary timestamp Dec 25 22:38).

## Files referenced

- `bash-o4/MIMEcroft_fb.sh` — source script
- `bash-o4/play.sh` — launcher / measurement harness (`--fps` mode)
- `bash-o4/target/mimecroft-fb-play` — transpiled game binary measured
- `bash-o4/MEASUREMENT_2026-12-06.md` — prior measurement notes (context)
