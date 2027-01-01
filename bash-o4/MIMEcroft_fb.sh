#!/usr/bin/env sh2perl
# ─────────────────────────────────────────────────────────────────────────
# mimecroft.sh — a 3D maze treasure hunt written in bash.
#
# You are a lost shell command inside a corrupted filesystem. Dig through
# a maze of coloured data blocks, recover the lost Operating Systems
# (GNU Hurd, Linux, FreeBSD, ...) and destroy the evil MIMEs that hunt
# you (image/jpeg, image/png, application/octet-stream, text/plain).
#
# Controls:  WASD move · ←/→ turn · SPACE shoot · Q quit
#
# The y=0 layer is a solid dirt floor (never mined); mining breaks the
# y=1 wall block. Corridors are 2-tall (the drunkard's walk carves both
# y=1 and y=2); a mined passage keeps the y=2 block, so its opening is
# 1-tall and the eye ducks under it (crouch crawl). The standing eye at
# 1.6 sits above the y=1 block tops (1.5), so the corridor walls read as
# stacked blocks instead of flat planes.
#
# Renders straight to /dev/fb0 as a SIMPLE FRAMEBUFFER: a fixed
# 320x240 array of 32-bit BGRX pixels, computed by the rb_* bash
# rasterizer below and written as raw bytes (one `xxd -r -p` per
# present) — no device, no window, no shader compiler. The fragment
# math is the game's own dynamic fragment program
# (/mnt/wsl/projects/jcmd/www/bin/mimecroft.sh:1312, canonical
# /examples/mimecroft-frag.sh; vertex: /examples/mimecroft-vertex.sh):
# texture/128, CRT scanline, crack blend, corruption streaks, vignette,
# with the same settings gates (CRT_ON/CORRUPT_ON, canvas centre).
# The HUD is drawn the same way (immediate 2D fills: rects, rotated
# gun/flash, texture blits, pixel text — no overlay records). Sound
# goes through the runtime's ASYNC sound device (runtime/fbsound.c):
# fb_note queues an oscillator voice and fb_samples queues a cached
# generator TSV, both played on the device's own thread — no player
# process, no stall on the frame thread, and no card is not an error.
# Keys come from the $MIMECROFT_KEYS queue file, consumed head-first.
# `mimecroft --sounds bash` / the settings menu's SOUND MODE row selects
# the sample-accurate examples/sounds/sound-*.sh generators, whose PCM
# is cached as a TSV and queued through fb_samples.
#
# ─── mood music (optional, OFF by default) ─────────────────────────
# `mimecroft --music` (or MIMECROFT_MUSIC=1) starts the adaptive cave
# ambience in examples/foley/cavegen.sh ONCE as a DETACHED child and
# drives it from game state through a FIFO. The frame loop never
# synthesizes audio: it only writes one short command line when the mood
# actually changes, so the cost is zero on steady frames. It is its own
# player process, so it does not fight the game's own effects, which are
# queued to the in-process fbsound device and never spawn a player (the
# game's sound effects go through play() unchanged).
#
# Gating / failure: OFF unless requested; if cavegen.sh is missing, no
# audio player (aplay/ffplay/mpv) is present, or the FIFO/engine cannot
# start, music is a silent no-op (MUSIC drops to 0, the game runs).
# Set MIMECROFT_MUSIC_ENGINE=/path/to/engine to override the engine (a
# fake engine is handy for tests; it bypasses the player check).
# There is no settings-menu row: the card is a fixed 12-row layout, so
# the toggle stays on the command line / environment (`--music`,
# `--no-music`, MIMECROFT_MUSIC=1) rather than forcing a card re-layout.
#
# Mood mapping (computed once per loop iteration in music_tick):
#   danger  hp <= 1/3 maxhp, OR licence <= 1, OR a MIME within 3 cells
#           (Manhattan) of the player
#   happy   for ~15 s after LEVEL CLEARED (and ~5 s after a treasure
#           claim), unless danger wins
#   spooky  everything else (default exploration)
#   injured overlay ON while hp > 0 and hp <= 1/2 maxhp; OFF when healed
#   drop    one water drop at discrete events (level cleared, treasure
#           claimed), rate-limited to one per ~8 s. cavegen also has its
#           own occasional drop scheduler, so there is no in-game timer.
# Menus/popups DUCK: the settings menu asks for calm (spooky, injured
# off) and the per-frame tick restores the state after it closes; the
# level-clear popup forces happy, mined-out/game-over force danger.
#
# Lifecycle: the engine runs in its OWN SESSION (setsid), so music_stop
# kills the whole tree — cavegen, its awk synthesiser and the aplay/ffplay
# player — with one group signal, without touching the game. The same
# session holds an orphan guard that reaps the tree within ~2 s if the game
# process dies without running music_stop. (A stale FIFO/PID/log can be
# left by a signal that kills the guard's session too; those are inert.)
#
# Language discipline (verified against bash2js + sh2runtime):
#   • arrays are declared with a literal (name=(...)) before any element
#     write; indices are precomputed scalar variables
#   • function args are copied to PREFIXED named variables before any use
#     — $1 inside $(( )) or [ ] becomes the literal digit 1 in this
#     pipeline, and `local` does not exist, so scratch names are unique
#     per function (shared globals would clobber each other)
#   • $(( ... )) is never inlined inside echo strings or test brackets
#   • no local / no $RANDOM / no C-style for — while loops only
# ─────────────────────────────────────────────────────────────────────────

# ─── World configuration ───────────────────────────────────────────
MAP_W=16
MAP_D=16
MAP_H=3
CELLS=$((MAP_W * MAP_D))          # 256 cells per level
# the walkable area is 1..W-2 (the border is wall) — precomputed bounds
BOUND_X=$((MAP_W - 1))            # 15 — the first rejected column
BOUND_Z=$((MAP_D - 1))            # 15 — the first rejected row
# the DISPLAY window: the world is 16x16 but only ~8x8 cells render at a
# time (the draw radius — 4 cells each way around the player; the floor/
# ceiling planes follow the camera so the view is a bounded patch)
VIEW_W=4
VIEW_R=16                         # draw radius — the whole 16x16 map (displayed at 50% scale)
# the render/mime culling share the camera rotation (SCOS/SSIN of the
# CURRENT yaw) and the radius bound — hoisted out of try_draw (×768
# cells/render) and cell_visible (per mime step); compute_display
# refreshes rd_cs/rd_sn once per frame
rd_cs=1000
rd_sn=0
RD_VR=$((VIEW_R * 1000))
RADAR_X=80                        # radar x base (milli-NDC) — the map sits top-LEFT
# ─── settings (editable in the pre-game menu; browser only) ────────
cam_shift_ms=0        # camera right shift (milli-NDC, ±50 per press, no limit) — 0 = the centred view; the old 500 (a quarter-screen right shift) moved the vanishing point off-centre
tex_size=32           # texture resolution (1..64 px, powers of two — the
# menu ladder; 1x1 = flat colours). The MIME entity icons are always
# 64×64 (their generators clamp — the type name needs the 64 canvas;
# see lt_size_of).
tex_seed=20240812     # texture generation seed (drives the LCG noise)
# texture cache version — bump when the texture GENERATORS change (e.g.
# the mime type names) so stale session caches regenerate instead
# of uploading the old pattern
tex_ver=10         # stone noise cells are now fixed 4px/2px (jagged at every resolution)
sm_sel=0              # settings-menu cursor (0=shift 1=size 2=seed 3=crt 4=corrupt 5=mime speed 6=sound mode 7=minimap 8=game speed 9=vsync 10=display size 11=difficulty)
sm_done=0
sm_changed=0
menu_active=0         # 1 while the settings menu is up — game sounds are muted
headless=1            # no surface/menu — set from $FB_DUMP in main()
# display size (the settings menu's DISPLAY row): 0=320p 1=480p 2=600p
# 3=720p 4=1080p 5=1440p 6=FULL WINDOW 7=AUTO (3/4 of the window, the
# default). The 3D
# view + HUD are NDC-based (resolution-independent); only the fragment
# shader's pixel effects (fx-400 CRT/vignette) need the view width, so
# emit_fragment_shader re-compiles with --view <width> on a change.
disp_size=7              # 7=AUTO (3/4 of the window) is the DEFAULT canvas size
# the surface size, kept in sync with the DEVICE (see set_display_size /
# setup_webgl). The initializer is a PADDED STRING and that is
# load-bearing, not cosmetic: a variable's C buffer is sized from its
# first top-level assignment, so `disp_w=800` emits `char disp_w[4]` (3
# digits + NUL) and a later `disp_w=1920` is then truncated to "192" —
# every 1080p/1440p preset silently became a 3-digit width. The 5-byte
# literal reserves room for four digits plus the NUL.
disp_w="0800"
disp_h="0600"
# difficulty — the MIMEs spawned when a treasure is claimed (the menu's
# DIFFICULTY row): 0 "My uptime's too low to pkill" 1 "hey -c '!2 rough'"
# 2 "while true; do Hz me; done" 3 "sk_hard" 5 "rm -rf /" (4 has no name)
difficulty=2
RANGE=12                          # shoot range
TREASURE_TOTAL=10
MIME_CAP=12
mime_speed=15         # mime step cadence (frames per step) — SIGNED:
                      # positive = hunt the player, negative = they RUN
                      # AWAY (cowardly MIMEs flee), 0 = frozen in place
MIMES_ON=1             # the evil MIMEs hunt you (their type name is on the texture)
                       # (like a player name in an MMORPG) — ON by default
                       # (toggle in the settings menu)
CRT_ON=0               # 1 = CRT scanlines + vignette on the rendered view; set 0 for a clean picture
CORRUPT_ON=0           # 1 = random corruption streaks on the view; set 0 to disable
MINIMAP_MODE=0         # the on-screen radar: 0 = off (default), 1 = full, 2 = 50% transparent
                       # (the HUD layer rects get a 0.5 alpha — the 3D view shows through)

# block ids
AIR=0
DIRT=1
STONE=2
OBSIDIAN=3
GOLD=4
DIAMOND=5
RUBY=6
TREASURE=7

# facing vectors and camera yaw (degrees) indexed by yaw 0..3
# yaw 0 → -z, 1 → +x, 2 → +z, 3 → -x   (matches the shader's rotation)
DIR_X=(0 1 0 -1)
DIR_Z=(-1 0 1 0)
CAM_YAW=(0 90 180 270)

# the lost operating systems
TREASURES=("GNU Hurd" "Linux" "FreeBSD" "NetBSD" "OpenBSD" "Plan 9" "Minix" "Solaris" "macOS Darwin" "Unix")
# each treasure name's length (${#…} doesn't expand in this pipeline, so
# the label-texture generator reads this parallel table)
TRLEN=(8 5 7 6 7 6 5 7 12 4)

# ─── World arrays ───────────────────────────────────────────────────
# map[i] and bhp[i], i = y*CELLS + z*MAP_W + x   (768 cells: 3 levels)
map=(0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0)
bhp=(0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0)
# treasure placements (10)
tpx=(0 0 0 0 0 0 0 0 0 0)
tpz=(0 0 0 0 0 0 0 0 0 0)
# mime entity arrays (parallel, capacity MIME_CAP)
mx=(0 0 0 0 0 0 0 0 0 0 0 0)
mz=(0 0 0 0 0 0 0 0 0 0 0 0)
my=(0 0 0 0 0 0 0 0 0 0 0 0)
mtype=(0 0 0 0 0 0 0 0 0 0 0 0)
mhp=(0 0 0 0 0 0 0 0 0 0 0 0)
# found artifacts (10)
found=(0 0 0 0 0 0 0 0 0 0)

# ─── treasure name labels ───────────────────────────────────────────
# Each treasure gets a 64×64 RGBA texture with its OS name in the pixel
# font (GFONT), generated ONCE at startup (load_labels) and cached like
# the block textures. Every frame the visible treasures' labels are
# drawn onto the HUD layer at their projected position/size (the vertex
# shader's exact perspective), scaled to the treasure's projected size.
LABEL_TEX0=21        # fb_texture slot of the first label
LABEL_W=64           # label texture resolution (square, power of two)
LABEL_VER=7          # label-generator version (cache key). BUMP ON ANY
                     # generator change so stale /tmp caches regenerate.
                     #   4 = glyph width: gl_col could reach the 4th (gap)
                     #       cell and read the NEXT row's col 0.
                     #   5 = GMASK indirection: lgi holds glyph INDICES,
                     #       not bitmasks (J=9 shifted as a mask = 0b1001).
lgi=(0 0 0 0 0 0 0 0 0 0 0 0)   # per-character glyph indices (max name 12)
tl_wpx=(0 0 0 0 0 0 0 0 0 0)   # label text pixel width  (aspect)
tl_hpx=(0 0 0 0 0 0 0 0 0 0)   # label text pixel height (aspect)
# the LAST drawn label rect per treasure (milli NDC), so the next view
# change erases it (and heals the radar underneath); -1 = not drawn
ltlx=(-1 -1 -1 -1 -1 -1 -1 -1 -1 -1)
ltly=(-1 -1 -1 -1 -1 -1 -1 -1 -1 -1)
ltlw=(0 0 0 0 0 0 0 0 0 0)
ltlh=(0 0 0 0 0 0 0 0 0 0)
labels_dirty=1       # redraw the labels when the 3D view changes
# Full media types for the terminal event log.
MIME_TYPES=(dummy "image/jpeg" "image/png" "application/octet-stream" "text/plain")
# cos/sin of the view yaw (‰ of uCamYaw, 0..359°) — the labels project
# with the vertex shader's rotation so they track the 3D view exactly,
# including mid-turn glides (where the yaw is fractional)
SCOS=(1000 1000 999 999 998 996 995 993 990 988 985 982 978 974 970 966 961 956
951 946 940 934 927 921 914 906 899 891 883 875 866 857 848 839 829 819
809 799 788 777 766 755 743 731 719 707 695 682 669 656 643 629 616 602
588 574 559 545 530 515 500 485 469 454 438 423 407 391 375 358 342 326
309 292 276 259 242 225 208 191 174 156 139 122 105 87 70 52 35 17
0 -17 -35 -52 -70 -87 -105 -122 -139 -156 -174 -191 -208 -225 -242 -259 -276 -292
-309 -326 -342 -358 -375 -391 -407 -423 -438 -454 -469 -485 -500 -515 -530 -545 -559 -574
-588 -602 -616 -629 -643 -656 -669 -682 -695 -707 -719 -731 -743 -755 -766 -777 -788 -799
-809 -819 -829 -839 -848 -857 -866 -875 -883 -891 -899 -906 -914 -921 -927 -934 -940 -946
-951 -956 -961 -966 -970 -974 -978 -982 -985 -988 -990 -993 -995 -996 -998 -999 -999 -1000
-1000 -1000 -999 -999 -998 -996 -995 -993 -990 -988 -985 -982 -978 -974 -970 -966 -961 -956
-951 -946 -940 -934 -927 -921 -914 -906 -899 -891 -883 -875 -866 -857 -848 -839 -829 -819
-809 -799 -788 -777 -766 -755 -743 -731 -719 -707 -695 -682 -669 -656 -643 -629 -616 -602
-588 -574 -559 -545 -530 -515 -500 -485 -469 -454 -438 -423 -407 -391 -375 -358 -342 -326
-309 -292 -276 -259 -242 -225 -208 -191 -174 -156 -139 -122 -105 -87 -70 -52 -35 -17
0 17 35 52 70 87 105 122 139 156 174 191 208 225 242 259 276 292
309 326 342 358 375 391 407 423 438 454 469 485 500 515 530 545 559 574
588 602 616 629 643 656 669 682 695 707 719 731 743 755 766 777 788 799
809 819 829 839 848 857 866 875 883 891 899 906 914 921 927 934 940 946
951 956 961 966 970 974 978 982 985 988 990 993 995 996 998 999 999 1000)
SSIN=(0 17 35 52 70 87 105 122 139 156 174 191 208 225 242 259 276 292
309 326 342 358 375 391 407 423 438 454 469 485 500 515 530 545 559 574
588 602 616 629 643 656 669 682 695 707 719 731 743 755 766 777 788 799
809 819 829 839 848 857 866 875 883 891 899 906 914 921 927 934 940 946
951 956 961 966 970 974 978 982 985 988 990 993 995 996 998 999 999 1000
1000 1000 999 999 998 996 995 993 990 988 985 982 978 974 970 966 961 956
951 946 940 934 927 921 914 906 899 891 883 875 866 857 848 839 829 819
809 799 788 777 766 755 743 731 719 707 695 682 669 656 643 629 616 602
588 574 559 545 530 515 500 485 469 454 438 423 407 391 375 358 342 326
309 292 276 259 242 225 208 191 174 156 139 122 105 87 70 52 35 17
0 -17 -35 -52 -70 -87 -105 -122 -139 -156 -174 -191 -208 -225 -242 -259 -276 -292
-309 -326 -342 -358 -375 -391 -407 -423 -438 -454 -469 -485 -500 -515 -530 -545 -559 -574
-588 -602 -616 -629 -643 -656 -669 -682 -695 -707 -719 -731 -743 -755 -766 -777 -788 -799
-809 -819 -829 -839 -848 -857 -866 -875 -883 -891 -899 -906 -914 -921 -927 -934 -940 -946
-951 -956 -961 -966 -970 -974 -978 -982 -985 -988 -990 -993 -995 -996 -998 -999 -999 -1000
-1000 -1000 -999 -999 -998 -996 -995 -993 -990 -988 -985 -982 -978 -974 -970 -966 -961 -956
-951 -946 -940 -934 -927 -921 -914 -906 -899 -891 -883 -875 -866 -857 -848 -839 -829 -819
-809 -799 -788 -777 -766 -755 -743 -731 -719 -707 -695 -682 -669 -656 -643 -629 -616 -602
-588 -574 -559 -545 -530 -515 -500 -485 -469 -454 -438 -423 -407 -391 -375 -358 -342 -326
-309 -292 -276 -259 -242 -225 -208 -191 -174 -156 -139 -122 -105 -87 -70 -52 -35 -17)

# ─── Player / game state ────────────────────────────────────────────
px=2
pz=2
yaw=0
hp=10
maxhp=10
level=1              # the current level — MIME damage scales 1..level,
                     # and clearing a level heals 1 HP and regenerates
score=0
license=3            # your archeology licence: shooting a treasure costs
                     # one strike; three strikes revokes it (game over)
found_count=0
treasures_left=0     # TREASURE cells still on the map (a claim or a
                     # shatter decrements it) — the game ends when the
                     # board runs out of artifacts ("mined out")
treasures_placed=0   # TREASURE cells that WERE on the map at start
                     # (a short board can hold fewer than TREASURE_TOTAL)
mime_count=0
# cell → mime index lookup on the y=1 air layer (cell = z*MAP_W + x,
# -1 = empty): the render loop probes mime_at for EVERY air cell in the
# frustum — the old scan (all mimes × every air cell ≈ 3500 array reads
# per render frame) was the render's hot spot. Maintained on
# spawn/move/kill; the transpiler's loop-var array refs expand at the
# runtime boundary, so the plain writes below work.
mime_lookup=()
grass=()
ml_i=0
while [ "$ml_i" -lt "$CELLS" ]; do
  mime_lookup[$ml_i]=-1
  # grass patch flag on the walkable ground (y=1 air layer, cell =
  # z*MAP_W + x, 1 = grass): ~1/4 of the corridors get grass drawn
  # over the dirt floor — the grass texture's old treasure job
  grass[$ml_i]=0
  ml_i=$((ml_i + 1))
done
frame=0
# FRAMES PRESENTED, counted where the frame leaves through rb_present (blocks
# mode: one rb_present = one fb_present = one frame on the X window or the
# device). `frame` above counts LOOP ITERATIONS, and most iterations draw
# nothing because the view did not change, so the two are different numbers
# and only this one is a frame rate. Reported by print_stats.
presents=0
quit=0
sound=1
demo=0
# 1 = the frame leaves through the fbwin X11 WINDOW instead of a device
# node or a temp file (`play.sh --native`, or FB0_DEV=/dev/null by hand).
nat=0
# the stats clock reference — initialized here so print_stats can run
# from ANY exit path (e.g. quitting at the settings menu, before the
# loop's g_t0=$g_now re-zeroes the window): an EMPTY g_t0 makes the
# transpiled $(( g_now - g_t0 )) skip print_stats' whole body
# (even the GAME DONE line) on that path
g_t0=0
DEMO_FRAMES=${MIMECROFT_DEMO_FRAMES:-1200}  # `--demo`: auto-play ~10s of movement, then quit + print the stats
if [ "${MIMECROFT_DEMO_FRAMES:-}" != "" ]; then
  DEMO_MAX_US=${MIMECROFT_DEMO_MAX_US:-999999999}  # explicit frame count: don't cap by 10s wall clock
else
  DEMO_MAX_US=${MIMECROFT_DEMO_MAX_US:-10000000}  # default demo: ~10s of movement
fi
SOUND_MODE=notes    # notes = fb_note oscillator blips (default);
                    # bash = the sample-accurate examples/sounds
                    # generators, played through fb_samples
# ─── mood music (optional) ─────────────────────────────────────────
# OFF by default: `--music` or MIMECROFT_MUSIC=1 turns the cavegen
# ambience on. The engine runs as a detached child fed by a FIFO; the
# game loop only writes a line when the mood changes (see music_tick).
MUSIC=0
if [ "${MIMECROFT_MUSIC:-0}" = "1" ]; then MUSIC=1; fi
music_started=0
music_engine=""
music_fifo=""
music_pid_file=""
music_log=""
music_mood=""
music_mood_frame=-100000
music_injured=-1
music_happy_until=0
music_drop_frame=-100000
music_has_timeout=0
if command -v timeout >/dev/null 2>&1; then music_has_timeout=1; fi
# the engine is launched in its own session (setsid) so music_stop can
# kill the WHOLE tree — cavegen's aplay/awk grandchildren included —
# without touching the game's own process group
music_has_setsid=0
if command -v setsid >/dev/null 2>&1; then music_has_setsid=1; fi
# CLI: `mimecroft --sounds bash|notes` — the sound backend (also
# toggleable in the pre-game settings menu). `mimecroft --demo` — the
# page's auto-start demo mode: skip the settings menu, print the
# terminal map, run a short silent game loop, then quit and print the
# benchmark stats (so the demo URL always shows the full output).
#
# Every flag takes its value from the next slot, and they may be given in
# ANY order (`--view 800x600 --first-frame f.ppm` and the reverse both
# work). The C path mis-compiles `$#` and an array built from positional
# params, but `shift` really does rewrite argv in place, so this loop
# walks the list and stops at the first empty slot. An unknown flag is
# skipped, as it always was.
ff_frame_file=""
ff_frame_3d_file=""
ff_frame_n=1
fbv_arg=""
cl_i=0
while [ "$cl_i" -lt 64 ]; do
  cl_i=$((cl_i + 1))
  case $1 in
    "")
      break ;;
    --sounds)
      if [ "$2" = "bash" ]; then SOUND_MODE=bash; fi
      shift; shift ;;
    --sound)
      if [ "$2" = "bash" ]; then SOUND_MODE=bash; fi
      shift; shift ;;
    --demo)
      demo=1
      shift ;;
    --music)
      MUSIC=1
      shift ;;
    --no-music)
      MUSIC=0
      shift ;;
    --first-frame)
      ff_frame_file=$2
      shift; shift ;;
    --ff-frame)
      ff_frame_file=$2
      ff_frame_n=$3
      shift; shift; shift ;;
    --first-frame-3d)
      ff_frame_3d_file=$2
      shift; shift ;;
    --view)
      fbv_arg=$2
      shift; shift ;;
    *)
      shift ;;
  esac
done
# `--first-frame FILE` — dump frame 1 as P6 and quit: after the first
# loop iteration's rb_present, rb_dump_ppm to FILE and set quit. Same
# determinism contract as the oracle/fb0 flags (same seed, no input, no
# menu), so the three frame-1 files diff pixel-for-pixel.
# ─── surface geometry: the simple framebuffer is CONFIGURABLE ─────────
# The WebGL build resolves its canvas at runtime: the DISPLAY row asks the
# device for a size and then READS THE SIZE BACK, because the canvas is
# the truth. The simple framebuffer follows the same rule — the geometry
# in precedence order is
#   1. $FB0_GEOM=WxH   the geometry the framebuffer node actually has.
#                      `--publish-fb0` sizes the node with this same
#                      variable, so "write 800x600 pixels into a 320x240
#                      node" is refused instead of smeared.
#   2. --view WxH      an exact surface request
#   3. --view <width>  the JS DISPLAY ladder (320/480/600/720/1080/1440)
#   4. 320x240         the rasterizer's measured size (the default)
# AUTO/FULL have no window to interrogate here, so they mean "the node's
# own geometry": 320x240 unless (1) says otherwise.
fbd_w=0               # $FB0_GEOM width (0 = not given)
fbd_h=0               # $FB0_GEOM height
fbd_bad=0             # 1 = a malformed/oversized $FB0_GEOM was refused
fbv_w=0               # --view WxH width (0 = not given)
fbv_h=0               # --view WxH height
if [ "${FB0_GEOM:-}" != "" ]; then
  fbg=$FB0_GEOM
  case $fbg in
    *x*)
      fbd_w=${fbg%x*}
      fbd_h=${fbg#*x}
      ;;
    *)
      fbd_bad=1
      ;;
  esac
fi
# the surface must fit the size buffers: 4 digits per side (disp_w/disp_h
# are 5-byte strings on the C path). The 1024-ROW ceiling belongs to
# RFB_ROWS, the bash rasterizer's row store, which the default `pixels`
# draw backend builds; the `blocks` backend draws straight into the C
# surface (fb_open → calloc(w*h*4), no row cap), so Full HD (1080 rows)
# is a legal blocks surface — capping it there was the reason 1920x1080
# silently fell back to 320x240. An impossible request is refused LOUDLY.
case ${MIMECROFT_DRAW:-pixels} in
  pixels) fb_maxh=1024 ;;
  *)      fb_maxh=2160 ;;
esac
if [ "$fbd_w" -gt 0 ]; then
  case $fbd_w in ''|*[!0-9]*) fbd_bad=1 ;; esac
  case $fbd_h in ''|*[!0-9]*) fbd_bad=1 ;; esac
  if [ "$fbd_w" -gt 4096 ]; then fbd_bad=1; fi
  if [ "$fbd_h" -gt $fb_maxh ]; then fbd_bad=1; fi
fi
if [ "$fbd_bad" -eq 1 ]; then
  # report and fall back to the default surface — a geometry nobody can
  # honour is refused, never half-adopted
  echo "  fb0: ignoring FB0_GEOM='$fbg' (want WxH with W<=4096, H<=$fb_maxh)"
  fbd_w=0
  fbd_h=0
fi
# `--view WxH` is an exact surface; `--view <width>` picks a preset, which
# also keeps disp_size (and therefore the menu's DISPLAY row) coherent.
# `fbv_arg` is the value the CLI loop above captured, so --view may appear
# anywhere in the argument list.
if [ "$fbv_arg" != "" ]; then
  case $fbv_arg in
    *x*)
      fbv_w=${fbv_arg%x*}
      fbv_h=${fbv_arg#*x}
      case $fbv_w in ''|*[!0-9]*) fbv_w=0 ;; esac
      case $fbv_h in ''|*[!0-9]*) fbv_h=0 ;; esac
      if [ "$fbv_w" -gt 4096 ]; then fbv_w=0; fi
      if [ "$fbv_h" -gt $fb_maxh ]; then fbv_h=0; fi
      if [ "$fbv_w" -eq 0 ]; then
        echo "  fb0: ignoring --view '$fbv_arg' (want WxH with W<=4096, H<=$fb_maxh)"
        fbv_h=0
      fi
      ;;
    320)  disp_size=0 ;;
    480)  disp_size=1 ;;
    600)  disp_size=2 ;;
    720)  disp_size=3 ;;
    1080) disp_size=4 ;;
    1440) disp_size=5 ;;
    *)    disp_size=6 ;;
  esac
fi
# ── opt-in render-scale cap (MIMECROFT_CANVAS_MAX=WxH) ────────────────
# play.sh --max-render WxH (or the env var set directly) asks for the
# RENDER surface (S_w/S_h, the GPU runner extent, the WSI swapchain
# extent) to be min(requested/window, cap). The fbwin WINDOW request
# stays at the requested size; the runtime caps the surface, and the
# presenter scales the smaller surface up to the window.
_cmax=${MIMECROFT_CANVAS_MAX:-}
cmax_w=0
cmax_h=0
case $_cmax in
  *x*)
    cmax_w=${_cmax%x*}
    cmax_h=${_cmax#*x}
    case $cmax_w in ''|*[!0-9]*) cmax_w=0 ;; esac
    case $cmax_h in ''|*[!0-9]*) cmax_h=0 ;; esac
    ;;
esac
anim=0              # 1 while an action glides the camera
precache_done=0     # the background sound pre-cache spawns once per session
anim_t0=0           # wall-clock ms when the current glide started
afr=(0 0)           # anim frame counters: [0]=frames rendered, [1]=sleep µs
swr=(0 0)           # crawl sway offset: [0]=x milli, [1]=z milli (0 0 = no sway)
                    # (array — the transpiler desyncs scalar anim vars)
ANIM_MS=200         # each action completes in 0.2s of wall time
game_speed=100       # player speed as % of normal (100=normal, 10=10%, 5=5% — the settings menu's GAME SPEED item)
vsync=1              # vsync: ON = one frame per display refresh (60Hz — the swap's requestAnimationFrame
                      # presents at the refresh; the CPU budget is the same 10ms for ON and OFF, since the
                      # rAF is the real pacing — the old 16.7ms sleep budget double-paced and missed slots
                     # short sleeps, so the leftover is a REAL ≥4ms sleep and every frame paints);
                     # OFF = the legacy 100fps cap (10ms budget + the clamped minimum-yield fallback)
ANIM_MS_CROUCH=400  # a move through a 1-tall (mined) passage — half speed
anim_ms=200         # the CURRENT glide's duration (moves slow when crouched)
crouched=0          # 1 when the ceiling overhead is low — the eye ducks
an=(0 0 0 0 0 0)   # the glide state: an[0..2]=start x/z/yaw, an[3..5]=target (an ARRAY — the transpiled lift desyncs scalar anim vars; arrays stay store-consistent)
anim_ayd=0
pending_key=""        # one non-turn key consumed during a glide, applied when it ends
turn_held_frame=-100  # last frame a rotate key was seen (key-repeat coalescing)
anim_kind=0           # 1 = the current glide is a quarter turn
anim_turn_tt=0        # its direction (1=right, 3=left)
fps=0               # rendered frames/sec (measured over ~10-frame windows)
fps_t0=0
fps_rendered=0
cfps=0              # CPU frames/sec (60 / cpu_time_for_last_60_frames)
afps=0              # ACTIVE frames/sec (frames / (wall time - sleep time))
muzzle=0            # muzzle-flash lifetime (loop frames remaining)
flash_done=0        # the frame the flash expires: forces one clear render
# (the retained back buffer would otherwise keep showing the last flash
# frame until the next camera move — the flash "sticks" on a static view)
dpyw_raw_ms=0       # unwrapped yaw arc (can be negative) for the radar
# triangle to take the short path while the shader uniform stays positive
seed=20240812

# ─── Shared helper outputs (set by the helpers below, read by caller
#     immediately after the call — never reused as scratch by the helper):
#     gv=cell value  bh=block hits  h=hardness  cr/cg/cb=colour
#     mf=1 if mime at cell  mt=mime type  rv=random  av=abs  cs=can step
# ────────────────────────────────────────────────────────────────────
rand() { rd_m=$1; seed=$(((seed * 48271) % 2147483647)); rv=$((seed % rd_m)); }

abs() { ab_v=$1; if [ "$ab_v" -lt 0 ]; then ab_v=$((0 - ab_v)); fi; av=$ab_v; }

# 3D-view invalidation: the rendered view is a pure function of the
# camera cell/yaw/crouch + the map + the mime positions. map_ver bumps
# on every cell write (mining/destruction), mimes_ver on every mime
# move/die — the loop caches the previous view and skips the full
# re-render when nothing the 3D shows changed.
map_ver=0
mimes_ver=0
prev_view_key=""
cached_blk_p=""
cached_blk_bin=0
render_reuse_world=0

# cell access — the flat index (y*CELLS + z*MAP_W + x) is computed by
# the caller and passed as an ARG to the store helpers. `$1` arg copies
# are always runtime-store writes, so `map[$mi]` reads them back
# correctly; a plain `idx=$((…))` can be hoisted into a JS `let` the
# store-read string can't see, and `idx=$(fn …)` command substitution
# hits a broken captureSync in the shell's transpiler — arguments dodge
# both traps.
map_set() { mi=$1; mv=$2; map[$mi]=$mv; bhp[$mi]=0; map_ver=$((map_ver + 1)); }
map_get() { gi=$1; gv=${map[$gi]}; }
bhp_get() { gi=$1; bh=${bhp[$gi]}; }
bhp_inc() { gi=$1; old=${bhp[$gi]}; bhp[$gi]=$((old + 1)); }

set_cell() { a=$1; b=$2; c=$3; v=$4; idx=$((b * CELLS + c * MAP_W + a)); map_set $idx $v; }
get_cell() { a=$1; b=$2; c=$3; idx=$((b * CELLS + c * MAP_W + a)); map_get $idx; }
get_bhp() { a=$1; b=$2; c=$3; idx=$((b * CELLS + c * MAP_W + a)); bhp_get $idx; }
add_bhp() { a=$1; b=$2; c=$3; idx=$((b * CELLS + c * MAP_W + a)); bhp_inc $idx; }

# block hardness by type (hits to destroy)
hardness() { hd_t=$1; case $hd_t in
  2) h=2 ;;
  3) h=3 ;;
  5) h=2 ;;
  6) h=2 ;;
  *) h=1 ;;
esac; }

block_color() { bc_t=$1; case $bc_t in
  1) cr=0.55; cg=0.35; cb=0.20 ;;
  2) cr=0.55; cg=0.55; cb=0.58 ;;
  3) cr=0.55; cg=0.50; cb=0.70 ;;
  4) cr=0.95; cg=0.75; cb=0.10 ;;
  5) cr=0.20; cg=0.85; cb=0.85 ;;
  6) cr=0.85; cg=0.15; cb=0.20 ;;
  7) cr=1.00; cg=1.00; cb=1.00 ;;   # the treasure chest — white tint so the chest texture shows
  *) cr=1.00; cg=1.00; cb=1.00 ;;
esac; }

mime_color() { mc_t=$1; case $mc_t in
  1) cr=0.95; cg=0.55; cb=0.15 ;;
  2) cr=0.20; cg=0.75; cb=0.25 ;;
  3) cr=0.65; cg=0.65; cb=0.65 ;;
  4) cr=0.90; cg=0.90; cb=0.90 ;;
  *) cr=1.00; cg=0.00; cb=0.00 ;;
esac; }

# ─── sound: two backends, switched by SOUND_MODE / --sounds ───────
# notes (default): each play() call is one fb_note oscillator blip
# ("C3 0.05"). bash: the note call stands in for a sample-accurate
# sound from examples/sounds/sound-*.sh — the game maps it to a sound
# name, runs the generator through the REAL /bin/bash once, caches
# its TSV in /tmp, then hands it to fb_samples (which decodes the
# int16 list and plays it as a buffer). A box with no sound card is
# not an error: fb_note/fb_samples return 0 and the game runs silent.
#
# note → sound name. Multi-note licks (the treasure fanfare, the
# shatter) are ONE bash sound — their extra notes map to "-" = skip
# (the sample already contains them). "" = no bash sound → fall back
# to the note.
snd_of_note() { sn_n=$1
  case $sn_n in
    "G5 0.08") snd="kill" ;;
    "C3 0.15") snd="damage" ;;
    "D2 0.06") snd="shoot" ;;
    "G2 0.10") snd="thud" ;;
    "E3 0.06") snd="break" ;;
    "C3 0.05") snd="hit" ;;
    "C4 0.12") snd="shatter" ;;
    "E2 0.18") snd="-" ;;
    "C5 0.10") snd="treasure" ;;
    "E5 0.10") snd="-" ;;
    "G5 0.15") snd="-" ;;
    *) snd="" ;;
  esac
}

# block id → sound-hit.sh material (stone dirt wood gold gem): mining a
# maze of different blocks *sounds* different in bash mode
block_material() { bm_t=$1
  case $bm_t in
    1) bm="dirt" ;;
    4) bm="gold" ;;
    5) bm="gem" ;;
    6) bm="gem" ;;
    *) bm="stone" ;;
  esac
}

# run one bash-generated sound. First use of a sound (or hit material)
# generates its TSV via /bin/bash and caches it in /tmp (the cache key
# is the name, so a settings change doesn't regenerate); every play
# hands the cached payload to fb_samples. sound-lib.sh is staged
# beside the generated scripts in /tmp so their $(dirname "$0")
# sources resolve through the real bash's VFS bridge.
#
# cache_sound is the SHARED generator — play_sound calls it lazily on
# first play, and precache_sounds (below) warms the SAME /tmp cache in
# the background as soon as bash sounds are enabled, so the first play
# is a cache hit instead of a ~20s generator run.
cache_sound() { cs_name=$1
  if [ "$cs_name" = "-" ] || [ "$cs_name" = "" ]; then return; fi
  if [ -f /tmp/mimecroft-snd-$cs_name.tsv ]; then return; fi
  # stage the generator: the lib is PREPENDED to the sound script with
  # its sourcing block dropped (the transpiler can't share native locals
  # across a `.` boundary yet, so the lib is inlined into ONE chunk).
  # The staged file is also valid bash, so host bash runs it identically.
  cs_base=$cs_name
  # the material name ("stone"/"dirt"/...) that sound-hit.sh branches on.
  # The initializer is a PADDED STRING: a bare `cs_mat=""` emits
  # `char cs_mat[1]`, so the very next `cs_mat=${cs_name#hit-}` was
  # truncated to one byte and EVERY bash-mode hit played as the empty
  # material (the whole material ladder collapsed to one sound).
  cs_mat="........"
  case $cs_name in
    hit-*) cs_base="hit"; cs_mat=${cs_name#hit-} ;;
  esac
  if [ ! -f /tmp/sound-$cs_base.sh ]; then
    sl_x=$(cat /examples/sounds/sound-lib.sh)
    ss_x=$(cat /examples/sounds/sound-$cs_base.sh)
    ss_pre=${ss_x%%sl_dir=*}
    # strip through the CLOSING quote of the `. "$sl_dir/sound-lib.sh"`
    # line (the pattern includes the `"` — a separate `#\"` strip is
    # mis-transpiled in sequence)
    ss_post=${ss_x##*sound-lib.sh\"}
    # the lib read strips trailing newlines — keep one between the
    # inlined lib and the script (a glued `}#!` breaks both parsers)
    echo "$sl_x
$ss_pre$ss_post" > /tmp/sound-$cs_base.sh
  fi
  if [ "$cs_mat" != "" ]; then
    cs_x=$(bash /tmp/sound-$cs_base.sh --tsv --material $cs_mat)
  else
    cs_x=$(bash /tmp/sound-$cs_base.sh --tsv)
  fi
  cs_hdr=${cs_x%%	*}
  if [ "$cs_hdr" != "#sound" ]; then return; fi
  echo "$cs_x" > /tmp/mimecroft-snd-$cs_name.tsv
}

# ── sound: the async fbsound DEVICE, not a per-event player ──────────
# Every play funnels into the runtime's sound device (runtime/fbsound.c):
#   fb_note NAME SECS   one oscillator voice, synthesised by the device
#   fb_samples PAYLOAD  a cached generator TSV played as-is
# Both QUEUE and return: the blocking ALSA write and the synthesis-parser
# work run on the device's own playback thread. This is what removes the
# per-effect stall — the previous path synthesised the waveform in bash
# and then ran `aplay` (or ffplay) SYNCHRONOUSLY on the frame thread, so a
# 150ms blip stopped the game for 150ms. It also means an effect is NO
# process at all: nothing to reap, nothing to leak, and no player left
# running after the effect or after a quit.
#
# Notes (the default mode) are the device's own oscillator; the note NAME
# and duration go through verbatim, so the pitch stays the device's
# transcription (fbsound.c's note table), not a second synthesiser here.
# Bash mode hands the cached generator payload to fb_samples; the device
# parses it on the playback side. A box with no sound card is not an
# error: fb_note/fb_samples return 0 and the game runs silent.
# ─── background sound pre-cache ───────────────────────────────────
# As soon as bash sounds are enabled (the settings menu's SOUND MODE
# row → BASH, or `--sounds bash`), warm the /tmp sound cache in the
# background so the FIRST play of each sound is instant — the treasure
# generator is ~10K samples, ~20s of real-bash-wasm time, and the hit
# MATERIAL ladder adds five more generators. cache_sound is idempotent
# (skips existing cache files), so re-runs and mid-list plays are
# no-ops; the order puts the sounds the game plays first (the opening
# shot hits the obsidian border → thud; the first blocks mined are the
# hit materials) ahead of the long ones. treasure/shatter jump right
# after the hit materials: the FIRST claim/shatter plays the treasure
# sound then, and a COLD cache would otherwise run the ~10K-sample
# generator inside the game loop (a multi-second freeze that stalls
# every swap and lets the keyboard-capture window expire mid-game).
PRECACHE_N=15
PRECACHE_LIST=(hit hit-stone hit-dirt hit-wood hit-gold hit-gem treasure shatter thud break shoot walk damage kill mime)
precache_sounds() {
  pc_i=0
  while [ "$pc_i" -lt "$PRECACHE_N" ]; do
    cache_sound ${PRECACHE_LIST[$pc_i]}
    pc_i=$((pc_i + 1))
  done
}

# play_sound NAME: queue one cached bash-generated sound. Sets ps_hit=1
# when the buffer was queued; 0 means the cache is cold and the caller
# should fall back to the device oscillator. It NEVER generates a sound
# here: the generator is a real-bash run that takes seconds, and running
# it on the frame thread is exactly the freeze this path removes. A cold
# cache asks the SHARED pre-cache worker once (it is idempotent) and the
# current effect plays as a note instead of waiting.
play_sound() { ps_name=$1
  ps_hit=0
  if [ "$ps_name" = "-" ] || [ "$ps_name" = "" ]; then return 0; fi
  ps_f=/tmp/mimecroft-snd-$ps_name.tsv
  if [ -s "$ps_f" ]; then
    ps_pcm=$(cat "$ps_f")
    fb_samples "$ps_pcm"
    ps_hit=1
    return 0
  fi
  if [ "$precache_done" -eq 0 ]; then
    precache_done=1
    precache_sounds &
  fi
  return 0
}

play() { pl_note=$1; pl_mat=$2
  # the settings menu is silent — the AI preview runs the game behind it,
  # and its sounds (or a stray claim) must not leak into the menu
  if [ "$menu_active" -eq 1 ]; then return; fi
  if [ "$sound" -eq 1 ]; then
    if [ "$SOUND_MODE" = "bash" ]; then
      snd_of_note "$pl_note"
      # "-" is a note a multi-note sample already contains: skip it.
      if [ "$snd" = "-" ]; then return; fi
      ps_hit=0
      if [ "$snd" = "hit" ] && [ "$pl_mat" != "" ]; then
        play_sound "hit-$pl_mat"
      elif [ "$snd" != "" ]; then
        play_sound $snd
      fi
      # a queued sample is the whole sound; a cold cache or "no bash sound
      # for this note" falls through to the device oscillator below.
      if [ "$ps_hit" -eq 1 ]; then return; fi
    fi
    # the note arrives as "NAME SECS" ("C3 0.15") — the device takes the
    # name and the duration as separate arguments and QUEUES the voice.
    pl_name=${pl_note%% *}
    pl_secs=${pl_note#* }
    fb_note "$pl_name" $pl_secs
  fi
}

# ─── mood music: cavegen as a detached, FIFO-driven child ───────────
# The engine (examples/foley/cavegen.sh play) owns all synthesis and its
# own audio player. The game writes ONE command line per state change:
#   mood spooky|happy|danger · injured on|off · drop · quit
# A FIFO is used because cavegen's play mode reads commands from stdin.
# A separate `sleep 86400 > FIFO` holds the write end open: without it
# cavegen sees stdin EOF between commands and quits. Everything runs in
# a real /bin/sh child so the game's own shell/transpiler never has to
# open a blocking FIFO. The launcher also starts an orphan guard that
# kills both helpers ~2 s after this game process disappears.
#
# music_send is non-blocking in practice: it checks the recorded engine
# pid first, and wraps the FIFO write in `timeout 1` (when available) so
# an engine that dies between the check and the write cannot wedge the
# frame loop. Writes are tiny and only happen on a mood transition.
music_send() { ms_line=$1
  if [ ! -p "$music_fifo" ]; then return; fi
  if [ -f "$music_pid_file" ]; then
    ms_mp=$(cat "$music_pid_file" 2>/dev/null)
    if [ "$ms_mp" = "" ]; then return; fi
    # pid file: "<group> <engine> <holder>"
    ms_rest=${ms_mp#* }
    ms_e=${ms_rest%% *}
    if [ "$ms_e" = "" ]; then return; fi
    if kill -0 "$ms_e" 2>/dev/null; then
      if [ "$music_has_timeout" -eq 1 ]; then
        timeout 1 sh -c 'printf "%s\n" "$1" > "$2"' sh "$ms_line" "$music_fifo" >/dev/null 2>&1
      else
        sh -c 'printf "%s\n" "$1" > "$2"' sh "$ms_line" "$music_fifo" >/dev/null 2>&1
      fi
    fi
  fi
}

music_start() {
  if [ "$MUSIC" -ne 1 ]; then return; fi
  if [ "$music_started" -eq 1 ]; then return; fi
  # engine: MIMECROFT_MUSIC_ENGINE (explicit) wins; otherwise the
  # examples dir play.sh exports, then a couple of cwd-relative guesses.
  ms_eng="${MIMECROFT_MUSIC_ENGINE:-}"
  ms_custom=0
  if [ "$ms_eng" != "" ]; then
    ms_custom=1
  else
    if [ "${MIMECROFT_EXAMPLES:-}" != "" ]; then
      ms_eng="${MIMECROFT_EXAMPLES}/foley/cavegen.sh"
    elif [ -f "examples/foley/cavegen.sh" ]; then
      ms_eng="examples/foley/cavegen.sh"
    elif [ -f "./bash-o4/examples/foley/cavegen.sh" ]; then
      ms_eng="./bash-o4/examples/foley/cavegen.sh"
    fi
  fi
  if [ "$ms_eng" = "" ] || [ ! -f "$ms_eng" ]; then
    echo "  music: cavegen not found (set MIMECROFT_MUSIC_ENGINE) — staying silent"
    MUSIC=0
    return
  fi
  if [ "$music_has_setsid" -eq 0 ]; then
    echo "  music: setsid not found (needed for a clean engine tree) — staying silent"
    MUSIC=0
    return
  fi
  # the real engine needs one of the players its play mode supports
  # (aplay/ffplay/mpv). A custom/fake engine does not, so skip the gate.
  if [ "$ms_custom" -eq 0 ]; then
    ms_player=0
    if command -v aplay >/dev/null 2>&1; then ms_player=1; fi
    if command -v ffplay >/dev/null 2>&1; then ms_player=1; fi
    if command -v mpv >/dev/null 2>&1; then ms_player=1; fi
    if [ "$ms_player" -eq 0 ]; then
      echo "  music: no audio player (aplay/ffplay/mpv) — staying silent"
      MUSIC=0
      return
    fi
  fi
  music_engine=$ms_eng
  music_fifo="/tmp/mimecroft-music-$$.fifo"
  music_pid_file="/tmp/mimecroft-music-$$.pid"
  music_log="/tmp/mimecroft-music-$$.log"
  rm -f "$music_fifo" "$music_pid_file" "$music_log"
  # Detached launcher in its own session. $1..$5 are passed AFTER the
  # sh -c text so the outer shell never has to touch a FIFO. The `&`
  # inside this child returns control to the game immediately (the whole
  # sh -c exits). GROUP=$$ is the session/process-group id music_stop
  # signals; the guard shares that session, so a group kill aimed at the
  # GAME cannot take the guard with it.
  setsid /bin/sh -c '
set -u
FIFO=$1
PIDF=$2
LOG=$3
ENG=$4
PARENT=$5
GROUP=$$
rm -f "$FIFO" "$PIDF"
mkfifo "$FIFO" || exit 1
sleep 86400 >"$FIFO" </dev/null 2>/dev/null &
HOLDER=$!
"$ENG" play >"$LOG" 2>&1 <"$FIFO" &
ENGINE=$!
printf "%s %s %s\n" "$GROUP" "$ENGINE" "$HOLDER" >"$PIDF"
# orphan guard: the game died without music_stop (crash/SIGKILL). It is
# in the engine session, so even a group TERM to the game does not kill
# it. Remove the bookkeeping first, then kill the whole session.
if kill -0 "$PARENT" 2>/dev/null; then
  ( while kill -0 "$PARENT" 2>/dev/null; do sleep 2; done
    rm -f "$FIFO" "$PIDF" "$LOG"
    kill -TERM "-$GROUP" 2>/dev/null ) </dev/null >/dev/null 2>&1 &
fi
exit 0' sh "$music_fifo" "$music_pid_file" "$music_log" "$music_engine" "$$"
  ms_mp=$(cat "$music_pid_file" 2>/dev/null)
  if [ "$ms_mp" = "" ]; then
    echo "  music: engine failed to start — staying silent"
    MUSIC=0
    rm -f "$music_fifo" "$music_log"
    return
  fi
  music_started=1
  music_mood=""
  music_mood_frame=-100000
  music_injured=-1
  music_happy_until=0
  music_drop_frame=-100000
  echo "  music: cavegen ambience on ($music_engine)"
  music_tick
}

music_stop() {
  if [ "$music_started" -ne 1 ]; then return; fi
  music_started=0
  if [ -p "$music_fifo" ]; then music_send "quit"; fi
  if [ -f "$music_pid_file" ]; then
    ms_mp=$(cat "$music_pid_file" 2>/dev/null)
    if [ "$ms_mp" != "" ]; then
      # "<group> <engine> <holder>" — the group signal takes the engine,
      # its player/synth children AND the guard in one shot
      ms_g=${ms_mp%% *}
      ms_rest=${ms_mp#* }
      ms_e=${ms_rest%% *}
      if [ "$ms_g" != "" ] && [ "$ms_g" != "$ms_mp" ]; then
        kill -TERM "-$ms_g" 2>/dev/null
      fi
      kill "$ms_e" 2>/dev/null
    fi
  fi
  rm -f "$music_fifo" "$music_pid_file"
  if [ "${MIMECROFT_MUSIC_DEBUG:-}" != "1" ]; then rm -f "$music_log"; fi
}

# calm the engine while a menu/popup is up; music_tick restores the
# state-driven mood after it closes
music_duck() {
  if [ "$music_started" -ne 1 ]; then return; fi
  music_send "injured off"
  music_injured=0
  if [ "$music_mood" != "spooky" ]; then
    music_send "mood spooky"
    music_mood="spooky"
    music_mood_frame=$frame
  fi
}

# force a mood for a popup (bypasses the change cooldown)
music_force_mood() { mfm_mood=$1
  if [ "$music_started" -ne 1 ]; then return; fi
  if [ "$mfm_mood" != "$music_mood" ]; then
    music_send "mood $mfm_mood"
    music_mood=$mfm_mood
    music_mood_frame=$frame
  fi
}

# a single accent drop at a discrete event, rate-limited (cavegen has
# its own ambient drop scheduler; this only marks level/treasure beats)
music_event_drop() {
  if [ "$music_started" -ne 1 ]; then return; fi
  med_gap=$((frame - music_drop_frame))
  if [ "$med_gap" -lt 480 ]; then return; fi
  music_send "drop"
  music_drop_frame=$frame
}

# per-loop-iteration state check. Cheap: mime_count <= MIME_CAP and it
# writes ONLY on a change (plus a ~0.5 s cooldown on mood changes so a
# MIME pacing the 3-cell boundary cannot thrash the 2 s crossfade).
music_tick() {
  if [ "$MUSIC" -ne 1 ]; then return; fi
  if [ "$music_started" -ne 1 ]; then return; fi
  mt_near=0
  if [ "$MIMES_ON" -eq 1 ]; then
    mt_i=0
    while [ "$mt_i" -lt "$mime_count" ]; do
      mt_mx=${mx[$mt_i]}
      mt_mz=${mz[$mt_i]}
      mt_d=$((mt_mx - px)); abs $mt_d; mt_dx=$av
      mt_d=$((mt_mz - pz)); abs $mt_d; mt_dz=$av
      mt_dist=$((mt_dx + mt_dz))
      if [ "$mt_dist" -le 3 ]; then mt_near=1; fi
      mt_i=$((mt_i + 1))
    done
  fi
  mt_hp3=$((hp * 3))
  mt_mood="spooky"
  if [ "$mt_hp3" -le "$maxhp" ] || [ "$license" -le 1 ] || [ "$mt_near" -eq 1 ]; then
    mt_mood="danger"
  elif [ "$frame" -lt "$music_happy_until" ]; then
    mt_mood="happy"
  fi
  if [ "$mt_mood" != "$music_mood" ]; then
    mt_gap=$((frame - music_mood_frame))
    if [ "$mt_gap" -ge 30 ]; then
      music_send "mood $mt_mood"
      music_mood=$mt_mood
      music_mood_frame=$frame
    fi
  fi
  mt_hp2=$((hp * 2))
  mt_inj=0
  if [ "$hp" -gt 0 ] && [ "$mt_hp2" -le "$maxhp" ]; then mt_inj=1; fi
  if [ "$mt_inj" -ne "$music_injured" ]; then
    if [ "$mt_inj" -eq 1 ]; then
      music_send "injured on"
    else
      music_send "injured off"
    fi
    music_injured=$mt_inj
  fi
}


# ─── keyboard: the native fb0 input device ───────────────────────────
# On the WebGL path the game read its queued keys with
# `cat /dev/webgl/key`, which returned the multi-character key NAMES
# ("ArrowLeft", "space", ...). The native device hands back ONE key per
# call, named the way fbinput.c/fbwin.c translate it:
#
#     w a s d q e r f 1..5  ·  h=LEFT  l=RIGHT  i=UP  k=DOWN
#     " "=SPACE  "\n"=ENTER  .=ESC (the window maps Escape to the game's
#     own quit key)
#
# key_name translates those back to the names the game's own `case`
# blocks already match. IT IS A PER-CALLER CAPTURE — `sm_keys=$(key_name)`
# — and not a function that writes a shared global, and that is a
# language-discipline requirement, not a style choice: a global first
# assigned an empty literal inside a function is emitted as a FIXED
# char[1] buffer, so every longer value written into it is truncated to
# a single byte (measured: `sm_keys=$keys` became
# `strncpy(sm_keys, keys, 1); sm_keys[0]=0`, and `q` never matched `*q*`).
# A capture assigns a freshly strdup'd string — exactly what the original
# `x=$(cat /dev/webgl/key)` did.
#
# The queue file is a PARAMETER, not an env var: a transpiled program's
# `export` never reaches a C device (see fbinput.h), and with FB_KEYS
# unset the device falls back to evdev / the window.
# the scripted key queue. $MIMECROFT_KEYS overrides it, and an EMPTY
# value means "no key file" — fb_input_line then reads a real keyboard
# (the X window / evdev / the tty), which is what an interactive FBWIN=1
# run wants. The default file keeps a scripted run reproducible.
#
# THE QUEUE IS TRUNCATED AT STARTUP, and that is not tidiness. It used
# to be created only when missing, so a file left by a PREVIOUS run was
# inherited whole: its unconsumed tail was fed to the next run, one key
# per frame. A leftover queue ending in `q` therefore quit the game the
# moment the new run reached that entry — a 7-frame game that reported
# "Quit at level 1" with hp/mimes/score all untouched, which reads
# exactly like the game ending by itself. It never was: the game obeyed
# an old session's keystrokes. Truncating makes every run start from an
# empty queue, so the only keys a run sees are the ones it was given.
# the scripted key queue (one key per line — blank line = blank key,
# a trailing partial line counts). $MIMECROFT_KEYS overrides it, and an
# EMPTY value means "no keyboard" (silent). There is no window, evdev
# or tty keyboard on the simple-fb path: an interactive run feeds keys
# by appending to the file (e.g. `echo w >> "$MIMECROFT_KEYS"`).
#
# THE QUEUE IS TRUNCATED AT STARTUP (see the old comment kept below in
# spirit): a file left by a PREVIOUS run would otherwise be inherited
# whole and its unconsumed tail fed to the next run, one key per frame.
# NOTE: $MIMECROFT_KEYS is READ-ONLY here. A variable that is ever
# assigned anywhere in the script never sees its environment value
# (measured: assigned names come pre-seeded, shadowing getenv — neither
# `X="${X:-d}"` nor read-then-assign works). The resolved path lives in
# RB_KEYS_FILE, which has no environment binding to shadow.
if [ "$MIMECROFT_KEYS" = "" ]; then RB_KEYS_FILE=/tmp/mimecroft-keys; else RB_KEYS_FILE=$MIMECROFT_KEYS; fi
if [ "$RB_KEYS_FILE" != "" ]; then
  : > "$RB_KEYS_FILE"
fi
# Read ONE key from the scripted queue, head-first: take the first
# line and rewrite the file with the rest, so an external writer
# appending mid-run is picked up on later frames. Empty/missing file =
# no key (the loop keeps drawing while it waits — same contract the
# device's EOF-retry gave). Keys come back in the device's old
# vocabulary (w/a/s/d/q/e/r/f 1..5, h/l/i/k for the arrows, " ", a
# blank line for ENTER, "." for Escape), so the case arms below are
# byte-identical to the device era.
# Costs forks only while keys are queued: the `-s` guard below is a
# builtin, so an empty queue costs nothing per frame.
KF_TMP=/tmp/mimecroft-keys.tmp
key_next() {
  # single-exit shape: early `return 1` paths left kn_line STALE (the
  # last key repeated forever — measured). The flag selects the exit
  # code at the end; kn_line is "" unless a line was actually taken.
  kn_line=""
  kn_ok=0
  if [ "$RB_KEYS_FILE" != "" ]; then
    if [ -s "$RB_KEYS_FILE" ]; then
      kn_line=$(head -n 1 "$RB_KEYS_FILE")
      tail -n +2 "$RB_KEYS_FILE" > "$KF_TMP"
      cat "$KF_TMP" > "$RB_KEYS_FILE"
      kn_ok=1
    fi
  fi
  # THE WINDOW (only when the file had nothing). fbwin's key queue is the
  # human, the file is the script, and the FILE WINS: a --demo run or a
  # keyed regression must behave identically with or without a window, and
  # its scripted sequence must never be interleaved with stray X events.
  # With no window open fb_window_key returns "" for the price of one
  # call, so the file path pays nothing for this.
  if [ "$kn_ok" -eq 0 ]; then
    knw=$(fb_window_key)
    if [ "$knw" != "" ]; then
      kn_line=$knw
      kn_ok=1
    fi
  fi
  if [ "$kn_ok" -eq 1 ]; then return 0; else return 1; fi
}
key_name() {
  # ONE echo per branch, and NO intermediate variable: a global first
  # assigned an empty literal inside a function is emitted as a fixed
  # char[1], so `kn="ArrowLeft"` becomes `assert(strlen("ArrowLeft")<=0);
  # strncpy(kn,"ArrowLeft",1)` — which both aborts in a debug build and
  # truncates to one byte otherwise. Returning the value on stdout (the
  # capture is in-process, `_sh_capture_fn`) sidesteps the fixed buffer.
  rk=""
  key_next
  rk=$kn_line
  case $rk in
    h) echo "ArrowLeft" ;;
    l) echo "ArrowRight" ;;
    i) echo "ArrowUp" ;;
    k) echo "ArrowDown" ;;
    " ") echo "space" ;;
    "
") echo "Enter" ;;
    ".") echo "Escape" ;;
    # w a s d q e r f 1..5 are ALREADY the game's own names — pass them
    # through. Without this the quit key `q` fell through to the empty
    # string and the game could never be quit.
    *) echo "$rk" ;;
  esac
}
# drop any keys queued so far (so the death popup pauses for a fresh
# keypress instead of being dismissed instantly by the keystroke that
# killed the player). File only — there is no window queue to drain.
clear_keys() {
  if [ "$RB_KEYS_FILE" != "" ]; then
    : > "$RB_KEYS_FILE"
  fi
}

# ─── Mimes ───────────────────────────────────────────────────────────
mime_at() { ma_a=$1; ma_b=$2; mf=0; mt=0
  mli=$((ma_b * MAP_W + ma_a))
  ma_mi=${mime_lookup[$mli]}
  if [ "$ma_mi" -ge 0 ]; then mf=1; mt=${mtype[$ma_mi]}; fi
}

kill_mime_at() { ka_a=$1; ka_b=$2; ka_i=0
  mimes_ver=$((mimes_ver + 1))
  while [ "$ka_i" -lt "$mime_count" ]; do
    ka_ex=${mx[$ka_i]}
    ka_ez=${mz[$ka_i]}
    if [ "$ka_ex" -eq "$ka_a" ] && [ "$ka_ez" -eq "$ka_b" ]; then
      ka_type=${mtype[$ka_i]}
      ka_type_name=${MIME_TYPES[$ka_type]}
      score=$((score + 5))
      ka_last=$((mime_count - 1))
      mx[$ka_i]=${mx[$ka_last]}
      mz[$ka_i]=${mz[$ka_last]}
      my[$ka_i]=${my[$ka_last]}
      mtype[$ka_i]=${mtype[$ka_last]}
      mhp[$ka_i]=${mhp[$ka_last]}
      # the radar/label prev cells move with the swapped mime
      rmx[$ka_i]=${rmx[$ka_last]}
      rmz[$ka_i]=${rmz[$ka_last]}
      # the cell→mime lookup: the dead cell empties; if the swapped
      # mime is a DIFFERENT one, its cell now maps to the ka_i slot
      ka_cell=$((ka_b * MAP_W + ka_a))
      mime_lookup[$ka_cell]=-1
      if [ "$ka_i" -ne "$ka_last" ]; then
        ka_lx=${mx[$ka_last]}
        ka_lz=${mz[$ka_last]}
        ka_lcell=$((ka_lz * MAP_W + ka_lx))
        mime_lookup[$ka_lcell]=$ka_i
      fi
      mime_count=$ka_last
      hud_static_dirty=1
      play "G5 0.08"
      echo "  MIME sanitised: $ka_type_name  +5  ($mime_count left)"
      return 0
    fi
    ka_i=$((ka_i + 1))
  done
  return 1
}

spawn_mime() {
  if [ "$mime_count" -ge "$MIME_CAP" ]; then return 1; fi
  rand 4
  sm_t=$((rv + 1))
  sm_tries=0
  sm_placed=0
  while [ "$sm_tries" -lt 60 ] && [ "$sm_placed" -eq 0 ]; do
    rand 14
    sm_ax=$((rv + 1))
    rand 14
    sm_az=$((rv + 1))
    get_cell $sm_ax 1 $sm_az
    if [ "$gv" -eq "$AIR" ]; then
      sm_ddx=$((sm_ax - px))
      sm_ddz=$((sm_az - pz))
      abs $sm_ddx
      sm_adx=$av
      abs $sm_ddz
      sm_adz=$av
      if [ "$sm_adx" -ge 6 ]; then sm_placed=1; fi
      if [ "$sm_adz" -ge 6 ]; then sm_placed=1; fi
    fi
    sm_tries=$((sm_tries + 1))
  done
  if [ "$sm_placed" -eq 1 ]; then
    mx[$mime_count]=$sm_ax
    mz[$mime_count]=$sm_az
    my[$mime_count]=0
    mtype[$mime_count]=$sm_t
    mhp[$mime_count]=1
    sm_cell=$((sm_az * MAP_W + sm_ax))
    mime_lookup[$sm_cell]=$mime_count
    mime_count=$((mime_count + 1))
    hud_static_dirty=1
  fi
  return 0
}

can_step() { cs_a=$1; cs_b=$2; cs=0
  if [ "$cs_a" -lt 1 ]; then return 0; fi
  if [ "$cs_a" -ge "$BOUND_X" ]; then return 0; fi
  if [ "$cs_b" -lt 1 ]; then return 0; fi
  if [ "$cs_b" -ge "$BOUND_Z" ]; then return 0; fi
  get_cell $cs_a 1 $cs_b
  if [ "$gv" -ne "$AIR" ]; then return 0; fi
  cs_i=$((cs_b * MAP_W + cs_a))
  cs_m=${mime_lookup[$cs_i]}
  if [ "$cs_m" -ge 0 ]; then return 0; fi
  cs=1
  return 0
}

# is map cell (vx,vz) on screen from the CURRENT (interpolated) camera?
# The same transform as try_draw's frustum test: the cell's near face in
# front of the camera and inside the FOV cone.  Used to decide whether a
# mime move is VISIBLE — an off-screen move with the minimap off changes
# nothing on screen, so the 3D re-render (and its ~768-cell scan + GL
# dispatch) can be skipped.
cell_visible() { cv_x=$1; cv_z=$2
  cv_ddx=$(( cv_x * 1000 - dpcx_ms ))
  cv_ddz=$(( cv_z * 1000 - dpcz_ms ))
  # the rotation is the frame's shared rd_cs/rd_sn (set in
  # compute_display) — the same values try_draw uses, so a mime's
  # visibility agrees exactly with the render's frustum
  cv_cs=$rd_cs
  cv_sn=$rd_sn
  cv_w=$(( (cv_ddx * cv_sn - cv_ddz * cv_cs) / 1000 ))
  if [ "$cv_cs" -lt 0 ]; then cv_csa=$((0 - cv_cs)); else cv_csa=$cv_cs; fi
  if [ "$cv_sn" -lt 0 ]; then cv_sna=$((0 - cv_sn)); else cv_sna=$cv_sn; fi
  cv_wext=$(( 500 * (cv_csa + cv_sna) / 1000 ))
  cv_wfront=$(( cv_w + cv_wext ))
  if [ "$cv_wfront" -le 0 ]; then cv=0; return 0; fi
  cv_rx=$(( (cv_ddx * cv_cs + cv_ddz * cv_sn) / 1000 ))
  if [ "$cv_rx" -lt 0 ]; then cv_arx=$((0 - cv_rx)); else cv_arx=$cv_rx; fi
  cv_fov=$(( cv_w * 3 + 1000 ))
  if [ "$cv_arx" -gt "$cv_fov" ]; then cv=0; return 0; fi
  cv=1
}

update_mimes() {
  # any mime actually moved this step (or died reaching the player)?
  # the loop's render is gated on this — the step render otherwise
  # redraws an identical frame 6-7×/sec (the observed "FPS 7/8" idle)
  mimes_moved=0
  um_i=0
  while [ "$um_i" -lt "$mime_count" ]; do
    um_a=${mx[$um_i]}
    um_b=${mz[$um_i]}
    um_t=${mtype[$um_i]}
    um_ddx=$((px - um_a))
    um_ddz=$((pz - um_b))
    abs $um_ddx
    um_adx=$av
    abs $um_ddz
    um_adz=$av
    if [ "$um_ddx" -gt 0 ]; then um_sxp=1; else um_sxp=-1; fi
    if [ "$um_ddz" -gt 0 ]; then um_szp=1; else um_szp=-1; fi
    # candidates in priority order: dominant axis, other axis,
    # reverse dominant, reverse other (backtrack out of dead ends)
    if [ "$um_adx" -ge "$um_adz" ]; then
      um_p1x=$((um_a + um_sxp)); um_p1z=$um_b
      um_p2x=$um_a; um_p2z=$((um_b + um_szp))
    else
      um_p1x=$um_a; um_p1z=$((um_b + um_szp))
      um_p2x=$((um_a + um_sxp)); um_p2z=$um_b
    fi
    um_p3x=$((um_a - um_sxp)); um_p3z=$um_b
    um_p4x=$um_a; um_p4z=$((um_b - um_szp))
    # FLEEING mimes (mime_speed < 0) swap the pairs: the away cells
    # come FIRST, the toward-player cells become the dead-end
    # backtracking — so they run from the player, and only lunge when
    # cornered (which is also the only way they can hurt you now)
    if [ "$mime_speed" -lt 0 ]; then
      um_tx=$um_p1x; um_tz=$um_p1z
      um_p1x=$um_p3x; um_p1z=$um_p3z
      um_p3x=$um_tx; um_p3z=$um_tz
      um_tx=$um_p2x; um_tz=$um_p2z
      um_p2x=$um_p4x; um_p2z=$um_p4z
      um_p4x=$um_tx; um_p4z=$um_tz
    fi
    um_moved=0
    um_n=1
    while [ "$um_n" -le 4 ] && [ "$um_moved" -eq 0 ]; do
      if [ "$um_n" -eq 1 ]; then um_cx=$um_p1x; um_cz=$um_p1z; fi
      if [ "$um_n" -eq 2 ]; then um_cx=$um_p2x; um_cz=$um_p2z; fi
      if [ "$um_n" -eq 3 ]; then um_cx=$um_p3x; um_cz=$um_p3z; fi
      if [ "$um_n" -eq 4 ]; then um_cx=$um_p4x; um_cz=$um_p4z; fi
      if [ "$um_cx" -eq "$px" ] && [ "$um_cz" -eq "$pz" ]; then
        # MIME damage is random 1..level (harder mazes, meaner bites)
        rand $level
        um_dmg=$((rv + 1))
        hurt $um_dmg
        kill_mime_at $um_a $um_b
        um_moved=1
        mimes_moved=1
      else
        can_step $um_cx $um_cz
        if [ "$cs" -eq 1 ]; then
          um_ocell=$((um_b * MAP_W + um_a))
          mime_lookup[$um_ocell]=-1
          mx[$um_i]=$um_cx
          mz[$um_i]=$um_cz
          um_ncell=$((um_cz * MAP_W + um_cx))
          mime_lookup[$um_ncell]=$um_i
          # a mime MOVING changes the 3D view too — bump the view-cache
          # version (kill_mime_at bumps it on death; without this, the
          # cached 3D view shows mimes frozen while the radar shows them
          # moving).  But only when the move is VISIBLE: the radar
          # (minimap on) shows the blip, or the cube is on screen (old
          # OR new cell — entering/leaving the view both need a render).
          # An off-screen move with the minimap off changes nothing on
          # screen, so skip the bump and the full 3D re-render it forces.
          um_vis=0
          if [ "$MINIMAP_MODE" -ne 0 ]; then um_vis=1; fi
          if [ "$um_vis" -eq 0 ]; then
            cell_visible $um_a $um_b
            if [ "$cv" -eq 1 ]; then um_vis=1; fi
          fi
          if [ "$um_vis" -eq 0 ]; then
            cell_visible $um_cx $um_cz
            if [ "$cv" -eq 1 ]; then um_vis=1; fi
          fi
          if [ "$um_vis" -eq 1 ]; then
            mimes_ver=$((mimes_ver + 1))
          fi
          um_moved=1
          mimes_moved=1
        fi
      fi
      um_n=$((um_n + 1))
    done
    um_i=$((um_i + 1))
  done
}

# ─── Player ──────────────────────────────────────────────────────────
hurt() { hu_d=$1; hp=$((hp - hu_d)); digits_dirty=1; play "C3 0.15"; if [ "$hp" -lt 0 ]; then hp=0; fi; }

try_move() { tm_a=$1; tm_b=$2
  tm_nx=$((px + tm_a))
  tm_nz=$((pz + tm_b))
  if [ "$tm_nx" -lt 1 ]; then return 1; fi
  if [ "$tm_nx" -ge "$BOUND_X" ]; then return 1; fi
  if [ "$tm_nz" -lt 1 ]; then return 1; fi
  if [ "$tm_nz" -ge "$BOUND_Z" ]; then return 1; fi
  get_cell $tm_nx 1 $tm_nz
  if [ "$gv" -eq "$AIR" ]; then
    mime_at $tm_nx $tm_nz
    if [ "$mf" -eq 0 ]; then
      px=$tm_nx
      pz=$tm_nz
      return 0
    fi
  fi
  # a HIDDEN treasure is claimed by WALKING into it
  if [ "$gv" -eq "$TREASURE" ]; then
    px=$tm_nx
    pz=$tm_nz
    claim_treasure $tm_nx $tm_nz
    return 0
  fi
  return 1
}

# ─── action animation: each move/turn glides the camera over ~0.5s ──
# Discrete state (px/pz/yaw) updates when the glide ENDS; render_frame
# reads the interpolated display values (dpx/dpz/dyaw + fractional milli
# positions) so the view eases instead of snapping.
start_anim() { an[0]=$1; an[1]=$2; an[2]=$3; an[3]=$4; an[4]=$5; an[5]=$6
  # the GAME SPEED setting: the glide lasts 100/game_speed × the normal
  # 0.2s, so at 10% a cell-step takes 2s and the motion is easy to study
  anim_ms=$((ANIM_MS * 100 / game_speed))
  # shortest yaw arc across the 0↔3 seam (3→0 turns +90°, not -270°)
  anim_ayd=$((an[5] - an[2]))
  if [ "$anim_ayd" -gt 2 ]; then anim_ayd=$((anim_ayd - 4)); fi
  if [ "$anim_ayd" -lt -2 ]; then anim_ayd=$((anim_ayd + 4)); fi
  # the glide clock: the sync g_now (µs). A gtick CALL here would make
  # the A1 type this body sync (the direct call) yet still emit `await`
  # — a SyntaxError; inline the clock instead
  g_now=$EPOCHREALTIME
  case $g_now in
    *.*) g_now=${g_now%.*}${g_now#*.} ;;
  esac
  anim_t0=$g_now
  anim=1
  anim_kind=0
  afr[0]=0
  afr[1]=0
}

try_anim_move() { ta_dx=$1; ta_dz=$2
  ta_nx=$((px + ta_dx))
  ta_nz=$((pz + ta_dz))
  if [ "$ta_nx" -lt 1 ]; then return 1; fi
  if [ "$ta_nx" -ge "$BOUND_X" ]; then return 1; fi
  if [ "$ta_nz" -lt 1 ]; then return 1; fi
  if [ "$ta_nz" -ge "$BOUND_Z" ]; then return 1; fi
  get_cell $ta_nx 1 $ta_nz
  if [ "$gv" -eq "$AIR" ]; then
    start_anim $px $pz $yaw $ta_nx $ta_nz $yaw
    # corridors are 2-tall, so an upright walk is the norm; a MINED
    # passage keeps its y=2 block (the 1-tall opening) — slow the glide
    # so the crouch reads as ducking under the low ceiling
    get_cell $ta_nx 2 $ta_nz
    if [ "$gv" -eq "$AIR" ]; then anim_ms=$((ANIM_MS * 100 / game_speed)); else anim_ms=$((ANIM_MS_CROUCH * 100 / game_speed)); fi
    return 0
  fi
  # a HIDDEN treasure is claimed by WALKING into it — the claim fires
  # when the glide ends (main checks the arrival cell); treasure cells
  # are always 2-tall (place_treasures guarantees it), so walk upright
  if [ "$gv" -eq "$TREASURE" ]; then
    start_anim $px $pz $yaw $ta_nx $ta_nz $yaw
    anim_ms=$((ANIM_MS * 100 / game_speed))
    return 0
  fi
  return 1
}

start_turn() { tt=$1
  ty=$(((yaw + tt) % 4))
  start_anim $px $pz $yaw $px $pz $ty
  anim_kind=1
  anim_turn_tt=$tt
}

# the display state the renderer uses: fractional camera position/yaw
# (milli) plus the nearest cell + yaw for the discrete culling. The
# glide is TIME-based (ANIM_MS of wall time) so every action takes the
# same 0.2s regardless of the actual render rate.
compute_display() {
  if [ "$anim" -eq 1 ]; then
    # the glide clock is the sync µs g_now (the main loop's gtick); the
    # old anim_now=$(cat /dev/time) read was removed with the
    # sync-clock refactor, so a stale anim_now made anim_el a huge
    # NEGATIVE µs value — the interpolation ran away and dyaw landed on
    # -2/-3, which matches no culling axis, so every block culled and
    # the screen showed only the ground during moves AND turns. Compare
    # µs against anim_ms_us exactly like the loop's arrival check.
    anim_el=$((g_now - anim_t0))
    anim_ms_us=$((anim_ms * 1000))
    if [ "$anim_el" -gt "$anim_ms_us" ]; then anim_el=$anim_ms_us; fi
    dpcx_ms=$((an[0] * 1000 + (an[3] - an[0]) * 1000 * anim_el / anim_ms_us))
    dpcz_ms=$((an[1] * 1000 + (an[4] - an[1]) * 1000 * anim_el / anim_ms_us))
    dpyw_raw_ms=$((an[2] * 90000 + anim_ayd * 90000 * anim_el / anim_ms_us))
    dpyw_ms=$dpyw_raw_ms
    # keep the shader yaw in 0..360000: a left turn's 0→-90° arc
    # becomes a 360→270° glide (identical rotation, positive input)
    if [ "$dpyw_ms" -lt 0 ]; then dpyw_ms=$((dpyw_ms + 360000)); fi
  else
    dpcx_ms=$((px * 1000))
    dpcz_ms=$((pz * 1000))
    dpyw_raw_ms=$((yaw * 90000))
    dpyw_ms=$dpyw_raw_ms
  fi
  dpx=$(((dpcx_ms + 500) / 1000))
  dpz=$(((dpcz_ms + 500) / 1000))
  dyaw=$((((dpyw_ms + 45000) / 90000) % 4))
  # the culling rotation is camera-only — refresh the shared SCOS/SSIN
  # once per frame (try_draw's 768 cells + cell_visible both read them)
  rd_deg=$((dpyw_ms / 1000))
  rd_cs=${SCOS[$rd_deg]}
  rd_sn=${SSIN[$rd_deg]}
}

# the eye ducks (and the walk slows) when the ceiling overhead is low:
# mining breaks only the y=1 wall block, so a mined passage keeps the
# y=2 block and its 1-tall opening — the camera drops below it so it
# stops looking like you're walking INTO the ceiling. Keyed off the
# DISPLAY cell (where the eye actually is), so the duck happens as the
# eye crosses into the low cell.
crouch_hint=0           # 1 once the "Crouching, movement slowed" hint printed
update_crouch() {
  get_cell $dpx 2 $dpz
  if [ "$gv" -eq "$AIR" ]; then
    crouched=0
  else
    if [ "$crouched" -eq 0 ]; then
      # just ducked under a low ceiling — movement slows to half speed
      # (ANIM_MS_CROUCH).  Tell the player the first time it happens.
      if [ "$crouch_hint" -eq 0 ]; then
        echo "Crouching, movement slowed"
        crouch_hint=1
      fi
    fi
    crouched=1
  fi
}

# shoot straight ahead at eye level — a 1-D walk down the facing row
shoot() {
  muzzle=5
  sh_dx=${DIR_X[$yaw]}
  sh_dz=${DIR_Z[$yaw]}
  sh_i=1
  while [ "$sh_i" -le "$RANGE" ]; do
    sh_tx=$((px + sh_dx * sh_i))
    sh_tz=$((pz + sh_dz * sh_i))
    # the border ring (0 and MAP_W-1) is solid obsidian and MUST be
    # reachable so hitting it plays the thud — bound by the full map
    if [ "$sh_tx" -lt 0 ]; then return 1; fi
    if [ "$sh_tx" -ge "$MAP_W" ]; then return 1; fi
    if [ "$sh_tz" -lt 0 ]; then return 1; fi
    if [ "$sh_tz" -ge "$MAP_D" ]; then return 1; fi
    get_cell $sh_tx 1 $sh_tz
    if [ "$gv" -ne "$AIR" ]; then
      damage_cell $sh_tx $sh_tz $gv
      return 0
    fi
    mime_at $sh_tx $sh_tz
    if [ "$mf" -eq 1 ]; then
      kill_mime_at $sh_tx $sh_tz
      return 0
    fi
    sh_i=$((sh_i + 1))
  done
  # nothing hit within range (the row is clear / the target is beyond
  # RANGE) — the shot still makes the gun's sound; hits play their own
  # impact note (thud / tick / break / mime-kill)
  play "D2 0.06"
  return 1
}

damage_cell() { dc_a=$1; dc_b=$2; dc_t=$3
  # indestructible blocks (obsidian — the maze border): a dull thud, no
  # damage accumulates, never breaks
  if [ "$dc_t" -eq "$OBSIDIAN" ]; then
    play "G2 0.10"
    return 0
  fi
  hardness $dc_t
  add_bhp $dc_a 1 $dc_b
  get_bhp $dc_a 1 $dc_b
  if [ "$bh" -ge "$h" ]; then
    if [ "$dc_t" -eq "$TREASURE" ]; then
      # shooting an artifact SHATTERS it — it is NOT claimed (you must
      # WALK into a hidden treasure): -50 score and the Board takes a
      # licence strike (three strikes = licence revoked = game over)
      set_cell $dc_a 1 $dc_b $AIR
      shot_treasure $dc_a $dc_b
    else
      set_cell $dc_a 1 $dc_b $AIR
      score_block $dc_t
    fi
    # the radar's static cells changed — rebuild the base layer once
    hud_static_dirty=1
    play "E3 0.06"
  else
    # the bash-mode hit sound is MATERIAL-dependent (sound-hit.sh:
    # stone rings, dirt thumps, gold glints, gem pings)
    block_material $dc_t
    play "C3 0.05" $bm
  fi
}

score_block() { sb_t=$1
  if [ "$sb_t" -eq "$GOLD" ]; then score=$((score + 10)); digits_dirty=1; echo "  mined GOLD  +10"; fi
  if [ "$sb_t" -eq "$DIAMOND" ]; then score=$((score + 25)); digits_dirty=1; echo "  mined DIAMOND  +25"; fi
  if [ "$sb_t" -eq "$RUBY" ]; then score=$((score + 50)); digits_dirty=1; echo "  mined RUBY  +50"; fi
}

# shooting a treasure — the artifact shatters: -50 points and a licence
# strike (three strikes revoke your archeology licence = game over).
# The shattered artifact is looked up by its cell (coords arrive as
# args) so the log can name the OS you denied the world. One forgivable
# exception: macOS Darwin — RMS forgives you, so no licence strike.
shot_treasure() { st_a=$1; st_b=$2; st_t=0
  # which artifact did we just shatter? (the same tpx/tpz scan
  # claim_treasure uses to identify a claimed treasure)
  st_name=""
  while [ "$st_t" -lt "$TREASURE_TOTAL" ]; do
    st_txv=${tpx[$st_t]}
    st_tzv=${tpz[$st_t]}
    if [ "$st_txv" -eq "$st_a" ] && [ "$st_tzv" -eq "$st_b" ]; then
      st_name=${TREASURES[$st_t]}
    fi
    st_t=$((st_t + 1))
  done
  # the shattered artifact is gone from the board — the mined-out count
  # drops with it (a board with no treasures left ends the game)
  treasures_left=$((treasures_left - 1))
  score=$((score - 50))
  if [ "$score" -lt 0 ]; then score=0; fi
  # the licence strike: three strikes revoke your licence — but shooting
  # macOS Darwin is forgiven (RMS), so no strike is deducted
  st_rms=0
  if [ "$st_name" = "macOS Darwin" ]; then st_rms=1; fi
  if [ "$st_rms" -eq 0 ]; then
    license=$((license - 1))
    if [ "$license" -lt 0 ]; then license=0; fi
  fi
  digits_dirty=1
  play "C4 0.12"
  play "E2 0.18"
  echo ""
  echo "  !!! You SHOT an artifact — it shattered into dust!"
  echo "  !!! You have denied the world: $st_name"
  echo "  !!! -50 score · archeology licence $license / 3"
  if [ "$st_rms" -eq 1 ]; then
    echo "  ...but RMS forgives you."
  fi
  if [ "$license" -le 0 ]; then
    echo "  !!! LICENCE REVOKED — the game is over."
  fi
}

claim_treasure() { ct_a=$1; ct_b=$2; ct_t=0
  while [ "$ct_t" -lt "$TREASURE_TOTAL" ]; do
    ct_txv=${tpx[$ct_t]}
    ct_tzv=${tpz[$ct_t]}
    if [ "$ct_txv" -eq "$ct_a" ] && [ "$ct_tzv" -eq "$ct_b" ]; then
      ct_fv=${found[$ct_t]}
      if [ "$ct_fv" -eq 0 ]; then
        found[$ct_t]=1
        found_count=$((found_count + 1))
        treasures_left=$((treasures_left - 1))
        score=$((score + 100))
        maxhp=$((maxhp + 1))
        hp=$((hp + 1))
        digits_dirty=1
        # music: a claim is a small happy beat + one accent drop (no-op
        # when music is off; skipped in the silent menu AI preview)
        if [ "$music_started" -eq 1 ]; then
          music_happy_until=$((frame + 300))
          music_event_drop
        fi
        # the recovered artifact is dug out — the block vanishes so the
        # label/radar stop showing it
        set_cell $ct_a 1 $ct_b $AIR
        hud_static_dirty=1
        if [ "$sm_ai_active" -eq 1 ]; then
          # the PREVIEW AI collecting: no terminal banner and no notes
          # (the sleeps would stall the wanderer; the notes are muted
          # anyway) — the block vanishes and the MIMEs spawn below
          :
        else
          echo ""
          echo "=============================================="
          echo "  TREASURE FOUND: ${TREASURES[$ct_t]}"
          echo "  +100 score   +1 max HP"
          echo "  artifacts recovered: $found_count / $TREASURE_TOTAL"
          echo "  (the MIMEs can smell it — $difficulty more spawn)"
          echo "=============================================="
          play "C5 0.32"
          # The spacing sleeps exist so the five notes are HEARD as a
          # fanfare. With sound off there is nothing to hear, and the four
          # of them were a 200ms stall billed to the frame that completed
          # the glide -- ~12 per demo run, i.e. ~2.4s of a 10s window
          # attributed to frame time that no frame actually spent.
          if [ "$sound" -eq 1 ]; then sleep 0.05; fi
          play "C5 0.32"
          if [ "$sound" -eq 1 ]; then sleep 0.05; fi
          play "D5 0.32"
          if [ "$sound" -eq 1 ]; then sleep 0.05; fi
          play "C5 0.32"
          if [ "$sound" -eq 1 ]; then sleep 0.05; fi
          play "E5 0.48"
        fi
        # spawn `difficulty` MIMEs (the DIFFICULTY row: 0/1/2/3/5)
        spawn_i=0
        while [ "$spawn_i" -lt "$difficulty" ]; do
          spawn_mime
          spawn_i=$((spawn_i + 1))
        done
      fi
      return 0
    fi
    ct_t=$((ct_t + 1))
  done
  return 1
}

# ─── World generation ────────────────────────────────────────────────
gen_maze() {
  # fill the whole maze: a dirt floor under 2-tall stone walls
  gm_x=0
  while [ "$gm_x" -lt "$MAP_W" ]; do
    gm_z=0
    while [ "$gm_z" -lt "$MAP_D" ]; do
      set_cell $gm_x 0 $gm_z $DIRT
      set_cell $gm_x 1 $gm_z $STONE
      set_cell $gm_x 2 $gm_z $STONE
      gm_z=$((gm_z + 1))
    done
    gm_x=$((gm_x + 1))
  done
  # clear the starting corner first (player spawns at 2,2) — the
  # drunkard walk below STARTS here, so the pocket stays connected
  gm_sx=1
  while [ "$gm_sx" -le 3 ]; do
    gm_sz=1
    while [ "$gm_sz" -le 3 ]; do
      set_cell $gm_sx 1 $gm_sz $AIR
      set_cell $gm_sx 2 $gm_sz $AIR
      gm_sz=$((gm_sz + 1))
    done
    gm_sx=$((gm_sx + 1))
  done
  # drunkard's walk carves the floor (and the air above it), starting
  # from the spawn cell so the maze is always reachable
  gm_cx=2
  gm_cz=2
  gm_steps=0
  gm_total=$((MAP_W * MAP_D * 55 / 100))
  while [ "$gm_steps" -lt "$gm_total" ]; do
    set_cell $gm_cx 1 $gm_cz $AIR
    set_cell $gm_cx 2 $gm_cz $AIR
    # ~1/4 of the carved ground cells get a grass patch (deterministic
    # LCG — the scatter is stable per seed)
    rand 4
    if [ "$rv" -eq 0 ]; then
      gm_gi=$((gm_cz * MAP_W + gm_cx))
      grass[$gm_gi]=1
    fi
    rand 4
    if [ "$rv" -eq 0 ]; then gm_cx=$((gm_cx + 1)); fi
    if [ "$rv" -eq 1 ]; then gm_cx=$((gm_cx - 1)); fi
    if [ "$rv" -eq 2 ]; then gm_cz=$((gm_cz + 1)); fi
    if [ "$rv" -eq 3 ]; then gm_cz=$((gm_cz - 1)); fi
    if [ "$gm_cx" -lt 1 ]; then gm_cx=1; fi
    if [ "$gm_cx" -ge "$BOUND_X" ]; then gm_cx=$BOUND_X; fi
    if [ "$gm_cz" -lt 1 ]; then gm_cz=1; fi
    if [ "$gm_cz" -ge "$BOUND_Z" ]; then gm_cz=$BOUND_Z; fi
    gm_steps=$((gm_steps + 1))
  done
  # sprinkle coloured blocks into the y1 walls (the mineable layer)
  gm_placed=0
  while [ "$gm_placed" -lt 18 ]; do
    rand 14
    gm_rx=$((rv + 1))
    rand 14
    gm_rz=$((rv + 1))
    get_cell $gm_rx 1 $gm_rz
    if [ "$gv" -eq "$STONE" ]; then
      rand 3
      if [ "$rv" -eq 0 ]; then set_cell $gm_rx 1 $gm_rz $GOLD; fi
      if [ "$rv" -eq 1 ]; then set_cell $gm_rx 1 $gm_rz $DIAMOND; fi
      if [ "$rv" -eq 2 ]; then set_cell $gm_rx 1 $gm_rz $RUBY; fi
      gm_placed=$((gm_placed + 1))
    fi
  done
  # floating gems at y=2 for depth — they cap the 2-TALL maze walls (a
  # y=1 stone wall below), so they read as bright blocks atop the walls
  # instead of floating in the corridor air (where the standing eye
  # would walk INTO them — and never over the spawn pocket)
  gm_placed=0
  while [ "$gm_placed" -lt 12 ]; do
    rand 14
    gm_rx=$((rv + 1))
    rand 14
    gm_rz=$((rv + 1))
    get_cell $gm_rx 1 $gm_rz
    if [ "$gv" -eq "$STONE" ]; then
      rand 3
      if [ "$rv" -eq 0 ]; then set_cell $gm_rx 2 $gm_rz $DIAMOND; fi
      if [ "$rv" -eq 1 ]; then set_cell $gm_rx 2 $gm_rz $RUBY; fi
      if [ "$rv" -eq 2 ]; then set_cell $gm_rx 2 $gm_rz $GOLD; fi
      gm_placed=$((gm_placed + 1))
    fi
  done
  # the maze border is INDESTRUCTIBLE obsidian — a solid perimeter the
  # player can never mine through. Lay the ring LAST so it overwrites
  # any border cells the drunkard's walk carved. Bounds go through
  # PLAIN vars: a `$((…))` inside a multi-test `||` chain (and a
  # line continuation) is not parsed reliably — it silently dropped the
  # z-tests, leaving only the x=0/z=0 edges obsidian.
  gm_bx=$((MAP_W - 1))
  gm_bz=$((MAP_D - 1))
  gm_x=0
  while [ "$gm_x" -lt "$MAP_W" ]; do
    gm_z=0
    while [ "$gm_z" -lt "$MAP_D" ]; do
      if [ "$gm_x" -eq 0 ] || [ "$gm_x" -eq "$gm_bx" ] || [ "$gm_z" -eq 0 ] || [ "$gm_z" -eq "$gm_bz" ]; then
        set_cell $gm_x 0 $gm_z $OBSIDIAN
        set_cell $gm_x 1 $gm_z $OBSIDIAN
        set_cell $gm_x 2 $gm_z $OBSIDIAN
      fi
      gm_z=$((gm_z + 1))
    done
    gm_x=$((gm_x + 1))
  done
  # a walkable 2-tall corridor rings the maze just inside the obsidian
  # border, so every edge is reachable and the indestructible thud can
  # be heard from any side (the drunkard's walk alone rarely carves the
  # far side). Interior walls at x/z ∈ [2, 13] are untouched.
  gm_ci=$((MAP_W - 2))
  gm_x=1
  while [ "$gm_x" -le "$gm_ci" ]; do
    set_cell $gm_x 1 1 $AIR
    set_cell $gm_x 1 $gm_ci $AIR
    set_cell 1 1 $gm_x $AIR
    set_cell $gm_ci 1 $gm_x $AIR
    set_cell $gm_x 2 1 $AIR
    set_cell $gm_x 2 $gm_ci $AIR
    set_cell 1 2 $gm_x $AIR
    set_cell $gm_ci 2 $gm_x $AIR
    gm_x=$((gm_x + 1))
  done
}

# treasure positions — the index arrives as an ARG so the array-write
# strings read it from the runtime store (a loop var like `pt_t` can be
# hoisted into a JS let the store can't see)
set_treasure_pos() { ti=$1; tx=$2; tz=$3
  tpx[$ti]=$tx
  tpz[$ti]=$tz
}

place_treasures() {
  pt_t=0
  while [ "$pt_t" -lt "$TREASURE_TOTAL" ]; do
    pt_tries=0
    pt_placed=0
    while [ "$pt_tries" -lt 100 ] && [ "$pt_placed" -eq 0 ]; do
      rand 14
      pt_rx=$((rv + 1))
      rand 14
      pt_rz=$((rv + 1))
      get_cell $pt_rx 1 $pt_rz
      if [ "$gv" -eq "$AIR" ]; then
        # only 2-TALL cells: the treasure must be claimable by walking
        # in (and its name label must be visible, not buried in a wall)
        get_cell $pt_rx 2 $pt_rz
        if [ "$gv" -eq "$AIR" ]; then
          pt_ddx=$((pt_rx - px))
          pt_ddz=$((pt_rz - pz))
          abs $pt_ddx
          pt_adx=$av
          abs $pt_ddz
          pt_adz=$av
          if [ "$pt_adx" -ge 3 ]; then pt_placed=1; fi
          if [ "$pt_adz" -ge 3 ]; then pt_placed=1; fi
        fi
      fi
      pt_tries=$((pt_tries + 1))
    done
    if [ "$pt_placed" -eq 1 ]; then
      set_cell $pt_rx 1 $pt_rz $TREASURE
      set_treasure_pos $pt_t $pt_rx $pt_rz
    fi
    pt_t=$((pt_t + 1))
  done
}

# count the TREASURE cells still on the map — the board is mined out
# when this reaches 0 (all recovered, or shattered by shooting). The
# map is scanned AFTER place_treasures (the tests inject fixed
# placements that bypass the placement loop), then decremented on
# claim/shatter.
count_map_treasures() {
  treasures_left=0
  treasures_placed=0
  cm_x=1
  while [ "$cm_x" -lt "$BOUND_X" ]; do
    cm_z=1
    while [ "$cm_z" -lt "$BOUND_Z" ]; do
      get_cell $cm_x 1 $cm_z
      if [ "$gv" -eq "$TREASURE" ]; then
        treasures_left=$((treasures_left + 1))
        treasures_placed=$((treasures_placed + 1))
      fi
      cm_z=$((cm_z + 1))
    done
    cm_x=$((cm_x + 1))
  done
}

# ─── Rendering ───────────────────────────────────────────────────────
# ─── software rasterizer (raw pixels to /dev/fb0) ───────────────────
# The rb_* library below is developed in src/sh/rb-raster.sh (with its
# geometry from src/sh/cube_tables.sh, generated by
# tools/gen_cube_tables.py from sh2perl/runtime/fbdev.c) and INLINED
# here — the C backend does not execute `. file`, so a sourced library
# would silently never load. Keep the two in sync by editing the lib
# and re-inlining.
# GENERATED by bash-o4/tools/gen_cube_tables.py from
# sh2perl/runtime/fbdev.c — DO NOT EDIT BY HAND.
#
# The device's own cube tables, transcribed verbatim. A hand-copied
# geometry table is a second source of truth about the same cube, and
# fbdev.c already has one transcription bug on record (CUBE_P); the
# generator is what makes "the bash and the C agree" checkable rather
# than reviewed.

CUBE_P=(
  -500 500 500 500 500 500 500 500 -500 -500 500 -500
  -500 -500 500 500 -500 500 500 -500 -500 -500 -500 -500
  -500 500 500 500 500 500 500 -500 500 -500 -500 500
  -500 -500 -500 500 -500 -500 500 500 -500 -500 500 -500
  500 -500 500 500 500 500 500 500 -500 500 -500 -500
  -500 -500 500 -500 500 500 -500 500 -500 -500 -500 -500
)

CUBE_SHADE=(
  1000 1000 1000 1000 500 500 500 500 600 600 600 600
  800 800 800 800 800 800 800 800 600 600 600 600
)

CUBE_I=(
  0 1 2 0 2 3 4 5 6 4 6 7
  8 9 10 8 10 11 12 13 14 12 14 15
  16 17 18 16 18 19 20 21 22 20 22 23
)

CUBE_UV=(
  0 0 1 0 1 1 0 1 0 0 1 0
  1 1 0 1 0 0 1 0 1 1 0 1
  0 0 1 0 1 1 0 1 0 1 0 0
  1 0 1 1 1 1 1 0 0 0 0 1
)

FACE_N=(
  0 1 0 0 -1 0 0 0 1 0 0 -1
  1 0 0 -1 0 0
)

#!/usr/bin/env sh2perl
# rb-raster.sh — a software rasterizer for /dev/fb0, in plain bash.

# GENERATED from sh2perl/runtime/fbdev.h (FB_WIDE_X) — DO NOT EDIT BY HAND.
#
# The world-xz tiling rule, in ONE place: a box is WIDE iff its x extent in
# MILLI world units is STRICTLY greater than FB_WIDE_X (at the threshold it
# is narrow). The device's fb_wide_box(), the emitted GLSL (fb_frag.rs reads
# the same header) and this predicate all derive from that one number;
# tools/fb_wide_pin.sh proves the three agree over a size matrix.
FB_WIDE_SX=${FB_WIDE_SX:-1100}
rbc_is_wide() { [ "$1" -gt "$FB_WIDE_SX" ]; }
#
# WHAT IT IS
#   The game's draw backend as shell functions. The scene code calls
#   rb_cube per cube (instead of appending to a payload string), rb_rect
#   per 2D HUD fill, and rb_present per frame — which writes RAW PIXELS
#   (32-bit BGRX words, row-major) to /dev/fb0. No device, no shader
#   compiler, no C library decides what a pixel looks like: this file is
#   what a pixel looks like.
#
# THE SHADERS IT FOLLOWS (not reinvents)
#   The game's fragment program is generated at startup by
#   emit_fragment_shader in /mnt/wsl/projects/jcmd/www/bin/mimecroft.sh
#   (line 1312): vcolor -> texture/128 -> CRT scanline -> crack blend ->
#   corruption streaks -> vignette -> clamp. That program is DYNAMIC: the
#   scanline/vignette exist only when CRT_ON=1, the streaks only when
#   CORRUPT_ON=1, and the vignette centre is baked from disp_w/disp_h at
#   emit time. rb_frag below runs the SAME ops in the SAME order with the
#   SAME gates, reading the same game variables (CRT_ON/CORRUPT_ON via
#   rb_frag_flags, the canvas via rb_frag_view) — so a settings change
#   re-shades the bash pixels exactly where it would have re-compiled
#   the GLSL. The canonical all-effects-on reference is
#   /examples/mimecroft-frag.sh; the vertex math (object->world->view,
#   fake perspective x*0.7/y*0.45, world-xz UVs for wide scales) is
#   /examples/mimecroft-vertex.sh. Where this file and
#   sh2perl/runtime/fbdev.c disagree, the SHADERS win — notably the
#   floor/ceiling background planes (scale 20 > 11): the vertex shader
#   tiles their texture from WORLD xz (one repeat per world unit), it
#   does not stretch one copy over the whole 20-wide box.
#
# LANGUAGE DISCIPLINE (same as the game — this file is sourced by it and
# goes through the same transpiler):
#   - arrays declared with a literal (name=(...) or name=()) before any
#     element write; indices are precomputed scalar variables
#   - function args copied to PREFIXED named variables before any use
#   - $(( ... )) never inlined inside echo strings or test brackets
#   - arithmetic keeps ONE group level: `$(( (a-b)*(c-d) ))` lowers but
#     `$(( ((a-b)*(c-d)) / e ))` (a redundant WRAPPER paren around a
#     compound numerator) falls back to a fork-per-evaluation `bash -c`
#     that returns EMPTY — measured, twice. Split wrappers into temp
#     vars; the flat game shapes (`(a*b - c*d) / N`) are safe, keep them
#   - outputs via GLOBALS (command substitution of a shell function does
#     not round-trip here); every function documents its outputs
#   - `break`/`continue` work in WHILE loops but are silently IGNORED
#     in FOR loops (measured) — structure for-loop exits as nested ifs
#   - no local / no $RANDOM / no C-style for / no(( )) statements /
#     no <<< herestrings / no pipe-into-while — while loops only
#   - array reads with a loop-varying index must NOT sit inside a
#     redirected/piped loop body (measured: they read the FIRST element
#     every iteration); rb_present therefore joins "${RFB_ROWS[*]}"
#     whole, with no loop at all — and never passes rows as process
#     arguments (measured: a 240-arg exec fails 127 after ~21s)
#
# ARITHMETIC
#   bash has 64-bit INTEGER arithmetic only and the shaders are double
#   throughout, so every quantity here is fixed point:
#     VSC = 1000000   view/world space (matches the old 1e6 scale)
#     SSC = 1000      screen space (pixels x1000)
#     UVV = 1000      texture space (uv x1000 — cube UVs are 0/1000 and
#                     floor world-xz UVs are milli-world, so both fract
#                     against 1000 and tile once per unit)
#   Coordinates stay below ~2e7 and products below ~1e13, far inside the
#   9.2e18 ceiling.
#
# THE SURFACE
#   Configurable (RFBW/RFBH), the same way the WebGL build's canvas is:
#   the DISPLAY row, `--view WxH` and $FB0_GEOM choose it, and rb_resize
#   moves the rows, the frame and the PPM header together. It defaults to
#   320x240, the geometry the rasterizer is measured at: bash that
#   transpiles (via bash-O4) to C fast enough to stand next to the JS
#   oracle frame-for-frame AND millisecond-for-millisecond is a
#   PERFORMANCE PROJECT, and 320x240 is where that number lives. Rows are ASCII HEX
#   (8 chars/px, BGRX order) because bash variables cannot hold a NUL
#   byte and nearly every cleared pixel IS one; rb_present pipes the
#   whole frame through one `xxd -r -p` into the node. That pipe is the
#   ONLY place bytes exist.

RFBW=320
RFBH=240
VSC=1000000
SSC=1000
UVV=1000

RFB_PATH=""
RFB_ROWS=()
# texture store: one flat int array per channel + per-slot base/size.
# Slots mirror the game (1..8 blocks, 9 crack RGBA, 10..15 obsidian/
# chest/mime icons, 21.. label textures, 31.. mime banners).
RBTEX_R=(0)
RBTEX_G=(0)
RBTEX_B=(0)
RBTEX_A=(0)
RBTEX_TOTAL=1
RBTEX_OFF=(0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0)
RBTEX_SZ=(0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0)
RBTEX_RGBA=(0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0)
# RBTEX_OPAQUE[idx] = 1 when EVERY texel's alpha is 0 or 255 (the block
# and RGB textures, the crack aside). rb_o_image may then fill one
# rectangle per texel in blocks mode: an I record is axis-aligned, so each
# destination pixel belongs to exactly one texel, the fills cannot
# interact, and their order cannot change a pixel (see rb_o_image). The
# gate is conservative — translucent textures keep the strict per-pixel
# loop, which is the reference the fast path was verified against.
RBTEX_OPAQUE=(0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0)
# the fragment state the dynamic shader would have baked in: effect
# switches (set from the game's CRT_ON/CORRUPT_ON) and the canvas the
# vignette centres on (set from disp_w/disp_h, like the --view arg).
RBF_CRT=0
RBF_CORRUPT=0
RBF_VW=320
RBF_VH=240

# Fragment / projection program parameters. ONE DEFINITION: rb_project,
# rb_frag and the device runtime all read these (the device copies them
# through bash-o4/tools/gen_cube_tables.py, which transpiles this script
# with otranspiler; never transcribe them into C, Rust or GLSL by hand).
RB_TINT_MAX=127
RB_TINT_DIV=1000
RB_TEX_DIV=128
RB_CRT_PERIOD=6
RB_CRT_NUM=90
RB_CRT_DEN=100
RB_CRACK_SLOT=9
RB_CRACK_DIV=4
# Default atlas (proof/fallback): deterministic pixels, no runtime asset.
# White = JS unknown-tex fallback. Grey = tint identity (128).
RB_ATLAS_LAYERS=10
RB_ATLAS_SIZE=4
RB_ATLAS_CRACK_R=200
RB_ATLAS_CRACK_G=100
RB_ATLAS_CRACK_B=50
RB_ATLAS_CRACK_A=0
RB_ATLAS_WHITE_R=255
RB_ATLAS_WHITE_G=255
RB_ATLAS_WHITE_B=255
RB_ATLAS_WHITE_A=255
RB_ATLAS_GREY_R=128
RB_ATLAS_GREY_G=128
RB_ATLAS_GREY_B=128
RB_ATLAS_GREY_A=255
RB_MIX_MAX=127
RB_MIX_DIV=128
RB_CORRUPT_X=7
RB_CORRUPT_Y=13
RB_CORRUPT_MOD=97
RB_VIG_EDGE=450
RB_VIG_MAX=30
RB_VIG_DIV=256
RB_PROJ_XNUM=7
RB_PROJ_XDEN=10
RB_PROJ_YNUM=45
RB_PROJ_YDEN=100
RB_PROJ_SHIFT_DIV=1000000
RB_PROJ_Z_DIV=64
RB_THIN=100
# camera state (VSC units + VSC cos/sin)
RBC_X=0
RBC_Y=0
RBC_Z=0
RBC_COS=1000000
RBC_SIN=0
RBC_SHIFT=0
# byte -> 2 hex digits (the pixel-to-row encoding without any fork)
RBHEX=(00 01 02 03 04 05 06 07 08 09 0a 0b 0c 0d 0e 0f 10 11 12 13 14 15 16 17 18 19 1a 1b 1c 1d 1e 1f 20 21 22 23 24 25 26 27 28 29 2a 2b 2c 2d 2e 2f 30 31 32 33 34 35 36 37 38 39 3a 3b 3c 3d 3e 3f 40 41 42 43 44 45 46 47 48 49 4a 4b 4c 4d 4e 4f 50 51 52 53 54 55 56 57 58 59 5a 5b 5c 5d 5e 5f 60 61 62 63 64 65 66 67 68 69 6a 6b 6c 6d 6e 6f 70 71 72 73 74 75 76 77 78 79 7a 7b 7c 7d 7e 7f 80 81 82 83 84 85 86 87 88 89 8a 8b 8c 8d 8e 8f 90 91 92 93 94 95 96 97 98 99 9a 9b 9c 9d 9e 9f a0 a1 a2 a3 a4 a5 a6 a7 a8 a9 aa ab ac ad ae af b0 b1 b2 b3 b4 b5 b6 b7 b8 b9 ba bb bc bd be bf c0 c1 c2 c3 c4 c5 c6 c7 c8 c9 ca cb cc cd ce cf d0 d1 d2 d3 d4 d5 d6 d7 d8 d9 da db dc dd de df e0 e1 e2 e3 e4 e5 e6 e7 e8 e9 ea eb ec ed ee ef f0 f1 f2 f3 f4 f5 f6 f7 f8 f9 fa fb fc fd fe ff)

# shellcheck source=/dev/null
# (inlined: CUBE_* tables pasted above; no sourcing — the C
# backend silently ignores `. file`, so this ships as one file)

# ── decimals ─────────────────────────────────────────────────────────
# rb_vdec: decimal string ("2.500", "-0.5", "1") -> VSC int.
#   in:  rbv_s (the string)   out: rbv_v
# Digit-by-digit so leading-zero fractions never meet a base prefix.
rb_vdec() {
  # PADDED buffers: the backend sizes a var's C buffer from its literal
  # assignments, and the old `rbv_ip=0` fallback sized it 2 bytes with
  # an assert(strlen<=1) on the `*` branch — any 2+-digit integer part
  # ("10", "320") aborted the binary. Game decimals fit 8 digits with
  # room (coords/scales/yaw/shift are all <= 6 digits); fractions are
  # always exactly 6 (padded below). A ".5"-style empty ip keeps the
  # pad, which evaluates to 0 — the old fallback's value.
  rbv_sign=1
  rbv_ip="00000000"
  rbv_fp="00000000"
  rbv_s2=$rbv_s
  case $rbv_s2 in -*) rbv_sign=-1; rbv_s2=${rbv_s2#-} ;; esac
  case $rbv_s2 in
    *.*) rbv_ip=${rbv_s2%%.*}; rbv_fp=${rbv_s2#*.} ;;
    *)   rbv_ip=$rbv_s2; rbv_fp="000000" ;;
  esac
  if [ "$rbv_ip" = "" ]; then rbv_ip="00000000"; fi
  rbv_fp="${rbv_fp}000000"
  rbv_fv=0
  rbv_k=0
  while [ "$rbv_k" -lt 6 ]; do
    rbv_d=${rbv_fp:$rbv_k:1}
    rbv_fv=$((rbv_fv * 10 + rbv_d))
    rbv_k=$((rbv_k + 1))
  done
  rbv_v=$((rbv_sign * (rbv_ip * 1000000 + rbv_fv)))
}

# ── fixed-point trig ───────────────────────────────────────────────────
# bash has no libm; the camera yaw is degrees. Maclaurin on a 1e9 scale
# with quadrant folding. out: rbt_cos/rbt_sin (x VSC). in: rbt_deg (int).
T_SCALE=1000000000
DEG2RAD=17453292519943
DEG_RS=1000000
rb_sincos() {
  rbt_d=$rbt_deg
  rbt_d=$((rbt_d % 360))
  if [ "$rbt_d" -lt 0 ]; then rbt_d=$((rbt_d + 360)); fi
  rbt_negc=0
  rbt_negcos=0
  if [ "$rbt_d" -ge 180 ]; then rbt_d=$((rbt_d - 180)); rbt_negc=1; fi
  # supplement branch: sin(180-d)=sin(d) but cos(180-d)=-cos(d), so the
  # cosine needs its OWN negation here. Folding 150->30 and negating
  # both at the end gave cos(-30deg)=-0.866 (measured): every rotation
  # whose folded residue lands in (90,180) mirrored — the -30deg gun/
  # flash quads rendered identically under +30 and -30 records, which is
  # why reverting the gun records changed nothing. The 180-shift below
  # still negates both.
  if [ "$rbt_d" -gt 90 ]; then rbt_d=$((180 - rbt_d)); rbt_negcos=1; fi
  rbt_rad=$((rbt_d * DEG2RAD / DEG_RS))
  rbt_x=$rbt_rad
  rbt_x2=$((rbt_x * rbt_x / T_SCALE))
  rbt_term=$rbt_x
  rbt_ss=$rbt_x
  rbt_sc=$T_SCALE
  rbt_i=3
  while [ "$rbt_i" -le 17 ]; do
    rbt_den=$((rbt_i * (rbt_i - 1)))
    rbt_num=$((rbt_term * rbt_x2 / T_SCALE))
    rbt_term=$((rbt_num / rbt_den))
    rbt_term=$((0 - rbt_term))
    rbt_ss=$((rbt_ss + rbt_term))
    rbt_i=$((rbt_i + 2))
  done
  rbt_term=$T_SCALE
  rbt_i=2
  while [ "$rbt_i" -le 16 ]; do
    rbt_den=$((rbt_i * (rbt_i - 1)))
    rbt_num=$((rbt_term * rbt_x2 / T_SCALE))
    rbt_term=$((rbt_num / rbt_den))
    rbt_term=$((0 - rbt_term))
    rbt_sc=$((rbt_sc + rbt_term))
    rbt_i=$((rbt_i + 2))
  done
  if [ "$rbt_negc" -eq 1 ]; then rbt_ss=$((0 - rbt_ss)); rbt_sc=$((0 - rbt_sc)); fi
  if [ "$rbt_negcos" -eq 1 ]; then rbt_sc=$((0 - rbt_sc)); fi
  rbt_cos=$((rbt_sc / (T_SCALE / VSC)))
  rbt_sin=$((rbt_ss / (T_SCALE / VSC)))
}

# ── the surface ────────────────────────────────────────────────────────
# rb_open [PATH]: allocate the RFBH rows of the CURRENT surface (RFBW/
# RFBH, set by rb_resize) and clear them; the path honours $FB0_DEV.
# ── draw backend ───────────────────────────────────────────────────────
# MIMECROFT_DRAW selects how a frame reaches the surface:
#   pixels (default) — the bash rasterizer builds RFB_ROWS hex strings and
#                      rb_present writes them out (7.4 MB of text at
#                      1280x720, which IS the frame's cost). This is the
#                      specification's own renderer, so its frames are the
#                      reference every device renderer has to match.
#   blocks           — the world goes out as ONE fb_blocks payload per
#                      frame and the HUD as span/blend calls into the C
#                      surface, so no per-pixel row string exists. The
#                      payload is the device protocol the C runtime (and
#                      the GPU host behind it) already draws. 95 fps at
#                      1280x720 against 12 fps for the row-string path;
#                      kept as the device fast path being retired.
RBD_MODE=${MIMECROFT_DRAW:-pixels}
RBD_BLOCKS=0
if [ "$RBD_MODE" = "blocks" ]; then RBD_BLOCKS=1; fi
# tris: the bash rasterizer's OWN triangles, filled by the device's integer
# rasterizer (fb_tris) instead of by per-pixel row-string splices. rb_face
# and the clip produce the same corners; rb_tri hands them over instead of
# looping. Same picture by construction, no per-pixel shell work.
RBD_TRI=0
if [ "$RBD_MODE" = "tris" ]; then RBD_TRI=1; fi
# BLOCKS MODE IS THE DEVICE PATH. The runtime reads SH2_FB_GPU from the
# PROCESS environment at init, and a transpiled `export` only assigns this
# program's variable store, so the launcher is what asks for the device —
# play.sh exports SH2_FB_GPU=1 and SH2_FB_GPU_LIB (its own libbash_o4.so).
# Running the binary directly without them keeps the CPU block rasterizer:
# 24ms/frame at 1280x720 (41 fps) instead of 10ms (95 fps), same picture.
# SH2_FB_GPU=0 or SH2_FB_CPU_ONLY=1 force the CPU even under play.sh.
blk_p=""
tri_p=""

rb_open() {
  rbo_p=$1
  if [ "$rbo_p" = "" ]; then rbo_p=${FB0_DEV:-/dev/fb0}; fi
  RFB_PATH=$rbo_p
  # With the render cap in effect the window request (FB_WIN_W/FB_WIN_H,
  # the requested/window size) is LARGER than the capped surface
  # (RFBW/RFBH), and the runtime caps the surface while keeping the
  # window at the requested size.
  fbo_w=${FB_WIN_W:-$RFBW}
  fbo_h=${FB_WIN_H:-$RFBH}
  if [ "$RBD_BLOCKS" -eq 1 ] || [ "$RBD_TRI" -eq 1 ]; then
    fb_open $fbo_w $fbo_h
    return 0
  fi
  # Open the C surface too (no-op on size match). Pixels mode draws the world
  # into RFB_ROWS but HUD C primitives need an allocated S_px/overlay.
  fb_open $fbo_w $fbo_h
  # NO row-reset loop here. It only pre-freed the old row strings, and
  # rb_clear (next line) overwrites every row 0..RFBH-1 anyway — while the
  # counter itself was a trap: a loop variable that only ever holds 0 and
  # +1 is narrowed to uint8_t by the C backend (measured: `uint8_t rbo_y`),
  # so once RFBH reached 256 the increment wrapped and the surface never
  # opened. Rows at or beyond a SHRUNK height keep their old strings; the
  # rasterizer and the dump are bounded by RFBH, not by the store.
  rb_clear 4278190080
}

# rb_resize W H: the surface size the game resolved (DISPLAY row / --view /
# $FB0_GEOM — see set_display_size). Everything downstream reads RFBW/RFBH,
# so the rasterizer, the presented frame and the PPM header move together;
# a LIVE resize (the menu) also re-opens the node, because the row store
# has to match the new height before anything draws into it.
rb_resize() {
  rbrs_w=$1
  rbrs_h=$2
  rbrs_w=$((rbrs_w + 0))
  rbrs_h=$((rbrs_h + 0))
  if [ "$rbrs_w" -lt 8 ]; then rbrs_w=8; fi
  if [ "$rbrs_h" -lt 8 ]; then rbrs_h=8; fi
  if [ "$rbrs_w" -gt 4096 ]; then rbrs_w=4096; fi
  if [ "$rbrs_h" -gt $fb_maxh ]; then rbrs_h=$fb_maxh; fi
  # OPT-IN RENDER-SCALE CAP (MIMECROFT_CANVAS_MAX, exported by
  # play.sh --max-render WxH): the RENDER surface (S_w/S_h, the GPU
  # runner extent, the WSI swapchain extent) is min(requested/window,
  # cap). The fbwin WINDOW request stays at the requested size (FB_WIN_W
  # / FB_WIN_H, set by set_display_size / win_resize).
  if [ "$cmax_w" -gt 0 ] && [ "$rbrs_w" -gt "$cmax_w" ]; then rbrs_w=$cmax_w; fi
  if [ "$cmax_h" -gt 0 ] && [ "$rbrs_h" -gt "$cmax_h" ]; then rbrs_h=$cmax_h; fi
  # arithmetic, not a plain copy: RFBW/RFBH are INT scalars and they sit
  # in the rasterizer's inner loop bounds — assigning the string arguments
  # straight in makes them char* (measured: `atoll(RFBH)` in every row
  # loop and both names exported to the shell environment)
  RFBW=$((rbrs_w + 0))
  RFBH=$((rbrs_h + 0))
  rb_frag_view $rbrs_w $rbrs_h
  if [ "$RFB_PATH" != "" ]; then rb_open "$RFB_PATH"; fi
}

# rb_clear ARGB-int (e.g. 4278190080 = 0xFF000000): every pixel of
# every row. Alpha is dropped — the node holds BGRX (X=00), the word
# the device's own put_px stores.
rb_clear() {
  if [ "$RBD_BLOCKS" -eq 1 ] || [ "$RBD_TRI" -eq 1 ]; then
    fb_clear_black
    blk_p=""
    tri_p=""
    return 0
  fi
  rbc_a=$1
  rbc_r=$(( (rbc_a >> 16) & 255 ))
  rbc_g=$(( (rbc_a >> 8) & 255 ))
  rbc_b=$(( rbc_a & 255 ))
  rb_mkhex $rbc_r $rbc_g $rbc_b
  rb_mkrun $RFBW "$rb_pxhex"
  rbc_y=0
  while [ "$rbc_y" -lt "$RFBH" ]; do
    RFB_ROWS[$rbc_y]=$rb_run
    rbc_y=$((rbc_y + 1))
  done
}

# rb_mkhex R G B -> rb_pxhex (8 hex chars, BGRX device order).
rb_mkhex() {
  rbm_r=$1
  rbm_g=$2
  rbm_b=$3
  rbm_bh=${RBHEX[$rbm_b]}
  rbm_gh=${RBHEX[$rbm_g]}
  rbm_rh=${RBHEX[$rbm_r]}
  rb_pxhex="${rbm_bh}${rbm_gh}${rbm_rh}00"
  # the same colour as bytes, for fb_span (blocks mode writes pixels
  # through the device, not through a hex run)
  rb_px_r=$rbm_r
  rb_px_g=$rbm_g
  rb_px_b=$rbm_b
}

# rb_mkrun N PAT -> rb_run: PAT repeated N times.
rb_mkrun() {
  rbm_n=$1
  rbm_p=$2
  rb_run=""
  if [ "$rbm_n" -le 0 ]; then return; fi
  rbm_blk=$rbm_p
  rbm_i=0
  while [ "$rbm_i" -lt 8 ]; do
    rbm_blk="${rbm_blk}${rbm_blk}"
    rbm_i=$((rbm_i + 1))
  done
  rbm_c=$((rbm_n / 256))
  rbm_i=0
  while [ "$rbm_i" -lt "$rbm_c" ]; do
    rb_run="${rb_run}${rbm_blk}"
    rbm_i=$((rbm_i + 1))
  done
  rbm_rem=$((rbm_n - rbm_c * 256))
  rbm_i=0
  while [ "$rbm_i" -lt "$rbm_rem" ]; do
    rb_run="${rb_run}${rbm_p}"
    rbm_i=$((rbm_i + 1))
  done
}

# rb_putrun Y X0 N PXHEX: paint N pixels of row Y from X0 (clipped).
rb_putrun() {
  rbp_y=$1
  rbp_x0=$2
  rbp_n=$3
  rbp_p=$4
  if [ "$rbp_n" -le 0 ]; then return; fi
  if [ "$rbp_y" -lt 0 ]; then return; fi
  if [ "$rbp_y" -ge "$RFBH" ]; then return; fi
  if [ "$rbp_x0" -lt 0 ]; then rbp_n=$((rbp_n + rbp_x0)); rbp_x0=0; fi
  if [ "$rbp_x0" -ge "$RFBW" ]; then return; fi
  if [ $((rbp_x0 + rbp_n)) -gt "$RFBW" ]; then rbp_n=$((RFBW - rbp_x0)); fi
  if [ "$rbp_n" -le 0 ]; then return; fi
  if [ "$RBD_BLOCKS" -eq 1 ] || [ "$RBD_TRI" -eq 1 ]; then
    fb_span $rbp_y $rbp_x0 $rbp_n $rb_px_r $rb_px_g $rb_px_b
    return 0
  fi
  # pixels mode: mirror into the C surface too (fb_open was called) so dumps
  # and C HUD compositing see the world. Keep RFB_ROWS for the row-string
  # present path.
  fb_span $rbp_y $rbp_x0 $rbp_n $rb_px_r $rb_px_g $rb_px_b
  rbp_o=$((rbp_x0 * 8))
  rbp_len=$((rbp_n * 8))
  rbp_row=${RFB_ROWS[$rbp_y]}
  # the textured path paints 1px at a time: building the 256-px block
  # for a single pixel wastes ~2KB of garbage per pixel (~1GB/frame),
  # so short runs repeat the pattern directly.
  if [ "$rbp_n" -eq 1 ]; then
    rb_run=$rbp_p
  else
    rb_mkrun $rbp_n "$rbp_p"
  fi
  rbp_keep=$((rbp_o + rbp_len))
  RFB_ROWS[$rbp_y]="${rbp_row:0:$rbp_o}${rb_run}${rbp_row:$rbp_keep}"
}

# rb_rect X Y W H R G B: a 2D fill in device pixels (the HUD path).
rb_rect() {
  rbr_x=$1
  rbr_y=$2
  rbr_w=$3
  rbr_h=$4
  rb_mkhex $5 $6 $7
  rbr_y2=$((rbr_y + rbr_h))
  while [ "$rbr_y" -lt "$rbr_y2" ]; do
    rb_putrun $rbr_y $rbr_x $rbr_w "$rb_pxhex"
    rbr_y=$((rbr_y + 1))
  done
}

# rb_present: the frame to the DISPLAY — blocks mode runs fb_present, pixels
# mode writes the row-string frame to the node. Rows are joined whole,
# echoed to a temp hex file and decoded by one `xxd -r -p` (xxd ignores the
# join spaces). This body is transpiled like any other: the backend used to
# replace a function named `rb_present` with its own (2026-12-03 removal),
# which is why the loop used to present through a wrapper instead.
rb_present() {
  if [ "$RBD_BLOCKS" -eq 1 ] || [ "$RBD_TRI" -eq 1 ]; then
    fb_present
    # blocks/tris render into the C surface (S_px). Write that composited
    # frame to the file path too, so a viewer watching RFB_PATH sees the
    # HUD instead of a blank/stale file. /dev/null is harmless.
    if [ "$RFB_PATH" != "" ] && [ "$RFB_PATH" != "/dev/null" ]; then
      fb_capture "$RFB_PATH"
    fi
    return 0
  fi
  # pixels mode: composite C HUD overlay onto the mirrored S_px and present.
  fb_present
  if [ "$RFB_PATH" = "" ]; then return 1; fi
  # Prefer the C surface: it contains the composited HUD (overlay rects +
  # text). The row-string mirror (RFB_ROWS) has world pixels only, so
  # writing RFB_ROWS drops the HUD from file/viewer output.
  if fb_capture "$RFB_PATH"; then
    return 0
  fi
  # Fallback: row-string path (world only).
  # Single redirect writes over ~100KB are SILENTLY DROPPED by the
  # runtime (measured: 102401 bytes land, 204800 do not — rc stays 0),
  # and 240 rows do not fit in one exec argv either (measured: the
  # call fails 127 after ~21s). So the frame goes out in CHUNKS of
  # 64KB or less: 8 hex chars per pixel, so 8192/RFBW rows (25 at 320
  # wide, 8 at 1024). The chunk size has to follow the surface — a
  # fixed 16 rows is only safe at 320x240; at 800 wide it is 102 KB,
  # i.e. a frame the runtime drops while reporting success.
  rbp_cr=$(( 8192 / RFBW ))
  if [ "$rbp_cr" -lt 1 ]; then rbp_cr=1; fi
  : > /tmp/rb-frame.hex
  rbp_y=0
  while [ "$rbp_y" -lt "$RFBH" ]; do
    rbp_chunk=""
    rbp_k=0
    while [ "$rbp_k" -lt "$rbp_cr" ]; do
      rbp_ry=$((rbp_y + rbp_k))
      if [ "$rbp_ry" -ge "$RFBH" ]; then break; fi
      rbp_chunk="${rbp_chunk}${RFB_ROWS[$rbp_ry]} "
      rbp_k=$((rbp_k + 1))
    done
    echo "$rbp_chunk" >> /tmp/rb-frame.hex
    rbp_y=$((rbp_y + rbp_k))
  done
  xxd -r -p /tmp/rb-frame.hex > "$RFB_PATH"
  return 0
}

# rb_dump_ppm PATH: the frame as binary P6 (the headless diagnostic).
# Rows are BGRX hex; the body needs RGB bytes, so each pixel is
# reordered (byte-swapped, still hex text) and decoded in one xxd run.
rb_dump_ppm() {
  if [ "$RBD_BLOCKS" -eq 1 ] || [ "$RBD_TRI" -eq 1 ]; then
    fb_dump_ppm "$1"
    return 0
  fi
  # pixels mode: fb_open was called and world+HUD were mirrored to S_px,
  # so the C dump is correct and fast.
  if fb_dump_ppm "$1"; then
    return 0
  fi
  rbd_p=$1
  echo "P6 $RFBW $RFBH 255" > "$rbd_p"
  : > /tmp/rb-dump.hex
  # 6 hex chars per pixel here (RGB, reordered from BGRX), so the same
  # 64KB redirect ceiling is 8192/(RFBW*6) rows.
  rbd_cr=$(( 8192 / (RFBW * 6) ))
  if [ "$rbd_cr" -lt 1 ]; then rbd_cr=1; fi
  rbd_y2=0
  while [ "$rbd_y2" -lt "$RFBH" ]; do
    rbd_body=""
    rbd_k=0
    while [ "$rbd_k" -lt "$rbd_cr" ]; do
      rbd_yy=$((rbd_y2 + rbd_k))
      if [ "$rbd_yy" -ge "$RFBH" ]; then break; fi
      rbd_row=${RFB_ROWS[$rbd_yy]}
      rbd_x=0
      while [ "$rbd_x" -lt "$RFBW" ]; do
        rbd_o=$((rbd_x * 8))
        rbd_px=${rbd_row:$rbd_o:8}
        rbd_b=${rbd_px:0:2}
        rbd_g=${rbd_px:2:2}
        rbd_r=${rbd_px:4:2}
        rbd_body="${rbd_body}${rbd_r}${rbd_g}${rbd_b}"
        rbd_x=$((rbd_x + 1))
      done
      rbd_k=$((rbd_k + 1))
    done
    echo "$rbd_body" >> /tmp/rb-dump.hex
    rbd_y2=$((rbd_y2 + rbd_k))
  done
  xxd -r -p /tmp/rb-dump.hex >> "$rbd_p"
}

# ── camera ─────────────────────────────────────────────────────────────
# rb_camera X Y Z YAWDEG SHIFTDEC — world units as decimals, yaw in
# degrees (may be fractional: truncated to int, sub-degree turns are
# invisible at 320x240 and the glide still reads as motion).
rb_camera() {
  rbv_s=$1
  rb_vdec
  RBC_X=$rbv_v
  rbv_s=$2
  rb_vdec
  RBC_Y=$rbv_v
  rbv_s=$3
  rb_vdec
  RBC_Z=$rbv_v
  rbv_s=$4
  rb_vdec
  rbt_deg=$((rbv_v / 1000000))
  rb_sincos
  RBC_COS=$rbt_cos
  RBC_SIN=$rbt_sin
  rbv_s=$5
  rb_vdec
  RBC_SHIFT=$rbv_v
  if [ "$RBD_BLOCKS" -eq 1 ] || [ "$RBD_TRI" -eq 1 ]; then
    fb_set_camera_milli $RBC_X $RBC_Y $RBC_Z $((rbt_deg * 1000)) $RBC_SHIFT
  fi
}

# rb_frag_flags CRT CORRUPT + rb_frag_view W H: the two facts the
# dynamic fragment program used to bake in at emit time.
rb_frag_flags() {
  RBF_CRT=$1
  RBF_CORRUPT=$2
  # the device rasterizer follows the same switches (harmless elsewhere)
  fb_frag_flags $1 $2
}
rb_frag_view() {
  RBF_VW=$1
  RBF_VH=$2
}

# ── generator root ──────────────────────────────────────────────────
# The texture generators are the MIMEcroft upstream's bash scripts
# (pseudorandom value-noise, deterministic per seed). They are vendored
# in this repo at examples/textures and play.sh points
# $MIMECROFT_EXAMPLES at them; the historical /examples stays the
# default so a system-wide install works unchanged. NOTE: the
# environment read uses its own name — a variable that is ever ASSIGNED
# anywhere in the script never sees its environment value (see the
# MIMECROFT_KEYS note above), and gen_root is assigned here.
gen_root=/examples
if [ "${MIMECROFT_EXAMPLES:-}" != "" ]; then gen_root=$MIMECROFT_EXAMPLES; fi

# ── textures ───────────────────────────────────────────────────────────
# rb_tex_load IDX RPLANE GPLANE BPLANE N SIZE RGBA — the fb_texture
# signature verbatim: three space-separated int planes walked in
# parallel (this plane's cursor MOVES ON, like the C). N is the SIDE
# length (fb_texture's `n`: `total = n * n`); SIZE is the device slot
# size (same value here). Loads N*N texels.
#   in: rbx_*   out: none (RBTEX_* store + RBTEX_OFF/SZ/RGBA)
rb_tex_load() {
  rbx_idx=$1
  rbx_rp=$2
  rbx_gp=$3
  rbx_bp=$4
  # the producers accumulate planes as `p="$p $v` from empty, so every
  # plane arrives with ONE leading space — and `%% *` on that yields an
  # empty first texel (measured: 108 `[: :` clamp errors per startup,
  # first texel of every texture corrupt). Strip it once here rather
  # than in both producers.
  rbx_rp=${rbx_rp# }
  rbx_gp=${rbx_gp# }
  rbx_bp=${rbx_bp# }
  rbx_n=$5
  rbx_sz=$6
  rbx_rgba=$7
  # THE DEVICE'S COPY, and it is not the same table as the one below.
  # fb_blocks (runtime/fbdev.c) samples T_tex and only fb_texture fills
  # it: FB_TEX_ACTIVE = (T_n > 0), so with no fb_texture call every face
  # is drawn FLAT (measured: block floors pure white, walls a uniform
  # purple, no texel detail anywhere). The RBTEX_* parse below is the
  # non-blocks path's private copy for rb_frag, so it can never stand in
  # for this call. Same arguments, same order, same plane strings — the
  # device walks them with strtol and tolerates the leading space.
  fb_texture $1 "$2" "$3" "$4" $5 $6 $7
  rbx_off=$RBTEX_TOTAL
  RBTEX_OFF[$rbx_idx]=$rbx_off
  RBTEX_SZ[$rbx_idx]=$rbx_sz
  RBTEX_RGBA[$rbx_idx]=$rbx_rgba
  rbx_total=$((rbx_n * rbx_n))
  rbx_k=0
  rbx_op=1
  while [ "$rbx_k" -lt "$rbx_total" ]; do
    case $rbx_rp in
      *" "*) rbx_rv=${rbx_rp%% *}; rbx_rp=${rbx_rp#* } ;;
      *) rbx_rv=$rbx_rp; rbx_rp="" ;;
    esac
    case $rbx_gp in
      *" "*) rbx_gv=${rbx_gp%% *}; rbx_gp=${rbx_gp#* } ;;
      *) rbx_gv=$rbx_gp; rbx_gp="" ;;
    esac
    case $rbx_bp in
      *" "*) rbx_bv=${rbx_bp%% *}; rbx_bp=${rbx_bp#* } ;;
      *) rbx_bv=$rbx_bp; rbx_bp="" ;;
    esac
    if [ "$rbx_rv" -lt 0 ]; then rbx_rv=0; fi
    if [ "$rbx_rv" -gt 255 ]; then rbx_rv=255; fi
    if [ "$rbx_gv" -lt 0 ]; then rbx_gv=0; fi
    if [ "$rbx_gv" -gt 255 ]; then rbx_gv=255; fi
    if [ "$rbx_bv" -lt 0 ]; then rbx_bv=0; fi
    if [ "$rbx_bv" -gt 255 ]; then rbx_bv=255; fi
    RBTEX_R+=("$rbx_rv")
    RBTEX_G+=("$rbx_gv")
    RBTEX_B+=("$rbx_bv")
    if [ "$rbx_rgba" -ne 0 ]; then RBTEX_A+=("$rbx_bv"); else RBTEX_A+=("255"); fi
    if [ "$rbx_rgba" -ne 0 ]; then
      if [ "$rbx_bv" -ne 0 ] && [ "$rbx_bv" -ne 255 ]; then rbx_op=0; fi
    fi
    rbx_off=$((rbx_off + 1))
    rbx_k=$((rbx_k + 1))
  done
  RBTEX_OPAQUE[$rbx_idx]=$rbx_op
  RBTEX_TOTAL=$rbx_off
}

# rb_tex_load4: the same load for a texture whose R, G, B and A are all
# real — four planes, four channels. rb_tex_load above is the chan=3/4
# form shared with the block and crack uploads, and it keeps its meaning
# (there plane 3 IS the alpha and the blue is unused), so a label, which
# has an authored blue AND a per-texel alpha, needs this instead of
# reinterpreting one as the other. Measured before this split: the ink
# (248,244,214) a=255 landed as (248,244,255) — blue replaced by the
# alpha, in the private shell copy below and in the device's T_tex.
rb_tex_load4() {
  rbx4_idx=$1
  rbx4_rp=$2
  rbx4_gp=$3
  rbx4_bp=$4
  rbx4_ap=$5
  # one leading space per plane, as in rb_tex_load
  rbx4_rp=${rbx4_rp# }
  rbx4_gp=${rbx4_gp# }
  rbx4_bp=${rbx4_bp# }
  rbx4_ap=${rbx4_ap# }
  rbx4_n=$6
  rbx4_sz=$7
  # the device's copy: the same four planes, stored as RGBA
  fb_texture_rgba4 $1 "$2" "$3" "$4" "$5" $6 $7
  rbx4_off=$RBTEX_TOTAL
  RBTEX_OFF[$rbx4_idx]=$rbx4_off
  RBTEX_SZ[$rbx4_idx]=$rbx4_sz
  RBTEX_RGBA[$rbx4_idx]=1
  rbx4_total=$((rbx4_n * rbx4_n))
  rbx4_k=0
  rbx4_op=1
  while [ "$rbx4_k" -lt "$rbx4_total" ]; do
    case $rbx4_rp in
      *" "*) rbx4_rv=${rbx4_rp%% *}; rbx4_rp=${rbx4_rp#* } ;;
      *) rbx4_rv=$rbx4_rp; rbx4_rp="" ;;
    esac
    case $rbx4_gp in
      *" "*) rbx4_gv=${rbx4_gp%% *}; rbx4_gp=${rbx4_gp#* } ;;
      *) rbx4_gv=$rbx4_gp; rbx4_gp="" ;;
    esac
    case $rbx4_bp in
      *" "*) rbx4_bv=${rbx4_bp%% *}; rbx4_bp=${rbx4_bp#* } ;;
      *) rbx4_bv=$rbx4_bp; rbx4_bp="" ;;
    esac
    case $rbx4_ap in
      *" "*) rbx4_av=${rbx4_ap%% *}; rbx4_ap=${rbx4_ap#* } ;;
      *) rbx4_av=$rbx4_ap; rbx4_ap="" ;;
    esac
    if [ "$rbx4_rv" -lt 0 ]; then rbx4_rv=0; fi
    if [ "$rbx4_rv" -gt 255 ]; then rbx4_rv=255; fi
    if [ "$rbx4_gv" -lt 0 ]; then rbx4_gv=0; fi
    if [ "$rbx4_gv" -gt 255 ]; then rbx4_gv=255; fi
    if [ "$rbx4_bv" -lt 0 ]; then rbx4_bv=0; fi
    if [ "$rbx4_bv" -gt 255 ]; then rbx4_bv=255; fi
    if [ "$rbx4_av" -lt 0 ]; then rbx4_av=0; fi
    if [ "$rbx4_av" -gt 255 ]; then rbx4_av=255; fi
    RBTEX_R+=("$rbx4_rv")
    RBTEX_G+=("$rbx4_gv")
    RBTEX_B+=("$rbx4_bv")
    RBTEX_A+=("$rbx4_av")
    if [ "$rbx4_av" -ne 0 ] && [ "$rbx4_av" -ne 255 ]; then rbx4_op=0; fi
    rbx4_off=$((rbx4_off + 1))
    rbx4_k=$((rbx4_k + 1))
  done
  RBTEX_OPAQUE[$rbx4_idx]=$rbx4_op
  RBTEX_TOTAL=$rbx4_off
}

# rb_tex_sample SLOT U V (U/V milli-uv, may be negative — the floor
# planes tile from world coords): fract-wrap like the shader's
# GL_REPEAT, then the texel. out: rbx_r/rbx_g/rbx_b/rbx_a.
rb_tex_sample() {
  rbx_s=$1
  rbx_uu=$2
  rbx_vv=$3
  rbx_sz2=${RBTEX_SZ[$rbx_s]}
  rbx_fu=$rbx_uu
  while [ "$rbx_fu" -lt 0 ]; do rbx_fu=$((rbx_fu + 1000)); done
  while [ "$rbx_fu" -ge 1000 ]; do rbx_fu=$((rbx_fu - 1000)); done
  rbx_fv=$rbx_vv
  while [ "$rbx_fv" -lt 0 ]; do rbx_fv=$((rbx_fv + 1000)); done
  while [ "$rbx_fv" -ge 1000 ]; do rbx_fv=$((rbx_fv - 1000)); done
  rbx_iu=$((rbx_fu * rbx_sz2 / 1000))
  rbx_iv=$((rbx_fv * rbx_sz2 / 1000))
  rbx_bo=${RBTEX_OFF[$rbx_s]}
  rbx_ti=$((rbx_bo + rbx_iv * rbx_sz2 + rbx_iu))
  rbx_r=${RBTEX_R[$rbx_ti]}
  rbx_g=${RBTEX_G[$rbx_ti]}
  rbx_b=${RBTEX_B[$rbx_ti]}
  rbx_a=${RBTEX_A[$rbx_ti]}
}

# ── projection ─────────────────────────────────────────────────────────
# rb_tv APX APY APZ OX OY OZ SX SY SZ (ap in milli, o in VSC, s in
# milli): object -> view. out: rbv_x/rb_vy/rbv_w (micro-world).
# Matches the vertex shader: p = ap*s/1e6 + o; d = p - (cam + eye);
# rel = yaw-rotated d; w = -rel.z. The eye is C_y + 0.5 world.
rb_tv() {
  rbt_apx=$1
  rbt_apy=$2
  rbt_apz=$3
  rbt_ox=$4
  rbt_oy=$5
  rbt_oz=$6
  rbt_sx=$7
  rbt_sy=$8
  rbt_sz=$9
  rbt_wx=$((rbt_apx * rbt_sx / 1000 + rbt_ox / 1000))
  rbt_wy=$((rbt_apy * rbt_sy / 1000 + rbt_oy / 1000))
  rbt_wz=$((rbt_apz * rbt_sz / 1000 + rbt_oz / 1000))
  rbt_dx=$((rbt_wx - RBC_X / 1000))
  rbt_dy=$((rbt_wy - (RBC_Y + 500000) / 1000))
  rbt_dz=$((rbt_wz - RBC_Z / 1000))
  rbv_x=$(( (rbt_dx * RBC_COS + rbt_dz * RBC_SIN) / VSC ))
  rbv_y=$rbt_dy
  rbv_w=$(( (rbt_dx * RBC_SIN - rbt_dz * RBC_COS) / VSC ))
}

# rb_project X Y W (milli-world): view -> device pixels, KEPT at SSC
# (x1000) for the clipper and rasterizer below. ndcx = x*0.7 + shift*w
# (shift is NDC: VSC/1e6); ndcy = y*0.45; then NDC -> pixels, +y DOWN.
# The multiply by W/H comes BEFORE the final /2 so the truncation is
# at milli-pixels, and the /SSC is SKIPPED: corners stay x1000.
# 0.01 world, in MILLI (the units _tv emits: milli-world). The C
# device's W_NEAR is 0.01 for the same reason: fifty times closer than
# the nearest real surface (0.5), so no drawable cube is ever clipped,
# while a clipped vertex still divides to only ~5600px off-screen (the
# guard band trims the rest). 1000 here (= 1.0 world) ate the whole near
# field — the floor under the camera never drew.
RB_WNEAR=10
rb_project() {
  rbp_x=$1
  rbp_y=$2
  rbp_w=$3
  if [ "$rbp_w" -lt "$RB_WNEAR" ]; then rbp_w=$RB_WNEAR; fi
  rbp_ndx=$((rbp_x * 7 / 10 + RBC_SHIFT * rbp_w / 1000000))
  rbp_ndy=$((rbp_y * 45 / 100))
  rbp_sx=$(( (rbp_ndx * SSC / rbp_w + SSC) * RFBW / 2 ))
  rbp_sy=$(( (SSC - rbp_ndy * SSC / rbp_w) * RFBH / 2 ))
}

# ── the cube pipeline ──────────────────────────────────────────────────
# rb_cube OX OY OZ SX SY SZ R G B — one cube, drawn NOW in call order
# (the painter's algorithm lives in the caller, exactly as the payload
# order used to carry it). o = world decimals, s = scale decimals
# ("1", "0.7", "20"), r/g/b = 0..1 decimals. TEX/DAM come in via the
# rbc_tex/rbc_dam globals (set by the caller — $10+ positionals are
# not used in this codebase).
# Faces are depth-sorted far-to-near (the index order is a fixed face
# list, NOT a depth order).
RB_ORD=(0 0 0 0 0 0 0 0 0 0 0 0)
RB_DEP=(0 0 0 0 0 0 0 0 0 0 0 0)
rb_cube() {
  # BLOCKS MODE: the record IS the draw. The device owns the cube's
  # geometry, faces, shading and painter order, so there is nothing to
  # rasterize here — and nothing to sort, clip or shade in shell.
  if [ "$RBD_BLOCKS" -eq 1 ]; then
    rbd_tx=0
    if [ "$rbc_tex" != "" ]; then rbd_tx=$rbc_tex; fi
    rbd_dm=0
    if [ "$rbc_dam" != "" ]; then rbd_dm=$rbc_dam; fi
    fb_world_bin_append "$1" "$2" "$3" "$4" "$5" "$6" "$7" "$8" "$9" "$rbd_tx" "$rbd_dm"
    return 0
  fi
  rbv_s=$1
  rb_vdec
  rbc_ox=$rbv_v
  rbv_s=$2
  rb_vdec
  rbc_oy=$rbv_v
  rbv_s=$3
  rb_vdec
  rbc_oz=$rbv_v
  rbv_s=$4
  rb_vdec
  rbc_sx=$((rbv_v / 1000))
  rbv_s=$5
  rb_vdec
  rbc_sy=$((rbv_v / 1000))
  rbv_s=$6
  rb_vdec
  rbc_sz=$((rbv_v / 1000))
  rbv_s=$7
  rb_vdec
  # 1000-scale truncate (the vertex shader's ublk = int(dec*1000)):
  # the fragment bridge quantizes tint*shade to 0..127, so the
  # textured path needs the TRUNCATED 1000-scale tint, not the
  # rounded 255-scale below (which is off by one on ~6% of inputs).
  rbc_ur=$((rbv_v / 1000))
  rbc_tr=$(( (rbv_v * 255 + 500000) / 1000000 ))
  rbv_s=$8
  rb_vdec
  rbc_ug=$((rbv_v / 1000))
  rbc_tg=$(( (rbv_v * 255 + 500000) / 1000000 ))
  rbv_s=$9
  rb_vdec
  rbc_ub=$((rbv_v / 1000))
  rbc_tb=$(( (rbv_v * 255 + 500000) / 1000000 ))
  if [ "$rbc_tr" -lt 0 ]; then rbc_tr=0; fi
  if [ "$rbc_tr" -gt 255 ]; then rbc_tr=255; fi
  if [ "$rbc_tg" -lt 0 ]; then rbc_tg=0; fi
  if [ "$rbc_tg" -gt 255 ]; then rbc_tg=255; fi
  if [ "$rbc_tb" -lt 0 ]; then rbc_tb=0; fi
  if [ "$rbc_tb" -gt 255 ]; then rbc_tb=255; fi
  if [ "$rbc_tex" = "" ]; then rbc_tex=-1; fi
  if [ "$rbc_dam" = "" ]; then rbc_dam=0; fi
  rbc_wide=0
  # The world-xz tiling rule: rbc_sx is MILLI world units, and rbc_is_wide
  # is the predicate generated from fbdev.h — no threshold here.
  if rbc_is_wide "$rbc_sx"; then rbc_wide=1; fi
  rbc_thin=0
  if [ "$rbc_sy" -lt 100 ] && [ "$rbc_wide" -eq 0 ]; then rbc_thin=1; fi
  rbc_i=0
  while [ "$rbc_i" -lt 12 ]; do
    rbc_cx=0
    rbc_cy=0
    rbc_cz=0
    rbc_k=0
    while [ "$rbc_k" -lt 3 ]; do
      rbc_ii=$((rbc_i * 3 + rbc_k))
      rbc_vi=${CUBE_I[$rbc_ii]}
      rbc_p0=$((rbc_vi * 3))
      rbc_p1=$((rbc_vi * 3 + 1))
      rbc_p2=$((rbc_vi * 3 + 2))
      rbc_pv0=${CUBE_P[$rbc_p0]}
      rbc_pv1=${CUBE_P[$rbc_p1]}
      rbc_pv2=${CUBE_P[$rbc_p2]}
      rbc_cx=$((rbc_cx + rbc_pv0 * rbc_sx / 1000 + rbc_ox / 1000))
      rbc_cy=$((rbc_cy + rbc_pv1 * rbc_sy / 1000 + rbc_oy / 1000))
      rbc_cz=$((rbc_cz + rbc_pv2 * rbc_sz / 1000 + rbc_oz / 1000))
      rbc_k=$((rbc_k + 1))
    done
    rbc_cx=$((rbc_cx / 3))
    rbc_cy=$((rbc_cy / 3))
    rbc_cz=$((rbc_cz / 3))
    rbc_ddx=$((rbc_cx - RBC_X * 1000))
    rbc_ddz=$((rbc_cz - RBC_Z * 1000))
    rbc_relz=$(( (0 - rbc_ddx * RBC_SIN + rbc_ddz * RBC_COS) / VSC ))
    RB_DEP[$rbc_i]=$((0 - rbc_relz))
    RB_ORD[$rbc_i]=$rbc_i
    rbc_i=$((rbc_i + 1))
  done
  rbc_i=1
  while [ "$rbc_i" -lt 12 ]; do
    rbc_t=${RB_ORD[$rbc_i]}
    rbc_td=${RB_DEP[$rbc_t]}
    rbc_a=$((rbc_i - 1))
    while [ "$rbc_a" -ge 0 ]; do
      rbc_ao=${RB_ORD[$rbc_a]}
      rbc_ad=${RB_DEP[$rbc_ao]}
      rbc_ap1=$((rbc_a + 1))
      if [ "$rbc_ad" -lt "$rbc_td" ]; then RB_ORD[$rbc_ap1]=$rbc_ao; else break; fi
      rbc_a=$((rbc_a - 1))
    done
    rbc_ap1=$((rbc_a + 1))
    RB_ORD[$rbc_ap1]=$rbc_t
    rbc_i=$((rbc_i + 1))
  done
  rbc_b=0
  while [ "$rbc_b" -lt 12 ]; do
    rbc_fi=${RB_ORD[$rbc_b]}
    rb_face $rbc_fi
    rbc_b=$((rbc_b + 1))
  done
}

# polygon buffers (the clipped screen-space polygon + its shade,
# texture-space corners and view depths — 8 is the exact bound:
# 3 + 5 clip planes).
# PU/PV carry the PERSPECTIVE-NUMERATOR uv/w and PW the DENOMINATOR 1/w
# (both x RBF_PCK; see rb_face): the guard-band clip interpolates these
# linearly (which is exactly perspective-correct), and rb_tri recovers
# u = (uv/w)/(1/w) per pixel — the GPU's own varying interpolation.
# Storing u,v,w separately and dividing per pixel would be screen-linear
# (measured: the floor's v tiling crawled through ~15 texel rows over the
# whole screen instead of wrapping through ~32 like the oracle).
RB_PX=(0 0 0 0 0 0 0 0)
RB_PY=(0 0 0 0 0 0 0 0)
RB_PS=(0 0 0 0 0 0 0 0)
RB_PU=(0 0 0 0 0 0 0 0)
RB_PV=(0 0 0 0 0 0 0 0)
RB_PW=(0 0 0 0 0 0 0 0)
RB_QX=(0 0 0 0 0 0 0 0)
RB_QY=(0 0 0 0 0 0 0 0)
RB_QS=(0 0 0 0 0 0 0 0)
RB_QU=(0 0 0 0 0 0 0 0)
RB_QV=(0 0 0 0 0 0 0 0)
RB_QW=(0 0 0 0 0 0 0 0)
# perspective-correct fixed-point scale: PW = RBF_PCK/w (w = view depth
# in milli, >= RB_WNEAR = 10, so PW <= 100000); PU = u*RBF_PCK/w. With
# wide-box UVs spanning +/-2e7 milli-world, PU spans +/-2e12 and the
# per-pixel numerator sum (weights <= 1000) stays below ~6e15 — inside
# int64 with room (the C backend lowers the same shapes; bash $(( ))
# is int64 too).
RBF_PCK=1000000

# rb_wuv VI: world-uv for wide boxes. Face-aware: top/bottom use (x,z); +Z/-Z use (x,y); +X/-X use (z,y).
rb_wuv() {
  rbf_wi=$1
  rbf_wp0=$((rbf_wi * 3))
  rbf_wp1=$((rbf_wi * 3 + 1))
  rbf_wp2=$((rbf_wi * 3 + 2))
  rbf_wpx=${CUBE_P[$rbf_wp0]}
  rbfwpy=${CUBE_P[$rbf_wp1]}
  rbfwpz=${CUBE_P[$rbf_wp2]}
  if [ "$rbf_fn" -eq 2 ] || [ "$rbf_fn" -eq 3 ]; then
    # +Z / -Z faces: horizontal = world X, vertical = world Y
    rbf_uu=$((rbf_wpx * rbc_sx / 1000 + rbc_ox / 1000))
    rbf_vv=$((rbfwpy * rbc_sy / 1000 + rbc_oy / 1000))
  elif [ "$rbf_fn" -eq 4 ] || [ "$rbf_fn" -eq 5 ]; then
    # +X / -X faces: horizontal = world Z, vertical = world Y
    rbf_uu=$((rbfwpz * rbc_sz / 1000 + rbc_oz / 1000))
    rbf_vv=$((rbfwpy * rbc_sy / 1000 + rbc_oy / 1000))
  else
    # top/bottom: horizontal = world X, vertical = world Z
    rbf_uu=$((rbf_wpx * rbc_sx / 1000 + rbc_ox / 1000))
    rbf_vv=$((rbfwpz * rbc_sz / 1000 + rbc_oz / 1000))
  fi
}

# rb_face FI: one triangle of the current cube (reads rbc_*). Back-face
# cull (all three vertices away), near-plane clip, guard-band clip,
# then fan-triangulate into rb_tri. UVs are the cube's own CUBE_UV
# corners — EXCEPT a wide box (the floor/ceiling planes): the vertex
# shader passes WORLD xz there so the texture tiles once per unit.
rb_face() {
  rbf_fi=$1
  rbf_fn=$((rbf_fi / 2))
  rbf_nj0=$((rbf_fn * 3))
  rbf_nj1=$((rbf_fn * 3 + 1))
  rbf_nj2=$((rbf_fn * 3 + 2))
  rbf_n0=${FACE_N[$rbf_nj0]}
  rbf_n1=${FACE_N[$rbf_nj1]}
  rbf_n2=${FACE_N[$rbf_nj2]}
  rbf_nvx=$(( (rbf_n0 * RBC_COS + rbf_n2 * RBC_SIN) / VSC ))
  rbf_nvz=$(( (0 - rbf_n0 * RBC_SIN + rbf_n2 * RBC_COS) / VSC ))
  rbf_front=0
  rbf_e=0
  while [ "$rbf_e" -lt 3 ]; do
    rbf_ii=$((rbf_fi * 3 + rbf_e))
    rbf_vi=${CUBE_I[$rbf_ii]}
    rbf_p0=$((rbf_vi * 3))
    rbf_p1=$((rbf_vi * 3 + 1))
    rbf_p2=$((rbf_vi * 3 + 2))
    rbf_pv0=${CUBE_P[$rbf_p0]}
    rbf_pv1=${CUBE_P[$rbf_p1]}
    rbf_pv2=${CUBE_P[$rbf_p2]}
    rbf_fx=$((rbf_pv0 * rbc_sx / 1000 + rbc_ox / 1000 - RBC_X / 1000))
    rbf_fy=$((rbf_pv1 * rbc_sy / 1000 + rbc_oy / 1000 - (RBC_Y + 500000) / 1000))
    rbf_fz=$((rbf_pv2 * rbc_sz / 1000 + rbc_oz / 1000 - RBC_Z / 1000))
    rbf_dx=$(( (rbf_fx * RBC_COS + rbf_fz * RBC_SIN) / VSC ))
    rbf_dz=$(( (0 - rbf_fx * RBC_SIN + rbf_fz * RBC_COS) / VSC ))
    # VISIBLE = normal points TOWARD the eye: N.(eye-P) > 0, i.e. N.P < 0
    # (eye at the view-space origin). Compare RAW (no divisor): the old
    # / (VSC*1000) crushed every dot to 0 (numerator ~1e4 milli-scale,
    # divisor 1e9), so the cull was a no-op keeping everything. Bash
    # values are milli-scale but the SIGN matches the C backend (which
    # compares raw >= 0.0), so the raw sign is the verdict.
    rbf_dot=$(( rbf_nvx * rbf_dx + rbf_n1 * rbf_fy + rbf_nvz * rbf_dz ))
    if [ "$rbf_dot" -le 0 ]; then rbf_front=1; fi
    rbf_e=$((rbf_e + 1))
  done
  # Wide (background-plane) boxes skip the cull: the device draws bg
  # with depth writes OFF, so every bg triangle passes and index order
  # wins ties — the floor/ceiling BOTTOM faces (drawn after the tops)
  # cover the tops where they overlap (measured: the oracle's dirt is
  # shade-500 dark, not shade-1000). The painter's far-to-near order
  # reproduces that here (top/bottom centroids share x/z, so their
  # depths tie exactly and the stable sort keeps index order).
  # Thin overlay boxes (grass patches: 0.05 tall at the floor) skip the
  # BOTTOM face (fn 1) outright: it sits at y=0.475, BELOW the floor
  # plane's top (0.5), so the device's depth test always resolves it
  # behind the floor — and the painter draws the floor first, so a kept
  # bottom would wrongly cover the dirt. The TOP face (whose grass texels
  # face up, and which the device draws) is kept: the eye is ~0.9 above
  # the patch. Side faces keep the normal cull.
  # (Note the /(VSC*1000) divisor crushes every dot to 0 in practice, so
  # the cull is currently a no-op keeping everything — the skips only
  # matter once the divisor is fixed; they document the intended faces.)
  if [ "$rbc_thin" -eq 1 ] && [ "$rbf_fn" -eq 1 ]; then return; fi
  if [ "$rbf_front" -eq 0 ]; then
    if [ "$rbc_wide" -eq 1 ]; then :;
    else return; fi
  fi
  rbf_np=0
  rbf_k=0
  while [ "$rbf_k" -lt 3 ]; do
    rbf_k2=$(( (rbf_k + 1) % 3 ))
    rbf_ij0=$((rbf_fi * 3 + rbf_k))
    rbf_ij1=$((rbf_fi * 3 + rbf_k2))
    rbf_ia=${CUBE_I[$rbf_ij0]}
    rbf_ib=${CUBE_I[$rbf_ij1]}
    rbf_s0=${CUBE_SHADE[$rbf_ia]}
    rbf_s1=${CUBE_SHADE[$rbf_ib]}
    rbf_uj0=$((rbf_ia * 2))
    rbf_vj0=$((rbf_ia * 2 + 1))
    rbf_uj1=$((rbf_ib * 2))
    rbf_vj1=$((rbf_ib * 2 + 1))
    rbf_u0=${CUBE_UV[$rbf_uj0]}
    rbf_v0=${CUBE_UV[$rbf_vj0]}
    rbf_u1=${CUBE_UV[$rbf_uj1]}
    rbf_v1=${CUBE_UV[$rbf_vj1]}
    rbf_pj0=$((rbf_ia * 3))
    rbf_pj1=$((rbf_ia * 3 + 1))
    rbf_pj2=$((rbf_ia * 3 + 2))
    rbf_qj0=$((rbf_ib * 3))
    rbf_qj1=$((rbf_ib * 3 + 1))
    rbf_qj2=$((rbf_ib * 3 + 2))
    rbf_ia0=${CUBE_P[$rbf_pj0]}
    rbf_ia1=${CUBE_P[$rbf_pj1]}
    rbf_ia2=${CUBE_P[$rbf_pj2]}
    rbf_ib0=${CUBE_P[$rbf_qj0]}
    rbf_ib1=${CUBE_P[$rbf_qj1]}
    rbf_ib2=${CUBE_P[$rbf_qj2]}
    rb_tv $rbf_ia0 $rbf_ia1 $rbf_ia2 $rbc_ox $rbc_oy $rbc_oz $rbc_sx $rbc_sy $rbc_sz
    rbf_ax=$rbv_x
    rbf_ay=$rbv_y
    rbf_aw=$rbv_w
    rb_tv $rbf_ib0 $rbf_ib1 $rbf_ib2 $rbc_ox $rbc_oy $rbc_oz $rbc_sx $rbc_sy $rbc_sz
    rbf_bx=$rbv_x
    rbf_by=$rbv_y
    rbf_bw=$rbv_w
    if [ "$rbf_aw" -gt "$RB_WNEAR" ]; then
      if [ "$rbf_np" -lt 8 ]; then
        rb_project $rbf_ax $rbf_ay $rbf_aw
        RB_PX[$rbf_np]=$rbp_sx
        RB_PY[$rbf_np]=$rbp_sy
        RB_PS[$rbf_np]=$rbf_s0
        if [ "$rbc_wide" -eq 1 ]; then rb_wuv $rbf_ia; else rbf_uu=$((rbf_u0 * 1000)); rbf_vv=$((rbf_v0 * 1000)); fi
        RB_PU[$rbf_np]=$((rbf_uu * RBF_PCK / rbf_aw))
        RB_PV[$rbf_np]=$((rbf_vv * RBF_PCK / rbf_aw))
        RB_PW[$rbf_np]=$((RBF_PCK / rbf_aw))
        rbf_np=$((rbf_np + 1))
      fi
    fi
    rbf_cross=0
    if [ "$rbf_aw" -gt "$RB_WNEAR" ]; then
      if [ "$rbf_bw" -le "$RB_WNEAR" ]; then rbf_cross=1; fi
    else
      if [ "$rbf_bw" -gt "$RB_WNEAR" ]; then rbf_cross=1; fi
    fi
    if [ "$rbf_cross" -eq 1 ]; then
      if [ "$rbf_np" -lt 8 ]; then
        rbf_u=$(( (RB_WNEAR - rbf_aw) * 1000 / (rbf_bw - rbf_aw) ))
        rbf_ix=$((rbf_ax + (rbf_bx - rbf_ax) * rbf_u / 1000))
        rbf_iy=$((rbf_ay + (rbf_by - rbf_ay) * rbf_u / 1000))
        rb_project $rbf_ix $rbf_iy $RB_WNEAR
        RB_PX[$rbf_np]=$rbp_sx
        RB_PY[$rbf_np]=$rbp_sy
        RB_PS[$rbf_np]=$((rbf_s0 + (rbf_s1 - rbf_s0) * rbf_u / 1000))
        if [ "$rbc_wide" -eq 1 ]; then
          rb_wuv $rbf_ia
          rbf_wa=$rbf_uu
          rbf_wb=$rbf_vv
          rb_wuv $rbf_ib
          rbf_uu=$((rbf_wa + (rbf_uu - rbf_wa) * rbf_u / 1000))
          rbf_vv=$((rbf_wb + (rbf_vv - rbf_wb) * rbf_u / 1000))
        else
          rbf_ud=$((rbf_u1 - rbf_u0))
          rbf_vd=$((rbf_v1 - rbf_v0))
          rbf_uu=$((rbf_u0 * 1000 + rbf_ud * rbf_u))
          rbf_vv=$((rbf_v0 * 1000 + rbf_vd * rbf_u))
        fi
        # the crossing sits exactly at w = RB_WNEAR: its perspective
        # ratios are exact here (no interpolation of an interpolation).
        RB_PU[$rbf_np]=$((rbf_uu * RBF_PCK / RB_WNEAR))
        RB_PV[$rbf_np]=$((rbf_vv * RBF_PCK / RB_WNEAR))
        RB_PW[$rbf_np]=$((RBF_PCK / RB_WNEAR))
        rbf_np=$((rbf_np + 1))
      fi
    fi
    rbf_k=$((rbf_k + 1))
  done
  if [ "$rbf_np" -lt 3 ]; then return; fi
  # guard-band clip: 4 passes into the second buffer
  rbf_k=0
  while [ "$rbf_k" -lt 4 ]; do
    if [ "$rbf_k" -eq 0 ]; then rbf_nx=$SSC; rbf_ny=0; rbf_dd=$SSC; fi
    if [ "$rbf_k" -eq 1 ]; then rbf_nx=$((0 - SSC)); rbf_ny=0; rbf_dd=$(( (RFBW + 1) * SSC )); fi
    if [ "$rbf_k" -eq 2 ]; then rbf_nx=0; rbf_ny=$SSC; rbf_dd=$SSC; fi
    if [ "$rbf_k" -eq 3 ]; then rbf_nx=0; rbf_ny=$((0 - SSC)); rbf_dd=$(( (RFBH + 1) * SSC )); fi
    rbf_m=0
    rbf_e=0
    while [ "$rbf_e" -lt "$rbf_np" ]; do
      rbf_e2=$(( (rbf_e + 1) % rbf_np ))
      rbf_ex=${RB_PX[$rbf_e]}
      rbf_ey=${RB_PY[$rbf_e]}
      rbf_ex2=${RB_PX[$rbf_e2]}
      rbf_ey2=${RB_PY[$rbf_e2]}
      rbf_d0=$(( (rbf_ex * rbf_nx + rbf_ey * rbf_ny) / SSC + rbf_dd ))
      rbf_d1=$(( (rbf_ex2 * rbf_nx + rbf_ey2 * rbf_ny) / SSC + rbf_dd ))
      if [ "$rbf_d0" -ge 0 ]; then
        if [ "$rbf_m" -lt 8 ]; then
          RB_QX[$rbf_m]=$rbf_ex
          RB_QY[$rbf_m]=$rbf_ey
          RB_QS[$rbf_m]=${RB_PS[$rbf_e]}
          RB_QU[$rbf_m]=${RB_PU[$rbf_e]}
          RB_QV[$rbf_m]=${RB_PV[$rbf_e]}
          RB_QW[$rbf_m]=${RB_PW[$rbf_e]}
          rbf_m=$((rbf_m + 1))
        fi
      fi
      rbf_cc=0
      if [ "$rbf_d0" -ge 0 ]; then
        if [ "$rbf_d1" -lt 0 ]; then rbf_cc=1; fi
      else
        if [ "$rbf_d1" -ge 0 ]; then rbf_cc=1; fi
      fi
      if [ "$rbf_cc" -eq 1 ]; then
        if [ "$rbf_m" -lt 8 ]; then
          # milli-milli (1e6) crossing parameter: the screen-space
          # coords here span ±2e8 (near-plane-interpolated verts
          # divide milli-offsets by w=10 milli), so a 0..1000 `cu`
          # truncates crossings like 0.2189 to 0 — snapping the point
          # onto a far vertex and deleting the whole near-field half
          # of the polygon (measured: the left floor half vanished).
          # 1e6 keeps the products (~4e14) inside 64-bit with room.
          rbf_cu=$((rbf_d0 * 1000000 / (rbf_d0 - rbf_d1)))
          RB_QX[$rbf_m]=$((rbf_ex + (rbf_ex2 - rbf_ex) * rbf_cu / 1000000))
          RB_QY[$rbf_m]=$((rbf_ey + (rbf_ey2 - rbf_ey) * rbf_cu / 1000000))
          rbf_es=${RB_PS[$rbf_e]}
          rbf_es2=${RB_PS[$rbf_e2]}
          RB_QS[$rbf_m]=$((rbf_es + (rbf_es2 - rbf_es) * rbf_cu / 1000000))
          rbf_eu=${RB_PU[$rbf_e]}
          rbf_eu2=${RB_PU[$rbf_e2]}
          RB_QU[$rbf_m]=$((rbf_eu + (rbf_eu2 - rbf_eu) * rbf_cu / 1000000))
          rbf_ev=${RB_PV[$rbf_e]}
          rbf_ev2=${RB_PV[$rbf_e2]}
          RB_QV[$rbf_m]=$((rbf_ev + (rbf_ev2 - rbf_ev) * rbf_cu / 1000000))
          # the 1/w denominator rides the same linear crossing (uv/w and
          # 1/w are both linear in screen space — that is what makes the
          # per-pixel divide perspective-correct).
          rbf_ew=${RB_PW[$rbf_e]}
          rbf_ew2=${RB_PW[$rbf_e2]}
          RB_QW[$rbf_m]=$((rbf_ew + (rbf_ew2 - rbf_ew) * rbf_cu / 1000000))
          rbf_m=$((rbf_m + 1))
        fi
      fi
      rbf_e=$((rbf_e + 1))
    done
    rbf_np=$rbf_m
    rbf_e=0
    while [ "$rbf_e" -lt "$rbf_np" ]; do
      RB_PX[$rbf_e]=${RB_QX[$rbf_e]}
      RB_PY[$rbf_e]=${RB_QY[$rbf_e]}
      RB_PS[$rbf_e]=${RB_QS[$rbf_e]}
      RB_PU[$rbf_e]=${RB_QU[$rbf_e]}
      RB_PV[$rbf_e]=${RB_QV[$rbf_e]}
      RB_PW[$rbf_e]=${RB_QW[$rbf_e]}
      rbf_e=$((rbf_e + 1))
    done
    rbf_k=$((rbf_k + 1))
  done
  if [ "$rbf_np" -lt 3 ]; then return; fi
  # fan-triangulate (triangle corners via globals — 15 args would need
  # $10+ positionals)
  rbf_k=2
  while [ "$rbf_k" -lt "$rbf_np" ]; do
    rbf_k1=$((rbf_k - 1))
    rbt_x0=${RB_PX[0]}
    rbt_y0=${RB_PY[0]}
    rbt_s0=${RB_PS[0]}
    rbt_u0=${RB_PU[0]}
    rbt_v0=${RB_PV[0]}
    rbt_w0=${RB_PW[0]}
    rbt_x1=${RB_PX[$rbf_k1]}
    rbt_y1=${RB_PY[$rbf_k1]}
    rbt_s1=${RB_PS[$rbf_k1]}
    rbt_u1=${RB_PU[$rbf_k1]}
    rbt_v1=${RB_PV[$rbf_k1]}
    rbt_w1=${RB_PW[$rbf_k1]}
    rbt_x2=${RB_PX[$rbf_k]}
    rbt_y2=${RB_PY[$rbf_k]}
    rbt_s2=${RB_PS[$rbf_k]}
    rbt_u2=${RB_PU[$rbf_k]}
    rbt_v2=${RB_PV[$rbf_k]}
    rbt_w2=${RB_PW[$rbf_k]}
    rb_tri
    rbf_k=$((rbf_k + 1))
  done
}

# rb_tri: rasterize one triangle (corners in rbt_x0/y0/s0/u0/v0/w0 ..
# x2.., the cube's tint in rbc_tr/tg/tb, texture/damage in rbc_tex/dam).
# Winding-normalised half-plane coverage + barycentric shade AND uv
# (the fragment varying). The uv corners carry the PERSPECTIVE-NUMERATOR
# uv/w and w corners the DENOMINATOR 1/w (both x RBF_PCK); the
# per-pixel u = (uv/w)/(1/w) is the GPU's perspective-correct
# interpolation, not a screen-linear lerp (which mistiled the floor).
# The fill coalesces same-colour runs on the
# FLAT path; the TEXTURED path paints per pixel (every pixel differs).
rb_tri() {
  rbt_area=$(( (rbt_x1 - rbt_x0) * (rbt_y2 - rbt_y0) - (rbt_y1 - rbt_y0) * (rbt_x2 - rbt_x0) ))
  rbt_area=$((rbt_area / SSC))
  if [ "$rbt_area" -eq 0 ]; then return; fi
  if [ "$rbt_area" -lt 0 ]; then
    rbt_t=$rbt_x1; rbt_x1=$rbt_x2; rbt_x2=$rbt_t
    rbt_t=$rbt_y1; rbt_y1=$rbt_y2; rbt_y2=$rbt_t
    rbt_t=$rbt_s1; rbt_s1=$rbt_s2; rbt_s2=$rbt_t
    rbt_t=$rbt_u1; rbt_u1=$rbt_u2; rbt_u2=$rbt_t
    rbt_t=$rbt_v1; rbt_v1=$rbt_v2; rbt_v2=$rbt_t
    rbt_t=$rbt_w1; rbt_w1=$rbt_w2; rbt_w2=$rbt_t
    rbt_area=$((0 - rbt_area))
  fi
  if [ "$rbt_x0" -lt "$rbt_x1" ]; then
    if [ "$rbt_x0" -lt "$rbt_x2" ]; then rbt_minx=$rbt_x0; else rbt_minx=$rbt_x2; fi
  else
    if [ "$rbt_x1" -lt "$rbt_x2" ]; then rbt_minx=$rbt_x1; else rbt_minx=$rbt_x2; fi
  fi
  if [ "$rbt_x0" -gt "$rbt_x1" ]; then
    if [ "$rbt_x0" -gt "$rbt_x2" ]; then rbt_maxx=$rbt_x0; else rbt_maxx=$rbt_x2; fi
  else
    if [ "$rbt_x1" -gt "$rbt_x2" ]; then rbt_maxx=$rbt_x1; else rbt_maxx=$rbt_x2; fi
  fi
  if [ "$rbt_y0" -lt "$rbt_y1" ]; then
    if [ "$rbt_y0" -lt "$rbt_y2" ]; then rbt_miny=$rbt_y0; else rbt_miny=$rbt_y2; fi
  else
    if [ "$rbt_y1" -lt "$rbt_y2" ]; then rbt_miny=$rbt_y1; else rbt_miny=$rbt_y2; fi
  fi
  if [ "$rbt_y0" -gt "$rbt_y1" ]; then
    if [ "$rbt_y0" -gt "$rbt_y2" ]; then rbt_maxy=$rbt_y0; else rbt_maxy=$rbt_y2; fi
  else
    if [ "$rbt_y1" -gt "$rbt_y2" ]; then rbt_maxy=$rbt_y1; else rbt_maxy=$rbt_y2; fi
  fi
  rbt_minx=$((rbt_minx / SSC))
  rbt_maxx=$((rbt_maxx / SSC + 1))
  rbt_miny=$((rbt_miny / SSC))
  rbt_maxy=$((rbt_maxy / SSC + 1))
  if [ "$rbt_maxx" -lt 0 ]; then return; fi
  if [ "$rbt_maxy" -lt 0 ]; then return; fi
  if [ "$rbt_minx" -ge "$RFBW" ]; then return; fi
  if [ "$rbt_miny" -ge "$RFBH" ]; then return; fi
  if [ "$rbt_minx" -lt 0 ]; then rbt_minx=0; fi
  if [ "$rbt_miny" -lt 0 ]; then rbt_miny=0; fi
  rbt_bw=$((RFBW - 1))
  rbt_bh=$((RFBH - 1))
  if [ "$rbt_maxx" -gt "$rbt_bw" ]; then rbt_maxx=$rbt_bw; fi
  if [ "$rbt_maxy" -gt "$rbt_bh" ]; then rbt_maxy=$rbt_bh; fi
  # TRIS MODE: hand the clipped triangle to the device's integer
  # rasterizer. Same corners, same area, same box, same face state — the
  # per-pixel loop below is the only thing that moves, and it is the same
  # arithmetic (fb_tris is a transcription of this loop and rb_frag).
  if [ "$RBD_TRI" -eq 1 ]; then
     fb_tris_bin_append $rbt_x0 $rbt_y0 $rbt_s0 $rbt_u0 $rbt_v0 $rbt_w0 $rbt_x1 $rbt_y1 $rbt_s1 $rbt_u1 $rbt_v1 $rbt_w1 $rbt_x2 $rbt_y2 $rbt_s2 $rbt_u2 $rbt_v2 $rbt_w2 $rbt_area $rbt_minx $rbt_miny $rbt_maxx $rbt_maxy $rbc_ur $rbc_ug $rbc_ub $rbc_tex $rbc_dam
    return 0
  fi
  rbt_texd=0
  if [ "$rbc_tex" -ge 0 ]; then
    rbt_tsz=${RBTEX_SZ[$rbc_tex]}
    if [ "$rbt_tsz" -gt 0 ]; then rbt_texd=1; fi
  fi
  rbt_y=$rbt_miny
  while [ "$rbt_y" -le "$rbt_maxy" ]; do
    rbt_cy=$((rbt_y * SSC + SSC / 2))
    rbt_runx=-1
    rbt_runlen=0
    rbt_runhex=""
    rbt_x=$rbt_minx
    while [ "$rbt_x" -le "$rbt_maxx" ]; do
      rbt_cx=$((rbt_x * SSC + SSC / 2))
      rbt_e0=$(( (rbt_x1 - rbt_x0) * (rbt_cy - rbt_y0) - (rbt_y1 - rbt_y0) * (rbt_cx - rbt_x0) ))
      rbt_e1=$(( (rbt_x2 - rbt_x1) * (rbt_cy - rbt_y1) - (rbt_y2 - rbt_y1) * (rbt_cx - rbt_x1) ))
      rbt_e2=$(( (rbt_x0 - rbt_x2) * (rbt_cy - rbt_y2) - (rbt_y0 - rbt_y2) * (rbt_cx - rbt_x2) ))
      rbt_in=1
      if [ "$rbt_e0" -lt 0 ]; then rbt_in=0; fi
      if [ "$rbt_e1" -lt 0 ]; then rbt_in=0; fi
      if [ "$rbt_e2" -lt 0 ]; then rbt_in=0; fi
      if [ "$rbt_in" -eq 1 ]; then
        rbt_p0=$(( (rbt_x1 - rbt_cx) * (rbt_y2 - rbt_cy) ))
        rbt_p1=$(( (rbt_y1 - rbt_cy) * (rbt_x2 - rbt_cx) ))
        rbt_bw0=$(( (rbt_p0 - rbt_p1) / rbt_area ))
        rbt_p2=$(( (rbt_x2 - rbt_cx) * (rbt_y0 - rbt_cy) ))
        rbt_p3=$(( (rbt_y2 - rbt_cy) * (rbt_x0 - rbt_cx) ))
        rbt_bw1=$(( (rbt_p2 - rbt_p3) / rbt_area ))
        rbt_q0=$((rbt_bw0 * rbt_s0 + rbt_bw1 * rbt_s1))
        rbt_q1=$((SSC - rbt_bw0 - rbt_bw1))
        rbt_q2=$((rbt_q1 * rbt_s2))
        rbt_sh=$(( (rbt_q0 + rbt_q2) / SSC ))
        if [ "$rbt_sh" -lt 0 ]; then rbt_sh=0; fi
        if [ "$rbt_sh" -gt 1000 ]; then rbt_sh=1000; fi
        if [ "$rbt_texd" -eq 1 ]; then
          # perspective-correct uv: the corners hold uv/w (x RBF_PCK) and
          # 1/w (x RBF_PCK); both are linear in screen space, so the
          # barycentric sums below are exact, and u = sum(u/w)/sum(1/w).
          rbt_q0=$((rbt_bw0 * rbt_u0 + rbt_bw1 * rbt_u1))
          rbt_q1=$((SSC - rbt_bw0 - rbt_bw1))
          rbt_q2=$((rbt_q1 * rbt_u2))
          rbt_uw=$((rbt_q0 + rbt_q2))
          rbt_q0=$((rbt_bw0 * rbt_v0 + rbt_bw1 * rbt_v1))
          rbt_q1=$((SSC - rbt_bw0 - rbt_bw1))
          rbt_q2=$((rbt_q1 * rbt_v2))
          rbt_vw=$((rbt_q0 + rbt_q2))
          rbt_q0=$((rbt_bw0 * rbt_w0 + rbt_bw1 * rbt_w1))
          rbt_q1=$((SSC - rbt_bw0 - rbt_bw1))
          rbt_q2=$((rbt_q1 * rbt_w2))
          rbt_iw=$((rbt_q0 + rbt_q2))
          if [ "$rbt_iw" -eq 0 ]; then rbt_iw=1; fi
          rbt_uu=$((rbt_uw / rbt_iw))
          rbt_vv=$((rbt_vw / rbt_iw))
          rbp_ftr=$rbc_tr
          rbp_ftg=$rbc_tg
          rbp_ftb=$rbc_tb
          rbp_fsh=$rbt_sh
          rbp_ftx=$rbc_tex
          rbp_fdam=$rbc_dam
          rbp_fx=$rbt_x
          rbp_fy=$rbt_y
          rbp_fu=$rbt_uu
          rbp_fv=$rbt_vv
          rb_frag
          rb_mkhex $rbp_fr $rbp_fg $rbp_fb
          # NOTE: no run-coalescing here (unlike the flat path): the
          # barycentric shade varies per pixel, so adjacent textured
          # pixels essentially never share a colour — the compare was
          # measured as pure overhead. One splice per pixel it is.
          rb_putrun $rbt_y $rbt_x 1 "$rb_pxhex"
        else
          # FLAT (untextured) path: the device runs slot 0 through the
          # SAME 127-scale fragment program against a white standby
          # texture (out = vcolor*255/128, max 253) — NOT a 255-scale
          # tint (which overshoots by ~2: ceiling (30,30,35) vs the
          # oracle's (29,29,33)). Same vertex-quantize + bridge chain
          # as rb_frag, with texel 255.
          rbt_vr=$((rbt_sh * rbc_ur / 1000))
          rbt_vr=$((rbt_vr * 127 / 1000))
          rbt_vg=$((rbt_sh * rbc_ug / 1000))
          rbt_vg=$((rbt_vg * 127 / 1000))
          rbt_vb=$((rbt_sh * rbc_ub / 1000))
          rbt_vb=$((rbt_vb * 127 / 1000))
          if [ "$rbt_vr" -lt 0 ]; then rbt_vr=0; fi
          if [ "$rbt_vg" -lt 0 ]; then rbt_vg=0; fi
          if [ "$rbt_vb" -lt 0 ]; then rbt_vb=0; fi
          rbt_r=$((rbt_vr * 255 / 128))
          rbt_g=$((rbt_vg * 255 / 128))
          rbt_b=$((rbt_vb * 255 / 128))
          rb_mkhex $rbt_r $rbt_g $rbt_b
          if [ "$rbt_runx" -ge 0 ]; then
            if [ "$rb_pxhex" = "$rbt_runhex" ]; then
              rbt_runlen=$((rbt_runlen + 1))
            else
              rb_putrun $rbt_y $rbt_runx $rbt_runlen "$rbt_runhex"
              rbt_runx=$rbt_x
              rbt_runlen=1
              rbt_runhex=$rb_pxhex
            fi
          else
            rbt_runx=$rbt_x
            rbt_runlen=1
            rbt_runhex=$rb_pxhex
          fi
        fi
      else
        if [ "$rbt_runx" -ge 0 ]; then
          rb_putrun $rbt_y $rbt_runx $rbt_runlen "$rbt_runhex"
          rbt_runx=-1
          rbt_runlen=0
          rbt_runhex=""
        fi
      fi
      rbt_x=$((rbt_x + 1))
    done
    if [ "$rbt_runx" -ge 0 ]; then rb_putrun $rbt_y $rbt_runx $rbt_runlen "$rbt_runhex"; fi
    rbt_y=$((rbt_y + 1))
  done
}

# rb_frag: ONE pixel of the game's dynamic fragment program.
#   in: rbp_ftr/ftg/ftb (tint 0..255), rbp_fsh (shade 0..1000),
#       rbp_ftx (texture slot), rbp_fdam, rbp_fx/fy (device px),
#       rbp_fu/fv (milli-uv)
#   out: rbp_fr/fg/fb
# The tint enters at the shader's 0..127 vcolor scale
# (mimecroft-frag.sh: vcolor = int(vColor*127), out = vcolor*tex/128,
# max 253): the vertex quantize (shade*ublk/1000) and the bridge
# (*127/1000) are replicated exactly from the 1000-scale rbc_u*
# (see rb_cube), NOT from the rounded 255-scale rbp_f*.
# Order = emit_fragment_shader: texture -> CRT scanline -> crack ->
# corruption -> vignette -> clamp. The scanline/vignette exist only
# when RBF_CRT=1, the streaks only when RBF_CORRUPT=1, and the vignette
# centres on RBF_VW/RBF_VH (the --view bake).
rb_frag() {
  rbx_s=$rbp_ftx
  rbx_uu=$rbp_fu
  rbx_vv=$rbp_fv
  rb_tex_sample $rbx_s $rbx_uu $rbx_vv
  rbp_tr=$((rbp_fsh * rbc_ur / 1000))
  rbp_tr=$((rbp_tr * 127 / 1000))
  rbp_tg=$((rbp_fsh * rbc_ug / 1000))
  rbp_tg=$((rbp_tg * 127 / 1000))
  rbp_tb=$((rbp_fsh * rbc_ub / 1000))
  rbp_tb=$((rbp_tb * 127 / 1000))
  if [ "$rbp_tr" -lt 0 ]; then rbp_tr=0; fi
  if [ "$rbp_tg" -lt 0 ]; then rbp_tg=0; fi
  if [ "$rbp_tb" -lt 0 ]; then rbp_tb=0; fi
  rbp_fr=$((rbp_tr * rbx_r / 128))
  rbp_fg=$((rbp_tg * rbx_g / 128))
  rbp_fb=$((rbp_tb * rbx_b / 128))
  if [ "$RBF_CRT" -eq 1 ]; then
    rbp_scan=$((rbp_fy % 6))
    if [ "$rbp_scan" -eq 0 ]; then
      rbp_fr=$((rbp_fr * 90 / 100))
      rbp_fg=$((rbp_fg * 90 / 100))
      rbp_fb=$((rbp_fb * 90 / 100))
    fi
  fi
  if [ "$rbp_fdam" -gt 0 ]; then
    rbp_csz=${RBTEX_SZ[9]}
    if [ "$rbp_csz" -gt 0 ]; then
      rbx_s=9
      rbx_uu=$rbp_fu
      rbx_vv=$rbp_fv
      rb_tex_sample $rbx_s $rbx_uu $rbx_vv
      rbp_mix=$((rbp_fdam * rbx_a / 4))
      if [ "$rbp_mix" -gt 127 ]; then rbp_mix=127; fi
      rbp_fr=$((rbp_fr - (rbp_fr - rbx_r) * rbp_mix / 128))
      rbp_fg=$((rbp_fg - (rbp_fg - rbx_g) * rbp_mix / 128))
      rbp_fb=$((rbp_fb - (rbp_fb - rbx_b) * rbp_mix / 128))
    fi
  fi
  if [ "$RBF_CORRUPT" -eq 1 ]; then
    rbp_hash=$((rbp_fx * 7 + rbp_fy * 13))
    rbp_cor=$((rbp_hash % 97))
    if [ "$rbp_cor" -eq 0 ]; then
      rbp_fr=255
      rbp_fg=$((rbp_fg / 2))
      rbp_fb=$((rbp_fb / 2))
    fi
  fi
  if [ "$RBF_CRT" -eq 1 ]; then
    rbp_hw=$((RBF_VW / 2))
    rbp_hh=$((RBF_VH / 2))
    rbp_vx=$((rbp_fx - rbp_hw))
    rbp_vy=$((rbp_fy - rbp_hh))
    if [ "$rbp_vx" -lt 0 ]; then rbp_vx=$((0 - rbp_vx)); fi
    if [ "$rbp_vy" -lt 0 ]; then rbp_vy=$((0 - rbp_vy)); fi
    rbp_edge=$((rbp_vx + rbp_vy))
    if [ "$rbp_edge" -gt 450 ]; then
      rbp_dim=$((rbp_edge - 450))
      if [ "$rbp_dim" -gt 30 ]; then rbp_dim=30; fi
      rbp_fr=$((rbp_fr - rbp_fr * rbp_dim / 256))
      rbp_fg=$((rbp_fg - rbp_fg * rbp_dim / 256))
      rbp_fb=$((rbp_fb - rbp_fb * rbp_dim / 256))
    fi
  fi
  if [ "$rbp_fr" -lt 0 ]; then rbp_fr=0; fi
  if [ "$rbp_fg" -lt 0 ]; then rbp_fg=0; fi
  if [ "$rbp_fb" -lt 0 ]; then rbp_fb=0; fi
}

# rb_trig_selftest: trig errors (VSC units) at cardinal angles.
rb_trig_selftest() {
  rbt_deg=0
  while [ "$rbt_deg" -lt 360 ]; do
    rb_sincos
    echo "$rbt_deg $rbt_cos $rbt_sin"
    if [ "$rbt_deg" -eq 0 ]; then rbt_deg=30; else
      if [ "$rbt_deg" -eq 30 ]; then rbt_deg=45; else
        if [ "$rbt_deg" -eq 45 ]; then rbt_deg=90; else
          if [ "$rbt_deg" -eq 90 ]; then rbt_deg=135; else
            if [ "$rbt_deg" -eq 135 ]; then rbt_deg=180; else
              if [ "$rbt_deg" -eq 180 ]; then rbt_deg=270; else
                if [ "$rbt_deg" -eq 270 ]; then rbt_deg=359; else rbt_deg=360; fi
              fi
            fi
          fi
        fi
      fi
    fi
  done
}

# rb_h2d HH: hex pair (00..ff) -> decimal. A 256-arm case: the only
# branch the pipeline lowers for a string->int map (no assoc arrays).
rb_h2d() {
  case $1 in
    00) rbov_d=0 ;;
    01) rbov_d=1 ;;
    02) rbov_d=2 ;;
    03) rbov_d=3 ;;
    04) rbov_d=4 ;;
    05) rbov_d=5 ;;
    06) rbov_d=6 ;;
    07) rbov_d=7 ;;
    08) rbov_d=8 ;;
    09) rbov_d=9 ;;
    0a) rbov_d=10 ;;
    0b) rbov_d=11 ;;
    0c) rbov_d=12 ;;
    0d) rbov_d=13 ;;
    0e) rbov_d=14 ;;
    0f) rbov_d=15 ;;
    10) rbov_d=16 ;;
    11) rbov_d=17 ;;
    12) rbov_d=18 ;;
    13) rbov_d=19 ;;
    14) rbov_d=20 ;;
    15) rbov_d=21 ;;
    16) rbov_d=22 ;;
    17) rbov_d=23 ;;
    18) rbov_d=24 ;;
    19) rbov_d=25 ;;
    1a) rbov_d=26 ;;
    1b) rbov_d=27 ;;
    1c) rbov_d=28 ;;
    1d) rbov_d=29 ;;
    1e) rbov_d=30 ;;
    1f) rbov_d=31 ;;
    20) rbov_d=32 ;;
    21) rbov_d=33 ;;
    22) rbov_d=34 ;;
    23) rbov_d=35 ;;
    24) rbov_d=36 ;;
    25) rbov_d=37 ;;
    26) rbov_d=38 ;;
    27) rbov_d=39 ;;
    28) rbov_d=40 ;;
    29) rbov_d=41 ;;
    2a) rbov_d=42 ;;
    2b) rbov_d=43 ;;
    2c) rbov_d=44 ;;
    2d) rbov_d=45 ;;
    2e) rbov_d=46 ;;
    2f) rbov_d=47 ;;
    30) rbov_d=48 ;;
    31) rbov_d=49 ;;
    32) rbov_d=50 ;;
    33) rbov_d=51 ;;
    34) rbov_d=52 ;;
    35) rbov_d=53 ;;
    36) rbov_d=54 ;;
    37) rbov_d=55 ;;
    38) rbov_d=56 ;;
    39) rbov_d=57 ;;
    3a) rbov_d=58 ;;
    3b) rbov_d=59 ;;
    3c) rbov_d=60 ;;
    3d) rbov_d=61 ;;
    3e) rbov_d=62 ;;
    3f) rbov_d=63 ;;
    40) rbov_d=64 ;;
    41) rbov_d=65 ;;
    42) rbov_d=66 ;;
    43) rbov_d=67 ;;
    44) rbov_d=68 ;;
    45) rbov_d=69 ;;
    46) rbov_d=70 ;;
    47) rbov_d=71 ;;
    48) rbov_d=72 ;;
    49) rbov_d=73 ;;
    4a) rbov_d=74 ;;
    4b) rbov_d=75 ;;
    4c) rbov_d=76 ;;
    4d) rbov_d=77 ;;
    4e) rbov_d=78 ;;
    4f) rbov_d=79 ;;
    50) rbov_d=80 ;;
    51) rbov_d=81 ;;
    52) rbov_d=82 ;;
    53) rbov_d=83 ;;
    54) rbov_d=84 ;;
    55) rbov_d=85 ;;
    56) rbov_d=86 ;;
    57) rbov_d=87 ;;
    58) rbov_d=88 ;;
    59) rbov_d=89 ;;
    5a) rbov_d=90 ;;
    5b) rbov_d=91 ;;
    5c) rbov_d=92 ;;
    5d) rbov_d=93 ;;
    5e) rbov_d=94 ;;
    5f) rbov_d=95 ;;
    60) rbov_d=96 ;;
    61) rbov_d=97 ;;
    62) rbov_d=98 ;;
    63) rbov_d=99 ;;
    64) rbov_d=100 ;;
    65) rbov_d=101 ;;
    66) rbov_d=102 ;;
    67) rbov_d=103 ;;
    68) rbov_d=104 ;;
    69) rbov_d=105 ;;
    6a) rbov_d=106 ;;
    6b) rbov_d=107 ;;
    6c) rbov_d=108 ;;
    6d) rbov_d=109 ;;
    6e) rbov_d=110 ;;
    6f) rbov_d=111 ;;
    70) rbov_d=112 ;;
    71) rbov_d=113 ;;
    72) rbov_d=114 ;;
    73) rbov_d=115 ;;
    74) rbov_d=116 ;;
    75) rbov_d=117 ;;
    76) rbov_d=118 ;;
    77) rbov_d=119 ;;
    78) rbov_d=120 ;;
    79) rbov_d=121 ;;
    7a) rbov_d=122 ;;
    7b) rbov_d=123 ;;
    7c) rbov_d=124 ;;
    7d) rbov_d=125 ;;
    7e) rbov_d=126 ;;
    7f) rbov_d=127 ;;
    80) rbov_d=128 ;;
    81) rbov_d=129 ;;
    82) rbov_d=130 ;;
    83) rbov_d=131 ;;
    84) rbov_d=132 ;;
    85) rbov_d=133 ;;
    86) rbov_d=134 ;;
    87) rbov_d=135 ;;
    88) rbov_d=136 ;;
    89) rbov_d=137 ;;
    8a) rbov_d=138 ;;
    8b) rbov_d=139 ;;
    8c) rbov_d=140 ;;
    8d) rbov_d=141 ;;
    8e) rbov_d=142 ;;
    8f) rbov_d=143 ;;
    90) rbov_d=144 ;;
    91) rbov_d=145 ;;
    92) rbov_d=146 ;;
    93) rbov_d=147 ;;
    94) rbov_d=148 ;;
    95) rbov_d=149 ;;
    96) rbov_d=150 ;;
    97) rbov_d=151 ;;
    98) rbov_d=152 ;;
    99) rbov_d=153 ;;
    9a) rbov_d=154 ;;
    9b) rbov_d=155 ;;
    9c) rbov_d=156 ;;
    9d) rbov_d=157 ;;
    9e) rbov_d=158 ;;
    9f) rbov_d=159 ;;
    a0) rbov_d=160 ;;
    a1) rbov_d=161 ;;
    a2) rbov_d=162 ;;
    a3) rbov_d=163 ;;
    a4) rbov_d=164 ;;
    a5) rbov_d=165 ;;
    a6) rbov_d=166 ;;
    a7) rbov_d=167 ;;
    a8) rbov_d=168 ;;
    a9) rbov_d=169 ;;
    aa) rbov_d=170 ;;
    ab) rbov_d=171 ;;
    ac) rbov_d=172 ;;
    ad) rbov_d=173 ;;
    ae) rbov_d=174 ;;
    af) rbov_d=175 ;;
    b0) rbov_d=176 ;;
    b1) rbov_d=177 ;;
    b2) rbov_d=178 ;;
    b3) rbov_d=179 ;;
    b4) rbov_d=180 ;;
    b5) rbov_d=181 ;;
    b6) rbov_d=182 ;;
    b7) rbov_d=183 ;;
    b8) rbov_d=184 ;;
    b9) rbov_d=185 ;;
    ba) rbov_d=186 ;;
    bb) rbov_d=187 ;;
    bc) rbov_d=188 ;;
    bd) rbov_d=189 ;;
    be) rbov_d=190 ;;
    bf) rbov_d=191 ;;
    c0) rbov_d=192 ;;
    c1) rbov_d=193 ;;
    c2) rbov_d=194 ;;
    c3) rbov_d=195 ;;
    c4) rbov_d=196 ;;
    c5) rbov_d=197 ;;
    c6) rbov_d=198 ;;
    c7) rbov_d=199 ;;
    c8) rbov_d=200 ;;
    c9) rbov_d=201 ;;
    ca) rbov_d=202 ;;
    cb) rbov_d=203 ;;
    cc) rbov_d=204 ;;
    cd) rbov_d=205 ;;
    ce) rbov_d=206 ;;
    cf) rbov_d=207 ;;
    d0) rbov_d=208 ;;
    d1) rbov_d=209 ;;
    d2) rbov_d=210 ;;
    d3) rbov_d=211 ;;
    d4) rbov_d=212 ;;
    d5) rbov_d=213 ;;
    d6) rbov_d=214 ;;
    d7) rbov_d=215 ;;
    d8) rbov_d=216 ;;
    d9) rbov_d=217 ;;
    da) rbov_d=218 ;;
    db) rbov_d=219 ;;
    dc) rbov_d=220 ;;
    dd) rbov_d=221 ;;
    de) rbov_d=222 ;;
    df) rbov_d=223 ;;
    e0) rbov_d=224 ;;
    e1) rbov_d=225 ;;
    e2) rbov_d=226 ;;
    e3) rbov_d=227 ;;
    e4) rbov_d=228 ;;
    e5) rbov_d=229 ;;
    e6) rbov_d=230 ;;
    e7) rbov_d=231 ;;
    e8) rbov_d=232 ;;
    e9) rbov_d=233 ;;
    ea) rbov_d=234 ;;
    eb) rbov_d=235 ;;
    ec) rbov_d=236 ;;
    ed) rbov_d=237 ;;
    ee) rbov_d=238 ;;
    ef) rbov_d=239 ;;
    f0) rbov_d=240 ;;
    f1) rbov_d=241 ;;
    f2) rbov_d=242 ;;
    f3) rbov_d=243 ;;
    f4) rbov_d=244 ;;
    f5) rbov_d=245 ;;
    f6) rbov_d=246 ;;
    f7) rbov_d=247 ;;
    f8) rbov_d=248 ;;
    f9) rbov_d=249 ;;
    fa) rbov_d=250 ;;
    fb) rbov_d=251 ;;
    fc) rbov_d=252 ;;
    fd) rbov_d=253 ;;
    fe) rbov_d=254 ;;
    ff) rbov_d=255 ;;
    *) rbov_d=0 ;;
  esac
}

# ── 2D overlay (the HUD, drawn as pixels, not records) ──────────
# The game's HUD used to be a mini-language (R/E/I/T + bare quads)
# interpreted by the C device. Splitting a multi-line payload needs
# newline patterns, which silently no-op in this pipeline (measured:
# a compiled line-splitter prints nothing) — so the producers call
# these DIRECTLY (immediate mode, like rb_cube):
#   rb_o_rect CX CY W H R G B [A]          axis-aligned NDC fill
#   rb_o_rect_rot CX CY W H DEG R G B [A]  rotated NDC fill
#   rb_o_image CX CY W H SLOT              unrotated texture blit (I)
# Erase records (E) are NO-OPs, loudly: every frame starts from a fresh
# rb_clear + world redraw, so there is no persistent layer whose stale
# cells an erase would clear — the call sites simply stop emitting.
# T records (radar triangle) are DROPPED + COUNTED (RB_OV_TDROP): the
# C device parses at most 5 fields but requires 9, so it never drew
# them either — same pixels, honestly logged.
# NDC (-1..1, +y up) -> pixels uses the C's truncation (px where the
# double lands, within float epsilon: documented ±1px vs the C device;
# the contract that matters is real-bash identity, which holds by
# construction — same code, same integers). Coverage tests pixel
# INTEGER coords (the C tests (int)(x+0.5), i.e. x itself).
# Arithmetic discipline: verified shapes only — flat chains and one
# group level (`(a*b+c*d)/N`), never a leading `(0-X)*Y` (measured:
# goes unsigned) and never a wrapper around groups (measured: empty
# shellout). Split anything else into temps first.
RB_OV_TDROP=0
RB_OV_TLOGGED=0

# rb_o_col RDEC GDEC BDEC [ADEC] (0..1 decimals): -> bytes
# rbov_fr/fg/fb/fa. Matches the C's (int)(v*255+0.5).
rb_o_col() {
  rbv_s=$1
  rb_vdec
  rbov_fr=$(( (rbv_v * 255 + 500000) / 1000000 ))
  rbv_s=$2
  rb_vdec
  rbov_fg=$(( (rbv_v * 255 + 500000) / 1000000 ))
  rbv_s=$3
  rb_vdec
  rbov_fb=$(( (rbv_v * 255 + 500000) / 1000000 ))
  rbov_fa=255
  if [ "$4" != "" ]; then
    rbv_s=$4
    rb_vdec
    rbov_fa=$(( (rbv_v * 255 + 500000) / 1000000 ))
  fi
  if [ "$rbov_fr" -gt 255 ]; then rbov_fr=255; fi
  if [ "$rbov_fg" -gt 255 ]; then rbov_fg=255; fi
  if [ "$rbov_fb" -gt 255 ]; then rbov_fb=255; fi
  if [ "$rbov_fa" -gt 255 ]; then rbov_fa=255; fi
  if [ "$rbov_fr" -lt 0 ]; then rbov_fr=0; fi
  if [ "$rbov_fg" -lt 0 ]; then rbov_fg=0; fi
  if [ "$rbov_fb" -lt 0 ]; then rbov_fb=0; fi
  if [ "$rbov_fa" -lt 0 ]; then rbov_fa=0; fi
}

# rb_o_ndc CXDEC CYDEC: NDC -> device px (rbov_px/py, ints).
rb_o_ndc() {
  rbv_s=$1
  rb_vdec
  rbov_cx=$rbv_v
  rbv_s=$2
  rb_vdec
  rbov_cy=$rbv_v
  rbov_hx=$((RFBW / 2 * 2000000))
  rbov_tx=$((rbov_cx * RFBW))
  rbov_px=$(( (rbov_tx + rbov_hx) / 2000000 ))
  rbov_hy=$((RFBH / 2 * 2000000))
  rbov_ty=$((rbov_cy * RFBH))
  rbov_py=$(( (rbov_hy - rbov_ty) / 2000000 ))
}

# rb_o_wh WDEC HDEC: NDC fractions -> half-extents in MILLI-px
# (rbov_hwm/hhm). w/h are FULL extents (the radar is 16 cells at 0.040
# on a 44-milli pitch = 0.704 NDC = 112px on 320 — measured against
# the game, not guessed). NDC -1..1 maps to the canvas, so a fraction
# f covers f/2*S px across and the half-extent is f*S/4: an earlier
# revision used f*S/2 (the full width as the half-extent) and painted
# every overlay quad twice as wide AND tall — 13px text cells on a 5px
# pitch (digits bold), a 50px gun barrel against the oracle's 22. The
# oracle's canvas fills (w/2 halves of the full px width) agree with
# the /4 form; the C device had the same doubling in ov_corners.
rb_o_wh() {
  rbv_s=$1
  rb_vdec
  rbov_wm=$rbv_v
  rbov_hwm=$((rbv_v * RFBW / 4000))
  rbv_s=$2
  rb_vdec
  rbov_hm=$rbv_v
  rbov_hhm=$((rbv_v * RFBH / 4000))
}

# rb_o_corners DEGDEC: the 4 rotated corners about (rbov_px,rbov_py)
# with half-extents (rbov_hwm/hhm milli) -> rbov_x0..y3 (ints, rounded
# half-away-from-zero like the C). Vertex order matches the C
# ((-1,-1),(1,-1),(1,1),(-1,1)) so the coverage winding agrees.
# The angle is NEGATED before the trig: the oracle device rotates a
# record by -deg in canvas space (webgldev.js: ctx.rotate(-deg) —
# NDC y-up vs canvas y-down), so the gun's +30 record renders as a
# canvas -30 with the muzzle LEFT toward the crosshair (measured:
# oracle barrel lean -26px). Rotating by +deg here leaned it RIGHT,
# +39px away into the corner — matching fbdev.c's ov_corners exactly,
# but fbdev.c has the sign wrong vs the oracle, and the oracle wins.
rb_o_corners() {
  rbv_s=$1
  rb_vdec
  rbov_degm=$rbv_v
  rbt_deg=$((rbv_v / 1000000))
  if [ "$rbt_deg" -ne 0 ]; then rbov_rot=1; else rbov_rot=0; fi
  rbt_deg=$((0 - rbt_deg))
  rb_sincos
  rbov_cc=$rbt_cos
  rbov_cs=$rbt_sin
  rbov_vi=0
  while [ "$rbov_vi" -lt 4 ]; do
    if [ "$rbov_vi" -eq 0 ]; then rbov_sx=-1; rbov_sy=-1; fi
    if [ "$rbov_vi" -eq 1 ]; then rbov_sx=1; rbov_sy=-1; fi
    if [ "$rbov_vi" -eq 2 ]; then rbov_sx=1; rbov_sy=1; fi
    if [ "$rbov_vi" -eq 3 ]; then rbov_sx=-1; rbov_sy=1; fi
    rbov_dxm=$((rbov_sx * rbov_hwm))
    rbov_dym=$((rbov_sy * rbov_hhm))
    rbov_tm=$((rbov_dxm * rbov_cc - rbov_dym * rbov_cs))
    rbov_exm=$((rbov_px * 1000 + rbov_tm / VSC))
    rbov_tm=$((rbov_dxm * rbov_cs + rbov_dym * rbov_cc))
    rbov_eym=$((rbov_py * 1000 + rbov_tm / VSC))
    if [ "$rbov_exm" -lt 0 ]; then rbov_ex=$(( (rbov_exm - 500) / 1000 )); else rbov_ex=$(( (rbov_exm + 500) / 1000 )); fi
    if [ "$rbov_eym" -lt 0 ]; then rbov_ey=$(( (rbov_eym - 500) / 1000 )); else rbov_ey=$(( (rbov_eym + 500) / 1000 )); fi
    if [ "$rbov_vi" -eq 0 ]; then rbov_x0=$rbov_ex; rbov_y0=$rbov_ey; rbov_x0m=$rbov_exm; rbov_y0m=$rbov_eym; fi
    if [ "$rbov_vi" -eq 1 ]; then rbov_x1=$rbov_ex; rbov_y1=$rbov_ey; rbov_x1m=$rbov_exm; rbov_y1m=$rbov_eym; fi
    if [ "$rbov_vi" -eq 2 ]; then rbov_x2=$rbov_ex; rbov_y2=$rbov_ey; rbov_x2m=$rbov_exm; rbov_y2m=$rbov_eym; fi
    if [ "$rbov_vi" -eq 3 ]; then rbov_x3=$rbov_ex; rbov_y3=$rbov_ey; rbov_x3m=$rbov_exm; rbov_y3m=$rbov_eym; fi
    rbov_vi=$((rbov_vi + 1))
  done
}

# rb_o_cover AX AY BX BY PX PY: half-plane edge test (1 covered).
# Same t1 shape as the 3D rasterizer's edge functions.
rb_o_cover() {
  rbov_ax=$1
  rbov_ay=$2
  rbov_bx=$3
  rbov_by=$4
  rbov_cx=$5
  rbov_cy=$6
  rbov_e1=$(( (rbov_bx - rbov_ax) * (rbov_cy - rbov_ay) ))
  rbov_e2=$(( (rbov_by - rbov_ay) * (rbov_cx - rbov_ax) ))
  rbov_e=$((rbov_e1 - rbov_e2))
  if [ "$rbov_e" -ge 0 ]; then rbov_hit=1; else rbov_hit=0; fi
}

# rb_o_fillquad: paint corners (rbov_x0..y3) with (rbov_fr/fg/fb/fa).
# Opaque (255) goes as whole runs; translucent blends per pixel
# against the live row (source-over, the C's formula exactly).
rb_o_fillquad() {
  # BLOCKS MODE: one call does the whole quad in C. It is the SAME
  # algorithm the loop below runs (integer half-plane test on the pixel
  # corner, inclusive clamped box, run coalescing when opaque, the same
  # source-over when not) — fbdev.c's fb_quad_fill documents it — so the
  # pixels are byte-identical. The loop below is ~4 shell calls and 3
  # shell-variable reads per pixel, several ms a frame for a HUD that
  # did not change; the call is the same work at C speed.
  if [ "$RBD_BLOCKS" -eq 1 ]; then
    if [ "$rbov_rot" -eq 1 ]; then
      fb_rot_quad_fill "$rbov_cx" "$rbov_cy" "$rbov_wm" "$rbov_hm" "$rbov_degm" "$rbov_fr" "$rbov_fg" "$rbov_fb" "$rbov_fa"
      return 0
    fi
    fb_quad_fill "$rbov_x0" "$rbov_y0" "$rbov_x1" "$rbov_y1" "$rbov_x2" "$rbov_y2" "$rbov_x3" "$rbov_y3" "$rbov_fr" "$rbov_fg" "$rbov_fb" "$rbov_fa"
    return 0
  fi
  if [ "$rbov_x0" -lt "$rbov_x1" ]; then
    if [ "$rbov_x0" -lt "$rbov_x2" ]; then
      if [ "$rbov_x0" -lt "$rbov_x3" ]; then rbov_minx=$rbov_x0; else rbov_minx=$rbov_x3; fi
    else
      if [ "$rbov_x2" -lt "$rbov_x3" ]; then rbov_minx=$rbov_x2; else rbov_minx=$rbov_x3; fi
    fi
  else
    if [ "$rbov_x1" -lt "$rbov_x2" ]; then
      if [ "$rbov_x1" -lt "$rbov_x3" ]; then rbov_minx=$rbov_x1; else rbov_minx=$rbov_x3; fi
    else
      if [ "$rbov_x2" -lt "$rbov_x3" ]; then rbov_minx=$rbov_x2; else rbov_minx=$rbov_x3; fi
    fi
  fi
  if [ "$rbov_x0" -gt "$rbov_x1" ]; then
    if [ "$rbov_x0" -gt "$rbov_x2" ]; then
      if [ "$rbov_x0" -gt "$rbov_x3" ]; then rbov_maxx=$rbov_x0; else rbov_maxx=$rbov_x3; fi
    else
      if [ "$rbov_x2" -gt "$rbov_x3" ]; then rbov_maxx=$rbov_x2; else rbov_maxx=$rbov_x3; fi
    fi
  else
    if [ "$rbov_x1" -gt "$rbov_x2" ]; then
      if [ "$rbov_x1" -gt "$rbov_x3" ]; then rbov_maxx=$rbov_x1; else rbov_maxx=$rbov_x3; fi
    else
      if [ "$rbov_x2" -gt "$rbov_x3" ]; then rbov_maxx=$rbov_x2; else rbov_maxx=$rbov_x3; fi
    fi
  fi
  if [ "$rbov_y0" -lt "$rbov_y1" ]; then
    if [ "$rbov_y0" -lt "$rbov_y2" ]; then
      if [ "$rbov_y0" -lt "$rbov_y3" ]; then rbov_miny=$rbov_y0; else rbov_miny=$rbov_y3; fi
    else
      if [ "$rbov_y2" -lt "$rbov_y3" ]; then rbov_miny=$rbov_y2; else rbov_miny=$rbov_y3; fi
    fi
  else
    if [ "$rbov_y1" -lt "$rbov_y2" ]; then
      if [ "$rbov_y1" -lt "$rbov_y3" ]; then rbov_miny=$rbov_y1; else rbov_miny=$rbov_y3; fi
    else
      if [ "$rbov_y2" -lt "$rbov_y3" ]; then rbov_miny=$rbov_y2; else rbov_miny=$rbov_y3; fi
    fi
  fi
  if [ "$rbov_y0" -gt "$rbov_y1" ]; then
    if [ "$rbov_y0" -gt "$rbov_y2" ]; then
      if [ "$rbov_y0" -gt "$rbov_y3" ]; then rbov_maxy=$rbov_y0; else rbov_maxy=$rbov_y3; fi
    else
      if [ "$rbov_y2" -gt "$rbov_y3" ]; then rbov_maxy=$rbov_y2; else rbov_maxy=$rbov_y3; fi
    fi
  else
    if [ "$rbov_y1" -gt "$rbov_y2" ]; then
      if [ "$rbov_y1" -gt "$rbov_y3" ]; then rbov_maxy=$rbov_y1; else rbov_maxy=$rbov_y3; fi
    else
      if [ "$rbov_y2" -gt "$rbov_y3" ]; then rbov_maxy=$rbov_y2; else rbov_maxy=$rbov_y3; fi
    fi
  fi
  if [ "$rbov_maxx" -lt 0 ]; then return; fi
  if [ "$rbov_maxy" -lt 0 ]; then return; fi
  if [ "$rbov_minx" -ge "$RFBW" ]; then return; fi
  if [ "$rbov_miny" -ge "$RFBH" ]; then return; fi
  if [ "$rbov_minx" -lt 0 ]; then rbov_minx=0; fi
  if [ "$rbov_miny" -lt 0 ]; then rbov_miny=0; fi
  rbov_bw=$((RFBW - 1))
  rbov_bh=$((RFBH - 1))
  if [ "$rbov_maxx" -gt "$rbov_bw" ]; then rbov_maxx=$rbov_bw; fi
  if [ "$rbov_maxy" -gt "$rbov_bh" ]; then rbov_maxy=$rbov_bh; fi
  if [ "$rbov_fa" -le 0 ]; then return; fi
  rb_mkhex $rbov_fr $rbov_fg $rbov_fb
  rbov_hex=$rb_pxhex
  rbov_y=$rbov_miny
  while [ "$rbov_y" -le "$rbov_maxy" ]; do
    rbov_runx=-1
    rbov_runlen=0
    rbov_x=$rbov_minx
    while [ "$rbov_x" -le "$rbov_maxx" ]; do
      rb_o_cover $rbov_x0 $rbov_y0 $rbov_x1 $rbov_y1 $rbov_x $rbov_y
      rbov_c0=$rbov_hit
      rb_o_cover $rbov_x1 $rbov_y1 $rbov_x2 $rbov_y2 $rbov_x $rbov_y
      rbov_c1=$rbov_hit
      rb_o_cover $rbov_x2 $rbov_y2 $rbov_x3 $rbov_y3 $rbov_x $rbov_y
      rbov_c2=$rbov_hit
      rb_o_cover $rbov_x3 $rbov_y3 $rbov_x0 $rbov_y0 $rbov_x $rbov_y
      rbov_c3=$rbov_hit
      rbov_in=1
      if [ "$rbov_c0" -eq 0 ]; then rbov_in=0; fi
      if [ "$rbov_c1" -eq 0 ]; then rbov_in=0; fi
      if [ "$rbov_c2" -eq 0 ]; then rbov_in=0; fi
      if [ "$rbov_c3" -eq 0 ]; then rbov_in=0; fi
      if [ "$rbov_in" -eq 1 ]; then
        if [ "$rbov_fa" -ge 255 ]; then
          if [ "$rbov_runx" -ge 0 ]; then
            rbov_runlen=$((rbov_runlen + 1))
          else
            rbov_runx=$rbov_x
            rbov_runlen=1
          fi
        else
          if [ "$rbov_runx" -ge 0 ]; then rb_putrun $rbov_y $rbov_runx $rbov_runlen "$rbov_hex"; rbov_runx=-1; rbov_runlen=0; fi
          rb_o_blend $rbov_x $rbov_y
        fi
      else
        if [ "$rbov_runx" -ge 0 ]; then rb_putrun $rbov_y $rbov_runx $rbov_runlen "$rbov_hex"; rbov_runx=-1; rbov_runlen=0; fi
      fi
      rbov_x=$((rbov_x + 1))
    done
    if [ "$rbov_runx" -ge 0 ]; then rb_putrun $rbov_y $rbov_runx $rbov_runlen "$rbov_hex"; fi
    rbov_y=$((rbov_y + 1))
  done
}

# rb_o_blend X Y: blend (rbov_fr/fg/fb/fa) over the live pixel.
# out = (src*a + dst*(255-a)) / 255 — the C's source-over exactly.
rb_o_blend() {
  if [ "$RBD_BLOCKS" -eq 1 ]; then
    fb_blend_px $1 $2 $rbov_fr $rbov_fg $rbov_fb $rbov_fa
    return 0
  fi
  rbov_bx=$1
  rbov_by=$2
  rbov_brow=${RFB_ROWS[$rbov_by]}
  rbov_bo=$((rbov_bx * 8))
  rbov_bbh=${rbov_brow:$rbov_bo:2}
  rbov_bbl=$((rbov_bo + 2))
  rbov_bgh=${rbov_brow:$rbov_bbl:2}
  rbov_brl=$((rbov_bo + 4))
  rbov_brh=${rbov_brow:$rbov_brl:2}
  rb_h2d $rbov_bbh
  rbov_db=$rbov_d
  rb_h2d $rbov_bgh
  rbov_dg=$rbov_d
  rb_h2d $rbov_brh
  rbov_dr=$rbov_d
  rbov_ia=$((255 - rbov_fa))
  rbov_or=$(( (rbov_fr * rbov_fa + rbov_dr * rbov_ia) / 255 ))
  rbov_og=$(( (rbov_fg * rbov_fa + rbov_dg * rbov_ia) / 255 ))
  rbov_ob=$(( (rbov_fb * rbov_fa + rbov_db * rbov_ia) / 255 ))
  rb_mkhex $rbov_or $rbov_og $rbov_ob
  # putrun takes (Y, X0, N): row first. (An earlier revision passed
  # (bx, by) — transposed — which no opaque path ever exercised, so
  # every translucent pixel landed mirrored across the diagonal.)
  rb_putrun $rbov_by $rbov_bx 1 "$rb_pxhex"
}

# rb_o_rect CX CY W H R G B [A] — the bare quad + erase target...
# (erase callers were removed: full redraw needs no erases).
rb_text_cell() {
  rbv_s=$1
  rb_vdec
  rbt_cx=$rbv_v
  rbv_s=$2
  rb_vdec
  rbt_cy=$rbv_v
  rbv_s=$3
  rb_vdec
  rbt_hw=$((rbv_v * RFBW / 4000))
  rbv_s=$4
  rb_vdec
  rbt_hh=$((rbv_v * RFBH / 4000))
  rb_o_col $5 $6 $7
  # centre in milli-px (same mapping as rb_o_ndc, unrounded)
  rbt_cxm=$(( (rbt_cx * RFBW + RFBW / 2 * 2000000) / 2000 ))
  rbt_cym=$(( (RFBH / 2 * 2000000 - rbt_cy * RFBH) / 2000 ))
  rbt_x0=$((rbt_cxm - rbt_hw))
  rbt_x1=$((rbt_cxm + rbt_hw))
  rbt_y0=$((rbt_cym - rbt_hh))
  rbt_y1=$((rbt_cym + rbt_hh))
  # pixel bbox (floor division; values here are non-negative — text
  # never leaves the canvas — so truncation is floor)
  rbt_px0=$((rbt_x0 / 1000))
  rbt_px1=$((rbt_x1 / 1000))
  rbt_py0=$((rbt_y0 / 1000))
  rbt_py1=$((rbt_y1 / 1000))
  # BLOCKS MODE: the same coverage loop in one C call (fb_cell_fill). The
  # shell version below is ~70 iterations a cell; the static HUD is ~600
  # cells and was 8-9 ms of every single frame.
  if [ "$RBD_BLOCKS" -eq 1 ]; then
    fb_cell_fill "$rbt_x0" "$rbt_y0" "$rbt_x1" "$rbt_y1" "$rbov_fr" "$rbov_fg" "$rbov_fb"
    return 0
  fi
  rbt_y=$rbt_py0
  while [ "$rbt_y" -le "$rbt_py1" ]; do
    if [ "$rbt_y" -ge 0 ] && [ "$rbt_y" -lt "$RFBH" ]; then
      rbt_ylo=$((rbt_y * 1000))
      rbt_yhi=$((rbt_ylo + 1000))
      rbt_x=$rbt_px0
      while [ "$rbt_x" -le "$rbt_px1" ]; do
        if [ "$rbt_x" -ge 0 ] && [ "$rbt_x" -lt "$RFBW" ]; then
          rbt_xlo=$((rbt_x * 1000))
          rbt_xhi=$((rbt_xlo + 1000))
          # overlap of [xlo,xhi) with [x0,x1), clamped to 0..1000
          if [ "$rbt_xlo" -gt "$rbt_x0" ]; then rbt_ox0=$rbt_xlo; else rbt_ox0=$rbt_x0; fi
          if [ "$rbt_xhi" -lt "$rbt_x1" ]; then rbt_ox1=$rbt_xhi; else rbt_ox1=$rbt_x1; fi
          rbt_ox=$((rbt_ox1 - rbt_ox0))
          if [ "$rbt_ylo" -gt "$rbt_y0" ]; then rbt_oy0=$rbt_ylo; else rbt_oy0=$rbt_y0; fi
          if [ "$rbt_yhi" -lt "$rbt_y1" ]; then rbt_oy1=$rbt_yhi; else rbt_oy1=$rbt_y1; fi
          rbt_oy=$((rbt_oy1 - rbt_oy0))
          if [ "$rbt_ox" -lt 0 ]; then rbt_ox=0; fi
          if [ "$rbt_ox" -gt 1000 ]; then rbt_ox=1000; fi
          if [ "$rbt_oy" -lt 0 ]; then rbt_oy=0; fi
          if [ "$rbt_oy" -gt 1000 ]; then rbt_oy=1000; fi
          rbt_cov=$((rbt_ox * rbt_oy))
          if [ "$rbt_cov" -gt 0 ]; then
            rbov_fa=$((rbt_cov * 255 / 1000000))
            if [ "$rbov_fa" -gt 0 ]; then
              rb_o_blend $rbt_x $rbt_y
            fi
          fi
        fi
        rbt_x=$((rbt_x + 1))
      done
    fi
    rbt_y=$((rbt_y + 1))
  done
}
rb_o_rect() {
  rbov_qcx=$1
  rbov_qcy=$2
  rbov_qw=$3
  rbov_qh=$4
  rbov_qr=$5
  rbov_qg=$6
  rbov_qb=$7
  rbov_qa=$8
  rb_o_col $rbov_qr $rbov_qg $rbov_qb $rbov_qa
  rb_o_ndc $rbov_qcx $rbov_qcy
  rb_o_wh $rbov_qw $rbov_qh
  rb_o_corners 0
  rb_o_fillquad
}

# rb_o_rect_rot CX CY W H DEG R G B [A] — the R record (gun, flash).
rb_o_rect_rot() {
  rbov_qcx=$1
  rbov_qcy=$2
  rbov_qw=$3
  rbov_qh=$4
  rbov_qd=$5
  rbov_qr=$6
  rbov_qg=$7
  rbov_qb=$8
  rbov_qa=$9
  rb_o_col $rbov_qr $rbov_qg $rbov_qb $rbov_qa
  rb_o_ndc $rbov_qcx $rbov_qcy
  rb_o_wh $rbov_qw $rbov_qh
  rb_o_corners $rbov_qd
  rb_o_fillquad
}

# rb_o_image CX CY W H SLOT — the I record: unrotated texture blit
# with the texel's own alpha (0 = skip, 255 = opaque, else blend).
# SHARED, TWO CALLERS: the treasure nameplates (draw_treasure_labels)
# and the settings-menu texture thumbs (sm_tex_thumb_line). Every texel is
# written straight (destination x from u, y from v); see the orientation
# note below.
rb_o_image() {
  rbov_qcx=$1
  rbov_qcy=$2
  rbov_qw=$3
  rbov_qh=$4
  rbov_ts=$5
  rbov_tsz=${RBTEX_SZ[$rbov_ts]}
  if [ "$rbov_tsz" -le 0 ]; then return; fi
  rb_o_ndc $rbov_qcx $rbov_qcy
  rb_o_wh $rbov_qw $rbov_qh
  rb_o_corners 0
  rbov_denx=$((rbov_x2 - rbov_x0))
  rbov_deny=$((rbov_y2 - rbov_y1))
  if [ "$rbov_denx" -eq 0 ]; then rbov_denx=1; fi
  if [ "$rbov_deny" -eq 0 ]; then rbov_deny=1; fi
  if [ "$rbov_x0" -lt "$rbov_x2" ]; then rbov_minx=$rbov_x0; else rbov_minx=$rbov_x2; fi
  if [ "$rbov_y0" -lt "$rbov_y2" ]; then rbov_miny=$rbov_y0; else rbov_miny=$rbov_y2; fi
  if [ "$rbov_x0" -gt "$rbov_x2" ]; then rbov_maxx=$rbov_x0; else rbov_maxx=$rbov_x2; fi
  if [ "$rbov_y0" -gt "$rbov_y2" ]; then rbov_maxy=$rbov_y0; else rbov_maxy=$rbov_y2; fi
  if [ "$rbov_maxx" -lt 0 ]; then return; fi
  if [ "$rbov_maxy" -lt 0 ]; then return; fi
  if [ "$rbov_minx" -ge "$RFBW" ]; then return; fi
  if [ "$rbov_miny" -ge "$RFBH" ]; then return; fi
  if [ "$rbov_minx" -lt 0 ]; then rbov_minx=0; fi
  if [ "$rbov_miny" -lt 0 ]; then rbov_miny=0; fi
  rbov_bw=$((RFBW - 1))
  rbov_bh=$((RFBH - 1))
  if [ "$rbov_maxx" -gt "$rbov_bw" ]; then rbov_maxx=$rbov_bw; fi
  if [ "$rbov_maxy" -gt "$rbov_bh" ]; then rbov_maxy=$rbov_bh; fi
  # BLOCKS MODE, TEXEL-MAJOR BLIT, for textures with NO PARTIAL ALPHA.
  # rb_o_corners was called with 0 above, so an I record is axis-aligned
  # and its box is exactly the set of covered pixels: every destination
  # pixel belongs to one texture texel, and the mapping
  # (tu = (x-x0)*tsz/denx, tv = (y-y0)*tsz/deny, clamped) is monotone, so
  # each texel's destination is a CONTIGUOUS rectangle. One C fill per
  # texel replaces one SHELL iteration + two shell calls PER PIXEL (a 4K
  # upscaled plate is ~a million pixels; a 64×64 plate is 4k texels).
  #
  # THE FAST PATH REQUIRES THAT THE WRITES CANNOT INTERACT. An I record is
  # unrotated, so a destination pixel is covered by exactly one texel and
  # one fill cannot land on another texel's pixel; that is what makes the
  # per-texel fills identical to the strict per-pixel loop for ANY texture
  # (opaque or blended). It is still GATED ON RBTEX_OPAQUE as a cheap,
  # provable subset: the strict path stays the reference for translucent
  # textures, and a pixel-for-pixel comparison of both paths on the
  # settings-menu chest thumbnail (32×32 upscaled, blocks mode) is
  # identical — no texel is skipped, doubled, or off by a stride.
  #
  # ORIENTATION: the texel at (tu,tv) is sampled and written STRAIGHT —
  # destination x from tu, destination y from tv. (The old opaque branch
  # of the strict path passed rb_putrun (x,y) instead of (y,x), mirroring
  # every OPAQUE texel across the diagonal while translucent texels stayed
  # straight: the chest/label thumbnails came out transposed and shifted,
  # and a treasure nameplate's ink no longer sat on its own plate. Both
  # paths now agree, and the fast path's rectangle decomposition has the
  # same orientation as the strict loop.)
  rbov_area=$(( (rbov_maxx - rbov_minx + 1) * (rbov_maxy - rbov_miny + 1) ))
  rbov_tsz2=$(( rbov_tsz * rbov_tsz ))
  rbov_fast=0
  if [ "$RBD_BLOCKS" -eq 1 ] && [ "$rbov_area" -gt "$rbov_tsz2" ]; then
    if [ "${RBTEX_OPAQUE[$rbov_ts]}" -eq 1 ]; then
      # The device's fb_quad_fill turns the four corners into a BBOX and
      # sizes it (max-min) instead of (max-min+1) on the GPU HUD path, so
      # a per-texel fill would there be one pixel short on each axis. The
      # image records this path serves are drawn with no persistent HUD
      # layer (the menu); when a layer IS live, keep the strict per-pixel
      # loop, whose fb_span calls are exact on that path.
      if [ "$hud_layer" -ne 1 ]; then rbov_fast=1; fi
    fi
  fi
  if [ "$rbov_fast" -eq 1 ]; then
    rbov_ts1=$(( rbov_tsz - 1 ))
    rbov_xem=$(( rbov_maxx + 1 ))
    rbov_yem=$(( rbov_maxy + 1 ))
    rbx_s=$rbov_ts
    rbov_tv=0
    while [ "$rbov_tv" -lt "$rbov_tsz" ]; do
      # destination rows for this texel row: [ys, ye) clipped to the box
      rbov_ys=$(( rbov_y0 + (rbov_tv * rbov_deny + rbov_tsz - 1) / rbov_tsz ))
      rbov_ye=$(( rbov_y0 + ((rbov_tv + 1) * rbov_deny + rbov_tsz - 1) / rbov_tsz ))
      if [ "$rbov_tv" -eq 0 ]; then rbov_ys=$rbov_y0; fi
      if [ "$rbov_tv" -eq "$rbov_ts1" ]; then rbov_ye=$rbov_yem; fi
      if [ "$rbov_ys" -lt "$rbov_miny" ]; then rbov_ys=$rbov_miny; fi
      if [ "$rbov_ye" -gt "$rbov_yem" ]; then rbov_ye=$rbov_yem; fi
      if [ "$rbov_ys" -lt "$rbov_ye" ]; then
      rbov_vv=$(( rbov_tv * 1000 / rbov_tsz ))
      rbov_tu=0
      while [ "$rbov_tu" -lt "$rbov_tsz" ]; do
        rbov_xs=$(( rbov_x0 + (rbov_tu * rbov_denx + rbov_tsz - 1) / rbov_tsz ))
        rbov_xe=$(( rbov_x0 + ((rbov_tu + 1) * rbov_denx + rbov_tsz - 1) / rbov_tsz ))
        if [ "$rbov_tu" -eq 0 ]; then rbov_xs=$rbov_x0; fi
        if [ "$rbov_tu" -eq "$rbov_ts1" ]; then rbov_xe=$rbov_xem; fi
        if [ "$rbov_xs" -lt "$rbov_minx" ]; then rbov_xs=$rbov_minx; fi
        if [ "$rbov_xe" -gt "$rbov_xem" ]; then rbov_xe=$rbov_xem; fi
        if [ "$rbov_xs" -lt "$rbov_xe" ]; then
          rbov_uu=$(( rbov_tu * 1000 / rbov_tsz ))
          rb_tex_sample $rbx_s $rbov_uu $rbov_vv
          rbov_xh=$(( rbov_xe - 1 ))
          rbov_yh=$(( rbov_ye - 1 ))
          if [ "$rbx_a" -ge 255 ]; then
            fb_quad_fill $rbov_xs $rbov_ys $rbov_xh $rbov_ys $rbov_xh $rbov_yh $rbov_xs $rbov_yh $rbx_r $rbx_g $rbx_b 255
          elif [ "$rbx_a" -gt 0 ]; then
            fb_quad_fill $rbov_xs $rbov_ys $rbov_xh $rbov_ys $rbov_xh $rbov_yh $rbov_xs $rbov_yh $rbx_r $rbx_g $rbx_b $rbx_a
          fi
        fi
        rbov_tu=$((rbov_tu + 1))
      done
      fi
      rbov_tv=$((rbov_tv + 1))
    done
    return 0
  fi
  rbov_y=$rbov_miny
  while [ "$rbov_y" -le "$rbov_maxy" ]; do
    rbov_x=$rbov_minx
    while [ "$rbov_x" -le "$rbov_maxx" ]; do
      # An I record is unrotated (rb_o_corners 0 above), so its four edge
      # half-planes are axis-aligned and this loop's box IS the quad: every
      # pixel in it is covered. The four rb_o_cover calls per pixel were
      # pure repetition here (the rotated branch below stays for any
      # rotated record that ever uses it).
      if [ "$rbov_rot" -eq 0 ]; then
        rbov_in=1
      else
      rb_o_cover $rbov_x0 $rbov_y0 $rbov_x1 $rbov_y1 $rbov_x $rbov_y
      rbov_c0=$rbov_hit
      rb_o_cover $rbov_x1 $rbov_y1 $rbov_x2 $rbov_y2 $rbov_x $rbov_y
      rbov_c1=$rbov_hit
      rb_o_cover $rbov_x2 $rbov_y2 $rbov_x3 $rbov_y3 $rbov_x $rbov_y
      rbov_c2=$rbov_hit
      rb_o_cover $rbov_x3 $rbov_y3 $rbov_x0 $rbov_y0 $rbov_x $rbov_y
      rbov_c3=$rbov_hit
      rbov_in=1
      if [ "$rbov_c0" -eq 0 ]; then rbov_in=0; fi
      if [ "$rbov_c1" -eq 0 ]; then rbov_in=0; fi
      if [ "$rbov_c2" -eq 0 ]; then rbov_in=0; fi
      if [ "$rbov_c3" -eq 0 ]; then rbov_in=0; fi
      fi
      if [ "$rbov_in" -eq 1 ]; then
        rbov_tu=$(( (rbov_x - rbov_x0) * rbov_tsz / rbov_denx ))
        rbov_tv=$(( (rbov_y - rbov_y0) * rbov_tsz / rbov_deny ))
        if [ "$rbov_tu" -lt 0 ]; then rbov_tu=0; fi
        if [ "$rbov_tv" -lt 0 ]; then rbov_tv=0; fi
        rbov_ts1=$((rbov_tsz - 1))
        if [ "$rbov_tu" -gt "$rbov_ts1" ]; then rbov_tu=$rbov_ts1; fi
        if [ "$rbov_tv" -gt "$rbov_ts1" ]; then rbov_tv=$rbov_ts1; fi
        rbx_s=$rbov_ts
        rbx_uu=$((rbov_tu * 1000 / rbov_tsz))
        rbx_vv=$((rbov_tv * 1000 / rbov_tsz))
        rb_tex_sample $rbx_s $rbx_uu $rbx_vv
        if [ "$rbx_a" -eq 0 ]; then
          rbov_skip=1
        else
          if [ "$rbx_a" -ge 255 ]; then
            rb_mkhex $rbx_r $rbx_g $rbx_b
            # putrun takes (Y, X0, N) — row first. The texel (tu,tv) is
            # written STRAIGHT (x from tu, y from tv); the old call passed
            # (x, y), mirroring every OPAQUE texel across the diagonal.
            # That transposed the settings-menu texture thumbnails (the
            # chest's horizontal iron band came out vertical and its
            # planks horizontal) and slid a treasure nameplate's ink off
            # its translucent plate. Translucent texels were already
            # straight, so the two halves of an RGBA image disagreed.
            rb_putrun $rbov_y $rbov_x 1 "$rb_pxhex"
          else
            rbov_fr=$rbx_r
            rbov_fg=$rbx_g
            rbov_fb=$rbx_b
            rbov_fa=$rbx_a
            rb_o_blend $rbov_x $rbov_y
          fi
        fi
      fi
      rbov_x=$((rbov_x + 1))
    done
    rbov_y=$((rbov_y + 1))
  done
}

# rb_o_tdrop: the T record (radar triangle) — dropped like the C
# device drops it (parses 5, needs 9), counted here instead of
# silently. First 5 land in the audit log for the minimap milestone.
rb_o_tdrop() {
  RB_OV_TDROP=$((RB_OV_TDROP + 1))
  if [ "$RB_OV_TLOGGED" -lt 5 ]; then
    echo "T-drop $RB_OV_TDROP" >> /tmp/rb-overlay.log
    RB_OV_TLOGGED=$((RB_OV_TLOGGED + 1))
  fi
}


# ─── the native fb0 device (no shader, no GL) ────────────────────────
# On the WebGL path BOTH shader stages were authored in bash and compiled
# by the sh→GLSL generator (sh2glsl). The native device has no shader to
# compile: fbdev.c rasterizes the cubes itself and runs the SAME integer
# fragment arithmetic per covered pixel, in the same order (see
# runtime/fbdev.h). So the two things the shader used to encode — which
# optional effects are on, and the canvas the vignette centres on — are
# plain device state now, set with fb_frag_flags / fb_frag_view.
#
# The game keeps its emit_fragment_shader name (it is called from the
# menu and main the same way) but it now only pushes those two facts.
# There is no /tmp program, no sh2glsl run, and no GLSL string surgery.
emit_fragment_shader() {
  rb_frag_flags $CRT_ON $CORRUPT_ON
  # the vignette is centred on the CANVAS. On the WebGL path the size was
  # baked into the generated program and re-emitted on a DISPLAY change;
  # here it is just state, so it is refreshed every call (cheap).
  rb_frag_view $disp_w $disp_h
}

setup_webgl() {
  # OPEN FIRST, THEN ASK WHAT WE GOT. On a real /dev/fb0 the device adopts
  # the HARDWARE geometry and ignores the requested size (fbdev.c:
  # fb_try_dev does `S_w = v.xres; S_h = v.yres`), so opening with the
  # script's preset and then believing it is how the whole port ends up
  # drawing to 800x600 while the framebuffer is, say, 1920x1080. Read the
  # size back AFTER the open and make disp_w/disp_h the truth — the
  # fragment view and the settings readout both have to agree with the
  # surface, not with the request.
  # SIMPLE FRAMEBUFFER: raw BGRX rows written straight to /dev/fb0
  # (rb_present). There is no hardware geometry to adopt, but the surface
  # is CONFIGURABLE and set_display_size has already resolved it (DISPLAY
  # row / --view / $FB0_GEOM) into disp_w/disp_h + RFBW/RFBH — so the rows
  # rb_open allocates are the requested ones, and disp_w/disp_h ARE that
  # surface.
  rb_open
  # THE NATIVE WINDOW (`play.sh --native`): FB0_DEV=/dev/null means "no
  # device node" — fb_try_dev's ioctl fails, the surface stays in RAM, and
  # the frame has to leave through fbwin instead of a file. The open
  # belongs HERE, after rb_open, because fb_window_open creates the window
  # at the SURFACE's size (S_w/S_h) and the very first rb_present already
  # has somewhere to blit; opening earlier would size the window to a
  # surface that does not exist yet.
  #
  # A bare STATEMENT call, not a capture: `fb_win=$(fb_window_open)` does
  # not lower (fb_capture_sig only accepts string results, so the capture
  # became a `bash -c` site that opened nothing), while `if
  # fb_window_open` is the form the backend lowers to a verdict.
  if [ "$MIMECROFT_NATIVE" = "1" ]; then nat=1; fi
  if [ "$FB0_DEV" = "/dev/null" ]; then nat=1; fi
  if [ "$nat" -eq 1 ]; then
    fb_window_open
  fi
  rb_frag_flags $CRT_ON $CORRUPT_ON
  rb_frag_view $disp_w $disp_h
  fb_clear_policy 0
  rb_clear 4278190080
  rb_present
}

# ─── texture loading (background-first) ─────────────────────────────
# The generation (the slow transpiled bash run) executes on a SEPARATE
# JS thread: the menu submits each generator as a shell BACKGROUND job
# (`bash texture-x.sh --tsv … &` — the runtime's fork heuristic routes
# the nested bash exec to a worker thread, so the menu never blocks)
# and harvests each when its /tmp TSV lands. The parse + upload stays
# on the main thread (fast — a few ms). Falls back to the synchronous
# `bash` generator when a job's TSV never appears.

# parse lt_s (a generator TSV, already set by the caller) → cache +
# upload. lt_chan = fields per pixel (3 = RGB, 4 = RGBA). Shared by the
# synchronous generators and the background harvest.
#
# The transpiled shell's ${s#*TAB} prefix-strip is greedy and
# IFS-splitting is broken, so fields are consumed with the probe loop
# below (from read-texture.sh). Without these two helpers every field
# read resolves to a command-not-found, the header is never stripped,
# and the upload mangles the header ("#texture".split("x")[0] = "#te"
# — texture contains an x).
strip_tex_field() { sf_done=0
  while [ "$sf_done" -eq 0 ]; do
    sf_probe=${lt_s%%	*}
    if [ "$sf_probe" = "" ]; then sf_done=1; lt_s=${lt_s#?}; else lt_s=${lt_s#?}; fi
  done
}

read_tex_field() { f=${lt_s%%	*}
  strip_tex_field
}

load_tex_payload() { ltp_name=$1; ltp_idx=$2
  lt_hdr=${lt_s%%	*}
  if [ "$lt_hdr" != "#texture" ]; then return 0; fi
  # header: strip #texture + NAME, READ SIZExSIZE, strip the rest
  strip_tex_field
  strip_tex_field
  lt_sz=${lt_s%%	*}
  lt_size=${lt_sz%%x*}
  strip_tex_field
  strip_tex_field
  strip_tex_field
  lt_s=${lt_s#?}
  if [ "$lt_menu" -ne 1 ]; then
    # loading-screen geometry: 4×2 grid of 180-milli previews, 16×16 cells
    lt_basex=$(( 140 + (ltp_idx - 1) % 4 * 470 ))
    lt_basey=$(( 1600 - (ltp_idx - 1) / 4 * 470 ))
  fi
  lt_cell=$(( 180 / lt_size ))
  lt_payload="$lt_size"
  # the device takes the texture as THREE SEPARATE PLANES (fb_texture's
  # r/g/b arguments are three cursors walked in parallel), so accumulate
  # them alongside the interleaved payload the /tmp cache keeps. For the
  # RGBA crack texture the third plane is really the ALPHA (fb_texture's
  # `rgba` flag says so) — hence lt_bp gets lt_a when lt_chan is 4.
  lt_rp=""
  lt_gp=""
  lt_bp=""
  lt_px=0
  lt_pxmax=$((lt_size * lt_size))
  while [ "$lt_px" -lt "$lt_pxmax" ]; do
    read_tex_field
    lt_r=$f
    read_tex_field
    lt_g=$f
    read_tex_field
    lt_b=$f
    lt_payload="$lt_payload $lt_r $lt_g $lt_b"
    lt_rp="$lt_rp $lt_r"
    lt_gp="$lt_gp $lt_g"
    lt_bp="$lt_bp $lt_b"
    if [ "$lt_chan" -eq 4 ]; then
      read_tex_field
      lt_a=$f
      lt_payload="$lt_payload $lt_a"
      lt_bp="$lt_bp $lt_a"
    fi
    # one preview rect per pixel — the texture appears as it generates
    lt_col=$(( lt_px % lt_size ))
    lt_row=$(( lt_px / lt_size ))
    lt_pxm=$(( lt_basex + lt_col * lt_cell ))
    lt_pym=$(( lt_basey - lt_row * lt_cell ))
    fmt_ndc $lt_pxm
    lt_cxs=$fv
    fmt_ndc $lt_pym
    lt_cys=$fv
    # the rect SIZE is a positive NDC width (fmt_pos), NOT a position
    # (fmt_ndc would turn 12 milli into -0.988 — a negative full-screen
    # rect, the "massive texture extension" on the loading screen)
    fmt_pos $(( lt_cell + 1 ))
    lt_ws=$fv
    fmt_c $lt_r
    lt_cr=$fv
    fmt_c $lt_g
    lt_cg=$fv
    fmt_c $lt_b
    lt_cb=$fv
    rb_o_rect $lt_cxs $lt_cys $lt_ws $lt_ws $lt_cr $lt_cg $lt_cb
    lt_px=$((lt_px + 1))
  done
  # session cache only (/tmp — RamFS, wiped on reload): a persistent
  # /home copy could replay a stale payload from an older generator.
  # Never cache an empty OR SHORT payload — a failed/partial parse would
  # poison every later run (the cache-hit path replays blindly). Expect
  # 1 + pixels×channels numbers (a short payload means the generator or
  # harvest was cut off mid-stream).
  lt_expect=$(( 1 + lt_pxmax * lt_chan ))
  lt_got=0
  for lt_w in $lt_payload; do lt_got=$(( lt_got + 1 )); done
  if [ "$lt_got" -ge "$lt_expect" ]; then
    echo "$lt_payload" > /tmp/mimecroft-tex-$ltp_name-$lt_ts-$tex_seed-$tex_ver
  fi
  # upload the three planes. `rgba` is 1 for the crack overlay (its third
  # plane is the alpha), 0 for a block texture.
  lt_rgba=0
  if [ "$lt_chan" -eq 4 ]; then lt_rgba=1; fi
  rb_tex_load $ltp_idx "$lt_rp" "$lt_gp" "$lt_bp" $lt_size $lt_size $lt_rgba
  if [ "$lt_menu" -eq 1 ]; then
    # menu mode: ALSO draw the complete texture as one HUD image at the
    # side slot — the menu redraw re-emits it, so the thumbs persist
    sm_tex_thumb_line $lt_menu_slot $ltp_idx
  fi
  # one swap keeps the keyboard grab fresh, so keys typed during
  # startup queue
  rb_present
}

# the effective texture size for a generator: the MIME entity icons
# (jpeg/png/octet/text) are always 64×64 — the generators clamp their
# own size (the type name needs the 64 canvas) — so the game's size
# bookkeeping (the generator call, the /tmp cache key and the menu's
# background harvest) must use 64 too, not the 16px block default.
# Blocks follow the menu setting.
lt_size_of() { lso_name=$1
  lso_size=$tex_size
  case $lso_name in
    jpeg|png|octet|text)
      lso_size=64
      ;;
  esac
  lt_eff=$lso_size
}

# upload a cached INTERLEAVED payload ("size r g b [a] …") to the device.
# The /tmp cache keeps the game's original one-stream shape (so a cache
# written by the WebGL path is still readable); the device wants three
# separate planes, so split them here. `chan` = 3 (RGB) or 4 (RGBA — the
# third plane is the crack's alpha).
tex_upload_payload() { tup_idx=$1; tup_chan=$2
  # skip the leading size field
  tup_s="$lt_payload"
  tup_first=${tup_s%% *}
  tup_s=${tup_s#* }
  tup_size=$tup_first
  tup_rp=""
  tup_gp=""
  tup_bp=""
  tup_n=0
  tup_max=$((tup_size * tup_size))
  while [ "$tup_n" -lt "$tup_max" ]; do
    tup_r=${tup_s%% *}
    tup_s=${tup_s#* }
    tup_g=${tup_s%% *}
    tup_s=${tup_s#* }
    tup_b=${tup_s%% *}
    tup_s=${tup_s#* }
    tup_rp="$tup_rp $tup_r"
    tup_gp="$tup_gp $tup_g"
    if [ "$tup_chan" -eq 4 ]; then
      # THE THIRD PLANE IS THE ALPHA. rb_tex_load walks one value per
      # texel and fb_texture's rgba form reads plane 3 as A, so appending
      # b AND a here left the plane twice as long as the texture: the
      # loader read b,a,b,a, half the texels took the plate's blue as
      # their opacity (the vertical stripes) and half took the real alpha.
      # The blue is dropped deliberately — fb_texture zeroes B for an RGBA
      # texture, so carrying it would only shift which channel is wrong.
      tup_a=${tup_s%% *}
      tup_s=${tup_s#* }
      tup_bp="$tup_bp $tup_a"
    else
      tup_bp="$tup_bp $tup_b"
    fi
    tup_n=$((tup_n + 1))
  done
  tup_rgba=0
  if [ "$tup_chan" -eq 4 ]; then tup_rgba=1; fi
  rb_tex_load $tup_idx "$tup_rp" "$tup_gp" "$tup_bp" $tup_size $tup_size $tup_rgba
}

# The four-plane splitter, for a payload that really carries r g b a and
# wants all four kept (the label textures). Same stream layout and the
# same leading size field as tex_upload_payload; the difference is that
# nothing is reinterpreted or dropped.
tex_upload_payload4() { tup4_idx=$1
  tup4_s="$lt_payload"
  tup4_first=${tup4_s%% *}
  tup4_s=${tup4_s#* }
  tup4_size=$tup4_first
  tup4_rp=""
  tup4_gp=""
  tup4_bp=""
  tup4_ap=""
  tup4_n=0
  tup4_max=$((tup4_size * tup4_size))
  while [ "$tup4_n" -lt "$tup4_max" ]; do
    tup4_r=${tup4_s%% *}
    tup4_s=${tup4_s#* }
    tup4_g=${tup4_s%% *}
    tup4_s=${tup4_s#* }
    tup4_b=${tup4_s%% *}
    tup4_s=${tup4_s#* }
    tup4_a=${tup4_s%% *}
    tup4_s=${tup4_s#* }
    tup4_rp="$tup4_rp $tup4_r"
    tup4_gp="$tup4_gp $tup4_g"
    tup4_bp="$tup4_bp $tup4_b"
    tup4_ap="$tup4_ap $tup4_a"
    tup4_n=$((tup4_n + 1))
  done
  rb_tex_load4 $tup4_idx "$tup4_rp" "$tup4_gp" "$tup4_bp" "$tup4_ap" $tup4_size $tup4_size
}

# synchronous cache replay / generation (main's load_textures and the
# menu's fallback when a background job's TSV never lands)
load_tex() { lt_name=$1; lt_idx=$2
  lt_size_of $lt_name
  lt_ts=$lt_eff
  sleep 0.01
  # a cache file can be poison (empty/partial) from a failed run before
  # the never-cache-empty guard — validate size before replaying, else
  # drop it and regenerate (stale poison otherwise replays forever)
  lt_cache=/tmp/mimecroft-tex-$lt_name-$lt_ts-$tex_seed-$tex_ver
  if [ -f "$lt_cache" ]; then
    lt_cachesize=$(wc -c < "$lt_cache")
    if [ "$lt_cachesize" -lt 100 ]; then rm -f "$lt_cache"; fi
  fi
  if [ -f /tmp/mimecroft-tex-$lt_name-$lt_ts-$tex_seed-$tex_ver ]; then
    lt_payload=$(cat /tmp/mimecroft-tex-$lt_name-$lt_ts-$tex_seed-$tex_ver)
    tex_upload_payload $lt_idx 3
    if [ "$lt_menu" -eq 1 ]; then
      sm_tex_thumb_line $lt_menu_slot $lt_idx
    fi
    return 0
  fi
  lt_s=$(bash "$gen_root/textures/texture-$lt_name.sh" --tsv --size $lt_ts --seed $tex_seed)
  lt_chan=3
  load_tex_payload $lt_name $lt_idx
}

# RGBA variant (the transparent crack overlay — R G B A per pixel)
load_tex4() { lt_name=$1; lt_idx=$2
  lt_ts=$tex_size
  sleep 0.01
  lt_cache=/tmp/mimecroft-tex-$lt_name-$tex_size-$tex_seed-$tex_ver
  if [ -f "$lt_cache" ]; then
    lt_cachesize=$(wc -c < "$lt_cache")
    if [ "$lt_cachesize" -lt 100 ]; then rm -f "$lt_cache"; fi
  fi
  if [ -f /tmp/mimecroft-tex-$lt_name-$tex_size-$tex_seed-$tex_ver ]; then
    lt_payload=$(cat /tmp/mimecroft-tex-$lt_name-$tex_size-$tex_seed-$tex_ver)
    tex_upload_payload $lt_idx 4
    if [ "$lt_menu" -eq 1 ]; then
      sm_tex_thumb_line $lt_menu_slot $lt_idx
    fi
    return 0
  fi
  lt_s=$(bash "$gen_root/textures/texture-$lt_name.sh" --tsv --size $tex_size --seed $tex_seed)
  lt_chan=4
  load_tex_payload $lt_name $lt_idx
}

# ─── background generation (shell `&` fork → worker thread) ────────
# NOTE: the initializer MUST be strings, not zeros. The C backend homes
# an all-numeric-literal array as `long long[]` and stores later values
# through `atoll`, so `(0 0 …)` turned every submitted texture NAME into
# 0: tex_bg_done then polled /tmp/mimecroft-bg-0.tsv forever and the
# post-menu load stalled ~12s per texture at "loading block textures…".
# Empty-string slots home `char*[]` and round-trip the names exactly.
tex_bg_jobs=("" "" "" "" "" "" "" "" "" "" "" "" "" "" "")
tex_bg_n=0

# submit one texture's generation; records its job slot. The shell's
# `&` routes the nested bash exec to a worker thread (fresh runtime,
# no parent state copied), so the menu stays interactive.
tex_bg_submit() { tbn_name=$1
  # Cache hit: a completed TSV for this size/seed stays valid across
  # menu re-entries; spawning a fresh generator each time only made
  # unreaped children. Harvest it from the file instead.
  lt_size_of $tbn_name
  tbn_f=/tmp/mimecroft-bg-$tbn_name.tsv
  # Final cache already valid: no generation needed. Mark bg TSV "done" so
  # drain won't poll; drain skips harvest when final cache exists.
  tbn_fc=/tmp/mimecroft-tex-$tbn_name-$lt_eff-$tex_seed-$tex_ver
  # `[ -s ]` is the shell's own stat: this test used to run `wc -c` per
  # texture, i.e. 15 fork/execs on the menu-entry path (~120ms before the
  # first card frame). The payload's own header is validated at harvest,
  # so a truncated cache still cannot be uploaded.
  if [ -s "$tbn_fc" ]; then
    if [ ! -s "$tbn_f" ]; then echo "#cached" > "$tbn_f"; fi
    tex_bg_jobs[$tex_bg_n]=$tbn_name
    tex_bg_n=$((tex_bg_n + 1))
    return 0
  fi
  if [ -s "$tbn_f" ]; then
    tex_bg_jobs[$tex_bg_n]=$tbn_name
    tex_bg_n=$((tex_bg_n + 1))
    return 0
  fi
  # background the generation with the shell's `&` — the runtime's
  # fork heuristic routes a nested bash script exec to a WORKER THREAD
  # (fresh runtime, no parent state copied), so the menu never blocks.
  # The TSV lands in /tmp; the menu polls for it.
  bash "$gen_root/textures/texture-$tbn_name.sh" --tsv --size $lt_eff --seed $tex_seed > /tmp/mimecroft-bg-$tbn_name.tsv &
  tex_bg_jobs[$tex_bg_n]=$tbn_name
  tex_bg_n=$((tex_bg_n + 1))
}

# is the n-th submitted job done? (tbg=1 when its /tmp TSV landed
# AND is non-empty — `-f` alone fires on a just-created (still-writing)
# file, and harvesting that stages an empty payload)
tex_bg_done() { tbd_n=$1
  tbd_name=${tex_bg_jobs[$tbd_n]}
  tbd_f=/tmp/mimecroft-bg-$tbd_name.tsv
  if [ -f "$tbd_f" ] && [ -s "$tbd_f" ]; then tbg=1; else tbg=0; fi
}

# harvest the n-th submitted texture: take the worker's TSV and
# parse/upload it (the menu slot geometry is active during the menu)
tex_bg_harvest() { tbh_n=$1; tbh_name=$2; tbh_idx=$3; tbh_chan=$4
  tbh_f=/tmp/mimecroft-bg-$tbh_name.tsv
  lt_s=$(cat "$tbh_f")
  lt_size_of $tbh_name
  lt_ts=$lt_eff
  lt_chan=$tbh_chan
  load_tex_payload $tbh_name $tbh_idx
}

# ── the parity fixture texture ─────────────────────────────────────────
# `--first-frame` runs never upload a texture: load_textures below has no
# caller on the headless path, so the device's T_tex is empty
# (FB_TEX_ACTIVE = 0) and fb_blocks draws every face FLAT. That makes the
# whole textured path — the perspective uv, the tint chain, the
# background-plane rules — unreachable in the frame the parity harness
# captures, so the fixes could not be measured in a frame at all.
#
# MIMECROFT_PARITY_TEX (read once here, never assigned anywhere) makes the
# harness bind ONE block texture into its game slot before the first
# present, through the ordinary loader — the same fb_texture call and the
# same RBTEX_* tables the menu path fills, so the pixels oracle and the
# device both see it. Unset (every normal run) this is dead code.
parity_bind_tex() {
  pbt_name=$1
  pbt_slot=1
  case $pbt_name in
    sandstone) pbt_slot=2 ;;
    water) pbt_slot=3 ;;
    brick) pbt_slot=4 ;;
    grass) pbt_slot=5 ;;
    leaves) pbt_slot=6 ;;
    wood) pbt_slot=7 ;;
    dirt) pbt_slot=8 ;;
    obsidian) pbt_slot=10 ;;
  esac
  echo "  parity texture: $pbt_name -> slot $pbt_slot"
  load_tex $pbt_name $pbt_slot
}

load_textures() {
  # the menu's background load sets lt_menu — the post-menu replay (and
  # any mid-game regen) uses the plain loading-screen geometry
  lt_menu=0
  lt_menu_slot=0
  # If nothing was submitted by the menu, start all texture generations in
  # background now so they run in parallel (cold cache would otherwise be
  # ~0.8s each, sequential). Drain below harvests in order as they land.
  if [ "$tex_bg_n" -eq 0 ]; then
    tex_bg_submit stone
    tex_bg_submit sandstone
    tex_bg_submit water
    tex_bg_submit brick
    tex_bg_submit grass
    tex_bg_submit leaves
    tex_bg_submit wood
    tex_bg_submit dirt
    tex_bg_submit obsidian
    tex_bg_submit chest
    tex_bg_submit jpeg
    tex_bg_submit png
    tex_bg_submit octet
    tex_bg_submit text
    tex_bg_submit crack
  fi
  # drain any background generations the menu submitted but didn't
  # harvest (the player started early): each harvest is fast (the
  # worker already computed the TSV), so the loading screen never
  # regenerates synchronously.
  sm_bg_i=0
  sm_bg_tries=0
  tex_bg_pending=0
  while [ "$sm_bg_i" -lt "$tex_bg_n" ]; do
    tex_bg_done $sm_bg_i
    if [ "$tbg" -eq 1 ]; then
      sm_bg_name=${sm_tex_name[$sm_bg_i]}
      lt_size_of $sm_bg_name
      if [ ! -f /tmp/mimecroft-tex-$sm_bg_name-$lt_eff-$tex_seed-$tex_ver ]; then
        if [ "${sm_tex_rgba[$sm_bg_i]}" -eq 1 ]; then
          tex_bg_harvest $sm_bg_i $sm_bg_name ${sm_tex_idx[$sm_bg_i]} 4
        else
          tex_bg_harvest $sm_bg_i $sm_bg_name ${sm_tex_idx[$sm_bg_i]} 3
        fi
      fi
      sm_bg_i=$((sm_bg_i + 1))
      sm_bg_tries=0
    else
      # still generating — poll until it lands (or the worker hangs)
      tex_bg_pending=1
      sm_bg_tries=$((sm_bg_tries + 1))
      if [ "$sm_bg_tries" -gt 240 ]; then
        # ~12s: the worker is stuck — give up on the background copy
        # and let the synchronous load_tex below regenerate it
        sm_bg_i=$((sm_bg_i + 1))
        sm_bg_tries=0
      else
        sleep 0.05
      fi
    fi
  done
  # wipe the GL back buffer first so the loading grid builds on black
  # instead of accumulating over the menu card (the HUD composite blends
  # the layer over the preserved drawing buffer)
  fb_clear_policy 1
  rb_clear 4278190080
  echo "    stone…"
  load_tex stone 1
  echo "    sandstone…"
  load_tex sandstone 2
  echo "    water…"
  load_tex water 3
  echo "    brick…"
  load_tex brick 4
  echo "    grass…"
  load_tex grass 5
  echo "    leaves…"
  load_tex leaves 6
  echo "    wood…"
  load_tex wood 7
  echo "    dirt…"
  load_tex dirt 8
  echo "    obsidian…"
  load_tex obsidian 10
  echo "    chest…"
  load_tex chest 15
  echo "    jpeg…"
  load_tex jpeg 11
  echo "    png…"
  load_tex png 12
  echo "    octet…"
  load_tex octet 13
  echo "    text…"
  load_tex text 14
  echo "    crack…"
  load_tex4 crack 9
  # the MIME type textures — one icon per evil MIME (11=jpeg 12=png
  # 13=octet-stream 14=text/plain)
  echo "    MIME icons…"
  load_tex jpeg 11
  load_tex png 12
  load_tex octet 13
  load_tex text 14
  # the loading-screen previews (and any late background thumbnails) sit
  # on the PERSISTENT HUD layer — the generation is fully done now, so
  # clear them: a player who quit the menu mid-generation must not see
  # the generated textures linger on the HUD. The game's first HUD
  # rebuild (hud_static_dirty) redraws the static base from scratch.
  hud_static_dirty=1
}

# ─── treasure-name labels ───────────────────────────────────────────
# Each treasure gets a 64×64 RGBA texture with its OS name in the pixel
# font (GFONT), generated ONCE at startup and cached like the block
# textures. The game draws these as 2D labels on the HUD layer at each
# visible treasure's projected position (draw_treasure_labels).
build_glyph_masks() {
  GMASK=(0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0)
  bg_g=0
  while [ "$bg_g" -lt 71 ]; do
    bg_m=0
    bg_k=0
    while [ "$bg_k" -lt 15 ]; do
      bg_i=$((bg_g * 15 + bg_k))
      bg_px=${GFONT[$bg_i]}
      if [ "$bg_px" -eq 1 ]; then bg_m=$((bg_m | (1 << bg_k))); fi
      bg_k=$((bg_k + 1))
    done
    GMASK[$bg_g]=$bg_m
    bg_g=$((bg_g + 1))
  done
}

# the pixel font index of each character of every label/banner name
# (glyph_index's A-Z=0..25, 0-9=26..35, space=36, '/'=37, '-'=38,
# a-z=40..65, ': 66, ' 67, ! 68). The transpiler slices the STORE copy of a shared string
# (the lowered ${name:$i:1} read sees "") and every per-char glyph came
# back as the blank-space mask — the label loop is replaced by this
# literal table, keyed by the whole name.
label_glyphs() { lg_name=$1
  case $lg_name in
    "GNU Hurd")     lgi=(6 13 20 36 7 60 57 43) ;;
    "Linux")        lgi=(11 48 53 60 63) ;;
    "FreeBSD")      lgi=(5 57 44 44 1 18 3) ;;
    "NetBSD")       lgi=(13 44 59 1 18 3) ;;
    "OpenBSD")      lgi=(14 55 44 53 1 18 3) ;;
    "Plan 9")       lgi=(15 51 40 53 36 35) ;;
    "Minix")        lgi=(12 48 53 48 63) ;;
    "Solaris")      lgi=(18 54 51 40 57 48 58) ;;
    "macOS Darwin") lgi=(52 40 42 14 18 36 3 40 57 62 48 53) ;;
    "Unix")         lgi=(20 53 48 63) ;;
    "JPEG")         lgi=(9 15 4 6) ;;
    "PNG")          lgi=(15 13 6) ;;
    "OCTET-STREAM") lgi=(14 2 19 4 19 38 18 19 17 4 0 12) ;;
    "TEXT/PLAIN")   lgi=(19 4 23 19 37 15 11 0 8 13) ;;
    *)               lgi=(0 0 0 0 0 0 0 0 0 0 0 0) ;;
  esac
}

# render treasure $1's name into a 64×64 RGBA payload (LABEL_W) and set
# gl_payload + the text's pixel size (tl_wpx/tl_hpx — the on-screen
# label aspect mirrors the text block, so the glyphs never stretch). The
# pixel renderer is INLINE (was the shared render_label_pixels): the
# transpiler folds a shared function's gl_* geometry reads to the STORE
# (empty — the caller's writes are native locals), so every glyph mask
# read came back "" and the labels drew blank; a per-function loop keeps
# the geometry and the mask reads as consistent native locals.
gen_label_tex() { gl_t=$1
  gl_name=${TREASURES[$gl_t]}
  gl_len=${TRLEN[$gl_t]}
  # glyph scale so the text spans ~88% of the texture width (cell 4px)
  gl_gs=$(( 56 / (gl_len * 4) ))
  if [ "$gl_gs" -lt 1 ]; then gl_gs=1; fi
  gl_tw=$(( gl_len * 4 * gl_gs - 1 ))
  gl_th=$(( 5 * gl_gs + 2 ))
  tl_wpx[$gl_t]=$gl_tw
  tl_hpx[$gl_t]=$gl_th
  gl_tx0=$(( (LABEL_W - gl_tw) / 2 ))
  gl_ty0=$(( (LABEL_W - gl_th) / 2 ))
  gl_tw2=$(( gl_len * 4 * gl_gs ))
  gl_th2=$(( 5 * gl_gs ))
  label_glyphs $gl_name
  # the payload handoff stays INSIDE the generator: load_labels reads
  # gl_payload from the STORE (empty — the write here is a native local
  # after the function lowering), so the cache + device writes happen
  # here where $gl_name/$gl_payload are the native values (gl_name also
  # names the /tmp cache — a load_labels-computed name read the stale
  # native loop var and every label cached as "GNU Hurd")
  gl_idx=$((LABEL_TEX0 + gl_t))
  # render the 64×64 RGBA pixel payload (uses the gl_* geometry + lgi)
  gl_payload="$LABEL_W"
  gl_y=0
  while [ "$gl_y" -lt "$LABEL_W" ]; do
    gl_x=0
    while [ "$gl_x" -lt "$LABEL_W" ]; do
      # the semi-transparent nameplate panel behind the text
      gl_r=14; gl_g=12; gl_b=18; gl_a=120
      if [ "$gl_x" -ge $((gl_tx0 - 2)) ] && [ "$gl_x" -le $((gl_tx0 + gl_tw + 1)) ] && [ "$gl_y" -ge $((gl_ty0 - 2)) ] && [ "$gl_y" -le $((gl_ty0 + gl_th + 1)) ]; then
        gl_r=10; gl_g=9; gl_b=14; gl_a=160
      fi
      # glyph stroke + 1px outline — only inside the text block.
      # The glyph is 3 cells WIDE (GFONT packs 15 = 3x5), but the pitch
      # between glyphs is 4*gs (3 ink cells + a 1-cell gap). Bounding this
      # test by the glyph PITCH (gl_tw2) let gl_col reach 3, the gap, and
      # bit(row*3+3) is the NEXT row's col 0 — ink bled across the glyph,
      # widening the strokes and filling the 1-cell counters ("too bold,
      # holes missing"): the J drew as a solid bar and the P's bowl closed.
      # Bound by the glyph's OWN 3 cells (gl_col < 3, gl_ci < gl_len).
      gl_ot=0
      gl_cx=$(( gl_x - gl_tx0 ))
      gl_cy=$(( gl_y - gl_ty0 ))
      if [ "$gl_cx" -ge 0 ] && [ "$gl_cy" -ge 0 ] && [ "$gl_cy" -lt "$gl_th2" ]; then
        gl_ci=$(( gl_cx / (4 * gl_gs) ))
        gl_col=$(( (gl_cx - gl_ci * 4 * gl_gs) / gl_gs ))
        gl_row=$(( gl_cy / gl_gs ))
        if [ "$gl_ci" -lt "$gl_len" ] && [ "$gl_col" -lt 3 ]; then
          # GMASK, NOT lgi: lgi holds GFONT glyph INDICES (J=9, P=15,
          # ...), and shifting an INDEX as if it were a bitmask gives
          # 0b1001 for the J — a bare 2-bit pattern with no letter in it.
          # build_glyph_masks packs GFONT into GMASK[glyph] for exactly
          # this read; the indirection was dropped, so every label and
          # banner drew a 2-pixel smear instead of its letters.
          gl_gix=${lgi[$gl_ci]}
          gl_gi2=${GMASK[$gl_gix]}
          gl_bit=$(( (gl_gi2 >> (gl_row * 3 + gl_col)) & 1 ))
          if [ "$gl_bit" -eq 1 ]; then gl_ot=1; fi
        fi
      fi
      if [ "$gl_ot" -eq 0 ]; then
        gl_n=0
        while [ "$gl_n" -lt 8 ] && [ "$gl_ot" -eq 0 ]; do
          gl_ox=$(( gl_cx + (gl_n % 3) - 1 ))
          gl_oy=$(( gl_cy + (gl_n / 3) - 1 ))
          if [ "$gl_ox" -ge 0 ] && [ "$gl_oy" -ge 0 ] && [ "$gl_oy" -lt "$gl_th2" ]; then
            gl_ci2=$(( gl_ox / (4 * gl_gs) ))
            gl_col2=$(( (gl_ox - gl_ci2 * 4 * gl_gs) / gl_gs ))
            gl_row2=$(( gl_oy / gl_gs ))
            if [ "$gl_ci2" -lt "$gl_len" ] && [ "$gl_col2" -lt 3 ]; then
              gl_gix2=${lgi[$gl_ci2]}
              gl_gi3=${GMASK[$gl_gix2]}
              gl_bit2=$(( (gl_gi3 >> (gl_row2 * 3 + gl_col2)) & 1 ))
              if [ "$gl_bit2" -eq 1 ]; then gl_ot=2; fi
            fi
          fi
          gl_n=$((gl_n + 1))
        done
      fi
      if [ "$gl_ot" -eq 1 ]; then gl_r=248; gl_g=244; gl_b=214; gl_a=255; fi
      if [ "$gl_ot" -eq 2 ]; then gl_r=8; gl_g=6; gl_b=12; gl_a=255; fi
      gl_payload="$gl_payload $gl_r $gl_g $gl_b $gl_a"
      gl_x=$((gl_x + 1))
    done
    gl_y=$((gl_y + 1))
  done
  echo "$gl_payload" > "/tmp/mimecroft-label-$gl_name-64-$LABEL_VER"
  # upload all FOUR planes: the nameplate's blue is authored and its
  # alpha is what makes the panel blend, so neither may stand in for
  # the other (the chan=4 path above does exactly that with the crack's
  # coverage, which is why the label upload does not use it)
  lt_payload=$gl_payload
  tex_upload_payload4 $gl_idx
}

# generate + upload all ten treasure labels (cached in /tmp only —
# a fresh session regenerates, so a stale payload can never replay)
load_labels() {
  build_glyph_masks
  ll_t=0
  while [ "$ll_t" -lt "$TREASURE_TOTAL" ]; do
    sleep 0.01
    gen_label_tex $ll_t
    echo "    ${TREASURES[$ll_t]}…"
    ll_t=$((ll_t + 1))
  done
}

# the world is drawn as ONE batched payload per frame (fb_blocks:
# "x y z sx sy sz r g b tx dam" lines) — the per-cube echo round-trips
# were the frame's bottleneck (~6 async dispatches per cube)
draw_block() { db_a=$1; db_b=$2; db_c=$3; db_r=$4; db_g=$5; db_bl=$6; db_tx=$7
  get_bhp $db_a $db_b $db_c
  rbc_tex=$db_tx
  rbc_dam=$bh
  rb_cube $db_a $db_b $db_c 1 1 1 $db_r $db_g $db_bl
}

# texture index per block type (1=stone 2=sandstone 3=water 4=brick
# 5=grass; 0 = the device's white fallback → the flat block colour)
texture_of() { to_t=$1
  if [ "$to_t" -eq 2 ]; then tx=1
  elif [ "$to_t" -eq 3 ]; then tx=10
  elif [ "$to_t" -eq 4 ]; then tx=2
  elif [ "$to_t" -eq 5 ]; then tx=3
  elif [ "$to_t" -eq 6 ]; then tx=4
  elif [ "$to_t" -eq 7 ]; then tx=15
  else tx=0; fi
}

# texture per MIME type (1=jpeg 2=png 3=octet 4=text)
mime_tex_of() { mtt=$1
  if [ "$mtt" -eq 1 ]; then tx=11
  elif [ "$mtt" -eq 2 ]; then tx=12
  elif [ "$mtt" -eq 3 ]; then tx=13
  else tx=14; fi
}

# cull + draw one cell (or a mime standing in it)
try_draw() { td_a=$1; td_b=$2; td_c=$3
  # the y=0 layer is a STATIC solid dirt floor (never mined, never
  # AIR) — one textured bg plane replaces all its per-cell cubes
  if [ "$td_b" -eq 0 ]; then return 1; fi
  # get_cell inlined — the A1 fnCall dispatch is the render hot spot
  # (~768 cells × ~7 calls each per render); the map read is identical
  td_gi=$((td_b * CELLS + td_c * MAP_W + td_a))
  gv=${map[$td_gi]}
  if [ "$gv" -eq "$AIR" ]; then
    if [ "$td_b" -eq 1 ]; then
      # mime_at inlined — the cell→mime lookup (one array read)
      td_mli=$((td_c * MAP_W + td_a))
      td_mi=${mime_lookup[$td_mli]}
      if [ "$td_mi" -ge 0 ]; then
        td_mt=${mtype[$td_mi]}
        # mime_tex_of inlined (1=jpeg 2=png 3=octet 4=text)
        if [ "$td_mt" -eq 1 ]; then tx=11
        elif [ "$td_mt" -eq 2 ]; then tx=12
        elif [ "$td_mt" -eq 3 ]; then tx=13
        else tx=14; fi
        rbc_tex=$tx
        rbc_dam=0
        rb_cube $td_a $td_b $td_c 0.7 0.7 0.7 1 1 1
      fi
    fi
    return 1
  fi
  td_ddx=$((td_a * 1000 - dpcx_ms))
  td_ddz=$((td_c * 1000 - dpcz_ms))
  # abs inlined ×2 (radius: the whole 16×16 map fits VIEW_R)
  if [ "$td_ddx" -lt 0 ]; then td_adx=$((0 - td_ddx)); else td_adx=$td_ddx; fi
  if [ "$td_ddz" -lt 0 ]; then td_adz=$((0 - td_ddz)); else td_adz=$td_ddz; fi
  if [ "$td_adx" -gt "$RD_VR" ]; then return 1; fi
  if [ "$td_adz" -gt "$RD_VR" ]; then return 1; fi
  # ── continuous frustum culling ── the view rotates with the
  # interpolated dpyw_ms (the shader's uCamYaw), so the culling must
  # follow the ACTUAL camera angle: the discrete dyaw axis flips at the
  # 45° midpoint of a turn, and the new axis's frustum culled half the
  # world while the camera was only half-rotated. Same rotation as the
  # vertex shader, with the per-degree SCOS/SSIN tables (‰):
  #   rx = ddx·cs + ddz·sn   (screen-right, milli)
  #   w  = ddx·sn − ddz·cs   (depth; w > 0 = in front)
  # the per-cell SCOS/SSIN reads are hoisted to the frame's shared
  # rd_cs/rd_sn (set once in compute_display — the camera is common to
  # every cell, so 768 cells × 2 table reads became 2 scalar reads)
  td_cs=$rd_cs
  td_sn=$rd_sn
  td_w=$(( (td_ddx * td_sn - td_ddz * td_cs) / 1000 ))
  # the in-front test uses the block's NEAR face, not its centre: a unit
  # cube spans ±500 milli in world x/z, and the camera-space depth of
  # the face toward the camera is w + 500·(|cs|+|sn|)/1000. A block
  # immediately left/right of the player has centre w = 0 (on the camera
  # plane) but its front face is half a cell IN FRONT — the projection
  # draws it (the near edge lands on screen, NDC |x| < 1), so culling on
  # the centre made the corridor walls beside the player vanish whenever
  # the camera sat exactly on the cell row. (The cone test below keeps
  # the centre-w: for a same-row cell it admits |rx| ≤ 1 cell, exactly
  # the on-screen near-face edge, and still culls cells 2+ to the side.)
  if [ "$td_cs" -lt 0 ]; then td_csa=$((0 - td_cs)); else td_csa=$td_cs; fi
  if [ "$td_sn" -lt 0 ]; then td_sna=$((0 - td_sn)); else td_sna=$td_sn; fi
  td_wext=$(( 500 * (td_csa + td_sna) / 1000 ))
  td_wfront=$(( td_w + td_wext ))
  if [ "$td_wfront" -le 0 ]; then return 1; fi
  td_rx=$(( (td_ddx * td_cs + td_ddz * td_sn) / 1000 ))
  if [ "$td_rx" -lt 0 ]; then td_arx=$((0 - td_rx)); else td_arx=$td_rx; fi
  # the cone keeps |rx| ≤ w + w/2 + 1 cell (the old axis-FOV shape,
  # at any angle) — at axis-aligned yaws this reduces exactly to the
  # old radius / in-front / in-row tests
  td_fov=$(( td_w * 3 + 1000 ))
  if [ "$td_arx" -gt "$td_fov" ]; then return 1; fi
  # block_color inlined
  if [ "$gv" -eq 1 ]; then cr=0.55; cg=0.35; cb=0.20
  elif [ "$gv" -eq 2 ]; then cr=0.55; cg=0.55; cb=0.58
  elif [ "$gv" -eq 3 ]; then cr=0.55; cg=0.50; cb=0.70
  elif [ "$gv" -eq 4 ]; then cr=0.95; cg=0.75; cb=0.10
  elif [ "$gv" -eq 5 ]; then cr=0.20; cg=0.85; cb=0.85
  elif [ "$gv" -eq 6 ]; then cr=0.85; cg=0.15; cb=0.20
  elif [ "$gv" -eq 7 ]; then cr=1.00; cg=1.00; cb=1.00
  else cr=1.00; cg=1.00; cb=1.00; fi
  # texture_of inlined
  if [ "$gv" -eq 2 ]; then tx=1
  elif [ "$gv" -eq 3 ]; then tx=10
  elif [ "$gv" -eq 4 ]; then tx=2
  elif [ "$gv" -eq 5 ]; then tx=3
  elif [ "$gv" -eq 6 ]; then tx=4
  elif [ "$gv" -eq 7 ]; then tx=15
  else tx=0; fi
  # draw_block inlined (get_bhp + the batched append) — same cell index
  # as the map read above (td_gi)
  bh=${bhp[$td_gi]}
  rbc_tex=$tx
  rbc_dam=$bh
  rb_cube $td_a $td_b $td_c 1 1 1 $cr $cg $cb
  return 0
}

# painter's algorithm without sorting: iterate the grid so cells are
# drawn far-to-near along the facing axis (yaw 0→-z, 1→+x, 2→+z, 3→-x)
render_frame() {
  # scene/gl split: the whole render_frame (g_rf) is the CPU floor/planes
  # + 768-cell cull + grass payload build (g_scene, timed below) plus the
  # GL writes (the clear/binds at the top + the batched depthmask/blocks
  # at the bottom) — gl-render = g_rf − g_scene.
  gtick
  r_rf0=$g_now
  # no shader to re-bind and no uniform blocks: the device keeps the
  # cube geometry and the face shades itself. Clear the surface and set
  # the camera from the interpolated pose (world units — fmt_pos already
  # renders milli as a decimal, e.g. 2500 milli → "2.500").
  rb_clear 4278190080
  blk_p=""
  if [ "$RBD_TRI" -eq 1 ]; then fb_tris_bin_clear; fi
  fmt_pos $dpcx_ms
  cxs=$fv
  fmt_pos $dpcz_ms
  czs=$fv
  # crawl sway: the main loop computes the offset into swr[] (array —
  # store-consistent; a scalar read here of crouched/anim/dyaw written
  # in compute_display/start_anim desyncs in the transpiled shell).
  # Only the RENDERED camera moves: the culling cell (dpx/dpz) and the
  # collision position stay true.
  if [ "${swr[0]}" -ne 0 ] || [ "${swr[1]}" -ne 0 ]; then
    fmt_pos $((dpcx_ms + swr[0]))
    cxs=$fv
    fmt_pos $((dpcz_ms + swr[1]))
    czs=$fv
  fi
  # fb_set_camera's yaw is in DEGREES (fbdev.c: rad = yaw * PI/180), while
  # dpyw_ms is MILLI-degrees (90000 per quarter turn) — the same scale the
  # culling and dyaw below read. Passing dpyw_ms raw made every yaw a
  # multiple of 90000, and 90000 is an exact multiple of 360, so cos/sin
  # collapsed to (1,0) at EVERY facing: the world never rotated (the
  # camera slid through an unrotated map), while rd_cs/rd_sn — which DO
  # divide by 1000 — culled as if it had. Hence the "rotated weird" view
  # with the fixed-NDC gun and muzzle reading right-side-up and to the
  # right on every turn. fmt_deg converts and keeps the mid-turn glide
  # (90500 milli -> "90.500"): the device takes a double yaw.
  fmt_deg $dpyw_ms
  yws=$fv
  # the eye height: standing 1.6 (the shader adds 0.5 to uCamPos.y, so
  # cys 1.100 → the eye at 1.6 — ABOVE the y=1 block tops (1.5), so the
  # lower wall layer's top faces are visible and the corridor walls read
  # as stacked 3D blocks instead of flat planes); crouched 0.75 → the eye
  # ducks under the 1.5 ceiling of a mined 1-tall opening. The two
  # heights are constants (250/1100 milli) — fmt_pos is hoisted to the
  # literal strings
  if [ "$crouched" -eq 1 ]; then cys=0.350; else cys=0.900; fi
  # the camera shift is milli-NDC in the game; the device's clip applies
  # `shift·w` in NDC, so convert to NDC units (0 → 0, which is the
  # default and the common case).
  fb_cshift=$cam_shift_ms
  if [ "$fb_cshift" -ne 0 ]; then
    fmt_pos $fb_cshift
    fb_cshift=$fv
  fi
  rb_camera $cxs $cys $czs $yws $fb_cshift
  # HUD-only refresh with an unchanged view: reuse the last world payload
  # (camera/scene identical; only the HUD overlay changed). This skips the
  # 768-cell bucket/cull/string-build work which dominates render_frame CPU.
  world_reused=0
  if [ "$render_reuse_world" -eq 1 ] && [ "$cached_blk_bin" -eq 1 ] && [ "$RBD_BLOCKS" -eq 1 ]; then
    world_reused=1
  else
  fb_world_bin_clear
  # floor + ceiling planes — the background. They span the whole maze
  # and cross the camera, so their clipped depths are garbage; draw
  # them FIRST with depth WRITES OFF (gl.depthMask 0) — they fill the
  # void but never occlude the cubes, which paint over them.
  # camera-following patches (span 40 = ±20 cells) so the coverage is
  # ROTATION-INVARIANT — a fixed 16-wide slab ended at the map edge, so
  # mid-turn the plane's boundary swept across the view and the clear
  # colour (blackness) showed past the obsidian border.
  # The FLOOR plane IS the ground: the whole y=0 dirt layer in ONE quad
  # (the per-cell y=0 cubes are skipped in try_draw). It sits at the
  # wall-base level (top 0.5 = the old y=0 cube tops) with the DIRT
  # texture repeating once per world unit — the vertex shader's
  # world-xz UV branch (sc.x > FB_WIDE_X) tiles it, so 256 cubes/frame
  # become one textured draw.
  # The FLOOR/CEILING are FOUR quadrant boxes each (20 wide, centred
  # ±10 on the camera) instead of ONE 40x40 box around it: a single
  # box's top face has the camera INSIDE its footprint, so its triangles
  # straddle the camera plane (w<0 vertices) and the GPU's polygon
  # clipping collapses the near ground to a sliver ("near ground shows
  # briefly while rotating"). A quadrant box's triangles are uniformly
  # in front or behind after the yaw rotation, so every fragment clips
  # cleanly. The boxes MEET at the camera's axes (±10 centres, 20 wide
  # → spans [0,20] / [-20,0]) — the w=0 corners at the camera plane are
  # off-screen below, so there is no seam between the quadrants.
  gtick
  r_sc0=$g_now
  bg_p=""
  qp0=$(( dpx * 1000 ))
  qpz0=$(( dpz * 1000 ))
  for qd in 1 2 3 4; do
    if [ "$qd" -eq 1 ]; then qdx=10000; qdz=10000; fi
    if [ "$qd" -eq 2 ]; then qdx=10000; qdz=-10000; fi
    if [ "$qd" -eq 3 ]; then qdx=-10000; qdz=10000; fi
    if [ "$qd" -eq 4 ]; then qdx=-10000; qdz=-10000; fi
    qpx=$(( qp0 + qdx ))
    qpz=$(( qpz0 + qdz ))
    fmt_pos $qpx
    qfx=$fv
    fmt_pos $qpz
    qfz=$fv
    rbc_tex=8
    rbc_dam=0
    rb_cube $qfx 0.45 $qfz 20 0.1 20 1 1 1
    rbc_tex=0
    rbc_dam=0
    rb_cube $qfx 2.05 $qfz 20 0.1 20 0.24 0.24 0.28
  done
  # grass BEFORE the cubes (not after): these quads sit at floor level
  # (top 0.525, just above the dirt plane's 0.5), so the painter draws
  # them with the background and every cube paints over them. Drawing
  # them after the cubes let a grazing-angle quad smear over an
  # ADJACENT chest or wall (frame-1: grass at (4,1)/(5,1) covering the
  # chest at (6,1)) even when the occlusion march correctly kept it.
  # background planes first with depth WRITES OFF (gl.depthMask 0) —
  # they fill the void but never record depth, so the cubes drawn after
  # (depth writes on) ALWAYS paint over them
  # grass patches on the marked walkable cells: thin quads at the
  # floor (top face at 0.525, just above the dirt plane's 0.5). The
  # depth test sorts them under the walls and over the floor plane
  # (which draws with depth writes OFF); the painter draws them here,
  # with the background, so every cube paints over them. While CRAWLING
  # (crouched) the eye is only 0.225 above the grass plane — a thin
  # quad viewed at a grazing angle smears green across the screen, so
  # skip the patches entirely while crouched (the dirt floor shows).
  gs_i=0
  gs_skip=0
  #ACTUALLY the problem seems to be the camera bouncing between
  ##crounched and uncrouched for some reason. Hiding grash
  ##doesn't seem to help. Instead lowered non-crouch height below 1.
  #if [ "$crouched" -eq 1 ]; then gs_skip=1; fi
  while [ "$gs_i" -lt "$CELLS" ]; do
    # array reads go to a scalar FIRST (the game's discipline — an
    # arr[$i] read inside a test bracket doesn't transpile)
    gs_v=${grass[$gs_i]}
    if [ "$gs_v" -eq 1 ] && [ "$gs_skip" -eq 0 ]; then
      gs_x=$((gs_i % MAP_W))
      gs_z=$((gs_i / MAP_W))
      gs_draw=1
      # crouched: the eye drops to 0.75, only 0.225 above the grass
      # top (0.525) — a thin box under the camera is viewed edge-on at
      # a grazing angle and its green face foreshortens to span the
      # whole screen (the "green flash when crouching" bug). Cull the
      # patch within 1 cell of the eye (the camera cell + neighbours,
      # covering the glide interpolation) so it can't blow up.
      # Occlusion: the painter has no depth buffer and this patch
      # draws after the walls, so any wall cube standing between the
      # eye and the patch would be painted over by the green — the
      # classic failure is a wall face directly behind the patch: the
      # patch's rear side face is coplanar-adjacent to it and wins the
      # paint order. March the sight line from the eye cell toward the
      # patch; a non-AIR y=1 block on any intermediate cell (or the
      # patch cell itself, e.g. a wall mined into a grass-marked cell
      # by a later edit) occludes it. y=2 blocks don't occlude: the
      # patch top (0.525) is well below the y=2 span and the eye is
      # above it, so sight lines over y=2-only cells still land.
      # JS oracle parity: no occlusion march. jcmd emits every flagged
      # patch into blk_p and the depth buffer sorts it; the march here
      # dropped near patches (the rows 644-653 strip at 1280x720).
      gs_draw=1
      if [ "$gs_draw" -eq 0 ]; then
        gs_cx=$((dpcx_ms / 1000))
        gs_cz=$((dpcz_ms / 1000))
        gs_mx=$gs_x
        gs_mz=$gs_z
        # STEP TOWARD THE PATCH: gs_ox starts at the EYE and walks to
        # the patch, so the sign is (patch - eye): eye < patch -> +1.
        # This was inverted (it compared patch < eye), so the march left
        # the eye in the direction AWAY from the patch, hit the map edge
        # (or some unrelated wall) and the real occluder was never tested
        # — grass painted over the blocks standing in front of it.
        if [ "$gs_cx" -lt "$gs_mx" ]; then gs_sx=1; else gs_sx=-1; fi
        if [ "$gs_mx" -eq "$gs_cx" ]; then gs_sx=0; fi
        if [ "$gs_cz" -lt "$gs_mz" ]; then gs_sz2=1; else gs_sz2=-1; fi
        if [ "$gs_mz" -eq "$gs_cz" ]; then gs_sz2=0; fi
        gs_ox=$gs_cx
        gs_oz=$gs_cz
        gs_blocked=0
        while [ "$gs_blocked" -eq 0 ]; do
          if [ "$gs_ox" -ne "$gs_mx" ]; then gs_ox=$((gs_ox + gs_sx)); fi
          if [ "$gs_oz" -ne "$gs_mz" ]; then gs_oz=$((gs_oz + gs_sz2)); fi
          if [ "$gs_ox" -lt 0 ] || [ "$gs_ox" -ge "$MAP_W" ] || [ "$gs_oz" -lt 0 ] || [ "$gs_oz" -ge "$MAP_D" ]; then
            gs_blocked=1
          else
            gs_bi=$((1 * CELLS + gs_oz * MAP_W + gs_ox))
            gs_bv=${map[$gs_bi]}
            if [ "$gs_bv" -ne "$AIR" ]; then
              gs_blocked=1
              gs_draw=0
            fi
          fi
          if [ "$gs_ox" -eq "$gs_mx" ] && [ "$gs_oz" -eq "$gs_mz" ]; then
            gs_blocked=1
          fi
        done
      fi
      if [ "$crouched" -eq 1 ]; then
        gs_eye_x=$((dpcx_ms / 1000))
        gs_eye_z=$((dpcz_ms / 1000))
        gs_dx=$((gs_x - gs_eye_x))
        if [ "$gs_dx" -lt 0 ]; then gs_dx=$((0 - gs_dx)); fi
        gs_dz=$((gs_z - gs_eye_z))
        if [ "$gs_dz" -lt 0 ]; then gs_dz=$((0 - gs_dz)); fi
        if [ "$gs_dx" -le 1 ] && [ "$gs_dz" -le 1 ]; then
          gs_draw=0
        fi
      fi
      if [ "$gs_draw" -eq 1 ]; then
        rbc_tex=5
        rbc_dam=0
        rb_cube $gs_x 0.5 $gs_z 1 0.05 1 1 1 1
      fi
    fi
    gs_i=$((gs_i + 1))
  done
  gtick
  g_scene=$(( g_scene + g_now - r_sc0 ))
  # CELL DEPTH BUCKETS, COMPUTED ONCE PER FRAME.
  #
  # Every cell's camera depth in whole cells (the cull's own td_w) is what
  # buckets the draws far-to-near, so a chest at 45 degrees cannot paint in
  # front of the wall it stands behind. The depth is a function of the cell
  # and the camera ALONE -- it does not depend on the bucket being tested --
  # so deriving it inside all 23 bucket passes was 5888 full derivations a
  # frame (2 multiplies, 2 divides each) to find the ~200 cells that draw.
  # One pass fills rf_bkt[] and the bucket loops below read it: same
  # arithmetic, same buckets, same order, ~1/20th of the work.
  rf_bk_min=11
  rf_bk_max=-11
  rf_x=0
  while [ "$rf_x" -lt "$MAP_W" ]; do
    rf_z=0
    while [ "$rf_z" -lt "$MAP_D" ]; do
      rf_ddx=$((rf_x * 1000 - dpcx_ms))
      rf_ddz=$((rf_z * 1000 - dpcz_ms))
      rf_w=$(( (rf_ddx * rd_sn - rf_ddz * rd_cs) / 1000 / 1000 ))
      rf_bk=$(( rf_w / 2 ))
      # C division truncates toward zero; the bucket is floor(w / 2) so that
      # bucket b matches w == 2b or w == 2b+1 for negative b too.
      if [ "$rf_w" -lt 0 ] && [ $(( rf_w - rf_bk * 2 )) -ne 0 ]; then
        rf_bk=$(( rf_bk - 1 ))
      fi
      # Outside -11..11 no bucket matches: the cell does not draw, exactly
      # as before.
      if [ "$rf_bk" -lt -11 ] || [ "$rf_bk" -gt 11 ]; then rf_bk=999; fi
      if [ "$rf_bk" -ne 999 ]; then
        if [ "$rf_bk" -lt "$rf_bk_min" ]; then rf_bk_min=$rf_bk; fi
        if [ "$rf_bk" -gt "$rf_bk_max" ]; then rf_bk_max=$rf_bk; fi
      fi
      rf_bkt[$(( rf_x * MAP_D + rf_z ))]=$rf_bk
      rf_z=$((rf_z + 1))
    done
    rf_x=$((rf_x + 1))
  done
  # painter's algorithm WITHOUT a depth buffer: the grid sweeps below
  # are only exact at axis-aligned yaws (whole rows share one depth).
  # Mid-turn, depth varies WITHIN a row/diagonal (facing 45 deg: chest
  # (6,1) w=3535 draws in the z=1 row pass while wall (5,3) w=1414 draws
  # two rows later), so a chest paints first and the nearer wall never
  # covers it — chests appearing in front of blocks they stand behind.
  # Fix: bucket the visible y=1/y=2 cells by camera depth (the cull's
  # own td_w, cell units) and draw buckets far-to-near, so every pixel
  # overlap resolves by depth at any yaw. Buckets quantize to 2 cells:
  # adjacent-bucket ties keep the sweep's axis ordering (exact where the
  # old code was exact), and a 2-cell error is sub-cube. The four dyaw
  # sweeps stay as the within-bucket order. Range -11..11 covers the
  # worst case (corner camera, 45 deg: |w| <= ~21 cells); empty buckets
  # cost one 256-cell filter pass each. Iterate only the bucket span
  # actually present (saves full 256-cell scans for empty leading/trailing
  # buckets).
  rf_bucket=$rf_bk_max
  while [ "$rf_bucket" -ge "$rf_bk_min" ]; do
    rf_b0=$((rf_bucket * 2))
    rf_b1=$((rf_b0 + 1))
  if [ "$dyaw" -eq 0 ]; then
    # facing -z: front = z < dpz, so FAR = smallest z — draw z
    # ascending so the far "outside" cubes hit the canvas first and
    # the near destructible walls paint over them
    rf_z=0
    while [ "$rf_z" -lt "$MAP_D" ]; do
      rf_x=0
      while [ "$rf_x" -lt "$MAP_W" ]; do
        # ONE ARRAY READ, not a re-derivation of the cell's camera depth.
        # The bucket was computed once for every cell in a single 256-cell
        # pass below; the old loop recomputed 2 multiplies + 2 divides per
        # cell PER BUCKET (23 x 256 = 5888 times a frame) and rejected
        # almost every one, which was the largest single item in the
        # frame's shell-side cost.
        if [ "${rf_bkt[$(( rf_x * MAP_D + rf_z ))]}" -eq "$rf_bucket" ]; then
        # y=0 is the static dirt floor (one plane quad above) — skip the
        # per-cell call; try_draw would return immediately anyway.
        try_draw $rf_x 1 $rf_z
        try_draw $rf_x 2 $rf_z
        fi
        rf_x=$((rf_x + 1))
      done
      rf_z=$((rf_z + 1))
    done
  fi
  if [ "$dyaw" -eq 1 ]; then
    rf_x=$BOUND_X
    while [ "$rf_x" -ge 0 ]; do
      rf_z=0
      while [ "$rf_z" -lt "$MAP_D" ]; do
        # ONE ARRAY READ, not a re-derivation of the cell's camera depth.
        # The bucket was computed once for every cell in a single 256-cell
        # pass below; the old loop recomputed 2 multiplies + 2 divides per
        # cell PER BUCKET (23 x 256 = 5888 times a frame) and rejected
        # almost every one, which was the largest single item in the
        # frame's shell-side cost.
        if [ "${rf_bkt[$(( rf_x * MAP_D + rf_z ))]}" -eq "$rf_bucket" ]; then
        # y=0 is the static dirt floor (one plane quad above) — skip the
        # per-cell call; try_draw would return immediately anyway.
        try_draw $rf_x 1 $rf_z
        try_draw $rf_x 2 $rf_z
        fi
        rf_z=$((rf_z + 1))
      done
      rf_x=$((rf_x - 1))
    done
  fi
  if [ "$dyaw" -eq 2 ]; then
    # facing +z: front = z > dpz, so FAR = largest z — draw z
    # descending so far cubes hit the canvas first, near last
    rf_z=$BOUND_Z
    while [ "$rf_z" -ge 0 ]; do
      rf_x=0
      while [ "$rf_x" -lt "$MAP_W" ]; do
        # ONE ARRAY READ, not a re-derivation of the cell's camera depth.
        # The bucket was computed once for every cell in a single 256-cell
        # pass below; the old loop recomputed 2 multiplies + 2 divides per
        # cell PER BUCKET (23 x 256 = 5888 times a frame) and rejected
        # almost every one, which was the largest single item in the
        # frame's shell-side cost.
        if [ "${rf_bkt[$(( rf_x * MAP_D + rf_z ))]}" -eq "$rf_bucket" ]; then
        # y=0 is the static dirt floor (one plane quad above) — skip the
        # per-cell call; try_draw would return immediately anyway.
        try_draw $rf_x 1 $rf_z
        try_draw $rf_x 2 $rf_z
        fi
        rf_x=$((rf_x + 1))
      done
      rf_z=$((rf_z - 1))
    done
  fi
  if [ "$dyaw" -eq 3 ]; then
    rf_x=0
    while [ "$rf_x" -lt "$MAP_W" ]; do
      rf_z=0
      while [ "$rf_z" -lt "$MAP_D" ]; do
        # ONE ARRAY READ, not a re-derivation of the cell's camera depth.
        # The bucket was computed once for every cell in a single 256-cell
        # pass below; the old loop recomputed 2 multiplies + 2 divides per
        # cell PER BUCKET (23 x 256 = 5888 times a frame) and rejected
        # almost every one, which was the largest single item in the
        # frame's shell-side cost.
        if [ "${rf_bkt[$(( rf_x * MAP_D + rf_z ))]}" -eq "$rf_bucket" ]; then
        # y=0 is the static dirt floor (one plane quad above) — skip the
        # per-cell call; try_draw would return immediately anyway.
        try_draw $rf_x 1 $rf_z
        try_draw $rf_x 2 $rf_z
        fi
        rf_z=$((rf_z + 1))
      done
      rf_x=$((rf_x + 1))
    done
  fi
    rf_bucket=$((rf_bucket - 1))
  done
  fb_world_bin_save
  cached_blk_bin=1
  cached_blk_p=$blk_p
  fi
  # painter's algorithm, no depth buffer: the background planes first
  # (they fill the void), then the cubes paint over them. The device
  # draws payload order as draw order, exactly as the painter drew
  # bg_p before blk_p.
  # direct fb0 writes: the fbdev-frame and fbdev-hexrun transforms lift
  # these into fb_frame/fb_frame_b calls (frame/frame_b escape payloads,
  # and a row run as one RepeatStr) — no GPU, no present, one surface.
  # (no payload dispatch: every cube above drew itself into the rows
  # the moment its rb_cube ran — painter's algorithm = call order)
  gtick
  g_rf=$(( g_rf + g_now - r_rf0 ))
  # The world is finished; hand it to the device NOW, because the HUD
  # draws directly into the same surface afterwards (blocks mode only).
  if [ "$RBD_BLOCKS" -eq 1 ]; then
    if [ "$world_reused" -eq 1 ]; then
      fb_world_bin_flush_saved
    else
      fb_world_bin_flush
    fi
    blk_p=""
  fi
  # tris mode: one rasterizer call for the whole frame's clipped triangles
  if [ "$RBD_TRI" -eq 1 ]; then
    if [ "$world_reused" -eq 1 ]; then fb_tris_bin_flush_saved; else fb_tris_bin_flush; fi
  fi
}

# ─── HUD (the terminal is the dashboard) ────────────────────────────
# ─── Canvas HUD (drawn on the 3D view) ─────────────────────────────
# Positions are integer milli-NDC (0..2000 maps to NDC -1..1); fmt_ndc
# turns them into the decimal strings the uniforms need — pure integer
# math, no floats, no bc.
CELL_W="0.040"
CELL_H="0.056"
# glyph ink cell (NDC) = one pitch column (dpx=8/dpy=11 milli): match
# the oracle's design values exactly. Cells paint through rb_text_cell
# (per-pixel coverage alpha), NOT the inclusive integer fill: at
# 320x240 a cell is ~1.3px on a ~1.3px pitch, and the inclusive fill's
# outward rounding made every cell >=2px so neighbours overlapped,
# counters closed up and digits read bold (measured: score '0' as a
# 26x8 block with a 2px hole). Coverage gives the oracle's ~1px
# antialiased strokes instead.
GLP_W="0.008"
GLP_H="0.011"

# format a 0-255 colour channel to a 0.00-1.00 NDC component (the
# texture payloads carry raw ints; the device needs the float form).
# Lost in the same edit that dropped read_tex_field/strip_tex_field —
# without it every per-pixel fmt_c call resolved to a command-not-found
# (the shell even tried /www/wasm-bin/fmt_c.wasm).
fmt_c() { fc_v=$1
  fc_x=$(( (fc_v * 100) / 255 ))
  if [ "$fc_x" -ge 100 ]; then fv="1.00"
  elif [ "$fc_x" -lt 10 ]; then fv="0.0$fc_x"
  else fv="0.$fc_x"; fi
}

fmt_pos() { fp_ms=$1
  # negative milli values are legal (left turns glide 0 → -90°) —
  # format the magnitude and apply the sign
  fp_neg=0
  if [ "$fp_ms" -lt 0 ]; then fp_neg=1; fp_ms=$((0 - fp_ms)); fi
  fp_i=$((fp_ms / 1000))
  fp_f=$((fp_ms % 1000))
  fp_fs=$fp_f
  if [ "$fp_f" -lt 10 ]; then fp_fs="00$fp_f"; elif [ "$fp_f" -lt 100 ]; then fp_fs="0$fp_f"; fi
  if [ "$fp_neg" -eq 1 ]; then fv="-$fp_i.$fp_fs"; else fv="$fp_i.$fp_fs"; fi
}

fmt3() { fp=$1
  if [ "$fp" -lt 10 ]; then fp="00$fp"; elif [ "$fp" -lt 100 ]; then fp="0$fp"; fi
  fv=$fp
}

# milli-degrees -> a DEGREE string for fb_set_camera (the device divides
# by nothing: yaw is degrees). Unlike fmt_pos, the decimal point sits
# after the whole degrees and the fraction keeps its three digits, so a
# mid-turn glide reads "90.500" — a fractional yaw the device's double
# rotation follows smoothly. dpyw_ms is always in 0..359999 here.
fmt_deg() { fd_ms=$1
  fd_i=$((fd_ms / 1000))
  fd_f=$((fd_ms % 1000))
  fd_fs=$fd_f
  if [ "$fd_f" -lt 10 ]; then fd_fs="00$fd_f"; elif [ "$fd_f" -lt 100 ]; then fd_fs="0$fd_f"; fi
  fv="$fd_i.$fd_fs"
}

fmt_ndc() { fm=$1
  if [ "$fm" -eq 0 ]; then fv="-1.000"
  elif [ "$fm" -eq 2000 ]; then fv="1.000"
  elif [ "$fm" -gt 1000 ]; then
    fx=$((fm-1000))
    fmt3 $fx
    fv="0.$fv"
  else
    fx=$((1000-fm))
    fmt3 $fx
    fv="-0.$fv"
  fi
}

# 2D overlay rect — appended to the batched fb_overlay payload
# (one device write per frame instead of four per rect: the HUD used to
# cost ~90ms of async writes per frame and blink, because it was drawn
# after the swap and wiped by the next clear)
# draw_rect: immediate axis-aligned NDC fill (was a bare-quad record
# appended to ov_text; newline-split payloads do not lower, so the
# producers draw straight into the rows now).
draw_rect() { dr_cx=$1; dr_cy=$2; dr_w=$3; dr_h=$4
  dr_r=$5; dr_g=$6; dr_b=$7; dr_a=$8
  # Immediate axis-aligned NDC fill via the C surface (works in all modes;
  # fb_open is called in pixels mode too so S_px exists).
  fb_rect $dr_cx $dr_cy $dr_w $dr_h $dr_r $dr_g $dr_b $dr_a
}


# ─── HUD damage tracking ─────────────────────────────────────────────
# THE DYNAMIC HUD LAYER IS PERSISTENT (fb_hud_layer keeps its pixels
# between presents). An element is therefore redrawn only when it
# changed, and the rect it vacated is erased first; the elements that
# did not change are re-marked for the composite footprint with
# hud_keep_rect. Per-frame HUD work then scales with the CHANGED area,
# not the whole canvas — at 4K the old rule repainted every radar blip,
# every digit and every label plate on every presented frame.
#
# Units are MILLI-NDC (0..2000 across the canvas, +y up — the units
# fmt_ndc produces) with w/h as full extents.
# erase_rect CX CY W H — clear a rect of the dynamic layer back to
# transparent, so the static layer/world shows through again.
erase_rect() { er_cx=$1; er_cy=$2; er_w=$3; er_h=$4
  # no persistent layer (pixels path / a real fb0): there is nothing to
  # erase, the fresh world already shows the old position's background
  if [ "$hud_layer" -ne 1 ]; then return 0; fi
  fb_hud_erase $er_cx $er_cy $er_w $er_h
}
# hud_keep_rect CX CY W H — an unchanged element is already in the layer;
# mark its rect so this frame's composite still carries it.
hud_keep_rect() { hk_cx=$1; hk_cy=$2; hk_w=$3; hk_h=$4
  if [ "$hud_layer" -ne 1 ]; then return 0; fi
  fb_hud_keep $hk_cx $hk_cy $hk_w $hk_h
}
# hud_release: a NON-GAME screen (settings menu, level/game-over popups)
# owns the canvas. Drop the persistent HUD layer so its panels are not
# composited over the old game HUD, and force a full rebuild when the
# game resumes (hud_static_dirty -> fb_hud_invalidate -> full redraw).
hud_release() {
  fb_hud_layer 0
  fb_hud_invalidate
  hud_static_dirty=1
  hud_dyn_full=1
  hud_layer=0
}

# the viewmodel gun — a 3D-looking rectangular shape, bottom-right at 3/4
# across, drawn back so it pokes off the bottom-right edge, tilted 30°
# counter-clockwise. R-lines are rotated quads (R cx cy w h deg r g b)
# rendered by the device; the muzzle flash appears at the barrel tip
# after a shot.
#
# THE TILT AIMS THE MUZZLE AT THE SCREEN CENTRE. The oracle device
# rotates a record's rectangle about its centre by -deg in CANVAS
# space (webgldev.js: ctx.rotate(-deg) — NDC y-up vs canvas y-down),
# so the game's +30 record renders as a canvas -30: the barrel's top
# lands LEFT, in toward the middle of the screen where the crosshair
# is (measured: oracle barrel lean -26px). rb_o_corners negates the
# angle before the trig for exactly this reason. (An earlier revision
# rotated by +deg here — matching fbdev.c's ov_corners exactly, but
# fbdev.c has the sign wrong vs the oracle — and leaned the muzzle
# RIGHT +39px away into the corner. The old comment ALSO had NDC
# backwards: it claimed +30 swung the top RIGHT and "fixed" it to -30
# in the record; the record was never wrong.) The barrel is already on
# the LEFT of the receiver (cx 0.70 vs 0.85), so the lean is what
# decides the aim.
draw_gun() {
  # receiver body (partially off the bottom/right edge) + top highlight
  # + barrel — STATIC, drawn once into the static layer (the muzzle
  # flash is per-frame and erased when it fades)
  rb_o_rect_rot 0.85 -0.95 0.40 0.30 30 0.24 0.26 0.30
  rb_o_rect_rot 0.85 -0.82 0.40 0.05 30 0.32 0.34 0.38

  # barrel: front face + left highlight + right shade (tilted +30° so
  # the muzzle leans LEFT, toward the screen centre)
  rb_o_rect_rot 0.70 -0.50 0.16 0.90 30 0.30 0.33 0.38
  rb_o_rect_rot 0.665 -0.50 0.03 0.90 30 0.44 0.47 0.52
  rb_o_rect_rot 0.735 -0.50 0.03 0.90 30 0.15 0.16 0.18

}

# 3×5 pixel font — flat table of 38 glyphs × 15 pixels (row-major).
# Index: A-Z=0..25, 0-9=26..35, space=36, '/'=37
# 3×5 pixel font — flat table of 66 glyphs × 15 pixels (row-major).
# Index: A-Z=0..25, 0-9=26..35, space=36, '/'=37, '-'=38, '.'=39, a-z=40..65
GFONT=(1 1 1 1 0 1 1 1 1 1 0 1 1 0 1 1 1 0 1 0 1 1 1 0 1 0 1 1 1 0 1 1 1 1 0 0 1 0 0 1 0 0 1 1 1 1 1 0 1 0 1 1 0 1 1 0 1 1 1 0 1 1 1 1 0 0 1 1 0 1 0 0 1 1 1 1 1 1 1 0 0 1 1 0 1 0 0 1 0 0 1 1 1 1 0 0 1 1 1 1 0 1 1 1 1 1 0 1 1 0 1 1 1 1 1 0 1 1 0 1 1 1 1 0 1 0 0 1 0 0 1 0 1 1 1 0 0 1 0 0 1 0 0 1 1 0 1 1 1 1 1 0 1 1 1 0 1 0 0 1 1 0 1 0 1 1 0 0 1 0 0 1 0 0 1 0 0 1 1 1 1 0 1 1 1 1 1 1 1 1 0 1 1 0 1 1 0 1 1 1 1 1 0 1 1 0 1 1 0 1 1 1 1 1 0 1 1 0 1 1 0 1 1 1 1 1 1 0 1 0 1 1 1 0 1 0 0 1 0 0 1 1 1 1 0 1 1 0 1 1 1 0 1 1 1 1 1 0 1 0 1 1 1 0 1 0 1 1 0 1 1 1 1 1 0 0 1 1 1 0 0 1 1 1 1 1 1 1 0 1 0 0 1 0 0 1 0 0 1 0 1 0 1 1 0 1 1 0 1 1 0 1 1 1 1 1 0 1 1 0 1 1 0 1 1 0 1 0 1 0 1 0 1 1 0 1 1 1 1 1 1 1 1 0 1 1 0 1 1 0 1 0 1 0 1 0 1 1 0 1 1 0 1 1 0 1 0 1 0 0 1 0 0 1 0 1 1 1 0 0 1 0 1 0 1 0 0 1 1 1 1 1 1 1 0 1 1 0 1 1 0 1 1 1 1 0 1 0 1 1 0 0 1 0 0 1 0 1 1 1 1 1 1 0 0 1 1 1 1 1 0 0 1 1 1 1 1 1 0 0 1 1 1 1 0 0 1 1 1 1 1 0 1 1 0 1 1 1 1 0 0 1 0 0 1 1 1 1 1 0 0 1 1 1 0 0 1 1 1 1 1 1 1 1 0 0 1 1 1 1 0 1 1 1 1 1 1 1 0 0 1 0 1 0 0 1 0 0 1 0 1 1 1 1 0 1 1 1 1 1 0 1 1 1 1 1 1 1 1 0 1 1 1 1 0 0 1 1 1 1 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 1 0 0 1 0 1 0 1 0 0 1 0 0 0 0 0 0 0 0 1 1 1 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 1 0 0 0 0 0 1 1 1 0 1 1 0 1 1 1 1 1 0 0 1 0 0 1 1 0 1 0 1 1 1 0 0 0 0 1 1 1 1 0 0 1 0 0 1 1 1 0 0 1 0 0 1 1 1 1 1 0 1 1 1 1 0 0 0 1 1 1 1 0 1 1 1 0 1 1 1 0 0 1 0 1 0 1 1 1 0 1 0 0 1 0 0 0 0 1 1 1 1 0 1 1 1 1 0 0 1 1 0 0 1 0 0 1 1 0 1 0 1 1 0 1 0 1 0 0 0 0 0 1 0 0 1 0 0 1 0 0 0 1 0 0 0 0 0 1 0 0 1 1 1 1 1 0 0 1 0 1 1 1 0 1 0 1 1 0 1 1 0 0 1 0 0 1 0 0 1 0 0 0 1 1 0 0 0 1 0 1 1 1 1 1 0 1 1 0 1 0 0 0 1 1 0 1 0 1 1 0 1 1 0 1 0 0 0 1 1 1 1 0 1 1 0 1 1 1 1 0 0 0 1 1 0 1 0 1 1 1 0 1 0 0 0 0 0 1 0 1 1 0 1 1 1 1 0 0 1 0 0 0 0 0 0 1 1 0 1 0 1 1 0 0 0 0 0 1 1 1 1 0 0 0 0 1 1 1 1 0 1 0 0 1 0 1 1 1 0 1 0 0 0 1 0 0 0 0 0 0 1 0 1 1 0 1 1 1 1 0 0 0 0 0 0 1 0 1 1 0 1 0 1 0 0 0 0 0 0 0 1 0 1 1 1 1 1 1 1 0 0 0 0 0 0 1 0 1 0 1 0 1 0 1 0 0 0 1 0 1 1 0 1 1 1 1 0 0 1 0 0 0 0 0 0 1 1 1 0 1 0 1 1 1 0 0 0 0 1 0 0 0 0 0 1 0 0 0 0 0 1 0 0 1 0 0 0 0 0 0 0 0 0 0 0 1 0 0 1 0 0 1 0 0 0 0 0 1 0 0 0 0 0 1 0 0 0 0 0 1 0 1 0 0 0 0 0 0 0 0 0 0 0 0 0 0 1 1 1)

glyph_index() { gi_ch=$1
  # ' and ! aren't case-safe (the transpiler mangles a literal quote in a
  # case pattern) — check them before the case
  if [ "$gi_ch" = "'" ]; then gi=67
  elif [ "$gi_ch" = "!" ]; then gi=68
  else
  case $gi_ch in
    A) gi=0 ;;
    B) gi=1 ;;
    C) gi=2 ;;
    D) gi=3 ;;
    E) gi=4 ;;
    F) gi=5 ;;
    G) gi=6 ;;
    H) gi=7 ;;
    I) gi=8 ;;
    J) gi=9 ;;
    K) gi=10 ;;
    L) gi=11 ;;
    M) gi=12 ;;
    N) gi=13 ;;
    O) gi=14 ;;
    P) gi=15 ;;
    Q) gi=16 ;;
    R) gi=17 ;;
    S) gi=18 ;;
    T) gi=19 ;;
    U) gi=20 ;;
    V) gi=21 ;;
    W) gi=22 ;;
    X) gi=23 ;;
    Y) gi=24 ;;
    Z) gi=25 ;;
    0) gi=26 ;;
    1) gi=27 ;;
    2) gi=28 ;;
    3) gi=29 ;;
    4) gi=30 ;;
    5) gi=31 ;;
    6) gi=32 ;;
    7) gi=33 ;;
    8) gi=34 ;;
    9) gi=35 ;;
    /) gi=37 ;;
    -) gi=38 ;;
    .) gi=39 ;;
    :) gi=66 ;;
    a) gi=40 ;;
    b) gi=41 ;;
    c) gi=42 ;;
    d) gi=43 ;;
    e) gi=44 ;;
    f) gi=45 ;;
    g) gi=46 ;;
    h) gi=47 ;;
    i) gi=48 ;;
    j) gi=49 ;;
    k) gi=50 ;;
    l) gi=51 ;;
    m) gi=52 ;;
    n) gi=53 ;;
    o) gi=54 ;;
    p) gi=55 ;;
    q) gi=56 ;;
    r) gi=57 ;;
    s) gi=58 ;;
    t) gi=59 ;;
    u) gi=60 ;;
    v) gi=61 ;;
    w) gi=62 ;;
    x) gi=63 ;;
    y) gi=64 ;;
    z) gi=65 ;;
    ';') gi=69 ;;
    _) gi=70 ;;
    *) gi=36 ;;
  esac
  fi
}
# draw one glyph at (basex, basey) milli with pixel size px×py.
# Each ink cell paints through rb_text_cell (fractional coverage, like
# the oracle's antialiased text) at the pitch-matched GLP_W/H size —
# never the inclusive integer fill (which bolded every neighbour pair).
draw_char() { dg=$1; dbx=$2; dby=$3; dpx=$4; dpy=$5
  fb_draw_char_5x3 $dg $dbx $dby $dpx $dpy $6 $7 $8
}

# draw a fixed-length text string (len passed — ${#…} doesn't expand
# in this pipeline)
draw_text() { dt_t=$1; dt_len=$2; dt_x=$3; dt_y=$4; dt_px=$5; dt_py=$6
  dt_i=0
  while [ "$dt_i" -lt "$dt_len" ]; do
    dt_ch=${dt_t:$dt_i:1}
    glyph_index $dt_ch
    draw_char $gi $dt_x $dt_y $dt_px $dt_py $7 $8 $9
    dt_x=$((dt_x + 4*dt_px))
    dt_i=$((dt_i + 1))
  done
}

# 16×16 radar, top-right corner. The static base (walls + treasure
# cells) is prebuilt into hud_static once — this draws only the DYNAMIC
# part: the player triangle and the living MIMEs (they move). Air cells
# stay dark (the base skips them), so nothing overlaps.
# the radar's alpha: 1.0 normally, 0.5 in the 50%-transparent mode
# (the HUD-layer rects get an optional 8th field the device rasterizes
# as rgba — the 3D view shows through the radar at half strength).
radar_a=1.0
if [ "$MINIMAP_MODE" -eq 2 ]; then radar_a=0.5; fi
# the radar base cell (wall grey / treasure green) at a map cell —
# used to restore cells that a wide rotate-erase wiped from the static
# layer. Air cells draw nothing (they are transparent).
draw_radar_cell() { rc_x=$1; rc_z=$2
  # the radar shows the MAZE — layer y=1 (the base's layer; y=0 is the
  # dirt floor and would paint every walkable cell grey)
  get_cell $rc_x 1 $rc_z
  if [ "$gv" -eq "$TREASURE" ]; then rc_r=0.20; rc_g=1.00; rc_b=0.45
  elif [ "$gv" -ne "$AIR" ]; then rc_r=0.42; rc_g=0.42; rc_b=0.47
  else return 0
  fi
  rc_cxm=$((RADAR_X + rc_x*44))
  rc_cym=$((1720 - rc_z*60))
  fmt_ndc $rc_cxm
  rc_cxs=$fv
  fmt_ndc $rc_cym
  rc_cys=$fv
  draw_rect $rc_cxs $rc_cys $CELL_W $CELL_H $rc_r $rc_g $rc_b $radar_a
}

# the mime's radar blip (ring + coloured core) at its current cell
draw_mime_blip() { mb_i=$1
  mime_color ${mtype[$mb_i]}
  # read the array element to a variable FIRST — a ${arr[$i]} read
  # inside $(( )) transpiles wrong (the debashcl emitter escapes the
  # outer $ and the runtime's arith mis-expands it; precomputed scalar
  # variables are the game's own discipline)
  mb_mx=${mx[$mb_i]}
  mb_mz=${mz[$mb_i]}
  mb_cxm=$((RADAR_X + mb_mx*44))
  mb_cym=$((1720 - mb_mz*60))
  fmt_ndc $mb_cxm
  mb_cxs=$fv
  fmt_ndc $mb_cym
  mb_cys=$fv
  # blip must fit the radar cell box (44×60 milli): ring 36×48,
  # core 24×32 — the old 75×100/50×70 overflowed into neighbour cells
  draw_rect $mb_cxs $mb_cys 0.036 0.048 0.10 0.10 0.12 $radar_a
  draw_rect $mb_cxs $mb_cys 0.024 0.032 $cr $cg $cb $radar_a
}

draw_minimap() {
  if [ "$MINIMAP_MODE" -eq 0 ]; then return 0; fi
  # The persistent dynamic layer keeps every blip that did not move:
  # only a mime whose radar CELL changed is erased at its old cell and
  # redrawn at the new one. A dead mime's slot (mime_count shrank — the
  # kill swaps the last mime in, keeping rmx/rmz with it) has its blip
  # erased and its "already drawn" cell reset.
  dm_deg=$((dpyw_raw_ms / 1000))
  prev_px=$dpx
  prev_pz=$dpz
  prev_deg=$dm_deg
  mi=0
  while [ "$mi" -lt 12 ]; do
    dm_rmx=${rmx[$mi]}
    dm_rmz=${rmz[$mi]}
    if [ "$mi" -ge "$mime_count" ]; then
      # a blip left behind by a dead mime
      if [ "$dm_rmx" -ge 0 ]; then
        dm_oxm=$((RADAR_X + dm_rmx*44))
        dm_oym=$((1720 - dm_rmz*60))
        erase_rect $dm_oxm $dm_oym 44 56
        rmx[$mi]=-1
        rmz[$mi]=-1
      fi
    else
      dm_mx=${mx[$mi]}
      dm_mz=${mz[$mi]}
      if [ "$hud_dyn_full" -eq 1 ] || [ "$hud_radar_hit" -eq 1 ] || [ "$dm_mx" -ne "$dm_rmx" ] || [ "$dm_mz" -ne "$dm_rmz" ]; then
        if [ "$dm_rmx" -ge 0 ]; then
          dm_oxm=$((RADAR_X + dm_rmx*44))
          dm_oym=$((1720 - dm_rmz*60))
          erase_rect $dm_oxm $dm_oym 44 56
        fi
        draw_mime_blip $mi
        hud_redraws=$((hud_redraws + 1))
        rmx[$mi]=$dm_mx
        rmz[$mi]=$dm_mz
      else
        dm_cxm=$((RADAR_X + dm_mx*44))
        dm_cym=$((1720 - dm_mz*60))
        hud_keep_rect $dm_cxm $dm_cym 44 56
      fi
    fi
    mi=$((mi + 1))
  done
  # The player marker is a T record this device path drops on purpose
  # (rb_o_tdrop, counted): prev_px/prev_pz/prev_deg are still maintained
  # so a future marker can use the same change gate — and so the
  # minimap's "did anything move?" state is complete.
  rb_o_tdrop
}

# MIMEs carry their own type TEXTURE on the cube (texture-jpeg/png/octet/
# text — indices 11-14), so there are no name tags on the HUD: the radar
# shows a colour-coded blip, the cube shows the type's icon.
# the whole on-canvas dashboard: score line, radar, instructions
hud_static_dirty=1   # the radar base must be built before the first frame
hud_static_built=0   # 0 until the static layer's fills have been recorded
hud_dyn_full=1       # 1 = every dynamic element must be redrawn this frame
                     # (first frame / invalidate / no persistent layer)
hud_layer=0          # 1 while the persistent HUD layer is active
hud_redraws=0        # dynamic HUD elements redrawn (damage-tracking metric)
hud_static_builds=0  # static HUD rebuilds (once per level, not per frame)
g_hudstatic=0        # µs spent rebuilding the static HUD
g_huderase=0         # µs spent erasing the previous label plates
hud_digits_hit=0     # a moved label plate was erased over the digit strip
hud_radar_hit=0      # ... or over the radar, so that group redraws too
digits_dirty=1       # the score/hp/art/fps digits — redrawn only when they change
prev_score=""       # previous values for conditional erase+redraw
prev_hp=""
prev_art=""
prev_fps=""
prev_lic=""
prev_px=-1           # the player's previous radar cell (for the erase)
prev_pz=-1
prev_deg=-1          # the triangle's previous rotation (turning rotates in place)
rmx=(-1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1)   # mime radar cells already drawn (-1 = none)
rmz=(-1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1 -1)
# build the never-changing HUD parts (labels, separators, instructions,
# radar base cells) ONCE into hud_static; draw_hud_canvas() re-sends it
# every rendered frame with a leading "C" (the device clears its HUD
# layer first), so the per-frame bash cost is only the dynamic cells —
# no ghosting, and the device composites the layer as one textured quad
# per swap. The radar BASE (walls + treasure cells) never moves; only
# the player triangle and the MIMEs change per frame, so those are the
# dynamic part. hud_static is rebuilt (hud_static_dirty=1) only when a
# block is mined or a treasure claimed.
hud_build_static() {
  # the rebuild CLEARS the HUD layer (the leading C), so every dynamic
  # group must be repainted. The digit groups redraw only when their
  # value differs from prev_*, so reset those gates here — otherwise a
  # group whose value has not changed (ART = artifacts found, LIC =
  # licence: both stable for long stretches) is wiped by the clear and
  # never redrawn, and the numerals vanish from the display the moment a
  # rebuild happens (a move onto a new level, a claim). score/HP were
  # unaffected in practice only because they change often enough to
  # re-trigger their own gate.
  prev_score=""
  prev_hp=""
  prev_art=""
  prev_lic=""
  # digit grid: 32px per digit (8px×4), y=1840 — all positions computed once
  d_W=32
  d_Y=1840
  # score
  d_score_x=60;  d_score_dx=252
  # HP
  d_hp_x=400;  d_hp_dx=496;  d_hp_sx=$((d_hp_dx+2*d_W))
  # ART
  d_art_x=680;  d_art_dx=808;  d_art_sx=$((d_art_dx+2*d_W))
  # FPS labels and digit start positions (space = d_W/2 after each label)
  d_fps_x=$((d_art_dx+4*d_W+2*d_W))
  d_w_x=$((d_fps_x+4*d_W+d_W/2))
  d_w_dx=$((d_w_x+d_W/2+d_W/2))
  d_slash_x=$((d_w_dx+3*d_W+d_W/2))
  d_c_x=$((d_slash_x+d_W+d_W/2))
  d_c_dx=$((d_c_x+d_W/2+d_W/2))
  d_lic_x=$((d_c_dx+3*d_W+2*d_W+d_W/2))
  d_lic_dx=$((d_lic_x+3*d_W+d_W/2))
  # absolute x of every dynamic digit, resolved ONCE here instead of
  # re-derived per presented frame (draw_digits only issues the draws)
  d_s0=$d_score_dx; d_s1=$((d_score_dx+d_W)); d_s2=$((d_score_dx+2*d_W)); d_s3=$((d_score_dx+3*d_W))
  d_h0=$d_hp_dx;    d_h1=$((d_hp_dx+d_W))
  d_hs0=$d_hp_sx;   d_h2=$((d_hp_sx+d_W));   d_h3=$((d_hp_sx+2*d_W))
  d_a0=$d_art_dx;   d_a1=$((d_art_dx+d_W))
  d_as0=$d_art_sx;  d_a2=$((d_art_sx+d_W));  d_a3=$((d_art_sx+2*d_W))
  d_w0=$d_w_dx;     d_w1=$((d_w_dx+d_W));    d_w2=$((d_w_dx+2*d_W))
  d_c0=$d_c_dx;     d_c1=$((d_c_dx+d_W));    d_c2=$((d_c_dx+2*d_W))
  # damage boxes for the digit GROUPS (milli-NDC, full extents): a group
  # is erased as a whole before its new glyphs are drawn, so the box is
  # the group's ink span plus a small margin. A glyph spans 3 cells of
  # d_W/2 pitch, plus one cell of ink, so the box is (n-1)*d_W + 28 wide.
  d_g_cy=$((d_Y - 22))
  d_g_h=68
  d_sg_cx=$((d_s0 + 56));   d_sg_w=124   # 4 digits
  d_hg_cx=$((d_h0 + 72));   d_hg_w=156   # 5 chars: nn/nn
  d_ag_cx=$((d_a0 + 72));   d_ag_w=156   # 5 chars: nn/nn
  d_wg_cx=$((d_w0 + 40));   d_wg_w=92    # 3 digits
  d_cg_cx=$((d_c0 + 40));   d_cg_w=92    # 3 digits
  d_lg_cx=$((d_lic_dx + 8)); d_lg_w=28   # 1 digit
  # the whole digit strip's bbox, so a label plate erased over it can
  # force the digit groups to redraw (the erase takes their pixels too)
  d_strip_x0=$((d_score_x - 12))
  d_strip_x1=$((d_lic_dx + 40))
  d_strip_y0=$((d_Y - 56))
  d_strip_y1=$((d_Y + 12))
  # THE STATIC LAYER IS CACHED IN PRINCIPLE, but the live render paths clear
  # the target every frame: render_frame wipes the pixel surface, and the
  # blocks HUD layer is cleared on activation. Replaying an empty retained
  # layer left the static HUD (score/HP/ART labels, instructions, gun, radar
  # base) missing after frame 1. Draw the static HUD every frame so it is
  # present in the actual frame buffer that is presented or dumped.
  # (The old replay path is intentionally not used here.)
  # begin static-layer recording for the simple /dev/fb0 path: the blocks
  # path does not use this recording (draw_hud_canvas writes the layer
  # directly), but keep it so the settings-menu rebuild path stays correct.
  fb_hud_capture 1
  # draw static labels
  draw_text "SCORE" 5 $d_score_x $d_Y 8 11 0.95 0.85 0.30
  draw_text "HP" 2 $d_hp_x $d_Y 8 11 0.35 0.90 0.40
  draw_char 37 $d_hp_sx $d_Y 8 11 0.35 0.90 0.40
  draw_text "ART" 3 $d_art_x $d_Y 8 11 0.60 0.75 0.95
  draw_char 37 $d_art_sx $d_Y 8 11 0.60 0.75 0.95
  draw_text "FPS:" 4 $d_fps_x $d_Y 8 11 0.70 0.70 0.70
  draw_text "W" 1 $d_w_x $d_Y 8 11 0.55 0.95 0.95
  draw_text "/" 1 $d_slash_x $d_Y 8 11 0.70 0.70 0.70
  draw_text "A" 1 $d_c_x $d_Y 8 11 0.45 0.85 0.85
  draw_text "LIC" 3 $d_lic_x $d_Y 8 11 0.95 0.60 0.30
  # instructions (bottom centre)
  draw_text "WASD MOVE ARROWS TURN SPACE SHOOT" 33 538 100 7 10 0.85 0.85 0.85
  # radar base: walls + treasure cells (air stays dark; the player and
  # MIMEs are air cells, drawn dynamically over this base each frame).
  # The whole base is skipped when the minimap is OFF; the 50% mode
  # draws it at half alpha. Skipping the scan when
  # it is OFF matters now that this base is re-drawn every frame: the
  # double loop costs MAP_W*MAP_D get_cell calls even when every cell is
  # thrown away (MINIMAP_MODE=0 is the default).
  if [ "$MINIMAP_MODE" -ne 0 ]; then
  radar_a=1.0
  if [ "$MINIMAP_MODE" -eq 2 ]; then radar_a=0.5; fi
  dm_x=0
  while [ "$dm_x" -lt "$MAP_W" ]; do
    dm_z=0
    while [ "$dm_z" -lt "$MAP_D" ]; do
      # the maze lives on layer y=1 (corridors carved there; y=0 is the
      # solid dirt floor) — reading y=0 painted every cell as a wall
      get_cell $dm_x 1 $dm_z
      dm_draw=0
      if [ "$gv" -eq "$TREASURE" ]; then dm_r=0.20; dm_g=1.00; dm_b=0.45; dm_draw=1
      elif [ "$gv" -ne "$AIR" ]; then dm_r=0.42; dm_g=0.42; dm_b=0.47; dm_draw=1
      fi
      if [ "$dm_draw" -eq 1 ]; then
        if [ "$MINIMAP_MODE" -ne 0 ]; then
          dm_cxm=$((RADAR_X + dm_x*44))
          dm_cym=$((1720 - dm_z*60))
          fmt_ndc $dm_cxm
          dm_cxs=$fv
          fmt_ndc $dm_cym
          dm_cys=$fv
          draw_rect $dm_cxs $dm_cys $CELL_W $CELL_H $dm_r $dm_g $dm_b $radar_a
        fi
      fi
      dm_z=$((dm_z + 1))
    done
    dm_x=$((dm_x + 1))
  done
  fi
  # the viewmodel gun (static) and the sightings list (changes only
  # when mimes spawn/die — hud_static_dirty) join the base layer
  # the static base draws straight into the rows (no retained layer:
  # every frame re-clears and re-renders, so "write once" is just "draw
  # every frame" and there is nothing to erase or re-send)
  draw_gun
  # end the recording: from here the cached op list replays the layer
  fb_hud_capture 0
  hud_static_built=1
  hud_static_builds=$((hud_static_builds + 1))
}



# the score/hp/art/fps digit groups — erase + redraw only when a value
# changed (digits_dirty); the digits are small, so the per-frame cost is
# zero most frames
# cached digit state: the glyph CODES change only when a value does, so
# the per-frame cost is 21 draws and no division/modulo. prev_* are reset
# by hud_build_static (the C-clear wipes the digits) and force a recompute.
prev_fps=-1
prev_afps=-1
dg_s0=26; dg_s1=26; dg_s2=26; dg_s3=26
dg_h0=26; dg_h1=26; dg_h2=26; dg_h3=26
dg_a0=26; dg_a1=26; dg_a2=26; dg_a3=26
dg_w0=26; dg_w1=26; dg_w2=26
dg_c0=26; dg_c1=26; dg_c2=26
dg_lic=26
draw_digits() {
  # GROUPS REDRAW ON CHANGE. The persistent layer keeps an unchanged
  # group's glyphs, so each group below is erased + redrawn only when its
  # value changed (or on a full refresh), and merely re-marked for the
  # composite footprint otherwise. The 21 glyph codes are re-derived only
  # when their group is actually redrawn.
  # score digits (4 digits)
  dh_val=$((score))
  if [ "$hud_dyn_full" -eq 1 ] || [ "$hud_digits_hit" -eq 1 ] || [ "$dh_val" != "$prev_score" ]; then
    hud_redraws=$((hud_redraws + 1))
    erase_rect $d_sg_cx $d_g_cy $d_sg_w $d_g_h
    dg_s0=$((dh_val/1000%10+26))
    dg_s1=$((dh_val/100%10+26))
    dg_s2=$((dh_val/10%10+26))
    dg_s3=$((dh_val%10+26))
    prev_score=$dh_val
    draw_char $dg_s0 $d_s0 $d_Y 8 11 0.95 0.85 0.30
    draw_char $dg_s1 $d_s1 $d_Y 8 11 0.95 0.85 0.30
    draw_char $dg_s2 $d_s2 $d_Y 8 11 0.95 0.85 0.30
    draw_char $dg_s3 $d_s3 $d_Y 8 11 0.95 0.85 0.30
  else
    hud_keep_rect $d_sg_cx $d_g_cy $d_sg_w $d_g_h
  fi
  # HP digits (current / max, slash between)
  dh_val=$((hp*1000+maxhp))
  if [ "$hud_dyn_full" -eq 1 ] || [ "$hud_digits_hit" -eq 1 ] || [ "$dh_val" != "$prev_hp" ]; then
    hud_redraws=$((hud_redraws + 1))
    erase_rect $d_hg_cx $d_g_cy $d_hg_w $d_g_h
    dg_h0=$((hp/10+26))
    dg_h1=$((hp%10+26))
    dg_h2=$((maxhp/10+26))
    dg_h3=$((maxhp%10+26))
    prev_hp=$dh_val
    draw_char $dg_h0 $d_h0 $d_Y 8 11 0.35 0.90 0.40
    draw_char $dg_h1 $d_h1 $d_Y 8 11 0.35 0.90 0.40
    draw_char 37 $d_hs0 $d_Y 8 11 0.35 0.90 0.40
    draw_char $dg_h2 $d_h2 $d_Y 8 11 0.35 0.90 0.40
    draw_char $dg_h3 $d_h3 $d_Y 8 11 0.35 0.90 0.40
  else
    hud_keep_rect $d_hg_cx $d_g_cy $d_hg_w $d_g_h
  fi
  # ART digits (found / total, slash between)
  dh_val=$((found_count*1000+TREASURE_TOTAL))
  if [ "$hud_dyn_full" -eq 1 ] || [ "$hud_digits_hit" -eq 1 ] || [ "$dh_val" != "$prev_art" ]; then
    hud_redraws=$((hud_redraws + 1))
    erase_rect $d_ag_cx $d_g_cy $d_ag_w $d_g_h
    dg_a0=$((found_count/10+26))
    dg_a1=$((found_count%10+26))
    dg_a2=$((TREASURE_TOTAL/10+26))
    dg_a3=$((TREASURE_TOTAL%10+26))
    prev_art=$dh_val
    draw_char $dg_a0 $d_a0 $d_Y 8 11 0.60 0.75 0.95
    draw_char $dg_a1 $d_a1 $d_Y 8 11 0.60 0.75 0.95
    draw_char 37 $d_as0 $d_Y 8 11 0.60 0.75 0.95
    draw_char $dg_a2 $d_a2 $d_Y 8 11 0.60 0.75 0.95
    draw_char $dg_a3 $d_a3 $d_Y 8 11 0.60 0.75 0.95
  else
    hud_keep_rect $d_ag_cx $d_g_cy $d_ag_w $d_g_h
  fi
  # fps digits: Wnnn/Annn — wall-clock first, then active, bright white.
  # They are re-derived (and redrawn) only when the sampled value changes.
  if [ "$hud_dyn_full" -eq 1 ] || [ "$hud_digits_hit" -eq 1 ] || [ "$fps" != "$prev_fps" ]; then
    hud_redraws=$((hud_redraws + 1))
    erase_rect $d_wg_cx $d_g_cy $d_wg_w $d_g_h
    dg_w0=$((fps/100+26))
    dg_w1=$((fps/10%10+26))
    dg_w2=$((fps%10+26))
    prev_fps=$fps
    draw_char $dg_w0 $d_w0 $d_Y 8 11 0.95 0.95 0.95
    draw_char $dg_w1 $d_w1 $d_Y 8 11 0.95 0.95 0.95
    draw_char $dg_w2 $d_w2 $d_Y 8 11 0.95 0.95 0.95
  else
    hud_keep_rect $d_wg_cx $d_g_cy $d_wg_w $d_g_h
  fi
  if [ "$hud_dyn_full" -eq 1 ] || [ "$hud_digits_hit" -eq 1 ] || [ "$afps" != "$prev_afps" ]; then
    hud_redraws=$((hud_redraws + 1))
    erase_rect $d_cg_cx $d_g_cy $d_cg_w $d_g_h
    dg_c0=$((afps/100+26))
    dg_c1=$((afps/10%10+26))
    dg_c2=$((afps%10+26))
    prev_afps=$afps
    draw_char $dg_c0 $d_c0 $d_Y 8 11 0.95 0.95 0.95
    draw_char $dg_c1 $d_c1 $d_Y 8 11 0.95 0.95 0.95
    draw_char $dg_c2 $d_c2 $d_Y 8 11 0.95 0.95 0.95
  else
    hud_keep_rect $d_cg_cx $d_g_cy $d_cg_w $d_g_h
  fi
  # licence digit (right of LIC label — strikes remaining)
  if [ "$hud_dyn_full" -eq 1 ] || [ "$hud_digits_hit" -eq 1 ] || [ "$license" != "$prev_lic" ]; then
    hud_redraws=$((hud_redraws + 1))
    erase_rect $d_lg_cx $d_g_cy $d_lg_w $d_g_h
    dg_lic=$((license+26))
    prev_lic=$license
    draw_char $dg_lic $d_lic_dx $d_Y 8 11 0.95 0.60 0.30
  else
    hud_keep_rect $d_lg_cx $d_g_cy $d_lg_w $d_g_h
  fi
}

# ─── treasure name labels ───────────────────────────────────────────
# is treasure $1's label visible in the current view? Same frustum
# culling as the block renderer (radius / in-front / in-row), plus a
# line-of-sight check on the ray from the eye to the treasure: the
# standing eye (1.6) sees OVER the 1.5-tall y=1 walls, so only y=2
# blocks occlude; crouched (eye 0.75) the y=1 walls occlude too.
# is a 2D banner at world cell (bv_x, bv_z) visible? — the block
# renderer's frustum culling (radius / in-front / in-row) plus a
# line-of-sight check on the ray from the eye to the cell: the standing
# eye (1.6) sees OVER the 1.5-tall y=1 walls, so only y=2 blocks
# occlude; crouched (eye 0.75) the y=1 walls occlude too.
banner_visible() { bv_x=$1; bv_z=$2
  bv=0
  bv_ddx=$((bv_x - dpx))
  bv_ddz=$((bv_z - dpz))
  abs $bv_ddx
  bv_adx=$av
  abs $bv_ddz
  bv_adz=$av
  if [ "$bv_adx" -gt "$VIEW_R" ]; then return 0; fi
  if [ "$bv_adz" -gt "$VIEW_R" ]; then return 0; fi
  # same continuous frustum as try_draw: the discrete dyaw axis flips
  # at the 45° midpoint of a turn and would pop the banner a half-turn
  # early — cull with the interpolated dpyw_ms instead
  bv_ddx_ms=$((bv_x * 1000 - dpcx_ms))
  bv_ddz_ms=$((bv_z * 1000 - dpcz_ms))
  bv_deg=$((dpyw_ms / 1000))
  bv_cs=${SCOS[$bv_deg]}
  bv_sn=${SSIN[$bv_deg]}
  bv_w=$(( (bv_ddx_ms * bv_sn - bv_ddz_ms * bv_cs) / 1000 ))
  if [ "$bv_w" -le 0 ]; then return 0; fi
  bv_rx=$(( (bv_ddx_ms * bv_cs + bv_ddz_ms * bv_sn) / 1000 ))
  if [ "$bv_rx" -lt 0 ]; then bv_arx=$((0 - bv_rx)); else bv_arx=$bv_rx; fi
  bv_fov=$(( bv_w * 3 + 1000 ))
  if [ "$bv_arx" -gt "$bv_fov" ]; then return 0; fi
  # line of sight: step the ray toward the cell (dominant axis)
  bv_n=$bv_adx
  if [ "$bv_adz" -gt "$bv_n" ]; then bv_n=$bv_adz; fi
  bv_k=1
  while [ "$bv_k" -lt "$bv_n" ]; do
    bv_ix=$(( dpx + bv_ddx * bv_k / bv_n ))
    bv_iz=$(( dpz + bv_ddz * bv_k / bv_n ))
    if [ "$bv_ix" -ne "$dpx" ] || [ "$bv_iz" -ne "$dpz" ]; then
      get_cell $bv_ix 2 $bv_iz
      if [ "$gv" -ne "$AIR" ]; then return 0; fi
      if [ "$crouched" -eq 1 ]; then
        get_cell $bv_ix 1 $bv_iz
        if [ "$gv" -ne "$AIR" ]; then return 0; fi
      fi
    fi
    bv_k=$((bv_k + 1))
  done
  bv=1
  return 0
}

# treasure label visibility: the cell must still hold the treasure
treasure_label_visible() { tv_t=$1
  tlv=0
  tv_x=${tpx[$tv_t]}
  tv_z=${tpz[$tv_t]}
  get_cell $tv_x 1 $tv_z
  if [ "$gv" -ne "$TREASURE" ]; then return 0; fi
  banner_visible $tv_x $tv_z
  tlv=$bv
  return 0
}

# project treasure $1's label onto the screen — the vertex shader's
# exact perspective (uCamYaw rotation via SCOS/SSIN, 0.45 focal scale,
# uCamShift screen shift). Outputs pndc_x_ms/pndc_y_ms (centre) and
# pndc_w_ms/pndc_h_ms (size), all milli-NDC; pndc_x_ms = -1 = hidden.
# project a 2D banner centred over world cell (pb_x, pb_z) — the
# vertex shader's exact perspective (uCamYaw rotation via SCOS/SSIN,
# 0.45 focal scale, uCamShift screen shift). pb_lw = the banner's world
# width (milli); pb_wpx×pb_hpx describe the inset TEXT box only (the
# blitted texture is the whole label plate). Outputs pndc_x_ms/pndc_y_ms
# (centre) and pndc_w_ms/pndc_h_ms (size), all milli-NDC; pndc_x_ms =
# -1 = hidden.
# SHARED, TWO CALLERS: the treasure nameplates (project_label) and the
# mime nameplates (draw_mime_labels). The sixth argument is opt-in and
# empty for the treasure caller, which therefore keeps the HEAD geometry
# (see the note at the maths below) byte for byte — the corrected geometry
# is a mime-nameplate fix and re-rendering the treasure plates with it is
# a separate, unmeasured change.
project_banner() { pb_x=$1; pb_z=$2; pb_wpx=$3; pb_hpx=$4; pb_lw=$5; pb_fix=$6
  pndc_x_ms=-1
  pj_dx=$(( pb_x * 1000 - dpcx_ms ))
  pj_dz=$(( pb_z * 1000 - dpcz_ms ))
  if [ "$crouched" -eq 1 ]; then pj_eye=750; else pj_eye=1600; fi
  pj_dy=$(( 1650 - pj_eye ))
  pj_deg=$(( dpyw_ms / 1000 ))
  pj_c=${SCOS[$pj_deg]}
  pj_s=${SSIN[$pj_deg]}
  pj_rx=$(( (pj_dx * pj_c + pj_dz * pj_s) / 1000 ))
  pj_rz=$(( (pj_dz * pj_c - pj_dx * pj_s) / 1000 ))
  pj_w=$(( 0 - pj_rz ))
  if [ "$pj_w" -lt 200 ]; then return 1; fi
  if [ "$pb_fix" = "fix" ]; then
    # pj_rx/pj_dy/pj_w are already milli-cells and the shader's 0.45
    # focal maps a milli-cell to milli-NDC directly, so the size is
    # 450*pb_lw/pj_w milli-NDC and the centre is 1000 (the fmt_ndc
    # milli-NDC space is 0..2000 with 1000 = screen centre). The HEAD
    # (pj_w * 1000) divided by 1000 again and dropped the 1000 offset,
    # shrinking every banner into the 4×4 clamp at the bottom-left
    # corner — which is why the mime nameplate was a 2-px corner sliver
    # and illegible at every quad size.
    pndc_x_ms=$(( 1000 + pj_rx * 450 / pj_w + cam_shift_ms ))
    pndc_y_ms=$(( 1000 + pj_dy * 450 / pj_w ))
    pndc_w_ms=$(( 450 * pb_lw / pj_w ))
    # rb_o_image blits the WHOLE label texture, and the label plate is
    # square (labels: gen_label_tex paints LABEL_W×LABEL_W
    # pixels with the glyphs inset at pb_wpx×pb_hpx), so the quad follows
    # the plate's aspect. Deriving the height from the inset text box
    # squashed a 64×64 plate into a 5:1 sliver.
    pj_lh=$pb_lw
    pndc_h_ms=$(( 450 * pj_lh / pj_w ))
  else
    # HEAD, unchanged, for the treasure nameplates: a cross-state frame
    # diff must be able to say their pixels are identical to the
    # pre-change build, and this is the only way to say it.
    pndc_x_ms=$(( pj_rx * 450 / (pj_w * 1000) + cam_shift_ms ))
    pndc_y_ms=$(( pj_dy * 450 / (pj_w * 1000) ))
    pndc_w_ms=$(( 450 * pb_lw / (pj_w * 1000) ))
    pj_lh=$(( pb_lw * pb_hpx / pb_wpx ))
    pndc_h_ms=$(( 450 * pj_lh / (pj_w * 1000) ))
  fi
  if [ "$pndc_w_ms" -lt 4 ]; then pndc_w_ms=4; fi
  if [ "$pndc_h_ms" -lt 4 ]; then pndc_h_ms=4; fi
  if [ "$pndc_x_ms" -lt 0 ]; then pndc_x_ms=0; fi
  if [ "$pndc_x_ms" -gt 2000 ]; then pndc_x_ms=2000; fi
  if [ "$pndc_y_ms" -lt 0 ]; then pndc_y_ms=0; fi
  if [ "$pndc_y_ms" -gt 2000 ]; then pndc_y_ms=2000; fi
  return 0
}

# the treasure label projection — 1.4× the block's width, floating above
project_label() { pj_t=$1
  pj_x=${tpx[$pj_t]}
  pj_z=${tpz[$pj_t]}
  pj_hpx=${tl_hpx[$pj_t]}
  pj_wpx=${tl_wpx[$pj_t]}
  project_banner $pj_x $pj_z $pj_wpx $pj_hpx 1400
}

# a label erase punches a hole through the persistent HUD layer, which
# also contains the static radar base — redraw the radar cells (and any
# mime blips) under a milli-NDC rect so no ghosts remain
restore_under() { ru_cx=$1; ru_cy=$2; ru_w=$3; ru_h=$4
  # nothing to restore when the minimap is off: the radar base was
  # never drawn, so redrawing cells would paint a partial 2D map
  if [ "$MINIMAP_MODE" -eq 0 ]; then return 0; fi
  ru_rx=$(( ru_cx - ru_w / 2 - 30 ))
  ru_rx2=$(( ru_cx + ru_w / 2 + 30 ))
  ru_ry=$(( ru_cy - ru_h / 2 - 30 ))
  ru_ry2=$(( ru_cy + ru_h / 2 + 30 ))
  ru_gx=$(( (ru_rx - RADAR_X) / 44 ))
  if [ "$ru_gx" -lt 0 ]; then ru_gx=0; fi
  ru_gx2=$(( (ru_rx2 - RADAR_X) / 44 ))
  if [ "$ru_gx2" -ge "$MAP_W" ]; then ru_gx2=$((MAP_W - 1)); fi
  while [ "$ru_gx" -le "$ru_gx2" ]; do
    ru_gz=$(( (1720 - ru_ry2) / 60 ))
    if [ "$ru_gz" -lt 0 ]; then ru_gz=0; fi
    ru_gz2=$(( (1720 - ru_ry) / 60 ))
    if [ "$ru_gz2" -ge "$MAP_D" ]; then ru_gz2=$((MAP_D - 1)); fi
    while [ "$ru_gz" -le "$ru_gz2" ]; do
      draw_radar_cell $ru_gx $ru_gz
      ru_gz=$((ru_gz + 1))
    done
    ru_gx=$((ru_gx + 1))
  done
  ru_m=0
  while [ "$ru_m" -lt "$mime_count" ]; do
    ru_mx=${mx[$ru_m]}
    ru_mz=${mz[$ru_m]}
    ru_mcx=$(( RADAR_X + ru_mx * 44 ))
    ru_mcy=$(( 1720 - ru_mz * 60 ))
    if [ "$ru_mcx" -ge "$ru_rx" ] && [ "$ru_mcx" -le "$ru_rx2" ] && [ "$ru_mcy" -ge "$ru_ry" ] && [ "$ru_mcy" -le "$ru_ry2" ]; then
      draw_mime_blip $ru_m
    fi
    ru_m=$((ru_m + 1))
  done
}

# erase the label plates drawn last time. The persistent dynamic layer
# keeps them, so a camera move (dtl_moved) must take them out BEFORE the
# other dynamic elements are redrawn: a plate painted over the digits or
# the radar must not be erased after those have already been drawn.
# A plate rect that overlaps the digit strip or the radar also forces
# that group to redraw (the erase removes what the plate covered), which
# is the only reason a "changed" label costs digit/blip work.
hud_digits_hit=0
hud_radar_hit=0
hud_erase_labels() {
  hud_digits_hit=0
  hud_radar_hit=0
  he_rx0=$((RADAR_X - 28))
  he_rx1=$((RADAR_X + MAP_W*44 + 28))
  he_ry0=$((1720 - MAP_D*60 - 28))
  he_ry1=1748
  he_t=0
  while [ "$he_t" -lt "$TREASURE_TOTAL" ]; do
    he_lx=${ltlx[$he_t]}
    if [ "$he_lx" -ge 0 ]; then
      he_ly=${ltly[$he_t]}
      he_w=${ltlw[$he_t]}
      he_h=${ltlh[$he_t]}
      erase_rect $he_lx $he_ly $he_w $he_h
      # does the erased plate reach the digit strip / the radar?
      he_x0=$((he_lx - he_w/2))
      he_x1=$((he_lx + he_w/2))
      he_y0=$((he_ly - he_h/2))
      he_y1=$((he_ly + he_h/2))
      if [ "$he_x0" -lt "$d_strip_x1" ] && [ "$he_x1" -gt "$d_strip_x0" ] && [ "$he_y0" -lt "$d_strip_y1" ] && [ "$he_y1" -gt "$d_strip_y0" ]; then
        hud_digits_hit=1
      fi
      if [ "$he_x0" -lt "$he_rx1" ] && [ "$he_x1" -gt "$he_rx0" ] && [ "$he_y0" -lt "$he_ry1" ] && [ "$he_y1" -gt "$he_ry0" ]; then
        hud_radar_hit=1
      fi
      ltlx[$he_t]=-1
    fi
    he_t=$((he_t + 1))
  done
}

# draw every visible treasure's name label on the HUD layer. Runs when the
# 3D view changed (dtl_moved) — the old plates were already erased by
# hud_erase_labels — and does NOTHING when the camera is unchanged: the
# persistent layer still carries the plates, so they are only re-marked
# for this frame's composite footprint.
# Cached camera pose for the label change gate. NUMERIC compares (not a
# per-frame "${a}_${b}_${c}_${d}" string build, which allocated every
# presented frame). dtl_n = the number of labels drawn last projection.
dtl_ok=0
dtl_pcx=0
dtl_pcz=0
dtl_pyw=0
dtl_pcr=0
dtl_n=0
dtl_moved=0
draw_treasure_labels() {
  if [ "$dtl_moved" -eq 0 ]; then
    # Camera unchanged: keep the plates in this frame's footprint (no
    # ray-cast, no projection, no re-blit).
    dtl_t=0
    while [ "$dtl_t" -lt "$TREASURE_TOTAL" ]; do
      dtl_lx=${ltlx[$dtl_t]}
      if [ "$dtl_lx" -ge 0 ] 2>/dev/null; then
        dtl_ly=${ltly[$dtl_t]}
        dtl_w=${ltlw[$dtl_t]}
        dtl_h=${ltlh[$dtl_t]}
        hud_keep_rect $dtl_lx $dtl_ly $dtl_w $dtl_h
      fi
      dtl_t=$((dtl_t + 1))
    done
    return 0
  fi
  dtl_ok=1
  dtl_pcx=$dpcx_ms
  dtl_pcz=$dpcz_ms
  dtl_pyw=$dpyw_ms
  dtl_pcr=$crouched
  dtl_n=0
  dtl_t=0
  while [ "$dtl_t" -lt "$TREASURE_TOTAL" ]; do
    ltlx[$dtl_t]=-1
    treasure_label_visible $dtl_t
    if [ "$tlv" -eq 1 ]; then
      project_label $dtl_t
      if [ "$pndc_x_ms" -ge 0 ]; then
        fmt_ndc $pndc_x_ms
        dtl_cx=$fv
        fmt_ndc $pndc_y_ms
        dtl_cy=$fv
        fmt_pos $pndc_w_ms
        dtl_w=$fv
        fmt_pos $pndc_h_ms
        dtl_h=$fv
        dtl_idx=$((LABEL_TEX0 + dtl_t))
        rb_o_image $dtl_cx $dtl_cy $dtl_w $dtl_h $dtl_idx
        hud_redraws=$((hud_redraws + 1))

        ltlx[$dtl_t]=$pndc_x_ms
        ltly[$dtl_t]=$pndc_y_ms
        ltlw[$dtl_t]=$pndc_w_ms
        ltlh[$dtl_t]=$pndc_h_ms
        dtl_n=$((dtl_n + 1))
      fi
    fi
    dtl_t=$((dtl_t + 1))
  done
}

# the muzzle flash is a TRANSIENT on-top effect (drawn over the HUD
# while the muzzle is lit, gone when it expires): two rects, named so
# the device backend can route them to its transient flash layer
# (which clears every swap) instead of the persistent HUD layer.
draw_flash() {
  # TRANSIENT flash payload: two R records routed to the separate
  # flash layer (cleared every swap) rather than the persistent HUD layer.
  if [ "$muzzle" -le 0 ]; then return 0; fi
  fb_overlay_flash "0.580 -0.11 0.44 0.44 30 1.0 0.82 0.2 0.45
0.575 -0.11 0.10 0.10 75 1.0 1.0 0.9 1.0
"
}


draw_hud_canvas() {
  # THE HUD IS BUILT IN THE DEVICE'S PERSISTENT LAYERS (fb_hud_layer).
  # The static part (labels, instructions, radar base, gun) is captured
  # ONCE per level into O_static and only rebuilt when hud_static_dirty;
  # the dynamic part (radar blips, digits, label plates) lives in a
  # second layer that SURVIVES between presents, so each element is
  # erased + redrawn only when it changed and merely re-marked (fb_hud_keep)
  # when it did not. Per-frame HUD work therefore scales with the CHANGED
  # area instead of the whole canvas — the old rule repainted the entire
  # dynamic HUD on every presented frame.
  #
  # A static rebuild means the level/resolution/textures changed, so the
  # dynamic layer is invalidated too (no blip or plate from the old
  # screen may survive) and every group redraws this frame.
  #
  # FRAME-PACING FALLBACK: nothing here must ever draw a partial HUD. A
  # frame that is not ready simply leaves the layer untouched, and
  # fb_present composites the previous COMPLETE HUD set.
  #
  # Without the layer (a real /dev/fb0, or no overlay memory) the world
  # must land FIRST and the HUD is drawn straight onto the surface; that
  # path has no persistence, so it keeps the full-redraw rule
  # (hud_dyn_full=1).
  if [ "$hud_static_dirty" -eq 1 ]; then
    fb_hud_invalidate
  fi
  hud_layer=0
  if [ "$RBD_BLOCKS" -eq 1 ]; then
    if fb_hud_layer 1; then
      hud_layer=1
    fi
  fi
  if [ "$hud_layer" -eq 0 ]; then
    fb_world_collect
    hud_dyn_full=1
  fi
  gspan "hudb"
  if [ "$hud_layer" -eq 1 ] && [ "$hud_static_built" -eq 1 ] && [ "$hud_static_dirty" -eq 0 ]; then
    # Static HUD already captured in the persistent O_static layer: skip
    # the expensive shell-side rebuild (map scan + text/glyph draws).
    :
  else
    gtick
    hb_t0=$g_now
    hud_build_static
    gtick
    g_hudstatic=$((g_hudstatic + g_now - hb_t0))
    hud_static_dirty=0
    hud_dyn_full=1
  fi
  gspan "hudb"
  # Did the camera (and therefore every projected label) move? The label
  # plates are part of the dynamic layer, so they are erased/re-projected
  # only when something they depend on changed.
  dtl_moved=0
  if [ "$hud_dyn_full" -eq 1 ] || [ "$dtl_ok" -eq 0 ] || [ "$dpcx_ms" -ne "$dtl_pcx" ] || [ "$dpcz_ms" -ne "$dtl_pcz" ] || [ "$dpyw_ms" -ne "$dtl_pyw" ] || [ "$crouched" -ne "$dtl_pcr" ]; then
    dtl_moved=1
  fi
  # Erase the old plates FIRST: they were painted over the digits and the
  # radar, and those groups are redrawn (or kept) below. A plate rect that
  # overlaps either group sets hud_digits_hit / hud_radar_hit so the erase
  # cannot leave a hole in an otherwise unchanged group.
  hud_digits_hit=0
  hud_radar_hit=0
  if [ "$dtl_moved" -eq 1 ]; then
    gtick
    he_t0=$g_now
    hud_erase_labels
    gtick
    g_huderase=$((g_huderase + g_now - he_t0))
  fi
  gspan "hudb"
  draw_minimap
  draw_flash
  draw_digits
  digits_dirty=0
  draw_treasure_labels
  labels_dirty=0
  hud_dyn_full=0
  if [ "$hud_layer" -eq 1 ]; then
    fb_hud_layer 0
  fi
}



print_map_once() {
  # This is called exactly once per game invocation, after start_level.
  # Do not use a persistent /tmp sentinel: it suppresses the map on every
  # later run in the same shell/session, making a healthy game look silent.
  echo ""
  echo "MIMEcroft  artifacts $found_count/$TREASURE_TOTAL  hp $hp/$maxhp  score $score  mimes $mime_count  licence $license"
  po_z=0
  while [ "$po_z" -lt "$MAP_D" ]; do
    po_line=""
    po_x=0
    while [ "$po_x" -lt "$MAP_W" ]; do
      if [ "$po_x" -eq "$px" ] && [ "$po_z" -eq "$pz" ]; then
        po_ch="@"
      else
        get_cell $po_x 1 $po_z
        if [ "$gv" -eq "$AIR" ]; then po_ch="."
        elif [ "$gv" -eq "$TREASURE" ]; then po_ch="?"
        else po_ch="#"
        fi
      fi
      po_line="$po_line$po_ch"
      po_x=$((po_x + 1))
    done
    echo "  $po_line"
    po_z=$((po_z + 1))
  done
  echo ""
}

# ─── Main ───────────────────────────────────────────────────────────
# ─── frame stats ────────────────────────────────────────────────────
# a cheap µs clock: EPOCHREALTIME (host bash / real-bash wasm) with a
# `date +%s%N` fallback (the transpiled shell returns Date.now()*1e6 —
# fine for relative deltas). g_now = integer microseconds.
gtick() {
  g_now=$EPOCHREALTIME
  # the transpiled shell returns Date.now()*1000 (integer µs, no dot) —
  # only host bash / the real-bash wasm carry the "secs.micros" form
  case $g_now in
    *.*) g_now=${g_now%.*}${g_now#*.} ;;
  esac
  if [ "$g_now" = "" ]; then
    g_now=$(date +%s%N 2>/dev/null)
    if [ "$g_now" != "" ]; then g_now=$(( g_now / 1000 )); fi
  fi
  if [ "$g_now" = "" ]; then g_now=0; fi
}

# per-phase accumulators (µs) — what holds the frame rate back, by how
# much: input / anim / display / mimes / render (whole phase) / hudb
# (static HUD rebuild) / hud (per-frame HUD draw) / swap / sleepa
# (pacing sleep during an action glide) / sleepi (idle pacing). The
# targeted packs (gtick deltas, not gspans) split render's internals:
# g_scene = the CPU floor/ceiling + 768-cell cull + grass payload build,
# g_rf = the whole render_frame (scene + the GL writes), so
# gl-render = g_rf − g_scene. g_setup = start_level (maze gen + treasures
# + the static/base) wherever it runs (initial level + transitions).
g_in=0
g_anim=0
g_disp=0
g_mime=0
g_render=0
g_hudb=0
g_hud=0
g_swap=0
g_sleep=0
g_sleepa=0
g_sleepi=0
g_scene=0
g_rf=0
g_setup=0

# accumulate the µs since the last gspan into a named bucket
gspan() {
  gs_name=$1
  gtick
  gs_d=$(( g_now - g_last ))
  if [ "$gs_name" = "input" ]; then g_in=$(( g_in + gs_d )); fi
  if [ "$gs_name" = "anim" ]; then g_anim=$(( g_anim + gs_d )); fi
  if [ "$gs_name" = "disp" ]; then g_disp=$(( g_disp + gs_d )); fi
  if [ "$gs_name" = "mime" ]; then g_mime=$(( g_mime + gs_d )); fi
  if [ "$gs_name" = "render" ]; then g_render=$(( g_render + gs_d )); fi
  if [ "$gs_name" = "hudb" ]; then g_hudb=$(( g_hudb + gs_d )); fi
  if [ "$gs_name" = "hud" ]; then g_hud=$(( g_hud + gs_d )); fi
  if [ "$gs_name" = "swap" ]; then g_swap=$(( g_swap + gs_d )); fi
  if [ "$gs_name" = "sleepa" ]; then g_sleepa=$(( g_sleepa + gs_d )); fi
  if [ "$gs_name" = "sleepi" ]; then g_sleepi=$(( g_sleepi + gs_d )); fi
  if [ "$gs_name" = "sleep" ]; then g_sleep=$(( g_sleep + gs_d )); fi
  g_last=$g_now
}

# ─── pre-game settings menu (browser only — the headless device has
#     no real keys and the tests drive the game directly) ────────────
# The device captures keys only while the canvas is visible and a swap
# happened < 2s ago, so the menu shows the canvas (first swap) and keeps
# swapping. W/S select · A/D change · SPACE start · Q quit.

# set_display_size — the DISPLAY row resolved onto the simple framebuffer
# the way the browser resolves it onto its canvas. The presets are the
# WebGL build's own numbers (568x320 … 2560x1440), so one row setting
# means the same surface on both paths; AUTO/FULL mean "the node's
# geometry", because there is no window to ask (see the geometry block
# at the top of the file: $FB0_GEOM / --view WxH / the 320x240 default).
# disp_w/disp_h are the truth every pixel-space effect reads, and
# rb_resize moves the rasterizer's rows with them, so a menu change
# re-shapes the actual frame instead of relabelling it.
set_display_size() {
  if [ "$fbd_w" -gt 0 ]; then
    disp_w=$fbd_w
    disp_h=$fbd_h
  elif [ "$fbv_w" -gt 0 ]; then
    disp_w=$fbv_w
    disp_h=$fbv_h
  elif [ "$disp_size" -eq 0 ]; then
    disp_w=568
    disp_h=320
  elif [ "$disp_size" -eq 1 ]; then
    disp_w=854
    disp_h=480
  elif [ "$disp_size" -eq 2 ]; then
    disp_w=800
    disp_h=600
  elif [ "$disp_size" -eq 3 ]; then
    disp_w=1280
    disp_h=720
  elif [ "$disp_size" -eq 4 ]; then
    disp_w=1920
    disp_h=1080
  elif [ "$disp_size" -eq 5 ]; then
    disp_w=2560
    disp_h=1440
  else
    disp_w=320
    disp_h=240
  fi
  # THE WINDOW REQUEST STAYS AT THE REQUESTED SIZE: FB_WIN_W/FB_WIN_H
  # carry the pre-cap numbers, used by rb_open's fb_open call, so the
  # fbwin window is opened at the requested size while the surface
  # (RFBW/RFBH, capped by rb_resize) is min(requested, cap).
  FB_WIN_W=$disp_w
  FB_WIN_H=$disp_h
  rb_resize $disp_w $disp_h
  rb_frag_view $disp_w $disp_h
  # With the opt-in render-scale cap the display follows the capped
  # surface: the HUD is laid out in the surface's coordinate space.
  if [ "$cmax_w" -gt 0 ] || [ "$cmax_h" -gt 0 ]; then
    disp_w=$RFBW
    disp_h=$RFBH
  fi
}

# win_resize W H — THE USER RESIZED THE WINDOW, so the display follows it.
#
# fbwin queues "resize WxH" when the window manager changes the window's
# client area (a dragged edge or corner, maximise, a tiling pass) and the game
# reads it with fb_window_msg once per frame. Adopting the size means the
# frame is drawn AT the window's size and shown 1:1 — a bigger window is a
# higher resolution, not a stretched small one. The other direction, the
# DISPLAY row above, resizes the WINDOW instead, so the two always converge on
# one size.
#
# rb_resize is the very call the menu's DISPLAY row makes: RFBW/RFBH (the
# rasterizer's row bounds, the presented frame, the PPM header) move with it
# and the surface is re-opened at the new size, so the next frame is drawn
# into it. The HUD's static layer was laid out for the old canvas, hence the
# dirty flag. disp_w/disp_h are the numbers the WINDOW reported; rb_resize
# clamps at 8..4096 and $fb_maxh, and a window manager does not make a window
# bigger than the screen, so that clamp cannot bite in practice.
win_resize() {
  wrw=$1
  wrh=$2
  if [ "$wrw" -lt 8 ] || [ "$wrh" -lt 8 ]; then return 0; fi
  # THE WINDOW REQUEST STAYS AT THE WINDOW'S SIZE (the requested/window
  # size); the surface (RFBW/RFBH) is capped by rb_resize to
  # min(requested, cap).
  FB_WIN_W=$wrw
  FB_WIN_H=$wrh
  rb_resize $wrw $wrh
  # rb_resize clamps; keep disp_w/disp_h consistent with the actual surface.
  disp_w=$RFBW
  disp_h=$RFBH
  hud_static_dirty=1
  dirty=1
  echo "  fb0: window resized — display ${disp_w}x${disp_h}"
}

settings_inc() {
  if [ "$sm_sel" -eq 0 ]; then
    # no limit — the camera may shift arbitrarily far, even negative
    cam_shift_ms=$((cam_shift_ms + 50))
  fi
  if [ "$sm_sel" -eq 1 ]; then
    if [ "$tex_size" -eq 1 ]; then tex_size=2
    elif [ "$tex_size" -eq 2 ]; then tex_size=4
    elif [ "$tex_size" -eq 4 ]; then tex_size=8
    elif [ "$tex_size" -eq 8 ]; then tex_size=16
    elif [ "$tex_size" -eq 16 ]; then tex_size=32
    elif [ "$tex_size" -eq 32 ]; then tex_size=64
    else tex_size=1
    fi
  fi
  if [ "$sm_sel" -eq 2 ]; then
    sm_nv=$((tex_seed + 1000))
    if [ "$sm_nv" -le 99999999 ]; then tex_seed=$sm_nv; fi
  fi
  if [ "$sm_sel" -eq 3 ]; then
    CRT_ON=1
  fi
  if [ "$sm_sel" -eq 4 ]; then
    CORRUPT_ON=1
  fi
  if [ "$sm_sel" -eq 5 ]; then
    # speed ladder: |n| = frames per step (lower = faster), sign =
    # direction (positive = hunt, negative = flee, 0 = frozen). The
    # RIGHT arrow / d INCREASES the value — the same direction as the
    # other menu items (camera shift, texture size, seed, toggles):
    # 30 (slowest hunt) → 1 (fastest hunt) → 0 (frozen) → −1..−30
    # (fleeing, faster). Wrap: 30 → −30.
    if [ "$mime_speed" -eq -30 ]; then mime_speed=-15
    elif [ "$mime_speed" -eq -15 ]; then mime_speed=-10
    elif [ "$mime_speed" -eq -10 ]; then mime_speed=-6
    elif [ "$mime_speed" -eq -6 ]; then mime_speed=-4
    elif [ "$mime_speed" -eq -4 ]; then mime_speed=-2
    elif [ "$mime_speed" -eq -2 ]; then mime_speed=-1
    elif [ "$mime_speed" -eq -1 ]; then mime_speed=0
    elif [ "$mime_speed" -eq 0 ]; then mime_speed=1
    elif [ "$mime_speed" -eq 1 ]; then mime_speed=2
    elif [ "$mime_speed" -eq 2 ]; then mime_speed=4
    elif [ "$mime_speed" -eq 4 ]; then mime_speed=6
    elif [ "$mime_speed" -eq 6 ]; then mime_speed=10
    elif [ "$mime_speed" -eq 10 ]; then mime_speed=15
    elif [ "$mime_speed" -eq 15 ]; then mime_speed=30
    else mime_speed=-30
    fi
  fi
  if [ "$sm_sel" -eq 6 ]; then
    SOUND_MODE=bash
    # warm the sound cache right away — the user wants the first play
    # instant, not after the menu closes (main's check already passed)
    if [ "$precache_done" -eq 0 ]; then
      precache_done=1
      precache_sounds &
    fi
  fi
  if [ "$sm_sel" -eq 7 ]; then
    # minimap: OFF -> ON -> 50% -> OFF (the right arrow increases)
    if [ "$MINIMAP_MODE" -eq 0 ]; then MINIMAP_MODE=1
    elif [ "$MINIMAP_MODE" -eq 1 ]; then MINIMAP_MODE=2
    else MINIMAP_MODE=0
    fi
  fi
  if [ "$sm_sel" -eq 8 ]; then
    # game speed ladder: 100 → 50 → 20 → 10 → 5 → 2 → 1 → back to 100
    # (the right arrow increases — 100 = normal, lower = slower)
    if [ "$game_speed" -eq 100 ]; then game_speed=50
    elif [ "$game_speed" -eq 50 ]; then game_speed=20
    elif [ "$game_speed" -eq 20 ]; then game_speed=10
    elif [ "$game_speed" -eq 10 ]; then game_speed=5
    elif [ "$game_speed" -eq 5 ]; then game_speed=2
    elif [ "$game_speed" -eq 2 ]; then game_speed=1
    else game_speed=100
    fi
  fi
  if [ "$sm_sel" -eq 9 ]; then
    # vsync (the right arrow increases → ON): the swap's requestAnimationFrame
    # presents at the display refresh either way, so the toggle only flips
    # the settings row — the frame pacing is the same 10ms budget + rAF
    vsync=1
  fi
  if [ "$sm_sel" -eq 10 ]; then
    # display size ladder (the right arrow increases the resolution)
    if [ "$disp_size" -lt 7 ]; then disp_size=$((disp_size + 1)); else disp_size=0; fi
  fi
  if [ "$sm_sel" -eq 11 ]; then
    # difficulty ladder: 0 -> 1 -> 2 -> 3 -> 5 -> 0 (no 4 option)
    if [ "$difficulty" -eq 0 ]; then difficulty=1
    elif [ "$difficulty" -eq 1 ]; then difficulty=2
    elif [ "$difficulty" -eq 2 ]; then difficulty=3
    elif [ "$difficulty" -eq 3 ]; then difficulty=5
    else difficulty=0
    fi
  fi
}

settings_dec() {
  if [ "$sm_sel" -eq 0 ]; then
    cam_shift_ms=$((cam_shift_ms - 50))
  fi
  if [ "$sm_sel" -eq 1 ]; then
    if [ "$tex_size" -eq 64 ]; then tex_size=32
    elif [ "$tex_size" -eq 32 ]; then tex_size=16
    elif [ "$tex_size" -eq 16 ]; then tex_size=8
    elif [ "$tex_size" -eq 8 ]; then tex_size=4
    elif [ "$tex_size" -eq 4 ]; then tex_size=2
    elif [ "$tex_size" -eq 2 ]; then tex_size=1
    else tex_size=64
    fi
  fi
  if [ "$sm_sel" -eq 2 ]; then
    sm_nv=$((tex_seed - 1000))
    if [ "$sm_nv" -ge 1 ]; then tex_seed=$sm_nv; fi
  fi
  if [ "$sm_sel" -eq 3 ]; then
    CRT_ON=0
  fi
  if [ "$sm_sel" -eq 4 ]; then
    CORRUPT_ON=0
  fi
  if [ "$sm_sel" -eq 5 ]; then
    # the ladder, reversed: the LEFT arrow / a DECREASES the value
    # (−30 fastest flee → −1 slowest flee → 0 frozen → 1 fastest hunt
    # → 30 slowest hunt). Wrap: −30 → 30.
    if [ "$mime_speed" -eq 30 ]; then mime_speed=15
    elif [ "$mime_speed" -eq 15 ]; then mime_speed=10
    elif [ "$mime_speed" -eq 10 ]; then mime_speed=6
    elif [ "$mime_speed" -eq 6 ]; then mime_speed=4
    elif [ "$mime_speed" -eq 4 ]; then mime_speed=2
    elif [ "$mime_speed" -eq 2 ]; then mime_speed=1
    elif [ "$mime_speed" -eq 1 ]; then mime_speed=0
    elif [ "$mime_speed" -eq 0 ]; then mime_speed=-1
    elif [ "$mime_speed" -eq -1 ]; then mime_speed=-2
    elif [ "$mime_speed" -eq -2 ]; then mime_speed=-4
    elif [ "$mime_speed" -eq -4 ]; then mime_speed=-6
    elif [ "$mime_speed" -eq -6 ]; then mime_speed=-10
    elif [ "$mime_speed" -eq -10 ]; then mime_speed=-15
    elif [ "$mime_speed" -eq -15 ]; then mime_speed=-30
    else mime_speed=30
    fi
  fi
  if [ "$sm_sel" -eq 6 ]; then
    SOUND_MODE=notes
  fi
  if [ "$sm_sel" -eq 7 ]; then
    # minimap: OFF <- 50% <- ON <- OFF (the left arrow decreases)
    if [ "$MINIMAP_MODE" -eq 2 ]; then MINIMAP_MODE=1
    elif [ "$MINIMAP_MODE" -eq 1 ]; then MINIMAP_MODE=0
    else MINIMAP_MODE=2
    fi
  fi
  if [ "$sm_sel" -eq 8 ]; then
    # game speed ladder (the left arrow decreases — lower = slower)
    if [ "$game_speed" -eq 1 ]; then game_speed=2
    elif [ "$game_speed" -eq 2 ]; then game_speed=5
    elif [ "$game_speed" -eq 5 ]; then game_speed=10
    elif [ "$game_speed" -eq 10 ]; then game_speed=20
    elif [ "$game_speed" -eq 20 ]; then game_speed=50
    elif [ "$game_speed" -eq 50 ]; then game_speed=100
    else game_speed=1
    fi
  fi
  if [ "$sm_sel" -eq 9 ]; then
    vsync=0
  fi
  if [ "$sm_sel" -eq 10 ]; then
    # display size (the left arrow decreases the resolution)
    if [ "$disp_size" -gt 0 ]; then disp_size=$((disp_size - 1)); else disp_size=7; fi
  fi
  if [ "$sm_sel" -eq 11 ]; then
    # difficulty (the left arrow decreases — 5 -> 3 -> 2 -> 1 -> 0 -> 5)
    if [ "$difficulty" -eq 0 ]; then difficulty=5
    elif [ "$difficulty" -eq 1 ]; then difficulty=0
    elif [ "$difficulty" -eq 2 ]; then difficulty=1
    elif [ "$difficulty" -eq 3 ]; then difficulty=2
    else difficulty=3
    fi
  fi
}

# ─── background texture loading (menu screen) ──────────────────────
# While the settings menu is up, the block textures load ONE per menu
# loop iteration (the loop's sleep yields between) and their previews
# materialize along the MENU'S SIDES: slot n → row n/2, left column
# (n even) at x≈170 or right column (n odd) at x≈1830. The load_tex
# calls write /tmp cache files, so main's load_textures after the menu
# replays every texture instantly (cache hits).
sm_tex_total=15
sm_tex_name=(stone sandstone water brick grass leaves wood dirt obsidian chest jpeg png octet text crack)
sm_tex_idx=(1 2 3 4 5 6 7 8 10 15 11 12 13 14 9)
sm_tex_rgba=(0 0 0 0 0 0 0 0 0 0 0 0 0 0 1)
sm_tex_n=0

# pick the side slot for the n-th texture and set the load_tex preview
# geometry to it (the per-pixel rect grid materializes there)
sm_tex_slot() { ts_n=$1
  lt_menu=1
  lt_menu_slot=$ts_n
  ts_col=$(( ts_n % 2 ))
  ts_row=$(( ts_n / 2 ))
  if [ "$ts_col" -eq 0 ]; then lt_basex=170; else lt_basex=1830; fi
  lt_basey=$(( 1700 - ts_row * 140 ))
}

# the thumb line for the n-th slot: ONE HUD image (I cx cy w h tex —
# the complete texture, alpha blended) at the side position. load_tex
# appends it to its preview; the menu redraw re-emits the loaded slots
# so the thumbs survive the C-clear of a setting change.
sm_tex_thumb_line() { tt_n=$1; tt_idx=$2
  tt_col=$(( tt_n % 2 ))
  tt_row=$(( tt_n / 2 ))
  if [ "$tt_col" -eq 0 ]; then tt_bx=170; else tt_bx=1830; fi
  tt_by=$(( 1700 - tt_row * 140 ))
  fmt_ndc $(( tt_bx + 90 )); tt_cx=$fv
  fmt_ndc $(( tt_by - 90 )); tt_cy=$fv
  fmt_pos 180; tt_w=$fv
  rb_o_image $tt_cx $tt_cy $tt_w $tt_w $tt_idx
}

# the menu card: terminal (values + cursor) and canvas (labels, the
# live VALUES and a bright cursor block — the pixel font needs a fixed
# glyph count, so the variable-width seed gets its digit count computed)
draw_settings_menu() {
  echo ""
  echo "  ╔═══════════ SETTINGS ═══════════╗"
  echo "  ║  ↑↓ select · ←→ change         ║"
  echo "  ║  SPACE/ESC start · Q quit      ║"
  echo "  ╚════════════════════════════════╝"
  if [ "$sm_sel" -eq 0 ]; then sm_mark=">"; else sm_mark=" "; fi
  fmt_pos $cam_shift_ms
  echo "  $sm_mark  camera shift : $fv"
  if [ "$sm_sel" -eq 1 ]; then sm_mark=">"; else sm_mark=" "; fi
  echo "  $sm_mark  texture size : $tex_size"
  if [ "$sm_sel" -eq 2 ]; then sm_mark=">"; else sm_mark=" "; fi
  echo "  $sm_mark  texture seed : $tex_seed"
  if [ "$sm_sel" -eq 3 ]; then sm_mark=">"; else sm_mark=" "; fi
  if [ "$CRT_ON" -eq 1 ]; then sm_crt="ON"; else sm_crt="OFF"; fi
  echo "  $sm_mark  CRT effect   : $sm_crt"
  if [ "$sm_sel" -eq 4 ]; then sm_mark=">"; else sm_mark=" "; fi
  if [ "$CORRUPT_ON" -eq 1 ]; then sm_crp="ON"; else sm_crp="OFF"; fi
  echo "  $sm_mark  corruption  : $sm_crp"
  if [ "$sm_sel" -eq 5 ]; then sm_mark=">"; else sm_mark=" "; fi
  if [ "$mime_speed" -lt 0 ]; then sm_spd="flee"
  elif [ "$mime_speed" -gt 0 ]; then sm_spd="hunt"
  else sm_spd="off"; fi
  echo "  $sm_mark  mime speed  : $mime_speed $sm_spd"
  if [ "$sm_sel" -eq 6 ]; then sm_mark=">"; else sm_mark=" "; fi
  if [ "$SOUND_MODE" = "bash" ]; then sm_snd="BASH"; else sm_snd="NOTES"; fi
  echo "  $sm_mark  sound mode  : $sm_snd"
  if [ "$sm_sel" -eq 7 ]; then sm_mark=">"; else sm_mark=" "; fi
  if [ "$MINIMAP_MODE" -eq 0 ]; then sm_mm="OFF"
  elif [ "$MINIMAP_MODE" -eq 2 ]; then sm_mm="50%"
  else sm_mm="ON"; fi
  echo "  $sm_mark  minimap     : $sm_mm"
  if [ "$sm_sel" -eq 8 ]; then sm_mark=">"; else sm_mark=" "; fi
  echo "  $sm_mark  game speed  : ${game_speed}%"
  if [ "$sm_sel" -eq 9 ]; then sm_mark=">"; else sm_mark=" "; fi
  if [ "$vsync" -eq 1 ]; then sm_vs="ON"; else sm_vs="OFF"; fi
  echo "  $sm_mark  vsync       : $sm_vs"
  # display size (0=320p 1=480p 2=600p 3=720p 4=1080p 5=1440p 6=FULL 7=AUTO)
  case $disp_size in
    0) sm_disp_s="320p"; sm_displen=4 ;;
    1) sm_disp_s="480p"; sm_displen=4 ;;
    2) sm_disp_s="600p"; sm_displen=4 ;;
    3) sm_disp_s="720p"; sm_displen=4 ;;
    4) sm_disp_s="1080p"; sm_displen=5 ;;
    5) sm_disp_s="1440p"; sm_displen=5 ;;
    6) sm_disp_s="FULL"; sm_displen=4 ;;
    *) sm_disp_s="AUTO"; sm_displen=4 ;;
  esac
  if [ "$sm_sel" -eq 10 ]; then sm_mark=">"; else sm_mark=" "; fi
  echo "  $sm_mark  canvas size : $sm_disp_s"
  # difficulty — the MIMEs spawned per treasure claim (no 4 option)
  case $difficulty in
    0) sm_diff_s="My uptime's too low to pkill"; sm_difflen=28 ;;
    1) sm_diff_s="hey -c '!2 rough'"; sm_difflen=17 ;;
    2) sm_diff_s="while true;do HZ me;done"; sm_difflen=24 ;;
    3) sm_diff_s="sk_hard"; sm_difflen=7 ;;
    *) sm_diff_s="rm -rf /"; sm_difflen=8 ;;
  esac
  if [ "$sm_sel" -eq 11 ]; then sm_mark=">"; else sm_mark=" "; fi
  echo "  $sm_mark  difficulty  : $sm_diff_s"
  # The canvas card is NOT drawn here. This function is the TERMINAL copy
  # (echoed on menu entry and on a key change); draw_settings_card is the
  # canvas half and is called by the menu loop AFTER the clear/preview wipe
  # and before the single present. Drawing it here as well was a second
  # full card raster (≈40ms of per-glyph device calls) on the frame that
  # opens the menu — exactly the entry stall this path removes.
}

# the menu's canvas card, drawn over the current rows (the 3D preview
# or the clear). No terminal echoes — safe to call every frame. Split
# out of draw_settings_menu: the loop's render_frame/rb_clear wipes the
# rows every iteration, so a card drawn once (at menu entry) never
# survived to a present; it must be redrawn after every wipe.
draw_settings_card() {
  # canvas card — the leading C must be on its OWN line (a real
  # newline) or the device never clears the layer and old rects stay
  # Keep the derived display/difficulty strings in sync here too: this
  # function is the one actually drawn every frame, and on the live
  # (mid-game) menu path draw_settings_menu's terminal copy is the only
  # other setter — a stale/empty value here blanks the card's rows.
  case $disp_size in
    0) sm_disp_s="320p"; sm_displen=4 ;;
    1) sm_disp_s="480p"; sm_displen=4 ;;
    2) sm_disp_s="600p"; sm_displen=4 ;;
    3) sm_disp_s="720p"; sm_displen=4 ;;
    4) sm_disp_s="1080p"; sm_displen=5 ;;
    5) sm_disp_s="1440p"; sm_displen=5 ;;
    6) sm_disp_s="FULL"; sm_displen=4 ;;
    *) sm_disp_s="AUTO"; sm_displen=4 ;;
  esac
  case $difficulty in
    0) sm_diff_s="My uptime's too low to pkill"; sm_difflen=28 ;;
    1) sm_diff_s="hey -c '!2 rough'"; sm_difflen=17 ;;
    2) sm_diff_s="while true;do HZ me;done"; sm_difflen=24 ;;
    3) sm_diff_s="sk_hard"; sm_difflen=7 ;;
    *) sm_diff_s="rm -rf /"; sm_difflen=8 ;;
  esac
  sm_shift_s=$fv
  # the store types are sticky — coerce the numbers to strings via
  # echo (the pixel font draws chars, so the text arg must be a string)
  sm_size_s=$(echo "$tex_size")
  sm_seed_s=$(echo "$tex_seed")
  sm_slen=1
  if [ "$tex_seed" -ge 10000000 ]; then sm_slen=8
  elif [ "$tex_seed" -ge 1000000 ]; then sm_slen=7
  elif [ "$tex_seed" -ge 100000 ]; then sm_slen=6
  elif [ "$tex_seed" -ge 10000 ]; then sm_slen=5
  elif [ "$tex_seed" -ge 1000 ]; then sm_slen=4
  elif [ "$tex_seed" -ge 100 ]; then sm_slen=3
  elif [ "$tex_seed" -ge 10 ]; then sm_slen=2
  fi
  if [ "$CRT_ON" -eq 1 ]; then sm_crt_s="ON"; sm_crt_len=2; else sm_crt_s="OFF"; sm_crt_len=3; fi
  if [ "$CORRUPT_ON" -eq 1 ]; then sm_crp_s="ON"; sm_crp_len=2; else sm_crp_s="OFF"; sm_crp_len=3; fi
  sm_spd_s=$(echo "$mime_speed")
  sm_splen=1
  if [ "$mime_speed" -lt 0 ]; then sm_splen=2; fi
  if [ "$mime_speed" -ge 10 ]; then sm_splen=2; fi
  if [ "$mime_speed" -le -10 ]; then sm_splen=3; fi
  if [ "$SOUND_MODE" = "bash" ]; then sm_snd_s="BASH"; sm_snd_len=4; else sm_snd_s="NOTES"; sm_snd_len=5; fi
  if [ "$MINIMAP_MODE" -eq 0 ]; then sm_mm_s="OFF"; sm_mm_len=3
  elif [ "$MINIMAP_MODE" -eq 2 ]; then sm_mm_s="50%"; sm_mm_len=3
  else sm_mm_s="ON"; sm_mm_len=2; fi
  sm_gs_s=$(echo "$game_speed")
  sm_gslen=1
  if [ "$game_speed" -ge 10 ]; then sm_gslen=2; fi
  if [ "$game_speed" -ge 100 ]; then sm_gslen=3; fi
  if [ "$vsync" -eq 1 ]; then sm_vsync_s="ON"; sm_vsync_len=2; else sm_vsync_s="OFF"; sm_vsync_len=3; fi
  draw_text "SETTINGS" 8 840 1750 10 14 0.95 0.85 0.30
  draw_text "CAM SHIFT" 9 560 1600 8 11 0.60 0.75 0.95
  draw_text "TEXTURE SIZE" 12 560 1500 8 11 0.60 0.75 0.95
  draw_text "TEXTURE SEED" 12 560 1400 8 11 0.60 0.75 0.95
  draw_text "CRT EFFECT" 10 560 1300 8 11 0.60 0.75 0.95
  draw_text "CORRUPTION" 10 560 1200 8 11 0.60 0.75 0.95
  draw_text "MIME SPEED" 10 560 1100 8 11 0.60 0.75 0.95
  draw_text "SOUND MODE" 10 560 1000 8 11 0.60 0.75 0.95
  draw_text "MINIMAP" 7 560 900 8 11 0.60 0.75 0.95
  draw_text "GAME SPEED" 10 560 800 8 11 0.60 0.75 0.95
  draw_text "VSYNC" 5 560 700 8 11 0.60 0.75 0.95
  draw_text "CANVAS SIZE" 11 560 600 8 11 0.60 0.75 0.95
  draw_text "DIFFICULTY" 10 560 500 8 11 0.60 0.75 0.95
  draw_text "$sm_shift_s" 5 1000 1600 8 11 0.95 0.95 0.95
  draw_text "$sm_size_s" 2 1000 1500 8 11 0.95 0.95 0.95
  draw_text "$sm_seed_s" "$sm_slen" 1000 1400 8 11 0.95 0.95 0.95
  draw_text "$sm_crt_s" "$sm_crt_len" 1000 1300 8 11 0.95 0.95 0.95
  draw_text "$sm_crp_s" "$sm_crp_len" 1000 1200 8 11 0.95 0.95 0.95
  draw_text "$sm_spd_s" "$sm_splen" 1000 1100 8 11 0.95 0.95 0.95
  draw_text "$sm_snd_s" "$sm_snd_len" 1000 1000 8 11 0.95 0.95 0.95
  draw_text "$sm_mm_s" "$sm_mm_len" 1000 900 8 11 0.95 0.95 0.95
  draw_text "$sm_gs_s" "$sm_gslen" 1000 800 8 11 0.95 0.95 0.95
  draw_text "$sm_vsync_s" "$sm_vsync_len" 1000 700 8 11 0.95 0.95 0.95
  draw_text "$sm_disp_s" "$sm_displen" 1000 600 8 11 0.95 0.95 0.95
  draw_text "$sm_diff_s" "$sm_difflen" 1000 500 8 11 0.95 0.95 0.95
  if [ "$sm_sel" -eq 0 ]; then draw_rect "-0.520" "0.583" "0.016" "0.030" 1.0 0.85 0.30
  elif [ "$sm_sel" -eq 1 ]; then draw_rect "-0.520" "0.483" "0.016" "0.030" 1.0 0.85 0.30
  elif [ "$sm_sel" -eq 2 ]; then draw_rect "-0.520" "0.383" "0.016" "0.030" 1.0 0.85 0.30
  elif [ "$sm_sel" -eq 3 ]; then draw_rect "-0.520" "0.283" "0.016" "0.030" 1.0 0.85 0.30
  elif [ "$sm_sel" -eq 4 ]; then draw_rect "-0.520" "0.183" "0.016" "0.030" 1.0 0.85 0.30
  elif [ "$sm_sel" -eq 5 ]; then draw_rect "-0.520" "0.083" "0.016" "0.030" 1.0 0.85 0.30
  elif [ "$sm_sel" -eq 6 ]; then draw_rect "-0.520" "-0.017" "0.016" "0.030" 1.0 0.85 0.30
  elif [ "$sm_sel" -eq 7 ]; then draw_rect "-0.520" "-0.117" "0.016" "0.030" 1.0 0.85 0.30
  elif [ "$sm_sel" -eq 8 ]; then draw_rect "-0.520" "-0.217" "0.016" "0.030" 1.0 0.85 0.30
  elif [ "$sm_sel" -eq 9 ]; then draw_rect "-0.520" "-0.317" "0.016" "0.030" 1.0 0.85 0.30
  elif [ "$sm_sel" -eq 10 ]; then draw_rect "-0.520" "-0.417" "0.016" "0.030" 1.0 0.85 0.30
  elif [ "$sm_sel" -eq 11 ]; then draw_rect "-0.520" "-0.517" "0.016" "0.030" 1.0 0.85 0.30
  else draw_rect "-0.520" "-0.417" "0.016" "0.030" 1.0 0.85 0.30; fi
  draw_text "UP/DOWN SELECT - LEFT/RIGHT CHANGE" 34 340 250 7 10 0.85 0.85 0.85
  draw_text "SPACE/ESC START - Q QUIT" 24 500 180 7 10 0.85 0.85 0.85
  # the background-loaded texture thumbs: re-emit the loaded slots (as
  # HUD images) after the C-clear so they persist across redraws
  sm_i=0
  while [ "$sm_i" -lt "$sm_tex_n" ]; do
    sm_tex_thumb_line $sm_i ${sm_tex_idx[$sm_i]}
    sm_i=$((sm_i + 1))
  done
}

# ─── menu AI preview ──────────────────────────────────────────────
# When the pre-game settings menu loads, a simple AI wanders the maze in
# the background: the 3D renders behind the menu card at 50% brightness
# (a CSS filter on the canvas) for up to 60s, then goes idle. The game
# HUD is suppressed (the menu card is the only HUD — the score/radar
# would interfere); the AI moves itself, so the player's menu keys are
# unaffected. When the player leaves the menu the preview state is
# discarded — main() re-runs start_level and the real game starts fresh.
sm_ai_active=0   # 1 = the AI preview is running
sm_ai_t0=0       # wall-clock µs when the preview started
sm_ai_idle=0     # 1 once the 60s AI play finished (the view idles)
sm_ai_frame=0    # the AI's own frame counter
sm_ai_keys=""   # the AI's current keys

# the AI's preview wanderer: walk forward; shoot the FIRST MIME in the
# facing row (the scan stops at a wall — the shot can't pass blocks);
# turning is left to preview_frame: at a wall (random side, so it never
# just bounces back and forth) or randomly at a branch (a side passage
# is open). The anim glide (ANIM_MS=0.2s) paces the steps.
ai_key() {
  fx=${DIR_X[$yaw]}
  fz=${DIR_Z[$yaw]}
  ai_shot=0
  ai_go=0
  ai_i=1
  while [ "$ai_i" -le "$RANGE" ]; do
    ai_tx=$((px + fx * ai_i))
    ai_tz=$((pz + fz * ai_i))
    if [ "$ai_tx" -lt 0 ] || [ "$ai_tx" -ge "$MAP_W" ]; then break; fi
    if [ "$ai_tz" -lt 0 ] || [ "$ai_tz" -ge "$MAP_D" ]; then break; fi
    mime_at $ai_tx $ai_tz
    if [ "$mf" -eq 1 ]; then ai_shot=1; break; fi
    get_cell $ai_tx 1 $ai_tz
    if [ "$gv" -eq "$TREASURE" ]; then ai_go=1; break; fi
    if [ "$gv" -ne "$AIR" ]; then break; fi
    ai_i=$((ai_i + 1))
  done
  if [ "$ai_shot" -eq 1 ]; then
    sm_ai_keys="space"
  else
    sm_ai_keys="w"
  fi
}

# start the background AI play: dim the canvas to 50%, generate the maze
# (start_level — the real game re-runs it after the menu), reset the AI
# clock.
preview_start() {
  # the WebGL path dimmed the canvas to 50% behind the menu card (a CSS
  # filter). The native device has no dim; the preview renders at full
  # brightness behind the menu's own dark panel.
  sm_ai_active=1
  sm_ai_idle=0
  sm_ai_frame=0
  start_level
  gtick
  sm_ai_t0=$g_now
}

# one AI frame: advance the glide, apply the patrol, render the 3D
# (render_frame — no game HUD). The menu card is composited AFTER this
# returns (draw_settings_card) and presented once by the caller — so
# this must NOT present: render_frame starts with rb_clear, and any
# present here would show the bare 3D with the card wiped (which is
# exactly the "menu never displays" bug this split fixes).
preview_frame() {
  sm_ai_frame=$((sm_ai_frame + 1))
  gtick
  g_last=$g_now
  # advance an in-flight glide
  if [ "$anim" -eq 1 ]; then
    anim_el=$((g_now - anim_t0))
    anim_ms_us=$((anim_ms * 1000))
    if [ "$anim_el" -ge "$anim_ms_us" ]; then
      px=${an[3]}
      pz=${an[4]}
      yaw=${an[5]}
      anim=0
      # the AI bumped into a hidden treasure — PICK IT UP (the real
      # game's arrival check claims; the preview re-creates it here so
      # the wanderer actually collects what it walks into)
      get_cell $px 1 $pz
      if [ "$gv" -eq "$TREASURE" ]; then
        claim_treasure $px $pz
      fi
    fi
  fi
  # the AI moves itself for up to 60s, then idles
  if [ "$sm_ai_idle" -eq 0 ]; then
    sm_ai_el=$((g_now - sm_ai_t0))
    if [ "$sm_ai_el" -ge 60000000 ]; then sm_ai_idle=1; fi
  fi
  if [ "$anim" -eq 0 ] && [ "$sm_ai_idle" -eq 0 ]; then
    ai_key
    fx=${DIR_X[$yaw]}
    fz=${DIR_Z[$yaw]}
    bx=$((0 - fx))
    bz=$((0 - fz))
    case $sm_ai_keys in
      *space*)
        # a MIME is in the facing row — shoot it
        shoot
        ;;
      *ArrowLeft*) start_turn 3 ;;
      *ArrowRight*) start_turn 1 ;;
      *ArrowUp*|*w*)
        # walk forward if the cell is clear; at a wall pick a side
        # randomly (never bounce back and forth), and at a BRANCH (the
        # forward cell AND a side cell are open) randomly take the side
        # passage. A TREASURE directly ahead overrides all of that:
        # ai_go skips the branch turn so the AI always goes straight
        # toward the hidden artifact.
        can_step $((px + fx)) $((pz + fz))
        if [ "$cs" -eq 1 ]; then
          if [ "$ai_go" -ne 1 ]; then
            rand 3
            if [ "$rv" -eq 0 ]; then
              ai_ry=$(( (yaw + 1) % 4 ))
              can_step $((px + ${DIR_X[$ai_ry]})) $((pz + ${DIR_Z[$ai_ry]}))
              if [ "$cs" -eq 1 ]; then
                start_turn 1
              else
                ai_ly=$(( (yaw + 3) % 4 ))
                can_step $((px + ${DIR_X[$ai_ly]})) $((pz + ${DIR_Z[$ai_ly]}))
                if [ "$cs" -eq 1 ]; then start_turn 3; fi
              fi
            fi
          fi
          if [ "$anim" -eq 0 ]; then
            try_anim_move $fx $fz
          fi
        else
          # the cell ahead isn't AIR — a TREASURE is walkable floor
          # (can_step is AIR-only, but try_anim_move steps the AI onto
          # it and the glide-end claim picks it up); anything else is a
          # wall → turn
          get_cell $((px + fx)) 1 $((pz + fz))
          if [ "$gv" -eq "$TREASURE" ]; then
            try_anim_move $fx $fz
          else
            rand 2
            if [ "$rv" -eq 0 ]; then start_turn 1; else start_turn 3; fi
          fi
        fi
        ;;
      *ArrowDown*|*s*) try_anim_move $bx $bz ;;
    esac
  fi
  compute_display
  # the 3D view + the mimes (static during the preview). No present:
  # the caller draws the menu card over these rows, then presents once.
  render_frame
}

settings_menu() {
  if [ "$headless" -eq 1 ]; then return; fi
  hud_release
  menu_active=1
  # music ducks while the card is up (calm layer, no heartbeat); the
  # game loop's music_tick restores the state-driven mood afterwards
  music_duck
  sm_mode=$1
  sm_disp_old=$disp_size
  # NOTHING SLOW BEFORE THE FIRST FRAME. The menu has to come up at the
  # speed of one card draw, so the entry only echoes the terminal copy and
  # the loop's first iteration draws the card (one draw, no 3D preview):
  #   • the 15 texture-thumbnail jobs are deferred until after that first
  #     present (sm_tex_pending). They used to be submitted HERE, and each
  #     cache-hit check ran `wc -c` — 15 fork/execs that blocked the frame
  #     thread for ~120ms before the card could be drawn;
  #   • the pre-game 3D preview (start_level + a full render) is deferred
  #     the same way (sm_prev_pending), so the card is the FIRST frame
  #     instead of the frame after the maze regeneration.
  tex_bg_n=0
  sm_bg_i=0
  sm_tex_pending=1
  sm_first=1
  sm_prev_pending=0
  if [ "$sm_mode" != "live" ]; then sm_prev_pending=1; fi
  # the current size/seed are the baseline: the first loop iteration must
  # not mistake "unset" for "changed" and submit all 15 jobs a second time.
  sm_told_size=$tex_size
  sm_told_seed=$tex_seed
  # terminal copy only — the canvas card is drawn by the loop, after the
  # clear/preview wipe and before the single present.
  draw_settings_menu
  # the PRE-GAME menu runs the 3D AI preview in the background (the
  # mid-game "live" menu is over the real game, so no preview there);
  # it starts after the first card frame (sm_prev_pending, loop tail).
  sm_prev_key=""
  sm_done=0
  while [ "$sm_done" -eq 0 ]; do
    # THE WINDOW'S CLOSE. This is a separate loop from the game loop, so
    # the in-game `if fb_window_closed` check never ran while the
    # settings card was up: a WM close set X_quit and nothing consumed
    # it, and the run sat in the menu forever (measured: a
    # WM_DELETE_WINDOW at 32s left the process alive past 40s). Same
    # polarity as the game loop — zero when there is no window at all,
    # so a headless or file-path run never quits through this.
    if fb_window_closed; then
      quit=1
      sm_done=1
    fi
    sm_keys=$(key_name)
    if [ "$sm_keys" != "" ]; then
      sm_changed=0
      case $sm_keys in
        *space*)
          sm_done=1
          ;;
        *Escape*)
          sm_done=1
          ;;
        *q*)
          quit=1
          sm_done=1
          ;;
        # ←/→ change the CURRENT item's value (like A/D). They must be
        # matched before *w*/*a* — "ArrowLeft" contains 'w' and 'a'
        *ArrowLeft*)
          settings_dec
          sm_changed=1
          ;;
        *ArrowRight*)
          settings_inc
          sm_changed=1
          ;;
        *ArrowUp*)
          sm_sel=$((sm_sel - 1))
          if [ "$sm_sel" -lt 0 ]; then sm_sel=11; fi
          sm_changed=1
          ;;
        *ArrowDown*)
          sm_sel=$((sm_sel + 1))
          if [ "$sm_sel" -gt 11 ]; then sm_sel=0; fi
          sm_changed=1
          ;;
        *w*)
          sm_sel=$((sm_sel - 1))
          if [ "$sm_sel" -lt 0 ]; then sm_sel=11; fi
          sm_changed=1
          ;;
        *s*)
          sm_sel=$((sm_sel + 1))
          if [ "$sm_sel" -gt 11 ]; then sm_sel=0; fi
          sm_changed=1
          ;;
        *d*)
          settings_inc
          sm_changed=1
          ;;
        *a*)
          settings_dec
          sm_changed=1
          ;;
      esac
      if [ "$sm_changed" -eq 1 ]; then
        draw_settings_menu
      fi
    fi
    # background texture load: on entry/settings change, submit ALL
    # generations as shell background jobs (`&` → worker thread);
    # each loop iteration harvests ONE texture whose job finished. The
    # menu never blocks on generation (the worker computes it); the
    # parse + upload on harvest is fast. Falls back to the synchronous
    # load_tex (one per iteration) when a job's TSV never lands.
    # SKIPPED on the first iteration: that one is the card's first frame
    # (the jobs are launched at the tail, after it is on screen).
    if [ "$sm_first" -eq 0 ]; then
    if [ "$tex_size" -ne "$sm_told_size" ] || [ "$tex_seed" -ne "$sm_told_seed" ]; then
      sm_tex_n=0
      sm_told_size=$tex_size
      sm_told_seed=$tex_seed
      tex_bg_n=0
      sm_bg_i=0
      while [ "$sm_bg_i" -lt "$sm_tex_total" ]; do
        tex_bg_submit ${sm_tex_name[$sm_bg_i]}
        sm_bg_i=$((sm_bg_i + 1))
      done
    fi
    if [ "$sm_tex_n" -lt "$sm_tex_total" ]; then
      # the generation runs on a WORKER THREAD (the runtime's & fork
      # heuristic); harvest one texture per iteration as its /tmp TSV
      # lands — the menu never blocks on generation
      tex_bg_done $sm_tex_n
      if [ "$tbg" -eq 1 ]; then
        sm_tex_slot $sm_tex_n
        if [ "${sm_tex_rgba[$sm_tex_n]}" -eq 1 ]; then
          tex_bg_harvest $sm_tex_n ${sm_tex_name[$sm_tex_n]} ${sm_tex_idx[$sm_tex_n]} 4
        else
          tex_bg_harvest $sm_tex_n ${sm_tex_name[$sm_tex_n]} ${sm_tex_idx[$sm_tex_n]} 3
        fi
        sm_tex_n=$((sm_tex_n + 1))
      fi
    fi
    fi
    # composite + present, once per iteration: the 3D preview (or the
    # clear when there is no preview) wipes the rows, so the card is
    # redrawn AFTER the wipe and before the single present. Drawing the
    # card anywhere earlier (menu entry, the key-change redraw) never
    # reaches the screen — the next wipe erases it.
    # Preview cache: rendering the moving AI every menu pass is the
    # ~1-2fps menu cost (plus the 50ms shell sleep). Only re-render
    # the 3D scene when the camera pose actually moved; otherwise
    # present the same card on the native device (blocks mode
    # replays the retained back buffer).
    sm_key="$dpcx_ms $dpcz_ms $dpyw_ms $map_ver $mimes_ver"
    if [ "$sm_ai_active" -eq 1 ]; then
      if [ "$sm_key" != "$sm_prev_key" ]; then
        sm_prev_key=$sm_key
        preview_frame
      fi
    else
      fb_clear_policy 1
      rb_clear 4278190080
    fi
    draw_settings_card
    rb_present
    # the card is on screen. NOW do the deferred work: launch the texture
    # thumbnail jobs (background) and start the pre-game AI preview. Both
    # are off the first-frame path, so Esc/entry latency is one card draw.
    if [ "$sm_first" -eq 1 ]; then
      sm_first=0
      if [ "$sm_tex_pending" -eq 1 ]; then
        sm_tex_pending=0
        tex_bg_n=0
        sm_bg_i=0
        while [ "$sm_bg_i" -lt "$sm_tex_total" ]; do
          tex_bg_submit ${sm_tex_name[$sm_bg_i]}
          sm_bg_i=$((sm_bg_i + 1))
        done
      fi
      if [ "$sm_prev_pending" -eq 1 ]; then
        sm_prev_pending=0
        preview_start
      fi
    fi
    fb_sleep_us 8000
  done
  # the preview is done — restore the full brightness; the real game
  # re-runs start_level so the AI's wanderings are discarded
  if [ "$sm_ai_active" -eq 1 ]; then
    sm_ai_active=0
  fi
  # the menu is over — game sounds are unmuted
  menu_active=0
  # restore the state-driven music mood now (the game loop also ticks)
  music_tick
  # the menu's background load is done — main's load_textures replays
  # the /tmp cache with the plain loading-screen geometry
  lt_menu=0
  lt_menu_slot=0
  # the camera shift is applied per frame by render_frame's fb_set_camera
  # (no uniform to push); fmt_pos still computes $fv for the settings
  # summary line below.
  fmt_pos $cam_shift_ms
  if [ "$sm_mode" = "live" ]; then
    # mid-game: apply the settings NOW — the fragment shader encodes the
    # CRT/corruption effects AND the texel grid size, so re-emit it when
    # any of those changed; a resolution/seed change also needs the new
    # textures
    if [ "$tex_size" -ne "$sm_size_old" ] || [ "$CRT_ON" -ne "$sm_crt_old" ] || [ "$CORRUPT_ON" -ne "$sm_corrupt_old" ]; then
      emit_fragment_shader
    fi
    if [ "$tex_size" -ne "$sm_size_old" ] || [ "$tex_seed" -ne "$sm_seed_old" ]; then
      echo "  regenerating textures…"
      load_textures
      # the loading-screen previews were drawn onto the persistent HUD
      # layer (no clear) — rebuild the static base so they are wiped
      # and the radar/triangle/mimes/digits return next frame
      hud_static_dirty=1
    fi
    if [ "$MINIMAP_MODE" -ne "$sm_mm_old" ]; then
      # the minimap toggle: rebuild the radar base (skip/dim it) and
      # force the dynamic parts (triangle + blips) to redraw fresh
      hud_static_dirty=1
      prev_px=-1
      prev_pz=-1
      prev_deg=-1
      dm_bi=0
      while [ "$dm_bi" -lt "$mime_count" ]; do
        rmx[$dm_bi]=-1
        rmz[$dm_bi]=-1
        dm_bi=$((dm_bi + 1))
      done
    fi
    if [ "$disp_size" -ne "$sm_disp_old" ]; then
      # display size changed: resize the canvas and re-emit the fragment
      # shader with the new view width (its fx-400 effects must stay
      # centred); the retained back buffer is stale at the new size, so
      # force a full re-render + HUD rebuild
      set_display_size
      emit_fragment_shader
      prev_view_key=""
      hud_static_dirty=1
      labels_dirty=1
    fi
  fi
  echo ""
  echo "  settings: camera shift $fv · textures ${tex_size}px · seed $tex_seed · mime speed $mime_speed · sound $SOUND_MODE · vsync $vsync · display ${disp_w}x${disp_h}"
}

# ─── level progression ─────────────────────────────────────────────
# A fresh level: regenerate the maze + treasures, reset the recovered
# artifacts, clear the mimes and respawn the player in the (always
# carved) spawn pocket. The static HUD/radar/labels rebuild on the
# next frame (hud_static_dirty / labels_dirty).
start_level() {
  # timed (gtick deltas — see g_setup) so the level's maze-gen +
  # treasure-placement + base reset shows as its own setup cost instead
  # of hiding in "other" (level transitions run between game-loop
  # iterations, un-bucketed; the initial level runs before the loop)
  gtick
  r_st0=$g_now
  # Oracle parity (jcmd start_level): reset the LCG to the fixed seed and
  # advance it level-1 times, so gen_maze's maze+grass scatter is a
  # function of (seed, level) alone, not of rand() calls made at boot
  # (spawn_mime in setup). Without this the level-1 maze differed from the
  # JS oracle's, showing up as the bottom floor band (grass patches in
  # different cells near the spawn).
  seed=20240812
  lv_s=1
  while [ "$lv_s" -lt "$level" ]; do
    seed=$(((seed * 48271) % 2147483647))
    lv_s=$((lv_s + 1))
  done
  # the transpiled shell's async store needs a macrotask yield between
  # the phase functions (the same reason main() sleeps between its
  # startup phases) — back-to-back calls let the map writes pile up and
  # count_map_treasures reads stale cells (levels regenerated with no
  # treasures). Each sleep lets the pending writes land.
  gen_maze
  sleep 0.01
  place_treasures
  sleep 0.01
  count_map_treasures
  found_count=0
  fl_i=0
  while [ "$fl_i" -lt "$TREASURE_TOTAL" ]; do
    found[$fl_i]=0
    fl_i=$((fl_i + 1))
  done
  # the player respawns in the spawn pocket (the maze is fresh)
  px=2
  pz=2
  yaw=0
  crouched=0
  anim=0
  # clear the mimes (and their radar blips + 2D banners)
  mime_count=0
  ml_i=0
  while [ "$ml_i" -lt "$CELLS" ]; do
    mime_lookup[$ml_i]=-1
    ml_i=$((ml_i + 1))
  done
  rm_i=0
  while [ "$rm_i" -lt "$MIME_CAP" ]; do
    rmx[$rm_i]=-1
    rmz[$rm_i]=-1
    rm_i=$((rm_i + 1))
  done
  if [ "$MIMES_ON" -eq 1 ]; then
    spawn_mime
    spawn_mime
    spawn_mime
  fi
  # the radar base, labels and 3D view all change with the new world
  hud_static_dirty=1
  labels_dirty=1
  prev_px=-1
  prev_pz=-1
  prev_deg=-1
  map_ver=$((map_ver + 1))
  mimes_ver=$((mimes_ver + 1))
  gtick
  g_setup=$(( g_setup + g_now - r_st0 ))
}

# LEVEL CLEARED — a popup (terminal + canvas), and the next level does
# NOT start until the player dismisses it (SPACE / Enter / a move key;
# q quits). Heals 1 HP (capped) and advances the level.
level_clear_popup() {
  echo ""
  hud_release
  # music: a clean win gets the happy layer and one celebratory drop
  music_happy_until=$((frame + 900))
  music_force_mood "happy"
  music_event_drop
  echo "═══════════════════════════════════════════════"
  echo "   LEVEL $level CLEARED — all $TREASURE_TOTAL artifacts recovered!"
  echo "   score $score · hp $hp/$maxhp"
  echo "   press SPACE for level $((level + 1))"
  echo "═══════════════════════════════════════════════"
  # canvas popup: a dark panel + the text at screen centre. The leading
  # C wipes the old HUD layer; the static base + labels are rebuilt on
  # the next frame after start_level.
  draw_rect "-0.05" "0.15" "0.90" "0.34" 0.04 0.05 0.09
  draw_text "LEVEL" 5 760 1360 12 16 0.95 0.85 0.30
  lp_lvl=$level
  lp_d1=$((lp_lvl / 10))
  lp_d2=$((lp_lvl % 10))
  if [ "$lp_d1" -gt 0 ]; then draw_char $((lp_d1 + 26)) 1060 1360 12 16 0.95 0.85 0.30; fi
  draw_char $((lp_d2 + 26)) 1120 1360 12 16 0.95 0.85 0.30
  draw_text "CLEARED" 7 760 1210 12 16 0.60 0.95 0.75
  draw_text "ALL ARTIFACTS RECOVERED" 23 660 1070 7 10 0.85 0.85 0.85
  draw_text "PRESS SPACE FOR THE NEXT LEVEL" 30 560 980 7 10 0.85 0.85 0.85
  rb_present
  # pause until the player dismisses the popup
  lp_done=0
  while [ "$lp_done" -eq 0 ] && [ "$quit" -eq 0 ]; do
    lp_keys=$(key_name)
    case $lp_keys in
      *q*)
        quit=1
        lp_done=1
        ;;
      *space*|*Enter*|*Escape*|*w*|*a*|*s*|*d*|*ArrowUp*|*ArrowDown*|*ArrowLeft*|*ArrowRight*)
        lp_done=1
        ;;
    esac
    # heartbeat swap keeps the canvas + the keyboard grab alive
    rb_present
    sleep 0.05
  done
  # popup overpainted next frame: the loop re-clears and re-renders
  # the world + HUD from scratch, so there is nothing to wipe.
}

# MINED OUT — an artifact was SHATTERED (shot), so the board can't be
# completed. Same popup + pause as LEVEL CLEARED (SPACE / Enter / a move
# key dismisses; q quits), so the transition to the next level is a
# deliberate beat, not an abrupt cut. No heal — it wasn't a clean win;
# the licence strike carries the penalty (3 strikes revoke it = game over).
mined_out_popup() {
  echo ""
  hud_release
  # music: a lost artifact is a danger beat
  music_force_mood "danger"
  echo "═══════════════════════════════════════════════"
  echo "   MINED OUT — an artifact was SHATTERED!"
  echo "   score $score · hp $hp/$maxhp · licence $license / 3"
  echo "   press SPACE for level $((level + 1))"
  echo "═══════════════════════════════════════════════"
  # canvas popup: the same dark panel + text as LEVEL CLEARED, with the
  # warning in orange (a lost artifact, not a clean recovery)
  draw_rect "-0.05" "0.15" "0.90" "0.34" 0.04 0.05 0.09
  draw_text "LEVEL" 5 760 1360 12 16 0.95 0.85 0.30
  mp_lvl=$level
  mp_d1=$((mp_lvl / 10))
  mp_d2=$((mp_lvl % 10))
  if [ "$mp_d1" -gt 0 ]; then draw_char $((mp_d1 + 26)) 1060 1360 12 16 0.95 0.85 0.30; fi
  draw_char $((mp_d2 + 26)) 1120 1360 12 16 0.95 0.85 0.30
  draw_text "MINED OUT" 9 760 1210 12 16 0.95 0.60 0.40
  draw_text "AN ARTIFACT WAS LOST" 22 660 1070 7 10 0.85 0.85 0.85
  draw_text "PRESS SPACE FOR THE NEXT LEVEL" 30 560 980 7 10 0.85 0.85 0.85
  rb_present
  # pause until the player dismisses the popup
  mp_done=0
  while [ "$mp_done" -eq 0 ] && [ "$quit" -eq 0 ]; do
    mp_keys=$(key_name)
    case $mp_keys in
      *q*)
        quit=1
        mp_done=1
        ;;
      *space*|*Enter*|*Escape*|*w*|*a*|*s*|*d*|*ArrowUp*|*ArrowDown*|*ArrowLeft*|*ArrowRight*)
        mp_done=1
        ;;
    esac
    # heartbeat swap keeps the canvas + the keyboard grab alive
    rb_present
    sleep 0.05
  done
  # popup overpainted next frame: the loop re-clears and re-renders
  # the world + HUD from scratch, so there is nothing to wipe.
}

# GAME OVER — the player LOST (hp 0 or the licence revoked). Same popup
# + pause as MINED OUT / LEVEL CLEARED: the game freezes on the final
# frame and waits for the player to dismiss it (SPACE / Enter / a move
# key; q quits) instead of cutting straight back to the shell. The
# terminal banner mirrors the canvas popup; the final stats still print
# after the dismissal.
game_over_popup() {
  echo ""
  hud_release
  # music: the losing beat — danger plus the heartbeat overlay
  music_force_mood "danger"
  if [ "$music_started" -eq 1 ]; then
    music_send "injured on"
    music_injured=1
  fi
  echo "═══════════════════════════════════════════════"
  if [ "$hp" -le 0 ]; then
    echo "   GAME OVER — the MIMEs got you on level $level!"
  else
    echo "   GAME OVER — LICENCE REVOKED!"
  fi
  echo "   score $score · hp $hp/$maxhp · licence $license / 3"
  echo "   press R to restart · SPACE to quit"
  echo "═══════════════════════════════════════════════"
  # canvas popup: the same dark panel + text as MINED OUT, in red
  draw_rect "-0.05" "0.15" "0.90" "0.34" 0.04 0.05 0.09
  draw_text "GAME OVER" 9 760 1360 12 16 0.95 0.30 0.30
  if [ "$hp" -le 0 ]; then
    draw_text "THE MIMES GOT YOU" 17 660 1210 7 10 0.95 0.60 0.40
  else
    draw_text "LICENCE REVOKED" 15 660 1210 7 10 0.95 0.60 0.40
  fi
  #TODO: draw_text "PRESS R TO RESTART  SPACE TO QUIT" 33 560 980 6 8 0.85 0.85 0.85
  draw_text "PRESS SPACE TO QUIT" 33 560 980 6 8 0.85 0.85 0.85
  rb_present
  # drop any keys queued during the losing frame (the shot/move that
  # killed the player) so the popup PAUSES for a fresh keypress instead
  # of being dismissed instantly by the leftover input
  clear_keys
  # pause until the player dismisses the popup
  gp_done=0
  while [ "$gp_done" -eq 0 ] && [ "$quit" -eq 0 ]; do
    gp_keys=$(key_name)
    case $gp_keys in
      *q*)
        quit=1
        gp_done=1
        ;;
      *space*|*Enter*|*Escape*|*w*|*a*|*s*|*d*|*ArrowUp*|*ArrowDown*|*ArrowLeft*|*ArrowRight*)
        gp_done=1
        ;;
      *r*)
        # R = a fresh game (the restart loop below re-runs the maze)
        restart=1
        gp_done=1
        ;;
    esac
    # heartbeat swap keeps the canvas + the keyboard grab alive
    rb_present
    sleep 0.05
  done
  # (the canvas hides right after; nothing to wipe — see above)
}

print_stats() {
  gtick
  g_total=$(( g_now - g_t0 ))
  if [ "$frame" -gt 0 ]; then
    g_total_ms=$(( g_total / 1000 ))
    g_avg_ms=$(( g_total / frame / 1000 ))
    echo "#stats: frames=$frame presented=$presents time=${g_total_ms}ms avg=${g_avg_ms}ms/frame"
    # per-phase breakdown: ms/frame and % of frame time, plus "other"
    # (unmeasured loop overhead + the gspan ticks themselves)
    g_sum=$(( g_in + g_anim + g_disp + g_mime + g_render + g_hudb + g_hud + g_swap + g_sleepa + g_sleepi ))
    g_other=$(( g_total - g_sum ))
    if [ "$g_other" -lt 0 ]; then g_other=0; fi
    g_ff=$(( g_total / frame ))
    if [ "$g_ff" -lt 1 ]; then g_ff=1; fi
    # the $(…) captures hit the transpiled shell's broken captureSync —
    # compute the values into plain vars first (direct interpolation
    # works on both engines)
    s_in=$((g_in / frame / 1000)); s_inp=$((g_in * 100 / g_total))
    s_anim=$((g_anim / frame / 1000)); s_animp=$((g_anim * 100 / g_total))
    s_disp=$((g_disp / frame / 1000)); s_dispp=$((g_disp * 100 / g_total))
    s_mime=$((g_mime / frame / 1000)); s_mimep=$((g_mime * 100 / g_total))
    s_render=$((g_render / frame / 1000)); s_renderp=$((g_render * 100 / g_total))
    s_hudb=$((g_hudb / frame / 1000)); s_hudbp=$((g_hudb * 100 / g_total))
    s_hud=$((g_hud / frame / 1000)); s_hudp=$((g_hud * 100 / g_total))
    s_swap=$((g_swap / frame / 1000)); s_swapp=$((g_swap * 100 / g_total))
    s_sleep=$((g_sleep / frame / 1000)); s_sleepp=$((g_sleep * 100 / g_total))
    s_other=$((g_other / frame / 1000)); s_otherp=$((g_other * 100 / g_total))
    # the split packs: sleepa/sleepi (already split by gspan), scene (the
    # CPU cull/payload build) + gl-render (the render_frame GL writes =
    # g_rf − g_scene), and the level-setup total
    s_sa=$((g_sleepa / frame / 1000)); s_saip=$((g_sleepa * 100 / g_total))
    s_si=$((g_sleepi / frame / 1000)); s_siip=$((g_sleepi * 100 / g_total))
    s_sc=$((g_scene / frame / 1000))
    s_glr=$(( (g_rf - g_scene) / frame / 1000 ))
    s_setup=$(( g_setup / 1000 ))
    echo "#stats:   input=${s_in}ms/f(${s_inp}%) anim=${s_anim}ms/f(${s_animp}%) disp=${s_disp}ms/f(${s_dispp}%) mime=${s_mime}ms/f(${s_mimep}%)"
    echo "#stats:   scene=${s_sc}ms/f gl-render=${s_glr}ms/f (render=${s_render}ms/f) hudb=${s_hudb}ms/f(${s_hudbp}%) hud=${s_hud}ms/f(${s_hudp}%) swap=${s_swap}ms/f(${s_swapp}%)"
    echo "#stats:   sleep-anim=${s_sa}ms/f(${s_saip}%) sleep-idle=${s_si}ms/f(${s_siip}%) other=${s_other}ms/f(${s_otherp}%) · setup=${s_setup}ms"
    # The WebGL device exposed its own GL-side HUD counters here
    # (the old /dev/webgl/stats: raster/upload/composite µs). The
    # NATIVE fb0 device has no such counters — it rasterizes in-process,
    # so its cost is already inside the scene/swap timings above — and
    # there is no device to read. The line is kept as an explicit
    # "not applicable" so the stats block keeps its shape.
    echo "#stats:   gl-hud: n/a (native fb0 — no GL counters)"
    # damage-tracking observability: how much dynamic HUD was actually
    # redrawn (elements) and the exact HUD microseconds (the ms/f figure
    # above rounds to whole milliseconds and hides the change).
    s_hudus=$((g_hud / frame))
    s_hudbus=$((g_hudb / frame))
    echo "#stats:   hud-work: redraws=${hud_redraws} static_builds=${hud_static_builds} hud=${s_hudus}us/f (${g_hud}us) hudb=${s_hudbus}us/f (${g_hudb}us) static=${g_hudstatic}us erase=${g_huderase}us frames=${frame}"
    # vsync deadline breakdown (separate section): how many frames missed
    # the 16.67ms refresh slot — each miss costs 2+ refresh periods, which
    # is the 55fps drop. avg-period = the mean top→top frame interval;
    # worst = the longest; extra = the total vsync slots wasted by misses.
    if [ "$vsync" -eq 1 ] && [ "$vsync_n" -gt 0 ]; then
      s_avgp=$(( vsync_sum / vsync_n / 1000 ))
      echo "#stats: vsync: missed=$vsync_miss/$vsync_n frames ($((vsync_miss * 100 / vsync_n))%) · avg-period=${s_avgp}ms worst=${vsync_max}µs · $vsync_extra extra refresh periods (60Hz 16.7ms)"
      if [ "$vsync_miss" -gt 0 ]; then
        # the average time each subsection spent in the frames that MISSED
        # the vsync deadline — the breakdown of where the overshoot came from
        v_in=$((vm_in / vsync_miss / 1000)); v_anim=$((vm_anim / vsync_miss / 1000))
        v_disp=$((vm_disp / vsync_miss / 1000)); v_mime=$((vm_mime / vsync_miss / 1000))
        v_render=$((vm_render / vsync_miss / 1000)); v_hudb=$((vm_hudb / vsync_miss / 1000))
        v_hud=$((vm_hud / vsync_miss / 1000)); v_swap=$((vm_swap / vsync_miss / 1000))
        v_sleep=$(( (vm_sleepa + vm_sleepi) / vsync_miss / 1000 ))
        v_other=$((vm_other / vsync_miss / 1000))
        v_scene=$((vm_scene / vsync_miss / 1000))
        v_glr=$(( (vm_rf - vm_scene) / vsync_miss / 1000 ))
        echo "#stats: vsync-missed avg: input=${v_in}ms anim=${v_anim}ms disp=${v_disp}ms mime=${v_mime}ms scene=${v_scene}ms gl-render=${v_glr}ms (render=${v_render}ms) hudb=${v_hudb}ms hud=${v_hud}ms swap=${v_swap}ms sleep=${v_sleep}ms other=${v_other}ms"
      fi
    fi
  else
    # no game frames ran (quit at the settings menu) — nothing was
    # measured, but print the header so a non-demo run still reports
    # its stats block (the same shape the demo prints)
    g_total_ms=$(( g_total / 1000 ))
    echo "#stats: frames=0 time=${g_total_ms}ms avg=0ms/frame — the game was never started"
  fi
  echo "GAME DONE"
}

main() {
  # The WebGL path answered "headless" from /dev/webgl/state (the Node
  # CLI's NullGL device). The native fb0 device always has a surface —
  # a real /dev/fb0, an X window, or a RAM buffer — and always reads
  # keys (evdev, a tty, the X window, or the $FB_KEYS file).
  #
  # Two ways to run without the interactive pre-game menu, and they are
  # different intents:
  #   $FB_DUMP=FILE  a silent headless run that writes the last frame to
  #                  a PPM (CI, an assertion on the pixels).
  #   $FBWIN=1       the VIRTUAL FRAMEBUFFER: no /dev/fb0 on this box, so
  #                  the fb0 device falls back to an X11 window and the
  #                  game is visible there. It is still a scripted run
  #                  (no human at the keyboard), so the menu is skipped
  #                  and keys come from $MIMECROFT_KEYS — but sound stays
  #                  on, because a person is watching.
  sound=$((1))
  headless=0
  if [ "$FB_DUMP" != "" ]; then sound=$((0)); headless=1; fi
  # --demo is a headless BENCHMARK: scripted play, no window, no listener,
  # and (on a box like this one) no audio device at all. Sound is off there
  # for the same reason the PPM dump path turns it off: nobody can hear it
  # (and the fanfare's 200ms of `sleep 0.05` spacing would pace the bench).
  if [ "$demo" = "1" ]; then sound=$((0)); fi
  if [ "$FBWIN" = "1" ]; then headless=1; fi
  # the stats clock starts at the GAME LOOP, not here: g_total used to
  # include the whole startup phase (shader compile, maze gen, texture
  # + label generation, the "ready." sleep) while no gspan bucket did —
  # the loading time amortized into the opaque "other" line (seconds of
  # 32px texture generation spread over the frames). gtick below the
  # loop start re-zeroes the per-frame measurement.
  # immediate feedback FIRST: the banner prints before the slow parts
  # (the wasm shader compile + the texture generation), so the terminal
  # is never silent during startup. The terminal map prints later, after
  # start_level has generated the maze (a pre-maze print showed an
  # all-AIR placeholder). The sleeps between phases are macrotask yields
  # — the browser can't PAINT while a transpiled script runs (its exec
  # calls are one microtask chain), so without them every startup
  # message appears at once when the game loop starts instead of
  # streaming as it loads.
    echo "╔══════════════════════════════════════════════════╗"
  echo "║  MIMEcrofT v6.1 — 3D treasure hunt written in bash ║"
  echo "║  The filesystem is infested with evil MIMEs.     ║"
  echo "║  Recover the lost operating systems.             ║"
  echo "║  Walk INTO the green treasures to recover them.  ║"
  echo "║  Shooting one: -50 score and a licence strike.   ║"
  echo "║  WASD move · arrows turn · SPACE shoot · q quit  ║"
  echo "╚══════════════════════════════════════════════════╝"
  echo ""
  sleep 0.02
  # background sound warm-up: as soon as bash sounds are enabled (the
  # menu's SOUND MODE row or --sounds bash), generate every sound's TSV
  # into the /tmp cache in the background — the first play of each sound
  # is then a cache hit instead of a ~20s generator run. Runs detached
  # (sh2.background) while the shader/maze/textures load; the generator
  # list puts the sounds the opening minutes play first.
  if [ "$SOUND_MODE" = "bash" ] && [ "$precache_done" -eq 0 ]; then
    precache_done=1
    precache_sounds &
  fi
  echo "  compiling the fragment shader… (startup ~3s after this)"
  sleep 0.02
  # apply the DISPLAY row (the canvas size) BEFORE the shader emit —
  # emit_fragment_shader reads disp_w for its pixel-space effects
  set_display_size
    setup_webgl
  # the surface is whatever set_display_size resolved (rb_open allocated
  # exactly that many rows): report where the pixels go — the node, a
  # native window, or nowhere yet.
  if [ "$nat" -eq 1 ]; then
    if fb_window_open; then
      echo "  fb0: window ${disp_w}x${disp_h} — native fbwin (RAM surface, no device file)"
    else
      echo "  fb0: window ${disp_w}x${disp_h} — REQUESTED but none (no DISPLAY?)"
    fi
  elif [ "$fbd_w" -gt 0 ]; then
    echo "  fb0: simple framebuffer ${disp_w}x${disp_h} (from FB0_GEOM) -> ${RFB_PATH} (bash rasterizer)"
  elif [ "$fbv_w" -gt 0 ]; then
    echo "  fb0: simple framebuffer ${disp_w}x${disp_h} (from --view) -> ${RFB_PATH} (bash rasterizer)"
  else
    echo "  fb0: simple framebuffer ${disp_w}x${disp_h} -> ${RFB_PATH} (bash rasterizer)"
  fi
  # OPEN THE SOUND DEVICE DURING STARTUP, not on the first effect.
  # fb_sound_ready dlopen()s libasound and snd_pcm_open()s the default
  # device; on this box that is ~100-400ms, and paying it when the first
  # shot lands is a visible one-frame hitch even though every later effect
  # is queued and asynchronous. A no-card box answers 0 here and the game
  # runs silent, exactly as before.
  if [ "$sound" -eq 1 ]; then
    fb_sound_ready
  fi
  if [ "$FBWIN" = "1" ]; then
    echo "  fb0: window — none on the simple path (use FB_DUMP for a PPM)"
  fi
  # the parity harness's fixture texture (see parity_bind_tex): bound here,
  # after the surface exists and before the menu/loop, so frame 1 renders
  # with T_tex active on both paths.
  if [ "${MIMECROFT_PARITY_TEX:-}" != "" ]; then
    parity_bind_tex $MIMECROFT_PARITY_TEX
  fi

  # the stats window covers the settings menu too: a menu quit (q at
  # the pre-game menu) still reports a stats block with the menu
  # elapsed time. The game loop re-zeroes g_t0 right before its own
  # window starts, so a normal play-through is unaffected.
  gtick
  g_t0=$g_now
    if [ "$headless" -eq 0 ] && [ "$demo" -ne 1 ] && [ "$ff_frame_file" = "" ] && [ "$ff_frame_3d_file" = "" ]; then
    settings_menu
    if [ "$quit" -eq 1 ]; then
      echo "== Quit."
      print_stats
      rb_present
      music_stop
      return
    fi
    # the pre-game menu can change the DISPLAY row — apply the new canvas
    # size + re-emit the fragment shader with the new view width
    if [ "$disp_size" -ne "$sm_disp_old" ]; then
      set_display_size
      emit_fragment_shader
    fi
    sleep 0.02
  fi
  start_level
  # the terminal map needs the maze too — print it AFTER gen/placement
  # (before it showed an all-AIR placeholder: the maze is generated in
  # start_level, and the old print ran ahead of it)
  print_map_once
    # the radar base needs the maze — build it now (after gen/placement),
  # not before, so the first static layer has the real walls/treasures
  hud_build_static
    hud_static_dirty=1   # force first game-loop iteration to render+present blocks
  # block textures (generated by examples/textures at startup — cached
  # in /tmp per session so re-runs skip the generation)
  echo "  loading block textures…"
  sleep 0.02
    load_textures
    echo "  generating treasure labels…"
    load_labels
    echo "  ready."
  sleep 0.8
  frame=$((0))
  quit=$((0))
  dirty=1
  # mood music: the world exists — start the detached cavegen ambience
  # (a no-op unless --music / MIMECROFT_MUSIC=1; sends the opening mood)
  music_start
  # vsync deadline tracking: measure the actual frame period (frame-top →
  # frame-top) against the 60Hz refresh (16667µs). A period that clears
  # 20ms means the frame missed its vsync slot — it cost 2+ refresh
  # periods (the 55fps drop). Reported in the #stats vsync section.
  vsync_miss=0
  vsync_extra=0
  vsync_sum=0
  vsync_max=0
  vsync_n=0
  fp_prev_top=0
  # per-phase accumulation for the frames that MISSED the vsync deadline
  # (attributed from the fd_* deltas captured at each frame's end)
  vm_in=0; vm_anim=0; vm_disp=0; vm_mime=0; vm_render=0; vm_hudb=0
  vm_hud=0; vm_swap=0; vm_sleepa=0; vm_sleepi=0; vm_scene=0; vm_rf=0; vm_other=0
  # the previous frame's per-phase deltas + the running totals they diff
  fd_in=0; fd_anim=0; fd_disp=0; fd_mime=0; fd_render=0; fd_hudb=0
  fd_hud=0; fd_swap=0; fd_sleepa=0; fd_sleepi=0; fd_scene=0; fd_rf=0
  pl_in=0; pl_anim=0; pl_disp=0; pl_mime=0; pl_render=0; pl_hudb=0
  pl_hud=0; pl_swap=0; pl_sleepa=0; pl_sleepi=0; pl_scene=0; pl_rf=0
  # the stats window: just before the loop, so the frame buckets and
  # "other" measure ONLY the game loop (the loading above is excluded)
  gtick
  g_t0=$g_now
  # Time-based MIME stepping (real-time), not loop-iteration based: the
  # loop is a yield-not-refresh-pace loop so `frame` advances at loop
  # rate, which made `frame % mime_speed` run mimes far faster than the
  # JS original (~60fps). Keep mime_speed's meaning (frames/step at the
  # 60Hz reference) => one step every abs(mime_speed)*16667 us.
  last_mime_step_us=$g_now
  # R on the game-over screen re-runs the whole game loop with a fresh
  # run state (the outer restart loop; the inner loops are the game)
  restart=0
  while [ "$restart" -eq 0 ]; do
  while [ "$quit" -eq 0 ] && [ "$hp" -gt 0 ] && [ "$license" -gt 0 ]; do
  while [ "$quit" -eq 0 ] && [ "$hp" -gt 0 ] && [ "$license" -gt 0 ] && [ "$treasures_left" -gt 0 ]; do
    frame=$((frame + 1))
    # demo mode: auto-play for ~10s of movement (the patrol above), then
    # quit so the terminal map + the #stats block (incl. the vsync
    # breakdown) print. Wall-clock so the demo length is the same on any
    # fps; DEMO_FRAMES stays as a safety cap.
    if [ "$demo" -eq 1 ]; then
      demo_el=$((g_now - g_t0))
      if [ "$demo_el" -ge "$DEMO_MAX_US" ] || [ "$frame" -ge "$DEMO_FRAMES" ]; then quit=1; fi
    fi
    gtick
    g_last=$g_now
    # the previous frame's TOTAL period (top→top) — the vsync deadline
    # check. >20ms (1.2× the 16.67ms refresh) = the frame missed its
    # slot and cost 2+ refresh periods. The first frame has no prior top.
    if [ "$vsync" -eq 1 ] && [ "$fp_prev_top" -gt 0 ]; then
      fp_period=$((g_now - fp_prev_top))
      vsync_n=$((vsync_n + 1))
      vsync_sum=$((vsync_sum + fp_period))
      if [ "$fp_period" -gt "$vsync_max" ]; then vsync_max=$fp_period; fi
      if [ "$fp_period" -gt 20000 ]; then
        vsync_miss=$((vsync_miss + 1))
        vsync_slots=$(( (fp_period + 16666) / 16667 ))
        vsync_extra=$((vsync_extra + vsync_slots - 1))
        # attribute the missed frame's phases (its fd_* deltas, captured
        # at the end of the previous iteration)
        vm_in=$((vm_in + fd_in))
        vm_anim=$((vm_anim + fd_anim))
        vm_disp=$((vm_disp + fd_disp))
        vm_mime=$((vm_mime + fd_mime))
        vm_render=$((vm_render + fd_render))
        vm_hudb=$((vm_hudb + fd_hudb))
        vm_hud=$((vm_hud + fd_hud))
        vm_swap=$((vm_swap + fd_swap))
        vm_sleepa=$((vm_sleepa + fd_sleepa))
        vm_sleepi=$((vm_sleepi + fd_sleepi))
        vm_scene=$((vm_scene + fd_scene))
        vm_rf=$((vm_rf + fd_rf))
        vm_other=$((vm_other + fp_period - fd_in - fd_anim - fd_disp - fd_mime - fd_render - fd_hudb - fd_hud - fd_swap - fd_sleepa - fd_sleepi))
      fi
    fi
    fp_prev_top=$g_now
    fp_t0=$g_now
    # THE WINDOW'S MESSAGES (runtime/fbdev.h): a resize is not a keystroke.
    # fbwin queues "resize WxH" once the user has dragged the window to a new
    # size — coalesced to the size the hand stopped on, so one gesture is one
    # message — and the display adopts it here, so the frame is drawn at the
    # size it is shown at. Headless (or on a plain framebuffer) the answer is
    # "" and this costs one call per frame.
    wmsg=$(fb_window_msg)
    if [ "$wmsg" != "" ]; then
      wr_sz=${wmsg#resize }
      wr_ok=0
      case $wr_sz in *x*) wr_ok=1 ;; esac
      wr_w=${wr_sz%x*}
      wr_h=${wr_sz#*x}
      case $wr_w in ''|*[!0-9]*) wr_ok=0 ;; esac
      case $wr_h in ''|*[!0-9]*) wr_ok=0 ;; esac
      if [ "$wr_ok" -eq 1 ]; then win_resize $wr_w $wr_h; fi
    fi
    # While a glide runs, keep DRAINING the key queue. A held turn key
    # auto-repeats (~30/s); leaving those events queued made the camera keep
    # turning for many steps after the key was released. Turns are coalesced
    # to "still held" (turn_held_frame); one non-turn key is remembered and
    # applied when the glide ends.
    if [ "$anim" -eq 1 ]; then
      _k=$(key_name)
      case $_k in
        *ArrowLeft*|*ArrowRight*) turn_held_frame=$frame ;;
        "") ;;
        # An `&&` list assignment is NOT an Assign in the IR — it is an
        # `assign(...)` call inside the And, which the string-length
        # analysis does not see, so `pending_key=""` was the only visible
        # write and the var got `char[1]`. `pending_key=$_k` was then
        # `strcpy(pending_key, "ArrowUp")` -> FORTIFY abort (exit 134),
        # reproduced headless at 320x240 with music OFF. The explicit `if`
        # form lowers to a real Assign whose RHS is the unbounded _k, so
        # the var stays a heap `char *`. Keep this shape.
        *) if [ -z "$pending_key" ]; then pending_key=$_k; fi ;;
      esac
    fi
    # one action at a time: input is queued until the current glide ends
    if [ "$anim" -eq 0 ]; then
      # demo auto-play: scripted patrol so the demo exercises MOVEMENT + the
      # per-frame renders (an idle demo never re-renders — the view is
      # cached — so the vsync stats would show nothing). Keys land when the
      # previous glide finished (anim=0, 25-frame spacing > the 0.2s glide).
      if [ "$demo" -eq 1 ]; then
        # A QUEUED KEY WINS OVER THE PATROL. The bounty is a fixed scene, and
        # the patrol only re-renders while a glide of its own is running: with
        # no input (the default) this changes nothing, but a bench that keeps
        # a movement key in the queue gets a scene whose view changes on EVERY
        # iteration — the only way a frame rate can be measured on this path.
        if [ -n "$pending_key" ]; then keys=$pending_key; pending_key=""; else keys=$(key_name); fi
        if [ "$keys" = "" ]; then
        case $((frame % 200)) in
          25)  keys="w" ;;
          50)  keys="w" ;;
          75)  keys="w" ;;
          100) keys="ArrowRight" ;;
          125) keys="w" ;;
          150) keys="w" ;;
          175) keys="w" ;;
          *)   keys="" ;;
        esac
        fi
      else
        if [ -n "$pending_key" ]; then keys=$pending_key; pending_key=""; else keys=$(key_name); fi
      fi
      # THE CLOSE BUTTON (native window only). fb_window_closed returns 0
      # when there is no window at all, so this test is false on every
      # file/headless run and only fires when the WM asked the fbwin
      # window to go away (it does NOT fire on a close that never
      # happened — see the polarity note in fbdev.c).
      if fb_window_closed; then quit=1; fi
      fx=${DIR_X[$yaw]}
      fz=${DIR_Z[$yaw]}
      bx=$((0 - fx))
      bz=$((0 - fz))
      case $keys in
        *q*)
          quit=$((1))
          ;;
        # Esc opens the settings menu mid-game (pause); Esc/SPACE close it
        *Escape*)
          settings_menu live
          dirty=1
          # the menu's C-wipe cleared the HUD layer (static + labels) —
          # rebuild the base and redraw the labels next frame
          hud_static_dirty=1
          ;;
        *space*)
          shoot
          dirty=1
          ;;
        *ArrowLeft*)
          start_turn 3
          ;;
        *ArrowRight*)
          start_turn 1
          ;;
        # ArrowUp/ArrowDown contain the letter 'w' — they must be matched
        # BEFORE *w*/*s* or both would fall through to "move forward"
        *ArrowUp*)
          try_anim_move $fx $fz
          ;;
        *ArrowDown*)
          try_anim_move $bx $bz
          ;;
        *w*)
          try_anim_move $fx $fz
          ;;
        *s*)
          try_anim_move $bx $bz
          ;;
        *a*)
          try_anim_move $fz $bx
          ;;
        *d*)
          try_anim_move $bz $fx
          ;;
      esac
      if [ "$anim" -eq 1 ]; then
        dirty=1
      fi
    fi
    gspan "input"
    # advance the camera glide by wall time; snap the discrete state
    # when the 0.2s action completes (keys unlock for the next action)
    if [ "$anim" -eq 1 ]; then
      gtick
      anim_el=$((g_now - anim_t0))
      dirty=1
      anim_ms_us=$((anim_ms * 1000))
      if [ "$anim_el" -ge "$anim_ms_us" ]; then
        px=${an[3]}
        pz=${an[4]}
        yaw=${an[5]}
        anim=0
        # A quarter turn ENDS exactly on a cardinal. Continue to the next one
        # only if a rotate key was seen in the last few frames (still held);
        # a release stops right here instead of replaying queued repeats.
        if [ "$anim_kind" -eq 1 ] && [ $((frame - turn_held_frame)) -le 3 ]; then
          turn_held_frame=-100
          start_turn "$anim_turn_tt"
        else
          anim_kind=0
        fi
        # the glide just completed — refresh the FPS readouts from THIS
        # animation: W = frames / glide duration, A = frames / (glide
        # duration − sleeps). The old fixed 60-frame window sampled wall
        # time including idle pacing, so the numbers drifted with how
        # much the game slept.
        if [ "${afr[0]}" -gt 0 ]; then
          anim_dur=$((g_now - anim_t0))
          if [ "$anim_dur" -gt 0 ]; then
            fps_nv=$((afr[0] * 1000000 / anim_dur))
            if [ "$fps_nv" -gt 0 ]; then fps=$fps_nv; fi
            anim_active=$((anim_dur - afr[1]))
            if [ "$anim_active" -gt 0 ]; then
              afps_nv=$((afr[0] * 1000000 / anim_active))
              if [ "$afps_nv" -gt 0 ]; then afps=$afps_nv; fi
            fi
            digits_dirty=1
          fi
        fi
        # arrived: if the destination cell holds a hidden treasure, the
        # walk-in claims it (shooting one never does)
        get_cell $px 1 $pz
        if [ "$gv" -eq "$TREASURE" ]; then
          claim_treasure $px $pz
        fi
      fi
    fi
    gspan "anim"
    compute_display
    # the eye ducks/steps up as the cell overhead changes (cheap: one
    # cell read; render_frame reads crouched for the camera height)
    update_crouch
    # muzzle flash lifetime: a few loop frames of flash, then force a
    # clear render so the flash doesn't linger frozen on a static scene.
    # 'dirty' is a DEAD flag (the view_key cache made it a no-op), so
    # the expiry needs its own flag or the retained back buffer keeps
    # showing the last flash frame until the next camera move.
    if [ "$muzzle" -gt 0 ]; then
      muzzle=$((muzzle - 1))
      if [ "$muzzle" -eq 0 ]; then
        flash_done=1
      fi
    fi
    gspan "disp"
    # mime step cadence — mime_speed is SIGNED: positive = hunt,
    # negative = flee, 0 = frozen. The magnitude sets the real-time
    # cadence (mime_speed's original meaning: frames/step at 60Hz), NOT a
    # loop-iteration modulus (the loop is yield-not-refresh-pace so frame
    # advances at loop rate). Step when >= abs(mime_speed)*16667 us have
    # elapsed; advance by whole intervals to stay phase-accurate without
    # bursting after a stall.
    mspeed_abs=$mime_speed
    if [ "$mspeed_abs" -lt 0 ]; then mspeed_abs=$((0 - mspeed_abs)); fi
    if [ "$MIMES_ON" -eq 1 ] && [ "$mspeed_abs" -ne 0 ]; then
      mime_step_us=$((mspeed_abs * 16667))
      mime_step_due=$((last_mime_step_us + mime_step_us))
      if [ "$g_now" -ge "$mime_step_due" ]; then
        update_mimes
        if [ "$mimes_moved" -eq 1 ]; then dirty=1; fi
        # advance by whole intervals (catch up without burst); anchor to
        # now if we fell very far behind (e.g. long pause/menu)
        last_mime_step_us=$((last_mime_step_us + mime_step_us))
        mime_step_due2=$((last_mime_step_us + mime_step_us))
        if [ "$g_now" -ge "$mime_step_due2" ]; then
          last_mime_step_us=$g_now
        fi
      fi
    elif [ "$MIMES_ON" -eq 1 ]; then
      : # frozen (mime_speed == 0)
    fi
    # mood music: at most one FIFO write on a mood/injured transition
    music_tick
    gspan "mime"
    # The 3D view is a pure function of the camera pose + the map + the
    # mime positions, so it is CACHED: re-render (the ~768 cell scan +
    # GL dispatch) only when one of those changed. The key carries the
    # CONTINUOUS pose (dpcx_ms/dpcz_ms/dpyw_ms, not the rounded
    # dpx/dpz/dyaw): during a glide every frame advances the camera, so
    # every animation frame re-renders and the world eases instead of
    # freezing until the discrete cell/yaw flips at the halfway point.
    # Idle frames keep a constant key (px·1000 / yaw·90000), so the
    # static view still caches. map_ver bumps on every cell write,
    # mimes_ver on every mime move/die.
    # the crawl sway: crouched AND mid-glide (a crawl), the camera
    # sways ~1/4 block (250 milli) left-right, perpendicular to the
    # facing — a lazy sine sweep (period 1.2s, from the SCOS table) so
    # the crawl reads as a body sway instead of a static duck. swr[]
    # (array = store-consistent) carries the offset into render_frame;
    # the sway phase also keys the view cache (crouched+glide only).
    swr=(0 0)
    swk=0
    if [ "$crouched" -eq 1 ] && [ "$anim" -eq 1 ]; then
      sw_ph=$(( (g_now % 1200000) * 360 / 1200000 ))
      sw_v=$(( SCOS[$sw_ph] * 250 / 1000 ))
      swr[0]=$(( sw_v * (0 - DIR_Z[$dyaw]) ))
      swr[1]=$(( sw_v * DIR_X[$dyaw] ))
      swk=$((g_now / 50000))
    fi
    view_key="$dpcx_ms $dpcz_ms $dpyw_ms $crouched $map_ver $mimes_ver $swk"
    # MIMECROFT_FORCE_ANIM=1 makes the view key change every frame, so the
    # loop renders and presents EVERY frame instead of only when the camera
    # or the world moved. --demo idles between scripted walks, and a
    # presented-frames/s figure taken over idle frames measures the cache,
    # not the renderer. This is the measurement hook for the frame-rate
    # work (nothing about the picture changes: it only defeats the
    # view cache).
    if [ "${MIMECROFT_FORCE_ANIM:-}" != "" ]; then view_key="$view_key $frame"; fi
    hud_swap=0
    render_reuse_world=0
    if [ "$view_key" != "$prev_view_key" ]; then
      render_frame
      prev_view_key=$view_key
      # the 3D view moved — the treasure labels must track it
      labels_dirty=1
      gspan "render"
      hud_swap=1
    elif [ "$digits_dirty" -eq 1 ] || [ "$muzzle" -gt 0 ] || [ "$hud_static_dirty" -eq 1 ] || [ "$flash_done" -eq 1 ] || [ "$labels_dirty" -eq 1 ]; then
      # HUD-only frame (FPS digits, muzzle flash, static rebuild): the
      # presented frame is retained (preserveDrawingBuffer) WITH the old
      # HUD baked in, and the HUD layer erases can't reach it — re-render
      # the world so the floor/ceiling planes cover the stale pixels
      # (ghost triangle / mimes / FPS / muzzle) before the new HUD draws.
      # The world geometry is identical to the last render (view_key
      # unchanged) — reuse the cached block payload to skip the 768-cell
      # scene rebuild/string build (the dominant CPU cost of this path).
      render_reuse_world=1
      render_frame
      render_reuse_world=0
      prev_view_key=$view_key
      gspan "render"
      hud_swap=1
      flash_done=0
      # A HUD-only frame where the labels did not move (no view change)
      # is fine: draw_hud_canvas will re-blit the current labels from the
      # label arrays (lt_*/mbl_*) at their current projected positions.
      # Settings-menu label-position changes (menu_move up/down) dirty the
      # labels on the next frame; refresh here so the HUD-only path still
      # presents them.
      if [ "$labels_dirty" -eq 1 ]; then
        :
      fi
    fi
    # `--first-frame-3d FILE`: dump the 3D layer alone (rows hold only
    # render_frame's cubes — draw_hud_canvas has not run yet) and quit.
    # Lets the 3D rasterizer compare against the oracle's 3D without the
    # HUD on either side contributing pixels.
    if [ "$ff_frame_3d_file" != "" ] && [ "$frame" -eq 1 ]; then
      rb_dump_ppm "$ff_frame_3d_file"
      echo "first-frame-3d: wrote $ff_frame_3d_file"
      quit=1
    fi
    # the HUD needs presenting when the view changed, a digit group is
    # dirty (score/hp/art/fps), the muzzle flash is live, or the static
    # radar base was rebuilt — otherwise nothing on screen changed and
    # the frame is fully static (no swap; the keyboard heartbeat below
    # keeps the grab alive)
    if [ "$hud_swap" -eq 1 ] || [ "$digits_dirty" -eq 1 ] || [ "$muzzle" -gt 0 ] || [ "$hud_static_dirty" -eq 1 ]; then
      fp_swapped=1
      draw_hud_canvas
      gspan "hud"
      rb_present
      presents=$((presents + 1))
      gspan "swap"
      # counted HERE, at the loop's top level: an increment inside rb_present
      # updated a function-local copy (measured: 76 counted against 332
      # fb_present calls on the same run), so the counter has to live where
      # the global is visible. One rb_present = one presented frame.
      fps_rendered=$((fps_rendered + 1))
      if [ "$anim" -eq 1 ]; then afr[0]=$((afr[0] + 1)); fi
    else
      fp_swapped=0
      # keyboard heartbeat: the device releases keys 2s after the last
      # swap — a bare swap (the back buffer is unchanged) every ~1s
      # keeps the game's keyboard grab alive while idling. (frame % 100
      # at ~10ms/frame ≈ 1s — comfortably inside the 2s window even
      # when a render burst slows a few frames; 190 was ~1.5s+overhead,
      # so the window expired on slow machines and keys stopped arriving)
      hb=$((frame % 100))
      if [ "$hb" -eq 0 ]; then
        rb_present
        presents=$((presents + 1))
      fi
    fi
    # fps: rendered frames per wall-second, sampled every 60 frames
    # (~1s at 60fps), and the digits refresh every sample — the old
    # 100-frame window + value-changed-only redraw left the readout
    # stale (it only moved when damage dirtied the digits).
    fps_w=$((frame % 60))
    if [ "$fps_w" -eq 0 ]; then
      gtick
      fps_t=$g_now
      if [ "$fps_t0" -gt 0 ]; then
        fps_dt=$((fps_t - fps_t0))
        if [ "$fps_dt" -gt 0 ] && [ "$fps_rendered" -gt 0 ]; then
          fps_nv=$((fps_rendered * 1000000 / fps_dt))
          if [ "$fps_nv" -ne "$fps" ]; then
            fps=$fps_nv
          fi
        fi
        fps_rendered=0
        digits_dirty=1
      fi
      fps_t0=$fps_t
    fi
    # A-FPS is updated ONLY at glide completion (see the animation-end
    # block above) — the old 60-frame window sampled wall time including
    # idle pacing and assumed a fixed 60-frame window. The glide formula
    # uses the animation's ACTUAL frame count (afr[0]) and active time
    # (glide duration − sleeps), so it needs no window assumption.
    # frame budget: vsync ON = one frame per display refresh (60Hz →
    # 16.7ms), OFF = the legacy 100fps cap (10ms). Either way the
    # leftover is the sleep; a leftover ≤3ms is a minimum YIELD instead
    # (the browser clamps <4ms timeouts up to ~4-10ms, so sleeping
    # 1-3ms would cost more than yielding with setTimeout(0)). With
    # vsync on the work (~9ms) leaves a REAL ≥4ms sleep, so the clamp
    # never bites and every frame paints exactly once.
    gtick
    fp_el=$((g_now - fp_t0))
    # frame pacing: fb_present is the frame boundary — on a window it
    # blits at once, on a real framebuffer the draws already landed — so a
    # presented frame needs no CPU sleep (sleeping would
    # overshoot the slot — the 55fps misses). An IDLE frame (nothing
    # presented, fp_swapped=0) has no rAF to pace it — sleep it to the
    # refresh period instead of the old 10ms/100fps cap, so the refresh
    # rate is the ONLY fps limiter (the loop never spins faster than the
    # display). Same for both vsync settings.
    if [ "$fp_swapped" -eq 1 ]; then
      fp_wait=0
    else
      # A YIELD, NOT A REFRESH PACE. This budget applies only to an IDLE
      # frame -- one that presented nothing, so there is no refresh slot to
      # land in and the only job of the sleep is to hand the CPU back
      # (without it the loop spins at 100% between renders).
      #
      # It is NOT 16.7ms: pacing idle frames to a full refresh puts a floor
      # of ~16.7ms under the run's AVERAGE frame time by construction (the
      # average then measures the pacer, not the renderer), and a loaded
      # box stretches a 10-16ms nanosleep into 20-25ms, which is how this
      # same binary reported 14ms/frame one minute and 31ms the next. 5ms
      # is long enough that an idle loop is asleep ~90% of the time and
      # short enough that the frames it pads stay far inside the 16.9ms
      # bar even when nanosleep overshoots.
      fp_budget=1000
      if [ "$fp_el" -lt "$fp_budget" ]; then
        fp_wait=$(((fp_budget - fp_el + 999) / 1000))
        # NO "1-3ms IS NOT WORTH A SLEEP" CLAMP HERE. That rule belongs to
        # the browser device, where a sub-4ms setTimeout is clamped UP to
        # 4-10ms and costs more than yielding; this path's sleep is
        # fb_sleep_us, an in-process nanosleep that honours what it is
        # asked. With the clamp, a 1ms budget became fp_wait=0 and the
        # loop spun; without it, an idle frame sleeps 1ms and the loop is
        # quiet. 1ms still bounds the spin: an idle frame's own work is
        # ~0.2ms, so the loop is asleep ~80% of the time between renders.
        if [ "$fp_wait" -lt 1 ]; then fp_wait=0; fi
      else
        fp_wait=0
      fi
    fi
    # PACED IN THE RUNTIME, NOT WITH `sleep`. `sleep 0.013` fork+execs
    # /bin/sleep and takes 4-6ms longer than asked on this box, so a frame
    # with 5ms of work and 13ms of requested wait spent ~23ms -- past the
    # 16.7ms refresh. fb_sleep_us is a nanosleep in the frame's own
    # process: no fork, no overshoot, and the wait lands in the slot.
    if [ "$fp_wait" -gt 0 ]; then
      # THE ARGUMENT GOES THROUGH A VARIABLE. `fb_sleep_us $((...))` is not
      # lowered to a direct call by the compiler (an arithmetic expansion is
      # not a simple word), so it fell through to the generic command path
      # and every idle frame fork+exec'd `sh -c "bash -c 'fb_sleep_us
      # 10000'"` -- two process spawns and a bash startup per paced frame,
      # ~10-15ms on this box, which is what made the same binary measure
      # 14ms one minute and 31ms the next (and it is why the frame's time
      # tracked the machine's load instead of its own work). A bare variable
      # is a simple word, so this is the in-process nanosleep the comment
      # above always claimed it was.
      fp_sleep_us=$((fp_wait * 1000))
      fb_sleep_us $fp_sleep_us
    fi
    if [ "$anim" -eq 1 ]; then afr[1]=$((afr[1] + fp_wait * 1000)); fi
    fp_t0=$g_now
    # the sleep itself + the fps-sampling tail of the frame. The pacing
    # yield is split by intent: during an ACTION GLIDE (anim=1) the
    # frame just rendered a moving camera, so this sleep paces a busy
    # frame; IDLE frames (nothing moved, the view cached) are pure
    # pacing with nothing to do.
    if [ "$anim" -eq 1 ]; then
      gspan "sleepa"
    else
      gspan "sleepi"
    fi
    # capture this frame's per-phase deltas — attributed to the vsync-miss
    # stats when the NEXT frame-top detects this frame overshot the refresh
    fd_in=$((g_in - pl_in)); pl_in=$g_in
    fd_anim=$((g_anim - pl_anim)); pl_anim=$g_anim
    fd_disp=$((g_disp - pl_disp)); pl_disp=$g_disp
    fd_mime=$((g_mime - pl_mime)); pl_mime=$g_mime
    fd_render=$((g_render - pl_render)); pl_render=$g_render
    fd_hudb=$((g_hudb - pl_hudb)); pl_hudb=$g_hudb
    fd_hud=$((g_hud - pl_hud)); pl_hud=$g_hud
    fd_swap=$((g_swap - pl_swap)); pl_swap=$g_swap
    fd_sleepa=$((g_sleepa - pl_sleepa)); pl_sleepa=$g_sleepa
    fd_sleepi=$((g_sleepi - pl_sleepi)); pl_sleepi=$g_sleepi
    fd_scene=$((g_scene - pl_scene)); pl_scene=$g_scene
    fd_rf=$((g_rf - pl_rf)); pl_rf=$g_rf
    # `--first-frame FILE`: frame 1 just presented — dump + quit. Lands
    # after the rb_present above and before frame 2 moves anything.
    if [ "$ff_frame_file" != "" ] && [ "$frame" -eq $ff_frame_n ]; then
      draw_hud_canvas
      fb_present
      rb_dump_ppm "$ff_frame_file"
      echo "first-frame: wrote $ff_frame_file frame $frame"
      quit=1
    fi
  done
    # the level ended: every artifact recovered, or the board mined out
    if [ "$quit" -eq 1 ] || [ "$hp" -le 0 ] || [ "$license" -le 0 ]; then
      break
    fi
    if [ "$found_count" -ge "$treasures_placed" ]; then
      # LEVEL CLEARED — the popup blocks until the player dismisses it
      level_clear_popup
      if [ "$quit" -eq 1 ]; then
        break
      fi
      level=$((level + 1))
      hp=$((hp + 1))
      if [ "$hp" -gt "$maxhp" ]; then hp=$maxhp; fi
      digits_dirty=1
      start_level
      echo ""
      echo "  ── LEVEL $level — $TREASURE_TOTAL artifacts hidden · MIME damage 1-$level ──"
    else
      # mined out — one or more artifacts were SHATTERED by shooting, so
      # this board can't be completed; the dig still moves on to the
      # next level (the licence carries the real penalty: three strikes
      # revoke it and end the game). No heal — it wasn't a clean win.
      # The popup + pause (SPACE/Enter/move; q quits) makes the
      # transition a deliberate beat, exactly like LEVEL CLEARED.
      mined_out_popup
      if [ "$quit" -eq 1 ]; then
        break
      fi
      level=$((level + 1))
      digits_dirty=1
      start_level
      echo ""
      echo "  ── MINED OUT — an artifact was lost; LEVEL $level begins (licence $license / 3) ──"
    fi
  done
  # the player LOST (hp 0 or licence revoked): freeze on a GAME OVER
  # popup (like MINED OUT) instead of cutting straight to the shell —
  # the player dismisses it (SPACE / Enter / a move key; q quits). The
  # auto-play demo skips the pause (it must quit + print its stats).
  if [ "$hp" -le 0 ] || [ "$license" -le 0 ]; then
    if [ "$demo" -eq 0 ]; then
      game_over_popup
    fi
  fi
  if [ "$restart" -eq 1 ]; then
    # R on the game-over screen: a fresh game — reset the run state,
    # regenerate the maze + the HUD, and re-run the loop (the block
    # textures / labels are cached in /tmp, so this is fast)
    level=1
    score=0
    maxhp=10
    hp=10
    license=3
    frame=0
    quit=0
    dirty=1
    music_happy_until=0
    music_drop_frame=0
    vsync_miss=0; vsync_extra=0; vsync_sum=0; vsync_max=0; vsync_n=0
    fp_prev_top=0
    vm_in=0; vm_anim=0; vm_disp=0; vm_mime=0; vm_render=0; vm_hudb=0
    vm_hud=0; vm_swap=0; vm_sleepa=0; vm_sleepi=0; vm_scene=0; vm_rf=0; vm_other=0
    fd_in=0; fd_anim=0; fd_disp=0; fd_mime=0; fd_render=0; fd_hudb=0
    fd_hud=0; fd_swap=0; fd_sleepa=0; fd_sleepi=0; fd_scene=0; fd_rf=0
    pl_in=0; pl_anim=0; pl_disp=0; pl_mime=0; pl_render=0; pl_hudb=0
    pl_hud=0; pl_swap=0; pl_sleepa=0; pl_sleepi=0; pl_scene=0; pl_rf=0
    g_in=0; g_anim=0; g_disp=0; g_mime=0; g_render=0; g_hudb=0
    g_hud=0; g_swap=0; g_sleepa=0; g_sleepi=0; g_scene=0; g_rf=0; g_setup=0
    start_level
    print_map_once
    hud_build_static
    hud_static_dirty=0
    load_labels
    echo "  ready."
    sleep 0.8
    gtick
    g_t0=$g_now
    continue
  fi
  break
  done
  rb_present
  echo ""
  if [ "$quit" -eq 1 ]; then
    echo "== Quit at level $level. Score $score — $found_count artifacts this level. =="
  elif [ "$hp" -le 0 ]; then
    echo "╔════════════════════════════════════════════╗"
    echo "║  GAME OVER — the MIMEs got you on level $level. ║"
    echo "║  $found_count / $TREASURE_TOTAL artifacts recovered.  ║"
    echo "║  Score: $score                             ║"
    echo "╚════════════════════════════════════════════╝"
  elif [ "$license" -le 0 ]; then
    echo "╔════════════════════════════════════════════╗"
    echo "║  GAME OVER — LICENCE REVOKED.               ║"
    echo "║  You shot three artifacts; the Archeology   ║"
    echo "║  Board revoked your licence. Score: $score  ║"
    echo "╚════════════════════════════════════════════╝"
  else
    echo "╔════════════════════════════════════════════╗"
    echo "║  GAME OVER — the MIMEs got you on level $level. ║"
    echo "║  $found_count / $TREASURE_TOTAL artifacts recovered.  ║"
    echo "║  Score: $score                             ║"
    echo "╚════════════════════════════════════════════╝"
  fi
  print_stats
  # a scripted / CI run wants a picture, and the RAM backend has no
  # display: dump the final surface as a P6 PPM. $FB_DUMP names the file
  # (and, above, implies a silent menu-less run). No-op when a real
  # /dev/fb0 is open — that surface IS the display.
  if [ "$FB_DUMP" != "" ]; then
    rb_dump_ppm "$FB_DUMP"
    echo "  frame dumped: $FB_DUMP"
  fi
  # stop the mood-music engine (fade-out request + kill; the launcher's
  # orphan guard is the backstop if this never runs)
  music_stop
}

main
# unique marker 12345
