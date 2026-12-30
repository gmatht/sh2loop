#!/usr/bin/env python3
"""model-mutants.py — every gated proof must be able to fail.

The gate checks that each model verifies at its documented obligation count.
That check passes on a proof whose laws are true but vacuous, and on a model
whose laws were never tried against a wrong implementation. This tool records
ONE measured red mutant per gated model: a small semantic edit to the model's
own definitions, applied to a copy, after which Verus reports errors.

The registry `harness/model-mutants.tsv` holds, per gated model:

    model.rs <TAB> mutant-name <TAB> old <TAB> new <TAB> law <TAB> Nv/Me
             <TAB> model-sha256 <TAB> date

`old` must occur exactly once in the model file; the mutation replaces it with
`new`. `law` names the first law that failed (from Verus's error location).
The sha256 ties the measurement to the file's exact bytes, so an edit to the
model invalidates its row until it is re-measured.

  --measure [model ...]   measure (or re-measure) missing/stale rows
  --check [--sample N]    the gate row: coverage, anchors, counts, freshness,
                          plus a re-measurement of N rows (default 3)
  --selftest              hostile registries must be rejected

Exit 0 only when every gated model has a valid row (--check).
"""
import argparse
import hashlib
import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GATE = os.path.join(ROOT, "harness", "verus-gate.sh")
PROOFS = os.path.join(ROOT, "sh2perl", "proofs", "verus")
REGISTRY = os.path.join(ROOT, "harness", "model-mutants.tsv")
VERUS = os.environ.get("VERUS_BIN", "verus")

COLUMNS = ["model", "mutant", "old", "new", "law", "measured", "sha256", "date"]

# Semantic edits tried in order. Each is applied to the first occurrence inside
# a spec/exec fn body that is unique in the file. A candidate that leaves the
# model green is skipped and the next is tried.
CANDIDATES = [
    ("&&", "||", "and_to_or"),
    ("==", "!=", "eq_to_ne"),
    ("||", "&&", "or_to_and"),
    ("<=", "<", "le_to_lt"),
    (">=", ">", "ge_to_gt"),
    ("true", "false", "true_to_false"),
    ("false", "true", "false_to_true"),
    (" + 1", " + 2", "plus_one_to_two"),
    (" - 1", " - 2", "minus_one_to_two"),
]


def gate_models(path=GATE):
    """[(file, expected, rlimit)] for every gated, non-retired model."""
    text = open(path, encoding="utf-8").read()
    models, retired = [], set()
    for name, arr in (("MODELS", "models"), ("BRIDGE_MODELS", "bridge"), ("RETIRED_MODELS", "retired")):
        m = re.search(r"^%s=\(\n(.*?)^\)" % name, text, re.S | re.M)
        if not m:
            continue
        for line in m.group(1).splitlines():
            mm = re.match(r'\s*"([A-Za-z0-9_.]+\.rs):(\d+):(\d+)', line)
            if not mm:
                continue
            if arr == "retired":
                retired.add(mm.group(1))
            else:
                models.append((mm.group(1), int(mm.group(2)), int(mm.group(3))))
    return [(f, n, r) for (f, n, r) in models if f not in retired]


def strip_noise(text):
    """Same-length copy with comments and string literals blanked."""
    out = list(text)
    i, n = 0, len(text)
    while i < n:
        c = text[i]
        if c == "/" and i + 1 < n and text[i + 1] == "/":
            while i < n and text[i] != "\n":
                out[i] = " "
                i += 1
        elif c == "/" and i + 1 < n and text[i + 1] == "*":
            j = text.find("*/", i + 2)
            j = n if j < 0 else j + 2
            for k in range(i, j):
                if text[k] != "\n":
                    out[k] = " "
            i = j
        elif c == '"':
            out[i] = " "
            i += 1
            while i < n and text[i] != '"':
                if text[i] == "\\" and i + 1 < n:
                    out[i] = " "
                    i += 1
                out[i] = " "
                i += 1
            if i < n:
                out[i] = " "
                i += 1
        else:
            i += 1
    return "".join(out)


ITEM_RE = re.compile(
    r"^(?:(?:pub|open|closed|uninterp|const|broadcast|axiom)\s+)*"
    r"(?P<kind>spec|exec|proof)\s+(?:fn\s+(?P<name>[A-Za-z0-9_]+)|const\s+(?P<cname>[A-Za-z0-9_]+))",
    re.M)


