# The bash pixels path as the frame reference — measured device parity

Status: **measurement recorded, no code removed** (2026-12-03). Produced by
`bash-o4/tools/fb_pixels_parity.sh`; raw table in `docs/frame-parity.tsv`.

## What was measured

`MIMECROFT_DRAW=pixels` computes projection, tiling, shading and painter
order in the program itself, so its frames are the intended definition of the
picture, and the device renderer (`MIMECROFT_DRAW=blocks`, `fbdev.c`'s
`draw_cube`) must be made to match them before it can be deleted.

The reference was built with `bash-O4 --emit-c` and AOT-linked into one
binary (`--emit-c` recorded next to it); the same binary then runs both
paths headlessly by switching `MIMECROFT_DRAW`, dumps frame 1 with
`--first-frame` (`--first-frame-3d` for the 3D layer alone), and the PPMs
are compared pixel-by-pixel. Pixels frames are stored as goldens.

The pixels path cannot be executed by the bash interpreter itself: it calls the
device texture primitives `fb_texture`/`fb_texture_rgba4`, which no pure-bash
shim provides. The `--emit-c` program is the only runnable form of that path.

## Result

```
case           size                 mode   diff_px  total_px  pct      max_abs  mean_abs                                                                                   verdict
320x240-frame  320x240              frame  72661    76800     94.6107  255      49.364852                                                                                  differs
320x240-3d     320x240              3d     76543    76800     99.6654  255      55.064362                                                                                  differs
480-frame      854x480              frame  384856   409920    93.8856  255      49.152869                                                                                  differs
480-3d         854x480              3d     408631   409920    99.6855  255      55.072450                                                                                  differs
600-frame      800x600              frame  451136   480000    93.9867  255      49.292047                                                                                  differs
600-3d         800x600              3d     478396   480000    99.6658  255      55.038578                                                                                  differs
720-frame      1280x720             frame  864301   921600    93.7827  255      49.260291                                                                                  differs
720-3d         1280x720             3d     918727   921600    99.6883  255      55.089798                                                                                  differs
1080-frame     1920x1024/1920x1080  frame  -        -         -        -        not-comparable: pixels 1920x1024 vs device 1920x1080 (pixels row store caps at 1024 rows)  
1080-3d        1920x1024/1920x1080  3d     -        -         -        -        not-comparable: pixels 1920x1024 vs device 1920x1080 (pixels row store caps at 1024 rows)  
1440-frame     2560x1024/2560x1440  frame  -        -         -        -        not-comparable: pixels 2560x1024 vs device 2560x1440 (pixels row store caps at 1024 rows)  
1440-3d        2560x1024/2560x1440  3d     -        -         -        -        not-comparable: pixels 2560x1024 vs device 2560x1440 (pixels row store caps at 1024 rows)  
```

- **8 comparable cases, 0 identical, 8 differ.** At every comparable size the
  full frame differs on 93.8–94.6% of pixels (mean channel |Δ| ≈ 49), and the
  3D-only layer on 99.7% (mean ≈ 55).
- **4 cases are not comparable.** The pixels path's row store caps at 1024 rows
  (`play.sh` `MAXH=1024`, clamped in `rbrs_h`), so 1920x1080 and 2560x1440
  render as 1920x1024 / 2560x1024 while the device renders the requested
  size. That is a coverage limit of the reference itself, not a pixel result.
- **Both renderers are deterministic.** Repeating each path twice gives an
  identical SHA-256 for its PPM, so the difference is real and not noise.

## Compiler independence (measured 2026-12-03)

The reference was also built by a second compiler from one emitted C, to check
whether either frame is a codegen artifact. It is not: the output is
**byte-identical**, in both draw paths, at both comparable sizes.

| compiler | `MIMECROFT_DRAW=pixels` | `MIMECROFT_DRAW=blocks` |
|---|---|---|
| tcc 0.9.27 | `03abbe7b…` | `8c070c5f…` |
| gcc 15.2 (`-O0`, `-O1`+UBSan, `-O2`) | `03abbe7b…` | `8c070c5f…` |

