# BENCHMARKS — every benchmark in this workspace, and how to reproduce it

There is no single benchmark command. This workspace measures performance at
seven different levels, each with its own driver, its own correctness gate and
its own results record. This file is the index: what exists, what it measures,
what it needs, the exact command, and where the captured numbers live.

**Policy (repo-wide, stated in `PLAN.md` and repeated in the suite docs): timing
is informational, never a gate.** A number is only printed after the legs agree
on observable output (byte-exact stdout, or a checksum plus exit code) — a fast
but wrong leg is reported `WRONG`/`SKIP`, never blessed. Treat ratios as the
result and seconds as indicative; re-measure before quoting absolutes.

## Index

| # | suite | driver | what it compares | results/doc |
|---|---|---|---|---|
| 1 | shellbench, four backends | `bench.sh` | bash / dash / transpiled JS / transpiled C | `20260806_shellbench.md` (capture) |
| 2 | sqrt1337, four implementations | `bench_sqrt.sh` | dash / auto-JS / hand-JS / C -O3 | none committed (prints table) |
| 3 | bash-O4 vs C (CPU) | `bash-o4/bench/bench.sh` | bash / bo4-tcc / bo4-gcc / gcc-O3 | `bash-o4/bench/README.md`, `results-*.tsv` |
| 4 | bash-O4 optimised + GPU | `bash-o4/bench/bench-opt.sh` | gcc-O3 / bo4-gcc / Vulkan / CUDA / transpiled CUDA | `bash-o4/bench/README.md` |
| 5 | python-O4 vs CPython vs Cython | `bash-o4/bench/bench-py.py` | CPython / pyo4-tcc / pyo4-gcc / gcc-O3 / pyo4-gpu | `bash-o4/bench/README-py.md` |
| 6 | Python frontend effectiveness | `sh2perl/frontends/py-sh-go/profile_example/*.sh` | CPython / transpiled C / Cython (pure + typed) | `docs/PY_BENCH.md` |
| 7 | Perl translations vs shell | `sh2perl/benchmark_system.pl` (+ `.ps1`, `.bat`) | `examples/*.sh` vs `examples.pl/*.pl` | `sh2perl/BENCHMARK_README.md` |
| 8 | ESTree polyfills vs runtime | `runtime/bench-polyfills.mjs` | transpiled polyfill vs hand-written `sh2-namespace.mjs` | `CROSS_BACKEND_RUNTIME.md` §M2 |
| 9 | i64 / BigInt in JS | `benchmarks/i64/*.mjs` | BigInt / BigInt64Array / wasm / Number | `benchmarks/i64/BinInt64.md`, `I64_PERFORMANCE.md` |
| 10 | counters, not timings | `harness/backend_runtime_metric.sh`, `harness/c_seam_profile.sh` | runtime-call census per backend | script headers |

## 1. Common prerequisites

Nothing here is installed by a benchmark script except the Rust binaries it
names. Build what the suite you want needs:

```sh
# the CLI (all shell-source suites). Binary lands at
# otranspilerl/target/debug/otranspilerl-cli
cd otranspilerl && cargo build

# the C backend used by bench.sh's C column
cd sh2perl/backends/c && cargo build      # -> target/debug/c_backend

# bash-O4 (+ python-O4) and the GPU vehicles (bench-opt.sh builds these itself)
cd bash-o4
cargo build --bin bash-O4
cargo build --bin python-O4
cargo build --example gpuleg --example cudabench --example cutranspile

# the Python frontend bench-py.py drives (python-O4 looks for it at
# sh2perl/frontends/py-sh-go/py-sh-go, or wherever $PY_SH_GO points)
cd sh2perl/frontends/py-sh-go && make build
```

External tools by suite:

| tool | needed by |
|---|---|
| `node` (v24-era; suites invoke `node` explicitly) | 1, 2, 8, 9 |
| `tcc` | 1 (default `CC_LEVELS`), 3, 4, 5 (tcc legs) |
| `gcc`/`cc` | 1, 2, 3, 4, 5, 6 |
| `dash` | 1, 2, 3 |
| `perl` | 7 |
| `python3`, `cython`, `python3-dev` | 5, 6 (Cython legs) |
| a shellbench checkout (not vendored; `$SHELLBENCH_DIR`, default `/tmp/shellbench`) | 1 |
| CUDA toolkit + device, Vulkan (Lavapipe here) | 4 |

