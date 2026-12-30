#!/usr/bin/env bash
# verus-trace-gen.sh — regenerate proofs/verus/TRACE.md, the one-page
# traceability table: law model -> shipped function -> source test ->
# mutation row -> gate entry.
#
# The README is an 11,000-line argument; a reviewer needs an index. This
# table is DERIVED, like the *_sync.txt manifests: every cell is read from
# the tree (the gate arrays, the sync manifests, the mutation list, the
# coverage generator's guard arms). Regenerate it; never hand-edit it. The
# gate entry `harness/verus-trace-gen.sh:sh2perl/proofs/verus/TRACE.md`
# diffs the committed page against this generator, so a stale row fails the
# gate on the run that makes it stale.
#
#   harness/verus-trace-gen.sh            # write the page to stdout (or $OUT_TMP)
#   harness/verus-trace-gen.sh | less     # read it
#
# Exit: 0 page emitted; 1 a fact cannot be extracted.
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${OUT_TMP:-/dev/stdout}"

python3 - "$root" > "$OUT" <<'PY' || exit 1
import io, os, re, sys

root = sys.argv[1]
pv = os.path.join(root, "sh2perl/proofs/verus")
gate = io.open(os.path.join(root, "harness/verus-gate.sh"), encoding="utf-8").read()
cov = io.open(os.path.join(root, "harness/verus-sync-coverage.sh"), encoding="utf-8").read()

def block(text, name):
    m = re.search(r"\n" + name + r"=\((.*?)\n\)", text, re.S)
    if not m:
        sys.exit("verus-trace-gen: no %s=(...) block in harness/verus-gate.sh" % name)
    return m.group(1)

# ---- law models: file.rs:expected-count:rlimit -----------------------------
models = {}
for name, count, rl in re.findall(r'"([A-Za-z0-9_]+)\.rs:(\d+):(\d+)"', block(gate, "MODELS")):
    models[name] = "`%s.rs:%s:%s`" % (name, count, rl)

# ---- synced models: script:model:baseline ---------------------------------
synced = []
for entry in re.findall(r'^\s*"(harness/verus-sync-coverage\.sh:([A-Za-z0-9_]+):[^"]+)"',
                        block(gate, "SYNCS"), re.M):
    if entry[1] not in synced:
        synced.append(entry[1])
synced.sort()
if not synced:
    sys.exit("verus-trace-gen: no three-field SYNCS entry found")

# ---- shipped functions: the guard arm per model ----------------------------
# The guards case is the spot where the generator names the source
# predicates it mirrors; `fn name(` inside an arm is a shipped function.
gi = cov.index('\necho "[guards]"')
arms = {}
for m in re.finditer(r'\n  ([A-Za-z0-9_]+)\)\n(.*?)(?=\n  [A-Za-z0-9_]+\)\n|\n  ;;\n|\Z)',
                     cov[gi:], re.S):
    fns = set()
    for line in m.group(2).split("\n"):
        # Only a SOURCE guard names a shipped function: the line greps the
        # source for `fn name(`. A model-side grep ("proof fn x(") is a
        # lemma, not code the compiler ships.
        if not ("sgrep" in line or "grep" in line):
            continue
        if "proof fn" in line:
            continue
        fns.update(re.findall(r'fn ([a-z][a-z0-9_]*)\(', line))
    arms[m.group(1)] = sorted(fns)

# ---- mapped tests: from each manifest's [pins] rows ------------------------
def manifest_facts(model):
    p = os.path.join(pv, model + "_sync.txt")
    if not os.path.isfile(p):
        return None
    text = io.open(p, encoding="utf-8").read()
    seen, tests = set(), []
    for pin, test in re.findall(r"^pin (\S+) -> test (\S+): MAPPED$", text, re.M):
        if test not in seen:
            seen.add(test)
            tests.append((pin, test))
    unmapped = re.findall(r"^pin (\S+) -> UNMIRRORED", text, re.M)
    return tests, unmapped

# ---- mutation rows: harness/pin-mutations.tsv ------------------------------
rows = {}
mpath = os.path.join(root, "harness/pin-mutations.tsv")
if os.path.isfile(mpath):
    for line in io.open(mpath, encoding="utf-8"):
        if not line.strip() or line.startswith("#"):
            continue
        f = line.rstrip("\n").split("\t")
        if len(f) < 5:
            continue
        model, _, row = f[0].partition(".")
        # Keep the full row name: it is what `pin-mutation-sweep.sh --only`
        # takes, so a reviewer can copy it out of the table.
        rows.setdefault(model, []).append("%s.%s" % (model, row))
