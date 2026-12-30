#version 450
// Sample the HUD layer at the same device pixel and blend it over the world
// (src-alpha blending is host-side, like the overlay pipeline).
layout(set = 0, binding = 1) uniform sampler2D src;
layout(location = 0) out vec4 o;
void main() {
    ivec2 p = ivec2(int(gl_FragCoord.x), int(gl_FragCoord.y));
    o = texelFetch(src, p, 0);
}
