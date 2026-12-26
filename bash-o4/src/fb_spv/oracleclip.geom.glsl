#version 450
// f32 Sutherland clip stage (hardware path): clip in clip space
// against the 6 Vulkan planes, fan-emit. Purpose: clip-created
// verts must carry z_ndc = cz/cw of the clip-lerped vertex
// (builder/oracle rule), not hardware's linearly-lerped z_ndc of
// the unclipped tri (which mis-selects faces: measured 65k px at
// 720p, incl. left-band and bottom rows). Geometry stage only;
// the vertex program above it is the full oracle VS verbatim.
// Clip math is f64 to match build_tris_from_blocks (Rust f64);
// f32 t/lerp shifts clip vertices enough to warp UV on edge-clipped
// faces (measured left-band mismatch at x<192).
layout(triangles) in;
layout(triangle_strip, max_vertices = 32) out;
layout(push_constant) uniform PC {
  vec4 cam;
  vec4 misc;  // [uCamShift, cfg(flags), vw, vh]
} pc;
layout(location = 0) in vec4 iCol[]; layout(location = 0) out vec4 oCol;
layout(location = 1) in vec4 iUvW[]; layout(location = 1) out vec4 oUvW;
layout(location = 2) flat in int iTex[]; layout(location = 2) flat out int oTex;
layout(location = 3) flat in int iDmg[]; layout(location = 3) flat out int oDmg;
layout(location = 4) flat in ivec3 iWide[]; layout(location = 4) flat out ivec3 oWide;
layout(location = 5) flat in ivec3 iObj[]; layout(location = 5) flat out ivec3 oObj;
layout(location = 6) flat in ivec3 iVc[]; layout(location = 6) flat out ivec3 oVc;
layout(location = 7) noperspective in float iZndc[]; layout(location = 7) noperspective out float oDepth;
layout(location = 8) flat out vec3 oPlane; // depth plane zndc = A*sx + B*sy + C (logical px, per fan tri; f32 pipe in FS)
struct CV { dvec4 p; dvec4 uvw; };
CV lerpV(CV a, CV b, double t){ CV r; r.p = a.p + (b.p-a.p)*t; r.uvw = a.uvw + (b.uvw-a.uvw)*t; return r; }
dvec3 g_plane;
// Depth plane of one fan triangle, in logical (builder) pixels:
// px=( (-x)*iw*.5+.5 )*vw  (the VS negates X; builder x is unnegated),
// py=( .5-y*iw*.5 )*vh, each snapped to 1/256, z = cz/cw of the
// clip-lerped vertex. Solved in f64 (Cramer). This is the tris/adq
// rule proven offline against the parity fixtures (0 dq mismatches,
// 0 winner mismatches, both sizes) -- per fan triangle, not per
// unclipped primitive: the fixture tris are the clipped fan tris.
dvec3 planeOf(CV a, CV b, CV c){
    double vw = double(pc.misc.z); double vh = double(pc.misc.w);
    CV vs[3]; vs[0]=a; vs[1]=b; vs[2]=c;
    double sxv[3]; double syv[3]; double zv[3];
    for (int i=0;i<3;i++){
        dvec4 p = vs[i].p;
        double iw = 1.0 / p.w;
        double px = (((0.0-p.x)*iw*0.5)+0.5)*vw;
        double py = (0.5-(p.y*iw*0.5))*vh;
        sxv[i] = floor(px*256.0+0.5)/256.0;
        syv[i] = floor(py*256.0+0.5)/256.0;
        zv[i] = p.z / p.w;
    }
    double denom = (sxv[1]-sxv[0])*(syv[2]-syv[0]) - (syv[1]-syv[0])*(sxv[2]-sxv[0]);
    if (denom == 0.0) return dvec3(0.0LF, 0.0LF, zv[0]);
    double A = ((zv[1]-zv[0])*(syv[2]-syv[0]) - (zv[2]-zv[0])*(syv[1]-syv[0])) / denom;
    double B = ((sxv[1]-sxv[0])*(zv[2]-zv[0]) - (sxv[2]-sxv[0])*(zv[1]-zv[0])) / denom;
    double C = zv[0] - A*sxv[0] - B*syv[0];
    return dvec3(A, B, C);
}
void emitV(CV v){
    gl_Position = vec4(v.p);
    oPlane = vec3(g_plane);
    oCol = iCol[0]; oUvW = vec4(v.uvw); oTex = iTex[0]; oDmg = iDmg[0];
    oWide = iWide[0]; oObj = iObj[0]; oVc = iVc[0];
    oDepth = float(v.p.z / v.p.w);
    EmitVertex();
}
void main(){
    CV poly[10]; int np = 3;
    for (int i=0;i<3;i++){ poly[i].p = dvec4(gl_in[i].gl_Position); poly[i].uvw = dvec4(iUvW[i]); }
    for (int plane=0; plane<6; plane++){
        if (np < 3) break;
        CV q[10]; int m = 0;
        for (int e=0; e<np; e++){
            int e2 = (e+1<np)? e+1:0;
            double d0; double d1;
            if (plane==0){ d0=poly[e].p.x+poly[e].p.w; d1=poly[e2].p.x+poly[e2].p.w; }
            else if (plane==1){ d0=poly[e].p.w-poly[e].p.x; d1=poly[e2].p.w-poly[e2].p.x; }
            else if (plane==2){ d0=poly[e].p.y+poly[e].p.w; d1=poly[e2].p.y+poly[e2].p.w; }
            else if (plane==3){ d0=poly[e].p.w-poly[e].p.y; d1=poly[e2].p.w-poly[e2].p.y; }
            else if (plane==4){ d0=poly[e].p.z+poly[e].p.w; d1=poly[e2].p.z+poly[e2].p.w; }
            else { d0=poly[e].p.w-poly[e].p.z; d1=poly[e2].p.w-poly[e2].p.z; }
            bool in0 = d0 >= 0.0LF; bool in1 = d1 >= 0.0LF;
            if (in0 && m<10){ q[m]=poly[e]; m++; }
            if ((in0 != in1) && m<10){ double t = d0/(d0-d1); q[m]=lerpV(poly[e],poly[e2],t); m++; }
        }
        np=m; for (int i=0;i<np;i++) poly[i]=q[i];
    }
    if (np<3) return;
    for (int k=2;k<np;k++){
        g_plane = planeOf(poly[0], poly[k-1], poly[k]);
        emitV(poly[0]); emitV(poly[k-1]); emitV(poly[k]); EndPrimitive();
    }
}
