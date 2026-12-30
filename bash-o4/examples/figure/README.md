# figure — a low-poly bash character (walk / crawl / turn)

A blocky, angular figure in the spirit of the original Lara Croft: box
limbs, a wedge chest, a sharp triangular hair crest + ponytail, and feet
as triangular prisms. Everything is authored in `figure.sh` and
transpiled by `bash-O4`; the frames are drawn through the runtime's
`fb_tris` clipped-triangle primitive and dumped with `fb_dump_ppm`
(the headless fb0 path — **no window is opened**).

## Status — visualised vs planned

| part | state |
|---|---|
| deterministic pose builder (yaw + 25 joint angles) | **built + rendered** |
| walk / crawl / turn / walk-turn cycles | **built + rendered** |
| contact sheets for 5 phases of each cycle | **built + rendered** (`evidence/`) |
| records in the game's `fb_tris` format | **built** (`--records`) |
| hook into MIMEcroft's world pass | **designed, not wired** (no edit to `MIMEcroft_fb.sh`) |
| textures / GPU / in-game camera | **not attempted** (flat-shaded only) |

The only renderer exercised is the headless `fb_tris` + `fb_dump_ppm`
path. The MIMEcroft call site in §9 is a plan, not code that runs today.

## 1. Units, axes, camera

* **World units are milli** (1 world = 1000), the same convention as
  `MIMEcroft_fb.sh` (`rb_tv` / `rb_cube`). The figure is ~1.55 m to the
  crown, ~1.67 m to the hair spike.
* **Model axes**: `+X` right, `+Y` up, `+Z` forward (the chest/face side).
  A positive joint pitch about X swings a *downward* limb toward `+Z`;
  yaw about Y turns `+Z` toward `+X`; roll is about Z. Rotation composition
  is `Ry * Rx * Rz`.
* **Camera**: `(0, 820, +3600)` milli, looking toward `-Z`; `focal = 760`
  pixels, so a 1550 mm figure is ~326 px tall on a 340×460 cell. `--yaw`
  orbits the model about Y (`Ry(yaw)`), so yaw 0 is the front view.
