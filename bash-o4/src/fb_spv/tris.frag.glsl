#version 450
#extension GL_EXT_shader_explicit_arithmetic_types_int64 : require
#extension GL_ARB_gpu_shader_fp64 : enable
layout(push_constant) uniform PC {
  int W; int H; int flags; int vw; int vh; int crack;
  int cr; int cg; int cb;
  int pad0; int pad1; int pad2;
} pc;

struct Tri { int64_t v[28]; };
layout(std430, set = 0, binding = 0) readonly buffer Tris { Tri tri[]; };

layout(location = 1) flat in int vTri;
layout(location = 0) out vec4 o;

layout(set = 0, binding = 1) uniform sampler2DArray atlas;

ivec4 atlas_sample(int slot, int64_t uu, int64_t vv) {
  if (slot < 0) return ivec4(255,255,255,255);
  // uu,vv are Q16.16 world units (builder world coords * 65536).
  // Atlas layer size is the max texture size (64 when 64px label textures
  // exist, else 32); the old hardcoded 32 zoomed every 32px texture 2x
  // inside a 64px layer. Query the real extent.
  int ASZ = textureSize(atlas, 0).x;
  if (ASZ <= 0) ASZ = 32;
  int64_t fuq = ((uu % 65536) + 65536) % 65536;
  int64_t fvq = ((vv % 65536) + 65536) % 65536;
  int iu = int(fuq * int64_t(ASZ) / 65536);
  int iv = int(fvq * int64_t(ASZ) / 65536);
  if (iu > ASZ - 1) iu = ASZ - 1;
  if (iv > ASZ - 1) iv = ASZ - 1;
  double fu = (double(iu) + 0.5) / double(ASZ);
  double fv = (double(iv) + 0.5) / double(ASZ);
  vec4 c = texture(atlas, vec3(float(fu), float(fv), float(slot)));
  return ivec4(c * 255.0 + 0.5);
}

