#!/usr/bin/env bash
# The pin scripts copy bash-O4 into a temp dir, so its exe-relative
# sh2perl discovery no longer resolves; name the tree explicitly.
export BASH_O4_SH2PERL="${BASH_O4_SH2PERL:-$(cd "$(dirname "$0")/../../.." && pwd)/sh2perl}"
# fb0 device-contract conformance corpus.
#
# The fb0 channel (frames in, geometry and pixels out) is the whole surface a
# transpiled program sees, and every clause of it is checked here by a TINY
# program whose output is compared against a golden written as TEXT — the
# expectations live next to the program in `cases/NN-*.golden`, one clause per
# line, so a person can read what the case claims without a pixel viewer:
#
#   size  W H         the captured frame is exactly W*H*4 bytes (sets W/H)
#   all   RRGGBB      every pixel of the frame is this colour
#   px    X Y RRGGBB  this one pixel is this colour
#   row   Y RRGGBB    every pixel of row Y is this colour
#   stdout TEXT       the program printed exactly this line
#
# The frame a case reads back is `cat /dev/fb0 > out.bin` (the read side of
# the same contract), so the corpus exercises the read path on every pixel
# case instead of trusting an internal dump. `check.py` turns a golden plus
# that frame into a verdict, and its EXIT STATUS is the verdict — a checker
# that could not compare can never read as a pass.
#
# Second section: the writes the lift REFUSES. `cases/refuse/r*.sh` are
# programs that would compile to a doomed fopen("/dev/fb0"); the driver
# requires the C backend's `#error` to name the producer (its `.expect`
# fragment) and the JIT to fail the build rather than run it.
#
# Also: the `printf '%b'` ESCAPE DIFFERENTIAL (cases/escapes/matrix.txt).
# fb_frame_b re-implements printf's escape grammar, and no pixel golden can
# tell "the shell would have written these bytes" from "the device thought
# so". So each matrix line is decoded by real bash and, through the emitted
# `printf '%b' '...' > /dev/fb0` lift, by the device — and the bytes must
# agree. The SAME table is then decoded at the decoder level (raw bytes,
# alpha included), because /dev/fb0 does not carry a pixel's X byte and that
# quarter of every case would otherwise be invisible. Run it alone with
# `run.sh escapes`.
#
# Also: the world-xz tiling rule (`#define FB_WIDE_X` in fbdev.h). It has one
# definition and three consumers — the device's `fb_wide_box`, the emitted
# `blocks` vertex stage, and the painter's generated `rbc_is_wide` — and
# wide-size-matrix.sh runs the boundary sizes through all three. Each size is
# a check.
#
# Also: the level's treasure count. `print_map_once` prints the board before
# the demo loop with one `?` per treasure cell, so the board IS the placed
# count; tools/fb_treasure_pin.sh counts those cells and compares them with the
# script's own `TREASURE_TOTAL`. Frame 1 cannot answer this — no treasure cell
# is on screen there — so a front-end fold that rewrites `$TREASURE_TOTAL`
# through `$TREASURE` (the guard becomes `"7_TOTAL"`, which reads as 7) left
# every pixel golden green and the level unplayable. One check.
#
# Third section: the same fixtures through the NON-C backends (perl js go
# python rust). Every backend REFUSES the write at compile time — the C
# target inside the generated program (`#error`), every other target before
# it emits a line — so the guard is: a nonzero exit, the pinned sentence
# (`cases/refuse/*.nonc`, @TARGET@ = backend name, every `.nonc` a case and
# no fixture unlisted), and NO output at all (no source, no binary, no
# open("/dev/fb0") or redirect to it). Without it a reworded or dropped
# refusal would ship a doomed file write silently. Needs otranspilerl-cli
# (OTRANSPILERL_CLI=... to point at one); a missing CLI FAILS, it never skips
# — which is why `core` needs it too.
#
# Frame-write vs pending-world-frame precedence is asserted HERE, at the
# pixel level: 11-frame-beats-world (a submitted world frame) and
# 12-frame-beats-recorded (draws recorded into the open frame) both run with
# SH2_FB_GPU=1, write a frame over the world, and read the surface back — the
# written frame must own its pixels and the world must have landed underneath.
# `run_damage_parity` then runs tools/fb_damage_parity.sh as part of `core`: it
# pins the damage inputs (SH2_FB_DAMAGE=crt/corrupt/crack=N/flash), renders
# each state through the GPU path and the CPU reference, and requires frames
# 1/2/4 to match exactly — so a GPU frame beyond the first, or one under a
# damage state, is compared rather than assumed. Those checks are counted like
# every other case; a box with no GPU frame reports SKIP with the reason.
#
# The whole corpus is one command (see README.md):
#
#     bash bash-o4/tools/fb0_conformance/run.sh
#
# Usage:  tools/fb0_conformance/run.sh [-v] [core|escapes|verbs]
#         BASH_O4_BIN=/path/to/bash-O4 to test a specific build
#         SH2_FB_GPU=1 to run the world cases with the GPU route as well
# Exits 0 only when every case matches.
#
#   core     the whole corpus, including the non-C section (it needs
#            otranspilerl-cli as well as bash-O4). This is what `cargo test`
#            runs (tests/fb0_conformance.rs passes $CARGO_BIN_EXE_bash-O4).
#   escapes  only the %b differential.
#   verbs    only the --emit-shader/--check vocabulary section.

