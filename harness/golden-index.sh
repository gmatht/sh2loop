#!/bin/bash
# harness/golden-index.sh — regenerate the record's INDEX.tsv from what is
# actually in the record.
#
# WHY: INDEX.tsv used to be appended to by every round. An appended file can
# only be trusted as far as its writer chose to write it — no changed count, no
# byte total, no commit, and nothing to check it against — so nobody read it.
# Every row here is recomputed from a round's STAMP.tsv and MANIFEST.tsv
# (committed rounds via git, the in-flight round from the working tree), which
# makes drift impossible by construction: if a stamp is wrong, the row says so
# on the next run instead of preserving the claim forever.
#
# Columns (tab separated), one row per backend per round:
#   set_id backend sh2perl_sha sh2perl_base_sha commits corpus_sha counts
#   changed unchanged bytes render_fingerprint commit date
# `sh2perl_base_sha`..`sh2perl_sha` is the range the round's diff spans and
# `commits` its length; `changed` counts every example whose manifest row moved
# (text, status, added, removed), `unchanged` the rest; `bytes` is the total
# rendered size; `render_fingerprint` is identical for a heartbeat round.
# `commit` is "-" for the round that was in the working tree when the index was
# generated — the nightly writes its own row that way, so the index and the set
# it describes land in the same commit, and the next regeneration fills in the
# real sha.
#
# The in-tree window is bounded (--days, default 90): git keeps the full
# history, and an index row is only a convenience for reading the recent past.
#
# Usage:
#   harness/golden-index.sh                    regenerate $SH2_GOLDEN_REPO/INDEX.tsv
#   harness/golden-index.sh --root DIR         a specific record clone
#   harness/golden-index.sh --out FILE         write somewhere else
#   harness/golden-index.sh --days 30          shorter window (0 = keep all)
#   harness/golden-index.sh --no-worktree      committed rounds only
#
# Read-only with respect to the sets: it writes only the index file.
set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=golden-lib.sh
. "$HERE/golden-lib.sh"

ROOT="${SH2_GOLDEN_REPO:-}"
OUT=""; DAYS=90; WT=1
while [ $# -gt 0 ]; do
  case "$1" in
    --root) ROOT="${2:-}"; shift 2;;
    --out) OUT="${2:-}"; shift 2;;
    --days) DAYS="${2:-}"; shift 2;;
    --no-worktree) WT=0; shift;;
    -h|--help) awk 'NR > 1 && /^[^#]/ { exit } NR > 1' "${BASH_SOURCE[0]}"; exit 0;;
    *) gl_die "unknown argument: $1";;
  esac
done
if [ -z "$ROOT" ]; then
  ws="$(gl_workspace)" || gl_die "cannot find the workspace (pass --root)"
  ROOT="$ws/.golden-inbox"
fi
[ -n "$OUT" ] || OUT="$ROOT/INDEX.tsv"
git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1 || gl_die "not a git repo: $ROOT"
case "$DAYS" in ''|*[!0-9]*) gl_die "--days wants a number of days (0 = all)";; esac

HEADER='set_id	backend	sh2perl_sha	sh2perl_base_sha	commits	corpus_sha	counts	changed	unchanged	bytes	render_fingerprint	commit	date'

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
rows="$tmp/rows"; : > "$rows"
prevm="$tmp/prev"; newm="$tmp/new"
declare -A seen

stamp_get() {   # <stamp-text> <key>
  printf '%s\n' "$1" | awk -F'\t' -v k="$2" '$1 == k { print $2; exit }'
}

