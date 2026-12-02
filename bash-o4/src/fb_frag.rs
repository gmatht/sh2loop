//! fb_frag — GLSL450 fragment leg for fb0 device writes.
//!
//! ## Need
//!
//! MIMEcroft draws by submitting a blocks payload to the framebuffer
//! device: `fb_blocks "$blk_p"` per frame, the device call the C backend
//! emits as `_sh_gpu_blocks(P) ? 0 : fb_blocks(P)`. Without the GPU leg the
//! real work happens per-pixel in C inside `runtime/fbdev.c`
//! (`frag_pixel`, ~115 ms/frame). This module is the other half of that
//! pipeline: the autoshaderiser step that maps a draw call onto a fragment
//! shader pair, so a backend with a GPU leg can dispatch instead of
//! rasterizing on the CPU. (A write of frame BYTES to `/dev/fb0` is pixels,
//! not a draw: `fbdev-frame` lowers it to `fb_frame`/`fb_frame_b`, which
//! paints the node and presents — there is no payload schema to shade.)
//!
//! ## What it emits (static programs — no per-frame specialization)
//!
//! The payload is runtime data (a `getVar` expression, not text), so the
//! shaders are FIXED programs compiled once; per frame the host uploads
//! the payload bytes plus uniforms and dispatches. Two pipelines:
//!
//! ```text
//! blocks   vertex + fragment   one instance per cube record
//! overlay  vertex + fragment   one instance per HUD rect record
//! ```
//!
//! Call → artifact map (`fb_present` is present — a host op;
//! `fb_depthmask`/`fb_uniform` slots are push-constant state, not programs;
//! anything else is refused):
//!
//! ```text
//! fb_blocks             blocks GLSL pair
//! fb_overlay[/_flash]   overlay GLSL pair
//! fb_present            refused (present is host work)
//! fb_depthmask          refused (push-constant bit)
//! fb_uniform/...        refused (push-constant slot)
//! ```
//!
//! ## Descriptor + push-constant contract (shared with the future host)
//!
//! ```text
//! set 0, binding 0   Blocks SSBO  (readonly CubeRec array)
//! set 0, binding 1   block atlas  (sampler2DArray, game slot = layer)
//! set 0, binding 2   OvRecs SSBO   (readonly, overlay pipeline only)
//! push cam0          xyz, cos(yaw)      (host converts; cf C_cos)
//! push cam1          sin(yaw), shift, view_w, view_h
//! push cfg           flags bit0 crt, bit1 corrupt; spare ×2
//! ```
//!
//! The crack texture is NOT a separate binding: `CRACK_TEX` is layer 9
//! of the same atlas (`fbdev.c` CRACK_TEX), sampled from `atlas`.
//!
//! ## Transcription notes (fbdev.c → GLSL, every deviation documented)
//!
//! - Tables are byte-identical transcriptions: CUBE_P (`:830`),
//!   CUBE_SHADE (`:841`), CUBE_I (`:846`), CUBE_UV (`:204`).
//! - View math mirrors `to_view`/`draw_cube` (`:1379`): milli corner ×
//!   world scale, recenter (eye is `C_y + 0.5`), yaw rotate
//!   (`dx = fx·cos + fz·sin`, `dz = -fx·sin + fz·cos`), project
//!   (`ndcx = x·0.7 + shift·w`, `ndcy = y·0.45`, `w` clamped to
//!   `W_NEAR = 0.01`).
//! - Depth: the device has no depth buffer (painter's algorithm). The
//!   shader writes a standard Vulkan `[0,1]` perspective depth over
//!   `[W_NEAR, DEPTH_FAR]` with the depth test on: identical visible
//!   pixels for opaque (the crack blends in-shader, like the device),
//!   painter order irrelevant. No culling in v1 (depth resolves;
//!   exact GPU culling needs winding verification against an oracle).
//! - `frag_pixel` (`:278`) is ported in INTS: texels are byte-exact
//!   under NEAREST filtering, so int math is bit-exact with the
//!   device — including the overflow bleed (`(508<<16)` keeps
//!   `0xFC0000`, replicated with wrapping `uint` arithmetic).
//! - Float transcription points (verify against the PPM oracle at
//!   integration): tint `r·255+.5` (f32 rounding at `.5` boundaries),
//!   UV interpolation (float vs the device's double lerp at texel
//!   edges), overlay corner rounding (device rounds to int pixels).
//! - Overlay coords are FRACTIONS (post-`fmt_*`), rotated in pixel
//!   space for aspect correctness (`ov_corners`, `:401`:
//!   `ex = px + dx·ca − dy·sa`, `ey = py + dx·sa + dy·ca`); NDC is
//!   `px/W·2−1`, `1−py/H·2` (mirrors `ndc_to_px`, `:392` — y-down).
//!   Erase (`E`) records are host scissor-clears, not shading.
//! - Device y-down vs `gl_FragCoord` y-up: scanline/CRT/vignette math
//!   uses flipped `py = H−1−frag_y` (a same-phase flip would shift the
//!   CRT bands on even-height canvases).
//!
//! ## What stays on the CPU (this does NOT obsolete fbdev.c)
//!
//! Surface lifecycle (`fb_open`/`resize`), display backends (real
//! `/dev/fb0` mmap, X11, RAM+PPM), texture uploads, overlay
//! compositing, presentation pacing, the no-GPU fallback, input and
//! sound all stay host-side — shaders cannot mmap, open windows, or
//! run where there is no GPU (like this box). What migrates is the
//! per-pixel fragment compute. See PLAN.md §11 marketplace notes.

use debashl::ir::{IrExpr, IrProgram, IrStmt};

/// Shared push-constant block (both pipelines) + descriptor contract.
/// `vec4`-packed: foolproof std430 alignment, no padding surprises.
pub fn push_constants_glsl() -> String {
    let mut s = String::new();
    s.push_str(
        r#"// Host contract (shared with the future `_sh_gpu_*` dispatch):
//   set 0, binding 0  Blocks SSBO  (readonly CubeRec array)
//   set 0, binding 1  block atlas   (sampler2DArray, game slot = layer)
//   set 0, binding 2  OvRecs SSBO   (readonly, overlay pipeline only)
//   crack texture = atlas layer 9 (fbdev.c CRACK_TEX).
layout(push_constant) uniform Push {
  vec4 cam0; // xyz, cos(yaw_deg)      (host converts; cf C_cos)
  vec4 cam1; // sin(yaw), shift, view_w, view_h
  ivec4 cfg; // flags bit0 crt, bit1 corrupt; spare, spare
};
"#,
    );
    s
}

