# fb0 device-contract conformance corpus

`/dev/fb0` is the whole device surface a transpiled program sees. This corpus
pins that contract with tiny programs, exact pixels, and real bash as the
oracle for the one piece of grammar the device re-implements.

## One command

From the repository root, after `cargo build --release` in `bash-o4`:

```sh
bash bash-o4/tools/fb0_conformance/run.sh
```

The exit status is the verdict; it is 0 only when every case matches. A case
line `ok`/`FAIL` names the program and, on a mismatch, the pixel that differs
(`px 2 1 999999: is rgb 000000`).

Subsets and overrides:

```sh
bash bash-o4/tools/fb0_conformance/run.sh escapes   # only the %b differential
BASH_O4_BIN=/path/to/bash-O4 bash bash-o4/tools/fb0_conformance/run.sh
OTRANSPILERL_CLI=/path/to/otranspilerl-cli bash bash-o4/tools/fb0_conformance/run.sh
```

The non-C section needs `otranspilerl-cli` (built from `otranspilerl/`, or
pointed at with `OTRANSPILERL_CLI=`); a missing CLI FAILS, it never skips.

## From `cargo test`

`run.sh core` is wired into the project's normal test command in `bash-o4`:

```sh
cargo test --offline --test fb0_conformance
```

It hands `run.sh` the binary cargo just built (`$CARGO_BIN_EXE_bash-O4`) and
asserts its exit status, so a regression in the lift, the decoder or the paint
fails the normal test run. `core` is programs, refusals and both layers of
the bash differential (**129 checks**); the non-C section stays in the default `run.sh`
because it needs `otranspilerl-cli`, which `cargo test` does not build.

## What it runs

1. **Golden pixels** (`cases/NN-*.sh` + `.golden`, under `FBWIN=off`):
   17 programs whose frame output is compared against a committed, readable
   golden — `size W H`, `all RRGGBB`, `row Y RRGGBB`, `px X Y RRGGBB`,
   `stdout TEXT`. They cover `fb_clear`, `printf '%b'` and `'%s'` writes,
   the direct `fb_frame`/`fb_frame_b` calls, a two-write sequence, a short
   `\c`-terminated write, a packed palette frame through `%s`, a short row,
   `fb_span`, blend, a blocks cube, the camera, the geometry read
   (`cat /dev/fb0`), a derived size, the read-back through `dd`, and the
   frame-vs-world precedence programs (`11-frame-beats-world`,
   `12-frame-beats-recorded`, both `# env: SH2_FB_GPU=1`).
2. **Refusals** (`cases/refuse/r*.sh`): writes the lift cannot prove (`cat`,
   `xxd -r`, `printf -v`, `printf '%d'`, `echo`, an append (`>>`), `&&`/`||`
   expressions, `tee`, `dd of=`, `cp` destination) must be a compile-time `#error` naming the
   producer, and the JIT must fail to build — never a doomed
   `fopen("/dev/fb0")`. Refusal fixtures render with `SH2_UU_FFI=0` so the
   device-write refusal is the first and only failure, not a utility-backend
   refusal.
3. **The `%b` escape differential** (`cases/escapes/matrix.txt`): every line
   is decoded twice — by real bash (`printf '%b'`) and through the emitted
   `printf '%b' … > /dev/fb0` lift — and the bytes must agree. Covers `\xHH`
   (0/1/2 digits, non-hex), `\0NNN` octal (arity 0–4, `\0377`/`\0401`
   boundary, truncation), `\c` truncation, `\\`, unknown escapes, and NULs.
   The same matrix is then diffed at the decoder level (`fb_frame_decode`'s
   raw bytes, **51 more checks**), because `/dev/fb0` does not carry a
   pixel's X byte and that quarter of every case is invisible end-to-end.
   The script also walks its older 40-case table when run on its own.
4. **Non-C refusals**: the same fixtures through perl, js, go, python and
   rust — each must print the pinned `sh2: UNLIFTED WRITE` diagnostic and
   must not contain `fopen("/dev/fb0")`.

Case files may pin their own environment on one `# env: A=1 B=2` line.

## The oracle is bash

`fb_frame_b` re-implements `printf '%b'`'s escape grammar, so the expectations
for it are never derived from reading the manual: the matrix is fed to bash's
own `printf` and to the device, and a byte that differs is a compiler bug to
fix, not a golden to update. `\u`/`\U` are the one documented out-of-grammar
difference (bash expands them; `fb_frame_b` does not claim them) and are
stated in the matrix header rather than silently skipped.

## Related pins

- `bash-o4/tools/fb_wide_pin.sh` — one definition of the world-xz tiling rule
  across the device predicate, the emitted GLSL and the bash painter.
- `bash-o4/tools/fb_damage_parity.sh` — the damage states compared frame by
  frame.
- `sh2perl/runtime/tools/fbdev-frame-diff.sh` — the decoder-level `%b`
  differential against real bash; `run.sh` invokes it over the corpus matrix
  as well as over its own table.
