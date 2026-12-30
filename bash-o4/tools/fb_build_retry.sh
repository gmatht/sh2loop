#!/usr/bin/env bash
# fb_build_retry.sh — the build step shared by the fb pins.
#
# WHY THIS EXISTS. `fb_treasure_pin.sh` (and the HUD pin) build the whole
# game through bash-O4, which is a game-sized gcc link. On a loaded box that
# link occasionally dies with a bare linker failure and the SAME inputs build
# cleanly on the next attempt: observed once as
#
#     bash-O4: collect2: error: ld returned 1 exit status
#
# in `fb0_conformance/run.sh core` at load ~52, while the pin alone passed
# 10/10. The pin ran exactly one attempt, so a transient link failure turned
# an otherwise green corpus into 229/230 with nothing to inspect. A build is
# not a behavioural verdict; retrying a *transient* link failure does not
# weaken the pin, it removes a nondeterministic failure that is not the
# program's fault.
#
# WHAT IS RETRIED, AND WHAT IS NOT. Only failures with a recognisably
# transient signature are retried: a bare linker summary (`ld returned 1 exit
# status` — the detail bash-O4 currently drops), ETXTBSY (`Text file busy`),
# EAGAIN, a partially written/truncated shared input (`file truncated`,
# `Malformed archive`, `unrecognized file format`, `Invalid ELF header`) and
# a full temp filesystem (`No space left on device`). A concrete diagnostic —
# a source `file:line: error:`, `#error`, `undefined reference`, `cannot find
# -l`, `multiple definition`, `fatal error:` — is NEVER retried: it is a real
# build failure and is printed at once. Every retry names the reason, and the
# last attempt's full output is printed on failure, so the pin can still only
# pass on a build that actually succeeded.
#
# Usage (from a pin that has set ROOT and cd'd there):
#   . "$ROOT/tools/fb_build_retry.sh"
#   fb_build_retry <compiler> <cache-dir> <out-exe> <src> <logfile>
# Returns the compiler's exit status (0 only on a successful build).
# FB_PIN_BUILD_ATTEMPTS overrides the attempt count (default 3).

fb_build_transient() {
    local log=$1
    # Deterministic compile/link diagnostics: never retry these.
    if command grep -qE 'undefined reference|cannot find -l|multiple definition|^[[:space:]]*#error|: fatal error:' "$log"; then
        return 1
    fi
    # A source-level diagnostic (`file:line: error:`), as opposed to the
    # linker's own summary line `collect2: error: ld returned 1 exit status`.
    if command grep -qE '^[^:]+:[0-9]+(:[0-9]+)?: (fatal )?error:' "$log"; then
        return 1
    fi
    # Recognisably transient: a link race or a partially-written input.
    command grep -qE 'Text file busy|Resource temporarily unavailable|file truncated|Malformed archive|unrecognized file format|Invalid ELF header|No space left on device|ld returned 1 exit status' "$log"
}

# The one line that names why an attempt failed transiently.
fb_build_reason() {
    local log=$1 line
    line=$(command grep -m1 -E 'Text file busy|Resource temporarily unavailable|file truncated|Malformed archive|unrecognized file format|Invalid ELF header|No space left on device|ld returned 1 exit status' "$log" || true)
    printf '%s' "${line:-no diagnostic}"
}

fb_build_retry() {
    local compiler=$1 cache=$2 out=$3 src=$4 log=$5
    local attempts=${FB_PIN_BUILD_ATTEMPTS:-3}
    local attempt=1 rc=1 delay
    while [ "$attempt" -le "$attempts" ]; do
        "$compiler" --cache-dir "$cache" -o "$out" "$src" >"$log" 2>&1
        rc=$?
        [ "$rc" -eq 0 ] && return 0
        if ! fb_build_transient "$log"; then
            echo "== build failed (attempt $attempt/$attempts; not a transient failure) ==" >&2
            sed 's/^/   /' "$log" >&2
            return "$rc"
        fi
        if [ "$attempt" -lt "$attempts" ]; then
            delay=$((attempt * 5))
            echo "== build attempt $attempt/$attempts failed transiently: $(fb_build_reason "$log"); retrying in ${delay}s ==" >&2
            sleep "$delay"
        else
            echo "== build failed after $attempts attempts (transient each time): $(fb_build_reason "$log") ==" >&2
            sed 's/^/   /' "$log" >&2
        fi
        attempt=$((attempt + 1))
    done
    return "$rc"
}
