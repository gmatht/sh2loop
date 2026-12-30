#!/usr/bin/env bash
# 15 — `printf '%s' > /dev/fb0`: the other accepted format. There are no
# escapes to decode, so the literal bytes are the frame (a `%s` write is the
# same node as `%b` with an empty escape pass — this pins that it is not
# refused and not re-encoded).
#
#   'WXYZ' = 57 58 59 5a -> B=57 G=58 R=59 -> 595857
fb_open 8 8
fb_clear 0xFF000000
printf '%s' 'WXYZ' > /dev/fb0
cat /dev/fb0 > out.bin
