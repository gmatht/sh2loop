#version 450
// Fragment stage for the hardware-triangle oracle-VS path.
// Colour chain VERBATIM from the oracle FS
// (~/src/jcmd/www/examples/mimecroft-frag.glsl): int(vColor*127),\n// int(tex*255), /128.0, damage blend, corrupt hash, then the\n// 0..255 pack — with the three mechanical Vulkan adaptations:\n//   (1) two sampler2D -> one sampler2DArray (slot = vTex, crack = 9);\n//   (2) texture2D(u, fract(vUv)) -> texture(atlas, vec3(fract(..), slot));\n//   (3) the host target is 180-degree rotated for readback, so the\n//       fragment maps back with vw-1-gx / vh-1-gy (the scanline/\n//       corrupt/vignette rules run on the un-rotated pixel, as the\n//       oracle FS runs them on gl_FragCoord).
// The oracle FS's unconditional scanline/vignette/corrupt are
// DISABLED here (gated on cfg bits): the oracle frames are captured
// with those effects off (verified: gpu0/tris frame row means show
// no 1-in-6 bulge and match the oracle), and the legacy blocks FS
// gates them the same way. Depth is written as gl_FragDepth from the
// screen-linear z_ndc (tris/oracle rule): quantize (z+1)/2 to 24-bit.
layout(push_constant) uniform PC {
  vec4 cam;   // [uCamPos.xyz, uCamYaw]
  vec4 misc;  // [uCamShift, cfg(flags), vw, vh]
} pc;

layout(set = 0, binding = 1) uniform sampler2DArray atlas;
const int CRACK_LAYER = 9; // fbdev.c CRACK_TEX (crack lives in the atlas)

layout(location = 0) in vec4 vColor;
layout(location = 1) in vec4 vUvW;
layout(location = 2) flat in int vTex;
layout(location = 3) flat in int vDmg;
layout(location = 4) flat in ivec3 vWide;
layout(location = 5) flat in ivec3 vObj;
layout(location = 6) flat in ivec3 vVc;   // vc milli ints (flat, exact)
layout(location = 7) noperspective in float vDepth;
layout(location = 8) flat in dvec3 vPlane;
layout(location = 0) out vec4 o;

