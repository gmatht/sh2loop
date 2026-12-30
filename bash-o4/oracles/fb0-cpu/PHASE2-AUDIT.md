# Phase 2 audit: MIMEcroft fb0 emissions vs fb_frag coverage

> **SUPERSEDED (2026-12-01): the device-verb channel described below no longer
> exists.** The `fbdev-gpu`, `fbdev-gpu-batch`, `fbdev-gpu-elim` and
> `fbdev-gpu-calls` transforms, the device-verb shIR node, and its render arms /
> handlers (C, Go, Zig, zsh, ESTree backends, `bash-o4`) were all deleted. The
> compiler has **no `/dev/fb0/<verb>` shader map**. The only fb0 transforms left
> are `fbdev-frame` (one whole-frame `printf '%s'|'%b'|literal > /dev/fb0` →
> `fb_frame`/`fb_frame_b`, C target only) and `fbdev-hexrun` (C target
> only). Draw lifting survives **only as direct `fb_blocks`/`fb_overlay` /
> `fb_overlay_flash` calls in the program**: `bash-o4/src/fb_frag.rs` picks a
> shader by matching those call sites (`fb_call_verb` /
> `find_device_write_stmt`) and refuses anything else. Everything below that
> reads as current is a historical record of the audit pass that wrote it; the
> sections are corrected inline.

Status: **audit/integration map** (Phase 2 groundwork). Does **not** enable GPU
dispatch. CPU path remains the semantic reference; `--cpu-only` must stay
byte-identical to baseline.

## Runtime boundary (target, file-backed / fbview mode)

For `play.sh` (`FB0_DEV`/`$RFB_PATH` = raw BGRX file, `fbview.py` polls it):
**host owns data & presentation**. Intended path:
1. Consume the frame's draws and state — today the program's own
   `fb_blocks`/`fb_overlay`/`fb_overlay_flash` calls plus `rb_frag_flags`/
   view/camera state. There is no device-verb stream to parse any more.
2. Upload SSBOs/atlas/push constants; render offscreen via `fb_frag` pipelines
   (`fb_draw::RasterRunner` / Vulkan), with capability/runtime-failure fallback
   to CPU.
3. Read back and **write RGBA→BGRX into the same `FB0_DEV` buffer region/stride
   `fbview` expects** (W*H*4). `call`/`swap` remains a host op (present/sync),
   not a shader.

## Pipeline as audited — **superseded** (no device-verb channel exists any more)

- `sh2perl` transforms *as of this audit*: ~~`fbdev-gpu` lifts static `/dev/fb0`
  (and `/dev/webgl`) writes → an `Ext` node carrying `{device,verb,slot,payload,id}`;
  `fbdev-gpu-batch` merges consecutive same-verb ops; `fbdev-gpu-elim` removes
  exact duplicates; `fbdev-gpu-calls` (C target only) rewrites a mapped device-verb node
  into `IrStmt::Expr(Call{exec, fb_<verb>, [payload]})`~~. **All four are
  deleted**, and so is the device-verb node: the remaining fb0 transforms are
  `fbdev-frame` (whole-frame `> /dev/fb0` → `fb_frame`/`fb_frame_b`) and
  `fbdev-hexrun`, both C target only. Nothing rewrites a device-path write
  into a draw verb any more.
- The verb→call map survives only in the **program**: `MIMEcroft_fb.sh` calls
  `fb_blocks`/`fb_overlay`/`fb_overlay_flash` directly, and `fb_frag.rs`
  recognises exactly those calls (`fb_call_verb`) and refuses the rest.
  `call`/`swap` stay host ops (`fb_present` has status polarity); `depthmask`,
  `uniform/*` and `texture` are runtime state, never lifted.
- C backend: `fb_call_opt` renders `fb_*` as in-process calls (links `fbdev.c`/
  `fbwin.c` via bash-O4/tcc); `fb_frame`/`fb_frame_b` paint a written frame
  buffer. There is no device-verb fallback left — a construct that is not understood
  is simply not lowered.
- CPU raster/runtime: `sh2perl/runtime/fbdev.c` (`fb_blocks`, `fb_overlay`,
  `fb_overlay_flash`, `fb_present`, `fb_open` honors `FB0_DEV`/geometry).

## MIMEcroft_fb.sh emission audit (fb0-raster)

