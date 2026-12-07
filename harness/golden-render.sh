#!/bin/bash
# harness/golden-render.sh — render the corpus for one backend into a stamped
# "set" in the golden record (the archive of what the transpiler emits).
#
# WHY: the behaviour gates compare program OUTPUT, so a lowering can change
# every render it touches and still pass. This keeps the rendered text, with
# the exact renderer identity that produced it, so a change is a reviewable
# diff and "which sh2perl made this render?" has an answer in the tree.
#
# Usage:
#   harness/golden-render.sh --backend rs            one backend
#   harness/golden-render.sh --all --jobs 4          every backend with a renderer
#   harness/golden-render.sh --backend c --limit 20  smoke run
#   harness/golden-render.sh --backend c --dry-run   render + stamp, stage nothing
#
# Options:
#   --backend L[,L...]  backend(s), default rs
#   --all               every sh2perl/backends/* with a renderer
#   --jobs N            parallel renders (default 1; sets are independent)
#   --limit N           first N examples only (smoke runs)
#   --round STAMP       use this UTC stamp (YYYYmmddTHHMMSSZ) in every set_id
#                       this run writes, so one nightly fleet shares ONE round
#                       id; golden-nightly.sh passes its own timestamp
#   --out DIR           override the set directory
#   --stamp-only        re-stamp an existing --out (it is required): render
#                       nothing, read the counts back from its MANIFEST.tsv,
#                       and record the range against the record's previous
#                       round (so an old set gains base/commits/fingerprint)
#   --dry-run           render into a temp dir and print the stamp, write
#                       nothing (cannot be combined with --out)
#   --force             overwrite an existing --out directory (a stable
#                       sets/<backend> is always overwritten: that is the round)
#   --no-inbox-init     do not create the git repo in .golden-inbox/
#
# The record root is $SH2_GOLDEN_REPO, else the ignored .golden-inbox/ in the
# workspace (so nothing lands in a tracked path until a real repo exists).
#
# Set layout (one directory per backend, OVERWRITTEN in place each round):
#   sets/<backend>/
#     STAMP.tsv        round id, sh2perl sha + the range it spans
#                      (sh2perl_base_sha, commits), corpus sha, counts, render
#                      fingerprint (key<TAB>value lines)
#     render.json      the full stamp: renderer identity, corpus identity, outcomes
#     MANIFEST.tsv     name<TAB>sha256<TAB>bytes<TAB>status
#     renders/<example>.<ext>        (status=rendered)
#     renders/<example>.<ext>.refused (status=refused; first diagnostic line)
#     renders/<example>.<ext>.error   (status=error; first stderr line)
#     patches/*.patch  (only when the worktree had tracked changes)
#
# Overwriting is the design, not a shortcut: the record's git history is the
# archive, and STAMP.tsv (rewritten and committed by every round) is what keeps
# an old render attributable once the tree has moved on. So `git diff` of a
# round is exactly that round's rendering change, and the checkout holds one
# render per backend instead of one per night. The previous text is one
# `git show <rev>:sets/<backend>/renders/<example>.<ext>` away, and
# golden-diff.sh --rev compares against it directly.
#
# Determinism: every render is done TWICE into two temp dirs and compared;
# a mismatch marks the set unstable=1 and the differing files are listed in
# determinism.diff. An unstable set is still written (it is evidence) but must
# not be blessed. Re-rendering with an unchanged binary must leave the record's
# tree clean — a render that churns without a code change is a determinism bug.
set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=golden-lib.sh
. "$HERE/golden-lib.sh"

WS="$(gl_workspace)" || gl_die "cannot find the workspace (a repo with sh2perl/Cargo.toml)"
# The renderers locate the workspace by walking UP from their cwd until they
# find `sh2perl/frontends`, so a run started anywhere else renders nothing and
# reports `cannot locate the workspace root` — measured: identical command from
# /home/john exits 1, from the workspace exits 0. cron starts its jobs in
# $HOME, so the nightly round would record a whole set of refusals; pin the
# root the script already knows instead of depending on the caller's cwd.
export OTRANSPILER_ROOT="${OTRANSPILER_ROOT:-$WS}"