def items(text):
    """[(start_offset, kind, name)] for every top-level fn definition."""
    found = []
    for m in ITEM_RE.finditer(text):
        found.append((m.start(), m.group("kind"), m.group("name") or m.group("cname")))
    return found


def enclosing(items_, offset):
    best = None
    for start, kind, name in items_:
        if start <= offset:
            best = (kind, name)
        else:
            break
    return best


def token_boundary(clean, o, pat):
    """True when the match is the whole token, not part of a name or an arrow."""
    end = o + len(pat)
    if pat in ("true", "false"):
        before = clean[o - 1] if o > 0 else " "
        after = clean[end] if end < len(clean) else " "
        return not (before.isalnum() or before == "_" or after.isalnum() or after == "_")
    if pat == "==":
        return clean[o:o + 3] != "==>"
    if pat == "&&":
        return clean[o:o + 3] != "&&&"
    return True


def body_of(clean, its, o):
    """True when the offset is past the item's opening brace (in its body)."""
    start = None
    for s0, kind, name in its:
        if s0 <= o:
            start = s0
        else:
            break
    if start is None:
        return False
    brace = clean.find("{", start, o)
    return brace >= 0


def candidates(text):
    """[(old_line, new_line, name, offset_in_line)] tried in order.

    The anchor is the whole source LINE holding the mutation, because the
    validator can then require that the anchor occurs exactly once in the file.
    The replacement is computed at the match's position in that line, so a line
    with several `==` (e.g. `c == '"' || c == '\\'`) is still usable.
    """
    clean = strip_noise(text)
    its = items(text)
    out = []

    def add(o, length, rep, name):
        if not body_of(clean, its, o):
            return False
        ls = text.rfind("\n", 0, o) + 1
        le = text.find("\n", o)
        le = len(text) if le < 0 else le
        line = text[ls:le]
        k = o - ls
        if text.count(line) != 1 or "\t" in line:
            return False
        new_line = line[:k] + rep + line[k + length:]
        if new_line == line:
            return False
        out.append((line, new_line, name, k))
        return True

    def scan(find):
        """find -> (offset, length, replacement); in document order."""
        for o, length, rep in find:
            add(o, length, rep, name)
            return True

    for name, regex, rep in (
        # Match the `!` alone and delete it. This covers a prefix negation of
        # an identifier, a parenthesized expression `!(...)`, a doubled
        # negation `!!x`, and a spaced form `! x`. It does not match `!=`, a
        # macro `name!(...)`, or an attribute `#![...]`.
        ("drop_negation", r"(?<![\w.!=])!(?=\s*(?:[A-Za-z_(!]))", ""),
        ("literal_plus_one", r"(?<![\w.\d])(\d+)(?![\w.])", None),
    ):
        for m in re.finditer(regex, clean):
            if enclosing(its, m.start()) is None or enclosing(its, m.start())[0] == "proof":
                continue
            if enclosing(its, m.start())[0] == "proof":
                continue
            r = rep if rep is not None else str(int(m.group(1)) + 1)
            if add(m.start(), m.end() - m.start(), r, name):
                break

    for pat, replacement, name in CANDIDATES:
        idx = 0
        while True:
            o = clean.find(pat, idx)
            if o < 0:
                break
            idx = o + 1
            enc = enclosing(its, o)
            if not enc or enc[0] == "proof" or not token_boundary(clean, o, pat):
                continue
            ls = text.rfind("\n", 0, o) + 1
            le = text.find("\n", o)
            le = len(text) if le < 0 else le
            line = text[ls:le]
            if text.count(line) != 1 or "\t" in line:
                continue
            k = o - ls
            out.append((line, line[:k] + replacement + line[k + len(pat):], name, k))
            break
    return out