- `rb_frag_flags $CRT_ON $CORRUPT_ON` (e.g. ~3778, ~3807) and `rb_frag_view` feed
  fragment/uniform state. Draws are `fb_blocks`/`fb_overlay` calls written in the
  script; the only `/dev/fb0` write left in the language is a whole-frame
  `printf '%s'|'%b'|literal > /dev/fb0` (`fbdev-frame` → `fb_frame`/
  `fb_frame_b`), which this program does not use.
- World: "ONE batched payload per frame" via `fb_blocks` (~4441/4882).
- 2D overlay/HUD: batched `fb_overlay` payload (~4963).
- `call`/`swap`/present, `depthmask`, `uniform/*`, texture uploads, camera state:
  **host/runtime ops or push-constant/setup slots**, not `fb_frag` draw programs
  (`fb_frag.rs` explicitly refuses `call`, `depthmask`, `uniform/*` as shader
  programs; crack is atlas layer 9).

## fb_frag support (verdict boundary)

Supported shader pairs, selected by **call site** (not by a `/dev/fb0/<verb>`
path, which the compiler no longer produces): `fb_blocks` → blocks vert+frag;
`fb_overlay`/`fb_overlay_flash` → overlay vert+frag. **Refused (render-time verdict = CPU/fallback, never guess):**
`call`/`swap` (present, host), `depthmask` (pipeline/push state), `uniform/*`
(push-constant/slot), and any unsupported verb/shape/precision/capability.

## Phase 2 remaining implementation work (high level)

1. **Render-time verdict for fb ops (marketplace rule).** When the
   Vulkan/fb0-GPU renderer **accepts** a supported call (`fb_blocks`, with
   required capabilities), emit host dispatch call/sites; otherwise **refuse and
   keep the CPU `fb_*` rendering**. Toolkit-purity: Vulkan specifics in
   `bash-o4`/fb backend modules; avoid baking Vulkan into shared IR core. The
   verdict reads the program's own `fb_*` call sites (`fb_frag::fb_call_verb`);
   there is no longer a device-verb intermediate for a transform to rewrite first.
2. **Host dispatch + readback.** `bash-o4/src/fb_draw.rs` + `vkffi.rs` provide
   offscreen Vulkan raster (`RasterRunner`) and RGBA readback; add RGBA→BGRX
   readback/write path matching `FB0_DEV` file layout (`W*H*4`) for fbview.
   Enforce runtime capability checks and CPU fallback on any failure.
3. **FFI/linking constraint (key).** Compiled `mimecroft-fb-play` links C
   runtime (`fbdev.c`, found/linked by `bash-o4/src/tcc.rs`; overridable via
   `BASH_O4_FBDEV_DIR`). `fb_draw`/Vulkan is Rust. Making standalone compiled C
   dispatch to Rust Vulkan requires a C-ABI library/FFI, embedding Vulkan host
   in C, or a helper boundary — non-trivial; must preserve `--cpu-only` and
   default byte-identical behavior. Do **not** regress CPU path.
4. **SPIR-V embedding/caching.** Embed or deterministically hash/fetch SPIR-V
   artifacts like the cache pipeline (pin compiler flags, stable ids). Gate on
   acceptance.
5. **Parity validator.** For captured per-frame payloads, CPU-raster reference
   vs GPU render, full-frame compare with Phase 0 tolerance (`oracles/fb0-cpu/
   README.md`).
6. **Gate.** `./play.sh --no-build [--view 800x600]` with GPU enabled produces
   oracle-equivalent frames from `FB0_DEV`/dump (HUD/minimap/flash/CRT paths as
   fixtures exist); `--cpu-only` byte/behavior-identical to CPU baseline.

## Safety rules
- Default/`--cpu-only` = current CPU behavior, byte-identical to oracles.
- No Vulkan/unsupported capability/runtime error ⇒ CPU fallback, clear reason.
- Refuse > guess; never silent precision narrowing.

## Implemented (this pass): C-ABI host path + dispatch/CPU-fallback wiring

**Blocker addressed (infrastructure):** a C-ABI Vulkan host path and runtime
dispatch/CPU-fallback wiring now exist; `--cpu-only`/default remains the exact
CPU path (byte-identical). **Not yet achieved:** GPU-enabled, oracle-equivalent
full-frame rendering for real MIMEcroft payloads (the render-time/runtime
verdict is conservative and refuses unproven state; see below).

