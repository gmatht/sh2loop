#!/usr/bin/env bash
# 03 — every escape spelling the mission names, through the printf LIFT (the
# format string is passed to fb_frame_b, which decodes it at runtime):
#   \xHH   hex
#   \0NNN  octal (three digits after \0, truncated to a byte)
#   \q     an unknown escape, kept as a literal backslash + 'q'
#   \c     stops the write where it appears
# The bytes after \c would be the fourth pixel; they must not land.
fb_open 4 1
fb_clear 0xFF000000
printf '%b' '\x11\x22\x33\xff\0401\0102\0203\0377\q\x41\x42\c\x99\x88\x77\x66' > /dev/fb0
cat /dev/fb0 > out.bin
