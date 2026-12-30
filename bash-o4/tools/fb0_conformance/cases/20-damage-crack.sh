#!/usr/bin/env bash
# 20 — CRACK damage at a frame PAST the first, under FBWIN=off.
#
# The documented blocker to trusting a GPU frame was that every parity run
# only ever proved the BASE scene: the visible damage comes from the
# program's own state, so a compare-proof frame could not exercise it. The
# runtime hook SH2_FB_DAMAGE pins each input (the crack mix at a fixed level, pinned by SH2_FB_DAMAGE=crack=40); this program forces
# THAT state, renders TWO frames through the world channel (fb_world takes
# the GPU route under SH2_FB_GPU=1 and the CPU rasterizer otherwise), and
# captures the SECOND. The two frames differ by the HUD span's width, so a
# later frame cannot be a stale surface compared with itself.
#
# The committed .pixels golden was rendered by the CPU path; the corpus runs
# this case with SH2_FB_GPU=1, so the GPU frame must reproduce it byte for
# byte. tools/fb_damage_parity.sh additionally compares CPU and GPU at
# frames 1/2/4 for every state, including this one.
# env: SH2_FB_DAMAGE=crack=40 SH2_FB_GPU=1
fb_open 64 48
fb_clear 0xFF000000
fb_set_camera 0 0.5 0 180 0
fb_frag_view 64 48
fb_frag_flags 0 0
fb_texture 0 '0 17 34 51 68 85 102 119 136 153 170 187 204 221 238 255' '40 45 50 55 60 65 70 75 80 85 90 95 100 105 110 115' '0 31 62 93 124 155 186 217 248 23 54 85 116 147 178 209' 16 4 0
fb_texture 9 '0 17 34 51 68 85 102 119 136 153 170 187 204 221 238 255' '40 45 50 55 60 65 70 75 80 85 90 95 100 105 110 115' '60 73 86 99 112 125 138 151 164 177 190 203 216 229 242 255' 16 4 1
# frame 1: a block one unit ahead, textured, damage 0 so the forced state is
# the only damage in the picture.
fb_world '0 0.5 1 1 1 1 0.8 0.7 0.5 0 0
'
fb_world_collect
fb_span 45 2 2 240 48 48
fb_present
# frame 2 (the captured one): same world, a wider HUD span, so the frame
# differs from frame 1 while the geometry stays the parity-proven one.
fb_clear 0xFF000000
fb_world '0 0.5 1 1 1 1 0.8 0.7 0.5 0 0
'
fb_world_collect
fb_span 45 2 4 240 48 48
fb_present
cat /dev/fb0 > out.bin
