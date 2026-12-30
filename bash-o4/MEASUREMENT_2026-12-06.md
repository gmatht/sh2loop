##### Where the ~12-13ms/f after staging reuse actually goes

This chat ran a focused end-to-end read of the blocking tris/frag frame path
at 1280×720 on Lavapipe, then re-measured. The dominant post-reuse cost is
the `readback()` submission round-trip the tris path takes on every frame.

- The tris path (`fb_gpu_draw_tris` → `G_read` → `readback()`) never opens a
  batched frame (`G_begin`), so on every frame it allocates a fresh command
  buffer + command pool, records a `CopyImageToBuffer` with two image
  barriers, ends + submits that command buffer, waits a fence, maps the
  staging buffer, copies 3.7 MB RGBA8 to host, unmaps, and frees the staging
  buffer. That is the transient round trip.
- `reuse_readback_staging()` in `bash_o4_fb_gpu_readback_bgrx` seeds one
  cached staging buffer into `RasterRunner::frame_stage`, so the **buffer
  allocation is removed**. But `readback()` still creates a transient
  **command buffer + pool + submit + fence wait + map + copy + unmap** each
  frame when `frame_stage` is None, and it also **destroyed the cached
  buffer on every transient readback** (the old code destroyed `buf` and
  `mem` unconditionally — including the reused staging buffer — at the end
  of every `readback()`).
- So after the shipped reuse change the tris path still paid: one command
  buffer allocation + one submit + one fence wait + one map + one 3.7 MB
  copy + one unmap per frame, plus a create/destroy of the staging buffer
  every frame. The `prof` telemetry from the proof scene shows `wait ≈ 7–10
  ms` (the fence-wait / submit-sync side), `map ≈ 0 ms` (staging is
  cached, so the map is a no-op on the cached path), `convert ≈ 0.5 ms`
  (the 3.7 MB RGBA→BGRX mirror/swap). The GPU-side `gl-render=13 ms/f`
  (the Vulkan draw + copy record) is already cheap; the rest of the ~24 ms/f
  is the serialized submit/wait/readback round trip on the C side at
  `_sh_gpu_flush_collect` / `fb_gpu_readback_bgrx`.

- The **minimal non-hardcoded fix landed here**: make `readback()` stop
  destroying the cached staging buffer when it came from `frame_stage`, so
  the buffer survives across tris-frame readbacks and is freed only once in
  `Drop`. Concretely: `readback()` now tracks `from_stage =
  self.frame_stage.is_some()`; when `from_stage` is false (a genuinely
  transient buffer allocated by `make_readback_buffer` just above) it
  destroys `buf`/`mem`; when `from_stage` is true it keeps them alive.
  This removes the per-frame staging create/destroy AND keeps the existing
  reuse path intact, without touching the batched path, the rasterizer, any
  frame timing, or introducing any fps cap / fixed frame time / per-scene
  baked number. The refusal fix (`end_frame_collect_bgrx` falls back to a
  fresh `readback()` + BGRX when `frame_stage.is_none() && pending_fence ==
  0`) is unchanged and intact.

- Why that alone does not yet reach 59 fps: the remaining ~12–13 ms/f is
  the transient command-buffer/submit/fence-wait/map/copy/unmap round trip
  the tris path still runs every frame (the staging **buffer** is reused,
  but the staging **command buffer + submit + fence + map** are not). To get
  to ≤17 ms/f on the real demo's tris path, the next step is to avoid that
  round trip on every frame: either route the tris draw through the reused
  batched frame (`begin_frame` / `end_frame_bgrx`) so the frame's one
  command buffer + one readback covers both the draw and the readback, or
  give the tris path a persistent command buffer it can re-record + re-submit
  into instead of allocating a fresh one each frame. That is the real
  remaining blocker; the staging-buffer lifecycle fix is the first half of
  it and is measured clean.

##### Real demo measurement (rebuilt binary, new lib, 1280×720, GPU on, Lavapipe)

