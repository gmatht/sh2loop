# `-O4` driver changelog

Covers the whole `-O4` driver family — `bash-O4` and `python-O4` are two front
ends over one pipeline (`ShIR` → C via tcc, or → PTX via the CUDA candidacy),
sharing one flag surface (`bash-o4/src/flags.rs`) and one dispatch vehicle
(`bash_o4::cu_run`).

## Unreleased — the fb0 channel has a contract, and the compiler refuses what it cannot prove

### `fb_tris`: the world is a device triangle fill, and the 720p frame is 22x faster

The game's world is now handed to the device as CLIPPED triangles (the 28-field
record `rb_tri` already builds) and filled by `fb_tris` with the bash rasterizer's
own fragment rules in 64-bit integers — inclusive `>=0` edges at `x*1000+500`,
truncating divides, the 0..127 bridge, CRT -> crack -> corrupt -> vignette, and the
flat path's `v*255/128` with none of those passes. `MIMECROFT_DRAW=tris` selects it;
`pixels` stays the oracle. Registering the verb in `fb_sig` matters: without it the
call lowered to a shell-out site and drew nothing at all.

Measured at 1280x720, `--demo`: **593 ms/frame (pixels) -> 40 ms (tris) -> 27 ms**
with the fill split into row bands across the cores (a row belongs to exactly one
band and triangles keep payload order inside a band, so the pixels are identical by
construction). At 320x240 and 1280x720 the tris frame is the same bytes as the bash
pixels frame — 230400 and 2764800, no differing byte.

Two defects the parity hunt exposed, both fixed at the source:

- `analyze_string_lengths` (sh2perl) never walked `IrStmt::Case`, so a variable whose
  only visible write was a short literal in a clamp arm (`rbx_rv=255`) got a 4-byte
  buffer and every `${plane%% *}` write was silently truncated to three characters.
  The floor's texture read red 13 where the plane says 130.
- The device walked texture planes with `strtol` (every number in order) while the
  shell splits a plane on SPACES only — a token may contain a newline and only its
  leading integer counts, and an empty field is a zero token that consumes its space.
  `tex_tok` reproduces the shell's split, so both sides sample the same texel.

Gate: `== fb0 conformance: 220 pass, 9 FAIL, 0 SKIP ==` — the same nine pre-existing
frame diffs as before this change, none blessed.

`/dev/fb0` is now the whole device surface, so it gets a corpus instead of
ad-hoc probes: `tools/fb0_conformance/` runs **21 tiny programs** (clear,
`printf '%b'` and `%s` frames, every escape spelling through the lift, the
direct `fb_frame`/`fb_frame_b` call forms plus a two-write sequence, a
`\c`-terminated write, a packed palette frame through `%s`, a short frame,
span, blend, blocks cube, camera, geometry read, derived size, the read side
through `dd if=/dev/fb0`, the two ownership cases below, and one program
per damage class) against
**golden pixels** under `FBWIN=off` — fourteen of the programs additionally pin the
WHOLE capture to a committed raw-frame golden (`cases/NN-*.pixels`, compared
byte-for-byte, **14 frames**, with missing goldens/captures reported by
count) — then **10 refusal fixtures** and, for **all
ten of them**, the **non-C refusal**: perl, js, go, python and rust must each
FAIL the compile with the pinned `UNLIFTED WRITE` sentence (construct,
destination and reason clause, so the `printf -v` and argument-form wording is
pinned too) and write NO output — no `open("/dev/fb0")`, no shell-out
redirect — plus **the CLI verb vocabulary** (one case per real draw call, the
retired spellings refused, and `--check` naming the `fb_*` draw sites).
**229/229
pass**, the count now including both layers of the differential, the
tiling matrix and the treasure-placement pin below, and the ten raw-frame
goldens. The whole
corpus is one command — `bash bash-o4/tools/fb0_conformance/run.sh` — documented
in `tools/fb0_conformance/README.md`, with `run.sh escapes` for the
`%b` differential alone and `run.sh core` for everything that needs only the
binary (**229 checks**, the non-C refusal, the treasure-placement pin and
the CLI-vocabulary sections included). `cargo test --offline --test fb0_conformance` runs
that `core` section from the project's own test command, handing it
`$CARGO_BIN_EXE_bash-O4`, so a regression fails `cargo test` instead of
waiting for someone to run the script. The `%b` grammar is
pinned to **real bash** at BOTH layers, from the one command: the corpus's
`cases/escapes/matrix.txt` pushes **51** cases through the emitted
`printf '%b' '…' > /dev/fb0` lift and compares what the device holds with
what bash wrote (`escapeframe.py` applies only the pixel framing: B,G,R,X per
pixel, alpha forced opaque), and the SAME table is then diffed at the decoder
level by `runtime/tools/fbdev-frame-diff.sh` (**51 more checks**) — the device
does not carry a pixel's X byte, so that quarter of the decoded bytes is
invisible end-to-end and the raw bytes are where it is compared. The script
still walks its own **40-case** table when run on its own. Each case is padded to a whole pixel and
followed by a sentinel pixel, so neither "stopped at `\c` too early" nor
"kept decoding past `\c`" can hide in the sub-pixel tail the device drops.
The oracle is bash itself — no case is derived from reading the manual, and
the one out-of-grammar difference (`\u`/`\U`, which bash expands and
`fb_frame_b` does not claim) is stated in the matrix header rather than
silently skipped.

The two channels also have **one owner**. A frame written to `/dev/fb0` while
a world frame was outstanding used to be erased by the device readback landing
at present time, so `fb_blocks` and the frame write disagreed about the
surface. **The written frame wins**: it is the newest statement about the
surface, so any outstanding world work is flushed and collected first, then
the written bytes are painted over it, then presented. That rule is ONE NAMED
RUNTIME STEP, `fbdev.c fb_surface_claim`, not two calls spelled inline in
`frame_bytes`. It covers both shapes of outstanding - a submitted, pending
`fb_world` frame, and a `fb_blocks` site recorded into the open frame but not
yet submitted, whose draws would otherwise never be submitted at all and
would leak into the next frame's flush - and it REPORTS what it did:
`fb_precedence: resolved outstanding world work before the written frame
(recorded=0 submitted=1 readback=1)` on stderr, plus
`fb_surface_claim_resolved()`/`fb_surface_claim_readback()` for tests that
cannot read stderr. `readback=1` means the GPU really landed the frame;
`0` means a CPU replay stood in - still resolved, but not device evidence.
(The pending bit must be sampled BEFORE the flush: `_sh_gpu_flush` collects a
pending frame as its opening move, so reading it afterwards reported a
resolution as "nothing happened".) Refusing the mix was the alternative and
lost: it breaks programs that already write a frame into a live world and
buys no safety the collect does not already give.
`11-frame-beats-world` (submitted) and `12-frame-beats-recorded` (recorded)
pin it under `SH2_FB_GPU=1`, which a case asks for itself on a `# env:` line,
with a scene placed so the world covers the frame's first pixel, and assert
both halves so neither channel can drop out: the frame colour at (0,0) where
the world had drawn `cccccc`, and the landed world at (2,1). Remove the
flush/collect and `11` fails with `px 0 0 ...: is rgb cccccc` and `12` with
`px 2 1 ...: is rgb 000000`.

