#!/usr/bin/env bash
# xxd -r turns hex TEXT into bytes — but the bytes come from a file the
# compiler cannot see, so the frame is unknown at compile time.
x="$x"  # a harmless earlier command the optimizer removes: the write is not at index 0
xxd -r -p payload.hex > /dev/fb0