Environment note for *this* checkout (2026-11-27): `gcc`, `perl`, `python3`,
`bun` are present; **`node` and `tcc` are not**, and `bash-o4/target`,
`sh2perl/backends/c/target` are unbuilt. Suites 1, 3, 4, 5 therefore cannot run
as written here until those exist. Suites 8 and 9 run under `bun` (verified for
the files listed in §9); suite 7 runs with plain `perl`.

## 2. `bench.sh` — shellbench samples across four backends

Extracts every `#bench` section from the shellbench `sample/*.sh` suite, wraps
the extracted body in an N-iteration loop, and times the *same synthesized
runner* under bash, dash, transpiled JS (`harness/estree-runner.mjs`) and the
transpiled C. N is auto-calibrated (×4 steps) so bash takes ~`CAL_MS`.

- Columns: ops/sec (`N / time`) for bash, dash, JS, and each compiler in
  `CC_LEVELS`; plus a `sh2[...]` column from `harness/sh2stat.pl`.
- C legs are gated: stdout must byte-agree with bash or the cell prints `WRONG`
  (the runner ends with `echo "$__count"` so a dead-code-eliminating compiler
  cannot fake a floor).
- Second section times `~/sqrt1337.sh` (10k × `echo $((i*i)) | grep 1337`) under
  bash / dash / JS / C.

```sh
export SHELLBENCH_DIR=/path/to/shellbench     # default /tmp/shellbench
./bench.sh                                    # all samples
./bench.sh "$SHELLBENCH_DIR/sample/count.sh"  # one sample
CAL_MS=500 CC_LEVELS='gcc -O3' ./bench.sh     # slower calibration, gcc only
```

**Stale in this tree (two call sites each):** `DEBASHC` points at
`sh2perl/otranspilerl/target/debug/otranspilerl-cli`, which no longer exists
(the CLI is built by the root `otranspilerl/` crate), and the JS calls use the
retired `file --estree` form. Current equivalents:

```sh
# the CLI path the script wants
mkdir -p sh2perl/otranspilerl/target/debug
ln -sfn ../../../../otranspilerl/target/debug/otranspilerl-cli \
        sh2perl/otranspilerl/target/debug/otranspilerl-cli

# in bench.sh, both JS invocations:
#   "$DEBASHC" file --estree "$f"     ->   "$DEBASHC" "$f" --target estree
#   "$DEBASHC" file --estree "$S"     ->   "$DEBASHC" "$S" --target estree
```

The C column additionally needs `sh2perl/backends/c/target/debug/c_backend`
(§1). If `~/sqrt1337.sh` is absent, the second section prints `ERR`; the same
script ships as `bash-o4/bench/sh/sqrt1337.sh` (answers 3657, 5598, 7165) and
as `sh2perl/sqrt1337.sh` — `cp` or `ln -s` one to `~/sqrt1337.sh`.

Captured results and their discussion: `20260806_shellbench.md` (69 benches,
12 samples, 2026-08-06; the C columns are real only for the 17 benches the C
renderer lowered then).

## 3. `bench_sqrt.sh` — sqrt1337, four implementations

One problem, four implementations, byte-identical output verified **before**
any timing: real `dash` running the original; **auto-JS** (`--target estree`
then `harness/estree-runner.mjs`); **hand-JS** (a native equivalent, the
"converged lowering" ideal); and **C** (prebuilt binary). Timing is the median
of `RUNS` runs (dash gets 1 — it takes ~15–60 s).

```sh
SRC=bash-o4/bench/sh/sqrt1337.sh \
HAND_JS=/tmp/sqrtbench/sqrt1337.js \
C_BIN=/tmp/sqrtbench/sqrt1337_c \
RUNS=3 ./bench_sqrt.sh
```

Defaults: `SRC=~/sqrt1337.sh`, `HAND_JS=/tmp/sqrtbench/sqrt1337.js`,
`C_BIN=/tmp/sqrtbench/sqrt1337_c`. The two `/tmp/sqrtbench` artifacts are **not
produced by the script** — prepare the hand-written JS and the compiled C
binary first (`gcc -O3 -o "$C_BIN" …`). The transpiled JSON is regenerated on
every run because process-substitution fds are single-use.

## 4. `bash-o4/bench/bench.sh` — bash-O4 vs pure C (CPU)

Four legs at a fixed N per problem; **all four must agree on stdout and exit
code byte-for-byte or the row is not printed**:

