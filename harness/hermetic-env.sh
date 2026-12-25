#!/bin/bash
# harness/hermetic-env.sh — pinned execution environment for corpus examples.
#
# WHY THIS EXISTS. A gate compares a bash reference against a translated
# program. Both sides must see the same commands and the same locale, or an
# inherited PATH shim / developer locale can make a faithful translation look
# wrong (the same class as the BASH_ENV wrapper problem in kill-session.sh).
# Corpus examples run with a fixed minimal PATH and C locale:
#   - PATH is the standard system utility dirs only (sort, realpath, cat,
#     timeout, bash, perl, python3, ... live there). Operator PATH entries
#     (venvs, shims, wrapper functions) are not inherited.
#   - LC_ALL/LANG/LANGUAGE are C.UTF-8: a fixed UTF-8 locale whose collation
#     and character classes do not depend on the invoking locale. (Plain C
#     changes GNU `cmp` message wording from "byte" to "char", which the
#     corpus's cmp example pins against the renderer.)
# Gate orchestration itself (cargo, rustc, node, otranspilerl-cli) keeps the
# caller's PATH; only example subprocesses go through this wrapper.
#
# Usage:
#   harness/hermetic-env.sh <command> [args...]
#     executes the command with the pinned environment.
# Or sourced from a bash script:
#   . harness/hermetic-env.sh
#     defines SH2_HERMETIC_PATH and SH2_HERMETIC_LOCALE for the caller.
#
# SH2_HERMETIC_PATH / SH2_HERMETIC_LOCALE may override the defaults for a
# deliberate test, but normal gates leave them unset.
SH2_HERMETIC_PATH="${SH2_HERMETIC_PATH:-/usr/local/bin:/usr/bin:/bin}"
SH2_HERMETIC_LOCALE="${SH2_HERMETIC_LOCALE:-C.UTF-8}"
export SH2_HERMETIC_PATH SH2_HERMETIC_LOCALE

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    exec env \
        -u BASH_ENV \
        -u ENV \
        -u CDPATH \
        PATH="$SH2_HERMETIC_PATH" \
        LC_ALL="$SH2_HERMETIC_LOCALE" \
        LANG="$SH2_HERMETIC_LOCALE" \
        LANGUAGE="$SH2_HERMETIC_LOCALE" \
        "$@"
fi
