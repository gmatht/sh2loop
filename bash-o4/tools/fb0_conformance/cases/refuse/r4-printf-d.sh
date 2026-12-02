#!/usr/bin/env bash
# %d is not a byte format: the shell would print DECIMAL TEXT into the
# framebuffer, which is not a frame under any reading.
printf '%d' 7 > /dev/fb0
