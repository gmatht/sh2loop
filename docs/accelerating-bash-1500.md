# Accelerating bash — fact-check and revised 1500-word draft

Checked against this workspace: `sh2perl/docs/UU-FFI.md`, `sh2perl/runtime/uu_run.{h,c}`, `sh2perl/src/c_backend.rs`, `sh2perl/runtime/build_uu_ffi.sh`, `otranspiler/main.go`, `otranspilerl/README.md`, `bash-o4/README.md`, `bash-o4/bench/README.md`, `fail`, `tests/coreutils/README.md`. "Verified by running" means I actually executed it here.

## Claim-by-claim

| Draft claim | Verdict | Evidence | Correction |
|---|---|---|---|
| uutils coreutils is the Rust reimplementation of GNU coreutils | Supported (general framing) | — | Fine as background, but see next row. |
| "Rust makes ... a **stable** C ABI practical"; utilities "can be exposed through a stable C ABI" | Needs qualification | `UU-FFI.md` §2, §7.4 | The C ABI is **not** upstream uutils. It is `uu-ffi`, a separate crate (out-of-tree at `/root/src/coreutils/uu-ffi`) exposing `uu_run(util, argc, argv)` from a `cdylib`, built over published crates (`uu_cat`, `uu_wc`, `uu_sort`, `uucore 0.10.0`). It is 0.1.0 with a `[patch]`ed diffutils and needs rustc ≥ 1.88; the doc's own words are that the ABI should be treated as "a thin, stable seam", i.e. a goal, not a property. |
| "Instead of forking and execing `/usr/bin/test`, a generated program can call a wrapper that dispatches directly into the uutils implementation" | **Unsupported — wrong utility** | `build_uu_ffi.sh:23`; `c_backend.rs` `UU_BUILTIN_CMDS` | Dispatch set is `cat wc ls sort sed awk grep date sha256sum uname basename dirname cp`. `test` is not in it. `test`, `printf` and `sleep` are lowered **natively** by the C renderer, so they never touch uu-ffi at all (and `UU-FFI.md` §6.1 says uu-ffi ranks *below* native lowering, above fork/exec). |
| "The wrapper marshals argv in the ordinary C way, runs the utility, captures output ..., and returns an exit status" | Supported | `uu_run.h`, `uu_run.c` | Accurate. Worth naming: `uu_run` / `sh2_uu_run` / `sh2_uu_capture`, exit code as an `i32` value. |
| In-process dispatch "turns that problem into a function call" | Supported as mechanism; **speedup measured 2026-11-27** | `UU-FFI.md` §10.2 | The published evidence is a render-count change: shell-out sites 1674 → 1492 (−11%) across a 552-file A/B, 30 files using in-process uu, corpus coverage unchanged (the win is "performance, not coverage"). The repo has no timing table for uu-ffi; the 2026-11-27 measurement in **Numbers you can use** (27 µs vs 1.21 ms for `wc -l`) is machine-specific, so quote it with its conditions. |
| "From the outside, the script observes the same behavior" | Supported as a *requirement*, not an assumption | `UU-FFI.md` §10.3; `runtime/tests/parity_vs_bash.sh` | Keep, but as "required to be identical and gated". The gate caught a real divergence: uu-ffi's `grep` frontend defaulted to line numbers, unlike GNU grep. That is a better sentence than the platitude. |
| "otranspiler ... began life as a shell-to-Perl converter — Debashc, later sh2perl" | Supported | `sh2perl/README.md` (title "Debashc"); first commit "tools: otranspiler — the unified user-facing interface (Go wrapper)", 2026-08-07 | Lineage is right; order is not. sh2perl/Debashc is older; `otranspiler` is the unified wrapper added later and then reimplemented in Rust as `otranspilerl`. |
| Targets "including C, JavaScript, Rust, Python, Go, and a neutral intermediate representation" | Supported, incomplete | `otranspiler/main.go` `targets`; `otranspilerl/README.md` | Nine renderers: C, Go, Java, JS/ESTree, Perl, Python, Rust, sh, Zig, plus the A1 `.shir` JSON contract. Verified by running: eight of nine emit; **`js` needs Node** at transpile time because the ESTree→JS printer is `harness/estree-gen.mjs`, and Node is not installed on this box. |
| "A transpiled C program can be compiled into a binary" | Supported — verified by running | — | Transpiled a script using `sort`/`wc` to C, compiled it with `cc` against `runtime/uu_run.c` + `libcoreutils_ffi.so -lpthread`, ran it: correct output, rc=0. |
| "Simple command dispatch can be compiled into direct calls" | Partly supported | `/tmp` probe: glob script emitted `_sh_wrap_cmd` + `system()` | Only simple, one-argv-entry-per-word forms are absorbed. Globs, brace/tilde expansion, pipeline shapes, env-prefixed words and unsupported `grep` flags keep a `bash -c` site. A transpiled program can still need bash at runtime. |
| Combined path yields "a native-ish program whose hot path contains neither a shell interpreter loop nor a fork/exec storm" | Overstated | `docs/BASHC_OPT.md` (81% of emitted C is runtime prelude, 61 shell-out sites across 25 examples); `UU-FFI.md` §6.1 | True for compute-bound loops; false as a blanket claim for command-heavy scripts. Scope it. |
| Example: a script that "scans files, filters names, **checks file attributes, formats strings**" | **Unsupported** | same as the `test` row | `test -f` and `printf` are not uu-ffi targets. Rewrite the example around `sort`, `grep`, `wc`, `sed`, `awk`, `ls`, `cat`, `cp`. |
| Capture "duplicates file descriptors, routes stdout through a pipe, drains the pipe on a reader thread" | Supported verbatim | `uu_run.c` (5.2 MB deadlock in the prototype) | Accurate — and the 5.2 MB detail is the best illustration in the whole story. Note the fd-1 redirect is process-wide, and the Perl arm instead uses a temp-file sink, so "the C wrapper" is C-specific. |
| "The project has to be explicit about which utilities are covered, how output capture is handled, and where it falls back" | Supported | `uu_grep_ok` allowlist; `SH2_UU_FFI=0`; `_sh_` alias rationale | Good; can be made concrete with the 13-name list and the `grep` flag allowlist. |
| "Generated output is compared against Bash, example corpora are used as gates, regressions are treated as failures" | Supported, and stronger than drafted | `fail:179-232` | `./fail` runs bash on the original script, compares stdout, and **fails the "parser fallback" case** where a script is emitted as `system('bash', file)` — i.e. it detects the cheat that would match bash trivially. That is the detail LWN readers will like. |
| "The same discipline applies to uutils integration" | Supported | `runtime/tests/*uu_ffi*` | Two gates: byte-parity vs real coreutils (8 cases) and an end-to-end C-backend gate asserting the uu render *and* the shell-out render both match bash. |
| "CI harnesses, packaging scripts ... are good candidates" | Opinion, not a repo claim | — | Keep, but frame as the author's judgement. |