set -u

# The oracle is the `%b` builtin of the shell running this file. Under dash
# (or any non-bash) the script would still parse some of this, then compare
# against a different grammar; refuse before that can look like a result.
if [ -z "${BASH_VERSION:-}" ]; then
    echo "fb0-conformance: run this with bash, not sh — its printf '%b' is the oracle" >&2
    exit 2
fi

HERE=$(cd "$(dirname "$0")" && pwd)

BIN=${BASH_O4_BIN:-$HERE/../../target/release/bash-O4}
ONLY=${1:-}
VERBOSE=
[ "$ONLY" = -v ] && { VERBOSE=-v; ONLY=; }
CASES=$HERE/cases
CHECK=$HERE/check.py
TMP=$(mktemp -d "${TMPDIR:-/tmp}/fb0-conformance.XXXXXX") || exit 1
trap 'rm -rf "$TMP"' EXIT

fail=0
ok=0
skip=0
esc_cases=0

[ -x "$BIN" ] || {
    echo "fb0-conformance: no bash-O4 at $BIN (build it: cargo build --release)" >&2
    exit 2
}

# The JIT links the driver library out of the SAME build tree as the binary
# (release for the documented command; debug when `cargo test` hands us
# $CARGO_BIN_EXE_bash-O4), and the GPU host is dlopen'd from it, so derive the
# directory from the binary instead of hard-coding target/release.
BIN_DIR=$(cd "$(dirname "$BIN")" && pwd)
export LD_LIBRARY_PATH="${LD_LIBRARY_PATH:+$LD_LIBRARY_PATH:}$BIN_DIR"

# Non-C diagnostic section: the CLI that renders the other backends.
NON_C_TARGETS="perl js go python rust"
CLI=${OTRANSPILERL_CLI:-}
if [ -z "$CLI" ]; then
    for c in "$HERE/../../../otranspilerl/target/release/otranspilerl-cli" \
             "$HERE/../../../otranspilerl/target/debug/otranspilerl-cli"; do
        [ -x "$c" ] && { CLI=$c; break; }
    done
fi

run_case() {
    sh=$1
    name=$(basename "$sh" .sh)
    golden=$CASES/$name.golden
    dir=$TMP/$name
    mkdir -p "$dir"
    # A case may pin runtime env for itself on one `# env: A=1 B=2` line, so
    # the cases that must take the GPU route ask for it (SH2_FB_GPU=1) while
    # every other case stays on the CPU route the corpus has always used.
    envline=$(sed -n 's/^# env: //p' "$sh" | head -1)
    ( cd "$dir" && env $envline FBWIN=off "$BIN" "$sh" > stdout.txt 2> stderr.txt )
    rc=$?
    if [ $rc -ne 0 ]; then
        echo "  FAIL $name: exit $rc"
        sed -n '1,6p' "$dir/stderr.txt" | sed 's/^/       /'
        fail=$((fail + 1))
        return
    fi
    if ! python3 "$CHECK" "$golden" "$dir/out.bin" "$dir/stdout.txt" \
            > "$dir/verdict.txt" 2>&1; then
        echo "  FAIL $name"
        sed 's/^/       /' "$dir/verdict.txt"
        [ -n "$VERBOSE" ] && sed -n '1,4p' "$dir/stderr.txt" | sed 's/^/       log: /'
        fail=$((fail + 1))
    else
        echo "  ok   $name"
        ok=$((ok + 1))
        [ -n "$VERBOSE" ] && sed -n '1,4p' "$dir/stderr.txt" | sed 's/^/       log: /'
    fi
}

