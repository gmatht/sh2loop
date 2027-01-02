# PY-HAND-PORT-PLAN — close the gap between rendered and hand-written Python

The hand-port references are in `sh2perl/ideom/python/`. They cover thirteen
small examples: `001_simple`, `003_pipeline`, `004_test_quoted`, `005_args`,
`006_misc`, `008_simple_backup`, `009_arrays`, `010_substring_loop`,
`030_control_flow_if`, `031_control_flow_loops`, `032_control_flow_function`,
`051_primes`, and `055_factorize`. The nine baseline ports are listed in
`README.md`; the four additions from C3 are listed in `CATALOG.md`.

The goal is not byte equality with the hand ports. The goal is the same
reader-level shape: Python loops, numbers, locals, calls, containers, and
status code that a person would write.

## Measured starting gaps

Render an example with:

```sh
otranspilerl/target/debug/otranspilerl-cli --target py sh2perl/examples/NAME.sh
```

| example | current rendered shape | hand-port shape |
|---|---|---|
| `001_simple` | `for i in ["1", "2", "3", "4", "5"]`; `else: pass` | `for i in range(1, 6)`; no empty `else` |
| `004_test_quoted` | `print(f"exit: {"0"}")` | `print("exit: 0")` |
| `005_args` | `print(str(len(...)))`; `for a in [*sys.argv[1:]]` | `print(len(...))`; `for arg in sys.argv[1:]` |
| `009_arrays` | empty prologue, `None` from `declare`, `__sh_elem` on every read, dict keys through `range(len(...))`, pipeline helper for `sort` | literal list/dict, native subscripts, `sorted(mapping)` |
| `010_substring_loop` | unused `ch = ""`; `s[i:i+1]` | loop directly over `s` or use `s[i]` |
| `030_control_flow_if` | `__sh_rc = 0` in both branches; `f"exit: {__sh_rc}"` | branch prints only; `print("exit: 0")` |
| `031_control_flow_loops` | `for i in ["1", ...]`; `int(i) < 10`; `__sh_rc` stores; `sys.exit(__sh_rc)` | two `range` loops, `j += 1`, no status register |
| `032_control_flow_function` | `def greet(*_sh_args)`; returns a string; caller prints it | `def greet(name)`; function prints its own output |
| `055_factorize` | `global` for locals, `None` lines, `__sh_atoi(int(...))`, `if not (x != "")`, `/` integer division, empty `else: pass` | local variables, `if not x`, `//=`, no `int`/`atoi` noise |

## Work components

Each component owns a disjoint set of files. Components can run at the same
time. No component commits, pushes, or merges.

### C1 — Renderer idiom pass

Owns:
- `sh2perl/src/python_backend.rs`
- `sh2perl/src/python_backend/w7_tests.rs`
- shared passes under `sh2perl/src/shir_passes/` only if a decision belongs
  there (prefer a shared analysis over a renderer-only guess)

Tasks, in priority order:
1. **Loop shape.** Turn literal brace ranges (`["1", ...]`) into integer
   `range` loops when the loop variable is numeric. Render `for x in [*y]` as
   `for x in y`. Lower single-character slices used as a value to `s[i]` or
   direct iteration over the string.
2. **Status and exit.** Remove `__sh_rc = 0` stores that no reader can observe,
   fold a provably-zero status into the value printed at `$?`, and drop
   `sys.exit(__sh_rc)` when the program's exit is implicit. Omit `else: pass`.
3. **Numbers, locals, and style.** Home local/parameter numbers so reads do not
   need `int()`/`__sh_atoi()`; drop `None` statements from `local`/`declare`
   payloads; keep shell locals out of `global`; spell `not (x != "")` as
   `not x`; use `//` for integer division.
4. **Functions and output.** Give shell functions typed positional parameters
   where the call shape is known. Lower a function whose only side effect is
   output to `print(...)` inside the function instead of returning a string
   for the caller to print.
