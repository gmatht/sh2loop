#!/usr/bin/env bash
# 16 — `\c` ENDS THE WRITE, it does not skip inside it. bash's printf stops at
# \c and emits nothing after it, so the bytes past the escape are not pixels
# the device declines to reach — they never exist in the payload at all. The
# string below looks like a full 4x2 frame; what reaches the node is 'ABCD',
# one pixel, and the other seven must still be the clear colour. (03 proves a
# stop one pixel inside a frame that had already started; this pins that the
# tail after it is not written from some other spelling of the string.)
fb_open 4 2
fb_clear 0xFF000000
printf '%b' 'ABCD\cZZZZZZZZZZZZZZZZZZZZZZZZZZZZ' > /dev/fb0
cat /dev/fb0 > out.bin