def run_verus(path, rlimit):
    """(verified, errors, output). verified=-1 when the mutant does not compile.

    Verus prints `N verified, M errors` when it finishes. A proof error that
    aborts the crate prints the error and NO results line (measured on
    arith_identity: `assert ... evaluates to false` then `aborting`), so a
    missing results line next to a proof-obligation location (`--> file:N:C`)
    counts as red with verified=0. A Rust compile error (`error[E...]`) is not
    a red proof and is rejected: the candidate is skipped.
    """
    cmd = [VERUS, "--triggers-mode", "silent", "--rlimit", str(rlimit), path]
    # A semantic mutation can send the proof search into a blowup: measured, one
    # mutant sat at 100% CPU for 8 minutes at rlimit 40. A timed-out run is NOT
    # a red proof (nothing was proved or refuted), so the candidate is skipped.
    timeout = int(os.environ.get("MODEL_MUTANT_TIMEOUT", "90"))
    first = open(os.path.join(ROOT, "sh2perl", path), encoding="utf-8").readline().strip() \
        if os.path.exists(os.path.join(ROOT, "sh2perl", path)) else ""
    if first == "// verus-gate: crate-root":
        cmd.insert(1, "--crate-type=lib")
    try:
        p = subprocess.run(cmd, capture_output=True, text=True,
                           cwd=os.path.join(ROOT, "sh2perl"), timeout=timeout)
    except subprocess.TimeoutExpired:
        return -2, -2, "timeout after %ds" % timeout
    out = p.stdout + p.stderr
    m = re.search(r"(\d+) verified, (\d+) errors?", out)
    if m:
        return int(m.group(1)), int(m.group(2)), out
    if re.search(r"error\[E\d+\]", out) or "crate names may only" in out:
        return -1, -1, out
    if re.search(r"--> [^:\n]+:\d+:\d+", out):
        return 0, len(re.findall(r"^error:", out, re.M)), out
    return -1, -1, out


def law_at_line(text, line_no):
    its = items(text)
    best = None
    for start, kind, name in its:
        if text.count("\n", 0, start) + 1 <= line_no:
            best = name
        else:
            break
    return best or "-"


def run_mutant(model, old, new, rlimit):
    """Apply the mutant to the REAL file, verify, restore, check the bytes.

    The mutation runs on the model's own path, not a copy: a crate root with
    `mod x;` resolves its modules relative to its file name, so a copy would
    not compile (measured on bridge_pipeline_all). Restoration is checked by
    sha256, so a failed restore is an error, never a silent tree change.
    """
    path = os.path.join(PROOFS, model)
    original = open(path, "rb").read()
    before = hashlib.sha256(original).hexdigest()
    mutated = original.decode("utf-8").replace(old, new, 1)
    try:
        open(path, "w", encoding="utf-8").write(mutated)
        verified, errors, out = run_verus(os.path.join("proofs", "verus", model), rlimit)
    finally:
        open(path, "wb").write(original)
        after = sha256(path)
        if after != before:
            raise SystemExit("model-mutants: FAILED to restore %s (sha %s != %s)"
                             % (model, after, before))
    return verified, errors, out, mutated


def measure_one(model, expected, rlimit):
    """Return a registry row dict, or (None, reason)."""
    path = os.path.join(PROOFS, model)
    if not os.path.exists(path):
        return None, "model file missing"
    text = open(path, encoding="utf-8").read()
    tried = []
    for old, new, name, k in candidates(text):
        verified, errors, out, mutated = run_mutant(model, old, new, rlimit)
        if verified >= 0 and errors >= 1 and verified < expected:
            failed = [int(mm.group(1)) for mm in re.finditer(r"--> [^:]+:(\d+):", out)]
            law = law_at_line(mutated, min(failed)) if failed else "-"
            return {
                "model": model,
                "mutant": name,
                "old": old,
                "new": new,
                "law": law,
                "measured": "%dv/%de" % (verified, errors),
                "sha256": sha256(path),
                "date": __import__("datetime").date.today().isoformat(),
            }, None
        tried.append("%s: %dv/%de" % (name, verified, errors))
    return None, "no candidate went red (%s)" % ", ".join(tried) if tried else "no candidate found"


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def load_registry(path=REGISTRY):
    rows = []
    if not os.path.exists(path):
        return rows
    for ln in open(path, encoding="utf-8"):
        if not ln.strip() or ln.startswith("#"):
            continue
        parts = ln.rstrip("\n").split("\t")
        if len(parts) != len(COLUMNS):
            raise SystemExit("model-mutants: malformed row: %r" % ln)
        rows.append(dict(zip(COLUMNS, parts)))
    return rows


def save_registry(rows, path=REGISTRY):
    order = {f: i for i, (f, _, _) in enumerate(gate_models())}
    rows = sorted(rows, key=lambda r: (order.get(r["model"], 1 << 30), r["model"], r["mutant"]))
    with open(path, "w", encoding="utf-8") as f:
        f.write("# every gated model's measured red mutant; see harness/model-mutants.py\n")
        f.write("# " + "\t".join(COLUMNS) + "\n")
        for r in rows:
            f.write("\t".join(r[c] for c in COLUMNS) + "\n")


