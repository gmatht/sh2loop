#!/usr/bin/env python3
"""fuzz-gen.py — random valid shell snippets, differential vs bash.

Generates small valid shell programs over four families (arithmetic,
parameter expansion, globs, heredocs), runs each under bash and through the
otranspilerl outputs (Perl, ESTree, Rust), and compares stdout + exit code.

Usage:
    python3 harness/fuzz-gen.py [--count N] [--seed S]
        [--targets pl,estree,rust] [--keep]
"""
import argparse
import os
import random
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CLI = os.environ.get("OTRANSPILERL_BIN",
                     os.path.join(ROOT, "otranspilerl/target/debug/otranspilerl-cli"))
RUNNER = os.path.join(ROOT, "harness/estree-runner.mjs")
TIMEOUT = 15


def rint(r, lo=-9, hi=20):
    return r.randint(lo, hi)


# ---------------------------------------------------------------- families

def gen_arith(r):
    a, b, c = rint(r), rint(r), rint(r)
    if b <= 0:
        b = r.choice([1, 2, 3, 5])
    forms = [
        f"echo $(({a} + {b} * {c}))",
        f"echo $((({a} + {b}) * {c}))",
        f"echo $(({a} - {b}))",
        f"echo $(({a} / {b}))",
        f"echo $(({a} % {b}))",
        f"a={a}; b={b}; echo $((a + b)); echo $((a * b)); echo $((a / b))",
        f"a={a}; echo $((a++)); echo $((a)); echo $((++a))",
        f"a={a}; b={b}; echo $((a < b)); echo $((a == b)); echo $((a >= b))",
        f"a={a}; b={b}; echo $((a & b)); echo $((a | b)); echo $((a ^ b))",
        f"a={a}; echo $((a << 1)); echo $((a >> 1))",
        f"a={a}; b={b}; echo $((a ? b : {c}))",
        f"a={a}; b={b}; echo $((a && b)); echo $((a || b)); echo $((!a))",
        f"echo \"val=$(({a} + {b})) end\"",
        f"x={a}; x=$((x + {b})); echo \"$x\"",
        f"echo $(({a} ** 2))",
    ]
    return r.choice(forms) + "\n"


def gen_param(r):
    words = ["hello", "world", "foobar", "abcabc", "a1b2c3", "shell"]
    w = r.choice(words)
    w2 = r.choice(words)
    forms = [
        f"x={w}; echo \"${{x}}\"; echo \"${{#x}}\"",
        f"x={w}; echo \"${{x:{r.randint(0,2)}:{r.randint(1,4)}}}\"",
        f"x={w}; unset y; echo \"${{y:-{w2}}}\"; y={w2}; echo \"${{y:-{w}}}\"",
        f"unset y; echo \"${{y:={w2}}}\"; echo \"$y\"",
        f"x={w}; echo \"${{x:+set}}\"; unset y; echo \"${{y:+set}}\"",
        f"x={w}; echo \"${{x#{w[:2]}}}\"; echo \"${{x%{w[-2:]}}}\"",
        f"x={w}{w2}; echo \"${{x/{w2}/X}}\"; echo \"${{x//{r.choice(['a','o','l'])}/Z}}\"",
        f"x={w}; echo \"${{x^^}}\"; echo \"${{x,,}}\"; echo \"${{x^}}\"; echo \"${{x,}}\"",
        f"arr=({w} {w2} tail); echo \"${{arr[1]}}\"; echo \"${{#arr[@]}}\"",
        f"arr=({w} {w2} tail); echo \"${{arr[@]}}\"; echo \"${{arr[*]}}\"",
        f"arr=({w} {w2}); echo \"${{arr[@]:1}}\"",
        f"x=\"  {w}  \"; echo \"${{x# }}\"; echo \"${{x% }}\"",
        f"x={w}; y=\"${{x}}\"; echo \"${{y}}-{w2}\"",
        f"prefix_a=x; prefix_b=y; echo \"${{!prefix*}}\"",
        f"x={w}; echo \"${{x:-{w2}}}\" \"${{x:+alt}}\" \"${{#x}}\"",
    ]
    return r.choice(forms) + "\n"


def gen_glob(r):
    forms = [
        "for f in *.txt; do echo \"f=$f\"; done",
        "echo *.txt; echo *.log; echo [ab].txt",
        "for f in a*; do echo \"$f\"; done",
        "case \"alpha.txt\" in *.txt) echo txt;; *) echo other;; esac",
        "case \"zzz\" in a*) echo A;; z*) echo Z;; *) echo other;; esac",
        "v=b.txt; case \"$v\" in [ab].txt) echo hit;; *) echo miss;; esac",
        "echo \"*.txt\" '*.txt' *.txt",
        "set -- a.txt b.txt; for f in \"$@\"; do echo \"$f\"; done",
        "for f in *; do echo \"$f\"; done",
        "n=0; for f in *.txt; do n=$((n + 1)); done; echo \"$n\"",
    ]
    return r.choice(forms) + "\n"