Identical also on the 3D-only layer (`--first-frame-3d`), at 320x240 and
854x480. The `-fsanitize=undefined -fno-sanitize-recover=all` build reports no
runtime error over frame 1 and 8 s of `--demo`, so there is no undefined
behaviour here for a compiler to resolve differently.

That also settles the "tcc frame vs gcc frame" confusion: `03abbe7b…` is the
pixels path and `8c070c5f…` is the blocks path — and `8c070c5f…` is the device
frame already compared in the table above (its 94.6107% / mean 49.364852
match the `320x240-frame` row exactly). The unset default is baked into the
emitted C (`${MIMECROFT_DRAW:-pixels}` after the default switch), so a binary
emitted before that switch defaults to `blocks`; comparing it against a
post-switch binary looks exactly like a compiler divergence but is two draw
paths, not two compilers.

Consequence: the tcc-built reference is reproducible with gcc and vice versa,
so moving to a faster toolchain does not change the oracle. Reproduce with the
driver's own link inputs (`R=<root>/sh2perl/runtime`):

```
bash-O4 --emit-c MIMEcroft_fb.sh > /tmp/mc.c
SRCS="$R/fbdev.c $R/fbwin.c $R/fb_gpu.c $R/fbinput.c $R/fbsound.c $R/uu_run.c"
LIBS="-I$R -I$R/lib -L$R/lib -Wl,-rpath,$R/lib -lcoreutils_ffi -lgmp -lm -lpthread -ldl"
tcc -o /tmp/mc-tcc /tmp/mc.c $SRCS $LIBS
cc -O2 -o /tmp/mc-gcc /tmp/mc.c $SRCS $LIBS
env -u DISPLAY MIMECROFT_DRAW=pixels /tmp/mc-tcc --view 320x240 --first-frame a.ppm
```

## What the difference looks like

At 320x240 the mismatch is not uniform noise: the upper half of the frame
agrees to a mean channel |Δ| of about 9 (full) / 8 (3D-only), while the lower
half differs by 90 / 102. Sampled floor pixels are (59,42,30) in the pixels
path against (251,185,133) in the device frame — ≈0.23× — and wall pixels
≈0.4–0.5×. That is a systematic multiplicative brightness difference on
the textured scene, not a rounding tolerance, and large enough to be a visible
difference to a player. The first hypothesis — the face shade being applied
a different number of times — is measured and refuted below; the factor is
the `vcolor` scale plus which face of a background plane wins.

## Bisect result: the device's tint scale is wrong, not the shade count (measured 2026-12-03)

Verdict: on textured surfaces the **device** (`fbdev.c` `frag_pixel`) is the
side that is wrong, and it is wrong by a constant factor of
**255/127 = 2.008×**, not by applying the face shade a different number of
times. The shade is applied exactly once on both sides. A second, separate
factor of 2 exists on the floor plane and comes from **which face wins**
(top, shade 1000 on the device; bottom, shade 500 on the pixels path), so the
floor's total is 2.008 × 2 ≈ 4× — which is where the `0.23×` sampled floor
ratio comes from.

### Evidence: the shader quantizes `vcolor` to 0..127

The game's fragment bridge is emitted as
`g_vcolor_r = int(vColor.r * 127.0)` (`sh2perl/src/glsl_backend.rs:641-647`,
and the same seed in `bash-o4/src/stage_ref.rs:147`), and the pixels path
replicates it: `vcolor = trunc(shade*ublk/1000) * 127/1000`, then
`out = vcolor*tex/128`. `fbdev.c` instead keeps a 0..255 tint:
`tr = round(tint*255)`, `tr = tr*shade/1000`, then `out = tr*tex/128`.
`glsl_backend.rs:369` used to document the bridge as `int(vColor*255.0)`, and
that stale comment is exactly what the device transcribed (the code and the
test note at `:4916` both said 127); the comment is corrected to 127 as of
this bisect. `bash-o4/src/fb_frag.rs` (the Vulkan fragment) still has the
same 255 chain.

