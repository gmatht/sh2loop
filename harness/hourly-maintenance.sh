#!/bin/sh
# hourly-maintenance.sh — cheap, model-free polling wrapper.
#
# Runs the guarded WIP triage and then (only if the tree became clean) the
# guarded upstream sync. Both scripts are idempotent and refuse to act on a
# busy/active tree, so an hourly poll simply retries until conditions are met.
#
# Protected by flock: overlapping polls exit immediately. Writes a one-line
# status to $STATUS for the daily report automation.

set -u

# cron runs with a minimal PATH; cargo lives in ~/.cargo/bin here.
if [ -d "$HOME/.cargo/bin" ]; then PATH="$HOME/.cargo/bin:$PATH"; export PATH; fi
WT=$(cd "$(dirname "$0")/.." && pwd)
LOG=${MAINT_LOG:-/tmp/opencode/maintenance.log}
STATUS=${MAINT_STATUS:-/tmp/opencode/maintenance.status}
LOCK=${MAINT_LOCK:-/tmp/opencode/.maintenance.lock}

cd "$WT" || exit 2
mkdir -p "$(dirname "$LOG")" 2>/dev/null || true

exec 9>"$LOCK" || exit 2
if ! flock -n 9; then
    echo "busy: another maintenance run holds the lock" >>"$LOG"
    exit 0
fi

stamp=$(date '+%F %T')
{
    echo "== $stamp =="
    WIP_IDLE_MIN=${WIP_IDLE_MIN:-15} ./harness/wip-commit.sh
    wip=$?
    echo "wip-commit exit=$wip"
    sync_rc=na
    if [ "$wip" -eq 0 ]; then
        ./harness/morning-sync.sh
        sync_rc=$?
        echo "morning-sync exit=$sync_rc"
    else
        echo "morning-sync skipped (wip-commit exit=$wip)"
    fi
    echo "-- end $stamp --"
} >>"$LOG" 2>&1

wip=$(sed -n 's/^wip-commit exit=//p' "$LOG" | tail -1)
sync_rc=$(sed -n 's/^morning-sync exit=//p' "$LOG" | tail -1)
printf '%s wip=%s sync=%s\n' "$stamp" "${wip:-?}" "${sync_rc:-?}" >"$STATUS"
exit 0
