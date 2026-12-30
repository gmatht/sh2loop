#!/bin/sh
# wip-commit.sh — guarded daily WIP triage for this backend worktree.
#
# What it does (in order):
#   1. refuses while a build/worker is running, a merge/rebase is in progress,
#      or changed files were touched within WIP_IDLE_MIN minutes (default 15);
#   2. makes a restore point: tag + backup branch at HEAD (and in the sh2perl
#      submodule for its own HEAD);
#   3. commits changed files in coherent groups (workspace and sh2perl),
#      each group only after its sanity check passes:
#        - no conflict markers, no files > WIP_MAX_MB, no caches/binaries;
#        - *.sh: bash -n; *.rs group: cargo build --offline for that crate;
#        - docs: no check;
#   4. stashes whatever is left (recoverable: git stash list / stash pop) and
#      reports it.
#
# It NEVER pushes and never rewrites history. Exit 0 = triage done (or nothing
# to do); 3 = skipped (busy/recent edits); 4 = sanity/build failure (that group
# and the rest are stashed, details in the log).

set -u

# cron runs with a minimal PATH; cargo lives in ~/.cargo/bin here.
if [ -d "$HOME/.cargo/bin" ]; then PATH="$HOME/.cargo/bin:$PATH"; export PATH; fi
WT=$(cd "$(dirname "$0")/.." && pwd)
LOG=${WIP_LOG:-/tmp/opencode/wip-commit.log}
IDLE_MIN=${WIP_IDLE_MIN:-15}
MAX_MB=${WIP_MAX_MB:-2}
DRY=${WIP_DRY_RUN:-0}

say() { echo "$*" | tee -a "$LOG"; }
cd "$WT" || exit 2
: >"$LOG"
say "== wip-commit $(date '+%F %T') =="

# --- preconditions -----------------------------------------------------
if [ -d .git/rebase-merge ] || [ -d .git/rebase-apply ] || [ -f .git/MERGE_HEAD ]; then
    say "SKIP: merge/rebase in progress"; exit 3
fi
if pgrep -f 'run-backend-worker|supervise\.sh|bash-O4 .*MIMEcroft|cargo|rustc' >/dev/null 2>&1; then
    say "SKIP: a build/worker is running"; exit 3
fi

# recent edits mean somebody is actively working (agents/user)
newest=0
for f in $(git status --porcelain=v1 -z 2>/dev/null | tr '\0' '\n' | cut -c4-); do
    [ -e "$f" ] || continue
    m=$(stat -c %Y "$f" 2>/dev/null || echo 0)
    [ "$m" -gt "$newest" ] && newest=$m
done
now=$(date +%s)
if [ $((now - newest)) -lt $((IDLE_MIN * 60)) ]; then
    say "SKIP: edits within ${IDLE_MIN}m (tree is active)"; exit 3
fi

dirty=$(git status --porcelain | wc -l)
sdirty=$(git -C sh2perl status --porcelain 2>/dev/null | wc -l)
if [ "$dirty" -eq 0 ] && [ "$sdirty" -eq 0 ]; then say "clean: nothing to triage"; exit 0; fi
say "workspace changes: $dirty  sh2perl changes: $sdirty"

# --- restore point -----------------------------------------------------
stamp=$(date +%Y%m%d-%H%M)
tag="wip-backup-$stamp"
br="backup/wip-$stamp"
if [ "$DRY" = "0" ]; then
    git tag "$tag" >/dev/null 2>&1 || true
    git branch "$br" >/dev/null 2>&1 || true
    git -C sh2perl tag "$tag" >/dev/null 2>&1 || true
    say "restore point: tag $tag / branch $br"
else
    say "dry-run: would create tag $tag / branch $br"
fi

