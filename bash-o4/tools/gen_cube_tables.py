#!/usr/bin/env python3
"""Generate/verify the cube tables and fragment parameters from the script.

MIMEcroft_fb.sh is the ONE source of truth for CUBE_P / CUBE_SHADE / CUBE_I /
CUBE_UV / FACE_N and the RB_* fragment/projection parameters. This tool
copies them into the four generated artifacts:

  sh2perl/runtime/fbdev_program_gen.h   (C header used by fbdev.c)
  bash-o4/src/fb_program_gen.rs         (Rust consts + the GLSL cube UV array)
  bash-o4/src/sh/cube_tables.sh         (the bash painter's tables)
  bash-o4/src/fb_spv/oracleblocks.vert.glsl
                                        (the GPU blocks VS's cube tables)

`--check` re-reads the script and diffs all of them (and the FB_PROG_*
parameter mapping), exiting non-zero when anything is stale. This is what
tools/fb_wide_pin.sh runs; it also checks the FB_WIDE_X threshold block.

Usage:
  tools/gen_cube_tables.py [--check]
"""
import argparse
import re
import sys

ROOT = None  # resolved in main (bash-o4 dir)

ARRAYS = ["CUBE_P", "CUBE_SHADE", "CUBE_I", "CUBE_UV", "FACE_N"]
# oracleblocks.vert.glsl uses the cube geometry + UVs but has no back-face
# cull, so FACE_N is not in it.
GLSL_ARRAYS = ["CUBE_P", "CUBE_SHADE", "CUBE_I", "CUBE_UV"]

# script RB_* -> generated FB_PROG_* (only the names that differ)
PARAM_MAP = {"RB_THIN": "FB_PROG_THIN_Y"}


def read(path):
    with open(path, "r") as f:
        return f.read()


def script_arrays(src):
    out = {}
    for name in ARRAYS:
        m = re.search(rf"^{name}=\((.*?)^\)", src, re.S | re.M)
        if not m:
            raise SystemExit(f"gen_cube_tables: {name} not found in the script")
        out[name] = [int(x) for x in re.findall(r"-?\d+", m.group(1))]
    return out


def script_params(src):
    out = {}
    for m in re.finditer(r"^(RB_[A-Z0-9_]+)=(-?\d+)\s*$", src, re.M):
        out[m.group(1)] = int(m.group(2))
    return out


# ---- extraction from the generated artifacts -------------------------
def header_arrays(hdr):
    out = {}
    for name in ARRAYS:
        m = re.search(
            rf"static const [A-Za-z0-9_]+ {name}\[[^\]]*\](\[[^\]]*\])?\s*=\s*\{{(.*?)\}};",
            hdr,
            re.S,
        )
        if not m:
            raise SystemExit(f"gen_cube_tables: {name} not in the C header")
        body = re.sub(r"/\*.*?\*/", " ", m.group(2), flags=re.S)
        out[name] = [int(float(x)) for x in re.findall(r"-?\d+\.?\d*", body)]
    return out


def rust_arrays(rs):
    out = {}
    for name in ARRAYS:
        m = re.search(
            rf"pub const {name}: \[.*?\] = \[(.*?)\];", rs, re.S
        )
        if not m:
            raise SystemExit(f"gen_cube_tables: {name} not in fb_program_gen.rs")
        out[name] = [int(float(x)) for x in re.findall(r"-?\d+\.?\d*", m.group(1))]
    return out


def bash_arrays(sh):
    out = {}
    for name in ARRAYS:
        m = re.search(rf"^{name}=\((.*?)^\)", sh, re.S | re.M)
        if not m:
            raise SystemExit(f"gen_cube_tables: {name} not in cube_tables.sh")
        out[name] = [int(x) for x in re.findall(r"-?\d+", m.group(1))]
    return out


def glsl_arrays(glsl):
    """The CUBE_* literals in oracleblocks.vert.glsl.

    That file carries the GPU's own copy of the tables (CUBE_I/CUBE_P/
    CUBE_SHADE/CUBE_UV). It used to be a hand-maintained copy, and it
    drifted: faces 4-5 got an edited UV table that disagreed with the
    generated one, so two faces sampled the mirrored texel and the
    damage parity gate showed one differing pixel on every frame. So it
    is an artifact of this tool like the C header and the bash painter,
    and `--check` must see it.
    """
    out = {}
    for name in GLSL_ARRAYS:
        m = re.search(
            rf"^const (int|vec2) {name}\[\d+\] = (?:int\[\d+\]|vec2\[\d+\])\((.*?)\);",
            glsl,
            re.S | re.M,
        )
        if not m:
            raise SystemExit(f"gen_cube_tables: {name} not in oracleblocks.vert.glsl")
        if m.group(1) == "vec2":
            vals = []
            for a, b in re.findall(r"vec2\(\s*(-?\d+)\s*,\s*(-?\d+)\s*\)", m.group(2)):
                vals.extend((int(a), int(b)))
            out[name] = vals
        else:
            out[name] = [int(float(x)) for x in re.findall(r"-?\d+\.?\d*", m.group(2))]
    return out


