#!/bin/bash
# harness/golden-lib.sh — shared plumbing for the golden render record.
#
# A "set" is one backend's render of the corpus, stamped with the exact
# renderer identity that produced it (see render.json in golden-render.sh).
# Sets live in $SH2_GOLDEN_REPO/sets/; while the repo has no remote the
# default is the ignored .golden-inbox/ in the workspace.
#
# Everything here is read-only with respect to the corpus and the worktrees:
# it runs `git -C` queries and sha256sums, never a checkout, never a stash.
set -u


gl_die() { printf 'golden: %s\n' "$*" >&2; exit 2; }
gl_log() { printf 'golden: %s\n' "$*" >&2; }

# workspace root (the repo that carries the sh2perl gitlink)
gl_workspace() {
  local d
  for d in "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" "$PWD"; do
    if git -C "$d" rev-parse --git-dir >/dev/null 2>&1 && [ -e "$d/sh2perl/Cargo.toml" ]; then
      printf '%s\n' "$d"; return 0
    fi
  done
  return 1
}

# Map a backend name (or alias: rs=rust, pl=perl, py=python, js=estree) to
# its worktree directory name. Worktrees are backends/<lang> on branch
# backend/<lang>; the alias keeps "rs" (the CLI's --target) working.
gl_lang() {
  case "$1" in rs|rust) echo rust;; pl|perl) echo perl;; py|python) echo python;;
              js|estree) echo estree;; *) echo "$1";; esac
}

# worktree that owns a backend's renderer
gl_worktree() {   # <workspace> <backend>
  printf '%s/sh2perl/backends/%s\n' "$1" "$(gl_lang "$2")"
}

# The corpus a backend renders: its own worktree's examples/ (each worktree
# carries a per-branch snapshot) plus the workspace's frontend testdata.
gl_corpus_dir() {  # <workspace> <backend>
  local wt; wt="$(gl_worktree "$1" "$2")"
  if [ -d "$wt/examples" ]; then printf '%s\n' "$wt/examples"; else printf '%s/sh2perl/examples\n' "$1"; fi
}

# A backend's set directory is STABLE: sets/<backend>/, overwritten in place by
# every round, so the tree holds one render per backend and a round's commit is
# exactly its rendering diff. Identity lives in the set (STAMP.tsv) and in the
# record's INDEX.tsv row, both tracked, so `git log -p sets/rust/STAMP.tsv`
# still answers "which sh2perl made this render".
gl_setdir() {   # <record-root> <backend>
  printf '%s/sets/%s\n' "$1" "$(gl_lang "$2")"
}

# Round identity, used as INDEX.tsv's set_id and STAMP.tsv's first line:
# <utc-stamp>-<sha7>-<backend>. The stamp can be supplied so that one nightly
# round of fifteen backends shares ONE id instead of fifteen timestamps a
# second apart ("what did the box render on Dec 1" then has a key).
gl_round_id() {  # <backend> <sh2perl-sha7> [<utc-stamp>]
  printf '%s-%s-%s\n' "${3:-$(date -u +%Y%m%dT%H%M%SZ)}" "${2:-nosha}" "$(gl_lang "$1")"
}

# Renderer for a backend: the worktree's shir_render (what the gates use) when
# it exists, else the shared CLI. Echoes "<kind>\t<path>".
gl_renderer() {   # <workspace> <backend>
  local wt; wt="$(gl_worktree "$1" "$2")"
  if [ -x "$wt/target/debug/shir_render" ]; then
    printf 'shir_render\t%s\n' "$wt/target/debug/shir_render"; return 0
  fi
  local cli="$1/otranspilerl/target/debug/otranspilerl-cli"
  [ -x "$cli" ] || cli="$(command -v otranspilerl-cli 2>/dev/null)"
  [ -n "${cli:-}" ] && [ -x "$cli" ] && { printf 'cli\t%s\n' "$cli"; return 0; }
  return 1
}

