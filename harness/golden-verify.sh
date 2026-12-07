#!/bin/bash
# harness/golden-verify.sh — prove a recorded set is what it claims, without
# re-rendering. The only record check that runs without a transpiler.
#
# WHY: the record is a claim until something checks it. MANIFEST.tsv says each
# render has a sha256 and a size, STAMP.tsv says which round and which corpus
# produced it, INDEX.tsv says a row exists for that round — and a round
# overwrites a stable set IN PLACE, writing those files in sequence, so a round
# killed halfway leaves a set that looks plausible and is not. (The same class
# of bug made `golden-render.sh --stamp-only --out <dir>` wipe the directory it
# was meant to re-stamp; a verifier is the general form of that catch.)
#
# Checks, per set:
#   1. every MANIFEST row: the render file exists, its sha256 and size match,
#      and a refused/error row has its non-empty sidecar message;
#   2. nothing in renders/ is unlisted (an orphan file is a half-written round);
#   3. STAMP's counts agree with the MANIFEST tally, and its set_id names the
#      backend it sits in;
#   4. STAMP's render_fingerprint matches the manifest it was made from;
#   5. STAMP's corpus_sha256 matches the corpus on disk — skipped when the
#      corpus is not on this machine, a warning when it has moved on since (a
#      mismatch is only a bug on the machine that just rendered);
#   6. INDEX.tsv has a row with that set_id and the same sha/corpus/counts
#      (and bytes, when the row has the column).
#
# Usage:
#   harness/golden-verify.sh                 every stable set in the record
#   harness/golden-verify.sh rust c          named backends
#   harness/golden-verify.sh --set DIR       one set directory
#   harness/golden-verify.sh --strict        a warning is a failure too
#   harness/golden-verify.sh --root DIR      a specific record clone
#
# Exit: 0 all checks pass (warnings allowed), 1 any FAIL, 2 usage/error.
# Read-only: it never writes the record.
set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=golden-lib.sh
. "$HERE/golden-lib.sh"

ROOT="${SH2_GOLDEN_REPO:-}"
STRICT=0; MAXREPORT=5
SETS=(); WANT=()
while [ $# -gt 0 ]; do
  case "$1" in
    --root) ROOT="${2:-}"; shift 2;;
    --strict) STRICT=1; shift;;
    --set) SETS+=("${2:-}"); shift 2;;
    --max-report) MAXREPORT="${2:-5}"; shift 2;;
    -h|--help) awk 'NR > 1 && /^[^#]/ { exit } NR > 1' "${BASH_SOURCE[0]}"; exit 0;;
    -*) gl_die "unknown argument: $1";;
    *) WANT+=("$1"); shift;;
  esac
done
if [ -z "$ROOT" ]; then
  ws="$(gl_workspace)" || gl_die "cannot find the workspace (pass --root)"
  ROOT="$ws/.golden-inbox"
fi
IDX="$ROOT/INDEX.tsv"

FAILS=0; WARNS=0; NSETS=0; CUR=""
FAIL() { printf 'FAIL %-10s %s\n' "$CUR" "$*"; FAILS=$((FAILS + 1)); }
WARN() { printf 'WARN %-10s %s\n' "$CUR" "$*"; WARNS=$((WARNS + 1)); }

declare -A IDX_COL IDX_ROW
load_index() {
  [ -s "$IDX" ] || return 0
  local i=0 k line
  while IFS= read -r k; do i=$((i + 1)); IDX_COL[$k]=$i; done \
    < <(head -1 "$IDX" | tr '\t' '\n')
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    IDX_ROW[${line%%$'\t'*}]="$line"
  done < <(tail -n +2 "$IDX")
}
idx_field() {   # <row> <column name>
  local c="${IDX_COL[$2]:-}"
  [ -n "$c" ] || { printf ''; return 0; }
  printf '%s\n' "$1" | cut -f "$c"
}
stamp_field() {   # <setdir> <key>
  awk -F'\t' -v k="$2" '$1 == k { print $2; exit }' "$1/STAMP.tsv" 2>/dev/null
}