def rs_params(rs):
    return {
        m.group(1): int(m.group(2))
        for m in re.finditer(r"^pub const (FB_PROG_[A-Z0-9_]+): i32 = (-?\d+);", rs, re.M)
    }


def header_params(hdr):
    return {
        m.group(1): int(m.group(2))
        for m in re.finditer(r"^#define (FB_PROG_[A-Z0-9_]+) (-?\d+)\s*$", hdr, re.M)
    }


# ---- emitters --------------------------------------------------------
def emit_header(hdr, arrays):
    for name, vals in arrays.items():
        pat = re.compile(
            rf"(static const [A-Za-z0-9_]+ {name}\[[^\]]*\](\[[^\]]*\])?\s*=\s*\{{)(.*?)(\}};)",
            re.S,
        )
        def rep(m):
            body = "\n" + "\n".join(
                "  " + ", ".join(str(x) for x in vals[i : i + 9]) + ","
                for i in range(0, len(vals), 9)
            ) + "\n"
            return m.group(1) + body + m.group(4)
        hdr, n = pat.subn(rep, hdr, count=1)
        if not n:
            raise SystemExit(f"gen_cube_tables: cannot rewrite header {name}")
    return hdr


def emit_scalar_rs(rs, arrays):
    for name, vals in arrays.items():
        pat = re.compile(
            rf"(pub const {name}: \[.*?\] = \[)(.*?)(\];)", re.S
        )
        def rep(m):
            ty = m.group(1)
            is_float = ("f32" in ty) or ("f64" in ty)
            fmt = (lambda x: f"{float(x)}") if is_float else (lambda x: str(int(x)))
            if name == "FACE_N":
                rows = [vals[i : i + 3] for i in range(0, len(vals), 3)]
                body = "\n" + "\n".join(
                    "    [" + ", ".join(fmt(x) for x in row) + "],"
                    for row in rows
                ) + "\n"
            else:
                body = "\n" + "\n".join(
                    "    " + ", ".join(fmt(x) for x in vals[i : i + 8]) + ","
                    for i in range(0, len(vals), 8)
                ) + "\n"
            return m.group(1) + body + m.group(3)
        rs, n = pat.subn(rep, rs, count=1)
        if not n:
            raise SystemExit(f"gen_cube_tables: cannot rewrite {name} in Rust")
    return rs


def emit_glsl_uv(rs, uv):
    pairs = [f"vec2({uv[i]}, {uv[i+1]})" for i in range(0, len(uv), 2)]
    marker = "const vec2 CUBE_UV[24] = vec2[24]("
    i = rs.index(marker) + len(marker)
    j = rs.index(");", i)     # the constructor close; the last pair closes itself
    nl_cont = "\\n\\\n"  # the two-char escape \n plus Rust line continuation
    body = nl_cont
    for k in range(0, len(pairs), 4):
        chunk = ", ".join(pairs[k : k + 4])
        body += "  " + chunk
        body += "," if k + 4 < len(pairs) else ""
        body += nl_cont
    return rs[:i] + body + rs[j:]


def emit_bash(sh, arrays):
    for name, vals in arrays.items():
        pat = re.compile(rf"^({name}=\().*?(^\))", re.S | re.M)
        def rep(m):
            per = 12 if name in ("CUBE_P", "CUBE_I") else 12
            body = "\n" + "\n".join(
                "  " + " ".join(str(x) for x in vals[i : i + per])
                for i in range(0, len(vals), per)
            ) + "\n"
            return m.group(1) + body + m.group(2)
        sh, n = pat.subn(rep, sh, count=1)
        if not n:
            raise SystemExit(f"gen_cube_tables: cannot rewrite cube_tables.sh {name}")
    return sh


def emit_glsl(glsl, arrays):
    """Rewrite the CUBE_* literals in oracleblocks.vert.glsl from the script."""
    per_line = {"CUBE_I": 12, "CUBE_P": 9, "CUBE_SHADE": 8}
    for name in ("CUBE_I", "CUBE_P", "CUBE_SHADE"):
        vals = arrays[name]
        per = per_line[name]
        pat = re.compile(
            rf"(^const int {name}\[\d+\] = int\[\d+\]\()(.*?)(\);)", re.S | re.M
        )
        def rep_int(m, vals=vals, per=per):
            lines = [
                "  " + ", ".join(str(x) for x in vals[i : i + per])
                for i in range(0, len(vals), per)
            ]
            body = "\n" + ",\n".join(lines) + ");"
            return m.group(1) + body
        glsl, n = pat.subn(rep_int, glsl, count=1)
        if not n:
            raise SystemExit(f"gen_cube_tables: cannot rewrite oracleblocks.vert.glsl {name}")
    uv = arrays["CUBE_UV"]
    pairs = [f"vec2({uv[i]}, {uv[i+1]})" for i in range(0, len(uv), 2)]
    pat = re.compile(
        r"(^const vec2 CUBE_UV\[24\] = vec2\[24\]\()(.*?)(\);)", re.S | re.M
    )
    def rep_uv(m):
        lines = [
            "  " + ", ".join(pairs[i : i + 4])
            for i in range(0, len(pairs), 4)
        ]
        body = "\n" + ",\n".join(lines) + ");"
        return m.group(1) + body
    glsl, n = pat.subn(rep_uv, glsl, count=1)
    if not n:
        raise SystemExit("gen_cube_tables: cannot rewrite oracleblocks.vert.glsl CUBE_UV")
    return glsl