- **Rust C-ABI host (`bash-o4`, toolkit-purity):** `src/fb_gpu_ffi.rs`, crate
  builds as `rlib+cdylib` (`target/debug/libbash_o4.so`). Exports
  `bash_o4_fb_gpu_available/open/close/draw_blocks_text/readback_bgrx/
  last_error` (catch_unwind, capability-checked, fail-closed). Reuses
  `fb_draw::RasterRunner`/`fb_frag`/`vkffi`; readback converts RGBA→BGRX
  (`RasterRunner::rgba8_to_bgrx`).
- **C runtime dispatch (`sh2perl/runtime/fbdev.c`, materialized/embedded by
  `bash-o4/src/devices.rs` at compile time):** `fb_blocks` dispatches through a
  dlopen’d C-ABI host (`BASH_O4_FB_GPU_LIB`, else `libbash_o4.so`) **only** when
  explicitly enabled and verdict-accepted; otherwise runs the unchanged
  `fb_blocks_cpu` path. `SH2_FB_CPU_ONLY=1` (and `play.sh --cpu-only`) forces
  the exact CPU path. On any load/capability/init/verdict/dispatch/readback
  failure it records a one-time reason (`[step:...]` tagged, `fb_gpu_reason()`)
  in the GPU log (`SH2_FB_GPU_LOG`, default `/tmp/sh2-fb-gpu.log` — file, not
  stderr) and falls back to CPU. GPU readback is written into `S_px`
  (0xAARRGGBB) so `fb_dump_ppm`/overlay composite/present see consistent pixels.
- **Conservative render-time/runtime verdict (correctness-first):** refuses
  (=> CPU fallback) unless `SH2_FB_GPU=1` **and** `SH2_FB_GPU_ACCEPT=blocks_proof`
  **and** no textures/overlay state that would break parity (`O_have`/textures
  refused). This proves the C-ABI/dispatch/readback path but does **not** claim
  oracle-equivalent rendering for real MIMEcroft frames (real atlas textures,
  overlay/flash HUD compositing, CRT/corrupt/fragment parity, and full payload
  state mapping still required). Refuse > guess; never silent narrowing.
- **Phase 0 oracle gate (CPU/default):** 320×240 md5 `965f7b3dad4cfd516ff637c8943681bc`
  (230415 B) and 800×600 md5 `9e247bc7f5fe65f8be1e09aef420bb41` (1440015 B)
  still match via `mimecroft-fb-play --first-frame --view ...` (CPU path).
- **Not committed in sh2perl:** `/mnt/wsl/projects/sh2loop/sh2perl/runtime/fbdev.c`
  was modified for dispatch wiring (separate repo, dirty/in-flight; no
  authorization to commit/push). `devices.rs` embeds it at bash-o4 compile time,
  and the materialized device dir is content-hashed — rebuild bash-o4 and relink
  the game to pick it up. The committed bash-o4 superproject changes depend on
  that runtime source for the new behavior.

## Remaining for full Phase 2 gate (GPU oracle-equivalent)
- Verify/lock readback byte-order contract vs `fbdev.c`/`fbwin`/`fbview` for the
  live `FB0_DEV`/present path (and composite `ov_composite` before dump where
  required for parity).
- Real atlas upload (stable layer mapping matching `fbdev.c`, crack layer 9) and
  camera/flags parity for MIMEcroft.
- `fb_overlay`/`overlay_flash` GPU or proven CPU-composite path with parity;
  extend verdict/acceptance per verb (`call`/`swap` host, `depthmask`/`uniform/*`
  refused as shaders).
- Render-time verdict integration over the program's direct `fb_*` calls
  (`fb_frag`, runtime dispatch) and toolkit-purity/marketplace rules;
  `--cpu-only`/default byte-identical. (The `fbdev-gpu-calls` transform this
  originally named is deleted.)
- SPIR-V deterministic embedding/caching for the runtime path; capability veto.
- Per-frame/payload CPU-vs-GPU parity validator (Phase 0 tolerance) + fixtures
  (HUD/minimap/flash/CRT/corrupt/crack), then enable acceptance; gate
  `play.sh --no-build [--view 800x600]` GPU oracle-equivalent.

