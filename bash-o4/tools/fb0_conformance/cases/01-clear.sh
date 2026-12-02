#!/usr/bin/env bash
# 01 — the base clause: after fb_clear, every pixel of the node is that
# colour. Nothing else touches the surface, so any pixel that is not the
# clear colour is a write nobody asked for.
fb_open 32 24
fb_clear 0xFF102030
fb_present
cat /dev/fb0 > out.bin