def emit_params_header(hdr, params):
    for rb, val in params.items():
        fb = PARAM_MAP.get(rb, "FB_PROG_" + rb[3:])
        hdr, n = re.subn(rf"^#define {fb} -?\d+", f"#define {fb} {val}", hdr, flags=re.M)
        if not n:
            continue  # script RB_* without a generated FB_PROG_ counterpart
    return hdr


def emit_params_rs(rs, params):
    for rb, val in params.items():
        fb = PARAM_MAP.get(rb, "FB_PROG_" + rb[3:])
        rs, n = re.subn(rf"^pub const {fb}: i32 = -?\d+;", f"pub const {fb}: i32 = {val};", rs, flags=re.M)
        if not n:
            continue
    return rs


def check(arrays, params):
    bad = 0
    hdr = header_arrays(read(f"{ROOT}/../../sh2perl/runtime/fbdev_program_gen.h"))
    rs = rust_arrays(read(f"{ROOT}/../src/fb_program_gen.rs"))
    sh = bash_arrays(read(f"{ROOT}/../src/sh/cube_tables.sh"))
    glsl = glsl_arrays(read(f"{ROOT}/../src/fb_spv/oracleblocks.vert.glsl"))
    got_by_label = {"header": hdr, "rust": rs, "bash": sh}
    for name in ARRAYS:
        for label, table in got_by_label.items():
            got = table[name]
            if got != arrays[name]:
                bad += 1
                print(f"STALE {name} in {label}: script has {arrays[name][:6]}... "
                      f"generated has {got[:6]}...", file=sys.stderr)
    for name in GLSL_ARRAYS:
        got = glsl[name]
        if got != arrays[name]:
            bad += 1
            print(f"STALE {name} in glsl: script has {arrays[name][:6]}... "
                  f"generated has {got[:6]}...", file=sys.stderr)
    gp = header_params(read(f"{ROOT}/../../sh2perl/runtime/fbdev_program_gen.h"))
    rp = rs_params(read(f"{ROOT}/../src/fb_program_gen.rs"))
    for rb, val in params.items():
        fb = PARAM_MAP.get(rb, "FB_PROG_" + rb[3:])
        for label, got in (("header", gp.get(fb)), ("rust", rp.get(fb))):
            if got is not None and got != val:
                bad += 1
                print(f"STALE {rb}={val} but {fb}={got} in {label}", file=sys.stderr)
    if bad:
        print(f"gen_cube_tables: {bad} stale artifact(s); re-run without --check",
              file=sys.stderr)
        return 1
    print("gen_cube_tables: all cube tables and parameters match the script")
    return 0


def generate(arrays, params):
    hp = f"{ROOT}/../../sh2perl/runtime/fbdev_program_gen.h"
    rp = f"{ROOT}/../src/fb_program_gen.rs"
    bp = f"{ROOT}/../src/sh/cube_tables.sh"
    gp = f"{ROOT}/../src/fb_spv/oracleblocks.vert.glsl"
    hdr = emit_header(read(hp), arrays)
    hdr = emit_params_header(hdr, params)
    rs = emit_scalar_rs(read(rp), arrays)
    rs = emit_glsl_uv(rs, arrays["CUBE_UV"])
    rs = emit_params_rs(rs, params)
    sh = emit_bash(read(bp), arrays)
    glsl = emit_glsl(read(gp), arrays)
    with open(hp, "w") as f:
        f.write(hdr)
    with open(rp, "w") as f:
        f.write(rs)
    with open(bp, "w") as f:
        f.write(sh)
    with open(gp, "w") as f:
        f.write(glsl)
    print("gen_cube_tables: regenerated the four artifacts from MIMEcroft_fb.sh")
    return 0


def main():
    global ROOT
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--script", default=None, help=argparse.SUPPRESS)
    ap.add_argument("--bin", default=None, help=argparse.SUPPRESS)
    ap.add_argument("--shir", default=None, help=argparse.SUPPRESS)
    a = ap.parse_args()
    ROOT = __file__.rsplit("/", 1)[0]
    src = read(f"{ROOT}/../MIMEcroft_fb.sh")
    arrays = script_arrays(src)
    params = script_params(src)
    return check(arrays, params) if a.check else generate(arrays, params)


if __name__ == "__main__":
    raise SystemExit(main())