## Policy update: GPU by default (when correct)

- `fbdev.c` verdict changed to **attempt GPU by default**, but only for
  render-time verdict-accepted (**proven-correct**) frame/state. `SH2_FB_CPU_ONLY=1`
  or `SH2_FB_GPU=0` forces the exact CPU path (byte-identical). No `SH2_FB_GPU=1`
  opt-in required. Any capability/load/init/dispatch/readback failure, or any
  unproven state, refuses and falls back to CPU with a one-time clear reason
  (refuse > guess; no silent narrowing).
- Current verdict remains **conservative** (correctness-first): refuses when
  textures/overlay/composite state is present or block shading/atlas parity is
  not yet proven against fbdev.c CPU + Phase 0 oracles, so real MIMEcroft frames
  take the CPU path and remain byte-identical. `SH2_FB_GPU_ACCEPT=blocks_proof`
  is an explicit, non-oracle C-ABI dispatch test hook for proven-safe
  (untextured, no-overlay) state only. As per-frame oracle parity is gated for
  each mapping, lift acceptance there (GPU becomes the default for those proven
  frames).
- **Gate re-verified (new `mimecroft-fb-play` linked with updated fbdev.c),
  CPU/default and `SH2_FB_CPU_ONLY=1`, byte-identical to Phase 0 oracles:**
  320×240 `965f7b3dad4cfd516ff637c8943681bc` (230415 B),
  800×600 `9e247bc7f5fe65f8be1e09aef420bb41` (1440015 B).
- **Still uncommitted in sh2perl:** the verdict/runtime change is in
  `/mnt/wsl/projects/sh2loop/sh2perl/runtime/fbdev.c` (separate repo, dirty/in-
  flight, no auth to commit/push). Rebuild bash-o4 + relink the game to pick up
  (devices.rs embeds it at compile time). The running game process (if any)
  continues on its old inode until restarted.

## Verified/locked: readback byte-order/layout contract + ov_composite dump/present parity

**Byte-order/layout contract (locked):**
- **`S_px` (fbdev.c canonical, in-memory):** `uint32_t`, row-major `W*H`. Logical
  `0xAARRGGBB` (`R=(p>>16)&0xFF, G=(p>>8)&0xFF, B=p&0xFF`). On little-endian this
  is raw bytes `[B,G,R,A]` per pixel (BGRX8888). `ov_composite` writes
  `0xFF000000u|(R<<16)|(G<<8)|B`; `fb_dump_ppm` reads logical shifts → P6 RGB.
- **`fb_present` / fbwin (X11 present path):** `fb_present` composites
  (`ov_composite`) into `S_px` then `fbwin_present(S_px,W,H)`. fbwin interprets
  logical `0xAARRGGBB`, maps through X visual channel masks/shifts and packs in
  image byte order (handles MSB/LSB, 16/32bpp) — display-adaptive, not a raw
  memory byte copy assumption.
- **GPU readback (C-ABI host path):** `bash_o4_fb_gpu_readback_bgrx` returns BGRX
  bytes `[B,G,R,X]`. `fbdev.c` dispatch converts to canonical `S_px`
  `0xFF000000u|(R<<16)|(G<<8)|B`, so `fb_dump_ppm`/composite/present see the same
  logical layout. (Live `FB0_DEV`/present parity for GPU frames still depends on
  the conservative verdict refusing unproven state until atlas/overlay/composite
  parity is gated.)
- **Live `FB0_DEV` file / fbview path (play.sh + shell `rb_present`):** raw BGRX
  bytes `[B,G,R,X]`, row-major `W*H*4`. Shell rasterizer `rb_mkhex R G B` emits
  `${B}${G}${R}00` and `rb_present` writes via `xxd -r -p` to `$RFB_PATH/FB0_DEV`.
  `bash-o4/tools/fbview.py` reads `W*H*4`, passes the bytes through as a raw
  ZPixmap (depth 24, 32bpp) matching the common LE 24/32bpp TrueColor visual
  (BGRX) — PIL "RGBA" is a byte-passthrough/resize vehicle only (no channel
  swizzle). Note: the compiled `fbdev.c` runtime presents via `fbwin_present`
  (and mmaps a real `/dev/fb0` device when present) and does not itself write raw
  BGRX frames to a regular file `FB0_DEV` path; the file-backed viewer contract
  above is the shell/`rb_present` live path. Contract comments added/locked in
  `fbview.py`.