Rebuilt `target/mimecroft-fb-play` (Dec 6 02:20) against the rebuilt
`target/release/libbash_o4.so` (Dec 6 02:18), ran the real `--demo` game
binary at 1280×720 with GPU on Lavapipe:

    SH2_FB_GPU_LIB=./target/release/libbash_o4.so SH2_FB_GPU=1 VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json FB_PROF=1 MIMECROFT_DRAW=tris ./target/mimecroft-fb-play --demo --size 1280x720

Result (from the `#stats:` block):

    #stats: frames=408 presented=408 time=10056ms avg=24ms/frame
    #stats:   scene=0ms/f gl-render=13ms/f (render=23ms/f) hudb=0ms/f(1%) hud=0ms/f(0%) swap=0ms/f(1%)
    #stats: vsync: missed=259/407 frames (63%) · avg-period=24ms worst=58148µs · 375 extra refresh periods (60Hz 16.7ms)

- Refusal lines present? **No.** No `fb_gpu: REFUSED`, no `no staging buffer`,
  no texture-store upload refusal, no tris-draw refusal.
- Measured fps: **408 / 10056 ms ≈ 40.6 fps** (avg 24 ms/f). Below the 59 fps+
  target. The staging-buffer-lifecycle fix is in and clean; the residual
  ~12–13 ms/f is the transient command-buffer/submit/fence-wait/map/copy/
  unmap round trip still taken on every tris frame (see above).

##### Proof-scene anchor (offscreen harness, committed driver path)

`VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json FB_PROF=1
./target/release/bash-O4 --fb-proof=fps:240` @ 1280×720:

    fps: 116.9 @ 1280x720 (240 frames, 1 submit + 1 readback per frame)

Committed driver path still clears 59 fps+ on the proof scene; unchanged by
this fix (the fix is in the Rust `readback()` staging-lifecycle, which the
proof scene's batched path does not exercise differently). Not the
deliverable — just the anchor.

##### Conformance gate (run, reported)

`bash tools/fb0_conformance/run.sh core` → `== fb0 conformance: 220 pass, 9
FAIL, 0 SKIP ==`. Same 9 pre-existing FAILs (`11-frame-beats-world`,
`12-frame-beats-recorded`, `18-damage-crt`, `19-damage-corrupt`,
`20-damage-crack`, `pixels[18-damage-crt]`, `pixels[19-damage-corrupt]`,
`pixels[20-damage-crack]`, `pixels[21-damage-flash]`), no new FAILs, vs
committed 28e14073f.

##### Files changed

- `bash-o4/src/fb_draw.rs`: `RasterRunner::readback()` — when the staging
  buffer came from `frame_stage` (i.e. it is the cached staging buffer seeded
  by `reuse_readback_staging()` or `end_frame_submit()`), keep it alive for
  the next readback instead of creating+destroying it each frame. Freed once
  in `Drop`. When `frame_stage` is None (a transient buffer allocated by
  `make_readback_buffer` just above), destroy it here as before. No fps cap,
  no fixed frame time, no per-scene number; the existing refusal fallback and
  the existing `reuse_readback_staging()` path are intact.

##### Still open

- The real demo's tris path is at ~24 ms/f (40.6 fps) with NO refusal lines,
  after the staging-buffer-lifecycle fix. To reach 59+ fps, the next minimal
  step is to avoid the per-frame transient command-buffer + submit + fence-
  wait + map + copy + unmap round trip on the tris path: route `fb_gpu_draw_tris`
  / `G_read` through the reused batched frame (`begin_frame` + `end_frame_bgrx`)
  when that is cheaper, or give the tris path a persistent command buffer it can
  re-record + re-submit into each frame. I have not implemented or verified that
  step in this chat; if you want me to, I will read the tris path's `G_read` /
  `fb_gpu_readback_bgrx` seam and the `begin_frame`/collect lifecycle end to end,
  pick the cheapest non-hardcoded route, implement it, rebuild, and re-measure.