## Numbers you can use, with provenance

- **uu-ffi corpus effect:** shell-out sites 1674 → 1492 (−11%), 30 files in-process, coverage unchanged — `UU-FFI.md` §10.2 (552-file A/B, 2026-09-06).
- **bash → C on compute loops** (`bash-o4/bench/README.md`, 2026-09-14, i7-10875H, gcc 13.3, RUNS=3): 1M accumulate 4143 ms bash / 5.6 ms via `bash-O4 --emit-c` + gcc / 3.9 ms handwritten C; string-inspection loop 18401 / 12.4 / 4.1 ms; branchy loop 149 / 6.3 / 3.6 ms. Note the bash leg for fork-heavy shapes is a single run by design.
- **Real-world corpus:** GNU coreutils' own 650 test scripts — 646/650 parse to Perl, 0/650 pass the gate, documented as "honest red" (`tests/coreutils/README.md`).
- **Corpus size:** 555 `.sh` files in `sh2perl/examples` (counted); docs variously say 552 (A/B render) and 563 (rendered artifacts). Say "about 550 examples" in prose rather than pinning a number.
- **uu-ffi in-process vs fork/exec (measured 2026-11-27):** Intel i7-10875H, 16 threads, gcc 15.2, kernel 7.0.0-44, load1 4.7–14.0; 2,000 invocations × 15 trials (three sessions), median per call, same argv and the same `/dev/null` sink on both arms, `libcoreutils_ffi.so` from `sh2perl/runtime/lib` (`uucore 0.10.0`). `wc -l` 26.5 µs in-process vs 1.21 ms fork/exec GNU `gnuwc` and 3.11 ms fork/exec the distro's uutils multicall; `sort` 310 µs vs 1.26 ms / 5.97 ms; `grep -c .` 179 µs vs 1.33 ms GNU grep 3.12 (no uutils grep binary here). Ratios across the three sessions: `wc` 46–51× vs GNU and 103–122× vs uutils; `sort` 4.2–5.0× and 15–24×; `grep` 7.9–8.7×. Fork+exec floor: `/bin/true` 0.51–1.28 ms across three sessions; uutils `wc --version` through fork+exec 1.9–5.3 ms. uutils binaries are 11.8 MB with 116 hard links, vs 60 KB `gnuwc`. Capture outputs `cmp`-identical. Direct `sh2_uu_run` path only — `_sh_uu_capture` untimed. Harness, input and raw trials: `benchmarks/uu-ffi/`.

