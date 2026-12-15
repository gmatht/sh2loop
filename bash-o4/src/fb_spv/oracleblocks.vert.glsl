#version 450
// Hardware-triangle blocks VS: the FULL oracle vertex program
// (~/src/jcmd/www/examples/mimecroft-vertex.glsl) verbatim —
// every expression, division form, +0.0 and the overlay branch as
// written — with only mechanical Vulkan plumbing changed:
// attributes/uniforms -> CubeRec SSBO + gl_VertexIndex tables,
// camera/objPos/scale/color/overlay -> push constants per record.
// Mirroring here would change operation order? (none needed: the
// target is fed negated x/y so readback lands unmirrored — see
// fb_draw.rs draw_blocks_hw — the VS itself is untouched).
// UV is NOT here: the fragment stage re-derives it exactly as the
// oracle FS does (fract(vUv)), fed by flat varyings below.
layout(push_constant) uniform PC {
  vec4 cam;   // [uCamPos.xyz, uCamYaw]
  vec4 misc;  // [uCamShift, cfg, vw, vh]  (cfg/vw/vh filled by host for frag use)
} pc;

struct CubeRec { vec4 a; vec4 b; vec4 c; }; // (x,y,z,sx)(sy,sz,r,g)(b,tx,dam,pad)
layout(std430, set = 0, binding = 0) readonly buffer Blocks { CubeRec rec[]; };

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
// Per-corner UVs. Faces 0-2 (corners 0-11) run the main diagonal;
// faces 3-5 (corners 12-23) run the anti-diagonal fan, matching
// fb_draw.rs build_tris_from_blocks CUBE_UV (measured against the
// parity fixture: e.g. tri78 corner12 pos(-500,-500,-500) carries
// uv(1,1), corner13 (500,-500,-500) uv(0,1)). The previous table
// here repeated the face 0-2 pattern for corners 12-23, which
// mirrored UVs on every shade-600/800 face (left-band residual).
const vec2 CUBE_UV[24] = vec2[24](
  vec2(0, 0), vec2(1, 0), vec2(1, 1), vec2(0, 1),
  vec2(0, 0), vec2(1, 0), vec2(1, 1), vec2(0, 1),
  vec2(0, 0), vec2(1, 0), vec2(1, 1), vec2(0, 1),
  vec2(1, 1), vec2(0, 1), vec2(0, 0), vec2(1, 0),
  vec2(0, 1), vec2(0, 0), vec2(1, 0), vec2(1, 1),
  vec2(1, 1), vec2(1, 0), vec2(0, 0), vec2(0, 1));

