#!/bin/bash
# harness/golden-nightly.sh — record a render round into gmatht/sh2examples
# (the rendered sets are committed files) . Driven by a cron entry at 03:14:
#
#   14 3 * * * HOME=<user home> <this checkout>/harness/golden-nightly.sh >> <this checkout>/loop-golden.log 2>&1
#
# (install with --install-cron; it derives every path from THIS file, so the
# entry survives a tree move — re-run it after one rather than hand-editing a
# stale absolute path, same rule as reap-orphan-examples.sh.)
#
# WHAT IT DOES, and why in this order:
#   1. Take the render lock. A round rewrites `renders/` under the record
#      root in place, so it must never overlap another round — or a
#      `golden-render.sh` an operator is running by hand.
#   2. Render every backend with a renderer (--all --jobs 2: this box
#      wedges on IO when several builds compile at once, and a cron job that
#      competes with the worker fleet is a self-inflicted outage).
#   3. Render every backend with a renderer (--all --jobs 2 ...), all under ONE
#      round id: the round's own UTC stamp goes into every set_id, so the
#      fifteen rows of a night share a key instead of fifteen timestamps a
#      second apart.
#   4. Regenerate INDEX.tsv from the stamps (golden-index.sh — derived, never
#      appended), commit the sets and the index with a body that says per
#      backend what moved (renderer sha7, range, bytes, changed/unchanged, top
#      changed examples, "heartbeat" when the fingerprint did not move), and
#      tag the round `round/<utc>` so a revision has a readable name.
#   5. Push. The clone is owned by this script only; it never merges, never
#      force-pushes, and refuses to publish on top of local commits it did
#      not make (someone edited the record by hand → report, don't guess).
#      The rendered text IS the record, so it is tracked file-by-file like any
#      other source; each backend is one STABLE sets/<backend>/ overwritten in
#      place, so the commit is exactly the round's rendering change.
#
# Contract: it may fail (unlike the zig cache cleaner, a failure here has no
# caller to redden), but it must LEAVE NOTHING BEHIND: no uncommitted renders
# in the clone, no half-made commit, no lock.
#
# Options:
#   --dry-run           render, publish nothing, and restore the clone
#                       (INDEX.tsv and sets) afterwards
#   --backends a,b      restrict the round (default: all with a renderer)
#   --jobs N            render parallelism (default 2)
#   --limit N           first N examples per backend (a smoke round)
#   --install-cron      install the 03:14 crontab entry (idempotent)
#   --prune-superseded  also `git rm -r` the pre-stable per-round set dirs of
#                       every backend the round rendered (history keeps them;
#                       this only bounds the checkout). Off by default: it is a
#                       deletion in a published repo, never implied by a round.
#
# Environment:
#   SH2_GOLDEN_CLONE    the sh2examples clone (default ~/.cache/sh2examples)
#   SH2_GOLDEN_REMOTE   git remote to push to (default gh)
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=golden-lib.sh
. "$ROOT/harness/golden-lib.sh"
# cron gives a job almost no environment (this box's cron has no HOME or even
# PATH), so everything this script calls is pinned to an absolute path below.
export PATH="/usr/local/bin:/usr/bin:/bin:$PATH"
export HOME="${HOME:-/root}"          # git wants $HOME; cron may not set it
CLONE="${SH2_GOLDEN_CLONE:-$HOME/.cache/sh2examples}"
REMOTE="${SH2_GOLDEN_REMOTE:-gh}"
REPO="gmatht/sh2examples"
DRY=0; JOBS=2; BACKENDS=""; LIMIT=0; PRUNE=0
CRON_HOME="${HOME:-$(getent passwd "$(id -u)" | cut -d: -f6)}"
CRON_LINE="14 3 * * * HOME=$CRON_HOME $ROOT/harness/golden-nightly.sh >>$ROOT/loop-golden.log 2>&1"