## Verified by running (this session)

1. `otranspilerl-cli script.sh - --target {c,pl,py,rs,go,java,zig,sh,shir}` — all emitted; `js` failed on missing `node`.
2. `sort FILE` / `wc -l FILE` render as `_sh_uu_avN` + `_sh_uu_run`; `x=$(sort FILE)` renders `_sh_uu_capture`.
3. That generated C compiles against `uu_run.c` + `libcoreutils_ffi.so` and prints the same answers as bash.
4. A glob-bearing script keeps `_sh_wrap_cmd`/`system()` — the shell-out site is real.
5. The example above: transpiled C makes 1 `execve` (itself) and 0 `clone` over three files, where bash makes 4 `execve` and 3 `clone`; both print `total=7`.
6. Benchmarked uu-ffi: `sh2_uu_run` vs `fork`+`execv` over 2,000 × 10 invocations; medians 27/310/179 µs in-process against 1.21/1.26/1.33 ms fork/exec GNU and 3.11/5.97/— ms fork/exec uutils; capture outputs `cmp`-identical; `/bin/true` fork+exec floor 0.51–1.28 ms; harness in `benchmarks/uu-ffi/`.

## Not verified here

- The repo still has no timing table for uu-ffi's in-process path. The 2026-11-27 numbers above are mine, on this desktop, and only for `sh2_uu_run`; `_sh_uu_capture` (pipe + reader thread) is untimed. The −11% site count is still not a speedup, and none of this replaces the pipeline-shaped workloads the corpus gate runs.
- The bench table and the 650-script gate results are doc-reported, not re-run this session (and the bench hardware is not this box).
- The JS target was not exercised end to end (no Node).
- `otranspiler/otranspiler` (the Go binary on disk) is stale: it looks for `sh2perl/target/debug/debashc` and fails. The Rust CLI is the current interface; don't describe the Go wrapper as what users run.

## Draft (~1,500 words)

Transpiling a five-line shell loop to C does not, by itself, make it fast. If the loop body is `echo $i`, the compiled program runs about five times slower than bash itself, because every iteration forks a `bash -c` to print one digit. Ask `grep -c` to count non-blank lines in three files instead, and `strace` records four `execve` calls: one shell, three greps. The script was never the expensive part; the processes were.

That is the deal the shell made. It is a language for starting programs, and the bill arrives per program: a fork, an exec, a fresh address space, a utility that parses its arguments and initialises, a result, teardown. Interactively the price is invisible. In a test corpus, a packaging script or a nightly batch job it is the whole cost.

Two projects in this repository attack that bill from opposite ends. uutils, the Rust reimplementation of GNU coreutils, can be linked into a process through a small C-ABI wrapper called uu-ffi, so running a utility becomes a function call. otranspiler removes the interpreter instead, translating shell into C, Rust, Go, Python and other languages. Neither substitutes for the other: one deletes the process, the other deletes the loop that decides what to run.

## Removing the utility process

