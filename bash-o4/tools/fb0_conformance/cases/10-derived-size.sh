#!/usr/bin/env bash
# 10 — the write side driven BY the read side: the two runs and the last row
# come from the node's own geometry, so this program works at any size.
fb_open 40 30
geom=$(cat /dev/fb0)
w=${geom%% *}
rest=${geom#* }
h=${rest%% *}
fb_clear 0xFF000000
fb_span 0 0 "$w" 255 255 255
fb_span $((h - 1)) 0 "$w" 0 255 0
fb_present
cat /dev/fb0 > out.bin