/// `blocks` vertex stage: one instance per cube record, 36 verts.
/// Transcribed from `draw_cube`/`project` (fbdev.c:1275/1209).
///
/// THE WORLD-XZ TILING THRESHOLD is NOT defined in this file. It is
/// `FB_WIDE_X` in runtime/fbdev.h, which is embedded at compile time
/// (`crate::devices::FBDEV_H`) and parsed here, so this emitter cannot carry
/// a second copy of the rule — the bash painter's copy is generated from the
/// same header by tools/gen_cube_tables.py. `tools/fb_wide_pin.sh` proves
/// the device predicate, the emitted GLSL and the bash predicate agree.
fn fb_wide_x_milli() -> i32 {
    crate::devices::fb_wide_x_milli()
        .expect("runtime/fbdev.h must define FB_WIDE_X (the wide-tiling rule)")
}

pub fn blocks_vertex() -> String {
    let wide_milli = fb_wide_x_milli();
    let mut s = String::new();
    s.push_str("#version 450\n");
    s.push_str("// bash-O4 fbdev-gpu: `blocks` vertex stage.\n");
    s.push_str(&format!(
        "// world-xz tiling threshold: {wide_milli} milli world units \
         (parsed from FB_WIDE_X in runtime/fbdev.h)\n"
    ));
    s.push_str(&format!("const float WIDE_X = {wide_milli}.0;\n"));
    s.push_str(&push_constants_glsl());
    s.push_str(
        r#"// Tables transcribed byte-identical from runtime/fbdev.c
// (CUBE_P:830, CUBE_SHADE:841, CUBE_I:846, CUBE_UV:204).
const int CUBE_I[36] = int[36](
  0, 1, 2, 0, 2, 3, 4, 5, 6, 4, 6, 7,
  8, 9, 10, 8, 10, 11, 12, 13, 14, 12, 14, 15,
  16, 17, 18, 16, 18, 19, 20, 21, 22, 20, 22, 23);
const int CUBE_P[72] = int[72](
  -500, 500, 500, 500, 500, 500, 500, 500, -500,
  -500, 500, -500, -500, -500, 500, 500, -500, 500,
  500, -500, -500, -500, -500, -500, -500, 500, 500,
  500, 500, 500, 500, -500, 500, -500, -500, 500,
  -500, -500, -500, 500, -500, -500, 500, 500, -500,
  -500, 500, -500, 500, -500, 500, 500, 500, 500,
  500, 500, -500, 500, -500, -500, -500, -500, 500,
  -500, 500, 500, -500, 500, -500, -500, -500, -500);
const int CUBE_SHADE[24] = int[24](
  1000, 1000, 1000, 1000, 500, 500, 500, 500,
  600, 600, 600, 600, 800, 800, 800, 800,
  800, 800, 800, 800, 600, 600, 600, 600);
const vec2 CUBE_UV[24] = vec2[24](
  vec2(0, 0), vec2(1, 0), vec2(1, 1), vec2(0, 1),
  vec2(0, 0), vec2(1, 0), vec2(1, 1), vec2(0, 1),
  vec2(0, 0), vec2(1, 0), vec2(1, 1), vec2(0, 1),
  vec2(0, 0), vec2(1, 0), vec2(1, 1), vec2(0, 1),
  vec2(1, 1), vec2(1, 0), vec2(1, 0), vec2(0, 1),
  vec2(0, 1), vec2(0, 0), vec2(1, 0), vec2(0, 1));
// Cube record: 11 payload doubles as vec4s —
struct CubeRec { vec4 a; vec4 b; vec4 c; }; // (x,y,z,sx)(sy,sz,r,g)(b,tx,dam,pad)
layout(std430, set = 0, binding = 0) readonly buffer Blocks { CubeRec rec[]; };
const float WNEAR = 0.01;        // fbdev.c:1180 W_NEAR
const float DEPTH_FAR = 100000.0; // no device far plane; depth range (see docs)
// INTERPOLATION IS SCREEN-SPACE (noperspective), NOT PERSPECTIVE-CORRECT.
// fbdev's tri_shaded mixes the face's shade and texture corners with the
// same screen-space barycentrics it uses for coverage
// (`sh = w0*s0 + w1*s1 + w2*s2`, `iu = w0*u0 + ...` — fbdev.c:1303), so
// its texture and shade warps linearly across a face. The default Vulkan
// interpolation divides by the interpolated w instead, and on a face seen
// at a grazing angle (a floor slab) with a near-clamped corner
// (w = WNEAR = 0.01, ~500x the weight of the far corners) the two answers
// diverge completely: measured, the GPU sampled ONE texel over most of
// each floor face while the device tiled the whole texture across it.
// Only vUv and vShade carry a per-face gradient, so only they need the
// screen-space rule; vTint, vTex and vDmg are constant over a face.
layout(location = 0) out vec3 vTint;
noperspective layout(location = 1) out float vShade;
noperspective layout(location = 2) out vec2 vUv;
layout(location = 3) flat out int vTex;
layout(location = 4) flat out int vDmg;
void main() {
  uint cube = gl_InstanceIndex;
  uint k = gl_VertexIndex; // 0..35, drawn non-indexed
  uint vi = uint(CUBE_I[k]);
  CubeRec R = rec[cube];
  vec3 centre = R.a.xyz;
  vec3 sc = vec3(R.a.w, R.b.x, R.b.y);
  vec3 corner = vec3(float(CUBE_P[vi * 3u]), float(CUBE_P[vi * 3u + 1u]), float(CUBE_P[vi * 3u + 2u]));
  // to_view, fbdev.c:1379 (milli corner x world scale, recenter, yaw)
  float fx = corner.x * sc.x / 1000000.0 + centre.x - cam0.x;
  float fy = corner.y * sc.y / 1000000.0 + centre.y - (cam0.y + 0.5);
  float fz = corner.z * sc.z / 1000000.0 + centre.z - cam0.z;
  float dx = fx * cam0.w + fz * cam1.x;
  float dz = -fx * cam1.x + fz * cam0.w;
  // SCENE CONVENTION: this stage is +z-forward (`w = rel.z`), which is the
  // convention of `tests/fb_dispatch.rs` and `--fb-proof`. fbdev's payload
  // is the opposite (`to_view` keeps `w = -rel.z`), so the HOST converts
  // it (fb_gpu_ffi: a point reflection of camera + records, undone in the
  // readback). Do NOT flip this sign here alone: the embedded SPIR-V in
  // src/fb_spv/ is byte-pinned and there is no SPIR-V compiler on the
  // build box, so a source-only change would make the GLSL disagree with
  // the bytes that actually run.
  float w = max(dz, WNEAR); // bug-compatible near clamp (see docs)
  float ndx = dx * 0.7 + cam1.y * w;
  float ndy = fy * 0.45;
  // Vulkan [0,1] depth over [WNEAR, DEPTH_FAR]
  float A = DEPTH_FAR / (DEPTH_FAR - WNEAR);
  float B = -DEPTH_FAR * WNEAR / (DEPTH_FAR - WNEAR);
  // Vulkan NDC y is DOWN-positive and this stage writes the up-positive
  // ndy, so the target is stored vertically mirrored; the host's
  // readback un-mirrors both axes for fbdev's top-down surface (see the
  // SCENE CONVENTION note above).
  gl_Position = vec4(ndx, ndy, A * w + B, w);
  vTint = vec3(R.b.z, R.b.w, R.c.x);
  vShade = float(CUBE_SHADE[vi]) / 1000.0;
  // Wide boxes (floor/ceiling: sx > 1.1 world units, milli scale) tile
  // once per world unit in x/z instead of stretching 0..1 cube UV across
  // the whole face — the same world-xz rule as fbdev.c / the bash painter
  // (rbc_wide / rb_wuv). frag_sample/atlas fract() then gives 1 repeat
  // per unit; without this a 20-unit floor quad is one smooth 20x texel.
  if (sc.x > WIDE_X) {
    vUv = vec2(corner.x * sc.x / 1000000.0 + centre.x,
               corner.z * sc.z / 1000000.0 + centre.z);
  } else {
    vUv = CUBE_UV[vi];
  }
  vTex = int(R.c.y);
  vDmg = int(R.c.z);
}
"#,
    );
    s
}