def gen_heredoc(r):
    w = r.choice(["hi", "line one", "a=b", "tab\tsep"])
    v = r.choice(["7", "hello", "xyz"])
    forms = [
        "cat <<EOF\n" + w + "\nEOF\n",
        "x=" + v + "; cat <<EOF\nx is $x\nEOF\n",
        "x=" + v + "; cat <<'EOF'\nx is $x\nEOF\n",
        "cat <<-EOF\n\tindented " + w + "\n\tEOF\n",
        "v=$(cat <<EOF\n" + w + "\nEOF\n); echo \"[$v]\"",
        "cat <<EOF > /tmp/fuzz_hd_$$.txt\n" + w + "\nEOF\ncat /tmp/fuzz_hd_$$.txt; rm -f /tmp/fuzz_hd_$$.txt",
        "cat <<EOF\n{ \"k\": \"" + w + "\" }\nEOF\n",
        "cat <<EOF\n$((1 + 2))\nEOF\n",
        "x=one; cat <<EOF\nbefore ${x} after\nEOF",
        "cat <<'EOF'\n$((1 + 2)) ${x}\nEOF",
    ]
    return r.choice(forms) + "\n"


GENERATORS = {
    "arith": gen_arith,
    "param": gen_param,
    "glob": gen_glob,
    "heredoc": gen_heredoc,
}


# ------------------------------------------------------------------ runner

def run(cmd, cwd, env=None):
    e = dict(os.environ)
    e.pop("BASH_ENV", None)
    e["LC_ALL"] = "C"
    e["OTRANSPILER_ROOT"] = ROOT
    if env:
        e.update(env)
    try:
        p = subprocess.run(cmd, cwd=cwd, env=e, stdout=subprocess.PIPE,
                           stderr=subprocess.PIPE, timeout=TIMEOUT)
        return p.returncode, p.stdout
    except subprocess.TimeoutExpired:
        return 124, b""


def render(target, sh, out_path, cwd):
    args = [CLI]
    if target == "estree":
        args += ["-O3", "--target", "estree", sh]
    else:
        args += ["--target", target, sh]
    rc, buf = run(args, cwd)
    if rc != 0 or not buf:
        return False
    open(out_path, "wb").write(buf)
    return True


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--count", type=int, default=100)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--targets", default="pl,estree")
    ap.add_argument("--keep", action="store_true")
    ap.add_argument("--max-fails", type=int, default=20)
    args = ap.parse_args()

    targets = [t.strip() for t in args.targets.split(",") if t.strip()]
    r = random.Random(args.seed)
    names = list(GENERATORS)
    work = tempfile.mkdtemp(prefix="fuzz-gen-")
    # fixture files for glob cases
    for n in ("a.txt", "b.txt", "c.log"):
        open(os.path.join(work, n), "w").write(n + "\n")

    fails = []
    stats = {}
    for i in range(args.count):
        fam = names[i % len(names)]
        src = GENERATORS[fam](r)
        case_dir = os.path.join(work, f"case{i:04d}")
        out_dir = os.path.join(work, "_out", f"case{i:04d}")
        os.makedirs(case_dir, exist_ok=True)
        os.makedirs(out_dir, exist_ok=True)
        for n in ("a.txt", "b.txt", "c.log"):
            shutil.copy(os.path.join(work, n), os.path.join(case_dir, n))
        sh = os.path.join(case_dir, "case.sh")
        open(sh, "w").write("#!/bin/bash\n" + src)
        os.chmod(sh, 0o755)

        brc, bout = run(["bash", "case.sh"], case_dir)
        for t in targets:
            stats.setdefault(t, {"pass": 0, "fail": 0, "skip": 0})
            if t == "pl":
                pl = os.path.join(out_dir, "case.pl")
                if not render("pl", sh, pl, out_dir):
                    stats[t]["skip"] += 1
                    continue
                rc, out = run(["perl", "-M5.010", "-e",
                               '$0 = shift @ARGV; my $__f = shift @ARGV; do $__f',
                               sh, pl], case_dir)
            elif t == "estree":
                js = os.path.join(out_dir, "case.json")
                if not render("estree", sh, js, out_dir):
                    stats[t]["skip"] += 1
                    continue
                rc, out = run(["node", RUNNER, js, "--source", sh], case_dir)
            elif t == "rust":
                rs = os.path.join(out_dir, "case.rs")
                if not render("rs", sh, rs, out_dir):
                    stats[t]["skip"] += 1
                    continue
                exe = os.path.join(out_dir, "case.bin")
                crc, cerr = run(["rustc", "--edition", "2021", "-o", exe, rs], out_dir)
                if crc != 0:
                    stats[t]["fail"] += 1
                    fails.append((i, fam, t, "rustc", src, bout, b"", brc))
                    continue
                rc, out = run([exe], case_dir)
            else:
                continue
            if rc == brc and out == bout:
                stats[t]["pass"] += 1
            else:
                stats[t]["fail"] += 1
                fails.append((i, fam, t, f"rc {brc} vs {rc}", src, bout, out, brc))

    print(f"cases={args.count} seed={args.seed} work={work}")
    for t, s in stats.items():
        print(f"  {t}: pass={s['pass']} fail={s['fail']} skip={s['skip']}")
    if fails:
        print(f"FAILURES ({len(fails)} recorded, showing up to {args.max_fails}):")
        for i, fam, t, why, src, bout, out, brc in fails[:args.max_fails]:
            print(f"--- case{i:04d} [{fam}] target={t} {why}")
            print("SRC:", repr(src))
            print("BASH:", repr(bout))
            print("GOT :", repr(out))
    print(f"failure details dir: {work}")
    if not args.keep and not fails:
        shutil.rmtree(work, ignore_errors=True)
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
