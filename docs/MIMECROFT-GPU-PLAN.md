# MIMEcroft GPU transposition — name-free plan

Status: **proposal, not started** (2026-11-21; revised 2026-12-03 so bash
is the sole oracle, see §0). Tracked here so it can be
approved, split into missions, and checked against its own gates. It
supersedes the sketch in `docs/BASH_VULKAN.md` §4.4 for the *graphics*
leg (that document remains the authority on the compute leg).

## 0. Correctness order

**Bash is the specification; the GPU consumes it; the device CPU is being
deleted.** Concretely:

| Leg | Role | Checked against |
|---|---|---|
| `MIMECROFT_DRAW=pixels` (the bash rasterizer, run as the `--emit-c` program — it calls `fb_texture`, so it has no pure-bash form) | **oracle** (deterministic, `--first-frame`) | itself, by re-running |
| `MIMECROFT_DRAW=blocks` (`fbdev.c`'s `draw_cube`) | implementation due for deletion | the bash goldens |
| `fb_gpu.c` dispatch | consumer | the bash goldens |

A GPU frame compared against a device CPU frame is **not** a parity gate:
that makes a second implementation the reference. The previous Phase 2
acceptance ("0 diff vs phase-1 CPU-device frames") is retired here. On
2026-12-03 the GPU path also fails its own oracle
(`blocks_dispatch_matches_oracle`: centre pixel `(0,0,204)` vs
`(204,0,0)`), so it could not be any reference either.

The measured starting point is `docs/FRAME-PARITY.md`: at frame 1 the
bash and device frames differ on 93.8–94.6% of comparable pixels (mean
channel |Δ| ≈ 49), and 1920×1080 / 2560×1440 cannot be compared at all
because the bash path's row store caps at 1024 rows (`play.sh` MAXH).
That is the distance to close, not a tolerance to bless.

## 1. Goal

Make `bash-o4/MIMEcroft_fb.sh` draw through native GPU operations —
one render pass with hardware rasterisation, a real fragment shader, an
atlas, and a readback/present step — instead of rebuilding 76,800
pixel strings per frame in `rb_tri` + `rb_frag` + `rb_putrun` +
`rb_present`.

The semantics do not move: the bash program remains the definition of
the picture (projection, tiling, shading, painter order), its frames are
the oracle, and every GPU stage is a consumer that must reproduce them
(§0). The change is where the pixels are computed, not which rules
decide them.

The hard constraint, from review of the first draft of this plan:

> **The compiler may name interfaces, never programs.**

No transform, pass, backend or runtime hook in `sh2perl/` may match on
`rb_tri`, `rb_frag`, `MIMEcroft`, `rb_*` or any game global. The
existing core already follows this where it matters:
`sh2perl/src/transforms/fbdev_hexrun.rs:85–105` walks every
`IrStmt::Function { name, body, .. }` and tests the **body's shape**;
the literals `"rb_mkrun"` / `"rb_putrun"` occur only in its test
fixtures (`:817`, `:847`) and in `str_splice_fold.rs:362`.
The retired `fbdev_gpu*.rs` device-verb lift is deleted; `fbdev_hexrun.rs`
matches the run-builder's **body shape**, and that is the property this
plan keeps and adds gates for.

## 2. The naming rule

### 2.1 Names that are allowed (interfaces)

| Name set | Source of truth | Why it is not program coupling |
|---|---|---|
| `/dev/fb0` written with frame bytes (`printf '%s'`/`'%b' … > /dev/fb0`) | `sh2perl/runtime/fbdev.h` (`fb_frame`, `fb_frame_b`); lowered by `transforms/fbdev_frame.rs` | device ABI: the node IS the pixel array. Subpath verbs (`/dev/fb0/blocks`, `/dev/fb0/call`, …) are **not** allowed names — that spelling was a compiler-private encoding, refused by real hardware (`ENOTDIR`) |
| `fb_*` primitives (`fb_blocks`, `fb_overlay`, `fb_present`, …) | `sh2perl/runtime/fbdev.h` | device ABI |
| `frag_x/frag_y/vcolor_{r,g,b}/uv_x/uv_y/tex_*/cr_*`, `putb`; `ap_*/ash_*/auv_*/ucp_*/ucy_*/uop_*/usc_*/ublk_*/uov` → `vp_*/vc_*/vu_*` | `sh2perl/src/glsl_backend.rs` bridge contract (`sh2glsl` header) | shader-language interface; compiles *any* bash program written against it |
| `CubeRec` / `OvRec` field layouts, atlas slot = layer, crack = layer 9 | `bash-o4/src/fb_frag.rs` (transcribed from `fbdev.c:278`, `:830–846`) | device payload schema (see §7, optional generalisation) |
| a stage entry when one must be selected explicitly | caller: CLI flag or source directive (precedent: `sh2glsl --vertex`) | user-supplied, not compiler-supplied |

### 2.2 Names that are forbidden

`rb_*`, `MIME*`, `RFB_*`, `RBTEX_*`, `SCOS/SSIN`, and any other
identifier of the program under compilation — in `sh2perl/src/**`
outside comments, docs and test fixtures.

### 2.3 Rule of thumb

If a match needs the program's name, the match is wrong: either the
semantics belong to a device/interface (move them to the device
boundary), or the pattern is structural (match the IR shape), or the
user must declare the entry.

## 3. Current state (what already exists)

Graphics half is largely built for the **device-protocol** form of the
renderer, not for the software-rasterizer form:

- `bash-o4/src/fb_frag.rs` — GLSL450 vertex+fragment pairs for the
  `blocks` and `overlay` verbs: cube tables (byte-identical transcriptions
  of `fbdev.c`), integer `frag_pixel`, crack in atlas layer 9, painter
  order, push-constant camera (`cam0/cam1/cfg`).
- `bash-o4/src/fb_draw.rs` — `RasterRunner`: offscreen colour+depth
  target, blocks pipeline (depth on) and overlay pipeline (src-alpha),
  atlas `sampler2DArray` upload, readback. Exercised by
  `bash-o4/tests/fb_dispatch.rs` (lavapipe-pinned, pixels asserted
  against a Rust transcription of `frag_pixel`) and `--fb-proof`.
- `bash-o4/src/fb_gpu_ffi.rs` + `sh2perl/runtime/fb_gpu.{c,h}` — the
  C-ABI seam (`bash_o4_fb_gpu_open/upload_atlas/draw_blocks_text/
  readback_bgrx`, embedded SPIR-V, `SH2_FB_GPU` env contract, the
  `counters readback= fallback=` line and the `prove_compare=` mode). It is
  **wired**, not a scaffold: `fbdev.c` routes an `fb_blocks` payload
  through `fb_gpu_blocks_ready`, keeps a submitted world frame out of a
  replay with `fb_gpu_frame_pending`/`fb_gpu_replaying`, and
  `frame_bytes` flushes/collects before it paints a written frame. The
  **Retired:** the present/readback stubs and the swapchain story — there
  is no present path here, `fb_present` owns the window/CPU side, and the
  header says so.
  **Superseded ordering:** the current gate renders the same payload with
  `fb_blocks` as its CPU reference, reads the frame back and keeps that
  frame on a mismatch (`SH2_FB_GPU_PROVE=raw` opts into the GPU frame).
  `fb_blocks` is the device renderer due for deletion, so phase 2
  re-points the comparison at the bash goldens (§6); it is never the
  reference again.
- `sh2perl/src/transforms/fbdev_hexrun.rs` — the rasterizer's verified
  run-builder → `RepeatStr` (C target). The old `fbdev_gpu*` verb
  lift is deleted; MIMEcroft calls `fb_blocks`/`fb_overlay` directly.
- `sh2perl/src/bin/sh2glsl.rs` + `glsl_backend.rs` — bash → GLSL ES 1.00
  fragment/vertex compilers keyed on the bridge contract.

What `MIMEcroft_fb.sh` does today: `rb_clear` (`:1997`), `rb_rect`
(`:2077`), `rb_cube`/`rb_face`/`rb_project` (`:2329–2765`), `rb_tri`
(`:2765`), `rb_frag` + `rb_tex_sample` (`:2270–3015`), 2D HUD
`rb_o_*` (`:3330–3855`) and `draw_*` (`:4982–6250`), `rb_present`
(`:2094`) as row strings → hex → `xxd` → the node.

Box state (2026-11-21): `vulkaninfo --summary` enumerates Intel UHD
(CML GT2), NVIDIA RTX 2070 Super, and llvmpipe; there is no
display/WSI, so the deliverable here is offscreen dispatch + readback
(still real `vkCmdDraw`).

## 4. Design: cut at "geometry on the CPU, pixels on the GPU"

Per-frame geometry is small (≤ ~300 cubes × 12 vertices); the cost is
per-pixel shading with overdraw. So the vertex/cull/control loops stay
in bash, and only rasterisation + shading + compositing move to the GPU.
The CPU in that cut is the bash program; the GPU stages are consumers
of its rules (§0).

### 4.1 Per-stage interface matching (no program names)

| Stage | Identified by | Anchor |
|---|---|---|
| camera/trig | push-constant slots (`cam0/cam1/cfg`) set through `uniform/*` device writes | `fb_frag.rs` §"Descriptor + push-constant contract" |
| vertex (cube, world-xz UV, `x·0.7/y·0.45`) | vertex bridge set `ap_*/ash_*/auv_*/ucp_*/ucy_*/uop_*/usc_*/ublk_*/uov` → `vp_*/vc_*/vu_*` | `glsl_backend.rs` bridge tables; `sh2glsl --vertex` |
| raster | **not recognised** — records carry `sx sy sz` and the GPU rasterises | `fb_frag` blocks vertex stage |
| fragment | reads fragment bridges, writes `putb` | `glsl_backend.rs:362–382` |
| HUD / 2D | `fb_overlay` records (`OvRec`: centre, size, angle, colour, alpha, texture) | `fb_*` device ABI (`fb_overlay`/`fb_overlay_flash`) |
| textures | `texture` device writes / host atlas upload; slot = layer | `fbdev.h` `fb_texture`, `fb_frag` atlas contract |
| present | `fb_present`; host op, not a shader artifact | `fb_frag.rs` §"Call → artifact map" |

If a rasterizer lift is ever required (route B, §6 phase 3), it matches
**shape**, not names: a bounding-box loop nest over two pixel counters
containing three sign tests of linear forms in `(x,y)` and a per-pixel
sampler call. The lift is accepted only with a negative control (§5.3).

## 5. Gates that pin name-freedom

### 5.1 Static guard

`harness/` check: no forbidden identifier (`rb_`, `MIME`, `RFB_`,
`RBTEX_`, `SCOS`, `SSIN`) in `sh2perl/src/**` outside comment lines and
test modules. Fails the gate on introduction, not on review.

### 5.2 Rename test (the real proof)

Take `bash-o4/MIMEcroft_fb.sh`, rewrite every function/global matching
`rb_*` (and game globals) to a neutral prefix (`zz_`), run the pipeline,
and require:

1. identical transform/lift decisions (same `SH2_TRANSFORMS` diagnostics
   / `--dump-shir` structure modulo identifiers), and
2. byte-identical frames from the transpiled program for the phase-1/2
   matrix.

A transform keyed on a name fails this immediately. It must be part of
the gate, not a one-off experiment.

### 5.3 Negative controls

- A function **named** like the lifted one but with a different body must
  not be lifted.
- A function with a **different name** but the real body must be lifted.
- The raster-shape matcher must reject a loop nest that lacks the third
  edge test (documented refusal, not a silent pass).

## 6. Phases

### Phase 0 — oracle and parity harness (no GPU)

Capture the oracle from the **bash pixels path**, not from the device
CPU. `bash-o4/tools/fb_pixels_parity.sh` does this today: it builds
`MIMEcroft_fb.sh` with `--emit-c` (the C program is the bash path's
runnable form), AOT-links one binary, runs `MIMECROFT_DRAW=pixels`
headlessly (`--first-frame` / `--first-frame-3d`, no `DISPLAY`) over the
surface ladder 320×240 / 480 / 600 / 720 (1080 / 1440 exceed the bash
row store's 1024 rows and are recorded as not comparable), stores the
frames as goldens, then runs the device path on the same binary and
records the per-case diff (`bash-o4/tools/fb_ppm_diff.py` →
`docs/frame-parity.tsv`, commentary in `docs/FRAME-PARITY.md`).

Coverage is honest rather than complete: CRT / corruption / minimap /
labels are compile-time constants in the game (`CRT_ON`, `CORRUPT_ON`,
`MINIMAP_MODE`, `MIME_LABELS`), not environment knobs, and the menu and
sound are outside the frame comparison. Extending to the GPU leg means
adding it as a third run of the same payload, compared against the bash
goldens.

*Acceptance:* harness goes red on a deliberately perturbed frame (golden
or leg); green on an identical leg; runs in the existing gate budget
(≈2 min for the 12-case matrix, measured 2026-12-03).

### Phase 1 — payload backend in the game (device protocol)

`MIMECROFT_DRAW=blocks|pixels`, default `pixels` (the transpiler test
case is unchanged). In `blocks` mode `rb_cube`/`rb_o_rect`/`rb_o_image`
append records (blocks line: `x y z sx sy sz r g b tx dam`; overlay:
`OvRec` fields), `rb_present` writes the batched payload then `swap`.
Atlas built from `RBTEX_R/G/B/A` (slot = layer, crack = 9) and uploaded
once per `tex_ver`.

*Acceptance:* `fbdev.c`'s CPU `fb_blocks`/`fb_overlay` reproduces the
bash frames within the §9 budget at every matrix point (it currently
differs on 93.8–94.6% of pixels, `docs/FRAME-PARITY.md`); the device
renderer is not an oracle for anything else. The shell corpus gate and
both `--cpu-only` paths are unchanged; no new identifier enters
`sh2perl/`.

### Phase 2 — wire the GPU dispatch

`fbdev.c` calls `fb_gpu.c` when `SH2_FB_GPU=1`; `fb_gpu.c` calls
`bash_o4_fb_gpu_*`; blocks + overlay passes, atlas upload, readback to
BGRX, bash-path fallback on any failure (`bash_o4_fb_gpu_available`,
`fb_gpu_reason`). The GPU consumes the same bash payload, and its
frames are compared against the bash goldens. SPIR-V is already
embedded, so no `glslangValidator` is required at runtime.

*Acceptance:* parity vs the **bash** goldens is **0 diff** at every
comparable matrix point (not vs phase-1 device-CPU frames — that is the
reference this revision retires); no-Vulkan and `--cpu-only` runs stay
green, a missing GPU reports SKIP rather than pass, and the fallback is
the bash path itself, labelled as such; `tests/fb_dispatch.rs` and
`--fb-proof` re-point their oracle at the bash frames instead of their
`frag_pixel` transcription; `SH2_FB_GPU_PROFILE` counters show zero
fallbacks on the parity matrix.

### Phase 3 — rasterizer lift (optional, separate mission)

New `raster-gpu` pass: journal `GpuDraw` node (triangle + attributes),
integer fragment-shader mode in `glsl_backend` keyed on the bridge
contract, `present` node. Emits through the existing `fb_gpu` C-ABI.
The shader must replicate, and each item gets a pinned test vector:
`SSC=1000` pixel centres (`x*SSC + SSC/2`), inclusive fill (`e ≥ 0` after
winding normalisation), painter order (no depth test, submission order),
tint through the 127/1000 scales, truncating `/` and `%`, clamps,
`rb_tex_sample`'s fract-wrap, corruption hash `(x·7 + y·13) % 97 == 0`,
CRT `y % 6 == 0`, vignette on `RBF_VW`/`RBF_VH`, and `rb_text_cell`'s
4-corner coverage AA. Intermediates reach ~2⁴⁰ (edge-function products),
so the shader uses 64-bit explicit-arithmetic types as
`vulkan_backend.rs` does.

*Acceptance:* byte-exact vs the **bash** rasterizer's goldens (the
oracle); the device CPU comparison is not an acceptance criterion, since
that renderer is the implementation being deleted; rename test green;
performance recorded.

### Phase 4 — performance and documentation

Frame-time table (bash `rb_tri`+`rb_frag`+`rb_present` vs dispatch +
readback), lavapipe and hardware **labelled separately**; update
`docs/BASH_VULKAN.md`, `docs/BASH-O4.md` §4.4, `PLAN.md` §11.14, and
note that `fb_gpu.c`'s comparison pipeline against the bash goldens is
live.

## 7. Honest limitations

1. **No display/WSI here.** "Native GPU" means an offscreen render pass
   plus readback into the device surface; on-screen present remains host
   work (`fb_present` owns it) and there is no swapchain. Numbers must say
   "offscreen readback".
2. **Float vs fixed point.** There is one oracle: the bash rasterizer's
   frames. The device CPU renderer and the shaders are both consumers.
   The device CPU agrees with the bash path only by transcription
   (`fb_dispatch.rs` compares against a Rust transcription today), and
   the measured bash-vs-device frames differ on 93.8–94.6% of pixels
   (`docs/FRAME-PARITY.md`), a gap the GPU path inherits until the
   consumer is fixed. No claim of byte parity between bash and the float
   GPU pipeline without the integer shader of phase 3.
3. **Tolerance.** `0` diff for GPU-vs-bash goldens. The device CPU is
   an implementation, so deleting it needs the device-vs-bash budget
   agreed in §9 — and today's measured difference cannot be hidden by a
   tolerance. A budget is allowed only at the float transcription points
   named in `fb_frag.rs` (tint `r·255+.5`, UV lerp, overlay rounding).
   The harness prints the class it applied; silently widening it is a gate
   failure.
4. **`fb_gpu.c` is a scaffold.** Nothing calls it today and its header
   admits the parity pipeline is missing; phase 2 must add the call
   sites, phase 3 the raster parity (or route through the Rust host).
5. **Program-side blockers are inherited.** `docs/NATIVE-MIMECROFT-BLOCKER.md`
   and `INVESTIGATION-lifted-var-array-index.md` record known
   miscompiles. Route A (phases 0–2) avoids `rb_tri`/`rb_putrun`
   entirely; route B depends on those functions lowering correctly.
6. **Payload schema is device-shaped.** `CubeRec`/`OvRec` describe a
   cube renderer and HUD quads. Generalising to a generic attribute
   record is possible but breaks `fbdev.c`'s ABI; out of scope unless
   another program needs it.
7. **Atlas stays CPU-generated.** Textures, glyph masks, labels and
   mode-generated textures remain bash (deterministic LCG seeds); the
   GPU receives one uploaded atlas per `tex_ver`.

## 8. Risks and mitigations

| Risk | Mitigation |
|---|---|
| Lifted semantics silently differ (fill rule, order, AA) | phase 0 bash goldens + pinned per-feature test vectors + negative controls |
| Name-coupling creeps back in | static guard + rename test in the gate, both failing loudly |
| GPU unavailable (no ICD, CI) | embedded SPIR-V, `bash_o4_fb_gpu_available`; the comparison reports SKIP, never pass, and the bash oracle runs regardless |
| A broken implementation becomes the oracle | compare only against the bash goldens; never gate GPU or device frames on each other (that was the retired Phase 2 rule) |
| Device renderer measures 93.8–94.6% pixels apart from bash | treat the measured diff as the work to close; a tolerance may not bless it before deletion |
| Payload protocol drift between script and device | one writer (`rb_present`), one parser (`fbdev.c`); the GPU leg reads the same payload and is compared with the bash goldens |
| Scope creep into the compiler | phases 0–2 are game + runtime only; phase 3 is its own mission with its own approval |

## 9. Decisions needed before phase 1

1. Approve route A (phases 0–2) as its own mission, with phase 3
   deferred to a separate mission.
2. Choose the tolerance class (recommended: `0` diff GPU-vs-bash
   goldens). The device-vs-bash budget gates the device renderer's
   deletion; it is currently 93.8–94.6% of pixels apart
   (`docs/FRAME-PARITY.md`), so closing it is a fix, not a tolerance.
3. Confirm the hardware target: lavapipe for CI parity, 2070S only for
   clearly-labelled perf runs after a real graphics pipeline initialises.
