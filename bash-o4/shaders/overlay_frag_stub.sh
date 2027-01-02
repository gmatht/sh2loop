#!/usr/bin/env bash
# overlay_frag_stub.sh — #@shader kernel for the fb0 overlay pass fragment stage.
#
# Mirrors the overlay fragment in src/fb_frag.rs (overlay_fragment()). The
# lowered GLSL is a simplified form (no push-constant block / no struct); the
# compilable/authoritative SPIR-V source remains the Rust emitter in fb_frag.rs,
# which fb_spv_regen compiles. This stub is checked for exact lowering parity.

#@glsl // bash-O4 fbdev-gpu: `overlay` fragment stage.
#@shader approx=f32
#@shader_stage fragment
#@in vCol: vec4 location=0
#@in vUv: vec2 location=1
#@in vKind: int location=2 flat
#@in vTex: int location=3 flat
#@uniform atlas: sampler2DArray set=0 binding=1
#@out o: vec4 location=0
overlay_frag() {
  if $(( vKind == 2 )); then
    o=$(texture atlas $(vec3 vUv $(float vTex)))
  else
    o=$vCol
  fi
}