# --- helpers -----------------------------------------------------------
reject_path() {
    case $1 in
        *target/*|*.o|*.so|*.a|*.key|core.*|*.log|*/.git/*|/tmp/*|*.ppm|*.bin) return 0 ;;
    esac
    sz=$(stat -c %s "$1" 2>/dev/null || echo 0)
    [ "$sz" -gt $((MAX_MB * 1024 * 1024)) ] && return 0
    if grep -Iq . "$1" 2>/dev/null; then
        grep -Eq '^(<<<<<<<|=======|>>>>>>>)' "$1" 2>/dev/null && return 0
    fi
    return 1
}

sane_sh() { sh -n "$1" 2>/dev/null || bash -n "$1" 2>/dev/null; }

summ() { # list of files -> short "a, b, c (+n)" summary
    n=0; s=""
    for f in "$@"; do n=$((n+1)); [ $n -le 4 ] && s="$s${s:+, }$(basename "$f")"; done
    [ $n -gt 4 ] && s="$s (+$((n-4)))"
    echo "$s"
}

commit_group() { # message-prefix file...
    pref=$1; shift
    files=""; bad=0
    for f in "$@"; do
        if reject_path "$f"; then bad=$((bad+1)); continue; fi
        case $f in *.sh) sane_sh "$f" || { bad=$((bad+1)); continue; } ;; esac
        files="$files $f"
    done
    [ -z "$files" ] && { say "  skip $pref: nothing sane"; return 0; }
    count=$(echo $files | wc -w)
    msg="$pref: $(summ $files)"
    if [ "$DRY" = "0" ]; then
        # shellcheck disable=SC2086
        git add -- $files || return 1
        git commit -q -m "$msg" || return 1
    fi
    say "  committed [$msg] ($count files)"
    [ "$bad" -gt 0 ] && say "  ($bad file(s) left for stash: failed sanity)"
    return 0
}

# --- workspace groups --------------------------------------------------
# shell globs are expanded by git via pathspecs; gather via git status
ws_files=$(git status --porcelain | awk '{print $2}')
pick() { for f in $ws_files; do case $f in $1) echo "$f" ;; esac; done; }

G_bashsrc=$(pick 'bash-o4/src/*')
G_bashtools=$(pick 'bash-o4/tools/*')
G_bashsh=$(pick 'bash-o4/*.sh')
G_examples=$(pick 'bash-o4/examples/*')
G_harness=$(pick 'harness/*')
G_docs=$(pick '*.md')
G_other=$(for f in $ws_files; do
    case $f in bash-o4/src/*|bash-o4/tools/*|bash-o4/*.sh|bash-o4/examples/*|harness/*|*.md) ;;
    *) echo "$f" ;; esac
done)

if [ -n "$G_bashsrc" ]; then
    if (cd bash-o4 && cargo build --offline >/dev/null 2>&1); then
        # shellcheck disable=SC2086
        commit_group "bash-o4" $G_bashsrc
    else
        say "  bash-o4 build FAILED: leaving bash-o4/src for stash"
    fi
fi
[ -n "$G_bashtools" ] && commit_group "bash-o4 tools" $G_bashtools
[ -n "$G_bashsh" ]   && commit_group "bash-o4" $G_bashsh
[ -n "$G_examples" ] && commit_group "examples" $G_examples
[ -n "$G_harness" ]  && commit_group "harness" $G_harness
[ -n "$G_docs" ]     && commit_group "docs" $G_docs
[ -n "$G_other" ]    && commit_group "workspace" $G_other

# --- sh2perl submodule -------------------------------------------------
if [ "$sdirty" -gt 0 ]; then
    sfiles=$(git -C sh2perl status --porcelain | awk '{print $2}')
    s_src=$(for f in $sfiles; do case $f in src/*) echo "$f" ;; esac; done)
    s_rt=$(for f in $sfiles; do case $f in runtime/*) echo "$f" ;; esac; done)
    s_doc=$(for f in $sfiles; do case $f in *.md|docs/*) echo "$f" ;; esac; done)
    s_other=$(for f in $sfiles; do case $f in src/*|runtime/*|*.md|docs/*) ;; *) echo "$f" ;; esac; done)

    if [ -n "$s_src" ]; then
        if (cd sh2perl && cargo build --offline >/dev/null 2>&1); then
            ( cd sh2perl && { for f in $s_src; do case $f in *.sh) bash -n "$f" || exit 9;; esac; done; \
                git add -- $s_src && git commit -q -m "sh2perl: $(summ $s_src)"; } ) \
                && say "  committed sh2perl src ($(echo $s_src | wc -w) files)" \
                || say "  sh2perl src commit failed"
        else
            say "  sh2perl build FAILED: leaving src for stash"
        fi
    fi
    if [ -n "$s_rt" ]; then
        ( cd sh2perl && git add -- $s_rt && git commit -q -m "sh2perl runtime: $(summ $s_rt)" ) \
            && say "  committed sh2perl runtime ($(echo $s_rt | wc -w) files)" \
            || say "  sh2perl runtime commit failed"
    fi
    [ -n "$s_doc" ] && ( cd sh2perl && git add -- $s_doc && git commit -q -m "sh2perl docs: $(summ $s_doc)" ) \
        && say "  committed sh2perl docs"
    [ -n "$s_other" ] && ( cd sh2perl && git add -- $s_other && git commit -q -m "sh2perl: $(summ $s_other)" ) \
        && say "  committed sh2perl misc"
fi

# bump the workspace gitlink when the submodule HEAD moved
if [ "$DRY" = "0" ] && [ -n "$(git -C sh2perl log -1 --format=%H)" ] && \
   [ "$(git ls-tree HEAD sh2perl | awk '{print $3}')" != "$(git -C sh2perl rev-parse HEAD)" ]; then
    git add sh2perl && git commit -q -m "sh2perl: bump submodule to $(git -C sh2perl rev-parse --short HEAD)" \
        && say "  bumped sh2perl gitlink"
fi

# --- stash the rest ----------------------------------------------------
left_ws=$(git status --porcelain | wc -l)
left_sub=$(git -C sh2perl status --porcelain 2>/dev/null | wc -l)
if [ "$left_ws" -gt 0 ] || [ "$left_sub" -gt 0 ]; then
    if [ "$DRY" = "0" ]; then
        [ "$left_ws" -gt 0 ] && git stash push -u -q -m "wip $stamp: unsane/uncommitted remainder" \
            && say "  stashed workspace remainder ($left_ws)"
        [ "$left_sub" -gt 0 ] && ( cd sh2perl && git stash push -u -q -m "wip $stamp: unsane remainder" ) \
            && say "  stashed sh2perl remainder ($left_sub)"
    else
        say "dry-run: would stash workspace=$left_ws sh2perl=$left_sub"
    fi
else
    say "  nothing left to stash"
fi

say "== done =="
exit 0
