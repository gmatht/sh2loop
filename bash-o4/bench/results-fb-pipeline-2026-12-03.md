# fb0 GPU path — what does one frame in flight cost? (dGPU, 2026-12-03)

The batched fb0 GPU path keeps **one frame in flight**: `_sh_gpu_flush_submit`
collects a pending frame before submitting the next, and the host
`GpuRunner` has a single `frame_stage` buffer and a single `pending_fence`
(`begin_frame`/`submit_cmd_async` both wait on it). A staging ring or a
double-buffered pending fence would hold two. This record measures whether
that would actually speed up the batched path, before any of it is built.

## Reproduce

```sh
cd bash-o4
cargo build --release --offline --bin bash-O4
RT=../sh2perl/runtime
cc -D_GNU_SOURCE -I "$RT" -O2 -o /tmp/fb_pipeline_bench \
   tools/fb_pipeline_bench.c "$RT/fbdev.c" "$RT/fbwin.c" "$RT/fb_gpu.c" -lm
for r in 1 2 3 4 5; do
  for m in single work split; do
    FBWIN=off SH2_FB_GPU=1 LD_LIBRARY_PATH=$PWD/target/release \
      /tmp/fb_pipeline_bench 1280 720 60 $m
  done
done
```

Per-frame phase split comes from the existing proof loop:

```sh
FBWIN=off SH2_FB_GPU=1 SH2_FPS_DEBUG=1 FB_PROF=1 \
  ./target/release/bash-O4 --fb-proof=fps:60@1280x720
```

## Provenance

- **Date / build**: 2026-12-03, release build of `fb0-raster` HEAD
  `4a2d10f9`; the measured sources (`sh2perl/runtime`, `src/fb_draw.rs`,
  `src/fb_gpu_ffi.rs`) are unchanged by that commit (docs/gitlink only).
- **Box**: Intel i7-10875H, 8C/16T, WSL2; Vulkan loader 1.4.329.
- **Device**: **NVIDIA GeForce RTX 2070 Super with Max-Q Design** (discrete,
  driver 0x94d8c080 — the default ICD, not Lavapipe).
- **Scene**: two blocks in one `fb_blocks` payload (the parity fixture's
  fixed camera), 1280x720, one submit + one fence wait + one readback per
  presented frame.
- **Statistic**: 5 runs of 60 timed frames after 5 warm-up frames; median.
- **Load**: 1-min load average ~5–6 (shared box; another agent's build and
  a desktop session were active). Treat the absolute per-frame number as a
  shared-box value and the **ratios between modes** as the result.

## Measured

`tools/fb_pipeline_bench.c`, 1280x720, 60 frames, ms per frame:

| mode | what it does | runs | median |
|---|---|---:|---:|
| `single` | one payload (2 blocks) per frame — the batched path | 1.601 / 1.761 / 1.799 / 1.832 / 1.854 | **1.799** |
| `work` | same payload, then ~11 MB of CPU `memset` before present | 1.535 / 1.775 / 1.785 / 1.836 / 1.918 | **1.785** |
| `split` | two payloads (1 block each) per frame | 1.904 / 1.920 / 2.171 / 2.175 / 2.258 | **2.171** |

Per-frame phase split, proof scene, same device and size (one
representative run, 3 runs agree within ±0.15 ms):

```
draw=0.43  submit=0.28  wait=0.87  convert=0.55   total≈2.2 ms   (~455 fps)
```

`wait` is the fence wait — the GPU rasterizing — and `convert` is the
single-pass RGBA→BGRX landing into the device surface.

## What this says about a staging ring

1. **The submit → collect window already overlaps CPU work, and it is
   generous.** `work` adds ~11 MB of writes (~0.4–0.6 ms) *after* submit and
   *before* present; the median moves from 1.799 to 1.785 ms, inside the
   run-to-run spread. So CPU work placed between submit and collect is free
   today — the GPU raster hides it up to at least ~0.6 ms.

2. **What is still serialized is the pre-submit draw (0.43 ms) and the
   post-wait convert (0.55 ms).** Hiding those needs frame N+1 submitted
   before frame N is collected and presented, i.e. one frame of latency and
   a second surface/staging slot. Best case then is
   `max(GPU raster 0.9, CPU submit 0.3 + draw 0.43 + convert 0.55) ≈ 1.28 ms`,
   about **1.7×** the current 2.2 ms — paid for with a one-frame-stale
   surface (fb0 present is a pixel write, not a queued swapchain present)
   and a second 3.7 MB staging buffer plus 3.7 MB surface at 720p.

3. **At a 60 fps budget the measurable win is small.** 2.2 ms is 13% of
   the 16.7 ms frame; the ~0.9 ms the ring could hide is ~5% of it. The
   ring cannot recover the fence wait or the readback itself, which the
   Lavapipe record shows dominate on a software device
   (`results-fb-proof-gpu-2026-12-03.md`: 11.18 ms of 11.27 ms).

4. **The only shape where the current rule fires within a frame is
   `split`** — two `fb_world` calls, the second meeting the first frame
   pending. It costs **+0.37 ms/frame** (2.171 vs 1.799). But that run is
   not a clean serialization measurement: the device log shows every frame
   falling back (`fallback=N` climbing, `queued=2`, `readbacks=0`), so the
   second payload is not being dispatched as a second GPU frame at all.
   That is an **open anomaly** to fix first if multi-payload frames ever
   matter; it is a correctness/dispatch issue, not evidence for a ring.

## Decision

**Do not build the staging ring / double-buffered pending fence for the
batched path now.** The overlap a ring buys is already partly present
(submit → collect), and the remainder needs one frame of latency plus a
second surface, for ~0.9 ms/frame of a 2.2 ms path (~5% of a 60 fps
budget). Revisit only if (a) a real scene needs more than one payload per
frame, and (b) the `split` fallback anomaly is understood — the ring would
target that case, not the single-payload path.