### Evidence: the frames themselves

A scratch copy of the pixels path printed its fragment inputs at chosen
pixels, and the device runtime printed the same for `draw_cube`/`frag_pixel`
(via `BASH_O4_FBDEV_DIR`, no committed change):

```
(74,152) pixels, fragment 1: shade=1000 ublk=1000 texel=127,94,68  out=126,93,67
(74,152) pixels, fragment 2: shade= 500 ublk=1000 texel=120,87,61  out= 59,42,30  (wins, drawn last)
(74,152) device           : shade=1000 tint=255  texel=107,74,48  out=213,147,95
(280,120) pixels (last)   : shade= 800 ublk=550  texel= 49,44,59  out= 21,17,32
(280,120) device          : shade= 600 tint=140  texel=  0,0, 7  out=  0,0, 5
```

Run through both formulas with the same inputs, the factor is constant and
texel-independent (so texture sampling cannot explain it):

| shade | ublk | shader vcolor | device vcolor | ratio |
|---|---|---|---|---|
| 1000 | 1000 | 127 | 255 | 2.01 |
|  800 |  550 |  55 | 112 | 2.04 |
|  600 |  550 |  41 |  84 | 2.05 |

Two whole-frame signatures agree with that formula and not with a rounding
or uv explanation:

- **The device blows out and the pixels path never does.** Of 230,400 channel
  values, 19,767 (8.6%) are ≥250 in the device frame and **0** are in the
  pixels frame — the 0..127 `vcolor` chain tops out at 253 by construction,
  the 0..255 chain saturates as soon as `vcolor*tex/128 ≥ 255`.
- **The untinted/flat regions already agree** (~1.007×): the flat path is
  `vcolor*255/128`, where the 127/128 and 255/128 factors cancel, so the bug
  is invisible everywhere except textured surfaces — which is exactly the
  observed distribution (upper half mean |Δ| ≈ 9, lower half ≈ 90).

Why the floor is 4× and not 2×: at (74,152) the pixels path paints the
background plane twice — top face (shade 1000) then bottom face (shade 500)
— and the bottom wins, reproducing the original's depth-writes-off / index
order rule (the `rb_cube` wide-box note). The device's depth test keeps the
nearer top face (shade 1000), so it is 2× brighter there *before* the tint
factor. That is a separate divergence from the shade scale.

### What this does and does not settle

The "shade applied a different number of times" hypothesis is refuted: both
sides apply it once. The deletion gate's open question — *is the pixels
frame the intended picture?* — is settled for this factor: the pixels path
matches the generated shader, the device does not, so the device's tint chain
must gain the shader's `int(vColor*127)` before anything is deleted.

It does **not** make the frames identical. Fixing the tint scale alone leaves
the floor's face-order difference (shade 500 vs 1000) and at least one real
uv/tiling difference: at (74,152) both sides drew the plane's top face and
still sampled different texels (107,74,48 device vs 127,94,68 pixels), so
post-fix diffs will still be non-zero and need measuring separately.

## Device tint chain fixed to the shader's 0..127 (2026-12-03)

