#!/usr/bin/env bash
# 07 — the world channel at its smallest: one white cube dead ahead of a
# camera at yaw 180. fb_blocks is the CPU rasterizer's entry (the GPU's
# compare mode uses it for its reference), so this case is the same frame
# under FBWIN=off with and without SH2_FB_GPU.
fb_open 32 24
fb_clear 0xFF000000
fb_set_camera 0 0.5 0 180 0
fb_blocks '0 1 4 1 1 1 1 1 1 0 0
'
fb_present
cat /dev/fb0 > out.bin
