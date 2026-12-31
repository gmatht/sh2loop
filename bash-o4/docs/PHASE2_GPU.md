# Phase 2 — GPU raster + `rb_frag` shading (offscreen render + readback; no swapchain)

> **Shader source status:** the GPU shaders are **not transpiled from bash (yet)**. The checked-in SPIR-V (`bash-o4/src/fb_spv/*.spv`) is built from hand-authored GLSL templates (`*.glsl.in`/`*.glsl`) rendered by `bash-o4/tools/gen_cube_tables.py` from `MIMEcroft_fb.sh` values and verified by `cargo test --test fb_spv_regen` (`SH2_FB_SPV_UPDATE=1` rewrites). `emit_fragment_shader` in `MIMEcroft_fb.sh` sets device flags/view only; it does not compile/emit SPIR-V. Shader logic remains GLSL, not a bash->shader product.

> **PARTLY SUPERSEDED (2026-12-01).** This document's codegen story is stale:
> the `fbdev-gpu`, `fbdev-gpu-batch`, `fbdev-gpu-elim` and `fbdev-gpu-calls`
> transforms and the device-verb shIR node they produced are deleted. There is no
> `/dev/fb0/<verb>` shader map in the compiler. Today's fb0 channel is
> `fbdev-frame` (one whole-frame `printf '%s'|'%b'|literal > /dev/fb0` →
> `fb_frame`/`fb_frame_b`) and `fbdev-hexrun`, both C target only, plus
> **direct `fb_blocks`/`fb_overlay`/`fb_overlay_flash` calls written in the
> program** — `bash-o4/src/fb_frag.rs` matches those call sites
> (`fb_call_verb`) and derives shaders from them. Runtime/device sections below
> (`fb_gpu.c` fallback order, compare/prove, SPIR-V embedding, cache
> fingerprinting) still describe shipped behavior.
>
> **RETIRED (2026-12-02): the present/readback API and the swapchain story.**
> `fb_gpu`'s present-frame, on-demand-readback, compare and texture-upload entry
> points are deleted. They were stubs that returned 0 while their comments
> promised a swapchain/no-readback path, and that promise is what sent the
> last analysis off to "wire up a swapchain". What the runtime
> does is narrower: the host renders the payload **offscreen**, the frame is read
> back **into the device surface** (`bash_o4_fb_gpu_readback_bgrx`), and
> presenting is `fb_present`'s job on the CPU/window side — `fb_gpu.c` never
> presents and there is no WSI anywhere. A program's frame may also arrive as a
> lifted `/dev/fb0` write (`fb_frame`/`fb_frame_b`), which is a different
> channel and goes to the device target, not through any host present/readback.
> Every "swapchain / no-readback" sentence below is the historical design,
> not shipped behaviour.

## Exactness contract — GPU lowering is APPROXIMATE by definition

> Added 2026-12-26. This section is the contract; it is grounded in the code
> and tests actually in the tree (`bash-o4/src/fb_frag.rs`, `fb_gpu.c`,
> `tools/gpu_tris_parity.sh`, `tools/fb_damage_parity.sh`,
> `sh2perl/src/shir_passes/shader_exact.rs`, `glsl_backend.rs`), not in the
> historical design text below.

### The rule

`SH2_FB_GPU=1`, `SH2_FB_GPU_HUD=1` and `SH2_FB_WSI=1` opt into a GPU
execution leg whose **shader math is approximate**:

- bash arithmetic is 64-bit integer / fixed-point; the shader legs lower it
  to **float32** (and, where the device supports it, `int64`/`float64`).
  Interpolants cross the boundary as float varyings/attributes
  (`vColor = float(g_vc_r)/1000.0`, `int(vUv.x*32.0)`, …), so a value that
  was exact as an integer can round on the way in or out.
- Rasterization differs: coverage/edge pixels, sub-texel sampling, and
  anti-aliasing are the device's rules, not the CPU rasterizer's.

**The CPU / fixed-point path is the exact reference.** A GPU frame is an
approximation of it, never a second definition of correct. `SH2_FB_CPU_ONLY=1`
or `SH2_FB_GPU=0` always wins and runs the reference.

