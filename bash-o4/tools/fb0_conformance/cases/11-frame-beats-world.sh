#!/usr/bin/env bash
# 11 - WHO OWNS THE SURFACE: a world frame is SUBMITTED and a frame is then
# WRITTEN to /dev/fb0 before the submit is collected.
#
# `fb_world` is the entry that sends the batched fb_blocks record to the
# device and returns with that frame PENDING: submitted, its readback not yet
# landed. `fb_blocks` is the CPU rasterizer of the same record; the compiler
# wraps a `fb_blocks` site as a GPU site that RECORDS draws into the open
# frame (case 12 pins that window). Both are the world channel; only
# `fb_world` leaves a submitted frame to be collected, which is the state in
# which a written frame used to be erased.
#
# THE RULE IS WRITTEN FRAME WINS. The write is the newest statement about the
# surface, so fbdev.c `frame_bytes` calls `fb_surface_claim`, which flushes
# and collects the outstanding world frame (submit + land) and reports it,
# then paints the written bytes, then presents.
# The rejected rule - let the present-time readback land the world - has the
# GPU readback overwrite the written pixels, or the parity gate refuse the
# frame because the written pixel contaminated its reference and then replay
# the world over it. Both leave the world owning a surface the program had
# just overwritten.
#
# The scene is placed so the world COVERS the frame's first pixel (cube at
# 5 8 with the case-07 camera puts it over px 0 0), which is what makes the
# losing rule observable: it repaints that pixel with the world.
#   px 0 0     the written frame's colour (33ee11: B=11 G=ee R=33), NOT the
#              world's cccccc that sat there a moment earlier
#   px 2 1     the world (999999): it was collected first, not dropped, and
#              not left to land over the frame
#   px 31 23   the clear, where neither channel wrote
# env: SH2_FB_GPU=1
fb_open 32 24
fb_clear 0xFF000000
fb_set_camera 0 0.5 0 180 0
fb_world '5 8 4 1 1 1 1 1 1 0 0
'
printf '%b' '\x11\xee\x33\xff' > /dev/fb0
cat /dev/fb0 > out.bin