5. **Containers.** Drop empty predeclarations for list/dict names. Lower
   literal list/dict reads to native subscripts when the container kind is
   known. Lower the `for k in keys | sort` shape to `for k in sorted(...)`.
6. **Constants.** Fold a constant `$?` / string into the surrounding print or
   f-string (`print("exit: 0")`), not `f"exit: {"0"}"`.

Acceptance:
- Add or extend `w7_tests.rs` witnesses for each changed shape (render, run
  bash and python3, compare stdout/exit, then assert the idiom).
- `harness/fail-py` stays at least `553 pass / 0 fail / 7 skip`.
- `harness/py-static.sh --strict` reports 0 findings.
- `harness/py-determinism.sh --quiet` reports 0/0.
- `harness/py-idiom-census.sh --check` passes with deliberate pins only.

### C2 — Hand-port comparison gate

Owns:
- `harness/py-hand-port-gate.sh`
- `harness/py-hand-port-shapes.txt` (56 shape pins over the thirteen ports)

Tasks:
1. Render the hand-port examples through `otranspilerl-cli --target py`.
   (The gaps table above covers the nine baseline ports; the four C3 ports
   use the same comparison.)
2. Run the rendered programs and the hand ports in a scratch directory when the
   program is deterministic, and compare stdout and exit status.
3. Check the shape pins from the table above: the rendered text must contain
   the hand-port forms (`range(`, direct `sys.argv[1:]`, no `__sh_elem`, no
   `__sh_rc` in `030`, no `_sh_args` in `032`, no `global divisor` in `055`,
   and so on) and must not contain the old anti-patterns.
4. Provide `--check` (exit 1 on a mismatch) and `--report` (print the gaps
   without failing) so the gate can show progress before C1 is complete.
5. Use `command grep` or Python, never the shell `grep` function.

Acceptance:
- The gate runs cleanly from the workspace root with the current CLI.
- `--report` names each mismatched example and rule.
- `--check` exits 0 when C1 closes the gaps and exits 1 with a clear message
  when any tutorial shape regresses.

### C3 — Hand-port corpus expansion

Owns:
- the four added `sh2perl/ideom/python/*.py` files: `003_pipeline.py`,
  `006_misc.py`, `008_simple_backup.py`, and `051_primes.py`
- `sh2perl/ideom/python/CATALOG.md`, which lists the expanded set

Tasks:
1. Port each chosen shell example to idiomatic Python. Use the same basename
   and keep stdout/exit behavior.
2. Run each hand port and the matching shell example in a private temp
   directory (with the same setup) and compare output.
3. Do not edit the nine baseline hand ports or `sh2perl/ideom/python/README.md`.
4. List the added files and any gaps their comparisons reveal in `CATALOG.md`.

Acceptance:
- Each new hand port runs under `python3` without errors.
- Where the shell example is deterministic, the hand port matches its stdout
  and exit status in the scratch directory.

## Verification after components finish

From the workspace root:

```sh
bash harness/py-static.sh --strict
bash harness/py-determinism.sh --quiet
PY_GATE_OUT=$(mktemp -d /tmp/hand-port-fail-py.XXXXXX) bash harness/fail-py
bash harness/py-idiom-census.sh --check
bash harness/py-hand-port-gate.sh --report
```

Then re-run `bash harness/py-hand-port-gate.sh --check` and report which gaps
remain. The gate exists now: `--check` exits 1 on a mismatch, and `--report`
prints each unmet shape and exits 0.

## Status

All components are done and the gate passes: 13/13 hand ports, 56/56 shape
pins. The work is committed on branch `docs/sibling-cli-rust-render` of
`sh2perl` (`d0cb14fa` for the hand ports and renderer, `1754991f` for the
`expr_as_num` fix), and in the workspace commit `b6cc3f98a` (gate, shape pins,
refreshed golden and census pins, and this plan).
