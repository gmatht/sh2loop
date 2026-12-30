#!/usr/bin/env bash
# `dd of=` names the OUTPUT file. This is the write position; `if=` is the
# read position (case 13 keeps it accepted). Nothing here can be lifted, so
# the only honest option is the compile-time refusal.
x="$x"  # a harmless earlier command the optimizer removes: the write is not at index 0
dd if=payload.bin of=/dev/fb0
