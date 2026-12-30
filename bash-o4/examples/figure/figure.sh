#!/usr/bin/env bash
# figure.sh — a low-poly, blocky figure authored in bash for bash-O4.
#
#   ./figure.sh --pose 25                     one pose, view yaw 25 deg
#   ./figure.sh --anim walk  --frames 5      contact sheet (5 key phases)
#   ./figure.sh --anim crawl --frames 5
#   ./figure.sh --anim turn  --frames 5
#   ./figure.sh --anim walkturn --frames 8
#   ./figure.sh --anim walk --phase 0.375    one animated pose
#   ./figure.sh --records --anim walk --phase 0.125
#                                            print the fb_tris record list
#   ./figure.sh --joints "hipL=-45,kneeL=55,spinePitch=-80" --pose 30
#
# The figure is built from oriented boxes (12 triangles each) plus sharp
# triangular prisms / single triangles (hair locks, one chest prism, shoulder
# spikes, foot wedges). Every triangle is handed to the runtime's clipped
# triangle rasterizer `fb_tris` (the same primitive MIMEcroft's rb_tri emits
# in `MIMECROFT_DRAW=tris` mode), then the surface is dumped with
# `fb_dump_ppm`. No window, no GPU: the headless PPM path.
#
# World units are MILLI (1 world = 1000). Screen coordinates are pixels;
# the fb_tris payload wants pixels x1000 (the project's SSC).
#
# bash-O4 restrictions that shape this file: no `local`, no C-style `for`,
# no `(( ))`, no `$RANDOM`. Everything below is while loops and arithmetic.
set -u

MSC=1000            # fixed-point scale for sin/cos and matrices
SSC=1000            # fb_tris screen scale (pixels x1000)
NEAR=80             # near plane, milli-world
CAMX=0
CAMY=820
CAMZ=3600
FOCAL=760

VYAW=25             # view yaw (camera orbit), degrees
YAW_SET=0
XOFF=0
CELLW=340
CELLH=460
SW=0
SH=0

# ── argument surface ────────────────────────────────────────────────────
MODE=sheet
ANIM=walk
FRAMES=5
PHASE=0
OUT=""
JOINTS=""
SHOW_RECORDS=0
SHOW_STATS=1
FLASH=0
FLASH_SCALE=100
# shirt / chest colour (defaults are the original teal)
SHIRT_R=62; SHIRT_G=138; SHIRT_B=146
SHIRT2_R=70; SHIRT2_G=150; SHIRT2_B=158   # lighter prism highlight
SHIRT=${SHIRT:-}                         # env override: "R,G,B"

# The C path (bash-O4) mis-compiles `$#` and arrays built from positional
# params, but `shift` rewrites argv in place, so walk the list and stop at
# the first empty slot (the same convention MIMEcroft_fb.sh uses).
cl_i=0
while [ "$cl_i" -lt 64 ]; do
  cl_i=$(( cl_i + 1 ))
  case ${1:-} in
    "")
      break ;;
    --pose)     MODE=pose; VYAW=$2; YAW_SET=1; shift; shift ;;
    --anim)     ANIM=$2; shift; shift ;;
    --frames)   FRAMES=$2; shift; shift ;;
    --phase)    MODE=phase; PHASE=$2; shift; shift ;;
    --yaw)      VYAW=$2; YAW_SET=1; shift; shift ;;
    --out)      OUT=$2; shift; shift ;;
    --joints)   JOINTS=$2; shift; shift ;;
    --records)  SHOW_RECORDS=1; SHOW_STATS=0; shift ;;
    --flash)    FLASH=1; shift ;;
    --shirt)    SHIRT=$2; shift; shift ;;
    --team)
      case $2 in
        teal|default) SHIRT=62,138,146 ;;
        red)          SHIRT=168,48,48 ;;
        blue)         SHIRT=48,92,168 ;;
        green)        SHIRT=52,132,64 ;;
        sand)         SHIRT=176,150,96 ;;
        purple)       SHIRT=120,64,150 ;;
        *)            echo "figure.sh: unknown team '$2' (teal|red|blue|green|sand|purple)" >&2; exit 2 ;;
      esac
      shift; shift ;;
    --flash-scale) fss=$2; FLASH_SCALE=$(( fss + 0 )); shift; shift ;;
    --quiet)    SHOW_STATS=0; shift ;;
    -h|--help)
      echo "usage: figure.sh [--pose DEG | --anim walk|crawl|turn|walkturn [--frames N|--phase P]]"
      echo "                 [--yaw DEG] [--joints k=v,...] [--records] [--flash] [--shirt R,G,B|--team NAME] [--out FILE]"
      exit 0 ;;
    *) shift ;;
  esac
done

# Shirt colour: "R,G,B" from --shirt/--team or the SHIRT env. The prism
# highlight is derived (+8,+12,+12) so the default reproduces the old teal.
# All values are coerced to ints with $(( )) — assigning a raw string to an
# int-typed var mis-compiles (and the clamps must be int literals).
if [ "$SHIRT" != "" ]; then
  sr=${SHIRT%%,*}; rest=${SHIRT#*,}; sg=${rest%%,*}; sb=${rest#*,}
  case $sr in ''|*[!0-9]*) echo "figure.sh: --shirt wants R,G,B" >&2; exit 2 ;; esac
  case $sg in ''|*[!0-9]*) echo "figure.sh: --shirt wants R,G,B" >&2; exit 2 ;; esac
  case $sb in ''|*[!0-9]*) echo "figure.sh: --shirt wants R,G,B" >&2; exit 2 ;; esac
  n_r=$(( sr + 0 )); n_g=$(( sg + 0 )); n_b=$(( sb + 0 ))
  if [ "$n_r" -gt 255 ]; then n_r=$(( 255 )); fi
  if [ "$n_g" -gt 255 ]; then n_g=$(( 255 )); fi
  if [ "$n_b" -gt 255 ]; then n_b=$(( 255 )); fi
  SHIRT_R=$n_r; SHIRT_G=$n_g; SHIRT_B=$n_b
  SHIRT2_R=$(( n_r + 8 ));  if [ "$SHIRT2_R" -gt 255 ]; then SHIRT2_R=$(( 255 )); fi
  SHIRT2_G=$(( n_g + 12 )); if [ "$SHIRT2_G" -gt 255 ]; then SHIRT2_G=$(( 255 )); fi
  SHIRT2_B=$(( n_b + 12 )); if [ "$SHIRT2_B" -gt 255 ]; then SHIRT2_B=$(( 255 )); fi
fi

# ── fixed-point trig (degrees -> MSC-scaled sin/cos) ────────────────────
# Taylor on the folded residue 0..90, the same shape as MIMEcroft's rb_sincos
# but 1e3-scaled, which is plenty for a 200-triangle figure.
SIN=()
COS=()
init_trig() {
  d=0
  while [ "$d" -le 360 ]; do
    t=$d
    t=$(( t % 360 ))
    if [ "$t" -lt 0 ]; then t=$(( t + 360 )); fi
    negc=0; negcos=0
    if [ "$t" -ge 180 ]; then t=$(( t - 180 )); negc=1; fi
    if [ "$t" -gt 90 ]; then t=$(( 180 - t )); negcos=1; fi
    rad=$(( t * 17453 / 1000 ))       # deg -> milli-radians
    x2=$(( rad * rad / MSC ))
    term=$rad; ss=$rad
    k=3
    while [ "$k" -le 15 ]; do
      den=$(( k * (k - 1) ))
      term=$(( term * x2 / MSC / den ))
      term=$(( 0 - term ))
      ss=$(( ss + term ))
      k=$(( k + 2 ))
    done
    term=$MSC; sc=$MSC
    k=2
    while [ "$k" -le 14 ]; do
      den=$(( k * (k - 1) ))
      term=$(( term * x2 / MSC / den ))
      term=$(( 0 - term ))
      sc=$(( sc + term ))
      k=$(( k + 2 ))
    done
    if [ "$negc" -eq 1 ]; then ss=$(( 0 - ss )); sc=$(( 0 - sc )); fi
    if [ "$negcos" -eq 1 ]; then sc=$(( 0 - sc )); fi
    SIN[$d]=$ss
    COS[$d]=$sc
    d=$(( d + 1 ))
  done
}

