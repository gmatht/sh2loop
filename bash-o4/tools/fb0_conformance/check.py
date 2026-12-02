#!/usr/bin/env python3
"""Check one fb0 conformance case against its golden.

    check.py GOLDEN FRAME STDOUT

GOLDEN is `cases/NN-*.golden`; FRAME is the case's `cat /dev/fb0 > out.bin`;
STDOUT is what the program printed. One clause per line, `#` comments and
blank lines ignored:

    size  W H         the frame is exactly W*H*4 bytes (sets W/H for px/row)
    all   RRGGBB      every pixel of the frame is this colour
    px    X Y RRGGBB  this one pixel is this colour
    row   Y RRGGBB    every pixel of row Y is this colour
    stdout TEXT       the program printed exactly this line

The frame is the node's write layout (B,G,R,X per pixel), so the clauses
speak the READ side of the same contract the case wrote.

Exit status is the verdict: 0 when every clause holds, 1 when any does not
(one line per failure on stdout), 2 on a usage or file error. A checker that
could not compare must never read as a pass, so it never prints a sentinel
the caller could miss.
"""
import sys


def main(argv):
    if len(argv) != 4:
        print(f"usage: {argv[0]} GOLDEN FRAME STDOUT", file=sys.stderr)
        return 2
    golden, frame_path, stdout_path = argv[1:4]

    try:
        lines = open(golden, encoding="utf-8").read().splitlines()
    except OSError as e:
        print(f"cannot read the golden: {e}", file=sys.stderr)
        return 2

    try:
        out = open(stdout_path, "rb").read().decode("utf-8", "replace").splitlines()
    except OSError:
        out = []

    bad = []
    width = height = None
    cached = []
    saw_clause = False

    def frame_bytes():
        # Lazy: a case may only assert stdout (09-geometry writes no out.bin).
        if not cached:
            try:
                cached.append(open(frame_path, "rb").read())
            except OSError as e:
                raise ValueError(f"cannot read the captured frame: {e}")
        return cached[0]

    def rgb(hexv):
        if len(hexv) != 6:
            raise ValueError(f"{hexv!r} is not RRGGBB")
        return bytes.fromhex(hexv)[::-1]

    def maybe_size(clause):
        nonlocal width, height
        w, h = (int(v) for v in clause.split())
        if w <= 0 or h <= 0:
            raise ValueError(f"bad size {clause!r}")
        got = len(frame_bytes())
        if got != w * h * 4:
            bad.append(f"size {w} {h}: the frame is {got} bytes, not {w * h * 4}")
        else:
            width, height = w, h

    for raw in lines:
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        what, _, rest = line.partition(" ")
        rest = rest.strip()
        saw_clause = True
        try:
            if what == "stdout":
                if rest not in out:
                    bad.append(f"stdout: expected {rest!r}, got {out}")
            elif what == "size":
                maybe_size(rest)
            elif what == "all":
                want, frame = rgb(rest), frame_bytes()
                n = len(frame) // 4
                if not n:
                    bad.append("all: the frame is empty")
                    continue
                wrong = [i for i in range(n) if frame[i * 4:i * 4 + 3] != want]
                if wrong:
                    i = wrong[0]
                    bad.append(f"all {rest}: {len(wrong)} of {n} pixels differ, "
                               f"first at pixel {i} is {frame[i * 4:i * 4 + 3][::-1].hex()}")
            elif what == "px":
                x, y, hexv = rest.split()
                x, y, want = int(x), int(y), rgb(hexv)
                frame = frame_bytes()
                if width is None:
                    raise ValueError("px needs a size clause first")
                if not (0 <= x < width and 0 <= y < height):
                    bad.append(f"px {x} {y}: outside the {width}x{height} frame")
                    continue
                i = y * width + x
                got = frame[i * 4:i * 4 + 3]
                if got != want:
                    bad.append(f"px {x} {y} {hexv}: is rgb {got[::-1].hex()}")
            elif what == "row":
                y, hexv = rest.split()
                y, want = int(y), rgb(hexv)
                frame = frame_bytes()
                if width is None:
                    raise ValueError("row needs a size clause first")
                if not (0 <= y < height):
                    bad.append(f"row {y}: outside the {height}-row frame")
                    continue
                got = [frame[(y * width + x) * 4:(y * width + x) * 4 + 3]
                       for x in range(width)]
                wrong = [x for x, g in enumerate(got) if g != want]
                if wrong:
                    x = wrong[0]
                    bad.append(f"row {y} {hexv}: {len(wrong)} of {width} differ, "
                               f"first at x={x} is rgb {got[x][::-1].hex()}")
            else:
                bad.append(f"unknown clause {what!r}")
        except ValueError as e:
            bad.append(f"{line}: {e}")

    if not saw_clause:
        bad.append("the golden asserts nothing")
    for m in bad:
        print(m)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