uu-ffi is not part of upstream uutils. It is a separate crate that wraps published uutils utility crates — `uu_cat`, `uu_wc`, `uu_sort`, `uucore` — behind one `cdylib` that exports `uu_run(util, argc, argv) -> int`. Each utility's `uumain` is collapsed to a handler returning an `i32` and never calling `process::exit`, which is what makes an exit status usable in `&&`, `||` and `$?` from a program that already owns the process.

The prototype found the one hard part. Redirect stdout to a pipe, call `uu_run`, read the pipe: fine until the utility writes more than the pipe buffer, at which point the writer blocks with nobody reading. `cat` of a 5.2 MB file deadlocks. The fix is a reader thread draining the pipe while the call runs, and that is why `runtime/uu_run.c` exists at all: dup, `dup2` onto fd 1, a `pthread`, a join, a restore. The Perl backend took the other way out, using a temp file as the capture sink, which cannot fill.

The costs are in the open. The wrapper is version 0.1.0, pins `uucore 0.10.0`, needs a patched `diffutils` that no longer compiles — so `diff` and `cmp` are unavailable — and wants rustc 1.88 or later for edition 2024. There is no release pipeline for the shared object, and it is built from an out-of-tree checkout with no commit pin. The C ABI is meant to be a thin, stable seam. Today it is a thin seam.

## Removing the interpreter

otranspiler is the user-facing command. Underneath, sh2perl parses shell into an AST, and a neutral JSON intermediate representation — the "A1" shIR — separates the front end from the back ends. Nine renderers consume that contract: C, Go, Java, ESTree/JavaScript, Perl, Python, Rust, POSIX sh and Zig. Run the CLI over a small script and eight of them emit; the JavaScript target's ESTree-to-JS printer is a Node script, and Node was not installed on the machine doing the check.

The A1 layer is why one parser feeds nine targets, and it is also why the result is not simply "a faster bash". A compiled program has already made the decisions an interpreter makes at runtime. Loops are loops in the target language, arithmetic is arithmetic, and `$((n + c))` is not re-parsed on the thousandth iteration. bash-O4, the optimising driver, goes one step further and JIT-compiles the emitted C with tcc, or hands the C to gcc for another ten to thirty percent.

What that buys is visible in the project's own benchmarks: September 2026, an i7-10875H, gcc 13.3, three runs. A million-iteration accumulation takes 4143 ms in bash, 5.6 ms as otranspiler C compiled with gcc -O3, and 3.9 ms as handwritten C. A loop that inspects numbers for a substring takes 18401, 12.4 and 4.1 ms. The middle column is the interesting one: within 1.4x of handwritten C on the scalar loop, 3x on the string one. These are compute loops, not scripts.

## Before and after

```bash
#!/bin/bash
n=0
for f in "$@"; do
  c=$(grep -c . "$f")      # one fork + exec per file
  n=$((n + c))
done
echo "total=$n"
```

Run by bash over three files, `strace -c` counts three `clone` calls and four `execve` calls: bash itself, plus one `grep` per file. The C renderer puts the loop, the arithmetic and the `echo` into native code, and turns the substitution into a uutils call (abridged; the identifiers are the real ones):

```c
int main(int argc, char **argv) {
  …
  for (size_t _ai_f = 1; _ai_f < (size_t)_sh_argc; _ai_f++) {
    f = _sh_argv[_ai_f];
    char *_sh_uu_av0[] = {"grep", "-c", ".", (char *)((f ? f : "")), 0};
    _sh_vgrow(&_v1, 65536);
    _sh_rc = _sh_uu_capture(4, _sh_uu_av0, _v1.p, _v1.cap, 0);  /* no fork */
    …  /* strip trailing newlines, then _sh_sset(&c, _v1.p) */
    n = (n + atoll((c ? c : "")));
  }
  …
  printf("%s\n", (char*)(_v3.p));   /* "total=" then _sh_ll2s(n) */
}
```

The rest of that 1,185-line file is the shared runtime prelude; the program itself is the twenty-odd lines at the bottom. Compiled and run, it makes one `execve` — its own startup — and no `clone`, and prints the same `total=7`.

One word moves the boundary. Make the argument a glob (`grep -c . *.txt`) and it is no longer a single argv entry, so the renderer refuses and keeps a `bash -c` site. uu-ffi replaces a fork; it does not guess.

## What crosses the seam, and what is measured