`frag_pixel` in `sh2perl/runtime/fbdev.c` now opens with the shader's vcolor
bridge — `tr = tr * shade * 127 / 255000`, one integer truncation of
`tint/255 * shade/1000 * 127`, clamped to 0..127 — instead of a 0..255 tint
clamped at 255. `bash-o4/src/fb_frag.rs` (the Vulkan `blocks` fragment)
carries the same expression, and `src/fb_spv/blocks.frag.spv` was regenerated
from it with the drift gate (`SH2_FB_SPV_UPDATE=1`). The independent oracle
`tools/fbdev-frag.py` gained the same bridge, and `fbdev-test.c`'s scanline
check moved from 508 to 253 (the 0..255 chain's ceiling was 508; the 127
chain's is `127*255/128 = 253`).

Verified: `sh2perl/runtime/fbdev-test.sh` under cc — **125 checks, 0
failures**, including the device-vs-oracle fragment comparison (all 16 cases)
and the 112-case silhouette oracle; `cargo test --lib fb_frag` 8/8;
`cargo test --test fb_spv_regen` green. tcc is not installed on this box, so
the tcc half of the suite did not run.

### The 320x240 frame did not move, and why

`SIZES=320x240 MODES=frame tools/fb_pixels_parity.sh` gives **72911/76800 px
(94.94%), max 255, mean 43.97** — and a run built against the pre-fix
`fbdev.c` (`BASH_O4_FBDEV_DIR` pointed at `HEAD`) produces a **byte-identical
device frame** (sha256 `651dff5b…`). That is not a null result, it is a
coverage fact: instrumenting the runtime shows `frag_pixel` is **never
entered** for this case. `draw_cube` does run (first record texidx=8, r=255),
but the frame's only texture uploads are slots 21-26 (64x64 label/HUD
textures), so slot 8 is unused and every face takes `tri_shaded`'s flat
`(int)(cr*sh+0.5)` branch. `--first-frame` does not run the loading screen
that generates the block textures, so the textured branch is exercised only
by the fragment unit suite, not by the frame comparison.

(The recorded `320x240-frame` row in `frame-parity.tsv` — 72661, mean 49.36 —
predates the current reference frame: today's run reproduces 72911 with
either device source, so that delta is in the golden/script state, not in
`frag_pixel`.)

## Background planes: depth writes off (2026-12-03)

The face-order factor is now fixed in the device. `draw_cube` draws a wide
box (`fb_wide_box`) the way the game does with `gl.depthMask(0)` and the way
the bash painter does by keeping every wide-box face:

- **no back-face cull for wide boxes** — the game's background slabs have no
  culled rear face, and with depth writes off the face painted last is the
  visible one (`rb_face`: `if rbc_wide :; else return`);
- **no depth WRITES for wide boxes** (`FB_ZWRITE`, read by `tri_shaded`) —
  the fragment still tests, so a bg plane drawn after a cube still loses,
  but it leaves the buffer alone, so the plane's own faces do not reject
  each other and the top/bottom tie (equal x/z centroids ⇒ the stable
  far-to-near sort keeps index order) goes to the bottom face;
- **thin boxes skip their bottom face** (`sy < 0.1`, not wide: the grass
  patches), mirroring `rb_face`'s `if rbc_thin && fn == 1 return` — it sits
  below the floor's top and would otherwise paint over the dirt once the
  floor stops writing depth.

Measured with the pre-fix device built from `HEAD` (`BASH_O4_FBDEV_DIR`
override) against the same golden, 320x240 frame:

| measure | before | after |
| --- | --- | --- |
| rows 180-240, device/gold mean | 1.715 | **1.498** |
| rows 120-180, device/gold mean | 1.490 | **1.221** |
| whole frame, device/gold mean | 1.379 | **1.268** |
| (74,152) device | 255 | **128** (gold 125) |
| parity row | 72911, mean 43.97, max 255 | 72911, mean **25.09**, max **180** |

Instrumenting the device at (160,200) shows the ordering is now the
reference's: record 3 (the wide plane) paints face 0 (shade 1.000) → 255,
then face 1 (shade 0.500) → 128, both with depth writes off. A third draw
then paints over it — record 9, a GRASS patch (`o=2,0.5,1`, `s=1000x50`),
whose flat top face (shade 1000, texture slot 5 unloaded ⇒ white) is drawn
with depth writes on. That is why 12,255 pixels still read 255 over gold
dirt: it is the thin-box/grass path, not the background plane.

### What still differs in the 320x240 frame