# defaults (also read by the record-root block on the main path)
BACKENDS=(); JOBS=1; LIMIT=0; OUT=""; DRY=0; FORCE=0; STAMP_ONLY=0; INIT_INBOX=1
ROUND_STAMP=""

INBOX="$WS/.golden-inbox"
ROOT="${SH2_GOLDEN_REPO:-$INBOX}"

# tracked-change patch of a worktree (a worker's WIP is the normal case; the
# stamp must be enough to reproduce the render after the worktree moves on)
save_patch() {   # <worktree> <dest-dir>
  local wt="$1" dest="$2" n
  mkdir -p "$dest"
  n="$(git -C "$wt" status --porcelain --untracked-files=no | wc -l)"
  [ "$n" -gt 0 ] || return 0
  git -C "$wt" diff HEAD --binary > "$dest/tracked.patch" 2>/dev/null || true
  gl_log "saved tracked.patch ($n files) from $(basename "$wt")"
}

render_one() {   # <kind> <renderer> <target> <example> <destdir>  -> prints status
  local kind="$1" bin="$2" target="$3" ex="$4" dest="$5"
  local base ext out err rc first
  base="$(basename "$ex" .sh)"; ext="$(gl_ext "$(gl_lang "$target")")"
  out="$dest/$base.$ext"; err="$dest/.$base.err"
  if [ "$kind" = shir_render ]; then
    # shir_render consumes A1 shIR JSON: produce it with the shared CLI.
    local shir="$dest/.$base.shir.json"
    if ! "$CLI" "$ex" --shir >"$shir" 2>"$err"; then
      first="$(head -1 "$err")"; printf '%s\trefused\t%s\n' "$base" "$first" > "$dest/.$base.res"
      rm -f "$shir"; return 0
    fi
    if ! "$bin" --target="$target" <"$shir" >"$out" 2>"$err"; then
      first="$(head -1 "$err")"; printf '%s\terror\t%s\n' "$base" "$first" > "$dest/.$base.res"
      rm -f "$out" "$shir"; return 0
    fi
    rm -f "$shir"
  else
    if ! "$bin" "$ex" --target "$target" >"$out" 2>"$err"; then
      first="$(head -1 "$err")"; printf '%s\trefused\t%s\n' "$base" "$first" > "$dest/.$base.res"
      rm -f "$out"; return 0
    fi
  fi
  [ -s "$out" ] || { first="$(head -1 "$err")"; printf '%s\terror\t%s\n' "$base" "empty render: $first" > "$dest/.$base.res"; return 0; }
  first=""; printf '%s\trendered\t\n' "$base" > "$dest/.$base.res"
  rm -f "$err"
}

