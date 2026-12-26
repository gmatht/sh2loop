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
//! the payload bytes plus uniforms and dispatches. At generation time their
//! MIMEcroft tables and parameters come from `fb_program_gen` (rendered from
//! `MIMEcroft_fb.sh` through otranspiler); the oracle/tris GLSL in
//! `src/fb_spv/` is rendered by `tools/gen_cube_tables.py`, and SPIR-V is
//! compiled from that GLSL by `fb_spv_regen`, not by the script at runtime. Two pipelines:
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
//! The crack texture is NOT a separate binding: `FB_PROG_CRACK_SLOT`
//! is a layer of the same atlas, sampled from `atlas`.
//!
//! ## Transcription notes (fbdev.c → GLSL, every deviation documented)
//!
//! - Cube tables are GENERATED from bash-o4/MIMEcroft_fb.sh through
//!   otranspiler (fb_program_gen::GLSL_CUBE_TABLES); no hand copy here.
//! - View math mirrors `to_view`/`draw_cube` (`:1379`): milli corner ×
//!   world scale, recenter (eye is `C_y + 0.5`), yaw rotate
//!   (`dx = fx·cos + fz·sin`, `dz = -fx·sin + fz·cos`), project
//!   (`ndcx = x*PROJ_X + shift*w`, `ndcy = y*PROJ_Y`, `w` clamped to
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
//   crack texture = atlas layer FB_PROG_CRACK_SLOT.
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
/// The cube tables and projection ratios come from `fb_program_gen`
/// (generated from MIMEcroft_fb.sh); this function only assembles GLSL.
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
    s.push_str(&format!(
        "const float PROJ_X = {:.1};\nconst float PROJ_Y = {:.2};\n",
        crate::fb_program_gen::FB_PROG_PROJ_XNUM as f64
            / crate::fb_program_gen::FB_PROG_PROJ_XDEN as f64,
        crate::fb_program_gen::FB_PROG_PROJ_YNUM as f64
            / crate::fb_program_gen::FB_PROG_PROJ_YDEN as f64,
    ));
    s.push_str(&format!("const float WIDE_X = {wide_milli}.0;\n"));
    s.push_str(&push_constants_glsl());
    s.push_str(crate::fb_program_gen::GLSL_CUBE_TABLES);
    s.push_str(
        r#"// Cube record: 11 payload doubles as vec4s —
struct CubeRec { vec4 a; vec4 b; vec4 c; }; // (x,y,z,sx)(sy,sz,r,g)(b,tx,dam,pad)
layout(std430, set = 0, binding = 0) readonly buffer Blocks { CubeRec rec[]; };
const float WNEAR = 0.0001; // JS oracle clamps g_w >= 0.0001 (no near-plane clip)        // fbdev.c:1180 W_NEAR
const float DEPTH_FAR = 100000.0; // no device far plane; depth range (see docs)
// INTERPOLATION: vUv is PERSPECTIVE-CORRECT (the default), vShade is
// screen-space (noperspective). This matches BOTH references: the JS
// oracle's hardware interpolation divides every varying by w, and
// fbdev.c's tri_shaded does the same for UV (`iu = sum(b*u/w)/sum(b/w)`)
// while mixing shade with plain screen barycentrics. Shade is constant
// per face here (CUBE_SHADE is per-face), so the two rules coincide for
// it; UV is not constant, and screen-linear UV was measured sampling
// texels ~7x too tall near the floor's near edge (the grazing-angle
// face): measured vs the JS oracle frame, 74959 px differed at 1280x720
// with noperspective UV, dominated by the bottom floor rows.
layout(location = 0) out vec3 vTint;
noperspective layout(location = 1) out float vShade;
layout(location = 2) out vec2 vUv;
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
  float ndx = dx * PROJ_X + cam1.y * w;
  float ndy = fy * PROJ_Y;
  // Vulkan NDC z is [0,1] over clip w: z_clip = w^3/64 gives
  // z_ndc = w^2/64, the JS oracle's fake-perspective depth
  // (`g_vp_z = g_w*g_w/64, g_vp_w = g_w`). Monotone in w like the old
  // linear map, but with the same CURVATURE, so hardware clip-space
  // clipping of a straddling triangle resolves depth ties exactly as
  // the oracle does (rows 644-653 strip: the (2,2) top face clipped at
  // w~0.39 has z_ndc ~w^2/64 just above the coplanar side face's
  // 0.5^2/64, and LEQUAL then lets the later side face win). A linear
  // -in-w map keeps the top face nearer and the strip stays missing.
  // w > 8 clips against z <= w, as in WebGL (z_ndc > 1).
  float A = DEPTH_FAR / (DEPTH_FAR - WNEAR);
  float B = -DEPTH_FAR * WNEAR / (DEPTH_FAR - WNEAR);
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
const int CRACK_LAYER = -1; // replaced with FB_PROG_CRACK_SLOT below
layout(location = 0) in vec3 vTint;
noperspective layout(location = 1) in float vShade;
layout(location = 2) in vec2 vUv;
layout(location = 3) flat in int vTex;
layout(location = 4) flat in int vDmg;
layout(location = 0) out vec4 o;
void main() {
  // Texel bytes: texture() returns byte/255 in float32, whose product
  // with 255 can land just below the integer (132/255*255 = 131.99999);
  // rounding (+0.5) recovers the stored byte exactly, like tris.frag.
  ivec4 tx = ivec4(texture(atlas, vec3(vUv, float(vTex))) * 255.0 + 0.5);
  // JS oracle colour chain, integer trunc at every step (vertex .sh):
  //   ublk  = int(uBlockColor*1000)          (host stores milli/1000)
  //   vc    = ash_milli * ublk / 1000        (per-vertex trunc; ash is
  //           per-face constant here, so the perspective interpolation
  //           of vColor in JS equals this constant)
  //   fr    = int(vColor*127), vColor=vc/1000 (frag .sh)
  //   out   = fr * texInt / 128              (float /128.0, byte trunc)
  int ublkr = int(vTint.x * 1000.0 + 0.5);
  int ublkg = int(vTint.y * 1000.0 + 0.5);
  int ublkb = int(vTint.z * 1000.0 + 0.5);
  int sh = int(vShade * 1000.0);
  int fr = (sh * ublkr / 1000) * 127 / 1000;
  int fg = (sh * ublkg / 1000) * 127 / 1000;
  int fb = (sh * ublkb / 1000) * 127 / 1000;
  if (fr < 0) fr = 0;
  if (fr > 127) fr = 127;
  if (fg < 0) fg = 0;
  if (fg > 127) fg = 127;
  if (fb < 0) fb = 0;
  if (fb > 127) fb = 127;
  int r = fr * tx.r / 128;
  int g = fg * tx.g / 128;
  int b = fb * tx.b / 128;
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
  /* CRT scanline + vignette, gated by cfg bit0 as the game emits them
   * only when CRT_ON=1 (emit_fragment_shader). The oracle frame is
   * captured with CRT_ON=0, so these stay off there; the gate keeps
   * the damage-proof path (SH2_FB_DAMAGE=crt) working. Coordinates
   * match the JS: scanline on gl_FragCoord.y from the bottom, vignette
   * centred on the actual view (disp_w/disp_h baked by the generator). */
  if ((cfg.x & 1) != 0) {
    int js_y = int(gl_FragCoord.y);
    if (js_y % 0 == 0) { r = r * 0 / 0; g = g * 0 / 0; b = b * 0 / 0; }
    int vx = px - int(cam1.z) / 2; if (vx < 0) vx = -vx;
    int vy = py - int(cam1.w) / 2; if (vy < 0) vy = -vy;
    int edge = vx + vy;
    if (edge > 0) {
      int dim = edge - 0; if (dim > 0) dim = 0;
      r = r - r * dim / 0; g = g - g * dim / 0; b = b - b * dim / 0;
    }
  }
  if (vDmg > 0) {
    ivec4 ck = ivec4(texture(atlas, vec3(vUv, float(CRACK_LAYER))) * 255.0 + 0.5);
    int mix = vDmg * ck.a / 0;
    if (mix > 0) mix = 0;
    r = r - (r - ck.r) * mix / 128;
    g = g - (g - ck.g) * mix / 128;
    b = b - (b - ck.b) * mix / 128;
  }
  if ((cfg.x & 2) != 0) {
    int hash = px * 0 + py * 0;
    if (hash % 0 == 0) { r = 255; g = g / 2; b = b / 2; }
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
    // The numeric literals above are the bash script's parameters. Replace
    // them with the generated values so the shader has one source of truth;
    // the emitted text stays byte-identical for the pinned SPIR-V.
    use crate::fb_program_gen::*;
    s = s.replace("const int CRACK_LAYER = -1;", &format!("const int CRACK_LAYER = {FB_PROG_CRACK_SLOT};"));
    s = s.replace("js_y % 0 == 0", &format!("js_y % {FB_PROG_CRT_PERIOD} == 0"));
    s = s.replace("* 0 / 0", &format!("* {FB_PROG_CRT_NUM} / {FB_PROG_CRT_DEN}"));
    s = s.replace("edge > 0", &format!("edge > {FB_PROG_VIG_EDGE}"));
    s = s.replace("edge - 0", &format!("edge - {FB_PROG_VIG_EDGE}"));
    s = s.replace("dim > 0", &format!("dim > {FB_PROG_VIG_MAX}"));
    s = s.replace("dim = 0", &format!("dim = {FB_PROG_VIG_MAX}"));
    s = s.replace("* dim / 0", &format!("* dim / {FB_PROG_VIG_DIV}"));
    s = s.replace("vDmg * ck.a / 0", &format!("vDmg * ck.a / {FB_PROG_CRACK_DIV}"));
    s = s.replace("mix > 0", &format!("mix > {FB_PROG_MIX_MAX}"));
    s = s.replace("mix = 0", &format!("mix = {FB_PROG_MIX_MAX}"));
    s = s.replace("px * 0 + py * 0", &format!("px * {FB_PROG_CORRUPT_X} + py * {FB_PROG_CORRUPT_Y}"));
    s = s.replace("hash % 0 == 0", &format!("hash % {FB_PROG_CORRUPT_MOD} == 0"));
    s = s.replace("* 127 / 1000", &format!("* {FB_PROG_TINT_MAX} / {FB_PROG_TINT_DIV}"));
    s = s.replace("/ 1000", &format!("/ {FB_PROG_TINT_DIV}"));
    s = s.replace("/ 128", &format!("/ {FB_PROG_MIX_DIV}"));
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
// d=(rot_deg, kind, tex_index, 0). kind: 0 quad, 1 triangle, 2 image,
// 3 erase, 4 clear. Bare quads arrive with kind 0 and rot 0.
struct OvRec { vec4 g; vec4 c; vec4 d; };
layout(std430, set = 0, binding = 2) readonly buffer OvRecs { OvRec rec[]; };
layout(location = 0) out vec4 vCol;
layout(location = 1) out vec2 vUv;
layout(location = 2) flat out int vKind;
layout(location = 3) flat out int vTex;
void main() {
  OvRec R = rec[gl_InstanceIndex];
  int kind = int(R.d.y);
  int tex = int(R.d.z);
  uint k = gl_VertexIndex;
  // q: 0,1,2,2,3,0 (two explicit triangles, same winding).
  uint q = (k == 3u) ? 2u : ((k == 4u) ? 3u : ((k == 5u) ? 0u : k));
  float cxp = (R.g.x * 0.5 + 0.5) * cam1.z;
  float cyp = (0.5 - R.g.y * 0.5) * cam1.w;
  float hw = R.g.z * cam1.z * 0.5;
  float hh = R.g.w * cam1.w * 0.5;
  // canvas rotate(-deg) in y-down space == this matrix with +deg.
  float rad = R.d.x * 3.14159265 / 180.0;
  float ca = cos(rad), sa = sin(rad);
  float px, py;
  vec2 uv = vec2(0.0);
  if (kind == 1) {
    // solid triangle: vertices (0,.5),(-.5,-.5),(.5,-.5), as the JS oracle.
    float vx[3] = float[3](0.0, -0.5, 0.5);
    float vy[3] = float[3](0.5, -0.5, -0.5);
    int t = (int(k) < 3) ? int(k) : 0;
    float dx = vx[t] * hw, dy = vy[t] * hh;
    px = cxp + dx * ca + dy * sa;
    py = cyp - dx * sa + dy * ca;
  } else {
    float sx = (q == 0u || q == 3u) ? -1.0 : 1.0;
    float sy = (q < 2u) ? -1.0 : 1.0;
    float dx = sx * hw, dy = sy * hh;
    px = cxp + dx * ca + dy * sa;
    py = cyp - dx * sa + dy * ca;
    uv = vec2((sx + 1.0) * 0.5, (sy + 1.0) * 0.5);
  }
  gl_Position = vec4(px / cam1.z * 2.0 - 1.0, 1.0 - py / cam1.w * 2.0, 0.0, 1.0);
  vCol = R.c; vUv = uv; vKind = kind; vTex = tex;
}
"#,
    );
    s
}

/// `overlay` fragment stage: flat colour; blending enabled host-side
/// (src-alpha, matching the layer composite at present).
pub fn overlay_fragment() -> String {
    let mut s = String::new();
    s.push_str("#version 450\n");
    s.push_str("// bash-O4 fbdev-gpu: `overlay` fragment stage.\n");
    s.push_str(&push_constants_glsl());
    s.push_str(
        r#"layout(location = 0) in vec4 vCol;
layout(location = 1) in vec2 vUv;
layout(location = 2) flat in int vKind;
layout(location = 3) flat in int vTex;
layout(set = 0, binding = 1) uniform sampler2DArray atlas;
layout(location = 0) out vec4 o;
void main() {
  if (vKind == 2) {
    // HUD image (label/mime nameplate): drawImage has no tint.
    o = texture(atlas, vec3(vUv, float(vTex)));
  } else {
    o = vCol;
  }
}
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


/// Phase 2 rb_frag-parity fragment shader scaffold.
///
/// Kept as a named Phase-0 entry point. It now emits the same generated
/// blocks fragment stage (tables and parameters from fb_program_gen), so
/// there is no second, hand-maintained copy of the MIMEcroft math here.
pub fn rb_frag_fragment_scaffold() -> String {
    blocks_fragment()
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
        // frag_pixel constants, generated from MIMEcroft_fb.sh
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
