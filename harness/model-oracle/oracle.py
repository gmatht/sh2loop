#!/usr/bin/env python3
"""Corpus generator, comparator, coverage check and perturbation source for the
model-as-oracle harness.

The corpus is deterministic for a seed, so a different result means a change
in the transform, not in the inputs.

  oracle.py gen --cases N --seed S --out FILE
  oracle.py coverage --corpus FILE --mode M [--mode M ...]
  oracle.py compare --corpus FILE --twin FILE --real FILE [--quiet]
  oracle.py mutate-twin --mode M --in FILE --out FILE
  oracle.py mutate-real --mode M --in FILE --out FILE

`mutate-*` write a copy with one mode-specific change and fail if the anchor is
not unique. Exit: 0 ok; 1 mismatch/thin corpus/bad anchor.
"""

import argparse
import sys

MODES = ["perl", "tr", "capture", "echo", "bre"]

# Characters/escape pairs each mode must see in the corpus. Encode modes need
# the RAW character that triggers the arm; decode modes need the ESCAPE PAIR
# their parser reads.
REQUIRED = {
    "perl": [('"', '"'), ("\\", "\\"), ("$", "$"), ("@", "@"),
             ("\n", "\\n"), ("\t", "\\t"), ("\r", "\\r")],
    "tr": [("\n", "\\n"), ("\t", "\\t"), ("\r", "\\r"), ("\x0c", "\\f"),
           ("\0", "\\0"), ("\\", "\\\\")],
    "capture": [("\\n", "\\n"), ("\\t", "\\t"), ("\\r", "\\r"), ("\\\\", "\\\\")],
    "echo": [("\\a", "\\a"), ("\\b", "\\b"), ("\\f", "\\f"), ("\\n", "\\n"),
             ("\\r", "\\r"), ("\\t", "\\t"), ("\\v", "\\v"), ("\\0", "\\0"),
             ("\\\\", "\\\\")],
    "bre": [(c, c) for c in "\\ . + * ? ( ) [ ] { } ^ $ |".split()],
}
DECODE = {"capture", "echo"}

# Fixed cases: raw strings for encode modes, escape samples for decode modes.
FIXED = [
    "",
    "a",
    "$",
    "@",
    '"',
    "\\",
    "a$b",
    'say "hi"',
    "$@\"\\",
    "\n\t\r",
    "echo $HOME",
    "`id`",
    "a\\nb",
    "100%",
    "${x}",
    "@ARGV",
    # escape samples for the decode modes (literal backslash + key)
    "\\n",
    "\\t",
    "\\r",
    "\\a",
    "\\b",
    "\\f",
    "\\v",
    "\\0",
    "\\\\",
    "\\q",
    "a\\nb",
    "\\n\\t\\\\",
]

CRITICAL = list("\"'\\$@%{}()[];&|<>*?^`~=+-/:.,! \t\n\r\x0b\x0c\x01\x1f\0")
UNICODE = ["é", "ü", "€", "→", "😀", "Ω"]


class Rng:
    """xorshift64*, so the corpus does not depend on Python's random module."""

    def __init__(self, seed):
        self.s = seed & 0xFFFFFFFFFFFFFFFF or 0x9E3779B97F4A7C15

    def next(self):
        x = self.s
        x ^= (x >> 12) & 0xFFFFFFFFFFFFFFFF
        x ^= (x << 25) & 0xFFFFFFFFFFFFFFFF
        x ^= (x >> 27) & 0xFFFFFFFFFFFFFFFF
        self.s = x & 0xFFFFFFFFFFFFFFFF
        return (self.s * 0x2545F4914F6CDD1D) & 0xFFFFFFFFFFFFFFFF

    def below(self, n):
        return self.next() % n


def gen_line(rng):
    n = rng.below(25)
    out = []
    for _ in range(n):
        r = rng.below(100)
        if r < 40:
            out.append(CRITICAL[rng.below(len(CRITICAL))])
        elif r < 65:
            out.append(chr(0x20 + rng.below(0x5F)))
        elif r < 85:
            out.append(UNICODE[rng.below(len(UNICODE))])
        else:
            out.append(chr(0x01 + rng.below(0x1F)))
    return "".join(out)


def cmd_gen(a):
    rng = Rng(a.seed)
    lines = list(FIXED)
    while len(lines) < a.cases:
        lines.append(gen_line(rng))
    with open(a.out, "w", encoding="utf-8") as f:
        for s in lines:
            f.write(s.encode("utf-8").hex() + "\n")
    print(f"model-oracle: generated {len(lines)} case(s) (seed {a.seed})")
    return 0


def cmd_coverage(a):
    cases = []
    with open(a.corpus, encoding="utf-8") as f:
        for line in f:
            cases.append(bytes.fromhex(line.strip()).decode("utf-8"))
    thin = 0
    for mode in a.mode:
        if mode not in REQUIRED:
            print(f"model-oracle: unknown mode {mode!r}", file=sys.stderr)
            return 1
        # For encode modes the RAW character must appear; for decode modes the
        # escape PAIR must appear.
        samples = [e for (_, e) in REQUIRED[mode]] if mode in DECODE else \
                  [c for (c, _) in REQUIRED[mode]]
        missing = [s for s in samples if not any(s in cs for cs in cases)]
        hits = sum(1 for cs in cases if any(s in cs for s in samples))
        print(f"model-oracle: [{mode}] {len(samples)} class(es), {hits} case(s) hit; "
              + ("all present" if not missing else "MISSING " + " ".join(repr(m) for m in missing)))
        if missing:
            thin += 1
    if thin:
        print(f"model-oracle: thin corpus for {thin} mode(s); refusing to call it green",
              file=sys.stderr)
        return 1
    return 0