layout(location = 0) out vec4 vColor;
layout(location = 1) out vec4 vUvW;
layout(location = 2) flat out int vTex;
layout(location = 3) flat out int vDmg;
layout(location = 4) flat out ivec3 vWide; // (uscx, uscz, wide?1:0) as milli ints
layout(location = 5) flat out ivec3 vObj;  // uop milli (positions x1000)
layout(location = 6) flat out ivec3 vVc;   // (g_vc_r,g_vc_g,g_vc_b) milli ints, flat
layout(location = 7) noperspective out float vZndc; // screen-linear z_ndc for oracle/tris depth rule
void main() {
    int g_ap_x;
    int g_ap_y;
    int g_ap_z;
    int g_ash_b;
    int g_ash_g;
    int g_ash_r;
    int g_auv_u;
    int g_auv_v;
    float g_c;
    float g_cx;
    float g_cy;
    float g_cz;
    float g_dx;
    float g_dy;
    float g_dz;
    float g_rad;
    float g_relx;
    float g_rely;
    float g_relz;
    float g_s;
    int g_ublk_b;
    int g_ublk_g;
    int g_ublk_r;
    int g_ucp_x;
    int g_ucp_y;
    int g_ucp_z;
    int g_ucs;
    int g_ucy_m;
    int g_uop_x;
    int g_uop_y;
    int g_uop_z;
    int g_uov;
    int g_usc_x;
    int g_usc_y;
    int g_usc_z;
    int g_vc_a;
    int g_vc_b;
    int g_vc_g;
    int g_vc_r;
    float g_vp_w;
    float g_vp_x;
    float g_vp_y;
    float g_vp_z;
    int g_vu_u;
    int g_vu_v;
    float g_w;
    float g_wx;
    float g_wy;
    float g_wz;

    uint cube = gl_InstanceIndex;
    uint k = gl_VertexIndex;
    uint vi = uint(CUBE_I[k]);
    CubeRec R = rec[cube];
    vec3 aPosition = vec3(CUBE_P[vi * 3u], CUBE_P[vi * 3u + 1u], CUBE_P[vi * 3u + 2u]) / 1000.0;
    vec3 aShade = vec3(float(CUBE_SHADE[vi])) / 1000.0;
    vec2 aUv = CUBE_UV[vi];
    vec3 uCamPos = pc.cam.xyz;
    float uCamYaw = pc.cam.w;
    float uCamShift = pc.misc.x;
    vec3 uObjPos = R.a.xyz;
    vec3 uScale = vec3(R.a.w, R.b.x, R.b.y);
    vec3 uBlockColor = vec3(R.b.z, R.b.w, R.c.x);
    float uOverlay = 0.0;

    g_ap_x = int(aPosition.x * 1000.0);
    g_ap_y = int(aPosition.y * 1000.0);
    g_ap_z = int(aPosition.z * 1000.0);
    g_ash_r = int(aShade.r * 1000.0);
    g_ash_g = int(aShade.g * 1000.0);
    g_ash_b = int(aShade.b * 1000.0);
    g_auv_u = int(aUv.x * 1000.0);
    g_auv_v = int(aUv.y * 1000.0);
    g_ucp_x = int(uCamPos.x * 1000.0);
    g_ucp_y = int(uCamPos.y * 1000.0);
    g_ucp_z = int(uCamPos.z * 1000.0);
    g_ucy_m = int(uCamYaw * 1000.0);
    g_ucs = int(uCamShift * 1000.0);
    g_uop_x = int(uObjPos.x * 1000.0);
    g_uop_y = int(uObjPos.y * 1000.0);
    g_uop_z = int(uObjPos.z * 1000.0);
    g_usc_x = int(uScale.x * 1000.0);
    g_usc_y = int(uScale.y * 1000.0);
    g_usc_z = int(uScale.z * 1000.0);
    g_ublk_r = int(uBlockColor.r * 1000.0);
    g_ublk_g = int(uBlockColor.g * 1000.0);
    g_ublk_b = int(uBlockColor.b * 1000.0);
    g_uov = int(uOverlay * 1000.0);
    g_wx = ((((((float(g_ap_x)) * (float(g_usc_x)))) / (1000000.0))) + (((float(g_uop_x)) / (1000.0))));
    g_wy = ((((((float(g_ap_y)) * (float(g_usc_y)))) / (1000000.0))) + (((float(g_uop_y)) / (1000.0))));
    g_wz = ((((((float(g_ap_z)) * (float(g_usc_z)))) / (1000000.0))) + (((float(g_uop_z)) / (1000.0))));
    g_vc_r = (((g_ash_r * g_ublk_r)) / 1000);
    g_vc_g = (((g_ash_g * g_ublk_g)) / 1000);
    g_vc_b = (((g_ash_b * g_ublk_b)) / 1000);
    g_vc_a = 1000;
    if ((g_uov > 500)) {
        g_vp_x = (((g_wx + (((float(g_ucs)) / (1000.0))))) + (0.0));
        g_vp_y = g_wy;
        g_vp_z = ((((float(g_uov)) * (0.0))) - (0.95));
        g_vp_w = ((((float(g_uov)) * (0.0))) + (1.0));
        g_vu_u = 0;
        g_vu_v = 0;
    } else {
        g_cx = ((((float(g_ucp_x)) / (1000.0))) + (0.0));
        g_cy = ((((float(g_ucp_y)) / (1000.0))) + (0.5));
        g_cz = ((((float(g_ucp_z)) / (1000.0))) + (0.0));
        g_dx = (((g_wx - g_cx)) + (0.0));
        g_dy = (((g_wy - g_cy)) + (0.0));
        g_dz = (((g_wz - g_cz)) + (0.0));
        g_rad = ((((float(g_ucy_m)) * (3.14159265))) / (180000.0));
        g_c = ((cos(g_rad)) + (0.0));
        g_s = ((sin(g_rad)) + (0.0));
        g_relx = (((((g_dx * g_c)) + ((g_dz * g_s)))) + (0.0));
        g_rely = g_dy;
        g_relz = ((((((0.0) - ((g_dx * g_s)))) + ((g_dz * g_c)))) + (0.0));
        g_w = ((((0.0) - g_relz)) + (0.0)); if (g_w < 0.0001) g_w = 0.0001;
        g_vp_x = (((((g_relx * (0.7))) + (((((float(g_ucs)) * g_w)) / (1000.0))))) + (0.0));
        g_vp_y = (g_rely * (0.45));
        g_vp_z = (((g_w * g_w)) / (64.0));
        g_vp_w = g_w;
        if ((g_usc_x > 1100)) {
            g_vu_u = (((((g_ap_x * g_usc_x)) / 1000)) + g_uop_x);
            g_vu_v = (((((g_ap_z * g_usc_z)) / 1000)) + g_uop_z);
        } else {
            g_vu_u = g_auv_u;
            g_vu_v = g_auv_v;
        }
    }
    // ONLY output negation, after the full oracle chain: Vulkan's
    // Y-down framebuffer already flips oracle Y, and the mirrored
    // readback flips both axes, so negating X lands unmirrored.
    gl_Position = vec4(0.0 - g_vp_x, g_vp_y, g_vp_z, g_vp_w);
    vColor = vec4(float(g_vc_r) / 1000.0, float(g_vc_g) / 1000.0, float(g_vc_b) / 1000.0, float(g_vc_a) / 1000.0);
    // Oracle UV output (verbatim form):
    // vUv = vec2(float(g_vu_u) / 1000.0, float(g_vu_v) / 1000.0);
    vUvW = vec4(float(g_vu_u) / 1000.0, float(g_vu_v) / 1000.0, 1.0, 0.0);
    vTex = int(R.c.y);
    vDmg = int(R.c.z);
    vWide = ivec3(g_usc_x, g_usc_z, (g_usc_x > 1100) ? 1 : 0);
    vObj = ivec3(int(uObjPos.x * 1000.0), int(uObjPos.z * 1000.0), 0);
    vVc = ivec3(g_vc_r, g_vc_g, g_vc_b);
    // z_ndc = clip_z / clip_w (wc/64 for unclipped). Tris builder stores
    // this per-vertex and the fragment interpolates it screen-linearly
    // then quantizes to 24-bit. Hardware perspective depth differs on
    // the floor/ceiling overlap rows (measured 69k lvp diff). Match tris.
    vZndc = g_vp_z / g_vp_w;
}
