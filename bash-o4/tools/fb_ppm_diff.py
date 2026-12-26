#!/usr/bin/env python3
"""fb_ppm_diff.py A.ppm B.ppm — compare the PIXELS of two binary P6 PPMs.

The two writers in MIMEcroft do not agree on header whitespace:
rb_dump_ppm (pixels path) emits `P6 W H 255\n`, fb_dump_ppm (device path)
emits `P6\nW H\n255\n`. A byte compare would report a diff on every case
for that reason alone, so this parses the header (comments allowed, per the
PPM spec) and compares only the RGB payload.

Prints one TSV row:
  width  height  diff_pixels  total_pixels  pct  max_abs  mean_abs
Exits 0 on a successful comparison (identical or different), 2 if a file
cannot be parsed or the geometries disagree (that is not a pixel result).
"""
import sys


def read_ppm(path):
    with open(path, "rb") as f:
        data = f.read()
    if not data.startswith(b"P6"):
        raise ValueError(f"{path}: not a binary P6 PPM")
    fields = []
    i = 2
    n = len(data)
    while len(fields) < 3:
        while i < n and data[i : i + 1].isspace():
            i += 1
        if i < n and data[i : i + 1] == b"#":
            while i < n and data[i : i + 1] != b"\n":
                i += 1
            continue
        start = i
        while i < n and not data[i : i + 1].isspace():
            i += 1
        if start == i:
            raise ValueError(f"{path}: truncated header")
        fields.append(int(data[start:i]))
    if i >= n or not data[i : i + 1].isspace():
        raise ValueError(f"{path}: header not terminated by whitespace")
    i += 1  # exactly one whitespace byte separates the header and the raster
    w, h, maxval = fields
    if maxval != 255:
        raise ValueError(f"{path}: maxval {maxval} != 255")
    need = w * h * 3
    pix = data[i : i + need]
    if len(pix) != need:
        raise ValueError(f"{path}: raster is {len(pix)} bytes, need {need}")
    return w, h, pix


def main():
    if len(sys.argv) == 3 and sys.argv[1] == "--info":
        try:
            w, h, _ = read_ppm(sys.argv[2])
        except (OSError, ValueError) as e:
            print(f"fb_ppm_diff: {e}", file=sys.stderr)
            return 2
        print(f"{w}\t{h}")
        return 0
    if len(sys.argv) != 3:
        print(f"usage: {sys.argv[0]} [--info] A.ppm [B.ppm]", file=sys.stderr)
        return 2
    try:
        wa, ha, a = read_ppm(sys.argv[1])
        wb, hb, b = read_ppm(sys.argv[2])
    except (OSError, ValueError) as e:
        print(f"fb_ppm_diff: {e}", file=sys.stderr)
        return 2
    if (wa, ha) != (wb, hb):
        print(f"fb_ppm_diff: geometry {wa}x{ha} != {wb}x{hb}", file=sys.stderr)
        return 2

    diff = 0
    total = wa * ha
    max_abs = 0
    sum_abs = 0
    for k in range(0, len(a), 3):
        d0 = abs(a[k] - b[k])
        d1 = abs(a[k + 1] - b[k + 1])
        d2 = abs(a[k + 2] - b[k + 2])
        if d0 or d1 or d2:
            diff += 1
            m = max(d0, d1, d2)
            if m > max_abs:
                max_abs = m
        sum_abs += d0 + d1 + d2
    pct = 100.0 * diff / total if total else 0.0
    mean_abs = sum_abs / (total * 3) if total else 0.0
    print(f"{wa}\t{ha}\t{diff}\t{total}\t{pct:.4f}\t{max_abs}\t{mean_abs:.6f}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
