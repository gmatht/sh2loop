# Fil-C shell-to-C gate

Status: added 2026-12-26. New files only; no transpiler code changed.

`harness/corpus-c.sh --fil-c` checks the C-source corpus under Fil-C.
`harness/filc/sh2-filc-corpus.sh` is the shell-input counterpart. It renders
each script in `harness/filc/sh2-shell/` with the CLI (`--target c --fil-c`),
compiles the C with `filcc`, runs it, and compares stdout and exit status
with bash.

## Usage

```sh
harness/filc/sh2-filc-corpus.sh
harness/filc/sh2-filc-corpus.sh --verbose
FILCC=/home/john/filc-0.687-linux-x86_64/build/bin/filcc \
  harness/filc/sh2-filc-corpus.sh --verbose
```

The script accepts `--verbose`, `--keep`, and one optional file or directory
argument. `CLI` overrides the transpiler CLI path; `FILCC` overrides the
Fil-C compiler (default: `filcc` from `PATH`, else the Fil-C 0.687 path).
The script exits nonzero when any cell fails.

## Scripts and what they cover

| Script | Covers |
| --- | --- |
| `01_status_shellout.sh` | `$?` in text context and `$(( ${?} + 1 ))` shell-out status. |
| `02_specials_text.sh` | `$?`, `$#`, `$$` in string, `case`, and `printf %d` contexts. |
| `03_capture.sh` | Command substitution, trailing-newline strip, capture exit status. |
| `04_arrays.sh` | Indexed and associative arrays, length, element update, unset. |
| `05_functions.sh` | Functions, locals, positional args, defaults, return status. |
| `06_arith_div.sh` | Runtime division/modulo (integer `mulq` asm helpers), negatives. |
| `07_printf_case.sh` | `printf`, `case` globs, prefix/suffix/slice/`${v^^}`/replacement. |
| `08_loops.sh` | `for`, `while`, `until`, `set --`, `shift`, `$#`, `$1`. |
| `09_status_pipes_tests.sh` | Pipeline/test status, `&&`/`||`, `!`, string equality. |
| `10_strings_pipe.sh` | `:-`/`:+`, `while read` pipeline, quoted heredoc. |

## Known non-Fil-C gap

An assignment-only command used as an `if` condition
(`if w=$(exit 3); then ...`) already differs in the plain `--target c` gcc
build, so it is not in this gate. The gate covers capture status propagation
without that form.
