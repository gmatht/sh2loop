#!/bin/bash
# harness/submodule-reach.sh — can anyone actually check this out?
#
# The workspace pins a submodule commit (the `sh2perl` gitlink). Nothing checked
# that the pinned commit exists on the submodule's remote, so a workspace could
# be pushed with a gitlink pointing at a SHA nobody else has — which surfaces
# only when someone tries to clone or `git submodule update`.
#
# This thread hit both halves of it: the pinned line was NOT a descendant of
# `origin/main` (a content-free merge commit was needed before the push would
# fast-forward), and `origin/main` was six weeks stale while the local line was
# 605 commits ahead. Both are reported here, locally and (with --fetch) against
# the real remote.
#
#   ./harness/submodule-reach.sh                 check the workspace's gitlink
#   ./harness/submodule-reach.sh --fetch         `git fetch` first, then check
#                                                against the live origin/<branch>
#   ./harness/submodule-reach.sh --json          machine-readable verdict
#   ./harness/submodule-reach.sh --repo DIR --pinned SHA
#                                                check any repo/pin (testable)
#   ./harness/submodule-reach.sh --selftest      four scratch-repo states with
#                                                known verdicts
#
# Verdicts (exit 0 ok, 4 problem, 2 cannot measure):
#   pushed   the pinned SHA is an ancestor of origin/<branch> — checkout works
#   ahead    pinned is a DESCENDANT of origin/<branch> (N commits): the pin is
#            real but unpushed, so a push of it is a fast-forward and a clone of
#            the workspace would not find it
#   diverged neither contains the other: a push of the pin needs a merge (or a
#            force), and origin/<branch> has commits the pinned line lacks
#   unknown  the pinned SHA is not in the submodule repo at all: broken gitlink
#   nobase   no origin/<branch> ref to compare with (run with --fetch)
#
# The comparison is against the submodule's local `origin/<branch>` ref unless
# `--fetch` is given; the report always says which, because a stale ref is how
# this class of breakage hides.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
repo=""; pinned=""; fetch=0; json=0; selftest=0

while [ $# -gt 0 ]; do
  case "$1" in
    --repo) shift; repo="${1:-}" ;;
    --repo=*) repo="${1#--repo=}" ;;
    --pinned) shift; pinned="${1:-}" ;;
    --pinned=*) pinned="${1#--pinned=}" ;;
    --fetch) fetch=1 ;;
    --json) json=1 ;;
    --selftest) selftest=1 ;;
    -h|--help) sed -n '2,40p' "$0"; exit 0 ;;
    *) echo "submodule-reach: unknown argument $1" >&2; exit 2 ;;
  esac
  shift
done

git_() { command git -C "$1" "${@:2}"; }

