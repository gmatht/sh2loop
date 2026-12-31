#!/usr/bin/env bash
# Emit the GLSL cube-table constant block from MIMEcroft_fb.sh.
#
# This is the bash-owned shader-source fragment for the cube geometry
# tables (CUBE_I / CUBE_P / CUBE_SHADE / CUBE_UV). gen_cube_tables.py
# consumes this output when rendering oracleblocks.vert.glsl, so the
# table formatting lives here (bash) rather than in Python.
#
# Usage:
#   bash-o4/tools/emit_cube_glsl.sh [path/to/MIMEcroft_fb.sh]
set -eu

SCRIPT_PATH=${1:-"$(dirname "$0")/../MIMEcroft_fb.sh"}

# Extract only the cube array assignments from the canonical bash source.
# (Sourcing the whole game script would execute it; we eval just these defs.)
eval "$(sed -n '/^CUBE_P=(/,/^)/p; /^CUBE_SHADE=(/,/^)/p; /^CUBE_I=(/,/^)/p; /^CUBE_UV=(/,/^)/p; /^FACE_N=(/,/^)/p' "$SCRIPT_PATH")"

emit_int_array() {
  local name=$1 per=$2
  shift 2
  local -a vals=("$@")
  local n=${#vals[@]} i line
  printf 'const int %s[%d] = int[%d](\n' "$name" "$n" "$n"
  i=0
  while [ "$i" -lt "$n" ]; do
    line="  "
    local j=0
    while [ "$j" -lt "$per" ] && [ $((i + j)) -lt "$n" ]; do
      if [ "$j" -gt 0 ]; then line="$line, "; fi
      line="$line${vals[$((i + j))]}"
      j=$((j + 1))
    done
    i=$((i + per))
    if [ "$i" -lt "$n" ]; then
      printf '%s,\n' "$line"
    else
      printf '%s);\n' "$line"
    fi
  done
}

emit_uv_array() {
  local name=$1
  shift
  local -a vals=("$@")
  local n_pairs=$((${#vals[@]} / 2))
  local i line
  printf 'const vec2 %s[%d] = vec2[%d](\n' "$name" "$n_pairs" "$n_pairs"
  i=0
  while [ "$i" -lt "${#vals[@]}" ]; do
    line="  "
    local j=0
    while [ "$j" -lt 4 ] && [ $((i + j*2 + 1)) -lt "${#vals[@]}" ]; do
      if [ "$j" -gt 0 ]; then line="$line, "; fi
      line="${line}vec2(${vals[$((i + j*2))]}, ${vals[$((i + j*2 + 1))]})"
      j=$((j + 1))
    done
    i=$((i + 8))
    if [ "$i" -lt "${#vals[@]}" ]; then
      printf '%s,\n' "$line"
    else
      printf '%s);\n' "$line"
    fi
  done
}

emit_int_array CUBE_I 12 "${CUBE_I[@]}"
emit_int_array CUBE_P 9 "${CUBE_P[@]}"
emit_int_array CUBE_SHADE 8 "${CUBE_SHADE[@]}"
emit_uv_array CUBE_UV "${CUBE_UV[@]}"
