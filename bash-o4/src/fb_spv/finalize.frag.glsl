#version 450
// Final present: mirror both axes into fb0 orientation and drop alpha.
// The target is B8G8R8A8, so writing (r,g,b,1) lands B,G,R,X in memory --
// exactly the surface word fbwin presents. No CPU pass afterwards.
layout(set = 0, binding = 1) uniform sampler2D src;
layout(location = 0) out vec4 o;
void main() {
    ivec2 size = textureSize(src, 0);
    ivec2 p = ivec2(int(gl_FragCoord.x), int(gl_FragCoord.y));
    vec4 c = texelFetch(src, ivec2(size.x - 1 - p.x, size.y - 1 - p.y), 0);
    o = vec4(c.rgb, 1.0);
}