# trig DEG -> SINV/COSV (x MSC)
SINV=0
COSV=0
trig() {
  t=$1
  t=$(( t % 360 ))
  if [ "$t" -lt 0 ]; then t=$(( t + 360 )); fi
  SINV=${SIN[$t]}
  COSV=${COS[$t]}
}

isqrt() {
  n=$1
  if [ "$n" -le 0 ]; then ISQ=0; return; fi
  x=$n; y=$(( (x + 1) / 2 ))
  while [ "$y" -lt "$x" ]; do
    x=$y
    y=$(( (x + n / x) / 2 ))
  done
  ISQ=$x
}

# ── skeleton frames ─────────────────────────────────────────────────────
# A frame is a rotation (FR[f*9..f*9+8], x MSC) and a world translation
# (FX/FY/FZ, milli). Local pitch is about X with the convention that a
# downward limb (-Y) swings toward +Z for a POSITIVE angle. Yaw is about Y
# (+ turns +Z toward +X). Roll is about Z.
FR=()
FX=()
FY=()
FZ=()

# frame_set F PARENT PX PY PZ RXDEG RYDEG RZDEG
# PARENT = -1 means the identity frame. Rotation composes as Ry*Rx*Rz.
frame_set() {
  fs_f=$1; fs_p=$2
  fs_px=$3; fs_py=$4; fs_pz=$5
  trig $6; rxs=$SINV; rxc=$COSV
  trig $7; rys=$SINV; ryc=$COSV
  trig $8; rzs=$SINV; rzc=$COSV

  # A = Rx * Rz  (both x MSC; products divided back to MSC)
  a00=$rzc
  a01=$(( 0 - rzs ))
  a02=0
  a10=$(( rxc * rzs / MSC ))
  a11=$(( rxc * rzc / MSC ))
  a12=$rxs
  a20=$(( (0 - rxs) * rzs / MSC ))
  a21=$(( (0 - rxs) * rzc / MSC ))
  a22=$rxc

  # L = Ry * A
  l00=$(( (ryc * a00 + rys * a20) / MSC ))
  l01=$(( (ryc * a01 + rys * a21) / MSC ))
  l02=$(( (ryc * a02 + rys * a22) / MSC ))
  l10=$a10
  l11=$a11
  l12=$a12
  l20=$(( ((0 - rys) * a00 + ryc * a20) / MSC ))
  l21=$(( ((0 - rys) * a01 + ryc * a21) / MSC ))
  l22=$(( ((0 - rys) * a02 + ryc * a22) / MSC ))

  o=$(( fs_f * 9 ))
  # Every array index is a plain scalar: `FR[$((o+1))]` makes the C backend
  # emit the literal "$((o+1))" for a READ (atoll=0), which silently turns
  # every child frame's parent matrix into a rank-1 matrix.
  o0=$o
  o1=$(( o + 1 )); o2=$(( o + 2 )); o3=$(( o + 3 )); o4=$(( o + 4 ))
  o5=$(( o + 5 )); o6=$(( o + 6 )); o7=$(( o + 7 )); o8=$(( o + 8 ))
  if [ "$fs_p" -lt 0 ]; then
    FR[$o0]=$l00; FR[$o1]=$l01; FR[$o2]=$l02
    FR[$o3]=$l10; FR[$o4]=$l11; FR[$o5]=$l12
    FR[$o6]=$l20; FR[$o7]=$l21; FR[$o8]=$l22
    FX[$fs_f]=$fs_px
    FY[$fs_f]=$fs_py
    FZ[$fs_f]=$fs_pz
    return
  fi
  p=$(( fs_p * 9 ))
  i0=$p
  i1=$(( p + 1 )); i2=$(( p + 2 )); i3=$(( p + 3 )); i4=$(( p + 4 ))
  i5=$(( p + 5 )); i6=$(( p + 6 )); i7=$(( p + 7 )); i8=$(( p + 8 ))
  p00=${FR[$i0]}
  p01=${FR[$i1]}; p02=${FR[$i2]}
  p10=${FR[$i3]}; p11=${FR[$i4]}; p12=${FR[$i5]}
  p20=${FR[$i6]}; p21=${FR[$i7]}; p22=${FR[$i8]}
  FR[$o0]=$(( (p00 * l00 + p01 * l10 + p02 * l20) / MSC ))
  FR[$o1]=$(( (p00 * l01 + p01 * l11 + p02 * l21) / MSC ))
  FR[$o2]=$(( (p00 * l02 + p01 * l12 + p02 * l22) / MSC ))
  FR[$o3]=$(( (p10 * l00 + p11 * l10 + p12 * l20) / MSC ))
  FR[$o4]=$(( (p10 * l01 + p11 * l11 + p12 * l21) / MSC ))
  FR[$o5]=$(( (p10 * l02 + p11 * l12 + p12 * l22) / MSC ))
  FR[$o6]=$(( (p20 * l00 + p21 * l10 + p22 * l20) / MSC ))
  FR[$o7]=$(( (p20 * l01 + p21 * l11 + p22 * l21) / MSC ))
  FR[$o8]=$(( (p20 * l02 + p21 * l12 + p22 * l22) / MSC ))
  ptx=${FX[$fs_p]}; pty=${FY[$fs_p]}; ptz=${FZ[$fs_p]}
  FX[$fs_f]=$(( ptx + (p00 * fs_px + p01 * fs_py + p02 * fs_pz) / MSC ))
  FY[$fs_f]=$(( pty + (p10 * fs_px + p11 * fs_py + p12 * fs_pz) / MSC ))
  FZ[$fs_f]=$(( ptz + (p20 * fs_px + p21 * fs_py + p22 * fs_pz) / MSC ))
}

# frame_point F LX LY LZ -> WX WY WZ
# Matrix elements are copied to scalars first and every array index is a
# plain variable: a nested `FR[$((o+1))]` inside one big $(( )) makes the C
# backend give up and emit a shell-capture helper, which is wrong here.
WX=0; WY=0; WZ=0
frame_point() {
  fp_f=$1; fp_x=$2; fp_y=$3; fp_z=$4
  fp_o=$(( fp_f * 9 ))
  fp_a=$fp_o
  fp_b=$(( fp_o + 1 )); fp_c=$(( fp_o + 2 ))
  fp_d=$(( fp_o + 3 )); fp_e=$(( fp_o + 4 )); fp_g=$(( fp_o + 5 ))
  fp_h=$(( fp_o + 6 )); fp_j=$(( fp_o + 7 )); fp_k=$(( fp_o + 8 ))
  m00=${FR[$fp_a]}; m01=${FR[$fp_b]}; m02=${FR[$fp_c]}
  m10=${FR[$fp_d]}; m11=${FR[$fp_e]}; m12=${FR[$fp_g]}
  m20=${FR[$fp_h]}; m21=${FR[$fp_j]}; m22=${FR[$fp_k]}
  tx=${FX[$fp_f]}; ty=${FY[$fp_f]}; tz=${FZ[$fp_f]}
  WX=$(( tx + (m00 * fp_x + m01 * fp_y + m02 * fp_z) / MSC ))
  WY=$(( ty + (m10 * fp_x + m11 * fp_y + m12 * fp_z) / MSC ))
  WZ=$(( tz + (m20 * fp_x + m21 * fp_y + m22 * fp_z) / MSC ))
}

