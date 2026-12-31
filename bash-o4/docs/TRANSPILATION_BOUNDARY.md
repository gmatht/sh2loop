# Transpilation boundary (MIMEcroft)

Status: **plan / living inventory** (2026-12-31). This defines what "MIMEcroft.sh is fully transpiled" means, and what stays native.

## Principle

- **MIMEcroft (transpiled source of truth):** `bash-o4/MIMEcroft_fb.sh` (+ its bash-sourced assets). Game rules/state, input mapping, movement/MIME AI, HUD/layout/text decisions, scene construction, material/texture selection & parameters, and (aspirationally) shader/texture *source generators* that compile to SPIR-V/const data.
- **Device driver / platform runtime (native, game-agnostic):** a small stable ABI for OS/device plumbing. Not MIMEcroft; not transpiled (wrong fit for syscalls/handles/hot pixel packing — like libc/X11/Vulkan).

"MIMEcroft.sh is fully transpiled" is accurate when the compiled binary's behaviour comes from transpiled `MIMEcroft_fb.sh` and the native layer is only this dumb ABI. The "cheat" to remove is *game/render policy* living in C/Rust, not the existence of a device driver.

## Device ABI (keep native)

Mechanism only, no game/render policy:

| Area | Symbols (today) | Role |
|---|---|---|
| Window/surface/present | `fb_open`, `fb_close`, `fb_present`, `fb_sync_device`, `fb_window_*` (`sh2perl/runtime/fbdev.c`, `fbwin.c`) | create/size the surface, blit/present, expose window events. |
| Input | `fb_window_key`, `fb_input_*` (`fbinput.c`) | poll key events. |
| Audio device | `fb_audio_*` (`fbsound.c/.h`) | push/queue PCM; no game sound selection policy. |
| GPU device | `fb_gpu.c` + `bash-o4/src/fb_draw.rs`/`vkffi.rs` | device/WSI/submit/dispatch/readback mechanism. |
| Framebuffer target | pixel buffer / mmap | dumb memory sink. |

These may remain hand-written C/Rust. They must not encode maze rules, HUD layout, damage/flash meaning, texture choice, or scene semantics.

## Transpiled (must come from bash)

| Area | Today | Target |
|---|---|---|
| Game logic | mostly bash (movement, MIME AI, combat, menus, state) | fully bash; C holds no rules. |
| Scene/records | bash builds `fb_world`/`fb_tris`/`fb_overlay` payload strings; C/Rust interpret/expand them | typed record builder emitted by compiled bash (no per-frame string concat), one format. |
| HUD/overlay policy | split: bash decides, C composites/defers (`fbdev.c` ov_composite/flash/clear rules) | bash emits explicit draw/state; C is dumb blitter over an ABI. |
| Textures/atlas | `tools/gen_cube_tables.py` -> `fbdev_program_gen.h` / `fb_program_gen.rs` / `sh/cube_tables.sh`; host uploads | deterministic bash generator -> const rodata/atlas blob emitted by compiler; runtime `upload(ptr,len)` only. |
| Shaders | hand GLSL templates + checked-in SPIR-V (`fb_spv/`); `emit_fragment_shader` sets flags only | bash `#@shader` subset lowered by compiler to SPIR-V/IR; retire hand GLSL once parity-proven. |
| Culling/build policy | conservative whole-block frustum reject now in `fbdev.c` and `fb_draw.rs` (must stay equivalent) | one transpiled builder (shared), not duplicated policy in two hosts. |

## Current "cheat" sites (policy/duplication to remove)

- `sh2perl/runtime/fbdev.c`: overlay composite/flash/clear/deferred-present decisions; block expand + frustum cull; software raster.
- `sh2perl/runtime/fb_gpu.c`: record ingest/submit policy, atlas/texture wiring.
- `bash-o4/src/fb_draw.rs`: record build/cull/upload/draw/present policy (Rust mirror of C path).
- `bash-o4/src/fb_spv/*`: hand shader logic.
- `bash-o4/tools/gen_cube_tables.py`: out-of-compiler generator.

## Gates (every slice)

- `bash bash-o4/tools/fb0_conformance/run.sh core` => 230/230.
- Pixel parity / pinned oracle md5 (`fb_pixels_parity.sh`, `--first-frame` non-blank, >100 colours).
- Shader regen equivalence (`cargo test --test fb_spv_regen`) when shaders touched.
- Parity tolerance stays 0; CPU path remains the exact reference (`docs/PHASE2_GPU.md`).
- No perf regression vs measured 4K/1080p fps baselines.