**Parity gates stay at tolerance 0.** `tools/gpu_tris_parity.sh` compares
frame bytes exactly; `tools/fb_damage_parity.sh` runs with `TOL_CH=0` and
reports differing pixels (0 expected in the checked states);
`SH2_FB_GPU_PROVE=compare` restores the CPU frame on any mismatch. These are
the tripwires: measured GPU frames have in fact matched the CPU frame
byte-for-byte for the benchmark scenes on both Lavapipe and the RTX 2070
(`PLAN.md` v158/v159), but **that is measured evidence for those scenes, not
a promise of the contract**. The contract is "approximate"; a tolerance is
never widened to accommodate a GPU frame.

### Expected divergence classes (approximation, not bugs)

- float rounding: `f32` has a 24-bit mantissa; `approx=f64` has 53
  (`shaderFloat64` only). Integer division/modulo results that are exact in
  bash can round once they travel through a float varying/uniform.
- anti-aliasing and edge pixels: exact-coverage vs analytic AA, and
  sub-texel sampling, differ at primitive boundaries.
- rasterizer rules: tie-breaking on edges, interpolation precision, and
  texture filtering are device rules.
- fixed-point quantisation: `approx=fixed:Qm.n` truncates to the declared
  grid (rounding toward zero).

**Anything outside those classes is a bug, not a tolerance question** — a
wrong colour, a missing object, a lost damage/CRT state, a frame that stops
advancing. Report it; do not widen the gate.

### Declaring exactness in the `.sh` — `#@shader`

The `.sh` stays the true transpile source: pragmas are comments, inert to
bash. Grammar:

```text
#@shader exact                      bit-exact with bash integer semantics
#@shader approx=f32|f64|i32         documented approximation
#@shader approx=fixed:Qm.n          explicit fixed-point (e.g. fixed:16.16)
#@shader fallback=cpu               use the CPU reference if unavailable
#@shader default exact|approx=...   file-level default (rest of file)
```

**Scope is lexical and block-inherited.** A pragma applies to the NEXT
SYNTACTIC BLOCK — a function body (the normal unit) or an explicit `{ … }`
shader block — and inherits into nested blocks. A nearer pragma overrides
the mode/precision for its own subtree; unmarked code inherits the nearest
enclosing mark. There is deliberately **no "until the next pragma line"**
semantics: a mark ends with its block. `#@shader default …` is the only
file-scoped form and may appear only at file scope.

A pragma immediately before a plain statement is a per-statement escape
hatch. It tightens the enclosing region (exact is the stronger
requirement); codegen granularity is the enclosing function today.

`fallback=cpu` is a second directive that merges onto the same block
(`#@shader exact` + `#@shader fallback=cpu` before one function). It
inherits like the mode and can only be switched on.

### Default policy

- CPU path: exact by definition (no lowering, no change).
- GPU mode (`SH2_FB_GPU=1`): a GPU-lowered **draw** function (one that calls
  `fb_blocks`/`fb_overlay`/`fb_overlay_flash`/`fb_tris`) defaults to
  **approx=f32** — the raster/shade is what the GPU changed. Any other
  shader-shaped region defaults to **exact** when its computation is
  parity-sensitive and integer-valued (div/mod, bit ops, `**`,
  i64-magnitude literals, width-unknown integer arithmetic), otherwise
  **approx=f32**. Float-provenance regions are approximate by default: the
  value is already float, so "exact" is not a reachable claim inside the
  shader.
- `#@shader default exact` makes every GPU-lowered region exact unless a
  nearer pragma overrides it (correctness-first GPU lowering).

### Precision table (implemented subset + TODO)

| requested | satisfied by | on a device without the capability |
|---|---|---|
| `exact`, i32-range ints | integer GLSL (`int`, i32) — matches bash div/mod for i32 operands | — (always available) |
| `exact`, wider than i32 / unknown width | `shaderInt64` → 64-bit integer GLSL (**emitter TODO**; split-i32 is the documented alternative) | `fallback=cpu` → CPU, else **refused** |
| `exact`, float-provenance value | never exact inside a shader | `fallback=cpu` → CPU, else **refused** |
| `exact`, `bc`/arbitrary precision | never exact on GPU float/int | `fallback=cpu` → CPU, else **refused** |
| `approx=f32` (and bare `approx`) | f32 GLSL, always | — |
| `approx=f64` | `shaderFloat64` | `fallback=cpu` → CPU, else **refused** |
| `approx=i32` | i32 GLSL + overflow diagnostic on the report | — |
| `approx=fixed:Qm.n` | fixed-point GLSL, `Q+n <= 32`; range and truncation reported | — |