# One row from a stamp text + the manifests before/after it. The "before" is the
# previous round of the SAME path when there is one, else the newest pre-stable
# directory of that backend (so the migration round's row is a real diff rather
# than "all 556 added").
row_fields() {   # <stamp> <old-manifest> <new-manifest> <commit> <date>  -> prints 13 fields
  local stamp="$1" old="$2" new="$3" commit="$4" date="$5"
  local sid b sha base ncommits corpus counts fp ch un add rem r f e o
  sid="$(stamp_get "$stamp" set_id)"
  b="$(stamp_get "$stamp" backend)"
  sha="$(stamp_get "$stamp" sh2perl_sha)"
  base="$(stamp_get "$stamp" sh2perl_base_sha)"
  ncommits="$(stamp_get "$stamp" commits)"
  corpus="$(stamp_get "$stamp" corpus_sha256)"
  fp="$(stamp_get "$stamp" render_fingerprint)"
  r="$(stamp_get "$stamp" rendered)"; f="$(stamp_get "$stamp" refused)"
  e="$(stamp_get "$stamp" error)"; o="$(stamp_get "$stamp" oversize)"
  counts="$(printf 'r%s/f%s/e%s/o%s' "${r:--}" "${f:--}" "${e:--}" "${o:--}")"
  IFS=$'\t' read -r ch un add rem < <(gl_manifest_delta "$old" "$new")
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    "$sid" "${b:--}" "${sha:--}" "${base:--}" "${ncommits:--}" "${corpus:--}" \
    "$counts" "$((ch + add + rem))" "$un" "$(gl_manifest_bytes "$new")" "${fp:--}" "$commit" "$date"
}

