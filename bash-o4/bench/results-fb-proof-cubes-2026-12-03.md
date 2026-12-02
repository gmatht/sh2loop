# fb-proof payload baseline — 1/128/256/512 cubes @ 1280x720 (2026-12-03)

The "is the readback or the raster the ceiling?" numbers for the fb0
fragment leg, kept so the answer is reproducible instead of being another
deleted ad-hoc probe. Produced with the instrumented proof harness in
`src/cli.rs`; scene and payload are **synthetic and deterministic**, not
MIMEcroft's real record stream.

## Reproduce

```sh
cargo build --release --offline --bin bash-O4
for icd in lvp_icd intel_icd nvidia_icd; do
  for n in 1 128 256 512; do
    SH2_FB_PROOF_CUBES=$n SH2_FPS_DEBUG=1 FB_PROF=1 \
    VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/$icd.json \
      target/release/bash-O4 --fb-proof=fps:60@1280x720
  done
done
```

Drop `VK_ICD_FILENAMES` to let the loader choose. `SH2_FB_PROOF_CUBES`
unset means 1 cube — the original proof scene and output line.

## Method

- Release build, `--fb-proof=fps:60@1280x720`. Each cell is the **median
  of three runs**; per-frame values from `FB_PROF=1`/`SH2_FPS_DEBUG=1`.
- The harness warms the device first: at least 2 frames and up to ~750 ms
  (or 400 frames) of the same scene, not counted in the average. Without
  that, a cold RTX 2070 measured ~170 fps against ~370 warmed — a 2x
  difference that looked like cube-count headroom. The stage numbers in
  the table are from the run closest to each cell's median fps.
- Per frame: one submit, one fence wait, one readback, one RGBA→BGRX
  mirrored conversion. No vsync; one frame in flight.
- Stage split: `draw` = Rust record build + `begin_frame`; `submit` =
  command-buffer record + `vkQueueSubmit`; `raster` = fence wait (GPU
  work); `readback` = map + convert. Times are ms/frame; `frame` is
  1000/fps.
- Payload: `N` 12-float `CubeRec` records (36 instanced verts each) on a
  lattice spanning the view, stacked four deep in z, plus one translucent
  full-screen overlay quad — the same instanced draw path a program's
  `fb_blocks` payload takes.
- Box: Intel i7-10875H (8C/16T, 2.3 GHz), Vulkan loader 1.4.341.

**This box is not lavapipe-only.** Vulkan enumerates three devices, all
measured below. The llvmpipe row is a **software rasteriser**
(LLVM 21.1.8, 256-bit), not a GPU.

| device | cubes | fps | draw | submit | raster | readback | frame |
|---|--:|--:|--:|--:|--:|--:|--:|
| llvmpipe 21.1.8 (software) | 1 | 106.9 | 0.09 | 0.01 | 8.53 | 0.54 | 9.35 |
| llvmpipe 21.1.8 (software) | 128 | 91.0 | 0.09 | 0.01 | 10.17 | 0.57 | 10.99 |
| llvmpipe 21.1.8 (software) | 256 | 80.5 | 0.09 | 0.01 | 11.54 | 0.56 | 12.42 |
| llvmpipe 21.1.8 (software) | 512 | 64.3 | 0.09 | 0.01 | 14.68 | 0.52 | 15.55 |
| RTX 2070 Super Max-Q (595.99.02) | 1 | 447.4 | 0.44 | 0.29 | 0.93 | 0.57 | 2.24 |
| RTX 2070 Super Max-Q (595.99.02) | 128 | 440.3 | 0.47 | 0.28 | 0.88 | 0.51 | 2.27 |
| RTX 2070 Super Max-Q (595.99.02) | 256 | 435.1 | 0.45 | 0.29 | 0.94 | 0.53 | 2.30 |
| RTX 2070 Super Max-Q (595.99.02) | 512 | 431.7 | 0.46 | 0.29 | 0.92 | 0.57 | 2.32 |
| Intel UHD CML GT2 (Mesa) | 1 | 305.7 | 0.15 | 0.08 | 2.36 | 0.77 | 3.27 |
| Intel UHD CML GT2 (Mesa) | 128 | 293.6 | 0.13 | 0.06 | 2.29 | 0.53 | 3.41 |
| Intel UHD CML GT2 (Mesa) | 256 | 293.4 | 0.13 | 0.06 | 2.36 | 0.53 | 3.41 |
| Intel UHD CML GT2 (Mesa) | 512 | 287.6 | 0.14 | 0.07 | 2.50 | 0.69 | 3.48 |

Spread across those three runs: within ±10% for 10 of 12 cells, worst
observed ±16% (llvmpipe, 256 cubes — one 68 fps run against 80/82).
Treat the table as a shape, not a record; a single fresh run should land
within about ±16% of any cell.

## What the numbers support

- **On the software rasteriser the raster is the ceiling.** Raster goes
  8.5 → 14.7 ms from 1 → 512 cubes and is 91–94% of the frame; the
  readback stays flat at ~0.55 ms (3.4% at 512 cubes).
- **On both real GPUs the raster is not the ceiling at this payload.**
  It stays ~0.9 ms (RTX) / ~2.3–2.5 ms (Intel) and does not grow with
  cube count; the frame is fixed-cost bound — CPU record (~0.45 ms on the
  RTX), submit (~0.3 ms), readback (~0.55 ms). On the RTX the raster is
  ~40% of a 2.3 ms frame, and its ~430 fps is latency-bound (one frame in
  flight), not throughput-bound.
- **The readback scales with pixels, not cubes:** ~0.5–0.6 ms
  (llvmpipe release) / ~0.55 ms (both GPUs) for the 3.7 MB 720p frame at
  every cube count measured. Higher resolution, not more blocks, is what
  would make it dominant.
- **Recording is not a bottleneck:** building and uploading 512 records
  costs 0.09 ms (llvmpipe) / ~0.46 ms (RTX, dominated by `begin_frame`),
  and command recording + submit 0.01 / 0.29 ms.

## What this does not earn

**This does not earn "GPU by default".** Every frame here is the base
scene: no CRT, corrupt, flash or crack damage. Parity for those effects
beyond frame 1 is still unproven, so a fast base-scene frame says nothing
about whether the GPU output matches the device under damage. Keep the
CPU path authoritative until that parity exists.