say()  { printf '%s golden-nightly: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
fail() { printf '%s golden-nightly: FAILED: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*" >&2; exit 1; }

# Retire the per-round directories of the pre-stable layout for every backend
# that now has a stable set. History keeps their text (nothing is lost); this
# only stops the checkout growing by a corpus per night. Opt-in (--prune-
# superseded): it deletes files in a published repo.
# The stable dirs are the ones without a `-` in their name (sets/rust); a
# pre-stable round dir always has one (sets/<utc>-<sha7>-rust).
prune_superseded() {
  local s b d n=0
  for s in "$CLONE"/sets/*/; do
    b="$(basename "$s")"
    case "$b" in *-*) continue;; esac
    for d in "$CLONE"/sets/*-"$b"; do
      [ -d "$d" ] || continue
      git -C "$CLONE" rm -r -q -- "sets/$(basename "$d")" || fail "prune failed: sets/$(basename "$d")"
      ((n++))
    done
  done
  say "pruned $n superseded round director(ies) for backends with a stable set"
}

human_int() {   # 1234567 -> 1,234,567 (printf %'d needs a locale; don't rely on one)
  awk -v n="${1:-0}" 'BEGIN { s = sprintf("%d", n); o = ""
    while (length(s) > 3) { o = "," substr(s, length(s) - 2) o; s = substr(s, 1, length(s) - 3) }
    print s o }'
}

# What this round DID, as the commit body: one line per backend it wrote. Ten
# rounds a night can only be reviewed from `git log` if the log says which
# renderer, over how many commits, how much text moved and which examples — the
# subject line alone ("round <utc>, 8398 files") says nothing a timestamp does
# not. "heartbeat" means the render fingerprint equals the previous round's.
round_notes() {   # <round>
  local r="$1" d b sid sha base ncommits fp prevfp prevdir bytes ch un add rem moved range names more
  local tmpd; tmpd="$(mktemp -d)"
  printf 'Nightly render round `%s` (automated).\n\n' "$r"
  printf '%-10s %-34s %13s  %s\n' backend range bytes change
  for d in "$CLONE"/sets/*/; do
    [ -s "$d/STAMP.tsv" ] || continue
    sid="$(awk -F'\t' '$1 == "set_id" { print $2; exit }' "$d/STAMP.tsv")"
    case "$sid" in "$r"-*) ;; *) continue ;; esac
    b="$(basename "$d")"
    sha="$(awk -F'\t' '$1 == "sh2perl_sha" { print substr($2, 1, 7); exit }' "$d/STAMP.tsv")"
    base="$(awk -F'\t' '$1 == "sh2perl_base_sha" { print $2; exit }' "$d/STAMP.tsv")"
    ncommits="$(awk -F'\t' '$1 == "commits" { print $2; exit }' "$d/STAMP.tsv")"
    fp="$(awk -F'\t' '$1 == "render_fingerprint" { print $2; exit }' "$d/STAMP.tsv")"
    prevdir="$(gl_prev_set_dir "$CLONE" "$b")"
    : > "$tmpd/prev"
    [ -n "$prevdir" ] && git -C "$CLONE" show "HEAD:$prevdir/MANIFEST.tsv" > "$tmpd/prev" 2>/dev/null
    prevfp=""
    [ -n "$prevdir" ] && prevfp="$(git -C "$CLONE" show "HEAD:$prevdir/STAMP.tsv" 2>/dev/null \
      | awk -F'\t' '$1 == "render_fingerprint" { print $2; exit }')"
    bytes="$(gl_manifest_bytes "$d/MANIFEST.tsv")"
    IFS=$'\t' read -r ch un add rem < <(gl_manifest_delta "$tmpd/prev" "$d/MANIFEST.tsv")
    moved=$((ch + add + rem))
    range="$sha"
    case "${base:0:1}" in ''|-) ;; *) range="${base:0:7}..$sha" ;; esac
    case "${ncommits:--}" in ''|-) ;; *) range="$range ($ncommits commits)" ;; esac
    if [ -n "$fp" ] && [ "$fp" != "-" ] && [ "$fp" = "$prevfp" ]; then
      printf '%-10s %-34s %13s  heartbeat: renders unchanged\n' "$b" "$range" "$(human_int "$bytes")"
    else
      printf '%-10s %-34s %13s  %s changed / %s unchanged\n' "$b" "$range" \
        "$(human_int "$bytes")" "$(human_int "$moved")" "$(human_int "$un")"
      names="$(gl_manifest_changed_names "$tmpd/prev" "$d/MANIFEST.tsv" | head -5 | paste -sd, - | sed 's/,/, /g')"
      if [ -n "$names" ]; then
        more=""
        [ "$moved" -gt 5 ] && more=" (+$((moved - 5)) more)"
        printf '           changed: %s%s\n' "$names" "$more"
      fi
    fi
  done
  rm -rf "$tmpd"
  printf '\nOne committed set directory per backend (`sets/<backend>/`), overwritten\n'
  printf 'each round, so this commit IS the round rendering diff. Round identity is\n'
  printf '`STAMP.tsv` (set_id, sh2perl sha and the range it spans) plus the generated\n'
  printf '`INDEX.tsv`; past rounds: `git show <rev>:sets/rust/STAMP.tsv`.\n'
}

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY=1; shift;;
    --backends) BACKENDS="$2"; shift 2;;
    --jobs) JOBS="$2"; shift 2;;
    --limit) LIMIT="$2"; shift 2;;
    --prune-superseded) PRUNE=1; shift;;
    --install-cron)
      cur="$(crontab -l 2>/dev/null || true)"
      if printf '%s\n' "$cur" | command grep -qF "$(printf '%s' "$CRON_LINE" | awk '{print $6}')"; then
        say "cron entry already present"
      else
        { printf '%s\n' "$cur" | sed '/^$/d'; printf '%s\n' "$CRON_LINE"; } | crontab - \
          || fail "could not install crontab entry"
        say "installed cron entry: $CRON_LINE"
      fi
      crontab -l | command grep -F 'golden-nightly.sh'
      exit 0;;
    -h|--help) awk 'NR > 1 && /^[^#]/ { exit } NR > 1' "${BASH_SOURCE[0]}"; exit 0;;
    *) fail "unknown argument: $1";;
  esac