# A pre-stable round directory has no STAMP.tsv: its identity is the directory
# name (that IS the set_id) plus render.json. Emit the same key/value text, so
# the row builder has one shape to read and the old rounds are not lost from
# the index the moment the layout changed.
legacy_stamp() {   # <commit> <dir>
  local json
  json="$(git -C "$ROOT" show "$1:$2/render.json" 2>/dev/null)"
  printf 'set_id\t%s\n' "$(basename "$2")"
  printf 'backend\t%s\n' "$(printf '%s' "$json" | sed -n 's/^  "backend": "\([^"]*\)".*/\1/p')"
  printf 'sh2perl_sha\t%s\n' "$(printf '%s' "$json" | sed -n 's/^  "sh2perl_worktree_sha": "\([^"]*\)".*/\1/p')"
  printf 'sh2perl_base_sha\t-\ncommits\t-\n'
  printf 'corpus_sha256\t%s\n' "$(printf '%s' "$json" | sed -n 's/.*"corpus": {.*"sha256": "\([0-9a-f]*\)".*/\1/p')"
  printf 'rendered\t%s\n' "$(printf '%s' "$json" | sed -n 's/.*"rendered": \([0-9]*\).*/\1/p')"
  printf 'refused\t%s\n' "$(printf '%s' "$json" | sed -n 's/.*"refused": \([0-9]*\).*/\1/p')"
  printf 'error\t%s\n' "$(printf '%s' "$json" | sed -n 's/.*"error": \([0-9]*\).*/\1/p')"
  printf 'oversize\t%s\n' "$(printf '%s' "$json" | sed -n 's/.*"oversize": \([0-9]*\).*/\1/p')"
  printf 'unstable\t%s\n' "$(printf '%s' "$json" | sed -n 's/^  "unstable": \([01]\).*/\1/p')"
  printf 'render_fingerprint\t-\n'
  printf 'created_utc\t%s\n' "$(printf '%s' "$json" | sed -n 's/^  "created_utc": "\([^"]*\)".*/\1/p')"
}

# ── committed rounds ─────────────────────────────────────────────────────
# `git log --name-only` over every stamp path (stable and pre-stable) is the
# round list; rename detection off, so a path is always printed as itself.
commit=""
declare -A dir_seen   # set dirs already handled for the current commit
while IFS= read -r line; do
  case "$line" in '') continue;; esac
  if [ "${#line}" -eq 40 ] && [ -z "${line//[0-9a-f]/}" ]; then
    commit="$line"; dir_seen=(); continue
  fi
  [ -n "$commit" ] || continue
  dir="${line%/*}"
  [ -z "${dir_seen[$dir]:-}" ] || continue
  dir_seen[$dir]=1
  stamp="$(git -C "$ROOT" show "$commit:$dir/STAMP.tsv" 2>/dev/null)"
  [ -n "$stamp" ] || stamp="$(legacy_stamp "$commit" "$dir")"
  sid="$(stamp_get "$stamp" set_id)"
  [ -n "$sid" ] || continue
  [ -z "${seen[$sid]:-}" ] || continue
  seen[$sid]=1
  b="$(stamp_get "$stamp" backend)"
  [ -n "$b" ] || b="$(basename "$dir")"
  : > "$prevm"; : > "$newm"
  git -C "$ROOT" show "$commit:$dir/MANIFEST.tsv" > "$newm" 2>/dev/null || true
  git -C "$ROOT" show "$commit^:$dir/MANIFEST.tsv" > "$prevm" 2>/dev/null || true
  if [ ! -s "$prevm" ]; then
    # the same path may not exist one commit back (a pre-stable round is a new
    # directory), so compare against that backend's previous round instead
    prevdir_at="$(gl_legacy_dir_at "$ROOT" "$commit^" "$b")"
    [ -n "$prevdir_at" ] && git -C "$ROOT" show "$commit^:$prevdir_at/MANIFEST.tsv" > "$prevm" 2>/dev/null
  fi
  row_fields "$stamp" "$prevm" "$newm" "$commit" \
    "$(gl_commit_date "$ROOT" "$commit")" >> "$rows"
# Both paths: a stable round rewrites STAMP.tsv (and usually MANIFEST.tsv), a
# pre-stable round ADDS sets/<round-id>/MANIFEST.tsv, and a heartbeat round
# changes only STAMP.tsv + render.json (the manifest's bytes do not move).
done < <(git -C "$ROOT" -c diff.renames=false log --format='%H' --name-only -- \
  'sets/*/STAMP.tsv' 'sets/*/MANIFEST.tsv' 2>/dev/null)

# ── the round in the working tree ────────────────────────────────────────
# Only the stable dirs: a pre-stable round dir is history the moment it lands.
# A set whose set_id is already in `seen` is the committed HEAD round, not a
# new one.
if [ "$WT" = 1 ]; then
  for sd in "$ROOT"/sets/*/; do
    [ -d "$sd" ] || continue
    b="$(basename "$sd")"
    case "$b" in *-*) continue;; esac
    [ -s "$sd/STAMP.tsv" ] || continue
    stamp="$(cat "$sd/STAMP.tsv")"
    sid="$(stamp_get "$stamp" set_id)"
    [ -n "$sid" ] || continue
    [ -z "${seen[$sid]:-}" ] || continue
    seen[$sid]=1
    prevdir="$(gl_prev_set_dir "$ROOT" "$b")"
    : > "$prevm"
    [ -n "$prevdir" ] && git -C "$ROOT" show "HEAD:$prevdir/MANIFEST.tsv" > "$prevm" 2>/dev/null
    created="$(stamp_get "$stamp" created_utc)"
    row_fields "$stamp" "$prevm" "$sd/MANIFEST.tsv" "-" "${created%%T*}" >> "$rows"
  done
fi

# ── window + output ──────────────────────────────────────────────────────
# set_id starts with the round's UTC stamp, so the window is a string compare
# against the cutoff; the in-flight round ("-" commit) is always kept.
cutoff=""
[ "$DAYS" -gt 0 ] && cutoff="$(date -u -d "$DAYS days ago" +%Y%m%dT%H%M%SZ)"

{
  printf '%s\n' "$HEADER"
  LC_ALL=C sort -t$'\t' -k1,1 "$rows" | while IFS= read -r row; do
    id="${row%%$'\t'*}"
    [ -z "$cutoff" ] || [ ! "$id" \< "$cutoff" ] || continue
    printf '%s\n' "$row"
  done
} > "$tmp/index"

mv -f "$tmp/index" "$OUT"
n="$(($(wc -l < "$OUT") - 1))"
gl_log "INDEX.tsv: $n row(s), ${DAYS}-day window, -> $OUT"