void main() {
    int cfg = int(pc.misc.y);
    int vw = int(pc.misc.z);
    int vh = int(pc.misc.w);
    // Un-rotate: target pixel (gx,gy) is device pixel (vw-1-gx, vh-1-gy).
    int g_frag_x = vw - 1 - int(gl_FragCoord.x);
    int g_frag_y = vh - 1 - int(gl_FragCoord.y);
    float g_fr;
    float g_fg;
    float g_fb;
    float g_r;
    float g_g;
    float g_b;
    int g_scan;
    float g_mix;
    int g_hash;
    int g_corrupt;
    int g_vx;
    int g_vy;
    int g_edge;
    int g_dim;

    // vColor is constant per face, but this ICD's perspective interp
    // of a constant 1.0 lands at 0.99999994, and int(*127) then gives
    // 126 where the oracle (exact interp) gives 127 (measured by
    // probe: fr=(126,126,126) on a vc=1000 grass top). The VS still
    // computes g_vc_* verbatim; pass those ints flat and truncate
    // vc*127/1000 in integer — the same chain tris.frag uses.
    g_fr = float((vVc.r * 127) / 1000);
    g_fg = float((vVc.g * 127) / 1000);
    g_fb = float((vVc.b * 127) / 1000);

// BLOCKED TEXELS: GPU-vs-oracle differing pixels that cannot be closed on llvmpipe.
// Size 320x240: 24 blocked texels. Gate bash-o4/tools/check_js_gpu_parity.sh keeps ALLOW=0 (honest baseline).
// Reason (all): rasterizer-interpolation difference. The interpolated UV lands within ~6 Q-units
// (Q: 65536 = 1.0 UV, 2048 Q = 1 texel) of a texel boundary on one axis; SwiftShader's
// perspective-correct rasterizer selects the adjacent texel, while this shader floors to the
// base texel. A round-if-near-boundary rule closes these but regresses the 4 near-boundary
// pixels on tris 6/288 (320x240) that SwiftShader floors, so no single uniform texel-
// selection rule reaches 0 differing pixels on llvmpipe.
// BLOCKED 320x240 (x=2, y=187) tri=31: interpolated UV u is 0.476 Q (0.000233 texel) from a texel boundary (val=2047.524); SwiftShader rasterizer rounds up to next texel; oracle offsets [[1, 0]], gpu offsets [[0, 0], [-1, 1]].
// BLOCKED 320x240 (x=9, y=184) tri=31: interpolated UV u is 0.580 Q (0.000283 texel) from a texel boundary (val=2047.420); SwiftShader rasterizer rounds up to next texel; oracle offsets [[1, 0]], gpu offsets [[0, 0], [-1, 1]].
// BLOCKED 320x240 (x=11, y=155) tri=289: interpolated UV v is 0.235 Q (0.000115 texel) from a texel boundary (val=2047.765); SwiftShader rasterizer rounds up to next texel; oracle offsets [[-1, 0], [0, 1]], gpu offsets [[0, 0], [1, 0]].
// BLOCKED 320x240 (x=16, y=181) tri=31: interpolated UV u is 0.694 Q (0.000339 texel) from a texel boundary (val=2047.306); SwiftShader rasterizer rounds up to next texel; oracle offsets [[1, 0]], gpu offsets [[0, -1], [0, 0], [1, 1]].
// BLOCKED 320x240 (x=21, y=154) tri=289: interpolated UV v is 0.695 Q (0.000339 texel) from a texel boundary (val=2047.305); SwiftShader rasterizer rounds up to next texel; oracle offsets [[0, 1]], gpu offsets [[0, 0], [-1, 1]].
// BLOCKED 320x240 (x=23, y=160) tri=31: interpolated UV u is 2.576 Q (0.001258 texel) from a texel boundary (val=2045.424); SwiftShader rasterizer rounds up to next texel; oracle offsets [[1, 0]], gpu offsets [[0, 0]].
// BLOCKED 320x240 (x=23, y=178) tri=31: interpolated UV u is 0.820 Q (0.000400 texel) from a texel boundary (val=2047.180); SwiftShader rasterizer rounds up to next texel; oracle offsets [[1, 0]], gpu offsets [[0, 0], [0, 1]].
// BLOCKED 320x240 (x=30, y=175) tri=31: interpolated UV u is 0.959 Q (0.000468 texel) from a texel boundary (val=2047.041); SwiftShader rasterizer rounds up to next texel; oracle offsets [[1, 0]], gpu offsets [[0, 0], [0, 1]].
// BLOCKED 320x240 (x=37, y=172) tri=31: interpolated UV u is 1.114 Q (0.000544 texel) from a texel boundary (val=2046.886); SwiftShader rasterizer rounds up to next texel; oracle offsets [[1, 0]], gpu offsets [[0, 0]].
// BLOCKED 320x240 (x=37, y=187) tri=31: interpolated UV u is 0.422 Q (0.000206 texel) from a texel boundary (val=2047.578); SwiftShader rasterizer rounds up to next texel; oracle offsets [[1, 0]], gpu offsets [[0, 0]].
// BLOCKED 320x240 (x=37, y=214) tri=31: interpolated UV u is 0.054 Q (0.000026 texel) from a texel boundary (val=0.054); SwiftShader rasterizer rounds down to prev texel; oracle offsets [[-1, -1], [0, 0], [1, 0]], gpu offsets [[-1, 0]].
// BLOCKED 320x240 (x=44, y=160) tri=31: interpolated UV u is 2.270 Q (0.001108 texel) from a texel boundary (val=2045.730); SwiftShader rasterizer rounds up to next texel; oracle offsets [[1, 0]], gpu offsets [[0, 0]].
// BLOCKED 320x240 (x=44, y=169) tri=31: interpolated UV u is 1.288 Q (0.000629 texel) from a texel boundary (val=2046.712); SwiftShader rasterizer rounds up to next texel; oracle offsets [[1, 0]], gpu offsets [[0, 0]].
// BLOCKED 320x240 (x=51, y=166) tri=31: interpolated UV u is 1.484 Q (0.000725 texel) from a texel boundary (val=2046.516); SwiftShader rasterizer rounds up to next texel; oracle offsets [[1, 0]], gpu offsets [[0, 0]].
// BLOCKED 320x240 (x=58, y=163) tri=30: interpolated UV u is 1.526 Q (0.000745 texel) from a texel boundary (val=2046.474); SwiftShader rasterizer rounds up to next texel; oracle offsets [[1, 0]], gpu offsets [[0, 0]].
// BLOCKED 320x240 (x=65, y=160) tri=30: interpolated UV u is 1.425 Q (0.000696 texel) from a texel boundary (val=2046.575); SwiftShader rasterizer rounds up to next texel; oracle offsets [[1, 0]], gpu offsets [[0, 0]].
// BLOCKED 320x240 (x=72, y=157) tri=30: interpolated UV u is 1.309 Q (0.000639 texel) from a texel boundary (val=2046.691); SwiftShader rasterizer rounds up to next texel; oracle offsets [[1, 0], [-1, 1]], gpu offsets [[0, 0]].
// BLOCKED 320x240 (x=72, y=187) tri=31: interpolated UV u is 0.368 Q (0.000180 texel) from a texel boundary (val=2047.632); SwiftShader rasterizer rounds up to next texel; oracle offsets [[1, 0]], gpu offsets [[0, 0], [1, 1]].
// BLOCKED 320x240 (x=79, y=154) tri=30: interpolated UV u is 1.172 Q (0.000572 texel) from a texel boundary (val=2046.828); SwiftShader rasterizer rounds up to next texel; oracle offsets [[1, 0]], gpu offsets [[0, 0], [1, 1]].
// BLOCKED 320x240 (x=86, y=160) tri=30: interpolated UV u is 0.695 Q (0.000339 texel) from a texel boundary (val=2047.305); SwiftShader rasterizer rounds up to next texel; oracle offsets [[1, 0]], gpu offsets [[0, 0], [1, 1]].
// BLOCKED 320x240 (x=107, y=160) tri=30: interpolated UV u is 0.201 Q (0.000098 texel) from a texel boundary (val=2047.799); SwiftShader rasterizer rounds up to next texel; oracle offsets [[1, 0]], gpu offsets [[0, 0]].
// BLOCKED 320x240 (x=283, y=171) tri=5: interpolated UV u is 3.683 Q (0.001799 texel) from a texel boundary (val=2044.317); SwiftShader rasterizer rounds up to next texel; oracle offsets [[1, 0], [1, 1]], gpu offsets [[0, 0]].
// BLOCKED 320x240 (x=289, y=175) tri=5: interpolated UV u is 0.802 Q (0.000391 texel) from a texel boundary (val=2047.198); SwiftShader rasterizer rounds up to next texel; oracle offsets [[1, 0]], gpu offsets [[0, 0], [0, 1]].
// BLOCKED 320x240 (x=304, y=165) tri=4: interpolated UV u is 5.209 Q (0.002543 texel) from a texel boundary (val=2042.791); SwiftShader rasterizer rounds up to next texel; oracle offsets [[1, 0]], gpu offsets [[0, 0]].

    vec2 uv = vUvW.xy;
    // Fix f32 perspective-interp rounding: when uv is infinitesimally below an
    // integer (exact edge), fract() wraps to ~1.0 and selects the wrong texel
    // row/col (measured: tri52 top edge v=0 -> iv 31 instead of 0). Only nudge
    // the wrap-around case; a genuine near-1.0 value stays near 1.0.
    vec2 uvf = fract(uv);
    if (uvf.x > 0.999999 && fract(uv.x + 0.00002) < 0.0001) uvf.x = 0.0;
    if (uvf.y > 0.999999 && fract(uv.y + 0.00002) < 0.0001) uvf.y = 0.0;
    // Depth: evaluate the geometry-stage plane at the logical pixel
    // centre (see oracleclip.geom.glsl). This is the tris/adq rule:
    // zndc = A*sx + B*sy + C over 1/256-snapped primitive vertices,
    // quantized to 24-bit UNORM. It replaces the noperspective f32
    // interpolation of vDepth, which rounded class-A depth ties the
    // wrong way on llvmpipe (tri83/85 moved one quantum above tri74
    // at x=106). Proven offline to match tris/adq dq at every
    // covered pixel at 1280x720 and 320x240.
    double sx = double(vw - 1 - int(gl_FragCoord.x)) + 0.5;
    double sy = double(vh - 1 - int(gl_FragCoord.y)) + 0.5;
    double depthZ = vPlane.x * sx + vPlane.y * sy + vPlane.z;
    vec4 _tex = texture(atlas, vec3(uvf, float(vTex)));
    // Texel bytes: round to the stored byte first.
    vec3 texb = floor(_tex.rgb * 255.0 + 0.5);
    g_r = (g_fr * texb.r) / 128.0;
    g_g = (g_fg * texb.g) / 128.0;
    g_b = (g_fb * texb.b) / 128.0;
    g_scan = int(mod(float(g_frag_y), 6.0));
    if ((cfg & 1) != 0) {
      if ((g_scan == 0)) {
          g_r = (g_r * 0.9);
          g_g = (g_g * 0.9);
          g_b = (g_b * 0.9);
      }
    }
    if ((vDmg > 0)) {
        vec4 _crack = texture(atlas, vec3(fract(uv), float(CRACK_LAYER)));
        g_mix = min(((float(vDmg) * float(int(_crack.a * 127.0))) / 4.0), 127.0);
        g_r = (g_r - (((g_r - float(int(_crack.r * 127.0)))) * (g_mix / 128.0)));
        g_g = (g_g - (((g_g - float(int(_crack.g * 127.0)))) * (g_mix / 128.0)));
        g_b = (g_b - (((g_b - float(int(_crack.b * 127.0)))) * (g_mix / 128.0)));
    }
    if ((cfg & 2) != 0) {
      g_hash = (((g_frag_x * 7)) + ((g_frag_y * 13)));
      g_corrupt = int(mod(float(g_hash), 97.0));
      if ((g_corrupt == 0)) {
          g_r = 255.0;
          g_g = (g_g * 0.5);
          g_b = (g_b * 0.5);
      }
    }
    g_vx = (g_frag_x - 400);
    g_vy = (g_frag_y - 300);
    if ((g_vx < 0)) {
        g_vx = (0 - g_vx);
    }
    if ((g_vy < 0)) {
        g_vy = (0 - g_vy);
    }
    g_edge = (g_vx + g_vy);
    if ((cfg & 1) != 0) {
      if ((g_edge > 450)) {
          g_dim = (g_edge - 450);
          if ((g_dim > 30)) {
              g_dim = 30;
          }
          g_r = (g_r - ((g_r * float(g_dim)) / 256.0));
          g_g = (g_g - ((g_g * float(g_dim)) / 256.0));
          g_b = (g_b - ((g_b * float(g_dim)) / 256.0));
      }
    }
    // Depth: screen-linear z_ndc, quantized to 24-bit UNORM (tris/oracle).
    double wd = (depthZ + 1.0) * 0.5;
    wd = floor(wd * 16777216.0 + 0.5) / 16777216.0;
    gl_FragDepth = clamp(float(wd), 0.0, 1.0);
    o = vec4(floor(max(g_r, 0.0)) / 255.0, floor(max(g_g, 0.0)) / 255.0, floor(max(g_b, 0.0)) / 255.0, 1.0);
}