`exact` never downgrades silently to `f64` (53 bits is not 64). A requested
width downgrade is a diagnostic (`SHADER_NOTE …`), a missing capability is
`SHADER_FALLBACK … reason=…` (with `fallback=cpu`) or `SHADER_REFUSED …`.

Device capabilities are exported by the driver, not guessed:
`SH2_SHADER_CAPS=int64,float64` (or `SH2_SHADER_INT64=1` /
`SH2_SHADER_FLOAT64=1`) mirrors Vulkan `shaderInt64`/`shaderFloat64` and
GLSL `GL_EXT_shader_explicit_arithmetic_types_*`. Unset = unavailable (the
conservative ES 3.00 answer).

### Diagnostic

```bash
SH2_FB_GPU=1 otranspilerl-cli MIMEcroft_fb.sh --shader-report
```

prints one line per region (`SHADER_EXACT` / `SHADER_APPROX` /
`SHADER_REFUSED` / `SHADER_FALLBACK`) with the effective mode, precision,
inheritance source, verdict, and any downgrade notes, plus
`SHADER_DEFAULT`, `SHADER_CAPS`, `SHADER_ERROR` and a totals line. The
report is analysis-only and never renders; the CPU path is unchanged.
Under GPU mode the GLSL renderer annotates accepted regions
(`/* @shader exact: … */`, `/* @shader approx=… */`) and an unmarked
program's shader is byte-identical to before.

TODO: emit 64-bit integer GLSL for `shaderInt64` (verdict exists,
emitter does not), and the documented split-i32 lowering; hoisting an
`exact` computation to a CPU-computed uniform (the alternative strategy)
is not emitted either — an unsatisfiable exact region is refused instead.



This worktree is a partial snapshot: oracle artifacts (`bash-o4/oracles/phase0`, `jcmd-ref`), the Phase-1 `RFB_PIX` refactor state described in historical memory, and `/tmp/fb0-phase1-work/prog.c` are not present. `bash-o4/MIMEcroft_fb.sh` here drives the fb0 device via high-level `fb_*` calls (`fb_open/blocks/present/dump/frag_flags/view`) rather than embedding the `rb_face/rb_tri/rb_frag/rb_o_blend` software rasterizer inline. Cached AOT `prog.c` files under `/root/.cache/bash-o4/*/prog.c` *do* contain the full CPU `rb_*`/`RFB_ROWS`-hex renderer (e.g. `rb_face` → `rb_tri` → `rb_frag` per covered pixel, `rb_o_blend` overlay, `rb_present`/`rb_dump_ppm` via `/tmp/rb-frame.hex` + `xxd`), so seam analysis below is grounded in generated call/state structure from those artifacts.

## Integration seam — decision driver

**Observed (generated `prog.c`):**
- **Call structure is regular and hot:** `rb_face` sets up a triangle/face state, `rb_tri` iterates the raster domain and, per fragment, writes interpolants into globals/locals (`rbp_fu/fv/fsh/...`, tex id/damage/flags context) then calls `rb_frag()`; `rb_frag` applies texturing/tint/CRT/corrupt/damage/vignette and commits the pixel (row/hex-buffer writes in the pre-Phase-1 form; linear `RFB_PIX` in the refactored form). Overlay uses `rb_o_blend`.
- **Shared mutable globals:** `RBF_CRT`, `RBF_CORRUPT`, view/dims (`RBF_VW/RBF_VH` via `rb_frag_view`), texture arrays/metadata (`RBTEX_R/G/B/A`, OFF/SZ/RGBA, slot 9 crack/damage), camera/projection state, and the framebuffer target (`RFB_ROWS` hex strings pre-Phase-1, `RFB_PIX` packed pixels Phase-1).
- **Cross-boundary state:** frame-global uniforms (CRT/corrupt/view/camera) + uploaded textures are stable per frame; per-triangle/per-fragment vary.