# ── triangle collection ───────────────────────────────────────────────
# Painted flat, sorted far-to-near, then serialised as fb_tris records.
# Per triangle we keep screen x/y (pixels) for the 3 corners, the shade,
# the tint, and the view depth.
# TC is the triangle count. The C backend narrows a counter that is only
# ever 0 and +1 to uint8_t; 255 triangles per sheet would then wrap and the
# later cells would overwrite the first. Seed it wide (+1000 then -1000)
# so the inferred type is int16_t. Same trick for the sort counters.
TC=1000
TSX0=(); TSY0=(); TSX1=(); TSY1=(); TSX2=(); TSY2=()
TSH=(); TTR=(); TTG=(); TTB=(); TDEP=()

COLR=0; COLG=0; COLB=0
# set_col R G B (0..255) -> COL_* in fb_tris tint units (0..1000)
set_col() {
  sc_r=$1; sc_g=$2; sc_b=$3
  COLR=$(( sc_r * 1000 / 255 ))
  COLG=$(( sc_g * 1000 / 255 ))
  COLB=$(( sc_b * 1000 / 255 ))
}

# Light direction, MSC-scaled, pointing FROM the surface TOWARD the light.
LX=-330; LY=760; LZ=560

# emit_tri_world AX AY AZ BX BY BZ CX CY CZ
# The "inside" point (EINX/EINY/EINZ globals) fixes the outward winding, so
# callers never hand-order corners. Positionals stop at $9 on purpose: the
# C backend does not reliably pass $10+ (MIMEcroft's own note).
EINX=0; EINY=0; EINZ=0
emit_tri_world() {
  ax=$1; ay=$2; az=$3
  bx=$4; by=$5; bz=$6
  cx=$7; cy=$8; cz=$9
  inx=$EINX; iny=$EINY; inz=$EINZ
  trig $VYAW
  vyc=$COSV; vys=$SINV
  abx=$(( bx - ax )); aby=$(( by - ay )); abz=$(( bz - az ))
  acx=$(( cx - ax )); acy=$(( cy - ay )); acz=$(( cz - az ))
  nx=$(( aby * acz - abz * acy ))
  ny=$(( abz * acx - abx * acz ))
  nz=$(( abx * acy - aby * acx ))
  gx=$(( (ax + bx + cx) / 3 ))
  gy=$(( (ay + by + cy) / 3 ))
  gz=$(( (az + bz + cz) / 3 ))
  outw=$(( nx * (gx - inx) + ny * (gy - iny) + nz * (gz - inz) ))
  if [ "$outw" -lt 0 ]; then
    tx=$bx; ty=$by; tz=$bz
    bx=$cx; by=$cy; bz=$cz
    cx=$tx; cy=$ty; cz=$tz
    abx=$(( bx - ax )); aby=$(( by - ay )); abz=$(( bz - az ))
    acx=$(( cx - ax )); acy=$(( cy - ay )); acz=$(( cz - az ))
    nx=$(( aby * acz - abz * acy ))
    ny=$(( abz * acx - abx * acz ))
    nz=$(( abx * acy - aby * acx ))
  fi
  # backface cull against the camera
  facing=$(( nx * (CAMX - gx) + ny * (CAMY - gy) + nz * (CAMZ - gz) ))
  if [ "$facing" -le 0 ]; then
    return
  fi
  # normalise for shading: len = |n|
  nn=$(( nx * nx + ny * ny + nz * nz ))
  isqrt $nn
  ln=$ISQ
  if [ "$ln" -lt 1 ]; then ln=1; fi
  dot=$(( (nx * LX + ny * LY + nz * LZ) / ln ))
  if [ "$dot" -lt 0 ]; then dot=0; fi
  shade=$(( 430 + dot * 570 / MSC ))
  if [ "$shade" -gt 1000 ]; then shade=1000; fi

  # project the three corners (vyc/vys come from the cull step above)
  px=0; py=0; pz=0
  k=0
  while [ "$k" -lt 3 ]; do
    if [ "$k" -eq 0 ]; then wx=$ax; wy=$ay; wz=$az; fi
    if [ "$k" -eq 1 ]; then wx=$bx; wy=$by; wz=$bz; fi
    if [ "$k" -eq 2 ]; then wx=$cx; wy=$cy; wz=$cz; fi
    # orbit the MODEL about Y, then translate to the fixed camera
    wxr=$(( (vyc * wx + vys * wz) / MSC ))
    wzr=$(( ((0 - vys) * wx + vyc * wz) / MSC ))
    # camera sits at +Z looking toward -Z, so the figure's +Z face (the
    # chest/face side) is what the viewer sees at yaw 0.
    rx=$(( wxr - CAMX )); ry=$(( wy - CAMY )); rz=$(( wzr - CAMZ ))
    vx=$rx
    vz=$(( 0 - rz ))
    if [ "$vz" -lt "$NEAR" ]; then return; fi
    sx=$(( FOCAL * vx / vz + CELLW / 2 + XOFF ))
    sy=$(( CELLH / 2 - FOCAL * ry / vz ))
    if [ "$k" -eq 0 ]; then px=$sx; py=$sy; pz=$vz; fi
    if [ "$k" -eq 1 ]; then qx=$sx; qy=$sy; qz=$vz; fi
    if [ "$k" -eq 2 ]; then rx2=$sx; ry2=$sy; rz2=$vz; fi
    k=$(( k + 1 ))
  done
  # reject degenerate screen triangles
  ar=$(( (qx - px) * (ry2 - py) - (qy - py) * (rx2 - px) ))
  if [ "$ar" -lt 0 ]; then ar=$(( 0 - ar )); fi
  if [ "$ar" -lt 2 ]; then return; fi

  TSX0[$TC]=$px; TSY0[$TC]=$py
  TSX1[$TC]=$qx; TSY1[$TC]=$qy
  TSX2[$TC]=$rx2; TSY2[$TC]=$ry2
  TSH[$TC]=$shade
  TTR[$TC]=$COLR; TTG[$TC]=$COLG; TTB[$TC]=$COLB
  TDEP[$TC]=$(( (pz + qz + rz2) / 3 ))
  TC=$(( TC + 1 ))
}

# ── mesh primitives ────────────────────────────────────────────────────
BX=(); BY=(); BZ=()
BHX=0; BHY=0; BHZ=0

# quad from box corner indices i0..i3 -> two triangles, inside box centre
quad4() {
  EINX=$BCX; EINY=$BCY; EINZ=$BCZ
  emit_tri_world ${BX[$1]} ${BY[$1]} ${BZ[$1]} \
                 ${BX[$2]} ${BY[$2]} ${BZ[$2]} \
                 ${BX[$3]} ${BY[$3]} ${BZ[$3]}
  emit_tri_world ${BX[$1]} ${BY[$1]} ${BZ[$1]} \
                 ${BX[$3]} ${BY[$3]} ${BZ[$3]} \
                 ${BX[$4]} ${BY[$4]} ${BZ[$4]}
}

