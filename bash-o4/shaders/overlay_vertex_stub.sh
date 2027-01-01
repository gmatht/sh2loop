#@shader approx=f32
#@shader_stage vertex
#@ssbo rec: OvRec binding=2 set=0 readonly
#@builtin gl_InstanceIndex: uint
#@builtin gl_VertexIndex: uint
#@uniform cam1: vec4
#@out vCol: vec4 location=0
#@out vUv: vec2 location=1
#@out vKind: int location=2 flat
#@out vTex: int location=3 flat
overlay_vertex() {
  local OvRec R = rec[gl_InstanceIndex]
  local int kind = int(R.d.y)
  local int tex = int(R.d.z)
  local uint k = gl_VertexIndex
  local uint q = 0
  if $(( k == 3 )); then
    q=2
  elif $(( k == 4 )); then
    q=3
  elif $(( k == 5 )); then
    q=0
  else
    q=$k
  fi
  local float cxp = $(( R.g.x * 0.5 + 0.5 ))
  cxp = $(( cxp * cam1.z ))
  local float cyp = $(( 0.5 - R.g.y * 0.5 ))
  cyp = $(( cyp * cam1.w ))
  local float hw = $(( R.g.z * cam1.z * 0.5 ))
  local float hh = $(( R.g.w * cam1.w * 0.5 ))
  local float rad = $(( R.d.x * 3.14159265 / 180.0 ))
  local float ca = cos(rad)
  local float sa = sin(rad)
  local float px = 0.0
  local float py = 0.0
  local vec2 uv = vec2(0.0, 0.0)
  if $(( kind == 1 )); then
    local float[3] vx = float[3](0.0, -0.5, 0.5)
    local float[3] vy = float[3](0.5, -0.5, -0.5)
    local int t = 0
    if $(( k < 3 )); then
      t=$k
    fi
    local float dx = $(( vx[$t] * hw ))
    local float dy = $(( vy[$t] * hh ))
    px = $(( cxp + dx * ca + dy * sa ))
    py = $(( cyp - dx * sa + dy * ca ))
  else
    local float sx = -1.0
    if $(( (q == 0) || (q == 3) )); then
      sx=-1.0
    else
      sx=1.0
    fi
    local float sy = -1.0
    if $(( q < 2 )); then
      sy=-1.0
    else
      sy=1.0
    fi
    local float dx = $(( sx * hw ))
    local float dy = $(( sy * hh ))
    px = $(( cxp + dx * ca + dy * sa ))
    py = $(( cyp - dx * sa + dy * ca ))
    uv = vec2($(( (sx + 1.0) * 0.5 )), $(( (sy + 1.0) * 0.5 )))
  fi
  gl_Position = vec4($(( px / cam1.z * 2.0 - 1.0 )), $(( 1.0 - py / cam1.w * 2.0 )), 0.0, 1.0)
  vCol = R.c
  vUv = uv
  vKind = kind
  vTex = tex
}
