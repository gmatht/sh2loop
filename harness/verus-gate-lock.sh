#!/usr/bin/env bash
# verus-gate-lock.sh — make the "gate running" window explicit.
#
# The gate reads the whole crate (build + every model + every sync baseline).
# Another agent writing `sh2perl/src/*.rs` while it runs makes the verdict
# describe no single tree state, and an edit caught mid-save makes the crate
# fail to compile for reasons that have nothing to do with a proof. The gate
# cannot stop another process from writing; what it CAN do is say, loudly and
# in one place, that a window is open. This is that place.
#
#   harness/verus-gate-lock.sh --check      # 0 = free (a stale lock is cleared), 1 = gate running
#   harness/verus-gate-lock.sh --status     # one human line
#   harness/verus-gate-lock.sh --begin [S]  # take the lock; wait up to S s (default 0) for a live holder; 3 if held
#   harness/verus-gate-lock.sh --end        # release (a no-op if this pid is not the holder)
#   harness/verus-gate-lock.sh --selftest   # begin/refuse/end/stale, as a check
#
# A WORKER'S RULE (see harness/GATE-WINDOW.md): before an edit to
# sh2perl/src/, run `--check`. "gate running" means either wait, or accept
# that your change lands mid-run — the gate log will then name your file.
#
# The lock is a DIRECTORY (`mkdir` is atomic); it holds pid, host and start
# time. State is machine-local and never committed.
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LOCK="${VERUS_GATE_LOCK:-$root/harness/.verus-gate.lock}"
host="$(hostname 2>/dev/null || echo unknown)"
me="$$"

holder_pid() {
  [ -f "$LOCK/pid" ] && cat "$LOCK/pid" 2>/dev/null || true
}
holder_host() {
  [ -f "$LOCK/host" ] && cat "$LOCK/host" 2>/dev/null || true
}
holder_started() {
  [ -f "$LOCK/started" ] && cat "$LOCK/started" 2>/dev/null || true
}

# A lock is LIVE when its pid still exists on this host. A lock from another
# host, or with no pid, or with a dead pid, is stale: the holder crashed.
is_live() {
  local p h
  p="$(holder_pid)"; h="$(holder_host)"
  [ -n "$p" ] || return 1
  [ "$h" = "$host" ] || return 1
  kill -0 "$p" 2>/dev/null
}

clear_stale() {
  [ -d "$LOCK" ] || return 0
  is_live && return 1
  rm -rf "$LOCK"
  return 0
}

status_line() {
  if [ -d "$LOCK" ]; then
    if is_live; then
      printf 'gate running: pid %s on %s since %s (lock %s)\n' \
        "$(holder_pid)" "$(holder_host)" "$(holder_started)" "${LOCK#"$root"/}"
    else
      printf 'gate lock is STALE (pid %s, host %s, since %s) — --check clears it\n' \
        "$(holder_pid)" "$(holder_host)" "$(holder_started)"
    fi
  else
    printf 'gate window closed (no lock at %s)\n' "${LOCK#"$root"/}"
  fi
}

cmd_begin() {
  local wait_s="${1:-0}" waited=0
  # The pid recorded must be the HOLDER, not this helper: the helper exits as
  # soon as it has written the lock, and a pid that is already gone reads as a
  # stale lock to the next `--check`. The gate passes its own $$; a caller that
  # does not is the parent shell (which is alive while it works).
  local owner="${VERUS_GATE_LOCK_OWNER:-$PPID}"
  while :; do
    if mkdir "$LOCK" 2>/dev/null; then
      printf '%s\n' "$owner" > "$LOCK/pid"
      printf '%s\n' "$host" > "$LOCK/host"
      date -u +%Y-%m-%dT%H:%M:%SZ > "$LOCK/started"
      printf 'gate window opened at %s (pid %s, lock %s)\n' \
        "$(holder_started)" "$owner" "${LOCK#"$root"/}"
      return 0
    fi
    if clear_stale; then
      continue
    fi
    if [ "$waited" -ge "$wait_s" ]; then
      status_line >&2
      printf 'verus-gate-lock: refusing to start while a gate holds the window (waited %ss)\n' "$waited" >&2
      return 3
    fi
    [ "$waited" -eq 0 ] && printf 'verus-gate-lock: another gate holds the window — waiting up to %ss\n' "$wait_s" >&2
    sleep 5
    waited=$((waited + 5))
  done
}

cmd_end() {
  local owner="${VERUS_GATE_LOCK_OWNER:-$PPID}"
  if [ -d "$LOCK" ] && [ "$(holder_pid)" = "$owner" ]; then
    rm -rf "$LOCK"
    printf 'gate window closed at %s (pid %s)\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$owner"
    return 0
  fi
  return 0
}

cmd_check() {
  [ -d "$LOCK" ] || { echo "gate window is FREE"; return 0; }
  clear_stale && { echo "gate window is FREE (cleared a stale lock)"; return 0; }
  status_line
  return 1
}

cmd_selftest() {
  local rc n=0
  local saved="$LOCK"
  LOCK="$(mktemp -d)/lock"          # never touch the real window in a test
  rm -rf "$LOCK"
  bash "$0" --check >/dev/null; rc=$?; [ "$rc" -eq 0 ] && { echo "PASS free when absent"; n=$((n+1)); } || { echo "FAIL free when absent (rc=$rc)"; }
  # A HOLDER must outlive its own --begin, so the test acts as the holder:
  # mkdir + its own pid is exactly the on-disk format `--begin` writes.
  mkdir "$LOCK" && printf '%s\n' "$$" > "$LOCK/pid" \
    && printf '%s\n' "$host" > "$LOCK/host" \
    && date -u +%Y-%m-%dT%H:%M:%SZ > "$LOCK/started" && { echo "PASS a lock can be taken"; n=$((n+1)); } || echo "FAIL mkdir lock"
  [ -d "$LOCK" ] && [ -f "$LOCK/pid" ] && { echo "PASS lock carries a pid"; n=$((n+1)); } || echo "FAIL no pid in lock"
  VERUS_GATE_LOCK="$LOCK" bash "$0" --check >/dev/null 2>&1; rc=$?; [ "$rc" -eq 1 ] && { echo "PASS check reports a live gate"; n=$((n+1)); } || { echo "FAIL check rc=$rc"; }
  VERUS_GATE_LOCK="$LOCK" bash "$0" --begin 0 >/dev/null 2>&1; rc=$?; [ "$rc" -eq 3 ] && { echo "PASS a second gate is refused"; n=$((n+1)); } || { echo "FAIL second begin rc=$rc"; }
  printf '99999999\n' > "$LOCK/pid"  # a pid that is not alive
  VERUS_GATE_LOCK="$LOCK" bash "$0" --check >/dev/null 2>&1; rc=$?; [ "$rc" -eq 0 ] && [ ! -d "$LOCK" ] && { echo "PASS a dead holder is cleared"; n=$((n+1)); } || { echo "FAIL stale clear rc=$rc"; }
  LOCK="$saved"
  echo "verus-gate-lock: selftest $n/6 passed"
  [ "$n" -eq 6 ]
}

case "${1:-}" in
  --begin)  shift; cmd_begin "${1:-0}" ;;
  --end)    cmd_end ;;
  --check)  cmd_check ;;
  --status) status_line ;;
  --selftest) cmd_selftest ;;
  -h|--help) sed -n '2,/^$/p' "$0" | sed 's/^# //;s/^#//' ;;
  "")       status_line ;;
  *) echo "usage: ${0##*/} [--begin [secs]|--end|--check|--status|--selftest]" >&2; exit 2 ;;
esac