# seg_box F CX CY CZ HX HY HZ — oriented box centred at local (CX,CY,CZ)
seg_box() {
  sb_f=$1; sb_cx=$2; sb_cy=$3; sb_cz=$4
  sb_hx=$5; sb_hy=$6; sb_hz=$7
  frame_point $sb_f $sb_cx $sb_cy $sb_cz
  BCX=$WX; BCY=$WY; BCZ=$WZ
  frame_point $sb_f $(( sb_cx - sb_hx )) $(( sb_cy - sb_hy )) $(( sb_cz - sb_hz ))
  BX[0]=$WX; BY[0]=$WY; BZ[0]=$WZ
  frame_point $sb_f $(( sb_cx + sb_hx )) $(( sb_cy - sb_hy )) $(( sb_cz - sb_hz ))
  BX[1]=$WX; BY[1]=$WY; BZ[1]=$WZ
  frame_point $sb_f $(( sb_cx + sb_hx )) $(( sb_cy + sb_hy )) $(( sb_cz - sb_hz ))
  BX[2]=$WX; BY[2]=$WY; BZ[2]=$WZ
  frame_point $sb_f $(( sb_cx - sb_hx )) $(( sb_cy + sb_hy )) $(( sb_cz - sb_hz ))
  BX[3]=$WX; BY[3]=$WY; BZ[3]=$WZ
  frame_point $sb_f $(( sb_cx - sb_hx )) $(( sb_cy - sb_hy )) $(( sb_cz + sb_hz ))
  BX[4]=$WX; BY[4]=$WY; BZ[4]=$WZ
  frame_point $sb_f $(( sb_cx + sb_hx )) $(( sb_cy - sb_hy )) $(( sb_cz + sb_hz ))
  BX[5]=$WX; BY[5]=$WY; BZ[5]=$WZ
  frame_point $sb_f $(( sb_cx + sb_hx )) $(( sb_cy + sb_hy )) $(( sb_cz + sb_hz ))
  BX[6]=$WX; BY[6]=$WY; BZ[6]=$WZ
  frame_point $sb_f $(( sb_cx - sb_hx )) $(( sb_cy + sb_hy )) $(( sb_cz + sb_hz ))
  BX[7]=$WX; BY[7]=$WY; BZ[7]=$WZ
  quad4 4 5 6 7      # +z
  quad4 1 0 3 2      # -z
  quad4 5 1 2 6      # +x
  quad4 0 4 7 3      # -x
  quad4 3 7 6 2      # +y
  quad4 0 1 5 4      # -y
}

# seg_tri F — the 3 corners are ST[0..8] (local), the inside point is
# SINX/SINY/SINZ (local). Arrays instead of $10+ for the same reason.
ST=()
SINX=0; SINY=0; SINZ=0
seg_tri() {
  st_f=$1
  frame_point $st_f ${ST[0]} ${ST[1]} ${ST[2]};  ax=$WX; ay=$WY; az=$WZ
  frame_point $st_f ${ST[3]} ${ST[4]} ${ST[5]};  bx=$WX; by=$WY; bz=$WZ
  frame_point $st_f ${ST[6]} ${ST[7]} ${ST[8]};  cx=$WX; cy=$WY; cz=$WZ
  frame_point $st_f $SINX $SINY $SINZ
  EINX=$WX; EINY=$WY; EINZ=$WZ
  emit_tri_world $ax $ay $az $bx $by $bz $cx $cy $cz
}

# seg_wedge F — the foot: a triangular prism along X, local to the ankle.
# Cross-section in (y,z): heel bottom (-90,-60), toe bottom (-90,+200),
# ankle top (+10,-20); half-width 55. 5 faces -> 2 tri caps + 3 quads.
seg_wedge() {
  sw_f=$1
  frame_point $sw_f -55 -90 -60; a0x=$WX; a0y=$WY; a0z=$WZ
  frame_point $sw_f -55 -90 200; b0x=$WX; b0y=$WY; b0z=$WZ
  frame_point $sw_f -55  10 -20; c0x=$WX; c0y=$WY; c0z=$WZ
  frame_point $sw_f  55 -90 -60; a1x=$WX; a1y=$WY; a1z=$WZ
  frame_point $sw_f  55 -90 200; b1x=$WX; b1y=$WY; b1z=$WZ
  frame_point $sw_f  55  10 -20; c1x=$WX; c1y=$WY; c1z=$WZ
  icx=$(( (a0x + b0x + c0x + a1x + b1x + c1x) / 6 ))
  icy=$(( (a0y + b0y + c0y + a1y + b1y + c1y) / 6 ))
  icz=$(( (a0z + b0z + c0z + a1z + b1z + c1z) / 6 ))
  # caps
  EINX=$icx; EINY=$icy; EINZ=$icz
  emit_tri_world $a0x $a0y $a0z $b0x $b0y $b0z $c0x $c0y $c0z
  emit_tri_world $a1x $a1y $a1z $b1x $b1y $b1z $c1x $c1y $c1z
  # bottom
  emit_tri_world $a0x $a0y $a0z $b0x $b0y $b0z $b1x $b1y $b1z
  emit_tri_world $a0x $a0y $a0z $b1x $b1y $b1z $a1x $a1y $a1z
  # toe face
  emit_tri_world $b0x $b0y $b0z $c0x $c0y $c0z $c1x $c1y $c1z
  emit_tri_world $b0x $b0y $b0z $c1x $c1y $c1z $b1x $b1y $b1z
  # heel face
  emit_tri_world $c0x $c0y $c0z $a0x $a0y $a0z $a1x $a1y $a1z
  emit_tri_world $c0x $c0y $c0z $a1x $a1y $a1z $c1x $c1y $c1z
}

# ── the pose ───────────────────────────────────────────────────────────
# Fields (all degrees except rootY/rootZ/bob in milli):
P_hipL=0; P_kneeL=0; P_ankleL=0
P_hipR=0; P_kneeR=0; P_ankleR=0
P_shL=0; P_elL=0; P_shR=0; P_elR=0
P_bob=0; P_hipPitch=0; P_roll=0; P_hipYaw=0; P_spineYaw=0; P_spinePitch=0
P_headPitch=0; P_headYaw=0; P_rootY=900; P_rootZ=0
P_hipYawL=0; P_hipYawR=0; P_footYawL=0; P_footYawR=0; P_bodyYaw=0

NF=25

# pose_store IDX VAL — route a pose field (used by --joints)
pose_store() {
  case $1 in
    hipL) P_hipL=$2 ;; kneeL) P_kneeL=$2 ;; ankleL) P_ankleL=$2 ;;
    hipR) P_hipR=$2 ;; kneeR) P_kneeR=$2 ;; ankleR) P_ankleR=$2 ;;
    shL) P_shL=$2 ;; elL) P_elL=$2 ;; shR) P_shR=$2 ;; elR) P_elR=$2 ;;
    bob) P_bob=$2 ;; hipPitch) P_hipPitch=$2 ;; roll) P_roll=$2 ;;
    hipYaw) P_hipYaw=$2 ;; spineYaw) P_spineYaw=$2 ;; spinePitch) P_spinePitch=$2 ;;
    headPitch) P_headPitch=$2 ;; headYaw) P_headYaw=$2 ;;
    rootY) P_rootY=$2 ;; rootZ) P_rootZ=$2 ;;
    hipYawL) P_hipYawL=$2 ;; hipYawR) P_hipYawR=$2 ;;
    footYawL) P_footYawL=$2 ;; footYawR) P_footYawR=$2 ;; bodyYaw) P_bodyYaw=$2 ;;
    *) echo "figure.sh: unknown joint '$1'" >&2 ;;
  esac
}