**Unlifted device writes are a compile error, not a doomed `fopen`.** A
write the pass cannot prove (a folded `echo`, `printf '%d'`, `cat`,
`xxd -r`, and now `printf -v` indirection, whose decoded bytes — including a
NUL — a C string cannot carry) stays in the IR; the C backend emits
`#error` naming the producer, and every other code target returns
`UNLIFTED WRITE (target …)` as its COMPILE ERROR before emitting a line
(`otranspilerl::render_kind`, so `--target perl/js/go/python/rust` all
refuse). The `printf -v` case is refused specifically (`${frame}`, "decoded
at run time"), not as a generic fold.

**The refusal names the source LOCATION.** Every sentence now begins
`file:line:` — the offending write's file and line in the shell source, from
the parser's per-statement `stmt_lines` markup plus the file the caller read
(the basename: `prog.sh:6:`, not the temp directory) — and the same location
is inside the C `#error`. The pins write `@FILE@` and the driver substitutes
the fixture's basename; the artifact cache keys on the basename too, because
the rendered C now depends on it. It is real plumbing, not "line 1": the fixtures put the write
off line 1 behind a harmless self-assignment the optimizer removes, so the
line survives a statement-index shift, and each pin names that fixture's own
line (5–9). A statement the parser genuinely has no line for says
`line unknown:` rather than guessing. The line survives the constant-echo
fold because a DEVICE redirect is no longer folded to `WriteFile` (the fold
kept the shape but lost the parser's line); `unlifted_stmt` names the folded
shape in the same sentence, so the `printf -v`/computed-text wording is
unchanged.

**The refusal sees the shapes a statement walk cannot.** `a && b`, `a || b`
and a `( … )` body keep their commands as `redirect` CALL EXPRESSIONS, not
`IrStmt::Redirect`, so they used to fall through to the run-time `system()`
that wrote `/dev/fb0` and failed there — a doomed write that compiled. They
are now scanned by expression (`fbdev_frame::scan_expr`, reached from every
statement that carries an expression) and refused with the same diagnostic,
once per side; `r5-andor` pins a `printf '%b' … > /dev/fb0 && cat … >
/dev/fb0` pair for C (both `#error`s, and the JIT must fail to build) and for
all five non-C backends (both pinned sentences). Still accepted, unchanged:
`printf '%s'/'%b' X > /dev/fb0` (lifted, pixels pinned by cases 01–10),
`WriteFile` and literal formats.

**Argument-form writes refuse too; the same syntax as a READ does not.**
`tee /dev/fb0`, `dd … of=/dev/fb0` and `cp`/`mv`/`install … /dev/fb0` write the
node through an OPERAND, so there is no redirect to lift and they used to
compile into the run-time attempt. They now yield the same diagnostic, keyed
by operand position: `tee`'s file operands, `dd`'s `of=`, the LAST operand of
`cp`/`mv`/`install`. The read position of the same commands is untouched —
`cat /dev/fb0` (lifted in-process), `dd if=/dev/fb0`, `xxd /dev/fb0` and
`cp /dev/fb0 out` all still compile — and `13-read-dd` runs a program with
`dd if=/dev/fb0` in it and pins the frame from the lifted read. `r6-tee`,
`r7-dd` and `r8-cp` pin the writes for C (both `#error` and the failing
build) and for all five non-C backends.

UNDECIDED, deliberately, and not guessed at: an operand whose device path is
not statically visible (`tee "$dev"`, `dd of=$dev`, `cp x "$dev"`) is not
refused — refusing every `dd` with a variable `of=` would refuse ordinary
files, and the compiler cannot see the path. Also undecided: `cp -t /dev/fb0`,
`install -t`, `rsync`'s destination, and any path assembled at run time.

**The written frame owns the surface.** When a `fb_blocks` payload is
submitted and a frame is written before present, the frame wins:
`fb_surface_claim` collects the pending world frame first, paints, lands it,
then presents. `tools/fb_damage_parity.sh` proves `pending=1, stray_px=0,
resolved=1, readback=1` and the printed report on the GPU leg; the CPU leg
must show `resolved=0` and NO report, because there is nothing pending there.
The symmetric order is pinned too, and was previously passing vacuously: the
world-last arm used ONE WIDE plane, a wide box takes the world-xz tiling path
(where the GPU fragment stage and the CPU painter disagree), so the parity
gate kept the CPU frame and the arm "passed" while proving only the CPU
fallback. The later world is now a FULL-COVERAGE COMPOSITION OF 216 NARROW
blocks (`sx=1.0 < FB_WIDE_X=1.1`, 12x18 at z=6): the gate accepts it exactly
(0 px, max_abs=0) and `readback=1` asserts the DEVICE landed it. Put the wide
plane back and the arm fails with `readback=0 — ... did not land through the
GPU read-back`; neuter `fb_surface_claim` and the pending arm fails with
`frame_wins=0, stray_px=53`. (A corpus program cannot observe
`fb_gpu_frame_pending`, so the driver is the one place the precedence is
asserted.)

**Damage states are deterministic, comparable and now agree**: `SH2_FB_DAMAGE=crt,
corrupt,crack=N,flash` drives CRT, corrupt, crack and flash hooks through
one seed, and `tools/fb_damage_parity.sh` compares CPU↔GPU at 64×48 for
**frames 1, 2 and 4 in every state** — `base`, `crt`, `corrupt`, `crack=2`,
`crack=40`, `flash` and all of them combined — at **tolerance 0** (max_delta
0, 0 differing px, 4/4 gate verdicts per state). Both remaining divergences
were fixed at their source, not recorded:

* the device's fragment stage drew every x-dependent rule (the corrupt
  hash, the vignette centre) at the **mirrored column**. The host renders
  into a 180°-rotated target and the read-back un-rotates it, but the stage
  un-flipped only the row, so `px` was `vw-1-surface_x` while the painter's
  was `surface_x`.
* `SH2_FB_DAMAGE=crack=N` reached only the painter (`draw_cube`); the device
  drew each record's own level, so `crack=2` differed on every texel the
  crack mix touches.

The level now comes from one rule, `fb_effective_damage`, which the painter
asks per record and `_sh_gpu_blocks` writes into the damage field of the
device's copy of the payload — so the text the device parses is the frame
the painter would draw, and the first frame is no longer the only one that
agrees. The four classes now also have **committed corpus fixtures and
goldens**: `cases/18-damage-crt` … `21-damage-flash` each force one state
(`SH2_FB_DAMAGE=crt|corrupt|crack=40|flash`) with the payload's own damage at
0, render **two frames** through `fb_world`, and capture the **second** — so
the golden is a damaged frame past the untouched base, compared
byte-for-byte against a committed CPU-rendered `.pixels`. The GPU run
reproduces all four captures exactly (972 covered pixels at 64x48: CRT dims
the scanline row, corrupt selects its (21,26) hash pixel, crack=40 mixes 968
of them, flash composites over the surface). Turning the state off makes the
same program's GPU frame differ from its golden, so the goldens cannot pass
as base-scene copies.

**One vocabulary for the fb0 draws — the three real calls, and nothing else.**
The draws a program can contain are `fb_blocks`, `fb_overlay` and
`fb_overlay_flash`, so those three ARE the vocabulary: `--emit-shader`
resolves each real name and emits the pair of a draw the program actually
names — `fb-overlay_flash` used to refuse because the shader family was
looked up by the flag's old spelling (`overlay_flash`), a name no program
can contain. That spelling is not aliased now: a `fb-`/bare spelling is
refused by name with the roster (see "One vocabulary: the compiler's draw
roster" below), because the tool must not advertise a vocabulary it does
not parse. An unknown id is refused with the vocabulary in the message
(`fb-frob` → "the fb0 draws are fb_blocks, fb_overlay and fb_overlay_flash";
any other id gets the same sentence after `unknown loop id`, which used to
name nothing), and no `/dev/fb0/<verb>` phrasing remains anywhere in the
tree. `--check` names the draws codegen actually emits — `DRAW fb_blocks
line=N` per site plus `FB_DRAWS=N`/`FB_DRAW_SITES=N`, counted from the
`fb_*` calls in the emitted C — and the old `_sh_gpu_*` split counting is
gone (the `GPU …`/`GPU_SITES=` lines above it are the C1..C4 lift-contract
analysis, not a split count). `tests/check.rs` pins all of it in cases that
fail under the old vocabulary: the overlay_flash emit case,
`unknown_verb_names_the_accepted_draws`,
`unknown_loop_id_also_names_the_draws`, and the `_sh_gpu_`-free assertion in
`check_reports_fb_draw_sites` (**14 tests pass**; the fb0 corpus total is
**197**).

**One vocabulary: the compiler's draw roster.** `--emit-shader`'s accepted
verbs are no longer a hand-maintained map: `gpu_lift::DRAW_CALLS` (the
roster the lift matches on, now also the roster its own effect scan and
site finder read) is the single source, and `fb_frag::draw_calls()`
re-exports it. The aliases are REMOVED, not aliased — `fb-blocks`,
`fb-overlay_flash`, `blocks` and `overlay_flash` name no call a program can
contain, so they are unknown ids now. An unknown verb gets ONE message that
names it and the roster; a real call the program does not draw still gets
its own "this program never draws `fb_overlay`" diagnostic. `--check`
derives its `DRAW <name> line=N` lines from the same roster. The corpus
section runs `--emit-shader` for each of the three calls, refuses the three
retired spellings with the one-line diagnostic (no output at all), and
asserts `--check` names all three draws with no `_sh_gpu_` anywhere in its
output (7 checks).

**One definition for the world-xz tiling rule — and a matrix that proves the
three consumers agree.** The rule: a box is WIDE iff its x extent in MILLI
world units is STRICTLY greater than `FB_WIDE_X` (at the threshold it is
narrow); a wide box (floor/ceiling plane) tiles its texture once per world
unit in x/z, a narrow one keeps the cube UV. It used to be written out three
times — the C macro, a Rust `FB_WIDE_X_MILLI` const emitted into GLSL, and a
hand-written `-gt` in the bash painter. Now `runtime/fbdev.h`'s
`#define FB_WIDE_X` is the only place the number appears, and both other
consumers DERIVE from it: `fb_frag.rs` parses the embedded header
(`devices::fb_wide_x_milli`, the const is gone) to emit
`const float WIDE_X = …;` and `sc.x > WIDE_X`, and
`tools/gen_cube_tables.py` generates `FB_WIDE_SX` plus the `rbc_is_wide()`
predicate from the same header into `src/sh/cube_tables.sh`, which
`rb-raster.sh` sources (the C backend can't execute `.`, so `MIMEcroft_fb.sh`
inlines the generated block — byte-for-byte, checked).
`tools/fb_wide_pin.sh` (the existing pin, not a new harness) now refuses a
fourth copy (a bare literal, a resurrected Rust const, a hand-written
comparison), checks the generated block is current, and then EVALUATES an
**11-size matrix** instead of comparing text: it compiles and calls the
device's `fb_wide_box`, reads the rule out of `--emit-shader blocks` and
evaluates it over the same `sc.x`, and sources the painter and calls
`rbc_is_wide`. The boundary sizes are DERIVED from `FB_WIDE_X` (just below,
exactly at — NARROW — and just above, non-square at each, plus square and
far-field cases), so moving the rule moves the test with it instead of
freezing today's number into the matrix. All three agree on all 11. Non-vacuity: flipping only the painter's
generated `-gt` to `-ge` makes the pin fail with
`FAIL sx=1100 sy=1100 … device=0 glsl=0 bash=1` (and the stale-generated and
MIMEcroft-desync checks); restoring the generated block is green. The
conformance corpus now runs the same matrix through
`tools/fb0_conformance/wide-size-matrix.sh` and counts each size as a check
(core and the default run are the same set: **197**).

**Read side.** `geom=$(cat /dev/fb0)` is the geometry question (`W H BPP`),
`cat /dev/fb0 > F` is `fb_capture(F)`, and a bare `cat /dev/fb0` captures to
stdout, so a program that writes frames no longer hardcodes its size.
**`fbdev-gpu-hexrun` is gone — renamed, and the old spelling refused.** The
pass was never GPU work: it recognises a program-defined run-builder and emits
the shared `RepeatStr` node (the C backend fills the row with one
`_sh_repeat_v`), so it kept a legitimate unique job and was RENAMED to
`fbdev-hexrun` rather than deleted or kept behind an alias. The retired
spelling is refused by name — `SH2_TRANSFORMS=fbdev-gpu-hexrun` prints
``sh2: `fbdev-gpu-hexrun` is retired; use `fbdev-hexrun` (the pass does not run
under the old name)`` and selects NOTHING (a list containing only retired names
enables nothing instead of falling back to ALL, `transform_applies` is false
for it, and the renderer hooks that read verdicts consult the same gate). It
appears in no verb list and no `--emit-shader` surface — those take
`fb_blocks`/`fb_overlay`/`fb_overlay_flash`, not transform names.
`tests/check.rs` proves it end to end on the tree's real CLI: the run-builder
witness is accepted under `fbdev-hexrun` with the
`fbdev-hexrun: unit repeated` fill IN the emitted C, and under
`fbdev-gpu-hexrun` the diagnostic above is printed and that fill is absent
(**check tests pass**; the fb0 corpus is **197**, all of them run from
`cargo test` by `tests/fb0_conformance.rs`). The stale
vocabulary sweep removed the last device-verb-node/verb-channel wording from live code
(`src/cache.rs`'s cache-key history, `shir_passes/gpu_lift/mod.rs`'s `Ext`-arm
note, `transforms/fbdev_frame.rs`'s refusal rationale); what remains is dated
history — this changelog, `PLAN.md`'s 2026-12-01 retirement entries,
`docs/PHASE2_GPU.md` and `oracles/fb0-cpu/{PHASE2-AUDIT,PHASE4-PLAN}.md` (each
carries a RETIRED/SUPERSEDED banner), and `sh2perl/docs/fm`'s Isabelle model of
the retired node, kept deliberately as the model of the deleted channel. "No
swapchain" in `fb_gpu.[ch]`, `fb_draw.rs` and `PRECONDITIONS.md` is a true
negative, not a leftover claim.

**No phantom present/readback API.** `fb_gpu.c`'s present-frame and
on-demand-readback entry points were stubs that returned 0 while their comments
promised a swapchain/no-readback path; the compare and texture-upload
scaffolding beside them belonged to the same family. So the runtime advertised a
present path it did not have, and the next analysis started at "wire up a
swapchain". All four are deleted,
together with the `present=`/`compare=` counters that could only ever print 0
and the `fb_gpu_active` comment that described a swapchain. What the code does
is narrower, and is now all the docs claim: the host renders the payload
offscreen, the frame is read back into the device surface
(`bash_o4_fb_gpu_readback_bgrx`, zero-copy when the sizes agree), and
`fb_present` shows it — `fb_gpu.c` never presents and there is no WSI anywhere.

## Unreleased — `--check` sees the canonical counter-while (MIMEcroft: 0 → 2 GLSL candidates)

`counted_while_forinit` merges the shell's canonical counter loop
(`i=0; while [ "$i" -lt N ]; do …; i=$((i+1)); done`) into one `ForInit`,
but the Vk candidacy only understood the `for ((…))` spelling of that same
node: `i=0` arrives as a `Str` (a shell assignment) rather than
`Arith(Num)`, the step as `Arith(Bin{+, Var(i), Num(1)})` rather than
`IncDec`/`+=`, and a `[ "$i" -lt 4 ]` test as a typed `BinOp` rather than
text. Every canonical while was vetoed `non-counted-init` — on
`MIMEcroft_fb.sh`, most of its 61 loops — no matter what its body did.

`candidacy::init_num` / `step_delta` / `cond_bounds` accept both spellings,
and a bound that is a runtime value now gets its own verdict
(`dynamic-bound`) instead of a shape complaint: a `VkLoopSpec` carries
static trips, so the bound is the blocker, not the loop's spelling.
Measured on `bash-o4/MIMEcroft_fb.sh` (7,595 lines, 157 functions), same
build, before → after:

- GLSL candidates **0 → 2** — `draw_hud_canvas/body[6]` (`dm_i` 0..12,
trips 12) and `start_level/body[8]` (`fl_i` 0..10, trips 10);
- the 59 remaining vetoes now name the real blocker: `dynamic-bound` 27,
`scalar-carry` 10, `non-counted-init` 6, `non-counted-cond` 4,
`unproven-width` 3, `body-nested-loop` 3, `body-call` 3, `body-branch` 3.

No `.sh` edit was needed: the game's loops were already in the shape the
frontend normalizes, and the checker was the part that could not read it.

## Unreleased — the fb0 HUD re-draws its static base every frame (parts of the HUD stopped disappearing after frame 1)

The simple framebuffer has no retained HUD layer: `render_frame` opens with
`rb_clear`, which wipes every pixel before the world is repainted, so the
static base — the SCORE/HP/ART/FPS/LIC labels, the instructions line, the
radar base and the gun — has to be re-emitted on every presented frame.
`draw_hud_canvas` still gated it on `hud_static_dirty` (the rule for a device
that keeps a persistent layer between swaps), so frame 1 was complete and
every later frame carried only the dynamic parts (digits, mime blips,
labels) — the "parts of the HUD disappearing" symptom.

Proof, same build and same frame cadence, only the gate restored: frames 2-4
of the gated build hash `ae92eced…`, while the fixed build's frames 1-4 all
hash `965f7b3d…` — the frame-1/oracle image, HUD intact. Cost: the rebuild is
13 ms/frame at 320x240 under `cc -O1` (hudb, 7% of the frame in the RAM
build). With the base now re-drawn every frame, `MINIMAP_MODE=0` also skips
the MAP_W*MAP_D radar scan it used to run and throw away (the default).

## Unreleased - the fb0 surface is configurable (DISPLAY ladder, `--view WxH`, `$FB0_GEOM`; default frame byte-identical)

The simple framebuffer was pinned to 320x240 while the WebGL build re-shaped
its canvas on demand, so every "same game, same moment" comparison was a
resample and every resolution question was a code edit. The port now resolves
its surface the way the browser does — **the canvas is the truth**:
`$FB0_GEOM=WxH` (the variable `--publish-fb0` sizes the node with) first, then
`--view WxH`, then the JS DISPLAY ladder (568x320 … 2560x1440), then the
measured default 320x240. The settings menu's DISPLAY row now really re-sizes:
`rb_resize` moves RFBW/RFBH, re-opens the row store and refreshes the fragment
view, so the rasterizer, the presented frame and the PPM header move together
instead of the row only relabelling the canvas.

Two hard ceilings are enforced rather than discovered: 1024 rows (the
`RFB_ROWS` store's capacity) and 4 digits per side (`disp_w`/`disp_h` are
5-byte strings on the C path). An impossible `$FB0_GEOM` is refused with a
message and the default is used — never half-adopted.

`rb_present`/`rb_dump_ppm` chunk by surface now: a fixed 16-row echo is
102 KB at 800 wide, past the ~100 KB redirect ceiling the runtime drops
silently while reporting success, so chunks stay ≤64 KB at any width.

Also: `tools/fbview.py --size WxH` (default `$FB0_GEOM`, else 320x240),
`play.sh --size WxH` sizes the temp frame file, the viewer and the game
together, and `src/sh/rb-raster.sh` carries the same `rb_resize`/chunking for
the standalone rasterizer.

The CLI now parses its flags in **any order** (`--view 800x600
--first-frame f.ppm` used to silently never exit, because each flag was
tested against `$1` only): one `shift` loop consumes the whole list, and
`shift` is the one positional mechanism the C path implements faithfully.
`$#` and an array built from positional params both mis-compile, so the loop
is bounded and stops on the first empty slot.

Default run unchanged: `--first-frame` at 320x240 is still md5
`965f7b3dad4cfd516ff637c8943681bc` / 230,415 B — byte-identical to the bash
oracle frame.

## Unreleased - arr-load-fwd reaches the row splice: the scalar copy disappears and the fused store writes its own cell (C; MIMEcroft first-frame -16.37% instructions vs both seams off; frame byte-exact vs bash)

The `arr-load-fwd` fold (a single-def element load `v=${T[$k]}`
folded into its later reads, so the scalar copy never materialises)
stopped three statements short of MIMEcroft's hottest site:
`rbp_row=${RFB_ROWS[$rbp_y]}` still materialised a copy, and the row
splice behind it (str-splice-fold's fused store) still rebuilt every
run through two `_sh_substr` temps, a join and `_sh_arr_set`
(realloc + xstrdup per pixel run). Three core defects kept the
forward from reaching it, found by instrumenting the span with the
new `SH2_ARR_LOAD_FWD_DEBUG=1` seam (candidate / kv / refuses / FOLD
trace):

- **`expr_refuses` never consulted `READ_ONLY_CALLS`.** `param` /
  `getVar` / `arrayIndex` fell to the catch-all refuse, so a span
  broke at the first sibling element read - exactly the idiom the
  module doc exists for (`gh=${RBHEX[$g]}` sits between the `bh` def
  and the `bh` read). The read-only call arm now answers those names
  first; a `cw` entry (a program definition shadowing the builtin)
  still wins the verdict.
- **The fwd loop consulted the refusal verdict inverted.**
  `stmt_inert` returns TRUE for "refuses" (its arms and doc always
  said so); the loop broke on `!stmt_inert`: it CROSSED refusals and
  STOPPED at provably inert statements, so every site that fired
  before did so by accident, over refusals. Renamed
  `stmt_refuses`; the loop now breaks on `writes_key || refuses`.
- **The folded read wore a spelling the node codec rejects.**
  `fold_expr` built `IrExpr::Index`, but StrSplice operands cross
  `shir_nodes::enc`, which maps `Index` to `Other` and fails decode
  (`unknown expr encoding`): the render crashed. The rewrite now
  emits `element_load()`: the def's own
  `Call { "arrayIndex", [Str(arr), key] }` lowering of `${arr[$k]}`.

C side (the only backend that fuses this store):

- `try_splice_arr_store` accepts the call spelling as `row_alias`
  (same verdict as `Index`), so the capacity-guarded store emits
  `if (_row == _slot)` and, when the splice rewrites the very cell
  it reads, skips the prefix memmove entirely;
- `ext_value_c` StrSplice value fallback normalises the call
  spelling onto the fresh-vbuf `Index` arm instead of TODO-ing `""`;
- the captured plain body validation pins the STORE shape (exactly
  one `_sh_arr_set({id}`, the final line; no `_sh_assoc_set`, no
  int-slot write) instead of rejecting every `{id}[` mention: the
  value setup legitimately READS the table now (the folded base),
  and a read is not routing;
- test-side `expr_reads` learns the call spellings, so the pins no
  longer read a folded `arrayIndex` as a possible read of the
  scalar.

Net effect on MIMEcroft: five scalar copies (`rbm_bh/gh/rh`,
`rbp_row`, `tbd_name`) no longer exist, `um_a`/`um_b` read their
int tables inline, and `rb_putrun` writes the row cell in place;
the normalized ON/OFF render diff is 55 lines (the rest of the
3.5 k-line delta is temp renumbering). This is generic shIR to shIR
(the pass is backend-neutral; every renderer consuming the folded
IR gets the copy-elimination) with one C-specific complement (the
in-place identity-guarded store arm).

Measured on `MIMEcroft_fb.sh --first-frame`, 7 interleaved runs per
arm under `perf stat -e instructions:u`, medians, one build: ON
2 378 033 773; arr-load-fwd seam alone (`SH2_NO_ARR_LOAD_FWD=1`)
2 615 170 880; both seams off (`SH2_NO_ARR_LOAD_FWD=1
SH2_NO_SPLICE=1`) 2 843 473 285: **-16.37% vs both seams off and
-9.07% vs the seam-alone arm** (spread <= 0.005%; absolute baselines
are not comparable with earlier entries - same caveat as the
RENDERER_REV 18 round: this is an ON-vs-OFF delta inside one build
of the current tree). Frame md5-identical bash == ON == OFF on a
LIVE bash-oracle rerun (`53d9cfa7`, 230 415 B), stdout identical
but for the `#stats` lines and one bash-only shell-error line.
Gates: `./fail` 563/563; `harness/c-gate-run.sh` with an
otranspilerl-cli wrapper 531/651 both arms with ZERO verdict
differences ON vs OFF; `transform_laws` green and all 9
`arr_load_fwd` unit tests pass; the 49 remaining `cargo test --lib`
failures reproduce at a HEAD baseline and under the seam-off run
(none sits in a file this round touches). New seam:
`SH2_ARR_LOAD_FWD_DEBUG=1`.

## Unreleased — direct string concat + the itoa conversion: value fill, fused accumulator append and num_temp stop round-tripping through snprintf (C; MIMEcroft first-frame −17.64% instructions, demo −15.4% per frame)

`RENDERER_REV` 17 → 18: three C-backend render arms, both gated
(`SH2_NO_CONCAT` / `SH2_NO_ITOA`, folded into `render_env_key` AND
cli.rs's opts key, so an arm-on render can never be served for an
arm-off one):

- **value-context fill (a)** — an all-text `Interpolate` in value
  context fills its vbuf by capture + per-part `strlen` + `memcpy`
  instead of the `snprintf` grow loop: no format parse, no second
  strlen per part.
- **fused self-append (b)** — the accumulator growth arm FUSES with
  its materialize: the segment's parts are captured once, the
  accumulator is sized from the summed part lengths, and the bytes are
  copied straight in (three copies + a format parse + a second strlen
  per append, gone). It refuses a seg part that MENTIONS the
  accumulator — its pointer must not survive the realloc, and only the
  materialize path evaluates parts before the grow — and both arms
  keep any fmt carrying a non-`%s` conversion.
- **`num_temp` itoa (c)** — the per-value `snprintf(_sN, "%lld", …)`
  becomes the hand-rolled `_sh_ll2s`, byte-identical for every
  `long long` including `LLONG_MIN`.

On MIMEcroft the itoa arm alone rewrites 221 int→text sites
(`_sh_ll2s` 221 / `snprintf(_s…)` 1 in the ON render vs 0 / 221 in
the OFF render).

Not a shared rewrite, and not shapeable into one: what these arms
delete is the cost of C's own `snprintf` round trip against a
`realloc`-ing `_sh_vbuf`. Rust's `String`, Perl's SV concat and
Java's `StringBuilder` never take that path, so there is no
shIR→shIR fact another backend could consume. The eligibility facts
(all-text value context; does the accumulator get re-mentioned) are
read at render time inside `c_backend` — no new node, no new shared
pass, and no other backend's output moves.

Measured on the workspace's `MIMEcroft_fb.sh` (both arms built by the
same driver link line, fb0 path): `--first-frame` 3.438 B → 2.831 B
instructions (**−17.64%**, 7 interleaved runs/arm, `perf stat -e
instructions:u`, median, spread ≈0.001%); `--demo` (6 runs/arm,
wall-paced) instructions per FRAME 140.1 M → 118.6 M (**−15.4%**,
median — demo totals track the wall-paced frame count, 151–166 OFF /
166–179 ON, so they are paired per-frame, never per-run). Absolute
baselines are not comparable with earlier entries: the shared
`sh2perl` submodule and the link line both moved after `RENDERER_REV`
17 was recorded, so this round's number is an ON-vs-OFF delta inside
one build of the current tree.

Frame byte-identical bash == ON == OFF on a LIVE bash-oracle rerun
(md5 `53d9cfa7`, 230,415 B); stdout identical but for the `#stats`
timing lines. Corpus gate `c-gate-repro` ON == OFF: **527/651 PASS in
both arms with byte-identical PASS / compile / stub / stdout / rc
lists**. `sh2perl` `cargo test --lib` 1788/46/5 and `bash-o4` 95/3
(23:38 snapshot): the 46 = the 43-red baseline + 3 that belong to the
submodule's concurrent store-bound/assoc work — two of them are tests
that exist only in its still-uncommitted `shir.rs` diff — and none
sit in a file this round touches; the 3 `bash-o4` reds are
`candidacy::tests::brace_range_loop_is_candidate`,
`candidacy::tests::veto_reasons_cover_doc_shapes` and
`cu_candidacy::seq_tests::collatz_is_seq_candidate`, and they reproduce
unchanged in the `master` worktree carrying none of this round's edits
(`src/candidacy.rs` is unmodified here and reads no `SH2_*` env).
New `sh2perl/tests/c_direct_cat.rs` 1/1 green.

## Unreleased — case-lowering first-char bucketing: the 256-arm hex decode stops scanning (C; MIMEcroft first-frame −1.86% instructions, demo −0.38% per workload)

case-lowering now re-groups a LONG all-exact dispatch chain into an
outer `strHasPrefix(subject, c)` dispatch — the shared primitive the
`lit*` arm already emits, rendered natively by every accepting backend
(C `strncmp`, rust `.starts_with`, perl's affix preamble, java
`startsWith`) — plus one inner chain per first-char bucket, clauses in
original order (first-match) and the original `*` else replicated
into every fall-through. Buckets are disjoint on the first char, so a
subject that enters its bucket and matches nothing there matched
nothing anywhere: the fall-through is exactly the flat chain's, at
every nesting level. Pure shIR (no new node, no backend arm) — every
code-generating backend that runs case-lowering gets it.

Refuse > guess (the chain stays flat): any clause that is not a pure
exact-literal clause (affix/glob condition, empty literal,
alternatives spanning first chars), fewer than 16 clauses, a worst
case that would not at least halve (`k + bmax > n/2` —
glyph_index's single-character alphabet qualifies for nothing and
stays flat), an else body over 8 statements (it clones per bucket),
or `SH2_NO_CASE_BUCKET=1` (folded into `render_env_key` AND cli.rs's
opts key, so the two arms can never share a cache entry).

On MIMEcroft exactly one chain qualifies: rb_h2d, the 256-arm
hex-pair decode behind rb_o_blend's three calls per blended pixel —
render delta +64 lines (the 16 guards), replacing up to 256
strcmp-arm evaluations + `_sh_rc` stores with 16 prefix guards plus
one ≤16-arm bucket (~128 avg → ~24 comparisons per lookup). The
full corpus never reaches the threshold: 651 SAME / 0 DIFF.

`RENDERER_REV` 16 → 17. Measured: `--first-frame` 3.279 B → 3.218 B
(**−1.86%**, median of 7 interleaved runs/arm, `perf stat -e
instructions:u`, spread ±0.001%); `--demo` (3 runs/arm,
wall-paced) workload-matched pairs 16.341 B → 16.277 B and
17.938 B → 17.872 B (**−0.39% / −0.37%** — demo totals are
deterministic per workload level, frame counts 127–136 wall-paced).
Frames byte-identical bash == ON == OFF (live bash oracle rerun, md5
`53d9cfa7`, 230,415 B); `c_gate_main` 599/45/7 BOTH arms with
byte-identical FAIL sets (45 lines); corpus render delta 651 SAME /
0 DIFF; `cargo test --lib` 1773/43/5 — the same 43-red baseline,
plus 5 new bucketing tests green.

## Unreleased — value_ll's split arm: int-position args stop round-tripping through snprintf+atoll (C; MIMEcroft first-frame −34.4% instructions, demo −39.3% per frame)

The lifted native call renders a proven-int position with `value_ll`,
whose fallback was `atoll(value_c(e))`: for the arg shape every
unquoted word actually has — `split(getVar("x"))`, 414 of MIMEcroft's
444 int-arg sites — that materialized the value as TEXT (a `static
char _sN[32]` + `snprintf("%lld", …)` per int-homed var) and parsed it
straight back with `atoll` at the call. `value_c`'s value-context
split arm already drops the split entirely (split only matters when
the word feeds a child shell, where the command-position arm
re-exports it to a fresh temp; and `atoll` stops at the first
word-break byte anyway), so `value_ll` now recurses through the
wrapper and returns the numeric value directly — byte-identical
semantics by construction (numstr's `split` arm is what proved the
position int in the first place; the two are one unit).

Deliberately **not** a shared shIR rewrite: the split marker is
semantic for the child-shell path and for the backends that really
split at runtime (rust/perl/java all render it), so only this
C-int-ABI conversion may ignore it — the C-specific arm the shared
analysis licenses. Program-wide, `snprintf(_sN)` 694 → 284 and
`atoll((char*)(_sN))` 210 → 4 (the four left are array-literal inits,
a different class); `SH2_DEBUG_VLL=1` prints whatever still reaches
the fallback.

`RENDERER_REV` 15 → 16. Measured (7 interleaved runs/arm, `perf stat
-e instructions:u`): `--first-frame` 4.741 B → 3.110 B (**−34.4%**,
spread <0.001%; cumulative **−57.5%** vs the pre-copy-closure build);
`--demo` (3 runs/arm, wall-paced ~10 s window) 262.9 M → 159.5 M
instructions per FRAME (**−39.3%**; cumulative **−66.3%**), 226–227
frames now fit where the arm-less build fit 182–196. Frame
byte-identical bash == ARM == no-ARM (230,415 B); stdout identical;
`c_gate_main` 599/45/7 BOTH arms with byte-identical FAIL sets; the
`cargo test --lib` red count moved 43 → 44 only because a concurrent
worker's `shir.rs` edit broke `positional_lift_tests::`
`lifted_call_status_and_return_signal_boundary` — verified failing
WITH and WITHOUT this arm (JS-lowering test; this change cannot
reach it).

## Unreleased — numstr copy-closure: copy/swap pass-throughs seed as Int, rb_tri's corners home to `long long` (C; MIMEcroft first-frame −35.2% instructions, demo −44.8% per frame)

The shared `shir_passes::numstr` seed grows in two phases: a grounded
least fixpoint, then an anchored coinduction whose candidates were vars
carrying at least one ANCHOR (an assign int-valued under the grounded
sets alone). A pure pass-through has no anchor of its own —
`rbt_t=$rbt_x1` in MIMEcroft's `rb_tri` is only ever copied from other
vars — and without `t` in the candidate set the anchored cycle around
it collapsed in the removal loop: x2's copy of the unseeded `t` failed
first, then x1's copy of x2 followed. Every rb_tri/rb_face corner
coordinate consequently stayed `char*`, paying `atoll` on each read,
`snprintf` on each write and a three-string swap chain per winding
flip, on every triangle of every frame.

Phase 2b admits any var whose every assign is int-valued while
GRANTING the candidates int, grown least-fixpoint-style FROM the
anchored set: a var only enters when its reads already resolve, so a
purely text cycle (`w=$x; x=$w` with no producer anywhere) never
enters round 1 — grounding still comes from the anchors — and the
existing removal loop re-validates every candidate afterwards, so
cupport that collapses still takes its dependents down with it. Pure
shIR-side change (the C ingest consumes the verdict); seeded vars
188 → 227, rbt_x1/x2/t/minx/maxx/s1 homed to `long long` (87 fewer
`atoll`, 31 fewer `snprintf` sites in the render), and env-blocked
text (`rbt_v`) is still refused.

`RENDERER_REV` 14 → 15. Measured (7 interleaved runs/arm,
`perf stat -e instructions:u`): `--first-frame` 7.315 B → 4.741 B
(**−35.2%**, run-to-run spread <0.001%); `--demo` (3 runs/arm,
wall-paced ~10 s window) 473.6 M → 261.5 M instructions per FRAME
(**−44.8%**), 67–74 → 51–53 ms/frame, 152 → 196 frames per window.
Frames byte-identical bash == ON == OFF (230,415 B); stdout ON == OFF
exactly, ON == bash modulo one pre-existing bash-only `mlabel`
stderr line (present in OFF too — not this change); `c_gate_main`
599/45/7 BOTH arms with byte-identical FAIL sets; `cargo test --lib`
43 reds = exact baseline (established by stripping the hunk and
re-running: 43 both ways). No new env switch: `PIPELINE_REV` already
separates the arms, and the A/B above was a source strip.

## Unreleased — str-splice-fold: one node + one in-place store for the rasterizer's row splice (C; MIMEcroft first-frame −6.9% instructions)

`rb_putrun`'s per-pixel row rebuild `${rbp_row:0:$o}$rb_run${rbp_row:$k}`
used to render as 2 substring temps + an snprintf join + an array-store
copy — four passes over a 2560-byte framebuffer row per run. The new
shared shIR transform **str-splice-fold** (target-gated to C; the PLAN §11
offer) folds it to a single `StrSplice` node whose meaning is exactly the
concat it replaced, and the C backend's capacity-guarded fused element
store writes the result straight into the destination slot's own buffer
when it fits (strnlen capacity check, three memmoves); the `else` branch
is the old path verbatim, and value-position sites reconstruct the
original Interpolate byte-for-byte from the node's fields.

The fold's node also had to join `chop_operands`' whitelist: the three
lift/bare-call scanners (`lift_scan_expr`, `scan_void_uses`, `walk_expr`)
refuse **program-wide** on an unknown Ext tag (`bad` voids the whole lift
map), so a single splice store somewhere silently pushed all 130 lifted
MIMEcroft functions back onto the argv transport (+36% instructions —
the first A/B measured that integration bug, not the fold). Whitelisted
(`FieldStripEnd` precedent — same failure class already documented
there) and pinned by `str_splice_node_keeps_void_lift`.

`SH2_NO_SPLICE=1` disables the fold and the fused store (it is in
`render_env_key`, so both arms key the artifact cache separately);
`RENDERER_REV` 13 → 14. Measured, 5 interleaved runs per arm (median):
`--first-frame` instructions 4.035 B → 3.758 B (**−6.9%**); after
temp-renumbering is normalized the rendered C differs only at the fused
site, and frames are byte-identical ON/OFF vs the bash oracle.

## Unreleased — fb0 runtime hot paths: fract fast path, divide inlines, present-hoist (bit-exact; demo −2.5…−3.6% instructions)

A fresh symbolized profile of the CURRENT pipeline (60 s `--demo`, cc
-O0 -g, setarch -R + offline addr2line — 4,747 in-binary samples) shows
the shape has moved: **the `rb_*` software rasterizer is no longer in the
rendered C at all** (0 references; the work now lives in the fb0 device
runtime), the transpiled program itself is ≈1% of CPU, and the runtime
is everything:

| symbol | share | where |
|---|---|---|
| `tri_shaded` | 51.3% | `runtime/fbdev.c` |
| `frag_sample` | 14.9% | `runtime/fbdev.c` |
| `fbwin_present` | 8.4% | `runtime/fbwin.c` (WSLg window) |
| `frag_pixel` | 8.3% | `runtime/fbdev.c` |
| `s_div1000`+`s_div_nonneg` | 8.7% | `runtime/fbdev.c` |
| `_sh_sset` | 0.2% | rendered C (was 16.8% under the old shape) |

`tri_shaded` is at its documented ceiling (the hoists and tri_covers
inlining are already in; the incremental edge walk and the `area`
divides are deliberately NOT done — the silhouette oracle exists to
catch their 1-ulp flips), so this round takes the three sites that still
pay per-pixel call/branch/reload costs on an unoptimized build. All
three are **bit-exact by construction** — each inline is the helper's
own body with the same operands in the same order, each hoist only
removes re-reads of values that cannot change mid-frame:

- **`frag_sample` `[0,1)` fast path** (`fbdev.c`): for u,v in [0,1)
  (the barycentric uv of an interior texel) the fract fixup is
  `x - (double)(long)x == x - 0.0` with the sign branch never firing,
  so skipping it computes the very same `iu/iv`; anything outside
  [0,1) takes the original path unchanged.
- **`s_div1000`/`s_div_nonneg` inlined into their hot callers**
  (`frag_pixel`, `frag_vignette`): byte-for-byte the helpers' guard,
  multiply-shift and fallback, with the argument bound to a temp once —
  exactly what the call bound it to. The helpers stay as reference
  forms (`s_div1000` gets the `__attribute__((unused))` block
  `put_px`/`tri_covers` already carry; `s_div_nonneg`/`s_div100` keep
  their remaining live callers).
- **`fbwin_present` loop-invariant hoist** (`fbwin.c`): `X_rsh/X_gsh/
  X_bsh`, `X_msb` and `bps` belong to the XImage created at open and
  cannot change mid-frame, but the old form re-loaded all three shifts
  and re-tested both flags per pixel; the loop is now the four fixed
  shapes (the byte-order bug history comment moved with the bps==4
  pair it documents).

Measured (16 counterbalanced, CPU-pinned `perf stat` pairs of the
100-frame demo, same rendered program, only the runtime sources
differing): **instructions 5.104 → 4.971 G (−2.5% paired mean; −3.0…
−3.6% within each gameplay band, lower in 6/8 pairs), task-clock −6.1%
paired mean / −2.7% median, lower in 7/8 pairs.** The two-band
instruction clusters (≈5.25/4.85 G old vs ≈5.06/4.71 G new) are demo
play-path variance present on both sides; wall/user time remains
unmeasurable on this shared box (the established caveat — one −531 ms
outlier pair drags the task-clock mean, hence the median).

Oracles:

- `sh2perl/runtime/fbdev-test.sh`: **all green — 48 checks, 0 failures;
  silhouette oracle 112 cases, 0 px outside the hull; coverage 0 differ**
  (the bit-exactness net these changes exist to respect), re-run on the
  FINAL source after every edit above.
- Demo stdout: `== Quit at level 1. Score 0 … == | frames=100`
  identical old vs new runtime, both arms.
- `harness/c_gate_main.sh`: **584 PASS / 59 FAIL / 7 SKIP** on a tree
  under concurrent core-workstream edit (a second run with a binary
  rebuilt 20 min later gave the identical 584/59/7 while `src/` kept
  changing). The gate links only `-lgmp -lm` + the uu runtime — it
  **compiles and links no file this round changed** (fbdev/fbwin are not
  in it; `c_backend.rs` carries zero markers of the reverted experiment,
  byte-level), and the fail class is a heap bug in the current core
  render (`free(): invalid pointer`, rc 134, in a generated program —
  e.g. `051_primes`), i.e. shIR/render domain, not this change. Last
  documented baseline for that gate is 641/4/7 (the store_ref round);
  the delta belongs to the in-flight workstream (a 67 KB
  `transforms/copy_propagation.rs` landed mid-session) and is reported
  here rather than claimed as green. `harness/c-gate-repro.sh` with a
  same-session `c_backend` build: 637/650 (3 stdout + 3 rc, all in the
  parse-heavy 062/063/064 family), 0 stub/sa/compile/render-crash.
- `fbwin-test.sh` is **blocked on this box** (environment, not the
  change): its oracle harness needs `X11/Xlib.h`, which is not
  installed; `fbwin.c` itself compiles clean under `cc -Wall -Wextra`.
- The `_sh_sset` byte-loop scan experiment (`_sh_slen`/`_sh_snlen`
  replacing the libc scan in the fast path) was built, A/B'd and
  **reverted**: instructions came out a wash (−0.1%) and user time
  +3.7% (6/8 pairs slower) — glibc's IFUNC strnlen already answers the
  short-string case well enough that a byte loop trades PLT dispatch
  for scan bytes. `c_backend.rs` is back to the exact strnlen-capped
  emission, verified byte-identical against a `SH2_NO_SSETSCAN=1`
  render of the same core (diff = only the 12 lines of then-unused
  helper defs).

Open lever, deliberately NOT taken: compiling the whole program with
`gcc -O2 -fno-strict-aliasing` (instead of tcc / the -O0 fallback)
measures **−13.1% instructions, −5.9% task-clock** on the same demo —
bigger than this round, but it changes every gate's compile latency and
needs the corpus green under it first; `compile_exe` currently passes no
`-O` to either toolchain, so the mechanism would be a `BASH_O4_CFLAGS`
passthrough (opt-in) before any default changes.
## Unreleased — string `case` patterns compare by CONTENT in C: MIMEcroft demo 62.8s → 12.1s (5.2×)

- **C string Eq/Ne renders as a real strcmp** (c_backend `expr()` BinOp
  arm): the shared case lowering's `exact_cond` builds
  `BinOp{Ne}(subject, Str)` for an exact `case` pattern, and the C
  backend rendered that pair as **C pointer equality** — operands never
  alias, so `!=` was vacuously TRUE and `==` vacuously FALSE. On
  MIMEcroft, `case $lso_name in jpeg|png|octet|text)` never matched
  native (the binary kept 32px where bash picks 64), the texture-cache
  keys could never hit, and FOUR child-bash texture generators re-ran
  every single run — 87.9% of demo CPU in child bash (prof samples +
  ps child sampling). Fixed in the C backend only (rust/perl/python
  `!=` are content compares by language semantics) and conservatively:
  both operands must be certainly-text shapes (`str_cmp_valued`:
  Str/Interpolate/Capture/non-numeric Var/`getVar`/ternary of those) or
  the old numeric path stands; nocasematch still folds to
  `fnmatch(..., FNM_CASEFOLD)`. Only patterns WITHOUT glob
  metacharacters take the strcmp path — `case $x in \*)` keeps the
  backend's own fnmatch case render, where a literal star is right.
- **NULL-safety (RENDERER_REV 13 → 14)**: a string-homed global read
  before its first assignment is a NULL `char*`, and `strcmp(NULL, s)`
  segfaulted at startup (observed: AVX strcmp, rdi=0, frame `main`) —
  the pointer compare it replaced was NULL-safe only by accident.
  Both operands now pass through the `_sh_sc` helper (returns
  `x ? x : ""`; same rationale as `_sh_env` — one evaluation and the C
  static analyzer sees a non-NULL return); string literals stay bare.
  The rev bump re-renders every cached artifact whose C changed.
- **Measured** (same session, same box, A/B pair `mime-off` vs
  `mime-on`, `--demo`): off `wall=62.77 user=54.40` → on
  `wall=12.06 user=5.40` — **5.2× wall, 10× user CPU**; the ~49s of
  eliminated user CPU is exactly the four child-bash texture
  generators no longer re-running (native case match → cache hit).
  Game output byte-identical apart from the `#stats` timing lines.
- Regression test:
  `pipeline::tests::string_case_pattern_compares_by_content_not_pointer`
  (full-pipeline render of `case $x in "jpeg")` must emit strcmp, not
  a pointer compare). First render of the fix segfaulted because the
  operands were raw `self.expr()` renders (unguarded global reads) —
  hence `_sh_sc`.

## Unreleased — byte-reproducible renders + the driver-fed absorb table

- **Deterministic teardown frees** (c_backend): `var_lifetimes` was a
  `HashMap` that both free-emission sites (function exits, main's
  teardown) clone and iterate, so `HashMap::RandomState` ordering made
  the trailing `free(...)` lines flip between IDENTICAL renders — two
  `--emit-c` runs of `MIMEcroft_fb.sh` differed *only* in teardown free
  order (measured, then fixed). It is now a `BTreeMap`: generated C is
  byte-reproducible run over run, which every A/B methodology and the
  artifact cache's trust depend on (a per-run permutation of the same
  lines was semantically neutral — distinct live allocations commute —
  but it made byte-diff A/B impossible to read).
- **Driver-fed absorb table** (bash-o4 `pipeline::feed_absorb_table`,
  called from `cli.rs` before `artifact_key` so the feed keys the
  render): statically-named commands from every exec/capture site are
  collected on the A1 the compile already holds (no re-parse; function
  BODIES are walked — most of a real script's commands live there —
  and script-defined function names are SUBTRACTED, since bash resolves
  a def before any same-named external and `--ensure` must never be
  asked to grow the `.so` for `draw_text`-style names). Candidates are
  bounded by the built helper's availability stamp
  (`runtime/lib/uu-ffi.features`): `build_uu_ffi.sh --ensure <names>`
  grows the helper only when the request exceeds the stamp (cached
  no-op otherwise), and the driver re-reads the STAMP afterwards —
  never the command's stdout, which on a real grow is the cargo build
  log. The extras (stamp − `c_backend::UU_BUILTIN_CMDS`) are published
  as `SH2_ABSORB_CMDS`; the renderer UNIONS them onto its always-on
  builtin set, so an empty feed renders byte-for-byte the same and a
  discovery miss can only fail to widen. `SH2_NO_ABSORB=1` kills both
  sides; both vars are keyed in `render_env_key`. On MIMEcroft the
  feed is empty BY DESIGN: its only stamp-covered static commands
  (`cat`×6, `wc`×2, `date`×1) are already in the builtin set, and
  growth beyond the stamp is refused while the uu-ffi crate source is
  absent (availability is never guessed — an uncompiled util is rc 127
  at runtime). Unit test:
  `absorb_candidates_cover_function_bodies_and_exclude_defs`.
- **`render_env_key` superset capture**: every remaining env var the
  render path reads is now folded into the render cache key (the
  `SH2_ASSUME_*` gates, `SH2_NO_SCANFIX`/`NO_SPLIT_FOLD`/
  `NO_ARRAY_MIGRATE`/`NO_INT_ELEM`, `SH2_LIST_VEC`, `SH2_DUAL_LOOPS`,
  `SH2_BC_NATIVE`, `SH2_ARGV0`, `SH2_LIBRARY`, profile inputs, and the
  diagnostic gates) — same policy as `parse_key`'s doc: an extra input
  only costs a miss, a missing one risks a stale HIT (the failure
  class that has bitten this driver twice). Consequence: one-time
  invalidation of all cached renders. `SH2_NO_SCANFIX` in particular
  was render-time but unkeyed — a scanfix-off render could be served
  from a scanfix-on entry.
- Verification: `harness/c_gate_main.sh` **624 PASS / 19 FAIL / 7 SKIP**
  — the 19 all in the pre-existing `cc`/`stub` buckets (free ORDER
  cannot affect compile or stub stages; zero stdout/rc/timeout fails);
  `cargo test --lib cache::` 8/8, `pipeline` 4/4.

## Unreleased — `_sh_sset` strnlen fit test + single-scan strip helpers: −13.8% total string-scan bytes on the MIMEcroft demo

Caller-attributed byte sampling (`dladdr` on every 64th `strlen`, bytes
weighted by the sample rate) put the demo's main-process `strlen` at
29.9 GB over 42.2M calls, and named where it goes: `_sh_sset`'s reuse
test walked the whole old buffer on every store (15.1 GB / 52%, 431 B
avg) and `_sh_strippre`/`_sh_stripsuf` rescanned the copy they had just
made (7.8 GB / 27%, ~10 KB strings).

- **`_sh_sset` fit test is strnlen-capped** (c_backend): the verdict
  `strlen(old)+1 >= n` needs only that the first n−1 bytes hold no NUL,
  so `strnlen(old, n-1) == n-1` gives the identical decision while the
  scan stops at `n-1 = strlen(src)` instead of walking the whole old
  buffer — O(min(old,src)) per store, never more work than before.
- **Strip helpers scan once** (c_backend): `n` comes from `strlen(s)`
  before the copy; the old form called `strlen(sc.p)` on the just-made
  copy — a second full scan of a ~10 KB string.
- `SH2_NO_SCANFIX=1` restores both legacy forms.

Measured on `MIMEcroft_fb.sh --demo`, same-binary A/B whose generated C
diff is exactly these edits: **total string scanning (strlen+strnlen)
29.03 GB → 25.04 GB (−13.8%)** in the main process. The strlen-only
figure is 29.94 → 17.74 GB (−40.7%, calls 42.2M → 26.8M) — but 8.20 GB
of that *moves into* `strnlen` (the fit test scans min(old,src), and
same-size reassigns dominate), so −13.8% is the honest headline, not
−40.7%. `perf stat`: **295.24B → 291.21B instructions (−1.4%), cycles
−6.5%, cache-misses −20% (IPC 1.72 → 1.82)**. Wall/user time is *not*
measurable on this box — load swings 7–19 between runs across parallel
workers and the demo is memory-bandwidth bound, which is also why the
earlier `memset`-tail experiment (normalize-on-realloc in `_sh_grow`)
was **reverted**: the byte A/B falsified it (identical scan bytes both
sides — `strlen` stops at the string's own terminator and never reads
the normalized tail), so the C was restored to the original body
rather than shipped as a no-op.

- `harness/c_gate_main.sh`: **628 PASS / 19 FAIL / 7 SKIP — the exact
  pre-change fail set (same 19 files)**.
- Demo stdout: byte-identical to baseline (only the `#stats:` timing
  lines differ, on both sides run-to-run).

## Unreleased — `store_ref` decl guard + `fb_size()`: the MIMEcroft build is green again

Two blockers stood between the renderer and a runnable MIMEcroft demo — one
a declaration guard that fired at the wrong set, one a runtime primitive
that had never been written:

- **`store_ref` became the decl-aware choke point (`has_c_decl`).** `store`
collects READ mentions (`collect_store_expr` inserts plain `Var` names), so
an env-only var — the game's `sm_size_old`, written by the child bash and
read only in the texture-cache replay tests — sits in `store` with nothing
hoisted for it, and every read rendered `atoll((sm_size_old ?
sm_size_old : ""))`: an undeclared ident that fails tcc *and* cc and takes
the whole program down. The first attempt at the guard keyed on
`var_types || top_vars || inventory_vars` — but `collect_vars_full` skips
function bodies (`_ => {}`) and for-loop counters (`for_vars`), so it
over-fired on **249 reads** of perfectly declared fn-local vars, and
`start_level`'s loops then waited on `_sh_env("")` forever (the demo hung
to its timeout). The predicate is now `has_c_decl` = typed verdict /
file-scope walk / **`hoist_vars`** (pass-1 `collect_assigned_vars` over
the whole program — exactly the set the file-scope and fn-local hoists
declare), consulted at `store_ref` itself (every bare-ident read site
funnels through its null-guard arm), `store_read`, the expr `Var` arm and
the test-word expander; `store_read`'s `_sh_env` fallbacks also set
`need_sh`, without which the helper block they live in is trimmed and the
program fails to link. `_sh_env` reads on MIMEcroft: **249 → 17**,
byte-for-name the pre-regression set (the `sm_*_old` quartet, FB_DUMP/
FBWIN, the array-element shapes). `RENDERER_REV` 8→9.
- **`fb_size()` implemented in `runtime/fbdev.c`/`.h`** — the missing half
of the Oct-9 capture lift (`5e7774b7b`, “capture fb_size() so the DISPLAY
row's read-back works”): the entry made renders *call* `fb_size()` while no
translation unit ever defined it (absent from `runtime/` history
throughout), so once `sm_size_old` compiled the demo died at link
(`undefined symbol 'fb_size'`). Contract per the game's own comments:
`"WxH"` of the open surface, `"-1"` before the first successful
`fb_open` (S_opened only rises on success); static buffer, the lifetime
the capture helper strdups.

Verified:

- `MIMEcroft_fb.sh --demo`: rc=0, GAME DONE, **290 frames / 10.0 s
  (34 ms/frame)**, zero compiler diagnostics, `fb0: native framebuffer
  800x600` (the read-back line that used to resolve empty), and no
  `regenerating textures…` — the replay tests hit, i.e. `_sh_env` reads
  exactly what the child exported (the rev-7 perf win, preserved).
- `harness/c_gate_main.sh`: **641 PASS / 4 FAIL / 7 SKIP — the exact
documented baseline**, the 4 the same pre-existing files (063_07 cc,
parse-bracket-unexpected cc, two frontend stubs).
- `cargo test --lib`: 1370 passed / 10 failed; `c_backend::` **158/9 vs
  143/10 at committed HEAD** (run in the `backends/core` worktree as a
  clean baseline): same 9-failure set — the documented pre-existing
  lift/rc/GMP/int-homing reds, none touching this change — plus one
  baseline failure (`p1_strdup_checked_at_call_sites`) now passing.

## Unreleased — c_backend native operand lift: −43% snprintf / −21% atoll on the MIMEcroft demo

Three render-time lifts in `sh2perl/src/c_backend.rs`, each value-preserving
by construction (`atoll(num_temp(x)) == x` for every `long long`; a
still-string operand keeps `atoll` of the exact text it rendered before):

- **`raw_num_text_native`** — a bare `$name` / `${name}` / `$((…))` in a
  numeric context reads the store directly instead of materialising the
  expansion into a buffer and parsing it back (the `${row:0:$rbp_o}` slice
  index in the fb0 game). Compound/defaulting forms stay on the old path.
- **`test_numeric_cmp`** — a numeric `test` compare (`-eq`…`-ge`) lifts each
  operand INDEPENDENTLY, so an Int-homed var is never stringified only for
  `atoll` to parse it back (`[ "$y" -ge "$RFBH" ]` runs per rasterized
  span); a fully textual compare renders exactly as before.
- **`test_value_dollar`** — `[ -f /tmp/tex-$name ]` and friends expand
  whole-`$name`/`${name}` and mixed simple-ref words through `value_c`
  instead of emitting the raw literal word (the game's texture-cache
  replay tests can now hit).

Measured on `MIMEcroft_fb.sh --demo` with LD_PRELOAD call counters, equal
frame counts (121 lift-on vs 122 off):

| metric | lift off | lift on | Δ |
|---|---|---|---|
| snprintf | 35,120,684 | 20,119,996 | **−42.7%** |
| atoll | 64,664,896 | 50,871,997 | **−21.3%** |
| strcmp | 1,026,403 | 627,553 | −38.9% |

An earlier two-build pair on the 19:21 tree agrees directionally (−29% /
−9.6% raw, −34% / −16% per frame, scene 66→52 ms/frame, wall 16.7→13.5 s).
Wall-clock is not claimable on the shared box (load 8–11 with a concurrent
interactive game); the call counts are the hard signal.

Behavior: demo stdout identical modulo the nondeterministic `#stats:`
lines; `--first-frame` PPM byte-identical (230,415 B); `harness/c_gate_main.sh`
verdicts identical with the lift on and off — 641 PASS / 4 FAIL / 7 SKIP,
the 4 failing files fail identically with `SH2_NO_NATIVE_LIFT` set (they
are concurrent core-work failures, not this change's). Corpus scope:
58/652 renders change, the other 594 are byte-identical.

The toggle is `SH2_NO_NATIVE_LIFT` (validation switch in the
`render_env_key` family in `bash-o4/src/cache.rs`, so the artifact cache
keys on it); `RENDERER_REV` 6→7.

## Unreleased — C backend: case-clause hoist + bigint constant identifiers (the MIMEcroft build blockers)

Three fixes in `sh2perl/src/c_backend.rs`, each with a validation
switch or a render-level A/B proof:

- **`case`/`select` clause assignments reach the fn-local hoist**:
  `collect_assigned_vars` had no `IrStmt::Case` arm, so a variable first
  assigned inside a clause (`case $hd_t in 2) h=2 …`) never reached the
  per-function declaration hoist and rendered as an undeclared C
  identifier — the MIMEcroft build blocker on `h`. The blanket
  `collect_vars_full` discriminant arm tried alongside it regressed
  `063_09` (a store-update header vanished) and was reverted; only the
  hoist half ships. Toggle: `SH2_CASEWALK_OFF` (in `render_env_key`,
  with `SH2_NO_NATIVE_LIFT`; `RENDERER_REV` → 8).
- **Negative bigint constant names are valid C identifiers**: the
  global mpz registry built `_bigint_<value>` verbatim, so a negative
  constant emitted `mpz_t _bigint_-42;` — a syntax error at the
  declaration. `-` now encodes as `n` in the IDENTIFIER only
  (`_bigint_n42`); `mpz_init_set_str` keeps the original value text.
- **Store-only/env vars bail out of the test-word expander**: a pure
  env var (`sm_size_old` — written by the child shell, never assigned
  in script) collects into `store` but hoists no C declaration, so the
  expander's bare-identifier read was undeclared. It now requires a
  typing verdict or a top-level hoisted declaration and falls back to
  the `_sh_env(name)` arm otherwise.

## Unreleased — play.sh 127 closed: the export leak is fixed, proven flat, game binary rebuilt

The `game exited 127 after hitting its 4096 MiB cap` the launcher
reported was the stale `target/mimecroft-fb-play` (built Oct 14, before
either leak fix) meeting the fixed-HEAD reality: the current renderer
(`sh2perl` HEAD `7c9b73b39`, carrying `d6ea96f31` export table +
`a5b871f93` heap-string ownership) emits no per-frame growth on any
path this session could probe. No renderer change in this entry — the
fix was already committed; what was missing was the artifact and the
proof.

Proven with `mallinfo2()` step probes in the emitted C (per the taste
rule: every counted line re-run before committing), same `--demo`
workload, fixed-vs-control where control is the identical emit with
`_sh_export` reverted to plain `setenv` (the exact pre-`d6ea96f31`
shape):

| build | demo heap slope | max RSS, full `--demo` |
|---|---|---|
| control (`setenv` per export) | **+23.6 KB/frame** (17.4 → 21 MB over 151 frames) | **8,476,600 KB** (stale Oct-14 binary, 102 frames — past the 4 GiB cap) |
| fixed (putenv table, current emit) | **+0.5 B/frame** over the 342-frame tail (frames 200–541: +176 B total; +8 KB over the full 541, all warmup in the first ~200) | **12,740 KB** (178 frames), stdout identical to stale except the `$FB_DUMP` path, frame-1 PPM byte-identical (230,415 B both) |

Menu path (16 idle iterations + texture harvests, headless=0): 893 KB
→ 1.14 MB at iteration 2 (texture-table warmup) → flat ±64 B, one
+34 KB step at iteration 12 (second harvest landing), then flat. No
unbounded class on any probed path; the menu zombies (`tex_bg_submit`
never `waitpid`'d) remain, as documented, a separate defect with no
heap growth attributed.

Miniature of the cap-hit (growing-value export loop, 3000 iterations):
control max RSS **138,748 KB** vs fixed **5,368 KB**, outputs
byte-identical; under a 64 MiB `ulimit -v` the control exits **127**
and the fixed build completes rc 0 — the exact play.sh signature,
now with the sides assigned.

Also verified: fresh `game.c` carries exactly one `setenv` (the 64+-
name fallback) and one `putenv` — no remaining per-frame export path;
free-before-store / free-before-re-literal shapes intact throughout.
Targeted parity at the committed renderer (Oct-16 `otranspilerl-cli`,
pre-dirty-tree): `009`/`028`/`062_14`/`array-subscript` arrays +
`064_20` env + `045` perl-call **6/6 PASS** vs bash. (The live driver
binary currently fails those array emits with `arr_len undeclared` —
that is the parallel session's uncommitted int-homing work in the
dirty sh2perl tree, mid-flight at the time of writing, not this entry
and not HEAD.)

Changed here: rebuilt `target/mimecroft-fb-play` with the current
driver (gitignored artifact — the player was running the leaky
binary because the source predates it, so `play.sh` auto mode never
rebuilt); `play.sh` 127 text no longer blames the fixed residual
(the cap stays as defense-in-depth, and a 127 now means something
new — file the growth shape).

## Unreleased — shared `split_fold` pass + native-int store arms (MIMEcroft C: −46% `atoll`, −48% `snprintf`)

The remaining text round trips on MIMEcroft's frame path were `split[e]` in
NUMERIC position (word-split result stringified and re-parsed) plus the
`snprintf`/`atoll` conversions at integer call and store sites. Three
layered changes, one shared and two C-side:

- **`sh2perl/src/shir_passes/split_fold.rs` (shared, offered to all
  backends).** `split[e]` → `e` when `e` is provably free of IFS
  whitespace: the `analyze_var_nospace` per-var fixpoint or the A2 `Int`
  verdict (canonical decimal text), with literals/arith/templates/`${#x}`
  whitespace-free by shape; never when the program may set a CUSTOM IFS
  (`program_may_custom_ifs`). That is a fact about shell semantics, so
  every renderer inherits the fold; the ESTree render-time fold becomes
  redundant (stays harmlessly idempotent). A split in ARRAY-ELEMENT
  position (`setArray`/`setArrayAppend` values, array-literal declares,
  indexed-assign RHS) folds only when the target array is already
  A2-`Int`-homed: the rewrite is value-preserving either way, but it
  removes the string-store evidence the C ingest homes arrays on, and
  the flip to `long long*` crashes the string-array-only slice path
  (found the hard way — `051_primes` died at `${primes[@]:0:10}`;
  2 tests pin both sides of the carve-out). Wired at the O3/O4
  pre-render stage next to `loop_opt`/`int_cycles`;
  `$SH2_NO_SPLIT_FOLD=1` disables pass + arms (the A/B and rollback
  switch).
- **C backend: split-strip in the native-int paths.** `value_ll` and
  `store_int_item_c` now see through a `split[...]` wrapper to the inner
  expression (`expr_as_num`), so numeric reads and indexed stores reach
  the native `long long` form instead of `atoll(sh_split_word(...))`.
  Two new tests (scalar read, array-indexed store).
- **Artifact cache key: include the `SH2_NO_*` validation switches.**
  The `--emit-c` cache key (`opt=… t64 gpu=…`) ignored them, so a gated
  A/B run was a cache hit on the other side and the feature appeared
  dead (it cost a 54 KB emission delta to discover); the key now folds
  every `SH2_NO_*` env switch in (worktree-local).

Measured on MIMEcroft (`MIMEcroft_fb.sh`, deterministic 400-frame build,
same-tree A/B through the gate): `atoll` calls −45.9%, `snprintf` calls
−47.9%, wall −5.4%, emission −54 KB (1,105,261 vs 1,159,299 B). `--demo`
stdout is identical except the timing-stats lines. The first-frame PPM
differs by 4,049 bytes between the two binaries, but a layout-only
control (base C + one unused global) reproduces the exact same delta —
the runtime's paint order depends on addresses (pointer-hashed map
iteration), so cross-binary PPM equality is not a correctness
instrument; within one binary it is deterministic.

Gates (`/tmp/csweep4.sh`, feature on vs `SH2_NO_SPLIT_FOLD=1`, full
examples corpus): emit-leg rc sets identical AND JIT-run-leg rc sets
identical; `cargo test --lib` 1298/3 (the 3 are the pre-existing
strdup/GMP helper shapes; split_fold module 9/9). One harness lesson
recorded: bpaf stops option parsing at the first positional, so
`bash-O4 script.sh --emit-c` silently JIT-*runs* the program with the
flags as program args — gate invocations must put flags BEFORE the
script (that accident is how the run leg, and the `051_primes` crash,
were discovered).

## Unreleased — per-position native ABI (mixed `long long | char*` params) + dead-caller param rows

Two layered changes, one in the shared analysis and one in its C
consumption, both aimed at the remaining text round trips on MIMEcroft's
draw path:

- **numstr: a site row's CALLER liveness gates the param leg.** A
  defined fn with no observed call site never executes (the walk's
  statement-enum exhaustiveness is already assumed), so rows recorded
  FROM such a caller no longer disqualify a callee position — a dead
  helper must not poison a position every live caller passes canonically.
  The var leg is untouched (an uncalled fn's `v=$N` copies still key on
  its absent param set). 2 new tests; module 9/9.
- **C backend: `native_positions`.** `analyze_native_num_fns` also
  returns the per-position Int-typed set (equal to the shared numstr
  params verdict by construction), and a partial set now emits a MIXED
  signature — `static void rb_putrun(long long _p1, long long _p2,
  long long _p3, char *_p4)` — with per-position call-site conversion
  (`value_ll`/`value_c`) and a per-position `cur_native_pos` in the
  positional read/string paths. Bigint-param and array-return fns are
  excluded and keep their whole-fn convention; `param_copy_alias` stays
  whole-fn-gated. Previously one text position forced ALL positions
  through the stringify→atoll detour (the old all-or-nothing rule).

Measured on `MIMEcroft_fb.sh` (deterministic 400-frame A/B, one gcc -O2
each, identical patches; emitted C −1,830 bytes):

| metric (whole run) | baseline | this change |
|---|---|---|
| strtoll | 120,625,982 | 112,863,848 (**−6.4%**) |
| wall, 400 frames | 33.98 s (84 ms/f) | **31.53 s (78 ms/f, −7.2%)** |
| snprintf / snprintf_chk | 3,542,449 / 104,525,113 | flat (text-typed actuals merely move the atoll to the call site) |
| malloc / free / realloc | 147.1M / 147.1M / 4.49M | flat |

Correctness: `--first-frame` / `--first-frame-3d` PPMs byte-identical;
demo stdout byte-identical (both stock and 400-frame); gcc warning
multiset identical (line numbers aside); `harness/c_gate_main.sh`
**641/4/7** with each of the 4 failures inspected — none carries a
mixed-ABI fingerprint (pre-existing frontend/stub bugs); `c_backend`
tests **stash A/B: HEAD 157/10 vs this change 161/10, failure sets
byte-identical**; full lib 1271/18 = the documented baseline. Next
levers (recorded in PLAN): numstr payload modeling for `rb_mkhex`'s
`RBTEX_*` tables, a fractional ABI for `rb_cube`, and caller-side var
typing so `value_ll` stops paying atoll at text-actual call sites.

## Unreleased — slice splice without stabilizing copies + native numeric index (C backend)

Two provable no-ops on the row-splice path (`rb_putrun`, ~1.7M calls per
400-frame demo), both consuming verdicts the shared pipeline already
carries (Int-homed vars from A2/numstr/`demote_stringy_ints`):

- **Slice OFF/LEN `$ident` text reads the C slot directly.**
  `value_num_dollar` (which intercepted before the expansion fallback)
  and `value_num`'s Str arm now resolve a whole `$i` / `${i}` naming an
  Int-homed var (also bigint/tiered via the Var arm's verdicts) to the
  native `long long` — killing the getVar → stringify-to-temp → vbuf
  copy → `atoll` chain per index. Mixed text (`"x$i"`, unbalanced
  braces) falls through unchanged (`dollar_ref` = whole refs only).
- **The slice subject's stabilizing copy accepts the stable-store
  vocabulary.** `_sh_substr` only reads its input, so a bare ident, the
  null-guard `(id ? id : "")` store read, or `_sh_mstr_get(&id)` is
  passed in place (`stable_store_read`) — no full-row vbuf copy. The
  guard keeps unset-is-empty semantics; anything else (calls, other
  ternaries) keeps its copy.

Measured on `MIMEcroft_fb.sh` (deterministic A/B: BOTH emitted C sources
patched identically to quit at exactly 400 demo frames — the stock
`--demo` quits on wall-clock and is not frame-comparable — one
gcc -O2 build each, same-tree renderer):

| metric (whole run, all processes) | HEAD (no edits) | this change |
|---|---|---|
| snprintf | 22,164,596 | 3,542,449 (**−84%**) |
| snprintf_chk (fortified) | 123,150,494 | 104,526,435 (−15%) |
| strtoll (+`__isoc23_`) | 139,252,609 | 120,626,090 (−13%) |
| malloc / free / realloc | 359.6M / 392.9M / 4.60M | flat (copies were steady-state static-vbuf memcpys, not allocs) |
| wall time (400 frames) | 43.2 s (108 ms/f) | 37.9 s (94 ms/f) |

`rb_putrun`'s splice goes from 2 full-row subject copies + 2 index
snprintf+copy+atoll chains to
`_sh_substr(&_v909, (rbp_row ? rbp_row : ""), 0, rbp_o)` twice;
emitted C −4,437 bytes. Correctness: `--first-frame` +
`--first-frame-3d` PPMs byte-identical; gcc warning multiset identical;
demo stdout byte-identical (minus `#stats` timing lines); C corpus gate
**641/4/7 with the failure set byte-identical to a stashed-baseline run
of the same tree** (4 pre-existing); `c_backend` tests **161/10** (4 new:
`dollar_ref` shapes, `stable_store_read` vocabulary, `num_text_read`
verdicts, native-index emit) with the 10-failure set byte-identical to
baseline; full lib 1253/18 (the documented pre-existing 18).

Limit: only the C renderer consumes this. The shareable half is an
ingress transform lifting whole-`$ident` text args in text-op slots to
`Var` nodes (every backend's value path handles `Var` natively; the
parser hands them raw `Str` text today). Also still open: `rb_putrun`'s
own y/x0/n params cross the call as text (caller stringifies into the
callee's `char*` slots) — a numstr-style rule looking THROUGH
`num_temp` stringifications would close that round trip.

## Unreleased — void calling-convention lift: bare calls become plain C calls (C backend)

The step the entry below named as designed-next: every bare
shell-function call — `try_draw` ×768/frame, plus `rb_cube`/
`draw_rect`/`draw_char`/`get_cell`/… — used to build an argv array,
swap `_sh_argv`/`_sh_argc` around the call and restore them, with
bounds-checked `_sh_argv[k]` reads in the callee. `scan_void_lifts`
(`sh2perl/src/c_backend.rs`, the dual of `scan_fn_lifts`) makes those
plain C calls:

- **eligible** when the fn's only uses are bare statements (its
  observable channels are `_sh_rc` + globals), its body reads only
  `$1..$9` (no `$@`/`$*`/`$#`/`$0`, no `shift`/`set --`), it has no
  nested defs of unknown shape, and it does not call itself. `return N`
  and stdout writers are allowed — nothing captures a bare call, so
  body stdout *is* process stdout either way. Arity 0 lifts too (a
  zero-arg bare call paid the argv swap as well).
- **signature**: `static void f(char *_pN)`, or `long long _pN` when
  `analyze_native_num_fns` proves the params integral and every call
  site passes a small non-bigint arg (phase 2 — that analysis now
  counts void-lifted fns alongside value-lifted ones).
- **`LiftScan::child` veto (correctness)**: a positional read inside a
  capture/pipeline/Arrow body refuses the lift, because the renderer
  hoists those bodies into `_cap_N`/`_sh_site_N` builders that have no
  `_pN` in scope. Measured both ways it fails: `v=$(echo "$1")` →
  ‘_p1’ undeclared (this is `examples/087_function_cmd_sub.sh`, which
  regressed to a gate skip until the veto landed), and the silent kind
  — `v=$(echo "$v-$1")` compiled and dropped the value, and
  `echo $(($1+1)) | tr` compiled and printed 1 where bash prints 6. The
  same veto closes the identical hole in the pre-existing *value* lift
  (a `$(…)`-captured fn with a positional body read failed to compile
  on HEAD too).

Measured on `MIMEcroft_fb.sh` (`--emit-c`, same-tree A/B — both
binaries built from one checkout, only `src/c_backend.rs` stashed):

| metric | HEAD | void-lift |
|---|---|---|
| argv swap/restore sites | 645 | 20 |
| C bytes · lines | 1,423,253 · 32,159 | 1,211,983 · 27,861 |
| lifted `static void f(char *)` defs | 14 | 124 |
| `atoll(` · `_sh_xstrdup(` sites | 430 · 1135 | 430 · 1135 |

Correctness: frame-1 PPM **byte-identical** (same-tree pair); `--demo`
rc=0 on both. Full C corpus gate **497/10/53 for BOTH builds with an
identical failure set** (all 10 pre-existing — param-heavy/stringy
corners); `c_backend` unit tests **157/10** (143/10 on HEAD + 14 new
void-lift tests), failure set byte-identical to HEAD; `bash-o4` suite
green (131).

Timing, stated honestly: 4 paired `--demo` runs give scene render
**71.0 vs 68.3 ms/frame** (ranges 68–78 vs 64–73, box load 4 → 10 over
the sweep) — directionally positive but inside box noise, and consistent
with the transport never being the frame cost: the argv swap costs
sub-1% of a 70 ms frame even at 768 calls. The wall-clock levers are
the rasterizer and the remaining per-cell `atoll`s/`strdup`s (both
untouched here — the last two columns above), not call plumbing; what
this change buys is a **14.8% smaller render** and call sites the
optimiser can actually see through.

## Unreleased — redirect-text marking + coinductive copy-cycle reads (C backend)

Two follow-ups to the Class-F homes (`sh2perl@d510030f2`,
`src/c_backend.rs` +106/−2; mirror in `bash-o4/src/int_cycles.rs`):

- Redirect targets are genuine text observations. The uses walk
  ignored them (`Redirect { inner, .. }`), so a path var only ever
  written by `> $p` could home `Int` — `p="007"` vs `p=7` are
  different files. New `mark_redirect_text`: scalar reads mark
  `str_use`, element reads mark whole-array `str_read`; even
  `getVar` marks here (transparent in value position, text through
  a redirect). `rbd_p` is `char*` again.
- `assigns_numeric` reads copy cycles coinductively (revisit
  assumes int, was refuse). Sound via the existing three gates:
  the `str_use` seed exclusion, the removal-only fixpoint, and
  demote re-validation. `proven_nonneg`/`bound_of` stay
  conservative (a wrong bound is a miscompile, a missed seed is
  just slower).

Measured on `MIMEcroft_fb.sh` (`--emit-c` counts, HEAD vs patched):

| scope | `atoll` | `_sh_xstrdup` |
|---|---|---|
| whole render | 449 → 430 | 1316 → 1135 |

~30 more vars home `long long` (`um_*` mime-update nest, `mx`/`mz`,
`rmx`/`rmz`, `RBTEX_OFF`, `dm_*`/`ka_*`/`mb_*`/`ru_*` radar caches).
Same-condition `--demo`: render **72 vs 70–76 ms/frame** — inside
box noise (load ~11, demo frame counts differ run to run), i.e. no
measurable render change; the win is static (−14% `xstrdup`). The
render bottleneck is the scene phase's 768 `try_draw` argv-swaps +
remaining per-cell `atoll`s — void-lifting `try_draw`/`rb_cube` is
the designed next step, not yet implemented.

Correctness: frame-1 PPM 4-way byte-identical (two archived + two
fresh builds); the older archived `base-frame.ppm` differs but is
stale (predates the change under different inputs/code) — the
HEAD-vs-patched C diff is free-ordering noise only, so no codegen
behavior changed. `--demo` clean (rc=0) on both builds. Full C corpus gate
**499/8/53 with a failure set byte-identical to unmodified HEAD**
(all 8 pre-existing — param-heavy/stringy corners); `bash-o4`
suite green (115); `c_backend` unit tests 143/10, identical set to
HEAD.

## Unreleased — Class-F int arrays: positionals + full-cover homes (C backend)

`MIMEcroft_fb.sh`'s per-frame cost was dominated by string round-trips
on the game-board arrays: every cell read did `_sh_arr_get` + `strdup`
+ `atoll`, because `map`/`bhp`/`mime_lookup`/`mtype` stayed `char*`.
Two conservative refusals in `int_element_verdict`
(`sh2perl/src/c_backend.rs`) blocked them, and both are unnecessary
for full-cover fixed arrays:

- Positional-sourced stores (`set_cell`'s `v=$4` → `map[$idx]=$v`)
  failed the int-writes fixpoint (`assigns.get("4")` is `None`).
  `getVar`/`Var` of a positional (all digits, except `$0`) is now
  int-valued: one `atoll` at the copy observes exactly what every
  per-use `atoll` observes, and seeds still require int-use-only
  while demote re-validates.
- Dynamic keys needed a `[ $k -lt N ]` guard + proven-nonneg proof.
  Dropped for arrays with a full literal cover (Class F): no holes
  can form, fixed-array stores render the exact `_sh_arr_set` guard
  in both representations (negative stores nothing, past-cap exits
  127), and reads render the len guard per context (`""` vs `0`).
  The old guard calls stay behind `SH2_DEBUG_INT_ELEM=6` logging.

The worktree mirror (`bash-o4/src/int_cycles.rs`) accepts the same
two shapes so its scalar/array fixpoint proposes through them
(demote re-validates as before). Ablation: with the backend fix,
`SH2_NO_INT_CYCLES=1` and `SH2_NO_INT_ELEM=1` change nothing — the
`int_arrays_for_c` path (which calls `int_element_verdict` directly,
past the wrapper's kill-switch) carries the win alone.

Measured on `MIMEcroft_fb.sh` (`-O4 --emit-c` counts):

| scope | `atoll` | `_sh_xstrdup` |
|---|---|---|
| whole render | 1285 → 589 | 3332 → 1326 |

`map`/`bhp`/`mime_lookup`/`mtype` now emit `static long long …[1024]`;
`gv`/`td_mi` read as direct guarded loads (`gv == AIR`, no `atoll`).
Same-condition `--demo`: render **83 → 61 ms/frame** (1.36×), avg
108 → 88 ms/frame. Frame-1 PPM byte-identical across runs.

Verified: full C corpus gate **642/3/7 byte-identical vs baseline**
(the 3 fails — 2 `cc`, 1 `stub` — fail identically on unmodified
HEAD); `bash-o4` suite green (131); `c_backend` unit tests 143/10,
identical set to HEAD (pre-existing failures).

## Unreleased — int-cycles: scalar copy-cycle Int seeding (O3/O4)

Worktree-local ShIR→ShIR pass (`bash-o4/src/int_cycles.rs`, wired into
`render_c_with` beside the loop-opt hoist): pushes `Int` verdicts for the
greatest fixpoint of scalars whose every assign is int-valued under
transparent-copy semantics — `Arith`/`Int`, canonical-numeric text (no
leading zeros, `i64`-parseable), `Var`/`getVar` of a member, and
`arrayIndex`/`min`/`max`/`sum` over literally-dense int-domain arrays
(literal cover + guarded cursor stores + int-valued RHS, joint scalar/array
fixpoint mirroring the backend's intwrites rules). Closes the gap the
shared backend deliberately leaves: mixed-form assigns (an `arrayIndex`
read here, a plain `v=$w` copy there) are pushed by neither of its two
seeders, so the whole per-pixel nest (`rbt_x2` → `rbt_t` swap hub →
bounds/shade/bridge) cascaded back to `char*`.

Only proposes — `demote_stringy_ints` re-validates every verdict at C
ingest, so a wrong proposal is a missed optimisation, never a
miscompile. O3/O4 only (`SH2_NO_INT_CYCLES=1` kills it); O0/Og never
invoke it. String-observed vars, subshell-written vars, `for`-iteration
vars, hex/row/capture text and `${v#pat}` strips are never proposed.

Measured on `MIMEcroft_fb.sh` (`--emit-c` counts, hoist-only vs +cycles):

| scope | `atoll` | `_sh_xstrdup` |
|---|---|---|
| `rb_tri` (per-pixel nest) | 67 → 3 | 53 → 7 |
| whole render | 1285 → 716 | 3332 → 3241 |

88 scalar decls flip `char*`/`char[21]` → `long long` (300 pushes;
`pl_secs`, hex rows, `rbx_s=$1`, `RFB_ROWS`/`RBTEX_*` correctly refused).
Frame-1 oracle score (`tools/oracle-vs-fb0.sh` recipe vs archived
`frame1-A.png`): **33.17%** — the documented walkthrough baseline —
vs 33.05–33.06% without the pass, deterministic across 8+3+2 runs.
Same-condition `--demo`: render **86 → 44 ms/frame**, movement-frame
render 1533 → 761 ms. CUDA: no dispatchable loop in this program
(`--check`: 0 GLSL/CUDA candidates — the rasterizer is `while`-based;
`--gpu=force` correctly refuses), so the CUDA leg is unchanged.

Verified: full `bash-o4` suite green (131 passed / 0 failed);
`ground-regress.sh` PASS; kill-switch (`SH2_NO_INT_CYCLES=1`) frame
matches the no-pass render; `--check` output unchanged.

## Unreleased — uncapped arrays are vecs, not 1024-slot tables

The fixed/vec split had two mechanisms with opposite economics, and only
one of them paid. A **proven** cap is a real win — `MIME_NAMES[5]`,
`RBHEX[256]` are exact-size tables with no grower, no cap field and no
per-store capacity check. The **`ARR_CAP` fallback** for arrays whose
extent was never proven was a pessimisation: it reserved 1024 pointers of
`.bss` while still `_sh_xstrdup`-ing every element, so it saved no
allocation at all and only over-allocated the pointer table.

Measured on MIMEcroft_fb: 18,872 bytes of fixed string-array tables, of
which **16 of 18.4 KiB was the two unproven ones** (`RFB_ROWS` reserved
1024 slots for 240 rows, `lgi` 1024 for ≤12). After the change:
**10,680 bytes** (`lgi` is a vec; `RFB_ROWS` keeps its fixed table — see
below).

Uncapped arrays now take vec storage (`char **x = NULL`), growing to need.
Every use site already renders identically through the pointer, so the
only difference is how overflow is handled: `_sh_grow_str` instead of
exit-127. This collapses the split to "proven cap = fixed, everything else
= vec", which is what makes a single reset path possible.

Two shapes previously slipped past routing and fell into the fallback:

- **Unbounded fills** (`split` / `mapfile` / `read` — count known only at
  runtime). `record_bulk` left `defined` false on that path, so the array
  was never routed *and* the split/mapfile store sites emitted the fixed
  guard against a vec decl (`c=( $(...) )` still emitted `char *c[1024]`).
- **The `mapfile` store site hardcoded the `ARR_CAP` guard** while every
  other store site branches on `vec_arrays`, so a vec-routed array was
  written past a NULL pointer — a segfault on
  `012_process_substitution`.

Deliberately **not** routed:

- a **dynamic index write** (`arr[$k]=v`): sparse dynamic fills keep the
  documented fixed backstop (works up to the cap, exits 127 past it, never
  garbage). Routing those properly needs the dense-coverage proof that the
  `routed` set already collects. This is why `RFB_ROWS` stays fixed.
- an array whose name **escapes to an unknown call** (possible nameref
  aliasing): the callee would see a `char**` it did not grow. New
  `escaped` flag on the sizing `Info`.

Verified: C corpus gate **596 PASS / 652, verdicts byte-identical per file**
against a HEAD build of the same tree; `c_backend` unit tests at the
pre-existing 10-failure baseline; MIMEcroft_fb runs (`--first-frame`,
menu → game) and the `mapfile` example match bash.

### Known, not fixed here

- `RFB_ROWS` still reserves 1024 slots. It is written only through a
  runtime row index (`RFB_ROWS[$y]=`), whose store site resolves its
  capacity via `array_cap()` → `ARR_CAP`; routing such arrays needs the
  dense-coverage proof, since the sparse case must keep the backstop.

## Unreleased — MIMEcroft_fb leaks fixed (heap `setenv` + capped string arrays)

Two independent leak classes found by running MIMEcroft_fb under LSan and by
`mallinfo2()` probes at each step of the menu loop. Both are **codegen**
defects, so every transpiled program benefits; MIMEcroft_fb is just the
program big enough to make them visible.

### Fixed — `_sh_export` leaked the whole exported value on every export

`_sh_export(name, val)` was `setenv(name, val, 1)`. glibc allocates a fresh
`name=value` block per call and does not reuse it at a stable address, so a
variable re-exported with a **large** value per frame grows the parent heap
without bound. Measured `MIMEcroft_fb` (`rb_present` exports its 41 KB
`rbp_chunk` 15× per presented frame):

| build | menu-loop heap |
|---|---|
| `setenv` (before) | `uordblks` **324 MB** and climbing at f=1420; RSS 55 MB rising |
| value capped at 1 KiB (control) | **flat** 21 MB — growth is O(exported value), not the program's own allocs |
| `putenv` (after) | **flat 5.5 MB**, RSS 14.6 MB |

`_sh_export` now keeps ONE parent-owned `name=value` block per name (a
64-slot table, `realloc`'d only when the value grows) and hands the child
that block with `putenv()`, so a re-export is a `memcpy` into a stable buffer
instead of a fresh glibc copy. The block is intentionally never freed — the
environment outlives every call and `putenv` keeps the pointer. Past 64
distinct names it falls back to `setenv`.

End-to-end: MIMEcroft_fb sat in the game loop at a **flat 34.5 MB over
10 minutes**, where the pre-fix build reached 329 MB in the same window.

### Fixed — a string array's elements leaked on every re-literal

`arr=(...)`/`declare -a arr=(...)` reset `arr_len = 0` and re-`strdup`'d the
slots, but the free-before-reset loop was emitted for **vec** (growable)
string arrays only. A **capped** array (`static char *a[cap] = {0}`)
re-literalized per call dropped the old strings forever — the source comment
said so outright ("fixed arrays leak them — pre-existing"). LSan pointed
straight at it: `_sh_xstrdup -> label_glyphs -> gen_label_tex -> load_labels`
(`lgi=(...)` runs once per glyph). The same omission existed at
`unset arr`, `unset arr[i]` and `declare -a arr=(...)`.

All four now free the dropped slots first (`is_string_array` decides — not
int, not assoc, not the `mpz_t[]` array-return arrays). LSan on the demo path
went from `EXIT=23`/96 leaked allocations to **`EXIT=0`, no leak report**.

Verified: C corpus gate `598 PASS / 652` **byte-identical verdicts per file**
with and without the change (`harness/c-gate-run.sh`, baseline vs patched);
`bash-o4` test suite green. Output byte-identical vs bash on the export-path
probes (shrink, grow, one-shot, heredoc, multi-var).

### Known, not fixed here

- **Background `&` jobs are only reaped by an explicit `wait`.** Nothing
  `waitpid`s `_sh_bg_pids` otherwise, so MIMEcroft_fb's `tex_bg_submit`
  leaves ~30 zombies per menu session. Separate defect, no heap growth
  attributable to it (the flat 1 KiB control accumulates the same zombies).
- The ~30–60 KB/s residual the previous session documented is gone with the
  two fixes above.

## Unreleased — fb0 fragment dispatch loop (PLAN v52)

Closes the emit-half §11.14 called "remains": the `fb_frag` static
GLSL450 pairs (`blocks`/`overlay`) now dispatch offscreen on a real
Vulkan device (Lavapipe-pinned).

### Added

- **`fb_draw::RasterRunner`** (`bash-o4/src/fb_draw.rs`): offscreen
  color+depth target, atlas upload (crack = layer 9), blocks (36-vert
  list, depth on) + overlay (6-vert list, src-alpha) graphics
  pipelines, push constants, readback. Struct layouts verified against
  `vulkan_core.h` (gcc sizeof probe).
- **`tests/fb_dispatch.rs`**: blocks centre pixel == Rust oracle of
  `frag_pixel` (204,0,0 for shade-800 red) + clear corners +
  determinism; overlay opaque green full-screen. Reported skip with no
  device, loud failure on misrender.
- **`--fb-proof[=WxH]`**: the proof scene through the real binary as a
  P6 PPM (translucent-green-over-red exercises the blend path).

### Fixed

- Two emitter bugs the missing dispatch hid (both pinned by
  strengthened unit tests): `gl_InstanceID`/`VertexID` are OpenGL names
  — Vulkan wants `gl_InstanceIndex`/`VertexIndex`; `fy`/`fz` missed the
  `/1e6` milli divisor and exploded verts to ±50000.
- Lavapipe teardown faults found + documented (pool/framebuffer/
  render-pass freed pool-last / cached / device-leaked by design).

Verified 2026-10-12: `cargo test --offline --test fb_dispatch` 2/2 ok,
`--fb-proof=64x64` rc=0 12301-byte P6, `--emit-shader fb-blocks` rc=0.

### Fixed

- **Grass (and every) texture rendered one row + black**
  (`MIMEcroft_fb.sh` `rb_tex_load`, mirrored in
  `src/sh/rb-raster.sh`): the loop ran `N` times where the
  `fb_texture` contract (`sh2perl/runtime/fbdev.c`: `total = n*n`)
  loads `N*N` texels, so a 32×32 texture uploaded 32 texels and
  every sample past the first row read unset (black) slots.
- **Textured surfaces ~2× overbright** (same files, `rb_cube` +
  `rb_frag`): the tint ran at 0..255 with a 255 clamp, but the
  canonical fragment shader (`examples/mimecroft-frag.sh`:
  `vcolor = int(vColor*127)`, `out = vcolor*tex/128`, max 253, no
  upper clamp) quantizes tint×shade to 0..127. Grass (white tint)
  blew out to 255; now byte-exact vs the shader chain on 1120/1120
  probed (tint, shade, texel) combinations, and the grass band
  shares its palette with the oracle frame.
- **Settings menu never displayed in fbview** (`MIMEcroft_fb.sh`
  `settings_menu`/`preview_frame`, 2026-10-14): `draw_settings_menu`
  drew the card into the rows with no present, and every loop iteration
  then wiped it — `preview_frame` ends in `render_frame` (whose first
  op is `rb_clear`) + `rb_present`, the no-preview branch in
  `rb_clear` + `rb_present` — so the file and the window showed the
  bare 3D scene while the menu existed only as terminal echoes.
  `preview_frame` now renders without presenting; the loop tail
  composites once per iteration (3D-or-clear → `draw_settings_card` →
  single `rb_present`). The card draw is split out of
  `draw_settings_menu` (terminal echoes stay once-per-call, safe from
  the 20Hz loop). Verified live: window shows the SETTINGS card over
  the AI preview, SPACE dismisses into the game, in-game frames keep
  presenting (fb hash changes frame to frame).
- **fbview froze on any missed mtime** (`tools/fbview.py`): the window
  repainted only when the fb file's mtime changed, so a coarse
  timestamp or a stalled-then-resumed game left a stale window with no
  recovery. A 1Hz re-read tick now re-presents whenever the pixels
  actually differ (Exposes feed the same pixel-compare path).
- **Transpiled code leaked every reassigned heap string** (sh2perl
  `a5b871f93`, `src/c_backend.rs`): ownership was honoured only for
  file-scope reassignments and a few custom store sites, so
  `_sh_arr_set`, the string-vec indexed store, `_sh_assoc_set`'s
  replace arm, the non-top-level branch of the main assign path, and
  nested `declare x=...` all overwrote the pointer without freeing the
  old value. All six now copy first, then free (the RHS may alias the
  slot); `_sh_grow_str` also zeroes the grown region so the new
  free-on-store can never hit an uninitialized slot. A 12-line
  array-reassignment reproducer went from 25 GB in 60 s to 2.4 MB flat;
  a function-scope growing string from 1.35 GB to 2.2 MB flat;
  `MIMEcroft_fb`'s menu loop from ~26 GB + a D-state wedge at 10 min to
  26 MB at 5 min (game heap row-string copies 28,741 → 251). Output
  byte-identical vs bash on the array corpus; `c_backend` unit-test
  failure set unchanged; `bash-o4` tests green. A residual ~30-60 KB/s
  growth remains and is documented, with the evidence trail, in
  `core-requests/bash-o4-20261014-174500-heap-ownership-landed-residual.md`.

### Added

- **`./play.sh`: one-command interactive play** (2026-10-14): builds
  the game if stale (`--build` forces, `--no-build` skips), opens the
  fbview window, runs the game against it (frames via a temp BGRX
  file, window keys back through the queue), and cleans up both plus
  all temp files on exit. ` -- --demo` auto-plays for a smoke test;
  `--scale N` sizes the window. Verified live: menu card over the 3D
  in the window, SPACE in the window dismisses into the game, q quits
  cleanly (game + launcher exit 0, no stray processes or temp files).

### Still open (unchanged)

- The `_sh_gpu_*` host split in generated C; the proof scene is not a
  program payload.

### Performance (offered, sh2perl 22e354c33 — int-element array homing)

- **Transpiled-C game frame: 462ms → 181ms (scene 428ms → 158ms)**
  measured `MIMEcroft_fb --demo` (`#stats avg`, two runs 194/181ms).
  New C-local pass (`SH2_NO_INT_ELEM=1` kills it, C backend only):
  int-store + dense + join-free arrays home as native `long long[]`
  (polygon/texture-index buffers that the shared analysis kept
  `char*`), element-readers and pure-arith temps seed `Int`.
  Frame pixels 99.9987% identical (1 adjacent-texel edge pixel);
  oracle agreement unchanged within tree drift. Unit tests: zero new
  failures. Offered per §11 marketplace (workspace gitlink not bumped
  here — see PLAN.md §11.14). Remaining gap to the ~7ms JS oracle:
  per-pixel argv marshal (int-param ABI), RBTEX texel-parse modeling +
  per-triangle slot-load LICM, row-buffer accumulation.

## 0.1.2 — 2026-10-20

MIMEcroft (`MIMEcroft_fb.sh --demo`) render performance: the shared
numstr seeding pass is now *wired* into the C ingest, plus two
C-specific lowering wins — each with a kill switch.

### Added

- **Shared numstr seeding** (`sh2perl/src/shir_passes/numstr.rs`, wired
  via `seed_numstr_fixpoint`): the vars×params fixpoint seeds `Int`
  verdicts into `var_types` ahead of `demote_stringy_ints`, which
  re-validates every seed, so an over-eager seed can only be removed.
  A lifted device write's Ext node is exempted from the walk's blanket
  block — it carries a payload and no variable target, i.e. an
  `Output`-like consumer. Render-loop counters (`dt_i` and 205 others)
  home to `long long`: no per-iteration `atoll`/`snprintf`/`strncpy`
  round trip. `SH2_NO_NUMSTR=1` disables.
- **Stable-substr copy elision** (`is_stable_src`): `_sh_substr` only
  reads its source, so `store_read`'s null-guard form `(x ? x : "")`
  around a bare ident needs no stabilizing copy — drops a per-slice
  `strlen`+`strcpy` of the whole source (`draw_text` paid it once per
  character). `SH2_NO_STABLE_SUBSTR=1` keeps the legacy copy.
- **fbdev near-first raster with a coverage mask** (`runtime/fbdev.c`):
  faces/records paint from the last pixel backwards while a mask marks
  what a near-first pass may no longer change — byte-equivalent pixels
  by construction (exactly one write per covered pixel). `SH2_NO_FB_MASK=1`
  restores the legacy painter.
- **In-place string store `_sh_sset`** (c_backend): every file-scope
  `char *_old = v; v = _sh_xstrdup(…); free(_old);` temp-swap renders
  as ONE capacity-reusing helper call — `memmove` into the old buffer
  when the new value fits (`memmove` covers a self-aliasing RHS like
  `s="$s-x"`), checked `_sh_xstrdup` allocation otherwise, so the P1
  fail-stop OOM policy is unchanged (the helper's inner call keeps the
  canonical `_sh_xstrdup((char*)…)` marker
  `p1_strdup_checked_at_call_sites` greps). MIMEcroft demo: strdup
  calls 1,396,163 → 749,687 (**−46.3%**), `_old` sites 479 → 0, emitted
  C −22.5 KB. `SH2_NO_SSET=1` keeps the legacy swap (keyed in
  `render_env_key`).
- **Take-field splits store in place** (`emit_take_block`): the fused
  `${var%%d*}` / `${var#*d}` split block used to `_sh_xstrdup` the
  field AND the whole remaining payload on every token, then
  swap-and-free the olds — O(n²) bytes through the allocator per
  stream. Heap dests now store through `_sh_sset`; for the remainder
  dest the source pointer is a suffix of that var's own buffer, so the
  capacity branch memmoves the suffix forward with no allocation at
  all. MIMEcroft demo: **strdup 747,797 → 34,602 calls (−95.4%)**,
  interposed libc time 488–539 ms → ~4 ms across three interleaved
  rounds (−99%), ~713k fewer malloc/free pairs per run, emitted C
  −772 B. `SH2_NO_TAKE_SSET=1` keeps the legacy fresh-copy path
  (keyed in `render_env_key`); `RENDERER_REV` 10→11.
- **`unset` of an owned string no longer aliases static storage**
  (c_backend unset arm — a pre-existing HEAD bug found by the perf
  harness): `s=hi; unset s` rendered `s = "";` — pointing an owned
  `char*` at a literal — while the exit teardown (and every later
  store's `free(_old)`) still owned it, so the program segfaulted at
  exit on `free(rodata)`. The arm now emits `free(s); s = NULL;` for
  exactly the teardown walker's own `is_heap_store_var` set (const-
  lifted literals keep the literal clear — teardown never frees them,
  so aliasing is safe there); NULL still reads as `""` through the
  store guards and `free(NULL)` is a no-op, so the NULL-or-heap
  invariant every free site depends on is preserved. The repro family
  (`s=hi; s=""; unset s; …` and `unset`-first) now matches bash with
  the in-place store on and off.
- `RENDERER_REV` 8→10: 9 folded the numstr/stable-substr switches into
  the artifact cache key (`render_env_key`), so a render cached under
  one switch value is never served for another (this class of staleness
  bit the session once before the switch keys existed); 10 is the
  in-place string store, which landed after 9 and changes default
  render output.

### Measured

`MIMEcroft_fb.sh --demo`, `DEMO_FRAMES=300`, gcc -O2, interleaved A/B/C/D
rounds ×5, `/usr/bin/time` user seconds (mean of 5): legacy **4.74 s** →

| config | user s | vs legacy |
|---|---|---|
| raster only | 3.43 | −27.6% |
| codegen levers only | 4.71 | −0.6% (within noise, n=5) |
| raster + codegen levers | **3.29** | **−30.6%** |

The codegen levers' direct effect is source-level (per-iteration round
trips gone, emitted C −16.8 KB); on top of the raster win they add a
−3.6% median further cut. Demo stdout is byte-identical between levers
on/off (modulo `#stats` timing lines); the demo's final score can differ
across builds because its scripted events are wall-clock scheduled — a
faster build plays a slightly different game.

The in-place string store's own A/B (same protocol, ×5 interleaved,
equal frame counts) moves wall-clock −2.1% on the otranspilerl path
(1.360 → 1.332 s user) and +1.2% on the bash-O4 path (3.344 → 3.384 s)
— both inside the box's ±13% run-to-run spread, so its win is claimed
at source level only (−46% strdup, −22.5 KB emitted C). PPM byte-
identity is not achievable on the 300-frame demo for ANY lever: the
demo's final frame varies run-to-run (scripted HUD events), including
between two runs of the *same* binary — measured directly. This
lever's render-equivalence evidence is the 631-program c_gate corpus
(stdout vs bash, identical verdicts with `SH2_NO_SSET` on and off)
plus a dedicated grow/shrink/self-alias/empty/unset program compiled
and diffed against bash.

The take-field in-place split shows the same shape with a bigger
instrumented gap: the libc saving is large and stable (488–539 ms of
interposed strdup time, three interleaved pinned rounds) but
wall-clock with one CPU pinned (taskset, ×8 interleaved) moves only
−0.7% (sd 0.18–0.26 s) — malloc/free of small blocks is cheap enough
that the freed time lands inside this box's noise floor. The lever's
claim is again source-level: **−95.4% strdup calls, −713k malloc/free
pairs per demo run**, with ON ≡ OFF byte-identical stdout on the
split repro family (loop/no-space/empty/fused) and an unchanged
corpus verdict set (629/16/7, the same files as before the lever —
its renders change but every take-block program still matches bash).

### Known limitations

- `harness/c_gate_main.sh` at this commit: **631/14/7** (`_sh_rc`
  undeclared in generated `main` for test/nested-if shapes) and 9
  `c_backend` unit tests red — both sets reproduce **with both switch
  env vars set** (this entry's changes fully disabled), so they come
  from in-flight shared-core edits in this workspace
  (`src/parser/`, `src/ir.rs`, `src/pipeline_native/` ≈ 2.8k
  uncommitted lines), not from 0.1.2. Prior recorded baselines:
  637/0/7 at 0.1.1, 641/4/7 before this session's work began.

## 0.1.1 — 2026-09-14

Transpiled GPU (CUDA) reaches parity with hand-written kernels, and the
CPU backend closes the last known codegen gap.

### Added

- **Transpiled CUDA** (`cutranspile` / `bash_o4::cu_run`): bash → ShIR →
  candidacy → PTX → CUDA with **no hand kernels**. `cutranspile
  <script.sh> <N>` prints `<median_ms> <checksum>`; `SKIP …` + exit 2
  when there is no device, no runnable shape, or an extern that needs an
  explicit `--bind VAR=VAL` (values are never guessed).
- **CUDA candidacies** (`cu_candidacy`): *map* (one or more independent
  affine stores), *reduce* (`acc+X`, `acc*X`, `(acc+X)%m`,
  `(acc+X)&mask`, optionally reading an array a fusable map produces),
  and *seq* (a sequential per-lane kernel). Map+reduce over the same
  iteration space **fuse** into two kernels with one array and a
  partials-only readback.
- **Sequential lane-nests** (`shir_passes::lane_private`): a shared
  privatization analysis proving an outer iteration is independent
  (ordered init dominance, chain writes dominated by those inits,
  accumulate only in the tail, pure tests), so one lane can run a whole
  `while` chain — this is what makes `collatz` dispatchable.
- **`fuse-fill-consume`**: a covering array-fill loop plus a same-space
  consumer becomes one loop with the fill's RHS forwarded, and the fill
  and its materialization are deleted. Now handles **multi-store** fills
  (one binding per array).
- **`isolate-accumulate`**: single-use loop-private temporaries fold into
  a self-referential tail, isolating one accumulate statement.
- **Shared maskable / unsigned lowering** (`shir_passes::maskable`) with
  loop versioning: `% 2^k` lowers to `& (2^k-1)` on a verified fast path
  (dividend provably non-negative and nowrap) with a signed slow path.
- **`python-O4`**, a Python front end reusing the same C render, `tcc`
  JIT/AOT and CUDA dispatch (`--gpu`).
- **Vulkan**: per-dispatch pipeline cache (compiled pipeline set keyed by
  SPIR-V hash) and an optional `spirv-opt -O` post-pass.
- **Benchmarks** (`bench/bench.sh`, `bench/bench-opt.sh`) with an
  agreement gate — no row is printed unless every running leg's checksum
  byte-agrees — and the `twoarr`, `hash` cases.
- Build-time content-addressed cache revision (HEAD SHAs + dirt hash of
  the workspace and the sh2perl submodule), so uncommitted edits force a
  cache *miss* rather than serving a stale pre-fix render.

### Measured (see `bench/README.md` for the method)

Per-leg minimum over 3 suite runs of 5 reps, on a shared 8-CPU box.

| problem | N | gcc-O3 | bo4-gcc | cuda (hand) | cuda-tx (transpiled) |
|---|---|---|---|---|---|
| sumred | 1B | 1.107 s | 1.028 s (1.1×) | 0.004 s | 0.004 s (**1.0×**) |
| squares-map | 100M | 0.326 s | 0.115 s (2.8×) | 0.001 s | 0.001 s (**~1×**) |
| twoarr | 50M | 0.423 s | 0.066 s (6.4×) | — | 0.001 s |
| collatz | 18M | 1.365 s | 1.178 s (1.2×) | 0.013 s | 0.014 s (**1.08×**) |

- The **transpiled CUDA leg is level with hand-tuned PTX** (1.0–1.1×) on
  all three shapes that have both, with byte-identical checksums.
- The C column's 2.8×/6.4× on `squares-map`/`twoarr` is **algorithmic**:
  fusion deletes an unobservable intermediate array, so bash-O4 makes one
  pass where the reference makes two. It is not a codegen claim.

### Fixed

- Signed `%` blocking strength reduction (the previous round's identified
  ~2× gap), via the shared maskable analysis + versioning.
- Loop-invariant bound hoisting (LIC), worth ~4–6× on bound-variable loops.

### Open release decisions (not code)

- **Licensing is undeclared.** `bash-o4` links the `sh2perl` core, whose
  `LICENSE` states GPL-3 *with an additional Apache-2.0 permission* for named
  paid-work recipients and their subrecipients. That has no single SPDX id, so
  `Cargo.toml` deliberately carries no `license`/`license-file` key rather than
  a wrong one. Decide before publishing (probably `license-file` pointing at a
  copy of `../sh2perl/LICENSE`).
- **Not `cargo publish`-able**: `../sh2perl` and `../otranspilerl` are path
  dependencies and the frontends build separately.
- **`tcc` is a runtime dependency** for the default (JIT) path, with a loud
  cc/gcc/clang fallback; it is not vendored.

### Known limitations

Recorded in full under "Known limitations" in `README.md` and section 7
of `docs/BASH-O4.md`. The short list:

- Vulkan here is **Lavapipe** (software); the `gpu` column is a scaffold
  measurement, not a hardware claim.
- `tcc` cannot parse glibc `<regex.h>`; the driver falls back to
  `cc`/`gcc`/`clang` **loudly** (never silently).
- The C backend keeps a fixed array-capacity backstop (`ARR_CAP`, 1024)
  for arrays whose size it cannot prove.
- `--gpu` offloads **one loop**, not the whole program: the kernel's trip
  count comes from `--n`/`--bind`, so a loop whose bound the driver cannot
  supply (a function-local) is vetoed by the candidacy, and a program outside
  the single-integer-output contract reports the offloaded loop's checksum
  rather than its stdout. The whole-program host split is the open M3 item.
- `hash` has no hand-written GPU kernel: its `cuda-tx` row is
  correct-and-fast, not proven-optimal.
- `./fail` (Perl corpus) sits at a pre-existing 260/552 baseline owned by
  the ESTree/Perl workstream. The gates for this work are
  `harness/c_gate_main.sh` (637/0/7) and `harness/gpu_gate.sh` (545/0/7).
- Benchmarks ran on a shared box (load average 7–10 on 8 CPUs); ratios
  are stable, absolute seconds are indicative.

## 0.1.0 — 2026-09-13

Initial M1/M2/M4: the `bash-O4` driver (tcc JIT/AOT, artifact cache,
hash-pinned library fetch), GPU-candidacy analysis (`--check`), GLSL-450
shader emission (`--emit-shader`) with SPIR-V proof, and the C/Vulkan
gates.