| leg | what it is |
|---|---|
| `bash` | real bash (floor reference) |
| `bo4-tcc` | `bash-O4 -o` (generated C through tcc, the default driver path) |
| `bo4-gcc` | `bash-O4 --emit-c` recompiled with `gcc -O3` (backend quality, same compiler as the ceiling) |
| `gcc-O3` | handwritten C from `bench/c/` (CPU ceiling) |

Problems: `addsum` (1M), `addsum32` (46340), `squares` (1M), `hash` (1M),
`twoarr` (200K), `collatz` (500), `sqrt1337` (fixed 10K). Timing is the median
of `RUNS` (default 5) with a nanosecond timer; the table reports ns/item and
speedup vs bash, plus the `gcc -O3 -fopt-info-vec-optimized` vectorised-loop
count per gcc-built leg.

```sh
bash-o4/bench/bench.sh                          # all problems
bash-o4/bench/bench.sh --runs 2 --problem hash  # quick subset
bash-o4/bench/bench.sh --save /tmp/cpu.tsv      # machine-readable copy
RUNS=3 TIMEOUT=600 bash-o4/bench/bench.sh       # env overrides
```

Builds `bash-O4` itself if missing; needs `gcc` and `tcc`. Captured numbers,
the width story and the vectorisation discussion: `bash-o4/bench/README.md`;
raw rows in `bash-o4/bench/results-2026-09-13.tsv`,
`results-2026-09-14.tsv`, `results-cpu-2026-09-14.tsv`.

## 5. `bash-o4/bench/bench-opt.sh` — optimised-only, incl. GPU

The same problems at sizes where the *slower* leg takes ~1 s, with **no bash
leg** (the untranspiled interpreter cannot finish in the window — that is why
the transpiler exists). Legs: `gcc-O3`, `bo4-gcc` (**transpiled**),
`gpu` (handwritten GLSL → SPIR-V → Vulkan via `gpuleg`), `cuda` (handwritten PTX
via `cudabench`), `cuda-tx` (**transpiled** bash → shIR → candidacy → PTX via
`cutranspile`). A problem with no hand GPU kernel marks that leg `-`; `cuda-tx`
still runs and is still gated against the C checksum.

```sh
bash-o4/bench/bench-opt.sh                       # all problems, RUNS=3
bash-o4/bench/bench-opt.sh --problem twoarr
bash-o4/bench/bench-opt.sh --save /tmp/opt.tsv
RUNS=5 TIMEOUT=900 bash-o4/bench/bench-opt.sh    # README methodology
```

Builds `bash-O4` and the three GPU example binaries if missing. Needs CUDA for
the `cuda`/`cuda-tx` legs and a Vulkan device for `gpu`. README documents the
result as the **per-leg minimum over 3 suite runs of 5 reps** (the box is
shared; single runs vary ~4×, ratios are stable), plus which shIR transforms
(`fuse-fill-consume`, `isolate-accumulate`, `lane_private`, `maskable`) carry
the wins.

## 6. `bash-o4/bench/bench-py.py` — python-O4 vs CPython vs pure C

The Python-side counterpart: every leg is a Python program from `bench/py/`
fed through `py-sh-go` → A1 shIR → `python-O4` → C or PTX. Legs: `cpython`
(floor; skipped at `--scale opt`), `pyo4-tcc`, `pyo4-gcc`, `gcc-O3`
(handwritten C from `bench/c/`), `pyo4-gpu` (transpiled Python → shIR → PTX).
Same agreement gate: every running leg's stdout must byte-agree.

```sh
cd bash-o4 && cargo build --bin python-O4 && cd ..
python3 bash-o4/bench/bench-py.py                       # --scale fast, all problems
python3 bash-o4/bench/bench-py.py --scale opt --problem sumred
python3 bash-o4/bench/bench-py.py --scale opt --save /tmp/py.tsv
PYTHON_O4=/path/to/python-O4 CC=gcc TIMEOUT=900 python3 bash-o4/bench/bench-py.py
```