done

# ── 1. lock ──────────────────────────────────────────────────────────────
exec 9>"$ROOT/.golden-nightly.lock"
flock -n 9 || { say "another golden round is running (lock held) — skipping"; exit 0; }

# ── 2. refresh the clone ─────────────────────────────────────────────────
if [ ! -d "$CLONE/.git" ]; then
  mkdir -p "$(dirname "$CLONE")"
  say "cloning $REPO into $CLONE"
  git clone -q "git@github.com:$REPO.git" "$CLONE" || fail "clone failed"
  # A fresh clone names its only remote `origin`; rename it to the publish
  # remote unless that IS its name already (SH2_GOLDEN_REMOTE=origin).
  git -C "$CLONE" remote get-url "$REMOTE" >/dev/null 2>&1 \
    || git -C "$CLONE" remote rename origin "$REMOTE" || fail "could not name the remote $REMOTE"
fi
# accept whichever name the clone already uses (origin on a fresh clone, gh on
# the operator's copy) — the record is a single-remote repo, so whichever
# exists is the right one.
if ! git -C "$CLONE" remote get-url "$REMOTE" >/dev/null 2>&1; then
  git -C "$CLONE" remote get-url origin >/dev/null 2>&1 && REMOTE=origin
fi
git -C "$CLONE" fetch -q "$REMOTE" || fail "fetch from $REMOTE failed"
# Refuse only when HEAD has commits the remote lacks (hand edits in the clone).
# The opposite test — "is the remote contained in HEAD" — also rejects a clone
# that is merely BEHIND, which is the normal state after any commit lands from
# another machine, and would wedge every later round before the ff-only merge
# below could pull it.
if ! git -C "$CLONE" merge-base --is-ancestor HEAD "$REMOTE/main"; then
  fail "$CLONE has commits $REMOTE/main does not (or has diverged) — someone is editing the record by hand; not publishing over them"
fi
git -C "$CLONE" merge -q --ff-only "$REMOTE/main" || fail "could not fast-forward to $REMOTE/main"

# The round overwrites sets/<backend> in place, so the clone must be clean under
# sets/ and INDEX.tsv before it starts: the dry-run exit restores the tree with
# `git checkout -- sets`, which is only sound when the pre-round state WAS HEAD.
# (A hand edit here is out of contract anyway — step 4 refuses to publish over
# local commits; this is the same rule for uncommitted ones.)
dirty="$(git -C "$CLONE" status --porcelain -- sets INDEX.tsv)"
[ -z "$dirty" ] || fail "record clone has uncommitted changes under sets/ or INDEX.tsv — not rendering over them"

# ── 3. render ────────────────────────────────────────────────────────────
renders_before="$(git -C "$CLONE" ls-tree -r --name-only HEAD -- sets | wc -l)"
# One round id for the whole fleet: every set this run writes carries it, so
# "what did the box render on Dec 1" is one key (the tag round/<id>) instead
# of fifteen timestamps a second apart.
round="$(date -u +%Y%m%dT%H%M%SZ)"
set_args=(--jobs "$JOBS" --round "$round")
if [ -n "$BACKENDS" ]; then set_args+=(--backend "$BACKENDS"); else set_args+=(--all); fi
[ "$LIMIT" -gt 0 ] && set_args+=(--limit "$LIMIT")
say "rendering (${BACKENDS:-all backends}, jobs=$JOBS) into $CLONE/sets"
SH2_GOLDEN_REPO="$CLONE" "$ROOT/harness/golden-render.sh" "${set_args[@]}" >>"$CLONE/.nightly-render.log" 2>&1
rc=$?
tail -5 "$CLONE/.nightly-render.log" | sed 's/^/  | /'
[ $rc -eq 0 ] || fail "golden-render.sh exited $rc (see $CLONE/.nightly-render.log)"
rm -f "$CLONE/.nightly-render.log"
[ "$PRUNE" = 1 ] && prune_superseded

