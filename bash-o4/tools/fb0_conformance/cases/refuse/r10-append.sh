#!/usr/bin/env bash
# An APPEND to the node is not a frame: `>>` concatenates onto whatever the
# screen holds. The lift lowers only a truncated frame write (`>`), so the
# append is refused at compile time rather than compiled into a run-time
# fopen("/dev/fb0", "a") that fails without the node.
x="$x"  # a harmless earlier command the optimizer removes: the write is not at index 0
printf '%b' '\x11\x22\x33\xff' >> /dev/fb0
