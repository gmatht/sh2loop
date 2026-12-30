#version 450
// Exact integer-coordinate 180-degree flip of the colour target.
layout(set = 0, binding = 1) uniform sampler2D src;
layout(location = 0) out vec4 o;
void main() {
    ivec2 size = textureSize(src, 0);
    ivec2 p = ivec2(int(gl_FragCoord.x), int(gl_FragCoord.y));
    o = texelFetch(src, ivec2(size.x - 1 - p.x, size.y - 1 - p.y), 0);
}