# ── 4. index + commit the round (sets + INDEX.tsv) ──────────────────────
# INDEX.tsv is regenerated from the stamps, never appended: this round's row is
# written with commit "-" (it is not committed yet) and the next regeneration
# replaces it with the real sha. The index and the set it describes therefore
# land in the same commit without the file ever claiming a sha it cannot know.
"$ROOT/harness/golden-index.sh" --root "$CLONE" >>"$CLONE/.nightly-index.log" 2>&1
rc=$?
tail -5 "$CLONE/.nightly-index.log" | sed 's/^/  | /'
rm -f "$CLONE/.nightly-index.log"
[ $rc -eq 0 ] || fail "golden-index.sh exited $rc"

# -A over `sets`: the round adds directories, and a pruned set is a deletion
# that must be recorded rather than left as an untracked difference.
git -C "$CLONE" add -A -- sets INDEX.tsv || fail "git add failed"
changed=0; nfiles=0; nsets=0; nsetw=backends
if ! git -C "$CLONE" diff --cached --quiet; then
  changed=1
  nfiles="$(git -C "$CLONE" diff --cached --name-only | wc -l)"
  nsets="$(git -C "$CLONE" diff --cached --name-only -- 'sets/*/STAMP.tsv' | wc -l)"
  [ "$nsets" = 1 ] && nsetw=backend
fi

# ── 5. what to say about it ─────────────────────────────────────────────
notes="$(mktemp)"
round_notes "$round" > "$notes"
if [ "$DRY" = 1 ]; then
  [ "$changed" = 1 ] && say "[dry-run] would commit $nfiles file(s) (sets + INDEX.tsv)"
elif [ "$changed" = 1 ]; then
  git -C "$CLONE" -c user.name="sh2examples nightly" \
    -c user.email="gmatht-nightly@users.noreply.github.com" \
    commit -q -m "sets: render round $round ($nfiles files, $nsets $nsetw)" \
             -m "$(cat "$notes")" || fail "commit failed"
  # One readable name for the whole fleet's round, so `--rev round/<utc>` names
  # a state instead of forcing HEAD~N arithmetic.
  git -C "$CLONE" tag "round/$round" 2>/dev/null || say "warning: could not tag round/$round"
else
  say "nothing changed — no commit"
fi
sed 's/^/  | /' "$notes"

if [ "$DRY" = 1 ]; then
  [ "$changed" = 1 ] && say "[dry-run] clone has a staged change (sets + INDEX.tsv)"
  # Back to HEAD (the guard above proved that IS the pre-round state): tracked
  # renders return to their committed bytes, and anything the round created — a
  # stable set dir a pre-stable clone lacked, a pruned-then-restored round dir —
  # is unstaged and removed. Then assert the tree, so a trial cannot leave a
  # row or a render for the next real round to commit.
  git -C "$CLONE" rev-parse -q --verify HEAD:INDEX.tsv >/dev/null 2>&1 || rm -f "$CLONE/INDEX.tsv"
  git -C "$CLONE" reset -q -- sets INDEX.tsv 2>/dev/null || true
  git -C "$CLONE" checkout -q -- sets INDEX.tsv 2>/dev/null || true
  git -C "$CLONE" clean -fdq -- sets 2>/dev/null || true
  left="$(git -C "$CLONE" status --porcelain -- sets INDEX.tsv)"
  [ -z "$left" ] || fail "dry run left the clone dirty: $left"
  rm -f "$notes"
  say "[dry-run] done — nothing published, record clone restored"
  exit 0
fi
rm -f "$notes"

if [ "$changed" = 1 ]; then
  git -C "$CLONE" push -q "$REMOTE" HEAD:main || fail "push failed"
  # The tag is a convenience, not the publication: if only it fails, the round
  # is still published and readable by sha — say so instead of failing.
  git -C "$CLONE" push -q "$REMOTE" "refs/tags/round/$round" 2>/dev/null \
    || say "warning: tag round/$round not pushed (the commit is published)"
fi
say "done (changed=$changed, renders before=$renders_before)"