- **Grass patches paint over the floor (device only).** 12,255 px where the
device is white (a grass top face, slot 5 not uploaded ⇒ flat white) and the
pixels path shows dirt: the near/guard-band clipping of a 1x1x0.05 quad that
surrounds the eye, plus the missing texture. Not addressed here.
- **The flat branch is still a 0..255 chain.** Where the pixels path runs the
  same 127 program against its white standby texel (ceiling 253), the device
  computes `(int)(cr*sh+0.5)` (ceiling 255): the 1.008x ceiling difference
  plus a different quantization point, measured 1.03-1.09 on walls and HUD
  (e.g. (280,120) gold 81,75,105 vs device 84,77,107). It is also why the
  corrected floor face lands on 128 where the reference has 125.

Distribution: 5.1% of pixels exact, 60% within max-channel 4, 30% above 20,
concentrated in rows 120-240 (the floor). Moving the flat branch onto the
same 127 program (texel 255) is the next measured step; the face-order rule
is the one after it.

## What this means for deletion

Nothing can be deleted on the claim that the two paths already agree. Taking the
bash frames literally as the reference, matching them means a 2–4× darker
textured floor and walls, which is a change to what the game draws, so the
oracle has to be settled before any removal: either the pixels path's frame is
the intended picture (and the device renderer is brought to it), or the pixels
path itself is wrong and must be fixed first. This table does not decide that;
it records the size of the disagreement.

Not covered by this harness: the menu (the first frame is taken after the
loop starts), sound, and CRT / corruption / minimap / label state — those are
compile-time constants in the game (`CRT_ON`, `CORRUPT_ON`, `MINIMAP_MODE`,
`MIME_LABELS`), not environment knobs, so they stay at their defaults.
There are also no committed oracle frames in the tree, so neither renderer can
be declared correct from this comparison alone.

Reproduce with:

```
cd bash-o4 && tools/fb_pixels_parity.sh        # GATE=1 to fail on a real diff
```

## Wide-box uv: perspective-correct, not screen-linear (2026-12-03)

Bisected at (74,152) on the background plane — the pixel an earlier section
flagged as "both sides drew the plane's top face and still sampled different
texels". The world-xz **formula** is the same on both sides: bash `rb_wuv`
gives `CUBE_P*sx/1000 + ox/1000` in milli-world, the device's `draw_cube` gives
`CUBE_P*sx/1e6 + ox` in world units — identical up to the 1000 scale. The
divergence is in how that corner uv is carried across the face:

- bash `rb_tri` stores `uv/w` and `1/w` per vertex (x `RBF_PCK`) and divides per
  pixel. Its own comment: *"the per-pixel u = (uv/w)/(1/w) is the GPU's
  perspective-correct interpolation, not a screen-linear lerp (which mistiled
  the floor)"*.
- the device's `tri_shaded` lerped the uv with the screen-space barycentrics
  (`iu = w0*u0 + w1*u1 + w2*u2`) — a screen-linear uv.

Measured at (74,152). `--first-frame` uploads no block texture, so neither
path reaches its fragment program there; the device was rebuilt from a scratch
copy of `fbdev.c` that seeds slot 8 (the game never uploads it) and logs the
triangle covering the pixel, and bash's value is its own integer chain
(milli barycentrics, `PU = uv/w*PCK`, `PW = 1/w*PCK`, `u = sum(u/w)/sum(1/w)`)
replayed from those same corners:

| face | screen-linear uv | bash | delta |
| --- | --- | --- | --- |
| top (shade 1000) | u 1.992366 v -17.876255 | u 1.998 v -17.568 | v -0.308 world = **-9.9 texels** @32 |
| bottom (shade 500) | u 1.992366 v -17.889630 | u 1.998 v -17.618 | v -0.272 world = **-8.7 texels** @32 |