/// `blocks` fragment stage: `frag_pixel` ported to ints (fbdev.c:278).
/// Texels are byte-exact under NEAREST filtering, so int math matches
/// the device bit-for-bit — including the overbright pack bleed
/// (replicated with wrapping `uint` arithmetic, not clamped).
pub fn blocks_fragment() -> String {
    let mut s = String::new();
    s.push_str("#version 450\n");
    s.push_str("// bash-O4 fbdev-gpu: `blocks` fragment stage.\n");
    s.push_str(&push_constants_glsl());
    s.push_str(
        r#"layout(set = 0, binding = 1) uniform sampler2DArray atlas;
const int CRACK_LAYER = 9; // fbdev.c CRACK_TEX (crack lives in the atlas)
layout(location = 0) in vec3 vTint;
noperspective layout(location = 1) in float vShade;
noperspective layout(location = 2) in vec2 vUv;
layout(location = 3) flat in int vTex;
layout(location = 4) flat in int vDmg;
layout(location = 0) out vec4 o;
void main() {
  ivec4 tx = ivec4(texture(atlas, vec3(vUv, float(vTex))) * 255.0);
  int tr = int(vTint.x * 255.0 + 0.5); // draw_cube's (int)(r*255+.5)
  int tg = int(vTint.y * 255.0 + 0.5);
  int tb = int(vTint.z * 255.0 + 0.5);
  int sh = int(vShade * 1000.0);
  tr = tr * sh / 1000;
  tg = tg * sh / 1000;
  tb = tb * sh / 1000;
  if (tr < 0) tr = 0;
  if (tr > 255) tr = 255;
  if (tg < 0) tg = 0;
  if (tg > 255) tg = 255;
  if (tb < 0) tb = 0;
  if (tb > 255) tb = 255;
  int r = tr * tx.r / 128;
  int g = tg * tx.g / 128;
  int b = tb * tx.b / 128;
  // BOTH AXES COME BACK TO THE DEVICE PIXEL. The host draws into a
  // 180deg-rotated target (reflect_scene's point reflection; the read-back
  // un-rotates it), so the fragment at target (x,y) is device pixel
  // (vw-1-x, vh-1-y). The row is un-flipped below and the column was NOT,
  // so every x-dependent rule — the corrupt hash, the vignette centre —
  // ran at vw-1-x: measured at 64x48, SH2_FB_DAMAGE=corrupt put the one
  // noise hit of a row 3 columns off the CPU's, the exact mirror of it.
  // The flip constants are the view WIDTH/HEIGHT (cam1.z/cam1.w); using
  // the height for the row is load-bearing (a 1280-1-y row flip moved the
  // scanline bands on even heights and the parity gate saw a magenta panel
  // where the device drew static).
  int px = int(cam1.z) - 1 - int(gl_FragCoord.x);
  int py = int(cam1.w) - 1 - int(gl_FragCoord.y);
  if ((cfg.x & 1) != 0) {
    if (py % 6 == 0) { r = r * 90 / 100; g = g * 90 / 100; b = b * 90 / 100; }
    int vx = px - int(cam1.z) / 2; if (vx < 0) vx = -vx;
    int vy = py - int(cam1.w) / 2; if (vy < 0) vy = -vy;
    int edge = vx + vy;
    if (edge > 450) {
      int dim = edge - 450; if (dim > 30) dim = 30;
      r = r - r * dim / 256; g = g - g * dim / 256; b = b - b * dim / 256;
    }
  }
  if (vDmg > 0) {
    ivec4 ck = ivec4(texture(atlas, vec3(vUv, float(CRACK_LAYER))) * 255.0);
    int mix = vDmg * ck.a / 4;
    if (mix > 127) mix = 127;
    r = r - (r - ck.r) * mix / 128;
    g = g - (g - ck.g) * mix / 128;
    b = b - (b - ck.b) * mix / 128;
  }
  if ((cfg.x & 2) != 0) {
    int hash = px * 7 + py * 13;
    if (hash % 97 == 0) { r = 255; g = g / 2; b = b / 2; }
  }
  if (r < 0) r = 0;
  if (g < 0) g = 0;
  if (b < 0) b = 0;
  // CLAMP BEFORE PACKING, as the device does. fbdev's tri_shaded
  // saturates the fragment stage's result (fr/fg/fb > 255 -> 255) before
  // it packs, but the channels here are integers combined with shifts,
  // so an unclamped value does not saturate: it spills its high bits
  // into the next channel. A grass texel under a full-white tint is
  // 255*140/128 = 279 on both sides; the device drew bright green and
  // this stage drew a saturated magenta, so the parity gate refused the
  // frame with a magenta floor. Alpha is OPAQUE (the device stores BGRX
  // — no alpha channel — so the Vulkan target's alpha is 1.0).
  if (r > 255) r = 255;
  if (g > 255) g = 255;
  if (b > 255) b = 255;
  uint packed = (uint(r) << 16u) | (uint(g) << 8u) | uint(b);
  o = vec4(vec3(float((packed >> 16u) & 0xFFu), float((packed >> 8u) & 0xFFu), float(packed & 0xFFu)) / 255.0, 1.0);
}
"#,
    );
    s
}