In a 552-file A/B render, uu-ffi cut shell-out sites from 1674 to 1492 — eleven percent — with 30 files using the in-process path and no change in the gate's pass/fail set. That is a site count, not a speedup, and the repository still ships no timing table for the in-process arm, so one was measured for this draft: 2,000 invocations per trial, fifteen trials over three sessions, median, load average 4.7 to 14.0, on an Intel i7-10875H (16 threads, gcc 15.2) — the same CPU model as the benchmark table above, on a different install. The harness and every trial are in `benchmarks/uu-ffi/`.

| per invocation, 2.2 KB input | fork+exec, GNU | fork+exec, uutils | in-process `uu_run` |
|---|---|---|---|
| `wc -l` | 1.21 ms | 3.11 ms | 27 µs |
| `sort` | 1.26 ms | 5.97 ms | 310 µs |
| `grep -c .` | 1.33 ms | — | 179 µs |

Fork+exec of `/bin/true` alone costs 0.5–1.3 ms on this machine, and exec'ing the 11.8 MB uutils multicall (116 hard links) costs 1.9–5.3 ms before the utility does any work, against 60 KB for `gnuwc` (`grep`'s fork arm is GNU grep 3.12, because this install ships no uutils grep binary; the parity gate is what licenses treating the two as one command). Against the GNU binaries most distributions install, the in-process call is about 50 times cheaper for `wc` (46–51 across sessions), 8 times for `grep` and 4 times for `sort`; against this distribution's uutils binary, 100 to 120 times for `wc` and 15 to 24 times for `sort`. The gap is smallest for `sort` because uutils' own per-call setup dominates at this input size, and the direct `sh2_uu_run` path is what was timed — capture adds a pipe and a reader thread. Every absolute time moved by up to 2× between sessions while the ratios moved by about a fifth, which is why the ratios are the claim.

The boundaries deserve precision, because the honest version of this idea is smaller than the pitch. In-process coreutils ranks *below* native lowering and above fork/exec: when the renderer can express a command in C, it does, and uu-ffi only replaces a process that would otherwise exist. `test`, `printf` and `sleep` therefore never reach uutils at all. Shell builtins can never reach it: `cd`, `read`, `export` and `local` are language constructs, not utilities, and `uu_run` returns an `i32` where `read` must bind variables. What does cross the seam is a curated thirteen — `cat`, `wc`, `ls`, `sort`, `sed`, `awk`, `grep`, `date`, `sha256sum`, `uname`, `basename`, `dirname`, `cp` — and only in simple forms, with the `grep` flag set narrowed to a verified subset and `SH2_UU_FFI=0` as the escape hatch. Everything else keeps `system("bash -c …")`, so a compiled program may still need bash at runtime.

## The gates are the argument

Speed is the easy claim. Shell semantics are not a specification but a museum, and a translator that is fast and wrong is a bug generator. This is where the project is unusual, and the part worth stealing.

`./fail` runs bash on the original script and compares stdout with the translated program's. It also fails a translation that wraps the whole input in `system('bash', file)` — the cheat that would match bash trivially while hiding every parser gap.

For uu-ffi there are two gates: byte parity, for the same argv, between in-process uutils and the real coreutils, eight cases including a loud-refusal check; and an end-to-end C gate asserting that both the in-process and the shell-out render match bash. The parity gate has already earned its keep by catching uu-ffi's `grep` frontend defaulting to line numbers, which GNU grep does only under `-n` or `-H`.

Then the real-world corpus. The GNU coreutils test suite is 650 shell scripts, some 41,000 lines, written to test coreutils rather than to flatter a transpiler. Of those, 646 parse to Perl and none pass the gate — honest red, documented as such, because `init.sh` sourcing is not inlined. That number says more about the work ahead than any benchmark: parsing shell is nearly solved, and running it faithfully is not.

## The shape of the bargain

Shell is wonderfully composable right up to the point where composition is the cost. Neither of these tools changes that everywhere. Compiling control flow helps loops; calling utilities in-process helps command-heavy scripts; the gates are what keep "faster" from becoming "different". Put together, they convert a class of shell scripts into ordinary programs that happen to preserve shell behaviour — a smaller claim than "bash is slow", and a more defensible one.