**`ov_composite` timing / dump-present parity (ensured):**
- `fb_present` composites overlay+flash into `S_px` and consumes flash
  (`ov_composite()` → `ov_composite_to(S_px,1)`) — canonical frame-output path.
- `fb_dump_ppm` now produces the **composited visual** with dump/present parity:
  canonical flow is **present-then-dump** (e.g. `--first-frame` dumps after
  present), where `S_px` is already composited and flash consumed — dump snapshots
  `S_px` (identical). To avoid double-blending a persistent overlay already baked
  into `S_px`, a pre-present dump snapshot does not reapply the persistent
  overlay; it applies only any still-live flash (non-destructive) for visual
  parity. Flash-consumption semantics remain with `fb_present`.
- Refactored in `sh2perl/runtime/fbdev.c` (`ov_composite_to` + snapshot dump).
  **Uncommitted in `/mnt/wsl/projects/sh2loop/sh2perl` (no auth).** Embedded via
  `bash-o4/src/devices.rs` at compile time; rebuilt bash-O4 + relinked
  `mimecroft-fb-play` to pick up.

**Parity re-verified (CPU/default, post-refactor, byte-identical to Phase 0):**
320×240 `965f7b3dad4cfd516ff637c8943681bc` (230415 B), 800×600
`9e247bc7f5fe65f8be1e09aef420bb41` (1440015 B); `SH2_FB_CPU_ONLY=1` 320×240 also
identical. fbview.py `py_compile` OK.

## Real atlas upload (stable layer mapping, crack 9) + camera/flags + HUD/flash CPU-composite with parity

**Atlas (stable layer mapping, crack layer 9):**
- `fb_draw::RasterRunner::upload_atlas` now returns `(img,mem,view)` and
  `release_atlas` supports replacement. FFI (`fb_gpu_ffi.rs`) exports
  `bash_o4_fb_gpu_upload_atlas(handle, rgba, rgba_len, nlayers, size)` and
  holds/replaces the atlas handles.
- `fbdev.c` (`fb_gpu_sync_atlas`, **uncommitted in `/mnt/wsl/projects/sh2loop/sh2perl`**):
  packs `T_tex` into a stable layer-mapped atlas where **slot == layer** and
  **`CRACK_TEX` (9) == layer 9** (RGBA bytes as fbdev.c stores them; crack is
  RGBA with coverage in A, B=0). Uniform texture size across used slots required
  (sampler2DArray); **mixed sizes refused (> guess) with CPU fallback**. Uploaded
  when dirty (`T_atlas_dirty`, set by `fb_texture`). `dlsym` resolves
  `bash_o4_fb_gpu_upload_atlas`.
- Camera/flags parity (plumbed): dispatch passes `C_x,C_y,C_z,C_cos,C_sin,C_shift,
  S_w,S_h, (T_crt?1:0)|(T_corrupt?2:0)` → FFI → `PushConstants` (`cam0=[x,y,z,cos]`,
  `cam1=[sin,shift,view_w,view_h]`, `cfg` bit0=CRT, bit1=corrupt), matching shader.

**Overlay/flash (HUD) — CPU-composite with parity:**
- `fb_overlay`/`fb_overlay_flash` mutate CPU state (`O_ov`/`O_flash`) only.
  `fb_blocks` GPU path writes the world into `S_px` and returns; `fb_present`/
  `fb_dump_ppm` CPU-composite via `ov_composite`/`ov_composite_to` onto `S_px`
  (composited visual, flash consumed by present; snapshot dump parity preserved).
  Verdict **no longer refuses on `O_have`** — HUD/flash parity is preserved
  regardless of block backend (CPU-composite proven by construction).

