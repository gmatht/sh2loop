#!/usr/bin/env bash
# finalize_stub.sh — slice-A #@shader reference kernel (source-of-truth form).
#
# Corresponds to bash-o4/src/fb_spv/finalize.frag.glsl:
#   mirror both axes into fb0 orientation and force alpha = 1.0.
#
# This file is a shader-source artifact (DSL subset), not an executable bash
# program. The extractor reads it; it is not meant to be `source`d into the
# game loop.

#@shader approx=f32
#@shader_stage fragment
#@in gl_FragCoord: vec4 builtin=gl_FragCoord
#@uniform src: sampler2D set=0 binding=1
#@out o: vec4 location=0
shader_finalize() {
  local ivec2 size
  local ivec2 p
  local ivec2 mirrored
  local vec4 c
  local i32 size_x
  local i32 size_y
  local i32 p_x
  local i32 p_y

  size=$(textureSize src 0)
  size_x=size.x
  size_y=size.y
  p=$(ivec2 $(int gl_FragCoord.x) $(int gl_FragCoord.y))
  p_x=p.x
  p_y=p.y
  mirrored=$(ivec2 $(( size_x - 1 - p_x )) $(( size_y - 1 - p_y )))
  c=$(texelFetch src mirrored 0)
  o=$(vec4 c.r c.g c.b 1.0)
}