**Option A (recommended, explicit seam) — chosen:**
- Codegen/transpiler emits a **GPU scene/batch** contract (triangles + per-vertex interpolants: position/uv/shade/depth/damage/tex id/flags; texture resources; per-frame uniforms `RBF_CRT/RBF_CORRUPT`, view/camera) to a runtime API, analogous in role to batched `fb_blocks`.
- Runtime renders with a Vulkan graphics pipeline **offscreen** and reads the frame back into the device surface; `fb_present` (fbdev/fbwin) is the only thing that shows it. On refuse/incapable/unsupported features it **falls back to CPU `rb_*` with a clear reason**.
- *Why:* contains GPU mapping to a defined, parity-testable contract instead of translating arbitrary generated C/mutable-global side effects; matches existing fbdev batch/dispatch patterns; easiest to gate against the j.cmd/JS/bash oracle and to bound precision/tolerance. Vertex/fragment stages implement oracle-derived semantics (fixed-point/edge-attribute parity, no silent narrowing).

**Option B (lower `rb_*` calls to batched draws):** feasible given regular call sites but higher risk: must faithfully model global mutable state and call-order side effects across `rb_face/rb_tri/rb_frag/rb_o_blend`. Kept as a fallback integration strategy only if scene extraction proves lossy.

## Runtime/host contract (implemented scaffolding)

- **Mode/env (project overrides win):**
  - `SH2_FB_CPU_ONLY=1` or `SH2_FB_GPU=0` ⇒ **unchanged CPU `rb_*` path** (always wins).
  - `SH2_FB_GPU_PROVE=compare` ⇒ verify mode: the read-back frame is compared against the replayed CPU reference (and, in the gated matrix, j.cmd/JS-bash); restore CPU on mismatch and report reason. `SH2_FB_GPU_PROVE=raw` opts into the GPU-authoritative frame.
  - Default when the GPU path is enabled: **offscreen render + read-back into the device surface, no compare** (one submit, one fence, one read-back per frame).
- **Fallback:** any init/capability/SPIR-V/device/host-symbol failure ⇒ CPU fallback with explicit reason; never claim success on fallback.
- **Nvidia/robustness:** prefer discrete Nvidia when enumerating; tolerate mixed ICDs; honor standard `VK_ICD_FILENAMES`/`VK_DRIVER_FILES` for diagnosis and project overrides; conservative SPIR-V/Vulkan feature set; the host opens at the surface size and is re-opened by `fb_gpu_resize` on a size change; runtime capability checks before use. Lavapipe is correctness-only.

## Rendering model

- **Textures:** upload `RBTEX_R/G/B/A` (+OFF/SZ/RGBA, slot 9 crack) to GPU texture/atlas/storage (backend-dependent). Push per-frame uniforms: `RBF_CRT`, `RBF_CORRUPT`, view.
- **Vertex:** triangle data matching `rb_face/rb_tri` (positions + interpolants fu/fv/fsh/fdam/ftx/color). Match fixed-point/edge semantics or explicitly tolerance-bounded equivalent (document/measure).
- **Fragment (`rb_frag` parity, oracle-derived):** `rb_tex_sample` + fixed-point-equivalent shading + CRT scanline/vignette + damage (slot 9, `rbp_fdam`) + CORRUPT noise per Phase-0/j.cmd-JS-bash semantics; deterministic formulas preferred. Reuse/extend SPIR-V + dispatch patterns where compatible.
- **Overlay/blend (`rb_o_blend`):** subsequent pass/blend with oracle-matched semantics.
- **Delivery:** render offscreen, read the frame back into the device surface (zero-copy when its size agrees), and let `fb_present`/`fb_dump_ppm` observe it. There is no WSI and no present call inside the runtime; `--first-frame`/dump read that same surface.

## Files touched (scaffolding)

- `sh2perl/runtime/fbdev.{h,c}`, `fbwin.{h,c}` — GPU mode selection, fallback reporting and env handling; the frame lands in the device surface and `fb_present` shows it, so a display/WSI stack is not required.
- `bash-o4/src/fb_frag.rs` — shader generation helpers extended toward `rb_frag`-parity fragment logic (oracle-derived, no silent narrowing).
- `bash-o4/src/vkffi.rs` — Vulkan primitives used by the host's offscreen render and read-back (no WSI primitives).

## Verification / limitations

