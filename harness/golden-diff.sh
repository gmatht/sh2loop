#!/bin/bash
# harness/golden-diff.sh — compare two golden render sets (or a set against a
# recorded revision), per backend, and say what actually changed.
#
# WHY: the behaviour gates compare program OUTPUT, so a lowering can change
# every emission it touches and still pass. The golden record keeps the
# rendered text; this turns two records into the review surface:
#   "rs fea559e → rs 1a2b3c4: 61 rendered changed, 2 rendered→refused, 1 new"
#
# Usage:
#   harness/golden-diff.sh <setA> <setB>          summarise A → B
#   harness/golden-diff.sh <setA> --list          list changed examples
#   harness/golden-diff.sh <setA> --grep PATTERN  show files whose render
#                                                 matches/loses PATTERN
#   harness/golden-diff.sh <setA> --stat          git-style diffstat per file
#   harness/golden-diff.sh <set>                  a set's own stamp and counts
#   harness/golden-diff.sh rust                   this backend's current set
#   harness/golden-diff.sh rust --rev HEAD~1      the previous round's change
#   harness/golden-diff.sh rust --rev A..B        from round A to round B
#   harness/golden-diff.sh rust --since 2026-12-01     the change since then
#   harness/golden-diff.sh rust --rounds 3        the change over 3 rounds
#   harness/golden-diff.sh rust --history 051_primes   one render across rounds
#   harness/golden-diff.sh rust --rev HEAD --json      machine-readable summary
#
# --rev takes any revision of the record (a sha, HEAD~3, the tag `round/<utc>`
# the nightly writes). --since resolves the same way but also accepts a date
# (YYYY-MM-DD: the record as of the end of that day) and a round id
# (`<utc>-<sha7>-<backend>`, the INDEX key) — so nobody has to find the commit.
# --rounds N walks N commits back through that backend's STAMP.tsv history, so
# it counts ROUNDS rather than commits: N=1 is the last published round, which
# is the comparison you want right after rendering a new one (a fresh round is
# not committed yet, so HEAD *is* the previous round).
#
# A set is a directory (STAMP.tsv + render.json + MANIFEST.tsv + renders/). A
# backend's current set is the stable sets/<backend>/ that each round
# overwrites, so `git -C $SH2_GOLDEN_REPO diff -- sets/rust` is already the
# round's change and `golden-diff.sh rust` is the summary of it; the revision
# modes do the same per-file accounting against any recorded round (including
# the pre-stable per-round directories, which still resolve).
# The record root is $SH2_GOLDEN_REPO, else the ignored .golden-inbox/.
#
# Exit: 0 no differences, 1 differences, 2 usage/error. A difference between
# sets rendered from DIFFERENT sh2perl commits is reported but still exit 1 —
# the caller decides whether that is expected.
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=golden-lib.sh
. "$HERE/golden-lib.sh"

WS="$(gl_workspace)" || gl_die "cannot find the workspace"
ROOT="${SH2_GOLDEN_REPO:-$WS/.golden-inbox}"

mode=summary
args=()
REV=""; SINCE=""; ROUNDS=""; HISTORY=""; JSONMODE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --list) mode=list; shift ;;
    --stat) mode=stat; shift ;;
    --grep) mode=grep; shift ;;
    --rev) REV="${2:-}"; [ -n "$REV" ] || gl_die "--rev needs a git revision"; shift 2 ;;
    --since) SINCE="${2:-}"; [ -n "$SINCE" ] || gl_die "--since needs a date, tag or round id"; shift 2 ;;
    --rounds) ROUNDS="${2:-}"; [ -n "$ROUNDS" ] || gl_die "--rounds needs a count"; shift 2 ;;
    --history) HISTORY="${2:-}"; [ -n "$HISTORY" ] || gl_die "--history needs an example name"; shift 2 ;;
    --json) JSONMODE=1; shift ;;
    -h|--help) awk 'NR > 1 && /^[^#]/ { exit } NR > 1' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) args+=("$1"); shift ;;
  esac
