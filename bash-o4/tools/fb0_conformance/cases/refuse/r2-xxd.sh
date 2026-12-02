#!/usr/bin/env bash
# xxd -r turns hex TEXT into bytes — but the bytes come from a file the
# compiler cannot see, so the frame is unknown at compile time.
xxd -r -p payload.hex > /dev/fb0