Problems: `addsum`, `addsum32`, `squares`, `hash`, `collatz`, `sumred`,
`squares-map`; `sqrt1337` is a documented **SKIP** (py-sh-go v1 has no string
containment). Results and their reading (`squares-map` CPU wins by doing less,
collatz's GMP CPU row, tcc being codegen-bound): `bash-o4/bench/README-py.md`.

## 7. Python frontend effectiveness (`profile_example`)

Three scripts, deliberately separate: correctness first, then speed, then the
Cython yardstick.

```sh
cd sh2perl/frontends/py-sh-go/profile_example

./check_cpython_parity.sh                  # correctness: whole corpus vs CPython
TARGET_SECS=5 REPS=3 ./bench_vs_cpython.sh # CPython vs transpiled C
TARGET_SECS=5 REPS=3 ./bench_cython.sh     # + Cython pure and typed
./run_profile_demo.sh                      # value-profile buckets (width demo)
./run_width_demo.sh                        # 64/128/arbitrary width probe
```

Method (full detail in `docs/PY_BENCH.md`): workload size is **not fixed** — the
harness bisects until the CPython baseline lands in `[0.8·TARGET_SECS,
1.25·TARGET_SECS]` (clamped to 1–100 s), so machine speed is calibrated away;
each cell is the best of `REPS`; peak RSS comes from `/usr/bin/time -f %M`;
startup is measured separately with an empty program. Knobs: `TARGET_SECS`,
`REPS`, `CC`, `CFLAGS`, `CFLAGS_CY`, `LIST_CAP` (10M), `IO_CAP` (20M), `OUT`
(`out/{bench,cython}`). Each row keeps the exact generated `.c`. Known C-backend
gaps are listed in `KNOWN_GAPS` inside `check_cpython_parity.sh`; a *new*
mismatch fails the run.

## 8. Perl translations vs shell (`sh2perl/benchmark_system.pl`)

Times `sh2perl/examples/<name>.sh` against its Perl translation
`sh2perl/examples.pl/<name>.pl`: `iterations` (5), `warmup_runs` (2),
`timeout` (30 s) and memory tracking are configured at the top of the script.
Prints a `SUMMARY TABLE` (shell s, Perl s, speedup, memory ratio) plus
`DETAILED RESULTS` (mean/min/max/std, KB per side) and writes
`.test-work/benchmark_results.json`.

```sh
cd sh2perl
perl create_test_data.pl                 # fixtures for the file-operation tests
perl benchmark_system.pl                 # every category
perl benchmark_system.pl 001_simple      # named tests only
```

Windows: `sh2perl/benchmark.ps1` (`-Iterations`, `-WarmupRuns`, `-TestCases`)
and `sh2perl/benchmark.bat`. Identical copies of the script and of
`BENCHMARK_README.md` live in `sh2perl/backends/core/` and
`sh2perl/backends/sh/`.

Caveat: `sh2perl/BENCHMARK_README.md` also documents `simple_benchmark.pl`,
`simple_benchmark_no_color.pl` and `run_benchmarks.sh`/`.bat`. **Those files do
not exist in this tree** — `benchmark_system.pl`, `benchmark.ps1`,
`benchmark.bat` and `create_test_data.pl` are the whole system. The README's
"1.3–2.0× speedup" claims are illustrative, not measurements from this box.

## 9. `runtime/bench-polyfills.mjs` — transpiled polyfills vs the hand-written runtime

Measures the M2 question of `CROSS_BACKEND_RUNTIME.md`: how much the *transpiled*
`runtime/polyfills.sh` costs per call versus the hand-written
`harness/sh2-namespace.mjs` function, on the same inputs. It loads the transpiled
polyfill module (which registers functions via `sh2.functions.set` and runs its
self-test calls, output discarded), then times both paths through
`sh2.captureSync(() => sh2.fnCall(name, args))` and prints JSON:
`[{label, opsPerSec, sink}, …]` with `.ref` and `.poly` pairs.

```sh
# build the ESTree JSON the script consumes
./otranspilerl/target/debug/otranspilerl-cli runtime/polyfills.sh --target estree \
  > /tmp/polyfills.estree.json

node runtime/bench-polyfills.mjs /tmp/polyfills.estree.json     # or: bun …
```

`runtime/README.md` §2 still shows the older `debashc file --estree` spelling;
`debashc` is not on `PATH` here and the `file` subcommand is gone — use the
`--target estree` form above. Results are the M2 table in
`CROSS_BACKEND_RUNTIME.md` (fresh capture 2026-08-27: `contains` ~650×,
`basename` ~300×, `strHasPrefix` ~234×, `dirname` ~164×, `strLen` ~39× slower
than the native runtime), with the per-item history of what each transform
bought.

## 10. `benchmarks/i64/` — BigInt / i64 microbenchmarks (JS)

Standalone scripts; each prints a table. `BinInt64.md` and `I64_PERFORMANCE.md`
hold the captures and the engine reasoning (no JS engine unboxes BigInt; the
`BigInt64Array` load→compute→store round-trip is the only native-int i64 path).

| script | measures | standalone? |
|---|---|---|
| `bench_int_vs_float.mjs` | BigInt vs Number, plain vs typed-array, same loop shapes | yes |
| `bench_bigint_final.mjs` | plain BigInt vs BigInt64Array round-trips | yes |
| `bench_u64_vs_i64.mjs` | i64 vs u64 array types | yes — **each case must run in its own process** (documented V8 optimized-code-sharing artifact; the script does this) |
| `u32bench.mjs` | u32 idioms (`\|0`, `Math.imul`, `>>>`, unsigned compare/div) | yes, long-running |
| `micro_bigint.mjs` | why array round-trips beat BigInt locals | yes |
| `sanity_bigint.mjs` | checks loops aren't eliminated; cross-checks the clock | yes |
| `verify_bigint.mjs` | linear scaling + mod-2^64 value correctness | yes |
| `i64bench.mjs` | BigInt vs BigInt64Array vs wasm-backed | needs `/tmp/i64bench/ops.wasm` (built from `ops.c`, see the script's header) |
| `h2h.mjs` | tcc-fork wasm vs emcc wasm on the same source | needs `h2h_tcc.wasm` + `h2h_emcc.wasm` built from `h2h.c` |

```sh
node benchmarks/i64/bench_int_vs_float.mjs
node benchmarks/i64/u32bench.mjs
# with this checkout's toolset (no node): bun runs the plain scripts
bun benchmarks/i64/bench_int_vs_float.mjs
```

The C files (`ops.c`, `nativecmp.c`, `h2h.c`, `probe_c.c`, `probe_d.c`) are the
sources for the wasm/binary comparisons quoted in `I64_PERFORMANCE.md`; there is
no build script — the compile lines in those documents and script headers are
the recipe.

## 11. Counter-based measurement (not timings)

Not benchmarks, but the measurement tools the lowering work is driven by:

- `harness/backend_runtime_metric.sh` — counts each backend's calls into *its
  own* runtime namespace (`_sh_*`, `__sh_*`, `sh2*`, `sh2.*`) instead of the
  gate's `sh2_*`-only stub count. Use it when a "how much runtime is left"
  number matters.
- `harness/c_seam_profile.sh` — ranks the C runtime's `_sh_*` helpers by call
  **sites in the program body** vs definitions in the preamble, so the next
  lowering target is chosen by measured frequency.
- `harness/gpu_gate.sh` — the correctness gate for the GPU vehicle (`--cpu-only`
  leg plus checksum-vs-bash on the `--gpu` leg), not a speed measurement.
- `harness/profile-merge.py` + `sh2perl/tests/profile_e2e.rs` — the profiling
  feature's merge semantics and end-to-end test. `docs/PROFILING.md` is a
  **design document**: there is no `--profile` emission mode or
  `harness/profile.sh` in the tree yet.

## 12. Reproducing all of it

Minimal end-to-end order, once the prerequisites in §1 exist:

```sh
cd otranspilerl && cargo build && cd ..            # CLI
cd sh2perl/backends/c && cargo build && cd ../..   # C column of bench.sh
cd bash-o4 && cargo build --bin bash-O4 && cargo build --bin python-O4 \
            && cargo build --example gpuleg --example cudabench --example cutranspile
cd sh2perl/frontends/py-sh-go && make build && cd ../../..

./bench_sqrt.sh                                     # smallest cross-backend table
./bench.sh                                          # shellbench (see §2 patch note)
bash-o4/bench/bench.sh                              # bash-O4 CPU
bash-o4/bench/bench-opt.sh                          # + GPU
python3 bash-o4/bench/bench-py.py --scale fast
cd sh2perl && perl benchmark_system.pl && cd ..
cd sh2perl/frontends/py-sh-go/profile_example && ./check_cpython_parity.sh && cd -
node runtime/bench-polyfills.mjs /tmp/polyfills.estree.json
node benchmarks/i64/bench_int_vs_float.mjs
```

Nothing in this file is committed automatically and no benchmark is part of a
correctness gate; the gates (`fail`, `fail-rs`, `harness/fail-*`,
`cargo test`) live in `PLAN.md` and each suite's README.