* Screen coordinates in the `fb_tris` payload are **pixels × 1000** (the
  project's `SSC`), areas are `pixel-cross × SSC`, exactly what `rb_tri`
  hands to `fb_tris` in `MIMECROFT_DRAW=tris` mode.

## 2. Proportions and block breakdown

Ground is y = 0; the hip centre (root) sits at y = 900 (the legs attach
70 mm below it).

| part | block / primitive | local centre (mm) | half-extents (mm) |
|---|---|---|---|
| pelvis / shorts | box | (0, 0, 0) on hips | 150 × 70 × 90 |
| abdomen | box | (0, 70, 0) on spine | 115 × 80 × 80 |
| chest | box | (0, 100, 0) on chest | 170 × 100 × 95 |
| chest plates | 2 × 4 triangles (pyramids) | front of chest | — |
| neck | box | (0, 20, 0) | 45 × 25 × 45 |
| head | box | (0, 80, 0) | 85 × 85 × 95 |
| hair cap | box | (0, 125, -15) | 100 × 75 × 95 |
| fringe / side locks / ponytail / top spikes | 11 triangles | head frame | — |
| upper arm ×2 | box | (0, -120, 0) | 42 × 120 × 42 |
| forearm ×2 | box | (0, -110, 0) | 37 × 110 × 37 |
| hand ×2 | box | (0, -40, 0) | 32 × 42 × 35 |
| shoulder plates | 4 triangles | chest top corners | — |
| thigh ×2 | box | (0, -190, 0) | 57 × 190 × 65 |
| shin ×2 | box | (0, -180, 0) | 47 × 180 × 52 |
| boot cuff ×2 | box | (0, -320, 0) on shin | 52 × 40 × 57 |
| foot ×2 | triangular prism (5 faces) | ankle frame | heel z-60, toe z+200, y-90..+10, half-width 55 |

**Counts**

* 18 boxes × 12 triangles = **216**
* 21 explicit triangles (6 chest prism tris, 11 hair, 4 shoulder plates) = **21**
* 2 foot wedges × 8 triangles = **16**
* **253 triangles authored**; roughly 100–130 survive back-face culling
  in one view (e.g. walk phase 0 draws 124; the neutral pose draws 106).

**Palette** (0–255, then converted to `fb_tris` tint by `c*1000/255`):

| part | R,G,B |
|---|---|
| skin | 196, 150, 118 |
| hand (shadowed) | 176, 134, 104 |
| tank top | 62, 138, 146 |
| chest plate highlight | 70, 150, 158 |
| shorts / pelvis | 92, 80, 62 |
| abdomen | 108, 94, 74 |
| hair | 86, 52, 36 |
| boot | 62, 54, 46 |

Faces are flat-lit: `shade = 430 + 570*max(0, n·L)`, `L = (-330, 760, 560)`
normalised, so every face keeps at least 43 % of its tint.

## 3. Joint hierarchy and pivots

Frame ids used by `build_figure`; each pivot is in the parent's local
space.

```
0 hips (root)         T=(0, rootY+bob, rootZ)
                      R=Ry(bodyYaw+hipYaw)·Rx(hipPitch)·Rz(roll)
├─1 spine             pivot (0, 80,0)     rot (spinePitch, spineYaw, 0)
│  └─2 chest          pivot (0,150,0)     rot (0, spineYaw, 0)
│     ├─3 neck        pivot (0,200,0)     rot (headPitch*.35, headYaw*.35, 0)
│     │  └─4 head    pivot (0, 50,0)     rot (headPitch, headYaw, 0)
│     ├─5 shoulderL   pivot ( 185,150,0)  rot (shL, 0, 0)
│     │  └─6 elbowL   pivot (0,-240,0)    rot (-elL, 0, 0)
│     │     └─7 handL pivot (0,-220,0)
│     └─8 shoulderR   pivot (-185,150,0)  rot (shR, 0, 0)
│        └─9 elbowR   pivot (0,-240,0)    rot (-elR, 0, 0)
│           └─10 handR pivot (0,-220,0)
├─11 hipL             pivot ( 85,-70,0)   rot (hipL, hipYawL, 0)
│  └─12 kneeL         pivot (0,-380,0)    rot (-kneeL, 0, 0)
│     └─13 ankleL     pivot (0,-360,0)    rot (ankleL, footYawL, 0)
└─14 hipR             pivot (-85,-70,0)   rot (hipR, hipYawR, 0)
   └─15 kneeR         pivot (0,-380,0)    rot (-kneeR, 0, 0)
      └─16 ankleR     pivot (0,-360,0)    rot (ankleR, footYawR, 0)
```

Pose convention:

* `shL/shR` positive = arm forward; `elL/elR` are stored as *bend* and
  applied as `-el` (elbow folds back).
* `hipL/hipR` positive = thigh forward; `kneeL/kneeR` stored as bend and
  applied as `-knee`; `ankle` positive = toe up.
* **`spinePitch` is about the spine's `+Y` axis**, so positive leans the
  torso *backward*. The crawl uses `spinePitch = -80` (torso horizontal
  forward). Walk/turn use small negatives for a slight forward lean.
* `bodyYaw` is the turn; `footYaw*` counter-rotates a planted foot about
  its ankle to model a pivot.
* `bob` and `rootY` are milli; every other field is degrees.

## 4. Animation tables

Field order in every table row (25 values):

```
 0 hipL    1 kneeL   2 ankleL
 3 hipR    4 kneeR   5 ankleR
 6 shL     7 elL     8 shR     9 elR
10 bob    11 hipPitch 12 roll  13 hipYaw  14 spineYaw  15 spinePitch
16 headPitch 17 headYaw 18 rootY 19 rootZ
20 hipYawL 21 hipYawR 22 footYawL 23 footYawR 24 bodyYaw
```

### walk — 8 keys, 4 authored + mirror

Contact / down / pass / up for the left leg at phases 0, .125, .25, .375;
the right-leg half is the mirror (swap L/R limb fields, negate
`roll`, `hipYaw`, `spineYaw`, `headYaw`, and the leg yaws).

```
 25 6 -6   -22 12 8   -24 14 24 18    0 0 2 -5 5 -4   -2 0  900 0  0 0 0 0 0   contact L
 12 20 0   -30 28 14  -16 12 16 22  -30 0 3 -3 3 -5   -2 0  900 0  0 0 0 0 0   down L
 -4 8 4     6 52 -6    -4 10 4 16    -8 0 1 0 0 -4    -1 0  900 0  0 0 0 0 0   pass L
-16 6 10   20 34 -10   10 12 -10 14   6 0 -1 3 -3 -3  -1 0  900 0  0 0 0 0 0   up L
```

* contralateral arms (`shL` back when `hipL` is forward),
* hip bob: 0, −30, −8, +6 mm (down at the weight-bearing key),
* pelvis yaw ±5° and chest counter-yaw ∓5°,
* foot roll from the ankle pitch (−6 … +10°).

At 24 fps one cycle is 24 frames, so keys land at frames 0, 3, 6, 9,
12, 15, 18, 21 (the `--frames 5` sheet samples 0, .2, .4, .6, .8).

### crawl — 4 keys, 2 authored + mirror (diagonal gait)

Left hand reaches while the right knee comes forward; the second key is
the weight shift, then both are mirrored.

```
-45 55 -10  -38 62 -8   112 12 108 18   0 0 2 -3 3 -80  70 0  340 0  -5 -5 0 0 0   L reach
-52 45 -14  -30 72 -6   100 20 110 12  -18 0 3 -2 4 -82  72 0  340 0  -5 -5 0 0 0   shift
```

* low silhouette: hip root at 340 mm (vs 900 standing), spine −80…−82°
  (torso nearly horizontal), head +70…+72° to look ahead,
* hands reach the ground: shoulders ~432 mm, arm chain ~460 mm, `sh`
  108–112° relative to the pitched spine,
* knees under the hips (`hip −45/−38`, `knee 55/62`), shins trailing back,
  foot bottom within ~10 mm of the ground,
* pelvis/head bob from `bob` −18 mm and the spine-pitch change,
* arms swing reduced (the two phases differ by ~12° at the shoulder, vs
  ~48° in walk).

The default sheet yaw for crawl is **60°**; `--yaw 0` is the
camera-facing crawl (you see the top of the back and the head), which
foreshortens the limbs, so the evidence sheet uses the 3/4 view.

### turn — 5 keys, non-cyclic (0 → 90°)

```
 5 8 0    -5 18 5   -6 12 6 12    0 0 0  0  0 -4  -2 25  900 0  0 0   0   0  0
 8 10 0   -8 30 5   -6 14 6 14  -12 0 1  0 -8 -5  -3 22  900 0  0 0 -20   0 20
12 12 0   -2 22 5   -4 12 4 12  -18 0 2  0 -8 -4  -3 18  900 0  0 0 -15 -25 45
 5 15 0  -10 15 5   -2 10 2 10  -10 0 1  0 -4 -3  -2  8  900 0  0 0 -20 -20 70
 0 8 0    -2 10 3    4  8 -4 8   -10 0 0  0  0  0  -1  0  900 0  0 0   0   0 90
```

* `bodyYaw` ramps 0 → 90°, `headYaw` leads at +25° early and settles,
* `roll` −5…−6° leans into the turn,
* `footYawL/R` (−15…−25°) lag the body so the planted foot pivots instead
  of sliding; the lifted foot (knee 30°) catches up,
* the body settles at 90° with a small −10 mm bob.

### walkturn — walk limbs + turn yaw

`anim_walkturn` takes the walk pose for the limbs and torso, then
overrides `bodyYaw`, `footYawL/R` from the turn and averages `roll` and
`headYaw`. It is a walk that turns, not a per-angle average of two poses
(which is not a valid joint pose).

## 5. Interpolation and the record list

`PHASE_M = phase*1000`. For a cyclic table of `N` keys:
`t = floor(PHASE_M / (1000/N))`, `k2 = (t+1) mod N`, per-field linear
interpolation. The turn table is non-cyclic: `t = floor(PHASE_M/(1000/(N-1)))`
clamped. A mirrored key is generated once at start-up, never at runtime.

Each emitted triangle becomes one `fb_tris` line (28 fields):

```
x0 y0 s0 u0 v0 w0  x1 y1 s1 u1 v1 w1  x2 y2 s2 u2 v2 w2
area minx miny maxx maxy tr tg tb tex dam
```

with `x/y` = pixels×1000, `s` = shade 0…1000, `uvw` = `0 0 1000` (flat),
`area` = pixel cross×1000, `tr/tg/tb` = tint 0…1000, `tex = -1`, `dam = 0`.
`--records` prints exactly this list; it is the same list fed to
`fb_tris` for the PPM.

## 6. Build and run

From the workspace root:

```sh
bash-o4/target/release/bash-O4 -o /tmp/figure bash-o4/examples/figure/figure.sh
/tmp/figure --anim walk --frames 5 --out /tmp/figure-walk.ppm
/tmp/figure --anim crawl --frames 5 --out /tmp/figure-crawl.ppm
/tmp/figure --anim turn  --frames 5 --out /tmp/figure-turn.ppm
/tmp/figure --anim walkturn --frames 5 --out /tmp/figure-walkturn.ppm
/tmp/figure --pose 30 --out /tmp/figure-pose.ppm
/tmp/figure --anim walk --phase 0.375 --out /tmp/frame.ppm
/tmp/figure --anim walk --phase 0.125 --records | head
```

or simply run the demo, which builds, renders all four sheets, converts
to PNG when `pnmtopng` exists, and checks byte-identical repeat runs:

```sh
bash-o4/examples/figure/demo.sh
```

`demo.sh` uses `target/release/bash-O4` when present, else the debug
build; `--driver PATH` overrides it. No display, GPU or audio is needed.
Plain `bash figure.sh` will not work: `fb_open`/`fb_tris`/`fb_dump_ppm`
only exist in a transpiled binary.

## 7. Evidence

Generated by `demo.sh` into `evidence/` (PNG is a convenience conversion
of the PPM; the PPM is the actual `fb_dump_ppm` output):

| file | what |
|---|---|
| `walk.png`     | 5 phases: contact, down, pass, up, mirrored contact |
| `crawl.png`    | 5 phases at yaw 60: reach / shift / mirrored reach / shift |
| `turn.png`     | 5 authored keys: 0°, 20°, 45°, 70°, 90° body yaw |
| `walkturn.png` | 5 phases of walk limbs while `bodyYaw` ramps 0 → 72° |
| `poses.png`    | neutral pose at the default 3/4 view |
| `SHA256SUMS`   | hashes of the PPMs |

The five images differ as intended: the walk sheet alternates the
forward leg, the crawl sheet is a low horizontal silhouette with the
hands on the ground, the turn sheet rotates the whole figure (the
ponytail sweeps from hidden to a profile blade), and the walk-turn sheet
keeps the walking legs while the body rotates.

**Determinism**: `demo.sh` renders the walk sheet twice and `cmp`s them
(byte-identical). The bash source and the transpiled C binary also
produce byte-identical record lists for all four animations at the same
phase (`walk/crawl/turn/walkturn` all compared `bash==C` at phase 0.4).
There is no RNG anywhere in the renderer.

## 8. Mapping onto the game's primitives

* **This prototype**: one `fb_tris` payload per frame, one
  `fb_dump_ppm`. `fb_tris` is the same integer rasterizer `rb_tri` emits
  in `MIMECROFT_DRAW=tris`; the payload fields are its own.
* **In MIMEcroft's blocks/tris path**: the same triangle list can be
  appended to `tri_p` (`MIMECROFT_DRAW=tris`) or converted to
  `fb_blocks` cube records for the box parts (`MIMECROFT_DRAW=blocks`,
  `blk_p`). Boxes map 1:1 to `fb_world` cube records; the hair, chest
  plates, shoulder plates and feet stay triangles because `fb_world`
  only draws axis-aligned cubes.
* **In the `rb_*` painter**: `seg_box` corresponds to `rb_cube`, and
  `emit_tri_world` corresponds to the `rb_tri` / `rb_frag` pair; the
  camera is `rb_tv` + `rb_project` with the same milli units.

## 9. Hooking it into MIMEcroft (planned)

No edit to `MIMEcroft_fb.sh` was made. The intended call site is the
world pass, after the floor/world cubes are recorded and before the 2D
HUD spans, so the figure is occluded by world geometry and the HUD sits
on top:

```sh
# in the per-frame world pass (near the existing blk_p/tri_p flush):
draw_figure walk "$frame_phase"        # or crawl/turn/walkturn
```

A minimal adapter would:

1. `set_anim_pose "$anim" "$phase"` (the same `anim_walk` /
   `anim_crawl` / `anim_turn` / `anim_walkturn` functions),
2. `build_figure` with the game's camera (`rb_camera` / `rb_tv` /
   `rb_project`) instead of figure.sh's fixed camera,