# File extension of a backend's rendered artifact (informational only: the
# file name is <example>.<ext>, so a refactor's ext change is a visible diff).
gl_ext() {
  case "$1" in
    rs|rust) echo rs;; c) echo c;; go) echo go;; fish) echo fish;;
    perl|pl) echo pl;; py|python) echo py;; sh) echo sh;; zsh) echo zsh;;
    java) echo java;; zig) echo zig;; js|estree) echo json;;
    glsl|glslv) echo glsl;; lint) echo lint;; *) echo txt;;
  esac
}

# shir_render --target name for a backend
gl_target() {
  case "$1" in
    rust) echo rs;; python) echo py;; perl) echo pl;; estree|js) echo estree;;
    *) echo "$1";;
  esac
}

# Deterministic identity of a git worktree, one key=value per line. `dirty`
# counts TRACKED changes only: untracked scratch (pid files, caches) does not
# change what the compiler does, and counting it would mark every worktree
# dirty forever (the c worktree alone has 1300+ untracked entries).
gl_repo_identity() {  # <dir> <label>
  local d="$1" label="$2" sha branch ahead behind dirty base
  sha="$(git -C "$d" rev-parse HEAD 2>/dev/null || echo unknown)"
  branch="$(git -C "$d" branch --show-current 2>/dev/null || true)"
  [ -n "$branch" ] || branch="$(git -C "$d" rev-parse --abbrev-ref HEAD 2>/dev/null || echo detached)"
  if git -C "$d" rev-parse --verify -q main >/dev/null 2>&1; then
    base=main
  elif git -C "$d" rev-parse --verify -q origin/main >/dev/null 2>&1; then
    base=origin/main
  else
    base=""
  fi
  ahead=0; behind=0
  if [ -n "$base" ]; then
    ahead="$(git -C "$d" rev-list --count "$base..HEAD" 2>/dev/null || echo '?')"
    behind="$(git -C "$d" rev-list --count "HEAD..$base" 2>/dev/null || echo '?')"
  fi
  dirty="$(git -C "$d" status --porcelain --untracked-files=no 2>/dev/null | wc -l)"
  printf '%s_sha=%s\n' "$label" "$sha"
  printf '%s_branch=%s\n' "$label" "$branch"
  printf '%s_base=%s\n' "$label" "$base"
  printf '%s_ahead=%s\n' "$label" "$ahead"
  printf '%s_behind=%s\n' "$label" "$behind"
  printf '%s_dirty=%s\n' "$label" "$dirty"
}

gl_sha256_file() { sha256sum "$1" 2>/dev/null | awk '{print $1}'; }

# Deterministic hash of a corpus directory: relative name + content, sorted.
gl_corpus_sha() {   # <dir>
  ( cd "$1" && ls -1 -- *.sh 2>/dev/null | LC_ALL=C sort | while read -r f; do
      printf '%s  %s\n' "$(sha256sum "$f" | awk '{print $1}')" "$f"
    done ) | sha256sum | awk '{print $1}'
}

# Newest pre-stable round directory of a backend at a revision
# ("sets/<utc>-<sha7>-<backend>"). `ls-tree` does NOT expand wildcard
# pathspecs, so the directory is picked from the top level by name; the round
# ids sort chronologically.
gl_legacy_dir_at() {   # <record-root> <commit> <backend>
  local root="${1:-}" c="${2:-HEAD}" b
  b="$(gl_lang "$3")"
  [ -n "$root" ] && git -C "$root" rev-parse --git-dir >/dev/null 2>&1 || return 0
  git -C "$root" ls-tree --name-only "$c" -- sets/ 2>/dev/null \
    | sed 's#/$##' \
    | awk -F/ -v b="$b" 'NF == 2 && $2 ~ ("-" b "$")' \
    | LC_ALL=C sort | tail -1
}

# The previous round's set directory AS COMMITTED (HEAD), for a backend: the
# stable sets/<backend>/ when it exists, else the newest pre-stable round
# directory. The caller reads a field out of that copy; the working tree's
# version is already the new round by the time anything asks.
gl_prev_set_dir() {   # <record-root> <backend>
  local root="${1:-}" b
  b="$(gl_lang "$2")"
  [ -n "$root" ] && git -C "$root" rev-parse --git-dir >/dev/null 2>&1 || return 0
  if git -C "$root" cat-file -e "HEAD:sets/$b/STAMP.tsv" 2>/dev/null; then
    printf 'sets/%s\n' "$b"; return 0
  fi
  # Pre-stable rounds have render.json + MANIFEST.tsv but no STAMP.tsv, so the
  # key is the manifest (every set ever written has one).
  gl_legacy_dir_at "$root" HEAD "$b"
}

