# fb0 GPU path — proof scene, Lavapipe (2026-12-03)

The frame rate of the fb0 fragment leg's own GPU frame loop, split into the
part the host builds (`draw`) and the part that submits, waits and reads
back (`submit+readback+bgrx`). Captured so the "GPU path" has a dated
number of its own, separate from the cube-count sweep in
[`results-fb-proof-cubes-2026-12-03.md`](results-fb-proof-cubes-2026-12-03.md).

## Reproduce

```sh
cd bash-o4
cargo build --release --offline --bin bash-O4
for i in 1 2 3 4 5; do
  VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json \
  SH2_FPS_DEBUG=1 FB_PROF=1 \
    ./target/release/bash-O4 --fb-proof=fps:60@1280x720
done 2>&1 | grep -E "fps:|phase ms/frame|last frame"
```

`SH2_FPS_DEBUG=1` prints the `phase ms/frame` split and the
`last frame: ops= submits= readbacks=` batching evidence; `FB_PROF=1`
prints the per-frame `prof` lines the split is computed from. Drop
`VK_ICD_FILENAMES` to let the loader choose the device — **the numbers
below are the Lavapipe device, not the dGPU.**

## Provenance

- **Date / build**: 2026-12-03, release build of committed `fb0-raster`
  HEAD `74b0813d` (`cargo build --release --offline --bin bash-O4`).
- **Box**: Intel i7-10875H, 8C/16T, WSL2; Vulkan loader 1.4.341.
- **Device**: **Lavapipe** — Mesa `llvmpipe (LLVM 21.1.8, 256 bits)`,
  driver `llvmpipe`, selected with
  `VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json`. This is a
  **software Vulkan implementation**: the raster runs on the CPU, so this
  row is a correctness/plumbing measurement, not hardware GPU speed.
- **Scene**: the two-draw proof scene — one instanced **blocks** draw (a
  12-float cube record, the `fb_blocks` payload shape) plus one
  **translucent full-screen overlay** quad (`fb_overlay`), at
  **1280x720**. The harness prints `last frame: ops=2 submits=1
  readbacks=1`, i.e. two draws batched into one submit and one readback.
- **Frame shape**: one submit + one fence wait + one readback + one
  RGBA→BGRX mirrored conversion per frame; no vsync, one frame in flight.
  Warm-up before timing is at least 2 frames and up to ~750 ms / 400
  frames, not counted in the average (the same warm-up the cube record
  documents).
- **Statistic**: 5 runs, median. Each run is 60 timed frames after
  warm-up.
- **Load**: load average 5.7 at capture (the box is shared — other agent
  builds and a desktop session were active). Lavapipe is CPU-bound, so
  this capture sits below the same cell's lower-load median of **106.9 fps**
  in the cube record: treat **88.7 fps as a lower bound**, and re-measure
  on a quiet box before quoting absolutes (BASH_BENCH §11.4).

## Measured

| run | fps | draw (ms) | submit+readback+bgrx (ms) | total (ms) |
|---|--:|--:|--:|--:|
| 1 | 88.4 | 0.10 | 11.21 | 11.31 |
| 2 | 93.5 | 0.10 | 10.60 | 10.69 |
| 3 | 92.3 | 0.09 | 10.74 | 10.83 |
| 4 | 77.6 | 0.09 | 12.79 | 12.88 |
| 5 | 88.7 | 0.09 | 11.18 | 11.27 |
| **median** | **88.7** | **0.09** | **11.18** | **11.27** |

`total` is `1000/fps`; the `phase ms/frame` line prints exactly these
three numbers. The two terms mean:

- **`draw`** — the Rust-side record build for the frame (payload layout +
  `begin_frame`), 0.09 ms, under 1% of the frame.
- **`submit+readback+bgrx`** — command-buffer record, `vkQueueSubmit`,
  fence wait, map, and the RGBA→BGRX conversion. On Lavapipe the fence
  wait *is* the raster (the CPU draws the two passes inside it), so this
  term includes all the actual raster work: 11.18 ms, over 99% of the
  frame. The split therefore says the host-side record is not the cost;
  the device's raster plus the mandatory readback are.