**Proof / refusal (> guess):** textured/CRT/corrupt block rendering has known
float/int transcription points vs CPU `frag_pixel` (UV float vs double lerp at
texel edges, tint rounding), so the verdict refuses unproven state by default.
`SH2_FB_GPU_PROVE=compare` proves per-frame: CPU-renders, GPU-renders+readback,
byte-compares world `S_px` — uses GPU only if identical, else restores CPU and
falls back (parity-safe). `SH2_FB_GPU_ACCEPT=proven|atlas_proven|oracle_proven`
accepts when externally/oracle-proven. Untextured hook `blocks_proof` retained.
Default/`--cpu-only`/`SH2_FB_GPU=0` remain exact CPU; **Phase 0 oracle gate
re-verified byte-identical** (320×240 `965f7b3d...`, 800×600 `9e247bc7...`,
`SH2_FB_CPU_ONLY=1`).

**Caveats:** `fbdev.c` changes uncommitted in sh2perl (no auth). Full
GPU-oracle-equivalent textured rendering for real MIMEcroft still needs the
proven path validated against Phase 0/production fixtures (compare/proof) and
any residual UV/tint parity gaps resolved; Lavapipe capability veto remains.

## Per-verb render-time/runtime verdict & acceptance (over direct `fb_*` calls; marketplace) — **superseded: no `fbdev-gpu-calls` transform**

Extended verdict/acceptance is **per-verb/state** (runtime in `fbdev.c`, uncommitted in sh2perl; autoshaderiser `fb_frag.rs`/transforms aligned; toolkit-purity, refuse > guess):

| verb/state | verdict / acceptance | path |
|---|---|---|
| `blocks` | GPU-dispatchable (shader) **only when proven correct** (real atlas slot==layer, crack 9; camera/flags parity). Verdict gates; `SH2_FB_GPU_PROVE=compare` proves per-frame (CPU-vs-GPU byte compare, restore CPU on mismatch); explicit `SH2_FB_GPU_ACCEPT=proven|atlas_proven|oracle_proven`. Any failure/unproven ⇒ exact CPU fallback. | C-ABI `bash_o4_fb_gpu_{open,upload_atlas,draw_blocks_text,readback_bgrx}` (fb_blocks records); atlas/camera/flags passed. |
| `overlay` / `overlay_flash` (HUD/flash) | **CPU-composite with parity** (proven by construction). `fb_overlay`/`fb_overlay_flash` mutate CPU `O_ov`/`O_flash`; `fb_present`/`fb_dump_ppm` composite onto `S_px` (flash consumed by present; snapshot dump parity). `O_have` never blocks blocks. | CPU state + present/dump composite; no runtime GPU overlay dispatch. |
| `call` / `swap` | **HOST ops** (present/swap) — never a fragment shader, never GPU-dispatched as a program. | host/runtime. |
| `depthmask` / `uniform/*` | **REFUSED as shaders** — push-constant/state slots, not fragment programs. | refused (state bits/push-constants). |

**Consistency:** `fb_frag::emit_fb_shader` refuses `call` (host), `depthmask`/`uniform/*` (push-constants) and emits shaders only for the `fb_blocks`/`fb_overlay`/`fb_overlay_flash` call sites (`fb_call_verb`). Because the program calls those runtime functions directly, no transform is involved: the `fbdev-gpu*` family and its device-verb node are deleted, so there is nothing left that rewrites verbs into `fb_*` for `c_backend` `fb_call_opt` (refuse > guess applies to unrecognised source constructs, which are simply not lowered). `fbdev.c` keeps the `fb_gpu_verb_{is_host_or_refused_shader,blocks,overlay_cpu_composite}` helpers (classification).

Rebuilt bash-O4 + relinked `mimecroft-fb-play`; **Phase 0 oracle gate still byte-identical** (320×240 `965f7b3d...`, 800×600 `9e247bc7...`). `fbdev.c` uncommitted in sh2perl (no auth).

## Deterministic SPIR-V embedding/caching (runtime path) + runtime capability veto

- **Deterministic embedded SPIR-V (runtime):** the C-ABI host (`fb_gpu_ffi.rs`,
  cdylib loaded by `fbdev.c`) no longer compiles GLSL at runtime (no
  `glslangValidator` lookup, no temp dir, no per-handle compile). The 4 fixed
  `fb_frag` shaders (blocks/overlay vert+frag) are **precompiled deterministically**
  from the canonical `fb_frag` GLSL (`glslangValidator -V`, raw, no `spirv-opt`),
  committed as `bash-o4/src/fb_spv/*.spv` and **embedded** via `include_bytes!`,
  with `fb_spv/manifest.json` recording compiler version, flags, byte sizes and
  SHA-256 (content-hash cache key/verification). Runtime path is toolchain-
  independent and deterministic; SPIR-V bytes are cached in the binary.