3. append boxes to `blk_p` and triangles to `tri_p`, or call `rb_cube`
   and `rb_tri` directly.

The figure's `draw_figure` should be called once per visible actor; the
anim/phase pair is the only state, so several actors can reuse the same
tables. For a HUD portrait, call `build_figure` into a separate small
surface and `fb_dump_ppm`/blit it — the code already supports a
single-cell render (`--pose`/`--phase`).

## 10. Honest limitations

* Only flat shading; no textures, face, weapons or cloth. The "Lara"
  reading comes from the palette, proportions and the triangular hair.
* The crawl sheet is shown at yaw 60 for readability; at yaw 0 the body
  is nearly horizontal and the limbs foreshorten.
* The feet are one triangular prism each; there is no separate toe
  joint. Foot roll is faked with the ankle pitch.
* The walk-turn blend keeps the walk limbs and adds the turn yaw/lean;
  it does not solve foot sliding for an arbitrary turn radius.
* The transpiler's type inference is fragile around nested array
  indexing: `figure.sh` deliberately computes every array index into a
  plain scalar, and widens the triangle counter with
  `TC=1000; TC=$((TC-1000))` so it is not narrowed to `uint8_t`. Do not
  "simplify" those back into `arr[$((i+1))]` reads; that silently makes
  a read return 0.

## Gun, muzzle flash, shirt colour

- The right hand holds a pistol (grip + slide + muzzle collar, segment 10).
- `--flash` renders the muzzle flash decaying over the sheet: frame 0 full
  (60 mm radius), then 60 %, 20 %, gone. It is a world-space billboard at the
  muzzle: a yellow diamond plus a smaller white core, the same read as
  MIMEcroft's 2-D flash.
- Shirt/chest colour is configurable:
  `--shirt R,G,B`, `--team teal|red|blue|green|sand|purple`, or `SHIRT=R,G,B`.
  The chest prism uses a derived highlight (+8,+12,+12) so the default teal is
  unchanged. Shoulder plates use the same shirt colour.

  ```sh
  ./figure.sh --pose 30 --team red
  ./figure.sh --anim walk --frames 5 --flash --shirt 200,120,40
  ```