done
# --rev/--since/--rounds against no set argument means the rust set (the backend
# a round renders by default); without them there is nothing to name.
[ ${#args[@]} -gt 0 ] || [ -z "${REV}${SINCE}${ROUNDS}" ] || args=(rs)

resolve() {   # <set-or-backend>  -> set dir
  local x="$1"
  [ -n "$x" ] || return 1        # an omitted argument is not the record root's sets/
  if [ -d "$x" ]; then printf '%s\n' "$x"; return 0; fi
  # a backend name: its stable set, else the newest stamped round (records made
  # before the stable layout keep one directory per round; those still resolve)
  local stable; stable="$(gl_setdir "$ROOT" "$x")"
  if [ -d "$stable" ]; then printf '%s\n' "$stable"; return 0; fi
  local latest
  latest="$(ls -1d "$ROOT"/sets/*-"$(gl_lang "$x")" 2>/dev/null | sort | tail -1)"
  [ -n "$latest" ] && { printf '%s\n' "$latest"; return 0; }
  return 1
}

set_field() {   # <setdir> <render.json key>
  sed -n "s/^  \"$2\": *\"\\{0,1\\}\\([^\",]*\\)\"\\{0,1\\},\\{0,1\\}$/\\1/p" "$1/render.json" 2>/dev/null | head -1
}
stamp_field() {   # <setdir> <STAMP.tsv key>
  awk -F'\t' -v k="$2" '$1==k {print $2; exit}' "$1/STAMP.tsv" 2>/dev/null
}
describe() {   # <setdir> — the round id, or the directory name for a legacy set
  local id; id="$(stamp_field "$1" set_id)"
  printf '%s' "${id:-$(basename "$1")}"
}
note() {   # human line, or stderr when the output is JSON
  if [ "$JSONMODE" = 1 ]; then gl_log "$*"; else printf '%s\n' "$*"; fi
}

# ── the record's revisions ───────────────────────────────────────────────
# A revision of the record: a sha/tag/ref, a date (the state at the end of that
# day) or a round id (the set_id the nightly and STAMP.tsv share).
rec_commit() {   # <rev|date|round-id> -> commit sha
  local x="$1" c
  if git -C "$ROOT" rev-parse --verify -q "$x^{commit}" >/dev/null 2>&1; then
    git -C "$ROOT" rev-parse --verify "$x^{commit}"; return 0
  fi
  case "$x" in
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9])
      c="$(git -C "$ROOT" rev-list -1 --before="$x 23:59:59" HEAD 2>/dev/null)"
      [ -n "$c" ] && { printf '%s\n' "$c"; return 0; } ;;
    [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]T[0-9][0-9][0-9][0-9][0-9][0-9]Z-*)
      # The round that WROTE this set_id is the OLDEST pickaxe hit: the next
      # round also matches, because it removed the string from STAMP.tsv.
      c="$(git -C "$ROOT" log --format=%H --diff-filter=AM -S"$x" -- 'sets/*/STAMP.tsv' | tail -1)"
      [ -n "$c" ] && { printf '%s\n' "$c"; return 0; } ;;
  esac
  return 1
}

# The set path a backend had AT a revision: the stable path when it existed
# yet, else the newest pre-stable round directory for that backend.
set_path_at() {   # <commit> <backend>
  local c="$1" b; b="$(gl_lang "$2")"
  if git -C "$ROOT" cat-file -e "$c:sets/$b/STAMP.tsv" 2>/dev/null; then
    printf 'sets/%s\n' "$b"; return 0
  fi
  # pre-stable rounds: one directory per round (the round id is its name)
  gl_legacy_dir_at "$ROOT" "$c" "$b"
}