# ── the check, usable on any repo/pin pair (that is what --selftest drives) ──
measure() {
  local dir=$1 pin=$2 do_fetch=$3
  if ! git_ "$dir" rev-parse --git-dir >/dev/null 2>&1; then
    echo "norepo"; return
  fi
  if [ -z "$pin" ]; then
    pin=$(git_ "$dir" rev-parse --verify -q HEAD)
  fi
  if ! git_ "$dir" cat-file -e "$pin^{commit}" 2>/dev/null; then
    echo "unknown $pin - -"; return
  fi
  local branch
  branch=$(git_ "$dir" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)
  [ -n "$branch" ] || branch="origin/main"
  branch=${branch#origin/}
  if [ "$do_fetch" = 1 ]; then
    git_ "$dir" fetch --quiet origin "$branch" >/dev/null 2>&1
  fi
  local base="refs/remotes/origin/$branch"
  if ! git_ "$dir" rev-parse --verify -q "$base" >/dev/null; then
    echo "nobase $pin $branch -"
    return
  fi
  local ahead behind
  if git_ "$dir" merge-base --is-ancestor "$pin" "$base" 2>/dev/null; then
    ahead=$(git_ "$dir" rev-list --count "$base..$pin")
    echo "pushed $pin $branch $ahead"
    return
  fi
  if git_ "$dir" merge-base --is-ancestor "$base" "$pin" 2>/dev/null; then
    ahead=$(git_ "$dir" rev-list --count "$base..$pin")
    echo "ahead $pin $branch $ahead"
    return
  fi
  ahead=$(git_ "$dir" rev-list --count "$base..$pin")
  behind=$(git_ "$dir" rev-list --count "$pin..$base")
  echo "diverged $pin $branch $ahead $behind"
}

if [ "$selftest" = 1 ]; then
  st=$(mktemp -d) || exit 2
  trap 'rm -rf "$st"' EXIT
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  command git init --quiet --bare "$st/remote.git" || exit 2
  command git clone --quiet "$st/remote.git" "$st/work" 2>/dev/null || exit 2
  ( cd "$st/work" && echo one > f && command git add f && command git commit -qm one && command git branch -M main && command git push -qu origin main ) >/dev/null 2>&1
  sha_pushed=$(git_ "$st/work" rev-parse HEAD)
  ( cd "$st/work" && echo two > f && command git commit -qam two ) >/dev/null 2>&1
  sha_ahead=$(git_ "$st/work" rev-parse HEAD)

  pass=0; bad=0
  chk() {
    local want=$1 pin=$2 case_name=$3
    local got
    got=$("$0" --repo "$st/work" --pinned "$pin" --json 2>/dev/null \
          | python3 -c 'import json,sys; print(json.load(sys.stdin)["state"])' 2>/dev/null)
    if [ "$got" = "$want" ]; then
      pass=$((pass+1)); echo "ok   $case_name -> $got"
    else
      bad=$((bad+1)); echo "FAIL $case_name -> got '$got', want '$want'"
    fi
  }
  # measured while the remote still only has `one`, so these two states are the
  # ones a stale-but-consistent checkout produces
  chk pushed "$sha_pushed" pushed
  chk ahead  "$sha_ahead"  ahead

  # a remote commit the local line does not have -> divergence. The bare repo's
  # HEAD is still refs/heads/master after `init --bare`, so point it at main or
  # the second clone checks out an unborn branch and commits nothing.
  command git -C "$st/remote.git" symbolic-ref HEAD refs/heads/main || exit 2
  command git clone --quiet "$st/remote.git" "$st/other" 2>/dev/null || exit 2
  ( cd "$st/other" && echo other > g && command git add g && command git commit -qm other && command git push -q origin main ) >/dev/null || { echo "selftest: cannot create the diverging remote commit" >&2; exit 2; }
  ( cd "$st/work" && command git fetch -q origin main && echo three > h && command git add h && command git commit -qm three ) >/dev/null 2>&1
  sha_diverged=$(git_ "$st/work" rev-parse HEAD)
  sha_missing=0123456789abcdef0123456789abcdef01234567
  chk diverged "$sha_diverged" diverged
  chk unknown  "$sha_missing"  missing-object
  if [ "$bad" = 0 ]; then
    echo "submodule-reach --selftest: $pass/$pass cases behaved"
    exit 0
  fi
  echo "submodule-reach --selftest: $bad case(s) wrong"
  exit 4
fi

[ -n "$repo" ] || repo="$ROOT/sh2perl"
if [ -z "$pinned" ] && [ -z "$repo" ]; then
  echo "submodule-reach: no repo" >&2; exit 2
fi
# The workspace's gitlink is the thing that must be reachable; --pinned wins,
# and a bare --repo checks that repo's HEAD.
gitlink=""
if [ -z "$repo" ] || [ "$repo" = "$ROOT/sh2perl" ]; then
  gitlink=$(git_ "$ROOT" ls-tree HEAD sh2perl 2>/dev/null | awk '{print $3}')
  [ -n "$pinned" ] || pinned="$gitlink"
fi
[ -n "$pinned" ] || { echo "submodule-reach: no pinned SHA (no gitlink, no --pinned)" >&2; exit 2; }
[ -n "$gitlink" ] || gitlink="$pinned"

out=$(measure "$repo" "$pinned" "$fetch")
set -- $out
state=${1:-norepo}; pin=${2:-$pinned}; branch=${3:-origin/main}; n1=${4:--}; n2=${5:--}

source_note="$repo"
headstate=$(git_ "$repo" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "?")
dirty=$(git_ "$repo" status --porcelain 2>/dev/null | wc -l)
ref_kind="local ref (no --fetch)"
[ "$fetch" = 1 ] && ref_kind="fetched origin/$branch"

rc=0
case "$state" in
  pushed)   verdict="OK"; why="the pinned commit is on $branch — a clone can check it out" ;;
  ahead)    verdict="UNPUSHED"; why="pinned is $n1 commit(s) ahead of $branch: a push is a fast-forward, but a clone of this workspace cannot find the commit until then"; rc=4 ;;
  diverged) verdict="DIVERGED"; why="neither contains the other ($n1 ahead, $n2 behind): a push of the pin needs a merge or force, and $branch has work the pinned line lacks"; rc=4 ;;
  unknown)  verdict="BROKEN"; why="the pinned commit is not in $repo at all — the gitlink points at nothing"; rc=4 ;;
  nobase)   verdict="NOBASE"; why="no origin/$branch ref to compare with (run with --fetch)"; rc=4 ;;
  norepo)   verdict="NOREPO"; why="$repo is not a git repository"; rc=2 ;;
  *)        verdict="ERROR"; why="unexpected measurement: $out"; rc=2 ;;
esac

if [ "$json" = 1 ]; then
  python3 - "$verdict" "$rc" "$state" "$pin" "$branch" "$n1" "$n2" "$gitlink" "$headstate" "$dirty" "$ref_kind" <<'JSONPY'
import json, sys
verdict, rc, state, pin, branch, n1, n2, gitlink, head, dirty, ref = sys.argv[1:12]
print(json.dumps({
    "verdict": verdict,
    "exit": int(rc),
    "state": state,
    "pinned": pin,
    "gitlink": gitlink,
    "branch": branch,
    "ahead": None if n1 == "-" else int(n1),
    "behind": None if n2 == "-" else int(n2),
    "comparedAgainst": ref,
    "submoduleHead": head,
    "submoduleDirty": int(dirty),
}, indent=1))
JSONPY
  exit $rc
fi

echo "submodule-reach: $verdict — $why"
echo "  gitlink  $gitlink"
[ "$gitlink" = "$pin" ] || echo "  pinned   $pin"
echo "  branch   origin/$branch ($ref_kind)"
[ "$n1" = "-" ] || echo "  delta    $n1 ahead / $n2 behind"
echo "  checkout $headstate, $dirty uncommitted path(s)"
[ "$rc" = 0 ] || echo "  fix      push the submodule first, then bump the gitlink"
exit $rc
