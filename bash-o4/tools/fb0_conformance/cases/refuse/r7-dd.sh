#!/usr/bin/env bash
# `dd of=` names the OUTPUT file. This is the write position; `if=` is the
# read position (case 13 keeps it accepted). Nothing here can be lifted, so
# the only honest option is the compile-time refusal.
dd if=payload.bin of=/dev/fb0