- **Oracle gate:** correctness must be accepted against state-aligned j.cmd/JS/bash matrix (320×240, 800×600) under explicit tolerance; this snapshot lacks the recaptured oracle matrix and deterministic state hooks for all modes (CRT/CORRUPT/flash/crack/HUD/geometry), so parity cannot be claimed here.
- **GPU path:** offscreen render + read-back; not runnable/validated on Nvidia or Lavapipe in this environment; capability checks and CPU fallback are required at runtime.
- **Codegen:** `sh2perl/src/c_backend.rs` `RFB_PIX` materialization and scene/batch emission for regenerated builds remain follow-ups in the sh2perl submodule (no commit/push authority).

## Phase 3 — Transpiler/codegen wiring & cache-correctness (this pass)

### Automatic lowering / scene-batch emission (status)
- **Seam (Option A, chosen):** a single auditable GPU scene/batch contract (triangles + per-vertex interpolants uv/shade/depth/damage/tex id/flags, textures `RBTEX_*` incl. slot 9 crack, per-frame uniforms `RBF_CRT/RBF_CORRUPT`/view/camera, overlay/blend, frame lifecycle) targeting the runtime API when the GPU path is available/proven; otherwise emit the CPU `rb_*` path over the Phase-1 linear buffer. `--cpu-only` / `SH2_FB_CPU_ONLY=1` / `SH2_FB_GPU=0` force CPU unconditionally; any runtime incapability or `SH2_FB_GPU_PROVE=compare` mismatch ⇒ CPU fallback with clear reason (never a degraded/unproven GPU path).
- **Not wired in this snapshot** (historical): no `fbdev-gpu-calls`–style transform or C-backend scene/batch emission was present here. That transform family was subsequently written and then **deleted** (2026-12-01); the seam it targeted is no longer reached through a device-verb node at all. MIMEcroft now calls `fb_blocks`/`fb_overlay`/`fb_overlay_flash` directly in `MIMEcroft_fb.sh`, and `fb_frag.rs` recognises those call sites; a per-backend offer that invented a new verb channel would have to argue its own oracle. The runtime/contract hooks above remain the stable seam.

### Runtime + SPIR-V materialization & exe-cache correctness (implemented)
- **Device/runtime embedding:** `bash-o4/src/devices.rs` now embeds and materializes `fb_gpu.c/.h` alongside `fbdev/fbwin/fbinput/fbsound`; `content_digest()` exposed so the materialized device dir is content-addressed over the full embedded runtime set.
- **Cache key pinned to inputs affecting the binary:** `bash-o4/src/cache.rs` adds `runtime_fingerprint()` (folded into `artifact_key` via `cli.rs` opts) covering: selected fbdev runtime dir — **`BASH_O4_FBDEV_DIR` override path + contents** of all device/runtime sources (`fbdev/fbwin/fbinput/fbsound/fb_gpu` [+ uu_run if present]) **or** the embedded `devices::content_digest()`; any `fb_spv/*.spv` shaders + manifest discovered (cwd / `BASH_O4_SH2PERL`); GPU/selection envs (`SH2_FB_CPU_ONLY`, `SH2_FB_GPU`, `SH2_FB_GPU_PROVE`, `SH2_FB_GPU_ACCEPT`, `BASH_O4_FBDEV_DIR`); and link-relevant compile flags/env (`CC/CFLAGS/LDFLAGS/BASH_O4_TCC/BASH_O4_CC`). This ensures a runtime/SPIR-V/override/flag change invalidates the cached exe (no stale-cache serving). `prog.c`/ShIR, opts, toolchain and render env remain in the existing key.
- **Override honored:** `tcc.rs` continues to select the fbdev TU from `BASH_O4_FBDEV_DIR` when set (with an explicit error if required sources are missing) else from materialized embedded devices; the fingerprint now keys on that same selection so a diagnosis override cannot be masked by a stale cache entry.
- **SPIR-V/embed consistency:** `fb_spv/*.spv` + `manifest.json` are checked in and fingerprinted. `tests/fb_spv_regen.rs` compiles the GLSL sources (blocks/overlay from `fb_frag.rs`; oracleblocks/tris/oracleclip from the generated `fb_spv/*.glsl`) with the pinned glslang and byte-compares them; `SH2_FB_SPV_UPDATE=1` rewrites the bytes and manifest. Regenerated builds must not mix old shaders with new runtime.

