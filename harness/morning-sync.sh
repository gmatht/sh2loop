#!/bin/sh
# morning-sync.sh — conservative daily sync of this backend worktree with the
# workspace's master branch (the ../sh2loop worktree of the same repo).
#
# Safety rules (deliberate):
#   * refuses if the worktree/submodule is dirty, or a build/agent is running;
#   * merges master into the CURRENT branch only (never pushes, never touches
#     other branches, never force-resets a dirty tree);
#   * on merge conflict: aborts the merge and exits 4 (a human/agent decides);
#   * after a clean merge: builds sh2perl/otranspilerl/bash-o4 and runs the fb0
#     conformance core; on any failure it resets to the pre-merge commit and
#     exits non-zero, so a bad upstream day cannot leave the branch broken.
#
# Exit codes: 0 up-to-date or synced+green, 3 skipped (dirty/busy),
#             2 fetch/usage error, 4 merge conflict, 5 build failure, 6 gate failure.

set -u

# cron runs with a minimal PATH; cargo lives in ~/.cargo/bin here.
if [ -d "$HOME/.cargo/bin" ]; then PATH="$HOME/.cargo/bin:$PATH"; export PATH; fi

WT=$(cd "$(dirname "$0")/.." && pwd)
LOG=${MORNING_SYNC_LOG:-/tmp/opencode/morning-sync.log}

say() { echo "$*"; }

cd "$WT" || exit 2

# --- preconditions -----------------------------------------------------
if [ -n "$(git status --porcelain)" ]; then
    say "SKIP: worktree is dirty (commit or stash first)"
    exit 3
fi
if pgrep -f 'run-backend-worker|supervise\.sh|bash-O4 .*MIMEcroft|opencode' >/dev/null 2>&1; then
    say "SKIP: a build/agent/worker is running"
    exit 3
fi

branch=$(git rev-parse --abbrev-ref HEAD)
say "branch: $branch"

# --- fetch + drift -----------------------------------------------------
git fetch -q origin || { say "FAIL: git fetch"; exit 2; }
git rev-parse --verify -q master >/dev/null || { say "FAIL: no local master"; exit 2; }

behind=$(git rev-list --count HEAD..master)
ahead=$(git rev-list --count master..HEAD)
say "drift: $behind behind, $ahead ahead of master"
if [ "$behind" -eq 0 ]; then
    say "UP TO DATE"
    exit 0
fi

# --- merge (abort on conflict, never auto-resolve) ---------------------
before=$(git rev-parse HEAD)
if ! git merge --no-edit --no-ff master; then
    git merge --abort 2>/dev/null
    say "CONFLICT: merge aborted; resolve manually (no auto-resolution)"
    exit 4
fi
say "merged master into $branch"

revert() {
    git reset --hard "$before" >/dev/null 2>&1
    git submodule update --init --recursive >/dev/null 2>&1 || true
    say "$1; reverted to $before"
}

# --- build -------------------------------------------------------------
( cd sh2perl      && cargo build --offline ) || { revert "FAIL: sh2perl build";      exit 5; }
( cd otranspilerl && cargo build --offline ) || { revert "FAIL: otranspilerl build"; exit 5; }
( cd bash-o4      && cargo build --offline ) || { revert "FAIL: bash-o4 build";      exit 5; }

# --- gate --------------------------------------------------------------
BASH_O4_BIN="$WT/bash-o4/target/debug/bash-O4" \
OTRANSPILERL_CLI="$WT/otranspilerl/target/debug/otranspilerl-cli" \
    bash bash-o4/tools/fb0_conformance/run.sh core >"$LOG" 2>&1
rc=$?
if [ "$rc" -ne 0 ]; then
    revert "FAIL: conformance core (log $LOG)"
    exit 6
fi

say "OK: synced with master, builds green, conformance green (log $LOG)"
exit 0