pose_reset() {
  P_hipL=0; P_kneeL=0; P_ankleL=0
  P_hipR=0; P_kneeR=0; P_ankleR=0
  P_shL=4; P_elL=8; P_shR=-4; P_elR=8
  P_bob=0; P_hipPitch=0; P_roll=0; P_hipYaw=0; P_spineYaw=0; P_spinePitch=0
  P_headPitch=0; P_headYaw=0; P_rootY=900; P_rootZ=0
  P_hipYawL=0; P_hipYawR=0; P_footYawL=0; P_footYawR=0; P_bodyYaw=0
}

# ── the rig ────────────────────────────────────────────────────────────
build_figure() {
  # root/hips
  frame_set 0 -1 0 $P_rootY $P_rootZ \
            $P_hipPitch $(( P_bodyYaw + P_hipYaw )) $P_roll
  # spine (torso) — pivots 80mm above the hip centre
  frame_set 1 0 0 80 0 $P_spinePitch $P_spineYaw 0
  # chest — counter-twists against the spine yaw
  frame_set 2 1 0 150 0 0 $P_spineYaw 0
  # neck and head
  frame_set 3 2 0 200 0 $(( P_headPitch * 35 / 100 )) $(( P_headYaw * 35 / 100 )) 0
  frame_set 4 3 0 50 0 $P_headPitch $P_headYaw 0
  # left arm: shoulder -> elbow -> hand
  frame_set 5 2 185 150 0 $P_shL 0 0
  frame_set 6 5 0 -240 0 $(( 0 - P_elL )) 0 0
  frame_set 7 6 0 -220 0 0 0 0
  # right arm
  frame_set 8 2 -185 150 0 $P_shR 0 0
  frame_set 9 8 0 -240 0 $(( 0 - P_elR )) 0 0
  frame_set 10 9 0 -220 0 0 0 0
  # left leg: hip -> knee -> ankle
  frame_set 11 0 85 -70 0 $P_hipL $P_hipYawL 0
  frame_set 12 11 0 -380 0 $(( 0 - P_kneeL )) 0 0
  frame_set 13 12 0 -360 0 $P_ankleL $P_footYawL 0
  # right leg
  frame_set 14 0 -85 -70 0 $P_hipR $P_hipYawR 0
  frame_set 15 14 0 -380 0 $(( 0 - P_kneeR )) 0 0
  frame_set 16 15 0 -360 0 $P_ankleR $P_footYawR 0

  # ── palette ──
  # pelvis / shorts (khaki)
  set_col 92 80 62
  seg_box 0 0 0 0 150 70 90
  # abdomen (torso)
  set_col 108 94 74
  seg_box 1 0 70 0 115 80 80
  # chest / tank top (turquoise)
  set_col "$SHIRT_R" "$SHIRT_G" "$SHIRT_B"
  seg_box 2 0 100 0 170 100 95
  # chest: ONE triangular prism spanning the FULL chest width and its top
  # half: x = +-172 (the chest box's hx, so the rectangles land just past its
  # side edges (a 2 mm overhang avoids z-fighting with the chest sides), back plane z=95 (the chest front face), y from 200 (top) to 100
  # (mid), apex forward at z=145. 2 triangular caps + top/bottom rectangles.
  set_col "$SHIRT2_R" "$SHIRT2_G" "$SHIRT2_B"
  ST=(-172 200 95 -172 100 95 -172 150 145); SINX=0; SINY=110; SINZ=40; seg_tri 2
  ST=(172 200 95 172 150 145 172 100 95); SINX=0; SINY=110; SINZ=40; seg_tri 2
  ST=(-172 200 95 172 150 145 172 200 95); SINX=0; SINY=110; SINZ=40; seg_tri 2
  ST=(-172 200 95 -172 150 145 172 150 145); SINX=0; SINY=110; SINZ=40; seg_tri 2
  ST=(-172 100 95 172 150 145 -172 150 145); SINX=0; SINY=110; SINZ=40; seg_tri 2
  ST=(-172 100 95 172 100 95 172 150 145); SINX=0; SINY=110; SINZ=40; seg_tri 2
  # neck (skin)
  set_col 196 150 118
  seg_box 3 0 20 0 45 25 45
  # head (skin)
  seg_box 4 0 80 0 85 85 95
  # hair cap (dark brown box) + sharp triangular locks
  set_col 86 52 36
  seg_box 4 0 125 -15 100 75 95
  # fringe: a downward V over the forehead
  ST=(-85 168 92 85 168 92 0 70 142); SINX=0; SINY=90; SINZ=20; seg_tri 4
  ST=(-85 168 92 -40 168 118 -70 105 108); SINX=0; SINY=90; SINZ=20; seg_tri 4
  ST=(85 168 92 40 168 118 70 105 108); SINX=0; SINY=90; SINZ=20; seg_tri 4
  # side locks (angular, pointing down and out)
  ST=(-98 150 20 -70 120 -40 -122 -30 -20); SINX=0; SINY=90; SINZ=0; seg_tri 4
  ST=(98 150 20 70 120 -40 122 -30 -20); SINX=0; SINY=90; SINZ=0; seg_tri 4
  # ponytail: one long wedge down the back, plus a second spike
  ST=(-38 190 -70 38 190 -70 0 -330 -250); SINX=0; SINY=90; SINZ=-40; seg_tri 4
  ST=(-38 190 -70 0 -330 -250 -90 100 -190); SINX=0; SINY=90; SINZ=-40; seg_tri 4
  ST=(38 190 -70 0 -330 -250 90 100 -190); SINX=0; SINY=90; SINZ=-40; seg_tri 4
  # top spikes
  ST=(-50 190 10 50 190 10 0 292 -34); SINX=0; SINY=90; SINZ=0; seg_tri 4
  ST=(-80 150 -90 -20 180 -95 -62 40 -182); SINX=0; SINY=90; SINZ=-30; seg_tri 4
  ST=(80 150 -90 20 180 -95 62 40 -182); SINX=0; SINY=90; SINZ=-30; seg_tri 4
  # left upper arm / forearm / hand (skin), shoulder spike
  set_col 196 150 118
  seg_box 5 0 -120 0 42 120 42
  seg_box 6 0 -110 0 37 110 37
  set_col 176 134 104
  seg_box 7 0 -40 0 32 42 35
  # right arm
  set_col 196 150 118
  seg_box 8 0 -120 0 42 120 42
  seg_box 9 0 -110 0 37 110 37
  set_col 176 134 104
  seg_box 10 0 -40 0 32 42 35
  # pistol held in the right hand (segment 10): grip inside the fist, slide
  # forward along local +z, muzzle collar at z~100 (gunmetal, then highlight)
  set_col 54 56 60
  seg_box 10 0 -58 6 14 26 18
  seg_box 10 0 -45 52 12 13 44
  set_col 92 94 98
  seg_box 10 0 -45 96 8 9 6
  # shoulder plates (shirt colour, angular silhouette)
  set_col "$SHIRT_R" "$SHIRT_G" "$SHIRT_B"
  ST=(120 195 0 190 215 0 205 150 -20); SINX=0; SINY=160; SINZ=0; seg_tri 2
  ST=(120 195 0 205 150 -20 150 120 20); SINX=0; SINY=160; SINZ=0; seg_tri 2
  ST=(-120 195 0 -190 215 0 -205 150 -20); SINX=0; SINY=160; SINZ=0; seg_tri 2
  ST=(-120 195 0 -205 150 -20 -150 120 20); SINX=0; SINY=160; SINZ=0; seg_tri 2
  # legs (skin)
  set_col 196 150 118
  seg_box 11 0 -190 0 57 190 65
  seg_box 12 0 -180 0 47 180 52
  seg_box 14 0 -190 0 57 190 65
  seg_box 15 0 -180 0 47 180 52
  # boots / feet (dark)
  set_col 62 54 46
  seg_wedge 13
  seg_wedge 16
  # short boot cuff
  seg_box 12 0 -320 0 52 40 57
  seg_box 15 0 -320 0 52 40 57
}