### Diagnostics & profiling (stable surface)
- **Fallback/selection logging (file, not stderr):** `fb_gpu` logs init/mode, ICD env hints (`VK_ICD_FILENAMES`/`VK_DRIVER_FILES`, prefer discrete Nvidia, Lavapipe correctness-only), and refusal/fallback reasons to `SH2_FB_GPU_LOG` (default `/tmp/sh2-fb-gpu.log`). Reason also queryable via `fb_gpu_reason()` / `fb_dev_gpu_reason()`.
- **Flags preserved:** `--cpu-only` / `SH2_FB_CPU_ONLY=1` / `SH2_FB_GPU=0`, `SH2_FB_GPU_PROVE=compare|raw|off` (verify against the CPU firewall / GPU-authoritative / no gate), `SH2_FB_GPU_ACCEPT` (recognized in fingerprint/mode surface).
- **Profiling hook:** `SH2_FB_GPU_PROFILE=1` enables per-frame profile markers (`profile: frame-batch ops=N submits=1 readbacks=1`) in the same log for win/regression tracking; deeper `gspan/fd_*` + `rb_*` counters remain to be instrumented in the generated/prog.c and runtime as available.

### Verification
- `cc -c -D_GNU_SOURCE -I. fb_gpu.c`, `fbdev.c`, `fbwin.c` compile as objects in `sh2perl/runtime` (warnings only). No regenerated-build, GPU, Nvidia, or oracle-correctness run was performed in this snapshot; cache-invalidation behavior is implemented but not exercised end-to-end here. CPU fallback remains the authoritative path until the render+read-back `rb_frag` pipeline is proven oracle-equivalent.

## Phase 4 — Correctness gating & acceptance (scaffold/gating wiring, this pass)

**Oracle:** j.cmd/JS/bash (Phase 0) is the sole acceptance reference. CPU `rb_*` / legacy `fb0-cpu` captures are **not** acceptance references (`--cpu-only` is legacy-compat only, labeled). The GPU frame **is** a read-back (offscreen render → device surface); there is no present path inside the runtime.

### Fallback order (Nvidia-special-cased before CPU) — runtime behavior
- On Vulkan unavailable / init or render failure / unsupported capability: probe default, then apply **Nvidia-special-cased handling** (honor `VK_ICD_FILENAMES`/`VK_DRIVER_FILES`, prefer discrete Nvidia, retry/alternate-ICD intent) and re-attempt the GPU path where a pipeline exists. Only if the Nvidia-special-cased path also fails/unproven ⇒ **clean CPU fallback** with a clear reason and the **failing step** logged (`[step:...]`). `--cpu-only` / `SH2_FB_CPU_ONLY=1` / `SH2_FB_GPU=0` always force CPU. **Refuse > guess:** never render an unproven/mismatched frame on GPU.
- Implemented in `sh2perl/runtime/fb_gpu.c`: step/reason logging (`init`/loader/Nvidia-retry/pipeline), explicit fallback reasons, counters (`readback/fallback`) via `fb_gpu_log_counters()` to `SH2_FB_GPU_LOG` (default `/tmp/sh2-fb-gpu.log`, pid-tagged, not stderr). Current snapshot still refuses activation because the host does not export the graphics symbols and the render/read-back `rb_frag`-parity pipeline is not proven (CPU remains authoritative).

### Compare/prove (opt-in debug)
- `SH2_FB_GPU_PROVE=compare`: compares the read-back frame against the replayed CPU reference (and, in the gated matrix, the **oracle-correct reference (j.cmd/JS/bash)**), records mismatch/max_abs/mean_abs, and **restores CPU on mismatch** (`G_active=0`, fallback reason logged). Default = no compare; the CPU frame wins on a mismatch, and only `raw` makes GPU pixels authoritative. Tolerance is applied per the explicit Phase-0 spec when running the gated matrix (not hard-coded here).

### Acceptance/parity matrix & end-to-end (not executed in this snapshot)
- **Required matrix (gated vs j.cmd/JS/bash oracle, deterministic keys/canonical state):** base + CRT + CORRUPT + flash + crack/damage (slot 9 / `rbp_fdam`) + HUD/overlay, at **320×240 & 800×600**, measured `maxd/badpx` per case, all within the explicit Phase-0 tolerance. Acceptance = oracle-equivalent (never “byte-identical to buggy CPU/legacy fb0-cpu captures”).
- **End-to-end:** `play.sh --no-build [--view 800x600]` + `--first-frame` gated against the j.cmd/JS/bash oracle set (the GPU frame is a read-back into the device surface; dump/compare read that surface).
- **Status:** oracle artifacts/state hooks and the proven GPU pipeline are unavailable/unrun here, so **no acceptance claim**. The runtime/driver gating (CPU-only/legacy labeled, compare-on-demand+restore, Nvidia-first fallback order with reasons, file logging, counters) is wired to support the gate once the pipeline and oracle recapture are in place.