def read_hex(path):
    with open(path, encoding="utf-8") as f:
        return [line.strip() for line in f]


def first_diff(corpus, twin, real, quiet):
    cases = [bytes.fromhex(x).decode("utf-8") for x in read_hex(corpus)]
    tw = read_hex(twin)
    re_ = read_hex(real)
    if not (len(cases) == len(tw) == len(re_)):
        print(f"model-oracle: length mismatch corpus={len(cases)} twin={len(tw)} real={len(re_)}",
              file=sys.stderr)
        return 1
    bad = 0
    for i, (src, t, r) in enumerate(zip(cases, tw, re_)):
        if t != r:
            bad += 1
            if bad <= 5 and not quiet:
                show = lambda h: "REFUSED" if h == "REFUSED" else repr(bytes.fromhex(h).decode("utf-8"))
                print(f"MISMATCH case {i}: input {src!r}\n"
                      f"  model twin: {show(t)}\n"
                      f"  live source: {show(r)}", file=sys.stderr)
    print(f"model-oracle: {len(cases)} case(s), {bad} mismatch(es)")
    return 0 if bad == 0 else 1


def cmd_compare(a):
    return first_diff(a.corpus, a.twin, a.real, a.quiet)


# One deliberately wrong line per mode. The twin mutations break the model
# (so the perturbed twin is a wrong model); the real mutations break the live
# transform. Both must be caught by the comparison.
TWIN_MUT = {
    "perl": (
        r"""        Mode::Perl => matches!(c, '"' | '\\' | '$' | '@' | '\n' | '\t' | '\r'),""",
        r"""        Mode::Perl => matches!(c, '"' | '\\' | '@' | '\n' | '\t' | '\r'),""",
    ),
    "tr": (
        r"""        Mode::Tr => matches!(c, '\n' | '\t' | '\r' | '\x0c' | '\0' | '\\'),""",
        r"""        Mode::Tr => matches!(c, '\n' | '\t' | '\r' | '\0' | '\\'),""",
    ),
    # Decode modes are perturbed in `dec`, not `needs`: their live-side output
    # comes from the decoder, so a broken ENCODER arm would not change it.
    "capture": (
        r"""        Mode::Capture => match k {
            'n' => Some('\n'),
            't' => Some('\t'),""",
        r"""        Mode::Capture => match k {
            'n' => Some('\n'),
            't' => Some('\r'),""",
    ),
    "echo": (
        r"""            'v' => Some('\x0b'),""",
        r"""            'v' => Some('\x0c'),""",
    ),
    "bre": (
        r"""            '\\' | '.' | '+' | '*' | '?' | '(' | ')' | '[' | ']' | '{' | '}' | '^' | '$' | '|'""",
        r"""            '\\' | '.' | '+' | '*' | '?' | '(' | ')' | '[' | ']' | '{' | '}' | '^' | '|'""",
    ),
}

REAL_MUT = {
    "perl": (
        r"""            '$' => out.push_str("\\$"),""",
        r"""            '$' => out.push(c),""",
    ),
    "tr": (
        r"""            '\0' => out.push_str("\\0"),""",
        r"""            '\0' => out.push(c),""",
    ),
    "bre": (
        r"""        '\\' | '.' | '+' | '*' | '?' | '(' | ')' | '[' | ']' | '{' | '}' | '^' | '$' | '|' => {""",
        r"""        '\\' | '.' | '+' | '*' | '?' | '(' | ')' | '[' | ']' | '{' | '}' | '^' | '|' => {""",
    ),
    "capture": (
        r"""it.next()? { 'n' => out.push('\n'), 't' => out.push('\t'),""",
        r"""it.next()? { 'n' => out.push('\n'), 't' => out.push('\r'),""",
    ),
    "echo": (
        r"""            Some('v') => out.push('\x0b'),""",
        r"""            Some('v') => out.push('\x0c'),""",
    ),
}


def mutate(table, mode, in_path, out_path):
    old, new = table[mode]
    with open(in_path, encoding="utf-8") as f:
        s = f.read()
    n = s.count(old)
    if n != 1:
        print(f"model-oracle: anchor for mode {mode!r} occurs {n} time(s) in {in_path}",
              file=sys.stderr)
        return 1
    with open(out_path, "w", encoding="utf-8") as f:
        f.write(s.replace(old, new, 1))
    return 0


def cmd_mutate_twin(a):
    return mutate(TWIN_MUT, a.mode, a.inp, a.out)


def cmd_mutate_real(a):
    return mutate(REAL_MUT, a.mode, a.inp, a.out)


def main():
    p = argparse.ArgumentParser()
    sub = p.add_subparsers(dest="cmd", required=True)
    g = sub.add_parser("gen")
    g.add_argument("--cases", type=int, default=2000)
    g.add_argument("--seed", type=int, default=20261214)
    g.add_argument("--out", required=True)
    g.set_defaults(fn=cmd_gen)
    c = sub.add_parser("compare")
    c.add_argument("--corpus", required=True)
    c.add_argument("--twin", required=True)
    c.add_argument("--real", required=True)
    c.add_argument("--quiet", action="store_true")
    c.set_defaults(fn=cmd_compare)
    v = sub.add_parser("coverage")
    v.add_argument("--corpus", required=True)
    v.add_argument("--mode", action="append", required=True)
    v.set_defaults(fn=cmd_coverage)
    for name, fn in (("mutate-twin", cmd_mutate_twin), ("mutate-real", cmd_mutate_real)):
        m = sub.add_parser(name)
        m.add_argument("--mode", required=True, choices=MODES)
        m.add_argument("--in", dest="inp", required=True)
        m.add_argument("--out", required=True)
        m.set_defaults(fn=fn)
    a = p.parse_args()
    return a.fn(a)


if __name__ == "__main__":
    sys.exit(main())
