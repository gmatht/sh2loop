#!/usr/bin/env bash
# finalize_stub.sh — #@shader kernel for the fb0 finalize pass (source of truth).
#
# This is the ONE source of truth for src/fb_spv/finalize.frag.glsl: that file
# is GENERATED from this one by tools/shader_glsl.py --exact (through
# tools/gen_cube_tables.py) and must be byte-identical to the lowering of this
# function (docs/SHADER_SUBSET.md, slice C).
#
# The kernel mirrors both axes into fb0 orientation and forces alpha to 1.0.
# The target is B8G8R8A8, so writing (r,g,b,1) lands B,G,R,X in memory.
#
# Structure notes (what makes the lowering byte-exact):
#   * one statement per local, each assigned exactly once at top level, so
#     slice C emits `type name = value;` in source order — no aliases, no
#     separate forward declarations;
#   * the declaration order below IS the hand file's declaration order
#     (size, p, c);
#   * `c.rgb` is written as a swizzle (not c.r/c.g/c.b) so it lowers verbatim;
#   * `$(( size.x - 1 - p.x ))` lowers with GLSL precedence, no extra parens;
#   * the GLSL comment banner is declared here with #@glsl lines, which the
#     exact emitter copies verbatim after `#version 450`.
#
# This file is a shader-source artifact (DSL subset), not an executable bash
# program. The extractor reads it; it is not meant to be `source`d into the
# game loop.

#@glsl // Final present: mirror both axes into fb0 orientation and drop alpha.
#@glsl // The target is B8G8R8A8, so writing (r,g,b,1) lands B,G,R,X in memory --
#@glsl // exactly the surface word fbwin presents. No CPU pass afterwards.
#@shader approx=f32
#@shader_stage fragment
#@in gl_FragCoord: vec4 builtin=gl_FragCoord
#@uniform src: sampler2D set=0 binding=1
#@out o: vec4 location=0
shader_finalize() {
  local ivec2 size
  local ivec2 p
  local vec4 c

  size=$(textureSize src 0)
  p=$(ivec2 $(int gl_FragCoord.x) $(int gl_FragCoord.y))
  c=$(texelFetch src $(ivec2 $(( size.x - 1 - p.x )) $(( size.y - 1 - p.y ))) 0)
  o=$(vec4 c.rgb 1.0)
}
