#!/usr/bin/env bash
#@glsl // Sample the HUD layer at the same device pixel and blend it over the world
#@glsl // (src-alpha blending is host-side, like the overlay pipeline).
#@shader approx=f32
#@shader_stage fragment
#@in gl_FragCoord: vec4 builtin=gl_FragCoord
#@uniform src: sampler2D set=0 binding=1
#@out o: vec4 location=0
shader_composite() {
  local ivec2 p
  p=$(ivec2 $(int gl_FragCoord.x) $(int gl_FragCoord.y))
  o=$(texelFetch src p 0)
}
