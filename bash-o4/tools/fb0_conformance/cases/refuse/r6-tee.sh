#!/usr/bin/env bash
# `tee` writes every file operand, so `tee /dev/fb0` is a write to the device
# expressed as an ARGUMENT, not a redirect: there is nothing for the lift to
# rewrite, and before this case it compiled to a run-time `tee` that failed on
# a box without the node. Refused at compile time like the redirect forms.
tee /dev/fb0 < payload.bin
