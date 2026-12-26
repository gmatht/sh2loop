# Pinned jcmd JS oracle: 54200bf

This directory holds a JS-oracle reference frame regenerated from a PINNED
jcmd commit, so parity work no longer depends on an untracked capture of
unknown provenance.

- **jcmd commit:** `54200bfd51f11d55a9d04a8470febd5c8d8f1bae`
  (2026-10-13, "mimecroft oracle: working --first-frame stills").
  It is the newest jcmd commit whose JS oracle runs UNMODIFIED in a browser
  (current jcmd needs a runtime patch for its `uCamPos` lowering bug; older
  trees hang in texture loading).
- **Frame:** `f1-320x240.ppm` — MIMEcroft `--first-frame`, 320x240,
  default settings, HUD included.
- **Generator:** `bash-o4/tools/capture_js_oracle.sh` +
  `bash-o4/tools/capture_js_oracle.mjs` (Brave + SwiftShader via
  playwright-core; the jcmd tree is `git archive`d, never the working tree).

## Regenerate

```sh
cd bash-o4
bash tools/capture_js_oracle.sh 54200bf oracles/jcmd-54200bf/f1-320x240.ppm
```

Environment used for the recorded artifact:

```
Brave Browser 159.1.101.66
playwright-core 1.62.1
JCMD=/home/john/src/jcmd
```

## Determinism

Three independent runs (two regenerated, one earlier capture) produced the
same file:

```
f1e6f9a258c4c6ed85bfac22bdc36e83  f1-320x240.ppm
f1e6f9a258c4c6ed85bfac22bdc36e83  rerun
f1e6f9a258c4c6ed85bfac22bdc36e83  earlier capture
```

The raster (PPM payload) md5 is `1cca025e45ec99a660f57c1c35cfe936`.

## Whole-frame parity status (required criterion)

Against the C-transpiled MIMEcroft first frame
(`mime2-blocks-320.ppm`, raster md5 `778c3061a1c19290aa8bdab88bd685e8`):

```
full-frame differing pixels: 16241 / 76800
top  (rows   0- 63): 1294
hud1 (rows  64-167): 6949
mid  (rows 168-207): 1207
hud2 (rows 208-239): 6791
```

Whole-frame hash equality is NOT yet achieved against this pin. The
world-subset hash against the older untracked fixture
(`fe48db0a8c3959e67cf914841404f484`) remains supporting evidence only.