# ── muzzle flash ─────────────────────────────────────────────────────
# World-space billboard at the pistol muzzle: the same look as MIMEcroft's
# 2-D flash (yellow diamond + small white core), emitted as two triangles
# each. Scale is a percentage of the full flash (100 = 60 mm radius).
draw_muzzle_flash() {
  mf_s=$1
  [ "$mf_s" -le 0 ] && return
  frame_point 10 0 -45 104
  mf_x=$WX; mf_y=$WY; mf_z=$WZ
  mf_r=$(( 60 * mf_s / 100 ))
  [ "$mf_r" -lt 1 ] && return
  # inside point behind the flash so emit_tri_world winds it toward the eye
  EINX=$mf_x; EINY=$mf_y; EINZ=$(( mf_z - 300 ))
  set_col 255 210 60
  emit_tri_world $((mf_x-mf_r)) $mf_y $((mf_z+2))  $mf_x $((mf_y+mf_r)) $((mf_z+2))  $((mf_x+mf_r)) $mf_y $((mf_z+2))
  emit_tri_world $((mf_x+mf_r)) $mf_y $((mf_z+2))  $mf_x $((mf_y-mf_r)) $((mf_z+2))  $((mf_x-mf_r)) $mf_y $((mf_z+2))
  mf_c=$(( mf_r * 40 / 100 ))
  set_col 255 255 240
  emit_tri_world $((mf_x-mf_c)) $mf_y $((mf_z+3))  $mf_x $((mf_y+mf_c)) $((mf_z+3))  $((mf_x+mf_c)) $mf_y $((mf_z+3))
  emit_tri_world $((mf_x+mf_c)) $mf_y $((mf_z+3))  $mf_x $((mf_y-mf_c)) $((mf_z+3))  $((mf_x-mf_c)) $mf_y $((mf_z+3))
}

# ── animation keyframes ───────────────────────────────────────────────
# A key is NF numbers in the field order above. walk keeps 4 authored
# keys and generates the other 4 by mirroring; crawl does the same with 2
# authored keys; turn is an explicit 5-key non-cyclic lead-in.
WK=(
  25 6 -6   -22 12 8   -24 14 24 18    0 0 2 -5 5 -4   -2 0  900 0  0 0 0 0 0
  12 20 0   -30 28 14  -16 12 16 22  -30 0 3 -3 3 -5   -2 0  900 0  0 0 0 0 0
  -4 8 4     6 52 -6    -4 10 4 16    -8 0 1 0 0 -4    -1 0  900 0  0 0 0 0 0
  -16 6 10   20 34 -10   10 12 -10 14  6 0 -1 3 -3 -3  -1 0  900 0  0 0 0 0 0
)
CK=(
  -45 55 -10  -38 62 -8   112 12 108 18   0 0 2 -3 3 -80  70 0  340 0  -5 -5 0 0 0
  -52 45 -14  -30 72 -6   100 20 110 12  -18 0 3 -2 4 -82  72 0  340 0  -5 -5 0 0 0
)
TK=(
   5 8 0      -5 18 5    -6 12 6 12    0 0 0 0  0 -4   -2 25  900 0  0 0  0  0  0
   8 10 0     -8 30 5    -6 14 6 14  -12 0 1 0 -8 -5   -3 22  900 0  0 0 -20 0 20
   12 12 0    -2 22 5    -4 12 4 12  -18 0 2 0 -8 -4   -3 18  900 0  0 0 -15 -25 45
   5 15 0    -10 15 5    -2 10 2 10  -10 0 1 0 -4 -3   -2 8   900 0  0 0 -20 -20 70
   0 8 0      -2 10 3     4 8 -4 8   -10 0 0 0  0 0   -1 0   900 0  0 0  0  0  90
)
# ── interpolation over a global key table ──────────────────────────────
# AT holds AN keys of NF fields, all pre-copied into one flat array so no
# array-by-name lookup is needed (bash-O4 has no eval in this file).
AT=()
AN=0
ACYC=1
AI=()
BT=()
interp_global() {
  if [ "$ACYC" -eq 1 ]; then
    den=$(( 1000 / AN ))
    t=$(( PHASE_M / den ))
    if [ "$t" -ge "$AN" ]; then t=0; fi
    k2=$(( (t + 1) % AN ))
    frac=$(( PHASE_M - t * den ))
    fr=$(( frac * 1000 / den ))
  else
    if [ "$AN" -gt 1 ]; then den=$(( 1000 / (AN - 1) )); else den=1000; fi
    t=$(( PHASE_M / den ))
    if [ "$t" -ge "$AN" ]; then t=$(( AN - 1 )); fi
    k2=$(( t + 1 ))
    if [ "$k2" -ge "$AN" ]; then k2=$(( AN - 1 )); fi
    frac=$(( PHASE_M - t * den ))
    if [ "$frac" -lt 0 ]; then frac=0; fi
    if [ "$frac" -gt "$den" ]; then frac=$den; fi
    fr=$(( frac * 1000 / den ))
  fi
  f=0
  tn=$(( t + 0 ))
  k2n=$(( k2 + 0 ))
  while [ "$f" -lt "$NF" ]; do
    ai=$(( tn * NF + f ))
    bi=$(( k2n * NF + f ))
    v1=${AT[$ai]}
    v2=${AT[$bi]}
    AI[$f]=$(( v1 + (v2 - v1) * fr / 1000 ))
    f=$(( f + 1 ))
  done
}

