#!/usr/bin/env bash
# 04 — a short frame paints the top rows and leaves the rest untouched: the
# node is a pixel array, not a blit with a size. Sixteen bytes at 4x2 is
# exactly the first row.
fb_open 4 2
fb_clear 0xFF000000
row='\x0a\x0b\x0c\xff\x1a\x1b\x1c\xff\x2a\x2b\x2c\xff\x3a\x3b\x3c\xff'
printf '%b' "$row" > /dev/fb0
cat /dev/fb0 > out.bin
