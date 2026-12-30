#!/usr/bin/env bash
# 13 - THE READ SIDE SURVIVES THE REFUSAL. The same node as an INPUT is the
# contract's headless oracle: `cat /dev/fb0` is lifted in-process, and the
# un-lifted reads (`dd if=/dev/fb0`, `cp /dev/fb0 out`, `xxd /dev/fb0`) must
# keep compiling - a refusal that also caught reads would take the oracle
# away. `dd` here runs as an external command; on this box the node is
# root:video and the corpus user cannot open it, so dd itself fails and
# copies nothing - what the case asserts is that it BUILT and RAN (a read is
# never refused) and that the lifted read still returns the frame.
fb_open 16 8
fb_clear 0xFF112233
dd if=/dev/fb0 of=copy.bin
cat /dev/fb0 > out.bin
