#!/usr/bin/env bash
# 14 — the CALL forms, not just the printf lift, and TWO writes in sequence.
#
#   fb_frame   'abcdefgh'      a literal string: the bytes ARE the pixels,
#                              and a backslash in it is just a byte
#   fb_frame_b '\x11\x22\x33\xff'  the %b decoder: escapes become bytes
#                           (a partial trailing pixel is dropped, so the
#                            payload must end on a pixel boundary)
#
# The second write starts at pixel 0 again, so it must overwrite the first
# write's first pixel and leave its second one alone: a frame write is an
# array copy into the surface from (0,0), not an append.
#
# Byte order is B,G,R,X per pixel (put_px keeps argb & 0xFFFFFF):
#   'abcd' = 61 62 63 64 -> B=61 G=62 R=63 -> 636261
#   'efgh' = 65 66 67 68 -> B=65 G=66 R=67 -> 676665
#   \x11 \x22 \x33 \xff   -> B=11 G=22 R=33 -> 332211
fb_open 8 8
fb_clear 0xFF000000
fb_frame 'abcdefgh'
fb_frame_b '\x11\x22\x33\xff'
cat /dev/fb0 > out.bin