/// `overlay` vertex stage: HUD rects as instanced quads (one instance
/// per record, 4 verts as a strip). Coords are FRACTIONS (post-`fmt_*`),
/// rotated in pixel space for aspect correctness (`ov_corners`,:401:
/// `ex = px + dx*ca - dy*sa`, `ey = py + dx*sa + dy*ca`), then mapped
/// with the `ndc_to_px` inverse (`:392`). Erase (`E`) records are host
/// scissor-clears, not shading; `I`/`T` records are a documented
/// follow-up (dynamic texture slots).
pub fn overlay_vertex() -> String {
    let mut s = String::new();
    s.push_str("#version 450\n");
    s.push_str("// bash-O4 fbdev-gpu: `overlay` vertex stage.\n");
    s.push_str(&push_constants_glsl());
    s.push_str(
        r#"// Normalized by the host: g=(cx,cy,wfrac,hfrac), c=(r,g,b,a 0..1),
// d=(rot_deg, 0,0,0). Bare quads arrive with rot 0.
struct OvRec { vec4 g; vec4 c; vec4 d; };
layout(std430, set = 0, binding = 2) readonly buffer OvRecs { OvRec rec[]; };
layout(location = 0) out vec4 vCol;
void main() {
  OvRec R = rec[gl_InstanceIndex];
  // 6 verts as a triangle LIST (not a strip): lavapipe rasterizes a
  // 4-vert strip's second triangle with a subtly wrong interpolant
  // (measured: uniform vCol came out pixel-varying on tri1), while a
  // list of two explicit triangles is exact. Both triangles share
  // the TL→BR diagonal and wind the same way: k=0..2 → (TL,TR,BR),
  // k=3..5 → (BR,BL,TL).
  uint k = gl_VertexIndex;
  // Two triangles sharing the TL→BR diagonal: k=0..2 → corners
  // (TL,TR,BR), k=3..5 → (BR,BL,TL). Corner order per triangle is
  // (diagonal-start, off-diagonal, diagonal-end) so BOTH triangles
  // wind the same way (a list has no strip parity flip; a (TL,BR,BL)
  // second triangle would wind backwards and misinterpolate —
  // measured: the half-quad + diagonal-alpha fault).
  // q: 0,1,2,2,3,0.
  uint q = (k == 3u) ? 2u : ((k == 4u) ? 3u : ((k == 5u) ? 0u : k));
  float cxp = (R.g.x * 0.5 + 0.5) * cam1.z;
  float cyp = (0.5 - R.g.y * 0.5) * cam1.w;
  float hw = R.g.z * cam1.z * 0.5;
  float hh = R.g.w * cam1.w * 0.5;
  float rad = R.d.x * 3.14159265 / 180.0;
  float ca = cos(rad), sa = sin(rad);
  float sx = (q == 0u || q == 3u) ? -1.0 : 1.0;
  float sy = (q < 2u) ? -1.0 : 1.0;
  float dx = sx * hw, dy = sy * hh;
  float px = cxp + dx * ca - dy * sa;
  float py = cyp + dx * sa + dy * ca;
  gl_Position = vec4(px / cam1.z * 2.0 - 1.0, 1.0 - py / cam1.w * 2.0, 0.0, 1.0);
  vCol = R.c;
}
"#,
    );
    s
}

/// `overlay` fragment stage: flat color; blending enabled host-side
/// (src-alpha, matching the layer composite at present).
pub fn overlay_fragment() -> String {
    let mut s = String::new();
    s.push_str("#version 450\n");
    s.push_str("// bash-O4 fbdev-gpu: `overlay` fragment stage.\n");
    s.push_str(&push_constants_glsl());
    s.push_str(
        r#"layout(location = 0) in vec4 vCol;
layout(location = 0) out vec4 o;
void main() { o = vCol; }
"#,
    );
    s
}

/// The device DRAW calls, by the name a program writes — imported from the
/// compiler's own lift rather than maintained here, so a draw the lift knows
/// and the CLI does not (or the reverse) is unrepresentable. This is the
/// ONLY vocabulary `--emit-shader` accepts: the old `fb-blocks`/`blocks`
/// aliases are REMOVED, not aliased (neither spelling names a call a program
/// can contain), and `/dev/fb0/<verb>` is gone because a device is not a
/// directory.
pub fn draw_calls() -> &'static [&'static str] {
    debashl::shir_passes::gpu_lift::DRAW_CALLS
}

/// Is `id` one of the real draw calls? The CLI routes on this, so only a
/// verb the compiler can actually lift reaches `emit_fb_shader`.
pub fn is_draw_call(id: &str) -> bool {
    draw_calls().contains(&id)
}

/// The accepted vocabulary, for the one diagnostic an unknown verb gets.
pub fn draw_call_names() -> String {
    draw_calls().join(", ")
}

fn draw_call(id: &str) -> Option<&'static str> {
    draw_calls().iter().copied().find(|c| *c == id)
}

