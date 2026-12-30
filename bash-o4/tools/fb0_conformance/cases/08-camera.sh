#!/usr/bin/env bash
# 08 — the camera is the only thing that moves the picture: the same cube
# from a camera two blocks to the right lands six pixels right of where 07
# put it, and the old centre is background again.
fb_open 32 24
fb_clear 0xFF000000
fb_set_camera 2 0.5 0 180 0
fb_blocks '0 1 4 1 1 1 1 1 1 0 0
'
fb_present
cat /dev/fb0 > out.bin