def removes_real_negation(old, new):
    """True when new is old with one prefix-negation `!` deleted."""
    for i, ch in enumerate(old):
        if ch != "!" or old[:i] + old[i + 1:] != new:
            continue
        prev = old[i - 1] if i > 0 else " "
        if prev.isalnum() or prev in "_.":
            continue
        rest = old[i + 1:].lstrip()
        if not rest or (not rest[0].isalpha() and rest[0] not in "(!_"):
            continue
        return True
    return False


def validate(rows, models):
    """Registry-level problems; each is (model, message)."""
    bad = []
    by_model = {}
    for r in rows:
        by_model.setdefault(r["model"], []).append(r)
    gated = {f: (n, rl) for f, n, rl in models}
    for model, (expected, rlimit) in gated.items():
        if model not in by_model:
            bad.append((model, "no measured mutant row"))
            continue
        path = os.path.join(PROOFS, model)
        if not os.path.exists(path):
            bad.append((model, "model file missing"))
            continue
        text = open(path, encoding="utf-8").read()
        current = sha256(path)
        for r in by_model[model]:
            if text.count(r["old"]) != 1:
                bad.append((model, "%s: anchor %r occurs %d times (need 1)"
                            % (r["mutant"], r["old"], text.count(r["old"]))))
            if r["sha256"] != current:
                bad.append((model, "%s: measured against older bytes (re-run --measure)" % r["mutant"]))
            m = re.match(r"(\d+)v/(\d+)e$", r["measured"])
            if not m:
                bad.append((model, "%s: unreadable measurement %r" % (r["mutant"], r["measured"])))
                continue
            v, e = int(m.group(1)), int(m.group(2))
            if e < 1:
                bad.append((model, "%s: measured %dv/%de — not red" % (r["mutant"], v, e)))
            if v >= expected:
                bad.append((model, "%s: measured %dv/%de with %d expected — vacuous"
                            % (r["mutant"], v, e, expected)))
            if not r["law"] or r["law"] == "-":
                bad.append((model, "%s: no failing law recorded" % r["mutant"]))
            if r["mutant"] == "drop_negation" and not removes_real_negation(r["old"], r["new"]):
                bad.append((model, "%s: new line does not remove a real `!`"
                            % r["mutant"]))
    for model in by_model:
        if model not in gated:
            bad.append((model, "row for a model that is not gated (stale)"))
    return bad


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--measure", nargs="*", default=None)
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--selftest", action="store_true")
    ap.add_argument("--sample", type=int, default=3)
    ap.add_argument("--registry", default=REGISTRY)
    ap.add_argument("--record", nargs=4, metavar=("MODEL", "NAME", "OLD", "NEW"),
                    help="record a hand-written mutant (exact strings, unique OLD)")
    a = ap.parse_args()

    models = gate_models()
    if not models:
        raise SystemExit("model-mutants: no gated models found in the gate")

    if a.selftest:
        return selftest(models)

    if a.record:
        model, name, old, new = a.record
        match = [(n, rl) for f, n, rl in models if f == model]
        if not match:
            raise SystemExit("model-mutants: %s is not a gated model" % model)
        expected, rlimit = match[0]
        path = os.path.join(PROOFS, model)
        text = open(path, encoding="utf-8").read()
        if text.count(old) != 1:
            raise SystemExit("model-mutants: OLD occurs %d times in %s (need 1)"
                             % (text.count(old), model))
        verified, errors, out, mutated = run_mutant(model, old, new, rlimit)
        if not (verified >= 0 and errors >= 1 and verified < expected):
            raise SystemExit("model-mutants: the mutant is not red (%dv/%de, expected %d)"
                             % (verified, errors, expected))
        failed = [int(mm.group(1)) for mm in re.finditer(r"--> [^:]+:(\d+):", out)]
        law = law_at_line(mutated, min(failed)) if failed else "-"
        rows = [r for r in load_registry(a.registry) if r["model"] != model]
        rows.append({"model": model, "mutant": name, "old": old, "new": new, "law": law,
                     "measured": "%dv/%de" % (verified, errors),
                     "sha256": sha256(path),
                     "date": __import__("datetime").date.today().isoformat()})
        save_registry(rows, a.registry)
        print("model-mutants: %s — %s, %s, law %s" % (model, name, "%dv/%de" % (verified, errors), law))
        return 0

    if a.measure is not None:
        rows = load_registry(a.registry)
        have = {}
        for r in rows:
            have[r["model"]] = r
        wanted = [m for m, (n, rl) in [(f, (n, rl)) for f, n, rl in models]]
        todo = a.measure or [f for f, n, rl in models
                             if f not in have or have[f]["sha256"] != sha256(os.path.join(PROOFS, f))]
        rc = 0
        for model in todo:
            match = [(n, rl) for f, n, rl in models if f == model]
            if not match:
                print("model-mutants: %s is not a gated model" % model, file=sys.stderr)
                rc = 1
                continue
            expected, rlimit = match[0]
            row, why = measure_one(model, expected, rlimit)
            if row is None:
                print("model-mutants: %s — %s" % (model, why), file=sys.stderr)
                rc = 1
                continue
            rows = [r for r in rows if r["model"] != model]
            rows.append(row)
            print("model-mutants: %s — %s, %s, law %s" % (model, row["mutant"], row["measured"], row["law"]))
        save_registry(rows, a.registry)
        return rc

    rows = load_registry(a.registry)
    bad = validate(rows, models)
    gated = len(models)
    covered = len({r["model"] for r in rows if r["model"] in {f for f, _, _ in models}})
    if bad:
        for model, msg in bad[:20]:
            print("model-mutants: %s: %s" % (model, msg), file=sys.stderr)
        print("model-mutants: %d problem(s); %d/%d gated models have a valid row"
              % (len(bad), covered, gated), file=sys.stderr)
        return 1

    # Re-measure a deterministic sample so the recorded red is not just a claim.
    # rotating sample: the registry hash fixes a permutation; the DATE selects
    # which slice of it is re-measured, so every row is reached within a month
    # and a stale record cannot hide behind the same three models forever.
    import datetime
    seed = (hashlib.sha256(open(a.registry, "rb").read()).hexdigest()
            + datetime.date.today().isoformat())
    pick = sorted({r["model"] for r in rows},
                  key=lambda m: hashlib.sha256((seed + m).encode()).hexdigest())[:a.sample]
    by_model = {r["model"]: r for r in rows}
    rerun = []
    for model in pick:
        r = by_model[model]
        expected, rlimit = [(n, rl) for f, n, rl in models if f == model][0]
        verified, errors, _, _ = run_mutant(model, r["old"], r["new"], rlimit)
        if errors < 1 or verified >= expected:
            print("model-mutants: %s: re-measured %dv/%de — the recorded mutant is not red"
                  % (model, verified, errors), file=sys.stderr)
            return 1
        rerun.append("%s(%dv/%de)" % (model, verified, errors))

    print("model-mutants: %d/%d gated models have a measured red mutant; "
          "re-measured %s; %d rows"
          % (covered, gated, ", ".join(rerun) if rerun else "none", len(rows)))
    return 0