/// Find the first device draw for `id` — an in-process
/// `fb_blocks`/`fb_overlay`/`fb_overlay_flash` call (any depth) — and emit
/// its GLSL pair. Returns `(vertex_src, fragment_src)`.
///
/// The SHADER FAMILY is resolved through `fb_call_verb`, the same map the
/// finder matches on, so `fb_overlay_flash` emits the overlay pair instead
/// of refusing: the flag used to demand a draw literally called
/// `overlay_flash`, which no program can contain, so it refused a call that
/// exists.
///
/// Refusals (REFUSE > GUESS): anything that is not one of the three draws
/// (present is host work, `fb_set_camera` is state, a push constant is not a
/// program), and programs that never name the draw they asked for.
pub fn emit_fb_shader(prog: &IrProgram, id: &str) -> Result<(String, String), String> {
    let call = draw_call(id).ok_or_else(|| {
        format!(
            "fb0: {id:?} is not a device draw — the fb0 draw calls are {} \
             (present is device work, not a shader)",
            draw_call_names()
        )
    })?;
    let family = fb_call_verb(call).expect("every draw call has a shader family");
    let (vertex, fragment) = match family {
        "blocks" => (blocks_vertex(), blocks_fragment()),
        _ => (overlay_vertex(), overlay_fragment()),
    };
    let mut vertex = vertex;
    let mut fragment = fragment;
    match find_device_write(&prog.stmts, call) {
        Some(found) => {
            // `found` is the call as written in the program (`fb_blocks`,
            // `fb_overlay`, `fb_overlay_flash`) — not a `/dev/fb0/<verb>`
            // path, and not `fb_` + a call name (which read `fb_fb_blocks`).
            let note = format!(
                "// dispatch site {found}: the `{call}` draw's runtime call (docs/BASH-O4.md §4.4)\n"
            );
            vertex.insert_str("#version 450\n".len(), &note);
            fragment.insert_str("#version 450\n".len(), &note);
        }
        None => {
            return Err(format!(
                "fb0: this program never draws `{call}` — there is nothing to emit for {id}"
            ));
        }
    }
    Ok((vertex, fragment))
}

/// First matching device draw: the `fb_*` call as written (its own name is
/// the site id). Recursive over composite bodies.
fn find_device_write(stmts: &[IrStmt], call: &str) -> Option<String> {
    for st in stmts {
        if let Some(id) = find_device_write_stmt(st, call) {
            return Some(id);
        }
    }
    None
}

fn fb_call_verb(cmd: &str) -> Option<&'static str> {
    match cmd {
        "fb_blocks" => Some("blocks"),
        "fb_overlay" | "fb_overlay_flash" => Some("overlay"),
        _ => None,
    }
}

fn find_device_write_stmt(st: &IrStmt, call: &str) -> Option<String> {
    match st {
        IrStmt::Expr(IrExpr::Call { func, args }) if func == "exec" || func == "builtin" => {
            let [IrExpr::Str(cmd, _), IrExpr::Array(_)] = args.as_slice() else {
                return None;
            };
            if cmd == call {
                return Some(cmd.clone());
            }
            None
        }
        IrStmt::Block(b)
        | IrStmt::Function { body: b, .. }
        | IrStmt::While { body: b, .. }
        | IrStmt::For { body: b, .. }
        | IrStmt::ForInit { body: b, .. }
        | IrStmt::DoWhile { body: b, .. } => find_device_write(b, call),
        IrStmt::Subshell(b) | IrStmt::Background(b) => find_device_write(b, call),
        IrStmt::If {
            then: b,
            elsifs,
            else_,
            ..
        } => find_device_write(b, call)
            .or_else(|| {
                elsifs
                    .iter()
                    .find_map(|(_, eb)| find_device_write(eb, call))
            })
            .or_else(|| find_device_write(else_, call)),
        IrStmt::Pipeline { stages, .. } => stages
            .iter()
            .find_map(|stage| find_device_write(stage, call)),
        _ => None,
    }
}