Fix: `tri_shaded` divides its per-vertex `1/w` (`i0..i2`) out of the uv —
`u = sum(b*u*i)/sum(b*i)` — and leaves the shade screen-linear, which is what
bash does (`rbt_s` goes through the plain barycentrics). Same pixel after the
fix: u 1.998609 v -17.566319 (top), v -17.615958 (bottom) — 0.5/2.0 and
1.7/0.6 milli-units from bash's chain, i.e. 0.02-0.07 texel, pure integer
quantization.

GPU: `src/fb_frag.rs`'s blocks vertex/fragment dropped `noperspective` on
`vUv` (it existed only to match the old screen-linear device) and
`src/fb_spv/blocks.vert.spv` + `blocks.frag.spv` were regenerated with
`SH2_FB_SPV_UPDATE=1`; `vShade` stays `noperspective`. It cannot be run on this
host — compiled and drift-gated only.

Frame effect: none yet, and none measurable — with no block texture uploaded
the frame never enters the textured path, so the 320x240 frame is unchanged.
The correction is at the uv/texel level, measured above.

## The uv is pinned by a check now (2026-12-03)

The previous section's fix was unobservable by the suite: `fbdev-frag.py` is
handed `(u, v)` by the spec, so it checks what the fragment stage does with a
uv and never where the rasterizer got it, and the only end-to-end uv check
asked that two different uvs give two different colours — which the
screen-linear lerp satisfies. Reverting `tri_shaded` to the lerp kept all 125
checks green.

`fbdev-test.c` now has `t_wide_uv`: a 64x64 texture whose texels carry
`R = 4*iu`, `G = 4*iv`, `B = 255`, drawn on a wide box, and two probes read the
sampled texel back out of the frame (the blue plane undoes the shade multiply,
so the answer does not depend on which of the plane's two coincident faces won
the brief tie). The oracle is not a second barycentric mix — on a wide box the
uv **is** world x/z, so the perspective-correct answer is the point where the
ray through the pixel centre crosses the face's plane, computed from the
camera's own projection. Measured: (150,132) u 0.3662 v 4.3196 → texel
(23,20); (141,141) u 0.4150 v 2.5116 → texel (26,32); the device matches both.
Restoring the lerp lands in (23,28), (1,28), (28,32) — 3 of the 4 pins fail.

The first scene is kept wholly inside the guard band, because writing this
check found a second, separate deviation in the clip (fixed in the next
section): its crossing vertices carried the **screen-linear** lerp of `u` and
`v`. The check now has two more probes on a plane that overflows the viewport,
which is where that error lived.

## The guard-band clip carries the perspective pair (2026-12-03)

The crossing above was the same bug as the interpolation, one layer out: the
screen-space clip lerped `u` and `v` themselves, which are not affine in screen
space. A crossing at screen (-1,139.4) on the game's floor plane carried
`v = 8.687` where the plane's own point is `2.78`, and every triangle touching
that vertex inherited the error — measured at (100,140) as `v = 4.425` against
the ray-plane `2.634`, while (140,140) in the middle of the same face came out
exact and hid it. bash's `rb_face` lerps `RB_PU`/`RB_PV` (uv/w) and `RB_PW`
(1/w) along the crossing and `rb_tri` divides per pixel, so the clip does the
same here: `iw = lerp(1/w)`, `u_cross = lerp(u/w)/iw`, and the vertex keeps
the plain `u`/`v` the fragment stage already expects. (The near-plane clip
needed no change: uv is linear in *view* space along an edge, so that lerp was
already exact.) `iw == 0` is a point at infinity and falls back to the screen
lerp.

Measured on a 320x240 frame of one wide floor plane (8 x 11 units, top face at
y = 0), sampled through a 64x64 texel-index texture and compared against the
ray-plane uv per pixel, over the 13,988 pixels of the plane's top face:

| crossing | exact ray-plane texel | mean error where wrong |
| --- | --- | --- |
| screen-linear u/v | 7,803 (55.8%) | u 11.2, v 21.0 texels |
| perspective pair | 13,275 (94.9%) | u 0.7, v 20.2 texels |