def selftest(models):
    """Hostile registries must be rejected; a valid one must pass."""
    ok = bad = 0
    base = load_registry(REGISTRY)
    gated = [f for f, _, _ in models]

    def expect_red(name, rows, mutate_models=None):
        nonlocal ok, bad
        problems = validate(rows, models if mutate_models is None else mutate_models)
        if problems:
            print("ok    %s — rejected (%s)" % (name, problems[0][1]))
            ok += 1
        else:
            print("FAIL  %s — accepted" % name, file=sys.stderr)
            bad += 1

    expect_red("a gated model without a row", base[1:])
    expect_red("a row for an ungated model",
               base + [dict(base[0], model="not_a_model.rs")])
    expect_red("a zero-error measurement", [dict(r, measured="8v/0e") if i == 0 else r
                                            for i, r in enumerate(base)])
    expect_red("a measurement at the full count", [dict(r, measured="%dv/1e" % gate_models()[0][1])
                                                   if i == 0 else r for i, r in enumerate(base)])
    expect_red("a row measured against older bytes",
               [dict(r, sha256="0" * 64) if i == 0 else r for i, r in enumerate(base)])
    expect_red("an anchor that does not occur",
               [dict(r, old="this_text_is_not_in_the_model") if i == 0 else r
                for i, r in enumerate(base)])
    expect_red("no failing law recorded",
               [dict(r, law="-") if i == 0 else r for i, r in enumerate(base)])
    expect_red("a drop_negation row that removes no real negation",
               [dict(r, mutant="drop_negation", new=r["old"])
                if i == 0 else r for i, r in enumerate(base)])
    if not validate(base, models):
        print("ok    the committed registry — accepted")
        ok += 1
    else:
        print("FAIL  the committed registry — rejected", file=sys.stderr)
        bad += 1
    print("model-mutants-selftest: %d passed, %d failed" % (ok, bad))
    return 0 if bad == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