### Perf check (post-parity only, after oracle acceptance)
- Re-measure with the same `gspan/fd_*` + `rb_*` count/present instrumentation (file-logged). Target: collapse ~1.07 s render (~815k `rb_frag`) into GPU frame time with **one submit + one read-back per frame** (the read-back is the delivery, so it cannot go to zero). Report **real Nvidia GPU vs Lavapipe separately** (Lavapipe correctness-only). Confirm CPU fallback path and its reason are clean when triggered.
- **Status:** not run (no parity/proven pipeline). `SH2_FB_GPU_PROFILE=1` logs per-frame submit/read-back counters to `SH2_FB_GPU_LOG`; detailed `gspan/fd_*`/`rb_*` instrumentation in generated `prog.c` remains pending.

### Verification (this pass)
- `sh2perl/runtime/{fb_gpu,fbdev,fbwin,fbinput,fbsound}.c` compile as objects with `cc -c -D_GNU_SOURCE -I.` (benign `_GNU_SOURCE` warnings). No oracle matrix, end-to-end, Nvidia/Lavapipe, or perf runs executed in this snapshot.

## Phase 5 — Perf follow-ons (gated: only after oracle parity/acceptance)

**Precondition (not met in this snapshot):** Phase 5 work applies **only after oracle parity/acceptance** vs j.cmd/JS/bash (Phase 0/4) on a proven, oracle-equivalent GPU pipeline. No oracle-accepted/proven render+read-back `rb_frag` GPU path exists here (activation refused, `refuse>guess`), so **no perf implementation or perf claims** are made.

### Targets (post-acceptance, to harden the offscreen render+read-back path)
- **Steady-state GPU path (one submit, one read-back):** batch/retain geometry across static parts; persistent GPU buffers/ring; minimize per-frame alloc/destroy and state uploads (textures/static scene retained, per-frame uniforms/push constants only); a single submit+fence per frame where possible. The read-back is the delivery — it cannot go to zero — so what must go is the per-pass submit/fence and any `xxd`/hex/file work on the display path.
- **Host resize/perf:** `fb_gpu_resize` re-opens the host at the new surface size, so a resize cannot leave the previous size drawing. Validate on the **real Nvidia** target (with Phase-2/4 Nvidia-special-cased handling/retry before CPU fallback) and **report separately** from Lavapipe (correctness-only).
- **Dump/oracle/compare isolated:** `rb_dump_ppm` / `--first-frame` and `SH2_FB_GPU_PROVE=compare` read the device surface or the replayed CPU reference only when requested — **never** forced into the render path. Compare against the oracle-correct reference / j.cmd-JS-bash.

### Current contract/status (structural, not a perf result)
- There is no present path and no swapchain: the GPU renders offscreen, the read-back lands in the device surface, and `fb_present` shows it; the one read-back per frame is counter-logged (`readback=`, `fb_gpu_log_counters()`). CPU remains authoritative until a proven pipeline passes oracle gating.
- Perf measurement (post-parity): re-measure with `gspan/fd_*` + `rb_*` instrumentation (file-logged), target collapsing ~1.07 s render (~815k `rb_frag`) into GPU frame time with one submit + one read-back per frame; report real Nvidia vs Lavapipe separately; confirm clean CPU fallback/reason when triggered. **Not run.**

### Concrete next steps (gated on oracle parity/acceptance)
1. Achieve and gate oracle parity/acceptance (Phase 0/4 matrix vs j.cmd/JS/bash, Nvidia path proven, compare-proof restores CPU on mismatch).
2. Implement persistent buffers/ring, retained static geometry/textures, per-frame push constants/uniforms only, and a single submit + read-back; eliminate per-frame alloc/destroy and per-pass fences.
3. Harden host resize (re-open at the new size) and profile on Nvidia (separately from Lavapipe); keep dump/compare read-only and on request.
