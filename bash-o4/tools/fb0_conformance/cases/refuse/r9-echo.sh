#!/usr/bin/env bash
# `echo` is not a frame writer: it prints TEXT, and `-e` decodes escapes
# into the text — but the lift only lowers printf's `%s`/`%b`. The bytes of
# an echo are a folded text value at compile time, so the write is refused,
# not compiled into a fopen("/dev/fb0") that fails on every box without one.
x="$x"  # a harmless earlier command the optimizer removes: the write is not at index 0
echo -e '\x11\x22\x33\xff' > /dev/fb0