# mirror_generic: MS holds MIR_N keys; write keys MIR_N..2*MIR_N-1 to MIR
# with L/R swapped and the lateral terms negated.
MS=()
MIR=()
MIR_N=4
mirror_generic() {
  k=0
  while [ "$k" -lt "$MIR_N" ]; do
    b=$(( k * NF ))
    i0=$b
    i1=$(( b + 1 )); i2=$(( b + 2 )); i3=$(( b + 3 )); i4=$(( b + 4 ))
    i5=$(( b + 5 )); i6=$(( b + 6 )); i7=$(( b + 7 )); i8=$(( b + 8 ))
    i9=$(( b + 9 )); i10=$(( b + 10 )); i11=$(( b + 11 )); i12=$(( b + 12 ))
    i13=$(( b + 13 )); i14=$(( b + 14 )); i15=$(( b + 15 )); i16=$(( b + 16 ))
    i17=$(( b + 17 )); i18=$(( b + 18 )); i19=$(( b + 19 )); i20=$(( b + 20 ))
    i21=$(( b + 21 )); i22=$(( b + 22 )); i23=$(( b + 23 )); i24=$(( b + 24 ))
    o0=${MS[$i0]}
    o1=${MS[$i1]};   o2=${MS[$i2]};   o3=${MS[$i3]};   o4=${MS[$i4]}
    o5=${MS[$i5]};   o6=${MS[$i6]};   o7=${MS[$i7]};   o8=${MS[$i8]}
    o9=${MS[$i9]};   o10=${MS[$i10]}; o11=${MS[$i11]}; o12=${MS[$i12]}
    o13=${MS[$i13]}; o14=${MS[$i14]}; o15=${MS[$i15]}; o16=${MS[$i16]}
    o17=${MS[$i17]}; o18=${MS[$i18]}; o19=${MS[$i19]}; o20=${MS[$i20]}
    o21=${MS[$i21]}; o22=${MS[$i22]}; o23=${MS[$i23]}; o24=${MS[$i24]}
    d=$(( (k + MIR_N) * NF ))
    q0=$d
    q1=$(( d + 1 )); q2=$(( d + 2 )); q3=$(( d + 3 )); q4=$(( d + 4 ))
    q5=$(( d + 5 )); q6=$(( d + 6 )); q7=$(( d + 7 )); q8=$(( d + 8 ))
    q9=$(( d + 9 )); q10=$(( d + 10 )); q11=$(( d + 11 )); q12=$(( d + 12 ))
    q13=$(( d + 13 )); q14=$(( d + 14 )); q15=$(( d + 15 )); q16=$(( d + 16 ))
    q17=$(( d + 17 )); q18=$(( d + 18 )); q19=$(( d + 19 )); q20=$(( d + 20 ))
    q21=$(( d + 21 )); q22=$(( d + 22 )); q23=$(( d + 23 )); q24=$(( d + 24 ))
    MIR[$q0]=$o3
    MIR[$q1]=$o4;  MIR[$q2]=$o5
    MIR[$q3]=$o0;  MIR[$q4]=$o1;  MIR[$q5]=$o2
    MIR[$q6]=$o8;  MIR[$q7]=$o9
    MIR[$q8]=$o6;  MIR[$q9]=$o7
    MIR[$q10]=$o10
    MIR[$q11]=$o11
    MIR[$q12]=$(( 0 - o12 ))
    MIR[$q13]=$(( 0 - o13 ))
    MIR[$q14]=$(( 0 - o14 ))
    MIR[$q15]=$o15
    MIR[$q16]=$o16
    MIR[$q17]=$(( 0 - o17 ))
    MIR[$q18]=$o18
    MIR[$q19]=$o19
    MIR[$q20]=$(( 0 - o21 ))
    MIR[$q21]=$(( 0 - o20 ))
    MIR[$q22]=$(( 0 - o23 ))
    MIR[$q23]=$(( 0 - o22 ))
    MIR[$q24]=$o24
    k=$(( k + 1 ))
  done
}

# apply AI -> P_*
apply_ai() {
  P_hipL=${AI[0]};  P_kneeL=${AI[1]}; P_ankleL=${AI[2]}
  P_hipR=${AI[3]};  P_kneeR=${AI[4]}; P_ankleR=${AI[5]}
  P_shL=${AI[6]};   P_elL=${AI[7]};   P_shR=${AI[8]};   P_elR=${AI[9]}
  P_bob=${AI[10]};  P_hipPitch=${AI[11]}; P_roll=${AI[12]}
  P_hipYaw=${AI[13]}; P_spineYaw=${AI[14]}; P_spinePitch=${AI[15]}
  P_headPitch=${AI[16]}; P_headYaw=${AI[17]}
  P_rootY=${AI[18]}; P_rootZ=${AI[19]}
  P_hipYawL=${AI[20]}; P_hipYawR=${AI[21]}
  P_footYawL=${AI[22]}; P_footYawR=${AI[23]}
  P_bodyYaw=${AI[24]}
}

PHASE_M=0
WALK8=()
CRAWL4=()

copy_walk8_to_at() {
  b=0
  while [ "$b" -lt $(( 8 * NF )) ]; do AT[$b]=${WALK8[$b]}; b=$(( b + 1 )); done
  AN=8; ACYC=1
}
copy_crawl4_to_at() {
  b=0
  while [ "$b" -lt $(( 4 * NF )) ]; do AT[$b]=${CRAWL4[$b]}; b=$(( b + 1 )); done
  AN=4; ACYC=1
}
copy_turn_to_at() {
  b=0
  while [ "$b" -lt $(( 5 * NF )) ]; do AT[$b]=${TK[$b]}; b=$(( b + 1 )); done
  AN=5; ACYC=0
}

anim_walk() {
  copy_walk8_to_at
  interp_global
  apply_ai
}
anim_crawl() {
  copy_crawl4_to_at
  interp_global
  apply_ai
}
anim_turn() {
  copy_turn_to_at
  interp_global
  apply_ai
}
# walk-turn blend: the walk cycle supplies the limbs and torso, the turn
# supplies the body yaw (0..90 deg), the foot pivots, half the lean and
# half the head lead. This is the game's "walk while turning" pose, not a
# per-angle average: averaging two limb poses is not a valid joint pose.
anim_walkturn() {
  copy_walk8_to_at
  interp_global
  b=0
  while [ "$b" -lt "$NF" ]; do BT[$b]=${AI[$b]}; b=$(( b + 1 )); done
  copy_turn_to_at
  interp_global
  wv1=${BT[12]}; wv2=${AI[12]}; BT[12]=$(( (wv1 + wv2) / 2 ))
  wv1=${BT[17]}; wv2=${AI[17]}; BT[17]=$(( (wv1 + wv2) / 2 ))
  BT[22]=${AI[22]}
  BT[23]=${AI[23]}
  BT[24]=${AI[24]}
  b=0
  while [ "$b" -lt "$NF" ]; do AI[$b]=${BT[$b]}; b=$(( b + 1 )); done
  apply_ai
}

# build the pre-generated tables once
prep_tables() {
  # walk: 4 authored keys -> 8 (mirror)
  MIR_N=4
  b=0
  while [ "$b" -lt $(( 4 * NF )) ]; do MS[$b]=${WK[$b]}; b=$(( b + 1 )); done
  mirror_generic
  b=0
  while [ "$b" -lt $(( 4 * NF )) ]; do
    wi=$(( b + 4 * NF ))
    WALK8[$b]=${WK[$b]}
    WALK8[$wi]=${MIR[$wi]}
    b=$(( b + 1 ))
  done
  # crawl: 2 authored keys -> 4 (mirror)
  MIR_N=2
  b=0
  while [ "$b" -lt $(( 4 * NF )) ]; do MS[$b]=0; b=$(( b + 1 )); done
  b=0
  while [ "$b" -lt $(( 2 * NF )) ]; do MS[$b]=${CK[$b]}; b=$(( b + 1 )); done
  mirror_generic
  b=0
  while [ "$b" -lt $(( 2 * NF )) ]; do
    ci=$(( b + 2 * NF ))
    CRAWL4[$b]=${CK[$b]}
    CRAWL4[$ci]=${MIR[$ci]}
    b=$(( b + 1 ))
  done
}

# ── serialise + render ─────────────────────────────────────────────────
IX=()
PAYLOAD=""