# Render one backend into <setdir>/renders. Echoes a one-line summary.
do_backend() {   # <backend> <setdir> <corpusdir>
  local b="$1" setdir="$2" corpus="$3"
  local kind bin target ext dest="$setdir/renders"
  IFS=$'\t' read -r kind bin < <(gl_renderer "$WS" "$b") || gl_die "no renderer for backend $b"
  target="$(gl_target "$b")"; ext="$(gl_ext "$b")"
  mkdir -p "$dest"
  local -a files=(); while IFS= read -r f; do files+=("$f"); done < <(ls -1 -- "$corpus"/*.sh 2>/dev/null | LC_ALL=C sort)
  [ "$LIMIT" -gt 0 ] && files=("${files[@]:0:$LIMIT}")
  # Per-file rendering happens in a fresh `bash` that sources this script with
  # GL_SOURCE_ONLY=1 (it then stops right before option parsing) — one
  # definition of render_one, no second script to keep in sync.
  printf '%s\n' "${files[@]}" | xargs -r -P "$JOBS" -I{} \
    bash -c 'GL_SOURCE_ONLY=1 . "$0"; render_one "$1" "$2" "$3" "$4" "$5"' \
      "$HERE/golden-render.sh" "$kind" "$bin" "$target" "{}" "$dest"

  # MANIFEST + summary
  local rendered=0 refused=0 error=0 oversize=0 tsv="$setdir/MANIFEST.tsv"
  : > "$tsv"
  for res in "$dest"/.*.res; do
    [ -e "$res" ] || continue
    local name status msg file size sha
    IFS=$'\t' read -r name status msg < "$res"
    file="$dest/$name.$ext"
    if [ "$status" = rendered ]; then
      size="$(stat -c %s "$file")"; sha="$(gl_sha256_file "$file")"
      if [ "$size" -gt 1048576 ]; then
        status=oversize; mv -f "$file" "$file.oversize"; file="$file.oversize"
      fi
    else
      # keep the evidence beside the manifest: refused/error sets are facts
      printf '%s\n' "$msg" > "$dest/$name.$ext.${status}"
      sha=""; size=0
    fi
    case "$status" in rendered) ((rendered++));; oversize) ((oversize++));; refused) ((refused++));; error) ((error++));; esac
    printf '%s\t%s\t%s\t%s\n' "$name" "${sha:--}" "$size" "$status" >> "$tsv"
  done
  rm -f "$dest"/.*.res "$dest"/.*.err
  LC_ALL=C sort -o "$tsv" "$tsv"
  printf '%s\t%s\t%s\t%s\t%s\n' "$b" "$rendered" "$refused" "$error" "$oversize"
}

# The simple in-set record of WHAT this round was: one `key<TAB>value` per
# line, so `awk -F'\t' '$1=="sh2perl_sha"'` answers without a JSON parser and
# `git log -p sets/rust/STAMP.tsv` is the round history of the stable set.
# Only identity that is not already readable off another line: the directory is
# named after `backend`, the sha7 is inside `set_id`, and the machine-specific
# paths stay in render.json, so none of them is repeated here.
#
# `sh2perl_base_sha` + `commits` are the RANGE the round's diff spans. The set
# is one path overwritten in place, so the tree only ever shows the tip sha,
# and "439 renders changed" is unattributable without knowing whether that was
# one lowering or three rounds' worth of commits. The base is the previous
# round's sh2perl_sha, read from the record's committed copy of the set.
# `render_fingerprint` hashes the rendered text, so a round whose fingerprint
# equals the previous round's is a heartbeat: the record moved, the output did
# not (golden-index.sh and the nightly's commit body both say so).
write_stamp_tsv() {   # <backend> <setdir> <kind> <sha> <bin-sha> <corpus-sha> <counts> <unstable> <round-id> <base-sha> <commits> <fingerprint>
  local b="$1" setdir="$2" kind="$3" sha="$4" bin_sha="$5" corpus_sha="$6" counts="$7" unstable="$8" rid="$9"
  local base="${10:-}" ncommits="${11:-}" fp="${12:-}" r f e o
  IFS=$'\t' read -r _ r f e o <<< "$counts"
  {
    printf 'set_id\t%s\n' "$rid"
    printf 'backend\t%s\n' "$(gl_lang "$b")"
    printf 'sh2perl_sha\t%s\n' "$sha"
    printf 'sh2perl_base_sha\t%s\n' "${base:--}"
    printf 'commits\t%s\n' "${ncommits:--}"
    printf 'renderer_kind\t%s\n' "$kind"
    printf 'renderer_sha256\t%s\n' "$bin_sha"
    printf 'corpus_sha256\t%s\n' "$corpus_sha"
    printf 'rendered\t%s\n' "${r:--}"
    printf 'refused\t%s\n' "${f:--}"
    printf 'error\t%s\n' "${e:--}"
    printf 'oversize\t%s\n' "${o:--}"
    printf 'unstable\t%s\n' "$unstable"
    printf 'render_fingerprint\t%s\n' "${fp:--}"
    printf 'created_utc\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  } > "$setdir/STAMP.tsv"
}

write_stamp() {   # <backend> <setdir> <corpus> <kind> <bin> <bin-sha> <corpus-sha> <counts> <unstable>
  local b="$1" setdir="$2" corpus="$3" kind="$4" bin="$5" bsha="$6" corpus_sha="$7" counts="$8" unstable="$9"
  local target bmtime
  target="$(gl_target "$b")"; bmtime="$(stat -c %y "$bin" 2>/dev/null | cut -d. -f1)"
  {
    printf '{\n'
    printf '  "schema": "sh2golden/1",\n'
    printf '  "backend": "%s",\n' "$(gl_json_str "$b")"
    printf '  "target": "%s",\n' "$(gl_json_str "$target")"
    printf '  "renderer": {"kind": "%s", "path": "%s", "sha256": "%s", "mtime": "%s"},\n' \
      "$kind" "$(gl_json_str "$bin")" "$bsha" "$(gl_json_str "$bmtime")"
    printf '  "workspace": {"path": "%s"},\n' "$(gl_json_str "$WS")"
    gl_repo_identity "$WS" workspace | while IFS='=' read -r k v; do printf '  "%s": "%s",\n' "$k" "$(gl_json_str "$v")"; done
    gl_repo_identity "$(gl_worktree "$WS" "$b")" sh2perl_worktree | while IFS='=' read -r k v; do printf '  "%s": "%s",\n' "$k" "$(gl_json_str "$v")"; done
    printf '  "corpus": {"dir": "%s", "glob": "*.sh", "sha256": "%s", "tree": "%s"},\n' \
      "$(gl_json_str "$corpus")" "$corpus_sha" \
      "$(git -C "$(dirname "$corpus")" rev-parse "HEAD:examples" 2>/dev/null || echo unknown)"
    printf '  "counts": {%s},\n' "$(printf '%s' "$counts" | awk -F'\t' '{printf "\"rendered\": %s, \"refused\": %s, \"error\": %s, \"oversize\": %s", $2,$3,$4,$5}')"
    printf '  "unstable": %s,\n' "$unstable"
    printf '  "created_utc": "%s",\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf '  "host": "%s"\n' "$(gl_json_str "$(hostname)")"
    printf '}\n'
  } > "$setdir/render.json"
}
CLI="$WS/otranspilerl/target/debug/otranspilerl-cli"
[ -x "$CLI" ] || CLI="$(command -v otranspilerl-cli 2>/dev/null || true)"

# Sourced by render-one.sh (worker for one file): every function below is
# defined and then this script stops — nothing is parsed, nothing is written.
# (The guard must sit AFTER the definitions and BEFORE the main loop: an
# early return leaves render_one undefined, which is exactly the bug that made
# xargs report "unknown argument" instead of rendering.)
if [ "${GL_SOURCE_ONLY:-0}" = 1 ]; then
  return 0 2>/dev/null || exit 0
fi

while [ $# -gt 0 ]; do
  case "$1" in
    --backend) BACKENDS+=(${2//,/ }); shift 2;;
    --backend=*) BACKENDS+=(${1#*=}); shift;;
    --all) mapfile -t BACKENDS < <(for d in "$WS"/sh2perl/backends/*/; do
              b="$(basename "$d")"; case "$b" in --*) continue;; esac
              gl_renderer "$WS" "$b" >/dev/null 2>&1 && echo "$b"; done); shift;;
    --round) ROUND_STAMP="$2"; shift 2;;
    --round=*) ROUND_STAMP="${1#*=}"; shift;;
    --jobs) JOBS="$2"; shift 2;;
    --limit) LIMIT="$2"; shift 2;;
    --out) OUT="$2"; shift 2;;
    --stamp-only) STAMP_ONLY=1; shift;;
    --dry-run) DRY=1; shift;;
    --force) FORCE=1; shift;;
    --no-inbox-init) INIT_INBOX=0; shift;;
    -h|--help) awk 'NR > 1 && /^[^#]/ { exit } NR > 1' "${BASH_SOURCE[0]}"; exit 0;;
    *) gl_die "unknown argument: $1";;
  esac
