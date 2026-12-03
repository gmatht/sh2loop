#!/usr/bin/env bash
# 12 - WHO OWNS THE SURFACE: a world frame is RECORDED but not yet submitted
# when a frame is WRITTEN to /dev/fb0.
#
# A `fb_blocks` site the compiler wrapped as a GPU site records its draws into
# the open device frame; the submit happens at the flush before a present. In
# that window nothing is pending, so a frame written here must still end up
# owning the surface: fbdev.c `frame_bytes` flushes the open frame (submit +
# land) and then paints. Without that flush the recorded draws are never
# submitted at all and leak into the NEXT frame's flush, landing over a
# surface they do not own. `fb_surface_claim` reports the resolution on
# stderr (`fb_precedence: resolved outstanding world work ...`).
#
# Same scene and same three pixels as case 11: frame colour at (0,0) where the
# world had drawn cccccc, the landed world at (2,1), the clear at (31,23).
# env: SH2_FB_GPU=1
fb_open 32 24
fb_clear 0xFF000000
fb_set_camera 0 0.5 0 180 0
fb_blocks '5 8 4 1 1 1 1 1 1 0 0
'
printf '%b' '\x11\xee\x33\xff' > /dev/fb0
cat /dev/fb0 > out.bin
