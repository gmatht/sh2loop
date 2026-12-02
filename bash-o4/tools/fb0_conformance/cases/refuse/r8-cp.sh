#!/usr/bin/env bash
# `cp`'s LAST operand is the destination: `cp /dev/fb0 out` is a read (kept
# accepted) and `cp frame.bin /dev/fb0` is a write (refused here). The rule is
# the operand POSITION, which is why a static destination is required.
cp frame.bin /dev/fb0
