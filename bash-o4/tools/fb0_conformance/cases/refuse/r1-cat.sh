#!/usr/bin/env bash
# A frame cannot arrive through `cat`: cat copies a FILE, and its bytes are
# not a statement about the screen. The lift must refuse it rather than
# compile a fopen("/dev/fb0") that fails on every box without one.
cat payload.bin > /dev/fb0