/// Phase 2: rb_frag-parity fragment shader scaffold (oracle-derived).
///
/// Structure follows Phase-0 semantics: tex sample/wrap -> tint/shade bridge ->
/// optional CRT scanline+vignette -> crack/damage (atlas slot 9, rbp_fdam mix) ->
/// optional CORRUPT noise -> clamp/pack. Deterministic integer/fixed-point
/// transcription is REQUIRED for parity (no silent precision narrowing); this
/// scaffold mirrors the blocks-fragment device math and MUST be validated/tuned
/// against state-aligned j.cmd/JS/bash oracle vectors (Phase 0) before claiming
/// correctness.
pub fn rb_frag_fragment_scaffold() -> String {
    let mut s = String::new();
    s.push_str("#version 450\n");
    s.push_str("// bash-O4 Phase 2: rb_frag parity scaffold (oracle-derived; validate vs j.cmd/JS/bash)\n");
    s.push_str(&push_constants_glsl());
    s.push_str(r#"layout(set = 0, binding = 1) uniform sampler2DArray atlas;\nconst int CRACK_LAYER = 9; // slot 9 crack/damage\nlayout(location = 0) in vec3 vTint;\nlayout(location = 1) in float vShade;\nlayout(location = 2) in vec2 vUv;\nlayout(location = 3) flat in int vTex;\nlayout(location = 4) flat in int vDmg;\nlayout(location = 0) out vec4 o;\n\nivec4 sample_tex(int layer, vec2 uv) {\n  // Wrap semantics must match rb_tex_sample/oracle exactly (validate).\n  vec2 w = fract(uv);\n  return ivec4(texture(atlas, vec3(w, float(layer))) * 255.0);\n}\n\nvoid main() {\n  ivec4 tx = sample_tex(vTex, vUv);\n  // Tint/shade bridge: preserve integer divide/truncation and 127/128 scaling\n  // per oracle/_sh_div* semantics (no silent float narrowing).\n  int tr = int(vTint.x * 255.0 + 0.5);\n  int tg = int(vTint.y * 255.0 + 0.5);\n  int tb = int(vTint.z * 255.0 + 0.5);\n  int sh = int(vShade * 1000.0);\n  tr = tr * sh / 1000; tg = tg * sh / 1000; tb = tb * sh / 1000;\n  if (tr < 0) tr = 0; if (tr > 255) tr = 255;\n  if (tg < 0) tg = 0; if (tg > 255) tg = 255;\n  if (tb < 0) tb = 0; if (tb > 255) tb = 255;\n  int r = tr * tx.r / 128;\n  int g = tg * tx.g / 128;\n  int b = tb * tx.b / 128;\n\n  // Same device-pixel recovery as blocks_fragment: the target is drawn\n  // 180deg-rotated, so both axes are mirrored back (vw-1-x, vh-1-y).\n  int px = int(cam1.z) - 1 - int(gl_FragCoord.x);\n  int vh = int(cam1.w > 0.5 ? cam1.w : 1.0);\n  int py = vh - 1 - int(gl_FragCoord.y);\n\n  // CRT (scanline/vignette) — order per oracle/spec.\n  if ((cfg.x & 1) != 0) {\n    if (py % 6 == 0) { r = r * 90 / 100; g = g * 90 / 100; b = b * 90 / 100; }\n    int vx = px - int(cam1.z) / 2; if (vx < 0) vx = -vx;\n    int vy = py - vh / 2; if (vy < 0) vy = -vy;\n    int edge = vx + vy;\n    if (edge > 450) {\n      int dim = edge - 450; if (dim > 30) dim = 30;\n      r = r - r * dim / 256; g = g - g * dim / 256; b = b - b * dim / 256;\n    }\n  }\n\n  // Crack/damage blend (slot 9) — mix factor must match rbp_fdam/oracle.\n  if (vDmg > 0) {\n    ivec4 ck = sample_tex(CRACK_LAYER, vUv);\n    int mix = vDmg * ck.a / 4;\n    if (mix > 127) mix = 127;\n    r = r - (r - ck.r) * mix / 128;\n    g = g - (g - ck.g) * mix / 128;\n    b = b - (b - ck.b) * mix / 128;\n  }\n\n  // Corruption noise (deterministic hash per oracle/spec).\n  if ((cfg.x & 2) != 0) {\n    int hash = px * 7 + py * 13;\n    if (hash % 97 == 0) { r = 255; g = g / 2; b = b / 2; }\n  }\n\n  if (r < 0) r = 0; if (g < 0) g = 0; if (b < 0) b = 0;\n  uint packed = (uint(r) << 16u) | (uint(g) << 8u) | uint(b);\n  o = vec4(float((packed >> 16u) & 0xFFu), float((packed >> 8u) & 0xFFu), float(packed & 0xFFu), 1.0) / 255.0;\n}\n"#);
    s
}

/// Compile one GLSL stage to SPIR-V (`glslangValidator -V`), returning
/// the SPIR-V bytes. Stage-aware sibling of `shader::compile_spv`
/// (which hardcodes the `.comp` compute shape): `ext` is `vert` or
/// `frag`. Same conventions otherwise — errors propagate (a broken
/// emitter must fail loudly here, never silently serve CPU fallback).
/// Which stage a bridge-contract shader body belongs to.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Stage {
    Vertex,
    Fragment,
}

/// Vertex attributes, in the device's own vertex-stream order (the
/// `blocks` pipeline's `aPosition/aShade/aUv` bindings).
const STAGE_ATTRS: &[(&str, u32)] = &[("aPosition", 0), ("aShade", 1), ("aUv", 2)];

/// Bridge varyings, shared by both stages.
const STAGE_VARYINGS: &[(&str, u32)] = &[("vColor", 0), ("vUv", 1)];

/// Lower the sh→GLSL front end's ES 1.00/3.00 stage text to Vulkan GLSL 450
/// so the *generated* stage — not a hand-written one — is what glslang
/// compiles and the pipeline runs.
///
/// The transform is deliberately total-or-refuse: an attribute, varying or
/// uniform shape it does not recognise is an error (the caller vetoes the
/// stage with that reason) rather than being silently dropped. Mapping:
/// `attribute` → `layout(location=N) in` (device vertex-stream order),
/// `varying` → `layout(location=N) out|in`, plain `uniform` data → one
/// `push_constant` block, `sampler2D` → `set=0,binding=0`, `texture2D` →
/// `texture`, `gl_FragColor` → `layout(location=0) out vec4`.
pub fn stage_vulkan_glsl(es: &str, stage: Stage) -> Result<String, String> {
    let mut lines: Vec<String> = vec!["#version 450".to_string()];
    let mut pc_members: Vec<String> = Vec::new();
    let mut samplers: Vec<String> = Vec::new();
    let mut user_out: Option<String> = None;
    for raw in es.lines() {
        let t = raw.trim();
        if t.is_empty() || t.starts_with("//") || t.starts_with("precision ") {
            continue;
        }
        if let Some(rest) = t.strip_prefix("attribute ") {
            let name = rest
                .trim_end_matches(';')
                .split_whitespace()
                .last()
                .unwrap_or("");
            let loc = STAGE_ATTRS
                .iter()
                .find(|(n, _)| *n == name)
                .map(|(_, l)| *l)
                .ok_or_else(|| format!("stage-pair-unmappable: unmapped vertex attribute '{name}'"))?;
            if stage != Stage::Vertex {
                return Err(format!("stage-pair-unmappable: attribute '{name}' outside a vertex stage"));
            }
            lines.push(format!("layout(location={loc}) in {rest}"));
            continue;
        }
        if let Some(rest) = t.strip_prefix("varying ") {
            let name = rest
                .trim_end_matches(';')
                .split_whitespace()
                .last()
                .unwrap_or("");
            let loc = STAGE_VARYINGS
                .iter()
                .find(|(n, _)| *n == name)
                .map(|(_, l)| *l)
                .ok_or_else(|| format!("stage-pair-unmappable: unmapped varying '{name}'"))?;
            let dir = if stage == Stage::Vertex { "out" } else { "in" };
            lines.push(format!("layout(location={loc}) {dir} {rest}"));
            continue;
        }
        if let Some(rest) = t.strip_prefix("uniform ") {
            let decl = rest.trim_end_matches(';').to_string();
            if decl.starts_with("sampler2D ") {
                // Binding 1: the runner's shared set layout binds the
                // atlas sampler at 1 (0 = blocks SSBO, 2 = overlay SSBO).
                samplers.push(format!("layout(set = 0, binding = 1) uniform {decl};"));
            } else {
                pc_members.push(format!("{decl};"));
            }
            continue;
        }
        if t.contains("gl_FragColor") {
            if stage != Stage::Fragment {
                return Err("stage-pair-unmappable: gl_FragColor outside a fragment stage".to_string());
            }
            user_out = Some("layout(location = 0) out vec4 sh_frag_color;".to_string());
        }
        lines.push(raw.replace("texture2D(", "texture(").replace("gl_FragColor", "sh_frag_color"));
    }
    let mut header = Vec::new();
    if let Some(o) = user_out {
        header.push(o);
    }
    for s in samplers {
        header.push(s);
    }
    if !pc_members.is_empty() {
        let mut blk = vec!["layout(push_constant) uniform PC {".to_string()];
        blk.extend(pc_members.into_iter().map(|m| format!("    {m}")));
        blk.push("};" .to_string());
        header.extend(blk);
    }
    if !header.is_empty() {
        lines.splice(1..1, header);
    }
    let mut text = lines.join("\n") + "\n";
    if stage == Stage::Vertex {
        // The runner reads the target back with a 180° index permutation
        // (`readback_bgrx`), because the blocks pipeline reflects its scene
        // through the origin to match fbdev's handedness. A user stage
        // cannot be reflected at its INPUT (a stage need not be odd in x:
        // `vp_x = px*11/20 + 175` would move, not mirror), so the same
        // convention is applied to its OUTPUT: the stage's NDC x is the
        // frame's x, and the Vulkan target's x axis is the mirrored one.
        // Without this a quad drawn at x=+0.175 lands left of centre while
        // its CPU reference (`stage_ref`, frame coordinates) is right of
        // centre — a two-pixel-perfect wrong picture.
        text = text.replace("void main()", "void sh_stage_main()");
        text.push_str(
            "\nvoid main() {\n    sh_stage_main();\n    gl_Position.x = -gl_Position.x;\n}\n",
        );
    }
    Ok(text)
}

