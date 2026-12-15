#version 450
#extension GL_EXT_shader_explicit_arithmetic_types_int64 : require
layout(push_constant) uniform PC {
  int W; int H; int flags; int vw; int vh; int crack;
  int cr; int cg; int cb;
  int pad0; int pad1; int pad2;
} pc;
struct Tri { int64_t v[28]; };
layout(std430, set = 0, binding = 0) readonly buffer Tris { Tri tri[]; };
layout(location = 1) flat out int vTri;
const ivec2 Q[6] = ivec2[6](ivec2(0,0),ivec2(1,0),ivec2(1,1),ivec2(0,0),ivec2(1,1),ivec2(0,1));
void main() {
  int idx = int(gl_InstanceIndex) + pc.pad0;
  Tri t = tri[idx];
  ivec2 q = Q[gl_VertexIndex];
  int64_t rx0 = t.v[0];  int64_t ry0 = t.v[1];
  int64_t rx1 = t.v[6];  int64_t ry1 = t.v[7];
  int64_t rx2 = t.v[12]; int64_t ry2 = t.v[13];
  // Bounding quad must cover every pixel centre the fragment stage may
  // accept: floor-div for the min, ceil-div for the max. Truncating or
  // floor division on the max clips the bottom/right pixel row (a vertex
  // at y=259.7 still covers pixel row 259, centre 259.5).
  int64_t x0 = rx0 >= 0 ? rx0 / 65536 : -((-rx0 + 65535) / 65536);
  int64_t y0 = ry0 >= 0 ? ry0 / 65536 : -((-ry0 + 65535) / 65536);
  int64_t x1 = rx1 >= 0 ? rx1 / 65536 : -((-rx1 + 65535) / 65536);
  int64_t y1 = ry1 >= 0 ? ry1 / 65536 : -((-ry1 + 65535) / 65536);
  int64_t x2 = rx2 >= 0 ? rx2 / 65536 : -((-rx2 + 65535) / 65536);
  int64_t y2 = ry2 >= 0 ? ry2 / 65536 : -((-ry2 + 65535) / 65536);
  int64_t cx0 = rx0 >= 0 ? (rx0 + 65535) / 65536 : -((-rx0) / 65536);
  int64_t cy0 = ry0 >= 0 ? (ry0 + 65535) / 65536 : -((-ry0) / 65536);
  int64_t cx1 = rx1 >= 0 ? (rx1 + 65535) / 65536 : -((-rx1) / 65536);
  int64_t cy1 = ry1 >= 0 ? (ry1 + 65535) / 65536 : -((-ry1) / 65536);
  int64_t cx2v = rx2 >= 0 ? (rx2 + 65535) / 65536 : -((-rx2) / 65536);
  int64_t cy2v = ry2 >= 0 ? (ry2 + 65535) / 65536 : -((-ry2) / 65536);
  int64_t qx = min(x0, min(x1, x2));
  int64_t qy = min(y0, min(y1, y2));
  int64_t qX = max(cx0, max(cx1, cx2v));
  int64_t qY = max(cy0, max(cy1, cy2v));
  float fx0 = float(int64_t(pc.W) - 1 - qX);
  float fx1 = float(int64_t(pc.W) - qx);
  float fy0 = float(qy);
  float fy1 = float(qY);
  float fpx = mix(fx0, fx1, float(q.x));
  float fpy = mix(fy0, fy1, float(q.y));
  gl_Position = vec4(2.0 * fpx / float(pc.W) - 1.0,
                     1.0 - 2.0 * fpy / float(pc.H), 0.5, 1.0);
  vTri = idx;
}
