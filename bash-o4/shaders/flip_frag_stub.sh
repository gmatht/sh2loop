#!/usr/bin/env bash
# flip_frag_stub.sh — #@shader kernel for the fb0 flip pass fragment stage.

#@glsl // Exact integer-coordinate 180-degree flip of the colour target.
#@shader approx=f32
#@shader_stage fragment
#@in gl_FragCoord: vec4 builtin=gl_FragCoord
#@uniform src: sampler2D set=0 binding=1
#@out o: vec4 location=0
flip_frag() {
  local ivec2 size
  local ivec2 p

  size=$(textureSize src 0)
  p=$(ivec2 $(int gl_FragCoord.x) $(int gl_FragCoord.y))
  o=$(texelFetch src $(ivec2 $(( size.x - 1 - p.x )) $(( size.y - 1 - p.y ))) 0)
}