- **Runtime capability veto (refuse > guess, clear reason, CPU fallback):**
  `vkffi::has_graphics_device()` probes for a Vulkan **GRAPHICS** queue (the
  fb0 raster path uses `RasterRunner`/graphics pipeline, not compute).
  `bash_o4_fb_gpu_available` reports graphics capability; `open` vetoes with
  `runtime capability veto: no Vulkan graphics device/queue (fb0 raster needs
  graphics)` if absent. `RasterRunner::new` also fails closed on graphics/open
  errors; any init/dispatch/readback failure ⇒ CPU fallback with a one-time
  reason (fbdev.c). Lavapipe = functional capability (not a perf target).
- Rebuilt bash-O4/lib + relinked; **Phase 0 oracle gate still byte-identical**
  (320×240 `965f7b3d...`, 800×600 `9e247bc7...`, default/CPU path unchanged).

## Per-frame/payload CPU-vs-GPU parity validator, acceptance, fixtures & gate

**Validator (fbdev.c, uncommitted in sh2perl):** per-frame/payload CPU-vs-GPU
parity proof in `fb_blocks` (refuse > guess). **Compare-by-default** (unless
`SH2_FB_GPU_ACCEPT=proven|atlas_proven|oracle_proven|blocks_proof` or
`SH2_FB_GPU_PROVE=off`): renders `fb_blocks_cpu` → snapshots world `S_px`, then
GPU-renders+readback → **tolerance-aware compare** (Phase 0, RGB, `S_px`
0xAARRGGBB): accept if `max abs diff <= 2` per channel (float transcription
points: tint/UV/CRT edges), else restore CPU result and fall back with
`maxd`/`badpx` reason. **GPU by default when correct (oracle-equivalent)**;
mismatch/unproven ⇒ exact CPU fallback. `--cpu-only`/`SH2_FB_CPU_ONLY=1`/
`SH2_FB_GPU=0` force the exact CPU path (byte/behavior-identical).

**Gate (frame 1, deterministic `MIMECROFT_KEYS`, `--first-frame`, relinked
`mimecroft-fb-play`, embedded SPIR-V + graphics veto):**
- **Default (GPU attempted + compare-proof, oracle-equivalent):** 320×240 md5
  `965f7b3dad4cfd516ff637c8943681bc` == `f1-320x240.ppm`; 800×600 md5
  `9e247bc7f5fe65f8be1e09aef420bb41` == `f1-800x600.ppm` (byte-identical to CPU
  oracle; no fallback reason). Exercises real textures (incl. crack slot 9
  loaded) + HUD/overlay CPU-composite path.
- **`SH2_FB_CPU_ONLY=1` / `--cpu-only`:** 320×240 and 800×600 byte-identical to
  the CPU oracles (`965f7b3d...`, `9e247bc7...`). **Byte/behavior-identical.**
- `play.sh --no-build [--view 800x600]` runs `mimecroft-fb-play` (forwards
  `--cpu-only`/`--view`/`FB0_GEOM`); frame-1 gate above is oracle-equivalent
  (byte-identical here) at 800×600 and 320×240.

**Acceptance lifted (evidence-based, refuse > guess):** blocks dispatch accepted
only when proven oracle-equivalent by the per-frame tolerance-aware compare (or
explicit oracle-verified accept). Overlay/flash/HUD handled by CPU-composite with
parity (proven). Atlas slot==layer crack 9 + camera/flags plumbed; graphics
capability veto; deterministic embedded SPIR-V.

**Fixtures / coverage (honest):** frame 1 covers base textured scene + HUD path
at 320×240 & 800×600 (PASS, byte-identical). **Still needing deterministic
scripted fixtures/hooks for full GPU parity evidence** (README): `CRT_ON`/
`CORRUPT_ON` toggled via game/menu state (no env hook in runtime/script),
transient flash (muzzle lifetime), crack *damage* state (crack texture slot 9 is
loaded/proven-mapped; damage-state coverage unverified). These remain
unverified until fixture hooks/captures exist; verdict refuses/compare-proves
per frame (fail-closed) rather than guessing. Lavapipe capability veto applies.