void main() {
  Tri t = tri[vTri];
  int gx = int(gl_FragCoord.x);
  int gy = int(gl_FragCoord.y);
  int x = pc.vw - 1 - gx;
  int y = pc.vh - 1 - gy;
  int64_t cx = int64_t(x) * 65536 + 32768;
  int64_t cy = int64_t(y) * 65536 + 32768;
  int64_t x0 = t.v[0], y0 = t.v[1], s0 = t.v[2], u0 = t.v[3], v0v = t.v[4], w0 = t.v[5];
  int64_t x1 = t.v[6], y1 = t.v[7], s1 = t.v[8], u1 = t.v[9], v1v = t.v[10], w1 = t.v[11];
  int64_t x2 = t.v[12], y2 = t.v[13], s2 = t.v[14], u2 = t.v[15], v2v = t.v[16], w2 = t.v[17];
  // Mesa llvmpipe rasterises on a 1/256-pixel fixed grid. Snap vertex
  // coords to that grid (round to nearest) for BOTH coverage and
  // interpolation: the measured regression when only coverage was
  // snapped shows the oracle's attribute interp also effectively
  // samples against the snapped setup at shared edges (band 600
  // camera-cell rows need the snapped barycentrics).
  x0 = ((x0 >= 0 ? x0 + 128 : x0 - 128) / 256) * 256;
  y0 = ((y0 >= 0 ? y0 + 128 : y0 - 128) / 256) * 256;
  x1 = ((x1 >= 0 ? x1 + 128 : x1 - 128) / 256) * 256;
  y1 = ((y1 >= 0 ? y1 + 128 : y1 - 128) / 256) * 256;
  x2 = ((x2 >= 0 ? x2 + 128 : x2 - 128) / 256) * 256;
  y2 = ((y2 >= 0 ? y2 + 128 : y2 - 128) / 256) * 256;
  int64_t sx0 = x0, sy0 = y0, sx1 = x1, sy1 = y1, sx2 = x2, sy2 = y2;
  int64_t sarea = (sx1 - sx0) * (sy2 - sy0) - (sy1 - sy0) * (sx2 - sx0);
  int64_t ur = t.v[23], ug = t.v[24], ub = t.v[25];
  int tex = int(t.v[26]);
  int dam = int(t.v[27]) & 0xFFFF;
  int64_t e0 = (sx1 - sx0) * (cy - sy0) - (sy1 - sy0) * (cx - sx0);
  int64_t e1 = (sx2 - sx1) * (cy - sy1) - (sy2 - sy1) * (cx - sx1);
  int64_t e2 = (sx0 - sx2) * (cy - sy2) - (sy0 - sy2) * (cx - sx2);
  // Top-left fill rule on the snapped grid: a pixel centre exactly
  // on an edge is drawn only for a top/left edge (top-down coords,
  // positive winding: dy<0 or horizontal dx<0). This matches Mesa
  // llvmpipe on the oracle camera-cell row 643 (tri52 kept, tri73/79
  // rejected) and the HUD glyph bottom row.
  if (sarea >= 0) {
    if (e0 < 0 || e1 < 0 || e2 < 0) discard;
    if (e0 == 0 && !((sy1 - sy0) < 0 || ((sy1 - sy0) == 0 && (sx1 - sx0) < 0))) discard;
    if (e1 == 0 && !((sy2 - sy1) < 0 || ((sy2 - sy1) == 0 && (sx2 - sx1) < 0))) discard;
    if (e2 == 0 && !((sy0 - sy2) < 0 || ((sy0 - sy2) == 0 && (sx0 - sx2) < 0))) discard;
  } else {
    if (e0 > 0 || e1 > 0 || e2 > 0) discard;
    if (e0 == 0 && !((sy1 - sy0) > 0 || ((sy1 - sy0) == 0 && (sx1 - sx0) > 0))) discard;
    if (e1 == 0 && !((sy2 - sy1) > 0 || ((sy2 - sy1) == 0 && (sx2 - sx1) > 0))) discard;
    if (e2 == 0 && !((sy0 - sy2) > 0 || ((sy0 - sy2) == 0 && (sx0 - sx2) > 0))) discard;
  }
  // Interpolation. Coverage uses snapped verts (above). UV interp
  // also uses snapped barycentrics, i.e. gpu32 baseline. Epsilon /
  // unsnapped-v experiments (gpu33) regressed overall.
  double area = double(sarea);
  double bw0d = double((sx1 - cx) * (sy2 - cy) - (sy1 - cy) * (sx2 - cx)) / area;
  double bw1d = double((sx2 - cx) * (sy0 - cy) - (sy2 - cy) * (sx0 - cx)) / area;
  double bw2d = 1.0 - bw0d - bw1d;
  bool textured = tex >= 0;
  int64_t r, g, b;
  double frf = 0.0, fgf = 0.0, fbf = 0.0; // float channel values (textured path)
  bool use_float = false;
  double uwd = bw0d * double(u0) * double(w0) + bw1d * double(u1) * double(w1) + bw2d * double(u2) * double(w2);
  double vwd = bw0d * double(v0v) * double(w0) + bw1d * double(v1v) * double(w1) + bw2d * double(v2v) * double(w2);
  double iwd = bw0d * double(w0) + bw1d * double(w1) + bw2d * double(w2);
  if (iwd == 0.0) iwd = 1.0;
  int64_t uu = int64_t(floor(uwd / iwd));
  int64_t vv = int64_t(floor(vwd / iwd));
  if (textured) {
    // JS vertex: vc_milli = shade_milli*ublk_milli/1000 (per-vertex trunc).
    // Builder stores milli tint in slots 23-25 (ur/ug/ub, 0..1000);
    // sh is the screen-linear shade_milli interpolation (constant per face).
    int64_t sh = int64_t(floor(bw0d * double(s0) + bw1d * double(s1) + bw2d * double(s2) + 0.5));
    if (sh < 0) sh = 0;
    if (sh > 1000) sh = 1000;
    int64_t vcr = sh * ur / 1000;
    int64_t vcg = sh * ug / 1000;
    int64_t vcb = sh * ub / 1000;
    // Shade is constant per face, so screen-linear shade equals the
    // hardware perspective-correct vColor here. Colour out keeps the JS
    // trunc chain: fr = int(vc*127/1000), channel = fr*texInt/128.
    double fr = double(vcr * 127 / 1000);
    double fg = double(vcg * 127 / 1000);
    double fb = double(vcb * 127 / 1000);
    if (fr < 0.0) fr = 0.0; if (fr > 127.0) fr = 127.0;
    if (fg < 0.0) fg = 0.0; if (fg > 127.0) fg = 127.0;
    if (fb < 0.0) fb = 0.0; if (fb > 127.0) fb = 127.0;
    ivec4 tp = atlas_sample(tex, uu, vv);
    double txr = double(tp.r);
    double txg = double(tp.g);
    double txb = double(tp.b);
    double rr = (fr * txr) / 128.0;
    double gg = (fg * txg) / 128.0;
    double bb = (fb * txb) / 128.0;
    if ((pc.flags & 1) != 0 && (y % 6) == 0) {
      rr = rr * 0.9; gg = gg * 0.9; bb = bb * 0.9;
    }
    if (dam > 0 && pc.crack >= 0) {
      ivec4 cp = atlas_sample(pc.crack, uu, vv);
      double cr = double(cp.r);
      double cg = double(cp.g);
      double cbv = double(cp.b);
      double ca = double(cp.a);
      double mixv = double(dam) * ca / 4.0;
      if (mixv > 127.0) mixv = 127.0;
      rr = rr - (rr - cr) * (mixv / 128.0);
      gg = gg - (gg - cg) * (mixv / 128.0);
      bb = bb - (bb - cbv) * (mixv / 128.0);
    }
    if ((pc.flags & 2) != 0) {
      int64_t hsh = int64_t(x) * 7 + int64_t(y) * 13;
      if (hsh % 97 == 0) { rr = 255.0; gg = gg * 0.5; bb = bb * 0.5; }
    }
    if ((pc.flags & 1) != 0) {
      int64_t vx = int64_t(x) - int64_t(pc.vw) / 2;
      int64_t vy = int64_t(y) - int64_t(pc.vh) / 2;
      if (vx < 0) vx = -vx;
      if (vy < 0) vy = -vy;
      int64_t edge = vx + vy;
      if (edge > 450) {
        double dim = double(edge - 450);
        if (dim > 30.0) dim = 30.0;
        rr = rr - (rr * dim) / 256.0;
        gg = gg - (gg * dim) / 256.0;
        bb = bb - (bb * dim) / 256.0;
      }
    }
    if (rr < 0.0) rr = 0.0; if (gg < 0.0) gg = 0.0; if (bb < 0.0) bb = 0.0;
    if (rr > 255.0) rr = 255.0; if (gg > 255.0) gg = 255.0; if (bb > 255.0) bb = 255.0;
    frf = double(int64_t(floor(rr))); fgf = double(int64_t(floor(gg))); fbf = double(int64_t(floor(bb))); use_float = true;
    r = 0; g = 0; b = 0;
  } else {
    int64_t sh = int64_t(floor(bw0d * double(s0) + bw1d * double(s1) + bw2d * double(s2) + 0.5));
    if (sh < 0) sh = 0;
    if (sh > 1000) sh = 1000;
    // ur now milli tint (0..1000); flat fallback keeps old 255-scale math
    // via converting back: tint255 = ur*255/1000.
    int64_t t255r = ur * 255 / 1000;
    int64_t t255g = ug * 255 / 1000;
    int64_t t255b = ub * 255 / 1000;
    r = (t255r * sh + 500) / 1000;
    g = (t255g * sh + 500) / 1000;
    b = (t255b * sh + 500) / 1000;
    if (r < 0) r = 0; if (r > 255) r = 255;
    if (g < 0) g = 0; if (g > 255) g = 255;
    if (b < 0) b = 0; if (b > 255) b = 255;
  }
  // Depth = screen-linear interp of per-vertex z_ndc (slots 19-21,
  // builder-computed as cz/wc with cz lerped in clip space — exactly
  // what the oracle's hardware interpolation produces). Crossing
  // verts of triangles straddling the frustum keep ~front-vert z_ndc;
  // this is what lets the camera-cell grass side face (oracle rows
  // 644-653) tie-win over the same cube's top face via LEQUAL.
  // NOTE: the GL-metric form (Sigma*l*zclip)/(Sigma*l*w) was tried and
  // measured WORSE (14171 vs 1118): it breaks the grass-cube quantised
  // ties at rows >=660. Keep the screen-linear form.
  double z0d = double(t.v[19]) / 1099511627776.0;
  double z1d = double(t.v[20]) / 1099511627776.0;
  double z2d = double(t.v[21]) / 1099511627776.0;
  double zd = bw0d * z0d + bw1d * z1d + bw2d * z2d;
  // Quantise to the 24-bit depth grid (round-to-nearest), matching
  // the oracle's DEPTH24 buffer. Equal-quantum ties (e.g. camera-cell
  // rows >=644: top face 0.0078124945 vs side 0.0078125) are left tied
  // so LEQUAL lets the later draw win, as in the oracle. Row 643 is
  // resolved by coverage (1/256 snap + fill rule above), not depth.
  double wd = (zd + 1.0) * 0.5;
  wd = floor(wd * 16777216.0 + 0.5) / 16777216.0;
  gl_FragDepth = clamp(float(wd), 0.0, 1.0);
  if (use_float) {
    o = vec4(float(frf) / 255.0, float(fgf) / 255.0, float(fbf) / 255.0, 1.0);
  } else {
    o = vec4(float(r) / 255.0, float(g) / 255.0, float(b) / 255.0, 1.0);
  }
}