verify_set() {
  local sd="$1"
  local b ext sid sha corpus unstable fp
  local name msha msize status f got got_size
  local rendered=0 refused=0 error=0 oversize=0 bytes=0 bad=0 orphans=0
  declare -A expect=()

  CUR="$(basename "$sd")"
  b="$(stamp_field "$sd" backend)"; [ -n "$b" ] || b="$CUR"
  ext="$(gl_ext "$(gl_lang "$b")")"

  # A set with no stamp/manifest/renders is the state a killed round leaves.
  if [ ! -s "$sd/STAMP.tsv" ]; then FAIL "no STAMP.tsv — a round killed before it wrote one"; return; fi
  if [ ! -s "$sd/MANIFEST.tsv" ]; then FAIL "no MANIFEST.tsv — the render did not finish"; return; fi
  if [ ! -d "$sd/renders" ]; then FAIL "no renders/ directory"; return; fi

  sid="$(stamp_field "$sd" set_id)"
  sha="$(stamp_field "$sd" sh2perl_sha)"
  corpus="$(stamp_field "$sd" corpus_sha256)"
  unstable="$(stamp_field "$sd" unstable)"
  fp="$(stamp_field "$sd" render_fingerprint)"

  # 3a. the round id must name the backend it is filed under
  case "$sid" in
    [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]T[0-9][0-9][0-9][0-9][0-9][0-9]Z-*-"$b") ;;
    '') FAIL "STAMP.tsv has no set_id" ;;
    *) FAIL "set_id '$sid' is not <utc>-<sha7>-$b" ;;
  esac

  # 1 + 2. the manifest is the claim; renders/ is what is actually there
  while IFS=$'\t' read -r name msha msize status; do
    [ -n "$name" ] || continue
    case "$status" in
      rendered) f="$sd/renders/$name.$ext"; expect["$name.$ext"]=1; rendered=$((rendered + 1)) ;;
      oversize) f="$sd/renders/$name.$ext.oversize"; expect["$name.$ext.oversize"]=1; oversize=$((oversize + 1)) ;;
      refused)  f="$sd/renders/$name.$ext.refused";  expect["$name.$ext.refused"]=1;  refused=$((refused + 1)) ;;
      error)    f="$sd/renders/$name.$ext.error";    expect["$name.$ext.error"]=1;    error=$((error + 1)) ;;
      *) FAIL "unknown status '$status' for $name"; continue ;;
    esac
    bytes=$((bytes + ${msize%%[!0-9]*}))
    if [ "$status" = rendered ] || [ "$status" = oversize ]; then
      if [ ! -e "$f" ]; then
        bad=$((bad + 1)); [ "$bad" -le "$MAXREPORT" ] && FAIL "missing render renders/$(basename "$f")"
        continue
      fi
      if [ -n "$msha" ] && [ "$msha" != "-" ]; then
        got="$(gl_sha256_file "$f")"
        if [ "$got" != "$msha" ]; then
          bad=$((bad + 1)); [ "$bad" -le "$MAXREPORT" ] && FAIL "sha256 mismatch: renders/$(basename "$f")"
        fi
      fi
      got_size="$(stat -c %s "$f")"
      if [ "$got_size" != "$msize" ]; then
        bad=$((bad + 1)); [ "$bad" -le "$MAXREPORT" ] && FAIL "size mismatch: renders/$(basename "$f") ($got_size != $msize)"
      fi
    else
      if [ ! -s "$f" ]; then
        bad=$((bad + 1)); [ "$bad" -le "$MAXREPORT" ] && FAIL "missing/empty sidecar renders/$(basename "$f")"
      fi
    fi
  done < "$sd/MANIFEST.tsv"
  [ "$bad" -gt "$MAXREPORT" ] && FAIL "$((bad - MAXREPORT)) more file(s) did not match MANIFEST.tsv"

  # anything in renders/ the manifest does not name is a half-written round
  for f in "$sd"/renders/* "$sd"/renders/.[!.]*; do
    [ -e "$f" ] || continue
    [ -n "${expect[${f##*/}]:-}" ] && continue
    orphans=$((orphans + 1))
    [ "$orphans" -le "$MAXREPORT" ] && FAIL "unlisted file renders/${f##*/} (half-written round?)"
  done
  [ "$orphans" -gt "$MAXREPORT" ] && FAIL "$((orphans - MAXREPORT)) more unlisted file(s) in renders/"

  # 3b. the stamp's counts are the manifest's tally
  cmp_count() {   # <key> <got>
    local want; want="$(stamp_field "$sd" "$1")"
    [ "$want" = "-" ] && return 0
    [ "$want" = "$2" ] || FAIL "STAMP $1=$want but MANIFEST has $2"
  }
  cmp_count rendered "$rendered"; cmp_count refused "$refused"
  cmp_count error "$error"; cmp_count oversize "$oversize"

  # 4. the fingerprint must still describe this manifest
  if [ -n "$fp" ] && [ "$fp" != "-" ]; then
    got="$(gl_manifest_fingerprint "$sd/MANIFEST.tsv")"
    [ "$got" = "$fp" ] || FAIL "render_fingerprint does not match MANIFEST.tsv (edited after stamping?)"
  fi

  # a stamp-only re-render can leave the two disagreeing; report, don't fail
  if [ "$unstable" = 1 ] && [ ! -e "$sd/determinism.diff" ]; then
    WARN "unstable=1 but no determinism.diff"
  elif [ "$unstable" != 1 ] && [ -e "$sd/determinism.diff" ]; then
    WARN "determinism.diff present but unstable=$unstable (re-stamped?)"
  fi

  # 5. the corpus the round names, when this machine still has it
  local cdir
  cdir="$(sed -n 's/.*"corpus": {"dir": "\([^"]*\)".*/\1/p' "$sd/render.json" 2>/dev/null | head -1)"
  if [ -n "$cdir" ] && [ -d "$cdir" ]; then
    got="$(gl_corpus_sha "$cdir")"
    if [ "$got" != "$corpus" ]; then
      if [ "$STRICT" = 1 ]; then
        FAIL "corpus_sha256 mismatch — $cdir has changed since this round (renders are not reproducible from it)"
      else
        WARN "corpus_sha256 mismatch — $cdir has changed since this round"
      fi
    fi
  else
    WARN "corpus not on this machine (${cdir:--}) — corpus_sha256 not re-checked"
  fi

  # 6. the index row must agree with the stamp
  if [ ! -s "$IDX" ]; then
    WARN "no INDEX.tsv to check against (run golden-index.sh)"
  else
    local row
    row="${IDX_ROW[$sid]:-}"
    if [ -z "$row" ]; then
      FAIL "no INDEX.tsv row for set_id $sid (run golden-index.sh)"
    else
      [ "$(idx_field "$row" sh2perl_sha)" = "$sha" ] || FAIL "INDEX sh2perl_sha disagrees with STAMP.tsv"
      [ "$(idx_field "$row" corpus_sha)" = "$corpus" ] || FAIL "INDEX corpus_sha disagrees with STAMP.tsv"
      local counts
      counts="$(printf 'r%s/f%s/e%s/o%s' "$rendered" "$refused" "$error" "$oversize")"
      [ "$(idx_field "$row" counts)" = "$counts" ] || FAIL "INDEX counts disagree with STAMP.tsv"
      if [ -n "${IDX_COL[bytes]:-}" ] && [ "$(idx_field "$row" bytes)" != "$bytes" ]; then
        FAIL "INDEX bytes disagree with MANIFEST.tsv (re-rendered without regenerating the index?)"
      fi
    fi
  fi
}

load_index

if [ ${#SETS[@]} -gt 0 ]; then
  for sd in "${SETS[@]}"; do
    [ -d "$sd" ] || gl_die "no such set directory: $sd"
    NSETS=$((NSETS + 1)); verify_set "$sd"
  done
elif [ ${#WANT[@]} -gt 0 ]; then
  for b in "${WANT[@]}"; do
    sd="$(gl_setdir "$ROOT" "$b")"
    [ -d "$sd" ] || { CUR="$b"; FAIL "no set at $sd"; continue; }
    NSETS=$((NSETS + 1)); verify_set "$sd"
  done
else
  for sd in "$ROOT"/sets/*/; do
    [ -d "$sd" ] || continue
    case "$(basename "$sd")" in *-*) continue;; esac   # pre-stable round dirs
    NSETS=$((NSETS + 1)); verify_set "$sd"
  done
fi

[ "$NSETS" -gt 0 ] || gl_die "no sets found under $ROOT/sets (render a round first)"
printf 'golden-verify: %d set(s), %d FAIL, %d WARN\n' "$NSETS" "$FAILS" "$WARNS"
[ "$FAILS" -eq 0 ] || exit 1
[ "$STRICT" = 0 ] || [ "$WARNS" -eq 0 ] || exit 1
exit 0