run_refusal() {
    sh=$1
    name=$(basename "$sh" .sh)
    expect_file=$CASES/refuse/$name.expect
    cfile=$TMP/$name.c
    if [ ! -s "$expect_file" ]; then
        echo "  FAIL $name: missing or empty ${name}.expect"
        fail=$((fail + 1))
        return
    fi
    expect=$(cat "$expect_file")
    # `@FILE@` is the fixture's basename: the diagnostic names the path the
    # compiler was given (an absolute path in this harness), and pinning the
    # absolute path would make the corpus depend on where the tree lives.
    expect=${expect//@FILE@/$(basename "$sh")}
    # `SH2_UU_FFI=0`: a refusal fixture is about the DEVICE WRITE, not about
    # the utility-backend seam. With uu-ffi on, `cp`'s render references
    # uu_run.h, so on a box without the (uncommitted) libcoreutils_ffi.so the
    # JIT refuses for THAT reason first and the fbdev-frame diagnostic never
    # prints — the case would pass or fail depending on an ignored build
    # artifact. Off, the refused write is the first and only failure.
    SH2_UU_FFI=0 "$BIN" --emit-c "$sh" > "$cfile" 2> "$TMP/$name.emit.err"
    if ! grep -q '^#error "fbdev-frame:' "$cfile"; then
        echo "  FAIL $name: --emit-c has no #error (the write compiled)"
        fail=$((fail + 1))
        return
    fi
    if ! grep -qF "$expect" "$cfile"; then
        echo "  FAIL $name: the #error does not name the producer ($expect)"
        grep '^#error' "$cfile" | head -2 | sed 's/^/       /'
        fail=$((fail + 1))
        return
    fi
    # The refusal must not smuggle the doomed write into the generated file
    # behind its #error. Every remaining reference to the device node outside
    # the diagnostics is evidence that a code path kept the write.
    if command grep -v '^#error' "$cfile" | command grep -q '/dev/fb0'; then
        echo "  FAIL $name: the refused compile still emitted a /dev/fb0 write"
        command grep -v '^#error' "$cfile" | command grep -n '/dev/fb0' | head -2 | sed 's/^/       /'
        fail=$((fail + 1))
        return
    fi
    # and the JIT must fail to BUILD, so nothing runs and no doomed fopen ships
    ( cd "$TMP" && SH2_UU_FFI=0 FBWIN=off "$BIN" "$sh" > "$TMP/$name.run.out" 2> "$TMP/$name.run.err" )
    rc=$?
    if [ $rc -eq 0 ]; then
        echo "  FAIL $name: the program RAN (exit 0) around the refusal"
        fail=$((fail + 1))
        return
    fi
    if ! grep -q 'fbdev-frame:' "$TMP/$name.run.err"; then
        echo "  FAIL $name: the build failed without the fbdev-frame diagnostic"
        sed -n '1,4p' "$TMP/$name.run.err" | sed 's/^/       /'
        fail=$((fail + 1))
        return
    fi
    echo "  ok   $name: refused at compile time ($expect)"
    ok=$((ok + 1))
}

# The non-C section: same fixture, every non-C backend. The compiler refuses
# the device write before emitting anything, so the guards are the nonzero
# exit, the pinned sentence (construct + destination + target), and an EMPTY
# stdout — a refused compile must produce no source and therefore no
# open("/dev/fb0") or shell-out redirect to it.
run_non_c_refusal() {
    fmt_file=$1
    name=$(basename "$fmt_file" .nonc)
    sh=$CASES/refuse/$name.sh
    if [ ! -s "$fmt_file" ] || [ ! -f "$sh" ]; then
        echo "  FAIL $name (non-C): ${name}.nonc needs a sibling ${name}.sh"
        fail=$((fail + 1))
        return
    fi
    if [ -z "$CLI" ] || [ ! -x "$CLI" ]; then
        echo "  FAIL $name (non-C): no otranspilerl-cli (set OTRANSPILERL_CLI=...)"
        fail=$((fail + 1))
        return
    fi
    fmt=$(cat "$fmt_file")
    for target in $NON_C_TARGETS; do
        out=$TMP/$name.$target.out
        err=$TMP/$name.$target.err
        expect=${fmt//@FILE@/$(basename "$sh")}
        expect=${expect//@TARGET@/$target}
        "$CLI" --target "$target" "$sh" > "$out" 2> "$err"
        rc=$?
        if [ $rc -eq 0 ]; then
            echo "  FAIL $name ($target): compiled (exit 0) around an unlifted device write"
            head -3 "$out" | sed 's/^/       /'
            fail=$((fail + 1))
            continue
        fi
        # a refused compile must not produce source or a binary at all
        if [ -s "$out" ]; then
            echo "  FAIL $name ($target): the refused compile still wrote output"
            head -3 "$out" | sed 's/^/       /'
            fail=$((fail + 1))
            continue
        fi
        # every pinned sentence must appear (a fixture may carry several
        # writes); written to a file so `$`, backticks and quotes in the
        # sentence are not expanded
        printf '%s\n' "$expect" > "$TMP/$name.$target.want"
        missing=
        while IFS= read -r line; do
            [ -n "$line" ] || continue
            command grep -qF "$line" "$err" || missing=$line
        done < "$TMP/$name.$target.want"
        if [ -n "$missing" ]; then
            echo "  FAIL $name ($target): diagnostic is not the pinned sentence"
            sed 's/^/       got: /' "$err" | sed -n '1,4p'
            echo "       want: $missing"
            fail=$((fail + 1))
            continue
        fi
        if ! command grep -qF 'UNLIFTED WRITE' "$err" || ! command grep -qF '/dev/fb0' "$err"; then
            echo "  FAIL $name ($target): the diagnostic does not name the device write"
            sed -n '1,3p' "$err" | sed 's/^/       /'
            fail=$((fail + 1))
            continue
        fi
        echo "  ok   $name ($target): refused at compile time, no output"
        ok=$((ok + 1))
    done
}

# The escape differential: the LIFTED `printf '%b' ... > /dev/fb0` against
# real bash, byte for byte, over cases/escapes/matrix.txt.
#
# This is the end-to-end half of the grammar pin. fb_frame_b re-implements
# printf's %b rule set (\0NNN, \xHH, \c, unknown escapes, doubled and
# trailing backslashes), so the ORACLE here is bash itself: for each line the
# driver takes `printf '%b' <line>`'s bytes and requires the device to hold
# those bytes after the compiler lowered the same string to fb_frame_b. A
# rule the decoder reads differently cannot agree with bash on all of them.
#
# The GOLDEN direction is the pixel section: cases 02/03/14/16/17 write frames
# from escapes and compare the captured surface to blessed pixels. The same
# decoder is therefore pinned twice — against bash here, against a golden frame
# there — so re-blessing a golden to a wrong decoder cannot happen silently.
#
# The device stores B,G,R,X per pixel and forces the X byte opaque, so a
# capture reads ff there and clears the pixels the payload did not reach.
# escapeframe.py applies exactly that framing and compares every other byte.
# Each case is zero-padded (\x00 ...) to a whole pixel first, because a short
# tail would otherwise be dropped by the device and verify nothing. A
# divergence confined to a sub-pixel tail is unobservable through /dev/fb0 by
# construction — sh2perl/runtime/tools/fbdev-frame-diff.sh pins fb_frame_decode's
# raw bytes for that layer.
run_escape_diff() {
    matrix=$CASES/escapes/matrix.txt
    dir=$TMP/escapes
    mkdir -p "$dir"
    if [ ! -s "$matrix" ]; then
        echo "  FAIL escapes: missing or empty $matrix"
        fail=$((fail + 1))
        return
    fi
    prog=$dir/prog.sh
    : > "$prog"
    : > "$dir/labels.txt"
    n=0
    label=ungrouped
    while IFS= read -r line || [ -n "$line" ]; do
        # `# --- NAME ---` headings group the cases. They are read here so the
        # same table that drives both oracles also reports one count per
        # construct, without a second list to keep in sync.
        case $line in
        '# --- '*)
            label=${line#\# --- }
            label=$(printf '%s' "$label" | sed 's/[[:space:]-]*$//')
            continue
            ;;
        esac
        case $line in '' | '#'*) continue ;; esac
        # align the case to a pixel boundary, then plant a sentinel pixel
        # AFTER it: a decoder that fails to stop at \c would decode the rest
        # of the case plus this sentinel, and the sentinel's last three bytes
        # are always compared (the X byte is masked). Without it, "did not
        # stop" hides in the sub-pixel tail the device drops — measured: a
        # deliberately broken \c passed 4 of its 5 cases.
        # a case ending in an odd run of backslashes would make the sentinel
        # part of its last escape, so such a case gets none (none of them
        # contains a stop escape, so the tripwire is not needed there).
        bs=$(printf '\\')
        tail=${line}
        nbs=0
        while [ -n "$tail" ] && [ "${tail: -1}" = "$bs" ]; do
            tail=${tail%?}
            nbs=$((nbs + 1))
        done
        sent=
        [ $((nbs % 2)) -eq 0 ] && sent="${bs}xDE${bs}xAD${bs}xBE${bs}xEF"
        printf '%b' "$line" > "$dir/case.$n.bin" 2> /dev/null
        blen=$(wc -c < "$dir/case.$n.bin")
        pad=$(( (4 - blen % 4) % 4 ))
        pref=
        i=0
        while [ $i -lt $pad ]; do
            pref="${pref}\\x00"
            i=$((i + 1))
        done
        # the ORACLE: the exact literal the lift is asked to decode, through
        # real bash (warning suppressed: a bare \x makes bash print "missing
        # hex digit" and still write the bytes)
        printf '%b' "$pref$line$sent" > "$dir/exp.$n.bin" 2> /dev/null
        {
            echo "fb_open 8 2"
            echo "fb_clear 0xFF000000"
            printf "printf '%%b' '%s%s%s' > /dev/fb0\n" "$pref" "$line" "$sent"
            echo "cat /dev/fb0 > out.$n.bin"
        } >> "$prog"
        printf '%s\n' "$line" >> "$dir/cases.txt"
        printf '%s\n' "$label" >> "$dir/labels.txt"
        n=$((n + 1))
    done < "$matrix"

    ( cd "$dir" && FBWIN=off "$BIN" "$prog" > run.out 2> run.err )
    rc=$?
    if [ $rc -ne 0 ]; then
        echo "  FAIL escapes: the lifted matrix program exited $rc"
        sed -n '1,6p' "$dir/run.err" | sed 's/^/       /'
        fail=$((fail + 1))
        return
    fi
    i=0
    while [ $i -lt $n ]; do
        case_text=$(sed -n "$((i + 1))p" "$dir/cases.txt")
        if [ ! -f "$dir/out.$i.bin" ]; then
            echo "  FAIL escape[$i]: no capture for [$case_text]"
            fail=$((fail + 1))
        elif python3 "$HERE/escapeframe.py" "$dir/exp.$i.bin" "$dir/out.$i.bin" 8 2 \
                > "$dir/v.$i.txt" 2>&1; then
            echo "  ok   escape[$i]: [$case_text]"
            ok=$((ok + 1))
        else
            echo "  FAIL escape[$i]: [$case_text]"
            sed 's/^/       /' "$dir/v.$i.txt"
            fail=$((fail + 1))
        fi
        i=$((i + 1))
    done

    # One line per construct, with its case count: the matrix is data, so a
    # heading that lost its cases (or a case moved under a new one) is visible
    # here without reading every per-case line. These are tallies of the case
    # comparisons above, not additional checks.
    awk '!seen[$0]++' "$dir/labels.txt" | while IFS= read -r label; do
        # ENVIRON, not -v: awk -v expands backslashes in the value, so a
        # heading like `\xHH: ...` would no longer equal the stored line.
        cnt=$(L="$label" awk '$0 == ENVIRON["L"] { c++ } END { print c + 0 }' "$dir/labels.txt")
        printf '  matrix[%s]: %s cases match bash printf\n' "$label" "$cnt"
    done
    printf '  matrix: %s cases across %s constructs\n' "$n" \
        "$(awk '!seen[$0]++' "$dir/labels.txt" | wc -l | tr -d ' ')"

    # THE RAW-BYTES HALF OF THE SAME TABLE. Through /dev/fb0 the X byte of
    # every pixel is forced opaque by put_px, so a quarter of the decoded
    # bytes is not compared above — by construction, not by oversight. The
    # decoder is the grammar kernel the lift calls (`fb_frame_b` decodes, then
    # writes 4-byte pixels), so the same 51 cases are diffed here against real
    # bash at the byte level, where nothing is masked. This is the
    # `printf '%b' | xxd` oracle the pixel pass cannot be; a case that differs
    # only in an alpha byte fails HERE instead of passing silently.
    raw_n=$(awk 'length($0) && $0 !~ /^#/' "$matrix" | wc -l | tr -d ' ')
    raw_sh=$HERE/../../../sh2perl/runtime/tools/fbdev-frame-diff.sh
    # The raw layer's reference is `bash printf '%b' | xxd -p`. Either tool
    # missing leaves those cases UNCOMPARED: say so, with the count, and do
    # not add them to the pass total. A tool that is present but not a usable
    # bash is the same case — a shim on PATH must not turn the oracle into a
    # silent agreement.
    raw_skip=
    if ! command -v bash > /dev/null 2>&1; then
        raw_skip="bash not installed"
    elif ! bash -c 'printf %s ok' 2> /dev/null | command grep -qx ok; then
        raw_skip="bash on PATH is not a usable bash (bash -c failed)"
    elif ! command -v xxd > /dev/null 2>&1; then
        raw_skip="xxd not installed"
    fi
    if [ -n "$raw_skip" ]; then
        echo "  SKIP escapes(raw): $raw_skip — $raw_n decoder-byte cases not compared"
        skip=$((skip + raw_n))
    elif [ ! -f "$raw_sh" ]; then
        echo "  FAIL escapes(raw): missing $raw_sh"
        fail=$((fail + raw_n))
    elif sh "$raw_sh" "$matrix" > "$dir/raw.txt" 2>&1; then
        echo "  ok   escapes(raw): $raw_n cases match bash printf (decoder bytes)"
        ok=$((ok + raw_n))
    else
        # count the cases the script named, so a single divergence does not
        # read as "every case failed"; a driver/build failure names none and
        # therefore fails all of them (nothing was confirmed).
        div=$(awk '/^  case /{n++} END{print n+0}' "$dir/raw.txt")
        [ "$div" -eq 0 ] && div=$raw_n
        ok=$((ok + raw_n - div))
        fail=$((fail + div))
        echo "  FAIL escapes(raw): $div of $raw_n cases diverge from bash printf"
        sed 's/^/       /' "$dir/raw.txt"
    fi
    esc_cases=$n
}

# Section selection. `core` is everything that needs only the binary (what
# `cargo test` runs); the default adds the non-C section, which needs
# otranspilerl-cli. Both go through the same case functions, so a section can
# never be skipped by accident in the default run.
run_pixels() {
    echo "== fb0 device-contract corpus ($(ls "$CASES"/*.sh | wc -l) programs, $BIN)"
    for sh in "$CASES"/*.sh; do
        run_case "$sh"
    done
}

# The captured frame of each listed case, compared BYTE FOR BYTE with a
# committed raw-frame golden (`cases/<name>.pixels`). The clause goldens above
# say which pixels matter; these say the whole surface, so a change the
# clauses happen not to sample still fails. The list is committed data, and a
# missing golden or capture is an explicit FAIL naming the case — never a
# silently shorter run.
run_pixel_goldens() {
    echo "== fb0 frame pixels: byte-identical to committed goldens"
    list=$CASES/pixels.list
    if [ ! -s "$list" ]; then
        echo "  FAIL pixels: missing or empty $list (0 cases listed)"
        fail=$((fail + 1))
        echo "  pixels: 0 frames compared, 0 goldens missing, 0 captures missing (0 cases listed; list missing)"
        return
    fi
    n=0
    compared=0
    missing_goldens=0
    missing_frames=0
    while IFS= read -r name || [ -n "$name" ]; do
        case $name in '' | '#'*) continue ;; esac
        n=$((n + 1))
        golden=$CASES/$name.pixels
        frame=$TMP/$name/out.bin
        if [ ! -f "$golden" ]; then
            echo "  FAIL pixels[$name]: missing golden $golden"
            missing_goldens=$((missing_goldens + 1))
            fail=$((fail + 1))
            continue
        fi
        if [ ! -f "$frame" ]; then
            echo "  FAIL pixels[$name]: no captured frame (the case did not run or wrote none)"
            missing_frames=$((missing_frames + 1))
            fail=$((fail + 1))
            continue
        fi
        compared=$((compared + 1))
        if cmp -s "$golden" "$frame"; then
            echo "  ok   pixels[$name]: $(wc -c < "$golden" | tr -d ' ') bytes"
            ok=$((ok + 1))
        else
            echo "  FAIL pixels[$name]: frame differs from $golden"
            cmp -l "$golden" "$frame" 2> /dev/null |
                awk 'NR == 1 { printf "       first difference: byte %d: golden %03o, frame %03o\n", $1, $2, $3 }'
            fail=$((fail + 1))
        fi
    done < "$list"
    if [ $n -eq 0 ]; then
        echo "  FAIL pixels: the list names no cases"
        fail=$((fail + 1))
    fi
    echo "  pixels: $compared frames compared, $missing_goldens goldens missing, $missing_frames captures missing ($n cases listed)"
}

run_refusals() {
    echo "== unlifted /dev/fb0 writes are refused, not compiled"
    for sh in "$CASES"/refuse/*.sh; do
        run_refusal "$sh"
    done
}

run_escape_section() {
    echo "== printf '%b' escape grammar, lifted, against real bash (byte for byte)"
    run_escape_diff
}

# The world-xz tiling rule, end to end. The matrix itself lives in
# tools/fb_wide_pin.sh (which also refuses a reintroduced copy of the number);
# wide-size-matrix.sh is the corpus entry that hands it the binary under test.
# One check per size, plus the static drift gate: a reintroduced literal names
# no size, so a failure there counts once and prints its reason.
run_wide_matrix() {
    echo "== world-xz tiling: one definition, three consumers, boundary matrix"
    # The painter half of this rule is a bash function, so the matrix cannot
    # evaluate it without a usable bash. That is a failure of THIS section,
    # not a pass: count every size it could not compare and say why.
    if ! command -v bash > /dev/null 2>&1; then
        echo "  FAIL world-xz tiling matrix: bash is not installed (the painter is bash); 11 size cases not compared"
        fail=$((fail + 11))
        return
    fi
    if ! bash -c 'printf %s ok' 2> /dev/null | command grep -qx ok; then
        echo "  FAIL world-xz tiling matrix: bash on PATH is not a usable bash (bash -c failed); 11 size cases not compared"
        fail=$((fail + 11))
        return
    fi
    out=$TMP/wide.txt
    sh "$HERE/wide-size-matrix.sh" "$BIN" > "$out" 2>&1
    rc=$?
    ok_n=$(command grep -c '^  ok   sx=' "$out")
    bad_n=$(command grep -c '^  FAIL sx=' "$out")
    ok=$((ok + ok_n))
    if [ $rc -eq 0 ] && [ "$ok_n" -ge 3 ]; then
        command grep '^  ok   sx=' "$out"
        tail -1 "$out"
    else
        [ "$bad_n" -eq 0 ] && bad_n=1
        fail=$((fail + bad_n))
        echo "  FAIL world-xz tiling matrix"
        sed 's/^/       /' "$out"
    fi
}

# The level's treasure count, end to end, through the binary under test.
# tools/fb_treasure_pin.sh owns the count: it builds the game as it ships
# (the map prints before the demo loop, and `--demo` quits on its own 10 s
# wall clock) and reads the board. This section hands it `$BIN` as the
# COMPILER through BASH_O4_BIN — not as a game binary, which is what the pin's
# positional argument means — so the fold that produces the board is the one
# cargo built, and the pin never falls back to target/release behind the
# gate's back.
run_treasure_pin() {
    echo "== treasure placement: the board's ? cells are the placed count"
    local out rc why
    out=$(FBWIN=off BASH_O4_BIN="$BIN" bash "$HERE/../fb_treasure_pin.sh" 2>&1); rc=$?
    why=$(printf '%s\n' "$out" | command grep -E '^== placed [0-9]+/[0-9]+ ==$' | tail -n 1)
    if [ $rc -eq 0 ] && [ -n "$why" ]; then
        echo "  ok   treasure pin: $why"
        ok=$((ok + 1))
        return
    fi
    # No verdict is the same verdict as the wrong count: the pin prints its
    # board and its FAIL/FATAL line, and neither may read as a pass.
    why=$(printf '%s\n' "$out" | command grep -E '^(FAIL|FATAL):' | tail -n 1)
    echo "  FAIL treasure pin: ${why:-no verdict (the pin exited $rc)}"
    printf '%s\n' "$out" | tail -n 12 | sed 's/^/       /'
    fail=$((fail + 1))
}

# The HUD pin: a real rendered frame must contain HUD colour hits in the HUD
# rows. This catches the old false pass (sky counted as HUD) and catches a
# missing HUD render path.
run_hud_pin() {
    echo "== HUD: rendered frame contains real HUD pixels"
    local out rc why
    out=$(FBWIN=off BASH_O4_BIN="$BIN" bash "$HERE/../fb_hud_pin.sh" 2>&1); rc=$?
    why=$(printf '%s\n' "$out" | command grep -E '^== hud pin: PASS' | tail -n 1)
    if [ $rc -eq 0 ] && [ -n "$why" ]; then
        echo "  ok   hud pin: $why"
        ok=$((ok + 1))
        return
    fi
    why=$(printf '%s\n' "$out" | command grep -E '^(FAIL|FATAL):' | tail -n 1)
    echo "  FAIL hud pin: ${why:-no verdict (the pin exited $rc)}"
    printf '%s\n' "$out" | tail -n 12 | sed 's/^/       /'
    fail=$((fail + 1))
}

# The CLI's verb vocabulary is the compiler's roster (`gpu_lift::DRAW_CALLS`),
# so one case per real draw call, the retired spellings refused by name, and
# a `--check` case whose output NAMES the fb_* draw sites. A verb that is
# missing here fails the loop; a retired spelling that still compiles fails
# the refusal loop. Nothing may mention `/dev/fb0/<verb>` — that channel is
# gone, and device writes are the compile-time refusals asserted above.
run_cli_verbs() {
    echo "== --emit-shader/--check: the vocabulary is the compiler's call names"
    prog=$CASES/cli/verb-draws.sh
    for v in fb_blocks fb_overlay fb_overlay_flash; do
        out=$TMP/verb.$v.out err=$TMP/verb.$v.err
        "$BIN" --emit-shader "$v" "$prog" > "$out" 2> "$err"
        rc=$?
        if [ $rc -ne 0 ]; then
            echo "  FAIL --emit-shader $v (exit $rc)"
            sed -n '1,3p' "$err" | sed 's/^/       /'
            fail=$((fail + 1))
        elif ! command grep -qF "===== vertex ($v) =====" "$out" ||
             ! command grep -qF "===== fragment ($v) =====" "$out" ||
             ! command grep -qF "dispatch site $v" "$out"; then
            echo "  FAIL --emit-shader $v: not the pair for the call it names"
            sed -n '1,4p' "$out" | sed 's/^/       /'
            fail=$((fail + 1))
        else
            echo "  ok   --emit-shader $v: the real call's pair"
            ok=$((ok + 1))
        fi
    done
    # Retired spellings are REMOVED, not aliased: one message that names the
    # verb and the whole roster, and no output at all.
    for v in fb-overlay_flash fb-blocks blocks; do
        out=$TMP/retired.$v.out err=$TMP/retired.$v.err
        "$BIN" --emit-shader "$v" "$prog" > "$out" 2> "$err"
        rc=$?
        why=
        [ $rc -eq 0 ] && why="it compiled"
        [ -s "$out" ] && why="${why:+$why; }it wrote output"
        [ "$(command grep -c 'bash-O4: shader:' "$err")" -ne 1 ] &&
            why="${why:+$why; }not exactly one diagnostic"
        command grep -qF "unknown id \"$v\"" "$err" ||
            why="${why:+$why; }it is not named"
        for real in fb_blocks fb_overlay fb_overlay_flash; do
            command grep -qF "$real" "$err" ||
                why="${why:+$why; }$real is not listed"
        done
        if [ -n "$why" ]; then
            echo "  FAIL --emit-shader $v (retired): $why"
            sed -n '1,3p' "$err" | sed 's/^/       /'
            fail=$((fail + 1))
        else
            echo "  ok   --emit-shader $v: refused by name, roster listed"
            ok=$((ok + 1))
        fi
    done
    # A verb that names NO call at all (not merely a retired spelling), and
    # the phrasing the retired map left behind: one diagnostic that names the
    # verb and the roster, and no device PATH standing in for a shader id.
    v=fb-nope
    out=$TMP/nope.out err=$TMP/nope.err
    "$BIN" --emit-shader "$v" "$prog" > "$out" 2> "$err"
    rc=$?
    why=
    [ $rc -eq 0 ] && why="it compiled"
    [ -s "$out" ] && why="${why:+$why; }it wrote output"
    command grep -qF "unknown id \"$v\"" "$err" ||
        why="${why:+$why; }the verb is not named"
    for real in fb_blocks fb_overlay fb_overlay_flash; do
        command grep -qF "$real" "$err" ||
            why="${why:+$why; }$real is not listed"
    done
    command grep -qE '/dev/fb0/[A-Za-z_]' "$err" &&
        why="${why:+$why; }it spells a device path as a verb"
    if [ -n "$why" ]; then
        echo "  FAIL --emit-shader $v: $why"
        sed -n '1,3p' "$err" | sed 's/^/       /'
        fail=$((fail + 1))
    else
        echo "  ok   --emit-shader $v: unknown verb named, roster listed"
        ok=$((ok + 1))
    fi
    # Help is a PARSER too: the vocabulary it prints must be the one the
    # flag accepts. So `/dev/fb0/<verb>` must be gone (a plain `/dev/fb0`
    # device node is fine; a path below it is not), the three real call
    # names must be spelled out, and no retired `fb-`/bare spelling may be
    # advertised beside them (one vocabulary, not two).
    "$BIN" --help > "$TMP/help.out" 2>&1
    why=
    command grep -qE '/dev/fb0/[A-Za-z_]' "$TMP/help.out" &&
        why="it advertises a /dev/fb0/<verb> path"
    for v in fb_blocks fb_overlay fb_overlay_flash; do
        command grep -qF "$v" "$TMP/help.out" ||
            why="${why:+$why; }$v is not named"
    done
    command grep -qE 'fb-blocks|fb-overlay|(^|[^_a-z])overlay_flash([^_a-z]|$)' "$TMP/help.out" &&
        why="${why:+$why; }it advertises a retired spelling"
    if [ -n "$why" ]; then
        echo "  FAIL --help: $why"
        command grep -nE 'emit-shader|fb_|fb-|/dev/fb0/' "$TMP/help.out" |
            sed -n '1,4p' | sed 's/^/       /'
        fail=$((fail + 1))
    else
        echo "  ok   --help: the three call names, no retired spelling"
        ok=$((ok + 1))
    fi
    out=$TMP/check.out err=$TMP/check.err
    "$BIN" --check "$prog" > "$out" 2> "$err"
    rc=$?
    why=
    [ $rc -ne 0 ] && why="--check exited $rc"
    for v in fb_blocks fb_overlay fb_overlay_flash; do
        command grep -qF "DRAW $v line=" "$out" ||
            why="${why:+$why; }$v is not named"
    done
    command grep -qF 'FB_DRAWS=3' "$out" || why="${why:+$why; }FB_DRAWS is not 3"
    command grep -qF '_sh_gpu_' "$out" &&
        why="${why:+$why; }output counts _sh_gpu_ sites"
    if [ -n "$why" ]; then
        echo "  FAIL --check: $why"
        sed -n '1,6p' "$out" | sed 's/^/       /'
        fail=$((fail + 1))
    else
        echo "  ok   --check: DRAW fb_blocks/fb_overlay/fb_overlay_flash named"
        ok=$((ok + 1))
    fi
}

# The damage-parity half of the GPU contract, in the same headless run.
# `SH2_FB_DAMAGE` pins the inputs the game normally supplies (CRT, corruption,
# a block's crack level, the flash layer); tools/fb_damage_parity.sh renders
# each state through the GPU path (SH2_FB_GPU=1) and the CPU reference, then
# compares frames 1, 2 and 4 — a pipeline that drops a damage input after the
# first present agrees at frame 1 and nowhere else. Each state and each of the
# two written-frame-vs-pending-world arms is one check. A box with no GPU
# frame reports SKIP with the runtime's own reason; it never reads as a pass.
run_damage_parity() {
    echo "== damage parity: GPU frame vs CPU reference, frames 1/2/4"
    local out line rc rest label seen=0
    out=$(FBWIN=off bash "$HERE/../fb_damage_parity.sh" 2>&1); rc=$?
    while IFS= read -r line; do
        case $line in
        "  ok   "*)
            rest=${line#  ok   }
            label=${rest%%:*}
            echo "  ok   damage[$label]:${rest#*:}"
            ok=$((ok + 1)); seen=$((seen + 1))
            ;;
        "  SKIP "*)
            rest=${line#  SKIP }
            label=${rest%%:*}
            echo "  SKIP damage[$label]:${rest#*:}"
            skip=$((skip + 1)); seen=$((seen + 1))
            ;;
        "  FAIL "*)
            rest=${line#  FAIL }
            label=${rest%%:*}
            echo "  FAIL damage[$label]:${rest#*:}"
            fail=$((fail + 1)); seen=$((seen + 1))
            ;;
        esac
    done <<<"$out"
    if [ "$seen" -eq 0 ]; then
        echo "  FAIL damage[driver]: the parity driver produced no verdict (rc=$rc)"
        printf '%s\n' "$out" | sed 's/^/    /'
        fail=$((fail + 1))
    elif [ "$rc" -ne 0 ] && [ "$fail" -eq 0 ]; then
        echo "  FAIL damage[driver]: parity exited $rc without naming a failed case"
        fail=$((fail + 1))
    fi
}

run_non_c() {
    echo "== ...and the non-C backends say so instead of writing the file"
    # Every refusal fixture must have a pin, or a new fixture would quietly get
    # no non-C coverage at all (the loop below is driven by the .nonc files).
    for sh in "$CASES"/refuse/*.sh; do
        if [ ! -s "${sh%.sh}.nonc" ]; then
            echo "  FAIL $(basename "$sh" .sh) (non-C): no $(basename "$sh" .sh).nonc pin"
            fail=$((fail + 1))
        fi
    done
    for f in "$CASES"/refuse/*.nonc; do
        run_non_c_refusal "$f"
    done
}

case $ONLY in
verbs)
    run_cli_verbs
    echo
    if [ $fail -eq 0 ]; then
        echo "== CLI vocabulary: $ok cases pass =="
        exit 0
    fi
    echo "== CLI vocabulary: $ok pass, $fail FAIL =="
    exit 1
    ;;
escapes)
    run_escape_section
    echo
    if [ $fail -ne 0 ]; then
        echo "== escape differential: $esc_cases cases, $fail FAIL, $skip SKIP =="
        exit 1
    fi
    if [ $skip -ne 0 ]; then
        echo "== escape differential: $esc_cases cases compared, $skip SKIP (oracle unavailable) =="
        exit 0
    fi
    echo "== escape differential: $esc_cases cases compared, 0 SKIP =="
    exit 0
    ;;
core)
    run_pixels
    run_pixel_goldens
    run_refusals
    run_cli_verbs
    run_escape_section
    run_wide_matrix
    run_treasure_pin
    run_hud_pin
    run_damage_parity
    run_non_c
    ;;
'')
    run_pixels
    run_pixel_goldens
    run_refusals
    run_cli_verbs
    run_escape_section
    run_wide_matrix
    run_treasure_pin
    run_hud_pin
    run_damage_parity
    run_non_c
    ;;
*)
    echo "fb0-conformance: unknown section '$ONLY' (want: core, escapes, verbs)" >&2
    exit 2
    ;;
esac

echo
if [ $fail -ne 0 ]; then
    echo "== fb0 conformance: $ok pass, $fail FAIL, $skip SKIP =="
    exit 1
fi
if [ $skip -ne 0 ]; then
    echo "== fb0 conformance: $ok checks pass, $skip SKIP (oracle unavailable) =="
    exit 0
fi
echo "== fb0 conformance: $ok checks, all pass =="
exit 0
