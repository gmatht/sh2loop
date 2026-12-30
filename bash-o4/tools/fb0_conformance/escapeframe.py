#!/usr/bin/env python3
"""escapeframe.py — judge one row of the `printf '%b'` differential.

The expectation is REAL BASH's byte stream for the same format string (the
caller writes it, zero-padded to a whole pixel so no byte is dropped on the
device side). This script applies only the FRAMING the device then imposes:

  * the payload is B, G, R, X per pixel, little-endian 0xAARRGGBB;
  * the X byte is not carried — put_px forces the pixel opaque, so a capture
    always reads ff there (a written `\\x80` alpha must come back `ff`);
  * pixels past the payload keep whatever the surface held (the corpus case
    clears to 0xFF000000 first, so they read 00 00 00 ff).

Every non-alpha byte is compared, so a decoder that adds, drops or reorders
anything inside the payload fails here. A divergence confined to a trailing
sub-pixel fragment cannot be observed through /dev/fb0 at all (the device
drops it) — that is why sh2perl/runtime/tools/fbdev-frame-diff.sh compares
fb_frame_decode's bytes directly; this file pins the framed path.

usage: escapeframe.py EXPECTED.bin CAPTURE.bin W H
exit 0 = identical, 1 = mismatch (with the first difference), 2 = bad input.
"""
import sys


def main(argv):
    if len(argv) != 5:
        print("usage: escapeframe.py EXPECTED.bin CAPTURE.bin W H")
        return 2
    exp_path, cap_path, w, h = argv[1], argv[2], int(argv[3]), int(argv[4])
    exp = open(exp_path, "rb").read()
    cap = open(cap_path, "rb").read()
    total = w * h * 4

    if len(exp) % 4:
        print("bad expectation: %d bytes is not a whole number of pixels" % len(exp))
        return 2
    if len(exp) > total:
        print("bad expectation: %d payload bytes exceed the %dx%d surface" % (len(exp), w, h))
        return 2
    if len(cap) != total:
        print("capture is %d bytes, expected W*H*4 = %d" % (len(cap), total))
        return 1

    want = bytearray()
    for i in range(0, len(exp), 4):
        want += exp[i:i + 3] + b"\xff"
    while len(want) < total:
        want += b"\x00\x00\x00\xff"

    if bytes(want) == cap:
        return 0

    for i in range(total):
        if want[i] != cap[i]:
            px = i // 4
            print("first difference at byte %d (pixel %d, %s): bash=%02x device=%02x"
                  % (i, px, "BGRX"[i % 4], want[i], cap[i]))
            lo, hi = max(0, i - 8), min(total, i + 8)
            print("  bash  : %s" % " ".join("%02x" % b for b in want[lo:hi]))
            print("  device: %s" % " ".join("%02x" % b for b in cap[lo:hi]))
            break
    print("  bash bytes : %s" % " ".join("%02x" % b for b in exp))
    print("  device bytes: %s" % " ".join("%02x" % b for b in cap[:len(exp)]))
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
