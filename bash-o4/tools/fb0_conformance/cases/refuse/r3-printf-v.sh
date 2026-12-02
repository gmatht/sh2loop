#!/usr/bin/env bash
# printf -v is an INDIRECTION: the frame lives in a variable, so the write
# is not a literal the device can decode at compile time.
printf -v frame '%b' '\x01\x02\x03\xff'
printf '%s' "$frame" > /dev/fb0