sort_and_emit() {
  PAYLOAD=""
  if [ "$TC" -eq 0 ]; then return; fi
  i=2000; i=$(( i - 2000 ))
  while [ "$i" -lt "$TC" ]; do IX[$i]=$i; i=$(( i + 1 )); done
  # insertion sort, far (large depth) first
  i=2000; i=$(( i - 2000 ))
  while [ "$i" -lt "$TC" ]; do
    cur=${IX[$i]}
    cd=${TDEP[$cur]}
    j=$(( i - 1 ))
    while [ "$j" -ge 0 ]; do
      jj=${IX[$j]}
      jjn=$(( jj + 0 ))
      jd=${TDEP[$jjn]}
      if [ "$jd" -lt "$cd" ]; then
        IX[$((j+1))]=$jj
      else
        break
      fi
      j=$(( j - 1 ))
    done
    IX[$((j+1))]=$cur
    i=$(( i + 1 ))
  done
  n=2000; n=$(( n - 2000 ))
  while [ "$n" -lt "$TC" ]; do
    t=${IX[$n]}
    px0=${TSX0[$t]}; py0=${TSY0[$t]}
    px1=${TSX1[$t]}; py1=${TSY1[$t]}
    px2=${TSX2[$t]}; py2=${TSY2[$t]}
    sh=${TSH[$t]}
    # area is in SSC units like rb_tri's: (pixel cross / SSC) * SSC = pixel cross * SSC
    e1=$(( px1 - px0 )); e2=$(( py2 - py0 ))
    e3=$(( py1 - py0 )); e4=$(( px2 - px0 ))
    area=$(( (e1 * e2 - e3 * e4) * SSC ))
    if [ "$area" -lt 0 ]; then
      tx=$px1; px1=$px2; px2=$tx
      ty=$py1; py1=$py2; py2=$ty
      area=$(( 0 - area ))
    fi
    minx=$px0; if [ "$px1" -lt "$minx" ]; then minx=$px1; fi; if [ "$px2" -lt "$minx" ]; then minx=$px2; fi
    maxx=$px0; if [ "$px1" -gt "$maxx" ]; then maxx=$px1; fi; if [ "$px2" -gt "$maxx" ]; then maxx=$px2; fi
    miny=$py0; if [ "$py1" -lt "$miny" ]; then miny=$py1; fi; if [ "$py2" -lt "$miny" ]; then miny=$py2; fi
    maxy=$py0; if [ "$py1" -gt "$maxy" ]; then maxy=$py1; fi; if [ "$py2" -gt "$maxy" ]; then maxy=$py2; fi
    maxx=$(( maxx + 1 )); maxy=$(( maxy + 1 ))
    if [ "$minx" -lt 0 ]; then minx=0; fi
    if [ "$miny" -lt 0 ]; then miny=0; fi
    if [ "$maxx" -ge "$SW" ]; then maxx=$(( SW - 1 )); fi
    if [ "$maxy" -ge "$SH" ]; then maxy=$(( SH - 1 )); fi
    if [ "$minx" -ge "$SW" ] || [ "$miny" -ge "$SH" ]; then n=$(( n + 1 )); continue; fi
    if [ "$maxx" -lt "$minx" ] || [ "$maxy" -lt "$miny" ]; then n=$(( n + 1 )); continue; fi
    PAYLOAD="${PAYLOAD}$(( px0 * SSC )) $(( py0 * SSC )) $sh 0 0 1000 $(( px1 * SSC )) $(( py1 * SSC )) $sh 0 0 1000 $(( px2 * SSC )) $(( py2 * SSC )) $sh 0 0 1000 $area $minx $miny $maxx $maxy ${TTR[$t]} ${TTG[$t]} ${TTB[$t]} -1 0
"
    n=$(( n + 1 ))
  done
}

count_tris() {
  CNT=$TC
}

# render_cell PHASE_MILLI XOFFSET
# The positional values go to rc_* names on purpose: naming the function's
# own parameters PHASE_M/XOFF makes the C backend declare them as C
# parameters, SHADOWING the globals the anim functions read.
render_cell() {
  rc_pm=$1
  rc_off=$2
  PHASE_M=$(( rc_pm + 0 ))
  XOFF=$(( rc_off + 0 ))
  case $ANIM in
    walk)     anim_walk ;;
    crawl)    anim_crawl ;;
    turn)     anim_turn ;;
    walkturn) anim_walkturn ;;
  esac
  build_figure
}

parse_joints() {
  if [ "$JOINTS" = "" ]; then return; fi
  rest=$JOINTS
  while [ "$rest" != "" ]; do
    case $rest in
      *,*) item=${rest%%,*}; rest=${rest#*,} ;;
      *)   item=$rest; rest="" ;;
    esac
    key=${item%%=*}
    val=${item#*=}
    pose_store "$key" "$val"
  done
}

main_render() {
  if [ "$YAW_SET" -eq 0 ]; then
    case $ANIM in
      crawl) VYAW=60 ;;
      *)     VYAW=25 ;;
    esac
  fi
  init_trig
  prep_tables
  pose_reset
  parse_joints

  if [ "$MODE" = "pose" ] || [ "$MODE" = "phase" ]; then
    SW=$CELLW
    SH=$CELLH
    if [ "$MODE" = "pose" ]; then FRAMES=1; fi
  else
    SW=$(( CELLW * FRAMES ))
    SH=$CELLH
  fi

  TC=$(( TC - 1000 ))
  if [ "$MODE" = "pose" ]; then
    XOFF=0
    build_figure
    if [ "$FLASH" -eq 1 ]; then draw_muzzle_flash "$FLASH_SCALE"; fi
  elif [ "$MODE" = "phase" ]; then
    XOFF=0
    # PHASE is a fraction 0..1 (accept "0.375" or "0")
    case $PHASE in
      *.*) ip=${PHASE%%.*}; fp=${PHASE#*.}; fp="${fp}000"
           d0=${fp:0:1}; d1=${fp:1:1}; d2=${fp:2:1}
           fp3=$(( d0 * 100 + d1 * 10 + d2 ))
           PHASE_M=$(( ip * 1000 + fp3 * 10 )) ;;
      *)   PHASE_M=$(( PHASE * 1000 )) ;;
    esac
    case $ANIM in
      walk) anim_walk ;; crawl) anim_crawl ;;
      turn) anim_turn ;; walkturn) anim_walkturn ;;
    esac
    build_figure
    if [ "$FLASH" -eq 1 ]; then draw_muzzle_flash "$FLASH_SCALE"; fi
  else
    c=0
    while [ "$c" -lt "$FRAMES" ]; do
      if [ "$ANIM" = "turn" ]; then
        if [ "$FRAMES" -gt 1 ]; then
          pm=$(( c * 1000 / (FRAMES - 1) ))
        else
          pm=0
        fi
      else
        pm=$(( c * 1000 / FRAMES ))
      fi
      render_cell $pm $(( c * CELLW ))
      if [ "$FLASH" -eq 1 ]; then
        mf_s=$(( FLASH_SCALE - c * 40 ))
        if [ "$mf_s" -lt 0 ]; then mf_s=$(( 0 )); fi
        draw_muzzle_flash "$mf_s"
      fi
      c=$(( c + 1 ))
    done
  fi

  sort_and_emit
  count_tris

  if [ "$SHOW_RECORDS" -eq 1 ]; then
    printf '%s' "$PAYLOAD"
    return
  fi

  fb_open $SW $SH
  if [ "$PAYLOAD" != "" ]; then
    fb_tris "$PAYLOAD"
  fi
  if [ "$OUT" = "" ]; then
    OUT="/tmp/opencode/figure-${ANIM}.ppm"
  fi
  fb_dump_ppm "$OUT"
  if [ "$SHOW_STATS" -eq 1 ]; then
    echo "figure: anim=$ANIM frames=$FRAMES surface=${SW}x${SH} tris=$CNT -> $OUT"
  fi
}

main_render
