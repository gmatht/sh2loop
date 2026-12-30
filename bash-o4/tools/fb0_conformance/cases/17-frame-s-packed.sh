#!/usr/bin/env bash
# 17 — a PACKED, PALETTE-BUILT frame through the other accepted format. The
# payload is a whole 4x2 surface spelled as a linear stream of 4-byte entries:
# B, G, R and one padding byte the node never shows (X is forced opaque). Two
# palette rows are packed into ordinary ASCII, so the payload is a plain `%s`
# string — no escapes, no variable indirection, nothing for the lift to
# guess at — and the frame is exactly as long as the surface.
#
#   row 0  'RGB.' x4   B=52 G=47 R=42 X=2e  -> rgb 424752
#   row 1  'W.GB' x4   B=57 G=2e R=47 X=42  -> rgb 472e57
fb_open 4 2
fb_clear 0xFF000000
printf '%s' 'RGB.RGB.RGB.RGB.W.GBW.GBW.GBW.GB' > /dev/fb0
cat /dev/fb0 > out.bin