# One field of the previous round's STAMP.tsv. This is how a round learns the
# BASE of the range its diff spans: STAMP.tsv records only the tip sha, and the
# set is one path overwritten in place, so the previous sha exists only in git.
gl_prev_stamp_field() {   # <record-root> <backend> <key>
  local dir v
  dir="$(gl_prev_set_dir "${1:-}" "$2")"
  [ -n "$dir" ] || { printf '\n'; return 0; }
  v="$(git -C "$1" show "HEAD:$dir/STAMP.tsv" 2>/dev/null \
    | awk -F'\t' -v k="$3" '$1 == k { print $2; exit }')"
  [ -n "$v" ] && { printf '%s\n' "$v"; return 0; }
  # a pre-stable round only has render.json, which names the same identity
  case "$3" in
    sh2perl_sha) git -C "$1" show "HEAD:$dir/render.json" 2>/dev/null \
      | sed -n 's/^  "sh2perl_worktree_sha": "\([^"]*\)".*/\1/p' ;;
  esac
}

# Render fingerprint: one hash of WHAT the set renders — name, sha256 and
# status of every example. Two rounds with the same fingerprint are a
# heartbeat: the record advanced, the text did not. Status is in the hash
# because a refused and an errored example both carry sha "-", and only the
# status (with its sidecar message) tells them apart.
gl_manifest_fingerprint() {   # <manifest>
  [ -s "${1:-}" ] || { printf '%s\n' '-'; return 0; }
  awk -F'\t' '{ printf "%s\t%s\t%s\n", $1, $2, $4 }' "$1" | sha256sum | awk '{ print $1 }'
}

# Total rendered bytes (the size of one backend's whole render).
# Committer date of a record commit, in UTC. Round ids are UTC, and a
# local-time date column would file a 23:30Z round under the next day.
gl_commit_date() {   # <record-root> <commit>
  local ts
  ts="$(git -C "$1" show -s --format=%ct "$2" 2>/dev/null)"
  [ -n "$ts" ] && date -u -d "@$ts" +%F
}

gl_manifest_bytes() {   # <manifest>
  [ -s "${1:-}" ] || { printf '0\n'; return 0; }
  awk -F'\t' '{ s += $3 } END { printf "%d\n", s + 0 }' "$1"
}

# Compare two manifests example by example: same name with the same sha256 and
# status did not change. Prints "changed<TAB>unchanged<TAB>added<TAB>removed".
gl_manifest_delta() {   # <old-manifest> <new-manifest>
  local a="${1:-}" b="${2:-}"
  [ -f "$a" ] || a=/dev/null
  [ -f "$b" ] || b=/dev/null
  awk -F'\t' -v a="$a" '
    FILENAME == a { old[$1] = $2 "\t" $4; next }
    { new[$1] = 1
      if (!($1 in old)) added++
      else if (old[$1] != $2 "\t" $4) changed++
      else same++ }
    END { for (k in old) if (!(k in new)) removed++
          printf "%d\t%d\t%d\t%d\n", changed, same, added, removed }
  ' "$a" "$b"
}

# Names whose render (or status) differs between the two manifests, sorted.
gl_manifest_changed_names() {   # <old-manifest> <new-manifest>
  local a="${1:-}" b="${2:-}"
  [ -f "$a" ] || a=/dev/null
  [ -f "$b" ] || b=/dev/null
  awk -F'\t' -v a="$a" '
    FILENAME == a { old[$1] = $2 "\t" $4; next }
    { if (!($1 in old) || old[$1] != $2 "\t" $4) print $1 }
  ' "$a" "$b" | LC_ALL=C sort
}

# json-escape a string (paths, branch names)
gl_json_str() { printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'; }
