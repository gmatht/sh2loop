#!/bin/bash
# The three device draws, for the CLI vocabulary section: `--emit-shader`
# must accept each REAL call name (`fb_blocks`, `fb_overlay`,
# `fb_overlay_flash` — the roster the lift matches on) and `--check` must
# name each draw site instead of counting `_sh_gpu_*` splits. No device node
# is written: this is compile-time surface only.
W=8; H=8
fb_clear 0
fb_blocks "0 0 0 1000 1000 1000 255 0 0 0 1"
fb_overlay "1 1 2 2 0 255 0 128"
fb_overlay_flash "2 2 2 2 0 0 255 64"
fb_present