done
if [ -n "$ROUND_STAMP" ]; then
  case "$ROUND_STAMP" in
    [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]T[0-9][0-9][0-9][0-9][0-9][0-9]Z) ;;
    *) gl_die "--round wants a UTC stamp like 20261201T142327Z (got: $ROUND_STAMP)";;
  esac
fi
[ ${#BACKENDS[@]} -gt 0 ] || BACKENDS=(rs)
# --stamp-only re-stamps a render that already exists; the stable sets/<backend>
# belongs to a render round, so the mode only ever targets an explicit --out.
[ "$STAMP_ONLY" = 1 ] && [ -z "$OUT" ] && gl_die "--stamp-only needs --out (the stable sets/<backend> belongs to a render round)"
# --dry-run deletes its own temp dir at the end; pointing it at --out would
# delete the caller's directory instead.
[ "$DRY" = 1 ] && [ -n "$OUT" ] && gl_die "--dry-run cannot be combined with --out"

# ── record root ──────────────────────────────────────────────────────────
# After option parsing, so the flags mean what they say: --dry-run writes
# nothing at all, not even the inbox repo.
if [ "$DRY" = 0 ] && [ "$ROOT" = "$INBOX" ] && [ "$INIT_INBOX" = 1 ] && [ ! -d "$INBOX/.git" ]; then
  mkdir -p "$INBOX"
  git -C "$INBOX" init -q -b main .
  printf '# golden render record (machine state; see harness/golden-render.sh)\n' > "$INBOX/.gitignore"
  gl_log "initialised record repo at $INBOX"
fi

for b in "${BACKENDS[@]}"; do
  corpus="$(gl_corpus_dir "$WS" "$b")"
  [ -d "$corpus" ] || gl_die "no corpus for $b ($corpus)"
  IFS=$'\t' read -r kind bin < <(gl_renderer "$WS" "$b") || gl_die "no renderer for $b"
  [ "$kind" = shir_render ] && [ -z "${CLI:-}" ] && gl_die "shir_render needs the CLI for --shir (not built)"
  # One identity, three views: STAMP.tsv, render.json and the INDEX.tsv row all
  # name the same round, so every sha is computed here once.
  sha="$(git -C "$(gl_worktree "$WS" "$b")" rev-parse HEAD 2>/dev/null || echo unknown)"
  sha7="${sha:0:7}"; [ -n "$sha7" ] || sha7=nosha
  bin_sha="$(gl_sha256_file "$bin")"
  corpus_sha="$(gl_corpus_sha "$corpus")"
  round_id="$(gl_round_id "$b" "$sha7" "$ROUND_STAMP")"
  # The RANGE this round's diff spans. Reads git HEAD, so it is taken before
  # anything can rewrite the set (rendering does not touch the record either
  # way, but the base is "what was published", not "what is on disk").
  base_sha="-"; ncommits="-"
  # --stamp-only re-stamps a set that IS (usually) the record's own, so it wants
  # the range too; any other --out target is not the stable set and gets "-".
  if [ "$DRY" = 0 ] && { [ -z "$OUT" ] || [ "$STAMP_ONLY" = 1 ]; }; then
    base_sha="$(gl_prev_stamp_field "$ROOT" "$b" sh2perl_sha)"
    if [ -n "$base_sha" ]; then
      if [ "$base_sha" = "$sha" ]; then
        ncommits=0
      else
        ncommits="$(git -C "$(gl_worktree "$WS" "$b")" rev-list --count "$base_sha..$sha" 2>/dev/null || echo '?')"
      fi
    else
      base_sha="-"
    fi
  fi

  if [ -n "$OUT" ]; then
    setdir="$OUT"
  elif [ "$DRY" = 1 ]; then
    setdir="$(mktemp -d)"
  else
    setdir="$(gl_setdir "$ROOT" "$b")"
  fi
  # The stable set dir is overwritten in place: the previous render lives in git
  # history and STAMP.tsv's history says which round produced it. An explicit
  # --out target keeps the old guard, because there the caller owns the dir.
  # --stamp-only is the one mode that must keep what is already there.
  if [ "$STAMP_ONLY" = 0 ] && [ -n "$(ls -A "$setdir" 2>/dev/null)" ]; then
    [ -z "$OUT" ] || [ "$FORCE" = 1 ] || gl_die "set exists: $setdir (use --force)"
    find "$setdir" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
  fi
  [ "$STAMP_ONLY" = 1 ] && [ ! -s "$setdir/MANIFEST.tsv" ] \
    && gl_die "--stamp-only needs an existing set (MANIFEST.tsv) at $setdir"
  mkdir -p "$setdir/renders"

  if [ "$STAMP_ONLY" = 0 ]; then
    # pass 1
    gl_log "$b: rendering $(ls -1 -- "$corpus"/*.sh | wc -l) examples from $corpus via $kind"
    counts="$(do_backend "$b" "$setdir" "$corpus")"
    # determinism pass: same render, fresh dir, compare
    chk="$(mktemp -d)"; mkdir -p "$chk/renders"
    do_backend "$b" "$chk" "$corpus" >/dev/null
    if diff -rq "$setdir/renders" "$chk/renders" >"$chk/diff" 2>&1; then
      unstable=0
    else
      unstable=1
      gl_log "$b: NONDETERMINISTIC render — $(wc -l < "$chk/diff") differences; set marked unstable"
      head -5 "$chk/diff" >&2
      cp -f "$chk/diff" "$setdir/determinism.diff"
    fi
    rm -rf "$chk"
    save_patch "$(gl_worktree "$WS" "$b")" "$setdir/patches"
  else
    # A re-stamp is not a render: the set's own manifest is the only count.
    counts="$(awk -F'\t' '{c[$4]++} END {printf "-\t%d\t%d\t%d\t%d\n", c["rendered"], c["refused"], c["error"], c["oversize"]}' "$setdir/MANIFEST.tsv")"
    unstable=0
  fi

  # One hash of the rendered text: equal to the previous round's means this
  # round is a heartbeat, which the index and the commit body can state.
  fingerprint="$(gl_manifest_fingerprint "$setdir/MANIFEST.tsv")"
  write_stamp "$b" "$setdir" "$corpus" "$kind" "$bin" "$bin_sha" "$corpus_sha" "$counts" "$unstable"
  write_stamp_tsv "$b" "$setdir" "$kind" "$sha" "$bin_sha" "$corpus_sha" "$counts" "$unstable" \
    "$round_id" "$base_sha" "$ncommits" "$fingerprint"
  # INDEX.tsv is DERIVED, not appended: `golden-index.sh` regenerates it from
  # every round's STAMP.tsv + MANIFEST.tsv (history for committed rounds, the
  # working tree for one still in flight), so a row cannot drift from the
  # stamp it describes and a hand render does not get to invent one.
  gl_log "$b: $(printf '%s' "$counts" | awk -F'\t' '{printf "rendered=%s refused=%s error=%s oversize=%s", $2,$3,$4,$5}')"
  if [ "$DRY" = 1 ]; then
    echo "--- $setdir/render.json"; cat "$setdir/render.json"; rm -rf "$setdir"
  else
    echo "$setdir"
  fi
done
