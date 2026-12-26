#!/usr/bin/env python3
"""Fuzz harness: compare rust-frontend lowered integer ops against native rustc."""
import argparse, os, random, subprocess, sys, tempfile, shutil

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
FE = os.environ.get("RUST_FRONTEND", os.path.join(ROOT, "sh2perl/frontends/rust-frontend/target/debug/rust-frontend"))
CLI = os.environ.get("OTRANSPILERL", os.path.join(ROOT, "otranspilerl/target/debug/otranspilerl-cli"))
RUNNER = os.path.join(ROOT, "harness/estree-runner.mjs")
NODE = os.environ.get("NODE", "node")
RUSTC = os.environ.get("RUSTC", None)

SIGNED = ["i8", "i16", "i32", "i64"]
UNSIGNED = ["u8", "u16", "u32", "u64"]
TYPES = SIGNED + UNSIGNED

RANGES = {
    "i8": (-128, 127), "i16": (-32768, 32767), "i32": (-2147483648, 2147483647),
    "i64": (-9223372036854775808, 9223372036854775807),
    "u8": (0, 255), "u16": (0, 65535), "u32": (0, 4294967295),
    "u64": (0, 18446744073709551615),
}

BINARY_OPS = ["checked_add", "checked_sub", "checked_mul", "checked_div", "checked_rem",
               "saturating_add", "saturating_sub", "saturating_mul",
               "wrapping_add", "wrapping_sub", "wrapping_mul"]
UNARY_OPS = ["checked_neg", "saturating_neg", "wrapping_neg",
             "checked_abs", "saturating_abs", "wrapping_abs"]


def rand_val(ty):
    lo, hi = RANGES[ty]
    if random.random() < 0.4:
        return random.choice([lo, hi, 0, 1, (lo + 1) if lo < 0 else 0, lo + 1, hi - 1])
    return random.randint(lo, hi)


def rustc_cmd():
    if RUSTC:
        return [RUSTC]
    return ["rustup", "run", "1.90", "rustc"]


def run_native(src, tmpdir):
    path = os.path.join(tmpdir, "prog.rs")
    with open(path, "w") as f:
        f.write(src)
    binp = os.path.join(tmpdir, "prog")
    r = subprocess.run(rustc_cmd() + [path, "-o", binp], capture_output=True, text=True, timeout=60)
    if r.returncode != 0:
        return None, "compile: " + (r.stderr or "")[:200]
    r2 = subprocess.run([binp], capture_output=True, text=True, timeout=20)
    return r2.stdout, None


def run_transpiled(src, tmpdir):
    path = os.path.join(tmpdir, "prog.rs")
    with open(path, "w") as f:
        f.write(src)
    a1 = os.path.join(tmpdir, "prog.a1.json")
    with open(a1, "w") as f:
        r = subprocess.run([FE, "--shir", path, "--raw"], stdout=f, stderr=subprocess.PIPE, text=True, timeout=120)
    if r.returncode != 0:
        return None, "refuse/emit: " + (r.stderr or "")[:200]
    estree = os.path.join(tmpdir, "prog.estree.json")
    with open(estree, "w") as f:
        r = subprocess.run([CLI, "-", "--target", "estree"], stdin=open(a1), stdout=f, stderr=subprocess.PIPE, text=True, timeout=120)
    if r.returncode != 0:
        return None, "convert: " + (r.stderr or "")[:200]
    r2 = subprocess.run([NODE, RUNNER, estree], capture_output=True, text=True, timeout=30)
    if r2.returncode != 0:
        return None, "run: " + (r2.stderr or "")[:200]
    return r2.stdout, None


def gen_program(rng):
    ty = rng.choice(TYPES)
    n = rng.randint(1, 6)
    x = rand_val(ty)
    y = rand_val(ty)
    lines = ["fn main() {"]
    lines.append("    let x: %s = %d;" % (ty, x))
    lines.append("    let y: %s = %d;" % (ty, y))
    for _ in range(n):
        op = rng.choice(BINARY_OPS + UNARY_OPS)
        if ty.startswith("u") and ("neg" in op or "abs" in op):
            continue
        if op in BINARY_OPS:
            expr = "x.%s(y)" % op
        else:
            expr = "x.%s()" % op
        if op.startswith("checked_"):
            lines.append('    println!("{}", %s.unwrap_or(0));' % expr)
        else:
            lines.append('    println!("{}", %s);' % expr)
    lines.append("}")
    return "\n".join(lines) + "\n"


def norm(s):
    if s is None:
        return None
    return s.strip()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--iters", type=int, default=200)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--keep", action="store_true")
    args = ap.parse_args()
    rng = random.Random(args.seed)

    mismatches = 0
    skipped = 0
    tested = 0
    for i in range(args.iters):
        src = gen_program(rng)
        tmpdir = tempfile.mkdtemp(prefix="rustfuzz_")
        try:
            exp, eerr = run_native(src, tmpdir)
            if eerr:
                skipped += 1
                continue
            act, aerr = run_transpiled(src, tmpdir)
            if aerr:
                skipped += 1
                continue
            tested += 1
            if norm(exp) != norm(act):
                mismatches += 1
                print("=== MISMATCH iter %d ===" % i)
                print("--- src ---")
                print(src)
                print("--- expected (rustc) ---")
                print(exp)
                print("--- actual (transpiled) ---")
                print(act)
                if mismatches >= 20:
                    print("too many mismatches, stopping")
                    break
        finally:
            if not args.keep:
                shutil.rmtree(tmpdir, ignore_errors=True)

    print("\nsummary: tested=%d skipped=%d mismatches=%d (iters=%d)" % (tested, skipped, mismatches, args.iters))
    return 1 if mismatches > 0 else 0


if __name__ == "__main__":
    sys.exit(main())
