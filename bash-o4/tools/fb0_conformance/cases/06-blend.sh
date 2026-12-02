#!/usr/bin/env bash
# 06 — source-over, one pixel: (src*a + dst*(255-a))/255 per channel. Red at
# a=128 over black is exactly 128; red at a=255 is exactly red.
fb_open 8 8
fb_clear 0xFF000000
fb_blend_px 1 1 255 0 0 128
fb_blend_px 3 3 255 0 0 255
fb_present
cat /dev/fb0 > out.bin