The residual is texel-boundary rounding, not a gradient: rows 133 and 135 hold
481 of the 713 remaining pixels and the whole row moves by exactly one texel
(`v = 4.000` at row 133.5 is the boundary between texel 63 and texel 0). The
probes in `t_wide_uv` are the same measurement narrowed to two pixels: (100,140)
and (60,140) read texels (6,27) and (28,39) with the old crossing, (25,40) and
(21,40) with this one, against the ray-plane (25,40) and (21,40).

Frame effect: **none on the parity case, and that is not a null result**, it is
the same blind spot as the interpolation fix. `--first-frame` uploads no block
texture, so `tri_shaded` never enters its `blk` branch and no pixel ever reads a
uv — the crossing's uv has no consumer in that frame. Re-measured after the
fix, `SIZES="320x240" MODES="frame"`: 72,911/76,800 exact, max 180, mean
25.085951 — identical to before, as the code path predicts. The fix is visible
only once the parity case binds a texture (follow-up #1 of the earlier list).

## The parity frame carries a texture now — what the fixes are worth (2026-12-03)

Every frame-level number above was measured on a frame with no texture in it, so
the tint chain, the background-plane rules and the perspective uv were all dead
code there: `load_textures` has no caller on the headless path, `--first-frame`
never calls `fb_texture`, `T_tex` stays empty, `FB_TEX_ACTIVE` is 0, and
`draw_cube`/`tri_shaded` draw every face flat. The fixes could not show up, and
the flat frames that concealed the tint error measured 25.086 mean when the
textured ones measure 49.365 — the blind spot did not merely hide the fixes, it
halved the size of the bug.

The parity case now binds one block texture before the first present:
`TEX` (default `stone`) in `tools/fb_pixels_parity.sh` becomes
`MIMECROFT_PARITY_TEX`, which `MIMEcroft_fb.sh`'s `parity_bind_tex` loads through
the ordinary `load_tex` into its game slot (1 = stone, the floor) right after the
surface exists and before the menu/loop. Both paths get the same `fb_texture`
call and the same `RBTEX_*` tables, so the oracle stays the oracle. `TEX=""`
reproduces the old flat frames.

`SIZES="320x240" MODES="frame"`, `pct` = share of pixels that differ:

| frame | differ | pct | mean abs | max abs |
| --- | --- | --- | --- | --- |
| flat, with the fixes (the old case) | 72,911 | 94.94% | 25.086 | 180 |
| textured, **without** the fixes (`runtime/fbdev.c` at `ef51c190`) | 72,661 | 94.61% | 49.365 | 255 |
| textured, **with** the fixes (`475fd69c`) | 65,889 | 85.79% | 14.015 | 189 |

So in a frame that actually samples a texture, the three fixes together are
worth **6,772 fewer differing pixels (−8.8 pp), a mean absolute error of
49.365 → 14.015 (−71.6%), and a worst pixel of 255 → 189**.

Two checks that the comparison is the device's and nothing else's:

* the **oracle** (pixels-path PPM) is bit-identical between the two device
  builds — 0 of 76,800 pixels differ — so the delta cannot come from the bash
  side;
* the with-fixes run is deterministic: a second parity run rebuilt and re-ran it
  to a device frame that differs by 0 pixels from the first (65,889 / 189 /
  14.015299 both times).

The textured-without-fixes row is not new data, it is the 72,661 / 94.6107 / 255
/ 49.364852 row that has been sitting in `docs/frame-parity.tsv` all along: that
row had a texture available and this measurement reproduces it exactly, from a
case that now binds one deliberately.

What is *not* attributed: the 85.79% that still differ, and the split between the
three fixes. Isolating tint / background-plane / uv in-frame needs one
`cargo build` per subset (the device source is `include_str!`-ed into the
compiler, ~2.5 min each) plus a parity run; the per-check mutation proofs above
are the fine-grained evidence, this table is their combined frame worth.
