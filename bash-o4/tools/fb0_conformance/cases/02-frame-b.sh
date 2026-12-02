#!/usr/bin/env bash
# 02 — `printf '%b' > /dev/fb0`: the payload's BYTES are the frame, and the
# escapes are the shell's own (\xHH here, \0NNN octal in 03). The bytes are a
# linear pixel stream, so four pixels are the first four columns of row 0 at
# width 8 and the rest of the surface is left alone.
fb_open 8 8
fb_clear 0xFF000000
printf '%b' '\x11\x22\x33\xff\x44\x55\x66\xff\x77\x88\x99\xff\xaa\xbb\xcc\xff' > /dev/fb0
cat /dev/fb0 > out.bin
