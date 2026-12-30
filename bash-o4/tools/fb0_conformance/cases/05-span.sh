#!/usr/bin/env bash
# 05 — one clipped run. fb_span draws into the same surface the world does,
# so "run then present" is the HUD's own order.
fb_open 16 4
fb_clear 0xFF000000
fb_span 1 2 5 255 0 0
fb_present
cat /dev/fb0 > out.bin
