#!/usr/bin/env bash
# 09 — the READ side: `geom=$(cat /dev/fb0)` asks the node what it IS. A
# program that writes frames no longer hardcodes its size.
fb_open 40 30
geom=$(cat /dev/fb0)
echo "geom=[$geom]"
