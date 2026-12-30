#!/usr/bin/env bash
# A write under `&&` is NOT an IrStmt::Redirect: the frontend keeps each
# command as a `redirect` CALL expression inside a BinOp, so the lift has no
# statement to replace and used to leave the whole thing to a run-time
# `system()` that wrote /dev/fb0 and failed there. The refusal now scans
# expressions too (fbdev_frame::scan_expr), so this is the same compile-time
# #error as a bare `cat > /dev/fb0` - and it fires for BOTH sides.
x="$x"  # a harmless earlier command the optimizer removes: the write is not at index 0
printf '%b' '\x01\x02\x03\xff' > /dev/fb0 && cat payload.bin > /dev/fb0