for v in rows.values():
    v.sort()

def cell(items, limit, tail):
    if not items:
        return "—"
    if len(items) <= limit:
        return ", ".join("`%s`" % i for i in items)
    return "%d %s (%s)" % (len(items), tail, ", ".join("`%s`" % i for i in items[:limit]) + ", …")

out = []
w = out.append
w("# Proof traceability table (generated)")
w("")
w("One row per registered law model. Read left to right to check a claim:")
w("the model file, the shipped function its guards name, the source test that")
w("isolates it, the mutation row that must go red, and the gate entry that")
w("fails when any of them moves.")
w("")
w("This file is derived output — do not hand-edit it. Regenerate with")
w("`harness/verus-trace-gen.sh`; the gate diffs the committed page against a")
w("fresh run (`harness/verus-trace-gen.sh:sh2perl/proofs/verus/TRACE.md`), so a")
w("stale row fails on the run that makes it stale. Detail for any row lives in")
w("`<model>_sync.txt` (pins and guards) and `harness/pin-mutations.tsv` (the")
w("patch), and the argument lives in `README.md` and `VERUS.md`.")
w("")
w("Legend: **verified** = the pinned count the gate asserts; **shipped")
w("functions** = source functions the model's guard arm names; **source")
w("test(s)** = MAPPED pin targets, executed by the generator and by the gate;")
w("**mutation row(s)** = rows in `harness/pin-mutations.tsv` whose test filter")
w("must go red; **gate entry** = the `MODELS` entry (`file.rs:count:rlimit`).")
w("")
w("| # | Law model | Verified | Shipped function(s) | Source test(s) (MAPPED) | Mutation row(s) | Gate entry |")
w("|---|---|---|---|---|---|---|")
gated = []
for i, model in enumerate(synced, 1):
    facts = manifest_facts(model)
    if facts is None:
        sys.exit("verus-trace-gen: %s is synced but has no %s_sync.txt" % (model, model))
    tests, unmapped = facts
    test_names = [t for _, t in tests]
    if unmapped and test_names:
        test_cell = "%s; %d UNMIRRORED" % (cell(test_names, 3, "MAPPED tests"),
                                           len(unmapped))
    elif unmapped:
        test_cell = "— (%d UNMIRRORED)" % len(unmapped)
    else:
        test_cell = cell(test_names, 3, "MAPPED tests")
    gate_cell = models.get(model, "—")
    if gate_cell == "—":
        gated.append(model)
    w("| %d | `%s.rs` | %s | %s | %s | %s | %s |" % (
        i, model,
        re.search(r":(\d+):", gate_cell).group(1) if gate_cell != "—" else "—",
        cell(arms.get(model, []), 3, "functions"),
        test_cell,
        cell(rows.get(model, []), 2, "rows"),
        gate_cell))
w("")
w("## Totals")
w("")
w("- registered (synced) law models: **%d**" % len(synced))
w("- verified obligations asserted by the gate: **%d**" % sum(
    int(re.search(r":(\d+):", models[m]).group(1)) for m in synced if m in models))
w("- source tests executed as pins: **%d** MAPPED (distinct tests)" % sum(
    len(manifest_facts(m)[0]) for m in synced))
w("- pins with no isolating source test: **%d** UNMIRRORED" % sum(
    len(manifest_facts(m)[1]) for m in synced))
w("- mutation rows over synced models: **%d**" % sum(
    len(rows.get(m, [])) for m in synced))
w("")
w("## Gated by count only (no `SYNCS` line)")
w("")
w("These models have a `MODELS` entry, so the gate asserts their verified")
w("count, but no `SYNCS` line, so no generator re-derives their pins or")
w("guards. A rename inside one of them is caught only when the count moves.")
w("Some already have a `*_sync.txt` manifest (their generated tests run), but")
w("the gate does not diff it. They are not in the table above; to register")
w("one, add a guard arm and a `SYNCS` line (see tranche 34 in `VERUS.md`).")
w("")
for m in sorted(set(models) - set(synced)):
    w("- `%s.rs` — %s" % (m, models[m]))
if gated:
    sys.exit("verus-trace-gen: synced model without a MODELS entry: %s" % ", ".join(gated))

sys.stdout.write("\n".join(out) + "\n")
PY