extract_set() {   # <commit> <backend> <destdir> -> extracted set dir
  local c="$1" b="$2" dest="$3" p
  p="$(set_path_at "$c" "$b")"
  [ -n "$p" ] || return 1
  mkdir -p "$dest"
  git -C "$ROOT" archive "$c" "$p" 2>/dev/null | tar -x -C "$dest" 2>/dev/null
  [ -d "$dest/$p" ] || return 1
  printf '%s\n' "$dest/$p"
}

backend_hint="${args[0]:-rs}"

# ── one example across rounds ────────────────────────────────────────────
if [ -n "$HISTORY" ]; then
  b="$(gl_lang "$backend_hint")"; ext="$(gl_ext "$b")"
  path="sets/$b/renders/$HISTORY.$ext"
  mapfile -t hs < <(git -C "$ROOT" -c diff.renames=false log --format='%H' --reverse -- \
    "$path" "sets/*-$b/renders/$HISTORY.$ext" 2>/dev/null)
  [ ${#hs[@]} -gt 0 ] || gl_die "no recorded history for $HISTORY ($b)"
  printf '%-10s %-8s %-44s %7s %7s %9s\n' date commit round '+' '-' bytes
  for c in "${hs[@]}"; do
    sp="$(set_path_at "$c" "$b")"
    rpath="${sp:-sets/$b}/renders/$HISTORY.$ext"
    read -r add del < <(git -C "$ROOT" show --format= --numstat "$c" -- "$rpath" 2>/dev/null \
      | awk -F'\t' 'NF >= 3 { a += $1; d += $2 } END { printf "%d %d\n", a, d }')
    bytes="$(git -C "$ROOT" cat-file -s "$c:$rpath" 2>/dev/null || printf -- '-')"
    sid=""
    [ -n "$sp" ] && sid="$(git -C "$ROOT" show "$c:$sp/STAMP.tsv" 2>/dev/null \
      | awk -F'\t' '$1 == "set_id" { print $2; exit }')"
    # a pre-stable round's id IS its directory name
    [ -n "$sid" ] || [ -z "$sp" ] || sid="$(basename "$sp")"
    printf '%-10s %-8s %-44s %7s %7s %9s\n' "$(gl_commit_date "$ROOT" "$c")" \
      "${c:0:7}" "${sid:--}" "$add" "$del" "$bytes"
  done
  exit 0
fi

# ── resolve the two states ───────────────────────────────────────────────
if [ -n "$ROUNDS" ]; then
  case "$ROUNDS" in ''|*[!0-9]*) gl_die "--rounds needs a positive integer";; esac
  b="$(gl_lang "$backend_hint")"
  # A round touches STAMP.tsv; a pre-stable round ADDS sets/<id>/MANIFEST.tsv.
  REV="$(git -C "$ROOT" -c diff.renames=false log --format=%H -- \
    "sets/$b/STAMP.tsv" "sets/*-$b/MANIFEST.tsv" 2>/dev/null | sed -n "${ROUNDS}p")"
  [ -n "$REV" ] || gl_die "no round $ROUNDS recorded for $b"
fi
if [ -n "$SINCE" ]; then
  REV="$(rec_commit "$SINCE")" || gl_die "cannot resolve --since $SINCE to a record revision"
fi

revtmp=""
if [ -n "$REV" ]; then
  [ "$mode" = grep ] && gl_die "--rev compares two states; --grep searches one set"
  [ -z "${args[1]:-}" ] || gl_die "--rev compares a set with its own past; drop the second set"
  revtmp="$(mktemp -d)"; trap 'rm -rf "$revtmp"' EXIT
  case "$REV" in
    *..*)
      rev_a="${REV%%..*}"; rev_b="${REV##*..}"
      [ -n "$rev_a" ] && [ -n "$rev_b" ] || gl_die "--rev A..B needs two revisions"
      ca="$(rec_commit "$rev_a")" || gl_die "not a revision of $ROOT: $rev_a"
      cb="$(rec_commit "$rev_b")" || gl_die "not a revision of $ROOT: $rev_b"
      A="$(extract_set "$ca" "$backend_hint" "$revtmp/a")" || gl_die "no $backend_hint set at $rev_a"
      B="$(extract_set "$cb" "$backend_hint" "$revtmp/b")" || gl_die "no $backend_hint set at $rev_b"
      ;;
    *)
      c="$(rec_commit "$REV")" || gl_die "not a revision of $ROOT: $REV"
      A="$(extract_set "$c" "$backend_hint" "$revtmp")" || gl_die "no $backend_hint set at $REV"
      B="$(resolve "$backend_hint")" || gl_die "no current $backend_hint set (render a round first)"
      ;;
  esac
else
  A="$(resolve "${args[0]:-}")" || gl_die "no such set: ${args[0]:-<none>}"
  B=""; grep_pattern=""
  case "$mode" in
    grep) grep_pattern="${args[1]:-}"; [ -n "$grep_pattern" ] || gl_die "--grep needs a pattern" ;;
    *) [ -z "${args[1]:-}" ] || B="$(resolve "${args[1]}")" || gl_die "no such set: ${args[1]}" ;;
  esac
fi

if [ "$mode" = grep ]; then
  gl_log "searching $(describe "$A")"
  hits=0
  while IFS=$'\t' read -r name _ _ status; do
    [ "$status" = rendered ] || continue
    f="$(ls "$A/renders/$name".* 2>/dev/null | head -1)"
    [ -n "$f" ] || continue
    if command grep -qE -- "$grep_pattern" "$f"; then
      printf '%s\t%s\n' "$name" "$f"; ((hits++))
    fi
  done < "$A/MANIFEST.tsv"
  gl_log "$hits file(s) match /$grep_pattern/"
  [ "$hits" -gt 0 ] && exit 1 || exit 0
fi

if [ -z "$B" ]; then
  # single set: its own stamp, then how the examples landed
  echo "set: $(describe "$A")"
  if [ -s "$A/STAMP.tsv" ]; then
    sed 's/^/  /' "$A/STAMP.tsv"
  else      # a pre-stable set: no STAMP.tsv, so read the stamp and the tally
    echo "  renderer  $(sed -n '/"renderer"/p' "$A/render.json")"
    echo "  corpus    $(sed -n '/"corpus"/p' "$A/render.json")"
    awk -F'\t' '{c[$4]++} END {for (k in c) printf "  %-9s %d\n", k, c[k]}' "$A/MANIFEST.tsv"
  fi
  exit 0
fi

# ── A → B ────────────────────────────────────────────────────────────────
a_sha="$(set_field "$A" sh2perl_worktree_sha)"; b_sha="$(set_field "$B" sh2perl_worktree_sha)"
a_behind="$(set_field "$A" sh2perl_worktree_behind)"; b_behind="$(set_field "$B" sh2perl_worktree_behind)"
note "A: $(describe "$A")${REV:+ (at $REV)}  [$a_behind behind main]"
note "B: $(describe "$B")  [$b_behind behind main]"
if [ "$a_sha" != "$b_sha" ]; then
  note "note: different sh2perl commits — differences may come from the renderer, not the change under test"
fi
if [ "$a_behind" != "$b_behind" ]; then
  note "note: the two worktrees are at different distances from main ($a_behind vs $b_behind) — renders are not like-for-like"
fi
for s in "$A" "$B"; do
  [ "$(set_field "$s" unstable)" = 1 ] && note "warning: $(describe "$s") is marked unstable (nondeterministic render)"
done

declare -A a_status b_status
while IFS=$'\t' read -r n _ _ st; do a_status["$n"]="$st"; done < "$A/MANIFEST.tsv"
while IFS=$'\t' read -r n _ _ st; do b_status["$n"]="$st"; done < "$B/MANIFEST.tsv"

changed=0; became_rendered=0; became_refused=0; added=0; removed=0; same=0
: > /tmp/.golden-diff-list.$$
for n in "${!b_status[@]}"; do
  bs="${b_status[$n]}"; as="${a_status[$n]:-}"
  if [ -z "$as" ]; then
    printf 'added\t%s\t%s\n' "$n" "$bs" >> /tmp/.golden-diff-list.$$; ((added++)); continue
  fi
  if [ "$as" = "$bs" ] && [ "$as" = rendered ]; then
    fa="$(ls "$A/renders/$n".* 2>/dev/null | head -1)"; fb="$(ls "$B/renders/$n".* 2>/dev/null | head -1)"
    if cmp -s "$fa" "$fb"; then ((same++)); else
      printf 'changed\t%s\t%s\n' "$n" "$bs" >> /tmp/.golden-diff-list.$$; ((changed++))
    fi
  elif [ "$as" = rendered ] && [ "$bs" != rendered ]; then
    printf 'rendered→%s\t%s\t%s\n' "$bs" "$n" "$bs" >> /tmp/.golden-diff-list.$$; ((became_refused++))
  elif [ "$as" != rendered ] && [ "$bs" = rendered ]; then
    printf '%s→rendered\t%s\t%s\n' "$as" "$n" "$bs" >> /tmp/.golden-diff-list.$$; ((became_rendered++))
  elif [ "$as" != "$bs" ]; then
    printf '%s→%s\t%s\t%s\n' "$as" "$bs" "$n" "$bs" >> /tmp/.golden-diff-list.$$; ((changed++))
  fi
done
for n in "${!a_status[@]}"; do
  [ -n "${b_status[$n]:-}" ] || { printf 'removed\t%s\t\n' "$n" >> /tmp/.golden-diff-list.$$; ((removed++)); }
done

rc=0
[ $((changed + became_refused + became_rendered + added + removed)) -gt 0 ] && rc=1

if [ "$JSONMODE" = 1 ]; then
  names="$(LC_ALL=C sort -k2 /tmp/.golden-diff-list.$$ | awk -F'\t' 'NR <= 50 { printf "%s\"%s\"", (NR > 1 ? "," : ""), $2 }')"
  printf '{"a":"%s","b":"%s","a_sh2perl_sha":"%s","b_sh2perl_sha":"%s","changed":%d,"rendered_to_not":%d,"not_to_rendered":%d,"added":%d,"removed":%d,"unchanged":%d,"examples":[%s]}\n' \
    "$(describe "$A")" "$(describe "$B")" "$a_sha" "$b_sha" \
    "$changed" "$became_refused" "$became_rendered" "$added" "$removed" "$same" "$names"
  rm -f /tmp/.golden-diff-list.$$
  exit "$rc"
fi

echo
printf '  rendered changed   %d\n' "$changed"
printf '  rendered → not     %d\n' "$became_refused"
printf '  not → rendered     %d\n' "$became_rendered"
printf '  added / removed    %d / %d\n' "$added" "$removed"
printf '  unchanged          %d\n' "$same"

case "$mode" in
  list) LC_ALL=C sort -k2 /tmp/.golden-diff-list.$$ ;;
  stat)
    while IFS=$'\t' read -r kind n _; do
      fa="$(ls "$A/renders/$n".* 2>/dev/null | head -1)"; fb="$(ls "$B/renders/$n".* 2>/dev/null | head -1)"
      [ -n "$fa" ] && [ -n "$fb" ] || { printf '%s\t%s\t%s\n' "$kind" "$n" "(-)"; continue; }
      d="$(diff -U0 "$fa" "$fb" 2>/dev/null | command grep -c '^[-+][^-+]' || true)"
      printf '%s\t%s\t%s changed lines\n' "$kind" "$n" "$d"
    done < <(LC_ALL=C sort -k2 /tmp/.golden-diff-list.$$)
    ;;
  summary)
    LC_ALL=C sort -k2 /tmp/.golden-diff-list.$$ | head -20
    n=$(wc -l < /tmp/.golden-diff-list.$$)
    [ "$n" -gt 20 ] && echo "... $((n - 20)) more (use --list)"
    ;;
esac
rm -f /tmp/.golden-diff-list.$$
exit "$rc"