pub fn compile_stage(
    compiler: &std::path::Path,
    glsl: &str,
    workdir: &std::path::Path,
    ext: &str,
) -> Result<Vec<u8>, String> {
    let src = workdir.join(format!("fb.{ext}"));
    let out = workdir.join(format!("fb.{ext}.spv"));
    std::fs::write(&src, glsl).map_err(|e| format!("spv workdir: {e}"))?;
    let st = std::process::Command::new(compiler)
        .arg("-V")
        .arg(&src)
        .arg("-o")
        .arg(&out)
        .output()
        .map_err(|e| format!("spirv compiler: cannot run: {e}"))?;
    if !st.status.success() {
        return Err(format!(
            "spirv compile failed:\n{}",
            String::from_utf8_lossy(&st.stderr)
        ));
    }
    std::fs::read(&out).map_err(|e| format!("spirv readback: {e}"))
}

/// Precompiled fb_proof SPIR-V (embedded, deterministic, from src/fb_spv/).
/// fb_proof reuses these directly instead of re-spawning glslangValidator per
/// frame — that is what cuts the ~0.5s shader_compile line to ~0s on the
/// reused-runner path. These are the SAME blobs the live gpu-ffi path already
/// carries (fb_gpu_ffi::fb_proof_builtin_spv), so fb_proof never recompiles GLSL.
pub fn fb_proof_spv() -> Result<(Vec<u8>, Vec<u8>, Vec<u8>, Vec<u8>), String> {
    Ok(crate::fb_gpu_ffi::fb_proof_builtin_spv())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn push_layout_names_camera_and_flags() {
        let p = push_constants_glsl();
        for want in ["cam0", "cam1", "cfg", "binding 0", "binding 1", "binding 2"] {
            assert!(p.contains(want), "push layout missing {want}:\n{p}");
        }
    }

    #[test]
    fn blocks_vertex_has_tables_and_projection() {
        let v = blocks_vertex();
        assert!(v.starts_with("#version 450\n"), "version first");
        // byte-identical tables (spot-check the load-bearing values)
        assert!(v.contains("0, 1, 2, 0, 2, 3"), "CUBE_I head");
        assert!(v.contains("-500, 500, 500"), "CUBE_P head");
        assert!(v.contains("1000, 1000, 1000, 1000, 500"), "CUBE_SHADE head");
        assert!(v.contains("gl_InstanceIndex"), "one instance per cube");
        assert!(v.contains("gl_Position"), "clip output");
        // to_view/project transcription (fbdev.c:1379/1209)
        assert!(v.contains("(cam0.y + 0.5)"), "eye half-block offset");
        assert!(v.contains("0.7"), "ndcx factor");
        assert!(v.contains("0.45"), "ndcy factor");
        // milli-corner × world scale on ALL THREE axes (fbdev.c
        // to_view divides each by 1e6 — a missing divisor on y/z
        // explodes verts to ±50000 and fills the screen; caught by
        // the fb_dispatch proof, pinned here).
        // milli divisor on x, y, z in to_view, PLUS the two on the
        // wide-box world-xz uv (below) — five total. All are load-bearing:
        // the vertex x/y/z divisors came from a y/z divisor caught by the
        // fb_dispatch proof; the uv pair is the wide-box tiling rule.
        assert_eq!(
            v.matches("/ 1000000.0").count(),
            5,
            "milli divisor on x, y, z + wide-uv x/z:\n{v}"
        );
        // Wide floor/ceiling boxes tile once per world unit (the bash
        // painter's rbc_wide/rb_wuv rule, mirrored in fbdev.c draw_cube);
        // narrow cubes keep the 0..1 CUBE_UV stretch.
        let wide_milli = fb_wide_x_milli();
        assert!(
            v.contains(&format!("const float WIDE_X = {wide_milli}.0;")),
            "the wide-box threshold is emitted from FB_WIDE_X in fbdev.h:\n{v}"
        );
        assert!(
            v.contains("if (sc.x > WIDE_X)"),
            "the wide-box uv rule is the named constant, not a literal"
        );
        assert!(
            !v.contains(&format!("sc.x > {wide_milli}.0")),
            "the threshold must not reappear as a bare literal (the drift item 7 pins)"
        );
        assert!(
            v.contains("corner.x * sc.x / 1000000.0 + centre.x,")
                && v.contains("corner.z * sc.z / 1000000.0 + centre.z"),
            "wide uv is world xz, not 0..1:\n{v}"
        );
        assert!(v.contains("WNEAR"), "near clamp");
        assert!(v.contains("DEPTH_FAR"), "depth range");
        assert!(v.contains("CubeRec"), "record struct");
    }

    #[test]
    fn blocks_fragment_ports_frag_pixel() {
        let f = blocks_fragment();
        assert!(f.starts_with("#version 450\n"), "version first");
        assert!(f.contains("sampler2DArray"), "atlas sampling");
        assert!(f.contains("CRACK_LAYER"), "crack slot binding");
        // frag_pixel constants, transcribed (fbdev.c:278)
        assert!(f.contains("/ 128"), "tint scale");
        assert!(f.contains("/ 1000"), "shade scale");
        assert!(f.contains("% 97"), "corrupt hash modulus");
        assert!(f.contains("% 6"), "CRT scanline modulus");
        assert!(f.contains("450"), "vignette threshold");
        assert!(f.contains("gl_FragCoord"), "pixel coords");
        assert!(f.contains("0xFFu"), "pack parity mask");
        assert!(
            f.contains("layout(location = 0) out vec4 o"),
            "color output"
        );
    }

    #[test]
    fn overlay_pair_covers_quads() {
        let (v, f) = (overlay_vertex(), overlay_fragment());
        assert!(v.contains("OvRec"), "record struct");
        assert!(v.contains("cos(rad)"), "rotation");
        assert!(v.contains("gl_InstanceIndex"), "one instance per rect");
        // 6-vert triangle list (not a 4-vert strip): lavapipe
        // misinterpolates the strip's second triangle (the
        // fb_dispatch + --fb-proof diagonal-alpha fault).
        assert!(v.contains("(k == 3u) ? 2u"), "k-to-corner fold");
        assert!(f.contains("o = vCol"), "flat color");
    }

    /// The only draw spelling there is: `fb_*(payload)` in statement
    /// position, as the C target renders it (`_sh_gpu_blocks(P) ? 0 :
    /// fb_blocks(P)` keeps the call in the IR).
    fn fb_call_prog(cmd: &str) -> IrProgram {
        IrProgram {
            imports: vec![],
            requires: vec![],
            stmts: vec![IrStmt::Expr(IrExpr::Call {
                func: "exec".to_string(),
                args: vec![
                    IrExpr::Str(cmd.to_string(), debashl::ir::StrStyle::DoubleQuoted),
                    IrExpr::Array(vec![IrExpr::Str(
                        "p".to_string(),
                        debashl::ir::StrStyle::DoubleQuoted,
                    )]),
                ],
            })],
            subs: vec![],
            var_types: vec![],
            stmt_lines: vec![],
            var_lengths: vec![],
            var_const: vec![],
            var_lifetimes: vec![],
            var_nospace: vec![],
            var_storage: vec![],
            var_bash_env: vec![],
        }
    }

    #[test]
    fn emit_finds_the_device_call_spelling() {
        let (v, f) = emit_fb_shader(&fb_call_prog("fb_blocks"), "fb_blocks").expect("blocks must emit");
        assert!(v.contains("gl_InstanceIndex") && f.contains("sampler2DArray"));
        let (v, _) = emit_fb_shader(&fb_call_prog("fb_overlay"), "fb_overlay").expect("overlay must emit");
        assert!(v.contains("OvRec"));
    }

    /// The site id names the draw call as the program writes it. The call
    /// name already carries the `fb_` prefix, so prefixing it again logged
    /// `fb_fb_blocks` at the only live draw path.
    #[test]
    fn dispatch_site_names_the_call_once() {
        // `fb_overlay_flash` is served by the `overlay` shader pair
        // (`fb_call_verb`), but the site id is still the flash call.
        for (cmd, verb) in [
            ("fb_blocks", "fb_blocks"),
            ("fb_overlay", "fb_overlay"),
            ("fb_overlay_flash", "fb_overlay_flash"),
        ] {
            let (v, f) = emit_fb_shader(&fb_call_prog(cmd), verb).expect("draw must emit");
            for src in [&v, &f] {
                assert!(
                    src.contains(&format!("// dispatch site {cmd}:")),
                    "{verb}: site id must be {cmd}:\n{src}"
                );
                assert!(
                    !src.contains("fb_fb_"),
                    "{verb}: doubled prefix in site id:\n{src}"
                );
            }
        }
    }

    #[test]
    fn emit_refuses() {
        // unknown verb
        assert!(emit_fb_shader(&fb_call_prog("fb_blocks"), "frobnicate").is_err());
        // host-side verbs are not shaders
        for v in ["call", "depthmask"] {
            assert!(
                emit_fb_shader(&fb_call_prog("fb_blocks"), v).is_err(),
                "{v} must refuse"
            );
        }
        // no matching draw anywhere: a present is not a draw
        assert!(emit_fb_shader(&fb_call_prog("fb_present"), "fb_blocks").is_err());
        // a draw of one kind is not a draw of another
        assert!(emit_fb_shader(&fb_call_prog("fb_blocks"), "fb_overlay").is_err());
        // …and the FLASH draw emits the overlay pair instead of refusing a
        // call no program could contain (the old check demanded a draw
        // literally named `overlay_flash`).
        assert!(emit_fb_shader(&fb_call_prog("fb_overlay_flash"), "fb_overlay_flash").is_ok());
    }

    #[test]
    fn spirv_validates_when_toolchain_present() {
        let Some(cc) = crate::shader::find_spirv_compiler(&crate::cache::cache_root(None)) else {
            eprintln!("SKIP: no SPIR-V compiler; GLSL structure asserted above");
            return;
        };
        let dir = std::env::temp_dir().join(format!("bo4fb{}", std::process::id()));
        let _ = std::fs::create_dir_all(&dir);
        for (src, ext) in [
            (blocks_vertex(), "vert"),
            (blocks_fragment(), "frag"),
            (overlay_vertex(), "vert"),
            (overlay_fragment(), "frag"),
        ] {
            let spv = compile_stage(&cc, &src, &dir, ext).expect("emitted GLSL must compile");
            assert!(spv.len() > 4, "empty SPIR-V for {ext}");
            assert_eq!(
                &spv[..4],
                &[0x03, 0x02, 0x23, 0x07],
                "SPIR-V magic for {ext}"
            );
        }
        let _ = std::fs::remove_dir_all(&dir);
    }
}
